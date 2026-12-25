# memcomp Phase 2 验证记录

记录日期：2026-12-25。对象是 `memcomp-phase2` 分支、Xiaomi 14（`houji`）
上的 Candidate 内核。

## 1. 构建与补丁

- AOSP manifest：`common-android14-6.1-2025-12`
- Release tag：`android14-6.1-2025-12_r29`
- Common commit：`14047afecd8bfcb7685edf2d88bb65bbffa31f25`
- Build ID：`16012876`
- 目标 KMI：`android14-11`
- Workflow run：`51748746212`，`build` 与 `kunit` 均成功
- 补丁数：17

## 2. 内核配置

手机端直接读取 `/proc/config.gz` 的结果：

```text
CONFIG_MODVERSIONS=y
CONFIG_MODULE_SIG=y
# CONFIG_MODULE_SIG_PROTECT is not set
CONFIG_MEMCOMP=y
CONFIG_MEMCOMP_DEFAULT_COMPRESSOR="zstd"
CONFIG_ZSMALLOC=y
CONFIG_CRYPTO_ZSTD=y
```

Candidate `Image` 的 IKCONFIG 还确认：

```text
# CONFIG_ZRAM is not set
# CONFIG_ZSWAP is not set
```

`CONFIG_MODULE_SIG_PROTECT` 被关闭是为了让原厂 `system_dlkm` 模块能够加载；
`CONFIG_MODULE_SIG` 与 `CONFIG_MODVERSIONS` 均保留。

## 3. KMI / ABI / CRC

`reports/symvers.txt`：

```text
baseline symbols: 8811
candidate symbols: 8811
missing: 0
added: 0
changed (excluding allowed zsmalloc owner moves): 0
EXPECTED_OK zs_create_pool 0xbcf1f0e6 owner=vmlinux
EXPECTED_OK zs_destroy_pool 0xc69b7ee5 owner=vmlinux
EXPECTED_OK zs_malloc 0xb29533ee owner=vmlinux
EXPECTED_OK zs_map_object 0xc341ae6d owner=vmlinux
EXPECTED_OK zs_unmap_object 0x924c46f8 owner=vmlinux
EXPECTED_OK zs_free 0x958df3ac owner=vmlinux
EXPECTED_OK module_layout 0xea759d7f owner=vmlinux
```

ABI 报告 SHA-256：

```text
abi_symbollist
  baseline  E2BB73B7A3F0649BB99DEDC950D0BE32AE20AAB19EEA293D83BF871ED2F3082D
  candidate E2BB73B7A3F0649BB99DEDC950D0BE32AE20AAB19EEA293D83BF871ED2F3082D
abi_symbollist.report
  baseline  3FC3E49292AD718E98D6B414F1B8E7370400845967805FD02FCF383664369C78
  candidate 3FC3E49292AD718E98D6B414F1B8E7370400845967805FD02FCF383664369C78
abi.stg
  baseline  FEE6D03C378EB73190AEF17A236C1804181284F352B7B7AFCFC2E19B6B03EC58
  candidate FEE6D03C378EB73190AEF17A236C1804181284F352B7B7AFCFC2E19B6B03EC58
```

`zs_*` 的 owner 从外置 `zsmalloc` 移到内建 `vmlinux` 是预期变化，其余 KMI
符号与 CRC 未改变。

## 4. KUnit

运行平台：GitHub Actions Ubuntu runner，x86_64 QEMU。

```text
Testing complete. Ran 476 tests: passed: 437, skipped: 39
```

失败数为 0。跳过项来自 KUnit 的构建环境的可用特性，不等同于失败；日志保存在
运行号为 `51748746212` 的 `memcomp-phase2-kunit` artifact。

## 5. 真机启动与模块拓扑

测试设备：

```text
Xiaomi 14 / houji
Android 14 / OS4.0.2.0.XNCCN
KMI android14-11 / build 16012876
slot _b
```

启动后观测：

```text
boot_completed = 1
bootanim = stopped
kernel = 6.1.157-android14-11-g14047afecd8b-ab16012876
zram_block = 0
zram_mod = 0
zsmalloc_mod = 0
node_cache = 1
modules = 498
```

关键系统模块 `rfkill`、`cfg80211`、`mac80211`、`bluetooth` 均出现在
`/proc/modules`。`memcomp` sysfs 初始状态：

```text
compressor=zstd
boot_compressor=unavailable
exec_mode=page
async_enabled=unavailable
async_proactive=0
sync_batch=batches 0 pages 0
```

`boot_compressor=unavailable` 与 `async_enabled=unavailable` 是当前实现的设计
返回值，不是 sysfs 读取失败；功能压缩器由 `compressor=zstd` 给出。

## 6. 真机 selftest

执行命令：

```sh
su -c /data/local/tmp/memcomp_selftest
```

结果：

```text
TAP version 13
1..8
ok 1 PAGEOUT: 256 memcomp PTEs (type 27), 0 present
ok 2 PAGEOUT/refault data integrity (all bytes)
ok 3 refault pagemap: all pages present, not swapped
ok 4 # SKIP clean swap-cache eviction: no active swap; not applicable
ok 5 # SKIP dirty swap-cache rewrite: no active swap; not applicable
ok 6 # SKIP dirty swap-cache rewrite integrity: no active swap; not applicable
ok 7 # SKIP swapoff integrity: not explicitly authorized (default is non-destructive)
ok 8 # SKIP swap restoration: not explicitly authorized (default is non-destructive)
# Totals: pass:3 fail:0 xfail:0 xpass:0 skip:5 error:0
```

该项证明匿名页确实被转换为 memcomp 使用的 type 27 页表项，并且重新访问时数据
完整。当前测试环境没有 active swap，且没有授权 swapoff，因此 5 项按设计跳过。

## 7. 短期稳定性

- 启动 ID 在 uptime 约 104 秒到 314 秒间保持不变。
- `logcat -b crash` 记录为 0 行。
- `cnd`、`system_server` 持续运行。
- 未出现 `exports protected symbol`、`Unknown symbol rfkill` 或大面积模块加载
  `Permission denied`。
- dmesg 仅记录主动黑名单的 `Module zsmalloc is blacklisted`；符合预期。

## 8. 尚未证明

- 多轮冷启动与长时间（小时/天级）内存压力稳定性
- active swap、writeback、swap-cache 和 swapoff 路径
- 与 zram/zswap 的真实机性能、内存收益、续航或应用驻留率对比
- 其他 HyperOS/Android 版本、其他 KMI 和其他设备

因此当前结论限定为：**memcomp 已成功移植并在目标设备上完成基本 pageout/refault
功能验证**，而不是“已经证明长期稳定或性能更好”。
