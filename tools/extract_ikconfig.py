#!/usr/bin/env python3
"""Extract the embedded kernel config (IKCONFIG) from a raw boot image."""

from __future__ import annotations

import sys
import zlib
from pathlib import Path


KEYS = (
    "CONFIG_IKCONFIG",
    "CONFIG_SWAP=",
    "CONFIG_MODULE_SIG=",
    "CONFIG_MODULE_SIG_PROTECT",
    "CONFIG_MODULE_SIG_FORCE",
    "CONFIG_MODULE_SIG_ALL",
    "CONFIG_MODVERSIONS",
    "CONFIG_ZRAM=",
    "CONFIG_ZSWAP=",
    "CONFIG_ZSMALLOC=",
    "CONFIG_MEMCOMP",
    "CONFIG_CRYPTO_ZSTD",
    "CONFIG_CRYPTO_LZ4",
    "CONFIG_ZSTD_",
    "CONFIG_LZ4_",
    "CONFIG_LTO_",
)


def extract(path: Path) -> str | None:
    data = path.read_bytes()
    idx = data.find(b"IKCFG_ST")
    if idx < 0:
        return None
    start = data.find(b"\x1f\x8b\x08", idx, idx + 64)
    if start < 0:
        return None
    decomp = zlib.decompressobj(16 + zlib.MAX_WBITS)
    try:
        return decomp.decompress(data[start:]).decode("utf-8", "replace")
    except zlib.error as exc:
        return f"decompress error: {exc}"


def main() -> int:
    for arg in sys.argv[1:]:
        path = Path(arg)
        print(f"=== {path.name} ({path.stat().st_size} bytes)")
        text = extract(path)
        if not text:
            print("  no embedded config")
            continue
        for line in text.splitlines():
            if line.startswith(KEYS) or line.startswith((
                "# CONFIG_MODULE_SIG",
                "# CONFIG_MODVERSIONS",
                "# CONFIG_ZRAM",
                "# CONFIG_ZSWAP",
            )):
                print(f"  {line}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
