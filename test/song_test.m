// 読み込みの検査: python(mido)で読んだ notes.json と1音ずつ比べる。壊れたデータでも落ちないことも見る
#import "../Plugin/OMSong.h"
int main(int c, const char **v) { @autoreleasepool {
    NSData *d = [NSData dataWithContentsOfFile:@(v[1])]; OMSong *s = [OMSong songWithData:d]; printf("%s\n", s.summary.UTF8String);
    NSArray *ref = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(v[2])] options:0 error:nil]; int bad = 0, total = 0;
    for (int t = 0; t < 4; t++) {
        NSData *n = [s notesFor:(OMPick){ t + 1, 0, 127, 1, 8, 0 }]; const OMNote *a = n.bytes; NSArray *r = ref[t];
        if (n.length / sizeof(OMNote) != r.count) { printf("トラック%d 音数違い %lu/%lu\n", t + 1, n.length / sizeof(OMNote), r.count); bad++; continue; }
        for (NSUInteger i = 0; i < r.count; i++, total++) { double q = [r[i][0] doubleValue], len = [r[i][1] doubleValue], B = 60 / 165.0;
            if (fabs(a[i].start - (q + 8) * B) > 1e-4 || fabs(a[i].end - (q + len + 8) * B) > 1e-4 || a[i].pitch != [r[i][2] intValue]) bad++; }
        NSData *e = [s eventsFor:(OMPick){ t + 1, 0, 127, 1, 8, 0 }]; OMNow w = OMNowAt(e, 524 / 60.0), b = OMNowAt(e, -1);
        printf("トラック%d 音%lu 動き%lu回  524コマ目:%d音目 高さ%.2f  音の前:%d\n", t + 1, r.count, e.length / sizeof(OMNote), w.index, w.height, b.index);
    }
    OMSong *x = [OMSong songWithBase64:[d base64EncodedStringWithOptions:0]]; NSData *h = [x eventsFor:(OMPick){ 1, 0, 127, 1, 0, 82.5 }]; printf("テンポ半分: 最後の音 %.3f秒\n", ((OMNote *)h.bytes)[88].start);
    printf("照合 %d音 違い %d\n", total, bad);
    srand(1); int ok = 0; for (int i = 0; i < 20000; i++) { NSMutableData *m = d.mutableCopy; for (int k = 0; k < 1 + i % 8; k++) ((uint8_t *)m.mutableBytes)[rand() % m.length] = rand(); if (i % 3 == 0) m.length = rand() % m.length; @autoreleasepool { ok += [OMSong songWithData:m] != nil; } }
    printf("壊れたデータ20000通り: 落ちずに完了（読めた %d）\n", ok); return bad != 0; } }
