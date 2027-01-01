# /// script
# requires-python = ">=3.11"
# dependencies = ["mido", "pillow"]
# ///
"""MIDIから、音に合わせて反転するMotionプロジェクト(.motn)を作る。

1パート = 1レイヤー。音の数だけレイヤーが増えることはなく、反転は全部キーフレームで入る。

  中身を見る   uv run midi2motion.py 曲.mid --list
  おまかせ     uv run midi2motion.py 曲.mid --image 絵.png --audio 曲.wav -o 曲.motn
  自分で指定   uv run midi2motion.py 曲.mid --image 絵.png --audio 曲.wav -o 曲.motn \\
                 --part 1:左右+音程 --part 2:左右 --part 3:回転 --part 4:上下:別の絵.png

--part は「トラック番号か名前:動き[:画像]」。動きは
  左右 / 上下 / 4方向 / 回転 のどれか1つ。「+音程」で音の高さに合わせて上下に動く。
"""
import argparse, math, re, sys
from pathlib import Path
from urllib.parse import quote
from xml.sax.saxutils import quoteattr

import mido
from PIL import Image, ImageDraw

TS = 153600  # Motionの時間の単位（1秒をいくつに割るか）
MOVES = ('左右', '上下', '4方向', '回転')
PANELS = ('#FFB3AB', '#BFD9C6', '#F3DF60', '#B9CFE4', '#FF9A4D', '#D9D4CE', '#D7C2E8', '#F7C6D9', '#A9DAD6')
ALPHA = 1  # 透明つき画像の「アルファの種類」（1=ストレート。MotionがPNGを読み込むときと同じ）
HOLD, POP = 0, 8  # キーフレームの補間。0=次のキーまで固定 / 8=出だしが速い


# ---------- MIDI
def read_midi(path, bpm=None):
    """[(トラック名, [(開始秒, 音の高さ)])] を返す。同時に鳴る音は1つにまとめ、高さは一番上の音"""
    mid = mido.MidiFile(path)
    tempos = [(0, 500000)]
    for tr in mid.tracks:
        tick = 0
        for e in tr:
            tick += e.time
            if e.type == 'set_tempo':
                tempos.append((tick, e.tempo))
    tempos = [(0, mido.bpm2tempo(bpm))] if bpm else sorted(dict(tempos).items())

    def sec(tick):
        s = 0
        for i, (at, us) in enumerate(tempos):
            end = tempos[i + 1][0] if i + 1 < len(tempos) else tick
            s += max(0, min(tick, end) - at) * us / 1e6 / mid.ticks_per_beat
        return s

    out = []
    for n, tr in enumerate(mid.tracks):
        tick, notes = 0, {}
        for e in tr:
            tick += e.time
            if e.type == 'note_on' and e.velocity > 0:
                notes[tick] = max(e.note, notes.get(tick, 0))
        if notes:
            out.append((tr.name.strip() or f'トラック{n}', [(sec(t), p) for t, p in sorted(notes.items())]))
    return out, tempos[0][1] / 1e6


