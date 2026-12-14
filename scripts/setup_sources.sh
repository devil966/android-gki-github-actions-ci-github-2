#!/usr/bin/env bash
set -euo pipefail

AOSP_DIR="${AOSP_DIR:-$PWD/aosp}"
AOSP_MANIFEST_URL="${AOSP_MANIFEST_URL:-https://android.googlesource.com/kernel/manifest}"
AOSP_COMMON_URL="${AOSP_COMMON_URL:-https://android.googlesource.com/kernel/common}"
AOSP_MANIFEST_BRANCH="${AOSP_MANIFEST_BRANCH:-common-android14-6.1-2025-12}"
AOSP_TAG="${AOSP_TAG:-android14-6.1-2025-12_r29}"
AOSP_COMMIT="${AOSP_COMMIT:-14047afecd8bfcb7685edf2d88bb65bbffa31f25}"
AOSP_BUILD_ID="${AOSP_BUILD_ID:-16012876}"
EXPECTED_KERNEL_VERSION="${EXPECTED_KERNEL_VERSION:-6.1.157}"
COMMON="$AOSP_DIR/common"
META_DIR="$AOSP_DIR/ci-meta"

require_command() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "ERROR: required command not found: $1" >&2
        exit 1
    fi
}

for command in git curl python3 make; do
    require_command "$command"
done

mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"

if [[ -e "$AOSP_DIR" && -n "$(ls -A "$AOSP_DIR")" && ! -d "$AOSP_DIR/.repo" ]]; then
    echo "ERROR: AOSP_DIR is non-empty and is not a repo workspace: $AOSP_DIR" >&2
    exit 1
fi
mkdir -p "$AOSP_DIR" "$META_DIR"

if ! command -v repo >/dev/null 2>&1; then
    curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo \
        -o "$HOME/.local/bin/repo"
    chmod +x "$HOME/.local/bin/repo"
fi
if [[ -n "${GITHUB_PATH:-}" ]]; then
    printf '%s\n' "$HOME/.local/bin" >> "$GITHUB_PATH"
fi

remote_tag_commit="$(
    git ls-remote https://android.googlesource.com/kernel/common \
        "refs/tags/${AOSP_TAG}^{}" | awk 'NR == 1 { print $1 }'
)"
if [[ -z "$remote_tag_commit" || "$remote_tag_commit" != "$AOSP_COMMIT" ]]; then
    echo "ERROR: tag ${AOSP_TAG} resolves to '${remote_tag_commit}', expected ${AOSP_COMMIT}" >&2
    exit 1
fi

pushd "$AOSP_DIR" >/dev/null
if [[ ! -d .repo ]]; then
    repo init --depth=1 -u "$AOSP_MANIFEST_URL" -b "$AOSP_MANIFEST_BRANCH"
fi
repo sync -c -j"$(nproc)" --force-sync --no-clone-bundle --no-tags
popd >/dev/null

if ! git -C "$COMMON" cat-file -e "${AOSP_COMMIT}^{commit}" 2>/dev/null; then
    if ! git -C "$COMMON" fetch --depth=1 --no-tags "$AOSP_COMMON_URL" "$AOSP_COMMIT"; then
        git -C "$COMMON" fetch --depth=1 --no-tags "$AOSP_COMMON_URL" "refs/tags/${AOSP_TAG}"
    fi
fi
git -C "$COMMON" checkout --detach "$AOSP_COMMIT"

actual_commit="$(git -C "$COMMON" rev-parse HEAD)"
if [[ "$actual_commit" != "$AOSP_COMMIT" ]]; then
    echo "ERROR: common checkout is ${actual_commit}, expected ${AOSP_COMMIT}" >&2
    exit 1
fi

# Keep the SCM suffix deterministic as -g<12-char-sha>, without a describe count.
while IFS= read -r tag; do
    if [[ -n "$tag" ]]; then
        git -C "$COMMON" tag -d "$tag" >/dev/null
    fi
done < <(git -C "$COMMON" tag --list)

kernel_version="$(make -s -C "$COMMON" kernelversion)"
if [[ "$kernel_version" != "$EXPECTED_KERNEL_VERSION" ]]; then
    echo "ERROR: kernel version is ${kernel_version}, expected ${EXPECTED_KERNEL_VERSION}" >&2
    exit 1
fi

python3 - "$COMMON/scripts/setlocalversion" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

if "# Standard KMI version string (dirty/+ removed)." in text:
    print("setlocalversion: cleanup already applied")
    raise SystemExit(0)

for block in (
    "\tlocal short\n\tshort=false\n\n",
    "\tif test \"$1\" = \"--short\"; then\n\t\tshort=true\n\tfi\n",
    "\t\t\t# If only the short version is requested, don't bother\n"
    "\t\t\t# running further git commands\n"
    "\t\t\tif $short; then\n"
    "\t\t\t\techo \"+\"\n"
    "\t\t\t\treturn\n"
    "\t\t\tfi\n",
):
    if block not in text:
        raise SystemExit("setlocalversion short/plus block not found")
    text = text.replace(block, "", 1)

start = text.index("\t\t# Check for uncommitted changes.")
end = text.index("\tfi\n}", start)
text = text[:start] + text[end:]

old_start = text.index("# scm version string if not at a tagged commit")
old_end = text.index("\n# finally, add the abXXX", old_start)
replacement = """# Standard KMI version string (dirty/+ removed).
if grep -q "^CONFIG_LOCALVERSION_AUTO=y$" include/config/auto.conf; then
\tres="$res$(scm_version)"
fi
"""
text = text[:old_start] + replacement + text[old_end:]

if "printf '%s' -dirty" in text or '${scm:++}' in text or 'echo "+"' in text:
    raise SystemExit("setlocalversion cleanup failed to remove dirty/+ logic")

path.write_text(text, encoding="utf-8")
print("setlocalversion: removed dirty and plus suffix logic")
PY

sh -n "$COMMON/scripts/setlocalversion"

(
    cd "$COMMON"
    sha256sum android/abi_gki_aarch64* > "$META_DIR/abi_before.sha256"
)

{
    printf '%s\n' "$AOSP_MANIFEST_BRANCH"
} > "$META_DIR/aosp_manifest_branch"
{
    git -C "$AOSP_DIR/.repo/manifests" rev-parse HEAD
} > "$META_DIR/aosp_manifest_commit"
{
    printf '%s\n' "$AOSP_TAG"
} > "$META_DIR/aosp_release_tag"
{
    printf '%s\n' "$AOSP_BUILD_ID"
} > "$META_DIR/aosp_build_id"
{
    printf '%s\n' "$actual_commit"
} > "$META_DIR/aosp_common_commit"
{
    printf '%s\n' "$kernel_version"
} > "$META_DIR/kernel_base_version"

echo "AOSP source aligned to ${AOSP_TAG} (${actual_commit}), kernel ${kernel_version}."
