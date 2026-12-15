import CopyFileListKit
import Foundation
import Testing

/// Every search test that runs the Python tool to compare answers.
///
/// They are kept in one suite so that they run one at a time. The `PythonReference` helper waits on
/// a background task for each call, and when as many tests wait at once as the Mac has processor
/// cores, none of those tasks can start and the test run stalls.
@Suite(.serialized, .enabled(if: PythonReference.isAvailable))
struct SearchPythonTests {}

extension SearchPythonTests {
    /// On the same folders, the Swift finder returns the files the Python `FileFinder` returns.
    ///
    /// The cases the plan lists as deliberate differences are left out: dotted names without an
    /// extension, a listed name with brackets that is also a file's exact name, names that make Python's
    /// looser second try fail, and destinations inside a source.
    @Suite struct Finder {
        /// What one search found.
        struct Answer: Decodable, Equatable, CustomStringConvertible {
            /// The files, as sorted paths. Python lists a folder in the disk's order, so order is not compared.
            var files: [String]
            var excluded: Int
            var tooLarge: Int

            var description: String { "\(files.count) files \(files.map { ($0 as NSString).lastPathComponent }), \(excluded) excluded, \(tooLarge) too large" }
        }

        static func tree() throws -> TempTree {
            let tree = try TempTree()
            try SearchTestSupport.fill(tree, [
                "a/A001_C002_2209AB.mov", "a/A001_C003_2209CD.mov", "a/A001_C002_2209AB.wav", "a/clip.mov", "a/clip.mov.bak",
                "a/Interview Cam B.MP4", "a/Tom & Jerry (final).mov", "a/Tom_&_Jerry_[final].mov", "a/README", "a/.hidden.mov",
                "a/sub/A001_C002_2209AB.mxf", "a/sub/render.tmp", "a/sub/deep/notes.txt", "a/sub/deep/MVI_0011.MXF",
                "b/A001_C002_2209AB.mov", "b/a001_c004.MOV", "b/clip1.mov", "b/clip2.mov", "b/Readme.txt",
                "b/\u{E9}t\u{E9}.mov", "b/230915_T01.WAV", "b/render.tmp",
            ])
            try tree.file("a/big.mov", bytes: 2 * 1024 * 1024)
            try tree.file("b/big.tmp", bytes: 2 * 1024 * 1024)
            return tree
        }

        static func sources(_ tree: TempTree) -> [URL] {
            [tree.url("a"), tree.url("missing"), tree.url("b")]
        }

        /// Runs the Python finder over the tree.
        ///
        /// - Parameter lookAlikes: Call `find_lookalikes` instead of `find_file`.
        static func python(_ patterns: [String], in tree: TempTree, caseSensitive: Bool, useRegex: Bool, exclude: [String] = [],
                           maxSizeMB: Int = 0, firstMatchOnly: Bool = false, lookAlikes: Bool = false) throws -> [Answer] {
            let input = try JSONSerialization.data(withJSONObject: [
                "patterns": patterns, "sources": sources(tree).map(\.path), "log": tree.url("python.log").path,
                "case_sensitive": caseSensitive, "use_regex": useRegex, "exclude": exclude, "max_size": maxSizeMB,
                "first_match_only": firstMatchOnly, "look_alikes": lookAlikes,
            ])
            let answers = try PythonReference.json([Answer].self, """
                import contextlib, io, json, warnings
                warnings.simplefilter("ignore")
                import copy_file_list
                data = json.load(sys.stdin)
                logger = copy_file_list.Logger(data["log"], dry_run=True)
                finder = copy_file_list.FileFinder(logger, case_sensitive=data["case_sensitive"], use_regex=data["use_regex"])
                answers = []
                # The finder prints to standard output when a folder cannot be searched
                with contextlib.redirect_stdout(io.StringIO()):
                    for pattern in data["patterns"]:
                        excluded, too_large = finder.excluded_files, finder.size_exceeded_files
                        search = finder.find_lookalikes if data["look_alikes"] else finder.find_file
                        files = search(pattern, data["sources"], data["exclude"], data["max_size"], data["first_match_only"])[0]
                        answers.append({"files": files, "excluded": finder.excluded_files - excluded,
                                        "tooLarge": finder.size_exceeded_files - too_large})
                print(json.dumps(answers))
                """, input: String(decoding: input, as: UTF8.self))
            // Sorted here and not in Python, which orders an accented name by how the disk stores it
            return answers.map { Answer(files: $0.files.sorted(), excluded: $0.excluded, tooLarge: $0.tooLarge) }
        }

