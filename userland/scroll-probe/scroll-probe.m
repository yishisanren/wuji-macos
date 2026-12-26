// SPDX-License-Identifier: BSD-2-Clause-Patent
// scroll-probe: can two fingers on the tablet's screen become a mouse wheel for programs that draw their own pages? Three questions:
//   A  does a program in the background see every finger, with a number that stays its own
//   B  does a made-up wheel give the lines it should, and is everything as before once it is gone
//   C  may a program in the background put the cursor somewhere and scroll the program in front
// Run by probe.sh, which also makes the simulated taps (needs root, this must not have it):
//   who              which programs have windows, and whether they bring Flutter
//   auto             nobody at the tablet: the map of the panel, B, C with made-up movement
//   touch            two minutes of a user's fingers, told on the screen: A, B next to normal use, C with fingers
//   follow BUNDLE    a minute in which two fingers scroll that program's windows
// Only counts, sums of lines and yes or no are written: no coordinates, no window titles, no keys. "tap" lines are places of its own
// choosing, for probe.sh. The touch screen is listened to only in the unlocked session of the user who runs it; locked, away or unknown
// ends the process, and with it the client, the wheel and the window.
#import <AppKit/AppKit.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
// Private or without a public header; IOHIDFamily's HID/ and tools/IOHIDEventSystemMonitor.c use the same.
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient *IOHIDServiceClientRef;
typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDUserDevice *IOHIDUserDeviceRef;
typedef void (*EventCallback)(void *target, void *refcon, void *sender, IOHIDEventRef event);
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreateWithType(CFAllocatorRef allocator, uint32_t type, CFDictionaryRef attributes);
extern void IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern void IOHIDEventSystemClientRegisterEventCallback(IOHIDEventSystemClientRef client, EventCallback callback, void *target, void *refcon);
extern void IOHIDEventSystemClientScheduleWithRunLoop(IOHIDEventSystemClientRef client, CFRunLoopRef loop, CFStringRef mode);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern Boolean IOHIDServiceClientConformsTo(IOHIDServiceClientRef service, uint32_t page, uint32_t usage);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);
extern Boolean IOHIDServiceClientSetProperty(IOHIDServiceClientRef service, CFStringRef key, CFTypeRef value);
extern uint32_t IOHIDEventGetType(IOHIDEventRef event);
extern CFIndex IOHIDEventGetIntegerValue(IOHIDEventRef event, uint32_t field);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, uint32_t field);
extern CFArrayRef IOHIDEventGetChildren(IOHIDEventRef event);
extern IOHIDUserDeviceRef IOHIDUserDeviceCreateWithOptions(CFAllocatorRef allocator, CFDictionaryRef properties, uint32_t options);
extern int IOHIDUserDeviceHandleReport(IOHIDUserDeviceRef device, const uint8_t *report, CFIndex length);
enum {kMonitor = 1};                                    // kIOHIDEventSystemClientTypeMonitor: needs ...hid.client.event-monitor
#include "probe_logic.h"

static uint64_t nowMs(void) {return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000;}
static void line(const char *format, ...) __attribute__((format(printf, 1, 2)));
static void line(const char *format, ...)
{
    va_list a;
    va_start(a, format);
    vprintf(format, a);
    va_end(a);
    putchar('\n');
    fflush(stdout);
}
static void stop(int rc, const char *why) __attribute__((noreturn));
static void stop(int rc, const char *why) {line("STOPPED: %s", why); _exit(rc);}     // the kernel takes back the client and the wheel; the window sees its input end

// ---- Where it may run at all: this user's session, on the screen, logged in, not locked. Anything unknown is a no.
static bool sessionOpen(void)
{
    NSDictionary *const s = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return s && getuid() != 0 && [s[(__bridge id)kCGSessionOnConsoleKey] isEqual:@YES] && [s[(__bridge id)kCGSessionLoginDoneKey] isEqual:@YES]
        && [s[(__bridge id)kCGSessionUserIDKey] isEqual:@(getuid())] && ![s[@"CGSSessionScreenIsLocked"] boolValue];
}
static void mustBeOpen(void) {if (!sessionOpen()) stop(3, "the session is locked, away or unknown");}

// ================ The window: a program of its own, in front. It counts what reaches it and says so when asked.
static NSWindow *gBack, *gTarget;                       // the whole screen, and the window to be scrolled on top of it
static NSTextField *gLabel;
static NSTextView *gText;
static NSScrollView *gScroll;
static struct {int wheel, elsewhere, precise, phase, down, drag, right, moved; double sx, sy, u, v;} gSeen;

