#!/usr/bin/env bash
# 試験用の Ubuntu 24.04 (WSL) に、うつしみらーMin を動かすのに要るパッケージを入れる。
# 使い方 (Windows から): wsl -d Ubuntu-24.04 -u root -- bash /mnt/d/GitRoot/VRMViewer/min/wsl/setup_ubuntu.sh
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  xvfb xauth \
  mesa-vulkan-drivers libvulkan1 vulkan-tools \
  libgl1 libgl1-mesa-dri libegl1 libglx-mesa0 mesa-utils \
  libxcursor1 libxinerama1 libxrandr2 libxi6 libxkbcommon0 libxkbcommon-x11-0 \
  libasound2t64 libpulse0 libfontconfig1 libdbus-1-3 \
  ffmpeg python3 ca-certificates time util-linux
echo "SETUP_DONE glibc=$(ldd --version | head -1)"
