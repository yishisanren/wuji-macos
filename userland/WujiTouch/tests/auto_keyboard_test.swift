// SPDX-License-Identifier: BSD-2-Clause-Patent
// WujiAutoKeyboard.swift against programs that are made up here: a window that closes between question and answer, an Electron window, a program that
// takes only some notifications, a permission that needs a new start. build.sh compiles a copy of it in which every call to the system is one of
// the `Fake…` below, so nothing on this Mac is asked, shown or changed.

import AppKit
import ApplicationServices

// MARK: - The made-up system

/// An element is known by a number, which is also the "pid" of the AXUIElement that stands for it. 0 is the whole system.
struct Node {
    var role = "AXGroup", parent: pid_t = 0, window: pid_t = 0
    var frame = CGRect(x: 500, y: 300, width: 300, height: 200)   // the middle of the screen, where the taps are
    var program: pid_t = app
    var isReady = true
}

// Above every number a real process has, this one's too.
let app: pid_t = 100_000, windowA: pid_t = 100_001, fieldA: pid_t = 100_002, windowB: pid_t = 100_003, fieldB: pid_t = 100_004
let page: pid_t = 100_005, pageView: pid_t = 100_006, button: pid_t = 100_007, editor: pid_t = 100_008, words: pid_t = 100_009
let otherApp: pid_t = 200_000, otherWindow: pid_t = 200_001, otherField: pid_t = 200_002

/// Asked on the queue, set up on the main thread while nothing is asked, or under the lock.
final class World: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [String] = []
    var nodes: [pid_t: Node] = [
        app: Node(role: "AXApplication"), windowA: Node(role: "AXWindow", parent: app), windowB: Node(role: "AXWindow", parent: app),
        fieldA: Node(role: "AXTextField", parent: windowA, window: windowA), fieldB: Node(role: "AXTextArea", parent: windowB, window: windowB),
        page: Node(role: "AXGroup", parent: windowA, window: windowA), pageView: Node(role: "AXScrollArea", parent: page, window: windowA),
        button: Node(role: "AXButton", parent: page, window: windowA), editor: Node(role: "AXTextArea", parent: page, window: windowA),
        words: Node(role: "AXStaticText", parent: editor, window: windowA), otherApp: Node(role: "AXApplication", program: otherApp),
        otherWindow: Node(role: "AXWindow", parent: otherApp, program: otherApp),
        otherField: Node(role: "AXTextField", parent: otherWindow, window: otherWindow, program: otherApp),
    ]
    var hit: pid_t = 0, focus: pid_t = 0
    var spot = (u: 0.5, v: 0.5)
    var showsAll = true                                   // agrees to AXManualAccessibility
    var agrees: (String) -> Bool = { _ in true }          // to a notification
    var during: ((String) -> Void)?                       // runs on the queue when the answer is settled but not given yet
    var observers: [FakeAXObserver] = []
    var handler: ((Bool, UInt32, Double) -> Void)?
    var keys = WujiKeyboardNone
    var polls = 0, counts: [UInt32: UInt32] = [:]
    func events(_ n: UInt32 = 2, _ kind: CGEventType? = nil) {
        counts[UInt32.max, default: 0] &+= n
        if let kind { counts[kind.rawValue, default: 0] &+= n }
    }
    var isTrusted = true, mayListen = true, asksForPassword = false
    var fails: (pid_t) -> AXError? = { _ in nil }         // who does not say what has the focus, and why; 0 is the system
    var subrole: AnyObject = "" as NSString

    func note(_ call: String) {
        lock.lock()
        asked.append(call)
        lock.unlock()
        during?(call)
    }
    var calls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }
}
var world = World()

func element(_ number: pid_t) -> AXUIElement { AXUIElementCreateApplication(number) }
func number(_ element: AXUIElement) -> pid_t {
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success ? pid : 0
}

func FakeAXIsProcessTrusted() -> Bool { world.isTrusted }
func FakeAXIsProcessTrustedWithOptions(_ options: CFDictionary) -> Bool { world.isTrusted }
func FakeAXUIElementSetMessagingTimeout(_ element: AXUIElement, _ seconds: Float) {}

func FakeAXUIElementGetPid(_ element: AXUIElement, _ pid: UnsafeMutablePointer<pid_t>) -> AXError {
    pid.pointee = world.nodes[number(element)]?.program ?? number(element)
    return .success
}

func FakeAXUIElementCopyElementAtPosition(_ system: AXUIElement, _ x: Float, _ y: Float, _ found: UnsafeMutablePointer<AXUIElement?>) -> AXError {
    let hit = world.hit
    world.note("hit")
    found.pointee = hit == 0 ? nil : element(hit)
    return hit == 0 ? .noValue : .success
}

private func value(_ attribute: String, _ asked: pid_t) -> AnyObject? {
    let node = world.nodes[asked] ?? Node()
    var origin = node.frame.origin, size = node.frame.size
    switch attribute {
    case kAXFocusedUIElementAttribute: return world.focus == 0 ? nil : element(world.focus)
    case kAXFocusedAttribute: return (world.focus == asked) as NSNumber
    case kAXRoleAttribute: return node.isReady ? node.role as NSString : nil
    case kAXSubroleAttribute: return world.subrole
    case kAXEnabledAttribute: return true as NSNumber
    case kAXParentAttribute: return node.parent == 0 ? nil : element(node.parent)
    case kAXWindowAttribute: return node.window == 0 ? nil : element(node.window)
    case kAXPositionAttribute: return AXValueCreate(.cgPoint, &origin)
    case kAXSizeAttribute: return AXValueCreate(.cgSize, &size)
    default: return nil
    }
}

func FakeAXUIElementCopyAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ answer: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    let found = value(attribute as String, number(element))
    world.note(attribute as String)
    if let error = world.fails(number(element)) { return error }
    var code = AXError.success
    if let found, CFGetTypeID(found) == AXValueGetTypeID(), AXValueGetValue(found as! AXValue, .axError, &code) { return code }
    answer.pointee = found
    return found == nil ? .noValue : .success
}

func FakeAXUIElementCopyMultipleAttributeValues(_ element: AXUIElement, _ attributes: CFArray, _ options: AXCopyMultipleAttributeOptions,
                                                _ answer: UnsafeMutablePointer<CFArray?>) -> AXError {
    let found = (attributes as? [String] ?? []).map { value($0, number(element)) ?? NSNull() }
    world.note("what is it")
    answer.pointee = found as CFArray
    return .success
}

/// What Electron's page says before it is asked to show all: everything can be set.
func FakeAXUIElementIsAttributeSettable(_ element: AXUIElement, _ attribute: CFString, _ may: UnsafeMutablePointer<DarwinBoolean>) -> AXError {
    world.note("may set")
    may.pointee = DarwinBoolean(number(element) == page)
    return .success
}

func FakeAXUIElementSetAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ value: CFTypeRef?) -> AXError {
    let agrees = world.showsAll
    world.note("show all \(number(element))")
    return agrees ? .success : .attributeUnsupported
}

final class FakeAXObserver {
    typealias Callback = (FakeAXObserver, AXUIElement, CFString, UnsafeMutableRawPointer?) -> Void
    let callback: Callback
    let source: CFRunLoopSource
    var wanted: [(name: String, element: pid_t, refcon: UnsafeMutableRawPointer?)] = []

    init(_ callback: @escaping Callback) {
        self.callback = callback
        var context = CFRunLoopSourceContext()
        context.info = malloc(1)   // to the run loop two sources with the same info are the same: one that was removed would count as there as long as another is
        source = CFRunLoopSourceCreate(nil, 0, &context)
    }
}
func FakeAXObserverCreate(_ pid: pid_t, _ callback: @escaping FakeAXObserver.Callback, _ made: UnsafeMutablePointer<FakeAXObserver?>) -> AXError {
    let observer = FakeAXObserver(callback)
    world.observers.append(observer)
    made.pointee = observer
    return .success
}
func FakeAXObserverAddNotification(_ observer: FakeAXObserver, _ element: AXUIElement, _ name: CFString, _ refcon: UnsafeMutableRawPointer?) -> AXError {
    let agrees = world.agrees(name as String)
    world.note("listen")
    if agrees { observer.wanted.append((name as String, number(element), refcon)) }
    return agrees ? .success : .notificationUnsupported
}
func FakeAXObserverGetRunLoopSource(_ observer: FakeAXObserver) -> CFRunLoopSource { observer.source }

