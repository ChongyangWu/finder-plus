#!/bin/bash
# Render the actual debug application with a synthetic filesystem. No user files.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
binary="$(swift build --show-bin-path)/FinderPlus"
demo="$(mktemp -d)"
trap 'rm -rf "$demo"' EXIT
mkdir -p "$demo/示例文件夹/"{设计素材,工作文档,旅行计划,软件项目}
printf 'FinderPlus demonstration\n' > "$demo/示例文件夹/README.txt"
printf 'name,amount\nCoffee,18\n' > "$demo/示例文件夹/Expense.csv"
printf '# 产品设计\n' > "$demo/示例文件夹/Design.md"
printf '{"version":"0.1.0"}\n' > "$demo/示例文件夹/manifest.json"
mkdir -p dist/screenshots

capture() {
  local appearance="$1"
  local path="$PWD/dist/screenshots/finderplus-$appearance.png"
  FINDERPLUS_DEMO_DIRECTORY="$demo/示例文件夹" \
    FINDERPLUS_CAPTURE_PATH="$path" \
    FINDERPLUS_CAPTURE_APPEARANCE="$appearance" \
    "$binary" > "dist/screenshots/$appearance.log" 2>&1 &
  local pid=$!
  for ((i=0;i<40;i++)); do
    if [ -s "$path" ]; then
      if kill -0 "$pid" 2>/dev/null; then
        sleep 1
      fi
      wait "$pid" || true
      sips -g pixelWidth -g pixelHeight "$path"
      return 0
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid" || true
      return 1
    fi
    sleep 1
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" || true
  return 1
}

capture light
capture dark
