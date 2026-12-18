#!/bin/bash
set -euo pipefail
cd $HOME

echo "[meson setup] 修复 msan 选项不存在 + 指定 LLVM 21..."
cd mesa-26.3.2
rm -rf builddir
meson setup builddir --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dllvm-config=/usr/bin/llvm-config-21 \
  -Dgallium-drivers=radeonsi \
  -Dvulkan-drivers=amd \
  -Dvulkan-beta=false \
  -Dplatforms=x11,wayland \
  -Dgles1=disabled \
  -Dgles2=enabled \
  -Dglx=dri \
  -Dopengl=true \
  -Dllvm=enabled \
  -Dshared-llvm=enabled \
  -Dvalgrind=disabled \
  -Dtracing=none \
  -Dtests=false \
  -Dexamples=false \
  -Dgallium-va=disabled \
  -Dgallium-vdpau=disabled \
  -Dgallium-xa=disabled \
  -Dd3d12=disabled 2>&1 | tee /tmp/meson-setup-v3.log | tail -20

echo "[ninja compile] -j$(nproc)..."
cd builddir; START=$(date +%s)
ninja 2>&1 | tee /tmp/ninja-build.log | tail -5
END=$(date +%s)
echo "  DONE $((END-START))s"

echo "[ninja install] → /opt/mesa-26.3.2"
PW=<YOUR_PASSWORD>
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -5

echo ""
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' 2>/dev/null | head -1)
echo "新 SO: $SO"
if [ -n "$SO" ]; then
  echo "sha256: $(sha256sum $SO | cut -d  -f1)"
  echo "大小: $(ls -lh $SO | awk '{print $5}')"
fi
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec echo "ICD:" \; -exec cat {} \;
echo "生产 SO sha 不变性:"
PROD=$(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | cut -d  -f1)
if [ "$PROD" = "03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47" ]; then
  echo "✅ PASS $PROD"
else
  echo "❌ FAIL got $PROD"
fi
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
