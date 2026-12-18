#!/bin/bash
set -e
set -o pipefail
LOG=/tmp/mesa-build-$(date +%Y%m%d-%H%M%S).log
exec > >(tee -a "$LOG") 2>&1
cd $HOME
export PW=<YOUR_PASSWORD>

echo "=== STEP 1: 安装编译工具链（只装 dev headers，不碰驱动）==="
echo "$PW" | sudo -S apt-get install -y \
  meson ninja-build pkg-config python3-dev \
  llvm-dev libclang-dev \
  libdrm-dev libdrm-amdgpu-dev \
  libvulkan-dev libelf-dev libzstd-dev \
  libx11-dev libxext-dev libxfixes-dev \
  libxcb1-dev libxcb-dri2-0-dev libxcb-dri3-dev libxcb-present-dev \
  libxcb-randr0-dev libxcb-xfixes0-dev libxshmfence-dev libxxf86vm-dev \
  libgl1-mesa-dev libwayland-dev wayland-protocols libunwind-dev 2>&1 | tail -10

echo
echo "=== 验证关键包安装 ==="
dpkg -l meson llvm-dev libdrm-dev libvulkan-dev 2>/dev/null | grep "^ii"

echo
echo "=== STEP 2: 下载 mesa-26.3.2.tar.xz（经代理）==="
export https_proxy=http://192.168.31.7:7897
export http_proxy=http://192.168.31.7:7897
cd ~
if [ ! -f mesa-26.3.2.tar.xz ]; then
  curl -fL --retry 3 -o mesa-26.3.2.tar.xz https://mesa.freedesktop.org/archive/mesa-26.3.2.tar.xz
fi
ls -lh mesa-26.3.2.tar.xz

echo
echo "=== STEP 3: 解压 ==="
rm -rf mesa-26.3.2
tar -xf mesa-26.3.2.tar.xz
cd mesa-26.3.2

echo
echo "=== STEP 4: meson setup ==="
rm -rf builddir
meson setup builddir \
  --prefix=/opt/mesa-26.3.2 \
  --buildtype=release \
  -Dgallium-drivers=radeonsi \
  -Dvulkan-drivers=amd \
  -Dvulkan-beta=false \
  -Dplatforms=x11,wayland \
  -Dgles1=disabled -Dgles2=enabled \
  -Dglx=enabled -Dopengl=true \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dselinux=false -Dvalgrind=disabled -Dmsan=false \
  -Dtracing=none -Dtests=false -Dexamples=false 2>&1 | tee /tmp/meson-setup.log | tail -40

echo
echo "=== STEP 5: ninja compile ==="
cd builddir
NPROC=$(nproc)
echo "ninja -j$NPROC ... 开始 $(date)"
START=$(date +%s)
time ninja 2>&1 | tee /tmp/ninja-build.log | tail -10
END=$(date +%s)
echo "结束 $(date) 用时 $((END-START))s"

echo
echo "=== STEP 6: ninja install (到 /opt/mesa-26.3.2) ==="
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tee /tmp/ninja-install.log | tail -10

echo
echo "=== STEP 7: 安装后验证 ==="
INSTALLED_SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' -print -exec sha256sum {} \; 2>/dev/null | head -2)
echo "$INSTALLED_SO"
echo "ICD JSON:"
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec cat {} \;

echo
echo "=== 生产 SO sha256 不变性校验 ==="
PROD_SHA=$(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | cut -d  -f1)
if [ "$PROD_SHA" = "03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47" ]; then
  echo "✅ 生产 libvulkan_radeon.so sha256 未变: $PROD_SHA"
else
  echo "❌ 生产 SO sha256 变了！实际: $PROD_SHA"
  exit 1
fi

echo
echo "=== 完成！BUILD LOG: $LOG ==="
