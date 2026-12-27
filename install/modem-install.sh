#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# sudo /bin/bash modem-install.sh install modem-firmware.tgz
# sudo /bin/bash modem-install.sh status
set -euo pipefail
BASE=${WUJI_ROOT:-}/private/var/ngpu/firmware/qcom
MODEM=$BASE/modem
no() { echo "NOT $*" >&2; exit 1; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }
safe_tree() {
    local unexpected
    [ -d "$1" ] && [ ! -L "$1" ] || return 1
    unexpected=$(find "$1" ! -type d ! -type f -print) && [ -z "$unexpected" ]
}
verify_tree() {
    local root=$1 listed actual
    [ -f "$root/modem/SHA256SUMS" ] && [ ! -L "$root/modem/SHA256SUMS" ] || return 1
    safe_tree "$root/modem" || return 1
    awk '
        NF != 2 || length($1) != 64 || $1 ~ /[^0-9a-f]/ ||
        $2 !~ /^modem\/[A-Za-z0-9_+.\/@-]+$/ || $2 ~ /\/\// || $2 ~ /(^|\/)\.\.?($|\/)/ { bad=1 }
        { p=$2; if (seen[p]++) bad=1 }
        $2 ~ /^modem\/modem\.[^\/]+$/ { a=1 }
        $2 ~ /^modem\/modem_dtb\.[^\/]+$/ { b=1 }
        $2 ~ /^modem\/ipa_fws\.[^\/]+$/ { c=1 }
        $2 ~ /^modem\/modem_pr\/.+/ { d=1 }
        $2 ~ /^modem\/modem_oem\/.+/ { e=1 }
        END { if (NR == 0 || bad || !a || !b || !c || !d || !e) exit 1 }
    ' "$root/modem/SHA256SUMS" || return 1
    (cd "$root" && shasum -a 256 -c modem/SHA256SUMS) >/dev/null 2>&1 || return 1
    listed=$(wc -l < "$root/modem/SHA256SUMS" | tr -d '[:space:]') || return 1
    actual=$(find "$root/modem" -type f ! -path "$root/modem/SHA256SUMS" ! -path "$root/modem/.package-sha256" | wc -l | tr -d '[:space:]') || return 1
    [ "$listed" -gt 0 ] && [ "$listed" = "$actual" ]
}
installed_tree() {
    local root=$1 sum
    verify_tree "$root" || return 1
    [ -f "$root/modem/.package-sha256" ] && [ ! -L "$root/modem/.package-sha256" ] || return 1
    sum=$(cat "$root/modem/.package-sha256") || return 1
    case $sum in ''|*[!0-9a-f]*) return 1 ;; esac
    [ ${#sum} = 64 ]
}
usage() { no "用法：install MODEM-FIRMWARE.tgz，或 status"; }
[ "$(id -u)" = 0 ] || no "需要 root 权限，请用 sudo 运行"
case ${1:-} in
    install) [ $# = 2 ] || usage; ACTION=install; PACKAGE=$2 ;;
    status) [ $# = 1 ] || usage; ACTION=status ;;
    *) usage ;;
esac
[ -d "$BASE" ] && [ ! -L "$BASE" ] || no "固件目录不存在或是链接，先用正式包启动过一次 macOS"
if [ "$ACTION" = status ]; then
    installed_tree "$BASE" || no "基带固件未完整放好或摘要不符"
    echo "OK 基带固件已放好并回读一致，重启后生效"
    exit 0
