# 红米 K60 Ultra 热点被 iOS 判为「个人热点」

> 状态：**已修复并验证 OS4**（OS3 2026-12-02，OS4 2026-12-17）
> 设备：Redmi K60 Ultra（corot / MT6985 / MT6639），HyperOS 3.0.305.0.WMLCNXM / Android 16 与 HyperOS 4.0.3.0.XMLCNXM / Android 17，KernelSU
> 适用驱动：`wlan_drv_gen4m_6985_6639.ko`
> - OS3.0.305.0：stock sha256 `12257df33addbd45e4112426e71ea872783014eed8bf02a79dcbd8cb8dabcddb`
> - OS4.0.3.0：stock sha256 `8c0725d664c13dd509a483b7daaceee18a4144fe7cc0d7890bfb727099006ea8`（符号地址与函数字节同 OS3，上下文一致，已验证）

## TL;DR

- **现象**：开热点后 iPhone / Mac 显示「个人热点」图标（两个圆环），而不是普通 Wi-Fi 扇标。
- **根因**：MTK WiFi 驱动在组装 beacon 时硬编码写入 Apple 私有 vendor IE（OUI `00:17:F2`，type `06`），
  与配置、hostapd 无关。
- **修法**：把驱动里 `rlmGenerateMiOuiIE` 的生成分支跳过（4 字节 patch），开机 bind mount 生效。
- **关键坑**：`mount --bind` 继承源文件 SELinux 标签，必须 `chcon u:object_r:vendor_file:s0`，
  否则 `vendor_init` 读不了 → `insmod` 失败 → **整个 WiFi 挂掉**。
- **失效条件**：换 ROM 版本（驱动变）、换机型、或 `hotspot_vendor_specific` 被写回 Apple IE。

---

## 1. 问题与判定依据

开热点后 iPhone 把该热点识别为「个人热点」。判定依据是 beacon / probe response 里携带的 Apple 私有 IE：

```
DD 0A 00 17 F2 06 01 01 03 01 00 00
```

| 字节 | 含义 |
|---|---|
| `DD` | Element ID：vendor specific |
| `0A` | 长度 10 字节（不含 ID 与长度本身） |
| `00 17 F2` | OUI，Apple 私有 |
| `06` | Type，Apple 私有类型号（个人热点标识就在这一位） |
| `01 01 03 01 00 00` | 私有数据 |

需要强调两点，否则很容易找错方向：

1. **判定只认这一个 OUI + type**。普通路由器并不「不发 IE」——WPS 就是 vendor IE（OUI `00:50:F2`，
   type `04`），周边 AP 普遍携带；iOS 对此完全不关心。所以正确判据是「有没有 `00:17:F2`/`06`」，
   而不是「有没有 vendor IE」。
2. **同一个 beacon 里可能有多个 vendor IE，来源不同**。本案就同时存在：驱动写的 Apple IE，
   和 hostapd 从小米设置项写进来的小米 IE（`dd0411223301`）。两者必须分开排查。

## 2. 根因

### 2.1 两条可能的来源

| 来源 | 机制 | 本案是否产生 Apple IE |
|---|---|---|
| framework / hostapd | `setHostapdVendorIeInfoByAIdl()` 按 `Settings.System: hotspot_vendor_specific` 生成 `vendor_elements` 写进 `hostapd_ap0.conf` | **否**，它写的是小米 IE |
| 驱动 | `rlmGenerateMiOuiIE()` 组装 beacon 时直接拼进缓冲区 | **是** |

判定实验很简单：把 `hostapd_ap0.conf` 里的 `vendor_elements` 清空后，IE **仍然存在** ——
说明这一层没有输入、输出还在，生成点在驱动。

### 2.2 驱动侧的写入点

`/vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko`（9.4 MB）：

```
rlmGenerateMiOuiIE        0x1a7eac   大小 172
rlmCalculateMiOuiIELen    0x1a798c   大小 16
rlmGenerateMTKOuiIE       0x1a7b54
```

关键片段（`llvm-objdump -d`）：

