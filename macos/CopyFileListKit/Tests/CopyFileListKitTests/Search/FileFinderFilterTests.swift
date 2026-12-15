import CopyFileListKit
import Foundation
import Testing

/// Exclude patterns and the size limit are applied to files whose names matched, in that order.
@Suite struct FileFinderFilterTests {
    static let megabyte = 1024 * 1024

    /// Small files, one temporary file, one large file, and one that is both.
    static func tree() throws -> TempTree {
        let tree = try TempTree()
        try tree.file("src/A001.mov", bytes: 10)
        try tree.file("src/A001.wav", bytes: 10)
        try tree.file("src/A001.tmp", bytes: 10)
        try tree.file("src/A001_big.mov", bytes: megabyte + 1)
        try tree.file("src/A001_big.tmp", bytes: megabyte + 1)
        try tree.file("src/other.tmp", bytes: 10)
        return tree
    }

    @Test func excludedFilesAreCountedAndNotReturned() throws {
        let tree = try Self.tree()
        let filters = SearchFilters(excludePatterns: ["*.tmp"])
        let outcome = SearchTestSupport.finder(tree, mode: .glob, filters: filters).find("A001")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/A001.mov", "src/A001.wav", "src/A001_big.mov"])
        #expect(outcome.excluded == 2)
        #expect(outcome.tooLarge == 0)
    }

    @Test func filesOverTheSizeLimitAreCountedSeparately() throws {
        let tree = try Self.tree()
        let filters = SearchFilters(excludePatterns: ["*.tmp"], maxSizeMB: 1)
        let outcome = SearchTestSupport.finder(tree, mode: .glob, filters: filters).find("A001")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/A001.mov", "src/A001.wav"])
        // The file that is both excluded and too large counts as excluded: that check comes first
        #expect(outcome.excluded == 2)
        #expect(outcome.tooLarge == 1)
    }

    @Test func theSizeLimitWorksOnItsOwn() throws {
        let tree = try Self.tree()
        let outcome = SearchTestSupport.finder(tree, mode: .glob, filters: SearchFilters(maxSizeMB: 1)).find("A001")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/A001.mov", "src/A001.tmp", "src/A001.wav"])
        #expect(outcome.excluded == 0)
        #expect(outcome.tooLarge == 2)
    }

    @Test func excludePatternsCanBeRegularExpressions() throws {
        let tree = try Self.tree()
        let filters = SearchFilters(excludePatterns: [#"\.tmp$"#, "_big"], excludeUsesRegex: true)
        for mode in [MatchMode.name, .regex] {
            let outcome = SearchTestSupport.finder(tree, mode: mode, filters: filters).find("A001")
            // By name "A001" is the whole name before the extension; as a regular expression it is any part
            #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/A001.mov", "src/A001.wav"])
            #expect(outcome.excluded == (mode == .name ? 1 : 3))
        }
    }

    @Test func onlyFilesWhoseNamesMatchedAreCounted() throws {
        let tree = try Self.tree()
        let filters = SearchFilters(excludePatterns: ["*.tmp"], maxSizeMB: 1)
        let outcome = SearchTestSupport.finder(tree, mode: .glob, filters: filters).find("A001.mov")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/A001.mov"])
        #expect(outcome.excluded == 0)
        #expect(outcome.tooLarge == 0)
    }

    @Test func aPatternWhoseOnlyMatchesWereFilteredGivesNoFiles() throws {
        let tree = try Self.tree()
        let filters = SearchFilters(excludePatterns: ["*.tmp"], maxSizeMB: 1)
        let finder = SearchTestSupport.finder(tree, mode: .glob, filters: filters)

        let large = finder.find("A001_big")
        #expect(large.files.isEmpty)
        #expect(large.excluded == 1)
        #expect(large.tooLarge == 1)

        let temporary = finder.find("other")
        #expect(temporary.files.isEmpty)
        #expect(temporary.excluded == 1)
        #expect(temporary.tooLarge == 0)
    }

    @Test func aMatchedFileWhoseSizeCannotBeReadIsDroppedWithoutBeingCounted() throws {
        let tree = try TempTree()
        try tree.file("src/real.mov", bytes: 10)
        try FileManager.default.createSymbolicLink(at: tree.url("src/ghost.mov"), withDestinationURL: tree.url("nowhere.mov"))

        let limited = SearchTestSupport.finder(tree, mode: .glob, filters: SearchFilters(maxSizeMB: 1)).find("*.mov")
        #expect(SearchTestSupport.paths(limited.files, in: tree) == ["src/real.mov"])
        #expect(limited.excluded == 0)
        #expect(limited.tooLarge == 0)

        // Without a size limit the size is never read, so the file is returned, as in Python
        let unlimited = SearchTestSupport.finder(tree, mode: .glob).find("*.mov")
        #expect(SearchTestSupport.paths(unlimited.files, in: tree) == ["src/ghost.mov", "src/real.mov"])
    }

    @Test func eachSearchCountsItsOwnFiles() throws {
        let tree = try Self.tree()
        let finder = SearchTestSupport.finder(tree, mode: .glob, filters: SearchFilters(excludePatterns: ["*.tmp"]))
        #expect(finder.find("A001").excluded == 2)
        // The counts are for one search. Adding them up over a run is the caller's job.
        #expect(finder.find("A001").excluded == 2)
        #expect(finder.find("other").excluded == 1)
    }
}

/// With "first match only", a search stops at the first file that passes the filters.
@Suite struct FileFinderFirstMatchTests {
    func find(_ pattern: String, in tree: TempTree, sources: [String] = ["src"], mode: MatchMode = .glob,
              filters: SearchFilters = SearchFilters()) -> FileFinder.Outcome {
        SearchTestSupport.finder(tree, sources: sources, mode: mode, filters: filters, firstMatchOnly: true).find(pattern)
    }

    @Test func aLaterSourceIsNotUsedOnceAnEarlierOneHasTheFile() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/x.mov", "two/x.mov", "three/x.mov"])
        let outcome = find("x.mov", in: tree, sources: ["two", "one", "three"])
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["two/x.mov"])
    }

