// SPDX-License-Identifier: BSD-2-Clause-Patent
// cc -o t alsd_test.c && ./t      test.sh also breaks each rule and expects this to notice.
#include "alsd_logic.h"
#include <stdlib.h>

#define CHECK(c) ((c) ? (void)0 : (printf("FAIL %s:%d: %s\n", __func__, __LINE__, #c), exit(1)))

// The daemon's loop with a system that opens services when told to and accepts values or not. It is asked again when the timer it set last
// fires, and after a notice or an interval that was news, never else.
typedef struct {
    Als als;
    uint64_t now, wakeAt;
    uintptr_t service, last;
    bool ok, refuses, opens;                                            // opens: every new service, at once
    uint32_t lux, got;
    int made, dropped, reads, sends, accepted;
} World;
static World fresh(uint32_t lux) {return (World){.now = 1000, .wakeAt = 1000, .ok = true, .lux = lux};}
static void pump(World *w)
{
    for (int i = 0;; ++i) {
        CHECK(i < 5);                                                   // it comes to rest
        const AlsAction what = alsNext(&w->als, &w->wakeAt);
        if (w->wakeAt > w->now) return;
        switch (what) {
        case AlsRead: ++w->reads; alsRead(&w->als, w->ok, w->lux, w->now); break;
        case AlsCreate:
            ++w->made;
            alsCreated(&w->als, w->service = ++w->last, w->now);
            if (w->opens) CHECK(alsNotified(&w->als, w->service, true, w->now));
            break;
        case AlsDrop: ++w->dropped; alsLost(&w->als, w->now); w->service = 0; break;
        case AlsSend:
            CHECK(w->service && w->als.state == AlsOpen);
            ++w->sends;
            if (!w->refuses) {++w->accepted; w->got = w->als.lux;}
            alsSent(&w->als, !w->refuses, w->now);
            break;
        }
    }
}
static void run(World *w, uint64_t ms)
{
    for (const uint64_t end = w->now + ms; w->now < end; w->now += 100)
        if (w->now >= w->wakeAt) pump(w);
}
static bool notice(World *w, uintptr_t service, bool opened)
{
    const bool news = alsNotified(&w->als, service, opened, w->now);
    if (news && !opened) w->service = 0;
    if (news) pump(w);
    return news;
}
static void interval(World *w, uintptr_t service, bool wanted) {if (alsWanted(&w->als, service, wanted, w->now)) pump(w);}
static World opened(uint32_t lux)
{
    World w = fresh(lux);
    run(&w, 1000);
    CHECK(w.made == 1 && notice(&w, w.service, true) && w.accepted == 1 && w.got == lux);
    return w;
}

