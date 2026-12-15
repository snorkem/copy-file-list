import Foundation

/// Checks that two files hold the same data, the way the Python tool's `--verify` does.
///
/// A file of up to 1 GiB is hashed whole. A larger one is hashed from three samples of 16 KiB,
/// at its start, middle and end, because hashing tens of gigabytes after every copy would take
/// too long. A sampled check can miss damage between the samples.
public enum CopyVerifier {
    /// Files larger than this many bytes are hashed from samples.
    static let sampleThreshold: Int64 = 1 * 1024 * 1024 * 1024

    /// The length of each sample of a large file.
    private static let sampleSize: Int64 = 16 * 1024

    /// The XXH64 hash of a file, as Python's `xxhash.xxh64(...).hexdigest()` gives it.
    ///
    /// - Returns: The hash as 16 hexadecimal digits, and whether it was made from samples of a
    ///   large file instead of the whole file.
    /// - Throws: `CopyError.system` when the file cannot be opened or read, and `CancellationError`
    ///   when the task is cancelled while it is being read.
    public static func hash(of file: URL) throws -> (hex: String, sampled: Bool) {
        try hash(of: file, sampleAbove: sampleThreshold)
    }

    /// The hash of a file, sampled when the file is larger than `threshold` bytes.
    ///
    /// The threshold is a parameter so tests can reach the sampled path with small files.
    static func hash(of file: URL, sampleAbove threshold: Int64) throws -> (hex: String, sampled: Bool) {
        let path = file.path
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else { throw CopyError.lastSystemError(path: path) }
        defer { close(descriptor) }

        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw CopyError.lastSystemError(path: path) }
        let size = Int64(status.st_size)
        let sampled = size > threshold

        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: sampled ? Int(sampleSize) : 1024 * 1024, alignment: 16)
        defer { buffer.deallocate() }
        var hasher = XXHash64()

        /// Feeds the hasher up to `limit` bytes from `offset`, stopping early at the end of the file.
        func feed(from offset: Int64, limit: Int64) throws {
            var position = offset
            let end = offset + limit
            while position < end {
                try Task.checkCancellation()
                let wanted = min(buffer.count, Int(end - position))
                let count = pread(descriptor, buffer.baseAddress, wanted, position)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw CopyError.lastSystemError(path: path)
                }
                if count == 0 { return }
                hasher.update(UnsafeRawBufferPointer(rebasing: buffer[..<count]))
                position += Int64(count)
            }
        }

        if sampled {
            // The same three samples, in the same order, as FileCopier._calculate_sample_hash
            try feed(from: 0, limit: sampleSize)
            if size > 3 * sampleSize { try feed(from: size / 2 - sampleSize / 2, limit: sampleSize) }
            if size > 2 * sampleSize { try feed(from: size - sampleSize, limit: sampleSize) }
        } else {
            try feed(from: 0, limit: .max)
        }
        return (XXHash64.hexDigest(hasher.digest()), sampled)
    }

    /// Whether two files hold the same data: the same size, then the same hash.
    ///
    /// Files of different sizes are not read.
    /// - Throws: `CopyError.system` when either file cannot be measured or read, and
    ///   `CancellationError` when the task is cancelled while they are being read.
    public static func filesMatch(_ first: URL, _ second: URL) throws -> Bool {
        try filesMatch(first, second, sampleAbove: sampleThreshold)
    }

    static func filesMatch(_ first: URL, _ second: URL, sampleAbove threshold: Int64) throws -> Bool {
        guard try fileSize(first) == fileSize(second) else { return false }
        return try hash(of: first, sampleAbove: threshold).hex == hash(of: second, sampleAbove: threshold).hex
    }

    /// The size of a file in bytes. A symbolic link gives the size of the file it points to.
    static func fileSize(_ file: URL) throws -> Int64 {
        var status = stat()
        guard stat(file.path, &status) == 0 else { throw CopyError.lastSystemError(path: file.path) }
        return Int64(status.st_size)
    }
}
