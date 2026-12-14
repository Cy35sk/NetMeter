import AppKit
import Foundation

// 生成 1024x1024 应用图标：渐变圆角底 + 双向箭头
let side = 1024.0
let image = NSImage(size: NSSize(width: side, height: side))
image.lockFocus()

guard let ctx = NSGraphicsContext.current else { exit(1) }
ctx.imageInterpolation = .high

// 圆角矩形底（macOS 图标留白约 10%）
let inset = side * 0.09
let rect = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
let radius = rect.width * 0.225
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.16, green: 0.40, blue: 0.94, alpha: 1.0),
    NSColor(srgbRed: 0.20, green: 0.72, blue: 0.86, alpha: 1.0)
])
gradient?.draw(in: path, angle: -55)

// 内层高光
NSColor.white.withAlphaComponent(0.14).setStroke()
path.lineWidth = 3
path.stroke()

// 箭头符号
if let symbol = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: nil) {
    let config = NSImage.SymbolConfiguration(pointSize: 420, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white]))
    if let tinted = symbol.withSymbolConfiguration(config) {
        let w = tinted.size.width
        let h = tinted.size.height
        let scale = min(560 / w, 560 / h)
        let dw = w * scale
        let dh = h * scale
        tinted.draw(in: NSRect(x: (side - dw) / 2, y: (side - dh) / 2, width: dw, height: dh))
    }
}

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    exit(1)
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
try png.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
