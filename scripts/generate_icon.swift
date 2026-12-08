import AppKit
import ImageIO

let outputICNSPath = CommandLine.arguments[1]
let outputURL = URL(fileURLWithPath: outputICNSPath)

let sizes: [CGFloat] = [16, 32, 64, 128, 256, 512, 1024]
guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, "com.apple.icns" as CFString, sizes.count, nil) else {
    fputs("Failed to create CGImageDestination for icns\n", stderr)
    exit(1)
}

for px in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px),
        pixelsHigh: Int(px),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = px * 0.08
    let rect = NSRect(x: inset, y: inset, width: px - inset * 2, height: px - inset * 2)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.12, green: 0.42, blue: 0.95, alpha: 1.0),
        NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.82, alpha: 1.0)
    ])!
    gradient.draw(in: path, angle: -45)

    // 使用纯矢量绘制三叉分流箭头，避免无头环境下 SF Symbol 渲染依赖
    NSColor.white.setStroke()
    NSColor.white.setFill()
    let lineW = max(2.0, px * 0.075)

    let trunk = NSBezierPath()
    trunk.lineWidth = lineW
    trunk.lineCapStyle = .round
    trunk.lineJoinStyle = .round
    trunk.move(to: NSPoint(x: px * 0.50, y: px * 0.24))
    trunk.line(to: NSPoint(x: px * 0.50, y: px * 0.48))
    trunk.line(to: NSPoint(x: px * 0.31, y: px * 0.68))
    trunk.move(to: NSPoint(x: px * 0.50, y: px * 0.48))
    trunk.line(to: NSPoint(x: px * 0.69, y: px * 0.68))
    trunk.stroke()

    // 左上箭头尖 & 右上箭头尖
    let headL = NSBezierPath()
    headL.lineWidth = lineW * 0.88
    headL.lineCapStyle = .round
    headL.lineJoinStyle = .round
    headL.move(to: NSPoint(x: px * 0.27, y: px * 0.56))
    headL.line(to: NSPoint(x: px * 0.27, y: px * 0.72))
    headL.line(to: NSPoint(x: px * 0.43, y: px * 0.72))
    headL.stroke()

    let headR = NSBezierPath()
    headR.lineWidth = lineW * 0.88
    headR.lineCapStyle = .round
    headR.lineJoinStyle = .round
    headR.move(to: NSPoint(x: px * 0.57, y: px * 0.72))
    headR.line(to: NSPoint(x: px * 0.73, y: px * 0.72))
    headR.line(to: NSPoint(x: px * 0.73, y: px * 0.56))
    headR.stroke()

    NSGraphicsContext.restoreGraphicsState()

    if let cgImg = rep.cgImage {
        CGImageDestinationAddImage(dest, cgImg, nil)
    }
}

if !CGImageDestinationFinalize(dest) {
    fputs("Failed to finalize icns\n", stderr)
    exit(1)
}
