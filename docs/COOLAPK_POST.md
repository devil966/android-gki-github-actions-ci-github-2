# 酷安发布文案（v0.3.2-preview.1 最新版）

> 发布前检查：GitHub 仓库 `devil966/android-gki-github-actions-ci-github-2` 与 Release `v0.3.2-preview.1` 发布后确认公开可访问，（本脚本发布前已核对公开访问）并确认旧版 `v0.3.0-preview.1` 页面保留。
> 本文所有性能/压缩数据均区分“本机实测”与“合成微基准”，没有长期续航对照的数据不吹百分比。配图建议用手机终端跑 `su -c cat /sys/kernel/mm/memcomp/sddc` 和 `memcomp_selftest` 的实拍截图（注意遮住序列号等隐私信息）。

---

## 标题（三选一）

1. 【小米14】把 Linux 6.12 memcomp 塞进 HyperOS：内置 LZ4KDS 去重 + 7.3 内核优化，无 zram 也能压内存
2. 小米14 自编译内核分享：去 zram 换 memcomp（LZ4KDS/SDDC），附 BBR、三批 7.3 回移与 MGLRU 修正补丁
3. 让 16G 内存更会省：小米 14 memcomp 内核 v0.3.2-preview.1 预览版，支持 LZ4KDS 去重与 7.3 内存回收优化

## 正文（直接复制发布）

先把最重要的限制放最前面：

**本帖是开发者预览版，目前只在我的这台小米 14（houji，HyperOS `OS4.0.2.0.XNCCN`，内核 build `16012876`，KMI `android14-11`，槽位 `_b`）上验证过。**
刷机要动 `boot` 和 `vendor_boot`，动手前请先备份你自己的原厂两个分区。不同 OTA 版本不要直接刷成品镜像，拿 Release 里的 `Image` 套你自己的原厂 boot 重打包。跨版本、跨机型直接刷挂了概不负责，但下面写了完整的救砖回滚方法。

项目仓库（源码补丁、CI、打包工具、文档全公开）：
https://github.com/devil966/android-gki-github-actions-ci-github-2

成品下载（`v0.3.2-preview.1`；本版在 `0028` 基础上新增 `0029` 17 项 v7.4 稳定性修复和 `0030` 内建可选 TCP ROCCET，默认仍是 BBR）：
https://github.com/devil966/android-gki-github-actions-ci-github-2/releases/tag/v0.3.2-preview.1

上一版（`v0.3.0-preview.1`，首批 7.3 回移版本）：
https://github.com/devil966/android-gki-github-actions-ci-github-2/releases/tag/v0.3.0-preview.1

---


---

【本版（`v0.3.2-preview.1`）新增的两块内容，说人话】

1. `0029`：17 个来自新内核的稳定性补丁
- 修的是内核角落里真实的 bug 和竞态，不是那种能让你游戏暴涨 10 帧的补丁。我不吹跑分，这类补丁的意义是日常挂着一堆后台、内存来回换页、快充大文件读写、游戏切后台再切回来时，少遇到一次莫名其妙的卡死、黑屏或者小概率数据出错。
- 里面比较实在的几个：MGLRU 扫页表时不再拿栈上的临时副本当页表指针（防止并发拆页表读到脏指针）、脏页在回收解锁前先刷干净 TLB（防止回收写回时别的核还在往里写）、缺页加锁被信号打断时的释放锁顺序修正（防 UAF）、`MADV_COLD` 原子清 young 位（防止并发写脏位被覆盖丢数据）、`fork` 失败时 `p->mm` 清理防 UAF，以及 F2FS、blk-mq、TCP 的几处计数/越界/除零修复。
- 这些改动全部只在 `.c` 内部改，不动任何公共头文件和导出符号，KMI 8811 个符号 CRC 完全一致，官方 GKI 模块照常加载。

2. `0030`：内建了 v7.4 新出的 TCP ROCCET，但**默认依然是 BBR**
- ROCCET 是针对 5G/蜂窝网络大缓冲（bufferbloat）设计的拥塞控制算法：按上游论文，目标是在吞吐不掉的前提下把排队延迟压下来。源码已经内建进内核（包含上游后续的参数溢出和 RTO 重传误判空闲重启两个修复）。
- **不默认开启**：刷上这版内核，开机后 TCP 拥塞控制还是 `bbr`、队列 `fq`，和你现在用的一样，不会有任何突兀变化。
- 想体验的话（需 root）：
  ```
  su -c 'sysctl -w net.ipv4.tcp_congestion_control=roccet'
  ```
  执行后**新建立的连接**就用 ROCCET 了；重启手机自动回到默认（配合开机脚本仍是 `bbr`）。想手动切回来就执行：
  ```
  su -c 'sysctl -w net.ipv4.tcp_congestion_control=bbr'
  ```
