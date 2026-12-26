#!/usr/bin/env python3
"""opd-unlock-guard.sh and restore_authdb.sh, unmodified, on a made-up Mac: every tool they call is a
stand-in, `sleep` moves a made-up clock and lets the next things happen. run.py also runs this against
scripts with one check broken and expects a failure."""
import os, plistlib, re, shutil, subprocess, sys, tempfile, traceback
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = Path(os.environ.get('OPD', HERE.parent / 'OPDUnlock'))
FACTORY = plistlib.loads((HERE / 'console-rule.plist').read_bytes())
CONT = '-CONT -x audiomxd'
PLUGIN, NATIVE = 'OPDUnlockPlugin:pin', 'loginwindow:login'
BASE = 'Library/Application Support/org.unixnu.OPDUnlock'

TOOLS = {
    # sleep: time passes one second at a time; the plugin renews its stamp, then the script's lines run
    'sleep': '''n=$(cat now); end=$((n + ${1%.*}))
while [ $n -lt $end ]; do
    n=$((n + 1)); echo $n > now
    [ ! -s events/$n ] || . ./events/$n
    [ ! -e visible ] || echo $(((n + $(cat slept 2>/dev/null || echo 0)) * 4 + $([ -e dark ] && echo 2 || echo 0) + $(cat tried 2>/dev/null || echo 0))) > stamp
    [ ! -e noise ] || echo $n > input
    [ $n -lt $(cat until) ] || { kill -9 $PPID; exit; }
done''',
    'date': 'echo $(($(cat now) + $(cat slept 2>/dev/null || echo 0)))',
    'perl': '[ ! -e no-clock ] || exit 1; echo $(($(cat now) - 1766000000))',
    # timeout -k 2 SECONDS COMMAND: a tool named in a file hang-NAME never answers, and only the made-up clock runs
    'timeout': '''shift 2; n=$1; shift
[ ! -e "hang-$1" ] || { sleep $n; exit 124; }
exec "$@"''',
    'lockf': '''[ "$1 $2 $3" = "-k -t 90" ] || exit 64
shift 3; exec flock -w 5 "$@"''',
    'ps': 'printf "Ss   /sbin/launchd\\n%s   /usr/libexec/audiomxd\\n" "$(cat audio 2>/dev/null || echo S)"',
    'sync': ':',
    'sysctl': 'cat boot',
    'id': 'echo ${OPD_UID:-0}',
    'scutil': '''cat > /dev/null
[ ! -e no-console ] || { echo "  Configuration daemon not available"; exit 1; }
[ -s uid ] || { echo "  No such key"; exit; }
printf '<dictionary> {\\n  GID : 20\\n  SessionInfo : <array> {\\n    0 : <dictionary> {\\n      kCGSSessionUserIDKey : 501\\n    }\\n  }\\n  UID : %s\\n}\\n' "$(cat uid)"''',
    'notifyutil': 'echo "$2 $(cat stamp 2>/dev/null || echo 0)"',
    'ioreg': '''[ ! -e no-ioreg ] || exit 0
printf '+-o IOHIDSystem  <class IOHIDSystem>\\n    {\\n      "HIDIdleTime" = %s000000000\\n    }\\n' $(($(cat now) - $(cat input 2>/dev/null || echo 0)))''',
    'pgrep': '''case $* in
"-x Dock|Finder") [ -e session ] ;;
"-x opd-unlockd") [ ! -e no-daemon ] ;;
*) echo "unexpected: pgrep $*" >> writes; exit 2 ;; esac''',
    'pkill': '''echo "$*" >> killed
[ "$1" != -CONT ] || echo S > audio''',
    'kill': 'echo "kill $*" >> killed',
    'codesign': '[ -e "$3/Contents/MacOS/OPDUnlockPlugin" ] && [ ! -e damaged ]',
    'security': '''case "$1 $2 $3" in
"authorizationdb read system.login.console") [ ! -e authd-down ] || exit 1; cat rule.plist ;;
"authorizationdb write system.login.console") echo write >> writes; [ ! -e refuse ] || exit 1; cat > new.plist
    [ -e drop ] || cp new.plist rule.plist ;;
*) echo "unexpected: $*" >> writes; exit 1 ;; esac''',
}


