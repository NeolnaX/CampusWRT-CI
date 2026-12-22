#!/bin/bash
# SPDX-License-Identifier: MIT
# One-command local / build-laptop compiler mirroring .github/workflows/WRT-CORE.yml

set -euo pipefail

CI_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export GITHUB_WORKSPACE="$CI_ROOT"

WRT_CONFIG="${WRT_CONFIG:-X86}"
WRT_DIR="${WRT_DIR:-$HOME/campuswrt-build/wrt}"
WRT_REPO="${WRT_REPO:-https://github.com/VIKINGYFY/immortalwrt.git}"
WRT_BRANCH="${WRT_BRANCH:-owrt}"
export WRT_THEME="${WRT_THEME:-maofan}"
export WRT_NAME="${WRT_NAME:-CampusWRT}"
export WRT_SSID="${WRT_SSID:-CampusWRT}"
export WRT_WORD="${WRT_WORD:-12345678}"
export WRT_IP="${WRT_IP:-192.168.100.1}"
export WRT_MARK="${WRT_MARK:-CampusWRT}"
export WRT_DATE="${WRT_DATE:-$(TZ=UTC-8 date +"%y.%m.%d-%H.%M")}"
JOBS="${JOBS:-$(nproc)}"

echo "=== CampusWRT Local Build ==="
echo "Config : $WRT_CONFIG"
echo "Source : $WRT_REPO ($WRT_BRANCH)"
echo "Workdir: $WRT_DIR"
echo "Jobs   : $JOBS"

mkdir -p "$(dirname "$WRT_DIR")"
if [ ! -d "$WRT_DIR/.git" ]; then
	git clone --depth=1 --single-branch --branch "$WRT_BRANCH" "$WRT_REPO" "$WRT_DIR"
fi

cd "$WRT_DIR"

# Seed dl cache from existing OpenWrt builds if present (non-destructive hardlinks)
if [ -d "$HOME/build/ponwrt/dl" ] && [ ! -f "$WRT_DIR/.dl_seeded" ]; then
	mkdir -p ./dl
	cp -al "$HOME/build/ponwrt/dl/"* ./dl/ 2>/dev/null || true
	touch "$WRT_DIR/.dl_seeded"
fi

if [ ! -d ./feeds/packages ] || [ "${UPDATE_FEEDS:-0}" = "1" ]; then
	./scripts/feeds update -a
	./scripts/feeds install -a
fi

"$CI_ROOT/Scripts/Packages.sh"
"$CI_ROOT/Scripts/Handles.sh"
"$CI_ROOT/.github/scripts/prepare-i2c-tools.sh"

# Re-index newly added custom packages under ./package/
rm -f .config
export WRT_TARGET="$(grep -m 1 -oP '^CONFIG_TARGET_\K[^=_]+(?=\=y)' "$CI_ROOT/Config/$WRT_CONFIG.txt" || true)"
export WRT_WIFI="$(grep -oE 'WIFI-(YES|NO)$' <<< "${WRT_CONFIG^^}" || true)"
cat "$CI_ROOT/Config/$WRT_CONFIG.txt" "$CI_ROOT/Config/GENERAL.txt" > .config
"$CI_ROOT/Scripts/Settings.sh"
"$CI_ROOT/.github/scripts/prepare-build-host.sh"

make defconfig -j"$JOBS"

if [ "${DRY_RUN:-0}" = "1" ]; then
	echo "=== DRY_RUN=1 complete; .config verified ==="
	grep -E "CONFIG_PACKAGE_(campusguard|luci-app-campusguard|uarf|luci-app-uarf|campus-qos|luci-app-campus-qos|campus-mwan|luci-app-campus-mwan|esurfingclient|luci-theme-maofan|luci-app-maofan|maofan-data|maofan-stun|mentohust|dogcom|https-dns-proxy|kmod-sched-bpf|kmod-macvlan)=" .config || true
	exit 0
fi

"$CI_ROOT/.github/scripts/prepare-rust.sh"

echo "=== Downloading package sources ==="
make download -j"$JOBS"

echo "=== Compiling firmware ($WRT_CONFIG) ==="
mkdir -p "$CI_ROOT/build-reports"
if ! make -j"$JOBS"; then
	echo "Parallel make failed; retrying with -j1 V=s for diagnostics..."
	make -j1 V=s
fi

"$CI_ROOT/.github/scripts/collect-build-reports.sh"

OUT_DIR="$CI_ROOT/dist/$WRT_CONFIG"
mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/*

# Copy target images and manifests
find ./bin/targets/ -type f \( -name '*.img.gz' -o -name '*.img' -o -name '*.qcow2' -o -name '*.vmdk' -o -name '*.bin' -o -name '*.ubi' -o -name '*.itb' -o -name '*.fip' -o -name '*.trx' -o -name '*.tar' -o -name '*.manifest' \) -exec cp -f {} "$OUT_DIR/" \;

# Ensure qcow2 & vmdk are present for x86_64 VM builds
if [[ "${WRT_CONFIG^^}" == X86* ]]; then
	IMG_GZ=$(find "$OUT_DIR" -type f -name '*squashfs-combined-efi.img.gz' | head -n 1 || true)
	[ -n "$IMG_GZ" ] || IMG_GZ=$(find "$OUT_DIR" -type f -name '*squashfs-combined.img.gz' | head -n 1 || true)
	if [ -n "$IMG_GZ" ]; then
		TMP_RAW="$(mktemp "$OUT_DIR/.campuswrt-x86-raw.XXXXXX")"
		trap 'rm -f "$TMP_RAW"' EXIT
		gzip -dc "$IMG_GZ" > "$TMP_RAW"
		if ! find "$OUT_DIR" -type f -name '*.qcow2' | grep -q .; then
			qemu-img convert -f raw -O qcow2 -c "$TMP_RAW" "$OUT_DIR/campuswrt-x86-64-efi.qcow2"
		fi
		if ! find "$OUT_DIR" -type f -name '*.vmdk' | grep -q .; then
			qemu-img convert -f raw -O vmdk "$TMP_RAW" "$OUT_DIR/campuswrt-x86-64-efi.vmdk"
		fi
		rm -f "$TMP_RAW"
		trap - EXIT
	fi
fi

(cd "$OUT_DIR" && rm -f sha256sums.txt && sha256sum * > sha256sums.txt)
echo "=== BUILD COMPLETE: $OUT_DIR ==="
ls -lh "$OUT_DIR"
