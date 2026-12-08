#!/usr/bin/env bash
# End-to-end tests on the Android emulator with Maestro (.maestro/).
#
#   TEST_DRIVER_EMAIL=... E2E_ROUTE="Test Route" tool/e2e.sh            # reset the test run, run every scenario
#   TEST_DRIVER_EMAIL=... E2E_ROUTE="Test Route" tool/e2e.sh --build    # build and install the app first
#   ... tool/e2e.sh .maestro/driver_background_navigation.yaml          # one scenario
#
# The tests use the live backend, so they only ever touch the test route: E2E_ROUTE must contain "test".
# Before each run, the backend's simulate_run.py puts that route's latest run back to not started, dated
# today, and marked `simulated` (so learn_from_run doesn't learn stop times from an emulator drive).
# Only an emulator is used, never a plugged-in phone.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${TEST_DRIVER_EMAIL:?Set TEST_DRIVER_EMAIL to the test driver Google account}"
: "${E2E_ROUTE:?Set E2E_ROUTE to the test route name as shown in the app}"
shopt -s nocasematch
[[ "$E2E_ROUTE" == *test* ]] || { echo "E2E_ROUTE must contain 'test'; refusing to reset '$E2E_ROUTE'." >&2; exit 1; }
shopt -u nocasematch

build=false
if [[ "${1:-}" == "--build" ]]; then build=true; shift; fi
flows=("${@:-.maestro}")

serial=$(adb devices | awk '/^emulator-[0-9]+\tdevice$/ {print $1; exit}')
[[ -n "$serial" ]] || { echo "No emulator running. Start one: ~/Android/Sdk/emulator/emulator -avd Pixel_8_API_35 &" >&2; exit 1; }
export ANDROID_SERIAL="$serial"

if $build; then
  flutter build apk --debug --dart-define-from-file=dart_defines.json
  adb install -r build/app/outputs/flutter-apk/app-debug.apk
fi

backend=../dmm-delivery-app
( cd "$backend" && ./.venv/bin/python tool/simulate_run.py --route "$E2E_ROUTE" --reset \
  && ./.venv/bin/python tool/simulate_run.py --route "$E2E_ROUTE" --today )

export PATH="$PATH:$HOME/.maestro/bin" MAESTRO_CLI_NO_ANALYTICS=1
maestro --device "$serial" test -e TEST_DRIVER_EMAIL="$TEST_DRIVER_EMAIL" \
  --test-output-dir build/e2e "${flows[@]}"
