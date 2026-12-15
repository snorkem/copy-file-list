import CopyFileListKit
import Foundation
import Testing

/// Runs the Python tool's sequence code on the same folders and expects the same answers.
@Suite(.enabled(if: PythonReference.isAvailable))
struct ImageSequencePythonParityTests {
    // MARK: The detector

    /// A sequence as either tool reports it, with paths as text.
    private struct Found: Decodable, Equatable {
        var name: String
        var frames: [String]
        var first: Int
        var last: Int
        var missing: Int
    }

    /// What Python's `ImageSequenceDetector.detect` returns for each path, each from a fresh detector.
    private func pythonDetect(_ files: [URL], in tree: TempTree) throws -> [Found?] {
        try PythonReference.json([Found?].self, """
            import json
            import copy_file_list
            logger = copy_file_list.Logger(sys.argv[1], dry_run=True)
            found = []
            for path in sys.argv[2:]:
                sequence = copy_file_list.ImageSequenceDetector(logger).detect(path)
                found.append(None if sequence is None else {
                    'name': sequence.name, 'frames': sequence.frames, 'first': sequence.first_frame,
                    'last': sequence.last_frame, 'missing': sequence.missing_frames})
            print(json.dumps(found))
            """, arguments: [tree.url("log.txt").path] + files.map(\.path))
    }

    private func swiftDetect(_ file: URL) -> Found? {
        ImageSequenceDetector().detect(file).map { sequence in
            Found(name: sequence.name, frames: sequence.frames.map(\.path), first: sequence.firstFrame,
                  last: sequence.lastFrame, missing: sequence.missingFrames)
        }
    }

    /// Folders, the files in them, and the files to ask about. None of these meets the padding
    /// rule the app changed.
    private static let folders: [(name: String, files: [String], matched: [String])] = [
        ("padded", ["shot.0001.exr", "shot.0002.exr", "shot.0003.exr", "shot.0004.exr"], ["shot.0002.exr"]),
        ("gaps", ["ZZ100_501.take_1.1001.exr", "ZZ100_501.take_1.1002.exr", "ZZ100_501.take_1.1003.exr",
                  "ZZ100_501.take_1.1005.exr"], ["ZZ100_501.take_1.1002.exr"]),
        ("unpadded", ["shot_1.exr", "shot_2.exr", "shot_10.exr"], ["shot_10.exr", "shot_1.exr"]),
        ("hidden", ["shot.0001.exr", "shot.0002.exr", "._shot.0001.exr", ".shot.0003.exr"],
         ["shot.0001.exr", "._shot.0001.exr"]),
        ("versions", ["shot_v002.1001.exr", "shot_v002.1002.exr", "shot_v003.1001.exr", "shot_v003.1002.exr"],
         ["shot_v002.1001.exr"]),
        ("widths", ["shot.0001.exr", "shot.0002.exr", "shot.00003.exr", "shot.00004.exr"],
         ["shot.0001.exr", "shot.00004.exr"]),
        ("extension case", ["shot.0001.EXR", "shot.0002.exr", "shot.0003.Exr"], ["shot.0001.EXR", "shot.0002.exr"]),
        ("photos", ["IMG_0001.jpg", "IMG_0002.jpg", "IMG_0001.JPEG", "IMG_0002.JPEG"],
         ["IMG_0001.jpg", "IMG_0001.JPEG"]),
        ("clips", ["A001_C001_001.R3D", "A001_C001_002.R3D", "clip_001.mov", "clip_002.mov"],
         ["A001_C001_001.R3D", "clip_001.mov"]),
        ("single", ["still.0001.exr", "other.0001.exr"], ["still.0001.exr"]),
        ("plate_bg", ["0001.dpx", "0002.dpx", "0004.dpx"], ["0002.dpx"]),
        ("separators only", ["_0001.tga", "_0002.tga", "- 7.cin", "- 8.cin"], ["_0001.tga", "- 8.cin"]),
        ("trailing separators", ["a b - .0001.tif", "a b - .0002.tif", "take.1._-0001.tiff", "take.1._-0002.tiff"],
         ["a b - .0001.tif", "take.1._-0002.tiff"]),
        ("prefix case", ["Shot.0001.exr", "shot.0002.exr", "SHOT.0003.exr"],
         ["shot.0002.exr", "Shot.0001.exr", "SHOT.0003.exr"]),
        ("mixed", ["shot.8.exr", "shot.9.exr", "shot.10.exr", "shot.11.exr", "shot.012.exr", "shot.0013.exr",
                   "shot.0014.exr"], ["shot.8.exr", "shot.10.exr", "shot.0013.exr", "shot.012.exr"]),
        ("crossing", ["shot.0998.exr", "shot.0999.exr", "shot.1000.exr", "shot.1001.exr"],
         ["shot.0998.exr", "shot.0999.exr"]),
        ("zero", ["shot.0.exr", "shot.1.exr", "shot.00.exr", "shot.01.exr"], ["shot.0.exr", "shot.00.exr"]),
        ("digits in name", ["shot12a34.png", "shot12a35.png", "shot13a34.png"], ["shot12a34.png"]),
        ("accents día 1 #2", ["día é😀 [v2] 50%.0001.png", "día é😀 [v2] 50%.0002.png"],
         ["día é😀 [v2] 50%.0002.png"]),
        ("other scripts", ["shot.１.ari", "shot.２.ari", "shot.1.ari"], ["shot.１.ari", "shot.1.ari"]),
        ("not there", ["shot.0001.exr", "shot.0002.exr"], ["shot.0009.exr", "shot.0002.dpx"]),
        ("not frames", ["shot.exr", "shot2a.exr", "shot.0001", "shot.0002", "shot.0001.exr.", "shot.0002.exr."],
         ["shot.exr", "shot.0001", "shot.0001.exr."]),
        ("line break", ["a\nb.0001.exr", "a\nb.0002.exr"], ["a\nb.0001.exr"]),
    ]

