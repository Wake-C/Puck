#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>
#import <dispatch/dispatch.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// ServiceManagement is main-thread work. IPC handlers run on their own
// goroutines, so hand the call to the main run loop and wait for the answer.
static void puckRunOnMain(dispatch_block_t block) {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
}

static char *puckCopyString(NSString *text) {
    const char *utf8 = text.UTF8String;
    return utf8 == NULL ? NULL : strdup(utf8);
}

static void puckReturn(char **error, char *message) {
    if (error != NULL) {
        *error = message;
    } else {
        free(message);
    }
}

int32_t puckLoginItemStatus(char **error) {
    __block int32_t result = -1;
    __block char *message = NULL;
    puckRunOnMain(^{
        @autoreleasepool {
            if (@available(macOS 13.0, *)) {
                SMAppService *service = [SMAppService mainAppService];
                if (service == nil) {
                    message = puckCopyString(@"macOS did not provide a login item service.");
                    return;
                }
                NSInteger status = service.status;
                if (status >= SMAppServiceStatusNotRegistered && status <= SMAppServiceStatusNotFound) {
                    result = (int32_t)status;
                } else {
                    message = puckCopyString([NSString stringWithFormat:@"Unknown login item status %ld.", (long)status]);
                }
            } else {
                message = puckCopyString(@"Launch at login requires macOS 13 or later.");
            }
        }
    });
    puckReturn(error, message);
    return result;
}

int32_t puckLoginItemSet(int32_t enable, char **error) {
    __block int32_t result = -1;
    __block char *message = NULL;
    puckRunOnMain(^{
        @autoreleasepool {
            if (@available(macOS 13.0, *)) {
                SMAppService *service = [SMAppService mainAppService];
                if (service == nil) {
                    message = puckCopyString(@"macOS did not provide a login item service.");
                    return;
                }
                NSError *failure = nil;
                BOOL ok = enable != 0
                    ? [service registerAndReturnError:&failure]
                    : [service unregisterAndReturnError:&failure];
                NSInteger status = service.status;
                BOOL known = status >= SMAppServiceStatusNotRegistered && status <= SMAppServiceStatusNotFound;
                result = known ? (int32_t)status : -1;
                // Registration that lands in RequiresApproval, and removal
                // that lands in NotRegistered, did what the user asked. Every
                // other failure is reported alongside the status macOS has.
                BOOL settled = known && (enable != 0
                    ? status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval
                    : status == SMAppServiceStatusNotRegistered);
                if (!known) {
                    message = puckCopyString(@"Unknown login item status.");
                } else if (!ok && !settled) {
                    NSString *description = failure.localizedDescription;
                    message = puckCopyString(description.length > 0
                        ? description
                        : @"Could not update the login item.");
                }
            } else {
                message = puckCopyString(@"Launch at login requires macOS 13 or later.");
            }
        }
    });
    puckReturn(error, message);
    return result;
}

int32_t puckLoginItemOpenSettings(char **error) {
    __block int32_t result = 0;
    __block char *message = NULL;
    puckRunOnMain(^{
        @autoreleasepool {
            if (@available(macOS 13.0, *)) {
                [SMAppService openSystemSettingsLoginItems];
            } else {
                result = -1;
                message = puckCopyString(@"Launch at login requires macOS 13 or later.");
            }
        }
    });
    puckReturn(error, message);
    return result;
}
