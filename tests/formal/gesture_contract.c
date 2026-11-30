#include "gesture.h"

extern uint16_t nondet_u16(void);
extern uint64_t nondet_u64(void);
extern unsigned nondet_uint(void);
extern _Bool nondet_bool(void);

#define MAX_DELAY UINT64_C(2000000000)
#define START_TIME UINT64_C(10000000000)

#ifdef VERIFY_REACHABILITY
#define REACHABLE(condition) __CPROVER_cover(condition)
#else
#define REACHABLE(condition) ((void)0)
#endif

static bool replay_allowed;
static bool replay(void) { return replay_allowed; }
static bool physical(uint16_t key) { (void)key; return nondet_bool(); }

static uint64_t delay(void) {
    uint64_t value = nondet_u64();
    __CPROVER_assume(value <= MAX_DELAY);
    return value;
}

static uint16_t trigger(void) {
    uint16_t key = nondet_u16();
    __CPROVER_assume(key < VirtualKeyCount && key != SpaceKey);
    return key;
}

static Action event(Gesture *g, const GestureTiming *timing, Edge edge, uint16_t key,
                    uint64_t now, bool repeat, bool plain, bool mapped, bool typing) {
    return stepWithTyping(g, timing, edge, key, now, repeat, plain, mapped, typing,
                          physical, replay);
}

void continuous(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    uint16_t previous = trigger();
    replay_allowed = nondet_bool();
    for (unsigned hold = 0; hold < 3; ++hold) {
        Action a = event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
        __CPROVER_assert(a == HoldSpace, "continuous: fresh Space has no shortcut cooldown");
        if (nondet_bool()) {
            a = event(&g, &timing, Down, SpaceKey, now, true, true, false, true);
            __CPROVER_assert(a == Consume, "continuous: buffered Space repeat cannot type");
        }
        now += timing.activation;
        for (unsigned choice = 0; choice < 3; ++choice) {
            uint16_t key = trigger();
            a = event(&g, &timing, Down, key, now, false, true, true, true);
            __CPROVER_assert(a == Activate, "continuous: every fresh mapped press chooses its application");
            REACHABLE(hold == 2 && choice == 2 && key == previous);
            REACHABLE(hold == 2 && choice == 2 && key / 64 != previous / 64);
            previous = key;
            if (nondet_bool()) {
                a = event(&g, &timing, Down, key, ++now, true,
                          nondet_bool(), nondet_bool(), nondet_bool());
                __CPROVER_assert(a == Consume, "continuous: trigger repeat cannot type or activate");
            }
            if (nondet_bool()) {
                a = event(&g, &timing, Up, key, ++now, false,
                          nondet_bool(), nondet_bool(), nondet_bool());
                __CPROVER_assert(a == Consume, "continuous: trigger release cannot type");
            }
            if (nondet_bool()) {
                a = event(&g, &timing, Down, SpaceKey, ++now, true,
                          nondet_bool(), nondet_bool(), nondet_bool());
                __CPROVER_assert(a == Consume, "continuous: chord Space repeat cannot type");
            }
            now += delay();
        }
        bool released = nondet_bool();
        if (released) {
            a = event(&g, &timing, Up, SpaceKey, ++now, false,
                      nondet_bool(), nondet_bool(), nondet_bool());
            __CPROVER_assert(a == Consume, "continuous: Space release cannot type");
        }
        bool reset = nondet_bool();
        if (reset) resetGesture(&g);
        REACHABLE(hold == 2 && !released && reset);
        REACHABLE(hold == 2 && !released && !reset);
        ++now;
    }
    REACHABLE(timing.activation == 0 && timing.typingGuard == MAX_DELAY);
    REACHABLE(timing.activation == MAX_DELAY && timing.typingGuard == 0);
}

void fresh_hold_threshold(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    uint16_t key = trigger();
    replay_allowed = true;
    event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    now += timing.activation;
    event(&g, &timing, Down, key, now, false, true, true, true);
    if (nondet_bool()) event(&g, &timing, Up, SpaceKey, ++now, false, true, false, true);
    if (nondet_bool()) resetGesture(&g);
    event(&g, &timing, Down, SpaceKey, ++now, false, true, false, true);
    uint64_t elapsed = delay();
    __CPROVER_assume(elapsed <= timing.activation);
    Action a = event(&g, &timing, Down, key, now + elapsed, false, true, true, true);
    __CPROVER_assert(elapsed >= timing.activation || a == ReplayThenPass,
                     "threshold: an early key remains ordinary input after a new hold");
    __CPROVER_assert(elapsed < timing.activation || a == Activate,
                     "threshold: the exact hold boundary permits activation");
    REACHABLE(elapsed < timing.activation);
    REACHABLE(elapsed == timing.activation && timing.activation == 0);
    REACHABLE(elapsed == timing.activation && timing.activation == MAX_DELAY);
}

