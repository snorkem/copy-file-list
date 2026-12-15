@testable import CopyFileListKit
import Foundation
import Testing

/// Runs the Python tool for the copy tests, one call at a time.
///
/// `PythonReference` blocks the thread it is called on and needs two more free threads from the
/// same pool to finish. Tests run in parallel on that pool, so a dozen calls at once leave it with
/// no thread to finish any of them. Waiting here suspends a test instead of blocking its thread.
actor PythonCalls {
    static let shared = PythonCalls()

    /// Runs a piece of Python and returns what it printed.
    func run(_ code: String, arguments: [String] = [], input: String? = nil) throws -> String {
        try PythonReference.run(code, arguments: arguments, input: input)
    }

    /// Runs a piece of Python that prints JSON, and decodes what it printed.
    func json<Value: Decodable & Sendable>(_ type: Value.Type = Value.self, _ code: String,
                                           arguments: [String] = [], input: String? = nil) throws -> Value {
        try PythonReference.json(type, code, arguments: arguments, input: input)
    }

    /// Runs `copy_file_list.py` and returns its exit status and everything it printed.
    func runTool(_ arguments: [String]) throws -> (status: Int32, output: String) {
        try PythonReference.runTool(arguments)
    }
}

/// Collects values handed over from the copying task, for a test to look at afterwards.
final class Collected<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    func add(_ value: Value) {
        lock.withLock { stored.append(value) }
    }

    var values: [Value] { lock.withLock { stored } }
}

extension CopyEvent {
    var progress: CopyProgress? {
        if case .progress(let progress) = self { progress } else { nil }
    }

    var copiedFile: PlannedCopy? {
        if case .copied(let file) = self { file } else { nil }
    }

    var failure: CopyFailure? {
        if case .failed(let failure) = self { failure } else { nil }
    }
}

/// Helpers shared by the copy tests.
enum CopyTestSupport {
    /// Every file under a folder, as sorted paths relative to it. Hidden files are included.
    static func files(in folder: URL) -> [String] {
        guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) else { return [] }
        return paths.filter { path in
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path, isDirectory: &isDirectory)
            // A link that points nowhere does not "exist", and still is something in the folder
            return !exists || !isDirectory.boolValue
        }.sorted()
    }

    /// The names in a folder as the file system itself lists them, sorted.
    ///
    /// `FileManager` leaves out the `._` files that hold extended attributes on volumes with no
    /// room for them, and those are just what some tests need to see. The folders macOS keeps
    /// on a volume for its own use are left out.
    static func rawNames(in folder: URL) -> [String] {
        guard let directory = opendir(folder.path) else { return [] }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if [".", "..", ".fseventsd", ".Spotlight-V100", ".Trashes", ".TemporaryItems"].contains(name) { continue }
            names.append(name)
        }
        return names.sorted()
    }

    /// A file URL that holds a path exactly as written.
    ///
    /// `URL(fileURLWithPath:)` and `appendingPathComponent` rewrite an accented letter stored as
    /// one character into a plain letter and a combining accent. This keeps the bytes it is given.
    static func exactURL(_ path: String, isDirectory: Bool = false) -> URL {
        path.withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: isDirectory, relativeTo: nil) }
    }

    /// Writes a file whose name on disk is exactly the bytes of `path`, and returns a URL that holds those bytes too.
    @discardableResult
    static func exactFile(_ path: String, _ contents: String = "x") throws -> URL {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        try #require(descriptor >= 0, "open failed with errno \(errno)")
        defer { close(descriptor) }
        let written = contents.withCString { write(descriptor, $0, strlen($0)) }
        try #require(written == contents.utf8.count)
        return exactURL(path)
    }

    /// The bytes of each name, for comparing names that Swift would call equal when they only look alike.
    static func bytes(_ names: [String]) -> [[UInt8]] {
        names.map { Array($0.utf8) }
    }

    /// Python that records what a `FileCopier` logs. `recorder.lines` holds each message and whether it went to the console.
    static let pythonRecorder = """
        import json, copy_file_list

        class Recorder:
            def __init__(self):
                self.lines = []
            def log(self, message, console=True):
                self.lines.append({"message": message, "console": console})
            def debug(self, message):
                pass
            def log_missing(self, name):
                pass
            def log_existing(self, name):
                pass

        recorder = Recorder()

        """

    /// A log line as the Python recorder reports it.
    struct PythonLine: Decodable, Equatable, Sendable {
        var message: String
        var console: Bool
    }

    static func extendedAttribute(_ name: String, of url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size >= 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, 0) }
        return read == size ? data : nil
    }

    static func setExtendedAttribute(_ name: String, to value: Data, of url: URL) throws {
        let result = value.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, value.count, 0, 0) }
        try #require(result == 0, "setxattr failed with errno \(errno)")
    }

    static func status(of url: URL) throws -> stat {
        var status = stat()
        try #require(lstat(url.path, &status) == 0, "lstat failed with errno \(errno)")
        return status
    }

    /// Creates a file of the given length without writing its contents, then writes the marks at their offsets.
    ///
    /// On APFS the unwritten stretches take no disk space, so a file of a gigabyte costs a few kilobytes.
    @discardableResult
    static func sparseFile(at url: URL, size: UInt64, marks: [(offset: UInt64, bytes: Data)] = []) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: size)
        for mark in marks {
            try handle.seek(toOffset: mark.offset)
            try handle.write(contentsOf: mark.bytes)
        }
        return url
    }

    /// Python that makes a `FileCopier` without a logger, for calling its hashing methods.
    static let pythonCopier = """
        import json, copy_file_list
        copier = copy_file_list.FileCopier.__new__(copy_file_list.FileCopier)

        """

    static func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    static func setPermissions(_ mode: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: url.path)
    }
}
