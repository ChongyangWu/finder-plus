#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Xcode's standalone Swift formatter or Swift 6 command-line tool.
if command -v swift-format >/dev/null 2>&1; then
  swift-format format --in-place --recursive Sources Tests
else
  swift format --in-place --recursive Sources Tests
fi
