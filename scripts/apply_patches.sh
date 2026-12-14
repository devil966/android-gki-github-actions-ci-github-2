#!/usr/bin/env bash
set -euo pipefail

AOSP_DIR="${AOSP_DIR:-$PWD/aosp}"
COMMON="$AOSP_DIR/common"
META_DIR="$AOSP_DIR/ci-meta"
UPSTREAMS="$AOSP_DIR/upstreams"

KSU_NEXT_REPO="${KSU_NEXT_REPO:-https://github.com/KernelSU-Next/KernelSU-Next.git}"
KSU_NEXT_LOOKUP_BRANCH="${KSU_NEXT_LOOKUP_BRANCH:-dev}"
KSU_NEXT_COMMIT="${KSU_NEXT_COMMIT:-3438d6aa431f96a23f9e625bec3d53ce1fb14161}"
KSU_NEXT_VERSION_TAG="${KSU_NEXT_VERSION_TAG:-v3.3.0-52-g3438d6aa}"

SUSFS_REPO="${SUSFS_REPO:-https://gitlab.com/simonpunk/susfs4ksu.git}"
SUSFS_BRANCH="${SUSFS_BRANCH:-gki-android14-6.1}"
SUSFS_COMMIT="${SUSFS_COMMIT:-5727f79e3a7175cfb0e1a754fc2ed78eaf866237}"
SUSFS_VERSION="${SUSFS_VERSION:-v2.3.0}"
SUSFS_PATCH_SHA256="${SUSFS_PATCH_SHA256:-9a82177c55ba1eecf25e2999abd0bb9a62eaf9087667a72a05bd42b085207781}"

BBG_REPO="${BBG_REPO:-https://github.com/vc-teahouse/Baseband-guard.git}"
BBG_BRANCH="${BBG_BRANCH:-main}"
BBG_COMMIT="${BBG_COMMIT:-48d9fdea643bcb41d204541400e9d8656b97a54f}"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

write_meta() {
    printf '%s\n' "$2" > "$META_DIR/$1"
}

clone_exact() {
    local url="$1"
    local directory="$2"
    local branch="$3"
    local commit="$4"

    if [[ ! -d "$directory/.git" ]]; then
        git clone --branch "$branch" "$url" "$directory"
    fi
    if ! git -C "$directory" cat-file -e "${commit}^{commit}" 2>/dev/null; then
        git -C "$directory" fetch origin "$commit"
    fi
    git -C "$directory" checkout --detach "$commit"
    local actual
    actual="$(git -C "$directory" rev-parse HEAD)"
    [[ "$actual" == "$commit" ]] || die "$directory is $actual, expected $commit"
}

mkdir -p "$META_DIR" "$UPSTREAMS"
[[ -d "$COMMON/.git" ]] || die "AOSP common checkout not found: $COMMON"

# 1. KernelSU-Next built-in GKI integration using the last official built-in SUSFS snapshot.
KSU_DIR="$AOSP_DIR/KernelSU-Next"
clone_exact "$KSU_NEXT_REPO" "$KSU_DIR" "$KSU_NEXT_LOOKUP_BRANCH" "$KSU_NEXT_COMMIT"
git -C "$KSU_DIR" checkout -B dev-susfs "$KSU_NEXT_COMMIT" >/dev/null

[[ -f "$KSU_DIR/kernel/setup.sh" ]] || die "KernelSU-Next kernel/setup.sh missing"
[[ -f "$KSU_DIR/kernel/Kconfig" ]] || die "KernelSU-Next kernel/Kconfig missing"
grep -q '^config KSU_SUSFS$' "$KSU_DIR/kernel/Kconfig" \
    || die "pinned KernelSU-Next commit does not provide CONFIG_KSU_SUSFS"

mkdir -p "$COMMON/drivers"
kernel_rel="$(realpath --relative-to="$COMMON/drivers" "$KSU_DIR/kernel")"
ln -sfn "$kernel_rel" "$COMMON/drivers/kernelsu"

ksu_makefile_entry="obj-\$(CONFIG_KSU) += kernelsu/"
if ! grep -Fqx "$ksu_makefile_entry" "$COMMON/drivers/Makefile"; then
    printf '\n%s\n' "$ksu_makefile_entry" >> "$COMMON/drivers/Makefile"
fi
[[ "$(grep -Fxc "$ksu_makefile_entry" "$COMMON/drivers/Makefile")" -eq 1 ]] \
    || die "duplicate KernelSU entry in drivers/Makefile"