    @Test func theDetectorFindsWhatPythonFinds() throws {
        let tree = try TempTree()
        var matched: [URL] = []
        for folder in Self.folders {
            for file in folder.files { try tree.file("\(folder.name)/\(file)") }
            matched += folder.matched.map { tree.url("\(folder.name)/\($0)") }
        }

        let expected = try pythonDetect(matched, in: tree)

        try #require(expected.count == matched.count)
        // Enough of these must be sequences for the comparison to mean something
        #expect(expected.compactMap { $0 }.count >= 20)
        for (file, found) in zip(matched, expected) {
            #expect(swiftDetect(file) == found, "\(file.path)")
        }
    }

    @Test func linksAndFoldersAreJudgedAsPythonJudgesThem() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(in: "seq", prefix: "shot.", [1, 2])
        let target = try tree.file("elsewhere/frame.exr")
        let manager = FileManager.default
        try manager.createSymbolicLink(at: tree.url("seq/shot.0003.exr"), withDestinationURL: target)
        try manager.createSymbolicLink(at: tree.url("seq/shot.0004.exr"), withDestinationURL: tree.url("elsewhere/nothing.exr"))
        try manager.createSymbolicLink(at: tree.url("seq/shot.0005.exr"), withDestinationURL: tree.url("elsewhere"))
        try tree.folder("seq/shot.0006.exr")
        let viaLink = tree.url("linked")
        try manager.createSymbolicLink(at: viaLink, withDestinationURL: tree.url("seq"))
        let asked = [frames[0], tree.url("seq/shot.0003.exr"), viaLink.appendingPathComponent("shot.0002.exr")]

        let expected = try pythonDetect(asked, in: tree)

