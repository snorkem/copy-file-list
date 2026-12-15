@testable import CopyFileListKit
import Foundation
import Testing

/// The Swift tracker run on the very frames the Python tracker was run on.
///
/// Every read has to fall on the same frame and give the same names, which only happens if every
/// brightness sum, threshold and count comes out as numpy and OpenCV make it.
@Suite struct BurnInBoxTrackerReplayTests {
    private struct TrackerAnswer: Decodable {
        struct Read: Decodable, Equatable {
            var frame: Int
            var names: [String]
            var confidences: [String]
        }

        var box: [String]
        var misread: String?
        var reads: [Read]
        var readCount: Int
        var findCalls: Int
        var readCalls: Int
        var accepted: [BurnInReplay.SightingAnswer]
        var rejected: [BurnInReplay.SightingAnswer]
    }

    private static let scenarios = #"""
        from burnin_ocr.tracker import BoxTracker

        NAMES = ['A001_C001.mov', 'B002_C014_take3.mov', 'C003_C007.mov', 'D004_C001_pickup.mov', 'SND_0O18.BWF']
        TIMECODES = ['01:00:00:%02d' % frame for frame in range(24)]

        def rough(frame, random, noise, text_low=241):
            """Give the picture noise below the reader's level, and the text a brightness that varies."""
            plane = brightness(frame)
            text = plane == 255
            plane = random.randint(0, noise + 1, plane.shape).astype(numpy.uint8)
            plane[text] = random.randint(text_low, 256, int(text.sum())).astype(numpy.uint8)
            return plane

        def coloured(frame, random, noise):
            """A colour frame: noise in every channel, and text that is bright in one channel only."""
            text = brightness(frame) == 255
            picture = random.randint(0, noise + 1, frame.shape).astype(numpy.uint8)
            channel = picture[:, :, 2]
            channel[text] = random.randint(241, 256, int(text.sum())).astype(numpy.uint8)
            return picture

        def track(name, frames, texts, box=Box(0, 0, 1, 1), alternate=None):
            flips = iter(range(1000000))
            misread = (lambda text: text if next(flips) % 2 else alternate) if alternate else None
            engine = FakeEngine(texts, misread)
            tracker = BoxTracker(box, 3, engine)
            for index, frame in enumerate(frames):
                tracker.process(index, frame)
            accepted, rejected = tracker.sightings()
            return scenario(name, frames, texts, {
                'box': [bits(value) for value in box], 'misread': alternate,
                'reads': [{'frame': frame, 'names': [name for name, _ in names],
                           'confidences': [bits(confidence) for _, confidence in names]}
                          for frame, names in tracker._reads],
                'readCount': tracker.read_count, 'findCalls': engine.find_calls, 'readCalls': engine.read_calls,
                'accepted': [sighting(found) for found in accepted], 'rejected': [sighting(found) for found in rejected]})

        def small(texts):
            return draw_frame(texts, numpy.zeros((96, 320, 3), dtype=numpy.uint8))

        scenarios = []

