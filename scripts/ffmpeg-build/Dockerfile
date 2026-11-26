# The image the lean FFmpeg is built in (build-in-docker.sh runs it),
# for both targets: Linux natively, Windows cross-compiled with the
# llvm-mingw toolchain build.sh downloads (sources.txt pins it).
#
# Ubuntu 22.04, pinned by digest: what the Linux libraries are linked
# against sets the oldest glibc they run on, and 22.04's 2.35 is the
# AppImage's floor. Everything built into what ships comes from
# sources.txt; this image brings only build tools, plus the libdrm headers
# libva is compiled against (libdrm itself is the system's at run time).
FROM ubuntu:22.04@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
      build-essential ca-certificates curl xz-utils bzip2 zip \
      nasm meson ninja-build pkg-config patchelf python3 \
      libdrm-dev \
 && rm -rf /var/lib/apt/lists/*
