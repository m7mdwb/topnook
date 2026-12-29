//
//  PinPanels.swift
//  Topnook
//
//  Pins that have been pulled out of the notch and float above other windows.
//

import AppKit
import SwiftUI

@MainActor
final class PinPanels {
    static let shared = PinPanels()

    private var panels: [UUID: PinPanel] = [:]

    // MARK: - Showing and hiding

    /// Puts pins back where they were floating when the app last quit.
    func restore() {
        for pin in PinStore.shared.pins {
            guard let frame = pin.floatingFrame else { continue }
            show(pin.id, frame: Self.onScreen(frame))
        }
    }

    /// Opens a pin where it was last time, or in the middle of the screen. Notes are ready to type in.
    func open(_ id: UUID) {
        if let panel = panels[id] {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        guard let pin = PinStore.shared.pin(id) else { return }
        let size = Self.startSize(for: pin)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let step = CGFloat(panels.count % 6) * 24
        let centred = CGRect(x: area.midX - size.width / 2 + step, y: area.midY - size.height / 2 - step,
                             width: size.width, height: size.height)
        show(id, frame: Self.onScreen(pin.lastFrame ?? centred), focus: pin.isNote)
        saveFrame(id)
    }

    private var isHidden = false

    /// While the screen is shared. Pins opened meanwhile do show, since that's on purpose.
    func setHidden(_ hidden: Bool) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        for panel in panels.values { if hidden { panel.orderOut(nil) } else { panel.orderFrontRegardless() } }
    }

    func applyLevel(_ id: UUID) {
        guard let pin = PinStore.shared.pin(id) else { return }
        panels[id]?.setStaysOnTop(pin.staysOnTop)
    }

    /// Back into the notch.
    func putAway(_ id: UUID, rememberPlace: Bool = true) {
        let frame = panels[id]?.frame
        close(id)
        PinStore.shared.update(id) {
            // Dropped on the notch: that spot at the top edge isn't worth coming back to.
            if let frame { $0.lastFrame = rememberPlace ? frame : nil }
            $0.floatingFrame = nil
        }
        PinStore.shared.save()
    }

    func close(_ id: UUID) {
        panels.removeValue(forKey: id)?.close()
    }

    func saveFrame(_ id: UUID) {
        guard let panel = panels[id] else { return }
        PinStore.shared.update(id) { $0.floatingFrame = panel.frame }
    }

    private func show(_ id: UUID, frame: CGRect, focus: Bool = false) {
        guard panels[id] == nil, let pin = PinStore.shared.pin(id) else { return }
        PinPreview.shared.hide()
        let panel = PinPanel(pin: pin, frame: frame, focus: focus)
        if let image = PinStore.shared.image(for: pin), image.size.width > 0, image.size.height > 0 {
            panel.contentAspectRatio = image.size
        }
        panels[id] = panel
        panel.orderFrontRegardless()
    }

    /// A pin was let go here and no app took it.
    func drop(_ id: UUID, at point: NSPoint) {
        guard !Self.isOverOpenNotch(point), let pin = PinStore.shared.pin(id) else { return }
        let size = panels[id]?.frame.size ?? Self.startSize(for: pin)
        let frame = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        if let panel = panels[id] {
            panel.setFrameOrigin(frame.origin)
        } else {
            show(id, frame: Self.onScreen(frame))
        }
        saveFrame(id)
    }

    // MARK: - Geometry

    static func startSize(for pin: Pin) -> CGSize {
        guard let image = PinStore.shared.image(for: pin), image.size.width > 0, image.size.height > 0 else {
            return pin.lastFrame?.size ?? CGSize(width: 360, height: 340)
        }
        let scale = min(1, 420 / image.size.width, 420 / image.size.height)
        return CGSize(width: max(80, image.size.width * scale), height: max(50, image.size.height * scale))
    }

    private static func isOverOpenNotch(_ point: NSPoint) -> Bool {
        isInTopCentre(point, height: openNotchSize.height)
    }

