#!/bin/bash
# 最终确认版：rustc 问题 → 关掉所有触发 with_any_rust 的选项
set -euo pipefail
cd $HOME
PW=<YOUR_PASSWORD>

echo "=== meson setup ==="
cd mesa-26.3.2
rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi \
  -Dgallium-rusticl=disabled \
  -Dpanfrost-rust=disabled \
  -Dvulkan-layers=none \
  -Dvulkan-drivers=amd \
  -Dplatforms=x11,wayland \
  -Dopengl=true -Dglx=dri -Dgles1=disabled -Dgles2=enabled \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dgallium-va=disabled -Dgallium-vdpau=disabled -Dgallium-xa=disabled \
  -Dd3d12=disabled \
  -Dbuild-tests=false -Dbuild-radv-tests=false -Dbuild-aco-tests=false \
  -Dtools= \
  -Dvirtgpu=disabled 2>&1 | tee /tmp/meson-final.log | tail -30

echo
echo "=== ninja -j$(nproc) compile ==="
cd builddir-final; START=$(date +%s)
ninja 2>&1 | tee /tmp/ninja-final.log | tail -15
END=$(date +%s)
echo "DONE $((END-START))s"

echo
echo "=== ninja install ==="
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -5

echo
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' 2>/dev/null | head -1)
if [ -z "$SO" ]; then echo "❌ 失败"; exit 2; fi
echo "✅ 新 SO: $SO"; sha256sum $SO; ls -lh $SO
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec echo "ICD:" \; -exec cat {} \;
echo "生产 SO:"; sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
