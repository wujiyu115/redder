#!/usr/bin/env bash
set -euo pipefail
# Usage: run_stress.sh <label>
label=${1:?label required}
adb=${REDDER_PERF_ADB:-/mnt/d/Android/Sdk/platform-tools/adb.exe}
device=${REDDER_PERF_DEVICE:-127.0.0.1:16448}
pkg=${REDDER_PERF_PACKAGE:-com.reeder.reeder.stress26}
logdir=${REDDER_PERF_LOG_DIR:-/tmp}
file="$logdir/st26-$label.log"
runAdb() { "$adb" -s "$device" "$@"; }
runAdb shell am force-stop "$pkg"
runAdb shell am start -W -n "$pkg/com.reeder.reeder.MainActivityDefault" | head -6
sleep 1
pid=$(runAdb shell pidof "$pkg" | tr -d '\r\n')
for i in $(seq 1 120); do
  runAdb logcat --pid="$pid" -d -s flutter:I > "$file"
  if grep -Eq 'RDSTRESS (done|FAIL)|Unhandled Exception' "$file"; then break; fi
  if ! runAdb shell pidof "$pkg" > /dev/null; then echo 'app stopped'; break; fi
  if (( i % 3 == 0 )); then runAdb shell dumpsys meminfo "$pid" | grep 'TOTAL PSS' >> "$logdir/st26-$label.mem" || true; fi
  sleep 2
done
tail -6 "$file"
grep -q 'RDSTRESS done' "$file"
