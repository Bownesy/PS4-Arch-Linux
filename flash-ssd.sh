#!/usr/bin/env bash
set -euo pipefail

if [ "${1:-}" != "--confirm-wipe" ] || [ -z "${2:-}" ]; then
    echo "Usage: sudo $0 --confirm-wipe /dev/sdX"
    echo "WARNING: This wipes all partitions and data on /dev/sdX."
    exit 1
fi

DEV="$2"
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="${OUT_DIR:-${REPO_DIR}/output}"
BZIMAGE="${BZIMAGE:-${OUT_DIR}/bzImage}"
INITRAMFS="${INITRAMFS:-${OUT_DIR}/initramfs.cpio.gz}"
[ -f "${BZIMAGE}" ] || BZIMAGE="${REPO_DIR}/prebuilt/boot/bzImage"
[ -f "${INITRAMFS}" ] || INITRAMFS="${REPO_DIR}/prebuilt/boot/initramfs.cpio.gz"
ROOTFS_TAR="${ROOTFS_TAR:-${OUT_DIR}/ps4-arch-rootfs.tar.zst}"

if [ "$(id -u)" -ne 0 ]; then
    echo "Must run as root (sudo)." >&2
    exit 1
fi

for f in "${BZIMAGE}" "${INITRAMFS}" "${ROOTFS_TAR}"; do
    if [ ! -f "$f" ]; then
        echo "Missing build artifact: $f" >&2
        exit 1
    fi
done

TRAN=$(lsblk -dn -o TRAN "$DEV" 2>/dev/null || true)
if [ "${TRAN}" != "usb" ]; then
    echo "Refusing: $DEV transport is '${TRAN}', expected 'usb'." >&2
    exit 1
fi

echo "Unmounting any existing partitions on ${DEV}..."
for p in "${DEV}"?*; do
    [ -b "$p" ] && umount -l "$p" 2>/dev/null || true
done

echo "Creating MBR partition table (512 MiB FAT32 + ext4 ps4arch) on ${DEV}..."
sfdisk --wipe always --wipe-partitions always "${DEV}" <<'EOF'
label: dos
unit: sectors

1 : start=2048, size=1048576, type=0c, bootable
2 : type=83
EOF

partprobe "${DEV}"
sleep 2

P1="${DEV}1"
P2="${DEV}2"
if [ ! -b "${P1}" ] || [ ! -b "${P2}" ]; then
    echo "Partitions ${P1}/${P2} not found after partitioning!" >&2
    exit 1
fi

echo "Formatting ${P1} (FAT32 PS4BOOT) and ${P2} (ext4 ps4arch)..."
mkfs.vfat -F 32 -n PS4BOOT "${P1}"
mkfs.ext4 -F -L ps4arch "${P2}"

MNT_BOOT=$(mktemp -d /tmp/ps4-boot.XXXXXX)
MNT_ROOT=$(mktemp -d /tmp/ps4-root.XXXXXX)
cleanup() {
    sync
    umount "${MNT_BOOT}" 2>/dev/null || true
    umount "${MNT_ROOT}" 2>/dev/null || true
    rmdir "${MNT_BOOT}" "${MNT_ROOT}" 2>/dev/null || true
}
trap cleanup EXIT

mount "${P1}" "${MNT_BOOT}"
cp -v "${BZIMAGE}" "${MNT_BOOT}/bzImage"
cp -v "${INITRAMFS}" "${MNT_BOOT}/initramfs.cpio.gz"

mount "${P2}" "${MNT_ROOT}"
echo "Extracting ${ROOTFS_TAR} to ${P2}..."
tar --numeric-owner -I 'zstd -d' -xpf "${ROOTFS_TAR}" -C "${MNT_ROOT}"

echo "Syncing writes to SSD..."
sync
echo "=== DONE: ${DEV} is ready for PS4 Linux ==="
lsblk -o NAME,SIZE,FSTYPE,LABEL "${DEV}"
