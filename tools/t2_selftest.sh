#!/bin/bash
# Full hardware/system check for ChromeOS Flex + T2 on MacBookAir8,1. Run as root on the Air.
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
ok(){ printf "PASS  %-22s %s\n" "$1" "$2"; }
bad(){ printf "FAIL  %-22s %s\n" "$1" "$2"; }
warn(){ printf "WARN  %-22s %s\n" "$1" "$2"; }
chk(){ if eval "$2" >/dev/null 2>&1; then ok "$1" "$3"; else bad "$1" "$4"; fi; }

echo "== system: $(grep RELEASE_VERSION /etc/lsb-release | cut -d= -f2) kernel $(uname -r), up $(uptime -p 2>/dev/null || uptime)"
R=$(uname -r)
chk "T2 core"        "lspci -k -s 01:00.1 | grep -q 't2bce_core'" "t2bce_core bound" "t2bce_core not bound"
chk "T2 audio"       "lspci -k -s 01:00.3 | grep -q 't2bce_audio'" "t2bce_audio bound" "no t2bce_audio"
chk "keyboard"       "grep -q 'Apple Internal Keyboard' /proc/bus/input/devices" "internal keyboard input" "no keyboard input"
chk "touchpad"       "grep -q 'bcm5974' /proc/bus/input/devices" "bcm5974 input" "no touchpad input"
chk "touchpad udev"  "udevadm info /dev/input/by-path/*event-mouse 2>/dev/null | grep -q ID_INPUT_TOUCHPAD=1 || udevadm info -q property -n \$(ls /dev/input/event* | head -50 | while read e; do udevadm info -q property -n \$e | grep -q 'NAME=\"bcm5974\"' && echo \$e; done | head -1) | grep -q ID_INPUT_TOUCHPAD=1" "tagged as touchpad" "not tagged touchpad"
chk "keyboard bl"    "ls /sys/class/leds/ | grep -qi kbd" "$(ls /sys/class/leds | grep -i kbd | head -1)" "no keyboard backlight LED"
chk "display bl"     "test -e /sys/class/backlight/acpi_video0" "acpi_video0 $(cat /sys/class/backlight/acpi_video0/brightness)/$(cat /sys/class/backlight/acpi_video0/max_brightness)" "no backlight"
chk "i915 DMC"       "dmesg | grep -q 'Finished loading DMC'" "kbl DMC loaded" "DMC missing"
chk "GPU accel"      "ls /dev/dri/renderD128" "renderD128" "no render node"
V=$(vainfo 2>/dev/null | grep -c VAEntrypoint); [ "${V:-0}" -gt 0 ] && ok "VA-API" "$V entrypoints" || warn "VA-API" "vainfo n/a (Chrome may still use HW decode)"
chk "Wi-Fi driver"   "lsmod | grep -q brcmfmac" "brcmfmac loaded" "brcmfmac missing"
W=$(iw dev wlan0 link 2>/dev/null | awk '/SSID/{print $2} /signal/{s=$2} END{print s" dBm"}' | tr '\n' ' ')
iw dev wlan0 link 2>/dev/null | grep -q Connected && ok "Wi-Fi link" "$W" || bad "Wi-Fi link" "not connected"
chk "Internet"       "ping -c1 -W3 8.8.8.8" "ping 8.8.8.8 ok" "no internet"
chk "DNS"            "getent hosts google.com || nslookup google.com" "resolves" "DNS fails"
chk "Bluetooth hci"  "test -e /sys/class/bluetooth/hci0" "hci0 $(cat /sys/class/bluetooth/hci0/address 2>/dev/null)" "no hci0"
BTP=$(btmgmt info 2>/dev/null | grep -m1 'current settings' | sed 's/.*settings: //'); [ -n "$BTP" ] && ok "Bluetooth state" "$BTP" || warn "Bluetooth state" "btmgmt n/a (check in UI)"
CARDS=$(aplay -l 2>/dev/null | grep -c '^card'); chk "ALSA cards" "test ${CARDS:-0} -gt 0" "$CARDS playback devices" "no playback devices"
NODES=$(cras_test_client --dump_server_info 2>/dev/null | grep -A40 'Output Nodes' | grep -ciE 'speaker|internal|headphone'); [ "${NODES:-0}" -gt 0 ] && ok "CRAS outputs" "$NODES speaker/headphone nodes" || warn "CRAS outputs" "could not read CRAS nodes"
MIC=$(arecord -l 2>/dev/null | grep -c '^card'); chk "Microphone" "test ${MIC:-0} -gt 0" "$MIC capture devices" "no capture device"
chk "Camera"         "ls /dev/video0" "$(cat /sys/class/video4linux/video0/name 2>/dev/null)" "no /dev/video0"
chk "Ambient light"  "ls /sys/bus/iio/devices/ | grep -q iio" "iio sensor present" "no ALS"
chk "SMC / fan"      "ls -d /sys/devices/platform/applesmc* /sys/bus/acpi/devices/APP0001:00 2>/dev/null | head -1" "applesmc present" "no applesmc"
FAN=$(cat /sys/devices/platform/applesmc.768/fan1_input 2>/dev/null || find /sys -name fan1_input 2>/dev/null | head -1 | xargs cat 2>/dev/null); [ -n "$FAN" ] && ok "Fan speed" "$FAN rpm" || warn "Fan speed" "no fan1_input"
T=$(cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null | sort -n | tail -1); ok "Max temp" "$((T/1000)) C"
BAT=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null); chk "Battery" "test -n '$BAT'" "$BAT% $(cat /sys/class/power_supply/BAT0/status) cycles=$(cat /sys/class/power_supply/BAT0/cycle_count 2>/dev/null)" "no battery info"
chk "AC adapter"     "ls /sys/class/power_supply/ | grep -qiE 'ADP|AC'" "$(ls /sys/class/power_supply | tr '\n' ' ')" "no AC supply"
chk "Lid switch"     "grep -q 'Lid Switch' /proc/bus/input/devices" "lid input" "no lid input"
chk "CPU freq"       "test -e /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq" "$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver) $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor) $(($(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq)/1000)) MHz max" "no cpufreq"
chk "Suspend mode"   "grep -q s2idle /var/lib/power_manager/suspend_mode && grep -q s2idle /usr/share/power_manager/suspend_mode" "s2idle (stateful + rootfs)" "suspend mode not s2idle"
chk "pm_async off"   "grep -q 0 /sys/power/pm_async" "0" "pm_async still 1"
chk "resume quirk"   "ls -Z /usr/sbin/powerd_post_resume_quirk | grep -q cros_unconfined_exec" "present + labelled" "quirk missing/unlabelled"
S=$(cat /sys/power/suspend_stats/success); F=$(cat /sys/power/suspend_stats/fail); ok "Suspends this boot" "success=$S fail=$F"
chk "Internal NVMe"  "test -b /dev/nvme0n1" "$(lsblk -dno SIZE /dev/nvme0n1) logical=$(cat /sys/block/nvme0n1/queue/logical_block_size)B" "NVMe not visible"
chk "USB-C ports"    "lspci | grep -qi 'USB 3.1\|xHCI\|USB controller'" "$(lspci | grep -ci usb) USB controllers" "no USB controller"
UE=$(status update-engine 2>/dev/null); warn "Auto-update" "update-engine: ${UE:-?} (an update would replace our T2 kernel)"
echo "== kernel errors this boot (filtered):"
dmesg -l err,crit,alert,emerg 2>/dev/null | grep -vE "Lockdown|vpd|firmware load for brcm/.*(apple,hawaii-|X0|SPPR)|cros_ec|chromeos_acpi|tpm" | tail -15
echo "== failed upstart jobs:"
initctl list 2>/dev/null | grep -E "stop/waiting" | grep -iE "bluetooth|shill|cras|powerd|ui |camera|wpasupplicant" | head