python3 - "$COMMON/drivers/Kconfig" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
entry = 'source "drivers/kernelsu/Kconfig"'
if entry not in text:
    lines = text.splitlines(keepends=True)
    positions = [index for index, line in enumerate(lines) if line.strip() == "endmenu"]
    if not positions:
        raise SystemExit("drivers/Kconfig has no endmenu")
    lines.insert(positions[-1], entry + "\n")
    path.write_text("".join(lines), encoding="utf-8")
PY
[[ "$(grep -Fxc 'source "drivers/kernelsu/Kconfig"' "$COMMON/drivers/Kconfig")" -eq 1 ]] \
    || die "duplicate KernelSU source entry in drivers/Kconfig"

write_meta ksu_next_repo "$KSU_NEXT_REPO"
write_meta ksu_next_declared_branch "dev-susfs (historical; removed from current branches)"
write_meta ksu_next_lookup_branch "$KSU_NEXT_LOOKUP_BRANCH"
write_meta ksu_next_commit "$KSU_NEXT_COMMIT"
write_meta ksu_next_version_tag "$KSU_NEXT_VERSION_TAG"
write_meta ksu_next_setup_script "kernel/setup.sh"

# 2. SUSFS v2.3.0 common-side patch, with one explicit AOSP r29 context adaptation.
SUSFS_DIR="$UPSTREAMS/susfs4ksu"
clone_exact "$SUSFS_REPO" "$SUSFS_DIR" "$SUSFS_BRANCH" "$SUSFS_COMMIT"

susfs_patch="$SUSFS_DIR/kernel_patches/50_add_susfs_in_gki-android14-6.1.patch"
[[ -f "$susfs_patch" ]] || die "SUSFS patch missing: $susfs_patch"
[[ -f "$SUSFS_DIR/kernel_patches/fs/susfs.c" ]] || die "SUSFS fs/susfs.c missing"
[[ -f "$SUSFS_DIR/kernel_patches/include/linux/susfs.h" ]] || die "SUSFS header missing"
[[ -f "$SUSFS_DIR/kernel_patches/include/linux/susfs_def.h" ]] || die "SUSFS def header missing"

actual_patch_sha="$(sha256sum "$susfs_patch" | awk '{ print $1 }')"
[[ "$actual_patch_sha" == "$SUSFS_PATCH_SHA256" ]] \
    || die "SUSFS patch checksum changed: $actual_patch_sha"

cp -f "$SUSFS_DIR/kernel_patches/fs/susfs.c" "$COMMON/fs/susfs.c"
cp -f "$SUSFS_DIR/kernel_patches/include/linux/susfs.h" "$COMMON/include/linux/susfs.h"
cp -f "$SUSFS_DIR/kernel_patches/include/linux/susfs_def.h" "$COMMON/include/linux/susfs_def.h"

adapted_patch="$UPSTREAMS/susfs-v2.3.0-aosp-r29.patch"
python3 - "$susfs_patch" "$adapted_patch" <<'PY'
from pathlib import Path
import sys

source_path = Path(sys.argv[1])
output_path = Path(sys.argv[2])
text = source_path.read_text(encoding="utf-8").replace("\r\n", "\n")

section_start = text.index("diff --git a/fs/namespace.c b/fs/namespace.c")
section_end = text.index("diff --git a/fs/notify/fdinfo.c b/fs/notify/fdinfo.c")
section = text[section_start:section_end]

old_header = "@@ -32,10 +32,21 @@"
new_header = "@@ -32,11 +32,22 @@"
old_context = ' #include "internal.h"\n \n'
new_context = ' #include "internal.h"\n #include <trace/hooks/blk.h>\n \n'

if old_header not in section or old_context not in section:
    raise SystemExit("unexpected SUSFS fs/namespace.c patch context")

section = section.replace(old_header, new_header, 1)
section = section.replace(old_context, new_context, 1)
adapted = text[:section_start] + section + text[section_end:]
output_path.write_text(adapted, encoding="utf-8")
print("Adapted SUSFS fs/namespace.c hunk to AOSP r29 include context.")
PY

if git -C "$COMMON" apply --reverse --check "$adapted_patch" 2>/dev/null; then
    echo "SUSFS patch already applied."
else
    git -C "$COMMON" apply --check "$adapted_patch"
    git -C "$COMMON" apply "$adapted_patch"
