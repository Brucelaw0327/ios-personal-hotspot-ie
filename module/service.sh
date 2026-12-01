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
