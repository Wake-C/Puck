#ifndef ARENA_GESTURE_HEADER
#define ARENA_GESTURE_HEADER "../gesture.h"
#endif
#include ARENA_GESTURE_HEADER
#include <stdio.h>
#include <string.h>

enum { S = SpaceKey, B = 11, X = 7 };
typedef struct {
    unsigned ms;
    Edge edge;
    uint16_t key;
    bool repeat, plain, typingEligible, reset;
} Input;

static bool physical[VirtualKeyCount];
static bool down(uint16_t key) { return key < VirtualKeyCount && physical[key]; }
static bool replay(void) { return true; }

static int run(const char *label, const char *wanted, const Input *events, size_t count) {
    Gesture g = {0};
    const GestureTiming timing = {200000000ULL, 200000000ULL};
    char actual[128] = {0};
    size_t written = 0;
    memset(physical, 0, sizeof physical);
    for (size_t i = 0; i < count; ++i) {
        Input e = events[i];
        if (e.reset) {
#ifdef ARENA_BASE
            /* Exact recovery operation in the public base's native callback. */
            g = (Gesture){0};
#else
            resetGesture(&g);
#endif
            continue;
        }
        if (e.edge != Interrupt) physical[e.key] = e.edge == Down;
#ifdef ARENA_BASE
        Action a = step(&g, &timing, e.edge, e.key, (e.ms + 1) * 1000000ULL,
                        e.repeat, e.plain, e.key == B, down, replay);
#else
        Action a = stepWithTyping(&g, &timing, e.edge, e.key, (e.ms + 1) * 1000000ULL,
                        e.repeat, e.plain, e.key == B, e.typingEligible, down, replay);
#endif
        if (a == Activate) actual[written++] = '!';
        if (a == ReplayThenPass) actual[written++] = 's';
        if (a == Pass || a == ReplayThenPass) {
            char c = e.key == S ? 's' : e.key == B ? 'b' : 'x';
            actual[written++] = e.edge == Interrupt ? '+' :
                e.edge == Up ? (char)(c - 'a' + 'A') : c;
        }
    }
    int failed = strcmp(wanted, actual) != 0;
    printf("%s %s\n  expected: %s\n  actual:   %s\n",
           failed ? "FAIL" : "PASS", label, wanted, actual);
    return failed;
}

#define D(t,k) {t,Down,k,false,true,true,false}
#define U(t,k) {t,Up,k,false,true,true,false}
#define R(t,k) {t,Down,k,true,true,true,false}
#define SYSTEM_D(t,k) {t,Down,k,false,false,false,false}
#define MODIFIER_UP(t) {t,Interrupt,UINT16_MAX,false,true,true,false}
#define RESET(t) {t,Interrupt,0,false,false,false,true}
#define CASE(label,wanted,...) do { \
    const Input events[] = {__VA_ARGS__}; \
    failures += run(label,wanted,events,sizeof events / sizeof *events); \
} while (0)

int main(void) {
    unsigned failures = 0;
    CASE("plain text repeats after releasing Command must start typing protection", "x+xXsbBS",
         SYSTEM_D(0,X), MODIFIER_UP(10), R(500,X), U(510,X),
         D(520,S), D(720,B), U(730,B), U(740,S));
    CASE("ordinary typing protection survives listener continuity recovery", "xXsbBS",
         D(0,X), U(10,X), RESET(15),
         D(20,S), D(220,B), U(230,B), U(240,S));
    CASE("ordinary repeats remain typing after listener recovery", "xxXsbBS",
         D(0,X), RESET(200), R(500,X), U(510,X),
         D(520,S), D(720,B), U(730,B), U(740,S));
    printf("%u failures; lowercase=passed down, uppercase=passed up, +=flags, !=activation\n", failures);
    return failures ? 1 : 0;
}
