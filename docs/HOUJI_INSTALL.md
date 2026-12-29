# Xiaomi 14 (houji) 安装、验证与回滚

本文记录最新成品在小米 14（`houji`）上的安装流程，会修改当前槽位的 `boot` 与 `vendor_boot`。仅适用于已经解锁 Bootloader 并备份了原厂镜像的测试设备。

已验证环境：

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
内核版本:    6.1.157-android14-11-g14047afecd8b-ab16012876
已验证槽位:  _b
```

> 不要将此分区镜像直接用于其他机型、其他 KMI、其他 OTA build 或未确认的槽位。固件版本不一致时，请用 Release 中的 `Image` 在你自己的同版本原厂镜像上重打包（见第 3 节）。

## 直接使用 Release 成品（仅限完全同版本固件）

从 [GitHub Releases](https://github.com/devil966/android-gki-github-actions-ci-github-2/releases) 下载：
- `boot_b_memcomp.img`
- `vendor_boot_b_memcomp.img`
- `memcomp_selftest`
- `SHA256SUMS.txt`

下载后用 `SHA256SUMS.txt` 校验文件完整性。仍然建议先按第 1 节备份你自己的原厂 `boot_b` / `vendor_boot_b`；确认固件与槽位完全一致后，跳过第 2–3 节，从第 4 节开始执行。

## 1. 准备原厂镜像

从**同版本**完整固件包中提取 `boot.img` 与 `vendor_boot.img`（槽位分离则提取对应 `_b` 镜像），保存为 `stock/boot_b_stock.img` 与 `stock/vendor_boot_b_stock.img`。系统 OTA 升级后旧镜像一律作废，不可跨版本复用。

## 2. 获取 Candidate Image

Release 已直接附带编译好的 `Image` 文件，直接使用即可。

若要从 Actions 获取特定构建：进入成功的 `memcomp_phase2.yml` 运行页，下载 `memcomp-phase2-artifacts`，取 `candidate/Image` 并核对 `reports/symvers.txt`（应为 8811 符号、`missing 0 / added 0 / changed 0`）。

## 3. 自定义重打包（换压缩器或不同固件）

需要 Python 3 和 `lz4`（Windows 若未安装原生 `lz4`，仓库 `tools/boot_tool.py` 会自动回退到 `wsl.exe -d Ubuntu -- lz4`）。

- `boot_tool.py boot-repack --cmdline` 会**整体替换** boot cmdline，因此一定要带上 `module_blacklist=zram,zsmalloc`。
- 默认推荐压缩器 `lz4kds`；如果想用 `zstd`、`lz4` 或 `lz4kd`，把下面 `--cmdline` 末尾的 `lz4kds` 改成对应名字即可。

```powershell
python tools\boot_tool.py boot-repack `
  --src stock\boot_b_stock.img `
  --kernel Image `
  --cmdline "module_blacklist=zram,zsmalloc memcomp.compressor=lz4kds" `
  --out out\boot_b_memcomp.img

python tools\boot_tool.py vendor-repack `
  --src stock\vendor_boot_b_stock.img `
  --out out\vendor_boot_b_memcomp.img
```

执行字节级校验：

```powershell
python tools\verify_images.py `
  stock\vendor_boot_b_stock.img `
  out\vendor_boot_b_memcomp.img `
  stock\boot_b_stock.img `
  out\boot_b_memcomp.img `
  Image
```

注意：`verify_images.py` 若只按旧 zstd 默认 cmdline 校验压缩器，报 `FAIL cmdline` 可人工核对 header/AVB/非目标 cpio 项均为 PASS 即可；其 header、dtb、bootconfig、AVB region 和非目标 cpio 字节校验必须全部通过。

## 4. 手机端预检

```powershell
adb devices -l
adb shell getprop ro.product.device
adb shell getprop ro.boot.slot_suffix
adb shell getprop sys.boot_completed
adb shell su -c id
```

预期设备为 `houji`、槽位 `_b`、`boot_completed=1`、Root 正常（`uid=0`）。

若手机安装了会主动加载 `zram.ko` 的 KernelSU 模块 `comicfly_zram_lz4kds`，先禁用它：

```powershell
adb shell 'su -c "touch /data/adb/modules/comicfly_zram_lz4kds/disable"'
```

## 5. 刷入

```powershell
adb reboot bootloader
fastboot devices
fastboot getvar current-slot
fastboot getvar unlocked
```

只有看到 `current-slot: b` 和 `unlocked: yes` 才继续：

```powershell
fastboot flash boot_b out\boot_b_memcomp.img
fastboot flash vendor_boot_b out\vendor_boot_b_memcomp.img
fastboot reboot
```

部分 fastboot 版本会先打印 `Fetching super ... FAILED (unknown command)`，实测不影响后续 `Sending` / `Writing`，只需确认目标分区均显示 `OKAY`。

## 6. 启动验收

