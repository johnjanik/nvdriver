# FreeBSD driver for the RTX 5090 Laptop GPU: build plan

Plan FNV-PLAN-001 | Status: **accepted 2026-12-02** (all five decisions in §7, as recommended) | written 2026-12-01
This copy records the planning session. The maintained copy is `docs/BUILD_PLAN.md` in the private
`johnjanik/nvrs-freebsd` repository.
Implements: FNV-SPEC-001 rev 0.1 (engineering spec, kept in `nvrs-freebsd` under `docs/spec/`).
Companions: [upstream-inventory.md](upstream-inventory.md) (task BOOT-001),
[`tools/freebsd/hw-inventory.sh`](../../tools/freebsd/hw-inventory.sh) (task BOOT-002),
[`tools/freebsd/provenance_scan.py`](../../tools/freebsd/provenance_scan.py).

## 0. Summary

**Goal.** A clean-room Rust kernel driver (`nvrs.ko`) for FreeBSD 16-CURRENT on amd64 that runs the
GeForce RTX 5090 Laptop GPU. The first release (P0) is headless copy and compute while the Intel
iGPU keeps the display. CUDA under the Linuxulator, UVM and display are later, separate workstreams.

**What the inventory found** (details in §2):

1. Upstream nvdriver's GPU logic cannot be the base of a clean-room driver. 61% of its Rust lines,
   including the core GSP boot, RPC and transport modules, are marked as derived from decompiling
   NVIDIA's proprietary binaries (4,430 distinct decompiled functions cited).
2. A clean base exists. NVIDIA's open-gpu-kernel-modules is MIT-licensed per file and contains the
   complete CPU-side driver for Blackwell, including GB203-specific HAL entries.
3. GB20x boots its GSP through the FSP chain-of-trust (COT) protocol in NVIDIA's code. Upstream
   nvdriver has none of that protocol, so its Blackwell path is unusable as a reference even
   setting provenance aside.
4. The firmware inputs are identified: `gsp_ga10x.bin` (external, version-locked) plus the GB20x
   GSP-FMC image, hash and signature, which NVIDIA publishes as MIT-licensed bindata.
5. The Rust-in-kernel build approach carries over: FreeBSD's `kmod.mk` links prebuilt objects
   through `BLOB_OBJS` with `ld -r`.

**Recommended path: port, do not reverse-engineer.** Build a new tree whose GPU logic is a Rust
port of the parts of NVIDIA's MIT RM that P0 needs (FSP COT boot, GSP queues and RPCs, GMMU,
channels, copy and compute), behind a narrow FreeBSD C shim. Develop in VMs and on a sacrificial
GB20x card before touching the laptop.

**Next** (§9): the decisions were settled on 2026-12-02 and the `nvrs-freebsd` repository holds
the rules. You run the read-only inventory script on the laptop; then ADR-0002 (GSP profile)
and the M1 minimal Rust KLD.

## 1. Pinned inputs

| Input | Pin | Notes |
|---|---|---|
| Spec | FNV-SPEC-001 rev 0.1 | section numbers below refer to it |
| Upstream reference | nvdriver `c26fba0135705fd918edcaa8f2679468eb747fef` | read-only reference, see inventory |
| NVIDIA open source (inspected) | open-gpu-kernel-modules `620.73.04`, commit `a4b95f6a2db0bba10ccaccef79190a3c18dcf14a` | the release used for P0 is decision D3; current tags include 580.196.11, 595.112.13, 610.57.04, 615.78.08, 620.73.04 |
| FreeBSD (inspected) | `main` at `0a561698c01400eecae591cdaa7b72fa27fc4750`, `__FreeBSD_version` 1600032 | replaced by the laptop's `/usr/src` revision after BOOT-002 |
| Rust | 1.100.0, target `x86_64-unknown-none` | same pin as upstream; installs and runs in the cloud session |
| Target device | PCI `10de:2c18` or `10de:2c58` | both are named "GeForce RTX 5090 Laptop GPU" in NVIDIA's 580.178.04 `supported-gpus.json`. Public spec listings put this SKU on GB203; confirm with BOOT-002 and the first read-only probe (M3-1). |

