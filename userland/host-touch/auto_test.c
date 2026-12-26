// WujiAutoKeyboard.h: the rules in the order things really come in, and in the wrong ones. Runs on Linux and on a Mac.
#include "WujiAutoKeyboard.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

static int checks, bad;
static void yes(const char *what, bool ok) {
    checks++;
    if (!ok) { bad++; printf("FAIL %s\n", what); }
}
#define LAND true
#define LIFT false
enum { APP = 7, OTHER = 8 };   // two programs

/// Answers that come in time.
static WujiStep aimed(WujiAuto *a, uint32_t number, bool field, bool password) { return WujiAutoAimed(a, number, field ? APP : 0, password, a->pressed + 0.3); }
static WujiStep looked(WujiAuto *a, uint32_t number, bool there, bool keys) { return WujiAutoLooked(a, number, there, keys, a->pressed + 0.6); }

/// A short tap on a text field; what it is on is known before the finger lifts. Leaves the rules waiting for the look.
static uint32_t tap(WujiAuto *a, double at) {
    const bool aim = WujiAutoFinger(a, LAND, 1, at) == WujiAim;
    const uint32_t number = a->number;
    const bool early = aimed(a, number, true, false) == WujiNothing;
    const bool look = WujiAutoFinger(a, LIFT, 0, at + 0.1) == WujiLook;
    yes("a tap leads to a look after the lift", aim && early && look && a->number == number);
    return number;
}
static WujiAuto shown(void) {   // brought up by a tap
    WujiAuto a = {0};
    const uint32_t n = tap(&a, 1);
    yes("... which brings the keyboard up", looked(&a, n, true, false) == WujiShow && a.shown == WujiByTap);
    return a;
}

static void comes_up(void) {
    WujiAuto a = shown();
    yes("once", looked(&a, a.number - 1, true, false) == WujiNothing);

    a = (WujiAuto){0};
    uint32_t n = tap(&a, 1);
    yes("a slow program gets a second look", looked(&a, n, false, false) == WujiLater);
    yes("which counts", looked(&a, n, true, false) == WujiShow);

    a = (WujiAuto){0};
    n = tap(&a, 1);
    looked(&a, n, false, false);
    yes("and there is no third", looked(&a, n, false, false) == WujiNothing && looked(&a, n, true, false) == WujiNothing);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    n = a.number;
    yes("the lift may come before the answer", WujiAutoFinger(&a, LIFT, 0, 1.05) == WujiNothing);
    yes("then the answer leads to the look", aimed(&a, n, true, false) == WujiLook);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    yes("beside a text field nothing follows", aimed(&a, a.number, false, false) == WujiNothing && a.tap == WujiNoTap && WujiAutoFinger(&a, LIFT, 0, 1.1) == WujiNothing);

    a = (WujiAuto){0};
    n = tap(&a, 1);
    yes("not with a real keyboard", looked(&a, n, true, true) == WujiNothing && a.shown == WujiHidden);
}

static void the_next_tap(void) {
    WujiAuto a = {0};
    const uint32_t old = tap(&a, 1), n = tap(&a, 2);
    yes("the first tap's look is no answer for the second", looked(&a, old, true, false) == WujiNothing && a.shown == WujiHidden);
    yes("the second's is", looked(&a, n, true, false) == WujiShow);
}

static void taps_that_are_none(void) {
    WujiAuto a = {0};
    WujiAutoFinger(&a, LAND, 1, 1);
    uint32_t n = a.number;
    aimed(&a, n, true, false);
    yes("a long press", WujiAutoFinger(&a, LIFT, 0, 1.6) == WujiNothing && looked(&a, n, true, false) == WujiNothing);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    n = a.number;
    aimed(&a, n, true, false);
    WujiAutoFinger(&a, LAND, 3, 1.05);
    yes("a second finger, late", WujiAutoFinger(&a, LIFT, 1, 1.1) == WujiNothing && WujiAutoFinger(&a, LIFT, 0, 1.15) == WujiNothing);
    yes("and what was asked for the first is not used", looked(&a, n, true, false) == WujiNothing && a.shown == WujiHidden);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    n = a.number;
    WujiAutoFinger(&a, LAND, 3, 1.05);
    yes("a second finger before the answer", aimed(&a, n, true, false) == WujiNothing && WujiAutoFinger(&a, LIFT, 1, 1.1) == WujiNothing &&
        WujiAutoFinger(&a, LIFT, 0, 1.15) == WujiNothing);

    a = (WujiAuto){0};
    yes("two fingers in one report", WujiAutoFinger(&a, LAND, 3, 1) == WujiNothing && WujiAutoFinger(&a, LAND, 3, 1) == WujiNothing &&
        WujiAutoFinger(&a, LIFT, 0, 1.1) == WujiNothing && WujiAutoFinger(&a, LIFT, 0, 1.1) == WujiNothing);
    tap(&a, 2);

    a = (WujiAuto){0};
    yes("a lift alone", WujiAutoFinger(&a, LIFT, 0, 1) == WujiNothing);
}

