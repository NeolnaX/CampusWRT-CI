#!/bin/sh
# SPDX-License-Identifier: MIT
# Custom Campus WebLogin Hook Script
# Environment variables provided by campusauth weblogin_runner.sh:
#   CG_USER, CG_PASS, CG_WAN_IP, CG_WAN_MAC, CG_WAN_DEV, CG_IFACE

echo "$(date '+%Y-%m-%d %H:%M:%S') [custom] Custom weblogin script invoked (iface=${CG_IFACE:-wan}, ip=${CG_WAN_IP:-none}, user=${CG_USER:-none})"
# Example:
# curl -s -m 10 "http://10.0.0.1/drcom/login?callback=dr1003&DDDDD=${CG_USER}&upass=${CG_PASS}&0MKKey=123456"
exit 0