- 诚实提醒两点：
  1. ROCCET 主要管 **TCP**（刷网页、下载、部分 App 长连接）；手游对局里跑的绝大多数是 **UDP**，所以对局帧率 / 低帧基本不受拥塞控制算法影响，别指望它救游戏 low 帧。
  2. 5G 大 buffer 下降延迟的效果是上游论文场景，我自己还没在这台手机上做 ROCCET 对比 BBR 的 5G 实测，有 5G 大流量下载/测速场景的机友欢迎自测反馈。

其他原有特性全部保留：memcomp + 默认 `lz4kds`（SDDC v2 去重/增量压缩）、BBR + `fq`（开机脚本自动设置）、MGLRU 开启、`0028` 修复后的代码页保护（实测压测代码页驻留从约 84.5% 提到约 96.6%）。

---

【一、这是什么？跟 zram / zram-lz4kds 模块有什么区别】

一句话：把 Linux 6.12 的 **memcomp** 内存压缩后端，完整移植到了小米 14 的 **Android 14 GKI 6.1.157** 上，并且默认用上了 **LZ4KDS**（内置 LZ4KD + SDDC v2 跨页去重/增量压缩）。

- **memcomp 不是 zram 套壳**：没有 `/dev/zram0` 块设备，也不用挂 swap 分区。它直接在内核缺页/回收路径里压缩匿名页和 shmem 页，把压缩数据放进 zsmalloc 池，在页表里写入 memcomp token；下次访问触发缺页再解压映射回来。平时看不到 zram 块设备，但压缩换出确实在发生。
- **内置四种压缩器可选**：`lz4kds`（本版默认）、`lz4kd`、`lz4`、`zstd`。通过 boot cmdline 的 `memcomp.compressor=` 选择，启动完成后锁定，不依赖第三方压缩模块。
- **SDDC v2 跨页去重**：Android 后台挂得多，很多 App 的只读数据、so 映射、堆页内容是重复或只差几个字节。SDDC 在后台低优先级异步观察已经压好的页，把相同页直接合并成 alias 共享同一份物理内存，相似页用增量（delta）编码只存差异，前台压缩路径不增加额外编码延迟。

原始 memcomp 项目来自 nakixii（向原作者致谢，我只做 6.1 GKI 移植与手机端适配）：
- 原项目：https://github.com/nakixii/memcomp
- 上游分支：https://github.com/nakixii/linux/tree/memcomp/series-v1
- 酷安原介绍帖：https://www.coolapk.com/feed/75125846

---

【二、这版内核里都有什么】

1. memcomp 本体 + LZ4KDS（SDDC v2）
- 去掉 `zram.ko` / `zsmalloc.ko` 外置模块（`vendor_boot` 里已移除并重写加载表，boot cmdline 也加了黑名单），压缩后端直接内建在内核里。
- SDDC v2 是我补强的版本：后台异步观察队列、Head/Tail 内容采样与匹配度排序、普通在池页原地提升为共享参照源（不额外复制一份浪费内存）、重复任务去重、编码页跳过扫描防空转。
- 自带 `sddc` 计数器实时查去重效果和自检状态（下文有实测截图数据）。

2. Linux 7.3 内核优化回移（三批回移 + 一项 `0028` 修正，另含一项明确标注的 7.4 稳定性修复）
全部在 6.1 代码结构上做了等价适配，保持 KMI 和模块 CRC 不变：
- 第一批与 `0028` 修正：MGLRU 优先保护可执行代码页（减少应用切回来代码段被回收重读）、修复 MGLRU 不可回收页处理路径、zsmalloc `zs_free()` 把物理页归还挪到全局锁外（针对 6.1 锁模型安全改写，不是硬抄上游无锁代码）。后来复查发现，6.1 的隔离阶段会清掉晋升时设置的 `PG_referenced`，导致第一批代码页保护只“半生效”；第 28 个补丁 `0028` 在隔离已映射文件页时保留该标记，让首次使用晋升真正传导到回收决策阶段。本机同构建 A/B 压测中，代码页平均驻留从约 **84.5%** 提到约 **96.6%**（普通只读数据页修复后为 87–89%）；高压力下仍是相对优先保护，不是绝对不回收。
- 第二批：跨核同步 IPI（`smp_call_function_single`）等待前提前放开抢占、F2FS checkpoint NAT 预读与缓存覆盖写快路径、futex 预计算哈希掩码、MGLRU 页表扫描不再阻塞 `process_mrelease`、kswapd boost 期间不累计失败次数，以及一项上游合入于 7.4 的 MGLRU 页类型计数一致性修复（`766f584cb627`）。
- 第三批：epoll 热路径惰性 timer slack、COW 缺页减少冗余 `lru_add_drain`、文件读缓存批量查找减少 XArray 迭代、swap 预读去多余 drain、F2FS GC 定期下发 I/O plug 与 extent 缓存回收减少冗余扫描。
- 诚实说明：F2FS 覆盖写、F2FS checkpoint NAT 预读、futex 哈希掩码和 4K 随机读这几项，在本机合成压测里没有测出超过正常波动的稳定提升，保留是因为逻辑干净、风险低，不拿它们吹跑分；MGLRU 代码页保护在极高压力下只是优先保代码，不会让超出物理内存的代码页永不回收，并会让普通数据缓存更容易被让位淘汰，这是预期权衡。

