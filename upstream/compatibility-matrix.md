# Hardware Compatibility Matrix

> Only RX 7900 XTX (gfx1100) has been fully validated in this project.
> Conclusions from gfx1100 **must not be extrapolated** to other GPUs:
> Vulkan capabilities, shader performance, and VRAM capacity differ per
> architecture. "Untested" means exactly that — no data exists.

| GPU | Architecture | VRAM | Basic inference | xtx-sparse | MTP spec=2 | 256K ctx | Notes |
|---|---|---|---|---|---|---|---|
| RX 7900 XTX | gfx1100 (NAVI31) | 24GB | ✅ validated | ✅ validated | ✅ validated | ✅ validated (max prompt 262143) | This project's production host |
| RX 7900 XT | gfx1100 | 20GB | untested | untested | untested | untested | Same ISA family; 20GB VRAM likely changes ctx budget |
| RX 7800 XT | gfx1101 | 16GB | untested | untested | untested | untested | Different ISA revision; xtx-sparse support unverified |
| RX 9070 XT | RDNA4 (gfx1201) | 16GB | untested | untested | untested | untested | Different generation entirely |
| Radeon PRO W6800 | gfx1030 (RDNA2) | 32GB | untested | untested | untested | untested | RDNA2; cooperative matrix support differs |

## Validation scope of this project (what "validated" means)

- Stack: Ubuntu 26.04, kernel 7.0, Mesa 26.3.2 (manual SO swap),
  AMD-Engine `1b1182e` + MTP hnorm patch, `--features engine/xtx-sparse`
- Workloads: copy/long/full-context benchmarks, 262144 ctx load test,
  capability tests, greedy output consistency — see `docs/BENCHMARKS.md`
- Not validated: multi-GPU, other distros/kernels, other models,
  ROCm/HIP backend comparisons

If you test another GPU, please open an issue with: GPU model, Mesa
version, engine commit, and results — see `docs/REPRODUCE.md`.
