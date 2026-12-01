#!/bin/sh
# nvrs FreeBSD target inventory (FNV-SPEC-001 task BOOT-002). Read-only.
#
# Runs read-only queries (uname, sysctl, kenv whitelist, pciconf -l*, devinfo, kldstat, dmesg,
# pkg, boot environments, toolchain versions) and writes one file per query plus SUMMARY.txt
# into an output directory. Host names, serial numbers, UUIDs and MAC addresses are redacted,
# but review the output yourself before sharing it or committing it to a public repository.
#
# Never does any of these: load or unload kernel modules, write PCI config space, map BARs,
# open /dev/mem or /dev/nvidia* (unless --nvidia-smi is given), reset devices, change sysctls,
# or modify files outside the output directory.
#
# Usage (run as root for complete PCI and ACPI data; works partially as a normal user):
#   sh tools/freebsd/hw-inventory.sh [-o DIR] [--nvidia-smi] [--acpi]
#
#   -o DIR         output directory (default: ./nvrs-inventory-<UTC timestamp>)
#   --nvidia-smi   also run `nvidia-smi -q` (30 s timeout), only if the stock nvidia.ko is
#                  already loaded. Skip this if the stock driver has been misbehaving.
#   --acpi         also save `acpidump -dt` (root only; large) for the hybrid-graphics and
#                  power-management work in M9.

set -u

usage() {
	sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
}

OUT=""
WITH_SMI=0
WITH_ACPI=0
while [ $# -gt 0 ]; do
	case "$1" in
	-o)
		shift
		[ $# -gt 0 ] || { echo "-o needs a directory" >&2; exit 2; }
		OUT=$1
		;;
	--nvidia-smi) WITH_SMI=1 ;;
	--acpi) WITH_ACPI=1 ;;
	-h | --help) usage; exit 0 ;;
	*) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
	esac
	shift
done

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
[ -n "$OUT" ] || OUT="./nvrs-inventory-$STAMP"
if [ -e "$OUT" ] && [ -n "$(ls -A "$OUT" 2>/dev/null)" ]; then
	echo "refusing to write into non-empty $OUT" >&2
	exit 2
fi
mkdir -p "$OUT" || exit 1

if [ "$(uname -s)" != "FreeBSD" ]; then
	echo "warning: this is $(uname -s), not FreeBSD; most queries will report 'not available'" >&2
fi
if [ "$(id -u)" != "0" ]; then
	echo "note: not running as root; some PCI, dmesg and ACPI data may be missing" >&2
fi

