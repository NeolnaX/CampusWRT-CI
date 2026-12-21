#!/bin/bash
# SPDX-License-Identifier: MIT
# CampusWRT-CI Custom Packages Fetcher (VIKINGYFY/OpenWRT-CI compatible)

set -euo pipefail

CI_ROOT="${GITHUB_WORKSPACE:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"

GIT_CLONE_RETRY() {
	local branch="$1"
	local url="$2"
	local dest="$3"
	local attempt
	for attempt in 1 2 3 4; do
		rm -rf "$dest"
		if git clone --depth=1 --single-branch --branch "$branch" "$url" "$dest"; then
			return 0
		fi
		echo "WARN: git clone failed for $url (attempt ${attempt}/4); retrying in $((attempt * 10))s..."
		sleep $((attempt * 10))
	done
	echo "ERROR: git clone failed after 4 attempts: $url" >&2
	return 1
}

UPDATE_PACKAGE() {
	local PKG_NAME=$1
	local PKG_REPO=$2
	local PKG_BRANCH=$3
	local PKG_SPECIAL=${4:-}
	local PKG_LIST=("$PKG_NAME" ${5:-})
	local REPO_NAME=${PKG_REPO#*/}
	local REPO_PATH="./package/$REPO_NAME"

	echo "=== Fetching $PKG_NAME ($PKG_REPO @ $PKG_BRANCH) ==="

	for NAME in "${PKG_LIST[@]}"; do
		local FOUND_DIRS
		# Match exact package directory names (avoid accidental substring deletion of unrelated feed packages)
		FOUND_DIRS=$(find ./feeds/luci/ ./feeds/packages/ -maxdepth 3 -type d -iname "$NAME" 2>/dev/null || true)
		if [ -n "$FOUND_DIRS" ]; then
			while IFS= read -r DIR; do
				[ -n "$DIR" ] && rm -rf "$DIR" && echo "Removed conflicting feed dir: $DIR"
			done <<< "$FOUND_DIRS"
		fi
	done
	# Prune any dangling feed symlinks left behind after removing conflicting feed directories
	find ./package/feeds -xtype l -delete 2>/dev/null || true

	GIT_CLONE_RETRY "$PKG_BRANCH" "https://github.com/$PKG_REPO.git" "$REPO_PATH"

	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		find "$REPO_PATH"/*/ -maxdepth 3 -type d -iname "*$PKG_NAME*" -prune -exec cp -rf {} ./package/ \;
		rm -rf "$REPO_PATH"
	fi
}

# 1. Core Anti-Detection Engine: UARF (NeolnaX/ua2f-rs: Rust NFQUEUE HTTP DFA + Aya eBPF TCX + DPI Desync)
UPDATE_PACKAGE "uarf" "NeolnaX/ua2f-rs" "main"

# 1b. Zero-Overhead Rust + Aya eBPF TCX QoS & Gaming Accelerator (NeolnaX/campus-qos)
UPDATE_PACKAGE "campus-qos" "NeolnaX/campus-qos" "main"

# 2. VIKINGYFY curated packages (homeproxy / sing-box / miniupnpd / luci-app-upnp)
UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "axonhub gecoosac miniupnpd sing-box luci-app-homeproxy luci-app-upnp luci-app-wolultra"

# 2b. Default LuCI Theme & Dashboard (MaoFan: luci-theme-maofan + luci-app-maofan + maofan-data + maofan-stun)
rm -rf ./package/luci-theme-vantage
UPDATE_PACKAGE "maofan" "huladabang/luci-theme-maofan" "main"

# 3. Open-source Campus Network Dialers (Ruijie 802.1X, MiniEAP, Dr.COM, AnLang ATClient)
UPDATE_PACKAGE "mentohust" "KyleRicardo/MentoHUST-OpenWrt-ipk" "master"
UPDATE_PACKAGE "minieap" "ysc3839/openwrt-minieap" "master"
UPDATE_PACKAGE "dogcom" "mchome/openwrt-dogcom" "master"
UPDATE_PACKAGE "atclient" "lyq1996/openwrt-atclient" "master"

# 4. Local Clean-Room CampusGuard & CampusAuth Packages (x86_64 & ARM shared)
echo "=== Installing local CampusGuard & CampusAuth packages ==="
rm -rf ./package/campusguard ./package/campusauth
cp -a "$CI_ROOT/Packages/campusguard" ./package/campusguard
cp -a "$CI_ROOT/Packages/campusauth" ./package/campusauth

# Optional private hook
if [ -f "$CI_ROOT/Scripts/PRIVATE.sh" ]; then
	# shellcheck source=/dev/null
	source "$CI_ROOT/Scripts/PRIVATE.sh"
fi
