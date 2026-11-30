// Behavioral regressions for rapid Space launcher use. This drives the real
// recognizer, with physical state modeled independently of delivered events.
// It does not run Quartz or establish macOS/physical-keyboard correctness.
// Run: cc -std=c11 -Wall -Wextra -Werror tests/gesture_adversary_test.c -o /tmp/puck-gesture-adversary && /tmp/puck-gesture-adversary
#include "../gesture.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { S = SpaceKey, B = 11, G = 5, X = 7, MaxEvents = 16384, MaxOutput = 32768 };
typedef struct {
    uint64_t ms;
    Edge edge;
    uint16_t key;
    bool repeat, modified, dropped, reset;
} Input;
#define D(t,k) ((Input){t,Down,k,false,false,false,false})
#define U(t,k) ((Input){t,Up,k,false,false,false,false})
#define R(t,k) ((Input){t,Down,k,true,false,false,false})
#define LOST_UP(t,k) ((Input){t,Up,k,false,false,true,false})
#define RESET(t) ((Input){.ms=t,.reset=true})
#define CASE(label,expect,...) do { \
    const Input events[] = {__VA_ARGS__}; \
    run(label,expect,200,200,events,sizeof(events)/sizeof(*events)); \
} while (0)

static bool physical[VirtualKeyCount];
static bool isDown(uint16_t key) { return physical[key]; }
static bool canReplay(void) { return true; }
static unsigned checks, failures;
static size_t exercisedEvents, wantedActivations;
static char edgeChar(Input event) {
    char c = event.key == S ? 's' : event.key == B ? 'b' : event.key == G ? 'g' : 'x';
    return event.edge == Interrupt ? '+' : event.edge == Up ? (char)(c-'a'+'A') : c;
}

// !/* denote B/G activations. Lower/upper case denote passed down/up edges.
// Replayed Space-down contributes s. Expected output is the user contract,
// including keyboard events that must neither leak from a shortcut nor vanish.
static void run(const char *label, const char *expected, unsigned hold, unsigned guard,
                const Input *events, size_t count) {
    Gesture recognizer = {0};
    GestureTiming timing = {hold * 1000000ULL, guard * 1000000ULL};
    char actual[MaxOutput] = {0};
    size_t written = 0;
    memset(physical, 0, sizeof physical);
    for (size_t i = 0; i < count; ++i) {
        Input event = events[i];
        ++exercisedEvents;
        if (event.reset) { resetGesture(&recognizer); continue; }
        if (event.edge != Interrupt) physical[event.key] = event.edge == Down;
        if (event.dropped) continue;
        Action action = step(&recognizer,&timing,event.edge,event.key,(event.ms+1)*1000000ULL,
                             event.repeat,!event.modified,event.key==B || event.key==G,
                             isDown,canReplay);
        if (written + 3 >= sizeof actual) { fputs("test output capacity exhausted\n",stderr); exit(2); }
        if (action == Activate) actual[written++] = event.key == B ? '!' : '*';
        if (action == ReplayThenPass) actual[written++] = 's';
        if (action == Pass || action == ReplayThenPass) actual[written++] = edgeChar(event);
    }
    ++checks;
    for (const char *c = expected; *c; ++c) if (*c == '!' || *c == '*') ++wantedActivations;
    if (strcmp(actual,expected)) {
        ++failures;
        fprintf(stderr,"FAIL %s\n  wanted: %.160s\n  actual: %.160s\n",label,expected,actual);
    }
}

