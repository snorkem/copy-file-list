import Foundation

/// How the names and patterns in a list are compared with file names.
///
/// The rules are the Python tool's: glob patterns behave as Python's `fnmatch` does, and a name loses
/// its extension the way `os.path.splitext` removes it.
public enum NamePattern {
    // MARK: Glob patterns

    /// The regular expression, in Apple's dialect, for the names a glob pattern matches.
    ///
    /// The translation follows Python's `fnmatch.translate`: `*` is any run of characters, `?` is any
    /// one character, `[seq]` is one of the characters listed, `[!seq]` is one that is not, a `[`
    /// that is never closed stands for itself, and so does everything else. The expression covers the
    /// whole name and is case-sensitive.
    ///
    /// The pattern is put into composed form first, so match it against names in composed form
    /// (`precomposedStringWithCanonicalMapping`), as ``globMatches(_:_:)`` does.
    public static func regularExpression(forGlob glob: String) -> String {
        let tokens = globTokens(Array(normalized(glob).unicodeScalars))
        // Python joins the pieces so that each star takes as little as it can and is never retried,
        // which keeps a pattern with many stars from taking exponential time on a name that fails
        var expression = #"\A"#
        var position = 0
        while position < tokens.count, tokens[position] != .anyRun {
            expression += tokens[position].expression
            position += 1
        }
        while position < tokens.count {
            position += 1
            var fixed = ""
            while position < tokens.count, tokens[position] != .anyRun {
                fixed += tokens[position].expression
                position += 1
            }
            if position == tokens.count {
                expression += anyScalar + "*" + fixed
            } else {
                expression += "(?>" + anyScalar + "*?" + fixed + ")"
            }
        }
        return expression + #"\z"#
    }

    /// Whether a glob pattern matches a file name, as Python's `fnmatch.fnmatch` decides it on macOS.
    ///
    /// Accented characters match whether they are stored as one character or as a letter followed by
    /// a combining accent. Python compares them as stored.
    public static func globMatches(_ name: String, _ glob: String) -> Bool {
        GlobMatcher(glob).matches(normalized(name))
    }

    // MARK: Regular expressions

    /// Why Apple's regular expression engine rejects a pattern, or `nil` when it accepts it.
    ///
    /// A pattern written for Python can use syntax the app does not read. This lets a run name such
    /// patterns before it starts.
    public static func regexError(in pattern: String) -> String? {
        switch compileRegex(pattern) {
        case .success: nil
        case .failure(let error): error.localizedDescription
        }
    }

    /// Compiles a regular expression the way every search uses it: case-sensitive, and in composed form.
    static func compileRegex(_ pattern: String) -> Result<NSRegularExpression, any Error> {
        Result { try NSRegularExpression(pattern: normalized(pattern)) }
    }

    // MARK: Names

    /// A file name without its extension, as Python's `os.path.splitext` leaves it.
    ///
    /// The extension starts at the last dot. Dots at the start of a name do not count, so `.hidden`
    /// has no extension.
    public static func nameWithoutExtension(_ name: String) -> String {
        // Python counts in code points, so a dot keeps its meaning even with a combining mark after it
        let scalars = name.unicodeScalars
        guard let dot = scalars.lastIndex(of: "."), scalars[..<dot].contains(where: { $0 != "." }) else {
            return name
        }
        return String(scalars[..<dot])
    }

    /// A name with each accented character in its single-character form.
    ///
    /// macOS volumes differ in how they store accented names, and a list may be typed either way.
    /// Patterns work on single characters, so both sides are brought to the same form first.
    static func normalized(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping
    }

    // MARK: Translating a glob

    /// One step of a glob pattern.
    private enum GlobToken: Equatable {
        case literal(Unicode.Scalar)
        case anyCharacter
        case anyRun
        case oneOf([ClosedRange<UInt32>], negated: Bool)
        /// A class left with no members, which no character can match.
        case nothing

        var expression: String {
            switch self {
            case .literal(let scalar):
                return NamePattern.escaped(scalar.value)
            case .anyCharacter:
                return NamePattern.anyScalar
            case .anyRun:
                return NamePattern.anyScalar + "*"
            case .oneOf(let ranges, let negated):
                let members = ranges.map { range in
                    range.lowerBound == range.upperBound
                        ? NamePattern.escaped(range.lowerBound)
                        : NamePattern.escaped(range.lowerBound) + "-" + NamePattern.escaped(range.upperBound)
                }
                return "[" + (negated ? "^" : "") + members.joined() + "]"
            case .nothing:
                return "(?!)"
            }
        }
    }

    /// Any one character, a line break included.
    ///
    /// A dot is not used: Apple's engine lets a dot take a carriage return and line feed together,
    /// where Python's takes one character.
    private static let anyScalar = #"[\x{0}-\x{10FFFF}]"#

