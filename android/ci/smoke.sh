#!/usr/bin/env bash
# Disposable emulator only. This replaces app data and switches the active IME.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${ANDROID_SERIAL:-} =~ ^emulator-[0-9]+$ && $(adb shell getprop ro.kernel.qemu | tr -d '\r') = 1 ]] || {
    echo 'Name a disposable emulator with ANDROID_SERIAL' >&2
    exit 1
}
suite=${1:-smoke}
voices=()
case "$suite" in
    smoke|byok|assist|editing|systemVoice|missingVoice|recordings|store) ;;
    reader|aloud|saved) voices=(htet-myat) ;;
    voices) voices=(htet-myat shoon thazin ko-banyar) ;;
    *) exit 2 ;;
esac
if (( ${#voices[@]} )); then
    folder=${2:-../releases/voices-v1}
    for voice in "${voices[@]}"; do
        file="$folder/nara-$voice-mixed.zip"
        test -s "$file" || { echo "Missing $file. Fetch voices-v1 as described in android/README.md." >&2; exit 1; }
    done
fi
adb install -r -t app/build/outputs/apk/debug/app-debug.apk
adb install -r -t app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell pm clear org.eimg.mboard
if [[ $suite == reader ]]; then
    # UiAutomation.grantRuntimePermission only exists on Android 9 and later.
    adb shell pm grant org.eimg.mboard android.permission.RECORD_AUDIO
fi
if (( ${#voices[@]} )); then
    adb shell run-as org.eimg.mboard mkdir -p cache
    for voice in "${voices[@]}"; do
        file="nara-$voice-mixed.zip"
        adb shell -T "run-as org.eimg.mboard tee cache/$file >/dev/null" < "$folder/$file"
    done
fi
adb shell settings put secure show_ime_with_hard_keyboard 1
# Starting instrumentation kills the target process. Bind the IME inside the new process.
adb shell ime disable org.eimg.mboard/.Keyboard
adb shell ime enable org.eimg.mboard/.Keyboard
result=$(adb shell am instrument -w -e selectIme true -e suite "$suite" org.eimg.mboard.test/org.eimg.mboard.Smoke)
echo "$result"
grep -q 'smoke=PASS' <<< "$result"
grep -q 'INSTRUMENTATION_CODE: -1' <<< "$result"
