# 验证记录与实测数据

本文汇总当前最新代码基线（补丁 `0001`–`0031`，对应 `v0.3.2-preview.2`）的验证记录。所有数字均区分“官方 CI 构建”“上游提交原始数据”与“本机实测”，未测项不作保证。`v0.3.0-preview.1` 对应 `0001`–`0027`，`exp/v73-0028` 在此基础上新增 `0028`。


## 0. `v0.3.2-preview.2`（`0031`）验证记录

- 本地精确基线对齐验证：在纯 ACK `14047afec` + `0001`–`0030` 的干净树上，`0031` 通过 `git apply --check --whitespace=error` 与 `git apply`，`git diff --check` 零告警；仅修改 `kernel/sched/core.c` 并新增 `mm/memcomp/tests/uclamp_test.h`，不改任何生产公共头文件、结构体布局或导出符号。
- 本地 QEMU x86_64，`CONFIG_UCLAMP_TASK=y`：
  - 修复版：`memcomp_uclamp` 2 项全通过（`pass:2 fail:0 skip:0`）；合法 `(100,800)` 与 `(-1,-1)` 重置成功，异常 `0xfffffffe` / `INT_MAX` / `1025` 返回 `EINVAL`。
  - 临时换回旧逻辑红测：3 个 EXPECTATION FAILED，`memcomp_uclamp` `pass:1 fail:1`，验证测试有效性。
  - 全量 `memcomp*`：504 项，`466 pass / 38 skip / 0 fail`。
- 本地 arm64 交叉编译 `Image modules`：8811 官方符号 `missing=0 / changed=0`，`zs_*` 与 `module_layout` CRC 全部一致，`UTS_RELEASE` 无 `+`。
- 官方 CI（run [`52532926154`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52532926154)，`mode=both`）：build 与 kunit 均 success；KMI 8811 符号 `missing:0 / added:0 / changed:0`，7 项 CRC 全部 `EXPECTED_OK`；云端默认配置 KUnit 504 项 `463 pass / 41 skip / 0 fail`（`memcomp_uclamp` 因 `CONFIG_UCLAMP_TASK=n` 跳过）。
- 官方 CI 成品真机刷入验收：`boot_b` SHA-256 `4ceb86c9597dc88560b6dd748777f62e7f4f0b7f8f2845bbc69b5d51140dc7dd`，`vendor_boot_b` 保持 `d5224378...`；`boot_completed=1`、`bootanim=stopped`、`lsmod=499`（含 Wi-Fi 驱动）、`compressor=lz4kds`、`exec_mode=page`、SDDC `enabled 1`、selftest `pass:3 fail:0 skip:5 error:0`、`tcp_cc=bbr`、`qdisc=fq`、`lru_gen=0x0003`、WALT 开机脚本参数重启后保持；真机 root `sched_setattr()` 对 3 类非法值全部返回 `EINVAL`、合法值与 `-1` 重置返回 0。
- 未验证 / 边界说明：本补丁是调度器输入校验安全修复，不提供日常流畅度、帧率或续航收益承诺；`uclamp` 默认值（`sched_util_clamp_min/max=1024`）与上游语义保持不变。

