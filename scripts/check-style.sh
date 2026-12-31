#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the source tree free of whitespace defects and accidental tabs.
if grep -R -nE --include='*.swift' '[[:blank:]]$' Sources Tests; then
  echo "Trailing whitespace detected." >&2
  exit 1
fi

if grep -R -n --include='*.swift' $'\t' Sources Tests; then
  echo "Use four spaces, not tabs, for Swift indentation." >&2
  exit 1
fi
