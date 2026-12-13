#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Build separately so neither the fixture nor a test mode ships in the app.
# Keep the /var alias to exercise bundle matching against /private/var paths.
work="$(mktemp -d "${TMPDIR:-/tmp}/mTaskManager.Live.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
target="$(uname -m)-apple-macosx26.0"
printf 'module ProcMetrics { header "%s/Sources/ProcMetrics/include/ProcMetrics.h" export * }\n' \
    "$PWD" > "$work/module.modulemap"
clang -target "$target" -I Sources/ProcMetrics/include \
    -c Sources/ProcMetrics/ProcMetrics.c -o "$work/ProcMetrics.o"
swiftc -swift-version 6 -target "$target" -I "$work" -module-name TaskCore \
    -emit-library -static -emit-module-path "$work/TaskCore.swiftmodule" \
    Sources/TaskCore/*.swift -o "$work/libTaskCore.a"
swiftc -swift-version 6 -target "$target" -I "$work" Tests/LiveChecks/main.swift \
    Sources/mTaskManager/ActivityModel.swift Sources/mTaskManager/ActivityCell.swift \
    "$work/libTaskCore.a" "$work/ProcMetrics.o" -o "$work/check"

fixture="$work/Fixture.app/Contents"
identifier="local.mtaskmanager.fixture.$(uuidgen)"
mkdir -p "$fixture/MacOS"
cp "$work/check" "$fixture/MacOS/Fixture"
cat > "$fixture/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$identifier</string>
  <key>CFBundleExecutable</key><string>Fixture</string>
  <key>CFBundleName</key><string>mTaskManager Live Check</string>
  <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
EOF
codesign --force --sign - "$work/Fixture.app"
"$work/check" "$identifier"
