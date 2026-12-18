#!/bin/bash
set -e
OUT=/tmp/precheck-$(date +%Y%m%d-%H%M%S).txt
exec > >(tee -a "$OUT") 2>&1

echo "=== 1. 编译依赖探测（方案 A 前置条件）==="
for pkg in meson ninja-build pkg-config python3-dev libdrm-dev libx11-dev libxext-dev libxfixes-dev libxcb1-dev libxcb-dri2-0-dev libxcb-dri3-dev libxcb-present-dev libxcb-randr0-dev libxcb-xfixes0-dev libxshmfence-dev libxxf86vm-dev libgl1-mesa-dev libvulkan-dev libllvm22-dev libclang-dev libelf-dev libzstd-dev libwayland-dev libwayland-protocols-dev libpython3-dev valgrind libgcrypt20-dev libva-dev libvdpau-dev libomxil-bellagio-dev libunwind-dev libdrm-amdgpu1 libdrm-nouveau2; do
  state=$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -oE 'install|hold|not-install' | head -1)
  case "$state" in
    install) echo "OK   $pkg";;
    hold)    echo "HOLD $pkg";;
    *)       echo "MISS $pkg";;
  esac
done

echo
echo "=== 2. LLVM 版本核对 ==="
ls -lh /usr/lib/x86_64-linux-gnu/libLLVM.so* 2>/dev/null
dpkg -l libllvm* 2>/dev/null | grep "^ii"
apt-cache policy libllvm22-dev 2>/dev/null | head -5

echo
echo "=== 3. kisak-mesa PPA（方案 B）==="
add-apt-repository -s -y ppa:kisak/kisak-mesa 2>&1 | tail -5 || echo "kisak PPA 不可用"
apt-cache policy mesa-vulkan-drivers 2>/dev/null | head -10
apt-cache search mesa 2>/dev/null | grep -E '26\.3|26\.4' | head -10

echo
echo "=== 4. 磁盘空间 ==="
df -h / ~
du -sh ~/AMD-Engine ~/mesa-baseline-26.0.8 2>/dev/null

echo
echo "=== 5. 网络代理可及性 ==="
curl -sI -m 5 https://mesa3d.org 2>&1 | head -3 || echo "mesa3d.org 直连失败"

echo
echo "PRECHECK OUTPUT: $OUT"
