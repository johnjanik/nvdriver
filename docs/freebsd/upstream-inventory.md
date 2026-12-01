# Upstream inventory for the FreeBSD port (BOOT-001)

Status: complete for the pinned commit below. Produced 2026-12-01 in a cloud session with a full git
checkout, which resolves the limitation recorded in FNV-SPEC-001 §1.2 (no checkout, no pinned HEAD).
Companion to [BUILD_PLAN.md](BUILD_PLAN.md).

## 1. Pinned commit

| Item | Value |
|---|---|
| Repository | `johnjanik/nvdriver` (fork of `QuixiAI/nvdriver`) |
| Commit | `c26fba0135705fd918edcaa8f2679468eb747fef` |
| Commit date | 2026-12-01 15:36:09 -0500 |
| Subject | Merge pull request #124 from LIghtJUNction/pr/edition-2024 |
| Equals | `origin/master` of the fork at inventory time |
| Reference driver | `REFERENCE_DRIVER_VERSION := 580.178.04` (`version.mk`); GSP-RM default ABI 620.x |
| Toolchain | `rust-toolchain.toml`: Rust 1.100.0, target `x86_64-unknown-none` (installs and runs in this container) |

Upstream merges very large changes several times a day (Waves 6 to 9 landed on 2026-12-01 alone).
The FreeBSD work references this commit only; it does not track upstream `master`.

## 2. Tree composition

| Top-level | Tracked files | Notes |
|---|---:|---|
| `reports/` | 5,271 | 413 MB of evidence, including per-subsystem reverse-engineering notes (`reports/*-rea/`) |
| `src/` | 603 | Rust: `nv_rs_abi`, `nv_rs_core`, `nv_rs_kernel`, tests |
| `tools/` | 511 | validation gate, Unicorn oracles, VM harness, generators |
| `analysis/` | 477 | "extracted reference material from the closed driver" (CLAUDE.md): `closed-driver-580/`, `acr-580/`, `gr-580/`, `lsf-580/`, `sec2-580/`, ... |
| `tests/` | 126 | C/Rust host fixtures, QEMU guest tests, kernel-module gate cases |
| `kernel-open/` | 67 | Linux C shim and companion modules |
| `abi/` | 20 | product matrix derived from NVIDIA's `supported-gpus.json`, ABI fixtures |
| `captures/golden/` | 3 | stock 620.73.04 ioctl transcripts and control tables |

Code size:

| Component | Files | Lines | Unsafe |
|---|---:|---:|---|
| `src/common/abi/src` (`nv_rs_abi`) | 1 | 786 | `#![forbid(unsafe_code)]`, `no_std` |
| `src/nvidia/src` (`nv_rs_core`) | 487 | 263,751 | `#![forbid(unsafe_code)]`, `no_std` |
| `src/nvidia/kernel` (`nv_rs_kernel`) | 86 | 55,004 | 2,152 `unsafe` tokens |
| `src/nvidia/tests` | 13 | 8,412 | test only |
| `kernel-open/nvidia` (C shim, `.c` + `.h`) | 52 | 7,954 | C |
| other `kernel-open/*` (drm, modeset, peermem, bridges) | 7 | 2,985 | C |

## 3. Provenance scan

Reproduce with `python3 -I tools/freebsd/provenance_scan.py`. A file counts as **marked** when it
contains a decompiled closed-driver symbol (`_nvNNNNNNrm`), the project's `REA` tag, a reference
to the closed binary or to emulating or decompiling it (`nv-kernel.o_binary`, `Unicorn`, `Ghidra`,
`decompil`, `disassembl`), or when it is a `*_vectors.rs` file of recorded outputs of the original
driver's instructions.

