#!/bin/bash
# Build a bootable ChromeOS Flex + T2 USB image for MacBookAir8,1 from a pristine Flex recovery image.
# Runs inside the privileged build container (see README):
#   docker run --rm --privileged \
#     -v "$PWD":/repo:ro -v <dir with chromeos_*_reven_recovery_*.bin[.zst]>:/in:ro \
#     -v <kernel output dir with vmlinuz-t2 + mods.tar>:/kernel:ro \
#     -v <dir with Apple brcmfmac4355c1-pcie.apple,hawaii* files>:/fw:ro \
#     -v <output dir>:/out flex-t2-build bash /repo/image/make_image.sh
# Options (env): PERF=1 adds mitigations=off (faster, less secure); ROUNDED=0 skips the rounded-windows Chrome flag.
# No remote access (SSH) is added to the image.
set -euo pipefail
PERF=${PERF:-0}; ROUNDED=${ROUNDED:-1}
say(){ echo "### $*"; }
need(){ command -v "$1" >/dev/null || MISSING="$MISSING $2"; }
MISSING=""; need sfdisk fdisk; need zstd zstd; need setfattr attr; need curl curl; need dpkg-deb dpkg
if [ -n "$MISSING" ]; then apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $MISSING >/dev/null; fi

SRC=$(ls /in/chromeos_*_reven_recovery_*.bin* | head -1)
VER=$(basename "$SRC" | cut -d_ -f2)
W=/out/work; mkdir -p $W
IMG=$W/flex-t2-$VER.img
say "Flex $VER: copy recovery image"
case "$SRC" in *.zst) zstd -dc "$SRC" | cp --sparse=always /dev/stdin "$IMG" ;; *) cp --sparse=always "$SRC" "$IMG" ;; esac

field(){ sfdisk -d "$IMG" | awk -v n="$IMG$1 " -v k="$2" 'index($0,n)==1{s=$0; sub(".*" k "= *","",s); sub(/,.*/,"",s); print s}'; }
S3=$(field 3 start); Z3=$(field 3 size); S12=$(field 12 start); Z12=$(field 12 size)
ROOT_UUID=$(field 3 uuid | tr A-Z a-z); KERN_UUID=$(field 2 uuid | tr A-Z a-z)
say "ROOT-A $ROOT_UUID @${S3}, KERN-A $KERN_UUID, EFI @${S12}"

# ChromeOS marks ROOT-A with an unknown ext4 ro_compat bit; clear that byte so it mounts read-write.
python3 -c "f=open('$IMG','r+b');f.seek($S3*512+0x467);f.write(b'\0')"
mkdir -p /mnt/r /mnt/e
mount -o loop,offset=$((S3*512)),sizelimit=$((Z3*512)) "$IMG" /mnt/r
mount -o loop,offset=$((S12*512)),sizelimit=$((Z12*512)) "$IMG" /mnt/e
trap 'umount -q /mnt/r /mnt/e 2>/dev/null || true' EXIT
R=/mnt/r; E=/mnt/e

