#!/bin/bash
# 最终版：只编 radeonsi + amd vulkan，关掉 rust/d3d12/va/vdpau 等所有不需要的
set -euo pipefail
cd $HOME
PW=<YOUR_PASSWORD>

echo "=== meson setup (最小化) ==="
cd mesa-26.3.2
rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi \
  -Dvulkan-drivers=amd \
  -Dplatforms=x11,wayland \
  -Drust=disabled \
  -Dd3d12=disabled \
  -Ddri3=enabled \
  -Dopengl=true \
  -Dglx=dri \
  -Dgles1=disabled \
  -Dgles2=enabled \
  -Dllvm=enabled \
  -Dshared-llvm=enabled \
  -Dgallium-va=disabled \
  -Dgallium-vdpau=disabled \
  -Dgallium-xa=disabled \
  -Dgallium-nine=false \
  -Dopencl=false \
  -Dopencl-icd=false 2>&1 | tee /tmp/meson-final.log | tail -30

echo
echo "=== ninja compile ==="
cd builddir-final; START=$(date +%s)
ninja 2>&1 | tee /tmp/ninja-final.log | tail -10
END=$(date +%s)
echo "DONE $((END-START))s"

echo
echo "=== ninja install ==="
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -5

echo
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' 2>/dev/null | head -1)
if [ -z "$SO" ]; then echo "❌ libvulkan_radeon.so 未找到"; exit 2; fi
echo "✅ 新 SO: $SO"; sha256sum $SO; ls -lh $SO
echo "ICD:"; find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec cat {} \;
echo "生产 SO sha256:"; sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
