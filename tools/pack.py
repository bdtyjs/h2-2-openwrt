#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Package the H2-2 kernel with calibration and a boot descriptor from your own backup."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import zlib

PROJECT = Path(__file__).resolve().parents[1]
NAND_SIZE = 256 << 20
KERNEL_START = 0x02200000
KERNEL_END = 0x02A00000
WLAN_START = 0x05800000
WLAN_SIZE = 4 << 20
PREFIX_SIZE = 0x1E0
PAGE_SIZE = 2048
RADIOS = {"MT7603E.bin": (512, b"\x03\x76"), "MT7613E_EEPROM.bin": (1536, b"\x63\x76")}
PREFIX_MAGIC = bytes.fromhex("999999994444444455555555aaaaaaaa")
VARIANTS = {
    "usb-first": ("h2-2-usb-first.dts", b"H2 USB-first OpenWrt kernel1"),
    "r3d": ("r3d/h2-2-internal.dts", b"H2 Internal SMP DMA R3D"),
}

def jffs2_crc(data):
    return zlib.crc32(data, 0xFFFFFFFF) ^ 0xFFFFFFFF

def get_calibration(partition):
    if len(partition) != WLAN_SIZE:
        raise ValueError("expected an exact 4 MiB WLAN partition")
    files = {}
    inodes = {}
    offset = 0
    while offset + 12 <= len(partition):
        magic, kind, size, crc = struct.unpack_from("<HHII", partition, offset)
        if magic != 0x1985 or not 12 <= size <= len(partition)-offset or jffs2_crc(partition[offset:offset+8]) != crc:
            offset += 4
            continue
        node = partition[offset:offset+size]
        offset += (size+3) & ~3
        if kind == 0xE001 and size >= 40:
            parent, version, inode = struct.unpack_from("<III", node, 12)
            name = node[40:40+node[28]].decode("ascii", errors="replace")
            node_crc, name_crc = struct.unpack_from("<II", node, 32)
            if parent == 1 and name in RADIOS and jffs2_crc(node[:32]) == node_crc:
                if jffs2_crc(node[40:40+node[28]]) == name_crc and version > files.get(name, (-1, 0))[0]:
                    files[name] = (version, inode)
        if kind == 0xE002 and size >= 68:
            inode, version = struct.unpack_from("<II", node, 12)
            file_size = struct.unpack_from("<I", node, 28)[0]
            position, compressed, data_size = struct.unpack_from("<III", node, 44)
            data_crc, node_crc = struct.unpack_from("<II", node, 60)
            data = node[68:68+compressed]
            if len(data) == compressed and jffs2_crc(node[:60]) == node_crc and jffs2_crc(data) == data_crc:
                entry = (version, file_size, position, data_size, node[56], data)
                if inode not in inodes or version > inodes[inode][0]:
                    inodes[inode] = entry
    result = {}
    for name, (size, chip) in RADIOS.items():
        inode = files.get(name, (0, 0))[1]
        if not inode or inode not in inodes:
            raise ValueError(f"missing {name} in the WLAN partition")
        _, file_size, position, data_size, compression, data = inodes[inode]
        if (file_size, position, data_size) != (size, 0, size):
            raise ValueError(f"unsupported JFFS2 fragment layout for {name}")
        if compression == 6:
            decoder = zlib.decompressobj()
            data = decoder.decompress(data, size + 1)
            if not decoder.eof:
                raise ValueError(f"invalid compressed data for {name}")
        elif compression != 0:
            raise ValueError(f"unsupported JFFS2 compression for {name}")
        if len(data) != size or not data.startswith(chip):
            raise ValueError(f"wrong EEPROM size or chip ID for {name}")
        result[name] = data
    return result

def check_prefix(prefix):
    if len(prefix) != PREFIX_SIZE or not prefix.startswith(PREFIX_MAGIC) or prefix[0x148:0x14C] != b"H2-2":
        raise ValueError("not a CMCC H2-2 kernel1 descriptor")
    if struct.unpack_from("<I", prefix, 0x5C)[0] != PREFIX_SIZE:
        raise ValueError("unexpected descriptor kernel offset")
    if zlib.crc32(prefix[0x14:0x110]) != struct.unpack_from("<I", prefix, 0x110)[0]:
        raise ValueError("bad original descriptor CRC32")

def get_macs(eeproms, base_mac):
    if base_mac:
        if not re.fullmatch(r"(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}", base_mac):
            raise ValueError("invalid Ethernet base MAC address")
        base = bytes.fromhex(base_mac.replace(":", ""))
        if base[0] & 1 or base == bytes(6) or base[5] > 252:
            raise ValueError("base MAC must be nonzero unicast with room for four addresses")
    else:
        digest = hashlib.sha256(b"CMCC H2-2 LAN v1" + b"".join(eeproms.values())).digest()
        base = b"\x02" + digest[:4] + b"\x01"
    return [base[:5] + bytes([base[5] + n]) for n in range(4)]

