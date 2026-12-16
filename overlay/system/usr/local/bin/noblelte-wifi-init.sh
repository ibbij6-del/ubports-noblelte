#!/bin/sh
# Initializes Broadcom BCM4359 PCIe Wi-Fi (bcmdhd4359, 14e4:43ef) on Samsung Galaxy Note 5
# (SM-N920L / noblelte) under Ubuntu Touch 20.04 (Focal) + Halium 12.0.

set -u

FW_PARAM="/sys/module/dhd/parameters/firmware_path"
OP_MODE_PARAM="/sys/module/dhd/parameters/op_mode"
NVRAM_PARAM="/sys/module/dhd/parameters/nvram_path"

log() {
    echo "[noblelte-wifi-init] $*"
}

# 1. CRITICAL on CometKernel: bcmdhd4359 is compiled with CONFIG_DEFERRED_INITCALLS=y.
# Reading /proc/deferred_initcalls powers PCIe1 (14e4:43ef) and registers wlan0 + p2p0.
if [ -r /proc/deferred_initcalls ]; then
    log "Triggering kernel deferred_initcalls for bcmdhd4359 PCIe probe"
    cat /proc/deferred_initcalls >/dev/null 2>&1 || true
fi

# 2. Wait up to 20s for wlan0, bcmdhd sysfs params, and /vendor Wi-Fi firmware
i=0
while [ $i -lt 20 ]; do
    if [ -e "$FW_PARAM" ] && [ -d /sys/class/net/wlan0 ] && \
       { [ -f /vendor/etc/wifi/bcmdhd_sta.bin ] || [ -f /android/vendor/etc/wifi/bcmdhd_sta.bin ]; }; then
        break
    fi
    sleep 1
    i=$((i + 1))
done

# 3. Ensure /data/misc/conn/.cid.info matches the Note 5 EFS MAC OUI (semcosh / murata / wisol)
mkdir -p /data/misc/conn /data/vendor/conn 2>/dev/null || true
MAC_FILE=""
for m in /efs/wifi/.mac.info /android/efs/wifi/.mac.info; do
    if [ -r "$m" ]; then
        MAC_FILE="$m"
        break
    fi
done

if [ -n "$MAC_FILE" ]; then
    MAC=$(head -n 1 "$MAC_FILE" | tr 'a-f' 'A-F' | tr -d ' \r\n')
    OUI=$(echo "$MAC" | cut -d: -f1-3)
    CID="semcosh"
    case "$OUI" in
        00:12:47|00:15:99|00:16:32|00:17:D5|00:1A:8A|00:1D:25|00:21:19|00:23:39|00:24:54|00:26:37|08:08:C2|14:F4:2A|1C:62:B8|24:4B:81|30:19:66|38:AA:3C|40:B0:FA|4C:BC:A5|5C:0A:5B|68:EB:AE|78:52:1A|84:25:DB|94:35:0A|A0:0B:BA|AC:36:13|B8:5E:7B|C4:42:02|CC:3A:61|D4:87:D8|E4:32:CB|F4:09:D8)
            CID="murata" ;;
        00:1E:7D|00:21:D1|00:23:D6|18:3A:2D|2C:44:01|3C:A1:0D|48:5A:3F|5C:F6:DC|70:F9:27|88:9B:39|A4:EB:D3|BC:72:B1|D0:59:E4|E8:50:8B)
            CID="wisol" ;;
    esac
    printf '%s' "$CID" > /data/misc/conn/.cid.info 2>/dev/null || true
    printf '%s' "$CID" > /data/vendor/conn/.cid.info 2>/dev/null || true
    log "Set Wi-Fi CID=$CID from $MAC_FILE ($OUI)"
fi

# 4. Locate STA firmware and NVRAM base paths (kernel appends _b1 / CID automatically)
FW_STA=""
for candidate in \
    /vendor/etc/wifi/bcmdhd_sta.bin \
    /android/vendor/etc/wifi/bcmdhd_sta.bin \
    /system/vendor/etc/wifi/bcmdhd_sta.bin; do
    if [ -f "$candidate" ]; then
        FW_STA="$candidate"
        break
    fi
done

NVRAM=""
for candidate in \
    /vendor/etc/wifi/nvram_net.txt \
    /android/vendor/etc/wifi/nvram_net.txt \
    /system/vendor/etc/wifi/nvram_net.txt; do
    if [ -f "$candidate" ]; then
        NVRAM="$candidate"
        break
    fi
done

# 5. Unblock Wi-Fi via rfkill if blocked
if command -v rfkill >/dev/null 2>&1; then
    rfkill unblock wifi || true
fi

# 6. Configure bcmdhd4359 driver parameters for STA mode
if [ -n "$FW_STA" ] && [ -w "$FW_PARAM" ]; then
    log "Setting bcmdhd firmware_path to $FW_STA"
    printf '%s' "$FW_STA" > "$FW_PARAM" || log "Warning: failed writing $FW_PARAM"
else
    log "Warning: bcmdhd firmware ($FW_STA) or $FW_PARAM not available"
fi

if [ -n "$NVRAM" ] && [ -w "$NVRAM_PARAM" ]; then
    log "Setting bcmdhd nvram_path to $NVRAM"
    printf '%s' "$NVRAM" > "$NVRAM_PARAM" || log "Warning: failed writing $NVRAM_PARAM"
fi

if [ -w "$OP_MODE_PARAM" ]; then
    # 0 = STA mode, 2 = AP mode
    printf '0' > "$OP_MODE_PARAM" || log "Warning: failed writing $OP_MODE_PARAM"
fi

# Silence bcmdhd per-packet kernel log spam
printf '0' > /sys/module/dhd/parameters/logtrace_pkt_sendup 2>/dev/null || true
printf '0' > /data/misc/conn/.logtrace.info 2>/dev/null || true
printf '0' > /data/vendor/conn/.logtrace.info 2>/dev/null || true

# 7. Bring up wlan0 so NetworkManager / wpa_supplicant can manage it
if ip link show wlan0 >/dev/null 2>&1; then
    ip link set wlan0 up || log "Warning: ip link set wlan0 up failed"
    log "wlan0 interface is up"
else
    log "Warning: wlan0 interface not yet present; check dmesg for dhd errors"
fi

exit 0
