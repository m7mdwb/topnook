//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    let id = UUID()
    let label: String
    let icon: String
    let view: NotchViews
}

let tabs = [
    TabModel(label: "Home", icon: "house.fill", view: .home),
    TabModel(label: "Shelf", icon: "tray.fill", view: .shelf),
    TabModel(label: "Pins", icon: "pin.fill", view: .pins),
    TabModel(label: "Prayer", icon: "moon.stars.fill", view: .prayer),
    TabModel(label: "Focus", icon: "timer", view: .focus)
]

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.prayerTimes) private var prayerTimes

    var body: some View {
        NotchTabBar(tabs: tabs.filter { ($0.view != .shelf || Defaults[.boringShelf]) && ($0.view != .prayer || prayerTimes) }, selected: coordinator.currentView) { view in
            coordinator.slide(to: view)
        }
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel(camera: CameraModel()))
}
