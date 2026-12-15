import AppKit

enum LidlyIcon {
    case crescent, sun, warning

    static func status(failed: Bool, holding: Bool) -> Self {
        failed ? .warning : holding ? .sun : .crescent
    }

    func menuImage(description: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            self.draw(in: context, rect: rect, color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    // Shared 100-unit artwork, with the origin at the top left.
    func draw(in context: CGContext, rect: CGRect, color: CGColor) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 100, y: rect.height / 100)
        context.setFillColor(color)
        context.move(to: CGPoint(x: 8, y: 69))
        context.addLine(to: CGPoint(x: 92, y: 57))
        context.addLine(to: CGPoint(x: 92, y: 63))
        context.addLine(to: CGPoint(x: 36, y: 71))
        context.addLine(to: CGPoint(x: 92, y: 71))
        context.addLine(to: CGPoint(x: 92, y: 78))
        context.addLine(to: CGPoint(x: 8, y: 78))
        context.fillPath()

        context.translateBy(x: 39, y: 36)
        switch self {
        case .crescent:
            context.rotate(by: -25 * .pi / 180)
            // Both circular arcs meet at (10, ±16).
            let outer = asin(CGFloat(16) / 19)
            let inner = asin(CGFloat(16) / 17)
            context.addArc(center: CGPoint(x: 10 - sqrt(105), y: 0), radius: 19,
                           startAngle: -outer, endAngle: outer, clockwise: true)
            context.addArc(center: CGPoint(x: 10 + sqrt(33), y: 0), radius: 17,
                           startAngle: .pi - inner, endAngle: .pi + inner, clockwise: false)
            context.fillPath()
        case .sun:
            context.fillEllipse(in: CGRect(x: -10, y: -10, width: 20, height: 20))
            for _ in 0..<8 {
                context.fill(CGRect(x: -2.35, y: -21, width: 4.7, height: 7))
                context.rotate(by: .pi / 4)
            }
        case .warning:
            context.fill(CGRect(x: -5, y: -19, width: 10, height: 23))
            context.fillEllipse(in: CGRect(x: -5, y: 9, width: 10, height: 10))
        }
    }
}
