# v0.3.2-preview.2 — Xiaomi 14 memcomp + LZ4KDS + uclamp 参数校验溢出修复（`0031`）

发布日期：2026-12-30  
CI 验证提交：`153d0ad975279dd26118bfdad2995f945ee48f21`（分支 `exp/uclamp-0031`，已合并至 `main`）  
官方正式 CI（`mode=both`）：[`52532926154`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52532926154) — KMI 与 KUnit 验证结果：`全部通过：build 与 kunit 均为 success（KMI 8811 个符号 missing: 0 / added: 0 / changed: 0，6 个 zs_* 与 module_layout CRC 全部 EXPECTED_OK；云端默认配置 KUnit 共 504 项：463 pass / 41 skip / 0 fail，其中 memcomp_uclamp 因 CI 默认 .kunitconfig 未开启 UCLAMP_TASK 而跳过；本地开启 UCLAMP_TASK=y 后为 466 pass / 38 skip / 0 fail，memcomp_uclamp 2/2 通过）`

本版在 `v0.3.2-preview.1`（`0001`–`0030`）基础上仅新增 `0031` 调度器 `uclamp_validate()` 安全修复。内核底座仍为 `6.1.157-android14-11-g14047afecd8b-ab16012876`（与原厂完全一致、无末尾 `+`）；默认压缩器仍为 `lz4kds`（SDDC v2），**默认 TCP 拥塞控制仍为 `bbr`**，MGLRU 默认开启。此版本不改变任何默认性能/功耗配置，**不是性能提升补丁**，不承诺游戏帧率或跑分变化。

