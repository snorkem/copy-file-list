import CopyFileListKit
import Foundation
import Testing

@Suite struct ImageSequenceDetectorTests {
    // MARK: The scenarios of tests/test_image_sequences.py

    @Test func findsTheWholeSequenceAndCountsItsGaps() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "ZZ100_501.take_1.", [1001, 1002, 1003, 1005])

        let sequence = try #require(ImageSequenceDetector().detect(frames[1]))

        #expect(sequence.name == "ZZ100_501.take_1")
        #expect(sequence.frames == frames)
        #expect(sequence.directory.path == tree.root.path)
        #expect(sequence.firstFrame == 1001)
        #expect(sequence.lastFrame == 1005)
        #expect(sequence.missingFrames == 1)
    }

    @Test func framesAreInNumberOrderNotNameOrder() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot_", [1, 2, 10], width: 1)

        #expect(ImageSequenceDetector().detect(frames[0])?.frames == frames)
    }

    @Test func hiddenFilesAndMacOSMetadataFilesAreIgnored() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2])
        let metadata = try tree.file("._shot.0001.exr")
        try tree.file(".shot.0003.exr")
        let detector = ImageSequenceDetector()

        #expect(detector.detect(frames[0])?.frames == frames)
        #expect(detector.detect(metadata) == nil)
    }

    @Test func aVersionNumberInTheNameIsNotTheFrameNumber() throws {
        let tree = try TempTree()
        let versionTwo = try tree.sequenceFrames(prefix: "shot_v002.", [1001, 1002])
        try tree.sequenceFrames(prefix: "shot_v003.", [1001, 1002])

        let sequence = try #require(ImageSequenceDetector().detect(versionTwo[0]))

        #expect(sequence.name == "shot_v002")
        #expect(sequence.frames == versionTwo)
    }

    @Test func zeroPaddedFramesOfAnotherWidthAreNotInTheSequence() throws {
        let tree = try TempTree()
        let four = try tree.sequenceFrames(prefix: "shot.", [1, 2], width: 4)
        let five = try tree.sequenceFrames(prefix: "shot.", [3, 4], width: 5)
        let detector = ImageSequenceDetector()

        #expect(detector.detect(four[0])?.frames == four)
        #expect(detector.detect(five[1])?.frames == five)
    }

    @Test func extensionCaseIsIgnoredBetweenFrames() throws {
        let tree = try TempTree()
        let frames = [try tree.file("shot.0001.EXR"), try tree.file("shot.0002.exr")]

        #expect(ImageSequenceDetector().detect(frames[0])?.frames == frames)
    }

    @Test(arguments: [
        ["A001_C001_001.R3D", "A001_C001_002.R3D"],   // a RED spanned clip
        ["clip_001.mov", "clip_002.mov"],
        ["IMG_0001.jpg", "IMG_0002.jpg"],             // photos, not a sequence
        ["IMG_0001.JPEG", "IMG_0002.JPEG"],
    ])
    func numberedFilesOfOtherKindsAreNotSequences(names: [String]) throws {
        let tree = try TempTree()
        let files = try names.map { try tree.file($0) }

        #expect(ImageSequenceDetector().detect(files[0]) == nil)
    }

    @Test func aSingleFrameIsNotASequence() throws {
        let tree = try TempTree()
        let still = try tree.file("still.0001.exr")

        #expect(ImageSequenceDetector().detect(still) == nil)
    }

    @Test func framesNamedOnlyByNumberTakeTheFolderName() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "plate_bg", prefix: "", [1, 2])

        let sequence = try #require(ImageSequenceDetector().detect(frames[0]))

        #expect(sequence.name == "plate_bg")
        #expect(sequence.frames == frames)
    }

    // MARK: Padding, where the app differs from the Python tool

    @Test(arguments: 0..<4)
    func aSequenceCrossingIntoMoreDigitsIsGatheredWholeFromAnyFrame(matched: Int) throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [998, 999, 1000, 1001])

        // In Python, starting from 1000 or 1001 leaves 0998 and 0999 behind
        let sequence = try #require(ImageSequenceDetector().detect(frames[matched]))

        #expect(sequence.frames == frames)
        #expect(sequence.firstFrame == 998)
        #expect(sequence.lastFrame == 1001)
        #expect(sequence.missingFrames == 0)
    }

    @Test func oneDetectorGivesTheSameSequenceFromBothSidesOfTheCrossing() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [998, 999, 1000, 1001])
        let detector = ImageSequenceDetector()

        let fromFullWidth = try #require(detector.detect(frames[2]))
        let fromPadded = try #require(detector.detect(frames[0]))

        #expect(fromFullWidth == fromPadded)
        #expect(fromPadded.frames == frames)
    }

    @Test func aPaddedSequenceLeavesOutFramesWithMoreOrFewerDigits() throws {
        let tree = try TempTree()
        let padded = try tree.sequenceFrames(prefix: "shot.", [8, 9, 10, 11], width: 2)
        try tree.sequenceFrames(prefix: "shot.", [7, 100], width: 1)

        // 10 has no leading zero, but 08 beside it shows the sequence is padded to two digits
        #expect(ImageSequenceDetector().detect(padded[2])?.frames == padded)
        #expect(ImageSequenceDetector().detect(padded[0])?.frames == padded)
    }

    @Test(arguments: 0..<4)
    func anUnpaddedSequenceGathersEveryDigitCount(matched: Int) throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [8, 9, 10, 11], width: 1)

        let sequence = try #require(ImageSequenceDetector().detect(frames[matched]))

        #expect(sequence.frames == frames)
        #expect(sequence.firstFrame == 8)
        #expect(sequence.lastFrame == 11)
    }

    @Test(arguments: 0..<4)
    func paddedFramesOfAnotherWidthAreNotPartOfAnUnpaddedSequence(matched: Int) throws {
        let tree = try TempTree()
        let unpadded = try tree.sequenceFrames(prefix: "shot.", [8, 9, 10, 11], width: 1)
        let threeWide = try tree.sequenceFrames(prefix: "shot.", [12], width: 3)
        let fourWide = try tree.sequenceFrames(prefix: "shot.", [13, 14], width: 4)

        #expect(ImageSequenceDetector().detect(unpadded[matched])?.frames == unpadded)
        #expect(ImageSequenceDetector().detect(fourWide[0])?.frames == fourWide)
        #expect(ImageSequenceDetector().detect(threeWide[0]) == nil)
    }

    @Test func aLoneZeroIsAnUnpaddedFrame() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [0, 1], width: 1)
        try tree.file("shot.00.exr")

        #expect(ImageSequenceDetector().detect(frames[0])?.frames == frames)
    }

    // MARK: What counts as a frame

    @Test(arguments: ["exr", "dpx", "tif", "tiff", "png", "tga", "cin", "dng", "ari"])
    func eachSequenceFormatIsRecognisedWhateverItsCase(format: String) throws {
        for spelling in [format, format.uppercased(), format.capitalized] {
            let tree = try TempTree()
            let frames = [try tree.file("clip.0001.\(spelling)"), try tree.file("clip.0002.\(spelling)")]

            #expect(ImageSequenceDetector().detect(frames[1])?.frames == frames, "\(spelling)")
        }
    }

    @Test func theSequenceFormatsAreTheNineThePythonToolLists() {
        #expect(ImageSequenceDetector.sequenceExtensions
                == [".exr", ".dpx", ".tif", ".tiff", ".png", ".tga", ".cin", ".dng", ".ari"])
    }

    @Test(arguments: ["jpg", "jpeg", "mov", "mxf", "r3d", "wav", "psd", "bmp", "exr2", "ex", "tif_", "xexr"])
    func otherExtensionsAreNotSequenceFormats(format: String) throws {
        let tree = try TempTree()
        let files = [try tree.file("clip.0001.\(format)"), try tree.file("clip.0002.\(format)")]

        #expect(ImageSequenceDetector().detect(files[0]) == nil)
    }

    @Test(arguments: [
        ["shot.exr", "shot2.exr"],                // no number at all in the matched name
        ["shot.0001a.exr", "shot.0002a.exr"],     // the digits are not directly before the extension
        ["shot.0001", "shot.0002"],               // the number is the extension
        ["shot0001exr", "shot0002exr"],           // no extension
        ["shot.0001.exr.", "shot.0002.exr."],     // nothing after the last dot
        [".0001.exr", ".0002.exr"],               // hidden
    ])
    func namesWithoutAFrameNumberBeforeTheExtensionAreNotFrames(names: [String]) throws {
        let tree = try TempTree()
        let files = try names.map { try tree.file($0) }

        #expect(ImageSequenceDetector().detect(files[0]) == nil)
    }

    @Test func theFrameNumberIsTheLastRunOfDigitsBeforeTheExtension() throws {
        let tree = try TempTree()
        let frames = [try tree.file("shot12a34.exr"), try tree.file("shot12a35.exr")]
        try tree.file("shot13a34.exr")

        let sequence = try #require(ImageSequenceDetector().detect(frames[0]))

        #expect(sequence.name == "shot12a")
        #expect(sequence.frames == frames)
        #expect(sequence.firstFrame == 34)
    }

    @Test func thePrefixIsComparedWithoutCase() throws {
        let tree = try TempTree()
        let frames = [try tree.file("Shot.0001.exr"), try tree.file("shot.0002.exr")]

        let fromLower = try #require(ImageSequenceDetector().detect(frames[1]))
        let fromUpper = try #require(ImageSequenceDetector().detect(frames[0]))

        #expect(fromLower.frames == frames)
        #expect(fromUpper.frames == frames)
        // As in Python, the subfolder is spelled the way the matched frame is
        #expect(fromLower.name == "shot")
        #expect(fromUpper.name == "Shot")
    }

    @Test func aFolderNamedLikeAFrameIsNotAFrame() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2])
        try tree.folder("shot.0003.exr")

        #expect(ImageSequenceDetector().detect(frames[0])?.frames == frames)
    }

    @Test func aLinkToAFileIsAFrameAndOtherLinksAreNot() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "seq", prefix: "shot.", [1, 2])
        let target = try tree.file("elsewhere/frame.exr")
        let linked = tree.url("seq/shot.0003.exr")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)
        try FileManager.default.createSymbolicLink(at: tree.url("seq/shot.0004.exr"),
                                                   withDestinationURL: tree.url("elsewhere/nothing.exr"))
        try FileManager.default.createSymbolicLink(at: tree.url("seq/shot.0005.exr"),
                                                   withDestinationURL: tree.url("elsewhere"))

        let sequence = try #require(ImageSequenceDetector().detect(frames[0]))

        #expect(sequence.frames == frames + [linked])
        #expect(sequence.lastFrame == 3)
    }

    @Test func aNumberTooLongToBeAFrameNumberIsNotOne() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "scan_", [1, 2], ext: ".tif", width: 1)
        let stamped = [try tree.file("scan_99999999999999999999998.tif"), try tree.file("scan_99999999999999999999999.tif")]

        #expect(ImageSequenceDetector().detect(stamped[0]) == nil)
        #expect(ImageSequenceDetector().detect(frames[0])?.frames == frames)
    }

    @Test func theLargestNumbersThatFitAreStillCountedWithoutOverflow() throws {
        let tree = try TempTree()
        let frames = [try tree.file("scan_0.tif"), try tree.file("scan_\(Int.max).tif")]

        let sequence = try #require(ImageSequenceDetector().detect(frames[0]))

        #expect(sequence.frames == frames)
        #expect(sequence.lastFrame == Int.max)
        #expect(sequence.missingFrames == Int.max - 1)
    }

    @Test func framesWithAwkwardNamesKeepTheirPaths() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "día 1 #2", prefix: "my shot #1 [v2] 50%; é😀 - ", [1, 2, 3])

        let sequence = try #require(ImageSequenceDetector().detect(frames[1]))

        #expect(sequence.name == "my shot #1 [v2] 50%; é😀")
        #expect(sequence.frames == frames)
        #expect(sequence.frames == frames.map { URL(fileURLWithPath: $0.path) })
    }

    @Test func framesWhoseNamesStoreAnAccentDifferentlyAreOneSequence() throws {
        let tree = try TempTree()
        // The same name with its accent as one character and as a letter plus a mark. Python
        // compares character by character and would keep these apart.
        let names = ["caf\u{00E9}.0001.exr", "cafe\u{0301}.0002.exr", "caf\u{00E9}.0003.exr"]
        for name in names {
            close(open(tree.root.path + "/" + name, O_CREAT | O_WRONLY, 0o644))
        }
        let matched = tree.root.appendingPathComponent("cafe\u{0301}.0003.exr", isDirectory: false)

        let sequence = try #require(ImageSequenceDetector().detect(matched))

        #expect(sequence.frames.map(\.lastPathComponent) == names)
        #expect(sequence.name == "caf\u{00E9}")
        #expect(sequence.frames.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func framesKeepTheirNamesExactlyAsTheDiskHasThem() throws {
        let tree = try TempTree()
        // Made with the system calls, because Foundation would store the accents as letter plus mark
        let folder = tree.root.path + "/sc\u{00E8}ne"
        try #require(mkdir(folder, 0o755) == 0)
        let names = ["caf\u{00E9}.0001.exr", "caf\u{00E9}.0002.exr", "cafe\u{0301}.0003.exr"]
        for name in names {
            close(open(folder + "/" + name, O_CREAT | O_WRONLY, 0o644))
        }
        // FileManager hands out URLs that keep the stored form, where a URL built from a name
        // with appendingPathComponent would not
        let listedFolder = try #require(FileManager.default.contentsOfDirectory(at: tree.root, includingPropertiesForKeys: nil).first)
        let listed = try FileManager.default.contentsOfDirectory(at: listedFolder, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent.suffix(8) < $1.lastPathComponent.suffix(8) }

        let sequence = try #require(ImageSequenceDetector().detect(listed[1]))

        // Swift calls the two forms of an accent equal, so the comparison is made scalar by scalar
        #expect(sequence.frames.map { Array($0.lastPathComponent.unicodeScalars) } == names.map { Array($0.unicodeScalars) })
        #expect(sequence.frames.allSatisfy { $0.path.unicodeScalars.contains("\u{00E8}") })
        #expect(sequence.frames == listed)
    }

    // MARK: Missing frames

    @Test func missingFramesAreTheNumbersAbsentBetweenTheFirstAndTheLast() throws {
        let tree = try TempTree()
        let gappy = try tree.sequenceFrames(in: "gappy", prefix: "shot.", [1, 2, 5, 9])
        let whole = try tree.sequenceFrames(in: "whole", prefix: "shot.", [7, 8, 9])
        let detector = ImageSequenceDetector()

        #expect(detector.detect(gappy[0])?.missingFrames == 5)
        #expect(detector.detect(whole[0])?.missingFrames == 0)
    }

    // MARK: The subfolder name

    @Test(arguments: [
        ("shot.", "shot"),
        ("shot_", "shot"),
        ("shot-", "shot"),
        ("shot ", "shot"),
        ("shot", "shot"),
        ("shot_v002.", "shot_v002"),
        ("a b - .", "a b"),
        ("take.1._-  ", "take.1"),
        ("_shot_", "_shot"),
        ("shot,", "shot,"),
    ])
    func theSubfolderIsThePrefixWithoutItsTrailingSeparators(prefix: String, name: String) throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "plate_bg", prefix: prefix, [1, 2])

        #expect(ImageSequenceDetector().detect(frames[0])?.name == name)
    }

    @Test(arguments: ["_", "-", " ", "__", "-_ ", "_.-"])
    func aPrefixOfOnlySeparatorsFallsBackToTheFolderName(prefix: String) throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "reels/plate_bg", prefix: prefix, [1, 2])

        #expect(ImageSequenceDetector().detect(frames[0])?.name == "plate_bg")
    }

    // MARK: Folder listings

    @Test func aFolderIsListedOnceForTheLengthOfARun() throws {
        let tree = try TempTree()
        let early = try tree.sequenceFrames(prefix: "a.", [1, 2])
        let detector = ImageSequenceDetector()
        #expect(detector.detect(early[0])?.frames == early)

        // Files that arrive after the folder was listed are not seen by the same detector
        let third = try tree.sequenceFrames(prefix: "a.", [3])
        let late = try tree.sequenceFrames(prefix: "b.", [1, 2])

        #expect(detector.detect(early[1])?.frames == early)
        #expect(detector.detect(late[0]) == nil)
        #expect(ImageSequenceDetector().detect(early[0])?.frames == early + third)
        #expect(ImageSequenceDetector().detect(late[0])?.frames == late)
    }

    @Test func sequencesInDifferentFoldersAreKeptApart() throws {
        let tree = try TempTree()
        let first = try tree.sequenceFrames(in: "reel1", prefix: "shot.", [1, 2])
        let second = try tree.sequenceFrames(in: "reel2", prefix: "shot.", [1, 2, 3])
        let detector = ImageSequenceDetector()

        #expect(detector.detect(first[0])?.frames == first)
        #expect(detector.detect(second[0])?.frames == second)
        #expect(detector.detect(first[1])?.directory.path == tree.url("reel1").path)
    }

    @Test func aFolderReachedThroughALinkIsListed() throws {
        let tree = try TempTree()
        try tree.sequenceFrames(in: "raid/footage", prefix: "shot.", [1, 2, 3])
        // A source folder is often a link to where the media really is
        let link = tree.url("footage")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tree.url("raid/footage"))
        let viaLink = ["shot.0001.exr", "shot.0002.exr", "shot.0003.exr"].map {
            link.appendingPathComponent($0, isDirectory: false)
        }

        let sequence = try #require(ImageSequenceDetector().detect(viaLink[1]))

        #expect(sequence.frames.map(\.path) == viaLink.map(\.path))
        #expect(sequence.directory.path == link.path)
    }

    @Test func aFolderThatCannotBeListedHasNoSequences() throws {
        let tree = try TempTree()
        let log = RecordingLog()
        let gone = tree.url("gone").path

        #expect(ImageSequenceDetector(log: log).detect(tree.url("gone/shot.0001.exr")) == nil)

        #expect(log.messages.isEmpty)
        // The wording of the reason is Python's, as the rest of the debug line is
        #expect(log.debugMessages == ["Could not list directory \(gone): [Errno 2] No such file or directory: '\(gone)'"])
    }

    @Test func aFileWhereTheFolderShouldBeIsReportedAndHasNoSequences() throws {
        let tree = try TempTree()
        let log = RecordingLog()
        let file = try tree.file("not_a_folder").path

        #expect(ImageSequenceDetector(log: log).detect(tree.url("not_a_folder/shot.0001.exr")) == nil)

        #expect(log.debugMessages == ["Could not list directory \(file): [Errno 20] Not a directory: '\(file)'"])
    }
}
