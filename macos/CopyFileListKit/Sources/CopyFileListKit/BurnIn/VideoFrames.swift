import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import MediaToolbox
import VideoToolbox

/// Why a video cannot be used for a burn-in scan.
public enum VideoError: LocalizedError, Equatable, Sendable {
    /// macOS cannot open the file as a video.
    case cannotOpen(path: String, reason: String)
    /// The file opens, but holds no picture: a sound file, for example.
    case noPicture(path: String)
    /// Reading stopped part of the way through the video.
    case cannotRead(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .cannotOpen(let path, let reason):
            // The first line is the Python tool's message
            "Could not open video file: \(path)" + (reason.isEmpty ? "" : "\n\(reason)")
                + "\nThe app reads the video formats macOS supports, such as MOV and MP4 files with H.264, HEVC or ProRes video. "
                + "Avid DNxHD and DNxHR video and MXF files also need Apple's Pro Video Formats to be installed. "
                + "Convert other kinds to MOV or MP4 first."
        case .noPicture(let path):
            "Could not open video file: \(path)\nThe file has no picture in it."
        case .cannotRead(let path, let reason):
            "Could not read video file: \(path)" + (reason.isEmpty ? "" : "\n\(reason)")
        }
    }
}

/// The video formats that come with Apple's Pro Video Formats, which is installed apart from
/// macOS: among them Avid's DNxHD and DNxHR video, and MXF files. macOS keeps them from a
/// program until it asks, once, which `VideoFrames.open` does.
private enum ProVideoFormats {
    static let asked: Bool = {
        VTRegisterProfessionalVideoWorkflowVideoDecoders()
        MTRegisterProfessionalVideoWorkflowFormatReaders()
        return true
    }()
}

/// The frames of a video file, decoded by macOS. It stands in for the Python tool's `VideoReader`.
///
/// H.264, HEVC and ProRes frames are taken in the layout the decoder makes them in, not as red,
/// green and blue: the conversion was measured to take several times as long as the decoding.
/// See `layout(forCodec:)`.
///
/// A video whose file says to show it turned, as a phone held upright records it, gives its frames
/// the way they are shown, as the Python tool's does.
///
/// Frames are numbered from 0 in the order they are shown. The frame count is worked out from the
/// length of the video and its frame rate, so for a video whose frames are not evenly spaced it
/// can be a little out until the frames have been read; a scan counts the frames it reads.
///
/// Reading frames waits on the system. Call `forEachFrame`, `frame(at:)` and `sampleFrames` through
/// `onOwnThread`, never straight from a task: see there for why.
public final class VideoFrames: FrameSource, @unchecked Sendable {
    public let url: URL
    public let frameRate: Double
    public let frameCount: Int
    public let width: Int
    public let height: Int

    private let asset: AVURLAsset
    private let track: AVAssetTrack
    /// The layout frames are asked for in.
    let layout: OSType
    /// When the first frame is shown, on the video's own clock.
    private let start: CMTime
    /// Turns the frames upright, when they lie on their side in the file.
    private let turn: FrameTurn?

