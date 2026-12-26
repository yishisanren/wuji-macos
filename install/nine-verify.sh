#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# On the tablet, with the intended addon already booted and the screen unlocked in landscape:
#   bash nine-verify.sh NINE-DATA.tgz SHA256 [--only SEGMENT]
#   bash nine-verify.sh --verify-only [--only SEGMENT]   (or just --only SEGMENT)
# Estimated per segment, plus ~15s setup and restore. Each can start on its own.
#   switch    50 round trips between faces, 1-3 min
#   password  20 password round trips and composition resets, 1-3 min
#   mode      10 portrait/docked and landscape/floating round trips, 1-2 min
#   lock      10 locks and manual unlocks from a password field, ~3-6 min
#   lock-password  1 manual unlock, tap the same password with keyboard initially hidden
#   learn     train and check after relaunch, ~30-120s (longer for heavily trained words)
# Install alone (~10s): bash nine-install.sh install NINE-DATA.tgz SHA256
# Keep Safari in front. Unlock manually only after the script has seen the lock.
# No screenshots, tap locations, typed values, or password contents are recorded.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
. "$here/nine-install.sh"
N_SWITCH=${N_SWITCH:-50} N_PW=${N_PW:-20} N_MODE=${N_MODE:-10} N_LOCK=${N_LOCK:-10} N_LOCK_PW=${N_LOCK_PW:-1}
for n in "$N_SWITCH" "$N_PW" "$N_MODE" "$N_LOCK" "$N_LOCK_PW"; do
    [[ $n =~ ^(0|[1-9][0-9]{0,2})$ ]] || no "次数须为 0 至 999 的整数"
done
if [ "${SKIP_LOCK:-0}" = 1 ]; then N_LOCK=0; N_LOCK_PW=0; fi
only=all archive= digest=
case ${1:-} in
    --verify-only) shift ;;
    --only) ;;
    *) [ $# -ge 2 ] && [ -f "$1" ] || no "需要数据包及 SHA256，已安装请用 --verify-only"
       archive=$1; digest=$2; shift 2 ;;
esac
if [ $# != 0 ]; then
    [ $# = 2 ] && [ "$1" = --only ] || no "分段用法为 --only 段名"
    case $2 in switch|password|mode|lock|lock-password|learn) only=$2 ;; *) no "段名应为 switch、password、mode、lock、lock-password 或 learn" ;; esac
fi
selected() { [ "$only" = all ] || [ "$only" = "$1" ]; }
selected switch || N_SWITCH=0
selected password || N_PW=0
selected mode || N_MODE=0
selected lock || N_LOCK=0
selected lock-password || N_LOCK_PW=0
PREF=org.unixnu.wuji-touch
PREFS=(KbdFloatingMode KbdWantsNine KbdAutoShow KbdAutoLog)
# Distinguish absent keys from a failed query. Never write back a whole preference domain.
prefs() {
    as defaults export "$PREF" - | osascript -l JavaScript -e '
    ObjC.import("Foundation");
    var input=$.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
    var p=$.NSPropertyListSerialization.propertyListWithDataOptionsFormatError(input,0,null,null);
    if (!p || p.isNil() || !p.isKindOfClass($.NSDictionary)) throw Error("invalid plist");
    ["KbdFloatingMode","KbdWantsNine","KbdAutoShow","KbdAutoLog"].map(function(k,i) {
      var v=ObjC.unwrap(p.objectForKey(k));
      if (v==null) return "absent";
      if (typeof v==="boolean") v=+v;
      if ((i===0 ? [0,1,2] : [0,1]).indexOf(v)<0) throw Error("preference");
      return v;
    }).join(" ")'
}
apply_prefs() {
    local values=$1 k v option state
    state=$(prefs) || return 1
    local old=($state) want=($values) i=0
    [ "${#old[@]}" = 4 ] && [ "${#want[@]}" = 4 ] || return 1
    for k in "${PREFS[@]}"; do
        v=${want[i]}
        if [ "${old[i]}" != "$v" ]; then
            if [ "$v" = absent ]; then as defaults delete "$PREF" "$k" || return 1
            elif [ "$i" = 0 ]; then as defaults write "$PREF" "$k" -int "$v" || return 1
            else
                option=NO; [ "$v" = 0 ] || option=YES
                as defaults write "$PREF" "$k" -bool "$option" || return 1
            fi
        fi
        i=$((i+1))
    done
    [ "$(prefs)" = "$values" ] && restart && [ "$(prefs)" = "$values" ]
}
screen() {
    as osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); var d=$.CGMainDisplayID(), size=$.CGDisplayBounds(d).size;
        [$.CGDisplayRotation(d),Math.round(size.width),Math.round(size.height)].join(" ")'
}
rotate() {
    # As wuji-curtain does before a turn by hand: WujiTouch notes the windows, else each turn here leaves Safari smaller.
    as notifyutil -p org.unixnu.wuji-touch.turning && sleep 0.15
    as osascript -l JavaScript - "$1" <<'JXA'
function run(a) {
  ObjC.import("CoreGraphics"); ObjC.import("Foundation");
  var b=$.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MonitorPanel.framework");
  if (!b.load) throw Error("MonitorPanel");
  var m=$.NSClassFromString("MPDisplayMgr").alloc.init, list=m.displays;
  if (+list.count!==1) throw Error("single tablet display required");
  var p=list.objectAtIndex(0);
  if (!p.respondsToSelector($.NSSelectorFromString("setOrientation:")) ||
      (p.respondsToSelector($.NSSelectorFromString("canChangeOrientation")) &&
       !ObjC.deepUnwrap(p.valueForKey("canChangeOrientation")))) throw Error("rotation unavailable");
  p.setValueForKey($.NSNumber.numberWithInt(+a[0]),"orientation");
  delay(2);
  // The object keeps the orientation it was read with; the display itself tells the new one.
  if ($.CGDisplayRotation($.CGMainDisplayID())!==+a[0]) throw Error("orientation unchanged");
}
JXA
}
read_screen() {
    local s
    s=$(screen) && [[ $s =~ ^(0|90|180|270)[[:space:]][1-9][0-9]+[[:space:]][1-9][0-9]+$ ]] || return 1
    read -r angle sw sh <<< "$s"
}

