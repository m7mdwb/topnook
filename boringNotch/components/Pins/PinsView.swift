//
//  PinsView.swift
//  Topnook
//
//  The Pins tab, and what a pin looks like once it floats on screen.
//

import AppKit
import SwiftUI

/// Notes always in the left third, screenshots in the rest, each two rows of small tiles.
struct PinsView: View {
    @ObservedObject private var store = PinStore.shared

    private var notes: [Pin] { store.pins.filter(\.isNote) }
    private var screenshots: [Pin] { store.pins.filter { !$0.isNote } }
    @ObservedObject private var privacy = NotchPrivacy.shared
    @State private var isSearching = false
    @State private var query = ""

    var body: some View {
        if privacy.isHidden { HiddenForPrivacy() } else { content }
    }

    private var content: some View {
        GeometryReader { space in
            HStack(spacing: 6) {
                Group {
                    if isSearching {
                        PinSearchPanel(query: $query, count: found.count, end: endSearch)
                    } else {
                        grid(notes) { NewNoteTile() }
                    }
                }
                .frame(width: max(0, (space.size.width - 38) / 3))

                Button { if isSearching { endSearch() } else { isSearching = true } } label: {
                    Image(systemName: isSearching ? "xmark" : "magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 26)
                        .frame(maxHeight: .infinity)
                }
                .buttonStyle(NotchTileStyle(radius: 8))
                .help(isSearching ? "Close search" : "Search notes and screenshots")
                .accessibilityLabel(isSearching ? "Close search" : "Search")

                if isSearching, !found.isEmpty {
                    grid(found) { EmptyView() }
                } else if isSearching || screenshots.isEmpty {
                    Text(isSearching ? "No pins with that text." : "Press Command-Shift-4 and the screenshot lands here.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.gray)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 190, alignment: .leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, 6)
                } else {
                    grid(screenshots) { EmptyView() }
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var found: [Pin] { store.pins.filter { PinSearch.matches($0, query) } }

    private func endSearch() {
        isSearching = false
        query = ""
    }

    private func grid(_ pins: [Pin], @ViewBuilder first: () -> some View) -> some View {
        ScrollView(.horizontal) {
            LazyHGrid(rows: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                first()
                ForEach(pins) { pin in
                    NotchPinCard(pin: pin)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.25), value: pins.map(\.id))
        }
        .scrollIndicators(.never)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .frame(maxWidth: .infinity)
    }
}

struct PinSearchPanel: View {
    @Binding var query: String
    let count: Int
    let end: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PinSearchField(text: $query, onEnd: end)
                .frame(height: 18)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.14)))
            Text(query.isEmpty ? "Finds words in notes and inside screenshots." : count == 1 ? "1 pin" : "\(count) pins")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.gray)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// An empty note waiting to be written on. It takes the colour the next note will have.
private struct NewNoteTile: View {
    @ObservedObject private var store = PinStore.shared
    @State private var hovering = false

    var body: some View {
        Button {
            PinPanels.shared.open(store.addNote().id)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(nsColor: PinPaper.ink).opacity(hovering ? 0.85 : 0.5))
                .frame(width: NotchPinCard.width)
                .frame(maxHeight: .infinity)
                .background(store.nextPaper.color)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchPress())
        .onHover { hovering = $0 }
        .help("New note")
        .accessibilityLabel("New note")
    }
}

// MARK: - A pin in the notch

private struct NotchPinCard: View {
    let pin: Pin
    @ObservedObject private var store = PinStore.shared
    @State private var hovering = false

    static let width: CGFloat = 82

    var body: some View {
        content
            .frame(width: Self.width)
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .opacity(pin.isFloating ? 0.55 : 1)
            .overlay(alignment: .bottomLeading) {
                if pin.isKept {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(4)
                        .accessibilityLabel("Kept")
                }
            }
            // Under the buttons, so those still take their own clicks.
            .overlay { PinDragSurface(pinID: pin.id) { PinPanels.shared.open(pin.id) } }
            .overlay(alignment: .topTrailing) {
                if hovering { controls.padding(3) }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { PinPreview.shared.pointerEntered(pin.id) } else { PinPreview.shared.pointerLeft() }
            }
            .onDisappear { if PinPreview.shared.shownID == pin.id { PinPreview.shared.hide() } }
            .contextMenu { PinMenu(pin: pin) }
            .help(pin.isFloating ? "Open on your screen now" : "Click to open, or drag it into another app")
    }

    @ViewBuilder private var content: some View {
        if let image = store.image(for: pin) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        } else if pin.isNote {
            Text(pin.text.isEmpty ? AttributedString("Empty note") : PinTextEditor.preview(pin.text, size: 10))
                .font(Font(PinTextEditor.font(10)))
                .foregroundStyle(Color(nsColor: PinPaper.ink).opacity(pin.text.isEmpty ? 0.5 : 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(6)
            .background(pin.paper.color)
        } else {
            Text("Screenshot file is missing")
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(.gray)
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.08))
        }
    }

    private var controls: some View {
        HStack(spacing: 3) {
            if pin.isFloating {
                PinIconButton(icon: "arrow.up.to.line", label: "Put back in the notch") { PinPanels.shared.putAway(pin.id) }
            }
            PinCopyTextButton(pin: pin)
            PinDeleteButton(pin: pin)
        }
    }
}

// MARK: - A pin floating on screen

struct FloatingPinView: View {
    let pinID: UUID
    let focus: Bool
    @ObservedObject private var store = PinStore.shared

