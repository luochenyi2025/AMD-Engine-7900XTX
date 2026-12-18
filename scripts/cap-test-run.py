#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从真实 bench JSONL 生成 perf-log.json，并运行吞吐计算脚本。"""
import json
import os
import statistics

SRC = "/home/luochenyi/mesa2632-bench-logs/p0-long.jsonl"
OUT = "/home/luochenyi/perf-log.json"

rows = []
with open(SRC, "r", encoding="utf-8") as f:
    for line in f:
        o = json.loads(line)
        if o.get("type") == "row":
            rows.append(o)

# 取中位一次 seed 作为代表样本（真实测量数据）
prompt_n = rows[0]["prompt_n"]
predicted_n = rows[0]["predicted_n"]
prompt_ms = statistics.median([r["timings"]["prompt_ms"] for r in rows])
decode_ms = statistics.median([r["timings"]["predicted_ms"] for r in rows])
decode_tokens = statistics.median([r["timings"]["predicted_n"] for r in rows])

perf = {
    "source": "p0-long.jsonl (Mesa 26.3.2, 19505-token prompt)",
    "prefill_tokens": prompt_n,
    "prefill_time": round(prompt_ms / 1000.0, 4),
    "decode_tokens": decode_tokens,
    "decode_time": round(decode_ms / 1000.0, 4),
}
with open(OUT, "w", encoding="utf-8") as f:
    json.dump(perf, f, ensure_ascii=False, indent=2)
print("已生成:", OUT)
print(json.dumps(perf, ensure_ascii=False))
print("真实 seeds:", len(rows), "decode tok/s 中位数:", round(statistics.median([r["tok_s"] for r in rows]), 2))
