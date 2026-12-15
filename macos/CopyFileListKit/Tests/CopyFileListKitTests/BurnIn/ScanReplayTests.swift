@testable import CopyFileListKit
import Foundation
import Testing

/// Finding the boxes and scanning, run on the very frames the Python tool was run on.
@Suite struct BurnInScanReplayTests {
    // MARK: Finding the boxes

    private struct DetectAnswer: Decodable {
        var sampleCount: Int
        var maxBoxes: Int
        var fields: [BurnInReplay.FieldAnswer]
        var boxes: [BurnInReplay.FieldAnswer]
        var progress: [[Int]]
    }

    private static let detectScenarios = #"""
        from burnin_ocr.autodetect import detect_boxes, detect_fields, detect_name_fields

        NAMES = ['A001_C001.mov', 'B002_C014_take3.mov', 'C003_C007.mov', 'D004_C001_pickup.mov']
        TIMECODES = ['01:00:00:%02d' % frame for frame in range(24)]
        COUNTERS = ['%06d' % frame for frame in range(60)]
        WIDTH = 12  # Pixels of pretend text for each character

        def small(texts, width=400, height=200):
            return draw_frame(texts, numpy.zeros((height, width, 3), dtype=numpy.uint8))

        def detect(name, frames, texts, sample_count=20, max_boxes=12):
            progress = []
            fields = detect_fields(FakeReader(frames), FakeEngine(texts), sample_count,
                                   lambda done, total: progress.append([done, total]))
            boxes = detect_boxes(FakeReader(frames), FakeEngine(texts), max_boxes, sample_count)
            return scenario(name, frames, texts, {
                'sampleCount': sample_count, 'maxBoxes': max_boxes, 'fields': [field(found) for found in fields],
                'boxes': [field(found) for found in boxes], 'progress': progress})

        scenarios = []

