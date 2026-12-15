import Foundation

/// The files a run leaves out although their names were asked for: those matching an exclude pattern
/// and those over the size limit.
public struct SearchFilters: Sendable {
    /// What the filters make of one file.
    public enum Verdict: Sendable, Equatable {
        /// Neither filter applies.
        case kept
        /// The name matches an exclude pattern.
        case excluded
        /// The file is over the size limit.
        case tooLarge
        /// There is a size limit and the file's size could not be read. The Python tool drops such a
        /// file without counting it.
        case unreadable
    }

    /// Patterns for file names to leave out.
    public var excludePatterns: [String] {
        didSet { matchers = Self.matchers(for: excludePatterns, regex: excludeUsesRegex) }
    }

    /// Read the exclude patterns as regular expressions instead of glob patterns.
    public var excludeUsesRegex: Bool {
        didSet { matchers = Self.matchers(for: excludePatterns, regex: excludeUsesRegex) }
    }

    /// Files larger than this many megabytes are left out. `nil` means no limit, and so does zero,
    /// which is how the Python tool writes "no limit".
    public var maxSizeMB: Int?

    /// The exclude patterns ready for use. Compiling one takes far longer than matching with it, and
    /// an image sequence can put thousands of names through the same patterns.
    private var matchers: [NSRegularExpression]

    /// Filters that leave out nothing unless patterns or a size limit are given.
    public init(excludePatterns: [String] = [], excludeUsesRegex: Bool = false, maxSizeMB: Int? = nil) {
        self.excludePatterns = excludePatterns
        self.excludeUsesRegex = excludeUsesRegex
        self.maxSizeMB = maxSizeMB
        matchers = Self.matchers(for: excludePatterns, regex: excludeUsesRegex)
    }

    /// Whether a file name matches any exclude pattern.
    ///
    /// A glob pattern has to cover the whole name, with case. A regular expression may match anywhere
    /// in it, and one that is not valid is ignored.
    ///
    /// - Parameter fileName: The name of the file, without the folders above it.
    public func excludes(fileName: String) -> Bool {
        guard !matchers.isEmpty else { return false }
        let name = NamePattern.normalized(fileName)
        let whole = NSRange(name.startIndex..., in: name)
        return matchers.contains { $0.firstMatch(in: name, range: whole) != nil }
    }

    /// Whether a file is over the size limit.
    ///
    /// A link is measured by the file it points to. A file whose size cannot be read is not called
    /// too large; ``verdict(for:)`` tells that case apart.
    public func isTooLarge(_ file: URL) -> Bool {
        guard let limit = byteLimit, let size = Self.size(of: file) else { return false }
        return size > limit
    }

    /// Applies both filters in the Python tool's order: the exclude patterns, then the size limit.
    public func verdict(for file: URL) -> Verdict {
        verdict(for: file, named: file.lastPathComponent)
    }

    /// The verdict on a file whose name is already known, which saves taking the path apart again.
    func verdict(for file: URL, named name: String) -> Verdict {
        if excludes(fileName: name) { return .excluded }
        guard let limit = byteLimit else { return .kept }
        guard let size = Self.size(of: file) else { return .unreadable }
        return size > limit ? .tooLarge : .kept
    }

    /// The size limit in bytes, when there is one.
    private var byteLimit: Int64? {
        guard let maxSizeMB, maxSizeMB > 0 else { return nil }
        let (bytes, overflow) = Int64(maxSizeMB).multipliedReportingOverflow(by: 1024 * 1024)
        return overflow ? nil : bytes
    }

    private static func size(of file: URL) -> Int64? {
        var info = stat()
        let status = file.withUnsafeFileSystemRepresentation { path in
            path.map { stat($0, &info) } ?? -1
        }
        return status == 0 ? Int64(info.st_size) : nil
    }

    private static func matchers(for patterns: [String], regex: Bool) -> [NSRegularExpression] {
        patterns.compactMap { pattern in
            if regex {
                try? NamePattern.compileRegex(pattern).get()
            } else {
                try? NSRegularExpression(pattern: NamePattern.regularExpression(forGlob: pattern))
            }
        }
    }
}
