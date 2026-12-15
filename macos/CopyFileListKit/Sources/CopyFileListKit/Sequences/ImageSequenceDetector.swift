import Foundation

/// Tells whether a file is one frame of an image sequence, and finds the other frames.
///
/// A frame is a file such as `shot.0001.exr`: a name, a frame number directly before the
/// extension, and an extension in ``sequenceExtensions``. Its sequence is the files in the same
/// folder that share the name and the extension, without regard to case, and that number their
/// frames the same way:
///
/// - If any of them has a leading zero and as many digits as the frame asked about, the sequence
///   is zero-padded to that width and is every frame with exactly that many digits. So `0998`,
///   `0999`, `1000` and `1001` are one sequence whichever of them was asked about.
/// - Otherwise the sequence is unpadded and is every frame without a leading zero, whatever its
///   digit count: `8`, `9`, `10`, `11`.
///
/// Hidden files are never frames, and a frame on its own is not a sequence.
///
/// A detector lists each folder once and remembers the answer, so one detector should be used for
/// one run and then dropped. It is not safe to share between threads.
public final class ImageSequenceDetector {
    /// The extensions of the formats treated as sequence frames, lower-cased and with their dot.
    ///
    /// JPEG is left out because numbered JPEGs are almost always separate photos, not a sequence.
    public static let sequenceExtensions: Set<String> = [
        ".exr", ".dpx", ".tif", ".tiff", ".png", ".tga", ".cin", ".dng", ".ari",
    ]

    /// The fewest frames, counting the one asked about, that make a sequence.
    private static let minimumFrames = 2

    /// The characters dropped from the end of the shared name to make the subfolder name.
    private static let trailingSeparators: Set<Unicode.Scalar> = [".", "_", "-", " "]

    private let log: any RunLogging

    // Both are kept by the folder's path, not its URL: one folder can have URLs that are not
    // equal (FileManager writes a semicolon as %3B, a URL built from the name does not), and it
    // must still be one folder with one set of sequences.
    private var listings: [String: FolderListing] = [:]
    private var sequences: [SequenceKey: ImageSequence?] = [:]

    /// - Parameter log: Told, as a debug line, about a folder that could not be listed.
    public init(log: any RunLogging = NoLog()) {
        self.log = log
    }

    /// Finds the image sequence a file belongs to.
    ///
    /// Only the file's name and the listing of its folder are looked at. The file itself is not
    /// opened.
    ///
    /// - Returns: The sequence, or `nil` if the file is not a frame of a sequence in its folder.
    public func detect(_ file: URL) -> ImageSequence? {
        guard let matched = FrameName(file.lastPathComponent),
              Self.sequenceExtensions.contains(matched.group.fileExtension) else { return nil }
        let directory = file.deletingLastPathComponent()
        let directoryPath = directory.path
        let group = listing(ofFolderAt: directoryPath).groups[matched.group]

        // The Python tool decides the padding from the matched frame alone, so from 1000 it misses
        // 0999. Here a padded frame of the same width anywhere in the group decides it, which
        // gives the same sequence from either side.
        let isPadded = matched.hasLeadingZero || group?.paddedWidths.contains(matched.digitCount) == true
        let key = SequenceKey(directory: directoryPath, group: matched.group,
                              width: isPadded ? matched.digitCount : nil)
        if let known = sequences[key] { return known }

        let sequence = group.flatMap {
            Self.sequence(from: $0, width: key.width, matched: matched, in: directory, at: directoryPath)
        }
        // Assigning through the subscript would discard a nil instead of remembering it
        sequences.updateValue(sequence, forKey: key)
        return sequence
    }

