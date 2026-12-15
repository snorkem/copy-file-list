import CopyFileListKit
import Foundation
import Testing

@Suite struct NameListTests {
    // MARK: The rule for one line

    @Test func theHeadingsOfAMissingListAreNotNames() {
        // The list of names one run did not find is what the next run often looks for
        let text = """
            === Missing Files Log ===
            === First Session: 20261215_104207 ===
            A001_C002


            === Missing Files Log ===
            === Session: 20261215_113000 ===
            A001_C003.mov
            === Existing Files Log ===
            === not a heading ===
            """
        #expect(NameList.parse(text) == ["A001_C002", "A001_C003.mov", "=== not a heading ==="])
    }

    @Test func spacesAndTabsAroundANameAreRemoved() {
        #expect(NameList.parse("  A001_C002.mov  \n\tB001_C001.mxf\t \n") == ["A001_C002.mov", "B001_C001.mxf"])
    }

    @Test func spacesInsideANameAreKept() {
        #expect(NameList.parse("  Interview Cam B.mp4 \n") == ["Interview Cam B.mp4"])
    }

    @Test func blankLinesAreDropped() {
        #expect(NameList.parse("\nA.mov\n\n   \n\t\nB.mov\n\n") == ["A.mov", "B.mov"])
    }

    @Test func linesThatStartWithAHashAreDropped() {
        #expect(NameList.parse("# day one\nA.mov\n#B.mov\nC.mov\n") == ["A.mov", "C.mov"])
    }

    @Test func aHashAfterLeadingSpacesStillMarksAComment() {
        #expect(NameList.parse("A.mov\n   # indented note\n\t#tabbed note\nB.mov") == ["A.mov", "B.mov"])
    }

    @Test func aNameWithAHashAfterOtherTextIsKeptWhole() {
        #expect(NameList.parse("take#1.mov\nA.mov # best take\n") == ["take#1.mov", "A.mov # best take"])
    }

    @Test func orderAndRepeatsAreKept() {
        #expect(NameList.parse("b.mov\na.mov\nb.mov\nB.mov\n") == ["b.mov", "a.mov", "b.mov", "B.mov"])
    }

    @Test func emptyTextGivesNoNames() {
        #expect(NameList.parse("") == [])
        #expect(NameList.parse("\n\n") == [])
        #expect(NameList.parse("# only a comment") == [])
    }

    // MARK: Line endings

    @Test func theLastLineNeedsNoLineEnding() {
        #expect(NameList.parse("A.mov\nB.mov") == ["A.mov", "B.mov"])
    }

    @Test func windowsLineEndingsEndALine() {
        #expect(NameList.parse("A.mov\r\nB.mov\r\n\r\n# note\r\nC.mov\r\n") == ["A.mov", "B.mov", "C.mov"])
    }

    @Test func loneCarriageReturnsEndALine() {
        #expect(NameList.parse("A.mov\rB.mov\r\r# note\rC.mov\r") == ["A.mov", "B.mov", "C.mov"])
    }

    @Test func mixedLineEndingsEndALine() {
        #expect(NameList.parse("A.mov\r\nB.mov\rC.mov\nD.mov") == ["A.mov", "B.mov", "C.mov", "D.mov"])
    }

    @Test func otherSeparatorsInsideALineDoNotSplitIt() {
        // Python's file reading ends a line at LF, CR and CRLF only, so these stay inside the name
        #expect(NameList.parse("A\u{2028}B.mov\nC\u{0C}D.mov\nE\u{85}F.mov\n") == ["A\u{2028}B.mov", "C\u{0C}D.mov", "E\u{85}F.mov"])
    }

    @Test func aNoBreakSpaceAroundANameIsRemoved() {
        #expect(NameList.parse("\u{A0}A.mov\u{A0}\n\u{3000}B.mov\u{2003}\n") == ["A.mov", "B.mov"])
    }

    // MARK: Byte order mark

    @Test func aByteOrderMarkBeforeTheFirstNameIsRemoved() {
        #expect(NameList.parse("\u{FEFF}A001_C002.mov\nB001_C001.mov\n") == ["A001_C002.mov", "B001_C001.mov"])
    }

    @Test func aByteOrderMarkBeforeAFirstCommentLeavesItAComment() {
        #expect(NameList.parse("\u{FEFF}# pulled 14 Dec\nA.mov\n") == ["A.mov"])
    }

    // MARK: Files

    @Test func aListFileIsLoaded() throws {
        let tree = try TempTree()
        let list = try tree.file("pull.txt", "# pull list\nA001_C002.mov\n\n  Señor Nuñez.mov  \n")
        #expect(try NameList.load(list) == ["A001_C002.mov", "Señor Nuñez.mov"])
    }

