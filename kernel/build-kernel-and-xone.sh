#!/usr/bin/env bash
set -euo pipefail

KERNEL_DIR=/work/kernel/ps4-linux-12xx
XONE_DIR=/work/kernel/xone
OUT_DIR=/work/output/kernel-rootfs
FINAL_OUT=/work/output

export KCFLAGS="-march=btver2 -mtune=btver2"
export KAFLAGS="-march=btver2 -mtune=btver2"
export KCPPFLAGS="-march=btver2 -mtune=btver2"

JOBS=$(nproc)

echo "=== [1/6] Preparing merged firmware directory in /work/kernel/firmware_bundle ==="
FW_BUNDLE=/work/kernel/firmware_bundle
mkdir -p "${FW_BUNDLE}"
cp -a /lib/firmware/. "${FW_BUNDLE}/"
cp -a "${KERNEL_DIR}/extra_firmware/." "${FW_BUNDLE}/"

echo "=== [2/6] Configuring kernel (.config) ==="
cd "${KERNEL_DIR}"
cp config .config
scripts/config --set-str LOCALVERSION "-aeolia-belize-bones"
scripts/config --set-str EXTRA_FIRMWARE_DIR "${FW_BUNDLE}"
scripts/config --disable LOCALVERSION_AUTO
scripts/config --disable LTO_CLANG_FULL
scripts/config --disable LTO_NONE
scripts/config --enable LTO_CLANG_THIN
scripts/config --keep-case --disable MT76x2U
scripts/config --module HID_MICROSOFT
scripts/config --enable UHID
scripts/config --enable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT
scripts/config --disable DEBUG_INFO_DWARF4
scripts/config --enable DEBUG_INFO_COMPRESSED_ZSTD
scripts/config --enable DEBUG_INFO_BTF
scripts/config --enable SCHED_CLASS_EXT
scripts/config --enable MODULE_COMPRESS
scripts/config --enable MODULE_COMPRESS_ZSTD
scripts/config --disable ZRAM_DEF_COMP_LZ4
scripts/config --enable ZRAM_DEF_COMP_ZSTD
scripts/config --disable ZSWAP
scripts/config --disable CPU_FREQ_DEFAULT_GOV_SCHEDUTIL
scripts/config --enable CPU_FREQ_DEFAULT_GOV_PERFORMANCE

make LLVM=1 olddefconfig

# Sanity check critical options
grep -q '^# CONFIG_MT76x2U is not set$' .config
grep -q '^CONFIG_LTO_CLANG_THIN=y$' .config
grep -q '^CONFIG_NTSYNC=y$' .config
grep -q '^CONFIG_ZRAM_DEF_COMP_ZSTD=y$' .config
grep -q '^CONFIG_MODULE_COMPRESS_ZSTD=y$' .config

KVER=$(make -s LLVM=1 kernelrelease)
echo "Kernel release: ${KVER}"

echo "=== [3/6] Compiling kernel and modules (LLVM=1, -j${JOBS}) ==="
rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}/boot" "${OUT_DIR}/lib/firmware"

make -j"${JOBS}" LLVM=1 bzImage modules

echo "=== [4/6] Installing kernel, modules, and headers ==="
cp arch/x86/boot/bzImage "${OUT_DIR}/boot/bzImage"
cp arch/x86/boot/bzImage "${FINAL_OUT}/bzImage"
cp .config "${OUT_DIR}/boot/config-${KVER}"
cp .config "${FINAL_OUT}/kernel-${KVER}.config"

make -j"${JOBS}" LLVM=1 INSTALL_MOD_PATH="${OUT_DIR}" modules_install
make -j"${JOBS}" LLVM=1 INSTALL_HDR_PATH="${OUT_DIR}/usr" headers_install

echo "=== [5/6] Compiling xone (Xbox Wireless Adapter) out-of-tree modules ==="
cp -a "${XONE_DIR}" /tmp/xone-build
make -C "${KERNEL_DIR}" M=/tmp/xone-build LLVM=1 -j"${JOBS}" modules
make -C "${KERNEL_DIR}" M=/tmp/xone-build LLVM=1 INSTALL_MOD_PATH="${OUT_DIR}" modules_install

# Compress xone .ko modules with zstd to match CONFIG_MODULE_COMPRESS_ZSTD
find "${OUT_DIR}/lib/modules/${KVER}/updates" -name '*.ko' -exec zstd --rm -q {} + 2>/dev/null || true
depmod -b "${OUT_DIR}" "${KVER}"

echo "=== [6/6] Fetching Xbox Wireless Adapter firmware (verified SHA256) ==="
fetch_fw() {
    local pid=$1 url=$2 cab_file=$3 sha=$4
    local dest="${OUT_DIR}/lib/firmware/xone_dongle_${pid}.bin"
    curl -fsSL -o /tmp/driver.cab "${url}"
    bsdtar -xf /tmp/driver.cab -C /tmp "${cab_file}"
    echo "${sha}  /tmp/${cab_file}" | sha256sum -c --quiet
    mv "/tmp/${cab_file}" "${dest}"
    rm -f /tmp/driver.cab
}
fetch_fw 02e6 'https://catalog.s.download.windowsupdate.com/d/msdownload/update/driver/drvs/2017/03/2ea9591b-f751-442c-80ce-8f4692cdc67b_6b555a3a288153cf04aec6e03cba360afe2fce34.cab' FW_ACC_00U.bin 080ce4091e53a4ef3e5fe29939f51fd91f46d6a88be6d67eb6e99a5723b3a223
fetch_fw 02fe 'https://catalog.s.download.windowsupdate.com/c/msdownload/update/driver/drvs/2017/07/1cd6a87c-623f-4407-a52d-c31be49e925c_e19f60808bdcbfbd3c3df6be3e71ffc52e43261e.cab' FW_ACC_00U.bin 48084d9fa53b9bb04358f3bb127b7495dc8f7bb0b3ca1437bd24ef2b6eabdf66
fetch_fw 02f9 'https://catalog.s.download.windowsupdate.com/c/msdownload/update/driver/drvs/2017/06/1dbd7cb4-53bc-4857-a5b0-5955c8acaf71_9081931e7d664429a93ffda0db41b7545b7ac257.cab' FW_ACC_CL.bin 0023a7bae02974834500c665a281e25b1ba52c9226c84989f9084fa5ce591d9b
fetch_fw 091e 'https://catalog.s.download.windowsupdate.com/d/msdownload/update/driver/drvs/2017/08/aeff215c-3bc4-4d36-a3ea-e14bfa8fa9d2_e58550c4f74a27e51e5cb6868b10ff633fa77164.cab' FW_ACC_BR.bin e2710daf81e7b36d35985348f68a81d18bc537a2b0c508ffdfde6ac3eae1bad7

echo "=== Packaging kernel output tarball ==="
tar -C "${OUT_DIR}" -I 'zstd -T0' -cf "${FINAL_OUT}/kernel-${KVER}-overlay.tar.zst" boot lib usr
echo "DONE: ${KVER}"
