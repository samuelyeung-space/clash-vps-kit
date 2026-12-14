#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/文件隧道助手.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Source/src" "$APP/Contents/Resources/Source/qa" build/AppIcon.iconset
swift=(/usr/bin/xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$PWD/build/cache")
"${swift[@]}" src/Engine.swift qa/Test.swift -o build/tests
build/tests
"${swift[@]}" qa/Icon.swift -o build/makeicon
build/makeicon
"${swift[@]}" -O src/Engine.swift src/Runtime.swift src/main.swift -o "$APP/Contents/MacOS/TunnelSetup"
cp src/*.swift "$APP/Contents/Resources/Source/src/"
cp qa/Package.py qa/Build.sh qa/Icon.swift qa/Test.swift qa/Inspect.swift "$APP/Contents/Resources/Source/qa/"
cp 使用说明.txt "$APP/Contents/Resources/Source/"
/usr/bin/python3 -I qa/Package.py
