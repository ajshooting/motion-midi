#!/bin/zsh
# 組み立てたプラグインをこのMacに登録する（外すときは ./register.sh --remove）。Motionは起動し直すと読み込む
cd "$(dirname "$0")"; APP="$PWD/build/OtoMAD MIDI.app"
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ $1 == --remove ]]; then $LS -u "$APP"; echo "外しました"; exit; fi
[[ -d $APP ]] || { echo "先に ./build.sh を実行してください"; exit 1; }
$LS -f -R -trusted "$APP"
for i in {1..10}; do sleep .5; pluginkit -m -v -p FxPlug | grep -F "$APP" && exit 0; done
echo "登録できませんでした。~/Library の中だとmacOSに無視されるので、別の場所に置いてください"; exit 1
