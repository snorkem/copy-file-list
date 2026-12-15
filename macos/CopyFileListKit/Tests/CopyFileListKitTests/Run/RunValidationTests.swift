import Foundation
import Testing
@testable import CopyFileListKit

@Suite("Checking a run before it starts")
struct RunValidationTests {
    let tree: TempTree
    let source: URL
    let destination: URL
    let list: URL

    init() throws {
        tree = try TempTree()
        source = try tree.folder("cards/A")
        destination = tree.url("pulls")          // not there yet: a run creates it
        list = try tree.file("pull.txt", "A001\n")
    }

    private func options(_ change: (inout RunOptions) -> Void = { _ in }) -> RunOptions {
        var options = RunOptions(sources: [source], destinations: [destination], logFile: tree.url("logs/pull.log"),
                                 input: .fileList(list))
        change(&options)
        return options
    }

    private func message(_ options: RunOptions) -> String? {
        do {
            try RunValidation.check(options)
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    /// Takes away every permission for the length of `body`, then gives them back so the folder can be removed.
    private func locked<T>(_ item: URL, _ body: () throws -> T) throws -> T {
        let manager = FileManager.default
        let before = try manager.attributesOfItem(atPath: item.path)[.posixPermissions] ?? 0o755
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: item.path)
        defer { try? manager.setAttributes([.posixPermissions: before], ofItemAtPath: item.path) }
        return try body()
    }

    @Test func aRunThatIsInOrderPasses() {
        #expect(message(options()) == nil)
    }

    // MARK: The log and what is read

    @Test(arguments: ["pull.log", "pull.log.missing.txt", "pull.log.existing.txt"])
    func aListTheLogWouldWriteToIsRefusedAndLeftAsItWas(name: String) async throws {
        // Looking again for the names an earlier run did not find, with the log still set to that run's
        let list = try tree.file("logs/" + name, "A001\n")
        let result = await finish(options { $0.input = .fileList(list) })

        #expect(result.errorMessage == "File list is a file this run's log would write to: \(list.path)\nChoose another log file.")
        #expect(try tree.contents("logs/" + name) == "A001\n")
    }

    @Test func aDryRunThatWritesNoLogMayReadAnEarlierRunsList() async throws {
        let list = try tree.file("logs/pull.log.missing.txt", "A001\n")
        let result = await finish(options { $0.input = .fileList(list); $0.dryRun = true })

        #expect(result.errorMessage == nil)
    }

    @Test func theNamesOfAnEarlierScanMayBeBesideTheLog() async throws {
        let names = try tree.file("logs/pull.log.burnin.txt", "A001\n")
        let result = await finish(options { $0.input = .burnInNames(names) })

        #expect(result.errorMessage == nil)
    }

    @Test func anExcludeFileTheLogWouldWriteToIsRefusedHoweverItIsWritten() async throws {
        try tree.file("logs/pull.log.existing.txt", "A001.mov\n")
        try FileManager.default.createSymbolicLink(at: tree.url("shortcut"), withDestinationURL: tree.url("logs"))
        let exclude = tree.url("shortcut/pull.log.existing.txt")
        let result = await finish(options { $0.excludeFile = exclude })

        #expect(result.errorMessage == "Exclude file is a file this run's log would write to: \(exclude.path)\nChoose another log file.")
    }

    // MARK: Folders

    @Test func aSourceThatIsNotThere() {
        let gone = tree.url("cards/B")
        #expect(message(options { $0.sources.append(gone) }) == "Source directory does not exist: \(gone.path)")
    }

    @Test func aSourceThatIsAFile() {
        #expect(message(options { $0.sources = [list] }) == "Source directory does not exist: \(list.path)")
    }

    @Test func aSourceThatCannotBeRead() throws {
        let result = try locked(source) { message(options()) }
        #expect(result == "Source directory is not readable: \(source.path)")
    }

    @Test func noSources() {
        #expect(message(options { $0.sources = [] }) == "No source directories specified")
    }

    @Test func noDestinations() {
        #expect(message(options { $0.destinations = [] }) == "No destination directories specified")
    }

    @Test func aDestinationNeedNotExistYet() {
        #expect(!tree.exists("pulls"))
        #expect(message(options()) == nil)
    }

    // MARK: What to look for

    @Test func aFileListThatIsNotThere() {
        let gone = tree.url("gone.txt")
        #expect(message(options { $0.input = .fileList(gone) }) == "File list does not exist: \(gone.path)")
    }

    @Test func aFileListThatIsAFolder() {
        #expect(message(options { $0.input = .fileList(source) }) == "File list does not exist: \(source.path)")
    }

    @Test func aFileListThatCannotBeRead() throws {
        let result = try locked(list) { message(options()) }
        #expect(result == "File list is not readable: \(list.path)")
    }

    @Test func aListOfBurnInNamesIsCheckedLikeAFileList() {
        let gone = tree.url("pull.log.burnin.txt")
        #expect(message(options { $0.input = .burnInNames(gone) }) == "File list does not exist: \(gone.path)")
    }

    @Test func anEDLThatIsNotThere() {
        let gone = tree.url("reel.edl")
        #expect(message(options { $0.input = .edl(gone) }) == "EDL file does not exist: \(gone.path)")
    }

    @Test func anEDLThatCannotBeRead() throws {
        let edl = try tree.file("reel.edl", "TITLE: Reel\n")
        let result = try locked(edl) { message(options { $0.input = .edl(edl) }) }
        #expect(result == "EDL file is not readable: \(edl.path)")
    }

    @Test func aBurnInVideoThatIsNotThere() {
        let gone = tree.url("reel.mov")
        #expect(message(options { $0.input = .burnInVideo(gone, boxes: [], scanOnly: false) })
                == "Burn-in video does not exist: \(gone.path)")
    }

