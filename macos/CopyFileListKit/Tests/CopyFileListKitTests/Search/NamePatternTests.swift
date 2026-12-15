import CopyFileListKit
import Foundation
import Testing

/// Glob patterns must match exactly the names Python's `fnmatch` matches.
@Suite struct NamePatternTests {
    // MARK: Rules that hold without Python to compare with

    @Test func aPatternWithoutWildcardsMatchesOnlyThatName() {
        #expect(NamePattern.globMatches("clip.mov", "clip.mov"))
        #expect(!NamePattern.globMatches("clip.mov.bak", "clip.mov"))
        #expect(!NamePattern.globMatches("clip", "clip.mov"))
        #expect(!NamePattern.globMatches("xclip.mov", "clip.mov"))
    }

    @Test func aStarMatchesAnyRunOfCharactersIncludingNone() {
        #expect(NamePattern.globMatches("clip.mov", "*.mov"))
        #expect(NamePattern.globMatches(".mov", "*.mov"))
        #expect(NamePattern.globMatches("A001_C002.mov", "A*_C*.mov"))
        #expect(NamePattern.globMatches("anything at all", "*"))
        #expect(NamePattern.globMatches("", "*"))
        #expect(!NamePattern.globMatches("clip.mxf", "*.mov"))
    }

    @Test func aQuestionMarkMatchesExactlyOneCharacter() {
        #expect(NamePattern.globMatches("clip.mov", "clip.mo?"))
        #expect(!NamePattern.globMatches("clip.mo", "clip.mo?"))
        #expect(!NamePattern.globMatches("clip.movie", "clip.mo?"))
        #expect(NamePattern.globMatches("日", "?"))
        #expect(NamePattern.globMatches("😀", "?"))
    }

    @Test func aClassMatchesOneOfItsCharacters() {
        #expect(NamePattern.globMatches("b.txt", "[abc].txt"))
        #expect(!NamePattern.globMatches("d.txt", "[abc].txt"))
        #expect(NamePattern.globMatches("b.txt", "[a-c].txt"))
        #expect(!NamePattern.globMatches("d.txt", "[a-c].txt"))
        #expect(NamePattern.globMatches("clip7.mov", "clip[0-9].mov"))
    }

    @Test func anExclamationMarkNegatesAClass() {
        #expect(NamePattern.globMatches("a.txt", "[!x].txt"))
        #expect(!NamePattern.globMatches("x.txt", "[!x].txt"))
        #expect(NamePattern.globMatches("d1", "[!a-c]1"))
        #expect(!NamePattern.globMatches("b1", "[!a-c]1"))
    }

    @Test func aBracketThatIsNeverClosedIsAnOrdinaryCharacter() {
        #expect(NamePattern.globMatches("[abc", "[abc"))
        #expect(NamePattern.globMatches("a[", "a["))
        #expect(!NamePattern.globMatches("a", "[abc"))
        #expect(NamePattern.globMatches("[", "["))
        #expect(NamePattern.globMatches("[]", "[]"))
    }

    @Test func aClosingBracketFirstInAClassIsAMemberOfIt() {
        #expect(NamePattern.globMatches("]", "[]]"))
        #expect(NamePattern.globMatches("a", "[]a]"))
        #expect(NamePattern.globMatches("]", "[]a]"))
        #expect(!NamePattern.globMatches("]", "[!]]"))
        #expect(NamePattern.globMatches("x", "[!]]"))
    }

    @Test func charactersThatAreSpecialInRegularExpressionsStayOrdinary() {
        for name in ["a+b.mov", "take(1).mov", "price$5", "^start", "a|b", "a{2}", "a.b", #"a\b"#, "100%", "x~y", "a&b"] {
            #expect(NamePattern.globMatches(name, name), "\(name) should match itself")
        }
        #expect(!NamePattern.globMatches("aab.mov", "a+b.mov"))
        #expect(!NamePattern.globMatches("axb", "a.b"))
        #expect(!NamePattern.globMatches("a", "a|b"))
        #expect(!NamePattern.globMatches("aa", "a{2}"))
        #expect(!NamePattern.globMatches("start", "^start"))
    }

