# 兼容性

## 已验证的机型与系统

| 机型 | 代号 | SoC / WiFi | 系统版本 | 驱动 | 驱动 sha256 | 状态 |
|---|---|---|---|---|---|---|
| Redmi K60 Ultra（23078RKD5C） | `corot` | MT6985 / MT6639 | HyperOS 3.0.305.0.WMLCNXM（Android 16 / API 36，构建 BP2A.250605.031.A3，安全补丁 2026-09-01） | `wlan_drv_gen4m_6985_6639.ko`（9,392,496 B） | `12257df33addbd45e4112426e71ea872783014eed8bf02a79dcbd8cb8dabcddb` | ✅ 已验证（2026-12-02） |
| Redmi K60 Ultra（23078RKD5C） | `corot` | MT6985 / MT6639 | HyperOS 4.0.3.0.XMLCNXM（Android 17 / API 37，构建 CP2A.260605.016，安全补丁 2026-11-01） | `wlan_drv_gen4m_6985_6639.ko`（9,392,480 B） | `8c0725d664c13dd509a483b7daaceee18a4144fe7cc0d7890bfb727099006ea8` | ✅ 已验证（2026-12-17） |

> **已验证**指：启动日志出现 `mount=ok` 与 `mounted_ctx=…13000014`、`lsmod` 有该驱动、iPhone 连上显示普通 Wi-Fi 图标。
> OS4.0.3.0 驱动除 sha256/体积变化外，rlmGenerateMiOuiIE 符号地址（0x1a7eac，172 B）与整个函数字节均与 OS3 版本逐字节一致，
> 补丁点上下文校验通过；已实测 mount=ok、lsmod 加载成功、WiFi 正常连接。已打补丁驱动 sha256：dad2dff39af42c749cd963afe5c2b7cf66d9b956efa4cacd7a576ab0be95f805。
> 新增机型请追加一行，并写清验证日期与验证项，不要只写机型名。

## 判断自己的设备是否适用

三条命令，全部对上才适用：

```sh
# 1. 机型与驱动代号
adb shell 'getprop ro.product.device; getprop ro.board.platform; getprop ro.vendor.wlan.gen; \
  getprop ro.mi.os.version.incremental'
# 期望: corot / mt6985 / gen4m_6985_6639 / OS3.0.305.0.WMLCNXM 或 OS4.0.3.0.XMLCNXM

# 2. 驱动指纹
adb shell 'sha256sum /vendor/lib/modules/wlan_drv_$(getprop ro.vendor.wlan.gen).ko'
# 期望（已支持）: OS3.0 = 12257df3…abcddb / OS4.0.3.0 = 8c0725d6…99006ea8

# 3. patch 点原字节
adb shell 'dd if=/vendor/lib/modules/wlan_drv_$(getprop ro.vendor.wlan.gen).ko bs=1 \
  skip=$((0xe2000+0x1a7ecc)) count=16 2>/dev/null | od -An -tx1 | tr -d " \n"'
# 期望: 887f9452e802a0720868683868020034
```

第 3 条是关键：模块开机时校验的是这 16 字节上下文，而不是整文件哈希。
OS4.0.3.0.XMLCNXM 的驱动 sha256 虽与 OS3 不同，但已确认 rlmGenerateMiOuiIE 整函数字节一致且上下文匹配，并完成真机验证；
**其他未列出的 ROM 版本**若只是上下文相同，仍不建议直接套用，需先核对函数与偏移。

## 不适用的情形

| 情形 | 结果 |
|---|---|
| 同机型、不同 ROM 版本 | 驱动文件可能被替换。模块的字节校验失败会中止挂载，回到原厂行为（热点又被识别成个人热点），需要重新核对偏移 |
| 不同机型（哪怕同为 MTK） | 偏移、符号地址、模块名全部不同，必须重新定位。逻辑可复用，常量不可复用 |
| 驱动已经加载后才装模块 | 当次启动无效，必须重启 |

## 移植到新机型要改的三处常量

`module/post-fs-data.sh` 里写死了三处，缺一不可：

| 位置 | 当前值 | 说明 |
|---|---|---|
| `grep -c '^wlan_drv_gen4m_6985_6639'` | 驱动模块名 | 用来判断驱动是否已加载 |
| `OFF=$((0xe2000+0x1a7ed8))` | `.text` 段偏移 + 符号偏移 | 用 `readelf -SW` 取段 `sh_offset`，用 `readelf -sW` 取符号地址 |
| `ORIG_CTX` / `PATCH_CTX` 两个 16 字节常量 | 上下文校验值 | 取决于目标函数里的指令，别照抄 |

目标路径不用改——它由 `ro.vendor.wlan.gen` 拼出来：

```sh
TGT=/vendor/lib/modules/wlan_drv_${GEN}.ko
```