| Area | Files marked | Lines marked | Files unmarked | Lines unmarked | `_nvNNNNNNrm` refs |
|---|---:|---:|---:|---:|---:|
| `kernel-open/modeset_bridge/` | 1 | 96 | 1 | 163 | 0 |
| `kernel-open/nvidia-drm/` | 0 | 0 | 1 | 250 | 0 |
| `kernel-open/nvidia-modeset/` | 0 | 0 | 1 | 77 | 0 |
| `kernel-open/nvidia-peermem/` | 0 | 0 | 1 | 48 | 0 |
| `kernel-open/nvidia/` | 1 | 410 | 51 | 7,544 | 0 |
| `kernel-open/uvm_bridge/` | 1 | 1,729 | 1 | 622 | 1 |
| `src/common/abi/` | 0 | 0 | 1 | 786 | 0 |
| `src/nvidia/kernel/` | 21 | 30,980 | 68 | 24,327 | 353 |
| `src/nvidia/src/*.rs` | 7 | 7,919 | 14 | 5,127 | 318 |
| `src/nvidia/src/compute/` | 0 | 0 | 1 | 156 | 0 |
| `src/nvidia/src/controls/` | 0 | 0 | 1 | 184 | 0 |
| `src/nvidia/src/fifo/` | 12 | 3,407 | 13 | 3,118 | 117 |
| `src/nvidia/src/gpu/` | 153 | 93,445 | 152 | 58,349 | 3,758 |
| `src/nvidia/src/hardware/` | 0 | 0 | 1 | 2,637 | 0 |
| `src/nvidia/src/mmu/` | 35 | 18,133 | 33 | 12,043 | 159 |
| `src/nvidia/src/rmapi/` | 34 | 36,957 | 7 | 5,014 | 2,713 |
| `src/nvidia/src/uvm/` | 8 | 7,258 | 16 | 10,004 | 179 |
| `src/nvidia/tests/` | 4 | 3,511 | 9 | 4,901 | 0 |
| **Total** | **277** | **203,845** | **372** | **135,350** | **7,598** |

Rust only: 274 of 587 files are marked, holding 201,610 of 327,953 lines (61%). There are 73
recorded-vector files (40,758 lines). The code references 4,430 distinct decompiled closed-driver
functions. For comparison, the string `open-gpu-kernel-modules` appears 3 times and NVIDIA
open-source function names (`kgsp*`, `kfifo*`, `kflcn*`, ...) about 111 times.

