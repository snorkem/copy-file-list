import Foundation

/// Reads the names of the source media out of an EDL.
///
/// Only two kinds of comment line are read: `* SOURCE FILE:` (Avid Media Composer) and
/// `* FROM CLIP NAME:` / `* TO CLIP NAME:` (Premiere Pro, and DaVinci Resolve, which writes the
/// same lines). Event lines, reels, timecodes and every other comment are ignored.
public enum EDLParser {
    /// The kind of EDL, decided by which comment lines it has.
    ///
    /// The cases are tried in this order and the first with any lines wins, so an Avid EDL, which
    /// also carries clip name comments, is read by its `SOURCE FILE` lines alone.
    public enum Format: String, Sendable {
        case avid = "Avid"
        case premiere = "Premiere Pro"

        /// The name the Python tool gives the format in its log.
        public var logName: String {
            switch self {
            case .avid: "Avid Media Composer"
            case .premiere: "Premiere Pro"
            }
        }

        /// What the log calls the comment field the names are read from.
        public var fieldName: String {
            switch self {
            case .avid: "SOURCE FILE"
            case .premiere: "FROM/TO CLIP NAME"
            }
        }

        /// The text that follows the `*` on a line of this kind. Capitals matter.
        fileprivate var keywords: [String] {
            switch self {
            case .avid: ["SOURCE FILE:"]
            case .premiere: ["FROM CLIP NAME:", "TO CLIP NAME:"]
            }
        }

        fileprivate static let inOrderTried: [Format] = [.avid, .premiere]
    }

    /// What was read from an EDL.
    public struct Result: Sendable, Equatable {
        public var format: Format
        /// How many lines of the format's field the EDL has, counting empty values, generator
        /// clips and repeats.
        public var fieldLineCount: Int
        /// The names to search for: each one once, in the order Python's `sorted()` gives.
        public var names: [String]

        public init(format: Format, fieldLineCount: Int, names: [String]) {
            self.format = format
            self.fieldLineCount = fieldLineCount
            self.names = names
        }
    }

    public enum ParseError: LocalizedError, Sendable, Equatable {
        /// The EDL has neither kind of comment line.
        case noSourceFields

        public var errorDescription: String? {
            switch self {
            case .noSourceFields:
                let fields = Format.inOrderTried.map(\.fieldName).joined(separator: " or ")
                // The Python text starts with "Error: ". The run puts that in front of every
                // error it logs, so it is left off here and the log says it once
                return "EDL file does not contain any \(fields) fields\n"
                    + "This EDL appears to be invalid or incomplete. Processing aborted."
            }
        }
    }

    /// The names in the text of an EDL.
    ///
    /// A name is the rest of its line with spaces and tabs trimmed, used as written (a path is not
    /// shortened to a file name). Empty values and the names Premiere Pro gives clips that have no
    /// media, such as "Black Video", are left out. An EDL left with no names is not an error.
    ///
    /// - Throws: `ParseError.noSourceFields` when the text has neither kind of comment line.
    public static func parse(_ text: String) throws -> Result {
        let fields = try fieldValues(in: text)
        return Result(format: fields.format, fieldLineCount: fields.values.count, names: names(from: fields.values))
    }

    /// The names in an EDL file, in whatever text encoding it was saved, writing the lines the
    /// Python tool writes to the run log.
    ///
    /// The error for an EDL with no source fields is thrown and not logged, so that whoever catches
    /// it reports it once. The Python tool writes it three times on the way up.
    ///
    /// - Throws: `ParseError.noSourceFields`, or the underlying error when the file cannot be read.
    public static func parse(fileAt url: URL, log: any RunLogging) throws -> Result {
        log.log("Parsing EDL file: \(url.path)")
        let decoded = TextDecoding.decodeWithEncoding(try Data(contentsOf: url))
        log.debug("Detected encoding for \(url.path): \(decoded.encoding.name)")

        let fields = try fieldValues(in: decoded.text)
        log.log("Detected \(fields.format.logName) EDL format")
        log.log("Total \(fields.format.fieldName) lines found: \(fields.values.count)")
        for value in fields.values {
            if isGeneratorClip(value) {
                log.debug("Skipping generator clip: \(value)")
            } else if !value.unicodeScalars.isEmpty {
                log.debug("Found source file: \(value)")
            }
        }

        let names = names(from: fields.values)
        log.log("Found \(names.count) unique source files in EDL")
        if !names.isEmpty {
            log.log("First 5 source files found in EDL:")
            for (index, name) in names.prefix(5).enumerated() {
                log.log("  \(index + 1). \(name)")
            }
        }
        return Result(format: fields.format, fieldLineCount: fields.values.count, names: names)
    }

    // MARK: Lines

    /// The value of every line of the first kind of field the EDL has, in file order.
    private static func fieldValues(in text: String) throws -> (format: Format, values: [String]) {
        let lines = TextLines.split(TextLines.withoutByteOrderMark(text))
        for format in Format.inOrderTried {
            let keywords = format.keywords.map(\.unicodeScalars)
            let values = lines.compactMap { value(of: $0, after: keywords) }
            if !values.isEmpty {
                return (format, values)
            }
        }
        throw ParseError.noSourceFields
    }

    /// The value on a comment line that carries one of the keywords, or `nil` for any other line.
    ///
    /// This is the Python pattern `^[ \t]*\*[ \t]*KEYWORD[ \t]*(.*?)[ \t\r]*$` written out by hand,
    /// because the pattern depends on Python's idea of where a line ends, which Apple's regular
    /// expressions do not share. The lines arrive already split at CR, LF and CRLF, as Python's
    /// file reading leaves them, so there is no CR left to trim.
    private static func value(of line: TextLines.Line, after keywords: [String.UnicodeScalarView]) -> String? {
        let isBlank: (Unicode.Scalar) -> Bool = { $0 == " " || $0 == "\t" }
        var rest = line.drop(while: isBlank)
        guard rest.first == "*" else { return nil }
        rest = rest.dropFirst().drop(while: isBlank)
        guard let keyword = keywords.first(where: { rest.starts(with: $0) }) else { return nil }
        return String(TextLines.trimming(rest.dropFirst(keyword.count), where: isBlank))
    }

    // MARK: Names

    /// What Premiere Pro calls the clips it makes itself, which have no media file to find.
    private static let generatorClipNames = [
        "black video", "color matte", "bars and tone", "hd bars and tone",
        "universal counting leader", "transparent video", "adjustment layer",
    ]

    private static func isGeneratorClip(_ value: String) -> Bool {
        // Compared code point by code point, as Python compares strings
        let lowered = value.lowercased().unicodeScalars
        return generatorClipNames.contains { $0.unicodeScalars.elementsEqual(lowered) }
    }

    /// The values worth searching for, each once, in the order Python's `sorted()` gives.
    ///
    /// Python tells strings apart and orders them by code point. Swift's own `==` and `<` work on
    /// characters instead, which would merge two spellings of an accented name and move one that
    /// stores its accents as separate marks, so the code points are compared directly.
    private static func names(from values: [String]) -> [String] {
        var seen = Set<[Unicode.Scalar]>()
        var names: [String] = []
        for value in values where !value.unicodeScalars.isEmpty && !isGeneratorClip(value) {
            if seen.insert(Array(value.unicodeScalars)).inserted {
                names.append(value)
            }
        }
        return names.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
    }
}
