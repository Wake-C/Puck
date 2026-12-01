#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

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

static int ownSecureInput(void) {
    if (IsSecureEventInputEnabled()) return blocked("another process already owns Secure Input");
    const OSStatus enabled = EnableSecureEventInput();
    if (enabled != noErr) {
        printf("BLOCKED EnableSecureEventInput returned %d\n", (int)enabled);
        return 77;
    }
    const bool active = IsSecureEventInputEnabled();
    printf("READY secure_input=%u\n", active ? 1u : 0u);
    fflush(stdout);
    struct pollfd input = {.fd = STDIN_FILENO, .events = POLLIN | POLLHUP};
    const int waited = poll(&input, 1, 10000);
    const OSStatus disabled = DisableSecureEventInput();
    printf("CLEANUP DisableSecureEventInput=%d secure_input=%u\n",
           (int)disabled, IsSecureEventInputEnabled() ? 1u : 0u);
    fflush(stdout);
    return !active || waited <= 0 || disabled != noErr ? 1 : 0;
}

static bool childLine(NSFileHandle *handle, char *buffer, size_t capacity) {
    const CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + 2.0;
    size_t used = 0;
    const int fd = handle.fileDescriptor;
    while (used + 1 < capacity && CFAbsoluteTimeGetCurrent() < deadline) {
        struct pollfd input = {.fd = fd, .events = POLLIN | POLLHUP};
        int available = poll(&input, 1, 20);
        if (available < 0 && errno == EINTR) continue;
        if (available < 0) return false;
        if (!available) continue;
        char byte;
        const ssize_t amount = read(fd, &byte, 1);
        if (amount < 0 && errno == EINTR) continue;
        if (amount != 1) return false;
        if (byte == '\n') { buffer[used] = '\0'; return true; }
        buffer[used++] = byte;
    }
    return false;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--secure-owner")) return ownSecureInput();
        if (argc != 1) { fputs("Usage: secure-mouse-delivery-probe\n", stderr); return 2; }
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

        NSTask *secureOwner = nil;
        NSPipe *ownerInput = nil, *ownerOutput = nil;
        bool ownerStarted = false;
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

            secureOwner = [NSTask new];
            ownerInput = [NSPipe pipe];
            ownerOutput = [NSPipe pipe];
            secureOwner.executableURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[0]]];
            secureOwner.arguments = @[@"--secure-owner"];
            secureOwner.standardInput = ownerInput;
            secureOwner.standardOutput = ownerOutput;
            if (![secureOwner launchAndReturnError:NULL])
                return blocked("the isolated Secure Input owner could not start");
            ownerStarted = true;
            char ready[128];
            if (!childLine(ownerOutput.fileHandleForReading, ready, sizeof ready))
                return blocked("the isolated Secure Input owner did not report readiness");
            printf("OWNER %s\n", ready);
            if (strcmp(ready, "READY secure_input=1"))
                return blocked("the isolated process did not enable Secure Input");
            if (!IsSecureEventInputEnabled())
                return blocked("the observing process does not see Secure Input enabled");
            securePhase = true;
            puts("ENABLED separate_process=1 secure_input=1");
            if (!deliverPair() || interruptions)
                return blocked("tagged mouse delivery was absent or interrupted while Secure Input was active");
            if (secureDowns != 1 || secureUps != 1) {
                puts("BLOCKED delivered mouse events did not observe Secure Input active");
                return 77;
            }
            status = 0;
        } @finally {
            if (ownerStarted) {
                [ownerInput.fileHandleForWriting closeFile];
                char cleanup[128];
                if (childLine(ownerOutput.fileHandleForReading, cleanup, sizeof cleanup))
                    printf("OWNER %s\n", cleanup);
                const CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + 2.0;
                while (secureOwner.running && CFAbsoluteTimeGetCurrent() < deadline) pump(0.01);
                if (secureOwner.running) { [secureOwner terminate]; status = 1; }
                else if (secureOwner.terminationStatus != 0) status = 1;
            }
            [secureOwner release];
            if (mouseSource) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), mouseSource, kCFRunLoopCommonModes);
                CFRelease(mouseSource);
            }
            if (mouseTap) { CFMachPortInvalidate(mouseTap); CFRelease(mouseTap); }
            if (injectionSource) CFRelease(injectionSource);
        }
        if (status == 0)
            puts("PASSED real Quartz delivered a tagged mouse-down and mouse-up while another process owned Secure Input; both were consumed by the probe");
        else if (status == 1)
            puts("FAILED the isolated Secure Input owner did not complete cleanly");
        return status;
    }
}