    var body: some View {
        if let pin = store.pin(pinID) {
            if let image = store.image(for: pin) {
                FloatingScreenshot(pin: pin, image: image)
            } else {
                OpenNote(pin: pin, focus: focus)
            }
        }
    }
}

private struct FloatingScreenshot: View {
    let pin: Pin
    let image: NSImage
    @State private var hovering = false

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { PinDragHandle(pinID: pin.id) }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                if hovering {
                    HStack(spacing: 3) {
                        PinCopyTextButton(pin: pin)
                        PinIconButton(icon: "arrow.up.forward.app", label: "Drag this into another app") {}
                            .overlay { PinDragSurface(pinID: pin.id, floatsWhenRefused: false) }
                        PinIconButton(icon: "arrow.up.to.line", label: "Put back in the notch") { PinPanels.shared.putAway(pin.id) }
                        PinDeleteButton(pin: pin)
                    }
                    .padding(4)
                }
            }
            .onHover { hovering = $0 }
            .contextMenu { PinMenu(pin: pin) }
    }
}

private struct OpenNote: View {
    let pin: Pin
    let focus: Bool
    @StateObject private var editor = PinEditorProxy()
    @State private var choosingColour = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            PinTextEditor(text: PinMenu.textBinding(pin.id), fontSize: 15, isLocked: pin.isLocked,
                          focusOnAppear: focus, proxy: editor)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
        .background(pin.paper.color)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .environment(\.colorScheme, .light)
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            tool("xmark", "Put back in the notch") { PinPanels.shared.putAway(pin.id) }
            PinDragHandle(pinID: pin.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .help("Drag to move. Drop it on the notch to put it away.")
            tool("paintpalette", "Colour") { choosingColour.toggle() }
                .popover(isPresented: $choosingColour, arrowEdge: .bottom) { colours }
            tool("checklist", "Tick boxes (Command-Shift-L)") { editor.toggleChecklist() }
                .disabled(pin.isLocked)
            tool(pin.staysOnTop ? "pin.fill" : "pin", pin.staysOnTop ? "Stop keeping on top" : "Keep on top") {
                PinStore.shared.update(pin.id) { $0.staysOnTop.toggle() }
                PinPanels.shared.applyLevel(pin.id)
            }
            tool(pin.isLocked ? "lock.fill" : "lock.open", pin.isLocked ? "Unlock to edit" : "Lock against edits") {
                PinStore.shared.update(pin.id) { $0.isLocked.toggle() }
            }
            Menu { PinMenu(pin: pin) } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.button)
            .buttonStyle(NotchPress())
            .menuIndicator(.hidden)
            .frame(width: 26, height: 26)
            .help("More")
        }
        .foregroundStyle(Color(nsColor: PinPaper.ink).opacity(0.62))
        .padding(.horizontal, 5)
        .frame(height: 30)
        .background(.black.opacity(0.07))
    }

    private var colours: some View {
        HStack(spacing: 8) {
            ForEach(PinPaper.allCases) { paper in
                Button {
                    PinStore.shared.update(pin.id) { $0.paper = paper }
                    choosingColour = false
                } label: {
                    Circle()
                        .fill(paper.color)
                        .frame(width: 24, height: 24)
                        .overlay { Circle().strokeBorder(.black.opacity(pin.paper == paper ? 0.7 : 0.2), lineWidth: pin.paper == paper ? 2 : 1) }
                }
                .buttonStyle(NotchPress())
                .help(paper.name)
                .accessibilityLabel(paper.name)
            }
        }
        .padding(12)
    }

    private func tool(_ icon: String, _ label: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchPress())
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Shared controls

