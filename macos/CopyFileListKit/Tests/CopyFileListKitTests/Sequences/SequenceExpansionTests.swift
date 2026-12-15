import CopyFileListKit
import Foundation
import Testing

@Suite struct SequenceExpansionTests {
    /// Expands with a fresh detector and no filters.
    private func expand(_ files: [URL], log: any RunLogging = NoLog()) -> SequenceExpansion {
        expandImageSequences(files, detector: ImageSequenceDetector(), isExcluded: { _ in false },
                             isTooLarge: { _ in false }, log: log)
    }

    /// Where each file lands inside a destination, sorted, as the Python tests list a destination.
    private func destinationPaths(_ expansion: SequenceExpansion) -> [String] {
        expansion.files.map { file in
            [expansion.subfolders[file], file.lastPathComponent].compactMap { $0 }.joined(separator: "/")
        }.sorted()
    }

    // MARK: The scenarios of tests/test_image_sequences.py

    @Test func aSequenceGoesIntoASubfolderNamedAfterIt() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "shots", prefix: "ZZ100_501.take_1.", [1001, 1002, 1003])
        try tree.file("shots/._ZZ100_501.take_1.1001.exr")
        let clip = try tree.file("clip.mov")

        let expansion = expand([frames[0], clip])

        #expect(destinationPaths(expansion) == [
            "ZZ100_501.take_1/ZZ100_501.take_1.1001.exr",
            "ZZ100_501.take_1/ZZ100_501.take_1.1002.exr",
            "ZZ100_501.take_1/ZZ100_501.take_1.1003.exr",
            "clip.mov",
        ])
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.frameCount == 3)
    }

    @Test func severalFramesOfOneSequenceExpandOnce() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])

        let expansion = expand([frames[0], frames[2]])

        #expect(expansion.files == frames)
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.frameCount == 3)
    }

    @Test func missingFramesAreLogged() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 5])
        let log = RecordingLog()

        _ = expand([frames[0]], log: log)

        #expect(log.consoleMessages == [
            "Image sequence: shot (3 frames, 1-5) in \(tree.root.path) -> shot/",
            "  WARNING: 2 frames missing between 1 and 5",
        ])
    }

    @Test func jpegFilesAreCopiedAlone() throws {
        let tree = try TempTree()
        let photo = try tree.file("IMG_0001.jpg")
        try tree.file("IMG_0002.jpg")
        let log = RecordingLog()

        let expansion = expand([photo], log: log)

        #expect(expansion.files == [photo])
        #expect(destinationPaths(expansion) == ["IMG_0001.jpg"])
        #expect(expansion.sequenceCount == 0)
        #expect(expansion.frameCount == 0)
        #expect(log.messages.isEmpty)
    }

    @Test func excludePatternsApplyToTheOtherFrames() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])

        let expansion = expandImageSequences([frames[0]], detector: ImageSequenceDetector(),
                                             isExcluded: { $0.lastPathComponent == "shot.0003.exr" },
                                             isTooLarge: { _ in false })

        #expect(destinationPaths(expansion) == ["shot/shot.0001.exr", "shot/shot.0002.exr"])
        #expect(expansion.excluded == 1)
        #expect(expansion.frameCount == 2)
    }

    @Test func withImageSequencesOffTheMatchedFileIsCopiedAlone() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])

        // The option is the caller's: with it off the matched files are used as they are
        let unexpanded = SequenceExpansion(files: [frames[1]])

        #expect(destinationPaths(unexpanded) == ["shot.0002.exr"])
        #expect(unexpanded.sequenceCount == 0)
        #expect(unexpanded.frameCount == 0)
        #expect(unexpanded.excluded == 0)
        #expect(unexpanded.tooLarge == 0)
    }

    // MARK: The list of files

    @Test func aMatchedFrameIsReplacedByItsSequenceWhereItStoodInTheList() throws {
        let tree = try TempTree()
        let before = try tree.file("a/before.mov")
        let frames = try tree.sequenceFrames(in: "shots", prefix: "shot.", [1, 2, 3, 4])
        let after = try tree.file("b/after.wav")

        // The last frame was the one matched, and the frames still come out in frame order
        let expansion = expand([before, frames[3], after])

        #expect(expansion.files == [before] + frames + [after])
    }

    @Test func aSecondMatchedFrameOfASequenceAddsNothing() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "shots", prefix: "shot.", [1, 2, 3])
        let clip = try tree.file("clip.mov")
        let log = RecordingLog()

        let expansion = expand([frames[2], clip, frames[0], frames[1]], log: log)

        #expect(expansion.files == frames + [clip])
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.frameCount == 3)
        #expect(log.messages.count == 1)
    }

    @Test func filesThatAreNotFramesPassThroughUntouched() throws {
        let tree = try TempTree()
        let files = [
            try tree.file("clip.mov"),
            try tree.file("A001_C001_001.R3D"),
            try tree.file("still.0001.exr"),      // a frame with no others beside it
            try tree.file("notes.txt"),
        ]
        try tree.file("A001_C001_002.R3D")
        let log = RecordingLog()

        var asked: [URL] = []
        let expansion = expandImageSequences(files, detector: ImageSequenceDetector(),
                                             isExcluded: { asked.append($0); return true },
                                             isTooLarge: { asked.append($0); return true }, log: log)

        #expect(expansion.files == files)
        #expect(expansion.subfolders.isEmpty)
        #expect(expansion.sequenceCount == 0)
        #expect(expansion.frameCount == 0)
        #expect(expansion.excluded == 0)
        #expect(expansion.tooLarge == 0)
        // The search has already filtered the matched files. Only added frames are filtered here.
        #expect(asked.isEmpty)
        #expect(log.messages.isEmpty)
    }

    @Test func aFileMatchedTwiceIsStillListedTwice() throws {
        let tree = try TempTree()
        let clip = try tree.file("clip.mov")

        // Dropping repeats of a matched file is left to the copy plan, as in Python
        #expect(expand([clip, clip]).files == [clip, clip])
    }

    @Test func twoSequencesInOneListAreExpandedSeparately() throws {
        let tree = try TempTree()
        let first = try tree.sequenceFrames(in: "shots", prefix: "shot_a.", [1, 2])
        let second = try tree.sequenceFrames(in: "shots", prefix: "shot_b.", [1, 2, 3])
        let third = try tree.sequenceFrames(in: "plates/plate_bg", prefix: "", [10, 11])
        let log = RecordingLog()

        let expansion = expand([second[1], third[0], first[0]], log: log)

        #expect(expansion.files == second + third + first)
        #expect(expansion.sequenceCount == 3)
        #expect(expansion.frameCount == 7)
        #expect(log.consoleMessages == [
            "Image sequence: shot_b (3 frames, 1-3) in \(tree.url("shots").path) -> shot_b/",
            "Image sequence: plate_bg (2 frames, 10-11) in \(tree.url("plates/plate_bg").path) -> plate_bg/",
            "Image sequence: shot_a (2 frames, 1-2) in \(tree.url("shots").path) -> shot_a/",
        ])
    }

    @Test func aSequenceCrossingIntoMoreDigitsCountsOnceWhenBothSidesWereMatched() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [998, 999, 1000, 1001])

        // In Python these two matches are two sequences, the second holding only 1000 and 1001
        let expansion = expand([frames[2], frames[0]])

        #expect(expansion.files == frames)
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.frameCount == 4)
    }

    @Test func aMatchedFrameKeepsTheURLItCameWith() throws {
        let tree = try TempTree()
        // A semicolon or a precomposed accent gives a file two URLs that are not equal: the one
        // FileManager lists it by and the one built from its name. Both lead to the file.
        for number in 1...3 {
            let path = tree.root.path + "/caf\u{00E9}; take.000\(number).exr"
            close(open(path, O_CREAT | O_WRONLY, 0o644))
        }
        let listed = try FileManager.default.contentsOfDirectory(at: tree.root, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try #require(listed.count == 3)

        var asked: [String] = []
        let expansion = expandImageSequences([listed[1], listed[2]], detector: ImageSequenceDetector(),
                                             isExcluded: { asked.append($0.lastPathComponent); return false },
                                             isTooLarge: { _ in false })

        #expect(expansion.files.map(\.path) == listed.map(\.path))
        #expect(expansion.files[1] == listed[1])
        #expect(expansion.subfolders[listed[1]] == "caf\u{00E9}; take")
        #expect(Set(expansion.subfolders.keys) == Set(expansion.files))
        // The matched frame was recognised among the frames, so only the other two were filtered
        #expect(asked == [listed[0].lastPathComponent, listed[2].lastPathComponent])
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func aFolderWrittenTwoWaysIsStillOneFolder() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "reel; one", prefix: "shot.", [1, 2, 3])
        // FileManager writes the semicolon of a name as %3B, which makes a URL that is not equal
        // to the one built from the name
        let escaped = try #require(URL(string: frames[0].absoluteString.replacingOccurrences(of: ";", with: "%3B")))
        try #require(escaped != frames[0] && escaped.path == frames[0].path)
        let log = RecordingLog()

        let expansion = expand([escaped, frames[2]], log: log)

        #expect(expansion.files.map(\.path) == frames.map(\.path))
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.frameCount == 3)
        #expect(log.messages.count == 1)
    }

    // MARK: The subfolders

    @Test func everyFrameOfASequenceIsMappedToItsSubfolderAndNothingElseIs() throws {
        let tree = try TempTree()
        let shot = try tree.sequenceFrames(in: "shots", prefix: "shot_v002.", [1, 2])
        let plate = try tree.sequenceFrames(in: "plate_bg", prefix: "", [1, 2])
        let clip = try tree.file("shots/clip.mov")

        let expansion = expand([shot[0], clip, plate[1]])

        #expect(expansion.subfolders == [
            shot[0]: "shot_v002", shot[1]: "shot_v002",
            plate[0]: "plate_bg", plate[1]: "plate_bg",
        ])
    }

    // MARK: The run's filters

    @Test func excludedAndTooLargeFramesAreDroppedAndCounted() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3, 4, 5, 6])
        let excluded: Set<String> = ["shot.0002.exr", "shot.0005.exr"]
        let tooLarge: Set<String> = ["shot.0004.exr"]
        let log = RecordingLog()

        let expansion = expandImageSequences([frames[2]], detector: ImageSequenceDetector(),
                                             isExcluded: { excluded.contains($0.lastPathComponent) },
                                             isTooLarge: { tooLarge.contains($0.lastPathComponent) }, log: log)

        #expect(expansion.files == [frames[0], frames[2], frames[5]])
        #expect(Set(expansion.subfolders.keys) == [frames[0], frames[2], frames[5]])
        #expect(expansion.excluded == 2)
        #expect(expansion.tooLarge == 1)
        #expect(expansion.sequenceCount == 1)
        #expect(expansion.frameCount == 3)
        // The log counts the frames kept, and still gives the whole range
        #expect(log.consoleMessages == ["Image sequence: shot (3 frames, 1-6) in \(tree.root.path) -> shot/"])
    }

    @Test func theMatchedFrameIsKeptWhateverTheFiltersSay() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])

        var asked: [URL] = []
        let expansion = expandImageSequences([frames[1]], detector: ImageSequenceDetector(),
                                             isExcluded: { asked.append($0); return true },
                                             isTooLarge: { _ in true })

        #expect(expansion.files == [frames[1]])
        #expect(expansion.subfolders == [frames[1]: "shot"])
        #expect(expansion.excluded == 2)
        #expect(expansion.frameCount == 1)
        // It passed the filters when it was matched, so it is not put to them again
        #expect(asked == [frames[0], frames[2]])
    }

    @Test func aFrameThatIsBothExcludedAndTooLargeCountsAsExcluded() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2])

        var sized: [URL] = []
        let expansion = expandImageSequences([frames[0]], detector: ImageSequenceDetector(),
                                             isExcluded: { _ in true },
                                             isTooLarge: { sized.append($0); return true })

        #expect(expansion.excluded == 1)
        #expect(expansion.tooLarge == 0)
        #expect(sized.isEmpty)
    }

    @Test func aSecondMatchedFrameThatTheFiltersDroppedStaysDropped() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])

        // Cannot happen when the search and the expansion share their filters, but Python settles
        // a sequence's frames at its first matched frame and so does this
        let expansion = expandImageSequences([frames[0], frames[2]], detector: ImageSequenceDetector(),
                                             isExcluded: { $0.lastPathComponent == "shot.0003.exr" },
                                             isTooLarge: { _ in false })

        #expect(expansion.files == [frames[0], frames[1]])
        #expect(expansion.excluded == 1)
    }

    // MARK: The size limit given in megabytes

    @Test func framesOverTheSizeLimitAreDroppedAndCounted() throws {
        let tree = try TempTree()
        let megabyte = 1024 * 1024
        let frames = [
            try tree.file("shot.0001.exr", bytes: 2 * megabyte + 1),   // the matched frame, kept anyway
            try tree.file("shot.0002.exr", bytes: 2 * megabyte),       // exactly the limit is allowed
            try tree.file("shot.0003.exr", bytes: 2 * megabyte + 1),
            try tree.file("shot.0004.exr", bytes: 10),
        ]

        let expansion = expandImageSequences([frames[0]], detector: ImageSequenceDetector(),
                                             isExcluded: { _ in false }, maxSizeMB: 2)

        #expect(expansion.files == [frames[0], frames[1], frames[3]])
        #expect(expansion.tooLarge == 1)
        #expect(expansion.excluded == 0)
        #expect(expansion.frameCount == 3)
    }

    @Test(arguments: [nil, 0] as [Int?])
    func withoutASizeLimitNoSizeIsRead(limit: Int?) throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])
        let detector = ImageSequenceDetector()
        _ = detector.detect(frames[0])
        try FileManager.default.removeItem(at: frames[2])

        let expansion = expandImageSequences([frames[0]], detector: detector, isExcluded: { _ in false },
                                             maxSizeMB: limit)

        #expect(expansion.files == frames)
        #expect(expansion.tooLarge == 0)
    }

    @Test func aFrameWhoseSizeCannotBeReadIsDroppedWithoutBeingCounted() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])
        let detector = ImageSequenceDetector()
        // The folder is listed while all three frames are there, and one is gone before its size is read
        _ = detector.detect(frames[0])
        try FileManager.default.removeItem(at: frames[2])

        let expansion = expandImageSequences([frames[0]], detector: detector, isExcluded: { _ in false },
                                             maxSizeMB: 1)

        #expect(expansion.files == [frames[0], frames[1]])
        #expect(expansion.tooLarge == 0)
        #expect(expansion.excluded == 0)
        #expect(expansion.frameCount == 2)
    }

    @Test func theSizeOfALinkedFrameIsTheSizeOfWhatItPointsAt() throws {
        let tree = try TempTree()
        let megabyte = 1024 * 1024
        let frames = try tree.sequenceFrames(in: "seq", prefix: "shot.", [1, 2])
        let large = try tree.file("elsewhere/large.exr", bytes: megabyte + 1)
        try FileManager.default.createSymbolicLink(at: tree.url("seq/shot.0003.exr"), withDestinationURL: large)

        let expansion = expandImageSequences([frames[0]], detector: ImageSequenceDetector(),
                                             isExcluded: { _ in false }, maxSizeMB: 1)

        #expect(expansion.files == frames)
        #expect(expansion.tooLarge == 1)
    }

    @Test func excludedFramesAreNotSizedAgainstTheLimit() throws {
        let tree = try TempTree()
        let megabyte = 1024 * 1024
        let frames = [
            try tree.file("shot.0001.exr"),
            try tree.file("shot.0002.exr", bytes: megabyte + 1),
            try tree.file("shot.0003.exr", bytes: megabyte + 1),
        ]

        let expansion = expandImageSequences([frames[0]], detector: ImageSequenceDetector(),
                                             isExcluded: { $0.lastPathComponent == "shot.0002.exr" },
                                             maxSizeMB: 1)

        #expect(expansion.files == [frames[0]])
        #expect(expansion.excluded == 1)
        #expect(expansion.tooLarge == 1)
    }

    // MARK: The log

    @Test func oneMissingFrameIsReportedInTheSingular() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "shots", prefix: "ZZ100_501.take_1.", [1001, 1002, 1003, 1005])
        let log = RecordingLog()

        _ = expand([frames[1]], log: log)

        #expect(log.consoleMessages == [
            "Image sequence: ZZ100_501.take_1 (4 frames, 1001-1005) in \(tree.url("shots").path) -> ZZ100_501.take_1/",
            "  WARNING: 1 frame missing between 1001 and 1005",
        ])
        #expect(log.fileOnlyMessages.isEmpty)
        #expect(log.debugMessages.isEmpty)
    }

    @Test func aWholeSequenceIsLoggedWithoutAWarning() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot_", [8, 9, 10, 11], width: 1)
        let log = RecordingLog()

        _ = expand([frames[3]], log: log)

        #expect(log.messages == ["Image sequence: shot (4 frames, 8-11) in \(tree.root.path) -> shot/"])
    }
}