    @Test func aLaterSourceIsUsedWhenTheEarlierOnesDoNotHaveTheFile() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/other.mov", "two/x.mov", "three/x.mov"])
        let outcome = find("x.mov", in: tree, sources: ["one", "two", "three"])
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["two/x.mov"])
    }

    @Test func insideASourceTheFirstFileInWalkOrderIsTaken() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/b/x.mov", "src/a/x.wav", "src/a/deep/x.aif"])
        #expect(SearchTestSupport.paths(find("x", in: tree).files, in: tree) == ["src/a/x.wav"])

        // A file in the folder itself comes before anything in its subfolders
        try tree.file("src/x.mxf")
        #expect(SearchTestSupport.paths(find("x", in: tree).files, in: tree) == ["src/x.mxf"])
    }

    @Test func whenTheFirstNameMatchIsFilteredTheNextOneIsUsed() throws {
        let tree = try TempTree()
        try tree.file("src/a/x.tmp", bytes: 10)
        try tree.file("src/b/x.mov", bytes: 2 * 1024 * 1024)
        try tree.file("src/c/x.wav", bytes: 10)
        try tree.file("src/d/x.tmp", bytes: 10)
        let outcome = find("x", in: tree, filters: SearchFilters(excludePatterns: ["*.tmp"], maxSizeMB: 1))
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["src/c/x.wav"])
        // Counted up to the file that was taken, and no further: the search stops there
        #expect(outcome.excluded == 1)
        #expect(outcome.tooLarge == 1)
    }

    @Test func whenASourceHasOnlyFilteredMatchesTheNextSourceIsUsed() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/x.tmp", "two/x.mov", "three/x.mov"])
        let outcome = find("x", in: tree, sources: ["one", "two", "three"], filters: SearchFilters(excludePatterns: ["*.tmp"]))
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["two/x.mov"])
        #expect(outcome.excluded == 1)
    }

    @Test func itAppliesToEveryWayOfMatching() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/clip.mov", "src/clip.wav", "src/sub/clip.mxf"])
        #expect(SearchTestSupport.paths(find("CLIP", in: tree, mode: .name).files, in: tree) == ["src/clip.mov"])
        #expect(SearchTestSupport.paths(find("^clip", in: tree, mode: .regex).files, in: tree) == ["src/clip.mov"])
        #expect(SearchTestSupport.paths(find("cl*", in: tree, mode: .glob).files, in: tree) == ["src/clip.mov"])
    }

    @Test func withoutItEveryMatchIsReturned() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/x.mov", "two/x.mov"])
        let outcome = SearchTestSupport.finder(tree, sources: ["one", "two"], mode: .glob).find("x.mov")
        #expect(SearchTestSupport.paths(outcome.files, in: tree) == ["one/x.mov", "two/x.mov"])
    }
}
