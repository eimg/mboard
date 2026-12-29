#!/usr/bin/env bash
# Optional large-model test. Requires a disposable emulator with 1.1 GB free.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${ANDROID_SERIAL:-} =~ ^emulator-[0-9]+$ && $(adb shell getprop ro.kernel.qemu | tr -d '\r') = 1 ]] || {
    echo 'Name a disposable emulator with ANDROID_SERIAL' >&2
    exit 1
}
archive=${1:?Path to the MBoard-English-Myanmar.zip release pack}
suite=${2:-translation}
[[ "$suite" = translation || "$suite" = review || "$suite" = storeTranslation || "$suite" = japanese ]] || exit 2
echo "9b504f46fc1b0661011b07fa09179a60c609f0940944e1a57a40d15393ff166d  $archive" | sha256sum -c -
adb install -r -t app/build/outputs/apk/debug/app-debug.apk
adb install -r -t app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
selectIme=false
if [[ $suite = review || $suite = storeTranslation ]]; then
    # Disposable test profile only. Clears the test app and selects its IME.
    adb shell pm clear org.eimg.mboard
    adb shell settings put secure show_ime_with_hard_keyboard 1
    # Select from the instrumentation process, which restarts the IME on launch.
    adb shell ime disable org.eimg.mboard/.Keyboard
    adb shell ime enable org.eimg.mboard/.Keyboard
    selectIme=true
fi
adb shell run-as org.eimg.mboard mkdir -p cache
trap 'adb shell run-as org.eimg.mboard rm -f cache/mboard-public.zip' EXIT
echo "Sending verified pack to test cache"
adb shell -T 'run-as org.eimg.mboard tee cache/mboard-public.zip >/dev/null' < "$archive"
echo "Starting real model test"
result=$(adb shell am instrument -w -e selectIme "$selectIme" -e suite "$suite" org.eimg.mboard.test/org.eimg.mboard.Smoke)
echo "$result"
grep -q 'smoke=PASS' <<< "$result"
grep -q 'INSTRUMENTATION_CODE: -1' <<< "$result"
