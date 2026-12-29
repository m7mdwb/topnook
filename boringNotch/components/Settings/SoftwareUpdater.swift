//
//  SoftwareUpdater.swift
//  Topnook
//

import AppKit
import SwiftUI

enum TopnookLinks {
    static let repository = URL(string: "https://github.com/m7mdwb/topnook")!
    static let releases = URL(string: "https://github.com/m7mdwb/topnook/releases/latest")!
    static let newIssue = URL(string: "https://github.com/m7mdwb/topnook/issues/new")!
    static let original = URL(string: "https://github.com/TheBoredTeam/boring.notch")!
}

/// Topnook doesn't update by itself. This opens the page with the newest version.
struct CheckForUpdatesView: View {
    var body: some View {
        Button("See the latest version") { NSWorkspace.shared.open(TopnookLinks.releases) }
    }
}
