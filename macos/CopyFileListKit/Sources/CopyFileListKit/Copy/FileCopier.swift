import Foundation

/// A file that could not be copied, and why.
public struct CopyFailure: Sendable, Equatable {
    public var file: PlannedCopy

    /// The reason, worded as the Python tool words it in its log.
    public var message: String

    public init(file: PlannedCopy, message: String) {
        self.file = file
        self.message = message
    }
}

/// Something that happened while files were being copied.
public enum CopyEvent: Sendable {
    /// How far the copying has got. Sent before and after every file, and about ten times a second inside one.
    case progress(CopyProgress)

    /// A file was copied. In a dry run: it would be.
    case copied(PlannedCopy)

    /// A file could not be copied. The copying goes on with the next one.
    case failed(CopyFailure)
}

/// What a call to `FileCopier.copy` did.
public struct CopyOutcome: Sendable {
    /// The files copied, in order. In a dry run: the files that would be.
    public var copied: [PlannedCopy]

    /// The total size of the files in `copied`.
    public var bytesCopied: Int64

    /// Every file that could not be copied.
    public var failures: [CopyFailure]

    /// The copying was stopped by task cancellation before it got through every file.
    public var cancelled: Bool

    /// The time spent copying, in seconds.
    public var seconds: Double

    public init(copied: [PlannedCopy] = [], bytesCopied: Int64 = 0, failures: [CopyFailure] = [],
                cancelled: Bool = false, seconds: Double = 0) {
        self.copied = copied
        self.bytesCopied = bytesCopied
        self.failures = failures
        self.cancelled = cancelled
        self.seconds = seconds
    }
}

/// Copies files one after another, each to a hidden partial file that takes the final name only
/// when it is complete.
///
/// A copy that is cut short, by a failure or by cancelling, therefore never leaves half a file
/// under the real name, and a file already at the destination stays as it was until its
/// replacement is whole.
public struct FileCopier: Sendable {
    private let dryRun: Bool
    private let verify: Bool
    private let log: any RunLogging

    /// Files larger than this are verified by a sampled hash. Tests lower it to reach that path with small files.
    var sampleThreshold = CopyVerifier.sampleThreshold

    /// The shortest time between two progress events inside one file. Tests shorten it to see every step.
    var progressInterval: Duration = .milliseconds(100)

    /// Stands in for the check of a copy against its source, so tests can make verification fail.
    var verifyOverride: (@Sendable (_ source: URL, _ copy: URL) -> Bool)?

    /// - Parameters:
    ///   - dryRun: Report what would be copied without writing anything.
    ///   - verify: Check each copy against its source, by size and hash, before it takes its final name.
    ///   - log: Gets the lines the Python tool writes to its log while copying.
    public init(dryRun: Bool = false, verify: Bool = false, log: any RunLogging = NoLog()) {
        self.dryRun = dryRun
        self.verify = verify
        self.log = log
    }

    /// Where a file's data is written while it is being copied: `.NAME.partial` beside the final file.
    public static func partialURL(for destination: URL) -> URL {
        let folder = CopyPath.parent(of: destination.path)
        return CopyPath.url(CopyPath.join(folder, ".\(destination.lastPathComponent).partial"))
    }

    /// Copies the files in order and reports what happened.
    ///
    /// A file that fails is logged and listed in the outcome, and the copying goes on with the
    /// next one. Stops at task cancellation, even in the middle of a file, leaving no partial file
    /// behind. In a dry run nothing is written and every file counts as copied.
    ///
    /// - Parameter onEvent: Called on the copying task, in order, for progress and for each file
    ///   as it is copied or fails. It should return quickly, since the copy waits for it.
    @concurrent
    public func copy(_ files: [PlannedCopy],
                     onEvent: @escaping @Sendable (CopyEvent) -> Void = { _ in }) async -> CopyOutcome {
        var outcome = CopyOutcome()
        guard !files.isEmpty else { return outcome }

        // Measured before anything is copied, so the progress has a total to work towards
        let sizes = files.map { (try? CopyVerifier.fileSize($0.source)) ?? 0 }
        let tracker = CopyProgressTracker(filesTotal: files.count, bytesTotal: sizes.reduce(0, +),
                                          interval: progressInterval, onEvent: onEvent)

        for (file, plannedSize) in zip(files, sizes) {
            if Task.isCancelled {
                outcome.cancelled = true
                break
            }
            tracker.begin(file.source, plannedSize: plannedSize)

            var transferred: Int64 = 0
            if dryRun {
                log.log("  WOULD COPY: \(file.source.path) -> \(file.destination.path)", console: false)
                outcome.copied.append(file)
                outcome.bytesCopied += plannedSize
                onEvent(.copied(file))
            } else {
                switch copyOne(file, tracker: tracker) {
                case .copied(let size):
                    transferred = size
                    outcome.copied.append(file)
                    outcome.bytesCopied += size
                    onEvent(.copied(file))
                case .failed(let message):
                    let failure = CopyFailure(file: file, message: message)
                    outcome.failures.append(failure)
                    onEvent(.failed(failure))
                case .cancelled:
                    outcome.cancelled = true
                }
                if outcome.cancelled { break }
            }
            tracker.finish(transferred: transferred)
        }

        logFailures(outcome.failures)
        outcome.seconds = tracker.elapsedSeconds
        return outcome
    }

