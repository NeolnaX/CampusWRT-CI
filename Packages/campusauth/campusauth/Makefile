# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=campusauth
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_MAINTAINER:=CampusWRT-CI
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/campusauth
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Unified Campus Network Multi-Protocol Authentication Suite
  PKGARCH:=all
  DEPENDS:=+mentohust +minieap +dogcom +atclient +campus-netkeeper +curl +ca-bundle +openssl-util
endef

define Package/campusauth/description
  Cross-architecture (x86_64 & ARM) unified campus network authentication suite
  covering 802.1X (MentoHUST dual-cascade & MiniEAP Ruijie v3/v4), Dr.COM (DogCom
  DHCP/PPPoE), AnLang (ATClient UDP 3848), China Telecom ESurfing (Yunnan adial_yn
  & Hubei FeiYoung WISPr/PPPoE), pluggable WebLogin (8 templates + custom scripts),
  PortalRelay timed captive-portal assist, and 14-province NetKeeper/ShanXun PPPoE.
endef

define Package/campusauth/conffiles
/etc/config/campusauth
/etc/config/multidial
/etc/config/wg_stun
/etc/campusauth/dogcom.conf
/etc/campusauth/weblogin-custom.sh
endef

define Build/Compile
endef

define Package/campusauth/install
	$(INSTALL_DIR) $(1)/etc/config $(1)/etc/init.d $(1)/etc/uci-defaults $(1)/etc/hotplug.d/iface $(1)/etc/campusauth $(1)/etc/mentohust
	$(INSTALL_DIR) $(1)/lib/campusauth $(1)/usr/bin

	$(INSTALL_CONF) ./files/etc/config/campusauth $(1)/etc/config/campusauth
	$(INSTALL_CONF) ./files/etc/config/multidial $(1)/etc/config/multidial
	$(INSTALL_CONF) ./files/etc/config/wg_stun $(1)/etc/config/wg_stun
	$(INSTALL_CONF) ./files/etc/campusauth/dogcom.conf $(1)/etc/campusauth/dogcom.conf
	chmod 0600 $(1)/etc/config/campusauth $(1)/etc/config/multidial $(1)/etc/campusauth/dogcom.conf
	$(INSTALL_BIN) ./files/etc/campusauth/weblogin-custom.sh $(1)/etc/campusauth/weblogin-custom.sh
	$(INSTALL_BIN) ./files/etc/init.d/campusauth $(1)/etc/init.d/campusauth
	$(INSTALL_BIN) ./files/etc/uci-defaults/99-campusauth $(1)/etc/uci-defaults/99-campusauth
	$(INSTALL_BIN) ./files/etc/hotplug.d/iface/90-wg-stun-sync $(1)/etc/hotplug.d/iface/90-wg-stun-sync

	$(INSTALL_DATA) ./files/lib/campusauth/common.sh $(1)/lib/campusauth/common.sh
	$(INSTALL_BIN) ./files/lib/campusauth/mentohust_runner.sh $(1)/lib/campusauth/mentohust_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/minieap_runner.sh $(1)/lib/campusauth/minieap_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/drcom_runner.sh $(1)/lib/campusauth/drcom_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/atclient_runner.sh $(1)/lib/campusauth/atclient_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/esurfing_runner.sh $(1)/lib/campusauth/esurfing_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/weblogin_runner.sh $(1)/lib/campusauth/weblogin_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/portalrelay.sh $(1)/lib/campusauth/portalrelay.sh
	$(INSTALL_DATA) ./files/lib/campusauth/netsched.sh $(1)/lib/campusauth/netsched.sh
	$(INSTALL_BIN) ./files/lib/campusauth/watchdog_runner.sh $(1)/lib/campusauth/watchdog_runner.sh
	$(INSTALL_BIN) ./files/lib/campusauth/pppoe_tools.sh $(1)/lib/campusauth/pppoe_tools.sh
	$(INSTALL_BIN) ./files/lib/campusauth/detect_portal.sh $(1)/lib/campusauth/detect_portal.sh
	$(INSTALL_BIN) ./files/lib/campusauth/notify.sh $(1)/lib/campusauth/notify.sh
	$(INSTALL_BIN) ./files/usr/bin/campusauth-ctl $(1)/usr/bin/campusauth-ctl
	$(INSTALL_BIN) ./files/usr/bin/multidial-ctl $(1)/usr/bin/multidial-ctl
	$(INSTALL_BIN) ./files/usr/bin/renewip $(1)/usr/bin/renewip
	$(INSTALL_BIN) ./files/usr/bin/campus-auto-ifdown $(1)/usr/bin/campus-auto-ifdown
	$(INSTALL_BIN) ./files/usr/bin/campus-auto-ifup $(1)/usr/bin/campus-auto-ifup
	$(INSTALL_BIN) ./files/usr/bin/campus-switch-dhcp $(1)/usr/bin/campus-switch-dhcp
	$(INSTALL_BIN) ./files/usr/bin/campus-switch-pppoe $(1)/usr/bin/campus-switch-pppoe
	$(INSTALL_BIN) ./files/usr/bin/wg-stun-sync $(1)/usr/bin/wg-stun-sync
endef

$(eval $(call BuildPackage,campusauth))
