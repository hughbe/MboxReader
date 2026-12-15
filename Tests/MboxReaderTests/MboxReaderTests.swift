//
//  MboxReaderTests.swift
//  MboxReaderTests
//

import Foundation
import XCTest
@testable import MboxReader

final class MboxReaderTests: XCTestCase {
    private func read(_ text: String, format: MboxReader.Format = .mboxrd) -> [MboxMessage] {
        return Array(MboxReader(data: Data(text.utf8), format: format))
    }

    private func texts(_ text: String, format: MboxReader.Format = .mboxrd) -> [String] {
        return read(text, format: format).map { String(decoding: $0.data, as: UTF8.self) }
    }

    func testMessagesAreSplitAtFromLinesAfterEmptyLines() {
        let mbox = """
        From alice@example.com Mon Nov 30 10:00:00 2026
        From: Alice <alice@example.com>
        Subject: First

        Hello.
        Not a separator, as it doesn't follow an empty line:
        From here on the line is part of the message.

        From there too, as the line has no date.

        From bob@example.com Mon Nov 30 11:00:00 2026
        From: Bob <bob@example.com>
        Subject: Second

        Bye.

        """
        XCTAssertEqual(texts(mbox), ["""
        From: Alice <alice@example.com>
        Subject: First

        Hello.
        Not a separator, as it doesn't follow an empty line:
        From here on the line is part of the message.

        From there too, as the line has no date.

        """, "From: Bob <bob@example.com>\nSubject: Second\n\nBye.\n"])
    }

    func testMboxrdQuoting() {
        let mbox = "From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\n>From one.\n>>From two.\n>Quoted text.\n\n"
        XCTAssertEqual(texts(mbox, format: .mboxrd), ["Subject: A\n\nFrom one.\n>From two.\n>Quoted text.\n"])
    }

    func testMboxoQuoting() {
        let mbox = "From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\n>From one.\n>>From two.\n\n"
        XCTAssertEqual(texts(mbox, format: .mboxo), ["Subject: A\n\nFrom one.\n>>From two.\n"])
    }

    func testMboxcl2UsesContentLength() {
        // The body has a line that would start a message, which the Content-Length field keeps in the body.
        let body = "Text.\n\nFrom c@example.com Mon Nov 30 12:00:00 2026\n>From kept as written.\n"
        let mbox = "From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\nContent-Length: \(body.utf8.count)\n\n\(body)\n"
            + "From b@example.com Mon Nov 30 11:00:00 2026\nSubject: B\nContent-Length: 5\n\nBye.\n\n"
        let messages = read(mbox, format: .mboxcl2)
        XCTAssertEqual(messages.map { String(decoding: $0.data, as: UTF8.self) },
                       ["Subject: A\nContent-Length: \(body.utf8.count)\n\n\(body)", "Subject: B\nContent-Length: 5\n\nBye.\n"])
        XCTAssertEqual(messages.map(\.issues), [[], []])
    }

    func testMboxclUsesContentLengthAndRemovesQuoting() {
        let body = ">From one.\n>>From two.\n"
        let mbox = "From a@example.com Mon Nov 30 10:00:00 2026\nContent-Length: \(body.utf8.count)\n\n\(body)\n"
        XCTAssertEqual(texts(mbox, format: .mboxcl), ["Content-Length: \(body.utf8.count)\n\nFrom one.\n>>From two.\n"])
    }

    func testWrongOrMissingContentLength() {
        let mbox = "From a@example.com Mon Nov 30 10:00:00 2026\nContent-Length: 3\n\nText.\n\n"
            + "From b@example.com Mon Nov 30 11:00:00 2026\nSubject: B\n\nBye.\n"
        let messages = read(mbox, format: .mboxcl2)
        XCTAssertEqual(messages.map { String(decoding: $0.data, as: UTF8.self) }, ["Content-Length: 3\n\nText.\n", "Subject: B\n\nBye.\n"])
        XCTAssertEqual(messages.map(\.issues), [[.incorrectContentLength(3)], [.noContentLength]])
    }

    func testCRLFLineEndings() {
        let mbox = "From a@example.com Mon Nov 30 10:00:00 2026\r\nSubject: One\r\n\r\n>From text\r\n\r\n"
            + "From b@example.com Mon Nov 30 10:00:00 2026\r\nSubject: Two\r\n\r\nMore\r\n"
        XCTAssertEqual(texts(mbox), ["Subject: One\r\n\r\nFrom text\r\n", "Subject: Two\r\n\r\nMore\r\n"])
    }

