# LZ4KD 与 LZ4KDS（SDDC v2）说明

本分支把 LZ4KD（4 KiB 页优化的 LZ4 变种）作为内建 crypto 算法编进内核（`CONFIG_CRYPTO_LZ4KD=y`），并在此基础上实现了 SDDC v2 跨页去重/增量压缩层，组成默认压缩器 `lz4kds`。

该实现链接进 `vmlinux`，不新增任何 `EXPORT_SYMBOL*`，因此不改变 KMI 符号表和 `module_layout` CRC。

## 可选压缩器

启动时通过 boot cmdline `memcomp.compressor=` 选择，启动完成后锁定：

| 参数 | 说明 |
| --- | --- |
| `lz4kds` | 默认推荐。LZ4KD 单页压缩 + SDDC v2 后台跨页去重（alias 共享）与增量（delta）压缩 |
| `lz4kd` | 仅无状态单页 LZ4KD 压缩，不带跨页去重 |
| `lz4` | 标准内核 LZ4 |
| `zstd` | 标准内核 Zstandard（默认压缩等级） |

## SDDC v2 机制

- 前台零额外同步编码：新页先按普通 LZ4KD 压缩写入 zsmalloc，随后把槽位 token 投递到后台异步观察队列（单并发 workqueue，避免抢占前台/游戏 CPU）。
- 内容采样与匹配：后台 worker 对压缩流做 Head/Tail 采样哈希索引，先查完全相等（alias 候选），再按连续匹配字节数（`match_bytes`）对候选源排序，优先复用已被多次引用的源以减少碎片。
- 普通页原地提升：匹配的参照源直接原地升级为共享 BASE（所有权转给 `base` 引用计数），不额外复制一份到别处。
- 安全自检与身份校验：每个 delta 编码立即在内存里做解码 round-trip 自检（`proof_failures` 计数），提交回槽位前在槽锁内核对 `word` 与 `length` 未变（若已被写回、刷新或释放则直接丢弃结果）。写回路径会把 alias/delta 展开还原成普通压缩流，对上层透明。
- 防空转：普通压缩流写入与 SDDC 编码指针分离标记，扫描跳过已编码页，并对重复投递任务去重。

## 查看运行状态

部分 SELinux 策略下普通 `shell` 读取会被拒绝，请使用 root：

```sh
su -c 'cat /sys/kernel/mm/memcomp/compressor'
su -c 'cat /sys/kernel/mm/memcomp/sddc'
su -c 'cat /sys/kernel/mm/memcomp/stat'
```

### `stat` 三项口径
1. `stored`：池内逻辑数据字节数（含全零页折算）。
2. `compressed_bytes`：各槽位记录的 LZ4KD 压缩流长度合计（**未扣除** SDDC 去重/增量节省，作为基线对照）。
3. `pool_total`：zsmalloc 实际占用的物理内存池字节数（含槽位对齐与分配器开销）。

### `sddc` 关键字段
- `aliases`：已完成的完全重复页共享数（alias）。
- `deltas`：已完成的增量编码页数。
- `saved_bytes` / `saved_bytes_total`：当前仍生效 / 历史累计由 SDDC 节省的流字节数。估算“扣除 SDDC 收益后的有效压缩流”可用 `compressed_bytes - saved_bytes`（此值为逻辑流口径估算，实际物理占用以 `pool_total` 为准）。
- `proof_failures`：编码自检失败次数，正常应始终为 `0`。

## KUnit 覆盖
由 memcomp KUnit 套件覆盖：LZ4KD roundtrip、delta 编解码 roundtrip，以及 SDDC v2 的异步队列、alias 共享、源提升与源先释放、写回展开还原、身份过期拒绝转换、编码槽扫描跳过等用例。当前云端全量 491 项测试 `452 pass / 39 skip / 0 fail`。