say "kernel modules"
rm -rf $R/lib/modules/*
tar -xf /kernel/mods.tar -C $R --no-same-owner
rm -f $R/lib/modules/*/build $R/lib/modules/*/source

say "firmware: Apple Wi-Fi (from /fw) + Intel i915 Kaby Lake DMC/GuC/HuC (linux-firmware)"
ls /fw/brcmfmac4355c1-pcie.apple,hawaii* >/dev/null 2>&1 || { echo "ERROR: /fw has no brcmfmac4355c1-pcie.apple,hawaii* files"; exit 1; }
cp /fw/brcmfmac4355c1-pcie.apple,hawaii* $R/lib/firmware/brcm/
LF=https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/i915
for f in kbl_dmc_ver1_04.bin kbl_guc_70.1.1.bin kbl_huc_4.0.0.bin; do curl -sfL -o $R/lib/firmware/i915/$f $LF/$f; done
for f in $R/lib/firmware/brcm/brcmfmac4355c1-pcie.apple,hawaii* $R/lib/firmware/i915/kbl_*; do setfattr -n security.selinux -v u:object_r:cros_system_file:s0 "$f"; done

say "rootfs overlay"
label_for(){ case "$1" in usr/sbin/*) echo u:object_r:cros_unconfined_exec:s0 ;;
  *) local ref; ref=$(find "$R/$(dirname "$1")" -maxdepth 1 -type f ! -name "$(basename "$1")" | head -1)
     getfattr -n security.selinux --only-values "$ref" 2>/dev/null | tr -d '\0' || echo u:object_r:cros_conf_file:s0 ;; esac; }
(cd /repo/rootfs-overlay && find . -type f | sed 's#^\./##') | while read -r f; do
  mkdir -p "$R/$(dirname "$f")"
  if [ -e "$R/$f" ]; then cat "/repo/rootfs-overlay/$f" > "$R/$f"      # keep the existing inode + label
  else cp "/repo/rootfs-overlay/$f" "$R/$f"; setfattr -n security.selinux -v "$(label_for "$f")" "$R/$f"; fi
  case "$f" in usr/sbin/*) chmod 755 "$R/$f" ;; *) chmod 644 "$R/$f" ;; esac
  echo "  $f"
done

say "disable auto-update (an update would replace the T2 kernel)"
F=$R/etc/init/update-engine.conf
C=$(sed 's/^start on starting system-services/start on never  # auto-update disabled: it would drop the T2 kernel/' $F); printf '%s\n' "$C" > $F

if [ "$ROUNDED" = 1 ]; then
  say "rounded windows"
  printf '%s\n' "$(cat $R/etc/chrome_dev.conf)" "--enable-features=FeatureManagementRoundedWindows,RoundedWindows" > /tmp/cdc && cat /tmp/cdc > $R/etc/chrome_dev.conf
fi
echo "rootfs free: $(df -h $R | awk 'NR==2{print $4}')"

say "bootloader: systemd-boot (x86_64) + T2 kernel"
mkdir -p /tmp/sdb && cd /tmp/sdb
dpkg --add-architecture amd64 2>/dev/null || true
apt-get update -qq >/dev/null; apt-get download -qq systemd-boot-efi:amd64 >/dev/null
dpkg-deb -x systemd-boot-efi_*_amd64.deb x
mkdir -p $E/flex $E/loader/entries
cp $E/efi/boot/bootx64.efi $E/efi/boot/bootx64.efi.google
cp x/usr/lib/systemd/boot/efi/systemd-bootx64.efi $E/efi/boot/bootx64.efi
cp /kernel/vmlinuz-t2 $E/flex/vmlinuz
EXTRA="intel_iommu=on iommu=pt pcie_ports=compat i915.enable_guc=2"
[ "$PERF" = 1 ] && EXTRA="$EXTRA mitigations=off"
printf 'default flex-t2.conf\ntimeout 3\nconsole-mode keep\n' > $E/loader/loader.conf
cat > $E/loader/entries/flex-t2.conf <<EOT
title   ChromeOS Flex + T2
linux   /flex/vmlinuz
options loglevel=4 init=/sbin/init cros_efi cros_debug root=PARTUUID=$ROOT_UUID rootwait ro noinitrd vt.global_cursor_default=0 kern_guid=$KERN_UUID add_efi_memmap noresume i915.modeset=1 chromeos_pstore.ecc_size=4 loadpin.enforce=0 lsm=capability,yama,loadpin,safesetid,chromiumos,selinux $EXTRA
EOT
cat $E/loader/entries/flex-t2.conf
sync; umount /mnt/r /mnt/e; trap - EXIT

say "compress"
zstd -q -T0 -10 --sparse -f "$IMG" -o "/out/flex-t2-$VER.img.zst"
(cd /out && sha256sum "flex-t2-$VER.img.zst" > "flex-t2-$VER.img.zst.sha256")
rm -rf $W
ls -la /out
