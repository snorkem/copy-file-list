@testable import CopyFileListKit
import Foundation
import Testing

@Suite struct FileCopierTests {
    let tree = try! TempTree()
    let log = RecordingLog()

    var dest: URL { tree.url("dest") }

    func planned(_ source: String, _ destination: String) -> PlannedCopy {
        PlannedCopy(source: tree.url(source), destination: tree.url(destination))
    }

    /// The files in the destination folder, hidden ones included.
    var destFiles: [String] { CopyTestSupport.files(in: dest) }

    // MARK: A plain copy

    @Test func aFileIsCopiedAndReported() async throws {
        try tree.file("src/clip.mov", "source data")
        let file = planned("src/clip.mov", "dest/clip.mov")

        let outcome = await FileCopier(log: log).copy([file])

        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(destFiles == ["clip.mov"])
        #expect(outcome.copied == [file])
        #expect(outcome.bytesCopied == 11)
        #expect(outcome.failures.isEmpty)
        #expect(!outcome.cancelled)
        #expect(outcome.seconds > 0)
        #expect(log.lines == [.init(message: "  Copied to: \(file.destination.path)", console: false)])
    }

    @Test func foldersAboveTheDestinationAreMade() async throws {
        try tree.file("src/shot.0001.dpx", "frame")
        let file = planned("src/shot.0001.dpx", "new/dest/shot/shot.0001.dpx")

        let outcome = await FileCopier().copy([file])

        #expect(outcome.copied == [file])
        #expect(try tree.contents("new/dest/shot/shot.0001.dpx") == "frame")
    }

    @Test func anEmptyFileIsCopied() async throws {
        try tree.file("src/empty.mov", "")

        let outcome = await FileCopier(verify: true).copy([planned("src/empty.mov", "dest/empty.mov")])

        #expect(outcome.copied.count == 1)
        #expect(outcome.bytesCopied == 0)
        #expect(try tree.contents("dest/empty.mov") == "")
    }

    @Test func nothingToCopyDoesNothing() async {
        let events = Collected<CopyEvent>()

        let outcome = await FileCopier(log: log).copy([]) { events.add($0) }

        #expect(outcome.copied.isEmpty)
        #expect(outcome.bytesCopied == 0)
        #expect(!outcome.cancelled)
        #expect(events.values.isEmpty)
        #expect(log.messages.isEmpty)
    }

    @Test func anExistingFileIsReplaced() async throws {
        try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "sour")