    @Test func matchingIsCaseSensitive() {
        #expect(!NamePattern.globMatches("Clip.mov", "clip.mov"))
        #expect(!NamePattern.globMatches("CLIP.MOV", "*.mov"))
        #expect(!NamePattern.globMatches("B.txt", "[a-c].txt"))
    }

    @Test func thePatternMustCoverTheWholeName() {
        #expect(!NamePattern.globMatches("A001_C002.mov", "A001"))
        #expect(!NamePattern.globMatches("A001_C002.mov", "C002.mov"))
        #expect(NamePattern.globMatches("A001_C002.mov", "A001*"))
    }

    @Test func aQuestionMarkAndAStarMatchALineBreak() {
        #expect(NamePattern.globMatches("a\nb", "a?b"))
        #expect(NamePattern.globMatches("a\nb", "a*"))
        #expect(!NamePattern.globMatches("a\r\nb", "a?b"))
    }

    @Test func aBackwardsRangeMatchesNothingAndItsNegationMatchesAnything() {
        #expect(!NamePattern.globMatches("a", "[b-a]"))
        #expect(!NamePattern.globMatches("b", "[b-a]"))
        #expect(NamePattern.globMatches("q", "[!b-a]"))
    }

    @Test func accentedNamesMatchWhicheverWayTheirCharactersAreStored() {
        // macOS volumes can hold "é" as one character or as "e" followed by a combining accent,
        // and a typed list or an EDL may use the other form
        let composed = "caf\u{E9}.mov", decomposed = "cafe\u{301}.mov"
        #expect(NamePattern.globMatches(decomposed, composed))
        #expect(NamePattern.globMatches(composed, decomposed))
        #expect(NamePattern.globMatches(decomposed, "caf?.mov"))
    }

    // MARK: The same answers as Python

    static let patterns: [String] = [
        // No wildcards
        "clip.mov", "A001_C002", "clip", "Clip.mov", "CLIP.MOV", "my clip.mov", "a+b.mov", "take(1).mov",
        "price$5", "^start", "a|b", "a{2}", "a.b", #"a\b"#, "x~y", "a&b", "100%", "#tag", "\u{E9}t\u{E9}.mov",
        "日本語", "😀.mov", ".hidden", "a b", " a", "a ", "a.b.c", "", ".", "-", "!", "]",
        // Stars
        "*", "*.mov", "A001*", "*C002*", "A*_C*.mov", "**", "a**b", "*.*", "*.MOV", ".*", "*.", "a*b*c",
        // Question marks
        "?", "clip.mo?", "A00?_C002.mov", "????", "a?c", "?*", "*?", "clip?.mov",
        // Classes
        "[abc].txt", "[a-c].txt", "[!x].txt", "[!a-c]1", "clip[1].mov", "clip[12].mov", "clip[0-9].mov",
        "[]]", "[]a]", "[!]]", "[!]a]x", "[a-]", "[-a]", #"[a\]"#, "[^a]", "[!^a]", "[[]", "[]", "[!]", "[",
        "[abc", "a[", "a[b", "[b-a]", "[!b-a]", "[a-c-e]", "[--a]", "[a-cd-f]", "[z-a]x", "[.]", "[*]", "[?]",
        "[a*]b", "[[:alpha:]]", "[a&&b]", "[a~~b]", "[a||b]", "[a--b]", "[A-Z]*", "[a-z]*", "[0-9][0-9]",
        "[!0-9]*", "x[!]", "[b-a!x]", "[b-a!-z]", "[!-a]", "[!a-]", "[]-a]", "[!]-a]", "[a-c][d-f]", "[!!]",
        "[a-cz-ab-d]", "[xz-ab]", #"[\-a]"#, #"[a\-c]"#, "[ ]a", "[a-z0-9_]*.mov", "*[0-9].mov", "*[!0-9].mov",
    ]

