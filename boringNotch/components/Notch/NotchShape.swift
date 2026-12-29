//
//  NotchShape.swift
//  boringNotch
//
// Created by Kai Azim on 2023-08-24.
// Original source: https://github.com/MrKai77/DynamicNotchKit
// Modified by Alexander on 2025-05-18.

import SwiftUI

struct NotchShape: Shape {
    private var topCornerRadius: CGFloat
    private var bottomCornerRadius: CGFloat

    init(
        topCornerRadius: CGFloat? = nil,
        bottomCornerRadius: CGFloat? = nil
    ) {
        self.topCornerRadius = topCornerRadius ?? 6
        self.bottomCornerRadius = bottomCornerRadius ?? 14
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get {
            .init(
                topCornerRadius,
                bottomCornerRadius
            )
        }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        // The bottom corners are smooth "squircle" curves, from Veylit (MIT, see LICENSE-Veylit.txt).
        let top = topCornerRadius, bodyWidth = rect.width - top * 2
        let radius = max(0, min(bottomCornerRadius, bodyWidth / 2, rect.height - top))
        let reach = max(0, min(radius * 1.18, bodyWidth / 2, rect.height - top))
        let inset = radius * 0.34
        let left = rect.minX + top, right = rect.maxX - top

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + top), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - reach))
        path.addCurve(to: CGPoint(x: left + reach, y: rect.maxY),
                      control1: CGPoint(x: left, y: rect.maxY - inset), control2: CGPoint(x: left + inset, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - reach, y: rect.maxY))
        path.addCurve(to: CGPoint(x: right, y: rect.maxY - reach),
                      control1: CGPoint(x: right - inset, y: rect.maxY), control2: CGPoint(x: right, y: rect.maxY - inset))
        path.addLine(to: CGPoint(x: right, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()

        return path
    }
}

#Preview {
    NotchShape(topCornerRadius: 6, bottomCornerRadius: 14)
        .frame(width: 200, height: 32)
        .padding(10)
}
