#!/bin/zsh
# 配布用のzipを作る。できあがり: build/OtoMAD-MIDI-<版>.zip
set -e; cd "$(dirname "$0")"
ver() { plutil -extract CFBundleShortVersionString raw "$1/Info.plist"; }
V=$(ver Wrapper); [[ $V == $(ver Plugin) ]] || { echo "PluginとWrapperのInfo.plistで版が違います"; exit 1; }
./build.sh
Z="build/OtoMAD-MIDI-$V.zip"; T=$(mktemp -d)
ditto -c -k --norsrc --keepParent "build/OtoMAD MIDI.app" "$Z"
ditto -x -k "$Z" "$T"; codesign --verify --deep --strict "$T/OtoMAD MIDI.app"; trash "$T" # 取り出しても壊れていないか
echo "できました: $Z ($(du -h "$Z" | cut -f1))"; shasum -a 256 "$Z"
