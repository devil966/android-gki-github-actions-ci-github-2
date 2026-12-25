# v0.1.0-preview.1

发布日期：2026-12-25

这是 Xiaomi 14（`houji`）上 memcomp Phase 2 移植的首个开发者预览成品。

## 适用范围

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
目标槽位:    b
```

## Release 资产

| 文件 | 大小（bytes） | SHA-256 |
| --- | ---: | --- |
| `boot_b_memcomp.img` | 100663296 | `5616F5712955DCA7ED4515D826039FC82E30DB0C58A7A27DCA51C9CF9021740B` |
| `vendor_boot_b_memcomp.img` | 100663296 | `D5224378337A88F5C96EBCE70DA7A18668B3A0EBDC7691AB724D44AB95CB57C1` |
| `Image` | 35248640 | `96E840C0487F21082FF86027B79323B98E0DEA83A4C472E1CEF78BD8DC87B3AA` |
| `memcomp_selftest` | 781544 | `D1AC5B85C37ADDAE4A70D8229B1C03594C3F0E18E9943E17B2FC3A813D6EAAA3` |

`SHA256SUMS.txt` 包含上述文件及完整 zip 包的校验和。

## 已验证内容

- KMI：baseline/candidate 各 8811 个符号，`missing 0 / added 0 / changed 0`
- 6 个 `zs_*` 与 `module_layout` 的 CRC 一致
- KUnit：476 项，437 通过、39 跳过、0 失败
- 真机：正常启动；`compressor=zstd`、`exec_mode=page`；
  zram/zsmalloc 外部模块均未加载；关键系统模块正常
- 真机 selftest：3 通过、5 跳过、0 失败；256 个 memcomp PTE（type 27），
  数据完整性与 refault 通过

## 刷入前必须阅读

1. 仅适用于上述设备、系统版本和 build；不要跨 OTA 使用。
2. 先备份自己的原厂 `boot_b` 与 `vendor_boot_b`，确认 bootloader
   `unlocked: yes`、`current-slot: b`。
3. 如果启用了 KernelSU 模块 `comicfly_zram_lz4kds`，先创建其 `disable` 文件。
4. `boot_b_memcomp.img` 与 `vendor_boot_b_memcomp.img` 是基于原厂镜像修改的
   成品，包含原厂厂商二进制内容；请仅用于对应设备上的个人测试。
5. 若设备无法启动、出现 zram 或 selftest 无 memcomp PTE，立即按
   `docs/HOUJI_INSTALL.md` 回滚原厂镜像。

完整流程见 [`HOUJI_INSTALL.md`](HOUJI_INSTALL.md)，验证记录见
[`VERIFICATION.md`](VERIFICATION.md)。

## 已知限制

本版本只验证了单一设备与单一固件，未验证长时间稳定性、active swap、
writeback/swapoff 路径，也未在小米 14 上做与 zram 的性能对比。
