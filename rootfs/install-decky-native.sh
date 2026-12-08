#!/usr/bin/env bash
# Native Python Decky Loader v3.3.1 installer for PS4 (AMD Jaguar / btver2)
# Upstream PyInstaller binaries use AVX2 instructions and crash with SIGILL on PS4.
set -euo pipefail

USER_NAME="${SUDO_USER:-ps4linux}"
USER_HOME="$(getent passwd "$USER_NAME" | cut -d: -f6)"
HOMEBREW="${USER_HOME}/homebrew"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DECKY_TAR="${1:-${REPO_DIR}/prebuilt/decky/decky-backend-v3.3.1.tar.zst}"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run with sudo: sudo $0 [path/to/decky-backend-v3.3.1.tar.zst]" >&2
  exit 1
fi

if [ ! -f "$DECKY_TAR" ]; then
  echo "Missing tarball: $DECKY_TAR" >&2
  exit 1
fi

pacman -Sy --needed --noconfirm \
  jq lsof psmisc \
  python-aiohttp python-watchdog python-setproctitle \
  python-packaging python-multidict python-certifi \
  python-jinja python-markupsafe python-pip

sudo -u "$USER_NAME" mkdir -p "${HOMEBREW}/plugins"
sudo -u "$USER_NAME" mkdir -p "${USER_HOME}/.steam/steam" "${USER_HOME}/.local/share/Steam"
sudo -u "$USER_NAME" touch "${USER_HOME}/.steam/steam/.cef-enable-remote-debugging"
sudo -u "$USER_NAME" touch "${USER_HOME}/.local/share/Steam/.cef-enable-remote-debugging"

systemctl stop plugin_loader 2>/dev/null || true
rm -rf "${HOMEBREW}/services/decky-loader-src" "${HOMEBREW}/services/venv" "${HOMEBREW}/services/PluginLoader"
mkdir -p "${HOMEBREW}/services"
tar -C "${HOMEBREW}/services" -xf "$DECKY_TAR"
mv "${HOMEBREW}/services/backend" "${HOMEBREW}/services/decky-loader-src"

python3 -m venv --system-site-packages "${HOMEBREW}/services/venv"
"${HOMEBREW}/services/venv/bin/pip" install --no-deps --no-cache-dir aiohttp-jinja2 aiohttp-cors

cat > "${HOMEBREW}/services/PluginLoader" <<EOF
#!/bin/bash
export PYTHONPATH="${HOMEBREW}/services/decky-loader-src:\${PYTHONPATH:-}"
exec "${HOMEBREW}/services/venv/bin/python" "${HOMEBREW}/services/decky-loader-src/main.py" "\$@"
EOF
chmod +x "${HOMEBREW}/services/PluginLoader"

cat > /etc/systemd/system/plugin_loader.service <<EOF
[Unit]
Description=SteamDeck Plugin Loader
After=network.target

[Service]
Type=simple
User=root
Restart=always
KillMode=process
TimeoutStopSec=15
ExecStart=${HOMEBREW}/services/PluginLoader
WorkingDirectory=${HOMEBREW}/services
Environment=UNPRIVILEGED_PATH=${HOMEBREW}
Environment=UNPRIVILEGED_USER=${USER_NAME}
Environment=PRIVILEGED_PATH=${HOMEBREW}
Environment=LOG_LEVEL=INFO

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now plugin_loader
systemctl status plugin_loader --no-pager | head -n 15
