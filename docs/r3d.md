# H2-2 R3D · 从内置 NAND 启动

本分支用于已经完成七分区迁移的 CMCC H2-2（ZX279128S，256 MiB SPI NAND）。主系统、回退系统、LuCI 和 OpenClash 均须预先准备好。这里发布的是内核、驱动和早期启动代码。**不能直接用于原厂网页、LuCI 或 sysupgrade。** 旧 USB 版、其他硬件版本和 TCL 都不能套用这里的布局。

## 启动与存储

U-Boot 加载 `kernel1`。早期用户空间先核实分区几何、UBI 卷表和状态，再只读挂载 SquashFS 检查启动文件。默认先试 mtd5，拒绝且清理成功后再试 mtd2。出现 `Type 2 and Enter` 时，3 秒内输入 `2` 并回车可单次选 mtd2。清理不完整时停止切换。两个根系统共用一个 kernel1，若内核或引导器损坏，要另走串口恢复路径。正常自动启动不依赖串口或 U 盘。

| MTD | 用途 | 物理范围，右端不含 | MiB |
|---|---|---|---:|
| 0 | protected-before-slot1，只读 | `0x00000000–0x00200000` | 2 |
| 1 | kernel1，只读 | `0x02200000–0x02a00000` | 8 |
| 2 | ubi，旧 OpenWrt 回退 | `0x02a00000–0x04200000` | 24 |
| 3 | protected-after-slot1，只读 | `0x04200000–0x06000000` | 30 |
| 4 | openwrt-data，独立数据卷 | `0x00200000–0x02200000` | 32 |
| 5 | h2-internal，主系统 | `0x06000000–0x0fc00000` | 156 |
| 6 | protected-tail，只读 | `0x0fc00000–0x10000000` | 4 |

MTD 编号按设备树定义顺序排列。该样机原厂 kernel0 已用作 mtd4，无法再切回原厂槽。R3D 更新本身只替换 kernel1。若当前机器仍保留原厂区域，**停在这里**。更改设备树不会自动创建可启动的系统或完成数据迁移。

- [早期选择器](../source/r3d/h2-root-select.sh) 和 [UBI 检查程序](../source/r3d/h2-ubi.c) 对卷数、类型、保留块数和板级布局有约束，普通 OpenWrt 根镜像可能无法通过。
- mtd5 需有 `rootfs` 和 `rootfs_data`，检查 `/etc/h2-internal-root-id` 中的 `H2-INTERNAL-156-SMP-R1`、可执行的 `/etc/openclash/core/clash_meta`、非空的 `/usr/lib/lua/luci/i18n/base.zh-cn.lmo` 等。伪造标记无法解决 ABI 或分区不兼容。
- [数据卷服务](../source/internal/h2-data) 适用于已有 `h2data` 卷，依赖系统里的 `/sbin/h2-ubi`，挂载点为 `/mnt/h2-data`。它不增加 `/overlay` 的容量。[OpenClash 定时任务补丁](../source/internal/0002-openclash-cron.patch) 记录空值参与数值比较引起 `sh: out of range` 的处理，属于特定用户空间版本，不能应用到 Linux 源码树。

## 离线组包

在仓库根目录使用 Python 3.9+ 和 device-tree-compiler（含 fdtget、fdtput）。先核实备份的来源、完整性、ECC 和坏块记录。使用本机 256 MiB NAND 主数据备份，不含 OOB。工具只读备份中 kernel1 的 480 字节启动描述符和 4 MiB WLAN 区，不会探测路由器，也不会验证在线系统已经迁移。

```sh
sha256sum -c SHA256SUMS
python3 tools/pack.py --variant r3d \
    --nand-backup /private/path/to/full-nand-data.bin --out out
(cd out && sha256sum -c SHA256SUMS)
```

输出 `h2-2-r3d.uImage` 和页对齐的 `h2-2-kernel1.nand.bin`。输出中包含本机无线校准和地址，仅供本机保管。默认根据 EEPROM 生成一组本地管理地址。要保留原地址，应先确认四口基址连续，再用 `--base-mac` 指定自己设备的以太网基址。WAN 地址变化后须复核 [TCL 例外](../tcl/README.md)。组包程序默认仍为 USB 版，需要明确指定 `--variant r3d`。

