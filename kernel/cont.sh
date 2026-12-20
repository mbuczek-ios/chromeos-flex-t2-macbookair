#!/bin/bash
# Incremental rebuild of an existing tree in /w/src (after build.sh). Extra Kconfig switches via EXTRA_CFG, e.g.
#   docker run --rm -v kbuild:/w -v "$PWD/kernel/patches":/host/p:ro -v "$PWD/kernel":/s:ro -e EXTRA_CFG="-e FOO" flex-t2-build bash /s/cont.sh
set -e
cd /w/src
export ARCH=x86_64 LLVM=1
for p in /host/p/3008-*.patch; do patch -p1 --forward -s < "$p" >/dev/null 2>&1 && echo "OK $(basename $p)" | tee -a /w/build.log || true; done
scripts/config -d T2BCE_AVE ${EXTRA_CFG:-}; make olddefconfig >/dev/null; grep T2BCE .config
make -j"$(nproc)" bzImage modules > /w/make.log 2>&1 || { grep -n -A5 "error:" /w/make.log | head -40; echo "### BUILD FAILED" | tee -a /w/build.log; exit 1; }
rm -rf /w/out && mkdir -p /w/out
cp arch/x86/boot/bzImage /w/out/vmlinuz-t2
make -s INSTALL_MOD_PATH=/w/out/mods INSTALL_MOD_STRIP=1 modules_install
cp .config /w/out/config
tar -C /w/out/mods -cf /w/out/mods.tar lib
echo "### $(date +%T) DONE $(make -s kernelrelease) $(du -sh /w/out/mods | cut -f1)" | tee -a /w/build.log
