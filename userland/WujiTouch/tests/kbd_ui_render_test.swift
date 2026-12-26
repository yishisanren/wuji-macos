// SPDX-License-Identifier: BSD-2-Clause-Patent
// Real AppKit offscreen render and layout geometry test, against the production sources.
// The glass backdrop and the edge button are drawn by stand-ins: glass needs a window on screen.

import AppKit
import Foundation

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

@MainActor
func layOut(topBar: OPDTopBarView, keyView: OPDMultiTouchKeyView, in container: NSView, isDark: Bool, isFloating: Bool) {
    let pal = OPDKeyboardPalette.resolve(isDark: isDark, isFloating: isFloating)
    let card = NSView(frame: container.bounds.insetBy(dx: 4, dy: 4))
    card.wantsLayer = true
    card.layer?.cornerRadius = isFloating ? 22 : 20
    card.layer?.backgroundColor = NSColor(srgbRed: pal.backdropTint.r, green: pal.backdropTint.g, blue: pal.backdropTint.b, alpha: pal.backdropTint.a).cgColor

    let tbH: CGFloat = isFloating ? 38 : 44
    let kvH = card.bounds.height - tbH
    topBar.frame = NSRect(x: 0, y: kvH, width: card.bounds.width, height: tbH)
    keyView.frame = NSRect(x: 0, y: 0, width: card.bounds.width, height: kvH)
    card.addSubview(topBar)
    card.addSubview(keyView)
    container.addSubview(card)
}

@MainActor
func renderSnapshot(
    topBar: OPDTopBarView,
    keyView: OPDMultiTouchKeyView,
    size: NSSize,
    isDark: Bool,
    isFloating: Bool,
    backdropColor: NSColor,
    outPath: String
) {
    let container = NSView(frame: NSRect(origin: .zero, size: size))
    container.wantsLayer = true
    container.layer?.backgroundColor = backdropColor.cgColor

    layOut(topBar: topBar, keyView: keyView, in: container, isDark: isDark, isFloating: isFloating)
    writePNG(container, to: outPath)
}

@MainActor
func writePNG(_ container: NSView, to outPath: String) {
    guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else {
        fatalError("Failed to allocate bitmapImageRep")
    }
    container.cacheDisplay(in: container.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    try! png.write(to: URL(fileURLWithPath: outPath))
}

/// The whole screen, with the keyboard and the edge button where the app puts them.
@MainActor
func renderScreen(_ size: NSSize, mode: OPDKeyboardPresentationMode = .docked, topBar: OPDTopBarView, keyView: OPDMultiTouchKeyView, isDark: Bool, outPath: String) {
    let screen = NSRect(origin: .zero, size: size)
    let visible = NSRect(x: 0, y: 0, width: size.width, height: size.height - 30)   // menu bar
    let frame = OPDKeyboardController.panelFrame(mode: mode, screen: screen, visible: visible)
    let button = NSSize(width: 48, height: 48)
    let origin = OPDKeyboardController.capsuleOrigin(size: button, onLeft: false, height: 96, keyboard: frame, visible: visible)
    check(visible.contains(frame), "keyboard \(frame) leaves the screen \(size)")
    check(visible.contains(NSRect(origin: origin, size: button)) && !NSRect(origin: origin, size: button).intersects(frame), "edge button covers keys or leaves the screen")

    let root = NSView(frame: screen)
    root.wantsLayer = true
    root.layer?.backgroundColor = NSColor(srgbRed: isDark ? 0.10 : 0.62, green: isDark ? 0.14 : 0.74, blue: isDark ? 0.22 : 0.88, alpha: 1).cgColor
    let holder = NSView(frame: frame)
    root.addSubview(holder)
    layOut(topBar: topBar, keyView: keyView, in: holder, isDark: isDark, isFloating: false)

    let circle = NSView(frame: NSRect(origin: origin, size: button).insetBy(dx: 5, dy: 5))
    circle.wantsLayer = true
    circle.layer?.cornerRadius = 19
    circle.layer?.backgroundColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.85).cgColor
    root.addSubview(circle)
    writePNG(root, to: outPath)
}

/// FN is the first key of the bottom row in every form, and leaves the space bar at least this wide.
@MainActor
func checkFn(_ keyView: OPDMultiTouchKeyView, _ form: String, space least: CGFloat) {
    let bottom = keyView.cells.filter { $0.frame.minY == keyView.cells.last!.frame.minY }.sorted { $0.frame.minX < $1.frame.minX }
    check(bottom.first?.spec.role == .fn && bottom[0].frame.width >= 29, "\(form): FN is not at the bottom left: \(bottom.map { ($0.spec.id, $0.frame.width) })")
    let space = bottom.filter { $0.spec.role == .space }.map { $0.frame.width }.min() ?? 0
    check(space >= least, "\(form): the space bar is only \(space) pt wide")
    print("ok  \(form): fn \(bottom[0].frame.width) pt, space \(space) pt")
}

