#!/usr/bin/env bash
# Packages out/boot.img and out/rootfs.img (Ubuntu Touch 20.04 Focal + Halium 12.0)
# into a TWRP-flashable ZIP for Samsung Galaxy Note 5 (noblelte, Treble layout).
# Preserves your existing UranusOS Android 12 (VNDK 31) /vendor and /efs partitions.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${HERE}/out"
BOOT_IMG="${OUT_DIR}/boot.img"
ROOTFS_IMG="${OUT_DIR}/rootfs.img"
[ -f "$ROOTFS_IMG" ] || ROOTFS_IMG="${OUT_DIR}/ubuntu.img"

if [ ! -s "$BOOT_IMG" ]; then
    echo "ERROR: Missing $BOOT_IMG" >&2
    exit 1
fi
if [ ! -s "$ROOTFS_IMG" ]; then
    echo "ERROR: Missing $ROOTFS_IMG (run prepare-fake-ota.sh + system-image-from-ota.sh first)" >&2
    exit 1
fi

DATE_TAG="$(date -u +%Y%m%d)"
ZIP_NAME="UbuntuTouch_20.04_Focal_Halium12_Note5_noblelte_${DATE_TAG}.zip"
ZIP_PATH="${OUT_DIR}/${ZIP_NAME}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "${STAGE}/META-INF/com/google/android"

echo "==> Ensuring Linux 3.10 ext4 compatibility on ${ROOTFS_IMG}"
for feat in metadata_csum_seed metadata_csum orphan_file; do
    if dumpe2fs -h "$ROOTFS_IMG" 2>/dev/null | grep -qw "$feat"; then
        echo "    Stripping ext4 feature '${feat}' for Linux 3.10 kernel compatibility"
        e2fsck -fy "$ROOTFS_IMG" || true
        tune2fs -O "^${feat}" "$ROOTFS_IMG"
    fi
done
e2fsck -fy "$ROOTFS_IMG" || true
dumpe2fs -h "$ROOTFS_IMG" 2>/dev/null | grep -E 'Filesystem features:|Block size:' || true

echo "==> Copying boot.img and compressing ubuntu.img -> ubuntu.img.xz"
cp "$BOOT_IMG" "${STAGE}/boot.img"
xz -T0 -6 -c "$ROOTFS_IMG" > "${STAGE}/ubuntu.img.xz"

BOOT_MD5="$(md5sum "${STAGE}/boot.img" | awk '{print $1}')"
ROOTFS_BYTES="$(stat -c %s "$ROOTFS_IMG")"
ROOTFS_4K="$(( ROOTFS_BYTES / 4096 ))"
ROOTFS_MD5="$(md5sum "$ROOTFS_IMG" | awk '{print $1}')"

cat > "${STAGE}/IMGSUMS" <<EOF
boot ${BOOT_MD5}
ubuntu ${ROOTFS_MD5}
ubuntu_bytes ${ROOTFS_BYTES}
ubuntu_4k ${ROOTFS_4K}
EOF

cat > "${STAGE}/META-INF/com/google/android/updater-script" <<'EOF'
# Dummy file; real installation is performed by update-binary shell script.
EOF

cat > "${STAGE}/META-INF/com/google/android/update-binary" <<'EOF'
#!/sbin/sh
# TWRP flashable installer for Ubuntu Touch 20.04 LTS (Focal) + Halium 12.0
# Target: Samsung Galaxy Note 5 (noblelte / SM-N920L/C/G/I/K/S/8, Treble layout)
# Flashes BOOT and SYSTEM (Ubuntu Touch rootfs) while preserving VENDOR (Android 12 VNDK 31) and EFS.

OUTFD="$2"
ZIP="$3"

ui_print() {
    echo "ui_print $*" > "/proc/self/fd/${OUTFD}"
    echo "ui_print" > "/proc/self/fd/${OUTFD}"
}

abort_msg() {
    ui_print "ERROR: $*"
    exit 1
}

if command -v xz >/dev/null 2>&1; then
    run_xz() { xz "$@"; }
elif busybox xz --help >/dev/null 2>&1; then
    run_xz() { busybox xz "$@"; }
else
    abort_msg "xz utility not found in this TWRP recovery"
fi

ui_print "=============================================="
ui_print " Ubuntu Touch 20.04 LTS (Focal / Halium 12.0)"
ui_print " Samsung Galaxy Note 5 (noblelte)"
ui_print "=============================================="

MODEL="$(getprop ro.product.model)"
DEVICE="$(getprop ro.product.device)"
BL="$(getprop ro.boot.bootloader)"
BB="$(getprop ro.boot.baseband)"
ui_print "Device: $MODEL ($DEVICE) BL=$BL BB=$BB"

