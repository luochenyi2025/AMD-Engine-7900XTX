#!/bin/bash
# =========================================================
# Mesa 26.2.4 vs 26.3.2 完整 bench（停生产 → A/B → 回滚）
# 安全约束：
#   1. 第一步保存生产状态 PROD_STATE.json
#   2. 每轮 bench 后立即停隔离进程
#   3. 最后起回 26.2.4 生产（默认 SO /usr/lib）
#   4. 全程 logs 写入 $LOG
# =========================================================
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"

LOG="/home/luochenyi/mesa2632-full-bench.log"
PROD_STATE=/home/luochenyi/PROD_STATE.json
LOGDIR=/home/luochenyi/mesa2632-bench-logs
ENGINE=/home/luochenyi/AMD-Engine/target/release/amd-engine-server
MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
MMPROJ=/home/luochenyi/qwen4-a3b/mmproj-BF16.gguf
BENCH=/home/luochenyi/AMD-Engine/target/release/bench-endpoint

exec > >(tee -a "$LOG") 2>&1
mkdir -p $LOGDIR

START=$(date +%s)
echo "========================================="
echo "Mesa 26.2.4 vs 26.3.2 完整 bench"
echo "开始时间: $(date)"
echo "========================================="

# ---------- STEP 1: 保存生产状态 ----------
echo "[STEP 1] 保存生产状态"
PROD_PID=$(pgrep -f 'amd-engine-server' | head -1)
PROD_CMDLINE=$(tr '\0' ' ' < /proc/$PROD_PID/cmdline)
PROD_PORT=$(echo "$PROD_CMDLINE" | grep -oP '\-\-port \K\d+' || echo 18796)
PROD_CTX=$(echo "$PROD_CMDLINE" | grep -oP '\-\-ctx \K\d+' || echo 262144)
PROD_KV=$(echo "$PROD_CMDLINE" | grep -oP '\-\-kv \K\w+' || echo q8)
PROD_SPEC=$(echo "$PROD_CMDLINE" | grep -oP '\-\-spec \K\d+' || echo 2)
PROD_SHA=$(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | awk '{print $1}')
cat > $PROD_STATE <<EOF
{
  "pid": $PROD_PID,
  "cmdline": "$PROD_CMDLINE",
  "port": $PROD_PORT,
  "ctx": $PROD_CTX,
  "kv": "$PROD_KV",
  "spec": $PROD_SPEC,
  "libvulkan_radeon.sha256": "$PROD_SHA",
  "stopped_at": "$(date -Iseconds)"
}
EOF
echo "已保存: $PROD_STATE"
cat $PROD_STATE
echo "生产健康确认: $(curl -s http://127.0.0.1:$PROD_PORT/health)"

# ---------- STEP 2: 停生产 ----------
echo "[STEP 2] 停生产 PID $PROD_PID"
kill $PROD_PID 2>/dev/null || true
sleep 3
for i in $(seq 1 10); do
  if ! ps -p $PROD_PID > /dev/null 2>&1; then
    echo "  生产进程已停"
    break
  fi
  echo "  等待生产进程退出 ($i)..."; sleep 3
done
pkill -f "amd-engine-server" 2>/dev/null || true
sleep 8
amd-smi metric -m -g 0 2>/dev/null | grep FREE_VRAM || echo "  rocm-smi fallback"; rocm-smi 2>/dev/null | grep -i free || true