static NSEvent *seen(NSEvent *e)
{
    switch (e.type) {
    case NSEventTypeScrollWheel:
        if (e.window != gTarget) {++gSeen.elsewhere; break;}
        ++gSeen.wheel;
        gSeen.sx += e.scrollingDeltaX;
        gSeen.sy += e.scrollingDeltaY;
        gSeen.precise += e.hasPreciseScrollingDeltas;
        gSeen.phase += e.phase != NSEventPhaseNone || e.momentumPhase != NSEventPhaseNone;
        break;
    case NSEventTypeLeftMouseDown: {
        const CGRect all = CGDisplayBounds(CGMainDisplayID());
        const CGPoint p = CGEventGetLocation(e.CGEvent);
        ++gSeen.down;
        gSeen.u = p.x / all.size.width;
        gSeen.v = p.y / all.size.height;
        break;
    }
    case NSEventTypeLeftMouseDragged: ++gSeen.drag; break;
    case NSEventTypeRightMouseDown: ++gSeen.right; break;
    case NSEventTypeMouseMoved: ++gSeen.moved; break;
    default: break;
    }
    return e;
}
static CGPoint middle(void)                             // of the target, from the top left of the screen
{
    const NSRect f = gTarget.frame;
    return CGPointMake(NSMidX(f), CGDisplayBounds(CGMainDisplayID()).size.height - NSMidY(f));
}
static void place(CGPoint p) {CGWarpMouseCursorPosition(p); CGAssociateMouseAndMouseCursorPosition(true);}
static void answer(void)
{
    int length = 0, breaks = 0;                         // of f and j in turn: a letter twice in a row is one lost or one doubled
    unichar last = 0;
    NSString *const text = gText.string.lowercaseString;
    for (NSUInteger i = 0; i < text.length; ++i) {
        const unichar c = [text characterAtIndex:i];
        if (c != 'f' && c != 'j') continue;
        ++length;
        breaks += c == last;
        last = c;
    }
    const CGPoint m = middle();
    line("wheel=%d elsewhere=%d sx=%f sy=%f precise=%d phase=%d down=%d drag=%d right=%d moved=%d u=%f v=%f cx=%f cy=%f active=%d inside=%d "
         "bars=%d page=%f selected=%lu length=%d breaks=%d number=%ld", gSeen.wheel, gSeen.elsewhere, gSeen.sx, gSeen.sy, gSeen.precise, gSeen.phase,
         gSeen.down, gSeen.drag, gSeen.right, gSeen.moved, gSeen.u, gSeen.v, m.x, m.y, NSApp.active, NSPointInRect(NSEvent.mouseLocation, gTarget.frame),
         NSScroller.preferredScrollerStyle == NSScrollerStyleLegacy, gScroll.contentView.bounds.origin.y, (unsigned long)gText.selectedRange.length,
         length, breaks, (long)gTarget.windowNumber);
}
static void command(NSString *c)
{
    if ([c hasPrefix:@"say "]) gLabel.stringValue = [c substringFromIndex:4];
    else if ([c isEqualToString:@"show"]) [gTarget makeKeyAndOrderFront:nil];
    else if ([c isEqualToString:@"hide"]) [gTarget orderOut:nil];
    else if ([c isEqualToString:@"read"]) {             // a long text, in its middle
        NSMutableString *const s = [NSMutableString string];
        for (int i = 1; i <= 400; ++i) [s appendFormat:@"%d  the quick brown fox jumps over the lazy dog\n", i];
        gText.string = s;
        gText.selectedRange = NSMakeRange(0, 0);
        [gTarget makeFirstResponder:nil];
        [gText layoutSubtreeIfNeeded];
        [gText scrollPoint:NSMakePoint(0, gText.frame.size.height / 2)];
    } else if ([c isEqualToString:@"type"]) {
        gText.string = @"";
        [gTarget makeFirstResponder:gText];
    } else if ([c isEqualToString:@"in"]) place(middle());
    else if ([c isEqualToString:@"out"]) {              // on the screen-wide window, left of the target
        const CGRect all = CGDisplayBounds(CGMainDisplayID());
        place(CGPointMake(all.size.width * .05, all.size.height * .35));
    } else if ([c isEqualToString:@"zero"]) memset(&gSeen, 0, sizeof gSeen);
    else if ([c isEqualToString:@"tell"]) answer();
}
static int window(void)
{
    alarm(300);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    const NSRect all = NSScreen.mainScreen.frame;
    const CGFloat w = all.size.width, h = all.size.height;
    gBack = [[NSWindow alloc] initWithContentRect:all styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    gBack.backgroundColor = NSColor.darkGrayColor;
    gLabel = [NSTextField wrappingLabelWithString:@""];
    gLabel.font = [NSFont systemFontOfSize:30];
    gLabel.textColor = NSColor.whiteColor;
    gLabel.alignment = NSTextAlignmentCenter;
    gLabel.frame = NSMakeRect(w * .05, h * .8, w * .9, h * .13);
    [gBack.contentView addSubview:gLabel];
    gTarget = [[NSWindow alloc] initWithContentRect:NSMakeRect(w * .15, h * .42, w * .7, h * .33) styleMask:NSWindowStyleMaskTitled
                                            backing:NSBackingStoreBuffered defer:NO];
    gScroll = [NSTextView scrollableTextView];
    gText = (NSTextView *)gScroll.documentView;
    gText.font = [NSFont systemFontOfSize:20];
    gText.automaticSpellingCorrectionEnabled = gText.automaticTextReplacementEnabled = gText.automaticTextCompletionEnabled = NO;
    gScroll.verticalLineScroll = 40;                    // as Flutter counts
    gTarget.contentView = gScroll;
    gTarget.acceptsMouseMovedEvents = YES;
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskAny handler:^NSEvent *(NSEvent *e) {return seen(e);}];
    [gBack orderFrontRegardless];                       // also when the system keeps it from becoming active: then the first tap does that
    [NSApp activateIgnoringOtherApps:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char text[1000];
        while (fgets(text, sizeof text, stdin)) {
            text[strcspn(text, "\n")] = 0;
            NSString *const c = @(text);
            dispatch_sync(dispatch_get_main_queue(), ^{command(c);});
        }
        _exit(0);                                       // the other half is gone
    });
    [NSApp run];
    return 0;
}