private struct PinIconButton: View {
    let icon: String
    let label: String
    var tint: Color = .black.opacity(0.65)
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(tint))
                .contentShape(Circle())
        }
        .buttonStyle(NotchPress())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Only there when the screenshot has text in it.
private struct PinCopyTextButton: View {
    let pin: Pin
    @State private var copied = false

    var body: some View {
        if pin.ocr?.isEmpty == false {
            PinIconButton(icon: copied ? "checkmark" : "text.viewfinder", label: copied ? "Copied" : "Copy the text") {
                PinStore.shared.copyText(pin)
                copied = true
            }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { copied = false }
            }
        }
    }
}

/// Asks for a second click, unless the note is empty.
private struct PinDeleteButton: View {
    let pin: Pin
    @State private var armed = false

    var body: some View {
        PinIconButton(icon: armed ? "trash.fill" : "trash",
                      label: armed ? "Click again to delete" : "Delete",
                      tint: armed ? .red : .black.opacity(0.65)) {
            if armed || (pin.isNote && pin.text.isEmpty) {
                PinStore.shared.delete(pin.id)
            } else {
                armed = true
            }
        }
        .task(id: armed) {
            guard armed else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { armed = false }
        }
    }
}

struct PinMenu: View {
    let pin: Pin

    @MainActor
    static func textBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { PinStore.shared.pin(id)?.text ?? "" },
            set: { text in PinStore.shared.update(id) { $0.text = text } }
        )
    }

    var body: some View {
        if pin.isFloating {
            Button("Put back in the notch") { PinPanels.shared.putAway(pin.id) }
        } else {
            Button("Open on screen") { PinPanels.shared.open(pin.id) }
        }
        Button("Copy") { PinStore.shared.copy(pin) }
        if pin.ocr?.isEmpty == false {
            Button("Copy the text") { PinStore.shared.copyText(pin) }
        }
        if !pin.isNote {
            Button(pin.isKept ? "Stop keeping" : "Keep") { PinStore.shared.update(pin.id) { $0.keep = !pin.isKept } }
        }
        if let url = PinStore.shared.imageURL(for: pin) {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } else {
            Picker("Colour", selection: Binding(
                get: { pin.paper },
                set: { paper in PinStore.shared.update(pin.id) { $0.paper = paper } }
            )) {
                ForEach(PinPaper.allCases) { Text($0.name).tag($0) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { PinStore.shared.delete(pin.id) }
    }
}

// MARK: - Opening the notch on the Pins tab

@MainActor
enum PinPresenter {
    /// Set by the app delegate, which knows which notch belongs to which screen.
    static var viewModel: () -> BoringViewModel? = { nil }
    private static var closeTask: Task<Void, Never>?

    static func newNote() {
        PinPanels.shared.open(PinStore.shared.addNote().id)
    }

    static var notchIsOpen: Bool { viewModel()?.notchState == .open }

    static func openForDrop() {
        guard let vm = viewModel() else { return }
        closeTask?.cancel()
        BoringViewCoordinator.shared.currentView = .pins
        withAnimation(.smooth) { _ = vm.open() }
    }

    static func closeAfterDrop() {
        guard let vm = viewModel() else { return }
        withAnimation(.smooth) { vm.close() }
    }

    /// Opens the notch on a tab, for the pills under it.
    static func open(_ tab: NotchViews) {
        guard let vm = viewModel() else { return }
        closeTask?.cancel()
        BoringViewCoordinator.shared.currentView = tab
        withAnimation(.smooth) { _ = vm.open() }
    }

    static func show() {
        guard !NotchPrivacy.shared.isHidden, let vm = viewModel() else { return }
        closeTask?.cancel()
        BoringViewCoordinator.shared.currentView = .pins
        withAnimation(.smooth) { _ = vm.open() }
        closeTask = Task { [weak vm] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let vm, !vm.isMouseHovering() else { return }
            withAnimation(.smooth) { vm.close() }
        }
    }
}
