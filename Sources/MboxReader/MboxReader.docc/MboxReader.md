# ``MboxReader``

Read mbox files: mailboxes exported by Apple Mail, Thunderbird, Gmail and Unix mail programs.

## Overview

``MboxReader`` returns the messages in an mbox file, as [RFC 4155](https://www.rfc-editor.org/rfc/rfc4155) describes the format, one at a time. Each ``MboxMessage`` has the message as RFC 5322 data, its place in the file, and its "From " line.

```swift
for message in try MboxReader(contentsOf: url) {
    print(message.offset, message.fromLine?.sender ?? "-", message.data.count)
}
```

The file is mapped into memory, and each message is copied out as iteration reaches it.

## Topics

### Reading

- ``MboxReader``
- ``MboxReader/Format``

### Writing

- ``MboxWriter``

### Messages

- ``MboxMessage``
- ``MboxFromLine``
- ``MboxIssue``
