// WujiTouchScreen.c with a made-up touch screen that reports as this tablet's does (NativeHidInput.cpp): fingers packed to the front, one report for
// all of them, an unchanged value keeps its old time. Then the same reports with the rules of WujiAutoKeyboard.h behind them. Runs on Linux.
#include "WujiAutoKeyboard.h"
#include "fake.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { kString = 1, kNumber, kBoolean, kDictionary, kArray, SLOTS = 10, PARTS = 3 };
struct FakeString { int type; const char *text; };
struct FakeNumber { int type, value; };
struct FakeBoolean { int type; };
struct FakeDictionary { int type, count; struct { char key[24]; int value; } entry[4]; };
struct FakeArray { int type; CFIndex count; const void *item[80]; };
struct FakeElement { uint32_t page, use, cookie; struct FakeElement *parent; struct FakeArray *children; struct FakeDevice *device; };
struct FakeValue { struct FakeElement *element; uint64_t time; long value; };
struct FakeDevice { bool builtIn; struct FakeElement slot[SLOTS], part[SLOTS][PARTS]; struct FakeArray children[SLOTS], all; struct FakeValue now[SLOTS][PARTS]; };
struct FakeManager { bool open; int tips, screens; IOHIDDeviceCallback came, went; IOHIDValueCallback changed; };
struct FakeLoop { int x; };

static const struct FakeBoolean yesBoolean = {kBoolean};
const CFBooleanRef kCFBooleanTrue = &yesBoolean;
const CFStringRef kCFRunLoopCommonModes = NULL;
const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks;
const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks;
static struct FakeManager theManager;
static int alive;   // things made and not released
static bool secure, granted = true, refused;
static int reads, secureReads;        // of places, and those with secure input on
static int secureAfter, failAfter;    // after so many values are read, secure input comes on, or one read fails
static bool unplugged;
static const char *transports[8];

CFStringRef fakeString(const char *text) {
    static struct FakeString pool[256];
    static int used;
    struct FakeString *s = &pool[used++ % 256];
    *s = (struct FakeString){kString, text};
    return s;
}
CFNumberRef CFNumberCreate(CFAllocatorRef a, int type, const void *value) {
    (void)a, (void)type;
    struct FakeNumber *n = malloc(sizeof *n);
    *n = (struct FakeNumber){kNumber, *(const int *)value};
    alive++;
    return n;
}
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef a, CFIndex n, const CFDictionaryKeyCallBacks *k, const CFDictionaryValueCallBacks *v) {
    (void)a, (void)n, (void)k, (void)v;
    struct FakeDictionary *d = calloc(1, sizeof *d);
    d->type = kDictionary;
    alive++;
    return d;
}
void CFDictionarySetValue(CFMutableDictionaryRef d, const void *key, const void *value) {
    snprintf(d->entry[d->count].key, sizeof d->entry[0].key, "%s", ((CFStringRef)key)->text);
    d->entry[d->count++].value = ((CFNumberRef)value)->value;
}
static int entry(CFDictionaryRef d, const char *key) {
    for (int i = 0; i < d->count; i++) if (!strcmp(d->entry[i].key, key)) return d->entry[i].value;
    return -1;
}
void CFRelease(CFTypeRef thing) {
    alive--;
    const int type = *(const int *)thing;
    if (type == kNumber || type == kDictionary) free((void *)(uintptr_t)thing);
}
CFTypeID CFGetTypeID(CFTypeRef thing) { return (CFTypeID)*(const int *)thing; }
CFTypeID CFStringGetTypeID(void) { return kString; }
Boolean CFEqual(CFTypeRef a, CFTypeRef b) {
    if (CFGetTypeID(a) == kString && CFGetTypeID(b) == kString) return !strcmp(((CFStringRef)a)->text, ((CFStringRef)b)->text);
    return a == b;
}
Boolean CFStringHasPrefix(CFStringRef s, CFStringRef p) { return !strncmp(s->text, p->text, strlen(p->text)); }
CFIndex CFArrayGetCount(CFArrayRef a) { return a->count; }
const void *CFArrayGetValueAtIndex(CFArrayRef a, CFIndex i) { return a->item[i]; }
CFRunLoopRef CFRunLoopGetMain(void) { return NULL; }

