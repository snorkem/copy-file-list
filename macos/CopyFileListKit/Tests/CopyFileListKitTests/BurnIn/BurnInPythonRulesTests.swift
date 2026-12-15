@testable import CopyFileListKit
import Foundation
import Testing

/// The Python text and number rules the burn-in code is built on, each checked against Python itself.
@Suite struct BurnInPythonRulesTests {
    /// Code points to compare: all of ASCII and Latin, then a few of each kind from further up.
    ///
    /// Blocks that newer Unicode versions still add to are left out, because Python and macOS do
    /// not always know the same version.
    private static let codePoints: [UInt32] = Array(0..<0x250) + [
        0x0391, 0x03B1, 0x0410, 0x0430, 0x05D0, 0x0627, 0x0660, 0x0669, 0x06F5, 0x0966, 0x0E01, 0x0E50,
        0x1680, 0x2000, 0x2003, 0x200A, 0x200B, 0x2028, 0x2029, 0x202F, 0x205F, 0x2070, 0x2074, 0x2080, 0x2153,
        0x2160, 0x2167, 0x2460, 0x3000, 0x3007, 0x3042, 0x4E00, 0x4E2D, 0x5341, 0xAC00, 0xFEFF, 0xFF10, 0xFF21,
        0x0300, 0x0301, 0x02B0, 0x01C5, 0x1D7CE, 0x1F600, 0x10000,
    ]

    private struct Kinds: Decodable, Equatable {
        var space: Bool
        var digit: Bool
        var letter: Bool
        var alphanumeric: Bool
        var word: Bool
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func charactersAreSortedIntoKindsAsPythonDoes() async throws {
        let expected: [Kinds] = try await BurnInPython.json("""
            import re
            answers = []
            for code in json.load(sys.stdin):
                char = chr(code)
                answers.append({'space': char.isspace(), 'digit': bool(re.fullmatch(r'\\d', char)),
                                'letter': char.isalpha(), 'alphanumeric': char.isalnum(),
                                'word': bool(re.fullmatch(r'\\w', char))})
            print(json.dumps(answers))
            """, input: Self.codePoints)

        for (code, expected) in zip(Self.codePoints, expected) {
            let scalar = try #require(Unicode.Scalar(code))
            let kinds = Kinds(space: BurnInPythonRules.isSpace(scalar), digit: BurnInPythonRules.isDecimalDigit(scalar),
                              letter: BurnInPythonRules.isLetter(scalar), alphanumeric: BurnInPythonRules.isAlphanumeric(scalar),
                              word: BurnInPythonRules.isWordCharacter(scalar))
            #expect(kinds == expected, "U+\(String(code, radix: 16, uppercase: true))")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func textIsSplitAndTrimmedAsPythonDoes() async throws {
        let texts = ["  A001_C002.mov   01:00:09:00 ", "", " ", "one", "a\tb\nc\r\nd", "a\u{00A0}b", "a\u{001F}b", "a\u{200B}b",
                     "\u{3000}wide\u{3000}", "a \u{0301}b", "\u{0085}x\u{2028}y\u{2029}", "trailing\u{001C}"]
        struct Answer: Decodable, Equatable {
            var words: [String]
            var stripped: String
        }
        let expected: [Answer] = try await BurnInPython.json("""
            print(json.dumps([{'words': text.split(), 'stripped': text.strip()} for text in json.load(sys.stdin)]))
            """, input: texts)

        for (text, expected) in zip(texts, expected) {
            #expect(BurnInPythonRules.words(text).map { Array($0.unicodeScalars) } == expected.words.map { Array($0.unicodeScalars) },
                    "\(String(reflecting: text))")
            #expect(Array(BurnInPythonRules.stripped(text).unicodeScalars) == Array(expected.stripped.unicodeScalars),
                    "\(String(reflecting: text))")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func numbersAreRoundedAsPythonDoes() async throws {
        let values: [Double] = [0, 0.5, 1.5, 2.5, 3.5, -0.5, -1.5, -2.5, 0.49999999999999994, 0.125, 0.375, 0.005, 0.015,
                                0.025, 0.045, 2.675, 1.005, 0.1 + 0.2, 100.0 / 1080, 0.0694444, 0.995, 0.994999, 1e-9,
                                123456.785, 0.285, 0.565, -0.125, 959.5, 960.5, 0.8333333333333334]
        struct Answer: Decodable {
            var whole: Int
            var hundredths: String
        }
        let expected: [Answer] = try await BurnInPython.json("""
            values = [unbits(value) for value in json.load(sys.stdin)]
            print(json.dumps([{'whole': round(value), 'hundredths': bits(round(value, 2))} for value in values]))
            """, input: values.map(BurnInPython.bits))

        for (value, expected) in zip(values, expected) {
            #expect(BurnInPythonRules.round(value) == expected.whole, "round(\(value))")
            #expect(BurnInPython.bits(BurnInPythonRules.roundedToHundredths(value)) == expected.hundredths, "round(\(value), 2)")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func wholeNumbersAreDividedAsPythonDoes() async throws {
        let numbers = [0, 1, 5, 6, 7, 23, 24, 25, 100, -1, -5, -6, -7, -24, -25]
        let divisors = [1, 6, 12, 24, 60, 3600, -6]
        var cases: [[Int]] = []
        for number in numbers {
            for divisor in divisors { cases.append([number, divisor]) }
        }
        let expected: [[Int]] = try await BurnInPython.json("""
            print(json.dumps([[first // second, first % second] for first, second in json.load(sys.stdin)]))
            """, input: cases)

        for (entry, expected) in zip(cases, expected) {
            #expect([BurnInPythonRules.floorDivide(entry[0], entry[1]), BurnInPythonRules.floorRemainder(entry[0], entry[1])] == expected,
                    "\(entry[0]) by \(entry[1])")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func namesAreOrderedAsPythonDoes() async throws {
        let names = ["b.mov", "B.mov", "a.mov", "_a.mov", "10.mov", "9.mov", "é.mov", "e\u{0301}.mov", "z.mov", "Z.mov",
                     "\u{4E2D}.mov", "\u{1F600}.mov", "\u{FF21}.mov", "", "a", "aa"]
        let expected: [String] = try await BurnInPython.json("""
            print(json.dumps(sorted(json.load(sys.stdin))))
            """, input: names)

        let sorted = names.sorted(by: BurnInPythonRules.precedes)
        #expect(sorted.map { Array($0.unicodeScalars) } == expected.map { Array($0.unicodeScalars) })
    }

    @Test func roundingNeverCrashesOnNumbersPythonRefuses() {
        #expect(BurnInPythonRules.round(.nan) == 0)
        #expect(BurnInPythonRules.round(.infinity) == .max)
        #expect(BurnInPythonRules.round(-.infinity) == .min)
        #expect(BurnInPythonRules.round(1e300) == .max)
    }
}
