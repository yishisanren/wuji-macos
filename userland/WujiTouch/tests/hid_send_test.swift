// SPDX-License-Identifier: BSD-2-Clause-Patent
// Clicks the production key view and checks the HID report bytes it produces.
// The reports go to an array: no virtual keyboard, no visible window.

import AppKit

func check(_ cond: Bool, _ msg: String, line: UInt = #line) {
    if !cond {
        fputs("FAIL [line \(line)]: \(msg)\n", stderr)
        exit(1)
    }
}

final class FakeDevice: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [(time: Double, bytes: [UInt8])] = []
    private var failures = 0

    func open() -> OPDTouchBridge.Transport? {
        { [self] bytes in
            lock.withLock {
                if failures > 0 { failures -= 1; return kIOReturnNotReady }
                log.append((CACurrentMediaTime(), bytes))
                return kIOReturnSuccess
            }
        }
    }
    func failNext(_ n: Int) { lock.withLock { failures = n } }
    var count: Int { lock.withLock { log.count } }
    func take() -> [[UInt8]] { takeTimed().map { $0.bytes } }
    func takeTimed() -> [(time: Double, bytes: [UInt8])] { lock.withLock { defer { log = [] }; return log } }
}

let noKeys: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 0]
let fnDown: [UInt8] = [3, 1], fnUp: [UInt8] = [3, 0]
func press(_ mods: UInt8, _ key: UInt8) -> [UInt8] { [1, mods, 0, key, 0, 0, 0, 0, 0] }
func hex(_ reports: [[UInt8]]) -> String {
    reports.map { $0.map { String(format: "%02x", $0) }.joined(separator: " ") }.joined(separator: " | ")
}

@MainActor func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

func click(_ type: NSEvent.EventType, _ place: NSPoint) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}

/// A finger on the glass, as AppKit would tell of it.
final class FakeTouch: NSTouch, @unchecked Sendable {
    let number: Int, spot: NSPoint, state: NSTouch.Phase
    init(_ number: Int, _ spot: NSPoint, _ state: NSTouch.Phase) {
        self.number = number
        self.spot = spot
        self.state = state
        super.init()
    }
    override var identity: any NSCopying & NSObjectProtocol { NSNumber(value: number) }
    override var phase: NSTouch.Phase { state }
    override func location(in view: NSView?) -> NSPoint { spot }
    override var hash: Int { number }
    override func isEqual(_ other: Any?) -> Bool { (other as? FakeTouch)?.number == number }
}
final class FakeTouches: NSEvent {
    var fingers: [FakeTouch] = []
    override func touches(matching phase: NSTouch.Phase, in view: NSView?) -> Set<NSTouch> { Set(fingers.filter { !phase.isDisjoint(with: $0.state) }) }
}

let notThere = OPDInputSourceItem(id: "test.not-there", localizedName: "", shortName: "", isChinese: true, isSelected: false)

/// One of the system's shortcuts, as `defaults` shows it.
func shortcut(_ on: Any, _ flags: Any, key: Any = 49) -> [String: Any] {
    ["enabled": on, "value": ["type": "standard", "parameters": [32, key, flags] as [Any]] as [String: Any]]
}
let abc = "com.apple.keylayout.ABC", pinyin = "test.pinyin", third = "test.third"

/// What the switching of input sources finds the system set to: here it is the test that says so, and this Mac's own input source stays what it is.
/// As it is, a second key follows after 0.8 s.
final class FakeSystem: @unchecked Sendable {
    var job = -1, hotKeys: [String: Any] = ["61": shortcut(1, 786432)], front: pid_t = 1, asksForPassword = false
    var focus: String? = "a field", maySwitch = true   // the answer when asked for the focus
    var answers: [(String?, Bool)] = []                // or these first, one each time
    var asked = 0, during: (() -> Void)?               // for the focus; what happens before the answer
    var installed = [abc, pinyin, third], current = abc
    var chosen: [String] = []   // by name
    @MainActor var system: OPDSwitchSystem {
        OPDSwitchSystem(globeJob: { self.job }, hotKeys: { self.hotKeys }, front: { self.front }, asksForPassword: { self.asksForPassword },
                        focus: { answered in
                            self.asked += 1
                            let (focus, maySwitch) = self.answers.isEmpty ? (self.focus, self.maySwitch) : self.answers.removeFirst()
                            self.during?()
                            answered(focus.map { $0 as CFString }, maySwitch)
                        },
                        sources: { self.installed.map { OPDInputSourceItem(id: $0, localizedName: $0, shortName: $0, isChinese: $0 != abc, isSelected: $0 == self.current) } },
                        selectedID: { self.current },
                        select: { self.chosen.append($0); self.current = $0; return true })
    }
}

@MainActor
struct Keyboard {
    let device = FakeDevice()
    let bridge: OPDTouchBridge
    let controller: OPDKeyboardController
    let fake = FakeSystem()
    var view: OPDMultiTouchKeyView { controller.keyView }

    init(onLockScreen: Bool = false) {
        bridge = OPDTouchBridge(open: device.open)
        var place: (@MainActor (NSWindow) -> Void)? = nil   // written out: the compiler gives up on `? :` here
        if onLockScreen { place = { _ in } }
        controller = OPDKeyboardController(bridge: bridge, placeOnLockScreen: place)
        controller.inputSources.system = fake.system
        bridge.connect()
    }

    func center(_ id: String) -> NSPoint {
        guard let cell = view.cells.first(where: { $0.spec.id == id }) else { check(false, "no key \(id)"); return .zero }
        return NSPoint(x: cell.frame.midX, y: cell.frame.midY)
    }
    func mouse(_ type: NSEvent.EventType, _ pt: NSPoint) {
        let event = click(type, view.convert(pt, to: nil))
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event)
        }
    }
    /// What happens to one finger, and those that are on the glass besides. "grabber" is the bar that drags the floating keyboard.
    func touch(_ phase: NSTouch.Phase, _ finger: Int, _ id: String, besides others: [(Int, String)] = []) {
        func spot(_ id: String) -> NSPoint { id == "grabber" ? NSPoint(x: view.grabberRect.midX, y: view.grabberRect.midY) : center(id) }
        touch(phase, finger, at: spot(id), besides: others.map { ($0.0, spot($0.1)) })
    }
    func touch(_ phase: NSTouch.Phase, _ finger: Int, at place: NSPoint, besides others: [(Int, NSPoint)] = []) {
        let event = FakeTouches()
        event.fingers = [FakeTouch(finger, place, phase)] + others.map { FakeTouch($0.0, $0.1, .stationary) }
        view.handleDirectTouchEvent(event, phase: phase)
    }
    var bar: OPDTopBarView { view.superview!.subviews.compactMap { $0 as? OPDTopBarView }.first! }
    /// The middle of a button of the top bar, in the bar.
    func middle(_ id: String) -> NSPoint {
        let items = Mirror(reflecting: bar).descendant("laidOutItems").map { Mirror(reflecting: $0).children.map { Mirror(reflecting: $0.value) } } ?? []
        guard let frame = items.first(where: { ($0.descendant("item") as? OPDTopBarItem)?.id == id })?.descendant("frame") as? NSRect else { check(false, "no button \(id)"); return .zero }
        return NSPoint(x: frame.midX, y: frame.midY)
    }
    /// Clicks a button of the top bar; `held` happens before the mouse goes up.
    func button(_ id: String, held: () -> Void = {}) {
        let bar = bar, place = bar.convert(middle(id), to: nil)
        bar.mouseDown(with: click(.leftMouseDown, place)); held(); bar.mouseUp(with: click(.leftMouseUp, place))
    }
    func down(_ id: String) { mouse(.leftMouseDown, center(id)) }
    func up(_ id: String) { mouse(.leftMouseUp, center(id)) }
    func tap(_ id: String) { down(id); up(id); wait50 { !view.isTyping } }   // with the mouse, which is not heard for 0.08 s after a finger

    func expect(_ name: String, _ want: [[UInt8]], line: UInt = #line) {
        let log = device.takeTimed(), got = log.map { $0.bytes }
        check(got == want, "\(name)\n  want \(hex(want))\n  got  \(hex(got))", line: line)
        print("ok  \(name): \(hex(got))" + (log.count < 2 ? "" : String(format: ", within %.0f ms", (log[log.count - 1].time - log[0].time) * 1000)))
    }
    /// Waits for 50 ms, and on a busy Mac for a second at most. A key goes up 6 ms after it went down; one that is down for a second was forgotten.
    func wait50(until isDone: () -> Bool) {
        let end = CACurrentMediaTime() + 1
        repeat { wait(0.05) } while !isDone() && CACurrentMediaTime() < end
    }
    func expectSoon(_ name: String, _ want: [[UInt8]], line: UInt = #line) {
        wait50 { device.count >= want.count }
        expect(name, want, line: line)
    }
}

/// How long FN was down each time; other reports may lie between.
func fnTimes(_ log: [(time: Double, bytes: [UInt8])]) -> [Double] {
    var since: Double?, times: [Double] = []
    for (time, bytes) in log {
        if bytes == fnDown { since = time }
        if bytes == fnUp, let down = since { times.append(time - down); since = nil }
    }
    return times
}

