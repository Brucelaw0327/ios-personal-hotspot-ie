#!/system/bin/sh
# 不携带 .ko：开机从 vendor 原文件克隆一份，打 4 字节补丁后再挂回去
MODDIR=${0%/*}
LOG=/data/adb/wlan_noapple.log
CTX_OFF=$((0xe2000+0x1a7ecc))
ORIG_CTX=887f9452e802a0720868683868020034
PATCH_CTX=887f9452e802a0720868683813000014

rd() { dd if="$1" bs=1 skip=$2 count=$3 2>/dev/null | od -An -tx1 | tr -d ' \n'; }

# 日志超过 64 KB 就先清空，避免无限增长
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null)" -gt 65536 ] 2>/dev/null; then
  : > "$LOG"
fi

{
  echo "=== post-fs-data $(date) ==="
  PRE=$(lsmod 2>/dev/null | grep -c '^wlan_drv_gen4m_6985_6639' || true)
  echo "pre_loaded: ${PRE:-0}"
  if [ "${PRE:-0}" -gt 0 ]; then
    echo "驱动已加载，本次不改动"
    exit 0
  fi

  GEN=$(getprop ro.vendor.wlan.gen)
  TGT=/vendor/lib/modules/wlan_drv_${GEN}.ko
  WORK=$MODDIR/work.ko
  TMP=$MODDIR/work.ko.tmp
  echo "target=$TGT"

  if [ ! -f "$TGT" ]; then
    echo "ABORT: 目标驱动不存在（ro.vendor.wlan.gen=${GEN}）"
    exit 0
  fi

  # 校验 16 字节上下文：mov w8,#0xa3fc / movk #0x17 / ldrb / cbz
  B=$(rd "$TGT" $CTX_OFF 16)
  echo "target_ctx=$B"
  if [ "$B" != "$ORIG_CTX" ]; then
    echo "ABORT: 目标驱动上下文不匹配（ROM/驱动版本不同），跳过挂载以免弄坏 WiFi"
    exit 0
  fi

  rm -f "$TMP"
  if ! cp "$TGT" "$TMP"; then
    echo "ABORT: 拷贝失败"
    exit 0
  fi
  if [ "$(rd "$TMP" $CTX_OFF 16)" != "$ORIG_CTX" ]; then
    echo "ABORT: 拷贝内容异常"
    rm -f "$TMP"
    exit 0
  fi

  printf '\023\000\000\024' | dd of="$TMP" bs=1 seek=$((0xe2000+0x1a7ed8)) conv=notrunc 2>/dev/null
  B=$(rd "$TMP" $CTX_OFF 16)
  echo "patched_ctx=$B"
  if [ "$B" != "$PATCH_CTX" ]; then
    echo "ABORT: 打补丁失败"
    rm -f "$TMP"
    exit 0
  fi

  chcon u:object_r:vendor_file:s0 "$TMP" 2>/dev/null
  if ! ls -Z "$TMP" | grep -q 'vendor_file'; then
    echo "ABORT: chcon 失败"
    rm -f "$TMP"
    exit 0
  fi

  mv -f "$TMP" "$WORK"
  if mount --bind "$WORK" "$TGT"; then
    echo "mount=ok"
  else
    echo "mount=FAIL rc=$?"
  fi
  echo "mounted_ctx=$(rd "$TGT" $CTX_OFF 16)"
  echo "post_loaded: $(lsmod 2>/dev/null | grep -c '^wlan_drv_gen4m_6985_6639' || true)"
} >> "$LOG" 2>&1
