// SPDX-License-Identifier: BSD-2-Clause-Patent
// End-to-end offscreen tests for T478 Step 2 nine-key keyboard (tables-4.md + ruling-479.md 1-8 + suggestion 5).
// Uses real OPDKeyboardController, OPDMultiTouchKeyView, OPDTopBarView, OPDCandidateBarView, WujiNineColumn, WujiNine, and real WujiEngine + librime
// (plus a controllable FakeEngine for deterministic timeouts, startup races, and crash-guard checks). Opens no window, posts no real events.

import AppKit
import Carbon.HIToolbox

nonisolated(unsafe) var asksForPassword = false
nonisolated(unsafe) var currentFrontPid: pid_t = 100
func FakeIsSecureEventInputEnabled() -> Bool { asksForPassword }

/// Captures both CGEvent direct writes (nine keys) and HID reports (26 keys + fn) in arrival order.
final class FakeApp: @unchecked Sendable {
    static let shared = FakeApp()
    private let lock = NSLock()
    private var log: [String] = []
    private var chunkCount = 0
    private(set) var textOnLift = 0
    var onDirectEvent: ((Int) -> Void)?

    var output: String { lock.withLock { log.joined() } }
    var items: [String] { lock.withLock { log } }
    func clear() { lock.withLock { log = []; chunkCount = 0; onDirectEvent = nil } }

    func hidKey(_ mods: UInt8, _ usage: UInt8) {
        lock.withLock {
            if usage >= 4 && usage <= 29 {
                let s = String(UnicodeScalar(UInt8(97 + usage - 4)))
                log.append(mods & 2 != 0 ? s.uppercased() : s)
            } else if usage == OPDHidKey.num1 { log.append("1") }
            else if usage == OPDHidKey.space { log.append(" ") }
            else if usage == OPDHidKey.backspace { log.append("⌫") }
            else if usage == OPDHidKey.enter { log.append(mods & 2 != 0 ? "⇧⏎" : "⏎") }
            else if usage == OPDHidKey.escape { log.append("⎋") }
        }
    }

    static func post(_ event: CGEvent) { shared.got(event) }
    private func got(_ event: CGEvent) {
        var hook: ((Int) -> Void)?, n = 0
        lock.withLock {
            var units = [UniChar](repeating: 0, count: 64), count = 0
            event.keyboardGetUnicodeString(maxStringLength: 64, actualStringLength: &count, unicodeString: &units)
            if event.type != .keyDown { if count > 0 { textOnLift += 1 }; return }
            let key = Int(event.getIntegerValueField(.keyboardEventKeycode)), f = event.flags
            let shift = f.contains(.maskShift) ? "⇧" : "", cmd = f.contains(.maskCommand) ? "⌘" : "", opt = f.contains(.maskAlternate) ? "⌥" : ""
            switch key {
            case 0: log.append(String(decoding: units.prefix(count), as: UTF16.self)); chunkCount += 1; n = chunkCount
            case kVK_Delete: log.append(opt + "⌫")
            case kVK_Return: log.append(shift + "⏎")
            case kVK_Space: log.append(" ")
            case kVK_Escape: log.append("⎋")
            case kVK_LeftArrow: log.append(shift + "←")
            case kVK_RightArrow: log.append(shift + "→")
            case kVK_UpArrow: log.append(shift + "↑")
            case kVK_DownArrow: log.append(shift + "↓")
            case kVK_ANSI_Z where f.contains(.maskCommand): log.append("⌘Z")
            case kVK_ANSI_V where f.contains(.maskCommand): log.append("⌘V")
            default: log.append(cmd + shift + "<\(key)>")
            }
            hook = onDirectEvent
        }
        hook?(n)
    }
}

nonisolated(unsafe) var checks = 0, failures = 0
func check(_ ok: Bool, _ msg: String, line: UInt = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL [line \(line)]: \(msg)") } else { print("ok \(msg)") }
}

@MainActor func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
@MainActor @discardableResult func wait(upTo seconds: Double, _ cond: () -> Bool) -> Bool {
    let end = CACurrentMediaTime() + seconds
    while !cond() { if CACurrentMediaTime() > end { return false }; wait(0.004) }
    return true
}

/// Controllable fake engine for deterministic ruling 1/2/4/5/8 tests.
final class FakeNineEngine: @unchecked Sendable, WujiNineEngine {
    var onSnapshot: (@MainActor (UInt64, OPDCandidateSnapshot) -> Void)?
    var epoch: UInt64 = 0, startCalls = 0, clearCalls = 0, shutdownCalls = 0, isSecret = false
    var pendingStart: ((String?) -> Void)?
    var hangOps = false, opsAfterHang: [String] = []
    var gen: UInt64 = 0
    var composing = false, firstCand = "你好"
    var startResult: String? = nil, autoFinishStart = true

