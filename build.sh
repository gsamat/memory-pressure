#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

mkdir -p .build
swift_flags=(-module-cache-path .build/module-cache -target "$(uname -m)-apple-macos13.0")
if [[ ${1:-} == test ]]; then
    swiftc "${swift_flags[@]}" Sources/Pressure.swift Sources/PressureSnapshot.swift Sources/Usage.swift \
        Tests/main.swift -o .build/pressure-tests
    .build/pressure-tests
    swiftc "${swift_flags[@]}" Sources/Pressure.swift Sources/Usage*.swift Tests/Panel/main.swift -o .build/panel-tests
    .build/panel-tests
    exit
fi

app=".build/Memory Pressure.app"
mkdir -p "$app/Contents/MacOS"
swiftc "${swift_flags[@]}" -O Sources/*.swift -o "$app/Contents/MacOS/MemoryPressure"
cp Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
