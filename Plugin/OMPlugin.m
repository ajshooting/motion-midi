// OMPlugin.m — Motionに出る2つの道具。
//   OMFilter    「MIDIで動かす」: かけたレイヤーを、音に合わせて反転・回転・弾ませる
//   OMGenerator 「MIDIで図形」  : 音に合わせて図形やピアノロールを描く
#import <AppKit/AppKit.h>
#import <FxPlug/FxPlugSDK.h>
#import <IOSurface/IOSurfaceObjC.h>
#import "OMDropView.h"
#import "OMGpu.h"
#import "OMShared.h"
#import "OMSong.h"

// 番号は保存済みプロジェクトとの対応に使われるので、後から変えない
enum {
    P_DROP = 1, P_INFO, P_DATA, P_TRACK, P_OFFSET, P_BPM,
    G_MOVE = 10, P_MOVE, P_POP, P_POPTIME, P_PITCHY, P_PITCHX, P_SWAY, P_GLIDE,
    G_LOOK = 20, P_GATE, P_FLASH, P_HUE, P_VEL,
    G_PICK = 30, P_LOW, P_HIGH, P_EVERY,
    G_KEYS = 40, P_BAKE, P_KFLIP, P_KPOP, P_KPITCH, P_KVEL, P_KCOUNT,
    G_SHAPE = 50, P_KIND, P_FORM, P_PLACE, P_SIZE, P_LIFE, P_COLORBY, P_BEATS, P_COL1, P_COL2, P_COL3, P_COL4,
};
enum { MOVE_LR, MOVE_UD, MOVE_FOUR, MOVE_ROT, MOVE_SPIN, MOVE_NONE };
enum { KIND_BURST, KIND_ROLL, KIND_BARS };
#define MAX_SHAPES 1500

static NSError *fail(NSString *m) { return [NSError errorWithDomain:FxPlugErrorDomain code:kFxError_ThirdPartyDeveloperStart + 1 userInfo:@{NSLocalizedDescriptionKey: m}]; }
static BOOL huge(FxRect r) { return (double)r.right - r.left > 32768 || (double)r.top - r.bottom > 32768; }
static vector_float4 box(FxRect r) { return simd_make_float4(r.left, r.bottom, r.right - r.left, r.top - r.bottom); }
static double easeOut(double u) { u = MIN(1, MAX(0, u)); return 1 - (1 - u) * (1 - u) * (1 - u); }

// 自作の欄には「値」が要る決まりなので、空の値を持たせる。中身は文字の項目（P_INFO, P_DATA）のほうに入れる
@interface OMEmpty : NSObject <NSSecureCoding, NSCopying, FxCustomParameterInterpolation_v2>
@end
@implementation OMEmpty
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInt:1 forKey:@"v"]; }
- (id)copyWithZone:(NSZone *)z { return [OMEmpty new]; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:OMEmpty.class]; }
- (NSUInteger)hash { return 1; }
- (NSObject<NSSecureCoding, NSCopying> *)interpolateBetween:(NSObject<NSSecureCoding, NSCopying> *)b withWeight:(float)w { return [OMEmpty new]; }
@end

@interface OMBase : NSObject <FxTileableEffect, FxCustomParameterViewHost_v2>
@property (strong) id<PROAPIAccessing> api;
@property (weak) OMDropView *view;
@end

@implementation OMBase

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)api { if ((self = [super init])) _api = api; return self; }
- (BOOL)isGenerator { return NO; }

- (BOOL)properties:(NSDictionary **)p error:(NSError **)e
{
    *p = @{ kFxPropertyKey_MayRemapTime: @NO, kFxPropertyKey_VariesWhenParamsAreStatic: @YES,
            kFxPropertyKey_PixelTransformSupport: @(kFxPixelTransform_ScaleTranslate),
            kFxPropertyKey_ChangesOutputSize: @(![self isGenerator]),
            kFxPropertyKey_DesiredProcessingColorInfo: @(kFxImageColorInfo_RGB_GAMMA_VIDEO) };
    return YES;
}

#pragma mark 設定項目