static void parsing(void)
{
    uint32_t lux = 7;
    CHECK(!alsParse("", &lux) && !alsParse("0", &lux) && !alsParse("x 3", &lux) && !alsParse("0 0", &lux) && !alsParse("5000 0", &lux) && lux == 7);
    CHECK(alsParse("0 1", &lux) && lux == 0);
    CHECK(alsParse("499 1", &lux) && lux == 0 && alsParse("500 1", &lux) && lux == 1 && alsParse("369778 12", &lux) && lux == 370);
    CHECK(alsParse("-2000 4", &lux) && lux == 0 && alsParse("2147483647 -5", &lux) && lux == 2147484);
}
static void noSensor(void)
{
    World w = fresh(0);
    w.ok = false;
    run(&w, 600000);
    CHECK(w.made == 0 && w.reads == 120);                               // every 5 s, and nothing shown to the system
    w.ok = true;                                                        // the first sample is a real 0 lux
    run(&w, 5000);
    CHECK(w.made == 1 && w.sends == 0 && notice(&w, w.service, true) && w.accepted == 1 && w.got == 0);
    w.lux = 80;
    run(&w, 300);
    w.ok = false;                                                       // gone again: the last value stays the answer
    run(&w, 600000);
    CHECK(w.made == 1 && w.dropped == 0 && w.accepted == 2 && w.als.valid && w.als.lux == 80);
}
static void values(void)
{
    World w = opened(100);
    run(&w, 60000);
    CHECK(w.sends == 1 && w.reads >= 200 && w.reads <= 210);            // constant light: said once
    CHECK(!notice(&w, w.service, true) && w.sends == 1);                // opened twice
    w.lux = 101;
    run(&w, 1000);
    CHECK(w.sends == 2 && w.got == 101);
    w.refuses = true;
    w.lux = 400;
    run(&w, 14000);
    CHECK(w.accepted == 2 && w.sends == 6);                             // after 0, 1, 3 and 7 s: ever slower
    w.lux = 500;
    run(&w, 300);
    w.refuses = false;
    run(&w, 2000);
    CHECK(w.accepted == 3 && w.got == 500 && w.made == 1);              // the newest, once
    for (int i = 0; i < 20; ++i) {                                      // a hiccup now and then does not add up
        w.refuses = true;
        ++w.lux;
        run(&w, 300);
        w.refuses = false;
        run(&w, 2000);
        CHECK(w.got == w.lux && w.made == 1);
    }
}
static void refusedFirst(void)
{
    World w = fresh(100);
    run(&w, 1000);
    w.refuses = true;
    CHECK(notice(&w, w.service, true) && w.sends == 1 && w.accepted == 0);
    w.refuses = false;
    run(&w, 3000);
    CHECK(w.sends == 2 && w.accepted == 1 && w.got == 100);
}
static void intervals(void)
{
    World w = opened(100);
    interval(&w, w.service, true);                                      // the first one, display on: nothing new
    run(&w, 3000);
    CHECK(w.sends == 1);
    run(&w, 100);                                                       // a reading is due in 0.1 s: not any more
    w.reads = 0;
    interval(&w, w.service, false);
    w.lux = 500;
    for (int i = 0; i < 60; ++i) {interval(&w, w.service, false); run(&w, 1000);}
    CHECK(w.reads == 0 && w.sends == 1 && w.als.valid && w.als.lux == 100);     // display off: nothing, and the old value is the answer
    interval(&w, w.service, true);
    CHECK(w.reads == 0 && w.sends == 1);                                // not from inside the call
    run(&w, 500);
    CHECK(w.reads >= 1 && w.sends == 2 && w.got == 500);                // read first, then sent
    interval(&w, w.service, false);
    run(&w, 5000);
    interval(&w, w.service, true);
    run(&w, 500);
    CHECK(w.sends == 3 && w.got == 500);                                // the same value, once more
    w.reads = 0;
    for (int i = 0; i < 100; ++i) {interval(&w, w.service, true); run(&w, 100);}
    CHECK(w.reads >= 30 && w.sends == 3);                               // repeated faster than the poll: it neither starves nor resends
}
static void dark(World *w, uintptr_t old)                              // a minute with a service that was only opened: nothing read, nothing sent
{
    CHECK(notice(w, w->service, true));
    run(w, 60000);
    interval(w, old, true);                                             // too late to count
    CHECK(!notice(w, old, true) && !notice(w, old, false));
    run(w, 60000);
}
static void pausedLosses(void)                                         // display off, and the service is lost: before it was open, and after
{
    World w = fresh(100);
    run(&w, 100);
    uintptr_t old = w.service;
    interval(&w, old, false);
    w.lux = 70;
    w.reads = 0;
    run(&w, 9000);
    CHECK(w.made == 1 && w.dropped == 0);
    run(&w, 2500);
    CHECK(w.dropped == 1 && w.made == 2);                               // it still has only so long to open
    dark(&w, old);
    CHECK(w.reads == 0 && w.sends == 0 && w.made == 2 && w.als.lux == 100);
    interval(&w, w.service, true);
    run(&w, 500);
    CHECK(w.accepted == 1 && w.got == 70);

    run(&w, 60000);
    old = w.service;
    interval(&w, old, false);
    w.lux = 500;
    w.reads = 0;
    run(&w, 5000);
    CHECK(notice(&w, old, false));
    run(&w, 1500);
    CHECK(w.made == 3);
    dark(&w, old);
    CHECK(w.reads == 0 && w.sends == 1 && w.made == 3);
    interval(&w, w.service, true);
    run(&w, 500);
    CHECK(w.reads >= 1 && w.sends == 2 && w.got == 500);
}
static void lateNotices(void)
{
    World w = opened(100);
    const uintptr_t old = w.service;
    run(&w, 100000);
    CHECK(notice(&w, old, false) && w.made == 1);
    CHECK(!notice(&w, old, false) && w.als.losses == 1);                // closed twice
    run(&w, 3000);
    CHECK(w.made == 2 && w.service != old && w.sends == 1);
    CHECK(!notice(&w, old, true) && !notice(&w, old, false) && w.als.state == AlsWaiting && w.sends == 1);
    CHECK(notice(&w, w.service, true) && w.sends == 2 && w.got == 100);     // the same value to the new service
    interval(&w, old, false);
    CHECK(!notice(&w, old, false) && !w.als.unwanted && w.als.state == AlsOpen);
    w.reads = 0;
    run(&w, 60000);
    CHECK(w.reads >= 200 && w.made == 2);
}
static void restarts(void)
{
    World w = opened(100);
    for (int i = 0; i < 20; ++i) {                                      // the HID system restarted now and then: back in seconds each time
        run(&w, 61000);
        CHECK(notice(&w, w.service, false));
        run(&w, 1500);
        CHECK(w.made == i + 2 && notice(&w, w.service, true));
    }
    const int before = w.made;
    CHECK(notice(&w, w.service, false));
    for (int i = 0; i < 36000; ++i) {                                   // opened and closed at once, for an hour
        run(&w, 100);
        if (w.service && notice(&w, w.service, true)) CHECK(notice(&w, w.service, false));
    }
    CHECK(w.made - before >= 8 && w.made - before <= 13);
}
static void refusedAlways(void)
{
    World w = fresh(100);
    for (int i = 0; i < 36000; ++i) {
        run(&w, 100);
        if (w.service) notice(&w, w.service, false);                    // no permission: closed without ever being open
    }
    CHECK(w.made >= 8 && w.made <= 13 && w.sends == 0 && w.reads <= w.made + 1);
    w = fresh(100);
    run(&w, 3600000);                                                   // no notice at all
    CHECK(w.made >= 8 && w.made <= 13 && w.dropped >= 8 && w.sends == 0);
    CHECK(w.wakeAt <= w.now + kRetryMaxMs);                             // and it never stops trying
    Als a = {.valid = true};
    alsCreated(&a, 0, 1000);                                            // not even a client
    uint64_t at;
    CHECK(a.state == AlsNone && alsNext(&a, &at) == AlsRead && at == 2000);     // read again just before the next one
    alsRead(&a, true, 100, 2000);
    CHECK(alsNext(&a, &at) == AlsCreate && at == 2000);
    static const uint32_t waits[] = {10, 20, 40, 80, 160, 320, 600, 600, 600, 600};
    for (unsigned i = 0; i < sizeof waits / sizeof *waits; ++i) {
        alsCreated(&a, 0, 5000);
        CHECK(a.retryAt == 5000 + waits[i] * 1000);
    }
}
static void deadService(void)                                          // open, refuses every value, never says it is closed
{
    World w = fresh(100);
    w.opens = w.refuses = true;
    run(&w, 31500);
    CHECK(w.sends == kRefusals && w.dropped == 1);
    w.refuses = false;
    run(&w, 1500);
    CHECK(w.made == 2 && w.accepted == 1);                              // the next one is not held back
    w = fresh(100);
    w.opens = w.refuses = true;
    run(&w, 3600000);
    CHECK(w.sends >= 48 && w.sends <= 90 && w.sends <= w.made * kRefusals && w.made <= 15 && w.dropped >= 8 && w.accepted == 0);
    const uintptr_t old = w.last - 1;
    w.lux = 200;
    w.refuses = false;
    run(&w, kRetryMaxMs + 40000);
    CHECK(w.accepted == 1 && w.got == 200);                             // over it: the newest value
    const int made = w.made;
    CHECK(!notice(&w, old, false) && !notice(&w, old, true));
    run(&w, 600000);
    CHECK(w.made == made && w.accepted == 1);
    w.refuses = true;                                                   // it was fine for a while, so the next one is there in seconds
    w.lux = 300;
    run(&w, 33000);
    CHECK(w.made == made + 1);

    w = fresh(100);                                                     // the display off now and then: open for long, and still not fine
    w.opens = w.refuses = true;
    for (int i = 0; i < 45; ++i) {
        interval(&w, w.service, false);
        run(&w, 70000);
        interval(&w, w.service, true);
        run(&w, 10000);
    }
    CHECK(w.made >= 4 && w.made <= 14 && w.sends <= w.made * kRefusals);
}
static void logLines(void)
{
    AlsLog l = {0};
    int lines = 0;
    for (int i = 0; i < 100; ++i) lines += alsSay(&l, "same", 1000);
    CHECK(lines == 1);
    for (uint64_t t = 0; t < kLogMs; t += 300) lines += alsSay(&l, t / 300 % 2 ? "on" : "off", 1000 + t);
    CHECK(lines == kLogLines);
    for (uint64_t t = 0; t < 24ull * kLogMs; t += 300) lines += alsSay(&l, t / 300 % 2 ? "on" : "off", 1000 + kLogMs + t);
    CHECK(lines >= kLogLines + 23 && lines <= kLogLines + 24);
}
int main(void)
{
    parsing(); noSensor(); values(); refusedFirst(); intervals(); pausedLosses(); lateNotices(); restarts(); refusedAlways();
    deadService(); logLines();
    puts("ok  wuji-alsd: parsing, no sensor, values, refused values, display off, late notices, restarts, refusals, dead services, log");
    return 0;
}
