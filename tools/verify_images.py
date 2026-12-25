#!/usr/bin/env python3
"""Byte-level verification of repacked houji boot / vendor_boot images."""

from __future__ import annotations

import atexit
import shutil
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import boot_tool as bt

REMOVED = {b"lib/modules/zram.ko", b"lib/modules/zsmalloc.ko"}
REWRITTEN = {
    b"lib/modules/modules.dep",
    b"lib/modules/modules.load",
    b"lib/modules/modules.load.recovery",
}
SKIP_CPIO_FIELDS = {6}  # filesize changes for rewritten text entries


def field(raw: bytes, index: int) -> bytes:
    return raw[6 + 8 * index:14 + 8 * index]


def compare_cpio(stock: bytes, new: bytes, problems: list[str]) -> None:
    s = {e["name"]: e for e in bt.cpio_parse(stock)}
    n = {e["name"]: e for e in bt.cpio_parse(new)}
    expect = set(s) - REMOVED
    if expect != set(n):
        problems.append(
            f"cpio names: extra={sorted(set(n) - expect)} "
            f"missing={sorted(expect - set(n))}"
        )
    for name in sorted(expect & set(n)):
        a, b = s[name], n[name]
        for index in range(14):
            if index in SKIP_CPIO_FIELDS:
                continue
            if field(a["raw"], index) != field(b["raw"], index):
                problems.append(f"{name.decode()}: cpio field {index} differs")
                break
        if a["name"] != b["name"]:
            problems.append(f"cpio name bytes differ: {a['name']!r}")
        if name in REWRITTEN:
            continue
        if a["data"] != b["data"]:
            problems.append(
                f"{name.decode()}: payload differs "
                f"{len(a['data'])} -> {len(b['data'])}"
            )
    for name in sorted(REMOVED):
        if name in n:
            problems.append(f"{name.decode()} still present")


def main() -> int:
    stock_vb, new_vb, stock_boot, new_boot = (Path(arg) for arg in sys.argv[1:5])
    candidate = Path(sys.argv[5]).read_bytes() if len(sys.argv) > 5 else None
    tmp = Path(tempfile.mkdtemp(prefix="memcomp-verify-"))
    atexit.register(shutil.rmtree, tmp, True)
    problems: list[str] = []

    s_raw = stock_vb.read_bytes()
    n_raw = new_vb.read_bytes()
    a = bt.vb_parse(s_raw)
    b = bt.vb_parse(n_raw)
    # payload_end follows the ramdisk size, so it must shrink with a trimmed
    # ramdisk.  The AVB block stays pinned at the stock offset instead.
    for key in (
        "version", "page", "kernel_addr", "ramdisk_addr", "cmdline",
        "tags_addr", "header_size", "dtb_size", "dtb_addr",
        "table_size", "table_num", "table_entry_size",
        "bootconfig_size",
    ):
        if a[key] != b[key]:
            problems.append(f"vendor_boot {key}: {a[key]!r} -> {b[key]!r}")
    if a["dtb"] != b["dtb"]:
        problems.append("vendor_boot dtb differs")
    if a["bootconfig"] != b["bootconfig"]:
        problems.append("vendor_boot bootconfig differs")
    stock_avb = a["payload_end"]
    new_end = b["payload_end"]
    if new_end > stock_avb:
        problems.append(
            f"vendor_boot payload grew past stock AVB offset "
            f"{stock_avb}: {new_end}"
        )
    elif n_raw[stock_avb:] != s_raw[stock_avb:]:
        problems.append(f"vendor_boot AVB block at {stock_avb} differs")
    if n_raw[new_end:stock_avb].strip(b"\0"):
        problems.append("vendor_boot pre-AVB padding is not zero-filled")
    compare_cpio(
        bt.lz4_legacy_decompress(a["vrd"], tmp),
        bt.lz4_legacy_decompress(b["vrd"], tmp),
        problems,
    )

    s_boot = stock_boot.read_bytes()
    n_boot = new_boot.read_bytes()
    x = bt.boot_parse(s_boot)
    y = bt.boot_parse(n_boot)
    expected_cmdline = b"module_blacklist=zram,zsmalloc\0"
    expected_cmdline += b"\0" * (1536 - len(expected_cmdline))
    got_cmdline = y["cmdline"].rstrip(b"\0")
    if y["cmdline"] != expected_cmdline:
        problems.append(f"boot cmdline: {got_cmdline!r}")
    for key in ("version", "header_size", "os_version",
                "signature_size", "ramdisk"):
        if x[key] != y[key]:
            problems.append(f"boot {key}: {x[key]!r} -> {y[key]!r}")
    if x["kernel"] == y["kernel"]:
        problems.append("boot kernel unchanged")
    if n_boot[bt.BOOT_PAGE:bt.BOOT_PAGE + len(y["kernel"])] != y["kernel"]:
        problems.append("repacked boot kernel is not at page offset")
    if candidate is not None and y["kernel"] != candidate:
        problems.append("repacked boot kernel differs from candidate Image")
    sf = bt.avb_footer_parse(s_boot)
    nf = bt.avb_footer_parse(n_boot)
    if not sf or not nf:
        problems.append(f"AVB footer missing: stock={bool(sf)} new={bool(nf)}")
    else:
        s_blob = s_boot[sf["vbmeta_offset"]:sf["vbmeta_offset"] + sf["vbmeta_size"]]
        n_blob = n_boot[nf["vbmeta_offset"]:nf["vbmeta_offset"] + nf["vbmeta_size"]]
        if n_blob != s_blob:
            problems.append("boot vbmeta blob differs from stock")
        if nf["vbmeta_size"] != sf["vbmeta_size"]:
            problems.append(
                f"boot vbmeta size {sf['vbmeta_size']} -> {nf['vbmeta_size']}"
            )
        if nf["vbmeta_offset"] != y["payload_end"]:
            problems.append(
                f"boot vbmeta offset {nf['vbmeta_offset']} != payload end "
                f"{y['payload_end']}"
            )
        if nf["original_image_size"] != nf["vbmeta_offset"] + nf["vbmeta_size"]:
            problems.append("boot AVB original_image_size inconsistent")
        if nf["offset"] != len(n_boot) - bt.AVB_FOOTER_SIZE:
            problems.append("boot AVB footer not at partition tail")
        gap = n_boot[nf["vbmeta_offset"] + nf["vbmeta_size"]:nf["offset"]]
        if gap.strip(b"\0"):
            problems.append("boot AVB gap is not zero-filled")
        if (nf["major"], nf["minor"]) != (sf["major"], sf["minor"]):
            problems.append("boot AVB footer version changed")

    print(
        f"vendor_boot {len(s_raw)} -> {len(n_raw)} bytes, "
        f"ramdisk {a['vrd_size']} -> {b['vrd_size']}"
    )
    print(f"boot kernel {len(x['kernel'])} -> {len(y['kernel'])}")
    if problems:
        for problem in problems:
            print(f"FAIL {problem}")
        return 1
    print("PASS: headers/dtb/bootconfig/AVB region/non-target cpio entries/boot tail byte-identical")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