static void a_lift_gets_lost(void) {
    WujiAuto a = {0};
    WujiAutoFinger(&a, LAND, 1, 1);
    const uint32_t old = a.number;
    aimed(&a, old, true, false);
    yes("without the lift nothing comes up", WujiAutoOverdue(&a, old, false) == WujiNothing && looked(&a, old, true, false) == WujiNothing);
    uint32_t n = tap(&a, 3);
    yes("the next tap counts", looked(&a, n, true, false) == WujiShow);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    const uint32_t first = a.number;
    yes("also right away", WujiAutoFinger(&a, LAND, 1, 1.2) == WujiAim && a.number != first);
    yes("the first one's answer is not taken for it", aimed(&a, first, true, false) == WujiNothing && !a.program);
    yes("nor its time", WujiAutoOverdue(&a, first, true) == WujiNothing && a.tap == WujiPressed);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    n = a.number;
    aimed(&a, n, true, true);
    yes("a password field, and the system keeps the lift from us", WujiAutoOverdue(&a, n, true) == WujiLook && looked(&a, n, true, false) == WujiShow);
    yes("once", WujiAutoOverdue(&a, n, true) == WujiNothing);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    aimed(&a, a.number, true, true);
    yes("a long press on a password field", WujiAutoOverdue(&a, a.number, false) == WujiNothing && a.tap == WujiNoTap);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    aimed(&a, a.number, true, false);
    yes("secure input alone brings nothing up", WujiAutoOverdue(&a, a.number, true) == WujiNothing && a.tap == WujiNoTap);

    a = (WujiAuto){0};
    n = tap(&a, 1);
    yes("overdue after the lift is nothing", WujiAutoOverdue(&a, n, false) == WujiNothing && looked(&a, n, true, false) == WujiShow);
}

static void by_hand(void) {
    WujiAuto a = {0};
    uint32_t n = tap(&a, 1);
    WujiAutoByHand(&a, true);
    yes("shown by hand, an old answer changes nothing", looked(&a, n, true, false) == WujiNothing && a.shown == WujiByHand);
    yes("taps are not looked at", WujiAutoFinger(&a, LAND, 1, 2) == WujiNothing && WujiAutoFinger(&a, LIFT, 0, 2.1) == WujiNothing);
    for (int i = 0; i < 3; i++) yes("it never goes by itself", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiNothing && WujiAutoFocus(&a, WujiFocusGone, false) == WujiNothing);

    a = shown();
    WujiAutoByHand(&a, true);   // the unlock settings
    yes("asked for while it is up, it stays", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiNothing && a.shown == WujiByHand);

    a = shown();
    WujiAutoFinger(&a, LAND, 1, 5);   // on the key that hides it
    n = a.number;
    WujiAutoByHand(&a, false);
    yes("the end of the tap that hid it", aimed(&a, n, true, false) == WujiNothing && WujiAutoFinger(&a, LIFT, 0, 5.1) == WujiNothing);
    yes("an old look comes after it was hidden", looked(&a, n, true, false) == WujiNothing && looked(&a, n - 1, true, false) == WujiNothing && a.shown == WujiHidden);
    yes("so does an old focus", WujiAutoFocus(&a, WujiFocusGone, false) == WujiNothing && WujiAutoFocus(&a, WujiFocusStays, false) == WujiNothing);
    n = tap(&a, 6);
    yes("a new tap brings it back", looked(&a, n, true, false) == WujiShow);
}

static void goes_away(void) {
    WujiAuto a = shown();
    yes("the focus is gone twice", WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater && WujiAutoFocus(&a, WujiFocusGone, false) == WujiHide && a.shown == WujiHidden);

    a = shown();
    yes("it comes back", WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater && WujiAutoFocus(&a, WujiFocusStays, false) == WujiNothing &&
        WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater && a.shown == WujiByTap);

    a = shown();
    for (int i = 0; i < 50; i++) yes("not while typing", WujiAutoFocus(&a, WujiFocusGone, true) == WujiLater);
    yes("but after it", WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater && WujiAutoFocus(&a, WujiFocusGone, false) == WujiHide);

    a = shown();
    yes("another program, also while typing", WujiAutoFocus(&a, WujiFocusMoved, true) == WujiHide);

    a = shown();
    for (int i = 0; i < 50; i++) yes("no answer changes nothing", WujiAutoFocus(&a, WujiFocusUnknown, false) == WujiNothing);

    a = shown();
    uint32_t n = tap(&a, 5);
    yes("a tap into another window: away at once, and up again for the new field", WujiAutoFocus(&a, WujiFocusTaken, false) == WujiHide && looked(&a, n, true, false) == WujiShow && a.shown == WujiByTap);
    n = tap(&a, 6);
    yes("a tap into another field of the same window: it stays up", WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater && WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater && looked(&a, n, true, false) == WujiTakeOver);
    yes("with a real keyboard too, it is up already", (n = tap(&a, 7), looked(&a, n, true, true)) == WujiTakeOver);

    a = shown();
    WujiAutoFinger(&a, LAND, 1, 5);   // on the Dock
    yes("a tap that is on no field", WujiAutoFocus(&a, WujiFocusGone, false) == WujiLater);
    aimed(&a, a.number, false, false);
    yes("does not hold it", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiHide);

    a = shown();
    tap(&a, 5);
    yes("keys never wait for a tap when the window is another", WujiAutoFocus(&a, WujiFocusMoved, true) == WujiHide);
}

