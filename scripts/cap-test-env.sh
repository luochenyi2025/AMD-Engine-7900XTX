#!/bin/bash
# 只读环境采集（不触碰生产进程）
echo "=== OS ==="
. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME"
uname -r
echo "=== GPU ==="
amd-smi list 2>/dev/null | head -20 || true
echo "=== ROCm/HIP ==="
which hipconfig rocm-smi rocminfo 2>/dev/null || true
hipconfig --version 2>/dev/null || echo "hipconfig not found"
ls -d /opt/rocm* 2>/dev/null || echo "no /opt/rocm"
echo "=== Mesa / RADV ==="
dpkg -l mesa-vulkan-drivers 2>/dev/null | tail -1
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so 2>/dev/null
ls -la /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so* 2>/dev/null
echo "=== 生产服务 ==="
pgrep -af amd-engine-server | head -3
curl -s http://127.0.0.1:18796/health; echo
echo "=== 模型 shard 文件 ==="
ls -lh /home/luochenyi/qwen4-a3b/UD-IQ4_XS/ 2>/dev/null
ls -lh /home/luochenyi/qwen4-a3b/mmproj-BF16.gguf 2>/dev/null
echo "=== 性能日志目录 ==="
ls -lt /home/luochenyi/mesa2632-bench-logs/*.jsonl 2>/dev/null | head -10
ls -lt /home/luochenyi/AMD-Engine/bench/results/*.jsonl 2>/dev/null | head -5
echo "=== 查找带 prefill_time 字段的日志 ==="
grep -rl "prefill_time" /home/luochenyi/AMD-Engine/bench/results/ /home/luochenyi/mesa2632-bench-logs/ 2>/dev/null | head -5 || echo "none with prefill_time"
