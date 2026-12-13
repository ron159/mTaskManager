#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == */CommandLineTools && -d /Applications/Xcode-beta.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
fi

xcrun swift build -c release --product mTaskManager
bin="$(xcrun swift build -c release --show-bin-path)"
app="$PWD/build/mTaskManager.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/mTaskManager" "$app/Contents/MacOS/mTaskManager"
cp Resources/Info.plist "$app/Contents/Info.plist"
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" \
    --app-icon AppIcon --platform macosx --target-device mac --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$PWD/.build/icon-info.plist" --output-format human-readable-text
codesign --force --sign - --options runtime "$app"
codesign --verify --strict --deep "$app"
echo "$app"
