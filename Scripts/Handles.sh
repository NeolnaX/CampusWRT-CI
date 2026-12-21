#!/bin/bash
# SPDX-License-Identifier: MIT
# CampusWRT-CI Package & Source Patches (VIKINGYFY/OpenWRT-CI compatible)

set -euo pipefail

PACKAGE_PATH="./package"

FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2
	[ -e "$GUARD" ] || return 0
	echo "=== Applying fix: $NAME ==="
	if "$@"; then
		echo "$NAME fixed successfully."
	else
		echo "WARNING: $NAME fix returned non-zero; continuing."
	fi
}

# 1. UARF (NeolnaX/ua2f-rs) & CampusQoS (NeolnaX/campus-qos):
#    - Upper conntrack/SO_MARK routing bits (0xf0000000) & media mark (0x01000000) are preserved natively.
#    - Both eBPF TCX programs return TCX_NEXT (-1) so they coexist cleanly on br-lan without IFB/eqos patches.

# 1c. Disable GnuTLS TPM2 auto-detection to prevent undeclared TSS2 dependency on clean runners
GNUTLS_MK="./feeds/packages/libs/gnutls/Makefile"
FIX "gnutls" "$GNUTLS_MK" bash -c "grep -q -- '--without-tpm2' '$GNUTLS_MK' || sed -i '/package\.mk/a CONFIGURE_ARGS += --without-tpm2' '$GNUTLS_MK'"

# 2. Fix openwrt-dogcom APK version format (leading 'v' rejected by apk mkpkg) & GCC flags
if [ -f "$PACKAGE_PATH/openwrt-dogcom/Makefile" ]; then
	echo "=== Fixing openwrt-dogcom APK PKG_VERSION ==="
	sed -i 's/^PKG_VERSION[:?]*=v/PKG_VERSION:=/' "$PACKAGE_PATH/openwrt-dogcom/Makefile"
fi

for DIALER_MK in \
	"$PACKAGE_PATH/MentoHUST-OpenWrt-ipk/Makefile" \
	"$PACKAGE_PATH/openwrt-dogcom/Makefile" \
	"$PACKAGE_PATH/openwrt-atclient/Makefile" \
	"$PACKAGE_PATH/openwrt-minieap/Makefile"; do
	if [ -f "$DIALER_MK" ]; then
		echo "=== Normalizing & hardening C flags for $DIALER_MK ==="
		sed -i 's/\r$//' "$DIALER_MK"
		# Keep -Werror=implicit-function-declaration active so 64-bit LP64 pointer-truncation bugs
		# fail loudly at compile time instead of segfaulting at runtime; only relax benign legacy C99 warnings.
		if ! grep -q 'TARGET_CFLAGS += -D_GNU_SOURCE' "$DIALER_MK"; then
			sed -i '/include \$(INCLUDE_DIR)\/package.mk/a TARGET_CFLAGS += -D_GNU_SOURCE -Wno-error=deprecated-declarations -Wno-error=format-truncation -Wno-error=pointer-sign -Wno-error=incompatible-pointer-types -Werror=implicit-function-declaration' "$DIALER_MK"
		fi
	fi
done

# 3. Ensure executable bits on CampusGuard & CampusAuth scripts and rpcd backends
if [ -d "$PACKAGE_PATH/campusguard" ]; then
	chmod +x \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/init.d/campusguard" \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/hotplug.d/iface/70-campusguard" \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/hotplug.d/dhcp/50-campusguard-classify" \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/uci-defaults/99-campusguard" \
		"$PACKAGE_PATH/campusguard/campusguard/files/lib/campusguard/portal_keepalive.sh" \
		"$PACKAGE_PATH/campusguard/campusguard/files/usr/bin/campusguard-verify" \
		"$PACKAGE_PATH/campusguard/campusguard/files/usr/bin/campus-diag" \
		"$PACKAGE_PATH/campusguard/luci-app-campusguard/root/usr/libexec/rpcd/luci.campusguard"
fi

if [ -d "$PACKAGE_PATH/campusauth" ]; then
	chmod +x \
		"$PACKAGE_PATH/campusauth/campus-netkeeper/files/netkeeper.sh" \
		"$PACKAGE_PATH/campusauth/campusauth/files/etc/init.d/campusauth" \
		"$PACKAGE_PATH/campusauth/campusauth/files/etc/campusauth/weblogin-custom.sh" \
		"$PACKAGE_PATH/campusauth/campusauth/files/lib/campusauth/"*.sh \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campusauth-ctl" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/renewip" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-auto-ifdown" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-auto-ifup" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-switch-dhcp" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-switch-pppoe" \
		"$PACKAGE_PATH/campusauth/luci-app-campusauth/root/usr/libexec/rpcd/luci.campusauth"
fi
