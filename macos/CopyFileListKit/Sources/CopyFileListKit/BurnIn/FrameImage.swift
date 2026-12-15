import CoreVideo
import Foundation
import VideoToolbox

/// One video frame, or a rectangle cut from one, as the tracker and the text reader see it.
///
/// `luma` is what the burn-in rules work on. It holds the brightness of each pixel as the Python
/// tool measures it: for a colour frame, the largest of the pixel's red, green and blue values, so
/// that coloured text counts as bright. A grey frame is used as it is. Whatever decodes a video
/// has to fill `luma` that way for a scan to make the decisions the Python tool makes.
///
/// `source` and `sourceRect` let a text reader go back to the decoded frame for the full picture.
public struct FrameImage: @unchecked Sendable {
    public let width: Int
    public let height: Int

    /// The frame this image was cut from, in colour, when it came from a video.
    ///
    /// A frame decoded from a video is kept as the decoder made it, and is turned into red,
    /// green and blue here the first time this is asked for, once for the frame and every image
    /// cut from it. Only the few frames whose text is read are ever converted: text recognition
    /// was measured to read small text less well from the decoder's layout, and converting
    /// every frame would cost more than decoding it.
    public var source: CVPixelBuffer? { picture?.forReading }

    /// Where this image sits inside `source`: the whole frame when nothing has been cut away.
    public let sourceRect: PixelRect

    private let picture: Picture?
    private let brightness: Brightness

    /// Brightness, one byte per pixel, row by row from the top. It holds `width * height` bytes.
    ///
    /// For a frame decoded from a video it is worked out the first time it is asked for, and only
    /// for the part of the frame this image covers. A scan looks at the burn-in boxes of each
    /// frame and nothing else, so most of each frame is never measured.
    public var luma: [UInt8] {
        switch brightness {
        case .given(let bytes): bytes
        case .measured(let measured): measured.bytes
        }
    }

    /// Makes an image of a whole frame.
    ///
    /// - Precondition: `luma` holds exactly `width * height` bytes.
    public init(width: Int, height: Int, luma: [UInt8], source: CVPixelBuffer? = nil) {
        precondition(width >= 0 && height >= 0 && luma.count == width * height,
                     "A frame image needs one byte of brightness for each pixel")
        self.init(width: width, height: height, brightness: .given(luma), picture: source.map { Picture(given: $0) },
                  sourceRect: PixelRect(left: 0, top: 0, right: width, bottom: height))
    }

    /// Makes an image of a whole decoded frame. Its brightness is measured when it is needed.
    ///
    /// - Precondition: The frame is in a layout `PixelLayout` knows: the two-plane layouts video
    ///   decoders produce, which is what `VideoFrames` asks for, or blue, green, red and alpha
    ///   bytes for each pixel.
    init(decoded frame: CVPixelBuffer) {
        precondition(PixelLayout(CVPixelBufferGetPixelFormatType(frame)) != nil,
                     "A decoded frame has to be in a layout whose brightness can be measured")
        let whole = PixelRect(left: 0, top: 0, right: CVPixelBufferGetWidth(frame), bottom: CVPixelBufferGetHeight(frame))
        self.init(width: whole.width, height: whole.height, brightness: .measured(MeasuredBrightness(of: frame, in: whole)),
                  picture: Picture(decoded: frame), sourceRect: whole)
    }

    private init(width: Int, height: Int, brightness: Brightness, picture: Picture?, sourceRect: PixelRect) {
        self.width = width
        self.height = height
        self.brightness = brightness
        self.picture = picture
        self.sourceRect = sourceRect
    }

    /// The part of this image inside a rectangle.
    ///
    /// The rectangle is cut at the edges of the image, so the result can be smaller than asked
    /// for, or empty. It keeps `source`, and its `sourceRect` says where the part sits in it.
    public func cropped(to rect: PixelRect) -> FrameImage {
        let left = min(max(rect.left, 0), width), right = min(max(rect.right, left), width)
        let top = min(max(rect.top, 0), height), bottom = min(max(rect.bottom, top), height)
        if left == 0, top == 0, right == width, bottom == height { return self }

        let within = PixelRect(left: sourceRect.left + left, top: sourceRect.top + top,
                               right: sourceRect.left + right, bottom: sourceRect.top + bottom)
        let partWidth = right - left, partHeight = right > left ? bottom - top : 0

        // A decoded frame that has not been measured yet: measure only the part, when it is needed
        if case .measured(let measured) = brightness, !measured.isDone, let picture, partWidth > 0, partHeight > 0 {
            return FrameImage(width: partWidth, height: partHeight,
                              brightness: .measured(MeasuredBrightness(of: picture.decoded, in: within)),
                              picture: picture, sourceRect: within)
        }

        let whole = luma
        var pixels: [UInt8] = []
        if partWidth > 0 {
            pixels.reserveCapacity(partWidth * partHeight)
            for row in top..<bottom {
                pixels.append(contentsOf: whole[(row * width + left)..<(row * width + right)])
            }
        }
        return FrameImage(width: partWidth, height: partHeight, brightness: .given(pixels), picture: picture, sourceRect: within)
    }

