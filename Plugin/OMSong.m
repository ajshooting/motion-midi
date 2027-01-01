#import "OMSong.h"

static uint32_t rd(const uint8_t *p, int n) { uint32_t v = 0; while (n--) v = v << 8 | *p++; return v; }

static int byStart(const void *a, const void *b)
{
    const OMNote *x = a, *y = b;
    if (x->start != y->start) return x->start < y->start ? -1 : 1;
    return x->pitch - y->pitch;
}

@implementation OMSong { NSData *_notes; NSCache *_cache; }

+ (OMSong *)songWithBase64:(NSString *)text
{
    static NSCache<NSString *, OMSong *> *songs; static dispatch_once_t once;
    dispatch_once(&once, ^{ songs = [NSCache new]; songs.countLimit = 32; });
    if (text.length == 0) return nil;
    OMSong *s = [songs objectForKey:text];
    if (s == nil) {
        NSData *d = [[NSData alloc] initWithBase64EncodedString:text options:NSDataBase64DecodingIgnoreUnknownCharacters];
        s = d ? [self songWithData:d] : nil;
        if (s) [songs setObject:s forKey:text];
    }
    return s;
}

+ (OMSong *)songWithData:(NSData *)data
{
    const uint8_t *b = data.bytes, *end = b + data.length;
    if (data.length < 14 || memcmp(b, "MThd", 4)) return nil;
    uint32_t head = rd(b + 4, 4);
    int format = rd(b + 8, 2), division = rd(b + 12, 2);
    if (head < 6 || head > data.length - 8 || division == 0) return nil;
    BOOL smpte = division & 0x8000;
    double tickSec = smpte ? 1.0 / ((256 - (division >> 8)) * (double)(division & 0xff)) : 0;
    if (smpte && !isfinite(tickSec)) return nil;

    typedef struct { uint32_t on, off; uint8_t pitch, vel; int key; } Raw;
    NSMutableData *raws = [NSMutableData data], *tempos = [NSMutableData data];
    NSMutableDictionary<NSNumber *, NSString *> *names = [NSMutableDictionary dictionary];
    typedef struct { uint32_t tick; uint32_t us; } Tempo;

    int chunk = 0;
    for (const uint8_t *p = b + 8 + head; end - p >= 8;) {
        uint32_t len = rd(p + 4, 4);
        BOOL isTrack = !memcmp(p, "MTrk", 4);
        p += 8;
        const uint8_t *stop = p + MIN((size_t)len, (size_t)(end - p));
        if (isTrack) {
            uint32_t tick = 0; uint8_t status = 0;
            uint32_t on[16][128]; uint8_t vel[16][128]; memset(vel, 0, sizeof vel);
            const uint8_t *q = p;
#define NEED(n) if (stop - q < (ptrdiff_t)(n)) break
            while (q < stop) {
                uint32_t d = 0; int k = 0; uint8_t c = 0x80;
                while (q < stop && k++ < 4 && (c & 0x80)) { c = *q++; d = d << 7 | (c & 0x7f); }
                tick += d;
                NEED(1);
                if (*q & 0x80) status = *q++;
                if (status == 0xff || status == 0xf0 || status == 0xf7) {
                    uint8_t type = 0;
                    if (status == 0xff) { NEED(1); type = *q++; }
                    uint32_t n = 0; k = 0; c = 0x80;
                    while (q < stop && k++ < 4 && (c & 0x80)) { c = *q++; n = n << 7 | (c & 0x7f); }
                    NEED(n);
                    if (status == 0xff && type == 0x51 && n == 3) { Tempo t = { tick, rd(q, 3) }; if (t.us) [tempos appendBytes:&t length:sizeof t]; }
                    if (status == 0xff && type == 0x03 && n && format != 0) {
                        NSData *nd = [NSData dataWithBytes:q length:n];
                        NSString *s = [[NSString alloc] initWithData:nd encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:nd encoding:NSShiftJISStringEncoding];
                        s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                        if (s.length) names[@(chunk)] = s;
                    }
                    q += n; status = 0;
                    continue;
                }
                if (status < 0x80) break; // 壊れたデータ
                int kind = status >> 4, ch = status & 15, n = (kind == 0xc || kind == 0xd) ? 1 : 2;
                if (status >= 0xf0) { status = 0; continue; }
                NEED(n);
                uint8_t a = q[0] & 0x7f, v = n == 2 ? q[1] & 0x7f : 0; q += n;
                if (kind == 9 || kind == 8) {
                    if (vel[ch][a]) { // 鳴っている音を閉じる（同じ音の連打も）
                        Raw r = { on[ch][a], tick, a, vel[ch][a], format == 0 ? ch : chunk };
                        [raws appendBytes:&r length:sizeof r]; vel[ch][a] = 0;
                    }
                    if (kind == 9 && v) { on[ch][a] = tick; vel[ch][a] = v; }
                }
            }
#undef NEED
            for (int ch = 0; ch < 16; ch++) for (int a = 0; a < 128; a++) if (vel[ch][a]) {
                Raw r = { on[ch][a], tick, a, vel[ch][a], format == 0 ? ch : chunk }; [raws appendBytes:&r length:sizeof r];
            }
            chunk++;
        }
        p = stop;
    }
    NSUInteger n = raws.length / sizeof(Raw);
    if (n == 0) return nil;

    // テンポの変わり目を時刻順に
    NSUInteger tn = tempos.length / sizeof(Tempo); Tempo *tp = tempos.mutableBytes;
    mergesort_b(tp, tn, sizeof(Tempo), ^int(const void *x, const void *y) { uint32_t a = ((Tempo *)x)->tick, c = ((Tempo *)y)->tick; return a < c ? -1 : a > c; });
    double (^sec)(uint32_t) = ^double(uint32_t tick) {
        if (smpte) return tick * tickSec;
        double s = 0, us = 500000; uint32_t at = 0;
        for (NSUInteger i = 0; i < tn && tp[i].tick <= tick; i++) { s += (tp[i].tick - at) * us; at = tp[i].tick; us = tp[i].us; }
        return (s + (tick - at) * us) / 1e6 / division;
    };

    // 音のあるトラックだけに1から番号を振る
    OMSong *song = [OMSong new]; Raw *r = raws.mutableBytes;
    NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < n; i++) [used addIndex:r[i].key];
    NSMutableArray *tnames = [NSMutableArray array], *counts = [NSMutableArray array]; __block int no = 0;
    NSMutableDictionary<NSNumber *, NSNumber *> *number = [NSMutableDictionary dictionary];
    [used enumerateIndexesUsingBlock:^(NSUInteger k, BOOL *x) { number[@(k)] = @(++no); [tnames addObject:names[@(k)] ?: [NSString stringWithFormat:@"トラック%d", no]]; [counts addObject:@0]; }];
    NSMutableData *out = [NSMutableData dataWithLength:n * sizeof(OMNote)]; OMNote *o = out.mutableBytes;
    for (NSUInteger i = 0; i < n; i++) {
        int t = number[@(r[i].key)].intValue;
        o[i] = (OMNote){ sec(r[i].on), sec(r[i].off), r[i].pitch, r[i].vel, t };
        counts[t - 1] = @([counts[t - 1] intValue] + 1);
    }
    mergesort(o, n, sizeof(OMNote), byStart);
    song->_notes = out; song->_trackNames = tnames; song->_trackCounts = counts; song->_cache = [NSCache new];
    song->_bpm = 60e6 / (tn && tp[0].tick <= r[0].on ? tp[0].us : 500000);
    return song;
}

