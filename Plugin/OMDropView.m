#import "OMDropView.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation OMDropView { BOOL _over; NSOpenPanel *_panel; }

- (instancetype)initWithFrame:(NSRect)r
{
    if ((self = [super initWithFrame:r])) { _song = @""; [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]]; self.autoresizingMask = NSViewWidthSizable; }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)setSong:(NSString *)s { _song = [s copy] ?: @""; _problem = nil; self.needsDisplay = YES; }
- (void)setProblem:(NSString *)p { _problem = [p copy]; self.needsDisplay = YES; }

- (void)drawRect:(NSRect)dirty
{
    NSRect box = NSInsetRect(self.bounds, 2, 3); NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:box xRadius:5 yRadius:5];
    [[NSColor colorWithWhite:_over ? .36 : .2 alpha:1] setFill]; [p fill];
    const CGFloat dash[] = { 4, 3 }; if (_song.length == 0 || _over) [p setLineDash:dash count:2 phase:0];
    [[NSColor colorWithWhite:_over ? .95 : .48 alpha:1] setStroke]; [p stroke];
    NSMutableParagraphStyle *st = [NSMutableParagraphStyle new]; st.lineBreakMode = NSLineBreakByTruncatingTail; st.alignment = NSTextAlignmentCenter;
    void (^line)(NSString *, CGFloat, CGFloat, NSColor *) = ^(NSString *s, CGFloat y, CGFloat size, NSColor *c) {
        [s drawInRect:NSMakeRect(box.origin.x + 6, y, box.size.width - 12, size + 5) withAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:size], NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: st }]; };
    NSColor *bright = [NSColor colorWithWhite:.92 alpha:1], *dim = [NSColor colorWithWhite:.62 alpha:1];
    NSArray<NSString *> *rows = [_song componentsSeparatedByString:@"\n"];
    if (_problem) { line(_problem, 9, 11, [NSColor colorWithRed:1 green:.55 blue:.45 alpha:1]); line(@"別のMIDIをドロップ、またはクリック", 27, 10, dim); }
    else if (_song.length) { line(rows[0], 9, 11, bright); line(rows.count > 1 ? rows[1] : @"クリックで別のMIDIを選ぶ", 27, 10, dim); }
    else { line(@"MIDIをここにドロップ", 9, 11, bright); line(@"またはクリックして選ぶ", 27, 10, dim); }
}

+ (BOOL)isMidi:(NSURL *)u { return [@[@"mid", @"midi", @"smf"] containsObject:u.pathExtension.lowercaseString]; }
- (NSURL *)midiIn:(id<NSDraggingInfo>)s
{
    for (NSURL *u in [s.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }]) if ([OMDropView isMidi:u]) return u;
    return nil;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)s { _over = [self midiIn:s] != nil; self.needsDisplay = YES; return _over ? NSDragOperationCopy : NSDragOperationNone; }
- (void)draggingExited:(id<NSDraggingInfo>)s { _over = NO; self.needsDisplay = YES; }
- (void)draggingEnded:(id<NSDraggingInfo>)s { _over = NO; self.needsDisplay = YES; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)s { NSURL *u = [self midiIn:s]; if (!u) return NO; self.picked(u); return YES; }

- (void)choose
{
    if (_panel || !self.window) return;
    NSOpenPanel *p = _panel = [NSOpenPanel openPanel]; NSMutableArray *types = [NSMutableArray array];
    for (NSString *x in @[@"mid", @"midi", @"smf"]) { UTType *t = [UTType typeWithFilenameExtension:x]; if (t) [types addObject:t]; }
    p.allowedContentTypes = types; p.message = @"MIDIファイルを選んでください"; p.prompt = @"読み込む";
    [p beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) { self->_panel = nil; if (r == NSModalResponseOK && p.URL) self.picked(p.URL); }];
}
- (void)mouseDown:(NSEvent *)e {}
- (void)mouseUp:(NSEvent *)e { if (NSPointInRect([self convertPoint:e.locationInWindow fromView:nil], self.bounds)) [self choose]; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityButtonRole; }
- (NSString *)accessibilityLabel { return @"MIDIを選ぶ"; }
- (id)accessibilityValue { return _problem ?: _song; }
- (BOOL)accessibilityPerformPress { [self choose]; return YES; }
@end
