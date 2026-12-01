#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <time.h>

static CGEventTapCallBack observedNativeCallback;
static CGEventRef observeNativeCallback(CGEventTapProxy, CGEventType, CGEventRef, void *);
static void observeReplay(CGEventTapProxy, CGEventRef);
static CFMachPortRef observeTapCreate(CGEventTapLocation location, CGEventTapPlacement placement,
                                    CGEventTapOptions options, CGEventMask events,
                                    CGEventTapCallBack callback, void *context) {
    observedNativeCallback = callback;
    return CGEventTapCreate(location, placement, options, events, observeNativeCallback, context);
}
// Observe the actual API calls; retain real Quartz delivery and production state.
#define CGEventTapCreate observeTapCreate
#define CGEventTapPostEvent observeReplay
#include "../../input_darwin.m"
#undef CGEventTapCreate
#undef CGEventTapPostEvent

// This executable uses the actual native listener above, real Quartz delivery,
// and independent foreground queries. It is not a physical-keyboard test.
static const int64_t TestEventTag = INT64_C(0x5055434b453245);
static NSRunningApplication *fixtureA, *fixtureB;
static CGEventSourceRef eventSource;
static NSString *testRoot;
static NSMutableArray *results;
static NSMutableArray *foregroundChecks;
static bool syntheticHeld[VirtualKeyCount];
static CFAbsoluteTime started;
static NSString *receiverPrefix = @"";
static NSUInteger commandEdges;
static unsigned holdPairs = 60;
static unsigned neutralFlagsSeen;
static unsigned neutralFlagsPassed;
static CFMachPortRef commandSink;
static CFRunLoopSourceRef commandSource;

// Bounded harness-only evidence. No trace is compiled into the shipped app.
// Untagged key codes are redacted; interrupts retain only type/flags/timing.
typedef struct {
    const char *stage;
    uint64_t sequence, monotonicNs, rawUptimeNs, eventNs, ticket;
    double wall;
    CGEventType type;
    CGEventFlags flags;
    int key, repeat, sourcePid, returned, depth;
    bool tagged, enabled, secure;
    Gesture state;
} NativeTrace;
enum { TraceCapacity = 512 };
static NativeTrace nativeTrace[TraceCapacity];
static uint64_t nativeTraceCount;
static int callbackDepth;

static uint64_t monotonicNs(void) {
    struct timespec value;
    clock_gettime(CLOCK_MONOTONIC, &value);
    return (uint64_t)value.tv_sec * UINT64_C(1000000000) + (uint64_t)value.tv_nsec;
}

static void traceEvent(const char *stage, CGEventType type, CGEventRef event, int returned) {
    bool keyboard = type == kCGEventKeyDown || type == kCGEventKeyUp || type == kCGEventFlagsChanged;
    bool tagged = event && CGEventGetIntegerValueField(event, kCGEventSourceUserData) == TestEventTag;
    uint64_t sequence = nativeTraceCount++;
    NativeTrace *row = &nativeTrace[sequence % TraceCapacity];
    *row = (NativeTrace){
        .stage = stage, .sequence = sequence, .monotonicNs = monotonicNs(),
        .rawUptimeNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
        .wall = CFAbsoluteTimeGetCurrent(), .type = type,
        .eventNs = event ? CGEventGetTimestamp(event) : 0,
        .flags = event ? CGEventGetFlags(event) : 0,
        .key = tagged && keyboard ? (int)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) : -1,
        .repeat = keyboard && event ? (int)CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) : 0,
        .sourcePid = event ? (int)CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) : 0,
        .tagged = tagged, .returned = returned, .depth = callbackDepth,
        .enabled = tap && CGEventTapIsEnabled(tap), .secure = IsSecureEventInputEnabled(),
        .state = gesture, .ticket = latestActivation
    };
}

static bool taggedNeutralFlags(CGEventType type, CGEventRef event) {
    const CGEventFlags modifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    return event && type == kCGEventFlagsChanged &&
        CGEventGetIntegerValueField(event, kCGEventSourceUserData) == TestEventTag &&
        (CGEventGetFlags(event) & modifiers) == 0;
}