    private var turn = WujiTurn()
    var sent: [WujiTicket] = []
    var frozen = false, resumed = 0
    var pending: [@MainActor () -> Void] = []
    func advance(_ t: WujiTurn, clear: Bool, ordered: Bool) {
        if ordered && frozen {
            pending.append { if self.turn.epoch < t.epoch { self.turn = t } }
            return
        }
        turn = t; epoch = t.epoch
        if clear { composing = false; clearCalls += 1 }
    }
    func start(epoch ep: UInt64, _ done: @escaping @MainActor (UInt64, String?) -> Void) {
        startCalls += 1
        if autoFinishStart { DispatchQueue.main.async { MainActor.assumeIsolated { done(ep, self.startResult) } } }
        else { pendingStart = { err in DispatchQueue.main.async { MainActor.assumeIsolated { done(ep, err) } } } }
    }
    func send(_ op: WujiNineOp, ticket t: WujiTicket, done: @escaping @MainActor (Bool) -> Void) {
        sent.append(t)
        if frozen {
            pending.append {
                let ok = self.turn == t.turn && t.writable && currentFrontPid == t.pid
                if ok { self.resumed += 1 }
                done(ok)
            }
            return
        }
        if hangOps {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard t.turn == self.turn else { return done(false) }
                self.opsAfterHang.append("leaked")
                WujiWriter.write("LEAK"); done(true)
            }
            return
        }
        let ep = t.turn.epoch
        defer { DispatchQueue.main.async { done(true) } }
        guard t.turn == turn else { return }
        switch op {
        case .key(_, let u) where (0x5A...0x61).contains(u):
            composing = true; gen &+= 1
            let snap = OPDCandidateSnapshot(isComposing: true, preedit: "ni hao", candidates: [firstCand, "泥嚎"], generation: gen, syllables: ["ni", "mi"])
            DispatchQueue.main.async { self.onSnapshot?(ep, snap) }
        case .endWord:
            if composing { composing = false; WujiWriter.write(firstCand); gen &+= 1; DispatchQueue.main.async { self.onSnapshot?(ep, .empty) } }
        case .mark(let m):
            if composing { composing = false; WujiWriter.write(firstCand) }
            WujiWriter.write(m); gen &+= 1; DispatchQueue.main.async { self.onSnapshot?(ep, .empty) }
        default:
            gen &+= 1; DispatchQueue.main.async { self.onSnapshot?(ep, .empty) }
        }
    }
    func shutdown() { shutdownCalls += 1 }
}

/// Test harness wrapping real OPDKeyboardController + fake HID transport + fake input source manager.
@MainActor
final class Harness {
    let abc = "com.apple.keylayout.ABC", pinyin = "com.apple.inputmethod.SCIM.ITABC", legacy = "org.unixnu.inputmethod.OPDRime.Pinyin"
    var installed: [String], current: String, selectCalls: [String] = [], refuseSelect = false
    var fnEvents: [UInt8] = [], pollCount = 0
    private var lastHidKey: UInt8 = 0
    let controller: OPDKeyboardController

    init(makeEngine: @escaping () -> WujiNineEngine, crashGuard: String? = nil, installed: [String]? = nil, current: String? = nil, pace: Double = 0.05) {
        self.installed = installed ?? [abc, pinyin]
        self.current = current ?? pinyin
        var me: Harness!
        let bridge = OPDTouchBridge(open: {
            return { bytes in
                DispatchQueue.main.async { MainActor.assumeIsolated { me.gotHid(bytes) } }
                return kIOReturnSuccess
            }
        })
        bridge.connect()
        controller = OPDKeyboardController(bridge: bridge, makeEngine: makeEngine, crashGuard: crashGuard)
        me = self
        controller.showEdgeCapsule = false
        controller.nine.pace = pace
        controller.nine.isAllowed = { true }
        controller.nine.onPollPassword = { [weak self] in self?.pollCount += 1 }
        controller.inputSources.system = OPDSwitchSystem(
            globeJob: { 0 }, hotKeys: { [:] }, front: { currentFrontPid }, asksForPassword: { asksForPassword },
            focus: { $0(nil, !asksForPassword) },
            sources: { [unowned self] in
                self.installed.filter { !OPDInputSourceManager.isLegacyNine($0) }.map {
                    OPDInputSourceItem(id: $0, localizedName: $0, shortName: $0 == self.abc ? "ABC" : "简体拼音", isChinese: $0 != self.abc, isSelected: $0 == self.current)
                }
            },
            selectedID: { [unowned self] in self.current },
            select: { [unowned self] id in
                self.selectCalls.append(id)
                guard !self.refuseSelect else { return false }
                self.current = id
                DispatchQueue.main.async { self.controller.inputSources.refresh() }
                return true
            }
        )
        controller.start()
        controller.inputSources.stop()
        controller.show(animated: false)
        // Ensure valid frame even without an inner display on headless Mac
        controller.keyView.frame = NSRect(x: 4, y: 4, width: 500, height: 260)
        controller.keyView.rebuildLayout()
        controller.nine.isShown = true
        wait(0.02)
    }

    private func gotHid(_ bytes: [UInt8]) {
        if bytes[0] == 3 { fnEvents.append(bytes[1]); return }
        guard bytes[0] == 1 else { return }
        defer { lastHidKey = bytes[3] }
        if bytes[3] != 0 && bytes[3] != lastHidKey { FakeApp.shared.hidKey(bytes[1], bytes[3]) }
    }

    func setLegacySelected() { current = legacy; controller.inputSources.refresh(); wait(0.02) }
    func tapKey(_ id: String, down: Bool = true, up lift: Bool = true) {
        guard let cell = controller.keyView.cells.first(where: { $0.spec.id == id }) else { check(false, "missing key \(id)"); return }
        let pt = NSPoint(x: cell.frame.midX, y: cell.frame.midY)
        let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: controller.keyView.convert(pt, to: nil), modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: controller.keyView.convert(pt, to: nil), modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        if down { controller.keyView.mouseDown(with: ev) }; if lift { controller.keyView.mouseUp(with: up) }
    }
}

