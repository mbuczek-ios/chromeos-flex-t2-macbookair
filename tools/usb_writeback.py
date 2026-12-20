#!/usr/bin/env python3
# Offline USB repair from macOS, step 2 (run with sudo): write back only the 1 MiB chunks that changed in the
# repaired partition images, verify, then eject. Usage: sudo python3 tools/usb_writeback.py disk4 ./usbfix
import os, sys, subprocess
disk = sys.argv[1]; d = sys.argv[2] if len(sys.argv) > 2 else "./usbfix"
subprocess.run(["diskutil", "unmountDisk", f"/dev/{disk}"], check=True, capture_output=True)
B = 1 << 20
for p in (3, 12):
    new, old, dev = f"{d}/p{p}.img", f"{d}/p{p}.orig.img", f"/dev/r{disk}s{p}"
    n = 0
    with open(new, "rb") as fn, open(old, "rb") as fo, open(dev, "r+b", buffering=0) as fd:
        off = 0
        while True:
            a = fn.read(B); b = fo.read(B)
            if not a:
                break
            if a != b:
                fd.seek(off); fd.write(a); n += 1
            off += len(a)
        os.fsync(fd.fileno())
    bad = 0
    with open(new, "rb") as fn, open(dev, "rb", buffering=0) as fd:
        while True:
            a = fn.read(B)
            if not a:
                break
            if fd.read(len(a)) != a:
                bad += 1
    print(f"{disk}s{p}: wrote {n} MiB, verify {'OK' if bad == 0 else f'FAILED ({bad} chunks)'}")
subprocess.run(["diskutil", "eject", f"/dev/{disk}"])
