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
if [[ $# -eq 0 ]] && { pgrep -x AirframeApp >/dev/null || { [[ -x dist/airframe ]] && dist/airframe status >/dev/null 2>&1; }; }; then
    echo "Airframe is already running. Quit it before starting a new trial." >&2
    exit 1
fi
if [[ -d .build/next ]]; then
    python3 scripts/promote_trial.py "$@"
    if [[ $# -eq 1 ]]; then exit 0; fi
fi
if [[ ! -x "$app/Contents/MacOS/AirframeApp" ]]; then ./scripts/build.sh; fi
codesign --verify --deep --strict "$app"
dist/airframe doctor
if [[ $# -eq 1 ]]; then exit 0; fi
umask 077
mkdir -p .build
if [[ ! -x .build/TrialWindows || scripts/fixtures/TrialWindows.swift -nt .build/TrialWindows ]]; then
    xcrun swiftc -O scripts/fixtures/TrialWindows.swift -o .build/TrialWindows
fi
root="$HOME/Library/Application Support/Airframe/Backups"
mkdir -p "$root"
backup=$(mktemp -d "$root/$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
.build/TrialWindows --inventory "$backup/before.json"
echo "Saved visible window frames at $backup/before.json"
echo "Allow Airframe in System Settings → Privacy & Security → Accessibility if prompted."
echo "Use the Airframe menu bar item to pause or quit."
open "$app" --args --trial
