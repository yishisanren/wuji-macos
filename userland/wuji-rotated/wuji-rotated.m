// SPDX-License-Identifier: BSD-2-Clause-Patent
// wuji-rotated: turns the tablet's own display, whichever is the main one, the way the tablet is held. A LaunchAgent in the user's session (org.unixnu.wuji-rotated.plist).
// Reads kern.wuji_orientation (package/WujiSns.c: 0/90/180/270, -1 unknown, -2 dark: nothing to turn, and nothing asked of the display server) every 0.1 s (the kernel has watched it for 0.3 s by then) and, when a new direction is there at two looks,
// sets the rotation as the Displays settings do (MonitorPanel, as work/diag/test/rotate.js proved on the tablet).
// It acts only when the tablet's direction changes, so a rotation chosen by hand stays until the tablet is turned.
// wuji-curtain does the turning, so that a display server that does not answer holds up neither this nor the power key;
// behind a dark window while the tablet's display is the only one and the screen is not locked (shared.h: begin).
// A short press of the power key with the display lit, and a sleep of the whole tablet that nobody has ended, sleep the display (shared.h: asksDark).
//   lock:    defaults write org.unixnu.wuji-rotated locked -bool true
//   unlock:  defaults delete org.unixnu.wuji-rotated locked
//   turn without the curtain:  defaults write org.unixnu.wuji-rotated plain -bool true
// The decisions are in shared.h, their tests in test.c.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <crt_externs.h>
#include <signal.h>
#include <spawn.h>
#include "shared.h"

static Follow gFollow = kNobodyYet;
static pid_t gCurtain;                       // wuji-curtain, until it is reaped

static void powerKey(void)
{
    static int seen = -1;
    const int presses = number("kern.wuji_power_lit"), last = seen;
    seen = presses;
    if (!asksDark(last, presses)) return;
    char *const argv[] = {"pmset", "displaysleepnow", NULL}, *const env[] = {NULL};
    pid_t pid;
    int status = posix_spawn(&pid, "/usr/bin/pmset", NULL, NULL, argv, env);
    if (!status) waitpid(pid, &status, 0);
    NSLog(@"power key: display off (%d)", status);
}
static CGDirectDisplayID innerDisplay(void)
{
    CGDirectDisplayID ids[16];
    Screen s[16];
    uint32_t n = 0;
    if (CGGetOnlineDisplayList(16, ids, &n)) return 0;
    for (uint32_t i = 0; i < n; ++i) s[i] = (Screen){ids[i], CGDisplayVendorNumber(ids[i]), CGDisplayIsBuiltin(ids[i])};
    return pickInner(s, n);
}
static void start(CGDirectDisplayID inner, uint64_t now)
{
    static char path[] = "/private/var/ngpu/bin/wuji-curtain", plain[] = "plain";
    const How how = begin(&gFollow, displays(), inFront(), preference(CFSTR("plain")), now);
    const char *why = "it died";
    if (how != kItself) {
        char display[12], from[12], to[12], began[24];
        snprintf(display, sizeof display, "%u", inner);
        snprintf(from, sizeof from, "%d", gFollow.on);
        snprintf(to, sizeof to, "%d", gFollow.asked);
        snprintf(began, sizeof began, "%llu", now);
        char *const argv[] = {path, display, from, to, began, how == kPlain ? plain : NULL, NULL};
        const int failed = posix_spawn(&gCurtain, path, NULL, NULL, argv, *_NSGetEnviron());
        if (!failed) return;
        gCurtain = 0;
        why = strerror(failed);
    }
    NSLog(@"turned without wuji-curtain: %s", why);
    loadMonitorPanel();
    turn(inner, gFollow.asked);
    sent(&gFollow, nowMs());
}
static void tick(CFRunLoopTimerRef timer, void *info)
{
    @autoreleasepool {
        powerKey();
        const uint64_t now = nowMs();
        const int left = gFollow.left;
        if (gCurtain) {
            int status = 0;
            const pid_t got = waitpid(gCurtain, &status, WNOHANG);
            const int error = errno;
            if (got < 0) NSLog(@"waiting for wuji-curtain: %s", strerror(error));
            if (reaped(gCurtain, got, error, &status)) {
                gCurtain = 0;
                ended(&gFollow, status, now);
                if (status && status != kSent << 8) NSLog(@"wuji-curtain ended with 0x%x%s", status, gFollow.failures < kFailures ? "" : ", no more curtains");
            } else if (now - gFollow.at > kStuckMs) {
                kill(gCurtain, SIGKILL);     // it did not even come as far as its own watchdog
            }
        }
        const bool moved = look(&gFollow, reading(), now);
        if (gFollow.seen == kDark || (!moved && !left)) return;  // nearly always: two sysctls and no more, ten times a second
        const CGDirectDisplayID inner = innerDisplay();
        if (!inner) return;
        const bool may = !CGDisplayIsAsleep(inner) && !preference(CFSTR("locked"));
        const bool go = follow(&gFollow, (int)CGDisplayRotation(inner), moved, gCurtain, may, now);
        if (left && !gFollow.left) NSLog(@"display at %d, wanted %d", gFollow.on, gFollow.posture);
        if (!go) return;
        NSLog(@"tablet turned: %d (try %d)", gFollow.posture, kTries - gFollow.left + 1);
        start(inner, now);
    }
}
int main(void)
{
    NSLog(@"started, orientation %d; takes back a dark display", reading());   // wake-check.sh looks for these words in the program
    CFRunLoopTimerRef timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent(), kPollMs / 1000.0, 0, 0, tick, NULL);
    CFRunLoopTimerSetTolerance(timer, 0.05);
    CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopCommonModes);
    CFRunLoopRun();
    return 0;
}