fi
[ -f "$PACKAGE" ] || no "找不到固件包"
PACKAGE_SUM=$(shasum -a 256 "$PACKAGE" | awk 'NR == 1 { print $1 }') || no "读不到固件包摘要"
case $PACKAGE_SUM in ''|*[!0-9a-f]*) no "固件包摘要无效" ;; esac
[ ${#PACKAGE_SUM} = 64 ] || no "固件包摘要无效"
current=$(cat "$MODEM/.package-sha256" 2>/dev/null || :)
if [ "$current" = "$PACKAGE_SUM" ] && installed_tree "$BASE" >/dev/null 2>&1; then
    echo "OK 已经放好并回读一致，什么都没有改"
    exit 0
fi
TAR_BYTES=$(gzip -l "$PACKAGE" 2>/dev/null | awk 'NR == 2 { print $2 }') || no "固件包不是有效的 gzip 归档"
FREE=$(df -k "$BASE" | awk 'END { print $4 }') || no "读不到目标磁盘剩余空间"
case $TAR_BYTES in ''|*[!0-9]*) no "无法确定所需空间" ;; esac
case $FREE in ''|*[!0-9]*) no "无法确定目标磁盘剩余空间" ;; esac
NEED=$((TAR_BYTES / 1024 + 1024))
[ "$FREE" -ge "$NEED" ] || no "目标磁盘空间不足，原有文件未改"
LISTING=$(tar -tzf "$PACKAGE") || no "固件包不是有效的 tar.gz 归档，原有文件未改"
[ -n "$LISTING" ] || no "固件包为空"
while IFS= read -r p; do
    case $p in modem|modem/|modem/*) ;; *) no "固件包含预期之外的文件，原有文件未改" ;; esac
    case $p in *'//'*|*\\*) no "固件包含不安全的路径，原有文件未改" ;; esac
    case /$p/ in */../*|*/./*) no "固件包含不安全的路径，原有文件未改" ;; esac
done <<< "$LISTING"
STAGE=$(mktemp -d "$BASE/.modem-new.XXXXXXXX") || no "无法创建暂存目录，原有文件未改"
BACKUP= CHANGED=0 COMMITTED=0
finish() {
    rc=$?
    trap - EXIT HUP INT TERM PIPE
    if [ "$COMMITTED" != 1 ] && [ "$CHANGED" = 1 ]; then
        restore_failed=0
        if exists "$MODEM" && ! exists "$STAGE/modem"; then mv "$MODEM" "$STAGE/modem" || { rc=1; restore_failed=1; }; fi
        if [ -n "$BACKUP" ] && exists "$BACKUP/modem"; then mv "$BACKUP/modem" "$MODEM" || { rc=1; restore_failed=1; }; fi
        if [ "$restore_failed" = 0 ]; then echo "已恢复换入前的状态"; else echo "NOT 自动回退未完成，备份和暂存目录均保留" >&2; fi
    fi
    if [ -d "$STAGE" ]; then rmdir "$STAGE" 2>/dev/null || echo "非空暂存目录保留在 $STAGE" >&2; fi
    if [ -n "$BACKUP" ] && [ -d "$BACKUP" ]; then
        rmdir "$BACKUP" 2>/dev/null || echo "原来的文件保留在 $BACKUP/modem"
    fi
    exit "$rc"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM PIPE
umask 022
tar -xzf "$PACKAGE" -C "$STAGE" || no "固件包没解完或空间不够，原有文件未改"
verify_tree "$STAGE" || no "固件文件和清单不符，原有文件未改"
exists "$STAGE/modem/.package-sha256" && no "固件包含额外状态文件，原有文件未改"
printf '%s\n' "$PACKAGE_SUM" > "$STAGE/modem/.package-sha256"
chown -R 0:0 "$STAGE/modem" || no "设置固件所有者失败，原有文件未改"
chmod -R u+rwX,go+rX,go-w "$STAGE/modem" || no "设置固件权限失败，原有文件未改"
BACKUP=$(mktemp -d "$BASE/.modem-before.XXXXXXXX") || no "无法创建备份目录，原有文件未改"
CHANGED=1
if exists "$MODEM"; then
    [ -d "$MODEM" ] && [ ! -L "$MODEM" ] || no "现有基带目录异常，未改动"
    mv "$MODEM" "$BACKUP/modem" || no "无法备份原有固件，未改动"
fi
mv "$STAGE/modem" "$MODEM" || no "换入失败，正在恢复原有文件"
installed_tree "$BASE" || no "换入后回读不符，正在恢复原有文件"
[ "$(cat "$MODEM/.package-sha256")" = "$PACKAGE_SUM" ] || no "包摘要回读不符，正在恢复原有文件"
sync
COMMITTED=1
echo "OK 已放好并回读一致，重新启动 macOS 后生效"
