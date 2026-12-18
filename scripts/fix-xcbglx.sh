set -euo pipefail
PW=<YOUR_PASSWORD>
export PATH="$HOME/.local/bin:$PATH"

echo "$PW" | sudo -S apt-get install -y libxcb-glx0-dev libgl1-mesa-dev 2>&1 | tail -3

cd ~/mesa-26.3.2 && rm -rf builddir-final
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dplatforms=x11 \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tee /tmp/meson-final.log | tail -30
echo "meson exit: $?"
