#!/bin/bash
cd /home/luochenyi/AMD-Engine
echo "=== api.rs head ==="
sed -n '1,40p' crates/server/src/api.rs
echo "=== prepare.rs 280-400 ==="
sed -n '280,400p' crates/server/src/api/prepare.rs
echo "=== worker.rs 40-90 ==="
sed -n '40,90p' crates/server/src/worker.rs
