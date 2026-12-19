#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in
  6.16) id=62 ;;
  6.2) id=62 ;;
  7.2) id=72 ;;
  *) echo "Usage: bash build.sh 6.2|7.2|6.16 [--check]" >&2; exit 2 ;;
esac
commit=250a957b886c43a34bcd17e6a03fae79dcf6e46c
mkdir -p "$here/build"
work="$(mktemp -d "$here/build/v$id.XXXXXXXX")"
echo "Working directory: $work"
git -c core.autocrlf=false clone -q --depth 1 --branch v1.0.139 https://github.com/klark231/mhrise-recomp.git "$work/src"
cd "$work/src"
test "$(git rev-parse HEAD)" = "$commit" || { echo 'Unexpected upstream revision' >&2; exit 1; }
if [[ "$1" == 6.16 ]]; then
  git apply "$here/touch/touch.patch"
  cp "$here/touch/touch67.lua" android/assets/
  unzip -p "$here/touch/mhrise-touch-layout-1219.zip" layout.json > android/assets/layout1219.json
  test -s android/assets/layout1219.json
  mkdir -p "$work/test"
  # Test the battery arithmetic without loading Android framework classes.
  sed -n '1p;/^final class PowerSample/,$p' android/java/io/github/iamwilmar/mhriseport/LiveMeter.java > "$work/test/PowerSample.java"
  javac --release 11 -encoding UTF-8 -d "$work/test" "$work/test/PowerSample.java" "$here/touch/MeterCheck.java"
  java -ea -cp "$work/test" io.github.iamwilmar.mhriseport.MeterCheck
  sed -n '/^final class ShortcutGeometry/,$p' android/java/io/github/iamwilmar/mhriseport/TouchPad.java > "$work/test/ShortcutGeometry.java"
  javac --release 11 -encoding UTF-8 -d "$work/test" "$work/test/ShortcutGeometry.java" "$here/touch/CheckGeometry.java"
  java -ea -cp "$work/test" CheckGeometry > "$work/test/layouts.txt"
  (cd "$here" && "${LUA:-lua5.4}" touch/test.lua "$work/test/layouts.txt")
else
  git apply "$here/01-touch-and-metrics.patch"
  if [[ "$id" == 72 ]]; then git apply "$here/02-vulkan.patch"; fi
  mkdir -p "$work/test"
  javac --release 11 -encoding UTF-8 -d "$work/test" android/java/io/github/iamwilmar/mhriseport/Metrics.java "$here/CheckMetrics.java"
  java -ea -cp "$work/test" io.github.iamwilmar.mhriseport.CheckMetrics
fi
if [[ "${2:-}" == --check ]]; then exit 0; fi
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Set ANDROID_HOME or ANDROID_SDK_ROOT}}"
bash tools/setup.sh
bash tools/shaders.sh
bash tools/build_ffmpeg.sh
export PACKAGE="io.github.iamwilmar.mhriseport.touch.r139.ab$id"
export LABEL="MH 139 V$1"
export APK_OUT="$work/MH-Rise-Touch-139-v$1.apk"
VERSION=1.0.139 RELEASE=1 LUA_LAB=1 bash tools/build_apk.sh
"$ANDROID_HOME/build-tools/35.0.0/apksigner" verify "$APK_OUT"
echo "$APK_OUT"