    // MARK: One file

    private enum FileResult {
        case copied(Int64)
        case failed(String)
        case cancelled
    }

    private func copyOne(_ file: PlannedCopy, tracker: CopyProgressTracker) -> FileResult {
        let source = file.source.path
        let destination = file.destination.path
        let partial = Self.partialURL(for: file.destination)
        // Whatever happens, no partial file is left: not this attempt's, nor one from an earlier run
        defer { removePartialFile(partial.path) }

        do {
            try CopyPath.makeDirectories(CopyPath.parent(of: destination))
            let size = try CopyVerifier.fileSize(file.source)
            // Whatever an earlier run left at the partial file's name goes first, so the data is
            // never written through it (it could be a link) and a locked leftover is no obstacle
            removePartialFile(partial.path)
            try Self.copyContents(from: source, to: partial.path, tracker: tracker)

            if verify, !verifyCopy(file.source, against: partial) {
                if Task.isCancelled { return .cancelled }
                let message = CopyError.verificationFailed.localizedDescription
                log.log("  ERROR: \(message): \(source) -> \(destination)", console: false)
                return .failed(message)
            }
            if !verify { try Self.checkSize(of: partial, against: file.source) }

            try Self.moveIntoPlace(partial.path, destination)
            log.log("  Copied to: \(destination)", console: false)
            return .copied(size)
        } catch is CancellationError {
            return .cancelled
        } catch {
            log.log("  ERROR: Failed to copy: \(source) -> \(destination)", console: false)
            log.log("  Error details: \(error.localizedDescription)", console: false)
            return .failed(error.localizedDescription)
        }
    }

