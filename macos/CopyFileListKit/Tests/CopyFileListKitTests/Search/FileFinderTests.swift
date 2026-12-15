import CopyFileListKit
import Foundation
import Testing

/// Shared by the search tests.
enum SearchTestSupport {
    /// A finder over folders of a test tree.
    static func finder(_ tree: TempTree, sources: [String] = ["src"], mode: MatchMode,
                       filters: SearchFilters = SearchFilters(), firstMatchOnly: Bool = false,
                       log: any RunLogging = NoLog()) -> FileFinder {
        let index = FileIndex(sources: sources.map { tree.url($0) })
        return FileFinder(index: index, mode: mode, filters: filters, firstMatchOnly: firstMatchOnly, log: log)
    }

    /// Files as paths inside the tree, in the order given.
    static func paths(_ files: [URL], in tree: TempTree) -> [String] {
        files.map { String($0.path.dropFirst(tree.root.path.count + 1)) }
    }

    /// Creates empty-ish files at the given paths of a tree.
    static func fill(_ tree: TempTree, _ paths: [String]) throws {
        for path in paths { try tree.file(path) }
    }
}

// MARK: - Which way an input is matched

@Suite struct MatchModeTests {
    static let file = URL(fileURLWithPath: "/tmp/input")

    @Test func aFileListIsMatchedAsGlobPatterns() {
        #expect(MatchMode(input: .fileList(Self.file), useRegex: false) == .glob)
        #expect(MatchMode(input: .names(["A001"]), useRegex: false) == .glob)
    }

    @Test func aFileListWithTheRegexOptionIsMatchedAsRegularExpressions() {
        #expect(MatchMode(input: .fileList(Self.file), useRegex: true) == .regex)
        #expect(MatchMode(input: .names(["A001"]), useRegex: true) == .regex)
    }

    @Test func edlAndBurnInNamesAreMatchedAsNamesWhateverTheRegexOption() {
        // The Python tool does not use -r for matching these; it still uses it for exclude patterns
        for useRegex in [false, true] {
            #expect(MatchMode(input: .edl(Self.file), useRegex: useRegex) == .name)
            #expect(MatchMode(input: .burnInNames(Self.file), useRegex: useRegex) == .name)
            #expect(MatchMode(input: .burnInVideo(Self.file, boxes: [], scanOnly: false), useRegex: useRegex) == .name)
        }
    }
}

// MARK: - File lists