    func testFileWithoutAFinalEmptyLine() {
        XCTAssertEqual(texts("From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\nText"), ["Subject: A\n\nText"])
        XCTAssertEqual(texts("From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\nText\n"), ["Subject: A\n\nText\n"])
    }

    func testEmptyFiles() {
        XCTAssertEqual(read(""), [])
        XCTAssertEqual(read("\n\n\r\n"), [])
    }

    func testTextBeforeTheFirstFromLine() {
        let messages = read("Subject: Not an mbox\n\nText\n\nFrom a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\nText\n")
        XCTAssertEqual(messages.map { String(decoding: $0.data, as: UTF8.self) }, ["Subject: Not an mbox\n\nText\n", "Subject: A\n\nText\n"])
        XCTAssertEqual(messages.map(\.issues), [[.noFromLine], []])
        XCTAssertNil(messages[0].fromLine)
    }

    func testOffsetsAndLengths() {
        let first = "From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\nText\n"
        let second = "From b@example.com Mon Nov 30 11:00:00 2026\nSubject: B\n\n>From quoted\n"
        let data = Data((first + "\n" + second).utf8)
        let messages = Array(MboxReader(data: data))
        XCTAssertEqual(messages.map(\.offset), [0, first.utf8.count + 1])
        XCTAssertEqual(messages.map(\.length), [first.utf8.count, second.utf8.count])
        XCTAssertEqual(messages.map { String(decoding: data[$0.range], as: UTF8.self) }, [first, second])
    }

    func testFromLines() throws {
        func line(_ text: String) -> MboxFromLine {
            return MboxFromLine(text)
        }
        func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
        }

        // RFC 4155: asctime in UTC, with a space before a one-digit day.
        let asctime = line("alice@example.com Wed Dec  2 09:05:07 2026")
        XCTAssertEqual(asctime.sender, "alice@example.com")
        XCTAssertEqual(asctime.dateText, "Wed Dec  2 09:05:07 2026")
        XCTAssertEqual(asctime.date, utc(2026, 12, 2, 9, 5, 7))
        XCTAssertEqual(line("MAILER-DAEMON Wed Dec  2 09:05:07 2026").sender, "MAILER-DAEMON")

        // Gmail and Thunderbird.
        XCTAssertEqual(line("1234567890@xxx Mon Nov 30 10:00:00 +0100 2026").date, utc(2026, 11, 30, 9, 0, 0))
        XCTAssertEqual(line("- Mon Nov 30 10:00:00 2026").sender, "-")
        XCTAssertEqual(line("- Mon Nov 30 10:00:00 2026").date, utc(2026, 11, 30, 10, 0, 0))

        // An RFC 5322 date.
        XCTAssertEqual(line("bob@example.com Mon, 30 Nov 2026 10:00:00 -0500").date, utc(2026, 11, 30, 15, 0, 0))

        // Dates that can't be read keep their text.
        XCTAssertNil(line("bob@example.com yesterday").date)
        XCTAssertEqual(line("bob@example.com yesterday").dateText, "yesterday")
        XCTAssertNil(line("bob@example.com Mon Nov 31 10:00:00 2026").date)
        XCTAssertNil(line("").date)
    }

    /// Apple Mail exports a mailbox as a folder named "Name.mbox" with the messages in a file named "mbox".
    func testAppleMailExport() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Inbox.mbox")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
        }
        try Data("From a@example.com Mon Nov 30 10:00:00 2026\nSubject: A\n\nText\n".utf8).write(to: folder.appendingPathComponent("mbox"))

        XCTAssertEqual(MboxReader.messageFile(at: folder), folder.appendingPathComponent("mbox"))
        let messages = Array(try MboxReader(contentsOf: folder))
        XCTAssertEqual(messages.map { String(decoding: $0.data, as: UTF8.self) }, ["Subject: A\n\nText\n"])
    }

    /// A file with many messages is read from a memory map, one message at a time.
    func testManyMessages() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mbox")
        defer {
            try? FileManager.default.removeItem(at: file)
        }
        var text = ""
        for number in 1...5000 {
            text += "From sender\(number)@example.com Mon Nov 30 10:00:00 2026\nSubject: \(number)\n\n>From line \(number).\n\n"
        }
        try Data(text.utf8).write(to: file)

        var count = 0
        for message in try MboxReader(contentsOf: file) {
            count += 1
            XCTAssertEqual(message.fromLine?.sender, "sender\(count)@example.com")
            XCTAssertEqual(String(decoding: message.data, as: UTF8.self), "Subject: \(count)\n\nFrom line \(count).\n")
        }
        XCTAssertEqual(count, 5000)
    }
}