/// A program tells those who listen now.
@MainActor func tell(_ name: String, _ about: pid_t) {
    for observer in world.observers where CFRunLoopContainsSource(CFRunLoopGetMain(), observer.source, .commonModes) {
        for one in observer.wanted where one.name == name && (name != kAXUIElementDestroyedNotification || one.element == about) {
            observer.callback(observer, element(about), name as CFString, one.refcon)
        }
    }
}

func FakeWujiTouchStart(_ handler: @escaping (Bool, UInt32, Double) -> Void) -> Int32 {
    world.handler = handler
    return 0
}
func FakeWujiTouchStop() { world.handler = nil }
enum FakeCGEventSource {
    static func counterForEventType(_ state: CGEventSourceStateID, eventType: CGEventType) -> UInt32 {
        precondition(state == .combinedSessionState)
        if eventType.rawValue == UInt32.max { world.polls += 1 }
        return world.counts[eventType.rawValue, default: 0]
    }
}
func FakeWujiTouchAllowed() -> Bool { world.mayListen }
func FakeWujiTouchAskUser() {}
func FakeWujiTouchSpot(_ u: UnsafeMutablePointer<Double>, _ v: UnsafeMutablePointer<Double>) -> Bool {
    u.pointee = world.spot.u
    v.pointee = world.spot.v
    return true
}
func FakeWujiKeyboardConnected() -> WujiKeyboard { world.keys }
func FakeIsSecureEventInputEnabled() -> Bool { world.asksForPassword }
func FakeCGMainDisplayID() -> CGDirectDisplayID { 1 }
func FakeCGDisplayBounds(_ display: CGDirectDisplayID) -> CGRect { CGRect(x: 0, y: 0, width: 1280, height: 800) }
func FakeCGDisplayRotation(_ display: CGDirectDisplayID) -> Double { 0 }
func FakeCGDisplayScreenSize(_ display: CGDirectDisplayID) -> CGSize { CGSize(width: 1280, height: 800) }
enum FakeWujiRotation { static func innerDisplay() -> CGDirectDisplayID? { 1 } }

final class FakeNSRunningApplication {
    let processIdentifier: pid_t
    init(_ pid: pid_t) { processIdentifier = pid }
}
final class FakeNSWorkspace: @unchecked Sendable {
    static let shared = FakeNSWorkspace()
    static let didActivateApplicationNotification = Notification.Name("activated"), didTerminateApplicationNotification = Notification.Name("ended")
    static let screensDidSleepNotification = Notification.Name("dark"), screensDidWakeNotification = Notification.Name("light")
    static let applicationUserInfoKey = "program"
    let notificationCenter = NotificationCenter()
    var frontmostApplication: FakeNSRunningApplication? = FakeNSRunningApplication(app)
    func open(_ url: URL) {}
}
final class FakeUserDefaults: @unchecked Sendable {
    static let standard = FakeUserDefaults()
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }
    func synchronize() -> Bool { true }
}

/// In place of the real one, which would open a window.
@MainActor
final class OPDKeyboardController {
    final class Keys {
        var isTyping = false, hasUnsentKeys = false
    }
    final class Nine {
        var isAtRest = false
        var onPollPassword: () -> Void = {}
    }
    let keyView = Keys(), nine = Nine()
    var ups = 0, moves = 0, secretAtShow = false
    var onVisibilityChanged: ((Bool) -> Void)?
    func focusMoved() { moves += 1 }   // the row of 「@#」 goes
    private(set) var isVisible = false
    var onAsked: ((Bool) -> Void)?
    var onTouched: ((_ fn: Bool) -> Void)?
    var askFocus: ((@escaping @MainActor (CFTypeRef?, Bool) -> Void) -> Void)?
    var isForPassword = false
    private(set) var sent: [pid_t] = []   // the keys that went out, each as what had the focus then
    static func shownDisplay(_ inner: CGDirectDisplayID) -> CGDirectDisplayID { inner }

    func show(animated: Bool = true) {
        onAsked?(true)
        secretAtShow = isForPassword
        isVisible = true
        onVisibilityChanged?(true)
        ups += 1
    }
    func hide(animated: Bool = true) {
        onAsked?(false)
        releaseKeys()
        isVisible = false
        onVisibilityChanged?(false)
    }

    /// What the key view does with a key that goes out as the finger lands, as Backspace does; with one that goes out as it lifts, as Return does; and with FN.
    func press() {
        if touch() { sent.append(world.focus) }
    }
    func land() {
        keyView.isTyping = touch()
        keyView.hasUnsentKeys = keyView.isTyping
    }
    func lift() {
        if keyView.hasUnsentKeys { sent.append(world.focus) }
        releaseKeys()
    }
    private func touch() -> Bool {
        onTouched?(false)
        return isVisible
    }
    func releaseKeys() { (keyView.isTyping, keyView.hasUnsentKeys) = (false, false) }
    func fn() {
        releaseKeys()
        onTouched?(true)
    }
}

@MainActor
enum FakeNSApp {
    static let windows: [NSWindow] = []
    static var quits = 0
    static func terminate(_ sender: Any?) { quits += 1 }
}

// MARK: - What happens

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1 }
    print(ok ? "ok  \(what)" : "FAIL \(what)")
}

@MainActor func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

@MainActor
struct Stage {
    let keyboard = OPDKeyboardController()
    let auto: WujiAutoKeyboard

    init(_ set: (World) -> Void = { _ in }) {
        world = World()
        set(world)
        FakeNSWorkspace.shared.frontmostApplication = FakeNSRunningApplication(app)
        auto = WujiAutoKeyboard(keyboard: keyboard)
        auto.isUnlocked = true
        wait(0.05)
    }

    /// `then`: what has the focus after it; nothing changes when 0.
    func tap(_ on: pid_t, then focus: pid_t = 0) {
        world.hit = on
        world.handler?(true, 1, CACurrentMediaTime())
        wait(0.05)
        if focus != 0 { world.focus = focus }
        world.handler?(false, 0, CACurrentMediaTime())
    }
    /// As the tablet has it: `focus` has the focus soon after the finger lands, before it lifts. As long as that is a password's, the touch screen tells us
    /// nothing, neither of a finger that lands nor of one that lifts. The session counts both.
    func touch(_ on: pid_t, then focus: pid_t, held: Double = 0.08, tells: Bool = true) {
        func finger(_ lands: Bool) {
            let now = CACurrentMediaTime()
            if !world.asksForPassword { world.handler?(lands, lands ? 1 : 0, now) }
            if !lands { world.events() }
        }
        world.hit = on
        finger(true)
        wait(0.03)
        if world.focus != focus {
            let window = world.nodes[world.focus]?.window
            world.focus = focus
            world.asksForPassword = world.nodes[focus]?.role == "AXSecureTextField"
            if tells { tell(window == world.nodes[focus]?.window ? kAXFocusedUIElementChangedNotification : kAXFocusedWindowChangedNotification, focus) }
        }
        wait(held - 0.03)
        finger(false)
    }
    func post(_ name: Notification.Name, _ program: pid_t) {
        FakeNSWorkspace.shared.notificationCenter.post(name: name, object: nil, userInfo: [FakeNSWorkspace.applicationUserInfoKey: FakeNSRunningApplication(program)])
    }
    func up() {
        tap(fieldA, then: fieldA)
        wait(0.3)
    }
    func toFront(_ program: pid_t, _ focus: pid_t) {
        world.focus = focus
        FakeNSWorkspace.shared.frontmostApplication = FakeNSRunningApplication(program)
        post(FakeNSWorkspace.didActivateApplicationNotification, program)
    }
    func close() { auto.isUnlocked = false }
}

