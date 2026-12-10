# Sourced by the early /init. The existing OpenWrt system owns normal preinit.
h2_sys=/sys
h2_dev=/dev
h2_usb=/usbroot
h2_nand=/nandroot
h2_usb_wait=15
h2_nand_wait=10
h2_marker=H2-USB-PROXY-ROOT-540c15db

h2_log() {
    printf '%s\n' "H2 root select: $*"
}

h2_make_node() {
    local path="$1" kind="$2" numbers="$3"
    local major minor
    IFS=: read -r major minor < "$numbers" || return 1
    case "$major" in ''|*[!0-9]*) return 1 ;; esac
    case "$minor" in ''|*[!0-9]*) return 1 ;; esac
    mknod "$path" "$kind" "$major" "$minor"
}

h2_usb_root_matches() {
    local id
    [ -f "$h2_usb/etc/h2-usb-root-id" ] &&
        [ ! -L "$h2_usb/etc/h2-usb-root-id" ] &&
        IFS= read -r id < "$h2_usb/etc/h2-usb-root-id" &&
        [ "$id" = "$h2_marker" ] &&
        [ -f "$h2_usb/etc/openwrt_release" ] &&
        [ -f "$h2_usb/sbin/init" ] &&
        [ -f "$h2_usb/etc/init.d/openclash" ] &&
        [ -f "$h2_usb/etc/init.d/passwall" ]
}

h2_probe_usb() {
    local path="$1" dev="$2"
    local matched=1
    [ ! -e "$dev" ] || rm "$dev" || return 1
    h2_make_node "$dev" b "$path/dev" || return 1
    if ! mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$dev" "$h2_usb"; then
        h2_log "USB ${path##*/} could not be read as ext4"
        return 1
    fi
    h2_usb_root_matches && matched=0
    umount "$h2_usb" || return 2
    if [ "$matched" -ne 0 ]; then
        h2_log "USB ${path##*/} did not match the installed system"
        return 1
    fi
    if mount -t ext4 -o rw,noatime "$dev" "$h2_usb"; then
        if h2_usb_root_matches && [ -x "$h2_usb/sbin/init" ]; then
            return 0
        fi
        umount "$h2_usb" || return 2
    fi
    h2_log "USB ${path##*/} could not provide a writable system root"
    return 1
}

h2_choose_usb() {
    local attempts="$h2_usb_wait" path link dev result attempted=" "
    while :; do
        for path in "$h2_sys"/class/block/sd*; do
            [ -f "$path/partition" ] && [ -r "$path/dev" ] || continue
            link=$(readlink -f "$path") || continue
            case "$link" in
                */9100000.usb/xhci-hcd.*/usb*/*/block/sd*/sd*) ;;
                *) continue ;;
            esac
            dev="$h2_dev/${path##*/}"
            case "$attempted" in *" $path "*) continue ;; esac
            attempted="$attempted$path "
            h2_probe_usb "$path" "$dev"
            result=$?
            case "$result" in
                0) return 0 ;;
                2) return 2 ;;
            esac
        done
        [ "$attempts" -gt 0 ] || return 1
        attempts=$((attempts - 1))
        sleep 1
    done
}

h2_find_nand_ubi() {
    local path name offset size erase write index
    for path in "$h2_sys"/class/mtd/mtd[0-9]*; do
        [ -r "$path/offset" ] || continue
        IFS= read -r name < "$path/name" &&
            IFS= read -r offset < "$path/offset" &&
            IFS= read -r size < "$path/size" &&
            IFS= read -r erase < "$path/erasesize" &&
            IFS= read -r write < "$path/writesize" || continue
        if [ "$name/$offset/$size/$erase/$write" = "ubi/44040192/25165824/131072/2048" ]; then
            index=${path##*/mtd}
            case "$index" in ''|*[!0-9]*) continue ;; esac
            printf '%s\n' "$index"
            return 0
        fi
    done
    return 1
}

h2_choose_nand() {
    local index attached volume data attempts="$h2_nand_wait"
    while :; do
        index=$(h2_find_nand_ubi) && [ -r "$h2_sys/class/misc/ubi_ctrl/dev" ] && break
        [ "$attempts" -gt 0 ] || return 1
        attempts=$((attempts - 1))
        sleep 1
    done
    if [ ! -r "$h2_sys/class/ubi/ubi0/mtd_num" ]; then
        h2_make_node "$h2_dev/ubi_ctrl" c "$h2_sys/class/misc/ubi_ctrl/dev" &&
            h2-ubi attach "$h2_dev/ubi_ctrl" "$index" || return 1
    fi
    IFS= read -r attached < "$h2_sys/class/ubi/ubi0/mtd_num" &&
        IFS= read -r volume < "$h2_sys/class/ubi/ubi0_0/name" &&
        IFS= read -r data < "$h2_sys/class/ubi/ubi0_1/name" &&
        [ "$attached/$volume/$data" = "$index/rootfs/rootfs_data" ] || return 1
    if [ ! -f "$h2_sys/class/block/ubiblock0_0/dev" ]; then
        h2_make_node "$h2_dev/ubi0_0" c "$h2_sys/class/ubi/ubi0_0/dev" &&
            h2-ubi block "$h2_dev/ubi0_0" || return 1
    fi
    h2_make_node "$h2_dev/ubiblock0_0" b "$h2_sys/class/block/ubiblock0_0/dev" &&
        mount -t squashfs -o ro "$h2_dev/ubiblock0_0" "$h2_nand" || return 1
    if [ -x "$h2_nand/sbin/init" ]; then return 0; fi
    umount "$h2_nand"
    return 1
}

h2_select_root() {
    local result
    h2_choose_usb
    result=$?
    case "$result" in
        0)
            h2_selected=usb
            h2_root=$h2_usb
            # Preserve the USB root directly; do not stack the OpenWrt NAND overlay.
            INITRAMFS=1
            export INITRAMFS
            return 0
            ;;
    esac
    h2_log "USB system unavailable; selecting existing NAND OpenWrt"
    h2_choose_nand || return 1
    h2_selected=nand
    h2_root=$h2_nand
    unset INITRAMFS
}