def rule(first):
    r = dict(FACTORY); r['mechanisms'] = [first if m == NATIVE else m for m in FACTORY['mechanisms']]
    return plistlib.dumps(r)


class Mac:
    def __init__(self):
        self.dir = Path(tempfile.mkdtemp(prefix='guard-', dir=os.environ.get('TMPDIR')))
        self.bin = self.dir / 'bin'; self.bin.mkdir()
        for name, body in TOOLS.items(): self.tool(name, body)
        self.base = self.dir / BASE
        (self.base / 'backup').mkdir(parents=True)
        self.put('backup', rule(NATIVE))
        plug = self.dir / 'Library/Security/SecurityAgentPlugins/OPDUnlockPlugin.bundle/Contents/MacOS'
        (self.dir / 'var/run').mkdir(parents=True)
        plug.mkdir(parents=True); (plug / 'OPDUnlockPlugin').touch()
        (self.dir / 'rule.plist').write_bytes(rule(PLUGIN))
        (self.dir / 'now').write_text('1766480000'); (self.dir / 'until').write_text('9' * 11)
        self.boots = 0

    def put(self, what, data):
        (self.base / 'backup/system.login.console.plist').write_bytes(data)

    def tool(self, name, body):
        f = self.bin / name
        f.write_text(f'#!/bin/sh\ncd "{self.dir}"\n{body}\n'); f.chmod(0o755)

    def flag(self, name, on=True):
        (self.dir / name).write_text('') if on else (self.dir / name).unlink(missing_ok=True)

    def env(self, **more):
        return {'OPD_ROOT': str(self.dir), 'OPD_PATH': f'{self.bin}:/usr/bin:/bin', 'PATH': f'{self.bin}:/usr/bin:/bin', **more}

    def boot(self, seconds, events, same=False):
        """One start: runs the guard for so long, with {second: shell lines}, 0 being before it, then pulls the plug."""
        now = int((self.dir / 'now').read_text())
        for f in ('uid', 'visible', 'dark', 'tried', 'stamp', 'input', 'session', 'slept'):
            self.flag(f, False)
        ev = self.dir / 'events'
        shutil.rmtree(ev, ignore_errors=True); ev.mkdir()
        for at, text in events.items():
            (ev / str(now + at)).write_text(text + '\n')
        subprocess.run(['sh', '-c', events.get(0, ':')], cwd=self.dir, check=True)
        if not same: self.boots += 1
        (self.dir / 'boot').write_text(f'BOOT-{self.boots}')
        (self.dir / 'until').write_text(str(now + seconds))
        p = subprocess.run(['sh', str(SRC / 'opd-unlock-guard.sh')], env=self.env(), capture_output=True, text=True, timeout=100)
        odd = [l for l in p.stderr.split('\n') if l and 'Killed' not in l]   # what the guard passes on
        assert p.returncode == -9 and not odd, (p.returncode, p.stdout, p.stderr)
        self.out = p.stdout
        self.no_signals()
        return self

    def restore(self, **env):
        p = subprocess.run(['sh', str(SRC / 'restore_authdb.sh')], env=self.env(**env), capture_output=True, text=True)
        self.out = p.stdout + p.stderr
        self.no_signals()
        return p.returncode

    def mechs(self): return plistlib.loads((self.dir / 'rule.plist').read_bytes())['mechanisms']
    def on(self): return PLUGIN in self.mechs()
    def original(self): return self.mechs() == FACTORY['mechanisms']
    def state(self): return (self.base / 'guard-state').read_text().split()[1]
    def why(self): f = self.base / 'auto-restored'; return f.read_text().strip() if f.exists() else ''
    def killed(self): f = self.dir / 'killed'; return f.read_text().split('\n')[:-1] if f.exists() else []
    def no_signals(self): assert set(self.killed()) <= {CONT}, self.killed()   # whatever happens, in every test
    def writes(self): f = self.dir / 'writes'; return f.read_text().split() if f.exists() else []


UP = {5: 'echo 0 > uid', 12: ': > visible'}   # a normal start: login window, then our screen
TAPS = 'echo $(cat now) > input'
IN = 'rm -f visible stamp; echo 501 > uid; : > session'
LOCK, BACK = 'echo 0 > uid; : > visible', 'rm -f visible stamp; echo 501 > uid'