/// The keyboard is put away and another window is in front: what a finger or a switch that began before then still sends there.
@MainActor
func sentAfterHiding(_ k: Keyboard) -> [String] {
    var sent: [String] = []
    func look(_ what: String, _ want: [[UInt8]] = []) {
        k.wait50 { k.device.count >= want.count }
        let got = k.device.take()
        if got != want { sent.append("\(what): \(hex(got))") }
    }
    func hide() {
        k.controller.hide()
        wait(0.05)   // the last key goes up
        _ = k.device.take()
    }
    let a = [press(0, 0x04), noKeys]
    k.touch(.began, 1, "a"); k.touch(.ended, 1, "a")
    look("a finger types as the mouse does", a)

    k.touch(.began, 2, "a"); hide()
    k.touch(.ended, 2, "a")
    look("the old finger lifts")
    k.touch(.began, 3, "a"); hide()
    k.touch(.moved, 3, "a"); wait(0.05)
    k.touch(.began, 4, "c", besides: [(3, "a")]); k.touch(.ended, 4, "c", besides: [(3, "a")])
    look("a new finger, with the old one still there", [press(0, 0x06), noKeys])
    k.touch(.moved, 3, "a"); k.touch(.ended, 3, "a")
    look("the old one moves and lifts after that")
    k.touch(.began, 3, "a"); k.touch(.ended, 3, "a")
    look("lifted, it is a finger like any other", a)
    k.touch(.began, 5, "bs"); wait(0.6); hide()
    k.touch(.moved, 5, "bs"); wait(0.6); k.touch(.ended, 5, "bs")
    look("Backspace held on")

    k.button("tb_paste")
    look("Paste", [press(8, 0x19), noKeys])
    k.button("tb_paste", held: { hide() })
    look("the finger on Paste lifts")

    let sources = k.controller.inputSources, send = sources.sendSwitchKey
    var switches = 0
    sources.sendSwitchKey = { _ in switches += 1 }
    sources.switchTo(notThere, for: sources.beginSwitch())
    hide()
    wait(1.3)   // it would try again after 0.8 s
    if switches != 1 { sent.append("the switch to Chinese: \(switches) keys") }
    sources.sendSwitchKey = send
    return sent
}

/// The bridge's part of FN: when it goes up, whoever has forgotten to let go of it.
@MainActor
func fnLine(_ k: Keyboard) {
    k.bridge.pressFn(for: 0.2); wait(0.4)
    k.expect("FN goes up by itself", [fnDown, fnUp])
    k.bridge.pressFn(); k.bridge.sendConsumerTap(0x029d)
    k.expectSoon("Globe lets go of FN first", [fnDown, fnUp, [2, 0x9d, 0x02], [2, 0, 0]])
    k.bridge.sendConsumerTap(0x029d); k.bridge.pressFn()
    k.expectSoon("Globe goes up before FN goes down", [[2, 0x9d, 0x02], [2, 0, 0], fnDown])
    k.bridge.clearAllKeys(); _ = k.device.take()
    for (what, next, after) in [("a key", { k.bridge.sendKeyStateMods(0, keys: [OPDHidKey.a]) }, [press(0, 0x04), noKeys]), ("Globe", { k.bridge.sendConsumerTap(0x029d) }, [[2, 0x9d, 0x02], [2, 0, 0]]),
                                ("FN again", { k.bridge.pressFn() }, [fnDown, fnUp])] as [(String, () -> Bool, [[UInt8]])] {
        k.bridge.pressFn(); wait(0.01); k.bridge.releaseFn(); wait(0.01)
        check(next(), "\(what) was refused right after a tap on FN")
        wait(0.03); k.bridge.clearAllKeys()
        let log = k.device.takeTimed(), first = fnTimes(log).first ?? 0
        check(log.map { $0.bytes } == [fnDown, fnUp] + after && first > 0.055 && first < 0.2, "\(what) right after a tap on FN, which was down for \(first) s: \(hex(log.map { $0.bytes }))")
        print(String(format: "ok  \(what) right after a tap on FN waits until it was down for %.3f s", first))
    }
    k.bridge.pressFn(); k.bridge.clearAllKeys()
    let cut = fnTimes(k.device.takeTimed())
    check(cut.count == 1 && cut[0] < 0.04, "put away or locked in the middle of a tap, FN went up after \(cut) s")
    k.bridge.pressFn(); k.device.failNext(1)
    check(!k.bridge.sendKeyStateMods(0, keys: [OPDHidKey.a]), "a key went out with FN down")
    wait(0.35)
    k.expect("FN's failed release is sent again, the key is not", [fnDown, fnUp])
    k.device.failNext(1)
    check(!k.bridge.pressFn(), "a failed FN was reported as sent"); wait(0.1)
    k.expect("failed FN ends released", [fnUp])
    k.bridge.sendKeyStateMods(0, keys: [OPDHidKey.a])
    check(!k.bridge.pressFn(), "FN went down with a key down")
    k.bridge.clearAllKeys()
    k.expect("no FN while a key is held", [press(0, 0x04), noKeys])
}

/// The key itself, on every form of the keyboard.
@MainActor
func fnKey(_ k: Keyboard) {
    let view = k.view
    var landed: [Bool] = []
    k.controller.onTouched = { landed.append($0) }
    k.touch(.began, 11, "fn")
    k.expect("FN goes down as the finger lands", [fnDown])
    check(view.isTyping, "a finger on FN does not count")
    wait(0.3)
    k.expect("and stays down", [])
    k.touch(.ended, 11, "fn")
    k.expect("until it leaves", [fnUp])
    k.touch(.began, 12, "fn"); k.touch(.ended, 12, "fn"); wait(0.15)
    let tap = k.device.takeTimed()
    check(tap.map { $0.bytes } == [fnDown, fnUp] && tap[1].time - tap[0].time > 0.055, "a very short tap: \(hex(tap.map { $0.bytes }))")
    print(String(format: "ok  a very short tap keeps FN down for %.3f s", tap[1].time - tap[0].time))

    k.touch(.began, 13, "fn")
    let from = k.center("fn")
    for id in ["layer_l", "globe", "lshift", "z", "a"] {   // slides over its neighbours and leaves on a letter
        let event = FakeTouches()
        event.fingers = [FakeTouch(13, k.center(id), .moved)]
        view.handleDirectTouchEvent(event, phase: .moved)
    }
    let end = FakeTouches()
    end.fingers = [FakeTouch(13, k.center("a"), .ended)]
    wait(0.1)
    view.handleDirectTouchEvent(end, phase: .ended)
    k.expectSoon("a finger that slides off FN types nothing", [fnDown, fnUp])
    check(view.currentLayer == .letters && k.center("fn") == from, "it switched the layer")

    k.touch(.began, 14, "fn"); k.touch(.cancelled, 14, "fn"); wait(0.1)
    k.expect("the system takes the finger away", [fnDown, fnUp])
    k.touch(.began, 15, "fn"); wait(0.1)
    k.touch(.began, 16, "a", besides: [(15, "fn")]); k.touch(.ended, 16, "a", besides: [(15, "fn")])
    k.expectSoon("another key lets go of FN first", [fnDown, fnUp, press(0, 0x04), noKeys])
    check(!view.isTyping, "FN is up, but still lit")
    k.touch(.ended, 15, "fn"); wait(0.1)
    k.expect("the finger leaves FN after that", [])
    k.touch(.began, 17, "a"); k.touch(.ended, 17, "a"); k.touch(.began, 18, "fn")
    k.expectSoon("FN right after a letter", [press(0, 0x04), noKeys, fnDown])
    k.touch(.ended, 18, "fn"); wait(0.05); _ = k.device.take()
    k.touch(.began, 19, "cmd_l"); k.touch(.began, 20, "fn", besides: [(19, "cmd_l")]); k.touch(.ended, 20, "fn", besides: [(19, "cmd_l")]); wait(0.1)
    k.touch(.ended, 19, "cmd_l")
    k.expectSoon("no FN while Cmd is held", [[1, 8, 0, 0, 0, 0, 0, 0, 0], noKeys])
    check(landed == [true, true, true, true, true, false, false, true, false], "who is told of FN that went down, and of other keys: \(landed)")
    k.device.failNext(1)
    k.touch(.began, 20, "fn")
    check(!view.isTyping && landed.count == 9, "FN was not taken by the system, and is lit all the same")
    k.touch(.ended, 20, "fn"); wait(0.1)
    k.expect("it only goes up", [fnUp])
    k.controller.onTouched = nil

    for (what, go) in [("put away", { k.controller.hide() }), ("rotation", { k.controller.screenParametersChanged() }), ("locked or dark", { k.controller.releaseKeys() }),
                       ("another form", { k.controller.presentationMode = .split; k.controller.presentationMode = .docked })] as [(String, () -> Void)] {
        k.touch(.began, 21, "fn"); wait(0.1); go()
        k.expect("\(what) while FN is held", [fnDown, fnUp])
        k.touch(.moved, 21, "fn"); k.touch(.ended, 21, "fn"); wait(0.1)
        k.expect("the finger leaves after that", [])
    }
}

