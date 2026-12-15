@testable import CopyFileListKit
import Foundation
import Testing

/// The ten scenarios of the Python tool's `tests/test_copy_resume.py`, in the same order, run
/// through the planner and the copier.
@Suite struct CopyResumeTests {
    let tree = try! TempTree()
    let log = RecordingLog()

    var dest: URL { tree.url("dest") }
    var destFiles: [String] { CopyTestSupport.files(in: dest) }

    /// Plans and copies the files to the destination, as a run of the tool does.
    func run(_ files: [URL], verify: Bool = false, dryRun: Bool = false) async -> (plan: CopyPlan, outcome: CopyOutcome) {
        let plan = CopyPlanner.plan(files: files, destination: dest, verify: verify, dryRun: dryRun, log: log)
        let outcome = await FileCopier(dryRun: dryRun, verify: verify, log: log).copy(plan.toCopy)
        return (plan, outcome)
    }

    // MARK: The copier

    @Test func copyLeavesNoPartialFile() async throws {
        let source = try tree.file("src/clip.mov", "source data")

        let outcome = await FileCopier(log: log).copy([PlannedCopy(source: source, destination: tree.url("dest/clip.mov"))])

        #expect(outcome.copied.count == 1)
        #expect(outcome.bytesCopied == 11)
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(destFiles == ["clip.mov"])
    }

    @Test func interruptedCopyLeavesNothingUnderFinalName() async throws {
        // Python interrupts its copy after half the file is written. Here the copy is cancelled
        // as soon as it reports data written, which is the same moment
        try CopyTestSupport.sparseFile(at: tree.url("src/clip.mov"), size: 512 * 1024 * 1024)
        var copier = FileCopier(log: log)
        copier.progressInterval = .zero
        let file = PlannedCopy(source: tree.url("src/clip.mov"), destination: tree.url("dest/clip.mov"))

        let task = Task {
            await copier.copy([file]) { event in
                if let progress = event.progress, progress.bytesDone > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let outcome = await task.value

        #expect(outcome.cancelled)
        #expect(destFiles == [])
    }

    @Test func failedVerificationLeavesNoFile() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        var copier = FileCopier(verify: true, log: log)
        copier.verifyOverride = { _, _ in false }

        let outcome = await copier.copy([PlannedCopy(source: source, destination: tree.url("dest/clip.mov"))])

        #expect(outcome.copied.count == 0)
        #expect(outcome.bytesCopied == 0)
        #expect(destFiles == [])
        #expect(outcome.failures.first?.message == "File verification failed")
    }

    @Test func failedVerificationKeepsExistingFile() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "old")
        var copier = FileCopier(verify: true, log: log)
        copier.verifyOverride = { _, _ in false }

        _ = await copier.copy([PlannedCopy(source: source, destination: tree.url("dest/clip.mov"))])

        #expect(try tree.contents("dest/clip.mov") == "old")
        #expect(destFiles == ["clip.mov"])
    }

    @Test func filesMatch() throws {
        let source = try tree.file("a", "same size A")

        #expect(try CopyVerifier.filesMatch(source, tree.file("b", "same size A")))
        #expect(try !CopyVerifier.filesMatch(source, tree.file("c", "same size B")))
        #expect(try !CopyVerifier.filesMatch(source, tree.file("d", "shorter")))
    }

    // MARK: Planning and copying together

    @Test func completeExistingFileIsSkipped() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "source data")

        let (plan, outcome) = await run([source])

        #expect(!log.contains("REPLACING"))
        #expect(plan.replaced.count == 0)
        #expect(plan.existing.count == 1)
        #expect(outcome.copied.isEmpty)
        #expect(log.existing == ["clip.mov"])
    }

    @Test func incompleteExistingFileIsReplaced() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "sour")   // left by an interrupted copy

        let (plan, outcome) = await run([source])

        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(log.fileOnlyMessages.contains { $0.contains("REPLACING: " + tree.url("dest/clip.mov").path) })
        #expect(plan.replaced.count == 1)
        #expect(outcome.copied.count == 1)
        #expect(destFiles == ["clip.mov"])
    }

    @Test func dryRunReportsReplacementWithoutCopying() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "sour")

        let (plan, outcome) = await run([source], dryRun: true)

        #expect(try tree.contents("dest/clip.mov") == "sour")
        #expect(log.consoleMessages.contains { $0.contains("WOULD REPLACE: ") })
        #expect(plan.replaced.count == 1)
        #expect(outcome.copied.count == 1)
        #expect(destFiles == ["clip.mov"])
    }

    @Test func duplicateNamesFromTwoSourcesCopyOnce() async throws {
        let first = try tree.file("src/clip.mov", "from first drive")
        let second = try tree.file("src2/clip.mov", "from second drive")

        let (plan, outcome) = await run([first, second])

        #expect(try tree.contents("dest/clip.mov") == "from first drive")
        #expect(log.fileOnlyMessages.contains { $0.contains("SKIPPED duplicate: " + second.path) })
        #expect(plan.duplicates.count == 1)
        #expect(outcome.copied.count == 1)
    }

    @Test func verifyReplacesSameSizeFileWithDifferentContent() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "corrupted!!")   // same size

        _ = await run([source])
        #expect(try tree.contents("dest/clip.mov") == "corrupted!!")

        _ = await run([source], verify: true)
        #expect(try tree.contents("dest/clip.mov") == "source data")
    }
}
