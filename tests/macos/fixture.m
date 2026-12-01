#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

// This fixture records only events emitted by the bounded E2E harness. It never
// records real user keys or text, and has no text editor or network capability.
static const int64_t TestEventTag = INT64_C(0x5055434b453245);
static FILE *eventLog;
static NSString *eventLogPath;

@interface FixtureView : NSView
@end
@implementation FixtureView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)record:(NSEvent *)event kind:(const char *)kind {
    CGEventRef quartz = event.CGEvent;
    if (!quartz || CGEventGetIntegerValueField(quartz, kCGEventSourceUserData) != TestEventTag) return;
    fprintf(eventLog, "%s %u %d\n", kind, event.keyCode, event.isARepeat);
    fflush(eventLog);
}
- (void)keyDown:(NSEvent *)event { [self record:event kind:"down"]; }
- (void)keyUp:(NSEvent *)event { [self record:event kind:"up"]; }
@end

@interface FixtureDelegate : NSObject <NSApplicationDelegate>
@property(retain) NSWindow *window;
@end
@implementation FixtureDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notice {
    self.window = [[[NSWindow alloc] initWithContentRect:NSMakeRect(180, 180, 520, 240)
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                               backing:NSBackingStoreBuffered defer:NO] autorelease];
    self.window.title = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
    FixtureView *view = [[[FixtureView alloc] initWithFrame:self.window.contentView.bounds] autorelease];
    NSTextField *label = [NSTextField labelWithString:@"Puck isolated keyboard test\nOnly tagged test key edges are recorded."];
    label.frame = NSMakeRect(28, 80, 460, 70);
    label.font = [NSFont systemFontOfSize:20];
    [view addSubview:label];
    self.window.contentView = view;
    [self.window makeKeyAndOrderFront:nil];
    if ([self.window makeFirstResponder:view]) {
        NSString *ready = [NSString stringWithFormat:@"%d\n", getpid()];
        [ready writeToFile:[eventLogPath stringByAppendingString:@".ready"]
                 atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const char *logPath = NULL;
        for (int i = 1; i + 1 < argc; i++)
            if (!strcmp(argv[i], "--event-log")) { logPath = argv[i + 1]; break; }
        if (!logPath) return 2;
        eventLogPath = [[NSString stringWithUTF8String:logPath] copy];
        eventLog = fopen(logPath, "a");
        if (!eventLog) return 2;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        FixtureDelegate *delegate = [FixtureDelegate new];
        NSApp.delegate = delegate;
        [NSApp run];
        [delegate release];
        fclose(eventLog);
        [eventLogPath release];
    }
    return 0;
}