[ "$BB" != "mdm2" ] || abort_msg "Qualcomm-modem Note 5 (mdm2) is not supported"
case "$MODEL $DEVICE $BL" in
    *G920*|*G925*|*zeroflte*|*zerolte*)
        abort_msg "This package is for Galaxy Note 5 (noblelte), not Galaxy S6!" ;;
esac

BN="$(ls -d /dev/block/platform/*/by-name 2>/dev/null | head -n 1)"
[ -n "$BN" ] || BN="/dev/block/by-name"
SYS="$BN/SYSTEM"
VEN="$BN/VENDOR"
BOT="$BN/BOOT"
CAC="$BN/CACHE"
DAT="$BN/USERDATA"

for p in SYSTEM VENDOR BOOT CACHE USERDATA EFS; do
    [ -e "$BN/$p" ] || abort_msg "Missing partition $p! Flash UranusOS_Partition_Note5_noblelte.zip + UranusOS /vendor first."
done

unzip -p "$ZIP" IMGSUMS > /tmp/ut_imgsums 2>/dev/null || abort_msg "Cannot read IMGSUMS"
WANT_BOOT="$(awk '$1=="boot"{print $2}' /tmp/ut_imgsums)"
WANT_UBU="$(awk '$1=="ubuntu"{print $2}' /tmp/ut_imgsums)"
UBU_BYTES="$(awk '$1=="ubuntu_bytes"{print $2}' /tmp/ut_imgsums)"
UBU_4K="$(awk '$1=="ubuntu_4k"{print $2}' /tmp/ut_imgsums)"

SYS_SZ="$(blockdev --getsize64 "$SYS")"
VEN_SZ="$(blockdev --getsize64 "$VEN")"
BOT_SZ="$(blockdev --getsize64 "$BOT")"
ui_print "Partitions: SYSTEM=$SYS_SZ VENDOR=$VEN_SZ BOOT=$BOT_SZ"
[ "$SYS_SZ" -ge "$UBU_BYTES" ] || abort_msg "SYSTEM partition too small ($SYS_SZ < $UBU_BYTES). Flash UranusOS_Partition_Note5_noblelte.zip first!"

ui_print "Unmounting partitions..."
umount /system /system_root /vendor /cache 2>/dev/null || true

ui_print "Flashing Halium 12 + AppArmor 3.10 boot.img -> BOOT..."
unzip -p "$ZIP" boot.img > /tmp/ut_boot.img || abort_msg "Failed extracting boot.img"
GOT_BOOT="$(md5sum /tmp/ut_boot.img | awk '{print $1}')"
[ "$GOT_BOOT" = "$WANT_BOOT" ] || abort_msg "boot.img checksum mismatch ($GOT_BOOT != $WANT_BOOT)"
dd if=/tmp/ut_boot.img of="$BOT" bs=4M || abort_msg "Failed writing BOOT"
rm -f /tmp/ut_boot.img
sync

ui_print "Flashing Ubuntu Touch 20.04 Focal rootfs -> SYSTEM (this takes ~1-2 min)..."
unzip -p "$ZIP" ubuntu.img.xz | run_xz -dc | dd of="$SYS" bs=4M || abort_msg "Failed writing SYSTEM"
sync

ui_print "Verifying written Ubuntu Touch image..."
GOT_UBU="$(dd if="$SYS" bs=4096 count="$UBU_4K" 2>/dev/null | md5sum | awk '{print $1}')"
[ "$GOT_UBU" = "$WANT_UBU" ] || abort_msg "SYSTEM verify failed ($GOT_UBU != $WANT_UBU)"

ui_print "Formatting CACHE (leaving VENDOR and EFS untouched)..."
mke2fs -t ext4 -F "$CAC" >/dev/null 2>&1 || make_ext4fs "$CAC" >/dev/null 2>&1 || true

rm -f /tmp/ut_imgsums
sync
ui_print "=============================================="
ui_print " Ubuntu Touch 20.04 Flash Complete!"
ui_print " IMPORTANT: Format Data (or Wipe Data) in TWRP"
ui_print " before first boot, then Reboot System."
ui_print "=============================================="
exit 0
EOF
chmod 755 "${STAGE}/META-INF/com/google/android/update-binary"

echo "==> Creating TWRP flashable ZIP (store mode, non-ZIP64): ${ZIP_PATH}"
rm -f "$ZIP_PATH"
( cd "$STAGE" && zip -0 -r "$ZIP_PATH" META-INF boot.img ubuntu.img.xz IMGSUMS )

echo "==> Writing SHA256SUMS.txt"
( cd "$OUT_DIR" && sha256sum "$ZIP_NAME" boot.img device_noblelte.tar.xz > SHA256SUMS.txt )
ls -lh "$ZIP_PATH" "${OUT_DIR}/boot.img" "${OUT_DIR}/SHA256SUMS.txt"
