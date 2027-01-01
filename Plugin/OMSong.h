// OMSong.h — MIDIファイルの読み込みと「いま何音目か」の計算。描画やFxPlugには依存しない。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    double start, end;   // 秒（MIDIの頭から）
    int pitch, velocity; // 0〜127
    int track;           // 1から
} OMNote;

// 音の選び方と時間の合わせ方
typedef struct {
    int track;           // 0 = すべて
    int low, high;       // 使う音域
    int every;           // 何音ごとに1回動くか
    double offsetBeats;  // MIDIの頭を、プロジェクトの何拍目に置くか
    double bpm;          // 0 = MIDIのテンポのまま
} OMPick;

// ある瞬間の状態
typedef struct {
    int index;           // 何音目か（0から）。最初の音の前は -1
    double since;        // その音が鳴ってからの秒数
    double height;       // 音の高さ 0〜1（選んだ音の中での位置）
    double strength;     // 強さ 0〜1
    BOOL sounding;       // 鳴っている最中か
} OMNow;

@interface OMSong : NSObject
@property (readonly) double bpm;
@property (readonly) NSArray<NSString *> *trackNames;
@property (readonly) NSArray<NSNumber *> *trackCounts;
@property (readonly) NSString *summary;
+ (nullable OMSong *)songWithData:(NSData *)data;
+ (nullable OMSong *)songWithBase64:(nullable NSString *)text; // 同じ内容なら前の結果を使い回す
// 選んだ音。時間はプロジェクトの秒に直してある
- (NSData *)notesFor:(OMPick)pick;    // 全部の音（図形・ピアノロール用）
- (NSData *)eventsFor:(OMPick)pick;   // 和音は1つにまとめる（反転などの動き用）
@end

OMNow OMNowAt(NSData *events, double time);

NS_ASSUME_NONNULL_END
