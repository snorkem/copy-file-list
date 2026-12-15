import Foundation

/// File paths handled as text, so the bytes of a name are never rewritten.
///
/// `URL(fileURLWithPath:)` and `appendingPathComponent` turn an accented letter stored as one
/// character into a plain letter and a combining accent. A Mac's own disk treats the two as one
/// name, but a network share may not, and there a copy would get a name unlike its source's and
/// a later run would not find it. The Python tool joins paths as text and keeps a name byte for
/// byte. So does the copying code, by building paths here and handing them to the system as they are.
enum CopyPath {
    /// A folder's path with a name added, as Python's `os.path.join` does it.
    static func join(_ folder: String, _ name: String) -> String {
        folder.utf8.last == UInt8(ascii: "/") ? folder + name : folder + "/" + name
    }

    /// The path of the folder that holds a file.
    static func parent(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    /// A file URL that holds exactly this path.
    static func url(_ path: String, isDirectory: Bool = false) -> URL {
        path.withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: isDirectory, relativeTo: nil) }
    }

    /// Whether something is at the path. A symbolic link counts when what it points to is there,
    /// as with Python's `os.path.exists`.
    static func exists(_ path: String) -> Bool {
        var status = stat()
        return stat(path, &status) == 0
    }

    /// Whether the path is a folder, or a symbolic link to one.
    static func isDirectory(_ path: String) -> Bool {
        var status = stat()
        return stat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
    }

    /// Makes a folder and any missing folders above it, failing where Python's `os.makedirs` would.
    ///
    /// - Throws: `CopyError.system` naming the folder that could not be made.
    static func makeDirectories(_ path: String) throws {
        let parent = parent(of: path)
        if !parent.isEmpty, parent != path, !exists(parent) {
            try makeDirectories(parent)
        }
        guard mkdir(path, 0o777) != 0 else { return }
        let code = errno
        // The usual case: the folder is already there
        guard isDirectory(path) else { throw CopyError.system(code: code, path: path) }
    }
}