/// FN and whatever else the hands do: each finger only ends what it began.
@MainActor
func fnAndOtherFingers(_ k: Keyboard) {
    let view = k.view
    func idle(_ what: String) { check(!view.isTyping, "\(what): a finger is still counted, and its key lit") }
    for (first, second) in [(1, 2), (2, 1)] {
        k.touch(.began, 1, "fn"); wait(0.1); k.touch(.began, 2, "fn", besides: [(1, "fn")]); wait(0.1)
        k.expect("a second finger on FN changes nothing", [fnDown])
        k.touch(.ended, first, "fn", besides: [(second, "fn")])
        k.expect("finger \(first) lifts", first == 1 ? [fnUp] : [])
        k.touch(.ended, second, "fn"); wait(0.1)
        k.expect("finger \(second) lifts", first == 1 ? [] : [fnUp])
        idle("two on FN")
    }
    k.touch(.began, 1, "fn"); wait(0.1); k.touch(.began, 2, "a", besides: [(1, "fn")]); k.touch(.ended, 2, "a", besides: [(1, "fn")]); wait(0.05)
    _ = k.device.take()
    k.touch(.began, 3, "fn", besides: [(1, "fn")]); wait(0.1); k.touch(.ended, 1, "fn", besides: [(3, "fn")]); wait(0.1)
    k.expect("an old finger leaves FN while another one holds it", [fnDown])
    k.touch(.cancelled, 3, "fn")
    k.expect("the system takes that one away", [fnUp])
    idle("an old finger on FN")

    k.touch(.began, 1, "fn"); wait(0.1); k.touch(.began, 2, "layer_l", besides: [(1, "fn")])
    k.expect("another page lets go of FN", [fnDown, fnUp])
    k.touch(.ended, 2, "layer_l", besides: [(1, "fn")]); k.touch(.ended, 1, "fn"); wait(0.1)
    check(view.currentLayer == .numbers, "the page did not change")
    k.touch(.began, 2, "layer_l"); k.touch(.ended, 2, "layer_l")
    k.expectSoon("and nothing comes after it", [])
    idle("another page")
    view.isChineseActive = true
    let shift = view.cells.first { if case .modifier(OPDHidMod.shift, _, _) = $0.spec.role { return true } else { return false } }!.spec.id
    k.touch(.began, 1, "fn"); wait(0.1); k.touch(.began, 2, shift, besides: [(1, "fn")])
    k.expect("so does Shift alone in Chinese, which sends nothing itself", [fnDown, fnUp])
    k.touch(.ended, 2, shift, besides: [(1, "fn")]); k.touch(.ended, 1, "fn"); wait(0.05)
    k.controller.releaseKeys()
    k.touch(.began, 1, "fn"); wait(0.1); view.isChineseActive = false   // the keys are laid out anew
    k.touch(.ended, 1, "fn")
    k.expectSoon("laid out anew under the finger, it still lifts", [fnDown, fnUp])

    // Each of these would lift FN again, or type into whatever window FN brings up.
    k.touch(.began, 1, "bs"); wait(0.2); _ = k.device.take()
    k.touch(.began, 2, "fn", besides: [(1, "bs")]); wait(0.7)
    k.expect("Backspace held on when FN goes down deletes no more", [fnDown])
    k.touch(.ended, 1, "bs", besides: [(2, "fn")]); k.touch(.ended, 2, "fn"); wait(0.1)
    k.expect("and is not in FN's way", [fnUp])
    k.touch(.began, 1, "a"); k.touch(.began, 2, "fn", besides: [(1, "a")]); wait(0.1); k.touch(.ended, 1, "a", besides: [(2, "fn")])
    k.expectSoon("a letter still held is not typed after FN", [fnDown])
    k.touch(.ended, 2, "fn"); _ = k.device.take()
    for _ in 0..<3 { view.sendComboTap(mods: 0, usage: OPDHidKey.a) }
    k.touch(.began, 1, "fn"); wait(0.1)
    k.expect("nor do keys still waiting to go out", [press(0, 0x04), noKeys, fnDown])
    k.touch(.ended, 1, "fn"); wait(0.1); _ = k.device.take()
    idle("others when FN goes down")

    k.tap("cmd_l"); _ = k.device.take()
    k.touch(.began, 1, "fn"); wait(0.1); k.touch(.ended, 1, "fn"); wait(0.1); k.tap("c"); k.tap("c")
    k.expect("Cmd tapped before FN: it stays for the next key", [fnDown, fnUp, press(8, 0x06), noKeys, press(0, 0x06), noKeys])
    k.tap("cmd_l"); k.tap("cmd_l"); _ = k.device.take()
    k.touch(.began, 1, "fn"); wait(0.1); k.touch(.ended, 1, "fn"); wait(0.1); k.tap("c"); k.tap("c")
    k.expect("Cmd locked by two taps stays locked", [fnDown, fnUp, press(8, 0x06), noKeys, press(8, 0x06), noKeys])
    k.controller.releaseKeys(); _ = k.device.take()

    k.controller.presentationMode = .floating; _ = k.device.take()
    for (how, fnFirst) in [(.ended, true), (.cancelled, true), (.ended, false), (.cancelled, false)] as [(NSTouch.Phase, Bool)] {
        k.touch(.began, 1, "fn"); wait(0.1); k.touch(.began, 2, "grabber", besides: [(1, "fn")]); k.touch(.moved, 2, "grabber", besides: [(1, "fn")])
        k.expect("FN held, and another finger drags the keyboard", [fnDown])
        if fnFirst { k.touch(how, 1, "fn", besides: [(2, "grabber")]) } else { k.touch(how, 2, "grabber", besides: [(1, "fn")]) }
        k.expect(fnFirst ? "FN's finger leaves first" : "the dragging finger leaves first", fnFirst ? [fnUp] : [])
        check(view.isTyping, "the other finger does not count any more")
        if fnFirst { k.touch(.ended, 2, "grabber") } else { k.touch(.ended, 1, "fn") }

        k.expectSoon("then the other", fnFirst ? [] : [fnUp])
        idle("FN and the grabber")
    }
    k.controller.presentationMode = .docked; _ = k.device.take()

    let sources = k.controller.inputSources, send = sources.sendSwitchKey
    var switches = 0
    sources.sendSwitchKey = { _ in switches += 1 }
    sources.switchTo(notThere, for: sources.beginSwitch())
    k.touch(.began, 1, "fn"); wait(1.3); k.touch(.ended, 1, "fn"); wait(0.05)
    sources.sendSwitchKey = send
    k.expect("FN while the input source is still being switched", [fnDown, fnUp])
    check(switches == 1, "\(switches) keys for the switching, and all but the first after FN")
}

let cmdHeld: [UInt8] = [1, 8, 0, 0, 0, 0, 0, 0, 0]

/// After FN a key is a key like any other. Only when asking has put the keyboard away does nothing that was touched do anything.
@MainActor
func keysAfterFn(_ k: Keyboard) {
    let view = k.view, sources = k.controller.inputSources
    var touched: [Bool] = [], goes = false
    k.controller.onTouched = { fn in
        touched.append(fn)
        if fn || !goes { return }
        k.controller.hide()
        view.takesTouches = false   // which hide() does itself when there is a keyboard to be seen
    }
    func fn() {
        k.touch(.began, 1, "fn"); wait(0.1); k.touch(.ended, 1, "fn"); wait(0.02)
        k.expect("FN goes out", [fnDown, fnUp])
        touched = []
    }
    func tap(_ key: String) { k.touch(.began, 2, key); k.touch(.ended, 2, key) }

    for (key, usage) in [("bs", 0x2a), ("ret", 0x28), ("a", 0x04)] as [(String, UInt8)] {
        fn(); tap(key)
        k.expectSoon("\(key) right after FN", [press(0, usage), noKeys])
        check(touched == [false], "\(key): who was asked about: \(touched)")
    }
    fn(); k.button("tb_paste")
    k.expectSoon("Paste right after FN", [press(8, 0x19), noKeys])

    let item = OPDInputSourceItem(id: pinyin, localizedName: "", shortName: "", isChinese: true, isSelected: false)
    let page = view.currentLayer
    func two() {
        let event = FakeTouches()
        event.fingers = [FakeTouch(2, k.center("bs"), .began), FakeTouch(3, k.center("ret"), .began)]
        view.handleDirectTouchEvent(event, phase: .began)
    }
    for (what, go) in [("Backspace", { tap("bs") }), ("Return", { tap("ret") }), ("two fingers at once", two), ("Cmd", { tap("cmd_l") }), ("another page", { tap("layer_l") }),
                       ("Globe", { tap("globe") }), ("the key that puts the keyboard away", { tap("dismiss") }), ("Paste", { k.button("tb_paste") }),
                       ("the Globe key's menu", { k.controller.choose(item, for: sources.beginSwitch()) }),
                       ("the deck", { k.controller.sendFromDeck(mods: OPDHidMod.cmd, usage: OPDHidKey.v, for: sources.beginSwitch()) })] as [(String, () -> Void)] {
        fn()
        goes = true; go(); goes = false
        wait(0.1)
        k.expect("\(what) puts the keyboard away, and does nothing else", [])
        check(!touched.isEmpty && !touched.contains(true) && !view.isTyping && view.currentLayer == page && k.fake.chosen.isEmpty, "\(what): asked about \(touched), typing \(view.isTyping), page \(view.currentLayer)")
        view.takesTouches = true
    }
    k.button("tb_paste", held: { k.touch(.began, 1, "fn"); wait(0.1); k.touch(.ended, 1, "fn"); wait(0.05) })
    k.expectSoon("FN lands while a finger is on Paste, which then lifts", [fnDown, fnUp])
    k.controller.onTouched = nil
}

/// Refused, FN must not leave Cmd on for what is typed next.
@MainActor
func heldWhileOtherThings(_ k: Keyboard) {
    for rounds in [1, 2] {
        for _ in 0..<rounds {
            k.touch(.began, 1, "cmd_l"); k.touch(.began, 2, "fn", besides: [(1, "cmd_l")]); k.touch(.ended, 2, "fn", besides: [(1, "cmd_l")]); k.touch(.ended, 1, "cmd_l"); wait(0.1)
        }
        k.expect("Cmd held, FN refused, \(rounds) times", (0..<rounds).flatMap { _ in [cmdHeld, noKeys] })
        k.tap("c"); k.tap("c")
        k.expect("and the next two letters are letters", [press(0, 0x06), noKeys, press(0, 0x06), noKeys])
    }
}

