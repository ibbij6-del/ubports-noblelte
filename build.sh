#!/usr/bin/env bash
# Build wrapper for Samsung Galaxy Note 5 (SM-N920L / noblelte)
# Ubuntu Touch 20.04 LTS (Focal Fossa) + Halium 12.0 adaptation
# Uses CometKernel-7420 + UBports AppArmor 3.10 backports + Kethen Exynos overlays.

set -xeo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 1. Ensure helper scripts are executable
chmod +x \
    "${HERE}/overlay/system/usr/local/bin/noblelte-wifi-init.sh" \
    "${HERE}/overlay/system/usr/local/bin/note5-stability.sh" \
    "${HERE}/overlay/system/usr/local/bin/noblelte-verify-wireless.sh" \
    "${HERE}/overlay/system/etc/profile.d/qtwebengine-gpu.sh" \
    "${HERE}/kernel/check-and-patch-defconfig.sh" \
    "${HERE}/make_flashable_zip.sh"

# 2. Enable Note 5 systemd services in multi-user.target.wants
WANTS_DIR="${HERE}/overlay/system/etc/systemd/system/multi-user.target.wants"
mkdir -p "$WANTS_DIR"
ln -sf /etc/systemd/system/noblelte-wifi-init.service \
    "${WANTS_DIR}/noblelte-wifi-init.service"
ln -sf /etc/systemd/system/note5-stability.service \
    "${WANTS_DIR}/note5-stability.service"

# 3. Verify prebuilt Exynos 7420 DTBH image is present
if [ ! -s "${HERE}/prebuilt_dt_noblelte.img" ]; then
    echo "ERROR: prebuilt_dt_noblelte.img is missing!" >&2
    exit 1
fi

# 4. Clone UBports halium-generic-adaptation-build-tools (main = Halium 12 + Focal/24.04)
if [ ! -d "${HERE}/build" ]; then
    git clone -b main \
        https://gitlab.com/ubports/porting/community-ports/halium-generic-adaptation-build-tools.git \
        "${HERE}/build"
fi

# 5. Clone kernel + toolchains first (-c), patch Cometkernel-7420 with AppArmor 3.10 & Halium config,
#    then run the full UBports kernel + boot.img + device tarball build.
"${HERE}/build/build.sh" -c "$@"

KERNEL_DOWNLOAD_DIR="${HERE}/workdir/downloads/Cometkernel-7420"
if [ ! -d "$KERNEL_DOWNLOAD_DIR" ]; then
    echo "ERROR: Expected kernel source at $KERNEL_DOWNLOAD_DIR" >&2
    exit 1
fi

"${HERE}/kernel/check-and-patch-defconfig.sh" "$KERNEL_DOWNLOAD_DIR"

"${HERE}/build/build.sh" "$@"

# Also expose boot.img directly in out/ for convenience
if [ -f "${HERE}/workdir/tmp/partitions/boot.img" ]; then
    cp -f "${HERE}/workdir/tmp/partitions/boot.img" "${HERE}/out/boot.img"
fi
