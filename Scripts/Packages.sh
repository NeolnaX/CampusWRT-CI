#!/bin/bash
# SPDX-License-Identifier: MIT
# CampusWRT-CI Custom Packages Fetcher (VIKINGYFY/OpenWRT-CI compatible)

set -euo pipefail

CI_ROOT="${GITHUB_WORKSPACE:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
DEPS_LOCK="$CI_ROOT/Scripts/deps.lock"

# Pre-load optional PKG_COMMIT_<NAME>=<sha> overrides from PRIVATE.sh before fetching packages.
if [ -f "$CI_ROOT/Scripts/PRIVATE.sh" ]; then
	while IFS= read -r line; do
		case "$line" in
			PKG_COMMIT_*=*|"export PKG_COMMIT_"*=*)
				line="${line#export }"
				key="${line%%=*}"
				val="${line#*=}"
				val="${val%%#*}"
				val="$(printf '%s' "$val" | tr -d '[:space:]"'\''')"
				if [[ "$key" =~ ^PKG_COMMIT_[A-Za-z0-9_]+$ ]] && [[ "$val" =~ ^[0-9a-fA-F]{40}$ ]]; then
					printf -v "$key" '%s' "$val"
				fi
				;;
		esac
	done < "$CI_ROOT/Scripts/PRIVATE.sh"
fi