    /// What is copied: the data, the extended attributes, the dates, the permissions and the flags,
    /// as Python's `copy2` does. Access lists are left behind, also as there: one that forbids
    /// deleting the source would keep the copy from being given its name, or removed.
    private static let whatToCopy = copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR | COPYFILE_STAT)

    /// Copies a file's data and metadata to the partial file with the system's `copyfile`.
    ///
    /// - Throws: `CancellationError` when the task was cancelled part way, `CopyError.system` otherwise.
    private static func copyContents(from source: String, to partial: String, tracker: CopyProgressTracker) throws {
        guard let state = copyfile_state_alloc() else {
            throw CopyError.system(code: ENOMEM, path: source, secondPath: partial)
        }
        // copyfile takes the callback itself, not a pointer to it, through its untyped parameter
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyStatusCallback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(tracker).toOpaque())

        // Data and metadata. A source that is a symbolic link is followed, as Python's copy2 follows it
        let result = copyfile(source, partial, state, whatToCopy)
        var code = errno
        // This closes the copy, and a server may only say now that it could not take the data
        let closed = copyfile_state_free(state)
        if result == 0 {
            guard closed == 0 else { throw CopyError.lastSystemError(path: source, secondPath: partial) }
            return
        }

        if tracker.stoppedByCancellation { throw CancellationError() }
        if tracker.writeError != 0 { code = tracker.writeError }
        if code == 0 { code = EIO }

        // copyfile gives only a number. Python's errors also name the file, so find out which it
        // was by trying what Python does, in its order: open the source, then create the copy
        let sourceProbe = open(source, O_RDONLY)
        if sourceProbe < 0 { throw CopyError.lastSystemError(path: source) }
        close(sourceProbe)

        if !tracker.dataWasWritten, tracker.writeError == 0 {
            // Nothing reached the copy, so it may be that the copy could not be made at all
            let partialProbe = open(partial, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            if partialProbe >= 0 {
                close(partialProbe)
                unlink(partial)
            } else if errno != EEXIST {
                throw CopyError.lastSystemError(path: partial)
            }
        }
        // The copy was under way when it failed
        throw CopyError.system(code: code, path: source, secondPath: partial)
    }

    /// Checks that a finished copy is as long as its source. It is the least that can be asked of a
    /// copy, and costs nothing: a server can lose the end of a file without a word.
    static func checkSize(of copy: URL, against source: URL) throws {
        let (arrived, size) = (try CopyVerifier.fileSize(copy), try CopyVerifier.fileSize(source))
        guard arrived == size else { throw CopyError.incomplete(arrived: arrived, of: size) }
    }

    /// Checks a finished copy against its source by size and hash, logging the result as the Python tool does.
    func verifyCopy(_ source: URL, against copy: URL) -> Bool {
        if let verifyOverride { return verifyOverride(source, copy) }
        do {
            let sourceSize = try CopyVerifier.fileSize(source)
            let copySize = try CopyVerifier.fileSize(copy)
            guard sourceSize == copySize else {
                log.log("  VERIFY ERROR: File size mismatch: \(source.path) (\(sourceSize) bytes) -> \(copy.path) (\(copySize) bytes)")
                return false
            }

            let sourceHash = try CopyVerifier.hash(of: source, sampleAbove: sampleThreshold)
            let copyHash = try CopyVerifier.hash(of: copy, sampleAbove: sampleThreshold)
            let kind = sourceHash.sampled ? "XXHash64 sampled hash" : "XXHash64 full hash"
            guard sourceHash.hex == copyHash.hex else {
                log.log("  VERIFY ERROR: Hash mismatch: \(source.path) (\(kind), src hash: \(sourceHash.hex)) -> \(copy.path) (dest hash: \(copyHash.hex))")
                return false
            }

            log.log("  VERIFY SUCCESS: \(source.path)\n  \(sourceSize) bytes, \(kind)\n  Source: \(sourceHash.hex)\n  Destination: \(copyHash.hex)")
            return true
        } catch is CancellationError {
            // Stopped part of the way through, which says nothing about the copy
            return false
        } catch {
            log.log("  VERIFY ERROR: Verification error for \(source.path): \(error.localizedDescription)")
            log.debug(String(describing: error))
            return false
        }
    }

    /// Gives the finished partial file its final name, replacing any file already there in one step.
    private static func moveIntoPlace(_ partial: String, _ destination: String) throws {
        if rename(partial, destination) == 0 { return }
        let code = errno

        // A locked source gives a locked copy, and a locked file cannot be renamed. Unlock it,
        // move it, and lock it again. Python's copy fails here and leaves the locked partial file
        var status = stat()
        let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
        guard code == EPERM, lstat(partial, &status) == 0, status.st_flags & locks != 0,
              lchflags(partial, status.st_flags & ~locks) == 0 else {
            throw CopyError.system(code: code, path: partial, secondPath: destination)
        }
        guard rename(partial, destination) == 0 else {
            throw CopyError.lastSystemError(path: partial, secondPath: destination)
        }
        _ = lchflags(destination, status.st_flags)
    }

    private func removePartialFile(_ partial: String) {
        var status = stat()
        guard lstat(partial, &status) == 0 else { return }
        if unlink(partial) == 0 { return }
        var code = errno

        // A partial copy of a locked file is locked too, and has to be unlocked before it can go
        let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
        if status.st_flags & locks != 0, lchflags(partial, status.st_flags & ~locks) == 0 {
            if unlink(partial) == 0 { return }
            code = errno
        }
        log.debug("Could not remove temporary file \(partial): \(CopyError.system(code: code, path: partial).localizedDescription)")
    }

    private func logFailures(_ failures: [CopyFailure]) {
        guard !failures.isEmpty else { return }
        log.log("\nWARNING: \(failures.count) files could not be copied:", console: true)
        for failure in failures.prefix(10) {
            log.log("  \(failure.file.source.path) -> \(failure.file.destination.path): \(failure.message)", console: true)
        }
        if failures.count > 10 {
            log.log("  ... and \(failures.count - 10) more failures", console: true)
        }
    }
}

