#import "app_panel.h"
#import "_cgo_export.h"

void puckChooseApplication(uintptr_t parent, uintptr_t request) {
    NSWindow *window = (NSWindow *)parent;
    dispatch_async(dispatch_get_main_queue(), ^{ @autoreleasepool {
        NSOpenPanel *panel = PuckApplicationPanel();
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            const char *path = response == NSModalResponseOK ? panel.URL.fileSystemRepresentation : NULL;
            puckPickerReturned(request, (char *)path);
        }];
    }});
}