// ================ The other half: in the background, all on the main thread.
static int gDown = -1;                                  // to the window and back
static FILE *gUp;
static pid_t gWindow;
static Hands gHands;
static int gOther, gFrames, gTop, gLandings, gRefused;  // events that are no touch; reports; most fingers at once; first fingers; reports the kernel did not take
static double gX, gY;                                   // where the last first finger landed, on the panel
static Fit gFit;
static Step *gStep;
static bool gPassed;
static bool gFollowing;
static void followFrame(void);

static bool spin(double seconds, bool (^done)(void))    // lets events in until done, or that many seconds; done: may be nil
{
    const uint64_t end = nowMs() + (uint64_t)(seconds * 1000);
    for (;;) @autoreleasepool {
        if (done && done()) return true;
        if (nowMs() >= end) return false;
        mustBeOpen();
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .004, true);
    }
}
static void tell(NSString *command) {if (dprintf(gDown, "%s\n", command.UTF8String) < 0) stop(5, "the window is gone");}
static NSDictionary<NSString *, NSNumber *> *ask(void)
{
    char text[2000];
    tell(@"tell");
    if (!fgets(text, sizeof text, gUp)) stop(5, "the window is gone");
    NSMutableDictionary *const d = [NSMutableDictionary dictionary];
    for (char *rest = text, *word; (word = strsep(&rest, " \n"));) {
        char *const value = strchr(word, '=');
        if (value) {*value = 0; d[@(word)] = @(atof(value + 1));}
    }
    return d;
}
static int whole(NSDictionary<NSString *, NSNumber *> *d, NSString *key) {return d[key].intValue;}
static void openWindow(void)
{
    char path[PATH_MAX], name[] = "scroll-probe", mode[] = "window";
    uint32_t size = sizeof path;
    int s[2];
    posix_spawn_file_actions_t a;
    char *const argv[] = {name, mode, NULL};
    signal(SIGPIPE, SIG_IGN);
    if (_NSGetExecutablePath(path, &size) || socketpair(AF_UNIX, SOCK_STREAM, 0, s)) stop(5, "no way to start the window");
    fcntl(s[0], F_SETFD, FD_CLOEXEC);                   // or the window would hold its own input open
    posix_spawn_file_actions_init(&a);
    posix_spawn_file_actions_adddup2(&a, s[1], 0);
    posix_spawn_file_actions_adddup2(&a, s[1], 1);
    posix_spawn_file_actions_addclose(&a, s[1]);
    if (posix_spawn(&gWindow, path, &a, NULL, argv, environ)) stop(5, "the window does not start");
    close(s[1]);
    gDown = s[0];
    gUp = fdopen(s[0], "r");
    spin(1.5, nil);
    ask();
}
static void closeWindow(void) {fclose(gUp); gDown = -1; spin(.7, nil);}

static void onEvent(void *target, void *refcon, void *sender, IOHIDEventRef e)
{
    (void)target; (void)refcon; (void)sender;
    mustBeOpen();                                       // before anything in it is looked at
    if (IOHIDEventGetType(e) != kDigitizerEvent) {++gOther; return;}
    Frame f = {0};
    frameAdd(&f, e, 0);
    const bool none = gHands.n == 0;
    handsFrame(&gHands, &f);
    ++gFrames;
    if (gHands.n > gTop) gTop = gHands.n;
    if (none && gHands.n) {++gLandings; gX = gHands.f[0].x; gY = gHands.f[0].y;}
    if (gStep && stepFrame(gStep, &gHands, nowMs())) gPassed = true;
    if (gFollowing) followFrame();
}
static IOHIDEventSystemClientRef hidClient(NSDictionary *matching, EventCallback callback)
{
    const IOHIDEventSystemClientRef c = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, kMonitor, NULL);
    if (!c) stop(4, "no HID client: the entitlement or the trust bundle");
    IOHIDEventSystemClientSetMatching(c, (__bridge CFDictionaryRef)matching);      // before it is scheduled: nothing else is ever seen
    if (callback) IOHIDEventSystemClientRegisterEventCallback(c, callback, NULL, NULL);
    IOHIDEventSystemClientScheduleWithRunLoop(c, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    return c;
}
static NSArray *services(IOHIDEventSystemClientRef c) {return CFBridgingRelease(IOHIDEventSystemClientCopyServices(c)) ?: @[];}
static void watchTouch(void)
{
    mustBeOpen();
    const IOHIDEventSystemClientRef c = hidClient(@{@"DeviceUsagePage": @0x0d, @"DeviceUsage": @0x04}, onEvent);
    spin(.5, nil);
    int keys = 0;
    NSArray *const all = services(c);
    for (id s in all) keys += IOHIDServiceClientConformsTo((__bridge IOHIDServiceClientRef)s, 1, 6);
    line("touch screens: %lu, of these with keys of their own (the tablet's buttons): %d", (unsigned long)all.count, keys);
    if (!all.count) stop(4, "no touch screen");
}

