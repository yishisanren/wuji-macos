#!/usr/bin/env python3
"""Every check that runs on Linux, four at a time, in under a minute:
    systemd-run --user --scope -q -p MemoryMax=6G -p MemorySwapMax=0 python3 -IB host/run.py
Then the same tests against copies with one check broken: each of those has to fail, by an assertion and not
because it no longer builds. package.sh is tried on made-up build products and the newest addon in out/, read only."""
import hashlib, os, plistlib, re, shutil, struct, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
OPD, PROJECT = HERE.parent / 'OPDUnlock', HERE.parents[2]
TMP = Path(tempfile.mkdtemp(prefix='t124-', dir=os.environ.get('TMPDIR')))
GUARD = re.findall(r'^def (test_\w+)', (HERE / 'guard_test.py').read_text(), re.M)

FLOW, IO, SEEN, CORE, GATE, AUDIO = 'OPDUnlockFlow.h', 'OPDUnlockIO.h', 'OPDUnlockPresence.h', 'OPDUnlockCore.h', 'Plugin/OPDUnlockGate.h', 'OPDAudioSpinGuard.h'
WATCH, BACK = 'opd-unlock-guard.sh', 'restore_authdb.sh'
BROKEN = [   # what is broken, file, from, to, the test that has to notice
    ('a guess is tried before it is counted', FLOW, 'if (!store.saveLockout(count)) {', 'if (false) {', 'flow_test'),
    ('a count that is gone counts as none', FLOW, 'if (store.loadLockout(count) != FileRead::Ok)', 'if (store.loadLockout(count) == FileRead::Bad)', 'flow_test'),
    ('a damaged count is taken as it reads', CORE, 'return serializeLockoutJson(out) == json;', 'return true;', 'flow_test'),
    ('a changed system password is not noticed', FLOW, '!retireOlder(env, store.passwordSetAt())', '!retireOlder(env, 0)', 'flow_test'),
    ('a retired PIN that did not reach the disk says so to nobody', FLOW, 'kept ? "system_password_changed" : "vault_save_failed"', '"system_password_changed"', 'flow_test'),
    ('a new system password leaves the other way in', CORE, '(setAt && s->passwordSetAt == setAt)', 'false', 'flow_test'),
    ('no name, and the PIN data is called damaged', FLOW, 'if (user.empty()) return stop("directory_unavailable", true);', '', 'flow_test'),
    ('the rule is not read back', FLOW, 'return db.write(want) && db.read(got) && got.mechs == want.mechs && got.rest == want.rest;', 'return db.write(want) && db.read(got);', 'flow_test'),
    ('the rest of the rule is not looked at', FLOW, ' && got.rest == want.rest;', ';', 'flow_test'),
    ('switching on again overwrites the backup', FLOW, 'if (!haveBackup() && !(', 'if (!(', 'flow_test'),
    ('switching off puts the old backup back', FLOW, 'if (kind == RuleKind::Bad && !(db.loadBackup(want)', 'if (!(db.loadBackup(want)', 'flow_test'),
    ('the rule is changed without a mark', FLOW, 'if (!db.mark(true)) return "backup_failed";', '', 'flow_test'),
    ('a backup that holds the plugin is accepted', FLOW, 'std::none_of(r.mechs.begin(), r.mechs.end(), [](const std::string &m) { return m.rfind("OPDUnlock", 0) == 0; })', 'true', 'flow_test'),
    ('a rule that names the plugin counts as on, whatever else is wrong with it', FLOW, 'kNativeMechanism, original) && isOriginal(original);', 'kNativeMechanism, original);', 'flow_test'),
    ('a guard that stopped long ago is good enough', FLOW, ' && age <= 15', '', 'flow_test'),
    ('the login host may change the login rule', FLOW, '"touch_acquire", "touch_release" }', '"touch_acquire", "touch_release", "enable_authdb" }', 'flow_test'),
    ('an app of the same path in other hands', FLOW, 'p.path == kSettingsAppPath && p.rootOwned', 'p.path == kSettingsAppPath', 'flow_test'),
    ('a dripping peer stretches the deadline', IO, 'waitFor(fd, POLLIN, deadlineMs)', 'waitFor(fd, POLLIN, monotonicMs() + 300)', 'flow_test'),
    ('a slow directory holds everything up', IO, 'got.wait_for(std::chrono::milliseconds(ms)) == std::future_status::ready', '(got.wait(), true)', 'flow_test'),
    ('a login is handed over twice', GATE, 'if (!engine_ || closed_ || submitted_)', 'if (!engine_ || closed_)', 'flow_test'),
    ('it counts as handed over only afterwards', GATE, 'submitted_ = true;\n        return submit(engine_, callbacks_) ? Hand::Yes : Hand::Refused;', 'const bool ok = submit(engine_, callbacks_);\n        submitted_ = ok;\n        return ok ? Hand::Yes : Hand::Refused;', 'flow_test'),
    ('a late result goes to the next attempt', GATE, 'return waiting_ && n == last_;', 'return waiting_;', 'flow_test'),
    ('Deactivate is answered with the window still up', GATE, 'if (!engine_ || !closed_ || answered_) return;', 'if (!engine_ || answered_) return;', 'flow_test'),
    ('a sign of life never gets old', SEEN, 'epoch <= at + OPDPresenceSeconds &&', '', 'flow_test'),
    ('the waiting time is not kept', CORE, 'if (effectiveNow < st.lockoutUntilEpoch) {', 'if (false) {', 'unlock_host_test'),
    ('a sound service not found is forgotten', AUDIO, 'd.pausedByGuard = pausedByGuard_ && livePid <= 0;', 'd.pausedByGuard = false;', 'unlock_host_test'),
    ('a failed resume is forgotten', AUDIO, 'pausedByGuard_ = true;\n        pausedPid_ = pid;', '(void)pid;', 'unlock_host_test'),
    ('somebody who could not get in is ignored', WATCH, 'tried) why=not_logged_in ;;', 'tried) ;;', 'test_plugin_says_tried'),
    ('our screen never came and nobody cares', WATCH, 'gone) why=not_shown ;;', 'gone) ;;', 'test_never_shown'),
    ('a new screen wipes out what is still to be put right', WATCH, '[ -n "$why" ] || record start', 'record start', 'test_pending_until_done'),
    ('tried is written over by what comes after', WATCH, 'case $state$1 in triedshown|triedidle|goneshown|goneidle) return ;; esac', '', 'test_guard_restarts'),
    ('ten minutes untouched and the starts still add up', WATCH, 'strikes=0; record idle', 'record idle', 'test_short_starts'),
    ('taps on a screen that is stuck are not seen', WATCH, '[ $touched -lt 3 ] || tried=1', ':', 'test_taps_that_never_arrive'),
    ('a dark display counts as shown', WATCH, 'elif [ $since = 0 ]; then :', 'elif false; then :', 'test_dark_display'),
    ('no answer about the console means nobody is there', WATCH, '*) sleep 3; continue ;;', '*) ;;', 'test_console_unknown'),
    ('a login is not written down', WATCH, 'record ok', ':', 'test_everyday'),
    ('a word that was not written counts as written', WATCH, 'say "cannot write state $1"', 'saved="$1 $strikes" state=$1', 'test_disk_refuses'),
    ('a cut in the middle of the change is not seen', WATCH, '|| why=switch_interrupted', '|| :', 'test_power_goes_while_switching'),
    ('a damaged plugin stays on', WATCH, '*) why=plugin_damaged ;;', '*) ;;', 'test_damaged'),
    ('a slow check counts as damage', WATCH, 'case $? in 0|124|137) ;;', 'case $? in 0) ;;', 'test_damaged'),
    ('a rule that is no good is left as it is', WATCH, '[ "$rule" != bad ] || why=${why:-rule_damaged}', '', 'test_rule_damaged'),
    ('a rule that was not read counts as damaged', BACK, ' && [ -n "$text" ] && put "$text"; }', '; put "$text"; }', 'test_rule_damaged'),
    ('the half minute starts after the slow check', WATCH, "        case $? in 0|124|137) ;; *) why=plugin_damaged ;; esac   # too slow is not damaged\n", "        case $? in 0|124|137) ;; *) why=plugin_damaged ;; esac\n        last=$(clock)\n", 'test_how_long_it_takes'),
    ('the login screen is told to start again', WATCH, 'echo "$why" > "$base/auto-restored"', 'limit 5 pkill -HUP -x loginwindow; echo "$why" > "$base/auto-restored"', 'test_plugin_says_tried'),
    ('restore ends the login screen', BACK, 'true > "$base/rule-pending"', 'true > "$base/rule-pending"; kill -HUP $(pgrep -x loginwindow)', 'test_no_signals'),
    ('nobody lets the sound go on', WATCH, '*T*) limit 5', '*T*) false', 'test_sound_comes_back'),
    ('the guard shows no sign of life', WATCH, 'echo "$boot" > "$root/var/run/opd-unlock-guard.beat"', ':', 'test_beat'),
    ('a failed question about the console is an answer', BACK, 'limit 5 scutil 2>/dev/null) || return 0', 'limit 5 scutil 2>/dev/null)', 'test_console_unknown'),
    ('no uid means the login screen', BACK, 'if (n != 1 || uid !~ /^[0-9]+$/) exit; ', '', 'test_console_unknown'),
    ('no such key means the login screen, whoever is logged in', BACK, "[ $? != 1 ] || echo login ;;", 'echo login ;;', 'test_console_unknown'),
    ('restore says OK without looking', BACK, '[ "$(put "$now" | kind)" = apple ] || fail "the login rule read back is not the one written"', '', 'test_restore_rule'),
    ('restore writes back a backup with the plugin', BACK, "else if (v ~ /OPDUnlock/) bad = 1", '', 'test_restore_rule'),
    ('restore takes no answer for a damaged rule', BACK, '[ $i -lt 5 ] || fail "the login rule cannot be read, nothing changed"', '[ $i -lt 5 ] || break', 'test_restore_rule'),
    ('restore does not wait for the daemon', BACK, 'if [ -z "${OPD_LOCKED:-}" ]; then', 'if false; then', 'test_restore_waits_for_the_lock'),
]


