import CopyFileListKit
import Foundation

/// Pretend videos made by the Python test helpers, for running the Swift engine on the very same
/// pixels as the Python one.
///
/// Python writes the brightness of every frame to a file and prints what its own engine made of
/// them. The pretend text there is numpy's, not `PretendFrames.text`, so the block of each text
/// comes across too and a `FakeTextReader` is built from those.
enum BurnInReplay {
    /// One pretend video and what the Python tool made of it. `Answer` is whatever the scenario's Python printed.
    struct Scenario<Answer: Decodable>: Decodable {
        var name: String
        var width: Int
        var height: Int
        var frameCount: Int
        /// Where the first frame starts in the file of frames.
        var offset: Int
        /// Each text the frames may hold, and the hex of its block's bytes, row by row.
        var blocks: [String: String]
        var answer: Answer
    }

    /// Python that turns sightings and detected fields into JSON and back.
    static let records = #"""
        from burnin_ocr.autodetect import DetectedField
        from burnin_ocr.regions import Box
        from burnin_ocr.tracker import Sighting

        def sighting(found):
            return {'name': found.name, 'boxIndex': found.box_index, 'firstFrame': found.first_frame,
                    'framesSeen': found.frames_seen, 'reads': found.reads, 'confidence': bits(found.confidence)}

        def unsighting(entry):
            return Sighting(entry['name'], entry['boxIndex'], entry['firstFrame'], entry['framesSeen'], entry['reads'],
                            unbits(entry['confidence']))

        def field(found):
            return {'box': [bits(value) for value in found.box], 'kind': found.kind, 'seenIn': found.seen_in,
                    'samples': found.samples, 'example': found.example}

        def unfield(entry):
            return DetectedField(Box(*map(unbits, entry['box'])), entry['kind'], entry['seenIn'], entry['samples'], entry['example'])

        """#

    /// Python shared by every replay: writing frames out and describing the texts.
    ///
    /// It is a raw string, so the Python in it is written just as it would be in a file.
    static let python = records + #"""
        import numpy
        from burnin_helpers import FakeEngine, FakeReader, draw_frame, pretend_text
        from burnin_ocr.regions import Box, format_box

        frames_file = open(sys.argv[1], 'wb')
        written = 0

        def brightness(frame):
            """What the Swift engine is given for a frame: its brightest colour channel."""
            return frame.max(axis=2) if frame.ndim == 3 else frame

        def scenario(name, frames, texts, answer):
            """Write the frames out and describe the scenario."""
            global written
            offset = written
            for frame in frames:
                plane = numpy.ascontiguousarray(brightness(frame), dtype=numpy.uint8)
                frames_file.write(plane.tobytes())
                written += plane.size
            height, width = frames[0].shape[:2]
            return {'name': name, 'width': width, 'height': height, 'frameCount': len(frames), 'offset': offset,
                    'blocks': {text: pretend_text(text).tobytes().hex() for text in texts}, 'answer': answer}

        """#

    /// Runs replay Python and returns its scenarios with their frames.
    ///
    /// - Parameter code: Python that builds a list of `scenario(...)` results and prints it as JSON.
    static func run<Answer: Decodable>(_ code: String, in folder: TempTree) async throws -> [(scenario: Scenario<Answer>, frames: [FrameImage])] {
        let file = folder.url("frames-\(UUID().uuidString).bin")
        let scenarios: [Scenario<Answer>] = try await BurnInPython.json(python + code, arguments: [file.path])
        let data = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)

        return scenarios.map { scenario in
            let size = scenario.width * scenario.height
            let frames = (0..<scenario.frameCount).map { index in
                let start = data.startIndex + scenario.offset + index * size
                return FrameImage(width: scenario.width, height: scenario.height, luma: [UInt8](data[start..<(start + size)]))
            }
            return (scenario, frames)
        }
    }

    /// A reader for the pretend text of a scenario.
    static func reader<Answer>(for scenario: Scenario<Answer>, misread: ((String) -> String)? = nil) -> FakeTextReader {
        var blocks: [[UInt8]: String] = [:]
        for (text, hex) in scenario.blocks {
            var bytes: [UInt8] = []
            var digits = hex[...]
            while !digits.isEmpty {
                bytes.append(UInt8(digits.prefix(2), radix: 16) ?? 0)
                digits = digits.dropFirst(2)
            }
            blocks[bytes] = text
        }
        return FakeTextReader(blocks: blocks, misread: misread)
    }

    /// A sighting as Python's `sighting` writes it and `unsighting` reads it.
    struct SightingAnswer: Codable, Equatable {
        var name: String
        var boxIndex: Int
        var firstFrame: Int
        var framesSeen: Int
        var reads: Int
        var confidence: String

        init(_ sighting: Sighting) {
            name = sighting.name
            boxIndex = sighting.boxIndex
            firstFrame = sighting.firstFrame
            framesSeen = sighting.framesSeen
            reads = sighting.reads
            confidence = BurnInPython.bits(sighting.confidence)
        }
    }

    /// A detected field as Python's `field` writes it and `unfield` reads it.
    struct FieldAnswer: Codable, Equatable {
        var box: [String]
        var kind: String
        var seenIn: Int
        var samples: Int
        var example: String

        init(_ field: DetectedField) {
            box = BurnInReplay.bits(field.box)
            kind = field.kind.rawValue
            seenIn = field.seenIn
            samples = field.samples
            example = field.example
        }
    }

    /// A sighting folded into another spelling, as the replays write one: the sighting, then the name kept.
    struct MergedAnswer: Codable, Equatable {
        var sighting: SightingAnswer
        var into: String

        init(_ merged: ScanResult.Merged) {
            sighting = SightingAnswer(merged.sighting)
            into = merged.into
        }
    }

    /// The four numbers of a box as their bits.
    static func bits(_ box: Box) -> [String] {
        [box.x, box.y, box.width, box.height].map(BurnInPython.bits)
    }

    /// The box whose numbers were written as their bits.
    static func box(_ bits: [String]) -> Box {
        let numbers = bits.map(BurnInPython.number)
        return Box(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}
