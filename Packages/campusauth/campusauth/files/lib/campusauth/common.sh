#!/bin/sh
# SPDX-License-Identifier: MIT
# Shared runtime helpers for CampusAuth (0700 tmpfs directory & in-place O_APPEND log rotation)

ca_init_runtime() {
	mkdir -p /tmp/campusauth
	chmod 700 /tmp/campusauth 2>/dev/null || true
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
	(
		while sleep 60; do
			[ -f "$logf" ] || continue
			ca_trim_log "$logf" 65536
		done
	) &
	CA_TRIM_PID=$!
}
