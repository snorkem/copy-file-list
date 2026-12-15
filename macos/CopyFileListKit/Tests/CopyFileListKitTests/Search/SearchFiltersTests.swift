import CopyFileListKit
import Foundation
import Testing

@Suite struct SearchFiltersTests {
    // MARK: Exclude patterns

    @Test func withNoPatternsNothingIsExcluded() {
        #expect(!SearchFilters().excludes(fileName: "clip.mov"))
        #expect(!SearchFilters(excludeUsesRegex: true).excludes(fileName: "clip.mov"))
    }

    @Test func aGlobExcludePatternMustCoverTheWholeName() {
        let filters = SearchFilters(excludePatterns: ["*.tmp", "proxy_*", "clip"])
        #expect(filters.excludes(fileName: "render.tmp"))
        #expect(filters.excludes(fileName: "proxy_A001.mov"))
        #expect(filters.excludes(fileName: "clip"))
        // Unlike a file-list pattern, an exclude pattern is not also tried as a prefix
        #expect(!filters.excludes(fileName: "clip.mov"))
        #expect(!filters.excludes(fileName: "render.tmp.bak"))
        #expect(!filters.excludes(fileName: "A001.mov"))
    }

    @Test func aGlobExcludePatternIsCaseSensitive() {
        let filters = SearchFilters(excludePatterns: ["*.tmp"])
        #expect(!filters.excludes(fileName: "RENDER.TMP"))
    }

    @Test func aGlobExcludePatternWithBracketsIsAClassNotAName() {
        // Python's rule is kept: here the exact name gets no special treatment
        let filters = SearchFilters(excludePatterns: ["clip[1].mov"])
        #expect(filters.excludes(fileName: "clip1.mov"))
        #expect(!filters.excludes(fileName: "clip[1].mov"))
    }

