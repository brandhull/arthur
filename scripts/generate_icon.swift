// Renders Arthur's icon: an SF Symbol, off-white, on the deep blue gradient
// shared with Emerson, Jim and Basecomp (same stops, same corner radius).
//
// Run from the project folder:  swift scripts/generate_icon.swift [symbol]
import AppKit

let symbol = CommandLine.arguments.dropFirst().first ?? "cpu"
let cornerRatio = 0.225
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: Int) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255,
                                            CGFloat(hex & 255) / 255, 1])!
}

func render(_ pixels: Int, rounded: Bool) -> Data {
    let side = CGFloat(pixels)
    let info = rounded ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast  // iOS icons have no alpha
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: info.rawValue)!
    let square = CGRect(x: 0, y: 0, width: side, height: side)
    if rounded {
        context.addPath(CGPath(roundedRect: square, cornerWidth: side * cornerRatio,
                               cornerHeight: side * cornerRatio, transform: nil))
        context.clip()
    }
    let gradient = CGGradient(colorsSpace: space,
                              colors: [rgb(0x1F4090), rgb(0x1A3379), rgb(0x132660), rgb(0x101B4C)] as CFArray,
                              locations: [0, 0.35, 0.75, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])

    // Heavier strokes at the smallest sizes so the mark doesn't fade away.
    let weight: NSFont.Weight = pixels <= 32 ? .semibold : .regular
    let configuration = NSImage.SymbolConfiguration(pointSize: side, weight: weight)
        .applying(.init(paletteColors: [NSColor(cgColor: rgb(0xF3F3EE))!]))
    guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else { fatalError("No symbol named \(symbol)") }
    let scale = side * 0.72 / max(image.size.width, image.size.height)
    let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

func write(_ data: Data, _ path: String) { try! data.write(to: URL(fileURLWithPath: path)) }

let mac = "App/Resources-Mac/Assets.xcassets/AppIcon.appiconset"
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        write(render(points * scale, rounded: true), "\(mac)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png")
    }
}
write(render(1024, rounded: false), "App/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png")
print("Wrote Arthur's icons with the \(symbol) symbol")