## 0.1 `v0.3.2-preview.1`（`0029` + `0030`）验证记录
- 基线与精确对齐：以远端 `main` 官方 `0001`–`0028` 补丁在纯 ACK `14047afec` 上生成的基线树为基准，依次 `git apply --check --whitespace=error` 与 `git apply` 应用 `0029`、`0030`，干净通过，`git diff --check` 零告警。两补丁合计只修改 `.c` 内部逻辑、`net/ipv4/Kconfig`、`net/ipv4/Makefile` 以及 `mm/memcomp/tests/` 测试文件，**零生产公共头文件改动、零结构体布局变化、零 `EXPORT_SYMBOL*` 改动**。
- 本地全量 KUnit（x86_64 QEMU，`.kunitconfig` 开启 `CONFIG_NET=y`、`CONFIG_INET=y`、`CONFIG_TCP_CONG_ADVANCED=y`、`CONFIG_TCP_CONG_ROCCET=y`）：共 **502 项**，`463 pass / 39 skip / 0 fail`。新增套件为 `memcomp_v74_stab`（4 项）与 `memcomp_roccet`（5 项），套件名均以 `memcomp` 开头，CI 的 `'memcomp*'` 过滤器会实际执行。
- 本地 arm64 交叉编译（LLVM 19，`Image modules`）与 `Module.symvers` 核对：官方 8811 个符号 `missing=0`、`changed=0`；`zs_create_pool`/`zs_destroy_pool`/`zs_malloc`/`zs_map_object`/`zs_unmap_object`/`zs_free`/`module_layout` CRC 与官方基准完全一致；`UTS_RELEASE` 为 `6.1.157-android14-11-g14047afecd8b-ab16012876`（无末尾 `+`）。
- 官方正式 CI（run [52517800930](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52517800930)，`mode=both`）：全部通过：build 与 kunit 均为 success（KMI 8811 个符号 `missing: 0` / `added: 0` / `changed: 0`，6 个 `zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 共 502 项，463 pass / 39 skip / 0 fail，含 `memcomp_roccet` 与 `memcomp_v74_stab` 两个新套件）。发布 commit `641263b2bd9c97cd4f5ce1c5528dbff97bc406e5`。
- ROCCET 独立审计：与 v7.4 `tcp_roccet.c` 主体逻辑零差异（仅 `.cwnd_event` / `.cong_control` 两处 6.1 接口适配与 KUnit include 钩子），含 `22a5b61129a3` 与 `19764eae5794` 两个修复；`sizeof(struct roccettcp)` 经 `BUILD_BUG_ON` 验证等于 6.1 `ICSK_CA_PRIV_SIZE`（104 字节）。
- 测试过程修正记录：初版 KUnit 测试头中一个手工构造页表的用例在 QEMU 中触发 `walk_pmd_range` 空指针异常，已删除该不安全测试写法并替换为纯逻辑与 `tlb_ubc` 保存恢复测试，最终 502 项全绿；同时修正了 ROCCET 测试中直接对 bit-field 使用 `KUNIT_EXPECT_EQ`（`typeof` 作用于位域）的编译错误，改为先赋给局部变量再断言。
- 未验证项（如实保留）：
  - `- **同源码本地镜像已真机刷入验收**（使用 LLVM/clang 19 本地编译的 '0029+0030' 'Image' 打包 'boot_b' 刷入，未动 'vendor_boot_b'；其源码与本次官方 CI candidate 逐补丁一致）：   - 开机正常：'sys.boot_completed=1'、'init.svc.bootanim=stopped'，'uname -r' 为 '6.1.157-android14-11-g14047afecd8b-ab16012876'。   - 模块兼容：'lsmod' 计数 '499'（原厂 GKI 模块正常加载，含 Wi-Fi 驱动 'qca_cld3_kiwi_v2'），dmesg 无 'disagrees about version' 或 'Unknown symbol'。   - 默认与回滚行为已实测：'compressor=lz4kds'、'exec_mode=page'；临时 'sysctl -w net.ipv4.tcp_congestion_control=roccet' 后两端普通 socket 均协商为 'roccet' 且双向各 256 KiB 数据收发完整；测试后已切回 'bbr'、'default_qdisc=fq'、MGLRU '0x0003'。   - 'memcomp_selftest'：'pass:3 fail:0 skip:5 error:0'（256 个 memcomp PTE 换出与 refault 数据完整性校验通过）。   - 备注：本次官方 CI 产出的 'boot_b_memcomp.img' 在发布时通过上述本地同源码镜像验证（官方 CI 二进制与本地编译器构建环境不同，未单独做官方二进制的第二次刷机验证）。`
  - `0029` 的 17 项属于稳定性/边界修复，不承诺跑分或游戏帧率提升；其中 THP 两项在 x86_64 KUnit 配置下 `CONFIG_TRANSPARENT_HUGEPAGE=n` 未做运行时触发测试。
  - ROCCET 的 5G/蜂窝低延迟特性来自上游论文描述，本机未做 ROCCET vs BBR 的真机吞吐/延迟对比，默认算法仍保持 `bbr`。

---

## 1. 基线与配置
- AOSP tag：`android14-6.1-2025-12_r29`，commit `14047afecd8bfcb7685edf2d88bb65bbffa31f25`，版本 `6.1.157`。
- 内核 release：`6.1.157-android14-11-g14047afecd8b-ab16012876`。
- 关键配置：`CONFIG_MEMCOMP=y`、`CONFIG_ZSMALLOC=y`、`CONFIG_CRYPTO_LZ4KD=y`、`CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_NET_SCH_FQ=y`、`CONFIG_ZRAM=n`、`CONFIG_ZSWAP=n`、`# CONFIG_MODULE_SIG_PROTECT is not set`（保留 `MODULE_SIG=y` 与 `MODVERSIONS=y`）。

