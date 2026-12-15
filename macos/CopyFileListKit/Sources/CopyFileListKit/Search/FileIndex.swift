import Foundation

/// Every file under the source folders, listed once.
///
/// The Python tool walks the source folders again for every name it looks for. The app walks them
/// once, here, and answers every search from the list.
public struct FileIndex: Sendable {
    /// One file found under a source folder.
    public struct Entry: Sendable {
        /// Where the file is, under the source folder as it was given.
        ///
        /// The path is the source's path followed by the folder and file names exactly as the disk
        /// stores them, which is what Python's `os.walk` reports. Other ways of making a URL for
        /// the same file can spell an accented name differently, so compare such URLs by `path`,
        /// not with `==`.
        public let url: URL

        /// The file's name, as the disk stores it.
        public let name: String

        /// Which of ``FileIndex/sources`` the file was found under.
        public let sourceIndex: Int
    }

    /// The source folders, in the order they were given and searched.
    public let sources: [URL]

    /// Every file found, in walk order: the sources in turn, and inside a source each folder's files
    /// in name order followed by its subfolders in name order, each subfolder in full before the next.
    ///
    /// Name order is by character code, so capitals and digits come before small letters, except
    /// that the `._` files some drives keep beside the real ones come last. The Python
    /// tool takes files in whatever order the disk lists them, so "the first match" there can change
    /// from one disk to another. Here it cannot.
    ///
    /// A file under two of the sources is listed once for each, as the Python tool finds it twice.
    public let entries: [Entry]

    /// How many different folders were walked, the sources themselves included.
    public let directoriesSearched: Int

    /// How many folders could not be searched, in full or in part. Each was reported in the log.
    public let foldersNotSearched: Int

    /// For each source, whether it was a folder that could be searched.
    let sourceWasSearched: [Bool]

    /// Walks the source folders.
    ///
    /// Hidden files and folders are included. A link to a folder is not followed, and a link to a
    /// file is listed as a file, as Python's `os.walk` treats them. A folder that cannot be read is
    /// passed over, and so is a source that is not there or has gone by the time it is walked. Each
    /// is reported, so that names in it are not simply taken for missing.
    ///
    /// The walk stops early if the task it runs in is cancelled, leaving the index incomplete, so a
    /// caller that can be cancelled should check for that before using it.
    ///
    /// - Parameters:
    ///   - sources: The folders to search, in the order they are tried.
    ///   - excluding: Folders to leave out along with everything under them: the destinations, so
    ///     that files copied earlier are not found again as sources. One that does not exist yet is
    ///     ignored. A source that lies inside one of them is searched, since it was asked for.
    ///   - log: Where folders that could not be searched are reported.
    public init(sources: [URL], excluding: [URL] = [], log: any RunLogging = NoLog()) {
        let excluded = Set(excluding.compactMap { FolderIdentity(path: $0.absoluteURL.path) })
        var entries: [Entry] = []
        var walked: Set<FolderIdentity> = []
        var searched: [Bool] = []
        var notSearched = 0
        func report(_ problem: String) {
            notSearched += 1
            log.log("Warning: \(problem)")
        }

        for (sourceIndex, source) in sources.enumerated() {
            let path = source.absoluteURL.path
            // Stopping is not a fault of the sources not reached, so nothing is said of them
            guard !Task.isCancelled else {
                searched.append(false)
                continue
            }
            guard let identity = FolderIdentity(path: path) else {
                report("Source directory does not exist: \(path)")
                searched.append(false)
                continue
            }
            guard !excluded.contains(identity) else {
                report("Source directory is also a destination and is not searched: \(path)")
                searched.append(false)
                continue
            }
            let walk = Self.walk(path, sourceIndex: sourceIndex, excluded: excluded, walked: &walked, entries: &entries)
            searched.append(walk.openedTop)
            if !walk.openedTop {
                // A walk stopped before it began is not a folder that could not be read
                if !Task.isCancelled { report("Source directory is not readable: \(path)") }
            } else if !walk.unreadable.isEmpty, FolderIdentity(path: path) != identity {
                // The drive was pulled out. One line says it better than one for every folder on it
                report("Source directory went away while it was being searched: \(path)")
            } else {
                for folder in walk.unreadable {
                    let line = "Folder could not be read and was not searched: \(folder)"
                    if Self.isKeptBySystem(folder) { log.debug(line) } else { report(line) }
                }
            }
        }

        self.sources = sources
        self.entries = entries
        self.directoriesSearched = walked.count
        self.sourceWasSearched = searched
        self.foldersNotSearched = notSearched
    }

    // MARK: Walking

    /// What tells one folder from every other, however the path to it is written.
    private struct FolderIdentity: Hashable {
        var device: dev_t
        var inode: ino_t

