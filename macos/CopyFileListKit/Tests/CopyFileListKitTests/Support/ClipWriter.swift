import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import VideoToolbox

/// Writes short videos with real burned-in text, so tests of the real text reader need no outside files.
///
/// The picture is the one `make_burnin_video` in `tests/burnin_helpers.py` draws: each shot shows one
/// name at the top left on a backing box, another at the bottom left straight over the picture with
/// a drop shadow, and a running timecode at the top right. The picture behind them moves.
enum ClipWriter {
    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// Where the texts are drawn, in pixels from the top left of the frame.
    struct Layout {
        var top: CGPoint
        var bottom: CGPoint
        var timecode: CGPoint
    }

    static func layout(width: Int, height: Int) -> Layout {
        Layout(top: CGPoint(x: 40, y: 40), bottom: CGPoint(x: 40, y: height - 90), timecode: CGPoint(x: width - 300, y: 40))
    }

    /// The font every text is drawn in.
    private static var font: CTFont { CTFontCreateWithName("Helvetica" as CFString, 36, nil) }

    /// How wide a text comes out when drawn, in pixels.
    static func width(of text: String) -> Double {
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil)
    }

    /// One drawn frame, before it is encoded.
    struct Frame {
        let buffer: CVPixelBuffer

        func pixel(x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
            return (base[offset + 2], base[offset + 1], base[offset])
        }
    }

    /// Writes an H.264 `.mp4`, or with `proRes` a ProRes Proxy `.mov`.
    ///
    /// - Parameters:
    ///   - shots: The top and bottom name of each shot.
    ///   - framesPerShot: The length of each shot.
    ///   - backing: How opaque the box behind the top name is, from 0 to 1.
    ///   - frameTimes: When each frame is shown, in seconds, for a video whose frames are not evenly
    ///     spaced. Left out, frame `n` is shown at `n / fps`.
    ///   - transform: How the file says its picture is to be turned when it is shown.
    static func write(to url: URL, shots: [(top: String, bottom: String)], framesPerShot: Int = 12,
                      backing: Double = 1.0, width: Int = 1280, height: Int = 720, fps: Int = 24,
                      frameTimes: [Double]? = nil, proRes: Bool = false, transform: CGAffineTransform = .identity) async throws {
        /// When a frame is shown. One past the last frame gives the end of the video.
        func time(of index: Int) -> CMTime {
            guard let frameTimes else { return CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)) }
            let seconds = index < frameTimes.count ? frameTimes[index] : (frameTimes.last ?? 0) + 1.0 / Double(fps)
            return CMTime(seconds: seconds, preferredTimescale: 6000)
        }

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: proRes ? .mov : .mp4)
        var settings: [String: Any] = [
            AVVideoCodecKey: proRes ? AVVideoCodecType.proRes422Proxy : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        if !proRes {
            // Generous, so the encoder does not soften the text
            settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: 8_000_000]
        }
        // The encoder built into the processor writes a clip a little differently when several
        // are being written at once, as tests do: seen as softer text that was misread, and as a
        // different frame rate for the same frames. The encoder in software writes the same file
        // every time.
        settings[AVVideoEncoderSpecificationKey] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw Failure(description: "The video settings were refused") }
        writer.add(input)
        guard writer.startWriting() else { throw failure(of: writer) }
        writer.startSession(atSourceTime: .zero)

        var index = 0
        for shot in shots {
            for _ in 0..<framesPerShot {
                let frame = try frame(top: shot.top, bottom: shot.bottom, index: index, backing: backing,
                                      width: width, height: height, fps: fps)
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard adaptor.append(frame.buffer, withPresentationTime: time(of: index)) else { throw failure(of: writer) }
                index += 1
            }
        }

        input.markAsFinished()
        // Gives the last frame its length
        writer.endSession(atSourceTime: time(of: index))
        // Waiting for the end without holding a thread: many tests write clips at the same time, and
        // the writer needs a free thread of its own to finish.
        await writer.finishWriting()
        guard writer.status == .completed else { throw failure(of: writer) }
    }

    /// Draws one frame.
    ///
    /// - Parameter index: The frame's number in the video, which moves the picture and sets the timecode.
    static func frame(top: String, bottom: String, index: Int, backing: Double, width: Int, height: Int, fps: Int) throws -> Frame {
        var made: CVPixelBuffer?
        let attributes = [
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferCGImageCompatibilityKey: true,
        ] as CFDictionary
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes, &made)
        guard let buffer = made else { throw Failure(description: "No memory for a frame") }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

        // A picture of soft moving bands, mid-grey on average
        var row = [UInt8](repeating: 255, count: width * 4)
        for x in 0..<width {
            let ramp = 4 * Double.pi * Double(x) / Double(max(1, width - 1))
            let level = UInt8(110 + 70 * sin(ramp + Double(index) / 3))
            row[x * 4] = 255 - level           // blue
            row[x * 4 + 1] = level / 2 + 40    // green
            row[x * 4 + 2] = level             // red
        }
        for y in 0..<height {
            row.withUnsafeBytes { base.advanced(by: y * bytesPerRow).copyMemory(from: $0.baseAddress!, byteCount: width * 4) }
        }

        guard let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw Failure(description: "The frame could not be drawn on") }

        let font = font
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

        /// Draws a line of text with its top left corner at a point measured from the top left of the frame.
        func draw(_ text: String, at point: CGPoint, color: CGColor, boxOpacity: Double? = nil) {
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            // Core Graphics measures from the bottom left
            let baseline = CGFloat(height) - point.y - ascent
            if let boxOpacity {
                context.setFillColor(red: 0, green: 0, blue: 0, alpha: boxOpacity)
                context.fill(CGRect(x: point.x - 10, y: baseline - descent - 10, width: lineWidth + 20, height: ascent + descent + 20))
            }
            context.textPosition = CGPoint(x: point.x, y: baseline)
            CTLineDraw(line, context)
        }

        let layout = layout(width: width, height: height)
        draw(top, at: layout.top, color: white, boxOpacity: backing)
        draw(bottom, at: CGPoint(x: layout.bottom.x + 2, y: layout.bottom.y + 2), color: black)
        draw(bottom, at: layout.bottom, color: white)
        let timecode = String(format: "01:00:%02d:%02d", index / fps, index % fps)
        draw(timecode, at: layout.timecode, color: white, boxOpacity: 1)

        return Frame(buffer: buffer)
    }

    private static func failure(of writer: AVAssetWriter) -> Failure {
        Failure(description: writer.error?.localizedDescription ?? "The video could not be written")
    }
}