/// A finger that never seems to leave is dropped with what it holds; another one that came later is not.
@MainActor
func liftsThatGetLost(_ k: Keyboard) {
    let view = k.view
    view.longestFn = 0.4
    k.touch(.began, 1, "fn"); k.touch(.moved, 1, "a"); wait(0.6)
    k.expect("FN after its longest time", [fnDown, fnUp])
    check(!view.isTyping, "FN is up, and its finger still counts")
    k.touch(.began, 2, "fn", besides: [(1, "a")]); wait(0.1); k.touch(.ended, 1, "a", besides: [(2, "fn")])
    k.expectSoon("the next finger on it, and the old one leaves", [fnDown])
    k.touch(.ended, 2, "fn"); wait(0.05); _ = k.device.take()
    k.touch(.began, 1, "fn"); wait(0.2); k.touch(.ended, 1, "fn"); k.touch(.began, 1, "fn"); wait(0.28)
    k.expect("the time of a press that is over ends no later one", [fnDown, fnUp, fnDown])
    k.touch(.ended, 1, "fn"); wait(0.05); _ = k.device.take()
    view.longestFn = WujiFnLongest

    view.longestModifier = 1
    k.touch(.began, 1, "cmd_l"); wait(1.1)
    k.touch(.began, 2, "c", besides: [(1, "cmd_l")]); k.touch(.ended, 2, "c", besides: [(1, "cmd_l")]); wait(0.7)   // the first look is due after 1.5 s
    let used = k.device.take()
    check(used.contains(press(8, 0x06)) && used.last == cmdHeld, "Cmd held on and used: \(hex(used))")
    wait(1.5)
    let late = k.device.take()
    check(late.last == noKeys && late.dropLast().allSatisfy { $0 == cmdHeld } && !view.isTyping, "Cmd held for too long without any key: \(hex(late))")
    k.touch(.moved, 1, "cmd_l"); k.touch(.began, 2, "c", besides: [(1, "cmd_l")]); k.touch(.ended, 2, "c", besides: [(1, "cmd_l")]); k.touch(.ended, 1, "cmd_l"); wait(0.1)
    k.expect("then a letter is a letter, with the old finger still there", [press(0, 0x06), noKeys])
    view.longestModifier = 10
    k.touch(.began, 1, "cmd_l"); Thread.sleep(forTimeInterval: 3.2); wait(0.1)
    k.expect("nothing moves for 3 s, and the bridge lets go of Cmd: it is not pressed again", [cmdHeld, noKeys])
    check(!view.isTyping, "Cmd is up, and its finger still counts")
    k.touch(.ended, 1, "cmd_l"); wait(0.1)

    k.down("cmd_l"); k.tap("a")
    k.expect("the mouse is pressed again without having been let go of", [cmdHeld, noKeys, press(0, 0x04), noKeys])
}

/// What is typed into a password field is neither remembered nor shown large.
@MainActor
func passwords(_ k: Keyboard) {
    let view = k.view
    func remembered() -> String { (Mirror(reflecting: view).descendant("stateMachine") as? OPDKeyStrokeStateMachine)?.typedBuffer ?? "?" }
    func shown() -> String? { Mirror(reflecting: view).descendant("activeCalloutKeyID") as? String }
    k.tap("a"); k.down("s")
    check(remembered().hasSuffix("a") && shown() == "s", "an ordinary field: \(remembered().count) characters, \(shown() ?? "nothing") large")
    k.up("s"); wait(0.1)
    for (what, set) in [("secure input", { k.fake.asksForPassword = $0 }), ("the field's own mark", { k.controller.isForPassword = $0 })] as [(String, (Bool) -> Void)] {
        set(true)
        k.down("d")
        check(remembered() == "" && shown() == nil, "\(what): \(remembered().count) characters, \(shown() ?? "nothing") large")
        k.up("d"); wait(0.1)
        check(remembered() == "", "\(what): what is typed is kept")
        set(false)
        k.down("f"); check(shown() == "f", "\(what) is over, and nothing is shown"); k.up("f"); wait(0.1)
        check(remembered() == "f", "\(what) is over: \(remembered().count) characters")
    }
    _ = k.device.take()
    print("ok  passwords are neither remembered nor shown")
}

/// Two thumbs: the second lands before the first has lifted, and each is told of in an event of its own. What the first one touched goes out first, and once.
@MainActor
func keysThatOverlap(_ k: Keyboard) {
    let view = k.view, fake = k.fake, nothing = [[UInt8]]()
    view.currentLayer = .letters
    func digit(_ usage: UInt8) -> String {
        view.cells.first { if case .character(usage, false, _, _, _, _, _, _) = $0.spec.role { return true } else { return false } }?.spec.id ?? "digit"
    }
    func overlap(_ what: String, _ first: String, _ key: [UInt8], _ second: String, _ then: [[UInt8]], on after: OPDKeyboardLayer = .letters) {
        let start = view.currentLayer
        for firstLiftsFirst in [true, false] {
            view.currentLayer = start
            let one = k.center(first), two = k.center(second)   // the page may be another one when they lift
            k.touch(.began, 1, at: one); wait(0.02)
            check(view.hasUnsentKeys && k.device.count == 0, "\(what): the first one is out before its finger has lifted")
            k.touch(.began, 2, at: two, besides: [(1, one)])
            k.wait50 { k.device.count >= 2 }
            check(!view.hasUnsentKeys, "\(what): the first one still waits")
            k.touch(.ended, firstLiftsFirst ? 1 : 2, at: firstLiftsFirst ? one : two, besides: [firstLiftsFirst ? (2, two) : (1, one)]); wait(0.02)
            k.touch(.ended, firstLiftsFirst ? 2 : 1, at: firstLiftsFirst ? two : one)
            k.expectSoon("\(what), and the \(firstLiftsFirst ? "first" : "second") lifts first", [key, noKeys] + then)
            check(!view.isTyping && !view.hasUnsentKeys && view.currentLayer == after, "\(what): on page \(view.currentLayer), a finger still counts: \(view.isTyping)")
        }
    }
    overlap("a and another page", "a", press(0, 0x04), "layer_l", nothing, on: .numbers)
    overlap("1 and back to the letters", digit(OPDHidKey.num1), press(0, OPDHidKey.num1), "layer_l", nothing)
    view.currentLayer = .numbers
    overlap("Space on the page of digits, which leads back to the letters, and 2", "space", press(0, 0x2c), digit(OPDHidKey.num2), [press(0, OPDHidKey.num2), noKeys])
    overlap("a and an arrow", "a", press(0, 0x04), "arr_l", [press(0, 0x50), noKeys])

    let was = view.frame
    view.isPortrait = false; view.frame = NSRect(x: 0, y: 0, width: 1264, height: 320)   // Tab and Caps Lock are only there
    overlap("a and Tab", "a", press(0, 0x04), "tab", [press(0, OPDHidKey.tab), noKeys])
    overlap("a and Caps Lock", "a", press(0, 0x04), "caps", [press(0, OPDHidKey.capsLock), noKeys])
    view.isPortrait = true; view.frame = was
    wait(0.2)   // Caps Lock is looked at again then

    fake.job = 0; fake.hotKeys = ["61": shortcut(true, 786432)]; fake.current = abc
    overlap("a and Globe", "a", press(0, 0x04), "globe", [press(5, 0x2c), noKeys])
    k.controller.inputSources.cancelSwitch()

    let a = k.center("a"), left = k.center("arr_l")
    wait(0.1); k.tap("lshift"); _ = k.device.take()
    k.touch(.began, 1, at: a); k.touch(.began, 2, "layer_l", besides: [(1, "a")])
    k.touch(.ended, 1, at: a); k.touch(.ended, 2, at: a); view.currentLayer = .letters
    k.expectSoon("Shift, a and another page: a capital", [press(2, 0x04), noKeys])
    k.touch(.began, 1, at: a)
    k.button("tb_paste")
    k.touch(.ended, 1, at: a)
    k.expectSoon("a and Paste in the top bar", [press(0, 0x04), noKeys, press(8, 0x19), noKeys])
    modifiersThatOverlap(k, a, left)

    k.touch(.began, 1, "bs"); wait(0.6)
    check(view.isTyping && !view.hasUnsentKeys, "Backspace that is held on and repeats counts as not out")
    k.touch(.ended, 1, "bs"); wait(0.05); _ = k.device.take()
    let delegate = view.delegate
    view.delegate = nil   // no window with the other characters
    k.touch(.began, 1, "comma"); wait(0.6)
    check(view.hasUnsentKeys, "a choice of characters is open, and counts as out")
    k.touch(.ended, 1, "comma")
    k.expectSoon("the character that was chosen", [press(0, OPDHidKey.comma), noKeys])
    view.delegate = delegate
}

