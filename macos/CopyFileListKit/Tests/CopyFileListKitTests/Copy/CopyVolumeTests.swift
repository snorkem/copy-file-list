@testable import CopyFileListKit
import Foundation
import os
import Testing

/// A small disk image, mounted inside the test's folder, to stand in for a drive of its own.
final class TestVolume: Sendable {
    private static let hdiutil = "/usr/bin/hdiutil"

    /// Whether this machine can make and mount disk images. Tests that need a volume are skipped when it cannot.
    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: hdiutil) }

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    let mountPoint: URL
    private let attached = OSAllocatedUnfairLock(initialState: true)

    private init(mountPoint: URL) {
        self.mountPoint = mountPoint
    }

    /// Makes a disk image and mounts it.
    ///
    /// This takes a second or more, and is awaited without holding a thread, so that many tests
    /// doing it at once do not use up the few threads all the tests share.
    ///
    /// - Parameter format: The file system, as `hdiutil` names it. "ExFAT" gives a volume that
    ///   cannot hold extended attributes itself, as most camera cards and shuttle drives cannot.
    static func mounted(megabytes: Int, format: String = "HFS+", in tree: TempTree) async throws -> TestVolume {
        let image = tree.url("volume-\(megabytes).dmg")
        let mountPoint = try tree.folder("volume-\(megabytes)")
        try await run(["create", "-size", "\(megabytes)m", "-fs", format, "-volname", "COPYTEST", "-quiet", image.path])
        try await run(["attach", image.path, "-mountpoint", mountPoint.path, "-nobrowse", "-quiet"])
        return TestVolume(mountPoint: mountPoint)
    }

    /// Takes the volume away at once, as pulling out a drive does. Waits until it is gone.
    func detach() {
        let wasAttached = attached.withLock { isAttached in
            defer { isAttached = false }
            return isAttached
        }
        guard wasAttached else { return }
        let process = Self.process(["detach", mountPoint.path, "-force", "-quiet"])
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }

    deinit {
        detach()
    }

    private static func process(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: hdiutil)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    private static func run(_ arguments: [String]) async throws {
        let process = process(arguments)
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        guard status == 0 else {
            throw Failure(description: "hdiutil \(arguments.first ?? "") ended with status \(status)")
        }
    }
}

/// Copying to a volume other than the startup disk: one that fills up, and one that goes away.
@Suite(.enabled(if: TestVolume.isAvailable), .timeLimit(.minutes(2)))
struct CopyVolumeTests {
    let tree = try! TempTree()
    let log = RecordingLog()

    @Test func aDiskThatFillsUpFailsTheFileClearsThePartialFileAndTheNextFileIsStillCopied() async throws {
        let volume = try await TestVolume.mounted(megabytes: 8, in: tree)
        defer { volume.detach() }
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: 32 * 1024 * 1024)
        try tree.file("src/small.mov", "source data")
        let big = PlannedCopy(source: tree.url("src/big.mov"), destination: volume.mountPoint.appendingPathComponent("big.mov"))
        let small = PlannedCopy(source: tree.url("src/small.mov"), destination: volume.mountPoint.appendingPathComponent("small.mov"))
        let partial = FileCopier.partialURL(for: big.destination)
        let events = Collected<CopyEvent>()

        let outcome = await FileCopier(log: log).copy([big, small]) { events.add($0) }

