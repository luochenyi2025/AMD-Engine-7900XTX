#!/bin/bash
cd /home/luochenyi/AMD-Engine
echo "=== amd-engine --help ==="
./target/release/amd-engine --help 2>&1 | head -80
echo "=== render help ==="
./target/release/amd-engine render --help 2>&1 | head -40
echo "=== tokenize help ==="
./target/release/amd-engine tokenize --help 2>&1 | head -40
echo "=== context limit handling in server ==="
grep -rn "n_ctx\|context.*exceed\|prompt.*too long\|max_tokens\|prompt_n" crates/server/src --include="*.rs" | head -40
