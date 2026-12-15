import CopyFileListKit
import Foundation
import Testing

@Suite struct BurnInNameCleanupTests {
    // MARK: Ported from tests/test_burnin_rules.py

    @Test(arguments: ["01:00:09:00", "01;00;09;00", "00:00:09.609", "1:02:03:04"])
    func timecodesAreRecognised(text: String) {
        #expect(NameCleanup.isTimecode(text))
        #expect(NameCleanup.clean(text) == "")
    }

    @Test(arguments: ["A001_C002_0101AB.mov", "Interview Cam B.MP4", "230915_T01.WAV"])
    func namesAreKept(text: String) {
        #expect(!NameCleanup.isTimecode(text))
        #expect(NameCleanup.clean(text) == text)
    }

    @Test func cleaningDropsATimecodeSharingTheLineAndExtraSpaces() {
        #expect(NameCleanup.clean("  A001_C002.mov   01:00:09:00 ") == "A001_C002.mov")
        #expect(NameCleanup.clean("ab") == "")
        #expect(NameCleanup.clean("--:--") == "")
    }

    @Test func lookAlikeKeyFoldsWhatTextRecognitionConfuses() {
        #expect(LookAlike.key("MVI_0O1l_S5B8.MXF") == LookAlike.key("mvi_OO1I_S5B8.mxf"))
        #expect(LookAlike.key("Interview Cam B.MP4") == LookAlike.key("Interview CamB.MP4"))
        #expect(LookAlike.key("A001_C002.mov") != LookAlike.key("A001_C003.mov"))
    }

    // MARK: More of the same rules

    @Test func timecodeSplitAcrossWordsIsStillATimecode() {
        // Text recognition sometimes puts a space inside a timecode
        #expect(NameCleanup.isTimecode("01:00: 09:00"))
        #expect(NameCleanup.clean("01:00: 09:00") == "")
    }

    @Test func shortestNameHasThreeCharacters() {
        #expect(NameCleanup.minimumNameLength == 3)
        #expect(NameCleanup.clean("abc") == "abc")
        #expect(NameCleanup.clean("a b") == "a b")
        #expect(NameCleanup.clean("a  b") == "a b")
    }

    // MARK: Compared with the Python tool

    private static let texts: [String] = [
        "01:00:09:00", "01;00;09;00", "00:00:09.609", "1:02:03:04", "01:00:09,00", "01:00:09:000", "01:00:09:0000",
        "01:00:09:0", "001:00:09:00", "01:00:09", "01:00:9:00", "01,00:09:00", "01:00:09:00\n", "01:00:09:00\n\n",
        "01:00:09:00\r", " 01:00:09:00", "0 1 : 0 0 : 0 9 : 0 0", "01:00:09:00 A", "01.00.09.00", "1.2.3.4",
        "\u{0660}\u{0661}:\u{0660}\u{0660}:\u{0660}\u{0669}:\u{0660}\u{0660}", "01:00:09:00x", "x01:00:09:00",
        "01:00\t:09:00", "01:00:09:\u{00B2}\u{00B2}", "A001_C002_0101AB.mov", "Interview Cam B.MP4", "230915_T01.WAV",
        "  A001_C002.mov   01:00:09:00 ", "ab", "abc", "a b", "a  b", "--:--", "---", "...", "_._", "a--", "1--",
        "\u{00B2}--", "\u{00BD}--", "\u{2167}--", "\u{0301}--", "é--", "e\u{0301}-", "\u{4E2D}\u{6587}\u{540D}",
        "", " ", "\t\n", "01:00: 09:00", "01:00:09:00 01:00:09:01", "A001 01:00:09:00 C002", "A001\u{00A0}C002",
        "A001\u{001F}C002", "A001\u{200B}C002", "A001\u{2003}C002.mov", "A001\u{0085}C002", "\u{FEFF}A001",
        "A001\u{3000}C002", "a\u{001C}b\u{001D}c\u{001E}d", "-- 01:00:09:00 --", "ab 01:00:09:00", "IMG_1100.dng",
        "MVI_0O1l_S5B8.MXF", "DRUMS Tr 12.wav", "12", "123", "1 2", "00:00:09.60", "0:00:09.609", "00:00:09.6090",
    ]

    @Test(.enabled(if: PythonReference.isAvailable))
    func recognisesTimecodesAsThePythonToolDoes() async throws {
        let expected: [Bool] = try await BurnInPython.json("""
            from burnin_ocr.cleanup import is_timecode
            print(json.dumps([is_timecode(text) for text in json.load(sys.stdin)]))
            """, input: Self.texts)

        for (text, expected) in zip(Self.texts, expected) {
            #expect(NameCleanup.isTimecode(text) == expected, "\(String(reflecting: text))")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func cleansTextAsThePythonToolDoes() async throws {
        let expected: [String] = try await BurnInPython.json("""
            from burnin_ocr.cleanup import clean_text
            print(json.dumps([clean_text(text) for text in json.load(sys.stdin)]))
            """, input: Self.texts)

        for (text, expected) in zip(Self.texts, expected) {
            let cleaned = NameCleanup.clean(text)
            // Compared code point by code point, since Swift calls differently composed text equal
            #expect(Array(cleaned.unicodeScalars) == Array(expected.unicodeScalars), "\(String(reflecting: text))")
        }
    }
}

@Suite struct BurnInTimecodeTests {
    // Ported from tests/test_burnin_rules.py
    @Test func frameNumbersBecomeTimecodes() {
        #expect(Timecode.string(frame: 0, frameRate: 24.0) == "00:00:00:00")
        #expect(Timecode.string(frame: 24 * 3661 + 5, frameRate: 23.976) == "01:01:01:05")
    }

    @Test func videoWithNoKnownFrameRateCountsWholeSeconds() {
        // A frame rate of zero stands for "not known"; the Python tool then counts one frame a second
        #expect(Timecode.string(frame: 75, frameRate: 0) == "00:01:15:00")
    }

    @Test func hoursRunPastTwoDigits() {
        #expect(Timecode.string(frame: 25 * 3600 * 123 + 7, frameRate: 25) == "123:00:00:07")
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameTimecodesAsThePythonTool() async throws {
        let rates: [Double] = [24, 23.976, 25, 29.97, 30, 50, 59.94, 60, 0, 0.4, 0.5, 1.5, 2.5, 3.5, 12.5, 119.88, 1000]
        let frames = [0, 1, 23, 24, 25, 29, 30, 100, 1439, 1440, 86399, 86400, 87845, 2_591_999, 2_592_000, 9_000_000, -1, -25]
        var cases: [[String]] = []
        for rate in rates {
            for frame in frames { cases.append([String(frame), BurnInPython.bits(rate)]) }
        }
        let expected: [String] = try await BurnInPython.json("""
            from burnin_ocr.video import frame_to_timecode
            print(json.dumps([frame_to_timecode(int(frame), unbits(rate)) for frame, rate in json.load(sys.stdin)]))
            """, input: cases)

        for (entry, expected) in zip(cases, expected) {
            let rate = BurnInPython.number(entry[1])
            #expect(Timecode.string(frame: Int(entry[0])!, frameRate: rate) == expected, "frame \(entry[0]) at \(rate)")
        }
    }
}
