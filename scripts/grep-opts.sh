cd ~/mesa-26.3.2
echo "=== rust 相关 ==="
grep -nE 'rust|rustc|Rust' meson.build 2>/dev/null | head -20
echo
echo "=== 所有 get_option 名 ==="
grep -o "get_option('[^']*')" meson.build 2>/dev/null | sort -u | sed "s/get_option('//;s/')//" | head -80
echo
echo "=== meson.build 开头（option() 调用）==="
grep -n "option(" meson.build 2>/dev/null | head -30
echo
echo "=== meson.build:945 附近（rustc 引用）==="
sed -n '930,960p' meson.build 2>/dev/null
