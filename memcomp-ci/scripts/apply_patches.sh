#!/usr/bin/env bash
set -euo pipefail

COMMON="${AOSP_DIR:?AOSP_DIR is required}/common"
PATCH_DIR="${PATCH_DIR:?PATCH_DIR is required}"

[[ -d "$COMMON/.git" ]] || { echo "missing common git tree: $COMMON" >&2; exit 1; }
[[ -d "$PATCH_DIR" ]] || { echo "missing patch directory: $PATCH_DIR" >&2; exit 1; }

mapfile -t patches < <(find "$PATCH_DIR" -maxdepth 1 -type f -name '*.patch' | sort)
[[ "${#patches[@]}" -gt 0 ]] || { echo "no memcomp patches found" >&2; exit 1; }

for patch in "${patches[@]}"; do
    echo "Applying $(basename "$patch")"
    git -C "$COMMON" apply --check "$patch"
    git -C "$COMMON" apply "$patch"
done

if find "$COMMON" -type f \( -name '*.rej' -o -name '*.orig' \) -print -quit | grep -q .; then
    echo "patch application left reject/orig files" >&2
    find "$COMMON" -type f \( -name '*.rej' -o -name '*.orig' \) -print >&2
    exit 1
fi

git -C "$COMMON" diff --check
grep -q '^CONFIG_MEMCOMP=y$' "$COMMON/arch/arm64/configs/gki_defconfig"
grep -q '^CONFIG_CRYPTO_LZ4KD=y$' "$COMMON/arch/arm64/configs/gki_defconfig" || {
    echo "gki_defconfig does not enable CONFIG_CRYPTO_LZ4KD" >&2
    exit 1
}
grep -q '^# CONFIG_ZRAM is not set$' "$COMMON/arch/arm64/configs/gki_defconfig"
grep -q '^# CONFIG_ZSWAP is not set$' "$COMMON/arch/arm64/configs/gki_defconfig"
if grep -q 'drivers/block/zram/zram.ko' "$COMMON/modules.bzl"; then
    echo "modules.bzl still declares zram.ko" >&2
    exit 1
fi
if grep -q 'mm/zsmalloc.ko' "$COMMON/modules.bzl"; then
    echo "modules.bzl still declares zsmalloc.ko" >&2
    exit 1
fi

echo "Applied ${#patches[@]} memcomp patches."
git -C "$COMMON" status --short
