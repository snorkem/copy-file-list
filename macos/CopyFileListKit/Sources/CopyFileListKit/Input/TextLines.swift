/// Reads text line by line the way Python's file reading does, so lists and EDLs split and trim
/// exactly as they do in the Python tool.
///
/// Everything here works on Unicode scalars, not Swift characters. Swift treats CR followed by LF
/// as one character and joins combining marks to the letter before them, and neither matches the
/// Python rules being followed.
enum TextLines {
    typealias Line = Substring.UnicodeScalarView

    static let byteOrderMark: Unicode.Scalar = "\u{FEFF}"

    /// The lines of a text, without their line endings.
    ///
    /// A line ends at LF, CR or CRLF and nowhere else. Form feeds, U+0085, U+2028 and the like stay
    /// inside the line, as they do when Python reads a text file.
    static func split(_ text: String) -> [Line] {
        let scalars = text.unicodeScalars
        var lines: [Line] = []
        var lineStart = scalars.startIndex
        var index = scalars.startIndex
        while index != scalars.endIndex {
            let scalar = scalars[index]
            var next = scalars.index(after: index)
            if scalar == "\n" || scalar == "\r" {
                lines.append(scalars[lineStart..<index])
                // CRLF is one line ending, not a line ending and an empty line
                if scalar == "\r", next != scalars.endIndex, scalars[next] == "\n" {
                    next = scalars.index(after: next)
                }
                lineStart = next
            }
            index = next
        }
        if lineStart != scalars.endIndex {
            lines.append(scalars[lineStart...])
        }
        return lines
    }

    /// The line without the characters at each end that `isTrimmed` accepts.
    static func trimming(_ line: Line, where isTrimmed: (Unicode.Scalar) -> Bool) -> Line {
        var trimmed = line
        while let first = trimmed.first, isTrimmed(first) { trimmed.removeFirst() }
        while let last = trimmed.last, isTrimmed(last) { trimmed.removeLast() }
        return trimmed
    }

    /// The text without any byte order marks at its start.
    ///
    /// `TextDecoding` already removes the mark from a file it reads. Text that reaches a parser
    /// some other way (pasted, or read by other code) gets the same treatment here.
    static func withoutByteOrderMark(_ text: String) -> String {
        guard text.unicodeScalars.first == byteOrderMark else { return text }
        return String(text.unicodeScalars.drop { $0 == byteOrderMark })
    }
}

extension Unicode.Scalar {
    /// Whether Python's `str.strip()` removes the character.
    ///
    /// This is Unicode's White_Space set plus the four separator controls U+001C to U+001F, which
    /// Python counts as space and Swift's `isWhitespace` does not.
    var isPythonSpace: Bool {
        switch value {
        case 0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            true
        default:
            false
        }
    }
}
