# ChromeOS Flex on a T2 MacBook Air (MacBookAir8,1, 2018)

Stock ChromeOS Flex boots on T2 Macs, but the internal keyboard, trackpad, audio, Wi-Fi and Bluetooth don't
work: Flex has no T2 (BridgeOS) drivers and no Apple firmware. This repo rebuilds **Google's exact Flex kernel
source** with the [t2linux](https://wiki.t2linux.org) patches and boots it through systemd-boot, plus a small
rootfs overlay with the fixes needed on this machine.

Tested on: MacBookAir8,1 (i5-8210Y, BCM4355 "hawaii" Wi-Fi, BCM2E7C UART Bluetooth), ChromeOS Flex
**16868.39.0 (R158), kernel 6.12.100-01499-gc4171a445c06**. Booted from USB and installed to the internal SSD.

> **Disclaimer:** this is a personal hobby project, tested on a single machine (MacBookAir8,1). It comes with
> no warranty and no support. Other T2 models may need different firmware or fixes. Writing images and
> installing to the internal disk erases data, so back up first. ChromeOS Flex is a Google product and Apple
> firmware belongs to Apple; neither is included or endorsed here.

## What works
| | |
|---|---|
| Keyboard, keyboard backlight, trackpad (incl. 3/4-finger gestures) | ✅ t2bce + bcm5974, resolution + palm-edge fixes |
| Speakers, microphone, headphone jack | ✅ t2bce_audio |
| FaceTime HD camera | ✅ UVC over t2bce_vhci |
| Wi-Fi | ✅ brcmfmac + Apple firmware (not included, see below) |
| Bluetooth | ✅ hci_uart/BCM over the LPSS UART (no macOS .hcd needed) |
| Display, brightness, GPU, HW video decode | ✅ i915 + DMC/GuC/HuC firmware |
| Fans, temperatures, battery, lid, ambient light | ✅ applesmc (SMC controls the fan) |
| Suspend | ✅ s2idle; **only the power button wakes it** (see Limitations) |
| Install to internal NVMe (4K sectors) | ✅ |

## Repository layout
```
Dockerfile               build container (Debian trixie, LLVM, tools)
kernel/build.sh          full kernel build: clone Flex source, apply patches, config, make
kernel/cont.sh           incremental rebuild (EXTRA_CFG="...")
kernel/patches/          t2bce (1001), applesmc (300x), bcm5974 (4001), brcmfmac BCM4355 (9006)
kernel/config-*          the exact .config of the tested kernel
rootfs-overlay/          files copied into ROOT-A (udev rules, upstart jobs, gesture conf, suspend quirk, ...)
image/make_image.sh      Flex recovery image + kernel + overlay -> bootable USB image (.img.zst)
tools/t2_selftest.sh     hardware self-test, run as root on the Mac
tools/usb_dump.sh, usb_writeback.py   offline repair of the USB stick from macOS
tools/dump_flags.py, set_flags.py      read/set chrome://flags over the DevTools protocol
```

## How it boots
Flex since M133 boots through `crdyboot`, which verifies the kernel signature (Google key) and ignores
grub.cfg, and the stock kernel enforces signed modules. So we don't touch KERN-A at all:
`efi/boot/bootx64.efi` on EFI-SYSTEM is replaced with **systemd-boot**, which starts our kernel from
`/flex/vmlinuz` with `root=PARTUUID=<ROOT-A>` (no dm-verity, `cros_debug`). Google's loader stays as
`bootx64.efi.google`. All kernel modules in ROOT-A are replaced with ours (same `uname -r`).

## Build
Requirements: Docker (on Apple Silicon: Colima `--vm-type vz` works; the kernel is cross-compiled with LLVM),
~40 GB free, and the Mac's Startup Security set to "No Security" with external boot allowed.

1. **Build container:** `docker build -t flex-t2-build .`
2. **Kernel** (~10 min on an M4): see the header of `kernel/build.sh`. `BR` and `KREL_SUFFIX` must match your
   Flex version: the Flex kernel is `6.12.100-<n>-g<hash>`, so use branch `release-R<milestone>-<build>.B-chromeos-6.12`
   at commit `<hash>`. Check `/lib/modules` in ROOT-A of the recovery image.
3. **Flex recovery image:** the stable `reven` .bin from Google's `cloudready_recovery2.json`
   (dl.google.com/dl/edgedl/chromeos/recovery/). Keep a copy: Google drops old versions.
4. **Apple Wi-Fi firmware** (not redistributable, not in this repo): `brcmfmac4355c1-pcie.apple,hawaii*` files,
   obtained with the t2linux [firmware script](https://wiki.t2linux.org/guides/wifi-bluetooth/) from macOS or
   a macOS recovery image.
5. **Image:** see the header of `image/make_image.sh`. Write the result to a USB stick:
   `zstd -dc flex-t2-<ver>.img.zst | sudo dd of=/dev/rdiskN bs=4m` (macOS) or `of=/dev/sdX bs=4M conv=fsync` (Linux).
6. Boot holding **Option**, choose **EFI Boot**.

The image builder downloads i915 firmware from linux-firmware and the x86_64 systemd-boot from Debian.
It adds **no remote access** of any kind.

## Install to the internal SSD
From the running USB system (root shell: Ctrl+Alt+T, `shell`, `sudo -i`):
1. `chromeos-install --dst /dev/nvme0n1 --yes`: copies our modified ROOT-A and creates the partitions.
   Its post-install step fails with *"Filesystem hash verification failed"*. That's expected (the rootfs is modified) and harmless.
   Unmount any automounted `/media/removable/*` nvme partitions first.
2. Mount `nvme0n1p12` and copy from the USB's EFI partition: `efi/boot/bootx64.efi` (systemd-boot), `flex/vmlinuz`,
   `loader/`. Then edit `loader/entries/flex-t2.conf`: `root=PARTUUID=` = nvme ROOT-A, `kern_guid=` = nvme KERN-A
   (`cgpt show /dev/nvme0n1`).
3. Reboot without the USB stick and pick **EFI Boot**.

## Rootfs overlay (what each fix is for)
- `84-bcm4355.rules`: Flex blacklists brcmfmac and only enables it for known IDs; 14e4:43dc isn't one.
- `brcmfmac-t2.conf`: `feature_disable=0x82000`. The Apple firmware breaks WPA2 with firmware-side handshake offload.
- `suspend_mode` = s2idle, `t2-pm-async.conf` (pm_async=off, required by t2bce): deep S3 sometimes never resumes.
- `powerd_post_resume_quirk`: after s2idle resume the backlight stays off until its level changes, so nudge it ±1.
  powerd_suspend runs this hook after every resume.
- `61-bcm5974-resolution.rules`: the trackpad reports no axis resolution, so ChromeOS can't measure finger
  distances and 3/4-finger gestures fail.
- `60-bcm5974-t2.conf`: shrink the palm edge zone from ~14 mm to 3 mm (edge touches were ignored).
- `61-nvme-scheduler.rules`: no I/O scheduler on NVMe (ChromeOS forces bfq). `t2-epp`: CPU EPP=performance on AC.
- The image builder also disables update-engine and (optionally) enables rounded windows.

## Performance options
By default the image keeps the kernel's CPU vulnerability mitigations on. `PERF=1` adds `mitigations=off`,
which makes syscalls about 4x faster on this Kaby Lake CPU but removes protection against Spectre-class
attacks from web pages. Use it only if you accept that trade-off. `i915.enable_guc=2` (HuC, HW video decode)
is always on.

## Limitations / gotchas
- **Wake from suspend: power button only.** s2idle on this Mac has no LPS0, so lid/EC events don't wake it, and the
  T2 keyboard/trackpad aren't wake-capable. Deep S3 wakes on lid open but sometimes doesn't resume.
- **Auto-update is disabled.** An update would bring Google's kernel back (no T2). To update, rebuild the kernel for
  the new Flex version and rebuild the image.
- **No Google Play / Android:** Flex doesn't support it. Brunch (full ChromeOS) boots with the same patches but
  was too slow on this machine.
- **Security:** dev mode (`cros_debug`), no rootfs verification, optional `mitigations=off`. This is a hobby setup,
  not a hardened system.
- Don't copy large files to a slow USB stick from the running system: writes stay in the page cache, and a suspend
  or reboot loses them. Repair the stick offline (`tools/usb_dump.sh` -> fix in the container -> `tools/usb_writeback.py`).
- Editing rootfs files with `sed -i` drops their SELinux label. Write in place or `chcon` afterwards.

## Credits and licence
t2linux project (t2bce, applesmc, bcm5974, brcmfmac patches), Asahi Linux (Apple firmware tooling),
ChromiumOS kernel. The kernel patches in `kernel/patches/` stay under **GPL-2.0** (like the kernel).
Everything else (scripts, overlay files, docs) is **MIT**, see `LICENSE`.
