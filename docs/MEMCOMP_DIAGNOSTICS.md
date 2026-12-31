# memcomp proactive 与 SDDC 队列诊断

## 当前基线

`0021`–`0024` 已固定在 `main`（`v0.3.2-preview.2` 之前），
CI run `52470098585` 已完成应用、KMI 对比与 KUnit。本文新增：

- `0032`：修复 SDDC seen-table 的 tombstone 探测，并增加队列/worker 计数；
- `0033`：让 proactive controller 支持 HyperOS 的 cgroup v1
  `mimd/uid_*` / `apps/uid_*` 层级，并增加选择拒绝计数；
- `variant=diagnostic` 构建入口：编译
  `CONFIG_MEMCOMP_PROACTIVE_CONTROLLER=y` 和
  `CONFIG_MEMCOMP_DEBUG_STATS=y`。生产 `production` 配置仍保持两者关闭。

proactive controller 的 `proactive_enabled` 默认仍为 0；诊断内核只暴露
接口，不会开机自动回收内存。

## 真机只读采样（旧内核）

2026-12-31 在 houji 上对当前 `6.1.157` 内核做 60 秒采样
（09:16:56–09:17:56，期间无主动压测）：

| 字段 | 60 秒增量 |
| --- | ---: |
| `pending` | 始终为 `0` |
| `queue_dropped` | `0`（累计保持 `32,474,945`） |
| `observed` | `+126` |
| `indexed` | `+98` |
| `promoted` | `+20` |
| `candidates` | `+2,408` |
| `aliases` | `+16` |
| `saved_bytes_total` | `+37,074` |

结论：累计的 `queue_dropped` 不是当前空闲状态下的持续积压；它发生在
负载突发阶段。`queue_dropped / observed` 不能直接当作丢弃率，因为
`observed` 是观察到的页数，而丢弃项之后可能被重新扫描或再次入队。

后台 `refill_scan()` 只在队列已经排空时运行，并在 `pending >= 64` 时
停止，因此它本身无法把 2048 项的队列填满；满队列丢弃来自前台新页
提交突发。旧内核缺少高水位、worker 消耗和 seen-table 拒绝计数，
无法进一步区分是突发流量还是 worker 吞吐不足。

## 诊断构建

工作流新增 `variant` 输入；未指定时为 `production`：

```bash
gh workflow run memcomp_phase2.yml \
  --ref <已推送分支或 main> \
  -f mode=candidate \
  -f variant=diagnostic
```

诊断构建会：

1. 在 `configure_memcomp.sh` 中打开 `MEMCOMP_PROACTIVE_CONTROLLER` 与
   `MEMCOMP_DEBUG_STATS`，并断言 `olddefconfig` / `savedefconfig` 未丢失；
2. 在 arm64 `Image` 构建中编译 proactive 代码；
3. 在 KUnit job 中额外打开 `CONFIG_MEMCOMP_DEBUG_STATS=y` 并运行
   `memcomp*` 用例；
4. 把实际变体写入 `artifacts/reports/memcomp-variant.txt`。

`mm/memcomp/tests/.kunitconfig` 默认打开 proactive controller，使常规
KUnit 也覆盖 `0033` 的代码和层级名称解析。

## SDDC 新字段

诊断内核的 `/sys/kernel/mm/memcomp/sddc` 新增：

| 字段 | 含义 |
| --- | --- |
| `queue_enqueued` | 成功进入环形队列的 token 数 |
| `queue_duplicate` | token 已在 seen 表中，重复入队被合并 |
| `queue_seen_rejected` | seen 表探测链已满且没有可复用空位/tombstone，入队被拒绝 |
| `queue_dropped` | seen 插入成功但环形队列已满，撤销标记并丢弃 |
| `queue_peak` | 历史最高 `pending`；达到 `queue_limit` 说明曾经打满 |
| `queue_limit` / `queue_batch` | 当前队列容量 `2048` 与单次 worker 上限 `16` |
| `worker_runs` | worker 激活并尝试取得锁的次数（包含 busy skip） |
| `worker_skipped_busy` | `mutex_trylock()` 失败而未处理的次数 |
| `worker_processed` | worker 已出队并尝试观察的 token 数 |
| `scan_refilled` | 后台 refill scan 新增到队列的 token 数 |

`queue_duplicate` 的修复点：删除 token 留下的 tombstone 不能再挡住
探测链后面的有效 token，否则同一 token 可能进入队列两次。

### 判读方法

在负载前后各取一次，或使用 `memcomp_diag.sh sddc-sample 30`：

