#ifndef SPACE_GESTURE_H
#define SPACE_GESTURE_H
#include <stdbool.h>
#include <stdint.h>

enum { SpaceKey = 49, VirtualKeyCount = 128 };
typedef enum { Down, Up, Interrupt } Edge;
typedef enum { Idle, Pending, Chord } Phase;
typedef enum { Pass, HoldSpace, ReplayThenPass, Consume, Activate } Action;
typedef struct {
    uint64_t activation, typingGuard;
} GestureTiming;
typedef struct {
    Phase phase;
    // Trigger repeats and releases belong to the chord, even after Space comes up.
    uint64_t consumed[VirtualKeyCount / 64];
    // Drain repeats and releases of abandoned presses, but never block a new press.
    uint64_t releaseOnly[VirtualKeyCount / 64];
    uint64_t began, lastTyping;
} Gesture;

static inline bool anyKeys(const uint64_t keys[VirtualKeyCount / 64]) {
    return (keys[0] | keys[1]) != 0;
}

typedef bool (*KeyIsDown)(uint16_t key);
typedef bool (*CanReplaySpace)(void);

static inline void reconcileTriggers(Gesture *g, KeyIsDown isDown) {
    for (unsigned word = 0; word < VirtualKeyCount / 64; ++word) {
        for (uint64_t bits = g->consumed[word]; bits; bits &= bits - 1) {
            unsigned offset = (unsigned)__builtin_ctzll(bits);
            if (isDown((uint16_t)(word * 64 + offset))) continue;
            uint64_t bit = UINT64_C(1) << offset;
            g->consumed[word] &= ~bit;
            g->releaseOnly[word] |= bit;
        }
    }
}

// Event timestamps in ns from the same Quartz clock. No text is decoded or logged.
static inline Action step(Gesture *g, const GestureTiming *timing, Edge edge, uint16_t key, uint64_t now,
                          bool repeat, bool plain, bool mapped, KeyIsDown isDown, CanReplaySpace canReplaySpace) {
    const bool freshSpace = edge == Down && key == SpaceKey && !repeat;
    if (freshSpace) {
        if (anyKeys(g->consumed)) reconcileTriggers(g, isDown);
        // A fresh down starts a fresh hold even if the prior release was lost.
        g->phase = Idle;
    }
    unsigned word = key / 64;
    uint64_t mask = UINT64_C(1) << (key & 63);
    if (edge != Interrupt && key < VirtualKeyCount) {
        if (g->consumed[word] & mask) {
            if (edge == Up) g->consumed[word] &= ~mask;
            return Consume;
        }
        if (g->releaseOnly[word] & mask) {
            if (edge == Down && repeat) return Consume;
            g->releaseOnly[word] &= ~mask;
            if (edge == Up) return Consume;
            // A new key-down is a new press, not part of the swallowed one.
        }
    }
    if (g->phase == Chord && edge != Interrupt && key == SpaceKey) {
        if (edge == Up) g->phase = Idle;
        return Consume;
    }
    if (edge == Down && key != SpaceKey && key < VirtualKeyCount && mapped && plain && !repeat &&
        (g->phase == Chord || (g->phase == Pending && now >= g->began && now - g->began >= timing->activation))) {
        g->phase = Chord;
        g->consumed[word] |= mask;
        return Activate;
    }
    if (g->phase == Pending) {
        // Native repeats belong to the buffered press, not to typing.
        if (edge == Down && key == SpaceKey && repeat) return Consume;
        // This event settles the hold as ordinary input, not as a shortcut.
        g->phase = Idle;
        if (canReplaySpace()) {
            g->lastTyping = now;
            return ReplayThenPass;
        }
        // The original down was swallowed. Drain its orphan repeat and up,
        // but leave unrelated events and the next physical Space alone.
        const bool space = edge != Interrupt && key == SpaceKey;
        if (!space || edge != Up) g->releaseOnly[SpaceKey / 64] |= UINT64_C(1) << (SpaceKey & 63);
        if (space) return Consume;
    }
    if (freshSpace && plain && !anyKeys(g->consumed) &&
        (!g->lastTyping || (now >= g->lastTyping && now - g->lastTyping >= timing->typingGuard))) {
        g->phase = Pending;
        g->began = now;
        return HoldSpace;
    }
    if (edge != Interrupt) g->lastTyping = now;
    return Pass;
}
#endif
