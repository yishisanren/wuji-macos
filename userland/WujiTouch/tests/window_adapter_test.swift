// SPDX-License-Identifier: BSD-2-Clause-Patent
// OPDRotationWindowAdapter.swift against made-up displays and one made-up window: what it does after a turn, and that it stays out of everything
// that is not a turn of the main display. build.sh compiles a copy of it in which every call to the system is one of the `Fake…` below, so nothing
// on this Mac is asked, moved or changed. How the new frame is reckoned is upstream's own interaction_core_swift_test.

import AppKit
import ApplicationServices

// MARK: - The made-up system. Rectangles as Quartz has them: y runs down from the top of the main display.

let app: pid_t = 100_000, window: pid_t = 100_001   // above every number a real process has
let landscape = CGRect(x: 0, y: 0, width: 1280, height: 800), portrait = CGRect(x: 0, y: 0, width: 800, height: 1280)
let leftHalf = CGRect(x: 0, y: 24, width: 640, height: 776)          // the menu bar takes 24
let leftHalfTurned = CGRect(x: 0, y: 24, width: 400, height: 1256)

/// Read on the adapter's queue, changed on the main thread while nothing is asked.
final class World: @unchecked Sendable {
    var main: CGDirectDisplayID = 1
    var displays: [CGDirectDisplayID: (bounds: CGRect, angle: Double)] = [1: (landscape, 90)]
    var frame = leftHalf
    var title = "Front"
    var listed: [(title: String, frame: CGRect)] = [("Front", leftHalf)]   // what CGWindowList has of the program
    var policy = NSApplication.ActivationPolicy.regular
    var isLocked = false, isOn = true
}
var world = World()

func number(_ element: AXUIElement) -> pid_t {
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success ? pid : 0
}

func FakeAXIsProcessTrusted() -> Bool { true }
func FakeAXUIElementSetMessagingTimeout(_ element: AXUIElement, _ seconds: Float) {}
func FakeAXUIElementCopyAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ answer: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    var origin = world.frame.origin, size = world.frame.size
    let found: AnyObject?
    switch (number(element), attribute as String) {
    case (app, kAXFocusedWindowAttribute): found = AXUIElementCreateApplication(window)
    case (window, kAXRoleAttribute): found = kAXWindowRole as NSString
    case (window, kAXSubroleAttribute): found = kAXStandardWindowSubrole as NSString
    case (window, kAXTitleAttribute): found = world.title as NSString
    case (window, kAXPositionAttribute): found = AXValueCreate(.cgPoint, &origin)
    case (window, kAXSizeAttribute): found = AXValueCreate(.cgSize, &size)
    default: found = nil
    }
    answer.pointee = found
    return found == nil ? .noValue : .success
}
func FakeAXUIElementIsAttributeSettable(_ element: AXUIElement, _ attribute: CFString, _ may: UnsafeMutablePointer<DarwinBoolean>) -> AXError {
    may.pointee = true
    return .success
}
@discardableResult
func FakeAXUIElementSetAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ value: CFTypeRef) -> AXError {
    let given = value as! AXValue
    switch attribute as String {
    case kAXPositionAttribute: _ = AXValueGetValue(given, .cgPoint, &world.frame.origin)
    case kAXSizeAttribute: _ = AXValueGetValue(given, .cgSize, &world.frame.size)
    default: return .attributeUnsupported
    }
    return .success
}

func FakeCGMainDisplayID() -> CGDirectDisplayID { world.main }
func FakeCGDisplayBounds(_ display: CGDirectDisplayID) -> CGRect { world.displays[display]?.bounds ?? .zero }
func FakeCGDisplayRotation(_ display: CGDirectDisplayID) -> Double { world.displays[display]?.angle ?? 0 }
func FakeCGGetDisplaysWithPoint(_ point: CGPoint, _ most: UInt32, _ found: UnsafeMutablePointer<CGDirectDisplayID>, _ count: UnsafeMutablePointer<UInt32>) -> CGError {
    let there = world.displays.filter { $0.value.bounds.contains(point) }.keys.sorted()
    if let first = there.first { found.pointee = first }
    count.pointee = there.isEmpty ? 0 : 1
    return .success
}
func FakeCGSessionCopyCurrentDictionary() -> CFDictionary? { ["CGSSessionScreenIsLocked": world.isLocked] as CFDictionary }
func FakeCGWindowListCopyWindowInfo(_ option: CGWindowListOption, _ window: CGWindowID) -> CFArray? {
    let list: [[String: Any]] = world.listed.map {
        [kCGWindowOwnerPID as String: NSNumber(value: app), kCGWindowLayer as String: NSNumber(value: 0),
         kCGWindowName as String: $0.title, kCGWindowBounds as String: $0.frame.dictionaryRepresentation]
    }
    return list as CFArray
}

struct FakeNSScreen {
    let frame: CGRect, visibleFrame: CGRect
    static var main: FakeNSScreen? { screens.first }
    static var screens: [FakeNSScreen] {   // the adapter looks at the first one only: the main display, whose corner is 0, 0
        let size = FakeCGDisplayBounds(world.main).size
        return [FakeNSScreen(frame: CGRect(origin: .zero, size: size), visibleFrame: CGRect(x: 0, y: 0, width: size.width, height: size.height - 24))]
    }
}
struct FakeNSRunningApplication {
    let processIdentifier = app
    let bundleIdentifier: String? = "org.unixnu.made-up"
    let localizedName: String? = "Made up"
    var activationPolicy: NSApplication.ActivationPolicy { world.policy }
}
struct FakeNSWorkspace {
    static let shared = FakeNSWorkspace()
    let frontmostApplication: FakeNSRunningApplication? = FakeNSRunningApplication()
}
final class FakeUserDefaults {
    static let standard = FakeUserDefaults()
    func object(forKey key: String) -> Any? { world.isOn ? nil : NSNumber(value: false) }
    func bool(forKey key: String) -> Bool { world.isOn }
    func set(_ value: Bool, forKey key: String) {}
}
func opdKbdPerfLog(_ msg: String) {}

