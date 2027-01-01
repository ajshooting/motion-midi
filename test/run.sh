#!/bin/zsh
# 検査: test/run.sh 曲.mid 絵.png 出力.png [top]
# NOTES=正解.json を付けると、音の位置と反転の向きも正解と照らし合わせる
cd "$(dirname "$0")/.."; O=${TMPDIR:-/tmp}/otomad-host
if [[ -n $NOTES ]]; then clang -fobjc-arc -O1 -fsanitize=address,undefined test/song_test.m Plugin/OMSong.m -o $O-song -framework Foundation && $O-song "$1" "$NOTES" || exit 1; fi
clang -fobjc-arc -O1 -g -fsanitize=address -Wno-objc-method-access -Wno-arc-performSelector-leaks -F/Library/Developer/SDKs/FxPlug.sdk/Library/Frameworks test/host.m Plugin/OM*.m -o $O -framework FxPlug -framework PluginManager -framework AppKit -framework Metal -framework QuartzCore -framework IOSurface -framework CoreMedia -framework UniformTypeIdentifiers -Wl,-rpath,/Library/Developer/Frameworks 2>&1 | grep -E "error|warning:" ; $O "$@"
