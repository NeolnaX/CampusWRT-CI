# CampusWRT 鏍″洯缃戦槻妫€娴嬭鐩栫煩闃?
涓嬭〃鍒楀嚭甯歌楂樻牎鏍″洯缃戝缁堢/鍏变韩缃戠粶妫€娴嬬淮搴﹀湪 CampusWRT 涓殑瀹為檯瀹炵幇浣嶇疆銆佹槸鍚︽墽琛屽綊涓€锛屼互鍙婅嚜鍔ㄥ寲楠岃瘉鏂瑰紡銆?
| 缁村害 | 瀹炵幇浣嶇疆 | 鏄惁褰掍竴 | 楠岃瘉鏂瑰紡 |
| --- | --- | --- | --- |
| TTL | `Packages/campusguard/campusguard/files/lib/campusguard/nft_rules.sh`銆乣ua2f-rs/uarf-ebpf/src/main.rs` | 鏄?| `Scripts/test-x86-vm.sh`锛坄wan1.pcap`/`wan2.pcap` + `Scripts/probe/fingerprint_probe.py` 鏂█ LAN鈫扺AN1 `ttl==128`銆乄AN2 `ttl==64`銆乼raceroute `ttl==4` 閫忎紶锛?|
| IPID | `ua2f-rs/uarf-ebpf/src/main.rs`銆乣ua2f-rs/uarf-core/src/l3_desync.rs` | 鏄?| `Scripts/test-x86-vm.sh`锛坄wan1.pcap` + `Scripts/probe/fingerprint_probe.py` 鏂█ DF=1 鎶ユ枃 `ipid==0`锛?|
| DSCP/ECN | `Packages/campusguard/campusguard/files/lib/campusguard/nft_rules.sh`銆乣ua2f-rs/uarf-ebpf/src/main.rs`銆乣Packages/campusguard/campusguard/files/etc/init.d/campusguard` | 鏄?| `Scripts/test-x86-vm.sh`锛坄wan1.pcap` 鏂█鍑哄悜 `tos=0x0`锛屽苟鏍￠獙鍐呮牳 `tcp_ecn=0`锛?|
| SYN TS | `ua2f-rs/uarf-core/src/l3_desync.rs`銆乣Packages/campusguard/campusguard/files/etc/init.d/campusguard` | 鏄?| `Scripts/test-x86-vm.sh`锛坄wan1.pcap` + `Scripts/probe/fingerprint_probe.py` 鏂█ `ts_present==false` 涓?`tcp_timestamps=0`锛?|
| SYN window | `ua2f-rs/uarf-ebpf/src/main.rs`銆乣ua2f-rs/uarf-core/src/l3_desync.rs`锛坄--tcp-init-window` 鍙€夊紑鍚級 | 鏄?| `ua2f-rs` 鍗曞厓娴嬭瘯鏍￠獙鏀瑰啓涓庢牎楠屽拰鏇存柊锛沗Scripts/probe/fingerprint_probe.py` 璁板綍瀹為檯 `window` |
| WS scale | 鏈疄鐜?| 鍚?| `Scripts/probe/fingerprint_probe.py` 閲囬泦鍘熷 `ws_scale` 鍐欏叆 `fingerprint.json`锛堜粎瑙傛祴锛?|
| MSS | 鏈疄鐜?| 鍚?| `Scripts/probe/fingerprint_probe.py` 閲囬泦鍘熷 `mss` 鍐欏叆 `fingerprint.json`锛堜粎瑙傛祴锛?|
| UA(HTTP) | `ua2f-rs/uarf-core/src/http_dfa.rs`銆乣ua2f-rs/uarf-core/src/main.rs` | 鏄?| `Scripts/test-x86-vm.sh`锛堝崟缁堢銆佸弻 WAN 鍒嗘祦銆丮acBook 瑕嗙洊涓?`f_fill` 瀹炴椂 HTTP 鍥炴樉鏂█锛?|
| UA(HTTPS) | 涓嶅湪瀹炵幇鑼冨洿锛堣 `ua2f-rs/README.md`锛?| 鍚?| `ua2f-core` 灏嗛潪鏄庢枃 HTTP 娴侀噺鏍囪 `ct mark=43` 鏃佽矾鏀捐锛屼笉瑙ｅ瘑 TLS |
| DHCP 60/55/12/61 | `Packages/campusguard/campusguard/files/lib/campusguard/dhcp_fingerprint.sh`銆乣Packages/campusguard/campusguard/files/etc/uci-defaults/99-campusguard` | 鏄?| `Scripts/test-x86-vm.sh`锛坄dnsmasq1.log`/`dnsmasq2.log` + `Scripts/probe/fingerprint_probe.py` 鏂█ WAN1 Option 60=`MSFT 5.0` 骞堕噰闆?12/55/60/61 鍘熷 hex锛?|
| WAN MAC OUI | `Packages/campusguard/campusguard/files/lib/campusguard/dual_wan.sh`锛堜粎鍗曞彛 `macvlan` 鍓彛鐢熸垚鍥哄畾鏈湴绠＄悊 MAC锛岀墿鐞嗕富 WAN 涓嶆敼鍐?OUI锛?| 鍚?| `Scripts/test-x86-vm.sh` 浠呴獙璇?`cg_wan_mb` 鐙珛鑾峰彇 DHCP 鍦板潃锛屼笉鍋氬巶鍟?OUI 鏂█ |
| JA3/JA4 | 鏈疄鐜帮紙`ua2f-rs/uarf-core/src/l3_desync.rs` 浠呮彁渚涘彲閫夐鍖?DPI Desync 涔卞簭/浣?TTL 娉ㄥ叆锛?| 鍚?| `Scripts/test-x86-vm.sh` 8.6 浠呴獙璇?Desync 鍚敤鏃剁殑杩為€氭€т笌闆?`nf_ct_seqadj` 鍛婅 |
| QUIC 琛屼负 | `Packages/campusguard/campusguard/files/lib/campusguard/nft_rules.sh`銆乣ua2f-rs/uarf-ebpf/src/main.rs`锛坄block_quic` 鍙€夋嫤鎴?UDP/443 鍥為€€ TCP锛?| 鏄?| `Scripts/test-x86-vm.sh` 鏂█寮€鍚?`block_quic=1` 鍚?UDP/443 杩斿洖 ICMP Reject |
| telemetry 鍩熷悕 | `Packages/campusguard/campusguard/files/lib/campusguard/dns_rules.sh` | 鏄?| `Scripts/test-x86-vm.sh` 鏂█ `android.bugly.qq.com` DNS 鍔寔骞惰繑鍥?`0.0.0.0` |

### 鏈綊涓€缁村害璇存槑

琛ㄦ牸涓爣璁颁负 `鍚 鐨勭淮搴︽湭鍦ㄨ矾鐢卞櫒閫忔槑杞彂灞傚己琛屾敼鍐欙紝涓昏鍩轰簬鍗忚瀹夊叏鎬т笌鏍″洯缃戝吋瀹规€ф潈琛★細棣栧厛锛?*WS scale** 涓?**MSS** 鐩存帴鍙備笌绔埌绔?TCP 绐楀彛缂╂斁鍥犲瓙涓庡垎娈典笂闄愬崗鍟嗭紝鍦ㄦ棤杩炴帴鐘舵€佷唬鐞嗙殑 L3/L4 璺緞涓婄鏀?`WS scale` 浼氬鑷存敹鍙戝弻鏂圭獥鍙ｆ崲绠楅敊浣嶃€佽繛鎺ュ崱姝伙紝鑰屾敼鍐?`MSS` 鑻ヨ秴杩囬摼璺?MTU 浼氬紩鍙戦粦娲炰涪鍖咃紙鐩墠閫氳繃 `fingerprint_probe.py` 鎸佺画璁板綍 `ws_scale`/`mss`/`sack_ok`/`option_order` 浣滀负鍚庣画璇勪及鍩虹嚎锛夛紱鍏舵锛?*UA(HTTPS)** 涓?**JA3/JA4** 灞炰簬鍔犲瘑 TLS 鎻℃墜鍙婂簲鐢ㄥ眰瀵嗘枃鐗瑰緛锛岃矾鐢卞櫒渚ц嫢瑕佹敼鍐欏繀椤诲紩鍏?TLS MITM 鏍硅瘉涔﹀姭鎸佹垨鐢ㄦ埛鎬侀€忔槑閲嶇浠ｇ悊锛岃繖浼氱牬鍧忚瘉涔﹀浐瀹氾紙Certificate Pinning锛夊簲鐢ㄥ苟甯︽潵涓ラ噸瀹夊叏椋庨櫓锛屽洜姝ら」鐩槑纭彧鍋氭槑鏂?HTTP 鏀瑰啓涓庡彲閫夌殑 TCP 棣栧寘 Desync锛涙渶鍚庯紝**WAN MAC OUI** 鍦ㄥ鏁伴珮鏍′笌璐﹀彿/绔彛 MAC 缁戝畾鏈哄埗寮鸿€﹀悎锛岄粯璁ゅ己鏀圭墿鐞?WAN OUI 瀹规槗瀵艰嚧璁よ瘉鎷掔粷鎴栨棤娉曚笂绾匡紝鍥犳淇濈暀榛樿纭欢 MAC锛屼粎鍦ㄥ崟缃戝彛 `macvlan` 鍙岀粓绔ā寮忎笅涓哄壇鎺ュ彛鐢熸垚鐙珛鎸佷箙 MAC銆?