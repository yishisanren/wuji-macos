// SPDX-License-Identifier: BSD-2-Clause-Patent
// Tests shared.h on any host: the two programs as they call it, a display server that may be slow, deaf or stuck, and a tablet that is turned.
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include "shared.h"

#define CHECK(X) do {if (!(X)) {printf("FAIL %s:%d %s\n", __func__, __LINE__, #X); exit(1);}} while (0)
enum {kLookMs = 8};                                               // how often the curtain looks
typedef enum {kGood, kDeaf, kStuck, kHolding, kMute} Server;     // turns; answers but does nothing; neither; turns, and answers only then; turns, never answers
typedef struct {int seen, applied, target, tries; uint64_t since, turnedAt;} Daily;   // the version in daily use before this one, work/t16
typedef struct {
    // the outside
    int reading, displays, launch, delay, rests;                 // rests: the sensors rest in the dark, and this many ms after it they know the direction; 0: a kernel before that. launch: until a process does something; delay: from the call to the turned display
    bool asleep, rotationLock, locked, plain;
    bool crash, doomed, stopped, missing;                        // the process ends in a signal once it has asked; as soon as it is started; does nothing, not even end, until it is killed; is not there
    int waitError;                                               // what the next waitpid fails with
    Server server;
    uint64_t deafUntil;                                          // kDeaf until then
    // the display
    int on, next, misread;                                       // misread: what the next look of wuji-rotated takes it for, 0 nothing: 1 + direction
    uint64_t now, turnedAt, choice;                              // choice: nobody makes one before that
    // what it should come to: the tablet's or somebody's last word
    int want, held, seen;
    uint64_t since;
    // wuji-rotated and wuji-curtain
    bool daily;
    Daily d;
    Follow f;
    bool known, alive, window, stuck;                            // known: wuji-rotated has it down as running
    uint64_t started, came, askedAt;
    int from, to, status;
    Curtain c;
    // what happened
    int turns, launches, curtains, itself, asked, looks, darkLooks, darkLists, lists;   // lists: looks that asked the display server for its displays
    uint64_t lit, last, longest, life;                                // how long the window was there; the longest a process lived
} World;
static World world(void)
{
    return (World){.reading = 90, .launch = 150, .delay = 130, .displays = 1, .on = 90, .next = -1, .now = 1000000, .want = 90, .held = 90, .seen = -1,
        .d = {-1, 90, -1, 0, 0, 0}, .f = {.seen = -1, .posture = 90, .on = 90, .asked = -1}};
}