    private static func sequence(from group: FrameGroup, width: Int?, matched: FrameName,
                                 in directory: URL, at directoryPath: String) -> ImageSequence? {
        var frames = group.frames.filter { frame in
            if let width { frame.digitCount == width } else { !frame.hasLeadingZero }
        }
        guard frames.count >= minimumFrames else { return nil }

        // Two files can carry the same number (shot.1.exr and SHOT.1.exr on a case-sensitive disk).
        // Python orders those by the code points of their paths.
        frames.sort { one, other in
            one.number != other.number
                ? one.number < other.number
                : one.name.unicodeScalars.lexicographicallyPrecedes(other.name.unicodeScalars)
        }
        let first = frames[0].number, last = frames[frames.count - 1].number
        let distinctNumbers = Set(frames.map(\.number)).count
        let folderPrefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
        return ImageSequence(
            name: subfolderName(prefix: matched.prefix, directory: directory),
            directory: directory,
            // Made from the exact bytes of the path, as Python joins the folder and the name.
            // appendingPathComponent would rewrite an accent stored as one character into a
            // letter and a mark: a different name on a disk that tells the two apart, and a URL
            // that is not equal to the one FileManager gives for the same file.
            frames: frames.map {
                URL(fileURLWithFileSystemRepresentation: folderPrefix + $0.name, isDirectory: false, relativeTo: nil)
            },
            firstFrame: first,
            lastFrame: last,
            // (last - first + 1) - distinctNumbers, arranged so the largest numbers cannot overflow
            missingFrames: (last - first) - (distinctNumbers - 1))
    }

    /// The subfolder for a sequence: the shared name without its trailing separators, or the
    /// source folder's name for frames named only by number.
    private static func subfolderName(prefix: String, directory: URL) -> String {
        let scalars = prefix.unicodeScalars
        if let lastKept = scalars.lastIndex(where: { !trailingSeparators.contains($0) }) {
            return String(Substring(scalars[...lastKept]))
        }
        let folder = directory.standardizedFileURL.lastPathComponent
        // The top of the disk has no name. Python gives an empty name there too.
        return folder == "/" ? "" : folder
    }

    private func listing(ofFolderAt path: String) -> FolderListing {
        if let listed = listings[path] { return listed }

        var listing = FolderListing()
        do {
            listing = try Self.frames(inFolderAt: path)
        } catch {
            // The reason is worded as Python words an OSError, so the line reads the same in both tools
            log.debug("Could not list directory \(path): [Errno \(error.code)] "
                + "\(String(cString: strerror(error.code))): '\(path)'")
        }
        listings[path] = listing
        return listing
    }

    private struct ListingFailure: Error {
        /// The `errno` the system gave.
        var code: Int32
    }

    /// Reads a folder for the files that could be sequence frames.
    ///
    /// The folder is read with the system's own calls, as Python's `os.scandir` reads it:
    /// `FileManager` will not list a folder given by a path that ends in a link, and source
    /// folders often are links. The entry type comes with each name, so only links cost a further
    /// call to find out what they are.
    ///
    /// The path goes to the system as the text it is, for the reason the frames' URLs are made
    /// from exact bytes: a URL's file system representation can rewrite the accents in it.
    private static func frames(inFolderAt path: String) throws(ListingFailure) -> FolderListing {
        guard let stream = opendir(path) else { throw ListingFailure(code: errno) }
        defer { closedir(stream) }

        var listing = FolderListing()
        while true {
            // Only a changed errno tells the end of the folder from a failed read
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw ListingFailure(code: errno) }
                return listing
            }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                String(decoding: bytes.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            guard let frame = FrameName(name), sequenceExtensions.contains(frame.group.fileExtension) else { continue }

            // Files count, and so do links to files, which is what Python's is_file() accepts
            let type = Int32(entry.pointee.d_type)
            var isFile = type == DT_REG
            if type == DT_LNK || type == DT_UNKNOWN {
                var target = stat()
                isFile = fstatat(dirfd(stream), name, &target, 0) == 0 && (target.st_mode & S_IFMT) == S_IFREG
            }
            if isFile { listing.groups[frame.group, default: FrameGroup()].add(frame, named: name) }
        }
    }
}

