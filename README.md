# Xiaomi 14 (houji) GKI 2.0 Stage 1 Kernel CI

用于在 GitHub Actions 上编译 `android14-6.1` / `android14-11` 的 Xiaomi 14
Stage 1 内核。产物只替换 `boot` 分区里的 kernel，不触碰 `init_boot`、
`vendor_boot`、`vendor_dlkm`。

## 上游版本说明

已在 2026-12-14 核实当前上游状态：

- KernelSU-Next 当前 `dev` 已改为独立 SUSFS LKM，不再提供内建
  `CONFIG_KSU_SUSFS*`。当前分支的 `kernel/setup.sh` 与其源码内建 SUSFS
  不是同一条路线。
- SUSFS 已从 GitHub 迁至 `https://gitlab.com/simonpunk/susfs4ksu`，当前
  `gki-android14-6.1` 分支为 v2.4.0；其 `10_enable_susfs_for_ksu.patch`
  对 KernelSU-Next `dev`/v3.4.2 存在多处冲突，只对 `tiann/KernelSU` 验证。
- 因此本仓库固定到仍被官方仓库保留、且确实内建 `CONFIG_KSU_SUSFS` 的最后
  一组兼容快照：
  - KernelSU-Next：`3438d6aa431f96a23f9e625bec3d53ce1fb14161`
    （原 `dev-susfs`，`v3.3.0-52-g3438d6aa`）
  - SUSFS：`5727f79e3a7175cfb0e1a754fc2ed78eaf866237`（v2.3.0）
- 该 KernelSU-Next 提交的官方集成入口是 `kernel/setup.sh`。它会自行
  `clone/pull` 并跟随远端分支，因此本仓库固定该提交后，等价执行其
  `drivers/kernelsu` symlink、`drivers/Makefile` 和 `drivers/Kconfig`
  三步，避免构建时版本漂移。
- SUSFS v2.3.0 的公共内核补丁对 AOSP r29 的 `fs/namespace.c` 只有一处
  include 上下文差异：r29 多了 `<trace/hooks/blk.h>`。`apply_patches.sh`
  会校验上游补丁 SHA-256，并只修正这一处上下文后执行 `git apply --check`；
  任何冲突或 `*.rej` 都会直接失败。
- Baseband-guard 固定到 `48d9fdea643bcb41d204541400e9d8656b97a54f`，
  从 `common/` 运行官方 `setup.sh`。

## 构建锚点

- 官方 manifest：`common-android14-6.1-2025-12`
- Release tag：`android14-6.1-2025-12_r29`
- Kernel build ID：`16012876`
- Common commit：`14047afecd8bfcb7685edf2d88bb65bbffa31f25`
- 目标 KMI：`android14-11`
- 嵌入版本：`6.1.157-android14-11-g14047afecd8b-ab16012876`

Workflow 会先查询 AOSP 官方 release JSON 并断言上述映射，再执行 `repo`
同步并检出精确 common commit。

## 触发方式

在 GitHub Actions 页面手动运行 `Build Xiaomi 14 GKI 2.0 Stage 1`，或：

```bash
gh workflow run build_kernel.yml
```

Workflow 首步会清理 dotnet、GHC、Android SDK、Boost、Swift、
CodeQL 等 Runner 缓存，并确认根分区剩余空间不少于 30 GiB；内存小于 32 GiB
且 Swap 不足 8 GiB 时创建 `/swapfile-gki` 补齐到 8 GiB。

Kleaf 构建命令为：

```bash
BUILD_NUMBER=16012876 tools/bazel run \
  --config=fast --lto=thin \
  --config=stamp --nokleaf_localversion \
  //common:kernel_aarch64_dist -- --destdir=out/dist
```

`--config=stamp --nokleaf_localversion` 用于真正调用清理后的
`common/scripts/setlocalversion`；仅靠 `--config=fast` 会得到
`-maybe-dirty` 并丢失标准 `-g<commit>-ab<build>` 版本后缀。

## 配置与 KMI 处理

- `configure_kconfig.sh` 在临时输出目录生成配置、修改选项、执行
  `olddefconfig` 和 `savedefconfig`，再把 canonical defconfig 写回
  `common/arch/arm64/configs/gki_defconfig`，因此保留 Kleaf 的严格
  `check_defconfig`。配置阶段固定使用仓库内 AOSP Clang（`LLVM=1`），
  避免宿主 GCC 误判 `ARM64_MTE` 并丢失 `CONFIG_KASAN_HW_TAGS`。