## 适用范围

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / HyperOS OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
内核版本:    6.1.157-android14-11-g14047afecd8b-ab16012876
已验证槽位:  _b
```

## Release 资产

| 文件 | 大小（bytes） | SHA-256 |
| --- | ---: | --- |
| `boot_b_memcomp.img` | 100663296 | `4ceb86c9597dc88560b6dd748777f62e7f4f0b7f8f2845bbc69b5d51140dc7dd` |
| `vendor_boot_b_memcomp.img` | 100663296 | `d5224378337a88f5c96ebce70da7a18668b3a0ebdc7691ab724d44ab95cb57c1` |
| `Image` | 35314176 | `edb34e05d613dfa1aabe9960c7b8062370f9b8fbaea1b7c14383ee9d333b4a07` |
| `memcomp_selftest` | 781544 | `d1ac5b85c37addae4a70d8229b1c03594c3f0e18e9943e17b2fc3a813d6eaaa3` |
| `SHA256SUMS.txt` | 336 | `bf933323765496dbeefcf0b897ee32359eac7a4d1a4a86cc6b3c7a435f65e7ce` |
| `houji-memcomp-v0.3.2-preview.2.zip` | 64482513 | `39015df8169560c326537906c598e7814c128ef724684c7148a7daad55295891` |

## 本版本新增内容

### `0031`：修复 `uclamp_validate()` 整数溢出与非法范围绕过

- 6.1 中 `uclamp_validate()` 位于 `kernel/sched/core.c`，`util_min` / `util_max` 局部变量为 `int`，而 `SCHED_CAPACITY_SCALE` 为 `long`。原判断 `util_min + 1 > SCHED_CAPACITY_SCALE + 1` 的 `+ 1` 先在 32 位有符号 `int` 里计算：
  - 传入 `INT_MAX` / `INT_MAX - 1`（或 min/max 成对传入）时，`+1` 溢出为负数，绕过范围检查；
  - 传入 `0xfffffffe`（作为 `int` 是 `-2`）等负数时也会同时绕过 `min > max` 与范围检查。
- 被放行的非法值随后在 `uclamp_se_set()` 中写入 11 位 `uclamp_se::value` 位域，而 `uclamp_bucket_id()` 仍按原始大值计算，造成 `value` 与 `bucket_id` 不一致，可能触发 `uclamp_rq_dec_id()` 的 `SCHED_WARN_ON()` 并破坏调度器状态不变量。
- 修复方式（适配 6.1，保留 `-1` 重置语义）：显式拒绝 `util_min` / `util_max` 超出 `[-1, SCHED_CAPACITY_SCALE]` 的输入，合法 `-1` 重置与 `[0, 1024]` 边界保持不变。改动仅在 `kernel/sched/core.c` 与新增的 `mm/memcomp/tests/uclamp_test.h`，不修改任何导出符号或公共结构体布局。

## 验证结果

### 本地红/绿对照测试（QEMU x86_64，`CONFIG_UCLAMP_TASK=y`）
- **修复版（绿测）**：`memcomp_uclamp` 2 项全通过（`pass: 2 fail: 0 skip: 0`）；合法 `(100, 800)` 与 `-1/-1` 重置均返回成功，非法 `0xfffffffe`、`INT_MAX`、`1025` 均返回 `EINVAL`。
- **临时换回旧代码（红测）**：测试在 3 个用例点报 `EXPECTATION FAILED`（`0xfffffffe`、`0xffffff00`、成对 `INT_MAX` 被旧逻辑错误放行），`memcomp_uclamp` 结果为 `pass: 1 fail: 1`，证明测试确实能抓住原漏洞。
- **本地全量 KUnit（开启 `UCLAMP_TASK=y`）**：共 504 项，`466 pass / 38 skip / 0 fail`，无回归。

### 本地 arm64 交叉编译与 KMI
- arm64 交叉编译 `Image modules` 通过；对照官方 `Module.symvers`：8811 个导出符号 `missing=0`、`changed=0`；`zs_*` 与 `module_layout` CRC 全部一致；`UTS_RELEASE` 无 `+` 后缀。
- `0031` 在干净 ACK `14047afec` + `0001`–`0030` 上依次 `git apply --check --whitespace=error` 与 `git apply` 通过，`git diff --check` 零告警。

### 官方 CI 与真机验收
- 官方 CI（run [`52532926154`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52532926154)）：`build` / `kunit` 均为 success；KMI 8811 符号 `missing: 0` / `added: 0` / `changed: 0`，6 个 `zs_*` 与 `module_layout` 全部 `EXPECTED_OK`。
- 云端 KUnit（默认配置）：504 项 `463 pass / 41 skip / 0 fail`（`memcomp_uclamp` 因默认未开 `UCLAMP_TASK` 跳过；本地开启后 2/2 通过）。
- **官方 CI 成品已真机刷入验证**（`boot_b` 分区 SHA-256 `4ceb86c9597dc88560b6dd748777f62e7f4f0b7f8f2845bbc69b5d51140dc7dd`，`vendor_boot_b` 保持已裁剪版 `d5224378...` 未动）：
  - 开机正常：`sys.boot_completed=1`、`init.svc.bootanim=stopped`、`uname -r` 为 `6.1.157-android14-11-g14047afecd8b-ab16012876`；
  - 模块兼容：`lsmod` 共 499 个，Wi-Fi `qca_cld3_kiwi_v2`、`rfkill`、`sched_walt` 正常加载；dmesg 无 `Unknown symbol` / `disagrees about version` / `exports protected symbol`（`zsmalloc.ko` 的 `Operation not permitted` 为 `module_blacklist=zsmalloc` 预期行为）；
  - memcomp 正常：`compressor=lz4kds`、`exec_mode=page`、SDDC `enabled 1`，`memcomp_selftest` 输出 `pass:3 fail:0 skip:5 error:0`；
  - 网络/回收/WALT 开机脚本：`tcp_congestion_control=bbr`、`default_qdisc=fq`、`lru_gen=0x0003`，重启后 WALT `down_rate_limit_us` 仍为 policy0=20000 / policy2=15000 / policy5=15000 / policy7=10000；
  - 真机 `uclamp` 实测（root）：合法 `(100,800)` 与 `(-1,-1)` 重置返回 0；异常 `util_min=0xfffffffe`、`min=max=INT_MAX`、`1025` 全返回 `EINVAL`（`fails=0`）。

## 升级与回滚
- 与 `v0.3.2-preview.1` 使用相同的 `vendor_boot_b_memcomp.img`（SHA-256 未变），已有用户**只需刷 `boot_b_memcomp.img`**，无需重刷 `vendor_boot`。
- 想回退到上一版：刷回 `v0.3.2-preview.1` 的 `boot_b_memcomp.img`（`4908b028...`）即可；本次没有修改任何分区版式或 AVB footer 结构。
- 原厂 `boot_b` 备份请自行保留；跨 OTA / 跨机型不要直接套用成品镜像。

---

# v0.3.2-preview.1 — Xiaomi 14 memcomp + LZ4KDS + v7.4 稳定性修复批（`0029`）与可选 TCP ROCCET（`0030`）

发布日期：2026-12-29  
源码分支：`exp/v74-0029-0030`（已同步至 `main`）  
发布 commit：`641263b2bd9c97cd4f5ce1c5528dbff97bc406e5`  
官方正式 CI（`mode=both`）：[`52517800930`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52517800930) — KMI 与 KUnit 验证结果：`全部通过：build 与 kunit 均为 success（KMI 8811 个符号 `missing: 0` / `added: 0` / `changed: 0`，6 个 `zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 共 502 项，463 pass / 39 skip / 0 fail，含 `memcomp_roccet` 与 `memcomp_v74_stab` 两个新套件）`

