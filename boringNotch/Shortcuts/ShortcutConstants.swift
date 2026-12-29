//
//  ShortcutConstants.swift
//  boringNotch
//
//  Created by Richard Kunkli on 16/08/2024.
//

import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let toggleSneakPeek = Self("toggleSneakPeek", initial: .init(.h, modifiers: [.command, .shift]))
    static let toggleNotchOpen = Self("toggleNotchOpen", initial: .init(.i, modifiers: [.command, .shift]))
    static let clipboardHistory = Self("clipboardHistory", initial: .init(.v, modifiers: [.control, .option]))
    static let hidePrivate = Self("hidePrivate", initial: .init(.h, modifiers: [.control, .option]))
    static let newPinnedNote = Self("newPinnedNote", initial: .init(.n, modifiers: [.control, .option]))
}
