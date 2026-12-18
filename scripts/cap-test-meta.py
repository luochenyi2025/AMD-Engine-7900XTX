import json
import urllib.request

with urllib.request.urlopen("http://127.0.0.1:18796/v1/models", timeout=10) as r:
    d = json.load(r)
m = d["data"][0]["meta"]
print({k: m.get(k) for k in ["n_ctx", "kv", "spec_depth", "mmproj", "seqs"]})
