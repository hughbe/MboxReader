//
//  MboxReader.swift
//  MboxReader
//

import Foundation

/// The messages in an mbox file, in the order they are in the file.
///
/// An mbox file holds messages one after another, as [RFC 4155](https://www.rfc-editor.org/rfc/rfc4155) describes. Each
/// starts with a "From " line that gives the envelope sender and the time the message arrived, and ends with an empty
/// line. Apple Mail, Thunderbird, Gmail (through Google Takeout) and Unix mail programs export mailboxes this way. The
/// media type is `application/mbox`.
///
/// A line after an empty line starts a new message only if it is a "From " line as RFC 4155 defines it: "From ", a
/// sender, and a date the reader can read (see ``MboxFromLine``). A paragraph in a message that starts with "From " and
/// wasn't quoted when the file was written stays in that message.
///
/// The reader finds each message as iteration reaches it, so going through a large file doesn't need the whole file in
/// memory at once: ``init(contentsOf:format:)`` maps the file into memory, and each message is copied out on its own.
///
/// ```swift
/// for message in try MboxReader(contentsOf: url) {
///     print(message.offset, message.fromLine?.sender ?? "-", message.data.count)
/// }
/// ```
public struct MboxReader: Sequence, Sendable {
    /// How the program that wrote the file marked where messages end, and changed lines in messages that begin "From ".
    ///
    /// A file doesn't say which of these it uses, and RFC 4155 doesn't define a parameter of the media type for it. They
    /// differ only for lines in a message that begin "From " or ">From ", and in whether a Content-Length field gives
    /// each message's length.
    public enum Format: Sendable, Equatable {
        /// A line that begins "From " after an empty line starts a message. The writer put ">" before each line in a message
        /// that begins with any number of ">" and then "From ", and the reader removes one. This is the default, as it
        /// reads mboxo files correctly too, apart from lines that began ">From " before they were written.
        case mboxrd
        /// As ``mboxrd``, but the writer put ">" only before lines that begin "From ", so the reader removes it only from
        /// lines that begin ">From ".
        case mboxo
        /// Each message's Content-Length field gives the length of its body, and lines that begin "From " have ">"
        /// before them, as in ``mboxo``.
        case mboxcl
        /// Each message's Content-Length field gives the length of its body, and lines are written unchanged.
        case mboxcl2
    }

    /// The file's bytes.
    public let data: Data
    public let format: Format

    public init(data: Data, format: Format = .mboxrd) {
        self.data = data
        self.format = format
    }

    /// Reads the mbox file at `url`, or the file named "mbox" inside it if `url` is a folder, as Apple Mail exports a
    /// mailbox as a folder named "Name.mbox". The file is mapped into memory rather than read.
    public init(contentsOf url: URL, format: Format = .mboxrd) throws {
        self.init(data: try Data(contentsOf: MboxReader.messageFile(at: url), options: .alwaysMapped), format: format)
    }

    /// The file with the messages: `url` itself, or the file named "mbox" inside it if `url` is a folder.
    public static func messageFile(at url: URL) -> URL {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return url.appendingPathComponent("mbox")
        }
        return url
    }

    public func makeIterator() -> Iterator {
        return Iterator(data: data, format: format)
    }

    /// Finds the messages one at a time.
    public struct Iterator: IteratorProtocol, Sendable {
        private let data: Data
        private let format: Format
        /// Where the next message starts, counted from the start of `data`.
        private var position = 0

        init(data: Data, format: Format) {
            self.data = data
            self.format = format
        }

        public mutating func next() -> MboxMessage? {
            let format = self.format
            var position = self.position
            let message: MboxMessage? = data.withUnsafeBytes { buffer in
                let bytes = Bytes(buffer.bindMemory(to: UInt8.self))
                return Iterator.message(in: bytes, at: &position, format: format)
            }
            self.position = position
            return message
        }

        private static func message(in bytes: Bytes, at position: inout Int, format: Format) -> MboxMessage? {
            // Skip empty lines between messages, and at the end of the file.
            var start = position
            while start < bytes.count, bytes.isEmptyLine(at: start) {
                start = bytes.lineEnd(from: start) + 1
            }
            guard start < bytes.count else {
                position = bytes.count
                return nil
            }

            var issues: [MboxIssue] = []
            let fromLine: MboxFromLine?
            let contentStart: Int
            if bytes.startsWithFrom(at: start) {
                let lineEnd = bytes.lineEnd(from: start)
                fromLine = MboxFromLine(bytes.string(start + 5, bytes.trimmingCR(start, lineEnd)))
                contentStart = Swift.min(lineEnd + 1, bytes.count)
            } else {
                // Text before the first "From " line. It's returned rather than dropped, so nothing in the file is lost.
                fromLine = nil
                contentStart = start
                issues.append(.noFromLine)
            }

            var end: Int?
            if fromLine != nil, format == .mboxcl || format == .mboxcl2 {
                if let length = bytes.contentLength(from: contentStart) {
                    let candidate = length.bodyStart + length.value
                    if bytes.isMessageEnd(candidate) {
                        end = candidate
                    } else {
                        issues.append(.incorrectContentLength(length.value))
                    }
                } else {
                    issues.append(.noContentLength)
                }
            }

            // Otherwise the message ends before the next "From " line that follows an empty line.
            let nextFrom = bytes.nextFromLine(after: contentStart)
            var contentEnd = end ?? nextFrom
            if end == nil {
                // The empty line before the next "From " line belongs to the format, not to the message.
                if bytes.hasSuffix("\r\n\r\n", before: contentEnd, from: contentStart) {
                    contentEnd -= 2
                } else if bytes.hasSuffix("\n\n", before: contentEnd, from: contentStart) {
                    contentEnd -= 1
                }
            }
            position = end.map { Swift.min($0, bytes.count) } ?? nextFrom

            let content = bytes.unescaped(contentStart..<contentEnd, format: format)
            return MboxMessage(data: content, offset: start, length: contentEnd - start, fromLine: fromLine, issues: issues)
        }
    }
}

