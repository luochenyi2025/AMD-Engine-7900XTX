#!/bin/bash
# Quick A1+B1 bench with correct ISA capture (RADV_DEBUG set on SERVER side)
set -euo pipefail
LOGDIR=/home/luochenyi/mesa2632-bench-logs
ENGINE=/home/luochenyi/AMD-Engine/target/release/amd-engine-server
MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
MMPROJ=/home/luochenyi/qwen4-a3b/mmproj-BF16.gguf
BENCH=/home/luochenyi/AMD-Engine/target/release/bench-endpoint

# stop any existing
pkill -f "amd-engine-server" 2>/dev/null || true
sleep 10

run() {
  local TAG=$1 LDPATH=$2 ICD=$3 PORT=$4
  echo "=== $TAG ==="
  (
    export RADV_DEBUG=shaderstats,cs,asm
    [ -n "$LDPATH" ] && export LD_LIBRARY_PATH="$LDPATH"
    [ -n "$ICD" ] && export VK_ICD_FILENAMES="$ICD"
    exec $ENGINE \
      --model $MODEL --host 127.0.0.1 --port $PORT \
      --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
      --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
      --preload \
      2> $LOGDIR/${TAG}.isa.log
  ) &
  local SPID=$!
  sleep 2
  for i in $(seq 1 60); do
    if curl -s http://127.0.0.1:$PORT/health 2>/dev/null | grep -q '"loaded":true'; then
      echo "  loaded (${i}0s, PID=$SPID)"
      break
    fi
    sleep 10
  done
  PF_GEMM_AHEAD=0 $BENCH --url http://127.0.0.1:$PORT \
    --prompts copy --n 256 --seeds 3 --no-warmup --out $LOGDIR/${TAG}.jsonl || true
  kill $SPID 2>/dev/null || true
  sleep 10
  echo "  ISA log size: $(du -k $LOGDIR/${TAG}.isa.log | awk '{print $1}') KB"
  echo "  ISA head:"; head -15 $LOGDIR/${TAG}.isa.log | grep -iE "VGPR|LDS|SGPR|WMMA|ds_|v_gpr" | head -10 || echo "  (no RADV shaderstats lines)"
}

run "A1-2624-AHEAD0-isa" "" "" "18797"
run "B1-2632-AHEAD0-isa" "/opt/mesa-26.3.2/lib/x86_64-linux-gnu" "/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json" "18797"

# restore prod
echo ""
echo "[restore prod]"
(
  exec $ENGINE \
    --model $MODEL --host 127.0.0.1 --port 18796 \
    --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
    --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
    --preload
) &
for i in $(seq 1 90); do
  if curl -s http://127.0.0.1:18796/health 2>/dev/null | grep -q '"loaded":true'; then
    echo "  prod loaded (${i}0s)"
    break
  fi
  sleep 10
done
