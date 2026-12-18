import json
with open("/home/luochenyi/mesa2632-bench-logs/A1-2624-AHEAD0.jsonl") as f:
    for i, line in enumerate(f):
        obj = json.loads(line)
        t = obj.get("type", "?")
        if t in ("row", "end"):
            print(f"\n=== line {i} type={t} ===")
            print(json.dumps(obj, indent=2)[:2000])