本版在 `v0.3.1-preview.1` 的基础上新增 `0029`（17 项 v7.4 稳定性/边界 bug 修复）与 `0030`（内建可选 TCP ROCCET）。内核底座仍为 `6.1.157-android14-11-g14047afecd8b-ab16012876`（与原厂完全一致、无末尾 `+`），默认压缩器仍为 `lz4kds`（SDDC v2），**默认 TCP 拥塞控制仍为 `bbr`**，MGLRU 默认开启。

## 适用范围

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / HyperOS OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
内核版本:    6.1.157-android14-11-g14047afecd8b-ab16012876
已验证槽位:  _b
```

## Release 资产

| 文件 | 大小（bytes） | SHA-256 |
| --- | ---: | --- |
| 文件 | 大小（bytes） | SHA-256 |
| --- | ---: | --- |
| `boot_b_memcomp.img` | 100663296 | `4908b028b4fc759ee17002f0276aa24fd56f73f875a4f030b839ae54f2e664b2` |
| `vendor_boot_b_memcomp.img` | 100663296 | `d5224378337a88f5c96ebce70da7a18668b3a0ebdc7691ab724d44ab95cb57c1` |
| `Image` | 35314176 | `9f758056a63693e22b02c1ecdf6ed49b7486da3dbf8ba52bcf165955e6cfefa8` |
| `memcomp_selftest` | 781544 | `d1ac5b85c37addae4a70d8229b1c03594c3f0e18e9943e17b2fc3a813d6eaaa3` |
| `SHA256SUMS.txt` | 336 | `dba5e548b02c9462e6ca040a16bc42b5e5a8771b14ec80864130ae10d8c3df6e` |
| `houji-memcomp-v0.3.2-preview.1.zip` | 64482523 | `c97de5141862ecbdc338e1a34c8b5b09bba06833ee76eef8b759c3510c20a2ec` |

## 本版本新增内容

### 1. `0029`：17 项 v7.4 稳定性/边界修复（不含跑分承诺）

这批补丁修的是真实内核 bug 与竞态边界，不承诺游戏帧率或跑分提升。全部改动只落在 `.c` 文件内部逻辑与 KUnit 测试，**不改任何生产公共头文件、不改结构体布局、不增删或修改任何导出符号**：

- **`mm/vmscan.c`（3 项）**
  - MGLRU 页表遍历传真实的 `pmd`/`pud` 指针而不是栈上拷贝（上游 `65a9bf08a3e4`），避免并发页表回收/折叠时读到过期页表项。
  - MGLRU `evict_folios()` 补齐 `NR_ISOLATED_ANON/FILE` 计数（上游 `00a51d09912a`）：修复隔离页数未计入节点隔离计数、导致内存规整（compaction）`too_many_isolated()` 低估隔离页的问题。6.1 的 `isolate_folios()` 返回的是扫描数而非隔离数，这里按实际隔离链表 `folio_nr_pages` 求和，在所有重试结束后精确扣回。
  - 脏页提前刷新可写 TLB（上游 `ca13678be3c2`）：`try_to_unmap()` 后立即在 folio 仍持锁时刷新延迟的可写 TLB 项再进入写回/memcomp，消除解锁后其他线程写入脏数据导致的数据竞争，保留 memcomp 全部原有分支。
- **`mm/madvise.c`（2 项）**
  - THP `MADV_COLD`/`MADV_PAGEOUT` 用 `pmdp_test_and_clear_young()` 原子清除 young 位（上游 `246c8cc33438`），避免覆盖并发硬件置上的 dirty 位造成脏页误判丢失（极端情况下数据损坏）。保留 6.1 原有 `if (pmd_young(orig_pmd))` 条件，不改变 6.1 `MADV_PAGEOUT` 对非 young 页的语义。
  - THP 分支末尾加 `cond_resched()`（上游 `f5cfc8e3b20a`），防止大范围 THP 操作时长时间占 CPU 触发 soft lockup（保留 6.1 的 `__reclaim_pages` 调用）。
- **`mm/filemap.c`（3 项）**
  - fault-around 遇到回退索引立即停止（上游 `cf5518aa1832`），防止 `xas_find()` 遇到多索引项分裂回退时 PTE 指针越界读写。
  - 排他等待 folio 锁被唤醒时若锁仍空闲则主动抢占获取（上游 `8ccb6ded6a47`），避免唤醒信号与并发抢锁竞争导致后续等待者永远等不到唤醒。
  - `filemap_fault()` 在被信号打断的 folio 锁等待返回 `VM_FAULT_RETRY` 时，先释放 `invalidate_lock` 再放 fault lock（上游 `97156a6c355c`），修复并发 `munmap()` 释放最后一个文件引用导致 `mapping` 释放后使用的 UAF 窗口（6.1 同样存在该路径，已逐条核对 `fpin`/`mapping_locked` 与 `FAULT_FLAG_RETRY_NOWAIT` 语义）。
- **F2FS（2 项）**
  - IPU 原地写成功路径补上 `fio->submitted = 1`（上游 `6d1f622b9c06`），让 `f2fs_write_cache_pages()` 正确统计已提交写回页数、扣减 `wbc->nr_to_write`，避免异步写回超出预算。
  - 活跃 inode 的原子写开始/中止改用 `truncate_inode_pages(mapping, 0)` 替代 `truncate_inode_pages_final()`（上游 `74bbd6ada01f`）。
- **block/blk-mq（3 项）**
  - `blk_mq_free_rqs()` 边界检查 `hctx_idx < set->nr_hw_queues`（上游 `894e4e608492`），防越界读 tags。
  - 获取加密 keyslot 失败时改用 `blk_mq_end_request(rq, ret)`（上游 `e67cb6ed40e7` 6.1 适配），确保 `blk_update_request()` 回收 `blk_mq_bio_to_request()` 已计入的 `in_flight`/iostat，不再出现盘符永久 100% busy 假忙。6.1 无 zone write plugging，不含上游 zone 相关行。
  - `blk_mq_handle_expired()` 在驱动 `->timeout()` 重置定时器后重新计算 `next` 到期时间（上游 `0db9f8968a89`），避免被重置的请求超时时间漏算。
- **TCP / 网络（3 项）**
  - `tcp_acceptable_seq()` 窗口缩放比较从 `rcv_wscale` 修正为 `snd_wscale`（上游 `16b0459c5be9`）。
  - `tcp_cong_avoid_ai()` 增加 `if (unlikely(!w)) return;` 除零保护（上游 `19727ac1afda`，6.1 非 `__bpf_kfunc` 保持原签名）。
  - XPS 清理旧队列映射时循环上界改为旧映射的 `dev_maps->num_tc` 而非新参数的 `num_tc`（上游 `6d5a2cb0b7d6`），防止 TC 数量缩小时越界清理新映射。
- **`kernel/fork.c`（1 项）**
  - `copy_process()` 失败路径在 `mmput()` 前用 `task_lock(p)` 保护先把 `p->mm` 置空，并在 `bad_fork_free` 清空 `p->mm`（上游 `dab101c9414d`，去掉 6.1 不存在的 `sched_cache_fork_cleanup`），防止 `perf_event` / BPF 在 fork 失败清理期间通过 `get_task_mm(p)` 拿到已释放或未持引用的 `mm`。

### 2. `0030`：内建 TCP ROCCET（v7.4 新算法，默认仍为 BBR）

- **来源**：v7.4 新增的 TCP 拥塞控制算法 ROCCET（`819d59638796`），已包含 v7.4 中的参数溢出修复 `22a5b61129a3`，并额外 cherry-pick 了 v7.4 之后的 RTO 重传误判空闲重启修复 `19764eae5794`（`!tp->packets_out` 检查）。
- **6.1 适配**：仅接口适配（`.cwnd_event` 过滤 `CA_EVENT_TX_START`，`.cong_control(sk, rs)` 签名），算法状态机主体与上游逐行一致。`sizeof(struct roccettcp)` 经编译期 `BUILD_BUG_ON` 验证等于 6.1 的 `ICSK_CA_PRIV_SIZE`（104 字节）。
- **默认不切换**：`configure_memcomp.sh` 将 `CONFIG_TCP_CONG_ROCCET=y` 内建进内核，但 `CONFIG_DEFAULT_TCP_CONG="bbr"` 不变，开机后默认仍是 `bbr` + `fq`（由开机脚本 `95_memcomp_tune.sh` 设置）。
- **如何临时体验 ROCCET**（需要 root）：
  ```sh
  su -c 'sysctl -w net.ipv4.tcp_congestion_control=roccet'
  ```
  执行后**新建立的连接**会默认使用 ROCCET（内核 `tcp_set_default_congestion_control` 会自动给 ROCCET 打上非受限标记，普通 App 也可使用）；重启后恢复 `bbr`。切回 BBR 执行：
  ```sh
  su -c 'sysctl -w net.ipv4.tcp_congestion_control=bbr'
  ```
- **收益边界说明**：ROCCET 上游论文/测试针对 5G/蜂窝网络大 buffer（bufferbloat）场景，宣称在相近吞吐下降低排队延迟；**本仓库尚未在真机 5G/Wi-Fi 下完成 ROCCET vs BBR 的吞吐与延迟对比实测**，不把论文数字当成本机实测结论。打游戏主要走 UDP，TCP 拥塞控制对 UDP 游戏帧率本身没有直接作用。

## 验证结果

### KUnit 与 KMI（全部实测）

- **本地精确基线对齐验证**：在纯 ACK `14047afec` 上原样应用远端 `main` 的 `0001`–`0028` 补丁构成基线树，依次 `git apply --check --whitespace=error` + `git apply` 应用 `0029`、`0030`，全部干净通过且 `git diff --check` 零告警。
- **本地全量 KUnit（x86_64 QEMU）**：共 **502 项**，`463 pass / 39 skip / 0 fail`（官方 `0001`–`0028` 基线为 493 项 `454 pass / 39 skip / 0 fail`；本版新增 `memcomp_v74_stab` 4 项、`memcomp_roccet` 5 项，两个新套件均以 `memcomp` 开头，云端 CI 过滤器 `'memcomp*'` 会实际执行）。
- **本地交叉编译 CRC 核对**：arm64 `make -j12 Image modules` 编译 0 error，与官方基准 `Module.symvers` 对比 8811 个官方符号 `missing=0`、`changed=0`，`zs_*` 与 `module_layout` CRC 完全不变，`UTS_RELEASE` 与原厂一致（无 `+`）。
- **官方正式 CI**（run [`52517800930`](https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52517800930)）：`全部通过：build 与 kunit 均为 success（KMI 8811 个符号 `missing: 0` / `added: 0` / `changed: 0`，6 个 `zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 共 502 项，463 pass / 39 skip / 0 fail，含 `memcomp_roccet` 与 `memcomp_v74_stab` 两个新套件）`