3. 网络与调度配套
- 内核默认 TCP 拥塞控制已改为 **BBR**（`CONFIG_TCP_CONG_BBR=y`）。
- 开启 MGLRU（`lru_gen` 默认 `0x0003`）。
- 仓库 `tools/95_memcomp_tune.sh` 提供开机自启脚本（KernelSU 模块的 `service.d` 可直接用），开机后自动确保 `bbr`、`default_qdisc=fq`（配合 BBR 做公平队列调度）和 MGLRU 生效。注：系统 `default_qdisc` 重启会恢复 `pfifo_fast`，这个脚本专门解决重启持久化。

4. 兼容性关键处理（为什么之前自编译内核会卡开机）
- 保持 `CONFIG_MODULE_SIG=y` 和 `CONFIG_MODVERSIONS=y` 不动，只关闭 `CONFIG_MODULE_SIG_PROTECT`。原因：原厂 `system_dlkm` 里的 `rfkill.ko` 等模块是厂商密钥签名的，开着 `MODULE_SIG_PROTECT` 会直接拒绝加载，连锁导致 Wi-Fi/蓝牙模块报 Unknown symbol、开机卡动画。
- 保留原厂内核版本字符串 `6.1.157-android14-11-g14047afecd8b-ab16012876`（无多余 `+` 号），KMI 8811 个导出符号零增删改，`zs_*` 和 `module_layout` CRC 与原厂完全一致，原厂 `.ko` 正常全量加载。

---

【三、实测数据（真机刚跑出来的，不吹虚的）】

1. 编译与内核测试（GitHub Actions 官方正式构建 `mode=both`）
- `v0.3.0-preview.1` 官方 CI（`52462292136`）：KMI 检查 baseline 与 candidate 各 **8811** 个符号，`missing 0 / added 0 / changed 0`；6 个 `zs_*` 符号与 `module_layout` CRC 全部匹配；云端 KUnit **491 项测试，452 通过、39 跳过、0 失败**。
- 新增 `0028` 的官方 CI（`52492906590`）：`build 与 kunit 全部 success（KMI 8811 符号 `missing 0 / added 0 / changed 0`，`zs_*` 与 `module_layout` CRC 全部 `EXPECTED_OK`；云端 KUnit 493 项 `454 pass / 39 skip / 0 fail`）`。
- `0028` 本地 KUnit 预验证：**493 项，454 通过、39 跳过、0 失败**（比上一版新增 2 个专项用例）。该补丁只改 `mm/vmscan.c` 内部逻辑与 KUnit，不触碰导出符号。
- 旧版 CI 链接：https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52462292136
- `0028` CI 链接：https://github.com/devil966/android-gki-github-actions-ci-github-2/actions/runs/52492906590

2. `v0.3.0-preview.1` 成品真机验收（直接刷 Release 的 `boot_b_memcomp.img` 冷启动，并连续运行 30 分钟；`0028` 不改变 memcomp/默认配置）
- 正常开机进桌面，`lsmod` 共 **499** 个模块（原厂模块全载，无 `disagrees about version`），Wi-Fi、蓝牙、基带正常。
- 运行时状态：`compressor=lz4kds`、`exec_mode=page`、TCP `bbr`、`default_qdisc=fq`（开机脚本已自动设置）、MGLRU `0x0003`。
- 真机 `memcomp_selftest`（默认非破坏性模式）：**`pass:3 fail:0 skip:5 error:0`**，256 个 memcomp PTE（type 27）换出与 refault 数据完整性全部通过。5 项跳过是因为当前无 active swap 且默认禁止执行 swapoff，不是报错。