```asm
1a7ecc: mov  w8, #0xa3fc
1a7ed0: movk w8, #0x17, lsl #16    // w8 = 0x17A3FC
1a7ed4: ldrb w8, [x0, x8]          // 读 ucMiSapOui
1a7ed8: cbz  w8, 0x1a7f24          // 为 0 → 直接返回，不生成 IE
1a7edc: cmp  w8, #0x1
1a7ee0: b.ne 0x1a7f24
1a7efc: mov  x8, #0xadd            // ┐
1a7f04: movk x8, #0x1700, lsl #16  // ├ 拼出 Apple IE 前 8 字节
1a7f08: movk x8, #0x6f2,  lsl #32  // │
1a7f0c: movk x8, #0x101,  lsl #48  // ┘
1a7f10: str  w9, [x20, #0x8]
1a7f14: str  x8, [x20]             // 写入缓冲区
```

**IE 是用立即数指令拼的，所以按字节搜 `DD 0A 00 17 F2 06` 永远搜不到** —— 这是最初长期找不到的直接原因。

### 2.3 一处需要澄清的判断

排查初期曾判断「framework 那套逻辑完全没运行」。这个结论是错的：
`hostapd_ap0.conf` 里存在 `vendor_elements=dd0411223301`，而这段只可能由那段 Java 写出，
说明它跑过，只是写的是小米 IE，不是 Apple IE。

### 2.4 为什么 `ucMiSapOui` 一直是 1

framework 侧本应在下发热点 vendor IE 配置时把它清零。`setMtkHotspotOuiInfo()` 是在
`setHostapdVendorIeInfoByAIdl()` 里被调用的，也就是每次设置热点 vendor IE 时一起执行，
但代码里有个前置判断：

```java
setMtkHotspotOuiInfo(boolean enabled) {
    if (!mWifiManager.isWifiApEnabled()) return;   // 热点还没开，直接返回
    AmlMiuiWifiHalHandler.getInstance()
        .doHostapdCommand("SET_CFG MiSapOui " + (enabled ? 1 : 0));
}
```

而这段逻辑是在开启热点的流程里被调用的，此刻 `isWifiApEnabled()` 仍为 false，
于是直接 return，`ucMiSapOui` 保持驱动初始化值 1 —— 这就是「Java 跑过、写了小米 IE，
但 Apple IE 依然存在」的原因（推断，与观察一致，未抓过该字段的运行时值佐证）。

## 3. 修复方案

### 3.1 原理

驱动已加载后无法替换，所以在**驱动加载之前**把文件换掉：

1. 把 `rlmGenerateMiOuiIE` 里的 `cbz w8, ...`（为 0 才跳过）改成无条件 `b` 跳过 → 永不生成 Apple IE；
2. `mount --bind` 一份改好的 `.ko` 到原路径；
3. 前提是标签正确，否则 init 的 `insmod` 会因读不到文件而失败。

只需 4 字节，且**不要动 `rlmCalculateMiOuiIELen`** —— 它无条件返回 10 是预留空间，
改成 0 会让别处的偏移计算错位，实测导致 WiFi 子系统完全不可用。

### 3.2 生成 patch 后的 .ko

仓库不附带驱动二进制（厂商版权），用你自己的 `.ko` 现场生成：

```sh
python3 tools/mkpatch.py /path/to/wlan_drv_gen4m_6985_6639.ko out.ko
# 偏移：文件 0xe2000（.text 段起始）+ 0x1a7ed8（段内偏移）
# 原字节 68 02 00 34 → 13 00 00 14
```

脚本会先断言原字节是 `68 02 00 34` 才写，改完与源文件只差 3 个字节。

### 3.3 KernelSU 模块

`module/` 下是精简模块（四个脚本，不含驱动二进制）：每次开机从 vendor 原文件克隆、打补丁、再挂回去，
每一步都校验，任何一步不满足就放弃挂载（最坏回到原厂行为）。

```sh
post-fs-data.sh（驱动尚未加载时执行）：
  ① 读 0xe2000+0x1a7ecc 处 16 字节上下文，必须与预期一致   ← 不是就退出
  ② cp 到 work.ko.tmp
  ③ 再核对一次（防拷贝异常）
  ④ dd 写入 13 00 00 14（conv=notrunc）
  ⑤ 核对上下文末尾已变成 13000014，否则退出
  ⑥ chcon u:object_r:vendor_file:s0，并校验标签真的生效
  ⑦ mv 成 work.ko，mount --bind 到 /vendor/lib/modules/wlan_drv_${ro.vendor.wlan.gen}.ko
  ⑧ 从挂载点回读确认 13000014

service.sh：boot 完成后检查 hotspot_vendor_specific，是 null 或 Apple IE 就改回 dd0411223301。
```