LOOKUP_LOCK_COMMIT() {
	local target_repo="$1"
	local target_branch="$2"
	local r b s
	[ -f "$DEPS_LOCK" ] || return 0
	while read -r r b s _; do
		[[ -z "${r:-}" || "$r" == \#* ]] && continue
		if [ "$r" = "$target_repo" ] && [ "$b" = "$target_branch" ]; then
			printf '%s' "$s"
			return 0
		fi
	done < "$DEPS_LOCK"
}

GIT_CLONE_RETRY() {
	local branch="$1"
	local url="$2"
	local dest="$3"
	local commit="${4:-}"
	local attempt
	for attempt in 1 2 3 4; do
		rm -rf "$dest"
		if [ -n "$commit" ]; then
			# Prefer shallow single-commit fetch (GitHub supports fetch-by-SHA) to avoid
			# pulling multi-hundred-MB history/docs assets on repos like ESurfingClient-CVersion.
			if mkdir -p "$dest" && \
			   git -C "$dest" init -q && \
			   git -C "$dest" remote add origin "$url" && \
			   git -C "$dest" fetch --depth=1 --no-tags origin "$commit" && \
			   git -C "$dest" checkout --detach -q FETCH_HEAD; then
				return 0
			fi
			rm -rf "$dest"
		fi
		if git clone --branch "$branch" --single-branch "$url" "$dest"; then
			if [ -n "$commit" ]; then
				if git -C "$dest" checkout --detach -q "$commit"; then
					return 0
				fi
				echo "WARN: git checkout $commit failed for $url (attempt ${attempt}/4); retrying in $((attempt * 10))s..."
			else
				return 0
			fi
		else
			echo "WARN: git clone failed for $url (attempt ${attempt}/4); retrying in $((attempt * 10))s..."
		fi
		sleep $((attempt * 10))
	done
	echo "ERROR: git clone/checkout failed after 4 attempts: $url (${commit:-$branch})" >&2
	return 1
}

UPDATE_PACKAGE() {
	local PKG_NAME="$1"
	local PKG_REPO="$2"
	local PKG_BRANCH="$3"
	local PKG_SPECIAL="${4:-}"
	local PKG_COMMIT="${5:-}"
	local EXTRA_RAW="${6:-}"
	local REPO_NAME="${PKG_REPO#*/}"
	local REPO_PATH="./package/$REPO_NAME"

	local norm_upper="${PKG_NAME^^}"
	norm_upper="${norm_upper//-/_}"
	local norm_raw="${PKG_NAME//-/_}"
	local ov_upper_var="PKG_COMMIT_${norm_upper}"
	local ov_raw_var="PKG_COMMIT_${norm_raw}"
	if [ -n "${!ov_upper_var:-}" ]; then
		PKG_COMMIT="${!ov_upper_var}"
	elif [ -n "${!ov_raw_var:-}" ]; then
		PKG_COMMIT="${!ov_raw_var}"
	elif [ -z "$PKG_COMMIT" ]; then
		PKG_COMMIT="$(LOOKUP_LOCK_COMMIT "$PKG_REPO" "$PKG_BRANCH")"
	fi

	if [ -n "$PKG_COMMIT" ] && [[ ! "$PKG_COMMIT" =~ ^[0-9a-fA-F]{40}$ ]]; then
		echo "ERROR: invalid 40-char commit SHA for $PKG_REPO: $PKG_COMMIT" >&2
		return 1
	fi

	local -a EXTRA_PKGS=()
	if [ -n "$EXTRA_RAW" ]; then
		read -r -a EXTRA_PKGS <<< "$EXTRA_RAW"
	fi
	local -a PKG_LIST=("$PKG_NAME" "${EXTRA_PKGS[@]}")

	echo "=== Fetching $PKG_NAME ($PKG_REPO @ $PKG_BRANCH -> ${PKG_COMMIT:-HEAD}) ==="

	local NAME FOUND_DIRS DIR
	for NAME in "${PKG_LIST[@]}"; do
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

	GIT_CLONE_RETRY "$PKG_BRANCH" "https://github.com/$PKG_REPO.git" "$REPO_PATH" "$PKG_COMMIT"

	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		find "$REPO_PATH"/*/ -maxdepth 3 -type d -iname "*$PKG_NAME*" -prune -exec cp -rf {} ./package/ \;
		rm -rf "$REPO_PATH"
	fi
}

# 1. Core Anti-Detection Engine: UARF (NeolnaX/ua2f-rs: Rust NFQUEUE HTTP DFA + Aya eBPF + DPI Desync)
UPDATE_PACKAGE "uarf" "NeolnaX/ua2f-rs" "main" "" "$(LOOKUP_LOCK_COMMIT "NeolnaX/ua2f-rs" "main")"

# 1b. Rust + Aya eBPF clsact QoS & Gaming Accelerator (NeolnaX/campus-qos)
UPDATE_PACKAGE "campus-qos" "NeolnaX/campus-qos" "main" "" "$(LOOKUP_LOCK_COMMIT "NeolnaX/campus-qos" "main")"

# 1c. Rust + Aya eBPF Multi-WAN Policy Router (NeolnaX/campus-mwan)
UPDATE_PACKAGE "campus-mwan" "NeolnaX/campus-mwan" "main" "" "$(LOOKUP_LOCK_COMMIT "NeolnaX/campus-mwan" "main")"

# 2. VIKINGYFY curated packages (miniupnpd / luci-app-upnp; sing-box / luci-app-homeproxy pruned)
UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "$(LOOKUP_LOCK_COMMIT "VIKINGYFY/packages" "main")" "axonhub gecoosac miniupnpd sing-box luci-app-homeproxy luci-app-upnp luci-app-wolultra"
rm -rf ./package/packages/sing-box ./package/packages/luci-app-homeproxy

# 2b. Default LuCI Theme & Dashboard (MaoFan: luci-theme-maofan + luci-app-maofan + maofan-data)
rm -rf ./package/luci-theme-vantage
UPDATE_PACKAGE "maofan" "huladabang/luci-theme-maofan" "main" "" "$(LOOKUP_LOCK_COMMIT "huladabang/luci-theme-maofan" "main")"

# 3. Open-source Campus Network Dialers (Ruijie 802.1X, MiniEAP, Dr.COM, AnLang ATClient, Guangdong ESurfing)
UPDATE_PACKAGE "mentohust" "KyleRicardo/MentoHUST-OpenWrt-ipk" "master" "" "$(LOOKUP_LOCK_COMMIT "KyleRicardo/MentoHUST-OpenWrt-ipk" "master")"
UPDATE_PACKAGE "minieap" "ysc3839/openwrt-minieap" "master" "" "$(LOOKUP_LOCK_COMMIT "ysc3839/openwrt-minieap" "master")"
UPDATE_PACKAGE "dogcom" "mchome/openwrt-dogcom" "master" "" "$(LOOKUP_LOCK_COMMIT "mchome/openwrt-dogcom" "master")"
UPDATE_PACKAGE "atclient" "lyq1996/openwrt-atclient" "master" "" "$(LOOKUP_LOCK_COMMIT "lyq1996/openwrt-atclient" "master")"
UPDATE_PACKAGE "esurfingclient" "BadGhost520/ESurfingClient-CVersion" "master" "" "$(LOOKUP_LOCK_COMMIT "BadGhost520/ESurfingClient-CVersion" "master")" "luci-app-esurfingclient"
# Harden esurfingclient procd respawn (unlimited retries, 30s backoff) so overnight campus
# maintenance outages >3.5 min never trigger a permanent procd crash loop.
if [ -d ./package/ESurfingClient-CVersion ]; then
	find ./package/ESurfingClient-CVersion -type f -exec grep -l 'procd_set_param respawn' {} + 2>/dev/null | while IFS= read -r f; do
		sed -i -E 's/procd_set_param respawn[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]+[0-9]+/procd_set_param respawn 300 30 0/g' "$f"
	done
fi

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
