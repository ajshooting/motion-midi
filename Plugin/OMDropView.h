#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
// インスペクタに出す欄。MIDIをドロップするか、クリックして選ぶ
@interface OMDropView : NSView
@property (nonatomic, copy) NSString *song;                    // 読み込んだ曲の説明（空ならまだ）
@property (nonatomic, copy, nullable) NSString *problem;       // 読めなかったときの一言
@property (nonatomic, copy) void (^picked)(NSURL *url);
@end
NS_ASSUME_NONNULL_END