/// Cmd, Option or Control lands while a letter is still down: the letter goes out first, plain and once, and what is touched next takes the modifier.
@MainActor
func modifiersThatOverlap(_ k: Keyboard, _ a: NSPoint, _ left: NSPoint) {
    let view = k.view, cmd = k.center("cmd_l"), s = k.center("s"), c = k.center("c"), page = k.center("layer_l")
    for (name, id, bit) in [("Cmd", "cmd_l", 8), ("Option", "opt_l", 4), ("Control", "ctrl_l", 1)] as [(String, String, UInt8)] {
        let modifier = k.center(id), held = press(bit, 0)
        for tapped in [true, false] {
            for toPage in [true, false] {
                let others: [(Int, NSPoint)] = tapped ? [(1, a)] : [(1, a), (2, modifier)]
                var want: [[UInt8]] = [press(0, 0x04), noKeys, held]
                k.touch(.began, 1, at: a); wait(0.02)
                k.touch(.began, 2, at: modifier, besides: [(1, a)])
                k.wait50 { k.device.count >= 3 }
                if tapped { k.touch(.ended, 2, at: modifier, besides: [(1, a)]); want.append(noKeys) }
                let second = toPage ? page : left
                k.touch(.began, 3, at: second, besides: others); k.touch(.ended, 3, at: second, besides: others)
                if !toPage { want += [press(bit, 0x50), tapped ? noKeys : held] }
                k.wait50 { k.device.count >= want.count }
                if !tapped { k.touch(.ended, 2, at: modifier, besides: [(1, a)]); want.append(noKeys) }
                k.touch(.ended, 1, at: a)
                check(view.currentLayer == (toPage ? .numbers : .letters), "on page \(view.currentLayer)")
                view.currentLayer = .letters
                if tapped && toPage {   // it still waits for its key
                    k.touch(.began, 4, at: c); k.touch(.ended, 4, at: c)
                    want += [press(bit, 0x06), noKeys]
                }
                k.expectSoon("a, then \(name) \(tapped ? "tapped" : "held on"), and \(toPage ? "another page" : "an arrow")", want)
                check(!view.isTyping, "a finger still counts")
            }
        }
    }

    k.touch(.began, 1, at: a); k.touch(.began, 2, at: s, besides: [(1, a)])   // a is on its way out, s waits behind it
    k.touch(.began, 3, at: cmd, besides: [(1, a), (2, s)])
    k.touch(.began, 4, at: left, besides: [(1, a), (2, s), (3, cmd)]); k.touch(.ended, 4, at: left, besides: [(1, a), (2, s), (3, cmd)])
    k.wait50 { k.device.count >= 7 }
    k.touch(.ended, 3, at: cmd, besides: [(1, a), (2, s)]); k.touch(.ended, 2, at: s, besides: [(1, a)]); k.touch(.ended, 1, at: a)
    k.expectSoon("a, s, Cmd and an arrow, all at once: Cmd waits for the letters before it", [press(0, 0x04), noKeys, press(0, 0x16), noKeys, press(8, 0x50), noKeys, cmdHeld, noKeys])

    let shortcut = [cmdHeld, press(8, 0x04), cmdHeld, noKeys]
    k.touch(.began, 1, at: cmd); k.touch(.began, 2, at: a, besides: [(1, cmd)])
    k.wait50 { k.device.count >= 3 }
    k.touch(.ended, 2, at: a, besides: [(1, cmd)]); k.touch(.ended, 1, at: cmd)
    k.expectSoon("Cmd first, then a: a shortcut", shortcut)
    for pair in 0..<8 {   // the fingers of one event come in any order
        let one = 10 + 2 * pair, two = one + 1, event = FakeTouches()
        event.fingers = [FakeTouch(one, a, .began), FakeTouch(two, cmd, .began)]
        k.view.handleDirectTouchEvent(event, phase: .began)
        k.wait50 { k.device.count >= 3 }
        k.touch(.ended, one, at: a, besides: [(two, cmd)]); k.touch(.ended, two, at: cmd)
        k.expectSoon("Cmd and a in one event: a shortcut", shortcut)
    }

    view.isChineseActive = false
    k.touch(.began, 1, "a"); k.touch(.began, 2, "lshift", besides: [(1, "a")]); k.touch(.ended, 1, "a", besides: [(2, "lshift")])
    k.wait50 { k.device.count >= 3 }
    k.touch(.ended, 2, "lshift")
    k.expectSoon("a, and Shift before it lifts: a capital, as ever", [press(2, 0), press(2, 0x04), press(2, 0), noKeys])
    view.resetAllInputState(); _ = k.device.take()   // Shift was tapped, and would wait for its key
    k.touch(.began, 1, at: cmd); k.touch(.began, 2, "space", besides: [(1, "cmd_l")]); k.touch(.began, 3, "opt_l", besides: [(1, "cmd_l"), (2, "space")])
    k.touch(.ended, 2, "space", besides: [(1, "cmd_l"), (3, "opt_l")])
    k.wait50 { k.device.count >= 4 }
    k.touch(.ended, 3, "opt_l", besides: [(1, "cmd_l")]); k.touch(.ended, 1, at: cmd)
    k.expectSoon("Cmd, Space, and Option before Space lifts: one shortcut", [cmdHeld, press(12, 0), press(12, 0x2c), press(12, 0), cmdHeld, noKeys])
    view.resetAllInputState(); _ = k.device.take()
}

/// What was selected before the lock comes back, but not over what the user has selected since.
@MainActor
func afterUnlocking(_ k: Keyboard) {
    let fake = k.fake, sources = k.controller.inputSources, next = [press(5, 0x2c), noKeys]
    let tired = FakeSystem(), last = OPDInputSourceManager(), began = CACurrentMediaTime()
    tired.maySwitch = false; tired.current = pinyin; last.system = tired.system
    last.useEnglishWhileLocked(); last.restoreAfterLock()

    func unlock(from before: String = pinyin) {
        sources.cancelSwitch(); fake.current = before; fake.chosen = []; fake.asked = 0; _ = k.device.take()
        sources.useEnglishWhileLocked(); sources.restoreAfterLock()
    }
    fake.job = 0
    for (hotKeys, isNext) in [(["61": shortcut(true, 786432)], true), ([:], false)] as [([String: Any], Bool)] {
        fake.hotKeys = hotKeys
        for (what, source) in [("another one", third), ("the one from before", pinyin)] {
            fake.maySwitch = false; unlock(); wait(0.05)
            fake.current = source; fake.maySwitch = true; wait(0.4)
            k.expectSoon("unlocked, and \(what) is chosen while nobody answers", [])
            check(fake.chosen == [abc] && fake.current == source && fake.asked == 1, "\(what): chosen by name \(fake.chosen), asked \(fake.asked) times")
            var asked = 0
            fake.during = { asked += 1; if asked == 2 { fake.current = source } }
            unlock(); fake.during = nil
            k.expectSoon("... while the last answer is on its way", [])
            check(asked == 2 && fake.chosen == [abc] && fake.current == source, "\(what), late: chosen by name \(fake.chosen), asked \(asked) times")
        }
        fake.maySwitch = false; unlock(); wait(0.05)
        fake.maySwitch = true; sources.cycleNextInputSource(); wait(0.4)
        k.expectSoon("the Globe key while nobody answers", isNext ? next : [])
        check(fake.chosen == (isNext ? [abc] : [abc, pinyin]) && fake.asked == 3, "the Globe key: chosen by name \(fake.chosen), asked \(fake.asked) times")
    }
    fake.hotKeys = ["61": shortcut(true, 786432)]
    let send = sources.sendSwitchKey
    var keys = 0
    sources.sendSwitchKey = { _ in keys += 1; fake.current = fake.current == abc ? pinyin : third }
    unlock(from: third); wait(0.5)
    check(keys == 2 && fake.current == third, "back to the second one in the order: \(keys) keys, and it is \(fake.current)")
    sources.sendSwitchKey = send
    fake.current = abc
    var asked = 0
    fake.during = { asked += 1; if asked == 2 { fake.current = pinyin } }
    k.controller.choose(OPDInputSourceItem(id: pinyin, localizedName: "", shortName: "", isChinese: true, isSelected: false), for: sources.beginSwitch()); fake.during = nil
    k.expectSoon("the menu's choice is there before the key goes out", [])
    fake.current = abc; sources.refresh()

    while tired.asked < 10 && CACurrentMediaTime() - began < 6 { wait(0.05) }
    wait(0.4)
    check(tired.asked == 10 && tired.chosen == [abc], "nobody ever answers: asked \(tired.asked) times, chosen by name \(tired.chosen)")
    print("ok  after unlocking: what the user has chosen since stays, and ten questions are the last")
}

