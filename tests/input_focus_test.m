#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char output[128];
static size_t outputSize;
static unsigned caseCount;

static void emit(char c) {
    if (outputSize == sizeof output - 1) abort();
    output[outputSize++] = c;
}

// Substitute only macOS services. Start the real listener, exercise its registered
// tap and workspace observer, and record what would go downstream or launch.
@interface TestApplication : NSObject
@property pid_t processIdentifier;
@property (readonly) NSString *bundleIdentifier;
+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)identifier;
- (BOOL)activateWithOptions:(NSApplicationActivationOptions)options;
@end

static bool deferLaunches;
static void didActivate(TestApplication *app);

@implementation TestApplication
- (NSString *)bundleIdentifier { return @"test.input-focus"; }
+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)identifier { return @[]; }
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:TestApplication.class] && self.processIdentifier == [other processIdentifier];
}
- (NSUInteger)hash { return (NSUInteger)self.processIdentifier; }
- (BOOL)activateWithOptions:(NSApplicationActivationOptions)options { didActivate(self); return YES; }
@end

@interface TestLaunch : NSObject
@property(retain) TestApplication *application;
@property BOOL activates;
@property(copy) void (^completion)(TestApplication *, NSError *);
@end
@implementation TestLaunch
@end
static NSMutableArray *queuedLaunches;

static void completeLaunch(NSUInteger index) {
    if (index >= queuedLaunches.count) abort();
    id value = queuedLaunches[index];
    if (value == NSNull.null) abort();
    TestLaunch *launch = [value retain];
    queuedLaunches[index] = NSNull.null;
    if (launch.activates) [launch.application activateWithOptions:0];
    if (launch.completion) launch.completion(launch.application, nil);
    [launch release];
}

@interface TestWorkspace : NSObject
@property (retain) TestApplication *frontmostApplication;
@property (retain) NSNotificationCenter *notificationCenter;
+ (instancetype)sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
- (void)openApplicationAtURL:(NSURL *)url configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(TestApplication *, NSError *))completion;
@end

@implementation TestWorkspace
+ (instancetype)sharedWorkspace {
    static TestWorkspace *shared;
    if (!shared) {
        shared = [TestWorkspace new];
        shared.notificationCenter = [[[NSNotificationCenter alloc] init] autorelease];
    }
    return shared;
}
- (BOOL)openURL:(NSURL *)url { abort(); }
- (void)openApplicationAtURL:(NSURL *)url configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(TestApplication *, NSError *))completion {
    TestApplication *app = [[[TestApplication alloc] init] autorelease];
    if ([url.lastPathComponent isEqualToString:@"B.app"]) app.processIdentifier = 300;
    else if ([url.lastPathComponent isEqualToString:@"G.app"]) app.processIdentifier = 400;
    else abort();
    TestLaunch *launch = [[[TestLaunch alloc] init] autorelease];
    launch.application = app;
    launch.activates = configuration.activates;
    launch.completion = completion;
    [queuedLaunches addObject:launch];
    if (!deferLaunches) completeLaunch(queuedLaunches.count - 1);
}
@end

static void didActivate(TestApplication *app) {
    if (app.processIdentifier == 300) emit('!');
    else if (app.processIdentifier == 400) emit('*');
    else abort();
    // Most focus tests control the system focus and notification separately.
    // Deferred-launch tests additionally model the real activation side effect.
    if (deferLaunches) TestWorkspace.sharedWorkspace.frontmostApplication = app;
}

static CGEventTapCallBack keyboardTap;
static void *keyboardContext;
static bool tapEnabled;
static bool secureInput;
static bool copyFails;
static bool physicalKeys[128];


static void portCallback(CFMachPortRef port, void *message, CFIndex size, void *info) {}

static CFMachPortRef testTapCreate(CGEventTapLocation location, CGEventTapPlacement placement,
                                  CGEventTapOptions options, CGEventMask events,
                                  CGEventTapCallBack callback, void *context) {
    keyboardTap = callback;
    keyboardContext = context;
    return CFMachPortCreate(NULL, portCallback, NULL, NULL);
}