IOHIDManagerRef IOHIDManagerCreate(CFAllocatorRef a, IOOptionBits o) { (void)a, (void)o; alive++; theManager = (struct FakeManager){0}; return &theManager; }
IOReturn IOHIDManagerOpen(IOHIDManagerRef m, IOOptionBits o) { (void)o; m->open = !refused; return refused ? kIOReturnNotOpen : kIOReturnSuccess; }
IOReturn IOHIDManagerClose(IOHIDManagerRef m, IOOptionBits o) { (void)o; m->open = false; return 0; }
void IOHIDManagerSetDeviceMatching(IOHIDManagerRef m, CFDictionaryRef d) { m->screens = entry(d, "DeviceUsagePage") == 0x0D && entry(d, "DeviceUsage") == 4; }
void IOHIDManagerSetInputValueMatching(IOHIDManagerRef m, CFDictionaryRef d) { m->tips = !m->changed && entry(d, "UsagePage") == 0x0D && entry(d, "Usage") == 0x42; }
void IOHIDManagerRegisterDeviceMatchingCallback(IOHIDManagerRef m, IOHIDDeviceCallback c, void *x) { (void)x; m->came = c; }
void IOHIDManagerRegisterDeviceRemovalCallback(IOHIDManagerRef m, IOHIDDeviceCallback c, void *x) { (void)x; m->went = c; }
void IOHIDManagerRegisterInputValueCallback(IOHIDManagerRef m, IOHIDValueCallback c, void *x) { (void)x; m->changed = c; }
void IOHIDManagerScheduleWithRunLoop(IOHIDManagerRef m, CFRunLoopRef r, CFStringRef s) { (void)m, (void)r, (void)s; }
void IOHIDManagerUnscheduleFromRunLoop(IOHIDManagerRef m, CFRunLoopRef r, CFStringRef s) { (void)m, (void)r, (void)s; }
CFTypeRef IOHIDDeviceGetProperty(IOHIDDeviceRef d, CFStringRef k) { return !strcmp(k->text, "Built-In") && d->builtIn ? kCFBooleanTrue : NULL; }
CFArrayRef IOHIDDeviceCopyMatchingElements(IOHIDDeviceRef d, CFDictionaryRef m, IOOptionBits o) { (void)m, (void)o; alive++; return &d->all; }
IOReturn IOHIDDeviceGetValue(IOHIDDeviceRef d, IOHIDElementRef e, IOHIDValueRef *v) {
    if (e->device != d) abort();
    if (e->use != 0x42) { reads++; secureReads += secure; }
    if (secureAfter && !--secureAfter) secure = true;
    if (failAfter && !--failAfter) return kIOReturnNotOpen;
    *v = &d->now[e->cookie / PARTS][e->cookie % PARTS];
    return kIOReturnSuccess;
}
IOHIDElementRef IOHIDElementGetParent(IOHIDElementRef e) { return e->parent; }
CFArrayRef IOHIDElementGetChildren(IOHIDElementRef e) { return e->children; }
IOHIDDeviceRef IOHIDElementGetDevice(IOHIDElementRef e) { return e->device; }
IOHIDElementCookie IOHIDElementGetCookie(IOHIDElementRef e) { return e->cookie; }
uint32_t IOHIDElementGetUsagePage(IOHIDElementRef e) { return e->page; }
uint32_t IOHIDElementGetUsage(IOHIDElementRef e) { return e->use; }
CFIndex IOHIDElementGetLogicalMax(IOHIDElementRef e) { return e->use == 0x42 ? 1 : 32767; }
IOHIDElementRef IOHIDValueGetElement(IOHIDValueRef v) { return v->element; }
uint64_t IOHIDValueGetTimeStamp(IOHIDValueRef v) { return v->time; }
CFIndex IOHIDValueGetIntegerValue(IOHIDValueRef v) { return v->value; }
IOHIDAccessType IOHIDCheckAccess(IOHIDRequestType t) { return t == kIOHIDRequestTypeListenEvent && granted ? kIOHIDAccessTypeGranted : kIOHIDAccessTypeUnknown; }
static int asked;
bool IOHIDRequestAccess(IOHIDRequestType t) { asked += t == kIOHIDRequestTypeListenEvent; return false; }
Boolean IsSecureEventInputEnabled(void) { return secure; }

