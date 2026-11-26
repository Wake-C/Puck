#import "../app_panel.h"
#include <stdio.h>

// Match the real file's system-declared type against the production panel's filter.
static BOOL matches(NSOpenPanel *panel, NSString *path, BOOL expected) {
    NSURL *url = [NSURL fileURLWithPath:path];
    UTType *actual = nil;
    NSError *error = nil;
    if (![url getResourceValue:&actual forKey:NSURLContentTypeKey error:&error] || !actual) {
        NSLog(@"Could not identify %@: %@", path, error);
        return NO;
    }
    BOOL allowed = panel.allowedContentTypes.count == 0;
    for (UTType *type in panel.allowedContentTypes) {
        if ([actual conformsToType:type]) { allowed = YES; break; }
    }
    if (allowed != expected) NSLog(@"%@: %@, allowed types %@, expected selectable=%d", path, actual, panel.allowedContentTypes, expected);
    return allowed == expected;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSOpenPanel *panel = PuckApplicationPanel();
        if (!panel.canChooseFiles || panel.canChooseDirectories || panel.treatsFilePackagesAsDirectories) return 1;
        NSString *finder = @"/System/Library/CoreServices/Finder.app";
        if (!matches(panel, finder, YES) ||
            !matches(panel, [finder stringByAppendingPathComponent:@"Contents/Info.plist"], NO) ||
            !matches(panel, @"/Applications", NO)) return 1;
        puts("Finder is accepted as a single app bundle; plist and ordinary folder are excluded");
    }
    return 0;
}
