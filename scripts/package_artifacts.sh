#!/usr/bin/env bash
set -euo pipefail

AOSP_DIR="${AOSP_DIR:-$PWD/aosp}"
ARTIFACT_DIR="${ARTIFACT_DIR:-$PWD/artifacts}"
META_DIR="$AOSP_DIR/ci-meta"
IMAGE="$AOSP_DIR/out/dist/Image"

ANY_KERNEL3_REPO="${ANY_KERNEL3_REPO:-https://github.com/osm0sis/AnyKernel3.git}"
ANY_KERNEL3_BRANCH="${ANY_KERNEL3_BRANCH:-master}"
ANY_KERNEL3_COMMIT="${ANY_KERNEL3_COMMIT:-41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1}"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

meta() {
    local name="$1"
    local fallback="${2:-unknown}"
    if [[ -f "$META_DIR/$name" ]]; then
        cat "$META_DIR/$name"
    else
        printf '%s\n' "$fallback"
    fi
}

[[ -f "$IMAGE" ]] || die "Image not found: $IMAGE"
[[ -f "$META_DIR/verification_report.txt" ]] \
    || die "verification report missing; run verify_image.sh first"

mkdir -p "$ARTIFACT_DIR" "$AOSP_DIR/out"
cp -f "$IMAGE" "$ARTIFACT_DIR/Image"

stage="$(mktemp -d "$AOSP_DIR/out/ak3.XXXXXX")"
zip_stage="$(mktemp -d "$ARTIFACT_DIR/.zip.XXXXXX")"
zip_tmp="$zip_stage/AnyKernel3.zip"
build_info_tmp="$(mktemp "$ARTIFACT_DIR/.build-info.XXXXXX")"
cleanup() {
    case "$stage" in
        "$AOSP_DIR"/out/ak3.*) rm -rf -- "$stage" ;;
    esac
    case "$zip_stage" in
        "$ARTIFACT_DIR"/.zip.*) rm -rf -- "$zip_stage" ;;
    esac
    rm -f -- "$build_info_tmp"
}
trap cleanup EXIT

git clone --branch "$ANY_KERNEL3_BRANCH" "$ANY_KERNEL3_REPO" "$stage"
if ! git -C "$stage" cat-file -e "${ANY_KERNEL3_COMMIT}^{commit}" 2>/dev/null; then
    git -C "$stage" fetch origin "$ANY_KERNEL3_COMMIT"
fi
git -C "$stage" checkout --detach "$ANY_KERNEL3_COMMIT"
[[ "$(git -C "$stage" rev-parse HEAD)" == "$ANY_KERNEL3_COMMIT" ]] \
    || die "AnyKernel3 checkout did not match pinned commit"

rm -rf -- "$stage/.git" "$stage/.github" "$stage/modules" "$stage/patch" "$stage/ramdisk"
rm -f -- "$stage/README.md"
cp -f "$IMAGE" "$stage/Image"

cat > "$stage/anykernel.sh" <<'EOF'
### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

properties() { '
kernel.string=Xiaomi 14 (houji) GKI 6.1.157 Stage 1
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=houji
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }

BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=0;
NO_MAGISK_CHECK=1;

. tools/ak3-core.sh;

split_boot;
flash_boot;
EOF

zip_name="AnyKernel3-houji-6.1.157-stage1.zip"
zip_path="$ARTIFACT_DIR/$zip_name"
(
    cd "$stage"
    zip -q -r -9 "$zip_tmp" META-INF anykernel.sh tools Image LICENSE
)
mv -f "$zip_tmp" "$zip_path"

entries="$(unzip -Z1 "$zip_path")"
for required_entry in Image anykernel.sh tools/ak3-core.sh META-INF/com/google/android/update-binary; do
    grep -Fqx "$required_entry" <<<"$entries" \
        || die "AnyKernel3 zip missing $required_entry"
done
if grep -Eq '^(modules/|ramdisk/|patch/)|^(vendor_boot|vendor_dlkm|init_boot|dtb|boot\.img|Image\.gz|Image\.lz4)(\.|$)' \
    <<<"$entries"; then
    die "AnyKernel3 zip contains forbidden payloads"
fi

anykernel_text="$(unzip -p "$zip_path" anykernel.sh)"
for required_setting in \
    'do.devicecheck=0' \
    'do.modules=0' \
    'do.systemless=0' \
    'IS_SLOT_DEVICE=1;' \
    'BLOCK=boot;' \
    'NO_MAGISK_CHECK=1;' \
    'PATCH_VBMETA_FLAG=0;' \
    'split_boot;' \
    'flash_boot;'; do
    grep -Fqx "$required_setting" <<<"$anykernel_text" \
        || die "AnyKernel3 setting missing: $required_setting"
done