- (void)addMidi:(id<FxParameterCreationAPI_v5>)a
{
    FxParameterFlags fixed = kFxParameterFlag_NOT_ANIMATABLE;
    [a addCustomParameterWithName:@"MIDI" parameterID:P_DROP defaultValue:[OMEmpty new] parameterFlags:fixed | kFxParameterFlag_CUSTOM_UI | kFxParameterFlag_USE_FULL_VIEW_WIDTH];
    [a addStringParameterWithName:@"曲の名前" parameterID:P_INFO defaultValue:@"" parameterFlags:fixed | kFxParameterFlag_HIDDEN];
    [a addStringParameterWithName:@"MIDIデータ" parameterID:P_DATA defaultValue:@"" parameterFlags:fixed | kFxParameterFlag_HIDDEN];
    NSMutableArray *t = [NSMutableArray arrayWithObject:@"すべて"]; for (int i = 1; i <= 32; i++) [t addObject:[NSString stringWithFormat:@"%d", i]];
    [a addPopupMenuWithName:@"トラック" parameterID:P_TRACK defaultValue:0 menuEntries:t parameterFlags:fixed];
    [self slider:a :@"MIDIの開始（拍）" :P_OFFSET :0 :-10000 :10000 :0 :32 :.25 :fixed];
    [self slider:a :@"テンポ（0＝MIDIのまま）" :P_BPM :0 :0 :999 :0 :240 :1 :fixed];
}

- (void)slider:(id<FxParameterCreationAPI_v5>)a :(NSString *)name :(UInt32)pid :(double)def :(double)lo :(double)hi :(double)slo :(double)shi :(double)step :(FxParameterFlags)f
{ [a addFloatSliderWithName:name parameterID:pid defaultValue:def parameterMin:lo parameterMax:hi sliderMin:slo sliderMax:shi delta:step parameterFlags:f]; }

- (void)addPick:(id<FxParameterCreationAPI_v5>)a
{
    FxParameterFlags fixed = kFxParameterFlag_NOT_ANIMATABLE;
    [a startParameterSubGroup:@"使う音をしぼる" parameterID:G_PICK parameterFlags:kFxParameterFlag_COLLAPSED];
    [a addIntSliderWithName:@"一番低い音" parameterID:P_LOW defaultValue:0 parameterMin:0 parameterMax:127 sliderMin:0 sliderMax:127 delta:1 parameterFlags:fixed];
    [a addIntSliderWithName:@"一番高い音" parameterID:P_HIGH defaultValue:127 parameterMin:0 parameterMax:127 sliderMin:0 sliderMax:127 delta:1 parameterFlags:fixed];
    [a addIntSliderWithName:@"何音ごとに動くか" parameterID:P_EVERY defaultValue:1 parameterMin:1 parameterMax:64 sliderMin:1 sliderMax:16 delta:1 parameterFlags:fixed];
    [a endParameterSubGroup];
}

- (void)addOwn:(id<FxParameterCreationAPI_v5>)a {}

- (BOOL)addParametersWithError:(NSError **)e
{
    id<FxParameterCreationAPI_v5> a = [_api apiForProtocol:@protocol(FxParameterCreationAPI_v5)];
    if (!a) { if (e) *e = fail(@"設定項目を作れません"); return NO; }
    [self addMidi:a]; [self addOwn:a]; [self addPick:a];
    return YES;
}

#pragma mark MIDIの読み込み

- (NSSet<Class> *)classesForCustomParameterID:(UInt32)pid { return [NSSet setWithObject:OMEmpty.class]; }

- (NSView *)createViewForParameterID:(UInt32)pid NS_RETURNS_RETAINED
{
    OMDropView *v = [[OMDropView alloc] initWithFrame:NSMakeRect(0, 0, 220, 50)]; _view = v;
    __weak OMBase *me = self; v.picked = ^(NSURL *u) { [me load:u]; };
    dispatch_async(dispatch_get_main_queue(), ^{ [me showSong]; });
    return v;
}

// 値を読み書きするときは、Motionに前後を知らせる必要がある
- (void)act:(void (^)(void))work
{
    id<FxCustomParameterActionAPI_v4> act = [_api apiForProtocol:@protocol(FxCustomParameterActionAPI_v4)];
    [act startAction:self]; work(); [act endAction:self];
}