/// T255's work/t255/scratch/window_order.c. The program stays the same, so only the window tells that the answer is about what is gone.
static void the_window_closes_under_the_tap(void) {
    WujiAuto a = shown();
    uint32_t n = tap(&a, 5);   // into the field again; its focus was found there just before the window closed
    yes("the keyboard's window closes: away, and the tap is over", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiHide && a.tap == WujiNoTap && a.number != n);
    yes("an answer from before does not bring it up again", looked(&a, n, true, false) == WujiNothing && a.shown == WujiHidden);

    a = shown();
    WujiAutoFinger(&a, LAND, 1, 5);
    n = a.number;
    yes("before it is known what the tap was on, it is over too", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiHide && aimed(&a, n, true, false) == WujiNothing &&
        WujiAutoFinger(&a, LIFT, 0, 5.1) == WujiNothing && looked(&a, n, true, false) == WujiNothing);
    n = tap(&a, 6);
    yes("the next tap counts", looked(&a, n, true, false) == WujiShow);
}

static void what_is_a_text_field(void) {
    static const char *const fields[][2] = {{"AXTextField", ""}, {"AXTextField", "AXSearchField"}, {"AXTextArea", ""}, {"AXSearchField", ""}, {"AXComboBox", ""}};
    static const char *const others[][2] = {{"AXGroup", ""}, {"AXScrollArea", ""}, {"AXWebArea", ""}, {"AXSplitGroup", ""}, {"AXList", ""}, {"AXStaticText", ""},
                                            {"AXUnknown", ""}, {"", ""}, {"AXGroup", "AXSearchField"}, {"AXGroup", "AXSecureTextField"}, {"AXTextFieldLike", ""}, {"AXText", ""}};
    for (size_t i = 0; i < sizeof fields / sizeof *fields; i++) yes(fields[i][0], WujiKindOf(fields[i][0], fields[i][1]) == WujiTextField);
    for (size_t i = 0; i < sizeof others / sizeof *others; i++) yes(others[i][0], WujiKindOf(others[i][0], others[i][1]) == WujiOther);
    yes("passwords", WujiKindOf("AXSecureTextField", "") == WujiPassword && WujiKindOf("AXTextField", "AXSecureTextField") == WujiPassword);
    yes("controls", WujiKindOf("AXButton", "") == WujiControl && WujiKindOf("AXDisclosureTriangle", "") == WujiControl && WujiKindOf("AXPopUpButton", "AXSearchField") == WujiControl);
    yes("windows", WujiKindOf("AXWindow", "AXStandardWindow") == WujiWindow && WujiKindOf("AXApplication", "") == WujiWindow);
}

static void permissions(void) {
    yes("not there", WujiAutoNeeds(false, false, false, false) == WujiNeedsAccessibility && WujiAutoNeeds(false, true, true, true) == WujiNeedsAccessibility);
    yes("all there", WujiAutoNeeds(true, true, false, false) == WujiNeedsNothing && WujiAutoNeeds(true, true, true, true) == WujiNeedsNothing);
    yes("just given, and still refused: start again", WujiAutoNeeds(true, false, false, false) == WujiNeedsRestart);
    yes("only once", WujiAutoNeeds(true, false, false, true) == WujiNeedsInputMonitoring);
    yes("refused from the start: up to the user", WujiAutoNeeds(true, false, true, false) == WujiNeedsInputMonitoring && WujiAutoNeeds(true, false, true, true) == WujiNeedsInputMonitoring);
}

static void answers_that_come_late(void) {
    WujiAuto a = {0};
    WujiAutoFinger(&a, LAND, 1, 2);
    uint32_t n = a.number;
    WujiAutoFinger(&a, LIFT, 0, 2.05);
    WujiAutoOverdue(&a, n, false);
    yes("what was under the finger, too late", WujiAutoAimed(&a, n, APP, false, 3.6) == WujiNothing && a.tap == WujiNoTap && a.number != n);

    a = (WujiAuto){0};
    n = tap(&a, 2);
    yes("the focus, too late", WujiAutoLooked(&a, n, true, false, 3.6) == WujiNothing && a.shown == WujiHidden && a.tap == WujiNoTap && !a.program);
    n = tap(&a, 5);
    yes("just in time", WujiAutoLooked(&a, n, false, false, 5.7) == WujiLater && WujiAutoLooked(&a, n, true, false, 6.5) == WujiShow);

    a = (WujiAuto){0};
    n = tap(&a, 2);
    yes("before the finger landed: another clock", WujiAutoLooked(&a, n, true, false, 1) == WujiNothing && a.tap == WujiNoTap);
}

