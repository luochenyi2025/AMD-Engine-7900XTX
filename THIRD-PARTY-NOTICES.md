# Third-Party Notices

This repository references, vendors, or documents several third-party
components. Including them here does NOT transfer their copyrights to
this project, and does NOT relicense them under this project's MIT
License.

## 1. AMD-Engine / Crimson (inference engine, upstream)

- Upstream: https://github.com/Maggus407/Crimson — **MIT License**, © Maggus407
- Former URL: `AMD-Engine/AMD-Engine` (no longer resolves as of 2026-12-19)
- Vendored at: `engine-src/` — snapshot of upstream commit `1b1182e`
  (branch `fix/mtp-hnorm-fullwidth`), extracted via `git archive`.
- The snapshot retains upstream copyright and license files
  (`engine-src/LICENSE`, `engine-src/Cargo.toml` `license = "MIT"`).
- Local modifications relative to upstream v1 baseline (`33151a4`) are
  limited to the MTP hnorm fix and are recorded in
  `server/patches/v2-mtp-hnorm-fix-code.patch`.

## 2. Mesa (Vulkan driver: RADV / ACO compiler)

- Upstream: https://gitlab.freedesktop.org/mesa/mesa — **MIT License**
- This project documents upgrading the runtime `libvulkan_radeon.so`
  from Ubuntu's Mesa 26.2.4 (apt) to a locally built Mesa 26.3.2.
- **No Mesa binaries or source are distributed in this repository.**
  Users must build or obtain Mesa under its own license terms.

## 3. Rust toolchain and Cargo dependencies

- Rust toolchain (rustc/cargo 1.99.1 used for the production build) —
  dual MIT/Apache-2.0, © Rust Project Developers.
- All engine crates' dependencies are listed in `engine-src/Cargo.lock`
  and remain under their respective licenses.

## 4. glslang / SPIR-V tools

- glslang 16.2.0 (Ubuntu `glslang-tools`) — MIT License /
  Khronos-derived notices; © The Khronos Group.

## 5. Model weights and model assets (NOT covered by this repo's license)

- Qwen4-35B-A3B-UD-IQ4_XS GGUF (two shards) and mmproj-BF16 vision
  tower are **not included** in this repository.
- Model weights, architectures, and related assets are governed by
  their original model licenses. This project's MIT License applies
  only to the original materials of this repository (docs, scripts,
  configs, patches, reports).

## 6. Other referenced software

- `bench-endpoint` and engine tooling: part of upstream AMD-Engine (see §1).
- Ubuntu 26.04 system packages: under their respective licenses.
- SSH/SCP tooling used in operational scripts: standard tools under
  their own licenses; no redistribution in this repository.