- (void)showSong
{
    [self act:^{
        NSString *info = nil; id<FxParameterRetrievalAPI_v6> g = [self.api apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
        [g getStringParameterValue:&info fromParameter:P_INFO]; OMSong *song = [self song];
        self.view.song = song ? [NSString stringWithFormat:@"%@\n%@", info.length ? info : @"MIDI", song.summary] : @"";
    }];
}

- (void)load:(NSURL *)url
{
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *d = [NSData dataWithContentsOfURL:url options:0 error:NULL]; if (scoped) [url stopAccessingSecurityScopedResource];
    OMSong *song = d.length && d.length < 8 << 20 ? [OMSong songWithData:d] : nil;
    if (!song) { self.view.problem = d ? @"音の入ったMIDIではないようです" : @"ファイルを開けませんでした"; return; }
    [self act:^{
        id<FxParameterSettingAPI_v5> set = [self.api apiForProtocol:@protocol(FxParameterSettingAPI_v5)];
        [set setStringParameterValue:[d base64EncodedStringWithOptions:0] toParameter:P_DATA];
        [set setStringParameterValue:url.lastPathComponent toParameter:P_INFO];
    }];
    [self showSong];
}

- (BOOL)parameterChanged:(UInt32)pid atTime:(CMTime)t error:(NSError **)e
{
    if (pid == P_DATA || pid == P_INFO) { __weak OMBase *me = self; dispatch_async(dispatch_get_main_queue(), ^{ [me showSong]; }); } // 取り消し（⌘Z）にも追従
    return YES;
}

#pragma mark 値の読み取り

static double num(id<FxParameterRetrievalAPI_v6> g, UInt32 pid, CMTime t) { double v = 0; [g getFloatValue:&v fromParameter:pid atTime:t]; return v; }
static int whole(id<FxParameterRetrievalAPI_v6> g, UInt32 pid, CMTime t) { int v = 0; [g getIntValue:&v fromParameter:pid atTime:t]; return v; }

- (OMSong *)song { NSString *s = nil; id<FxParameterRetrievalAPI_v6> g = [_api apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)]; [g getStringParameterValue:&s fromParameter:P_DATA]; return [OMSong songWithBase64:s]; }

- (OMPick)pickAt:(CMTime)t
{
    id<FxParameterRetrievalAPI_v6> g = [_api apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
    return (OMPick){ whole(g, P_TRACK, t), whole(g, P_LOW, t), whole(g, P_HIGH, t), whole(g, P_EVERY, t), num(g, P_OFFSET, t), num(g, P_BPM, t) };
}

// プロジェクトの頭からの秒数。音の頭に一番近いコマで動くよう、半コマぶん先を見る
- (double)projectSeconds:(CMTime)t
{
    id<FxTimingAPI_v4> tm = [_api apiForProtocol:@protocol(FxTimingAPI_v4)]; CMTime line = t, frame = kCMTimeZero;
    [tm timelineTime:&line fromInputTime:t]; // Motionでは、途中から始まるレイヤーでもプロジェクトの時刻が来る
    [tm frameDuration:&frame];
    double s = CMTimeGetSeconds(line), f = CMTimeGetSeconds(frame);
    if (!isfinite(s)) s = CMTimeGetSeconds(t);
    return s + (isfinite(f) ? MIN(f, .1) * .5 : 0);
}

#pragma mark 描画の共通部分

- (BOOL)pluginState:(NSData **)st atTime:(CMTime)t quality:(FxQuality)q error:(NSError **)e { *st = [NSData data]; return YES; }
- (BOOL)destinationImageRect:(FxRect *)r sourceImages:(NSArray<FxImageTile *> *)src destinationImage:(FxImageTile *)dst pluginState:(NSData *)st atTime:(CMTime)t error:(NSError **)e { *r = dst.imagePixelBounds; return YES; }
- (BOOL)sourceTileRect:(FxRect *)r sourceImageIndex:(NSUInteger)i sourceImages:(NSArray<FxImageTile *> *)src destinationTileRect:(FxRect)dr destinationImage:(FxImageTile *)dst pluginState:(NSData *)st atTime:(CMTime)t error:(NSError **)e
{ FxRect s = src[i].imagePixelBounds; *r = huge(s) ? dr : s; return YES; }
- (BOOL)renderDestinationImage:(FxImageTile *)d sourceImages:(NSArray<FxImageTile *> *)s pluginState:(NSData *)st atTime:(CMTime)t error:(NSError **)e { return NO; }

- (BOOL)draw:(FxImageTile *)dst uniforms:(OMUniforms)u source:(FxImageTile *)src shapes:(NSData *)shapes error:(NSError **)e
{
    OMGpu *gpu = [OMGpu gpuWithRegistryID:dst.deviceRegistryID];
    id<MTLTexture> out = gpu ? [dst metalTextureForDevice:gpu.device] : nil, in = src && gpu ? [src metalTextureForDevice:gpu.device] : nil;
    id<MTLRenderPipelineState> pipe = out ? [gpu pipeline:src ? @"layer" : @"shape" format:out.pixelFormat] : nil;
    if (!pipe || (src && !in)) { if (e) *e = fail(@"GPUの準備に失敗しました"); return NO; }
    u.dst = box(dst.tilePixelBounds); u.dstTop = dst.imageOrigin == kFxImageOrigin_TOP_LEFT;
    id<MTLCommandBuffer> cb = [gpu.queue commandBuffer];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = out; pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0); pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> c = [cb renderCommandEncoderWithDescriptor:pass];
    [c setViewport:(MTLViewport){ 0, 0, u.dst.z, u.dst.w, -1, 1 }];
    [c setRenderPipelineState:pipe];
    [c setVertexBytes:&u length:sizeof u atIndex:0]; [c setFragmentBytes:&u length:sizeof u atIndex:0];
    NSUInteger n = 1;
    if (src) [c setFragmentTexture:in atIndex:0];
    else if ((n = shapes.length / sizeof(OMShape))) {
        id<MTLBuffer> b = [gpu.device newBufferWithBytes:shapes.bytes length:shapes.length options:MTLResourceStorageModeShared];
        [c setVertexBuffer:b offset:0 atIndex:1]; [c setFragmentBuffer:b offset:0 atIndex:1];
    }
    if (n) [c drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:n];
    [c endEncoding]; [cb commit]; [cb waitUntilScheduled];
    return YES;
}
@end

