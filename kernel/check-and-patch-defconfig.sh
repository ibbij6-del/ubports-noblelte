#!/usr/bin/env bash
# Patches garrett20090/Cometkernel-7420 (Linux 3.10.108) for Ubuntu Touch 20.04 Focal + Halium 12:
#   1) Applies CometKernel compiler compatibility fixes (proc.S + drivers/gud local includes for O= builds)
#   2) Installs UBports AppArmor 3.x backport (ubports/apparmor-backports-ut apparmor-3.10.tar.bz2)
#   3) Merges kernel/noblelte_halium_focal.fragment (both =val and "# CONFIG_X is not set") into
#      arch/arm64/configs/exynos7420-noblelte_defconfig
#   4) Runs Halium check-kernel-config audit (non-destructive)
#
# Usage:
#   ./kernel/check-and-patch-defconfig.sh /path/to/Cometkernel-7420

set -euo pipefail

KERNEL_DIR="${1:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRAGMENT="${SCRIPT_DIR}/noblelte_halium_focal.fragment"

if [ -z "$KERNEL_DIR" ] || [ ! -d "$KERNEL_DIR" ]; then
    echo "Usage: $0 <path-to-Cometkernel-7420>" >&2
    exit 1
fi

DEFCONFIG="${KERNEL_DIR}/arch/arm64/configs/exynos7420-noblelte_defconfig"
if [ ! -f "$DEFCONFIG" ]; then
    echo "Error: Defconfig not found at $DEFCONFIG" >&2
    exit 1
fi

echo "==> [1/4] Applying CometKernel compiler fixes (proc.S & drivers/gud)"
PROC_S="${KERNEL_DIR}/arch/arm64/mm/proc.S"
if [ -f "$PROC_S" ] && grep -q '#alloc, #execinstr' "$PROC_S"; then
    sed -i 's/\.section \("[^"]*"\), #alloc, #execinstr/.section \1, "ax"/' "$PROC_S"
fi

if [ -d "${KERNEL_DIR}/drivers/gud" ]; then
    while IFS= read -r cfile; do
        dir="$(dirname "$cfile")"
        for hdr in $(grep -oP '#\s*include\s*<\K[^>/]+(?=>)' "$cfile" || true); do
            if [ -f "${dir}/${hdr}" ]; then
                sed -i "s|#\(\s*\)include\s*<${hdr}>|#\1include \"${hdr}\"|" "$cfile"
            fi
        done
    done < <(grep -rlE '#\s*include\s*<[^/>]+>' "${KERNEL_DIR}/drivers/gud" --include='*.c' 2>/dev/null || true)
fi

echo "==> [2/4] Installing UBports AppArmor 3.x backport for Linux 3.10"
AA_MARKER="${KERNEL_DIR}/security/apparmor/.ubports_apparmor_310_applied"
if [ ! -f "$AA_MARKER" ]; then
    AA_TAR="/tmp/apparmor-3.10.tar.bz2"
    if [ ! -s "$AA_TAR" ]; then
        curl -fsSL "https://raw.githubusercontent.com/ubports/apparmor-backports-ut/master/apparmor-3.10.tar.bz2" -o "$AA_TAR"
    fi
    rm -rf "${KERNEL_DIR}/security/apparmor"
    tar -xjf "$AA_TAR" -C "${KERNEL_DIR}/security/"
    # Ensure Clang 12 warnings on backported 3.10 AppArmor code are not promoted to hard errors
    if [ -f "${KERNEL_DIR}/security/apparmor/Makefile" ]; then
        if ! grep -q -- '-Wno-error' "${KERNEL_DIR}/security/apparmor/Makefile"; then
            printf '\nccflags-y += -Wno-error -Wno-unused-function -Wno-unused-variable\n' >> "${KERNEL_DIR}/security/apparmor/Makefile"
        fi
    fi
    touch "$AA_MARKER"
    echo "    Applied apparmor-3.10.tar.bz2 into security/apparmor/"
else
    echo "    AppArmor 3.10 backport already applied, skipping."
fi

echo "==> [3/4] Merging ${FRAGMENT} into ${DEFCONFIG}"
if [ ! -f "${DEFCONFIG}.orig" ]; then
    cp "$DEFCONFIG" "${DEFCONFIG}.orig"
else
    # Always start cleanly from the original defconfig so repeated runs are idempotent
    cp "${DEFCONFIG}.orig" "$DEFCONFIG"
fi

while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    # Strip any trailing CR just in case
    line="${raw_line%$'\r'}"
    # Skip empty lines
    [ -z "$line" ] && continue

    if [[ "$line" =~ ^#\ (CONFIG_[A-Za-z0-9_]+)\ is\ not\ set$ ]]; then
        key="${BASH_REMATCH[1]}"
        sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$DEFCONFIG"
        echo "# ${key} is not set" >> "$DEFCONFIG"
    elif [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)= ]]; then
        key="${BASH_REMATCH[1]}"
        sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$DEFCONFIG"
        echo "$line" >> "$DEFCONFIG"
    else
        # Ordinary comment line
        continue
    fi
done < "$FRAGMENT"

echo "==> [4/4] Auditing defconfig with Halium check-kernel-config (report only)"
CHECK_SCRIPT="/tmp/check-kernel-config"
if [ ! -x "$CHECK_SCRIPT" ]; then
    curl -fsSL "https://raw.githubusercontent.com/Halium/halium-boot/halium-12.0/check-kernel-config" -o "$CHECK_SCRIPT" || \
    curl -fsSL "https://raw.githubusercontent.com/Halium/halium-boot/halium-11.0/check-kernel-config" -o "$CHECK_SCRIPT" || true
    [ -f "$CHECK_SCRIPT" ] && chmod +x "$CHECK_SCRIPT"
fi
if [ -x "$CHECK_SCRIPT" ]; then
    "$CHECK_SCRIPT" "$DEFCONFIG" || true
fi

echo "==> Kernel patching & defconfig merge complete."