        # Heavy noise that changes every frame, right up to the reader's level
        random = numpy.random.RandomState(1)
        frames = [rough(small({(8, 20): NAMES[frame // 18 % 2][:13], (180, 20): TIMECODES[frame % 24]}), random, 239)
                  for frame in range(90)]
        scenarios.append(track('heavy noise', frames, [name[:13] for name in NAMES] + TIMECODES))

        # Noise around the levels that decide what is text and what is background
        for seed, noise, text_low in [(2, 130, 241), (3, 190, 250), (4, 200, 241), (5, 225, 245), (6, 60, 241)]:
            random = numpy.random.RandomState(seed)
            frames = []
            for frame in range(72):
                texts = {} if 30 <= frame < 40 else {(8, 12 + 40 * (frame // 54)): NAMES[frame // 12 % 5][:14]}
                if frame % 9 < 6:
                    texts[(180, 60)] = TIMECODES[frame % 24]
                frames.append(rough(small(texts), random, noise, text_low))
            scenarios.append(track('noise up to %d' % noise, frames, [name[:14] for name in NAMES] + TIMECODES))

        # A still name with a few bright specks and small blobs that move every frame, at about the
        # brightness and the number that decide whether the box is read again
        for seed in (11, 12, 13, 14, 15, 16):
            random = numpy.random.RandomState(seed)
            frames = []
            for frame in range(100):
                plane = brightness(small({(8, 30): NAMES[frame // 50][:13]})).copy()
                text = plane == 255
                plane[text] = random.randint(236 + seed, 256, int(text.sum())).astype(numpy.uint8)
                dark = plane == 0
                specks = dark & (random.rand(*plane.shape) < 0.004)
                plane[specks] = random.randint(225, 240, int(specks.sum())).astype(numpy.uint8)
                for _ in range(random.randint(0, 4)):
                    x, y = random.randint(0, 316), random.randint(20, 62)
                    blob = plane[y:y + random.randint(1, 4), x:x + random.randint(1, 4)]
                    blob[blob < 225] = random.randint(180, 200)
                frames.append(plane)
            scenarios.append(track('specks and blobs %d' % seed, frames, [name[:13] for name in NAMES]))

        # A name that loses a few of its pixels for a frame: as many as are let pass, then one more
        frames = []
        for frame in range(48):
            plane = brightness(small({(8, 30): NAMES[0][:13]})).copy()
            rows, columns = numpy.nonzero(plane[30:54, 8:164] == 255)
            lost = {5: 5, 7: 6, 9: 7, 20: 24, 22: 25, 40: 6, 42: 7}.get(frame, 0)
            plane[30 + rows[50:50 + lost], 8 + columns[50:50 + lost]] = 0
            frames.append(plane)
        scenarios.append(track('losing pixels', frames, [NAMES[0][:13]]))

        # Quiet noise with a bright bar sweeping behind the text
        random = numpy.random.RandomState(7)
        frames = []
        for frame in range(80):
            plane = rough(small({(8, 30): NAMES[frame // 40][:13]}), random, 40)
            bar = (frame * 11) % 320
            band = plane[:, bar:bar + 30]
            band[band < 241] = 230
            frames.append(plane)
        scenarios.append(track('sweeping bar', frames, [name[:13] for name in NAMES]))

        # A reading that flips between two spellings on every read
        frames = [small({(8, 30): 'MVI_0O1l.MXF'}) for _ in range(60)]
        scenarios.append(track('flipping spelling', frames, ['MVI_0O1l.MXF'], alternate='MVI_0O1I.MXF'))

        # A reading that flips between two different names never settles
        random = numpy.random.RandomState(8)
        frames = [rough(small({(8, 30): 'TAKE_07.wav'}), random, 100) for _ in range(40)]
        scenarios.append(track('flipping name', frames, ['TAKE_07.wav'], alternate='TAKE_O1.wav'))

        # A box over part of a full-size frame, with two lines, a counter, gaps and text outside the box
        random = numpy.random.RandomState(9)
        frames = []
        for frame in range(60):
            texts = {(60, 300): 'OUTSIDE.mov', (70, 150): '%06d' % frame}
            if not 20 <= frame < 26:
                texts[(70, 60)] = NAMES[frame // 15]
            if frame >= 10:
                texts[(70, 100)] = NAMES[4] if frame < 45 else 'SND_0018.BWF'
            frames.append(rough(draw_frame(texts), random, 150))
        scenarios.append(track('part of the frame', frames, NAMES + ['OUTSIDE.mov', 'SND_0018.BWF'] + ['%06d' % frame for frame in range(60)],
                               box=Box(0.05, 0.1, 0.7, 0.45)))

        # A box whose edges cut through the text
        frames = [draw_frame({(40, 30): NAMES[frame // 10 % 3], (40, 70): NAMES[3]}) for frame in range(40)]
        scenarios.append(track('box cutting through text', frames, NAMES, box=Box(0.1, 0.05, 0.3, 0.2)))

        # Colour frames: the Swift engine sees only the brightest channel of each pixel
        random = numpy.random.RandomState(10)
        frames = [coloured(small({(8, 20): NAMES[frame // 16 % 3][:13], (180, 60): TIMECODES[frame % 24]}), random, 210)
                  for frame in range(64)]
        scenarios.append(track('colour', frames, [name[:13] for name in NAMES] + TIMECODES))

        print(json.dumps(scenarios))
        """#

    @Test(.enabled(if: PythonReference.isAvailable))
    func readsTheSameFramesAndNamesAsThePythonTracker() async throws {
        let folder = try TempTree()
        let replays: [(scenario: BurnInReplay.Scenario<TrackerAnswer>, frames: [FrameImage])] =
            try await BurnInReplay.run(Self.scenarios, in: folder)
        #expect(replays.count == 19)

        for (scenario, frames) in replays {
            let expected = scenario.answer
            var flips = 0
            let reader = BurnInReplay.reader(for: scenario, misread: expected.misread.map { alternate in
                { text in
                    defer { flips += 1 }
                    return flips % 2 == 1 ? text : alternate
                }
            })
            let numbers = expected.box.map(BurnInPython.number)
            let tracker = BoxTracker(box: Box(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]),
                                     boxIndex: 3, reader: reader)
            for (index, frame) in frames.enumerated() {
                try tracker.process(frameIndex: index, frame: frame)
            }

            let reads = tracker.reads.map {
                TrackerAnswer.Read(frame: $0.frame, names: $0.names.map(\.name), confidences: $0.names.map { BurnInPython.bits($0.confidence) })
            }
            #expect(reads.map(\.frame) == expected.reads.map(\.frame), "frames read in '\(scenario.name)'")
            #expect(reads == expected.reads, "reads in '\(scenario.name)'")
            #expect(tracker.readCount == expected.readCount, "read count in '\(scenario.name)'")
            #expect(reader.findCalls == expected.findCalls, "finds in '\(scenario.name)'")
            #expect(reader.readCalls == expected.readCalls, "line reads in '\(scenario.name)'")
            let (accepted, rejected) = tracker.sightings()
            #expect(accepted.map(BurnInReplay.SightingAnswer.init) == expected.accepted, "accepted in '\(scenario.name)'")
            #expect(rejected.map(BurnInReplay.SightingAnswer.init) == expected.rejected, "rejected in '\(scenario.name)'")
            // A scenario that is read on every frame, or hardly at all, would not show much
            #expect(expected.readCount > 3, "'\(scenario.name)' should set off some reads")
        }
    }
}
