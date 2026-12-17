#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
if (( $# < 4 || $# > 5 )) || [[ ${5:-} != "" && ${5:-} != --initramfs-only ]]; then
    echo "Usage: $0 patched-linux-dir cross-gcc-prefix target-root out-dir [--initramfs-only]" >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
case ${H2_VARIANT:-usb-first} in
    usb-first) early="$repo/source/early-init"; variant=usb-first ;;
    r3d) early="$repo/source/r3d"; variant=r3d ;;
    *) echo "Unknown H2_VARIANT" >&2; exit 2 ;;
esac
linux=$(cd -- "$1" && pwd)
if [[ $variant == r3d ]]; then
    grep -q 'H2-R3D: trace=1' "$linux/drivers/net/ethernet/zte/zx279128s-main.c" ||
        { echo "Apply the R3D series first" >&2; exit 2; }
elif grep -qs 'H2-R3D: trace=1' "$linux/drivers/net/ethernet/zte/zx279128s-main.c"; then
    echo "R3D tree requires H2_VARIANT=r3d" >&2; exit 2
fi
cross=$2
root=$(cd -- "$3" && pwd)
mkdir -p -- "$4"
out=$(cd -- "$4" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
link=(-static)
if [[ $variant == r3d ]]; then link=(); fi
"${cross}gcc" "${link[@]}" -Os -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror -s \
    -o "$tmp/h2-ubi" "$early/h2-ubi.c"
"${HOSTCC:-cc}" -O2 -o "$tmp/gen_init_cpio" "$linux/usr/gen_init_cpio.c"
cp "$root/bin/busybox" "$root/lib/libgcc_s.so.1" "$root/lib/libc.so" "$tmp/"
cp "$early/init" "$early/h2-root-select.sh" "$tmp/"
(
    cd "$tmp"
    {
        printf '%s\n' \
            'dir /dev 755 0 0' 'nod /dev/console 600 0 0 c 5 1' 'nod /dev/null 666 0 0 c 1 3' \
            'dir /bin 755 0 0' 'dir /sbin 755 0 0' 'dir /lib 755 0 0' \
            'dir /sys 755 0 0'
        if [[ $variant == usb-first ]]; then printf '%s\n' 'dir /usbroot 755 0 0'; fi
        printf '%s\n' 'dir /nandroot 755 0 0' \
            'file /bin/busybox busybox 755 0 0' 'file /lib/libgcc_s.so.1 libgcc_s.so.1 755 0 0' \
            'file /lib/libc.so libc.so 755 0 0' 'slink /lib/ld-musl-arm.so.1 libc.so 777 0 0'
        for applet in sh cat mknod mount umount readlink rm sleep switch_root; do
            printf 'slink /bin/%s busybox 777 0 0\n' "$applet"
        done
        printf '%s\n' 'file /init init 755 0 0' \
            'file /lib/h2-root-select.sh h2-root-select.sh 644 0 0' 'file /sbin/h2-ubi h2-ubi 755 0 0'
    } > initramfs.list
    ./gen_init_cpio -t 1796760000 initramfs.list > "$out/initramfs.cpio"
)
if [[ ${5:-} == --initramfs-only ]]; then exit 0; fi
build=$out/kernel-build
if [[ $variant == r3d ]]; then
    # Match the in-tree build used on the board, including __FILE__ paths.
    build=$linux
    if [[ -e $linux/.config || -L $linux/.config ]]; then
        echo "Use a fresh, patched Linux source directory for R3D" >&2
        exit 2
    fi
fi
mkdir -p "$build"
cp "$repo/source/kernel.config" "$build/.config"
"$linux/scripts/config" --file "$build/.config" \
    --set-str INITRAMFS_SOURCE "$out/initramfs.cpio"
args=(ARCH=arm CROSS_COMPILE="$cross" KERNELRELEASE=6.18.55
      KBUILD_BUILD_VERSION=0 "KBUILD_BUILD_TIMESTAMP=Mon Oct 12 17:14:44 2026"
      "KCFLAGS=-fmacro-prefix-map=$out=target-arm_cortex-a9_musl_eabi -fno-caller-saves")
if [[ $build != "$linux" ]]; then args+=(O="$build"); fi
make -C "$linux" "${args[@]}" olddefconfig
grep -qx '# CONFIG_MTD_ROOTFS_ROOT_DEV is not set' "$build/.config"
grep -qx 'CONFIG_USB_STORAGE=y' "$build/.config"
grep -qx 'CONFIG_EXT4_FS=y' "$build/.config"
make -C "$linux" "${args[@]}" -j"${JOBS:-6}" zImage
cp "$build/arch/arm/boot/zImage" "$out/h2-2-$variant.zImage"
make -C "$linux" "${args[@]}" -j"${JOBS:-6}" modules