@MainActor func comesUp() {
    let s = Stage()
    s.up()
    check(s.keyboard.isVisible, "a tap into a text field brings the keyboard up")
    s.tap(fieldB)
    world.focus = fieldB
    tell(kAXFocusedWindowChangedNotification, windowB)
    check(!s.keyboard.isVisible, "a tap into another window: away at once")
    wait(0.3)
    check(s.keyboard.isVisible && s.keyboard.ups == 2, "and up again for the field there")
    tell(kAXUIElementDestroyedNotification, windowA)
    check(s.keyboard.isVisible, "the first window means nothing any more")
    tell(kAXUIElementDestroyedNotification, windowB)
    check(!s.keyboard.isVisible, "the second one closes: away")
    s.close()
}

@MainActor func windowClosesBeforeTheAnswer() {
    let s = Stage()
    s.up()
    s.tap(fieldA)
    var isFirst = true
    world.during = { call in   // the focus was found in the field, and the answer is on its way
        guard call == kAXFocusedUIElementAttribute, isFirst else { return }
        isFirst = false
        DispatchQueue.main.sync { MainActor.assumeIsolated { tell(kAXUIElementDestroyedNotification, windowA) } }
    }
    wait(0.8)
    check(!isFirst && !s.keyboard.isVisible && s.keyboard.ups == 1, "the window closes just before the answer: the keyboard stays away")
    s.close()
}

@MainActor func windowClosesDuringTheFirstOne() {
    let s = Stage()
    s.tap(fieldA, then: fieldA)
    var looks = 0
    world.during = { call in
        guard call == kAXFocusedUIElementAttribute else { return }
        looks += 1
        if looks == 1 { world.focus = 0 }
    }
    wait(0.8)
    check(s.keyboard.ups == 0, "the field is gone while somebody to listen is arranged: the keyboard does not come up")
    s.close()
}

@MainActor func windowNotCertain() {
    let s = Stage { $0.nodes[fieldA]?.window = 0; $0.nodes[words]?.window = windowB }
    s.tap(fieldA, then: fieldA)
    wait(0.8)
    check(!s.keyboard.isVisible, "a field that names no window does not bring it up")
    s.tap(words, then: editor)
    wait(0.8)
    check(!s.keyboard.isVisible, "nor does one that is said to be in two")
    s.close()
}

@MainActor func notificationsInParts() {
    let s = Stage { $0.agrees = { $0 == kAXUIElementDestroyedNotification } }
    s.up()
    world.agrees = { $0 != kAXUIElementDestroyedNotification }
    wait(2.6)
    check(s.keyboard.isVisible, "nothing happened yet")
    tell(kAXUIElementDestroyedNotification, windowA)
    check(!s.keyboard.isVisible, "what the program agreed to first is still heard after it agreed to the rest")
    s.close()

    let t = Stage { $0.agrees = { _ in false } }
    t.up()
    t.keyboard.land()
    world.focus = fieldB
    wait(2.6)
    check(!t.keyboard.isVisible, "a key held, and nobody tells of the other window: away all the same")
    t.close()
}

/// Up for fieldA, and FN was pressed.
@MainActor func afterFn() -> Stage {
    let s = Stage()
    s.up()
    s.keyboard.fn()
    return s
}
let settled = 0.8   // a first key is looked after 0.3 s later, and once more after 0.2 s when nothing has the focus then

/// FN calls up a program to speak to: `otherApp`, whose window takes the focus.
@MainActor func speaking() {
    var s = Stage()
    s.up()
    s.keyboard.press()
    check(s.keyboard.sent == [fieldA], "without FN a key goes out at once")
    s.keyboard.fn()
    s.toFront(otherApp, otherField)
    check(s.keyboard.isVisible, "FN, and another program comes to the front: the keyboard stays")
    wait(2.6)
    check(s.keyboard.isVisible, "also after the slow look has found the focus there")
    for _ in 0..<5 { s.keyboard.press() }   // Backspace, Paste, a menu, letters: all ask here first
    check(s.keyboard.sent == [fieldA] && !s.keyboard.isVisible, "the other program gets none of 5 keys, and the first sends the keyboard away: \(s.keyboard.sent)")
    s.close()

    s = afterFn()
    for focus in [otherField, 0] as [pid_t] {
        world.focus = focus
        tell(kAXFocusedUIElementChangedNotification, fieldA)
        wait(0.5)
        check(s.keyboard.isVisible, "the focus goes \(focus == 0 ? "nowhere" : "to a window whose program does not come to the front"), and this is told: the keyboard stays")
    }
    s.toFront(otherApp, otherField)
    s.keyboard.fn()
    s.toFront(app, fieldA)
    s.keyboard.press()
    wait(settled)
    check(s.keyboard.isVisible && s.keyboard.ups == 1 && s.keyboard.sent == [fieldA], "FN again, and the focus comes back: still there, and it types")
    s.keyboard.fn()
    s.tap(button)
    wait(0.8)
    check(s.keyboard.isVisible, "a touch elsewhere that leaves the focus in the field")
    s.toFront(otherApp, otherField)
    check(!s.keyboard.isVisible, "after that a program that comes to the front sends it away, as ever")
    s.close()

    s = afterFn()
    world.focus = otherField   // and nobody tells
    s.keyboard.press()
    s.keyboard.fn()
    wait(settled)
    check(s.keyboard.isVisible, "a key, and FN again right after it: the keyboard stays wherever the focus is")
    s.tap(button)
    wait(0.8)
    check(!s.keyboard.isVisible, "a touch outside the keyboard, with the focus elsewhere: away")
    s.close()
}

/// The first key after FN goes out at once and once, wherever the focus is, as from any keyboard. Then the keyboard stays or goes as ever.
@MainActor func firstKeyAfterFn() {
    for (what, change, gets, stays) in [
        ("in the field", {}, fieldA, true),
        ("in another field of the window", { world.focus = editor }, editor, true),
        ("in a password field of the window", { world.nodes[editor]?.role = "AXSecureTextField"; world.focus = editor }, editor, true),
        ("nowhere", { world.focus = 0 }, 0, false),
        ("nowhere for a moment", { world.focus = 0; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { world.focus = fieldA } }, 0, true),
        ("not known, for nobody answers", { world.fails = { _ in .cannotComplete } }, fieldA, true),
        ("not known, for the answer takes too long", { world.during = { call in if call == kAXFocusedUIElementAttribute { Thread.sleep(forTimeInterval: 0.4) } } }, fieldA, true),
        ("in another program's window, and nobody has told of it", { world.focus = otherField }, otherField, false),
        ("there for a moment", { world.focus = otherField; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { world.focus = fieldA } }, otherField, true),
        ("in another window of the same program", { world.focus = fieldB }, fieldB, false),
    ] as [(String, () -> Void, pid_t, Bool)] {
        for key in ["Backspace", "Return"] {
            let s = afterFn()
            change()
            if key == "Backspace" {
                s.keyboard.press()
            } else {
                s.keyboard.land()
                wait(0.12)
                s.keyboard.lift()
            }
            check(s.keyboard.sent == [gets] && s.keyboard.isVisible, "the focus is \(what): \(key) goes there at once, \(s.keyboard.sent)")
            wait(settled)
            check(s.keyboard.sent == [gets] && s.keyboard.isVisible == stays, "... and only once, \(s.keyboard.sent.count); then the keyboard is \(s.keyboard.isVisible ? "still up" : "away")")
            world.during = nil
            s.close()
        }
    }
}

