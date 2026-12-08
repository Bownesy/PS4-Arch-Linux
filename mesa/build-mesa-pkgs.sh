#!/usr/bin/env bash
set -euo pipefail

SRC_REPO=/work/mesa/ps4-video-archlinux
WORK_BUILD=/tmp/arch-pkg-build
OUT_PKGS=/work/output/arch-pkgs

# Leave CPU/RAM headroom for live host nodes and scripts
export MAKEFLAGS="-j3"
export NINJAFLAGS="-j3"

sudo pacman -Sy --noconfirm

rm -rf "${WORK_BUILD}"
mkdir -p "${WORK_BUILD}" "${OUT_PKGS}"
cp -a "${SRC_REPO}/." "${WORK_BUILD}/"

# Pre-clone drm and mesa once in persistent cache so 64-bit and 32-bit PKGBUILDs don't download twice
GIT_CACHE=/work/mesa/_git_cache
mkdir -p "${GIT_CACHE}"
if [ ! -d "${GIT_CACHE}/libdrm/.git" ]; then
  git clone https://gitlab.freedesktop.org/mesa/drm.git "${GIT_CACHE}/libdrm"
fi
if [ ! -d "${GIT_CACHE}/mesa/.git" ]; then
  git clone --depth=1 --branch mesa-26.0.8 https://gitlab.freedesktop.org/mesa/mesa.git "${GIT_CACHE}/mesa"
fi

# Point PKGBUILDs to local clones (preserving exact upstream commits/tags)
sed -i "s|git+https://gitlab.freedesktop.org/mesa/drm.git|git+file://${GIT_CACHE}/libdrm|g" \
  "${WORK_BUILD}/libdrm-ps4/PKGBUILD" \
  "${WORK_BUILD}/lib32-libdrm-ps4/PKGBUILD"

sed -i "s|git+https://gitlab.freedesktop.org/mesa/mesa.git|git+file://${GIT_CACHE}/mesa|g" \
  "${WORK_BUILD}/mesa-ps4/PKGBUILD" \
  "${WORK_BUILD}/lib32-mesa-ps4/PKGBUILD"

# Skip RustiCL (OpenCL) in mesa-ps4 to avoid unnecessary Rust/libclc bloat; keep full Vulkan + OpenGL + VAAPI
sed -i "s/'libclc'//g; s/'spirv-llvm-translator'//g; s/'rust'//g; s/'rust-bindgen'//g" "${WORK_BUILD}/mesa-ps4/PKGBUILD"
sed -i "s/_rusticl=true/_rusticl=false/g" "${WORK_BUILD}/mesa-ps4/PKGBUILD"
sed -i "/opencl-rusticl-mesa/d" "${WORK_BUILD}/mesa-ps4/PKGBUILD"

build_pkg() {
    local pkgdir=$1
    local do_install=${2:-"yes"}
    echo "=== Building ${pkgdir} ==="
    cd "${WORK_BUILD}/${pkgdir}"
    makepkg -s --noconfirm --needed
    for pkg in *.pkg.tar.zst; do
        case "$pkg" in
            *-debug-*.pkg.tar.zst) continue ;;
        esac
        cp -v "$pkg" "${OUT_PKGS}/"
        if [ "${do_install}" = "yes" ]; then
            sudo pacman -U --noconfirm --ask=4 "$pkg"
        fi
    done
}

build_pkg libdrm-ps4 yes
build_pkg lib32-libdrm-ps4 yes
build_pkg mesa-ps4 yes
build_pkg lib32-mesa-ps4 yes
build_pkg xf86-video-amdgpu-ps4 no

echo "=== Built Arch PS4 graphics packages ==="
ls -lh "${OUT_PKGS}"
