#!/usr/bin/env bash
set -euo pipefail

ROOTFS_DIR=/tmp/ps4-arch-rootfs
OUT_TAR=/work/output/ps4-arch-rootfs.tar.zst
KERNEL_OUT=/work/output/kernel-rootfs
ARCH_PKGS=/work/output/arch-pkgs
[ -d "${ARCH_PKGS}" ] || ARCH_PKGS=/work/prebuilt/arch-pkgs
mkdir -p /work/output

rm -rf "${ROOTFS_DIR}"
mkdir -p "${ROOTFS_DIR}"
mount --bind "${ROOTFS_DIR}" "${ROOTFS_DIR}"
trap 'umount -l "${ROOTFS_DIR}" 2>/dev/null || true' EXIT

echo "=== [1/5] Bootstrapping Arch Linux rootfs via pacstrap ==="
# Strip archlinux docker image's NoExtract for pacman.conf/mirrorlist so the target SSD gets them
sed '/^NoExtract[[:space:]]*=.*etc\/pacman\.conf/d' /etc/pacman.conf > /tmp/pacman-target.conf
pacstrap -C /tmp/pacman-target.conf -c -G "${ROOTFS_DIR}" \
  base pacman iptables-nft filesystem systemd systemd-sysvcompat sudo nano vim bash-completion \
  e2fsprogs dosfstools \
  networkmanager openssh avahi nss-mdns wpa_supplicant iw bluez bluez-utils \
  linux-firmware-marvell \
  pipewire pipewire-alsa pipewire-pulse pipewire-jack lib32-pipewire wireplumber alsa-utils \
  xorg-server xorg-xinit xorg-xwayland xorg-xrandr xorg-xset vulkan-tools mesa-utils \
  vulkan-radeon lib32-vulkan-radeon \
  vkmark glmark2 scx-scheds \
  gamescope mangohud lib32-mangohud gamemode lib32-gamemode \
  steam ttf-liberation noto-fonts \
  greetd xfce4 xfce4-terminal \
  zram-generator polkit dbus htop btop tmux rsync curl wget git \
  libdisplay-info lib32-libdisplay-info \
  vulkan-icd-loader lib32-vulkan-icd-loader \
  libva lib32-libva lm_sensors lib32-lm_sensors

