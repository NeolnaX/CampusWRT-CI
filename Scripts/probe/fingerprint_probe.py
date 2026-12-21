#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Passive raw-socket adversarial fingerprint probe for CampusWRT E2E verification.

Captures IPv4 TCP SYN options, DHCP client fingerprint options (12/55/60/61),
and ICMP echo payloads on a target Linux interface and emits JSON Lines.
Uses Python 3 standard library only (AF_PACKET).
"""

import argparse
import json
import signal
import socket
import struct
import sys
import time


STOP = False


def _handle_signal(_signum, _frame):
    global STOP
    STOP = True


def _parse_tcp_options(opts: bytes):
    mss = None
    ws_scale = None
    sack_ok = False
    ts_present = False
    option_order = []
    i = 0
    n = len(opts)
    while i < n:
        kind = opts[i]
        if kind == 0:
            option_order.append("EOL")
            break
        if kind == 1:
            option_order.append("NOP")
            i += 1
            continue
        if i + 1 >= n:
            break
        olen = opts[i + 1]
        if olen < 2 or i + olen > n:
            break
        data = opts[i + 2 : i + olen]
        if kind == 2:
            option_order.append("MSS")
            if len(data) == 2:
                mss = struct.unpack("!H", data)[0]
        elif kind == 3:
            option_order.append("WSCALE")
            if len(data) == 1:
                ws_scale = data[0]
        elif kind == 4:
            option_order.append("SACK_PERM")
            sack_ok = True
        elif kind == 8:
            option_order.append("TS")
            ts_present = True
        else:
            option_order.append(f"OPT_{kind}")
        i += olen
    return mss, ws_scale, sack_ok, ts_present, option_order


def _parse_dhcp(payload: bytes):
    # BOOTP fixed header (236B) + DHCP magic cookie (4B: 63 82 53 63)
    if len(payload) < 240 or payload[236:240] != b"\x63\x82\x53\x63":
        return None
    opts = {}
    msg_type = None
    i = 240
    n = len(payload)
    while i < n:
        code = payload[i]
        if code == 0:
            i += 1
            continue
        if code == 255:
            break
        if i + 1 >= n:
            break
        olen = payload[i + 1]
        if i + 2 + olen > n:
            break
        val = payload[i + 2 : i + 2 + olen]
        if code == 53 and olen == 1:
            msg_type = val[0]
        elif code in (12, 55, 60, 61):
            opts[str(code)] = val.hex()
        i += 2 + olen
    return msg_type, opts


def parse_frame(frame: bytes, ts: float):
    if len(frame) < 14:
        return None
    eth_type = struct.unpack("!H", frame[12:14])[0]
    ip_off = 14
    # Handle single or double 802.1Q VLAN tags if present
    while eth_type in (0x8100, 0x88A8) and len(frame) >= ip_off + 4:
        eth_type = struct.unpack("!H", frame[ip_off + 2 : ip_off + 4])[0]
        ip_off += 4
    if eth_type != 0x0800 or len(frame) < ip_off + 20:
        return None

    ver_ihl, _tos, tot_len, ipid, frag_flags, ttl, proto = struct.unpack(
        "!BBHHHBB", frame[ip_off : ip_off + 10]
    )
    if (ver_ihl >> 4) != 4:
        return None
    ihl = (ver_ihl & 0x0F) * 4
    if ihl < 20 or len(frame) < ip_off + ihl:
        return None
    # Skip non-initial IPv4 fragments
    if (frag_flags & 0x1FFF) != 0:
        return None

    src_ip = socket.inet_ntoa(frame[ip_off + 12 : ip_off + 16])
    dst_ip = socket.inet_ntoa(frame[ip_off + 16 : ip_off + 20])
    l4_off = ip_off + ihl
    ip_end = min(len(frame), ip_off + tot_len) if tot_len >= ihl else len(frame)

    if proto == 6 and ip_end >= l4_off + 20:
        sport, dport, _seq, _ack, off_rsv, flags, window = struct.unpack(
            "!HHIIBBH", frame[l4_off : l4_off + 16]
        )
        # TCP SYN without ACK
        if (flags & 0x12) != 0x02:
            return None
        doff = (off_rsv >> 4) * 4
        if doff < 20 or ip_end < l4_off + doff:
            return None
        mss, ws_scale, sack_ok, ts_present, option_order = _parse_tcp_options(
            frame[l4_off + 20 : l4_off + doff]
        )
        return {
            "type": "tcp_syn",
            "ts": round(ts, 6),
            "src_ip": src_ip,
            "dst_ip": dst_ip,
            "sport": sport,
            "dport": dport,
            "window": window,
            "ws_scale": ws_scale,
            "mss": mss,
            "sack_ok": sack_ok,
            "ts_present": ts_present,
            "option_order": option_order,
            "ttl": ttl,
            "ipid": ipid,
        }

    if proto == 17 and ip_end >= l4_off + 8:
        sport, dport, udp_len = struct.unpack("!HHH", frame[l4_off : l4_off + 6])
        if sport in (67, 68) or dport in (67, 68):
            udp_end = min(ip_end, l4_off + udp_len) if udp_len >= 8 else ip_end
            parsed = _parse_dhcp(frame[l4_off + 8 : udp_end])
            if parsed is None:
                return None
            msg_type, opts = parsed
            return {
                "type": "dhcp",
                "ts": round(ts, 6),
                "src_ip": src_ip,
                "dst_ip": dst_ip,
                "sport": sport,
                "dport": dport,
                "msg_type": msg_type,
                "options": opts,
            }
        return None

    if proto == 1 and ip_end >= l4_off + 8:
        icmp_type = frame[l4_off]
        if icmp_type in (0, 8):
            payload = frame[l4_off + 8 : ip_end]
            return {
                "type": "icmp_echo",
                "ts": round(ts, 6),
                "src_ip": src_ip,
                "dst_ip": dst_ip,
                "icmp_type": icmp_type,
                "ttl": ttl,
                "ipid": ipid,
                "payload_len": len(payload),
                "payload_head": payload[:8].hex(),
            }
        return None

    return None


def main():
    parser = argparse.ArgumentParser(
        description="Adversarial raw-socket fingerprint probe (TCP SYN, DHCP, ICMP)"
    )
    parser.add_argument("--iface", required=True, help="Interface to capture on")
    parser.add_argument("--out", required=True, help="Output JSON Lines file path")
    parser.add_argument(
        "--duration",
        type=float,
        default=0.0,
        help="Capture duration in seconds (0 = until SIGTERM/SIGINT)",
    )
    args = parser.parse_args()

    signal.signal(signal.SIGTERM, _handle_signal)
    signal.signal(signal.SIGINT, _handle_signal)

    sock = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.ntohs(0x0003))
    sock.bind((args.iface, 0))
    sock.settimeout(0.25)

    deadline = (time.monotonic() + args.duration) if args.duration > 0 else None

    with open(args.out, "w", encoding="utf-8") as fp:
        while not STOP:
            if deadline is not None and time.monotonic() >= deadline:
                break
            try:
                frame = sock.recv(65535)
            except socket.timeout:
                continue
            except OSError:
                break
            rec = parse_frame(frame, time.time())
            if rec is not None:
                fp.write(json.dumps(rec, separators=(",", ":")) + "\n")
                fp.flush()

    sock.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