fi

mapfile -t rej_files < <(find "$COMMON" -type f -name '*.rej' -print)
if [[ "${#rej_files[@]}" -ne 0 ]]; then
    printf 'SUSFS conflict; rejected files:\n%s\n' "${rej_files[*]}" >&2
    exit 1
fi

grep -q '^config KSU_SUSFS$' "$COMMON/drivers/kernelsu/Kconfig" \
    || die "CONFIG_KSU_SUSFS is unavailable after SUSFS integration"
[[ -f "$COMMON/fs/susfs.c" && -f "$COMMON/include/linux/susfs.h" ]] \
    || die "SUSFS sources missing after integration"
actual_susfs_version="$(
    sed -n 's/^#define SUSFS_VERSION "\(.*\)"$/\1/p' "$COMMON/include/linux/susfs.h" | head -n1
)"
[[ "$actual_susfs_version" == "$SUSFS_VERSION" ]] \
    || die "SUSFS version is ${actual_susfs_version}, expected ${SUSFS_VERSION}"

write_meta susfs_repo "$SUSFS_REPO"
write_meta susfs_branch "$SUSFS_BRANCH"
write_meta susfs_commit "$SUSFS_COMMIT"
write_meta susfs_version "$actual_susfs_version"
write_meta susfs_patch_sha256 "$actual_patch_sha"
write_meta susfs_patch "kernel_patches/50_add_susfs_in_gki-android14-6.1.patch (r29 context adaptation)"
write_meta susfs_ksu_patch_state "pre-integrated in pinned KernelSU-Next commit; 10_enable_susfs_for_ksu.patch not reapplied"

# 3. Baseband-guard official setup.sh.
BBG_DIR="$COMMON/Baseband-guard"
clone_exact "$BBG_REPO" "$BBG_DIR" "$BBG_BRANCH" "$BBG_COMMIT"
[[ -f "$BBG_DIR/setup.sh" ]] || die "Baseband-guard setup.sh missing"

gawk_path="$(command -v gawk || true)"
[[ -n "$gawk_path" ]] || die "gawk is required by Baseband-guard setup.sh"
mkdir -p "$UPSTREAMS/bin"
ln -sfn "$gawk_path" "$UPSTREAMS/bin/awk"

(
    cd "$COMMON"
    PATH="$UPSTREAMS/bin:$PATH" bash Baseband-guard/setup.sh "$BBG_COMMIT"
)

actual_bbg_commit="$(git -C "$BBG_DIR" rev-parse HEAD)"
[[ "$actual_bbg_commit" == "$BBG_COMMIT" ]] \
    || die "Baseband-guard checkout changed to $actual_bbg_commit"
[[ -L "$COMMON/security/baseband-guard" ]] \
    || die "Baseband-guard symlink was not created"
[[ -f "$COMMON/security/baseband-guard/Kconfig" ]] \
    || die "Baseband-guard Kconfig is not reachable through symlink"
bbg_makefile_entry="obj-\$(CONFIG_BBG) += baseband-guard/"
[[ "$(grep -Fxc "$bbg_makefile_entry" "$COMMON/security/Makefile")" -eq 1 ]] \
    || die "Baseband-guard Makefile entry is missing or duplicated"
[[ "$(grep -Fxc 'source "security/baseband-guard/Kconfig"' "$COMMON/security/Kconfig")" -eq 1 ]] \
    || die "Baseband-guard Kconfig entry is missing or duplicated"

write_meta bbg_repo "$BBG_REPO"
write_meta bbg_branch "$BBG_BRANCH"
write_meta bbg_commit "$BBG_COMMIT"
write_meta bbg_setup_script "setup.sh"

(
    cd "$COMMON"
    sha256sum -c "$META_DIR/abi_before.sha256" >/dev/null
)
abi_status="$(git -C "$COMMON" status --porcelain -- 'android/abi_gki_aarch64*')"
[[ -z "$abi_status" ]] || die "KMI ABI symbol lists were modified:\n$abi_status"

mapfile -t rej_files < <(find "$COMMON" -type f -name '*.rej' -print)
if [[ "${#rej_files[@]}" -ne 0 ]]; then
    printf 'Patch conflicts remain; rejected files:\n%s\n' "${rej_files[*]}" >&2
    exit 1
fi

echo "Applied KSU-Next, SUSFS ${SUSFS_VERSION}, and Baseband-guard in order; no .rej files found."
