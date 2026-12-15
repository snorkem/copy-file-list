import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// The text recognition that comes with macOS could not read a picture.
public struct TextRecognitionError: LocalizedError, Equatable, Sendable {
    /// What macOS says about it, which is often nothing useful.
    let reason: String
    /// The Intel half of the app is running on an Apple silicon Mac. The accurate recogniser fails
    /// there for every program. The fast one works, but reads underscores as spaces.
    let isUnderRosetta: Bool

    init(reason: String, isUnderRosetta: Bool = Self.runsUnderRosetta) {
        self.reason = reason
        self.isUnderRosetta = isUnderRosetta
    }

    public var errorDescription: String? {
        isUnderRosetta
            ? "Text cannot be read while the app runs with Rosetta.\n"
                + "In the Finder, turn off \"Open using Rosetta\" in the app's Get Info window."
            : "macOS's text recognition could not read the picture: \(reason)"
    }

    private static let runsUnderRosetta: Bool = {
        var isTranslated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        // An Intel Mac does not know the question, and leaves the answer at 0
        return sysctlbyname("sysctl.proc_translated", &isTranslated, &size, nil, 0) == 0 && isTranslated == 1
    }()
}

/// Reads text with the text recognition that comes with macOS. It stands in for the Python
/// tool's RapidOCR engine.
///
/// The recogniser is used on its "accurate" setting with language correction off: file names are
/// not words, and the "fast" setting reads underscores as spaces. Unlike the Python engine it
/// has no separate step for finding text, so finding the lines of a box reads them as well.
///
/// Reading waits on the system. Like decoding video, it belongs on a thread of its own:
/// see `onOwnThread`.
public struct VisionTextReader: TextReader {
    public init() {}

    /// Reads a small blank picture, which makes macOS load its recogniser.
    ///
    /// The first time a program reads text on a Mac, macOS builds the recogniser for it, which
    /// takes most of a minute. It keeps the result, so every later read, in this run of the
    /// program or any other, starts at once. Doing it here lets a scan say what the wait is for.
    public func prepare() throws {
        _ = try recognise(FrameImage(width: 256, height: 64, luma: [UInt8](repeating: 40, count: 256 * 64)))
    }

    public func findLines(in image: FrameImage) throws -> [PixelRect] {
        PixelRect.groupIntoLines(try recognise(image).map(\.rect))
    }

    public func readLine(in image: FrameImage) throws -> (text: String, confidence: Double) {
        // The image holds one line, so whatever is found belongs to it, left to right
        let pieces = BurnInPythonRules.sorted(try recognise(image)) { $0.rect.left < $1.rect.left }
        guard !pieces.isEmpty else { return ("", 0) }
        return (pieces.map(\.text).joined(separator: " "), pieces.map(\.confidence).min() ?? 0)
    }

    public func findText(in image: FrameImage) throws -> [TextLine] {
        try recognise(image)
    }

    /// The smallest image worth handing to the recogniser, in pixels each way.
    private static let smallestImage = 4

    /// Lets one recognition run at a time, however many readers and scans there are.
    ///
    /// The recogniser works through its requests one after another whatever is asked of it, so
    /// this costs no speed: two reads at once were measured to take as long as one after the
    /// other. What it prevents is a stall: with about 64 requests waiting inside it at the same
    /// moment, the recogniser never finishes any of them.
    private static let oneAtATime = NSLock()

    /// How many times a read is tried before its error is passed on.
    private static let attempts = 3

    /// Runs a read, and runs it again if it fails, up to a number of attempts in all.
    ///
    /// The first read a program makes also loads the recogniser. With the Mac busy, that read
    /// was seen to fail after 10 to 19 seconds with an error from inside macOS
    /// ("e5rt_stream_completion_handler call failed"), and the next attempt to work in a tenth
    /// of a second, every time. A read that cannot work fails each attempt in turn, and its last
    /// error is passed on.
    static func attempting<Value>(_ attempts: Int, _ read: () throws -> Value) throws -> Value {
        var attempt = 1
        while true {
            do {
                return try read()
            } catch {
                guard attempt < attempts else { throw error }
                attempt += 1
            }
        }
    }

    /// Every piece of text the recogniser finds in an image, with where it is in the image's own pixels.
    private func recognise(_ image: FrameImage) throws -> [TextLine] {
        guard image.width >= Self.smallestImage, image.height >= Self.smallestImage else { return [] }

        // What is read: this image's part of the decoded frame, in colour, or a grey picture of
        // an image with no frame behind it
        let frame = image.source
        var part = CGRect(x: 0, y: 0, width: 1, height: 1)
        var grey: CGImage?
        if let frame {
            // The part is given as fractions of the frame, measured from the bottom left
            let frameWidth = Double(CVPixelBufferGetWidth(frame)), frameHeight = Double(CVPixelBufferGetHeight(frame))
            let rect = image.sourceRect
            part = CGRect(x: Double(rect.left) / frameWidth, y: 1 - Double(rect.bottom) / frameHeight,
                          width: Double(rect.width) / frameWidth, height: Double(rect.height) / frameHeight)
                .intersection(part)
        } else {
            grey = Self.greyPicture(of: image)
            guard grey != nil else { return [] }
        }

        let found: [VNRecognizedTextObservation]
        do {
            found = try Self.attempting(Self.attempts) { () throws -> [VNRecognizedTextObservation] in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.recognitionLanguages = ["en-US"]

                let handler: VNImageRequestHandler
                if let frame {
                    request.regionOfInterest = part
                    handler = VNImageRequestHandler(cvPixelBuffer: frame, options: [:])
                } else if let grey {
                    handler = VNImageRequestHandler(cgImage: grey, options: [:])
                } else {
                    return []
                }
                try Self.oneAtATime.withLock { try handler.perform([request]) }
                return request.results ?? []
            }
        } catch {
            throw TextRecognitionError(reason: error.localizedDescription)
        }

        let width = Double(image.width), height = Double(image.height)
        return found.compactMap { found in
            guard let best = found.topCandidates(1).first else { return nil }
            let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            // Where the text is comes as fractions of the part that was read, from the bottom left
            let box = found.boundingBox
            let rect = PixelRect(left: max(0, Int((box.minX * width).rounded(.down))),
                                 top: max(0, Int(((1 - box.maxY) * height).rounded(.down))),
                                 right: min(image.width, Int((box.maxX * width).rounded(.up))),
                                 bottom: min(image.height, Int(((1 - box.minY) * height).rounded(.up))))
            guard rect.width > 0, rect.height > 0 else { return nil }
            return TextLine(rect: rect, text: text, confidence: Double(best.confidence))
        }
    }

    /// A grey picture made from an image's brightness, for an image with no decoded frame behind it.
    private static func greyPicture(of image: FrameImage) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(image.luma) as CFData) else { return nil }
        return CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