/// A look finds the focus elsewhere while a key still waits for its finger: the key is not lost to that, and the keyboard goes by what a look finds later.
@MainActor func keyStillDown() {
    for (what, tells, held) in [("the program tells of the focus, and the look that follows comes before the lift", true, 0.12), ("a key is held until after its own look", false, 0.6)] {
        for back in [true, false] {
            let s = afterFn()
            world.focus = otherField
            if tells { tell(kAXFocusedUIElementChangedNotification, fieldA); wait(0.08) }
            s.keyboard.land()
            wait(held)
            check(s.keyboard.isVisible && s.keyboard.sent.isEmpty, "\(what): the keyboard waits for the key")
            if back { world.focus = fieldA }
            s.keyboard.lift()
            wait(settled)
            check(s.keyboard.sent == [back ? fieldA : otherField], "... which goes out once, where the cursor is then: \(s.keyboard.sent)")
            check(s.keyboard.isVisible == back, "... and then the keyboard is \(s.keyboard.isVisible ? "still up" : "away")")
            s.close()
        }
    }

    for (what, elsewhere) in [("in another program", otherField), ("in another window of the program", fieldB)] {
        for back in [true, false] {
            let s = afterFn()
            tell(kAXFocusedUIElementChangedNotification, fieldA); wait(0.08)
            s.keyboard.land()
            wait(0.3)   // looks find the field, the first one 0.1 s after the program told
            world.focus = elsewhere
            tell(kAXFocusedUIElementChangedNotification, fieldA)
            wait(0.5)
            check(s.keyboard.isVisible && s.keyboard.sent.isEmpty, "under one Return a look finds the focus in the field, and the next \(what): the keyboard waits for the key")
            if back { world.focus = fieldA }
            s.keyboard.lift()
            wait(settled)
            check(s.keyboard.sent == [back ? fieldA : elsewhere], "... which goes out once, where the cursor is then: \(s.keyboard.sent)")
            check(s.keyboard.isVisible == back, "... and then the keyboard is \(s.keyboard.isVisible ? "still up" : "away")")
            s.close()
        }
    }

    var s = afterFn(), isFirst = true
    world.focus = otherField
    s.keyboard.land()
    world.during = { [s] call in   // found elsewhere, and before that is heard the focus is back and the finger lifts
        guard call == "what is it", isFirst else { return }
        isFirst = false
        DispatchQueue.main.sync { MainActor.assumeIsolated { world.focus = fieldA; s.keyboard.lift() } }
    }
    wait(settled + 0.3)
    check(!isFirst && s.keyboard.sent == [fieldA] && s.keyboard.isVisible, "the finger lifts while the answer is on its way: \(s.keyboard.sent), and a new look decides")
    world.during = nil
    s.close()

    s = afterFn()
    world.focus = otherField
    s.keyboard.press()
    s.keyboard.keyView.isTyping = true
    wait(0.6)
    check(!s.keyboard.isVisible, "Backspace held on, which repeats, keeps nothing up")
    s.close()

    for (what, go) in [("another program comes to the front", { (s: Stage) in s.toFront(otherApp, otherField) }), ("another window of the program", { (_: Stage) in tell(kAXFocusedWindowChangedNotification, windowB) })] as [(String, (Stage) -> Void)] {
        s = afterFn()
        s.keyboard.land()
        go(s)
        s.keyboard.lift()
        check(!s.keyboard.isVisible && s.keyboard.sent.isEmpty, "\(what), and the system tells: the key waits no longer")
        s.close()
    }

    s = afterFn()
    s.keyboard.press()
    wait(settled)
    s.keyboard.land()
    world.focus = otherField
    tell(kAXFocusedUIElementChangedNotification, fieldA)
    wait(0.3)
    check(!s.keyboard.isVisible && s.keyboard.sent == [fieldA], "once the key after FN was out and the focus seen in the field, all is as ever: away, with the next key")
    s.close()
}

/// Another program is known to be in front: no key goes out, and the keyboard goes, as it would have without FN.
@MainActor func noKeyToAnotherProgram() {
    for key in ["Backspace", "Return"] {
        let s = afterFn()
        s.toFront(otherApp, otherField)
        check(s.keyboard.isVisible, "another program comes to the front after FN")
        if key == "Backspace" { s.keyboard.press() } else { s.keyboard.land() }
        check(!s.keyboard.isVisible, "\(key) sends the keyboard away at once")
        s.keyboard.lift()
        wait(settled)
        check(s.keyboard.sent.isEmpty && !s.keyboard.isVisible && s.keyboard.ups == 1, "and does not go out: \(s.keyboard.sent)")
        s.close()
    }
}

/// What a look from before the first key has found is where the focus was while the user spoke.
@MainActor func answerFromBeforeTheKey() {
    for key in ["Backspace", "Return"] {
        let s = afterFn()
        world.focus = otherField
        var isFirst = true
        world.during = { call in   // found in the window to speak to, and before that is heard the focus is back and the first key lands
            guard call == "what is it", isFirst else { return }
            isFirst = false
            DispatchQueue.main.sync { MainActor.assumeIsolated { world.focus = fieldA; if key == "Return" { s.keyboard.land() } else { s.keyboard.press() } } }
        }
        tell(kAXFocusedUIElementChangedNotification, fieldA)
        wait(0.25)
        s.keyboard.lift()
        wait(settled)
        check(!isFirst && s.keyboard.sent == [fieldA] && s.keyboard.isVisible, "an answer from before \(key), the first key, neither loses it nor sends the keyboard away: \(s.keyboard.sent)")
        world.during = nil
        s.close()
    }
}

/// The program in front tells that the focus has moved: soon after a tap the keyboard comes up for whatever field has it, and goes by that one.
@MainActor func theFocusMoves() {
    func moved(_ focus: pid_t) {
        world.focus = focus
        tell(kAXFocusedUIElementChangedNotification, focus)
        wait(0.3)
    }
    var s = Stage()
    world.fails = { _ in .cannotComplete }
    s.tap(fieldA)
    wait(0.7)
    check(!s.keyboard.isVisible, "a program that is stuck does not say what has the focus")
    world.fails = { _ in nil }
    moved(fieldA)
    check(s.keyboard.isVisible && s.keyboard.ups == 1, "then it tells of the field: the keyboard comes up")
    s.close()

    s = Stage { $0.nodes[editor]?.role = "AXSecureTextField" }
    s.tap(fieldA)
    moved(editor)
    check(s.keyboard.isVisible && s.keyboard.isForPassword, "another field than the one under the finger gets the focus: up for that one, which is for a password")
    tell(kAXUIElementDestroyedNotification, windowA)
    check(!s.keyboard.isVisible, "and away with its window")
    s.close()

    s = Stage()
    moved(fieldA)
    check(!s.keyboard.isVisible, "nobody has tapped: it stays away")
    s.tap(button)
    wait(2.6)
    moved(editor)
    check(!s.keyboard.isVisible, "nor does it come up more than 2.5 s after a tap")
    s.close()
}

/// Where a password is typed or asked for, FN keeps nothing; and nothing is left of it once the keyboard was put away.
@MainActor func speakingEnds() {
    var s = Stage { $0.nodes[fieldA]?.role = "AXSecureTextField" }
    s.up()
    s.keyboard.fn()
    check(s.keyboard.isVisible, "up for a password field, and FN")
    s.keyboard.press()
    check(s.keyboard.sent == [fieldA], "a key goes out at once")
    s.keyboard.fn()
    s.post(FakeNSWorkspace.didActivateApplicationNotification, otherApp)
    check(!s.keyboard.isVisible, "another program: away at once")
    s.close()

    s = Stage()
    s.up()
    world.asksForPassword = true
    s.keyboard.fn()
    s.post(FakeNSWorkspace.didActivateApplicationNotification, otherApp)
    check(!s.keyboard.isVisible, "the same with secure input on")
    s.close()

    s = afterFn()
    world.focus = otherField
    world.asksForPassword = true
    wait(2.6)
    check(!s.keyboard.isVisible, "secure input comes on while the keyboard is kept: away with the next look")
    s.close()

    for (what, stop) in [("the window closes", { (_: Stage) in tell(kAXUIElementDestroyedNotification, windowA) }), ("put away by hand", { (s: Stage) in s.keyboard.hide() }),
                         ("locked", { (s: Stage) in s.auto.isUnlocked = false; s.auto.isUnlocked = true })] as [(String, (Stage) -> Void)] {
        s = afterFn()
        s.keyboard.land()
        stop(s)
        s.keyboard.lift()
        check(!s.keyboard.isVisible && s.keyboard.sent.isEmpty, "\(what) after FN, with a finger on Return: away, and it does not go out")
        s.up()
        s.keyboard.press()
        check(s.keyboard.isVisible && s.keyboard.sent == [fieldA], "the next field: a key goes out, and that one alone")
        s.post(FakeNSWorkspace.didActivateApplicationNotification, otherApp)
        check(!s.keyboard.isVisible, "and another program sends it away")
        s.close()
    }
}

