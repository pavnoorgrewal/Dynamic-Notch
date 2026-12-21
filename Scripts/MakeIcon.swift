import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func render(points: Int, scale: Int) throws {
    let pixels = points * scale
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
    context.scaleBy(x: CGFloat(pixels) / 128, y: CGFloat(pixels) / 128)
    let body = CGPath(roundedRect: CGRect(x: 9, y: 10, width: 110, height: 110),
                      cornerWidth: 26, cornerHeight: 26, transform: nil)
    context.saveGState()
    context.addPath(body)
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [CGColor(red: 0.14, green: 0.22, blue: 0.26, alpha: 1),
                                       CGColor(red: 0.035, green: 0.08, blue: 0.10, alpha: 1)] as CFArray,
                              locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 24, y: 120), end: CGPoint(x: 110, y: 10), options: [])
    context.setStrokeColor(CGColor(red: 0.83, green: 0.91, blue: 0.94, alpha: 0.2))
    context.setLineWidth(2)
    context.addPath(body)
    context.strokePath()
    context.restoreGState()

    context.setStrokeColor(CGColor(red: 0.98, green: 0.73, blue: 0.46, alpha: 1))
    context.setLineWidth(8)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: 31, y: 73))
    context.addLine(to: CGPoint(x: 40, y: 73))
    context.addCurve(to: CGPoint(x: 64, y: 49), control1: CGPoint(x: 45, y: 73), control2: CGPoint(x: 45, y: 49))
    context.addCurve(to: CGPoint(x: 88, y: 73), control1: CGPoint(x: 83, y: 49), control2: CGPoint(x: 83, y: 73))
    context.addLine(to: CGPoint(x: 97, y: 73))
    context.strokePath()
    context.setFillColor(CGColor(red: 0.61, green: 0.93, blue: 0.86, alpha: 1))
    context.fillEllipse(in: CGRect(x: 59, y: 75, width: 10, height: 10))

    guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
    let suffix = scale == 2 ? "@2x" : ""
    try png.write(to: directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
}

for points in [16, 32, 128, 256, 512] {
    try render(points: points, scale: 1)
    try render(points: points, scale: 2)
}
