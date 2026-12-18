#!/bin/bash
set -e
OUT=/tmp/audit-$(date +%Y%m%d-%H%M%S).txt
exec > >(tee -a "$OUT") 2>&1

echo "=== 0. 基础信息 ==="
hostname; whoami; uname -a; lsb_release -a 2>/dev/null | sed 's/\t/  /g'

echo "=== 1. Mesa / RADV 包版本 ==="
dpkg -l mesa-vulkan-drivers mesa-* libvulkan-radeon 2>/dev/null | awk 'NR==1 || $2 ~ /^(mesa|libvulkan)/'

echo "=== 2. 关键 SO 路径与 sha256 ==="
ls -l /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
find /usr/lib -name 'libvulkan_radeon.so*' 2>/dev/null | xargs -I{} sh -c 'echo "{} -> $(sha256sum {} | cut -d  -f1)"'
dpkg -S /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so 2>/dev/null

echo "=== 3. LLVM / clang ==="
clang --version 2>/dev/null | head -2 || echo "no clang"; llvm-config --version 2>/dev/null || echo "no llvm-config"

echo "=== 4. glslang ==="
glslangValidator --version 2>/dev/null || echo "no glslang"

echo "=== 5. 生产服务状态（只读！）==="
PID=$(pgrep -f 'amd-engine-server' || true)
echo "PID=$PID"
if [ -n "$PID" ]; then
  echo "-- /proc/$PID/comm --"; cat /proc/$PID/comm 2>/dev/null
  echo "-- /proc/$PID/cmdline --"; tr '\0' ' ' < /proc/$PID/cmdline 2>/dev/null; echo
  echo "-- /proc/$PID/maps (libvulkan_radeon + amdgpu) --"
  grep -E 'libvulkan_radeon|libdrm_amdgpu|libLLVM' /proc/$PID/maps 2>/dev/null | head -20
  echo "-- /proc/$PID/environ (关键 env) --"
  tr '\0' '\n' < /proc/$PID/environ 2>/dev/null | grep -E 'PF_GEMM|AMD_ENGINE|RADV|MESA|VK_' || echo "无匹配 env"
  echo "-- lsof 关键 SO --"
  lsof -p $PID 2>/dev/null | grep -E 'libvulkan_radeon|libdrm|libamd_comgr|amdgpu.ko' | head -20 || true
  echo "-- amd-smi --"
  amd-smi metric -m -g 0 2>/dev/null | grep -E 'USED|FREE|PPT|TEMP' || echo "no amd-smi"
fi

echo "=== 6. Mesa 备份目录 ==="
ls -lh ~/mesa-baseline-26.0.8/ 2>/dev/null || echo "no 26.0.8 backup"

echo "=== 7. apt policy 26.3.x 可达性 ==="
apt-cache policy mesa-vulkan-drivers mesa-26.3.2 2>/dev/null | head -10
apt-cache madison mesa-vulkan-drivers 2>/dev/null | head -5

echo "=== 8. ICD 文件 ==="
cat /usr/share/vulkan/icd.d/radeon_icd.x86_64.json 2>/dev/null || echo "no ICD"

echo "=== AUDIT OUTPUT: $OUT ==="