@MainActor
func testRealEngineAndTables(_ engineDir: String, _ dictionary: String, _ words: String) {
    FakeApp.shared.clear(); asksForPassword = false; currentFrontPid = 100
    var createdEngine: WujiEngine?
    let h = Harness(makeEngine: {
        let e = WujiEngine(dictionary: dictionary, words: words, engineDir: engineDir)
        createdEngine = e; return e
    }, pace: 0.2)
    let c = h.controller, kv = c.keyView

    // Enter nine keys: zero system input source switches!
    let selBefore = h.selectCalls.count
    c.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 5) { c.nine.isOn && kv.isNine }, "real engine enters nine keys")
    check(kv.window?.title == "九宫格", "T3: desktop window distinguishes the idle nine keys")
    check(h.selectCalls.count == selBefore && h.current == h.pinyin, "entering nine keys did NOT switch system IME")

    // Type 64426 -> candidate bar shows 你好, left column shows syllables
    for id in ["n6", "n4", "n4", "n2", "n6"] { h.tapKey(id) }
    check(wait(upTo: 2) { c.nine.snapshot.isComposing && c.nine.snapshot.candidates.first == "你好" }, "64426 produces 你好 (got \(c.nine.snapshot.candidates.prefix(3)))")
    check(kv.window?.title == "九宫格选字", "T3: window indicates composition without recording content")
    check(c.column.items.contains("ni") && !c.candidateBar.isHidden, "left column shows syllables & candidate bar visible")

    // Pick syllable 'ni', then undo syllable with Backspace, then pick 'ni' again
    let niIdx = c.column.items.firstIndex(of: "ni")!
    let genBefore = c.nine.snapshot.generation
    c.column.onPick?(niIdx)
    check(wait(upTo: 2) { c.nine.snapshot.generation != genBefore && c.nine.snapshot.preedit.contains("ni") }, "syllable pick 'ni' applied")
    let genPick = c.nine.snapshot.generation
    h.tapKey("bs")
    check(wait(upTo: 2) { c.nine.snapshot.generation != genPick && c.column.items.contains("ni") }, "Backspace undid chosen syllable")

    // Space commits first candidate '你好' and stays on letters page
    h.tapKey("space")
    check(wait(upTo: 2) { !c.nine.snapshot.isComposing && FakeApp.shared.output == "你好" }, "Space commits 你好 (got '\(FakeApp.shared.output)')")

    // Return while composing commits raw pinyin; Return idle sends Return; newline sends ⇧⏎
    FakeApp.shared.clear()
    for id in ["n6", "n4"] { h.tapKey(id) }
    check(wait(upTo: 2) { c.nine.snapshot.isComposing }, "64 composing")
    h.tapKey("ret")
    check(wait(upTo: 2) { !c.nine.snapshot.isComposing && !FakeApp.shared.output.isEmpty && !FakeApp.shared.output.contains("⏎") }, "Return while composing commits raw pinyin ('\(FakeApp.shared.output)')")
    FakeApp.shared.clear()
    h.tapKey("ret"); h.tapKey("newline")
    check(wait(upTo: 2) { FakeApp.shared.output == "⏎⇧⏎" }, "idle Return and 换行 send ⏎⇧⏎ ('\(FakeApp.shared.output)')")

    // @# marks row (state H): opens, Backspace keeps it open, picking mark writes mark & closes
    h.tapKey("n1")
    check(kv.showsMarks, "@# opens marks row")
    FakeApp.shared.clear()
    h.tapKey("bs")
    check(wait(upTo: 2) { FakeApp.shared.output == "⌫" } && kv.showsMarks, "Backspace keeps @# row open (tables-4 3H)")
    c.topBarDidTriggerAction(.mark("～"), anchorRectInScreen: .zero)
    check(wait(upTo: 2) { FakeApp.shared.output == "⌫～" } && !kv.showsMarks, "top bar mark writes ～ and closes @# row")
    h.tapKey("n1"); check(kv.showsMarks, "@# reopened"); c.focusMoved(); check(!kv.showsMarks, "focusMoved closes @# row")

    // 123 page: switching while composing commits first candidate; Space stays on 123 page; digits & left-column math write text
    FakeApp.shared.clear()
    for id in ["n6", "n4", "n4", "n2", "n6"] { h.tapKey(id) }
    check(wait(upTo: 2) { c.nine.snapshot.candidates.first == "你好" }, "composing before 123 switch")
    h.tapKey("digits")
    check(kv.currentLayer == .numbers && wait(upTo: 2) { FakeApp.shared.output == "你好" && !c.nine.snapshot.isComposing }, "123 commits first candidate first (tables-4 11B)")
    h.tapKey("5"); h.tapKey("space"); c.column.onPick?(1) // '+'
    check(kv.currentLayer == .numbers && wait(upTo: 2) { FakeApp.shared.output == "你好5 +" }, "123 digit, Space stays on 123, math column '+' ('\(FakeApp.shared.output)')")

    // Symbols page: 4 categories, Space stays on symbols page, marks write directly
    FakeApp.shared.clear()
    h.tapKey("symbols")
    check(kv.currentLayer == .symbols && c.column.items == ["常用", "英文", "数学", "括号"], "symbols page shows 4 categories")
    c.column.onPick?(2) // 数学
    check(kv.markSet == 2, "category switch to 数学")
    h.tapKey("mark14") // π
    h.tapKey("space")
    check(kv.currentLayer == .symbols && wait(upTo: 2) { FakeApp.shared.output == "π " }, "symbols page writes π and Space stays on symbols ('\(FakeApp.shared.output)')")
    h.tapKey("back")
    check(kv.currentLayer == .letters, "返回 goes back to letters page")

    // Top bar Esc / ⌘Z / ⌘V go via direct writer; fn goes via HID bridge
    FakeApp.shared.clear(); h.fnEvents = []
    c.topBarDidTriggerAction(.combo(mods: 0, usage: OPDHidKey.escape), anchorRectInScreen: .zero)
    c.topBarDidTriggerAction(.combo(mods: OPDHidMod.cmd, usage: OPDHidKey.z), anchorRectInScreen: .zero)
    c.topBarDidTriggerAction(.combo(mods: OPDHidMod.cmd, usage: OPDHidKey.v), anchorRectInScreen: .zero)
    check(wait(upTo: 2) { FakeApp.shared.output == "⎋⌘Z⌘V" }, "Esc/⌘Z/⌘V via direct writer ('\(FakeApp.shared.output)')")
    check(c.topBarFn(down: true), "top bar fn goes down")
    check(wait(upTo: 1) { h.fnEvents.contains(1) }, "fn sent via HID bridge")
    _ = c.topBarFn(down: false)
    check(wait(upTo: 1) { h.fnEvents.contains(0) }, "fn released via HID bridge")

    // Hide & show preserves composing pinyin; 26 键 leaves without switching system IME
    for id in ["n6", "n4", "n4", "n2", "n6"] { h.tapKey(id) }
    check(wait(upTo: 2) { c.nine.snapshot.isComposing }, "composing before hide")
    c.hide(animated: false); c.show(animated: false); c.nine.isShown = true
    check(c.nine.snapshot.isComposing, "hide/show preserves pinyin (tables-4 E1)")
    c.topBarDidTriggerAction(.nineKeys(false), anchorRectInScreen: .zero)
    check(wait(upTo: 2) { !c.nine.isOn && !kv.isNine }, "26 键 switches back to 26 keys")
    check(kv.window?.title == "26 键", "T3: desktop window distinguishes the restored 26 keys")
    check(h.selectCalls.count == selBefore && h.current == h.pinyin, "leaving nine keys did NOT switch system IME")

    // 0 ms alternating 26 -> 9 -> 中/英 -> 26 -> Globe -> 9 (Ruling 2)
    FakeApp.shared.clear()
    h.tapKey("a") // enqueues 26-key HID pulse (6ms hold + 4ms gap)
    c.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero) // 0 ms later!
    check(wait(upTo: 2) { c.nine.isOn && kv.isNine }, "0 ms 26->9 switch drained quickTapQueue")
    for id in ["n6", "n4", "n4", "n2", "n6"] { h.tapKey(id) }
    check(wait(upTo: 2) { c.nine.snapshot.candidates.first == "你好" }, "composing before 中/英")
    c.keyboardViewDidRequestGlobeTap() // 中/英: commits 你好 FIRST, then switches to 26 + ABC
    check(wait(upTo: 2) { !kv.isNine && h.current == h.abc }, "中/英 committed and switched to 26 + ABC")
    h.tapKey("b")
    check(wait(upTo: 2) { FakeApp.shared.output == "a你好b" }, "0 ms order exact: 'a你好b' (got '\(FakeApp.shared.output)')")
    c.keyboardViewDidRequestGlobeTap() // Globe returns directly to nine keys!
    check(wait(upTo: 2) { c.nine.isOn && kv.isNine }, "Globe from ABC returns to nine keys")

    // Mid-41-unit write abort on PID change via real WujiEngine.emit / canWrite (Ruling 3)
    FakeApp.shared.clear(); currentFrontPid = 100
    for _ in 0..<5 { for id in ["n6", "n4", "n4", "n2", "n6"] { h.tapKey(id) } } // 25-char preedit (>20 UTF-16 units)
    check(wait(upTo: 2) { c.nine.snapshot.preedit.replacingOccurrences(of: " ", with: "").utf16.count > 20 }, "long preedit > 20 units before PID abort")
    FakeApp.shared.onDirectEvent = { n in if n == 1 { currentFrontPid = 200 } }
    h.tapKey("ret") // commitRaw goes through WujiEngine.emit -> canWrite(ep, pid)
    check(wait(upTo: 2) { !c.nine.snapshot.isComposing && FakeApp.shared.output.utf16.count == 20 }, "real WujiEngine.canWrite aborts chunk 2 on PID change & clears composition (len=\(FakeApp.shared.output.utf16.count))")
    currentFrontPid = 100; FakeApp.shared.onDirectEvent = nil

    if let engine = createdEngine { testQueued(h, engine) }
    c.nine.shutdown()
}