static CGEventRef observeNativeCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    ++callbackDepth;
    traceEvent("enter", type, event, -1);
    if (taggedNeutralFlags(type, event)) ++neutralFlagsSeen;
    CGEventRef passed = observedNativeCallback(proxy, type, event, context);
    traceEvent("exit", type, event, passed != NULL);
    --callbackDepth;
    return passed;
}

static void observeReplay(CGEventTapProxy proxy, CGEventRef event) {
    traceEvent("replay", CGEventGetType(event), event, 1);
    CGEventTapPostEvent(proxy, event);
}

static void writeTrace(void) {
    FILE *file = fopen([testRoot stringByAppendingPathComponent:@"native-trace.jsonl"].fileSystemRepresentation, "w");
    if (!file) return;
    uint64_t begin = nativeTraceCount > TraceCapacity ? nativeTraceCount - TraceCapacity : 0;
    for (uint64_t i = begin; i < nativeTraceCount; ++i) {
        const NativeTrace *r = &nativeTrace[i % TraceCapacity];
        fprintf(file, "{\"seq\":%llu,\"stage\":\"%s\",\"mono_ns\":%llu,\"raw_uptime_ns\":%llu,\"wall\":%.9f,\"event_ns\":%llu,\"type\":%u,\"key\":%d,\"repeat\":%d,\"flags\":%llu,\"tagged\":%d,\"source_pid\":%d,\"returned\":%d,\"depth\":%d,\"enabled\":%d,\"secure\":%d,\"phase\":%d,\"began\":%llu,\"last_typing\":%llu,\"has_typing\":%d,\"consumed\":\"%016llx\",\"release_only\":\"%016llx\",\"typing_down\":\"%016llx\",\"ticket\":%llu}\n",
                (unsigned long long)r->sequence, r->stage, (unsigned long long)r->monotonicNs,
                (unsigned long long)r->rawUptimeNs, r->wall,
                (unsigned long long)r->eventNs, (unsigned)r->type, r->key, r->repeat,
                (unsigned long long)r->flags, r->tagged, r->sourcePid, r->returned, r->depth,
                r->enabled, r->secure, r->state.phase, (unsigned long long)r->state.began,
                (unsigned long long)r->state.lastTyping, r->state.hasTyping,
                (unsigned long long)r->state.consumed[0], (unsigned long long)r->state.releaseOnly[0],
                (unsigned long long)r->state.typingDown[0], (unsigned long long)r->ticket);
    }
    fclose(file);
}

static void pump(double seconds) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + seconds;
    while (CFAbsoluteTimeGetCurrent() < until)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, fmax(0, fmin(0.01, until - CFAbsoluteTimeGetCurrent())), false);
}

static void require(BOOL condition, NSString *message) {
    if (!condition) @throw [NSException exceptionWithName:@"PuckE2EFailure" reason:message userInfo:nil];
}

static BOOL waitFor(BOOL (^predicate)(void), double seconds) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + seconds;
    while (!predicate() && CFAbsoluteTimeGetCurrent() < until) pump(0.005);
    return predicate();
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
    [foregroundChecks addObject:@{@"check":label, @"expected_pid":@(app.processIdentifier),
                                  @"actual_pid":@(actual), @"passed":@(actual == app.processIdentifier)}];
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
    NSString *ready = [log stringByAppendingString:@".ready"];
    [NSFileManager.defaultManager removeItemAtPath:ready error:NULL];
    [@"" writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    __block NSRunningApplication *opened = nil;
    __block NSError *failure = nil;
    __block BOOL done = NO;
    __block BOOL abandoned = NO;
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.activates = YES;
    config.createsNewApplicationInstance = YES;
    config.arguments = @[@"--event-log", log];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config completionHandler:^(NSRunningApplication *app, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (abandoned) { [app terminate]; return; }
            opened = [app retain];
            failure = [error retain];
            done = YES;
        });
    }];
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + 8.0;
    while (!done && CFAbsoluteTimeGetCurrent() < until) pump(0.01);
    NSString *message = [NSString stringWithFormat:@"Could not launch %@: %@", name, failure ?: @"no completion"];
    [failure release];
    @try {
        require(done && opened.processIdentifier > 0, message);
        BOOL responderReady = waitFor(^BOOL {
            NSString *value = [NSString stringWithContentsOfFile:ready encoding:NSUTF8StringEncoding error:NULL];
            return value.intValue == opened.processIdentifier;
        }, 4.0);
        require(responderReady, [NSString stringWithFormat:@"%@ never confirmed first-responder readiness", name]);
        expectFront(opened, [name stringByAppendingString:@" ready foreground"]);
    } @catch (NSException *exception) {
        abandoned = YES;
        [opened terminate];
        [opened release];
        @throw;
    }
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
    require(foreground() == fixtureA.processIdentifier, @"Fixture lost foreground during setup settling");
}