    @Test func aListSavedAsUTF8WithAByteOrderMarkKeepsItsFirstNameClean() throws {
        let tree = try TempTree()
        let list = try tree.file("pull.txt", data: Data([0xEF, 0xBB, 0xBF]) + Data("A001_C002.mov\r\nB001_C001.mov\r\n".utf8))
        let names = try NameList.load(list)
        #expect(names == ["A001_C002.mov", "B001_C001.mov"])
        #expect(names.first?.unicodeScalars.first == "A")
    }

    @Test func aListSavedAsUTF16IsLoaded() throws {
        let tree = try TempTree()
        let text = "\u{FEFF}# from Windows\r\nCafé Müller.mov\r\nB001_C001.mov\r\n"
        let list = try tree.file("pull.txt", data: #require(text.data(using: .utf16LittleEndian)))
        #expect(try NameList.load(list) == ["Café Müller.mov", "B001_C001.mov"])
    }

    @Test func aListThatCannotBeReadThrows() throws {
        let tree = try TempTree()
        #expect(throws: (any Error).self) {
            try NameList.load(tree.url("no-such-list.txt"))
        }
    }

    // MARK: The same answers as the Python tool

    @Test(.enabled(if: PythonReference.isAvailable))
    func givesTheSameNamesAsThePythonFileListAndExcludeLoaders() throws {
        let tree = try TempTree()
        let text = "# pull list\r\nA001_C002.mov\r\n\r\n  B001 C001.mxf\t\n#skip.mov\n   # indented\ntake#1.wav\nA001_C002.mov\rold mac line.mov\rCafé Müller.mov\n\u{A0}padded.mov\u{3000}\nlast line without ending"
        let list = try tree.file("list.txt", text)

        struct Loaded: Decodable { var fileList: [String]; var excludeList: [String] }
        let python = try PythonReference.json(Loaded.self, """
            import contextlib, json, types
            import copy_file_list
            with contextlib.redirect_stdout(sys.stderr):
                logger = copy_file_list.Logger(sys.argv[1] + '.log', dry_run=True)
                files = copy_file_list.FileProcessor._load_file_list(
                    types.SimpleNamespace(file_list=sys.argv[1], burn_in_names=None, logger=logger))
                excludes = copy_file_list.FileProcessor._load_exclude_patterns(
                    types.SimpleNamespace(exclude_file=sys.argv[1], logger=logger))
            print(json.dumps({'fileList': files, 'excludeList': excludes}))
            """, arguments: [list.path])

        let swift = try NameList.load(list)
        #expect(swift == python.fileList)
        #expect(swift == python.excludeList)
        #expect(swift.count == 8)
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func trimsExactlyTheCharactersPythonTreatsAsSpace() throws {
        // One line for every Unicode character, with that character on both sides of a marker.
        // The marker comes back alone only when the character is trimmed. LF and CR are left out
        // because they end the line instead.
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16_000_000)
        for value in UInt32(0)...0x10FFFF {
            guard let scalar = Unicode.Scalar(value), scalar != "\n", scalar != "\r" else { continue }
            UTF8.encode(scalar) { bytes.append($0) }
            bytes.append(contentsOf: "x\(String(value, radix: 16))".utf8)
            UTF8.encode(scalar) { bytes.append($0) }
            bytes.append(UInt8(ascii: "\n"))
        }
        let trimmedInSwift = NameList.parse(String(decoding: bytes, as: UTF8.self)).compactMap { name -> UInt32? in
            let scalars = name.unicodeScalars
            guard scalars.first == "x", scalars.allSatisfy(\.isASCII) else { return nil }
            return UInt32(String(scalars.dropFirst()), radix: 16)
        }

        let trimmedInPython = try PythonReference.json([UInt32].self, """
            import json
            trimmed = [c for c in range(0x110000)
                       if not 0xD800 <= c <= 0xDFFF and c not in (10, 13)
                       and (chr(c) + 'x' + chr(c)).strip() == 'x']
            print(json.dumps(trimmed))
            """)

        let onlyInSwift = Set(trimmedInSwift).subtracting(trimmedInPython).sorted().map { String($0, radix: 16) }
        let onlyInPython = Set(trimmedInPython).subtracting(trimmedInSwift).sorted().map { String($0, radix: 16) }
        #expect(onlyInSwift == [])
        #expect(onlyInPython == [])
        #expect(trimmedInPython.count == 27)
    }
}
