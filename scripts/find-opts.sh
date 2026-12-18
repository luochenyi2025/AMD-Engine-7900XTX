cd ~/mesa-26.3.2
echo "=== meson_options.txt 全文（前 200 行，含关键 option 定义）==="
sed -n '1,200p' meson_options.txt
echo
echo "=== grep llv ==="
grep -n llv meson_options.txt meson.build 2>/dev/null | head -20
echo
echo "=== grep glx ==="
grep -n glx meson_options.txt meson.build 2>/dev/null | head -10
echo
echo "=== meson setup 干跑（抓 Unknown option 列表）==="
rm -rf builddir-dry
meson setup builddir-dry --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd -Dplatforms=x11,wayland \
  -Dgles1=disabled -Dgles2=enabled -Dglx=dri -Dopengl=true \
  -Dllvm=enabled -Dshared-llvm=enabled -Dvalgrind=disabled \
  -Dtracing=none -Dtests=false -Dexamples=false \
  -Dgallium-va=disabled -Dgallium-vdpau=disabled -Dgallium-xa=disabled \
  -Dd3d12=disabled 2>&1 | tail -20 || true
