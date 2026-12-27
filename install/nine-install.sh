#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Run on the unlocked tablet as root. The addon must already be active.
#   bash nine-install.sh install NINE-DATA.tgz SHA256
#   bash nine-install.sh status | clean | rollback
# clean withdraws just this release's data. rollback restores the previous data and input sources.
# If macOS asks to allow the old input method, click Allow and repeat rollback to verify the selection.
set -uo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
KEYBOARD_HASH=a0acca3863ba46fe3f95d73e604024e03124f1db
RIME_HASH=834a1a735d7043b45149b30d67b2a3645f81e766
LUA_HASH=a23140b3c49328c65ae98705655aea204ca80525
ID=org.unixnu.inputmethod.OPDRime ABC=com.apple.keylayout.ABC
DATA=${DATA:-/Library/Application Support/WujiTouch} APP=${APP:-/Applications/WujiTouch.app} TRASH=${TRASH:-/usr/bin/trash}
no() { echo "NOT $*"; exit 1; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }
as() { launchctl asuser "$u" sudo -H -u "#$u" "$@"; }
user_context() {
    [ "$(id -u)" = 0 ] || no "需要 root 权限"
    u=$(stat -f %u /dev/console) && [ "$u" -ge 500 ] 2>/dev/null || no "没有人登录"
    H=$(as sh -c 'echo "$HOME"') || no "读不到用户目录"
    case $H in /*) ;; *) no "用户目录无效" ;; esac
    USER_APP="$H/Library/Application Support/WujiTouch"
    WORDS="$USER_APP/words" OLD_RIME="$H/Library/RimeOPD"
    SAVE="$DATA/.nine-before-$u" SERVICE="gui/$u/org.unixnu.wuji-touch"
    local tool="$H/Library/Input Methods/OPDInputMethod.app/Contents/MacOS/ime-tool"
    if [ -z "${TIS_TOOL:-}" ] && [ -x "$tool" ]; then TIS_TOOL=$tool; fi
}
pid() { launchctl print "$SERVICE" | awk '$1=="pid" && $2=="=" && $3+0>0 {p=$3; ++n} END {if(n==1) print p; else exit 1}'; }
restart() {
    local a b
    a=$(pid) && launchctl kickstart -k "$SERVICE" && sleep 3 && b=$(pid) && [ "$b" != "$a" ]
}
lock_state() {
    local raw
    [ "$(stat -f %u /dev/console)" = "$u" ] || return 1
    raw=$(ioreg -n Root -d1 -w0) || return 1
    case "$raw" in
        *'"CGSSessionScreenIsLocked"=Yes'*) echo locked ;;
        *'"CGSSessionScreenIsLocked"=No'*) echo unlocked ;;
        *'"CGSSessionScreenIsLocked"'*) return 1 ;;
        # A login session that has never been locked has no such key at all.
        *'"kCGSSessionOnConsoleKey"=Yes'*) case "$raw" in *'"IOConsoleLocked" = No'*) echo unlocked ;; *) return 1 ;; esac ;;
        *) return 1 ;;
    esac
}
unlocked() { [ "$(lock_state)" = unlocked ] || no "屏幕锁着、用户变更或会话状态不可读"; }
identity() { [ ! -L "$1" ] && stat -f '%d:%i' "$1"; }
matches() { local expected got; expected=$(cat "$2") && got=$(identity "$1") && [ -n "$expected" ] && [ "$got" = "$expected" ]; }
# macOS renamex_np(..., RENAME_EXCL): even a concurrently created empty directory is a conflict.
move_new() {
    local from=$1 to=$2; shift 2
    "$@" osascript -l JavaScript - "$from" "$to" <<'JXA'
function run(a) {
  ObjC.bindFunction("renamex_np", ["int", ["char*", "char*", "unsigned int"]]);
  if ($.renamex_np(a[0], a[1], 4) !== 0) throw Error("exclusive rename failed");
}
JXA
}
check_code() {
    local desc got
    if ! desc=$(codesign --verify --strict --verbose=2 "$1" 2>&1); then
        printf '%s\n' "$desc" | sed -n '/^file added: /p' >&2
        # The addon overlays the old bundle. This release ships the engine outside the app.
        if [ "$1" = "$APP" ] && exists "$1/Contents/Resources/engine"; then
            (cd "$1" && find Contents/Resources/engine ! -type d -print) >&2
        fi
        no "$3 签名无效。${desc%%$'\n'*}"
    fi
    desc=$(codesign -dvvv "$1" 2>&1) || no "$3 签名详情读取失败。${desc%%$'\n'*}"
    got=$(printf '%s\n' "$desc" | sed -n 's/^CDHash=//p')
    [ "$got" = "$2" ] || no "$3 的 CDHash 不符，预期 $2，读到 ${got:-空}。${desc%%$'\n'*}"
}
check_app() {
    local bin="$APP/Contents/MacOS/WujiTouch"
    [ -f "$bin" ] || no "未找到键盘程序"
    if grep -q "org.unixnu.wuji-touch.engine-check" "$bin"; then no "镜像里的键盘是调试版"; fi
    check_code "$APP" "$KEYBOARD_HASH" WujiTouch
}
check_libs() {
    check_code "$1/librime.1.dylib" "$RIME_HASH" librime
    check_code "$1/rime-plugins/librime-lua.dylib" "$LUA_HASH" librime-lua
}

# Same interface as T413 ime-tool. No registration, no changes to non-legacy sources except explicit selection.
tis() {
    if [ -n "${TIS_TOOL:-}" ]; then as "$TIS_TOOL" "$@"; return; fi
    as osascript -l JavaScript - "$1" "${2:-}" <<'JXA'
function run(args) {
  ObjC.import("Carbon");
  function get(s, k) {
    var r = $.TISGetInputSourceProperty(s, k);
    var val = r && ObjC.castRefToObject(r);
    if (!val || ObjC.unwrap(val) == null) throw Error("missing TIS property");
    return val;
  }
  function id(s) { return get(s, $.kTISPropertyInputSourceID).js; }
  var cmd = args[0], rows = [];
  if (cmd === "current") return id($.TISCopyCurrentKeyboardInputSource());
  var list = ObjC.castRefToObject($.TISCreateInputSourceList(null, true));
  for (var i=0; i<list.count; i++) {
    var s = list.objectAtIndex(i), name = id(s);
    if (cmd === "list") {
      if (get(s,$.kTISPropertyInputSourceCategory).js !== ObjC.castRefToObject($.kTISCategoryKeyboardInputSource).js) continue;
      rows.push([+get(s,$.kTISPropertyInputSourceIsSelected).boolValue,+get(s,$.kTISPropertyInputSourceIsEnabled).boolValue,name].join(" "));
    } else if (name === args[1]) {
      var rc = cmd === "disable" ? $.TISDisableInputSource(s) : cmd === "enable" ? $.TISEnableInputSource(s) : cmd === "select" ? $.TISSelectInputSource(s) : -50;
      if (rc !== 0) throw Error(cmd+" failed, OSStatus "+rc);
      return;
    }
  }
  if (!rows.length) throw Error("no input sources");
  return rows.join("\n");
}
JXA
}
ours() { [[ $1 == "$ID"* ]]; }
now() { local v; v=$(tis current) && [[ $v =~ ^[^[:space:]?]+$ ]] && echo "$v"; }
legacy_flags() {
    local list
    list=$(tis list) && [ -n "$list" ] || return 1
    printf '%s\n' "$list" | awk -v id="$ID" '
        $1!~/^[01]$/ || $2!~/^[01]$/ || $3=="" || $3=="?" {exit 1}
        index($3,id)==1 {if(NF!=3 || seen[$3]++) exit 1; on[$3]=$2}
        # The system goes on calling a mode enabled after its input method has been disabled.
        END {for(s in on) print s, (id in on && !on[id] ? 0 : on[s])}' | LC_ALL=C sort
}
# ime-tool writes its OSStatus to stdout even on failure.
change_source() {
    local detail
    detail=$(tis "$@" 2>&1) || { echo "$1 $2 失败。${detail%%$'\n'*}" >&2; return 1; }
}
turn() { change_source select "$1" && sleep 1 && [ "$(now)" = "$1" ]; }
set_flag() {
    local flags action=disable
    [ "$2" != 1 ] || action=enable
    flags=$(legacy_flags) || return 1
    grep -Fqx "$1 $2" <<< "$flags" && return 0
    change_source "$action" "$1" && sleep 0.3 && flags=$(legacy_flags) || return 1
    grep -Fqx "$1 $2" <<< "$flags" && return 0
    # macOS can accept an enable request and wait for permission on the console.
    if [ "$2" = 1 ] && grep -Fqx "$1 0" <<< "$flags"; then return 2; fi
    echo "$action $1 回读未得到 $2" >&2
    return 1
}
off() {
    local before cur id on
    before=$(cat "$SAVE/current") && cur=$(now) && [ "$before" = "$cur" ] || return 1
    if ours "$cur"; then turn "$ABC" || return 1; fi
    while read -r id on; do
        [ "$on" != 1 ] || set_flag "$id" 0 || return 1
    done < "$SAVE/disable"
    disabled || return 1
    pkill -u "$u" -x OPDInputMethod >/dev/null || true
    inactive
}
disabled() {
    local cur flags
    cur=$(now) && ! ours "$cur" && flags=$(legacy_flags) && ! grep -q ' 1$' <<< "$flags"
}
inactive() {
    local i rc
    disabled || return 1
    for ((i=0;i<12;i++)); do
        pgrep -u "$u" -x OPDInputMethod >/dev/null; rc=$?
        case $rc in 1) return 0;; 0) sleep 0.5;; *) return 1;; esac
    done
    return 1
}
restore_sources() {
    local was cur actual want on id
    was=$(cat "$SAVE/current") && cur=$(now) && want=$(cat "$SAVE/flags") || return 1
    while read -r id on; do [ "$on" != 1 ] || set_flag "$id" 1 || return $?; done < "$SAVE/flags"
    while read -r id on; do [ "$on" != 0 ] || set_flag "$id" 0 || return 1; done < "$SAVE/disable"
    actual=$(legacy_flags) && [ "$want" = "$actual" ] || return 1
    if ours "$was" && [ "$cur" = "$ABC" ]; then turn "$was" || return 1; cur=$was; fi
    [ "$(now)" = "$cur" ]
}

manifest() {
    if [ "${USE_PY_MANIFEST:-}" = 1 ]; then
        python3 -IB - "$1" <<'PY'
import json, re, sys
m=json.load(open(sys.argv[1],encoding='utf-8'))
assert type(m['version']) is int and isinstance(m['files'],dict) and m['schema']=='t9'
print(m['version'])
for path,h in m['files'].items():
    assert re.fullmatch(r'[\w./+-]+',path) and re.fullmatch('[a-f0-9]{64}',h)
    print(h,path)
PY
    else
        osascript -l JavaScript - "$1" <<'JXA'
function run(a) {
  ObjC.import("Foundation");
  var data=$.NSData.dataWithContentsOfFile(a[0]);
  var m=JSON.parse($.NSString.alloc.initWithDataEncoding(data,$.NSUTF8StringEncoding).js);
  if (m.schema!=="t9" || typeof m.version!=="number" || typeof m.files!=="object") throw Error("manifest");
  var rows=[String(m.version)];
  Object.keys(m.files).forEach(function(f) {
    if (!/^[\w./+-]+$/.test(f) || !/^[0-9a-f]{64}$/.test(m.files[f])) throw Error("entry");
    rows.push(m.files[f]+" "+f);
  });
  return rows.join("\n");
}
JXA
    fi
}
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
verify_manifest() {
    local parsed f hash names got
    parsed=$(manifest "$1/manifest.json") || no "manifest.json 解析失败或方案不是 t9"
    [ "${parsed%%$'\n'*}" = 1 ] || no "manifest.json 版本不符"
    names=$(awk 'NR>1 {print $2}' <<< "$parsed") || no "清单不可读"
    for f in syllables.txt build/default.yaml build/t9.schema.yaml build/t9.prism.bin build/rime_ice.table.bin build/rime_ice.reverse.bin; do
        grep -Fxq "$f" <<< "$names" || no "清单缺少 $f"
    done
    while read -r hash f; do
        case "$f" in ''|/*|*..*) no "清单路径无效";; esac
        [ -s "$1/$f" ] && [ ! -L "$1/$f" ] && got=$(sha "$1/$f") && [ "$got" = "$hash" ] || no "词库文件校验失败 $f"
    done <<< "${parsed#*$'\n'}"
}
private_tree() {
    local unexpected
    unexpected=$(find "$1" ! -type d ! -type f -print) && [ -z "$unexpected" ]
}
safe_root() {
    local md owner
    owner=$(stat -f %u "$1") && md=$(stat -f %Lp "$1") && [ "$owner" = 0 ] && [[ $md =~ ^[0-7]+$ ]] && [ $((8#$md & 8#022)) = 0 ]
}
prepare() {
    local p actual
    unlocked
    check_app
    actual=$(sha "$1") && [ "$actual" = "$2" ] || no "数据包的 sha256 不对"
    [ ! -L "$DATA" ] && mkdir -p "$DATA" && safe_root "$DATA" || no "数据目录不是 root 独占写入"
    STAGE=$(mktemp -d "$DATA/.nine-stage.XXXXXXXX") || no "无法创建数据暂存目录"
    tar -xzf "$1" -C "$STAGE" || no "数据包无法解开"
    private_tree "$STAGE" || no "数据包内含符号链接、特殊文件或不可读"
    check_libs "$STAGE/engine"
    verify_manifest "$STAGE/rime"
    chown -R 0:0 "$STAGE/engine" "$STAGE/rime" && chmod -R go-w,a+rX "$STAGE/engine" "$STAGE/rime" || no "设置数据权限失败"
    for p in engine engine/librime.1.dylib engine/rime-plugins engine/rime-plugins/librime-lua.dylib rime rime/manifest.json; do
        safe_root "$STAGE/$p" || no "数据权限不对"
    done
    mv "$STAGE/rime/manifest.json" "$STAGE/manifest.json" || no "无法隔离引擎清单"
}
# Save the identity of every directory before renaming. An unexpected name is never a replacement target.
backup() {
    local p flags selected
    exists "$WORDS" && no "用户词目录冲突，未改动两边"
    exists "$DATA/rime/manifest.json" && no "已有未登记的词库，先确认来源"
    selected=$(now) && flags=$(legacy_flags) || no "查不到原输入法或启用状态"
    if ours "$selected"; then grep -Fxq "$selected 1" <<< "$flags" || no "当前输入法状态不一致"; fi
    mkdir -m 700 "$STAGE/before" && printf '%s\n' "$selected" > "$STAGE/before/current" &&
        printf '%s\n' "$flags" > "$STAGE/before/flags" &&
        LC_ALL=C sort -r "$STAGE/before/flags" > "$STAGE/before/disable" || no "记不下输入法原状"
    for p in engine rime; do
        if exists "$DATA/$p"; then
            [ -d "$DATA/$p" ] && identity "$DATA/$p" > "$STAGE/before/original-$p" || no "数据目录冲突"
        fi
        identity "$STAGE/$p" > "$STAGE/before/new-$p" || no "读不到暂存目录"
    done
    move_new "$STAGE/before" "$SAVE" || no "已有安装记录，未改输入法"
    PENDING=1
}
copy_words() {
    local src name bad
    [ ! -L "$USER_APP" ] && as mkdir -p "$USER_APP" || no "创建用户目录失败"
    WSTAGE=$(as mktemp -d "$USER_APP/.nine-words.XXXXXXXX") || no "创建用户词暂存目录失败"
    if exists "$OLD_RIME"; then
        [ -d "$OLD_RIME" ] && [ ! -L "$OLD_RIME" ] && as test -r "$OLD_RIME" && as test -x "$OLD_RIME" || no "无法读旧词库"
        for src in "$OLD_RIME"/*.userdb "$OLD_RIME"/*.userdb.txt "$OLD_RIME/user.yaml" "$OLD_RIME/installation.yaml"; do
            exists "$src" || continue
            name=${src##*/}
            private_tree "$src" || no "旧词库中有链接或不可读文件"
            as cp -R "$src" "$WSTAGE/$name" || no "复制用户词失败"
            as diff -qr "$src" "$WSTAGE/$name" >/dev/null || no "用户词副本与原件不同"
        done
    fi
    inactive || no "旧输入法状态变化，停止迁移"
    unlocked
    identity "$WSTAGE" > "$SAVE/new-words" || no "无法识别用户词副本"
    move_new "$WSTAGE" "$WORDS" as && matches "$WORDS" "$SAVE/new-words" || no "用户词目录冲突，原件和已有目录都保留"
    WSTAGE=
}
publish() {
    local p
    for p in engine rime; do
        if [ -f "$SAVE/original-$p" ]; then
            matches "$DATA/$p" "$SAVE/original-$p" && move_new "$DATA/$p" "$SAVE/old-$p" || no "原 $p 已变化"
        fi
        move_new "$STAGE/$p" "$DATA/$p" && matches "$DATA/$p" "$SAVE/new-$p" || no "$p 发布冲突"
    done
    check_libs "$DATA/engine"
    matches "$WORDS" "$SAVE/new-words" && inactive || no "用户词目录或旧输入法发生变化"
    unlocked
    move_new "$STAGE/manifest.json" "$DATA/rime/manifest.json" || no "清单发布失败"
}
installed() {
    local cur
    check_app; check_libs "$DATA/engine"
    if [ "${PENDING:-0}" != 1 ]; then
        [ -s "$SAVE/installed" ] && ! exists "$SAVE/restored" && ! exists "$SAVE/clean" || no "安装记录未完成或已撤出，请核对后运行 rollback（会撤出九宫格数据）"
    fi
    verify_manifest "$DATA/rime"
    matches "$DATA/engine" "$SAVE/new-engine" && matches "$DATA/rime" "$SAVE/new-rime" && matches "$WORDS" "$SAVE/new-words" || no "安装记录与现有目录不匹配"
    inactive || no "旧输入法进程未退出、输入源仍启用或状态不可读"
    cur=$(pid) && now >/dev/null || no "键盘进程或输入法状态不可读"
}
withdraw() {
    local p
    for p in rime engine; do
        if matches "$DATA/$p" "$SAVE/new-$p" 2>/dev/null; then
            move_new "$DATA/$p" "$SAVE/withdrawn-$p" || return 1
        fi
    done
}
# Root over SSH may have no usable Trash. Never discard data or act as another user on a root backup.
trash_root() {
    "$TRASH" "$1" && ! exists "$1" && return 0
    echo "NOT root 无法将 $1 移入废纸篓。$2" >&2
    return 1
}
restore_data() {
    local p archived
    withdraw || return 1
    for p in engine rime; do
        if exists "$SAVE/old-$p"; then move_new "$SAVE/old-$p" "$DATA/$p" || return 1; fi
        if [ -f "$SAVE/original-$p" ]; then matches "$DATA/$p" "$SAVE/original-$p" || return 1; fi
    done
    if [ -f "$SAVE/withdrawn-rime/manifest.json" ] && ! restart; then
        restore_sources
        return 1
    fi
    # Keep newly learned words. They are never merged into or copied over the old user's dictionary.
    if matches "$WORDS" "$SAVE/new-words" 2>/dev/null; then
        archived="$USER_APP/words.after-nine-$(date +%Y%m%d%H%M%S)-$$"
        move_new "$WORDS" "$archived" as && matches "$archived" "$SAVE/new-words" || return 1
    fi
}
restore() {
    local source_rc=0 result=OK
    if [ -f "$SAVE/restored" ]; then trash_root "$SAVE" "原状已恢复，修复废纸篓后重跑 rollback"; return; fi
    [ -f "$SAVE/current" ] && [ -f "$SAVE/flags" ] && [ -f "$SAVE/disable" ] || return 1
    [ -f "$SAVE/awaiting-allow" ] || restore_data || return 1
    restore_sources || source_rc=$?
    if [ "$source_rc" = 2 ]; then
        touch "$SAVE/awaiting-allow" || return 1
        [ "$PENDING" != 1 ] || result="NOT 安装失败，"
        echo "$result 数据和用户词已回退。旧输入法尚未启用，请在屏幕上点允许，再运行 bash nine-install.sh rollback 核对输入法"
        return 0
    fi
    [ "$source_rc" = 0 ] && touch "$SAVE/restored" &&
        trash_root "$SAVE" "原状已恢复，修复废纸篓后重跑 rollback"
}
finish_install() {
    local rc=$?
    trap - EXIT HUP INT TERM
    if [ "$PENDING" = 1 ]; then
        restore || { [ -f "$SAVE/restored" ] || echo "NOT 回退尚未完成，安装记录保留，请运行 rollback"; rc=1; }
    fi
    if [ -n "$WSTAGE" ] && exists "$WSTAGE"; then
        as "$TRASH" "$WSTAGE" || { echo "NOT 用户词暂存目录移入废纸篓失败，原件保留"; rc=1; }
    fi
    if [ -n "$STAGE" ] && exists "$STAGE"; then trash_root "$STAGE" "保留暂存目录，先查 status，有未完成的安装记录请运行 rollback（会撤出九宫格数据）" || rc=1; fi
    exit "$rc"
}