    private enum Brightness {
        /// Brightness handed over ready-made.
        case given([UInt8])
        /// Brightness measured from a decoded frame when it is first needed.
        case measured(MeasuredBrightness)
    }
}

/// The frame an image was cut from, shared by every image cut from it.
private final class Picture: @unchecked Sendable {
    /// The frame as it was handed over.
    let decoded: CVPixelBuffer

    private let convertsForReading: Bool
    private let lock = NSLock()
    private var converted: CVPixelBuffer?

    /// A frame from a decoder, to be converted if its text is read.
    init(decoded: CVPixelBuffer) {
        self.decoded = decoded
        convertsForReading = PixelLayout(CVPixelBufferGetPixelFormatType(decoded)) != .fourBytes
    }

    /// A frame the caller supplied, passed on as it is.
    init(given: CVPixelBuffer) {
        decoded = given
        convertsForReading = false
    }

    /// The frame for a text reader: in red, green and blue.
    var forReading: CVPixelBuffer {
        guard convertsForReading else { return decoded }
        return lock.withLock {
            if let converted { return converted }
            // If macOS cannot convert it, the frame is still readable as it is
            let made = Self.fourBytes(from: decoded) ?? decoded
            converted = made
            return made
        }
    }

    /// Converts a frame the way macOS does when a decoder is asked for red, green and blue.
    private static func fourBytes(from frame: CVPixelBuffer) -> CVPixelBuffer? {
        var session: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr,
              let session else { return nil }
        defer { VTPixelTransferSessionInvalidate(session) }

        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(kCFAllocatorDefault, CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame),
                            kCVPixelFormatType_32BGRA, attributes, &made)
        guard let made, VTPixelTransferSessionTransferImage(session, from: frame, to: made) == noErr else { return nil }
        return made
    }
}

/// How a decoded frame keeps its pixels.
enum PixelLayout: Equatable {
    /// Blue, green, red and alpha bytes for each pixel.
    case fourBytes

    /// Brightness for every pixel in one plane, and in a second plane two colour values for
    /// every pair of columns, in some layouts for every pair of rows as well. Video is stored
    /// this way, so a decoder hands it over without further work.
    ///
    /// - `deep`: Each value takes two bytes, with ten bits in use at the top, instead of one.
    /// - `fullRange`: Black is 0 and white 255. Otherwise they are 16 and 235, as video keeps them.
    case twoPlanes(deep: Bool, fullRange: Bool)

    init?(_ format: OSType) {
        switch format {
        case kCVPixelFormatType_32BGRA:
            self = .fourBytes
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange:
            self = .twoPlanes(deep: false, fullRange: false)
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange:
            self = .twoPlanes(deep: false, fullRange: true)
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange:
            self = .twoPlanes(deep: true, fullRange: false)
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange:
            self = .twoPlanes(deep: true, fullRange: true)
        default:
            return nil
        }
    }
}

/// The brightness of a rectangle of a decoded frame, measured the first time it is asked for.
private final class MeasuredBrightness: @unchecked Sendable {
    private let frame: CVPixelBuffer
    private let rect: PixelRect
    private let lock = NSLock()
    private var measured: [UInt8]?

    init(of frame: CVPixelBuffer, in rect: PixelRect) {
        self.frame = frame
        self.rect = rect
    }

    /// Whether the brightness has been measured already.
    var isDone: Bool {
        lock.withLock { measured != nil }
    }

    var bytes: [UInt8] {
        lock.withLock {
            if let measured { return measured }
            let bytes = Self.measure(frame, in: rect)
            measured = bytes
            return bytes
        }
    }

    /// The largest of each pixel's red, green and blue values, for the pixels inside a rectangle.
    private static func measure(_ frame: CVPixelBuffer, in rect: PixelRect) -> [UInt8] {
        let width = rect.width, height = rect.height
        let nothing = [UInt8](repeating: 0, count: max(0, width * height))
        guard width > 0, height > 0 else { return nothing }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }

