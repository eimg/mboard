#!/usr/bin/env bash
# Host and packaging gates. Pass --offline to reuse a populated Gradle cache.
set -euo pipefail
cd "$(dirname "$0")/.."
for script in ci/*.sh tools/*.sh; do bash -n "$script"; done
python3 -B tools/test_make_model_pack.py
./gradlew "$@" -PwithProbe -PrenderPreviews=true :app:clean :probe:clean :app:testDebugUnitTest \
    :app:assembleDebug :app:assembleDebugAndroidTest :app:assembleRelease :app:bundleRelease \
    :probe:assembleDebug :app:lintDebug :app:lintRelease :probe:lintDebug
python3 ci/check_apks.py
python3 ci/check_reports.py