@MainActor
func testRulingsWithFakeEngine() {
    FakeApp.shared.clear(); asksForPassword = false; currentFrontPid = 100
    let tmp = NSTemporaryDirectory() + "wuji-nine-test-\(getpid())"
    try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.trashItem(at: URL(fileURLWithPath: tmp), resultingItemURL: nil) }

    testStartAndTimeout(tmp)
    // Ruling 1: starting state, repeated taps ignored, 26-key still usable, cancel on lock/password/sleep, 8s startup timeout
    let eng1 = FakeNineEngine(); eng1.autoFinishStart = false
    let guardFile = tmp + "/guard1"
    let h1 = Harness(makeEngine: { eng1 }, crashGuard: guardFile, pace: 0.03)
    h1.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(h1.controller.nine.state == .starting && !h1.controller.keyView.isNine, "R1: enters starting, stays on 26 keys")
    check(FileManager.default.fileExists(atPath: guardFile), "R5: crash guard file written before start()")
    h1.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    h1.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(eng1.startCalls == 1, "R1: repeated taps during starting ignored (calls=\(eng1.startCalls))")
    FakeApp.shared.clear(); h1.tapKey("a")
    check(wait(upTo: 0.5) { FakeApp.shared.output == "a" }, "R1: 26-key typing works normally during starting")
    // Cancel during starting via lock: completing start later does NOT auto-switch
    h1.controller.nine.locked()
    eng1.pendingStart?(nil)
    wait(0.05)
    check(h1.controller.nine.state == .ready && !h1.controller.nine.isOn && !FileManager.default.fileExists(atPath: guardFile), "R1/R5: lock during starting cancels auto-switch & clears crash guard")

    // Ruling 1: 8s startup timeout (8 * 0.03 = 0.24s) + retry succeeds
    let engT = FakeNineEngine(); engT.autoFinishStart = false
    let hT = Harness(makeEngine: { engT }, pace: 0.03)
    hT.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.6) { if case .failed(let w) = hT.controller.nine.state { return w.contains("8 秒") }; return false }, "R1: 8s startup timeout fires & sets menuStatus")
    engT.autoFinishStart = true
    hT.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.5) { hT.controller.nine.isOn }, "R1: retry after startup timeout succeeds")

    // Ruling 2: 1.6s typing timeout drops queued tasks (no leaked text!) and recovers on retry
    let engH = FakeNineEngine()
    let hH = Harness(makeEngine: { engH }, pace: 0.05)
    hH.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.5) { hH.controller.nine.isOn }, "R2: ready before hang")
    FakeApp.shared.clear(); engH.hangOps = true
    hH.tapKey("n6")
    check(wait(upTo: 0.5) { !hH.controller.nine.isOn && hH.controller.nine.menuStatus?.contains("无响应") == true }, "R2: 1.6s timeout falls back to 26 keys")
    wait(0.35) // let delayed hang closure wake up
    check(engH.opsAfterHang.isEmpty && FakeApp.shared.output.isEmpty, "R2: stale tasks dropped after epoch bump (no leak)")
    engH.hangOps = false
    hH.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.5) { hH.controller.nine.isOn }, "R2: engine recovers on retry after timeout")

    // Ruling 4: 0.5s password enter/leave polling (both IsSecureEventInputEnabled & AX-only isForPassword), stops on isAtRest/hide
    let engP = FakeNineEngine()
    let hP = Harness(makeEngine: { engP }, pace: 0.05)
    hP.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.5) { hP.controller.nine.isOn }, "R4: on before password")
    hP.tapKey("n6"); check(wait(upTo: 0.5) { hP.controller.nine.snapshot.isComposing }, "R4: composing before password")
    let selP = hP.selectCalls.count; FakeApp.shared.clear()
    asksForPassword = true
    check(wait(upTo: 0.5) { !hP.controller.nine.isOn && !hP.controller.keyView.isNine }, "R4: 0.5s poll detects password entry")
    check(FakeApp.shared.output.isEmpty && hP.selectCalls.count == selP, "R4: password entry writes nothing & does NOT switch IME")
    asksForPassword = false
    check(wait(upTo: 0.5) { hP.controller.nine.isOn && hP.controller.keyView.isNine }, "R4: 0.5s poll detects password exit & returns to nine")
    // AX-only password (IsSecureEventInputEnabled stays false!)
    hP.controller.isForPassword = true
    check(!hP.controller.nine.isOn && !hP.controller.keyView.isNine, "R4: AX-only password hides nine keys immediately")
    hP.controller.isForPassword = false
    check(hP.controller.nine.isOn && hP.controller.keyView.isNine, "R4: leaving AX-only password restores nine keys")
    // Polling stops when isAtRest = true
    hP.controller.nine.isAtRest = true; wait(0.05); let pBefore = hP.pollCount; wait(0.15)
    check(hP.pollCount == pBefore, "R4: 0.5s polling stops when isAtRest (dark/locked/background)")
    hP.controller.nine.isAtRest = false; wait(0.12)
    check(hP.pollCount > pBefore, "R4: polling resumes on wake")
    // Polling stops when hidden
    hP.controller.nine.isShown = false; wait(0.05); let pHid = hP.pollCount; wait(0.15)
    check(hP.pollCount == pHid, "R4: 0.5s polling stops when hidden")

    // Ruling 4: lockKeyboard NEVER touches WujiNineEngine
    var lockEngineCreated = 0
    let lockKbd = OPDKeyboardController(bridge: OPDTouchBridge(open: { nil }), placeOnLockScreen: { _ in }, makeEngine: { lockEngineCreated += 1; return FakeNineEngine() })
    lockKbd.nine.isAllowed = { true }    // installed data must not affect lock-screen isolation
    lockKbd.nine.enter()
    check(lockEngineCreated == 0 && !lockKbd.nine.isAvailable && !lockKbd.nine.isOn, "R4: lockKeyboard never creates or touches WujiEngine")

    // Ruling 5: Crash guard file present on init blocks auto-start & reports menuStatus
    let crashPath = tmp + "/crashed"
    FileManager.default.createFile(atPath: crashPath, contents: Data("1".utf8))
    UserDefaults.standard.set(true, forKey: "KbdWantsNine")
    let engC = FakeNineEngine()
    let hC = Harness(makeEngine: { engC }, crashGuard: crashPath, pace: 0.05)
    wait(0.08)
    check(engC.startCalls == 0 && !hC.controller.nine.isOn && hC.controller.nine.menuStatus?.contains("异常退出") == true, "R5: crash guard prevents restart loop & reports menuStatus")
    hC.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.5) { hC.controller.nine.isOn && engC.startCalls == 1 }, "R5: manual tap retries and succeeds after crash guard")
    UserDefaults.standard.removeObject(forKey: "KbdWantsNine")

    // Ruling 8: Legacy OPDRime filtered from picker & prevented from running alongside new nine keys
    let engL = FakeNineEngine()
    let hL = Harness(makeEngine: { engL }, installed: ["com.apple.keylayout.ABC", "com.apple.inputmethod.SCIM.ITABC", "org.unixnu.inputmethod.OPDRime.Pinyin"], pace: 0.05)
    check(!hL.controller.inputSources.sources.contains { OPDInputSourceManager.isLegacyNine($0.id) }, "R8: legacy OPDRime filtered from picker sources")
    hL.controller.topBarDidTriggerAction(.nineKeys(true), anchorRectInScreen: .zero)
    check(wait(upTo: 0.5) { hL.controller.nine.isOn }, "R8: nine keys active")
    hL.current = hL.legacy
    check(!hL.controller.nine.isOn, "R8: isOn immediately false when legacy selected even before notification")
    hL.setLegacySelected() // auto-switches back to ABC!
    check(wait(upTo: 0.5) { hL.current == hL.abc }, "R8: selecting legacy OPDRime auto-switches to ABC")
    hL.refuseSelect = true; hL.setLegacySelected() // if system refuses ABC, stay 26 keys!
    check(!hL.controller.nine.isOn && hL.controller.nine.menuStatus?.contains("旧九宫格") == true, "R8: if ABC refused, disables new nine keys (no double commit)")
}

