#import "OMGpu.h"

// Metal Toolchain（別途ダウンロード）が無くてもビルドできるよう、ソースのまま持って起動時にコンパイルする
static NSString *const kSource = @R"MSL(
#include <metal_stdlib>
using namespace metal;
struct U { float4 dst, src, srcImg; float2 offset, scale; float angle, flash, hue, alpha; int dstTop, srcTop; float unit, pad; };
struct S { float2 center, half_; float4 color; float angle, kind, line, pad; };
struct V { float4 pos [[position]]; float2 p; float2 q; uint id [[flat]]; };

static float2 rot(float2 v, float a) { float c = cos(a), s = sin(a); return float2(c * v.x - s * v.y, s * v.x + c * v.y); }

// ---- レイヤーを動かす
vertex V layer_v(uint i [[vertex_id]], constant U &u [[buffer(0)]]) {
    float2 n = float2(i & 1, i >> 1); V o;
    o.pos = float4(n * 2 - 1, 0, 1); o.id = 0; o.q = n;
    o.p = u.dst.xy + u.dst.zw * float2(n.x, u.dstTop ? n.y : 1 - n.y);
    return o;
}
fragment float4 layer_f(V in [[stage_in]], constant U &u [[buffer(0)]], texture2d<float> tex [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_zero, coord::normalized);
    float2 mid = u.srcImg.xy + u.srcImg.zw * .5;
    float2 q = rot(in.p - mid - u.offset, -u.angle) / u.scale;
    float2 uv = (mid + q - u.src.xy) / u.src.zw;
    if (u.srcTop) uv.y = 1 - uv.y;
    float4 c = tex.sample(s, uv);
    if (u.hue != 0) { // 明るさを保って色相だけ回す
        float y = dot(c.rgb, float3(.299, .587, .114)), i = dot(c.rgb, float3(.5959, -.2746, -.3213)), q2 = dot(c.rgb, float3(.2115, -.5227, .3112));
        float2 k = rot(float2(i, q2), u.hue);
        c.rgb = clamp(float3(y + .956 * k.x + .619 * k.y, y - .272 * k.x - .647 * k.y, y - 1.106 * k.x + 1.703 * k.y), 0, c.a);
    }
    c.rgb = mix(c.rgb, float3(c.a), u.flash);
    return c * u.alpha;
}

// ---- 図形
vertex V shape_v(uint i [[vertex_id]], uint n [[instance_id]], constant U &u [[buffer(0)]], constant S *shapes [[buffer(1)]]) {
    constant S &s = shapes[n]; V o; float2 m = float2(i & 1, i >> 1) * 2 - 1;
    float pad = 2 / u.unit;
    o.q = m * (s.half_ + pad); o.id = n;
    float2 mid = u.srcImg.xy + u.srcImg.zw * .5;
    float2 px = mid + (s.center + rot(o.q, s.angle)) * u.unit;
    float2 t = (px - u.dst.xy) / u.dst.zw * 2 - 1;
    o.pos = float4(t.x, u.dstTop ? t.y : -t.y, 0, 1); o.p = px;
    return o;
}
static float star(float2 p, float r) { // 5つ角の星
    const float2 a = float2(.809016994, -.587785252), b = float2(-a.x, a.y);
    p.x = abs(p.x); p -= 2 * max(dot(a, p), 0.) * a; p -= 2 * max(dot(b, p), 0.) * b; p.x = abs(p.x); p.y -= r;
    float2 ba = .42 * float2(-a.y, a.x) - float2(0, 1); float h = clamp(dot(p, ba) / dot(ba, ba), 0., r);
    return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}
fragment float4 shape_f(V in [[stage_in]], constant U &u [[buffer(0)]], constant S *shapes [[buffer(1)]]) {
    constant S &s = shapes[in.id]; float2 p = in.q, h = s.half_; float d, r = min(h.x, h.y); int k = int(s.kind);
    if (k == 0) d = length(p) - r;
    else if (k == 1) d = abs(length(p) - r + s.line * .5) - s.line * .5;
    else if (k == 3) { float2 t = float2(abs(p.x), p.y + r * .5); d = max(t.x * .866025 + t.y * .5 - r * .75, -t.y); }
    else if (k == 4) d = star(p, r);
    else if (k == 5) { // 放射線12本
        float a = atan2(p.y, p.x), w = M_PI_F / 6; a -= w * round(a / w); float2 t = length(p) * float2(cos(a), sin(a));
        d = max(abs(t.y) - s.line * .5, max(r * (1 - s.pad) - t.x, t.x - r)); }
    else { float2 e = abs(p) - h + s.line; d = length(max(e, 0)) + min(max(e.x, e.y), 0.) - s.line; } // 角丸の四角
    return s.color * clamp(.5 - d * u.unit, 0., 1.) ;
}
)MSL";

@implementation OMGpu { NSMutableDictionary *_pipes; id<MTLLibrary> _lib; }

+ (OMGpu *)gpuWithRegistryID:(uint64_t)rid
{
    static NSMutableDictionary<NSNumber *, OMGpu *> *all; static dispatch_once_t once;
    dispatch_once(&once, ^{ all = [NSMutableDictionary dictionary]; });
    @synchronized (all) {
        OMGpu *g = all[@(rid)]; if (g) return g;
        for (id<MTLDevice> d in MTLCopyAllDevices()) if (d.registryID == rid) {
            NSError *e = nil; g = [OMGpu new]; g->_device = d; g->_queue = [d newCommandQueue]; g->_pipes = [NSMutableDictionary dictionary];
            g->_lib = [d newLibraryWithSource:kSource options:nil error:&e];
            if (!g->_lib) { NSLog(@"[OtoMAD MIDI] 描画コードのコンパイルに失敗: %@", e); return nil; }
            return all[@(rid)] = g;
        }
    }
    return nil;
}

- (id<MTLRenderPipelineState>)pipeline:(NSString *)name format:(MTLPixelFormat)format
{
    NSString *key = [NSString stringWithFormat:@"%@%lu", name, format];
    @synchronized (self) {
        id<MTLRenderPipelineState> p = _pipes[key]; if (p) return p;
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [_lib newFunctionWithName:[name stringByAppendingString:@"_v"]];
        d.fragmentFunction = [_lib newFunctionWithName:[name stringByAppendingString:@"_f"]];
        d.colorAttachments[0].pixelFormat = format;
        if ([name isEqual:@"shape"]) { // 透明度を掛け済みの色を重ねる
            d.colorAttachments[0].blendingEnabled = YES;
            d.colorAttachments[0].sourceRGBBlendFactor = d.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[0].destinationRGBBlendFactor = d.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
        NSError *e = nil; p = [_device newRenderPipelineStateWithDescriptor:d error:&e];
        if (!p) { NSLog(@"[OtoMAD MIDI] %@ の準備に失敗: %@", name, e); return nil; }
        return _pipes[key] = p;
    }
}
@end
