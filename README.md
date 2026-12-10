# 中国移动 H2-2 OpenWrt

把 H2-2 改作有线和双频无线的普通路由。U-Boot 从 `kernel1` 加载内核。内核先找 U 盘上的 OpenWrt，找不到合格的 USB 根分区时回退到现有 NAND OpenWrt。

## 下载和适用范围

- [下载 v0.1.0 刷机工具包](https://github.com/dongshixiong/h2-2-openwrt/archive/refs/tags/v0.1.0.zip)
- [实机照片与 UART 接线](docs/hardware.md)
- [组包、刷写范围和回退步骤](docs/flash.md)
- [从源码制作](docs/build.md)
- [启动验证和日常配置](docs/runtime.md)

公开包内的 [预编译内核](firmware/h2-2-usb-first.zImage) 来自 H2-2 实机测试版本。刷写前，用自己的 NAND 备份补入 U-Boot 启动描述符、两路无线校准数据和以太网地址。组包工具只在本机读取备份并生成文件，对路由器没有写操作。

**在已有兼容 OpenWrt 的 H2-2 上使用。** 刷写只涉及 `kernel1` 的 8 MiB 内核区，要求设备上已经具备可启动的 NAND OpenWrt UBI 和可用的串口恢复路径。需要另行准备兼容的 USB ext4 根分区。公开包未提供原厂系统到 OpenWrt 的首次安装镜像，也未验证光口接入运营商。

## 实机验收

- NAND 内核完整 8 MiB 读回一致。原厂 `kernel0`、现有 UBI 和选槽设置均保留。
- 验证了插盘自动启动、缺盘回退和原配置恢复。重新插紧 U 盘后，监测 40 分钟未掉线，LuCI 241 次探测成功。
- 双频都完成手机 DHCP 和联网验证，OpenClash、PassWall 分别通过代理测试。最终冷启动实测双频、LuCI 和 PassWall 自动恢复。
- 测试中曾出现 USB 掉线。最后一轮冷启动恢复了功能，仍提示 ext4 记录过错误，待卸载后做文件系统检查。公开组包工具在本机离线复组并校验，未对另一台 H2-2 实机测试。

## 来源

Linux、OpenWrt 和 Sanechips 平台代码以各自的上游许可证为准。H2-2 使用了 [Zlion-Y 的 E2631 平台移植](https://github.com/Zlion-Y/zte-e2631-openwrt) 及其 [OpenWrt 镜像源](https://github.com/Zlion-Y/openwrt-sanechips-mirror) 作为起点。内核源代码差异、配置、初始 RAM 文件系统和构建脚本见 [source](source/) 和 [tools](tools/)。[许可证](LICENSE)