        static func swift(_ patterns: [String], in tree: TempTree, mode: MatchMode, filters: SearchFilters = SearchFilters(),
                          firstMatchOnly: Bool = false, lookAlikes: Bool = false) -> [Answer] {
            let finder = FileFinder(index: FileIndex(sources: sources(tree)), mode: mode, filters: filters, firstMatchOnly: firstMatchOnly)
            return patterns.map { pattern in
                let outcome = lookAlikes ? finder.findLookAlikes(pattern) : finder.find(pattern)
                return Answer(files: outcome.files.map(\.path).sorted(), excluded: outcome.excluded, tooLarge: outcome.tooLarge)
            }
        }

        /// Expects the same answer for every pattern, naming the pattern when one differs.
        static func expectSame(_ patterns: [String], swift: [Answer], python: [Answer], sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(swift.count == python.count, sourceLocation: sourceLocation)
            for (pattern, (ours, theirs)) in zip(patterns, zip(swift, python)) {
                #expect(ours == theirs, "pattern \(pattern.debugDescription): Swift \(ours), Python \(theirs)", sourceLocation: sourceLocation)
            }
        }

        static let globPatterns = [
            "A001_C002_2209AB.mov", "A001_C002", "A001", "clip.mov", "clip", "*.mov", "*.MOV", "A001_C00?_*", "clip[12].mov",
            "clip[!1].mov", "a001_c004.MOV", "a001", "missing", "*", "?????", "README", "Readme", ".hidden", ".*", "*.tmp",
            "sub/notes.txt", "Interview Cam B.MP4", "Tom & Jerry (final).mov", "[A-Z]*", "*[0-9].mov", "big",
            "*.mov.bak", "MVI_0011", "Tom*[[]final[]]*", "23091?_T0[0-9].WAV",
        ]

        static let regexPatterns = [
            "C002", "^A001", #"\.mov$"#, #"(?i)\.mov$"#, #"^clip\d?\.mov$"#, "c00[34]", "A001_C00(2|3)", "^$", ".", #"\s"#,
            "missing", "[", "Tom & Jerry", #"^\."#, #"^[A-Z]+\d{3}_C\d+_\w+\.(mov|wav)$"#, #"\(final\)"#, "MVI_0{2}1{2}",
        ]

        static let namePatterns = [
            "A001_C002_2209AB.mov", "a001_c002_2209ab.MOV", "A001_C002_2209AB", "a001_c004", "A001_C004.mov", "clip.mov", "CLIP",
            "clip.mov.bak", "README", "readme", "readme.txt", "Interview Cam B.MP4", "interview cam b", "Interview_Cam_B.mp4",
            "Tom & Jerry (final).mov", "tom & jerry (final)", "Tom & Jerry [final].mov", "Tom+&+Jerry+(final).mov",
            "Tom - Jerry (final)", "A001*", "missing", ".hidden.mov", "big", "BIG.MOV",
            "render", "render.tmp", "mvi_0011.mxf", "MVI_0011", "A001_C002_2209AB.mxf", "sub/render.tmp", "clip1", "CLIP2.MOV",
        ]

