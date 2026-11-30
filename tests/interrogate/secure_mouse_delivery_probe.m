#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <stdio.h>

static const int64_t ProbeTag = INT64_C(0x5055434b49324d);
static CFMachPortRef mouseTap;
static CFRunLoopSourceRef mouseSource;
static CGEventSourceRef injectionSource;
static unsigned downs, ups, secureDowns, secureUps, interruptions;
static bool securePhase;

static CGEventRef receiveMouse(CGEventTapProxy proxy, CGEventType type,
                              CGEventRef event, void *context) {
    (void)proxy;
    (void)context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        ++interruptions;
        if (mouseTap) CGEventTapEnable(mouseTap, true);
        return event;
    }
    if (!event || CGEventGetIntegerValueField(event, kCGEventSourceUserData) != ProbeTag)
        return event;
    const bool secure = IsSecureEventInputEnabled();
    if (type == kCGEventLeftMouseDown) {
        ++downs;
        if (secure) ++secureDowns;
    } else if (type == kCGEventLeftMouseUp) {
        ++ups;
        if (secure) ++secureUps;
    }
    printf("OBSERVED phase=%s type=%s secure_input=%u consumed=1\n",
           securePhase ? "secure" : "baseline",
           type == kCGEventLeftMouseDown ? "left_down" : "left_up",
           secure ? 1u : 0u);
    fflush(stdout);
    return NULL;
}

static void pump(double seconds) {
    const CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + seconds;
    while (CFAbsoluteTimeGetCurrent() < end)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}

static bool deliverPair(void) {
    if (!CGEventTapIsEnabled(mouseTap)) return false;
    CGEventRef snapshot = CGEventCreate(NULL);
    if (!snapshot) return false;
    const CGPoint location = CGEventGetLocation(snapshot);
    CFRelease(snapshot);
    CGEventRef down = CGEventCreateMouseEvent(injectionSource, kCGEventLeftMouseDown,
                                            location, kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(injectionSource, kCGEventLeftMouseUp,
                                          location, kCGMouseButtonLeft);
    if (!down || !up) {
        if (down) CFRelease(down);
        if (up) CFRelease(up);
        return false;
    }
    const unsigned previousDowns = downs, previousUps = ups;
    CGEventSetIntegerValueField(down, kCGEventSourceUserData, ProbeTag);
    CGEventSetIntegerValueField(up, kCGEventSourceUserData, ProbeTag);
    CGEventSetFlags(down, 0);
    CGEventSetFlags(up, 0);
    CGEventPost(kCGHIDEventTap, down);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(down);
    CFRelease(up);
    const CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + 2.0;
    while ((downs == previousDowns || ups == previousUps) &&
           CFAbsoluteTimeGetCurrent() < deadline) pump(0.01);
    return downs == previousDowns + 1 && ups == previousUps + 1;
}

static int blocked(const char *reason) {
    printf("BLOCKED %s\n", reason);
    return 77;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        if (!AXIsProcessTrusted() || !CGPreflightPostEventAccess())
            return blocked("existing Accessibility and event-post permission are required; no permission request was made");
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (front.processIdentifier <= 0 || [front.bundleIdentifier isEqualToString:@"com.apple.loginwindow"])
            return blocked("an unlocked interactive desktop is required");
        if (IsSecureEventInputEnabled())
            return blocked("Secure Input was already active; the probe did not alter it");
        if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft))
            return blocked("the left mouse button is already held");

        bool ownsSecureInput = false;
        int status = 77;
        @try {
            const CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) |
                                     CGEventMaskBit(kCGEventLeftMouseUp);
            mouseTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
                                       kCGEventTapOptionDefault, mask, receiveMouse, NULL);
            if (!mouseTap) return blocked("Quartz refused the isolated mouse tap");
            mouseSource = CFMachPortCreateRunLoopSource(NULL, mouseTap, 0);
            if (!mouseSource) return blocked("the mouse tap could not attach to the run loop");
            CFRunLoopAddSource(CFRunLoopGetMain(), mouseSource, kCFRunLoopCommonModes);
            CGEventTapEnable(mouseTap, true);
            injectionSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
            if (!injectionSource) return blocked("Quartz refused the private synthetic event source");
            CGEventSourceSetLocalEventsSuppressionInterval(injectionSource, 0);
            if (!deliverPair() || secureDowns || secureUps || interruptions)
                return blocked("baseline tagged mouse delivery was not established");
            puts("PREFLIGHT baseline_mouse_pair=observed secure_input=0");

            const OSStatus enabled = EnableSecureEventInput();
            if (enabled != noErr) {
                printf("BLOCKED EnableSecureEventInput returned %d\n", (int)enabled);
                return 77;
            }
            ownsSecureInput = true;
            if (!IsSecureEventInputEnabled())
                return blocked("Secure Input did not become active after EnableSecureEventInput");
            securePhase = true;
            puts("ENABLED secure_input=1");
            if (!deliverPair() || interruptions)
                return blocked("tagged mouse delivery was absent or interrupted while Secure Input was active");
            if (secureDowns != 1 || secureUps != 1) {
                puts("BLOCKED delivered mouse events did not observe Secure Input active");
                return 77;
            }
            puts("PASSED real Quartz delivered a tagged mouse-down and mouse-up while Secure Input was active; both were consumed by the probe");
            status = 0;
        } @finally {
            if (ownsSecureInput) {
                const OSStatus disabled = DisableSecureEventInput();
                printf("CLEANUP DisableSecureEventInput=%d secure_input=%u\n",
                       (int)disabled, IsSecureEventInputEnabled() ? 1u : 0u);
                if (disabled != noErr) status = 1;
            }
            if (mouseSource) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), mouseSource, kCFRunLoopCommonModes);
                CFRelease(mouseSource);
            }
            if (mouseTap) { CFMachPortInvalidate(mouseTap); CFRelease(mouseTap); }
            if (injectionSource) CFRelease(injectionSource);
        }
        return status;
    }
}