### 3.4 安装

```sh
cd module && zip -r ../wlan_noapple.zip * && cd ..
# 没有 zip 的话：
# python3 -c "import shutil; shutil.make_archive('wlan_noapple','zip','module')"
# KernelSU → 模块 → 从本地安装 → 选 wlan_noapple.zip → 重启
```

日志：`/data/adb/wlan_noapple.log`。

## 4. 验证

### 4.1 启动日志（五行判据）

```
=== post-fs-data ... ===
pre_loaded: 0                    ← 此时驱动确实还没加载，时序够用
target_ctx=887f9452…68020034     ← 原厂驱动（16 字节上下文）
patched_ctx=887f9452…13000014    ← 补丁已写入
mount=ok
mounted_ctx=887f9452…13000014    ← 挂载点回读
```

### 4.2 运行时

```sh
lsmod | grep '^wlan_drv'          # 有模块，且加载成功
dd if=/vendor/lib/modules/wlan_drv_$(getprop ro.vendor.wlan.gen).ko \
   bs=1 skip=$((0xe2000+0x1a7ed8)) count=4 | od -An -tx1   # 13 00 00 14
ls -Z /data/adb/modules/wlan_noapple/work.ko                # u:object_r:vendor_file:s0
```

### 4.3 端到端

| 检查 | 期望 |
|---|---|
| `ip link show ap0` | `state UP` |
| `settings get system hotspot_vendor_specific` | `dd0411223301` |
| `hostapd_ap0.conf` 的 `vendor_elements` | 不含 `00:17:F2 06` |
| iPhone 连上 | 普通 Wi-Fi 图标，非双圆环 |

## 5. 边界与维护

1. **换 ROM / OTA**：驱动会变，偏移和原字节都不保证有效。模块会因字节校验失败而放弃挂载，
   结果是回到原厂行为（热点又被识别成个人热点），**不会把 WiFi 弄挂**。此时需要重新确认偏移。
2. **换机型**：常量不可复用（偏移、符号地址、模块名），思路可借鉴。本模块只适用于 `wlan_drv_gen4m_6985_6639.ko`，移植见 [COMPATIBILITY.md](COMPATIBILITY.md)。
3. **`hotspot_vendor_specific` 联动**：在 HyperOS「设备标识」里切档可能写回 Apple IE，
   那 hostapd 会自己把它加回 beacon，与驱动 patch 无关；`service.sh` 会在开机时纠正。
4. **toybox 差异**：脚本依赖 `dd`/`od`/`printf` 的行为，若某版本表现不同会看到 `ABORT: 打补丁失败`，
   此时可改用 `tools/mkpatch.py` 自己生成 patch 后的 `.ko`，把「开机打补丁」换成「直接挂载现成文件」。
5. **回滚**：`rm -rf /data/adb/modules/wlan_noapple` + 重启。

## 6. 未验证事项

写清楚哪些没测，比让人以为全都验证过要好：

- **对其他系统功能的影响**：patch 只让 beacon 里不再生成 Apple IE，未观察到副作用，
  但没跑完整的连接 / 漫游 / 省电回归测试。
- **其他 ROM 版本**：只在 HyperOS 3.0.305.0.WMLCNXM 与 HyperOS 4.0.3.0.XMLCNXM 上验证过。其他版本的驱动是否同样结构、
  偏移是否仍然成立，未测；模块的上下文校验会拦住不匹配的情况。
- **`ucMiSapOui` 的真实初值来源**：2.4 的解释与观察一致，但没有抓取该字段的运行时值来直接证实。
- **小米 IE `dd0411223301` 是否必须**：清空 `vendor_elements` 后 iOS 是否仍显示普通 Wi-Fi，
  未单独验证（当前保留它不影响结果）。

---

## 附录 A：排查过程与 10 个失败方案