// ---- Simulated taps: probe.sh does them. a and b: along the panel's short and long side, 0 to 1.
static bool tapAt(double a, double b)
{
    const int before = gLandings;
    line("tap %d", (int)(b * 20319) << 15 | (int)(a * 30479));
    const bool there = spin(2, ^bool {return gLandings > before && gHands.n == 0;});
    spin(.4, nil);
    return there;
}
static int gWay = -1;
static bool findMap(void)
{
    const double at[][2] = {{.25, .3}, {.25, .7}, {.75, .3}, {.75, .7}, {.5, .62}};
    const CGRect all = CGDisplayBounds(CGMainDisplayID());
    uint32_t displays = 0;
    CGGetOnlineDisplayList(0, NULL, &displays);
    if (displays != 1) stop(6, "another display is connected, take it off first");
    int touched = 0;
    tell(@"hide");
    for (int i = 0; i < 5; ++i) {
        tell(@"zero");
        const bool there = tapAt(at[i][0], at[i][1]);
        NSDictionary *const r = ask();
        touched += there;
        if (there && whole(r, @"down") == 1) fitAdd(&gFit, gX, gY, [r[@"u"] doubleValue], [r[@"v"] doubleValue], all.size.width, all.size.height);
    }
    gWay = fitWay(&gFit);
    const int front = whole(ask(), @"active");
    line("map: %d of 5 taps seen as one finger and gone, %d as a click; rotation %.0f, way %d; window in front %d", touched, gFit.taps,
         CGDisplayRotation(CGMainDisplayID()), gWay, front);
    if (!front) stop(5, "the window did not come to the front, nothing below would mean anything");
    return touched == 5 && gWay >= 0;
}

// ---- B. The wheel.
static IOHIDUserDeviceRef gWheel;
static IOHIDEventSystemClientRef gWheels;
static NSArray *curves(void)
{
    return @[@{@"HIDAccelIndex": @0, @"HIDAccelGainLinear": @(kGain), @"HIDAccelGainParabolic": @0, @"HIDAccelGainCubic": @0, @"HIDAccelGainQuartic": @0}];
}
static bool wheelOpen(bool accelerated)
{
    NSDictionary *const p = @{
        @"ReportDescriptor": [NSData dataWithBytes:kWheelDescriptor length:sizeof kWheelDescriptor], @"Product": @"Wuji Scroll Probe",
        @"VendorID": @0x0627, @"ProductID": @0x0002, @"CountryCode": @0,        // the keyboard is 0627:0001
        @"Built-In": @YES,                              // or AppKit counts a mouse and shows scroll bars for good
        @"HIDSupportsScrollAcceleration": @(accelerated), @"HIDScrollAccelCurves": curves()};
    if (!gWheels) gWheels = hidClient(@{@"VendorID": @0x0627, @"ProductID": @0x0002}, NULL);
    gWheel = IOHIDUserDeviceCreateWithOptions(kCFAllocatorDefault, (__bridge CFDictionaryRef)p, 0);
    if (!gWheel) return false;
    const bool there = spin(3, ^bool {return services(gWheels).count > 0;});
    spin(.8, nil);                                      // for WindowServer to open it and hand it the user's settings
    return there;
}
static bool wheelClose(void)
{
    if (gWheel) CFRelease(gWheel);
    gWheel = NULL;
    const bool gone = spin(3, ^bool {return services(gWheels).count == 0;});
    spin(.5, nil);
    return gone;
}
static void turn(int vertical, int horizontal)
{
    uint8_t r[kReport];
    wheelReport(r, vertical, horizontal);
    mustBeOpen();
    gRefused += IOHIDUserDeviceHandleReport(gWheel, r, kReport) != 0;
}
static bool natural(void)                               // as set by this user; not set: the system's default, on
{
    const id v = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("com.apple.swipescrolldirection"), kCFPreferencesAnyApplication));
    return ![v respondsToSelector:@selector(boolValue)] || [v boolValue];
}
static CGPoint cursor(void)
{
    const CGEventRef e = CGEventCreate(NULL);
    const CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}
