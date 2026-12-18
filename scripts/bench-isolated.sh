#!/bin/bash
# 26.2.4 基线 bench（隔离进程，不影响生产 PID 52516）
# 端口 18796 已被生产占用，隔离 bench 用 18797/18798 循环
set -e
PW=<YOUR_PASSWORD>
ENGINE=/home/luochenyi/AMD-Engine/target/release/amd-engine-server
MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
MODELSHA10=/home/luochenyi/qwen4-a3b/mmproj-BF16.gguf
BENCH=/home/luochenyi/AMD-Engine/target/release/bench-endpoint
LOGDIR=/home/luochenyi/mesa2632-bench-logs
mkdir -p $LOGDIR

# 隔离端口
FREEPORT=18797
while ss -ltnp | grep -q ":$FREEPORT"; do FREEPORT=$((FREEPORT+1)); done
echo "隔离 bench 端口: $FREEPORT"

# 版本标签
if [ -n "$1" ]; then VER="$1"; else VER="26.2.4-base"; fi

# 环境变量（可选 LD_LIBRARY_PATH）
export_ldlp=""
if [ -n "$2" ]; then export_ldlp="export LD_LIBRARY_PATH=$2"; fi
export_icd=""
if [ -n "$3" ]; then export_icd="export VK_ICD_FILENAMES=$3"; fi

echo "版本: $VER, LDLP='$export_ldlp', ICD='$export_icd'"
echo "生产服务 PID 52516 检查:"
ps -p 52516 -o pid,comm 2>/dev/null || echo "⚠️ 生产服务已停！"
PROD_SHA=$(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | cut -d  -f1)
echo "生产 SO sha256: $PROD_SHA"

# 杀同端口可能残留
pkill -f "amd-engine-server.*--port $FREEPORT" 2>/dev/null || true
sleep 2

# 启动隔离服务
bash -c "$export_ldlp; $export_icd; nohup $ENGINE --model $MODEL --host 127.0.0.1 --port $FREEPORT --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 --mmproj $MODELSHA10 --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 --preload > $LOGDIR/${VER}.server.log 2>&1 &"
SERVER_PID=$!
echo "隔离服务 PID: $SERVER_PID"

# 等待加载
for i in $(seq 1 30); do
  if curl -s http://127.0.0.1:$FREEPORT/health 2>/dev/null | grep -q '"status":"ok"'; then
    echo "模型加载完成 (${i}0s)"
    break
  fi
  sleep 10
done

# 抓服务实际加载的 libvulkan_radeon.so
echo "隔离服务 libvulkan_radeon.so:"
grep libvulkan_radeon.so /proc/$SERVER_PID/maps 2>/dev/null | head -1
grep libLLVM /proc/$SERVER_PID/maps 2>/dev/null | head -1

# 4 组 bench（AHEAD × 两个变体）
for ahead in 0 4; do
  TAG="${VER}-AHEAD${ahead}"
  echo "--- bench $TAG ---"
  RADV_DEBUG=shaderstats,cs,asm \
  PF_GEMM_AHEAD=$ahead \
  $BENCH --url http://127.0.0.1:$FREEPORT \
    --prompts long --n 512 --seeds 5 --no-warmup \
    > $LOGDIR/${TAG}.jsonl 2> $LOGDIR/${TAG}.isa.log || true
  echo "  $(wc -l < $LOGDIR/${TAG}.jsonl) rows → $(sha256sum $LOGDIR/${TAG}.isa.log | cut -d -f1) isa-sha"
done

# 停隔离服务
kill $SERVER_PID 2>/dev/null || true
sleep 2
pkill -f "amd-engine-server.*--port $FREEPORT" 2>/dev/null || true
echo "隔离服务已停，生产 PID 52516 仍在:"
ps -p 52516 -o pid,comm 2>/dev/null