默认压缩器为 `lz4kds`（自编译压缩器，在 memcomp 内部后端中，不走外部 `.ko` 模块，因此 `dmesg` 的 `memcomp: using ...` 提示与外部模块日志不同）：

```powershell
adb wait-for-device
adb shell 'printf "boot=%s anim=%s kernel=%s\n" "$(getprop sys.boot_completed)" "$(getprop init.svc.bootanim)" "$(uname -r)"'
adb shell 'printf "zram_block=%s zram_mod=%s zsmalloc_mod=%s modules=%s\n" "$(ls /sys/block 2>/dev/null | grep -c "^zram")" "$(grep -c "^zram " /proc/modules)" "$(grep -c "^zsmalloc " /proc/modules)" "$(wc -l < /proc/modules)"'
adb shell su -c cat /sys/kernel/mm/memcomp/compressor
adb shell su -c cat /sys/kernel/mm/memcomp/exec_mode
adb shell su -c cat /proc/sys/net/ipv4/tcp_congestion_control
```

通过标准：
- `boot=1`、`anim=stopped`
- `zram_block=0`、`zram_mod=0`、`zsmalloc_mod=0`（内核内建 `zsmalloc` 和 `node_cache` 属于正常设计）
- `compressor=lz4kds`、`exec_mode=page`、`tcp_congestion_control=bbr`
- 模块加载数量约 499 个（原厂模块完整加载，无 CRC 拒绝）
- Wi-Fi 正常、crash buffer 无异常

## 7. 运行 selftest

不要传入 `--allow-swapoff`、`--swap-device` 或 `--swapon-flags`（默认非破坏性模式）：

```powershell
adb push memcomp_selftest /data/local/tmp/memcomp_selftest
adb shell chmod 755 /data/local/tmp/memcomp_selftest
adb shell su -c "/data/local/tmp/memcomp_selftest"
```

正常输出为 `Totals: pass:3 fail:0 ... skip:5 error:0`，第一项包含：
```text
ok 1 PAGEOUT: 256 memcomp PTEs (type 27), 0 present
```

## 8. 失败与回滚

出现以下任一情况立即回滚：
- 卡在第一屏/米兔 Logo 或开机动画超过 120 秒无法进系统
- 模块大量缺失（`lsmod` 只剩很少模块、Wi-Fi 消失）或反复重启
- `/sys/kernel/mm/memcomp` 不存在
- selftest 出现 `not ok`

能进 ADB 时执行 `adb reboot bootloader`；卡第一屏连不上 USB 时，长按**电源键 + 音量下键 10–15 秒**强制进米兔 FASTBOOT，确认 `current-slot: b` 后刷回原厂镜像：

```powershell
fastboot flash boot_b stock\boot_b_stock.img
fastboot flash vendor_boot_b stock\vendor_boot_b_stock.img
fastboot reboot
```

`boot_b` 单独回滚也可恢复系统启动（因 `boot` cmdline 黑名单解除、`vendor_boot` 内 `zram.ko` 加载链即恢复）；确认原厂正常后再恢复之前禁用的第三方模块。


## 10. 可选：开机自动保持 BBR + fq + MGLRU

内核默认 TCP 拥塞控制已是 `bbr`，但系统启动后 `net.core.default_qdisc` 仍可能保持原厂默认 `pfifo_fast`（BBR 搭配 `fq` 队列调度效果更好），部分系统场景也会重置 MGLRU 开关。

仓库提供已在真机验证的开机脚本 [`tools/95_memcomp_tune.sh`](../tools/95_memcomp_tune.sh)（LF 换行），作用：
- 等待 `sys.boot_completed=1` 后再等 10 秒；
- 设置 TCP 拥塞控制为 `bbr`；
- 设置新网络队列默认 qdisc 为 `fq`（不改动厂商已有的 `mq` 硬件队列实例）；
- 开启 MGLRU（`0x3`）；
- 把结果写入 `/data/local/tmp/memcomp_tune.log` 方便排查。

手动安装（KernelSU 已 Root）：

```powershell
adb push tools/95_memcomp_tune.sh /data/local/tmp/95_memcomp_tune.sh
adb shell 'su -c "cp /data/local/tmp/95_memcomp_tune.sh /data/adb/service.d/95_memcomp_tune.sh && chmod 755 /data/adb/service.d/95_memcomp_tune.sh && rm /data/local/tmp/95_memcomp_tune.sh"'
```

下次开机后验证：

```powershell
adb shell cat /proc/sys/net/ipv4/tcp_congestion_control
adb shell cat /proc/sys/net/core/default_qdisc
adb shell cat /sys/kernel/mm/lru_gen/enabled
```

预期依次输出 `bbr`、`fq`、`0x0003`。删除该文件即可恢复系统默认。

## 9. 后续 OTA

本方案绑定 KMI、build `16012876` 与原厂 `boot` / `vendor_boot`。系统 OTA 后严禁继续使用旧镜像，必须从新固件重新提取原厂镜像、核对 KMI 并重新重打包。