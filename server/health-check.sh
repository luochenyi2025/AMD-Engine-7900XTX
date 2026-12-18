#!/bin/bash
if ! curl -s -o /dev/null --max-time 5 http://127.0.0.1:18796/health; then
  echo "$(date): AMD-Engine health FAILED → rolling back to llama.cpp" >> /home/luochenyi/AMD-Engine/rollback.log
  systemctl --user stop amd-engine.service 2>/dev/null
  systemctl --user start qwen4-a3b.service 2>/dev/null
fi