## 2. Findings that change the spec's assumptions

**F1. Upstream driver logic is derived from the closed binaries.** 274 of 587 Rust files (201,610
lines, 61%) carry closed-binary markers, with 7,598 references to 4,430 decompiled functions.
The core GSP modules (`gsp_boot.rs`, `gsp_rpc.rs`, `gsp_transport.rs`, `gsp_sequencer.rs`,
`gsp_image.rs`, `chip_arch.rs`) and the kernel bring-up `gsp_bringup.rs` are all marked
(inventory §3.1). Upstream's `AGENTS.md` §1 makes
reverse engineering of the closed 580.178.04 binaries the mandatory first step for all driver
logic, so unmarked files are not presumed clean either.
*Consequence:* spec §2.1's "reuse the portable parts" becomes "reuse tooling and engineering
patterns; port GPU logic from NVIDIA's MIT source". Spec §13.3 anticipated this.

**F2. NVIDIA's open source covers the Blackwell CPU side under MIT.** `COPYING` states that files are
MIT unless noted otherwise. Upstream's own product matrix records NVIDIA's statement that Blackwell
requires the open kernel modules, so this code is the supported Linux driver for the target GPU.
The tree has GB202-family HAL files (`kern_fsp_gb202.c`, `kernel_gsp_gb202.c`) and 21 published
GB202 register headers (`src/common/inc/swref/published/blackwell/gb202/`).
*Consequence:* every P0 algorithm has a citable, licensed source. Ported files keep NVIDIA's
copyright and MIT notice. P0 needs no reverse engineering.

**F3. GB20x boots GSP through FSP chain of trust.** `kgspBootstrap_GH100` (bound for GB203)
calls `kfspSendBootCommands_HAL` whenever an FSP is present. The direct path that programs RISC-V
BCR registers from the CPU runs only when FSP is marked missing, which NVIDIA's code forces only
on emulation, fmodel and RTL simulation (`RmDisableFsp`), or when the `RmDisableCotCmd` registry
key turns off GSP-FMC boot through COT. Upstream implements only that direct path; it has no FSP
EMEM, COT or `FSP_BOOT_COMPLETE` code anywhere (inventory §3.2). Appendix A lists the sequence.
*Consequence:* M3 implements the FSP channel and COT handshake from NVIDIA's source. Upstream's
Blackwell code is excluded for provenance and because it models a pre-silicon path.

**F4. Firmware inputs.** Firmware family `GB20X` loads `gsp_ga10x.bin` (`nv-firmware.h`). The
production GSP-FMC archive for GB202, GB203, GB205, GB206 and GB207 is
`g_bindata_kgspGetBinArchiveGspRmFmcGfwProdSigned_GB202.c`, an MIT-headed generated file whose
labels include the image, hash and signature.
*Consequence:* a build-time tool extracts the FMC archive from the pinned tag. `gsp_ga10x.bin`
comes from an NVIDIA package of exactly the same release, is loaded with `firmware(9)` from
`/boot/firmware/`, and is never committed.

**F5. The init protocol changes between releases.** At 620.73.04, `kgspBootstrap_GH100` sends a
single GSP_INIT RPC ("system info in, static info out"), replacing the older SET_SYSTEM_INFO,
INIT_DONE and GET_STATIC_INFO sequence.
*Consequence:* one profile means one NVIDIA release for the source tag, the firmware and (in M6)
the Linux userspace (decision D3). P0 supports exactly one profile; mixing is refused at load.

**F6. FreeBSD build facts** (verified against `main`, `__FreeBSD_version` 1600032):
- `sys/conf/kmod.mk` links "prebuilt binary blobs" listed in `BLOB_OBJS`, and links amd64 modules
  with `ld -r`, so `nvrs.ko` is a relocatable object.
- `sys/amd64/amd64/elf_machdep.c` resolves `R_X86_64_NONE`, `64`, `PC32`, `PLT32` and `32S` in
  module code; the other types it handles (`GLOB_DAT`, `JMP_SLOT`, `RELATIVE`, `IRELATIVE`) are
  dynamic-link relocations. There is no GOT-relative support, so the Rust object must carry no GOT
  relocations, as upstream's gate already enforces.
