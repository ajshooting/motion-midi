# /// script
# requires-python = ">=3.11"
# dependencies = ["mido", "pillow"]
# ///
"""プラグイン入りのMotionプロジェクトを書き出す（見本と動作確認用）。キーフレームは1つも打たない"""
import argparse, base64
from pathlib import Path

from midi2motion import ALPHA, Doc, probe

FILTER, GEN = '21C1C8BA-F8C6-435F-A8FC-75FC569E8FA9', '31A9B3E1-6763-478A-B0B9-293383FB4324'
F = 'flags="8589934608"'
GROUPS = {10: ('動き', range(11, 18)), 20: ('見た目', range(21, 25)), 30: ('使う音をしぼる', range(31, 34)), 50: ('図形', range(51, 62))}
LR, UD, FOUR, ROT, SPIN, NONE = range(6)


def params(midi, info, **v):
    """p4=1 のように番号で値を渡す"""
    v = {int(k[1:]): x for k, x in v.items()}
    num = lambda i: f'<parameter name="p{i}" id="{i}" {F} default="0" value="{v[i]:g}"/>'
    s = f'<parameter name="曲の名前" id="2" flags="8589934610"><text>{info}</text></parameter><parameter name="MIDIデータ" id="3" flags="8589934610"><text>{midi}</text></parameter>'
    s += ''.join(num(i) for i in v if i < 10)
    for g, (name, ids) in GROUPS.items():
        if inner := ''.join(num(i) for i in v if i in ids):
            s += f'<parameter name="{name}" id="{g}" flags="8589938704">{inner}</parameter>'
    return s


class PDoc(Doc):
    def filt(s, body, a=0, b=None):
        return f'<filter name="MIDIで動かす" id="{s.new()}" factoryID="6" pluginUUID="{FILTER}" pluginVersion="1" pluginName="MIDIで動かす" pluginDynamicParams="0">{s.timing(a, b)}<baseFlags>8589934608</baseFlags>{body}</filter>'

    def gen(s, name, body, a=0, b=None):
        return f'''<scenenode name="{name}" id="{s.new()}" factoryID="7" pluginUUID="{GEN}" pluginVersion="1" pluginName="MIDIで図形" version="5"><aspectRatio>1</aspectRatio><flags>0</flags>{s.timing(a, b)}
<foldFlags>16384</foldFlags><baseFlags>524304</baseFlags><parameter name="Properties" id="1" flags="8589938704"/><parameter name="Object" id="2" flags="8589938704"><parameter name="MIDIで図形" id="1" flags="8589938704">
<parameter name="Width" id="300" flags="12901679120" default="1920" value="{s.w}"/><parameter name="Height" id="301" flags="12901679120" default="1080" value="{s.h}"/>{body}</parameter></parameter></scenenode>'''

    def build(s, layers, audio, frame=0):
        x = super().build(layers, audio).replace('<build>', ''.join(f'<factory id="{i}" uuid="{u}">\n<description>{d}</description>\n<manufacturer>Apple</manufacturer>\n<version>1</version>\n</factory>\n' for i, u, d in (
            (6, 'deca4859b16011d7a12d0003936f6f92', 'ProPlugin Filter'), (7, '615c4bf6406511d88802000a95af90f2', 'Generator'))) + '<build>', 1)
        return x.replace('<currentFrame>0 1 1 0<', f'<currentFrame>{s.t(frame)}<', 1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('midi'); ap.add_argument('audio'); ap.add_argument('-o', '--out', required=True)
    ap.add_argument('--frame', type=int, default=0); ap.add_argument('--test', default='')
    a = ap.parse_args()
    raw, out = Path(a.midi).read_bytes(), Path(a.out)
    midi, info, media = base64.b64encode(raw).decode(), Path(a.midi).name, out.parent / 'Media'
    sec = probe(a.audio)[0]
    d, W, H = PDoc(1920, 1080, 60, round(sec * 60)), 1920, 1080
    bird, bg = d.clip(media / '鳥.png', out, 1016, 1292, alpha=ALPHA), d.clip(media / 'ALICE-ZONE_背景.png', out, W, H)
    P = lambda **v: params(midi, info, p5=8, **v)
    def put(name, i, size, body, **k):
        x = d.image(name, bird, 1016, 1292, x=(i % 2 * 2 - 1) * W / 4, y=(1 - i // 2 * 2) * H / 4, sx=size, sy=size, **k)
        return x.replace('</scenenode>', d.filt(body, **k) + '</scenenode>')
    if a.test == 'start':  # 途中から始まるレイヤーでも、音の位置がずれないか
        L = [put('途中から', 0, .3, P(p4=1, p11=LR), a=300), put('最初から', 1, .3, P(p4=1, p11=LR)),
             d.gen('途中から', P(p4=1, p51=0, p52=0, p53=3, p54=30), a=300).replace('<parameter name="Properties" id="1" flags="8589938704"/>', '<parameter name="Properties" id="1" flags="8589938704"><parameter name="Transform" id="100" flags="8589938704"><parameter name="Position" id="101" flags="8589938704">' + d.num('X', 1, -480) + d.num('Y', 2, -270) + '</parameter></parameter></parameter>'),
             d.gen('最初から', P(p4=1, p51=0, p52=0, p53=3, p54=30)).replace('<parameter name="Properties" id="1" flags="8589938704"/>', '<parameter name="Properties" id="1" flags="8589938704"><parameter name="Transform" id="100" flags="8589938704"><parameter name="Position" id="101" flags="8589938704">' + d.num('X', 1, 480) + d.num('Y', 2, -270) + '</parameter></parameter></parameter>')]
    elif a.test == 'empty':  # MIDIをまだ選んでいない状態
        L = [put('まだ', 0, .3, '<parameter name="p5" id="5" ' + F + ' default="0" value="8"/>'), put('まだ2', 1, .3, '')]
    elif a.test == 'roll':
        L = [d.gen('ピアノロール', P(p51=1)), d.gen('音の高さの棒', P(p51=2, p54=8))]
    else:
        L = [put('メロディ（左右に反転）', 0, .31, P(p4=1, p11=LR, p14=14)), put('コーラス（4方向に反転）', 1, .31, P(p4=2, p11=FOUR)),
             put('アルペジオ（回転）', 2, .31, P(p4=3, p11=ROT)), put('ベース（上下に反転）', 3, .31, P(p4=4, p11=UD)),
             d.gen('はじける図形', P(p54=16))]
    L.append(d.image('背景', bg, W, H))
    out.write_text(d.build(L, d.audio(Path(a.audio).stem, d.clip(a.audio, out, seconds=sec), sec), a.frame), encoding='utf8')
    print(out, len(L), 'レイヤー')


main()
