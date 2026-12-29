//
//  PinPreview.swift
//  Topnook
//
//  Rest the pointer on a pin in the notch and it shows large on screen, set in
//  a pane of glass with its details. Clicks pass straight through it.
//

import AppKit
import SwiftUI

@MainActor
final class PinPreview: ObservableObject {
    static let shared = PinPreview()

    @Published private(set) var shownID: UUID?

    private var panel: NSPanel?
    private var task: Task<Void, Never>?

    /// The first preview waits a moment so passing over pins doesn't flash them up.
    /// Once one is showing, the next pin takes its place at once.
    func pointerEntered(_ id: UUID) {
        task?.cancel()
        let wait = shownID == nil ? 280 : 60
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled else { return }
            self?.show(id)
        }
    }

    func pointerLeft() {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        task?.cancel()
        guard shownID != nil else { return }
        shownID = nil
        // Leave the window up until the glass has faded.
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    private func show(_ id: UUID) {
        guard let pin = PinStore.shared.pin(id), !pin.isFloating,
              let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) })
        else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Everything between the open notch and the Dock.
        let area = screen.visibleFrame
        let top = screen.frame.maxY - openNotchSize.height - 12
        panel.setFrame(CGRect(x: area.minX, y: area.minY, width: area.width, height: max(200, top - area.minY)), display: true)
        panel.orderFrontRegardless()
        shownID = id
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .mainMenu + 2
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: PinPreviewStage())
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }
}

private struct PinPreviewStage: View {
    @ObservedObject private var preview = PinPreview.shared
    @ObservedObject private var store = PinStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            ZStack {
                if let id = preview.shownID, let pin = store.pin(id) {
                    PinPreviewCard(pin: pin, limit: CGSize(width: space.size.width * 0.72, height: space.size.height * 0.8))
                        .id(id)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .top).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 14)
        }
        .animation(.smooth(duration: 0.22), value: preview.shownID)
    }
}

struct PinPreviewCard: View {
    let pin: Pin
    let limit: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
            HStack(spacing: 16) {
                ForEach(details, id: \.self) { Text($0) }
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
        }
        .padding(10)
        .padding(.bottom, 2)
        .pinGlass(cornerRadius: 22)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        if let image = PinStore.shared.image(for: pin) {
            let size = Self.fit(image.size, in: limit)
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Text(pin.text.isEmpty ? AttributedString("Empty note") : PinTextEditor.preview(pin.text, size: 16))
                .font(Font(PinTextEditor.font(16)))
                .lineSpacing(4)
                .foregroundStyle(Color(nsColor: PinPaper.ink))
                .padding(18)
                .frame(minWidth: 320, maxWidth: 440, minHeight: 180, maxHeight: min(420, limit.height), alignment: .topLeading)
                .fixedSize(horizontal: true, vertical: true)
                .background(pin.paper.color)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private var details: [String] {
        let date = pin.createdAt.formatted(date: .abbreviated, time: .shortened)
        guard let url = PinStore.shared.imageURL(for: pin), let image = PinStore.shared.image(for: pin) else { return [date] }
        var parts = [date]
        if let pixels = image.representations.first, pixels.pixelsWide > 0 {
            parts.append("\(pixels.pixelsWide) × \(pixels.pixelsHigh)")
        }
        if let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            parts.append(Int64(bytes).formatted(.byteCount(style: .file)))
        }
        return parts
    }

    /// Real size when it fits, smaller when it doesn't. Small captures are enlarged a little.
    static func fit(_ size: CGSize, in limit: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 200, height: 120) }
        let largest = min(limit.width / size.width, limit.height / size.height)
        let wanted = max(1, min(1.6, 420 / size.width))
        let scale = min(largest, wanted)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

extension View {
    @ViewBuilder func pinGlass(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.25), lineWidth: 1) }
        }
    }
}
