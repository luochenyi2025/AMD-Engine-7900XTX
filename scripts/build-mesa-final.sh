#!/bin/bash
set -euo pipefail
cd $HOME
PW=<YOUR_PASSWORD>

echo "[1/4] sudo apt install dev headers..."
echo "$PW" | sudo -S apt-get update 2>&1 | tail -2
echo "$PW" | sudo -S apt-get install -y meson ninja-build pkg-config python3-dev \
  llvm-dev libclang-dev libdrm-dev libdrm-amdgpu-dev \
  libvulkan-dev libelf-dev libzstd-dev \
  libx11-dev libxext-dev libxfixes-dev libxcb1-dev libxcb-dri2-0-dev \
  libxcb-dri3-dev libxcb-present-dev libxcb-randr0-dev libxcb-xfixes0-dev \
  libxshmfence-dev libxxf86vm-dev libgl1-mesa-dev libwayland-dev wayland-protocols libunwind-dev 2>&1 | tail -5
echo "  meson $(meson --version) · llvm headers present: $(test -d /usr/lib/llvm-22/include && echo yes || echo no)"

echo "[2/4] meson setup (prefix /opt/mesa-26.3.2, glx=dri)..."
export https_proxy=http://192.168.31.7:7897
export http_proxy=http://192.168.31.7:7897
if [ ! -f mesa-26.3.2.tar.xz ]; then curl -fL -o mesa-26.3.2.tar.xz https://mesa.freedesktop.org/archive/mesa-26.3.2.tar.xz; fi
rm -rf mesa-26.3.2; tar -xf mesa-26.3.2.tar.xz; cd mesa-26.3.2
meson setup builddir --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd -Dvulkan-beta=false \
  -Dplatforms=x11,wayland -Dgles1=disabled -Dgles2=enabled \
  -Dglx=dri -Dopengl=true -Dllvm=enabled -Dshared-llvm=enabled \
  -Dselinux=false -Dvalgrind=disabled -Dmsan=false \
  -Dtracing=none -Dtests=false -Dexamples=false \
  -Dgallium-va=disabled -Dgallium-vdpau=disabled -Dgallium-xa=disabled \
  -Dd3d12=disabled 2>&1 | tee /tmp/meson-setup.log | tail -10

echo "[3/4] ninja -j$(nproc) compile..."
cd builddir; START=$(date +%s)
ninja 2>&1 | tail -5
END=$(date +%s)
echo "  ninja done in $((END-START))s"

echo "[4/4] ninja install → /opt/mesa-26.3.2..."
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -5

echo ""
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' | head -1)
echo "新 libvulkan_radeon.so: $SO · $(sha256sum $SO | cut -d  -f1)"
echo "新 ICD:"; find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec cat {} \;
echo "生产 SO sha: $(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | cut -d  -f1)"
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