# ---------- Motionの部品
class Doc:
    def __init__(s, w, h, fps, frames):
        s.w, s.h, s.fps, s.n, s.id, s.clips, s.media = w, h, fps, frames, 10000, [], {}

    def new(s):
        s.id += 1
        return s.id

    def t(s, frame):
        return '0 1 1 0' if frame == 0 else f'{frame * TS // s.fps} {TS} 1 0'

    def timing(s, a=0, b=None):
        return f'<timing in="{s.t(a)}" out="{s.t((s.n if b is None else b) - 1)}" offset="0 1 1 0"/>'

    def curve(s, keys):
        """keys: [(コマ, 値, 補間)]。同じコマは後の値、値が変わらないキーは省く"""
        k, last = [], None
        for f, v, it in sorted({f: (f, v, it) for f, v, it in keys}.values()):
            if last and last[1:] == (v, it) == (v, HOLD):
                continue
            last = (f, v, it)
            k.append(last)
        return f'<curve type="1" default="1" value="{k[0][1]:.6g}"><numberOfKeypoints>{len(k)}</numberOfKeypoints>' + ''.join(
            f'<keypoint interpolation="{it}" flags="32"><time>{s.t(f)}</time><value>{v:.6g}</value></keypoint>' for f, v, it in k) + '</curve>'

    def num(s, name, pid, val):
        if isinstance(val, list):
            return f'<parameter name="{name}" id="{pid}" flags="8589934608">{s.curve(val)}</parameter>'
        return f'<parameter name="{name}" id="{pid}" flags="8589934608" default="0" value="{val:.6g}"/>'

    def retime(s, a, b, seconds, count):
        """動画と音声は「何コマ目を出すか」の直線が要る"""
        def line(flags):
            return (f'<numberOfKeypoints>2</numberOfKeypoints><keypoint interpolation="1" flags="{flags}"><time>{s.t(a)}</time><value>1</value></keypoint>'
                    f'<keypoint interpolation="1" flags="{flags}"><time>{s.t(a + round(seconds * s.fps))}</time><value>{count + 1:.6g}</value></keypoint></curve></parameter>')
        return (f'<parameter name="Retime Value" id="{b[0]}" flags="{b[1]}"><curve type="1" default="1" value="1" round="0" retimingExtrapolation="1">{line(0)}'
                f'<parameter name="Retime Value Cache" id="{b[2]}" flags="{b[3]}"><curve type="1" default="1" value="1">{line(128)}')

    def clip(s, path, out, w=0, h=0, seconds=0, alpha=0):
        path = Path(path).resolve()
        if path in s.media:
            return s.media[path]
        i = s.media[path] = s.new()
        try:
            url = f'<relativeURL>{quote(path.relative_to(out.resolve().parent).as_posix())}</relativeURL>'
        except ValueError:
            url = f'<pathURL>file://{quote(path.as_posix())}</pathURL>'
        end = s.timing(0, max(1, round(seconds * s.fps))) if seconds else '<timing in="0 1 1 0" out="0 1 1 0" offset="0 1 1 0"/>'
        s.clips.append(f'''<clip name={quoteattr(path.stem)} id="{i}">{url}<missingWidth>{w}</missingWidth><missingHeight>{h}</missingHeight>
<missingDuration>{seconds or 1 / 30:.9g}</missingDuration><creationDuration>{round(seconds * s.fps)}</creationDuration><mediaID></mediaID><flags>0</flags>{end}
<foldFlags>0</foldFlags><baseFlags>524305</baseFlags><parameter name="Properties" id="1" flags="8589938704"/><parameter name="Object" id="2" flags="8589938704">
<parameter name="Alpha Type" id="100" flags="8589938706"><parameter name="Alpha Type" id="101" flags="8590000130" default="0" value="{alpha}"/></parameter>
<parameter name="Fixed Width" id="114" flags="12901711872" default="{w}" value="{w}"/><parameter name="Fixed Height" id="115" flags="12901711872" default="{h}" value="{h}"/>
<parameter name="Missing Is Still" id="128" flags="8589934610" default="0" value="{int(not seconds)}"/></parameter></clip>''')
        return i

    def image(s, name, clip, w, h, x=0, y=0, sx=1, sy=1, rot=0, a=0, b=None, video=None):
        ret = s.retime(a, (304, 8590066066, 319, 8590065810), *video) if video else ''
        return f'''<scenenode name={quoteattr(name)} id="{s.new()}" factoryID="4" version="5"><validTracks>1</validTracks><aspectRatio>1</aspectRatio><flags>0</flags>{s.timing(a, b)}
<foldFlags>16384</foldFlags><baseFlags>524304</baseFlags><parameter name="Properties" id="1" flags="8589938704"><parameter name="Transform" id="100" flags="8589938704">
<parameter name="Position" id="101" flags="8589938704"><foldFlags>15</foldFlags>{s.num('X', 1, x)}{s.num('Y', 2, y)}</parameter>
<parameter name="Rotation" id="109" flags="8589938704"><foldFlags>15</foldFlags>{s.num('Z', 3, rot)}</parameter>
<parameter name="Scale" id="105" flags="8589938704"><foldFlags>15</foldFlags>{s.num('X', 1, sx)}{s.num('Y', 2, sy)}</parameter></parameter>
<parameter name="Media" id="324" flags="8589938704"><foldFlags>4</foldFlags><parameter name="Source Media" id="300" flags="81604444176" default="{clip}" value="{clip}"/></parameter>{ret}</parameter>
<parameter name="Object" id="2" flags="8589938704"><parameter name="Width" id="313" flags="8589934610" default="1" value="{w}"/><parameter name="Height" id="314" flags="8589934610" default="1" value="{h}"/></parameter></scenenode>'''

    def audio(s, name, clip, seconds):
        tail = f'<flags>0</flags>{s.timing()}<foldFlags>0</foldFlags><baseFlags>524304</baseFlags><parameter name="Properties" id="1" flags="8589938704"/><parameter name="Object" id="2" flags="8589938704"/>'
        return f'''<audio name="Audio Layer" id="{s.new()}"><audioTrack name={quoteattr(name)} id="{s.new()}"><flags>0</flags>{s.timing()}<foldFlags>16384</foldFlags><baseFlags>524304</baseFlags>
<parameter name="Properties" id="1" flags="8589938704"><parameter name="Media" id="104" flags="77326254096" default="0" value="{clip}"/>{s.retime(0, (109, 8590065682, 110, 8590065682), seconds, seconds * s.fps)}</parameter>
<parameter name="Object" id="2" flags="8589938704"/></audioTrack><scenenode name="Master" id="{s.new()}" factoryID="3" version="5">{tail}</scenenode>{tail}</audio>'''

    def build(s, layers, audio):
        fac = ''.join(f'<factory id="{i}" uuid="{u}"><description>{d}</description><manufacturer>Apple</manufacturer><version>1</version></factory>' for i, d, u in (
            (1, 'Channel', '46c844a813d311d8a438000a95af9f7e'), (2, 'Widget', '65cb4dc9d4504fa281921f5f751fba06'), (3, 'Master', '6b337e9c21aa11d7a08700039375d2ba'),
            (4, 'Image', '66fc0d6af6a911d6a7a7000393670732'), (5, 'Project', '7d468273c013498e9806a0d7bc32fddf')))
        rng, grp = f'offset="0 1 1 0" duration="{s.t(s.n)}"', s.new()
        props = '<parameter name="Properties" id="1" flags="8589938704"/><parameter name="Object" id="2" flags="8589938704"/>'
        plain = f'<flags>0</flags>{s.timing()}<foldFlags>0</foldFlags><baseFlags>16</baseFlags>{props}'
        x = f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE ozxmlscene>