static long windowAt(CGPoint p, pid_t *owner)           // the window that would get a click there
{
    const long n = [NSWindow windowNumberAtPoint:NSMakePoint(p.x, CGDisplayBounds(CGMainDisplayID()).size.height - p.y) belowWindowWithWindowNumber:0];
    NSArray *const info = n > 0 ? CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)n)) : nil;
    *owner = [[info.firstObject objectForKey:(__bridge id)kCGWindowOwnerPID] intValue];
    return n;
}
static bool overOurs(void) {pid_t owner; return windowAt(cursor(), &owner) > 0 && owner == gWindow;}     // made-up movement goes nowhere else
typedef struct {const char *name; int v, h, step, gap;} WheelRun;     // counts in all, counts a report, ms between reports
static double gRatio;                                   // lines got for lines wanted, from the last pattern
static bool pattern(const WheelRun *p, double perCount)
{
    const int all = p->v ? p->v : p->h, sign = all < 0 ? -1 : 1, way = natural() ? -1 : 1;
    tell(@"read"); tell(@"in"); tell(@"zero");
    spin(.15, nil);
    const double page = [ask()[@"page"] doubleValue];
    if (!overOurs()) {line("wheel %-14s FAIL, the cursor is not over our window, nothing sent", p->name); return false;}
    for (int left = abs(all); left > 0; left -= p->step) {
        const int n = sign * MIN(left, p->step);
        turn(p->v ? n : 0, p->v ? 0 : n);
        spin(p->gap / 1000., nil);
    }
    spin(.5, nil);
    NSDictionary *const r = ask();
    const double got = [r[p->v ? @"sy" : @"sx"] doubleValue], other = [r[p->v ? @"sx" : @"sy"] doubleValue];
    const double want = all * perCount * way * (p->v ? 1 : -1);                 // the kernel turns AC Pan round
    gRatio = got / want;
    const bool ok = linesFit(got, want) && linesFit(other, 0) && whole(r, @"wheel") && !whole(r, @"precise") && !whole(r, @"phase") && !whole(r, @"elsewhere");
    line("wheel %-14s lines %8.3f, wanted %8.3f, across %.3f, events %d, precise %d, with a phase %d, page moved %.0f  %s", p->name, got, want, other,
         whole(r, @"wheel"), whole(r, @"precise"), whole(r, @"phase"), fabs([r[@"page"] doubleValue] - page), ok ? "ok" : "FAIL");
    return ok;
}
static bool usual(const char *when, int *bars)          // what a tap and the scroll bars are like
{
    tell(@"hide"); tell(@"zero");
    const bool there = tapAt(.5, .5);
    NSDictionary *const r = ask();
    const bool ok = there && whole(r, @"down") == 1 && !whole(r, @"right") && !whole(r, @"wheel") && !whole(r, @"elsewhere");
    *bars = whole(r, @"bars");
    line("%s: a tap is one click %s, scroll bars always shown %d", when, ok ? "ok" : "FAIL", *bars);
    tell(@"show");
    return ok;
}
static bool wheelTest(void)
{
    static const WheelRun all[] = {{"up", 100, 0, 10, 16}, {"down", -100, 0, 10, 16}, {"left", 0, 100, 10, 16}, {"right", 0, -100, 10, 16},
        {"one report", 100, 0, 100, 16}, {"fast", 800, 0, 80, 8}, {"slow", 40, 0, 4, 100}, {"single counts", 200, 0, 1, 8}};
    int before, during, after;
    bool ok = usual("before the wheel", &before);
    if (!wheelOpen(true)) {line("wheel: FAIL, not made, or the HID system does not show it"); return false;}
    __attribute__((objc_precise_lifetime)) const id kept = services(gWheels).firstObject;      // as long as it is used below
    const IOHIDServiceClientRef s = (__bridge IOHIDServiceClientRef)kept;
    const id builtIn = CFBridgingRelease(IOHIDServiceClientCopyProperty(s, CFSTR("Built-In")));
    const id shown = CFBridgingRelease(IOHIDServiceClientCopyProperty(s, CFSTR("HIDScrollAccelCurves")));
    line("wheel: there; says Built-In %d, shows our curve %d; natural scrolling %d", [builtIn isEqual:@YES], [shown isEqual:curves()], natural());
    ok &= [builtIn isEqual:@YES];
    ok &= usual("with the wheel", &during);
    bool lines = pattern(&all[0], .025);
    if (!lines) {                                       // the property may have to be set on the service; the rate makes the filter look again
        const bool a = IOHIDServiceClientSetProperty(s, CFSTR("HIDScrollAccelCurves"), (__bridge CFTypeRef)curves());
        const bool b = IOHIDServiceClientSetProperty(s, CFSTR("HIDScrollReportRate"), (__bridge CFTypeRef)@(67 << 16));
        spin(.5, nil);
        line("wheel: not our curve; set on the service: curve %d, rate %d", a, b);
        lines = pattern(&all[0], .025);
        if (!lines && gRatio) line("wheel: if this is a straight line at all, the gain is %.0f instead of %d", fabs(kGain / gRatio), kGain);
    }
    for (size_t i = 1; i < sizeof all / sizeof *all; ++i) lines &= pattern(&all[i], .025);
    (void)kept;
    bool gone = wheelClose();
    // The way out if there is no curve to be had: no acceleration, one count a line, so one count for every 40 points.
    static const WheelRun raw[] = {{"raw up", 3, 0, 1, 50}, {"raw down", -3, 0, 1, 50}, {"raw left", 0, 3, 1, 50}};
    bool plain = wheelOpen(false);
    for (size_t i = 0; plain && i < sizeof raw / sizeof *raw; ++i) plain &= pattern(&raw[i], 1);
    gone &= wheelClose();
    ok &= usual("after the wheel", &after);
    ok &= before == during && during == after && gone && !gRefused;
    line("wheel: gone %d, reports refused %d; lines with the curve %s, without acceleration %s; the rest %s", gone, gRefused, lines ? "ok" : "FAIL",
         plain ? "ok" : "FAIL", ok ? "ok" : "FAIL");
    return ok && (lines || plain);
}