@main
struct NineTestMain {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        WujiWriter.frontPid = { currentFrontPid }
        let args = CommandLine.arguments
        MainActor.assumeIsolated {
            _ = NSApplication.shared
            testRulingsWithFakeEngine()
            testCells()
            testRealEngineAndTables(args[1], args[2], args[3])
        }
        print("\(failures == 0 ? "PASS" : "FAIL"): nine_test, \(checks) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}

@MainActor func testQueued(_ h: Harness, _ e: WujiEngine) {
    let c = h.controller, nine = c.nine, app = FakeApp.shared
    nine.pace = 0.6
    func drained() {
        let end = DispatchSemaphore(value: 0)
        e.run { _ in end.signal() }
        check(end.wait(timeout: .now() + 2) == .success, "T4: queue drained")
        wait(0.015)
    }
    func behind(_ act: () -> Void) {
        app.clear()
        let hold = DispatchSemaphore(value: 0)
        e.run { _ in _ = hold.wait(timeout: .now() + 2) }
        act(); hold.signal(); drained()
    }
    var completed: [UInt64] = []
    nine.onFinished = { completed.append($0) }
    nine.perform(.endWord)
    nine.perform(.pick(100, UInt64.max))
    drained()
    check(Set(completed).count == 2 && completed.count == 2, "T6: no-op end and expired candidate each finish once without snapshots")
    h.tapKey("n6"); drained()
    nine.perform(.mark("，")); drained()
    check(completed.count == 4 && Set(completed).count == 4 && app.items.count >= 2, "T6: settling and sending a mark finish once together")
    nine.onFinished = nil
    check(app.textOnLift == 0, "T4: key-up carries no text")
    behind { h.tapKey("bs"); currentFrontPid = 200 }
    check(app.items.isEmpty, "T4: queued backspace bound to original PID")
    currentFrontPid = 0
    behind { h.tapKey("ret") }
    check(app.items.isEmpty, "T4: PID zero is never a destination")
    currentFrontPid = 100
    behind { h.tapKey("ret"); c.focusMoved(); c.isForPassword = false }
    check(app.items.isEmpty, "T4: queued key cannot follow same-process focus")
    behind { h.tapKey("ret", up: false); currentFrontPid = 200; h.tapKey("ret", down: false) }
    check(app.items.isEmpty, "T4: target bound on down, not on lift")
    currentFrontPid = 100
    behind { h.tapKey("bs"); nine.isAtRest = true }
    check(app.items.isEmpty, "T4: no deletes in sleeping or inactive session")
    nine.isAtRest = false; c.isForPassword = false
    behind { h.tapKey("ret"); c.hide(animated: false) }
    check(app.items.isEmpty, "T4: hidden keyboard drops queued input")
    c.show(animated: false); nine.isShown = true; c.isForPassword = false
    app.clear(); c.focusMoved()
    h.tapKey("bs"); h.tapKey("ret"); wait(0.04)
    check(app.items.isEmpty, "T5: AX pending holds first key")
    c.isForPassword = false; drained()
    check(app.output == "⌫⏎", "T5: AX ordinary drains in order")
    app.clear(); c.focusMoved(); h.tapKey("ret"); wait(0.04); c.isForPassword = true; drained()
    check(app.items.isEmpty && !c.keyView.isNine, "T5: AX password discards first key")
    check(c.keyView.window?.title == "26 键", "T3: no candidate title in password mode")
    c.isForPassword = false; c.focusMoved(); app.clear()
    h.tapKey("ret"); wait(0.035)
    check(app.items.isEmpty && wait(upTo: 0.35) { app.output == "⏎" }, "T5: unknown AX waits at most 0.3 seconds")
    app.clear()
    behind { h.tapKey("n6"); asksForPassword = true }
    check(!nine.snapshot.isComposing, "T5: secure input checked before entering engine")
    asksForPassword = false; c.isForPassword = true; c.isForPassword = false; drained()
    behind { h.tapKey("n6"); h.tapKey("digits"); h.tapKey("bs") }
    check(app.output.hasSuffix("⌫") && app.items.count == 2 && !nine.snapshot.isComposing, "T7: zero-gap page settles on engine queue")
    h.tapKey("back"); drained()
    app.clear(); h.tapKey("n6"); drained()
    check(nine.snapshot.isComposing, "T4: pinyin exists")
    c.focusMoved(); c.isForPassword = false; drained()
    check(nine.snapshot.isComposing && app.items.isEmpty, "T4: ordinary focus preserves unselected pinyin")
    h.tapKey("space"); drained()
    check(!app.items.isEmpty, "T4: preserved pinyin requires a fresh choice")
    app.clear()
    let end = DispatchSemaphore(value: 0)
    c.keyboardViewDidRequestGlobeTap()
    h.tapKey("n6")
    e.run { _ in end.signal() }
    _ = end.wait(timeout: .now() + 1)   // UI doesn't see the face change until both are dequeued
    wait(0.04); nine.enter(); wait(0.03); h.tapKey("space"); drained()
    check(app.output == " ", "T7: leaving does not accept invisible pinyin")
    app.clear()
    e.run { _ in Thread.sleep(forTimeInterval: 0.65) }
    h.tapKey("ret")
    let start = CACurrentMediaTime()
    nine.shutdown()
    check(CACurrentMediaTime() - start < 0.5, "T10: bounded shutdown behind stalled engine")
    wait(0.7)
    check(app.items.isEmpty, "T10: shutdown invalidates waiting writes")
}

@MainActor func testStartAndTimeout(_ tmp: String) {
    let a = FakeNineEngine(); a.autoFinishStart = false
    let h = Harness(makeEngine: { a }, pace: 0.04)
    h.controller.nine.enter()
    h.controller.isForPassword = true; a.pendingStart?("expected failure"); wait(0.04)
    check(h.controller.nine.state == .failed("expected failure"), "T9: cancelling face still reports failed startup")
    let b = FakeNineEngine(); b.autoFinishStart = false
    let path = tmp + "/retry"
    UserDefaults.standard.removeObject(forKey: "KbdWantsNine")
    let hb = Harness(makeEngine: { b }, crashGuard: path, pace: 0.03)
    hb.controller.nine.enter()
    let late = b.pendingStart
    wait(0.3); hb.controller.nine.enter()
    late?(nil); wait(0.03)
    check(b.startCalls == 2 && hb.controller.nine.state == .starting && FileManager.default.fileExists(atPath: path), "T9: stale success leaves retry guard and timeout intact")
    b.pendingStart?("retry failed"); wait(0.02)
    let f = FakeNineEngine()
    let hf = Harness(makeEngine: { f }, crashGuard: tmp + "/no-parent/file")
    FileManager.default.createFile(atPath: tmp + "/no-parent", contents: Data())
    hf.controller.nine.enter(); wait(0.03)
    check(f.startCalls == 0 && !hf.controller.nine.isOn && hf.controller.nine.menuStatus != nil, "T9: missing startup marker blocks engine")
    UserDefaults.standard.removeObject(forKey: "KbdWantsNine")
    let d = FakeNineEngine(); d.autoFinishStart = false
    let hd = Harness(makeEngine: { d })
    hd.controller.nine.enter()
    FakeApp.shared.clear(); hd.tapKey("a", up: false)
    d.pendingStart?(nil); wait(0.04)
    check(!hd.controller.keyView.isNine, "T7: 26 letter still down at engine readiness")
    hd.tapKey("a", down: false)
    check(wait(upTo: 0.5) { hd.controller.keyView.isNine && FakeApp.shared.output == "a" }, "T7: held 26 letter goes out first")
    let v = FakeNineEngine(); v.autoFinishStart = false
    let hv = Harness(makeEngine: { v }, pace: 0.25)
    hv.controller.nine.enter(); FakeApp.shared.clear()
    hv.tapKey("q", up: false); wait(0.52); v.pendingStart?(nil); wait(0.04)
    check(!hv.controller.keyView.isNine && FakeApp.shared.items.isEmpty, "T7: open variants defer face change")
    hv.tapKey("q", down: false)
    check(wait(upTo: 0.5) { hv.controller.keyView.isNine && FakeApp.shared.output == "1" }, "T7: held variant is delivered through HID")
    let cv = hv.controller
    var finished: [UInt64] = []
    cv.nine.onFinished = { finished.append($0) }
    cv.focusMoved(); hv.tapKey("ret", up: false); cv.focusMoved()
    check(v.sent.isEmpty && finished.count == 1, "T6: cancelled contact acknowledged once before lift")
    cv.onAsked = { if !$0 { cv.isForPassword = false } }
    hv.tapKey("ret"); cv.hide(animated: false)
    check(v.sent.isEmpty && Set(finished).count == 2 && finished.count == 2, "T5: hide cancels held input before the manual reset")
    let g = FakeNineEngine()
    let hg = Harness(makeEngine: { g })
    hg.controller.nine.enter(); wait(0.04); FakeApp.shared.clear()
    hg.tapKey("n6"); g.hangOps = true; hg.tapKey("n4")
    check(wait(upTo: 0.22) { hg.controller.nine.menuStatus?.contains("无响应") == true }, "T6: second of two queued keys times out")
    wait(0.3)
    check(g.opsAfterHang.isEmpty && FakeApp.shared.items.isEmpty, "T6: no delayed second key")
    let k = Harness(makeEngine: { FakeNineEngine() }, current: "com.apple.keylayout.ABC")
    var replies: [OPDSwitchSystem.FocusAnswer] = []
    k.controller.inputSources.system.focus = { replies.append($0) }
    k.controller.keyboardViewDidRequestGlobeTap()
    k.controller.nine.enter(); wait(0.02)
    for answer in replies { answer(nil, true) }
    wait(0.04)
    check(replies.count >= 2 && k.controller.inputSources.goal == nil && k.selectCalls.isEmpty, "T7: switching faces cancels pending input-source request")
}

// Freeze completions at the engine boundary. Run each operation through the production controller,
// interrupt it, then release *all* callbacks and check both the effect and the exact set of receipts.
@MainActor func testCells() {
    var count = 0
    for op in ["key", "hold", "repeat", "pick", "face", "page", "language"] {
        for event in ["window", "field", "password", "lock", "display", "user", "timeout", "hide", "quit"] {
            currentFrontPid = 100; asksForPassword = false
            let e = FakeNineEngine()
            let h = Harness(makeEngine: { e }, pace: op == "repeat" ? 0.45 : 0.08)
            let c = h.controller, n = c.nine
            n.enter(); _ = wait(upTo: 0.3) { n.isOn }
            h.tapKey("n6"); _ = wait(upTo: 0.3) { n.snapshot.isComposing }
            wait(0.008)
            let start = n.snapshot.isComposing && c.keyView.isNine
            e.sent = []; e.frozen = true; FakeApp.shared.clear()
            var receipts: [UInt64] = []
            n.onFinished = { receipts.append($0) }
            switch op {
            case "key": h.tapKey("n4")
            case "hold": h.tapKey("ret", up: false); wait(0.46); h.tapKey("ret", down: false)
            case "repeat": h.tapKey("bs", up: false); _ = wait(upTo: 0.62) { e.sent.count >= 2 }
            case "pick": c.candidateBarDidSelect(index: 0, generation: n.snapshot.generation)
            case "face": c.topBarDidTriggerAction(.nineKeys(false), anchorRectInScreen: .zero)
            case "page": h.tapKey("digits")
            default: c.keyboardViewDidRequestGlobeTap()
            }
            let submitted = e.sent.count, waiting = receipts.isEmpty
            var correct = true
            switch event {
            case "window": currentFrontPid = 101; c.focusMoved(); c.isForPassword = false
            case "field": c.focusMoved(); c.isForPassword = false
            case "password":
                c.focusMoved(); c.isForPassword = true
                correct = !c.keyView.isNine && !n.snapshot.isComposing
                c.focusMoved(); c.isForPassword = false
                correct = correct && c.keyView.isNine
            case "lock": n.locked(); c.releaseKeys()
            case "display": n.isAtRest = true; c.releaseKeys()
            case "user": n.isAtRest = true; c.releaseKeys(); c.hide(animated: false)
            case "timeout": correct = wait(upTo: 1.2) { n.menuStatus?.contains("无响应") == true && !c.keyView.isNine }
            case "hide": c.hide(animated: false)
            default: n.shutdown { c.releaseKeys() }; correct = e.shutdownCalls == 1
            }
            let finished = receipts
            for run in e.pending { run() }
            e.pending.removeAll()
            wait(op == "repeat" ? 0.085 : 0.003)
            let shouldKeep = !["password", "lock", "timeout"].contains(event)
            let sent = e.sent.map(\.number)
            let exact = finished.sorted() == sent.sorted() && Set(sent).count == sent.count && finished == receipts
            let idle = e.resumed == 0 && FakeApp.shared.items.isEmpty && h.selectCalls.isEmpty && !n.leaving
            let ok = start && waiting && submitted >= (op == "repeat" ? 2 : 1) && correct && exact && idle &&
                n.snapshot.isComposing == shouldKeep && e.composing == shouldKeep && (event == "timeout" || n.wantsNine)
            check(ok, "cell \(op) x \(event) queued \(submitted) receipts \(receipts.count) held \(n.snapshot.isComposing)")
            if ok { count += 1 }
            n.onFinished = nil; n.isShown = false; c.releaseKeys()
        }
    }
    currentFrontPid = 100
    check(count == 63, "T4-7: 63 operation/event cells")
}
