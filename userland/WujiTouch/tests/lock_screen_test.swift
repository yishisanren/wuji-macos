// SPDX-License-Identifier: BSD-2-Clause-Patent
// The lock screen keyboard's place, its input source, and what its keys may not do. Opens no window.

import AppKit

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func source(_ id: String, chinese: Bool) -> OPDInputSourceItem {
    OPDInputSourceItem(id: id, localizedName: id, shortName: id, isChinese: chinese, isSelected: false)
}

final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [[UInt8]] = []
    func add(_ bytes: [UInt8]) { lock.withLock { reports.append(bytes) } }
    var all: [[UInt8]] { lock.withLock { reports } }
}

@MainActor
func runAll() {
    check(OPDLockScreen.isLocked(["CGSSessionScreenIsLocked": NSNumber(value: 1)]), "a locked session reads as unlocked")
    check(!OPDLockScreen.isLocked(["kCGSSessionOnConsoleKey": NSNumber(value: 1)]) && !OPDLockScreen.isLocked(nil), "an unlocked session reads as locked")

    check(OPDLockScreen.isOnConsole(nil) && !OPDLockScreen.isOnConsole(["kCGSSessionOnConsoleKey": NSNumber(value: 0)]), "a session in the background counts as on the console")

    let onConsole = "kCGSSessionOnConsoleKey", isLocked = "CGSSessionScreenIsLocked"
    check(OPDLockScreen.sight(nil) == .unknown, "a session that says nothing reads as unlocked, or as locked")
    check(OPDLockScreen.sight([onConsole: NSNumber(value: 1)]) == .unlocked && OPDLockScreen.sight([onConsole: NSNumber(value: 1), isLocked: NSNumber(value: 1)]) == .locked, "the session on the console is misread")
    for lock in [0, 1] { check(OPDLockScreen.sight([onConsole: NSNumber(value: 0), isLocked: NSNumber(value: lock)]) == .away, "a session in the background would show its keyboard") }

    // One lock, one switch, and only from a locked session that has the display.
    var handover = OPDLockScreen.Handover()
    check(!handover.begin(pinScreenOn: false, locked: true, onConsole: true) && !handover.begin(pinScreenOn: true, locked: false, onConsole: true)
          && !handover.begin(pinScreenOn: true, locked: true, onConsole: false) && !handover.done, "left the lock screen without cause")
    check(handover.begin(pinScreenOn: true, locked: true, onConsole: true) && !handover.begin(pinScreenOn: true, locked: true, onConsole: true), "one lock switched twice, or not at all")
    handover.unlocked()
    check(handover.begin(pinScreenOn: true, locked: true, onConsole: true), "the next lock does not switch")

    for size in [NSSize(width: 1280, height: 800), NSSize(width: 800, height: 1280)] {
        let screen = NSRect(origin: .zero, size: size)
        let visible = NSRect(x: 0, y: 80, width: size.width, height: size.height - 110)   // Dock and menu bar
        let docked = OPDKeyboardController.panelFrame(mode: .docked, screen: screen, visible: visible)
        let frame = OPDLockScreen.keyboardFrame(docked: docked, visible: visible)
        check(visible.contains(frame) && frame.minY == 200 && frame.size == docked.size, "\(frame) leaves the screen \(size)")
        check(frame.minY >= 82 + 60, "\(frame) covers the password field, 82 pt above the bottom edge")
    }

    let pinyin = source("com.apple.inputmethod.SCIM.ITABC", chinese: true)
    let us = source("com.apple.keylayout.US", chinese: false)
    let abc = source("com.apple.keylayout.ABC", chinese: false)
    check(OPDInputSourceManager.englishSource(in: [pinyin, us, abc]) == abc, "ABC is not preferred")
    check(OPDInputSourceManager.englishSource(in: [pinyin, us]) == us, "no fallback without ABC")
    check(OPDInputSourceManager.englishSource(in: [pinyin]) == nil, "Pinyin taken for English")

    let savedMode = UserDefaults.standard.object(forKey: "KbdFloatingMode") as? Int
    let keyboard = OPDKeyboardController(bridge: OPDTouchBridge(open: { nil }), placeOnLockScreen: { _ in })
    var dismissals = 0
    keyboard.onLockScreenDismiss = { dismissals += 1 }
    keyboard.keyboardViewDidRequestPinchMorph(shrink: true)
    keyboard.keyboardViewDidRequestModeMenu(anchorRectInScreen: .zero)
    keyboard.keyboardViewDidRequestComboDeck(anchorRectInScreen: .zero)
    keyboard.keyboardViewDidRequestGlobePicker(anchorRectInScreen: .zero)
    keyboard.keyboardViewDidRequestDismiss()
    check(keyboard.presentationMode == .docked, "a pinch on the lock screen changed the keyboard's mode")
    check(UserDefaults.standard.object(forKey: "KbdFloatingMode") as? Int == savedMode, "the lock screen keyboard changed the user's settings")
    check(dismissals == 1, "the dismiss key was not reported")
    check(NSApp.windows.allSatisfy { !$0.isVisible }, "the test opened a window")

    // No shortcut goes out, by a button or with a modifier key, and what may be typed still does.
    let sent = Sent()
    let bridge = OPDTouchBridge(open: { { sent.add($0); return kIOReturnSuccess } })
    bridge.connect()
    let typing = OPDKeyboardController(bridge: bridge, placeOnLockScreen: { _ in })
    for (mods, usage) in [(OPDHidMod.cmd, OPDHidKey.v), (OPDHidMod.cmd, OPDHidKey.z), (OPDHidMod.ctrl | OPDHidMod.cmd, OPDHidKey.space), (OPDHidMod.ctrl, OPDHidKey.c)] {
        typing.topBarDidTriggerAction(.combo(mods: mods, usage: usage), anchorRectInScreen: .zero)
    }
    typing.topBarDidTriggerAction(.combo(mods: 0, usage: OPDHidKey.escape), anchorRectInScreen: .zero)
    typing.topBarDidTriggerAction(.combo(mods: OPDHidMod.opt, usage: OPDHidKey.a), anchorRectInScreen: .zero)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    let pressed = sent.all.filter { $0[0] == 1 && $0[1] | $0[3] != 0 }
    check(pressed == [[1, 0, 0, OPDHidKey.escape, 0, 0, 0, 0, 0], [1, OPDHidMod.opt, 0, OPDHidKey.a, 0, 0, 0, 0, 0]], "the lock screen keyboard sent \(pressed)")
    check(OPDKeyboardLayoutBuilder.topBarItems(compact: false, typesOnly: true).map { $0.id } == ["tb_esc", "tb_tab"], "shortcut buttons on the lock screen")
    for layer in [OPDKeyboardLayer.letters, .numbers, .symbols] {
        for (compact, split, portrait) in [(false, false, true), (false, false, false), (true, false, true), (false, true, false)] {
            func keys(_ typesOnly: Bool) -> [OPDKeySpec] {
                Array(OPDKeyboardLayoutBuilder.mainRows(layer: layer, isChinese: false, compact: compact, isSplit: split, isPortrait: portrait, typesOnly: typesOnly).joined())
            }
            func masks(_ typesOnly: Bool) -> [UInt8] {
                keys(typesOnly).compactMap { if case .modifier(let bit, _, _) = $0.role { return bit }; return nil }
            }
            check(keys(false).filter { $0.role == .fn }.count == 1 && !keys(true).contains { $0.role == .fn }, "layer \(layer): FN belongs on the desktop's keyboard only")
            let barred = OPDHidMod.cmd | OPDHidMod.ctrl
            check(masks(true) == masks(false).filter { $0 & barred == 0 }, "keys of layer \(layer) on the lock screen: \(masks(true))")
            check(masks(false).contains { $0 & barred != 0 }, "layer \(layer) has no ⌘ to take away")
        }
    }
    // Key for key where they were in version 5, before FN came: the hand knows them, and a wrong PIN counts.
    let ids = ["layer_l", "globe", "opt_l", "space", "arr_l", "arr_u", "arr_d", "arr_r", "dismiss"]
    for (portrait, width, xs, widths) in [(true, 780.0, [8, 90, 159, 222, 461, 520, 579, 638, 697], [76, 63, 57, 233, 53, 53, 53, 53, 75]),
                                          (false, 972.0, [8, 100, 177, 247, 617, 683, 749, 815, 881], [86, 71, 64, 364, 60, 60, 60, 60, 83])] as [(Bool, Double, [CGFloat], [CGFloat])] {
        let view = OPDMultiTouchKeyView(frame: NSRect(x: 0, y: 0, width: width, height: 280))
        view.typesOnly = true
        view.isPortrait = portrait
        for layer in [OPDKeyboardLayer.letters, .numbers, .symbols] {
            view.currentLayer = layer
            let row = view.cells.suffix(ids.count)
            check(row.map { $0.spec.id } == ids && row.map { $0.frame.minX } == xs && row.map { $0.frame.width } == widths,
                  "the lock screen's bottom row, portrait \(portrait), \(layer): \(row.map { "\($0.spec.id) \($0.frame.minX) \($0.frame.width)" })")
        }
    }
    check(NSApp.windows.allSatisfy { !$0.isVisible }, "typing opened a window")

    print("PASS: lock_screen_test")
}

@main
struct LockScreenTest {
    static func main() {
        _ = NSApplication.shared
        MainActor.assumeIsolated { runAll() }
    }
}