// ---- C. The cursor, and what is under it.
static bool shown(void)
{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return CGCursorIsVisible();
#pragma clang diagnostic pop
}
static long gAt;                                        // the window being scrolled
static bool overIt(void) {pid_t owner; return windowAt(cursor(), &owner) == gAt;}
static bool moveTo(CGPoint p)
{
    const CGError rc = CGWarpMouseCursorPosition(p);
    CGAssociateMouseAndMouseCursorPosition(true);
    for (int i = 0; rc == kCGErrorSuccess && i < 5; ++i) {              // asked again for 20 ms: it may take a moment to be known
        const CGPoint q = cursor();
        if (hypot(q.x - p.x, q.y - p.y) <= 2) return true;
        usleep(4000);
    }
    return false;
}
static double gRest, gLines;                            // points not sent yet; lines the window should have got
static bool scrollBy(double dy)                         // points, down is more; false: nothing sent, the window is not under the cursor any more
{
    if (!overIt()) {gRest = 0; return false;}
    gRest += natural() ? -dy : dy;
    const int n = (int)gRest;
    gRest -= n;
    if (n) turn(n, 0);
    gLines += (natural() ? -n : n) / 40.;
    return true;
}
static bool backgroundTest(void)
{
    if (!wheelOpen(true)) {line("C: FAIL, no wheel"); return false;}
    tell(@"show"); tell(@"read"); tell(@"out"); tell(@"zero");
    spin(.3, nil);
    const bool outside = !whole(ask(), @"inside") && overOurs();
    if (!outside) {line("C: FAIL, the cursor is not where it should start, nothing sent"); wheelClose(); return false;}
    for (int i = 0; i < 10; ++i) {turn(4, 0); spin(.016, nil);}
    spin(.3, nil);
    NSDictionary *r = ask();
    line("C: cursor outside the window; without moving it the window gets %d events, the one under the cursor %d", whole(r, @"wheel"), whole(r, @"elsewhere"));
    const bool still = !whole(r, @"wheel") && whole(r, @"elsewhere");

    tell(@"out"); tell(@"read"); tell(@"zero");
    spin(.2, nil);
    const bool visible = shown();
    const CGPoint to = CGPointMake([r[@"cx"] doubleValue], [r[@"cy"] doubleValue]);
    gAt = whole(r, @"number");
    const bool arrived = moveTo(to);
    line("C: from the background the cursor %s", arrived ? "goes where it should" : "does NOT go where it should, nothing sent");
    if (!arrived) {wheelClose(); return false;}
    gRest = gLines = 0;
    int lost = 0;
    double done = 0;
    const uint64_t start = nowMs();
    for (double t = 0; t < 2; t = (double)(nowMs() - start) / 1000) {               // half a second of a finger, then coasting
        const double way = 1200 * MIN(t, .5) + (t > .5 ? coasted(1200, t - .5) : 0);
        lost += !scrollBy(way - done);
        done = way;
        spin(.016, nil);
    }
    spin(1, nil);
    r = ask();
    const CGPoint now = cursor();
    const bool stays = hypot(now.x - to.x, now.y - to.y) <= 2;
    const bool ok = still && !lost && linesFit([r[@"sy"] doubleValue], gLines) && !whole(r, @"elsewhere") && !whole(r, @"drag") && !whole(r, @"down") && stays;
    line("C: lines %.3f, wanted %.3f; elsewhere %d, clicks %d, drags %d, hover events %d; not over it %d times; cursor stays %d, visible before %d after %d  %s",
         [r[@"sy"] doubleValue], gLines, whole(r, @"elsewhere"), whole(r, @"down"), whole(r, @"drag"), whole(r, @"moved"), lost, stays, visible, shown(), ok ? "ok" : "FAIL");
    return wheelClose() && ok;
}

// ---- C with fingers, and follow. Each touch report comes here; coasting is driven by follow().
static struct {enum {kIdle, kWatch, kScroll, kLift, kCoast, kDead} state; uint64_t since; double y0, sent, speed, done; Speed s;} F;
static struct {int begun, coasted, refused, lost;} gCount;
static NSString *gBundle;                               // whose windows; nil: our own
static bool wanted(pid_t owner)
{
    return gBundle ? [[NSRunningApplication runningApplicationWithProcessIdentifier:owner].bundleIdentifier isEqualToString:gBundle] : owner == gWindow;
}
static CGPoint finger(int i)
{
    const CGRect all = CGDisplayBounds(CGMainDisplayID());
    double u, v;
    mapPoint(gWay, gHands.f[i].x, gHands.f[i].y, &u, &v);
    return CGPointMake(u * all.size.width, v * all.size.height);
}
static void followFrame(void)
{
    const int n = gHands.n;
    const uint64_t now = nowMs();
    if (F.state == kCoast && n) F.state = kIdle;        // a touch stops the page
    if (n > 2) {F.state = kDead; return;}               // the system's
    if (n == 0) {
        if (F.state == kScroll) F.speed = speedAt(&F.s, now);
        const bool on = (F.state == kScroll || (F.state == kLift && now - F.since <= 80)) && fabs(F.speed) >= 100;
        F.state = on ? kCoast : kIdle;
        F.since = now;
        F.done = 0;
        gCount.coasted += on;
        return;
    }
    if (n == 1) {
        if (F.state == kScroll) {F.speed = speedAt(&F.s, now); F.since = now; F.state = kLift;}
        else if (F.state == kWatch) F.state = kDead;
        return;
    }
    const CGPoint a = finger(0), b = finger(1), m = CGPointMake((a.x + b.x) / 2, (a.y + b.y) / 2);
    if (F.state == kIdle) {F.state = kWatch; F.since = now; F.y0 = m.y; F.s.n = 0;}
    if (F.state == kLift) F.state = kDead;
    speedAdd(&F.s, now, m.y);
    if (F.state == kWatch && now - F.since >= 80 && fabs(m.y - F.y0) >= 10) {
        pid_t o[3];
        gAt = windowAt(m, &o[0]);
        const bool one = gAt > 0 && windowAt(a, &o[1]) == gAt && windowAt(b, &o[2]) == gAt && wanted(o[0]);
        F.state = one && moveTo(m) && overIt() ? kScroll : kDead;
        F.sent = m.y;
        gRest = 0;
        if (F.state == kScroll) ++gCount.begun; else if (one) ++gCount.refused;
    } else if (F.state == kScroll) {
        if (!scrollBy(m.y - F.sent)) {++gCount.lost; F.state = kDead;}
        F.sent = m.y;
    }
}
static void follow(double seconds, int times)           // until so many scrolls have come to rest
{
    memset(&F, 0, sizeof F);
    memset(&gCount, 0, sizeof gCount);
    gFollowing = true;
    __block uint64_t last = nowMs();
    spin(seconds, ^bool {
        const uint64_t now = nowMs();
        if (F.state == kCoast && now - last >= 16) {
            const double t = (double)(now - F.since) / 1000, way = coasted(F.speed, t);
            if (now - last > 100 && F.done) F.state = kIdle;                    // late: not made up for
            else if (!scrollBy(way - F.done)) {++gCount.lost; F.state = kIdle;}
            F.done = way;
            if (t > 3 || fabs(F.speed) * exp(-t / .325) < 20) F.state = kIdle;
            last = now;
        } else if (F.state != kCoast) last = now;
        return times && gCount.begun >= times && F.state == kIdle && gHands.n == 0;
    });
    gFollowing = false;
}

