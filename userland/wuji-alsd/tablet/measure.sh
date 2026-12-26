#!/bin/bash
# On the tablet, as root:
#   measure.sh watch [S]          for S seconds (50), a line for each display, one or two a second; a dash: not there
#   measure.sh state              what to compare before and after
#   measure.sh set LEVEL|on|off   the slider, 0 to 1, as if it was just let go; or the switch for automatic brightness
#   measure.sh shades LEVEL       at this brightness black, gray, white, black; not with wuji-alsd running
#   measure.sh levels SHADE       the screen this shade, 0 black to 100 white, at brightness .35 .6 .9 .35; the same
#   measure.sh auto SHADE         the screen this shade for 50 s, brightness left to the system; with wuji-alsd running
# set and the last three are about the built-in display, which has to be the only one. shades and levels put the slider back. The last three
# end with VERIFIED, or with UNVERIFIED and what was missing where; without either they did not get to the end.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }
values() {                              # KEY ...: a line for each display, in or out, then its values
    ${DIAG:-/usr/libexec/corebrightnessdiag status-info} | perl -ne '
        BEGIN {@keys = splice @ARGV; $any = join "|", "builtIn", @keys}
        $top = $1 if /^\t<key>(\w+)/;
        push @all, {} if $top eq "CBDisplays" && /^\t\t<key>/;
        $all[-1]{$key} //= defined $1 ? sprintf "%.7g", $1 : $2 eq "true" ? 1 : 0 if $key && m{<(?:integer|real)>([-\d.e+]+)<|<(true|false)/>};
        $key = @all && m{<key>($any)</key>} ? $1 : "";
        END {@all = grep {defined $_->{builtIn}} @all or print "no answer\n";
            print join(" ", $_->{builtIn} ? "in" : "out", map {$_ // "-"} @$_{@keys}), "\n" for @all}' "$@"
}
only() {                                # KEY: of the built-in display, when there is no other
    local line
    line=$(values "$1")
    [[ $line =~ ^in\ ([-0-9.]+)$ ]] && [ "${BASH_REMATCH[1]}" != - ] || fail "no $1 of one built-in display alone: $line"
    echo "${BASH_REMATCH[1]}"
}
watch() {
    local end=$(($(date +%s) + $1)) lux
    echo "time milli-lux samples display nits system-lux slider available enabled"
    while [ "$(date +%s)" -lt "$end" ]; do
        lux=$(sysctl -n kern.wuji_lux 2> /dev/null) || lux='- -'
        values DisplayNitsKey AggregatedLux DisplayServicesBrightness CBAutoBrightnessAvailable CBAutoBrightnessEnabled 2> /dev/null |
            sed "s/^/$(date +%T) $lux /" || true
        sleep 0.2
    done
}
slider() {
    local id
    id=$(only CBDisplayInfoDisplayID)
    osascript -l JavaScript "$here/bright.js" "$id" "$1"
}
shade() {                               # SECONDS SHADE
    local uid
    uid=$(stat -f %u /dev/console)
    [ "$uid" != 0 ] || fail "nobody is logged in"
    ! ioreg -n Root -d 1 | grep '"CGSSessionScreenIsLocked"=Yes' > /dev/null || fail "the screen is locked"
    launchctl asuser "$uid" sudo -u "#$uid" osascript -l JavaScript "$here/shade.js" "$@" 2>&1
}
missing=
segment() {                             # NAME SHADE SETTLE [auto]: a shade, SETTLE seconds that do not count, 11 that do, and whether they can
    local rows shown=1 sum
    shade $(($3 + 13)) "$2" &
    watch "$3"
    rows=$(watch 11)
    ! wait $! || shown=
    echo "$rows"
    sum=$(awk -v auto="${4:-}" -v shown="$shown" '
        $4 == "in" && ($2 $3 $5) ~ /^[0-9.]+$/ && (!auto || $6 != "-") {
            if (!n++) {first = $3; low = $5}
            last = $3; lux += $2 / 1000; nits += $5; if ($5 < low) low = $5; if ($5 > high) high = $5; if ($8 $9 != "11") off = 1}
        END {if (n) printf "%.1f lux, %.1f nits (%.1f to %.1f), %d lines", lux / n, nits / n, low, high, n
            printf "|"; if (shown) printf " no shade,"; if (n < 10) printf " %d good lines,", n
            if (last <= first) printf " no new samples,"; if (auto && off) printf " not available or off,"}' <<< "$rows")
    echo "MEAN $1: ${sum%|*}"
    [ -z "${sum#*|}" ] || missing="$missing
UNVERIFIED: $1:${sum#*|}"
}
alone() {                               # the brightness as it is, for as long as this runs
    ! pgrep -x wuji-alsd > /dev/null || fail "wuji-alsd is running"
    before=$(only DisplayServicesBrightness)
    trap 'slider "$before"' EXIT
}
verdict() {
    if [ -n "${before:-}" ]; then trap - EXIT; slider "$before"; fi
    [ -z "$missing" ] || { echo "${missing#?}"; exit 1; }
    echo VERIFIED
}
case "${1:-}" in
watch) watch "${2:-50}" ;;
state)
    echo "display slider nits auto-available auto-enabled true-tone night-shift curve-at-0 curve-at-262"
    values DisplayServicesBrightness DisplayNitsKey CBAutoBrightnessAvailable CBAutoBrightnessEnabled ColorAdaptationEnabled \
        BlueLightReductionFactor Backlight1 Backlight2 ;;
set) slider "${2:?}" ;;
shades) alone; slider "${2:?}"; for x in 0 50 100 0; do segment "shade $x" $x 2; done; verdict ;;
levels) alone; for x in .35 .6 .9 .35; do slider $x; segment "level $x" "${2:?}" 2; done; verdict ;;
auto)
    pgrep -x wuji-alsd > /dev/null || fail "wuji-alsd is not running"
    only DisplayNitsKey > /dev/null
    segment "shade $2" "${2:?}" 36 auto; verdict ;;
*) sed -n '2,/^set /p' "$0" | sed '$d'; exit 64 ;;
esac