CFMutableDictionaryRef IOServiceMatching(const char *name) { return strcmp(name, "IOHIDDevice") ? NULL : CFDictionaryCreateMutable(NULL, 0, NULL, NULL); }
Boolean IOIteratorIsValid(io_iterator_t i) { (void)i; return !unplugged; }
kern_return_t mach_timebase_info(mach_timebase_info_data_t *t) { *t = (mach_timebase_info_data_t){1000000, 1}; return 0; }   // a tick is 1 ms
static int next;
kern_return_t IOServiceGetMatchingServices(mach_port_t p, CFDictionaryRef d, io_iterator_t *i) {
    (void)p;
    if (entry(d, "DeviceUsagePage") != 1 || entry(d, "DeviceUsage") != 6) abort();
    CFRelease(d);
    *i = 100;
    next = 0;
    alive++;
    return 0;
}
io_object_t IOIteratorNext(io_iterator_t i) { (void)i; if (!transports[next]) return 0; alive++; return (io_object_t)++next; }
kern_return_t IOObjectRelease(io_object_t o) { (void)o; alive--; return 0; }
CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t e, CFStringRef k, CFAllocatorRef a, IOOptionBits o) {
    (void)a, (void)o;
    if (strcmp(k->text, "Transport") || !*transports[e - 1]) return NULL;
    alive++;
    return fakeString(transports[e - 1]);
}

#include "WujiTouchScreen.c"

static int checks, bad;
static void yes(const char *what, bool ok) {
    checks++;
    if (!ok) { bad++; printf("FAIL %s\n", what); }
}

static struct FakeDevice tablet, monitor;
static void make(struct FakeDevice *d, bool builtIn) {
    static const uint32_t use[PARTS][2] = {{0x0D, 0x42}, {0x01, 0x30}, {0x01, 0x31}};
    d->builtIn = builtIn;
    d->all.type = kArray;
    for (int s = 0; s < SLOTS; s++) {
        d->slot[s] = (struct FakeElement){.page = 0x0D, .use = 0x22, .children = &d->children[s], .device = d};
        for (int p = 0; p < PARTS; p++) {
            struct FakeElement *e = &d->part[s][p];
            *e = (struct FakeElement){.page = use[p][0], .use = use[p][1], .cookie = (uint32_t)(s * PARTS + p), .parent = &d->slot[s], .device = d};
            d->children[s].item[d->children[s].count++] = e;
            d->all.item[d->all.count++] = e;
            d->now[s][p].element = e;
        }
    }
}

typedef struct { int tip, x, y; } Slot;
static struct FakeValue queued[16];
static int waiting;
/// One report: every slot is written, only what changed gets the new time, only the tips are queued.
static void report(struct FakeDevice *d, uint64_t time, const Slot *slots, int count) {
    for (int s = 0; s < SLOTS; s++) {
        const Slot now = s < count ? slots[s] : (Slot){0, 0, 0};
        const long value[PARTS] = {now.tip, now.x, now.y};
        for (int p = 0; p < PARTS; p++) {
            struct FakeValue *v = &d->now[s][p];
            if (v->value == value[p]) continue;
            v->value = value[p];
            v->time = time;
            if (p == 0) queued[waiting++] = *v;
        }
    }
}

