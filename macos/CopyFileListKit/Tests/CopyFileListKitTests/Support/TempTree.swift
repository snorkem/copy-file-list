import Foundation

/// A folder of test files that is removed when the test is done with it.
final class TempTree {
    /// The top folder, with symbolic links resolved so paths compare equal to what the engine reports.
    let root: URL

    init() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
        root = base.appendingPathComponent("copyfilelist-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// The location of a path inside the tree, whether or not anything is there.
    func url(_ path: String) -> URL {
        path.isEmpty ? root : root.appendingPathComponent(path)
    }

    /// Creates a folder, and any folders above it.
    @discardableResult
    func folder(_ path: String) throws -> URL {
        let folder = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Writes a text file, creating the folders above it.
    @discardableResult
    func file(_ path: String, _ contents: String = "x") throws -> URL {
        try file(path, data: Data(contents.utf8))
    }

    /// Writes a file of the given size, creating the folders above it.
    ///
    /// The bytes follow a pattern set by `seed`, so two files of one size can be made to differ.
    @discardableResult
    func file(_ path: String, bytes count: Int, seed: UInt8 = 0) throws -> URL {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buffer in
            for index in buffer.indices {
                buffer[index] = UInt8(truncatingIfNeeded: index &* 31 &+ Int(seed))
            }
        }
        return try file(path, data: data)
    }

    /// Writes a file with the given bytes, creating the folders above it.
    @discardableResult
    func file(_ path: String, data: Data) throws -> URL {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: url(path).path)
    }

    func contents(_ path: String) throws -> String {
        try String(contentsOf: url(path), encoding: .utf8)
    }

    /// Every file under a folder of the tree, as sorted paths relative to that folder. Hidden files are included.
    func listing(_ path: String = "") -> [String] {
        let top = url(path)
        // Relative paths straight from the system: a walk gives `/private/var/...` paths, which do
        // not start with the `/var/...` form of `root`.
        let below = (try? FileManager.default.subpathsOfDirectory(atPath: top.path)) ?? []
        return below.filter { item in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: top.appendingPathComponent(item).path, isDirectory: &isFolder)
                && !isFolder.boolValue
        }.sorted()
    }
}