/// Every way to another input source, down to the reports: what stops one stops all of them.
@MainActor
func waysToSwitch(_ k: Keyboard) {
    let fake = k.fake, sources = k.controller.inputSources, next = [press(5, 0x2c), noKeys], globe: [[UInt8]] = [[2, 0x9d, 0x02], [2, 0, 0]]
    let item = OPDInputSourceItem(id: pinyin, localizedName: "", shortName: "", isChinese: true, isSelected: false)
    let shift = k.view.cells.first { if case .modifier(OPDHidMod.shift, _, _) = $0.spec.role { return true } else { return false } }!.spec.id
    var held: [(Int, String)] = []
    func hold(_ id: String, _ on: Bool) { held = on ? [(9, id)] : []; k.touch(on ? .began : .ended, 9, id) }
    func tapGlobe() { k.touch(.began, 1, "globe", besides: held); k.touch(.ended, 1, "globe", besides: held) }
    let ways: [(what: String, go: () -> Void)] = [
        ("a short press", tapGlobe),
        ("the menu", { k.controller.choose(item, for: sources.beginSwitch()) }),
        ("the deck", { k.controller.sendFromDeck(mods: OPDHidMod.ctrl, usage: OPDHidKey.space, for: sources.beginSwitch()) }),
        ("unlocking", { fake.current = pinyin; sources.useEnglishWhileLocked(); sources.restoreAfterLock() }),
    ]
    func begin() { sources.cancelSwitch(); fake.current = abc; fake.chosen = []; _ = k.device.take() }
    let on = ["60": shortcut(true, 262144), "61": shortcut(true, 786432)], off = ["60": shortcut(false, 262144), "61": shortcut(false, 786432)]
    let stops: [(what: String, set: (Bool) -> Void, sent: [[UInt8]])] = [
        ("secure input", { fake.asksForPassword = $0 }, []),
        ("the focus is in a password field, or nobody says where it is", { fake.maySwitch = !$0 }, []),
        ("the keyboard is up for a password field", { k.controller.isForPassword = $0 }, []),
        ("Cmd is held", { hold("cmd_l", $0) }, [cmdHeld]),
        ("Shift is held", { hold(shift, $0) }, [[1, 2, 0, 0, 0, 0, 0, 0, 0]]),
    ]
    fake.job = 0
    for (what, go) in ways {
        for hotKeys in [on, off] {
            fake.hotKeys = hotKeys
            begin(); go()
            let isNext = hotKeys["61"]!["enabled"] as? Bool == true
            k.expectSoon("\(what), the shortcut \(isNext ? "on" : "off")", isNext ? next : [])
            check(fake.chosen.filter { $0 != abc } == (isNext ? [] : [pinyin]), "\(what): chosen by name \(fake.chosen)")
            for (why, set, sent) in stops {
                begin(); set(true); go()
                k.expectSoon("\(what), but \(why)", sent)
                check(!fake.chosen.contains(pinyin) && fake.current == abc, "\(what), but \(why): it is Chinese")
                sources.cancelSwitch(); set(false); k.controller.releaseKeys()
            }
        }
    }
    fake.hotKeys = on
    begin(); fake.asksForPassword = true; ways[3].go(); wait(0.3); fake.front = 2; fake.focus = "another"; fake.asksForPassword = false; wait(0.3)
    k.expectSoon("unlocked: the lock screen's password field takes a moment to go, and another program comes to the front", next)
    fake.front = 1; fake.focus = "a field"
    begin(); fake.answers = [(nil, false)]; ways[3].go()
    k.expectSoon("unlocked, and nobody says where the focus is", [])
    wait(0.2)
    k.expectSoon("a moment later somebody does", next)

    // What is said as the wish begins, and again before the key: both must allow it, and name the same.
    for (hotKeys, isNext) in [(on, true), (off, false)] {
        fake.hotKeys = hotKeys
        for (what, answers, goes) in [
            ("an ordinary field, twice", [("a field", true), ("a field", true)], true), ("nothing has the focus, or nobody may be asked, twice", [(nil, true), (nil, true)], true),
            ("a password field, and then the same one is taken for an ordinary one", [("a field", false), ("a field", true)], false),
            ("no answer, and then another field", [(nil, false), ("another", true)], false), ("nothing, and then a field", [(nil, true), ("another", true)], false),
            ("a field, and then nothing", [("a field", true), (nil, true)], false), ("a field, and then it does not say what it is", [("a field", true), ("a field", false)], false),
        ] as [(String, [(String?, Bool)], Bool)] {
            for (how, go) in ways.prefix(3) {
                begin(); fake.answers = answers; go()
                k.expectSoon("\(how), \(what)", goes && isNext ? next : [])
                check(fake.chosen == (goes && !isNext ? [pinyin] : []), "\(how), \(what): chosen by name \(fake.chosen)")
                fake.answers = []
            }
        }
        begin(); fake.current = pinyin; k.controller.choose(item, for: sources.beginSwitch())
        k.expectSoon("the one that is selected already is chosen in the menu", [])
        check(fake.chosen.isEmpty, "the one that is selected already is chosen by name")
    }
    fake.hotKeys = on

    // Begun for one field, and then there is another one.
    for (what, change) in [("another program", { fake.front = 2 }), ("another field", { fake.focus = "another" }), ("a password field", { fake.maySwitch = false }),
                           ("locked, or not certain, or dark", { k.controller.releaseKeys() }), ("put away", { k.controller.hide() })] as [(String, () -> Void)] {
        begin()
        let request = sources.beginSwitch()
        change(); k.controller.choose(item, for: request)
        k.expectSoon("\(what) while the menu is open", [])
        fake.front = 1; fake.focus = "a field"; fake.maySwitch = true; fake.job = -1
        begin(); ways[1].go(); wait(0.05); change(); wait(1)
        k.expect("\(what) while Globe is given its time: no second key", globe)
        check(fake.chosen.isEmpty, "\(what): chosen by name \(fake.chosen)")
        fake.front = 1; fake.focus = "a field"; fake.maySwitch = true; fake.job = 0
        _ = sources.lacksKey   // reads that setting, so that Globe may be tried again
    }
    // Right before the key goes out: the focus was asked for, and by the time of the answer things are different.
    for (what, change, sent) in [("another program", { fake.front = 2 }, []), ("a password is asked for", { fake.asksForPassword = true }, []), ("locked", { k.controller.releaseKeys() }, []),
                                 ("a key is typed", { k.view.sendComboTap(mods: 0, usage: OPDHidKey.a) }, [press(0, 0x04), noKeys])] as [(String, () -> Void, [[UInt8]])] {
        begin()
        let request = sources.beginSwitch(), before = fake.asked
        fake.during = change; k.controller.choose(item, for: request); fake.during = nil
        k.expectSoon("\(what) while it is being asked where the focus is", sent)
        check(fake.chosen.isEmpty && fake.asked == before + 1, "\(what): asked \(fake.asked - before) times, chosen by name \(fake.chosen)")
        if what == "another program" {
            k.controller.choose(item, for: request)
            check(fake.asked == before + 1, "it is known to be off, and is asked about all the same")
        }
        fake.front = 1; fake.asksForPassword = false
    }
    // A key is on its way: Caps Lock takes 0.12 s. A switch behind it would come when all is different.
    for (what, go) in ways {
        begin()
        k.view.sendComboTap(mods: 0, usage: OPDHidKey.capsLock); go(); wait(0.01); fake.front = 2; fake.focus = "another"; wait(0.3)
        k.expectSoon("\(what) right after Caps Lock is left out", [press(0, 0x39), noKeys])
        check(!fake.chosen.contains(pinyin), "\(what) right after Caps Lock: chosen by name")
        fake.front = 1; fake.focus = "a field"
    }
    begin(); fake.job = -1; fake.hotKeys = off
    k.controller.sendFromDeck(mods: OPDHidMod.ctrl, usage: OPDHidKey.c, for: sources.beginSwitch())
    k.expectSoon("the deck's other keys are keys", [press(1, 0x06), noKeys])
}

/// Which keys go out to switch to Chinese, when none of them changes anything: only such as the system has a use for, and none twice.
@MainActor
func globeKey() {
    func isOn(_ entry: [String: Any]?) -> Bool { OPDSwitchSystem.isOn(61, with: [.control, .option], in: entry.map { ["61": $0] } ?? [:]) }
    check(isOn(shortcut(true, 786432)) && isOn(shortcut("1", "786432", key: "49")), "a shortcut that is on reads as off")
    check(!isOn(nil) && !isOn(shortcut(false, 786432)) && !isOn(shortcut("0", 786432)) && !isOn([:]), "a shortcut that is off, or not there, reads as on")
    check(!isOn(shortcut(true, 1048576)) && !isOn(shortcut(true, 786432, key: 50)), "a shortcut with other keys would be typed")
    let parts: [[String: Any]] = [["enabled": 1], ["enabled": 1, "value": "?"], ["enabled": 1, "value": ["type": "standard"]], ["enabled": 1, "value": ["parameters": "32 49 786432"]],
                                  ["enabled": 1, "value": ["parameters": [Int]()]], ["enabled": 1, "value": ["parameters": [32, 49]]]]
    for part in parts { check(!isOn(part), "it is not said which keys, and that reads as on: \(part)") }

    let off: [String: Any] = ["60": shortcut(false, 262144), "61": shortcut(false, 786432)], on: [String: Any] = ["60": shortcut(true, 262144), "61": shortcut(true, 786432)]
    let onlyLast: [String: Any] = ["60": shortcut(true, 262144), "61": shortcut(false, 786432)]
    let globe = WujiSwitchByGlobe, next = WujiSwitchToNext
    var sent: [[WujiSwitch]] = [], all: [OPDInputSourceManager] = [], systems: [FakeSystem] = []
    func start(_ i: Int, unlocking: Bool = false) { sent[i] = []; systems[i].current = abc; all[i].switchTo(notThere, for: all[i].beginSwitch(unlocking: unlocking)) }
    let nothing: (Int) -> Void = { _ in }
    let scenes: [(what: String, job: Int, hotKeys: [String: Any], want: [WujiSwitch], after: (Int) -> Void)] = [
        ("Globe does nothing, the shortcuts are off", 0, off, [], nothing),
        ("Globe does nothing, the shortcuts are on", 0, on, [next], nothing),
        ("Globe does nothing, only Control+Space is on, for three", 0, onlyLast, [], nothing),
        ("Globe does nothing, nobody says which keys the shortcuts are", 0, ["60": ["enabled": 1], "61": ["enabled": 1]], [], nothing),
        ("Globe opens the emoji", 2, off, [], nothing),
        ("Globe starts dictation", 3, on, [next], nothing),
        ("Globe switches", 1, on, [globe], nothing),
        ("Globe's work is not known", -1, on, [globe, next], nothing),
        ("Globe's work is not known, the shortcuts are off", -1, off, [globe], nothing),
        ("another program comes to the front", -1, on, [globe], { systems[$0].front = 2 }),
        ("the same while unlocking", -1, on, [globe, next], { start($0, unlocking: true); systems[$0].front = 2 }),
        ("a password is asked for", -1, on, [globe], { systems[$0].asksForPassword = true }),
        ("the same while unlocking", -1, on, [globe], { start($0, unlocking: true); systems[$0].asksForPassword = true }),
        ("FN, or the keyboard is put away", -1, on, [globe], { all[$0].cancelSwitch() }),
        ("the Globe key again, for a password", -1, on, [globe], { systems[$0].asksForPassword = true; all[$0].cycleNextInputSource() }),
        ("the shortcuts are turned off meanwhile", -1, on, [globe], { systems[$0].hotKeys = off }),
    ]
    for (i, scene) in scenes.enumerated() {
        let system = FakeSystem(), sources = OPDInputSourceManager()
        system.job = scene.job; system.hotKeys = scene.hotKeys
        sources.system = system.system; sources.refresh()
        sources.sendSwitchKey = { sent[i].append($0) }
        sent.append([]); all.append(sources); systems.append(system)
        start(i); scene.after(i)
    }
    wait(2.4)   // long enough for a third key
    for (i, scene) in scenes.enumerated() { check(sent[i] == scene.want, "\(scene.what): the keys sent are \(sent[i].map { $0.rawValue }), not \(scene.want.map { $0.rawValue })") }
    for (what, then) in [("Globe's work is not known", [next]), ("Globe's work is not known, the shortcuts are off", [])] as [(String, [WujiSwitch])] {
        let i = scenes.firstIndex { $0.what == what }!
        for _ in 0..<2 {   // two more wishes, each for itself
            systems[i].chosen = []
            start(i); wait(0.05); all[i].cancelSwitch()
            check(sent[i] == then && systems[i].chosen == (then.isEmpty ? [notThere.id] : []), "\(what), that it changed nothing is not remembered: \(sent[i].map { $0.rawValue }), by name \(systems[i].chosen)")
        }
        systems[i].job = 1
        start(i); all[i].cancelSwitch()
        check(sent[i] == [globe], "\(what), then it is set to switching, and not tried: \(sent[i].map { $0.rawValue })")
    }
    systems[2].installed = [abc, pinyin]; all[2].refresh(); start(2); all[2].cancelSwitch()
    check(sent[2] == [WujiSwitchToLast], "only Control+Space is on, for two: \(sent[2].map { $0.rawValue })")
    check(all[0].lacksKey && !all[1].lacksKey && !all[6].lacksKey, "whether the menu says that a shortcut must be turned on")
    print("ok  the Globe key: \(scenes.count) settings and interruptions, no key the system has no use for, and none sent twice")
}

