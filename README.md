# iOS 把热点识别为「个人热点」— 定位与驱动级修复

红米 K60 Ultra（corot / MT6985 / MT6639）开热点后，iPhone / Mac 把该热点判定为「个人热点」。
根因是 MTK WiFi 驱动在组装 beacon 时硬编码写入 Apple 私有 vendor IE，本仓库记录完整定位过程与修复方案。

## 文档

| 文档 | 内容 |
|---|---|
| [docs/CASE-K60U-HOTSPOT-APPLE-IE.md](docs/CASE-K60U-HOTSPOT-APPLE-IE.md) | 案例：现象、根因、修复方案、验证、边界 |
| [docs/EXPERIENCE-FIRMWARE-DEBUG.md](docs/EXPERIENCE-FIRMWARE-DEBUG.md) | 方法：固件级排查的通用经验与反模式 |
| [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) | 兼容性：已验证机型/系统/驱动，与自检命令 |

## 结论速览

- **判定依据**：beacon / probe response 里的 Apple IE `DD 0A 00 17 F2 06 01 01 03 01 00 00`（OUI `00:17:F2`，type `06`）。普通路由器发的 WPS IE（`00:50:F2` / `04`）不影响判定，所以判据要精确到 OUI + type。
- **根因**：驱动 `rlmGenerateMiOuiIE()` 用 `mov/movk` 立即数拼出该 IE 写进缓冲区，受 `ucMiSapOui`（adapter + `0x17A3FC`）控制。按字节搜索搜不到。
- **修法**：把文件偏移 `0xe2000 + 0x1a7ed8` 处的 `cbz` 改成无条件 `b`（4 字节），在驱动加载前 bind mount 生效。
- **关键坑**：`mount --bind` 继承源文件的 SELinux 标签，必须 `chcon u:object_r:vendor_file:s0`，否则 `vendor_init` 的 `insmod` 失败、WiFi 全挂。

## 适用机型与系统

| 机型 | 系统版本 | 状态 |
|---|---|---|
| Redmi K60 Ultra（corot / MT6985） | HyperOS 3.0.305.0.WMLCNXM（Android 16） | ✅ 已验证 |
| Redmi K60 Ultra（corot / MT6985） | HyperOS 4.0.3.0.XMLCNXM（Android 17） | ✅ 已验证 |

其他机型/系统版本请先按 [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) 里的三条命令自检。

## 仓库结构

```
docs/     案例文档、方法文档、兼容性表
module/   KernelSU 模块（精简版，不含驱动二进制）
tools/    mkpatch.py：用自己的 stock.ko 生成 patch 后的 .ko
```

## 同时启用网络共享硬件加速

澎湃 OS 的 `WifiFeatureControl` 在热点启动时会读取 `cloud_wcn_feature_enable_list`，只有包含 `TetherOffLoad` 才保持硬件 offload 开启，否则会把 `tether_offload_disabled` 强制写回 `1`。
模块的 `service.sh` 开机时会幂等地把 `TetherOffLoad` 加入该名单（保留原有项），并把 `tether_offload_disabled` 设为 `0`；热点重启后 `tethering` 会启动 `tetheroffloadservice`（HIDL 1.1）。

验证命令：

```sh
adb shell 'dumpsys tethering | sed -n "/Hardware offload:/,/BPF offload:/p"'
# 期望看到: Offload HALs started / Offload Control HAL version: HIDL 1.1 / ForwardedStats 有计数
```

## 快速开始

```sh
# 0. 先确认机型 / 系统 / 驱动是否适用（三条命令见 docs/COMPATIBILITY.md）

# 1. 打包模块 —— module.prop 必须在 zip 根，所以要进目录再打
cd module && zip -r ../wlan_noapple.zip * && cd ..
# 没有 zip 的话：
# python3 -c "import shutil; shutil.make_archive('wlan_noapple','zip','module')"   # 产物落在当前目录

# 2. 安装：KernelSU → 模块 → 从本地安装 → 选 wlan_noapple.zip → 重启

# 3. 验证（需要 root）
adb shell 'su -c "tail -20 /data/adb/wlan_noapple.log"'
```

## 工具

`tools/mkpatch.py` 用你设备上的 `stock.ko` 生成 patch 后的驱动，会先断言原字节是 `68 02 00 34`：

```sh
adb pull /vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko stock.ko
python3 tools/mkpatch.py stock.ko patched.ko
```

精简模块**不需要**这个文件（它开机时自己生成）；它用于离线核对，或你自己维护「自带二进制」的版本。

## 免责

- 仓库**不包含**任何厂商二进制（`.ko` 属厂商版权），patch 必须用你自己设备上的驱动生成。
- 已验证于 `corot` + HyperOS 3.0.305.0.WMLCNXM + `wlan_drv_gen4m_6985_6639.ko`（stock sha256 `12257df3…abcddb`），以及 HyperOS 4.0.3.0.XMLCNXM（stock sha256 `8c0725d6…99006ea8`）。其他 ROM 版本或换机型需重新核对偏移。
- 修改系统分区需要在驱动加载前替换文件，属于 root 级操作。模块内每一步都有校验，失败会放弃挂载并回到原厂行为，但仅用于你本人拥有的设备；仍请自行承担风险。
- `service.sh` 会在开完机后把 `hotspot_vendor_specific` 改回 `dd0411223301`——即**主动覆盖**你在 HyperOS「设备标识」里的选择，这是有意为之。

## 许可

文档与脚本以 [MIT](LICENSE) 发布。