## 从源码复建

取 [构建说明](build.md) 对应的原始 Linux 6.18.55 源码、OpenWrt 工具链和依赖。以下命令从仓库根目录开始，使用全新源码目录。R3D 在源码树内编译，已有 `.config` 时会停止。单独指定构建目录，避免和 USB 版混用。

```sh
set -eu
repo=$(pwd)
tree="$repo/build/linux-6.18.55"
mkdir -p "$repo/build"
tar -C "$repo/build" -xf /path/to/linux-6.18.55.tar.xz
git -C "$tree" apply "$repo/source/linux-6.18.55-h2.patch"
for patch in "$repo"/source/r3d/000*.patch; do
    git -C "$tree" apply --check "$patch"
    git -C "$tree" apply "$patch"
done
python3 tests/r3d/test-select.py
python3 tests/r3d/test-guard.py "$tree"
export STAGING_DIR=/path/to/openwrt/staging_dir/target-arm_cortex-a9_musl_eabi
H2_VARIANT=r3d bash tools/build-kernel.sh "$tree" \
    /path/to/toolchain/bin/arm-openwrt-linux-muslgnueabi- \
    "$repo/firmware/early-runtime" "$repo/build/r3d"
```

内核补丁顺序为 0001（双核 SRAM 启动顺序）、0003（DMA 监测）、0004（移除手动触发入口）、0005（单包发送）、0006（故障历史）。如需打包自编译内核，在上面的 R3D 组包命令中另加 `--zimage build/r3d/h2-2-r3d.zImage`。自编译内核要单独核对模块兼容性，并先做 RAM 验证。

### 复核结果

- [通用 R3D zImage](../firmware/h2-2-r3d.zImage) 的 SHA-256 为 `0cc172ec03050f6560f51b11236d6414c383ba07a33e36dbf823f7ad2059d0e7`。设备树另行生成。用实机原地址和本机备份复组，生成的 4,356,096 字节文件与当时的候选逐字节相同。
- 从原始源码应用公开补丁并重编后，initramfs 逐字节一致，排序后的 8,374 条 vmlinux 导出符号清单一致。未压缩 Image 共 15,332,352 字节，差异仅在两个 20 字节 GNU Build ID。压缩文件的摘要因此不同。仓库提供实测版内核。
- 实机更新涉及 `0x02200000–0x02640000`，共 34 个 128 KiB 擦除块。整区 8 MiB 读回与预期一致，内核区 ECC 纠正及失败增量均为 0。另在主系统备份时记录到可纠正位，无不可纠正错误。其余六区摘要一致。没有修改 BootImageNum。上述范围仅描述这次操作，未提供自动擦写工具。

## 发送队列和验证范围

R3 将 LAN/WAN 共享发送环限制为一次只交给硬件一个包，在锁内按 TX_DONE 确认完成。仍忙时推迟提交，代价可能是峰值吞吐下降。R3D 增加 `h2_trace` 和 `dma_state` 关联诊断，在首次确认停滞、执行恢复前冻结最后 32 次采样、12 条提交元数据和 3 个描述符。约每 250 ms 检查一次，约 2.5 秒判定停滞，连续恢复尝试上限两次。诊断不会额外读取会清零的 TX_DONE。

2026-12-16 19:58:41 至 23:58:41（北京时间），实机从 NAND 内置系统运行 4 小时。

| 项目 | 结果 |
|---|---|
| 串口、LAN3、WAN 网关 | 各 7,201 / 7,201 |
| 双频与载波 | 481 / 481 |
| 分流与传输 | 48 / 48 组分流，24 / 24 组双向传输 |
| 无线实连 | 同一台 Mac 交替连接，各频段 5 次，另有 4 组与 LAN3 并发传输 |
| TX | 完成数增加 531,963，积压峰值 1，停滞 0 次 |

这一轮没有复现发送卡死，未验证真实卡死后的自动恢复，根因仍未确定。测试时无线还在独立的 77 网段。次日 [合并局域网与分流验证](../network/README.md) 只覆盖功能，不能当作新策略的 4 小时稳定性测试。