        #expect(expected[0]?.frames.count == 3)
        for (file, found) in zip(asked, expected) {
            #expect(swiftDetect(file) == found, "\(file.path)")
        }
    }

    @Test func onlyTheCrossingFromTheFullWidthSideDiffersFromPython() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [998, 999, 1000, 1001])

        let python = try pythonDetect([frames[0], frames[2]], in: tree)

        // From 0998 the two tools agree. From 1000 Python leaves 0998 and 0999 behind, which is
        // the behaviour the app was asked not to copy.
        #expect(swiftDetect(frames[0]) == python[0])
        #expect(python[1]?.frames == [frames[2].path, frames[3].path])
        #expect(swiftDetect(frames[2])?.frames == frames.map(\.path))
        #expect(swiftDetect(frames[2]) == swiftDetect(frames[0]))
    }

    @Test func theSequenceFormatsAreTheOnesPythonLists() throws {
        let expected = try PythonReference.json([String].self, """
            import json
            import copy_file_list
            print(json.dumps(sorted(copy_file_list.ImageSequenceDetector.SEQUENCE_EXTENSIONS)))
            """)

        #expect(ImageSequenceDetector.sequenceExtensions.sorted() == expected)
    }

    // MARK: The expansion

    /// What `FileProcessor._expand_image_sequences` leaves behind.
    private struct Expanded: Decodable {
        struct Line: Decodable, Equatable {
            var message: String
            var console: Bool
        }

        /// The files of every pattern in order, each path once, which is how the copy loop reads them.
        var files: [String]
        var subfolders: [String: String]
        var sequences: Int
        var frames: Int
        var excluded: Int
        var tooLarge: Int
        var log: [Line]
    }

    /// Runs Python's expansion on matches grouped by pattern, as the Python tool holds them.
    ///
    /// - Parameter vanishing: A frame to delete once Python has listed its folder.
    private func pythonExpand(_ matched: [(pattern: String, files: [URL])], exclude: [String], maxSizeMB: Int,
                              vanishing: URL? = nil) throws -> Expanded {
        let request: [String: Any] = [
            "matched": matched.map { [$0.pattern, $0.files.map(\.path)] as [Any] },
            "exclude": exclude,
            "max_size": maxSizeMB,
            "vanishing": vanishing?.path as Any? ?? NSNull(),
        ]
        let input = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        return try PythonReference.json(Expanded.self, """
            import json, os
            import copy_file_list

            class Lines:
                def __init__(self):
                    self.lines = []
                def log(self, message, console=True):
                    self.lines.append({'message': message, 'console': console})
                def debug(self, message):
                    pass

            request = json.load(sys.stdin)
            log = Lines()
            processor = copy_file_list.FileProcessor.__new__(copy_file_list.FileProcessor)
            processor.logger = log
            processor.sequence_detector = copy_file_list.ImageSequenceDetector(log)
            processor.file_finder = copy_file_list.FileFinder(log)
            processor.max_size = request['max_size']
            processor.image_sequences = 0
            processor.image_sequence_frames = 0
            if request['vanishing']:
                processor.sequence_detector.detect(request['matched'][0][1][0])
                os.remove(request['vanishing'])

            matched = {pattern: (files, True) for pattern, files in request['matched']}
            subfolders = processor._expand_image_sequences(matched, request['exclude'])

            # FileProcessor.run reads the patterns in order and skips a source path it has already seen
            files = []
            for found, _ in matched.values():
                for path in found:
                    if path not in files:
                        files.append(path)
            print(json.dumps({
                'files': files, 'subfolders': subfolders, 'sequences': processor.image_sequences,
                'frames': processor.image_sequence_frames, 'excluded': processor.file_finder.excluded_files,
                'tooLarge': processor.file_finder.size_exceeded_files, 'log': log.lines}))
            """, input: input)
    }

    /// Each path once, in the order first seen.
    private func withoutRepeats(_ files: [URL]) -> [String] {
        var seen: Set<String> = []
        return files.map(\.path).filter { seen.insert($0).inserted }
    }

    private func expectSame(_ expansion: SequenceExpansion, _ log: RecordingLog, as python: Expanded,
                            sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(withoutRepeats(expansion.files) == python.files, sourceLocation: sourceLocation)
        let subfolders = Dictionary(uniqueKeysWithValues: expansion.subfolders.map { ($0.key.path, $0.value) })
        #expect(subfolders == python.subfolders, sourceLocation: sourceLocation)
        #expect(expansion.sequenceCount == python.sequences, sourceLocation: sourceLocation)
        #expect(expansion.frameCount == python.frames, sourceLocation: sourceLocation)
        #expect(expansion.excluded == python.excluded, sourceLocation: sourceLocation)
        #expect(expansion.tooLarge == python.tooLarge, sourceLocation: sourceLocation)
        #expect(log.lines.map { Expanded.Line(message: $0.message, console: $0.console) } == python.log,
                sourceLocation: sourceLocation)
    }

    @Test func aFlatListExpandsToWhatPythonMakesOfTheSameMatchesGroupedByPattern() throws {
        let tree = try TempTree()
        let megabyte = 1024 * 1024
        let shot = [
            try tree.file("shots/shot.0001.exr"),
            try tree.file("shots/shot.0002.exr"),
            try tree.file("shots/shot.0003.exr"),                         // excluded by name
            try tree.file("shots/shot.0004.exr", bytes: megabyte + 1),    // over the limit
            try tree.file("shots/shot.0005.exr", bytes: megabyte),        // exactly the limit
        ]
        let other = try tree.sequenceFrames(in: "shots", prefix: "other_a.", [1, 2, 5], ext: ".dpx", width: 1)
        let plate = try tree.sequenceFrames(in: "plates/plate_bg", prefix: "", [10, 11], ext: ".tif")
        let still = try tree.file("stills/still.0001.exr")
        let clip = try tree.file("clip.mov")
        let notes = try tree.file("notes.txt")
        let matched: [(pattern: String, files: [URL])] = [
            ("shot.0002.exr", [shot[1]]),
            ("clip", [clip]),
            ("shot.0005", [shot[4]]),               // a second frame of a sequence, under another pattern
            ("other*", [other[1], other[0]]),       // two frames of a sequence under one pattern
            ("001", [plate[0], still]),
            ("clip.mov", [clip]),                   // a file two patterns matched
            ("nothing", []),
            ("notes", [notes]),
        ]
        let exclude = ["shot.0003.exr"]

        let python = try pythonExpand(matched, exclude: exclude, maxSizeMB: 1)

        // The case is only worth comparing if Python did all of these things in it
        #expect(python.sequences == 3)
        #expect(python.excluded == 1)
        #expect(python.tooLarge == 1)
        #expect(python.log.contains { $0.message.contains("WARNING") })

        let flat = matched.flatMap(\.files)
        let isExcluded = { (file: URL) in exclude.contains(file.lastPathComponent) }

        let withLimit = RecordingLog()
        expectSame(expandImageSequences(flat, detector: ImageSequenceDetector(), isExcluded: isExcluded,
                                        maxSizeMB: 1, log: withLimit), withLimit, as: python)

        let withFilters = RecordingLog()
        expectSame(expandImageSequences(flat, detector: ImageSequenceDetector(), isExcluded: isExcluded,
                                        isTooLarge: { $0.lastPathComponent == "shot.0004.exr" }, log: withFilters),
                   withFilters, as: python)
    }

    @Test func aFrameWhoseSizeCannotBeReadIsTreatedAsPythonTreatsIt() throws {
        let tree = try TempTree()
        let frames = try tree.sequenceFrames(prefix: "shot.", [1, 2, 3])

        let python = try pythonExpand([("shot.0001.exr", [frames[0]])], exclude: [], maxSizeMB: 1, vanishing: frames[2])
        #expect(python.files == [frames[0].path, frames[1].path])
        #expect(python.tooLarge == 0)

        // Python removed the frame after listing the folder. Put it back and do the same here.
        try tree.file("shot.0003.exr")
        let detector = ImageSequenceDetector()
        _ = detector.detect(frames[0])
        try FileManager.default.removeItem(at: frames[2])
        let log = RecordingLog()

        expectSame(expandImageSequences([frames[0]], detector: detector, isExcluded: { _ in false }, maxSizeMB: 1,
                                        log: log), log, as: python)
    }
}
