// OMShared.h — CPU側と描画側（Metal）で同じ並びを使う型。OMGpu.m の中のMSLと順番を揃えること
#import <simd/simd.h>

typedef struct {
    vector_float4 dst;      // 出力タイル 左,下,幅,高さ（ピクセル）
    vector_float4 src;      // 入力タイル 左,下,幅,高さ
    vector_float4 srcImg;   // 入力画像全体
    vector_float2 offset;   // 中心からのずらし（ピクセル）
    vector_float2 scale;    // 拡大率（負なら反転）
    float angle, flash, hue, alpha;
    int dstTop, srcTop;     // 1 = 先頭行が画像の上
    float unit;             // 図形の座標1あたりのピクセル（＝画像の高さ）
    float pad;
} OMUniforms;

typedef struct {
    vector_float2 center;   // 画面中心が0、高さ1の座標
    vector_float2 half_;    // 半分の大きさ
    vector_float4 color;
    float angle, kind, line, pad; // kind: 0丸 1輪 2四角 3三角 4星 5放射線
} OMShape;
