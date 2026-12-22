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

# 2b. Adapt BadGhost520/ESurfingClient-CVersion for OpenWrt full-firmware buildroot:
#     - Link dynamically against OpenWrt's SSL-enabled libcurl.so instead of static NOSSL libcurl.a
#     - Guard postinst with IPKG_INSTROOT so squashfs rootfs assembly never touches build host /etc
#     - Install luci-app-esurfingclient modern JS files directly (avoid /tmp/luci-staging host postinst)
#     - Fast-exit init.d boot/start before sleep/wait_network when disabled (0ms boot overhead)
ES_DIR="$PACKAGE_PATH/ESurfingClient-CVersion"
if [ -d "$ES_DIR/esurfingclient" ]; then
	echo "=== Adapting ESurfingClient-CVersion for OpenWrt buildroot ==="
	python3 - "$ES_DIR" <<'PYEOF'
import json
import os
import re
import sys

root = sys.argv[1]

# (a) CMakeLists.txt: do not force static libcurl.a when building inside OpenWrt buildroot
cm_path = os.path.join(root, "esurfingclient", "app", "CMakeLists.txt")
if os.path.isfile(cm_path):
    with open(cm_path, "r", encoding="utf-8") as f:
        s = f.read()
    old_block = """else ()
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -pthread")

    set(BUILD_SHARED_LIBS OFF)
    set(CURL_USE_STATIC_LIBS TRUE)

    set(CMAKE_FIND_LIBRARY_SUFFIXES .a ${CMAKE_FIND_LIBRARY_SUFFIXES})
endif ()"""
    new_block = """else ()
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -pthread")
    if (NOT __OPENWRT__)
        set(BUILD_SHARED_LIBS OFF)
        set(CURL_USE_STATIC_LIBS TRUE)
        set(CMAKE_FIND_LIBRARY_SUFFIXES .a ${CMAKE_FIND_LIBRARY_SUFFIXES})
    endif ()
endif ()"""
    if old_block in s:
        s = s.replace(old_block, new_block, 1)
    with open(cm_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(s)

# (b) esurfingclient/Makefile: dynamic libcurl + libpthread + libatomic, IPKG_INSTROOT-safe postinst
mk_path = os.path.join(root, "esurfingclient", "Makefile")
if os.path.isfile(mk_path):
    with open(mk_path, "r", encoding="utf-8") as f:
        s = f.read().replace("\r\n", "\n")
    s = s.replace("-DBUILD_SHARED_LIBS=OFF \\\n", "")
    s = s.replace('-DCMAKE_EXE_LINKER_FLAGS="-static -lpthread -latomic"', '-DCMAKE_EXE_LINKER_FLAGS="-lpthread -latomic"')
    s = s.replace("-DCURL_STATICLIB ", "")
    if not re.search(r"^\s+DEPENDS:=", s, re.M):
        s = s.replace(
            "\tTITLE:=ESurfingClient\n",
            "\tTITLE:=ESurfingClient (Guangdong China Telecom Campus Dialer)\n\tDEPENDS:=+libcurl +libpthread +libatomic\n",
            1,
        )
    s = s.replace(
        "define Package/esurfingclient/postinst\n#!/bin/sh\n",
        "define Package/esurfingclient/postinst\n#!/bin/sh\n[ -n \"$${IPKG_INSTROOT}\" ] && exit 0\n",
        1,
    )
    with open(mk_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(s)

# (c) esurfingclient init.d: skip boot sleep & wait_network when disabled / no enabled accounts
init_path = os.path.join(root, "esurfingclient", "files", "etc", "init.d", "esurfingclient")
if os.path.isfile(init_path):
    with open(init_path, "r", encoding="utf-8") as f:
        s = f.read().replace("\r\n", "\n")
    s = s.replace(
        "boot() {\n  sleep 5\n  start\n}",
        "boot() {\n  local cfg_dir accounts\n  cfg_dir=\"$(get_cfg_dir)\"\n  accounts=\"$($PROG --list-accounts --config-dir \"$cfg_dir\" 2>/dev/null)\"\n  [ -n \"$accounts\" ] || return 0\n  sleep 5\n  start\n}",
        1,
    )
    old_wait = """  if ! wait_network; then
      echo "esurfingclient: 等待网络服务超时"
      return 1
  fi

  sleep 5

  local cfg_dir
  cfg_dir="$(get_cfg_dir)"

  # 换过配置目录时把旧配置搬过去 (幂等: 目标已存在就跳过)
  migrate_cfg "$cfg_dir"

  local accounts
  accounts="$($PROG --list-accounts --config-dir "$cfg_dir" 2>/dev/null)"

  if [ -z "$accounts" ]; then
      echo "esurfingclient: 没有可用账号, 或程序 enabled 参数未设置为启用, 未启动任何实例, 请检查配置文件"
      return 0
  fi"""
    new_wait = """  local cfg_dir
  cfg_dir="$(get_cfg_dir)"

  # 换过配置目录时把旧配置搬过去 (幂等: 目标已存在就跳过)
  migrate_cfg "$cfg_dir"

  local accounts
  accounts="$($PROG --list-accounts --config-dir "$cfg_dir" 2>/dev/null)"

  if [ -z "$accounts" ]; then
      echo "esurfingclient: 没有可用账号, 或程序 enabled 参数未设置为启用, 未启动任何实例, 请检查配置文件"
      return 0
  fi

  if ! wait_network; then
      echo "esurfingclient: 等待网络服务超时"
      return 1
  fi

  sleep 2"""
    if old_wait in s:
        s = s.replace(old_wait, new_wait, 1)
    with open(init_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(s)

# (d) luci-app-esurfingclient/Makefile: direct modern LuCI install (no /tmp/luci-staging host postinst)
luci_mk = os.path.join(root, "luci-app-esurfingclient", "Makefile")
if os.path.isfile(luci_mk):
    with open(luci_mk, "r", encoding="utf-8") as f:
        orig = f.read()
    m_ver = re.search(r"^PKG_VERSION:=([^\r\n]+)", orig, re.M)
    m_rel = re.search(r"^PKG_RELEASE:=([^\r\n]+)", orig, re.M)
    pkg_ver = m_ver.group(1).strip() if m_ver else "1.0.0"
    pkg_rel = m_rel.group(1).strip() if m_rel else "1"
    clean_mk = f"""include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-esurfingclient
PKG_LICENSE:=Apache-2.0
PKG_LICENSE_FILES:=LICENSE

PKG_VERSION:={pkg_ver}
PKG_RELEASE:={pkg_rel}

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-esurfingclient
\tSECTION:=luci
\tCATEGORY:=LuCI
\tTITLE:=LuCI interface for ESurfingClient
\tDEPENDS:=+esurfingclient +luci-base
\tPKGARCH:=all
endef

define Package/luci-app-esurfingclient/description
\tLuCI web interface for ESurfingClient (Guangdong China Telecom Campus Dialer).
endef

define Build/Compile
\ttrue
endef

define Package/luci-app-esurfingclient/install
\t$(INSTALL_DIR) $(1)/www/luci-static/resources/view
\t$(INSTALL_DATA) $(CURDIR)/rootfs/www/luci-static/resources/view/esurfingclient.js $(1)/www/luci-static/resources/view/
\t$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
\t$(INSTALL_DATA) $(CURDIR)/rootfs/usr/share/luci/menu.d/luci-app-esurfingclient.json $(1)/usr/share/luci/menu.d/
\t$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
\t$(INSTALL_DATA) $(CURDIR)/rootfs/usr/share/rpcd/acl.d/luci-app-esurfingclient.json $(1)/usr/share/rpcd/acl.d/
endef

$(eval $(call BuildPackage,luci-app-esurfingclient))
"""
    with open(luci_mk, "w", encoding="utf-8", newline="\n") as f:
        f.write(clean_mk)

# (e) luci-app-esurfingclient ACL: ensure uci/bin helpers used by esurfingclient.js are granted
acl_path = os.path.join(root, "luci-app-esurfingclient", "rootfs", "usr", "share", "rpcd", "acl.d", "luci-app-esurfingclient.json")
if os.path.isfile(acl_path):
    with open(acl_path, "r", encoding="utf-8") as f:
        acl = json.load(f)
    entry = acl.get("luci-app-esurfingclient", {})
    r = entry.setdefault("read", {})
    w = entry.setdefault("write", {})
    r.setdefault("uci", ["esurfingclient"])
    w.setdefault("uci", ["esurfingclient"])
    w.setdefault("file", {})
    w["file"].setdefault("/bin/cp", ["exec"])
    w["file"].setdefault("/bin/mkdir", ["exec"])
    with open(acl_path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(acl, f, ensure_ascii=False, indent=4)
        f.write("\n")

# (f) luci-app-esurfingclient menu: fold into CampusAuth Center (admin/services/campusauth/esurfingclient)
menu_path = os.path.join(root, "luci-app-esurfingclient", "rootfs", "usr", "share", "luci", "menu.d", "luci-app-esurfingclient.json")
if os.path.isfile(menu_path):
    folded_menu = {
        "admin/services/campusauth/esurfingclient": {
            "title": "广东天翼 (ESurfing)",
            "order": 14,
            "action": {
                "type": "view",
                "path": "esurfingclient"
            },
            "depends": {
                "acl": ["luci-app-esurfingclient"]
            }
        }
    }
    with open(menu_path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(folded_menu, f, ensure_ascii=False, indent=4)
        f.write("\n")
PYEOF
	chmod +x "$ES_DIR/esurfingclient/files/etc/init.d/esurfingclient"
fi

# 3. Ensure executable bits on CampusGuard & CampusAuth scripts and rpcd backends
if [ -d "$PACKAGE_PATH/campusguard" ]; then
	chmod +x \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/init.d/campusguard" \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/hotplug.d/iface/70-campusguard" \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/hotplug.d/dhcp/50-campusguard-classify" \
		"$PACKAGE_PATH/campusguard/campusguard/files/etc/uci-defaults/99-campusguard" \
		"$PACKAGE_PATH/campusguard/campusguard/files/lib/campusguard/portal_keepalive.sh" \
		"$PACKAGE_PATH/campusguard/campusguard/files/usr/bin/campusguard-verify" \
		"$PACKAGE_PATH/campusguard/campusguard/files/usr/bin/campusguard-audit" \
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
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/multidial-ctl" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/renewip" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-auto-ifdown" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-auto-ifup" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-switch-dhcp" \
		"$PACKAGE_PATH/campusauth/campusauth/files/usr/bin/campus-switch-pppoe" \
		"$PACKAGE_PATH/campusauth/luci-app-campusauth/root/usr/libexec/rpcd/luci.campusauth"
fi
