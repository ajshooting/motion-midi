// Motionの代わりにプラグインを呼ぶ検査用プログラム。設定項目の登録→値の取得→大きさの計算→描画まで、本物と同じ順に呼ぶ
#import <AppKit/AppKit.h>
#import <FxPlug/FxPlugSDK.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import "../Plugin/OMDropView.h"
#import "../Plugin/OMSong.h"
@interface Mock : NSObject { @public NSMutableDictionary *v; NSMutableDictionary<NSNumber *, NSMutableDictionary *> *keys; NSMutableArray *names; int act; } @end
@implementation Mock
- (id)init { self = [super init]; v = [NSMutableDictionary new]; keys = [NSMutableDictionary new]; names = [NSMutableArray new]; return self; }
- (id)apiForProtocol:(Protocol *)p { return self; }
#define REG(n, i, x) do { if (v[@(i)]) { printf("番号が重複: %d\n", i); exit(1); } v[@(i)] = x; [names addObject:n]; return YES; } while (0)
- (BOOL)addPushButtonWithName:(NSString *)n parameterID:(UInt32)i selector:(SEL)s parameterFlags:(UInt32)f { REG(n, i, NSStringFromSelector(s)); }
- (BOOL)addStringParameterWithName:(NSString *)n parameterID:(UInt32)i defaultValue:(NSString *)d parameterFlags:(UInt32)f { REG(n, i, d); }
- (BOOL)addPopupMenuWithName:(NSString *)n parameterID:(UInt32)i defaultValue:(UInt32)d menuEntries:(NSArray *)e parameterFlags:(UInt32)f { REG(n, i, @(d)); }
- (BOOL)addFloatSliderWithName:(NSString *)n parameterID:(UInt32)i defaultValue:(double)d parameterMin:(double)a parameterMax:(double)b sliderMin:(double)c sliderMax:(double)e delta:(double)g parameterFlags:(UInt32)f { REG(n, i, @(d)); }
- (BOOL)addIntSliderWithName:(NSString *)n parameterID:(UInt32)i defaultValue:(int)d parameterMin:(int)a parameterMax:(int)b sliderMin:(int)c sliderMax:(int)e delta:(int)g parameterFlags:(UInt32)f { REG(n, i, @(d)); }
- (BOOL)addToggleButtonWithName:(NSString *)n parameterID:(UInt32)i defaultValue:(BOOL)d parameterFlags:(UInt32)f { REG(n, i, @(d)); }
- (BOOL)addColorParameterWithName:(NSString *)n parameterID:(UInt32)i defaultRed:(double)r defaultGreen:(double)g defaultBlue:(double)b defaultAlpha:(double)a parameterFlags:(UInt32)f { REG(n, i, (@[@(r), @(g), @(b), @(a)])); }
- (BOOL)addCustomParameterWithName:(NSString *)n parameterID:(UInt32)i defaultValue:(id)d parameterFlags:(UInt32)f { REG(n, i, d); }
- (BOOL)setStringParameterValue:(NSString *)x toParameter:(UInt32)i { if (!act) { printf("startActionなしで書き込み\n"); exit(1); } v[@(i)] = x; return YES; }
- (void)startAction:(id)s { act++; }
- (void)endAction:(id)s { act--; }
- (BOOL)startParameterSubGroup:(NSString *)n parameterID:(UInt32)i parameterFlags:(UInt32)f { REG(n, i, @"組"); }
- (BOOL)endParameterSubGroup { return YES; }
- (BOOL)getFloatValue:(double *)o fromParameter:(UInt32)i atTime:(CMTime)t { if (!v[@(i)]) { printf("無い番号を読んだ: %d\n", i); exit(1); } *o = [v[@(i)] doubleValue]; return YES; }
- (BOOL)getIntValue:(int *)o fromParameter:(UInt32)i atTime:(CMTime)t { if (!v[@(i)]) { printf("無い番号を読んだ: %d\n", i); exit(1); } *o = [v[@(i)] intValue]; return YES; }
- (BOOL)getBoolValue:(BOOL *)o fromParameter:(UInt32)i atTime:(CMTime)t { *o = [v[@(i)] boolValue]; return YES; }
- (BOOL)getStringParameterValue:(NSString **)o fromParameter:(UInt32)i { *o = v[@(i)]; return YES; }
- (BOOL)getRedValue:(double *)r greenValue:(double *)g blueValue:(double *)b alphaValue:(double *)a fromParameter:(UInt32)i atTime:(CMTime)t { NSArray *c = v[@(i)]; *r = [c[0] doubleValue]; *g = [c[1] doubleValue]; *b = [c[2] doubleValue]; *a = [c[3] doubleValue]; return YES; }
- (void)frameDuration:(CMTime *)t { *t = CMTimeMake(1, 60); }
- (void)startTimeForEffect:(CMTime *)t { *t = kCMTimeZero; }
- (void)inPointTimeOfTimelineForEffect:(CMTime *)t { *t = kCMTimeZero; }
- (void)timelineTime:(CMTime *)o fromInputTime:(CMTime)t { *o = t; }
- (void)inputTime:(CMTime *)o fromTimelineTime:(CMTime)t { *o = t; }
- (NSError *)removeAllKeyframesForParameter:(NSUInteger)p andChannel:(NSUInteger)c { keys[@(p)] = [NSMutableDictionary new]; return nil; }
- (NSError *)addKeyframe:(const FxKeyframe *)k toParameter:(NSUInteger)p andChannel:(NSUInteger)c { keys[@(p)][@(lround(CMTimeGetSeconds(k->time) * 60))] = @(k->segmentStyle); return nil; }
- (BOOL)setFloatValue:(double)x toParameter:(UInt32)p atTime:(CMTime)t { NSNumber *f = @(lround(CMTimeGetSeconds(t) * 60)); if (!keys[@(p)][f]) { printf("キーの無い所に値\n"); exit(1); } keys[@(p)][f] = @[keys[@(p)][f], @(x)]; return YES; }
@end
@interface Tile : NSObject @property FxRect tilePixelBounds, imagePixelBounds; @property uint64_t deviceRegistryID; @property NSUInteger imageOrigin; @property id<MTLTexture> tex; @end
@implementation Tile - (id)metalTextureForDevice:(id)d { return _tex; } @end

