// SPDX-License-Identifier: BSD-2-Clause-Patent
// scroll-probe's decisions, without any device: which fingers are down, whether the asked-for sequence came, where the touch screen's
// corners are, what a wheel report is and what macOS should make of it. Tested on any host by probe_test.c.
#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// ---- One digitizer event of the HID system. Field numbers from macOS 27.3's HID.framework (-[HIDEvent digitizer...], 0x1c46f409c on);
// the finger type from IOHIDEventService.h:480-485; the cancel bit from memory, this tablet's driver never sets it.
enum {kDigitizerEvent = 11, kDigX = 0xB0000, kDigY, kDigType = 0xB0004, kDigIndex, kDigMask = 0xB0007, kDigTouch = 0xB0009,
      kDigCollection = 0xB0016, kDigCancel = 0x80, kDigFinger = 2};
typedef struct {uint32_t id; bool touch; double x, y;} Leaf;
enum {kFingers = 10};
typedef struct {Leaf leaf[2 * kFingers]; int n; bool cancel;} Frame;

// The event of a report is a collection: it says finger, touch and centroid as well and is no finger. Those are its digitizer children
// without digitizer children of their own. Every child's Identity may be 2; the contact's number is Index.
static void frameAdd(Frame *f, IOHIDEventRef e, int depth)
{
    if (!e || depth > 4 || IOHIDEventGetType(e) != kDigitizerEvent) return;
    if (IOHIDEventGetIntegerValue(e, kDigMask) & kDigCancel) f->cancel = true;
    const CFArrayRef children = IOHIDEventGetChildren(e);
    bool branch = IOHIDEventGetIntegerValue(e, kDigCollection) != 0;
    for (CFIndex i = 0, n = children ? CFArrayGetCount(children) : 0; i < n; ++i) {
        const IOHIDEventRef child = (IOHIDEventRef)CFArrayGetValueAtIndex(children, i);
        if (IOHIDEventGetType(child) != kDigitizerEvent) continue;
        branch = true;
        frameAdd(f, child, depth + 1);
    }
    if (branch || IOHIDEventGetIntegerValue(e, kDigType) != kDigFinger || f->n == 2 * kFingers) return;
    f->leaf[f->n++] = (Leaf){(uint32_t)IOHIDEventGetIntegerValue(e, kDigIndex), IOHIDEventGetIntegerValue(e, kDigTouch) != 0,
                             IOHIDEventGetFloatValue(e, kDigX), IOHIDEventGetFloatValue(e, kDigY)};
}

// ---- The fingers down, in the order they landed. x and y go from 0 to 1 on the panel.
typedef struct {Leaf f[kFingers]; int n, missing, jumps;} Hands;    // missing: down, but not in a report; jumps: a number that moved to another finger

static int handsFind(const Hands *h, uint32_t id)
{
    for (int i = 0; i < h->n; ++i) if (h->f[i].id == id) return i;
    return -1;
}
static void handsFrame(Hands *h, const Frame *f)
{
    if (f->cancel) {h->n = 0; return;}
    for (int i = 0; i < h->n; ++i) {
        bool there = false;
        for (int k = 0; k < f->n; ++k) there |= f->leaf[k].id == h->f[i].id;
        h->missing += !there;
    }
    for (int k = 0; k < f->n; ++k) {
        const Leaf *const l = &f->leaf[k];
        const int i = handsFind(h, l->id);
        if (i >= 0 && hypot(l->x - h->f[i].x, l->y - h->f[i].y) > .15) ++h->jumps;      // of the panel, between two reports
        if (l->touch && i >= 0) h->f[i] = *l;
        else if (l->touch && h->n < kFingers) h->f[h->n++] = *l;
        else if (!l->touch && i >= 0) memmove(&h->f[i], &h->f[i + 1], (size_t)(--h->n - i) * sizeof *h->f);
    }
}

// ---- What the user is asked to do in probe A. A wrong start only has to be begun again: every finger up, then once more.
typedef enum {kFirstUpFirst, kSecondUpFirst, kEachInTurn, kThree} Kind;
typedef struct {Kind kind; int stage; uint32_t id[2]; double x[2], y[2]; bool moved[2]; uint64_t second; int late;} Step;
enum {kWrong = -1};

