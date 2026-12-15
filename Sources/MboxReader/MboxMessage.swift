//
//  MboxMessage.swift
//  MboxReader
//

import Foundation

/// One message from an mbox file.
public struct MboxMessage: Sendable, Equatable {
    /// The message as an RFC 5322 message, such as MimeReader reads: its header and body, without the "From " line, and
    /// with the ">From " quoting the file's format adds removed.
    public let data: Data
    /// Where the message starts in the file, in bytes: the start of its "From " line.
    public let offset: Int
    /// How many bytes the message takes up in the file, from its "From " line to the end of its body, not counting the
    /// empty line before the next message.
    public let length: Int
    /// The message's "From " line. Nil for text before the first "From " line, which is returned as a message of its own
    /// with the ``MboxIssue/noFromLine`` issue.
    public let fromLine: MboxFromLine?
    /// What the reader had to work around to read this message.
    public let issues: [MboxIssue]

    /// The bytes the message takes up in the file.
    public var range: Range<Int> { offset..<(offset + length) }
}

/// Something the reader worked around in a message.
public enum MboxIssue: Sendable, Equatable {
    /// The file doesn't start with a "From " line. The text before the first one is returned as a message.
    case noFromLine
    /// The format is ``MboxReader/Format/mboxcl`` or ``MboxReader/Format/mboxcl2``, but the message has no Content-Length
    /// field, so it ends before the next "From " line that follows an empty line.
    case noContentLength
    /// The message's Content-Length field gives this length, but the message doesn't end there: no "From " line or end of
    /// file follows. The message ends before the next "From " line that follows an empty line instead.
    case incorrectContentLength(Int)
}
