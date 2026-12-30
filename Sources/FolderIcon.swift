import AppKit

/// Assort's mark: a folder. Solid with papers going in when on, outline when off,
/// and a dot beside it when files need a decision.
enum FolderIcon {
    static func menuBar(isOn: Bool, needsYou: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            draw(isOn: isOn, needsYou: needsYou, color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Assort: \(isOn ? "on" : "off")\(needsYou ? ", files to review" : "")"
        return image
    }

    /// Draws in a 20 x 18 canvas.
    static func draw(isOn: Bool, needsYou: Bool, color: NSColor) {
        color.set()
        let lines = NSBezierPath()
        if isOn {
            // Two sheets standing behind a solid folder.
            NSBezierPath(roundedRect: NSRect(x: 2, y: 1.5, width: 16, height: 9), xRadius: 2.25, yRadius: 2.25).fill()
            lines.move(to: NSPoint(x: 3.75, y: 13))
            lines.line(to: NSPoint(x: 16.25, y: 13))
            lines.move(to: NSPoint(x: 5.75, y: 16))
            lines.line(to: NSPoint(x: 14.25, y: 16))
        } else {
            lines.move(to: NSPoint(x: 2.75, y: 4.25))
            lines.line(to: NSPoint(x: 2.75, y: 13.25))
            lines.appendArc(from: NSPoint(x: 2.75, y: 15), to: NSPoint(x: 4.5, y: 15), radius: 1.75)
            lines.line(to: NSPoint(x: 7.5, y: 15))
            lines.line(to: NSPoint(x: 9.5, y: 12.75))
            lines.line(to: NSPoint(x: 15.5, y: 12.75))
            lines.appendArc(from: NSPoint(x: 17.25, y: 12.75), to: NSPoint(x: 17.25, y: 11), radius: 1.75)
            lines.line(to: NSPoint(x: 17.25, y: 4.25))
            lines.appendArc(from: NSPoint(x: 17.25, y: 2.5), to: NSPoint(x: 15.5, y: 2.5), radius: 1.75)
            lines.line(to: NSPoint(x: 4.5, y: 2.5))
            lines.appendArc(from: NSPoint(x: 2.75, y: 2.5), to: NSPoint(x: 2.75, y: 4.25), radius: 1.75)
            lines.close()
        }
        lines.lineWidth = 1.5
        lines.lineCapStyle = .round
        lines.lineJoinStyle = .round
        lines.stroke()

        if needsYou {
            // Clear a ring around the dot so it stands out from the folder.
            let dot = NSRect(x: 15.6, y: 0.6, width: 3.8, height: 3.8)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.4, dy: -1.4)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            color.set()
            NSBezierPath(ovalIn: dot).fill()
        }
    }
}
