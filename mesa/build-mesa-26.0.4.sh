#!/usr/bin/env bash
set -euo pipefail

SRC_DIR=/work/mesa/mesa-26.0.4
WORK_BUILD=/tmp/arch-mesa-2604
OUT_PKGS=/work/output/arch-pkgs-26.0.4
GIT_CACHE=/work/mesa/_git_cache

export MAKEFLAGS="-j3"
export NINJAFLAGS="-j3"

sudo pacman -Sy --noconfirm

rm -rf "${WORK_BUILD}"
mkdir -p "${WORK_BUILD}" "${OUT_PKGS}" "${GIT_CACHE}"
cp -a "${SRC_DIR}/." "${WORK_BUILD}/"

if [ ! -d "${GIT_CACHE}/mesa-26.0.4/.git" ]; then
  git clone --depth=1 --branch mesa-26.0.4 https://gitlab.freedesktop.org/mesa/mesa.git "${GIT_CACHE}/mesa-26.0.4"
fi

sed -i "s|git+https://gitlab.freedesktop.org/mesa/mesa.git#branch=26.0|git+file://${GIT_CACHE}/mesa-26.0.4|g" \
  "${WORK_BUILD}/mesa-ps4/PKGBUILD" \
  "${WORK_BUILD}/lib32-mesa-ps4/PKGBUILD"

# Skip RustiCL (OpenCL) and unpin LLVM minor version + add upstream LLVM 23 ac_llvm_helper fix in both PKGBUILDs
sed -i "s/libLLVM.so=22.1-64/libLLVM.so/g; s/'libclc'//g; s/'spirv-llvm-translator'//g; s/'rust'//g; s/'rust-bindgen'//g" "${WORK_BUILD}/mesa-ps4/PKGBUILD"
sed -i 's/^build () {/build () {\n    sed -i "s|TM->getMCSubtargetInfo()->isCPUStringValid|TM->getMCSubtargetInfo().isCPUStringValid|g" mesa\/src\/amd\/llvm\/ac_llvm_helper.cpp/' \
  "${WORK_BUILD}/mesa-ps4/PKGBUILD" \
  "${WORK_BUILD}/lib32-mesa-ps4/PKGBUILD"
sed -i "s/_rusticl=true/_rusticl=false/g" "${WORK_BUILD}/mesa-ps4/PKGBUILD"
sed -i "/opencl-rusticl-mesa/d" "${WORK_BUILD}/mesa-ps4/PKGBUILD"

build_pkg() {
    local pkgdir=$1
    echo "=== Building ${pkgdir} (Mesa 26.0.4) ==="
    cd "${WORK_BUILD}/${pkgdir}"
    makepkg -s --noconfirm --needed
    for pkg in *.pkg.tar.zst; do
        case "$pkg" in
            *-debug-*.pkg.tar.zst) continue ;;
        esac
        cp -v "$pkg" "${OUT_PKGS}/"
        sudo pacman -U --noconfirm --ask=4 "$pkg"
    done
}

build_pkg mesa-ps4
build_pkg lib32-mesa-ps4

ls -lh "${OUT_PKGS}"