def sh(name, *cmd, **more):
    tmp = TMP / re.sub(r'\W+', '-', name)
    tmp.mkdir()
    p = subprocess.run([str(c) for c in cmd], env={**os.environ, 'TMPDIR': str(tmp), 'OPD': str(OPD), **more}, capture_output=True, text=True, timeout=300)
    return p.returncode, (p.stdout + p.stderr).strip()


def command(test):
    if test.startswith('test_'): return sys.executable, '-IB', HERE / 'guard_test.py', test
    return HERE / 't.sh', test


def timed(f, *a):
    start = time.time()
    ok, name, said = f(*a)
    return ok, '%s (%.0f s)' % (name, time.time() - start), said


def good(test):
    code, out = sh(test, *command(test)) if test != 'syntax' else sh(test, HERE / 'syntax.sh')
    return code == 0, test, out.split('\n')[-1] if code == 0 else out


def broken(entry):
    what, file, old, new, test = entry
    opd = TMP / ('opd ' + what)
    shutil.copytree(OPD, opd)
    text = (opd / file).read_text()
    assert text.count(old) == 1, (what, text.count(old))
    (opd / file).write_text(text.replace(old, new))
    code, out = sh(what, *command(test), OPD=str(opd), SAN='')   # an assertion is what counts here: no sanitizers, twice as fast
    noticed = [l for l in out.split('\n') if re.search(r'FAIL|^\s+assert |AssertionError', l)]
    return code != 0 and bool(noticed) and ' error: ' not in out, 'broken: ' + what, (noticed or [out])[0].strip()[:150]


