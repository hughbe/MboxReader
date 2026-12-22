//
//  MboxWriterTests.swift
//  MboxReaderTests
//

import XCTest
@testable import MboxReader

final class MboxWriterTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_796_464_800)

    func testRoundTrip() {
        let messages = [
            "Subject: One\nContent-Length: 3\n\nFrom here on\n>From there\n>>From both\n\nFrom anna@example.com Mon Nov 30 10:00:00 2026\nEnd\n",
            "Subject: Two\n\nBody\n",
            "Subject: No body\n",
        ]
        for format in [MboxReader.Format.mboxrd, .mboxcl2] {
            let writer = MboxWriter(format: format)
            let file = messages.reduce(into: Data()) { $0.append(writer.data(for: Data($1.utf8), sender: "anna@example.com", date: date)) }
            let read = Array(MboxReader(data: file, format: format))
            XCTAssertEqual(read.count, 3)
            XCTAssertEqual(read.flatMap(\.issues), [])
            XCTAssertEqual(read.map { $0.fromLine?.sender }, Array(repeating: "anna@example.com", count: 3))
            XCTAssertEqual(read.map { $0.fromLine?.date }, Array(repeating: date, count: 3))
            let text = read.map { String(decoding: $0.data, as: UTF8.self) }
            if format == .mboxrd {
                XCTAssertEqual(text, messages)
            } else {
                XCTAssertTrue(text[0].hasSuffix("\n\nFrom here on\n>From there\n>>From both\n\nFrom anna@example.com Mon Nov 30 10:00:00 2026\nEnd\n"))
                XCTAssertFalse(text[0].contains("Content-Length: 3\n"))
            }
        }
    }

    func testFormats() {
        func body(_ format: MboxReader.Format) -> String {
            let data = MboxWriter(format: format).data(for: Data("A: b\r\n\r\nFrom x\r\n>From y".utf8), sender: nil, date: nil)
            return String(decoding: data, as: UTF8.self)
        }
        let start = "From MAILER-DAEMON Thu Jan  1 00:00:00 1970\nA: b\n"
        XCTAssertEqual(body(.mboxrd), start + "\n>From x\n>>From y\n\n")
        XCTAssertEqual(body(.mboxo), start + "\n>From x\n>From y\n\n")
        XCTAssertEqual(body(.mboxcl), start + "Content-Length: 16\n\n>From x\n>From y\n\n")
        XCTAssertEqual(body(.mboxcl2), start + "Content-Length: 15\n\nFrom x\n>From y\n\n")
    }

    func testSender() {
        let data = MboxWriter().data(for: Data(), sender: "<a b@example.com>\nFrom", date: date)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "From ab@example.comFrom \(MboxFromLine.asctime(date))\n\n")
    }
}
