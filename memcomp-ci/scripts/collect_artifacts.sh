#!/usr/bin/env bash
set -euo pipefail

SOURCE="$1"
DEST="$2"
mkdir -p "$DEST"

for name in \
    Image Image.gz Image.lz4 System.map vmlinux vmlinux.symvers \
    kernel_aarch64_Module.symvers modules.builtin modules.builtin.modinfo \
    gki-info.txt toolchain_version; do
    if [[ -f "$SOURCE/$name" ]]; then
        cp -f "$SOURCE/$name" "$DEST/$name"
    fi
done

if [[ -d "$SOURCE/system_dlkm" ]]; then
    cp -a "$SOURCE/system_dlkm" "$DEST/"
fi

find "$DEST" -maxdepth 2 -type f -printf '%P\t%s bytes\n' | sort > "$DEST/files.tsv"