    @Test func aRegexExcludePatternMatchesAnywhereInTheName() {
        let filters = SearchFilters(excludePatterns: [#"_proxy\."#, "^temp"], excludeUsesRegex: true)
        #expect(filters.excludes(fileName: "A001_proxy.mov"))
        #expect(filters.excludes(fileName: "temp_render.mov"))
        #expect(!filters.excludes(fileName: "A001.mov"))
        #expect(!filters.excludes(fileName: "a_temp.mov"))
        // Case matters here too
        #expect(!filters.excludes(fileName: "A001_PROXY.mov"))
    }

    @Test func aPatternIsReadAsARegexOnlyWhenAskedTo() {
        #expect(!SearchFilters(excludePatterns: [#"\.tmp$"#]).excludes(fileName: "render.tmp"))
        #expect(SearchFilters(excludePatterns: [#"\.tmp$"#], excludeUsesRegex: true).excludes(fileName: "render.tmp"))
        #expect(!SearchFilters(excludePatterns: ["*.tmp"], excludeUsesRegex: true).excludes(fileName: "render.tmp"))
    }

    @Test func anInvalidRegexExcludePatternIsIgnored() {
        let filters = SearchFilters(excludePatterns: ["[unclosed", "proxy"], excludeUsesRegex: true)
        #expect(filters.excludes(fileName: "A001_proxy.mov"))
        #expect(!filters.excludes(fileName: "[unclosed"))
    }

    @Test func changingThePatternsChangesWhatIsExcluded() {
        var filters = SearchFilters(excludePatterns: ["*.tmp"])
        filters.excludePatterns = ["*.bak"]
        #expect(filters.excludes(fileName: "a.bak"))
        #expect(!filters.excludes(fileName: "a.tmp"))

        filters.excludePatterns = ["bak$"]
        #expect(!filters.excludes(fileName: "a.bak"))
        filters.excludeUsesRegex = true
        #expect(filters.excludes(fileName: "a.bak"))
    }

    @Test func anAccentedNameIsExcludedHoweverItsCharactersAreStored() {
        let filters = SearchFilters(excludePatterns: ["caf\u{E9}*"])
        #expect(filters.excludes(fileName: "cafe\u{301}.mov"))
    }

    // MARK: The size limit

    static let megabyte = 1024 * 1024

    @Test func aFileOverTheLimitIsTooLarge() throws {
        let tree = try TempTree()
        let atLimit = try tree.file("at-limit.bin", bytes: Self.megabyte)
        let overLimit = try tree.file("over-limit.bin", bytes: Self.megabyte + 1)
        let filters = SearchFilters(maxSizeMB: 1)
        // Python compares with "greater than", so a file of exactly the limit is kept
        #expect(!filters.isTooLarge(atLimit))
        #expect(filters.isTooLarge(overLimit))
    }

    @Test func withNoLimitNothingIsTooLarge() throws {
        let tree = try TempTree()
        let file = try tree.file("big.bin", bytes: 3 * Self.megabyte)
        #expect(!SearchFilters().isTooLarge(file))
        // The Python tool's "0 for no limit"
        #expect(!SearchFilters(maxSizeMB: 0).isTooLarge(file))
    }

    @Test func aLinkIsMeasuredByTheFileItPointsTo() throws {
        let tree = try TempTree()
        let big = try tree.file("big.bin", bytes: 2 * Self.megabyte)
        let link = tree.url("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: big)
        #expect(SearchFilters(maxSizeMB: 1).isTooLarge(link))
    }

    @Test func aFileThatCannotBeMeasuredIsNotCalledTooLarge() throws {
        let tree = try TempTree()
        #expect(!SearchFilters(maxSizeMB: 1).isTooLarge(tree.url("missing.bin")))
    }

    // MARK: Both together

    @Test func theVerdictChecksTheExcludePatternsBeforeTheSize() throws {
        let tree = try TempTree()
        let small = try tree.file("small.mov", bytes: 10)
        let big = try tree.file("big.mov", bytes: Self.megabyte + 1)
        let bigTemp = try tree.file("big.tmp", bytes: Self.megabyte + 1)
        let filters = SearchFilters(excludePatterns: ["*.tmp"], maxSizeMB: 1)
        #expect(filters.verdict(for: small) == .kept)
        #expect(filters.verdict(for: big) == .tooLarge)
        #expect(filters.verdict(for: bigTemp) == .excluded)
    }

    @Test func theVerdictSaysWhenAFilesSizeCannotBeRead() throws {
        let tree = try TempTree()
        let missing = tree.url("missing.mov")
        #expect(SearchFilters(maxSizeMB: 1).verdict(for: missing) == .unreadable)
        // The size is only read when there is a limit
        #expect(SearchFilters().verdict(for: missing) == .kept)
        #expect(SearchFilters(excludePatterns: ["missing*"], maxSizeMB: 1).verdict(for: missing) == .excluded)
    }
}

extension SearchPythonTests {
    @Suite struct Filters {
        @Test func excludePatternsExcludeTheFilesThePythonToolExcludes() throws {
            let names = ["render.tmp", "RENDER.TMP", "proxy_A001.mov", "A001_proxy.mov", "clip", "clip.mov", "clip1.mov",
                         "clip[1].mov", ".DS_Store", "notes.txt", "a.b.c", "temp_render.mov", "Thumbs.db", "A001.mov"]
            let globs = [["*.tmp"], ["proxy_*"], ["clip"], ["clip[1].mov"], [".*"], ["*.txt", "*.db"], ["[A-Z]*"], ["?.?.?"], ["*"]]
            let regexes = [[#"\.tmp$"#], ["proxy"], ["^clip$"], ["[unclosed", "notes"], [#"^\."#], [#"\d{3}"#], ["(?i)tmp"], ["("]]
            for (useRegex, patternLists) in [(false, globs), (true, regexes)] {
                let input = try JSONSerialization.data(withJSONObject: ["names": names, "lists": patternLists, "regex": useRegex])
                let expected = try PythonReference.json([[Bool]].self, """
                    import json, logging, warnings
                    warnings.simplefilter("ignore")
                    import copy_file_list
                    data = json.load(sys.stdin)
                    finder = copy_file_list.FileFinder(copy_file_list.Logger("/nonexistent/run.log", dry_run=True), use_regex=data["regex"])
                    print(json.dumps([[bool(finder._should_exclude("/some/folder/" + name, patterns)) for name in data["names"]]
                                      for patterns in data["lists"]]))
                    """, input: String(decoding: input, as: UTF8.self))
                for (row, patterns) in patternLists.enumerated() {
                    let filters = SearchFilters(excludePatterns: patterns, excludeUsesRegex: useRegex)
                    #expect(names.map { filters.excludes(fileName: $0) } == expected[row], "patterns \(patterns), regex \(useRegex)")
                }
            }
        }
    }
}
