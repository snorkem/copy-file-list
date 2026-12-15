import CopyFileListKit
import Foundation
import Testing

/// A burn-in name with no exact match is tried again with the characters text recognition confuses
/// treated as the same.
@Suite struct FileFinderLookAlikeTests {
    static func tree() throws -> TempTree {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/230915_T01.WAV", "src/MVI_0011_S5B8.MXF", "src/Interview Cam B.MP4",
                                          "src/A001.mov", "src/sub/A001.wav", "src/A002.mov"])
        return tree
    }

    func lookAlikes(_ name: String, in tree: TempTree, mode: MatchMode = .name, filters: SearchFilters = SearchFilters(),
                    firstMatchOnly: Bool = false) -> [String] {
        let finder = SearchTestSupport.finder(tree, mode: mode, filters: filters, firstMatchOnly: firstMatchOnly)
        return SearchTestSupport.paths(finder.findLookAlikes(name).files, in: tree)
    }

    @Test func zeroAndTheLetterOAreTheSame() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("230915_TO1.WAV", in: tree) == ["src/230915_T01.WAV"])
        #expect(lookAlikes("23O915_T01.WAV", in: tree) == ["src/230915_T01.WAV"])
    }

    @Test func oneAndTheLettersAndBarThatLookLikeItAreTheSame() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("MVI_00I1_S5B8.MXF", in: tree) == ["src/MVI_0011_S5B8.MXF"])
        #expect(lookAlikes("MVl_00l1_S5B8.MXF", in: tree) == ["src/MVI_0011_S5B8.MXF"])
        // Apple's text recognition reads a small L as a bar now and then
        #expect(lookAlikes("MV|_OO|1_S5B8.MXF", in: tree) == ["src/MVI_0011_S5B8.MXF"])
    }

    @Test func caseAndSpacesAreIgnored() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("interviewcamb.mp4", in: tree) == ["src/Interview Cam B.MP4"])
        #expect(lookAlikes("INTERV1EW  CAM B.MP4", in: tree) == ["src/Interview Cam B.MP4"])
    }

    @Test func aNameWithAnExtensionIsComparedWithWholeFileNames() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("AOO1.mov", in: tree) == ["src/A001.mov"])
        #expect(lookAlikes("AOO1.mxf", in: tree) == [])
    }

    @Test func aNameWithoutAnExtensionMatchesAnyExtension() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("AOOI", in: tree) == ["src/A001.mov", "src/sub/A001.wav"])
        #expect(lookAlikes("interview cam b", in: tree) == ["src/Interview Cam B.MP4"])
        // The whole name before the extension, not the start of it
        #expect(lookAlikes("AOO", in: tree) == [])
    }

    @Test func aDottedNameIsComparedWithWholeFileNamesOnlyAsInPython() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001.C002.mov", "src/A001.C003"])
        // Unlike an exact search, a look-alike search does not try a dotted name again as a name
        // without an extension. This is the Python rule, unchanged.
        #expect(lookAlikes("AOO1.COO2", in: tree) == [])
        #expect(lookAlikes("AOO1.COO3", in: tree) == ["src/A001.C003"])
    }

    @Test func otherDifferencesStillCount() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("A003.mov", in: tree) == [])
        #expect(lookAlikes("230915_T02.WAV", in: tree) == [])
    }

    @Test func anExactSearchDoesNotUseLookAlikes() throws {
        let tree = try Self.tree()
        let finder = SearchTestSupport.finder(tree, mode: .name)
        #expect(finder.find("230915_TO1.WAV").files.isEmpty)
        #expect(finder.find("interviewcamb.mp4").files.isEmpty)
    }

    @Test func theFiltersApplyAndAreCounted() throws {
        let tree = try TempTree()
        try tree.file("src/A001.mov", bytes: 10)
        try tree.file("src/A001.tmp", bytes: 10)
        try tree.file("src/A001.mxf", bytes: 1024 * 1024 + 1)
        try tree.file("src/A001.wav", bytes: 10)
        let filters = SearchFilters(excludePatterns: ["*.tmp"], maxSizeMB: 1)
        let outcome = SearchTestSupport.finder(tree, mode: .name, filters: filters).findLookAlikes("AOOI")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/A001.mov", "src/A001.wav"])
        #expect(outcome.excluded == 1)
        #expect(outcome.tooLarge == 1)
    }

    @Test func firstMatchOnlyStopsAtTheFirstFileThatPassesTheFilters() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/A001.tmp", "one/sub/A001.wav", "two/A001.mov"])
        let filters = SearchFilters(excludePatterns: ["*.tmp"])
        let finder = SearchTestSupport.finder(tree, sources: ["one", "two"], mode: .name, filters: filters, firstMatchOnly: true)
        let outcome = finder.findLookAlikes("AOOI")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["one/sub/A001.wav"])
        #expect(outcome.excluded == 1)
    }

    @Test func matchesComeFromEverySourceInOrder() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["two/A001.mov", "one/A001.mov"])
        let finder = SearchTestSupport.finder(tree, sources: ["two", "one"], mode: .name)
        #expect(SearchTestSupport.paths(finder.findLookAlikes("A0O1.MOV").files, in: tree) == ["two/A001.mov", "one/A001.mov"])
    }

    @Test func aLookAlikeSearchWritesNothingToTheLog() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        let finder = SearchTestSupport.finder(tree, mode: .name, log: log)
        #expect(!finder.findLookAlikes("AOOI").files.isEmpty)
        // The run reports look-alike matches itself, after the search
        #expect(log.messages.isEmpty)
    }

    @Test func itWorksWhateverTheFinderMatchesBy() throws {
        let tree = try Self.tree()
        #expect(lookAlikes("AOOI", in: tree, mode: .glob) == ["src/A001.mov", "src/sub/A001.wav"])
        #expect(lookAlikes("AOO1.mov", in: tree, mode: .regex) == ["src/A001.mov"])
    }
}
