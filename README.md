# motion-midi

MIDIを読み込んで、Apple Motionの中で音MADの動きを付けるプラグイン（FxPlug 4）。
Motionのライブラリには「音MAD MIDI」という名前で出る。

- **フィルタ「MIDIで動かす」**: 1音ごとの反転（左右・上下・4方向）、回転、弾み、音の高さでの移動、鳴っている間だけ表示、白く光る、色変え
- **ジェネレータ「MIDIで図形」**: はじける図形、ピアノロール、音の高さの棒
- **キーフレームに書き出す**: 反転や弾みを、フィルタの中のキーフレームにする。Motionの「リンク」でつなぐと、不透明度などほかの設定もMIDIで動かせる

## 入れ方

必要なもの: Apple Silicon の Mac、macOS 14以降、Motion（確認したのは Motion 7.0 / macOS 27）

1. Releases から `OtoMAD-MIDI-*.zip` をダウンロードして開く
2. 中の「OtoMAD MIDI」を「アプリケーション」フォルダに入れて、一度開く
3. Motionを起動し直す

公証（Appleの自動チェック）を通していないので、最初は開くのを止められる。「システム設定」→「プライバシーとセキュリティ」の「このまま開く」で許可する。
プラグインはこのアプリの中に入っているので、捨てると使えなくなる。

## 使い方

1. レイヤーに「MIDIで動かす」をかけて、インスペクタの「MIDIをここにドロップ」を押してMIDIを選ぶ
2. トラックと「音ごとの動き」を選ぶ
3. 曲の途中からMIDIが始まるときは「MIDIの開始（拍）」で合わせる

MIDIの中身はプロジェクトに保存される。フィルタを複製すると、MIDIも設定も付いてくる。

## プラグインなしで使う

`tools/midi2motion.py` は、同じような動きをキーフレームで打ったMotionプロジェクトを直接書き出す。

```bash
uv run tools/midi2motion.py 曲.mid --image 絵.png --audio 曲.wav -o 曲.motn
```

## 自分で組み立てる

Xcode と [FxPlug SDK](https://developer.apple.com/download/all/?q=fxplug) が必要。

```bash
./build.sh
```

```bash
./register.sh
```

Motionを起動し直すと使える。外すときは `./register.sh --remove`。
このフォルダを `~/Library` の中に置くと、macOSがプラグインを無視する。

配布用のzipは `./release.sh` で作る。版は `Plugin/Info.plist` と `Wrapper/Info.plist` の `CFBundleShortVersionString`。

## 中身

| 場所 | 役目 |
| --- | --- |
| `Plugin/OMSong` | MIDIの読み込みと「今どの音か」の計算 |
| `Plugin/OMPlugin` | フィルタとジェネレータの本体、設定項目 |
| `Plugin/OMGpu` | Metalでの描画 |
| `Plugin/OMDropView` | MIDIを選ぶ欄 |
| `Wrapper/` | プラグインを入れておくためのアプリ |
| `test/run.sh` | Motionの代わりにプラグインを呼ぶ検査（`test/run.sh 曲.mid 絵.png 出力.png`） |

`Plugin/OMPlugin.m` のパラメータ番号とプラグインのUUIDは、保存済みのプロジェクトが参照しているので変えない。