static void programs(void) {
    WujiAuto a = {0};
    uint32_t n = tap(&a, 1);
    yes("another program comes to the front before the answer", WujiAutoFront(&a, OTHER) == WujiNothing && looked(&a, n, true, false) == WujiNothing && a.shown == WujiHidden);
    n = tap(&a, 2);
    yes("the tap's own program does", WujiAutoFront(&a, APP) == WujiNothing && looked(&a, n, true, false) == WujiShow && a.holder == APP);
    yes("and stays there", WujiAutoFront(&a, APP) == WujiNothing && a.shown == WujiByTap);
    yes("another one ends", WujiAutoEnded(&a, OTHER) == WujiNothing && a.shown == WujiByTap);
    yes("another one takes over", WujiAutoFront(&a, OTHER) == WujiHide);

    a = (WujiAuto){0};
    n = tap(&a, 1);
    yes("the program ends before the answer", WujiAutoEnded(&a, APP) == WujiNothing && looked(&a, n, true, false) == WujiNothing);
    a = shown();
    yes("... and with the keyboard up", WujiAutoEnded(&a, APP) == WujiHide && a.shown == WujiHidden);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    n = a.number;
    yes("the tap itself brings a program to the front, before it is known on what it was", WujiAutoFront(&a, APP) == WujiNothing && aimed(&a, n, true, false) == WujiNothing &&
        WujiAutoFinger(&a, LIFT, 0, 1.1) == WujiLook && looked(&a, n, true, false) == WujiShow);

    a = shown();
    a.holder = OTHER;
    n = tap(&a, 5);
    yes("from one program's field into another's: away and up again", WujiAutoFront(&a, APP) == WujiHide && looked(&a, n, true, false) == WujiShow && a.holder == APP);
    a = shown();
    a.holder = OTHER;
    n = tap(&a, 5);
    yes("... though the first one ends", WujiAutoEnded(&a, OTHER) == WujiHide && looked(&a, n, true, false) == WujiShow && a.holder == APP);

    a = shown();
    WujiAutoByHand(&a, true);
    yes("shown by hand, programs may come and go", WujiAutoFront(&a, OTHER) == WujiNothing && WujiAutoEnded(&a, APP) == WujiNothing && a.shown == WujiByHand);
}

/// FN calls up a program to speak to, whose window may take the focus.
static WujiAuto spoken(void) {   // FN, and nothing touched since
    WujiAuto a = shown();
    WujiAutoFn(&a, false);
    yes("FN keeps the keyboard", a.voice && !a.away && a.shown == WujiByTap);
    return a;
}
static void speaking(void) {
    WujiAuto a = spoken();
    yes("it comes to the front: the keyboard stays", WujiAutoFront(&a, OTHER) == WujiNothing && a.shown == WujiByTap);
    for (int i = 0; i < 50; i++) yes("as long as it has the focus, or nobody has it", WujiAutoFocus(&a, WujiFocusAway, false) == WujiNothing && WujiAutoFocus(&a, WujiFocusGone, false) == WujiNothing);
    WujiAutoFn(&a, false);
    yes("FN again", WujiAutoFocus(&a, WujiFocusAway, true) == WujiNothing && a.shown == WujiByTap);
    yes("the field's own program comes back", WujiAutoFront(&a, APP) == WujiNothing && WujiAutoFocus(&a, WujiFocusStays, false) == WujiNothing && a.shown == WujiByTap);
    for (int key = 0; key < 2; key++) {
        WujiAuto b = a;
        yes("something else is touched, and where the focus is does not matter: a look follows", WujiAutoTouched(&b, key) == WujiLook && !b.voice && b.shown == WujiByTap);
        yes("the next one needs none", WujiAutoTouched(&b, key) == WujiNothing && b.shown == WujiByTap);
        yes("from now on it goes as ever: the focus is in another program", WujiAutoFocus(&b, WujiFocusAway, true) == WujiHide && b.shown == WujiHidden);
        b = a;
        WujiAutoTouched(&b, key);
        yes("or on something that takes no text", WujiAutoFocus(&b, WujiFocusGone, false) == WujiLater && WujiAutoFocus(&b, WujiFocusGone, false) == WujiHide);
        b = a;
        WujiAutoTouched(&b, key);
        yes("or another program comes to the front", WujiAutoFront(&b, OTHER) == WujiHide && !b.away);
    }

    a = spoken();
    yes("the field's window closes while speaking", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiHide);
    a = spoken();
    yes("its program ends", WujiAutoEnded(&a, APP) == WujiHide);

    a = shown();
    yes("without FN: in another program, also while typing", WujiAutoFocus(&a, WujiFocusAway, true) == WujiHide);
    a = shown();
    const uint32_t n = tap(&a, 5);
    yes("... and a tap that was under way is over", WujiAutoFocus(&a, WujiFocusAway, false) == WujiHide && looked(&a, n, true, false) == WujiNothing && a.shown == WujiHidden);
}

