#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static inline NSOpenPanel *PuckApplicationPanel(void) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Choose an application";
    panel.prompt = @"Choose";
    panel.directoryURL = [NSURL fileURLWithPath:@"/Applications" isDirectory:YES];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.treatsFilePackagesAsDirectories = NO;
    panel.allowsMultipleSelection = NO;
    // Looking up the extension "app" can produce com.apple.application-file,
    // a sibling type which excludes modern application bundles.
    panel.allowedContentTypes = @[UTTypeApplicationBundle];
    return panel;
}