    /// Whether letting go now puts a floating pin back in the notch: the pointer is on the
    /// notch, or the pin itself has been pushed up against it. Once the notch has opened to
    /// receive the pin, all of the open notch counts.
    static func isOverDropZone(mouse: NSPoint, pin: CGRect, notchIsOpen: Bool, screen: CGRect) -> Bool {
        let half = notchIsOpen ? openNotchSize.width / 2 : 170
        let depth = notchIsOpen ? openNotchSize.height : 60
        if abs(mouse.x - screen.midX) <= half, mouse.y >= screen.maxY - depth, mouse.y <= screen.maxY + 1 { return true }
        return pin.maxY >= screen.maxY - 12 && pin.minX < screen.midX + 90 && pin.maxX > screen.midX - 90
    }

    private static func isInTopCentre(_ point: NSPoint, height: CGFloat, width: CGFloat = openNotchSize.width) -> Bool {
        // maxY counts as inside: the pointer sits exactly there when pushed against the top edge.
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }) else { return false }
        return abs(point.x - screen.frame.midX) <= width / 2 && point.y >= screen.frame.maxY - height
    }

    /// A display may have been unplugged since the frame was saved.
    private static func onScreen(_ frame: CGRect) -> CGRect {
        let visible = NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(frame)
            return overlap.width >= 40 && overlap.height >= 40
        }
        guard !visible, let area = NSScreen.main?.visibleFrame else { return frame }
        return CGRect(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2, width: frame.width, height: frame.height)
    }
}

final class PinPanel: NSPanel, NSWindowDelegate {
    let pinID: UUID

    init(pin: Pin, frame: CGRect, focus: Bool) {
        pinID = pin.id
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        minSize = pin.isNote ? NSSize(width: 230, height: 140) : NSSize(width: 80, height: 50)
        setStaysOnTop(pin.staysOnTop)
        animationBehavior = .none
        delegate = self
        let host = PinHostingView(rootView: FloatingPinView(pinID: pin.id, focus: focus))
        host.sizingOptions = []
        contentView = host
        setFrame(frame, display: true)
    }

    func setStaysOnTop(_ onTop: Bool) {
        isFloatingPanel = onTop
        level = onTop ? .floating : .normal
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func windowDidEndLiveResize(_ notification: Notification) {
        PinPanels.shared.saveFrame(pinID)
    }
}

/// Lets the first click on a floating pin count, even while another app is in front.
private final class PinHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Moves the floating pin, and puts it away when it is dropped on the notch.
struct PinDragHandle: NSViewRepresentable {
    let pinID: UUID

    func makeNSView(context: Context) -> HandleView { HandleView(pinID: pinID) }
    func updateNSView(_ view: HandleView, context: Context) {}

    final class HandleView: NSView {
        private let pinID: UUID
        private var grab: NSPoint?
        private var overNotch = false

        init(pinID: UUID) {
            self.pinID = pinID
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let mouse = NSEvent.mouseLocation
            grab = NSPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let grab else { return }
            let mouse = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
            guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) }) else { return }
            let isOver = PinPanels.isOverDropZone(mouse: mouse, pin: window.frame, notchIsOpen: overNotch || PinPresenter.notchIsOpen, screen: screen.frame)
            guard isOver != overNotch else { return }
            overNotch = isOver
            window.alphaValue = isOver ? 0.5 : 1
            // Opening the notch shows where the pin will land.
            if isOver { PinPresenter.openForDrop() } else { PinPresenter.closeAfterDrop() }
        }

        override func mouseUp(with event: NSEvent) {
            guard grab != nil else { return }
            grab = nil
            window?.alphaValue = 1
            if overNotch {
                overNotch = false
                PinPanels.shared.putAway(pinID, rememberPlace: false)
                PinPresenter.show()
            } else {
                PinPanels.shared.saveFrame(pinID)
            }
        }
    }
}
