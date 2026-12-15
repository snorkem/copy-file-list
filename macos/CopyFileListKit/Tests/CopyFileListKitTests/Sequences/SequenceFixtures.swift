import Foundation

extension TempTree {
    /// Writes the frames of an image sequence, named like `shot.0001.exr`, as `make_frames` in the
    /// Python tests does.
    ///
    /// - Parameters:
    ///   - folder: The folder inside the tree the frames go in. Empty for the top folder.
    ///   - prefix: Everything in the name before the frame number, separator included.
    ///   - numbers: The frame numbers, in the order the frames are returned.
    ///   - ext: The extension with its dot.
    ///   - width: The digit count frame numbers are zero-padded to. Use 1 for no padding.
    @discardableResult
    func sequenceFrames(in folder: String = "", prefix: String, _ numbers: [Int],
                        ext: String = ".exr", width: Int = 4) throws -> [URL] {
        try numbers.map { number in
            let digits = String(number)
            let name = prefix + String(repeating: "0", count: max(0, width - digits.count)) + digits + ext
            return try file(folder.isEmpty ? name : folder + "/" + name, digits)
        }
    }
}