func error(_ code: AXError) -> AnyObject {   // in the place of an answer
    var code = code
    return AXValueCreate(.axError, &code)!
}

/// Brought up by hand it stays, whatever has the focus, but a password it has to know, also when it is not to come up by itself.
@MainActor func byHand() {
    for isOn in [true, false] {
        FakeUserDefaults.standard.set(isOn, forKey: "KbdAutoShow")
        let s = Stage { $0.nodes[editor]?.role = "AXSecureTextField"; $0.focus = fieldA }, how = "by hand, \(isOn ? "" : "never by itself, ")"
        func knows(_ isPassword: Bool, _ what: String) {
            wait(0.1)
            check(s.keyboard.isVisible && s.keyboard.isForPassword == isPassword, "\(how)\(what): up, and for a password: \(isPassword)")
        }
        s.keyboard.show(); knows(false, "in an ordinary field")
        for (focus, isPassword) in [(editor, true), (fieldA, false), (editor, true), (0, false), (editor, true)] as [(pid_t, Bool)] {
            let moves = s.keyboard.moves
            world.focus = focus; tell(kAXFocusedUIElementChangedNotification, focus); knows(isPassword, "the focus moves to \(focus)")
            check(s.keyboard.moves > moves, "\(how)the focus moves to \(focus), and the keyboard does not hear of it")
        }
        world.fails = { _ in .cannotComplete }; tell(kAXFocusedUIElementChangedNotification, editor); knows(true, "nobody answers")
        world.fails = { _ in nil }; let moves = s.keyboard.moves; s.toFront(otherApp, otherField); knows(false, "another program"); check(s.keyboard.moves > moves, "\(how)another program, and the keyboard does not hear of it")
        s.toFront(app, editor); knows(true, "and back")
        tell(kAXUIElementDestroyedNotification, windowA); s.post(FakeNSWorkspace.didTerminateApplicationNotification, app); knows(true, "windows and programs that go")
        s.keyboard.hide(); check(!s.keyboard.isForPassword, "\(how)put away")
        s.keyboard.show(); knows(true, "brought up in a password field")
        s.keyboard.hide()
        s.close()
    }
    FakeUserDefaults.standard.removeObject(forKey: "KbdAutoShow")
}

/// The program told the one that listens to it as a whole nothing, for it was still starting, and only the one that came with the keyboard: also when the focus stays
/// in the window the keyboard's row of 「@#」 goes, and nothing else happens.
@MainActor func focusMovesInTheWindow() {
    var asked = 0
    let s = Stage { $0.agrees = { name in if name == kAXFocusedUIElementChangedNotification { asked += 1 }; return name != kAXFocusedUIElementChangedNotification || asked > 2 } }
    s.up()
    check(s.keyboard.isVisible && asked == 3, "refused when the program came to the front and with the tap, taken with the keyboard: \(asked)")
    for (name, focus) in [(kAXFocusedUIElementChangedNotification, editor), (kAXFocusedUIElementChangedNotification, fieldA), (kAXFocusedWindowChangedNotification, windowA)] as [(String, pid_t)] {
        let moves = s.keyboard.moves
        if focus != windowA { world.focus = focus }
        for observer in world.observers.suffix(1) { for one in observer.wanted where one.name == name { observer.callback(observer, element(focus), name as CFString, one.refcon) } }
        check(s.keyboard.moves == moves + 1, "\(name) to \(focus): the keyboard hears of it \(s.keyboard.moves - moves) times")
        wait(0.6)
        check(s.keyboard.isVisible && s.keyboard.ups == 1, "\(name) to \(focus): up as before, \(s.keyboard.ups) times")
    }
    s.close()
}

/// A field's subrole may be all that tells of a password, and it cannot be read.
@MainActor func kindNotSaid() {
    func looks() -> Int { world.calls.filter { $0 == kAXSubroleAttribute }.count }
    func another(_ pid: pid_t, _ then: AnyObject) -> Stage {   // a page's fields are in a process of their own
        let s = Stage { $0.nodes[fieldA]?.program = pid; $0.subrole = error(.failure) }
        world.during = { call in if call == "what is it", world.hit != 0 { world.subrole = then } }
        s.up()
        return s
    }
    var s = another(300_000, "AXSecureTextField" as NSString)
    check(s.keyboard.isForPassword && looks() == 1, "at first its kind cannot be read, then it is a password: \(looks()) more looks")
    s.close()
    s = another(300_001, "" as NSString)
    check(s.keyboard.isVisible && !s.keyboard.isForPassword && looks() == 1, "at first its kind cannot be read, then it is an ordinary one: \(looks()) more looks")
    s.close()
    s = another(300_002, error(.noValue))
    check(s.keyboard.isVisible && !s.keyboard.isForPassword && looks() == 1, "... then it has none: \(looks()) more looks")
    s.close()
    s = another(300_003, error(.failure))
    var late = 0.3
    while !s.keyboard.isVisible && late < 1.5 { wait(0.02); late += 0.02 }
    check(s.keyboard.isVisible && !s.keyboard.isForPassword && late < 0.7, String(format: "its kind can never be read: an ordinary field, after %.2f s", late))
    for _ in 0..<6 { tell(kAXFocusedUIElementChangedNotification, fieldA); wait(0.25) }
    let most = looks()
    for _ in 0..<3 { tell(kAXFocusedUIElementChangedNotification, fieldA); wait(0.25) }
    check(s.keyboard.isVisible && most < 4 && looks() == most, "that program is not waited for any more: \(most) more looks, then \(looks())")
    s.close()
    s = another(300_004, "AXSecureTextField" as NSString)
    check(s.keyboard.isForPassword, "another one is")
    s.close()
}

/// What the keyboard is told and can ask: is this a password field, and what has the focus.
@MainActor func whereTheFocusIs() {
    let s = Stage { $0.nodes[editor]?.role = "AXSecureTextField" }
    s.up()
    check(!s.keyboard.isForPassword, "up for an ordinary field")
    for (focus, isPassword) in [(editor, true), (fieldA, false), (editor, true)] as [(pid_t, Bool)] {
        world.focus = focus
        tell(kAXFocusedUIElementChangedNotification, focus)
        wait(0.3)
        check(s.keyboard.isVisible && s.keyboard.isForPassword == isPassword, "the focus moves on to \(isPassword ? "a password" : "an ordinary") field, and the keyboard knows")
    }
    func asked() -> (focus: pid_t, maySwitch: Bool)? {
        var found: (focus: pid_t, maySwitch: Bool)?
        s.keyboard.askFocus?({ focus, maySwitch in found = (focus.map { number($0 as! AXUIElement) } ?? 0, maySwitch) })
        let end = CACurrentMediaTime() + 1
        while found == nil && CACurrentMediaTime() < end { wait(0.02) }
        return found
    }
    for (what, set, focus, maySwitch) in [
        ("an ordinary field", { world.focus = fieldA }, fieldA, true), ("a password field", { world.focus = editor }, editor, false),
        ("another program's field", { world.focus = otherField }, otherField, true), ("nothing", { world.focus = 0 }, 0, true),
        ("a field that does not say what it is", { world.focus = fieldA; world.nodes[fieldA]?.isReady = false }, fieldA, false),
        ("a field, but nobody answers", { world.nodes[fieldA]?.isReady = true; world.fails = { _ in .cannotComplete } }, 0, false),
        ("a field, but nobody has such an answer", { world.fails = { _ in .attributeUnsupported } }, 0, false),
        ("a field, but nobody knows the question", { world.fails = { _ in .notImplemented } }, 0, false),
        ("nothing, but the program cannot say so", { world.focus = 0; world.fails = { $0 == 0 ? nil : .notImplemented } }, 0, false),
        ("nothing, says the program, and only the system cannot say", { world.fails = { $0 == 0 ? .attributeUnsupported : nil } }, 0, true),
        ("a field without a subrole", { world.focus = fieldA; world.fails = { _ in nil }; world.subrole = error(.noValue) }, fieldA, true),
        ("a field that knows no subroles", { world.subrole = error(.attributeUnsupported) }, fieldA, true),
        ("a field with an empty subrole", { world.subrole = NSNull() }, fieldA, true),
        ("a field whose subrole cannot be read", { world.subrole = error(.failure) }, fieldA, true),
        ("a field whose subrole does not come in time", { world.subrole = error(.cannotComplete) }, fieldA, true),
        ("a field that is for a password by its subrole", { world.subrole = "AXSecureTextField" as NSString }, fieldA, false),
        ("a field, but the answer takes too long", { world.subrole = "" as NSString; world.during = { call in if call == kAXFocusedUIElementAttribute { Thread.sleep(forTimeInterval: 0.35) } } }, fieldA, false),
        ("a field, but nobody may be asked", { world.during = nil; world.isTrusted = false }, 0, true),
    ] as [(String, () -> Void, pid_t, Bool)] {
        set()
        let found = asked()
        check(found?.focus == focus && found?.maySwitch == maySwitch, "asked what has the focus, \(what): \(String(describing: found))")
    }
    world.isTrusted = true
    s.keyboard.hide()
    check(!s.keyboard.isForPassword, "put away, it is for no password any more")
    world.focus = editor
    s.auto.isUnlocked = false
    let locked = asked()
    check(locked?.focus == 0 && locked?.maySwitch == true, "nobody is asked while the screen is locked")
    s.close()
}

