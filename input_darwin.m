#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include "gesture.h"

// All mutable state belongs to the main run loop. The only buffered event is Space down.
static Gesture gesture;
static GestureTiming timing;
static CFMachPortRef tap;
static CFRunLoopSourceRef source;
static CGEventRef pending;
static NSRunningApplication *pendingOwner;
static NSURL *targets[VirtualKeyCount];
static bool anyTarget;
static id launchObserver, focusObserver;
static id permissionObserver;
static bool permissionDeparted;
// Monotonic intent identity, owned by the main run loop. System launch
// completions can run out of order on a concurrent queue.
static uint64_t latestActivation;
static NSString *const original = @"name.guoc.SpaceLauncher";

static void onMain(dispatch_block_t f) {
    if ([NSThread isMainThread]) f();
    else dispatch_sync(dispatch_get_main_queue(), f);
}
static void clearPending(void) {
    if (pending) CFRelease(pending);
    pending = NULL;
    [pendingOwner release];
    pendingOwner = nil;
}

static bool canReplayPendingSpace(void) {
    if (!pending) return false;
    @autoreleasepool {
        // The frontmost app can change before the workspace notice arrives.
        NSRunningApplication *current = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (current.processIdentifier > 0 && [pendingOwner isEqual:current]) return true;
    }
    clearPending();
    return false;
}
int sl_other(void) {
    @autoreleasepool { return [NSRunningApplication runningApplicationsWithBundleIdentifier:original].count != 0; }
}
int sl_trusted(void) {
    __block int trusted;
    onMain(^{ trusted = AXIsProcessTrusted(); });
    return trusted;
}

static void watchPermissionDeparture(void) {
    permissionDeparted = false;
    if (!permissionObserver) {
        permissionObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            permissionDeparted = true;
        }];
    }
}

int sl_request_access(void) {
    __block int trusted;
    onMain(^{ @autoreleasepool {
        watchPermissionDeparture();
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        trusted = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    }});
    return trusted;
}

int sl_open_permission_settings(void) {
    __block int opened;
    onMain(^{ @autoreleasepool {
        watchPermissionDeparture();
        // This Accessibility anchor opens Device Control and Data Access on
        // macOS 27 and the Accessibility pane on earlier macOS versions.
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
        opened = [NSWorkspace.sharedWorkspace openURL:url];
    }});
    return opened;
}

int sl_permission_round_trip(void) {
    __block int departed;
    onMain(^{
        departed = permissionDeparted && NSApp.isActive;
        if (departed) permissionDeparted = false;
    });
    return departed;
}

void sl_timing(uint64_t holdMs, uint64_t guardMs) {
    onMain(^{
        timing = (GestureTiming){holdMs * 1000000ULL, guardMs * 1000000ULL};
    });
}

void sl_set(uint16_t *keys, char **paths, int n) {
    onMain(^{ @autoreleasepool {
        for (unsigned i = 0; i < VirtualKeyCount; i++) { [targets[i] release]; targets[i] = nil; }
        anyTarget = false;
        for (int i = 0; i < n; i++) {
            if (keys[i] >= VirtualKeyCount) continue;
            NSString *p = [NSString stringWithUTF8String:paths[i]];
            if (!p.isAbsolutePath || [p.pathExtension caseInsensitiveCompare:@"app"] != NSOrderedSame) continue;
            targets[keys[i]] = [[NSURL fileURLWithPath:p isDirectory:YES] retain];
            anyTarget = true;
        }
    }});
}

static bool physicallyDown(uint16_t key) {
    return CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, key);
}

