// Virtual displays for a hosted Mac, by a private class of CoreGraphics: displays <width>x<height>@<right|left|above|below> ...
// The side is that of the main display. They exist as long as this program runs; it ends with its standard input. Prints one JSON line once they are arranged.
#import <AppKit/AppKit.h>
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property unsigned int hiDPI;
@property(retain) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) dispatch_queue_t queue;
@property(retain) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property CGSize sizeInMillimeters;
@property(copy) void (^terminationHandler)(id, id);
@end
@interface CGVirtualDisplay : NSObject
@property(readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (![@"github-hosted" isEqual:NSProcessInfo.processInfo.environment[@"RUNNER_ENVIRONMENT"]]) { fprintf(stderr, "Only for a hosted Mac\n"); return 1; }
        [NSApplication sharedApplication];
        NSMutableArray *all = [NSMutableArray array];
        CGDisplayConfigRef change;
        // On its own thread: whatever the run loop does, the displays go when the one who started this goes
        [NSThread detachNewThreadWithBlock:^{ char c; while (read(0, &c, 1) > 0) {} _exit(0); }];
        int xs[8], ys[8];
        CGRect main = CGDisplayBounds(CGMainDisplayID());
        for (int i = 1; i < argc && i <= 8; i++) {
            int w, h;
            char side[8];
            if (sscanf(argv[i], "%dx%d@%7s", &w, &h, side) != 3) return 2;
            NSString *where = @(side);
            xs[i - 1] = [where isEqual:@"right"] ? main.size.width : [where isEqual:@"left"] ? -w : 0;
            ys[i - 1] = [where isEqual:@"below"] ? main.size.height : [where isEqual:@"above"] ? -h : 0;
            CGVirtualDisplayDescriptor *d = [CGVirtualDisplayDescriptor new];
            d.queue = dispatch_get_main_queue();
            d.name = [NSString stringWithFormat:@"Lab %d", i + 1];
            d.maxPixelsWide = w; d.maxPixelsHigh = h;
            d.sizeInMillimeters = CGSizeMake(w * 0.25, h * 0.25);
            // Its own number for each size and side: macOS remembers where a display was and puts it back there
            d.vendorID = 0x1AB; d.productID = 0x100 + i; d.serialNum = (unsigned)[@(argv[i]) hash] & 0xFFFFFF;
            CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:d];
            CGVirtualDisplaySettings *s = [CGVirtualDisplaySettings new];
            s.hiDPI = 0;
            s.modes = @[[[CGVirtualDisplayMode alloc] initWithWidth:w height:h refreshRate:60]];
            BOOL ok = display && [display applySettings:s];
            fprintf(stderr, "display %d: %s, id %u\n", i, ok ? "made" : "refused", display.displayID);
            if (!ok) return 3;
            [all addObject:display];
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
        CGBeginDisplayConfiguration(&change);
        for (int i = 0; i < (int)all.count; i++) CGConfigureDisplayOrigin(change, [all[i] displayID], xs[i], ys[i]);
        CGError e = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
        CGDirectDisplayID ids[16]; uint32_t n = 0;
        CGGetActiveDisplayList(16, ids, &n);
        NSMutableArray *rows = [NSMutableArray array];
        for (uint32_t i = 0; i < n; i++) {
            CGRect r = CGDisplayBounds(ids[i]);
            [rows addObject:@{@"id": @(ids[i]), @"at": @[@(r.origin.x), @(r.origin.y), @(r.size.width), @(r.size.height)], @"mirrors": @(CGDisplayMirrorsDisplay(ids[i])), @"main": @(CGDisplayIsMain(ids[i]))}];
        }
        NSMutableArray *names = [NSMutableArray array];
        for (NSScreen *s in NSScreen.screens) [names addObject:s.localizedName];
        NSData *line = [NSJSONSerialization dataWithJSONObject:@{@"arranged": @(e), @"displays": rows, @"screens": names, @"separateSpaces": @(NSScreen.screensHaveSeparateSpaces)} options:0 error:nil];
        printf("%s\n", [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding].UTF8String);
        fflush(stdout);
        [NSRunLoop.currentRunLoop run];
    }
}
