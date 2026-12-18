sudo apt-cache search llvm-dev 2>/dev/null | head -20
sudo apt-cache search libllvm 2>/dev/null | head -10
sudo apt-cache search clang-dev 2>/dev/null | head -10
echo "=== libvulkan-dev 实际名字 ==="
sudo apt-cache policy libvulkan-dev vulkan-dev 2>/dev/null | head -20
echo "=== libdrm-dev 实际名字 ==="
sudo apt-cache policy libdrm-dev 2>/dev/null | head -10
echo "=== libelf-dev ==="
sudo apt-cache policy libelf-dev 2>/dev/null | head -5
