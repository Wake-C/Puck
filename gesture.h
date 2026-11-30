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
    // Ownership of a swallowed press is independent of the current Space hold.
    // These bits drain its repeats/up; they never lock out a different press.
    uint64_t consumed[VirtualKeyCount / 64];
    uint64_t releaseOnly[VirtualKeyCount / 64];
    // Only downs actually delivered as ordinary input can have typing releases.
    uint64_t typingDown[VirtualKeyCount / 64];
    uint64_t began, lastTyping;
    bool hasTyping;
} Gesture;

static inline bool anyKeys(const uint64_t keys[VirtualKeyCount / 64]) {
    return (keys[0] | keys[1]) != 0;
}

typedef bool (*KeyIsDown)(uint16_t key);
typedef bool (*CanReplaySpace)(void);

static inline void noteTyping(Gesture *g, Edge edge, uint16_t key, uint64_t now, bool repeat) {
    (void)repeat;
    if (edge == Interrupt || key >= VirtualKeyCount) return;
    const unsigned word = key / 64;
    const uint64_t bit = UINT64_C(1) << (key & 63);
    if (edge == Down) {
        // A passed plain repeat is text, including when its initial down was a
        // Command shortcut. Shortcut-owned repeats are consumed before here.
        g->typingDown[word] |= bit;
    } else {
        if (!(g->typingDown[word] & bit)) return;
        g->typingDown[word] &= ~bit;
    }
    if (!g->hasTyping || now > g->lastTyping) g->lastTyping = now;
    g->hasTyping = true;
}

static inline void notePassedInput(Gesture *g, Edge edge, uint16_t key, uint64_t now,
                                   bool repeat, bool typingEligible) {
    // The down owns its up even if the modifiers changed before release.
    if (edge == Up || typingEligible) noteTyping(g, edge, key, now, repeat);
}

// Continuity was interrupted. Abandoned shortcut edges must not become typing,
// and a new physical down must still be able to start immediately.
static inline void resetGesture(Gesture *g) {
    if (g->phase != Idle)
        g->releaseOnly[SpaceKey / 64] |= UINT64_C(1) << (SpaceKey & 63);
    for (unsigned i = 0; i < VirtualKeyCount / 64; ++i) {
        g->releaseOnly[i] |= g->consumed[i];
        g->consumed[i] = 0;
    }
    g->phase = Idle;
    g->began = 0;
    // Known ordinary input remains ordinary input across a tap interruption.
    // Recovery neither creates a new typing timestamp nor erases a real one.
}

// Event timestamps in ns from the same Quartz clock. No text is decoded or logged.
static inline Action stepWithTyping(Gesture *g, const GestureTiming *timing, Edge edge, uint16_t key, uint64_t now,
                                    bool repeat, bool plain, bool mapped, bool typingEligible,
                                    KeyIsDown isDown, CanReplaySpace canReplaySpace) {
    // A HID query reports the state now, not at this queued event's timestamp.
    // Delivered fresh downs define new presses, even if the previous up was lost.
    // In particular, other owned keys must not veto a new Space session.
    (void)isDown;
    const bool freshSpace = edge == Down && key == SpaceKey && !repeat;
    if (freshSpace) {
        // A fresh down starts a fresh hold even if the prior release was lost.
        g->phase = Idle;
    }
    unsigned word = key / 64;
    uint64_t mask = UINT64_C(1) << (key & 63);
    if (edge != Interrupt && key < VirtualKeyCount) {
        if (edge == Down && !repeat) {
            // Even the same key may have a new press after an undelivered up.
            g->consumed[word] &= ~mask;
            g->releaseOnly[word] &= ~mask;
            g->typingDown[word] &= ~mask;
        } else if ((g->consumed[word] | g->releaseOnly[word]) & mask) {
            if (edge == Up) {
                g->consumed[word] &= ~mask;
                g->releaseOnly[word] &= ~mask;
            }
            return Consume;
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
        // Releases do not express a new typing/chord decision. They can be old
        // shortcut cleanup, a lost down, or a genuine typing key being released.
        if (edge == Up && key != SpaceKey) {
            notePassedInput(g, edge, key, now, repeat, typingEligible);
            return Pass;
        }
        // This event settles the hold as ordinary input, not as a shortcut.
        g->phase = Idle;
        if (canReplaySpace()) {
            noteTyping(g, Down, SpaceKey, now, false);
            notePassedInput(g, edge, key, now, repeat, typingEligible);
            return ReplayThenPass;
        }
        // The original down was swallowed. Drain its orphan repeat and up,
        // but leave unrelated events and the next physical Space alone.
        const bool space = edge != Interrupt && key == SpaceKey;
        if (!space || edge != Up) g->releaseOnly[SpaceKey / 64] |= UINT64_C(1) << (SpaceKey & 63);
        if (space) return Consume;
    }
    if (freshSpace && plain &&
        (!g->hasTyping || (now >= g->lastTyping && now - g->lastTyping >= timing->typingGuard))) {
        g->phase = Pending;
        g->began = now;
        return HoldSpace;
    }
    notePassedInput(g, edge, key, now, repeat, typingEligible);
    return Pass;
}

// Callers without system-modifier information treat passed downs as typing.
static inline Action step(Gesture *g, const GestureTiming *timing, Edge edge, uint16_t key, uint64_t now,
                          bool repeat, bool plain, bool mapped, KeyIsDown isDown, CanReplaySpace canReplaySpace) {
    return stepWithTyping(g, timing, edge, key, now, repeat, plain, mapped, true, isDown, canReplaySpace);
}
#endif