## 2. KMI 与模块 CRC
- `v0.3.0-preview.1` 官方 CI（run `52462292136`，`mode=both`）校验：baseline 与 candidate 各 8811 个导出符号，`missing: 0`、`added: 0`、`changed (excluding allowed zsmalloc owner moves): 0`。
- `0028` 只改 `mm/vmscan.c` 内部逻辑与 KUnit，不新增、删除或修改导出符号；其官方 CI（run [`52492906590`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52492906590)，`mode=both`）结果：`build 与 kunit 全部 success（KMI 8811 符号 `missing 0 / added 0 / changed 0`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 493 项 `454 pass / 39 skip / 0 fail`）`。
- `zs_create_pool` (`0xbcf1f0e6`)、`zs_destroy_pool` (`0xc69b7ee5`)、`zs_malloc` (`0xb29533ee`)、`zs_map_object` (`0xc341ae6d`)、`zs_unmap_object` (`0x924c46f8`)、`zs_free` (`0x958df3ac`) 及 `module_layout` (`0xea759d7f`) 全部 `EXPECTED_OK`。
- 真机原厂 GKI 模块全部正常加载（`lsmod` 计数约 499），Wi-Fi（`qca_cld3_kiwi_v2` / `wlan0`）、蓝牙、`rfkill` 均工作正常，无 `disagrees about version` 或 `Unknown symbol` 报错。

### 排错记录：卡第一屏根因（已解决）
初版移植 compact_gap 补丁（上游 `32a2b73ec232`）时，为了取 `COMPACT_CLUSTER_MAX` 在 `include/linux/compaction.h` 加入了 `#include <linux/swap.h>`。由于 `include/trace/events/mmflags.h` 包含了 `compaction.h`，这一行改变了大量编译单元中 `slab.h` 等头文件的展开顺序，导致 `kmalloc_caches`、`kmem_cache_create`、`page_pool_*` 等 14 个核心内存分配符号 CRC 发生变化。结果原厂 `.ko` 模块全部因 CRC 不匹配被拒绝加载，手机卡在第一屏。移除该项并彻底去掉这个 `swap.h` 引用后，14 个符号 CRC 全部恢复原值，真机立即恢复正常。

## 3. KUnit 与 selftest
- `0028` 本地 KUnit 预验证：共 493 项，`454 pass / 39 skip / 0 fail`（较 `v0.3.0-preview.1` 的 491 项新增 2 个 MGLRU 专项用例）。
- `0028` 官方 CI（run [`52492906590`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52492906590)，x86_64 QEMU）：`build 与 kunit 全部 success（KMI 8811 符号 `missing 0 / added 0 / changed 0`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 493 项 `454 pass / 39 skip / 0 fail`）`。
- `v0.3.0-preview.1` 官方 CI（run [`52462292136`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52462292136)）历史结果：491 项，`452 pass / 39 skip / 0 fail`。覆盖 memcomp 核心、MGLRU 回移（`memcomp_mglru_v73_port`）、zsmalloc 回移（`memcomp_zsmalloc_v73_port`）与 SDDC v2 异步队列/别名/增量/过期身份拒绝等用例。
- 真机 selftest（默认非破坏性参数）：`pass:3 fail:0 xfail:0 xpass:0 skip:5 error:0`，观测到 256 个 memcomp PTE（type 27），换出数据完整性与 refault 校验通过。5 项跳过均因当前无 active swap 且默认不允许执行 swapoff。

