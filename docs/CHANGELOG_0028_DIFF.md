# `0028` 补丁变更说明（MGLRU 代码页保护补完）

## 改了什么

- `mm/vmscan.c` 共 4 处内部改动（约 20 行），不触碰任何导出符号：
  1. 新增 `folio_is_exec_file_first_use()` 与 `folio_keep_referenced_on_isolate()` 封装首次使用和隔离保留判断。
  2. `folio_update_gen()` 对 `VM_EXEC && file_lru` 的可执行文件页晋升时保留 `PG_referenced`。
  3. `lru_gen_look_around()` 首次使用激活可执行文件页时也设置 `PG_referenced`。
  4. `isolate_folio()` 对已映射文件页（`folio_is_file_lru && folio_mapped`）不清除 `PG_referenced`；匿名页仍按原逻辑清除。
- `mm/memcomp/tests/mglru_port_test.h`：新增 2 个 KUnit 用例，并更新原有首次使用晋升用例的断言。

## 为什么改

- `0023` 的首次使用晋升逻辑（对应上游 `0ee06ee38a`）在 6.1 上虽然能让代码页在页表扫描时晋升，但随后 `isolate_folio()` 会清掉 `PG_referenced`，且 `folio_update_gen` 没有保留该标记，晋升结果在到达 `shrink_folio_list` 前就丢失，代码页保护只“半生效”。
- 本地 kprobe 实测：压力窗口内 4118 次 exec 文件页 `folio_update_gen` 调用全部晋升成功，但代码页驻留率与普通数据页几乎相同。

## 防死循环机制

- 保留的 `PG_referenced` 在 `shrink_folio_list()` 命中现有 `lru_gen_enabled() && folio_mapped && folio_test_referenced -> keep_locked` 路径。
- 随后 `evict_folios()` 的回退循环通过 `set_mask_bits(..., BIT(PG_active))` 清掉引用标记并放回最年轻代（`max_seq`），每个标记只兑换一代宽限，不会在同一轮被反复扫描空转，也不会触发 `VM_WARN`。

## 实测收益

- 本机 KUnit 预验证：493 项，`454 pass / 39 skip / 0 fail`（比上一版多 2 项）。
- 同机 clang 19 构建、只差 `0028` 的真机 A/B（128 MiB 代码页 + 128 MiB 普通只读数据页 + 96 MiB 匿名内存压力，6 轮）：

| 轮次 | 代码页驻留 | 普通只读数据页驻留 | `sys_pgsteal_file_delta` |
| --- | ---: | ---: | ---: |
| A1（未打 `0028`） | 84.45% | 84.54% | 357182 |
| B1（首次刷入 `0028`） | 95.36% | 88.68% | 345291 |
| B2（第二次独立刷入） | 97.76% | 87.20% | 327151 |

- 中等压力下代码页平均驻留从约 84.5% 提升到约 96.6%，并高于普通只读数据页约 7–10 个百分点。

## 已知边界

- 高压力下代码页和普通数据页仍可能一起下降；这是相对优先级保护，不是绝对不回收。
- 保代码页意味着普通数据缓存更容易被让位淘汰，属于预期权衡。
- A/B 实际完成 `A1-B1-B2`；原计划第二轮回刷基线的 A2 因手机重启后停在 fastboot 且 USB 断开未执行。
- epoll 约 330→278 ns 属于 `0027` 第三批，不是 `0028` 的效果。
- 云端 CI run `52492906590` 状态记录为 `{{CI_STATUS_PLACEHOLDER}}`，发布前由主代理回填。
