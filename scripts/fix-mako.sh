set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
python3 -m pip install --user --proxy http://192.168.31.7:7897 mako 2>&1 | tail -5
python3 -c "import mako; print('mako', mako.__version__)"

echo "=== retry meson setup ==="
cd ~/mesa-26.3.2 && rm -rf builddir-final && \
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tail -30