        let outcome = await FileCopier().copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.copied.count == 1)
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(destFiles == ["clip.mov"])
    }

    @Test func aSymbolicLinkIsCopiedAsTheFileItPointsTo() async throws {
        let target = try tree.file("elsewhere/real.mov", "source data")
        try tree.folder("src")
        try FileManager.default.createSymbolicLink(at: tree.url("src/clip.mov"), withDestinationURL: target)

        let outcome = await FileCopier().copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.bytesCopied == 11)
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(try CopyTestSupport.status(of: tree.url("dest/clip.mov")).st_mode & S_IFMT == S_IFREG)
    }

    /// The destination must get the name the source has, not one that only looks the same: a
    /// share that tells the two spellings of an accent apart would otherwise hold a different name.
    @Test(arguments: ["Caf\u{E9}_C001.mov", "Cafe\u{301}_C001.mov"])
    func aCopyHasItsSourcesNameByteForByte(name: String) async throws {
        let source = try CopyTestSupport.exactFile(tree.root.path + "/src/" + name, "source data")
        try #require(CopyTestSupport.bytes(CopyTestSupport.rawNames(in: tree.url("src"))) == CopyTestSupport.bytes([name]))
        let plan = CopyPlanner.plan(files: [source], destination: dest, verify: false)

        let outcome = await FileCopier(verify: true, log: log).copy(plan.toCopy)

        #expect(outcome.copied.count == 1)
        #expect(CopyTestSupport.bytes(CopyTestSupport.rawNames(in: dest)) == CopyTestSupport.bytes([name]))
        // A second run sees the copy as already there
        let again = CopyPlanner.plan(files: [source], destination: dest, verify: true)
        #expect(again.existing.count == 1 && again.toCopy.isEmpty)
    }

    @Test func aSubfolderIsMadeWithItsNameByteForByte() async throws {
        let name = "sh\u{F4}t.0001.dpx", folder = "sh\u{F4}t"
        let source = try CopyTestSupport.exactFile(tree.root.path + "/src/" + name, "frame")
        let plan = CopyPlanner.plan(files: [source], destination: dest, subfolders: [source: folder], verify: false)

        let outcome = await FileCopier().copy(plan.toCopy)

        #expect(outcome.copied.count == 1)
        #expect(CopyTestSupport.bytes(CopyTestSupport.rawNames(in: dest)) == CopyTestSupport.bytes([folder]))
        #expect(CopyTestSupport.bytes(CopyTestSupport.rawNames(in: CopyTestSupport.exactURL(dest.path + "/" + folder, isDirectory: true)))
                    == CopyTestSupport.bytes([name]))
    }

    // MARK: The partial file

    @Test func thePartialFileKeepsTheNamesBytes() {
        let destination = CopyTestSupport.exactURL(tree.root.path + "/D\u{E9}st/Caf\u{E9}_C001.mov")

        let partial = FileCopier.partialURL(for: destination)

        #expect(Array(partial.path.utf8) == Array((tree.root.path + "/D\u{E9}st/.Caf\u{E9}_C001.mov.partial").utf8))
    }

    @Test func thePartialFileIsHiddenBesideTheFinalOne() {
        #expect(FileCopier.partialURL(for: tree.url("dest/clip.mov")) == tree.url("dest/.clip.mov.partial"))
        #expect(FileCopier.partialURL(for: tree.url("dest/shot/shot.0001.dpx")).path == tree.url("dest/shot/.shot.0001.dpx.partial").path)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func thePartialFileHasTheNamePythonGivesIt() async throws {
        let destinations = ["dest/clip.mov", "dest/shot/shot.0001.dpx", "dest/no extension", "dest/.hidden.mov"].map { tree.url($0).path }
        let python = try await PythonCalls.shared.json([String].self, """
            import json, copy_file_list
            print(json.dumps([copy_file_list.FileCopier.partial_path(path) for path in sys.argv[1:]]))
            """, arguments: destinations)

        #expect(destinations.map { FileCopier.partialURL(for: URL(fileURLWithPath: $0)).path } == python)
    }

    @Test func dataGoesToThePartialFileAndTheFinalNameAppearsOnlyWhenItIsComplete() async throws {
        let size: UInt64 = 24 * 1024 * 1024
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: size, marks: [
            (0, Data("start".utf8)), (size / 2, Data("middle".utf8)), (size - 3, Data("end".utf8)),
        ])
        let file = planned("src/big.mov", "dest/big.mov")
        let partial = tree.url("dest/.big.mov.partial")
        // What is in the destination folder each time the copy reports from inside the file
        let sightings = Collected<(bytes: Int64, partialSize: Int64?, finalExists: Bool)>()
        var copier = FileCopier(log: log)
        copier.progressInterval = .zero

        let outcome = await copier.copy([file]) { event in
            guard let progress = event.progress, progress.currentFile != nil, progress.bytesDone > 0 else { return }
            let partialSize = try? CopyVerifier.fileSize(partial)
            sightings.add((progress.bytesDone, partialSize, FileManager.default.fileExists(atPath: file.destination.path)))
        }

        #expect(outcome.copied == [file])
        #expect(sightings.values.count >= 3, "The copy should report several times inside a file of this size")
        for sighting in sightings.values {
            #expect(!sighting.finalExists)
            let partialSize = try #require(sighting.partialSize, "The partial file should be there during the copy")
            #expect(partialSize > 0 && partialSize <= Int64(size))
        }
        #expect(sightings.values.contains { $0.bytes < Int64(size) })
        #expect(destFiles == ["big.mov"])
        #expect(try CopyVerifier.filesMatch(file.source, file.destination))
    }

    @Test func anExistingFileKeepsItsOldContentsUntilTheNewCopyIsComplete() async throws {
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: 8 * 1024 * 1024, marks: [(0, Data("new".utf8))])
        try tree.file("dest/big.mov", "old contents")
        let file = planned("src/big.mov", "dest/big.mov")
        let seen = Collected<String?>()
        var copier = FileCopier()
        copier.progressInterval = .zero

        let outcome = await copier.copy([file]) { event in
            guard let progress = event.progress, progress.currentFile != nil, progress.bytesDone > 0 else { return }
            seen.add(try? String(contentsOf: file.destination, encoding: .utf8))
        }

        #expect(outcome.copied == [file])
        #expect(seen.values.count >= 3)
        #expect(seen.values.allSatisfy { $0 == "old contents" })
        #expect(try CopyVerifier.filesMatch(file.source, file.destination))
        #expect(destFiles == ["big.mov"])
    }

    @Test func aPartialFileLeftByAnEarlierRunIsOverwritten() async throws {
        try tree.file("src/clip.mov", "source data")
        let leftover = try tree.file("dest/.clip.mov.partial", "what an interrupted copy left behind, longer than the source")
        try CopyTestSupport.setPermissions(0o444, of: leftover)

        let outcome = await FileCopier(verify: true).copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.isEmpty)
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(destFiles == ["clip.mov"])
    }

    @Test func aLockedPartialFileLeftByAnEarlierRunIsOverwritten() async throws {
        // The Python tool leaves one of these behind when it fails to copy a locked file
        try tree.file("src/clip.mov", "source data")
        let leftover = try tree.file("dest/.clip.mov.partial", "left locked by an earlier run")
        try #require(chflags(leftover.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(leftover.path, 0) }

        let outcome = await FileCopier(log: log).copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.isEmpty)
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(destFiles == ["clip.mov"])
    }

    @Test func aLinkLeftWhereThePartialFileGoesIsReplacedAndWhatItPointedToIsLeftAlone() async throws {
        try tree.file("src/clip.mov", "source data")
        let bystander = try tree.file("elsewhere/precious.mov", "not to be touched")
        try tree.folder("dest")
        try FileManager.default.createSymbolicLink(at: tree.url("dest/.clip.mov.partial"), withDestinationURL: bystander)

        let outcome = await FileCopier().copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.isEmpty)
        #expect(try tree.contents("elsewhere/precious.mov") == "not to be touched")
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(try CopyTestSupport.status(of: tree.url("dest/clip.mov")).st_mode & S_IFMT == S_IFREG)
        #expect(destFiles == ["clip.mov"])
    }

    // MARK: Progress

    @Test func progressInsideAFileWaitsForTheIntervalWhileFileBoundariesAreAlwaysReported() async throws {
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: 16 * 1024 * 1024)
        let file = planned("src/big.mov", "dest/big.mov")
        let events = Collected<CopyProgress>()
        var copier = FileCopier()
        copier.progressInterval = .seconds(3_600)

        _ = await copier.copy([file]) { if let progress = $0.progress { events.add(progress) } }

        // With an hour between reports, only the start and the end of the file are left
        #expect(events.values.map(\.bytesDone) == [0, 16 * 1024 * 1024])
        #expect(events.values.map(\.currentFile) == [file.source, nil])
    }

    @Test func progressCountsFilesAndBytesAndIsSentAtEveryFileBoundary() async throws {
        try tree.file("src/a.mov", bytes: 1_000)
        try tree.file("src/b.mov", bytes: 3_000)
        let files = [planned("src/a.mov", "dest/a.mov"), planned("src/b.mov", "dest/b.mov")]
        let events = Collected<CopyEvent>()

        let outcome = await FileCopier().copy(files) { events.add($0) }

        let progress = events.values.compactMap(\.progress)
        #expect(outcome.bytesCopied == 4_000)
        #expect(events.values.compactMap(\.copiedFile) == files)
        // Before each file and after each file
        #expect(progress.map(\.filesDone) == [0, 1, 1, 2])
        #expect(progress.map(\.bytesDone) == [0, 1_000, 1_000, 4_000])
        #expect(progress.map(\.currentFile) == [files[0].source, nil, files[1].source, nil])
        #expect(progress.allSatisfy { $0.filesTotal == 2 && $0.bytesTotal == 4_000 })
        #expect(progress.last?.fraction == 1)
        // Each file is announced as copied before the progress that counts it
        let order = events.values.map { $0.progress.map { "progress \($0.filesDone)" } ?? "copied" }
        #expect(order == ["progress 0", "copied", "progress 1", "progress 1", "copied", "progress 2"])
    }

    @Test func progressInsideAFileCarriesBytesAndSpeed() async throws {
        let size: Int64 = 32 * 1024 * 1024
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: UInt64(size))
        try tree.file("src/small.mov", bytes: 500)
        let files = [planned("src/small.mov", "dest/small.mov"), planned("src/big.mov", "dest/big.mov")]
        let events = Collected<CopyProgress>()
        var copier = FileCopier()
        copier.progressInterval = .zero

        let outcome = await copier.copy(files) { if let progress = $0.progress { events.add(progress) } }

        let inside = events.values.filter { $0.currentFile == files[1].source && $0.bytesDone > 500 }
        #expect(inside.count >= 3)
        #expect(inside.allSatisfy { $0.filesDone == 1 && $0.filesTotal == 2 && $0.bytesTotal == size + 500 })
        #expect(inside.allSatisfy { $0.bytesDone <= size + 500 && $0.bytesPerSecond > 0 })
        #expect(inside.map(\.bytesDone) == inside.map(\.bytesDone).sorted(), "Bytes done should only go up")
        let last = try #require(events.values.last)
        #expect(last.bytesDone == size + 500)
        #expect(last.filesDone == 2)
        // The last figure is the speed of the whole copy
        let overall = Double(outcome.bytesCopied) / outcome.seconds
        #expect(last.bytesPerSecond > overall * 0.5 && last.bytesPerSecond < overall * 2)
    }

    @Test func progressInsideAFileIsHeldToAboutTenTimesASecondUnlessTestsAskForMore() {
        #expect(FileCopier().progressInterval == .milliseconds(100))
    }

    @Test func progressInsideAFileIsNotSentMoreOftenThanTheInterval() async throws {
        let size: UInt64 = 96 * 1024 * 1024
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: size)
        let file = planned("src/big.mov", "dest/big.mov")
        let clock = ContinuousClock()
        let times = Collected<ContinuousClock.Instant>()
        var copier = FileCopier()
        copier.progressInterval = .milliseconds(25)

        let outcome = await copier.copy([file]) { event in
            guard let progress = event.progress, progress.currentFile != nil, progress.bytesDone > 0 else { return }
            times.add(clock.now)
        }

        #expect(outcome.copied == [file])
        // The copy tells the copier about every block it writes, which is far more often than this
        #expect(Double(times.values.count) <= outcome.seconds / 0.025 + 1)
        for (earlier, later) in zip(times.values, times.values.dropFirst()) {
            #expect(later - earlier >= .milliseconds(24))
        }
    }

    @Test func aFileThatFailsStillCountsTowardsTheProgressSoItReachesTheEnd() async throws {
        try tree.file("src/good.mov", bytes: 700)
        let unreadable = try tree.file("src/unreadable.mov", bytes: 300)
        try CopyTestSupport.setPermissions(0o000, of: unreadable)
        defer { try? CopyTestSupport.setPermissions(0o644, of: unreadable) }
        let events = Collected<CopyProgress>()

        let outcome = await FileCopier().copy([planned("src/unreadable.mov", "dest/unreadable.mov"), planned("src/good.mov", "dest/good.mov")]) {
            if let progress = $0.progress { events.add(progress) }
        }

        #expect(outcome.bytesCopied == 700)
        let last = try #require(events.values.last)
        #expect(last.filesDone == 2 && last.bytesDone == 1_000 && last.bytesTotal == 1_000)
    }

    // MARK: Failures

    @Test func aFileThatCannotBeReadFailsAndTheNextIsStillCopied() async throws {
        let unreadable = try tree.file("src/unreadable.mov", "secret")
        try tree.file("src/good.mov", "source data")
        try CopyTestSupport.setPermissions(0o000, of: unreadable)
        defer { try? CopyTestSupport.setPermissions(0o644, of: unreadable) }
        let bad = planned("src/unreadable.mov", "dest/unreadable.mov"), good = planned("src/good.mov", "dest/good.mov")
        let events = Collected<CopyEvent>()

        let outcome = await FileCopier(log: log).copy([bad, good]) { events.add($0) }

        let message = "[Errno 13] Permission denied: '\(unreadable.path)'"
        #expect(outcome.copied == [good])
        #expect(outcome.bytesCopied == 11)
        #expect(outcome.failures == [CopyFailure(file: bad, message: message)])
        #expect(!outcome.cancelled)
        #expect(events.values.compactMap(\.failure) == outcome.failures)
        #expect(events.values.compactMap(\.copiedFile) == [good])
        #expect(destFiles == ["good.mov"])
        #expect(log.lines == [
            .init(message: "  ERROR: Failed to copy: \(bad.source.path) -> \(bad.destination.path)", console: false),
            .init(message: "  Error details: \(message)", console: false),
            .init(message: "  Copied to: \(good.destination.path)", console: false),
            .init(message: "\nWARNING: 1 files could not be copied:", console: true),
            .init(message: "  \(bad.source.path) -> \(bad.destination.path): \(message)", console: true),
        ])
    }

    @Test func aSourceThatHasGoneFails() async throws {
        let file = planned("src/gone.mov", "dest/gone.mov")

        let outcome = await FileCopier(log: log).copy([file])

        #expect(outcome.copied.isEmpty)
        #expect(outcome.failures == [CopyFailure(file: file, message: "[Errno 2] No such file or directory: '\(file.source.path)'")])
        #expect(destFiles.isEmpty)
    }

    @Test func aDestinationThatCannotBeWrittenToFailsNamingThePartialFile() async throws {
        try tree.file("src/clip.mov", "source data")
        let folder = try tree.folder("dest")
        try CopyTestSupport.setPermissions(0o555, of: folder)
        defer { try? CopyTestSupport.setPermissions(0o755, of: folder) }
        let file = planned("src/clip.mov", "dest/clip.mov")

        let outcome = await FileCopier(log: log).copy([file])

        #expect(outcome.failures == [CopyFailure(
            file: file, message: "[Errno 13] Permission denied: '\(tree.url("dest/.clip.mov.partial").path)'")])
        #expect(destFiles.isEmpty)
    }

    @Test func aDestinationFolderThatCannotBeMadeFails() async throws {
        try tree.file("src/clip.mov", "source data")
        try tree.file("dest/shot", "a file where the folder should be")
        let file = planned("src/clip.mov", "dest/shot/clip.mov")

        let outcome = await FileCopier(log: log).copy([file])

        #expect(outcome.failures == [CopyFailure(file: file, message: "[Errno 17] File exists: '\(tree.url("dest/shot").path)'")])
        #expect(destFiles == ["shot"])
    }

    @Test func theWarningListsTheFirstTenFailuresAndCountsTheRest() async throws {
        let files = (1...12).map { planned("src/gone\($0).mov", "dest/gone\($0).mov") }

        let outcome = await FileCopier(log: log).copy(files)

        #expect(outcome.failures.count == 12)
        let warning = log.consoleMessages
        #expect(warning.count == 12)
        #expect(warning.first == "\nWARNING: 12 files could not be copied:")
        #expect(warning.dropFirst().dropLast() == files.prefix(10).map {
            "  \($0.source.path) -> \($0.destination.path): [Errno 2] No such file or directory: '\($0.source.path)'"
        }[...])
        #expect(warning.last == "  ... and 2 more failures")
    }

    @Test func tenFailuresAreAllListedWithNoCountOfMore() async throws {
        let files = (1...10).map { planned("src/gone\($0).mov", "dest/gone\($0).mov") }

        _ = await FileCopier(log: log).copy(files)

        #expect(log.consoleMessages.count == 11)
        #expect(!log.contains("more failures"))
    }

    @Test func aFailureLeavesAnExistingFileAndNoPartialFile() async throws {
        try tree.file("dest/clip.mov", "old")
        try tree.file("dest/.clip.mov.partial", "left by an earlier run")

        let outcome = await FileCopier(log: log).copy([planned("src/gone.mov", "dest/clip.mov")])

        #expect(outcome.failures.count == 1)
        #expect(try tree.contents("dest/clip.mov") == "old")
        // Python clears the partial file away after every attempt, and so does this
        #expect(destFiles == ["clip.mov"])
    }

    // MARK: Verifying

    @Test func aVerifiedCopyLogsBothHashes() async throws {
        try tree.file("src/clip.mov", "source data")
        let file = planned("src/clip.mov", "dest/clip.mov")
        let hash = try CopyVerifier.hash(of: file.source).hex

        let outcome = await FileCopier(verify: true, log: log).copy([file])

        #expect(outcome.copied == [file])
        #expect(log.lines == [
            .init(message: "  VERIFY SUCCESS: \(file.source.path)\n  11 bytes, XXHash64 full hash\n  Source: \(hash)\n  Destination: \(hash)",
                  console: true),
            .init(message: "  Copied to: \(file.destination.path)", console: false),
        ])
    }

    @Test func aLargeFileIsVerifiedBySampledHash() async throws {
        try tree.file("src/clip.mov", bytes: 100_000)
        let file = planned("src/clip.mov", "dest/clip.mov")
        var copier = FileCopier(verify: true, log: log)
        copier.sampleThreshold = 50_000
        let hash = try CopyVerifier.hash(of: file.source, sampleAbove: 50_000).hex

        let outcome = await copier.copy([file])

        #expect(outcome.copied == [file])
        #expect(log.consoleMessages == [
            "  VERIFY SUCCESS: \(file.source.path)\n  100000 bytes, XXHash64 sampled hash\n  Source: \(hash)\n  Destination: \(hash)"])
    }

    @Test func aCopyThatFailsVerificationIsAFailureAndLeavesNoFile() async throws {
        try tree.file("src/clip.mov", "source data")
        let file = planned("src/clip.mov", "dest/clip.mov")
        let checked = Collected<[URL]>()
        var copier = FileCopier(verify: true, log: log)
        copier.verifyOverride = { source, copy in
            checked.add([source, copy])
            return false
        }

        let outcome = await copier.copy([file])

        #expect(outcome.copied.isEmpty)
        #expect(outcome.bytesCopied == 0)
        #expect(outcome.failures == [CopyFailure(file: file, message: "File verification failed")])
        #expect(destFiles.isEmpty)
        // The copy is checked while it is still the partial file
        #expect(checked.values == [[file.source, tree.url("dest/.clip.mov.partial")]])
        #expect(log.lines == [
            .init(message: "  ERROR: File verification failed: \(file.source.path) -> \(file.destination.path)", console: false),
            .init(message: "\nWARNING: 1 files could not be copied:", console: true),
            .init(message: "  \(file.source.path) -> \(file.destination.path): File verification failed", console: true),
        ])
    }

    @Test func aCopyThatFailsVerificationLeavesAnExistingFileUntouched() async throws {
        try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "old")
        var copier = FileCopier(verify: true, log: log)
        copier.verifyOverride = { _, _ in false }

        let outcome = await copier.copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.count == 1)
        #expect(try tree.contents("dest/clip.mov") == "old")
        #expect(destFiles == ["clip.mov"])
    }

    @Test func withoutVerifyTheCopyIsNotChecked() async throws {
        try tree.file("src/clip.mov", "source data")
        var copier = FileCopier(verify: false, log: log)
        copier.verifyOverride = { _, _ in false }

        let outcome = await copier.copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.copied.count == 1)
        #expect(!log.contains("VERIFY"))
    }

    @Test func checkingACopyReportsADifferentSize() throws {
        let source = try tree.file("src/clip.mov", "source data")
        let copy = try tree.file("dest/.clip.mov.partial", "sour")

        #expect(!FileCopier(verify: true, log: log).verifyCopy(source, against: copy))
        #expect(log.lines == [.init(
            message: "  VERIFY ERROR: File size mismatch: \(source.path) (11 bytes) -> \(copy.path) (4 bytes)", console: true)])
    }

    @Test func checkingACopyReportsDifferentContents() throws {
        let source = try tree.file("src/clip.mov", "source data")
        let copy = try tree.file("dest/.clip.mov.partial", "corrupted!!")
        let sourceHash = try CopyVerifier.hash(of: source).hex, copyHash = try CopyVerifier.hash(of: copy).hex

        #expect(!FileCopier(verify: true, log: log).verifyCopy(source, against: copy))
        #expect(log.lines == [.init(
            message: "  VERIFY ERROR: Hash mismatch: \(source.path) (XXHash64 full hash, src hash: \(sourceHash)) -> \(copy.path) (dest hash: \(copyHash))",
            console: true)])
    }

    @Test func checkingACopyThatCannotBeReadReportsTheError() throws {
        let source = try tree.file("src/clip.mov", "source data")
        let copy = tree.url("dest/.clip.mov.partial")

        #expect(!FileCopier(verify: true, log: log).verifyCopy(source, against: copy))
        #expect(log.lines == [.init(
            message: "  VERIFY ERROR: Verification error for \(source.path): [Errno 2] No such file or directory: '\(copy.path)'",
            console: true)])
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func checkingACopyLogsWhatPythonLogs() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        let copies = [try tree.file("copies/same.mov", "source data"), try tree.file("copies/changed.mov", "corrupted!!"),
                      try tree.file("copies/short.mov", "sour"), tree.url("copies/gone.mov")]
        struct Answer: Decodable { var results: [Bool]; var lines: [CopyTestSupport.PythonLine] }
        let python = try await PythonCalls.shared.json(Answer.self, CopyTestSupport.pythonRecorder + """
            copier = copy_file_list.FileCopier(recorder, verify=True)
            results = [copier._verify_copy(sys.argv[1], copy) for copy in sys.argv[2:]]
            print(json.dumps({"results": results, "lines": recorder.lines}))
            """, arguments: [source.path] + copies.map(\.path))

        let copier = FileCopier(verify: true, log: log)
        let results = copies.map { copier.verifyCopy(source, against: $0) }

        #expect(results == python.results)
        #expect(results == [true, false, false, false])
        #expect(log.lines.map { CopyTestSupport.PythonLine(message: $0.message, console: $0.console) } == python.lines)
    }

    // MARK: A copy that did not arrive whole

    @Test func aCopyShorterThanItsSourceIsNotTakenForAWholeOne() throws {
        let source = try tree.file("src/clip.mov", bytes: 5_000)
        let copy = try tree.file("dest/.clip.mov.partial", bytes: 1_000)

        #expect(throws: CopyError.incomplete(arrived: 1_000, of: 5_000)) { try FileCopier.checkSize(of: copy, against: source) }
        #expect(CopyError.incomplete(arrived: 1_000, of: 5_000).localizedDescription == "The copy is incomplete: 1000 of 5000 bytes arrived")
        try FileCopier.checkSize(of: source, against: source)
    }

    @Test func aSourceProtectedFromDeletionIsCopied() async throws {
        // An access rule that came along with the copy would keep it from being given its name
        let source = try tree.file("src/clip.mov", "source data")
        let chmod = try Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: ["+a", "everyone deny delete", source.path])
        chmod.waitUntilExit()
        try #require(chmod.terminationStatus == 0)

        let outcome = await FileCopier(log: log).copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.map(\.message) == [])
        #expect(destFiles == ["clip.mov"])
    }

    // MARK: Cancelling

    @Test func cancellingWhileACopyIsCheckedStopsWithoutCallingItAFailure() async throws {
        try tree.file("src/clip.mov", bytes: 5 * 1024 * 1024)
        let file = planned("src/clip.mov", "dest/clip.mov")
        var copier = FileCopier(verify: true, log: log)
        copier.progressInterval = .zero
        let ready = copier

        let outcome = await Task {
            await ready.copy([file]) { event in
                // All the data is across, so what is left of this file is the check
                guard let progress = event.progress, progress.bytesDone == 5 * 1024 * 1024 else { return }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.value

        #expect(outcome.cancelled)
        #expect(outcome.copied.isEmpty && outcome.failures.isEmpty)
        #expect(destFiles.isEmpty)
        #expect(log.messages.isEmpty)
    }

    @Test func cancellingInTheMiddleOfALargeFileStopsPromptlyAndLeavesNothingBehind() async throws {
        let size: UInt64 = 768 * 1024 * 1024
        try CopyTestSupport.sparseFile(at: tree.url("src/huge.mov"), size: size)
        try tree.file("src/after.mov", "never reached")
        let files = [planned("src/huge.mov", "dest/huge.mov"), planned("src/after.mov", "dest/after.mov")]
        let events = Collected<CopyEvent>()
        let copying = Collected<Task<CopyOutcome, Never>>()
        let copyingIsKnown = DispatchSemaphore(value: 0)
        let cancelRequests = Collected<Bool>()
        var copier = FileCopier(log: log)
        copier.progressInterval = .zero

        let task = Task {
            await copier.copy(files) { event in
                events.add(event)
                guard let progress = event.progress, progress.bytesDone > 0, cancelRequests.values.isEmpty else { return }
                cancelRequests.add(true)
                // Data is flowing. Another thread cancels the task, as the app's Cancel button
                // does, and the copy is held here until it has, so the timing is the same on a
                // busy machine as on an idle one
                let cancelled = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    copyingIsKnown.wait()
                    copying.values.first?.cancel()
                    cancelled.signal()
                }
                cancelled.wait()
            }
        }
        copying.add(task)
        copyingIsKnown.signal()
        let outcome = await task.value

        #expect(cancelRequests.values == [true])
        #expect(outcome.cancelled)
        #expect(outcome.copied.isEmpty)
        #expect(outcome.bytesCopied == 0)
        #expect(outcome.failures.isEmpty)
        let reached = events.values.compactMap(\.progress).map(\.bytesDone).max() ?? 0
        #expect(reached > 0 && reached < 64 * 1024 * 1024, "The copy should stop within a block or two of being cancelled, but got to \(reached) bytes")
        #expect(destFiles.isEmpty, "Neither the partial file nor the final one should be left")
        #expect(events.values.compactMap(\.copiedFile).isEmpty)
        #expect(events.values.compactMap(\.failure).isEmpty)
        #expect(log.messages.isEmpty, "A cancelled file is not a failure")
    }

    @Test func cancellingBetweenFilesKeepsWhatWasCopiedAndStartsNothingNew() async throws {
        try tree.file("src/a.mov", "first")
        try tree.file("src/b.mov", "second")
        let files = [planned("src/a.mov", "dest/a.mov"), planned("src/b.mov", "dest/b.mov")]

        let task = Task {
            await FileCopier().copy(files) { event in
                // Cancels the copying task itself the moment the first file is done
                if event.copiedFile != nil { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let outcome = await task.value

        #expect(outcome.cancelled)
        #expect(outcome.copied == [files[0]])
        #expect(outcome.bytesCopied == 5)
        #expect(destFiles == ["a.mov"])
    }

    @Test func aTaskCancelledBeforeItStartsCopiesNothing() async throws {
        try tree.file("src/a.mov", "first")
        let files = [planned("src/a.mov", "dest/a.mov")]

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await FileCopier().copy(files)
        }
        let outcome = await task.value

        #expect(outcome.cancelled)
        #expect(outcome.copied.isEmpty)
        #expect(!tree.exists("dest"))
    }

    @Test func aCopyThatFinishedIsNotReportedAsCancelled() async throws {
        try tree.file("src/a.mov", "first")
        let files = [planned("src/a.mov", "dest/a.mov")]

        let task = Task {
            await FileCopier().copy(files) { event in
                if event.copiedFile != nil { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let outcome = await task.value

        // Everything asked for was copied before the cancellation could stop anything
        #expect(!outcome.cancelled)
        #expect(outcome.copied == files)
    }

    @Test func aDryRunStopsWhenCancelled() async throws {
        let files = try (1...3).map { index -> PlannedCopy in
            try tree.file("src/\(index).mov")
            return planned("src/\(index).mov", "dest/\(index).mov")
        }

        let task = Task {
            await FileCopier(dryRun: true).copy(files) { event in
                if event.copiedFile != nil { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let outcome = await task.value

        #expect(outcome.cancelled)
        #expect(outcome.copied == [files[0]])
    }

    // MARK: Dry run

    @Test func aDryRunCreatesNothingAndCountsEverything() async throws {
        try tree.file("src/a.mov", bytes: 1_000)
        try tree.file("src/b.mov", bytes: 2_500)
        try tree.file("src/shot.0001.dpx", bytes: 40)
        let files = [planned("src/a.mov", "dest/a.mov"), planned("src/b.mov", "dest/b.mov"),
                     planned("src/shot.0001.dpx", "dest/shot/shot.0001.dpx")]
        let before = CopyTestSupport.files(in: tree.root)
        let events = Collected<CopyEvent>()

        let outcome = await FileCopier(dryRun: true, verify: true, log: log).copy(files) { events.add($0) }

        #expect(outcome.copied == files)
        #expect(outcome.bytesCopied == 3_540)
        #expect(outcome.failures.isEmpty)
        #expect(!outcome.cancelled)
        #expect(!tree.exists("dest"), "A dry run must not make the destination folder")
        #expect(CopyTestSupport.files(in: tree.root) == before)
        #expect(events.values.compactMap(\.copiedFile) == files)
        #expect(events.values.compactMap(\.progress).last == CopyProgress(filesDone: 3, filesTotal: 3, bytesDone: 3_540, bytesTotal: 3_540))
        #expect(log.lines == files.map {
            .init(message: "  WOULD COPY: \($0.source.path) -> \($0.destination.path)", console: false)
        })
    }

    @Test func aDryRunCountsAFileItCannotMeasureAsCopiedWithNoBytes() async throws {
        try tree.file("src/a.mov", bytes: 1_000)
        let files = [planned("src/gone.mov", "dest/gone.mov"), planned("src/a.mov", "dest/a.mov")]

        let outcome = await FileCopier(dryRun: true, log: log).copy(files)

        #expect(outcome.copied == files)
        #expect(outcome.bytesCopied == 1_000)
        #expect(outcome.failures.isEmpty)
    }

    @Test func aDryRunLeavesAnExistingFileAndALeftoverPartialFileAlone() async throws {
        try tree.file("src/clip.mov", "source data")
        try tree.file("dest/clip.mov", "sour")
        try tree.file("dest/.clip.mov.partial", "left by an earlier run")

        _ = await FileCopier(dryRun: true).copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(try tree.contents("dest/clip.mov") == "sour")
        #expect(destFiles == [".clip.mov.partial", "clip.mov"])
    }

    // MARK: What a copy keeps

    @Test func theModificationTimeSurvivesTheCopy() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        // A time with a fraction of a second, long before the test ran
        var times = [timespec(tv_sec: 1_500_000_000, tv_nsec: 0), timespec(tv_sec: 1_400_000_000, tv_nsec: 123_456_789)]
        try #require(utimensat(AT_FDCWD, source.path, &times, 0) == 0)

        _ = await FileCopier().copy([planned("src/clip.mov", "dest/clip.mov")])

        let original = try CopyTestSupport.status(of: source), copy = try CopyTestSupport.status(of: tree.url("dest/clip.mov"))
        #expect(original.st_mtimespec.tv_sec == 1_400_000_000)
        #expect(copy.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec)
        #expect(copy.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec)
    }

    @Test(arguments: [0o640, 0o444, 0o755, 0o600])
    func thePermissionBitsSurviveTheCopy(mode: Int) async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try CopyTestSupport.setPermissions(mode, of: source)

        let outcome = await FileCopier(verify: true).copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.isEmpty)
        #expect(try CopyTestSupport.permissions(of: tree.url("dest/clip.mov")) == mode)
        #expect(try tree.contents("dest/clip.mov") == "source data")
    }

    @Test func anExtendedAttributeSurvivesTheCopy() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try CopyTestSupport.setExtendedAttribute("com.example.copyfilelist.note", to: Data("select take".utf8), of: source)

        _ = await FileCopier().copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(CopyTestSupport.extendedAttribute("com.example.copyfilelist.note", of: tree.url("dest/clip.mov")) == Data("select take".utf8))
    }

    @Test func aLockedFileIsCopiedAndStaysLocked() async throws {
        // Files protected on a camera card show up locked. Python's copy fails on them and leaves a locked partial file
        let source = try tree.file("src/clip.mov", "source data")
        try #require(chflags(source.path, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            chflags(source.path, 0)
            chflags(tree.url("dest/clip.mov").path, 0)
            chflags(tree.url("dest/.clip.mov.partial").path, 0)
        }

        let outcome = await FileCopier(verify: true, log: log).copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.isEmpty)
        #expect(try tree.contents("dest/clip.mov") == "source data")
        #expect(destFiles == ["clip.mov"])
        #expect(try CopyTestSupport.status(of: tree.url("dest/clip.mov")).st_flags & UInt32(UF_IMMUTABLE) != 0)
    }

    @Test func aLockedCopyThatFailsVerificationIsStillClearedAway() async throws {
        let source = try tree.file("src/clip.mov", "source data")
        try #require(chflags(source.path, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            chflags(source.path, 0)
            chflags(tree.url("dest/.clip.mov.partial").path, 0)
        }
        var copier = FileCopier(verify: true)
        copier.verifyOverride = { _, _ in false }

        let outcome = await copier.copy([planned("src/clip.mov", "dest/clip.mov")])

        #expect(outcome.failures.count == 1)
        #expect(destFiles.isEmpty)
    }

    // MARK: Against the Python tool

    struct PythonCopy: Decodable {
        var count: Int
        var bytes: Int64
        var lines: [CopyTestSupport.PythonLine]
        var failures: [[String]]
    }

    /// Has Python's `FileCopier` and the Swift one copy the same files into two folders, and expects
    /// the same result and the same log, line for line.
    @Test(.enabled(if: PythonReference.isAvailable), arguments: [[false, false], [false, true], [true, false]])
    func copiesAndLogsAsPythonsFileCopierDoes(options: [Bool]) async throws {
        let dryRun = options[0], verify = options[1]
        try tree.file("src/good.mov", "source data")
        try tree.file("src/sub/frame.0001.dpx", bytes: 5_000)
        try tree.file("src/replaced.mov", "source data")
        try tree.file("src/it's quoted.mov", "source data")
        let unreadable = try tree.file("src/unreadable.mov", "secret")
        try CopyTestSupport.setPermissions(0o000, of: unreadable)
        defer { try? CopyTestSupport.setPermissions(0o644, of: unreadable) }
        var names = ["good.mov", "gone.mov", "unreadable.mov", "sub/frame.0001.dpx", "replaced.mov", "it's gone.mov", "it's quoted.mov"]
        names += (1...11).map { "missing\($0).mov" }
        for folder in ["destPython", "destSwift"] { try tree.file("\(folder)/replaced.mov", "sour") }
        func files(into folder: String) -> [PlannedCopy] {
            names.map { planned("src/\($0)", "\(folder)/\($0)") }
        }
        struct Job: Encodable { var pairs: [[String]]; var dryRun: Bool; var verify: Bool }
        let job = Job(pairs: files(into: "destPython").map { [$0.source.path, $0.destination.path] }, dryRun: dryRun, verify: verify)

        let python = try await PythonCalls.shared.json(PythonCopy.self, CopyTestSupport.pythonRecorder + """
            import contextlib, io
            job = json.loads(sys.stdin.read())
            copier = copy_file_list.FileCopier(recorder, dry_run=job["dryRun"], verify=job["verify"])
            # The copier prints its transfer speed, which is not part of the answer
            with contextlib.redirect_stdout(io.StringIO()):
                count, size = copier.copy_files([tuple(pair) for pair in job["pairs"]])
            print(json.dumps({"count": count, "bytes": size, "lines": recorder.lines,
                              "failures": [list(failure) for failure in copier.copy_failures]}))
            """, input: String(decoding: try JSONEncoder().encode(job), as: UTF8.self))
        let outcome = await FileCopier(dryRun: dryRun, verify: verify, log: log).copy(files(into: "destSwift"))

        func inSwiftFolder(_ text: String) -> String {
            text.replacingOccurrences(of: tree.url("destPython").path, with: tree.url("destSwift").path)
        }
        #expect(outcome.copied.count == python.count)
        #expect(outcome.bytesCopied == python.bytes)
        #expect(outcome.failures.map { [$0.file.source.path, $0.file.destination.path, $0.message] }
                    == python.failures.map { $0.map(inSwiftFolder) })
        #expect(log.lines.map { CopyTestSupport.PythonLine(message: $0.message, console: $0.console) }
                    == python.lines.map { CopyTestSupport.PythonLine(message: inSwiftFolder($0.message), console: $0.console) })
        #expect(CopyTestSupport.files(in: tree.url("destSwift")) == CopyTestSupport.files(in: tree.url("destPython")))
        if !dryRun {
            #expect(python.count == 4 && python.failures.count == 14)
            #expect(try tree.contents("destSwift/replaced.mov") == "source data")
        }
    }
}