echo "=== [2/5] Installing custom PS4 libdrm, Mesa, and xf86-video-amdgpu packages ==="
mkdir -p "${ROOTFS_DIR}/var/cache/ps4-pkgs"
cp -v "${ARCH_PKGS}"/*.pkg.tar.zst "${ROOTFS_DIR}/var/cache/ps4-pkgs/"
if ls /work/output/arch-pkgs-26.0.4/*.pkg.tar.zst >/dev/null 2>&1; then
  rm -f "${ROOTFS_DIR}/var/cache/ps4-pkgs/"*mesa-ps4-*.pkg.tar.zst
  cp -v /work/output/arch-pkgs-26.0.4/*.pkg.tar.zst "${ROOTFS_DIR}/var/cache/ps4-pkgs/"
fi
arch-chroot "${ROOTFS_DIR}" bash -c '
  set -euo pipefail
  grep -q "^DisableSandbox" /etc/pacman.conf || sed -i "/^#DisableSandbox/s/^#//" /etc/pacman.conf
  grep -q "^DisableSandbox" /etc/pacman.conf || sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf
  sed -i "/^#\[multilib\]/,+1 s/^#//" /etc/pacman.conf
  grep -q "^\[multilib\]" /etc/pacman.conf || printf "\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n" >> /etc/pacman.conf
  pacman-key --init
  pacman-key --populate archlinux
  pacman -Sy --noconfirm
  pacman -U --noconfirm --ask=4 --overwrite "*" /var/cache/ps4-pkgs/*.pkg.tar.zst
  rm -rf /var/cache/ps4-pkgs
'

echo "=== [3/5] Installing custom PS4 kernel, modules, xone, and firmware ==="
if [ -d "${KERNEL_OUT}/lib" ]; then
  cp -a "${KERNEL_OUT}/boot/." "${ROOTFS_DIR}/boot/"
  cp -a "${KERNEL_OUT}/lib/." "${ROOTFS_DIR}/lib/"
else
  OVERLAY_TAR=$(ls /work/prebuilt/boot/kernel-*-overlay.tar.zst 2>/dev/null | head -n 1 || true)
  if [ -n "${OVERLAY_TAR}" ]; then
    tar --numeric-owner -I 'zstd -d' -xf "${OVERLAY_TAR}" -C "${ROOTFS_DIR}" boot lib
  else
    echo "Missing ${KERNEL_OUT} and prebuilt kernel overlay tarball!" >&2
    exit 1
  fi
fi
# Include Marvell & MediaTek firmware in /lib/firmware too
if [ -d /work/kernel/ps4-linux-12xx/extra_firmware ]; then
  mkdir -p "${ROOTFS_DIR}/lib/firmware"
  cp -rn /work/kernel/ps4-linux-12xx/extra_firmware/. "${ROOTFS_DIR}/lib/firmware/" || true
fi

echo "=== [4/5] Configuring PS4 users, SSH, zram, xone, HDMI wakeup, and Gamescope session ==="
arch-chroot "${ROOTFS_DIR}" bash -c '
  set -euo pipefail
  echo "ps4-linux" > /etc/hostname
  sed -i "s/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/" /etc/locale.gen
  locale-gen
  echo "LANG=en_US.UTF-8" > /etc/locale.conf

  # Enable multilib in target rootfs pacman.conf
  sed -i "/^#\[multilib\]/,+1 s/^#//" /etc/pacman.conf
  grep -q "^\[multilib\]" /etc/pacman.conf || printf "\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n" >> /etc/pacman.conf

  # Create ps4linux user (password: ps4linux) with sudo & gaming groups
  if ! id ps4linux >/dev/null 2>&1; then
    useradd -m -G wheel,video,audio,input,render -s /bin/bash ps4linux
  fi
  echo "ps4linux:ps4linux" | chpasswd
  echo "root:ps4linux" | chpasswd
  echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel

  # Pre-generate SSH host keys and ensure password SSH works for ps4linux user
  ssh-keygen -A
  mkdir -p /etc/ssh/sshd_config.d
  printf "PasswordAuthentication yes\nKbdInteractiveAuthentication yes\n" > /etc/ssh/sshd_config.d/99-ps4.conf

  # Ensure system users (including greeter) exist and enable core services
  systemd-sysusers || true
  systemctl enable NetworkManager sshd avahi-daemon bluetooth greetd systemd-timesyncd fstrim.timer
'

# Root filesystem fstab for external USB SSD (LABEL=ps4arch)
cat > "${ROOTFS_DIR}/etc/fstab" <<'EOF'
LABEL=ps4arch  /  ext4  defaults,noatime  0  1
EOF

# Load xone_dongle and ntsync automatically on boot; blacklist mt76x2u
mkdir -p "${ROOTFS_DIR}/etc/modules-load.d" "${ROOTFS_DIR}/etc/modprobe.d"
cat > "${ROOTFS_DIR}/etc/modules-load.d/ps4-gaming.conf" <<'EOF'
xone_dongle
ntsync
EOF

cat > "${ROOTFS_DIR}/etc/modprobe.d/blacklist-mt76.conf" <<'EOF'
blacklist mt76x2u
EOF

# Prevent USB autosuspend dropouts on Xbox Wireless Adapter and external USB SSD
mkdir -p "${ROOTFS_DIR}/etc/udev/rules.d"
cat > "${ROOTFS_DIR}/etc/udev/rules.d/50-ps4-usb-nosuspend.rules" <<'EOF'
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="045e", ATTR{idProduct}=="02e6", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="045e", ATTR{idProduct}=="02fe", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="045e", ATTR{idProduct}=="02f9", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="045e", ATTR{idProduct}=="091e", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{bDeviceClass}=="00", TEST=="power/autosuspend", ATTR{power/autosuspend}="-1"
EOF

# Controller hidraw/uinput access for Steam Input without root
cat > "${ROOTFS_DIR}/etc/udev/rules.d/60-ps4-controllers.rules" <<'EOF'
KERNEL=="uinput", MODE="0660", GROUP="input", OPTIONS+="static_node=uinput"
KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="054c", MODE="0660", TAG+="uaccess"
KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="045e", MODE="0660", TAG+="uaccess"
EOF

# ZRAM (zstd) + gaming sysctl tuning for 8 GB shared GDDR5
mkdir -p "${ROOTFS_DIR}/etc/systemd" "${ROOTFS_DIR}/etc/sysctl.d"
cat > "${ROOTFS_DIR}/etc/systemd/zram-generator.conf" <<'EOF'
[zram0]
zram-size = min(ram, 4096)
compression-algorithm = zstd
swap-priority = 100
EOF

cat > "${ROOTFS_DIR}/etc/sysctl.d/99-ps4-gaming.conf" <<'EOF'
vm.swappiness = 100
vm.vfs_cache_pressure = 50
vm.max_map_count = 2147483642
EOF

# Automated HDMI handshake wakeup (chvt 2 -> chvt 1 for greetd on tty1)
mkdir -p "${ROOTFS_DIR}/usr/local/bin" "${ROOTFS_DIR}/etc/systemd/system"
cat > "${ROOTFS_DIR}/usr/local/bin/ps4-hdmi-wakeup.sh" <<'EOF'
#!/bin/bash
sleep 2
chvt 2 || true
sleep 1
chvt 1 || true
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-hdmi-wakeup.sh"

cat > "${ROOTFS_DIR}/etc/systemd/system/ps4-hdmi-wakeup.service" <<'EOF'
[Unit]
Description=PS4 amdgpu HDMI handshake VT cycle workaround
After=greetd.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ps4-hdmi-wakeup.sh

[Install]
WantedBy=multi-user.target
EOF

arch-chroot "${ROOTFS_DIR}" systemctl enable ps4-hdmi-wakeup.service

# Xorg rootless wrapper + amdgpu TearFree config (PS4 uses legacy KMS so Gamescope runs via Xorg+SDL)
mkdir -p "${ROOTFS_DIR}/etc/X11/xorg.conf.d" "${ROOTFS_DIR}/etc/sudoers.d"
cat > "${ROOTFS_DIR}/etc/X11/Xwrapper.config" <<'EOF'
allowed_users=anybody
needs_root_rights=yes
EOF

cat > "${ROOTFS_DIR}/etc/X11/xorg.conf.d/10-ps4-amdgpu.conf" <<'EOF'
Section "ServerFlags"
    Option "BlankTime" "0"
    Option "StandbyTime" "0"
    Option "SuspendTime" "0"
    Option "OffTime" "0"
EndSection

Section "Monitor"
    Identifier "HDMI-A-0"
    Option "DPMS" "false"
EndSection

Section "Device"
    Identifier "PS4 GPU"
    Driver "amdgpu"
    Option "TearFree" "true"
    Option "Monitor-HDMI-A-0" "HDMI-A-0"
EndSection
EOF

echo "ps4linux ALL=(ALL) NOPASSWD: /usr/local/bin/ps4-mode" > "${ROOTFS_DIR}/etc/sudoers.d/ps4-mode"
chmod 440 "${ROOTFS_DIR}/etc/sudoers.d/ps4-mode"

cat > "${ROOTFS_DIR}/usr/bin/steamos-select-branch" <<'EOF'
#!/bin/bash
echo main
EOF
chmod +x "${ROOTFS_DIR}/usr/bin/steamos-select-branch"

# Steam Deck Gamepad UI on lightweight Xorg + xfwm4 (Gamescope DMA-BUF lacks format modifiers on PS4 amdgpu)
cat > "${ROOTFS_DIR}/usr/local/bin/ps4-gamescope-xinit" <<'EOF'
#!/bin/bash
exec > /tmp/gamescope-session.log 2>&1
set -x
HDMI_OUT=$(xrandr | awk '/ connected/{print $1; exit}')
if [ -n "$HDMI_OUT" ]; then
  xrandr --output "$HDMI_OUT" --mode 1920x1080 --rate 120 || xrandr --output "$HDMI_OUT" --mode 1920x1080 --rate 60 || xrandr --auto
fi
xset s off -dpms s noblank 2>/dev/null || true
xfwm4 --compositor=off &
sleep 1
export STEAM_FORCE_DESKTOPUI_SCALING=1
export WINE_FULLSCREEN_FSR=1
export WINE_FULLSCREEN_FSR_MODE=quality
export WINE_FULLSCREEN_FSR_STRENGTH=2
export DXVK_STATE_CACHE=1
while true; do
  steam -gamepadui || true
  sleep 2
done
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-gamescope-xinit"

cat > "${ROOTFS_DIR}/usr/local/bin/ps4-gamescope-session" <<'EOF'
#!/bin/bash
exec xinit /usr/local/bin/ps4-gamescope-xinit -- :0 vt1 -keeptty -nolisten tcp
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-gamescope-session"

# Desktop fallback launcher (starts Steam minimized so Xbox controller Desktop Layout works)
cat > "${ROOTFS_DIR}/usr/local/bin/ps4-desktop-xinit" <<'EOF'
#!/bin/bash
HDMI_OUT=$(xrandr | awk '/ connected/{print $1; exit}')
[ -n "$HDMI_OUT" ] && { xrandr --output "$HDMI_OUT" --mode 1920x1080 --rate 120 || xrandr --output "$HDMI_OUT" --mode 1920x1080 --rate 60 || true; }
xset s off -dpms s noblank 2>/dev/null || true
export WINE_FULLSCREEN_FSR=1
export WINE_FULLSCREEN_FSR_MODE=quality
export WINE_FULLSCREEN_FSR_STRENGTH=2
export DXVK_STATE_CACHE=1
(sleep 4; steam -silent >/tmp/steam-desktop.log 2>&1) &
exec startxfce4
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-desktop-xinit"

cat > "${ROOTFS_DIR}/usr/local/bin/ps4-desktop-session" <<'EOF'
#!/bin/bash
exec xinit /usr/local/bin/ps4-desktop-xinit -- :0 vt1 -keeptty -nolisten tcp
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-desktop-session"

mkdir -p "${ROOTFS_DIR}/home/ps4linux/Desktop"
cat > "${ROOTFS_DIR}/home/ps4linux/Desktop/Gaming-Mode.desktop" <<'EOF'
[Desktop Entry]
Name=Return to Gaming Mode
Comment=Switch PS4 back to Gamescope Steam Deck UI
Exec=sudo /usr/local/bin/ps4-mode gamemode
Icon=steam
Terminal=false
Type=Application
Categories=Game;
EOF
cat > "${ROOTFS_DIR}/home/ps4linux/Desktop/PS4-3D-Test.desktop" <<'EOF'
[Desktop Entry]
Name=PS4 Vulkan 3D Stress Test
Comment=Run vkmark with MangoHud
Exec=xfce4-terminal -e "/usr/local/bin/ps4-3d-test vulkan"
Icon=utilities-system-monitor
Terminal=false
Type=Application
Categories=Utility;
EOF
chmod +x "${ROOTFS_DIR}/home/ps4linux/Desktop/"*.desktop
arch-chroot "${ROOTFS_DIR}" chown -R ps4linux:ps4linux /home/ps4linux/Desktop

cat > "${ROOTFS_DIR}/usr/bin/steamos-session-select" <<'EOF'
#!/bin/bash
exec sudo /usr/local/bin/ps4-mode "${1:-desktop}"
EOF
chmod +x "${ROOTFS_DIR}/usr/bin/steamos-session-select"

cat > "${ROOTFS_DIR}/usr/local/bin/ps4-mode" <<'EOF'
#!/bin/bash
set -euo pipefail
mode="${1:-}"
case "$mode" in
  gamemode|steam|gamescope)
    cmd="/usr/local/bin/ps4-gamescope-session"
    ;;
  desktop|xfce|plasma)
    cmd="/usr/local/bin/ps4-desktop-session"
    ;;
  *)
    echo "Usage: sudo ps4-mode [gamemode|desktop]"
    exit 1
    ;;
esac
cat > /etc/greetd/config.toml <<CFG
[terminal]
vt = 1

[initial_session]
command = "${cmd}"
user = "ps4linux"

[default_session]
command = "agreety --cmd /bin/bash"
user = "greeter"
CFG
rm -f /run/greetd.run
systemctl restart greetd
(sleep 5; chvt 2 || true; sleep 1; chvt 1 || true) >/dev/null 2>&1 &
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-mode"

# Configure greetd autologin straight into Gamescope (no keyboard/login required)
mkdir -p "${ROOTFS_DIR}/etc/greetd"
cat > "${ROOTFS_DIR}/etc/greetd/config.toml" <<'EOF'
[terminal]
vt = 1

[initial_session]
command = "/usr/local/bin/ps4-gamescope-session"
user = "ps4linux"

[default_session]
command = "agreety --cmd /bin/bash"
user = "greeter"
EOF

# MangoHud global + user defaults (FPS, frametime, GPU/CPU temps, VRAM/RAM, F12 toggle)
mkdir -p "${ROOTFS_DIR}/etc/xdg/MangoHud" "${ROOTFS_DIR}/home/ps4linux/.config/MangoHud"
cat > "${ROOTFS_DIR}/etc/xdg/MangoHud/MangoHud.conf" <<'EOF'
legacy_layout=0
gpu_stats
gpu_temp
gpu_core_clock
gpu_mem_clock
vram
cpu_stats
cpu_temp
ram
fps
frametime=1
frame_timing=1
vulkan_driver
wine
winesync
gamemode
arch
exec_name
toggle_hud=F12
EOF
cp "${ROOTFS_DIR}/etc/xdg/MangoHud/MangoHud.conf" "${ROOTFS_DIR}/home/ps4linux/.config/MangoHud/MangoHud.conf"
arch-chroot "${ROOTFS_DIR}" chown -R ps4linux:ps4linux /home/ps4linux/.config

# ATITool-style 3D stress/artifact test wrapper (Vulkan + OpenGL with MangoHud)
cat > "${ROOTFS_DIR}/usr/local/bin/ps4-3d-test" <<'EOF'
#!/bin/bash
mode="${1:-vulkan}"
case "$mode" in
  vulkan|vk)
    echo "Running Vulkan 3D test (vkmark + MangoHud, F12 toggles HUD)..."
    exec env MANGOHUD=1 vkmark --run-forever
    ;;
  cube)
    echo "Running Vulkan spinning cube (vkcube + MangoHud)..."
    exec env MANGOHUD=1 vkcube
    ;;
  gl|opengl)
    echo "Running OpenGL 3D stress test (glmark2 + MangoHud)..."
    exec env MANGOHUD=1 glmark2 --run-forever
    ;;
  *)
    echo "Usage: ps4-3d-test [vulkan|cube|gl]"
    exit 1
    ;;
esac
EOF
chmod +x "${ROOTFS_DIR}/usr/local/bin/ps4-3d-test"

mkdir -p "${ROOTFS_DIR}/usr/share/xsessions"
cat > "${ROOTFS_DIR}/usr/share/xsessions/ps4-gamescope.desktop" <<'EOF'
[Desktop Entry]
Name=Gamescope (Steam Deck Mode)
Comment=PS4 Steam Gamepad UI via Gamescope with FSR
Exec=/usr/local/bin/ps4-gamescope-session
Type=Application
DesktopNames=gamescope
EOF

# Clean pacman package cache inside rootfs to save SSD space
rm -rf "${ROOTFS_DIR}/var/cache/pacman/pkg"/*

echo "=== [5/5] Archiving rootfs to ${OUT_TAR} ==="
tar -C "${ROOTFS_DIR}" --numeric-owner -I 'zstd -T0 -10' -cf "${OUT_TAR}" .
umount -l "${ROOTFS_DIR}" 2>/dev/null || true
ls -lh "${OUT_TAR}"