        let message = "[Errno 28] No space left on device: '\(big.source.path)' -> '\(partial.path)'"
        #expect(outcome.failures == [CopyFailure(file: big, message: message)])
        #expect(outcome.copied == [small])
        #expect(!outcome.cancelled)
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(!FileManager.default.fileExists(atPath: big.destination.path))
        #expect(try String(contentsOf: small.destination, encoding: .utf8) == "source data")
        #expect(log.fileOnlyMessages == [
            "  ERROR: Failed to copy: \(big.source.path) -> \(big.destination.path)",
            "  Error details: \(message)",
            "  Copied to: \(small.destination.path)",
        ])
        #expect(events.values.compactMap(\.failure) == outcome.failures)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func aDiskThatFillsUpIsReportedInPythonsWords() async throws {
        let volume = try await TestVolume.mounted(megabytes: 8, in: tree)
        defer { volume.detach() }
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: 32 * 1024 * 1024)
        let big = PlannedCopy(source: tree.url("src/big.mov"), destination: volume.mountPoint.appendingPathComponent("big.mov"))
        struct Answer: Decodable { var failures: [[String]]; var lines: [CopyTestSupport.PythonLine]; var left: [String] }
        let python = try await PythonCalls.shared.json(Answer.self, CopyTestSupport.pythonRecorder + """
            import contextlib, io, os
            copier = copy_file_list.FileCopier(recorder)
            with contextlib.redirect_stdout(io.StringIO()):
                copier.copy_files([(sys.argv[1], sys.argv[2])])
            left = [name for name in os.listdir(os.path.dirname(sys.argv[2])) if 'big.mov' in name]
            print(json.dumps({"failures": [list(failure) for failure in copier.copy_failures], "lines": recorder.lines, "left": left}))
            """, arguments: [big.source.path, big.destination.path])

        let outcome = await FileCopier(log: log).copy([big])

        #expect(python.left.isEmpty)
        #expect(outcome.failures.map { [$0.file.source.path, $0.file.destination.path, $0.message] } == python.failures)
        #expect(log.lines.map { CopyTestSupport.PythonLine(message: $0.message, console: $0.console) } == python.lines)
    }

    @Test func aVolumeThatGoesAwayDuringACopyFailsTheFileInsteadOfHanging() async throws {
        let volume = try await TestVolume.mounted(megabytes: 96, in: tree)
        defer { volume.detach() }
        try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: 64 * 1024 * 1024)
        let big = PlannedCopy(source: tree.url("src/big.mov"), destination: volume.mountPoint.appendingPathComponent("pulls/big.mov"))
        let pulled = Collected<Bool>()
        var copier = FileCopier(log: log)
        copier.progressInterval = .zero

        let outcome = await copier.copy([big]) { event in
            // The drive is pulled out once, the first time the copy reports data written to it
            guard let progress = event.progress, progress.bytesDone > 0, pulled.values.isEmpty else { return }
            pulled.add(true)
            volume.detach()
        }

        #expect(pulled.values == [true])
        #expect(outcome.copied.isEmpty)
        #expect(!outcome.cancelled)
        #expect(outcome.failures.map(\.file) == [big])
        #expect(outcome.failures.first?.message.hasPrefix("[Errno ") == true)
        // What was the volume is now an empty folder: nothing was put where the file was going
        #expect(CopyTestSupport.files(in: volume.mountPoint).isEmpty)
        #expect(log.fileOnlyMessages.first == "  ERROR: Failed to copy: \(big.source.path) -> \(big.destination.path)")
    }

    @Test func freeSpaceIsThatOfTheVolumeTheFolderIsOnExactlyAsDfReportsIt() async throws {
        let volume = try await TestVolume.mounted(megabytes: 16, in: tree)
        defer { volume.detach() }

        let onVolume = try DiskSpace.availableBytes(at: volume.mountPoint)
        let notMadeYet = try DiskSpace.availableBytes(at: volume.mountPoint.appendingPathComponent("pulls/day 1"))

        // Nothing else writes to this volume, so the figures can be compared exactly
        #expect(onVolume == (try DiskSpaceTests.dfAvailableBytes(volume.mountPoint)))
        #expect(notMadeYet == onVolume)
        #expect(onVolume > 8 * 1024 * 1024 && onVolume < 16 * 1024 * 1024)
        #expect(onVolume != (try DiskSpace.availableBytes(at: tree.root)))
        #expect(!FileManager.default.fileExists(atPath: volume.mountPoint.appendingPathComponent("pulls").path))
    }

    // MARK: A volume that keeps extended attributes in files of their own

    /// A source file with an extended attribute, and an exFAT volume to copy it to. There the
    /// attribute lives in a second file, named like the first with `._` in front.
    func attributeOnExFAT() async throws -> (volume: TestVolume, source: URL) {
        let volume = try await TestVolume.mounted(megabytes: 32, format: "ExFAT", in: tree)
        let source = try tree.file("src/clip.mov", "source data")
        try CopyTestSupport.setExtendedAttribute("com.example.copyfilelist.note", to: Data("select take".utf8), of: source)
        return (volume, source)
    }

    @Test func onExFATTheAttributeFileTakesTheFinalNameWithTheCopyAndNoPartialOneIsLeft() async throws {
        let (volume, source) = try await attributeOnExFAT()
        defer { volume.detach() }
        let file = PlannedCopy(source: source, destination: volume.mountPoint.appendingPathComponent("clip.mov"))

        let outcome = await FileCopier(verify: true, log: log).copy([file])

        #expect(outcome.copied == [file])
        #expect(CopyTestSupport.rawNames(in: volume.mountPoint) == ["._clip.mov", "clip.mov"])
        #expect(CopyTestSupport.extendedAttribute("com.example.copyfilelist.note", of: file.destination) == Data("select take".utf8))
        #expect(try String(contentsOf: file.destination, encoding: .utf8) == "source data")
    }

    @Test func onExFATACopyThatFailsVerificationLeavesNoAttributeFileEither() async throws {
        let (volume, source) = try await attributeOnExFAT()
        defer { volume.detach() }
        var copier = FileCopier(verify: true, log: log)
        copier.verifyOverride = { _, _ in false }

        let outcome = await copier.copy([PlannedCopy(source: source, destination: volume.mountPoint.appendingPathComponent("clip.mov"))])

        #expect(outcome.failures.map(\.message) == ["File verification failed"])
        #expect(CopyTestSupport.rawNames(in: volume.mountPoint) == [])
    }

    @Test func onExFATACancelledCopyLeavesNoAttributeFileEither() async throws {
        let (volume, _) = try await attributeOnExFAT()
        defer { volume.detach() }
        let big = try CopyTestSupport.sparseFile(at: tree.url("src/big.mov"), size: 24 * 1024 * 1024)
        try CopyTestSupport.setExtendedAttribute("com.example.copyfilelist.note", to: Data("select take".utf8), of: big)
        var copier = FileCopier(log: log)
        copier.progressInterval = .zero

        let task = Task {
            await copier.copy([PlannedCopy(source: big, destination: volume.mountPoint.appendingPathComponent("big.mov"))]) { event in
                if let progress = event.progress, progress.bytesDone > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let outcome = await task.value

        #expect(outcome.cancelled)
        #expect(CopyTestSupport.rawNames(in: volume.mountPoint) == [])
    }

    @Test func onExFATAnExistingFileAndItsAttributesAreReplacedTogether() async throws {
        let (volume, source) = try await attributeOnExFAT()
        defer { volume.detach() }
        let file = PlannedCopy(source: source, destination: volume.mountPoint.appendingPathComponent("clip.mov"))
        try Data("old".utf8).write(to: file.destination)
        try CopyTestSupport.setExtendedAttribute("com.example.copyfilelist.note", to: Data("an old note".utf8), of: file.destination)
        try CopyTestSupport.setExtendedAttribute("com.example.copyfilelist.stale", to: Data("gone with the old file".utf8), of: file.destination)

        let outcome = await FileCopier(log: log).copy([file])

        #expect(outcome.copied == [file])
        #expect(CopyTestSupport.rawNames(in: volume.mountPoint) == ["._clip.mov", "clip.mov"])
        #expect(CopyTestSupport.extendedAttribute("com.example.copyfilelist.note", of: file.destination) == Data("select take".utf8))
        #expect(CopyTestSupport.extendedAttribute("com.example.copyfilelist.stale", of: file.destination) == nil)
    }

    @Test func aCopyOntoAnotherVolumeKeepsItsTimePermissionsAndAttributes() async throws {
        let volume = try await TestVolume.mounted(megabytes: 8, in: tree)
        defer { volume.detach() }
        let source = try tree.file("src/clip.mov", "source data")
        try CopyTestSupport.setPermissions(0o640, of: source)
        try CopyTestSupport.setExtendedAttribute("com.example.copyfilelist.note", to: Data("select take".utf8), of: source)
        var times = [timespec(tv_sec: 1_500_000_000, tv_nsec: 0), timespec(tv_sec: 1_400_000_000, tv_nsec: 0)]
        try #require(utimensat(AT_FDCWD, source.path, &times, 0) == 0)
        let file = PlannedCopy(source: source, destination: volume.mountPoint.appendingPathComponent("clip.mov"))

        let outcome = await FileCopier(verify: true).copy([file])

        #expect(outcome.copied == [file])
        #expect(try CopyTestSupport.status(of: file.destination).st_mtimespec.tv_sec == 1_400_000_000)
        #expect(try CopyTestSupport.permissions(of: file.destination) == 0o640)
        #expect(CopyTestSupport.extendedAttribute("com.example.copyfilelist.note", of: file.destination) == Data("select take".utf8))
    }
}