/// A file list is matched as case-sensitive glob patterns, each also tried as a prefix.
@Suite struct FileFinderGlobTests {
    static func tree() throws -> TempTree {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001_C002.mov", "src/A001_C003.mov", "src/clip.mov", "src/clip.mov.bak",
                                          "src/notes.txt", "src/sub/A001_C002.wav"])
        return tree
    }

    func find(_ pattern: String, in tree: TempTree) -> [String] {
        let finder = SearchTestSupport.finder(tree, mode: .glob)
        return SearchTestSupport.paths(finder.find(pattern).files, in: tree)
    }

    @Test func aListedNameFindsTheFileOfThatName() throws {
        let tree = try Self.tree()
        #expect(find("A001_C002.mov", in: tree) == ["src/A001_C002.mov"])
        #expect(find("notes.txt", in: tree) == ["src/notes.txt"])
        #expect(find("missing.mov", in: tree) == [])
    }

    @Test func aListedNameAlsoMatchesAsAPrefix() throws {
        let tree = try Self.tree()
        // Kept exactly as in Python: a name finds every file that starts with it
        #expect(find("A001_C002", in: tree) == ["src/A001_C002.mov", "src/sub/A001_C002.wav"])
        #expect(find("clip.mov", in: tree) == ["src/clip.mov", "src/clip.mov.bak"])
        #expect(find("A001", in: tree) == ["src/A001_C002.mov", "src/A001_C003.mov", "src/sub/A001_C002.wav"])
        // A prefix, not any part of the name
        #expect(find("C002", in: tree) == [])
    }

    @Test func aFileListIsCaseSensitive() throws {
        let tree = try Self.tree()
        #expect(find("a001_c002.mov", in: tree) == [])
        #expect(find("A001_C002.MOV", in: tree) == [])
        #expect(find("CLIP", in: tree) == [])
    }

    @Test func wildcardsAreRead() throws {
        let tree = try Self.tree()
        #expect(find("*.txt", in: tree) == ["src/notes.txt"])
        #expect(find("A001_C00?.mov", in: tree) == ["src/A001_C002.mov", "src/A001_C003.mov"])
        #expect(find("A001_C00[3-9]*", in: tree) == ["src/A001_C003.mov"])
        #expect(find("*C002*", in: tree) == ["src/A001_C002.mov", "src/sub/A001_C002.wav"])
        // The prefix rule applies to a pattern too: "*.mov" is also tried as "*.mov*"
        #expect(find("*.mov", in: tree) == ["src/A001_C002.mov", "src/A001_C003.mov", "src/clip.mov", "src/clip.mov.bak"])
    }

    @Test func aListedNameWithBracketsMatchesTheFileOfExactlyThatName() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/clip[1].mov", "src/clip1.mov", "src/clip2.mov", "src/[draft] cut.mov"])
        // Python reads the brackets as a class only, so it misses the file that is named exactly so
        #expect(find("clip[1].mov", in: tree) == ["src/clip1.mov", "src/clip[1].mov"])
        #expect(find("[draft] cut.mov", in: tree) == ["src/[draft] cut.mov"])
        // Brackets still work as a class
        #expect(find("clip[12].mov", in: tree) == ["src/clip1.mov", "src/clip2.mov"])
    }

    @Test func aPatternWithASlashFindsNothing() throws {
        let tree = try Self.tree()
        #expect(find("sub/A001_C002.wav", in: tree) == [])
        #expect(find("src/clip.mov", in: tree) == [])
    }

    @Test func matchesComeFromEverySourceInTheOrderTheSourcesWereGiven() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["zeta/x.mov", "alpha/x.mov", "alpha/sub/x.mxf"])
        let finder = SearchTestSupport.finder(tree, sources: ["zeta", "alpha"], mode: .glob)
        #expect(SearchTestSupport.paths(finder.find("x").files, in: tree) == ["zeta/x.mov", "alpha/x.mov", "alpha/sub/x.mxf"])
    }

    @Test func anAccentedNameIsFoundHoweverTheDiskStoresIt() throws {
        let tree = try TempTree()
        // Stored with a separate combining accent, as volumes written by older systems hold it
        try tree.file("src/cafe\u{301} final.mov")
        #expect(find("caf\u{E9} final.mov", in: tree).count == 1)
        #expect(find("caf\u{E9}", in: tree).count == 1)
        #expect(find("caf? final.mov", in: tree).count == 1)
    }

    @Test func nothingIsCountedAsFilteredWithoutFilters() throws {
        let tree = try Self.tree()
        let outcome = SearchTestSupport.finder(tree, mode: .glob).find("A001")
        #expect(outcome.files.count == 3)
        #expect(outcome.excluded == 0)
        #expect(outcome.tooLarge == 0)
    }
}

// MARK: - EDL and burn-in names

