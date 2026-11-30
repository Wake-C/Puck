#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include "../../input_darwin.m"

// This executable uses the actual native listener above, real Quartz delivery,
// and independent foreground queries. It is not a physical-keyboard test.
static const int64_t TestEventTag = INT64_C(0x5055434b453245);
static NSRunningApplication *fixtureA, *fixtureB;
static CGEventSourceRef eventSource;
static NSString *testRoot;
static NSMutableArray *results;
static NSUInteger commandEdges;
static CFMachPortRef commandSink;
static CFRunLoopSourceRef commandSource;

static void pump(double seconds) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + seconds;
    while (CFAbsoluteTimeGetCurrent() < until)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, fmax(0, fmin(0.01, until - CFAbsoluteTimeGetCurrent())), false);
}

static void require(BOOL condition, NSString *message) {
    if (!condition) @throw [NSException exceptionWithName:@"PuckE2EFailure" reason:message userInfo:nil];
}

static pid_t foreground(void) {
    return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
}

static BOOL isFixture(pid_t pid) {
    return pid > 0 && (pid == fixtureA.processIdentifier || pid == fixtureB.processIdentifier);
}

static void expectFront(NSRunningApplication *app, NSString *label) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + 2.0;
    while (foreground() != app.processIdentifier && CFAbsoluteTimeGetCurrent() < until) pump(0.005);
    pid_t actual = foreground();
    require(actual == app.processIdentifier,
            [NSString stringWithFormat:@"%@: expected foreground PID %d, got %d", label, app.processIdentifier, actual]);
}

static void finishCase(NSString *label) {
    [results addObject:@{@"case":label, @"status":@"passed", @"foreground_pid":@(foreground())}];
    printf("PASS %s\n", label.UTF8String);
    fflush(stdout);
}

static NSRunningApplication *openFixture(NSString *name) {
    NSURL *url = [NSURL fileURLWithPath:[testRoot stringByAppendingPathComponent:[name stringByAppendingString:@".app"]]];
    NSString *log = [testRoot stringByAppendingPathComponent:[name stringByAppendingString:@".events"]];
    [@"" writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    __block NSRunningApplication *opened = nil;
    __block NSError *failure = nil;
    __block BOOL done = NO;
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.activates = YES;
    config.createsNewApplicationInstance = YES;
    config.arguments = @[@"--event-log", log];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config completionHandler:^(NSRunningApplication *app, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            opened = [app retain];
            failure = [error retain];
            done = YES;
        });
    }];
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + 8.0;
    while (!done && CFAbsoluteTimeGetCurrent() < until) pump(0.01);
    NSString *message = [NSString stringWithFormat:@"Could not launch %@: %@", name, failure ?: @"no completion"];
    [failure release];
    require(done && opened.processIdentifier > 0, message);
    return opened;
}

static NSString *received(NSString *name) {
    NSString *path = [testRoot stringByAppendingPathComponent:[name stringByAppendingString:@".events"]];
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] ?: @"";
}

static void focusA(void) {
    [fixtureA activateWithOptions:0];
    expectFront(fixtureA, @"fixture setup");
    pump(0.25);
}

static void key(CGKeyCode keycode, BOOL down, BOOL repeat, CGEventFlags flags) {
    require(isFixture(foreground()), @"Another application took focus; stopped before sending a key");
    CGEventRef event = CGEventCreateKeyboardEvent(eventSource, keycode, down);
    require(event != NULL, @"Could not create a synthetic test event");
    CGEventSetFlags(event, flags);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, TestEventTag);
    CGEventSetIntegerValueField(event, kCGKeyboardEventAutorepeat, repeat);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    pump(0.005);
}

static void down(CGKeyCode code) { key(code, YES, NO, 0); }
static void up(CGKeyCode code) { key(code, NO, NO, 0); }
static void repeat(CGKeyCode code) { key(code, YES, YES, 0); }

// Drain only our tagged Command-Space after it has passed Puck. This avoids
// opening Spotlight/Tinycast or stealing their Carbon registration. It proves
// passthrough at the Quartz boundary; it does not prove Tinycast compatibility.
static CGEventRef drainCommand(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (commandSink) CGEventTapEnable(commandSink, true);
        return event;
    }
    if (!event) return event;
    if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == TestEventTag &&
        CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == kVK_Space &&
        (CGEventGetFlags(event) & kCGEventFlagMaskCommand)) {
        commandEdges++;
        return NULL;
    }
    return event;
}

