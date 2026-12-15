import CopyFileListKit
import Testing

@Suite struct LookAlikeTests {
    @Test func zeroAndLetterOCompareEqual() {
        #expect(LookAlike.key("230915_TO1.WAV") == LookAlike.key("230915_T01.WAV"))
    }

    @Test func oneAndTheLettersThatLookLikeItCompareEqual() {
        let key = LookAlike.key("MVI_0011_S5B8.MXF")
        #expect(LookAlike.key("MVI_001I_S5B8.MXF") == key)
        #expect(LookAlike.key("MVI_001l_S5B8.MXF") == key)
        #expect(LookAlike.key("MVI_001L_S5B8.MXF") == key)
    }

    @Test func aVerticalBarCountsAsOne() {
        // Apple's text recognition sometimes reads a lower-case L as a bar
        #expect(LookAlike.key("MVI_001|_S5B8.MXF") == LookAlike.key("MVI_001l_S5B8.MXF"))
    }

    @Test func caseAndSpacesAreIgnored() {
        #expect(LookAlike.key("Interview Cam B.MP4") == "1NTERV1EWCAMB.MP4")
        #expect(LookAlike.key("  a001_c002.mov ") == LookAlike.key("A001_C002.MOV"))
    }

    @Test func otherCharactersStillTellNamesApart() {
        #expect(LookAlike.key("A001_C002.mov") != LookAlike.key("A001_C003.mov"))
        #expect(LookAlike.key("A001_C002.mov") != LookAlike.key("A001_C002.mxf"))
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameKeysAsThePythonTool() throws {
        let names = ["MVI_0O1l_S5B8.MXF", "Interview Cam B.MP4", "230915_TO1.WAV", "scene12_take03_camA.r3d",
                     "IMG_1I0O.dng", "DRUMS Tr 12.wav", "plain", "LILO_OIL.txt"]
        let expected = try PythonReference.json([String].self, """
            import json
            from burnin_ocr.cleanup import lookalike_key
            print(json.dumps([lookalike_key(name) for name in sys.argv[1:]]))
            """, arguments: names)
        #expect(names.map(LookAlike.key) == expected)
    }
}
