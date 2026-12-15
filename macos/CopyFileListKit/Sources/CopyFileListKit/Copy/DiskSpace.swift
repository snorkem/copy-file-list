import Foundation

/// How much room a destination has, and how much a copy needs.
///
/// The Python tool reads the free space from the output of `df -k` and wants the size of the
/// files plus 5%. A destination has enough room when `availableBytes(at:)` is not less than
/// `required(for:)`, which is the same test as Python's.
public enum DiskSpace {
    /// The free space on the volume that holds a folder, in bytes.
    ///
    /// This is the figure `df -k` gives as available, read from the system directly. The folder
    /// does not have to exist yet: the nearest folder above it that does exist is measured, and
    /// nothing is created.
    /// - Throws: `CopyError.system` when the volume cannot be read.
    public static func availableBytes(at folder: URL) throws -> Int64 {
        var path = folder.path
        var volume = statfs()
        while statfs(path, &volume) != 0 {
            let code = errno
            // Only a missing folder sends the question to its parent. Anything else is a real failure
            guard code == ENOENT, path != "/" else { throw CopyError.system(code: code, path: path) }
            path = CopyPath.parent(of: path)
            if path.isEmpty { path = "/" }
        }
        // The blocks an ordinary user may use, which is what df calls available
        return Int64(clamping: volume.f_bavail) * Int64(volume.f_bsize)
    }

    /// The free space a copy of `bytes` bytes needs, in bytes: the size plus a 5% margin.
    ///
    /// The Python tool works this out in whole kilobytes, and so does this, so both tools accept
    /// and refuse the same destinations.
    public static func required(for bytes: Int64) -> Int64 {
        let kilobytes = max(0, bytes) / 1024
        let margin = Int64(Double(kilobytes) * 0.05)
        return (kilobytes + margin) * 1024
    }
}
