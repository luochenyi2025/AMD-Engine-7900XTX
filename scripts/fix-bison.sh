set -euo pipefail
PW=<YOUR_PASSWORD>
echo "$PW" | sudo -S apt-get install -y bison 2>&1 | tail -3
export PATH="$HOME/.local/bin:$PATH"
cd ~/mesa-26.3.2 && rm -rf builddir-final && \
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tail -15