# Serve just this page and its anonymous heartbeats, as the console user.
start_server() {
    as /usr/bin/perl - "$page" "$marker" "$$" <<'PERL' &
use strict;
use warnings;
use IO::Socket::INET;
use IO::Select;
use Time::HiRes qw(time);
my ($dir, $tag, $owner) = @ARGV;
chdir $dir or die "page directory: $!";
open my $html, '<', 'index.html' or die "page: $!";
my $body = do { local $/; <$html> };
close $html;
my $http = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>0, Proto=>'tcp', Listen=>8) or die "listen: $!";
my $port = $http->sockport;
my $io = IO::Select->new($http);
my %buf;
my $last = 0;
$SIG{PIPE} = 'IGNORE';
sub publish {
    my ($file,$line) = @_;
    open my $f, '>', "$file.new" or die "write $file: $!";
    print $f "$line\n";
    close $f or die "close $file: $!";
    rename "$file.new", $file or die "publish $file: $!";
}
publish('port', $port);
while (!-e 'stop') {
    last if !kill(0,$owner) && $!{ESRCH};
    for my $s ($io->can_read(0.1)) {
        if ($s == $http) {
            my $client = $http->accept or next;
            $io->add($client);
            next;
        }
        my $n = sysread($s,my $part,8192);
        $buf{$s}.=$part if $n;
        next if $n && length($buf{$s}) < 8192 && $buf{$s} !~ /\r\n\r\n/;
        my $req = delete($buf{$s}) // '';
        my ($status,$data) = ('404 Not Found','');
        if ($req =~ /\r\nHost: 127\.0\.0\.1:$port\r\n/i) {
            if ($req =~ m{^GET /\Q$tag\E/ HTTP/1\.[01]\r\n}) {
                ($status,$data)=('200 OK',$body);
            } elsif ($req =~ m{^POST /\Q$tag\E/s/([1-9]\d{0,9})/(\d{13})/([rtpx])/(\d{1,9})/([YRN]) HTTP/1\.[01]\r\n}) {
                my ($tick,$stamp,$field,$count,$result)=($1,$2,$3,$4,$5);
                $status='409 Conflict';
                if ($tick > $last && abs(time()*1000-$stamp) <= 2000) {
                    publish('state', "$tag $tick $stamp $field $count $result");
                    $last=$tick;
                    $status='200 OK';
                }
            }
        }
        print $s "HTTP/1.1 $status\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ".length($data)."\r\n\r\n$data" if $n;
        $io->remove($s); close $s;
    }
}
PERL
    server=$!
    local n
    for ((n=0;n<80;n++)); do
        kill -0 "$server" 2>/dev/null || no "本机回环服务启动失败"
        if [ -s "$page/port" ]; then
            read -r port < "$page/port" && [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && return 0
            no "回环服务端口无效"
        fi
        sleep 0.05
    done
    no "等待回环服务超时"
}
stop_server() {
    [ -n "$server" ] || return 0
    as touch "$page/stop" || return 1
    wait "$server"
}
# Each observation needs a new heartbeat. Allow the next timer tick, never reuse a read.
page_state() {
    local n tag tick stamp extra reason="2 秒内没有新的测试页心跳"
    for ((n=0;n<40;n++)); do
        kill -0 "$server" 2>/dev/null || no "本机回环服务已退出"
        if [ -s "$page/state" ]; then
            read -r tag tick stamp active changed rank extra < "$page/state" &&
                [[ $tag = "$marker" && $tick =~ ^[1-9][0-9]{0,9}$ && $stamp =~ ^[0-9]{13}$ &&
                   $active =~ ^[rtpx]$ && $changed =~ ^[0-9]{1,9}$ && $rank =~ ^[YRN]$ && -z $extra ]] || no "测试页标记或心跳格式错误"
            (( tick >= last_tick )) || no "测试页心跳序号倒退"
            if (( tick > last_tick )); then
                last_tick=$tick
                [ "$rank" != N ] || no "测试页文字或密码框核对失败"
                if (( observed - stamp > 2000 )); then reason="测试页心跳超过 2 秒"; continue; fi
                if [ "$active" = x ]; then probe_error="测试页不在前台或失焦"; return 1; fi
                return 0
            fi
        fi
        sleep 0.05
    done
    no "$reason，已停止点按"
}

