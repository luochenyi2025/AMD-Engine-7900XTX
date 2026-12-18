set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
cd ~/mesa-26.3.2 && rm -rf builddir-final
# 跑 meson setup，把所有依赖 not found 收集起来一次性装
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dplatforms=x11 \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tee /tmp/meson-final.log | tail -80
echo "=== 收集所有 not found ==="
grep -E "not found|ERROR:" /tmp/meson-final.log
