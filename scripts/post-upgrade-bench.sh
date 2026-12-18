cd ~/AMD-Engine
echo "=== Post-upgrade baseline ==="
./target/release/bench-endpoint --url http://127.0.0.1:18796 --prompts copy --n 256 --seeds 5 --no-warmup 2>&1 | tail -10
echo ""
echo "=== Post-upgrade long prompt ==="
./target/release/bench-endpoint --url http://127.0.0.1:18796 --prompts long --n 256 --seeds 1 --no-warmup --expect-prompt-tokens 19505 2>&1 | tail -10
