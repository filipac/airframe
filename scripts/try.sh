#!/bin/bash
# Keep the trial local. Use the same signed bundle each time for Accessibility.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--check" ) ]]; then
    echo "Usage: scripts/try.sh [--check]" >&2
    exit 2
fi
unset AIRFRAME_TEST_RUN
app="$PWD/dist/Airframe.app"
if [[ ! -d .build/next && ! -x "$app/Contents/MacOS/AirframeApp" ]]; then ./scripts/build.sh; fi
umask 077
mkdir -p .build
if [[ $# -eq 1 ]]; then exec python3 scripts/promote_trial.py --check; fi
if [[ ! -x .build/TrialWindows || scripts/fixtures/TrialWindows.swift -nt .build/TrialWindows ]]; then
    xcrun swiftc -O scripts/fixtures/TrialWindows.swift -o .build/TrialWindows
fi
exec python3 scripts/promote_trial.py --restart