    /// Opens a video file.
    ///
    /// - Throws: `VideoError` if macOS cannot open the file or it holds no picture.
    public static func open(_ url: URL) async throws -> VideoFrames {
        _ = ProVideoFormats.asked
        let asset = AVURLAsset(url: url)
        let track: AVAssetTrack?
        let size: CGSize, rate: Float, range: CMTimeRange, formats: [CMFormatDescription], transform: CGAffineTransform
        do {
            track = try await asset.loadTracks(withMediaType: .video).first
            guard let track else { throw VideoError.noPicture(path: url.path) }
            (size, rate, range, formats, transform) = try await track.load(.naturalSize, .nominalFrameRate, .timeRange, .formatDescriptions,
                                                                           .preferredTransform)
        } catch let error as VideoError {
            throw error
        } catch {
            throw VideoError.cannotOpen(path: url.path, reason: error.localizedDescription)
        }
        guard let track else { throw VideoError.noPicture(path: url.path) }

        let seconds = range.duration.seconds
        let count = seconds.isFinite && rate > 0 ? Int((seconds * Double(rate)).rounded()) : 0
        let turn = FrameTurn(transform)
        // Turned frames are asked for in the one layout that every turn was tried in
        let layout = turn == nil ? layout(forCodec: formats.first?.mediaSubType.rawValue) : kCVPixelFormatType_32BGRA
        let video = VideoFrames(url: url, asset: asset, track: track, layout: layout, turn: turn,
                                frameRate: Double(rate), frameCount: max(0, count),
                                width: Int(size.width.rounded()), height: Int(size.height.rounded()),
                                start: range.start.isNumeric ? range.start : .zero)

        // Decode the first frame now: it shows whether macOS can decode the video at all, and
        // gives the size the frames really come out at.
        guard let decoded = try await onOwnThread({ _ in try video.sizeOfFirstFrame() }),
              decoded.width != video.width || decoded.height != video.height else { return video }
        return VideoFrames(url: url, asset: asset, track: track, layout: video.layout, turn: turn, frameRate: video.frameRate,
                           frameCount: video.frameCount, width: decoded.width, height: decoded.height, start: video.start)
    }

    /// The layout to ask the decoder for, given the kind of video.
    ///
    /// The two kinds a reference video nearly always comes in are taken as their decoders make
    /// them, because asking those decoders for red, green and blue was measured to cost several
    /// times the decoding (1920 by 1080, frames a second, as decoded against converted: H.264
    /// 2,160 against 560, HEVC 2,870 against 580, ProRes 6,300 against 510). H.264 and HEVC are
    /// eight-bit with colour for every second row; ProRes is ten-bit with colour for every row.
    ///
    /// Every other kind is asked for in red, green and blue. Their decoders were measured to be
    /// no faster in another layout (Avid DNxHR: 630 either way), and this is the layout the
    /// names were compared with the Python tool's in.
    ///
    /// The same 19 test clips, re-encoded as H.264, HEVC, ProRes and DNxHR, gave the same true
    /// names whichever layout was asked for.
    static func layout(forCodec codec: CMVideoCodecType?) -> OSType {
        switch codec {
        case kCMVideoCodecType_H264, kCMVideoCodecType_HEVC:
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422,
             kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ:
            kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        default:
            kCVPixelFormatType_32BGRA
        }
    }