/// What a look finds after a key has followed FN: a focus elsewhere waits for the keys that have not gone out yet, and for nothing else.
static void keys_that_wait(void) {
    for (int f = 0; f < 2; f++) {
        const WujiFocus elsewhere = f ? WujiFocusMoved : WujiFocusAway;
        WujiAuto a = spoken();
        yes("while speaking there is nothing to wait for", f || (WujiAutoSeen(&a, elsewhere, false, false) == WujiNothing && a.shown == WujiByTap));
        yes("a key follows FN", WujiAutoTouched(&a, true) == WujiLook && a.followed);
        WujiAuto b = a;
        for (int i = 0; i < 50; i++) yes("it has not gone out: looked at again", WujiAutoSeen(&a, elsewhere, true, true) == WujiLater && a.shown == WujiByTap);
        yes("the next one neither", WujiAutoTouched(&a, true) == WujiNothing && WujiAutoSeen(&a, elsewhere, true, true) == WujiLater);
        yes("it is out, though a finger still is on the keys: away", WujiAutoSeen(&a, elsewhere, true, false) == WujiHide && a.shown == WujiHidden && !a.followed);
        a = b;
        a.gone = 1;
        yes("found in the window before it has gone out: that settles nothing", WujiAutoSeen(&a, WujiFocusStays, true, true) == WujiLater && a.followed && !a.gone && a.shown == WujiByTap);
        yes("so elsewhere after that waits as well", WujiAutoSeen(&a, elsewhere, true, true) == WujiLater && a.shown == WujiByTap);
        WujiAuto c = a;
        yes("it is out, and the focus elsewhere: away", WujiAutoSeen(&c, elsewhere, false, false) == WujiHide && c.shown == WujiHidden);
        yes("or in the window: the keyboard stays", WujiAutoSeen(&a, WujiFocusStays, true, false) == WujiNothing && !a.followed && a.shown == WujiByTap);
        yes("from then on nothing waits", WujiAutoSeen(&a, elsewhere, true, true) == WujiHide);
        a = b;
        yes("no answer tells nothing", WujiAutoSeen(&a, WujiFocusUnknown, true, true) == WujiNothing && WujiAutoSeen(&a, elsewhere, true, true) == WujiLater);
        a = b;
        yes("what the system tells waits for nothing: the window", WujiAutoFocus(&a, WujiFocusMoved, false) == WujiHide);
        a = b;
        yes("another program", WujiAutoFront(&a, OTHER) == WujiHide);
        a = b;
        yes("the program ends", WujiAutoEnded(&a, APP) == WujiHide);
        a = b;
        const uint32_t n = tap(&a, 5);
        yes("a tap into another field: all is as ever", looked(&a, n, true, false) == WujiTakeOver && WujiAutoSeen(&a, elsewhere, true, true) == WujiHide);
        a = b;
        WujiAutoFn(&a, false);
        yes("FN again, and a touch outside the keyboard: no key follows it", WujiAutoTouched(&a, false) == WujiLook && WujiAutoSeen(&a, elsewhere, true, true) == WujiHide);
        a = b;
        yes("a touch outside after the key changes nothing", WujiAutoTouched(&a, false) == WujiNothing && WujiAutoSeen(&a, elsewhere, true, true) == WujiLater);
        a = shown();
        yes("without FN no key waits", WujiAutoTouched(&a, true) == WujiNothing && WujiAutoSeen(&a, elsewhere, true, true) == WujiHide);
        a = b;
        yes("a focus that is only gone goes as ever", WujiAutoSeen(&a, WujiFocusGone, false, false) == WujiLater && WujiAutoSeen(&a, WujiFocusGone, false, false) == WujiHide);
    }
}

/// The one thing that stops a key: another program is known to be in front.
static void no_key_to_another_program(void) {
    WujiAuto a = shown();
    yes("without FN a key goes out, and nothing is looked at", WujiAutoTouched(&a, true) == WujiNothing && WujiAutoTouched(&a, false) == WujiNothing && a.shown == WujiByTap);
    a = spoken();
    WujiAutoFront(&a, OTHER);
    WujiAuto b = a;
    yes("another program is in front: the keyboard goes instead", WujiAutoTouched(&a, true) == WujiHide && a.shown == WujiHidden && !a.voice && !a.away);
    yes("a touch outside the keyboard only leads to the look", WujiAutoTouched(&b, false) == WujiLook && b.shown == WujiByTap && !b.voice);
    yes("a key before that look is done does not go out either", WujiAutoTouched(&b, true) == WujiHide && b.shown == WujiHidden);
    a = spoken();
    WujiAutoFront(&a, OTHER);
    WujiAutoFn(&a, false);
    b = a;
    yes("FN again does not make the key right", WujiAutoTouched(&b, true) == WujiHide);
    WujiAutoFront(&a, APP);
    yes("back in front, it goes out", WujiAutoTouched(&a, true) == WujiLook && a.shown == WujiByTap);
    a = spoken();
    WujiAutoFront(&a, OTHER);
    const uint32_t n = tap(&a, 5);
    yes("a tap into a field, and the focus is there: it goes out", looked(&a, n, true, false) == WujiTakeOver && !a.voice && WujiAutoTouched(&a, true) == WujiNothing && a.shown == WujiByTap);
}