# Input stays in the page. Only focus, count and verdict travel over loopback.
open_page() {
    page=$(as mktemp -d "$H/Library/Caches/wj-nine.XXXXXXXX") || no "测试页目录创建失败"
    marker="WJ$RANDOM$RANDOM$$"
    as tee "$page/index.html" >/dev/null <<HTML || no "测试页写入失败"
<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width, initial-scale=1">
<style>*{box-sizing:border-box}body{display:flex;margin:0}textarea,input{margin:0;width:50vw;height:100vh;font-size:28px}</style>
<body tabindex="-1"><textarea autocomplete=off autocorrect=off spellcheck=false></textarea><input autocomplete=new-password type=password>
<script>
const t=document.querySelector('textarea'), p=document.querySelector('input'), rounds=$N_PW;
let good=true, last='', seq=0, first='', learned='', rank='Y', tick=0;
function state(){
  if(p.value.length!==0) good=false;
  const active=document.activeElement, f=!document.hasFocus()||document.hidden?'x':active===t?'t':active===p?'p':active===document.body?'r':'x';
  const status=good && t.value===last ? rank:'N';
  fetch('s/'+(++tick)+'/'+Date.now()+'/'+f+'/'+seq+'/'+status,{method:'POST',cache:'no-store'}).catch(()=>{});
}
function changed(){
  const v=t.value, plus=v.slice(last.length);
  if(!v.startsWith(last)||document.activeElement!==t) good=false;
  if(seq===0){ if(v!=='你好') good=false; }
  else if(seq<=rounds){ if(plus!==' ') good=false; }
  else if(!/^[\u3400-\u9fff]{1,3}$/.test(plus)) good=false;
  else if(seq===rounds+1) first=plus;
  else if(seq===rounds+2) { learned=plus; if(first===learned) good=false; }
  else rank=plus===learned?'Y':'R';
  seq++; last=v; state();
}
t.addEventListener('input',changed);
p.addEventListener('input',()=>{good=false;state()});
for(const event of ['focus','blur','focusin','focusout','visibilitychange','pageshow','resize']) addEventListener(event,()=>setTimeout(state,0),true);
document.body.focus(); state(); setInterval(state,150);
</script>
HTML
    as test -s "$page/index.html" || no "测试页为空"
    start_server
    as open -a Safari "http://127.0.0.1:$port/$marker/" || no "Safari 无法打开本次测试页"
    sleep 3
}

