#!/usr/bin/env python3
"""USB serial console of an image booted with wuji-f=0x1.
usage: usbcon.py log OUT.txt [SECONDS]   wait for the port, record it, send the lines appended to OUT.txt.in
       usbcon.py run OUT.txt 'command' [SECONDS]   run a root shell command (needs the diag addon), print its output
       usbcon.py get OUT.txt REMOTE LOCAL   fetch a file (base64 lines, damaged ones asked for again, MD5 checked)
       usbcon.py reset OUT.txt           back to the boot loader (wuji-autoreset)"""
import base64, glob, hashlib, os, re, select, subprocess, sys, termios, time, tty

MAC = os.path.realpath(__file__ + '/../../../out/usb-on-mac')   # is there while the tablet's cable is in the Mac (viamac/ssh.sh)


def port():
    for d in glob.glob('/sys/class/tty/ttyACM*'):
        try:
            u = os.path.realpath(d + '/device/..')
            if open(u + '/idVendor').read().strip() == '1209' and open(u + '/idProduct').read().strip() == '316d':
                return '/dev/' + os.path.basename(d)
        except OSError:
            pass


def mark(there):
    """The scripts that ask whether the cable is in (big.sh TTY=, sleep-trial.sh and wake-check.sh SYS=) look here while it is in the Mac."""
    d = os.path.dirname(MAC) + '/mac-port'
    os.makedirs(d + '/ttyACM0/device', exist_ok=True)
    open(d + '/ttyACM0/idProduct', 'w').write('316d' if there else '')
    a, b = d + '/shut', d + '/open'
    if not os.path.exists(a) and not os.path.exists(b):
        open(a, 'w').close()
    if os.path.exists(a if there else b):
        os.replace(a, b) if there else os.replace(b, a)


def opened(end):
    """Where to read, where to write, what to end and its name; None while there is no port. On the Mac relay.py waits for it and says "open"."""
    if os.path.exists(MAC):
        p = subprocess.Popen(['ssh', '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=3', 'mac',
                              'exec caffeinate -is /usr/bin/python3 -I wuji-usb/relay.py 2>&1'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        word = b''
        while not word.endswith(b'\n') and os.path.exists(MAC) and time.time() < end:
            if select.select([p.stdout], [], [], 1)[0]:
                d = os.read(p.stdout.fileno(), 1)
                if not d:
                    break
                word += d
        if not word.startswith(b'open '):
            p.kill()
            p.wait()
            return None
        mark(True)
        return p.stdout.fileno(), p.stdin.fileno(), p, 'the Mac ' + word.decode()[5:].strip()
    p = port()
    if not p:
        return None
    fd = os.open(p, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)   # one open: DTR rises once, the replay is kept
    tty.setraw(fd)
    return fd, fd, None, p


def log(out, seconds):
    end, sent = time.time() + seconds, 0
    open(out + '.in', 'w').close()
    with open(out, 'ab', buffering=0) as f:
        while time.time() < end:
            mac = None
            try:
                o = opened(end)
                if not o:
                    time.sleep(0.3)
                    continue
                fd, to, mac, name = o
                os.write(to, b"\n")   # ends whatever the tty echoed back before setraw
                f.write(f'[host {time.strftime("%T")}] open {name}\n'.encode())
                due = 0   # when the next line may go: the shell job polls the last line once a second
                while time.time() < end:
                    if select.select([fd], [], [], 0.2)[0]:
                        d = os.read(fd, 65536)
                        if not d:
                            break
                        f.write(d)
                    lines = open(out + '.in').read().split('\n')[:-1]
                    if sent < len(lines) and time.time() >= due:   # one line, then the log again: gputest.py takes 5 s of silence as a failure
                        b = lines[sent].encode() + b'\n'
                        for i in range(0, len(b), 128):   # the tablet takes one packet at a time and drops the rest
                            os.write(to, b[i:i + 128])
                            time.sleep(0.04)
                        sent, due = sent + 1, time.time() + 1.2
            except (OSError, termios.error) as e:
                f.write(f'[host {time.strftime("%T")}] {e}\n'.encode())
                time.sleep(1)
            finally:
                if mac:
                    mark(False)
                    mac.kill()
                    mac.wait()


def torn(word):
    """A pattern for word that another core's time stamp may have fallen into: "w[  105.706] sh1798: ..." (scripts/ios/whole.pl). What follows it stays as it came."""
    return r'(?:\[ *\d+\.\d{3}\] )?'.join(map(re.escape, word))


def run(out, command, seconds):
    n = str(int(time.time() * 10))
    code = base64.b64encode(command.encode()).decode()
    if len(code) > 800:   # the kernel's line buffer has 1024 bytes: send the parts, then run them
        parts = [code[i:i + 600] for i in range(0, len(code), 600)]
        lines = [f'{n}{i:03} ' + base64.b64encode(f'printf %s {x} >> /var/tmp/w{n}'.encode()).decode() for i, x in enumerate(parts)]
        code = base64.b64encode(f'base64 -d < /var/tmp/w{n} | /bin/sh; rm -f /var/tmp/w{n}'.encode()).decode()
    else:
        lines = []
    with open(out + '.in', 'a') as f:
        f.write(''.join(x + '\n' for x in lines) + n + ' ' + code + '\n')
    seconds += 2 * len(lines)
    end = time.time() + seconds
    while time.time() < end:
        time.sleep(0.5)
        t = open(out, errors='replace').read()
        if re.search(torn(f'wsh: end {n}') + r'\b', t):
            break
    if time.time() >= end:
        print('(no end seen)')
    return [m[1].strip() for m in re.finditer(torn(f'wsh{n}: ') + '(.*)', open(out, errors='replace').read())]


def get(out, remote, local):
    t, got = '/var/tmp/usbget', {}
    head = run(out, f'base64 -b 180 -i {remote} > {t}; wc -l < {t}; md5 -q {remote}', 30)
    count, md5 = int(head[0]) + 1, head[1]
    for _ in range(4 + count // 1500):   # 1500 lines at a time: the console's ring holds 1 MiB
        bad = [i for i in range(1, count + 1) if i not in got]
        if not bad or bad == [count]:
            break
        pick = f'{bad[0]},{bad[0] + 1499}p' if len(bad) > 150 else ''.join(f'{i}p;' for i in bad)
        for x in run(out, f'cat -n {t} | sed -n "{pick}" | sed "s/^ */L/"', 40):
            m = re.fullmatch(r'L(\d+)\s+([A-Za-z0-9+/]+=*)', x)
            if m and (len(m[2]) == 180 or int(m[1]) >= count - 1):
                got[int(m[1])] = m[2]
    data = base64.b64decode(''.join(got[i] for i in sorted(got)))
    ok = hashlib.md5(data).hexdigest() == md5
    open(local, 'wb').write(data)
    print(f'{local}: {len(data)} bytes, MD5 ' + ('ok' if ok else f'WRONG, {len(bad)} lines missing'))
    sys.exit(not ok)


a = sys.argv
if a[1] == 'log':
    log(a[2], int(a[3]) if len(a) > 3 else 1500)
elif a[1] == 'run':
    print('\n'.join(run(a[2], a[3], int(a[4]) if len(a) > 4 else 30)))
elif a[1] == 'get':
    get(a[2], a[3], a[4])
elif a[1] == 'reset':
    open(a[2] + '.in', 'a').write('reset\n')
