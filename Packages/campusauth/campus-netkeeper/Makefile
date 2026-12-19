# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=campus-netkeeper
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_MAINTAINER:=CampusWRT-CI
PKG_LICENSE:=GPL-2.0-or-later

include $(INCLUDE_DIR)/package.mk

PPPD_VER:=$(shell sed -n 's/^PKG_VERSION:=//p' $(TOPDIR)/package/network/services/ppp/Makefile | head -n1)

define Package/campus-netkeeper
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Multi-Province NetKeeper/ShanXun pppd 2.5+ Plugin & Proto
  DEPENDS:=+ppp +ppp-mod-pppoe
endef

define Package/campus-netkeeper/description
  Modern pppd 2.5+ compatible multi-province NetKeeper / ShanXun / YiXun PPPoE
  authentication plugin (campus_netkeeper.so), standalone PIN generator CLI
  (campus-nk-pin), and netifd proto handler (netkeeper) supporting 14+ provincial
  RADIUS algorithms, PAP/CHAP selection, and 802.1X cascade wait across x86_64 & ARM.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./src/* $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(TARGET_CC) $(TARGET_CFLAGS) -fPIC -shared \
		-I$(STAGING_DIR)/usr/include \
		-DPPPD_PLUGIN_VER=\"$(PPPD_VER)\" \
		$(PKG_BUILD_DIR)/campus_netkeeper.c \
		-o $(PKG_BUILD_DIR)/campus_netkeeper.so
	$(TARGET_CC) $(TARGET_CFLAGS) -DSTANDALONE_CLI \
		$(PKG_BUILD_DIR)/campus_netkeeper.c \
		-o $(PKG_BUILD_DIR)/campus-nk-pin
	$(TARGET_CC) $(TARGET_CFLAGS) \
		$(PKG_BUILD_DIR)/campus_srun.c \
		-o $(PKG_BUILD_DIR)/campus-srun-sign
endef

define Package/campus-netkeeper/install
	$(INSTALL_DIR) $(1)/usr/lib/pppd/$(PPPD_VER) $(1)/usr/bin $(1)/lib/netifd/proto
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/campus_netkeeper.so $(1)/usr/lib/pppd/$(PPPD_VER)/campus_netkeeper.so
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/campus-nk-pin $(1)/usr/bin/campus-nk-pin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/campus-srun-sign $(1)/usr/bin/campus-srun-sign
	$(INSTALL_BIN) ./files/netkeeper.sh $(1)/lib/netifd/proto/netkeeper.sh
endef

$(eval $(call BuildPackage,campus-netkeeper))