/// The keeping does not outlive the time the keyboard was up, and there is none for a password.
static void speaking_ends(void) {
    for (int how = 0; how < 5; how++) {
        WujiAuto a = spoken();
        WujiAutoFront(&a, OTHER);
        if (how == 0) WujiAutoByHand(&a, false);
        if (how == 1) WujiAutoByHand(&a, true);
        if (how == 2) WujiAutoFocus(&a, WujiFocusMoved, false);
        if (how == 3) WujiAutoEnded(&a, APP);
        if (how == 4) WujiAutoPutAway(&a);   // locked, another session, switched off
        yes("put away, shown by hand, window closed, program ended, locked", !a.voice && !a.away);
        yes("shown by hand, a key goes out", WujiAutoTouched(&a, true) == WujiNothing && a.shown == (how == 1 ? WujiByHand : WujiHidden));
        a = spoken();
        WujiAutoTouched(&a, true);
        WujiAutoPutAway(&a);
        yes("nor is a key remembered that followed FN", !a.followed);
    }
    WujiAuto a = {0};
    WujiAutoFinger(&a, LAND, 1, 1);
    uint32_t n = a.number;
    aimed(&a, n, true, true);
    WujiAutoFinger(&a, LIFT, 0, 1.1);
    looked(&a, n, true, false);
    WujiAutoFn(&a, false);
    WujiAuto b = a;
    n = tap(&b, 11);
    yes("a tap on to an ordinary field: not secret any more", looked(&b, n, true, false) == WujiTakeOver && !b.secret);
    WujiAutoFn(&b, false);
    yes("and there it does", b.voice);
    yes("FN over a password field keeps nothing", a.shown == WujiByTap && a.secret && !a.voice && WujiAutoFront(&a, OTHER) == WujiHide && !a.secret);
    n = tap(&a, 20);
    looked(&a, n, true, false);
    WujiAutoFn(&a, true);
    yes("nor while anybody asks for a password", !a.voice && WujiAutoTouched(&a, true) == WujiNothing);
    b = spoken();
    WujiAutoFn(&b, true);
    yes("nor any longer, when that begins between two of them", !b.voice && b.shown == WujiByTap);
    WujiAutoFn(&a, false);
    yes("the next field is an ordinary one again", a.voice);
    WujiAutoSecret(&a, false);
    yes("and stays one", a.voice && !a.secret);
    WujiAutoSecret(&a, true);
    yes("the focus moves on to a password in the same window: kept no longer", a.secret && !a.voice);
    for (int i = 0; i < 600 && a.shown == WujiByTap; i++) WujiAutoFocus(&a, i % 2 ? WujiFocusGone : WujiFocusAway, false);
    yes("the keyboard goes as ever", a.shown == WujiHidden && !a.voice);

    a = (WujiAuto){0};
    WujiAutoByHand(&a, true);
    WujiAutoFn(&a, false);
    yes("shown by hand it stays anyway", !a.voice && WujiAutoFront(&a, OTHER) == WujiNothing && !a.away);
    yes("and types wherever the focus is", WujiAutoTouched(&a, true) == WujiNothing && a.shown == WujiByHand);
}

/// A tap outside the keyboard on something that is no text field, or is not known to be one.
static void tap_beside(WujiAuto *a, double at, double lift) {
    WujiAutoFinger(a, LAND, 1, at);
    a->tapped = a->pressed;
    aimed(a, a->number, false, false);
    WujiAutoFinger(a, LIFT, 0, lift);
}