static int orientation(const World *w)                           // kern.wuji_orientation
{
    if (!w->rests) return w->reading;
    return w->asleep ? kDark : w->now - w->lit < (uint64_t)w->rests ? -1 : w->reading;
}
static void sleeps(World *w, bool asleep) {if (w->asleep && !asleep) w->lit = w->now; w->asleep = asleep;}
static void gone(World *w, int status)
{
    w->last = w->came ? w->now - w->came : 0;
    if (w->last > w->longest) w->longest = w->last;
    if (w->now - w->started > w->life) w->life = w->now - w->started;
    w->alive = w->stuck = w->stopped = false;
    w->came = 0;
    w->status = status;
}
static void turn(World *w, int to)                               // the display server gets it. It does one thing after the other: the last one stays
{
    ++w->turns;
    if (w->server == kDeaf || w->server == kStuck || w->now < w->deafUntil) return;
    w->next = to;
    w->turnedAt = w->now + w->delay;
}
static void byHand(World *w, int to) {w->on = w->want = to; w->next = -1;}
static void askFor(World *w)                                     // the same lines are in tick() and main() of wuji-curtain.m
{
    const int go = verdict(!w->asleep && !w->rotationLock, orientation(w), w->to, w->on, w->from);
    if (go != kSent) {gone(w, go << 8); return;}
    CHECK(w->next < 0 && ++w->asked == 1);                       // one turn under way at a time, whoever asked
    CHECK(!w->rotationLock && !w->asleep && (orientation(w) == w->to || orientation(w) % 90));
    turn(w, w->to);
    w->askedAt = w->now;
    w->stuck = w->server >= kStuck;
    if (w->crash) gone(w, SIGSEGV);
}
static void curtainLook(World *w)
{
    if (w->stopped) return;
    if (w->now >= (w->came ? w->came + kWindowMs : w->started + kStartMs)) {gone(w, SIGALRM); return;}
    if (w->doomed) {gone(w, SIGKILL); return;}
    if (w->stuck && w->server == kHolding && w->on == w->to) {w->stuck = false; w->askedAt = w->now;}
    if (w->stuck || w->now - w->started < (uint64_t)w->launch) return;
    if (!w->window) {
        if (!w->asked) askFor(w);
        else if ((w->now - w->askedAt) % 10) return;
        else if (w->now - w->askedAt >= 1000) gone(w, kSent << 8);
        else if (w->on == w->to) gone(w, kDone << 8);
        return;
    }
    if (w->now % kLookMs) return;
    const bool clear = w->displays <= 1 && !w->asleep && !w->locked;
    if (!w->came) {
        if (clear) w->came = w->now; else gone(w, kCancelled << 8);
        return;
    }
    const Act act = curtainStep(&w->c, (double)(w->now - w->came), clear, w->on == w->to);
    CHECK(w->c.alpha >= 0 && w->c.alpha <= 1);
    if (act == kEnd) {gone(w, w->c.result << 8); return;}
    if (act != kTurn) return;
    CHECK(w->c.alpha == 1);
    askFor(w);
}
static void rotatedLook(World *w)                                // tick() and start() of wuji-rotated.m
{
    const int left = w->f.left;
    ++w->looks;
    if (w->known) {
        int status = w->alive ? 0 : w->status;
        const pid_t got = w->waitError ? -1 : w->alive ? 0 : 137;
        const int error = w->waitError;
        if (error != ECHILD) w->waitError = 0;                   // that one stays, as long as it is asked
        if (reaped(137, got, error, &status)) {w->known = false; w->waitError = 0; ended(&w->f, status, w->now);}
        else if (w->now - w->f.at > kStuckMs && w->alive) gone(w, SIGKILL);
    }
    const bool moved = look(&w->f, orientation(w), w->now), may = !w->asleep && !w->rotationLock;
    w->darkLooks += w->asleep;
    if (w->f.seen == kDark || (!moved && !left)) {w->misread = 0; return;}
    ++w->lists;
    w->darkLists += w->asleep;
    const int on = w->misread ? w->misread - 1 : w->on;
    w->misread = 0;
    if (!follow(&w->f, on, moved, w->known, may, w->now)) return;
    CHECK(!w->alive && may);                                     // never two processes
    const How how = begin(&w->f, w->displays, !w->locked, w->plain, w->now);
    if (how == kItself || w->missing) {
        ++w->itself;
        turn(w, w->f.asked);
        sent(&w->f, w->now);
        return;
    }
    w->window = how == kCurtain;
    CHECK(!w->window || (w->displays == 1 && !w->locked && !w->plain));
    w->curtains += w->window;
    ++w->launches;
    w->known = w->alive = true;
    w->started = w->now;
    w->came = w->asked = 0;
    w->from = w->f.on;
    w->to = w->f.asked;
    w->c = (Curtain){0};
}
static void dailyTurn(World *w, int to) {w->d.turnedAt = w->now; w->d.target = to; turn(w, to);}
static void dailyLook(World *w)                                  // followDue() and tick() of work/t16/out/wuji-rotated/wuji-rotated.m, as they are
{
    Daily *d = &w->d;
    const int on = w->misread ? w->misread - 1 : w->on;
    w->misread = 0;
    if (d->target >= 0) {
        if (on == d->target) d->target = -1;
        else if (w->now - d->turnedAt > kSettleMs) {if (++d->tries <= 2) dailyTurn(w, d->target); else d->target = -1;}
    }
    if (w->reading != d->seen) {d->seen = w->reading; d->since = w->now;}
    if (w->reading < 0 || w->reading > 270 || w->reading % 90 || w->reading == d->applied || w->now - d->since < kHoldMs) return;
    if (w->asleep || w->rotationLock) return;
    d->applied = w->reading;
    d->tries = 1;
    if (on == w->reading) d->target = -1; else dailyTurn(w, w->reading);
}
static void judge(World *w)                                      // held another way for kHoldMs at a look: that is the last word, until somebody's
{
    if (w->reading != w->seen) {w->seen = w->reading; w->since = w->now;}
    if (w->reading % 90 || w->reading == 360 || w->reading == w->held || w->now - w->since < kHoldMs || w->asleep || w->rotationLock) return;
    w->want = w->held = w->reading;
}
static void run(World *w, int ms)
{
    for (const uint64_t end = w->now + ms; w->now < end; ++w->now) {
        if (w->next >= 0 && w->now >= w->turnedAt) {w->on = w->next; w->next = -1; w->choice = w->now + 2 * kPollMs;}
        if (w->alive) curtainLook(w);
        if (w->now % kPollMs == 0) {judge(w); if (w->daily) dailyLook(w); else rotatedLook(w);}
        CHECK(!w->came || w->now - w->came <= 1600 || w->stopped);
        CHECK(!w->alive || w->now - w->started <= 4000 + kPollMs);
        if (w->next < 0 && !w->alive) {                          // nothing can happen before the next look
            const uint64_t look = w->now + kPollMs - w->now % kPollMs;
            w->now = (look < end ? look : end) - 1;
        }
    }
}
static void runToWindow(World *w) {while (!w->came) run(w, 1);}
static void runToAsked(World *w) {const int turns = w->turns; while (w->turns == turns) run(w, 1);}
static bool settled(const World *w) {return !w->f.left && !w->known;}
static void rest(World *w)                                       // 30 s from when wuji-rotated has nothing more to do
{
    for (int ms = 0; ms < 60000 && !settled(w); ++ms) run(w, 1);
    run(w, 30000);
    CHECK(w->daily || settled(w));
}