#pragma mark - フィルタ「MIDIで動かす」

typedef struct { float sx, sy, angle, ox, oy, flash, hue, alpha; } Pose; // ずらしは画像の高さ・幅に対する割合

@interface OMFilter : OMBase
@end
@implementation OMFilter

- (void)addOwn:(id<FxParameterCreationAPI_v5>)a
{
    FxParameterFlags f = kFxParameterFlag_DEFAULT, fixed = kFxParameterFlag_NOT_ANIMATABLE;
    [a startParameterSubGroup:@"動き" parameterID:G_MOVE parameterFlags:f];
    [a addPopupMenuWithName:@"音ごとの動き" parameterID:P_MOVE defaultValue:0 menuEntries:@[@"左右に反転", @"上下に反転", @"4方向に反転", @"90度ずつ回転", @"くるっと1回転", @"なし"] parameterFlags:fixed];
    [self slider:a :@"弾む（%）" :P_POP :12 :-100 :500 :0 :50 :1 :f];
    [self slider:a :@"弾む長さ（秒）" :P_POPTIME :.13 :.01 :5 :.02 :1 :.01 :f];
    [self slider:a :@"音の高さで上下（%）" :P_PITCHY :0 :-1000 :1000 :-100 :100 :1 :f];
    [self slider:a :@"音の高さで左右（%）" :P_PITCHX :0 :-1000 :1000 :-100 :100 :1 :f];
    [self slider:a :@"1音ごとに左右へ（%）" :P_SWAY :0 :-1000 :1000 :-100 :100 :1 :f];
    [self slider:a :@"移動にかける時間（秒）" :P_GLIDE :0 :0 :5 :0 :.5 :.01 :f];
    [a endParameterSubGroup];
    [a startParameterSubGroup:@"見た目" parameterID:G_LOOK parameterFlags:f];
    [a addToggleButtonWithName:@"鳴っている間だけ表示" parameterID:P_GATE defaultValue:NO parameterFlags:fixed];
    [self slider:a :@"白く光る（%）" :P_FLASH :0 :0 :100 :0 :100 :1 :f];
    [self slider:a :@"1音ごとに色相を回す（度）" :P_HUE :0 :-360 :360 :-180 :180 :1 :f];
    [self slider:a :@"音の強さを効かせる（%）" :P_VEL :0 :0 :100 :0 :100 :1 :f];
    [a endParameterSubGroup];
    [a startParameterSubGroup:@"ほかの設定を動かす（リンク用）" parameterID:G_KEYS parameterFlags:kFxParameterFlag_COLLAPSED];
    [a addPushButtonWithName:@"キーフレームに書き出す" parameterID:P_BAKE selector:@selector(bake) parameterFlags:f];
    [self slider:a :@"反転（1 / -1）" :P_KFLIP :1 :-1 :1 :-1 :1 :.01 :f];
    [self slider:a :@"弾み（1→0）" :P_KPOP :0 :0 :1 :0 :1 :.01 :f];
    [self slider:a :@"音の高さ（0〜1）" :P_KPITCH :0 :0 :1 :0 :1 :.01 :f];
    [self slider:a :@"音の強さ（0〜1）" :P_KVEL :0 :0 :1 :0 :1 :.01 :f];
    [self slider:a :@"何音目か" :P_KCOUNT :0 :0 :100000 :0 :500 :1 :f];
    [a endParameterSubGroup];
}

