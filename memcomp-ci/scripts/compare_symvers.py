#!/usr/bin/env python3
"""Compare KMI symbol tables while allowing zsmalloc module ownership to move."""

from __future__ import annotations

import sys
from pathlib import Path


ALLOWED_OWNER_MOVES = {
    "zs_create_pool",
    "zs_destroy_pool",
    "zs_malloc",
    "zs_map_object",
    "zs_unmap_object",
    "zs_free",
}


def read_symvers(path: Path) -> dict[str, tuple[str, str, str, str]]:
    symbols: dict[str, tuple[str, str, str, str]] = {}
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        fields = raw.split("\t")
        if len(fields) < 3:
            continue
        crc, name, owner = fields[:3]
        export_type = fields[3] if len(fields) > 3 else ""
        namespace = fields[4] if len(fields) > 4 else ""
        symbols[name] = (crc.lower(), owner, export_type, namespace)
    return symbols


def main() -> int:
    if len(sys.argv) != 3:
        print(f"usage: {Path(sys.argv[0]).name} BASELINE_SYMVERS CANDIDATE_SYMVERS", file=sys.stderr)
        return 2

    baseline = read_symvers(Path(sys.argv[1]))
    candidate = read_symvers(Path(sys.argv[2]))
    missing = sorted(set(baseline) - set(candidate))
    added = sorted(set(candidate) - set(baseline))
    changed = []

    for name in sorted(set(baseline) & set(candidate)):
        if baseline[name] == candidate[name]:
            continue
        b_crc, b_owner, b_type, b_ns = baseline[name]
        c_crc, c_owner, c_type, c_ns = candidate[name]
        owner_move_ok = (
            name in ALLOWED_OWNER_MOVES
            and b_owner == "zsmalloc"
            and c_owner == "vmlinux"
            and b_crc == c_crc
            and b_type == c_type
            and b_ns == c_ns
        )
        if not owner_move_ok:
            changed.append((name, baseline[name], candidate[name]))

    print(f"baseline symbols: {len(baseline)}")
    print(f"candidate symbols: {len(candidate)}")
    print(f"missing: {len(missing)}")
    print(f"added: {len(added)}")
    print(f"changed (excluding allowed zsmalloc owner moves): {len(changed)}")
    for name in missing:
        print(f"MISSING {name} {baseline[name]}")
    for name in added:
        print(f"ADDED {name} {candidate[name]}")
    for name, before, after in changed:
        print(f"CHANGED {name} {before} -> {after}")

    expected = {
        "zs_create_pool": "0xbcf1f0e6",
        "zs_destroy_pool": "0xc69b7ee5",
        "zs_malloc": "0xb29533ee",
        "zs_map_object": "0xc341ae6d",
        "zs_unmap_object": "0x924c46f8",
        "zs_free": "0x958df3ac",
        "module_layout": "0xea759d7f",
    }
    for name, crc in expected.items():
        entry = candidate.get(name)
        if entry is None:
            print(f"EXPECTED_MISSING {name}")
            return 1
        if entry[0] != crc:
            print(f"EXPECTED_CRC_MISMATCH {name} {entry[0]} != {crc}")
            return 1
        print(f"EXPECTED_OK {name} {crc} owner={entry[1]}")

    return 1 if (missing or added or changed) else 0


if __name__ == "__main__":
    raise SystemExit(main())
