set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
cd ~/mesa-26.3.2 && rm -rf builddir-final
# 去掉 wayland 平台（AMD-Engine 用 x11 足够，省去 wayland-egl-backend 依赖）
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dplatforms=x11 \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tee /tmp/meson-final.log | tail -25