@MainActor func electron() {
    func asked(_ program: pid_t = app) -> Int { world.calls.filter { $0 == "show all \(program)" }.count }
    let s = Stage { $0.showsAll = false }
    world.focus = page
    s.tap(pageView)
    wait(0.8)
    check(!s.keyboard.isVisible, "the page as a whole is no text field")
    let refused = asked()
    check(refused >= 1, "the program is asked to show what is in it")
    world.showsAll = true
    s.tap(pageView)
    wait(0.8)
    check(asked() == refused + 1, "refused, it is asked again at the next tap")
    s.tap(pageView)
    wait(0.8)
    check(asked() == refused + 1 && !s.keyboard.isVisible, "once it has agreed, never again")
    s.tap(words, then: editor)
    wait(0.3)
    check(s.keyboard.isVisible, "now a tap into the editor brings the keyboard up")
    s.keyboard.hide()
    world.spot = (0.1, 0.1)
    s.tap(page)
    wait(0.8)
    check(!s.keyboard.isVisible, "a tap beside it does not, though it still has the focus")
    s.tap(button)
    wait(0.8)
    check(!s.keyboard.isVisible, "nor does a button")
    s.post(FakeNSWorkspace.didActivateApplicationNotification, otherApp)
    wait(0.1)
    check(asked(otherApp) == 1, "a program that comes to the front is asked before the first tap")
    s.post(FakeNSWorkspace.didTerminateApplicationNotification, otherApp)
    s.post(FakeNSWorkspace.didActivateApplicationNotification, otherApp)
    wait(0.1)
    check(asked(otherApp) == 2, "and again after it was started anew")
    s.close()
}

@MainActor func permission() {
    func title(_ s: Stage) -> String {
        let menu = NSMenu()
        s.auto.add(to: menu)
        return menu.items.first?.title ?? ""
    }
    let s = Stage { $0.isTrusted = false; $0.mayListen = false }
    check(world.handler == nil && title(s).contains("辅助功能"), "without Accessibility the menu says so")
    world.isTrusted = true
    s.keyboard.keyView.isTyping = true
    s.post(FakeNSWorkspace.didActivateApplicationNotification, app)
    check(FakeNSApp.quits == 0, "given now, but a key is held: not yet")
    s.keyboard.keyView.isTyping = false
    s.auto.isUnlocked = false
    check(FakeNSApp.quits == 0, "nor while the screen is locked")
    s.auto.isUnlocked = true
    check(FakeNSApp.quits == 1, "then the program ends, to be started again")
    s.post(FakeNSWorkspace.didActivateApplicationNotification, app)
    check(FakeNSApp.quits == 1, "only once")
    s.close()

    let t = Stage { $0.mayListen = false }
    check(FakeNSApp.quits == 1 && title(t).contains("输入监控"), "still refused after the new start: it is up to the user")
    world.mayListen = true
    t.post(FakeNSWorkspace.didActivateApplicationNotification, app)
    check(world.handler != nil && FakeNSApp.quits == 1, "allowed: it listens")
    t.close()
}

@MainActor func nothingMoreIsAsked() {
    for (what, stop) in [("hidden by hand", { (s: Stage) in s.keyboard.hide() }), ("locked", { (s: Stage) in s.auto.isUnlocked = false })] {
        let s = Stage { $0.showsAll = false }   // so that the program would still be asked for that
        let gate = DispatchSemaphore(value: 0)
        world.during = { call in if call == "what is it" { gate.wait() } }
        s.tap(pageView)
        let before = world.calls.count
        stop(s)
        world.during = nil
        gate.signal()
        wait(0.6)
        check(world.calls.last == "what is it" && world.calls.count == before, "\(what) while a program takes its time: it is asked nothing more")
        s.close()

        let t = afterFn()
        world.during = { call in if call == kAXFocusedUIElementAttribute { gate.wait() } }
        t.keyboard.press()
        wait(0.45)
        let then = world.calls.count
        stop(t)
        world.during = nil
        gate.signal()
        wait(0.1)
        check(world.calls.last == kAXFocusedUIElementAttribute && world.calls.count == then, "the same with the look after the first key after FN")
        t.close()
    }
}

/// Dark, locked, or somebody else's session is in front: nobody is asked anything again and again. Afterwards once, and on if there is still something to wait for.
@MainActor func atRest() {
    let dark = { (s: Stage) in s.post(FakeNSWorkspace.screensDidSleepNotification, app) }, light = { (s: Stage) in s.post(FakeNSWorkspace.screensDidWakeNotification, app) }
    let locked = { (s: Stage) in s.auto.isUnlocked = false }, unlocked = { (s: Stage) in s.auto.isUnlocked = true }
    for (what, byHand, rests, halfWay, goesOn) in [("dark", true, dark, nil, light), ("dark, up by itself", false, dark, nil, light), ("locked or in the background", true, locked, nil, unlocked),
                                                   ("dark and locked, and first it is light", true, { dark($0); locked($0) }, light, unlocked), ("... first unlocked", true, { locked($0); dark($0) }, unlocked, light)]
        as [(String, Bool, (Stage) -> Void, ((Stage) -> Void)?, (Stage) -> Void)] {
        let s = Stage { $0.nodes[editor]?.role = "AXSecureTextField"; $0.focus = editor }
        if byHand { s.keyboard.show() } else { s.tap(editor, then: editor) }
        wait(0.4)
        check(s.keyboard.isVisible && s.keyboard.isForPassword && !s.keyboard.nine.isAtRest, "\(what): up for a password")
        tell(kAXFocusedUIElementChangedNotification, editor)   // its answer is still to come
        rests(s); wait(0.2)
        halfWay?(s); wait(0.2)   // unlocked it listens again, and asks once
        let asked = world.calls.count
        wait(2.2)
        check(world.calls.count == asked && s.keyboard.nine.isAtRest, "\(what): \(world.calls.count - asked) questions meanwhile")
        goesOn(s); wait(0.3)
        check(world.calls.count > asked && !s.keyboard.nine.isAtRest && s.keyboard.isForPassword, "\(what): afterwards it looks at once")
        world.focus = fieldA; wait(2.2)   // and nobody tells
        check(s.keyboard.isVisible && !s.keyboard.isForPassword, "\(what): and again and again")
        s.close()
    }
}

