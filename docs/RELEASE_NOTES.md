# v0.3.1-preview.1 — Xiaomi 14 memcomp + LZ4KDS (SDDC) 与 `0028` MGLRU 代码页保护修正

发布日期：2026-12-29  
发布 commit（源码分支 `exp/v73-0028`）：7e52cf5494bc68eb40de7e89f7be6ba14429e24e  
官方正式 CI 构建（`mode=both`）：[`52492906590`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52492906590) — `build 与 kunit 全部 success（KMI 8811 符号 `missing 0 / added 0 / changed 0`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 493 项 `454 pass / 39 skip / 0 fail`）`

本版相对 `v0.3.0-preview.1` 新增补丁 `0028`，修复 6.1 上 MGLRU 代码页保护的“半生效”；默认压缩器仍为 **`lz4kds`**（内置 LZ4KD + SDDC v2），默认 TCP 拥塞控制仍为 **`bbr`**，MGLRU 内核默认开启。

## 适用范围

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
内核版本:    6.1.157-android14-11-g14047afecd8b-ab16012876
已验证槽位:  _b
```

## Release 资产（发布时生成并核对 SHA-256）

| 文件 | 大小（bytes） | SHA-256 |
| --- | ---: | --- |
| `boot_b_memcomp.img` | 100663296 | `ce40def16a966b0d72c5b250a13a7bce3b4085b0a9237b1fee19efbcfcdf5fe2` |
| `vendor_boot_b_memcomp.img` | 100663296 | `d5224378337a88f5c96ebce70da7a18668b3a0ebdc7691ab724d44ab95cb57c1` |
| `Image` | 35314176 | `f4632998f0c896cf4985340bd9151ea230ad392083341d48c5f05fc48d05078a` |
| `memcomp_selftest` | 781544 | `d1ac5b85c37addae4a70d8229b1c03594c3f0e18e9943e17b2fc3a813d6eaaa3` |
| `SHA256SUMS.txt` | 336 | `f8a378da10190cbe7d367ef484033f7bdde948fde082491194d75cde6edaf52b` |
| `houji-memcomp-v0.3.1-preview.1.zip` | 64477918 | `49b1e67cb2bfc4d1ba7cd2162ef3ee7c1cb0c4c0978173b85e66fdc60070a7f9` |

## 本版本新增内容

- **修正补丁 `0028`（第四批 / MGLRU 代码页保护补完）**：`0023` 的首次使用晋升逻辑在 6.1 上会在 `isolate_folio()` 隔离阶段丢失 `PG_referenced`，导致晋升结果无法被 `shrink_folio_list()` 观察到。`0028` 为首次使用的可执行文件页保留该标记，并在隔离已映射文件页时保留它。
- **不触碰导出符号**：改动仅在 `mm/vmscan.c` 内部逻辑与 KUnit 测试中。新增 `folio_is_exec_file_first_use()`、`folio_keep_referenced_on_isolate()`；匿名页隔离仍按原逻辑清除 `PG_referenced`，不改变匿名页回收节奏。
- **防循环**：保留的 `PG_referenced` 在 `shrink_folio_list()` 命中现有 `keep_locked` 路径，随后由 `evict_folios()` 回退循环清除并放回最年轻代（`max_seq`），每个标记只兑换一代宽限，不会在同一轮反复扫描空转或触发 `VM_WARN`。
- **专项 KUnit**：新增 2 个用例并更新原 1 个断言，覆盖首次使用判定、隔离阶段保留标记与可执行文件页晋升后 `PG_referenced` 状态。
- 默认压缩器、BBR、MGLRU 配置及 `v0.3.0-preview.1` 已包含的三批 7.3 回移补丁均保持不变。

## 验证

### KUnit 与 KMI
- 本地 KUnit 预验证：共 **493 项**，`454 pass / 39 skip / 0 fail`（较上一版 491 项新增 2 项）。
- 官方 CI `mode=both`（run [`52492906590`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52492906590)）：`build 与 kunit 全部 success（KMI 8811 符号 `missing 0 / added 0 / changed 0`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 493 项 `454 pass / 39 skip / 0 fail`）`
- `0028` 不涉及导出符号变更；`v0.3.0-preview.1` 的官方 CI（run `52462292136`）已确认 KMI 8811 个符号 `0 missing / 0 added / 0 changed`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`。

