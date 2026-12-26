// SPDX-License-Identifier: BSD-2-Clause-Patent
// wuji-alsd: shows the tablet's light sensor (kern.wuji_lux) to macOS as a built-in HID light sensor. Everything else is the system's
// own: the switch in the Displays settings, the curve, the ramps, what it learns from the slider.
//   wuji-alsd                      the LaunchDaemon (org.unixnu.wuji-alsd.plist)
//   wuji-alsd --fake 100 400       no sensor: these values in turn, 10 s each; one value stays
// Needs com.apple.private.hid.client.event-dispatch. Says on standard error what changed, never every reading.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>
#include <time.h>
#include "alsd_logic.h"

// Private, the parts used here. HID.framework: IOHIDFamily's HID/PrivateHeaders/HIDVirtualEventService.h; in 26C5035r activate is at
// 0x1C46E94FC, dispatchEvent: at 0x1C46E9C24, the delegate's methods are called from 0x1C46E9774, 97E8, 9858, 9964 and 99E4.
@interface HIDVirtualEventService : NSObject
@property (weak) id delegate;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
- (void)setCancelHandler:(void (^)(void))handler;
- (void)activate;
- (void)cancel;
- (BOOL)dispatchEvent:(id)event;
@end
enum {kServiceOpened = 10, kServiceClosed = 11};        // HIDVirtualServiceNotificationType
enum {kLightEvent = 12};                                // kIOHIDEventTypeAmbientLightSensor
// IOKit 0x184F08D3C: allocator, time stamp, level in lux, options. The object is a HIDEvent as well.
extern CFTypeRef IOHIDEventCreateAmbientLightSensorEvent(CFAllocatorRef allocator, uint64_t time, uint32_t level, uint32_t options);

static Als gAls;                                        // everything below runs on gQueue
static dispatch_queue_t gQueue;
static dispatch_source_t gTimer;
static HIDVirtualEventService *gService;
static id gDelegate;                                    // the service holds it weakly
static NSDictionary *gProperties;
static Class gClass;
static const char *const *gFake;
static int gFakes;
static unsigned gReads, gSends;

static uint64_t nowMs(void) {return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000;}
static uintptr_t idOf(id service) {return (uintptr_t)(__bridge void *)service;}

enum {kSensor, kInterval, kService, kValues, kTopics};
static void say(int topic, const char *text)
{
    static AlsLog logs[kTopics];
    if (!alsSay(&logs[topic], text, nowMs())) return;
    char when[32];
    const time_t now = time(NULL);
    strftime(when, sizeof when, "%F %T", localtime(&now));
    fprintf(stderr, "%s wuji-alsd: %s\n", when, text);
}
static bool reading(uint32_t *lux)
{
    if (gFakes) {
        static uint64_t start;
        if (!start) start = nowMs();
        *lux = (uint32_t)strtoul(gFake[(nowMs() - start) / 10000 % (uint64_t)gFakes], NULL, 10);
        char text[40];
        snprintf(text, sizeof text, "fake light: %u lux", *lux);
        say(kSensor, text);
        return true;
    }
    char text[64];
    size_t size = sizeof text - 1;
    const bool ok = !sysctlbyname("kern.wuji_lux", text, &size, NULL, 0) && (text[size] = 0, alsParse(text, lux));
    say(kSensor, ok ? "light sensor: reading" : gAls.valid ? "light sensor: gone, keeping the last value" : "light sensor: no sample yet");
    return ok;
}
static id lightEvent(void) {return CFBridgingRelease(IOHIDEventCreateAmbientLightSensorEvent(NULL, mach_absolute_time(), gAls.lux, 0));}

static void create(void)
{
    HIDVirtualEventService *const service = [gClass new];
    if (service) {
        const id kept = service;                        // until the cancellation is through: HID.framework aborts otherwise
        [service setCancelHandler:^{(void)kept;}];
        service.delegate = gDelegate;
        [service setDispatchQueue:gQueue];
        [service activate];
    } else {
        say(kService, "service: no HID client to be had, trying again now and then");
    }
    gService = service;
    alsCreated(&gAls, idOf(service), nowMs());
}
static void drop(void)                                  // later, not from inside a HID callback, and once
{
    HIDVirtualEventService *const service = gService;
    gService = nil;
    dispatch_async(gQueue, ^{[service cancel];});
}
static void pump(void)                                  // after everything that happens, and when the timer fires
{
    for (;;) {
        const uint64_t now = nowMs();
        uint64_t at;
        const AlsAction what = alsNext(&gAls, &at);
        if (at > now) {
            const uint64_t ns = MIN(at - now, 3600000ull) * NSEC_PER_MSEC;     // at least once an hour, needed or not
            dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)ns), DISPATCH_TIME_FOREVER, ns / 10);
            return;
        }
        switch (what) {
        case AlsRead: {
            uint32_t lux = 0;
            const bool ok = reading(&lux);
            ++gReads;
            alsRead(&gAls, ok, lux, nowMs());           // a slow reading does not make the next one due at once
            break;
        }
        case AlsCreate: create(); break;
        case AlsDrop:
            say(kService, gAls.state == AlsOpen ? "service: takes no values, trying a new one now and then"
                                                : "service: not opened by the HID system, trying again now and then");
            alsLost(&gAls, now);
            drop();
            break;
        case AlsSend: {
            const id event = lightEvent();
            const bool ok = event && [gService dispatchEvent:event];
            ++gSends;
            alsSent(&gAls, ok, now);
            say(kValues, ok ? "values: accepted" : "values: refused, trying again");
            break;
        }
        }
    }
}