# ---------- STEP 3: bench 函数 ----------
do_bench() {
  local TAG="$1" LDPATH="$2" ICD="$3" AHEAD="$4" PORT="$5"
  echo ""
  echo "[BENCH] $TAG AHEAD=$AHEAD"
  (
    [ -n "$LDPATH" ] && export LD_LIBRARY_PATH="$LDPATH"
    [ -n "$ICD" ] && export VK_ICD_FILENAMES="$ICD"
    exec $ENGINE \
      --model $MODEL --host 127.0.0.1 --port $PORT \
      --ctx $PROD_CTX --kv $PROD_KV --park 0 --host-cache-budget 8 --spec $PROD_SPEC \
      --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
      --preload \
      > $LOGDIR/${TAG}.server.log 2>&1
  ) &
  local SPID=$!
  echo "  启动 PID=$SPID"
  for i in $(seq 1 60); do
    if curl -s http://127.0.0.1:$PORT/health 2>/dev/null | grep -q '"loaded":true'; then
      echo "  加载完成 (${i}0s)"
      break
    fi
    sleep 10
  done
  local LOADED_SO=$(grep libvulkan_radeon.so /proc/$SPID/maps 2>/dev/null | head -1 | awk '{print $6}')
  echo "  加载 SO: $LOADED_SO"
  local SO_SHA=$(sha256sum "$LOADED_SO" 2>/dev/null | awk '{print $1}')
  echo "  SO sha: $SO_SHA"
  
  RADV_DEBUG=shaderstats,cs,asm \
  PF_GEMM_AHEAD=$AHEAD \
  $BENCH --url http://127.0.0.1:$PORT \
    --prompts copy --n 256 --seeds 5 --no-warmup \
    --out $LOGDIR/${TAG}.jsonl \
    > $LOGDIR/${TAG}.bench.out 2> $LOGDIR/${TAG}.isa.log || true
  echo "  JSONL lines: $(wc -l < $LOGDIR/${TAG}.jsonl 2>/dev/null || echo 0)"
  echo "  ISA log KB: $(du -k $LOGDIR/${TAG}.isa.log 2>/dev/null | awk '{print $1}')"
  tail -5 $LOGDIR/${TAG}.bench.out 2>/dev/null || true
  
  kill $SPID 2>/dev/null || true
  sleep 5
  pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
  sleep 8
}

# ---------- STEP 4: A → B → B → A（交替） ----------
echo ""
echo "[STEP 4] 交替 bench（A=26.2.4 B=26.3.2）"
echo "生产 SO sha: $PROD_SHA（预期 = /usr/lib 的）"
echo "26.3.2 SO sha: $(sha256sum /opt/mesa-26.3.2/lib/x86_64-linux-gnu/libvulkan_radeon.so | awk '{print $1}')"

PORT=18797
B2632_LD="/opt/mesa-26.3.2/lib/x86_64-linux-gnu"
B2632_ICD="/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json"

# Round 1: AHEAD=0 A→B
do_bench "A1-2624-AHEAD0" "" "" "0" $PORT
do_bench "B1-2632-AHEAD0" "$B2632_LD" "$B2632_ICD" "0" $PORT
# Round 2: AHEAD=4 B→A（顺序效应）
do_bench "B2-2632-AHEAD4" "$B2632_LD" "$B2632_ICD" "4" $PORT
do_bench "A2-2624-AHEAD4" "" "" "4" $PORT
# Round 3: AHEAD=0 再 A→B
do_bench "A3-2624-AHEAD0" "" "" "0" $PORT
do_bench "B3-2632-AHEAD0" "$B2632_LD" "$B2632_ICD" "0" $PORT

echo ""
echo "[STEP 5] 起回生产 26.2.4（默认 /usr/lib，端口 $PROD_PORT）"
(
  exec $ENGINE \
    --model $MODEL --host 127.0.0.1 --port $PROD_PORT \
    --ctx $PROD_CTX --kv $PROD_KV --park 0 --host-cache-budget 8 --spec $PROD_SPEC \
    --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
    --preload \
    > $LOGDIR/prod-restore.server.log 2>&1
) &
PROD_SPID=$!
for i in $(seq 1 90); do
  if curl -s http://127.0.0.1:$PROD_PORT/health 2>/dev/null | grep -q '"loaded":true'; then
    echo "  生产恢复 (${i}0s) PID=$PROD_SPID"
    break
  fi
  sleep 10
done
PROD_LOADED_SHA=$(grep libvulkan_radeon.so /proc/$PROD_SPID/maps 2>/dev/null | head -1 | awk '{print $6}' | xargs sha256sum 2>/dev/null | awk '{print $1}')
echo "  生产 SO sha: $PROD_LOADED_SHA"
echo "  预期:      $PROD_SHA"
if [ "$PROD_LOADED_SHA" = "$PROD_SHA" ]; then
  echo "  ✅ 生产正确加载 Mesa 26.2.4"
else
  echo "  ❌ 生产加载的不是 26.2.4！需要检查"
fi

END=$(date +%s)
echo ""
echo "========================================="
echo "BENCH 完成"
echo "总时长: $((END-START))s"
echo "生产健康: $(curl -s http://127.0.0.1:$PROD_PORT/health)"
echo "========================================="
ls -lh $LOGDIR/*.jsonl $LOGDIR/*.isa.log 2>/dev/null