- 配置阶段安装 `dwarves` 提供 `pahole`，并显式保留
  `CONFIG_DEBUG_INFO_BTF_MODULES=y` 与
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`。后者是原厂和 AOSP `gki_defconfig`
  中允许 vendor 模块 BTF 与自编译 vmlinux 不一致的关键保护；脚本和最终
  Image 校验都会强制检查，避免 `savedefconfig` 静默丢弃后导致 vendor
  模块加载失败、卡在第一屏。
- `CONFIG_MODULE_SIG_PROTECT` 必须关闭。它开启时，内核只信任本次构建密钥签名的
  GKI 模块；原厂 `/system_dlkm` 模块由出厂密钥签名，会因“受保护导出符号”检查被
  拒绝加载（`rfkill.ko: -EACCES`），进而导致 `cfg80211`、`btpower` 缺符号、
  `cnd` 崩溃循环并卡在开机。关闭它不会修改任何 ABI 符号表，只是不再执行这项
  跨构建的签名信任检查；脚本和最终 Image 校验都会断言其未被开启。
- `CONFIG_BBG=y` 是 BBG Kconfig 的默认值，`CONFIG_DEFAULT_TCP_CONG="bbr"`
  是由 `CONFIG_DEFAULT_BBR=y` 派生的无 prompt 项；二者不会留在 canonical
  defconfig 里，但会在最终 Image 的 `extract-ikconfig` 中强制核验。
- BBR 依赖 `CONFIG_TCP_CONG_ADVANCED=y`，脚本会一并开启并保留
  `CONFIG_TCP_CONG_CUBIC=y`；同时关闭 `TCP_CONG_ADVANCED` 默认带入但不属于
  本方案的 BIC、Westwood、H-TCP，避免生成 GKI `module_outs` 之外的模块。
- Android 14 / 6.1.157 没有 `CONFIG_NETFILTER_XT_TARGET_TTL`。IPv4 TTL 与
  IPv6 HL 合并为 `CONFIG_NETFILTER_XT_TARGET_HL=y`，脚本和最终校验均以此为准。
- 保留 Kleaf 默认的 `TRIM_NONLISTED_KMI`、`CONFIG_TRIM_UNUSED_KSYMS=y` 和
  `CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"`，不传 `--notrim`
  或 `--nokmi_symbol_list_strict_mode`。脚本会在修改前后校验全部
  `android/abi_gki_aarch64*` 的 SHA-256。
- SUSFS README 建议在 GKI 上删除 `abi_gki_protected_exports_*` 以兼容部分
  Wi-Fi 模块；本仓库按“保留 KMI 保护”的要求不删除这些文件。若设备实测出现
  vendor 模块兼容问题，应单独评估，不应静默关闭保护。

## 产物

Action 固定输出 3 个 Artifact：

1. `AnyKernel3-houji-6.1.157-stage1.zip`
   - `do.devicecheck=0`、`IS_SLOT_DEVICE=1`、`BLOCK=boot`（由 AnyKernel3 定位当前槽的 boot）
   - `split_boot` + `flash_boot`，保留原 ramdisk
   - `NO_MAGISK_CHECK=1`，不自动 patch Magisk/内核
   - `PATCH_VBMETA_FLAG=0`，保留原始 AVB flag
   - `do.modules=0`，zip 内没有 `modules/`、`ramdisk/`、`vendor_boot`、
     `vendor_dlkm`、`init_boot` 或 `dtb`
2. `Image-houji-6.1.157-stage1`：原始未打包 `Image`
3. `build-info-houji-6.1.157-stage1`：版本、上游 commit、ABI 哈希、配置核验
   结果和产物 SHA-256

本地基于原厂 `boot.img` 重打包示例（在已安装 `magiskboot` 的目录中执行）：

```bash
magiskboot unpack boot.img
cp Image kernel
magiskboot repack boot.img boot-new.img
```

仅刷入 `boot` 槽位；不要刷 `init_boot`、`vendor_boot` 或 `vendor_dlkm`。
设备需自行确认 bootloader 解锁和 AVB 处理策略；任何云端编译都不等于真机启动验证。