static CGEventRef handle(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ctx) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        // Event continuity was lost; never replay stale input into a different context.
        clearPending(); resetGesture(&gesture);
        if (tap) CGEventTapEnable(tap, true);
        return e;
    }
    if (IsSecureEventInputEnabled()) { clearPending(); resetGesture(&gesture); return e; }
    if (!anyTarget && gesture.phase == Idle && !anyKeys(gesture.consumed) && !anyKeys(gesture.releaseOnly)) return e;
    Edge edge = type == kCGEventKeyDown ? Down : type == kCGEventKeyUp ? Up : Interrupt;
    const uint16_t key = edge == Interrupt ? UINT16_MAX : CGEventGetIntegerValueField(e,kCGKeyboardEventKeycode);
    const CGEventFlags modifiers = kCGEventFlagMaskShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    const CGEventFlags flags = CGEventGetFlags(e);
    // A modifier release or neutral system notification is not a new key press.
    // Preserve an existing hold, without arming an earlier modified Space.
    // Active blocking modifiers and mouse input still settle it below.
    if (type == kCGEventFlagsChanged && (flags & modifiers) == 0) return e;
    const bool plain = anyTarget && (flags & modifiers) == 0;
    // System shortcuts are not ordinary typing. Shift and Option remain eligible
    // because they are used to enter uppercase letters and composed characters.
    const bool typingEligible = (flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl)) == 0;
    NSURL *target = key < VirtualKeyCount ? targets[key] : nil;
    Action action = stepWithTyping(&gesture, &timing, edge, key, CGEventGetTimestamp(e),
                         edge == Down && CGEventGetIntegerValueField(e, kCGKeyboardEventAutorepeat),
                         plain, target != nil, typingEligible, physicallyDown, canReplayPendingSpace);
    // A new action delivered to another app supersedes an unfinished launch.
    // Releases and swallowed shortcut edges only finish the existing press;
    // they must not cancel it or the next held-Space choice.
    const bool newInput = edge == Down || type == kCGEventLeftMouseDown ||
                         type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown;
    // Replay also delivers a new ordinary Space down, even when the current
    // event is its up or a modifier change.
    if (action == ReplayThenPass || (action == Pass && newInput)) ++latestActivation;
    switch (action) {
        case HoldSpace:
            clearPending();
            @autoreleasepool {
                NSRunningApplication *owner = NSWorkspace.sharedWorkspace.frontmostApplication;
                // Unknown ownership precludes replay, not the global chord.
                if (owner.processIdentifier > 0) {
                    pending = CGEventCreateCopy(e);
                    if (!pending) {
                        gesture.phase = Idle;
                        noteTyping(&gesture, Down, SpaceKey, CGEventGetTimestamp(e), false);
                        ++latestActivation;
                        return e;
                    }
                    pendingOwner = [owner retain];
                }
            }
            return NULL;
        case ReplayThenPass:
            // Quartz orders this before the returned event and downstream of this tap.
            CGEventTapPostEvent(proxy, pending);
            clearPending();
            return e;
        case Activate: {
            clearPending();
            const uint64_t ticket = ++latestActivation;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket != latestActivation || !tap) return;
                NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
                // Launching must not independently steal focus after a newer
                // command. Only the current completed intent may activate.
                config.activates = NO;
                config.createsNewApplicationInstance = NO;
                [[NSWorkspace sharedWorkspace] openApplicationAtURL:target configuration:config completionHandler:^(NSRunningApplication *app, NSError *err) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (ticket != latestActivation || !tap) return;
                        if (err || !app || ![app activateWithOptions:0]) {
                            NSBeep();
                            NSLog(@"Application activation failed: %@", err ? err.localizedDescription : @"macOS did not accept activation");
                        }
                    });
                }];
            });
            return NULL;
        }
        case Consume: return NULL;
        case Pass:
            // A fresh press can supersede a pending Space whose up was lost.
            // An unrelated release can pass while the new Space is still pending.
            if (pending && gesture.phase != Pending) clearPending();
            return e;
    }
}

void sl_stop(void) {
    onMain(^{
        ++latestActivation;
        if (!tap) return;
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        [center removeObserver:launchObserver]; launchObserver = nil;
        [center removeObserver:focusObserver]; focusObserver = nil;
        CGEventTapEnable(tap, false);
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
        CFMachPortInvalidate(tap); CFRelease(source); source = NULL; CFRelease(tap); tap = NULL;
        clearPending(); gesture = (Gesture){0};
    });
}
int sl_active(void) {
    __block int active = 0;
    onMain(^{ active = tap && CGEventTapIsEnabled(tap); });
    return active;
}
const char *sl_start(void) {
    __block const char *error = NULL;
    onMain(^{ @autoreleasepool {
        if (sl_other()) { error = "Quit SpaceLauncher before enabling shortcuts."; return; }
        if (!sl_trusted()) { error = "Allow this app in System Settings > Privacy & Security > Accessibility, then reopen it."; return; }
        if (tap && CGEventTapIsEnabled(tap)) return;
        if (tap) sl_stop();
        CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventFlagsChanged) | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown);
        tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, handle, NULL);
        if (!tap) { error = "macOS did not allow the keyboard event tap."; return; }
        source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
        if (!source) { CFRelease(tap); tap = NULL; error = "Could not attach the keyboard event source."; return; }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        launchObserver = [center addObserverForName:NSWorkspaceDidLaunchApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
            if ([app.bundleIdentifier isEqualToString:original]) sl_stop();
        }];
        focusObserver = [center addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (!pending) return;
            NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
            // The buffered event belongs to one app; the physical hold does not.
            if (app.processIdentifier <= 0 || ![pendingOwner isEqual:app]) clearPending();
        }];
        CGEventTapEnable(tap, true);
    }});
    return error;
}