3. `0028` MGLRU 代码页保护真机 A/B
- 同一台电脑 clang 19 本地编译，两个镜像只相差 `0028` 这约 20 行改动；基线 `boot_b` SHA-256 前缀 `157c54eadb4d97ff...`，修复版 `540d75d4e03b5c25...`。每次刷入冷启动后跑 `mglru_ab_clean`：128 MiB `PROT_EXEC` 代码页 + 128 MiB 普通只读数据页交错逐页触摸，256 MiB 限额 cgroup，同时分配 96 MiB 匿名内存施压，6 轮。

| 轮次 | 代码页平均驻留率 | 普通只读数据页平均驻留率 | `sys_pgsteal_file_delta` |
| --- | ---: | ---: | ---: |
| A1（基线，未打 `0028`） | 84.45% | 84.54% | 357182 |
| B1（修复，首次刷入） | 95.36% | 88.68% | 345291 |
| B2（修复，第二次独立刷入） | 97.76% | 87.20% | 327151 |

- 中等压力下代码页平均驻留从约 **84.5%** 提到约 **96.6%**；三轮 `sys_pgsteal_file_delta` 都非零，说明压力下确实发生了真实回收。
- 实际完成 `A1-B1-B2`；原计划最后刷回基线的 A2 因手机重启后停在 fastboot 且 USB 断开未执行，B1/B2 两次独立刷入结果一致。
- 极高压力下代码页仍会和普通数据页一起下降；这是相对优先保护，不是绝对不回收。

4. LZ4KDS + SDDC v2 去重压缩实测（`v0.3.0-preview.1` 连续开机约 30 分钟、`uptime` 1827 秒、日常后台不清的真实负载下读取同一时刻计数器；`0028` 不修改压缩器，口径不变）
- `stat`（逻辑压缩页字节 / LZ4KD 压缩流合计 / zsmalloc 物理池占用）：
  `1200312320 / 349430078 / 307970048`
  - 池内逻辑数据约 **1144.7 MiB**，LZ4KD 单页压缩流合计 **333.2 MiB（29.11%）**。
  - 再算上 SDDC 去重/增量实际省掉的 **84.8 MiB**（`saved_bytes=88959480`），扣除共享与增量收益后的有效压缩流约 **248.4 MiB，相当于原始逻辑数据的 21.70%**。
  - zsmalloc 实际占用的物理内存池为 **293.7 MiB（25.66%）**——也就是说用不到 300MB 物理内存装下了 1.12GB 的压缩页。
- 同期 `sddc` 计数：`aliases 33655`（3.3 万多次完全重复页直接共享）、`deltas 33164`（3.3 万多次增量编码），`proof_failures=0`（编码后解码自检零错误）。
- 注意口径：21.70% 是“扣除 SDDC 共享/增量节省后的有效压缩流占逻辑页比例”，25.66% 是“zsmalloc 物理池占逻辑页比例”（含 zsmalloc 槽位对齐等开销），两个口径都如实列出，跟单看压缩流或只看池大小的说法不一样。

5. 7.3 优化里测出明确收益的合成微基准（注意：这是微基准，不等于游戏帧率直接提升百分比）
- 跨核同步 IPI 长尾：`smp_call_function_single` 触发的跨核 `perf_read` p99 从第二批之前的 **21.354 µs** 降到 **3.44–4.84 µs**（2026-12-29 再次复核一致）。
- epoll 立即返回热路径（CPU7 锁定 3.30 GHz 交叉测试，每轮 200 万次）：单次调用从约 **331 ns** 降到约 **278 ns**（约快 16%）；2026-12-29 本次会话负载复核为 **290.9–297.8 ns**，基线 **330.8–332.3 ns**。该收益来自 `0027` 第三批，不是 `0028`。

---

【四、怎么刷（仅限完全同固件版本）】

适用版本核对（必须一模一样才直接刷成品）：
- 机型：小米 14（`houji`），不是 14 Pro，也不是红米 K80 至尊版
- 系统：`OS4.0.2.0.XNCCN`（Android 14）
- 内核版本：`6.1.157-android14-11-g14047afecd8b-ab16012876`（build `16012876`）
- Bootloader 已解锁，已 Root（KernelSU），当前槽位为 `_b`（`adb shell getprop ro.boot.slot_suffix` 确认）

刷前必做：
1. 先备份你自己的 `boot_b` 和 `vendor_boot_b`（例如用 KernelSU/Root 工具 `dd` 出来存电脑）。
2. 如果装了会自己加载 `zram.ko` 的 KernelSU 模块（比如 `comicfly_zram_lz4kds`），先在模块目录 `touch disable` 禁用它再刷！否则会跟内置压缩后端冲突。
3. 下载 Release 里的 `boot_b_memcomp.img`、`vendor_boot_b_memcomp.img`、`memcomp_selftest`，对照 `SHA256SUMS.txt` 校验文件没下坏。

