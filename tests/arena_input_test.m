// Run this on macOS. It reuses the existing native-services harness and compiles
// the production input_darwin.m callback unchanged. It does not inject desktop
// input, access real applications, or establish physical-keyboard behavior.
#define main arena_existing_input_focus_main
#include "input_focus_test.m"
#undef main

int main(void) {
    @autoreleasepool {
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
        CASE("ordinary input after last mapping removal supersedes deferred launch", "xX",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             CLEAR_MAPPINGS(335), D(340,X), U(350,X), COMPLETE_LAUNCH(400,0));
        CASE("mouse input after last mapping removal supersedes deferred launch", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             CLEAR_MAPPINGS(335), CLICK(340), COMPLETE_LAUNCH(400,0));
        CASE("an ordinary Space tap supersedes an outstanding activation on replay", "sS",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             D(340,S), U(370,S), COMPLETE_LAUNCH(400,0));
        CASE("a passed Space after copy failure supersedes an outstanding activation", "sS",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             COPY_FAILURE(335,1), D(340,S), U(370,S), COMPLETE_LAUNCH(400,0));
        CASE("a later mouse click supersedes an outstanding activation", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             CLICK(340), FRONT(350,Other), COMPLETE_LAUNCH(400,0));
        CASE("mouse input during Secure Input cancels an outstanding activation", "m",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             SECURE_INPUT(335,1), CLICK(340), COMPLETE_LAUNCH(400,0));
        // This is conditional callback robustness, not evidence that Secure
        // Input delivers keyboard events. The real delivery probe covers mouse.
        CASE("if Secure Input delivers a key, passing it cancels the outstanding request", "xX",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             SECURE_INPUT(335,1), D(340,X), U(350,X), COMPLETE_LAUNCH(400,0));
        CASE("shortcut repeats and releases preserve their requested activation", "!",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), R(320,B), R(330,S),
             U(340,B), U(350,S), COMPLETE_LAUNCH(400,0));
        CASE("shortcut cleanup after timeout preserves an outstanding request", "!",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), DISABLE_TIMEOUT(315),
             U(320,B), U(330,S), COMPLETE_LAUNCH(400,0));
        CASE("a passed key after timeout cancels an outstanding request", "xX",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), DISABLE_TIMEOUT(315),
             U(320,B), U(330,S), D(340,X), U(350,X), COMPLETE_LAUNCH(400,0));
        CASE("an unrelated release does not cancel an outstanding activation", "X!",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             U(340,X), COMPLETE_LAUNCH(400,0));
        CASE("a fresh pending Space hold preserves the previous request and the next choice", "!*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,S), D(330,S),
             U(340,B), COMPLETE_LAUNCH(400,0), D(540,G), U(550,G), U(560,S),
             COMPLETE_LAUNCH(600,1));
        CASE("a fresh hold across mapping replacement preserves valid choices", "!*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             MAP_ONLY_G(335), D(340,S), COMPLETE_LAUNCH(400,0),
             D(540,G), U(550,G), U(560,S), COMPLETE_LAUNCH(600,1));
        CASE("Command Space cancellation does not block an immediately new mapped request", "sS*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,B), U(330,S),
             COMMAND_D(340,S), COMMAND_U(350,S), D(360,S), D(570,G), U(580,G), U(590,S),
             COMPLETE_LAUNCH(610,1), COMPLETE_LAUNCH(620,0));
        CASE("ordinary modified input during an established hold does not launch", "!fbBf*",
             D(100,S), D(310,B), U(315,B), FLAGS(320,kCGEventFlagMaskCommand),
             COMMAND_D(330,B), COMMAND_U(340,B), FLAGS(350,0),
             D(360,G), U(370,G), U(380,S));
        CASE("a neutral modifier notification preserves a pending Space hold", "f!",
             D(100,S), FLAGS(150,0), D(320,B), U(330,B), U(340,S));
        CASE("repeated nonblocking flags preserve the original hold start", "fff!",
             D(100,S), FLAGS(120,0), FLAGS(200,kCGEventFlagMaskAlphaShift),
             FLAGS(290,kCGEventFlagMaskNumericPad), D(300,B), U(310,B), U(320,S));
        CASE("a neutral flags notification preserves exactly one ordinary Space tap", "fsS",
             D(100,S), FLAGS(120,0), U(140,S));
        CASE("neutral flags preserve choices within an established Space chord", "!f*",
             D(100,S), D(310,B), FLAGS(320,0), D(330,G), U(340,B), U(350,G), U(360,S));
        CASE("neutral flags preserve an old request during the next pending hold", "f!*",
             DEFER_LAUNCHES(90), D(100,S), D(310,B), U(320,S), D(330,S), FLAGS(340,0),
             U(350,B), COMPLETE_LAUNCH(400,0), D(540,G), U(550,G), U(560,S), COMPLETE_LAUNCH(600,1));
        const struct { const char *name; CGEventFlags flag; } blockers[] = {
            {"Shift", kCGEventFlagMaskShift}, {"Control", kCGEventFlagMaskControl},
            {"Option", kCGEventFlagMaskAlternate}, {"Command", kCGEventFlagMaskCommand},
            {"Fn", kCGEventFlagMaskSecondaryFn}
        };
        for (unsigned i = 0; i < sizeof blockers / sizeof *blockers; ++i) {
            char label[96];
            snprintf(label, sizeof label, "%s interrupts pending Space and its release cannot revive it", blockers[i].name);
            CASE(label, "sffbBS", D(100,S), FLAGS(120,blockers[i].flag), FLAGS(130,0),
                 D(330,B), U(340,B), U(350,S));
        }
        CASE("releasing Command cannot arm an existing system Space press", "sfbBS",
             COMMAND_D(100,S), FLAGS(150,0), D(310,B), U(320,B), U(330,S));
        CASE("Command release permits the next fresh ordinary Space hold", "sSf!",
             COMMAND_D(100,S), COMMAND_U(140,S), FLAGS(150,0),
             D(160,S), D(370,B), U(380,B), U(390,S));
        CASE("a plain mouse down still interrupts pending Space", "smbBS",
             D(100,S), CLICK(120), D(330,B), U(340,B), U(350,S));
        sl_timing(200, 2000);
        CASE("timeout recovery preserves the configured longer typing protection", "xXsbBS",
             D(100,X), U(110,X), DISABLE_TIMEOUT(700),
             D(710,S), D(910,B), U(920,B), U(930,S));
        printf("Arena native callback regressions: %u checks, %u failures\n", caseCount, failures);
        return !caseCount ? 2 : failures ? 1 : 0;
    }
}
