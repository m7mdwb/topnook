//
//  PinDragOut.swift
//  Topnook
//
//  Dragging a pin hands the real thing over: a PNG file for a screenshot, text
//  for a note. If whatever is under the pointer takes it, that app gets it.
//  If nothing does, the pin stays on screen where it was let go.
//

import AppKit
import SwiftUI

/// Copies made for dragging. The app's own folder is off limits to other apps, so the
/// copies go to ~/Library/Caches/Topnook (allowed by a sandbox exception in the entitlements).
enum PinExport {
    static let folder: URL = {
        // NSHomeDirectory() is the sandbox container, this is the real home folder.
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Caches/Topnook", isDirectory: true)
    }()

    static func fileName(for pin: Pin) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot \(format.string(from: pin.createdAt)).png"
    }

    static func file(for pin: Pin, from source: URL, in folder: URL = folder) throws -> URL {
        // One folder per pin, so two captures in the same second can't swap places.
        let own = folder.appendingPathComponent(pin.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let copy = own.appendingPathComponent(fileName(for: pin))
        if !FileManager.default.fileExists(atPath: copy.path) {
            try FileManager.default.copyItem(at: source, to: copy)
        }
        // Counts as used today, so the clean-up leaves it alone.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: own.path)
        return copy
    }

    /// Copies not dragged for a week go. The pins themselves are kept elsewhere.
    static func cleanUp(in folder: URL = folder, olderThan age: TimeInterval = 7 * 86_400) {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in items where UUID(uuidString: item.lastPathComponent) != nil {
            let used = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let used, Date().timeIntervalSince(used) > age { try? FileManager.default.removeItem(at: item) }
        }
    }
}

/// Runs the drag. Kept apart from the views because the notch may close, and take
/// the pin's view with it, while the drag is still going.
@MainActor
final class PinDragOut: NSObject, NSDraggingSource {
    static let shared = PinDragOut()

    private var id: UUID?
    private var floatsWhenRefused = false

    /// - Parameter floatsWhenRefused: put the pin on screen if no app takes it.
    func begin(_ id: UUID, from view: NSView, event: NSEvent, floatsWhenRefused: Bool) {
        guard self.id == nil, let pin = PinStore.shared.pin(id), let writer = Self.content(of: pin) else { return }
        self.id = id
        self.floatsWhenRefused = floatsWhenRefused
        PinPreview.shared.hide()
        SharingStateManager.shared.beginInteraction()

        let picture = Self.picture(of: pin)
        let mouse = view.convert(event.locationInWindow, from: nil)
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(CGRect(x: mouse.x - picture.size.width / 2, y: mouse.y - picture.size.height / 2,
                                     width: picture.size.width, height: picture.size.height), contents: picture)
        let session = view.beginDraggingSession(with: [item], event: event, source: self)
        // Otherwise a refused pin would fly back to the notch before appearing where it was dropped.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    private static func content(of pin: Pin) -> NSPasteboardWriting? {
        guard let source = PinStore.shared.imageURL(for: pin) else { return pin.text as NSString }
        do {
            return try PinExport.file(for: pin, from: source) as NSURL
        } catch {
            NSLog("Pins: could not make a copy to drag: %@", error.localizedDescription)
            return FileManager.default.fileExists(atPath: source.path) ? source as NSURL : nil
        }
    }

    static func picture(of pin: Pin) -> NSImage {
        if let image = PinStore.shared.image(for: pin), image.size.width > 0, image.size.height > 0 {
            let scale = min(1, 220 / image.size.width, 160 / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            return NSImage(size: size, flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).addClip()
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.9)
                return true
            }
        }
        let note = Text(pin.text.isEmpty ? AttributedString("Empty note") : PinTextEditor.preview(pin.text, size: 12))
            .font(Font(PinTextEditor.font(12)))
            .foregroundStyle(Color(nsColor: PinPaper.ink))
            .padding(9)
            .frame(width: 124, height: 110, alignment: .topLeading)
            .background(pin.paper.color)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        let renderer = ImageRenderer(content: note)
        renderer.scale = 2
        return renderer.nsImage ?? NSImage(size: CGSize(width: 124, height: 110))
    }

    // MARK: - NSDraggingSource

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Nothing for our own windows: the shelf would otherwise swallow the pin.
        context == .outsideApplication ? .copy : []
    }

    nonisolated func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { finish(taken: !operation.isEmpty) }
    }

    private func finish(taken: Bool) {
        guard let id else { return }
        self.id = nil
        SharingStateManager.shared.endInteraction()
        // Esc ends a drag while the button is still down. That's a cancel, not a drop.
        let cancelled = NSEvent.pressedMouseButtons & 1 == 1
        guard !taken, !cancelled, floatsWhenRefused else { return }
        PinPanels.shared.drop(id, at: NSEvent.mouseLocation)
    }
}

/// Sits over a pin in the notch: click to open, drag to hand it over or float it.
struct PinDragSurface: NSViewRepresentable {
    let pinID: UUID
    var floatsWhenRefused = true
    var onClick: () -> Void = {}

    func makeNSView(context: Context) -> SurfaceView { SurfaceView() }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.pinID = pinID
        view.floatsWhenRefused = floatsWhenRefused
        view.onClick = onClick
    }

    final class SurfaceView: NSView {
        var pinID: UUID?
        var floatsWhenRefused = true
        var onClick: () -> Void = {}
        private var start: NSPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        /// Right clicks belong to the menu underneath.
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                return nil
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let pinID else { return }
            let now = event.locationInWindow
            guard hypot(now.x - start.x, now.y - start.y) > 5 else { return }
            self.start = nil
            PinDragOut.shared.begin(pinID, from: self, event: event, floatsWhenRefused: floatsWhenRefused)
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            onClick()
        }
    }
}