static void the_focus_moves(void) {
    WujiAuto a = {0};
    yes("nobody has tapped", WujiAutoMoved(&a, APP, 100) == WujiNothing);
    tap_beside(&a, 100, 100.1);
    yes("more than 2.5 s after a tap", WujiAutoMoved(&a, APP, 102.51) == WujiNothing);
    yes("not so long after it", WujiAutoMoved(&a, OTHER, 102.49) == WujiLook);
    yes("... it comes up for the program in front", WujiAutoLooked(&a, a.number, true, false, 102.6) == WujiShow && a.shown == WujiByTap && a.holder == OTHER);
    yes("up it looks for no other field", WujiAutoMoved(&a, APP, 102.49) == WujiNothing);

    a = (WujiAuto){0};
    uint32_t n = tap(&a, 100);
    a.tapped = 100;
    looked(&a, n, false, false);
    yes("a look that came to nothing", looked(&a, n, false, false) == WujiNothing);
    yes("... and then the program tells", WujiAutoMoved(&a, APP, 100.8) == WujiLook && WujiAutoLooked(&a, a.number, false, false, 100.9) == WujiLater &&
        WujiAutoLooked(&a, a.number, true, false, 101.3) == WujiShow);

    a = (WujiAuto){0};
    n = tap(&a, 100);
    a.tapped = 100;
    yes("before the tap's own look", WujiAutoMoved(&a, APP, 100.12) == WujiLook && looked(&a, n, true, false) == WujiNothing);
    yes("with a real keyboard", WujiAutoLooked(&a, a.number, true, true, 100.2) == WujiNothing && a.shown == WujiHidden);

    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 100);
    a.tapped = 100;
    yes("under the finger it waits", WujiAutoMoved(&a, APP, 100.2) == WujiLater && a.tap == WujiPressed);
    WujiAutoFinger(&a, LIFT, 0, 100.3);
    yes("... for the lift", WujiAutoMoved(&a, APP, 100.31) == WujiLook);
    a = (WujiAuto){0};
    tap_beside(&a, 100, 100.6);
    yes("a long press", WujiAutoMoved(&a, APP, 100.7) == WujiNothing);
    WujiAutoFinger(&a, LAND, 1, 101);
    a.tapped = 101;
    WujiAutoFinger(&a, LAND, 3, 101.1);
    WujiAutoFinger(&a, LIFT, 0, 101.2);
    yes("two fingers", WujiAutoMoved(&a, APP, 101.3) == WujiNothing);

    for (int what = 0; what < 4; what++) {
        a = (WujiAuto){0};
        tap_beside(&a, 100, 100.1);
        if (what == 0) WujiAutoFinger(&a, LAND, 1, 100.3), WujiAutoFinger(&a, LIFT, 0, 100.4);   // of which nobody says that it is outside the keyboard
        if (what == 1) WujiAutoByHand(&a, false);
        if (what == 2) WujiAutoByHand(&a, true);
        if (what == 3) WujiAutoTouched(&a, true);
        yes("a key, or put away or shown by hand, since the tap", WujiAutoMoved(&a, APP, 100.5) == WujiNothing);
    }
}

static void the_screen_turns(void) {
    WujiAuto a = {0};
    uint32_t n = tap(&a, 1);
    WujiAutoForget(&a);
    yes("turned while a look is on its way", looked(&a, n, true, false) == WujiNothing && a.shown == WujiHidden);
    a = (WujiAuto){0};
    WujiAutoFinger(&a, LAND, 1, 1);
    n = a.number;
    WujiAutoForget(&a);
    yes("turned under the finger", aimed(&a, n, true, false) == WujiNothing && WujiAutoFinger(&a, LIFT, 0, 1.1) == WujiNothing);
    a = shown();
    WujiAutoForget(&a);
    yes("what is up stays up", a.shown == WujiByTap && WujiAutoFocus(&a, WujiFocusMoved, false) == WujiHide);

    // The other way round, from the desktop to the panel, as scripts/macos/tap.sh (90, hit on the tablet) and work/t128/tool/airdrop.sh have it.
    static const double at[][2] = {{0, 0}, {1, 0}, {0.2, 0.7}};
    for (int t = 0; t < 4; t++) for (int i = 0; i < 3; i++) {
        const double fx = at[i][0], fy = at[i][1], panel[4][2] = {{fx, fy}, {fy, 1 - fx}, {1 - fx, 1 - fy}, {1 - fy, fx}};
        double x, y;
        WujiPanelPoint(WujiPanelWay(90 * t), panel[t][0], panel[t][1], &x, &y);
        yes("a turned panel", fabs(x - fx) < 1e-9 && fabs(y - fy) < 1e-9);
    }
    yes("all the way round", WujiPanelWay(360) == WujiPanelWay(0) && WujiPanelWay(89.99) == WujiPanelWay(90));
}