static void suite(void) {
    focusA();
    down(kVK_Space); pump(0.04); up(kVK_Space); pump(0.1);
    require([received(@"FixtureA") isEqualToString:@"down 49 0\nup 49 0\n"], @"Single Space did not arrive exactly once in the receiver");
    finishCase(@"single Space preserved at real recipient");
    pump(0.25);

    down(kVK_Space); pump(0.04); down(kVK_ANSI_X); up(kVK_ANSI_X); up(kVK_Space); pump(0.1);
    require([received(@"FixtureA") hasSuffix:@"down 49 0\ndown 7 0\nup 7 0\nup 49 0\n"], @"Space replay and ordinary key order differ at the receiver");
    finishCase(@"ordinary early roll preserves replay order");
    pump(0.25);
    NSUInteger aBefore = received(@"FixtureA").length;
    NSUInteger bBefore = received(@"FixtureB").length;

    down(kVK_Space); pump(0.22); down(kVK_ANSI_B); expectFront(fixtureB, @"continuous B");
    down(kVK_ANSI_G); expectFront(fixtureA, @"continuous G while B held");
    up(kVK_ANSI_B); up(kVK_ANSI_G); repeat(kVK_Space); pump(1.0);
    down(kVK_ANSI_B); expectFront(fixtureB, @"continuous B after pause");
    repeat(kVK_ANSI_B); repeat(kVK_Space); up(kVK_ANSI_B); up(kVK_Space);
    finishCase(@"one held Space supports overlapping B G B and repeats");

    for (unsigned i = 0; i < 60; i++) {
        BOOL toB = foreground() == fixtureA.processIdentifier;
        CGKeyCode trigger = toB ? kVK_ANSI_B : kVK_ANSI_G;
        NSRunningApplication *target = toB ? fixtureB : fixtureA;
        // The previous trigger remains physically held during the next Space
        // down. Its release varies within the new hold or after activation.
        down(kVK_Space); pump(0.22); down(trigger);
        expectFront(target, [NSString stringWithFormat:@"rapid rearm %u", i]);
        up(kVK_Space); pump(0.002 + (i % 7) * 0.002);
        down(kVK_Space);
        if (i % 2 == 0) up(trigger);
        pump(0.22);
        CGKeyCode next = toB ? kVK_ANSI_G : kVK_ANSI_B;
        NSRunningApplication *nextTarget = toB ? fixtureA : fixtureB;
        down(next); expectFront(nextTarget, [NSString stringWithFormat:@"overlapping new hold %u", i]);
        if (i % 2 != 0) up(trigger);
        up(next); up(kVK_Space); pump(0.003);
    }
    finishCase(@"120 foreground-checked immediate holds with varied old-key release order");

    focusA();
    down(kVK_Space); pump(0.22); down(kVK_ANSI_B); expectFront(fixtureB, @"same-key first hold");
    up(kVK_Space); down(kVK_Space); up(kVK_ANSI_B);
    [fixtureA activateWithOptions:0];
    expectFront(fixtureA, @"same-key independent focus setup");
    pump(0.22); down(kVK_ANSI_B); expectFront(fixtureB, @"same-key fresh press");
    up(kVK_ANSI_B); up(kVK_Space);
    finishCase(@"same trigger can activate again on a fresh hold");

    for (unsigned i = 0; i < 20; i++) {
        focusA();
        down(kVK_Space); pump(0.22); down(kVK_ANSI_B); down(kVK_ANSI_G);
        up(kVK_ANSI_B); up(kVK_ANSI_G); up(kVK_Space); pump(0.3);
        expectFront(fixtureA, @"fast burst final request");
        pump(0.2);
        require(foreground() == fixtureA.processIdentifier, @"An older activation stole focus after the final request");
    }
    finishCase(@"20 rapid B G bursts settle on the final requested app");

    pump(0.1);
    require(received(@"FixtureA").length == aBefore && received(@"FixtureB").length == bBefore,
            @"Shortcut edges leaked to a fixture app");
    finishCase(@"shortcut edges never become ordinary fixture input");

    key(kVK_Space, YES, NO, kCGEventFlagMaskCommand);
    key(kVK_Space, NO, NO, kCGEventFlagMaskCommand); pump(0.1);
    require(commandEdges == 2, @"Command Space did not pass Puck to the downstream Quartz observer");
    finishCase(@"Command Space passes through the actual tap");
}

