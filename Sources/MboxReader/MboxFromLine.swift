//
//  MboxFromLine.swift
//  MboxReader
//

import Foundation

/// The line that starts a message in an mbox file: "From ", the envelope sender, and the date the message arrived.
///
/// [RFC 4155](https://www.rfc-editor.org/rfc/rfc4155) gives the sender as an address without angle brackets, or
/// "MAILER-DAEMON" when the message had no envelope sender, and the date in UTC as C's asctime writes it ("Mon Nov 30
/// 10:00:00 2026", with a space before a one-digit day). Programs don't all follow it. Gmail adds a time zone before the
/// year ("Mon Nov 30 10:00:00 +0000 2026"), some programs write an RFC 5322 date, and Thunderbird writes "-" as the
/// sender. The reader accepts all of these.
public struct MboxFromLine: Sendable, Equatable {
    /// The line after "From ", without the line ending.
    public let text: String
    /// The first word: the envelope sender's address, or "-" or "MAILER-DAEMON".
    public let sender: String
    /// The rest of the line, which is usually the date.
    public let dateText: String
    /// The date, if it could be read. A date without a time zone is read as UTC, as RFC 4155 says it should be.
    public let date: Date?

    public init(_ text: String) {
        self.text = text
        let trimmed = text.drop { $0 == " " || $0 == "\t" }
        let sender = trimmed.prefix { $0 != " " && $0 != "\t" }
        self.sender = String(sender)
        dateText = trimmed.dropFirst(sender.count).trimmingCharacters(in: .whitespaces)
        date = MboxFromLine.date(dateText)
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Reads a date from words in any order: a month name, a day, a time, a four-digit year and an optional zone such as
    /// +0100, UTC or GMT. The first of each is used, and other words, such as the weekday, are skipped.
    static func date(_ text: String) -> Date? {
        var month: Int?, day: Int?, year: Int?, time: (Int, Int, Int)?, zone: Int?
        for word in text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }) {
            let lower = word.lowercased()
            if month == nil, let index = months.firstIndex(where: { lower.hasPrefix($0) }), lower.count <= 9, lower.allSatisfy(\.isLetter) {
                month = index + 1
            } else if time == nil, word.contains(":") {
                let parts = word.split(separator: ":").map { Int($0) }
                guard parts.count >= 2, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else {
                    continue
                }
                time = (parts[0]!, parts[1]!, parts.count == 3 ? parts[2]! : 0)
            } else if zone == nil, (word.hasPrefix("+") || word.hasPrefix("-")), word.count == 5, let value = Int(word.dropFirst()) {
                let minutes = value / 100 * 60 + value % 100
                zone = (word.hasPrefix("-") ? -minutes : minutes) * 60
            } else if zone == nil, lower == "utc" || lower == "gmt" || lower == "ut" || lower == "z" {
                zone = 0
            } else if let value = Int(word), word.allSatisfy(\.isNumber) {
                if word.count == 4, year == nil {
                    year = value
                } else if word.count <= 2, day == nil {
                    day = value
                }
            }
        }

        guard let month, let day, let year, let time,
              (1...31).contains(day), (0...23).contains(time.0), (0...59).contains(time.1), (0...60).contains(time.2),
              let timeZone = TimeZone(secondsFromGMT: zone ?? 0) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(year: year, month: month, day: day, hour: time.0, minute: time.1, second: time.2)
        guard let date = calendar.date(from: components),
              calendar.component(.day, from: date) == day else {
            // Such as 31 November.
            return nil
        }
        return date
    }
}