/// Anything in any order: it never comes up without a whole tap that was aimed and found in time, with nobody else in front since, never stays when
/// the window is another, what was shown by hand never goes, and a key is only kept from another program known to be in front.
static void any_order(void) {
    srand(1);
    int ups = 0, downs = 0, sent = 0, kept = 0, waits = 0;
    for (int run = 0; run < 60000; run++) {
        WujiAuto a = run % 2 ? shown() : (WujiAuto){0};
        uint32_t number = 0, down = 0;
        double now = run % 2 ? 5 : 0, landed = 0;
        // fn: the last touch of all. other: a program came to the front that is not the holder. after: a key was the first touch after FN, and no look found the field with all keys out
        bool whole = false, field = false, fn = false, other = false, after = false;
        for (int step = 0; step < 60; step++) {
            now += rand() % 100 / 200.0;
            const WujiShown before = a.shown;
            const bool voice = a.voice;
            const uint32_t which = rand() % 4 ? a.number : a.number - 1;
            const int32_t program = rand() % 4 ? APP : OTHER;
            WujiStep out = WujiNothing;
            bool moved = false;
            const int event = rand() % (run % 2 ? 24 : 12);
            switch (event > 11 ? 10 + event % 2 : event) {   // with the keyboard up, FN and a key mostly
            case 0: case 1:
                down = down ? down & (down - 1) : 1;
                if (down == 1) { whole = field = false; landed = now; number = a.number + 1; }
                else if (!down) whole = number && now - landed <= WujiLongestTap;
                out = WujiAutoFinger(&a, down == 1, down, now);
                if (out == WujiAim) WujiAutoTouched(&a, false), after = after && !fn, fn = false;
                break;
            case 2:
                down = rand() % 2 ? 3 : UINT32_MAX;
                whole = false;
                number = 0;
                out = WujiAutoFinger(&a, rand() % 2, down, now);
                down = 3;
                break;
            case 3: { const bool on = rand() % 3; if (which == number && a.tap != WujiNoTap) field = on; out = WujiAutoAimed(&a, which, on ? APP : 0, false, now); break; }
            case 4: out = WujiAutoLooked(&a, which, rand() % 3, false, now); break;
            case 5: {
                const WujiFocus focus = (WujiFocus)(rand() % 6);
                const bool away = focus == WujiFocusAway && !voice, look = focus != WujiFocusTaken && rand() % 2, unsent = rand() % 2;
                if (look && focus == WujiFocusStays && !unsent) after = false;
                if (look && unsent && after && (away || focus == WujiFocusMoved || focus == WujiFocusStays)) {
                    out = WujiAutoSeen(&a, focus, true, true);
                    if (out != WujiLater || a.shown != before) { yes("a key that has not gone out is lost", false); return; }
                    waits++;
                    break;
                }
                moved = focus == WujiFocusMoved || focus == WujiFocusTaken || away;
                if (focus == WujiFocusMoved || away) number = 0, whole = false;
                out = look ? WujiAutoSeen(&a, focus, rand() % 2, unsent) : WujiAutoFocus(&a, focus, rand() % 2);
                break;
            }
            case 6: if (rand() % 6 == 0) { WujiAutoByHand(&a, rand() % 2); number = 0; fn = other = after = false; continue; } break;
            case 7: out = WujiAutoOverdue(&a, which, rand() % 2); if (a.tap == WujiNoTap) number = 0; break;
            case 8: moved = program != a.holder && !voice; if (field && program != APP) number = 0, whole = false; out = WujiAutoFront(&a, program); other = program != a.holder; break;
            case 9: moved = program == a.holder; if (field && program == APP) number = 0, whole = false; out = WujiAutoEnded(&a, program); break;
            case 10: WujiAutoFn(&a, false); fn = a.shown == WujiByTap; break;
            case 11:
                out = WujiAutoTouched(&a, true);
                if (out != (other ? WujiHide : fn ? WujiLook : WujiNothing)) { yes("a key is kept, or goes to another program, or is looked after for no reason", false); return; }
                if (out == WujiHide) kept++; else sent++;
                after = after || fn;
                fn = false;
                break;
            }
            if (a.shown != WujiByTap || out == WujiTakeOver) fn = other = after = false;
            if (fn != a.voice || other != a.away) { yes("speaking, or another program in front, without a keyboard for it", false); return; }
            if (out == WujiShow) { ups++; if (!whole || !field || now - landed > WujiLongestWait || before != WujiHidden || a.shown != WujiByTap || a.holder != APP) { yes("shown for no reason", false); return; } }
            if (out == WujiHide) { downs++; if (before != WujiByTap || a.shown != WujiHidden) { yes("hidden for no reason", false); return; } }
            if (before != a.shown && out != WujiShow && out != WujiHide) { yes("changed without a word", false); return; }
            if (moved && a.shown == WujiByTap) { yes("still up over another window", false); return; }
        }
    }
    printf("in any order: up %d times, away %d times, keys let out %d times and kept %d times\n", ups, downs, sent, kept);
    yes("in any order", ups > 100 && downs > 50 && sent > 50 && kept > 50 && waits > 50);
}

int main(void) {
    comes_up();
    the_next_tap();
    taps_that_are_none();
    a_lift_gets_lost();
    by_hand();
    goes_away();
    the_window_closes_under_the_tap();
    what_is_a_text_field();
    permissions();
    answers_that_come_late();
    programs();
    speaking();
    keys_that_wait();
    no_key_to_another_program();
    speaking_ends();
    the_focus_moves();
    the_screen_turns();
    any_order();
    printf("%s: %d checks, %d failures\n", bad ? "FAIL" : "PASS", checks, bad);
    return bad != 0;
}