def make_dtb(directory, eeproms, macs, layout, variant="usb-first"):
    path = directory / "h2.dtb"
    source = PROJECT / "source" / VARIANTS[variant][0]
    pairs = [(item["node"], "mediatek,eeprom-data", eeproms[item["filename"]]) for item in layout["eeprom"]]
    pairs += [(node, "local-mac-address", mac) for node, mac in zip(layout["ethernet_nodes"], macs)]
    # Preserve the original R3D property order. fdtput prepends new properties.
    if variant == "r3d":
        dts = source.read_text()
        labels = [item["filename"] for item in layout["eeprom"]] + [f"port{i}" for i in range(4)]
        for label, (_, key, data) in zip(labels, pairs):
            marker = f"/* H2:{label} */"
            if dts.count(marker) != 1:
                raise ValueError(f"missing or duplicate DTS marker: {label}")
            dts = dts.replace(marker, f"{key} = [{data.hex(' ')}];")
        subprocess.run(["dtc", "-q", "-I", "dts", "-O", "dtb", "-o", path],
                       input=dts.encode(), check=True)
    else:
        subprocess.run(["dtc", "-q", "-I", "dts", "-O", "dtb", "-o", path, source], check=True)
    for node, key, data in pairs:
        if variant == "usb-first":
            subprocess.run(["fdtput", "-t", "bx", path, node, key, *(f"{byte:02x}" for byte in data)], check=True)
        result = subprocess.check_output(["fdtget", "-t", "bx", path, node, key], text=True)
        if bytes(int(value, 16) for value in result.split()) != data:
            raise ValueError(f"Device Tree property did not read back: {node}/{key}")
    return path.read_bytes()

def wrap_image(zimage, dtb, timestamp, variant="usb-first"):
    if len(zimage) < 0x30:
        raise ValueError("truncated ARM zImage")
    magic, start, end = struct.unpack_from("<III", zimage, 0x24)
    if magic != 0x016F2818 or end-start != len(zimage):
        raise ValueError("expected an ARM zImage without a pre-appended Device Tree")
    body = zimage + dtb
    name = VARIANTS[variant][1]
    header = struct.pack(">7I4B32s", 0x27051956, 0, timestamp, len(body),
                         0x48008000, 0x48008000, zlib.crc32(body), 5, 2, 2, 0, name)
    crc = struct.pack(">I", zlib.crc32(header))
    return header[:4] + crc + header[8:] + body

def wrap_slot(prefix, image):
    descriptor = bytearray(prefix)
    extent = PREFIX_SIZE + len(image)
    for offset, value in ((0x58, len(image)), (0x60, zlib.crc32(image)), (0x68, (extent + 15) & ~15)):
        struct.pack_into("<I", descriptor, offset, value)
    struct.pack_into("<I", descriptor, 0x110, zlib.crc32(descriptor[0x14:0x110]))
    check_prefix(descriptor)
    data = (bytes(descriptor) + image).ljust((extent+PAGE_SIZE-1)//PAGE_SIZE*PAGE_SIZE, b"\xff")
    if len(data) > KERNEL_END-KERNEL_START:
        raise ValueError("image exceeds the H2-2 8 MiB kernel1 kernel region")
    return data

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    inputs = parser.add_mutually_exclusive_group(required=True)
    inputs.add_argument("--nand-backup", type=Path, help="256 MiB full raw NAND data backup, no OOB")
    inputs.add_argument("--prefix", type=Path, help="480-byte kernel1 descriptor")
    parser.add_argument("--wlan", type=Path, help="4 MiB WLAN backup, required with --prefix")
    parser.add_argument("--base-mac", help="optional base Ethernet MAC, subsequent ports increment the last octet")
    parser.add_argument("--variant", choices=VARIANTS, default="usb-first",
                        help="r3d requires the seven-partition internal NAND layout and an existing compatible root")
    parser.add_argument("--zimage", type=Path, help="custom bare zImage built for the selected variant")
    parser.add_argument("--out", type=Path, required=True, help="a new output directory")
    args = parser.parse_args()
    bundled = {v: PROJECT / f"firmware/h2-2-{v}.zImage" for v in VARIANTS}
    kernel = (args.zimage or bundled[args.variant]).read_bytes()
    for name, path in bundled.items():
        if name != args.variant and path.is_file() and kernel == path.read_bytes():
            parser.error(f"this kernel requires --variant {name}")
    if args.nand_backup:
        if args.wlan or args.nand_backup.stat().st_size != NAND_SIZE:
            parser.error("--nand-backup requires exactly 256 MiB of data without OOB")
        with args.nand_backup.open("rb") as stream:
            stream.seek(KERNEL_START)
            prefix = stream.read(PREFIX_SIZE)
            stream.seek(WLAN_START)
            wlan = stream.read(WLAN_SIZE)
    else:
        if not args.wlan:
            parser.error("--prefix also requires --wlan")
        prefix, wlan = args.prefix.read_bytes(), args.wlan.read_bytes()
    check_prefix(prefix)
    for command in ("dtc", "fdtput", "fdtget"):
        if not shutil.which(command):
            raise ValueError(f"missing {command}; install device-tree-compiler")
    layout = json.loads((PROJECT/"source/board-layout.json").read_text())
    eeproms = get_calibration(wlan)
    macs = get_macs(eeproms, args.base_mac)
    with tempfile.TemporaryDirectory() as work:
        dtb = make_dtb(Path(work), eeproms, macs, layout, args.variant)
    timestamp = 1797379200 if args.variant == "r3d" else layout["uimage_timestamp"]
    image = wrap_image(kernel, dtb, timestamp, args.variant)
    raw = wrap_slot(prefix, image)
    os.umask(0o077)
    args.out.mkdir()
    entries = {f"h2-2-{args.variant}.uImage": image, "h2-2-kernel1.nand.bin": raw}
    sums = []
    for name, content in entries.items():
        (args.out/name).write_bytes(content)
        sums.append(f"{hashlib.sha256(content).hexdigest()}  {name}")
    (args.out/"SHA256SUMS").write_text("\n".join(sums) + "\n")
    print(f"{args.out}: kernel1 only, {len(raw)} bytes, program window 0x{KERNEL_START:08x}–0x{KERNEL_START+len(raw):08x} (end exclusive)")

if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Packaging failed: {error}") from None
