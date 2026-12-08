FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive
ENV TZ=Etc/UTC

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    build-essential \
    bc \
    bison \
    flex \
    libelf-dev \
    libssl-dev \
    pahole \
    clang \
    lld \
    llvm \
    zstd \
    cpio \
    kmod \
    curl \
    wget \
    libarchive-tools \
    rsync \
    python3 \
    git \
    xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Extra firmware required by CONFIG_EXTRA_FIRMWARE in feeRnt/ps4-linux-12xx
RUN mkdir -p /lib/firmware/mrvl /lib/firmware/mediatek && \
    wget -q -O /lib/firmware/mrvl/sd8897_uapsta.bin \
      https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/mrvl/sd8897_uapsta.bin && \
    wget -q -O /lib/firmware/mrvl/sd8797_uapsta.bin \
      https://gitlab.com/rmuxnet/linux/-/raw/6a65a8f334b327766f6b46ed9ec66d3f664b8602/extra_firmware/mrvl/sd8797_uapsta.bin && \
    wget -q -O /lib/firmware/mediatek/mt7668pr2h.bin \
      https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/mediatek/mt7668pr2h.bin

WORKDIR /work