// ---- The user's two minutes.
static int gNumber;
enum {kSteps = 12};
static void say(NSString *what) {tell([NSString stringWithFormat:@"say 第 %d 步，共 %d 步：%@", ++gNumber, kSteps, what]);}
static bool sequence(const char *name, Kind kind, NSString *what, int *late)
{
    Step s = {.kind = kind};
    say(what);
    gStep = &s;
    gPassed = false;
    const bool ok = spin(15, ^bool {return gPassed;});
    gStep = NULL;
    if (late && s.late > *late) *late = s.late;
    line("A %-34s %s", name, ok ? "ok" : "FAIL, not seen in 15 s");
    return ok;
}
static int dockWindows(void)
{
    NSArray *const all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    int n = 0;
    for (NSDictionary *w in all) n += [w[(__bridge id)kCGWindowOwnerName] isEqual:@"Dock"];
    return n;
}
static bool swipe(const char *name, int *late)          // three fingers; the Dock's windows show whether Mission Control came
{
    const int before = dockWindows();
    const bool ok = sequence(name, kThree, @"三根手指一起上滑。出来所有窗口后，点这个窗口回来", late);
    __block int most = before;
    const int landings = gLandings;                     // the tap that brings them back ends the step: it is not the next one's first
    spin(8, ^bool {most = MAX(most, dockWindows()); return gLandings > landings && gHands.n == 0;});
    spin(.7, nil);
    line("  the Dock's windows: %d before, up to %d after the swipe", before, most);
    return ok;
}
typedef struct {bool menu, selected; int length, breaks;} Habits;
static Habits habits(const char *when)
{
    Habits h = {0};
    bool (^touched)(int) = ^bool (int before) {return spin(12, ^bool {return gLandings > before && gHands.n == 0;});};
    tell(@"show"); tell(@"read"); tell(@"zero");
    say(@"用一根手指按住下面的文字，满一秒再松手");
    touched(gLandings);
    spin(.5, nil);
    h.menu = whole(ask(), @"right") > 0;
    tell(@"read"); tell(@"zero");
    say(@"用一根手指在文字上横着拖，选中一段，松手");
    touched(gLandings);
    spin(.5, nil);
    h.selected = whole(ask(), @"selected") > 0;
    tell(@"type"); tell(@"zero");
    say(@"用屏幕键盘，两个拇指轮流快打 f 和 j，打满 20 下（键盘没出来就点右上角的键盘图标）");
    spin(20, ^bool {spin(.2, nil); return whole(ask(), @"length") >= 20;});
    spin(.5, nil);
    NSDictionary *const r = ask();
    h.length = whole(r, @"length");
    h.breaks = whole(r, @"breaks");
    line("%s: long press opens a menu %d, text selected %d, letters %d, lost or doubled %d", when, h.menu, h.selected, h.length, h.breaks);
    return h;
}
static bool touchTest(void)
{
    int late = 0;
    const int other = gOther;
    gHands.jumps = gHands.missing = gTop = 0;
    bool a = sequence("1 2 1 0, the first up first", kFirstUpFirst, @"左手食指按住，再放右手食指。先抬左手，再抬右手", NULL);
    a &= sequence("1 2 1 0, the second up first", kSecondUpFirst, @"左手食指按住，再放右手食指。先抬右手，再抬左手", NULL);
    a &= sequence("one holds, the other moves, in turn", kEachInTurn, @"两根手指先后按住。左边不动，右边上下划一段；再右边不动，左边上下划一段；一起松手", NULL);
    a &= swipe("three fingers and back to none", &late);
    a &= !gHands.jumps && gHands.n == 0;
    line("A: %d reports, most fingers at once %d, numbers that changed hands %d, missing in a report %d, third finger at most %d ms after the second  %s", gFrames, gTop, gHands.jumps,
         gHands.missing, late, a ? "ok" : "FAIL");

    const Habits before = habits("without the wheel");
    bool b = wheelOpen(true);
    const Habits with = habits("with the wheel");
    b &= swipe("three fingers, with the wheel", &late);
    b &= before.menu == with.menu && before.selected == with.selected && with.length >= 20 && with.breaks <= before.breaks;
    line("B next to normal use: %s", b ? "ok" : "FAIL");
    line("events of the touch screen's service that were no touch: %d", gOther - other);

    tell(@"show"); tell(@"read"); tell(@"out"); tell(@"zero");
    spin(.3, nil);
    gLines = 0;
    say(@"两根手指在文字上往上滑，滑动中松手，等它停下；再往下滑一次；再往上滑一次");
    follow(25, 3);
    spin(.7, nil);
    NSDictionary *const r = ask();
    const bool c = gCount.begun >= 3 && gCount.coasted && !gCount.lost && !gCount.refused && whole(r, @"wheel") && linesFit([r[@"sy"] doubleValue], gLines) && !whole(r, @"elsewhere");
    line("C with fingers: scrolls %d, coasting after %d, cursor refused %d, window lost %d; lines %.3f, wanted %.3f, elsewhere %d; clicks %d, drags %d, hover events %d  %s",
         gCount.begun, gCount.coasted, gCount.refused, gCount.lost, [r[@"sy"] doubleValue], gLines, whole(r, @"elsewhere"), whole(r, @"down"), whole(r, @"drag"),
         whole(r, @"moved"), c ? "ok" : "FAIL");
    const bool gone = wheelClose();
    tell(@"say 做完了，可以松手");
    spin(1, nil);
    line("RESULT A %s, B next to normal use %s, C with fingers %s", a ? "PASS" : "FAIL", b && gone ? "PASS" : "FAIL", c ? "PASS" : "FAIL");
    return a && b && gone && c;
}

