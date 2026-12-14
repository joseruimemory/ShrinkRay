import SwiftUI
import AppKit

/// Ponte AppKit nativa para **arrastar múltiplos ficheiros de uma só vez** directamente
/// da janela do Shrink Ray para o Proton Mail, WhatsApp, Safari ou Finder.
struct MultiFileDragHandle: NSViewRepresentable {
    let urls: [URL]
    let title: String

    func makeNSView(context: Context) -> DragHandleNSView {
        let v = DragHandleNSView()
        v.urls = urls
        v.title = title
        return v
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.urls = urls
        nsView.title = title
        nsView.needsDisplay = true
    }

    final class DragHandleNSView: NSView, NSDraggingSource {
        var urls: [URL] = []
        var title: String = ""
        private var isHovered = false
        private var trackingArea: NSTrackingArea?

        override var isFlipped: Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let t = trackingArea { removeTrackingArea(t) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
            NSCursor.openHand.set()
            needsDisplay = true
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
            NSCursor.arrow.set()
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bgColor: NSColor = isDark
                ? (isHovered ? NSColor(srgbRed: 0.23, green: 0.34, blue: 0.28, alpha: 1) : NSColor(srgbRed: 0.18, green: 0.27, blue: 0.22, alpha: 1))
                : (isHovered ? NSColor(srgbRed: 0.80, green: 0.89, blue: 0.84, alpha: 1) : NSColor(srgbRed: 0.85, green: 0.92, blue: 0.88, alpha: 1))
            let strokeColor: NSColor = isDark
                ? NSColor(srgbRed: 0.45, green: 0.78, blue: 0.60, alpha: 0.55)
                : NSColor(srgbRed: 0.24, green: 0.54, blue: 0.38, alpha: 0.45)
            let textColor: NSColor = isDark
                ? NSColor(srgbRed: 0.91, green: 0.95, blue: 0.92, alpha: 1)
                : NSColor(srgbRed: 0.12, green: 0.24, blue: 0.17, alpha: 1)

            let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            bgColor.setFill()
            path.fill()
            strokeColor.setStroke()
            path.lineWidth = 1
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: textColor
            ]
            let attrStr = NSAttributedString(string: title, attributes: attrs)
            let sz = attrStr.size()
            attrStr.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2))
        }

        override func mouseDragged(with event: NSEvent) {
            guard !urls.isEmpty else { return }
            let draggingItems: [NSDraggingItem] = urls.enumerated().map { idx, url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 44, height: 44)
                let offset = CGFloat(min(idx, 4)) * 5
                item.setDraggingFrame(NSRect(x: offset, y: offset, width: 44, height: 44), contents: icon)
                return item
            }
            beginDraggingSession(with: draggingItems, event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
