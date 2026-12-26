// SPDX-License-Identifier: BSD-2-Clause-Patent
// What wuji-rotated (always there) and wuji-curtain (there for one turn) decide, in plain C for test.c; below that, what both ask of macOS.
#pragma once
#include <errno.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <sys/wait.h>

// ---- wuji-rotated: where to turn the display, and when. Another process does it (wuji-curtain), with its window or without.
// Until it is settled, and when the tablet is held another way, every look goes through this from the top, in follow():
//   the display has changed, to what we asked for    ours: nothing is under way any more
//   the display has changed otherwise                by hand: settled, it stays until the tablet is held another way
//   held another way for kHoldMs, lit, not locked    the new posture: not settled, kTries requests, the first try may have the window
//   not settled, a process or its request under way  wait
//   not settled, the display is as the tablet        settled
//   not settled, dark, locked or being turned        wait
//   not settled                                      start a process
enum {kPollMs = 100, kHoldMs = 300, kSettleMs = 3000, kTries = 2, kStuckMs = 4000, kFailures = 2, kDied = 3};
enum {kDark = -2, kLitMs = 1000};                               // a reading: the tablet's display is dark and its sensors rest (kernels before T464 never say so); within kLitMs of it they know a direction again
// seen, since: the last reading and when it began. posture: how the tablet was last held (-1 none yet). left: the requests it may still take, 0: settled.
// fresh: no process yet for this posture. on: the display at the last look. asked: what the last process asks for, until it is there (-1 nothing).
// dark: when the last look in the dark was (0: none since the last direction). there: the display was seen there, by one look so far. at: when that process was started, then when it ended. window: it has one.
// failures: curtains killed, running. died: the last process neither ended as it should nor was killed by a watchdog: the turns that
// wuji-rotated does itself before it tries one again.
typedef struct {int seen, posture, left, on, asked, failures, died; bool fresh, there, window; uint64_t since, dark, at;} Follow;
#define kNobodyYet {.seen = -1, .posture = -1, .on = -1, .asked = -1}

static inline bool otherwise(int reading, int posture)           // a reading that is no direction says nothing against it
{
    return reading >= 0 && reading <= 270 && reading % 90 == 0 && reading != posture;
}
static inline bool look(Follow *f, int reading, uint64_t now)    // held another way?
{
    if (reading == kDark) f->dark = now;
    if (reading != f->seen) {
        f->seen = reading;
        f->since = now;
        if (reading >= 0 && f->dark && now - f->dark < kLitMs) {f->since -= kHoldMs; f->dark = 0;}    // the first one after the dark: it was held so before
    }
    return otherwise(f->seen, f->posture) && now - f->since >= kHoldMs;
}
// Start a process now? on: where the display is. busy: there is one. may: the display is lit and its rotation not locked.
static inline bool follow(Follow *f, int on, bool moved, bool busy, bool may, uint64_t now)
{
    if (on == f->asked && (f->there || !busy)) {f->asked = -1; f->on = on;}     // one look can be wrong while displays come and go
    else if (on != f->asked && on != f->on) {f->left = 0; f->on = on;}
    f->there = on == f->asked;
    if (!busy && now - f->at >= kSettleMs) f->asked = -1;        // it did not come, and what comes from now on is somebody else's
    if (moved && may) {f->posture = f->seen; f->left = kTries; f->fresh = true;}
    if (busy || f->asked >= 0) return false;
    if (on == f->posture) f->left = 0;
    return f->left && may && !otherwise(f->seen, f->posture);
}
// The window: only for the first try, and not over a lock screen or another user's, nor next to or mirrored with another display.
// Without it, and if the last process died, wuji-rotated does it itself, though the call could hang: that one did not die of a hang.
typedef enum {kCurtain, kPlain, kItself} How;
static inline How begin(Follow *f, unsigned displays, bool front, bool plain, uint64_t now)
{
    f->window = f->fresh && displays == 1 && front && !plain && f->failures < kFailures;
    f->fresh = false;
    f->asked = f->posture;
    f->at = now;
    if (f->window) return kCurtain;
    if (!f->died) return kPlain;
    --f->died;
    return kItself;
}
static inline void sent(Follow *f, uint64_t now)                 // or perhaps sent: it may still come
{
    f->at = now;
    if (f->left && !f->fresh) --f->left;                         // fresh: that was for the posture before
}
// How wuji-curtain ends, if it is not killed: it saw the display arrive; it asked for the turn, no more is known; it did not ask;
// it did not because somebody else had turned the display.
enum {kDone, kSent, kCancelled, kByHand};
static inline bool reaped(pid_t pid, pid_t got, int error, int *status)   // got, error: what waitpid said. False: ask again at the next look
{
    if (got == pid) return true;
    if (got >= 0 || error != ECHILD) return false;
    *status = kSent << 8;                                        // somebody else has had its status
    return true;
}
static inline void ended(Follow *f, int status, uint64_t now)
{
    const int result = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    const bool failed = result < 0 || result > kByHand;
    const int signal = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
    const bool hung = signal == SIGALRM || (signal == SIGKILL && now - f->at > kStuckMs);          // its own watchdog, or wuji-rotated
    f->died = failed && !hung ? kDied : 0;
    if (f->window) f->failures = result == kDone ? 0 : f->failures + failed;
    if (failed || result == kSent) {sent(f, now); return;}
    if (result != kDone) f->asked = -1;                          // kDone: follow() has yet to see it there
    if (result != kCancelled && !f->fresh) f->left = 0;
}