        # A name with a timecode beside it
        frames = [small({(10, 30): NAMES[frame // 12], (262, 30): TIMECODES[frame % 24]}) for frame in range(48)]
        scenarios.append(detect('name and timecode', frames, NAMES + TIMECODES))

        # One of each kind of field, down the frame
        frames = [small({(10, 10): NAMES[frame // 12], (10, 60): TIMECODES[frame % 24], (10, 110): 'PROPERTY OF STUDIO',
                         (10, 160): COUNTERS[frame]}) for frame in range(48)]
        scenarios.append(detect('four kinds', frames, NAMES + TIMECODES + COUNTERS + ['PROPERTY OF STUDIO']))

        # Names lined up on the right grow to the left, and those lined up on the left grow to the right
        frames = [small({(390 - WIDTH * len(NAMES[frame // 12]), 20): NAMES[frame // 12], (10, 120): NAMES[3 - frame // 12]})
                  for frame in range(48)]
        scenarios.append(detect('lined up left and right', frames, NAMES))

        # Names set about a centre grow both ways
        frames = [small({(200 - WIDTH * len(NAMES[frame // 12]) // 2, 90): NAMES[frame // 12]}) for frame in range(48)]
        scenarios.append(detect('centred', frames, NAMES))

        # A name hemmed in on every side, close to its neighbours
        SHORT = [name[:13] for name in NAMES]
        frames = [small({(130, 88): SHORT[frame // 12], (130, 50): COUNTERS[frame], (130, 126): TIMECODES[frame % 24],
                         (10, 88): COUNTERS[59 - frame], (310, 88): COUNTERS[(frame + 7) % 60]}) for frame in range(48)]
        scenarios.append(detect('hemmed in', frames, SHORT + TIMECODES + COUNTERS))

        # Names against the edges of the frame
        frames = [small({(0, 0): NAMES[frame // 12], (400 - WIDTH * len(NAMES[3 - frame // 12]), 176): NAMES[3 - frame // 12]})
                  for frame in range(48)]
        scenarios.append(detect('against the edges', frames, NAMES))

        # Text in the picture for a while, and a field that is only there for part of the video
        frames = []
        for frame in range(60):
            texts = {(10, 10): NAMES[frame // 15]}
            if 20 <= frame < 26:
                texts[(200, 100)] = 'EXIT_SIGN'
            if 12 <= frame < 30:
                texts[(10, 170)] = 'B_CAM_%d.mov' % (frame // 6)
            if frame % 7 == 0:
                texts[(300, 60)] = 'A7_%d' % (frame // 7)
            frames.append(small(texts))
        scenarios.append(detect('comes and goes', frames, NAMES + ['EXIT_SIGN'] + ['B_CAM_%d.mov' % shot for shot in range(10)]
                                + ['A7_%d' % shot for shot in range(9)]))

        # A name read as two pieces on one row
        frames = [small({(10, 60): 'A00%d' % (frame // 12), (10 + 4 * WIDTH + 6, 60): 'C00%d.mov' % (frame // 6)})
                  for frame in range(48)]
        scenarios.append(detect('two pieces', frames, ['A00%d' % shot for shot in range(4)] + ['C00%d.mov' % shot for shot in range(8)]))

        # A single clip: the name never changes, and neither does the watermark
        frames = [small({(10, 20): 'A001_C001.mov', (10, 170): TIMECODES[frame % 24], (150, 90): 'PROPERTY OF STUDIO'})
                  for frame in range(48)]
        scenarios.append(detect('single clip', frames, ['A001_C001.mov', 'PROPERTY OF STUDIO'] + TIMECODES))

        # Short videos, and other numbers of samples
        frames = [small({(10, 20): NAMES[frame // 2], (10, 120): TIMECODES[frame]}) for frame in range(5)]
        scenarios.append(detect('five frames', frames, NAMES + TIMECODES))
        scenarios.append(detect('one frame', frames[:1], NAMES + TIMECODES))
        frames = [small({(10, 30): NAMES[frame // 12], (262, 30): TIMECODES[frame % 24]}) for frame in range(48)]
        scenarios.append(detect('seven samples', frames, NAMES + TIMECODES, sample_count=7))
        scenarios.append(detect('one sample', frames, NAMES + TIMECODES, sample_count=1))
        scenarios.append(detect('more samples than frames', frames[:30], NAMES + TIMECODES, sample_count=45))

        # With two or three samples, text seen in one of them only is still not a burn-in
        frames = [small({(10, 30): NAMES[frame // 12], **({(10, 150): 'EXIT_SIGN'} if 20 <= frame < 30 else {})}) for frame in range(48)]
        scenarios.append(detect('three samples', frames, NAMES + ['EXIT_SIGN'], sample_count=3))
        scenarios.append(detect('two samples', frames, NAMES + ['EXIT_SIGN'], sample_count=2))

        # Text that moves down by about half its height is the same field, and by a little more it is another
        for jump in (11, 12, 13, 14, 15):
            frames = [small({(10, 30 + jump * (frame // 24)): NAMES[frame // 12], (10, 120 + jump * (frame // 8 % 2)): 'B_CAM_%d.mov' % (frame // 12)})
                      for frame in range(48)]
            scenarios.append(detect('moved down %d' % jump, frames, NAMES + ['B_CAM_%d.mov' % shot for shot in range(4)]))

        # A field that holds a timecode or a counter for half of the samples and a name for the other half
        frames = [small({(10, 30): TIMECODES[frame] if frame < 24 else NAMES[frame // 12][:11],
                         (10, 120): COUNTERS[frame] if frame < 24 else 'B_CAM%d' % (frame // 12)}) for frame in range(48)]
        mixed = NAMES + [name[:11] for name in NAMES] + TIMECODES + COUNTERS + ['B_CAM%d' % shot for shot in range(4)]
        scenarios.append(detect('half and half', frames, mixed))
        scenarios.append(detect('three of seven', frames, mixed, sample_count=7))
        scenarios.append(detect('four of seven', frames[::-1], mixed, sample_count=7))

        # Names whose loose ends differ by exactly the height of a line, which is not yet enough to make room on that side
        pair = ['A001_C001.m', 'B002_C014.mov']
        frames = [small({(390 - WIDTH * len(pair[frame // 24]), 20): pair[frame // 24], (10, 120): pair[1 - frame // 24]})
                  for frame in range(48)]
        scenarios.append(detect('ends a line apart', frames, pair))

        # More name fields than are kept, some seen less often than others
        rows = [3 + 27 * index for index in range(13)]
        names = {row: ['R%03d_A.mov' % row, 'R%03d_B.mov' % row] for row in rows}
        frames = [small({(10, row): names[row][frame // 20] for row in rows if (row + frame) % 5 or row % 2}, 200, 360)
                  for frame in range(40)]
        scenarios.append(detect('thirteen rows', frames, sum(names.values(), [])))
        scenarios.append(detect('thirteen rows, five kept', frames, sum(names.values(), []), max_boxes=5))

        print(json.dumps(scenarios))
        """#

    @Test(.enabled(if: PythonReference.isAvailable))
    func findsTheSameFieldsAsThePythonTool() async throws {
        let folder = try TempTree()
        let replays: [(scenario: BurnInReplay.Scenario<DetectAnswer>, frames: [FrameImage])] =
            try await BurnInReplay.run(Self.detectScenarios, in: folder)
        #expect(replays.count == 27)

        var kinds: Set<String> = []
        for (scenario, frames) in replays {
            let expected = scenario.answer
            var progress: [[Int]] = []

            let fields = try FieldDetector.detectFields(in: FakeFrameSource(frames), reader: BurnInReplay.reader(for: scenario),
                                                        sampleCount: expected.sampleCount, progress: { progress.append([$0, $1]) })
            let boxes = try FieldDetector.detectBoxes(in: FakeFrameSource(frames), reader: BurnInReplay.reader(for: scenario),
                                                      maxBoxes: expected.maxBoxes, sampleCount: expected.sampleCount)

            #expect(fields.map(BurnInReplay.FieldAnswer.init) == expected.fields, "fields of '\(scenario.name)'")
            #expect(boxes.map(BurnInReplay.FieldAnswer.init) == expected.boxes, "boxes of '\(scenario.name)'")
            #expect(progress == expected.progress, "progress of '\(scenario.name)'")
            #expect(!expected.fields.isEmpty, "'\(scenario.name)' should find something")
            kinds.formUnion(expected.fields.map(\.kind))
        }
        // Between them the scenarios show every kind of field
        #expect(kinds == ["name", "timecode", "static", "other"])
    }

    // MARK: Scanning

    private struct ScanAnswer: Decodable {
        var given: [[String]]
        var misread: String?
        var frameRate: String
        var error: String?
        var boxes: [[String]]
        var autoDetected: [BurnInReplay.FieldAnswer]
        var fieldsLeftOut: Int
        var frameCount: Int
        var readCount: Int
        var names: [String]
        var accepted: [BurnInReplay.SightingAnswer]
        var merged: [BurnInReplay.MergedAnswer]
        var rejected: [BurnInReplay.SightingAnswer]
        var progress: [[Int]]
        var detectProgress: [[Int]]
        var describe: [String]
        var namesFile: String
        var report: String
    }

    private static let scanScenarios = #"""
        import tempfile
        from pathlib import Path
        from burnin_helpers import thirteen_name_fields
        from burnin_ocr import scanner

        NAMES = ['A001_C001.mov', 'B002_C014_take3.mov', 'C003_C007.mov', 'D004_C001_pickup.mov']
        TIMECODES = ['01:00:00:%02d' % frame for frame in range(24)]
        folder = tempfile.TemporaryDirectory()

        def small(texts, height=200):
            return draw_frame(texts, numpy.zeros((height, 320, 3), dtype=numpy.uint8))

        def scan(name, frames, texts, boxes=None, alternate=None, fps=24.0):
            flips = iter(range(1000000))
            misread = (lambda text: text if next(flips) % 2 else alternate) if alternate else None
            scanner.VideoReader = lambda video_path: FakeReader(frames, fps)
            progress, detect_progress = [], []
            answer = {'given': [[bits(value) for value in box] for box in boxes or []], 'misread': alternate, 'frameRate': bits(fps),
                      'error': None, 'boxes': [], 'autoDetected': [], 'fieldsLeftOut': 0, 'frameCount': 0, 'readCount': 0, 'names': [],
                      'accepted': [], 'merged': [], 'rejected': [], 'describe': [], 'namesFile': '', 'report': ''}
            try:
                result = scanner.scan_video('/media/reference, "final".mov', boxes, FakeEngine(texts, misread),
                                            lambda done, total: progress.append([done, total]),
                                            lambda done, total: detect_progress.append([done, total]))
            except ValueError as error:
                answer['error'] = str(error)
            else:
                names_path, report_path = str(Path(folder.name) / 'names.txt'), str(Path(folder.name) / 'report.csv')
                scanner.write_names(result, names_path)
                scanner.write_report(result, report_path)
                answer.update({
                    'boxes': [[bits(value) for value in box] for box in result.boxes],
                    'autoDetected': [field(found) for found in result.auto_detected], 'fieldsLeftOut': result.fields_left_out,
                    'frameCount': result.frame_count, 'readCount': result.read_count, 'names': result.names,
                    'accepted': [sighting(found) for found in result.accepted],
                    'merged': [{'sighting': sighting(found), 'into': kept} for found, kept in result.merged],
                    'rejected': [sighting(found) for found in result.rejected], 'describe': scanner.describe_boxes(result),
                    'namesFile': Path(names_path).read_bytes().hex(), 'report': Path(report_path).read_bytes().hex()})
            answer.update({'progress': progress, 'detectProgress': detect_progress})
            return scenario(name, frames, texts, answer)

        scenarios = []
        top, bottom = ['A001_C001.mov', 'A001_C002.mov'], ['230915_T01.WAV', '230915_T02.WAV']
        two_boxes = [Box(0, 0, 1, 0.3), Box(0, 0.7, 1, 0.3)]

        # Two boxes that are given
        frames = [small({(8, 20): top[frame // 20], (8, 150): bottom[frame // 20]}) for frame in range(40)]
        scenarios.append(scan('two boxes', frames, top + bottom, two_boxes))

        # The same, with the boxes found, at a frame rate that is not a whole number
        scenarios.append(scan('two boxes found', frames, top + bottom, fps=23.976))

        # Six boxes down the frame
        rows = [4, 37, 70, 103, 136, 169]
        names = {row: ['R%d_A.mov' % row, 'R%d_B.mov' % row] for row in rows}
        frames = [small({(8, row): names[row][frame // 20] for row in rows}) for frame in range(40)]
        scenarios.append(scan('six boxes', frames, sum(names.values(), []), [Box(0, index / 6, 1, 1 / 6) for index in range(6)]))

        # A name with a running timecode under it, boxes found
        frames = [small({(8, 20): NAMES[frame // 12][:13], (8, 150): TIMECODES[frame % 24]}) for frame in range(48)]
        scenarios.append(scan('name over timecode', frames, [name[:13] for name in NAMES] + TIMECODES))

        # The same clip named in two boxes, read with a zero in one and a letter O in the other
        frames = [small({(8, 20): 'SND_0O18.BWF', (8, 150): 'SND_0O18.BWF'}) for frame in range(50)]
        scenarios.append(scan('two spellings', frames, ['SND_0O18.BWF'], two_boxes, alternate='SND_0018.BWF'))

        # One box whose reading flips between two spellings, and then between two names
        frames = [small({(8, 20): 'MVI_0O1l.MXF' if frame < 40 else 'TAKE_07.wav'}) for frame in range(70)]
        scenarios.append(scan('flipping', frames, ['MVI_0O1l.MXF', 'TAKE_07.wav'], [Box(0, 0, 1, 0.5)], alternate='MVI_001I.MXF'))

        # Boxes found while the reading flips: what is found depends on the order the text is read in
        frames = [small({(8, 20): top[frame // 20], (8, 150): bottom[frame // 20]}) for frame in range(40)]
        scenarios.append(scan('flipping while finding', frames, top + bottom, alternate='A001_C0O1.mov'))

        # One more name field than can be scanned
        frames, names = thirteen_name_fields()
        scenarios.append(scan('thirteen fields', frames, names))

        # A single clip, whose name never changes
        frames = [small({(8, 20): 'A001_C001.mov', (8, 150): 'PROPERTY OF STUDIO'}) for frame in range(30)]
        scenarios.append(scan('single clip', frames, ['A001_C001.mov', 'PROPERTY OF STUDIO']))

        # A name on screen for two frames only is not read often enough to be trusted
        frames = [small({(8, 20): 'B002_C014.mov' if frame in (20, 21) else 'A001_C001.mov'}) for frame in range(40)]
        scenarios.append(scan('two frames of a name', frames, ['A001_C001.mov', 'B002_C014.mov'], [Box(0, 0, 1, 0.5)]))

        # Nothing to find
        scenarios.append(scan('no text', [small({}) for frame in range(24)], []))
        scenarios.append(scan('only a timecode', [small({(8, 20): TIMECODES[frame]}) for frame in range(24)], TIMECODES))

        # A longer video, so that progress is reported several times, at 29.97 frames a second
        frames = [small({(8, 20): NAMES[frame // 30 % 4][:13]}, 96) for frame in range(100)]
        scenarios.append(scan('hundred frames', frames, [name[:13] for name in NAMES], [Box(0, 0, 1, 1)], fps=29.97))

        print(json.dumps(scenarios))
        """#

    private func hex(_ file: URL) throws -> String {
        try Data(contentsOf: file).map { String(format: "%02x", $0) }.joined()
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func scansToTheSameResultAndFilesAsThePythonTool() async throws {
        let folder = try TempTree()
        let replays: [(scenario: BurnInReplay.Scenario<ScanAnswer>, frames: [FrameImage])] =
            try await BurnInReplay.run(Self.scanScenarios, in: folder)
        #expect(replays.count == 13)

        var merged = 0, rejected = 0, leftOut = 0, errors = 0
        for (scenario, frames) in replays {
            let expected = scenario.answer
            var flips = 0
            let reader = BurnInReplay.reader(for: scenario, misread: expected.misread.map { alternate in
                { text in
                    defer { flips += 1 }
                    return flips % 2 == 1 ? text : alternate
                }
            })
            var progress: [[Int]] = [], detectProgress: [[Int]] = []
            let video = FakeFrameSource(frames, frameRate: BurnInPython.number(expected.frameRate))

            let result: ScanResult
            do {
                result = try BurnInScanner.scan(video: video, videoPath: "/media/reference, \"final\".mov",
                                                boxes: expected.given.map(BurnInReplay.box), reader: reader,
                                                detectProgress: { detectProgress.append([$0, $1]) },
                                                scanProgress: { progress.append([$0, $1]) })
            } catch let error as BurnInScanError {
                #expect(error.errorDescription == expected.error, "error of '\(scenario.name)'")
                #expect(detectProgress == expected.detectProgress, "progress finding the boxes of '\(scenario.name)'")
                errors += 1
                continue
            }

            #expect(expected.error == nil, "'\(scenario.name)' is an error in Python")
            #expect(result.boxes.map(BurnInReplay.bits) == expected.boxes, "boxes of '\(scenario.name)'")
            #expect(result.autoDetected.map(BurnInReplay.FieldAnswer.init) == expected.autoDetected, "fields found in '\(scenario.name)'")
            #expect(result.fieldsLeftOut == expected.fieldsLeftOut, "fields left out of '\(scenario.name)'")
            #expect(result.frameCount == expected.frameCount, "frames of '\(scenario.name)'")
            #expect(result.readCount == expected.readCount, "reads of '\(scenario.name)'")
            #expect(result.names == expected.names, "names of '\(scenario.name)'")
            #expect(result.accepted.map(BurnInReplay.SightingAnswer.init) == expected.accepted, "accepted in '\(scenario.name)'")
            #expect(result.merged.map(BurnInReplay.MergedAnswer.init) == expected.merged, "merged in '\(scenario.name)'")
            #expect(result.rejected.map(BurnInReplay.SightingAnswer.init) == expected.rejected, "rejected in '\(scenario.name)'")
            #expect(progress == expected.progress, "progress of '\(scenario.name)'")
            #expect(detectProgress == expected.detectProgress, "progress finding the boxes of '\(scenario.name)'")
            #expect(ScanReport.describeBoxes(result) == expected.describe, "boxes described for '\(scenario.name)'")

            let namesFile = folder.url("names.txt"), reportFile = folder.url("report.csv")
            try ScanReport.writeNames(result, to: namesFile)
            try ScanReport.writeReport(result, to: reportFile)
            #expect(try hex(namesFile) == expected.namesFile, "names file of '\(scenario.name)'")
            #expect(try hex(reportFile) == expected.report, "report of '\(scenario.name)'")

            merged += expected.merged.count
            rejected += expected.rejected.count
            leftOut += expected.fieldsLeftOut
        }
        // Between them the scenarios show merging, rejecting, fields left out and the error for no names
        #expect(merged > 0)
        #expect(rejected > 0)
        #expect(leftOut == 1)
        #expect(errors == 2)
    }
}
