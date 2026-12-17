# H2 与 TCL 的有线、双频和 OpenClash 分流

2026-12-17 更新。两台路由器各自提供 DHCP，交换机端口号按本机实测接线。两台设备都启用规则模式，每台客户端只在接入的那台路由器上匹配一次规则。

```text
上级路由器 LAN
  └─ TCL T30 Pro WAN
       ├─ br-lan  192.168.10.1/24   有线和双频 → TCL 规则
       └─ LAN3 ─────── H2-2 LAN4（WAN，DHCP）
                         └─ br-lan  192.168.50.1/24
                             ├─ LAN1 / LAN2 / LAN3 → H2 规则
                             └─ 2.4 GHz / 5 GHz    → H2 规则
```

TCL 按 H2 的 **WAN MAC** 对来自 H2 的流量跳过本机 OpenClash，继续交给常规路由与防火墙。见 [TCL 例外规则和验证](../tcl/README.md)。H2 内部取消有线与无线隔离后，Wi-Fi 客户端也能访问有线主机和 LuCI 登录页。仅把可信客户端接入这座网桥。WAN 仍单独分区，保持原有入站限制。两台设备各自的 LAN 仍是两个网段。

## H2 变更清单

下表是本机从独立无线桥迁移的差异。其他系统先按实际接口名和引用关系逐项核对。已使用统一 LAN 的设备可直接核对后两项。

| 项目 | 原策略 | 现策略 |
|---|---|---|
| `network.lan` | LAN1–3 在 `br-lan` | 不动，管理地址 `192.168.50.1/24`，LAN4 不入桥 |
| `wireless.h2_2g.network`、`wireless.h2_5g.network` | `h2test` | `lan`，检查 AP 客户端隔离开关 |
| DHCP | 无线独立 `192.168.77.0/24` | 共用 LAN 池 `192.168.50.100–249` |
| 旧桥及接口 | `network.h2bridge`、`network.h2test`、`dhcp.h2test` | 确认无其他引用后移除 |
| 旧防火墙段 | `firewall.h2test`、`h2_wifi_wan`、`h2_wifi_dns`、`h2_wifi_dhcp` | 移除这四个旧段，沿用 LAN → WAN 转发 |
| OpenClash | `lan_ac_white_ips` 只有旧无线网段 | `lan_ac_mode=1`，白名单仅 `192.168.50.0/24` |
| 自定义防火墙 | 只匹配 `br-h2test` 和旧网段 | 同时匹配 `br-lan` 和新网段，UDP 53 交给 DNS 链 |

保持 `proxy_mode=rule`、`router_self_proxy=0`，本次使用 Fake-IP，启用 UDP 代理，关闭 IPv6 代理。规则文件没有改动。直连也是一种规则判断结果。路由器自身发出的请求无法代替对客户端的分流测试。

## 迁移和撤回

1. 保持独立的管理通道，先在本地私下备份 `/etc/config/` 下的 network、wireless、dhcp、firewall、openclash 及 OpenClash 自定义钩子。确认没有其他待提交的 UCI 更改。应用网络变更会中断现有连接。
2. 从有线管理口按表迁移，保留 LAN 和 WAN 区域。核对 `fw4 check`、`uci changes` 和接口归属，再保存并应用。更改网桥、ACL 后还要同步处理旧钩子，否则新客户端可能继续绕过分流。
3. 如需复用 [H2 链首规则模板](h2-lan-scope.sh)，放到 H2 的 `/etc/openclash/custom/h2-lan-scope.sh`，仅 root 可写。先从 `openclash_custom_firewall_rules.sh` 移除原来插入 `H2 wired bypass` 或 `H2 LAN scope` 的代码，保留其他逻辑。重载 OpenClash 规则，使旧的无标签规则也退出。确认系统有 `flock`、`nft` 和三条 IPv4 链。
4. 在 H2 上先检查再应用。默认 `check` 只校验拟执行的 nft 批次。模板针对表中 UCI 名称及值，遇不匹配会停止。它不会代改 UCI、连接节点或重写配置文件。

```sh
cd /etc/openclash/custom
sh h2-lan-scope.sh check && sh h2-lan-scope.sh apply
```

需要跟随 OpenClash 重建规则时，在自定义钩子最终 `exit 0` 之前加入下面的调用。若有多个配置档，应放进对应档案的条件分支。重复执行会重建本模板的 7 条规则并重置相关计数。

```sh
sh /etc/openclash/custom/h2-lan-scope.sh apply || logger -t h2-lan-scope 'Check OpenClash chains and LAN settings'
```

撤回时先移除调用，再执行 `sh /etc/openclash/custom/h2-lan-scope.sh remove`，仅删除本模板的标签规则。恢复原隔离策略还需一并恢复同一份备份中的网络、无线、DHCP、防火墙、OpenClash 和自定义钩子，重载相关服务并让客户端重新取址。

## 验证分流

2026-12-17 的实机结果如下。通过源 IP、端口和目标核对 OpenClash 活动连接，同时测试 DNS、HTTPS 和 UDP。网页状态码本身不能确定走了哪条路径。

| H2 客户端 | DHCP | 百度 HTTPS | Google / Cloudflare 连通性页 | UDP 往返 |
|---|---|---|---|---|
| LAN3 | 50 网段 | DIRECT，200 | 代理，各 204 | 通过 |
| 2.4 GHz | 50 网段 | DIRECT，200 | 代理，各 204 | 通过 |
| 5 GHz | 50 网段 | DIRECT，200 | 代理，各 204 | 通过 |

同一台 Mac 将两个套接字分别绑定到 LAN3 和 Wi-Fi 网卡，关闭组播本机回环并核对接收接口。两个频段各自与 LAN3 的双向组播均通过。已核对有线中文 LuCI 登录及无线登录页可达。LAN1、LAN2 只核对了配置。调整期间设备和代理核心均未重启，原 4,114 条规则保持不变。这一轮仅验证功能，[4 小时测试](../docs/r3d.md)采用合并前的策略。公开模板增加了参数检查和标签清理，实机记录对应当时使用的本地钩子。

## 离线检查公开模板

在仓库根目录执行 `python3 tests/test-policy.py`。测试用临时文件和模拟命令检查规则生成、重复应用、撤回、无效输入和缺少链时的行为。它不会连接设备或修改防火墙。实际部署时仍需在目标路由器执行 `check` 并观察匹配计数。