| # | 方案 | 结果 | 原因 |
|---|---|---|---|
| 1 | 改 `WifiConfigStoreSoftAp.xml` 的 `VendorElement` | ❌ | 系统开热点时从内存回写覆盖 |
| 2 | hook `SoftApConfiguration.getVendorElements()` | ❌ | 该 getter 从未被调用 |
| 3 | hook `WifiApConfigStore.getApConfiguration()` | ❌ | 类在 service-wifi.jar，注入时未加载 |
| 4 | hook `-$$Nest$fgetmVendorElements` + 构造器 | ❌ | 装载成功但从未触发 |
| 5 | patch hostapd 解析键名 | ❌ | conf 干净了，IE 仍在 |
| 6 | patch hostapd 跳过 vendor_elements memcpy | ❌ | 代码跳过了，IE 仍在 |
| 7 | `settings put system hotspot_vendor_specific 0` | ⚠️ | conf 干净了，IE 仍在（但这是定位驱动的关键一步） |
| 8 | 设 `dd0411223301` | ❌ | 未观察到 observer 触发 |
| 9 | patch 驱动两处（跳过生成 + 长度返回 0） | ❌ | 长度错位 → WiFi/热点完全打不开 |
| 10 | patch 驱动一处 | ❌ | 报「驱动加载失败」，真因是 SELinux 标签（见 [EXPERIENCE-FIRMWARE-DEBUG.md](EXPERIENCE-FIRMWARE-DEBUG.md) 2.5） |

早期还计划过三条「修复路线」（解决签名 / 解决 kCFI / 解决挂载时序），**全部证伪**：
`MODULE_SIG_FORCE` 未开启且 `.ko` 无 `.signature` 节；patch 点不涉及 CFI 函数头与跳表；
`post-fs-data` 确实早于驱动加载。详见 [EXPERIENCE-FIRMWARE-DEBUG.md](EXPERIENCE-FIRMWARE-DEBUG.md)。

## 附录 B：关键文件位置

| 文件 | 路径 |
|---|---|
| 驱动 | `/vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko` |
| 驱动加载 | `/vendor/etc/init/init.wlan_drv.rc`（`on property:vendor.connsys.driver.ready=yes`） |
| Java 逻辑 | `/system_ext/framework/miui-wifi-service.jar` |
| 设置项 | `Settings.System: hotspot_vendor_specific` |
| 热点配置 | `/data/vendor/wifi/hostapd/hostapd_ap0.conf` |
| 热点 XML | `/data/misc/apexdata/com.android.wifi/WifiConfigStoreSoftAp.xml` |

## 附录 C：原始命令清单

```sh
# 1. 段偏移（确认 .text 的 sh_offset）
readelf -SW wlan_drv_gen4m_6985_6639.ko | grep '\.text'

# 2. 符号地址
readelf -sW wlan_drv_gen4m_6985_6639.ko | grep -E 'rlmGenerateMiOuiIE|rlmCalculateMiOuiIELen'

# 3. 反汇编（需要 aarch64 目标）
llvm-objdump -d --start-address=0x1a7eb8 --stop-address=0x1a7f18 wlan_drv_gen4m_6985_6639.ko

# 4. 内核配置（证伪签名 / CFI 假设）
zcat /proc/config.gz | grep -E 'MODULE_SIG|CFI_CLANG'

# 5. 加载测试（错误码定位失败阶段）
insmod /data/local/tmp/patched.ko      # File exists = 二进制本身没问题

# 6. 标签检查（这是本案真正卡住的地方）
#    仅演示：下面 mount 那行真的会挂载，只为观察标签继承，看完立刻 umount
ls -Z /vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko
mount --bind /data/local/tmp/x.ko /vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko
ls -Z /vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko   # 显示的是源文件的标签
umount /vendor/lib/modules/wlan_drv_gen4m_6985_6639.ko
chcon u:object_r:vendor_file:s0 /data/local/tmp/x.ko
```

## 附录 D：时间线

| 时间 | 事件 |
|---|---|
| 22:20 | 开始排查，确认 Mac 判定为个人热点 |
| 23:19 | LSPosed 模块注入成功，但 getter 从未被调用 |
| 00:12 | 发现 IE 不来自 hostapd conf |
| 01:19 | 定位驱动 `rlmGenerateMiOuiIE` |
| 01:24 | 两处 patch → WiFi 挂 |
| 01:27 | 一处 patch → 模块未加载 |
| 01:38 | 证伪签名 / kCFI 假设；`insmod` 返回 `File exists` |
| 01:41 | 定位真因：bind mount 继承 `shell_data_file` 标签 |
| 02:06 | KSU 精简模块跑通，iPhone 显示普通 Wi-Fi |