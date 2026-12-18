#!/bin/bash
cd /home/luochenyi/AMD-Engine
echo "=== release binaries ==="
ls -1 target/release/ | head -30
echo "=== workloads README ==="
sed -n '1,120p' bench/workloads/README.md
echo "=== long250k size ==="
wc -c bench/workloads/long250k.txt
head -c 200 bench/workloads/long250k.txt; echo
