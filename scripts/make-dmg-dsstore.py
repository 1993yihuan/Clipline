#!/usr/bin/env python3
"""Generates and verifies deterministic Finder .DS_Store layout for Tendedero DMGs.

Usage:
  python3 scripts/make-dmg-dsstore.py write <mount_path> [volume_name]
  python3 scripts/make-dmg-dsstore.py verify <mount_path>
"""

import os
import plistlib
import struct
import sys

MAC_EPOCH_DELTA = 2082844800

WINDOW_BOUNDS = "{{200, 120}, {600, 408}}"
ICON_SIZE = 112.0
TEXT_SIZE = 13.0
APP_POS = (160, 178)
APPLICATIONS_POS = (440, 178)
BACKGROUND_REL_PATH = ".background/background.tiff"


def build_hfs_alias_v2(mount_path: str, rel_path: str, volume_name: str) -> bytes:
    target_path = os.path.join(mount_path, rel_path)
    parent_path = os.path.dirname(target_path)
    if not os.path.isfile(target_path):
        raise FileNotFoundError(f"Missing background image at {target_path}")

    vol_stat = os.stat(mount_path)
    parent_stat = os.stat(parent_path)
    file_stat = os.stat(target_path)

    vol_created = int(getattr(vol_stat, "st_birthtime", vol_stat.st_mtime) + MAC_EPOCH_DELTA) & 0xFFFFFFFF
    file_created = int(getattr(file_stat, "st_birthtime", file_stat.st_mtime) + MAC_EPOCH_DELTA) & 0xFFFFFFFF

    vol_name_b = volume_name.encode("mac_roman", errors="replace")[:27]
    file_name = os.path.basename(rel_path)
    file_name_b = file_name.encode("mac_roman", errors="replace")[:63]
    parent_name = os.path.basename(os.path.dirname(rel_path))

    tags = []

    def add_tag(tag: int, payload: bytes) -> None:
        padded = payload + (b"\x00" if len(payload) % 2 == 1 else b"")
        tags.append(struct.pack(">HH", tag, len(payload)) + padded)

    add_tag(0, parent_name.encode("utf-8"))
    add_tag(1, struct.pack(">I", parent_stat.st_ino & 0xFFFFFFFF))
    add_tag(2, f"{volume_name}:{rel_path.replace('/', ':')}".encode("utf-8"))
    add_tag(14, struct.pack(">H", len(file_name)) + file_name.encode("utf-16-be"))
    add_tag(15, struct.pack(">H", len(volume_name)) + volume_name.encode("utf-16-be"))
    add_tag(18, ("/" + rel_path.lstrip("/")).encode("utf-8"))
    add_tag(19, f"/Volumes/{volume_name}".encode("utf-8"))
    tags.append(struct.pack(">HH", 0xFFFF, 0))

    extras = b"".join(tags)
    total_size = 150 + len(extras)

    header = struct.pack(
        ">4sHHH28sI2sHI64sII4s4shhI2s10s",
        b"\x00\x00\x00\x00",
        total_size,
        2,  # Alias version 2
        0,  # Kind: file
        bytes([len(vol_name_b)]) + vol_name_b.ljust(27, b"\x00"),
        vol_created,
        b"H+",
        5,  # Ejectable volume
        parent_stat.st_ino & 0xFFFFFFFF,
        bytes([len(file_name_b)]) + file_name_b.ljust(63, b"\x00"),
        file_stat.st_ino & 0xFFFFFFFF,
        file_created,
        b"TIFF",
        b"\x00\x00\x00\x00",
        -1,
        -1,
        0x00000D02,
        b"\x00\x00",
        b"\x00" * 10,
    )
    assert len(header) == 150
    return header + extras


