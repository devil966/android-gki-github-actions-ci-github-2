#!/usr/bin/env bash
set -euo pipefail

AOSP_DIR="${AOSP_DIR:-$PWD/aosp}"
COMMON="$AOSP_DIR/common"
META_DIR="$AOSP_DIR/ci-meta"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

mkdir -p "$AOSP_DIR/out" "$META_DIR"
tmp_dir="$(mktemp -d "$AOSP_DIR/out/config.XXXXXX")"
case "$tmp_dir" in
    "$AOSP_DIR"/out/config.*) ;;
    *) die "unexpected temporary directory: $tmp_dir" ;;
esac
cleanup() {
    rm -rf -- "$tmp_dir"
}
trap cleanup EXIT

clang_version="$(
    sed -n 's/^CLANG_VERSION=//p' "$COMMON/build.config.constants" | head -n1
)"
clang_bin="$AOSP_DIR/prebuilts/clang/host/linux-x86/clang-${clang_version}/bin"
if [[ ! -x "$clang_bin/clang" ]]; then
    clang_dir="$(
        find "$AOSP_DIR/prebuilts/clang/host/linux-x86" \
            -mindepth 1 -maxdepth 1 -type d -name 'clang-*' \
            | sort -V | tail -n1
    )"
    clang_bin="$clang_dir/bin"
fi
[[ -x "$clang_bin/clang" ]] || die "AOSP prebuilt clang not found under $AOSP_DIR"
export PATH="$clang_bin:$PATH"
command -v pahole >/dev/null 2>&1 \
    || die "pahole is required so BTF module options survive savedefconfig"

tool_args=(ARCH=arm64 LLVM=1)
make -C "$COMMON" O="$tmp_dir" "${tool_args[@]}" gki_defconfig >/dev/null

config_file="$tmp_dir/.config"
[[ -f "$config_file" ]] || die "gki_defconfig did not produce a .config"

lsm_before="$(
    sed -n 's/^CONFIG_LSM="\(.*\)"$/\1/p' "$config_file" | tail -n1
)"
[[ -n "$lsm_before" ]] || die "unable to determine the current CONFIG_LSM list"
case ",$lsm_before," in
    *",selinux,"*) ;;
    *) die "current CONFIG_LSM does not contain selinux: $lsm_before" ;;
esac

if [[ ",$lsm_before," == *",baseband_guard,"* ]]; then
    lsm_final="$lsm_before"
else
    lsm_final="${lsm_before},baseband_guard"
fi

enable_configs=(
    KSU
    KSU_SUSFS
    KSU_SUSFS_SUS_PATH
    KSU_SUSFS_SUS_MOUNT
    KSU_SUSFS_SUS_KSTAT
    KSU_SUSFS_SPOOF_UNAME
    KSU_SUSFS_ENABLE_LOG
    KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS
    KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG
    KSU_SUSFS_OPEN_REDIRECT
    KSU_SUSFS_SUS_MAP
    KPROBES
    OVERLAY_FS
    DEBUG_INFO_BTF_MODULES
    MODULE_ALLOW_BTF_MISMATCH
    TCP_CONG_ADVANCED
    TCP_CONG_BBR
    DEFAULT_BBR
    TCP_CONG_CUBIC
    NET_SCH_FQ
    NET_SCH_FQ_CODEL
    NET_SCH_CAKE
    IP_SET
    IP_SET_BITMAP_IP
    IP_SET_BITMAP_IPMAC
    IP_SET_BITMAP_PORT
    IP_SET_HASH_IP
    IP_SET_HASH_IPMARK
    IP_SET_HASH_IPPORT
    IP_SET_HASH_IPPORTIP
    IP_SET_HASH_IPPORTNET
    IP_SET_HASH_IPMAC
    IP_SET_HASH_MAC
    IP_SET_HASH_NETPORTNET
    IP_SET_HASH_NET
    IP_SET_HASH_NETNET
    IP_SET_HASH_NETPORT
    IP_SET_HASH_NETIFACE
    IP_SET_LIST_SET
    NETFILTER_XT_SET
    NETFILTER_XT_TARGET_TPROXY
    NETFILTER_XT_MATCH_SOCKET
    NETFILTER_XT_MATCH_CONNMARK
    NETFILTER_XT_TARGET_CONNMARK
    NETFILTER_XT_TARGET_HL
    BBG
)