static void explicit_cases(void) {
    CASE("held Space permits overlapping mapped presses","!*!",
         D(0,S),D(200,B),D(205,G),U(210,B),D(220,B),U(225,G),U(230,B),U(240,S));
    CASE("same hold supports repeated presses without activating autorepeat","!!!",
         D(0,S),D(200,B),R(205,B),U(210,B),D(220,B),R(225,B),U(230,B),
         R(1000,S),D(2200,B),R(2205,B),U(2210,B),U(2220,S));
    CASE("new hold is accepted while previous trigger is still physically down","!*",
         D(0,S),D(200,B),U(210,S),D(211,S),D(411,G),U(420,B),U(421,G),U(422,S));
    CASE("previous trigger up during new pending hold does not cancel it","!*",
         D(0,S),D(200,B),U(210,S),D(211,S),U(220,B),D(411,G),U(420,G),U(430,S));
    CASE("new hold can return to same app with ordinary release ordering","!!",
         D(0,S),D(200,B),U(210,S),D(211,S),U(220,B),D(411,B),U(420,B),U(430,S));
    CASE("lost previous trigger up after new Space cannot prevent next mapping","!*",
         D(0,S),D(200,B),U(210,S),D(211,S),LOST_UP(220,B),D(411,G),U(420,G),U(430,S));
    CASE("new nonrepeat Down supersedes same-key lost up within one hold","!!",
         D(0,S),D(200,B),LOST_UP(210,B),D(220,B),R(225,B),U(230,B),U(240,S));
    CASE("new nonrepeat Down supersedes same-key lost up across holds","!!",
         D(0,S),D(200,B),U(210,S),D(211,S),LOST_UP(220,B),D(411,B),R(415,B),U(420,B),U(430,S));
    CASE("orphan Up after a shortcut is not typing and creates no cooldown","!X*",
         D(0,S),D(200,B),U(210,B),U(220,S),U(221,X),D(222,S),D(422,G),U(430,G),U(440,S));
    CASE("unrelated orphan Up passes through without settling pending Space","X!",
         D(0,S),U(100,X),D(200,B),U(210,B),U(220,S));
    CASE("held ordinary key release does not cancel an already accepted Space hold","xX!",
         D(0,X),D(250,S),U(300,X),D(450,B),U(460,B),U(470,S));
    CASE("multiple orphan Ups cannot extend typing protection","XXXX!",
         U(0,X),U(50,X),U(100,X),U(150,X),D(151,S),D(351,B),U(360,B),U(370,S));
    CASE("rearm still enforces its own hold threshold","!sgGS",
         D(0,S),D(200,B),U(210,S),D(211,S),D(410,G),U(420,G),U(430,S),U(440,B));
    CASE("fresh Space after missing prior release starts a new hold delay","!sgGS",
         D(0,S),D(200,B),LOST_UP(210,S),LOST_UP(220,B),D(230,S),D(429,G),U(440,G),U(450,S));
    CASE("ordinary typing still gets typing protection","xXsbBS",
         D(0,X),U(10,X),D(11,S),D(211,B),U(220,B),U(230,S));
    CASE("typing protection expires exactly at its boundary","xX!",
         D(0,X),U(10,X),D(210,S),D(410,B),U(420,B),U(430,S));
    CASE("single Space tap is preserved","sS",D(0,S),U(40,S));
    CASE("Command Space passes through and does not enter launcher layer","sSbB",
         ((Input){0,Down,S,false,true,false,false}),((Input){50,Up,S,false,true,false,false}),D(300,B),U(310,B));
    CASE("Space release ends the layer even while old trigger remains held","!gG",
         D(0,S),D(200,B),U(210,S),D(220,G),U(230,G),U(240,B));
    CASE("orphan Up during a pending Space tap cannot discard the buffered down","XsS",
         D(0,S),U(20,X),U(40,S));
    CASE("continuity reset drains abandoned chord edges without a new cooldown","!*",
         D(0,S),D(200,B),RESET(205),U(210,B),U(211,S),D(212,S),D(412,G),U(420,G),U(430,S));
    CASE("continuity reset drops abandoned pending Space and accepts the next hold","*",
         D(0,S),RESET(50),U(60,S),D(61,S),D(261,G),U(270,G),U(280,S));
    CASE("new presses supersede reset drain ownership even when prior ups were lost","!!",
         D(0,S),D(200,B),RESET(205),LOST_UP(210,S),D(211,S),LOST_UP(220,B),D(411,B),U(420,B),U(430,S));
}

static uint32_t random32(uint32_t *state) {
    uint32_t x = *state;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return *state = x;
}

// Each seed produces 120 legitimate holds. Most rearm after 1-20ms; mapped
// keys overlap holds; some releases reach physical state but not the callback;
// nonrepeat downs always describe a new press. No long idle reset is inserted.
static void mixed_user_sequence(uint32_t seed) {
    Input events[MaxEvents];
    char expected[MaxOutput] = {0};
    size_t count = 0, wanted = 0;
    bool held[VirtualKeyCount] = {0};
    uint32_t random = seed;
    uint64_t time = 0;
#define APPEND(e) do { if (count >= MaxEvents) exit(2); events[count++] = (e); } while (0)
    for (unsigned cycle = 0; cycle < 120; ++cycle) {
        time += 1 + random32(&random) % 20;
        APPEND(D(time,S));
        if (random32(&random) & 1) {
            APPEND(U(time+1,X)); expected[wanted++] = 'X';
        }
        time += 200;
        unsigned presses = 1 + random32(&random) % 5;
        for (unsigned p = 0; p < presses; ++p) {
            uint16_t key = (random32(&random) & 1) ? B : G;
            if (held[key]) {
                bool lost = (random32(&random) % 3) == 0;
                APPEND(lost ? LOST_UP(time,key) : U(time,key));
                held[key] = false;
                ++time;
            }
            APPEND(D(time,key)); held[key] = true;
            expected[wanted++] = key == B ? '!' : '*';
            if (random32(&random) & 1) APPEND(R(++time,key));
            if (random32(&random) & 1) APPEND(R(++time,S));
            if (random32(&random) & 1) {
                bool lost = (random32(&random) % 3) == 0;
                APPEND(lost ? LOST_UP(++time,key) : U(++time,key)); held[key] = false;
            }
            time += 1 + random32(&random) % 20;
        }
        APPEND(U(++time,S));
        // Leave held mapped keys for the next hold, as real rollover does.
    }
    if (held[B]) APPEND(U(++time,B));
    if (held[G]) APPEND(U(++time,G));
    char label[100];
    snprintf(label,sizeof label,"mixed user sequence seed=%u, 120 quick holds",seed);
    run(label,expected,200,200,events,count);
#undef APPEND
}

int main(void) {
    explicit_cases();
    const uint32_t seeds[] = {1,2,3,17,42,257,4096,65537,0x12345678u,0x9e3779b9u,0xc0ffeeu,0xffffffffu};
    for (size_t i=0; i<sizeof seeds/sizeof *seeds; ++i) mixed_user_sequence(seeds[i]);
    printf("gesture adversary: %u checks, %u failures; %zu events, %zu expected activations (recognizer-only; no macOS E2E)\n",checks,failures,exercisedEvents,wantedActivations);
    return failures ? 1 : 0;
}