- `sys/conf/kern.mk` builds amd64 kernel code with `-mcmodel=kernel -mno-red-zone -mno-mmx -mno-sse
  -msoft-float -fno-asynchronous-unwind-tables` (and `-mno-aes -mno-avx` under clang),
  `-ffreestanding -fwrapv -fstack-protector-strong`, and retpoline thunks when
  `MK_KERNEL_RETPOLINE` is enabled.
- `sys/kern/subr_firmware.c`: `firmware_get_flags()` falls back to raw files under `/boot/firmware/`.
- `sys/compat/linux/linux_ioctl.h` provides `linux_ioctl_register_handler()` for M6.

*Consequence:* M1 is ordinary engineering. Two points differ from upstream's Linux gate: the Rust
object must match the kernel's stack-protector and retpoline configuration, and the FreeBSD kernel
exports `memcpy`/`memset`, so calls to them are acceptable when they resolve to the kernel's copies.

**F7. Upstream tooling is reusable.** `tools/check_kernel_module.py`, the kernel-module gate tests,
the VFIO VM runner and the technique of compiling C probes against NVIDIA's open headers are
project-authored and contain no NVIDIA-derived material.
*Consequence:* adapt them for the KLD audit (M1-2), the GPU lab (E3) and layout fixtures.

## 3. Provenance policy for the FreeBSD tree

Rules adopted with D1 on 2026-12-02:

- **P1. GPU behavior** may come from (a) NVIDIA open-gpu-kernel-modules at the one pinned tag;
  (b) NVIDIA's other open publications (open-gpu-doc class and QMD headers, `supported-gpus.json`);
  (c) observations of our own driver on hardware we own; (d) for M6 only, black-box observation of
  userspace ioctl traffic, written up as interface specifications.
- **P2. OS integration** comes from FreeBSD source and manuals, and from drm-kmod/LinuxKPI for M8.
- **P3. Excluded:** NVIDIA proprietary binaries and anything derived from disassembling,
  decompiling or emulating them. That covers upstream's marked files, `analysis/`,
  `reports/*-rea/`, `*_vectors.rs` and Unicorn oracles, plus the internals of NVIDIA's closed
  FreeBSD driver.
- **P4. GPL code** (Linux nouveau, Nova) may be read to cross-check behavior. It is never copied or
  translated into the tree.
- **P5. Every ported unit** carries a provenance header: NVIDIA source path, tag, function names,
  and NVIDIA's copyright and MIT notice. Generated register constants record their header path.
- **P6. Upstream nvdriver files** are imported only after a per-file audit recorded in
  `docs/import-manifest.md` in `nvrs-freebsd` (commit, file, reviewer, evidence). Default for GPU logic: not imported.
- **P7. CI provenance lint** rejects `_nvNNNNNNrm` symbols, `REA` tags, upstream evidence markers
  and paths into excluded directories (implemented as `tools/provenance_lint.py` in `nvrs-freebsd`).
- **P8. Agent and contributor hygiene.** Implementation sessions for the FreeBSD tree are briefed
  with allowed sources only and do not open excluded material. For the record: the session that
  wrote this plan read upstream files for inventory purposes and wrote no driver code; it also
  wrote the `nvrs-freebsd` rules and tooling, which contain no GPU logic.
- **P9. Firmware is never committed.** Manifests record names, sizes, SHA-256 and the terms under
  which you obtained each file. The FMC archive is extracted at build time from the pinned tag.
- **P10. Legal review** happens before any public binary or package release (spec §13.3). This plan
  is engineering guidance, not legal advice.

Upstream's root `AGENTS.md` requires reverse engineering first for driver logic in this repository,
which contradicts P3. Per D2 the FreeBSD code lives in the separate `nvrs-freebsd` repository
with its own rules.

## 4. Architecture

The spec's layering (§4) stands. Changes are the crate split, the source of GPU logic and the
oracle strategy.