# Window names require screen recording permission. Use only public geometry and process IDs.
probe() {
    as osascript -l JavaScript - "$marker" "$keyboard_pid" "$1" <<'JXA'
function run(a) {
  ObjC.import("AppKit"); ObjC.import("CoreGraphics");
  function ensure(ok,why) { if (!ok) throw Error(why); }
  var app=$.NSWorkspace.sharedWorkspace.frontmostApplication;
  ensure(app && ObjC.unwrap(app.bundleIdentifier)==="com.apple.Safari","Safari 不在前台");
  var windows=ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1,0)));
  ensure(Array.isArray(windows) && windows.length,"读不到窗口列表");
  var d=$.CGMainDisplayID(), size=$.CGDisplayBounds(d).size, sw=Math.round(size.width), sh=Math.round(size.height);
  var visible=windows.filter(function(w) {
    var f=w.kCGWindowBounds;
    ensure(f && typeof w.kCGWindowAlpha==="number" && typeof w.kCGWindowLayer==="number","窗口缺少范围、透明度或层级");
    // Safari keeps the password hint's own small window around, partly or wholly below the screen.
    return w.kCGWindowAlpha>0 && f.X<sw && f.Y<sh && f.X+f.Width>0 && f.Y+f.Height>0 && !(w.kCGWindowLayer>0 && f.Width>=sw && f.Height>=sh);
  });
  var page=visible.find(function(w) {return w.kCGWindowOwnerPID===app.processIdentifier && w.kCGWindowLayer===0 && w.kCGWindowBounds.Width>=500 && w.kCGWindowBounds.Height>=400;});
  ensure(page && page.kCGWindowNumber>0,"找不到 Safari 最前方的普通窗口");
  var angle=$.CGDisplayRotation(d), b=page.kCGWindowBounds;
  ensure(b.Width>=500 && b.Height>=400,"Safari 窗口太小");
  ensure(b.X>=-2 && b.Y>=-2 && b.X+b.Width<=sw+2 && b.Y+b.Height<=sh+2,"Safari 窗口超出屏幕");
  var panels=visible.filter(function(w){
    return w.kCGWindowOwnerPID===+a[1] && w.kCGWindowBounds.Width>260 && w.kCGWindowBounds.Height>140;
  });
  ensure(panels.length<=1,"同一键盘进程出现多个大窗口");
  var k=panels[0], g, face="down";
  function near(x,y) { return Math.abs(x-y)<=2; }
  if(k) {
    g=k.kCGWindowBounds;
    ensure(k.kCGWindowNumber>0,"键盘窗口号无效");
    ensure(g.X>=0 && g.Y>=0 && g.X+g.Width<=sw+2 && g.Y+g.Height<=sh+2,"键盘窗口超出屏幕");
    face=near(g.Width,352) && near(g.Height,258) ? "letters" : "panel";
    if(face==="panel" && sw>sh) {
      ensure(near(g.Width,sw*.35) && near(g.Height,sw*.35/1.27),"横屏键盘尺寸不符");
    } else if(face==="panel") {
      var main=$.NSScreen.mainScreen;
      if (!main || (main.isNil && main.isNil())) {
        var screens=$.NSScreen.screens;
        main=screens && screens.count ? screens.objectAtIndex(0) : null;
      }
      var width=main ? main.visibleFrame.size.width : sw;
      ensure(near(g.Width,Math.min(980,width-12)),"竖屏键盘宽度不符");
      ensure(near(g.Height,Math.min(Math.max(sh*.335,236),Math.min(336,sh*.36))),"竖屏键盘高度不符");
      ensure(near(g.X+g.Width/2,sw/2) && near(g.Y+g.Height,sh-6),"竖屏键盘未在底部居中");
    }
  }
  var action=a[2], x=0, y=0, target;
  if(action!=="read") {
    if(action==="text"||action==="password") {
      x=b.X+b.Width*(action==="text" ? .40 : .75);
      y=b.Y+Math.max(165,b.Height*.32);
      target=page;
    } else {
      ensure(!!k,"点键前键盘已收起");
      var keys={"6":[.704,.418],"4":[.269,.418],"2":[.487,.214],"space":[.50,.85]};
      if(action==="nine") {ensure(face==="letters","切九宫格前不是 26 键"); x=g.X+g.Width-135; y=g.Y+23;}
      else {
        ensure(face==="panel","操作九宫格时键盘仍是 26 键");
        if(action==="letters") {x=g.X+g.Width*.50; y=g.Y+19;}
        else if(action==="second") {x=g.X+128; y=g.Y+19;}
        else {ensure(keys[action],"不支持的按键"); x=g.X+g.Width*keys[action][0]; y=g.Y+g.Height*keys[action][1];}
      }
      target=k;
    }
    x=Math.round(x); y=Math.round(y);
    var top=visible.find(function(w){
      var f=w.kCGWindowBounds; return x>=f.X && x<f.X+f.Width && y>=f.Y && y<f.Y+f.Height;
    });
    ensure(x>0 && x<sw && y>0 && y<sh,"点按位置超出屏幕");
    ensure(top && top.kCGWindowNumber===target.kCGWindowNumber,"点按位置被其他窗口遮挡");
  }
  return [page.kCGWindowNumber,[b.X,b.Y,b.Width,b.Height].map(Math.round).join("_"),face,angle,sw,sh,x,y,Date.now()].join(" ");
}
JXA
}

