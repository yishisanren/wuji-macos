// SPDX-License-Identifier: BSD-2-Clause-Patent
// What wuji-alsd decides, with nothing of the system in it: when to read the sensor, when to make a service, send to it and give it up.
// Times are milliseconds of a clock that only goes forward. alsd_test.c tests it on any host.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum {
    kPollMs = 300,
    kNoSensorMs = 5000,
    kOpenMs = 10000,        // what the HID system gets to open a new service
    kSteadyMs = 60000,      // a service lost this long after the first value it took: the waits below start from the beginning
    kFirstRetryMs = 1000,   // then 10 s, 20 s, 40 s ... 10 min
    kRetryMs = 10000,
    kRetryMaxMs = 600000,
    kResendMs = 1000,       // after a refused value, then 2 s, 4 s ...: a hiccup is over by the first,
    kRefusals = 6,          // and a service that refused this many in a row, over half a minute, is dead: a new one, by the waits above
    kLogLines = 50,         // about each topic, enough for a day of testing; after that no more than one
    kLogMs = 3600000,       // in this time, whatever flaps
};
typedef enum {AlsNone, AlsWaiting, AlsOpen} AlsState;
typedef enum {AlsRead, AlsCreate, AlsDrop, AlsSend} AlsAction;
typedef struct {
    bool valid;             // lux has been read, it stays the answer when the sensor goes quiet
    uint32_t lux;
    bool unwanted;          // the last report interval asked for was 0 (display off): no reading and no sending, whichever service it was
    AlsState state;
    uintptr_t service;      // which service the state is about; notices from any other are late ones
    bool sent;              // sentLux was accepted by this service
    uint32_t sentLux;
    unsigned refused, losses;       // in a row
    uint64_t readAt, retryAt, sendAt, openedBy, takenAt;    // takenAt: the first value this service accepted, 0: none
} Als;

// kern.wuji_lux: "milli-lux samples". No sample yet is no reading, 0 lux after a sample is one.
static inline bool alsParse(const char *text, uint32_t *lux)
{
    int milli, samples;
    if (sscanf(text, "%d %d", &milli, &samples) != 2 || !samples) return false;
    *lux = milli <= 0 ? 0 : ((uint32_t)milli + 500) / 1000;
    return true;
}
// The next thing to do, and when. Asked again after each one and after each notice; UINT64_MAX: nothing until the system says something.
static inline AlsAction alsNext(const Als *a, uint64_t *at)
{
    AlsAction what = AlsRead;
    uint64_t t = UINT64_MAX;
    *at = a->unwanted ? UINT64_MAX : a->readAt;
    switch (a->state) {
    case AlsNone:
        what = AlsCreate;
        if (a->valid) t = a->retryAt;
        break;
    case AlsWaiting:
        what = AlsDrop;
        t = a->openedBy;
        break;
    case AlsOpen:
        what = a->refused < kRefusals ? AlsSend : AlsDrop;
        if (what == AlsDrop) t = 0;
        else if (!a->unwanted && (!a->sent || a->lux != a->sentLux)) t = a->sendAt;
    }
    if (t >= *at) return AlsRead;       // the reading first, so that the newest value goes out
    *at = t;
    return what;
}
static inline void alsRead(Als *a, bool ok, uint32_t lux, uint64_t now)     // ok false: no reading
{
    if (ok) {
        a->valid = true;
        a->lux = lux;
    }
    a->readAt = now + (ok ? kPollMs : kNoSensorMs);
}
static inline void alsLost(Als *a, uint64_t now)
{
    if (a->takenAt && now - a->takenAt >= kSteadyMs) a->losses = 0;
    uint64_t wait = a->losses ? (uint64_t)kRetryMs << (a->losses - 1) : kFirstRetryMs;
    if (wait > kRetryMaxMs) wait = kRetryMaxMs;
    if (a->losses < 8) ++a->losses;
    a->readAt = a->retryAt = a->sendAt = now + wait;    // nobody to read for until then
    a->state = AlsNone;
    a->service = a->takenAt = 0;
    a->refused = 0;
    a->sent = false;                            // the next service has been told nothing
}
static inline void alsCreated(Als *a, uintptr_t service, uint64_t now)
{
    if (!service) {alsLost(a, now); return;}
    a->service = service;
    a->state = AlsWaiting;
    a->openedBy = now + kOpenMs;
}
static inline void alsSent(Als *a, bool ok, uint64_t now)
{
    a->sent = ok;
    a->sentLux = a->lux;
    if (!ok) {
        a->sendAt = now + ((uint64_t)kResendMs << a->refused++);
        return;
    }
    a->refused = 0;
    if (!a->takenAt) a->takenAt = now;
}
// The service was opened, or closed (also: never made). True when it was news.
static inline bool alsNotified(Als *a, uintptr_t service, bool opened, uint64_t now)
{
    if (!service || service != a->service || (opened && a->state != AlsWaiting)) return false;
    if (!opened) {alsLost(a, now); return true;}
    a->state = AlsOpen;
    return true;
}
// A report interval was set. True when it was news. Wanted again: a new reading, not from inside the call, and that value goes out even if it
// is the old one.
static inline bool alsWanted(Als *a, uintptr_t service, bool wanted, uint64_t now)
{
    if (service != a->service || wanted == !a->unwanted) return false;
    a->unwanted = !wanted;
    a->sent = false;
    a->readAt = now + kPollMs;
    if (a->sendAt < a->readAt) a->sendAt = a->readAt;
    return true;
}
// Whether to write a line about a topic: not what was written last, and not without end.
typedef struct {char last[100]; unsigned lines; uint64_t at;} AlsLog;
static inline bool alsSay(AlsLog *l, const char *text, uint64_t now)
{
    if (!strncmp(l->last, text, sizeof l->last - 1) || (l->lines >= kLogLines && now - l->at < kLogMs)) return false;
    snprintf(l->last, sizeof l->last, "%s", text);
    ++l->lines;
    l->at = now;
    return true;
}