static void key(CGKeyCode keycode, BOOL down, BOOL repeat, CGEventFlags flags) {
    require(isFixture(foreground()), @"Another application took focus; stopped before sending a key");
    CGEventRef event = CGEventCreateKeyboardEvent(eventSource, keycode, down);
    require(event != NULL, @"Could not create a synthetic test event");
    CGEventSetFlags(event, flags);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, TestEventTag);
    CGEventSetIntegerValueField(event, kCGKeyboardEventAutorepeat, repeat);
    traceEvent("inject", down ? kCGEventKeyDown : kCGEventKeyUp, event, -1);
    CGEventPost(kCGHIDEventTap, event);
    syntheticHeld[keycode] = down;
    CFRelease(event);
    pump(0.005);
}

static void down(CGKeyCode code) { key(code, YES, NO, 0); }
static void up(CGKeyCode code) { key(code, NO, NO, 0); }
static void repeat(CGKeyCode code) { key(code, YES, YES, 0); }

static void neutralFlags(void) {
    require(isFixture(foreground()), @"Fixture focus is required before a test modifier notification");
    CGEventRef event = CGEventCreateKeyboardEvent(eventSource, kVK_Command, false);
    require(event != NULL, @"Could not create a modifier notification");
    CGEventSetType(event, kCGEventFlagsChanged);
    CGEventSetFlags(event, 0);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, TestEventTag);
    unsigned before = neutralFlagsSeen;
    unsigned passedBefore = neutralFlagsPassed;
    traceEvent("inject", kCGEventFlagsChanged, event, -1);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    require(waitFor(^BOOL { return neutralFlagsSeen > before && neutralFlagsPassed > passedBefore; }, 2.0),
            @"The neutral modifier notification did not pass through both real event taps");
}

