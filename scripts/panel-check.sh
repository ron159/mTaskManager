#!/bin/bash
set -euo pipefail
# panel-check.sh [--interaction] [source-snapshot]
options=(-refreshSeconds 2)
if [[ "${1:-}" == --interaction ]]; then options=(--interaction); shift; fi
root="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
cd "$(dirname "$0")/.."

if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == */CommandLineTools && -d /Applications/Xcode-beta.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/mTaskManager.Panel.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
target="$(uname -m)-apple-macosx26.0"
printf 'module ProcMetrics { header "%s/Sources/ProcMetrics/include/ProcMetrics.h" export * }\n' \
    "$root" > "$work/module.modulemap"
clang -O2 -target "$target" -I "$root/Sources/ProcMetrics/include" \
    -c "$root/Sources/ProcMetrics/ProcMetrics.c" -o "$work/ProcMetrics.o"
swiftc -O -swift-version 6 -target "$target" -I "$work" -module-name TaskCore \
    -emit-library -static -emit-module-path "$work/TaskCore.swiftmodule" \
    "$root"/Sources/TaskCore/*.swift -o "$work/libTaskCore.a"

files=()
for file in "$root"/Sources/mTaskManager/*.swift; do
    if [[ "${file##*/}" != AppDelegate.swift ]]; then files+=("$file"); fi
done
binary="$work/panel-check"
if grep -q '^struct ActivityPanel: View' "${files[@]}"; then
    if [[ "${options[0]}" == --interaction ]]; then echo "Interaction checks require AppKit"; exit 2; fi
    files+=(-D SWIFTUI_PANEL)
elif [[ "${options[0]}" == --interaction ]]; then
    # Sorting writes preferences. Give this run its own UserDefaults domain.
    contents="$work/PanelChecks.app/Contents"
    mkdir -p "$contents/MacOS"
    binary="$contents/MacOS/panel-check"
    cat > "$contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.mtaskmanager.panel.$(uuidgen)</string>
  <key>CFBundleExecutable</key><string>panel-check</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
fi
swiftc -O -swift-version 6 -target "$target" -I "$work" Tests/PanelChecks/*.swift \
    "${files[@]}" "$work/libTaskCore.a" "$work/ProcMetrics.o" -o "$binary"
if [[ "${options[0]}" == --interaction ]]; then codesign --sign - "$work/PanelChecks.app"; fi
"$binary" "${options[@]}"