    static let names: [String] = [
        "clip.mov", "clip.mov.bak", "Clip.mov", "CLIP.MOV", "clip", "clip1.mov", "clip2.mov", "clip[1].mov",
        "clip[12].mov", "clip9.mov", "clipX.mov", "A001_C002.mov", "A001_C002", "A001_C002_2209AB.mov",
        "A002_C002.mov", "my clip.mov", "a+b.mov", "aab.mov", "take(1).mov", "take1.mov", "price$5", "price",
        "^start", "start", "a|b", "a", "b", "a{2}", "aa", "a.b", "axb", #"a\b"#, "x~y", "a&b", "100%", "#tag",
        "\u{E9}t\u{E9}.mov", "日本語", "日本語.txt", "😀.mov", ".hidden", ".", "..", "a b", " a", "a ", "a.b.c",
        "a.txt", "b.txt", "c.txt", "d.txt", "x.txt", "].txt", "-", "]", "[", "!", "^", "a1", "d1", "x1", "ax",
        "]x", "abc", "[abc", "a[", "a[b", "ab", "e", "c", "d", "f", "-x", "zx", "x", "*", "?", "a*b", "[a]", ":",
        "&", "~", "|", "A1", "Zebra", "zebra", "09", "12", "1a", "_", "", "line\nbreak", "tab\there", #"\"#, "!x",
        "z", "-z", "q", "[]", "[!]", "x[!]", "x!", "bd", "cf", "ag", " a", "abXc", "a.b.mov", "a_9.mov", "a_x.mov",
    ]

    /// Asks Python which names each pattern matches.
    ///
    /// `expression` is Python code using `n` for the name and `p` for the pattern.
    static func pythonAnswers(_ expression: String, patterns: [String], names: [String]) throws -> [[Bool]] {
        let input = try JSONSerialization.data(withJSONObject: ["patterns": patterns, "names": names])
        return try PythonReference.json([[Bool]].self, """
            import fnmatch, json, warnings
            warnings.simplefilter("ignore")
            data = json.load(sys.stdin)
            print(json.dumps([[bool(\(expression)) for n in data["names"]] for p in data["patterns"]]))
            """, input: String(decoding: input, as: UTF8.self))
    }

    /// The pattern and name pairs where Swift and Python disagree, written out for the failure message.
    static func disagreements(patterns: [String], names: [String], python: [[Bool]],
                              swift: (_ name: String, _ pattern: String) -> Bool) -> [String] {
        var found: [String] = []
        for (row, pattern) in patterns.enumerated() {
            for (column, name) in names.enumerated() where swift(name, pattern) != python[row][column] {
                found.append("pattern \(pattern.debugDescription) name \(name.debugDescription): Python says \(python[row][column])")
            }
        }
        return found
    }

    // MARK: Names without their extension

    @Test func theExtensionStartsAtTheLastDotAndLeadingDotsDoNotCount() {
        #expect(NamePattern.nameWithoutExtension("clip.mov") == "clip")
        #expect(NamePattern.nameWithoutExtension("A001.C002.mov") == "A001.C002")
        #expect(NamePattern.nameWithoutExtension("clip") == "clip")
        #expect(NamePattern.nameWithoutExtension(".hidden") == ".hidden")
        #expect(NamePattern.nameWithoutExtension("..hidden") == "..hidden")
        #expect(NamePattern.nameWithoutExtension(".hidden.txt") == ".hidden")
        #expect(NamePattern.nameWithoutExtension("clip.") == "clip")
        #expect(NamePattern.nameWithoutExtension(".") == ".")
        #expect(NamePattern.nameWithoutExtension("") == "")
    }

    // MARK: Regular expressions Apple's engine rejects

    @Test func aRegularExpressionAppleAcceptsHasNoError() {
        #expect(NamePattern.regexError(in: #"A\d{3}_C\d{3}"#) == nil)
        #expect(NamePattern.regexError(in: "clip") == nil)
    }

    @Test func aRegularExpressionAppleRejectsIsExplained() throws {
        let message = try #require(NamePattern.regexError(in: "[unclosed"))
        #expect(!message.isEmpty)
        // Python's named groups are a common pattern Apple's engine does not read
        #expect(NamePattern.regexError(in: "(?P<reel>A\\d+)") != nil)
    }
}