static void testTapEnable(CFMachPortRef port, bool enable) { tapEnabled = enable; }
static bool testTapEnabled(CFMachPortRef port) { return tapEnabled; }
static bool testTrusted(void) { return true; }
static Boolean testSecure(void) { return secureInput; }
static CGEventRef testEventCopy(CGEventRef event) { return copyFails ? NULL : CGEventCreateCopy(event); }
static bool testKeyState(CGEventSourceStateID sourceState, CGKeyCode key) {
    return key < 128 && physicalKeys[key];
}

static void downstream(CGEventRef event) {
    int64_t key = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    char c = key == kVK_Space ? 's' : key == kVK_ANSI_B ? 'b' : key == kVK_ANSI_G ? 'g' : 'x';
    emit(CGEventGetType(event) == kCGEventKeyUp ? (char)(c - 'a' + 'A') : c);
}

static void testTapPost(CGEventTapProxy proxy, CGEventRef event) { downstream(event); }
static void testDispatchAsync(dispatch_queue_t queue, dispatch_block_t block) { block(); }

#define NSWorkspace TestWorkspace
#define NSRunningApplication TestApplication
#define CGEventTapCreate testTapCreate
#define CGEventTapEnable testTapEnable
#define CGEventTapIsEnabled testTapEnabled
#define CGEventTapPostEvent testTapPost
#define CGEventCreateCopy testEventCopy
#define CGEventSourceKeyState testKeyState
#define AXIsProcessTrusted testTrusted
#define IsSecureEventInputEnabled testSecure
#define dispatch_async testDispatchAsync
#ifndef PUCK_INPUT_IMPLEMENTATION
#define PUCK_INPUT_IMPLEMENTATION "../input_darwin.m"
#endif
#include PUCK_INPUT_IMPLEMENTATION
#undef dispatch_async
#undef IsSecureEventInputEnabled
#undef AXIsProcessTrusted
#undef CGEventTapPostEvent
#undef CGEventCreateCopy
#undef CGEventSourceKeyState
#undef CGEventTapIsEnabled
#undef CGEventTapEnable
#undef CGEventTapCreate
#undef NSRunningApplication
#undef NSWorkspace

enum { S = kVK_Space, B = kVK_ANSI_B, G = kVK_ANSI_G, X = kVK_ANSI_X };
enum { A = 100, Other = 200 };
typedef struct { unsigned ms; int key, kind; } Input;
enum { DownKey, UpKey, RepeatKey, Frontmost, ActivationNotice,
       DisableTimeout, DisableUserInput, CopyFailure, SecureInput,
       CommandDownKey, CommandUpKey, ShiftDownKey, LostUpKey,
       DeferLaunches, CompleteLaunch, StopListener, MouseDown, FlagsChange,
       ClearMappings, MapOnlyG };
#define D(t,k) {t,k,DownKey}
#define U(t,k) {t,k,UpKey}
#define R(t,k) {t,k,RepeatKey}
#define FRONT(t,pid) {t,pid,Frontmost}
#define NOTICE(t,pid) {t,pid,ActivationNotice}
#define DISABLE_TIMEOUT(t) {t,0,DisableTimeout}
#define DISABLE_USER(t) {t,0,DisableUserInput}
#define COPY_FAILURE(t,value) {t,value,CopyFailure}
#define COMMAND_D(t,k) {t,k,CommandDownKey}
#define COMMAND_U(t,k) {t,k,CommandUpKey}
#define SHIFT_D(t,k) {t,k,ShiftDownKey}
#define LOST_U(t,k) {t,k,LostUpKey}
#define DEFER_LAUNCHES(t) {t,0,DeferLaunches}
#define COMPLETE_LAUNCH(t,index) {t,index,CompleteLaunch}
#define STOP_LISTENER(t) {t,0,StopListener}
#define CLICK(t) {t,0,MouseDown}
#define FLAGS(t,value) {t,(int)(value),FlagsChange}
#define SECURE_INPUT(t,value) {t,value,SecureInput}
#define CLEAR_MAPPINGS(t) {t,0,ClearMappings}
#define MAP_ONLY_G(t) {t,0,MapOnlyG}
#define FIRST_CHORD D(100,S), D(310,B), U(330,B), U(340,S)
#define NEXT_CHORD D(590,G), U(600,G), U(610,S)
#define CASE(label,expected,...) do { \
    const Input inputs[] = {__VA_ARGS__}; \
    failures += run(label, expected, inputs, sizeof inputs / sizeof *inputs); \
} while (0)

