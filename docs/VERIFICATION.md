# 验证记录与实测数据

本文汇总当前最新代码基线（补丁 `0001`–`0027`）的验证记录。所有数字均区分“官方 CI 构建”“上游提交原始数据”与“本机实测”，未测项不作保证。

## 1. 基线与配置
- AOSP tag：`android14-6.1-2025-12_r29`，commit `14047afecd8bfcb7685edf2d88bb65bbffa31f25`，版本 `6.1.157`。
- 内核 release：`6.1.157-android14-11-g14047afecd8b-ab16012876`。
- 关键配置：`CONFIG_MEMCOMP=y`、`CONFIG_ZSMALLOC=y`、`CONFIG_CRYPTO_LZ4KD=y`、`CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_NET_SCH_FQ=y`、`CONFIG_ZRAM=n`、`CONFIG_ZSWAP=n`、`# CONFIG_MODULE_SIG_PROTECT is not set`（保留 `MODULE_SIG=y` 与 `MODVERSIONS=y`）。

## 2. KMI 与模块 CRC
- 官方 CI `mode=both` 校验：baseline 与 candidate 各 8811 个导出符号，`missing: 0`、`added: 0`、`changed (excluding allowed zsmalloc owner moves): 0`。
- `zs_create_pool` (`0xbcf1f0e6`)、`zs_destroy_pool` (`0xc69b7ee5`)、`zs_malloc` (`0xb29533ee`)、`zs_map_object` (`0xc341ae6d`)、`zs_unmap_object` (`0x924c46f8`)、`zs_free` (`0x958df3ac`) 及 `module_layout` (`0xea759d7f`) 全部 `EXPECTED_OK`。
- 真机原厂 GKI 模块全部正常加载（`lsmod` 计数约 499），Wi-Fi（`qca_cld3_kiwi_v2` / `wlan0`）、蓝牙、`rfkill` 均工作正常，无 `disagrees about version` 或 `Unknown symbol` 报错。

### 排错记录：卡第一屏根因（已解决）
初版移植 compact_gap 补丁（上游 `32a2b73ec232`）时，为了取 `COMPACT_CLUSTER_MAX` 在 `include/linux/compaction.h` 加入了 `#include <linux/swap.h>`。由于 `include/trace/events/mmflags.h` 包含了 `compaction.h`，这一行改变了大量编译单元中 `slab.h` 等头文件的展开顺序，导致 `kmalloc_caches`、`kmem_cache_create`、`page_pool_*` 等 14 个核心内存分配符号 CRC 发生变化。结果原厂 `.ko` 模块全部因 CRC 不匹配被拒绝加载，手机卡在第一屏。移除该项并彻底去掉该 `swap.h` 引用后，14 个符号 CRC 全部恢复原值，真机立即恢复正常。

## 3. KUnit 与 selftest
- 云端 KUnit（x86_64 QEMU，官方 clang 17 构建链）：491 项测试，`452 pass / 39 skip / 0 fail`。覆盖 memcomp 核心、MGLRU 回移（`memcomp_mglru_v73_port`）、zsmalloc 回移（`memcomp_zsmalloc_v73_port`）与 SDDC v2 异步队列/别名/增量/过期身份拒绝等用例。
- 真机 selftest（默认非破坏性参数）：`pass:3 fail:0 xfail:0 xpass:0 skip:5 error:0`，观测到 256 个 memcomp PTE（type 27），换出数据完整性与 refault 校验通过。5 项跳过均因当前无 active swap 且默认不允许执行 swapoff。

## 4. 手机端实测性能数据（注意：合成微基准，不代表游戏帧率百分比）
### 第一批 MGLRU 隔离测试（早期记录）
在 128 MiB memcg 下做匿名页+文件页压力 ABBA 测试，匿名页填充耗时中位数约下降 29.9%（93.40 ms → 65.45 ms）；该数字仅对应合成隔离压力环境。

### 第二批 IPI / futex / F2FS A/B
- 跨核同步 IPI（`smp_call_function_single(wait=1)`，`perf_event` 跨核访问触发，CPU7→CPU0）：`perf_read` 的 p99 长尾从第二批之前的 `21.354 µs` 降至约 `3.5–3.9 µs`（跨 4 次复测）。
- futex 哈希掩码与 F2FS NAT 预读/覆盖写在日常合成测试中没有测出超过波动的稳定提升，如实保留代码作为安全的小幅清理与特定负载优化。

### 第三批 epoll 延迟 A/B（锁频同机交叉复测）
将 CPU7（独立 3.30GHz 超大核簇）临时设为 `performance` 并固定 `min=max=3302400` Hz，在开机约 1 分钟负载接近时对比 `epoll_wait` 有事件立即返回路径（每轮 200 万次调用）：
- 第二批对照：`331.18–332.33 ns`（第一轮中位约 331.7 ns）
- 第三批（两次独立启动）：`277.16–282.79 ns` 与 `277.20–284.55 ns`（中位均约 278.2 ns）
- 结论：单次 epoll 热路径耗时降低约 52–53 ns（约 16%）；20 ms 超时唤醒实测 20.08–20.13 ms，无提前唤醒，定时精度未受影响。
- 同批 4KB 随机缓存读与 64KB 顺序流式缓存读未观察到超出波动的稳定提升。

## 5. 稳定性说明
- 已完成多次冷启动验证（`sys.boot_completed=1`、`init.svc.bootanim=stopped`）以及日常应用运行。
- 尚未做数周以上不间断高负载/游戏长测、跨固件 OTA 兼容测试或不同电池温度下的极限功耗对比；第三方效果因人而异，请自行备份后再刷。