void released_layer(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    uint16_t key = trigger();
    replay_allowed = true;
    event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    now += timing.activation;
    event(&g, &timing, Down, key, now, false, true, true, true);
    event(&g, &timing, Up, SpaceKey, ++now, false, true, false, true);
    Action a = event(&g, &timing, Down, trigger(), ++now, false, true, true, true);
    __CPROVER_assert(a == Pass, "release: mapped input types after Space ends the layer");
    REACHABLE(timing.activation == 0);
    REACHABLE(timing.activation == MAX_DELAY);
}

void ordinary_typing(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    uint16_t key = trigger();
    replay_allowed = true;
    Action a = event(&g, &timing, Down, key, now, false, nondet_bool(), false, true);
    __CPROVER_assert(a == Pass, "typing: ordinary down is delivered");
    if (nondet_bool()) resetGesture(&g);
    if (nondet_bool()) {
        now += delay();
        a = event(&g, &timing, Down, key, now, true, nondet_bool(), false, true);
        __CPROVER_assert(a == Pass, "typing: ordinary repeat is delivered");
    }
    if (nondet_bool()) {
        now += delay();
        a = event(&g, &timing, Up, key, now, false, false, false, false);
        __CPROVER_assert(a == Pass, "typing: release remains delivered after modifiers change");
    }
    if (nondet_bool()) resetGesture(&g);
    uint64_t elapsed = delay();
    __CPROVER_assume(elapsed <= timing.typingGuard);
    a = event(&g, &timing, Down, SpaceKey, now + elapsed, false, true, false, true);
    __CPROVER_assert(elapsed >= timing.typingGuard || a == Pass,
                     "typing: ordinary input protects Space through recovery and modifier changes");
    __CPROVER_assert(elapsed < timing.typingGuard || a == HoldSpace,
                     "typing: protection ends at its exact boundary");
    if (elapsed < timing.typingGuard) {
        a = event(&g, &timing, Down, trigger(), now + elapsed + timing.activation,
                  false, true, true, true);
        __CPROVER_assert(a == Pass, "typing: protected Space stays ordinary input for its whole hold");
    }
    REACHABLE(elapsed < timing.typingGuard);
    REACHABLE(elapsed == timing.typingGuard && timing.typingGuard == 0);
    REACHABLE(elapsed == timing.typingGuard && timing.typingGuard == MAX_DELAY);
}

void system_shortcuts(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    uint16_t key = nondet_u16();
    __CPROVER_assume(key < VirtualKeyCount);
    replay_allowed = true;
    Action a = event(&g, &timing, Down, key, now, false, false, true, false);
    __CPROVER_assert(a == Pass, "system: modified down is delivered");
    bool plain_repeat = nondet_bool();
    if (plain_repeat) {
        now += delay();
        a = event(&g, &timing, Down, key, now, true, true, true, true);
        __CPROVER_assert(a == Pass, "system: ordinary repeat after releasing Command is delivered");
    }
    now += delay();
    a = event(&g, &timing, Up, key, now, false, true, true, true);
    __CPROVER_assert(a == Pass, "system: modified press release is delivered");
    uint64_t elapsed = delay();
    __CPROVER_assume(elapsed <= timing.typingGuard);
    a = event(&g, &timing, Down, SpaceKey, now + elapsed, false, true, false, true);
    __CPROVER_assert(plain_repeat || a == HoldSpace,
                     "system: Command and Control shortcuts create no typing cooldown");
    __CPROVER_assert(!plain_repeat || elapsed >= timing.typingGuard || a == Pass,
                     "system: a later ordinary repeat enables typing protection");
    REACHABLE(!plain_repeat && key == SpaceKey && elapsed < timing.typingGuard);
    REACHABLE(plain_repeat && key == SpaceKey && elapsed < timing.typingGuard);
}

void orphan_releases(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    replay_allowed = true;
    if (nondet_bool()) {
        uint16_t typed = trigger();
        event(&g, &timing, Down, typed, now, false, true, false, true);
        event(&g, &timing, Up, typed, now, false, true, false, true);
        now += timing.typingGuard;
    }
    for (unsigned i = 0; i < 3; ++i) {
        Action a = event(&g, &timing, Up, trigger(), ++now, false,
                         nondet_bool(), nondet_bool(), nondet_bool());
        __CPROVER_assert(a == Pass, "orphan: unowned release is delivered");
    }
    Action a = event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    __CPROVER_assert(a == HoldSpace, "orphan: releases without typing downs cannot start protection");
    for (unsigned i = 0; i < 3; ++i) {
        a = event(&g, &timing, Up, trigger(), now, false,
                  nondet_bool(), nondet_bool(), nondet_bool());
        __CPROVER_assert(a == Pass, "orphan: unrelated release does not settle buffered Space");
    }
    a = event(&g, &timing, Down, trigger(), now + timing.activation, false, true, true, true);
    __CPROVER_assert(a == Activate, "orphan: accepted hold survives unrelated releases");
    REACHABLE(timing.typingGuard == MAX_DELAY);
}

