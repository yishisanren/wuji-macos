// WujiFnKey.h: the keyboard's FN key, with the FN line of OPDTouchBridge.swift behind it. The bridge itself is Swift and is tested on
// the Mac (tests/hid_send_test.swift); `Bridge` below does the same steps with the same rules. Runs on Linux.
#include "WujiFnKey.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int checks, failures;
#define CHECK(what, ...) do { checks++; if (!(what)) { failures++; printf("FAIL %s:%d ", __func__, __LINE__); printf(__VA_ARGS__); puts(""); } } while (0)

// D, U: FN goes down, up. x: a report the system did not take. k: a key goes down. o: it goes up.
typedef struct { bool down, key, cut, sure; double now, due, since; int fail; char log[64]; } Bridge;   // cut: whatever lets go of FN now need not wait. sure: its press was taken

static void note(Bridge *b, char c) { const size_t n = strlen(b->log); if (n + 1 < sizeof b->log) b->log[n] = c, b->log[n + 1] = 0; }
static bool sendFn(Bridge *b, bool press, double seconds) {
    const bool taken = !b->fail;
    if (b->fail) b->fail--;
    note(b, taken ? press ? 'D' : 'U' : 'x');
    if (press) b->sure = taken;
    if (taken && !press && !b->cut && b->sure) CHECK(b->now - b->since >= WujiFnTapped - 1e-9, "FN was down for %.3f s only", b->now - b->since);
    const WujiFnState now = WujiFnSent(press, taken, seconds);
    b->down = now.down;
    b->due = b->now + now.seconds;
    return taken;
}
static bool lift(Bridge *b) { return !b->down || sendFn(b, false, 0); }
static bool end(Bridge *b) { if (b->down) b->now += WujiFnStill(b->now - b->since); return lift(b); }   // another key is next: endFn
static bool key(Bridge *b) { if (!end(b)) return false; note(b, 'k'); b->key = true; return true; }
static void keyUp(Bridge *b) { if (b->key) note(b, 'o'); b->key = false; }
static void clear(Bridge *b) { b->cut = true; lift(b); b->cut = false; keyUp(b); }   // clearAllKeys: put away, locked, dark, turned, the program ends
static bool land(Bridge *b) {                         // on the key; pressFn
    const bool pressed = !b->key && end(b) && sendFn(b, true, WujiFnLongest);
    if (pressed) b->since = b->now;
    return pressed;
}
static void leave(Bridge *b) {                        // lifted or taken away by the system; releaseFn
    if (!b->down) return;
    const double more = WujiFnStill(b->now - b->since);
    if (more > 0) b->due = b->now + more; else lift(b);
}
static void pass(Bridge *b, double seconds) {
    const double end = b->now + seconds;
    while (b->down && b->due <= end) { b->now = b->due; lift(b); }
    b->now = end;
}
static void expect(const char *name, Bridge *b, const char *log, bool down) {
    CHECK(!strcmp(b->log, log) && b->down == down, "%s: want %s, FN %d; got %s, FN %d", name, log, down, b->log, b->down);
    b->log[0] = 0;
}

