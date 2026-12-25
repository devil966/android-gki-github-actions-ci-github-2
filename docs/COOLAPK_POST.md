# 酷安发布文案

> 发布前确认：仓库目前是私有状态时，请先公开仓库或替换下面的 GitHub 地址，
> 否则酷安读者无法访问。不要公开原厂 `boot`/`vendor_boot` 或包含个人设备
> 数据、设备序列号的日志。

## 标题

把 Linux 6.12 的 memcomp 搬到小米 14：Android 14 GKI 6.1 移植与真机验证

## 正文

先说结论：**memcomp 已经在一台小米 14（houji）上成功启动并完成
pageout/refault 验证**。当前实测环境是 Android 14 / OS4.0.2.0.XNCCN /
内核 build 16012876（GKI 6.1.157，KMI android14-11）。

先把限定条件写清楚：这是**开发者预览**，目前只验证了一台设备、一套固件和
一次冷启动后的短期运行；没有做长时间内存压力、续航或真实应用性能对比。
刷机会修改 `boot` 和 `vendor_boot`，请先备份原厂两个分区，不建议直接拿来
当主力日用。

【memcomp 是什么】

memcomp 不是又一个 swap 块设备，也不是 zram 的包装。它直接在内核内存管理
路径里压缩匿名页和 shmem 页，把压缩数据放进内存，在页表里写入 token；
再次访问时触发缺页并解压回映射。没有交换区时也能工作；配置交换区后，冷页
还可以写回磁盘。

这个方向来自 nakixii 的 Linux 6.12 RFC：

- 项目：https://github.com/nakixii/memcomp
- 上游分支：https://github.com/nakixii/linux/tree/memcomp/series-v1
- 原始酷安介绍：https://www.coolapk.com/feed/75125846

我做的是 Android 14 / ACK 6.1.157（r29）的移植和设备端验证，不是 memcomp
原作者。

【这次做了哪些事】

- 把 memcomp 整理成 17 个可以按顺序应用到 ACK 6.1 的补丁。
- 使用 `CONFIG_MEMCOMP=y`、`CONFIG_ZSMALLOC=y`、`CONFIG_CRYPTO_ZSTD=y`，
  并关闭 `CONFIG_ZRAM`、`CONFIG_ZSWAP`。
- 保留 `CONFIG_MODULE_SIG=y` 和 `CONFIG_MODVERSIONS=y`，但关闭
  `CONFIG_MODULE_SIG_PROTECT`。原因是原厂 `system_dlkm` 模块由厂商密钥签名，
  自编译内核无法复现；开启保护会先拒绝 `rfkill.ko`，最后导致 Wi-Fi/蓝牙
  模块加载失败、开机卡动画。这个取舍不影响 KMI 符号表。
- 修正 GKI 模块清单、`vendor_boot` 中的 `zram.ko` / `zsmalloc.ko`，并在
  boot cmdline 加上 `module_blacklist=zram,zsmalloc`，防止原厂 `system_dlkm`
  或 KernelSU 模块再次把它们加载回来。
- 搭建 GitHub Actions：同时构建 baseline 和 candidate，自动比对 KMI/CRC，
  运行 QEMU KUnit，并保留完整产物。

【实测数据】

- KMI：baseline 与 candidate 各 **8811** 个符号，missing 0 / added 0 /
  changed 0；6 个 `zs_*` 和 `module_layout` 的 CRC 全部匹配。
- ABI 报告：`abi_symbollist`、`abi_symbollist.report`、`abi.stg` 两侧
  SHA-256 完全一致。
- KUnit（x86_64 QEMU）：**476 项，437 通过，39 跳过，0 失败**。
- 真机启动：`sys.boot_completed=1`、开机动画停止；dmesg 出现
  `memcomp: using zstd`。
- 运行时：`compressor=zstd`、`exec_mode=page`；zram 块设备 0、`zram` 模块
  0、`zsmalloc` 外部模块 0、`node_cache=1`；`rfkill`、`cfg80211`、
  `mac80211`、`bluetooth` 全部正常加载。
- 真机 selftest：**3 通过、5 跳过、0 失败**。其中：

```text
ok 1 PAGEOUT: 256 memcomp PTEs (type 27), 0 present
ok 2 PAGEOUT/refault data integrity (all bytes)
ok 3 refault pagemap: all pages present, not swapped
```

5 个跳过项是因为当前测试环境没有 active swap，且默认不执行 swapoff，不是
失败。

- 稳定性：启动 ID 在 uptime 104 秒到 314 秒间保持不变，crash buffer 0 行，
  `cnd` 与 `system_server` 正常。

【项目地址与成品】

GitHub：https://github.com/devil966/android-gki-github-actions-ci-github-2

成品下载：https://github.com/devil966/android-gki-github-actions-ci-github-2/releases/tag/v0.1.0-preview.1

仓库包含 17 个补丁、Actions 工作流、KMI/CRC 比对脚本、boot/vendor_boot
重打包与校验工具、完整安装/回滚文档，以及这次验证的原始记录。Release 中
提供 `boot_b_memcomp.img`、`vendor_boot_b_memcomp.img`、`Image`、
`memcomp_selftest`、`SHA256SUMS.txt` 和完整 zip 包。

成品只适用于 Xiaomi 14 / Android 14 / `OS4.0.2.0.XNCCN` / build
`16012876`；boot/vendor_boot 基于该版本原厂镜像修改，请先校验 SHA-256 并
备份自己的原厂分区。其他固件版本请从自己的原厂镜像重新生成。

【目前还不能证明什么】

- 只测了单设备、单固件，没测多轮冷启动和长时间压力。
- 真机目前没有 active swap，swap-cache、写回和 swapoff 路径还未上机覆盖。
- 上游白皮书有 memcomp 的延迟/内存收益数据，但**本次没有在小米 14 上做
  zram 对照 benchmark**，所以我不把上游数字当成自己的真机性能结论。
- 仍然依赖实验补丁；OTA 后不能复用旧镜像。

后续会继续做长时间稳定性、不同固件和与 zram 的对照测试。欢迎拿到同版本
设备的人一起验证，但请先备份原厂 `boot_b` / `vendor_boot_b`，并把机型、
系统版本、内核 build 和失败日志一起反馈。

## 短版（动态/转发）

把 Linux 6.12 的 memcomp 内存压缩后端移植到了小米 14 的 Android 14 GKI
6.1 内核并完成真机验证：KMI 8811 个符号零差异，KUnit 476 项 0 失败，
真机 pageout/refault 通过，观测到 256 个 memcomp PTE（type 27）。

目前是开发者预览：只测了一台 houji / OS4.0.2.0.XNCCN / build 16012876，
还没做长期压力和与 zram 的性能对照。项目、补丁和成品已放 GitHub：
https://github.com/devil966/android-gki-github-actions-ci-github-2

memcomp 原作者：https://github.com/nakixii/memcomp

## 发布前检查

1. 确认 GitHub 仓库与 Releases 页面在未登录浏览器中也能访问。
2. 不要把个人的原厂备份、日志、设备序列号或账户信息打包上传。
3. 在帖子开头保留“开发者预览、仅验证单一固件、刷机前备份”的提示。
