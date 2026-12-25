# Xiaomi 14 (houji) 安装、验证与回滚

本文记录 memcomp Phase 2 在小米 14（`houji`）上的实际安装流程。该流程会同时
修改当前槽的 `boot` 与 `vendor_boot`，仅适用于已经解锁并备份原厂镜像的测试
设备。

已验证环境：

```text
设备:        Xiaomi 14 / houji
系统:        Android 14 / OS4.0.2.0.XNCCN
内核 build:  16012876
KMI:         android14-11
内核版本:    6.1.157-android14-11-g14047afecd8b-ab16012876
槽位:        _b
```

不要将此流程用于其他机型、KMI、OTA build 或未确认的槽位。

## 直接使用 Release 成品（仅限同版本固件）

[GitHub Releases](https://github.com/devil966/android-gki-github-actions-ci-github-2/releases)
提供本次真机验证对应的成品资产：

- `boot_b_memcomp.img`
- `vendor_boot_b_memcomp.img`
- `Image`
- `memcomp_selftest`
- `SHA256SUMS.txt`
- `houji-memcomp-v0.1.0-preview.1.zip`

只有系统为 `OS4.0.2.0.XNCCN`、build 为 `16012876`、当前槽为 `b` 时才能
直接使用这两个分区镜像。下载后先核对 `SHA256SUMS.txt`。仍需先按第 1 节备份
自己的原厂 `boot_b` / `vendor_boot_b`，然后跳过第 2–3 节，直接从第 4 节
开始。

固件版本不一致时不要使用 Release 里的分区镜像，应按第 1–3 节从自己的原厂
镜像重新生成。

## 1. 准备原厂镜像

从**同版本**完整固件中提取以下两个文件，并保留只读备份：

- `boot_b_stock.img`
- `vendor_boot_b_stock.img`

这些原厂备份包含厂商二进制和签名信息，不应上传到公开仓库。Release 中的
boot/vendor_boot 也是基于同版本原厂镜像修改得到的，只应配合对应固件用于个人
测试。本文后续命令假设原厂备份位于 `stock/` 目录。

同时在手机上保留可以恢复原厂状态的完整系统备份，并确认 bootloader 已解锁。
不要依据 `ro.boot.verifiedbootstate` 判断解锁状态，部分模块会伪造该属性；应以
fastboot 返回的 `unlocked: yes` 为准。

## 2. 获取 Candidate Image

从成功的 Actions 运行中下载 `memcomp-phase2-artifacts`，需要的是：

```text
candidate/Image
reports/symvers.txt
```

例如：

```powershell
gh run download 51748746212 `
  --repo devil966/android-gki-github-actions-ci-github-2 `
  --name memcomp-phase2-artifacts `
  --dir artifacts
```

先核对 `reports/symvers.txt`：应显示 baseline/candidate 各 8811 个符号，
`missing 0 / added 0 / changed 0`，且 `zs_*` 与 `module_layout` 均为
`EXPECTED_OK`。

## 3. 重打包镜像

需要 Python 3 和 `lz4`。Windows 下若 PATH 中没有 `lz4`，`boot_tool.py` 会
回退到 `wsl.exe -d Ubuntu -- lz4`。

```powershell
python tools\boot_tool.py boot-repack `
  --src stock\boot_b_stock.img `
  --kernel artifacts\candidate\Image `
  --cmdline "module_blacklist=zram,zsmalloc" `
  --out out\boot_b_memcomp.img

python tools\boot_tool.py vendor-repack `
  --src stock\vendor_boot_b_stock.img `
  --out out\vendor_boot_b_memcomp.img
```

`vendor-repack` 会从 vendor ramdisk 删除 `zram.ko` 与 `zsmalloc.ko`，并同步
重写 `modules.load`、`modules.load.recovery` 和 `modules.dep`。`boot-repack`
会在 boot header 中写入 `module_blacklist=zram,zsmalloc`，用于阻断
`system_dlkm` 中的同名外部模块以及 KernelSU 模块的再次加载。

执行字节级校验：

```powershell
python tools\verify_images.py `
  stock\vendor_boot_b_stock.img `
  out\vendor_boot_b_memcomp.img `
  stock\boot_b_stock.img `
  out\boot_b_memcomp.img `
  artifacts\candidate\Image

python tools\extract_ikconfig.py artifacts\candidate\Image
```

`verify_images.py` 必须输出：

```text
PASS: headers/dtb/bootconfig/AVB region/non-target cpio entries/boot tail byte-identical
```

配置必须包含：

```text
CONFIG_MODVERSIONS=y
CONFIG_MODULE_SIG=y
# CONFIG_MODULE_SIG_PROTECT is not set
CONFIG_MEMCOMP=y
CONFIG_MEMCOMP_DEFAULT_COMPRESSOR="zstd"
CONFIG_ZSMALLOC=y
# CONFIG_ZRAM is not set
# CONFIG_ZSWAP is not set
CONFIG_CRYPTO_ZSTD=y
```

## 4. 手机端预检

确认设备、槽位、原厂系统和 root：

```powershell
adb devices -l
adb shell getprop ro.product.device
adb shell getprop ro.boot.slot_suffix
adb shell getprop sys.boot_completed
adb shell uname -r
adb shell su -c id
```

预期分别为 `houji`、`_b`、`1`、`6.1.157-android14-11-g14047afecd8b-ab16012876`
和 `uid=0(root)`。

若存在 KernelSU 模块 `comicfly_zram_lz4kds`，它会主动 `insmod zram.ko`，与
memcomp 方案冲突。在刷机前临时禁用它：

```powershell
adb shell 'su -c "touch /data/adb/modules/comicfly_zram_lz4kds/disable"'
adb shell 'su -c "test -e /data/adb/modules/comicfly_zram_lz4kds/disable && echo disabled"'
```

## 5. 刷入

进入 fastboot 后先检查槽位和解锁状态：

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

部分 fastboot 版本会先打印
`Fetching super ... FAILED (unknown command)`；本次实测该提示不影响后续
`Sending` / `Writing`。仍必须确认两个目标分区均显示 `OKAY`，不能忽略写入失败。

## 6. 启动验收

等待设备完成启动，检查：

```powershell
adb wait-for-device
adb shell 'printf "boot=%s anim=%s kernel=%s\n" "$(getprop sys.boot_completed)" "$(getprop init.svc.bootanim)" "$(uname -r)"'
adb shell 'printf "zram_block=%s zram_mod=%s zsmalloc_mod=%s node_cache=%s modules=%s\n" "$(ls /sys/block 2>/dev/null | grep -c "^zram")" "$(grep -c "^zram " /proc/modules)" "$(grep -c "^zsmalloc " /proc/modules)" "$(grep -c "^node_cache " /proc/modules)" "$(wc -l < /proc/modules)"'
adb shell su -c cat /sys/kernel/mm/memcomp/compressor
adb shell su -c cat /sys/kernel/mm/memcomp/exec_mode
adb shell su -c cat /proc/swaps
adb shell su -c "dmesg" | findstr /C:"memcomp: using zstd"
```

通过标准：

- `boot=1`、`anim=stopped`
- `zram_block=0`、`zram_mod=0`、`zsmalloc_mod=0`、`node_cache=1`
- `/sys/kernel/mm/memcomp` 存在，`compressor=zstd`、`exec_mode=page`
- dmesg 存在 `memcomp: using zstd`
- `rfkill`、`cfg80211`、`mac80211`、`bluetooth` 已加载
- crash buffer 为空，`cnd` 与 `system_server` 正常运行

## 7. 运行 selftest

`memcomp_selftest` 需要从应用补丁后的
`common/tools/testing/selftests/vm/memcomp.c` 编译，并生成 AArch64 可执行
文件。不要传入 `--allow-swapoff`、`--swap-device` 或 `--swapon-flags`。

```powershell
adb push memcomp_selftest /data/local/tmp/memcomp_selftest
adb shell chmod 755 /data/local/tmp/memcomp_selftest
adb shell su -c "/data/local/tmp/memcomp_selftest"
```

本次实测输出应为 8 项中 `3 pass / 5 skip / 0 fail`，并且第一项包含：

```text
ok 1 PAGEOUT: 256 memcomp PTEs (type 27), 0 present
```

5 个跳过项分别是无 active swap 时的 swap-cache/swapoff 测试，以及需要显式授权
的 swapoff 测试。若第一项没有观测到 memcomp PTE，不能判定成功。

## 8. 失败与回滚

出现以下任一情况，立即回滚：

- 120 秒内无法进入系统，或卡在开机动画
- 自动重启、boot ID 改变、kernel panic 或系统服务循环崩溃
- `/sys/kernel/mm/memcomp` 不存在
- `zram0` 或 `zram.ko` / `zsmalloc.ko` 被重新加载
- selftest 出现 `not ok`，或完全没有 memcomp PTE

能进 ADB 时执行 `adb reboot bootloader`；不能进系统时，关机后按音量下 + 电源
进入 fastboot。确认 `current-slot: b` 后刷回原厂镜像：

```powershell
fastboot flash boot_b stock\boot_b_stock.img
fastboot flash vendor_boot_b stock\vendor_boot_b_stock.img
fastboot reboot
```

等待原厂系统正常启动并确认 zram、swap 和系统模块恢复后，再恢复被临时禁用的
KernelSU 模块：

```powershell
adb shell 'su -c "rm -f /data/adb/modules/comicfly_zram_lz4kds/disable"'
adb reboot
```

不要在未确认原厂系统启动成功前删除 `disable` 文件。

## 9. 后续 OTA

该方案绑定了 KMI、构建号和原厂 `boot`/`vendor_boot`。系统 OTA 后不要继续
复用旧镜像；必须从新固件重新提取原厂镜像、核对新 KMI 并重新构建补丁。
