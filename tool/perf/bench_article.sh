#!/usr/bin/env bash
set -euo pipefail
# Usage: bench_article.sh <label> [rounds=3]
label=${1:?label required}
rounds=${2:-3}
q=${REDDER_PERF_QA_DIR:-/mnt/c/Users/ejoy/redder-review.CZMQ3b}
adb=${REDDER_PERF_ADB:-/mnt/d/Android/Sdk/platform-tools/adb.exe}
device=${REDDER_PERF_DEVICE:-127.0.0.1:16448}
pkg=${REDDER_PERF_PACKAGE:-com.reeder.reeder.stress26}
logdir=${REDDER_PERF_LOG_DIR:-/tmp}
port=${REDDER_PERF_PORT:-18621}
cd "$q"
runAdb() { "$adb" -s "$device" "$@"; }
runAdb reverse tcp:"$port" tcp:"$port"
if ! curl -sf --max-time 2 "http://127.0.0.1:$port/config.json" >/dev/null; then
  node lab/server.js > "$logdir/r26-server.log" 2>&1 &
  server=$!
  trap 'kill "$server" || true' EXIT
  sleep 1
fi
for i in $(seq 1 "$rounds"); do
  file="$logdir/r26-${label}${i}.log"
  runAdb shell am force-stop "$pkg"
  runAdb shell am start -W -n "$pkg/com.reeder.reeder.MainActivityDefault" > "$file"
  sleep 2
  pid=$(runAdb shell pidof "$pkg" | tr -d '\r\n')
  for _ in $(seq 1 45); do
    sleep 2
    runAdb logcat --pid="$pid" -d -s flutter:I > "$file"
    if grep -q 'RDLAB done' "$file"; then break; fi
    if grep -q 'Unhandled Exception' "$file"; then tail -10 "$file"; exit 1; fi
  done
  grep -q 'RDLAB done' "$file" || { tail -12 "$file"; exit 1; }
  grep -E 'RDLAB (view .*-open|gaps .*-open|anchor|stat .*-scroll|stat .*-slider|query days|usage query|auto )' "$file" | cut -c42-200
  sleep 1
done
