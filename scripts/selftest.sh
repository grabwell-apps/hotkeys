#!/bin/zsh
# Unit tests plus the app's off-screen self-test. The self-test feeds simulated keys to the engine, uses a scratch
# settings folder and a recording gateway: it never installs an event tap, never changes key mappings, opens nothing
# and shows nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
JOBS="${BUILD_JOBS:-2}"
nice -n 15 swift test -j "$JOBS" 2>&1 | grep -E "Executed .* tests|error:|failed|passed after" | tail -4
nice -n 15 swift build -j "$JOBS" 2>&1 | grep -E "error:" || true
SCRATCH=$(mktemp -d /tmp/grabwell-hotkeys-selftest.XXXXXX)
trap 'rm -rf "$SCRATCH"' EXIT
GRABWELL_HOTKEYS_SUPPORT_DIR="$SCRATCH" "$(swift build --show-bin-path)/MacApp" --selftest
