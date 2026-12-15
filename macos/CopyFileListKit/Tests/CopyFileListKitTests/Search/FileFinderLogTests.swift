import CopyFileListKit
import Foundation
import Testing

/// A search writes the same lines to the log file as the Python tool, and none to the console.
@Suite struct FileFinderLogTests {
    static func tree() throws -> TempTree {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001.mov", "src/B1.mov", "src/B2.mov", "src/B3.mov", "src/B4.mov", "src/sub/B5.mov"])
        return tree
    }

    @Test func aPatternThatIsFound() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, mode: .glob, log: log).find("A001.mov")
        #expect(log.messages == [
            "Processing pattern: A001.mov",
            "  Searching in: \(tree.url("src").path)",
            "    Found 1 files matching pattern: A001.mov",
            "      Match 1: A001.mov",
        ])
        #expect(log.consoleMessages.isEmpty)
    }

    @Test func aPatternWithThreeMatchesListsThemAll() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, mode: .glob, log: log).find("B[1-3]")
        #expect(log.messages == [
            "Processing pattern: B[1-3]",
            "  Searching in: \(tree.url("src").path)",
            "    Found 3 files matching pattern: B[1-3]",
            "      Match 1: B1.mov",
            "      Match 2: B2.mov",
            "      Match 3: B3.mov",
        ])
    }

    @Test func aPatternWithMoreThanThreeMatchesListsThreeAndCountsTheRest() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, mode: .glob, log: log).find("B")
        #expect(log.messages == [
            "Processing pattern: B",
            "  Searching in: \(tree.url("src").path)",
            "    Found 5 files matching pattern: B",
            "      Match 1: B1.mov",
            "      Match 2: B2.mov",
            "      Match 3: B3.mov",
            "      ... and 2 more",
        ])
        #expect(log.consoleMessages.isEmpty)
    }

    @Test func aPatternThatIsNotFound() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, mode: .glob, log: log).find("missing")
        #expect(log.messages == [
            "Processing pattern: missing",
            "  Searching in: \(tree.url("src").path)",
            "    No matches found for pattern: missing",
        ])
        #expect(log.consoleMessages.isEmpty)
    }

    @Test func everySourceIsListedWithWhatItGave() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/x.mov", "two/other.mov", "three/x.mov", "three/sub/x.wav"])
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, sources: ["one", "two", "three"], mode: .glob, log: log).find("x")
        #expect(log.messages == [
            "Processing pattern: x",
            "  Searching in: \(tree.url("one").path)",
            "    Found 1 files matching pattern: x",
            "      Match 1: x.mov",
            "  Searching in: \(tree.url("two").path)",
            "    No matches found for pattern: x",
            "  Searching in: \(tree.url("three").path)",
            "    Found 2 files matching pattern: x",
            "      Match 1: x.mov",
            "      Match 2: x.wav",
        ])
    }

    @Test func withFirstMatchOnlySourcesAfterTheMatchAreNotListed() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["one/other.mov", "two/x.mov", "two/x.wav", "three/x.mov"])
        let log = RecordingLog()
        let finder = SearchTestSupport.finder(tree, sources: ["one", "two", "three"], mode: .glob, firstMatchOnly: true, log: log)
        _ = finder.find("x")
        #expect(log.messages == [
            "Processing pattern: x",
            "  Searching in: \(tree.url("one").path)",
            "    No matches found for pattern: x",
            "  Searching in: \(tree.url("two").path)",
            "    Found 1 files matching pattern: x",
            "      Match 1: x.mov",
        ])
    }

    @Test func aSourceThatCouldNotBeSearchedIsNamedAndNothingMore() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["real/x.mov"])
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, sources: ["missing", "real"], mode: .glob, log: log).find("x.mov")
        // Python names the folder before it finds that it cannot be searched
        #expect(log.messages == [
            "Processing pattern: x.mov",
            "  Searching in: \(tree.url("missing").path)",
            "  Searching in: \(tree.url("real").path)",
            "    Found 1 files matching pattern: x.mov",
            "      Match 1: x.mov",
        ])
    }

    @Test func matchesThatWereFilteredOutAreNotListed() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        let filters = SearchFilters(excludePatterns: ["B[1-4]*"])
        _ = SearchTestSupport.finder(tree, mode: .glob, filters: filters, log: log).find("B")
        _ = SearchTestSupport.finder(tree, mode: .glob, filters: SearchFilters(excludePatterns: ["*"]), log: log).find("A001")
        #expect(log.messages == [
            "Processing pattern: B",
            "  Searching in: \(tree.url("src").path)",
            "    Found 1 files matching pattern: B",
            "      Match 1: B5.mov",
            "Processing pattern: A001",
            "  Searching in: \(tree.url("src").path)",
            "    No matches found for pattern: A001",
        ])
    }

    @Test func namesAndRegularExpressionsAreLoggedTheSameWay() throws {
        let tree = try Self.tree()
        let log = RecordingLog()
        _ = SearchTestSupport.finder(tree, mode: .name, log: log).find("a001")
        _ = SearchTestSupport.finder(tree, mode: .regex, log: log).find("^B5")
        #expect(log.messages == [
            "Processing pattern: a001",
            "  Searching in: \(tree.url("src").path)",
            "    Found 1 files matching pattern: a001",
            "      Match 1: A001.mov",
            "Processing pattern: ^B5",
            "  Searching in: \(tree.url("src").path)",
            "    Found 1 files matching pattern: ^B5",
            "      Match 1: B5.mov",
        ])
        #expect(log.consoleMessages.isEmpty)
    }

    @Test func theDebugLogSaysHowEachFileMatched() throws {
        let tree = try TempTree()
        try SearchTestSupport.fill(tree, ["src/A001.mov", "src/Tom & Jerry.mov", "src/Tom_&_Jerry.mov", "src/A001.C002.mov"])
        let log = RecordingLog()
        let names = SearchTestSupport.finder(tree, mode: .name, log: log)
        _ = names.find("a001.mov")
        _ = names.find("a001")
        _ = names.find("tom & jerry.mov")
        _ = names.find("tom & jerry")
        _ = names.find("A001.C002")
        _ = SearchTestSupport.finder(tree, mode: .glob, log: log).find("A001.mov")
        _ = SearchTestSupport.finder(tree, mode: .regex, log: log).find("^A001\\.mov")
        let folder = tree.url("src").path
        #expect(log.debugMessages.filter { $0.hasPrefix("Found ") } == [
            "Found exact match: \(folder)/A001.mov",
            "Found base name match: \(folder)/A001.mov",
            "Found exact match: \(folder)/Tom & Jerry.mov",
            "Found special character exact match: \(folder)/Tom_&_Jerry.mov",
            "Found base name match: \(folder)/Tom & Jerry.mov",
            "Found special character base name match: \(folder)/Tom_&_Jerry.mov",
            "Found base name match: \(folder)/A001.C002.mov",
            "Found glob match: \(folder)/A001.mov",
            "Found regex match: \(folder)/A001.mov",
        ])
    }
}

