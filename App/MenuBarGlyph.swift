import AppKit

extension NSImage {
    /// Nudge's menu bar glyph: a branch whose head is a solid clock with cut-out hands. Drawn on an 18-pt grid as a
    /// template image, so the hands are true transparency and it tints with the menu bar. Stale dims it.
    static func nudgeGlyph(stale: Bool = false) -> NSImage {
        nudgeBranchGlyph(stale: stale, authored: false)
    }

    static func nudgeAuthoredGlyph(stale: Bool = false) -> NSImage {
        nudgeBranchGlyph(stale: stale, authored: true)
    }

    private static func nudgeBranchGlyph(stale: Bool, authored: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            // One transparency layer so overlapping strokes dim evenly instead of stacking up darker.
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.setAlpha(stale ? 0.45 : 1)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { cg.endTransparencyLayer() }
            NSColor.black.set()

            let trunk = NSBezierPath()
            trunk.move(to: NSPoint(x: 4.5, y: 5.3))
            trunk.line(to: NSPoint(x: 4.5, y: 12.7))
            trunk.lineWidth = 1.6
            trunk.lineCapStyle = .round
            trunk.stroke()

            for y in [3.6, 14.4] {
                let node = NSBezierPath(ovalIn: NSRect(x: 4.5 - 1.7, y: y - 1.7, width: 3.4, height: 3.4))
                node.lineWidth = 1.4
                node.stroke()
            }

            let branch = NSBezierPath()
            if authored {
                branch.move(to: NSPoint(x: 12.4, y: 11.6))
                branch.appendArc(withCenter: NSPoint(x: 9.8, y: 11.6), radius: 2.6, startAngle: 0, endAngle: 90, clockwise: false)
            } else {
                branch.move(to: NSPoint(x: 12.4, y: 10.8))
                branch.line(to: NSPoint(x: 12.4, y: 11.4))
                branch.appendArc(withCenter: NSPoint(x: 9.6, y: 11.4), radius: 2.8, startAngle: 0, endAngle: 90, clockwise: false)
            }
            branch.line(to: NSPoint(x: 6.4, y: 14.2))
            branch.lineWidth = 1.6
            branch.lineCapStyle = .round
            branch.lineJoinStyle = .round
            branch.stroke()

            if authored {
                NSBezierPath(ovalIn: NSRect(x: 9.9, y: 1.4, width: 5, height: 5)).fill()
                let shoulders = NSBezierPath()
                shoulders.move(to: NSPoint(x: 7.9, y: 10.6))
                shoulders.curve(to: NSPoint(x: 12.4, y: 6.5), controlPoint1: NSPoint(x: 7.9, y: 8.1), controlPoint2: NSPoint(x: 9.9, y: 6.5))
                shoulders.curve(to: NSPoint(x: 16.9, y: 10.6), controlPoint1: NSPoint(x: 14.9, y: 6.5), controlPoint2: NSPoint(x: 16.9, y: 8.1))
                shoulders.curve(to: NSPoint(x: 16, y: 11.5), controlPoint1: NSPoint(x: 16.9, y: 11.1), controlPoint2: NSPoint(x: 16.5, y: 11.5))
                shoulders.line(to: NSPoint(x: 8.8, y: 11.5))
                shoulders.curve(to: NSPoint(x: 7.9, y: 10.6), controlPoint1: NSPoint(x: 8.3, y: 11.5), controlPoint2: NSPoint(x: 7.9, y: 11.1))
                shoulders.close()
                shoulders.fill()
                return true
            }

            NSBezierPath(ovalIn: NSRect(x: 12.4 - 4.6, y: 6.2 - 4.6, width: 9.2, height: 9.2)).fill()

            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let hands = NSBezierPath()
            hands.move(to: NSPoint(x: 12.4, y: 3.4))
            hands.line(to: NSPoint(x: 12.4, y: 6.2))
            hands.line(to: NSPoint(x: 14.6, y: 7.4))
            hands.lineWidth = 1.3
            hands.lineCapStyle = .round
            hands.lineJoinStyle = .round
            hands.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// One template image so the clock, counts, separator and person all inherit the system menu bar foreground.
    /// NSTextAttachment images in a button title don't get the same template treatment as its image.
    static func nudgeSplitGlyph(reviews: Int, authored: Int, stale: Bool, font: NSFont) -> NSImage {
        let review = NSImage.nudgeGlyph(stale: stale)
        let person = NSImage.nudgeAuthoredGlyph(stale: stale)
        let reviewCount = NSAttributedString(string: "\(reviews)", attributes: [.font: font, .foregroundColor: NSColor.black])
        let authoredCount = NSAttributedString(string: "\(authored)", attributes: [.font: font, .foregroundColor: NSColor.black])
        let ruleX = 20 + ceil(reviewCount.size().width) + 5
        let personX = ruleX + 5
        let authoredX = personX + 20
        let image = NSImage(size: NSSize(width: authoredX + ceil(authoredCount.size().width), height: 18), flipped: true) { _ in
            review.draw(in: NSRect(origin: .zero, size: review.size), from: .zero, operation: .sourceOver,
                        fraction: 1, respectFlipped: true, hints: nil)
            reviewCount.draw(at: NSPoint(x: 20, y: (18 - reviewCount.size().height) / 2))
            NSColor.black.withAlphaComponent(0.35).setFill()
            NSRect(x: ruleX, y: 4, width: 1, height: 10).fill()
            person.draw(in: NSRect(origin: NSPoint(x: personX, y: 0), size: person.size), from: .zero, operation: .sourceOver,
                        fraction: 1, respectFlipped: true, hints: nil)
            authoredCount.draw(at: NSPoint(x: authoredX, y: (18 - authoredCount.size().height) / 2))
            return true
        }
        image.isTemplate = true
        return image
    }
}
