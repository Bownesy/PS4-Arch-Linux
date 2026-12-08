#!/usr/bin/env bash
# Install latest GE-Proton x86_64 build for Steam Play (enables WINE_FULLSCREEN_FSR=1)
set -euo pipefail

COMPAT_DIR="${HOME}/.local/share/Steam/compatibilitytools.d"
mkdir -p "${COMPAT_DIR}"

URL=$(curl -fsSL https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest \
  | grep -o 'https://[^"]*x86_64\.tar\.gz' | head -n 1)

if [ -z "${URL}" ]; then
  echo "Failed to resolve latest GE-Proton x86_64 release URL" >&2
  exit 1
fi

echo "Downloading ${URL}..."
curl -fL "${URL}" -o /tmp/ge-proton.tar.gz
tar -xzf /tmp/ge-proton.tar.gz -C "${COMPAT_DIR}"
rm -f /tmp/ge-proton.tar.gz

echo "Installed in ${COMPAT_DIR}:"
ls -1 "${COMPAT_DIR}"
echo "Select this GE-Proton version in Steam -> Settings -> Compatibility (or per-game)."
