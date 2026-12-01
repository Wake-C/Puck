#include "../gesture.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * Deterministic user scripts, not macOS or physical-keyboard E2E tests.
 *
 * The oracle knows only what a user asked to do: launch the mapped application,
 * type a key, or send a modified shortcut. It never reads Gesture's phase,
 * consumed-key sets, or typing timestamps. The same Gesture survives every
 * script in a seed, including immediate re-holds and transitions back to typing.
 */
enum { Unmapped = 12, Command = 55, TraceLength = 40, OutputLimit = 4096 };
static const uint16_t mappings[] = {0, 11, 5, 13, 9, 8};
enum { MappingCount = sizeof mappings / sizeof *mappings };
typedef enum { KeyDown, KeyUp, Flags, Launch } OutputKind;
typedef struct { OutputKind kind; uint16_t key; bool repeat, plain; } Output;
typedef struct {
    uint64_t ms;
    Edge edge;
    uint16_t key;
    bool repeat, plain;
    Action action;
} Trace;
typedef struct {
    Gesture gesture;
    GestureTiming timing;
    uint32_t seed, random;
    uint64_t now;
    unsigned hold, guard, iteration;
    const char *script;
    Output actual[OutputLimit], expected[OutputLimit];
    size_t actualCount, expectedCount, eventCount, launchCount, typingCount;
    Trace trace[TraceLength];
    size_t traceCount;
} Harness;

static bool physical[VirtualKeyCount];
static bool is_down(uint16_t key) { return physical[key]; }
static bool can_replay(void) { return true; }
static bool is_mapped(uint16_t key) {
    for (size_t i = 0; i < MappingCount; ++i) if (mappings[i] == key) return true;
    return false;
}

static uint32_t next_random(Harness *h) {
    uint32_t x = h->random;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    return h->random = x;
}
static unsigned pick(Harness *h, unsigned n) { return next_random(h) % n; }
static void advance(Harness *h, unsigned ms) { h->now += (uint64_t)ms * 1000000; }

static const char *action_name(Action action) {
    switch (action) {
        case Pass: return "Pass";
        case HoldSpace: return "HoldSpace";
        case ReplayThenPass: return "ReplayThenPass";
        case Consume: return "Consume";
        case Activate: return "Activate";
    }
    return "invalid";
}
static void print_output(Output o) {
    const char *names[] = {"down", "up", "flags", "launch"};
    fprintf(stderr, "%s(%u%s%s)", names[o.kind], o.key,
            o.repeat ? ",repeat" : "", o.plain ? "" : ",modified");
}
static void fail(Harness *h, const char *reason) {
    fprintf(stderr, "FAIL user-behavior seed=0x%08" PRIx32
            " script=%u:%s hold=%u guard=%u: %s\n",
            h->seed, h->iteration, h->script, h->hold, h->guard, reason);
    fprintf(stderr, "  reproduce: gesture-user-behavior-test 0x%08" PRIx32 " %u %u\n",
            h->seed, h->hold, h->guard);
    size_t first = h->traceCount > TraceLength ? h->traceCount - TraceLength : 0;
    for (size_t i = first; i < h->traceCount; ++i) {
        Trace t = h->trace[i % TraceLength];
        fprintf(stderr, "  t=%" PRIu64 "ms %s key=%u%s%s -> %s\n", t.ms,
                t.edge == Down ? "down" : t.edge == Up ? "up" : "flags",
                t.key, t.repeat ? " repeat" : "", t.plain ? "" : " modified",
                action_name(t.action));
    }
    size_t common = h->actualCount < h->expectedCount ? h->actualCount : h->expectedCount;
    size_t at = 0;
    for (; at < common; ++at) {
        Output a = h->actual[at], e = h->expected[at];
        if (a.kind != e.kind || a.key != e.key || a.repeat != e.repeat || a.plain != e.plain) break;
    }
    fprintf(stderr, "  first differing output %zu; expected=%zu actual=%zu\n",
            at, h->expectedCount, h->actualCount);
    if (at < h->expectedCount) { fputs("  expected ", stderr); print_output(h->expected[at]); fputc('\n', stderr); }
    if (at < h->actualCount) { fputs("  actual   ", stderr); print_output(h->actual[at]); fputc('\n', stderr); }
    exit(1);
}

