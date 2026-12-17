# 构建方法和源码来源

> 本页记录 v0.1.0 USB 优先版。已迁移到内置 NAND 的七分区设备请看 [R3D 说明](r3d.md)。

发布的 ARM `zImage` 采用 Linux 6.18.55。平台起点是 [OpenWrt Sanechips 镜像的 db8b8d4 提交](https://github.com/Zlion-Y/openwrt-sanechips-mirror/tree/db8b8d4130457dbe46558a7cea872dd2dae539e6)，参考项目是 [Zlion-Y/zte-e2631-openwrt](https://github.com/Zlion-Y/zte-e2631-openwrt)。本仓库提供实际构建内核相对 Linux 6.18.55 原始源码的差异、实际配置与早期启动脚本。

源码包版本和 SHA-256 如下。OpenWrt SDK 或预先构建的 OpenWrt 目标树也要与这套 ABI 匹配。

| 组件 | 对应源码 | SHA-256 |
|---|---|---|
| Linux | [linux-6.18.55.tar.xz](https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.18.55.tar.xz) | `f410638061a165c12f42ab871d2f3fcd525515359b5faeee80969cff84524df9` |
| BusyBox | [busybox-1.38.0.tar.bz2](https://busybox.net/downloads/busybox-1.38.0.tar.bz2) | `34f9ea6ff8636f2c9241153b9114eefa9e65674a45318ae1ef95bb5f31c53bb2` |
| musl | [musl-1.2.6.tar.gz](https://downloads.openwrt.org/sources/musl-1.2.6.tar.gz) | `d585fd3b613c66151fc3249e8ed44f77020cb5e6c1e635a616d3f9f82460512a` |
| GCC/libgcc | [gcc-14.4.0.tar.xz](https://ftp.gnu.org/gnu/gcc/gcc-14.4.0/gcc-14.4.0.tar.xz) | `752b6f567beac83159c77a7680b1316bdd784738bff9a9d070112c09da90f6d9` |

BusyBox 使用 [配置](../source/busybox.config) 和 [OpenWrt 补丁](../source/busybox-openwrt-patches/)。musl 使用 [OpenWrt 补丁](../source/musl-openwrt-patches/)，由同一个 ARM Cortex-A9 软浮点 musl EABI 工具链提供。libgcc 来自相同版本的 [OpenWrt GCC 工具链构建规则](https://github.com/Zlion-Y/openwrt-sanechips-mirror/tree/db8b8d4130457dbe46558a7cea872dd2dae539e6/toolchain/gcc)。验证环境的 feeds 提交为 packages `ec6a771309d36ce0b7f18f57aa780161a0a46b76` 和 LuCI `d419987ce96278ac48ed969700bbb5d6c02a01db`。这些用户空间组件沿用各自的上游许可证。

## 内核与初始 RAM 文件系统

在 Linux 上准备 GCC、make、flex、bison、bc、libssl 开发头文件、git、cpio、xz、设备树编译器，以及兼容的 ARM 交叉工具链。示例使用 `firmware/early-runtime/` 中实机版内置的三个 ARM 运行文件 `bin/busybox`、`lib/libc.so` 和 `lib/libgcc_s.so.1`。也可传入自己用上述对应源码构建出的目标目录。测试使用 `arm-openwrt-linux-muslgnueabi-` GCC 14.4.0。替换下面的绝对路径后执行。

```sh
repo=$(pwd)
tar -xf /path/to/linux-6.18.55.tar.xz
git -C linux-6.18.55 apply --check "$repo/source/linux-6.18.55-h2.patch"
git -C linux-6.18.55 apply "$repo/source/linux-6.18.55-h2.patch"

export STAGING_DIR=/path/to/openwrt/staging_dir/target-arm_cortex-a9_musl_eabi
bash tools/build-kernel.sh "$repo/linux-6.18.55" \
  /path/to/toolchain/bin/arm-openwrt-linux-muslgnueabi- \
  "$repo/firmware/early-runtime" "$repo/build"
```

会生成 `build/h2-2-usb-first.zImage`、`build/initramfs.cpio` 以及 `build/kernel-build/` 下的模块和符号表。构建环境不同会影响二进制哈希。自行构建的内核可用 `tools/pack.py --zimage build/h2-2-usb-first.zImage` 组包。若 USB 上的模块来自不同构建，核对 vermagic 和导出符号，必要时同内核一起替换。Linux 构建补丁、设备树和早期启动代码均在本仓库，不依赖个人设备备份来编译内核。

## 已验证的内核改动

- ARM 设备树保留 L2 I/O 读锁和 A/B 槽布局。对第二路 PCIe 保留约 7 ms 的复位保持，并在 MT7663 探测前恢复 PCI 核心分配的 BAR，处理软重启后首次 MMIO 访问失效。
- 内建 DWC2、DWC3/xHCI、USB 存储、SCSI 和 ext4。早期脚本按实际 xHCI 控制器路径枚举分区，并用本机根标记校验 USB。
- 禁止早期自动挂接名为 `ubi` 的 NAND 分区。USB 启动时直接使用 USB 根，只有回退时才附加既有 UBI，保留原 `rootfs_data`。
- 组包时重新编译设备树，并在本机填入无线校准与 MAC。已用私人备份离线核对，输出的内核字节和设备树属性与已实测镜像一致，镜像 CRC 与内核区边界均通过。

`tests/` 提供 ARM 早期选择器的离线分支结果和已验收环境的模块符号检查。缺盘、延迟枚举、根标记错误和挂载失败均有测试。