// MARK: - The cases

var checks = 0, failures = 0
@MainActor func check(_ want: CGRect, _ what: String) {
    let ok = abs(world.frame.minX - want.minX) < 1 && abs(world.frame.minY - want.minY) < 1
        && abs(world.frame.width - want.width) < 1 && abs(world.frame.height - want.height) < 1
    checks += 1
    if !ok { failures += 1 }
    print(ok ? "ok  \(what)" : "FAIL \(what): want \(want), got \(world.frame)")
}

/// The displays change, the system says so, and half a second goes by.
@MainActor func change(_ what: () -> Void) {
    what()
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
}

@MainActor func start(_ setUp: () -> Void = {}) -> OPDRotationWindowAdapter {
    world = World()
    setUp()
    let adapter = OPDRotationWindowAdapter()
    adapter.start()
    return adapter
}

@MainActor func turns() {
    var adapter = start()
    change { world.displays[1] = (portrait, 0) }
    check(leftHalfTurned, "turned by another program: from where the window is")
    change { world.displays[1] = (landscape, 90) }
    check(leftHalf, "turned back")
    adapter.stop()

    // The system makes the window narrower during the turn.
    let squeezed = CGRect(x: 0, y: 24, width: 400, height: 776)
    adapter = start { world.listed = [("Another", landscape), ("Front", leftHalf)] }
    adapter.capturePreRotationSnapshot()
    change { world.displays[1] = (portrait, 0); world.frame = squeezed }
    check(leftHalfTurned, "turned from the menu: from where the window was, found by its title")
    adapter.stop()

    adapter = start { world.listed = [("", CGRect(x: 0, y: 24, width: 200, height: 100)), ("", leftHalf)] }
    adapter.capturePreRotationSnapshot()
    change { world.displays[1] = (portrait, 0); world.frame = squeezed }
    check(leftHalfTurned, "... without titles, the largest of the program's windows")
    adapter.stop()

    let sticksOut = CGRect(x: 900, y: 100, width: 360, height: 500)   // its middle is where no display is after the turn
    adapter = start { world.frame = sticksOut }
    change { world.displays[1] = (portrait, 0) }
    check(world.frame.intersection(CGRect(x: 0, y: 24, width: 800, height: 1256)), "a window that sticks out is brought in whole")
    adapter.stop()
}

@MainActor func noTurn() {
    var adapter = start()
    change { world.displays[1] = (CGRect(x: 0, y: 0, width: 1440, height: 900), 90) }
    check(leftHalf, "another resolution: nothing")
    change { world.displays[2] = (CGRect(x: 1440, y: 0, width: 1920, height: 1080), 0) }
    check(leftHalf, "an external display beside it: nothing")
    change { world.main = 2; world.displays[1] = (CGRect(x: 1920, y: 0, width: 1440, height: 900), 90); world.displays[2] = (CGRect(x: 0, y: 0, width: 1920, height: 1080), 0) }
    check(leftHalf, "the external display becomes the main one: nothing")
    change { world.main = 1; world.displays = [1: (landscape, 90)] }
    check(leftHalf, "it is unplugged: nothing")
    change { world.displays[1] = (portrait, 0) }
    check(leftHalfTurned, "and the next real turn counts")
    adapter.stop()

    let outside = CGRect(x: 1400, y: 100, width: 900, height: 700)
    adapter = start { world.displays[2] = (CGRect(x: 1280, y: 0, width: 1920, height: 1080), 0); world.frame = outside }
    change { world.displays = [1: (portrait, 0), 2: (CGRect(x: 800, y: 0, width: 1920, height: 1080), 0)] }
    check(outside, "the front window is on the external display and stays there")
    adapter.stop()
}

@MainActor func keepsOut() {
    var adapter = start { world.policy = .accessory }
    change { world.displays[1] = (portrait, 0) }
    check(leftHalf, "a menu bar program like this one is in front: nothing")
    adapter.stop()

    adapter = start { world.isLocked = true }
    change { world.displays[1] = (portrait, 0) }
    check(leftHalf, "locked: nothing")
    world.isLocked = false
    change { world.displays[1] = (CGRect(x: 0, y: 0, width: 900, height: 1440), 0) }
    check(leftHalf, "... and nothing is made up for after unlocking")
    adapter.stop()

    adapter = start { world.isOn = false }
    change { world.displays[1] = (portrait, 0) }
    check(leftHalf, "switched off: nothing")
    adapter.stop()

    adapter = start()
    adapter.stop()
    change { world.displays[1] = (portrait, 0) }
    check(leftHalf, "stopped: nothing")
}

@main
struct WindowAdapterTest {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        MainActor.assumeIsolated {
            turns()
            noTurn()
            keepsOut()
        }
        print("\(failures == 0 ? "PASS" : "FAIL"): window_adapter_test, \(checks) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
