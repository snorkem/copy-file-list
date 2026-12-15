import CopyFileListKit
import Foundation
import Testing

/// Pooling the names read in every box, and folding the spellings of each name into one.
@Suite struct BurnInScanResultTests {
    private func sighting(_ name: String, _ boxIndex: Int, _ firstFrame: Int, _ framesSeen: Int, _ reads: Int,
                          _ confidence: Double) -> Sighting {
        Sighting(name: name, boxIndex: boxIndex, firstFrame: firstFrame, framesSeen: framesSeen, reads: reads, confidence: confidence)
    }

    private func emptyResult() -> ScanResult {
        ScanResult(videoPath: "/media/reference.mov", boxes: [Box(x: 0, y: 0, width: 0.5, height: 0.1)], autoDetected: [],
                   frameRate: 24, frameCount: 480, readCount: 60, elapsed: 3.2)
    }

    private func makeResult(_ sightings: [Sighting], rejected: [Sighting] = []) -> ScanResult {
        var result = emptyResult()
        result.addSightings(accepted: sightings, rejected: rejected)
        result.mergeVariants()
        return result
    }

    /// Merged sightings as the name read and the name it was folded into.
    private func merges(_ result: ScanResult) -> [[String]] {
        result.merged.map { [$0.sighting.name, $0.into] }
    }

    // MARK: Ported from tests/test_burnin_rules.py

    @Test func briefLookAlikeSpellingMergesIntoTheMainOne() {
        let result = makeResult([sighting("SND_0O18.BWF", 1, 100, 40, 8, 0.97), sighting("SND_0018.BWF", 1, 106, 7, 3, 0.95)])

        #expect(result.names == ["SND_0O18.BWF"])
        #expect(merges(result) == [["SND_0018.BWF", "SND_0O18.BWF"]])
    }

    @Test func lookAlikeSpellingsMergeHoweverLongEachWasOnScreen() {
        let result = makeResult([sighting("TAKE_O1.wav", 1, 0, 60, 6, 0.99), sighting("TAKE_01.wav", 1, 60, 40, 6, 0.99)])

        #expect(result.names == ["TAKE_O1.wav"])
        #expect(merges(result) == [["TAKE_01.wav", "TAKE_O1.wav"]])
    }

    @Test func mostSeenSpellingIsCountedAcrossBoxes() {
        // 'MVI_001L.MXF' is on screen for longer in total, though for less time in box 2
        let result = makeResult([sighting("MVI_001I.MXF", 2, 0, 30, 6, 0.93), sighting("MVI_001L.MXF", 1, 0, 20, 6, 0.96),
                                 sighting("MVI_001L.MXF", 2, 30, 18, 6, 0.94)])

        #expect(result.names == ["MVI_001L.MXF"])
        #expect(result.merged == [ScanResult.Merged(sighting: sighting("MVI_001I.MXF", 2, 0, 30, 6, 0.93), into: "MVI_001L.MXF")])
    }

    @Test(arguments: [false, true])
    func equallySeenSpellingsMergeIntoTheOneReadWithMoreConfidence(reversed: Bool) {
        let sightings = [sighting("TAKE_O1.wav", 1, 0, 48, 6, 0.91), sighting("TAKE_01.wav", 2, 0, 48, 6, 0.99)]

        let result = makeResult(reversed ? sightings.reversed() : sightings)

        #expect(result.names == ["TAKE_01.wav"])
    }

    @Test func namesThatAreNotLookAlikesAreNeverMerged() {
        let result = makeResult([sighting("TAKE_01.wav", 1, 0, 90, 6, 0.99), sighting("TAKE_02.wav", 1, 90, 3, 3, 0.90)])

        #expect(result.names == ["TAKE_01.wav", "TAKE_02.wav"])
        #expect(result.merged.isEmpty)
    }

    @Test func spellingsDifferingOnlyByCaseAlwaysMerge() {
        let result = makeResult([sighting("Clip_A.mov", 1, 0, 50, 6, 0.99), sighting("CLIP_A.MOV", 2, 0, 45, 6, 0.99)])

        #expect(result.names == ["Clip_A.mov"])
    }

    @Test func sameNameInTwoBoxesIsListedOnce() {
        let result = makeResult([sighting("A001_C002.mov", 1, 0, 48, 6, 0.99), sighting("A001_C002.mov", 2, 0, 48, 6, 0.99)])

        #expect(result.names == ["A001_C002.mov"])
    }

    // MARK: More of the same rules

    @Test func resultKeepsWhatItWasMadeWith() {
        let field = DetectedField(box: Box(x: 0.1, y: 0.2, width: 0.3, height: 0.1), kind: .name, seenIn: 18, samples: 20, example: "A001.mov")
        let result = ScanResult(videoPath: "/media/reference.mov", boxes: [field.box], autoDetected: [field], frameRate: 23.976,
                                frameCount: 480, readCount: 60, elapsed: 3.2, fieldsLeftOut: 2)

        #expect(result.videoPath == "/media/reference.mov")
        #expect(result.boxes == [field.box])
        #expect(result.autoDetected == [field])
        #expect(result.fieldsLeftOut == 2)
        #expect(result.frameRate == 23.976)
        #expect(result.frameCount == 480)
        #expect(result.readCount == 60)
        #expect(result.elapsed == 3.2)
        #expect(result.accepted.isEmpty && result.merged.isEmpty && result.rejected.isEmpty && result.names.isEmpty)
        #expect(emptyResult().fieldsLeftOut == 0)
    }