    @Test func aBurnInVideoThatCannotBeRead() throws {
        let video = try tree.file("reel.mov", "not really a video")
        let result = try locked(video) { message(options { $0.input = .burnInVideo(video, boxes: [], scanOnly: false) }) }
        #expect(result == "Burn-in video is not readable: \(video.path)")
    }

    @Test func namesTypedInNeedNoFile() {
        #expect(message(options { $0.input = .names(["A001", "A002"]) }) == nil)
    }

    // MARK: Scan only

    @Test func aScanOnlyRunNeedsNoFolders() throws {
        let video = try tree.file("reel.mov", "not really a video")
        let scan = options {
            $0.sources = []
            $0.destinations = []
            $0.input = .burnInVideo(video, boxes: [], scanOnly: true)
        }
        #expect(message(scan) == nil)
    }

    @Test func aScanOnlyRunStillChecksTheSourcesItWasGiven() throws {
        let video = try tree.file("reel.mov", "not really a video")
        let gone = tree.url("cards/B")
        let scan = options {
            $0.sources = [gone]
            $0.input = .burnInVideo(video, boxes: [], scanOnly: true)
        }
        #expect(message(scan) == "Source directory does not exist: \(gone.path)")
    }

    // MARK: Exclude file

    @Test func anExcludeFileThatIsNotThere() {
        let gone = tree.url("exclude.txt")
        #expect(message(options { $0.excludeFile = gone }) == "Exclude file does not exist: \(gone.path)")
    }

    @Test func anExcludeFileThatCannotBeRead() throws {
        let exclude = try tree.file("exclude.txt", "*.tmp\n")
        let result = try locked(exclude) { message(options { $0.excludeFile = exclude }) }
        #expect(result == "Exclude file is not readable: \(exclude.path)")
    }

    // MARK: Order

    @Test func theFirstProblemInThePythonOrderIsTheOneReported() {
        // A bad source, no destinations, a missing list and a missing exclude file: the source comes first
        let gone = tree.url("cards/B")
        let all = options {
            $0.sources = [gone]
            $0.destinations = []
            $0.input = .fileList(tree.url("gone.txt"))
            $0.excludeFile = tree.url("exclude.txt")
        }
        #expect(message(all) == "Source directory does not exist: \(gone.path)")

        let withoutSourceProblem = options {
            $0.destinations = []
            $0.input = .fileList(tree.url("gone.txt"))
        }
        #expect(message(withoutSourceProblem) == "No destination directories specified")
    }
}
