# TCL T30 Pro · 上级路由与 H2 分流

本机为中国移动 QAX3000GE V1.0，硬件 V02，1A 校准分支。IPQ5018、256 MiB 内存、128 MiB SPI NAND。TCL 使用独立的 OpenWrt 适配，切勿使用仓库根目录的 H2 内核、设备树、串口电平或组包工具。

## 固件与启动记录

使用 [FlyFish-go/H3C-Magic-NSS v0.1.0-pre.8](https://github.com/FlyFish-go/H3C-Magic-NSS/releases/tag/v0.1.0-pre.8) 的 T30 Pro 版本，Linux 6.18.64。由上游提供固件和安装说明。这里附上核对过的 [两个上游文件的 SHA-256](upstream.sha256)，未重新分发第三方镜像。下载这两个文件到同一目录后可以运行 `sha256sum -c /path/to/tcl/upstream.sha256`。摘要只能检查文件内容，机型、分支、槽位及升级入口仍需另行核实。

1. 对照板型和 [上游设备资料](https://github.com/FlyFish-go/IPQ50XX-Uboot/blob/main/site/devices/tcl-t30-pro.yaml)。JP1 是 1.8 V 逻辑，本机 TX 测得约 1.87 V。使用对应电平的转换器，VCC 留空。H2 的 3.3 V 发送线不能直接接到 TCL。
2. 实验机先备份 NAND 主区、引导环境和校准数据，再用 RAM 环境核对板型、根卷、串口和网络。主区备份不含 OOB，未演练整机恢复。每台设备都应保留自己的 ART 和备份。
3. 保留原厂 U-Boot 2016.01 和选槽机制。实测手动启动新槽后，U-Boot 复位和 OpenWrt 软重启各一次，均自动进入 NAND OpenWrt，配置保留。旧槽改作数据卷后，原厂系统已无法从该槽启动。
4. 实测管理地址 `192.168.10.1/24`。TCL 自己的有线与双频均在 `br-lan`，WAN 接上级。原系统的端口标签和 OpenWrt 接口名可能不同，先对照链路、DHCP 与网桥转发表。

## 可选数据卷

以下是这台已完成迁移的样机布局，偏移右端不含。仅为记录，其他固件可能把这个范围作为升级目标。

| 分区 | 物理范围 | 用途 |
|---|---|---|
| mtd16，rootfs | `0x04340000–0x07d00000` | `ubi0` 上现用系统与可写层 |
| mtd17，rootfs_1 | `0x00980000–0x04340000` | 原厂槽改作 `ubi1_0`，卷名 `tcl_data`，挂在 `/mnt/data` |

当时新卷可用约 44.67 MiB，`/overlay` 另有约 8.27 MiB。数据卷的空间不会自动并入软件安装空间。备份前须确认升级工具不会覆盖原厂槽。

[挂载服务模板](tcl-data) 仅用于已经准备好的同布局数据卷，不创建卷、不擦除分区。模板保留板型、分区偏移、挂载状态、卷名和标记检查，将本机专用的 UBI 镜像序号改为读取本地 `/etc/tcl-data.image-seq`。首次附加前需独立核实已有卷的镜像序号，文件内容为 8 位小写十六进制。不能凭一个分区号就把未知卷登记为数据卷。标记 `/mnt/data/.tcl-data-volume` 必须符合脚本中的预期，先只读挂载，验证后再切为读写。无对应卷时跳过此服务。路由与分流不依赖它。

## 让 H2 的客户端只经过一次规则判断

接线为 **TCL LAN3 → H2 LAN4（WAN）**。在 TCL 上匹配 `br-lan` 入站和 H2 的 WAN 源 MAC，在 OpenClash 的 TCP、UDP、DNS 链开头执行 `return`。原有防火墙和 NAT 继续工作，TCL 的其他客户端仍用自己的规则。H2 的客户端按 [H2 侧规则](../network/README.md) 分流。不要同时在两台路由器上安装同一份脚本。

1. H2 上用 `ubus call network.interface.wan status` 查实际三层网卡，再从 `ip link show` 获取该网卡地址。用 TCL 上的 DHCP 租约、邻居表和 FDB 交叉确认。只使用 H2 的 WAN MAC。DHCP 地址可以变化，换 WAN 网卡或克隆 MAC 后必须重新核实。
2. 在 TCL 备份 `/etc/openclash/custom/openclash_custom_firewall_rules.sh`。将 [tcl-h2-direct.sh](tcl-h2-direct.sh) 放入同一目录，仅 root 可写。本地新建 `h2-wan.mac`，只写一行小写、冒号分隔的 MAC，权限 600，勿提交。需要 `flock`、`awk`、`nft` 和运行中的 OpenClash。
3. 在 TCL 执行下面的核对。默认 `check` 只检查现有规则及待执行批次。模板要求三个 IPv4 链都存在，按需处理同名的 `_v6` 链。实机 IPv6 代理保持关闭。

```sh
cd /etc/openclash/custom
sh tcl-h2-direct.sh check && sh tcl-h2-direct.sh apply
sh tcl-h2-direct.sh check
for c in openclash openclash_mangle openclash_dns_redirect; do
    nft -a list chain inet fw4 "$c"
done
```

确认各链第一条为目标设备的返回规则，且每链只有一个 `tcl-h2-direct` 标签。命令输出包含本地地址，分享前要脱敏。如需随 OpenClash 恢复，在自定义钩子的最后一个 `exit 0` 之前加入以下调用，保留其他逻辑。

```sh
sh /etc/openclash/custom/tcl-h2-direct.sh apply || logger -t tcl-h2-direct 'Check H2 bypass rules'
```

撤回时先移除调用，再运行 `sh /etc/openclash/custom/tcl-h2-direct.sh remove` 并复核标签消失。该操作仅删除这一标签的规则。修改上游拓扑、启用不同代理模式或在两台设备之间增加三层路由时要重新验证。

## 验证记录

- 2026-12-13，TCL 有线客户端访问百度返回 200，连通性测试页返回 204。手机分别连接 TCL 的 2.4 GHz 和 5 GHz，百度匹配 DIRECT，Google 有代理链和双向流量。
- 接入 H2 后，从 H2 本机查询百度、苹果中国、腾讯，共得到 5 个公网 IPv4 地址。TCL 直连的对照客户端仍可获得 Fake-IP。H2 发起 HTTPS 请求时，TCL 三条例外的计数均增加，连接跟踪显示外部 443 端口，TCL 代理面板中来自 H2 的活动连接为零。重复执行本机钩子后每条链仍只有一条例外。
- 2026-12-16，复核 TCL 仍有三条例外。TCL 采用 `st_gmac`，eth1 发送环配有 512 个描述符。H2 的 R3D 限制单次在途包数，两项指标不能直接比较。TCL 未应用 H2 的 DMA 补丁。

实机记录对应当时的设备专用脚本。公开模板另加了输入检查和缺链保护，发布前只做离线测试。
