// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host tests of probe_logic.h with made-up events; no device.
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
typedef long CFIndex;
typedef const struct Ev *IOHIDEventRef;
typedef const struct Arr *CFArrayRef;
struct Arr {CFIndex n; const struct Ev *v[24];};
struct Ev {uint32_t type; int64_t kind, index, identity, mask, touch, collection; double x, y; const struct Arr *children;};
static uint32_t IOHIDEventGetType(IOHIDEventRef e) {return e->type;}
static CFArrayRef IOHIDEventGetChildren(IOHIDEventRef e) {return e->children;}
static CFIndex CFArrayGetCount(CFArrayRef a) {return a->n;}
static const void *CFArrayGetValueAtIndex(CFArrayRef a, CFIndex i) {return a->v[i];}
static int64_t IOHIDEventGetIntegerValue(IOHIDEventRef e, uint32_t field)
{
    switch (field) {
    case 0xB0004: return e->kind;
    case 0xB0005: return e->index;
    case 0xB0006: return e->identity;
    case 0xB0007: return e->mask;
    case 0xB0009: return e->touch;
    case 0xB0016: return e->collection;
    }
    abort();
}
static double IOHIDEventGetFloatValue(IOHIDEventRef e, uint32_t field) {return field == 0xB0000 ? e->x : e->y;}
#include "probe_logic.h"
#define CHECK(x) do if (!(x)) {printf("FAIL %s:%d %s\n", __func__, __LINE__, #x); exit(1);} while (0)

typedef struct {int id; bool touch; double x, y;} T;
static Frame report(int n, const T *t)                  // as IOHIDEventDriver.cpp:3700-3775 makes it: ten slots, the empty ones are hands
{
    static struct Ev ev[24], top, scan;
    static struct Arr all;
    all.n = 0;
    top = (struct Ev){.type = 11, .kind = 2, .identity = 2, .collection = 1, .children = &all};
    for (int i = 0; i < 10; ++i) {
        const bool used = i < n;
        ev[i] = (struct Ev){.type = 11, .kind = used ? 2 : 3, .index = used ? t[i].id : 0, .identity = 2, .touch = used && t[i].touch,
                            .x = used ? t[i].x : 0, .y = used ? t[i].y : 0};
        top.touch |= ev[i].touch;
        all.v[all.n++] = &ev[i];
    }
    scan = (struct Ev){.type = 1};
    all.v[all.n++] = &scan;
    Frame f = {0};
    frameAdd(&f, &top, 0);
    return f;
}
static Hands h;
static uint64_t now;
static bool go(Step *s, int n, const T *t) {const Frame f = report(n, t); handsFrame(&h, &f); now += 8; return stepFrame(s, &h, now);}
#define GO(s, ...) go(s, (int)(sizeof((T []){__VA_ARGS__}) / sizeof(T)), (T []){__VA_ARGS__})
#define A(X, Y) {1, true, X, Y}
#define B(X, Y) {2, true, X, Y}
#define UP(I, X, Y) {I, false, X, Y}

