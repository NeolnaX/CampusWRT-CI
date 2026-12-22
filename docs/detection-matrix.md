# CampusWRT 校园网防检测覆盖矩阵

下表列出常见高校校园网多终端/共享网络检测维度在 CampusWRT 中的实际实现位置、是否执行归一，以及自动化验证方式。

| 维度 | 实现位置 | 是否归一 | 验证方式 |
| --- | --- | --- | --- |
| TTL | `Packages/campusguard/campusguard/files/lib/campusguard/nft_rules.sh`、`ua2f-rs/uarf-ebpf/src/main.rs` | 是 | `Scripts/test-x86-vm.sh`（`wan1.pcap`/`wan2.pcap` + `Scripts/probe/fingerprint_probe.py` 断言 LAN→WAN1 `ttl==128`、WAN2 `ttl==64`、traceroute `ttl==4` 透传）及实机 `campusguard-audit` |
| IPID | `ua2f-rs/uarf-ebpf/src/main.rs`、`ua2f-rs/uarf-core/src/l3_desync.rs` | 是 | `Scripts/test-x86-vm.sh`（`wan1.pcap` + `Scripts/probe/fingerprint_probe.py` 断言 DF=1 报文 `ipid==0`）及实机 `campusguard-audit` |
| DSCP/ECN | `Packages/campusguard/campusguard/files/lib/campusguard/nft_rules.sh`、`ua2f-rs/uarf-ebpf/src/main.rs`、`Packages/campusguard/campusguard/files/etc/init.d/campusguard` | 是 | `Scripts/test-x86-vm.sh`（`wan1.pcap` 断言出向 `tos=0x0`，并校验内核 `tcp_ecn=0`）及实机 `campusguard-audit` |
| SYN TS | `ua2f-rs/uarf-core/src/l3_desync.rs`、`Packages/campusguard/campusguard/files/etc/init.d/campusguard` | 是 | `Scripts/test-x86-vm.sh`（`wan1.pcap` + `Scripts/probe/fingerprint_probe.py` 断言 `ts_present==false` 与 `tcp_timestamps=0`）及实机 `campusguard-audit` |
| SYN window | `ua2f-rs/uarf-ebpf/src/main.rs`、`ua2f-rs/uarf-core/src/l3_desync.rs`（`--tcp-init-window` 可选开启） | 是 | `ua2f-rs` 单元测试校验改写与校验和更新；`Scripts/probe/fingerprint_probe.py` 记录实际 `window` |
| WS scale | 未实现 | 否 | `Scripts/probe/fingerprint_probe.py` 采集原始 `ws_scale` 写入 `fingerprint.json`（仅观测） |
| MSS | 未实现 | 否 | `Scripts/probe/fingerprint_probe.py` 采集原始 `mss` 写入 `fingerprint.json`（仅观测） |
| UA(HTTP) | `ua2f-rs/uarf-core/src/http_dfa.rs`、`ua2f-rs/uarf-core/src/main.rs` | 是 | `Scripts/test-x86-vm.sh`（单终端、双 WAN 分流、MacBook 覆盖与 `f_fill` 实时 HTTP 回显断言） |
| UA(HTTPS) | 不在实现范围（见 `ua2f-rs/README.md`） | 否 | `uarf-core` 将非明文 HTTP 流量标记 `ct mark=43` 旁路放行，不解密 TLS |
| DHCP 60/55/12/61 | `Packages/campusguard/campusguard/files/lib/campusguard/dhcp_fingerprint.sh`、`Packages/campusguard/campusguard/files/etc/uci-defaults/99-campusguard` | 是 | `Scripts/test-x86-vm.sh`（`dnsmasq1.log`/`dnsmasq2.log` + `Scripts/probe/fingerprint_probe.py` 断言 WAN1 Option 60=`MSFT 5.0` 并采集 12/55/60/61 原始 hex） |
| IPv6 Hop Limit / NAT66 | `Packages/campusguard/campusguard/files/lib/campusguard/ipv6_guard.sh`、`nft_rules.sh`、`ua2f-rs/uarf-ebpf/src/main.rs` | 是 | 支持严格纯 IPv4 阻断（关闭 LAN RA/DHCPv6 + 过滤 AAAA + 拒绝转发）或 NAT66 单终端伪装（LAN 仅分配 ULA + `masquerade` + `hop_limit` 归一），并由 `campusguard-audit` 实时检测公网 IPv6 泄漏 |
| WAN MAC OUI | `Packages/campusauth/campusauth/files/usr/bin/multidial-ctl`（单线多拨虚拟口默认生成真实大厂网卡 OUI；物理主 WAN 不强改） | 部分 | 单线多拨虚拟网口使用真实 PC/手机 OUI 前缀；物理主 WAN 保留原厂硬件 MAC 以兼容端口/账号 MAC 绑定 |
| JA3/JA4 | 未实现（`ua2f-rs/uarf-core/src/l3_desync.rs` 仅提供可选首包 DPI Desync 乱序/低 TTL 注入） | 否 | `Scripts/test-x86-vm.sh` 8.6 仅验证 Desync 启用时的连通性与零 `nf_ct_seqadj` 告警 |
| QUIC 行为 | `Packages/campusguard/campusguard/files/lib/campusguard/nft_rules.sh`、`ua2f-rs/uarf-ebpf/src/main.rs`（`block_quic` 可选拦截 UDP/443 回退 TCP） | 是 | `Scripts/test-x86-vm.sh` 断言开启 `block_quic=1` 后 UDP/443 返回 ICMP Reject |
| telemetry 域名 | `Packages/campusguard/campusguard/files/lib/campusguard/dns_rules.sh` | 是 | `Scripts/test-x86-vm.sh` 断言 `android.bugly.qq.com` DNS 劫持并返回 `0.0.0.0` |

### 未归一维度说明

表格中标记为 `否` 的维度未在路由器透明转发层强行改写，主要基于协议安全性与校园网兼容性权衡：首先，**WS scale** 与 **MSS** 直接参与端到端 TCP 窗口缩放因子与分段上限协商，在无连接状态代理的 L3/L4 路径上篡改 `WS scale` 会导致收发双方窗口换算错位、连接卡死，而改写 `MSS` 若超过链路 MTU 会引发黑洞丢包（目前通过 `fingerprint_probe.py` 持续记录 `ws_scale`/`mss`/`sack_ok`/`option_order` 作为后续评估基线）；其次，**UA(HTTPS)** 与 **JA3/JA4** 属于加密 TLS 握手及应用层密文特征，路由器侧若要改写必须引入 TLS MITM 根证书劫持或用户态透明重签代理，这会破坏证书固定（Certificate Pinning）应用并带来严重安全风险，因此项目明确只做明文 HTTP 改写与可选的 TCP 首包 Desync；最后，物理主 WAN 的 **MAC OUI** 在多数高校与账号/端口 MAC 绑定机制强耦合，默认强改物理 WAN OUI 容易导致认证拒绝或无法上线，因此保留默认硬件 MAC，仅在单线多拨 `macvlan` 虚拟接口中采用真实大厂 OUI 前缀。
