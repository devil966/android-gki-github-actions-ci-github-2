#!/usr/bin/env bash
set -euo pipefail

AOSP_DIR="${AOSP_DIR:-$PWD/aosp}"
IMAGE="${1:-$AOSP_DIR/out/dist/Image}"
COMMON="$AOSP_DIR/common"
META_DIR="$AOSP_DIR/ci-meta"
EXPECTED_KERNEL_RELEASE="${EXPECTED_KERNEL_RELEASE:-6.1.157-android14-11-g14047afecd8b-ab16012876}"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

mkdir -p "$META_DIR"
report_tmp="$(mktemp "$META_DIR/.verification.XXXXXX")"
trap 'rm -f -- "$report_tmp"' EXIT

[[ -f "$IMAGE" ]] || die "Image not found: $IMAGE"

image_bytes="$(stat -c %s "$IMAGE")"
min_bytes=$((20 * 1024 * 1024))
max_bytes=$((256 * 1024 * 1024))
if (( image_bytes < min_bytes || image_bytes > max_bytes )); then
    die "Image size ${image_bytes} bytes is outside expected sanity range ${min_bytes}-${max_bytes}"
fi

arm64_magic="$(od -An -tx1 -j56 -N4 "$IMAGE" | tr -d ' \n')"
[[ "$arm64_magic" == "41524d64" ]] \
    || die "Image does not contain the ARM64 Image header magic (got ${arm64_magic})"

version_file="$META_DIR/linux_version.txt"
strings -a "$IMAGE" | grep -E 'Linux version 6\.1\.' > "$version_file" || true
[[ -s "$version_file" ]] || die "no 'Linux version 6.1.' string found in Image"

version_line="$(head -n1 "$version_file")"
case "$version_line" in
    "Linux version ${EXPECTED_KERNEL_RELEASE} "*) ;;
    *) die "unexpected embedded release: $version_line" ;;
esac
if [[ "$version_line" == *-dirty* || "$version_line" == *-maybe-dirty* ]]; then
    die "dirty suffix found in embedded release: $version_line"
fi

config_out="$META_DIR/extracted.config"
config_tmp="$(mktemp "$META_DIR/.extracted-config.XXXXXX")"
trap 'rm -f -- "$report_tmp" "$config_tmp"' EXIT
sh "$COMMON/scripts/extract-ikconfig" "$IMAGE" > "$config_tmp" \
    || die "extract-ikconfig failed for $IMAGE"
[[ -s "$config_tmp" ]] || die "extract-ikconfig returned an empty configuration"
mv -f "$config_tmp" "$config_out"

{
    echo "PASS image_exists $IMAGE"
    echo "PASS image_size_bytes $image_bytes"
    echo "PASS arm64_image_magic 41524d64"
    echo "PASS embedded_version $version_line"
    echo "PASS no_dirty_suffix"
} >> "$report_tmp"

assert_config_line() {
    local line="$1"
    if ! grep -Fqx -- "$line" "$config_out"; then
        die "missing required kernel config: $line"
    fi
    printf 'PASS config %s\n' "$line" >> "$report_tmp"
}

