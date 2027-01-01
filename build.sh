#!/bin/zsh
# プラグインを組み立てる。できあがり: build/OtoMAD MIDI.app（場所を変えるなら BUILD_DIR=…）
set -e
cd "$(dirname "$0")"
FW=/Library/Developer/Frameworks; SDK=/Library/Developer/SDKs/FxPlug.sdk/Library/Frameworks
APP="${BUILD_DIR:-$PWD/build}/OtoMAD MIDI.app"; PK="$APP/Contents/PlugIns/OtoMAD MIDI Renderer.pluginkit/Contents"
mkdir -p "$APP/Contents/MacOS" "$PK/MacOS" "$PK/Frameworks"
CF=(-arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -O2 -Wall)
clang $CF -F"$SDK" Plugin/*.m -o "$PK/MacOS/OtoMAD MIDI Renderer" -framework FxPlug -framework PluginManager -framework AppKit -framework Metal -framework IOSurface \
  -framework CoreMedia -framework UniformTypeIdentifiers -Wl,-rpath,@executable_path/../Frameworks & A=$!
clang $CF Wrapper/main.m -o "$APP/Contents/MacOS/OtoMAD MIDI" -framework AppKit & B=$!
wait $A; wait $B
cp Plugin/Info.plist "$PK/Info.plist"; cp Wrapper/Info.plist "$APP/Contents/Info.plist"
for f in FxPlug PluginManager; do
  rsync -a --delete --exclude Headers --exclude PrivateHeaders --exclude Modules "$FW/$f.framework" "$PK/Frameworks/"
  codesign --force -s - "$PK/Frameworks/$f.framework" 2>/dev/null
done
codesign --force -s - --entitlements Plugin/Plugin.entitlements "${PK:h}" 2>/dev/null
codesign --force -s - --entitlements Wrapper/Wrapper.entitlements "$APP" 2>/dev/null
codesign --verify --deep --strict "$APP" && echo "できました: $APP ($(du -sh "$APP" | cut -f1))"
