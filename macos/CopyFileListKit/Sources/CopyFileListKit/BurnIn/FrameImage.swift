import CoreVideo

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

    /// Brightness, one byte per pixel, row by row from the top. It holds `width * height` bytes.
    public let luma: [UInt8]

    /// The decoded frame this image was cut from, when it came from a video.
    public let source: CVPixelBuffer?

    /// Where this image sits inside `source`: the whole frame when nothing has been cut away.
    public let sourceRect: PixelRect

    /// Makes an image of a whole frame.
    ///
    /// - Precondition: `luma` holds exactly `width * height` bytes.
    public init(width: Int, height: Int, luma: [UInt8], source: CVPixelBuffer? = nil) {
        precondition(width >= 0 && height >= 0 && luma.count == width * height,
                     "A frame image needs one byte of brightness for each pixel")
        self.init(width: width, height: height, luma: luma, source: source,
                  sourceRect: PixelRect(left: 0, top: 0, right: width, bottom: height))
    }

    private init(width: Int, height: Int, luma: [UInt8], source: CVPixelBuffer?, sourceRect: PixelRect) {
        self.width = width
        self.height = height
        self.luma = luma
        self.source = source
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

        var pixels: [UInt8] = []
        if right > left {
            pixels.reserveCapacity((right - left) * (bottom - top))
            for row in top..<bottom {
                pixels.append(contentsOf: luma[(row * width + left)..<(row * width + right)])
            }
        }
        let within = PixelRect(left: sourceRect.left + left, top: sourceRect.top + top,
                               right: sourceRect.left + right, bottom: sourceRect.top + bottom)
        return FrameImage(width: right - left, height: right > left ? bottom - top : 0, luma: pixels,
                          source: source, sourceRect: within)
    }
}
