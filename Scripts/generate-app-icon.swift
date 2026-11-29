// Generates the Sektora macOS app icon from the brand-manual geometry.
// Symbol: five treemap modules on a proportional 346x346 grid (gutter 28,
// corner radius 16), measured from Sektora_Identidade_Visual_V1.1 p.03.
// Tile: deep-forest gradient squircle with a near-black ring (manual p.08).
// Run: swift Scripts/generate-app-icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outDir = "Radix/Assets.xcassets/AppIcon.appiconset"

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// Brand palette (manual p.04) — exact HEX, no recoloring.
let mint = rgb(0x6EE7B7)
let emerald = rgb(0x34D399)
let teal = rgb(0x0D9488)

// Module rects in the 346-unit symbol box, origin top-left (manual p.03).
struct Module { let x, y, w, h: CGFloat; let color: CGColor }
let modules: [Module] = [
    Module(x: 0,   y: 0,   w: 180, h: 210, color: mint),    // A1–C3
    Module(x: 208, y: 0,   w: 138, h: 122, color: emerald), // D1–E2
    Module(x: 208, y: 150, w: 138, h: 196, color: teal),    // D3–E5
    Module(x: 0,   y: 238, w: 78,  h: 108, color: teal),    // A4–A5
    Module(x: 106, y: 238, w: 74,  h: 108, color: emerald), // B4–C5
]
let symbolBox: CGFloat = 346
let moduleRadius: CGFloat = 16

// Apple-like squircle via superellipse |x/a|^n + |y/b|^n = 1.
func squircle(center: CGPoint, size: CGFloat, n: CGFloat) -> CGPath {
    let a = size / 2
    let path = CGMutablePath()
    let steps = 1440
    for i in 0...steps {
        let t = 2 * CGFloat.pi * CGFloat(i) / CGFloat(steps)
        let c = cos(t), s = sin(t)
        let x = center.x + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = center.y + a * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
        else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

func renderMaster() -> CGImage {
    let S: CGFloat = 1024
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // Work in top-left coordinates.
    ctx.translateBy(x: 0, y: S)
    ctx.scaleBy(x: 1, y: -1)

    // Tile: 824pt squircle centered, gradient top -> bottom, dark ring.
    let tile = squircle(center: CGPoint(x: S / 2, y: S / 2), size: 824, n: 4.8)
    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()
    let grad = CGGradient(colorsSpace: cs,
                          colors: [rgb(0x0F4F46), rgb(0x093630)] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 130, y: 130),
                           end: CGPoint(x: 894, y: 894), options: [])
    ctx.restoreGState()
    ctx.addPath(tile)
    ctx.setStrokeColor(rgb(0x05201C))
    ctx.setLineWidth(9)
    ctx.strokePath()

    // Symbol: 520pt wide, centered (clear space 152pt >= 10% rule).
    let symSize: CGFloat = 520
    let scale = symSize / symbolBox
    let ox = (S - symSize) / 2, oy = (S - symSize) / 2
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 16,
                  color: rgb(0x000000, 0.30))
    for m in modules {
        let rect = CGRect(x: ox + m.x * scale, y: oy + m.y * scale,
                          width: m.w * scale, height: m.h * scale)
        let path = CGPath(roundedRect: rect, cornerWidth: moduleRadius * scale,
                          cornerHeight: moduleRadius * scale, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(m.color)
        ctx.fillPath()
    }
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

func resized(_ master: CGImage, to px: Int) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(master, in: CGRect(x: 0, y: 0, width: px, height: px))
    return ctx.makeImage()!
}

let master = renderMaster()
let slots: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for slot in slots {
    let img = slot.px == 1024 ? master : resized(master, to: slot.px)
    writePNG(img, to: "\(outDir)/\(slot.name)")
    print("wrote \(slot.name) (\(slot.px)px)")
}
// Preview master for visual review.
writePNG(master, to: "/tmp/sektora-icon-preview.png")
print("done")