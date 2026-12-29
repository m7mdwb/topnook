//
//  ClipWindow.swift
//  Topnook
//
//  Adapted from Veylit (github.com/code-savan/veylit), MIT, Copyright (c) 2026
//  Veylit contributors. See LICENSE-Veylit.txt.
//
//  Everything copied lately: the list on the left, the chosen one in full on the
//  right. Rest the pointer to look, click to copy. Or type, use the arrows, Return.
//

import AppKit
import SwiftUI

private final class ClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { ClipWindow.shared.hide() }
}

@MainActor
final class ClipWindow {
    static let shared = ClipWindow()
    static let size = CGSize(width: 740, height: 460)

    private var panel: ClipPanel?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var shownAt = Date.distantPast
    /// Where it was put, and where it was dragged to since the app started.
    private var placed = CGPoint.zero
    private var dropped: CGPoint?

    func toggle() { ClipboardModel.shared.visible ? hide() : show() }

    func show() {
        let model = ClipboardModel.shared
        guard !model.visible else { return }
        shownAt = Date()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame, size = Self.size
        var origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2 + area.height * 0.06).rounded())
        if let dropped, screen.frame.contains(CGPoint(x: dropped.x + size.width / 2, y: dropped.y + size.height / 2)) { origin = dropped }
        placed = origin
        panel.setFrame(CGRect(origin: origin, size: size), display: false)
        model.query = ""
        model.filter = .all
        model.selection = 0
        model.toast = nil
        model.copied = nil
        model.keysTookOver()
        model.visible = true
        panel.orderFrontRegardless()
        panel.makeKey()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { ClipWindow.shared.handle(event) } ? nil : event
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { ClipWindow.shared.hide() }
        }
    }

    func hide() {
        let model = ClipboardModel.shared
        guard model.visible else { return }
        model.visible = false
        if let origin = panel?.frame.origin, origin != placed { dropped = origin }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        keyMonitor = nil
        clickMonitor = nil
        panel?.orderOut(nil)
        model.forgetDeleted()
    }

    func choose(_ item: ClipItem) {
        let model = ClipboardModel.shared
        guard model.copied == nil else { return }
        if model.copy(item) {
            model.copied = item.id
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ClipWindow.shared.hide() }
        } else {
            model.toast = "This one can't be copied any more"
        }
    }

    private func makePanel() -> ClipPanel {
        let made = ClipPanel(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.level = .modalPanel
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = true
        made.appearance = NSAppearance(named: .darkAqua)
        made.isMovableByWindowBackground = true
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        made.hidesOnDeactivate = false
        made.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ClipBoardView())
        host.sizingOptions = []
        made.contentView = host
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: made, queue: .main) { _ in
            MainActor.assumeIsolated {
                // Focus can flicker while the window appears. Only a real switch away counts.
                let window = ClipWindow.shared
                if Date().timeIntervalSince(window.shownAt) < 0.6 { window.panel?.makeKey() } else { window.hide() }
            }
        }
        return made
    }

    /// Returns true when the key was used up here, so it doesn't also land in the search box.
    private func handle(_ event: NSEvent) -> Bool {
        let model = ClipboardModel.shared
        guard model.visible, event.window === panel else { return false }
        let list = model.filtered
        let chosen = list.indices.contains(model.selection) ? list[model.selection] : nil
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: // Esc
            if model.query.isEmpty { hide() } else { model.query = "" }
            return true
        case 126: // Up
            model.keysTookOver()
            model.selection = max(0, model.selection - 1)
            return true
        case 125: // Down
            model.keysTookOver()
            model.selection = min(max(0, list.count - 1), model.selection + 1)
            return true
        case 36, 76: // Return
            if let chosen { choose(chosen) }
            return true
        case 48: // Tab goes through the kinds
            let all = ClipFilter.allCases, step = event.modifierFlags.contains(.shift) ? all.count - 1 : 1
            model.filter = all[((all.firstIndex(of: model.filter) ?? 0) + step) % all.count]
            model.selection = 0
            return true
        case 51: // Delete needs Command, so a stray one while searching never loses a copy.
            guard command, let chosen else { return false }
            model.delete(chosen)
            return true
        default:
            guard command, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
            if key == "z", model.deleted != nil {
                model.undoDelete()
                return true
            }
            if key == "p", let chosen {
                model.togglePin(chosen)
                return true
            }
            switch key {
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            default: return false
            }
        }
    }
}

// MARK: - Views

struct ClipBoardView: View {
    @FocusState private var searching: Bool

    var body: some View {
        @Bindable var model = ClipboardModel.shared
        let items = model.filtered
        let chosen = items.indices.contains(model.selection) ? items[model.selection] : nil
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField("", text: $model.query, prompt: Text("Search what you copied").foregroundStyle(.white.opacity(0.5)))
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onChange(of: model.query) { model.selection = 0 }
                Text(model.toast ?? "\(items.count)")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .font(.system(size: 16, weight: .medium, design: .rounded))
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 10)