### 真机验证与限制

- **同源码本地镜像已真机刷入验收**（使用 LLVM/clang 19 本地编译的 `0029+0030` `Image` 打包 `boot_b` 刷入，未动 `vendor_boot_b`；其源码与本次官方 CI candidate 逐补丁一致）：
  - 开机正常：`sys.boot_completed=1`、`init.svc.bootanim=stopped`，`uname -r` 为 `6.1.157-android14-11-g14047afecd8b-ab16012876`。
  - 模块兼容：`lsmod` 计数 `499`（原厂 GKI 模块正常加载，含 Wi-Fi 驱动 `qca_cld3_kiwi_v2`），dmesg 无 `disagrees about version` 或 `Unknown symbol`。
  - 默认与回滚行为已实测：`compressor=lz4kds`、`exec_mode=page`；临时 `sysctl -w net.ipv4.tcp_congestion_control=roccet` 后两端普通 socket 均协商为 `roccet` 且双向各 256 KiB 数据收发完整；测试后已切回 `bbr`、`default_qdisc=fq`、MGLRU `0x0003`。
  - `memcomp_selftest`：`pass:3 fail:0 skip:5 error:0`（256 个 memcomp PTE 换出与 refault 数据完整性校验通过）。
  - 备注：本次官方 CI 产出的 `boot_b_memcomp.img` 在发布时通过上述本地同源码镜像验证（官方 CI 二进制与本地编译器构建环境不同，未单独做官方二进制的第二次刷机验证）。