/// Dark, or turned, with a finger on Backspace whose lift nobody tells of: on the lock screen and at the login window too.
@MainActor
func lockScreenLetsGo() {
    let k = Keyboard(onLockScreen: true)
    k.controller.start()
    for (what, center, name) in [("dark", NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification),
                                 ("turned", NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] as [(String, NotificationCenter, Notification.Name)] {
        k.touch(.began, 1, "bs"); wait(0.7)
        check(k.device.take().count > 2, "Backspace held on the lock screen does not repeat")
        center.post(name: name, object: nil); wait(0.1)
        _ = k.device.take(); wait(0.4)
        k.expect("\(what), with a finger on Backspace: no more of it", [])
        check(!k.view.isTyping, "\(what): the finger still counts")
    }
}

/// One tap for each finger that lands on a key or on a button of the top bar, and none for anything else.
@MainActor
func keyTaps(_ k: Keyboard) {
    let view = k.view, was = WujiKeyTap.tap, saved = UserDefaults.standard.object(forKey: "KbdHaptic")
    var taps = 0
    WujiKeyTap.isOn = true   // whatever a run that broke off has left
    WujiKeyTap.tap = { taps += 1 }
    defer { WujiKeyTap.tap = was; k.controller.onTouched = nil }
    func expect(_ n: Int, _ what: String, line: UInt = #line) {
        check(taps == n, "\(what): \(taps) taps, not \(n)", line: line)
        print("ok  \(what): \(n) taps"); taps = 0
    }
    func lift(_ fingers: (Int, String)...) { for (n, id) in fingers { k.touch(.ended, n, id) }; k.wait50 { !view.isTyping }; _ = k.device.take() }

    for id in ["a", "space", "ret", "globe", "arr_l", "cmd_l", "fn", "layer_l"] {
        k.touch(.began, 1, id); expect(1, "\(id) goes down")
        lift((1, id)); expect(0, "... and up")
        if id == "cmd_l" { k.tap("cmd_l"); k.controller.releaseKeys() }
        if view.currentLayer != .letters { view.currentLayer = .letters }
    }
    k.touch(.began, 1, "bs"); wait(0.8); check(k.device.count > 4, "Backspace does not repeat"); lift((1, "bs")); expect(1, "Backspace held on, which repeats")
    k.touch(.began, 1, "a"); k.touch(.began, 2, "l", besides: [(1, "a")]); expect(2, "two fingers"); lift((1, "a"), (2, "l"))
    k.touch(.ended, 3, "a"); expect(1, "down and up in one event"); lift()
    taps = 0; k.touch(.began, 1, at: NSPoint(x: -5, y: -5)); k.touch(.ended, 1, at: NSPoint(x: -5, y: -5)); expect(0, "beside the keys")
    let crack = NSPoint(x: (view.cells.first { $0.spec.id == "a" }!.frame.maxX + view.cells.first { $0.spec.id == "s" }!.frame.minX) / 2, y: k.center("a").y)
    k.touch(.began, 2, at: crack); k.touch(.ended, 2, at: crack); k.wait50 { k.device.count == 2 }
    check(k.device.count == 2, "between two keys: \(k.device.count) reports, not one letter"); expect(1, "between two keys, which types one of them"); lift()
    k.device.failNext(1); k.touch(.began, 1, "fn"); expect(0, "FN that the system does not take"); lift((1, "fn"))
    wait(0.3); k.tap("a"); _ = k.device.take(); expect(0, "the mouse")

    k.controller.onTouched = { fn in if !fn { view.takesTouches = false } }   // as when another program has come to the front
    k.touch(.began, 1, "a"); expect(0, "a key that only puts the keyboard away")
    k.controller.onTouched = nil; view.takesTouches = true

    for (page, count, composing) in [(.letters, 16, false), (.letters, 16, true), (.numbers, 16, false), (.symbols, 22, false)] as [(OPDKeyboardLayer, Int, Bool)] {
        func nine() { view.isNine = true; view.currentLayer = page; view.isComposing = composing }
        nine()
        let ids = view.cells.filter { $0.spec.role != .spacer }.map(\.spec.id), column = view.columnRect
        check(ids.count == count && !column.isEmpty, "the nine keys, \(page): \(ids)")
        for id in ids {
            let at = k.center(id)   // it may be gone by the time the finger lifts
            k.touch(.began, 1, at: at); check(taps == 1, "nine keys, \(id): \(taps) taps")
            k.touch(.ended, 1, at: at); lift(); nine(); taps -= 1
        }
        k.touch(.began, 1, at: NSPoint(x: column.midX, y: column.midY)); k.touch(.ended, 1, at: NSPoint(x: column.midX, y: column.midY))
        expect(0, "\(page) of the nine keys, all \(ids.count) once each\(composing ? ", with pinyin" : ""), and the column")
    }
    view.currentLayer = .letters; view.isNine = false; k.controller.releaseKeys(); _ = k.device.take()

    func top(_ phase: NSTouch.Phase, _ place: NSPoint) {
        let event = FakeTouches(), hears = k.bar.gestureRecognizers.first!
        event.fingers = [FakeTouch(1, place, phase)]
        if phase == .began { hears.touchesBegan(with: event) } else { hears.touchesEnded(with: event) }
    }
    for id in ["tb_esc", "tb_tab"] { top(.began, k.middle(id)); expect(1, "\(id) in the top bar"); top(.ended, k.middle(id)); expect(0, "... and up"); lift() }
    top(.began, NSPoint(x: -5, y: -5)); top(.ended, NSPoint(x: -5, y: -5)); expect(0, "beside the buttons")
    wait(0.2); k.button("tb_esc"); expect(0, "a button and the mouse"); lift()
    view.isNine = true; k.bar.isNine = true; let fn = k.middle("tb_fn")
    top(.began, fn); k.expect("FN in the nine keys' top bar goes down with the finger", [fnDown]); expect(1, "FN in the top bar"); check(view.isTyping, "its finger does not count")
    top(.ended, fn); k.expectSoon("and up with it", [fnUp]); expect(0, "... and up"); lift()
    wait(0.3); k.device.failNext(1); top(.began, fn); expect(0, "FN in the top bar that the system does not take"); top(.ended, fn); lift()
    wait(0.3); k.button("tb_fn") { k.expect("FN by mouse", [fnDown]) }; k.expectSoon("and up", [fnUp]); expect(0, "FN and the mouse"); lift()
    k.bar.isNine = false; view.isNine = false; k.controller.releaseKeys(); _ = k.device.take()

    WujiKeyTap.isOn = false
    k.touch(.began, 1, "a"); expect(0, "switched off"); lift((1, "a"))
    check(UserDefaults.standard.object(forKey: "KbdHaptic") as? Bool == false, "switched off, and nobody remembers")
    WujiKeyTap.isOn = true; UserDefaults.standard.set(saved, forKey: "KbdHaptic")
}

@MainActor
func runAll() {
    let k = Keyboard()
    k.expect("connect releases all three reports", [noKeys, [2, 0, 0], fnUp])
    wait(0.5)   // AppKit's first run loop turns are slow

    // Watchdog: a second bridge holds a key and says nothing more; the rest of the test runs meanwhile.
    let silent = FakeDevice()
    let silentBridge = OPDTouchBridge(open: silent.open)
    silentBridge.connect()
    _ = silent.take()
    check(silentBridge.sendKeyStateMods(0, keys: [OPDHidKey.a]), "held key was refused")

    k.tap("a")
    k.expect("a", [press(0, 0x04), noKeys])
    k.tap("space")
    k.expect("space", [press(0, 0x2c), noKeys])
    k.tap("arr_l")
    k.expect("left arrow", [press(0, 0x50), noKeys])

    let shift = k.view.cells.first { if case .modifier(OPDHidMod.shift, _, _) = $0.spec.role { return true } else { return false } }!.spec.id
    k.tap(shift)
    k.expect("Shift alone, English", [[1, 2, 0, 0, 0, 0, 0, 0, 0], noKeys])
    k.tap("a"); k.tap("a")
    k.expect("Shift applies to one key", [press(2, 0x04), noKeys, press(0, 0x04), noKeys])

    k.view.isChineseActive = true
    k.tap(shift)
    k.expect("Shift alone, Chinese, sends nothing", [])
    k.tap("a")
    k.expect("Shift+a, Chinese", [press(2, 0x04), noKeys])
    k.view.isChineseActive = false

    k.tap("cmd_l"); _ = k.device.take()
    k.tap("c"); k.tap("c")
    k.expect("sticky Cmd+C, then c", [press(8, 0x06), noKeys, press(0, 0x06), noKeys])

    k.mouse(.leftMouseDown, k.center("ctrl_l"))
    k.mouse(.leftMouseDragged, k.center("c"))
    k.mouse(.leftMouseUp, k.center("c"))
    k.wait50 { !k.view.isTyping }
    let slide = k.device.take()
    check(slide.contains(press(1, 0x06)) && slide.last == noKeys, "Ctrl slide to C: \(hex(slide))")
    print("ok  slide from Ctrl to C: \(hex(slide))")

    k.view.sendComboTap(mods: OPDHidMod.ctrl | OPDHidMod.cmd, usage: OPDHidKey.f)
    k.expectSoon("Ctrl+Cmd+F from the menu", [press(9, 0x09), noKeys])

    k.tap("layer_l")
    let one = k.view.cells.first { if case .character(OPDHidKey.num1, false, "1", _, _, _, _, _) = $0.spec.role { return true } else { return false } }!.spec.id
    k.tap(one)
    k.expect("1", [press(0, 0x1e), noKeys])
    let from = k.center(one)
    k.mouse(.leftMouseDown, from)
    k.mouse(.leftMouseDragged, NSPoint(x: from.x, y: from.y + 22))
    k.mouse(.leftMouseUp, NSPoint(x: from.x, y: from.y + 22))

    k.expectSoon("1 flicked down is !", [press(2, 0x1e), noKeys])
    k.tap("layer_l")

    // What the keyboard that comes up by itself goes by (WujiAutoKeyboard.swift).
    check(!k.view.isTyping, "typing, with no finger on the keys")
    k.down("a"); check(k.view.isTyping, "a held key is not typing")
    k.up("a"); k.wait50 { !k.view.isTyping }
    check(!k.view.isTyping, "still typing after the key went up")
    k.expect("a, looked at while held", [press(0, 0x04), noKeys])
    var asked: [Bool] = []
    k.controller.onAsked = { asked.append($0) }
    k.controller.hide()
    check(asked == [false], "hiding a hidden keyboard was not reported: \(asked)")
    k.controller.onAsked = nil
    _ = k.device.take()

    k.down("bs"); wait(0.9); k.up("bs"); k.wait50 { !k.view.isTyping }
    let deletes = k.device.take()
    let presses = deletes.filter { $0 == press(0, 0x2a) }.count
    check(presses >= 5 && deletes.count == presses * 2 && deletes.last == noKeys, "Backspace repeat: \(hex(deletes))")
    wait(0.2)
    check(k.device.take().isEmpty, "Backspace went on after the finger left")
    print("ok  Backspace held 0.9 s: \(presses) presses, each released")

    let late = sentAfterHiding(k)
    check(late.isEmpty, "keyboard put away:\n  " + late.joined(separator: "\n  "))
    print("ok  nothing begun before the keyboard was put away is sent after it")

    k.down("cmd_l")
    k.expect("Cmd held", [[1, 8, 0, 0, 0, 0, 0, 0, 0]])
    k.controller.screenParametersChanged()
    k.expect("rotation while Cmd is held", [noKeys])
    k.up("cmd_l")
    k.expectSoon("finger up after the rotation", [])
    k.down("a"); k.controller.screenParametersChanged(); k.up("a")
    k.expectSoon("letter held through a rotation is dropped", [])
    k.tap("a")
    k.expect("a after the rotation", [press(0, 0x04), noKeys])

    k.bridge.sendConsumerTap(0x029d)
    k.expectSoon("Globe", [[2, 0x9d, 0x02], [2, 0, 0]])

    check(k.bridge.sendKeyStateMods(0, keys: [OPDHidKey.a]), "press refused")
    k.device.failNext(1)
    check(!k.bridge.clearAllKeys(), "a failed release was reported as sent")
    wait(0.35)
    k.expect("failed release is sent again", [press(0, 0x04), noKeys])
    k.device.failNext(1)
    check(!k.bridge.sendKeyStateMods(0, keys: [OPDHidKey.a]), "a failed press was reported as sent")
    k.expect("failed press ends released", [noKeys])

    fnLine(k)
    fnKey(k)
    fnAndOtherFingers(k)
    keysAfterFn(k)
    heldWhileOtherThings(k)
    liftsThatGetLost(k)
    passwords(k)
    keysThatOverlap(k)
    waysToSwitch(k)
    afterUnlocking(k)
    globeKey()
    lockScreenLetsGo()
    keyTaps(k)

    let button = OPDEdgeCapsuleDragView(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
    // In a window, never shown: without one it takes the mouse's place for every point.
    let home = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 48, height: 48), styleMask: .borderless, backing: .buffered, defer: true)
    home.isReleasedWhenClosed = false
    home.contentView!.addSubview(button)
    var did: [String] = []
    button.onTap = { did.append("tap") }
    button.onDragDelta = { _, ended in did.append(ended ? "dropped" : "moved") }
    button.handleDirectDown(localPt: .zero); wait(0.4); button.handleDirectUp(cancelled: false)
    check(did == ["tap"], "the floating button, touched: \(did)")
    did = []
    button.handleDirectDown(localPt: .zero); button.handleDirectMove(localPt: NSPoint(x: 30, y: 0)); button.handleDirectUp(cancelled: false)
    check(did == ["moved", "dropped"], "the floating button, dragged: \(did)")
    // The mouse events AppKit makes of a finger: the press at once, the lift only when the finger has left.
    func mouse(_ type: NSEvent.EventType) { if type == .leftMouseDown { button.mouseDown(with: click(type, .zero)) } else { button.mouseUp(with: click(type, .zero)) } }
    for upFirst in [true, false] {
        did = []
        button.handleDirectDown(localPt: .zero); mouse(.leftMouseDown); wait(0.4)
        if upFirst { mouse(.leftMouseUp) }
        button.handleDirectUp(cancelled: false)
        if !upFirst { wait(0.2); mouse(.leftMouseUp) }
        check(did == ["tap"], "the floating button, held for a while: \(did)")
    }
    wait(0.2); did = []
    mouse(.leftMouseDown); mouse(.leftMouseUp)
    check(did == ["tap"], "the floating button, clicked: \(did)")
    print("ok  the floating button: tap, long press, click, drag")

    let real = FakeDevice()
    nonisolated(unsafe) var tries = 0
    let refused = OPDTouchBridge(open: { tries += 1; return tries == 1 ? nil : real.open() })
    check(!refused.connect() && !refused.sendKeyStateMods(0, keys: [4]) && refused.connect(), "refused device, then accepted")
    check(real.take() == [noKeys, [2, 0, 0], fnUp], "refused device was not released first")
    print("ok  refused device is tried again")

    let held = CACurrentMediaTime()
    k.down("cmd_l")
    var log = silent.takeTimed()
    while log.count < 2 && CACurrentMediaTime() - held < 4 { wait(0.05); log += silent.takeTimed() }
    check(log.map { $0.bytes } == [press(0, 0x04), noKeys], "watchdog: \(hex(log.map { $0.bytes }))")
    let gap = log[1].time - log[0].time
    check(gap > 2.9 && gap < 3.3, "watchdog after \(gap) s")
    print(String(format: "ok  watchdog releases after %.2f s", gap))
    wait(max(0, 3.4 - (CACurrentMediaTime() - held)))
    let beats = k.device.take()
    check(beats.count >= 3 && beats.allSatisfy { $0 == [1, 8, 0, 0, 0, 0, 0, 0, 0] }, "Cmd held 3.4 s: \(hex(beats))")
    print("ok  Cmd really held 3.4 s stays down: \(beats.count) reports")
    k.up("cmd_l")

    check(NSApp.windows.allSatisfy { !$0.isVisible }, "the test opened a window")
}

