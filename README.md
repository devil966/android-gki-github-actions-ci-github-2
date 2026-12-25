# Xiaomi 14 (houji) GKI 6.1 memcomp

[![Build Xiaomi 14 GKI 6.1 memcomp](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/workflows/memcomp_phase2.yml/badge.svg?branch=memcomp-phase2)](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/workflows/memcomp_phase2.yml)

把 [`nakixii/memcomp`](https://github.com/nakixii/memcomp) 的同步 memcomp
内存压缩后端移植到小米 14（`houji`）使用的 Android 14 GKI 6.1.157
内核。当前基线为 AOSP ACK
`android14-6.1-2025-12_r29`（KMI `android14-11`，build `16012876`）。

> **状态：开发者预览。** 目前只在一台小米 14 / Android 14 /
> `OS4.0.2.0.XNCCN` / build `16012876` 上完成刷入与短期稳定性验证。
> 这不是生产级内核，也没有做长期内存压力和性能对比。刷错设备、槽位或
> 固件版本可能导致无法开机；请先备份原厂 `boot_b` 与 `vendor_boot_b`。

## 成品下载

可直接刷入的最终成品放在
[GitHub Releases](https://github.com/devil966/android-gki-github-actions-ci-github-2/releases)：

- `boot_b_memcomp.img`：已写入 `module_blacklist=zram,zsmalloc` 的 boot
  镜像
- `vendor_boot_b_memcomp.img`：已移除 zram/zsmalloc 模块并重写加载表的
  vendor_boot 镜像
- `Image`：Candidate 原始内核 Image
- `memcomp_selftest`：AArch64 静态自检程序
- `SHA256SUMS.txt`：以上文件的校验和
- `houji-memcomp-v0.1.0-preview.1.zip`：完整打包版本

完整发布说明见 [`docs/RELEASE_NOTES.md`](docs/RELEASE_NOTES.md)。

当前成品只适用于 Xiaomi 14（`houji`）、Android 14 /
`OS4.0.2.0.XNCCN` / build `16012876`。其中 boot/vendor_boot 是基于原厂镜像
修改得到的，包含原厂厂商二进制内容；请只在你自己的同版本设备上用于测试，
不要跨固件或跨 OTA 使用。

## 已验证结果

2026-12-25 的最新 CI 运行：
[`51748746212`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/51748746212)
（`build` 与 `kunit` 均成功）。

| 检查项 | 实测结果 |
| --- | --- |
| 目标内核 | `6.1.157-android14-11-g14047afecd8b-ab16012876` |
| KMI 符号 | baseline 8811、candidate 8811；missing 0 / added 0 / changed 0 |
| 关键 CRC | 6 个 `zs_*` 与 `module_layout` 全部一致 |
| ABI 报告 | `abi_symbollist`、`abi_symbollist.report`、`abi.stg` 两侧 SHA-256 相同 |
| KUnit（x86_64 QEMU） | 476 项：437 通过、39 跳过、0 失败 |
| 真机启动 | `sys.boot_completed=1`、`init.svc.bootanim=stopped` |
| memcomp 运行时 | `dmesg: memcomp: using zstd`；`compressor=zstd`、`exec_mode=page` |
| zram 拓扑 | zram 块设备 0、`zram` 模块 0、`zsmalloc` 模块 0、`node_cache=1` |
| 关键系统模块 | `rfkill`、`cfg80211`、`mac80211`、`bluetooth` 均正常加载 |
| 真机 selftest | 3 通过、5 跳过、0 失败；观测到 256 个 memcomp PTE（type 27），数据完整性与 refault 通过 |
| 稳定性窗口 | 启动 ID 连续超过 300 秒不变，crash buffer 0 行，`cnd` 与 `system_server` 正常 |

真机 5 个跳过项是因为当前没有 active swap，且默认不允许执行 swapoff；
详见 [`docs/VERIFICATION.md`](docs/VERIFICATION.md)。

## 实现要点

- `memcomp-patches/` 包含 17 个按顺序应用的 ACK 6.1 移植补丁。
- 目标配置为 `CONFIG_MEMCOMP=y`、`CONFIG_ZSMALLOC=y`、
  `CONFIG_CRYPTO_ZSTD=y`，并关闭 `CONFIG_ZRAM`、`CONFIG_ZSWAP`。
- 保留 `CONFIG_MODULE_SIG=y` 与 `CONFIG_MODVERSIONS=y`，但必须关闭
  `CONFIG_MODULE_SIG_PROTECT`：自编译内核无法匹配原厂
  `system_dlkm` 的签名密钥，开启保护会先拒绝 `rfkill.ko`，随后导致
  Wi-Fi/蓝牙模块缺符号并卡在开机动画。
- `modules.bzl` 不再把 `zram.ko`、`zsmalloc.ko` 作为外置 GKI 模块发布。
  设备端的 `vendor_boot` 需要删除这两个 `.ko` 并重写
  `modules.load`/`modules.dep`；`boot` 需追加
  `module_blacklist=zram,zsmalloc`，防止原厂 `system_dlkm` 或其他
  KernelSU 模块再次加载它们。
- 若设备启用了会主动加载 `zram.ko` 的 KernelSU 模块
  `comicfly_zram_lz4kds`，刷入前必须临时禁用它。

## 仓库结构

```text
.github/workflows/memcomp_phase2.yml   CI：baseline/candidate、KUnit、KMI/CRC 校验
memcomp-patches/                        17 个 ACK 6.1 移植补丁
memcomp-ci/scripts/                     打补丁、配置、收集产物、KMI/CRC 比对
tools/                                  boot/vendor_boot 重打包、镜像校验、IKCONFIG 提取
docs/                                   真机安装、验证记录、酷安发布文案
scripts/ 与 .github/workflows/build_kernel.yml
                                        Stage 1 遗留文件，memcomp Phase 2 workflow 不使用
```

## 构建

`memcomp_phase2.yml` 在推送到 `memcomp-phase2` 或手动触发时运行，支持：

- `both`：构建 baseline 与 candidate，并执行完整 KMI/CRC 对比
- `baseline`：只构建原版 ACK 基线
- `candidate`：只构建带 17 个 memcomp 补丁的候选内核

Workflow 会先锁定 AOSP release 与 common commit，再分别构建：

```text
artifact: memcomp-phase2-artifacts
  baseline/Image
  candidate/Image
  candidate/kernel_aarch64_Module.symvers
  candidate-abi/
  reports/symvers.txt

artifact: memcomp-phase2-kunit
  kunit-x86_64.log
```

当前构建不使用 LTO（`--lto=none`），并保留确定的 KMI 版本字符串：
`6.1.157-android14-11-g14047afecd8b-ab16012876`。

## 设备安装

如果设备恰好是上述系统/build，可以直接下载 Release 中的
`boot_b_memcomp.img` 与 `vendor_boot_b_memcomp.img`，先用
`SHA256SUMS.txt` 校验，再按安装文档刷入。

如果固件版本不同，请从自己的同版本固件中提取原厂 `boot_b` 与
`vendor_boot_b`，用 Candidate `Image` 在本地重打包；仓库中的
`tools/boot_tool.py` 与 `tools/verify_images.py` 可以完成这一步。

完整步骤、校验命令和回滚流程见
[`docs/HOUJI_INSTALL.md`](docs/HOUJI_INSTALL.md)。核心要求：

- 仅适用于 `houji`、KMI `android14-11`、build `16012876`，且仅限于已备份
  原厂镜像的解锁设备。
- 只刷当前槽 `b`；先确认 `current-slot: b` 与 `unlocked: yes`。
- 修改 `boot_b` 与 `vendor_boot_b`，不要刷 `init_boot`。
- 刷前临时禁用 `comicfly_zram_lz4kds`，否则它会尝试重新加载 zram。
- 不要跨 OTA 复用镜像；系统升级后必须从新固件重新提取并重打包。

## 验证方法

可复现的配置、KMI、KUnit 和真机检查记录见
[`docs/VERIFICATION.md`](docs/VERIFICATION.md)。手机端关键命令：

```sh
su -c 'zcat /proc/config.gz | grep -E "MEMCOMP|ZSMALLOC|ZRAM|MODULE_SIG_PROTECT"'
su -c 'cat /sys/kernel/mm/memcomp/compressor'
su -c 'cat /sys/kernel/mm/memcomp/exec_mode'
su -c 'dmesg | grep "memcomp: using zstd"'
```

设备端 `memcomp_selftest` 需要从应用补丁后的
`common/tools/testing/selftests/vm` 编译，或者在构建它的同一套 AOSP
环境中获得 AArch64 二进制。

## 已知限制

- 只验证了一台设备、一套 HyperOS/Android 14 固件和一次完整启动；尚未做
  多轮冷启动、长时间内存压力、应用驻留率或续航测试。
- 当前配置没有 active swap。真机 selftest 的 pageout/refault 已通过，
  但 swap-cache、writeback 与 swapoff 路径未在真机验证。
- `boot_compressor=unavailable` 与 `async_enabled=unavailable` 是当前
  build 的预期返回值；实际压缩器由 `compressor=zstd` 表示。
- 关闭 `CONFIG_MODULE_SIG_PROTECT` 是本移植的兼容性取舍，不等于关闭
  `MODULE_SIG` 或 `MODVERSIONS`。
- 禁用 zram 后，原有的 zram 压缩内存方案及依赖它的第三方模块不可用。
- 这不是 nakixii 或小米官方项目，不提供稳定性或数据安全保证。

## 上游与致谢

- `nakixii/memcomp`：memcomp 的 RFC 补丁、白皮书和复现实验：
  <https://github.com/nakixii/memcomp>
- 上游内核分支：
  <https://github.com/nakixii/linux/tree/memcomp/series-v1>
- 原始酷安介绍帖：
  <https://www.coolapk.com/feed/75125846>
- AOSP Common Kernel / Kleaf 构建系统。

`memcomp-patches/` 中的内核代码保留上游的 SPDX 标识；补丁作者与来源见
各补丁头和上述上游链接。