extension SearchPythonTests {
    /// Glob patterns and extensions, checked against Python's own `fnmatch` and `os.path.splitext`.
    @Suite struct Patterns {
        @Test func aGlobMatchesTheNamesPythonsFnmatchMatches() throws {
            let patterns = NamePatternTests.patterns, names = NamePatternTests.names
            let python = try NamePatternTests.pythonAnswers("fnmatch.fnmatch(n, p)", patterns: patterns, names: names)
            let wrong = NamePatternTests.disagreements(patterns: patterns, names: names, python: python) { name, pattern in
                NamePattern.globMatches(name, pattern)
            }
            #expect(wrong.isEmpty, "\(wrong.count) differences, such as: \(wrong.prefix(15))")
        }

        @Test func aFileListPatternMatchesTheNamesThePythonToolMatches() throws {
            // The rule the Python tool uses for a file list: the pattern, or the pattern followed by a star
            let patterns = NamePatternTests.patterns, names = NamePatternTests.names
            let python = try NamePatternTests.pythonAnswers(#"fnmatch.fnmatch(n, p) or fnmatch.fnmatch(n, p + "*")"#,
                                                            patterns: patterns, names: names)
            let wrong = NamePatternTests.disagreements(patterns: patterns, names: names, python: python) { name, pattern in
                NamePattern.globMatches(name, pattern) || NamePattern.globMatches(name, pattern + "*")
            }
            #expect(wrong.isEmpty, "\(wrong.count) differences, such as: \(wrong.prefix(15))")
            // The prefix match the plan keeps exactly
            #expect(NamePattern.globMatches("clip.mov.bak", "clip.mov" + "*"))
            #expect(NamePattern.globMatches("A001_C002.mov", "A001_C002" + "*"))
        }

        @Test func patternsMadeAtRandomFromTheAwkwardCharactersAgreeWithPython() throws {
            // Classes are where fnmatch has its odd corners: ranges, hyphens, brackets and "!" in every position
            var generator = SearchTestRandom(seed: 20261215)
            let alphabet: [Character] = ["a", "b", "c", "d", "-", "-", "[", "[", "]", "]", "!", "*", "?", "^", #"\"#, ".", "z"]
            var patterns: [String] = []
            for _ in 0..<600 {
                let length = 1 + generator.next(below: 8)
                patterns.append(String((0..<length).map { _ in alphabet[generator.next(below: alphabet.count)] }))
            }
            let nameAlphabet: [Character] = ["a", "b", "c", "d", "z", "-", "[", "]", "!", "^", #"\"#, ".", "*", "?"]
            var names: [String] = nameAlphabet.map { String($0) } + [""]
            for _ in 0..<80 {
                let length = 1 + generator.next(below: 4)
                names.append(String((0..<length).map { _ in nameAlphabet[generator.next(below: nameAlphabet.count)] }))
            }
            let python = try NamePatternTests.pythonAnswers("fnmatch.fnmatch(n, p)", patterns: patterns, names: names)
            let wrong = NamePatternTests.disagreements(patterns: patterns, names: names, python: python) { name, pattern in
                NamePattern.globMatches(name, pattern)
            }
            #expect(wrong.isEmpty, "\(wrong.count) differences, such as: \(wrong.prefix(15))")
        }

        @Test func namesLoseTheSameExtensionAsInPython() throws {
            let names = ["clip.mov", "A001.C002.mov", "clip", ".hidden", "..hidden", "...", ".hidden.txt", "clip.", "clip..",
                         ".", "..", "a.b.c.d", "archive.tar.gz", "name with space.wav", "日本語.txt", "x.", ".a.", "a..b", ". .x"]
            let expected = try PythonReference.json([String].self, """
                import json, os
                print(json.dumps([os.path.splitext(name)[0] for name in sys.argv[1:]]))
                """, arguments: names)
            #expect(names.map(NamePattern.nameWithoutExtension) == expected)
        }
    }
}

/// A small repeatable random number generator, so a failing random case can be run again.
struct SearchTestRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(below bound: Int) -> Int {
        // The constants of Knuth's MMIX generator
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(bound))
    }
}
