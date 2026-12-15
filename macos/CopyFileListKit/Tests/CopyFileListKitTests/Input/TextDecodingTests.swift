import Foundation
import Testing
@testable import CopyFileListKit

/// Names with accented letters, of the kind a clip or a person's name brings into an EDL.
private let accentedNames = [
    "Café Müller résumé.mov",
    "Entrevista_José_Peña_01.mov",
    "Señor_Nuñez_Día_1.mov",
    "Ramón_García_Martín.mov",
    "El Niño – Día 2.mov",
    "naïve.wav",
    "Zoë_02.mov",
    "Renée_03.mov",
    "Citroën_Noël.mov",
    "façade_été.mov",
    "crème brûlée.mov",
    "hôtel_côte_d'Azur.mov",
    "L’été à Paris – “final”.mov",
    "Björk_01.mov",
    "Ångström_Öl_Übung.mxf",
    "Über_Größe.mov",
    "Straße_München.mov",
    "Søren_Ærø.mov",
    "São_Paulo_ação.mov",
    "JOSÉ_PEÑA.MXF",
    "MÜLLER_KÖLN.MXF",
    "MARÍA_PERÚ.MXF",
    "ÉCOLE_ÉTÉ.MXF",
    "GRÖßE_ÄRGER.MXF",
    "Raúl_Jesús_Perú.mov",
    "cœur_sœur.mov",
]

/// Names with typographic punctuation and no accented letters.
private let punctuatedNames = [
    "Director’s Cut.mov",
    "don’t stop.mov",
    "“Final” cut – v2.mov",
    "‘rough’ cut — v3.mov",
    "wait… what.mov",
    "Brand™ spot ©2026.mov",
    "25°C – day 1.mov",
    "I’ve got it.mov",
    "¡Hola!.mov",
]

@Suite struct TextDecodingTests {
    // MARK: Unicode files

    @Test func plainASCIIComesBackUnchanged() {
        let text = "TITLE: REEL 1\n* SOURCE FILE: A001_C002.mov\n"
        let result = TextDecoding.decodeWithEncoding(Data(text.utf8))
        #expect(result.text == text)
        #expect(result.encoding == .utf8)
        #expect(TextDecoding.decode(Data(text.utf8)) == text)
    }

    @Test func emptyDataGivesEmptyText() {
        #expect(TextDecoding.decode(Data()) == "")
        #expect(TextDecoding.decodeWithEncoding(Data()).encoding == .utf8)
    }

    @Test func utf8WithoutAByteOrderMarkIsRead() {
        let text = "Café Müller.mov\n日本語のクリップ.mov\n🎬 take 1.mov\n"
        let result = TextDecoding.decodeWithEncoding(Data(text.utf8))
        #expect(result.text == text)
        #expect(result.encoding == .utf8)
    }

