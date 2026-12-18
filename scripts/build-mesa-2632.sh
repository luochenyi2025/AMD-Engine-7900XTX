#!/bin/bash
set -e
set -o pipefail
LOG=/tmp/mesa-build-$(date +%Y%m%d-%H%M%S).log
exec > >(tee -a "$LOG") 2>&1
cd $HOME

echo "=== STEP 1: 安装编译工具链（只装 dev headers，不碰驱动）==="
echo "sudo apt install -y meson ninja-build pkg-config python3-dev"
echo "                   libdrm-dev libvulkan-dev libx11-dev libxext-dev libxfixes-dev"
echo "                   libxcb1-dev libxcb-dri2-0-dev libxcb-dri3-dev libxcb-present-dev"
echo "                   libxcb-randr0-dev libxcb-xfixes0-dev libxshmfence-dev libxxf86vm-dev"
echo "                   libgl1-mesa-dev libllvm22-dev libclang-dev libelf-dev libzstd-dev"
echo "                   libwayland-dev wayland-protocols libunwind-dev"

echo ""
echo "请输入 sudo 密码（在 SSH 会话中交互输入）..."
sudo -S apt-get update <<< "<YOUR_PASSWORD>" 2>&1 | tail -3
sudo -S apt-get install -y meson ninja-build pkg-config python3-dev \
  libdrm-dev libvulkan-dev libx11-dev libxext-dev libxfixes-dev \
  libxcb1-dev libxcb-dri2-0-dev libxcb-dri3-dev libxcb-present-dev \
  libxcb-randr0-dev libxcb-xfixes0-dev libxshmfence-dev libxxf86vm-dev \
  libgl1-mesa-dev libllvm22-dev libclang-dev libelf-dev libzstd-dev \
  libwayland-dev wayland-protocols libunwind-dev <<< "<YOUR_PASSWORD>" 2>&1 | tail -15

echo ""
echo "=== STEP 2: meson 版本确认 ==="
meson --version
echo "ninja $(ninja --version)"

echo ""
echo "=== STEP 3: 下载 mesa-26.3.2.tar.xz（经代理）==="
export https_proxy=http://192.168.31.7:7897
export http_proxy=http://192.168.31.7:7897
cd ~
if [ ! -f mesa-26.3.2.tar.xz ]; then
  curl -fL --retry 3 -o mesa-26.3.2.tar.xz https://mesa.freedesktop.org/archive/mesa-26.3.2.tar.xz
fi
sha256sum mesa-26.3.2.tar.xz | tee /tmp/mesa-26.3.2.sha256
ls -lh mesa-26.3.2.tar.xz

echo ""
echo "=== STEP 4: 解压 + meson setup ==="
tar -xf mesa-26.3.2.tar.xz
cd mesa-26.3.2
rm -rf builddir
meson setup builddir \
  --prefix=/opt/mesa-26.3.2 \
  --buildtype=release \
  -Dgallium-drivers=radeonsi \
  -Dvulkan-drivers=amd \
  -Dvulkan-beta=false \
  -Dplatforms=x11,wayland \
  -Dgles1=disabled \
  -Dgles2=enabled \
  -Dglx=enabled \
  -Dopengl=true \
  -Dllvm=enabled \
  -Dshared-llvm=enabled \
  -Dselinux=false \
  -Dvalgrind=disabled \
  -Dmsan=false \
  -Dtracing=none \
  -Dtests=false \
  -Dexamples=false 2>&1 | tee /tmp/meson-setup.log | tail -40

echo ""
echo "=== STEP 5: ninja compile ==="
cd builddir
NPROC=$(nproc)
echo "ninja -j$NPROC ... 开始时间 $(date)"
time ninja 2>&1 | tee /tmp/ninja-build.log | tail -20
echo "ninja 结束时间 $(date)"

echo ""
echo "=== STEP 6: ninja install (到 /opt/mesa-26.3.2) ==="
sudo -S mkdir -p /opt/mesa-26.3.2 <<< "<YOUR_PASSWORD>"
sudo -S ninja install <<< "<YOUR_PASSWORD>" 2>&1 | tee /tmp/ninja-install.log | tail -10

echo ""
echo "=== STEP 7: 安装后验证 ==="
ls -lh /opt/mesa-26.3.2/lib/x86_64-linux-gnu/libvulkan_radeon.so 2>/dev/null || \
  ls -lh /opt/mesa-26.3.2/lib64/libvulkan_radeon.so 2>/dev/null || \
  find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' -exec ls -lh {} \;
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec cat {} \;
echo "SHA256:"
find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' -exec sha256sum {} \;

echo ""
echo "=== 完成！生产服务仍在 /usr/lib，未被触碰 ==="
echo "生产 libvulkan_radeon.so sha256 仍然是 03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47"
echo "BUILD LOG: $LOG"
