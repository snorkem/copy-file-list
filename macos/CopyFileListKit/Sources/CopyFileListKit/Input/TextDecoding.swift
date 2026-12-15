import Foundation

/// Turns the bytes of a text file into text, whatever encoding the file was saved in.
///
/// The whole file is looked at before the encoding is chosen. The Python tool guesses from the
/// first 4,096 bytes of an EDL, so an EDL that starts with plain ASCII loses accented characters
/// further down, and it reads lists as UTF-8 without removing a byte order mark, which then sticks
/// to the first name. Neither happens here.
public enum TextDecoding {
    /// The encodings a file can be read as.
    public enum Encoding: Sendable, Equatable {
        /// UTF-8 with no byte order mark. Plain ASCII counts as this too.
        case utf8
        case utf8WithByteOrderMark
        case utf16LittleEndian
        case utf16BigEndian
        case utf32LittleEndian
        case utf32BigEndian
        /// Windows-1252, which also covers ISO Latin 1 text.
        case windows1252
        case macOSRoman

        /// The name the Python tool's debug log gives the encoding.
        public var name: String {
            switch self {
            case .utf8: "utf-8"
            case .utf8WithByteOrderMark: "UTF-8-SIG"
            case .utf16LittleEndian, .utf16BigEndian: "UTF-16"
            case .utf32LittleEndian, .utf32BigEndian: "UTF-32"
            case .windows1252: "Windows-1252"
            case .macOSRoman: "MacRoman"
            }
        }
    }

    /// The text of a file's bytes.
    ///
    /// A byte order mark is honoured and removed. Without one, the bytes are read as UTF-8 if they
    /// are valid UTF-8, and otherwise as Windows-1252 or Mac OS Roman, whichever suits them better.
    /// This never fails: bytes that mean nothing in the chosen encoding become U+FFFD. The text
    /// never starts with a byte order mark.
    public static func decode(_ data: Data) -> String {
        decodeWithEncoding(data).text
    }

    /// The text of a file's bytes, and the encoding they were read as.
    public static func decodeWithEncoding(_ data: Data) -> (text: String, encoding: Encoding) {
        let bytes = [UInt8](data)

        if let mark = ByteOrderMark.allCases.first(where: { bytes.starts(with: $0.bytes) }) {
            let text = mark.decode(bytes.dropFirst(mark.bytes.count))
            // Files that were joined after saving can carry a second mark behind the first
            return (TextLines.withoutByteOrderMark(text), mark.encoding)
        }

        // Decoding repairs anything that is not UTF-8, so the bytes were valid UTF-8 exactly when
        // they come back unchanged
        let unicode = String(decoding: bytes, as: UTF8.self)
        if unicode.utf8.elementsEqual(bytes) {
            return (unicode, .utf8)
        }

        switch LegacyEncoding.guess(bytes) {
        case .windows1252: return (LegacyEncoding.windows1252.decode(bytes), .windows1252)
        case .macOSRoman: return (LegacyEncoding.macOSRoman.decode(bytes), .macOSRoman)
        }
    }

    /// The text of a file.
    ///
    /// - Throws: The underlying error when the file cannot be read. Decoding itself never fails.
    public static func read(_ url: URL) throws -> String {
        decode(try Data(contentsOf: url))
    }
}

/// The byte order marks a file can start with.
///
/// The cases are in the order they are tried. UTF-32 comes before UTF-16 because the little-endian
/// UTF-32 mark starts with the bytes of the little-endian UTF-16 one.
private enum ByteOrderMark: CaseIterable {
    case utf8, utf32LittleEndian, utf32BigEndian, utf16LittleEndian, utf16BigEndian

    var bytes: [UInt8] {
        switch self {
        case .utf8: [0xEF, 0xBB, 0xBF]
        case .utf32LittleEndian: [0xFF, 0xFE, 0x00, 0x00]
        case .utf32BigEndian: [0x00, 0x00, 0xFE, 0xFF]
        case .utf16LittleEndian: [0xFF, 0xFE]
        case .utf16BigEndian: [0xFE, 0xFF]
        }
    }

    var encoding: TextDecoding.Encoding {
        switch self {
        case .utf8: .utf8WithByteOrderMark
        case .utf32LittleEndian: .utf32LittleEndian
        case .utf32BigEndian: .utf32BigEndian
        case .utf16LittleEndian: .utf16LittleEndian
        case .utf16BigEndian: .utf16BigEndian
        }
    }

    /// The text of the bytes that follow the mark. Damaged parts become U+FFFD.
    func decode(_ body: ArraySlice<UInt8>) -> String {
        switch self {
        case .utf8:
            String(decoding: body, as: UTF8.self)
        case .utf16LittleEndian:
            String(decoding: Self.codeUnits(body, as: UInt16.self, bigEndian: false), as: UTF16.self)
        case .utf16BigEndian:
            String(decoding: Self.codeUnits(body, as: UInt16.self, bigEndian: true), as: UTF16.self)
        case .utf32LittleEndian:
            String(decoding: Self.codeUnits(body, as: UInt32.self, bigEndian: false), as: UTF32.self)
        case .utf32BigEndian:
            String(decoding: Self.codeUnits(body, as: UInt32.self, bigEndian: true), as: UTF32.self)
        }
    }

    /// Groups bytes into code units. Bytes left over at the end, from a file cut short, become one U+FFFD.
    private static func codeUnits<Unit: FixedWidthInteger>(_ body: ArraySlice<UInt8>, as _: Unit.Type,
                                                          bigEndian: Bool) -> [Unit] {
        let width = MemoryLayout<Unit>.size
        var units: [Unit] = []
        units.reserveCapacity(body.count / width + 1)
        var index = body.startIndex
        while index + width <= body.endIndex {
            var unit: Unit = 0
            for offset in 0..<width {
                let shift = 8 * (bigEndian ? width - 1 - offset : offset)
                unit |= Unit(body[index + offset]) << shift
            }
            units.append(unit)
            index += width
        }
        if index < body.endIndex {
            units.append(0xFFFD)
        }
        return units
    }
}