## 4. 手机端实测性能数据（注意：合成微基准，不代表游戏帧率百分比）

### 第一批 MGLRU 隔离测试（早期记录更正）
- 早期记录中“代码页 100% 驻留”“100% vs 90%”来自 `cg_new_trials.txt` 那轮有误读数的测试：cgroup v1 `memory.stat` 不存在 `pgscan_file`，读取返回 `-1`，两次相减得到 `0`；同时当轮 `d_refault_file=3714` 已发生真实回收，因此该轮不能作为代码页保护有效的压测证据。
- 128 MiB memcg 下匿名页+文件页压力测试中，匿名页填充耗时中位数约下降 29.9%（93.40 ms → 65.45 ms），该数字仅对应合成隔离压力环境，不应外推到真实应用或作为 MGLRU 代码页保护完整的证明。

### MGLRU 代码页保护半生效排查与 `0028` 修正
- `0023` 中的首次使用晋升逻辑（对应上游 `0ee06ee38a`）在 6.1 上可以让代码页在页表扫描时晋升，但 6.1 `isolate_folio()` 会在隔离时清掉 `PG_referenced`，且 `folio_update_gen` 晋升时没有保留该标记，导致晋升成果在到达 `shrink_folio_list` 前丢失，实际只“半生效”。
- 本地 kprobe 实测：压力窗口内 4118 次 exec 文件页 `folio_update_gen` 调用全部晋升成功，但代码页压力驻留率与普通数据页几乎一样。
- `0028` 的修复仅涉及 `mm/vmscan.c` 内部逻辑与 KUnit，不碰导出符号：新增 `folio_is_exec_file_first_use()` 与 `folio_keep_referenced_on_isolate()`；`folio_update_gen` 对 `VM_EXEC && file_lru` 文件页晋升时保留 `PG_referenced`；`lru_gen_look_around` 首次使用激活时也设置该标记；`isolate_folio` 对 `folio_is_file_lru && folio_mapped` 的已映射文件页不清除 `PG_referenced`；匿名页隔离仍按原逻辑清除标记，不改变匿名页回收节奏。
- 防死循环机制：保留的 `PG_referenced` 在 `shrink_folio_list` 命中现有 `lru_gen_enabled() && folio_mapped && folio_test_referenced -> keep_locked`，随后在 `evict_folios` 的回退循环中被 `set_mask_bits(..., BIT(PG_active))` 清掉引用标记并放回最年轻代（`max_seq`）。每个标记只兑换一代宽限，不会在同一轮被反复扫描空转，也不会触发 `VM_WARN`。
- 真机 A/B 条件：同一台电脑使用 clang 19 本地编译，两个内核只相差 `0028` 这约 20 行改动；基线 `boot_b` 镜像 SHA-256 前缀 `157c54eadb4d97ff...`，修复镜像前缀 `540d75d4e03b5c25...`。每次刷入后冷启动再跑无偏压测 `mglru_ab_clean`：128 MiB `PROT_EXEC` 代码页 + 128 MiB 普通只读数据页交错逐页触摸，放入 256 MiB 限额 cgroup，同时分配 96 MiB 匿名内存施压，运行 6 轮。

| 轮次 | 代码页平均驻留率 | 普通只读数据页平均驻留率 | `sys_pgsteal_file_delta` |
| --- | ---: | ---: | ---: |
| A1（基线，未打 `0028`） | 84.45% | 84.54% | 357182 |
| B1（修复，首次刷入） | 95.36% | 88.68% | 345291 |
| B2（修复，第二次独立刷入） | 97.76% | 87.20% | 327151 |