    @Test func sightingsOfEveryBoxAreAddedInTurn() {
        var result = emptyResult()

        result.addSightings(accepted: [sighting("B.mov", 1, 0, 10, 3, 0.9)], rejected: [sighting("x1", 1, 5, 1, 1, 0.3)])
        result.addSightings(accepted: [sighting("A.mov", 2, 0, 10, 3, 0.9)], rejected: [sighting("x2", 2, 5, 1, 1, 0.3)])

        #expect(result.accepted.map(\.name) == ["B.mov", "A.mov"])
        #expect(result.rejected.map(\.name) == ["x1", "x2"])
        #expect(result.merged.isEmpty)
    }

    @Test func namesAreSortedAsThePythonToolSortsThem() {
        // Capitals come before small letters, and digits before both
        let result = makeResult([sighting("b_clip.mov", 1, 0, 10, 3, 0.9), sighting("B_clip2.mov", 1, 10, 10, 3, 0.9),
                                 sighting("_clip.mov", 1, 20, 10, 3, 0.9), sighting("9_clip.mov", 1, 30, 10, 3, 0.9),
                                 sighting("\u{00E9}_clip.mov", 1, 40, 10, 3, 0.9), sighting("Z_clip.mov", 1, 50, 10, 3, 0.9)])

        #expect(result.names == ["9_clip.mov", "B_clip2.mov", "Z_clip.mov", "_clip.mov", "b_clip.mov", "\u{00E9}_clip.mov"])
    }

    @Test func fullTieIsSettledByTheNameWhicheverBoxComesFirst() {
        let sightings = [sighting("TAKE_O1.wav", 1, 0, 48, 6, 0.99), sighting("TAKE_01.wav", 2, 0, 48, 6, 0.99)]

        // The later name in sorting order is kept: 'O' comes after '0'
        #expect(makeResult(sightings).names == ["TAKE_O1.wav"])
        #expect(makeResult(sightings.reversed()).names == ["TAKE_O1.wav"])
    }

    @Test func everySpellingOfANameMergesIntoTheSameOne() {
        let result = makeResult([sighting("mvi_ooil.mxf", 3, 0, 5, 3, 0.8), sighting("MVI_001I.MXF", 2, 5, 30, 6, 0.93),
                                 sighting("OTHER.mov", 1, 6, 20, 6, 0.9), sighting("MVI_0011.MXF", 1, 40, 12, 4, 0.99),
                                 sighting("mvi_ooil.mxf", 1, 60, 4, 3, 0.8)])

        #expect(result.names == ["MVI_001I.MXF", "OTHER.mov"])
        // Merged sightings stay in the order they were added
        #expect(merges(result) == [["mvi_ooil.mxf", "MVI_001I.MXF"], ["MVI_0011.MXF", "MVI_001I.MXF"], ["mvi_ooil.mxf", "MVI_001I.MXF"]])
        #expect(result.merged.map(\.sighting.boxIndex) == [3, 1, 1])
        #expect(result.accepted.map(\.name) == ["MVI_001I.MXF", "OTHER.mov"])
    }

    @Test func confidenceOfASpellingIsWeighedByTheFramesItWasSeenFor() {
        // Both spellings were on screen for 40 frames. The first averages (10 * 0.99 + 30 * 0.5) / 40,
        // which is less than the second's 0.8 although its best read was surer.
        let result = makeResult([sighting("TAKE_O1.wav", 1, 0, 10, 3, 0.99), sighting("TAKE_O1.wav", 2, 0, 30, 6, 0.5),
                                 sighting("TAKE_01.wav", 3, 0, 40, 6, 0.8)])

        #expect(result.names == ["TAKE_01.wav"])
    }

    @Test func spellingsSeenForNoFramesAreSettledByTheName() {
        // No frames means no confidence to weigh, and must not mean dividing by nothing
        let sightings = [sighting("TAKE_01.wav", 1, 0, 0, 3, 0.9), sighting("TAKE_O1.wav", 2, 0, 0, 3, 0.5)]

        #expect(makeResult(sightings).names == ["TAKE_O1.wav"])
        #expect(makeResult(sightings.reversed()).names == ["TAKE_O1.wav"])
    }

    @Test func rejectedSightingsAreLeftAlone() {
        let result = makeResult([sighting("TAKE_O1.wav", 1, 0, 60, 6, 0.99)], rejected: [sighting("TAKE_01.wav", 1, 60, 1, 1, 0.99)])

        #expect(result.names == ["TAKE_O1.wav"])
        #expect(result.merged.isEmpty)
        #expect(result.rejected.map(\.name) == ["TAKE_01.wav"])
    }

