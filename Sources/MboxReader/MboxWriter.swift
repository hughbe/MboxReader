//
//  MboxWriter.swift
//  MboxReader
//

import Foundation

/// Writes messages as an mbox file has them, as [RFC 4155](https://www.rfc-editor.org/rfc/rfc4155) describes: each with a
/// "From " line before it and an empty line after it.
///
/// A message is written on its own, so a large mailbox can be written to a file one message at a time:
///
/// ```swift
/// let writer = MboxWriter()
/// for message in messages {
///     try file.write(contentsOf: writer.data(for: message.data, sender: message.sender, date: message.date))
/// }
/// ```
public struct MboxWriter: Sendable {
    /// How lines in a message that begin "From " are written, and whether each message has a Content-Length field.
    public let format: MboxReader.Format

    /// ``MboxReader/Format/mboxrd`` is the default, because a reader can undo its quoting exactly.
    public init(format: MboxReader.Format = .mboxrd) {
        self.format = format
    }

    /// One message's part of the file. `message` is an RFC 5322 message, such as the bytes of an .eml file.
    ///
    /// CR LF line endings are written as LF, as RFC 4155 asks for. `sender` is the envelope sender's address, and `date` is
    /// when the message arrived. Without a sender, "MAILER-DAEMON" is written, and without a date, 1 January 1970: the
    /// line needs both to be read as the start of a message.
    public func data(for message: Data, sender: String?, date: Date?) -> Data {
        var output = Data(capacity: message.count + message.count / 64 + 128)
        output.append(contentsOf: "From \(MboxWriter.address(sender)) \(MboxFromLine.asctime(date ?? Date(timeIntervalSince1970: 0)))\n".utf8)

        let usesLength = format == .mboxcl || format == .mboxcl2
        var header = Data()
        var body = Data(capacity: message.count + message.count / 64)
        message.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = 0
            var isInHeader = usesLength
            var isSkippingField = false
            while start < bytes.count {
                var end = start
                while end < bytes.count && bytes[end] != UInt8(ascii: "\n") {
                    end += 1
                }
                let next = min(end + 1, bytes.count)
                if end < bytes.count, end > start, bytes[end - 1] == UInt8(ascii: "\r") {
                    end -= 1
                }
                let line = UnsafeRawBufferPointer(rebasing: bytes[start..<end])
                start = next

                if isInHeader {
                    guard !line.isEmpty else {
                        isInHeader = false
                        continue
                    }
                    // A Content-Length that came with the message is replaced, with its continuation lines.
                    let isContinuation = line[0] == UInt8(ascii: " ") || line[0] == UInt8(ascii: "\t")
                    if !isContinuation {
                        isSkippingField = MboxWriter.isContentLength(line)
                    }
                    if !isSkippingField {
                        append(line, to: &header)
                    }
                } else {
                    append(line, to: &body)
                }
            }
        }

        if usesLength {
            output.append(header)
            output.append(contentsOf: "Content-Length: \(body.count)\n\n".utf8)
        }
        output.append(body)
        output.append(UInt8(ascii: "\n"))
        return output
    }

    private func append(_ line: UnsafeRawBufferPointer, to output: inout Data) {
        var quotes = 0
        while quotes < line.count && line[quotes] == UInt8(ascii: ">") {
            quotes += 1
        }
        let isFrom = line.dropFirst(quotes).starts(with: "From ".utf8)
        let isQuoted: Bool
        switch format {
        case .mboxrd: isQuoted = isFrom
        case .mboxo, .mboxcl: isQuoted = isFrom && quotes == 0
        case .mboxcl2: isQuoted = false
        }
        if isQuoted {
            output.append(UInt8(ascii: ">"))
        }
        output.append(contentsOf: line)
        output.append(UInt8(ascii: "\n"))
    }

    private static func isContentLength(_ line: UnsafeRawBufferPointer) -> Bool {
        let name = "content-length:".utf8
        return line.count >= name.count && zip(line, name).allSatisfy { $0 | 0x20 == $1 | 0x20 }
    }

    /// The address without spaces and control characters, which would end it early.
    private static func address(_ sender: String?) -> String {
        let address = (sender ?? "").unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F && $0 != "<" && $0 != ">" }
        return address.isEmpty ? "MAILER-DAEMON" : String(String.UnicodeScalarView(address))
    }
}

extension MboxFromLine {
    /// The date in UTC as C's asctime writes it, such as "Mon Nov 30 10:00:00 2026".
    static func asctime(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute, .second], from: date)
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        func pad(_ value: Int?, _ width: Int, with character: String = "0") -> String {
            let text = String(value ?? 0)
            return String(repeating: character, count: max(0, width - text.count)) + text
        }
        return "\(days[(parts.weekday ?? 1) - 1]) \(months[(parts.month ?? 1) - 1]) \(pad(parts.day, 2, with: " ")) "
            + "\(pad(parts.hour, 2)):\(pad(parts.minute, 2)):\(pad(parts.second, 2)) \(pad(parts.year, 4))"
    }
}