static bool stepFrame(Step *s, const Hands *h, uint64_t ms)         // true once, when all of it has been seen
{
    const int n = h->n;
    if (n == 0) {
        const bool done = s->kind == kThree ? s->stage == 3 : s->kind == kEachInTurn ? s->stage == 2 && s->moved[0] && s->moved[1] : s->stage == 3;
        s->stage = 0;
        s->moved[0] = s->moved[1] = false;
        return done;
    }
    if (s->stage == kWrong) return false;
    if (s->kind == kThree) {                                        // 1, 2, 3 in any speed; late: ms from the second finger to the third
        if (n > 3) s->stage = kWrong;
        if (n == 2 && s->stage < 2) {s->stage = 2; s->second = ms;}
        if (n == 3 && s->stage < 3) {if (s->stage == 2 && (int)(ms - s->second) > s->late) s->late = (int)(ms - s->second); s->stage = 3;}
        return false;
    }
    if (n > 2) {s->stage = kWrong; return false;}
    switch (s->stage) {
    case 0:
        s->stage = n == 1 ? 1 : kWrong;                             // one after the other, or which was first?
        s->id[0] = h->f[0].id;
        break;
    case 1:
        if (h->f[0].id != s->id[0]) s->stage = kWrong;
        else if (n == 2) {
            s->stage = 2;
            s->id[1] = h->f[1].id;
            for (int i = 0; i < 2; ++i) {s->x[i] = h->f[i].x; s->y[i] = h->f[i].y;}
        }
        break;
    case 2: {
        const int a = handsFind(h, s->id[0]), b = handsFind(h, s->id[1]);
        if (n == 1) {
            const int stays = s->kind == kFirstUpFirst ? b : a;
            if (s->kind != kEachInTurn) s->stage = stays == 0 ? 3 : kWrong;
            break;
        }
        if (a < 0 || b < 0) {s->stage = kWrong; break;}
        const int at[2] = {a, b};
        double way[2];
        for (int i = 0; i < 2; ++i) way[i] = hypot(h->f[at[i]].x - s->x[i], h->f[at[i]].y - s->y[i]);
        for (int i = 0; i < 2; ++i) if (way[i] > .12 && way[!i] < .04) s->moved[i] = true;     // a hand's breadth, the other one held
        if ((way[0] > .12 || way[1] > .12) || (way[0] > .04 && way[1] > .04))
            for (int i = 0; i < 2; ++i) {s->x[i] = h->f[at[i]].x; s->y[i] = h->f[at[i]].y;}
        break;
    }
    case 3:
        if (n != 1 || h->f[0].id != s->id[s->kind == kFirstUpFirst]) s->stage = kWrong;
    }
    return false;
}

// ---- How the panel lies under the desktop: one of eight ways, found from taps, by where macOS itself put the click.
typedef struct {int taps, hits[8];} Fit;
static void mapPoint(int way, double x, double y, double *u, double *v)     // panel to desktop, both 0 to 1 from the top left
{
    *u = way & 4 ? y : x;
    *v = way & 4 ? x : y;
    if (way & 1) *u = 1 - *u;
    if (way & 2) *v = 1 - *v;
}
static void fitAdd(Fit *f, double x, double y, double u, double v, double w, double h)      // u, v: the click; w, h: the desktop in points
{
    ++f->taps;
    for (int way = 0; way < 8; ++way) {
        double a, b;
        mapPoint(way, x, y, &a, &b);
        f->hits[way] += fabs(a - u) * w <= 6 && fabs(b - v) * h <= 6;
    }
}
static int fitWay(const Fit *f)                                     // the only one that fits every tap, or -1
{
    int way = -1;
    for (int i = 0; i < 8; ++i) if (f->taps >= 4 && f->hits[i] == f->taps) {if (way >= 0) return -1; way = i;}
    return way;
}

// ---- The wheel: a mouse without buttons or movement. Report 1: Wheel, then AC Pan, 16 bit each, relative.
static const uint8_t kWheelDescriptor[] = {
    0x05, 0x01, 0x09, 0x02, 0xa1, 0x01, 0x85, 0x01,                             // Generic Desktop / Mouse, Application, report 1
    0x09, 0x38, 0x16, 0x01, 0x80, 0x26, 0xff, 0x7f, 0x75, 0x10, 0x95, 0x01, 0x81, 0x06,
    0x05, 0x0c, 0x0a, 0x38, 0x02, 0x81, 0x06, 0xc0,                             // Consumer / AC Pan
};
enum {kGain = 1536, kReport = 5};                                               // model/scroll_model.py: 100 counts, 2.5 lines
static void wheelReport(uint8_t r[kReport], int vertical, int horizontal)
{
    const uint16_t v = (uint16_t)(int16_t)vertical, h = (uint16_t)(int16_t)horizontal;
    r[0] = 1; r[1] = (uint8_t)v; r[2] = (uint8_t)(v >> 8); r[3] = (uint8_t)h; r[4] = (uint8_t)(h >> 8);
}
static bool linesFit(double got, double want) {return fabs(got - want) <= fmax(fabs(want) * .05, .05);}

// ---- A scroll for probe C, just enough to follow two fingers and coast. shortcut: no test for pinch, drag or late finger; the product
// takes those from model/scroll_model.py.
typedef struct {int n; uint64_t t[16]; double y[16];} Speed;                    // points, ms
static void speedAdd(Speed *s, uint64_t t, double y)
{
    if (s->n == 16) {memmove(s->t, s->t + 1, 15 * sizeof *s->t); memmove(s->y, s->y + 1, 15 * sizeof *s->y); --s->n;}
    s->t[s->n] = t; s->y[s->n++] = y;
}
static double speedAt(const Speed *s, uint64_t t)                               // points a second over the last 80 ms
{
    int i = 0;
    while (i < s->n && s->t[i] + 80 < t) ++i;
    return s->n - i < 2 || s->t[s->n - 1] == s->t[i] ? 0 : (s->y[s->n - 1] - s->y[i]) * 1000 / (double)(s->t[s->n - 1] - s->t[i]);
}
static double coasted(double speed, double seconds) {return speed * .325 * (1 - exp(-seconds / .325));}
