# v0.3.0-preview.1 — Xiaomi 14 memcomp + LZ4KDS (SDDC) 与三批 7.3 优化

发布日期：2026-12-29  
发布 commit（源码分支 `exp/v73-batch3` / 同步 `main`）：`43852930205a00943703b64e70de5dfe2cf653f2`  
官方正式 CI 构建：[`52462292136`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52462292136)（`build` 与 `kunit` 全部成功）

## 适用范围

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
内核版本:    6.1.157-android14-11-g14047afecd8b-ab16012876
已验证槽位:  _b
```

默认压缩器为 **`lz4kds`**（内置 LZ4KD + SDDC v2），默认 TCP 拥塞控制为 **`bbr`**，MGLRU 内核默认开启。

## Release 资产（SHA-256 已核对）

| 文件 | 大小（bytes） | SHA-256 |
| --- | ---: | --- |
| `boot_b_memcomp.img` | 100663296 | `50EB42207EB8D7338BDD4673DB93195E10C217A7DA90F073706C2F9C185C6DDE` |
| `vendor_boot_b_memcomp.img` | 100663296 | `D5224378337A88F5C96EBCE70DA7A18668B3A0EBDC7691AB724D44AB95CB57C1` |
| `Image` | 35314176 | `2AE5E4E6A78727270ADA810DA1CA97EF9AD56031BFE6CE0CEDFB99B63F471641` |
| `memcomp_selftest` | 781544 | `D1AC5B85C37ADDAE4A70D8229B1C03594C3F0E18E9943E17B2FC3A813D6EAAA3` |
| `SHA256SUMS.txt` | 336 | `8E8DEAC86D97DA673CF080BFB47B9F6AD5A6FB6E2332AD2A1116B944E996DC06` |
| `houji-memcomp-v0.3.0-preview.1.zip` | 64477299 | `18E1A768E33FBCFF75FBCA6929F634F0062DD6C0EEB46D3F90C8FAC0F2FD73CD` |

## 本版本新增内容
- **默认压缩器切换为 `lz4kds`**（内置 LZ4KD + SDDC v2 去重/增量压缩层），同时保留 `lz4kd`、`lz4`、`zstd` 可选。
- **SDDC v2**：后台异步观察队列、Head/Tail 内容采样与匹配度排序、普通在池页原地提升为共享源、alias 共享与增量压缩、重复任务去重和编码槽空转跳过。
- **网络**：默认开启 BBR（`CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`）。
- **7.3 安全回移第一批（`0023`）**：MGLRU 代码页优先保护、unevictable 页回收路径修复、zsmalloc `zs_free()` 物理页锁外释放。
- **7.3 安全回移第二批（`0024`–`0026`）**：SMP IPI 等待前提前放开抢占、MGLRU 类型计数一致性修复、F2FS checkpoint NAT 预读、F2FS 缓存覆盖写快路径、futex 预计算 hashmask、MGLRU `mmgrab/mmdrop` 释放阻塞修复、`kswapd_failures` boost 保护。
- **7.3 安全回移第三批（`0027`）**：epoll 惰性 timer slack 计算、COW 减少冗余 LRU drain、`filemap_get_read_batch` 减少 XArray 查找、swap 预读去多余 LRU drain、F2FS GC 定期下发 plug 与 shrinker 避免冗余扫描。
- **MGLRU 默认配置开启**：系统默认 `enabled` 为 `0x0003`，无需第三方模块强开（也可在开机脚本中设置）。

### 验证
- 官方 CI `mode=both`：build 与 kunit 全绿；KMI 8811 符号 `0 missing / 0 added / 0 changed`；`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`。
- KUnit：491 项，`452 pass / 39 skip / 0 fail`。
- 真机：刷入后冷启动正常，原厂模块全部加载，`compressor=lz4kds`、TCP `bbr`、MGLRU `0x0003`，selftest `3 pass / 0 fail / 5 skip`。

## 已验证（全部实测通过）

- 官方 CI `mode=both`：KMI baseline/candidate 各 8811 个符号，`missing 0 / added 0 / changed 0`；6 个 `zs_*` 与 `module_layout` (`0xea759d7f`) CRC 全部 `EXPECTED_OK`。
- 云端 KUnit：491 项，`452 pass / 39 skip / 0 fail`。
- 本发布成品真机验收（直接刷入上述 `boot_b_memcomp.img` 冷启动）：
  - `sys.boot_completed=1`、`init.svc.bootanim=stopped`，分区 SHA-256 与上表一致；
  - 原厂 499 个模块全部加载（`lsmod=499`），Wi-Fi 与基带正常，无 `disagrees about version`；
  - `compressor=lz4kds`、`exec_mode=page`、TCP 拥塞控制 `bbr`、MGLRU `0x0003`；
  - `memcomp_selftest` 输出 `pass:3 fail:0 xpass:0 xfail:0 skip:5 error:0`，256 个 memcomp PTE（type 27）数据完整性与 refault 通过；
  - SDDC v2 后台去重/增量压缩运行正常，`proof_failures=0`。

## 安装与回滚

- 若系统版本与上面**完全一致**且已解锁、已备份原厂镜像：可直接刷入 `boot_b_memcomp.img` 与 `vendor_boot_b_memcomp.img`。
- 若系统 build 不同：请下载 `Image`，用仓库 `tools/boot_tool.py` 在你自己的同版本原厂 `boot` / `vendor_boot` 上重打包（`--cmdline "module_blacklist=zram,zsmalloc memcomp.compressor=lz4kds"`），具体命令见 [`docs/HOUJI_INSTALL.md`](https://github.com/devil966/android-gki-github-actions-ci-github-2/blob/main/docs/HOUJI_INSTALL.md)。
- 若装有会主动加载 `zram.ko` 的 KernelSU 模块 `comicfly_zram_lz4kds`，刷入前请禁用。
- 卡第一屏连不上电脑时，长按【电源 + 音量下】10–15 秒进米兔 FASTBOOT，刷回原厂 `boot` 与 `vendor_boot` 即可恢复。

> 仅用于匹配固件的已备份解锁设备。`boot`/`vendor_boot` 基于原厂镜像修改，含厂商二进制内容；请勿跨 OTA、跨固件或未解锁设备使用。第三方开发者预览作品，不提供数据安全或长期稳定性保证。

## 历史版本

## v0.1.0-preview.1（2026-12-25）
首个面向 Xiaomi 14（`houji`）的 memcomp Phase 2 开发者预览版，默认 `zstd` 压缩器，核心同步压换后端跑通，KMI 8811 符号零差异，KUnit 476 项通过。