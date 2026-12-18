#!/bin/bash
set -euo pipefail
PW=<YOUR_PASSWORD>
export PATH="$HOME/.local/bin:$PATH"

echo "[apt install] 全套 xcb dev + spirv-tools + libdrm-*"
echo "$PW" | sudo -S apt-get install -y \
  libxcb-shm0-dev libxcb-present-dev libxcb-randr0-dev libxcb-xfixes0-dev \
  libxcb-dri2-0-dev libxcb-dri3-dev libxshmfence-dev libxxf86vm-dev \
  libxdamage-dev libxfixes-dev \
  libxcb-keysyms1-dev libx11-xcb-dev libxcb-image0-dev \
  libxcb-render-util0-dev libxcb-sync-dev \
  libxrandr-dev libxext-dev \
  spirv-tools libdrm-dev libgbm-dev libdisplay-info-dev 2>&1 | tail -3

echo "[meson setup]"
cd ~/mesa-26.3.2 && rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dplatforms=x11 \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tee /tmp/meson-final.log | tail -10
echo "meson exit code: $?"

echo
echo "[ninja -j$(nproc)]"
cd builddir-final; START=$(date +%s)
ninja 2>&1 | tee /tmp/ninja-final.log | tail -10
END=$(date +%s)
echo "DONE $((END-START))s"

echo
echo "[ninja install → /opt/mesa-26.3.2]"
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -3

echo
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' 2>/dev/null | head -1)
if [ -z "$SO" ]; then echo "❌ 失败"; tail -30 /tmp/ninja-final.log; exit 2; fi
echo "✅ 新 SO: $SO"; sha256sum $SO; ls -lh $SO
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec echo "ICD:" \; -exec cat {} \;
echo "生产 SO sha:"; sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
