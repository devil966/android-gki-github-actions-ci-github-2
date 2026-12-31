#!/usr/bin/env bash
set -euo pipefail

COMMON="${AOSP_DIR:?AOSP_DIR is required}/common"
OUT_DIR="${AOSP_DIR:?AOSP_DIR is required}/out"
CLANG_ROOT="$AOSP_DIR/prebuilts/clang/host/linux-x86"
MEMCOMP_VARIANT="${MEMCOMP_VARIANT:-production}"

case "$MEMCOMP_VARIANT" in
    production|diagnostic) ;;
    *)
        echo "unsupported MEMCOMP_VARIANT: $MEMCOMP_VARIANT" >&2
        exit 1
        ;;
esac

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

mkdir -p "$OUT_DIR"
tmp_dir="$(mktemp -d "$OUT_DIR/config.XXXXXX")"
cleanup() { rm -rf -- "$tmp_dir"; }
trap cleanup EXIT

export PATH="$clang_bin:$PATH"
make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 gki_defconfig >/dev/null
make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 olddefconfig >/dev/null

# The stock system_dlkm modules are signed with an OEM key this build cannot
# reproduce. Keeping GKI symbol protection on makes them fail signature
# verification and then reject every module that exports a protected symbol
# (rfkill first), which leaves wifi/bluetooth unloadable and the device stuck
# on the boot animation. MODULE_SIG and MODVERSIONS both stay enabled.
"$COMMON/scripts/config" --file "$tmp_dir/.config" --disable MODULE_SIG_PROTECT
for symbol in TCP_CONG_ADVANCED TCP_CONG_BBR TCP_CONG_ROCCET TCP_CONG_CUBIC NET_SCH_FQ DEFAULT_BBR; do
    "$COMMON/scripts/config" --file "$tmp_dir/.config" --enable "$symbol"
done
for symbol in DEFAULT_CUBIC TCP_CONG_BIC TCP_CONG_WESTWOOD TCP_CONG_HTCP; do
    "$COMMON/scripts/config" --file "$tmp_dir/.config" --disable "$symbol"
done
for symbol in MEMCOMP_DEBUG_STATS MEMCOMP_PROACTIVE_CONTROLLER; do
    if [[ "$MEMCOMP_VARIANT" == diagnostic ]]; then
        "$COMMON/scripts/config" --file "$tmp_dir/.config" --enable "$symbol"
    else
        "$COMMON/scripts/config" --file "$tmp_dir/.config" --disable "$symbol"
    fi
done
"$COMMON/scripts/config" --file "$tmp_dir/.config" --set-str DEFAULT_TCP_CONG bbr
make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 olddefconfig >/dev/null

config="$tmp_dir/.config"
for line in \
    'CONFIG_MEMCOMP=y' \
    'CONFIG_ZSMALLOC=y' \
    'CONFIG_CRYPTO_LZ4KD=y' \
    'CONFIG_TCP_CONG_ADVANCED=y' \
    'CONFIG_TCP_CONG_BBR=y' \
    'CONFIG_TCP_CONG_ROCCET=y' \
    'CONFIG_TCP_CONG_CUBIC=y' \
    'CONFIG_NET_SCH_FQ=y' \
    'CONFIG_DEFAULT_BBR=y' \
    'CONFIG_DEFAULT_TCP_CONG="bbr"' \
    'CONFIG_CRYPTO_ZSTD=y' \
    'CONFIG_ZSTD_COMPRESS=y' \
    'CONFIG_ZSTD_DECOMPRESS=y' \
    'CONFIG_XXHASH=y' \
    'CONFIG_MODULE_SIG=y' \
    'CONFIG_MODVERSIONS=y'; do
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
if grep -Fqx 'CONFIG_MEMCOMP_KUNIT_TEST=y' "$config"; then
    echo "production config unexpectedly enables CONFIG_MEMCOMP_KUNIT_TEST" >&2
    exit 1
fi
for symbol in MEMCOMP_DEBUG_STATS MEMCOMP_PROACTIVE_CONTROLLER; do
    if [[ "$MEMCOMP_VARIANT" == diagnostic ]]; then
        grep -Fqx "CONFIG_${symbol}=y" "$config" || {
            echo "diagnostic config dropped CONFIG_${symbol}=y" >&2
            exit 1
        }
    elif grep -Fqx "CONFIG_${symbol}=y" "$config"; then
        echo "production config unexpectedly enables CONFIG_${symbol}" >&2
        exit 1
    fi
done

make -C "$COMMON" O="$tmp_dir" ARCH=arm64 LLVM=1 savedefconfig >/dev/null
cp -f "$tmp_dir/defconfig" "$COMMON/arch/arm64/configs/gki_defconfig"

# savedefconfig omits symbols equal to their default, so a disabled ZRAM/ZSWAP
# disappears instead of appearing as "is not set". Only the non-default
# MEMCOMP switch must survive verbatim; Kleaf check_defconfig validates the rest.
grep -Fqx 'CONFIG_MEMCOMP=y' "$COMMON/arch/arm64/configs/gki_defconfig" || {
    echo "savedefconfig dropped CONFIG_MEMCOMP=y" >&2
    exit 1
}
grep -Fqx 'CONFIG_CRYPTO_LZ4KD=y' "$COMMON/arch/arm64/configs/gki_defconfig" || {
    echo "savedefconfig dropped CONFIG_CRYPTO_LZ4KD=y" >&2
    exit 1
}
grep -Fqx 'CONFIG_TCP_CONG_ROCCET=y' "$COMMON/arch/arm64/configs/gki_defconfig" || {
    echo "savedefconfig dropped CONFIG_TCP_CONG_ROCCET=y" >&2
    exit 1
}
for symbol in MEMCOMP_DEBUG_STATS MEMCOMP_PROACTIVE_CONTROLLER; do
    if [[ "$MEMCOMP_VARIANT" == diagnostic ]]; then
        grep -Fqx "CONFIG_${symbol}=y" "$COMMON/arch/arm64/configs/gki_defconfig" || {
            echo "savedefconfig dropped CONFIG_${symbol}=y" >&2
            exit 1
        }
    elif grep -Fqx "CONFIG_${symbol}=y" "$COMMON/arch/arm64/configs/gki_defconfig"; then
        echo "savedefconfig kept CONFIG_${symbol}=y in production" >&2
        exit 1
    fi
done
if grep -Eq '^CONFIG_ZRAM=|^CONFIG_ZSWAP=' "$COMMON/arch/arm64/configs/gki_defconfig"; then
    echo "savedefconfig left ZRAM or ZSWAP enabled" >&2
    exit 1
fi

# Keep GKI module protection off: the stock system_dlkm modules are signed with
# an OEM key this build cannot reproduce, so any module that exports a protected
# symbol (rfkill first) is rejected with -EACCES and wifi/bluetooth never load.
if grep -Fqx 'CONFIG_MODULE_SIG_PROTECT=y' "$COMMON/arch/arm64/configs/gki_defconfig"; then
    echo "savedefconfig re-enabled MODULE_SIG_PROTECT" >&2
    exit 1
fi

echo "Canonical memcomp gki_defconfig generated (variant=${MEMCOMP_VARIANT})."
