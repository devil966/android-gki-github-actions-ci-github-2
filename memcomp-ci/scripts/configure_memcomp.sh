#!/usr/bin/env bash
set -euo pipefail

COMMON="${AOSP_DIR:?AOSP_DIR is required}/common"
OUT_DIR="${AOSP_DIR:?AOSP_DIR is required}/out"
CLANG_ROOT="$AOSP_DIR/prebuilts/clang/host/linux-x86"

clang_bin="$CLANG_ROOT/clang-r487747c/bin"
if [[ ! -x "$clang_bin/clang" ]]; then
    clang_bin="$(
        find "$CLANG_ROOT" -mindepth 2 -maxdepth 2 -type f -name clang -printf '%h\n' \
            | sort -V | tail -n1
    )"
fi
[[ -x "$clang_bin/clang" ]] || {
    echo "AOSP clang not found under $CLANG_ROOT" >&2
    exit 1
}

tmp_dir="$(mktemp -d "$OUT_DIR/config.XXXXXX")"
cleanup() { rm -rf -- "$tmp_dir"; }
trap cleanup EXIT

export PATH="$clang_bin:$PATH"
make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 gki_defconfig >/dev/null
make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 olddefconfig >/dev/null

config="$tmp_dir/.config"
for line in \
    'CONFIG_MEMCOMP=y' \
    'CONFIG_ZSMALLOC=y' \
    'CONFIG_CRYPTO_ZSTD=y' \
    'CONFIG_ZSTD_COMPRESS=y' \
    'CONFIG_ZSTD_DECOMPRESS=y' \
    'CONFIG_XXHASH=y' \
    'CONFIG_MODVERSIONS=y' \
    'CONFIG_TRIM_UNUSED_KSYMS=y'; do
    grep -Fqx "$line" "$config" || {
        echo "missing required config: $line" >&2
        exit 1
    }
done
grep -Fqx '# CONFIG_ZRAM is not set' "$config" || {
    echo "ZRAM is still enabled" >&2
    exit 1
}
grep -Fqx '# CONFIG_ZSWAP is not set' "$config" || {
    echo "ZSWAP is still enabled" >&2
    exit 1
}
for line in 'CONFIG_MEMCOMP_KUNIT_TEST' 'CONFIG_MEMCOMP_DEBUG_STATS' 'CONFIG_MEMCOMP_PROACTIVE_CONTROLLER'; do
    if grep -Fqx "$line=y" "$config"; then
        echo "production config unexpectedly enables $line" >&2
        exit 1
    fi
done

make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 savedefconfig >/dev/null
cp -f "$tmp_dir/defconfig" "$COMMON/arch/arm64/configs/gki_defconfig"

for line in \
    'CONFIG_MEMCOMP=y' \
    'CONFIG_ZSMALLOC=y' \
    'CONFIG_CRYPTO_ZSTD=y' \
    'CONFIG_ZSTD_COMPRESS=y' \
    'CONFIG_ZSTD_DECOMPRESS=y' \
    'CONFIG_XXHASH=y' \
    'CONFIG_MODVERSIONS=y' \
    'CONFIG_TRIM_UNUSED_KSYMS=y'; do
    grep -Fqx "$line" "$COMMON/arch/arm64/configs/gki_defconfig" || {
        echo "savedefconfig dropped $line" >&2
        exit 1
    }
done
grep -Fqx '# CONFIG_ZRAM is not set' "$COMMON/arch/arm64/configs/gki_defconfig" || {
    echo "savedefconfig left ZRAM enabled" >&2
    exit 1
}
grep -Fqx '# CONFIG_ZSWAP is not set' "$COMMON/arch/arm64/configs/gki_defconfig" || {
    echo "savedefconfig left ZSWAP enabled" >&2
    exit 1
}

echo "Canonical memcomp gki_defconfig generated."
