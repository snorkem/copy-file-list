@testable import CopyFileListKit
import Foundation
import Testing

@Suite struct CopyPlannerTests {
    let tree = try! TempTree()
    let log = RecordingLog()

    var destination: URL { tree.url("dest") }

    func planned(_ source: String, _ destination: String) -> PlannedCopy {
        PlannedCopy(source: tree.url(source), destination: tree.url(destination))
    }

    // MARK: Where files go

    @Test func filesGoStraightIntoTheDestinationWhateverFolderTheyCameFrom() throws {
        let files = [try tree.file("src/day1/cardA/clip1.mov", bytes: 10), try tree.file("src/clip2.mov", bytes: 20)]

        let plan = CopyPlanner.plan(files: files, destination: destination, verify: false, log: log)

        let expected = [planned("src/day1/cardA/clip1.mov", "dest/clip1.mov"), planned("src/clip2.mov", "dest/clip2.mov")]
        #expect(plan.all == expected)
        #expect(plan.toCopy == expected)
        #expect(plan.replaced.isEmpty)
        #expect(plan.existing.isEmpty)
        #expect(plan.duplicates.isEmpty)
        #expect(plan.bytesToCopy == 30)
        #expect(log.messages.isEmpty)
    }

    @Test func filesWithASubfolderGoIntoThatFolder() throws {
        let frame1 = try tree.file("src/shot/shot.0001.dpx")
        let frame2 = try tree.file("src/shot/shot.0002.dpx")
        let clip = try tree.file("src/clip.mov")

        let plan = CopyPlanner.plan(files: [frame1, clip, frame2], destination: destination,
                                    subfolders: [frame1: "shot", frame2: "shot"], verify: false, log: log)

        #expect(plan.toCopy == [planned("src/shot/shot.0001.dpx", "dest/shot/shot.0001.dpx"),
                                planned("src/clip.mov", "dest/clip.mov"),
                                planned("src/shot/shot.0002.dpx", "dest/shot/shot.0002.dpx")])
    }

    @Test func aSubfolderIsFoundHoweverTheFilesAddressIsWritten() throws {
        try tree.file("src/shot/shot.0001.dpx")
        // The same file, once as a path and once built up a piece at a time, as two parts of the engine might
        let asPath = URL(fileURLWithPath: tree.root.path + "/src/shot/shot.0001.dpx")
        let builtUp = tree.root.appendingPathComponent("src", isDirectory: true)
            .appendingPathComponent("shot", isDirectory: true).appendingPathComponent("shot.0001.dpx")

        let plan = CopyPlanner.plan(files: [asPath], destination: destination, subfolders: [builtUp: "shot"], verify: false)

        #expect(plan.toCopy.map(\.destination.path) == [tree.url("dest/shot/shot.0001.dpx").path])
    }

    @Test func aSubfolderIsFoundWhenOneAddressSpellsOutACharacterTheOtherEscapes() throws {
        // FileManager lists a semicolon as %3B, while a URL made from a path keeps it as it is
        let listed = try #require(URL(string: "file://" + tree.root.path + "/src/shot%3B1/shot%3B1.0001.dpx"))
        let fromPath = URL(fileURLWithPath: tree.root.path + "/src/shot;1/shot;1.0001.dpx")
        try #require(listed != fromPath && listed.path == fromPath.path)

        let plan = CopyPlanner.plan(files: [listed], destination: destination, subfolders: [fromPath: "shot;1"], verify: false)

        #expect(plan.toCopy.map(\.destination.path) == [tree.root.path + "/dest/shot;1/shot;1.0001.dpx"])
    }

    /// An accented letter can be stored as one character or as a letter and a combining accent.
    /// Whichever the source has, the destination gets, as with Python's `os.path.join`.
    @Test(arguments: ["Caf\u{E9}_C001.mov", "Cafe\u{301}_C001.mov"])
    func aNameKeepsItsAccentsByteForByte(name: String) throws {
        let source = CopyTestSupport.exactURL(tree.root.path + "/src/" + name)

        let plan = CopyPlanner.plan(files: [source], destination: destination, verify: false)

        let planned = try #require(plan.toCopy.first)
        #expect(Array(planned.destination.lastPathComponent.utf8) == Array(name.utf8))
        #expect(Array(planned.destination.path.utf8) == Array((tree.root.path + "/dest/" + name).utf8))
    }

    @Test func aSubfolderKeepsItsAccentsByteForByte() throws {
        let source = CopyTestSupport.exactURL(tree.root.path + "/src/sh\u{F4}t.0001.dpx")

        let plan = CopyPlanner.plan(files: [source], destination: destination, subfolders: [source: "sh\u{F4}t"], verify: false)

        let planned = try #require(plan.toCopy.first)
        #expect(Array(planned.destination.path.utf8) == Array((tree.root.path + "/dest/sh\u{F4}t/sh\u{F4}t.0001.dpx").utf8))
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func destinationPathsAreJoinedByteForByteAsPythonJoinsThem() async throws {
        let names = ["clip.mov", "Caf\u{E9}_C001.mov", "Cafe\u{301}_C001.mov", "take;1.mov", "100% final.mov", "a#b?c.mov",
                     "\u{C5}ngstr\u{F6}m & S\u{F8}n [v2].mov", ".hidden", "no extension", "\u{1F3AC} slate.mov", "\u{D55C}\u{AE00}.mov"]
        let subfolders = ["", "shot", "sh\u{F4}t", "nested/sho\u{308}t"]
        let destinations = [tree.root.path + "/dest", tree.root.path + "/D\u{E9}st folder"]
        struct Case: Codable { var destination: String; var subfolder: String; var source: String }
        var cases: [Case] = []
        for destination in destinations {
            for subfolder in subfolders {
                for name in names {
                    cases.append(Case(destination: destination, subfolder: subfolder, source: tree.root.path + "/src/day 1/" + name))
                }
            }
        }
        // The line of FileProcessor.run that builds a destination path
        let python = try await PythonCalls.shared.json([String].self, """
            import json, os
            cases = json.loads(sys.stdin.read())
            print(json.dumps([os.path.join(case["destination"], case["subfolder"], os.path.basename(case["source"])) for case in cases]))
            """, input: String(decoding: try JSONEncoder().encode(cases), as: UTF8.self))

        for (item, expected) in zip(cases, python) {
            let source = CopyTestSupport.exactURL(item.source)
            let plan = CopyPlanner.plan(files: [source], destination: CopyTestSupport.exactURL(item.destination, isDirectory: true),
                                        subfolders: item.subfolder.isEmpty ? [:] : [source: item.subfolder], verify: false)
            let path = try #require(plan.toCopy.first).destination.path
            #expect(Array(path.utf8) == Array(expected.utf8), "\(expected)")
        }
    }

    @Test func aFileAlreadyThereUnderAnAccentedNameIsFound() throws {
        let name = "Caf\u{E9}_C001.mov"
        let source = try CopyTestSupport.exactFile(tree.root.path + "/src/" + name, "source data")
        try CopyTestSupport.exactFile(tree.root.path + "/dest/" + name, "source data")

        let plan = CopyPlanner.plan(files: [source], destination: destination, verify: true, log: log)

        #expect(plan.existing.count == 1)
        #expect(plan.toCopy.isEmpty)
        #expect(CopyTestSupport.bytes(log.existing) == CopyTestSupport.bytes([name]))
    }

    @Test func theSameNameInTwoSubfoldersIsNotADuplicate() throws {
        let first = try tree.file("src/a/frame.0001.exr")
        let second = try tree.file("src/b/frame.0001.exr")
        let loose = try tree.file("src/c/frame.0001.exr")

        let plan = CopyPlanner.plan(files: [first, second, loose], destination: destination,
                                    subfolders: [first: "shotA", second: "shotB"], verify: false, log: log)

        #expect(plan.toCopy.map(\.destination) == [tree.url("dest/shotA/frame.0001.exr"), tree.url("dest/shotB/frame.0001.exr"),
                                                   tree.url("dest/frame.0001.exr")])
        #expect(plan.duplicates.isEmpty)
    }

    @Test func planningWritesNothing() throws {
        let frame = try tree.file("src/shot.0001.dpx")
        let clip = try tree.file("src/clip.mov")
        let before = CopyTestSupport.files(in: tree.root)

        _ = CopyPlanner.plan(files: [frame, clip], destination: destination, subfolders: [frame: "shot"], verify: true, log: log)

        #expect(CopyTestSupport.files(in: tree.root) == before)
        #expect(before == ["src/clip.mov", "src/shot.0001.dpx"])
        #expect(!tree.exists("dest"))
    }

    // MARK: Same-named files and repeats

    @Test func aSameNamedFileFromASecondSourceIsADuplicateAndTheFirstWins() throws {
        let first = try tree.file("src/clip.mov", "from first drive")
        let second = try tree.file("src2/clip.mov", "from second drive")

        let plan = CopyPlanner.plan(files: [first, second], destination: destination, verify: false, log: log)

        #expect(plan.all == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.toCopy == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.duplicates == [planned("src2/clip.mov", "dest/clip.mov")])
        #expect(plan.bytesToCopy == 16)
        #expect(log.lines == [.init(
            message: "  SKIPPED duplicate: \(second.path) has the same destination as another file: \(tree.url("dest/clip.mov").path)",
            console: false)])
    }

    @Test func namesThatDifferOnlyInCaseAreDuplicates() throws {
        let first = try tree.file("src/Clip.MOV")
        let second = try tree.file("src2/clip.mov")
        let third = try tree.file("src3/CLIP.mov")

        let plan = CopyPlanner.plan(files: [first, second, third], destination: destination, verify: false, log: log)

        #expect(plan.toCopy == [planned("src/Clip.MOV", "dest/Clip.MOV")])
        #expect(plan.duplicates == [planned("src2/clip.mov", "dest/clip.mov"), planned("src3/CLIP.mov", "dest/CLIP.mov")])
        #expect(log.fileOnlyMessages.count == 2)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func namesAreComparedWithoutCaseTheWayPythonLowersThem() async throws {
        let names = ["ÄRGER.MOV", "ärger.mov", "ÉCLAIR.mov", "éclair.MOV", "ΣΟΦΙΑ.mov", "σοφια.mov", "STRASSE.mov", "straße.mov",
                     "İstanbul.mov", "istanbul.mov", "clip.mov", "CLIP.MOV", "ﬁle.mov", "FILE.mov"]
        let files = try names.enumerated().map { try tree.file("src\($0.offset)/\($0.element)") }
        // The planner's rule in Python: the first file to lower to a path wins it
        let expected = try await PythonCalls.shared.json([String].self, """
            import json
            seen, kept = set(), []
            for name in json.loads(sys.stdin.read()):
                if name.lower() not in seen:
                    seen.add(name.lower())
                    kept.append(name)
            print(json.dumps(kept))
            """, input: String(decoding: try JSONEncoder().encode(names), as: UTF8.self))

        let plan = CopyPlanner.plan(files: files, destination: destination, verify: false)

        #expect(plan.toCopy.map(\.destination.lastPathComponent) == expected)
    }

    @Test func aSourceListedTwiceIsPlannedOnceAndIsNotADuplicate() throws {
        let clip = try tree.file("src/clip.mov", bytes: 7)
        let other = try tree.file("src/other.mov", bytes: 5)

        let plan = CopyPlanner.plan(files: [clip, other, clip, clip], destination: destination, verify: false, log: log)

        #expect(plan.toCopy == [planned("src/clip.mov", "dest/clip.mov"), planned("src/other.mov", "dest/other.mov")])
        #expect(plan.all == plan.toCopy)
        #expect(plan.duplicates.isEmpty)
        #expect(plan.bytesToCopy == 12)
        #expect(log.messages.isEmpty)
    }

    // MARK: Files already at the destination

    @Test func aFileAlreadyThereWithTheSameSizeIsLeftAloneAndListedAsExisting() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "SOURCE DATA")   // same size: without verify the contents are not read

        let plan = CopyPlanner.plan(files: [clip], destination: destination, verify: false, log: log)

        #expect(plan.all == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.existing == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.toCopy.isEmpty)
        #expect(plan.replaced.isEmpty)
        #expect(plan.bytesToCopy == 0)
        #expect(log.existing == ["clip.mov"])
        #expect(log.messages.isEmpty)
    }

    @Test func aFileAlreadyThereWithADifferentSizeIsReplaced() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "sour")

        let plan = CopyPlanner.plan(files: [clip], destination: destination, verify: false, log: log)

        #expect(plan.toCopy == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.replaced == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.existing.isEmpty)
        #expect(plan.bytesToCopy == 11)
        #expect(log.existing.isEmpty)
        #expect(log.lines == [.init(
            message: "  REPLACING: \(tree.url("dest/clip.mov").path) (does not match \(clip.path))", console: false)])
    }

    @Test func inADryRunAReplacementIsAnnouncedOnTheConsoleAsOneThatWouldHappen() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "sour")

        let plan = CopyPlanner.plan(files: [clip], destination: destination, verify: false, dryRun: true, log: log)

        #expect(plan.replaced == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(log.lines == [.init(
            message: "  WOULD REPLACE: \(tree.url("dest/clip.mov").path) (does not match \(clip.path))", console: true)])
    }

    @Test func withVerifyAFileOfTheSameSizeAndDifferentContentsIsReplaced() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "corrupted!!")

        let unverified = CopyPlanner.plan(files: [clip], destination: destination, verify: false)
        let verified = CopyPlanner.plan(files: [clip], destination: destination, verify: true, log: log)

        #expect(unverified.existing.count == 1)
        #expect(unverified.toCopy.isEmpty)
        #expect(verified.existing.isEmpty)
        #expect(verified.replaced == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(verified.toCopy == verified.replaced)
        #expect(log.fileOnlyMessages == ["  REPLACING: \(tree.url("dest/clip.mov").path) (does not match \(clip.path))"])
    }

    @Test func withVerifyAFileWithTheSameContentsIsLeftAlone() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "source data")

        let plan = CopyPlanner.plan(files: [clip], destination: destination, verify: true, log: log)

        #expect(plan.existing == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.toCopy.isEmpty)
        #expect(log.existing == ["clip.mov"])
    }

    @Test func withVerifyAFileThatCannotBeReadIsReplaced() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        let there = try tree.file("dest/clip.mov", "source data")
        try CopyTestSupport.setPermissions(0o000, of: there)
        defer { try? CopyTestSupport.setPermissions(0o644, of: there) }

        let plan = CopyPlanner.plan(files: [clip], destination: destination, verify: true, log: log)

        #expect(plan.replaced == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(log.debugMessages.contains(
            "Could not compare \(clip.path) with \(there.path): [Errno 13] Permission denied: '\(there.path)'"))
    }

    @Test func aSourceThatHasGoneIsStillPlannedAndCountsNoBytes() throws {
        let clip = try tree.file("src/clip.mov", bytes: 100)
        let gone = tree.url("src/gone.mov")
        try tree.file("dest/there.mov", "old")
        let goneToo = tree.url("src/there.mov")

        let plan = CopyPlanner.plan(files: [gone, clip, goneToo], destination: destination, verify: false, log: log)

        // Python cannot measure the missing source either, so what is at the destination counts as not matching
        #expect(plan.toCopy == [planned("src/gone.mov", "dest/gone.mov"), planned("src/clip.mov", "dest/clip.mov"),
                                planned("src/there.mov", "dest/there.mov")])
        #expect(plan.replaced == [planned("src/there.mov", "dest/there.mov")])
        #expect(plan.bytesToCopy == 100)
        #expect(log.debugMessages.contains("Could not get size for \(gone.path): [Errno 2] No such file or directory: '\(gone.path)'"))
    }

    @Test func aDeadLinkAtTheDestinationCountsAsNothingThere() throws {
        let clip = try tree.file("src/clip.mov", "source data")
        try tree.folder("dest")
        try FileManager.default.createSymbolicLink(at: tree.url("dest/clip.mov"), withDestinationURL: tree.url("nowhere.mov"))

        let plan = CopyPlanner.plan(files: [clip], destination: destination, verify: false, log: log)

        #expect(plan.toCopy == [planned("src/clip.mov", "dest/clip.mov")])
        #expect(plan.replaced.isEmpty)
    }

    @Test func eachDecisionIsNotedInTheDebugLog() throws {
        let new = try tree.file("src/new.mov")
        let there = try tree.file("src/there.mov")
        try tree.file("dest/there.mov")

        _ = CopyPlanner.plan(files: [new, there], destination: destination, verify: false, log: log)

        #expect(log.debugMessages == ["Will copy: \(new.path) -> \(tree.url("dest/new.mov").path)",
                                      "File already exists: \(tree.url("dest/there.mov").path)"])
    }

    @Test func theOrderOfTheFilesIsKept() throws {
        let names = ["m.mov", "a.mov", "z.mov", "b.mov"]
        let files = try names.map { try tree.file("src/\($0)") }
        try tree.file("dest/z.mov", "different size")

        let plan = CopyPlanner.plan(files: files, destination: destination, verify: false)

        #expect(plan.all.map(\.source.lastPathComponent) == names)
        #expect(plan.toCopy.map(\.source.lastPathComponent) == names)
    }

    // MARK: Against the Python tool

    /// Runs the Python tool and the planner over two copies of one layout and expects the same decisions.
    @Test(.enabled(if: PythonReference.isAvailable), arguments: [false, true])
    func decidesAsThePythonToolDoes(verify: Bool) async throws {
        let sourceA = try tree.folder("srcA"), sourceB = try tree.folder("srcB")
        try tree.file("srcA/one.mov", "from the first drive")
        try tree.file("srcB/one.mov", "from the second drive")
        try tree.file("srcA/Two.MOV", "two, upper case")
        try tree.file("srcB/two.mov", "two, lower case")
        try tree.file("srcA/same.mov", "source data")
        try tree.file("srcA/short.mov", "source data")
        try tree.file("srcA/changed.mov", "source data")
        try tree.file("srcA/new.mov", "new")
        for dest in ["destPython", "destSwift"] {
            try tree.file("\(dest)/same.mov", "source data")
            try tree.file("\(dest)/short.mov", "sour")
            try tree.file("\(dest)/changed.mov", "corrupted!!")
        }
        try tree.file("list.txt", "one.mov\nTwo.MOV\ntwo.mov\nsame.mov\nshort.mov\nchanged.mov\nnew.mov\n")
        let logFile = try tree.folder("logs").appendingPathComponent("log.txt")

        let result = try await PythonCalls.shared.runTool(
            ["-s", sourceA.path, "-s", sourceB.path, "-d", tree.url("destPython").path,
             "-f", tree.url("list.txt").path, "-l", logFile.path] + (verify ? ["--verify"] : []))
        try #require(result.status == 0, "\(result.output)")
        let pythonLog = try tree.contents("logs/log.txt")
            .replacingOccurrences(of: tree.url("destPython").path, with: tree.url("destSwift").path)
            .components(separatedBy: "\n")

        let files = ["srcA/one.mov", "srcB/one.mov", "srcA/Two.MOV", "srcB/two.mov", "srcA/same.mov", "srcA/short.mov",
                     "srcA/changed.mov", "srcA/new.mov"].map(tree.url)
        let plan = CopyPlanner.plan(files: files, destination: tree.url("destSwift"), verify: verify, log: log)

        let decisions = pythonLog.filter { $0.hasPrefix("  SKIPPED duplicate:") || $0.hasPrefix("  REPLACING:") }
        #expect(!decisions.isEmpty)
        #expect(log.fileOnlyMessages == decisions)
        #expect(log.consoleMessages.isEmpty)
        #expect(pythonLog.contains("Files found : \(plan.all.count)"))
        #expect(pythonLog.contains("Files to copy: \(plan.toCopy.count)"))
        #expect(pythonLog.contains("Files skipped : \(plan.existing.count)"))
        #expect(pythonLog.contains("Files replaced (did not match source): \(plan.replaced.count)"))
        #expect(pythonLog.contains("Duplicate filenames skipped: \(plan.duplicates.count)"))
        #expect(plan.replaced.count == (verify ? 2 : 1))
        // The existing-files log has two heading lines, then a name a line
        let pythonExisting = try tree.contents("logs/log.txt.existing.txt").split(separator: "\n").dropFirst(2).map(String.init)
        #expect(log.existing == pythonExisting)

        let outcome = await FileCopier(verify: verify).copy(plan.toCopy)
        #expect(outcome.failures.isEmpty)
        #expect(pythonLog.contains("Files copied : \(outcome.copied.count)"))
        let copies = CopyTestSupport.files(in: tree.url("destSwift"))
        #expect(copies == CopyTestSupport.files(in: tree.url("destPython")))
        #expect(copies.count == 6)
        for name in copies {
            #expect(try tree.contents("destSwift/\(name)") == tree.contents("destPython/\(name)"), "\(name)")
        }
    }
}