<ozml version="5.7">
<displayversion>5.2.3</displayversion>{fac}<build></build><description></description><scene><sceneSettings><width>{s.w}</width><height>{s.h}</height><duration>{s.n}</duration>
<shouldOverrideFCDuration>0</shouldOverrideFCDuration><frameRate>{s.fps}</frameRate><NTSC>0</NTSC><channels>4</channels><pixelAspectRatio>1</pixelAspectRatio>
<backgroundColor red="0" green="0" blue="0" alpha="1"/><audioChannels>2</audioChannels><audioBitsPerSample>32</audioBitsPerSample><fieldRenderingMode>0</fieldRenderingMode>
<motionBlurSamples>8</motionBlurSamples><motionBlurDuration>1</motionBlurDuration><startTimecode>0</startTimecode><presetPath></presetPath><backgroundMode>0</backgroundMode>
<reflectionRecursionLimit>2</reflectionRecursionLimit><glyphOSCMode>0</glyphOSCMode><animateFlag>0</animateFlag><parameterColorSpaceID>3</parameterColorSpaceID><savePreviewMovie>0</savePreviewMovie></sceneSettings>
<publishSettings><version>2</version></publishSettings><currentFrame>0 1 1 0</currentFrame><activeLayer>{grp}</activeLayer><timeRange {rng}/><playRange {rng}/><flags>1</flags><audioTracks>{int(bool(audio))}</audioTracks>
<timemarkerset/><guideset/><curvesets selected="1"/><scenenode name="Project" id="{s.new()}" factoryID="5" version="5"><scenenode name="Widget" id="{s.new()}" factoryID="2" version="5">{plain}</scenenode>{plain}</scenenode>
<layer name="音MAD" id="{grp}">{''.join(layers)}<aspectRatio>1</aspectRatio><flags>0</flags>{s.timing()}<foldFlags>0</foldFlags><baseFlags>524304</baseFlags>{props}</layer>{audio}
<footage name="Media Layer" id="{s.new()}">{''.join(s.clips)}<flags>0</flags>{s.timing()}<foldFlags>0</foldFlags><baseFlags>524304</baseFlags>{props}</footage></scene>
</ozml>
'''
        # Motionは1行に詰めたXMLを読めない（空のプロジェクトになる）ので、タグごとに改行する
        x = re.sub(r'>\s*<(?!/)', '>\n<', x)
        return re.sub(r'(</\w+>|/>)\s*(?=</)', r'\1\n', x)


# ---------- 音 → 動き
def motion(doc, notes, move, size, pop, y0, lift):
    """notes: [(コマ, 高さ)] → image() に渡す値"""
    last = doc.n
    signs = {'左右': [(1, 1), (-1, 1)], '上下': [(1, 1), (1, -1)], '4方向': [(1, 1), (-1, 1), (-1, -1), (1, -1)], '回転': [(1, 1)]}[move]

    def flip(axis):
        return [(f, size * signs[i % len(signs)][axis], HOLD) for i, (f, _) in enumerate(notes)]

    def bounce():
        k = []
        for i, (f, _) in enumerate(notes):
            gap = (notes[i + 1][0] if i + 1 < len(notes) else last) - f
            if gap > 2:
                k += [(f, size * (1 + pop), POP), (f + min(8, gap - 1), size, HOLD)]
            else:
                k.append((f, size, HOLD))
        return k

    hop = bounce() if pop else size
    out = {'左右': dict(sx=flip(0), sy=hop), '上下': dict(sx=hop, sy=flip(1)), '4方向': dict(sx=flip(0), sy=flip(1)), '回転': dict(sx=hop, sy=hop)}[move]
    if move == '回転':
        out['rot'] = [(f, -math.pi / 2 * (i % 4), HOLD) for i, (f, _) in enumerate(notes)]
    lo, hi = min(p for _, p in notes), max(p for _, p in notes)
    out['y'] = [(f, y0 + ((p - lo) / (hi - lo) * 2 - 1) * lift, HOLD) for f, p in notes] if lift and hi > lo else y0
    return out


def probe(path):
    import json, subprocess
    j = json.loads(subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'stream=codec_type,width,height,nb_frames:format=duration', '-of', 'json', path],
                                  capture_output=True, text=True, check=True).stdout)
    v = next((x for x in j['streams'] if x['codec_type'] == 'video'), {})
    return float(j['format']['duration']), v.get('width', 0), v.get('height', 0), int(v.get('nb_frames') or 0)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('midi')
    ap.add_argument('--list', action='store_true', help='トラックの一覧だけ出す')
    ap.add_argument('--part', action='append', help='トラック:動き[:画像]（書いた順に左上から並ぶ）')
    ap.add_argument('--image', help='使う画像（背景が透明なPNG）')
    ap.add_argument('--audio', help='曲の音声')
    ap.add_argument('--intro', help='最初の音が鳴るまで全画面で流す動画')
    ap.add_argument('--offset', type=float, default=0, help='MIDIの頭が、音声の何拍目か')
    ap.add_argument('--bpm', type=float, help='MIDIにテンポが無いとき')
    ap.add_argument('--pop', type=float, default=.12, help='音の頭で弾む大きさ（0で無し）')
    ap.add_argument('--fps', type=int, default=60)
    ap.add_argument('--size', default='1920x1080')
    ap.add_argument('-o', '--out', default='out.motn')
    a = ap.parse_args()

    tracks, beat = read_midi(a.midi, a.bpm)
    if a.list:
        print(f'BPM {60 / beat:.6g}')
        for i, (n, x) in enumerate(tracks, 1):
            print(f'{i}: {n}  {len(x)}音  {x[0][0]:.2f}〜{x[-1][0]:.2f}秒')
        return
    parts = []
    for i, spec in enumerate(a.part or [f'{i}:{MOVES[(0, 1, 3, 2)[(i - 1) % 4]]}' for i in range(1, len(tracks) + 1)]):
        key, move, *img = spec.split(':', 2)
        tr = next((t for j, t in enumerate(tracks, 1) if key in (str(j), t[0])), None) or sys.exit(f'トラック「{key}」がありません。--list で確認してください')
        move, *opt = move.split('+')
        if move not in MOVES or set(opt) - {'音程'}:
            sys.exit(f'動き「{spec}」が分かりません。{" / ".join(MOVES)}（+音程）から選んでください')
        pic = img[0] if img else a.image or sys.exit('--image で画像を指定してください')
        parts.append((tr, move, bool(opt), pic))

    W, H = map(int, a.size.split('x'))
    shift = a.offset * beat
    length = probe(a.audio)[0] if a.audio else max(t for (_, x), *_ in parts for t, _ in x) + shift + 2
    doc, out = Doc(W, H, a.fps, math.ceil(length * a.fps)), Path(a.out)
    (out.parent / 'Media').mkdir(parents=True, exist_ok=True)

    cols = math.ceil(math.sqrt(len(parts)))
    rows = math.ceil(len(parts) / cols)
    pw, ph = W / cols, H / rows
    bg, layers, first, total = Image.new('RGB', (W, H), PANELS[0]), [], doc.n, 0
    for i, ((name, x), move, pitch, pic) in enumerate(parts):
        c, r = i % cols, i // cols
        ImageDraw.Draw(bg).rectangle([c * pw, r * ph, (c + 1) * pw - 1, (r + 1) * ph - 1], fill=PANELS[i % len(PANELS)])
        notes = sorted({round((t + shift) * a.fps): p for t, p in x}.items())
        iw, ih = Image.open(pic).size
        size = min(ph * (.66 if pitch else .74) / (math.hypot(iw, ih) * .88 if move == '回転' else ih), pw * .8 / iw)
        y0 = H / 2 - (r + .5) * ph
        k = motion(doc, notes, move, size, a.pop, y0, ph * .09 if pitch else 0)
        layers.append(doc.image(f'{name}（{move}・{len(notes)}音）', doc.clip(pic, out, iw, ih, alpha=ALPHA), iw, ih, x=(c + .5) * pw - W / 2, **k))
        first, total = min(first, notes[0][0]), total + len(notes)
    if a.intro:
        sec, vw, vh, n = probe(a.intro)
        layers.insert(0, doc.image('イントロ動画', doc.clip(a.intro, out, vw, vh, sec), vw, vh, sx=min(W / vw, H / vh), sy=min(W / vw, H / vh), b=first, video=(sec, n)))
    bgp = out.parent / 'Media' / f'{out.stem}_背景.png'
    bg.save(bgp)
    layers.append(doc.image('背景', doc.clip(bgp, out, W, H), W, H))
    snd = doc.audio(Path(a.audio).stem, doc.clip(a.audio, out, seconds=length), length) if a.audio else ''
    out.write_text(doc.build(layers, snd), encoding='utf8')
    print(f'{out}: レイヤー{len(layers)}枚 / 反転{total}回 / {doc.n}コマ({a.fps}fps)')


if __name__ == '__main__':
    main()
