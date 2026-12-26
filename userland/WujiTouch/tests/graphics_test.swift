// SPDX-License-Identifier: BSD-2-Clause-Patent
// After a change of screens every window of the keyboard still shows what it drew. The windows are real, as only then the system draws them the
// way it does in use, but all but transparent, and take no clicks. Not while somebody uses this Mac: ./build.sh windows, never ./build.sh test.
//   graphics_test            each window has a picture, before and after
//   graphics_test starts     starts over as the app does when there is no graphics device, and says how often it did
// Run under no_graphics.sb the first one has to fail: that is the empty keyboard of the tablet.

import AppKit

/// The system's picture of one of our own windows. Not in the SDK any more.
private typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
private let shot = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Shot.self)

/// How much there is to see in `part` of the window (from its lower left corner): pixels that differ from the one 3 pt to the left, in thousandths.
@MainActor func detail(_ window: NSWindow, _ part: NSRect? = nil) -> Int {
    guard let im = shot(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { return -1 }
    let scale = CGFloat(im.width) / window.frame.width, part = part ?? NSRect(origin: .zero, size: window.frame.size)
    let w = Int(part.width * scale), h = Int(part.height * scale), step = Int(3 * scale)
    var px = [Float](repeating: 0, count: w * h * 4)
    px.withUnsafeMutableBytes {
        let ctx = CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 32, bytesPerRow: w * 16, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(im, in: CGRect(x: -part.minX * scale, y: -part.minY * scale, width: CGFloat(im.width), height: CGFloat(im.height)))
    }
    var differ = 0
    for y in 0..<h { for x in step..<w where (0..<4).contains(where: { abs(px[(y * w + x) * 4 + $0] - px[(y * w + x - step) * 4 + $0]) > 0.003 }) { differ += 1 } }
    return differ * 1000 / (w * h)
}

@main
struct GraphicsTest {
    @MainActor static func main() {
        if CommandLine.arguments.last == "starts" { return WujiGraphics.startOverIfNone(most: 3) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        UserDefaults.standard.setVolatileDomain(["KbdFloatingMode": 0, "KbdThemeMode": 2], forName: UserDefaults.argumentDomain)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("FAIL: too slow"); exit(1) }
        Task { @MainActor in exit(await run()) }
        app.run()
    }

    @MainActor static func run() async -> Int32 {
        func rest() async { try? await Task.sleep(nanoseconds: 300_000_000) }
        // As on the lock screen the windows come by this function every time they are ordered in.
        let hide: @MainActor (NSWindow) -> Void = { $0.alphaValue = 0.05; $0.ignoresMouseEvents = true }
        var bad: Int32 = 0
        /// An empty one gets another two seconds: on a busy Mac the picture may be late, while what the graphics device is missing for never comes.
        func check(_ name: String, _ window: NSWindow?, _ part: NSRect? = nil) async {
            let end = CACurrentMediaTime() + 2
            var n = window.map { detail($0, part) } ?? -1
            while n < 10, CACurrentMediaTime() < end { await rest(); n = window.map { detail($0, part) } ?? -1 }
            print(n >= 10 ? "ok " : "EMPTY", name, n)
            if n < 10 { bad = 1 }
        }
        for locked in [false, true] {
            let kb = OPDKeyboardController(bridge: OPDTouchBridge(open: { nil }), placeOnLockScreen: locked ? hide : nil)
            func window(_ name: String) -> NSWindow? { Mirror(reflecting: kb).descendant(name) as? NSWindow }
            let panel = window("panel")!
            let at = NSRect(x: 400, y: 200, width: 60, height: 60), it = locked ? "lock screen" : "desktop"
            func looks(_ when: String) async {
                for view in panel.contentView!.subviews.dropFirst() where !view.isHidden { await check("\(it), \(when): \(type(of: view))", panel, view.frame) }   // the first is the glass
            }
            kb.show(animated: false); hide(panel)
            await rest(); await looks("opened")
            kb.screenParametersChanged(); hide(panel)
            await rest(); await looks("after a change of screens")
            kb.hide(animated: false); await rest()
            kb.show(animated: false); hide(panel)
            await rest(); await looks("opened again")
            for text in ["q", "w"] {   // drawn twice: the first picture comes even without a graphics device
                kb.keyboardViewDidShowCallout(text: text, isFlick: false, anchorRectInScreen: at)
                kb.keyboardViewDidShowVariants([text, "1", "é"].map { OPDKeyVariant(display: $0, usage: 0, mods: 0) }, selectedIndex: 0, anchorRectInScreen: at)
                window("calloutPanel").map(hide); window("variantsPanel").map(hide)
                await rest()
            }
            await check("\(it): key bubble", window("calloutPanel")); await check("\(it): variants", window("variantsPanel"))
            kb.keyboardViewDidHideVariants()
            kb.hide(animated: false)
        }
        print(bad == 0 ? "PASS: graphics_test" : "FAIL: graphics_test")
        return bad
    }
}
