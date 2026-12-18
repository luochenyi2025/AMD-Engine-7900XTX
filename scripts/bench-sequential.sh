#!/bin/bash
# 严格顺序 bench：每次一个隔离进程，不同时占 VRAM
# 生产 PID 52516 全程不动
set -euo pipefail
PW=<YOUR_PASSWORD>
ENGINE=/home/luochenyi/AMD-Engine/target/release/amd-engine-server
MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
MMPROJ=/home/luochenyi/qwen4-a3b/mmproj-BF16.gguf
BENCH=/home/luochenyi/AMD-Engine/target/release/bench-endpoint
LOGDIR=/home/luochenyi/mesa2632-bench-logs
PORT=18797
mkdir -p $LOGDIR
export PATH="$HOME/.local/bin:$PATH"

# 先 kill 所有残留隔离 bench（只 kill port 18797 的，不碰 18796）
pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
sleep 3

echo "=== 生产健康 ==="
curl -s http://127.0.0.1:18796/health; echo
nvidia-smi 2>/dev/null | head -10 || rocm-smi 2>/dev/null || true

start_isolated() {
  local TAG="$1" LDPATH="$2" ICD="$3"
  pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
  sleep 2
  (
    [ -n "$LDPATH" ] && export LD_LIBRARY_PATH="$LDPATH"
    [ -n "$ICD" ] && export VK_ICD_FILENAMES="$ICD"
    exec $ENGINE --model $MODEL --host 127.0.0.1 --port $PORT \
      --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
      --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 \
      --vision-reserve 256 --preload \
      > $LOGDIR/${TAG}.server.log 2>&1
  ) &
  local SPID=$!
  for i in $(seq 1 40); do
    if curl -s http://127.0.0.1:$PORT/health 2>/dev/null | grep -q '"loaded":true'; then
      echo "  $TAG 加载完成 (${i}0s, PID=$SPID)"
      echo "  加载 SO: $(grep libvulkan_radeon.so /proc/$SPID/maps 2>/dev/null | head -1 | awk '{print $6}')"
      return 0
    fi
    sleep 10
  done
  echo "  ❌ $TAG 加载失败！server log:"; tail -5 $LOGDIR/${TAG}.server.log
  return 1
}

stop_isolated() {
  pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
  sleep 3
  # 等 VRAM 释放
  for i in $(seq 1 20); do
    FREE=$(curl -s http://127.0.0.1:18796/health 2>/dev/null || echo "")
    # amd-smi 显示
    amd-smi metric -m -g 0 2>/dev/null | grep FREE_VRAM || break
    sleep 3
  done
}

run_one() {
  local TAG="$1" LDPATH="$2" ICD="$3" AHEAD="$4"
  echo ""
  echo "=== [$TAG] AHEAD=$AHEAD ==="
  start_isolated "$TAG" "$LDPATH" "$ICD" || { stop_isolated; return 1; }
  RADV_DEBUG=shaderstats,cs,asm \
  PF_GEMM_AHEAD=$AHEAD \
  $BENCH --url http://127.0.0.1:$PORT \
    --prompts long --n 512 --seeds 5 --no-warmup \
    > $LOGDIR/${TAG}.jsonl 2> $LOGDIR/${TAG}.isa.log || true
  echo "  JSONL: $(wc -l < $LOGDIR/${TAG}.jsonl) rows · ISA SHA: $(sha256sum $LOGDIR/${TAG}.isa.log | cut -d  -f1)"
  stop_isolated
}

# Round 1: A→B
run_one "A1-2624-AHEAD0" "" "" "0"
A2632_LD="/opt/mesa-26.3.2/lib/x86_64-linux-gnu"
A2632_ICD="/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json"

run_one "B1-2632-AHEAD0" "$A2632_LD" "$A2632_ICD" "0"
run_one "A2-2624-AHEAD4" "" "" "4"
run_one "B2-2632-AHEAD4" "$A2632_LD" "$A2632_ICD" "4"

# Round 2: B→A 顺序效应
run_one "B3-2632-AHEAD0" "$A2632_LD" "$A2632_ICD" "0"
run_one "A3-2624-AHEAD0" "" "" "0"

echo ""
echo "=== 全部完成 ==="
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
ls -lh $LOGDIR/*.jsonl $LOGDIR/*.isa.log 2>/dev/null
