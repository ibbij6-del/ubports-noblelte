# Ubuntu Touch 20.04 LTS (Focal Fossa) — Samsung Galaxy Note 5 (`SM-N920L` / `noblelte`)

UBports **Ubuntu Touch 20.04 LTS (Focal, OpenStore supported)** + **Halium 12.0** adaptation for the **Samsung Galaxy Note 5 (`SM-N920L` / `noblelte`, Exynos 7420)**, ported from Samsung Exynos Ubuntu Touch patterns ([Kethen/samsung-exynos8890-ubuntu-touch](https://github.com/Kethen/samsung-exynos8890-ubuntu-touch) for Galaxy S7/Note 7 `herolte`/`gracerlte`) and tailored to your live-verified Note 5 hardware:

| Component | Verified Value |
|---|---|
| Target Device | Samsung Galaxy Note 5 (`SM-N920L` / `noblelte`, Exynos 7420, `aarch64`) |
| Ubuntu Touch OS | **Ubuntu Touch 20.04 LTS (Focal Fossa)** — OpenStore active & Linux 3.10 compatible |
| Halium / Vendor Base | **Halium 12.0 GSI** paired with your existing **UranusOS Android 12 (VNDK 31) `/vendor`** |
| Kernel Source | [`garrett20090/Cometkernel-7420`](https://github.com/garrett20090/Cometkernel-7420) (Linux `3.10.108`) + [`ubports/apparmor-backports-ut`](https://github.com/ubports/apparmor-backports-ut) (`apparmor-3.10.tar.bz2`) |
| Prebuilt DTB | `prebuilt_dt_noblelte.img` (194,560-byte `DTBH` extracted directly from live-verified `CometKernel V1.2`) |
| Boot Header | `base=0x20000000`, `kernel_offset=0x00008000`, `ramdisk_offset=0x01000000`, `second_offset=0x00F00000`, `pagesize=2048`, `SEANDROIDENFORCE` |
| Display / Compositor | 5.7" `1440x2560` QHD AMOLED, `GRID_UNIT_PX=26`, `MIR_ANDROID_FORCE_HWC2=1` |
| Wi-Fi | Broadcom **BCM4359** PCIe (`14e4:43ef`, `bcmdhd4359`) — triggers `/proc/deferred_initcalls`, sets EFS MAC CID, disables `swlan0`/`p2p0` in NetworkManager |
| Bluetooth | Broadcom **BCM4359** UART (`/dev/ttySAC4`) + `bluebinder` (`CONFIG_BT_HCIVHCI=y` `/dev/vhci`) |
| Stability Guardrail | `note5-stability.service` — restores chip-specific factory Samsung ASV voltages, caps BIG cluster to 2.0 GHz & Mali-T760 to 772 MHz, IPA 48 C |

---

## Step 1: Build Automatically in the Cloud (Free GitHub Actions — Recommended)

No Linux PC or WSL needed:

1. Create a free new repository on [GitHub.com](https://github.com/new) (for example, `ubports-noblelte`).
2. Upload/push **all files and folders** from this directory (including `.github/workflows/build-ubuntu-touch.yml` and `prebuilt_dt_noblelte.img`) to the `main` branch.
3. Open the **Actions** tab in your GitHub repository -> click **Build Ubuntu Touch 20.04 (Note 5 noblelte)** -> wait for the run to finish (~15–25 minutes).
4. Scroll to **Artifacts** at the bottom of the completed workflow run and download **`UbuntuTouch-20.04-Focal-Halium12-Note5-noblelte`**, which contains:
   - `UbuntuTouch_20.04_Focal_Halium12_Note5_noblelte_<date>.zip` *(TWRP-flashable ZIP!)*
   - `boot.img`
   - `device_noblelte.tar.xz`
   - `SHA256SUMS.txt`

*(Alternative: push the exact same folder to [GitLab.com](https://gitlab.com) — `.gitlab-ci.yml` runs automatically on GitLab's free shared runners.)*

---

## Step 2: Flash on Your Galaxy Note 5 (`SM-N920L`) in TWRP

> **Prerequisite:** Your Note 5 must already have the **UranusOS Treble partition layout** (`SYSTEM` >= 3.5 GiB, `VENDOR` = UranusOS Android 12 VNDK 31 + Note 5 Wi-Fi overlay). If you are coming straight from our UranusOS One UI 9 or LineageOS 24.0 setup, your `VENDOR` partition is already ready!
> **Safety:** Always keep a TWRP backup of your **EFS** partition. This ZIP only touches `BOOT`, `SYSTEM`, and `CACHE` — it never touches `VENDOR` or `EFS`.

1. Copy `UbuntuTouch_20.04_Focal_Halium12_Note5_noblelte_<date>.zip` to your phone (or push via `adb push` to `/sdcard/`).
2. Boot into **TWRP**.
3. **Install** -> select `UbuntuTouch_20.04_Focal_Halium12_Note5_noblelte_<date>.zip` -> swipe to flash.
4. Go to **Wipe -> Format Data** (type `yes`) for a clean first boot.
5. **Reboot -> System**.

---

## Step 3: First-Boot Bring-Up & Debugging

If you need logs or want to verify hardware on first boot, connect USB and run:

```bash
adb shell /usr/local/bin/noblelte-verify-wireless.sh
```

Or via USB RNDIS SSH (`10.15.19.82`):

```bash
ssh phablet@10.15.19.82
sudo /usr/local/bin/noblelte-verify-wireless.sh
```

If the kernel fails to compile on CI (e.g., an AppArmor 3.10 backport API mismatch with `Cometkernel-7420`) or the device stops during first boot, paste the CI log or `dmesg`/`journalctl` output and we will patch it right away.
