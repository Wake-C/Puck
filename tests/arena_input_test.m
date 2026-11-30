// Run this on macOS. It reuses the existing native-services harness and compiles
// the production input_darwin.m callback unchanged. It does not inject desktop
// input, access real applications, or establish physical-keyboard behavior.
#define main arena_existing_input_focus_main
#include "input_focus_test.m"
#undef main

int main(void) {
    @autoreleasepool {
        uint16_t keys[] = {B, G};
        char *paths[] = {"/unused/B.app", "/unused/G.app"};
        sl_set(keys, paths, 2);
        sl_timing(200, 200);
        unsigned failures = 0;
        CASE("plain text repeats after Command release protect the next Space", "xxXsbBS",
             COMMAND_D(100,X), R(600,X), U(610,X),
             D(620,S), D(820,B), U(830,B), U(840,S));
        CASE("timeout recovery preserves genuine typing protection", "xXsbBS",
             D(100,X), U(110,X), DISABLE_TIMEOUT(115),
             D(120,S), D(320,B), U(330,B), U(340,S));
        CASE("later Command Space focus is not stolen by an outstanding launch", "sS",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             COMMAND_D(340,S), FRONT(350,Other), COMMAND_U(360,S),
             COMPLETE_LAUNCH(400,0));
        printf("arena candidate 1 native callback probe: %u failures\n", failures);
        return failures ? 1 : 0;
    }
}
