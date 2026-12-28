#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Build and cryptographically verify the pure-source Broadcom BCM685xx companion
# artifacts pinned to crysister/bcm685xx-* upstream commits:
#   1. bcm685xx-uboot           -> openonu-bcmbca-generic-tianyi_tewa_1108v-u-boot.bin
#   2. bcm685xx-factory         -> bcm685xx-factory-aarch64-static & bcm685xx-factory-x86_64-linux
#   3. bcm685xx-migration-tools -> bcm685xx-migration-tools-aarch64-static
#
# Usage:
#   ./scripts/build-bcm685xx-companions.sh [--mode all|rust|uboot] [--out DIR] [--workdir DIR] [--cross-compile PREFIX]

set -euo pipefail

UBOOT_REPO="https://github.com/crysister/bcm685xx-uboot.git"
UBOOT_REV="dde8764251af4e2dd843e82186416df6402ab51f"

FACTORY_REPO="https://github.com/crysister/bcm685xx-factory.git"
FACTORY_REV="f0364b2feb73e373175ede373e04d78901ed31ed"

MIGRATION_REPO="https://github.com/crysister/bcm685xx-migration-tools.git"
MIGRATION_REV="8831b18c3b45ea6098a43fc9613c5f17214d11d1"

MODE="all"
OUT_DIR="$(pwd)/bcm685xx-companions-out"
WORK_DIR="${TMPDIR:-/tmp}/bcm685xx-companions-work"
CROSS_COMPILE_PREFIX="${CROSS_COMPILE:-}"

while [ "$#" -gt 0 ]; do
	case "$1" in
	--mode) MODE="$2"; shift 2 ;;
	--out) OUT_DIR="$2"; shift 2 ;;
	--workdir) WORK_DIR="$2"; shift 2 ;;
	--cross-compile) CROSS_COMPILE_PREFIX="$2"; shift 2 ;;
	-h|--help)
		sed -n '2,12p' "$0"
		exit 0
		;;
	*)
		echo "Unknown argument: $1" >&2
		exit 1
		;;
	esac
done

mkdir -p "$OUT_DIR" "$WORK_DIR"

fetch_pinned() {
	local name="$1" url="$2" rev="$3" dest="$4"
	if [ -d "$dest/.git" ] && [ "$(git -C "$dest" rev-parse HEAD 2>/dev/null || true)" = "$rev" ]; then
		echo "[cache] $name already at $rev"
		return 0
	fi
	rm -rf "$dest"
	mkdir -p "$dest"
	echo "[fetch] $name @ $rev"
	git -C "$dest" init -q
	git -C "$dest" remote add origin "$url"
	git -C "$dest" fetch -q --depth=1 origin "$rev"
	git -C "$dest" checkout -q FETCH_HEAD
	test "$(git -C "$dest" rev-parse HEAD)" = "$rev"
}

build_rust_tools() {
	if ! command -v cargo >/dev/null 2>&1; then
		echo "ERROR: cargo not found in PATH" >&2
		exit 1
	fi
	if command -v rustup >/dev/null 2>&1; then
		rustup target add aarch64-unknown-linux-musl
	fi

	# 1. bcm685xx-factory (host unit tests + x86_64 host binary + static ARM64 router binary)
	fetch_pinned "bcm685xx-factory" "$FACTORY_REPO" "$FACTORY_REV" "$WORK_DIR/bcm685xx-factory"
	(
		cd "$WORK_DIR/bcm685xx-factory"
		echo "=== Testing bcm685xx-factory ==="
		cargo test --locked
		echo "=== Building bcm685xx-factory (x86_64 host) ==="
		cargo build --release --locked
		echo "=== Building bcm685xx-factory (aarch64-unknown-linux-musl static) ==="
		cargo build --release --locked --target aarch64-unknown-linux-musl
	)
	cp -vf "$WORK_DIR/bcm685xx-factory/target/release/bcm685xx-factory" \
		"$OUT_DIR/bcm685xx-factory-x86_64-linux"
	cp -vf "$WORK_DIR/bcm685xx-factory/target/aarch64-unknown-linux-musl/release/bcm685xx-factory" \
		"$OUT_DIR/bcm685xx-factory-aarch64-static"
	chmod 0755 "$OUT_DIR/bcm685xx-factory-x86_64-linux" "$OUT_DIR/bcm685xx-factory-aarch64-static"

	# 2. bcm685xx-migration-tools (host unit tests + static ARM64 router binary)
	fetch_pinned "bcm685xx-migration-tools" "$MIGRATION_REPO" "$MIGRATION_REV" "$WORK_DIR/bcm685xx-migration-tools"
	(
		cd "$WORK_DIR/bcm685xx-migration-tools"
		echo "=== Testing bcm685xx-migration-tools ==="
		cargo test --locked
		echo "=== Building bcm685xx-migration-tools (aarch64-unknown-linux-musl static) ==="
		cargo build --release --locked --target aarch64-unknown-linux-musl
	)
	cp -vf "$WORK_DIR/bcm685xx-migration-tools/target/aarch64-unknown-linux-musl/release/bcm685xx-migration-tools" \
		"$OUT_DIR/bcm685xx-migration-tools-aarch64-static"
	chmod 0755 "$OUT_DIR/bcm685xx-migration-tools-aarch64-static"

	# Verify ELF architecture and static linkage for router binaries
	for bin in "$OUT_DIR/bcm685xx-factory-aarch64-static" "$OUT_DIR/bcm685xx-migration-tools-aarch64-static"; do
		info="$(file "$bin")"
		echo "[verify] $info"
		echo "$info" | grep -qi "ARM aarch64"
		echo "$info" | grep -qi "statically linked\|static-pie linked"
	done
	info="$(file "$OUT_DIR/bcm685xx-factory-x86_64-linux")"
	echo "[verify] $info"
	echo "$info" | grep -qi "x86-64"
}