def seal(exe, contents=None):
    """A Mach-O with nothing in it but an ad hoc signature, made the way codesign does it. Its hash."""
    sha = lambda b: hashlib.sha256(b).digest()
    code = struct.pack('<8I', 0xfeedfacf, 0x100000c, 0, 2, 1, 16, 0, 0) + struct.pack('<4I', 0x1d, 16, 5000, 1000)
    code += exe.name.encode().ljust(5000 - len(code), b'.')
    special = [sha((contents / '_CodeSignature/CodeResources').read_bytes()), bytes(32), sha((contents / 'Info.plist').read_bytes())] if contents else []
    slots = b''.join(special) + sha(code[:4096]) + sha(code[4096:])
    cd = struct.pack('>9I4BI', 0xfade0c02, 44 + len(slots), 0x20400, 2, 44 + 32 * len(special), 0, len(special), 2, 5000, 32, 2, 0, 12, 0) + slots
    exe.write_bytes(code + (struct.pack('>5I', 0xfade0cc0, 20 + len(cd), 1, 0, 20) + cd).ljust(1000, b'\0'))
    return sha(cd)[:20].hex()


def package():
    addon = max(PROJECT.glob('out/addon-macos-*'), key=lambda p: int(p.name.rsplit('-', 1)[1]) if p.name.rsplit('-', 1)[1].isdigit() else -1)
    stamps = lambda: {f.name: (f.stat().st_size, f.stat().st_mtime_ns) for f in addon.iterdir()}
    before = stamps()
    b = TMP / 'build'
    b.mkdir()
    lines = [seal(b / 'opd-unlockd') + ' opd-unlockd\n']
    for name, plist in (('OPDUnlockPlugin.bundle', OPD / 'Plugin/Info.plist'), ('WujiTouch.app', HERE.parent / 'WujiTouch/Info.plist')):
        c = b / name / 'Contents'
        for d in ('MacOS', '_CodeSignature', 'Resources'): (c / d).mkdir(parents=True)
        shutil.copy(plist, c)
        (c / 'Resources/LICENSE').write_text(name)
        (c / '_CodeSignature/CodeResources').write_bytes(plistlib.dumps({'files2': {'Resources/LICENSE': {'hash2': hashlib.sha256(name.encode()).digest()}}}))
        lines.append('%s %s\n' % (seal(c / 'MacOS' / name.split('.')[0], c), name))
    (b / 'cdhashes.txt').write_text(''.join(lines))
    pack = lambda what, build, out: sh(what, 'bash', HERE.parent / 'package.sh', build, addon, TMP / out)
    code, out = pack('package', b, 'addon')
    bad = [] if code == 0 and 'PASS' in out else [out]
    again, said = pack('package again', b, 'addon')
    if again == 0 or 'already there' not in said: bad.append(said)
    app = 'WujiTouch.app/Contents/'
    change = lambda f: lambda d: (d / f).write_bytes((d / f).read_bytes()[:-1] + b'?')
    program = lambda d: (d / 'opd-unlockd').write_bytes((d / 'opd-unlockd').read_bytes().replace(b'...', b'..!', 1))
    for what, spoil, word in (
            ('no Info.plist', lambda d: (d / app / 'Info.plist').rename(d / 'elsewhere'), 'missing'),
            ('another Info.plist', change(app + 'Info.plist'), 'signed part 1'),
            ('another resource', change(app + 'Resources/LICENSE'), 'Resources/LICENSE'),
            ('a file nobody signed', lambda d: (d / app / 'Resources/more').write_text('x'), 'Resources/more'),
            ('a changed program', program, 'changed after signing'),
            ('two hashes', lambda d: (d / 'cdhashes.txt').write_text(''.join(lines[:2])), 'not about these'),
            ('hashes of another build', lambda d: (d / 'cdhashes.txt').write_text(''.join(lines).replace(lines[0][:4], '0000')), 'not about these')):
        d = TMP / ('build ' + what)
        shutil.copytree(b, d)
        spoil(d)
        code, said = pack('package ' + what, d, 'addon ' + what)
        if code == 0 or word not in said or (TMP / ('addon ' + what)).exists(): bad.append('%s: %s' % (what, said))
    if before != stamps(): bad.append(addon.name + ' was written to')
    return not bad, 'package.sh on ' + addon.name, '\n'.join(bad) or out


if __name__ == '__main__':
    start = time.time()
    with ThreadPoolExecutor(4) as pool:
        jobs = [pool.submit(timed, package)] + [pool.submit(timed, good, t) for t in ('unlock_host_test', 'flow_test', 'syntax', *GUARD)] + [pool.submit(timed, broken, e) for e in BROKEN]
        results = [j.result() for j in jobs]
    for ok, name, said in results:
        print('%s %s\n       %s' % ('ok  ' if ok else 'BAD ', name, said.replace('\n', '\n       ')))
    bad = [name for ok, name, _ in results if not ok]
    print('%s: %d checks, %d of them on broken copies, %.0f s; files in %s' % ('FAIL' if bad else 'PASS', len(results), len(BROKEN), time.time() - start, TMP))
    sys.exit(bool(bad))
