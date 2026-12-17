#!/bin/bash
# Offline unit and fixture checks. Never start the window manager or create live windows.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-debug}"
if [[ "$configuration" != debug && "$configuration" != release ]]; then
    echo "Usage: scripts/test.sh [debug|release]" >&2
    exit 2
fi
python3 scripts/test_promote_trial.py
for path in packages/AirframeProtocol apps/companion apps/workspace-switcher apps/mcp-server apps/window-manager; do
    echo "Testing $path ($configuration)"
    (
        cd "$path"
        swift=(swift)
        if [[ "$path" == apps/window-manager ]] && command -v swiftly >/dev/null 2>&1; then
            swift=(swiftly run swift)
        fi
        "${swift[@]}" test -c "$configuration" --disable-automatic-resolution -j "${SWIFT_JOBS:-8}"
    )
done