static struct { int calls, spots; bool landed, spot; uint32_t down; double when, u, v; } heard;
static void hear(bool landed, uint32_t down, double when) {
    heard.calls++;
    heard.landed = landed;
    heard.down = down;
    heard.when = when;
    heard.spot = WujiTouchSpot(&heard.u, &heard.v);
    heard.spots += heard.spot;
}
static void deliver(void) {
    for (int i = 0; i < waiting; i++) theManager.changed(NULL, 0, NULL, &queued[i]);
    waiting = 0;
}
#define REPORT(d, time, ...) report(d, time, (const Slot[]){__VA_ARGS__}, (int)(sizeof (const Slot[]){__VA_ARGS__} / sizeof(Slot)))
#define LIFTED {0, 0, 0}
#define ONE {1, 10, 10}
#define TWO {1, 20, 20}

/// What WujiAutoKeyboard.swift does with it, in a program that answers at once and gives every tap a focused field.
static WujiAuto rules;
static double now;
static int ups;
static uint32_t look;
static void bridge(bool landed, uint32_t fingersDown, double when) {
    WujiStep step = WujiAutoFinger(&rules, landed, fingersDown, when);
    if (step == WujiAim) {
        double u, v;
        if (!WujiTouchSpot(&u, &v)) { WujiAutoForget(&rules); return; }
        step = WujiAutoAimed(&rules, rules.number, 7, false, now);
    }
    if (step == WujiLook) look = rules.number;
}
static void at(double seconds) {
    now = seconds;
    deliver();
    if (look && WujiAutoLooked(&rules, look, true, false, now) == WujiShow) ups++;
    look = 0;
}
/// How often the keyboard came up since the last call; then it is put away, and an ordinary tap has to bring it up again.
static uint64_t clock_;
static bool upsAre(int want) {
    const bool right = ups == want;
    rules = (WujiAuto){.number = rules.number};
    ups = 0;
    clock_ += 10000;
    REPORT(&tablet, clock_, ONE); at((double)clock_ / 1e3 + 0.002);
    REPORT(&tablet, clock_ + 60, LIFTED); at((double)clock_ / 1e3 + 0.063);
    const bool next = ups == 1;
    rules = (WujiAuto){.number = rules.number};
    ups = 0;
    clock_ += 10000;
    return right && next;
}
#define T(ms) (clock_ + (ms))
#define AT(ms) at((double)(clock_ + (ms)) / 1e3)