def tried():   # a tablet whose last start ended with somebody at our screen who did not get in
    m = Mac(); m.boot(60, UP | {20: 'echo 1 > tried'}); assert m.state() == 'tried' and m.on()
    return m


def test_everyday():
    m = Mac()
    m.boot(200, UP | {20: 'echo 1 > tried', 24: IN}); assert m.state() == 'ok' and m.on()
    m.boot(60, UP); assert m.state() == 'shown' and m.on() and not m.why()
    m.boot(200, UP | {50: IN}); assert m.state() == 'ok'
    # locked, back in, locked again and the battery runs out: nobody failed to log in
    m.boot(1000, UP | {20: IN, 60: LOCK, 90: BACK, 120: LOCK}); assert m.state() == 'idle' and m.on()
    m.boot(30, UP); assert m.on() and not m.why() and not m.writes()


def test_timed_resets_do_not_count():
    m = Mac()
    for _ in range(5):
        m.boot(700, UP); assert m.state() == 'idle' and m.on()
    m.boot(10, {}); m.boot(10, {}); m.boot(10, {}); assert m.state() == 'start' and m.on()   # reset before any login screen
    m.boot(100, UP | {3: ': > noise'}); assert m.state() == 'shown'                           # an input clock that never rests
    m.boot(20, UP); assert m.on() and not m.writes()


def test_plugin_says_tried():
    m = tried()
    m.boot(30, {}); assert m.original() and m.why() == 'not_logged_in' and m.state() == 'start'
    m.boot(400, {8: ': > stamp'}); assert m.original() and m.writes() == ['write'] and m.state() == 'start'


def test_taps_that_never_arrive():
    m = Mac(); m.flag('no-ioreg'); m.boot(100, UP | {t: TAPS for t in range(30, 60)}); assert m.state() == 'shown'
    m = Mac(); m.boot(100, UP | {t: TAPS for t in range(30, 60)}); assert m.state() == 'tried'
    m = Mac(); m.boot(100, UP | {30: TAPS, 60: TAPS}); assert m.state() == 'shown'   # woke it, went away


def test_never_shown():
    for events in ({}, UP | {40: 'rm visible'}):   # never loads; hangs or crashes later
        m = Mac()
        m.boot(90, events); assert m.state() == 'gone' and m.on()
        m.boot(30, {}); assert m.original() and m.why() == 'not_shown'
    m = Mac(); m.boot(25, {}); assert m.state() == 'start'
    m = Mac(); m.boot(120, UP | {30: 'rm visible', 50: ': > visible'}); assert m.state() == 'shown'
    m = Mac(); m.boot(120, UP | {30: 'rm visible', 80: ': > visible'}); assert m.state() == 'gone'   # nobody got in since


def test_how_long_it_takes():   # the document says: wait a minute
    for slow in (False, True):   # the check of the plugin's signature runs into its own limit
        for unlocked, broken in ((20, 60), (20, 61), (20, 64), (20, 69)):   # the session is left, our screen never comes
            m = Mac(); m.flag('hang-codesign', slow); m.boot(broken + 50, UP | {unlocked: IN, broken: 'echo 0 > uid'}); assert m.state() == 'gone', broken
        m = Mac(); m.flag('hang-codesign', slow); m.boot(50, {5: 'echo 0 > uid'}); assert m.state() == 'gone'
    m = Mac(); m.boot(740, UP | {700: 'rm visible'}); assert m.state() == 'gone'   # stood there for long, then hung


def test_dark_display():
    dark = {12: ': > visible; : > dark'}
    m = Mac(); m.boot(100, UP | dark); assert m.state() == 'start' and m.on()   # no display was on: nothing to conclude
    m.boot(100, UP | dark | {50: 'rm dark'}); assert m.state() == 'shown'
    m = Mac(); m.boot(100, UP | {30: ': > dark'}); assert m.state() == 'shown'
    m = Mac(); m.boot(700, UP | {30: ': > dark'}); assert m.state() == 'idle'
    m = Mac(); m.boot(60, UP | dark | {30: 'echo 1 > tried'}); assert m.state() == 'tried'   # whoever types can see it