detect_cross_compile() {
	if [ -n "$CROSS_COMPILE_PREFIX" ]; then
		echo "$CROSS_COMPILE_PREFIX"
		return 0
	fi
	# Prefer OpenWrt's built aarch64 toolchain if present in current tree
	local tc
	tc="$(find staging_dir -maxdepth 4 -type f -name 'aarch64-openwrt-linux-gcc' 2>/dev/null | head -n 1 || true)"
	if [ -n "$tc" ]; then
		echo "${tc%gcc}"
		return 0
	fi
	if command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
		echo "aarch64-linux-gnu-"
		return 0
	fi
	echo "ERROR: No AArch64 cross-compiler found (pass --cross-compile or install gcc-aarch64-linux-gnu)" >&2
	exit 1
}

build_uboot() {
	local cc
	cc="$(detect_cross_compile)"
	echo "=== Building bcm685xx-uboot (tewa_1108v_defconfig) with CROSS_COMPILE=$cc ==="
	fetch_pinned "bcm685xx-uboot" "$UBOOT_REPO" "$UBOOT_REV" "$WORK_DIR/bcm685xx-uboot"

	local build_dir="$WORK_DIR/bcm685xx-uboot/build-tewa1108v"
	rm -rf "$build_dir"
	(
		cd "$WORK_DIR/bcm685xx-uboot"
		# Avoid OpenWrt staging_dir host-lib interference while keeping toolchain PATH
		make O="$build_dir" ARCH=arm CROSS_COMPILE="$cc" tewa_1108v_defconfig
		make O="$build_dir" ARCH=arm CROSS_COMPILE="$cc" -j"$(nproc)" u-boot.bin
	)

	local uboot_out="$OUT_DIR/openonu-bcmbca-generic-tianyi_tewa_1108v-u-boot.bin"
	cp -vf "$build_dir/u-boot.bin" "$uboot_out"

	# Validate against the exact bcm685xx-migration-tools safety rules!
	python3 - "$uboot_out" <<'PY'
import os, struct, sys

path = sys.argv[1]
data = open(path, "rb").read()
sz = len(data)
assert 64 * 1024 <= sz <= 1200000, f"u-boot.bin size out of bounds (64 KiB..1.2 MiB): {sz} bytes"

insn0 = struct.unpack("<I", data[:4])[0]
assert (insn0 & 0xfc000000) == 0x14000000, f"u-boot.bin entry is not ARM64 unconditional B: 0x{insn0:08x}"
assert b"U-Boot " in data, "u-boot.bin missing 'U-Boot ' banner"

# Scan for embedded FDT matching brcm,bcm96856 / brcm,bcm6856
found_fdt = False
off = 0
while off + 40 <= sz:
    idx = data.find(b"\xd0\x0d\xfe\xed", off)
    if idx < 0:
        break
    totalsize, off_s, off_str, _, ver, _, _, sz_str, sz_s = struct.unpack(">9I", data[idx+4:idx+40])
    if ver == 17 and 40 <= totalsize <= sz - idx and off_s + sz_s <= totalsize and off_str + sz_str <= totalsize:
        blob = data[idx:idx+totalsize]
        if b"brcm,bcm96856" in blob and b"brcm,bcm6856" in blob:
            found_fdt = True
            break
    off = idx + 4

assert found_fdt, "u-boot.bin missing embedded FDT matching brcm,bcm96856 / brcm,bcm6856"
print(f"[OK] Verified {os.path.basename(path)}: {sz} bytes, entry=0x{insn0:08x}, banner+FDT valid")
PY
}

case "$MODE" in
rust)
	build_rust_tools
	;;
uboot)
	build_uboot
	;;
all)
	build_rust_tools
	build_uboot
	;;
*)
	echo "ERROR: invalid --mode '$MODE' (expected all, rust, or uboot)" >&2
	exit 1
	;;
esac

ls -lh "$OUT_DIR"
