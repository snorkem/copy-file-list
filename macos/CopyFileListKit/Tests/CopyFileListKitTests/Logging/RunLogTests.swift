import Foundation
import os
import Testing
@testable import CopyFileListKit

/// Collects the lines a log passes on to whoever is watching the run.
private final class Heard: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [(text: String, console: Bool)]())

    var listener: @Sendable (String, Bool) -> Void {
        { text, console in self.lines.withLock { $0.append((text, console)) } }
    }

    var all: [String] { lines.withLock { $0.map(\.text) } }
    var console: [String] { lines.withLock { $0.filter(\.console).map(\.text) } }
    var fileOnly: [String] { lines.withLock { $0.filter { !$0.console }.map(\.text) } }
}

/// 15 December 2026, 10:42:07 and a quarter, in a fixed time zone so the tests read the same everywhere.
private let fixedClock: RunClock = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 42, second: 7,
                                                  nanosecond: 250_000_000))!
    return RunClock(now: { date }, timeZone: calendar.timeZone)
}()

private let rule = "======================================================"

@Suite("The files a run writes")
struct RunLogTests {
    let tree: TempTree

    init() throws {
        tree = try TempTree()
    }

    private func makeLog(_ path: String = "logs/pull.log", dryRun: Bool = false, debug: Bool = false,
                         heard: Heard = Heard()) throws -> RunLog {
        try RunLog(logFile: tree.url(path), dryRun: dryRun, debug: debug, tool: "Copy File List for macOS 1.0",
                   clock: fixedClock, onLine: heard.listener)
    }

    // MARK: Names of the files

    @Test func theOtherFilesAreNamedAfterTheLog() {
        let files = RunLog.Files(logFile: URL(fileURLWithPath: "/Volumes/Edit/Logs/reel 3.log"))

        #expect(files.log.path == "/Volumes/Edit/Logs/reel 3.log")
        #expect(files.missing.path == "/Volumes/Edit/Logs/reel 3.log.missing.txt")
        #expect(files.existing.path == "/Volumes/Edit/Logs/reel 3.log.existing.txt")
        #expect(files.debug.path == "/Volumes/Edit/Logs/reel 3.log.debug.txt")
        #expect(files.burnInNames.path == "/Volumes/Edit/Logs/reel 3.log.burnin.txt")
        #expect(files.burnInReport.path == "/Volumes/Edit/Logs/reel 3.log.burnin.csv")
    }

    // MARK: Starting the files