/// The frame files of a folder that share a name and an extension. How their numbers are padded
/// then divides them into sequences.
private struct FrameGroup {
    struct Frame {
        var name: String
        var number: Int
        var digitCount: Int
        var hasLeadingZero: Bool
    }

    var frames: [Frame] = []

    /// The digit counts at which at least one frame has a leading zero.
    var paddedWidths: Set<Int> = []

    mutating func add(_ frame: FrameName, named name: String) {
        frames.append(Frame(name: name, number: frame.number, digitCount: frame.digitCount,
                            hasLeadingZero: frame.hasLeadingZero))
        if frame.hasLeadingZero { paddedWidths.insert(frame.digitCount) }
    }
}

/// The frame files of one folder, grouped by shared name and extension.
private struct FolderListing {
    /// The name before the frame number and the extension, both lower-cased.
    struct GroupKey: Hashable {
        var prefix: String
        var fileExtension: String
    }

    var groups: [GroupKey: FrameGroup] = [:]
}

/// Identifies a sequence a detector has already worked out.
private struct SequenceKey: Hashable {
    /// The folder's path.
    var directory: String
    var group: FolderListing.GroupKey

    /// The digit count of a zero-padded sequence, or `nil` for an unpadded one.
    var width: Int?
}

/// A file name split at its frame number, the way the Python tool's `FRAME_PATTERN` splits it.
///
/// The frame number is the last run of digits directly before the extension, so
/// `ZZ100_501.take_1.0001.exr` is the prefix `ZZ100_501.take_1.`, frame 1 and `.exr`.
private struct FrameName {
    /// Everything before the frame number, spelled as in the file name.
    var prefix: String
    var number: Int
    var digitCount: Int

    /// Whether the number is written with a zero in front. A lone `0` is not.
    var hasLeadingZero: Bool
    var group: FolderListing.GroupKey

    /// Fails for a name that is hidden, has no extension, or has no digits directly before it.
    init?(_ name: String) {
        // Unicode scalars are Python's characters. Working in them keeps the split the same for
        // names with combining marks.
        let scalars = name.unicodeScalars
        guard scalars.first != ".", let dot = scalars.lastIndex(of: "."),
              scalars.index(after: dot) != scalars.endIndex else { return nil }

        var digitsStart = dot
        while digitsStart != scalars.startIndex {
            let before = scalars.index(before: digitsStart)
            guard Self.digitValue(scalars[before]) != nil else { break }
            digitsStart = before
        }
        let digits = scalars[digitsStart..<dot]
        // Python's pattern does not let the prefix run across a line break
        guard !digits.isEmpty, !scalars[..<digitsStart].contains("\n") else { return nil }

        var number = 0
        for digit in digits {
            let (shifted, shiftOverflowed) = number.multipliedReportingOverflow(by: 10)
            let (sum, sumOverflowed) = shifted.addingReportingOverflow(Self.digitValue(digit) ?? 0)
            // A number this long is a timestamp or an identifier, not a frame number
            guard !shiftOverflowed, !sumOverflowed else { return nil }
            number = sum
        }

        prefix = String(Substring(scalars[..<digitsStart]))
        self.number = number
        digitCount = digits.count
        hasLeadingZero = digits.first == "0" && digits.count > 1
        group = FolderListing.GroupKey(prefix: prefix.lowercased(),
                                       fileExtension: String(Substring(scalars[dot...])).lowercased())
    }

    /// The value of a decimal digit of any script, which is what `\d` and `int()` accept in Python.
    private static func digitValue(_ scalar: Unicode.Scalar) -> Int? {
        if scalar.isASCII {
            return ("0"..."9").contains(scalar) ? Int(scalar.value) - 48 : nil
        }
        guard scalar.properties.generalCategory == .decimalNumber,
              let value = scalar.properties.numericValue else { return nil }
        return Int(value)
    }
}
