import Foundation

/// The two single-byte encodings a list or an EDL from an older system is likely to be in.
///
/// ISO Latin 1 is not listed on its own. Its printable characters sit at the same bytes in
/// Windows-1252, so a Latin 1 file reads correctly as Windows-1252.
enum LegacyEncoding: Sendable {
    case windows1252
    case macOSRoman

    // MARK: Decoding

    /// The text of the bytes in this encoding. Every byte gives one character.
    func decode(_ bytes: [UInt8]) -> String {
        let table = table
        var unicode: [UInt8] = []
        unicode.reserveCapacity(bytes.count + bytes.count / 8)
        for byte in bytes {
            if byte < 0x80 {
                unicode.append(byte)
            } else {
                UTF8.encode(table[Int(byte)]) { unicode.append($0) }
            }
        }
        return String(decoding: unicode, as: UTF8.self)
    }

    /// The character each of the 256 byte values stands for.
    private var table: [Unicode.Scalar] {
        switch self {
        case .windows1252: Self.windows1252Table
        case .macOSRoman: Self.macOSRomanTable
        }
    }

    /// Written out because Foundation's Windows-1252 decoder refuses a whole file over any of the
    /// five bytes the encoding leaves undefined. Here those become U+FFFD, as they do in Python
    /// with `errors='replace'`.
    private static let windows1252Table: [Unicode.Scalar] = {
        // Bytes 0x80 to 0x9F. Every other byte has the same number as its Unicode character.
        let middle: [UInt32] = [
            0x20AC, 0xFFFD, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
            0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0xFFFD, 0x017D, 0xFFFD,
            0xFFFD, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
            0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0xFFFD, 0x017E, 0x0178,
        ]
        return (0...255).map { byte in
            Unicode.Scalar((0x80...0x9F).contains(byte) ? middle[byte - 0x80] : UInt32(byte)) ?? undefined
        }
    }()

    /// Taken from Foundation, whose Mac OS Roman table gives every byte a meaning and agrees with
    /// Python's `mac_roman` codec.
    private static let macOSRomanTable: [Unicode.Scalar] = (0...255).map { byte in
        String(data: Data([UInt8(byte)]), encoding: .macOSRoman)?.unicodeScalars.first ?? undefined
    }

    private static let undefined: Unicode.Scalar = "\u{FFFD}"

    // MARK: Guessing

    /// The encoding that makes better sense of bytes that are not UTF-8.
    ///
    /// Foundation's own guess (`NSString.stringEncoding(for:encodingOptions:...)`) cannot do this
    /// job: offered Windows-1252 and Mac OS Roman it never answers Mac OS Roman, because nearly
    /// every byte is valid in both. So each reading is scored on how much like real text it looks,
    /// one character above ASCII at a time:
    ///
    /// - An accented letter is a good sign, unless its case fights its neighbours (`CafÈ`, `MARêA`).
    /// - Quotes, dashes and the like are a good sign where such marks go, and a bad sign in the
    ///   middle of a word (`Se–or`, `h™tel`).
    /// - Characters that seldom appear in names (`‡`, `√`, `ˆ`) are a bad sign, and a byte
    ///   Windows-1252 leaves undefined is a very bad one.
    ///
    /// Mac OS Roman is chosen only when it scores higher. Bytes that read equally well both ways,
    /// such as a lone `é`/`È`, are taken as Windows-1252.
    ///
    /// This is a judgement and it has known blind spots. A curly apostrophe between letters reads
    /// as Mac OS Roman `í` unless it ends the word like an English contraction, so a Windows-1252
    /// `l’image` with no other accent comes back as `líimage`.
    static func guess(_ bytes: [UInt8]) -> LegacyEncoding {
        score(bytes, as: .macOSRoman) > score(bytes, as: .windows1252) ? .macOSRoman : .windows1252
    }

    private static func score(_ bytes: [UInt8], as encoding: LegacyEncoding) -> Int {
        let table = encoding.table
        var total = 0
        for index in bytes.indices where bytes[index] >= 0x80 {
            total += points(for: table[Int(bytes[index])]) { offset in
                let neighbour = index + offset
                return bytes.indices.contains(neighbour) ? table[Int(bytes[neighbour])] : nil
            }
        }
        return total
    }

    /// How much one character adds to or takes from a reading.
    ///
    /// - Parameter neighbour: The character a number of places after this one (before it, when
    ///   negative), or `nil` past either end of the text.
    private static func points(for scalar: Unicode.Scalar, neighbour: (Int) -> Unicode.Scalar?) -> Int {
        let previous = neighbour(-1), next = neighbour(1)
        let followsLetter = previous?.isLetter ?? false
        let precedesLetter = next?.isLetter ?? false

        switch Kind(scalar) {
        case .undefined:
            return -8

        case .ligature:
            // This byte is "œ" in Windows-1252 and "ú" in Mac OS Roman. French writes œ before u or i
            // (cœur, sœur, œil); anywhere else "ú" is the likelier letter
            let following = next?.asciiLowercased
            if following != "u" && following != "i" { return 0 }
            fallthrough

        case .commonLetter:
            return hasCaseClash(scalar, neighbour) ? -2 : 3

        case .rareLetter:
            return 0

        case .openingMark:
            return followsLetter || (previous?.isDigit ?? false) ? -1 : 3

        case .closingMark:
            if !precedesLetter { return 3 }
            // An apostrophe is the one closing mark that belongs inside a word
            return scalar == "\u{2019}" && followsLetter && endsLikeAContraction(neighbour) ? 3 : -1

        case .dash:
            return followsLetter ? -1 : 3

        case .symbol:
            if followsLetter && precedesLetter { return -1 }
            // Money, degree and fraction signs belong beside a number
            return (previous?.isDigit ?? false) || (next?.isDigit ?? false) ? 3 : 1

        case .other:
            return followsLetter && precedesLetter ? -2 : -1
        }
    }