```text
nvrs/
  Cargo.toml, rust-toolchain.toml   # Rust 1.100.0 pinned
  third_party/nvidia/               # MANIFEST (tag, commit, file hashes) + extraction scripts; no vendored tree
  crates/
    nvrs-regs/      # register/field constants generated from swref/published/blackwell/gb202/*.h
    nvrs-fw/        # gsp_ga10x.bin ELF and FMC archive parsing and validation (pure, fuzzed)
    nvrs-gsp/       # FSP MCTP/NVDM/COT, WPR meta, LibOS args, radix3, GSP queues, RPC codecs (pure)
    nvrs-mmu/       # GB20x GMMU formats, VA allocator, PTE encoding (pure)
    nvrs-core/      # device state machine, generation-checked handles, clients, quotas, fences (pure)
    nvrs-platform/  # Mmio, Dma, Firmware, Clock, Sleep, Irq traits + test doubles
    nvrs-kernel/    # FreeBSD implementation of the traits and FFI exports (only crate with unsafe)
  sys/modules/nvrs/ # bsd.kmod.mk Makefile (Rust object via BLOB_OBJS), newbus, cdev, bus_dma, MSI-X, firmware(9)
  include/nvrs/     # nvrs_ioctl.h (native UAPI), nvrs_ffi.h (C/Rust boundary)
  userland/nvrsctl/ # Rust std, x86_64-unknown-freebsd
  tools/            # regs generator, FMC extractor, KLD audit, provenance lint
  tests/            # host tests, layout probes, VM scripts, hardware scripts
  docs/
```

Mapping to spec §4.2: `nvrs-hal` is split into `regs`, `fw`, `gsp` and `mmu`; `nvrs-freebsd-kpi`
stays inside `nvrs-kernel` until a second consumer exists; `nvrs-abi` starts at M4 (native UAPI)
and grows at M6.

Boundary rules (spec §4.1, unchanged): pure crates are `no_std` with `forbid(unsafe_code)`; the C
shim owns kernel macros, method tables and user copies; Rust never receives a user pointer; one GPU
ownership object per device.