static void turned(void)
{
    World w = world();
    run(&w, 3000);
    CHECK(!w.turns && !w.launches);                              // at rest: nothing
    w.reading = 0;
    run(&w, kHoldMs - 20);
    CHECK(!w.launches);                                          // not before it has held
    run(&w, 2000);
    CHECK(w.on == 0 && settled(&w) && w.turns == 1 && w.curtains == 1 && !w.alive && w.last >= 480 && w.last <= 540);
    run(&w, 60000);
    CHECK(w.turns == 1);
    byHand(&w, 270);                                             // it stays until the tablet is turned
    run(&w, 60000);
    CHECK(w.on == 270 && w.turns == 1);
    w.reading = 180;
    run(&w, 3000);
    CHECK(w.on == 180 && w.turns == 2 && w.curtains == 2);
    w.on = 90, w.reading = 90;                                   // it is there already
    run(&w, 3000);
    CHECK(w.turns == 2 && w.launches == 2 && settled(&w));
}
static void readings(void)
{
    World w = world();
    for (int i = 0; i < 40; ++i) {w.reading = i % 2 ? 90 : 0; run(&w, kPollMs);}     // wobble: another direction at every look
    w.reading = -1; run(&w, 5000);
    w.reading = 90; run(&w, 5000);                               // sensors gone and back
    w.reading = 45; run(&w, 5000);
    w.reading = 360; run(&w, 5000);
    CHECK(!w.launches);
}
static void lockedMeanwhile(void)                                // the rotation, while the curtain closes
{
    for (int at = 0; at < 130; at += 5) {
        World w = world();
        w.reading = 0;
        runToWindow(&w);
        run(&w, at);
        w.rotationLock = true;
        run(&w, 20000);
        CHECK(!w.turns && w.on == 90 && w.launches == 1 && w.longest <= 150 && w.f.failures == 0);
        w.rotationLock = false;
        run(&w, 1500);
        CHECK(w.on == 0 && w.turns == 1);
    }
}
static void turnedBackMeanwhile(void)
{
    for (int at = 0; at < 130; at += 5) {
        World w = world();
        w.reading = 0;
        runToWindow(&w);
        run(&w, at);
        w.reading = 90;
        run(&w, 20000);
        CHECK(!w.turns && w.on == 90 && w.launches == 1 && settled(&w));
        w.reading = 0;                                           // a new turn, with its curtain
        run(&w, 5000);
        CHECK(w.on == 0 && w.turns == 1 && w.curtains == 2);
    }
    for (int at = 0; at < 1500; at += 20) {                      // or at any other moment
        World w = world();
        w.reading = 0;
        run(&w, 500 + at);
        w.reading = 90;
        run(&w, 9000);
        CHECK(w.on == 90 && settled(&w) && w.turns <= 2 && w.turns != 1);
        w.reading = 270;                                         // and once more to a third
        run(&w, 6000);
        CHECK(w.on == 270 && w.longest <= 600);
    }
}
static void byHandMeanwhile(void)
{
    for (int at = kLookMs; at < 700; at += 4) for (int to = 90; to < 360; to += 180) {           // once it has arrived, the curtain still closed or just gone
        World w = world();
        w.reading = 0;
        runToAsked(&w);
        while (w.on != 0) run(&w, 1);
        run(&w, at);
        byHand(&w, to);
        rest(&w);
        CHECK(w.on == to && w.turns == 1);
    }
    for (int at = 2 * kPollMs + kLookMs; at < 1300; at += 20) for (int to = 90; to < 360; to += 180) {   // it has arrived, but the call hangs and the process cannot say so
        World w = world();
        w.server = kMute;
        w.reading = 0;
        runToAsked(&w);
        while (w.on != 0) run(&w, 1);
        run(&w, at);
        byHand(&w, to);
        rest(&w);
        CHECK(w.on == to && w.turns == 1);
    }
    for (int at = 0; at < 280; ++at) for (int back = 0; back < 2; ++back) {      // before it was asked for, from the start of the process on
        World w = world();
        w.reading = 0;
        while (!w.alive) run(&w, 1);
        run(&w, at);
        if (w.turns) break;
        byHand(&w, 180);
        if (back) {                                              // and to where it was, before wuji-rotated could see it
            while (w.alive) run(&w, 1);
            if (w.now % kPollMs == 0 || !w.known) break;
            byHand(&w, 90);
        }
        rest(&w);
        CHECK(!w.turns && w.on == (back ? 90 : 180));
        w.reading = 90;                                          // held another way, that no longer counts
        rest(&w);
        CHECK(w.on == 90);
        w.reading = 0;
        rest(&w);
        CHECK(w.on == 0);
    }
}
static void slow(void)
{
    for (int holding = 0; holding < 2; ++holding) for (int delay = 1000; delay <= 2900; delay += 100) {
        World w = world();                                       // it comes when the curtain is long gone: not asked for again
        w.server = holding ? kHolding : kGood;
        w.delay = delay;
        w.reading = 0;
        run(&w, 20000);
        CHECK(w.on == 0 && w.turns == 1 && settled(&w) && w.longest <= 1600);
    }
    World w = world();
    w.delay = 1700;
    for (int i = 0; i < 6; ++i) {w.reading = i % 2 ? 90 : 0; run(&w, 9000); CHECK(w.on == w.reading);}
    CHECK(w.curtains == 6 && w.turns == 6);                      // slow is no reason to do without
    w = world();                                                 // late to ask, then it does not move and has to be killed: its turn is still to come
    w.plain = true;
    w.launch = 2000;
    w.delay = 2900;
    w.reading = 0;
    runToAsked(&w);
    w.stopped = true;
    rest(&w);
    CHECK(w.on == 0 && w.turns == 1 && w.life > 4000);
}
static void crashed(void)
{
    World w = world();
    w.crash = true;
    w.reading = 0;
    run(&w, 20000);
    CHECK(w.on == 0 && w.turns == 1 && settled(&w) && w.f.failures == 1);
}
static void deaf(void)
{
    World w = world();
    w.server = kDeaf;
    w.reading = 0;
    run(&w, 60000);
    CHECK(w.turns == 2 && w.curtains == 1 && w.on == 90 && settled(&w));   // once more without, then no more
    CHECK(w.longest >= 1490 && w.longest <= 1510);
    w.server = kGood;
    w.reading = 90;                                              // back to where the display still is
    run(&w, 5000);
    CHECK(w.turns == 2 && w.on == 90);
    w.reading = 0;                                               // held another way meanwhile: it counts anew
    run(&w, 5000);
    CHECK(w.on == 0 && w.turns == 3 && w.curtains == 2);
    w = world();                                                 // held another way while the first is under way: that one has both its tries
    w.plain = true;
    w.reading = 0;
    w.deafUntil = w.now + 5500;
    run(&w, 1000);
    w.reading = 270;
    rest(&w);
    CHECK(w.on == 270 && w.turns == 3);
}
static void lostReading(void)                                    // one look without a direction, whenever
{
    for (int look = 1; look < 40; ++look) {
        World w = world();
        w.server = kDeaf;
        w.reading = 0;
        run(&w, 700);
        run(&w, look * kPollMs - (int)(w.now % kPollMs) - 100);
        w.reading = -1;
        run(&w, kPollMs);
        w.reading = 0;
        run(&w, 60000);
        CHECK(w.turns == 2 && w.curtains == 1 && w.on == 90 && settled(&w));
    }
}
static void stuck(void)
{
    World w = world();
    w.server = kStuck;
    w.reading = 0;
    run(&w, 700);
    const int looks = w.looks;
    run(&w, 30000);
    CHECK(w.looks == looks + 30000 / kPollMs);                   // the power key is looked at all the while
    CHECK(w.curtains == 1 && w.launches == 2 && w.turns == 2);   // the second try hangs as well, and is ended
    CHECK(w.longest <= 1600 && w.life <= 3000 && w.f.failures == 1 && w.on == 90);
    w.reading = 180;
    run(&w, 30000);
    CHECK(w.curtains == 2 && w.f.failures == 2);
    w.server = kGood, w.reading = 0;                             // no more curtains, but turns
    run(&w, 5000);
    CHECK(w.on == 0 && w.curtains == 2);
    w = world();
    w.f.failures = 1;                                            // running, not in all
    w.reading = 0;
    run(&w, 5000);
    CHECK(w.on == 0 && w.f.failures == 0);
}
static void waitFails(void)
{
    int status = 5;
    CHECK(reaped(137, 137, 0, &status) && status == 5 && !reaped(137, 0, ECHILD, &status));
    for (int at = 0; at < 6000; at += 100) for (int error = 0; error < 2; ++error) {
        World w = world();
        w.server = kHolding;
        w.delay = 2000;
        w.reading = 0;
        run(&w, 700 + at);
        w.waitError = error ? ECHILD : EINTR;                    // interrupted: it is still ours; no such child: nobody knows, so wait
        run(&w, 20000);
        CHECK(w.on == 0 && w.turns == 1 && w.launches == 1 && settled(&w));
        CHECK(w.f.failures == 1 || error);
    }
}
static void stalled(void)
{
    Curtain c = {0};                                             // our own timer comes late: the panel still gets to show it closed
    CHECK(curtainStep(&c, 0, true, false) == kWait && c.alpha == 0);
    CHECK(curtainStep(&c, 900, true, false) == kWait && c.alpha == 1);
    CHECK(curtainStep(&c, 910, true, false) == kWait && curtainStep(&c, 940, true, false) == kTurn && curtainStep(&c, 941, true, false) == kWait);
    CHECK(curtainStep(&c, 1400, true, true) == kRefit && c.alpha == 1 && curtainStep(&c, 1410, true, true) == kWait && c.alpha == 1);
    CHECK(curtainStep(&c, 1500, true, false) == kEnd && c.result == kDone);      // it was seen to arrive, whatever came then
    c = (Curtain){0};
    CHECK(curtainStep(&c, 1600, true, false) == kEnd && c.result == kCancelled); // never asked
}
static void dark(void)
{
    World w = world();
    sleeps(&w, true);
    w.reading = 0;
    run(&w, 20000);
    CHECK(!w.launches);
    sleeps(&w, false);
    run(&w, 2000);
    CHECK(w.on == 0 && w.turns == 1);
    w = world();
    w.rotationLock = true;
    w.reading = 0;
    run(&w, 20000);
    CHECK(!w.launches);
    w.rotationLock = false;
    run(&w, 2000);
    CHECK(w.on == 0);
}
static void rests(void)                                          // the sensors rest in the dark (kern.wuji_orientation -2)
{
    for (int late = 1; late <= 1000 - 2 * (kPollMs + kLookMs); late += late < 200 ? 1 : 9) for (int phase = 0; phase < kPollMs; phase += 7) {
        World w[2] = {world(), world()};                         // [1]: a kernel before that. Turned in the dark: not one question then, and turned as soon as it is known after it
        uint64_t took[2];
        for (int i = 0; i < 2; ++i) {
            w[i].rests = i ? 0 : late;
            run(&w[i], 1000 + phase);
            sleeps(&w[i], true);
            w[i].reading = 0;
            run(&w[i], 20000);
            CHECK(!w[i].turns && !w[i].launches && w[i].darkLooks >= 20000 / kPollMs && (i ? w[i].lists > 20000 / kPollMs - 10 : !w[i].lists));
            sleeps(&w[i], false);
            const uint64_t lit = w[i].now;
            runToAsked(&w[i]);
            took[i] = w[i].now - lit;
            rest(&w[i]);
            CHECK(w[i].on == 0 && w[i].turns == 1);
        }
        CHECK(took[0] <= took[1] + (uint64_t)late + kPollMs + kLookMs);    // not kHoldMs more
        World v = world();                                       // only the first direction: the next one has to hold, as ever
        v.rests = late;
        sleeps(&v, true); run(&v, 3000 + phase); sleeps(&v, false); run(&v, late + kPollMs);
        v.reading = 180;
        const int looks = v.launches;
        run(&v, kHoldMs - kPollMs);
        CHECK(v.launches == looks);
        rest(&v);
        CHECK(v.on == 180 && v.turns == 1);
    }
    for (int at = 0; at < 1500; at += 5) {                       // dark in the middle of a turn: nothing asked in the dark, and right after it
        World w = world();
        w.rests = 110;
        w.reading = 0;
        run(&w, at);
        sleeps(&w, true);
        run(&w, kPollMs);
        const int lists = w.lists;
        run(&w, 20000);
        CHECK(w.lists == lists && !w.alive);
        sleeps(&w, false);
        rest(&w);
        CHECK(w.on == 0 && w.turns == 1);
    }
    for (int flat = 1000; flat <= 5000; flat += 100) {           // laid flat meanwhile: no direction for a second or more, then one: that one has to hold again
        World w = world();
        w.rests = flat;
        sleeps(&w, true); w.reading = 0; run(&w, 3000); sleeps(&w, false);
        run(&w, flat + kHoldMs - kPollMs);
        CHECK(!w.launches);
        rest(&w);
        CHECK(w.on == 0);
    }
    for (int now = 1; now < 1500; now += 7) {                    // started right after the machine: never dark, so the first direction has to hold
        World w = world();
        w.now = now;
        w.reading = 0;
        run(&w, kHoldMs - kPollMs);
        CHECK(!w.launches);
        rest(&w);
        CHECK(w.on == 0 && w.turns == 1);
    }
}
static void plain(void)
{
    for (int why = 0; why < 3; ++why) {
        World w = world();
        w.locked = why == 0;
        w.displays = why == 1 ? 2 : 1;
        w.plain = why == 2;
        w.reading = 0;
        run(&w, 5000);
        CHECK(w.on == 0 && w.turns == 1 && !w.curtains);
    }
}
static void interrupted(void)                                    // the screen locked, the display off or another plugged in at any moment of it
{
    for (int why = 0; why < 3; ++why) for (int at = 0; at < 800; at += 5) {
        World w = world();
        w.reading = 0;
        while (!w.alive) run(&w, 1);
        run(&w, at);
        if (why == 0) w.locked = true; else if (why == 1) sleeps(&w, true); else w.displays = 2;
        run(&w, kLookMs);
        CHECK(!w.came);
        run(&w, 750);
        CHECK(w.on == 0 || why == 1);                            // the next look is enough to turn without it
        run(&w, 5000);
        CHECK(!w.alive && w.f.failures == 0 && w.curtains == 1);
        if (why == 1) {sleeps(&w, false); run(&w, 5000);}
        CHECK(w.on == 0 && settled(&w) && w.turns == 1);
    }
}
static uint64_t gSeed;
static int any(int n)                                            // 0 to n - 1, the same on every host
{
    gSeed = gSeed * 6364136223846793005u + 1442695040888963407u;
    return (int)((gSeed >> 33) % (unsigned)n);
}
static void anything(void)
{
    gSeed = 154;
    for (int life = 0; life < 300; ++life) {
        World w = world();
        w.rests = life % 3 * 90;
        for (int i = 0; i < 40; ++i) {
            static const int all[] = {0, 90, 180, 270, -1, 0, 90};
            w.reading = all[any(7)];
            w.delay = 20 + any(400);
            w.server = any(8) ? kGood : 1 + any(4);
            sleeps(&w, any(8) == 0);
            w.locked = any(8) == 0;
            w.rotationLock = any(8) == 0;
            w.crash = any(16) == 0;
            w.waitError = any(8) ? 0 : EINTR;
            w.displays = any(8) ? 1 : 2;
            run(&w, any(2500));
        }
        w.server = kGood;
        sleeps(&w, false);
        w.locked = w.rotationLock = w.crash = false;
        w.displays = 1;
        run(&w, 10000);
        for (int d = 0; d < 360; d += 90) {                      // whatever it was: from here on it follows again
            w.reading = d;
            run(&w, 10000);
            CHECK(settled(&w) && (w.on == d || d == 0));    // the first may be the direction it had given up
        }
    }
}
static void covers(void)
{
    const Box start[] = {{0, 0, 1280, 800}, {0, 0, 800, 1280}, {0, 0, 1000, 1000}};
    for (int i = 0; i < 3; ++i) {
        const Box s = start[i], w = cover(s);
        const double tall = s.w;                                 // the screen's height after a quarter turn
        CHECK(w.x <= 0 && w.x + w.w >= s.w && w.y <= 0 && w.y + w.h >= s.h);
        CHECK(w.x + w.w >= s.h && w.y <= 0 && w.y + w.h >= tall);                // it stays where it was from the bottom
        const double y = w.y + tall - s.h;                       // or from the top
        CHECK(y <= 0 && y + w.h >= tall);
    }
}
static void picks(void)
{
    const Screen external = {7, 0x5EAA, 0}, builtIn = {3, 0, 1}, byVendor = {4, 0x55D8, 0};
    CHECK(pickInner((Screen[]){external, builtIn}, 2) == 3 && pickInner((Screen[]){external, byVendor}, 2) == 4);
    CHECK(pickInner((Screen[]){byVendor, builtIn}, 2) == 3 && pickInner(&external, 1) == 0 && pickInner(&external, 0) == 0);
}
static void dies(void)
{
    World w = world();                                           // nothing of it ever runs
    w.doomed = true;
    for (int i = 0; i < 9; ++i) {
        w.reading = i % 2 ? 90 : 0;
        const int launches = w.launches;
        run(&w, 5000);
        CHECK(w.on == w.reading && w.itself == i + 1 && w.launches == launches + (i == 0 || i % 3 == 1));  // 3 s late, or at once, as before there was one
    }
    w = world();
    w.plain = w.doomed = true;
    for (int i = 0; i < 7; ++i) {
        w.reading = i % 2 ? 90 : 0;
        run(&w, 5000);
        CHECK(w.on == w.reading && w.itself == i + 1 && w.launches == 1 + i / 3);
    }
    w = world();                                                 // once only: the next turn has its curtain
    w.doomed = true;
    w.reading = 0;
    run(&w, 2000);
    w.doomed = false;
    rest(&w);
    CHECK(w.on == 0 && w.itself == 1 && w.f.failures == 1);
    w.reading = 90;
    rest(&w);
    CHECK(w.on == 90 && w.itself == 1 && w.curtains == 2 && !w.f.failures && !w.f.died);
    for (int external = 0; external < 2; ++external) {           // does not even come as far as its own watchdog: it hung, so not here either
        w = world();
        w.displays = 1 + external;
        w.stopped = true;
        w.reading = 0;
        rest(&w);
        CHECK(w.on == 0 && w.launches == 2 && w.life > 4000);
        for (int d = 90; d < 360; d += 90) {w.reading = d; rest(&w); CHECK(w.on == d);}
        CHECK(!w.itself && w.launches == 5);
    }
    w = world();
    w.missing = true;
    w.reading = 0;
    run(&w, 2000);
    CHECK(w.on == 0 && w.itself == 1 && !w.launches);
    for (int code = 0; code < 256; ++code) {                     // one that does not know what it is told, or cannot be loaded
        Follow f = kNobodyYet;
        ended(&f, code << 8, 0);
        CHECK(f.died == (code > kByHand ? kDied : 0));
    }
    for (int late = 0; late < 2; ++late) {                       // killed by the system at once, or by wuji-rotated
        Follow f = kNobodyYet;
        ended(&f, SIGKILL, kStuckMs + late);
        CHECK(f.died == (late ? 0 : kDied));
    }
    w = world();                                                 // it hangs, the server does: never here, where the power key is looked at
    w.server = kStuck;
    for (int i = 0; i < 4; ++i) {w.reading = i % 2 ? 180 : 0; rest(&w);}
    CHECK(!w.itself && w.launches == 8 && w.curtains == 2);
}
static void failures(void)                                       // two curtains in a row, whatever the tries without one did
{
    World w = world();
    for (int i = 0; i < 3; ++i) {
        w.server = kStuck;
        w.reading = i % 2 ? 90 : 0;
        while (w.launches == 2 * i) run(&w, 1);
        while (w.launches == 2 * i + 1 && w.known) run(&w, 1);
        w.server = kGood;
        rest(&w);
        CHECK(w.on == w.reading && w.curtains == (i ? 2 : 1) && w.f.failures == w.curtains);
    }
}

