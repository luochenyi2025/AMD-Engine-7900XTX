#!/bin/bash
# 策略：apt-get build-dep mesa 一次性拉所有 Build-Depends，然后 meson + ninja + install
set -euo pipefail
PW=<YOUR_PASSWORD>
export PATH="$HOME/.local/bin:$PATH"

echo "[apt build-dep mesa]"
echo "$PW" | sudo -S apt-get update 2>&1 | tail -2
echo "$PW" | sudo -S apt-get build-dep -y mesa-vulkan-drivers 2>&1 | tail -10

echo "[mako]"
python3 -c "import mako; print('mako', mako.__version__)" || python3 -m pip install --proxy http://192.168.31.7:7897 mako

echo "[meson setup]"
cd ~/mesa-26.3.2 && rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dplatforms=x11 \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tee /tmp/meson-final.log | tail -15
echo "meson exit: $?"

echo
echo "[ninja -j$(nproc)]"
cd builddir-final; START=$(date +%s)
ninja 2>&1 | tee /tmp/ninja-final.log | tail -10
END=$(date +%s)
echo "DONE $((END-START))s"

echo
echo "[ninja install]"
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -3

echo
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' 2>/dev/null | head -1)
if [ -z "$SO" ]; then echo "❌ 失败"; tail -50 /tmp/ninja-final.log; exit 2; fi
echo "✅ 新 SO: $SO"; sha256sum $SO; ls -lh $SO
find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec echo "ICD:" \; -exec cat {} \;
echo "生产 SO:"; sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
