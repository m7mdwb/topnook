//
//  NotchLook.swift
//  Topnook
//
//  Adapted from Veylit (github.com/code-savan/veylit), MIT, Copyright (c) 2026
//  Veylit contributors. See LICENSE-Veylit.txt.
//
//  The look of the open notch: smoky glass, named tabs, and buttons that all
//  answer the pointer the same way.
//

import Defaults
import SwiftUI

extension Defaults.Keys {
    static let notchGlass = Key<Bool>("notchGlass", default: true)
}

/// Black while closed, like the camera housing. Open, it turns to dark glass, except along the
/// top, where it stays black to blend into the camera area.
struct NotchSurface: View {
    let shape: NotchShape
    let isOpen: Bool
    @Default(.notchGlass) private var glass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Solid beside the camera, then easing out so gently that no edge shows.
    private static let fade: [Gradient.Stop] = {
        let solid = 0.16, end = 0.2
        return [.init(color: .black, location: 0)] + (0...16).map { step in
            let t = Double(step) / 16, eased = t * t * t * (t * (t * 6 - 15) + 10)
            return .init(color: .black.opacity(1 - (1 - end) * eased), location: solid + (1 - solid) * t)
        }
    }()

    private var showsGlass: Bool { glass && isOpen && !reduceTransparency }

    var body: some View {
        ZStack(alignment: .top) {
            if showsGlass {
                SmokyGlass(shape: shape).transition(.opacity)
                // One long fade over the whole height. A short one reads as a band of black, then grey.
                LinearGradient(stops: Self.fade, startPoint: .top, endPoint: .bottom)
                shape.stroke(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.10), .white.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            Color.black.opacity(showsGlass ? 0 : 1)
        }
    }
}

/// You can sense what's behind it, but it reads as black and never takes the wallpaper's colour.
private struct SmokyGlass: View {
    let shape: NotchShape

    var body: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.66)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
            }
            // Keeps text readable over a white window.
            shape.fill(Color.black.opacity(0.6))
        }
    }
}

// MARK: - Buttons

/// For anything that already has its own shape: shrinks a little on press, lights up under the pointer.
struct NotchPress: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(hovering ? 0.07 : 0)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.86), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// For the small icons along the top.
struct NotchIconButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(hovering ? 1 : 0.78))
            .padding(.horizontal, 6)
            .frame(minWidth: 25)
            .frame(height: 24)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.22 : hovering ? 0.14 : 0)))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.86), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
            .onHover { hovering = $0 }
    }
}

// MARK: - Tabs

/// One bar. The open tab grows to show its name.
struct NotchTabBar: View {
    let tabs: [TabModel]
    let selected: NotchViews
    let choose: (NotchViews) -> Void
    @Namespace private var space

    var body: some View {
        HStack(spacing: 1) {
            ForEach(tabs) { tab in
                Tab(tab: tab, isSelected: tab.view == selected, space: space) { choose(tab.view) }
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(0.08)))
        .fixedSize()
    }

    private struct Tab: View {
        let tab: TabModel
        let isSelected: Bool
        let space: Namespace.ID
        let run: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: run) {
                HStack(spacing: 5) {
                    Image(systemName: tab.icon).font(.system(size: 11, weight: .semibold))
                    if isSelected {
                        Text(tab.label).font(.system(size: 11.5, weight: .semibold, design: .rounded)).fixedSize()
                    }
                }
                .foregroundStyle(.white.opacity(isSelected ? 1 : hovering ? 0.9 : 0.6))
                .padding(.horizontal, isSelected ? 9 : 5)
                .frame(minWidth: 25)
                .frame(height: 23)
                .background {
                    if isSelected {
                        Capsule().fill(.white.opacity(0.18)).matchedGeometryEffect(id: "selected", in: space)
                    } else if hovering {
                        Capsule().fill(.white.opacity(0.08))
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(NotchPress())
            .onHover { hovering = $0 }
            .help(tab.label)
            .accessibilityLabel(tab.label)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
}
