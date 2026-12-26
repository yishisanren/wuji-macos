// SPDX-License-Identifier: BSD-2-Clause-Patent
// engine_test ENGINE_DIR DICTIONARY WORDS [order]: tests/engine_check.swift + manifest/batch-abort/userdb persistence, with the real engine and a fake field.
// engine_test none|nolua|badlib|nodict|badver|missfile|baddict ENGINE_DIR DICT: safe fallback checks.

import AppKit
import Carbon.HIToolbox

nonisolated(unsafe) var asksForPassword = false
nonisolated(unsafe) var currentFrontPid: pid_t = 100
func FakeIsSecureEventInputEnabled() -> Bool { asksForPassword }

final class FakeApp: @unchecked Sendable {
    static let shared = FakeApp()
    private let lock = NSLock()
    private var content = "", isAll = false
    private(set) var events: [[UniChar]] = []
    var breaks = "", onEvent: ((Int) -> Void)?
    private var held: CGEvent?
    var text: String { lock.withLock { content } }
    func clear() { lock.withLock { (content, isAll, events, onEvent) = ("", false, [], nil) } }

    static func post(_ event: CGEvent) { shared.got(event) }
    private func got(_ event: CGEvent) {
        var hook: ((Int) -> Void)?, n = 0
        lock.withLock {
            guard event.type == .keyDown else { return }
            if breaks == "order", events.count % 7 == 3, held == nil { held = event; return }
            take(event); n = events.count; hook = onEvent
            if let late = held { held = nil; take(late) }
        }
        hook?(n)
    }
    private func take(_ event: CGEvent) {
        var units = [UniChar](repeating: 0, count: 64), count = 0
        event.keyboardGetUnicodeString(maxStringLength: 64, actualStringLength: &count, unicodeString: &units)
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        events.append(key == 0 && event.flags.isEmpty ? Array(units.prefix(count)) : [])
        switch key {
        case kVK_ANSI_A where event.flags.contains(.maskCommand): isAll = true
        case kVK_Delete: if isAll { content = "" } else { content = String(content.dropLast()) }; isAll = false
        case kVK_Return: content += "\n"
        case 0: content += String(decoding: units.prefix(count), as: UTF16.self)
        default: content += "<\(key)>"
        }
    }
}

nonisolated(unsafe) var failures = 0
func check(_ isRight: Bool, _ what: String) { print("\(isRight ? "ok" : "FAIL") \(what)"); if !isRight { failures += 1 } }