static void report(NSString *status, NSString *reason) {
    const char *commit = getenv("PUCK_TEST_COMMIT");
    NSDictionary *value = @{
        @"status":status, @"reason":reason ?: @"",
        @"kind":@"real-macOS-Quartz-with-synthetic-input",
        @"physical_keyboard_tested":@NO, @"tinycast_end_to_end_tested":@NO,
        @"commit":commit ? [NSString stringWithUTF8String:commit] : @"unknown",
        @"os":NSProcessInfo.processInfo.operatingSystemVersionString,
        @"cases":results ?: @[]
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:NULL];
    [json writeToFile:[testRoot stringByAppendingPathComponent:@"result.json"] atomically:YES];
    printf("%s: %s\n", status.UTF8String, (reason ?: @"").UTF8String);
    fflush(stdout);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) { fprintf(stderr, "Usage: PuckInputHarness <fixture directory>\n"); return 2; }
        testRoot = [[NSString stringWithUTF8String:argv[1]] copy];
        results = [NSMutableArray new];
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        if (!AXIsProcessTrusted() || !CGPreflightPostEventAccess()) {
            report(@"BLOCKED", @"Accessibility and event-post permission are required. No permissions or TCC database were changed.");
            return 77;
        }
        if (sl_other() || [NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.solo.puck"].count) {
            report(@"BLOCKED", @"A daily launcher is running. Stop it in an authorized desktop session before this isolated test.");
            return 77;
        }
        if (foreground() <= 0 || [NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier isEqualToString:@"com.apple.loginwindow"]) {
            report(@"BLOCKED", @"An unlocked interactive macOS desktop is required.");
            return 77;
        }
        int status = 1;
        @try {
            fixtureA = openFixture(@"FixtureA");
            fixtureB = openFixture(@"FixtureB");
            char *paths[] = {(char *)[testRoot stringByAppendingPathComponent:@"FixtureB.app"].UTF8String,
                             (char *)[testRoot stringByAppendingPathComponent:@"FixtureA.app"].UTF8String};
            uint16_t keys[] = {kVK_ANSI_B, kVK_ANSI_G};
            sl_set(keys, paths, 2); sl_timing(200, 200);
            const char *failure = sl_start();
            require(failure == NULL, failure ? [NSString stringWithUTF8String:failure] : @"");
            eventSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
            require(eventSource != NULL, @"Could not create the synthetic event source");
            CGEventSourceSetLocalEventsSuppressionInterval(eventSource, 0);
            CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp);
            commandSink = CGEventTapCreate(kCGSessionEventTap, kCGTailAppendEventTap, kCGEventTapOptionDefault, mask, drainCommand, NULL);
            require(commandSink != NULL, @"Could not create the bounded downstream Command-Space observer");
            commandSource = CFMachPortCreateRunLoopSource(NULL, commandSink, 0);
            require(commandSource != NULL, @"Could not attach the downstream observer");
            CFRunLoopAddSource(CFRunLoopGetMain(), commandSource, kCFRunLoopCommonModes);
            CGEventTapEnable(commandSink, true);
            suite();
            report(@"PASSED", @"Synthetic integration cases passed; physical keyboard and Tinycast remain separate acceptance gates.");
            status = 0;
        } @catch (NSException *exception) {
            report(@"FAILED", exception.reason);
        } @finally {
            // Only release synthetic keys while a fixture owns focus. No user
            // application receives cleanup input after an external focus change.
            if (eventSource && isFixture(foreground())) {
                for (unsigned i = 0; i < 3; i++) {
                    CGKeyCode code = i == 0 ? kVK_Space : i == 1 ? kVK_ANSI_B : kVK_ANSI_G;
                    CGEventRef event = CGEventCreateKeyboardEvent(eventSource, code, false);
                    if (event) { CGEventSetFlags(event, 0); CGEventSetIntegerValueField(event, kCGEventSourceUserData, TestEventTag); CGEventPost(kCGHIDEventTap, event); CFRelease(event); }
                }
                pump(0.05);
            }
            sl_stop();
            if (commandSource) { CFRunLoopRemoveSource(CFRunLoopGetMain(), commandSource, kCFRunLoopCommonModes); CFRelease(commandSource); }
            if (commandSink) { CFMachPortInvalidate(commandSink); CFRelease(commandSink); }
            if (eventSource) CFRelease(eventSource);
            [fixtureA terminate]; [fixtureB terminate]; pump(0.1);
            [fixtureA release]; [fixtureB release];
        }
        return status;
    }
}