- (NSString *)summary
{
    NSMutableArray *t = [NSMutableArray array]; // 名前の無いトラックは番号と音数だけ
    for (NSUInteger i = 0; i < _trackNames.count && i < 16; i++) {
        NSString *auto_ = [NSString stringWithFormat:@"トラック%lu", i + 1], *name = [_trackNames[i] isEqual:auto_] ? @"" : [_trackNames[i] stringByAppendingString:@" "];
        [t addObject:[NSString stringWithFormat:@"%lu:%@%@音", i + 1, name, _trackCounts[i]]];
    }
    return [NSString stringWithFormat:@"BPM%g   %@", round(_bpm * 100) / 100, [t componentsJoinedByString:@"  "]];
}

- (NSData *)notesFor:(OMPick)k
{
    NSString *key = [NSString stringWithFormat:@"n%d,%d,%d,%g,%g", k.track, k.low, k.high, k.offsetBeats, k.bpm];
    NSData *hit = [_cache objectForKey:key]; if (hit) return hit;
    double scale = k.bpm > 0 ? _bpm / k.bpm : 1, shift = k.offsetBeats * 60 / (k.bpm > 0 ? k.bpm : _bpm);
    NSMutableData *out = [NSMutableData data]; const OMNote *a = _notes.bytes;
    for (NSUInteger i = 0; i < _notes.length / sizeof(OMNote); i++) {
        OMNote x = a[i];
        if ((k.track && x.track != k.track) || x.pitch < k.low || x.pitch > k.high) continue;
        x.start = x.start * scale + shift; x.end = x.end * scale + shift;
        [out appendBytes:&x length:sizeof x];
    }
    [_cache setObject:out forKey:key];
    return out;
}

- (NSData *)eventsFor:(OMPick)k
{
    NSString *key = [NSString stringWithFormat:@"e%d,%d,%d,%d,%g,%g", k.track, k.low, k.high, k.every, k.offsetBeats, k.bpm];
    NSData *hit = [_cache objectForKey:key]; if (hit) return hit;
    NSData *notes = [self notesFor:k]; const OMNote *a = notes.bytes; NSMutableData *all = [NSMutableData data];
    for (NSUInteger i = 0; i < notes.length / sizeof(OMNote); i++) {
        OMNote *last = all.length ? (OMNote *)((char *)all.mutableBytes + all.length) - 1 : NULL;
        if (last && a[i].start - last->start < 0.002) { // 和音
            last->pitch = MAX(last->pitch, a[i].pitch); last->velocity = MAX(last->velocity, a[i].velocity); last->end = MAX(last->end, a[i].end);
        } else [all appendBytes:&a[i] length:sizeof(OMNote)];
    }
    NSMutableData *out = [NSMutableData data]; int every = MAX(1, k.every); const OMNote *e = all.bytes;
    for (NSUInteger i = 0; i < all.length / sizeof(OMNote); i += every) [out appendBytes:&e[i] length:sizeof(OMNote)];
    [_cache setObject:out forKey:key];
    return out;
}
@end

OMNow OMNowAt(NSData *events, double t)
{
    const OMNote *e = events.bytes; long n = events.length / sizeof(OMNote), lo = 0, hi = n;
    while (lo < hi) { long m = (lo + hi) / 2; if (e[m].start <= t) lo = m + 1; else hi = m; }
    OMNow r = { (int)lo - 1, 0, .5, 1, NO };
    if (n == 0) return r;
    int a = 127, b = 0;
    for (long i = 0; i < n; i++) { a = MIN(a, e[i].pitch); b = MAX(b, e[i].pitch); }
    const OMNote *c = &e[MAX(0, r.index)];
    r.height = b > a ? (c->pitch - a) / (double)(b - a) : .5;
    r.strength = c->velocity / 127.0;
    if (r.index >= 0) { r.since = t - c->start; r.sounding = t < c->end; }
    return r;
}
