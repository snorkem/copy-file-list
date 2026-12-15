// Draws the app's icon into App/Resources/Assets.xcassets. Run from the repository's top folder:
//
//     swift macos/tools/make-icon.swift
//
// A stack of files on the left, an open box on the right, and an arrow that goes in an arch from
// the one into the other.
import AppKit

func colour(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// Draws the icon on a canvas of 1024 by 1024 points, measured from the top left corner.
func drawIcon(in context: CGContext, pixels: Int) {
    // Small icons get fewer and thicker parts: fine ones would be mush
    let isSmall = pixels <= 64

    func shape(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }
    func fill(_ path: CGPath, from top: UInt32, to bottom: UInt32) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let box = path.boundingBox
        let gradient = CGGradient(colorsSpace: nil, colors: [colour(top), colour(bottom)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY), end: CGPoint(x: box.midX, y: box.maxY), options: [])
        context.restoreGState()
    }
    /// Has whatever `draw` draws cast one shadow.
    func withShadow(down: CGFloat, blur: CGFloat, _ alpha: CGFloat, _ draw: () -> Void) {
        context.saveGState()
        // Shadows are measured in pixels and point up the canvas
        let scale = CGFloat(pixels) / 1024
        context.setShadow(offset: CGSize(width: 0, height: -down * scale), blur: blur * scale, color: colour(0x00222A, alpha))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // The tile every Mac icon sits on
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    withShadow(down: 10, blur: 24, 0.35) { fill(tile, from: 0x2FB3AC, to: 0x0C5566) }

    // The box. What is behind the arrow first: the inside and the side flaps
    let (boxLeft, boxRight, boxTop, boxBottom): (CGFloat, CGFloat, CGFloat, CGFloat) = (554, 814, 574, 784)
    let (backLeft, backRight, backTop): (CGFloat, CGFloat, CGFloat) = (590, 778, 506)
    withShadow(down: 8, blur: 22, 0.35) {
        fill(shape([(boxLeft, boxTop), (backLeft, backTop), (backRight, backTop), (boxRight, boxTop), (boxRight, boxBottom), (boxLeft, boxBottom)]),
             from: 0x5A3314, to: 0x7A4A20)
        fill(shape([(boxLeft, boxTop), (backLeft, backTop), (backLeft - 50, backTop - 22), (boxLeft - 54, boxTop - 22)]), from: 0xF0BE7C, to: 0xDDA45E)
        fill(shape([(boxRight, boxTop), (backRight, backTop), (backRight + 50, backTop - 22), (boxRight + 54, boxTop - 22)]), from: 0xF0BE7C, to: 0xDDA45E)
    }

    // The arrow, up from behind the files and down into the box
    let middle = (boxLeft + boxRight) / 2
    let thickness: CGFloat = isSmall ? 74 : 54
    let headWidth: CGFloat = isSmall ? 184 : 150
    let headTop: CGFloat = isSmall ? 412 : 432
    let start: CGFloat = 330
    withShadow(down: 8, blur: 20, 0.4) {
        let shaft = CGMutablePath()
        shaft.move(to: CGPoint(x: start, y: 500))
        shaft.addCurve(to: CGPoint(x: middle, y: headTop + 10), control1: CGPoint(x: start, y: 130), control2: CGPoint(x: middle, y: 130))
        context.setStrokeColor(colour(0xFFD84A))
        context.setLineWidth(thickness)
        context.setLineCap(.butt)
        context.addPath(shaft)
        context.strokePath()
        // Stroked as well as filled, which rounds its corners
        let head = shape([(middle - headWidth / 2, headTop), (middle + headWidth / 2, headTop), (middle, headTop + headWidth * 0.66)])
        context.setFillColor(colour(0xFFD84A))
        context.setLineWidth(18)
        context.setLineJoin(.round)
        context.addPath(head)
        context.drawPath(using: .fillStroke)
    }

    // The stack of files, the one in front last
    let page = CGSize(width: 236, height: 306)
    let fold: CGFloat = isSmall ? 84 : 66
    let step: CGFloat = isSmall ? 48 : 32
    for place in (0...(isSmall ? 1 : 2)).reversed() {
        let left = 160 + CGFloat(place) * step, top = 478 - CGFloat(place) * step
        let right = left + page.width, bottom = top + page.height
        let sheet = CGMutablePath()
        sheet.move(to: CGPoint(x: right - fold, y: top))
        sheet.addLine(to: CGPoint(x: right, y: top + fold))
        sheet.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: left, y: bottom), radius: 20)
        sheet.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left, y: top), radius: 20)
        sheet.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: right, y: top), radius: 20)
        sheet.closeSubpath()
        let (light, dark): (UInt32, UInt32) = [(0xFFFFFF, 0xE9F1F2), (0xD3E3E5, 0xBDD2D6), (0xA9C6CB, 0x93B4BB)][place]
        withShadow(down: 6, blur: 18, 0.35) { fill(sheet, from: light, to: dark) }

        guard place == 0 else { continue }
        // The turned-down corner
        let corner = CGMutablePath()
        corner.move(to: CGPoint(x: right - fold, y: top))
        corner.addArc(tangent1End: CGPoint(x: right - fold, y: top + fold), tangent2End: CGPoint(x: right, y: top + fold), radius: 14)
        corner.addLine(to: CGPoint(x: right, y: top + fold))
        corner.closeSubpath()
        fill(corner, from: 0xA9C6CB, to: 0x8FB2B9)
        // Lines of writing, where there is room for them
        guard pixels > 16 else { continue }
        context.setStrokeColor(colour(isSmall ? 0x7FA5AD : 0x9DBBC1))
        context.setLineCap(.round)
        context.setLineWidth(isSmall ? 34 : 18)
        let lines: [(CGFloat, CGFloat)] = isSmall ? [(150, 150), (228, 110)] : [(118, 160), (162, 160), (206, 160), (250, 96)]
        for (down, length) in lines {
            context.move(to: CGPoint(x: left + 38, y: top + down))
            context.addLine(to: CGPoint(x: left + 38 + length, y: top + down))
        }
        context.strokePath()
    }

    // The front of the box, with its flap folded down
    fill(shape([(boxLeft, boxTop), (boxRight, boxTop), (boxRight, boxBottom), (boxLeft, boxBottom)]), from: 0xD39A55, to: 0xB97C38)
    let flap = shape([(boxLeft, boxTop), (boxRight, boxTop), (boxRight + 18, boxTop + 64), (boxLeft - 18, boxTop + 64)])
    if isSmall {
        fill(flap, from: 0xF0BE7C, to: 0xE5AF69)
    } else {
        withShadow(down: 6, blur: 12, 0.3) { fill(flap, from: 0xF0BE7C, to: 0xE5AF69) }
    }
}

func png(pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    drawIcon(in: context, pixels: pixels)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let catalog = URL(fileURLWithPath: "macos/App/Resources/Assets.xcassets")
let iconSet = catalog.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)
let info = "\"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }"
try "{\n  \(info)\n}\n".write(to: catalog.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

var images: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let file = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png(pixels: points * scale).write(to: iconSet.appendingPathComponent(file))
        images.append("""
            {
              "filename" : "\(file)",
              "idiom" : "mac",
              "scale" : "\(scale)x",
              "size" : "\(points)x\(points)"
            }
        """)
    }
}
try "{\n  \"images\" : [\n\(images.joined(separator: ",\n"))\n  ],\n  \(info)\n}\n"
    .write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Wrote \(images.count) pictures to \(iconSet.path)")
