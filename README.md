# PS4 Arch Linux (`Belize` / CUH-12xx, FW 11.00)

Clean, reproducible Arch Linux gaming build for **PS4 Fat (CUH-12xx / Belize southbridge)** booted from an external USB SSD, with custom kernel, **Xbox Wireless Adapter (`xone`)**, **Mesa `26.0.4` (RADV + RadeonSI + 32-bit `lib32`)**, **Steam Gamepad UI**, **GE-Proton FSR**, **Decky Loader `v3.3.1`**, and **120Hz HDMI** support.

---

## What's Inside

- **Kernel (`6.15.4-aeolia-belize-bones+`)** — Built from [`feeRnt/ps4-linux-12xx`](https://github.com/feeRnt/ps4-linux-12xx) with `-march=btver2 -mtune=btver2`, Clang ThinLTO, `CONFIG_NTSYNC=y`, `CONFIG_ZRAM_DEF_COMP_ZSTD=y`, `CONFIG_MODULE_COMPRESS_ZSTD=y`, `CONFIG_HID_MICROSOFT=m`, `CONFIG_UHID=y`, and **`CONFIG_MT76x2U` disabled** (prevents `mt76x2u` from claiming Xbox Wireless Adapter dongles).
- **`xone` + Verified Xbox Dongle Firmware** — Out-of-tree [`dlundqvist/xone`](https://github.com/dlundqvist/xone) modules + SHA256-verified firmware blobs (`02e6`, `02fe`, `02f9`, `091e`) + USB autosuspend disabled for Xbox Elite 2 / Xbox Wireless Adapter + Chatpad.
- **Mesa `26.0.4` PS4 (`mesa-ps4`, `lib32-mesa-ps4`) + `libdrm-ps4` + `xf86-video-amdgpu-ps4`** — Built from [`DionKill/ps4-video-archlinux`](https://github.com/DionKill/ps4-video-archlinux) (`mesa-26.0.4` pin + LLVM 23 fix). **Mesa `26.0.8` is intentionally avoided** because RADV `26.0.8` hits `amdgpu: ring gfx timeout` GPU hangs on Liverpool (`gfx_v7_0`).
- **Auto-Login Console Session (`greetd` -> `Xorg :0` + `xfwm4 --compositor=off` + `steam -gamepadui`)** — No keyboard required on boot (2 front USB ports = SSD + Xbox dongle), SSH enabled (`ps4linux` / `ps4linux`), `1920x1080 @ 120Hz` (auto-falls back to `60Hz`), X11 DPMS/blanking permanently disabled, and a respawn loop so Steam crashes/restarts never drop to `login:`.
- **Safe External USB SSD `initramfs`** — Prioritizes `LABEL=ps4arch` and validates `ext4` + `/sbin/init`/`systemd` so payload `root=/dev/sda2` won't collide with PS4's internal HDD.
- **Decky Loader `v3.3.1` (Native Python)** — Prebuilt frontend + native Arch Python 3.14 setup (`rootfs/install-decky-native.sh`) because upstream GitHub `PluginLoader` PyInstaller binaries use AVX2 and crash with `SIGILL` on PS4 Jaguar.
- **Prebuilt Ready-to-Use Artifacts (`prebuilt/`)** — `bzImage`, `initramfs.cpio.gz`, kernel `.config`, custom Arch `.pkg.tar.zst` packages (`Mesa 26.0.4` + `libdrm-ps4` + `xf86-video-amdgpu-ps4`), `decky-backend-v3.3.1.tar.zst`, and FW `11.00` payloads (`1GB`/`2GB`/`3GB`/`4GB`).

> **Why no `ps4-arch-rootfs.tar.zst` blob in Git?** The compressed rootfs tarball is ~1 GB (over GitHub's 100 MB per-file Git limit). Generate a clean rootfs locally in one step with `rootfs/build-arch-rootfs.sh` (zero personal data).

---

## Hardware Verified On (2GB VRAM Payload)

- **Console:** PS4 Fat CUH-12xx (`Belize`, GPU `1002:9922` `AMD Liverpool`)
- **Memory Split (`payload-1100-2gb.bin`):** `2048M` VRAM (`2944M` GTT) + `5.8 GiB` System RAM + `4.0 GiB` `zstd` ZRAM swap
- **Benchmarks (`Mesa 26.0.4`):**
  - `vkmark 2025.01` (`RADV LIVERPOOL`): `7004` (`800x600`) / `6076` (`1920x1080`)
  - `glmark2 2023.01` (`radeonsi` ACO): `3664` (`800x600`)
  - **Portal 2:** ~`110 FPS` @ `120Hz`

---

## Quick Start (Build Clean Rootfs & Flash External USB SSD)

### 1. Build the Arch Builder Docker Image & Clean Rootfs
*(All commands below assume working directory is the root of this repo.)*

```bash
# Build Arch builder container (includes multilib)
docker build -f mesa/Dockerfile.arch -t ps4-arch-builder:latest mesa/

# Option A: Build clean rootfs using the prebuilt kernel overlay + Mesa 26.0.4 packages
# First assemble output/kernel-rootfs from your kernel build (or rebuild kernel below),
# then build output/ps4-arch-rootfs.tar.zst:
docker run --rm --privileged -v "$(pwd):/work" ps4-arch-builder:latest \
  bash /work/rootfs/build-arch-rootfs.sh
```

<details>
<summary>Optional: Rebuild Kernel, xone, Initramfs, and Mesa 26.0.4 from Source</summary>

```bash
# 1. Clone upstreams into kernel/, initramfs/, mesa/
git clone --depth=1 https://github.com/feeRnt/ps4-linux-12xx kernel/ps4-linux-12xx
git clone --depth=1 https://github.com/dlundqvist/xone kernel/xone
git clone --depth=1 https://github.com/feeRnt/ps4-linux-initramfs initramfs/ps4-linux-initramfs
git clone --depth=1 https://github.com/DionKill/ps4-video-archlinux mesa/ps4-video-archlinux

# 2. Build kernel + xone + Dongle firmwares
docker build -f kernel/Dockerfile.builder -t ps4-kernel-builder:24.04 kernel/
docker run --rm --cpus=3 -v "$(pwd):/work" ps4-kernel-builder:24.04 \
  bash /work/kernel/build-kernel-and-xone.sh

# 3. Build initramfs
bash initramfs/build-initramfs.sh

# 4. Build libdrm-ps4, xf86-video-amdgpu-ps4, and Mesa 26.0.4 (64-bit & 32-bit)
docker run --rm --cpus=3 --user builder -v "$(pwd):/work" ps4-arch-builder:latest \
  bash /work/mesa/build-mesa-pkgs.sh
docker run --rm --cpus=3 --user builder -v "$(pwd):/work" ps4-arch-builder:latest \
  bash /work/mesa/build-mesa-26.0.4.sh
```
</details>

### 2. Flash External USB SSD (`/dev/sdX`)

```bash
# Double-check your USB SSD device name first with: lsblk
sudo ./flash-ssd.sh --confirm-wipe /dev/sdX
```

This creates:
- Partition 1 (`512 MiB`, FAT32, label `PS4BOOT`): `bzImage` + `initramfs.cpio.gz`
- Partition 2 (rest of drive, `ext4`, label `ps4arch`): Arch Linux rootfs

### 3. Boot on PS4 (FW 11.00 GoldHEN)

1. Load GoldHEN on your PS4, then plug in the USB SSD + Xbox Wireless Adapter.
2. Enable **BinLoader** on port `9090` (or copy `prebuilt/payloads/fw1100/payload-1100-2gb.elf` to `/data/GoldHEN/payloads/`).
3. Send the **raw `.bin`** payload (`payload-1100-2gb.bin` for 2 GB VRAM, or `payload-1100-1gb.bin` for 1 GB VRAM):

```bash
# IMPORTANT: Send .bin (NOT .elf) to GoldHEN BinLoader port 9090, and never send an empty probe
python3 -c '
import socket
data = open("prebuilt/payloads/fw1100/payload-1100-2gb.bin", "rb").read()
s = socket.create_connection(("PS4_ORBIS_IP", 9090), timeout=10)
s.sendall(data); s.close()
'
```

### 4. Default Credentials & Switching Modes

- **Default User / Password:** `ps4linux` / `ps4linux` (`root` password: `ps4linux` — change both on first boot!)
- **SSH:** Enabled on boot (`ssh ps4linux@<ps4-ip>`)
- **Mode Switcher:**
  ```bash
  sudo ps4-mode desktop    # Switch to XFCE Desktop (Steam runs in tray for controller mouse)
  sudo ps4-mode gamemode   # Switch back to Steam Gamepad UI
  ```

### 5. Optional Post-Boot Extras (`Decky Loader` + `GE-Proton FSR`)

Run over SSH on the PS4 after connecting to internet/signing into Steam:

```bash
# Install native Python Decky Loader v3.3.1 (avoids Jaguar AVX2 SIGILL)
sudo ./rootfs/install-decky-native.sh ./prebuilt/decky/decky-backend-v3.3.1.tar.zst

# Install latest GE-Proton x86_64 (works with WINE_FULLSCREEN_FSR=1 already exported in xinit)
./rootfs/install-ge-proton.sh
```

---

## Important PS4 Notes & Quirks

- **Why Direct Xorg instead of `gamescope --backend sdl`:** PS4 `amdgpu` (`dc=-1` legacy KMS) fails `gamescope --backend drm`, and nested `gamescope --backend sdl` triggers `amdgpu` `VM_CONTEXT1_PROTECTION_FAULT` page faults & diagonal image striping because PS4 DRM doesn't advertise format modifiers for XWayland DMA-BUF import. Running `steam -gamepadui` directly under `Xorg :0` + `xfwm4 --compositor=off` gives clean `120Hz` output, zero VM faults, and `WINE_FULLSCREEN_FSR=1` via GE-Proton.
- **32-bit DX9 Games (e.g., MW2 2009):** 32-bit `DXVK` (`dxvk-submit`) can trigger `amdgpu: ring gfx timeout` on Liverpool. Add `PROTON_USE_WINED3D=1 %command%` in the game's Steam Launch Options to route Direct3D 9 through stable `radeonsi` OpenGL.
- **Sleep / Rest Mode:** Disabled by PS4 Linux kernel (`# CONFIG_SUSPEND is not set`; Belize/Aeolia Syscon suspend is unimplemented). Full shutdown (`poweroff`) and `reboot` work cleanly via `icc_shutdown` / `icc_reboot`.
- **TV/Monitor Overscan:** If edges are cropped, set your monitor/TV Picture Size to **Screen Fit / Just Scan / PC Mode**.
- **USB Speed:** Ensure your external SSD enumerates on a USB 3.0 `SuperSpeed` port/cable; some enclosures or loose front-port connections drop to USB 2.0 (~30 MB/s).