static void events(void)
{
    Frame f = report(2, (T []){A(.1, .2), B(.8, .9)});
    CHECK(f.n == 2 && f.leaf[0].id == 1 && f.leaf[1].id == 2 && f.leaf[1].x == .8 && !f.cancel);      // not the collection, no empty slot
    f = report(0, NULL);
    CHECK(f.n == 0);
    const struct Ev key = {.type = 3}, alone = {.type = 11, .kind = 2, .index = 4, .touch = 1}, none = {.type = 11, .kind = 2, .touch = 1, .collection = 1};
    f = (Frame){0}; frameAdd(&f, &key, 0); CHECK(f.n == 0);
    f = (Frame){0}; frameAdd(&f, &none, 0); CHECK(f.n == 0);
    f = (Frame){0}; frameAdd(&f, &alone, 0); CHECK(f.n == 1 && f.leaf[0].id == 4);                     // a driver without collections
}
static void hands(void)
{
    Step s = {.kind = kThree};
    h = (Hands){0};
    GO(&s, A(.1, .1), B(.2, .1), {3, true, .3, .1});
    CHECK(h.n == 3);
    GO(&s, B(.2, .1), {3, true, .3, .1}, UP(1, .1, .1));                                               // the driver packs its slots after a lift
    CHECK(h.n == 2 && h.f[0].id == 2 && h.f[1].id == 3 && !h.jumps && !h.missing);
    GO(&s, {3, true, .3, .1});
    CHECK(h.missing == 1 && h.n == 2);
    GO(&s, {3, true, .2, .1}, B(.9, .1));
    CHECK(h.jumps == 1);
    const Frame c = {.cancel = true};
    handsFrame(&h, &c);
    CHECK(h.n == 0);
}
static void sequences(void)
{
    for (int second = 0; second < 2; ++second) {
        Step s = {.kind = second ? kSecondUpFirst : kFirstUpFirst}, other = {.kind = second ? kFirstUpFirst : kSecondUpFirst};
        h = (Hands){0};
        for (int k = 0; k < 2; ++k) {
            Step *const w = k ? &s : &other;
            CHECK(!GO(w, A(.1, .1)) && !GO(w, A(.1, .1), B(.5, .5)) && !GO(w, A(.1, .1), B(.5, .5)));
            if (second) CHECK(!GO(w, A(.1, .1), UP(2, .5, .5)) && !GO(w, A(.1, .1)));
            else CHECK(!GO(w, B(.5, .5), UP(1, .1, .1)) && !GO(w, B(.5, .5)));
            CHECK((second ? GO(w, UP(1, .1, .1)) : GO(w, UP(2, .5, .5))) == (k == 1));                 // the wrong order does not pass
        }
        CHECK(!GO(&s, A(.1, .1), B(.5, .5)) && !GO(&s, B(.5, .5), UP(1, .1, .1)) && !GO(&s, UP(2, .5, .5)));    // both at once
        CHECK(!GO(&s, A(.1, .1)) && !GO(&s, A(.1, .1), B(.5, .5)) && !GO(&s, UP(1, .1, .1), UP(2, .5, .5)));    // up at once
    }
    Step s = {.kind = kFirstUpFirst};                                                                  // two numbers that change places
    h = (Hands){0};
    GO(&s, A(.1, .1)); GO(&s, A(.1, .1), B(.5, .5)); GO(&s, {3, true, .5, .5}, UP(1, .1, .1), UP(2, .5, .5));
    CHECK(!GO(&s, UP(3, .5, .5)));
}
static void inTurn(void)
{
    Step s = {.kind = kEachInTurn};
    h = (Hands){0};
    GO(&s, A(.2, .2)); GO(&s, A(.2, .2), B(.6, .2));
    for (int k = 1; k <= 10; ++k) GO(&s, A(.2, .2), B(.6, .2 + .02 * k));
    CHECK(!s.moved[0] && s.moved[1]);
    CHECK(!GO(&s, UP(1, .2, .2), UP(2, .6, .4)));                                                      // only one of the two
    GO(&s, A(.2, .2)); GO(&s, A(.2, .2), B(.6, .2));
    for (int k = 1; k <= 10; ++k) GO(&s, A(.2, .2 + .02 * k), B(.6, .2 + .02 * k));                    // together does not count
    GO(&s, A(.2, .54), B(.6, .54)); GO(&s, A(.2, .4), B(.6, .4));                                      // nor in one leap
    CHECK(!s.moved[0] && !s.moved[1]);
    for (int k = 1; k <= 10; ++k) GO(&s, A(.2, .4), B(.6, .4 + .02 * k));
    for (int k = 1; k <= 10; ++k) GO(&s, A(.2, .4 + .02 * k), B(.6, .6));
    CHECK(!GO(&s, B(.6, .6), UP(1, .2, .6)) && GO(&s, UP(2, .6, .6)));
}
static void three(void)
{
    Step s = {.kind = kThree};
    h = (Hands){0};
    CHECK(!GO(&s, A(.1, .5)) && !GO(&s, A(.1, .5), B(.2, .5)) && !GO(&s, UP(1, .1, .5), UP(2, .2, .5)));                 // two are not three
    GO(&s, A(.1, .5)); GO(&s, A(.1, .5), B(.2, .5));
    for (int k = 0; k < 4; ++k) GO(&s, A(.1, .5), B(.2, .5));
    GO(&s, A(.1, .5), B(.2, .5), {3, true, .3, .5});
    CHECK(s.late == 40);
    CHECK(!GO(&s, A(.1, .5), UP(2, .2, .5), UP(3, .3, .5)) && GO(&s, UP(1, .1, .5)));
}
static void maps(void)
{
    const double taps[][2] = {{.25, .3}, {.25, .7}, {.75, .3}, {.75, .7}, {.5, .62}};
    for (int way = 0; way < 8; ++way) {
        Fit f = {0};
        for (int i = 0; i < 5; ++i) {
            double u, v;
            mapPoint(way, taps[i][0], taps[i][1], &u, &v);
            fitAdd(&f, taps[i][0], taps[i][1], u + .001, v, 1280, 800);
        }
        CHECK(fitWay(&f) == way);
        fitAdd(&f, .5, .5, .6, .5, 1280, 800);
        CHECK(fitWay(&f) == -1);
    }
    Fit same = {0};
    for (int i = 0; i < 5; ++i) fitAdd(&same, .5, .5, .5, .5, 1280, 800);                              // one place fits all: shows nothing
    CHECK(fitWay(&same) == -1);
}
static void wheel(void)
{
    uint32_t size = 0, count = 0, bits = 0;                                                            // the descriptor describes the report
    int open = 0;
    for (size_t i = 0; i < sizeof kWheelDescriptor;) {
        const uint8_t head = kWheelDescriptor[i];
        const int n = (head & 3) == 3 ? 4 : head & 3;
        uint32_t value = 0;
        for (int k = 0; k < n; ++k) value |= (uint32_t)kWheelDescriptor[i + 1 + (size_t)k] << 8 * k;
        i += 1 + (size_t)n;
        CHECK(i <= sizeof kWheelDescriptor);
        switch (head & 0xfc) {
        case 0x74: size = value; break;
        case 0x94: count = value; break;
        case 0x80: CHECK(value == 6); bits += size * count; break;
        case 0xa0: ++open; break;
        case 0xc0: --open; break;
        }
    }
    CHECK(open == 0 && 1 + bits / 8 == kReport && bits % 8 == 0);
    uint8_t r[kReport];
    wheelReport(r, -1, 300);
    CHECK(!memcmp(r, (uint8_t []){1, 0xff, 0xff, 0x2c, 0x01}, kReport));
    CHECK(fabs(100 * (kGain / 65536.) * (67 / 9.) * (96 / 67.) * (0x199a / 65536.) - 2.5) < .001);
    CHECK(linesFit(2.4, 2.5) && !linesFit(3.58, 2.5) && !linesFit(0, 2.5) && linesFit(.02, 0) && !linesFit(-2.5, 2.5));
    Speed s = {0};
    for (uint64_t t = 0; t < 400; t += 8) speedAdd(&s, t, (double)t);
    CHECK(fabs(speedAt(&s, 392) - 1000) < 1e-6 && speedAt(&s, 500) == 0 && fabs(coasted(1000, 9) - 325) < 1);
}
int main(void)
{
    events(); hands(); sequences(); inTurn(); three(); maps(); wheel();
    puts("PASS: probe_logic");
}