/// Where the focus is and how the keyboard is there, by what comes next, by the first tap after that. In a password's field the touch screen tells us nothing.
/// L1 to L6 across A to E, and the same without the program telling of its focus; every cell says how often it was looked at.
@MainActor func firstTap(_ part: Int) {
    let password = page, second = pageView, dark = FakeNSWorkspace.screensDidSleepNotification, light = FakeNSWorkspace.screensDidWakeNotification
    enum Before: String, CaseIterable { case text = "in a text field", password = "in a password's field", byHand = "there, up by hand", putAway = "there, put away by hand" }
    let between: [(String, locks: Bool, (Stage) -> Void)] = [
        ("nothing", false, { _ in }),
        ("lock, unlock", true, { $0.auto.isUnlocked = false; wait(0.1); $0.auto.isUnlocked = true }),
        ("dark, light", false, { $0.post(dark, app); wait(0.1); $0.post(light, app) }),
        ("dark, lock, light, unlock", true, { $0.post(dark, app); $0.auto.isUnlocked = false; wait(0.1); $0.post(light, app); $0.auto.isUnlocked = true }),
        ("dark, lock, unlock, light", true, { $0.post(dark, app); $0.auto.isUnlocked = false; wait(0.1); $0.auto.isUnlocked = true; $0.post(light, app) }),
        ("off and on in the menu", true, { FakeUserDefaults.standard.set(false, forKey: "KbdAutoShow"); $0.auto.isUnlocked = true; wait(0.1); FakeUserDefaults.standard.set(true, forKey: "KbdAutoShow"); $0.auto.isUnlocked = true }),
    ]
    let taps: [(String, pid_t)] = [("a text field", fieldA), ("one in another window", fieldB), ("the same field", 0), ("the other password's field", second), ("a button, and the focus is gone", -1)]
    for (column, before) in Before.allCases.enumerated() where column == (part - 1) / 2 {
        for (row, next) in between.enumerated() where row % 2 == (part - 1) % 2 {
            for (kind, tap) in taps.enumerated() {
                for tells in [true, false] {
                    let s = Stage { w in for one in [password, second] { w.nodes[one] = Node(role: "AXSecureTextField", parent: windowA, window: windowA) } }
                    let start = before == .text ? editor : password
                    if before == .byHand { s.keyboard.show() }
                    s.touch(start, then: start, tells: tells || before == .byHand)   // up by hand it only hears of a password from the program
                    wait(0.75)
                    if before == .putAway { s.keyboard.hide() }
                    let name = "\(before.rawValue); \(next.0); \(tap.0)\(tells ? "" : ", and nobody tells")", cell = "L\(row + 1)\(["A", "B", "C", "D", "E"][kind])\(column + 1)"
                    check(s.keyboard.isVisible == (before != .putAway) && s.keyboard.isForPassword == (before == .password || before == .byHand), "\(name): so it begins")
                    next.2(s)
                    wait(0.15)
                    let stays = before == .byHand || !next.locks && before != .putAway || ((before == .text || before == .password) && [1, 3, 4].contains(row))
                    check(s.keyboard.isVisible == stays, "\(name): \(stays ? "still up" : "down")")
                    let on = tap.1 == 0 ? start : tap.1 == -1 ? button : tap.1, focus = tap.1 == 0 ? start : tap.1 == -1 ? 0 : tap.1
                    let away = before == .putAway && !next.locks && [password, second].contains(focus) && !(focus == second && tells)   // it was put away for this
                    s.touch(on, then: focus, tells: tells)
                    wait(stays && (!tells || focus == 0) ? 3 : 0.8)
                    let up = focus == 0 ? before == .byHand : !away
                    check(s.keyboard.isVisible == up, "\(name): \(up ? "up" : "not up")")
                    check(!up || s.keyboard.isForPassword == (world.nodes[focus]?.role == "AXSecureTextField"), "\(name): for \(focus == password || focus == second ? "a password" : "no password")")
                    print("hit \(cell)")
                    s.close()
                }
            }
        }
    }
}

/// The real tablet sends no global mouse event. Only the session's aggregate count advances.
@MainActor func passwordTaps() {
    func secure(_ w: World) {
        w.nodes[editor]?.role = "AXSecureTextField"
        w.focus = editor
        w.asksForPassword = true
    }
    let s = Stage(secure)
    wait(0.29)
    check(!s.keyboard.isVisible && (2...5).contains(world.polls), "T19: hidden secure field watches without opening")
    for type in [CGEventType.keyDown, .keyUp, .flagsChanged, CGEventType(rawValue: 14)!, .mouseMoved, .leftMouseDragged, .scrollWheel] {
        world.events(2, type); wait(0.16)
        check(!s.keyboard.isVisible, "T19: key, system button or mouse \(type.rawValue) cannot open")
    }
    world.events(); wait(0.4)
    check(s.keyboard.isVisible && s.keyboard.secretAtShow, "T19: tap in auto-focused password shows letters first")
    let visible = world.polls
    s.keyboard.press(); world.events(2, .keyDown); wait(0.3)
    check(world.polls == visible, "T19: own keyboard does not poll")
    s.keyboard.hide(); wait(0.05)
    tell(kAXFocusedUIElementChangedNotification, editor)
    world.events(); wait(0.35)
    check(!s.keyboard.isVisible, "T19: put away by hand stays down for the same password")
    world.focus = fieldA; world.asksForPassword = false
    tell(kAXFocusedUIElementChangedNotification, fieldA)
    wait(0.2); world.events(); wait(0.38)
    check(s.keyboard.isVisible && !s.keyboard.isForPassword, "T19: late counter after secure input ends still reaches the ordinary field")
    s.close()

    let back = Stage { $0.nodes[editor]?.role = "AXSecureTextField" }
    back.touch(editor, then: editor); wait(0.75)
    check(back.keyboard.isVisible && back.keyboard.isForPassword, "T19: automatically up before lock")
    back.auto.isUnlocked = false; wait(0.15)
    back.auto.isUnlocked = true; wait(0.32)
    check(back.keyboard.isVisible && back.keyboard.ups == 2 && back.keyboard.secretAtShow, "T19: unlock restores the password keyboard in letters")
    back.touch(fieldA, then: fieldA); wait(0.55)
    check(back.keyboard.isVisible && !back.keyboard.isForPassword, "T19: first ordinary tap after unlocking")
    back.close()

    for cancel in [false, true] {
        let prior = Stage()
        prior.up(); prior.auto.isUnlocked = false
        secure(world)
        prior.auto.isUnlocked = true; wait(0.25)
        check(!prior.keyboard.isVisible, "T19: ordinary before lock does not auto-open a password")
        if cancel { prior.keyboard.hide() }
        world.focus = fieldA; world.asksForPassword = false
        tell(kAXFocusedUIElementChangedNotification, fieldA); wait(0.38)
        check(prior.keyboard.isVisible != cancel, "T19: later ordinary focus recovery unless dismissed \(cancel)")
        prior.close()
    }
    let hidden = Stage(secure)
    hidden.auto.isUnlocked = false
    let locked = world.polls
    world.events(); wait(0.32)
    check(world.polls == locked && !hidden.keyboard.isVisible, "T19: no reads while locked")
    hidden.post(FakeNSWorkspace.screensDidSleepNotification, app)
    hidden.auto.isUnlocked = true; wait(0.3)
    check(world.polls == locked, "T19: no reads after unlock while dark")
    hidden.post(FakeNSWorkspace.screensDidWakeNotification, app); wait(0.28)
    check(world.polls > locked && !hidden.keyboard.isVisible, "T19: wake discards lock input and resumes")
    world.events(1); wait(0.16); world.events(1); wait(0.35)
    check(hidden.keyboard.isVisible && hidden.keyboard.secretAtShow, "T19: tap back into same password after unlocking")
    hidden.close()

    let rejected = Stage(secure)
    world.keys = WujiKeyboardReal; world.events(); wait(0.28)
    check(!rejected.keyboard.isVisible, "T19: counter does not override a hardware keyboard")
    world.keys = WujiKeyboardNone; world.focus = button; world.events(); wait(0.75)
    check(!rejected.keyboard.isVisible, "T19: counter does not turn a button into a field")
    rejected.close()

    let exiting = Stage(secure)
    wait(0.24); world.asksForPassword = false; world.focus = fieldA
    tell(kAXFocusedUIElementChangedNotification, fieldA); wait(0.05)
    exiting.auto.isUnlocked = false
    let atLock = world.polls
    world.events(); wait(0.35)
    check(world.polls == atLock && !exiting.keyboard.isVisible, "T19: lock cancels delayed counter read")
    exiting.close()

    let dark = Stage(secure)
    dark.post(FakeNSWorkspace.screensDidSleepNotification, app)
    let asleep = world.polls
    world.events(); wait(0.32)
    check(world.polls == asleep && !dark.keyboard.isVisible, "T19: no reads in display sleep")
    dark.post(FakeNSWorkspace.screensDidWakeNotification, app); wait(0.2)
    world.mayListen = false
    let denied = world.polls
    world.events(); wait(0.32)
    check(world.polls == denied && !dark.keyboard.isVisible, "T19: revoked permission stops reads")
    dark.close()

    let other = Stage()
    wait(0.3)
    check(world.polls == 0, "T19: ordinary fields never start polling")
    world.nodes[otherField]?.role = "AXSecureTextField"
    world.asksForPassword = true; other.toFront(otherApp, otherField); wait(0.25)
    check(world.polls > 0 && !other.keyboard.isVisible, "T19: front application change starts with fresh counts")
    world.asksForPassword = false; world.focus = 0
    tell(kAXFocusedUIElementChangedNotification, button); wait(0.44)
    let ended = world.polls
    world.events(); wait(0.28)
    check(world.polls == ended && !other.keyboard.isVisible, "T19: secure input ended, polling stopped")
    other.close()
    let off = Stage { secure($0); $0.mayListen = false }
    world.events(); wait(0.31)
    check(world.polls == 0 && !off.keyboard.isVisible, "T19: no permission, no polling")
    off.close()
}