// The system waits 32 ms for an answer, so these only touch memory.
@interface WujiLight : NSObject
@end
@implementation WujiLight
- (id)propertyForKey:(NSString *)key forService:(id)service
{
    (void)service;
    return [key isEqualToString:@"CurrentLuxValue"] ? @(gAls.lux) : gProperties[key];
}
- (BOOL)setProperty:(id)value forKey:(NSString *)key forService:(id)service
{
    if (![key isEqualToString:@"ReportInterval"] || ![value isKindOfClass:[NSNumber class]]) return NO;
    const bool wanted = [value longLongValue] > 0;
    if (alsWanted(&gAls, idOf(service), wanted, nowMs()))
        dispatch_async(gQueue, ^{
            char text[100];                             // the counts stand still in between
            snprintf(text, sizeof text, "samples: %s, %u read and %u sent so far", wanted ? "wanted again" : "not wanted (display off?)", gReads, gSends);
            say(kInterval, text);
            pump();
        });
    return YES;
}
- (id)copyEventMatching:(NSDictionary *)matching forService:(id)service
{
    (void)service;
    const id type = matching[@"EventType"];
    return !type || [type isEqual:@(kLightEvent)] ? lightEvent() : nil;
}
- (BOOL)setOutputEvent:(id)event forService:(id)service
{
    (void)event, (void)service;
    return NO;
}
- (void)notification:(NSInteger)type withProperty:(NSDictionary *)property forService:(id)service
{
    (void)property;
    const bool opened = type == kServiceOpened, was = gAls.state == AlsOpen;
    if ((!opened && type != kServiceClosed) || !alsNotified(&gAls, idOf(service), opened, nowMs())) return;
    if (!opened) drop();
    dispatch_async(gQueue, ^{
        say(kService, opened ? "service: open" : was ? "service: closed by the HID system, making a new one"
                                                     : "service: refused by the HID system (entitlement?), trying again now and then");
        pump();
    });
}
@end

int main(int argc, char **argv)
{
    if (argc > 1) {
        bool good = !strcmp(argv[1], "--fake") && argc > 2;
        for (int i = 2; i < argc; ++i) good = good && *argv[i] && strlen(argv[i]) < 7 && !argv[i][strspn(argv[i], "0123456789")];
        if (!good) {
            fprintf(stderr, "usage: wuji-alsd [--fake LUX ...]\n");
            return 64;
        }
        gFake = (const char *const *)argv + 2;
        gFakes = argc - 2;
    }
    @autoreleasepool {
        dlopen("/System/Library/PrivateFrameworks/HID.framework/HID", RTLD_LAZY);
        gClass = NSClassFromString(@"HIDVirtualEventService");
        if (!gClass) {
            say(kService, "service: this system has no HIDVirtualEventService, nothing to do");
            return 0;                                   // launchd leaves it at that
        }
        // Without DeviceUsagePairs or Built-In the display side turns it away (CoreBrightness 0x1BE799DC4, 0x1BE799CEC).
        gProperties = @{
            @"DeviceUsagePairs": @[@{@"DeviceUsagePage": @0xff00, @"DeviceUsage": @4}],
            @"PrimaryUsagePage": @0xff00,
            @"PrimaryUsage": @4,
            @"Built-In": @YES,
            @"Product": @"Wuji Ambient Light",
        };
        gDelegate = [WujiLight new];
        gQueue = dispatch_queue_create("org.unixnu.wuji-alsd", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);
        gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
        dispatch_source_set_event_handler(gTimer, ^{pump();});
        dispatch_source_set_timer(gTimer, DISPATCH_TIME_NOW, DISPATCH_TIME_FOREVER, 0);
        dispatch_resume(gTimer);
    }
    dispatch_main();
}
