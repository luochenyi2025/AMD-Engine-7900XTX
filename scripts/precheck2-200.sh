#!/bin/bash
echo "=== 容器工具探测 ==="
which docker podman singularity 2>/dev/null
docker --version 2>/dev/null || podman --version 2>/dev/null || echo "none"

echo
echo "=== 代理可达性 ==="
export https_proxy=http://192.168.31.7:7897
export http_proxy=http://192.168.31.7:7897
curl -sI -m 8 https://mesa.freedesktop.org 2>&1 | head -3
curl -sI -m 8 https://ftp.iij.ad.jp/pub/linux/X/Mesa/ 2>&1 | head -3

echo
echo "=== sudo 无密码探测 ==="
sudo -n true 2>&1 || echo "sudo -n 失败，需要密码或配置 NOPASSWD"

echo
echo "=== 关键：libvulkan_radeon.so 依赖链（判断 prefix 方案可行与否）==="
ldd /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so 2>/dev/null | grep -E "not found|libLLVM|libdrm" | head -10

echo
echo "=== apt-cache 查包名（meson/ninja/libllvm22-dev/libvulkan-dev/libdrm-dev）==="
apt-cache show meson libllvm22-dev libdrm-dev libvulkan-dev libwayland-dev wayland-protocols 2>/dev/null | grep -E "^(Package|Version)" | head -20
