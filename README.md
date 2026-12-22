# MboxReader

A Swift reader and writer for mbox files, the format that Apple Mail, Thunderbird, Gmail (through Google Takeout) and Unix mail programs use to export a mailbox. [RFC 4155](https://www.rfc-editor.org/rfc/rfc4155) describes the format and registers its media type, `application/mbox`.

An mbox file holds messages one after another. Each starts with a "From " line that gives the envelope sender and the time the message arrived, and ends with an empty line. MboxReader returns each message as RFC 5322 data, which a MIME reader such as [MimeReader](https://github.com/hughbe/MimeReader) can read.

## Installation

```swift
.package(url: "https://github.com/hughbe/MboxReader", from: "1.0.0")
```

## Usage

```swift
import MboxReader

for message in try MboxReader(contentsOf: url) {
    message.data                // The message, without its "From " line and with ">From " quoting removed
    message.fromLine?.sender    // "alice@example.com", "MAILER-DAEMON" or "-"
    message.fromLine?.date      // When the message arrived, if the line's date could be read
    message.offset              // Where the message starts in the file, in bytes
    message.length
    message.issues              // What the reader worked around, such as a wrong Content-Length
}
```

`url` can be an mbox file or a folder that Apple Mail exported, such as `Inbox.mbox`, which has the messages in a file named `mbox`. The file is mapped into memory and each message is copied out as iteration reaches it, so a large export doesn't need to fit in memory.

`MboxReader(data:)` reads data that is already in memory.

### Writing

`MboxWriter` writes one message at a time, so a large mailbox doesn't need to fit in memory:

```swift
let writer = MboxWriter()
for message in messages {
    try file.write(contentsOf: writer.data(for: message.data, sender: message.sender, date: message.date))
}
```

It writes `.mboxrd` unless you choose another format.

### Formats

Programs that write mbox files differ in how they handle lines in a message that begin "From ", and the file doesn't say which way it was written. Pass the format if you know it:

| Format | Message ends | Quoting removed |
|---|---|---|
| `.mboxrd` (the default) | Before the next "From " line after an empty line | One ">" from lines that begin with any number of ">" and then "From " |
| `.mboxo` | As `.mboxrd` | One ">" from lines that begin ">From " |
| `.mboxcl` | After the length in its Content-Length field | As `.mboxo` |
| `.mboxcl2` | After the length in its Content-Length field | None |

`.mboxrd` reads `.mboxo` files correctly too, apart from lines that began ">From " before the file was written. With `.mboxcl` and `.mboxcl2`, a message with no Content-Length field, or one that doesn't end where the field says, ends before the next "From " line instead, and the message's `issues` say so.

### "From " lines

A line after an empty line starts a new message only if it has the form RFC 4155 gives: "From ", a sender, and a date. A paragraph in a message that starts with "From " and wasn't quoted when the file was written stays in that message. The first line of the file starts a message if it begins "From ", whatever follows.

RFC 4155 gives the date in UTC as C's `asctime` writes it (`Wed Dec  2 09:05:07 2026`). The reader also reads the dates that Gmail writes, with a time zone before the year (`Mon Nov 30 10:00:00 +0000 2026`), and RFC 5322 dates. A date without a time zone is read as UTC. `dateText` keeps the date as written.
