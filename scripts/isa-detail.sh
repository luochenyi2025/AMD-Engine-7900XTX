#!/bin/bash
LOGDIR=~/mesa2632-bench-logs
for f in A1-2624-AHEAD0-isa B1-2632-AHEAD0-isa; do
  echo "=== $f ==="
  # shaderstats 行：找 VGPR/SGPR/occupancy 分配
  grep -iE "shaderstats|spill|vgpr_cnt|sgpr_cnt|lds_size|workgroup_size|max_threads_per_block|num_threads|num_vgprs|num_sgprs|ldssize|lds|lds_usage" $LOGDIR/${f}.isa.log | sort -u | head -40
  echo "--- v_wmma 指令种类 top 10 ---"
  grep -oE "v_wmma_[a-z0-9_]+|v_mma_[a-z0-9_]+" $LOGDIR/${f}.isa.log | sort | uniq -c | sort -rn | head -10
  echo "--- ds_ 指令种类 ---"
  grep -oE "ds_[a-z0-9_]+" $LOGDIR/${f}.isa.log | sort | uniq -c | sort -rn | head -10
  echo "--- flat_ 指令种类 ---"
  grep -oE "flat_[a-z0-9_]+|global_[a-z0-9_]+|buffer_[a-z0-9_]+" $LOGDIR/${f}.isa.log | sort | uniq -c | sort -rn | head -10
  echo ""
done
echo "=== sha256 ==="
sha256sum $LOGDIR/A1-2624-AHEAD0-isa.isa.log $LOGDIR/B1-2632-AHEAD0-isa.isa.log
