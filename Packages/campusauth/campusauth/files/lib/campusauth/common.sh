#!/bin/sh
# SPDX-License-Identifier: MIT
# Shared runtime helpers for CampusAuth (0700 tmpfs directory & in-place O_APPEND log rotation)

ca_init_runtime() {
	mkdir -m 0700 -p /tmp/campusauth
	chmod 700 /tmp/campusauth 2>/dev/null || true
}

ca_sanitize_line() {
	printf '%s' "$1" | tr -d '\r\n'
}

ca_valid_ipv4() {
	local ip="$1" o1 o2 o3 o4
	case "$ip" in
		*[!0-9.]*|""|.*|*.|*..*) return 1 ;;
	esac
	IFS='.' read -r o1 o2 o3 o4 <<EOF
$ip
EOF
	[ -n "$o1" ] && [ -n "$o2" ] && [ -n "$o3" ] && [ -n "$o4" ] || return 1
	case "${ip#*.}" in
		*.*.*.*) return 1 ;;
	esac
	for o in "$o1" "$o2" "$o3" "$o4"; do
		[ "$o" -ge 0 ] 2>/dev/null && [ "$o" -le 255 ] 2>/dev/null || return 1
	done
	return 0
}

# Truncate log in-place without unlinking the inode so long-running C daemons
# holding fd 1/2 with O_APPEND (>>) immediately release tmpfs RAM on 128/256MB routers.
ca_trim_log() {
	local logf="$1"
	local max_bytes="${2:-65536}"
	[ -f "$logf" ] || return 0
	local sz
	sz="$(wc -c < "$logf" 2>/dev/null || echo 0)"
	if [ "${sz:-0}" -gt "$max_bytes" ]; then
		local tmp="${logf}.trim.$$"
		tail -n 200 "$logf" > "$tmp" 2>/dev/null || : > "$tmp"
		cat "$tmp" > "$logf" 2>/dev/null || true
		rm -f "$tmp"
	fi
}

ca_start_log_trimmer() {
	local logf="$1"
	local owner_pid="$$"
	(
		trap 'exit 0' INT TERM
		while sleep 15; do
			kill -0 "$owner_pid" 2>/dev/null || exit 0
			[ -f "$logf" ] || continue
			ca_trim_log "$logf" 65536
		done
	) &
	CA_TRIM_PID=$!
}