observe() {
    local cur outcome p w frame v a b c tail
    unlocked
    p=$(pid) && [ "$p" = "$keyboard_pid" ] || no "键盘进程异常变化"
    probe_error=
    outcome=$(probe "$1" 2>&1) || {
        probe_error=${outcome%%$'\n'*}
        [ "${2:-}" = resume ] && return 1
        no "测试窗口、焦点、文字、键面或遮挡检查失败，已停止点按。$probe_error"
    }
    cur=$(now) || no "输入法读数缺失"
    read -r w frame face a b c x y observed tail <<< "$outcome"
    [[ $w =~ ^[1-9][0-9]*$ && $frame =~ ^-?[0-9]+_-?[0-9]+_[1-9][0-9]*_[1-9][0-9]*$ &&
       $face =~ ^(letters|panel|down)$ && $x =~ ^[0-9]+$ && $y =~ ^[0-9]+$ && $observed =~ ^[0-9]{13}$ && -z $tail ]] || no "窗口或键面读数缺失"
    [ "$a $b $c" = "$angle $sw $sh" ] || no "屏幕方向或尺寸已变"
    if ! page_state; then
        [ "${2:-}" = resume ] && return 1
        no "$probe_error，已停止点按"
    fi
    case $1 in read|text|password) ;; *) [ "$active" = t ] || no "点键前普通框已失焦" ;; esac
    [ "$w" = "${window:-$w}" ] && [ "$frame" = "${frame_was:-$frame}" ] || no "测试窗口已更换或移位"
    window=$w; frame_was=$frame
    [ "$rank" = Y ] || [ "$training" = 1 ] || no "首选与本次所学的词不同"
    if [ "$cur" != "$began" ]; then
        [ "$cur" = "$ABC" ] || no "系统输入法被意外切换"
        # Only a read while leaving a password field may wait for the system to switch back.
        if [ "$active" != p ]; then
            [ "$1" = read ] && [ "${2:-}" = returning ] && [ "$active" = t ] && return 1
            no "离开密码框后输入法未恢复"
        fi
    fi
    return 0
}
expect() {
    local n
    for ((n=0;n<24;n++)); do
        if ! observe read "${4:-}"; then sleep 0.2; continue; fi
        if [ "$active $face $changed" = "$1 $2 $3" ]; then return; fi
        [ "$changed" -le "$3" ] || no "测试页出现意外输入"
        sleep 0.2
    done
    no "等待焦点、键面或计数超时，预期 $1 $2 $3，读到 ${active:-空} ${face:-空} ${changed:-空}。$probe_error"
}
tap() {
    local before="$active $face $changed" sx sy short long detail waiting=
    if [ "$active" = p ] && [ "$1" = text ]; then waiting=returning; fi
    observe "$1"
    [ "$before" = "$active $face $changed" ] && [ "$x" -gt 0 ] && [ "$x" -lt "$sw" ] && [ "$y" -gt 0 ] && [ "$y" -lt "$sh" ] || no "点按前读数已变"
    sx=$((x*1000/sw)); sy=$((y*1000/sh))
    case $angle in
        0) short=$sx; long=$sy ;;
        90) short=$sy; long=$((1000-sx)) ;;
        180) short=$((1000-sx)); long=$((1000-sy)) ;;
        270) short=$((1000-sy)); long=$sx ;;
        *) no "未知屏幕角度" ;;
    esac
    detail=$(sysctl kern.wuji_tap=$(((long*20319/1000)<<15 | short*30479/1000)) 2>&1 >/dev/null) || no "点按失败。${detail%%$'\n'*}"
    sleep 0.15
    expect "$2" "$3" "$4" "$waiting"
}
compose() {
    local digit
    for digit; do tap "$digit" t panel "$changed"; done
}
changed_screen() {
    local w=$sh h=$sw
    unlocked
    rotated=1
    rotate "$1" && read_screen && [ "$angle $sw $sh" = "$1 $w $h" ] || no "转屏后的方向或宽高不对"
    frame_was=
    expect t panel "$changed"
}
wait_lock() {
    local result n
    for ((n=0;n<240;n++)); do
        result=$(lock_state) || no "锁屏状态不可读"
        [ "$result" != "$1" ] || return 0
        sleep 0.25
    done
    no "没有观察到预期的锁屏或解锁状态"
}
resume_password() {
    local previous=$changed n
    for ((n=0;n<20;n++)); do
        if observe read resume; then
            [ "$active $changed" = "p $previous" ] && [[ $face = down || $face = letters ]] || no "解锁时焦点、文字或键面不对"
            [ "$face" != "$1" ] || return 0
            [ "$face" = down ] || no "点回密码框前键盘已经弹出"
        fi
        sleep 0.25
    done
    no "解锁后 Safari 未恢复到本次测试页或键面未恢复为 $1。$probe_error"
}
restore_run() {
    local rc=$? failed=0
    trap - EXIT
    trap "" HUP INT TERM
    stop_server || { echo "NOT 本机回环服务未能正常退出"; failed=1; }
    if [ "$rotated" = 1 ]; then
        read_screen && { [ "$angle" = "$start_angle" ] || rotate "$start_angle"; } && read_screen &&
            [ "$angle $sw $sh" = "$initial" ] || failed=1
    fi
    if [ "$modified" = 1 ]; then apply_prefs "$original" || failed=1; fi
    if [ -n "$page" ]; then as "$TRASH" "$page" || { echo "NOT 当前用户无法将测试页目录移入废纸篓"; failed=1; }; fi
    if [ "$failed" = 1 ]; then echo "NOT 方向、偏好、重启或清理未能核实"; exit 1; fi
    if [ "$rc" != 0 ]; then
        if [ -n "$section" ]; then echo "NOT 中断在 $section，排除故障后用 --verify-only --only $section 复跑该段"; fi
        exit "$rc"
    fi
    if [ "$only" != all ]; then
        case "$only" in
            switch) [ "$N_SWITCH" -ge 50 ] ;;
            password) [ "$N_PW" -ge 20 ] ;;
            mode) [ "$N_MODE" -ge 10 ] ;;
            lock) [ "$N_LOCK" -ge 10 ] ;;
            lock-password) [ "$N_LOCK_PW" -ge 1 ] ;;
            learn) true ;;
        esac || { echo "PARTIAL 单段 $only 次数不足或有跳过"; exit 2; }
        echo "OK 单段 $only 已核对，其余段和人工项未验"
        exit 0
    fi
    echo "逐项核实了键面往返 $N_SWITCH 次、密码框进出 $N_PW 次、解锁点普通框 $N_LOCK 次、解锁点回密码框 $N_LOCK_PW 次、横竖与停靠悬浮往返 $N_MODE 次。"
    echo "核实了普通框写入、密码框空白、返回后空格未带出旧词、重启后新学词仍排第一和偏好恢复。"
    echo "待人工核验：Safari、备忘录、文本编辑、终端、代码编辑器各至少 100 字逐字比对，另与第 23 包对照 26 键行为和手感。"
    if [ "$N_SWITCH" -lt 50 ] || [ "$N_PW" -lt 20 ] || [ "$N_MODE" -lt 10 ] || [ "$N_LOCK" -lt 10 ] || [ "$N_LOCK_PW" -lt 1 ]; then
        echo "PARTIAL 次数不足或有跳过，不能判定通过"; exit 2
    fi
    echo "OK 自动检查已完成，人工项尚未核验"
}
user_context
unlocked
if [ -n "$archive" ]; then
    bash "$here/nine-install.sh" install "$archive" "$digest" || no "安装或暂存清理未完成，见上方提示，未开始验收"
