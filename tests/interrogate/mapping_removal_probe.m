#define main existing_input_focus_main
#include "../input_focus_test.m"
#undef main

static void sendKey(unsigned ms, uint16_t key, bool down) {
    CGEventRef event = CGEventCreateKeyboardEvent(NULL, key, down);
    if (!event) abort();
    CGEventSetTimestamp(event, ms * UINT64_C(1000000));
    CGEventSetFlags(event, 0);
    physicalKeys[key] = down;
    CGEventRef passed = keyboardTap((CGEventTapProxy)&keyboardTap,
        down ? kCGEventKeyDown : kCGEventKeyUp, event, keyboardContext);
    if (passed) downstream(passed);
    CFRelease(event);
}

static int probe(const char *label, const char *wanted, int mode) {
        uint16_t key = B;
        char *path = "/unused/B.app";
        sl_set(&key, &path, 1);
        sl_timing(200, 200);
        if (!queuedLaunches) queuedLaunches = [NSMutableArray new];
        [queuedLaunches removeAllObjects];
        deferLaunches = true;
        TestWorkspace.sharedWorkspace.frontmostApplication = application(A);
        const char *error = sl_start();
        if (error) { fprintf(stderr,"start failed: %s\n",error); return 2; }
        outputSize = 0;
        sendKey(100,S,true);
        sendKey(310,B,true);
        sendKey(320,B,false);
        sendKey(330,S,false);
        if (mode == 0 || mode == 1) {
            if (mode == 1) sl_set(NULL,NULL,0);
            sendKey(340,X,true);
            sendKey(350,X,false);
            completeLaunch(0);
        } else if (mode == 2) {
            sl_set(NULL,NULL,0);
            CGEventRef click = CGEventCreateMouseEvent(NULL,kCGEventLeftMouseDown,CGPointZero,kCGMouseButtonLeft);
            if (!click) abort();
            CGEventSetTimestamp(click,UINT64_C(340000000));
            if (keyboardTap((CGEventTapProxy)&keyboardTap,kCGEventLeftMouseDown,click,keyboardContext)) emit('m');
            CFRelease(click);
            completeLaunch(0);
        } else {
            key = G;
            path = "/unused/G.app";
            sl_set(&key,&path,1);
            sendKey(331,S,true);
            completeLaunch(0);
            sendKey(531,G,true);
            sendKey(532,G,false);
            sendKey(533,S,false);
            completeLaunch(1);
        }
        output[outputSize] = '\0';
        int failed = strcmp(output,wanted) != 0;
        printf("%s %s: expected %s, got %s\n",failed ? "FAIL" : "PASS",label,wanted,output);
        sl_stop();
        return failed ? 1 : 0;
}

int main(void) {
    @autoreleasepool {
        unsigned failures = 0;
        failures += probe("ordinary input with unchanged mappings supersedes deferred launch","xX",0);
        failures += probe("ordinary input after last mapping removal supersedes deferred launch","xX",1);
        failures += probe("mouse input after last mapping removal supersedes deferred launch","m",2);
        failures += probe("new hold across mapping replacement preserves valid choices","!*",3);
        printf("mapping removal probe: 4 checks, %u failures\n",failures);
        printf("Evidence scope: production callback with substituted macOS services; no real Quartz or foreground assertion\n");
        return failures ? 1 : 0;
    }
}
