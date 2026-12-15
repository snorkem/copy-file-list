import Foundation

/// One file to copy and where it goes.
public struct PlannedCopy: Sendable, Hashable {
    public var source: URL

    /// The finished file. While it is being copied the data goes to a hidden partial file beside it.
    public var destination: URL

    public init(source: URL, destination: URL) {
        self.source = source
        self.destination = destination
    }
}

/// What copying a set of files to one destination involves, worked out before anything is written.
public struct CopyPlan: Sendable {
    /// Every file bound for this destination, once same-named files are dropped. This is what the
    /// Python tool reports as the files to process.
    public var all: [PlannedCopy]

    /// The files to copy now, replacements included, in the order they were given.
    public var toCopy: [PlannedCopy]

    /// The files in `toCopy` whose destination holds a file that does not match the source.
    public var replaced: [PlannedCopy]

    /// Files left alone because the destination already holds a matching file.
    public var existing: [PlannedCopy]

    /// Files left out because an earlier file has the same name at the destination.
    public var duplicates: [PlannedCopy]

    /// The total size of the files in `toCopy`. A file that cannot be measured counts as nothing.
    public var bytesToCopy: Int64

    /// The planning was stopped by task cancellation, so the plan does not cover every file.
    public var wasStopped = false

    public init(all: [PlannedCopy] = [], toCopy: [PlannedCopy] = [], replaced: [PlannedCopy] = [],
                existing: [PlannedCopy] = [], duplicates: [PlannedCopy] = [], bytesToCopy: Int64 = 0) {
        self.all = all
        self.toCopy = toCopy
        self.replaced = replaced
        self.existing = existing
        self.duplicates = duplicates
        self.bytesToCopy = bytesToCopy
    }
}

/// Decides which of the files found need copying to a destination.
public enum CopyPlanner {
    /// Works out the copies for one destination. Nothing is written to disk.
    ///
    /// Files go straight into the destination under their own names, whatever folder they came
    /// from. A file given twice is planned once. When two files would get the same name, compared
    /// without case because many drives ignore it, the first is kept and the others are duplicates.
    /// A file already at the destination is left alone when its size matches the source, and with
    /// `verify` when its contents do too. Otherwise it is replaced.
    ///
    /// - Parameters:
    ///   - files: The files found, in the order they should be copied.
    ///   - destination: The folder to copy into. It does not have to exist yet.
    ///   - subfolders: Maps a source file to the folder inside the destination it goes in, as the
    ///     frames of an image sequence do.
    ///   - verify: Compare the contents of files already at the destination, not only their sizes.
    ///   - dryRun: Announce a replacement as one that would happen, on the console, as the Python
    ///     tool does in a dry run. The plan itself is the same.
    ///   - log: Gets a line for each duplicate and each replacement, and the name of each file left alone.
    ///   - onComparing: Called before the contents of a file already there are compared, which can
    ///     take a while: with the file, the number of files dealt with so far and how many there are.
    /// - Returns: The plan. When the task is cancelled the planning stops there, and the plan's
    ///   `wasStopped` is set.
    public static func plan(files: [URL], destination: URL, subfolders: [URL: String] = [:], verify: Bool,
                            dryRun: Bool = false, log: any RunLogging = NoLog(),
                            onComparing: (_ file: URL, _ done: Int, _ total: Int) -> Void = { _, _, _ in }) -> CopyPlan {
        // Looked up by path, so a file is found however the URL that names it was built
        let subfolderByPath = Dictionary(subfolders.map { ($0.key.path, $0.value) }, uniquingKeysWith: { first, _ in first })
        var plan = CopyPlan()
        var sourcesSeen = Set<String>()
        var destinationsTaken = Set<String>()

        for (position, source) in files.enumerated() {
            if Task.isCancelled {
                plan.wasStopped = true
                break
            }
            guard sourcesSeen.insert(source.path).inserted else { continue }

            // Joined as text, as Python joins it, so the copy gets the source's name byte for byte
            var folder = destination.path
            if let subfolder = subfolderByPath[source.path], !subfolder.isEmpty {
                folder = CopyPath.join(folder, subfolder)
            }
            let destinationPath = CopyPath.join(folder, source.lastPathComponent)
            let file = PlannedCopy(source: source, destination: CopyPath.url(destinationPath))

            guard destinationsTaken.insert(destinationPath.lowercased()).inserted else {
                plan.duplicates.append(file)
                log.log("  SKIPPED duplicate: \(source.path) has the same destination as another file: \(destinationPath)",
                        console: false)
                continue
            }
            let isThere = CopyPath.exists(destinationPath)
            var matches = false
            if isThere {
                do {
                    matches = try existingFileMatches(file, verify: verify, log: log) { onComparing(source, position, files.count) }
                } catch {
                    // Stopped while comparing, so whether the file matches is not known
                    plan.wasStopped = true
                    break
                }
            }
            plan.all.append(file)

            if !isThere {
                plan.toCopy.append(file)
                log.debug("Will copy: \(source.path) -> \(destinationPath)")
            } else if matches {
                plan.existing.append(file)
                log.logExisting(source.lastPathComponent)
                log.debug("File already exists: \(destinationPath)")
            } else {
                // An earlier copy that was cut short, or a different file: copy over it
                plan.replaced.append(file)
                plan.toCopy.append(file)
                // A dry run keeps no log file, so the Python tool shows planned replacements on the console
                let action = dryRun ? "WOULD REPLACE" : "REPLACING"
                log.log("  \(action): \(destinationPath) (does not match \(source.path))", console: dryRun)
            }
        }

        for file in plan.toCopy {
            do {
                plan.bytesToCopy += try CopyVerifier.fileSize(file.source)
            } catch {
                log.debug("Could not get size for \(file.source.path): \(error.localizedDescription)")
            }
        }
        return plan
    }

    /// Whether the file already at the destination is a complete copy of its source.
    ///
    /// - Throws: `CancellationError` when the task is cancelled while the two are being compared.
    private static func existingFileMatches(_ file: PlannedCopy, verify: Bool, log: any RunLogging,
                                            willCompare: () -> Void) throws(CancellationError) -> Bool {
        // Size is the quick check. A file that cannot be measured counts as not matching
        guard let sourceSize = try? CopyVerifier.fileSize(file.source),
              let destinationSize = try? CopyVerifier.fileSize(file.destination),
              sourceSize == destinationSize else { return false }
        guard verify else { return true }
        willCompare()
        do {
            return try CopyVerifier.filesMatch(file.source, file.destination)
        } catch let stopped as CancellationError {
            throw stopped
        } catch {
            log.debug("Could not compare \(file.source.path) with \(file.destination.path): \(error.localizedDescription)")
            return false
        }
    }
}