static void gestures(void) {
    memset(&tablet, 0, sizeof tablet);
    make(&tablet, true);
    clock_ = 1000;
    WujiTouchStart(bridge);
    theManager.came(NULL, 0, NULL, &tablet);
    yes("an ordinary tap", upsAre(0));

    REPORT(&tablet, T(0), ONE); AT(1);
    REPORT(&tablet, T(30), ONE, TWO);
    REPORT(&tablet, T(50), ONE, LIFTED);
    REPORT(&tablet, T(80), LIFTED); AT(90);
    yes("a second finger comes and goes before anybody hears of it", upsAre(0));

    REPORT(&tablet, T(0), ONE); AT(1);
    REPORT(&tablet, T(30), ONE, TWO);
    REPORT(&tablet, T(50), TWO, LIFTED); AT(55);   // the first one lifts, the second is in its place
    REPORT(&tablet, T(80), LIFTED); AT(81);
    yes("the second finger stays", upsAre(0));

    REPORT(&tablet, T(0), ONE); AT(680);
    REPORT(&tablet, T(800), LIFTED); AT(800);
    yes("held for 800 ms, heard of within 120", upsAre(0));

    REPORT(&tablet, T(0), ONE); AT(1);
    REPORT(&tablet, T(400), LIFTED); AT(900);
    yes("a tap whose lift is heard of late is still one", upsAre(1));
    REPORT(&tablet, T(0), ONE); AT(1);
    REPORT(&tablet, T(400), LIFTED); AT(1600);
    yes("but not too late", upsAre(0));
    REPORT(&tablet, T(0), ONE); AT(1600);
    REPORT(&tablet, T(1650), LIFTED); AT(1651);
    yes("nor when the landing is", upsAre(0));
    REPORT(&tablet, T(0), ONE);
    REPORT(&tablet, T(60), LIFTED); AT(70);
    yes("a whole tap heard of at once has no place", upsAre(0));

    for (int slot = 1; slot <= SLOTS; slot++) {
        failAfter = slot;
        REPORT(&tablet, T(0), ONE); AT(1);
        failAfter = 0;
        REPORT(&tablet, T(60), LIFTED); AT(61);
        yes("a finger that cannot be read, at the landing", upsAre(0));
        REPORT(&tablet, T(0), ONE); AT(1);
        failAfter = slot;
        REPORT(&tablet, T(60), LIFTED); AT(61);
        failAfter = 0;
        yes("... and at the lift", upsAre(0));
    }

    REPORT(&tablet, T(0), ONE, TWO); AT(1);
    REPORT(&tablet, T(50), LIFTED); waiting = 0;   // lost
    yes("both lifts got lost, and the next tap only sets it right", (REPORT(&tablet, T(500), ONE), AT(501), REPORT(&tablet, T(560), LIFTED), AT(561), upsAre(0)));

    REPORT(&tablet, T(0), ONE); AT(1);
    reads = 0;
    REPORT(&tablet, T(30), ONE, TWO);
    REPORT(&tablet, T(50), ONE, LIFTED); AT(60);
    yes("a finger that is gone already has no place to read", reads == 0);
    REPORT(&tablet, T(80), LIFTED); AT(81);
    upsAre(0);

    int spoiled = 0;
    for (int after = 1; after <= SLOTS + PARTS; after++) {
        secureReads = 0;
        secureAfter = after;
        REPORT(&tablet, T(0), ONE); AT(1);
        spoiled += secure && !secureReads && rules.tap == WujiNoTap;
        secure = false;
        REPORT(&tablet, T(60), LIFTED); AT(61);
        upsAre(0);
    }
    yes("secure input comes on, whenever: no place is read after it, and none before it is used", spoiled == SLOTS + PARTS);
    WujiTouchStop();
}

