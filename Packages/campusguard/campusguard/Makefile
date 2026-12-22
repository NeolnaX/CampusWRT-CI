# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=campusguard
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_MAINTAINER:=CampusWRT-CI
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/campusguard
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Campus Network Anti-Detection & Dual-Terminal Orchestrator
  PKGARCH:=all
  DEPENDS:=+uarf +nftables-json +ip-full +conntrack +kmod-macvlan +kmod-sched-bpf +kmod-nft-queue +kmod-nf-conntrack-netlink +kmod-nft-offload +curl +tcpdump-mini
endef

define Package/campusguard/description
  Cross-architecture (x86_64 & ARM) campus network anti-detection orchestrator.
  Provides clean-room nftables rules, UARF (NeolnaX/ua2f-rs) Rust NFQUEUE + Aya eBPF TCX
  L3/L7 orchestration & DPI desync, DHCP client fingerprint spoofing, dual-terminal
  (PC+Mobile) policy routing with automatic VM dual-vNIC / ARM macvlan topology
  adaptation, DNS/NTP hijack, QUIC/IPv6 leak prevention, and live WAN verification.
endef

define Package/campusguard/conffiles
/etc/config/campusguard
endef

define Build/Compile
endef

define Package/campusguard/install
	$(INSTALL_DIR) $(1)/etc/config $(1)/etc/init.d $(1)/etc/hotplug.d/iface $(1)/etc/hotplug.d/dhcp $(1)/etc/uci-defaults
	$(INSTALL_DIR) $(1)/lib/campusguard $(1)/usr/bin

	$(INSTALL_CONF) ./files/etc/config/campusguard $(1)/etc/config/campusguard
	$(INSTALL_BIN) ./files/etc/init.d/campusguard $(1)/etc/init.d/campusguard
	$(INSTALL_BIN) ./files/etc/init.d/campus-tune $(1)/etc/init.d/campus-tune
	$(INSTALL_BIN) ./files/etc/hotplug.d/iface/70-campusguard $(1)/etc/hotplug.d/iface/70-campusguard
	$(INSTALL_BIN) ./files/etc/hotplug.d/dhcp/50-campusguard-classify $(1)/etc/hotplug.d/dhcp/50-campusguard-classify
	$(INSTALL_BIN) ./files/etc/uci-defaults/99-campusguard $(1)/etc/uci-defaults/99-campusguard

	$(INSTALL_DATA) ./files/lib/campusguard/dhcp_fingerprint.sh $(1)/lib/campusguard/dhcp_fingerprint.sh
	$(INSTALL_DATA) ./files/lib/campusguard/dual_wan.sh $(1)/lib/campusguard/dual_wan.sh
	$(INSTALL_DATA) ./files/lib/campusguard/nft_rules.sh $(1)/lib/campusguard/nft_rules.sh
	$(INSTALL_DATA) ./files/lib/campusguard/dns_rules.sh $(1)/lib/campusguard/dns_rules.sh
	$(INSTALL_DATA) ./files/lib/campusguard/ipv6_guard.sh $(1)/lib/campusguard/ipv6_guard.sh
	$(INSTALL_BIN) ./files/lib/campusguard/portal_keepalive.sh $(1)/lib/campusguard/portal_keepalive.sh
	$(INSTALL_BIN) ./files/usr/bin/campusguard-verify $(1)/usr/bin/campusguard-verify
	$(INSTALL_BIN) ./files/usr/bin/campusguard-audit $(1)/usr/bin/campusguard-audit
	$(INSTALL_BIN) ./files/usr/bin/campus-diag $(1)/usr/bin/campus-diag
endef

$(eval $(call BuildPackage,campusguard))
