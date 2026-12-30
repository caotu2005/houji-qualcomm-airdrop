#!/usr/bin/env bash
# Safe Step 3 RAM-only test for Xiaomi 14 (houji) qca_cld3_kiwi_v2-awdl.ko!
# NEVER modifies /boot, /vendor, or /vendor_dlkm — a simple reboot ALWAYS restores stock Wi-Fi!
set -euo pipefail

KO="${1:-qca_cld3_kiwi_v2-awdl.ko}"
if [[ ! -f "$KO" ]]; then
  echo "Usage: $0 path/to/qca_cld3_kiwi_v2-awdl.ko"
  exit 1
fi

echo "[1/4] Pushing $KO to /data/local/tmp/..."
adb push "$KO" /data/local/tmp/qca_cld3_kiwi_v2-awdl.ko

echo "[2/4] Turning Wi-Fi off cleanly & swapping module strictly in RAM..."
adb shell 'su -c "svc wifi disable; sleep 2; rmmod qca_cld3_kiwi_v2 2>&1 || true; sleep 1; insmod /data/local/tmp/qca_cld3_kiwi_v2-awdl.ko 2>&1; RC=\$?; echo INSMOD_RC=\$RC; svc wifi enable"'

echo "[3/4] Waiting 6s for wlan0 reconnect & checking AWDL sysfs parameters..."
sleep 6
adb shell 'su -c "ls -la /sys/module/qca_cld3_kiwi_v2/parameters/awdl* 2>&1; ip -br link | grep -E \"wlan|p2p|aware|awdl\"; dmesg | grep -iE \"AWDL|kiwi_v2\" | tail -n 25"'

echo "[4/4] Done! If wlan0 reconnected cleanly and awdl* params exist, you are ready to test AirDrop!"