- 未做真机 5G/Wi-Fi 下 ROCCET vs BBR 的吞吐与延迟对照测试；ROCCET 低延迟描述来自上游论文，不作为本机实测收益承诺。
- `0029` 中 THP 相关改动依赖 arm64 编译验证与代码审查（本地 KUnit x86_64 配置 `CONFIG_TRANSPARENT_HUGEPAGE=n` 未开启 THP）；`fork p->mm` 与 keyslot 失败路径未做内核故障注入实测。
- ROCCET 真机吞吐/延迟收益未测；稳定性补丁不承诺跑分提升。

### ROCCET vs BBR 本机实测 A/B（真机测试，非引用论文）

测试设备：小米 14 `houji`，内核为本次 `0029+0030` 构建。所有网络测试均在单一 socket 上通过 `-C` / `setsockopt(TCP_CONGESTION)` 指定算法，未改全局默认拥塞控制；测试结束后已恢复 `bbr`。

**1. 真实移动 5G 下载测试（关闭 Wi-Fi、走 `rmnet_data3` 移动数据，国内镜像 HTTP 下载）**

每次连接按固定 16 MiB 字节数封顶后关闭，12 次交叉顺序（实际采集到完整对称数据 11 组，每组 socket `getsockopt` 核验确认算法确实为 `bbr` 或 `roccet`；总测试流量约 200 MB 量级，未长时间跑满流量）：