static void taps(void) {
    Bridge b = {0};
    land(&b); expect("down as the finger lands", &b, "D", true); pass(&b, 0.01); leave(&b); expect("too short: still down", &b, "", true);
    pass(&b, 0.045); expect("0.055 s after it landed", &b, "", true); pass(&b, 0.01); expect("0.065 s", &b, "U", false);
    pass(&b, 300); expect("and that is all", &b, "", false);
    land(&b); leave(&b); pass(&b, 0.059); expect("no time at all", &b, "D", true); pass(&b, 0.002); expect("counts as a tap too", &b, "U", false);
    land(&b); pass(&b, 0.07); leave(&b); expect("an ordinary tap goes up with the finger", &b, "DU", false);
    land(&b); leave(&b); pass(&b, 0.02); land(&b); expect("two in a hurry are two, and the first has its time", &b, "DUD", true); leave(&b); pass(&b, 0.05); expect("the second has its own time", &b, "", true);
    pass(&b, 0.02); expect("and ends", &b, "U", false);
}
static void holds(void) {
    Bridge b = {0};
    land(&b); pass(&b, 30); expect("held to talk", &b, "D", true); leave(&b); expect("until the finger leaves", &b, "U", false);
    land(&b); pass(&b, 119); expect("a long passage", &b, "D", true); pass(&b, 2); expect("the longest", &b, "U", false);
    pass(&b, 10); leave(&b); pass(&b, 1); expect("the finger leaves long after", &b, "", false);
}
static void putAway(void) {
    Bridge b = {0};
    land(&b); pass(&b, 1); clear(&b); expect("put away, locked, dark, turned", &b, "DU", false); leave(&b); pass(&b, 300); expect("the finger leaves after that", &b, "", false);
    land(&b); leave(&b); clear(&b); expect("in the middle of a tap", &b, "DU", false); pass(&b, 1); expect("nothing comes after it", &b, "", false);
}
static void typing(void) {
    Bridge b = {0};
    land(&b); pass(&b, 1); key(&b); expect("a key lets go of FN first", &b, "DUk", false); keyUp(&b); leave(&b); pass(&b, 1); expect("then all is as ever", &b, "o", false);
    land(&b); pass(&b, 0.01); leave(&b); pass(&b, 0.01); const double was = b.now; key(&b); expect("a key right after a tap waits its turn", &b, "DUk", false);
    CHECK(fabs(b.now - was - 0.04) < 1e-6, "it waited %.3f s", b.now - was); b.key = true; keyUp(&b); b.log[0] = 0;
    land(&b); pass(&b, 1); b.fail = 1; CHECK(!key(&b), "a key went out with FN down"); expect("FN is not up: no key", &b, "Dx", true);
    pass(&b, 0.3); expect("tried again", &b, "U", false); CHECK(key(&b), "no key after that"); b.log[0] = 0;
    CHECK(!land(&b), "FN with a key down"); leave(&b); expect("no FN with a key down", &b, "", false);
}
static void refused(void) {
    Bridge b = {.fail = 1};
    land(&b); pass(&b, 0.25); expect("a press that failed", &b, "xU", false); leave(&b); expect("its end", &b, "", false);
    land(&b); pass(&b, 1); b.fail = 5; leave(&b); expect("a release that failed", &b, "Dx", true);
    pass(&b, 0.9); expect("goes on trying", &b, "xxxx", true); pass(&b, 0.2); expect("until it is taken", &b, "U", false);
}
/// Any order of events: FN never outlives what holds it, and is never down together with a key.
static void anyOrder(void) {
    srand(1);
    Bridge b = {0};
    bool finger = false;
    for (int i = 0; i < 400000; i++) {
        switch (rand() % 8) {
        case 0: case 1: finger = land(&b); break;
        case 2: leave(&b); finger = false; break;
        case 3: clear(&b); finger = false; break;
        case 4: b.fail = rand() % 3; break;
        case 5: key(&b); break;
        case 6: keyUp(&b); break;
        default: pass(&b, rand() % 4 ? (rand() % 40) / 100.0 : 130);
        }
        CHECK(!b.down || !b.key, "FN and a key");
        if (!b.down) continue;
        CHECK(b.due - b.now <= (finger ? WujiFnLongest : WujiFnRetry) + 1e-6, "FN would stay down %.2f s more", b.due - b.now);
        b.log[0] = 0;
    }
}
/// AppleFnUsageType, as in System Settings.
static void globe(void) {
    for (int job = -2; job < 5; job++) for (int bits = 0; bits < 8; bits++) for (int sources = 0; sources < 5; sources++) {
        const bool failed = bits & 1, last = bits & 2, next = bits & 4;
        const WujiSwitch key = WujiHowToSwitch(job, failed, last, next, sources);
        CHECK(key != WujiSwitchToLast || last, "Control+Space would be typed: job %d, %d sources", job, sources);
        CHECK(key != WujiSwitchToNext || next, "Control+Option+Space would be typed: job %d, %d sources", job, sources);
        CHECK(key != WujiSwitchByGlobe || job < 0 || job == 1, "Globe is known to do something else: job %d", job);
        CHECK(key != WujiSwitchToLast || sources <= 2, "Control+Space never gets to the third of %d", sources);
        CHECK(key != WujiSwitchByName || !next, "there was a key for it: job %d", job);
        CHECK(key != WujiSwitchByName || !last || sources > 2, "there was a key for two: job %d", job);
        if (job == 1 || (job < 0 && !failed)) CHECK(key == WujiSwitchByGlobe, "Globe switches, and is not used: job %d", job);
        if (job < 0 && failed && next) CHECK(key == WujiSwitchToNext, "Globe failed, and is tried again");
        if (job != 1 && failed) CHECK(key != WujiSwitchByGlobe, "Globe changed nothing, and is sent again: job %d", job);
    }
}

int main(void) {
    taps(); holds(); putAway(); typing(); refused(); anyOrder(); globe();
    printf("%s: fn_test, %d checks, %d failures\n", failures ? "FAILED" : "PASS", checks, failures);
    return failures != 0;
}