// MARK: - Progress

/// Called by `copyfile` after every block it writes, and when a write or an attribute fails.
private let copyStatusCallback: copyfile_callback_t = { what, stage, state, _, _, context in
    // Read before anything else can change it: at the error stage this is why the write failed
    let code = errno
    guard let context else { return COPYFILE_CONTINUE }
    let tracker = Unmanaged<CopyProgressTracker>.fromOpaque(context).takeUnretainedValue()
    return tracker.copyfileReported(what: what, stage: stage, state: state, errorCode: code)
}

/// Keeps count while files are copied and turns the counts into progress events.
///
/// Used only by the task doing the copying: `copyfile` calls back on the thread that called it.
private final class CopyProgressTracker {
    private let onEvent: @Sendable (CopyEvent) -> Void
    private let interval: Duration
    private let clock = ContinuousClock()
    private let started: ContinuousClock.Instant
    private let filesTotal: Int
    private let bytesTotal: Int64

    private var filesDone = 0
    /// The sizes, as measured at the start, of the files dealt with so far, failed ones included.
    private var bytesDone: Int64 = 0
    /// The bytes of the files copied so far, which is what the speed is worked out from.
    private var bytesTransferred: Int64 = 0
    private var currentFile: URL?
    private var currentPlannedSize: Int64 = 0
    private var lastEventInFile: ContinuousClock.Instant

    /// Set when the copy of the current file was stopped because the task was cancelled.
    private(set) var stoppedByCancellation = false
    /// Whether any of the current file's data has been written to its copy.
    private(set) var dataWasWritten = false
    /// The error that stopped a write to the current file, or 0.
    private(set) var writeError: Int32 = 0

    init(filesTotal: Int, bytesTotal: Int64, interval: Duration, onEvent: @escaping @Sendable (CopyEvent) -> Void) {
        self.filesTotal = filesTotal
        self.bytesTotal = bytesTotal
        self.interval = interval
        self.onEvent = onEvent
        started = clock.now
        lastEventInFile = started
    }

    var elapsedSeconds: Double {
        let elapsed = (clock.now - started).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    func begin(_ file: URL, plannedSize: Int64) {
        currentFile = file
        currentPlannedSize = plannedSize
        stoppedByCancellation = false
        dataWasWritten = false
        writeError = 0
        lastEventInFile = clock.now
        send(bytesIntoFile: 0)
    }

    /// Counts the current file as dealt with. A file that failed still moves the progress on, so
    /// the progress reaches its end, but adds nothing to the speed.
    func finish(transferred: Int64) {
        filesDone += 1
        bytesDone += currentPlannedSize
        bytesTransferred += transferred
        currentFile = nil
        currentPlannedSize = 0
        send(bytesIntoFile: 0)
    }

    /// Answers `copyfile`: carry on, or stop this file.
    func copyfileReported(what: Int32, stage: Int32, state: copyfile_state_t?, errorCode: Int32) -> Int32 {
        // Only the data is watched. An extended attribute the destination will not take is
        // skipped by carrying on, and the file is still copied
        guard what == COPYFILE_COPY_DATA else { return COPYFILE_CONTINUE }

        switch stage {
        case COPYFILE_PROGRESS:
            dataWasWritten = true
            if Task.isCancelled {
                stoppedByCancellation = true
                return COPYFILE_QUIT
            }
            let now = clock.now
            if now - lastEventInFile >= interval {
                lastEventInFile = now
                var copied: off_t = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                send(bytesIntoFile: Int64(copied))
            }
            return COPYFILE_CONTINUE
        case COPYFILE_ERR:
            // Carrying on here would have copyfile try the same write again, for ever on a full disk
            writeError = errorCode
            return COPYFILE_QUIT
        default:
            return COPYFILE_CONTINUE
        }
    }

    private func send(bytesIntoFile: Int64) {
        let seconds = elapsedSeconds
        let speed = seconds > 0 ? Double(bytesTransferred + bytesIntoFile) / seconds : 0
        onEvent(.progress(CopyProgress(
            filesDone: filesDone, filesTotal: filesTotal,
            // A file that grew since it was measured must not push the count past the total
            bytesDone: bytesDone + min(bytesIntoFile, currentPlannedSize), bytesTotal: bytesTotal,
            currentFile: currentFile, bytesPerSecond: speed)))
    }
}