static void append(Harness *h, bool expected, Output o) {
    size_t *count = expected ? &h->expectedCount : &h->actualCount;
    Output *outputs = expected ? h->expected : h->actual;
    if (*count == OutputLimit) fail(h, "test output capacity exceeded");
    outputs[(*count)++] = o;
}
static Output edge_output(Edge edge, uint16_t key, bool repeat, bool plain) {
    return (Output){edge == Down ? KeyDown : edge == Up ? KeyUp : Flags, key, repeat, plain};
}
static void event(Harness *h, Edge edge, uint16_t key, unsigned delay, bool repeat,
                  bool plain, bool typingEligible) {
    advance(h, delay);
    if (edge != Interrupt) {
        if (edge == Up && !physical[key]) fail(h, "generator released a key that was not held");
        if (edge == Down && repeat && !physical[key]) fail(h, "generator repeated an unheld key");
        if (edge == Down && !repeat && physical[key]) fail(h, "generator pressed a key without releasing it");
        physical[key] = edge == Down;
    }
    Action a = stepWithTyping(&h->gesture, &h->timing, edge, key, h->now, repeat, plain,
                              is_mapped(key), typingEligible, is_down, can_replay);
    h->trace[h->traceCount++ % TraceLength] = (Trace){h->now / 1000000, edge, key, repeat, plain, a};
    ++h->eventCount;
    if (a == Activate) {
        append(h, false, (Output){Launch, key, false, true});
        ++h->launchCount;
    }
    if (a == ReplayThenPass) {
        append(h, false, (Output){KeyDown, SpaceKey, false, true});
        ++h->typingCount;
    }
    if (a == Pass || a == ReplayThenPass) {
        append(h, false, edge_output(edge, key, repeat, plain));
        ++h->typingCount;
    }
}
static void silent(Harness *h, Edge edge, uint16_t key, unsigned delay, bool repeat) {
    event(h, edge, key, delay, repeat, true, true);
}
static void ordinary(Harness *h, Edge edge, uint16_t key, unsigned delay, bool repeat, bool plain) {
    append(h, true, edge_output(edge, key, repeat, plain));
    event(h, edge, key, delay, repeat, plain, true);
}
static void system_shortcut(Harness *h, Edge edge, uint16_t key, unsigned delay, bool repeat, bool plain) {
    append(h, true, edge_output(edge, key, repeat, plain));
    event(h, edge, key, delay, repeat, plain, false);
}
static void launch(Harness *h, uint16_t key, unsigned delay) {
    append(h, true, (Output){Launch, key, false, true});
    event(h, Down, key, delay, false, true, true);
    if (h->actualCount != h->expectedCount || !h->actualCount ||
        h->actual[h->actualCount - 1].kind != Launch || h->actual[h->actualCount - 1].key != key)
        fail(h, "fresh mapped key-down did not produce its application action immediately");
}
static void check(Harness *h) {
    if (h->actualCount != h->expectedCount) fail(h, "application actions or ordinary event count differ");
    for (size_t i = 0; i < h->expectedCount; ++i) {
        Output a = h->actual[i], e = h->expected[i];
        if (a.kind != e.kind || a.key != e.key || a.repeat != e.repeat || a.plain != e.plain)
            fail(h, "application action or ordinary event order differs");
    }
    for (unsigned i = 0; i < VirtualKeyCount; ++i)
        if (physical[i]) fail(h, "script left a physical key held");
    h->expectedCount = h->actualCount = 0;
}
static void ready(Harness *h) {
    /* This pause follows actual typing, not a fabricated cooldown between chords. */
    advance(h, h->guard + 1);
}
static void release_triggers(Harness *h) {
    unsigned start = pick(h, MappingCount);
    for (unsigned i = 0; i < MappingCount; ++i) {
        uint16_t key = mappings[(i + start) % MappingCount];
        if (physical[key]) silent(h, Up, key, pick(h, 8), false);
    }
}

/* A thumb remains on Space while the user thinks, changes apps, rolls fingers,
 * and returns to earlier apps. Fresh trigger presses, not holds, are actions. */
static void continuous_switching(Harness *h) {
    ready(h);
    silent(h, Down, SpaceKey, 0, false);
    advance(h, h->hold + pick(h, 21));
    unsigned count = 25 + pick(h, 56);
    for (unsigned i = 0; i < count; ++i) {
        uint16_t key = mappings[pick(h, MappingCount)];
        if (physical[key]) silent(h, Up, key, pick(h, 10), false);
        launch(h, key, pick(h, 20));
        if (pick(h, 2)) silent(h, Down, key, pick(h, 40), true);
        if (pick(h, 3) == 0) silent(h, Down, SpaceKey, 100 + pick(h, 1500), true);
        if (pick(h, 2)) silent(h, Up, key, 1 + pick(h, 30), false);
    }
    if (pick(h, 2)) release_triggers(h);
    silent(h, Up, SpaceKey, pick(h, 10), false);
    release_triggers(h);
}