    /// The size of the first frame as it is decoded, or `nil` for a video with no frames.
    ///
    /// - Throws: `VideoError.cannotOpen` if macOS cannot decode the video.
    private func sizeOfFirstFrame() throws -> (width: Int, height: Int)? {
        do {
            let (reader, output) = try Self.reader(of: asset, track: track, layout: layout, from: nil, path: url.path)
            defer { reader.cancelReading() }
            if let frame = try nextFrame(from: output) {
                return (CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame))
            }
            if reader.status == .failed {
                throw VideoError.cannotOpen(path: url.path, reason: reader.error?.localizedDescription ?? "")
            }
            return nil
        } catch VideoError.cannotRead(let path, let reason) {
            throw VideoError.cannotOpen(path: path, reason: reason)
        }
    }

    private init(url: URL, asset: AVURLAsset, track: AVAssetTrack, layout: OSType, turn: FrameTurn?, frameRate: Double, frameCount: Int,
                 width: Int, height: Int, start: CMTime) {
        self.url = url
        self.asset = asset
        self.track = track
        self.layout = layout
        self.turn = turn
        self.frameRate = frameRate
        self.frameCount = frameCount
        self.width = width
        self.height = height
        self.start = start
    }

    public func forEachFrame(_ body: (Int, FrameImage) throws -> Bool) throws {
        let (reader, output) = try Self.reader(of: asset, track: track, layout: layout, from: nil, path: url.path)
        defer { reader.cancelReading() }

        var index = 0
        while true {
            // Decoded frames are handed over through the autorelease pool; emptying it for each
            // frame keeps a long video from filling memory.
            let goOn = try autoreleasepool { () -> Bool in
                guard let frame = try nextFrame(from: output) else { return false }
                return try body(index, FrameImage(decoded: frame))
            }
            if !goOn { break }
            index += 1
        }
        if reader.status == .failed {
            throw VideoError.cannotRead(path: url.path, reason: reader.error?.localizedDescription ?? "")
        }
    }

    public func frame(at index: Int) throws -> FrameImage? {
        guard frameRate > 0 else { return nil }
        // The middle of the frame's time on screen, so rounding cannot land on a neighbour
        let seconds = (Double(max(0, index)) + 0.5) / frameRate
        let time = start + CMTime(seconds: seconds, preferredTimescale: 60_000)
        let (reader, output) = try Self.reader(of: asset, track: track, layout: layout, from: time, path: url.path)
        defer { reader.cancelReading() }
        return try autoreleasepool { try nextFrame(from: output).map { FrameImage(decoded: $0) } }
    }

    /// Starts decoding the video, from the start or from a time on the video's clock.
    private static func reader(of asset: AVURLAsset, track: AVAssetTrack, layout: OSType, from time: CMTime?,
                               path: String) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw VideoError.cannotRead(path: path, reason: error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: layout,
        ])
        // The frames are only looked at, never changed, so there is no need for a copy of each
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw VideoError.cannotRead(path: path, reason: "macOS cannot decode this kind of video.")
        }
        reader.add(output)
        if let time { reader.timeRange = CMTimeRange(start: time, duration: .positiveInfinity) }
        guard reader.startReading() else {
            throw VideoError.cannotRead(path: path, reason: reader.error?.localizedDescription ?? "")
        }
        return (reader, output)
    }

    /// The next decoded frame, upright, or `nil` at the end of the video or when reading fails.
    private func nextFrame(from output: AVAssetReaderTrackOutput) throws -> CVPixelBuffer? {
        while let sample = output.copyNextSampleBuffer() {
            // A sample can come without a picture (a marker in the stream); skip it
            guard let frame = CMSampleBufferGetImageBuffer(sample) else { continue }
            guard let turn else { return frame }
            guard let turned = turn.apply(to: frame) else {
                throw VideoError.cannotRead(path: url.path, reason: "The picture could not be turned upright.")
            }
            return turned
        }
        return nil
    }
}

/// A quarter, half or three-quarter turn of a video's frames.
private final class FrameTurn: @unchecked Sendable {
    private let session: VTPixelRotationSession
    private let swapsSides: Bool
    // The session turns one frame at a time
    private let lock = NSLock()

    /// The turn a video's file asks for, or `nil` when it asks for none.
    init?(_ transform: CGAffineTransform) {
        let quarters = Int((atan2(transform.b, transform.a) / (.pi / 2)).rounded())
        let rotation: CFString
        switch (quarters + 4) % 4 {
        case 1: rotation = kVTRotation_CW90
        case 2: rotation = kVTRotation_180
        case 3: rotation = kVTRotation_CCW90
        default: return nil
        }
        var made: VTPixelRotationSession?
        guard VTPixelRotationSessionCreate(nil, &made) == noErr, let made,
              VTSessionSetProperty(made, key: kVTPixelRotationPropertyKey_Rotation, value: rotation) == noErr else { return nil }
        session = made
        swapsSides = quarters % 2 != 0
    }

    /// The frame turned, or `nil` when it could not be.
    func apply(to frame: CVPixelBuffer) -> CVPixelBuffer? {
        let (width, height) = (CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame))
        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, swapsSides ? height : width, swapsSides ? width : height,
                            CVPixelBufferGetPixelFormatType(frame), attributes, &made)
        guard let turned = made else { return nil }
        return lock.withLock { VTPixelRotationSessionRotateImage(session, frame, turned) } == noErr ? turned : nil
    }
}