/// EDL and burn-in names are matched as names: without case, and without wildcards.
@Suite struct FileFinderNameTests {
    static func tree() throws -> TempTree {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001_C002.mov", "src/A001_C002.wav", "src/A001_C002", "src/A001_C002_extra.mov",
                                          "src/clip.mov", "src/clip.mov.bak", "src/clip.mxf", "src/sub/Clip.MOV"])
        return tree
    }

    func find(_ name: String, in tree: TempTree, firstMatchOnly: Bool = false) -> [String] {
        let finder = SearchTestSupport.finder(tree, mode: .name, firstMatchOnly: firstMatchOnly)
        return SearchTestSupport.paths(finder.find(name).files, in: tree)
    }

    @Test func namesAreMatchedWithoutCase() throws {
        let tree = try Self.tree()
        #expect(find("a001_c002.MOV", in: tree) == ["src/A001_C002.mov"])
        #expect(find("CLIP.MXF", in: tree) == ["src/clip.mxf"])
        #expect(find("clip.mov", in: tree) == ["src/clip.mov", "src/sub/Clip.MOV"])
    }

    @Test func aNameWithAnExtensionFindsOnlyThatExactName() throws {
        let tree = try Self.tree()
        // No prefix matching here: clip.mov.bak is a different name
        #expect(find("clip.mxf", in: tree) == ["src/clip.mxf"])
        #expect(find("clip.mov.bak", in: tree) == ["src/clip.mov.bak"])
        #expect(find("A001_C002.mxf", in: tree) == [])
        #expect(find("A001_C00.mov", in: tree) == [])
    }

    @Test func aNameWithoutAnExtensionFindsEveryFileWithThatNameWhateverItsExtension() throws {
        let tree = try Self.tree()
        #expect(find("a001_c002", in: tree) == ["src/A001_C002", "src/A001_C002.mov", "src/A001_C002.wav"])
        #expect(find("CLIP", in: tree) == ["src/clip.mov", "src/clip.mxf", "src/sub/Clip.MOV"])
        // The whole name before the extension, not a prefix of it
        #expect(find("A001", in: tree) == [])
    }

    @Test func withFirstMatchOnlyANameWithoutAnExtensionFindsOneFile() throws {
        let tree = try Self.tree()
        #expect(find("a001_c002", in: tree, firstMatchOnly: true) == ["src/A001_C002"])
        #expect(find("clip", in: tree, firstMatchOnly: true) == ["src/clip.mov"])
    }

    @Test func aNameWithADotInsideStillFindsTheFileWithAnExtension() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001.C002.mov", "src/A001.C002.wav", "src/A001.C0020.mov"])
        // Python takes any dot to mean "has an extension" and finds nothing here
        #expect(find("A001.C002", in: tree) == ["src/A001.C002.mov", "src/A001.C002.wav"])
        #expect(find("a001.c002", in: tree, firstMatchOnly: true) == ["src/A001.C002.mov"])
        // A name with its real extension is still an exact name
        #expect(find("A001.C002.mov", in: tree) == ["src/A001.C002.mov"])
    }

    @Test func aFileOfExactlyTheDottedNameIsPreferred() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["first/B001.C002.mov", "second/B001.C002", "second/B001.C002.wav"])
        let finder = SearchTestSupport.finder(tree, sources: ["first", "second"], mode: .name)
        // The exact name is in the second source only. It still wins over the first source's file,
        // because the second try happens only when no file anywhere has the exact name.
        #expect(SearchTestSupport.paths(finder.find("b001.c002").files, in: tree) == ["second/B001.C002"])
    }

    @Test func theSecondTryForADottedNameIsNotUsedWhenTheExactFileWasFilteredOut() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/B001.C002", "src/B001.C002.mov"])
        let filters = SearchFilters(excludePatterns: ["B001.C002"])
        let outcome = SearchTestSupport.finder(tree, mode: .name, filters: filters).find("B001.C002")
        #expect(outcome.files.isEmpty)
        #expect(outcome.excluded == 1)
    }

    @Test func wildcardsAreNotRead() throws {
        let tree = try Self.tree()
        #expect(find("A001*", in: tree) == [])
        #expect(find("*", in: tree) == [])
        #expect(find("A001_C00?.mov", in: tree) == [])
        #expect(find("clip.m[ox][vf]", in: tree) == [])
    }

    @Test func aNameWithSpacesAmpersandsOrBracketsGetsALooserSecondTry() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/Tom & Jerry.mov", "src/Tom_&_Jerry.mov", "src/TOM-+-JERRY.MOV", "src/Tom & Jerry.wav",
                                          "src/Tom_and_Jerry.mov", "src/Tom && Jerry.mov"])
        // Each space, ampersand, bracket, plus, dot and hyphen of the name may be any one character
        #expect(find("tom & jerry.mov", in: tree) == ["src/TOM-+-JERRY.MOV", "src/Tom & Jerry.mov", "src/Tom_&_Jerry.mov"])
        #expect(find("Tom & Jerry", in: tree)
            == ["src/TOM-+-JERRY.MOV", "src/Tom & Jerry.mov", "src/Tom & Jerry.wav", "src/Tom_&_Jerry.mov"])
    }

    @Test func roundBracketsInANameAlsoMatchSquareOnes() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/Interview [Cam B].mov", "src/Interview (Cam B).mxf", "src/Interview Cam B.mov"])
        #expect(find("Interview (Cam B).mov", in: tree) == ["src/Interview [Cam B].mov"])
        #expect(find("interview (cam b)", in: tree) == ["src/Interview (Cam B).mxf", "src/Interview [Cam B].mov"])
    }

    @Test func theLooserTryAlsoWorksWhenTheNameStartsWithOneOfThoseCharacters() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/(1) take.mov", "src/[1] take.mov", "src/x1y take.mov", "src/(1) take.wav",
                                          "src/(12) take.mov", "src/sub/_1_ TAKE.mov"])
        #expect(find("(1) take.mov", in: tree) == ["src/(1) take.mov", "src/[1] take.mov", "src/x1y take.mov", "src/sub/_1_ TAKE.mov"])
        #expect(find("(1) take", in: tree, firstMatchOnly: true) == ["src/(1) take.mov"])
        #expect(find(" 1  take", in: tree)
            == ["src/(1) take.mov", "src/(1) take.wav", "src/[1] take.mov", "src/x1y take.mov", "src/sub/_1_ TAKE.mov"])
    }

    @Test func theLooserTryIsOnlyForNamesWithASpaceAmpersandOrRoundBracket() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001_C002.mov", "src/take[1].mov"])
        // A hyphen, plus, dot or square bracket alone does not bring it on, as in Python
        #expect(find("A001-C002.mov", in: tree) == [])
        #expect(find("A001+C002.mov", in: tree) == [])
        #expect(find("take.1..mov", in: tree) == [])
        #expect(find("take]1[.mov", in: tree) == [])
    }

    @Test func aNameThatMakesPythonsLooserTryFailIsMatchedAsItIsWritten() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/* take (1).mov", "src/x take (1).mov", "src/* take [1].mov", "src/what? (2).wav"])
        // In Python the star makes the second try an invalid pattern and the folder is abandoned.
        // Here the star and question mark are ordinary characters.
        #expect(find("* take (1).mov", in: tree) == ["src/* take (1).mov", "src/* take [1].mov"])
        #expect(find("what? (2)", in: tree) == ["src/what? (2).wav"])
        #expect(find("^$ {1} | \\ (x).mov", in: tree) == [])
    }

    @Test func aDottedNameWithSpacesGetsBothSecondTries() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/Scene_1.2.mov", "src/Scene_1.2_alt.mov"])
        #expect(find("Scene 1.2", in: tree) == ["src/Scene_1.2.mov"])
    }

    @Test func anAccentedNameIsFoundHoweverTheDiskStoresIt() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/cafe\u{301}.mov", "src/cafe\u{301} (1).mov"])
        #expect(find("CAF\u{C9}.MOV", in: tree).count == 1)
        #expect(find("caf\u{E9}", in: tree).count == 1)
        #expect(find("Caf\u{E9} (1).mov", in: tree).count == 1)
        #expect(find("cafe.mov", in: tree) == [])
    }

    @Test func aNameWithASlashFindsNothing() throws {
        let tree = try Self.tree()
        #expect(find("sub/Clip.MOV", in: tree) == [])
        #expect(find("sub/Clip", in: tree) == [])
    }
}

// MARK: - File lists with regular expressions

@Suite struct FileFinderRegexTests {
    static func tree() throws -> TempTree {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001_C002.mov", "src/A001_C003.mov", "src/B001_C002.wav", "src/notes.txt"])
        return tree
    }

    func find(_ pattern: String, in tree: TempTree) -> [String] {
        let finder = SearchTestSupport.finder(tree, mode: .regex)
        return SearchTestSupport.paths(finder.find(pattern).files, in: tree)
    }

    @Test func aRegularExpressionMayMatchAnywhereInTheName() throws {
        let tree = try Self.tree()
        #expect(find("C002", in: tree) == ["src/A001_C002.mov", "src/B001_C002.wav"])
        #expect(find("0", in: tree) == ["src/A001_C002.mov", "src/A001_C003.mov", "src/B001_C002.wav"])
    }

    @Test func anchorsAndClassesWork() throws {
        let tree = try Self.tree()
        #expect(find(#"^A\d{3}_C\d{3}\.mov$"#, in: tree) == ["src/A001_C002.mov", "src/A001_C003.mov"])
        #expect(find("^C002", in: tree) == [])
        #expect(find(#"\.(wav|txt)$"#, in: tree) == ["src/B001_C002.wav", "src/notes.txt"])
    }

    @Test func aRegularExpressionIsCaseSensitive() throws {
        let tree = try Self.tree()
        #expect(find("c002", in: tree) == [])
        #expect(find(#"\.MOV$"#, in: tree) == [])
        #expect(find(#"(?i)\.MOV$"#, in: tree) == ["src/A001_C002.mov", "src/A001_C003.mov"])
    }

    @Test func globWildcardsAreNotReadAsGlobs() throws {
        let tree = try Self.tree()
        // As a regular expression "notes.*" needs no dot, and "*.txt" is not valid at all
        #expect(find("notes.*", in: tree) == ["src/notes.txt"])
        #expect(find("*.txt", in: tree) == [])
    }

    @Test func anAccentedNameIsFoundHoweverTheDiskStoresIt() throws {
        let tree = try TempTree()
        try tree.file("src/cafe\u{301} final.mov")
        #expect(find("caf\u{E9}", in: tree).count == 1)
        #expect(find("^cafe\u{301} final", in: tree).count == 1)
        #expect(find("^caf. final", in: tree).count == 1)
    }

    @Test func anInvalidPatternIsReportedOnceAndFindsNothing() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/[abc.mov", "two/abc.mov"])
        let log = RecordingLog()
        let finder = SearchTestSupport.finder(tree, sources: ["one", "two"], mode: .regex, log: log)
        let outcome = finder.find("[abc")
        #expect(outcome.files.isEmpty)

        let reason = try #require(NamePattern.regexError(in: "[abc"))
        // The Python tool repeats the warning for every source folder. Once is enough.
        #expect(log.consoleMessages == ["Warning: Invalid regex pattern: [abc - Error: \(reason)"])
        #expect(log.messages == [
            "Processing pattern: [abc",
            "  Searching in: \(tree.url("one").path)",
            "Warning: Invalid regex pattern: [abc - Error: \(reason)",
            "    No matches found for pattern: [abc",
            "  Searching in: \(tree.url("two").path)",
            "    No matches found for pattern: [abc",
        ])
    }

    @Test func anInvalidPatternIsReportedEvenWhenNoSourceCouldBeSearched() throws {
        let tree = try TempTree()
        let log = RecordingLog()
        let finder = SearchTestSupport.finder(tree, sources: ["missing"], mode: .regex, log: log)
        #expect(finder.find("(").files.isEmpty)
        #expect(log.consoleMessages.count == 1)
        #expect(log.consoleMessages.first?.hasPrefix("Warning: Invalid regex pattern: ( - Error: ") == true)
    }
}
