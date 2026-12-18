#!/bin/bash
# 策略：零覆盖选项，让 meson auto-detect 所有依赖（避开 Unknown option）
set -euo pipefail
cd $HOME
PW=<YOUR_PASSWORD>

echo "=== meson setup（所有选项 auto）==="
cd mesa-26.3.2
rm -rf builddir-auto
# 只加 2 个必须的：prefix + buildtype（其他全让 meson 自己检测）
meson setup builddir-auto --prefix=/opt/mesa-26.3.2 --buildtype=release 2>&1 | tee /tmp/meson-auto.log | tail -40

echo
echo "=== ninja compile ==="
cd builddir-auto; START=$(date +%s)
ninja 2>&1 | tee /tmp/ninja-auto.log | tail -10
END=$(date +%s)
echo "DONE $((END-START))s"

echo
echo "=== ninja install ==="
echo "$PW" | sudo -S mkdir -p /opt/mesa-26.3.2
echo "$PW" | sudo -S ninja install 2>&1 | tail -5

echo
echo "=== 验证 ==="
SO=$(find /opt/mesa-26.3.2 -name 'libvulkan_radeon.so' 2>/dev/null | head -1)
if [ -z "$SO" ]; then
  echo "❌ 安装未成功，libvulkan_radeon.so 未找到"
  exit 2
fi
echo "✅ 新 SO: $SO"
sha256sum $SO
ls -lh $SO
echo "ICD:"; find /opt/mesa-26.3.2 -name 'radeon_icd.x86_64.json' -exec cat {} \;
echo "生产 SO sha256 不变:"; sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so; curl -s http://127.0.0.1:18796/health; echo
