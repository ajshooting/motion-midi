// 入れ物のアプリ。一度開くと、中のプラグインがmacOSに登録される
#import <Cocoa/Cocoa.h>
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp activateIgnoringOtherApps:YES];
    NSAlert *a = [NSAlert new];
    if ([NSBundle.mainBundle.bundlePath containsString:@"/Applications/"]) {
        a.messageText = @"OtoMAD MIDI を登録しました";
        a.informativeText = @"Motionを起動し直すと、ライブラリの「フィルタ」と「ジェネレータ」に「音MAD MIDI」が出ます。\n\nこのアプリは閉じて大丈夫です。プラグインが中に入っているので、捨てずに置いておいてください。";
    } else { // ダウンロードしたまま開くと、macOSが一時的な場所から動かすので、登録が長続きしない
        a.messageText = @"先に「アプリケーション」フォルダへ入れてください";
        a.informativeText = @"OtoMAD MIDI を「アプリケーション」フォルダに移してから、もう一度開いてください。";
    }
    [a runModal]; return 0;
} }