/* Space-first release followed immediately by another hold is common. The
 * preceding trigger can still be physically down when the next app is chosen. */
static void immediate_reholds(Harness *h) {
    ready(h);
    unsigned count = 12 + pick(h, 25);
    for (unsigned i = 0; i < count; ++i) {
        silent(h, Down, SpaceKey, pick(h, 16), false);
        advance(h, h->hold + pick(h, 8));
        uint16_t key = mappings[pick(h, MappingCount)];
        if (physical[key]) silent(h, Up, key, 0, false);
        launch(h, key, 0);
        silent(h, Up, SpaceKey, 1 + pick(h, 15), false);
        if (pick(h, 3) == 0) release_triggers(h);
    }
    release_triggers(h);
}

static void same_key_represses(Harness *h) {
    ready(h);
    uint16_t key = mappings[pick(h, MappingCount)];
    silent(h, Down, SpaceKey, 0, false);
    advance(h, h->hold);
    unsigned count = 12 + pick(h, 25);
    for (unsigned i = 0; i < count; ++i) {
        launch(h, key, pick(h, 4));
        unsigned repeats = pick(h, 5);
        for (unsigned j = 0; j < repeats; ++j) silent(h, Down, key, 30, true);
        silent(h, Up, key, 1 + pick(h, 20), false);
        if (pick(h, 2)) silent(h, Down, SpaceKey, 20, true);
    }
    silent(h, Up, SpaceKey, 0, false);
}

static void quick_space_typing(Harness *h) {
    /* Plain taps work immediately after the previous script, with no pause. */
    unsigned taps = 1 + pick(h, 5);
    for (unsigned i = 0; i < taps; ++i) {
        ordinary(h, Down, SpaceKey, pick(h, 20), false, true);
        ordinary(h, Up, SpaceKey, 1 + pick(h, h->hold - 1), false, true);
    }
}

/* The user types a space and the next letter before hold delay, including both
 * common release orders. The mapped letter is still ordinary text. */
static void rolling_text(Harness *h) {
    uint16_t key = mappings[pick(h, MappingCount)];
    ordinary(h, Down, SpaceKey, 0, false, true);
    ordinary(h, Down, key, pick(h, h->hold), false, true);
    if (pick(h, 2)) {
        ordinary(h, Up, SpaceKey, 1 + pick(h, 30), false, true);
        ordinary(h, Up, key, 1 + pick(h, 30), false, true);
    } else {
        ordinary(h, Up, key, 1 + pick(h, 30), false, true);
        ordinary(h, Up, SpaceKey, 1 + pick(h, 30), false, true);
    }
}

/* Real ordinary typing protects the following Space press, even if the user
 * then holds that already-passed-through Space beyond the activation delay. */
static void protected_typing(Harness *h) {
    ready(h);
    uint16_t key = mappings[pick(h, MappingCount)];
    ordinary(h, Down, Unmapped, 0, false, true);
    ordinary(h, Up, Unmapped, 10, false, true);
    ordinary(h, Down, SpaceKey, pick(h, h->guard), false, true);
    ordinary(h, Down, SpaceKey, h->hold + pick(h, 400), true, true);
    ordinary(h, Down, key, 0, false, true);
    ordinary(h, Up, SpaceKey, 5, false, true);
    ordinary(h, Up, key, 5, false, true);
}

static void command_space(Harness *h) {
    ready(h);
    if (pick(h, 2)) {
        /* Open the system launcher while the last app trigger is still down. */
        uint16_t previous = mappings[pick(h, MappingCount)];
        silent(h, Down, SpaceKey, 0, false);
        launch(h, previous, h->hold);
        silent(h, Up, SpaceKey, 0, false);
    }
    system_shortcut(h, Interrupt, Command, 0, false, false);
    system_shortcut(h, Down, SpaceKey, pick(h, 20), false, false);
    unsigned repeats = pick(h, 4);
    for (unsigned i = 0; i < repeats; ++i)
        system_shortcut(h, Down, SpaceKey, h->hold + 30, true, false);
    if (pick(h, 2)) {
        system_shortcut(h, Interrupt, Command, 5, false, true);
        /* This plain up still belongs to the modified down; it is not typing. */
        ordinary(h, Up, SpaceKey, 10, false, true);
    } else {
        system_shortcut(h, Up, SpaceKey, 10, false, false);
        system_shortcut(h, Interrupt, Command, 5, false, true);
    }
    /* Cmd+Space is a system shortcut, so it must not create a typing cooldown. */
    uint16_t key = mappings[pick(h, MappingCount)];
    silent(h, Down, SpaceKey, pick(h, 16), false);
    if (physical[key]) silent(h, Up, key, 0, false);
    launch(h, key, h->hold);
    silent(h, Up, SpaceKey, 0, false);
    release_triggers(h);
}

