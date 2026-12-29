import AppKit

// Keep the gaps around the waveform open at menu bar size.
func makeStatusIcon() -> NSImage {
    let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        NSColor.black.set()
        for (start, end) in [(201, 339), (34, 146)] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: 7.5,
                          startAngle: CGFloat(start), endAngle: CGFloat(end))
            arc.lineWidth = 1.75
            arc.lineCapStyle = .round
            arc.stroke()
        }
        let signal = NSBezierPath()
        signal.move(to: NSPoint(x: 1.25, y: 9.5))
        signal.line(to: NSPoint(x: 4.5, y: 9.5))
        signal.line(to: NSPoint(x: 6.25, y: 5.25))
        signal.line(to: NSPoint(x: 8.75, y: 12))
        signal.line(to: NSPoint(x: 11, y: 7.25))
        signal.line(to: NSPoint(x: 12.25, y: 9.5))
        signal.line(to: NSPoint(x: 13.25, y: 9.5))
        signal.lineWidth = 1.8
        signal.lineCapStyle = .round
        signal.lineJoinStyle = .round
        signal.stroke()
        NSBezierPath(ovalIn: NSRect(x: 15.25, y: 8.25, width: 2.5, height: 2.5)).fill()
        return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "mTaskManager"
    return icon
}
