#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${REPO_DIR}/initramfs/ps4-linux-initramfs"
STAGE="${REPO_DIR}/initramfs/stage"
OUT="${REPO_DIR}/output/initramfs.cpio.gz"
mkdir -p "${REPO_DIR}/output"

rm -rf "${STAGE}"
cp -a "${SRC}" "${STAGE}"
rm -rf "${STAGE}/.git"

cat > "${STAGE}/init" <<'EOF'
#!/bin/sh
# PS4 Linux initramfs init (external USB SSD default, optional ps4_internal=1)

. /functions.sh

run_hooks init

run dodir /dev /newroot /sbin /proc /sys /etc /var/log /var/run /run /run/cryptsetup
for d in /lib /usr/lib; do
   if [ -d "${d}" ] && [ ! -e "${d}64" ] && [ ! -h "${d}64" ]; then
      run ln -s "${d}" "${d}64"
   fi
done
unset -v d

[ ! -e /dev/console ]  && run mknod /dev/console c 5 1
[ ! -e /dev/null ]     && run mknod /dev/null c 1 3
[ ! -e /dev/tty ]      && run mknod /dev/tty c 5 0
[ ! -e /dev/urandom ]  && run mknod /dev/urandom c 1 9
[ ! -e /dev/random ]   && run mknod /dev/random c 1 8
[ ! -e /dev/zero ]     && run mknod /dev/zero c 1 5

clear

readonly default_ifs="${IFS}"

kernelver="$(uname -r)"
ver="$(cat /VERSION)"

einfo "ps4-linux initramfs ${ver}. Linux kernel ${kernelver}.\n"
echo -e "\nWelcome to ps4-linux initramfs ${ver}. Linux kernel ${kernelver}.\n" > /etc/motd

emount /proc /sys
echo 0 > /proc/sys/kernel/printk

process_commandline_options
InitializeBusybox
[ ! -e /bin/bash ] && ln -s /bin/sh /bin/bash
emount /dev
run_hooks early
SetupNetwork
use sshd && setup_sshd
loadkeymap

use rootdelay rootdelay

use bcache register_bcache_devices
use softraid InitializeSoftwareRaid && use bcache register_bcache_devices
use lvm InitializeLVM && use bcache register_bcache_devices
use luks InitializeLUKS && use lvm InitializeLVM && use bcache register_bcache_devices

use rescueshell rescueshell
use swsusp && SwsuspResume
use tuxonice TuxOnIceResume
run_hooks pre_newroot_mount

# Default to read-write root unless 'ro' was explicitly specified
[ -z "${root_rw_ro}" ] && root_rw_ro="rw"

if use ps4_internal; then
	einfo "ps4_internal=1 set: mounting encrypted internal PS4 HDD..."
	sleep 4
	cryptsetup -d /key/eap_hdd_key.bin --cipher aes-xts-plain64 -s 256 --offset 0 --skip 111669149696 create ps4hdd /dev/sd?27
	mkdir -p /ps4hdd
	mount -t ufs -o ufstype=ufs2 /dev/mapper/ps4hdd /ps4hdd
	choose_boot_os
	choose_os_offset
	setup_img_loop_device
	os_filesystem_check
	mount /dev/loop0 /newroot
	if [ ! -f /newroot/home/eap_hdd_key.bin ] && [ -f /key/eap_hdd_key.bin ]; then
		cp /key/eap_hdd_key.bin /newroot/home/eap_hdd_key.bin
	fi
else
	einfo "Waiting for external USB rootfs..."
	mkdir -p /tmp/probe
	is_valid_linux_root() {
		local cand="$1"
		[ -b "${cand}" ] || return 1
		if mount -t ext4 -o ro "${cand}" /tmp/probe 2>/dev/null; then
			if [ -x /tmp/probe/sbin/init ] || [ -x /tmp/probe/usr/lib/systemd/systemd ]; then
				umount /tmp/probe 2>/dev/null
				return 0
			fi
			umount /tmp/probe 2>/dev/null
		fi
		return 1
	}

	resolved_root=""
	tries=0
	while [ "${tries}" -lt 15 ]; do
		for lbl in ps4arch arch psxitarch; do
			cand="$(findfs "LABEL=${lbl}" 2>/dev/null)"
			if is_valid_linux_root "${cand}"; then
				resolved_root="${cand}"
				break
			fi
		done

		if [ -z "${resolved_root}" ] && [ -n "${root}" ]; then
			case "${root}" in
				LABEL\=*|UUID\=*)
					cand="$(findfs "${root}" 2>/dev/null)"
					;;
				*)
					cand="${root}"
					;;
			esac
			if is_valid_linux_root "${cand}"; then
				resolved_root="${cand}"
			fi
		fi

		if [ -z "${resolved_root}" ]; then
			for dev in /dev/sd[a-z][0-9]*; do
				if is_valid_linux_root "${dev}"; then
					resolved_root="${dev}"
					break
				fi
			done
		fi

		[ -n "${resolved_root}" ] && break
		tries=$((tries + 1))
		sleep 1
	done

	if [ -z "${resolved_root}" ]; then
		eerror "Could not find external USB rootfs (tried root=${root}, LABEL=ps4arch/arch/psxitarch, and ext4 partitions)."
		rescueshell
	fi

	einfo "Found root device: ${resolved_root}"
	if command -v e2fsck >/dev/null 2>&1; then
		einfo "Checking filesystem on ${resolved_root}..."
		e2fsck -p "${resolved_root}" || true
	fi

	root="${resolved_root}"
fi

emount /newroot
emount /newroot/usr
use sshd && was_shell || wait_sshd

cleanup
moveDev
eumount /sys /proc
run_hooks pre_switch_root

if use ps4_internal && [ -d /ps4hdd ]; then
	mkdir -p /newroot/ps4hdd
	mount /ps4hdd /newroot/ps4hdd
fi

boot_newroot

ewarn "Something went wrong."
rescueshell
EOF

chmod +x "${STAGE}/init"

# Build cpio.gz inside kernel-builder or host cpio
cd "${STAGE}"
find . -print | cpio --quiet --owner=0:0 -H newc -o | gzip -9 > "${OUT}"
ls -lh "${OUT}"
