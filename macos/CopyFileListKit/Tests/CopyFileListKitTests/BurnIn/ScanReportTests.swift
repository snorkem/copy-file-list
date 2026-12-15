import CopyFileListKit
import Foundation
import Testing

/// The files a scan writes: the names as a file list, and a report of every name read.
@Suite struct BurnInScanReportTests {
    private func sighting(_ name: String, _ boxIndex: Int, _ firstFrame: Int, _ framesSeen: Int, _ reads: Int,
                          _ confidence: Double) -> Sighting {
        Sighting(name: name, boxIndex: boxIndex, firstFrame: firstFrame, framesSeen: framesSeen, reads: reads, confidence: confidence)
    }

    private func makeResult(_ sightings: [Sighting], rejected: [Sighting] = [], videoPath: String = "/media/reference.mov",
                            frameRate: Double = 24) -> ScanResult {
        var result = ScanResult(videoPath: videoPath, boxes: [Box(x: 0, y: 0, width: 0.5, height: 0.1)], autoDetected: [],
                                frameRate: frameRate, frameCount: 480, readCount: 60, elapsed: 3.2)
        result.addSightings(accepted: sightings, rejected: rejected)
        result.mergeVariants()
        return result
    }

    private func text(of file: URL) throws -> String {
        String(decoding: try Data(contentsOf: file), as: UTF8.self)
    }

    @Test func reviewedNamesAreWrittenAsThePythonWindowWritesThem() throws {
        let folder = try TempTree()
        let file = folder.url("pull.log.burnin.reviewed.txt")
        try ScanReport.writeReviewedNames(["B002_C001.mov", "A001 C002.mov"], videoPath: "/media/reference.mov", to: file)

        #expect(try text(of: file) == "# Names read from the burn-in of: /media/reference.mov (reviewed)\nB002_C001.mov\nA001 C002.mov\n")
        #expect(try NameList.load(file) == ["B002_C001.mov", "A001 C002.mov"])
    }

    // MARK: Ported from tests/test_burnin_rules.py