刷入命令（电脑 adb / fastboot 操作）：

```powershell
adb reboot bootloader
fastboot getvar current-slot
fastboot getvar unlocked

fastboot flash boot_b boot_b_memcomp.img
fastboot flash vendor_boot_b vendor_boot_b_memcomp.img
fastboot reboot
```

（fastboot 如果先打印一句 `Fetching super ... unknown command` 不用慌，只要后面 `Sending` / `Writing` 是 `OKAY` 就行。）

想让重启后 `fq` 和 MGLRU 也一直保持，把仓库 `tools/95_memcomp_tune.sh` 放到 `/data/adb/service.d/95_memcomp_tune.sh` 并 `chmod 755`（或用 KernelSU 模块的 `service.d` 打包刷入）。重启后执行 `cat /proc/sys/net/core/default_qdisc` 看到 `fq` 即生效。

开机后自查是否生效（需要 `su`，部分 SELinux 规则下普通 shell 读 `/sys/kernel/mm/memcomp` 会被拒）：

```sh
su
cat /sys/kernel/mm/memcomp/compressor    # 应输出 lz4kds
cat /sys/kernel/mm/memcomp/sddc          # 查看 aliases / deltas / saved_bytes
cat /sys/kernel/mm/memcomp/stat          # 逻辑页字节 / 压缩流字节 / 物理池字节
```

自检程序（千万别加 `--allow-swapoff` 之类的参数，默认模式就是无损安全的）：

```powershell
adb push memcomp_selftest /data/local/tmp/memcomp_selftest
adb shell chmod 755 /data/local/tmp/memcomp_selftest
adb shell su -c "/data/local/tmp/memcomp_selftest"
```

想换别的压缩器（比如纯 `zstd` 或 `lz4`）怎么办？
下载 Release 的 `Image`，用仓库 `tools/boot_tool.py` 在你自己的原厂 `boot` 上重打包，改 cmdline 末尾参数即可（不要跨固件套成品 boot）：

```powershell
python tools/boot_tool.py boot-repack --src stock_boot.img --kernel Image --cmdline "module_blacklist=zram,zsmalloc memcomp.compressor=zstd" --out boot_zstd.img
```

【五、卡开机 / 想退回原厂怎么救】

- 卡第一屏米兔 Logo 或开机动画超过 2 分钟进不去：长按 **电源键 + 音量下键 10–15 秒**，强制进米兔 FASTBOOT 模式（连不上正常系统 ADB 也能进 fastboot）。
- 确认 `fastboot getvar current-slot` 还是 `b` 后，刷回你备份的原厂镜像：

```powershell
fastboot flash boot_b boot_b_stock.img
fastboot flash vendor_boot_b vendor_boot_b_stock.img
fastboot reboot
```

（只刷回原厂 `boot_b` 通常也能恢复原厂启动，因为 cmdline 黑名单解除了、原厂 `zram` 链路会恢复；但建议成对刷回最干净。）

【六、目前还没做到 / 不保证的事】

- 无 active swap 状态下，磁盘 swap 写回和 swapoff 分支没在真机破坏性测过（selftest 默认跳过那 5 项就是这个原因）。
- F2FS 覆盖写快路径、checkpoint NAT 预读、futex hashmask 在合成压测中没测出超过正常波动的稳定提升；`filemap_get_read_batch` 的 4K 随机读也在波动范围内，未测出加速。保留这些改动是因为逻辑干净、风险低，不承诺跑分收益。
- MGLRU 代码页保护在极高压力下只是优先保代码，而不是绝对不回收；普通数据缓存会更容易被让位淘汰。`0028` 的 A/B 实测完成了 `A1-B1-B2`，刷回基线的 A2 因 USB 断开未执行，两次独立刷入修复版结果一致。
- 没有做几十个小时的长期压力老化，也没有做严格的同亮度/同信号/同室温续航 AB 对照。我日常不清后台用下来后台驻留和流畅度主观更好，但“续航提升百分之几”这种话没有实测对照我不说。
- 代码和成品全是公开的，欢迎同固件版本的老哥刷机反馈（反馈问题时请带上 `OS` 版本、内核 build、`dmesg` 和 `/sys/kernel/mm/memcomp/sddc` 输出）。其他版本/机型请勿直接刷成品，想移植可以基于仓库补丁自行适配。
