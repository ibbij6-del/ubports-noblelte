#!/bin/sh
# On-device verification script for Ubuntu Touch 20.04 (Focal) + Halium 12 on Galaxy Note 5 (SM-N920L)
# Run via `adb shell` or SSH (`ssh phablet@10.15.19.82`) after booting Ubuntu Touch.

set -u

echo "============================================================"
echo " Samsung Galaxy Note 5 (noblelte) Ubuntu Touch System Check"
echo "============================================================"

echo ""
echo "[1/6] Kernel, Cmdline & AppArmor"
uname -a
cat /proc/cmdline
if [ -d /sys/kernel/security/apparmor ]; then
    echo "AppArmor: ACTIVE ($(wc -l < /sys/kernel/security/apparmor/profiles 2>/dev/null || echo 0) profiles loaded)"
else
    echo "WARNING: AppArmor sysfs not active!"
fi

echo ""
echo "[2/6] Android LXC Container & Display/GPU"
systemctl is-active lxc@android.service lightdm.service note5-stability.service 2>&1 || true
ls -la /dev/mali0 /dev/binder /dev/hwbinder 2>&1 || true
echo "BIG_MAX=$(cat /sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_max_freq 2>/dev/null) GPU_MAX=$(cat /sys/kernel/gpu/gpu_max_clock 2>/dev/null) IPA_TEMP=$(cat /sys/power/ipa/control_temp 2>/dev/null)"

echo ""
echo "[3/6] Wi-Fi (Broadcom BCM4359 / bcmdhd4359)"
echo "firmware_path: $(cat /sys/module/dhd/parameters/firmware_path 2>/dev/null || echo missing)"
echo "nvram_path:    $(cat /sys/module/dhd/parameters/nvram_path 2>/dev/null || echo missing)"
echo "cid:           $(cat /data/misc/conn/.cid.info 2>/dev/null || echo missing)"
ip link show wlan0 2>&1 || echo "ERROR: wlan0 interface missing!"

echo ""
echo "[4/6] NetworkManager Wi-Fi Scan"
nmcli radio wifi 2>&1 || true
nmcli -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan yes 2>&1 | head -n 15 || true

echo ""
echo "[5/6] Bluetooth (bluebinder + BlueZ)"
ls -l /dev/vhci /dev/ttySAC4 2>&1 || true
systemctl is-active bluebinder.service bluetooth.service 2>&1 || true
bluetoothctl show 2>&1 | head -n 15 || true

echo ""
echo "[6/6] OpenStore & Network Socket Check"
curl -fsSI --max-time 8 https://open-store.io 2>&1 | head -n 5 || echo "Note: connect to Wi-Fi first to test OpenStore connectivity"

echo ""
echo "Debug logs if needed:"
echo "  dmesg | grep -iE 'apparmor|dhd|bcmdhd|wifi|bt|blue|mali|hwc'"
echo "  journalctl -u lxc@android -u noblelte-wifi-init -u note5-stability -u NetworkManager -u bluebinder --no-pager"
