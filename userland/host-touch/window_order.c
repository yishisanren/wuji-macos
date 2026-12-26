/* The Swift monitor receives a window notification after hasFocus(A) sampled
 * true and before that reply reaches the main thread. PID 7 owns A and B. */
#include "WujiAutoKeyboard.h"
#include <assert.h>
#include <stdio.h>
static WujiAuto retap(void) {
    WujiAuto a = {.shown = WujiByTap, .holder = 7};
    assert(WujiAutoFinger(&a, true, 1, 2.000) == WujiAim);
    assert(WujiAutoAimed(&a, a.number, 7, false, 2.015) == WujiNothing);
    assert(WujiAutoFinger(&a, false, 0, 2.060) == WujiLook);
    return a;
}
int main(void) {
    WujiAuto a = retap();
    const uint32_t n = a.number;
    /* 2.140: look; 2.152: hasFocus(A) true; 2.155: heard(A destroyed). */
    const WujiStep close = WujiAutoFocus(&a, WujiFocusMoved, false);
    const bool still_current = a.number == n && a.tap == WujiLifted;
    const WujiStep after = WujiAutoLooked(&a, n, true, false, 2.160);
    printf("A closed after focus sampled, same PID: hide=%d still_current=%d reopens=%d (want 1 0 0)\n",
           close == WujiHide, still_current, after == WujiShow);
    WujiAuto control = retap();
    const uint32_t m = control.number;
    const WujiStep away = WujiAutoFront(&control, 8);
    const bool also_current = control.number == m && control.tap == WujiLifted;
    const WujiStep late = WujiAutoLooked(&control, m, true, false, 2.160);
    printf("Other PID activated: hide=%d still_current=%d reopens=%d (want 1 0 0)\n",
           away == WujiHide, also_current, late == WujiShow);
    const bool ok = close == WujiHide && !still_current && after == WujiNothing &&
                    away == WujiHide && !also_current && late == WujiNothing;
    puts(ok ? "PASS: stale answer rejected" : "FAIL: stale focus answer still accepted");
    return !ok;
}