fi
installed
began=$(now) || no "当前输入法不可读"
read_screen && [ "$sw" -gt "$sh" ] || no "请在横屏下开始验收"
start_angle=$angle; initial="$angle $sw $sh"
original=$(prefs) && [[ $original =~ ^(absent|[012])([[:space:]](absent|[01])){3}$ ]] || no "无法读取原键盘偏好"
page= server= last_tick=0 modified=0 rotated=0 window= frame_was= section= training=0
trap restore_run EXIT
trap 'exit 1' HUP INT TERM
modified=1
apply_prefs "1 0 1 0" || no "准备验收偏好或重启失败"
keyboard_pid=$(pid) || no "键盘进程读数缺失"
open_page
expect r down 0 resume
tap text t letters 0
if selected switch; then section=switch; echo "开始 switch $N_SWITCH 次"; fi
for ((i=1;i<=N_SWITCH;i++)); do
    tap nine t panel 0
    tap letters t letters 0
done
if [ "$only" = switch ]; then exit 0; fi
section=
tap nine t panel 0
compose 6 4 4 2 6
tap space t panel 1
if selected password; then section=password; echo "开始 password $N_PW 次"; fi
for ((i=1;i<=N_PW;i++)); do
    compose 6 4
    tap password p letters "$changed"
    tap text t panel "$changed"
    # A stale composition would commit a word instead of one literal space.
    tap space t panel "$((changed+1))"
