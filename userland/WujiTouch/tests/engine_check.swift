// SPDX-License-Identifier: BSD-2-Clause-Patent
// Only in a keyboard built with ENGINE_CHECK=1 (T478, first step): does the engine run in the keyboard program, does what it writes arrive in order, and does the
// keyboard go on while it hangs? A notification starts it. It types into an empty window of TextEdit, reads that back, and leaves result.txt: counts, times and its
// own phrases. A window that is not empty, or another program in front, and nothing is typed.

import AppKit
import Carbon.HIToolbox

extension WujiEngine {
    func testKey(_ usage: UInt8) {
        let t = WujiTicket(number: 1, turn: WujiTurn(), pid: WujiWriter.frontPid(), writable: true)
        send(.key(0, usage), ticket: t) { _ in }
    }
}

final class WujiEngineCheck: @unchecked Sendable {
    /// Where it types. The test on a Mac has its own.
    struct Field {
        var isThere: () -> Bool
        var text: () -> String?
    }

    private let field: Field, engine: WujiEngine, pace: Double
    private let meter = Meter()
    private var report: [String] = [], failures = 0
    private var last: OPDRimeState?, commits: [String] = []   // the engine's queue writes, this one reads once that is empty
    private static let hello = "64426"
    private static let words = ["64426", "94664486", "5468426", "64648426", "943943", "7464226", "5426726", "23744", "7445426", "96636"]
    private static let long = "今天天气很好，我们明天下午三点开会，𠮷野家在《红楼梦》旁边，这一句比二十个字长。"

    init(field: Field, dictionary: String = WujiEngine.defaultDictionaryDir, words: String, engineDir: String = WujiEngine.defaultEngineDir, pace: Double = 1) {
        self.field = field
        self.pace = pace
        engine = WujiEngine(dictionary: dictionary, words: words, engineDir: engineDir)
        engine.onState = { [weak self] state in
            self?.last = state
            if let text = state.commitText { self?.commits.append(text) }
        }
    }

    // MARK: - The check

    /// The last line is OK, or NOT and how many.
    func run() -> String {
        guard field.isThere(), field.text() == "" else { return "NOT 前面不是空的 TextEdit 窗口，什么都没有打" }
        Thread.sleep(forTimeInterval: 1.5 * pace)
        let idle = meter.take(), before = Self.memory()

        let began = CACurrentMediaTime(), started = DispatchSemaphore(value: 0)
        var why: String? = "60 秒没有起来"
        engine.start { why = $0; started.signal() }
        _ = started.wait(timeout: .now() + 60)
        guard why == nil else { return "NOT 引擎起不来：\(why ?? "")" }
        let took = CACurrentMediaTime() - began, late = meter.take(), loaded = Self.memory()
        note(late < 100, String(format: "引擎起来了，%.2f 秒，没有编词库；这期间主线程最慢 %.0f 毫秒应一次（平时 %.0f）", took, late, idle))

        step("64426 加空格", 1) { _ in self.type(Self.hello, " ") } want: { "你好" }
        step("汉字后紧跟退格", 20) { _ in self.type(Self.hello, " "); self.press(kVK_Delete) } want: { String(repeating: "你", count: 20) }
        step("汉字后紧跟回车", 20) { _ in self.type(Self.hello, " "); self.press(kVK_Return) } want: { String(repeating: "你好\n", count: 20) }
        commits = []
        _ = meter.take()
        let typing = CACurrentMediaTime()
        step("连续选字", 100) { n in
            self.type(Self.words[n % Self.words.count], "")
            for _ in 0..<8 where self.isDrained() && self.last?.isComposing == true { self.pick(0) }
        } want: { self.commits.joined() }
        note(commits.count >= 100 && Set(commits).count >= Self.words.count / 2, "选了 \(commits.count) 次，\(Set(commits).count) 个不同的词")
        note(true, String(format: "这 100 次用了 %.1f 秒；主线程最慢 %.0f 毫秒应一次", CACurrentMediaTime() - typing, meter.take()))
        step("一次写一长句（\(Self.long.utf16.count) 个单位）", 5) { _ in self.engine.run { _ in WujiWriter.write(Self.long) } } want: { String(repeating: Self.long, count: 5) }

        _ = meter.take()
        engine.run { [pace] _ in Thread.sleep(forTimeInterval: 5 * pace) }
        Thread.sleep(forTimeInterval: 4.5 * pace)
        let stuck = meter.take()
        note(stuck < 100, String(format: "引擎卡住 5 秒，主线程最慢 %.0f 毫秒应一次", stuck))
        step("卡过以后还能打", 1) { _ in self.type(Self.hello, " ") } want: { "你好" }

        let after = Self.memory()
        note(true, String(format: "程序自己占的内存：平时 %.0f，引擎起来 %.0f，打完 %.0f MB；连同映射进来的词库 %.0f、%.0f、%.0f MB", before.own, loaded.own, after.own, before.all, loaded.all, after.all))
        press(kVK_ANSI_A, .maskCommand)   // all of it is ours: the window was empty, and is again
        press(kVK_Delete)
        note(wait { self.field.text() == "" }, "测试的字清掉了")
        return (report + [failures == 0 ? "OK" : "NOT \(failures) 条没过"]).joined(separator: "\n")
    }

    private func note(_ isRight: Bool, _ what: String) {
        report.append((isRight ? "过：" : "没过：") + what)
        if !isRight { failures += 1 }
    }

