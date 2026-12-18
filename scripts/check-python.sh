which python python3 python3.14 python3.13 2>/dev/null
python3 --version
ls -la /usr/bin/python* 2>/dev/null
echo "=== python 是 meson 内置 option，直接 -Dpython=python3 试 ==="
cd ~/mesa-26.3.2 && rm -rf builddir-final && \
meson setup builddir-final --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false 2>&1 | tail -20