    @Test func spellingsWithABarForAnLMerge() {
        // Apple's text recognition sometimes reads a small L or a capital I as a bar
        let result = makeResult([sighting("MVI_001l.MXF", 1, 0, 60, 6, 0.99), sighting("MVI_001|.MXF", 1, 60, 4, 3, 0.7)])

        #expect(result.names == ["MVI_001l.MXF"])
        #expect(merges(result) == [["MVI_001|.MXF", "MVI_001l.MXF"]])
    }

    @Test func mergingTwiceChangesNothingMore() {
        var result = makeResult([sighting("SND_0O18.BWF", 1, 100, 40, 8, 0.97), sighting("SND_0018.BWF", 1, 106, 7, 3, 0.95)])
        let once = result

        result.mergeVariants()

        #expect(result == once)
    }

    // MARK: Compared with the Python tool

    private struct Pooled: Decodable, Equatable {
        var names: [String]
        var accepted: [BurnInReplay.SightingAnswer]
        var merged: [BurnInReplay.MergedAnswer]
        var rejected: [BurnInReplay.SightingAnswer]
    }

    @Test(.enabled(if: PythonReference.isAvailable))
    func mergesTheSameSpellingsAsThePythonTool() async throws {
        var state: UInt64 = 2026
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        let pool = ["TAKE_01.wav", "TAKE_O1.wav", "take_0l.WAV", "TAKE_0 1.wav", "TAKE 01.wav", "TAKE_02.wav", "Clip_A.mov", "CLIP_A.MOV",
                    "clip_a.mov", "Clip_B.mov", "\u{00C9}T\u{00C9}_01.mov", "\u{00E9}t\u{00E9}_O1.mov", "MVI_001I.MXF", "MVI_001L.MXF",
                    "MVI_0011.MXF", "mvi_ooil.mxf"]
        // Few different values, so that spellings often tie on frames, on confidence, or on both
        let frames = [0, 0, 1, 12, 12, 24, 24, 48, 60], confidences = [0, 0.5, 0.9, 0.9, 0.95, 0.99, 0.99, 1]
        // Spellings never on screen, and confidences that are not numbers: no scan gives either, but
        // neither may upset which spelling is kept
        var cases: [[Sighting]] = [
            [sighting("TAKE_01.wav", 1, 0, 0, 3, 0.9), sighting("TAKE_O1.wav", 2, 0, 0, 3, 0.5)],
            [sighting("TAKE_O1.wav", 2, 0, 0, 3, 0.5), sighting("TAKE_01.wav", 1, 0, 0, 3, 0.9)],
            [sighting("TAKE_O1.wav", 1, 0, 12, 3, .nan), sighting("TAKE_01.wav", 2, 0, 12, 3, 0.9)],
            [sighting("TAKE_01.wav", 2, 0, 12, 3, 0.9), sighting("TAKE_O1.wav", 1, 0, 12, 3, .nan)],
            [sighting("TAKE_01.wav", 2, 0, 12, 3, .nan), sighting("TAKE_O1.wav", 1, 0, 12, 3, .nan),
             sighting("take_o1.WAV", 1, 0, 12, 3, .nan)],
            [sighting("take_o1.WAV", 2, 0, 12, 3, .nan), sighting("TAKE_O1.wav", 1, 0, 12, 3, 0.9),
             sighting("TAKE_01.wav", 1, 0, 12, 3, .nan)],
        ]
        for index in 0..<80 {
            cases.append((0..<(index % 10)).map { _ in
                sighting(pool[next(pool.count)], 1 + next(3), next(400), frames[next(frames.count)], 1 + next(9),
                         confidences[next(confidences.count)])
            })
        }
        let expected: [Pooled] = try await BurnInPython.json(BurnInReplay.records + """
            from burnin_ocr.scanner import ScanResult
            answers = []
            for accepted, rejected in json.load(sys.stdin):
                result = ScanResult('/media/reference.mov', [Box(0, 0, 0.5, 0.1)], [], 24.0, 480, 60, 3.2)
                result.add_sightings([unsighting(entry) for entry in accepted], [unsighting(entry) for entry in rejected])
                result.merge_variants()
                answers.append({'names': result.names, 'accepted': [sighting(found) for found in result.accepted],
                                'merged': [{'sighting': sighting(found), 'into': name} for found, name in result.merged],
                                'rejected': [sighting(found) for found in result.rejected]})
            print(json.dumps(answers))
            """, input: cases.map { [$0.map(BurnInReplay.SightingAnswer.init), $0.prefix(2).map(BurnInReplay.SightingAnswer.init)] })

        #expect(expected.count == cases.count)
        for (sightings, expected) in zip(cases, expected) {
            let result = makeResult(sightings, rejected: Array(sightings.prefix(2)))
            let pooled = Pooled(names: result.names, accepted: result.accepted.map(BurnInReplay.SightingAnswer.init),
                                merged: result.merged.map(BurnInReplay.MergedAnswer.init),
                                rejected: result.rejected.map(BurnInReplay.SightingAnswer.init))
            #expect(pooled == expected, "\(sightings.map { "\($0.name) box \($0.boxIndex) frames \($0.framesSeen) at \($0.confidence)" })")
        }
    }
}
