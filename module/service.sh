#!/system/bin/sh
# boot 完成后校正 hotspot_vendor_specific，避免 hostapd 自己加回 Apple IE
for i in $(seq 1 60); do
  [ "$(getprop sys.boot_completed)" = "1" ] && break
  sleep 2
done
V=$(settings get system hotspot_vendor_specific 2>/dev/null)
case "$V" in
  "null"|""|"DD0A0017F206010103010000"|"dd0a0017f206010103010000")
    settings put system hotspot_vendor_specific dd0411223301
    echo "$(date) service: hotspot_vendor_specific $V -> dd0411223301" >> /data/adb/wlan_noapple.log
    ;;
esac

# 澎湃 OS 的 WifiFeatureControl 在热点启动时会重写 tether_offload_disabled：
# 只有 cloud_wcn_feature_enable_list 包含 TetherOffLoad 才保持开启，否则强制写回 1。
# 这里幂等地把 TetherOffLoad 加入启用名单（保留原项），并确保硬件 offload 开关为开。
LIST=$(settings --user -2 get system cloud_wcn_feature_enable_list 2>/dev/null)
case ",$LIST," in
  *",TetherOffLoad,"*) ;;
  *)
    case "$LIST" in
      ""|"null") NEW_LIST="TetherOffLoad" ;;
      *) NEW_LIST="$LIST,TetherOffLoad" ;;
    esac
    settings --user -2 put system cloud_wcn_feature_enable_list "$NEW_LIST"
    echo "$(date) service: cloud_wcn_feature_enable_list $LIST -> $NEW_LIST" >> /data/adb/wlan_noapple.log
    ;;
esac
if [ "$(settings get global tether_offload_disabled 2>/dev/null)" != "0" ]; then
  settings put global tether_offload_disabled 0
  echo "$(date) service: tether_offload_disabled -> 0" >> /data/adb/wlan_noapple.log
fi