            HStack(spacing: 6) {
                ForEach(ClipFilter.allCases) { kind in
                    Button { model.filter = kind; model.selection = 0 } label: {
                        Text(kind.title)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(model.filter == kind ? .black : .white.opacity(0.85))
                            .padding(.horizontal, 11)
                            .frame(height: 24)
                            .background(Capsule().fill(.white.opacity(model.filter == kind ? 0.95 : 0.12)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(NotchPress())
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)

            line
            if items.isEmpty { empty(model.query.isEmpty) } else {
                HStack(spacing: 0) {
                    list(items, model)
                    Rectangle().fill(.white.opacity(0.12)).frame(width: 1)
                    if let chosen { ClipDetail(item: chosen).id(chosen.id) } else { Spacer() }
                }
                .frame(maxHeight: .infinity)
            }
            line
            HStack(spacing: 18) {
                Text("Return to copy")
                Text(chosen?.pinned == true ? "Command-P to unpin" : "Command-P to pin")
                Text(model.deleted == nil ? "Command-Delete to delete" : "Command-Z to bring it back")
                Spacer()
                Text("Esc to close")
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 18)
            .frame(height: 34)
        }
        .foregroundStyle(.white)
        .frame(width: ClipWindow.size.width, height: ClipWindow.size.height)
        // Text has to stay readable whatever is behind the glass.
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.black.opacity(0.64)))
        .pinGlass(cornerRadius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onChange(of: model.visible) { _, visible in if visible { searching = true } }
        .onAppear { searching = true }
    }

    private var line: some View { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }

    private func empty(_ nothingTyped: Bool) -> some View {
        Text(!nothingTyped ? "Nothing copied with that text."
            : ClipboardModel.isBlocked ? "macOS isn't letting the notch see what you copy. In System Settings, under Privacy & Security, find pasting from other apps and set Topnook to Allow."
            : "What you copy shows up here.")
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ items: [ClipItem], _ model: ClipboardModel) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ClipRow(item: item, isChosen: index == model.selection, isCopied: model.copied == item.id)
                            .onContinuousHover { phase in if case .active = phase { model.hover(index) } }
                            .onTapGesture { ClipWindow.shared.choose(item) }
                            .contextMenu {
                                Button("Copy") { ClipWindow.shared.choose(item) }
                                if item.words != nil { Button("Copy the text in it") { model.copyWords(item) } }
                                Button(item.pinned ? "Unpin" : "Pin") { model.togglePin(item) }
                                Divider()
                                Button("Delete", role: .destructive) { model.delete(item) }
                            }
                    }
                }
                .padding(8)
            }
            .frame(width: 300)
            .onChange(of: model.selection) { _, now in
                if model.pointed != now, items.indices.contains(now) { scroller.scrollTo(items[now].id) }
            }
        }
    }
}

private struct ClipRow: View {
    let item: ClipItem
    let isChosen: Bool
    let isCopied: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if item.kind == .image, let thumb = ClipboardModel.shared.thumb(for: item) {
                    Image(nsImage: thumb).resizable().scaledToFill()
                } else if item.kind == .color {
                    item.tint
                } else {
                    Image(systemName: item.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(item.tint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(item.tint.opacity(0.18))
                }
            }
            .frame(width: 30, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? item.title)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .lineLimit(1)
                Text(ClipSource.name(item.appBundleID) + item.date.formatted(.relative(presentation: .named)))
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isCopied {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(NotchTint.green)
            } else if item.pinned {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(isChosen ? 0.17 : 0)))
        .contentShape(Rectangle())
    }
}

@MainActor
enum ClipSource {
    private static var names: [String: String] = [:]

    /// "Safari, " or nothing when the app isn't known.
    static func name(_ bundleID: String?) -> String {
        guard let bundleID else { return "" }
        if let known = names[bundleID] { return known }
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let name = app.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") + ", " } ?? ""
        names[bundleID] = name
        return name
    }
}

private struct ClipDetail: View {
    let item: ClipItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch item.kind {
            case .text, .link:
                ScrollView {
                    Text(item.text)
                        .font(.system(size: 13, design: .rounded))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if item.kind == .link, let url = URL(string: item.text) {
                    button("Open link") {
                        ClipWindow.shared.hide()
                        NSWorkspace.shared.open(url)
                    }
                }
            case .color:
                RoundedRectangle(cornerRadius: 14).fill(item.tint)
                Text(item.text).font(.system(size: 15, weight: .semibold, design: .rounded))
            case .image:
                if let image = ClipboardModel.shared.image(for: item) {
                    Image(nsImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if item.words != nil { button("Copy the text in it") { ClipboardModel.shared.copyWords(item) } }
            case .file:
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(item.filePaths, id: \.self) { path in
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 32, height: 32)
                                Text((path as NSString).lastPathComponent).font(.system(size: 13, weight: .medium, design: .rounded))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func button(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28)
        }
        .buttonStyle(NotchTileStyle(radius: 9))
    }
}
