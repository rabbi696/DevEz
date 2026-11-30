// Regenerate the macOS template menu bar and in-window marks from DevEz's terminal glyph:
// swift design/gen-macos-mark.swift
import AppKit
import CoreGraphics
import Foundation

let resources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("macos/Resources", isDirectory: true)

func render(size: Int, alpha: CGFloat, warning: Bool) throws -> Data {
    let bytes = UnsafeMutableRawPointer.allocate(byteCount: size * size * 4, alignment: 16)
    defer { bytes.deallocate() }
    bytes.initializeMemory(as: UInt8.self, repeating: 0, count: size * size * 4)
    guard let context = CGContext(data: bytes, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw NSError(domain: "DevEzIcons", code: 1)
    }
    let scale = CGFloat(size)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.setStrokeColor(CGColor(gray: 0, alpha: alpha))
    context.setLineWidth(scale * 0.085)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: scale * 0.20, y: scale * 0.72))
    context.addLine(to: CGPoint(x: scale * 0.42, y: scale * 0.50))
    context.addLine(to: CGPoint(x: scale * 0.20, y: scale * 0.28))
    context.move(to: CGPoint(x: scale * 0.55, y: scale * 0.28))
    context.addLine(to: CGPoint(x: scale * 0.84, y: scale * 0.28))
    context.strokePath()
    if warning {
        let badge = CGRect(x: scale * 0.73, y: scale * 0.05, width: scale * 0.22, height: scale * 0.22)
        context.setBlendMode(.clear)
        context.fillEllipse(in: badge.insetBy(dx: -scale * 0.035, dy: -scale * 0.035))
        context.setBlendMode(.normal)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillEllipse(in: badge)
    }
    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "DevEzIcons", code: 2)
    }
    return png
}

for (suffix, alpha, warning) in [("", 1.0, false), ("Stopped", 0.45, false), ("Warning", 1.0, true)] {
    for (name, size) in [("MenuBar\(suffix)", 18), ("MenuBar\(suffix)@2x", 36), ("LogoMark\(suffix)", 128)] {
        try render(size: size, alpha: alpha, warning: warning)
            .write(to: resources.appendingPathComponent("\(name).png"))
    }
}