disable_configs=(
    TCP_CONG_BIC
    TCP_CONG_WESTWOOD
    TCP_CONG_HTCP
    MODULE_SIG_PROTECT
)

for symbol in "${enable_configs[@]}"; do
    "$COMMON/scripts/config" --file "$config_file" --enable "$symbol"
done
for symbol in "${disable_configs[@]}"; do
    "$COMMON/scripts/config" --file "$config_file" --disable "$symbol"
done

"$COMMON/scripts/config" --file "$config_file" --set-val IP_SET_MAX 256
"$COMMON/scripts/config" --file "$config_file" --set-str LSM "$lsm_final"
"$COMMON/scripts/config" --file "$config_file" --set-str DEFAULT_TCP_CONG bbr

ttl_note="CONFIG_NETFILTER_XT_TARGET_TTL is not a Kconfig symbol in 6.1.157; CONFIG_NETFILTER_XT_TARGET_HL=y provides both IPv4 TTL and IPv6 HL."
if grep -Eq '^[[:space:]]*config[[:space:]]+NETFILTER_XT_TARGET_TTL$' \
    "$COMMON/net/netfilter/Kconfig"; then
    "$COMMON/scripts/config" --file "$config_file" --enable NETFILTER_XT_TARGET_TTL
    ttl_note="CONFIG_NETFILTER_XT_TARGET_TTL and CONFIG_NETFILTER_XT_TARGET_HL are both enabled."
fi

make -C "$COMMON" O="$tmp_dir" "${tool_args[@]}" olddefconfig >/dev/null
make -C "$COMMON" O="$tmp_dir" "${tool_args[@]}" savedefconfig >/dev/null

for expected in \
    'CONFIG_BBG=y' \
    'CONFIG_KSU=y' \
    'CONFIG_KSU_SUSFS=y' \
    'CONFIG_DEFAULT_TCP_CONG="bbr"' \
    'CONFIG_IP_SET=y' \
    'CONFIG_NETFILTER_XT_SET=y' \
    'CONFIG_KASAN_HW_TAGS=y' \
    'CONFIG_DEBUG_INFO_BTF_MODULES=y' \
    'CONFIG_MODULE_ALLOW_BTF_MISMATCH=y' \
    'CONFIG_NETFILTER_XT_TARGET_HL=y'; do
    grep -Fqx "$expected" "$config_file" \
        || die "dependency resolution dropped $expected"
done
if grep -Fqx 'CONFIG_KASAN_GENERIC=y' "$config_file"; then
    die "KASAN fell back to generic mode instead of hardware tags"
fi
if grep -Fqx 'CONFIG_MODULE_SIG_PROTECT=y' "$config_file"; then
    die "MODULE_SIG_PROTECT survived; stock system_dlkm modules would be rejected"
fi
grep -Fqx "CONFIG_LSM=\"$lsm_final\"" "$config_file" \
    || die "dependency resolution changed CONFIG_LSM"

cp -f "$tmp_dir/defconfig" "$COMMON/arch/arm64/configs/gki_defconfig"
grep -Fqx "CONFIG_LSM=\"$lsm_final\"" "$COMMON/arch/arm64/configs/gki_defconfig" \
    || die "CONFIG_LSM was not persisted in canonical gki_defconfig"
grep -Fqx 'CONFIG_MODULE_ALLOW_BTF_MISMATCH=y' "$COMMON/arch/arm64/configs/gki_defconfig" \
    || die "CONFIG_MODULE_ALLOW_BTF_MISMATCH was not persisted in canonical gki_defconfig"
if grep -Fqx 'CONFIG_MODULE_SIG_PROTECT=y' "$COMMON/arch/arm64/configs/gki_defconfig"; then
    die "MODULE_SIG_PROTECT was not disabled in canonical gki_defconfig"
fi

{
    printf '%s\n' "$lsm_before"
} > "$META_DIR/lsm_before"
{
    printf '%s\n' "$lsm_final"
} > "$META_DIR/lsm_final"
{
    printf '%s\n' "$ttl_note"
} > "$META_DIR/ttl_note"
{
    printf '%s\n' "Kleaf check_defconfig retained; canonical defconfig generated with savedefconfig"
} > "$META_DIR/defconfig_strategy"
{
    printf '%s\n' "Kleaf trim_nonlisted_kmi + combined abi_symbollist.raw retained; ABI lists untouched"
} > "$META_DIR/kmi_strategy"

echo "Configured canonical gki_defconfig; CONFIG_LSM=${lsm_final}."