    /// Whether an accented letter's case fights the letters around it.
    ///
    /// A word is all small letters, all capitals, or a capital and then small letters. The wrong
    /// reading of a byte often breaks that: `CafÈ` and `donÕt` put a capital after a small letter,
    /// `MARêA` and `PERò` a small letter among capitals, `IÕve` and `ÁHola` two capitals ahead of
    /// small letters.
    private static func hasCaseClash(_ scalar: Unicode.Scalar, _ neighbour: (Int) -> Unicode.Scalar?) -> Bool {
        // ß has no capital in everyday use, so it sits in words of either case
        let eszett: Unicode.Scalar = "\u{DF}"
        if scalar == eszett { return false }
        func isCapital(_ offset: Int) -> Bool { neighbour(offset)?.isUppercaseLetter ?? false }
        func isSmall(_ offset: Int) -> Bool {
            guard let letter = neighbour(offset), letter != eszett else { return false }
            return letter.isLowercaseLetter
        }
        if scalar.isUppercaseLetter {
            return isSmall(-1) || (isCapital(-1) && isSmall(1)) || (isCapital(1) && isSmall(2))
        }
        return isCapital(1) || (isCapital(-1) && isCapital(-2))
    }

    /// Whether the letters after an apostrophe finish the word as `'s`, `'t`, `'d`, `'m`, `'re`,
    /// `'ve` or `'ll` do.
    ///
    /// Without this, `don’t` saved as Windows-1252 would lose to the Mac OS Roman reading `donít`.
    private static func endsLikeAContraction(_ neighbour: (Int) -> Unicode.Scalar?) -> Bool {
        func endsWord(at offset: Int) -> Bool { !(neighbour(offset)?.isLetter ?? false) }
        let first = neighbour(1)?.asciiLowercased, second = neighbour(2)?.asciiLowercased
        switch first {
        case "s", "t", "d", "m":
            if endsWord(at: 2) { return true }
        default:
            break
        }
        switch (first, second) {
        case ("r", "e"), ("v", "e"), ("l", "l"):
            return endsWord(at: 3)
        default:
            return false
        }
    }

    /// What part a character above ASCII plays in ordinary text.
    private enum Kind {
        case undefined
        /// A letter of the western European languages, such as é, ñ, ü, ß or Æ.
        case commonLetter
        /// A letter that seldom appears, such as Š, ÿ, ƒ, ª or π.
        case rareLetter
        /// Œ or œ, which is common in a few French words and rare everywhere else.
        case ligature
        /// A mark that comes before a word, such as an opening quote.
        case openingMark
        /// A mark that comes after a word, such as a closing quote or an ellipsis.
        case closingMark
        /// A dash or a bullet, which stands between words.
        case dash
        /// A symbol that appears in names now and then, such as ©, ° or £.
        case symbol
        case other

        init(_ scalar: Unicode.Scalar) {
            switch scalar {
            case LegacyEncoding.undefined:
                self = .undefined
            // ‘ “ « ¿ ¡
            case "\u{2018}", "\u{201C}", "\u{AB}", "\u{BF}", "\u{A1}":
                self = .openingMark
            // ’ ” » … ™ ®
            case "\u{2019}", "\u{201D}", "\u{BB}", "\u{2026}", "\u{2122}", "\u{AE}":
                self = .closingMark
            // En dash, em dash, bullet, middle dot
            case "\u{2013}", "\u{2014}", "\u{2022}", "\u{B7}":
                self = .dash
            // No-break space, © ° § ¶ ± × ÷ ¼ ½ ¾ ¹ ² ³ £ € ¥ ¢
            case "\u{A0}", "\u{A9}", "\u{B0}", "\u{A7}", "\u{B6}", "\u{B1}", "\u{D7}", "\u{F7}", "\u{BC}", "\u{BD}",
                 "\u{BE}", "\u{B9}", "\u{B2}", "\u{B3}", "\u{A3}", "\u{20AC}", "\u{A5}", "\u{A2}":
                self = .symbol
            // Ð ð Ý ý Þ þ ÿ
            case "\u{D0}", "\u{F0}", "\u{DD}", "\u{FD}", "\u{DE}", "\u{FE}", "\u{FF}":
                self = .rareLetter
            // Œ œ
            case "\u{152}", "\u{153}":
                self = .ligature
            // À to ÿ, apart from those already matched
            case "\u{C0}"..."\u{FF}":
                self = .commonLetter
            default:
                self = scalar.isLetter ? .rareLetter : .other
            }
        }
    }
}

private extension Unicode.Scalar {
    /// Whether the character is a letter that can be part of a word. Spacing accents such as `ˆ`
    /// are left out, although Unicode files them with the letters.
    var isLetter: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter: true
        default: false
        }
    }

    var isUppercaseLetter: Bool { properties.generalCategory == .uppercaseLetter }
    var isLowercaseLetter: Bool { properties.generalCategory == .lowercaseLetter }
    var isDigit: Bool { ("0"..."9").contains(self) }

    /// An ASCII capital as its small letter, and anything else unchanged.
    var asciiLowercased: Unicode.Scalar {
        ("A"..."Z").contains(self) ? Unicode.Scalar(UInt8(value) | 0x20) : self
    }
}