extension SearchPythonTests {
    @Suite struct LogLines {
        /// The lines the Python tool writes to its log file for one search, without the two header lines.
        static func pythonLogLines(pattern: String, sources: [URL], caseSensitive: Bool, useRegex: Bool,
                                   firstMatchOnly: Bool, in tree: TempTree) throws -> [String] {
            let logFile = tree.url("python-logs/\(UUID().uuidString)/run.log")
            let input = try JSONSerialization.data(withJSONObject: [
                "log": logFile.path, "pattern": pattern, "sources": sources.map(\.path),
                "case_sensitive": caseSensitive, "use_regex": useRegex, "first_match_only": firstMatchOnly,
            ])
            _ = try PythonReference.run("""
                import contextlib, io, json, warnings
                warnings.simplefilter("ignore")
                import copy_file_list
                data = json.load(sys.stdin)
                logger = copy_file_list.Logger(data["log"])
                finder = copy_file_list.FileFinder(logger, case_sensitive=data["case_sensitive"], use_regex=data["use_regex"])
                with contextlib.redirect_stdout(io.StringIO()):
                    finder.find_file(data["pattern"], data["sources"], [], 0, data["first_match_only"])
                """, input: String(decoding: input, as: UTF8.self))
            let lines = try String(contentsOf: logFile, encoding: .utf8).components(separatedBy: "\n")
            return Array(lines.dropFirst(2).dropLast())
        }

        @Test(arguments: [
            // Patterns with at most one match in a folder, so the order a disk lists files in does not matter
            ("A001_C002.mov", MatchMode.glob, false), ("A001_C002.mov", .glob, true), ("missing", .glob, false),
            ("only-in-two", .glob, false), ("only-in-two", .glob, true), ("a001_c002.MOV", .name, false),
            ("a001_c002", .name, true), ("ONLY-IN-TWO", .name, false), ("^A001_C002", .regex, false),
            ("two\\.wav$", .regex, true), ("[", .regex, false),
        ])
        func theLogLinesAreTheOnesPythonWrites(pattern: String, mode: MatchMode, firstMatchOnly: Bool) throws {
            let tree = try TempTree()
            try SearchTestSupport.fill(tree, ["one/A001_C002.mov", "one/sub/other.mov", "two/A001_C002.mov", "two/only-in-two.wav",
                                              "three/A001_C002.mov"])
            let sources = [tree.url("one"), tree.url("missing"), tree.url("two"), tree.url("three")]
            let python = try Self.pythonLogLines(pattern: pattern, sources: sources, caseSensitive: mode != .name,
                                                 useRegex: mode == .regex, firstMatchOnly: firstMatchOnly, in: tree)

            let log = RecordingLog()
            let finder = FileFinder(index: FileIndex(sources: sources), mode: mode, firstMatchOnly: firstMatchOnly, log: log)
            _ = finder.find(pattern)
            if mode == .regex, let reason = NamePattern.regexError(in: pattern) {
                // An invalid pattern: Python says why in its own words, and once for every folder
                let warning = "Warning: Invalid regex pattern: \(pattern) - Error: "
                #expect(log.messages.filter { !$0.hasPrefix(warning) } == python.filter { !$0.hasPrefix(warning) })
                #expect(log.messages.filter { $0.hasPrefix(warning) } == [warning + reason])
                #expect(python.filter { $0.hasPrefix(warning) }.count == 3)
            } else {
                #expect(log.messages == python)
            }
        }
    }
}
