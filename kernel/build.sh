#!/bin/bash
# Build the ChromeOS Flex (reven, R158) kernel with t2linux T2 support + Bluetooth-over-UART for MacBookAir8,1.
# Work dir /w must be a case-sensitive volume (on macOS use a docker volume, not a bind mount):
#   docker volume create kbuild
#   docker run --rm -v kbuild:/w -v "$PWD/kernel/patches":/host/p:ro -v "$PWD/kernel":/s:ro flex-t2-build bash /s/build.sh
# Output in the volume: /w/out/{vmlinuz-t2, mods/ , config}. Pack the modules with
#   tar -C /w/out/mods -cf /w/out/mods.tar lib
# The kernel release must match the Flex build (uname -r of the target Flex version), see README.
set -euo pipefail
cd /w
LOG=/w/build.log
say(){ echo "### $(date +%T) $*" | tee -a $LOG; }

BR=release-R158-16868.B-chromeos-6.12
KREL_SUFFIX=-01499-gc4171a445c06

if [ ! -d src/.git ]; then
  say "clone $BR"
  git clone -q --depth 1 -b $BR https://chromium.googlesource.com/chromiumos/third_party/kernel src
fi
[ -d t2patches ] || git clone -q --depth 1 -b 6.18 https://github.com/t2linux/linux-t2-patches t2patches
[ -d t2bce ] || git clone -q --depth 1 https://github.com/deqrocks/t2bce t2bce

cd src
git reset -q --hard && git clean -qfdx
say "kernel version: $(make -s kernelversion)"

say "apply T2 patches"
: > /w/patches.txt
rm -rf /w/p && cp -r /host/p /w/p
for p in /w/p/*.patch; do
  if patch -p1 --forward --dry-run -s < "$p" >/dev/null 2>&1; then
    patch -p1 --forward -s < "$p" && echo "OK   $(basename $p)" >> /w/patches.txt
  else
    echo "FAIL $(basename $p)" >> /w/patches.txt
    patch -p1 --forward --dry-run < "$p" 2>&1 | grep -E "FAILED|can't find|No file" | head -5 | sed 's/^/     /' >> /w/patches.txt || true
  fi
done
cat /w/patches.txt | tee -a $LOG

# Integrate t2bce into staging (the 6.18 integration patch doesn't apply to 6.12).
grep -q t2bce drivers/staging/Kconfig || sed -i '/^endif # STAGING/i source "drivers/staging/t2bce/Kconfig"\n' drivers/staging/Kconfig
grep -q t2bce drivers/staging/Makefile || echo 'obj-$(CONFIG_T2BCE_CORE)	+= t2bce/' >> drivers/staging/Makefile

say "config: chromeos-x86_64-reven"
CHROMEOS_KERNEL_FAMILY=chromeos chromeos/scripts/prepareconfig chromeos-x86_64-reven .config
export ARCH=x86_64 LLVM=1
scripts/config --set-str LOCALVERSION "$KREL_SUFFIX" -d LOCALVERSION_AUTO \
  -e STAGING -e HID_APPLE -e SENSORS_APPLESMC -e MOUSE_BCM5974 -e BRCMFMAC -e BRCMFMAC_PCIE
# Bluetooth on MacBookAir8,1: BCM4355 BT is UART (ACPI BCM2E7C on the Intel LPSS dw-apb-uart) -> needs
# 8250_dw tty + serdev + hci_uart/bcm. Reven has none of these.
scripts/config -e SERIAL_8250 -e SERIAL_8250_DW -e SERIAL_8250_LPSS -d SERIAL_8250_CONSOLE \
  --set-val SERIAL_8250_NR_UARTS 4 --set-val SERIAL_8250_RUNTIME_UARTS 4 \
  -e SERIAL_DEV_BUS -e SERIAL_DEV_CTRL_TTYPORT \
  -m BT_HCIUART -e BT_HCIUART_SERDEV -e BT_HCIUART_H4 -e BT_HCIUART_BCM
for s in $(grep -ho "^config [A-Z0-9_]*" drivers/staging/t2bce/Kconfig drivers/staging/t2bce/*/Kconfig 2>/dev/null | awk '{print $2}' | sort -u); do
  scripts/config -e "$s"
done
scripts/config -d T2BCE_AVE   # needs the 6.18 v4l2 API; the camera works without it (UVC over t2bce_vhci)
make olddefconfig >/dev/null
grep -iE "T2BCE|MAGICMOUSE|APPLESMC|LOCALVERSION|MODULE_SIG_FORCE|^CONFIG_RUST=" .config | tee -a $LOG
say "kernelrelease: $(make -s kernelrelease)"

say "build (bzImage + modules) on $(nproc) cpus"
make -j"$(nproc)" bzImage modules > /w/make.log 2>&1 || { tail -60 /w/make.log | tee -a $LOG; say "BUILD FAILED"; exit 1; }

rm -rf /w/out && mkdir -p /w/out
cp arch/x86/boot/bzImage /w/out/vmlinuz-t2
make -s INSTALL_MOD_PATH=/w/out/mods INSTALL_MOD_STRIP=1 modules_install
cp .config /w/out/config
tar -C /w/out/mods -cf /w/out/mods.tar lib
say "DONE: $(ls -la /w/out/vmlinuz-t2) modules: $(du -sh /w/out/mods | cut -f1)"