| 指标（中位数） | BBR | ROCCET | 观察结论 |
| --- | ---: | ---: | --- |
| 单连接下载吞吐 | ~115.7 Mbps（区间 80.1–121.7） | ~108.8 Mbps（区间 80.9–131.7） | 差异在 5G 信号本身波动范围内（-1.5% 左右），重传均为 0 |
| 下载期间并发公网 ping 中位延迟 | ~21.4 ms | ~20.6 ms | 差距 <1 ms，日常无体感差异 |
| 下载期间并发 ping 峰值中位数 | 37.9 ms | 36.0 ms | 基本相当 |
| TCP connect 握手耗时中位数 | 77.5 ms | 101.0 ms | ROCCET 略慢约 23 ms（样本少，受蜂窝调度波动影响） |

**2. 受控瓶颈与深缓冲模型（36 轮交叉测试）**

在本机 `lo` 临时设置 MTU 1500、MSS 1448，用 `htb`（限速）+ `netem`（基础往返 ~20ms）+ `bfifo`（深字节缓冲队列）模拟蜂窝网深缓冲环境，三组带宽场景各 6 对 BBR/ROCCET 交叉测试（共 36 轮），测试前后校验 `lo` MTU/qdisc 恢复原状、全程未触碰移动网络接口：

| 场景 | 指标（中位数） | BBR | ROCCET | 差异 |
| --- | --- | ---: | ---: | --- |
| S1: 10 Mbps / 1.5MB 队列 | 接收吞吐 | 9.32 Mbps | 9.30 Mbps | -0.2%（几乎持平） |
| S1 | 负载 ping 均值 | 60.95 ms | 58.94 ms | -3.3%，但 ROCCET 波动 sd 7.46 vs BBR 1.21 |
| S1 | 负载 ping 最低 / 最高中位数 | 51.75 / 69.70 ms | 22.80 / 127.08 ms | ROCCET 瞬时最低更低，但峰值高 **82%** |
| S2: 30 Mbps / 600KB 队列 | 接收吞吐 | 27.90 Mbps | 27.70 Mbps | -0.7% |
| S2 | 负载 ping 均值 | 53.49 ms | 43.88 ms | ROCCET 中位均值低 18%，但 sd 5.94 vs BBR 1.42 |
| S2 | 负载 ping 最低 / 最高中位数 | 36.50 / 72.53 ms | 21.47 / 74.77 ms | ROCCET 最低延迟低，均值与峰值波动大 |
| S3: 5 Mbps / 1MB 队列 | 接收吞吐 | 4.66 Mbps | 4.64 Mbps | -0.4% |
| S3 | 负载 ping 均值 / 最低 / 最高中位数 | 78.12 / 63.19 / 99.55 ms | 58.38 / 20.23 / 118.55 ms | ROCCET 均值低 25%，但峰值高 19%、sd 达 14.41 vs BBR 2.42 |