// onAsked runs while isVisible is still false. A slow accessibility setup must not
// take the password question's 0.3 s budget on a manual first show.
@MainActor func firstPasswordQuestion() {
    FakeUserDefaults.standard.set(false, forKey: "KbdAutoShow")
    let s = Stage { $0.nodes[editor]?.role = "AXSecureTextField"; $0.focus = editor }
    let gate = DispatchSemaphore(value: 0), preparing = DispatchSemaphore(value: 0)
    world.during = { call in
        if call.hasPrefix("show all ") { preparing.signal(); _ = gate.wait(timeout: .now() + 1) }
    }
    s.keyboard.show()
    check(preparing.wait(timeout: .now() + 0.25) == .success, "T10B: manual preparation in flight")
    wait(0.08)
    check(s.keyboard.isForPassword && !world.asksForPassword, "T10B: manual AX-only password checked before preparation completes")
    gate.signal(); wait(0.08); world.during = nil
    s.keyboard.hide(); s.close()
    FakeUserDefaults.standard.removeObject(forKey: "KbdAutoShow")
}

@MainActor func busyWake() {
    let s = Stage { $0.nodes[editor]?.role = "AXSecureTextField" }
    s.up()
    let gate = DispatchSemaphore(value: 0), busy = DispatchSemaphore(value: 0)
    world.during = { call in if call == "hit" { busy.signal(); _ = gate.wait(timeout: .now() + 1) } }
    world.handler?(true, 1, CACurrentMediaTime())
    check(busy.wait(timeout: .now() + 0.25) == .success && s.keyboard.isVisible, "T10B: field lookup in flight at sleep")
    s.post(FakeNSWorkspace.screensDidSleepNotification, app)
    world.focus = editor
    s.post(FakeNSWorkspace.screensDidWakeNotification, app)
    gate.signal(); wait(0.15); world.during = nil
    check(s.keyboard.isForPassword && !world.asksForPassword, "T10B: busy wake still checks the AX-only password")
    s.close()
}

@MainActor func duplicateFocusNotifications() {
    let s = Stage()
    s.up()
    world.focus = editor
    for (name, about) in [(kAXFocusedUIElementChangedNotification, editor), (kAXFocusedWindowChangedNotification, windowA)] {
        let moves = s.keyboard.moves
        let links = world.observers.flatMap { o in o.wanted.filter { $0.name == name }.map { (o, $0.refcon) } }
        check(links.count == 2, "T10B: both observers subscribed to \(name)")
        // Deliver the field observer first. A new key can already be held for this focus.
        for (o, ref) in links.reversed() { o.callback(o, element(about), name as CFString, ref) }
        check(s.keyboard.moves == moves + 1, "T10B: only one invalidation for \(name)")
        wait(0.15)
        let before = s.keyboard.moves
        for (o, ref) in links { o.callback(o, element(about), name as CFString, ref) }
        check(s.keyboard.moves == before + 1, "T10B: program first also invalidates once for \(name)")
        wait(0.15)
    }
    // The front application can change before its activation notification arrives.
    let previous = s.keyboard.moves
    FakeNSWorkspace.shared.frontmostApplication = FakeNSRunningApplication(otherApp)
    for o in world.observers where o.wanted.contains(where: { $0.name == kAXFocusedUIElementChangedNotification && $0.refcon == nil }) {
        o.callback(o, element(otherField), kAXFocusedUIElementChangedNotification as CFString, nil)
    }
    check(s.keyboard.moves == previous + 1, "T10B: keep program notification if the holder belongs to the old app")
    wait(0.15); s.close()
    let t = Stage()
    world.agrees = { $0 != kAXFocusedUIElementChangedNotification }
    t.up()
    let moves = t.keyboard.moves
    world.focus = editor
    tell(kAXFocusedUIElementChangedNotification, editor)
    check(t.keyboard.moves == moves + 1, "T10B: keep program notification when field observation was refused")
    wait(0.15); t.close()
}

@MainActor func stalePasswordAnswer() {
    let s = Stage { $0.nodes[editor]?.role = "AXSecureTextField"; $0.focus = fieldA }
    s.keyboard.show(); wait(0.15)
    let gate = DispatchSemaphore(value: 0), asked = DispatchSemaphore(value: 0)
    world.during = { call in
        if call == "what is it" { asked.signal(); _ = gate.wait(timeout: .now() + 1) }
    }
    world.focus = editor; tell(kAXFocusedUIElementChangedNotification, editor); wait(0.03)
    check(asked.wait(timeout: .now() + 0.2) == .success, "T5: password question in flight")
    let n = s.keyboard.moves
    world.focus = fieldA; tell(kAXFocusedUIElementChangedNotification, fieldA)
    check(s.keyboard.moves > n, "T5: focus invalidated before returning from notification")
    gate.signal(); wait(0.04)
    check(asked.wait(timeout: .now() + 0.2) == .success && !s.keyboard.isForPassword, "T5: old AX answer cannot cover new field")
    gate.signal(); wait(0.1); world.during = nil
    check(!s.keyboard.isForPassword, "T5: current AX answer accepted")
    s.close()
}

@MainActor func aProgramThatHasJustStarted() {
    let s = Stage { $0.nodes[fieldA]?.isReady = false }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { world.nodes[fieldA]?.isReady = true }
    s.tap(fieldA, then: fieldA)
    wait(0.8)
    check(s.keyboard.isVisible, "a field that does not know yet what it is gets a second question")
    check(world.calls.filter { $0 == "hit" }.count == 1, "but the place is looked at once")
    s.close()
}

@main
struct AutoKeyboardTest {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        MainActor.assumeIsolated {
            _ = NSApplication.shared
            if let part = CommandLine.arguments.dropFirst().first.flatMap({ Int($0) }) { return firstTap(part) }   // 1 to 8: these take long, side by side
            passwordTaps()
            if CommandLine.arguments.contains("t19") { return }
            firstPasswordQuestion()
            busyWake()
            duplicateFocusNotifications()
            if CommandLine.arguments.contains("t10b") { return }
            stalePasswordAnswer()
            if CommandLine.arguments.contains("focus") { return }
            comesUp()
            windowClosesBeforeTheAnswer()
            windowClosesDuringTheFirstOne()
            windowNotCertain()
            notificationsInParts()
            speaking()
            firstKeyAfterFn()
            keyStillDown()
            noKeyToAnotherProgram()
            answerFromBeforeTheKey()
            theFocusMoves()
            speakingEnds()
            whereTheFocusIs()
            byHand()
            focusMovesInTheWindow()
            kindNotSaid()
            electron()
            permission()
            nothingMoreIsAsked()
            atRest()
            aProgramThatHasJustStarted()
        }
        print("\(failures == 0 ? "PASS" : "FAIL"): auto_keyboard_test, \(checks) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