### 真机 A/B：MGLRU 代码页保护
- 条件：同一台电脑使用 clang 19 编译，两个镜像只相差 `0028`；基线 `boot_b` SHA-256 前缀 `157c54eadb4d97ff...`，修复版前缀 `540d75d4e03b5c25...`。每次刷入冷启动后运行 `mglru_ab_clean`：128 MiB `PROT_EXEC` 代码页 + 128 MiB 普通只读数据页交错逐页触摸，放入 256 MiB 限额 cgroup，同时分配 96 MiB 匿名内存施压，6 轮。

| 轮次 | 代码页平均驻留率 | 普通只读数据页平均驻留率 | `sys_pgsteal_file_delta` |
| --- | ---: | ---: | ---: |
| A1（基线，未打 `0028`） | 84.45% | 84.54% | 357182 |
| B1（修复，首次刷入） | 95.36% | 88.68% | 345291 |
| B2（修复，第二次独立刷入） | 97.76% | 87.20% | 327151 |

- 中等压力下代码页平均驻留率从约 **84.5%** 提升到约 **96.6%**，稳定高于普通只读数据页约 7–10 个百分点；三轮 `sys_pgsteal_file_delta` 均非零，确认回收真实发生。
- 排查依据：本地 kprobe 在压力窗口内记录 4118 次 exec 文件页 `folio_update_gen` 调用，全部晋升成功；此前代码页驻留率仍与普通数据页近似，定位到 6.1 隔离阶段清除 `PG_referenced` 导致“半生效”。
- 边界：高压力下代码页仍会与普通数据页一起下降；保护是相对优先级而非绝对不回收，普通数据缓存会更早让位。
- 测试完整性：实际完成 `A1-B1-B2`；A2 因手机重启后停在 fastboot 且 USB 断开未执行，B1/B2 两次独立刷入结果一致。
- 性能归属：epoll 约 330→278 ns 属于 `0027` 第三批，不是 `0028` 的效果。

### 第二、三批真机复核（2026-12-29）
- IPI `smp_call_function_single` 的 p99：`21.354 µs` → `3.44–4.84 µs`。
- epoll 惰性 timer slack：200 次阻塞调用全部命中 `select_estimate_accuracy`；300 万次就绪立即返回调用仅背景噪声 80 次。锁频 3.3 GHz 下 `ep_bench` 本次会话负载实测 `290.9–297.8 ns`，基线 `330.8–332.3 ns`。
- COW `do_wp_page`：kprobe 实测 262 万次 COW 写中仅 8093 次（0.31%）进入 `lru_add_drain()`。
- `filemap_get_read_batch` 运行期调用 522 万次，但 4 KB 随机读 `767–770 ns` 对比基线 `712 ns` 在波动范围内，未测出加速；F2FS 覆盖写、NAT 预读、futex hashmask 也未测出稳定收益。
- `0026` 的 `mmgrab/mmdrop`、kswapd boosted 保护及 F2FS GC plug / shrinker 属特定竞态/极端压力稳定性保护，代码已编入运行，未做破坏性专项触发。

## 安装与回滚

- 若系统版本与上面**完全一致**且已解锁、已备份原厂镜像：可直接刷入 `boot_b_memcomp.img` 与 `vendor_boot_b_memcomp.img`。
- 若系统 build 不同：请下载 `Image`，用仓库 `tools/boot_tool.py` 在你自己的同版本原厂 `boot` / `vendor_boot` 上重打包（`--cmdline "module_blacklist=zram,zsmalloc memcomp.compressor=lz4kds"`），具体命令见 [`docs/HOUJI_INSTALL.md`](https://github.com/devil966/android-gki-github-actions-ci-github-2/blob/main/docs/HOUJI_INSTALL.md)。
- 若装有会主动加载 `zram.ko` 的 KernelSU 模块 `comicfly_zram_lz4kds`，刷入前请禁用。
- 卡第一屏连不上电脑时，长按【电源 + 音量下】10–15 秒进米兔 FASTBOOT，刷回原厂 `boot` 与 `vendor_boot` 即可恢复。

> 仅用于匹配固件的已备份解锁设备。`boot`/`vendor_boot` 基于原厂镜像修改，含厂商二进制内容；请勿跨 OTA、跨固件或未解锁设备使用。第三方开发者预览作品，不提供数据安全或长期稳定性保证。

---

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
