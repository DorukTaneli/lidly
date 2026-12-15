import AppKit

@main
struct AppIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels,
                    pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
                context.translateBy(x: 0, y: CGFloat(pixels))
                context.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
                let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
                context.setFillColor(CGColor(gray: 0.065, alpha: 1))
                context.addPath(CGPath(roundedRect: tile, cornerWidth: 182, cornerHeight: 182, transform: nil))
                context.fillPath()
                LidlyIcon.crescent.draw(in: context, rect: tile.insetBy(dx: 41, dy: 41), color: .white)
                let suffix = scale == 2 ? "@2x" : ""
                let file = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
                try bitmap.representation(using: .png, properties: [:])!.write(to: file)
            }
        }
    }
}