Unmarked does not mean clean. Upstream's `AGENTS.md` §1 requires every RM control, MMU format,
FIFO sequence and firmware protocol to be derived from the closed 580.178.04 binaries first, so an
unmarked file can still be derived from that work. Importing any unmarked file needs the per-file
audit described in [BUILD_PLAN.md §3](BUILD_PLAN.md#3-provenance-policy-for-the-freebsd-tree).

### 3.1 Files on the Blackwell headless path

| File | Lines | `_nvNNNNNNrm` | `REA` | Marked |
|---|---:|---:|---:|---|
| `src/common/abi/src/lib.rs` | 786 | 0 | 0 | no |
| `src/nvidia/src/gpu/chip_arch.rs` | 502 | 22 | 0 | yes |
| `src/nvidia/src/gpu/gsp_boot.rs` | 2,290 | 71 | 1 | yes |
| `src/nvidia/src/gpu/gsp_image.rs` | 661 | 1 | 0 | yes |
| `src/nvidia/src/gpu/gsp_live.rs` | 242 | 0 | 0 | no |
| `src/nvidia/src/gpu/gsp_rpc.rs` | 1,961 | 67 | 0 | yes |
| `src/nvidia/src/gpu/gsp_sequencer.rs` | 391 | 11 | 0 | yes |
| `src/nvidia/src/gpu/gsp_transport.rs` | 2,166 | 11 | 1 | yes |
| `src/nvidia/src/gpu/gsp_ucode.rs` | 167 | 0 | 0 | no |
| `src/nvidia/src/gpu/falcon_boot.rs` | 248 | 0 | 0 | no |
| `src/nvidia/src/gpu/registers.rs` | 160 | 0 | 0 | no |
| `src/nvidia/src/uvm/mmu_v3.rs` | 392 | 0 | 0 | no |
| `src/nvidia/src/mmu/vram.rs` | 461 | 4 | 0 | yes |
| `src/nvidia/src/dma.rs` | 723 | 0 | 0 | no |
| `src/nvidia/src/system_memory.rs` | 585 | 0 | 0 | no |
| `src/nvidia/src/transport.rs` | 415 | 0 | 0 | no |
| `src/nvidia/src/events.rs` | 444 | 0 | 0 | no |
| `src/nvidia/kernel/pci.rs` | 845 | 1 | 0 | yes |
| `src/nvidia/kernel/dma.rs` | 346 | 0 | 0 | no |
| `src/nvidia/kernel/irq.rs` | 359 | 0 | 0 | no |
| `src/nvidia/kernel/firmware.rs` | 196 | 0 | 0 | no |
| `src/nvidia/kernel/gsp_bringup.rs` | 2,157 | 23 | 1 | yes |
| `src/nvidia/kernel/gsp_route.rs` | 1,191 | 0 | 0 | no |

The core GSP boot, RPC, transport, sequencer and image modules and the kernel bring-up
(`gsp_bringup.rs`) are marked. The unmarked GSP-adjacent files (`gsp_live.rs`, `gsp_ucode.rs`,
`kernel/gsp_route.rs`) still fall under the per-file audit rule above.

### 3.2 Upstream Blackwell status (upstream's own records)

- `docs/PARITY_AND_UNLOCKS.md`: Blackwell 2 (GB202, GB203, GB205, GB206, GB207, GB20B) is
  "wired and verified offline (untested on physical silicon)".
- `abi/hardware/product-matrix.json` lists two device IDs named "NVIDIA GeForce RTX 5090 Laptop
  GPU", `0x2C18` and `0x2C58`, both with `kernel_route: open_only`,
  `rust_implementation_status: not_implemented`, `rust_validation_status: not_tested`.
- The GH100/Blackwell boot in `gsp_boot.rs` programs the RISC-V BCR FMC address registers directly.
  No FSP EMEM queue or chain-of-trust (COT) message code exists in the tree (no `emem`, `cot` or
  `kfsp` matches). NVIDIA's open-source driver boots GB20x through FSP COT and uses the direct path
  only on pre-silicon targets (emulation, fmodel, RTL simulation) or when a registry key disables
  GSP-FMC boot through FSP; see
  [BUILD_PLAN.md appendix A](BUILD_PLAN.md#appendix-a-gb20x-boot-chain-in-nvidias-open-source).

## 4. OS boundary (what FreeBSD must replace)

The Rust kernel layer imports 224 C functions (`extern "C"` declarations), exposes 259
`#[no_mangle]` items, and the object link keeps 180 named exports (`-u nv_rs_*` in
`src/nvidia/Makefile`). The C shim is Linux-specific throughout:

| Linux shim file | Lines | Linux facility | FreeBSD replacement | When |
|---|---:|---|---|---|
| `pci_driver.c` | 410 | `pci_driver` probe/remove/shutdown, AER | newbus driver attached under `vgapci(4)`: probe/attach/detach/shutdown/suspend/resume | M2 |
| `pci_adapter.c` | 629 | config space, `ioremap`, `readl`/`writel`, bus master | `pci_read_config`, `bus_alloc_resource_any`, `bus_space_read_4`/`write_4`, `pci_enable_busmaster` | M2 |
| `dma_adapter.c` | 324 | coherent and streaming DMA | `bus_dma_tag_create`, `bus_dmamem_alloc`, `bus_dmamap_load`, `bus_dmamap_sync` | M2 |
| `irq_adapter.c` | 321 | `request_irq`, MSI-X | `pci_alloc_msix`/`pci_alloc_msi`, `bus_setup_intr` (filter + ithread) | M2 |
| `rom_fw_adapter.c`, `rom_acpi_adapter.c`, `rom_buffer.c` | 391 | `request_firmware`, ACPI `_ROM` | `firmware_get_flags(9)` with `/boot/firmware/`; `acpi(4)` later | M3, M9 |
| `nano_timer_adapter.c`, `clock_adapter.c`, `clock_store_adapter.c` | 171 | hrtimer, ktime | `callout(9)`, `sbinuptime()` | M2 |
| `thread_adapter.c`, `thread_state_adapter.c`, `scheduling_adapter.c`, `event_work_adapter.c` | 177 | kthread, workqueue, preempt state | `taskqueue(9)`, `kthread_add(9)`, sleepability checks | M2 |
| `registry_adapter.c`, `gpu_owner.c` | 811 | module params, device registry | loader tunables, `sysctl(9)`, softc | M1, M2 |
| `diagnostic.c` | 261 | `/dev/nvidia-rsctl` | `/dev/nvrsctl` native UAPI via `make_dev_s(9)` | M1, M4 |
| `hwmon_adapter.c` | 285 | hwmon sysfs | `dev.nvrs.N.*` sysctls | M5 |
| `rmapi_node.c` | 2,113 | `/dev/nvidia*` RM ioctl, mmap, poll | Linuxulator frontend (`linux_ioctl_register_handler`) | M6 |
| `uvm_node.c` | 636 | `/dev/nvidia-uvm` | Linuxulator frontend plus FreeBSD VM integration | M7 |
| `dmabuf_p2p.c` | 241 | dma-buf export, P2PDMA | drm-kmod LinuxKPI dma-buf; P2P deferred | M8 |
| `uvm_iface_exports.c`, `modeset_iface_exports.c` | 202 | `EXPORT_SYMBOL` for stock companion modules | not ported (spec: no MODVERSIONS bridges) | never |
| `ga10x_adapter.c` | 185 | GA10x split-RM hooks | not applicable to GB20x | never |

## 5. Build pipeline (transferable)

`src/nvidia/Makefile` invokes `rustc` directly (no cargo) for `x86_64-unknown-none` with
`-C code-model=kernel -C relocation-model=static -C no-redzone=yes -C panic=abort
-C overflow-checks=yes -C force-frame-pointers=yes`, builds `nv_rs_abi` and `nv_rs_core` as rlibs
and `nv_rs_kernel` as a fat-LTO staticlib, links with `ld -r --gc-sections` plus an explicit `-u`
export list, and strips `.eh_frame`, `.gcc_except_table` and bitcode sections.
`tools/check_kernel_module.py` then rejects GOT relocations, SIMD/x87 registers, unwind sections,
calls to `memcpy`/`memset`/`memmove`, red-zone use and stack frames over 1,024 bytes.

FreeBSD has a direct equivalent: `sys/conf/kmod.mk` accepts prebuilt objects through `BLOB_OBJS`
and links amd64 KLDs with `ld -r`. The pipeline and the gate script are project-authored tooling
with no NVIDIA-derived content, so they can be adapted (BUILD_PLAN.md task M1-2).

## 6. Licenses and notices

- `LICENSE`: MIT, Copyright (c) 2026 QuixiAI / Eric Hartford. Rust files carry no SPDX headers.
- `NOTICE.txt`: the reconstruction "includes data derived from the supplied NVIDIA 580.178.04
  package and interface definitions from its matching open-kernel source tag"; the C shim declares
  GPL licensing; the GA102/TU10x boot ucode images in `src/nvidia/src/gpu/ucode/` come from the
  MIT-licensed open-kernel source (`licenses/gsp-rm-boot-*-mit.txt`).
- C shim: `MODULE_LICENSE("Dual MIT/GPL")` in 5 modules, `"MIT"` in 1; 59 `SPDX-License-Identifier: MIT` headers.
- `abi/hardware/product-matrix.json` is derived from NVIDIA's `supported-gpus.json`
  (license in `licenses/supported-gpus.txt`).

Under the clean-room policy in BUILD_PLAN.md §3, none of the upstream driver logic is imported by
default; the MIT license would permit reuse, but provenance (how the code was derived) is the
deciding factor for a clean-room claim, and spec §13.3 requires legal review where it is uncertain.

## 7. Disposition for the FreeBSD tree

| Upstream path | Spec §2.1 proposal | Disposition under the clean-room policy |
|---|---|---|
| `src/nvidia/src/{gpu,mmu,fifo,rmapi,uvm}` | reuse selectively | Do not import. Port the needed logic from NVIDIA's MIT-licensed open-gpu-kernel-modules instead. |
| `src/nvidia/kernel/*` | refactor or replace | Replace. Read for engineering patterns only (lifecycle, FFI shape). |
| `src/common/abi` | reuse after audit | Not needed for P0. Re-derive the RM ABI for M6 from NVIDIA's open headers; audit before any reuse. |
| `kernel-open/*` | replace | Replace with the FreeBSD C shim. |
| `tools/check_kernel_module.py`, `tests/kernel-module-gate/` | n/a | Adapt into the FreeBSD KLD audit (project-authored, no NVIDIA content). |
| `tools/vm/run_vfio_guest.py` | rewrite OS harness | Reuse the design for a FreeBSD guest on a VFIO lab host. |
| `tools/oracle_gsp_620.py` approach | n/a | Reuse the technique: compile C probes against NVIDIA's open headers to get layout fixtures. |
| `analysis/`, `reports/*-rea/`, `captures/`, `*_vectors.rs`, Unicorn oracles | evidence | Exclude from the FreeBSD tree and from implementer context. |
| `abi/hardware/product-matrix.json` | n/a | Use NVIDIA's `supported-gpus.json` directly for the device allowlist. |