/// Child process: holds Cmd+A or FN until SIGTERM, or ends by itself as the app does. Writes the reports to stdout as they are sent;
/// the first `refusals` after the press are not taken.
func hold(_ what: String, refusals: Int, quits: Bool) -> Never {
    let down = what == "FN" ? fnDown : press(8, 0x04)
    nonisolated(unsafe) var left = 0
    let bridge = OPDTouchBridge(open: { { bytes in
        let refused = left > 0
        FileHandle.standardOutput.write(Data(((refused ? "refused" : hex([bytes])) + "\n").utf8))
        if refused { left -= 1 }
        if bytes == down { left = refusals }
        return refused ? kIOReturnNotReady : kIOReturnSuccess
    } })
    bridge.releaseKeysOnExitSignals()
    bridge.connect()
    if what == "FN" { bridge.pressFn() } else { bridge.sendKeyStateMods(8, keys: [OPDHidKey.a]) }
    if quits { bridge.releaseBeforeExit(); exit(0) }
    while true { sleep(10) }   // a busy main thread must not matter
}

func testTermination(_ what: String, _ down: [UInt8], _ up: [UInt8], refusals: Int = 0, quits: Bool = false) {
    let child = Process(), out = Pipe(), start = CACurrentMediaTime()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["hold", what, String(refusals), quits ? "quits" : "waits"]
    child.standardOutput = out
    try! child.run()
    var text = ""
    while !text.contains(hex([down])) { text += String(decoding: out.fileHandleForReading.availableData, as: UTF8.self) }
    if !quits { child.terminate() }
    text += String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    child.waitUntilExit()
    let lines = text.split(separator: "\n").map(String.init), how = quits ? "quitting" : "SIGTERM", took = CACurrentMediaTime() - start
    let want = refusals > 10 ? [String](repeating: "refused", count: 10) : [String](repeating: "refused", count: refusals) + [hex([up])]
    check(Array(lines.dropFirst(4)) == want && child.terminationStatus == 0 && took < 5, "\(how): \(lines) status \(child.terminationStatus) after \(took) s")
    print("ok  \(how) with \(what) held, \(refusals) refusals: \(lines.suffix(2).joined(separator: " | "))")
}

@main
struct HidSendTest {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let args = CommandLine.arguments
        if args.count == 5 && args[1] == "hold" { hold(args[2], refusals: Int(args[3])!, quits: args[4] == "quits") }
        if args.count == 2 && args[1] == "taps" {   // only these
            _ = NSApplication.shared
            MainActor.assumeIsolated { let k = Keyboard(); wait(0.5); _ = k.device.take(); keyTaps(k); check(NSApp.windows.allSatisfy { !$0.isVisible }, "the test opened a window") }
            return print("PASS: key taps")
        }
        for (refusals, quits) in [(0, false), (1, false), (1, true), (99, false)] {
            testTermination("Cmd+A", press(8, 0x04), noKeys, refusals: refusals, quits: quits)
            testTermination("FN", fnDown, fnUp, refusals: refusals, quits: quits)
        }
        _ = NSApplication.shared
        MainActor.assumeIsolated { runAll() }
        print("PASS: hid_send_test")
    }
}