# ---- redaction -------------------------------------------------------------------------------
sed_escape() { printf '%s' "$1" | sed -e 's/[]\/$*.^[]/\\&/g'; }
HOST_FQDN=$(hostname 2>/dev/null || true)
HOST_SHORT=${HOST_FQDN%%.*}
REDACT_HOST=""
# Only redact names long enough not to collide with ordinary words in the output.
if [ ${#HOST_FQDN} -ge 4 ]; then
	REDACT_HOST="s/$(sed_escape "$HOST_FQDN")/<hostname>/g"
fi
if [ ${#HOST_SHORT} -ge 6 ] && [ "$HOST_SHORT" != "$HOST_FQDN" ]; then
	REDACT_HOST="${REDACT_HOST:+$REDACT_HOST;}s/$(sed_escape "$HOST_SHORT")/<hostname>/g"
fi

redact() {
	sed -E \
		-e 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/<uuid>/g' \
		-e 's/([Ss]erial[ _-]?([Nn]umber|[Nn]um|[Nn]o)?|SERIAL|sernum|serial_number)([" ]*[:=][ "]*)[^ ",;)]+/\1\3<redacted>/g' \
		-e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<mac>/g' \
		-e 's#[A-Za-z0-9._-]+@[A-Za-z0-9._-]+:/#<user>@<host>:/#g' \
		-e "${REDACT_HOST:-s/^\$//}"
}

# ---- capture helpers -------------------------------------------------------------------------
# cap NAME CMD [ARGS...]: run one read-only command, store redacted output in $OUT/NAME.txt
cap() {
	name=$1
	shift
	{
		printf '# command: %s\n' "$*"
		if command -v "$1" >/dev/null 2>&1; then
			"$@" 2>&1
			printf '# exit status: %s\n' "$?"
		else
			printf '# not available: %s\n' "$1"
		fi
	} | redact >"$OUT/$name.txt"
}

# capsh NAME 'fixed shell text': same, for pipelines written in this script (no external input)
capsh() {
	name=$1
	{
		printf '# command: %s\n' "$2"
		sh -c "$2" 2>&1
		printf '# exit status: %s\n' "$?"
	} | redact >"$OUT/$name.txt"
}

echo "writing inventory to $OUT"

# ---- operating system and kernel ------------------------------------------------------------
capsh uname 'uname -s -r -v -m -p -i -K -U'
cap freebsd-version freebsd-version -kru
cap sysctl-system sysctl kern.ostype kern.osrelease kern.osrevision kern.osreldate kern.version \
	kern.bootfile kern.module_path hw.model hw.machine hw.machine_arch hw.ncpu hw.physmem \
	hw.realmem hw.pagesize
capsh kernel-config 'sysctl -n kern.conftxt'
capsh smbios 'kenv 2>/dev/null | grep -E "^smbios\.(system\.(maker|product|version|family|sku)|bios\.(vendor|version|reldate|revision)|planar\.(maker|product|version)|chassis\.(maker|type))="'
capsh loader-tunables 'kenv 2>/dev/null | grep -E "^(hw\.|hint\.(vgapci|nvidia|drm|i915|acpi_video)|kern\.vty|kern\.vt\.|compat\.linux|kernel=|kernelname=|module_path|vfs\.root)"'

# ---- PCI devices and GPUs -------------------------------------------------------------------
cap pciconf-lv pciconf -lv
cap pciconf-lb pciconf -lb
cap pciconf-lc pciconf -lc
cap pciconf-lB pciconf -lB
capsh display-devices 'pciconf -l | grep -E "class=0x03|vendor=0x10de"'
capsh devinfo-tree 'devinfo -rv'
capsh devinfo-resources 'devinfo -u'
capsh sysctl-pci 'sysctl hw.pci; sysctl -a 2>/dev/null | grep -E "^dev\.(vgapci|nvidia|nvidia-modeset|drm|drmn|i915|nvrs)\." | head -500'

# ---- IOMMU -----------------------------------------------------------------------------------
capsh iommu 'sysctl hw.dmar hw.iommu 2>&1; sysctl -a 2>/dev/null | grep -Ei "^(hw|dev)\.(dmar|iommu|amdiommu)" | head -200'

# ---- drivers, firmware, configuration -------------------------------------------------------
cap kldstat kldstat
cap kldstat-v kldstat -v
capsh module-files 'ls -l /boot/modules 2>&1; ls /boot/kernel 2>&1 | grep -Ei "nvidia|nvrs|drm|i915|linux|vgapci|dmar|iommu"'
capsh boot-firmware 'ls -lR /boot/firmware 2>&1 | head -300'
capsh loader-conf 'grep -HnEi "nvidia|nvrs|drm|i915|kld|hw\.|hint\.|linux|dmar|iommu|vt\." /boot/loader.conf /boot/loader.conf.local /boot/loader.conf.d/*.conf 2>&1'
capsh rc-conf 'sysrc -a 2>/dev/null | grep -Ei "kld_list|nvidia|nvrs|drm|linux|dumpdev|dumpdir|savecore"'
capsh dmesg-gpu 'dmesg 2>&1 | grep -Ei "nvidia|nvrs|vgapci|drm|i915|iommu|dmar|vga|efifb|vt\(|acpi_video" | head -400'
capsh dmesg-boot 'grep -Ei "nvidia|vgapci|drm|i915|iommu|dmar|vga|efifb|acpi_video|pcib[0-9]+:|pci[0-9]+:" /var/run/dmesg.boot 2>&1 | head -600'
capsh pkg-gpu 'pkg info 2>&1 | grep -Ei "nvidia|drm|gpu-firmware|rust|llvm|linux|cuda|libc6-shim|mesa|xorg-server|wayland"'
capsh pkg-nvidia-files 'for p in $(pkg query %n 2>/dev/null | grep -i nvidia); do echo "== $p"; pkg info -l "$p" 2>&1 | grep -Ei "\.ko$|gsp|firmware|nvidia-smi|libcuda|libnvidia-ml"; done'

# ---- recovery readiness ----------------------------------------------------------------------
capsh boot-environments 'bectl list 2>&1'
capsh crash-dumps 'sysrc -n dumpdev 2>&1; dumpon -l 2>&1; ls -l /var/crash 2>&1 | head -20'
capsh console 'sysctl kern.vty kern.console 2>&1; sysctl -a 2>/dev/null | grep -E "^kern\.vt\." | head -50'

# ---- build toolchain -------------------------------------------------------------------------
capsh toolchain 'cc --version 2>&1 | head -2; clang --version 2>&1 | head -2; ld.lld --version 2>&1 | head -1; rustc -Vv 2>&1; cargo -V 2>&1; rustup show 2>&1 | head -20; python3 --version 2>&1; git --version 2>&1'
capsh src-tree 'if [ -d /usr/src/.git ]; then git -C /usr/src rev-parse HEAD; git -C /usr/src log -1 --format="%ci %s"; git -C /usr/src status --short | head -20; else echo "/usr/src is not a git checkout"; fi; ls -l /usr/src/sys/conf/kmod.mk 2>&1; grep -m1 "define __FreeBSD_version" /usr/src/sys/sys/param.h 2>&1'

# ---- optional queries ------------------------------------------------------------------------
if [ "$WITH_SMI" -eq 1 ]; then
	if kldstat -q -n nvidia.ko 2>/dev/null && command -v nvidia-smi >/dev/null 2>&1; then
		capsh nvidia-smi 'timeout 30 nvidia-smi -q'
	else
		echo "# skipped: stock nvidia.ko not loaded or nvidia-smi not installed" >"$OUT/nvidia-smi.txt"
	fi
fi
if [ "$WITH_ACPI" -eq 1 ]; then
	if [ "$(id -u)" = "0" ] && command -v acpidump >/dev/null 2>&1; then
		acpidump -dt 2>&1 | redact >"$OUT/acpi-tables.dsl"
	else
		echo "# skipped: needs root and acpidump" >"$OUT/acpi-tables.dsl"
	fi
fi

# ---- summary ---------------------------------------------------------------------------------
# NVIDIA's 580.178.04 supported-gpus.json lists two device IDs for "GeForce RTX 5090 Laptop GPU".
{
	echo "nvrs target inventory summary ($STAMP)"
	echo
	echo "FreeBSD:   $(freebsd-version -kru 2>/dev/null | tr '\n' ' ')"
	echo "osreldate: $(sysctl -n kern.osreldate 2>/dev/null)  arch: $(sysctl -n hw.machine_arch 2>/dev/null)"
	echo "CPU:       $(sysctl -n hw.model 2>/dev/null)"
	echo
	echo "NVIDIA PCI functions (vendor 0x10de):"
	pciconf -l 2>/dev/null | grep 'vendor=0x10de' | sed 's/^/  /'
	for id in 0x2c18 0x2c58; do
		if pciconf -l 2>/dev/null | grep 'vendor=0x10de' | grep -q "device=$id"; then
			echo "  -> device $id matches an RTX 5090 Laptop GPU ID in NVIDIA's 580.178.04 list"
		fi
	done
	echo
	echo "Other display-class functions:"
	pciconf -l 2>/dev/null | grep 'class=0x03' | grep -v 'vendor=0x10de' | sed 's/^/  /'
	echo
	echo "NVIDIA device capabilities (look for FLR, MSI-X count, link speed/width):"
	pciconf -lc 2>/dev/null | awk '/^[^ \t]/ { p = ($0 ~ /vendor=0x10de/) } p { print "  " $0 }'
	echo
	echo "NVIDIA device BARs:"
	pciconf -lb 2>/dev/null | awk '/^[^ \t]/ { p = ($0 ~ /vendor=0x10de/) } p { print "  " $0 }'
	echo
	echo "Driver children of vgapci (who owns each GPU):"
	devinfo 2>/dev/null | grep -A2 -E 'vgapci[0-9]' | sed 's/^/  /'
	echo
	echo "GPU-related kernel modules loaded:"
	kldstat 2>/dev/null | grep -Ei 'nvidia|nvrs|drm|i915|linux' | sed 's/^/  /'
	echo
	DMAR_LINES=$(grep -ci dmar /var/run/dmesg.boot 2>/dev/null | head -n 1)
	echo "IOMMU: hw.dmar.enable=$(sysctl -n hw.dmar.enable 2>/dev/null || echo n/a)" \
		"dmar lines in dmesg.boot: ${DMAR_LINES:-n/a}"
	echo "PCI power for driverless devices: hw.pci.do_power_nodriver=$(sysctl -n hw.pci.do_power_nodriver 2>/dev/null || echo n/a)"
	echo "Crash dumps: dumpdev=$(sysrc -n dumpdev 2>/dev/null || echo n/a)"
	echo "Boot environments: $(bectl list 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')"
	echo "rustc: $(rustc -V 2>/dev/null || echo 'not installed')"
	echo "/usr/src: $(git -C /usr/src rev-parse --short HEAD 2>/dev/null || echo 'no git checkout')"
} 2>&1 | redact >"$OUT/SUMMARY.txt"

echo "done. Review $OUT (start with SUMMARY.txt) before sharing; redaction is best effort."