- `queue_enqueued`、`queue_dropped`、`worker_*` 等是累计计数器，差值才有
  意义；`pending`、`saved_bytes`、`live_*` 是瞬时值，负差值不表示异常。
- `queue_dropped` 增长、`queue_peak` 接近 2048：队列满，先看
  `worker_processed` 与 `worker_runs` 的增量比；
- `worker_runs` 低、`worker_skipped_busy` 低，而 `pending` 有值：worker
  调度/唤醒延迟，而不是匹配算法单次太慢；
- `worker_runs` 高、平均每批处理量接近 16，仍有大量 drop：持续过载，
  单纯把 2048 调大只会把丢弃推迟，下一步应优化匹配/批处理或抑制低收益
  候选；
- `queue_duplicate` 很高：候选被重复提交，检查调用方或 seen 表；
- `scan_refilled` 应远低于 `queue_enqueued`；若异常高，检查后台扫描
  是否在空转。

## proactive controller 操作

设备端脚本见 [`tools/memcomp_diag.sh`](../tools/memcomp_diag.sh)：

```bash
adb push tools/memcomp_diag.sh /data/local/tmp/
adb shell su -c 'sh /data/local/tmp/memcomp_diag.sh status'
adb shell su -c 'sh /data/local/tmp/memcomp_diag.sh sddc-sample 30'
```

诊断内核启动后先看接口：

```bash
adb shell su -c 'ls /sys/kernel/mm/memcomp/proactive_*'
```

自动模式（只回收满足 `oom_score_adj >= 900` 的完整 UID 组）：

```bash
adb shell su -c 'sh /data/local/tmp/memcomp_diag.sh proactive-on-auto'
adb shell su -c 'cat /sys/kernel/mm/memcomp/proactive_state'
adb shell su -c 'cat /sys/kernel/mm/memcomp/proactive_stats'
```

显式目标测试（推荐先用于小规模 A/B）：

```bash
adb shell su -c 'sh /data/local/tmp/memcomp_diag.sh proactive-on-pid <PID>'
adb shell su -c 'sh /data/local/tmp/memcomp_diag.sh proactive-kick'
adb shell su -c 'sh /data/local/tmp/memcomp_diag.sh proactive-off'
```

开关顺序固定为：`owner=kernel` → `target_pid` → `enabled=1`；关闭为
`enabled=0` → `target_pid=0` → `owner=none`。`target_only=1` 表示显式
目标模式；写入时会把 TID 规范化为 TGID，并用组 leader 的
`start_boottime` 校验身份。目标进程退出、迁移 memcg 或 PID 被复用时
控制器会关闭，不会自动切换到其他应用。

### 选择诊断字段

`proactive_stats` 新增：

- `selection_uid_groups`：进入 UID 组层级检查的候选组数；
- `selection_small`：匿名页少于 32 MiB；
- `selection_not_cold`：inactive anon 少于 anon 的一半；
- `selection_lower_cold`：已有更冷的候选；
- `selection_foreground`：不满足后台组条件：空组、超过任务/组上限，或
  组内存在 `oom_score_adj < 900` 的进程；
- `selection_tryget_failed`：memcg 引用竞争失败；
- `selection_chosen` / `selection_none`：本次选择成功/失败；
- `pressure_rejected`：`pressure_allowed()` 拒绝次数（CPU busy、
  mem_full、PSI 停止）；高水位看 `skipped_high`，`!below_low` 的轻压力
  退出不计入；
- `target_only`：是否处于显式目标模式。

自动模式若 `selection_uid_groups` 为 0，先检查 `/dev/memcg` 下的实际
层级和 `cgroup_name`；若 `selection_chosen` 为 0，则看哪一个拒绝计数
增长。只有 `requests`、`reclaimed_pages`、`worker_cpu_ns` 同时增长，
才说明控制器真正执行了回收。

## 验收标准

- 生产配置：`MEMCOMP_PROACTIVE_CONTROLLER` 与 `MEMCOMP_DEBUG_STATS`
  均未启用，`Image + modules` 构建通过；
- 诊断配置：两项均为 `=y`，arm64 构建通过，KUnit 全量通过；
- SDDC：`queue_peak`、`worker_processed`、`queue_duplicate` 的 KUnit
  断言通过；真机空载采样无新增 `queue_dropped`；
- proactive：自动模式在受控内存压力下出现 `selection_chosen > 0` 与
  `requests > 0`；显式目标退出后 `enabled=0`、`target_only=0`，
  且不会误回收其他应用。

未完成真机诊断内核刷入和长期功耗/卡顿 A/B 前，不将 proactive 或队列
计数变化写成性能收益。