        @Test func aFileListFindsTheFilesPythonFinds() throws {
            let tree = try Self.tree()
            Self.expectSame(Self.globPatterns,
                            swift: Self.swift(Self.globPatterns, in: tree, mode: .glob),
                            python: try Self.python(Self.globPatterns, in: tree, caseSensitive: true, useRegex: false))
        }

        @Test func aFileListOfRegularExpressionsFindsTheFilesPythonFinds() throws {
            let tree = try Self.tree()
            Self.expectSame(Self.regexPatterns,
                            swift: Self.swift(Self.regexPatterns, in: tree, mode: .regex),
                            python: try Self.python(Self.regexPatterns, in: tree, caseSensitive: true, useRegex: true))
        }

        @Test func edlAndBurnInNamesFindTheFilesPythonFinds() throws {
            let tree = try Self.tree()
            Self.expectSame(Self.namePatterns,
                            swift: Self.swift(Self.namePatterns, in: tree, mode: .name),
                            python: try Self.python(Self.namePatterns, in: tree, caseSensitive: false, useRegex: false))
        }

        @Test func theRegularExpressionsOptionDoesNotChangeHowNamesAreMatched() throws {
            // With an EDL or burn-in the Python tool ignores -r for matching, and still uses it for excludes
            let tree = try Self.tree()
            let exclude = [#"\.tmp$"#, "^clip", "["]
            let filters = SearchFilters(excludePatterns: exclude, excludeUsesRegex: true)
            Self.expectSame(Self.namePatterns,
                            swift: Self.swift(Self.namePatterns, in: tree, mode: .name, filters: filters),
                            python: try Self.python(Self.namePatterns, in: tree, caseSensitive: false, useRegex: true, exclude: exclude))
        }

        @Test func excludePatternsAndTheSizeLimitFilterAndCountAsInPython() throws {
            let tree = try Self.tree()
            let exclude = ["*.tmp", "*.bak", "clip[12].mov", "README"]
            let filters = SearchFilters(excludePatterns: exclude, maxSizeMB: 1)
            Self.expectSame(Self.globPatterns,
                            swift: Self.swift(Self.globPatterns, in: tree, mode: .glob, filters: filters),
                            python: try Self.python(Self.globPatterns, in: tree, caseSensitive: true, useRegex: false,
                                                    exclude: exclude, maxSizeMB: 1))
            Self.expectSame(Self.namePatterns,
                            swift: Self.swift(Self.namePatterns, in: tree, mode: .name, filters: filters),
                            python: try Self.python(Self.namePatterns, in: tree, caseSensitive: false, useRegex: false,
                                                    exclude: exclude, maxSizeMB: 1))
        }

        @Test func regexExcludePatternsFilterAndCountAsInPython() throws {
            let tree = try Self.tree()
            let exclude = [#"\.(tmp|bak)$"#, "^clip", "[", "(?i)readme"]
            let filters = SearchFilters(excludePatterns: exclude, excludeUsesRegex: true, maxSizeMB: 1)
            Self.expectSame(Self.regexPatterns,
                            swift: Self.swift(Self.regexPatterns, in: tree, mode: .regex, filters: filters),
                            python: try Self.python(Self.regexPatterns, in: tree, caseSensitive: true, useRegex: true,
                                                    exclude: exclude, maxSizeMB: 1))
        }

        @Test func firstMatchOnlyPicksTheSameFileWhenAFolderHoldsOneCandidate() throws {
            // Inside a folder Python takes whichever match the disk lists first and the app takes the
            // first by name, so only patterns with one match in a folder can be compared
            let tree = try Self.tree()
            let glob = ["A001_C002_2209AB.mov", "clip1", "a001_c004.MOV", "missing", "*.WAV", "README", "MVI_0011.MXF"]
            Self.expectSame(glob,
                            swift: Self.swift(glob, in: tree, mode: .glob, firstMatchOnly: true),
                            python: try Self.python(glob, in: tree, caseSensitive: true, useRegex: false, firstMatchOnly: true))
            let names = ["a001_c002_2209ab.mov", "A001_C004", "readme", "readme.txt", "interview cam b", "missing", "mvi_0011"]
            Self.expectSame(names,
                            swift: Self.swift(names, in: tree, mode: .name, firstMatchOnly: true),
                            python: try Self.python(names, in: tree, caseSensitive: false, useRegex: false, firstMatchOnly: true))
            let regex = [#"^A001_C002_2209AB\.mov$"#, "^Readme", #"T01\.WAV$"#, "missing"]
            Self.expectSame(regex,
                            swift: Self.swift(regex, in: tree, mode: .regex, firstMatchOnly: true),
                            python: try Self.python(regex, in: tree, caseSensitive: true, useRegex: true, firstMatchOnly: true))
        }

        @Test func anAccentedNameIsFoundByBothWhenWrittenAsTheDiskStoresIt() throws {
            let tree = try Self.tree()
            let index = FileIndex(sources: Self.sources(tree))
            // The name exactly as the disk gives it back, which need not be the form it was created with
            let stored = try #require(index.entries.first { $0.name.hasSuffix("t\u{E9}.mov") }?.name)
            let withoutExtension = NamePattern.nameWithoutExtension(stored)
            let patterns = [stored, withoutExtension]
            let glob = Self.swift(patterns, in: tree, mode: .glob)
            Self.expectSame(patterns, swift: glob, python: try Self.python(patterns, in: tree, caseSensitive: true, useRegex: false))
            let names = Self.swift(patterns, in: tree, mode: .name)
            Self.expectSame(patterns, swift: names, python: try Self.python(patterns, in: tree, caseSensitive: false, useRegex: false))
            #expect(glob.allSatisfy { $0.files.count == 1 })
            #expect(names.allSatisfy { $0.files.count == 1 })

            // Written the other way, Python compares character codes and misses the file. The app finds it.
            let composed = stored.precomposedStringWithCanonicalMapping
            let decomposed = stored.decomposedStringWithCanonicalMapping
            for mode in [MatchMode.glob, .name] {
                let found = Self.swift([composed, decomposed], in: tree, mode: mode)
                #expect(found.map(\.files.count) == [1, 1])
            }
            let other = Array(stored.unicodeScalars) == Array(composed.unicodeScalars) ? decomposed : composed
            let python = try Self.python([other], in: tree, caseSensitive: false, useRegex: false)
            #expect(python.map(\.files.count) == [0])
        }

        @Test func lookAlikeNamesFindTheFilesPythonFinds() throws {
            let tree = try Self.tree()
            // No bars here: counting "|" as a one is the app's own addition
            let names = ["AOO1_COO2_22O9AB.mov", "A0OI_C0O2_2209AB", "interviewcamb.mp4", "INTERVIEW CAM B", "missing", "c1ip.mov",
                         "C L I P.MOV", "23O915_TO1.WAV", "230915_TOI", "MVl_OOll.MXF", "mvi_oo11", "README", "READ ME", "b1g",
                         "A001_C002_2209AB.mov", "T0M & JERRY (F1NA1).M0V", "tom&jerry(final)", "render.tmp", "RENDER", ".h1dden.mov"]
            Self.expectSame(names,
                            swift: Self.swift(names, in: tree, mode: .name, lookAlikes: true),
                            python: try Self.python(names, in: tree, caseSensitive: false, useRegex: false, lookAlikes: true))

            let exclude = ["*.tmp", "*.wav"]
            Self.expectSame(names,
                            swift: Self.swift(names, in: tree, mode: .name, filters: SearchFilters(excludePatterns: exclude, maxSizeMB: 1),
                                              lookAlikes: true),
                            python: try Self.python(names, in: tree, caseSensitive: false, useRegex: false, exclude: exclude,
                                                    maxSizeMB: 1, lookAlikes: true))
        }
    }
}
