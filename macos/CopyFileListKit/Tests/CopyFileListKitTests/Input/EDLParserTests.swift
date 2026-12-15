import CopyFileListKit
import Foundation
import Testing

/// The text the Python tool gives for an EDL with no source fields (copy_file_list.py, line 327),
/// less the "Error: " it starts with. The run puts that in front of every error it logs, so the
/// Python tool's own log says "Error: Error: EDL file ...".
private let noFieldsMessage = "EDL file does not contain any SOURCE FILE or FROM/TO CLIP NAME fields\n"
    + "This EDL appears to be invalid or incomplete. Processing aborted."

private let avidEDL = """
    TITLE: REEL 1 v3
    FCM: NON-DROP FRAME
    001  A001C002 V     C        01:00:10:00 01:00:15:00 01:00:00:00 01:00:05:00
    * FROM CLIP NAME: A001_C002
    * SOURCE FILE: B001_C001_0101CD.MXF
    002  B001C001 V     C        02:10:00:00 02:10:04:00 01:00:05:00 01:00:09:00
    * FROM CLIP NAME: B001_C001
    * SOURCE FILE: A001_C002_0101AB.MXF
    003  A001C002 A     C        01:00:10:00 01:00:15:00 01:00:09:00 01:00:14:00
    * SOURCE FILE: A001_C002_0101AB.MXF

    """

private let premiereEDL = """
    TITLE: Sequence 01
    FCM: NON-DROP FRAME

    001  AX       V     C        00:00:00:00 00:00:05:00 00:00:00:00 00:00:05:00
    * FROM CLIP NAME: B001_C001.mov

    002  AX       V     D    024 00:00:05:00 00:00:10:00 00:00:05:00 00:00:10:00
    * FROM CLIP NAME: B001_C001.mov
    * TO CLIP NAME: A001_C002.mov

    """

/// The names as lists of code points, for when Swift's own comparison would call two spellings equal.
private func codePoints(_ names: [String]) -> [[UInt32]] {
    names.map { $0.unicodeScalars.map(\.value) }
}

@Suite struct EDLParserTests {
    // MARK: The two kinds of EDL

    @Test func anAvidEDLGivesItsSourceFileNames() throws {
        let result = try EDLParser.parse(avidEDL)
        #expect(result.format == .avid)
        #expect(result.fieldLineCount == 3)
        #expect(result.names == ["A001_C002_0101AB.MXF", "B001_C001_0101CD.MXF"])
    }

    @Test func aPremiereProEDLGivesItsFromAndToClipNames() throws {
        let result = try EDLParser.parse(premiereEDL)
        #expect(result.format == .premiere)
        #expect(result.fieldLineCount == 3)
        #expect(result.names == ["A001_C002.mov", "B001_C001.mov"])
    }

    @Test func aResolveEDLIsReadByItsClipNamesAndCalledPremierePro() throws {
        let resolveEDL = """
            TITLE: Timeline 1
            FCM: NON-DROP FRAME

            001  AX       V     C        01:00:00:00 01:00:04:12 01:00:00:00 01:00:04:12
            * FROM CLIP NAME: A003_C010_0612XY.mov

            002  AX       V     C        00:59:58:00 01:00:02:00 01:00:04:12 01:00:08:12
            * FROM CLIP NAME: Interview Cam B.mp4

            """
        let result = try EDLParser.parse(resolveEDL)
        #expect(result.format == .premiere)
        #expect(result.names == ["A003_C010_0612XY.mov", "Interview Cam B.mp4"])
    }

    @Test func sourceFileLinesWinWhenBothKindsArePresent() throws {
        // An Avid EDL carries clip names as well, and those are bin names, not file names
        let result = try EDLParser.parse("""
            * FROM CLIP NAME: clip name one
            * SOURCE FILE: A001.MXF
            * TO CLIP NAME: clip name two
            * FROM CLIP NAME: clip name three
            """)
        #expect(result.format == .avid)
        #expect(result.fieldLineCount == 1)
        #expect(result.names == ["A001.MXF"])
    }