@MainActor
func runAll() {
    let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/wuji-kbd-verify"
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

    let topBar = OPDTopBarView()
    let keyView = OPDMultiTouchKeyView()
    keyView.currentSourceName = "简体拼音"
    keyView.isChineseActive = true

    // Portrait 800 x 1280, dark
    keyView.isPortrait = true
    keyView.isDarkAppearance = true
    topBar.isDarkAppearance = true
    renderScreen(NSSize(width: 800, height: 1280), topBar: topBar, keyView: keyView, isDark: true, outPath: "\(outDir)/portrait-800x1280.png")
    let wanted: Set<String> = ["fn", "arr_l", "arr_r", "arr_u", "arr_d", "ctrl_l", "opt_l", "cmd_l", "globe", "dismiss", "bs", "space"]
    check(wanted.isSubset(of: keyView.cells.map { $0.spec.id }), "portrait lacks one of \(wanted)")
    let spaceRatio = keyView.cells.first(where: { $0.spec.id == "space" })!.frame.width / keyView.bounds.width
    check(spaceRatio >= 0.24, "Portrait spacebar width ratio \(spaceRatio) < 0.24")
    let aWidth = keyView.cells.first(where: { $0.spec.id == "a" })!.frame.width
    check(aWidth >= 50.0, "Portrait letter 'a' width \(aWidth) < 50 pt")
    check(keyView.cells.allSatisfy { ($0.spec.role == .spacer || $0.frame.width >= 38) && keyView.bounds.contains($0.frame) }, "a portrait key is too narrow or cut off")

    checkFn(keyView, "portrait", space: 195)

    // The top bar is separate from the key plane
    let rebuildsBefore = keyView.keyplaneRebuildCount
    topBar.highlightUndo = true
    renderScreen(NSSize(width: 800, height: 1280), topBar: topBar, keyView: keyView, isDark: true, outPath: "\(outDir)/portrait-undo.png")
    check(keyView.keyplaneRebuildCount == rebuildsBefore, "a top bar change rebuilt the key plane")
    topBar.highlightUndo = false

    // Landscape 1280 x 800, light
    keyView.isPortrait = false
    keyView.isDarkAppearance = false
    topBar.isDarkAppearance = false
    renderScreen(NSSize(width: 1280, height: 800), topBar: topBar, keyView: keyView, isDark: false, outPath: "\(outDir)/landscape-1280x800.png")
    check(wanted.union(["tab", "caps"]).isSubset(of: keyView.cells.map { $0.spec.id }), "landscape lacks one of \(wanted), tab, caps")
    check(keyView.cells.allSatisfy { keyView.bounds.contains($0.frame) }, "a landscape key is cut off")
    checkFn(keyView, "landscape", space: 310)

    for layer in [OPDKeyboardLayer.numbers, .symbols] {
        keyView.currentLayer = layer
        renderScreen(NSSize(width: 1280, height: 800), topBar: topBar, keyView: keyView, isDark: false, outPath: "\(outDir)/landscape-\(layer).png")
        check(keyView.cells.allSatisfy { keyView.bounds.contains($0.frame) }, "a key on layer \(layer) is cut off")
        checkFn(keyView, "landscape, \(layer)", space: 310)
    }
    keyView.currentLayer = .letters

    keyView.isSplitLayout = true
    renderScreen(NSSize(width: 1280, height: 800), mode: .split, topBar: topBar, keyView: keyView, isDark: false, outPath: "\(outDir)/landscape-split.png")
    checkFn(keyView, "split, landscape", space: 125)
    keyView.isPortrait = true
    renderScreen(NSSize(width: 800, height: 1280), mode: .split, topBar: topBar, keyView: keyView, isDark: false, outPath: "\(outDir)/portrait-split.png")
    checkFn(keyView, "split, portrait", space: 79)
    keyView.isSplitLayout = false

    // The lock screen and the login window: no FN, no ⌘, no ⌃, and the keys left fill the bottom row
    keyView.typesOnly = true
    topBar.typesOnly = true
    keyView.isPortrait = true
    renderScreen(NSSize(width: 800, height: 1280), topBar: topBar, keyView: keyView, isDark: false, outPath: "\(outDir)/portrait-lock.png")
    let bottom = keyView.cells.filter { $0.frame.minY == keyView.cells.last!.frame.minY }.sorted { $0.frame.minX < $1.frame.minX }
    check(!keyView.cells.contains { ["fn", "cmd_l", "ctrl_l"].contains($0.spec.id) } && bottom.contains { $0.spec.id == "space" }, "the lock screen's bottom row: \(bottom.map { $0.spec.id })")
    check(zip(bottom, bottom.dropFirst()).allSatisfy { $1.frame.minX - $0.frame.maxX < 8 } && bottom[0].frame.minX < 12 && bottom.last!.frame.maxX > keyView.bounds.width - 12, "the lock screen's bottom row has a gap: \(bottom.map { $0.frame })")
    keyView.typesOnly = false
    topBar.typesOnly = false
    check(keyView.cells.contains { $0.spec.id == "cmd_l" }, "⌘ did not come back")

    // Floating, dark over pure white, with the grabber
    keyView.isCompactFloating = true
    topBar.isFloating = true
    keyView.isDarkAppearance = true
    topBar.isDarkAppearance = true
    renderSnapshot(topBar: topBar, keyView: keyView, size: NSSize(width: 352, height: 258), isDark: true, isFloating: true, backdropColor: .white, outPath: "\(outDir)/floating-dark-over-white.png")
    checkFn(keyView, "floating", space: 140)
    keyView.currentLayer = .numbers
    checkFn(keyView, "floating, numbers", space: 140)
    check(keyView.grabberRect.height >= 20.0, "Floating grabber rect height \(keyView.grabberRect.height) < 20 pt")

    print(String(format: "PASS: kbd_ui_render_test (portrait space=%.1f%%, a=%.1fpt, 9 PNGs in %@)", spaceRatio * 100.0, aWidth, outDir))
}

@main
struct KbdUIRenderTestMain {
    static func main() {
        let _ = NSApplication.shared
        MainActor.assumeIsolated {
            runAll()
        }
    }
}