def test_clocks():
    m = Mac(); m.boot(100, UP | {40: 'echo 9000 > slept'}); assert m.state() == 'shown'   # asleep for hours, or the clock was set
    m = Mac(); m.boot(100, UP | {40: 'echo 9000 > slept; rm visible', 60: ': > visible'}); assert m.state() == 'shown'
    m = Mac(); m.flag('no-clock'); m.boot(100, UP); assert m.state() == 'start' and m.on()


def test_console_unknown():   # no answer does not mean nobody is there
    m = Mac(); m.boot(200, UP | {20: IN, 60: ': > no-console'}); assert m.state() == 'ok' and m.on()
    m = Mac(); m.boot(200, UP | {20: IN, 60: ': > hang-scutil'}); assert m.state() == 'ok' and m.on()
    m = tried(); m.boot(60, {0: ': > session'}); assert m.on() and m.state() == 'tried'   # no such key, and yet a desktop
    half = "cat > /dev/null; printf '<dictionary> {\\n%s'"
    m = tried(); m.tool('scutil', half % '  UID : 0\\n}\\n'); m.boot(60, {}); assert m.original()
    for scutil in (half % '' + '; exit 1', half % '  UID : 0\\n}\\n' + '; exit 1', half % '  UID : 0\\n', half % '}\\n', half % '  UID : 0\\n  UID : 501\\n}\\n',
                   half % '  UID : 88\\n}\\n', half % '  UID : \\n}\\n', 'cat > /dev/null; echo "  No such key"; exit 1', 'cat > /dev/null'):
        m = tried(); m.tool('scutil', scutil); m.boot(60, UP); assert m.on() and m.state() == 'tried', scutil
    m = tried(); m.flag('hang-pgrep'); m.boot(60, {}); assert m.on() and m.state() == 'tried'
    m = tried(); m.flag('no-console'); m.boot(60, UP); assert m.on() and m.state() == 'tried'
    m.flag('no-console', False); m.boot(20, UP); assert m.original()


def test_short_starts():
    m = Mac()
    for _ in range(3): m.boot(60, UP); assert m.on()
    m.boot(30, UP); assert m.original() and m.why() == 'never_logged_in'
    m = Mac()
    for last in ({20: IN}, {}, {}, {20: IN}, {}, {}): m.boot(60, UP | last)   # a login in between starts the count again
    m.boot(30, UP); assert m.on()
    m = Mac()
    for seconds in (60, 60, 700, 60, 60): m.boot(seconds, UP)                  # so does a long wait
    assert m.on() and m.state() == 'shown'


def test_no_signals():   # the login screen was up first: the rule goes back, and whoever is there is left alone
    for name in ('opd-unlock-guard.sh', 'restore_authdb.sh'):   # the shell's own kill gets past the stand-in
        odd = [l for l in (SRC / name).read_text().split('\n') if re.search(r'kill|HUP|TERM|launchctl', l) and not l.startswith('#') and 'pkill -CONT -x audiomxd' not in l]
        assert not odd, odd
    early = {0: 'echo 0 > uid; : > visible'}   # on the tablet it is, by a second or so
    m = tried(); m.boot(60, early); assert m.original() and m.why() == 'not_logged_in' and m.state() == 'start' and m.writes() == ['write']
    m.boot(60, early); assert m.original() and m.state() == 'start' and m.writes() == ['write']
    m = tried(); m.flag('refuse'); m.boot(60, early | {20: 'rm refuse'}); assert m.original() and m.why() == 'not_logged_in' and 'restart the tablet' in m.out
    m = tried(); m.tool('security', TOOLS['security'].replace('cat rule.plist', '[ -e writes ] && [ ! -e once ] && { : > once; exit 1; }; cat rule.plist'))
    m.boot(60, early); assert m.original() and m.state() == 'start'   # not read back the first time
    m = Mac(); (m.dir / 'native.plist').write_bytes(rule(NATIVE))   # opd-unlockd changed it
    m.boot(100, UP | {20: IN, 30: 'cp native.plist rule.plist', 60: LOCK + '; rm session'}); assert m.original() and not m.writes() and m.state() == 'start'


