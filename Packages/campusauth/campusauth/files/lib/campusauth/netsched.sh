#!/bin/sh
# SPDX-License-Identifier: MIT
# Cron-based Scheduled Network Off/On & Reboot Manager for CampusAuth
# Strictly manages only lines tagged '# campusauth-sched' in /etc/crontabs/root.

. /lib/functions.sh

CRON_FILE="/etc/crontabs/root"
TAG="# campusauth-sched"

_validate_field() {
	local val="$1" min="$2" max="$3"
	[ "$val" = "*" ] && return 0
	case "$val" in
		''|*[!0-9]*) return 1 ;;
	esac
	[ "$val" -ge "$min" ] && [ "$val" -le "$max" ]
}

ca_apply_schedules() {
	mkdir -p /etc/crontabs
	[ -f "$CRON_FILE" ] || : > "$CRON_FILE"

	local tmp="${CRON_FILE}.campusauth.$$"
	grep -v "$TAG" "$CRON_FILE" > "$tmp" 2>/dev/null || : > "$tmp"

	local added=0
	_ca_add_sched() {
		local cfg="$1"
		local en act week hour min cmd
		config_get_bool en "$cfg" enabled 0
		[ "$en" = "1" ] || return 0
		config_get act "$cfg" action ""
		config_get week "$cfg" week "*"
		config_get hour "$cfg" hour "0"
		config_get min "$cfg" minute "0"

		[ "$week" = "7" ] && week="*"
		_validate_field "$min" 0 59 || return 0
		_validate_field "$hour" 0 23 || return 0
		_validate_field "$week" 0 6 || return 0

		case "$act" in
			ifdown) cmd="/usr/bin/campus-auto-ifdown" ;;
			ifup)   cmd="/usr/bin/campus-auto-ifup" ;;
			reboot) cmd="sleep 5 && touch /etc/banner && reboot" ;;
			*)      return 0 ;;
		esac

		printf '%s %s * * %s %s %s\n' "$min" "$hour" "$week" "$cmd" "$TAG" >> "$tmp"
		added=$((added + 1))
	}

	config_load campusauth
	config_foreach _ca_add_sched schedule

	if ! cmp -s "$CRON_FILE" "$tmp" 2>/dev/null; then
		mv -f "$tmp" "$CRON_FILE"
		chmod 600 "$CRON_FILE"
		/etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1 || true
	else
		rm -f "$tmp"
	fi
}

ca_clear_schedules() {
	[ -f "$CRON_FILE" ] || return 0
	if grep -q "$TAG" "$CRON_FILE" 2>/dev/null; then
		local tmp="${CRON_FILE}.campusauth.$$"
		grep -v "$TAG" "$CRON_FILE" > "$tmp" 2>/dev/null || : > "$tmp"
		mv -f "$tmp" "$CRON_FILE"
		chmod 600 "$CRON_FILE"
		/etc/init.d/cron reload >/dev/null 2>&1 || true
	fi
}