// The tablet's own display among those online: the built-in one, else the one with our EDID's vendor "UNX" (an external one has another).
// 0: not there, and then no display is turned.
typedef struct {uint32_t id, vendor; int builtIn;} Screen;
static inline uint32_t pickInner(const Screen *s, unsigned n)
{
    for (unsigned i = 0; i < n; ++i) if (s[i].builtIn) return s[i].id;
    for (unsigned i = 0; i < n; ++i) if (s[i].vendor == 0x55D8) return s[i].id;
    return 0;
}

// ---- wuji-curtain: in, turn, wait for the display, out
enum {kFadeInMs = 100, kOpaqueMs = 33, kRedrawMs = 50, kFadeOutMs = 180, kMostMs = 1500};
enum {kStartMs = 3000, kWindowMs = 1600};                        // its watchdog: all it has, and from the window on

typedef enum {kWait, kTurn, kRefit, kEnd} Act;
enum {kComing, kOpaque, kTurning, kRedrawing, kGoing, kStages};
typedef struct {int stage, result; double since, alpha;} Curtain;
// Right before the turn: kSent, go ahead, or how to end instead. from: where wuji-rotated saw the display when it decided. may: as in follow().
static inline int verdict(bool may, int reading, int to, int on, int from)
{
    return on != from ? kByHand : may && !otherwise(reading, to) ? kSent : kCancelled;
}
// now: ms since the window came. clear: still our screen, lit, and the only one. there: the display has the angle and the size asked for.
static inline Act curtainStep(Curtain *c, double now, bool clear, bool there)
{
    Act act = kWait;
    if (!clear || now >= kMostMs) {
        c->result = c->stage < kTurning ? kCancelled : c->stage > kTurning || there ? kDone : kSent;
        return kEnd;
    }
    switch (c->stage) {
    case kComing:
        c->alpha = now < kFadeInMs ? now / kFadeInMs : 1;
        if (c->alpha < 1) return kWait;
        break;
    case kOpaque:                                                // some frames for the panel to show it closed
        if (now - c->since < kOpaqueMs) return kWait;
        act = kTurn;
        break;
    case kTurning:
        if (!there) return kWait;
        act = kRefit;
        break;
    case kRedrawing:                                             // and some for the programs to lay out anew
        if (now - c->since < kRedrawMs) return kWait;
        break;
    default:
        c->alpha = 1 - (now - c->since) / kFadeOutMs;
        if (c->alpha > 0) return kWait;
        c->alpha = 0;
        c->result = kDone;
        return kEnd;
    }
    ++c->stage;
    c->since = now;
    return act;
}
// The window for a screen (AppKit's coordinates, y upwards): it covers it before and after a quarter turn,
// whether the turn keeps the window's distance from the top of the screen or from the bottom. It reaches past the screen; there is no other one.
typedef struct {double x, y, w, h;} Box;
static inline Box cover(Box s)
{
    const double side = s.w > s.h ? s.w : s.h, less = s.w > s.h ? s.w - s.h : s.h - s.w;
    return (Box){s.x, s.y - less, side, side + less};
}

// ---- kern.wuji_power_lit (package/ButtonProbe.cpp) ----
// Another number: somebody has asked for a dark display since. With this bit, which kernels before 2026-12-24 never set, that is taken back.
static inline bool asksDark(int last, int now) {return last >= 0 && now != last && !(now & 1 << 30);}

#ifdef __OBJC__
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <sys/sysctl.h>

static inline uint64_t nowMs(void) {return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000;}
static inline int number(const char *name)                      // -1: this kernel has no such value
{
    int value = -1;
    size_t size = sizeof value;
    return sysctlbyname(name, &value, &size, NULL, 0) ? -1 : value;
}
static inline int reading(void) {return number("kern.wuji_orientation");}
static inline bool preference(CFStringRef key)
{
    CFStringRef app = CFSTR("org.unixnu.wuji-rotated");
    CFPreferencesAppSynchronize(app);
    return CFPreferencesGetAppBooleanValue(key, app, NULL);
}
static inline unsigned displays(void)                                   // mirrored and sleeping ones too
{
    uint32_t n = 0;
    CGGetOnlineDisplayList(0, NULL, &n);
    return n;
}
static inline bool inFront(void)                                        // this session has the display and is not locked; not known: no
{
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return [session[(__bridge NSString *)kCGSessionOnConsoleKey] boolValue] && ![session[@"CGSSessionScreenIsLocked"] boolValue];
}
static inline void loadMonitorPanel(void)
{
    if (![[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/MonitorPanel.framework"] load]) NSLog(@"MonitorPanel not loaded");
}
static inline bool turn(CGDirectDisplayID inner, int degrees)
{
    @try {
        NSObject *manager = [NSClassFromString(@"MPDisplayMgr") new];
        for (NSObject *display in [manager valueForKey:@"displays"]) {
            if ([[display valueForKey:@"displayID"] unsignedIntValue] != inner) continue;
            [display setValue:@(degrees) forKey:@"orientation"];
            return true;
        }
        NSLog(@"no MonitorPanel display %u", inner);
    } @catch (NSException *e) {
        NSLog(@"MonitorPanel: %@", e);
    }
    return false;
}
#endif
