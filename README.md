# 中国移动 H2-2 OpenWrt 与 TCL T30 Pro

2026-12-17 更新。H2-2 已从 U 盘优先方案迁移到内置 NAND，新增 R3D 网口诊断版。上级 TCL T30 Pro 为 H2 留出直连路径。H2 的 LAN1–3 和双频 Wi-Fi 共用一个局域网，都参与 H2 的 OpenClash 规则分流。

| 需要查看的内容 | 入口 |
|---|---|
| H2 内置系统、七分区和网口诊断 | [R3D 组包、源码构建与 4 小时测试](docs/r3d.md) · [通用内核](firmware/h2-2-r3d.zImage) |
| 上级 TCL T30 Pro | [硬件、固件来源、数据卷与 H2 例外](tcl/README.md) |
| 两台设备怎么接，如何避免二次代理 | [接线、分流、撤回与双频实测](network/README.md) |
| H2-2 的串口 | [实机照片和接线表](docs/hardware.md) |
| 旧 USB 优先版 | [v0.1.0 归档](https://github.com/bdtyjs/h2-2-openwrt/releases/tag/v0.1.0) |

**先确认硬件和分区。** 两版 H2 内核仅适用于各自的既有 OpenWrt 布局。设备树、启动顺序和回退条件不同。仓库不含整机备份、原厂首刷包、个人订阅、密码或设备校准数据。TCL 不使用 H2 的镜像和工具。H2 按普通以太网路由器使用，未验证光口接入运营商。

## 旧版归档 · v0.1.0 USB 优先

把 H2-2 改作有线和双频无线的普通路由。U-Boot 从 `kernel1` 加载内核。内核先找 U 盘上的 OpenWrt，找不到合格的 USB 根分区时回退到现有 NAND OpenWrt。

### USB 版下载和适用范围

- [下载 v0.1.0 刷机工具包](https://github.com/bdtyjs/h2-2-openwrt/archive/refs/tags/v0.1.0.zip)
- [实机照片与 UART 接线](docs/hardware.md)
- [组包、刷写范围和回退步骤](docs/flash.md)
- [从源码制作](docs/build.md)
- [启动验证和日常配置](docs/runtime.md)

公开包内的 [预编译内核](firmware/h2-2-usb-first.zImage) 来自 H2-2 实机测试版本。刷写前，用自己的 NAND 备份补入 U-Boot 启动描述符、两路无线校准数据和以太网地址。组包工具只在本机读取备份并生成文件，对路由器没有写操作。

**在已有兼容 OpenWrt 的 H2-2 上使用。** 刷写只涉及 `kernel1` 的 8 MiB 内核区，要求设备上已经具备可启动的 NAND OpenWrt UBI 和可用的串口恢复路径。需要另行准备兼容的 USB ext4 根分区。公开包未提供原厂系统到 OpenWrt 的首次安装镜像，也未验证光口接入运营商。

### USB 版实机验收

- NAND 内核完整 8 MiB 读回一致。原厂 `kernel0`、现有 UBI 和选槽设置均保留。
- 验证了插盘自动启动、缺盘回退和原配置恢复。重新插紧 U 盘后，监测 40 分钟未掉线，LuCI 241 次探测成功。
- 双频都完成手机 DHCP 和联网验证，OpenClash、PassWall 分别通过代理测试。最终冷启动实测双频、LuCI 和 PassWall 自动恢复。
- 测试中曾出现 USB 掉线。最后一轮冷启动恢复了功能，仍提示 ext4 记录过错误，待卸载后做文件系统检查。公开组包工具在本机离线复组并校验，未对另一台 H2-2 实机测试。

## 来源

Linux、OpenWrt 和 Sanechips 平台代码以各自的上游许可证为准。H2-2 使用了 [Zlion-Y 的 E2631 平台移植](https://github.com/Zlion-Y/zte-e2631-openwrt) 及其 [OpenWrt 镜像源](https://github.com/Zlion-Y/openwrt-sanechips-mirror) 作为起点。内核源代码差异、配置、初始 RAM 文件系统和构建脚本见 [source](source/) 和 [tools](tools/)。[许可证](LICENSE)
