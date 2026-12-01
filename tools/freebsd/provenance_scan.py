#!/usr/bin/env python3
"""Scan the upstream nvdriver tree for markers of closed-binary provenance.

Used by docs/freebsd/upstream-inventory.md (spec task BOOT-001). Read-only; stdlib only.

A file is "marked" when it contains at least one of:
  * a decompiled closed-driver function symbol (`_nvNNNNNNrm`),
  * the project's reverse-engineering tag (`REA` as a word),
  * a reference to the closed binary or to emulating/decompiling it
    (`nv-kernel.o_binary`, `Unicorn`, `Ghidra`, `decompil`, `disassembl`),
  * or it is a `*_vectors.rs` file (recorded outputs of the original driver's instructions).

Absence of markers does NOT establish clean provenance: upstream's AGENTS.md requires REA of the
closed binaries before any driver logic is written, so unmarked files still need a per-file audit
before anything is imported into the FreeBSD tree.

Usage:
  python3 -I tools/freebsd/provenance_scan.py [--root DIR] [--json OUT]
"""
import argparse
import collections
import json
import os
import re
import sys

MARKERS = {
    "closed_symbol": re.compile(r"_nv[0-9]{6}rm"),
    "rea_tag": re.compile(r"\bREA\b"),
    "closed_binary_ref": re.compile(r"nv-kernel\.o_binary|Unicorn|Ghidra|decompil|disassembl"),
}
SCAN_DIRS = ["src/common/abi/src", "src/nvidia/src", "src/nvidia/kernel", "src/nvidia/tests", "kernel-open"]
EXTS = (".rs", ".c", ".h")
# Files on the Blackwell headless (P0) path, reported individually.
P0_FILES = [
    "src/common/abi/src/lib.rs",
    "src/nvidia/src/gpu/chip_arch.rs",
    "src/nvidia/src/gpu/gsp_boot.rs",
    "src/nvidia/src/gpu/gsp_image.rs",
    "src/nvidia/src/gpu/gsp_live.rs",
    "src/nvidia/src/gpu/gsp_rpc.rs",
    "src/nvidia/src/gpu/gsp_sequencer.rs",
    "src/nvidia/src/gpu/gsp_transport.rs",
    "src/nvidia/src/gpu/gsp_ucode.rs",
    "src/nvidia/src/gpu/falcon_boot.rs",
    "src/nvidia/src/gpu/registers.rs",
    "src/nvidia/src/uvm/mmu_v3.rs",
    "src/nvidia/src/mmu/vram.rs",
    "src/nvidia/src/dma.rs",
    "src/nvidia/src/system_memory.rs",
    "src/nvidia/src/transport.rs",
    "src/nvidia/src/events.rs",
    "src/nvidia/kernel/pci.rs",
    "src/nvidia/kernel/dma.rs",
    "src/nvidia/kernel/irq.rs",
    "src/nvidia/kernel/firmware.rs",
    "src/nvidia/kernel/gsp_bringup.rs",
    "src/nvidia/kernel/gsp_route.rs",
]


def area_of(rel):
    parts = rel.split("/")
    if rel.startswith("src/nvidia/src/") and len(parts) > 4:
        return "/".join(parts[:4]) + "/"
    if rel.startswith("src/nvidia/src/"):
        return "src/nvidia/src/*.rs"
    if rel.startswith("kernel-open/"):
        return "/".join(parts[:2]) + "/"
    return "/".join(parts[:3]) + "/"


def scan(root):
    rows = []
    symbols = set()
    for base in SCAN_DIRS:
        top = os.path.join(root, base)
        for dirpath, dirnames, filenames in os.walk(top):
            dirnames.sort()
            for name in sorted(filenames):
                if not name.endswith(EXTS):
                    continue
                path = os.path.join(dirpath, name)
                rel = os.path.relpath(path, root).replace(os.sep, "/")
                with open(path, encoding="utf-8", errors="replace") as fh:
                    text = fh.read()
                counts = {k: len(rx.findall(text)) for k, rx in MARKERS.items()}
                symbols.update(MARKERS["closed_symbol"].findall(text))
                vectors = name.endswith("_vectors.rs")
                rows.append({
                    "path": rel,
                    "lines": text.count("\n"),
                    "vectors_file": vectors,
                    **counts,
                    "marked": vectors or any(counts.values()),
                })
    return rows, symbols


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")))
    ap.add_argument("--json", help="write per-file results to this path")
    args = ap.parse_args()

    rows, symbols = scan(args.root)
    if args.json:
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump({"rows": rows, "distinct_closed_symbols": len(symbols)}, fh, indent=1)

    agg = collections.defaultdict(collections.Counter)
    for r in rows:
        a = agg[area_of(r["path"])]
        k = "m" if r["marked"] else "u"
        a[k + "f"] += 1
        a[k + "l"] += r["lines"]
        a["sym"] += r["closed_symbol"]

    print("| Area | Files marked | Lines marked | Files unmarked | Lines unmarked | `_nvNNNNNNrm` refs |")
    print("|---|---:|---:|---:|---:|---:|")
    tot = collections.Counter()
    for area in sorted(agg):
        a = agg[area]
        tot.update(a)
        print(f"| `{area}` | {a['mf']} | {a['ml']:,} | {a['uf']} | {a['ul']:,} | {a['sym']:,} |")
    print(f"| **Total** | **{tot['mf']}** | **{tot['ml']:,}** | **{tot['uf']}** | **{tot['ul']:,}** | **{tot['sym']:,}** |")
    rs = [r for r in rows if r["path"].endswith(".rs")]
    rs_m = [r for r in rs if r["marked"]]
    vec = [r for r in rows if r["vectors_file"]]
    print()
    print(f"Rust files: {len(rs)} ({sum(r['lines'] for r in rs):,} lines); marked: {len(rs_m)} "
          f"({sum(r['lines'] for r in rs_m):,} lines, "
          f"{100.0 * sum(r['lines'] for r in rs_m) / max(1, sum(r['lines'] for r in rs)):.0f}% of Rust lines)")
    print(f"Recorded-vector files (*_vectors.rs): {len(vec)} ({sum(r['lines'] for r in vec):,} lines)")
    print(f"Distinct closed-driver symbols referenced: {len(symbols):,}")
    print()
    print("| P0-path file | Lines | `_nvNNNNNNrm` | `REA` | Marked |")
    print("|---|---:|---:|---:|---|")
    by_path = {r["path"]: r for r in rows}
    for p in P0_FILES:
        r = by_path.get(p)
        if r is None:
            print(f"| `{p}` | missing | | | |")
            continue
        print(f"| `{p}` | {r['lines']:,} | {r['closed_symbol']} | {r['rea_tag']} | {'yes' if r['marked'] else 'no'} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
