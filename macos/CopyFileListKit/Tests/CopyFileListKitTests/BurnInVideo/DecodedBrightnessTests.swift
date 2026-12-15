import CoreVideo
import Foundation
import Testing
@testable import CopyFileListKit

/// Video decoders hand over a frame as brightness in one plane and colour in another, at half
/// the width and often half the height. Frames are taken that way, without first being turned
/// into red, green and blue, because that conversion costs more than the decoding itself. The
/// brightness the burn-in rules use is still the largest of red, green and blue, worked out for
/// the pixels that are looked at.
@Suite("The brightness of a frame as the decoder hands it over")
struct DecodedBrightnessTests {
    typealias Sample = (y: Int, cb: Int, cr: Int)

    static let grey: Sample = (126, 128, 128)

    /// A frame in a decoder's two-plane layout, with values given on the usual 0 to 255 scale.
    ///
    /// - Parameter pixel: The values at a place in the frame. Colour is stored once for each
    ///   pair of columns (and of rows, in the layouts that halve the height), so it is asked
    ///   for the top left pixel of each group.
    static func twoPlane(_ format: OSType, width: Int, height: Int, matrix: CFString? = kCVImageBufferYCbCrMatrix_ITU_R_709_2,
                         pixel: (_ x: Int, _ y: Int) -> Sample) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = try #require(made, "macOS could not make a frame in this layout")
        if let matrix {
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
        } else {
            CVBufferRemoveAttachment(buffer, kCVImageBufferYCbCrMatrixKey)
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let deep = [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
                    kCVPixelFormatType_420YpCbCr10BiPlanarFullRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange].contains(format)
        func put(_ value: Int, plane: Int, row: Int, sample: Int) {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(buffer, plane))
            if deep {
                // Ten bits, kept in the top of sixteen
                base.assumingMemoryBound(to: UInt16.self)[sample] = UInt16(value) << 8
            } else {
                base.assumingMemoryBound(to: UInt8.self)[sample] = UInt8(value)
            }
        }
        for y in 0..<height {
            for x in 0..<width { put(pixel(x, y).y, plane: 0, row: y, sample: x) }
        }
        let colourRows = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let rowStep = colourRows < height ? 2 : 1
        for row in 0..<colourRows {
            for column in 0..<(width / 2) {
                let value = pixel(column * 2, row * rowStep)
                put(value.cb, plane: 1, row: row, sample: column * 2)
                put(value.cr, plane: 1, row: row, sample: column * 2 + 1)
            }
        }
        return buffer
    }

    private func brightness(_ format: OSType, matrix: CFString? = kCVImageBufferYCbCrMatrix_ITU_R_709_2, _ sample: Sample) throws -> Int {
        let frame = FrameImage(decoded: try Self.twoPlane(format, width: 8, height: 4, matrix: matrix) { _, _ in sample })
        let luma = frame.luma
        #expect(Set(luma).count == 1)
        return Int(luma[0])
    }

    static let layouts: [OSType] = [
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
        kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
    ]

    @Test(arguments: layouts)
    func whiteBlackAndGreyKeepTheirBrightness(layout: OSType) throws {
        // Video keeps black at 16 and white at 235
        #expect(try brightness(layout, (235, 128, 128)) == 255)
        #expect(try brightness(layout, (16, 128, 128)) == 0)
        #expect(abs(try brightness(layout, Self.grey) - 128) <= 1)
        // Values past the ends, which encoders do produce, stay inside the scale
        #expect(try brightness(layout, (250, 128, 128)) == 255)
        #expect(try brightness(layout, (4, 128, 128)) == 0)
    }

    @Test(arguments: layouts)
    func aColouredPixelIsAsBrightAsItsStrongestColour(layout: OSType) throws {
        // Full red, which a television-style brightness would call dark grey (54 of 255)
        #expect(try brightness(layout, (63, 102, 240)) >= 250)
        // Full blue (18 of 255 by the television rule)
        #expect(try brightness(layout, (32, 240, 118)) >= 250)
        // Full green
        #expect(try brightness(layout, (173, 42, 26)) >= 250)
        // A half-bright blue: red 0, green 0, blue 128
        #expect(abs(try brightness(layout, (24, 184, 123)) - 128) <= 3)
    }

    @Test func fullRangeFramesAreNotStretched() throws {
        for layout in [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange] {
            #expect(try brightness(layout, (255, 128, 128)) == 255)
            #expect(try brightness(layout, (0, 128, 128)) == 0)
            #expect(try brightness(layout, (128, 128, 128)) == 128)
            #expect(try brightness(layout, (16, 128, 128)) == 16)
        }
    }

    @Test func colourIsWorkedOutByTheRuleTheVideoNames() throws {
        // Red 200, green 100, blue 50 as standard-definition video stores it
        let orange: Sample = (123, 91, 175)
        let layout = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        #expect(abs(try brightness(layout, matrix: kCVImageBufferYCbCrMatrix_ITU_R_601_4, orange) - 200) <= 3)
        // Read by the high-definition rule the same values come out brighter
        #expect(try brightness(layout, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2, orange) >= 206)
        // The same colour as ultra-high-definition video stores it
        #expect(abs(try brightness(layout, matrix: kCVImageBufferYCbCrMatrix_ITU_R_2020, (122, 94, 174)) - 200) <= 3)
    }

    @Test func aFrameThatDoesNotNameItsRuleIsReadBySize() throws {
        let orange: Sample = (123, 91, 175)
        func frame(width: Int, height: Int) throws -> Int {
            let buffer = try Self.twoPlane(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, width: width, height: height, matrix: nil) { _, _ in orange }
            return Int(FrameImage(decoded: buffer).cropped(to: PixelRect(left: 0, top: 0, right: 2, bottom: 2)).luma[0])
        }

        // Standard definition is taken to use the older rule, anything larger the newer one
        #expect(abs(try frame(width: 720, height: 480) - 200) <= 3)
        #expect(try frame(width: 1280, height: 720) >= 206)
    }

    @Test(arguments: layouts)
    func aPartIsMeasuredFromItsOwnPixels(layout: OSType) throws {
        // Brightness differs at every pixel, and the colour stored for one pair of pixels is a strong red
        func value(_ x: Int, _ y: Int) -> Sample {
            let red = (x / 2 == 3) && y == 4
            return (y: 40 + x * 6 + y * 11, cb: red ? 102 : 128, cr: red ? 240 : 128)
        }
        let frame = FrameImage(decoded: try Self.twoPlane(layout, width: 12, height: 8, pixel: value))
        let whole = frame.luma
        #expect(whole.count == 96)
        #expect(Int(whole[0]) == (40 - 16) * 255 / 219 || Int(whole[0]) == (40 - 16) * 255 / 219 + 1)
        #expect(whole[1] > whole[0] && whole[12] > whole[1])

        // A part that starts on an odd column and an odd row, cut before anything is measured
        let rect = PixelRect(left: 5, top: 3, right: 10, bottom: 7)
        let part = FrameImage(decoded: try Self.twoPlane(layout, width: 12, height: 8, pixel: value)).cropped(to: rect)
        let expected = (3..<7).flatMap { row in (5..<10).map { whole[row * 12 + $0] } }
        #expect(part.luma == expected)
        #expect(part.width == 5 && part.height == 4)

        // The red group is where the colour plane puts it. Layouts that keep colour for every
        // row colour only the row it was set on.
        let halvesRows = layout == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || layout == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        func isRed(_ x: Int, _ y: Int) -> Bool { whole[y * 12 + x] >= 250 }
        #expect(isRed(6, 4) && isRed(7, 4))
        #expect(isRed(6, 5) == halvesRows)
        #expect(!isRed(5, 4) && !isRed(8, 4) && !isRed(6, 3))
    }

    // MARK: The picture a text reader is given

    /// The red, green and blue of one pixel of a four-byte frame.
    private func colour(of buffer: CVPixelBuffer, x: Int, y: Int) -> [Int] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
        return [Int(base[offset + 2]), Int(base[offset + 1]), Int(base[offset])]
    }

    @Test(arguments: layouts)
    func aTextReaderIsGivenThePictureInRedGreenAndBlue(layout: OSType) throws {
        // Text recognition was measured to read small text less well from a frame in the
        // decoder's layout, so the few frames that are read are converted first
        let frame = FrameImage(decoded: try Self.twoPlane(layout, width: 64, height: 32) { x, _ in
            x < 32 ? (63, 102, 240) : (235, 128, 128)   // red on the left, white on the right
        })

        let picture = try #require(frame.source)

        #expect(CVPixelBufferGetPixelFormatType(picture) == kCVPixelFormatType_32BGRA)
        #expect(CVPixelBufferGetWidth(picture) == 64 && CVPixelBufferGetHeight(picture) == 32)
        let red = colour(of: picture, x: 10, y: 16), white = colour(of: picture, x: 50, y: 16)
        #expect(red[0] >= 245 && red[1] <= 12 && red[2] <= 12, "\(red)")
        #expect(white.allSatisfy { $0 >= 250 }, "\(white)")
    }

    @Test func thePictureIsConvertedOnceForAFrameAndAllItsParts() throws {
        let frame = FrameImage(decoded: try Self.twoPlane(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, width: 64, height: 32) { _, _ in Self.grey })
        let part = frame.cropped(to: PixelRect(left: 8, top: 4, right: 40, bottom: 20))
        let inner = part.cropped(to: PixelRect(left: 2, top: 2, right: 10, bottom: 10))

        let picture = try #require(part.source)

        #expect(frame.source === picture)
        #expect(inner.source === picture)
        // The part still says where it sits in the frame
        #expect(part.sourceRect == PixelRect(left: 8, top: 4, right: 40, bottom: 20))
        #expect(inner.sourceRect == PixelRect(left: 10, top: 6, right: 18, bottom: 14))
    }

    @Test func aFrameAlreadyInRedGreenAndBlueIsHandedOverAsItIs() throws {
        let drawn = try ClipWriter.frame(top: "A001.mov", bottom: "", index: 0, backing: 1.0, width: 64, height: 48, fps: 24)

        #expect(FrameImage(decoded: drawn.buffer).source === drawn.buffer)
        #expect(FrameImage(width: 64, height: 48, luma: [UInt8](repeating: 0, count: 64 * 48), source: drawn.buffer).source === drawn.buffer)
        #expect(FrameImage(width: 2, height: 1, luma: [0, 0]).source == nil)
    }

    @Test func theOlderFourByteLayoutIsStillRead() throws {
        // Blue, green, red and alpha for each pixel, as frames drawn for the tests are made
        let drawn = try ClipWriter.frame(top: "A001.mov", bottom: "", index: 0, backing: 1.0, width: 64, height: 48, fps: 24)
        let frame = FrameImage(decoded: drawn.buffer)
        let pixel = drawn.pixel(x: 60, y: 44)

        #expect(Int(frame.luma[44 * 64 + 60]) == Int(max(pixel.red, pixel.green, pixel.blue)))
    }
}