void recovery(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    uint16_t key = trigger();
    replay_allowed = nondet_bool();
    event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    bool chord = nondet_bool();
    if (chord) event(&g, &timing, Down, key, now += timing.activation, false, true, true, true);
    resetGesture(&g);
    if (nondet_bool()) resetGesture(&g);
    Action a = event(&g, &timing, Down, SpaceKey, ++now, true,
                     nondet_bool(), nondet_bool(), nondet_bool());
    __CPROVER_assert(a == Consume, "recovery: abandoned Space repeat cannot leak");
    if (chord) {
        a = event(&g, &timing, Down, key, ++now, true,
                  nondet_bool(), nondet_bool(), nondet_bool());
        __CPROVER_assert(a == Consume, "recovery: abandoned trigger repeat cannot leak");
        a = event(&g, &timing, Up, key, ++now, false,
                  nondet_bool(), nondet_bool(), nondet_bool());
        __CPROVER_assert(a == Consume, "recovery: abandoned trigger release cannot leak");
    }
    a = event(&g, &timing, Up, SpaceKey, ++now, false,
              nondet_bool(), nondet_bool(), nondet_bool());
    __CPROVER_assert(a == Consume, "recovery: abandoned Space release cannot leak");
    a = event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    __CPROVER_assert(a == HoldSpace, "recovery: cleanup cannot create a shortcut cooldown");
    a = event(&g, &timing, Down, key, now + timing.activation, false, true, true, true);
    __CPROVER_assert(a == Activate, "recovery: new presses work after continuity reset");
    REACHABLE(chord);
    REACHABLE(!chord);
}

void replay_policy(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    replay_allowed = nondet_bool();
    event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    unsigned settlement = nondet_uint();
    __CPROVER_assume(settlement < 3);
    Edge edge = settlement == 0 ? Up : settlement == 1 ? Down : Interrupt;
    uint16_t key = settlement == 0 ? SpaceKey : settlement == 1 ? trigger() : UINT16_MAX;
    now += delay();
    Action a = event(&g, &timing, edge, key, now, false, false, false, false);
    __CPROVER_assert(!replay_allowed || a == ReplayThenPass,
                     "replay: safe buffered Space is returned as ordinary input");
    __CPROVER_assert(replay_allowed || a == (settlement == 0 ? Consume : Pass),
                     "replay: denied replay drops only the owned Space event");
    if (!replay_allowed && settlement != 0) {
        a = event(&g, &timing, Down, SpaceKey, now, true,
                  nondet_bool(), nondet_bool(), nondet_bool());
        __CPROVER_assert(a == Consume, "replay: denied Space repeat cannot leak");
        a = event(&g, &timing, Up, SpaceKey, now, false,
                  nondet_bool(), nondet_bool(), nondet_bool());
        __CPROVER_assert(a == Consume, "replay: denied Space release cannot leak");
    }
    a = event(&g, &timing, Down, SpaceKey, now, false, true, false, true);
    __CPROVER_assert(!replay_allowed || timing.typingGuard == 0 || a == Pass,
                     "replay: ordinary replayed Space enables typing protection");
    __CPROVER_assert(replay_allowed || a == HoldSpace,
                     "replay: refused replay does not manufacture typing protection");
    REACHABLE(replay_allowed && settlement == 0 && timing.typingGuard > 0);
    REACHABLE(!replay_allowed && settlement == 0);
    REACHABLE(!replay_allowed && settlement == 1);
    REACHABLE(!replay_allowed && settlement == 2);
}

void arbitrary_inputs(void) {
    Gesture g = {0};
    GestureTiming timing = {delay(), delay()};
    uint64_t now = START_TIME;
    for (unsigned i = 0; i < 8; ++i) {
        unsigned raw_edge = nondet_uint();
        __CPROVER_assume(raw_edge <= Interrupt);
        Edge edge = (Edge)raw_edge;
        uint16_t key = nondet_u16();
        bool repeat = nondet_bool(), plain = nondet_bool(), mapped = nondet_bool();
        bool typing = nondet_bool();
        replay_allowed = nondet_bool();
        if (nondet_bool()) resetGesture(&g);
        now = nondet_u64();
        Action a = event(&g, &timing, edge, key, now, repeat, plain, mapped, typing);
        __CPROVER_assert(a != Activate ||
                         (edge == Down && key != SpaceKey && key < VirtualKeyCount &&
                          !repeat && plain && mapped),
                         "safety: only a fresh mapped unmodified trigger can activate");
        __CPROVER_assert(a != HoldSpace || (edge == Down && key == SpaceKey && !repeat && plain),
                         "safety: only a fresh unmodified Space can be buffered");
        REACHABLE(i == 7 && a == Activate);
        REACHABLE(i == 7 && key == UINT16_MAX);
        REACHABLE(i == 7 && now == 0);
        REACHABLE(i == 7 && now == UINT64_MAX);
    }
}
