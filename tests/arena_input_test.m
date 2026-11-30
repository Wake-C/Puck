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
        CASE("ordinary typing supersedes an outstanding activation", "xX",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             D(340,X), U(350,X), COMPLETE_LAUNCH(400,0));
        CASE("an ordinary Space tap supersedes an outstanding activation on replay", "sS",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             D(340,S), U(370,S), COMPLETE_LAUNCH(400,0));
        CASE("a passed Space after copy failure supersedes an outstanding activation", "sS",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             COPY_FAILURE(335,1), D(340,S), U(370,S), COMPLETE_LAUNCH(400,0));
        CASE("a later mouse click supersedes an outstanding activation", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             CLICK(340), FRONT(350,Other), COMPLETE_LAUNCH(400,0));
        CASE("shortcut repeats and releases preserve their requested activation", "!",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), R(320,B), R(330,S),
             U(340,B), U(350,S), COMPLETE_LAUNCH(400,0));
        CASE("an unrelated release does not cancel an outstanding activation", "X!",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             U(340,X), COMPLETE_LAUNCH(400,0));
        CASE("a fresh pending Space hold preserves the previous request and the next choice", "!*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,S), D(330,S),
             U(340,B), COMPLETE_LAUNCH(400,0), D(540,G), U(550,G), U(560,S),
             COMPLETE_LAUNCH(600,1));
        CASE("Command Space cancellation does not block an immediately new mapped request", "sS*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             COMMAND_D(340,S), COMMAND_U(350,S), D(360,S), D(570,G), U(580,G), U(590,S),
             COMPLETE_LAUNCH(610,1), COMPLETE_LAUNCH(620,0));
        sl_timing(200, 2000);
        CASE("timeout recovery preserves the configured longer typing protection", "xXsbBS",
             D(100,X), U(110,X), DISABLE_TIMEOUT(700),
             D(710,S), D(910,B), U(920,B), U(930,S));
        printf("Arena native callback regressions: %u failures\n", failures);
        return failures ? 1 : 0;
    }
}
