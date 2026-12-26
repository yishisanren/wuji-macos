#!/bin/bash
# mac_breaks.sh [--dry | K/N]: breaks one line of the Swift sources at a time, in a copy, and runs the test that must notice. On a Mac, a quarter of an hour;
# K/N does the Kth of N parts of it, 0/8 to 7/8. --dry only looks whether every line is still there (also on Linux). Leaves the copies in the directory it names.
set -uo pipefail
cd "$(dirname "$0")/../WujiTouch"
dry=${1:-} part=0 parts=1 work=$(mktemp -d "${TMPDIR:-/tmp}/wuji-breaks.XXXXXX") target=arm64-apple-macos26.0
case $dry in */*) part=${dry%/*} parts=${dry#*/};; esac
breaks=(   # test | file | exactly this, \n for the end of a line and ¦ for a | of the source | becomes this | what is broken
'hid|Keyboard/OPDMultiTouchKeyView.swift|if c.spec.role == .fn { bridge?.releaseFn() }||the finger leaves FN and it stays down'
'hid|Keyboard/OPDMultiTouchKeyView.swift|hidComposer.endPulse()   // the last key|// the last key|FN right after a letter is refused'
'hid|OPDTouchBridge.swift|if more > 0 { liftFn(after: more) } else { liftFn() }|_ = more; liftFn()|a short tap is as short as the finger'
'hid|OPDTouchBridge.swift|let fnIsUp = liftFn()\n            return releaseAll()|let fnIsUp = true\n            return releaseAll()|FN stays down when the keyboard is put away'
'hid|OPDTouchBridge.swift|guard endFn() else { return false }   // with FN|// with FN|a key goes out with FN down'
'hid|Keyboard/OPDMultiTouchKeyView.swift|guard touchedOther() else { return }|_ = touchedOther()|1: another program is in front, and a key goes there'
'hid|Keyboard/OPDMultiTouchKeyView.swift|delegate?.keyboardViewTouched(fn: false)||1: nobody hears of other keys'
'hid|Keyboard/OPDKeyboardPanel.swift|guard keyView.touchedOther() else { return }\n        keyView.commit|_ = keyView.touchedOther()\n        keyView.commit|1: so does the top bar'
'hid|Keyboard/OPDKeyboardPanel.swift|guard keyView.touchedOther() else { return }\n        if mods|_ = keyView.touchedOther()\n        if mods|1: ... and the deck'
'hid|Keyboard/OPDKeyboardPanel.swift|topBarView.letGo()            // and a button|// and a button|1: a finger that was on Paste pastes after FN'
'hid|Keyboard/OPDMultiTouchKeyView.swift|for finger in contacts.keys { drop(finger) }||1: Backspace held on goes on after FN'
'hid|Keyboard/OPDMultiTouchKeyView.swift|quickTapQueue.removeAll()\n            delegate|delegate|1: keys that wait go out after FN'
'hid|Keyboard/OPDKeyboardPanel.swift|inputSources.cancelSwitch()   // its next key would lift FN||1: the switching goes on after FN'
'hid|Keyboard/OPDMultiTouchKeyView.swift|where isOnFn(finger) { drop(finger) }|where isOnFn(finger) {}|FN is up and stays lit'
'hid|Keyboard/OPDMultiTouchKeyView.swift|guard !contacts.keys.contains(where: { isOnFn($0) }), pressFn()|guard pressFn()|a second finger presses FN again'
'hid|Keyboard/OPDMultiTouchKeyView.swift|if grabberFinger == tid {\n                    endGrabberDrag()|if grabberFinger != nil {\n                    endGrabberDrag()|the finger that leaves FN ends the dragging instead'
'hid|Keyboard/OPDMultiTouchKeyView.swift|, pressFn() else { return drop(id) }| else { return drop(id) }\n            _ = pressFn()|FN counts though it was refused'
'hid|OPDTouchBridge.swift|if fnDown { Thread.sleep(forTimeInterval: fnStill) }||a tap on FN is cut short by the next key'
'hid|Keyboard/OPDInputSourceManager.swift|!asksForPassword && (request.front|(request.front|2: Chinese in a field for passwords, by secure input'
'hid|Keyboard/OPDInputSourceManager.swift|self.keysAreFree(), maySwitch else|self.keysAreFree() else|2: ... by what has the focus'
'hid|Keyboard/OPDInputSourceManager.swift|if !maySwitch { self.cancelSwitch() }||2: ... by what had it at first'
'hid|Keyboard/OPDInputSourceManager.swift|{ isForPassword ¦¦ system.asksForPassword() }|{ system.asksForPassword() }|2: ... by what the keyboard is up for'
'hid|Keyboard/OPDInputSourceManager.swift|if self.asksForPassword ¦¦ !maySwitch {|if false {|2: unlocked, the input source is not put back'
'hid|Keyboard/OPDInputSourceManager.swift|if self.asksForPassword ¦¦ !maySwitch {|if self.asksForPassword {|2: ... when nobody answers at once'
'hid|Keyboard/OPDInputSourceManager.swift|request.front == nil ? focus : self.focusAtFirst|self.focusAtFirst|2: ... when the focus moves'
'hid|Keyboard/OPDKeyboardPanel.swift|if mods == OPDHidMod.ctrl && usage == OPDHidKey.space {|if false {|2: the deck goes its own way'
'hid|Keyboard/OPDInputSourceManager.swift|¦¦ request.front == system.front())|¦¦ true)|3: the key goes to another program'
'hid|Keyboard/OPDInputSourceManager.swift|if let focus, let first, !CFEqual(focus, first) { return }||3: the key goes to another field'
'hid|Keyboard/OPDInputSourceManager.swift|guard (focus == nil) == (first == nil) else { return }||3: ... when there was none at first'
'hid|Keyboard/OPDInputSourceManager.swift|guard let self, self.isValid(request), self.keysAreFree()|guard let self, self.keysAreFree()|3: not looked at again right before the key'
'hid|Keyboard/OPDInputSourceManager.swift|self.isValid(request), self.keysAreFree(), maySwitch|self.isValid(request), maySwitch|3: a key typed right before is mixed with it'
'hid|Keyboard/OPDInputSourceManager.swift|guard isValid(request), keysAreFree() else { return }||3: asked about though it is off'
'hid|Keyboard/OPDKeyboardPanel.swift|inputSources.cancelSwitch()\n        keyView.resetAllInputState()|keyView.resetAllInputState()|3: locked or dark, and the switching goes on'
'hid|Keyboard/OPDKeyboardPanel.swift|self?.keyView.isFree ?? false|true|3: a switch goes out in the middle of other keys'
'hid|Keyboard/OPDMultiTouchKeyView.swift|var isFree: Bool { isIdle && |var isFree: Bool { |3: a switch waits behind Caps Lock'
'hid|Keyboard/OPDMultiTouchKeyView.swift|{ isIdle && contacts.values.allSatisfy { $0.heldModBit == 0 } }|{ isIdle }|4: a held Cmd or Shift is mixed with the switch'
'hid|Keyboard/OPDInputSourceManager.swift|OPDSwitchSystem.isOn(61, with: [.control, .option], in: hotKeys)|true|4: a shortcut that is off is typed into the document'
'hid|Keyboard/OPDInputSourceManager.swift|?["parameters"] as? [Any] else { return false }|?["parameters"] as? [Any] else { return true }|4: so is one of which nobody knows the keys'
'hid|Keyboard/OPDInputSourceManager.swift| && key != failed else| else|4: a key that does nothing is sent again'
'hid|Keyboard/OPDInputSourceManager.swift|if target.id == system.selectedID() { return }||4: a key for the input source that is there already'
'hid|Keyboard/OPDInputSourceManager.swift|if now == before && key == WujiSwitchByGlobe { self.globeFailed = true }||4: Globe is tried again though it did nothing'
'hid|Keyboard/OPDMultiTouchKeyView.swift|if case .modifier = other.spec.role {|if case .modifier = other.spec.role, cell.spec.role != .fn {|5: FN refused, and Cmd stays on'
'hid|Keyboard/OPDMultiTouchKeyView.swift|DispatchQueue.main.asyncAfter(deadline: .now() + longestFn, execute: work)||FN is up after its longest time, and its finger still counts'
'hid|Keyboard/OPDMultiTouchKeyView.swift| && c.spec.role != .fn {| {|... when that finger has slid'
'hid|Keyboard/OPDMultiTouchKeyView.swift|(isLate ¦¦ now - max(c.downTime, lastTapTime) > longestModifier)|isLate|a lost lift leaves Cmd down for ever'
'hid|Keyboard/OPDMultiTouchKeyView.swift|let isLate = now - lastReportTime >= OPDTouchBridge.watchdogSec|let isLate = false|Cmd is pressed again after the bridge has let go'
'hid|Keyboard/OPDMultiTouchKeyView.swift|handleContactUp(id: mouseID, cancelled: true)||the mouse leaves Cmd down'
'hid|Keyboard/OPDKeyboardPanel.swift|MainActor.assumeIsolated { self?.releaseKeys() }|_ = self|dark, and Backspace goes on on the lock screen'
'hid|Keyboard/OPDKeyboardPanel.swift|self?.screenParametersChanged()|_ = self|turned, and it does'
'hid|Keyboard/OPDMultiTouchKeyView.swift|if typesOnly ¦¦ isForPassword { return }|if typesOnly { return }|a password is shown large'
'hid|Keyboard/OPDMultiTouchKeyView.swift|if oldValue != isForPassword { stateMachine.keepsHistory = !typesOnly && !isForPassword }||a password is remembered'
'hid|Keyboard/OPDKeyboardPanel.swift|keyView.isForPassword = inputSources.asksForPassword||nobody tells the keys of a password'
'hid|OPDTouchBridge.swift|if releaseAll() && fnIsUp { return }|_ = releaseAll() && fnIsUp; return|6: one refusal, and the program ends with the key down'
'hid|OPDTouchBridge.swift|releaseConsumer() && endFn()|endFn()|Globe is still down when FN goes down'
'hid|Keyboard/OPDKeyboardPanel.swift|guard mouseIsDown else { return }\n        mouseIsDown = false||a long press on the floating button counts twice'
'hid|Keyboard/OPDMultiTouchKeyView.swift|.globe, .layerSwitch: commitEarlierKeys()|.globe: commitEarlierKeys()|T318 1: another page swallows the letter before it'
'hid|Keyboard/OPDMultiTouchKeyView.swift|case .arrow, .tab|case .tab|T318 1: an arrow overtakes it'
'hid|Keyboard/OPDMultiTouchKeyView.swift|case .arrow, .tab|case .arrow|T318 1: Tab does'
'hid|Keyboard/OPDMultiTouchKeyView.swift|.forwardDelete, .globe,|.forwardDelete,|T318 1: Globe does'
'hid|Keyboard/OPDMultiTouchKeyView.swift|commitEarlierKeys()   // the key that made Space go out|// the key that made Space go out|T318 1: Space leads back to the letters and swallows the digit after it'
'hid|Keyboard/OPDKeyboardPanel.swift|keyView.commitEarlierKeys()||T318 1: the top bar overtakes it'
'hid|Keyboard/OPDMultiTouchKeyView.swift|guard effectiveAllMods() & ~OPDHidMod.shift == 0 else { return }||T318 1: Space goes out before Option can join it and Cmd'
'hid|Keyboard/OPDMultiTouchKeyView.swift|guard effectiveAllMods() & ~OPDHidMod.shift == 0 else { return }|guard effectiveAllMods() == 0 else { return }|T318 1: a capital is swallowed'
'hid|Keyboard/OPDKeyboardEngine.swift|for touch in earlier { activeTouches[touch.touchID]?.committed = true }||T318 1: it goes out twice'
'hid|Keyboard/OPDMultiTouchKeyView.swift|case .modifier(let bit, _, _) where bit != OPDHidMod.shift: commitEarlierKeys()||T324 1: a letter waits behind Cmd, and another page swallows it'
'hid|Keyboard/OPDMultiTouchKeyView.swift|, _, _) where bit != OPDHidMod.shift: commit|, _, _): commit|T324 1: Shift makes no capital of a letter that is still down'
'hid|Keyboard/OPDMultiTouchKeyView.swift|if !isIdle { heldMods &= hidComposer.heldMods }||T324 1: Cmd is mixed into the letters before it'
'hid|Keyboard/OPDMultiTouchKeyView.swift|quickTapDraining = false\n            syncHeldHidState()|quickTapDraining = false|T324 1: ... or never goes down itself'
'hid|Keyboard/OPDMultiTouchKeyView.swift|phase == .began && isOnModifier($0)|false && isOnModifier($0)|T324 1: Cmd and a in one event are a letter and then Cmd'
'hid|Keyboard/OPDMultiTouchKeyView.swift|$0.isShowingVariants ¦¦ stateMachine|stateMachine|T318 2: an open choice of characters counts as out'
'hid|Keyboard/OPDInputSourceManager.swift|guard self.isAsLocked else { return }||T318 4: unlocking undoes what the user has chosen, late'
'hid|Keyboard/OPDInputSourceManager.swift|request.number, isAsLocked else { return }|request.number else { return }|T318 4: ... and asks again though it was chosen'
'hid|Keyboard/OPDInputSourceManager.swift|guard tries > 0, hopGeneration|guard hopGeneration|T318 4: ... and for ever'
'hid|Keyboard/OPDInputSourceManager.swift|guard tries > 0, hopGeneration == request.number, isAsLocked|guard tries > 0, isAsLocked|T318 4: ... and beside the Globe key'
'hid|Keyboard/OPDInputSourceManager.swift|self.sourceWhileLocked = nil   // from here on it changes by the switching itself||T318 4: the second step back is taken for the user'
'hid|Keyboard/OPDInputSourceManager.swift|if before == targetID { return self.refresh() }||T318 4: a key too many, away from the one that has just come'
'ui|Keyboard/OPDKeyboardLayout.swift|weight: isPortrait ? 4.00 : 5.50|weight: isPortrait ? 3.60 : 5.00|the space bar gets narrower'
'lock|Keyboard/OPDKeyboardLayout.swift|return $0.role != .fn|return true|FN in the login window'
'lock|Keyboard/OPDKeyboardLayout.swift|weight: isPortrait ? 3.60 : 5.00|weight: isPortrait ? 4.00 : 5.50|7: the keys in the login window are not where they were'
'auto|WujiAutoKeyboard.swift|if fn { WujiAutoFn(&self.rules, IsSecureEventInputEnabled()) } else { self.touched(byKey: true) }|self.touched(byKey: true)|nobody hears of FN'
'auto|WujiAutoKeyboard.swift| else { self.touched(byKey: true) }||1: another key changes nothing'
'auto|WujiAutoKeyboard.swift|follow(step, "a key after another program came to the front")||1: a key goes to another program'
'auto|WujiAutoKeyboard.swift|if step == WujiLook { check(after: byKey ? 0.3 : 0) }||1: nobody looks where the focus is after a key'
'auto|WujiAutoKeyboard.swift|byKey ? 0.3 : 0|0|1: the keyboard goes before Return has lifted'
'auto|WujiAutoKeyboard.swift|guard voice == self.rules.voice else { return self.check(after: 0.3) }||1: ... by what was found while the user spoke'
'auto|WujiAutoKeyboard.swift|if rules.voice, IsSecureEventInputEnabled() { touched(byKey: false) }||kept though a password is asked for'
'auto|WujiAutoKeyboard.swift|== field.pid else { return elsewhere(WujiFocusAway) }|== field.pid else { return elsewhere(WujiFocusMoved) }|the slow look sends the keyboard away'
'auto|WujiAutoKeyboard.swift|touched(byKey: false)\n        let number|let number|a touch elsewhere changes nothing'
'auto|WujiAutoKeyboard.swift| { didSet { keyboard.isForPassword = rules.secret } }||2: the keyboard does not know that it is up for a password'
'auto|WujiAutoKeyboard.swift|if found.focus == WujiFocusStays { WujiAutoSecret(&self.rules, found.isPassword) }||2: ... nor that the focus has moved on to one'
'auto|WujiAutoKeyboard.swift|if let self { self.tellFocus(answered) } else { answered(nil, true) }|answered(nil, true)|2: nobody says what has the focus'
'auto|WujiAutoKeyboard.swift|seen?.isCertain == true && seen?.kind != WujiPassword|seen?.isCertain == true|2: ... nor that it is a password'
'auto|WujiAutoKeyboard.swift|seen?.isCertain == true && seen?.kind != WujiPassword|seen?.kind != WujiPassword|2: ... nor that it does not say what it is'
'auto|WujiAutoKeyboard.swift|maySwitch: visit.last == .noValue|maySwitch: true|2: ... nor that nobody answers'
'auto|WujiAutoKeyboard.swift|maySwitch: visit.last == .noValue|maySwitch: !visit.hung|T318 3: ... nor that nobody can say what has the focus'
'auto|WujiAutoKeyboard.swift|(error == .noValue ¦¦ error == .attributeUnsupported)|true|T318 3: a subrole that cannot be read makes an ordinary field'
'auto|WujiAutoKeyboard.swift|(error == .noValue ¦¦ error == .attributeUnsupported)|error == .noValue|T318 3: no switching in a field that knows no subroles'
'auto|WujiAutoKeyboard.h|if (focus == WujiFocusStays) a->gone = 0;|if (focus == WujiFocusStays) a->followed = false;|T324 2: a look finds the field, and the next one takes Return from under the finger'
'auto|WujiAutoKeyboard.swift|unsent ¦¦ keys.hasUnsentKeys|false|T318 2: a look takes Return from under the finger'
'auto|WujiAutoKeyboard.swift|unsent ¦¦ keys.hasUnsentKeys|keys.hasUnsentKeys|T318 2: ... or puts the keyboard away by what it was before the lift'
'auto|WujiAutoKeyboard.swift|unsent ¦¦ keys.hasUnsentKeys|keys.isTyping|T318 2: Backspace held on keeps the keyboard up'
'auto|WujiAutoKeyboard.swift|guard AXIsProcessTrusted(), isUnlocked, front|guard AXIsProcessTrusted(), front|programs are asked while the screen is locked'
'auto|WujiAutoKeyboard.swift|field.window, with: old, number: next, leave: leave) }) { [weak self] made|field.window, with: nil, number: old?.number ?? next, leave: leave) }) { [weak self] made|what a program agreed to first is lost when it agrees to more'
'auto|WujiAutoKeyboard.swift|if number == 0 { return later(0) { [weak self] in self?.focusMoved() } }||T328: a program that was stuck tells of the field, and nobody hears it'
'auto|WujiAutoKeyboard.swift|        WujiAutoSecret(&rules, field.isPassword)\n||T328: up for another field than the one tapped, as if it were that one'
'auto|WujiAutoKeyboard.h|WujiLongestMove = 2.5|WujiLongestMove = 25|T328: up long after the tap'
'auto|WujiAutoKeyboard.h|now - a->tapped > WujiLongestMove|a->tapped && now - a->tapped > WujiLongestMove|T328: up though nobody has tapped'
'window|OPDRotationWindowAdapter.swift|guard sameMain, isEnabled|guard isEnabled|T337: an external display becomes the main one, and that counts as a turn'
'window|OPDRotationWindowAdapter.swift|== .success, found > 0 { return }|== .success, found > 0 {}|T337: a window on the external display is fetched'
'window|OPDRotationWindowAdapter.swift|if !CGDisplayBounds(CGMainDisplayID()).contains(middle),\n           CGGet|if CGGet|T337: a window on the display that has turned is taken for one elsewhere'
'window|OPDRotationWindowAdapter.swift|{ $0.name == title }|{ $0.name != title }|T337: the size of another window of the same program'
'window|OPDRotationWindowAdapter.swift|            validSnap = snap\n|            validSnap = nil\n|T337: what was there before the turn is not used'
)
one() {
    local number=$1 test file from to what r; IFS='|' read -r test file from to what <<< "$2"
    from=${from//'\n'/$'\n'} to=${to//'\n'/$'\n'} from=${from//¦/|} to=${to//¦/|}
    local dir=$work/$number; mkdir "$dir" "$dir/build"; cp -R Keyboard tests ./*.swift ./*.h "$dir"
    cd "$dir"
    FROM=$from TO=$to perl -0pi -e '$n = s/\Q$ENV{FROM}\E/$ENV{TO}/g; die "$n times\n" if $n != 1' "$file" 2> why || { echo "FAIL $what: the line is there $(cat why)"; return 1; }
    [ "$dry" != --dry ] || { echo "there: $what"; return 0; }
    local header=WujiFnKey.h sources="Keyboard/*.swift OPDTouchBridge.swift WujiRotation.swift" name
    case $test in hid) name=hid_send_test;; ui) name=kbd_ui_render_test;; lock) name=lock_screen_test;; auto) name=auto_keyboard_test;; window) name=window_adapter_test;; esac
    local real=
    if [ "$test" = auto ]; then header=WujiHid.h sources=build/faked.swift real=WujiAutoKeyboard.swift; fi
    if [ "$test" = window ]; then sources="OPDInteractionCore.swift build/faked.swift" real=OPDRotationWindowAdapter.swift; fi
    [ -z "$real" ] || perl -pe "$(sed -n "s/^ *perl -pe '\(.*\)' .*/\1/p" "$OLDPWD/build.sh")" $real > build/faked.swift
    swiftc -target $target -parse-as-library -import-objc-header $header $sources tests/$name.swift -o build/test > out 2>&1 || { echo "FAIL $what: does not compile, see $dir/out"; return 1; }
    build/test build/shots > out 2>&1; r=$?
    [ $r != 0 ] || { echo "FAIL $what: not noticed"; return 1; }
    { [ $r = 1 ] && grep -q '^FAIL' out; } || { echo "FAIL $what: the test itself broke off with status $r, see $dir/out"; return 1; }
    echo "noticed: $what ($(grep -m1 FAIL out | cut -c1-110))"
}
mkdir "$work/OPDUnlock"; cp ../OPDUnlock/*.h "$work/OPDUnlock"   # beside the copies, and once: they are made four at a time
bad=0 todo=()
for ((i = part; i < ${#breaks[@]}; i += parts)); do todo+=("$i"); done
for ((i = 0; i < ${#todo[@]}; i += 4)); do
    ids=()
    for j in "${todo[@]:i:4}"; do one "$j" "${breaks[j]}" & ids+=($!); done
    for id in "${ids[@]}"; do wait "$id" || bad=1; done
done
[ $bad = 0 ] && echo "PASS: ${#todo[@]} breaks" || echo "FAIL"
echo "copies: $work"
exit $bad
