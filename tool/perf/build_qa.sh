#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
q=${REDDER_PERF_QA_DIR:-/mnt/c/Users/ejoy/redder-review.CZMQ3b}
adb=${REDDER_PERF_ADB:-/mnt/d/Android/Sdk/platform-tools/adb.exe}
device=${REDDER_PERF_DEVICE:-127.0.0.1:16448}
default_flutter_bat='D:\flutter\flutter\bin\flutter.bat'
flutter_bat=${REDDER_PERF_FLUTTER_BAT:-$default_flutter_bat}
pkg=${REDDER_PERF_PACKAGE:-com.reeder.reeder.stress26}
app=${pkg##*.}
gradle="$q/android/app/build.gradle"
shortcuts="$q/android/app/src/main/res/xml/shortcuts.xml"
gradle_bak=$(mktemp)
xml_bak=$(mktemp)
cp "$gradle" "$gradle_bak"
cp "$shortcuts" "$xml_bak"
restore() {
  cp "$gradle_bak" "$gradle"
  cp "$xml_bak" "$shortcuts"
  rm -f "$gradle_bak" "$xml_bak"
}
trap restore EXIT
rsync -a --exclude='lab*.dart' "$repo/lib/" "$q/lib/"
rsync -a --exclude=GeneratedPluginRegistrant.java "$repo/android/app/src/" "$q/android/app/src/"
cp "$repo/tool/perf/harness/"lab*.dart "$q/lib/"
cp "$repo/android/app/build.gradle" "$gradle"
sed -i "/applicationId = /s/com.reeder.reeder\"/${pkg//./\\.}\"/" "$gradle"
sed -i "s/targetPackage=\"com.reeder.reeder\"/targetPackage=\"$pkg\"/g" "$shortcuts"
cd "$q"
entry=${1:-labbase}
cmd.exe /d /c "$flutter_bat build apk --release --no-pub --target-platform android-x64 -t lib/$entry.dart"
apk=$( (command -v wslpath >/dev/null && wslpath -m "$q/build/app/outputs/flutter-apk/app-release.apk") || echo "$q/build/app/outputs/flutter-apk/app-release.apk")
"$adb" -s "$device" install -r "$apk"
