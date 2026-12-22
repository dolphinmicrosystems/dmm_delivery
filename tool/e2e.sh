#!/usr/bin/env bash
# End-to-end tests on the Android emulator with Maestro (.maestro/).
#
#   TEST_DRIVER_EMAIL=... E2E_ROUTE="Test Route" tool/e2e.sh            # reset the test run, run every scenario
#   TEST_DRIVER_EMAIL=... E2E_ROUTE="Test Route" tool/e2e.sh --build    # build and install the app first
#   ... tool/e2e.sh .maestro/driver_background_navigation.yaml          # one scenario
#
#   tool/e2e.sh --local [--build] [flows...]    # against the LOCAL emulators instead (recommended)
#
# Local mode needs, in the backend repo (../dmm-delivery-app):
#   tool/local_up.sh --fresh                    # emulators (keep it running)
#   ./.venv/bin/python tool/local_backend.py    # the functions (keep it running)
#   ./.venv/bin/python tool/local_seed.py --ready
# and an app built with --dart-define=USE_EMULATORS=true (--build does that). It signs in as
# driver@demo.test and drives "Demo Route", fake data only, so nothing live is touched.
#
# The tests use the live backend, so they only ever touch the test route: E2E_ROUTE must contain "test".
# Before each run, the backend's simulate_run.py puts that route's latest run back to not started, dated
# today, and marked `simulated` (so learn_from_run doesn't learn stop times from an emulator drive).
# Only an emulator is used, never a plugged-in phone.
set -euo pipefail
cd "$(dirname "$0")/.."

local=false build=false
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --local) local=true ;;
    --build) build=true ;;
    *) echo "Unknown option $1" >&2; exit 1 ;;
  esac
  shift
done

if $local; then
  TEST_DRIVER_EMAIL="${TEST_DRIVER_EMAIL:-driver@demo.test}"
  E2E_ROUTE="${E2E_ROUTE:-Demo Route}"
  for port in 8080 9099 8085; do
    (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null || {
      echo "Nothing on port $port: start the emulators and the local backend first (see the top of this file)." >&2
      exit 1
    }
  done
else
  : "${TEST_DRIVER_EMAIL:?Set TEST_DRIVER_EMAIL to the test driver Google account}"
  : "${E2E_ROUTE:?Set E2E_ROUTE to the test route name as shown in the app}"
  shopt -s nocasematch
  [[ "$E2E_ROUTE" == *test* ]] || { echo "E2E_ROUTE must contain 'test'; refusing to reset '$E2E_ROUTE'." >&2; exit 1; }
  shopt -u nocasematch
fi
flows=("${@:-.maestro}")

serial=$(adb devices | awk '/^emulator-[0-9]+\tdevice$/ {print $1; exit}')
[[ -n "$serial" ]] || { echo "No emulator running. Start one: ~/Android/Sdk/emulator/emulator -avd Pixel_8_API_35 &" >&2; exit 1; }
export ANDROID_SERIAL="$serial"

if $build; then
  defines=(--dart-define-from-file=dart_defines.json)
  $local && defines+=(--dart-define=USE_EMULATORS=true)
  flutter build apk --debug "${defines[@]}"
  adb install -r build/app/outputs/flutter-apk/app-debug.apk
fi

backend=../dmm-delivery-app
where=(); $local && where=(--local)
( cd "$backend" && ./.venv/bin/python tool/simulate_run.py "${where[@]}" --route "$E2E_ROUTE" --reset \
  && ./.venv/bin/python tool/simulate_run.py "${where[@]}" --route "$E2E_ROUTE" --today )

export PATH="$PATH:$HOME/.maestro/bin" MAESTRO_CLI_NO_ANALYTICS=1
maestro --device "$serial" test -e TEST_DRIVER_EMAIL="$TEST_DRIVER_EMAIL" \
  --test-output-dir build/e2e "${flows[@]}"