    @Test func namesFileReadsBackAsAFileList() throws {
        let result = makeResult([sighting("B002_C001.mov", 1, 48, 48, 6, 0.99), sighting("A001_C002.mov", 1, 0, 48, 6, 0.99)])
        let folder = try TempTree()
        let namesFile = folder.url("names.txt")

        try ScanReport.writeNames(result, to: namesFile)

        let lines = try text(of: namesFile).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first?.hasPrefix("#") == true)
        #expect(lines.first?.contains("/media/reference.mov") == true)
        #expect(Array(lines.dropFirst()) == ["A001_C002.mov", "B002_C001.mov", ""])
    }

    @Test func reportListsEveryNameWithItsStatus() throws {
        let result = makeResult([sighting("SND_0O18.BWF", 1, 100, 40, 8, 0.97), sighting("SND_0018.BWF", 1, 106, 7, 3, 0.95)],
                                rejected: [sighting("5ND_OO1B", 2, 30, 1, 1, 0.41)])
        let folder = try TempTree()
        let reportFile = folder.url("report.csv")

        try ScanReport.writeReport(result, to: reportFile)

        let rows = try ScanReport.readReport(reportFile)
        #expect(rows.map { [$0["Name"], $0["Box"], $0["Status"]] } == [
            ["5ND_OO1B", "2", "rejected: not read consistently"],
            ["SND_0O18.BWF", "1", "accepted"],
            ["SND_0018.BWF", "1", "merged into SND_0O18.BWF"],
        ])
        #expect(rows[1]["First Seen"] == "00:00:04:04")
        #expect(rows[1]["Frames Seen"] == "40")
    }

    // MARK: More of the same rules

    @Test func namesFileIsAHeaderLineThenOneNameALine() throws {
        let result = makeResult([sighting("B002_C001.mov", 1, 48, 48, 6, 0.99), sighting("A001_C002.mov", 1, 0, 48, 6, 0.99)])
        let folder = try TempTree()

        try ScanReport.writeNames(result, to: folder.url("names.txt"))

        #expect(try text(of: folder.url("names.txt"))
                == "# Names read from the burn-in of: /media/reference.mov\nA001_C002.mov\nB002_C001.mov\n")
    }

    @Test func reportIsCommaSeparatedWithALineForEachRead() throws {
        let result = makeResult([sighting("SND_0O18.BWF", 1, 100, 40, 8, 0.97), sighting("SND_0018.BWF", 1, 106, 7, 3, 0.95)],
                                rejected: [sighting("5ND_OO1B", 2, 30, 1, 1, 0.41)])
        let folder = try TempTree()

        try ScanReport.writeReport(result, to: folder.url("report.csv"))

        #expect(ScanReport.columns == ["Name", "Box", "First Seen", "First Frame", "Frames Seen", "Reads", "Confidence", "Status"])
        #expect(try text(of: folder.url("report.csv")) == [
            "Name,Box,First Seen,First Frame,Frames Seen,Reads,Confidence,Status",
            "5ND_OO1B,2,00:00:01:06,30,1,1,0.41,rejected: not read consistently",
            "SND_0O18.BWF,1,00:00:04:04,100,40,8,0.97,accepted",
            "SND_0018.BWF,1,00:00:04:10,106,7,3,0.95,merged into SND_0O18.BWF",
            "",
        ].joined(separator: "\r\n"))
    }

    @Test func nameWithACommaOrAQuoteIsQuotedInTheReportAndReadsBackWhole() throws {
        let odd = "Take \"2\", final.mov"
        let result = makeResult([sighting(odd, 1, 0, 40, 8, 0.9), sighting("plain name.mov", 1, 50, 40, 8, 0.9)])
        let folder = try TempTree()
        let reportFile = folder.url("report.csv")

        try ScanReport.writeReport(result, to: reportFile)

        #expect(try text(of: reportFile).contains("\r\n\"Take \"\"2\"\", final.mov\",1,00:00:00:00,0,40,8,0.90,accepted\r\n"))
        // Spaces alone do not call for quotes
        #expect(try text(of: reportFile).contains("\r\nplain name.mov,1,"))
        #expect(try ScanReport.readReport(reportFile).map { $0["Name"] } == [odd, "plain name.mov"])
    }

    @Test func writingReplacesAFileAlreadyThere() throws {
        let folder = try TempTree()
        let namesFile = try folder.file("names.txt", String(repeating: "old contents\n", count: 50))
        let reportFile = try folder.file("report.csv", String(repeating: "old contents\n", count: 50))
        let result = makeResult([])

        try ScanReport.writeNames(result, to: namesFile)
        try ScanReport.writeReport(result, to: reportFile)

        #expect(try text(of: namesFile) == "# Names read from the burn-in of: /media/reference.mov\n")
        #expect(try text(of: reportFile) == "Name,Box,First Seen,First Frame,Frames Seen,Reads,Confidence,Status\r\n")
        #expect(try ScanReport.readReport(reportFile).isEmpty)
    }

    @Test func writingToAFolderThatDoesNotExistIsAnError() throws {
        let folder = try TempTree()

        #expect(throws: (any Error).self) { try ScanReport.writeNames(makeResult([]), to: folder.url("missing/names.txt")) }
        #expect(throws: (any Error).self) { try ScanReport.writeReport(makeResult([]), to: folder.url("missing/report.csv")) }
        #expect(throws: (any Error).self) { _ = try ScanReport.readReport(folder.url("missing/report.csv")) }
    }

    @Test func boxesAreDescribedOneALine() {
        var result = makeResult([])
        result.boxes = [Box(x: 0, y: 0, width: 0.5, height: 0.1), Box(x: 0.05, y: 0.8, width: 0.45, height: 0.125)]

        #expect(ScanReport.describeBoxes(result) == ["Box 1: 0.0000,0.0000,0.5000,0.1000", "Box 2: 0.0500,0.8000,0.4500,0.1250"])
    }

    @Test func boxesFoundAutomaticallyAreDescribedWithAnExampleOfTheirText() {
        var result = makeResult([])
        result.boxes = [Box(x: 0, y: 0, width: 0.5, height: 0.1), Box(x: 0.05, y: 0.8, width: 0.45, height: 0.125)]
        result.autoDetected = zip(result.boxes, ["A001_C001.mov", "230915_T01.WAV"]).map {
            DetectedField(box: $0, kind: .name, seenIn: 20, samples: 20, example: $1)
        }

        #expect(ScanReport.describeBoxes(result) == ["Box 1: 0.0000,0.0000,0.5000,0.1000 (auto-detected, e.g. A001_C001.mov)",
                                                     "Box 2: 0.0500,0.8000,0.4500,0.1250 (auto-detected, e.g. 230915_T01.WAV)"])
    }

    @Test func reportWithFewerOrMoreValuesOnALineThanColumnsStillReads() throws {
        let folder = try TempTree()
        let reportFile = try folder.file("report.csv", "Name,Box,Status\r\nA001.mov,1\r\n\r\nB002.mov,2,accepted,extra,more\r\n")

        let rows = try ScanReport.readReport(reportFile)

        // A missing value has no entry, values beyond the columns are dropped, and an empty line is not a row
        #expect(rows == [["Name": "A001.mov", "Box": "1"], ["Name": "B002.mov", "Box": "2", "Status": "accepted"]])
    }

    @Test func reportThatIsNotTextIsAnError() throws {
        let folder = try TempTree()
        let reportFile = try folder.file("report.csv", data: Data([0x4E, 0x61, 0x6D, 0x65, 0x0D, 0x0A, 0xFF, 0xFE, 0x41]))

        #expect(throws: (any Error).self) { _ = try ScanReport.readReport(reportFile) }
    }

    // MARK: Compared with the Python tool

    /// A scan result sent to Python, which builds its own `ScanResult` from it.
    private struct ResultCase: Encodable {
        var videoPath: String
        var boxes: [[String]]
        var autoDetected: [BurnInReplay.FieldAnswer]
        var frameRate: String
        var frameCount: Int
        var readCount: Int
        var elapsed: String
        var fieldsLeftOut: Int
        var accepted: [BurnInReplay.SightingAnswer]
        var merged: [BurnInReplay.MergedAnswer]
        var rejected: [BurnInReplay.SightingAnswer]

        init(_ result: ScanResult) {
            videoPath = result.videoPath
            boxes = result.boxes.map(BurnInReplay.bits)
            autoDetected = result.autoDetected.map(BurnInReplay.FieldAnswer.init)
            frameRate = BurnInPython.bits(result.frameRate)
            frameCount = result.frameCount
            readCount = result.readCount
            elapsed = BurnInPython.bits(result.elapsed)
            fieldsLeftOut = result.fieldsLeftOut
            accepted = result.accepted.map(BurnInReplay.SightingAnswer.init)
            merged = result.merged.map(BurnInReplay.MergedAnswer.init)
            rejected = result.rejected.map(BurnInReplay.SightingAnswer.init)
        }
    }

    /// What Python wrote for a result: both files as hex, the report read back, and the boxes described.
    private struct Written: Decodable {
        var names: String
        var report: String
        var rows: [[String: String]]
        var boxes: [String]
    }

    private static let writeEverything = BurnInReplay.records + #"""
        import tempfile
        from pathlib import Path
        from burnin_ocr import scanner

        def result_from(spec):
            result = scanner.ScanResult(spec['videoPath'], [Box(*map(unbits, box)) for box in spec['boxes']],
                                        [unfield(entry) for entry in spec['autoDetected']], unbits(spec['frameRate']),
                                        spec['frameCount'], spec['readCount'], unbits(spec['elapsed']), spec['fieldsLeftOut'])
            result.accepted = [unsighting(entry) for entry in spec['accepted']]
            result.merged = [(unsighting(entry['sighting']), entry['into']) for entry in spec['merged']]
            result.rejected = [unsighting(entry) for entry in spec['rejected']]
            return result

        answers = []
        with tempfile.TemporaryDirectory() as folder:
            for spec in json.load(sys.stdin):
                result = result_from(spec)
                names_path, report_path = str(Path(folder) / 'names.txt'), str(Path(folder) / 'report.csv')
                scanner.write_names(result, names_path)
                scanner.write_report(result, report_path)
                answers.append({'names': Path(names_path).read_bytes().hex(), 'report': Path(report_path).read_bytes().hex(),
                                'rows': scanner.read_report(report_path), 'boxes': scanner.describe_boxes(result)})
        print(json.dumps(answers))
        """#

    private func hex(_ file: URL) throws -> String {
        try Data(contentsOf: file).map { String(format: "%02x", $0) }.joined()
    }

    /// Results that try the rules of both files: odd characters, odd numbers, ties in the order of the rows.
    private func awkwardResults() -> [ScanResult] {
        var results: [ScanResult] = []

        // The plain case
        results.append(makeResult([sighting("SND_0O18.BWF", 1, 100, 40, 8, 0.97), sighting("SND_0018.BWF", 1, 106, 7, 3, 0.95),
                                   sighting("A001_C002.mov", 2, 0, 48, 6, 0.99)],
                                  rejected: [sighting("5ND_OO1B", 2, 30, 1, 1, 0.41)]))

        // Nothing found
        results.append(makeResult([]))

        // Characters that matter to a comma-separated file, and characters outside ASCII
        var odd = makeResult([
            sighting("Take \"2\", final.mov", 1, 0, 40, 8, 0.9), sighting("TAKE \"2\", FINAL.MOV", 2, 3, 12, 3, 0.8),
            sighting("na\u{00EF}ve caf\u{00E9}.mov", 1, 40, 40, 8, 0.9), sighting("\u{540D}\u{524D}_01.mov", 1, 80, 40, 8, 0.9),
            sighting("clip \u{1F3AC} 7.mov", 1, 120, 40, 8, 0.9), sighting("semi;colon\ttab.mov", 1, 160, 40, 8, 0.9),
            sighting("\"quoted\".mov", 1, 200, 40, 8, 0.9), sighting("'single'.mov", 1, 240, 40, 8, 0.9),
            sighting(" spaces round .mov ", 1, 280, 40, 8, 0.9), sighting("trailing,", 1, 320, 40, 8, 0.9),
            sighting("line\nfeed.mov", 1, 360, 40, 8, 0.9), sighting("carriage\rreturn.mov", 1, 400, 40, 8, 0.9),
            sighting("both\r\nends.mov", 1, 440, 40, 8, 0.9), sighting("#hash.mov", 1, 480, 40, 8, 0.9),
            sighting("=sum(A1).mov", 1, 520, 40, 8, 0.9), sighting("back\\slash.mov", 1, 560, 40, 8, 0.9),
        ], rejected: [sighting(",", 3, 7, 1, 1, 0.2), sighting("\"", 3, 8, 1, 1, 0.2), sighting("", 3, 9, 1, 1, 0.2)],
                             videoPath: "/media/My Films/r\u{00E9}f, \"final\" cut.mov")
        odd.merged.append(ScanResult.Merged(sighting: sighting("a,b", 4, 5, 2, 3, 0.5), into: "A, \"B\""))
        results.append(odd)

        // Confidences that sit between two hundredths, and numbers no scan gives but a file must still take
        for (index, frameRate) in [24, 23.976, 25, 29.97, 59.94, 0, 0.4, 0.5, 1.5, 1000].enumerated() {
            let confidences: [Double] = [0, 0.005, 0.015, 0.025, 0.125, 0.675, 0.985, 0.995, 1, 0.999999, 1.0 / 3, 2.5e-3, 123.456, -0.004,
                                         .infinity, -.infinity, 1e-9, 0.994999999, 0.045, 0.055]
            let frames = [0, 1, 23, 24, 25, 86399, 86400, 2_073_600, 8_640_000 - 1, 8_640_000, 123_456_789, -1, -25, -86400]
            var result = makeResult([], frameRate: frameRate)
            for (number, confidence) in confidences.enumerated() {
                let entry = sighting("N\(index)_\(number).mov", 1 + number % 3, frames[(number + index) % frames.count],
                                     number * 7, number, confidence)
                switch number % 3 {
                case 0: result.accepted.append(entry)
                case 1: result.merged.append(ScanResult.Merged(sighting: entry, into: "N\(index)_0.mov"))
                default: result.rejected.append(entry)
                }
            }
            results.append(result)
        }

        // Rows that tie on frame and box keep the order accepted, merged, rejected, and within each the order added
        var ties = makeResult([])
        ties.rejected = [sighting("r1", 2, 10, 1, 1, 0.1), sighting("r2", 1, 10, 1, 1, 0.1), sighting("r3", 1, 5, 1, 1, 0.1)]
        ties.merged = [ScanResult.Merged(sighting: sighting("m1", 1, 10, 3, 3, 0.5), into: "a1"),
                       ScanResult.Merged(sighting: sighting("m2", 2, 10, 3, 3, 0.5), into: "a2"),
                       ScanResult.Merged(sighting: sighting("m3", 1, 10, 3, 3, 0.5), into: "a1")]
        ties.accepted = [sighting("a2", 2, 10, 9, 3, 0.9), sighting("a1", 1, 10, 9, 3, 0.9), sighting("a3", 1, 10, 9, 3, 0.9),
                         sighting("a0", 3, 9, 9, 3, 0.9), sighting("a1", 12, 10, 9, 3, 0.9), sighting("a2", 2, 10, 9, 3, 0.9)]
        results.append(ties)

        // Boxes found automatically, described with their examples
        var found = makeResult([sighting("A001_C001.mov", 1, 0, 48, 6, 0.99)])
        found.boxes = [Box(x: 0.0421875, y: 0.05, width: 0.33, height: 0.1333333333), Box(x: 0, y: 0.99995, width: 1, height: 0.00005),
                       Box(x: 0.12345, y: 0.123449999, width: 0.00005, height: 1)]
        found.autoDetected = zip(found.boxes, ["A001_C001.mov", "caf\u{00E9}, \"take\" 2.mov", ""]).map {
            DetectedField(box: $0, kind: .name, seenIn: 17, samples: 20, example: $1)
        }
        found.fieldsLeftOut = 3
        results.append(found)

        return results
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func bothFilesAreByteForByteWhatThePythonToolWrites() async throws {
        let results = awkwardResults()
        let expected: [Written] = try await BurnInPython.json(Self.writeEverything, input: results.map(ResultCase.init))
        let folder = try TempTree()

        #expect(expected.count == results.count)
        for (index, (result, expected)) in zip(results, expected).enumerated() {
            let namesFile = folder.url("names-\(index).txt"), reportFile = folder.url("report-\(index).csv")
            try ScanReport.writeNames(result, to: namesFile)
            try ScanReport.writeReport(result, to: reportFile)

            #expect(try hex(namesFile) == expected.names, "names file of result \(index)")
            #expect(try hex(reportFile) == expected.report, "report of result \(index)")
            #expect(try ScanReport.readReport(reportFile) == expected.rows, "report of result \(index) read back")
            #expect(ScanReport.describeBoxes(result) == expected.boxes, "boxes of result \(index)")
        }
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func reportsAreReadAsThePythonToolReadsThem() async throws {
        let reports = [
            "",
            "Name,Box,Status",
            "Name,Box,Status\r\n",
            "Name,Box,Status\r\nA001.mov,1,accepted\r\n",
            "Name,Box,Status\nA001.mov,1,accepted\nB002.mov,2,accepted",
            "Name,Box,Status\rA001.mov,1,accepted\rB002.mov,2,accepted\r",
            "Name,Box,Status\r\n\r\n\r\nA001.mov,1,accepted\r\n\r\n",
            "Name,Box,Status\r\nA001.mov,1\r\nB002.mov,2,accepted,extra,more\r\n,,\r\n,\r\n",
            "Name,Box,Status\r\n\"Take \"\"2\"\", final.mov\",1,\"merged into A, \"\"B\"\"\"\r\n",
            "Name,Box,Status\r\n\"line\nfeed.mov\",1,\"a\r\nb\"\r\n\"carriage\rreturn\",2,x\r\n",
            "Name,Box,Status\r\n\"\",\"\",\"\"\r\n\"\"\r\n",
            "Name,Box,Status\r\nmid\"dle,1,un\"quoted\"\r\n\"closed\"then more,2,\"a\"b\"c\"\r\n",
            "Name,Box,Status\r\n\"never closed,1,accepted\r\nnext line,2,accepted\r\n",
            "Name,Box,Status\r\n\"closed at the end\"",
            "Name,Box,Status\r\n spaces , 1 , accepted \r\n\t,\t,\t\r\n",
            "Name,Name,Status\r\nfirst,second,accepted\r\n",
            "\r\nName,Box\r\nA001.mov,1\r\n",
            "\u{FEFF}Name,Box\r\nA001.mov,1\r\n",
            "N\u{00E4}me,B\u{00F6}x\r\ncaf\u{00E9}.mov,\u{540D}\u{524D}\r\n",
            "\"Name\",\"Box\"\r\n\"A001.mov\",\"1\"\r\n",
            "Name,Box\r\n\"a\"\"\",\"\"\"b\"\r\n\"\"\"\",\"\"\"\"\"\"\r\n",
            "Name,Box\n\"ends in the quotes\r\n",
            "Name,Box\r\na,b\n\rc,d\r\r\ne,f",
            "Name;Box\r\na;b\r\n",
            ",\r\na,b\r\n",
            "Name,Box\r\nx,\"",
            "Name,Box\r\n\"abc",
            "Name,Box\r\n\"abc\"\"",
            "Name,Box\r\n\"a\",\"b\" trailing\r\n",
        ]
        let expected: [[[String: String]]] = try await BurnInPython.json(#"""
            import tempfile
            from pathlib import Path
            from burnin_ocr import scanner

            answers = []
            with tempfile.TemporaryDirectory() as folder:
                report_path = str(Path(folder) / 'report.csv')
                for report in json.load(sys.stdin):
                    Path(report_path).write_bytes(bytes.fromhex(report))
                    # A value with no column and a column with no value have no place in a Swift dictionary of text
                    answers.append([{key: value for key, value in row.items() if key is not None and value is not None}
                                    for row in scanner.read_report(report_path)])
            print(json.dumps(answers))
            """#, input: reports.map { Data($0.utf8).map { String(format: "%02x", $0) }.joined() })
        let folder = try TempTree()

        #expect(expected.count == reports.count)
        for (index, (report, expected)) in zip(reports, expected).enumerated() {
            let reportFile = try folder.file("report-\(index).csv", report)
            #expect(try ScanReport.readReport(reportFile) == expected, "\(String(reflecting: report))")
        }
    }
}