        switch PixelLayout(CVPixelBufferGetPixelFormatType(frame)) {
        case .fourBytes:
            return fourBytes(frame, in: rect) ?? nothing
        case .twoPlanes(let deep, let fullRange):
            return twoPlanes(frame, in: rect, deep: deep, rule: ColourRule(for: frame, fullRange: fullRange)) ?? nothing
        case nil:
            return nothing
        }
    }

    private static func fourBytes(_ frame: CVPixelBuffer, in rect: PixelRect) -> [UInt8]? {
        guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
        let width = rect.width, height = rect.height
        let bytesPerRow = CVPixelBufferGetBytesPerRow(frame)
        return [UInt8](unsafeUninitializedCapacity: width * height) { brightness, count in
            for row in 0..<height {
                let pixels = base.advanced(by: (rect.top + row) * bytesPerRow + rect.left * 4).assumingMemoryBound(to: UInt8.self)
                let start = row * width
                for column in 0..<width {
                    let blue = pixels[column * 4], green = pixels[column * 4 + 1], red = pixels[column * 4 + 2]
                    brightness[start + column] = max(blue, max(green, red))
                }
            }
            count = width * height
        }
    }

    private static func twoPlanes(_ frame: CVPixelBuffer, in rect: PixelRect, deep: Bool, rule: ColourRule) -> [UInt8]? {
        guard CVPixelBufferGetPlaneCount(frame) >= 2,
              let lightBase = CVPixelBufferGetBaseAddressOfPlane(frame, 0),
              let colourBase = CVPixelBufferGetBaseAddressOfPlane(frame, 1) else { return nil }
        let width = rect.width, height = rect.height
        let lightRowBytes = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        let colourRowBytes = CVPixelBufferGetBytesPerRowOfPlane(frame, 1)
        let halvesRows = CVPixelBufferGetHeightOfPlane(frame, 1) < CVPixelBufferGetHeightOfPlane(frame, 0)
        // A deep value is two bytes, low byte first. Its high byte is the top eight of its ten
        // bits, which is all a brightness from 0 to 255 needs.
        let size = deep ? 2 : 1, high = deep ? 1 : 0

        return rule.light.withUnsafeBufferPointer { lightPart in
            [UInt8](unsafeUninitializedCapacity: width * height) { brightness, count in
                for row in 0..<height {
                    let y = rect.top + row
                    let light = lightBase.advanced(by: y * lightRowBytes).assumingMemoryBound(to: UInt8.self)
                    let colour = colourBase.advanced(by: (halvesRows ? y / 2 : y) * colourRowBytes).assumingMemoryBound(to: UInt8.self)
                    let start = row * width
                    var pair = -1
                    var colourPart: Int32 = 0
                    for column in 0..<width {
                        let x = rect.left + column
                        if x >> 1 != pair {
                            // The colour of this pixel and its neighbour
                            pair = x >> 1
                            let blueness = Int32(colour[pair * 2 * size + high]) - 128
                            let redness = Int32(colour[(pair * 2 + 1) * size + high]) - 128
                            colourPart = max(rule.redFromRedness * redness,
                                             max(rule.greenFromBlueness * blueness + rule.greenFromRedness * redness,
                                                 rule.blueFromBlueness * blueness))
                        }
                        let value = (lightPart[Int(light[x * size + high])] + colourPart + ColourRule.half) >> ColourRule.shift
                        brightness[start + column] = UInt8(clamping: value)
                    }
                }
                count = width * height
            }
        }
    }
}

/// How red, green and blue are worked out from a frame kept as brightness and colour.
///
/// Red, green and blue are each the brightness plus a mix of the two colour values, so the
/// largest of the three is the brightness plus the largest mix. The numbers are whole, scaled up
/// by `1 << shift`, to keep the sums exact and quick.
private struct ColourRule {
    static let shift: Int32 = 16
    static let half: Int32 = 1 << 15

    /// The part every colour shares, for each stored brightness from 0 to 255.
    let light: [Int32]
    let redFromRedness: Int32
    let greenFromBlueness: Int32
    let greenFromRedness: Int32
    let blueFromBlueness: Int32

    init(for frame: CVPixelBuffer, fullRange: Bool) {
        // How much of brightness is red and how much blue, by the standard the video names
        let (red, blue) = Self.weights(of: frame)
        let green = 1 - red - blue
        let one = Double(1 << Self.shift)
        // Video keeps black at 16 and white at 235, and colour within 16 to 240
        let lightScale = fullRange ? 1.0 : 255.0 / 219.0
        let colourScale = fullRange ? 1.0 : 255.0 / 224.0
        let black = fullRange ? 0.0 : 16.0

        light = (0..<256).map { Int32(((Double($0) - black) * lightScale * one).rounded()) }
        redFromRedness = Int32((2 * (1 - red) * colourScale * one).rounded())
        blueFromBlueness = Int32((2 * (1 - blue) * colourScale * one).rounded())
        greenFromBlueness = Int32((-2 * blue * (1 - blue) / green * colourScale * one).rounded())
        greenFromRedness = Int32((-2 * red * (1 - red) / green * colourScale * one).rounded())
    }

    private static func weights(of frame: CVPixelBuffer) -> (red: Double, blue: Double) {
        let named = CVBufferCopyAttachment(frame, kCVImageBufferYCbCrMatrixKey, nil) as? String
        let standards: [(name: CFString, red: Double, blue: Double)] = [
            (kCVImageBufferYCbCrMatrix_ITU_R_601_4, 0.299, 0.114),
            (kCVImageBufferYCbCrMatrix_ITU_R_709_2, 0.2126, 0.0722),
            (kCVImageBufferYCbCrMatrix_ITU_R_2020, 0.2627, 0.0593),
            (kCVImageBufferYCbCrMatrix_SMPTE_240M_1995, 0.212, 0.087),
        ]
        if let standard = standards.first(where: { ($0.name as String) == named }) {
            return (standard.red, standard.blue)
        }
        // A video that does not say: standard definition used the older rule
        let large = CVPixelBufferGetWidth(frame) >= 1280 || CVPixelBufferGetHeight(frame) > 576
        return large ? (0.2126, 0.0722) : (0.299, 0.114)
    }
}