required_lines=(
    'CONFIG_KPROBES=y'
    'CONFIG_OVERLAY_FS=y'
    'CONFIG_KASAN_HW_TAGS=y'
    'CONFIG_DEBUG_INFO_BTF_MODULES=y'
    'CONFIG_MODULE_ALLOW_BTF_MISMATCH=y'
    'CONFIG_KSU=y'
    'CONFIG_KSU_SUSFS=y'
    'CONFIG_KSU_SUSFS_SUS_PATH=y'
    'CONFIG_KSU_SUSFS_SUS_MOUNT=y'
    'CONFIG_KSU_SUSFS_SUS_KSTAT=y'
    'CONFIG_KSU_SUSFS_SPOOF_UNAME=y'
    'CONFIG_KSU_SUSFS_ENABLE_LOG=y'
    'CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y'
    'CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y'
    'CONFIG_KSU_SUSFS_OPEN_REDIRECT=y'
    'CONFIG_KSU_SUSFS_SUS_MAP=y'
    'CONFIG_BBG=y'
    'CONFIG_TCP_CONG_ADVANCED=y'
    'CONFIG_TCP_CONG_BBR=y'
    'CONFIG_DEFAULT_BBR=y'
    'CONFIG_DEFAULT_TCP_CONG="bbr"'
    'CONFIG_TCP_CONG_CUBIC=y'
    'CONFIG_NET_SCH_FQ=y'
    'CONFIG_NET_SCH_FQ_CODEL=y'
    'CONFIG_NET_SCH_CAKE=y'
    'CONFIG_IP_SET=y'
    'CONFIG_IP_SET_MAX=256'
    'CONFIG_IP_SET_BITMAP_IP=y'
    'CONFIG_IP_SET_BITMAP_IPMAC=y'
    'CONFIG_IP_SET_BITMAP_PORT=y'
    'CONFIG_IP_SET_HASH_IP=y'
    'CONFIG_IP_SET_HASH_IPMARK=y'
    'CONFIG_IP_SET_HASH_IPPORT=y'
    'CONFIG_IP_SET_HASH_IPPORTIP=y'
    'CONFIG_IP_SET_HASH_IPPORTNET=y'
    'CONFIG_IP_SET_HASH_IPMAC=y'
    'CONFIG_IP_SET_HASH_MAC=y'
    'CONFIG_IP_SET_HASH_NETPORTNET=y'
    'CONFIG_IP_SET_HASH_NET=y'
    'CONFIG_IP_SET_HASH_NETNET=y'
    'CONFIG_IP_SET_HASH_NETPORT=y'
    'CONFIG_IP_SET_HASH_NETIFACE=y'
    'CONFIG_IP_SET_LIST_SET=y'
    'CONFIG_NETFILTER_XT_SET=y'
    'CONFIG_NETFILTER_XT_TARGET_TPROXY=y'
    'CONFIG_NETFILTER_XT_MATCH_SOCKET=y'
    'CONFIG_NETFILTER_XT_MATCH_CONNMARK=y'
    'CONFIG_NETFILTER_XT_TARGET_CONNMARK=y'
    'CONFIG_NETFILTER_XT_TARGET_HL=y'
    'CONFIG_TRIM_UNUSED_KSYMS=y'
    'CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"'
)
for line in "${required_lines[@]}"; do
    assert_config_line "$line"
done

if grep -Fqx 'CONFIG_MODULE_SIG_PROTECT=y' "$config_out"; then
    die "CONFIG_MODULE_SIG_PROTECT=y would reject stock system_dlkm modules (rfkill.ko: -EACCES)"
fi
echo "PASS config CONFIG_MODULE_SIG_PROTECT is not set" >> "$report_tmp"

lsm_value="$(
    sed -n 's/^CONFIG_LSM="\(.*\)"$/\1/p' "$config_out" | tail -n1
)"
[[ -n "$lsm_value" ]] || die "CONFIG_LSM missing from extracted config"
case ",$lsm_value," in
    *",selinux,"*) ;;
    *) die "CONFIG_LSM does not contain selinux: $lsm_value" ;;
esac
case ",$lsm_value," in
    *",baseband_guard,"*) ;;
    *) die "CONFIG_LSM does not contain baseband_guard: $lsm_value" ;;
esac
if [[ -f "$META_DIR/lsm_final" ]]; then
    expected_lsm="$(cat "$META_DIR/lsm_final")"
    [[ "$lsm_value" == "$expected_lsm" ]] \
        || die "CONFIG_LSM changed: got '$lsm_value', expected '$expected_lsm'"
fi
printf 'PASS config CONFIG_LSM="%s"\n' "$lsm_value" >> "$report_tmp"

abi_check_output="$META_DIR/abi_verification.txt"
if ! (cd "$COMMON" && sha256sum -c "$META_DIR/abi_before.sha256") > "$abi_check_output"; then
    cat "$abi_check_output" >&2
    die "one or more ABI symbol lists changed"
fi
cat "$abi_check_output" >> "$report_tmp"
echo "PASS abi_symbol_lists_unchanged" >> "$report_tmp"

abi_status="$(git -C "$COMMON" status --porcelain -- 'android/abi_gki_aarch64*')"
if [[ -n "$abi_status" ]]; then
    printf '%s\n' "$abi_status" >&2
    die "untracked or modified ABI symbol list detected"
fi

if ! grep -Fqx 'CONFIG_NETFILTER_XT_TARGET_TTL=y' "$config_out"; then
    echo "PASS ttl_via_merged_hl_config CONFIG_NETFILTER_XT_TARGET_HL=y" >> "$report_tmp"
fi

image_sha256="$(sha256sum "$IMAGE" | awk '{ print $1 }')"
image_mib="$(awk -v bytes="$image_bytes" 'BEGIN { printf "%.2f", bytes / 1048576 }')"
{
    echo "PASS image_sha256 $image_sha256"
    echo "PASS image_mib $image_mib"
} >> "$report_tmp"

mv -f "$report_tmp" "$META_DIR/verification_report.txt"
echo "Image verification passed: ${image_bytes} bytes (${image_mib} MiB), ${image_sha256}."