// Drain only our tagged Command-Space after it has passed Puck. This avoids
// opening Spotlight/Tinycast or stealing their Carbon registration. It proves
// passthrough at the Quartz boundary; it does not prove Tinycast compatibility.
static CGEventRef drainCommand(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (commandSink) CGEventTapEnable(commandSink, true);
        return event;
    }
    if (!event) return event;
    if (taggedNeutralFlags(type, event)) { ++neutralFlagsPassed; return event; }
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
    NSString *singleExpected = [receiverPrefix stringByAppendingString:@"down 49 0\nup 49 0\n"];
    down(kVK_Space); pump(0.04); up(kVK_Space);
    require(waitFor(^BOOL { return [received(@"FixtureA") isEqualToString:singleExpected]; }, 2.0),
            @"Single Space did not arrive exactly once in the receiver");
    finishCase(@"single Space preserved at real recipient");
    pump(0.25);

    NSString *beforeRoll = received(@"FixtureA");
    NSString *expectedRoll = [beforeRoll stringByAppendingString:@"down 49 0\ndown 7 0\nup 7 0\nup 49 0\n"];
    down(kVK_Space); pump(0.04); down(kVK_ANSI_X); up(kVK_ANSI_X); up(kVK_Space);
    require(waitFor(^BOOL { return [received(@"FixtureA") isEqualToString:expectedRoll]; }, 2.0),
            @"Space replay and ordinary key order differ at the receiver");
    finishCase(@"ordinary early roll preserves replay order");
    pump(0.25);
    NSString *expectedInput = [receiverPrefix stringByAppendingString:@"down 49 0\nup 49 0\ndown 49 0\ndown 7 0\nup 7 0\nup 49 0\n"];

    down(kVK_Space); pump(0.22); down(kVK_ANSI_B); expectFront(fixtureB, @"continuous B");
    down(kVK_ANSI_G); expectFront(fixtureA, @"continuous G while B held");
    up(kVK_ANSI_B); up(kVK_ANSI_G); repeat(kVK_Space); pump(1.0);
    down(kVK_ANSI_B); expectFront(fixtureB, @"continuous B after pause");
    repeat(kVK_ANSI_B); repeat(kVK_Space); up(kVK_ANSI_B); up(kVK_Space);
    finishCase(@"one held Space supports overlapping B G B and repeats");

    focusA();
    down(kVK_Space); pump(0.10); neutralFlags(); pump(0.12);
    down(kVK_ANSI_B); expectFront(fixtureB, @"held Space survives a neutral modifier notification");
    up(kVK_ANSI_B); up(kVK_Space);
    finishCase(@"neutral modifier notifications preserve an accepted Space hold");

    for (unsigned i = 0; i < holdPairs; i++) {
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
    finishCase([NSString stringWithFormat:@"%u foreground-checked immediate holds with varied old-key release order", holdPairs * 2]);

    focusA();
    down(kVK_Space); pump(0.22); down(kVK_ANSI_B); expectFront(fixtureB, @"same-key first hold");
    up(kVK_Space); down(kVK_Space); up(kVK_ANSI_B);
    [fixtureA activateWithOptions:0];
    expectFront(fixtureA, @"same-key independent focus setup");
    pump(0.22); down(kVK_ANSI_B); expectFront(fixtureB, @"same-key fresh press");
    up(kVK_ANSI_B); up(kVK_Space);
    finishCase(@"same trigger can activate again on a fresh hold");

    for (unsigned i = 0; i < 20; i++) {
        [fixtureB activateWithOptions:0];
        expectFront(fixtureB, @"burst setup differs from final target");
        pump(0.25);
        require(foreground() == fixtureB.processIdentifier, @"Burst setup lost its distinct starting foreground");
        down(kVK_Space); pump(0.22); down(kVK_ANSI_B); down(kVK_ANSI_G);
        up(kVK_ANSI_B); up(kVK_ANSI_G); up(kVK_Space);
        expectFront(fixtureA, @"fast burst final request");
        CFAbsoluteTime stableUntil = CFAbsoluteTimeGetCurrent() + 2.0;
        while (CFAbsoluteTimeGetCurrent() < stableUntil) {
            pump(0.01);
            require(foreground() == fixtureA.processIdentifier, @"An older activation stole focus after the final request");
        }
    }
    finishCase(@"20 rapid B G bursts settle on the final requested app");

    pump(0.1);
    require([received(@"FixtureA") isEqualToString:expectedInput] && [received(@"FixtureB") isEqualToString:@""],
            @"Shortcut edges leaked to a fixture app");
    finishCase(@"shortcut edges never become ordinary fixture input");

    key(kVK_Space, YES, NO, kCGEventFlagMaskCommand);
    key(kVK_Space, NO, NO, kCGEventFlagMaskCommand); pump(0.01);
    require(commandEdges == 2, @"Command Space did not pass Puck to the downstream Quartz observer");
    finishCase(@"Command Space passes through the actual tap");
    down(kVK_Space); pump(0.22); down(kVK_ANSI_B);
    expectFront(fixtureB, @"ordinary hold immediately after Command Space");
    up(kVK_ANSI_B); up(kVK_Space);
    finishCase(@"Command Space creates no cooldown before a new ordinary hold");
    pump(0.1);
    require([received(@"FixtureA") isEqualToString:expectedInput] && [received(@"FixtureB") isEqualToString:@""],
            @"Final shortcut edges leaked to a fixture app");
}

