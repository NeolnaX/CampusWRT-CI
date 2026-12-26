#!/bin/bash
# SPDX-License-Identifier: MIT

set -euo pipefail

# Newer OpenWrt/ImmortalWrt trees provide core tools/rust (with native CONFIG_USE_RUST_PREBUILT=y)
# and include/rust-package.mk instead of feeds/packages/lang/rust. Guard against stale cached rustc
# binaries/symlinks and let tools/rust manage the pinned prebuilt toolchain cleanly.
if [ -f "$PWD/tools/rust/Makefile" ]; then
	if [ -e ./staging_dir/host/bin/rustc ] || [ -L ./staging_dir/host/bin/rustc ] || [ -e ./staging_dir/hostpkg/bin/rustc ] || [ -L ./staging_dir/hostpkg/bin/rustc ]; then
		if ! ./staging_dir/host/bin/rustc -vV >/dev/null 2>&1 || [ ! -f ./staging_dir/host/stamp/.rust_files ]; then
			echo "Cleaning stale host rustc before tools/rust build..."
			rm -f ./staging_dir/host/bin/rustc ./staging_dir/host/bin/cargo \
			      ./staging_dir/host/bin/rustdoc ./staging_dir/host/bin/rust-cc-wrapper \
			      ./staging_dir/host/bin/rust-cxx-wrapper \
			      ./staging_dir/hostpkg/bin/rustc ./staging_dir/hostpkg/bin/cargo \
			      ./staging_dir/hostpkg/bin/rustdoc \
			      ./staging_dir/host/stamp/.rust* \
			      ./staging_dir/hostpkg/stamp/.rust* \
			      ./staging_dir/host/stamp/.tools_compile_*
			rm -rf ./staging_dir/host/lib/librustc_driver*.so ./staging_dir/host/lib/rustlib \
			       ./staging_dir/hostpkg/lib/librustc_driver*.so ./staging_dir/hostpkg/lib/rustlib
		fi
	fi
	echo "Upstream tools/rust detected; using native OpenWrt prebuilt Rust toolchain."
	exit 0
fi

RUST_FEED="$PWD/feeds/packages/lang/rust"
RUST_MAKEFILE="$RUST_FEED/Makefile"
[ -f "$RUST_MAKEFILE" ] || exit 0

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPORT_DIR="${GITHUB_WORKSPACE:-$PWD}/build-reports"
mkdir -p "$REPORT_DIR"

RUST_TARGET=$(make --no-print-directory -s -f - TOPDIR="$PWD" ci-rust-target <<'MAKE'
include $(TOPDIR)/rules.mk
include $(TOPDIR)/feeds/packages/lang/rust/rust-values.mk
.PHONY: ci-rust-target
ci-rust-target:
	@printf '%s\n' '$(RUSTC_TARGET_ARCH)'
MAKE
)

RUSTUP_BIN=$(command -v rustup || true)
if [ -z "$RUSTUP_BIN" ]; then
	for candidate in "$HOME/.cargo/bin/rustup" /usr/bin/rustup; do
		if [ -x "$candidate" ]; then RUSTUP_BIN=$candidate; break; fi
	done
fi
if [ -z "$RUSTUP_BIN" ]; then
	echo "rustup not found; skipping prebuilt rust shortcut"
	exit 0
fi

PATH="$(dirname "$RUSTUP_BIN"):$PATH"
export PATH
RUST_TOOLCHAIN=$(rustup show active-toolchain | awk '{print $1}')
printf 'Rust toolchain: %s\nRust target: %s\n' "$RUST_TOOLCHAIN" "$RUST_TARGET" | tee "$REPORT_DIR/rust-toolchain.txt"

rustup target add --toolchain "$RUST_TOOLCHAIN" "$RUST_TARGET"
RUST_ROOT=$(rustup run "$RUST_TOOLCHAIN" rustc --print sysroot)
test -d "$RUST_ROOT/lib/rustlib/$RUST_TARGET/lib"
for tool in cargo rustc rustdoc; do
	test -x "$RUST_ROOT/bin/$tool"
done

{
	printf 'CI_RUST_ROOT:=%s\n' "$RUST_ROOT"
	cat "$SCRIPT_DIR/rust-prebuilt.mk"
} > "$RUST_FEED/ci-prebuilt.mk"

# shellcheck disable=SC2016
sed -i '/^include \.\/ci-prebuilt.mk$/d; /^$(eval $(call HostBuild))$/i include ./ci-prebuilt.mk' "$RUST_MAKEFILE"

if [ -d ./staging_dir/host/bin ]; then
	ln -sfn "$RUST_ROOT/bin/cargo" ./staging_dir/host/bin/cargo
	ln -sfn "$RUST_ROOT/bin/rustc" ./staging_dir/host/bin/rustc
	ln -sfn "$RUST_ROOT/bin/rustdoc" ./staging_dir/host/bin/rustdoc
fi

"$RUST_ROOT/bin/rustc" --version | tee -a "$REPORT_DIR/rust-toolchain.txt"
