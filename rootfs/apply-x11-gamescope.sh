#!/usr/bin/env bash
set -euo pipefail

mkdir -p /etc/X11 /etc/X11/xorg.conf.d

cat > /etc/X11/Xwrapper.config <<'EOF'
allowed_users=anybody
needs_root_rights=yes
EOF

cat > /etc/X11/xorg.conf.d/10-ps4-amdgpu.conf <<'EOF'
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

cat > /etc/sudoers.d/ps4-mode <<'EOF'
ps4linux ALL=(ALL) NOPASSWD: /usr/local/bin/ps4-mode
EOF
chmod 440 /etc/sudoers.d/ps4-mode

cat > /usr/local/bin/ps4-mode <<'EOF'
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
chmod +x /usr/local/bin/ps4-mode

cat > /usr/bin/steamos-session-select <<'EOF'
#!/bin/bash
exec sudo /usr/local/bin/ps4-mode "${1:-desktop}"
EOF
chmod +x /usr/bin/steamos-session-select

cat > /usr/local/bin/ps4-desktop-xinit <<'EOF'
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
chmod +x /usr/local/bin/ps4-desktop-xinit

cat > /usr/local/bin/ps4-desktop-session <<'EOF'
#!/bin/bash
exec xinit /usr/local/bin/ps4-desktop-xinit -- :0 vt1 -keeptty -nolisten tcp
EOF
chmod +x /usr/local/bin/ps4-desktop-session

mkdir -p /home/ps4linux/Desktop
cat > /home/ps4linux/Desktop/Gaming-Mode.desktop <<'EOF'
[Desktop Entry]
Name=Return to Gaming Mode
Comment=Switch PS4 back to Gamescope Steam Deck UI
Exec=sudo /usr/local/bin/ps4-mode gamemode
Icon=steam
Terminal=false
Type=Application
Categories=Game;
EOF

cat > /home/ps4linux/Desktop/PS4-3D-Test.desktop <<'EOF'
[Desktop Entry]
Name=PS4 Vulkan 3D Stress Test
Comment=Run vkmark with MangoHud
Exec=xfce4-terminal -e "/usr/local/bin/ps4-3d-test vulkan"
Icon=utilities-system-monitor
Terminal=false
Type=Application
Categories=Utility;
EOF
chmod +x /home/ps4linux/Desktop/*.desktop
chown -R ps4linux:ps4linux /home/ps4linux/Desktop

cat > /usr/bin/steamos-select-branch <<'EOF'
#!/bin/bash
echo main
EOF
chmod +x /usr/bin/steamos-select-branch

cat > /usr/local/bin/ps4-gamescope-xinit <<'EOF'
#!/bin/bash
exec > /tmp/gamescope-session.log 2>&1
set -x
xrandr --listmonitors || true
HDMI_OUT=$(xrandr | awk '/ connected/{print $1; exit}')
if [ -n "$HDMI_OUT" ]; then
  xrandr --output "$HDMI_OUT" --mode 1920x1080 --rate 120 || xrandr --output "$HDMI_OUT" --mode 1920x1080 --rate 60 || xrandr --auto
fi
xset s off -dpms s noblank 2>/dev/null || true
glxinfo -B || true
vulkaninfo --summary || true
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
chmod +x /usr/local/bin/ps4-gamescope-xinit

cat > /usr/local/bin/ps4-gamescope-session <<'EOF'
#!/bin/bash
exec xinit /usr/local/bin/ps4-gamescope-xinit -- :0 vt1 -keeptty -nolisten tcp
EOF
chmod +x /usr/local/bin/ps4-gamescope-session

cat > /etc/greetd/config.toml <<'EOF'
[terminal]
vt = 1

[initial_session]
command = "/usr/local/bin/ps4-gamescope-session"
user = "ps4linux"

[default_session]
command = "agreety --cmd /bin/bash"
user = "greeter"
EOF

rm -f /run/greetd.run
systemctl restart greetd
sleep 8
chvt 2 || true
sleep 1
chvt 1 || true
sleep 3
echo "=== PROCESSES ==="
ps aux | grep -E "Xorg|gamescope|steam|xfwm4" | grep -v grep || true
echo "=== GAMESCOPE LOG ==="
cat /tmp/gamescope-session.log 2>&1 | tail -n 80 || true
