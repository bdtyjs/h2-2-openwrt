# H2-2 internal candidate. No automatic USB or extroot path.
h2_sys=/sys
h2_dev=/dev
h2_root=/nandroot
h2_marker=H2-INTERNAL-156-SMP-R1
h2_log() { printf '%s\n' "H2 root select: $*"; }
h2_make_node() {
    local major minor
    IFS=: read -r major minor < "$3" || return 1
    case "$major" in ''|*[!0-9]*) return 1;; esac
    case "$minor" in ''|*[!0-9]*) return 1;; esac
    [ ! -e "$1" ] || rm "$1" || return 1
    mknod "$1" "$2" "$major" "$minor"
}
h2_geometry() {
    local d="$h2_sys/class/mtd/mtd$1"
    case "$1" in
        5) [ "$(cat "$d/name")" = h2-internal ] && [ "$(cat "$d/offset")" = 100663296 ] && [ "$(cat "$d/size")" = 163577856 ] || return 1;;
        2) [ "$(cat "$d/name")" = ubi ] && [ "$(cat "$d/offset")" = 44040192 ] && [ "$(cat "$d/size")" = 25165824 ] || return 1;;
        *) return 1;;
    esac
    [ "$(cat "$d/erasesize")" = 131072 ] &&
    [ "$(cat "$d/writesize")" = 2048 ] &&
    [ "$(cat "$d/flags")" = 0x400 ]
}
h2_volumes() {
    local d="$h2_sys/class/ubi/ubi0" v
    [ "$(cat "$d/mtd_num")" = "$1" ] &&
    [ "$(cat "$d/ro_mode")" = 0 ] &&
    [ "$(cat "$d"_0/name)" = rootfs ] &&
    [ "$(cat "$d"_1/name)" = rootfs_data ] &&
    [ "$(cat "$d"_1/type)" = dynamic ] &&
    [ "$(cat "$d"_1/reserved_ebs)" -ge 17 ] || return 1
    for v in "$d"_0 "$d"_1; do
        [ "$(cat "$v/usable_eb_size")" = 126976 ] &&
        [ "$(cat "$v/corrupted")" = 0 ] &&
        [ "$(cat "$v/upd_marker")" = 0 ] || return 1
    done
    if [ "$1" = 5 ]; then
        [ "$(cat "$d"_0/reserved_ebs)" = 384 ] &&
        [ "$(cat "$d"_1/reserved_ebs)" -gt 20 ] || return 1
    fi
}
h2_probe() {
    local m="$1"
    h2_geometry "$m" &&
    h2_make_node "$h2_dev/source" c "$h2_sys/class/mtd/mtd$m/dev" &&
    h2-ubi check "$h2_dev/source" "$m" &&
    h2-ubi attach "$h2_dev/ubi_ctrl" "$m" || return 1
    h2_attached=1
    h2_volumes "$m" &&
    h2_make_node "$h2_dev/ubi0_0" c "$h2_sys/class/ubi/ubi0_0/dev" &&
    h2-ubi block "$h2_dev/ubi0_0" || return 1
    h2_blocked=1
    h2_make_node "$h2_dev/ubiblock0_0" b "$h2_sys/class/block/ubiblock0_0/dev" &&
    mount -t squashfs -o ro "$h2_dev/ubiblock0_0" "$h2_root" || return 1
    h2_mounted=1
    [ -x "$h2_root/sbin/init" ] && [ -x "$h2_root/sbin/mount_root" ] || return 1
    if [ "$m" = 5 ]; then
        [ "$(cat "$h2_root/etc/h2-internal-root-id")" = "$h2_marker" ] &&
        [ -x "$h2_root/etc/openclash/core/clash_meta" ] &&
        [ -s "$h2_root/usr/lib/lua/luci/i18n/base.zh-cn.lmo" ] || return 1
    fi
    return 0
}
h2_release() {
    if [ "$h2_mounted" = 1 ]; then umount "$h2_root" || return 1; h2_mounted=0; fi
    if [ "$h2_blocked" = 1 ]; then h2-ubi unblock "$h2_dev/ubi0_0" || return 1; h2_blocked=0; fi
    if [ "$h2_attached" = 1 ]; then h2-ubi detach "$h2_dev/ubi_ctrl" || return 1; h2_attached=0; fi
    [ ! -e "$h2_sys/class/ubi/ubi0" ] && [ ! -e "$h2_sys/class/block/ubiblock0_0" ]
}
h2_select_root() {
    local n=10 m order="5 2" key=
    h2_attached=0 h2_blocked=0 h2_mounted=0
    unset INITRAMFS
    while [ ! -r "$h2_sys/class/misc/ubi_ctrl/dev" ] || [ ! -r "$h2_sys/class/mtd/mtd2/dev" ]; do
        [ "$n" -gt 0 ] || return 1
        n=$((n-1))
        sleep 1
    done
    [ ! -e "$h2_sys/class/ubi/ubi0" ] &&
    [ ! -e "$h2_sys/class/ubi/ubi1" ] &&
    h2_make_node "$h2_dev/ubi_ctrl" c "$h2_sys/class/misc/ubi_ctrl/dev" || return 1
    h2_log 'Type 2 and Enter within 3s for existing OpenWrt (one boot only)'
    if read -r -t 3 key && [ "$key" = 2 ]; then order=2; fi
    for m in $order; do
        h2_log "checking mtd$m"
        if h2_probe "$m"; then
            h2_selected="mtd$m"
            return 0
        fi
        h2_log "mtd$m rejected"
        h2_release || { h2_log 'cleanup incomplete, stopping'; return 1; }
    done
    return 1
}