static void report(NSString *status, NSString *reason) {
    writeTrace();
    const char *commit = getenv("PUCK_TEST_COMMIT");
    NSData *manifestData = [NSData dataWithContentsOfFile:[testRoot stringByAppendingPathComponent:@"source-manifest.json"]];
    id manifest = manifestData ? [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:NULL] : nil;
    NSDictionary *value = @{
        @"status":status, @"reason":reason ?: @"",
        @"kind":@"real-macOS-Quartz-with-synthetic-input",
        @"physical_keyboard_tested":@NO, @"tinycast_end_to_end_tested":@NO,
        @"commit":commit ? [NSString stringWithUTF8String:commit] : @"unknown",
        @"source_manifest":[manifest isKindOfClass:NSDictionary.class] ? manifest : @{@"missing":@YES},
        @"os":NSProcessInfo.processInfo.operatingSystemVersionString,
        @"duration_seconds":@(CFAbsoluteTimeGetCurrent() - started),
        @"hold_pairs":@(holdPairs),
        @"foreground_checks":foregroundChecks ?: @[],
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
        foregroundChecks = [NSMutableArray new];
        started = CFAbsoluteTimeGetCurrent();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        if (!AXIsProcessTrusted() || !CGPreflightPostEventAccess()) {
            report(@"BLOCKED", @"Accessibility and event-post permission are required. No permissions or TCC database were changed.");
            return 77;
        }
        if (IsSecureEventInputEnabled()) {
            report(@"BLOCKED", @"Secure Input is active; no keys were injected and the setting was not changed.");
            return 77;
        }
        if (sl_other() || [NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.solo.puck"].count) {
            report(@"BLOCKED", @"A daily launcher is running. Stop it in an authorized desktop session before this isolated test.");
            return 77;
        }
        for (NSString *name in @[@"FixtureA", @"FixtureB"]) {
            NSString *identifier = [@"local.puck.e2e." stringByAppendingString:name];
            if ([NSRunningApplication runningApplicationsWithBundleIdentifier:identifier].count) {
                report(@"BLOCKED", @"An earlier test fixture is still running; no existing instance was reused or terminated.");
                return 77;
            }
        }
        if (foreground() <= 0 || [NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier isEqualToString:@"com.apple.loginwindow"]) {
            report(@"BLOCKED", @"An unlocked interactive macOS desktop is required.");
            return 77;
        }
        int status = 1;
        @try {
            const char *count = getenv("PUCK_TEST_HOLD_PAIRS");
            if (count) {
                char *end = NULL;
                unsigned long value = strtoul(count, &end, 10);
                require(end != count && *end == '\0' && value >= 1 && value <= 1000,
                        @"PUCK_TEST_HOLD_PAIRS must be between 1 and 1000");
                holdPairs = (unsigned)value;
            }
            fixtureA = openFixture(@"FixtureA");
            fixtureB = openFixture(@"FixtureB");
            eventSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
            require(eventSource != NULL, @"Could not create the synthetic event source");
            CGEventSourceSetLocalEventsSuppressionInterval(eventSource, 0);
            focusA();
            down(kVK_ANSI_X); up(kVK_ANSI_X);
            receiverPrefix = @"down 7 0\nup 7 0\n";
            require(waitFor(^BOOL { return [received(@"FixtureA") isEqualToString:receiverPrefix]; }, 2.0),
                    @"Input preflight failed before Puck started: injection, tagging, or fixture delivery is unavailable");
            finishCase(@"independent injection and receiver preflight before Puck starts");
            char *paths[] = {(char *)[testRoot stringByAppendingPathComponent:@"FixtureB.app"].UTF8String,
                             (char *)[testRoot stringByAppendingPathComponent:@"FixtureA.app"].UTF8String};
            uint16_t keys[] = {kVK_ANSI_B, kVK_ANSI_G};
            sl_set(keys, paths, 2); sl_timing(200, 200);
            const char *failure = sl_start();
            require(failure == NULL, failure ? [NSString stringWithUTF8String:failure] : @"");
            CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventFlagsChanged);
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
                for (CGKeyCode code = 0; code < VirtualKeyCount; code++) {
                    if (!syntheticHeld[code]) continue;
                    CGEventRef event = CGEventCreateKeyboardEvent(eventSource, code, false);
                    if (event) { CGEventSetFlags(event, 0); CGEventSetIntegerValueField(event, kCGEventSourceUserData, TestEventTag + 1); CGEventPost(kCGHIDEventTap, event); CFRelease(event); }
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
