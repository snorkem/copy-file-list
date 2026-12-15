// Draws the app's icon into App/Resources/Assets.xcassets. Run from the repository's top folder:
//
//     swift macos/tools/make-icon.swift
//
// Two frames of video, one behind the other for a copy. The front one shows a burned-in file name
// inside the yellow box of the app's burn-in window.
import AppKit

func colour(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// Draws the icon on a canvas of 1024 by 1024 points, measured from the top left corner.
func drawIcon(in context: CGContext, pixels: Int) {
    let isSmall = pixels <= 64
    func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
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
    func shadow(_ path: CGPath, down: CGFloat, blur: CGFloat, _ alpha: CGFloat) {
        context.saveGState()
        // Shadows are measured in pixels and point up the canvas
        let scale = CGFloat(pixels) / 1024
        context.setShadow(offset: CGSize(width: 0, height: -down * scale), blur: blur * scale, color: colour(0x000000, alpha))
        context.addPath(path)
        context.setFillColor(colour(0x20242B))
        context.fillPath()
        context.restoreGState()
    }

    // The tile every Mac icon sits on
    let tile = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    shadow(tile, down: 10, blur: 24, 0.3)
    fill(tile, from: 0x3C4450, to: 0x1B1F26)

    // The frame behind: the original
    let back = rounded(CGRect(x: 324, y: 236, width: 470, height: 352), 38)
    fill(back, from: 0x7C8797, to: 0x5C6675)

    // The frame in front: the copy
    let frame = CGRect(x: 208, y: 372, width: 540, height: 404)
    let front = rounded(frame, 42)
    shadow(front, down: 14, blur: 40, 0.55)
    fill(front, from: 0x5AA9E6, to: 0x2B5C9E)
    // A hill line, so it reads as a picture
    context.saveGState()
    context.addPath(front)
    context.clip()
    let hills = CGMutablePath()
    hills.move(to: CGPoint(x: frame.minX, y: 610))
    hills.addCurve(to: CGPoint(x: 500, y: 590), control1: CGPoint(x: 300, y: 480), control2: CGPoint(x: 400, y: 520))
    hills.addCurve(to: CGPoint(x: frame.maxX, y: 560), control1: CGPoint(x: 580, y: 500), control2: CGPoint(x: 670, y: 490))
    hills.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
    hills.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
    hills.closeSubpath()
    context.addPath(hills)
    context.setFillColor(colour(0x1D3F6E))
    context.fillPath()
    context.restoreGState()

    // The burned-in name and its box
    let box = isSmall ? CGRect(x: 252, y: 618, width: 452, height: 112) : CGRect(x: 256, y: 634, width: 444, height: 92)
    context.setFillColor(colour(0x0B0D10))
    context.fill(box)
    if isSmall {
        // Letters would be mush at this size
        context.setFillColor(colour(0xFFFFFF))
        context.fill(CGRect(x: 300, y: 656, width: 290, height: 36))
    } else {
        let name = NSAttributedString(string: "A001_C002.mov", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 51, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let line = CTLineCreateWithAttributedString(name)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: box.midX - width / 2, y: box.midY + 17)
        CTLineDraw(line, context)
        context.restoreGState()
    }
    let yellow = colour(0xFFC233)
    context.setStrokeColor(yellow)
    context.setLineWidth(isSmall ? 26 : 13)
    context.stroke(box)
    if !isSmall {
        context.setFillColor(yellow)
        for x in [box.minX, box.maxX] {
            for y in [box.minY, box.maxY] {
                context.fill(CGRect(x: x - 19, y: y - 19, width: 38, height: 38))
            }
        }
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
