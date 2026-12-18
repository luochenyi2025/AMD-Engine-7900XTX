cd ~/AMD-Engine
echo "=== bench-endpoint --help ==="
./target/release/bench-endpoint --help 2>&1 | head -60
echo ""
echo "=== server --help ==="
./target/release/amd-engine-server --help 2>&1 | head -60
echo ""
echo "=== src 里 bench/compute 相关 ==="
grep -rE "compute|micro.?bench|gemm.?bench" src/ --include="*.rs" -l 2>/dev/null | head -10
