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
    /// Name order is by character code, so capitals and digits come before small letters. The Python
    /// tool takes files in whatever order the disk lists them, so "the first match" there can change
    /// from one disk to another. Here it cannot.
    ///
    /// A file under two of the sources is listed once for each, as the Python tool finds it twice.
    public let entries: [Entry]

    /// How many different folders were walked, the sources themselves included.
    public let directoriesSearched: Int

    /// For each source, whether it was a folder that could be searched.
    let sourceWasSearched: [Bool]

    /// Walks the source folders.
    ///
    /// Hidden files and folders are included. A link to a folder is not followed, and a link to a
    /// file is listed as a file, as Python's `os.walk` treats them. A folder that cannot be read is
    /// passed over silently. A source that is not a readable folder is skipped with a line in the
    /// debug log.
    ///
    /// The walk stops early if the task it runs in is cancelled, leaving the index incomplete, so a
    /// caller that can be cancelled should check for that before using it.
    ///
    /// - Parameters:
    ///   - sources: The folders to search, in the order they are tried.
    ///   - excluding: Folders to leave out along with everything under them: the destinations, so
    ///     that files copied earlier are not found again as sources. One that does not exist yet is
    ///     ignored.
    ///   - log: Where skipped sources are reported.
    public init(sources: [URL], excluding: [URL] = [], log: any RunLogging = NoLog()) {
        let excluded = Set(excluding.compactMap { FolderIdentity(path: $0.absoluteURL.path) })
        var entries: [Entry] = []
        var walked: Set<FolderIdentity> = []
        var searched: [Bool] = []

        for (sourceIndex, source) in sources.enumerated() {
            let path = source.absoluteURL.path
            if Task.isCancelled {
                // Stopping is not a fault of the sources not reached, so nothing is said of them
                searched.append(false)
            } else if FolderIdentity(path: path) == nil {
                log.debug("Source directory does not exist: \(path)")
                searched.append(false)
            } else if access(path, R_OK) != 0 {
                log.debug("Source directory is not readable: \(path)")
                searched.append(false)
            } else if Self.isInside(excluded, path: path) {
                log.debug("Source directory is inside a destination and is not searched: \(path)")
                searched.append(false)
            } else if Self.walk(path, sourceIndex: sourceIndex, excluded: excluded, walked: &walked, entries: &entries) {
                searched.append(true)
            } else {
                // The checks above passed but macOS still refused, as it does for a folder the app
                // has not been given permission for. A walk stopped before it began is not that.
                if !Task.isCancelled { log.debug("Source directory is not readable: \(path)") }
                searched.append(false)
            }
        }

        self.sources = sources
        self.entries = entries
        self.directoriesSearched = walked.count
        self.sourceWasSearched = searched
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
    /// - Returns: `false` when the source folder itself could not be opened.
    private static func walk(_ top: String, sourceIndex: Int, excluded: Set<FolderIdentity>,
                             walked: inout Set<FolderIdentity>, entries: inout [Entry]) -> Bool {
        // A stack rather than recursion, so that a very deep tree cannot run out of stack space.
        // The folder to walk next is the last one.
        var pending = [top]
        var isTop = true
        var openedTop = false
        while let folder = pending.popLast(), !Task.isCancelled {
            defer { isTop = false }
            guard let listing = list(folder, excluded: excluded) else { continue }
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
        return openedTop
    }

    /// Lists a folder as Python's `os.walk` does. `nil` when it cannot be read, or is to be left out.
    private static func list(_ folder: String, excluded: Set<FolderIdentity>) -> Listing? {
        guard let stream = opendir(folder) else { return nil }
        defer { closedir(stream) }
        var info = stat()
        guard fstat(dirfd(stream), &info) == 0 else { return nil }
        var listing = Listing(identity: FolderIdentity(device: info.st_dev, inode: info.st_ino))
        // A destination and everything in it is left out. Compared as folders and not as paths, so
        // a destination written through a link or in different case is still recognised.
        if excluded.contains(listing.identity) { return nil }

        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                // Like os.walk, give up on a folder whose listing fails part of the way through
                if errno != 0 { return nil }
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
        listing.files.sort()
        listing.folders.sort()
        return listing
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    /// Whether a folder is one of the excluded folders or lies under one.
    private static func isInside(_ excluded: Set<FolderIdentity>, path: String) -> Bool {
        guard !excluded.isEmpty, let resolved = realpath(path, nil) else { return false }
        defer { free(resolved) }
        var current = String(cString: resolved)
        while true {
            if let identity = FolderIdentity(path: current), excluded.contains(identity) { return true }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { return false }
            current = parent
        }
    }
}
