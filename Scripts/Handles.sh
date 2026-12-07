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

# 1. UARF (NeolnaX/ua2f-rs): preserve upper 4 conntrack mark bits (0xf0000000) for CampusGuard dual-terminal routing
# while keeping lower 28 bits (43=NotHttp, 44=HttpKeepAlive, 45=HttpCloseOffload) intact for UARF.
if [ -f "$PACKAGE_PATH/ua2f-rs/uarf-core/src/main.rs" ]; then
	echo "=== Patching UARF ct_mark upper-bit preservation for dual-terminal routing ==="
	python3 - "$PACKAGE_PATH/ua2f-rs/uarf-core/src/main.rs" <<'PY'
import sys
path = sys.argv[1]
with open(path, "r") as f:
    src = f.read()

if "view.ct_mark & 0x0fffffff" not in src:
    old1 = "let cur_mark = ConnMark::from_u32(view.ct_mark);"
    new1 = "let upper_mark = view.ct_mark & 0xf000_0000;\n            let cur_mark = ConnMark::from_u32(view.ct_mark & 0x0fff_ffff);"
    assert old1 in src, "expected cur_mark line not found in uarf-core/src/main.rs"
    src = src.replace(old1, new1, 1)

    src = src.replace("Some(ConnMark::NOT_HTTP)", "Some(upper_mark | ConnMark::NOT_HTTP)")
    src = src.replace("Some(ConnMark::HTTP_KEEPALIVE)", "Some(upper_mark | ConnMark::HTTP_KEEPALIVE)")

    with open(path, "w") as f:
        f.write(src)
PY
fi

# 1b. Make luci-app-eqos coexist cleanly with UARF Aya eBPF clsact qdisc on br-lan
EQOS_BIN="./feeds/luci/applications/luci-app-eqos/root/usr/sbin/eqos"
if [ -f "$EQOS_BIN" ]; then
	echo "=== Patching luci-app-eqos for clsact/eBPF coexistence on br-lan ==="
	python3 - "$EQOS_BIN" <<'PY'
import sys
path = sys.argv[1]
with open(path, "r") as f:
    src = f.read()

if "ffff:fff2" not in src:
    old_stop = "\ttc qdisc del dev $dev ingress 2>/dev/null"
    new_stop = (
        "\tif tc qdisc show dev $dev 2>/dev/null | grep -q 'clsact'; then\n"
        "\t\ttc filter del dev $dev parent ffff:fff2 pref 50 2>/dev/null || true\n"
        "\telse\n"
        "\t\ttc qdisc del dev $dev ingress 2>/dev/null || true\n"
        "\tfi"
    )
    old_start = (
        "\ttc qdisc add dev $dev ingress\n"
        "\ttc filter add dev $dev parent ffff: protocol ip u32 match u32 0 0 flowid 1:1 action mirred egress redirect dev ${dev}-ifb"
    )
    new_start = (
        "\tif tc qdisc show dev $dev 2>/dev/null | grep -q 'clsact'; then\n"
        "\t\ttc filter add dev $dev parent ffff:fff2 pref 50 protocol ip u32 match u32 0 0 flowid 1:1 action mirred egress redirect dev ${dev}-ifb\n"
        "\telse\n"
        "\t\ttc qdisc add dev $dev ingress\n"
        "\t\ttc filter add dev $dev parent ffff: pref 50 protocol ip u32 match u32 0 0 flowid 1:1 action mirred egress redirect dev ${dev}-ifb\n"
        "\tfi"
    )
    assert old_stop in src and old_start in src, "unexpected eqos script structure"
    src = src.replace(old_stop, new_stop, 1).replace(old_start, new_start, 1)
    with open(path, "w") as f:
        f.write(src)
PY
fi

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
		if ! grep -q 'TARGET_CFLAGS += -Wno-error' "$DIALER_MK"; then
			sed -i '/include \$(INCLUDE_DIR)\/package.mk/a TARGET_CFLAGS += -Wno-error -Wno-implicit-function-declaration -Wno-incompatible-pointer-types' "$DIALER_MK"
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