static void paused(void)                                         // steps 4 and 5 on the tablet: whenever it is stopped, before or after it has asked
{
    for (int at = 160; at < 420; ++at) {
        World w = world();
        for (int step = 0; step < 3; ++step) {
            const int launches = w.launches;
            w.reading = step % 2 ? 90 : 0;
            while (w.launches == launches) run(&w, 1);
            run(&w, at);
            CHECK(w.came || step == 2);
            if (step < 2) {
                w.stopped = true;
                run(&w, step ? 4400 : 2000);
                w.stopped = false;                               // goes on: its alarm is long due
                if (!step) run(&w, 1);
                CHECK(!w.alive);
            }
            rest(&w);
            CHECK(w.on == w.reading && !w.itself && w.f.failures == (step ? 2 : 1) && w.curtains == (step ? 2 : 1));
        }
    }
}

// ---- the same life with this version and with the one in daily use: whatever that one comes to, this one ends up right
#define BOTH(...) for (World *p = w; p < w + 2; ++p) {__VA_ARGS__;}
static void both(World *w)
{
    w[0] = w[1] = world();
    w[1].daily = true;
}
static bool right(World *w)
{
    BOTH(rest(p));
    CHECK(w[0].want == w[1].want);
    return w[0].on == w[0].want;
}
static void handThenBack(void)                                   // chosen by hand, turned away and back: it lapses
{
    for (int ms = 801; ms <= 1100; ++ms) {
        World w[2];
        both(w);
        BOTH(run(p, 3000); byHand(p, 180); run(p, 15000); p->reading = 0; run(p, ms); p->reading = 90);
        CHECK(right(w) && w[0].on == 90 && w[1].on == 90);
    }
}
static void handMeanwhile(void)                                  // chosen by hand while it closes: it stays
{
    for (int at = 0; at <= 125; at += 5) {
        World w[2];
        both(w);
        w[0].reading = w[1].reading = 0;
        runToWindow(&w[0]);
        run(&w[0], at);
        run(&w[1], w[0].now - w[1].now);
        BOTH(byHand(p, 180));
        CHECK(right(w) && w[0].on == 180 && !w[0].turns);
    }
}
static void pluggedInWhileDeaf(void)
{
    for (int at = kHoldMs + 200; at < kHoldMs + 1500; ++at) for (int deaf = kHoldMs + 1503; deaf < kHoldMs + 3503; deaf += 500) {
        World w[2];
        both(w);
        BOTH(p->reading = 0; p->deafUntil = p->now + deaf; run(p, at); p->displays = 2);
        CHECK(right(w) && w[0].on == 0 && w[1].on == 0 && w[0].turns == 2 && w[0].curtains <= 1);
    }
}
static void plainWaits(void)                                     // up to a second for the display to arrive
{
    for (int delay = 0; delay <= 3300; delay += 10) {
        World w[2];
        both(w);
        BOTH(p->plain = true; p->delay = delay; p->reading = 0);
        CHECK(right(w) && w[0].on == 0 && w[0].turns == 1 && w[0].launches == 1 && w[0].life <= 1200);
    }
    World w = world();                                           // in time for what comes next: no 3 s
    w.plain = true;
    w.delay = 900;
    w.reading = 0;
    run(&w, 2100);
    CHECK(settled(&w));
}
static void lockedAndChosen(void)                                // the rotation locked just before the turn, a direction chosen, and unlocked
{
    for (int at = 0; at < 1500; at += 10) {
        World w[2];
        both(w);
        BOTH(p->reading = 0; run(p, 700 + at); p->rotationLock = true; run(p, 5000); byHand(p, 180); run(p, 5000); p->rotationLock = false);
        CHECK(right(w));
    }
}
static void lostForGood(void)                                    // no reading from some moment on
{
    for (int at = 0; at < 1500; at += 10) {
        World w[2];
        both(w);
        BOTH(p->reading = 0; run(p, at); p->reading = -1);
        CHECK(right(w));
    }
}
static void darkBeforePlain(void)                                // the display off before the request goes out: not until it is on
{
    for (int at = 0; at < 150; at += 10) {
        World w = world();
        w.displays = 2;
        w.reading = 0;
        while (!w.alive) run(&w, 1);
        run(&w, at);
        sleeps(&w, true);
        run(&w, 20000);
        CHECK(!w.turns);
        sleeps(&w, false);
        rest(&w);
        CHECK(w.on == 0 && w.turns == 1);
    }
}
static void misread(void)                                        // another display plugged in, and one look finds ours where it is not yet
{
    for (int delay = 905; delay <= 1054; ++delay) for (int wrong = 0; wrong < 2; ++wrong) {
        World w[2];
        both(w);
        BOTH(p->reading = 0; p->delay = delay; run(p, 1100); p->displays = 2; p->misread = wrong; run(p, 100); p->reading = 180);
        CHECK(right(w) && w[0].on == 180 && w[1].on == 180);
    }
    for (int delay = 1060; delay < 1190; ++delay) {              // two wrong looks, but not in a row
        World w = world();
        w.plain = true;
        w.delay = delay;
        w.reading = 0;
        run(&w, 1100);
        w.misread = 1;
        run(&w, 100);
        w.reading = 180;
        run(&w, 400);
        w.misread = 1;
        rest(&w);
        CHECK(w.on == 180);
    }
    for (int back = 0; back < 2; ++back) {                       // and back where it was: nobody has chosen that
        World w = world();
        w.server = kDeaf;
        w.reading = 0;
        runToAsked(&w);
        w.misread = 1;
        run(&w, 2 * kPollMs);
        w.server = kGood;
        if (back) w.reading = 270;
        rest(&w);
        CHECK(w.on == w.reading);
    }
}
static void lives(void)
{
    enum {kLives = 20000};
    int wrong = 0, darkLooks[2] = {0}, asked[2] = {0};
    gSeed = 161;
    for (int life = 0; life < kLives; ++life) {
        World w[2];
        both(w);
        w[0].rests = life % 2 * (1 + life % 200);
        const int trouble = any(8);                          // one kind in each life
        const int launch = 20 + any(500), delay = trouble == 1 ? 500 + any(2500) : 20 + any(400), phase = any(kPollMs);
        BOTH(p->launch = launch; p->delay = delay; p->plain = trouble == 2; p->doomed = trouble == 3; p->crash = trouble == 5; run(p, 1000 + phase));
        for (int i = 4 + any(12); i--;) {
            const int longest = (int[]){150, 600, 1500, 6000}[any(4)], ms = any(longest);
            BOTH(run(p, ms));
            int to = any(4) * 90;
            switch (any(8)) {
            case 0: case 1: case 2: BOTH(p->reading = to); break;
            case 3:                                          // nobody chooses the direction there is, nor within 0.6 s of a turn or 1 s of the last choice
                    // shortcut: nor the direction before last while a request for it may still come: it is taken for that one
                    while (to == w[0].on || to == w[1].on || (w[0].f.fresh && to == w[0].f.asked)) to = (to + 90) % 360;
                    if (w[0].asleep || w[0].now < w[0].choice || w[1].now < w[1].choice) break;
                    BOTH(byHand(p, to); p->choice = p->now + 1000);
                    break;
            case 4: BOTH(p->displays = 3 - p->displays); break;
            case 5: BOTH(sleeps(p, !p->asleep); if (life % 2) run(p, 1000 + kPollMs)); break;     // the first direction within that second is taken at once: here it is one that stays
            case 6: if (to < 180) BOTH(p->rotationLock = !p->rotationLock) else BOTH(p->locked = !p->locked); break;
            default:
                if (trouble == 6 && w[0].life < kStuckMs) {BOTH(p->stopped = true); break;}      // once
                if (trouble != 4 || w[0].deafUntil) {BOTH(p->reading = -1); break;}
                const int deaf = any(kSettleMs);                 // once, and shorter than from one request to the next, or it could swallow both
                BOTH(p->deafUntil = p->now + deaf);
            }
        }
        const int to = any(4) * 90, end = any(2);
        BOTH(sleeps(p, false); p->rotationLock = p->locked = false; if (end) p->reading = to);
        const bool good = right(w);
        wrong += w[1].on != w[1].want;
        darkLooks[life % 2] += w[0].darkLooks;
        asked[life % 2] += w[0].darkLists;
        if (!good) printf("life %d, trouble %d: at %d, the daily version at %d, wanted %d\n", life, trouble, w[0].on, w[1].on, w[0].want);
        CHECK(good);
    }
    CHECK(darkLooks[0] && darkLooks[1] && asked[0] && !asked[1]);
    printf("ok  in the dark: %d looks and %d questions with a kernel before the sensors' rest, %d and %d with one since\n", darkLooks[0], asked[0], darkLooks[1], asked[1]);
    printf("ok  %d random lives, the display right in the end every time; with the version in daily use wrong %d times\n", kLives, wrong);
}
static void powerKey(void)
{
    const int back = 1 << 30;
    CHECK(!asksDark(-1, 0) && !asksDark(-1, 7) && !asksDark(-1, -1) && !asksDark(7, -1));      // the first look, and a kernel without it
    CHECK(!asksDark(0, 0) && !asksDark(7, 7) && asksDark(0, 1) && asksDark(1, 2) && asksDark(1, 3));   // each press, as the kernels before had it
    CHECK(!asksDark(1, 1 | back) && !asksDark(0, 1 | back) && !asksDark(1 | back, 1 | back) && asksDark(1 | back, 2));   // taken back, seen before or not; the next one counts
    puts("ok  the power key");
}
int main(void)
{
    powerKey();
    turned(); readings(); lockedMeanwhile(); turnedBackMeanwhile(); byHandMeanwhile(); slow(); crashed(); deaf(); lostReading(); stuck(); waitFails();
    stalled(); dark(); rests(); plain(); interrupted(); covers(); picks(); dies(); failures(); paused(); darkBeforePlain(); anything();
    puts("ok  turned, readings, locked, turned back or by hand meanwhile, slow, crashed, deaf, a lost reading, stuck, waitpid fails, stalled, dark, the sensors at rest in it, plain, interrupted, cover, own display, dies, failures, paused, dark before a plain turn, anything");
    handThenBack(); handMeanwhile(); pluggedInWhileDeaf(); plainWaits(); lockedAndChosen(); lostForGood(); misread();
    puts("ok  right in the end, next to the version in daily use: by hand then back, by hand meanwhile, another display while the server is deaf, waits without a window, locked and chosen, no more readings, misread");
    lives();
    return 0;
}
