#!/bin/bash
# 交替 A/B bench + ISA：26.2.4(A) → 26.3.2(B) → 26.2.4(A) → 26.3.2(B)
# 完全隔离：用独立端口，不碰生产 PID 52516
set -euo pipefail
PW=<YOUR_PASSWORD>
ENGINE=/home/luochenyi/AMD-Engine/target/release/amd-engine-server
MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
MMPROJ=/home/luochenyi/qwen4-a3b/mmproj-BF16.gguf
BENCH=/home/luochenyi/AMD-Engine/target/release/bench-endpoint
LOGDIR=/home/luochenyi/mesa2632-bench-logs
mkdir -p $LOGDIR
export PATH="$HOME/.local/bin:$PATH"

echo "=========================================="
echo "Mesa 26.3.2 vs 26.2.4 交替 A/B bench"
echo "=========================================="
echo "生产服务 PID 52516 健康检查:"
curl -s http://127.0.0.1:18796/health; echo

run_one_bench() {
  local TAG="$1" LDPATH="$2" ICD="$3" AHEAD="$4" PORT="$5"
  
  # 杀同端口残留
  pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
  sleep 2
  echo "--- [$TAG] AHEAD=$AHEAD port=$PORT ---"
  
  # 启动隔离服务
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
  
  # 等待加载
  for i in $(seq 1 30); do
    if curl -s http://127.0.0.1:$PORT/health 2>/dev/null | grep -q '"loaded":true'; then
      echo "  服务加载完成 (${i}0s, PID=$SPID)"
      break
    fi
    sleep 10
  done
  
  # 抓加载的 SO 确认版本
  local LOADED_SO=$(grep libvulkan_radeon.so /proc/$SPID/maps 2>/dev/null | head -1 | awk '{print $6}')
  echo "  加载 SO: $LOADED_SO"
  
  # bench + ISA
  RADV_DEBUG=shaderstats,cs,asm \
  PF_GEMM_AHEAD=$AHEAD \
  $BENCH --url http://127.0.0.1:$PORT \
    --prompts long --n 512 --seeds 5 --no-warmup \
    > $LOGDIR/${TAG}.jsonl 2> $LOGDIR/${TAG}.isa.log || true
  
  echo "  JSONL: $(wc -l < $LOGDIR/${TAG}.jsonl) rows"
  echo "  ISA SHA256: $(sha256sum $LOGDIR/${TAG}.isa.log | cut -d  -f1)"
  
  kill $SPID 2>/dev/null || true
  sleep 3
  pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
}

PORT=18797

echo ""
echo "=== Round 1: A(26.2.4) → B(26.3.2) ==="
# AHEAD=0
run_one_bench "A1-2624-AHEAD0" "" "" "0" $PORT
run_one_bench "B1-2632-AHEAD0" "/opt/mesa-26.3.2/lib/x86_64-linux-gnu" "/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json" "0" $PORT
# AHEAD=4
run_one_bench "A2-2624-AHEAD4" "" "" "4" $PORT
run_one_bench "B2-2632-AHEAD4" "/opt/mesa-26.3.2/lib/x86_64-linux-gnu" "/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json" "4" $PORT

echo ""
echo "=== Round 2: B→A 验证顺序效应 ==="
run_one_bench "B3-2632-AHEAD0" "/opt/mesa-26.3.2/lib/x86_64-linux-gnu" "/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json" "0" $PORT
run_one_bench "A3-2624-AHEAD0" "" "" "0" $PORT

echo ""
echo "=== 全部完成 ==="
echo "生产健康:"; curl -s http://127.0.0.1:18796/health; echo
ls -lh $LOGDIR/*.jsonl $LOGDIR/*.isa.log 2>/dev/null