def test_pending_until_done():   # what the last start left goes only when Apple's rule is back, or somebody is in
    for how in ('authd-down', 'hang-security', 'refuse', 'drop'):
        m = tried(); m.flag(how)
        m.boot(60, UP); assert m.on() and m.state() == 'tried', how    # our screen being there again changes nothing
        m.boot(90, UP | {20: f'rm {how}'}); assert m.original() and m.state() == 'start' and m.why() == 'not_logged_in', how
    m = tried(); m.flag('refuse')
    m.boot(60, UP | {30: IN}); assert m.on() and m.state() == 'ok'
    m.flag('refuse', False); m.boot(60, UP); assert m.on() and m.state() == 'shown'
    m = Mac()
    for _ in range(3): m.boot(60, UP)
    m.flag('refuse'); m.boot(700, UP); assert m.on()
    m.flag('refuse', False); m.boot(30, UP); assert m.original() and m.why() == 'never_logged_in'


def test_guard_restarts():
    m = tried(); m.boot(60, UP, same=True); assert m.on() and m.state() == 'tried'   # the same start: still to be done
    m.boot(30, UP); assert m.original()
    m = tried(); m.flag('refuse'); m.boot(30, UP); m.boot(30, UP, same=True); assert m.state() == 'tried'
    m.flag('refuse', False); m.boot(30, UP, same=True); assert m.original()
    m = Mac(); m.flag('authd-down'); m.boot(60, UP | {20: 'rm authd-down'}); assert m.state() == 'shown'
    m = Mac(); (m.base / 'guard-state').write_text('garbage'); m.boot(60, UP); assert m.state() == 'shown'


def test_power_goes_while_switching():
    m = Mac(); (m.base / 'rule-pending').write_text('BOOT-0\n'); m.boot(30, {})
    assert m.original() and m.why() == 'switch_interrupted' and not (m.base / 'rule-pending').read_text()
    m = Mac(); (m.base / 'rule-pending').write_text('BOOT-1\n'); m.boot(60, UP); assert m.on() and m.state() == 'shown'   # being done now


def test_disk_refuses():   # a word that was not written is written again, not taken as written
    m = Mac(); (m.base / 'guard-state.new').mkdir()
    m.boot(60, UP | {20: 'echo 1 > tried', 40: f'rmdir "{m.base}/guard-state.new"'}); assert m.state() == 'tried'


def test_damaged():
    m = Mac(); m.flag('damaged'); m.boot(20, {}); assert m.original() and m.why() == 'plugin_damaged'
    m = Mac(); shutil.rmtree(m.dir / 'Library/Security'); m.boot(20, {}); assert m.original()
    m = Mac(); (m.dir / 'rule.plist').write_bytes(rule(NATIVE)); m.flag('damaged')
    m.boot(100, UP); assert m.original() and not m.writes() and not m.why() and m.state() == 'start'
    m = Mac(); m.flag('hang-codesign'); m.boot(90, UP); assert m.on() and m.state() == 'shown'   # slow is not damaged
    m = Mac(); m.boot(100, UP | {20: IN, 40: ': > damaged', 60: LOCK + '; rm session'}); assert m.original()   # looked at again at each lock


def test_rule_damaged():   # read, and neither Apple's nor ours: the backup, whatever the last start left
    for left, pending, why in (('', '', 'rule_damaged'), ('ok', '', 'rule_damaged'), ('tried', '', 'not_logged_in'), ('tried', 'BOOT-0\n', 'not_logged_in'), ('ok', 'BOOT-0\n', 'switch_interrupted')):
        m = Mac(); (m.dir / 'rule.plist').write_bytes(rule('unknown')); m.flag('no-daemon')
        if left: (m.base / 'guard-state').write_text(f'BOOT-0 {left} 0\n')
        (m.base / 'rule-pending').write_text(pending)
        m.boot(40, UP); assert m.original() and m.why() == why and m.state() == 'start' and m.writes() == ['write'], (left, m.why())
    m = Mac(); (m.dir / 'rule.plist').write_bytes(rule('unknown')); m.put('backup', b''); m.boot(100, UP)
    assert not m.writes() and not m.why() and m.out.count('can be used') == 1
    m = Mac(); (m.dir / 'rule.plist').write_bytes(rule('unknown')); m.flag('authd-down'); m.boot(60, UP); assert not m.writes()   # not read is not damaged


