#!/usr/bin/env bash
# One-time setup: generate the Xcode project. Optionally fetch fixtures.
#   scripts/bootstrap.sh             # generate Camera.xcodeproj
#   scripts/bootstrap.sh --fixtures  # also download test RAWs
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 1; }
xcodegen generate
if [ "${1:-}" = "--fixtures" ]; then scripts/fetch-fixtures.sh; fi
echo "Open Camera.xcodeproj (scheme CameraApp)."
