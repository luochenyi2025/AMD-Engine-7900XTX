#!/bin/bash
# 策略：最小必选项 + meson auto-detect 其他所有，快速跑通
set -euo pipefail
cd $HOME
PW=<YOUR_PASSWORD>

echo "=== meson setup (minimal) ==="
cd mesa-26.3.2
rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi \
  -Dvulkan-drivers=amd \
  -Dllvm=enabled \
  -Dshared-llvm=enabled \
  -Dopengl=true \
  -Dglx=dri \
  -Dbuild-tests=false \
  -Dbuild-radv-tests=false \
  -Dbuild-aco-tests=false \
  -Dgallium-rusticl=false \
  -Dpanfrost-rust=false \
  -Dd3d12=disabled 2>&1 | tee /tmp/meson-final.log | tail -40

echo
echo "=== ninja -j$(nproc) compile ==="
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
if [ -z "$SO" ]; then echo "❌ 失败"; exit 2; fi
echo "✅ 新 SO: $SO"; sha256sum $SO; ls -lh $SO
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec echo "ICD:" \; -exec cat {} \;
echo "生产 SO:"; sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