    /// A character written so that it has no special meaning, in or out of a class.
    private static func escaped(_ value: UInt32) -> String {
        switch value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
            String(UnicodeScalar(value)!)
        default:
            #"\x{"# + String(value, radix: 16, uppercase: true) + "}"
        }
    }

    /// The steps of a glob pattern. This is `_translate` in Python's `fnmatch` module, line for line.
    private static func globTokens(_ pattern: [Unicode.Scalar]) -> [GlobToken] {
        var tokens: [GlobToken] = []
        var position = 0
        while position < pattern.count {
            let scalar = pattern[position]
            position += 1
            switch scalar {
            case "*":
                // Stars in a row are one star
                if tokens.last != .anyRun { tokens.append(.anyRun) }
            case "?":
                tokens.append(.anyCharacter)
            case "[":
                var end = position
                if end < pattern.count, pattern[end] == "!" { end += 1 }
                // A closing bracket straight after the opening one is a member of the class
                if end < pattern.count, pattern[end] == "]" { end += 1 }
                while end < pattern.count, pattern[end] != "]" { end += 1 }
                if end >= pattern.count {
                    tokens.append(.literal("["))
                } else {
                    tokens.append(classToken(pattern, from: position, to: end))
                    position = end + 1
                }
            default:
                tokens.append(.literal(scalar))
            }
        }
        return tokens
    }

    /// One character inside a class, as Python's regular expression parser goes on to read it.
    private struct ClassAtom {
        var scalar: Unicode.Scalar
        /// A hyphen `fnmatch` leaves unescaped between two pieces of the class, to make a range.
        var joinsRange = false
    }

    /// The class written between `start` and `end`, the positions after `[` and of the closing `]`.
    ///
    /// Python does this in two stages and both are followed here. `fnmatch` splits the class at the
    /// hyphens that make ranges, drops ranges that run backwards and escapes the rest; then the `re`
    /// module reads the result. Odd classes such as `[b-a!x]` come out the same only if both stages
    /// are followed.
    private static func classToken(_ pattern: [Unicode.Scalar], from start: Int, to end: Int) -> GlobToken {
        var atoms: [ClassAtom] = []
        if !pattern[start..<end].contains("-") {
            atoms = pattern[start..<end].map { ClassAtom(scalar: $0) }
        } else {
            var chunks: [[Unicode.Scalar]] = []
            var chunkStart = start
            // A hyphen first in the class, or first after "!", is a member and not a range
            var search = pattern[start] == "!" ? start + 2 : start + 1
            while search < end, let hyphen = pattern[search..<end].firstIndex(of: "-") {
                chunks.append(Array(pattern[chunkStart..<hyphen]))
                chunkStart = hyphen + 1
                // The character after a range's end cannot end another range
                search = hyphen + 3
            }
            let last = Array(pattern[chunkStart..<end])
            if !last.isEmpty {
                chunks.append(last)
            } else if !chunks.isEmpty {
                chunks[chunks.count - 1].append("-")
            }
            // A range that runs backwards is dropped, both ends with it
            var index = chunks.count - 1
            while index > 0 {
                if let low = chunks[index - 1].last, let high = chunks[index].first, low.value > high.value {
                    chunks[index - 1] = Array(chunks[index - 1].dropLast()) + Array(chunks[index].dropFirst())
                    chunks.remove(at: index)
                }
                index -= 1
            }
            for (number, chunk) in chunks.enumerated() {
                if number > 0 { atoms.append(ClassAtom(scalar: "-", joinsRange: true)) }
                atoms += chunk.map { ClassAtom(scalar: $0) }
            }
        }

        if atoms.isEmpty { return .nothing }
        let negated = atoms[0].scalar == "!" && !atoms[0].joinsRange
        if negated, atoms.count == 1 { return .anyCharacter }

        // From here on this is how Python's `re` module reads the class
        var ranges: [ClosedRange<UInt32>] = []
        var position = negated ? 1 : 0
        while position < atoms.count {
            let low = atoms[position].scalar.value
            position += 1
            guard position < atoms.count, atoms[position].joinsRange else {
                ranges.append(low...low)
                continue
            }
            position += 1
            guard position < atoms.count else {
                // A hyphen with nothing after it is a member
                ranges.append(low...low)
                ranges.append(0x2D...0x2D)
                break
            }
            let high = atoms[position].scalar.value
            position += 1
            // Python would refuse a backwards range here. fnmatch has already removed them, so this
            // is not expected to happen; if it does, the class matches nothing, as a failed pattern would
            guard low <= high else { return .nothing }
            ranges.append(low...high)
        }
        return .oneOf(ranges, negated: negated)
    }
}

/// A glob pattern made ready to be matched against many names.
struct GlobMatcher: Sendable {
    private let expression: NSRegularExpression?

    init(_ glob: String) {
        expression = try? NSRegularExpression(pattern: NamePattern.regularExpression(forGlob: glob))
    }

    /// Whether the pattern matches a name. The name must be in composed form already.
    func matches(_ composedName: String) -> Bool {
        guard let expression else { return false }
        let whole = NSRange(composedName.startIndex..., in: composedName)
        return expression.firstMatch(in: composedName, range: whole) != nil
    }
}
