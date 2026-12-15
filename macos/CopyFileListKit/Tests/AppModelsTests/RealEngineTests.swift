import AppModels
import CopyFileListKit
import Foundation
import Testing

/// The app's models driven by the real engine on a small folder of files, the way the window
/// drives them: fill in the form, press a button, read the status line and the lists.
@Suite final class RealEngineTests {
    private let root: URL
    private let defaultsName: String
    private let model: AppModel

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("copyfilelist-app-tests-\(UUID().uuidString)", isDirectory: true)
        defaultsName = "copyfilelist-tests-\(UUID().uuidString)"
        model = AppModel(store: SettingsStore(defaults: UserDefaults(suiteName: defaultsName)!)) { options in
            CopyRun(options: options, tool: "the tests").start()
        }

        try write("cards/A/A001_C001.mov", "first clip")
        try write("cards/A/A001_C002.mov", "second clip")
        try write("lists/pull.txt", "A001_C001\nA001_C002\nZ999_C001\n")
        model.form.sources = [url("cards/A")]
        model.form.destinations = [url("pulls")]
        model.form.logFile = url("logs/pull.log").path
        model.form.fileListPath = url("lists/pull.txt").path
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removePersistentDomain(forName: defaultsName)
    }

    private func url(_ path: String) -> URL {
        root.appendingPathComponent(path)
    }

    private func write(_ path: String, _ contents: String) throws {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
    }

    private func files(in path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url(path).path)) ?? []).sorted()
    }

    private let bothClips = Int64("first clip".count + "second clip".count)

    @Test func copyingFillsTheListsAndSaysWhatWasDone() async throws {
        await model.start(.copy)?.value

        #expect(model.problem == nil)
        #expect(model.monitor.state == .finished(.succeeded))
        #expect(model.monitor.statusText == "Done. 2 files copied (\(RunFormat.bytes(bothClips))), 1 name not found.")
        #expect(files(in: "pulls") == ["A001_C001.mov", "A001_C002.mov"])
        #expect(model.monitor.copied.map(\.destination.lastPathComponent).sorted() == ["A001_C001.mov", "A001_C002.mov"])
        #expect(model.monitor.missing.map(\.name) == ["Z999_C001"])
        #expect(model.monitor.skipped.isEmpty)
        #expect(model.monitor.failed.isEmpty)
        #expect(model.monitor.fraction == 1)
        #expect(model.monitor.logLines.contains("Files copied : 2"))
        #expect(model.monitor.logLines.contains("Patterns with no matches: 1"))
        // The list that needs looking at takes the log's place
        #expect(model.resultsTab == .missing)
        #expect(model.lastLogFile?.path == url("logs/pull.log").path)
        #expect(FileManager.default.fileExists(atPath: url("logs/pull.log").path))
    }

    @Test func aDryRunTouchesNothingAndSaysWhatWouldBeDone() async throws {
        await model.start(.dryRun)?.value

        #expect(model.monitor.state == .finished(.succeeded))
        #expect(model.monitor.statusText
            == "Dry run done. 2 files would be copied (\(RunFormat.bytes(bothClips))), 1 name not found.")
        #expect(files(in: "pulls").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url("logs").path))
        #expect(model.monitor.copied.count == 2)
        #expect(model.lastLogFile == nil)
    }

    @Test func aSecondCopyListsTheFilesAlreadyThere() async throws {
        await model.start(.copy)?.value
        await model.start(.copy)?.value

        #expect(model.monitor.state == .finished(.succeeded))
        #expect(model.monitor.statusText == "Done. No files copied, 2 already there, 1 name not found.")
        #expect(model.monitor.copied.isEmpty)
        #expect(model.monitor.skipped.map(\.note) == ["Already at the destination", "Already at the destination"])
    }

    @Test func aFolderThatHasGoneFailsTheRunWithTheReason() async throws {
        try FileManager.default.removeItem(at: url("cards/A"))

        await model.start(.copy)?.value

        #expect(model.monitor.state == .finished(.failed("Source directory does not exist: \(url("cards/A").path)")))
        #expect(model.monitor.statusText == "Source directory does not exist: \(url("cards/A").path)")
        #expect(files(in: "pulls").isEmpty)
    }

    @Test func namesTypedInAreFoundWithoutAListFile() async throws {
        model.form.usesTypedNames = true
        model.form.typedNames = "A001_C002\n# a note\n\nNOT_THERE\n"

        await model.start(.copy)?.value

        #expect(model.monitor.state == .finished(.succeeded))
        #expect(files(in: "pulls") == ["A001_C002.mov"])
        #expect(model.monitor.missing.map(\.name) == ["NOT_THERE"])
    }

    @Test func aFileThatCannotBeReadEndsTheRunWithProblemsAndIsListed() async throws {
        let locked = url("cards/A/A001_C002.mov")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }

        await model.start(.copy)?.value

        #expect(model.monitor.state == .finished(.finishedWithProblems))
        #expect(model.monitor.statusText == "Finished with problems: 1 file could not be copied. "
            + "1 file copied (\(RunFormat.bytes(Int64("first clip".count)))), 1 name not found.")
        #expect(model.monitor.failed.map(\.source.lastPathComponent) == ["A001_C002.mov"])
        #expect(model.monitor.failed.first?.note.contains("Permission denied") == true)
        #expect(model.resultsTab == .failed)
    }
}