static TestApplication *application(pid_t pid) {
    if (pid <= 0) return nil;
    TestApplication *app = [[[TestApplication alloc] init] autorelease];
    app.processIdentifier = pid;
    return app;
}

static int run(const char *label, const char *expected, const Input *inputs, size_t count) {
    const char *selected = getenv("PUCK_TEST_CASE");
    if (selected && strcmp(selected, label)) return 0;
    ++caseCount;
    TestWorkspace *ws = TestWorkspace.sharedWorkspace;
    memset(physicalKeys, 0, sizeof physicalKeys);
    secureInput = false;
    copyFails = false;
    deferLaunches = false;
    if (!queuedLaunches) queuedLaunches = [NSMutableArray new];
    [queuedLaunches removeAllObjects];
    ws.frontmostApplication = application(A);
    uint16_t keys[] = {B, G};
    char *paths[] = {"/unused/B.app", "/unused/G.app"};
    sl_set(keys, paths, 2);
    const char *error = sl_start();
    if (error) { fprintf(stderr, "Could not start input harness: %s\n", error); exit(1); }
    outputSize = 0;
    for (size_t i = 0; i < count; ++i) {
        const Input in = inputs[i];
        if (in.kind == DeferLaunches) {
            deferLaunches = true;
        } else if (in.kind == CompleteLaunch) {
            completeLaunch((NSUInteger)in.key);
        } else if (in.kind == StopListener) {
            sl_stop();
        } else if (in.kind == ClearMappings) {
            sl_set(NULL, NULL, 0);
        } else if (in.kind == MapOnlyG) {
            uint16_t key = G;
            char *path = "/unused/G.app";
            sl_set(&key, &path, 1);
        } else if (in.kind == MouseDown) {
            CGEventRef event = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointZero, kCGMouseButtonLeft);
            if (!event) abort();
            CGEventSetTimestamp(event, in.ms * 1000000ULL);
            if (keyboardTap((CGEventTapProxy)&keyboardTap, kCGEventLeftMouseDown, event, keyboardContext)) emit('m');
            CFRelease(event);
        } else if (in.kind == FlagsChange) {
            CGEventRef event = CGEventCreateKeyboardEvent(NULL, kVK_Command, false);
            if (!event) abort();
            CGEventSetType(event, kCGEventFlagsChanged);
            CGEventSetFlags(event, (CGEventFlags)in.key);
            CGEventSetTimestamp(event, in.ms * 1000000ULL);
            if (keyboardTap((CGEventTapProxy)&keyboardTap, kCGEventFlagsChanged, event, keyboardContext)) emit('f');
            CFRelease(event);
        } else if (in.kind == DisableTimeout || in.kind == DisableUserInput) {
            tapEnabled = false;
            CGEventRef notification = CGEventCreate(NULL);
            if (!notification) abort();
            keyboardTap((CGEventTapProxy)&keyboardTap,
                        in.kind == DisableTimeout ? kCGEventTapDisabledByTimeout : kCGEventTapDisabledByUserInput,
                        notification, keyboardContext);
            CFRelease(notification);
            if (!tapEnabled) { fprintf(stderr, "FAIL %s: disabled tap was not re-enabled\n", label); sl_stop(); return 1; }
        } else if (in.kind == CopyFailure) {
            copyFails = in.key != 0;
        } else if (in.kind == SecureInput) {
            secureInput = in.key != 0;
        } else if (in.kind == LostUpKey) {
            physicalKeys[in.key] = false;
        } else if (in.kind == Frontmost) {
            ws.frontmostApplication = application(in.key);
        } else if (in.kind == ActivationNotice) {
            [ws.notificationCenter postNotificationName:NSWorkspaceDidActivateApplicationNotification
                                                object:ws
                                              userInfo:@{NSWorkspaceApplicationKey: application(in.key)}];
        } else {
            bool down = in.kind != UpKey && in.kind != CommandUpKey;
            physicalKeys[in.key] = down;
            CGEventRef event = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)in.key, down);
            if (!event) abort();
            CGEventSetTimestamp(event, in.ms * 1000000ULL);
            CGEventFlags flags = in.kind == CommandDownKey || in.kind == CommandUpKey ? kCGEventFlagMaskCommand :
                                 in.kind == ShiftDownKey ? kCGEventFlagMaskShift : 0;
            CGEventSetFlags(event, flags);
            CGEventSetIntegerValueField(event, kCGKeyboardEventAutorepeat, in.kind == RepeatKey);
            CGEventTapProxy proxy = (CGEventTapProxy)&keyboardTap;
            CGEventRef passed = keyboardTap(proxy, down ? kCGEventKeyDown : kCGEventKeyUp, event, keyboardContext);
            if (passed) downstream(passed);
            CFRelease(event);
        }
    }
    sl_stop();
    output[outputSize] = '\0';
    if (!strcmp(output, expected)) return 0;
    fprintf(stderr, "FAIL %s: expected %s, got %s\n", label, expected, output);
    return 1;
}