- 结果：中等压力下代码页平均驻留率从约 84.5% 提升到约 96.6%，并稳定高于普通只读数据页约 7–10 个百分点；三轮的 `sys_pgsteal_file_delta` 都非零，说明压力下确实发生了文件页回收。
- 边界：高压力下代码页和普通数据页仍可能一起下降，MGLRU 提供的是相对优先级而不是“绝对不回收”；保留代码页会让普通数据缓存更容易被让位淘汰，这是预期权衡。
- 测试完整性：本次实际完成 `A1-B1-B2`；原计划第二轮刷回基线的 A2 因手机重启后停在 fastboot 且 USB 断开未执行，B1/B2 两次独立刷入结果一致。
- 性能归属：epoll 约 330→278 ns（以及后文复核的 290.9–297.8 ns）来自 `0027` 第三批，不是 `0028` 的效果。

### 第二批 IPI / futex / F2FS A/B
- 跨核同步 IPI（`smp_call_function_single(wait=1)`，`perf_event` 跨核访问触发，CPU7→CPU0）：`perf_read` 的 p99 长尾从第二批之前的 `21.354 µs` 降至约 `3.5–3.9 µs`（跨 4 次复测）。
- futex 哈希掩码与 F2FS NAT 预读/覆盖写在日常合成测试中没有测出超过波动的稳定提升，如实保留代码作为安全的小幅清理与特定负载优化。

### 第三批 epoll 延迟 A/B（锁频同机交叉复测）
将 CPU7（独立 3.30 GHz 超大核簇）临时设为 `performance` 并固定 `min=max=3302400` Hz，在开机约 1 分钟负载接近时对比 `epoll_wait` 有事件立即返回路径（每轮 200 万次调用）：
- 第二批对照：`331.18–332.33 ns`（第一轮中位约 331.7 ns）
- 第三批（两次独立启动）：`277.16–282.79 ns` 与 `277.20–284.55 ns`（中位均约 278.2 ns）
- 结论：单次 epoll 热路径耗时降低约 52–53 ns（约 16%）；20 ms 超时唤醒实测 20.08–20.13 ms，无提前唤醒，定时精度未受影响。
- 同批 4 KB 随机缓存读与 64 KB 顺序流式缓存读未观察到超出波动的稳定提升。

### 第三批其余项与第二批各项目的真机验证复核（2026-12-29）
- 跨核同步 IPI 再次确认：`smp_call_function_single` 的 p99 从 `21.354 µs` 降至 `3.44–4.84 µs`。
- epoll 惰性 timer slack：kprobe 记录 200 次阻塞调用命中 `select_estimate_accuracy` 200 次；300 万次就绪立即返回调用仅背景噪声命中 80 次（几乎不命中）。锁频 3.3 GHz 下 `ep_bench` 本次会话负载实测 `290.9–297.8 ns`，基线 `330.8–332.3 ns`。
- COW `do_wp_page` 减少冗余 `lru_add_drain`：kprobe 实测 262 万次 COW 写中仅 8093 次（0.31%）进入 `lru_add_drain()`。
- `filemap_get_read_batch`：kprobe 确认运行期被调用 522 万次，但无探针压测 4 KB 随机读 `767–770 ns` 对比基线 `712 ns` 在波动范围内，未测出加速。
- F2FS 覆盖写快路径、NAT 预读与 futex hashmask：合成压测在波动范围内，未测出稳定收益。
- `0026` 的 `mmgrab/mmdrop` 与 kswapd boosted 保护、F2FS GC plug / shrinker 属于特定竞态或极端压力稳定性保护，代码已编入并运行（官方 CI 补丁日志确认），未做破坏性专项触发。

## 5. 稳定性说明
- 已完成多次冷启动验证（`sys.boot_completed=1`、`init.svc.bootanim=stopped`）以及日常应用运行。
- 尚未做数周以上不间断高负载/游戏长测、跨固件 OTA 兼容测试或不同电池温度下的极限功耗对比；第三方效果因人而异，请自行备份后再刷。
