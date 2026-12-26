// SPDX-License-Identifier: BSD-2-Clause-Patent
// wuji-curtain DISPLAY FROM TO BEGAN [plain]: a dark window over the tablet's own display, the turn behind it, and away again; plain: only the turn.
// wuji-rotated starts it for one turn.
// The idea and the window's settings are from the OPPO Pad Mini port (OPDRotationTransitionController in OPDLiquidGlassUI.swift, BSD-2-Clause-Patent,
// Copyright (c) 2026 OPPO Pad Mini (OPD2515) Native macOS Port contributors); its blur and its fixed waits are not.
// How long each part takes, in /tmp/wuji-rotated.log:  defaults write org.unixnu.wuji-rotated timing -bool true
#import <AppKit/AppKit.h>
#include <notify.h>
#include <signal.h>
#include <sys/time.h>
#include <unistd.h>
#include "shared.h"

static CGDirectDisplayID gInner;
static int gFrom, gTo;
static uint64_t gBegan, gCame;                                   // when wuji-rotated decided, when the window came
static NSSize gSize;                                             // of the screen, once turned
static NSWindow *gWindow;
static Curtain gCurtain;
static double gStage[kStages], gAnswered = -1, gAngle = -1, gSized = -1;   // ms after gBegan; -1: not seen

static void watchdog(int ms)                                     // the kernel ends the process, whatever its threads do, and the window goes with it
{
    setitimer(ITIMER_REAL, &(struct itimerval){.it_value = {ms / 1000, ms % 1000 * 1000}}, NULL);
}
static int decide(void)
{
    return verdict(!CGDisplayIsAsleep(gInner) && !preference(CFSTR("locked")), reading(), gTo, (int)CGDisplayRotation(gInner), gFrom);
}
static double since(uint64_t then) {return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6 - then;}
static NSScreen *screen(void)
{
    for (NSScreen *s in NSScreen.screens) if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == gInner) return s;
    return nil;
}
static NSRect window(void)
{
    const NSRect f = screen().frame;
    const Box b = cover((Box){NSMinX(f), NSMinY(f), NSWidth(f), NSHeight(f)});
    return NSMakeRect(b.x, b.y, b.w, b.h);
}
static bool clear(void) {return displays() <= 1 && !CGDisplayIsAsleep(gInner) && inFront();}   // 0 displays: in the middle of a change
static void end(int result)                                      // the only way out, but for the watchdog
{
    [gWindow orderOut:nil];
    if (preference(CFSTR("timing"))) {
        NSLog(@"timing, ms after the decision to turn to %d: window %.0f, closed %.0f, asked %.0f, answered %.0f, angle %.0f, size %.0f, opening %.0f, gone %.0f, result %d",
              gTo, gStage[kComing], gStage[kOpaque], gStage[kTurning], gAnswered, gAngle, gSized, gStage[kGoing], since(gBegan), result);
    }
    exit(result);
}
static void tick(void)
{
    const bool angle = (int)CGDisplayRotation(gInner) == gTo, size = NSEqualSizes(screen().frame.size, gSize);
    const int stage = gCurtain.stage;
    if (stage >= kTurning && angle && gAngle < 0) gAngle = since(gBegan);
    if (stage >= kTurning && size && gSized < 0) gSized = since(gBegan);
    const Act act = curtainStep(&gCurtain, since(gCame), clear(), angle && size);
    if (act == kEnd) end(gCurtain.result);
    if (gCurtain.stage != stage) gStage[gCurtain.stage] = since(gBegan);
    if (gWindow.alphaValue != gCurtain.alpha) gWindow.alphaValue = gCurtain.alpha;
    if (act == kRefit) [gWindow setFrame:window() display:YES];
    if (act != kTurn) return;
    const int go = decide();
    if (go != kSent) end(go);
    if (!turn(gInner, gTo)) end(kSent);
    gAnswered = since(gBegan);
}
int main(int argc, char **argv)
{
    sigset_t alarms;                                             // what the starting process did to them comes down to here
    sigemptyset(&alarms);
    sigaddset(&alarms, SIGALRM);
    signal(SIGALRM, SIG_DFL);
    sigprocmask(SIG_UNBLOCK, &alarms, NULL);
    watchdog(kStartMs);
    if (argc != 5 && argc != 6) {fputs("wuji-curtain is started by wuji-rotated\n", stderr); return 64;}
    @autoreleasepool {
        gInner = (CGDirectDisplayID)strtoul(argv[1], NULL, 10);
        gFrom = atoi(argv[2]);
        gTo = atoi(argv[3]);
        gBegan = strtoull(argv[4], NULL, 10);
        if (argc == 6) {
            loadMonitorPanel();
            const int go = decide();
            if (go != kSent) return go;
            if (!turn(gInner, gTo)) return kSent;
            for (int i = 0; i < 100; ++i) {                      // the request may not be out of this process yet
                if ((int)CGDisplayRotation(gInner) == gTo) return kDone;
                usleep(10000);
            }
            return kSent;
        }
        for (int i = 0; i < kStages; ++i) gStage[i] = -1;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        if (!screen() || !clear()) return kCancelled;
        loadMonitorPanel();
        gSize = screen().frame.size;
        if ((gTo - gFrom) % 180) gSize = NSMakeSize(gSize.height, gSize.width);
        gWindow = [[NSWindow alloc] initWithContentRect:window() styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        gWindow.releasedWhenClosed = NO;
        gWindow.animationBehavior = NSWindowAnimationBehaviorNone;
        gWindow.hasShadow = NO;
        gWindow.ignoresMouseEvents = YES;                        // touches go where they went before
        gWindow.level = CGWindowLevelForKey(kCGAssistiveTechHighWindowLevelKey) + 10;   // our keyboard is at + 0, its callouts at + 2
        gWindow.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorTransient
            | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
        gWindow.backgroundColor = [NSColor colorWithSRGBRed:0.11 green:0.11 blue:0.12 alpha:1];
        gWindow.alphaValue = 0;
        watchdog(kWindowMs);
        gCame = nowMs();
        gStage[kComing] = since(gBegan);
        [gWindow orderFrontRegardless];
        notify_post("org.unixnu.wuji-touch.turning");            // WujiTouch notes where the windows are; the turn is asked for kFadeInMs + kOpaqueMs later at the earliest
        [NSTimer scheduledTimerWithTimeInterval:1 / 120. repeats:YES block:^(NSTimer *timer) {(void)timer; tick();}];
        [NSApp run];
    }
    return kSent;
}
