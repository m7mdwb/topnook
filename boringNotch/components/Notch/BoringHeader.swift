//
//  BoringHeader.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Defaults
import SwiftUI

struct BoringHeader: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @StateObject var shelfState = ShelfStateViewModel.shared
    @ObservedObject private var privacy = NotchPrivacy.shared
    var body: some View {
        HStack(spacing: 0) {
            HStack {
                // Pins are always available, so the tabs are too (compact mode has no tabs).
                if !Defaults[.compactMode] {
                    TabSelectionView()
                } else if vm.notchState == .open {
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)

            if vm.notchState == .open {
                Rectangle()
                    .fill(NSScreen.screen(withUUID: coordinator.selectedScreenUUID)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear)
                    .frame(width: vm.closedNotchSize.width)
                    .mask {
                        NotchShape()
                    }
            }

            HStack(spacing: 1) {
                if vm.notchState == .open {
                    if isOSDType(coordinator.sneakPeekState(for: vm.screenUUID).type) && coordinator.shouldShowSneakPeek(on: vm.screenUUID) && Defaults[.showOpenNotchOSD] {
                        OpenNotchOSD(
                             type: coordinator.binding(for: vm.screenUUID).type,
                             value: coordinator.binding(for: vm.screenUUID).value,
                             icon: coordinator.binding(for: vm.screenUUID).icon,
                             accent: coordinator.binding(for: vm.screenUUID).accent
                        )
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        if Defaults[.showMirror] && coordinator.currentView == .home {
                            Button { vm.toggleCameraPreview() } label: { Image(systemName: "web.camera") }
                            .buttonStyle(NotchIconButton())
                            .help("Mirror")
                        }
                        if privacy.isHidden {
                            Button { privacy.toggle() } label: {
                                Image(systemName: "eye.slash.fill")
                            }
                            .buttonStyle(NotchIconButton())
                            .help("Private things are hidden. Click to show them.")
                        }
                        if let headphones = DevicesModel.shared.connectedAudio, let level = headphones.lowest {
                            Button { DevicesModel.shared.show(headphones, for: 5) } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: headphones.symbol)
                                    Text("\(level)%").font(.system(size: 11, weight: .semibold, design: .rounded))
                                }
                                .foregroundStyle(level <= 20 ? NotchTint.orange : .white)
                            }
                            .buttonStyle(NotchIconButton())
                            .help("\(headphones.name) battery")
                        }
                        if Defaults[.clipHistory] {
                            Button { ClipWindow.shared.toggle() } label: {
                                Image(systemName: "doc.on.clipboard")
                            }
                            .buttonStyle(NotchIconButton())
                            .help("Everything you copied lately (Control-Option-V)")
                            .accessibilityLabel("Clipboard history")
                        }
                        if Defaults[.settingsIconInNotch] {
                            Button { DispatchQueue.main.async { SettingsWindowController.shared.showWindow() } } label: { Image(systemName: "gearshape.fill") }
                            .buttonStyle(NotchIconButton())
                            .help("Settings")
                        }
                        if Defaults[.showBatteryIndicator] {
                            BoringBatteryView(
                                batteryWidth: 30,
                                isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                isPluggedIn: batteryModel.isPluggedIn,
                                levelBattery: batteryModel.levelBattery,
                                maxCapacity: batteryModel.maxCapacity,
                                timeToFullCharge: batteryModel.timeToFullCharge,
                                timeToDischarge: batteryModel.timeToDischarge,
                                maxAdapterWatts: batteryModel.maxAdapterWatts,
                                isForNotification: false
                            )
                        }
                    }
                }
            }
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
    }

    func isOSDType(_ type: SneakContentType) -> Bool {
        switch type {
        case .volume, .brightness, .backlight, .mic:
            return true
        default:
            return false
        }
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel(camera: CameraModel()))
}
