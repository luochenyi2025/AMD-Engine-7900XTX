#!/bin/bash
LOGDIR=~/mesa2632-bench-logs
for f in A1-2624-AHEAD0-isa B1-2632-AHEAD0-isa; do
  echo "=== $f ISA (first 100 lines) ==="
  head -100 $LOGDIR/${f}.isa.log
  echo ""
  echo "=== $f header grep ==="
  grep -iE "spill|vgpr_cnt|sgpr_cnt|lds_size|lds_bytes|lds_usage|occupancy|max_threads|wave|workgroup|num_thread" $LOGDIR/${f}.isa.log | head -30 || echo "(no match)"
  echo ""
  echo "=== $f wmma count ==="
  grep -cE "v_wmma|v_mma" $LOGDIR/${f}.isa.log || echo 0
  echo "=== $f ds_load/ds_store count ==="
  grep -cE "ds_load|ds_store" $LOGDIR/${f}.isa.log || echo 0
  echo "=== $f flat_load/flat_store count ==="
  grep -cE "flat_load|flat_store" $LOGDIR/${f}.isa.log || echo 0
  echo "=== $f sha256 ==="
  sha256sum $LOGDIR/${f}.isa.log
  echo ""
done
echo "=== 全 ISA 行数 ==="
wc -l $LOGDIR/A1-2624-AHEAD0-isa.isa.log $LOGDIR/B1-2632-AHEAD0-isa.isa.log