    @Test func utf8WithAByteOrderMarkIsReadAndLosesTheMark() {
        let text = "Café Müller.mov\nB001_C001.mov\n"
        let result = TextDecoding.decodeWithEncoding(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8))
        #expect(result.text == text)
        #expect(result.text.unicodeScalars.first == "C")
        #expect(result.encoding == .utf8WithByteOrderMark)
    }

    @Test func utf16LittleEndianWithAByteOrderMarkIsRead() throws {
        let text = "Café Müller.mov\r\n🎬 take 1.mov\r\n"
        let data = try #require("\u{FEFF}\(text)".data(using: .utf16LittleEndian))
        #expect(data.prefix(2) == Data([0xFF, 0xFE]))
        let result = TextDecoding.decodeWithEncoding(data)
        #expect(result.text == text)
        #expect(result.text.unicodeScalars.first == "C")
        #expect(result.encoding == .utf16LittleEndian)
    }

    @Test func utf16BigEndianWithAByteOrderMarkIsRead() throws {
        let text = "Café Müller.mov\r\n🎬 take 1.mov\r\n"
        let data = try #require("\u{FEFF}\(text)".data(using: .utf16BigEndian))
        #expect(data.prefix(2) == Data([0xFE, 0xFF]))
        let result = TextDecoding.decodeWithEncoding(data)
        #expect(result.text == text)
        #expect(result.encoding == .utf16BigEndian)
    }

    @Test func utf32LittleEndianWithAByteOrderMarkIsRead() throws {
        let text = "Café Müller.mov\n🎬 take 1.mov\n"
        let data = try #require("\u{FEFF}\(text)".data(using: .utf32LittleEndian))
        #expect(data.prefix(4) == Data([0xFF, 0xFE, 0x00, 0x00]))
        let result = TextDecoding.decodeWithEncoding(data)
        #expect(result.text == text)
        #expect(result.encoding == .utf32LittleEndian)
    }

    @Test func utf32BigEndianWithAByteOrderMarkIsRead() throws {
        let text = "Café Müller.mov\n🎬 take 1.mov\n"
        let data = try #require("\u{FEFF}\(text)".data(using: .utf32BigEndian))
        #expect(data.prefix(4) == Data([0x00, 0x00, 0xFE, 0xFF]))
        let result = TextDecoding.decodeWithEncoding(data)
        #expect(result.text == text)
        #expect(result.encoding == .utf32BigEndian)
    }

    @Test func aFileThatIsOnlyAByteOrderMarkIsEmpty() {
        #expect(TextDecoding.decode(Data([0xEF, 0xBB, 0xBF])) == "")
        #expect(TextDecoding.decode(Data([0xFF, 0xFE])) == "")
        #expect(TextDecoding.decode(Data([0xFE, 0xFF])) == "")
        #expect(TextDecoding.decode(Data([0xFF, 0xFE, 0x00, 0x00])) == "")
        #expect(TextDecoding.decode(Data([0x00, 0x00, 0xFE, 0xFF])) == "")
    }

    @Test func aRepeatedByteOrderMarkIsRemovedToo() {
        // Two files saved with a mark and then joined leave a second mark behind the first
        let twice = Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF]) + Data("A001.mov\n".utf8)
        #expect(TextDecoding.decode(twice) == "A001.mov\n")
    }

    @Test func lineEndingsAreLeftAsTheyAre() {
        let text = "A\r\nB\rC\nD"
        #expect(Array(TextDecoding.decode(Data(text.utf8)).unicodeScalars) == Array(text.unicodeScalars))
    }

    @Test func aReplacementCharacterAlreadyInAUTF8FileIsNotMistakenForDamage() {
        let text = "bad \u{FFFD} name.mov"
        let result = TextDecoding.decodeWithEncoding(Data(text.utf8))
        #expect(result.text == text)
        #expect(result.encoding == .utf8)
    }

    // MARK: The whole file decides, not its first 4,096 bytes

    private static let longASCIIStart = String(repeating: "* SOURCE FILE: A001_C002.mov\n", count: 300)

    @Test func accentedUTF8AfterALongASCIIStartIsRead() {
        #expect(Self.longASCIIStart.utf8.count > 4096)
        let text = Self.longASCIIStart + "* SOURCE FILE: Café_Müller_résumé.mov\n"
        let result = TextDecoding.decodeWithEncoding(Data(text.utf8))
        #expect(result.text == text)
        #expect(result.encoding == .utf8)
    }

    @Test func accentedWindows1252AfterALongASCIIStartIsRead() throws {
        let text = Self.longASCIIStart + "* SOURCE FILE: Café_Müller_résumé.mov\n"
        let result = TextDecoding.decodeWithEncoding(try #require(text.data(using: .windowsCP1252)))
        #expect(result.text == text)
        #expect(result.encoding == .windows1252)
    }

    @Test func accentedMacRomanAfterALongASCIIStartIsRead() throws {
        let text = Self.longASCIIStart + "* SOURCE FILE: Café_Müller_résumé.mov\n"
        let result = TextDecoding.decodeWithEncoding(try #require(text.data(using: .macOSRoman)))
        #expect(result.text == text)
        #expect(result.encoding == .macOSRoman)
    }

    // MARK: Older single-byte files

    @Test(arguments: accentedNames)
    func accentedLettersSavedAsWindows1252ComeBack(name: String) throws {
        let result = TextDecoding.decodeWithEncoding(try #require(name.data(using: .windowsCP1252)))
        #expect(result.text == name)
        #expect(result.encoding == .windows1252)
    }

    @Test(arguments: accentedNames)
    func accentedLettersSavedAsMacRomanComeBack(name: String) throws {
        let result = TextDecoding.decodeWithEncoding(try #require(name.data(using: .macOSRoman)))
        #expect(result.text == name)
        #expect(result.encoding == .macOSRoman)
    }

    @Test(arguments: accentedNames)
    func accentedLettersSavedAsISOLatin1ComeBack(name: String) throws {
        // ISO Latin 1 has no curly quotes or dashes, so names that use them cannot be saved in it
        guard let data = name.data(using: .isoLatin1) else { return }
        #expect(TextDecoding.decode(data) == name)
    }

    @Test(arguments: punctuatedNames)
    func typographicPunctuationSavedAsWindows1252ComesBack(name: String) throws {
        let result = TextDecoding.decodeWithEncoding(try #require(name.data(using: .windowsCP1252)))
        #expect(result.text == name)
        #expect(result.encoding == .windows1252)
    }

    @Test(arguments: punctuatedNames)
    func typographicPunctuationSavedAsMacRomanComesBack(name: String) throws {
        let result = TextDecoding.decodeWithEncoding(try #require(name.data(using: .macOSRoman)))
        #expect(result.text == name)
    }

    @Test func anEDLSavedAsMacRomanKeepsItsAccentedClipNames() throws {
        let edl = """
            TITLE: Séquence 01
            FCM: NON-DROP FRAME

            001  AX       V     C        00:00:00:00 00:00:05:00 01:00:00:00 01:00:05:00
            * FROM CLIP NAME: Señor_Nuñez_Día_1.mov
            * SOURCE FILE: Señor_Nuñez_Día_1.mov

            """
        #expect(TextDecoding.decode(try #require(edl.data(using: .macOSRoman))) == edl)
        #expect(TextDecoding.decode(try #require(edl.data(using: .windowsCP1252))) == edl)
    }

    @Test func bytesThatCouldBeEitherEncodingAreReadAsWindows1252() {
        // 0xE9 is "é" in Windows-1252 and "È" in Mac OS Roman, and a letter standing alone says
        // nothing about which was meant
        let result = TextDecoding.decodeWithEncoding(Data([0xE9]))
        #expect(result.text == "é")
        #expect(result.encoding == .windows1252)
    }

    @Test(arguments: ["A001_Ñ.MXF", "CLIP_é_01.mov", "É", "100€.mov", "€100.mov", "25°C.mov", "1½ cups.mov", "BRAND® SPOT.MXF"])
    func aLetterOrSymbolStandingAloneInWindows1252IsNotTakenForMacRoman(name: String) throws {
        let result = TextDecoding.decodeWithEncoding(try #require(name.data(using: .windowsCP1252)))
        #expect(result.text == name)
        #expect(result.encoding == .windows1252)
    }

    // MARK: The single-byte tables

    @Test func bytesWindows1252LeavesUndefinedBecomeReplacementCharacters() {
        let text = LegacyEncoding.windows1252.decode([0x41, 0x81, 0x8D, 0x8F, 0x90, 0x9D, 0x42])
        #expect(text == "A\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}B")
    }

    @Test func theWindows1252TableAgreesWithFoundationWhereFoundationHasAnAnswer() {
        var unanswered: [UInt8] = []
        for byte in UInt8.min...UInt8.max {
            let ours = LegacyEncoding.windows1252.decode([byte])
            if let theirs = String(data: Data([byte]), encoding: .windowsCP1252) {
                #expect(ours == theirs, "byte \(byte)")
            } else {
                unanswered.append(byte)
                #expect(ours == "\u{FFFD}", "byte \(byte)")
            }
        }
        #expect(unanswered == [0x81, 0x8D, 0x8F, 0x90, 0x9D])
    }

    @Test func theMacRomanTableAgreesWithFoundation() throws {
        let everyByte = Array(UInt8.min...UInt8.max)
        let theirs = try #require(String(data: Data(everyByte), encoding: .macOSRoman))
        #expect(Array(LegacyEncoding.macOSRoman.decode(everyByte).unicodeScalars) == Array(theirs.unicodeScalars))
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func bothTablesAgreeWithPythonsCodecs() throws {
        struct Tables: Decodable { var windows: [UInt32]; var mac: [UInt32] }
        let python = try PythonReference.json(Tables.self, """
            import json
            every = bytes(range(256))
            print(json.dumps({
                'windows': [ord(c) for c in every.decode('cp1252', errors='replace')],
                'mac': [ord(c) for c in every.decode('mac_roman', errors='replace')],
            }))
            """)
        let everyByte = Array(UInt8.min...UInt8.max)
        #expect(LegacyEncoding.windows1252.decode(everyByte).unicodeScalars.map(\.value) == python.windows)
        #expect(LegacyEncoding.macOSRoman.decode(everyByte).unicodeScalars.map(\.value) == python.mac)
    }

    // MARK: Damaged and odd files

    @Test func invalidBytesNeverStopDecoding() {
        let samples: [[UInt8]] = [
            [0xFF],
            [0xC3],
            [0x81, 0x8D, 0x8F, 0x90, 0x9D],
            [0x41, 0xFF, 0xFE, 0x42],
            [0xED, 0xA0, 0x80],                         // a surrogate written as UTF-8
            [0xF0, 0x9F, 0x98],                         // a four-byte character cut short
            [0x00, 0x00, 0x00],
            Array(UInt8.min...UInt8.max),
            Array((UInt8.min...UInt8.max).reversed()),
            [0xEF, 0xBB, 0xBF, 0xFF, 0x41, 0xC3],       // UTF-8 mark, then bytes that are not UTF-8
            [0xFF, 0xFE, 0x41],                         // UTF-16 mark, then half a character
            [0xFF, 0xFE, 0x41, 0x00, 0x00, 0xD8],       // UTF-16 with half a surrogate pair
            [0xFE, 0xFF, 0xDC, 0x00, 0x00, 0x41],       // UTF-16 with the second half first
            [0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00],       // UTF-32 mark, then half a character
            [0x00, 0x00, 0xFE, 0xFF, 0x00, 0x11, 0x00, 0x00],   // UTF-32 beyond the last character
            [0xFF, 0xFE, 0x00, 0x00, 0x00, 0xD8, 0x00, 0x00],   // UTF-32 holding a surrogate
        ]
        for bytes in samples {
            let text = TextDecoding.decode(Data(bytes))
            #expect(text.unicodeScalars.first != "\u{FEFF}", "\(bytes)")
            #expect(bytes.count < 4 || !text.isEmpty, "\(bytes)")
        }
    }

    @Test func randomBytesNeverStopDecodingAndNeverLeaveAByteOrderMarkInFront() {
        var generator = SystemRandomNumberGenerator()
        let marks: [[UInt8]] = [[], [0xEF, 0xBB, 0xBF], [0xFF, 0xFE], [0xFE, 0xFF], [0xFF, 0xFE, 0x00, 0x00], [0x00, 0x00, 0xFE, 0xFF]]
        for round in 0..<600 {
            let length = Int.random(in: 0...64, using: &generator)
            let body = (0..<length).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
            let bytes = marks[round % marks.count] + body
            let text = TextDecoding.decode(Data(bytes))
            #expect(text.unicodeScalars.first != "\u{FEFF}", "\(bytes)")
        }
    }

    @Test func damagedUTF8BehindAByteOrderMarkIsStillReadAsUTF8() {
        let result = TextDecoding.decodeWithEncoding(Data([0xEF, 0xBB, 0xBF]) + Data("Caf".utf8) + Data([0xFF]) + Data("é.mov".utf8))
        #expect(result.text == "Caf\u{FFFD}é.mov")
        #expect(result.encoding == .utf8WithByteOrderMark)
    }

    @Test func aUTF16FileCutInTheMiddleOfACharacterEndsInAReplacementCharacter() {
        #expect(TextDecoding.decode(Data([0xFF, 0xFE, 0x41, 0x00, 0x42])) == "A\u{FFFD}")
        #expect(TextDecoding.decode(Data([0xFE, 0xFF, 0x00, 0x41, 0x00])) == "A\u{FFFD}")
    }

    // MARK: Files

    @Test func aFileIsRead() throws {
        let tree = try TempTree()
        let file = try tree.file("cut.edl", data: #require("* SOURCE FILE: Café.mov\r\n".data(using: .macOSRoman)))
        #expect(try TextDecoding.read(file) == "* SOURCE FILE: Café.mov\r\n")
    }

    @Test func aMissingFileThrowsTheUnderlyingError() throws {
        let tree = try TempTree()
        #expect(throws: CocoaError.self) {
            try TextDecoding.read(tree.url("missing.edl"))
        }
    }

    @Test func aFolderInPlaceOfAFileThrows() throws {
        let tree = try TempTree()
        let folder = try tree.folder("not-a-file")
        #expect(throws: (any Error).self) {
            try TextDecoding.read(folder)
        }
    }

    // MARK: Names for the debug log

    @Test func encodingsAreNamedAsThePythonToolNamesThem() {
        #expect(TextDecoding.Encoding.utf8.name == "utf-8")
        #expect(TextDecoding.Encoding.utf8WithByteOrderMark.name == "UTF-8-SIG")
        #expect(TextDecoding.Encoding.utf16LittleEndian.name == "UTF-16")
        #expect(TextDecoding.Encoding.utf16BigEndian.name == "UTF-16")
        #expect(TextDecoding.Encoding.utf32LittleEndian.name == "UTF-32")
        #expect(TextDecoding.Encoding.utf32BigEndian.name == "UTF-32")
        #expect(TextDecoding.Encoding.windows1252.name == "Windows-1252")
        #expect(TextDecoding.Encoding.macOSRoman.name == "MacRoman")
    }
}