def test_sound_comes_back():
    m = Mac(); m.boot(60, UP | {30: 'echo T > audio'}); assert not m.killed()   # opd-unlockd is there and sees to it
    m.flag('no-daemon'); m.boot(60, UP); assert m.killed() == [CONT]
    m = Mac(); m.flag('no-daemon'); m.boot(60, UP | {20: IN, 30: 'echo T > audio'}); assert m.killed() == [CONT]


def test_beat():
    m = Mac(); m.boot(30, UP); assert (m.dir / 'var/run/opd-unlock-guard.beat').read_text() == 'BOOT-1\n'


def test_restore():
    for uid in ('', '0', '501'):   # whoever is there: the rule, and a word about what is left to do
        m = Mac(); (m.dir / 'uid').write_text(uid); m.flag('session', uid == '501'); (m.base / 'rule-pending').write_text('BOOT-0\n')
        assert m.restore() == 0 and m.original() and m.writes() == ['write'] and not (m.base / 'rule-pending').read_text()
        assert 'changed back' in m.out and 'save your work, then restart the tablet once' in m.out
        assert m.restore() == 0 and m.writes() == ['write'] and 'already' in m.out   # nothing to do the second time


def test_restore_rule():
    def with_(first, *also, at=1):
        r = plistlib.loads(rule(first)); r['mechanisms'][at:at] = also
        return plistlib.dumps(r)
    m = Mac(); (m.dir / 'rule.plist').write_bytes(with_(PLUGIN, 'New:policy'))   # only ours is turned back
    want = plistlib.loads(with_(NATIVE, 'New:policy'))
    assert m.restore() == 0 and plistlib.loads((m.dir / 'rule.plist').read_bytes()) == want
    r = plistlib.loads(rule(PLUGIN)); r['class'] = 'deny'
    broken = (b'<plist/>', with_(PLUGIN, PLUGIN), with_(PLUGIN, NATIVE), rule('builtin:nothing'), plistlib.dumps(r))
    for bad in broken:                                                          # read, and no good: the backup
        m = Mac(); (m.dir / 'rule.plist').write_bytes(bad); assert m.restore() == 0 and m.original() and 'using the backup' in m.out
    for bad in broken + (b'', b'not a plist', rule(PLUGIN), with_(NATIVE, NATIVE), with_(NATIVE, 'OPDUnlockPlugin:other')):   # neither is good
        m = Mac(); m.put('backup', bad); (m.dir / 'rule.plist').write_bytes(broken[0])
        assert m.restore() == 1 and not m.writes() and 'can be used' in m.out
        (m.dir / 'rule.plist').write_bytes(rule(PLUGIN)); assert m.restore() == 0 and m.original()   # a bad backup is not needed
    for what in ('authd-down', 'hang-security'):                                # not read: hands off
        m = Mac(); m.flag(what); assert m.restore() == 1 and not m.writes() and 'cannot be read' in m.out
    m = Mac(); m.flag('refuse'); assert m.restore() == 1 and 'FAIL' in m.out
    m = Mac(); m.flag('drop'); assert m.restore() == 1 and 'not the one written' in m.out
    m = Mac(); assert m.restore(OPD_UID='501') == 1 and m.on()


def test_restore_waits_for_the_lock():
    m = Mac(); lock = m.base / 'authdb.lock'
    p = subprocess.Popen(['flock', str(lock), 'sh', '-c', 'echo; sleep 0.5; echo written > "$1"', 'x', str(m.dir / 'first')], stdout=subprocess.PIPE)
    p.stdout.readline()
    assert m.restore() == 0 and (m.dir / 'first').exists() and m.original(); p.wait()


def run(name):
    try: globals()[name](); return f'ok {name}'
    except Exception: return f'FAILED {name}: ' + traceback.format_exc()[-900:]


if __name__ == '__main__':
    tests = [n for n in list(globals()) if n.startswith('test_') and (len(sys.argv) < 2 or n in sys.argv[1:])]
    with ProcessPoolExecutor(4) as pool: results = list(pool.map(run, tests))
    print('\n'.join(results))
    failed = sum(r.startswith('FAILED') for r in results)
    print(f'{"FAIL" if failed or not tests else "PASS"}: guard_test ({len(tests)} groups, {failed} failed)')
    sys.exit(failed or not tests)