done
if selected mode; then section=mode; echo "开始 mode $N_MODE 次"; fi
for ((i=1;i<=N_MODE;i++)); do
    changed_screen "$(((start_angle+90)%360))"
    changed_screen "$start_angle"
done
for section in lock lock-password; do
    selected "$section" || continue
    rounds=$N_LOCK
    if [ "$section" = lock-password ]; then rounds=$N_LOCK_PW; fi
    echo "开始 $section $rounds 次"
    for ((i=1;i<=rounds;i++)); do
        tap password p letters "$changed"
        if [ "$section" = lock-password ]; then
            # Leave the field focused but remove the previous process's automatic restore.
            restart && keyboard_pid=$(pid) || no "密码框内重启失败或 PID 未变"
            installed
            expect p down "$changed"
        fi
        detail=$(as pmset displaysleepnow 2>&1 >/dev/null) || no "锁屏命令执行失败。${detail%%$'\n'*}"
        wait_lock locked
        echo "已观察到第 $i 次锁屏，请解锁"
        wait_lock unlocked
        if [ "$section" = lock-password ]; then resume_password down; else resume_password letters; fi
        sleep "${LOCK_SETTLE:-0}"      # a hand is not back at the page the moment the lock screen goes
        if [ "$section" = lock-password ]; then tap password p letters "$changed"; fi
        tap text t panel "$changed"
    done
done
selected learn || exit 0
section=learn; echo "开始 learn"
choose() { compose 6 4 2 6; tap "$1" t panel "$((changed+1))"; }
# Use 6426 rather than the frequent 64. Only the page compares words. A change at
# position two means we just reinforced a competitor. Counter it once before checking space.
choose space
training=1
for ((batch=1;batch<=16;batch++)); do
    for ((i=0;i<batch;i++)); do
        choose second
        if [ "$rank" != Y ]; then choose second; break; fi
    done
    choose space
    [ "$rank" = Y ] && break
done
[ "$rank" = Y ] || no "强化后目标词仍未成为首选"
training=0
choose space
choose space
sleep 1
restart && keyboard_pid=$(pid) || no "学词后的重启失败或 PID 未变"
installed
expect t down "$changed"
tap text t panel "$changed"
choose space
exit 0
