#!/bin/bash
# 解决 python → python3 软链（无需 sudo）+ meson setup + ninja + install
set -euo pipefail
cd $HOME
PW=<YOUR_PASSWORD>

# meson.build 明确要程序名叫 python，系统只有 python3
mkdir -p ~/.local/bin
ln -sf /usr/bin/python3 ~/.local/bin/python
export PATH="$HOME/.local/bin:$PATH"
echo "python -> $(which python) → $(readlink ~/.local/bin/python)"

echo "=== meson setup ==="
cd ~/mesa-26.3.2
rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tee /tmp/meson-final.log | tail -20

echo
echo "=== ninja -j$(nproc) ==="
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