static id<MTLDevice> dev; static id<MTLCommandQueue> wq;
static Tile *tile(FxRect r, int top) { Tile *t = [Tile new]; t.tilePixelBounds = t.imagePixelBounds = r; t.deviceRegistryID = dev.registryID; t.imageOrigin = top ? kFxImageOrigin_TOP_LEFT : kFxImageOrigin_BOTTOM_LEFT;
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:r.right - r.left height:r.top - r.bottom mipmapped:NO]; d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; d.storageMode = MTLStorageModeShared; t.tex = [dev newTextureWithDescriptor:d]; return t; }
static CGContextRef ctx(int w, int h) { CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); return CGBitmapContextCreate(NULL, w, h, 8, w * 4, s, (CGBitmapInfo)kCGImageAlphaPremultipliedLast); }
static id make(const char *cls, Mock *m, NSString *b64) { id<FxTileableEffect> p = [[NSClassFromString(@(cls)) alloc] initWithAPIManager:(id)m]; NSError *e = nil; if (![p addParametersWithError:&e]) exit(1); m->v[@3] = b64; m->v[@5] = @8; return p; }

// 1コマ描いて、画面中心を原点に c へ重ねる
static void paint(id<FxTileableEffect> p, Tile *src, int frame, CGContextRef c, CGRect at, int outTop) {
    NSError *e = nil; CMTime t = CMTimeMake(frame, 60); NSData *st = nil; NSArray *in = src ? @[src] : @[]; if (![p pluginState:&st atTime:t quality:0 error:&e]) { printf("state失敗\n"); exit(1); }
    FxRect r = { .left = -480, .bottom = -270, .right = 480, .top = 270 }; Tile *d0 = tile(r, outTop);
    [p destinationImageRect:&r sourceImages:(id)in destinationImage:(id)d0 pluginState:st atTime:t error:&e]; Tile *d = tile(r, outTop);
    if (![p renderDestinationImage:(id)d sourceImages:(id)in pluginState:st atTime:t error:&e]) { printf("描画失敗 %s\n", e.localizedDescription.UTF8String); exit(1); }
    id<MTLCommandBuffer> b = [wq commandBuffer]; [b commit]; [b waitUntilCompleted]; usleep(4000);
    int w = r.right - r.left, h = r.top - r.bottom; NSMutableData *px = [NSMutableData dataWithLength:w * h * 4]; [d.tex getBytes:px.mutableBytes bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    if (!outTop) { NSMutableData *f = [NSMutableData dataWithLength:px.length]; for (int y = 0; y < h; y++) memcpy((char *)f.mutableBytes + y * w * 4, (char *)px.bytes + (h - 1 - y) * w * 4, w * 4); px = f; }
    CGContextRef o = ctx(w, h); memcpy(CGBitmapContextGetData(o), px.bytes, px.length); CGImageRef im = CGBitmapContextCreateImage(o); double k = at.size.height / 540;
    CGContextSaveGState(c); CGContextClipToRect(c, at); CGContextDrawImage(c, CGRectMake(CGRectGetMidX(at) + r.left * k, CGRectGetMidY(at) + r.bottom * k, w * k, h * k), im); CGContextRestoreGState(c); CGImageRelease(im); CGContextRelease(o); }

int main(int ac, const char **av) { @autoreleasepool {
    dev = MTLCreateSystemDefaultDevice(); wq = [dev newCommandQueue]; NSString *b64 = [[NSData dataWithContentsOfFile:@(av[1])] base64EncodedStringWithOptions:0];
    CGImageRef bird = [[NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:@(av[2])]] CGImage]; int top = ac > 4;
    FxRect r = { .left = -165, .bottom = -210, .right = 165, .top = 210 }; Tile *src = tile(r, top); { CGContextRef c = ctx(330, 420); if (!top) { CGContextTranslateCTM(c, 0, 420); CGContextScaleCTM(c, 1, -1); } CGContextDrawImage(c, CGRectMake(0, 0, 330, 420), bird); [src.tex replaceRegion:MTLRegionMake2D(0, 0, 330, 420) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:330 * 4]; }
    int cols = 6, rows = 9, cw = 320, ch = 180; CGContextRef sheet = ctx(cols * cw, rows * ch); CGContextSetRGBFillColor(sheet, .75, .85, .78, 1); CGContextFillRect(sheet, CGRectMake(0, 0, cols * cw, rows * ch));
    NSArray *rowsSpec = @[ // [クラス, 変える設定, コマ]
        @[@"OMFilter", @{@4: @1}, @[@100, @174, @175, @185, @523, @524]], @[@"OMFilter", @{@4: @4, @11: @1}, @[@254, @255, @265, @266, @276, @277]],
        @[@"OMFilter", @{@4: @3, @11: @3}, @[@262, @267, @273, @278, @284, @289]], @[@"OMFilter", @{@4: @1, @11: @2, @14: @40, @16: @60, @23: @60, @22: @80}, @[@175, @186, @197, @230, @240, @262]],
        @[@"OMFilter", @{@4: @2, @11: @4, @13: @.5, @21: @YES}, @[@200, @262, @265, @270, @280, @300]],
        @[@"OMGenerator", @{}, @[@100, @180, @262, @300, @524, @700]], @[@"OMGenerator", @{@51: @1}, @[@100, @180, @262, @300, @524, @700]], @[@"OMGenerator", @{@51: @2, @56: @0}, @[@100, @180, @262, @300, @524, @700]],
        @[@"OMGenerator", @{@53: @1, @4: @3, @54: @11, @57: @1, @55: @.6}, @[@262, @270, @300, @330, @524, @700]] ];
    for (int y = 0; y < rows; y++) { Mock *m = [Mock new]; id p = make([rowsSpec[y][0] UTF8String], m, b64); [m->v addEntriesFromDictionary:rowsSpec[y][1]]; if (y == 0 || y == 5) printf("%s: 設定%lu個\n", [rowsSpec[y][0] UTF8String], m->names.count);
        for (int x = 0; x < cols; x++) paint(p, y < 5 ? src : nil, [rowsSpec[y][2][x] intValue], sheet, CGRectMake(x * cw + 2, (rows - 1 - y) * ch + 2, cw - 4, ch - 4), top); }
    CGImageRef im = CGBitmapContextCreateImage(sheet); [[[[NSBitmapImageRep alloc] initWithCGImage:im] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(av[3]) atomically:YES];
    // キーフレーム書き出し
    Mock *m = [Mock new]; id p = make("OMFilter", m, b64); m->v[@4] = @1; [p performSelector:NSSelectorFromString(@"bake")];
    for (NSNumber *k in [m->keys.allKeys sortedArrayUsingSelector:@selector(compare:)]) { NSArray *f = [m->keys[k].allKeys sortedArrayUsingSelector:@selector(compare:)]; printf("キー %s: %lu個 %s番=%s … %s番=%s\n", k.stringValue.UTF8String, f.count, [f[0] stringValue].UTF8String, [[m->keys[k][f[0]] componentsJoinedByString:@"/"] UTF8String], [f.lastObject stringValue].UTF8String, [[m->keys[k][f.lastObject] componentsJoinedByString:@"/"] UTF8String]); }
    if (getenv("NOTES")) { // 全コマ照合: 正解の音の位置と、反転の向きが毎コマ合うか
        NSArray *ref = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(getenv("NOTES"))] options:0 error:nil]; int bad = 0, total = 0, flips = 0;
        for (int tr = 0; tr < 4; tr++) { Mock *w = [Mock new]; id<FxTileableEffect> f = make("OMFilter", w, b64); w->v[@4] = @(tr + 1); NSMutableIndexSet *on = [NSMutableIndexSet indexSet]; for (NSArray *n in ref[tr]) [on addIndex:lround(([n[0] doubleValue] + 8) * 3600 / 165)];
            flips += on.count; long k = -1; for (int i = 0; i < 1135; i++) { if ([on containsIndex:i]) k++; NSData *st = nil; [f pluginState:&st atTime:CMTimeMake(i, 60) quality:0 error:nil]; float sx = ((const float *)st.bytes)[0]; total++; bad += (sx < 0) != (k > 0 && k % 2); } }
        printf("全コマ照合: %d回の音 %dコマ 向き違い %d\n", flips, total, bad);
        Mock *w = [Mock new]; id<FxTileableEffect> f = make("OMGenerator", w, b64); CFTimeInterval t0 = CACurrentMediaTime(); for (int i = 0; i < 1135; i++) { NSData *st = nil; [f pluginState:&st atTime:CMTimeMake(i, 60) quality:0 error:nil]; } printf("図形の計算 1コマ %.3fミリ秒\n", (CACurrentMediaTime() - t0) * 1000 / 1135); }
    { // MIDIの欄: まだ → 読み込み → MIDIではないファイル → 無いファイル
        Mock *w = [Mock new]; id f = make("OMFilter", w, @""); NSString *bad = [NSTemporaryDirectory() stringByAppendingPathComponent:@"otomad-bad.mid"]; [@"これはMIDIではない" writeToFile:bad atomically:YES encoding:4 error:nil];
        NSBitmapImageRep *all = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:620 pixelsHigh:400 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0]; NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:all];
        OMDropView *dv = (OMDropView *)[f createViewForParameterID:1]; [dv setFrameSize:NSMakeSize(310, 50)];
        NSArray *urls = @[NSNull.null, [NSURL fileURLWithPath:@(av[1])], [NSURL fileURLWithPath:bad], [NSURL fileURLWithPath:@"/no/such.mid"]];
        for (int k = 0; k < 4; k++) { if (k) dv.picked(urls[k]); [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]]; printf("欄%d: %s | 中のデータ %lu字 名前 %s\n", k, [[dv accessibilityValue] UTF8String] ?: "", [w->v[@3] length], [w->v[@2] UTF8String]);
            NSBitmapImageRep *one = [dv bitmapImageRepForCachingDisplayInRect:dv.bounds]; [dv cacheDisplayInRect:dv.bounds toBitmapImageRep:one]; [NSGraphicsContext saveGraphicsState]; [NSGraphicsContext setCurrentContext:g]; [one drawInRect:NSMakeRect(0, 300 - k * 100, 620, 100)]; [NSGraphicsContext restoreGraphicsState]; }
        [[all representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@(av[3]) stringByAppendingString:@".view.png"] atomically:YES]; if (w->act) { printf("startAction/endActionの数が合わない\n"); exit(1); } }
    // MIDIなし・音なしでも落ちないか
    for (NSString *c in @[@"OMFilter", @"OMGenerator"]) for (NSString *d in @[@"", @"こわれた", b64]) { Mock *q = [Mock new]; id z = make(c.UTF8String, q, d); q->v[@4] = @31; paint(z, [c isEqual:@"OMFilter"] ? src : nil, 300, sheet, CGRectMake(0, 0, 10, 10), top); } printf("MIDIなし・壊れたデータ・空のトラック: 落ちない\n");
} return 0; }
