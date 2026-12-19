#!/bin/bash
# SPDX-License-Identifier: MIT
# CampusWRT-CI Firmware Settings & Hardening (VIKINGYFY/OpenWRT-CI compatible)

set -euo pipefail

CI_ROOT="${GITHUB_WORKSPACE:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
WRT_IP="${WRT_IP:-192.168.100.1}"
WRT_NAME="${WRT_NAME:-CampusWRT}"
WRT_THEME="${WRT_THEME:-maofan}"
WRT_SSID="${WRT_SSID:-CampusWRT}"
WRT_WORD="${WRT_WORD:-12345678}"
WRT_MARK="${WRT_MARK:-CampusWRT}"
WRT_DATE="${WRT_DATE:-$(TZ=UTC-8 date +"%y.%m.%d-%H.%M")}"

# Remove attendedsysupgrade from collections
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} + 2>/dev/null || true

# Set default theme if not bootstrap
if [ "$WRT_THEME" != "bootstrap" ]; then
	find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i -E "s/\+luci-theme-[a-z0-9_-]+/+luci-theme-$WRT_THEME/g; s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} + 2>/dev/null || true
	echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
	echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
	if [ "$WRT_THEME" = "maofan" ]; then
		echo "CONFIG_PACKAGE_maofan-data=y" >> ./.config
		echo "CONFIG_PACKAGE_maofan-stun=y" >> ./.config
	else
		echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config
	fi
	mkdir -p ./package/base-files/files/etc/uci-defaults
	cat > ./package/base-files/files/etc/uci-defaults/99-campuswrt-theme <<EOF
#!/bin/sh
if [ -d "/www/luci-static/${WRT_THEME}" ]; then
	uci -q set luci.main.mediaurlbase="/luci-static/${WRT_THEME}"
	uci -q commit luci
fi
exit 0
EOF
	chmod 0755 ./package/base-files/files/etc/uci-defaults/99-campuswrt-theme
fi

# Update LuCI flash/reset default IP hint
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} + 2>/dev/null || true

# Update LuCI status build tag
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" \
	-exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} + 2>/dev/null || true

# Default Wi-Fi SSID/Key (for ARM routers)
for f in "./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"; do
	[ -f "$f" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g" "$f" || true
done

# Default LAN IP, hostname & Asia/Shanghai timezone in config_generate
CFG_FILE="./package/base-files/files/bin/config_generate"
if [ -f "$CFG_FILE" ]; then
	sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG_FILE"
	sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" "$CFG_FILE"
	sed -i "s/timezone='UTC'/timezone='CST-8'/g" "$CFG_FILE"
	if ! grep -q "zonename='Asia/Shanghai'" "$CFG_FILE"; then
		sed -i "/timezone='CST-8'/a\\				set system.@system[-1].zonename='Asia/Shanghai'" "$CFG_FILE"
	fi
fi

# Optional private config & manual WRT_PACKAGE overrides
if [ -f "$CI_ROOT/Config/PRIVATE.txt" ]; then
	cat "$CI_ROOT/Config/PRIVATE.txt" >> ./.config
fi

if [ -n "${WRT_PACKAGE:-}" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

# Qualcomm qualcommax WIFI-NO: switch Q6 DTS to nowifi.dtsi for extra free RAM (VIKINGYFY parity)
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]] && [[ "${WRT_WIFI:-}" == "WIFI-NO" ]] && [ -d "$DTS_PATH" ]; then
	find "$DTS_PATH" -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
	echo "qualcommax set up nowifi Q6 DTS successfully!"
fi