    @Test func anEmptySourceFileLineStillMakesItAnAvidEDL() throws {
        // Python picks the kind of field before it looks at the values
        let result = try EDLParser.parse("* SOURCE FILE:\n* FROM CLIP NAME: B001.mov\n")
        #expect(result.format == .avid)
        #expect(result.fieldLineCount == 1)
        #expect(result.names == [])
    }

    @Test func theFormatsCarryTheirShortNamesAndTheNamesUsedInTheLog() {
        #expect(EDLParser.Format.avid.rawValue == "Avid")
        #expect(EDLParser.Format.premiere.rawValue == "Premiere Pro")
        #expect(EDLParser.Format.avid.logName == "Avid Media Composer")
        #expect(EDLParser.Format.premiere.logName == "Premiere Pro")
        #expect(EDLParser.Format.avid.fieldName == "SOURCE FILE")
        #expect(EDLParser.Format.premiere.fieldName == "FROM/TO CLIP NAME")
    }

    // MARK: Which lines count

    @Test func lowerCaseKeywordsAreNotRecognised() {
        #expect(throws: EDLParser.ParseError.noSourceFields) {
            try EDLParser.parse("* source file: a.mov\n* Source File: b.mov\n* From Clip Name: c.mov\n* to clip name: d.mov\n")
        }
    }

    @Test func spacesAndTabsAreAllowedBeforeAndAfterTheStar() throws {
        let result = try EDLParser.parse("""
            *SOURCE FILE:a.mov
              * SOURCE FILE: b.mov
            \t*\t \tSOURCE FILE:\t \tc.mov
            *   SOURCE FILE:     d.mov
            """)
        #expect(result.fieldLineCount == 4)
        #expect(result.names == ["a.mov", "b.mov", "c.mov", "d.mov"])
    }

    @Test func theKeywordMustComeStraightAfterTheStarAndBeSpelledExactly() throws {
        let result = try EDLParser.parse("""
            * SOURCE FILE: kept.mov
            SOURCE FILE: no star.mov
            ** SOURCE FILE: two stars.mov
            * NOTE SOURCE FILE: other words first.mov
            x * SOURCE FILE: text before the star.mov
            * SOURCE  FILE: two spaces.mov
            * SOURCE FILE : space before the colon.mov
            * SOURCE FILE no colon.mov
            * COMMENT: * SOURCE FILE: inside another comment.mov
            """)
        #expect(result.fieldLineCount == 1)
        #expect(result.names == ["kept.mov"])
    }

    @Test func bothClipNameKeywordsMustBeSpelledExactly() throws {
        let result = try EDLParser.parse("""
            * FROM CLIP NAME: from.mov
            * TO CLIP NAME: to.mov
            * CLIP NAME: neither.mov
            * FROM CLIP NAME from no colon.mov
            * FROM  CLIP NAME: two spaces.mov
            * KEY CLIP NAME: key.mov
            """)
        #expect(result.fieldLineCount == 2)
        #expect(result.names == ["from.mov", "to.mov"])
    }

    @Test func eventLinesTitlesAndOtherCommentsAreIgnored() throws {
        let result = try EDLParser.parse("""
            TITLE: SOURCE FILE: not a comment
            FCM: DROP FRAME
            001  A001.MXF V     C        01:00:10:00 01:00:15:00 01:00:00:00 01:00:05:00
            * LOC: 01:00:02:00 RED     marker
            * ASC_SOP (1.0 1.0 1.0)(0.0 0.0 0.0)(1.0 1.0 1.0)
            * SOURCE FILE: A001.MXF
            M2   A001       024.0                01:00:10:00
            """)
        #expect(result.names == ["A001.MXF"])
    }

    // MARK: The value

    @Test func windowsLineEndingsAndTrailingSpacesAndTabsAreTrimmed() throws {
        let result = try EDLParser.parse("* SOURCE FILE: a.mov\r\n* SOURCE FILE: b.mov  \t \r\n* SOURCE FILE:\tc.mov\t\r\n")
        #expect(codePoints(result.names) == codePoints(["a.mov", "b.mov", "c.mov"]))
    }

    @Test func loneCarriageReturnsEndALine() throws {
        // Python opens the EDL as text, which turns CR and CRLF into LF before the lines are matched
        let result = try EDLParser.parse("TITLE: OLD MAC\r* SOURCE FILE: a.mov\r* SOURCE FILE: b.mov \r")
        #expect(result.fieldLineCount == 2)
        #expect(codePoints(result.names) == codePoints(["a.mov", "b.mov"]))
    }

    @Test func spacesInsideAValueAreKept() throws {
        #expect(try EDLParser.parse("* FROM CLIP NAME:   Interview Cam B  take 2.mp4  ").names == ["Interview Cam B  take 2.mp4"])
    }

    @Test func aValueIsUsedAsWrittenWithoutStrippingAPath() throws {
        let result = try EDLParser.parse("* SOURCE FILE: /Volumes/Media/Day 1/A001.MXF\n* SOURCE FILE: C:\\Media\\B001.MXF\n")
        #expect(result.names == ["/Volumes/Media/Day 1/A001.MXF", "C:\\Media\\B001.MXF"])
    }

    @Test func emptyValuesAreDropped() throws {
        let result = try EDLParser.parse("* SOURCE FILE:\n* SOURCE FILE:   \t \n* SOURCE FILE: a.mov\n* SOURCE FILE: \r\n")
        #expect(result.fieldLineCount == 4)
        #expect(result.names == ["a.mov"])
    }

    @Test func aByteOrderMarkBeforeTheFirstLineDoesNotHideIt() throws {
        #expect(try EDLParser.parse("\u{FEFF}* SOURCE FILE: a.mov\n").names == ["a.mov"])
    }

    // MARK: Generator clips

    @Test(arguments: ["Black Video", "Color Matte", "Bars and Tone", "HD Bars and Tone",
                      "Universal Counting Leader", "Transparent Video", "Adjustment Layer"])
    func aGeneratorNameIsDroppedInAnyCase(generator: String) throws {
        for spelling in [generator, generator.uppercased(), generator.lowercased()] {
            let result = try EDLParser.parse("* FROM CLIP NAME: \(spelling)\n* FROM CLIP NAME: real clip.mov\n")
            #expect(result.fieldLineCount == 2)
            #expect(result.names == ["real clip.mov"], "\(spelling)")
        }
    }

    @Test func aNameThatOnlyContainsAGeneratorNameIsKept() throws {
        let result = try EDLParser.parse("""
            * FROM CLIP NAME: Black Video.mov
            * FROM CLIP NAME: Black Video 2
            * FROM CLIP NAME: My Color Matte
            * FROM CLIP NAME: Black  Video
            """)
        #expect(result.names == ["Black  Video", "Black Video 2", "Black Video.mov", "My Color Matte"])
    }

    @Test func anEDLWhoseOnlyNamesAreGeneratorNamesGivesNoNamesAndNoError() throws {
        let result = try EDLParser.parse("* FROM CLIP NAME: Black Video\n* TO CLIP NAME: BARS AND TONE\n* FROM CLIP NAME: adjustment layer\n")
        #expect(result == EDLParser.Result(format: .premiere, fieldLineCount: 3, names: []))
    }

    // MARK: Once each, in Python's order

    @Test func aNameUsedManyTimesIsKeptOnce() throws {
        let result = try EDLParser.parse("* SOURCE FILE: b.mov\n* SOURCE FILE: a.mov\n* SOURCE FILE: b.mov\n* SOURCE FILE: b.mov \n")
        #expect(result.fieldLineCount == 4)
        #expect(result.names == ["a.mov", "b.mov"])
    }

    @Test func namesThatDifferInCaseAreDifferentNames() throws {
        #expect(try EDLParser.parse("* SOURCE FILE: clip.MOV\n* SOURCE FILE: CLIP.mov\n* SOURCE FILE: clip.mov\n").names
            == ["CLIP.mov", "clip.MOV", "clip.mov"])
    }

    @Test func namesAreSortedByCodePoint() throws {
        let result = try EDLParser.parse("""
            * SOURCE FILE: b.mov
            * SOURCE FILE: B.mov
            * SOURCE FILE: a.mov
            * SOURCE FILE: _x.mov
            * SOURCE FILE: Z.mov
            * SOURCE FILE: é.mov
            * SOURCE FILE: 10.mov
            * SOURCE FILE: 9.mov
            * SOURCE FILE: 🎬.mov
            * SOURCE FILE: \u{FF21}.mov
            """)
        #expect(result.names == ["10.mov", "9.mov", "B.mov", "Z.mov", "_x.mov", "a.mov", "b.mov", "é.mov", "\u{FF21}.mov", "🎬.mov"])
    }

    @Test func anAccentStoredAsASeparateMarkSortsByItsBaseLetterAsInPython() throws {
        // "e" followed by a combining accent starts with code point 0x65, so Python puts it before
        // "f". Swift's own ordering treats it as "é" and puts it after.
        let decomposed = "e\u{301}.mov"
        let result = try EDLParser.parse("* SOURCE FILE: f.mov\n* SOURCE FILE: \(decomposed)\n")
        #expect(codePoints(result.names) == codePoints([decomposed, "f.mov"]))
    }

    @Test func twoSpellingsOfOneAccentedNameAreBothKeptAsInPython() throws {
        // Python compares code points, so "é" as one character and as "e" plus an accent are two names
        let composed = "caf\u{E9}.mov", decomposed = "cafe\u{301}.mov"
        let result = try EDLParser.parse("* SOURCE FILE: \(composed)\n* SOURCE FILE: \(decomposed)\n* SOURCE FILE: \(composed)\n")
        #expect(codePoints(result.names) == codePoints([decomposed, composed]))
    }

    // MARK: No source fields

    @Test func anEDLWithNeitherKindOfLineThrowsWithThePythonMessage() {
        let edl = """
            TITLE: NO COMMENTS
            FCM: NON-DROP FRAME
            001  A001C002 V     C        01:00:10:00 01:00:15:00 01:00:00:00 01:00:05:00
            * LOC: 01:00:02:00 RED     marker
            """
        let error = #expect(throws: EDLParser.ParseError.self) {
            try EDLParser.parse(edl)
        }
        #expect(error == .noSourceFields)
        #expect(error?.errorDescription == noFieldsMessage)
        #expect(error?.localizedDescription == noFieldsMessage)
    }

    @Test func emptyTextThrowsTheSameError() {
        #expect(throws: EDLParser.ParseError.noSourceFields) { try EDLParser.parse("") }
        #expect(throws: EDLParser.ParseError.noSourceFields) { try EDLParser.parse("\n\r\n") }
    }

    // MARK: Files and the log

    @Test func parsingAFileWritesTheLinesThePythonToolWrites() throws {
        let tree = try TempTree()
        let names = ["G.MXF", "C.MXF", "A.MXF", "F.MXF", "B.MXF", "E.MXF", "D.MXF", "C.MXF"]
        let file = try tree.file("cut.edl", names.map { "* FROM CLIP NAME: bin name\n* SOURCE FILE: \($0)\n" }.joined())
        let log = RecordingLog()

        let result = try EDLParser.parse(fileAt: file, log: log)

        #expect(result == EDLParser.Result(format: .avid, fieldLineCount: 8, names: ["A.MXF", "B.MXF", "C.MXF", "D.MXF", "E.MXF", "F.MXF", "G.MXF"]))
        #expect(log.messages == [
            "Parsing EDL file: \(file.path)",
            "Detected Avid Media Composer EDL format",
            "Total SOURCE FILE lines found: 8",
            "Found 7 unique source files in EDL",
            "First 5 source files found in EDL:",
            "  1. A.MXF",
            "  2. B.MXF",
            "  3. C.MXF",
            "  4. D.MXF",
            "  5. E.MXF",
        ])
        #expect(log.fileOnlyMessages == [])
        #expect(log.missing == [])
        #expect(log.existing == [])
    }

    @Test func aPremiereProFileIsNamedAsSuchInTheLog() throws {
        let tree = try TempTree()
        let file = try tree.file("cut.edl", premiereEDL)
        let log = RecordingLog()

        _ = try EDLParser.parse(fileAt: file, log: log)

        #expect(log.consoleMessages == [
            "Parsing EDL file: \(file.path)",
            "Detected Premiere Pro EDL format",
            "Total FROM/TO CLIP NAME lines found: 3",
            "Found 2 unique source files in EDL",
            "First 5 source files found in EDL:",
            "  1. A001_C002.mov",
            "  2. B001_C001.mov",
        ])
    }

    @Test func noListOfFirstNamesIsWrittenWhenThereAreNoNames() throws {
        let tree = try TempTree()
        let file = try tree.file("cut.edl", "* FROM CLIP NAME: Black Video\n")
        let log = RecordingLog()

        let result = try EDLParser.parse(fileAt: file, log: log)

        #expect(result.names == [])
        #expect(log.messages == [
            "Parsing EDL file: \(file.path)",
            "Detected Premiere Pro EDL format",
            "Total FROM/TO CLIP NAME lines found: 1",
            "Found 0 unique source files in EDL",
        ])
    }

    @Test func theDebugLogNamesTheEncodingAndEveryValueInFileOrder() throws {
        let tree = try TempTree()
        let file = try tree.file("cut.edl", """
            * FROM CLIP NAME: b.mov
            * FROM CLIP NAME: Black Video
            * TO CLIP NAME:
            * FROM CLIP NAME: a.mov
            * FROM CLIP NAME: b.mov
            * TO CLIP NAME: BARS AND TONE
            """)
        let log = RecordingLog()

        _ = try EDLParser.parse(fileAt: file, log: log)

        #expect(log.debugMessages == [
            "Detected encoding for \(file.path): utf-8",
            "Found source file: b.mov",
            "Skipping generator clip: Black Video",
            "Found source file: a.mov",
            "Found source file: b.mov",
            "Skipping generator clip: BARS AND TONE",
        ])
    }

    @Test func aFileWithNoSourceFieldsThrowsAndLeavesTheErrorForTheCallerToReport() throws {
        // Python writes this error to the log three times on its way up. Here it is thrown once,
        // and whoever catches it reports it.
        let tree = try TempTree()
        let file = try tree.file("notes.edl", "TITLE: NOTHING HERE\n* LOC: 01:00:02:00 RED marker\n")
        let log = RecordingLog()

        let error = #expect(throws: EDLParser.ParseError.self) {
            try EDLParser.parse(fileAt: file, log: log)
        }

        #expect(error?.errorDescription == noFieldsMessage)
        #expect(log.messages == ["Parsing EDL file: \(file.path)"])
    }

    @Test func aFileThatCannotBeReadThrowsTheUnderlyingError() throws {
        let tree = try TempTree()
        #expect(throws: CocoaError.self) {
            try EDLParser.parse(fileAt: tree.url("missing.edl"), log: NoLog())
        }
    }

    @Test func accentedNamesLateInAMacRomanEDLAreRead() throws {
        // More than 4,096 bytes of plain ASCII come first, which is all the Python tool looks at
        // before it picks an encoding
        let tree = try TempTree()
        let text = String(repeating: "* SOURCE FILE: A001_C002.MXF\r", count: 200)
            + "* SOURCE FILE: Entrevista_José_Peña.MXF\r* SOURCE FILE: Café_Müller.MXF\r"
        let file = try tree.file("cut.edl", data: #require(text.data(using: .macOSRoman)))
        let log = RecordingLog()

        let result = try EDLParser.parse(fileAt: file, log: log)

        #expect(result.fieldLineCount == 202)
        #expect(result.names == ["A001_C002.MXF", "Café_Müller.MXF", "Entrevista_José_Peña.MXF"])
        #expect(log.debugMessages.first == "Detected encoding for \(file.path): MacRoman")
    }

    @Test func aUTF16EDLIsRead() throws {
        let tree = try TempTree()
        let text = "\u{FEFF}TITLE: Séquence 01\r\n* FROM CLIP NAME: Café Müller.mov\r\n* TO CLIP NAME: 日本語.mov\r\n"
        let file = try tree.file("cut.edl", data: #require(text.data(using: .utf16LittleEndian)))

        let result = try EDLParser.parse(fileAt: file, log: NoLog())

        #expect(result == EDLParser.Result(format: .premiere, fieldLineCount: 2, names: ["Café Müller.mov", "日本語.mov"]))
    }

    // MARK: The same answers as the Python tool

    /// What the Python parser made of one EDL file.
    private struct PythonOutcome: Decodable {
        struct Line: Decodable { var message: String; var console: Bool }
        var names: [String]?
        var error: String?
        var log: [Line]
        var debug: [String]
    }

    /// Runs `EDLParser.parse_edl_file` on each file, keeping what it returned and what it logged.
    private func pythonOutcomes(for files: [URL]) throws -> [PythonOutcome] {
        try PythonReference.json([PythonOutcome].self, """
            import contextlib, json
            import copy_file_list

            outcomes = []
            # The parser prints a progress bar on standard output for longer EDLs
            with contextlib.redirect_stdout(sys.stderr):
                for path in sys.argv[1:]:
                    logger = copy_file_list.Logger(path + '.log', dry_run=True)
                    log, debug = [], []
                    logger.log = lambda message, console=True: log.append({'message': message, 'console': console})
                    logger.debug = debug.append
                    outcome = {'names': None, 'error': None}
                    try:
                        outcome['names'] = copy_file_list.EDLParser(logger).parse_edl_file(path)
                    except ValueError as error:
                        outcome['error'] = str(error)
                    outcome['log'] = log
                    outcome['debug'] = debug
                    outcomes.append(outcome)
            print(json.dumps(outcomes))
            """, arguments: files.map(\.path))
    }

    /// Sample EDLs in ASCII and UTF-8. Each UTF-8 sample has enough accented letters for the Python
    /// tool's encoding guess to settle on UTF-8, so the comparison is about parsing and not about
    /// the encoding guess, which the app does differently on purpose.
    private static let paritySamples: [(name: String, text: String)] = [
        ("avid", avidEDL),
        ("premiere", premiereEDL),
        ("both kinds", "* FROM CLIP NAME: bin name\n* SOURCE FILE: A001.MXF\n* TO CLIP NAME: other bin name\n"),
        ("empty source file line", "* SOURCE FILE:\n* FROM CLIP NAME: B001.mov\n"),
        ("generators only", "* FROM CLIP NAME: Black Video\n* TO CLIP NAME: BARS AND TONE\n* FROM CLIP NAME: adjustment layer\n"),
        ("generators mixed in", "* FROM CLIP NAME: Color Matte\n* FROM CLIP NAME: HD Bars And Tone\n* FROM CLIP NAME: clip.mov\n"
            + "* FROM CLIP NAME: UNIVERSAL COUNTING LEADER\n* TO CLIP NAME: transparent video\n* FROM CLIP NAME: Black Video 2\n"),
        ("windows line endings", "TITLE: PC\r\n* SOURCE FILE: b.mov  \t \r\n* SOURCE FILE:\ta.mov\t\r\n* SOURCE FILE: \r\n"),
        ("old mac line endings", "TITLE: OLD MAC\r* SOURCE FILE: b.mov\r* SOURCE FILE: a.mov \r"),
        ("mixed line endings", "* SOURCE FILE: c.mov\r\n* SOURCE FILE: b.mov\r* SOURCE FILE: a.mov\n\r\r\n* SOURCE FILE: d.mov"),
        ("spaces and tabs", "*SOURCE FILE:a.mov\n  * SOURCE FILE: b.mov\n\t*\t \tSOURCE FILE:\t \tc.mov\n*   SOURCE FILE:     d  e.mov   \n"),
        ("near misses", "* SOURCE FILE: kept.mov\nSOURCE FILE: a.mov\n** SOURCE FILE: b.mov\n* NOTE SOURCE FILE: c.mov\n"
            + "x * SOURCE FILE: d.mov\n* SOURCE  FILE: e.mov\n* SOURCE FILE : f.mov\n* COMMENT: * SOURCE FILE: g.mov\n* source file: h.mov\n"),
        ("clip name near misses", "* FROM CLIP NAME: from.mov\n* TO CLIP NAME: to.mov\n* CLIP NAME: a.mov\n* KEY CLIP NAME: b.mov\n* From Clip Name: c.mov\n"),
        ("lower case keywords", "* source file: a.mov\n* from clip name: b.mov\n"),
        ("no fields", "TITLE: NOTHING\nFCM: NON-DROP FRAME\n001  AX V C 00:00:00:00 00:00:05:00 00:00:00:00 00:00:05:00\n* LOC: 01:00:02:00 RED marker\n"),
        ("empty file", ""),
        ("sort order", "* SOURCE FILE: b.mov\n* SOURCE FILE: B.mov\n* SOURCE FILE: a.mov\n* SOURCE FILE: _x.mov\n* SOURCE FILE: Z.mov\n"
            + "* SOURCE FILE: 10.mov\n* SOURCE FILE: 9.mov\n* SOURCE FILE: a.mov\n* SOURCE FILE: clip.MOV\n* SOURCE FILE: CLIP.mov\n"),
        ("more than ten lines", (1...25).map { "* FROM CLIP NAME: clip_\(25 - $0).mov\n* TO CLIP NAME: clip_\($0 % 7).mov\n" }.joined()),
        ("paths", "* SOURCE FILE: /Volumes/Media/Day 1/A001.MXF\n* SOURCE FILE: C:\\Media\\B001.MXF\n* SOURCE FILE: (NULL)\n"),
        ("accented utf-8", "TITLE: Séquence 01\n* SOURCE FILE: Café_Müller_résumé.mov\n* SOURCE FILE: Señor_Nuñez_Día_1.mov\n"
            + "* SOURCE FILE: Ångström_Öl_Übung.mxf\n* SOURCE FILE: 日本語のクリップ.mov\n* SOURCE FILE: 🎬 take 1.mov\n* SOURCE FILE: Zebra.mov\n"),
        ("two spellings of an accent", "* SOURCE FILE: Café_Müller_résumé_Señor_Nuñez_Día.mov\n* SOURCE FILE: caf\u{E9}.mov\n"
            + "* SOURCE FILE: cafe\u{301}.mov\n* SOURCE FILE: caf\u{E9}.mov\n* SOURCE FILE: f.mov\n* SOURCE FILE: e\u{301}.mov\n"),
        ("odd spaces", "* SOURCE FILE: Café_Müller_résumé_Señor_Nuñez_Día.mov\n* SOURCE FILE: \u{A0}no-break spaces stay.mov\u{A0}\n"
            + "* SOURCE FILE: form feed stays.mov\u{0C}\n* SOURCE FILE: line\u{2028}separator stays.mov\n*\u{A0}SOURCE FILE: not matched.mov\n"),
        ("generator look-alikes", "* FROM CLIP NAME: Café_Müller_résumé_Señor_Nuñez_Día.mov\n* FROM CLIP NAME: Blac\u{212A} Video\n"
            + "* FROM CLIP NAME: Black\u{A0}Video\n* FROM CLIP NAME: BLACK VIDEO\n* FROM CLIP NAME: Bla\u{308}ck Video\n"),
    ]

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameNamesLogLinesAndErrorsAsThePythonParser() throws {
        let tree = try TempTree()
        let files = try Self.paritySamples.enumerated().map { index, sample in
            try tree.file("sample \(index).edl", sample.text)
        }
        let python = try pythonOutcomes(for: files)
        try #require(python.count == files.count)

        var successes = 0, failures = 0
        for (index, sample) in Self.paritySamples.enumerated() {
            let log = RecordingLog()
            let expected = python[index]
            do {
                let result = try EDLParser.parse(fileAt: files[index], log: log)
                successes += 1
                #expect(expected.error == nil, "\(sample.name): Python raised an error and Swift did not")
                #expect(codePoints(result.names) == codePoints(expected.names ?? []), "\(sample.name)")
                #expect(log.lines == expected.log.map { RecordingLog.Line(message: $0.message, console: $0.console) }, "\(sample.name)")
                // The encoding lines differ on purpose; the lines about each value must not
                let aboutValues: (String) -> Bool = { $0.hasPrefix("Found source file: ") || $0.hasPrefix("Skipping generator clip: ") }
                #expect(codePoints(log.debugMessages.filter(aboutValues)) == codePoints(expected.debug.filter(aboutValues)), "\(sample.name)")
                #expect(try codePoints(EDLParser.parse(sample.text).names) == codePoints(expected.names ?? []), "\(sample.name), parsed as text")
            } catch let error as EDLParser.ParseError {
                failures += 1
                #expect(expected.names == nil, "\(sample.name): Swift threw and Python returned names")
                #expect("Error: " + (error.errorDescription ?? "") == expected.error, "\(sample.name)")
            }
        }
        // Guards against a sample set that only ever takes one path
        #expect(successes == 19)
        #expect(failures == 3)
    }
}