// ---- who: the owners of the windows on the screen, by bundle; Flutter among the frameworks they bring.
static int who(void)
{
    NSArray *const all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    NSMutableOrderedSet<NSString *> *const lines = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *w in all) {
        const pid_t pid = [w[(__bridge id)kCGWindowOwnerPID] intValue];
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        proc_pidpath(pid, path, sizeof path);
        NSString *p = @(path);
        while (p.length > 1 && ![p.pathExtension isEqualToString:@"app"] && ![p.pathExtension isEqualToString:@"appex"]) p = p.stringByDeletingLastPathComponent;
        NSBundle *const bundle = p.length > 1 ? [NSBundle bundleWithPath:p] : nil;
        const bool flutter = bundle && [NSFileManager.defaultManager fileExistsAtPath:[p stringByAppendingPathComponent:@"Contents/Frameworks/FlutterMacOS.framework"]];
        [lines addObject:[NSString stringWithFormat:@"%@  layer %d  Flutter %d", bundle.bundleIdentifier ?: @(path).lastPathComponent,
                          [w[(__bridge id)kCGWindowLayer] intValue], flutter]];
    }
    line("programs with a window on the screen, front to back:");
    for (NSString *l in lines) line("  %s", l.UTF8String);
    return 0;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        NSString *const mode = argc > 1 ? @(argv[1]) : @"";
        if (argc == 2 && [mode isEqualToString:@"window"]) return window();
        const bool one = argc == 2 && [@[@"who", @"auto", @"touch"] containsObject:mode], named = argc == 3 && [mode isEqualToString:@"follow"];
        if (!one && !named) {fprintf(stderr, "usage: scroll-probe who | auto | touch | follow BUNDLE\n"); return 64;}
        mustBeOpen();
        alarm(290);                                     // whatever happens
        [NSApplication sharedApplication];              // for the window under a point
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        if ([mode isEqualToString:@"who"]) return who();
        watchTouch();
        openWindow();
        const bool map = findMap();
        if (!map) line("map: FAIL");
        if ([mode isEqualToString:@"auto"]) {
            tell(@"show");
            const bool b = wheelTest(), c = backgroundTest();
            line("RESULT map %s, B %s, C without fingers %s", map ? "PASS" : "FAIL", b ? "PASS" : "FAIL", c ? "PASS" : "FAIL");
            return map && b && c ? 0 : 1;
        }
        if (!map) stop(1, "without the map the fingers cannot be placed");
        if ([mode isEqualToString:@"touch"]) return touchTest() ? 0 : 1;
        gBundle = @(argv[2]);
        closeWindow();
        if (!wheelOpen(true)) stop(1, "no wheel");
        line("follow: 60 s, two fingers now scroll the windows of that program and of no other");
        follow(60, 0);
        line("follow: scrolls %d, coasting after %d, cursor refused %d, window lost %d; lines sent %.1f; wheel gone %d", gCount.begun, gCount.coasted,
             gCount.refused, gCount.lost, gLines, wheelClose());
        return 0;
    }
}