@main
struct EngineTest {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        WujiWriter.frontPid = { currentFrontPid }
        let args = CommandLine.arguments, field = WujiEngineCheck.Field(isThere: { !asksForPassword }, text: { FakeApp.shared.text })
        Thread.detachNewThread {
            switch args[1] {
            case "writer": writing()
            case "queue":
                let key = DispatchSpecificKey<Int>(), finished = DispatchSemaphore(value: 0)
                DispatchQueue.main.setSpecific(key: key, value: 1)
                let e = WujiEngine(words: args[3])
                e.run { _ in
                    check(DispatchQueue.getSpecific(key: key) == nil, "engine work is off the main queue")
                    finished.signal()
                }
                check(finished.wait(timeout: .now() + 1) == .success, "engine queue responds")
            case "none":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/none", engineDir: args[2], pace: 0.01).run()
                check(r.hasPrefix("NOT 引擎起不来") && r.contains("librime.1.dylib"), "without librime: \(r.prefix(120))")
            case "nolua":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/nolua", engineDir: args[2], pace: 0.01).run()
                check(r.hasPrefix("NOT 引擎起不来") && r.contains("librime-lua.dylib"), "without librime-lua: \(r.prefix(120))")
            case "badlib":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/badlib", engineDir: args[2], pace: 0.01).run()
                check(r.hasPrefix("NOT 引擎起不来") && r.contains("librime.1.dylib"), "with corrupt librime: \(r.prefix(120))")
            case "nodict":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/nodict", engineDir: args[2], pace: 0.01).run()
                check(r.contains("词库清单缺失"), "missing manifest: \(r)")
            case "badver":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/badver", engineDir: args[2], pace: 0.01).run()
                check(r.contains("词库版本不符"), "bad manifest version: \(r)")
            case "missfile":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/missfile", engineDir: args[2], pace: 0.01).run()
                check(r.contains("词库文件缺失"), "missing file in manifest: \(r)")
            case "wrongname", "nosyllables":
                let words = args[3] + "/words"
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: words, engineDir: args[2], pace: 0.01).run()
                check(r.contains(args[1] == "wrongname" ? "词库方案" : "syllables.txt") && !FileManager.default.fileExists(atPath: words), "reject missing syllables or wrong name before creating words")
            case "baddict":
                let r = WujiEngineCheck(field: field, dictionary: args[3], words: NSTemporaryDirectory() + "/baddict", engineDir: args[2], pace: 0.01).run()
                check(r.contains("no dictionary"), "broken schema: \(r)")
            default:
                writing()
                FakeApp.shared.breaks = args.count > 4 ? args[4] : ""
                let result = WujiEngineCheck(field: field, dictionary: args[2], words: args[3], engineDir: args[1]).run()
                print(result)
                if args.count > 4 { check(result.contains("没过：") && result.contains("\nNOT "), "\(args[4]) is noticed") }
                else {
                    check(result.hasSuffix("\nOK"), "the whole check")
                    userWordPersistence(engineDir: args[1], dictionary: args[2], words: args[3] + "-persist")
                }
                FakeApp.shared.clear(); FakeApp.shared.breaks = ""
                WujiWriter.write("x")
                let full = WujiEngineCheck(field: field, dictionary: "/nowhere", words: "/nowhere", engineDir: args[1]).run()
                check(full.hasPrefix("NOT 前面不是空的") && FakeApp.shared.text == "x", "a field that is not empty is left alone")
            }
            print(failures == 0 ? "PASS: engine_test" : "FAIL: engine_test, \(failures) failures")
            exit(failures == 0 ? 0 : 1)
        }
        dispatchMain()
    }

    static func writing() {
        let app = FakeApp.shared
        for text in ["好", String(repeating: "一二三四五", count: 9), String(repeating: "𠮷", count: 25), "一二三四五六七八九十一二三四五六七八九👨‍👩‍👧‍👦尾"] {
            app.clear()
            WujiWriter.write(text)
            check(app.text == text && app.events.allSatisfy { $0.count <= 20 && !UTF16.isTrailSurrogate($0[0]) }, "\(text.utf16.count) units in \(app.events.count) events, none cut")
        }
        // Mid-batch PID change aborts remaining batches
        app.clear(); currentFrontPid = 100
        let long = String(repeating: "一二三四五", count: 9) // 45 units = 3 batches
        app.onEvent = { n in if n == 1 { currentFrontPid = 200 } }
        let okPid = WujiWriter.write(long, allow: { !asksForPassword && currentFrontPid == 100 })
        check(!okPid && app.events.count == 1 && app.text.utf16.count <= 20, "mid-batch PID change aborts after batch 1 (\(app.events.count) events)")
        // Mid-batch password mode aborts remaining batches
        app.clear(); currentFrontPid = 100; asksForPassword = false
        app.onEvent = { n in if n == 1 { asksForPassword = true } }
        let okSec = WujiWriter.write(long, allow: { !asksForPassword && currentFrontPid == 100 })
        asksForPassword = false
        check(!okSec && app.events.count == 1 && app.text.utf16.count <= 20, "mid-batch secure input aborts after batch 1 (\(app.events.count) events)")
        // Full block when secure input already active
        app.clear(); asksForPassword = true
        WujiWriter.write("好"); WujiWriter.press(kVK_Return)
        asksForPassword = false
        check(app.text.isEmpty && app.events.isEmpty, "nothing where a password is asked for")
        app.clear()
    }

    /// Suggestion 5: with isCompiled=true (maintenance skipped), picking a non-first candidate persists to userdb and ranks higher after restart.
    static func userWordPersistence(engineDir: String, dictionary: String, words: String) {
        let app = FakeApp.shared; app.clear(); currentFrontPid = 100; asksForPassword = false
        func runSession(_ act: (WujiEngine, @escaping () -> OPDRimeState?) -> Void) {
            let eng = WujiEngine(dictionary: dictionary, words: words, engineDir: engineDir)
            var last: OPDRimeState?
            eng.onState = { last = $0 }
            let sem = DispatchSemaphore(value: 0); var err: String?
            eng.start { err = $0; sem.signal() }; _ = sem.wait(timeout: .now() + 15)
            check(err == nil, "userdb session start: \(err ?? "ok")")
            act(eng, { let s = DispatchSemaphore(value: 0); eng.run { _ in s.signal() }; _ = s.wait(timeout: .now() + 5); return last })
            eng.shutdown()
        }
        var target = ""
        runSession { eng, drain in
            for u: UInt8 in [0x5E, 0x5C, 0x5C, 0x5A, 0x5E] { eng.testKey(u) }   // 64426
            let st = drain()
            guard let cands = st?.candidates, cands.count >= 5 else { check(false, "need >= 5 candidates for 64426"); return }
            target = cands[4]
            // Pick the same non-top word 3 times to ensure strong userdb weight
            for round in 0..<3 {
                if round > 0 { for u: UInt8 in [0x5E, 0x5C, 0x5C, 0x5A, 0x5E] { eng.testKey(u) }; _ = drain() }
                let idx = (drain()?.candidates.firstIndex(of: target)) ?? 4
                eng.run { rime in var s: OPDRimeState?; _ = rime.selectCandidate(onCurrentPage: UInt(idx), state: &s) }
                _ = drain()
            }
        }
        let userFiles = (try? FileManager.default.contentsOfDirectory(atPath: words)) ?? []
        check(userFiles.contains { $0.hasSuffix(".userdb") }, "userdb created under words/: \(userFiles)")
        runSession { eng, drain in
            for u: UInt8 in [0x5E, 0x5C, 0x5C, 0x5A, 0x5E] { eng.testKey(u) }
            let cands = drain()?.candidates ?? []
            let rank = cands.firstIndex(of: target) ?? 999
            check(rank < 4, "learned word '\(target)' persisted after restart (new rank=\(rank), top5=\(cands.prefix(5)))")
            eng.advance(WujiTurn(), clear: true, ordered: false); _ = drain()
        }
    }
}