        init(device: dev_t, inode: ino_t) {
            self.device = device
            self.inode = inode
        }

        /// The folder at a path, following links. `nil` when there is no folder there.
        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            self.init(device: info.st_dev, inode: info.st_ino)
        }
    }

    /// What one folder holds, in name order.
    private struct Listing {
        var identity: FolderIdentity
        var files: [String] = []
        var folders: [String] = []
    }

    /// Walks one source from the top down, adding its files to `entries`.
    ///
    /// - Returns: Whether the source folder itself could be opened, and the folders under it that could not be read.
    private static func walk(_ top: String, sourceIndex: Int, excluded: Set<FolderIdentity>, walked: inout Set<FolderIdentity>,
                             entries: inout [Entry]) -> (openedTop: Bool, unreadable: [String]) {
        // A stack rather than recursion, so that a very deep tree cannot run out of stack space.
        // The folder to walk next is the last one.
        var pending = [top]
        var isTop = true
        var openedTop = false
        var unreadable: [String] = []
        while let folder = pending.popLast(), !Task.isCancelled {
            defer { isTop = false }
            let listing: Listing
            switch list(folder, excluded: excluded) {
            case .read(let read): listing = read
            case .leftOut: continue
            case .unreadable:
                if !isTop { unreadable.append(folder) }
                continue
            }
            if isTop { openedTop = true }
            walked.insert(listing.identity)

            for name in listing.files {
                // Made from the path's own bytes. URL(fileURLWithPath:) would rewrite an accented
                // character as a letter and a combining accent, which is a different name on a
                // volume that tells the two apart.
                let url = URL(fileURLWithFileSystemRepresentation: join(folder, name), isDirectory: false, relativeTo: nil)
                entries.append(Entry(url: url, name: name, sourceIndex: sourceIndex))
            }
            // Reversed, so the first subfolder in name order is the next one walked
            for name in listing.folders.reversed() {
                pending.append(join(folder, name))
            }
        }
        return (openedTop, unreadable)
    }

    /// What came of listing a folder.
    private enum ListResult {
        case read(Listing)
        /// The folder is one of those not to be searched.
        case leftOut
        case unreadable
    }

    /// Lists a folder as Python's `os.walk` does.
    private static func list(_ folder: String, excluded: Set<FolderIdentity>) -> ListResult {
        guard let stream = opendir(folder) else { return .unreadable }
        defer { closedir(stream) }
        var info = stat()
        guard fstat(dirfd(stream), &info) == 0 else { return .unreadable }
        var listing = Listing(identity: FolderIdentity(device: info.st_dev, inode: info.st_ino))
        // A destination and everything in it is left out. Compared as folders and not as paths, so
        // a destination written through a link or in different case is still recognised.
        if excluded.contains(listing.identity) { return .leftOut }

        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                // Like os.walk, give up on a folder whose listing fails part of the way through
                if errno != 0 { return .unreadable }
                break
            }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                String(decoding: bytes.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name == "." || name == ".." { continue }

            var type = Int32(entry.pointee.d_type)
            if type == DT_UNKNOWN {
                // Some volumes do not say what an entry is, so it has to be asked for
                var item = stat()
                if lstat(join(folder, name), &item) == 0 {
                    switch item.st_mode & S_IFMT {
                    case S_IFDIR: type = DT_DIR
                    case S_IFLNK: type = DT_LNK
                    default: type = DT_REG
                    }
                }
            }
            switch type {
            case DT_DIR:
                listing.folders.append(name)
            case DT_LNK:
                // A link to a folder is neither followed nor a file. Any other link, a broken one
                // included, is listed as a file.
                if FolderIdentity(path: join(folder, name)) == nil { listing.files.append(name) }
            default:
                listing.files.append(name)
            }
        }
        // A drive that cannot hold extended attributes keeps those of `clip.mov` in `._clip.mov`.
        // Put last, such a file is never the first match in place of the clip it belongs to
        listing.files.sort { first, second in
            let areMetadata = (first.hasPrefix("._"), second.hasPrefix("._"))
            return areMetadata.0 == areMetadata.1 ? first < second : areMetadata.1
        }
        listing.folders.sort()
        return .read(listing)
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    /// Whether a folder is one that macOS, Windows or a server keeps for itself. Nearly every drive
    /// has some that only the system may open, and no footage is in them.
    private static func isKeptBySystem(_ folder: String) -> Bool {
        let name = (folder as NSString).lastPathComponent
        return name.hasPrefix(".") || ["System Volume Information", "$RECYCLE.BIN", "lost+found", "Network Trash Folder"].contains(name)
    }
}