    private func type(_ digits: String, _ then: String) {
        for key in (digits + then).unicodeScalars {
            let u: UInt8 = key == " " ? 0x2C : UInt8(0x5A + key.value - 0x32)
            engine.testKey(u)
        }
    }
    private func pick(_ n: Int) { engine.run { [weak self] rime in var st: OPDRimeState?; _ = rime.selectCandidate(onCurrentPage: UInt(n), state: &st); if let st { if let t = st.commitText { WujiWriter.write(t) }; self?.last = st; if let t = st.commitText { self?.commits.append(t) } } } }
    private func press(_ key: Int, _ flags: CGEventFlags = []) { engine.run { _ in WujiWriter.press(key, flags) } }

    private func isDrained() -> Bool {
        let end = DispatchSemaphore(value: 0)
        engine.run { _ in end.signal() }
        return end.wait(timeout: .now() + 10) == .success
    }

    private func wait(_ isSo: () -> Bool) -> Bool {
        for _ in 0..<50 { if isSo() { return true }; Thread.sleep(forTimeInterval: 0.1) }
        return false
    }

    /// Within a round nothing is waited for. All that is in the field then has to be what was there before and `want`.
    private func step(_ what: String, _ times: Int, _ act: (Int) -> Void, want: () -> String) {
        guard let old = field.text() else { return note(false, "\(what)：读不到输入框") }
        for n in 0..<times {
            guard field.isThere() else { return note(false, "\(what)：别的窗口到了前面，第 \(n + 1) 次起没有打") }
            act(n)
            guard isDrained() else { return note(false, "\(what)：引擎 10 秒没有应") }
        }
        let all = old + want()
        guard !wait({ self.field.text() == all }) else { return note(true, "\(what)，\(times) 次") }
        let got = field.text() ?? "", same = zip(got, all).prefix { $0 == $1 }.count
        note(false, "\(what)，\(times) 次：\(all.count) 个字符里前 \(same) 个对，读到 \(got.count) 个；从那里起是「\(got.dropFirst(same).prefix(20))」，应当是「\(all.dropFirst(same).prefix(20))」")
    }

    // MARK: - What it measures

    /// How long the main thread takes to answer, asked again and again.
    private final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var worst = 0.0, asked = CACurrentMediaTime()
        init() {
            let thread = Thread { [weak self] in
                while self != nil {
                    let answer = DispatchSemaphore(value: 0)
                    self?.lock.withLock { self?.asked = CACurrentMediaTime() }
                    DispatchQueue.main.async { answer.signal() }
                    answer.wait()
                    self?.look()
                    usleep(5000)
                    self?.lock.withLock { self?.asked = 0 }
                }
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        private func look() { lock.withLock { if asked > 0 { worst = max(worst, CACurrentMediaTime() - asked); asked = 0 } } }
        /// The longest since the last time this was asked, in ms, one it still waits for included.
        func take() -> Double {
            lock.withLock {
                if asked > 0 { worst = max(worst, CACurrentMediaTime() - asked) }
                defer { worst = 0 }
                return worst * 1000
            }
        }
    }

    /// In MB: what only this program needs, and that with the files it has mapped.
    private static func memory() -> (own: Double, all: Double) {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return result == KERN_SUCCESS ? (Double(info.phys_footprint) / 1e6, Double(info.resident_size) / 1e6) : (0, 0)
    }

    // MARK: - In the keyboard

    private static let folder = "/private/var/tmp/wuji-engine"
    @MainActor private static var current: WujiEngineCheck?   // once: the script starts the keyboard again for every run

    @MainActor static func listen() {
        var token: Int32 = -1
        notify_register_dispatch("org.unixnu.wuji-touch.engine-check", &token, .main) { _ in
            MainActor.assumeIsolated {
                guard current == nil else { return }
                let check = WujiEngineCheck(field: textEdit(), dictionary: WujiEngine.defaultDictionaryDir, words: folder + "/words", engineDir: WujiEngine.defaultEngineDir)
                current = check
                Thread.detachNewThread {
                    let flags = signing()
                    try? (flags + "\n" + check.run() + "\n").write(toFile: folder + "/result.txt", atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// Whether the system takes this program for one of its own, which may load nothing but the system's.
    private static func signing() -> String {
        typealias Csops = @convention(c) (pid_t, UInt32, UnsafeMutableRawPointer, Int) -> Int32
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "csops") else { return "签名状态：没读到" }
        var flags: UInt32 = 0
        guard unsafeBitCast(found, to: Csops.self)(getpid(), 0, &flags, 4) == 0 else { return "签名状态：没读到" }
        return String(format: "签名状态 0x%x：%@，%@库校验", flags, flags & 0x4000000 != 0 ? "系统当它是平台程序" : "普通程序", flags & 0x2010 != 0 ? "有" : "没有")
    }

    private static func textEdit() -> Field {
        func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementSetMessagingTimeout(element, 2)
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func front() -> NSRunningApplication? {
            let app = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication }
            return app?.bundleIdentifier == "com.apple.TextEdit" ? app : nil
        }
        return Field(isThere: { front() != nil && !IsSecureEventInputEnabled() }, text: {
            guard let app = front(), let focus = copy(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute), CFGetTypeID(focus) == AXUIElementGetTypeID() else { return nil }
            let field = focus as! AXUIElement
            return copy(field, kAXRoleAttribute) as? String == kAXTextAreaRole ? copy(field, kAXValueAttribute) as? String : nil
        })
    }
}