**Oracles without proprietary code** (replacing upstream's Unicorn oracles):
- *Layout fixtures:* compile small C probes against the pinned NVIDIA headers on the host and
  compare `sizeof`, `offsetof` and encoded bytes in Rust tests.
- *Differential tests:* compile the corresponding NVIDIA MIT C functions for pure builders (COT
  payload, WPR metadata, radix3 tables, queue headers, RPC encoders) in a host harness with stubs,
  and compare byte-for-byte with the Rust port. Both sides are licensed source.
- *Hardware evidence:* our own driver on our own hardware, logged with the exact profile tuple.

## 5. Environments and safety

| Env | Setup | Used for |
|---|---|---|
| **E1** cloud session | Linux container with Rust 1.100.0, clang/lld 18 | host tests, fuzzing, generators, Rust object build and static ELF audit, docs |
| **E2** FreeBSD VM, no GPU | FreeBSD 16-CURRENT GENERIC (WITNESS, INVARIANTS) under QEMU/KVM with `edu` and `intel-iommu` devices | KLD build and load (M1); PCI/DMA/IRQ substrate against the QEMU `edu` device with and without IOMMU (M2) |
| **E3** GPU lab | a GB20x card passed through to a FreeBSD guest | M3 to M5; a panic costs a VM restart |
| **E4** the laptop | RTX 5090 Laptop GPU and Intel iGPU, FreeBSD 16-CURRENT | inventory now, read-only probe, final qualification |

E3 options (decision D4):
- **(a)** A Linux KVM/VFIO host with a desktop GB20x card, ideally GB203 (public listings put the
  desktop RTX 5080 and 5070 Ti on GB203; confirm on arrival). Upstream's VFIO runner is a starting
  point. Recommended.
- **(b)** bhyve passthrough of the laptop's own dGPU to a FreeBSD guest on the laptop. Viable only if
  BOOT-002 shows DMAR support and a usable reset (FLR) for the dGPU.
- **(c)** No lab: bare metal on the laptop under the rules below. Slowest and riskiest.

**Laptop rules (E4).** Upstream's `AGENTS.md` safety rules describe a different machine (geodd03);
these apply to the laptop:
1. Never autoload `nvrs` (no `loader.conf` or `kld_list` entry). Load it by hand from a visible console.
2. Before each session that loads `nvrs`: create a boot environment (`bectl create`), confirm crash
   dumps are configured (`dumpdev`), save your work.
3. The stock NVIDIA driver must not own the dGPU during tests: boot an environment where it is not
   loaded. Never force-unload a display driver.
4. The first contact with the GPU is read-only (M3-1). GSP boot on the laptop only with a build that
   already passed GSP-01 in E3.
5. Stock policy always: no clock, voltage, fan, power-limit, ReBAR, VBIOS or InfoROM writes.
6. If the dGPU stops responding, a full power-off is the reliable recovery.
7. No unattended or CI-driven deployment to the laptop (spec §14.3).

## 6. Milestones

| Milestone | Env | Exit gate (spec §14.2) |
|---|---|---|
| M0 Freeze, audit, decide | E1, E4 read-only | D1 to D5 settled; MANIFEST of pinned inputs |
| M1 Rust KLD substrate | E1, E2 | KLD-01, KLD-02 |
| M2 PCI, DMA, interrupt substrate | E2 | PCI-01, DMA-01 |
| M3 GB20x GSP bring-up | E3, then E4 subset | GSP-01, GSP-02 |
| M4 Memory, copy engine, native UAPI | E3 | VM-01, COPY-01 |
| M5 Headless compute and isolation (**P0 gate**) | E3, then E4 | COMPUTE-01, SEC-01, SEC-02 |
| M6 to M10 | see below | per spec |

### M0. Freeze, audit, decide
- **M0-1** Upstream inventory. *Done:* [upstream-inventory.md](upstream-inventory.md).
- **M0-2** *Done 2026-12-02:* provenance policy adopted (D1); code home is the private
  `johnjanik/nvrs-freebsd` repository (D2); MIT license (D5).
- **M0-3** Hardware target: run `tools/freebsd/hw-inventory.sh` on the laptop and write
  `docs/hardware/target.md` in `nvrs-freebsd` (device and subsystem IDs, BARs, MSI-X, FLR, DMAR, stock driver state, `/usr/src` revision, toolchain).
- **M0-4** ADR-0002 GSP profile: choose the release (D3); record tag and commit; firmware names and
  SHA-256 (`gsp_ga10x.bin`, FMC archive); the boot chain with function-level citations (Appendix A
  is the seed); the init RPC sequence for that release; the list of structures to port.
- **M0-5** Lab: option (a) chosen (D4). Confirm or buy the hardware; write the recovery
  procedure for E3 and E4.

### M1. Rust KLD substrate
- **M1-1** ADR-0001 kernel build: map `kern.mk` flags to `rustc` (code model, red zone, soft float,
  frame pointers, overflow checks, `panic=abort`); match the kernel's stack protector and retpoline
  settings; export list; relocation whitelist; `memcpy`/`memset` policy; the Rust panic handler
  calls a C function that invokes `panic(9)` with the message.
- **M1-2** KLD audit adapted from `tools/check_kernel_module.py`: relocation whitelist from
  `elf_machdep.c`, no SIMD/x87, no unwind sections, frames up to 1 KiB, undefined symbols limited
  to an approved KPI list, module metadata present.
- **M1-3** Minimal `nvrs.ko`: `MOD_LOAD`/`MOD_UNLOAD` calling Rust init and fini, a `dev.nvrs.version`
  sysctl, a `malloc(9)` wrapper with `M_NVRS` and fallible allocation, logging, monotonic time. No
  device attach.
- **M1-4** E2 automation: boot the VM, build, load and unload 100 times, collect `dmesg` and WITNESS output.
- **M1-5** CI on every push: host tests, clippy, fmt, provenance lint, Rust object audit; a VM job when feasible.

### M2. PCI, DMA and interrupt substrate
- **M2-1** Newbus driver attached under `vgapci(4)` with an opt-in BDF tunable and an exact ID
  allowlist from NVIDIA's `supported-gpus.json`. Never claims the boot display or companion
  functions (HDMI audio, USB).
- **M2-2** Staged attach that records each acquisition and unwinds in reverse; a fault-injection
  point per stage in debug builds.
- **M2-3** Bounds-checked MMIO capability type; BAR mapping; no MMIO in probe.
- **M2-4** `bus_dma` wrapper: tags from device constraints, coherent buffers, segment lists, sync
  phases, and quarantine instead of free when DMA quiescence cannot be proven.
- **M2-5** MSI-X or MSI with filter plus ithread; sources masked until ready; full drain on detach.
- **M2-6** A test-only binding of the same substrate to the QEMU `edu` device, exercising DMA and
  interrupts with and without IOMMU (`hw.dmar.enable=1`).
- **M2-7** 100 `devctl detach`/`attach` cycles with WITNESS clean.

### M3. GB20x GSP bring-up
- **M3-1** Read-only identity: attach maps BAR0, reads the boot ID registers and the FSP boot
  status, checks the exact profile tuple, publishes read-only sysctls, detaches. This is the first
  code to touch the real GPU.
- **M3-2** `nvrs-fw`: parse `gsp_ga10x.bin` (ELF sections, ucode descriptor, the chip family's
  signature section) and the FMC archive, with bounds checks and fuzzing.
- **M3-3** `nvrs-gsp` pure builders: WPR metadata, LibOS init arguments, radix3 tables for the
  GSP-RM image, FMC boot parameters, command and message queues, COT payload, MCTP/NVDM packets.
  Differential tests against NVIDIA's C.
- **M3-4** FSP channel: wait for FSP secure boot, EMEM send and receive with bounded monotonic
  deadlines, COT command and response handling.
- **M3-5** GSP start: target-mask release, lockdown release, FMC error decoding, RISC-V active
  check, status queue, init RPCs for the pinned release, strict handling of asynchronous events.
- **M3-6** Static information through `nvrsctl info` (VRAM size, GPU name, VBIOS version as GSP reports them).
- **M3-7** Orderly shutdown and unload: unload RPC, wait for halt, release DMA only after
  quiescence, quarantine on doubt.
- **M3-8** GSP-02 negative tests: missing or mismatched firmware, malformed queue replay (host),
  RPC timeout handling.
- Exit: GSP-01 (10 cold starts in E3) and GSP-02; then M3-1 and one boot and shutdown on the laptop under the E4 rules.

### M4. Memory, copy engine, native UAPI
- **M4-1** VRAM layout from GSP static information; reserved regions (WPR2, GSP heap, FRTS)
  excluded; a driver-owned allocator.
- **M4-2** Per-client GPU VA spaces (`nvrs-mmu`), page tables, TLB invalidation following NVIDIA's GB20x path.
- **M4-3** RM objects through GSP RPCs: client, device, subdevice, VA space, channel group,
  copy-engine channel (class from NVIDIA's headers), USERD, GPFIFO, doorbell. Before starting,
  enumerate from NVIDIA's code exactly which objects and RPCs a CE channel needs.
- **M4-4** Copy pushbuffers built in the kernel from validated parameters; semaphore fences;
  polling first, then non-stall interrupts.
- **M4-5** Native UAPI v0 on `/dev/nvrsctl` and `/dev/nvrsN`, root only: `GET_ABI`, `ENUM_GPU`,
  `GET_GPU_INFO`, `GET_HEALTH`, `ALLOC/FREE/MAP_BUFFER` (driver-owned buffers only), `COPY_SUBMIT`,
  `WAIT_FENCE`, `GET_EVENTS`; `nvrsctl list|info|health|copytest`.

### M5. Headless compute and isolation (P0 gate)
- **M5-1** Compute class object and launch descriptors (QMD) from NVIDIA's published class headers.
  One known sm_120 test kernel with recorded provenance and hash (built with NVIDIA's CUDA toolkit
  or Mesa's NAK; chosen at M5).
- **M5-2** MMU-fault and engine-error events from GSP: context teardown, device-lost reporting,
  structured fault records (spec §9.2).
- **M5-3** Multi-client isolation with DMAR enabled; quotas; close-versus-reset races.
- **M5-4** Laptop subset: Intel console unaffected across attach and detach; COPY-01 and COMPUTE-01 on the laptop.

### M6 to M10 (summary)
- **M6** Linux CUDA under the Linuxulator. Re-derive the RM ABI from NVIDIA's open headers. On GSP
  GPUs NVIDIA's RM forwards most controls to GSP-RM, so the CPU-side work is client and object
  bookkeeping, memory mapping and the locally handled controls; the routing flags in NVIDIA's
  generated export tables define that split. Userspace release equals the D3 profile.
- **M7** UVM: separate design against FreeBSD VM (spec §8.3).
- **M8** DRM/KMS through drm-kmod; long-term native graphics through the Nouveau/NVK UAPI (spec §11.1).
- **M9** Laptop qualification: hybrid offload, display routing, suspend and resume, power.
- **M10** More boards and Ports packaging.

## 7. Decisions

All five were accepted as recommended on 2026-12-02.

| ID | Question | Decision | Alternative not taken |
|---|---|---|---|
| **D1** | Provenance policy | §3 adopted as written. | Treating upstream's reverse-engineered code as importable (upstream's own meaning of clean-room): faster for some subsystems, but the result could not be presented as clean-room, and the GB20x boot would still have to be written from NVIDIA's source. |
| **D2** | Where the code lives | The private repository `johnjanik/nvrs-freebsd`, with its own `AGENTS.md` carrying §3 and the E4 rules; the nvdriver fork stays a read-only reference. | A `freebsd/` subtree in the public fork, which would need a scoped override of its root `AGENTS.md` and would sit beside every upstream merge. |
| **D3** | NVIDIA release profile (source tag, `gsp_ga10x.bin`, later Linux userspace) | Chosen after BOOT-002 and recorded in ADR-0002: the release of FreeBSD's `nvidia-driver` package if it supports this GPU (stock baseline plus matching userspace for M6), otherwise the newest 580-series tag (580.196.11 on 2026-12-01). | 620.73.04, the release inspected here, only if newer firmware is required. |
| **D4** | GPU lab | E3 option (a): a Linux KVM/VFIO host with a desktop GB20x card, ideally GB203. The hardware is still to be confirmed. | (b) passthrough of the laptop's own dGPU; (c) bare metal on the laptop under the E4 rules. |
| **D5** | License for new code | MIT, matching the NVIDIA sources being ported and upstream. NVIDIA-derived files keep NVIDIA's MIT notice. | BSD-2-Clause for new files. |

## 8. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| FSP rejects the COT payload (image, hash, signature, FRTS layout or release mismatch) | GPU stays unbooted; may need a power cycle | port exactly from the pinned tag; differential tests against NVIDIA's C; E3 before the laptop; FMC error decoding |
| Firmware and source releases drift apart | RPC layout mismatch, silent corruption | one profile; SHA-256 manifest; refuse unknown firmware |
| Hybrid-laptop power state (dGPU in D3cold, ACPI power resources, `hw.pci.do_power_nodriver`) | attach fails or the GPU is unreachable | BOOT-002 records the power settings; M2 handles the D0 transition; ACPI work stays in M9 |
| DMAR problems on the laptop or in QEMU | DMA faults; false isolation claims | non-identity mappings tested in E2 first; security claims only with DMAR on |
| Rust/kernel ABI mismatch (stack protector, retpoline, compiler-builtins symbols) | load failure or subtle crashes | M1 audit; match `kern.mk`; inspect machine code |
| P0 needs more RM objects than expected | schedule | enumerate objects and RPCs from NVIDIA's code before M4 |
| Contamination from excluded material (human or AI) | the clean-room claim fails | §3, separate repository, provenance lint, review of every ported unit |
| Upstream churn | wasted merges | pin; never track upstream `master` |
| The laptop is the only GPU | slow, risky iteration | E3 option (a) or (b) |

## 9. Next actions

1. *Done 2026-12-02:* D1 to D5 settled (§7); the private repository `johnjanik/nvrs-freebsd` was
   created with its `AGENTS.md` (§3 and the E4 rules), MIT license, the spec, this plan, the
   inventory script and a CI provenance lint. Further plan updates happen there.
2. **You:** on the laptop, as root: `sh tools/freebsd/hw-inventory.sh` (add `--nvidia-smi` only if the stock driver
   is loaded and healthy). Review the redacted output before sharing it; this fork is public. Also confirm whether the E3 lab hardware (D4) exists or
   has to be bought.
3. **After BOOT-002:** ADR-0002 for the chosen release (firmware manifest, boot chain with exact
   citations, init RPC sequence, structure list), then the `nvrs-regs` generator and `nvrs-fw`
   parser in E1.
4. **M1 spike:** build the Rust kernel object with FreeBSD flags and audit it in E1; build and load
   in E2 (your VM or a CI VM). Per P8, driver code is written in fresh sessions opened on
   `nvrs-freebsd`, which never load upstream's excluded material.

## Appendix A. GB20x boot chain in NVIDIA's open source

Read at open-gpu-kernel-modules tag 620.73.04 (commit `a4b95f6`). HAL bindings come from
`src/nvidia/generated/g_kernel_gsp_nvoc.c` and `g_kern_fsp_nvoc.c`, whose chip lists name GB203
explicitly or reach it through the Hopper-and-later branch. ADR-0002 must re-derive this for the
release chosen in D3.

1. **Wait for FSP.** `kfspWaitForSecureBoot_GB202` (GB202, GB203, GB205, GB206, GB207;
   `src/nvidia/src/kernel/gpu/fsp/arch/blackwell/kern_fsp_gb202.c`) polls
   `NV_THERM_I2CS_SCRATCH_FSP_BOOT_COMPLETE` for SUCCESS with a timeout of at least 5 s.
2. **Select images.** `gsp_ga10x.bin` for firmware family GB20X (`kernel-open/common/inc/nv-firmware.h`,
   `src/nvidia/arch/nvalloc/common/inc/nv-firmware-chip-family-select.h`). `kfspGetGspUcodeArchive`
   (`kern_fsp_gh100.c`) picks `kgspGetBinArchiveGspRmFmcGfwProdSigned_GB202` outside debug,
   confidential-compute and TDISP modes.
3. **Prepare boot structures.** `kgspPrepareForBootstrap_GH100`, `kgspAllocBootArgs_GH100`,
   `kgspPopulateWprMeta_GH100` and `kgspSetupGspFmcArgs_GH100`
   (`src/nvidia/src/kernel/gpu/gsp/arch/hopper/kernel_gsp_gh100.c`). `kfspPrepareBootCommands_GH100`
   fills `NVDM_PAYLOAD_COT` (`src/nvidia/inc/kernel/gpu/fsp/kern_fsp_cot_payload.h`): version, size,
   GSP-FMC sysmem offset, FRTS sysmem and vidmem regions, SHA-384 hash, public key, signature, and
   the GSP boot-arguments sysmem offset.
4. **Send COT.** `kfspSendBootCommands_GH100` sends `NVDM_TYPE_COT` through `kfspSendAndReadMessage`
   over the FSP EMEM channel with MCTP/NVDM framing (`mctp_format.h`, `nvdm_format.h`; packet code in
   `kern_fsp.c` and `kern_fsp_gh100.c`).
5. **Start GSP.** In `kgspBootstrap_GH100`: `kfspWaitForGspTargetMaskReleased_GH100`; wait for
   lockdown release or an FMC error; check `MAILBOX0`; write the ucode descriptor's `appVersion` to
   `NV_PFALCON_FALCON_OS`; confirm the RISC-V core is active.
6. **RM handshake.** `GspStatusQueueInit`, then `kgspSendInitRpcs` (at 620.73.04 a single GSP_INIT RPC).
7. **Not used on production GB20x:** `_kgspBootstrapGspFmc_GH100`, which programs the RISC-V BCR
   registers directly, runs only when FSP is marked missing (forced by `kfspInitRegistryOverrides`
   only for emulation, fmodel and RTL simulation) or when `PDB_PROP_KFSP_DISABLE_GSPFMC` is set by
   the `RmDisableCotCmd` registry key (`kern_fsp.c`). This is the only path upstream nvdriver implements.
8. **Reset and teardown:** `kgspResetHw_GB100` (the GB20x binding) and `kgspTeardown_GH100` plus
   the unload RPCs; specified in ADR-0002.