    @Test func aNewLogStartsWithItsHeader() throws {
        let log = try makeLog()
        log.close()

        #expect(try tree.contents("logs/pull.log") == """
            \(rule)
            File Search and Copy Operation (Copy File List for macOS 1.0) - 2026-12-15 10:42:07

            """)
    }

    @Test func aNewRunIsAddedToAnExistingLog() throws {
        try tree.file("logs/pull.log", "earlier run\n")

        let log = try makeLog()
        log.close()

        #expect(try tree.contents("logs/pull.log") == """
            earlier run


            \(rule)
            NEW SESSION: File Search and Copy Operation (Copy File List for macOS 1.0) - 2026-12-15 10:42:07

            """)
    }

    @Test func theMissingAndExistingListsStartWithTheirHeaders() throws {
        let log = try makeLog()
        log.close()

        #expect(try tree.contents("logs/pull.log.missing.txt") == """
            === Missing Files Log ===
            === First Session: 20261215_104207 ===

            """)
        #expect(try tree.contents("logs/pull.log.existing.txt") == """
            === Existing Files Log ===
            === First Session: 20261215_104207 ===

            """)
    }

    @Test func aLaterRunAddsItsOwnSectionToTheLists() throws {
        try tree.file("logs/pull.log.missing.txt", "=== Missing Files Log ===\n=== First Session: 20261201_090000 ===\nA001\n")

        let log = try makeLog()
        log.logMissing("B002")
        log.close()

        #expect(try tree.contents("logs/pull.log.missing.txt") == """
            === Missing Files Log ===
            === First Session: 20261201_090000 ===
            A001


            === Missing Files Log ===
            === Session: 20261215_104207 ===
            B002

            """)
        // The existing list was not there before, so this run is its first
        #expect(try tree.contents("logs/pull.log.existing.txt").contains("=== First Session: 20261215_104207 ==="))
    }

    @Test func theFolderForTheLogIsCreated() throws {
        let log = try makeLog("not/there/yet/pull.log")
        log.close()

        #expect(tree.exists("not/there/yet/pull.log"))
    }

    @Test func aFolderThatCannotBeCreatedStopsTheRun() throws {
        try tree.file("blocker", "a file where a folder is wanted")

        #expect {
            _ = try makeLog("blocker/logs/pull.log")
        } throws: { error in
            let message = (error as? LocalizedError)?.errorDescription ?? ""
            return message.hasPrefix("Failed to create log directory: \(tree.url("blocker/logs").path) - ")
        }
    }

    // MARK: Lines

    @Test func linesGoToTheLogFileAndTheListener() throws {
        let heard = Heard()
        let log = try makeLog(heard: heard)

        log.log("Source Directories: /Volumes/A")
        log.log("  No files found matching: A001 in any source directory", console: false)
        log.close()

        #expect(try tree.contents("logs/pull.log").hasSuffix("""
            Source Directories: /Volumes/A
              No files found matching: A001 in any source directory

            """))
        #expect(heard.console == ["Source Directories: /Volumes/A"])
        #expect(heard.fileOnly == ["  No files found matching: A001 in any source directory"])
    }

    @Test func aLineIsOnDiskAsSoonAsItIsLogged() throws {
        let log = try makeLog()

        log.log("still running")

        // Read before the log is closed: a crash must not lose what was logged
        #expect(try tree.contents("logs/pull.log").hasSuffix("still running\n"))
        log.close()
    }

    @Test func missingNamesAndExistingFilesAreListed() throws {
        let log = try makeLog()

        log.logMissing("A001_C002")
        log.logMissing("A001_C003")
        log.logExisting("B001_C001.mov")
        log.close()

        #expect(try tree.contents("logs/pull.log.missing.txt").hasSuffix("===\nA001_C002\nA001_C003\n"))
        #expect(try tree.contents("logs/pull.log.existing.txt").hasSuffix("===\nB001_C001.mov\n"))
    }

    @Test func linesLoggedFromManyTasksAtOnceAllArrive() async throws {
        let heard = Heard()
        let log = try makeLog(heard: heard)

        await withTaskGroup(of: Void.self) { group in
            for number in 0..<200 {
                group.addTask { log.log("line \(number)") }
            }
        }
        log.close()

        let written = try tree.contents("logs/pull.log").split(separator: "\n").filter { $0.hasPrefix("line ") }
        #expect(Set(written).count == 200)
        #expect(heard.console.count == 200)
    }

    // MARK: Dry runs

    @Test func aDryRunWritesNoFiles() throws {
        let heard = Heard()
        let log = try makeLog(dryRun: true, heard: heard)

        log.log("Would copy: A001.mov")
        log.log("for the file only", console: false)
        log.logMissing("A002")
        log.logExisting("A003.mov")
        log.close()

        #expect(!tree.exists("logs"))
        #expect(heard.console == ["Would copy: A001.mov"])
    }

    // MARK: Debug log

    @Test func withoutDebugNothingIsKeptOfDebugLines() throws {
        let heard = Heard()
        let log = try makeLog(heard: heard)

        log.debug("Will copy: a -> b")
        log.close()

        #expect(!tree.exists("logs/pull.log.debug.txt"))
        #expect(heard.all.isEmpty)
        #expect(try !tree.contents("logs/pull.log").contains("Will copy"))
    }

    @Test func theDebugLogHoldsEveryConsoleLineAndEachDebugLineOnce() throws {
        let heard = Heard()
        let log = try makeLog(debug: true, heard: heard)

        log.log("Files to copy: 2")
        log.log("for the log file only", console: false)
        log.debug("Will copy: a -> b")
        log.close()

        #expect(try tree.contents("logs/pull.log.debug.txt") == """
            2026-12-15 10:42:07.250 - DEBUG: Debug logging initialized to: \(tree.url("logs/pull.log.debug.txt").path)
            Files to copy: 2
            2026-12-15 10:42:07.250 - DEBUG: Will copy: a -> b

            """)
        #expect(heard.console == [
            "DEBUG: Debug logging initialized to: \(tree.url("logs/pull.log.debug.txt").path)",
            "Files to copy: 2",
            "DEBUG: Will copy: a -> b",
        ])
        // Debug lines stay out of the run log itself
        #expect(try !tree.contents("logs/pull.log").contains("DEBUG"))
    }

    @Test func theDebugLogIsStartedAfreshForEachRun() throws {
        try tree.file("logs/pull.log.debug.txt", "from the run before\n")

        let log = try makeLog(debug: true)
        log.close()

        #expect(try !tree.contents("logs/pull.log.debug.txt").contains("from the run before"))
    }

    @Test func aDryRunStillKeepsADebugLog() throws {
        let log = try makeLog(dryRun: true, debug: true)

        log.log("Would copy: A001.mov")
        log.debug("looked in /Volumes/A")
        log.close()

        #expect(tree.listing("logs") == ["pull.log.debug.txt"])
        let debugLog = try tree.contents("logs/pull.log.debug.txt")
        #expect(debugLog.contains("Would copy: A001.mov\n"))
        #expect(debugLog.contains(" - DEBUG: looked in /Volumes/A\n"))
    }

    // MARK: Trouble writing

    @Test func aLogThatCannotBeWrittenIsReportedOnceAndTheRunGoesOn() throws {
        // A folder sits where the log file should be
        try tree.folder("logs/pull.log")
        let heard = Heard()

        let log = try makeLog(heard: heard)
        log.log("first")
        log.log("second")
        log.logMissing("A001")
        log.close()

        let errors = heard.console.filter { $0.hasPrefix("Error initializing log file \(tree.url("logs/pull.log").path): ") }
        #expect(errors.count == 1)
        #expect(heard.console.suffix(2) == ["first", "second"])
        // The other files are still written
        #expect(try tree.contents("logs/pull.log.missing.txt").hasSuffix("A001\n"))
    }

    @Test(.enabled(if: TestVolume.isAvailable), .timeLimit(.minutes(2)))
    func linesLoggedWhileTheDiskIsFullAreWrittenOnceThereIsRoomAgain() async throws {
        let volume = try await TestVolume.mounted(megabytes: 4, in: tree)
        defer { volume.detach() }
        let file = volume.mountPoint.appendingPathComponent("pull.log")
        let heard = Heard()
        let log = try RunLog(logFile: file, dryRun: false, debug: false, clock: fixedClock, onLine: heard.listener)
        log.log("before")

        // Fill the disk to the last byte, then log more than any space left over in the log's last block
        let filler = volume.mountPoint.appendingPathComponent("filler")
        let descriptor = open(filler.path, O_WRONLY | O_CREAT, 0o644)
        try #require(descriptor >= 0)
        for count in [65_536, 4_096, 512, 1] {
            let block = [UInt8](repeating: 1, count: count)
            while write(descriptor, block, count) == count {}
        }
        close(descriptor)
        let long = (1...20).map { "\($0) " + String(repeating: "x", count: 4_000) }
        long.forEach { log.log($0) }
        let warnings = heard.console.filter { $0.hasPrefix("Warning: ") }
        #expect(warnings == ["Warning: Could not write to the log file \(file.path): No space left on device"])

        try FileManager.default.removeItem(at: filler)
        log.log("after")
        log.close()

        let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        #expect(Array(lines.suffix(23)) == ["before"] + long + ["after", ""])
    }
}

@Suite("Dates and times in the log")
struct RunClockTests {
    @Test func theThreeFormats() {
        #expect(fixedClock.stamp() == "2026-12-15 10:42:07")
        #expect(fixedClock.preciseStamp() == "2026-12-15 10:42:07.250")
        #expect(fixedClock.compactStamp() == "20261215_104207")
    }

    @Test func singleDigitsArePadded() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 3, minute: 4, second: 5))!
        let clock = RunClock(now: { date }, timeZone: calendar.timeZone)

        #expect(clock.stamp() == "2027-01-02 03:04:05")
        #expect(clock.preciseStamp() == "2027-01-02 03:04:05.000")
        #expect(clock.compactStamp() == "20270102_030405")
    }
}
