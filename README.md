# Xiaomi 14 (houji) GKI 6.1 memcomp + LZ4KDS (SDDC) 内核

[![Build Xiaomi 14 GKI 6.1 memcomp](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/workflows/memcomp_phase2.yml/badge.svg?branch=main)](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/workflows/memcomp_phase2.yml)

把 [`nakixii/memcomp`](https://github.com/nakixii/memcomp) 的同步内存压缩换出后端移植到小米 14（`houji`）的 Android 14 GKI 6.1.157 内核，并在此之上加入内置 `LZ4KD` / `LZ4KDS`（带 SDDC v2 重复页去重与增量压缩）、默认 BBR、MGLRU 优化，以及来自 Linux 7.3 内核的三批安全性能回移补丁和一项 `0028` 代码页保护修正补丁。

- 基线：AOSP Common Kernel `android14-6.1-2025-12_r29`，提交 `14047afecd8bfcb7685edf2d88bb65bbffa31f25`，KMI `android14-11`，build `16012876`。
- 内核版本字符串：`6.1.157-android14-11-g14047afecd8b-ab16012876`（与原厂一致，无末尾 `+`）。

> **状态：开发者预览。** 目前在一台小米 14 / Android 14 / HyperOS `OS4.0.2.0.XNCCN` / build `16012876` 上完成多轮刷入、冷启动与测试验证。
> 这不是生产级内核，也不是 nakixii 或小米官方项目。刷错机型、槽位或固件版本可能导致无法开机，请先备份原厂 `boot_b` 与 `vendor_boot_b`。

## 成品下载

最新成品放在 [GitHub Releases](https://github.com/devil966/android-gki-github-actions-ci-github-2/releases)，包含：

- `boot_b_memcomp.img`：替换为 Candidate 内核、写入 `module_blacklist=zram,zsmalloc memcomp.compressor=lz4kds` 的 boot 镜像
- `vendor_boot_b_memcomp.img`：已移除 zram/zsmalloc 模块并重写 `modules.load` / `modules.dep` 的 vendor_boot 镜像
- `Image`：Candidate 原始内核 Image（可用于自定义固件重打包）
- `memcomp_selftest`：AArch64 静态自检程序
- `SHA256SUMS.txt`：全部发布文件的 SHA-256 校验值
- `houji-memcomp-<版本>.zip`：以上全部文件的打包压缩包

完整发布说明见 [`docs/RELEASE_NOTES.md`](docs/RELEASE_NOTES.md)。

最新稳定预览为 `v0.3.1-preview.1`（含 `0028` 修复，正式 CI 全绿并发布）：[`v0.3.1-preview.1`](https://github.com/devil966/android-gki-github-actions-ci-github-2/releases/tag/v0.3.1-preview.1)；[`v0.3.0-preview.1`](https://github.com/devil966/android-gki-github-actions-ci-github-2/releases/tag/v0.3.0-preview.1) 为首批 7.3 回移版本。

## 已内置功能

### 内存压缩与去重（memcomp）
- 同步内存压换（无需 zram 块设备、无 `zram.ko` / `zsmalloc.ko` 外置模块）。
- 内置压缩器支持：`lz4kds`（默认，含 SDDC v2）、`lz4kd`、`lz4`、`zstd`。启动时由 boot cmdline 参数 `memcomp.compressor=` 选择，启动完成后锁定。
- SDDC v2（`lz4kds`）：后台异步观察队列（前台写入零额外同步编码开销）、Head/Tail 采样与扩展匹配排序、普通在池页原地提升为共享源（不额外复制一份）、alias 共享与增量 delta 压缩、无效任务去重与空转扫描跳过。可通过 `/sys/kernel/mm/memcomp/sddc` 查看运行计数。

### 网络与回收
- 内置 `CONFIG_TCP_CONG_BBR=y`，默认拥塞控制为 `bbr`；保留 `CONFIG_NET_SCH_FQ=y`。内核编译默认 `default_qdisc` 保持原厂默认 `pfifo_fast`；仓库附带 `tools/95_memcomp_tune.sh` 开机脚本，可在开机后自动设置 `bbr`、`fq` 和 MGLRU（见安装文档第 10 节）。

### Linux 7.3（及一项标注的 7.4）安全回移补丁
已核对的前三批满足 KMI 8811 符号零差异（`missing 0 / added 0 / changed 0`）和 `module_layout` / `zs_*` CRC 完全不变；`0028` 同样不触碰导出符号，其官方 CI（run [`52492906590`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52492906590)）结果：`build 与 kunit 全部 success（KMI 8811 符号 `missing 0 / added 0 / changed 0`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 493 项 `454 pass / 39 skip / 0 fail`）`。

- 第一批（`0023`）：MGLRU 可执行代码页优先保护、MGLRU 不可回收页回收路径修复（`b64727d264`、`0ee06ee38a`、`f7e698e326` 等价逻辑）；zsmalloc `zs_free()` 物理页在 `pool->lock` 外归还（6.1 安全适配）。
- 第二批（`0024`–`0026`）：
  - `smp_call_function_single()` 同步等待前提前放开抢占（`cdf0ba15c089`）
  - MGLRU 页类型批量记账一致性修复（`766f584cb627`，注：此修复上游合入于 7.4）
  - F2FS checkpoint NAT 预读（`1db4b3609aa`）、缓存内覆盖写快路径（`222bc257a15`）
  - futex 预计算哈希掩码（`e3924279e51`）
  - MGLRU 页表扫描改用 `mmgrab/mmdrop` 不再抬高 `mm_users`（`d14514c66cb9`）、watermark boost 期间不累计 `kswapd_failures`（`3cf41edc2067`）
- 第三批（`0027`）：
  - `epoll` 仅在真正睡眠前计算 timer slack（`f797d7b64eb4`）
  - COW 写保护缺页复用减少冗余 `lru_add_drain()`（`8d596d8b81ef`）
  - `filemap_get_read_batch()` 减少多余 XArray 迭代（`e1c345582c97`）
  - swap 预读去掉多余 `lru_add_drain()`（`a4519e5b648a`）
  - F2FS GC 阶段间定期下发 I/O plug（`7ec199117c32`）与 extent 缓存回收避免冗余扫描（`7173538c41d6`）
- 第四批 / 修正补丁（`0028`）：修复 6.1 上 MGLRU 代码页保护“半生效”——隔离阶段保留已映射文件页的 `PG_referenced`，让首次使用的可执行文件页在回收决策阶段真正获得一次保护宽限（附 2 个专项 KUnit 用例）。

### 关键配置取舍
- 保留 `CONFIG_MODULE_SIG=y` 与 `CONFIG_MODVERSIONS=y`，但必须关闭 `CONFIG_MODULE_SIG_PROTECT`：自编译内核无法匹配原厂 `system_dlkm` 模块的签名密钥，开启 `MODULE_SIG_PROTECT` 会导致 `rfkill.ko` 等原厂模块拒绝加载并卡死在开机阶段。
- `modules.bzl` 不再把 `zram.ko`、`zsmalloc.ko` 作为外置 GKI 模块发布；设备端 `vendor_boot` 已删除这两个 `.ko` 并重写加载表，`boot` 已加 `module_blacklist=zram,zsmalloc`。
- 若安装了会主动加载 `zram.ko` 的第三方 KernelSU 模块（例如 `comicfly_zram_lz4kds`），刷入前必须禁用。

## 仓库结构

```text
.github/workflows/memcomp_phase2.yml   CI：baseline/candidate、KUnit、KMI/CRC 校验
memcomp-patches/                      按文件名排序应用的 0001–0028（共 28 个补丁）ACK 6.1 移植
memcomp-ci/scripts/                   打补丁、规范化配置、收集产物、KMI/CRC 比对
tools/                                boot/vendor_boot 重打包、镜像校验、IKCONFIG 提取、95_memcomp_tune.sh 开机脚本
docs/                                 安装、验证、发布记录与酷安文案
```

## 构建

`memcomp_phase2.yml` 支持手动触发（`workflow_dispatch`，输入 `mode=both|baseline|candidate`）。完整 `mode=both` 会构建 baseline 与 candidate、运行 x86_64 KUnit 并强制比对 KMI 符号与厂商 CRC（非允许项变化则直接失败，不上传错误成品）。

```powershell
gh workflow run memcomp_phase2.yml --repo devil966/android-gki-github-actions-ci-github-2 --ref main -f mode=both
```

## 安装与验证

- 安装、预检、刷入、启动验收与回滚：[`docs/HOUJI_INSTALL.md`](docs/HOUJI_INSTALL.md)
- 验证记录与实测数据：[`docs/VERIFICATION.md`](docs/VERIFICATION.md)
- 版本发布说明：[`docs/RELEASE_NOTES.md`](docs/RELEASE_NOTES.md)

## 上游与致谢

- `nakixii/memcomp`：memcomp 原始 RFC 补丁、白皮书与复现实验 <https://github.com/nakixii/memcomp>
- 上游内核分支：<https://github.com/nakixii/linux/tree/memcomp/series-v1>
- LZ4KD / SDDC 思路来源及社区参考实现、Linux 上游相关补丁作者（Barry Song、Suren Baghdasaryan、Yongpeng Yang、Wenjie Qi、Usama Arif、Daeho Jeong、Chuyi Zhou 等）
- 原始酷安介绍帖：<https://www.coolapk.com/feed/75125846>
- AOSP Common Kernel / Kleaf 构建系统
