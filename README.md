# omega-cpu-arm

Pure-Omega ARM64 CPU Optimizer Engine for NVIDIA Grace (DGX Spark 20-core), AWS Graviton4 (Neoverse V2), Apple Silicon (M3/M4 `a64macos`), and ARM64 handheld/mobile (Cortex-X4 / Cortex-A720).

Built exclusively in handwritten, seeded `.om` (OM-2) compiled by the pinned [`omega-mv`](https://github.com/drakestapleton/omega-mv) seeded compiler (`seed/out/omc`, zero C / zero `libc` / zero LLVM).

## Repository Layout

| Path | Description |
|---|---|
| `OMEGA_CORE.lock` | Pinned `omega-mv` commit (`5132074dcc8a4a55e7acaa06be9d9b8698ead402`) and seeded `omc` SHA-256 (`85b84c6de85083e4d9d2368015c1ddcab3d863aada922be0e63d774dddf23134`). |
| `om/arm_engine.om` | Pure seeded OM-2 ARM64 CPU optimizer engine (compiles for both AArch64 and `target x86linux`): 7 ARM64 silicon profiles, NEON/DOTPROD/I8MM/SVE2/AMX physical contract verifier with 12 fail-closed negative refusal controls, Grace 20-core (`10x Cortex-X925` + `10x Cortex-A725`) and mobile (`Cortex-X4`/`A720`) heterogeneous routing & work partitioning, L1/L2 cache-aware tile sizing, and deterministic kernel self-checks. |
| `om/target/` | Unified 24-field `TargetDesc` registry (`target_desc.om`), target-parameterized live-range register allocator + whole-program IPRA (`regalloc.om`), cost-guided declarative ISA pattern selector & encoders (`isel.om`), heterogeneous dispatch fabric (`fabric.om`), and the 20-core DGX Spark engine (`spark_20core.om`). |
| `om/adapters/` | Pure-Omega hardware accelerator adapter table, workload capability selector with strict refusals, provider router, sovereign verifier, and distillation gate (`lib.om`, `main.om`, `test.om`). |
| `om/directives/` | Composition directives (`om2.om`, `target-x86linux.om`). |
| `macos/gate-macos.sh` | Host verification gate for native Apple Silicon `target a64macos` Mach-O builds (requires macOS Apple Silicon host with `codesign`). |
| `docs/TARGET-DESC.md` | Unified `TargetDesc` 24-field architecture specification. |
| `gate.sh` | Fail-closed local/CI verification gate (auto-detects `x86_64` vs `aarch64`). |

## ARM64 Silicon Profiles (`om/arm_engine.om`)

| Profile | Microarchitecture | Vector / Matrix | L1D / L2 / Line | ABI |
|---|---|---|---|---|
| `ARM_PROF_GRACE_X925` | NVIDIA Grace 20-core Big (`10x Cortex-X925 @ 3.90 GHz`, 10-wide OOO) | NEON 128b, DOTPROD, I8MM, SVE2 (`16` preds), BF16, SHA, AES | 64 KiB / 2048 KiB / 64 B | Linux AArch64 |
| `ARM_PROF_GRACE_A725` | NVIDIA Grace 20-core Little (`10x Cortex-A725 @ 2.81 GHz`, 5-wide OOO) | NEON 128b, DOTPROD, I8MM, SVE2 (`16` preds), BF16, SHA, AES | 64 KiB / 512 KiB / 64 B | Linux AArch64 |
| `ARM_PROF_GRAVITON4_V2` | AWS Graviton4 (`96x Neoverse V2 @ 2.80 GHz`, 8-wide OOO) | NEON 128b, DOTPROD, I8MM, SVE2 (`16` preds), BF16, SHA, AES | 64 KiB / 2048 KiB / 64 B | Linux AArch64 |
| `ARM_PROF_APPLE_M3_M4` | Apple Silicon M3/M4 (10-wide OOO) | NEON 128b, DOTPROD, I8MM, AMX, BF16, SHA, AES (**no SVE2**) | 128 KiB / 4096 KiB / 128 B | `a64macos` |
| `ARM_PROF_MOBILE_X4` | ARM64 Handheld/Mobile Big (`Cortex-X4 @ 3.30 GHz`, 8-wide OOO) | NEON 128b, DOTPROD, I8MM, SVE2 (`16` preds), BF16, SHA, AES | 64 KiB / 1024 KiB / 64 B | Linux AArch64 |
| `ARM_PROF_MOBILE_A720` | ARM64 Handheld/Mobile Efficiency (`Cortex-A720 @ 2.40 GHz`, 5-wide OOO) | NEON 128b, DOTPROD, I8MM, BF16 (`0` SVE2 preds) | 64 KiB / 512 KiB / 64 B | Linux AArch64 |
| `ARM_PROF_NEON_ONLY` | ARMv8.0-A Baseline (2-wide in-order) | NEON 128b only (**no DOTPROD/I8MM/SVE2/AMX**) | 32 KiB / 256 KiB / 64 B | Linux AArch64 |

## Verification & Honest Verdict Table

Emulated passes are never reported as native silicon qualification.

| Target / Gate | Environment | Verdict | Notes |
|---|---|---|---|
| AArch64 Linux (`arm_engine.om`, `adapters/test.om`, `spark_20core.om`) | `x86_64` Linux CI (`qemu-aarch64-static`) | **`EMULATED`** | 2x bit-identical compilation, full execution & 12/12 negative contract refusal controls verified under `qemu-aarch64-static`. |
| AArch64 Linux (`arm_engine.om`, `adapters/test.om`, `spark_20core.om`) | Native AArch64 DGX Spark (`10x X925 + 10x A725`) | **`HOST_VERIFIED`** | Run `sh gate.sh` directly on DGX Spark AArch64 without emulation. |
| `target x86linux` (`arm_engine.om` cross-target parity) | `x86_64` Linux host | **`HOST_VERIFIED`** | 2x bit-identical compilation, native `x86_64` execution, stdout byte-for-byte identical to AArch64 build. |
| Apple Silicon `target a64macos` (`macos/gate-macos.sh`) | Linux host (`x86_64` or `aarch64`) | **`NOT_RUN`** | Requires native macOS Apple Silicon host with `codesign`; never inferred from Linux runs. |

## Usage

Requires a sibling `omega-mv` checkout containing the pinned `seed/out/omc` (or pass the path to `omc` explicitly):

```sh
sh gate.sh                                  # uses ../omega-mv/seed/out/omc
sh gate.sh /path/to/omega-mv/seed/out/omc   # explicit compiler path
```

On macOS Apple Silicon (for `target a64macos`):

```sh
sh macos/gate-macos.sh /path/to/omc-macos
```

## License

Apache-2.0 — see [LICENSE](LICENSE).