int main(void) {
    make(&tablet, true);
    make(&monitor, false);

    granted = false;
    yes("without Input Monitoring nothing is opened", !WujiTouchAllowed() && WujiTouchStart(hear) == kIOReturnNotPermitted && alive == 0 && !asked);
    WujiTouchAskUser();
    yes("the user is asked when we say so", asked == 1);
    granted = true;
    refused = true;
    yes("a device that does not open is given up", WujiTouchStart(hear) == kIOReturnNotOpen && alive == 0);
    refused = false;
    yes("it opens", WujiTouchStart(hear) == 0 && theManager.open);
    yes("only touch screens, only tips, and that before the callback", theManager.screens && theManager.tips);
    theManager.came(NULL, 0, NULL, &monitor);
    theManager.came(NULL, 0, NULL, &tablet);
    theManager.came(NULL, 0, NULL, &monitor);

    REPORT(&tablet, 10, {1, 32767, 0});
    deliver();
    yes("a finger lands", heard.calls == 1 && heard.landed && heard.down == 1 && heard.when == 0.010);
    yes("and its place is read", heard.spot && heard.u == 1 && heard.v == 0 && reads == 2);
    yes("outside the handler there is no place", !WujiTouchSpot(&heard.u, &heard.v) && reads == 2);
    REPORT(&tablet, 11, {1, 32000, 5});
    deliver();
    yes("a movement is not heard", heard.calls == 1);
    REPORT(&tablet, 12, {0, 32000, 5});
    deliver();
    yes("the lift is", heard.calls == 2 && !heard.landed && heard.down == 0 && !heard.spot && reads == 2);

    REPORT(&tablet, 20, {1, 32000, 900});
    deliver();
    yes("an axis that did not change keeps its old time", heard.spot && heard.v > 0.027 && heard.v < 0.028);
    REPORT(&tablet, 21, {1, 32000, 900}, {1, 4, 4});
    deliver();
    yes("the second finger", heard.landed && heard.down == 3);
    REPORT(&tablet, 22, {1, 4, 4}, {0, 32000, 900});   // the first one lifts, the second moves to the front
    deliver();
    yes("one finger is left", !heard.landed && heard.down == 1);
    REPORT(&tablet, 23, {0, 4, 4});
    deliver();
    yes("none is left", !heard.landed && heard.down == 0);

    REPORT(&tablet, 30, {1, 100, 100});
    REPORT(&tablet, 31, {1, 100, 101});
    deliver();
    yes("heard too late, the finger has moved", heard.landed && heard.down == 1 && !heard.spot);
    REPORT(&tablet, 32, LIFTED);
    deliver();
    REPORT(&tablet, 40, {1, 200, 200});
    REPORT(&tablet, 41, LIFTED);
    deliver();
    yes("heard too late, the finger is gone", heard.down == 0 && !heard.spot);
    REPORT(&tablet, 42, {1, 100, 100});
    REPORT(&tablet, 43, {1, 101, 100});
    deliver();
    yes("moved along the other axis", heard.landed && !heard.spot);
    REPORT(&tablet, 44, LIFTED);
    deliver();
    const int spots = heard.spots;
    REPORT(&tablet, 45, {1, 200, 200});
    REPORT(&tablet, 46, {0, 200, 200});   // some lifts leave the place as it was
    deliver();
    yes("gone, though its place is still there", heard.down == 0 && heard.spots == spots);

    secure = true;
    reads = 0;
    REPORT(&tablet, 50, {1, 300, 300});
    deliver();
    yes("while a password is typed no place is read", heard.landed && !heard.spot && reads == 0);
    secure = false;
    REPORT(&tablet, 51, LIFTED);
    deliver();

    const int calls = heard.calls;
    REPORT(&monitor, 60, {1, 300, 300});
    deliver();
    yes("another touch screen is not this one", heard.calls == calls);
    theManager.went(NULL, 0, NULL, &monitor);
    REPORT(&tablet, 70, {1, 1, 1});
    deliver();
    yes("nor does it take this one along", heard.calls == calls + 1);
    REPORT(&tablet, 71, LIFTED);
    theManager.went(NULL, 0, NULL, &tablet);
    deliver();
    yes("a screen that is gone says nothing", heard.calls == calls + 1);
    theManager.came(NULL, 0, NULL, &tablet);
    WujiTouchStop();
    WujiTouchStop();
    yes("nothing is left behind", alive == 0 && !theManager.open);

    static const struct { const char *what, *transports[4]; bool found; } keyboards[] = {
        {"none", {0}, false},
        {"the tablet's buttons and our own keyboard", {"Virtual", "SPI", ""}, false},
        {"USB", {"Virtual", "", "USB"}, true},
        {"Bluetooth", {"Bluetooth"}, true},
        {"Bluetooth low energy", {"SPI", "BluetoothLowEnergy", ""}, true},
    };
    for (size_t i = 0; i < sizeof keyboards / sizeof *keyboards; i++) {
        memcpy(transports, keyboards[i].transports, sizeof keyboards[i].transports);
        yes(keyboards[i].what, WujiKeyboardConnected() == (keyboards[i].found ? WujiKeyboardReal : WujiKeyboardNone) && alive == 0);
    }
    memset(transports, 0, sizeof transports);
    unplugged = true;
    yes("a list that changed under the search is no answer", WujiKeyboardConnected() == WujiKeyboardUnsure && alive == 0);
    unplugged = false;

    gestures();

    printf("%s: %d checks, %d failures\n", bad ? "FAIL" : "PASS", checks, bad);
    return bad != 0;
}