def encode_record(filename: str, sid: bytes, dtype: bytes, value) -> bytes:
    name_utf16 = filename.encode("utf-16-be")
    head = struct.pack(">I", len(name_utf16) // 2) + name_utf16 + sid + dtype
    if dtype == b"long":
        return head + struct.pack(">I", value)
    if dtype == b"bool":
        return head + struct.pack(">B", 1 if value else 0)
    if dtype == b"blob":
        return head + struct.pack(">I", len(value)) + value
    if dtype == b"type":
        if not isinstance(value, (bytes, bytearray)) or len(value) != 4:
            raise ValueError(f"type record must be 4 bytes, got {value!r}")
        return head + bytes(value)
    raise ValueError(f"Unsupported dtype: {dtype!r}")


def build_dsstore_bytes(mount_path: str, volume_name: str) -> bytes:
    bwsp = plistlib.dumps(
        {
            "ContainerShowSidebar": False,
            "ShowSidebar": False,
            "ShowStatusBar": False,
            "ShowTabView": False,
            "ShowToolbar": False,
            "WindowBounds": WINDOW_BOUNDS,
        },
        fmt=plistlib.FMT_BINARY,
    )
    alias = build_hfs_alias_v2(mount_path, BACKGROUND_REL_PATH, volume_name)
    icvp = plistlib.dumps(
        {
            "arrangeBy": "none",
            "backgroundColorBlue": 1.0,
            "backgroundColorGreen": 1.0,
            "backgroundColorRed": 1.0,
            "backgroundImageAlias": alias,
            "backgroundType": 2,
            "gridOffsetX": 0.0,
            "gridOffsetY": 0.0,
            "gridSpacing": 100.0,
            "iconSize": ICON_SIZE,
            "labelOnBottom": True,
            "scrollPositionX": 0.0,
            "scrollPositionY": 0.0,
            "showIconPreview": True,
            "showItemInfo": False,
            "textSize": TEXT_SIZE,
            "viewOptionsVersion": 1,
        },
        fmt=plistlib.FMT_BINARY,
    )
    iloc_app = struct.pack(">II8s", APP_POS[0], APP_POS[1], b"\xff\xff\xff\xff\x00\x00\x00\x00")
    iloc_apps = struct.pack(">II8s", APPLICATIONS_POS[0], APPLICATIONS_POS[1], b"\xff\xff\xff\xff\x00\x00\x00\x00")

    records = [
        (".", b"bwsp", b"blob", bwsp),
        (".", b"icvp", b"blob", icvp),
        (".", b"vSrn", b"long", 1),
        (".", b"vstl", b"type", b"icnv"),
        ("Applications", b"Iloc", b"blob", iloc_apps),
        ("Tendedero.app", b"Iloc", b"blob", iloc_app),
    ]
    records.sort(key=lambda r: (r[0].lower().encode("utf-16-be"), r[1]))

    leaf_body = bytearray()
    leaf_body += struct.pack(">II", 0, len(records))
    for fname, sid, dtype, val in records:
        leaf_body += encode_record(fname, sid, dtype, val)
    if len(leaf_body) > 4096:
        raise ValueError(f"Leaf node overflow ({len(leaf_body)} > 4096)")
    leaf_block = bytes(leaf_body).ljust(4096, b"\x00")

    dsdb_block = struct.pack(">IIIII12s", 2, 0, len(records), 1, 4096, b"\x00" * 12)

    # Buddy allocator buffer (8192 bytes, offsets relative to file byte 4)
    # Block 0: root (0x1800, 2048 = 2^11 -> 0x180b)
    # Block 1: DSDB (0x0040, 32   = 2^5  -> 0x0045)
    # Block 2: leaf (0x1000, 4096 = 2^12 -> 0x100c)
    buf = bytearray(0x2000)
    struct.pack_into(">4sIIII12s", buf, 0, b"Bud1", 0x1800, 0x0800, 0x1800, 0x100C, b"\x00" * 12)
    buf[0x0040 : 0x0040 + 32] = dsdb_block
    buf[0x1000 : 0x1000 + 4096] = leaf_block

    root = bytearray()
    root += struct.pack(">II", 3, 0)
    offsets = [0x180B, 0x0045, 0x100C] + [0] * 253
    root += struct.pack(">256I", *offsets)
    root += struct.pack(">IB", 1, 4) + b"DSDB" + struct.pack(">I", 1)
    root += struct.pack(">32I", *([0] * 32))
    root_padded = bytes(root).ljust(2048, b"\x00")
    buf[0x1800 : 0x1800 + 2048] = root_padded

    return b"\x00\x00\x00\x01" + bytes(buf)


def parse_dsstore(data: bytes) -> dict:
    if len(data) < 36:
        raise ValueError("DS_Store truncated")
    magic1, magic2 = struct.unpack_from(">I4s", data, 0)
    if magic1 != 1 or magic2 != b"Bud1":
        raise ValueError(f"Invalid Bud1 header: {magic1:#x} {magic2!r}")

    buf = data[4:]
    root_off, root_sz, root_off2 = struct.unpack_from(">III", buf, 4)
    if root_off != root_off2 or root_off + root_sz > len(buf):
        raise ValueError("Invalid Bud1 root bounds")

    count, _ = struct.unpack_from(">II", buf, root_off)
    pos = root_off + 8
    offsets = []
    while len(offsets) < count:
        offsets.extend(struct.unpack_from(">256I", buf, pos))
        pos += 1024
    offsets = offsets[:count]

    dir_cnt = struct.unpack_from(">I", buf, pos)[0]
    pos += 4
    dsdb_blk = None
    for _ in range(dir_cnt):
        nlen = buf[pos]
        pos += 1
        name = buf[pos : pos + nlen].decode("ascii")
        pos += nlen
        blk = struct.unpack_from(">I", buf, pos)[0]
        pos += 4
        if name == "DSDB":
            dsdb_blk = blk
    if dsdb_blk is None:
        raise ValueError("Missing DSDB directory entry")

    dsdb_off = offsets[dsdb_blk] & ~0x1F
    rnode, levels, nrec, nnodes, psize = struct.unpack_from(">IIIII", buf, dsdb_off)
    if nnodes < 1 or psize == 0:
        raise ValueError("Invalid DSDB master block")

    parsed = {}

    def walk(nid: int) -> None:
        noff = offsets[nid] & ~0x1F
        next_n, rcnt = struct.unpack_from(">II", buf, noff)
        p = noff + 8
        for _ in range(rcnt):
            if next_n != 0:
                child = struct.unpack_from(">I", buf, p)[0]
                p += 4
                walk(child)
            flen = struct.unpack_from(">I", buf, p)[0]
            p += 4
            fname = buf[p : p + flen * 2].decode("utf-16-be")
            p += flen * 2
            sid, dtype = struct.unpack_from(">4s4s", buf, p)
            p += 8
            if dtype in (b"long", b"shor"):
                val = struct.unpack_from(">I", buf, p)[0]
                p += 4
            elif dtype == b"bool":
                val = bool(buf[p])
                p += 1
            elif dtype == b"blob":
                blen = struct.unpack_from(">I", buf, p)[0]
                p += 4
                val = buf[p : p + blen]
                p += blen
            elif dtype == b"ustr":
                ulen = struct.unpack_from(">I", buf, p)[0]
                p += 4
                val = buf[p : p + ulen * 2].decode("utf-16-be")
                p += ulen * 2
            elif dtype in (b"comp", b"dutc"):
                val = struct.unpack_from(">Q", buf, p)[0]
                p += 8
            elif dtype == b"type":
                val = buf[p : p + 4]
                p += 4
            else:
                raise ValueError(f"Unknown DS_Store dtype {dtype!r}")
            parsed[(fname, sid.decode("ascii"))] = val
        if next_n != 0:
            walk(next_n)

    walk(rnode)
    if len(parsed) != nrec:
        raise ValueError(f"Record count mismatch: header={nrec}, parsed={len(parsed)}")
    return parsed


def verify_mount(mount_path: str) -> dict:
    app_path = os.path.join(mount_path, "Tendedero.app")
    apps_link = os.path.join(mount_path, "Applications")
    bg_path = os.path.join(mount_path, BACKGROUND_REL_PATH)
    dsstore_path = os.path.join(mount_path, ".DS_Store")

    if not os.path.isdir(app_path):
        raise AssertionError(f"Missing Tendedero.app in {mount_path}")
    if not os.path.islink(apps_link) or os.readlink(apps_link) != "/Applications":
        raise AssertionError(f"Missing Applications symlink -> /Applications in {mount_path}")
    if not os.path.isfile(bg_path) or os.path.getsize(bg_path) == 0:
        raise AssertionError(f"Missing background TIFF at {bg_path}")
    if not os.path.isfile(dsstore_path):
        raise AssertionError(f"Missing .DS_Store at {dsstore_path}")

    with open(dsstore_path, "rb") as f:
        records = parse_dsstore(f.read())

    bwsp_raw = records.get((".", "bwsp"))
    if not bwsp_raw:
        raise AssertionError("Missing '.' bwsp record")
    bwsp = plistlib.loads(bwsp_raw)
    if bwsp.get("WindowBounds") != WINDOW_BOUNDS:
        raise AssertionError(f"Unexpected WindowBounds: {bwsp.get('WindowBounds')}")
    if bwsp.get("ShowToolbar") or bwsp.get("ShowStatusBar") or bwsp.get("ShowSidebar"):
        raise AssertionError(f"Unexpected Finder chrome visible in bwsp: {bwsp}")

    icvp_raw = records.get((".", "icvp"))
    if not icvp_raw:
        raise AssertionError("Missing '.' icvp record")
    icvp = plistlib.loads(icvp_raw)
    if icvp.get("backgroundType") != 2:
        raise AssertionError(f"Expected backgroundType == 2, got {icvp.get('backgroundType')}")
    if icvp.get("iconSize") != ICON_SIZE or icvp.get("textSize") != TEXT_SIZE:
        raise AssertionError(f"Unexpected icon/text size: {icvp.get('iconSize')} / {icvp.get('textSize')}")
    if icvp.get("arrangeBy") != "none":
        raise AssertionError(f"Expected arrangeBy == 'none', got {icvp.get('arrangeBy')}")

    alias = icvp.get("backgroundImageAlias")
    if not isinstance(alias, (bytes, bytearray)) or len(alias) < 150:
        raise AssertionError("Missing or invalid backgroundImageAlias")
    alias_size, alias_ver, alias_kind = struct.unpack_from(">HHH", alias, 4)
    if alias_ver != 2 or alias_kind != 0 or alias_size != len(alias):
        raise AssertionError(f"Invalid Alias v2 header: size={alias_size}/{len(alias)} ver={alias_ver} kind={alias_kind}")
    if b"background.tiff" not in alias:
        raise AssertionError("backgroundImageAlias does not reference background.tiff")

    if records.get((".", "vSrn")) != 1:
        raise AssertionError(f"Expected '.' vSrn == 1, got {records.get(('.', 'vSrn'))}")
    if records.get((".", "vstl")) != b"icnv":
        raise AssertionError(f"Expected '.' vstl == b'icnv', got {records.get(('.', 'vstl'))!r}")

    app_iloc = records.get(("Tendedero.app", "Iloc"))
    apps_iloc = records.get(("Applications", "Iloc"))
    if not app_iloc or len(app_iloc) < 8:
        raise AssertionError("Missing Tendedero.app Iloc")
    if not apps_iloc or len(apps_iloc) < 8:
        raise AssertionError("Missing Applications Iloc")
    if struct.unpack_from(">II", app_iloc, 0) != APP_POS:
        raise AssertionError(f"Unexpected Tendedero.app Iloc: {struct.unpack_from('>II', app_iloc, 0)}")
    if struct.unpack_from(">II", apps_iloc, 0) != APPLICATIONS_POS:
        raise AssertionError(f"Unexpected Applications Iloc: {struct.unpack_from('>II', apps_iloc, 0)}")
    return records


def main() -> int:
    if len(sys.argv) < 3 or sys.argv[1] not in ("write", "verify"):
        print(__doc__.strip(), file=sys.stderr)
        return 2

    mode = sys.argv[1]
    mount_path = sys.argv[2]
    if mode == "write":
        volume_name = sys.argv[3] if len(sys.argv) > 3 else os.path.basename(os.path.abspath(mount_path))
        data = build_dsstore_bytes(mount_path, volume_name)
        out = os.path.join(mount_path, ".DS_Store")
        with open(out, "wb") as f:
            f.write(data)
        verify_mount(mount_path)
        print(f"Wrote and verified {out} ({len(data)} bytes)")
        return 0

    records = verify_mount(mount_path)
    print(f"Verified DMG layout in {mount_path} (vstl = {records.get(('.', 'vstl'))!r})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
