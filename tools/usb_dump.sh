#!/bin/bash
# Offline USB repair from macOS, step 1 (run with sudo): dump ROOT-A (s3) and EFI (s12) of the Flex+T2 stick
# into image files, so they can be fixed in the Linux container (e2fsck, depmod -b, mcopy ...).
# Usage: sudo tools/usb_dump.sh disk4 ./usbfix
set -euo pipefail
DISK=${1:?disk identifier, e.g. disk4}; OUT=${2:-./usbfix}
mkdir -p "$OUT"
diskutil unmountDisk /dev/$DISK >/dev/null
for p in 3 12; do
  echo "reading ${DISK}s$p ..."
  dd if=/dev/r${DISK}s$p of="$OUT/p$p.img" bs=4m 2>&1 | tail -1
  cp "$OUT/p$p.img" "$OUT/p$p.orig.img"
done
[ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER" "$OUT"
ls -la "$OUT"