install_nine() {
    user_context
    STAGE= WSTAGE= PENDING=0
    if [ "${1:-}" != rollback ] && [ -f "$SAVE/awaiting-allow" ]; then
        no "数据已回退，请在屏幕上点允许后运行 bash nine-install.sh rollback 核对旧输入法"
    fi
    case ${1:-} in
    install)
        [ $# = 3 ] && [ -f "$2" ] || no "用法为 install NINE-DATA.tgz SHA256"
        trap finish_install EXIT
        trap 'exit 1' HUP INT TERM
        prepare "$2" "$3"
        if exists "$SAVE"; then
            ! exists "$SAVE/restored" && [ -f "$SAVE/installed" ] && [ "$(cat "$SAVE/installed")" = "$3" ] || no "上次安装未完成或版本不同，先运行 rollback（会撤出九宫格数据）"
            if [ -f "$SAVE/clean" ]; then
                inactive && matches "$WORDS" "$SAVE/new-words" || no "旧输入法进程或用户词状态异常"
                for part in engine rime; do
                    matches "$DATA/$part" "$SAVE/new-$part" 2>/dev/null && continue
                    matches "$SAVE/withdrawn-$part" "$SAVE/new-$part" && move_new "$SAVE/withdrawn-$part" "$DATA/$part" || no "恢复数据冲突，先运行 rollback（会撤出九宫格数据）"
                done
                trash_root "$SAVE/clean" "数据已移回，修复废纸篓后重跑 install" || exit 1
            fi
        else
            backup
            off || no "旧输入法进程未退出或逐项停用、回读失败"
            copy_words
            publish
        fi
        installed
        restart || no "键盘进程重启失败或 PID 没变"
        installed
        if [ "$PENDING" = 1 ]; then printf '%s\n' "$3" > "$SAVE/installed" || no "记不下安装结果"; fi
        PENDING=0
        finished_stage=$STAGE; STAGE=
        trash_root "$finished_stage" "数据已安装。先运行 bash nine-install.sh status，核对通过后可用 --verify-only" || exit 1
        echo "OK 已核对键盘、双库、用户词、输入源及重启结果" ;;
    status)
        unlocked; installed
        echo "OK 已安装，运行状态正常" ;;
    rollback)
        unlocked
        if ! exists "$SAVE"; then echo "OK 没有待回退的安装记录"; return; fi
        restore || { [ ! -f "$SAVE/restored" ] || exit 1; no "回退未完成，保留安装记录，请重跑 rollback"; }
        [ -f "$SAVE/awaiting-allow" ] || echo "OK 已核对原数据和输入源，新学词另存，保留后来手动选择的输入法" ;;
    clean)
        unlocked
        [ -f "$SAVE/installed" ] && ! exists "$SAVE/restored" || no "没有本次安装的记录"
        withdraw && ! exists "$DATA/rime" && ! exists "$DATA/engine" && touch "$SAVE/clean" && restart || no "数据撤出未完成，保留安装记录"
        echo "OK 已撤出键盘数据，保留回退记录和用户词" ;;
    *) no "请选择 install、status、clean 或 rollback" ;;
    esac
}
if [ "${BASH_SOURCE[0]}" = "$0" ]; then install_nine "$@"; fi