- (Pose)poseAt:(CMTime)rt
{
    Pose p = { 1, 1, 0, 0, 0, 0, 0, 1 };
    id<FxParameterRetrievalAPI_v6> g = [self.api apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
    OMSong *song = [self song]; if (!song) return p;
    NSData *ev = [song eventsFor:[self pickAt:rt]]; long n = ev.length / sizeof(OMNote); if (!n) return p;
    BOOL gate = NO; [g getBoolValue:&gate fromParameter:P_GATE atTime:rt];
    OMNow w = OMNowAt(ev, [self projectSeconds:rt]); int i = MAX(0, w.index), move = whole(g, P_MOVE, rt);
    BOOL started = w.index >= 0;
    double vel = 1 - num(g, P_VEL, rt) / 100 * (1 - w.strength);
    double left = started ? 1 - easeOut(w.since / MAX(.01, num(g, P_POPTIME, rt))) : 0; // 1→0
    double big = 1 + num(g, P_POP, rt) / 100 * left * vel;

    p.sx = p.sy = big;
    if (move == MOVE_LR) { p.sx = i % 2 ? -1 : 1; }
    if (move == MOVE_UD) { p.sy = i % 2 ? -1 : 1; }
    if (move == MOVE_FOUR) { int k = i % 4; p.sx *= k == 1 || k == 2 ? -1 : 1; p.sy *= k >= 2 ? -1 : 1; }
    if (move == MOVE_ROT) p.angle = -M_PI_2 * (i % 4);
    if (move == MOVE_SPIN) p.angle = 2 * M_PI * left;

    double go = num(g, P_GLIDE, rt), k = go > 0 && started ? easeOut(w.since / go) : 1;
    const OMNote *e = ev.bytes; double before = i > 0 ? OMNowAt(ev, e[i - 1].start).height : w.height;
    double h = before + (w.height - before) * k - .5, side = (i % 2 ? 1 : -1) * (i > 0 ? 2 * k - 1 : 1);
    p.oy = h * num(g, P_PITCHY, rt) / 100;
    p.ox = h * num(g, P_PITCHX, rt) / 100 + side * num(g, P_SWAY, rt) / 200;
    p.flash = num(g, P_FLASH, rt) / 100 * left * vel;
    p.hue = num(g, P_HUE, rt) * M_PI / 180 * i;
    p.alpha = gate && !w.sounding ? 0 : 1;
    return p;
}

- (BOOL)pluginState:(NSData **)st atTime:(CMTime)t quality:(FxQuality)q error:(NSError **)e
{ Pose p = [self poseAt:t]; *st = [NSData dataWithBytes:&p length:sizeof p]; return YES; }

static Pose poseFrom(NSData *d) { Pose p = { 1, 1, 0, 0, 0, 0, 0, 1 }; if (d.length >= sizeof p) [d getBytes:&p length:sizeof p]; return p; }

- (BOOL)destinationImageRect:(FxRect *)r sourceImages:(NSArray<FxImageTile *> *)src destinationImage:(FxImageTile *)dst pluginState:(NSData *)st atTime:(CMTime)t error:(NSError **)e
{
    if (!src.count) { if (e) *e = fail(@"元の画像がありません"); return NO; }
    FxRect s = src[0].imagePixelBounds; *r = s; if (huge(s)) return YES;
    Pose p = poseFrom(st); double w = s.right - s.left, h = s.top - s.bottom, c = fabs(cos(p.angle)), n = fabs(sin(p.angle));
    double a = fabs(p.sx) * w / 2, b = fabs(p.sy) * h / 2, hw = a * c + b * n, hh = a * n + b * c;
    double x = s.left + w / 2 + p.ox * w, y = s.bottom + h / 2 + p.oy * h;
    *r = (FxRect){ .left = floor(x - hw - .01), .bottom = floor(y - hh - .01), .right = ceil(x + hw + .01), .top = ceil(y + hh + .01) };
    return YES;
}

- (BOOL)renderDestinationImage:(FxImageTile *)d sourceImages:(NSArray<FxImageTile *> *)s pluginState:(NSData *)st atTime:(CMTime)t error:(NSError **)e
{
    if (!s.count) { if (e) *e = fail(@"元の画像がありません"); return NO; }
    Pose p = poseFrom(st); OMUniforms u = { 0 }; FxImageTile *src = s[0];
    FxRect img = huge(src.imagePixelBounds) ? src.tilePixelBounds : src.imagePixelBounds;
    u.src = box(src.tilePixelBounds); u.srcImg = box(img); u.srcTop = src.imageOrigin == kFxImageOrigin_TOP_LEFT;
    u.offset = simd_make_float2(p.ox * u.srcImg.z, p.oy * u.srcImg.w);
    u.scale = simd_make_float2(fabsf(p.sx) < 1e-4 ? 1e-4 : p.sx, fabsf(p.sy) < 1e-4 ? 1e-4 : p.sy);
    u.angle = p.angle; u.flash = p.flash; u.hue = p.hue; u.alpha = p.alpha; u.unit = 1;
    return [self draw:d uniforms:u source:src shapes:nil error:e];
}

// 音の情報をこのフィルタ自身の設定項目にキーフレームとして打つ。Motionの「リンク」でほかの項目につなげる
- (void)bake
{
    OMSong *song = [self song]; if (!song) { NSBeep(); return; }
    id<FxKeyframeAPI_v3> key = [self.api apiForProtocol:@protocol(FxKeyframeAPI_v3)];
    id<FxParameterSettingAPI_v5> set = [self.api apiForProtocol:@protocol(FxParameterSettingAPI_v5)];
    id<FxParameterRetrievalAPI_v6> g = [self.api apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
    id<FxTimingAPI_v4> tm = [self.api apiForProtocol:@protocol(FxTimingAPI_v4)];
    CMTime frame = kCMTimeZero; [tm frameDuration:&frame]; if (!CMTIME_IS_NUMERIC(frame) || frame.value <= 0) frame = CMTimeMake(1, 60);
    double f = CMTimeGetSeconds(frame); NSData *ev = [song eventsFor:[self pickAt:kCMTimeZero]]; const OMNote *e = ev.bytes; long n = ev.length / sizeof(OMNote);
    int pop = MAX(1, (int)round(num(g, P_POPTIME, kCMTimeZero) / f));
    for (UInt32 p = P_KFLIP; p <= P_KCOUNT; p++) [key removeAllKeyframesForParameter:p andChannel:0];
    void (^put)(UInt32, long, double, FxKeyframeSegmentStyle) = ^(UInt32 p, long at, double v, FxKeyframeSegmentStyle style) {
        FxKeyframe k = { .version = kFxKeyframe_CurrentVersion, .segmentStyle = style }; [tm inputTime:&k.time fromTimelineTime:CMTimeMultiply(frame, (int32_t)at)];
        [key addKeyframe:&k toParameter:p andChannel:0]; [set setFloatValue:v toParameter:p atTime:k.time];
    };
    for (long i = 0; i < n; i++) {
        long at = lround(e[i].start / f), next = i + 1 < n ? lround(e[i + 1].start / f) : at + pop + 1; OMNow w = OMNowAt(ev, e[i].start);
        put(P_KFLIP, at, i % 2 ? -1 : 1, kFxKeyframeSegmentStyle_Constant); put(P_KPITCH, at, w.height, kFxKeyframeSegmentStyle_Constant);
        put(P_KVEL, at, w.strength, kFxKeyframeSegmentStyle_Constant); put(P_KCOUNT, at, i + 1, kFxKeyframeSegmentStyle_Constant);
        put(P_KPOP, at, 1, kFxKeyframeSegmentStyle_Linear); if (next - at > 1) put(P_KPOP, MIN(at + pop, next - 1), 0, kFxKeyframeSegmentStyle_Constant);
    }
}
@end

#pragma mark - ジェネレータ「MIDIで図形」

@interface OMGenerator : OMBase
@end
@implementation OMGenerator
- (BOOL)isGenerator { return YES; }

- (void)addOwn:(id<FxParameterCreationAPI_v5>)a
{
    FxParameterFlags f = kFxParameterFlag_DEFAULT, fixed = kFxParameterFlag_NOT_ANIMATABLE;
    [a startParameterSubGroup:@"図形" parameterID:G_SHAPE parameterFlags:f];
    [a addPopupMenuWithName:@"種類" parameterID:P_KIND defaultValue:0 menuEntries:@[@"はじける図形", @"ピアノロール", @"音の高さの棒"] parameterFlags:fixed];
    [a addPopupMenuWithName:@"形" parameterID:P_FORM defaultValue:6 menuEntries:@[@"丸", @"輪", @"四角", @"三角", @"星", @"放射線", @"いろいろ"] parameterFlags:fixed];
    [a addPopupMenuWithName:@"出る場所" parameterID:P_PLACE defaultValue:0 menuEntries:@[@"音の高さで横に並べる", @"左から順番に", @"ばらばら", @"真ん中"] parameterFlags:fixed];
    [self slider:a :@"大きさ（%）" :P_SIZE :22 :.1 :500 :1 :100 :1 :f];
    [self slider:a :@"残る時間（秒）" :P_LIFE :.45 :.02 :20 :.05 :3 :.01 :f];
    [self slider:a :@"一度に見せる拍数" :P_BEATS :8 :.5 :256 :1 :32 :1 :f];
    [a addPopupMenuWithName:@"色の付け方" parameterID:P_COLORBY defaultValue:0 menuEntries:@[@"トラックごと", @"1音ごと", @"音の高さごと"] parameterFlags:fixed];
    const double c[4][3] = { { 1, .52, .1 }, { .95, .87, .37 }, { .45, .78, .74 }, { 1, .7, .67 } };
    for (int i = 0; i < 4; i++) [a addColorParameterWithName:[NSString stringWithFormat:@"色%d", i + 1] parameterID:P_COL1 + i defaultRed:c[i][0] defaultGreen:c[i][1] defaultBlue:c[i][2] defaultAlpha:1 parameterFlags:f];
    [a endParameterSubGroup];
}

- (BOOL)pluginState:(NSData **)st atTime:(CMTime)rt quality:(FxQuality)q error:(NSError **)err
{
    NSMutableData *out = [NSMutableData data]; *st = out;
    OMSong *song = [self song]; if (!song) return YES;
    id<FxParameterRetrievalAPI_v6> g = [self.api apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
    OMPick pick = [self pickAt:rt]; int kind = whole(g, P_KIND, rt), form = whole(g, P_FORM, rt), place = whole(g, P_PLACE, rt), by = whole(g, P_COLORBY, rt);
    double size = num(g, P_SIZE, rt) / 100, life = MAX(.02, num(g, P_LIFE, rt)), beats = MAX(.5, num(g, P_BEATS, rt)), t = [self projectSeconds:rt];
    vector_float4 col[4];
    for (int i = 0; i < 4; i++) { double r = 1, gg = 1, b = 1, a = 1; [g getRedValue:&r greenValue:&gg blueValue:&b alphaValue:&a fromParameter:P_COL1 + i atTime:rt]; col[i] = simd_make_float4(r * a, gg * a, b * a, a); }
    NSData *data = [song notesFor:pick]; const OMNote *e = data.bytes; int n = (int)(data.length / sizeof(OMNote)), lo = 127, hi = 0; if (!n) return YES;
    for (int i = 0; i < n; i++) { lo = MIN(lo, e[i].pitch); hi = MAX(hi, e[i].pitch); }
    int rank[128] = { 0 }, used = 0; // 使われている高さだけに、低い順の番号を振る
    for (int i = 0; i < n; i++) rank[e[i].pitch] = 1;
    for (int p = 0; p < 128; p++) if (rank[p]) rank[p] = used++;
    double range = MAX(1, hi - lo), steps = MAX(1, used - 1), W = 16 / 9., beat = 60 / (pick.bpm > 0 ? pick.bpm : song.bpm);
    const vector_float4 *cols = col;
    void (^add)(OMShape) = ^(OMShape s) { if (out.length < MAX_SHAPES * sizeof s) [out appendBytes:&s length:sizeof s]; };
    vector_float4 (^colorOf)(int) = ^vector_float4(int i) { return cols[(by == 0 ? e[i].track - 1 : by == 1 ? i : e[i].pitch % 12) & 3]; };

    if (kind == KIND_BURST) for (int i = 0; i < n; i++) {
        double s = t - e[i].start; if (s < 0 || s >= life) continue;
        double u = s / life, grow = easeOut(u * 1.6), fade = u < .5 ? 1 : 1 - (u - .5) * 2, p = used > 1 ? rank[e[i].pitch] / steps : .5;
        unsigned r = (unsigned)i * 2654435761u; double a = (r >> 8 & 1023) / 1023., b = (r >> 20 & 1023) / 1023.;
        OMShape o = { .color = colorOf(i) * (float)fade, .kind = form == 6 ? i % 6 : form };
        double x = place == 0 ? p - .5 : place == 1 ? (i % 8 + .5) / 8 - .5 : place == 2 ? a - .5 : 0, y = place == 2 ? (b - .5) * .7 : place == 0 ? (a - .5) * .5 : 0;
        o.center = simd_make_float2(x * (W - size * .9), y); o.half_ = simd_make_float2(size / 2 * (.25 + .75 * grow), size / 2 * (.25 + .75 * grow));
        o.line = o.kind == 1 ? size * .16 * (1 - u) : o.kind == 5 ? size * .05 * (1 - u * .7) : o.kind == 2 ? size * .03 : 0;
        o.pad = .6 * (1 - u); o.angle = o.kind == 0 || o.kind == 1 ? 0 : (i % 2 ? 1 : -1) * (1 - grow) * 1.2; add(o);
    }
    if (kind == KIND_ROLL) { // 真ん中の線を音が通ると光る
        double row = .8 / (range + 1), thick = MAX(row, .022), span = beats * beat;
        for (int i = 0; i < n; i++) {
            double a = (e[i].start - t) / span * W, b = (e[i].end - t) / span * W; if (b < -W / 2 || a > W / 2) continue;
            BOOL on = e[i].start <= t && t < e[i].end; double pop = on ? 1 - easeOut((t - e[i].start) / .15) : 0;
            OMShape o = { .kind = 2, .color = colorOf(i) * (float)(on ? 1 : t >= e[i].end ? .35 : .7) }; o.color = on ? simd_mix(o.color, simd_make_float4(1, 1, 1, 1), (vector_float4)(.55 * pop + .2)) : o.color;
            o.half_ = simd_make_float2(MAX(.003, (b - a) / 2 - .002), thick * (.42 + .25 * pop)); o.center = simd_make_float2((a + b) / 2, (e[i].pitch - lo + .5) * row - .4); o.line = MIN(o.half_.x, o.half_.y) * .45; add(o);
        }
        add((OMShape){ .kind = 2, .half_ = simd_make_float2(.0015, .47), .color = simd_make_float4(.8, .8, .8, .8) });
    }
    if (kind == KIND_BARS) { // 音の高さごとに棒が跳ねる
        double step = W * .92 / used, lev[128] = { 0 }; int who[128] = { 0 };
        for (int i = 0; i < n; i++) {
            int k = rank[e[i].pitch]; if (e[i].start > t) { if (!who[k]) who[k] = i; continue; }
            double v = (1 - easeOut((t - e[i].start) / life)) * (.4 + .6 * e[i].velocity / 127.); if (v >= lev[k]) { lev[k] = v; who[k] = i; }
        }
        for (int k = 0; k < used; k++) {
            double v = .012 + MIN(.86, lev[k] * .8 * size / .22);
            OMShape o = { .kind = 2, .color = colorOf(who[k]) * (float)(.45 + .55 * MIN(1, lev[k] * 3)) };
            o.half_ = simd_make_float2(step * .4, v / 2); o.center = simd_make_float2((k - (used - 1) / 2.) * step, v / 2 - .44); o.line = MIN(o.half_.x, o.half_.y) * .3; add(o);
        }
    }
    return YES;
}

- (BOOL)renderDestinationImage:(FxImageTile *)d sourceImages:(NSArray<FxImageTile *> *)s pluginState:(NSData *)st atTime:(CMTime)t error:(NSError **)e
{
    OMUniforms u = { 0 }; FxRect r = huge(d.imagePixelBounds) ? d.tilePixelBounds : d.imagePixelBounds;
    u.srcImg = box(r); u.unit = MIN(u.srcImg.w, u.srcImg.z * 9 / 16); // 16:9でない画面でもはみ出さない
    return [self draw:d uniforms:u source:nil shapes:st error:e];
}
@end