36 轮 sender 重传段数全部记录为 `0`。正对照测试中 `reno` 在 S1 同等深缓冲下吞吐跌至 6.23 Mbps、负载 ping 均值高达 1827 ms，确认测试环境确实能区分 bufferbloat 行为。

**3. 结论与定位**

- **吞吐无优势**：ROCCET 与 BBR 吞吐差异均在 1% 以内（远小于实测波动）。
- **行为特征不同**：ROCCET 在探测/排空阶段会大幅调整窗口，因此能把瞬时最低延迟压到接近空载，但代价是延迟抖动大、部分场景峰值延迟明显高于 BBR（如 S1 峰值中位 127ms vs 70ms）。BBR 的延迟曲线更平滑、更稳定。
- **对游戏无直接作用**：手游对局主要使用 UDP，TCP 拥塞控制不影响对局帧率或 low 帧。
- 因此本版内核将 ROCCET 作为**可选内建**提供（默认仍为 `bbr` + `fq`），文档如实保留这组实测数据，不将其作为默认拥塞控制推荐。本机回环测试时还触发过一次上游自带的兜底日志 `TCP ROCCET: Recorded curr_min_rtt is 0`（回环 RTT <1ms 导致微秒换算为 0，源码含除零保护并跳过本轮 srRTT 更新，不影响后续通信、无崩溃）。


## 安装与回滚

- 仅适用于上述**完全一致**的系统版本（`OS4.0.2.0.XNCCN` / build `16012876` / 槽位 `_b`）且已解锁 BL、已备份原厂镜像的设备。
- 若你的 `vendor_boot_b` 之前已刷过本项目的裁剪版（SHA-256 以 `d5224378...` 开头），本次更新**只需刷 `boot_b_memcomp.img`**，不必重复刷 `vendor_boot`：
  ```powershell
  fastboot flash boot_b boot_b_memcomp.img
  fastboot reboot
  ```
- 首次从原厂切换或不确定 `vendor_boot` 状态时，两个镜像一起刷（`fastboot flash boot_b boot_b_memcomp.img` + `fastboot flash vendor_boot_b vendor_boot_b_memcomp.img`）。
- 回滚方法：刷回备份的原厂 `boot`（以及原厂 `vendor_boot`），或刷回 `v0.3.1-preview.1` 的 `boot_b_memcomp.img`。

---

## 历史版本归档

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
