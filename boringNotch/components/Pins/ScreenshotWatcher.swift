//
//  ScreenshotWatcher.swift
//  Topnook
//
//  macOS can send screenshots to the clipboard. This notices a new
//  one there and pins it. It looks only at what kind of thing was copied, and
//  reads the contents only when that looks like a screenshot.
//

import AppKit
import Defaults

extension Defaults.Keys {
    static let autoPinScreenshots = Key<Bool>("autoPinScreenshots", default: true)
}

@MainActor
final class ScreenshotWatcher {
    static let shared = ScreenshotWatcher()

    private var lastChange = NSPasteboard.general.changeCount
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        lastChange = NSPasteboard.general.changeCount
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(600))
                self?.check()
            }
        }
    }

    /// Call after the app itself copies something, so a copied pin isn't pinned again.
    func ignoreCurrentClipboard() {
        lastChange = NSPasteboard.general.changeCount
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        guard Defaults[.autoPinScreenshots],
              Self.looksLikeScreenshot(board.types ?? []),
              let png = board.data(forType: .png)
        else { return }
        do {
            try PinStore.shared.addScreenshot(png: png)
            PinPresenter.show()
        } catch {
            NSLog("Pins: could not save the screenshot: %@", error.localizedDescription)
        }
    }

    /// macOS puts a screenshot on the clipboard as a bare picture. Pictures copied from
    /// browsers, documents or Finder also carry a link, text, HTML or a file name.
    static func looksLikeScreenshot(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        let picture: Set<String> = [
            "public.png", "public.tiff", "Apple PNG pasteboard type", "NeXT TIFF v4.0 pasteboard type",
        ]
        return types.contains(.png) && types.allSatisfy { picture.contains($0.rawValue) }
    }
}
