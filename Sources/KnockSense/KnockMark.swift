import AppKit

/// The KnockSense mark — a K whose leg is two knocks — drawn in code for the menu bar.
/// Geometry is the small-size cut from brand/logo/knocksense-symbol-small.svg (256-unit grid).
enum KnockMark {
    enum Style { case normal, knocked, paused }

    private static let stem = NSRect(x: 48, y: 32, width: 48, height: 192)
    private static let armStart = NSPoint(x: 72, y: 151.94)
    private static let armTip = NSPoint(x: 167.94, y: 56)
    private static let strokeWidth: CGFloat = 48
    private static let knocks = [NSPoint(x: 159, y: 154.04), NSPoint(x: 204.96, y: 200)]
    private static let knockRadius: CGFloat = 26
    private static let bounds = NSRect(x: 48, y: 32, width: 183, height: 194)

    /// A template image (adapts to light/dark menu bars). `knocked` pops the two dots for a moment;
    /// `paused` is drawn faint.
    static func menuBarImage(_ style: Style) -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let scale: CGFloat = 15.5 / bounds.height
            // x' = scale·x + tX, y' = scale·y + tY: fit the mark's bounds into the centre of the image.
            let transform = AffineTransform(m11: scale, m12: 0, m21: 0, m22: scale,
                                            tX: (side - bounds.width * scale) / 2 - bounds.minX * scale,
                                            tY: (side - bounds.height * scale) / 2 - bounds.minY * scale)

            var parts: [NSBezierPath] = [
                NSBezierPath(roundedRect: stem, xRadius: strokeWidth / 2, yRadius: strokeWidth / 2),
                capsule(from: armStart, to: armTip, width: strokeWidth),
            ]
            let radius = style == .knocked ? knockRadius + 4 : knockRadius
            for centre in knocks {
                parts.append(NSBezierPath(ovalIn: NSRect(x: centre.x - radius, y: centre.y - radius,
                                                         width: radius * 2, height: radius * 2)))
            }
            // Fill the parts one by one (so overlaps never cancel out) inside one transparency layer,
            // so the faint paused mark fades as a whole instead of darkening where strokes overlap.
            let context = NSGraphicsContext.current?.cgContext
            context?.setAlpha(style == .paused ? 0.4 : 1)
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
            NSColor.black.setFill()
            for part in parts {
                part.transform(using: transform)
                part.fill()
            }
            context?.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "KnockSense"
        return image
    }

    private static func capsule(from start: NSPoint, to end: NSPoint, width: CGFloat) -> NSBezierPath {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        let path = NSBezierPath(roundedRect: NSRect(x: 0, y: -width / 2, width: length, height: width),
                                xRadius: width / 2, yRadius: width / 2)
        // Rotate the horizontal capsule to the arm's angle, then move it to `start`.
        let angle = atan2(dy, dx)
        path.transform(using: AffineTransform(m11: cos(angle), m12: sin(angle), m21: -sin(angle), m22: cos(angle),
                                              tX: start.x, tY: start.y))
        return path
    }
}
