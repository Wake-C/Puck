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
        CASE("ordinary mouse input cancels an outstanding activation", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             CLICK(340), COMPLETE_LAUNCH(400,0));
        CASE("mouse input during Secure Input cancels an outstanding activation", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             SECURE(335,1), CLICK(340), COMPLETE_LAUNCH(400,0));
        printf("Secure Input mouse intent: %u checks, %u failures; substituted services, not real Quartz or foreground evidence\n",
               caseCount, failures);
        return failures ? 1 : 0;
    }
}
