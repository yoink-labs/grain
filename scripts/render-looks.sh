#!/usr/bin/env bash
# Renders every look on every fixture into docs/look-tests/ and runs the fixture checks.
#   scripts/render-looks.sh            # contact sheets + 100% crops + checks
#   scripts/render-looks.sh --check    # checks only
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d Fixtures/raw ] || [ -z "$(ls -A Fixtures/raw 2>/dev/null)" ]; then
  echo "No fixtures. Run scripts/fetch-fixtures.sh first." >&2
  exit 1
fi

swift build -c release --package-path Packages/DevelopKit --product look-render
BIN="$(swift build -c release --package-path Packages/DevelopKit --show-bin-path)/look-render"

if [ "${1:-}" != "--check" ]; then
  rm -rf docs/look-tests
  "$BIN" contact Fixtures/raw --out docs/look-tests --crops 2> >(grep -v "Gain Map" >&2)
fi
"$BIN" check Fixtures/raw 2> >(grep -v "Gain Map" >&2)