image_bytes="$(stat -c %s "$ARTIFACT_DIR/Image")"
image_mib="$(awk -v bytes="$image_bytes" 'BEGIN { printf "%.2f", bytes / 1048576 }')"
image_sha256="$(sha256sum "$ARTIFACT_DIR/Image" | awk '{ print $1 }')"
source_image_sha256="$(sha256sum "$IMAGE" | awk '{ print $1 }')"
[[ "$image_sha256" == "$source_image_sha256" ]] \
    || die "artifact Image differs from out/dist/Image"
zip_sha256="$(sha256sum "$zip_path" | awk '{ print $1 }')"

generated_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
workflow_run=""
if [[ -n "${GITHUB_SERVER_URL:-}" && -n "${GITHUB_REPOSITORY:-}" && -n "${GITHUB_RUN_ID:-}" ]]; then
    workflow_run="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

{
    echo "Xiaomi 14 (houji) GKI 2.0 Stage 1 Kernel Build"
    echo "Generated UTC: ${generated_utc}"
    if [[ -n "$workflow_run" ]]; then
        echo "Workflow run: ${workflow_run}"
    fi
    echo
    echo "[AOSP]"
    echo "Manifest branch: $(meta aosp_manifest_branch)"
    echo "Manifest commit: $(meta aosp_manifest_commit)"
    echo "Release tag: $(meta aosp_release_tag)"
    echo "Kernel build ID: $(meta aosp_build_id)"
    echo "Common commit: $(meta aosp_common_commit)"
    echo "Kernel base: $(meta kernel_base_version)"
    echo "Embedded release: $(head -n1 "$META_DIR/linux_version.txt")"
    echo "KMI: android14-11"
    echo "Build command: BUILD_NUMBER=$(meta aosp_build_id) tools/bazel run --config=fast --lto=thin --config=stamp --nokleaf_localversion //common:kernel_aarch64_dist -- --destdir=out/dist"
    echo "Defconfig strategy: $(meta defconfig_strategy)"
    echo "KMI strategy: $(meta kmi_strategy)"
    echo
    echo "[KernelSU-Next]"
    echo "Repository: $(meta ksu_next_repo)"
    echo "Source branch provenance: $(meta ksu_next_declared_branch)"
    echo "Lookup branch: $(meta ksu_next_lookup_branch)"
    echo "Pinned commit: $(meta ksu_next_commit)"
    echo "Version: $(meta ksu_next_version_tag)"
    echo "Official script path: $(meta ksu_next_setup_script)"
    echo "Note: current dev branch uses a separate SUSFS LKM and is incompatible with built-in CONFIG_KSU_SUSFS=y."
    echo
    echo "[SUSFS]"
    echo "Repository: $(meta susfs_repo)"
    echo "Branch: $(meta susfs_branch)"
    echo "Pinned commit: $(meta susfs_commit)"
    echo "Version: $(meta susfs_version)"
    echo "Patch: $(meta susfs_patch)"
    echo "Upstream patch SHA-256: $(meta susfs_patch_sha256)"
    echo "KernelSU side patch: $(meta susfs_ksu_patch_state)"
    echo
    echo "[Baseband-guard]"
    echo "Repository: $(meta bbg_repo)"
    echo "Branch: $(meta bbg_branch)"
    echo "Pinned commit: $(meta bbg_commit)"
    echo "Official script: $(meta bbg_setup_script)"
    echo
    echo "[AnyKernel3]"
    echo "Repository: ${ANY_KERNEL3_REPO}"
    echo "Branch: ${ANY_KERNEL3_BRANCH}"
    echo "Pinned commit: ${ANY_KERNEL3_COMMIT}"
    echo "Settings: do.devicecheck=0, IS_SLOT_DEVICE=1, BLOCK=boot, do.modules=0, split_boot+flash_boot, NO_MAGISK_CHECK=1, PATCH_VBMETA_FLAG=0"
    echo "Target: boot slot only; original ramdisk retained; no modules/vendor_boot/vendor_dlkm payload"
    echo
    echo "[ABI symbol list hashes]"
    cat "$META_DIR/abi_before.sha256"
    echo
    echo "[Image]"
    echo "File: Image"
    echo "Bytes: ${image_bytes}"
    echo "MiB: ${image_mib}"
    echo "SHA-256: ${image_sha256}"
    echo
    echo "[AnyKernel3 zip]"
    echo "File: ${zip_name}"
    echo "SHA-256: ${zip_sha256}"
    echo
    echo "[Configuration verification]"
    sed 's/^/  /' "$META_DIR/verification_report.txt"
    echo
    echo "[Notes]"
    meta ttl_note
    echo "abi_gki_aarch64, protected_exports and protected_modules lists are left untouched; KMI symbol protection data is unchanged."
    echo "CONFIG_MODULE_SIG_PROTECT is disabled so unsigned stock system_dlkm modules can load; without it rfkill.ko and friends fail with -EACCES."
    echo "Device boot/functionality is not verified by this cloud build."
} > "$build_info_tmp"

mv -f "$build_info_tmp" "$ARTIFACT_DIR/build_info.txt"
echo "Packaged artifacts in ${ARTIFACT_DIR}: AnyKernel3 zip, raw Image, build_info.txt."