int main(void) {
    @autoreleasepool {
        sl_timing(200, 200);
        unsigned failures = 0;
        CASE("consecutive long holds each launch once without typing, even with a delayed focus notice", "!*",
             D(100,S), R(600,S), R(950,S), R(1380,S), D(1400,B), R(1420,B), U(1440,B), U(1460,S),
             D(1500,S), FRONT(1510,Other), NOTICE(1520,Other), R(2000,S), R(2600,S),
             D(2740,G), U(2760,G), U(2780,S));
        CASE("an unused long hold releases one space, not a run of spaces", "sS",
             D(100,S), R(600,S), R(1050,S), R(1350,S), U(1400,S));
        CASE("three separate taps still type three spaces", "sSsSsS",
             D(100,S), U(140,S), D(230,S), U(270,S), D(360,S), U(400,S));
        CASE("first activation notified before the fresh Space hold", "!*",
             FIRST_CHORD, FRONT(370,Other), NOTICE(370,Other), D(380,S), NEXT_CHORD);
        CASE("first activation notified during the fresh Space hold", "!*",
             FIRST_CHORD, D(380,S), FRONT(390,Other), NOTICE(390,Other), NEXT_CHORD);
        CASE("frontmost app changes before the notice and key-up alone must not leak", "",
             D(100,S), FRONT(120,Other), U(140,S), NOTICE(150,Other));
        CASE("early roll in the new app does not replay old Space or leak its repeat/up", "xX",
             D(100,S), FRONT(120,Other), D(140,X), R(150,S), U(160,X), U(170,S), NOTICE(180,Other));
        CASE("pending Space repeat and up stay swallowed after focus changes", "",
             D(100,S), FRONT(120,Other), NOTICE(130,Other), R(140,S), R(150,S), U(160,S));
        CASE("focus invalidates replay but a repeated physical hold still launches globally", "*",
             D(100,S), FRONT(120,Other), NOTICE(130,Other), R(600,S), R(1320,S),
             D(1340,G), U(1350,G), U(1360,S));
        CASE("observed app switch stays invalid even if focus returns before key-up", "",
             D(100,S), FRONT(120,Other), NOTICE(130,Other), FRONT(140,A), NOTICE(150,A), U(160,S));
        CASE("fresh press replaces an undelivered Space release", "sS",
             D(100,S), FRONT(120,Other), R(140,S), D(400,S), U(420,S));
        CASE("new physical Space starts a new hold even if old replay never settled", "sS",
             D(100,S), FRONT(120,Other), D(400,S), U(420,S));
        CASE("unknown owner never replays or leaks releases and never blocks the next chord", "*",
             FRONT(90,0), D(100,S), FRONT(120,Other), R(140,S), U(160,S), D(170,S), D(380,G), U(390,G), U(400,S));
        CASE("unknown owner does not disable a qualifying global chord after a repeat", "*",
             FRONT(90,0), D(100,S), R(230,S), D(310,G), U(330,G), U(340,S));
        CASE("unknown current app makes an otherwise ordinary tap unsafe to replay", "",
             D(100,S), FRONT(120,0), U(140,S));
        CASE("same-app tap still types after its own delayed activation notice", "!sS",
             FIRST_CHORD, FRONT(370,Other), D(380,S), NOTICE(390,Other), U(410,S));
        CASE("ordinary same-app roll replays in front of the next key exactly once", "sxXS",
             D(100,S), D(140,X), U(150,X), U(160,S));
        CASE("orphan release does not discard the native buffered tap", "XsS",
             D(100,S), U(120,X), U(150,S));
        CASE("orphan release cannot turn a successful shortcut into typing cooldown", "!X*",
             FIRST_CHORD, U(350,X), D(360,S), D(570,G), U(580,G), U(590,S));
        CASE("new hold allows the previous trigger to still be physically down", "!*",
             D(100,S), D(310,B), U(320,S), D(325,S), D(530,G), U(540,B), U(550,G), U(560,S));
        CASE("missed old trigger up cannot block an immediately repeated hold", "!*",
             D(100,S), D(310,B), U(320,S), D(325,S), LOST_U(340,B), D(530,G), U(540,G), U(550,S));
        CASE("timeout recovery drains the old hold and accepts a fresh hold", "!",
             D(100,S), DISABLE_TIMEOUT(150), R(160,S), U(170,S), D(180,S), D(390,B), U(400,B), U(410,S));
        CASE("user-input disable also re-enables and accepts a fresh hold", "!",
             D(100,S), DISABLE_USER(150), R(160,S), U(170,S), D(180,S), D(390,B), U(400,B), U(410,S));
        CASE("copy failure passes the original press and accounts for real typing", "sSsbBS",
             COPY_FAILURE(90,1), D(100,S), U(130,S), COPY_FAILURE(140,0),
             D(200,S), D(410,B), U(420,B), U(430,S));
        CASE("Command Space remains an ordinary system shortcut", "sS",
             COMMAND_D(100,S), COMMAND_U(150,S));
        CASE("Command Space creates no artificial cooldown before an ordinary Space hold", "sS!",
             COMMAND_D(100,S), COMMAND_U(150,S), D(160,S), D(370,B), U(380,B), U(390,S));
        CASE("uppercase typing still protects a following Space even after Shift is released", "xXsbBS",
             SHIFT_D(100,X), U(130,X), D(140,S), D(350,B), U(360,B), U(370,S));
        CASE("an older asynchronous launch cannot take focus after the newer target", "*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), D(320,G), U(330,B), U(340,G), U(350,S),
             COMPLETE_LAUNCH(400,1), COMPLETE_LAUNCH(500,0));
        CASE("stopping the listener invalidates an outstanding activation", "",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             STOP_LISTENER(350), COMPLETE_LAUNCH(400,0));
        printf("Native callback suite: %u checks, %u failures\n", caseCount, failures);
        return !caseCount ? 2 : failures ? 1 : 0;
    }
}
