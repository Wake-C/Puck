// Compile on macOS. This includes the production listener through the repository's
// callback test. Quartz, Secure Input, launch completion, and foreground services
// are substituted. It does not prove actual desktop event delivery or app focus.
#define main existing_input_focus_main
#include "../input_focus_test.m"
#undef main

#define SECURE(t,value) {t,value,SecureInput}

int main(void) {
    @autoreleasepool {
        uint16_t keys[] = {B, G};
        char *paths[] = {"/unused/B.app", "/unused/G.app"};
        sl_set(keys, paths, 2);
        sl_timing(200, 200);
        unsigned failures = 0;
        CASE("control: ordinary mouse click cancels an outstanding request", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             CLICK(340), COMPLETE_LAUNCH(400,0));
        CASE("Secure Input mouse click cancels an outstanding request", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             SECURE(335,1), CLICK(340), COMPLETE_LAUNCH(400,0));
        CASE("Secure Input passed key cancels an outstanding request", "xX",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             SECURE(335,1), D(340,X), U(350,X), COMPLETE_LAUNCH(400,0));
        CASE("control: shortcut cleanup after timeout does not cancel an outstanding request", "!",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), DISABLE_TIMEOUT(315),
             U(320,B), U(330,S), COMPLETE_LAUNCH(400,0));
        CASE("control: a passed key after timeout cancels an outstanding request", "xX",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), DISABLE_TIMEOUT(315),
             U(320,B), U(330,S), D(340,X), U(350,X), COMPLETE_LAUNCH(400,0));
        CASE("control: ordinary modified input during an established hold does not launch", "!fbBf*",
             D(100,S), D(310,B), U(315,B), FLAGS(320,kCGEventFlagMaskCommand),
             COMMAND_D(330,B), COMMAND_U(340,B), FLAGS(350,0), D(360,G), U(370,G), U(380,S));
        printf("Interrogate native intent probe: %u checks, %u failures\n", caseCount, failures);
        return failures ? 1 : 0;
    }
}