/// The file's bytes, with the scanning the reader needs.
private struct Bytes {
    let pointer: UnsafeBufferPointer<UInt8>
    var count: Int { pointer.count }

    init(_ pointer: UnsafeBufferPointer<UInt8>) {
        self.pointer = pointer
    }

    subscript(index: Int) -> UInt8 {
        return pointer[index]
    }

    /// The index of the line feed that ends the line starting at `start`, or `count` if the line is the last.
    func lineEnd(from start: Int) -> Int {
        var index = start
        while index < count && pointer[index] != UInt8(ascii: "\n") {
            index += 1
        }
        return index
    }

    /// `end`, less a carriage return before it.
    func trimmingCR(_ start: Int, _ end: Int) -> Int {
        return end > start && pointer[end - 1] == UInt8(ascii: "\r") ? end - 1 : end
    }

    func isEmptyLine(at start: Int) -> Bool {
        return trimmingCR(start, lineEnd(from: start)) == start
    }

    func startsWithFrom(at index: Int) -> Bool {
        return starts(with: "From ", at: index)
    }

    func starts(with prefix: StaticString, at index: Int) -> Bool {
        let length = prefix.utf8CodeUnitCount
        guard index >= 0, index + length <= count else {
            return false
        }
        for offset in 0..<length where pointer[index + offset] != prefix.utf8Start[offset] {
            return false
        }
        return true
    }

    func hasSuffix(_ suffix: StaticString, before end: Int, from start: Int) -> Bool {
        let length = suffix.utf8CodeUnitCount
        return end - start >= length && starts(with: suffix, at: end - length)
    }

    func string(_ start: Int, _ end: Int) -> String {
        guard end > start else {
            return ""
        }
        let slice = UnsafeBufferPointer(rebasing: pointer[start..<end])
        return String(decoding: slice, as: UTF8.self)
    }

    /// The start of the next line after `start` that begins "From " and follows an empty line, or `count`.
    func nextFromLine(after start: Int) -> Int {
        var lineStart = start
        var previousEmpty = false
        while lineStart < count {
            if previousEmpty && isSeparator(at: lineStart) {
                return lineStart
            }
            let end = lineEnd(from: lineStart)
            previousEmpty = trimmingCR(lineStart, end) == lineStart
            lineStart = end + 1
        }
        return count
    }

    /// Whether a message can end at `index`: at the end of the file, at a "From " line, or at empty lines followed by one
    /// or by the end of the file.
    func isMessageEnd(_ index: Int) -> Bool {
        var index = index
        guard index <= count else {
            return false
        }
        if index > 0, index < count, pointer[index - 1] != UInt8(ascii: "\n") {
            return false
        }
        while index < count, isEmptyLine(at: index) {
            index = lineEnd(from: index) + 1
        }
        return index >= count || isSeparator(at: index)
    }

    /// Whether the line at `start` is a "From " line as RFC 4155 defines it: "From ", a sender and a date.
    func isSeparator(at start: Int) -> Bool {
        guard startsWithFrom(at: start) else {
            return false
        }
        let line = MboxFromLine(string(start + 5, trimmingCR(start, lineEnd(from: start))))
        return !line.sender.isEmpty && line.date != nil
    }

    /// The value of the message's Content-Length field, and where its body starts. Nil if it has no such field, or no
    /// empty line ends its header.
    func contentLength(from start: Int) -> (value: Int, bodyStart: Int)? {
        var lineStart = start
        var value: Int?
        while lineStart < count {
            let end = lineEnd(from: lineStart)
            let trimmed = trimmingCR(lineStart, end)
            if trimmed == lineStart {
                return value.map { ($0, Swift.min(end + 1, count)) }
            }
            let line = string(lineStart, trimmed)
            if value == nil, line.lowercased().hasPrefix("content-length:") {
                value = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
            }
            lineStart = end + 1
        }
        return nil
    }

    /// The bytes in `range`, with the format's ">From " quoting removed.
    func unescaped(_ range: Range<Int>, format: MboxReader.Format) -> Data {
        guard !range.isEmpty else {
            return Data()
        }
        var data = Data(capacity: range.count)
        var lineStart = range.lowerBound
        while lineStart < range.upperBound {
            let end = Swift.min(lineEnd(from: lineStart) + 1, range.upperBound)
            var quotes = 0
            while lineStart + quotes < end && pointer[lineStart + quotes] == UInt8(ascii: ">") {
                quotes += 1
            }
            let unquote: Bool
            switch format {
            case .mboxrd:
                unquote = quotes > 0 && startsWithFrom(at: lineStart + quotes)
            case .mboxo, .mboxcl:
                unquote = quotes == 1 && startsWithFrom(at: lineStart + 1)
            case .mboxcl2:
                unquote = false
            }
            let from = unquote ? lineStart + 1 : lineStart
            data.append(UnsafeBufferPointer(rebasing: pointer[from..<end]))
            lineStart = end
        }
        return data
    }
}