static void modified_text(Harness *h) {
    ready(h);
    uint16_t key = mappings[pick(h, MappingCount)];
    uint16_t modifier = pick(h, 2) ? 56 : 58; /* Shift or Option. */
    system_shortcut(h, Interrupt, modifier, 0, false, false);
    ordinary(h, Down, key, 0, false, false);
    if (pick(h, 2)) {
        system_shortcut(h, Interrupt, modifier, 5, false, true);
        ordinary(h, Up, key, 5, false, true);
    } else {
        ordinary(h, Up, key, 5, false, false);
        system_shortcut(h, Interrupt, modifier, 5, false, true);
    }
    /* Shift/Option text remains genuine typing, unlike Command shortcuts. */
    ordinary(h, Down, SpaceKey, 0, false, true);
    ordinary(h, Down, key, h->hold, false, true);
    ordinary(h, Up, key, 5, false, true);
    ordinary(h, Up, SpaceKey, 5, false, true);
}

int main(int argc, char **argv) {
    static const struct { const char *name; void (*run)(Harness *); } scripts[] = {
        {"continuous-switching", continuous_switching},
        {"immediate-reholds", immediate_reholds},
        {"same-key-represses", same_key_represses},
        {"quick-space-typing", quick_space_typing},
        {"rolling-text", rolling_text},
        {"protected-typing", protected_typing},
        {"command-space-then-immediate-hold", command_space},
        {"shift-option-text", modified_text}
    };
    const size_t scriptCount = sizeof scripts / sizeof *scripts;
    const uint32_t baseSeed = argc > 1 ? (uint32_t)strtoul(argv[1], NULL, 0) : UINT32_C(0x5041434b);
    const unsigned seeds = argc > 1 ? 1 : 48;
    size_t totalEvents = 0, totalLaunches = 0, totalTyping = 0, totalScripts = 0;
    uint64_t simulatedNs = 0;
    for (unsigned s = 0; s < seeds; ++s) {
        uint32_t seed = baseSeed + s * UINT32_C(0x9e3779b9);
        unsigned hold = s < 32 ? 200 : (s % 2 ? 50 : 500);
        unsigned guard = s < 32 ? 200 : (s % 3 ? 500 : 50);
        if (argc > 2) hold = (unsigned)strtoul(argv[2], NULL, 0);
        if (argc > 3) guard = (unsigned)strtoul(argv[3], NULL, 0);
        if (hold < 2 || guard < 10) {
            fputs("This realistic-timing suite requires hold >= 2 ms and guard >= 10 ms.\n", stderr);
            return 2;
        }
        Harness h = {.seed = seed, .random = seed ? seed : 1, .now = UINT64_C(1000000000),
                     .hold = hold, .guard = guard,
                     .timing = {(uint64_t)hold * 1000000, (uint64_t)guard * 1000000}};
        memset(physical, 0, sizeof physical);
        for (unsigned i = 0; i < 160; ++i) {
            unsigned chosen = i < scriptCount ? i : pick(&h, (unsigned)scriptCount);
            h.iteration = i;
            h.script = scripts[chosen].name;
            scripts[chosen].run(&h);
            check(&h);
            ++totalScripts;
        }
        totalEvents += h.eventCount;
        totalLaunches += h.launchCount;
        totalTyping += h.typingCount;
        simulatedNs += h.now - UINT64_C(1000000000);
    }
    printf("PASS user-behavior: %u deterministic seeds, %zu scripts, %zu input events, "
           "%zu expected launches, %zu ordinary output edges; %.1f simulated hours.\n",
           seeds, totalScripts, totalEvents, totalLaunches, totalTyping,
           (double)simulatedNs / 3600000000000.0);
    puts("Scope: portable recognizer replay only; no macOS delivery, app focus, or physical keyboard claim.");
    return 0;
}
