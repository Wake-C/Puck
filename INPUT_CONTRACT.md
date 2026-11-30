# Space shortcut behavior

The Space hold is the lifetime of the launcher layer. Trigger-key ownership and
ordinary typing protection are separate from that lifetime.

## User-visible contract

1. Hold an unmodified Space for the configured hold delay, then press a mapped
   key to request that application.
2. Keep Space held to request other applications, including returning to the
   same application. Different trigger keys may overlap; one key does not lock
   the others out.
3. Release Space to finish that hold. A new physical Space down may start
   immediately, even while a previous trigger is still held. It has its own
   normal hold delay and no extra shortcut cooldown.
4. Each new non-repeat trigger down requests one action. Auto-repeat does not
   repeatedly activate applications. A new down can supersede a lost up from
   the previous press of the same key.
5. A short Space tap and an early Space/letter roll remain ordinary input.
   Genuine typing enables the configured typing-protection interval.
6. A key-up without an ordinary input down does not start typing protection.
   Unrelated releases do not cancel an accepted Space hold. A flags-change
   notification with no active blocking modifiers also preserves that hold.
   It never arms a Space press that originally belonged to a system shortcut.
7. Command/Control shortcuts pass through and do not count as text. Shift and
   Option remain eligible for text input. A release belongs to its original
   down, even if the modifiers changed before that release. An ordinary repeat
   after releasing Command/Control is text and starts typing protection.
8. An interrupted listener drains abandoned shortcut edges and permits a new
   physical hold. Recovery does not turn old shortcut cleanup into typing.
   It also preserves the configured protection for genuine typing already seen.
9. Asynchronous application opens may complete out of order. Only the current
   request may explicitly activate its target. A later mapped request, ordinary
   input, system shortcut, mouse click, or stopping the listener supersedes an
   outstanding request. Shortcut repeats/releases and a new pending Space hold
   do not cancel it. Replaying an ordinary Space does supersede it.

For example, with a 200 ms hold delay:

| Event | Required result |
| --- | --- |
| Space down; wait 200 ms; B down | Request B |
| Space up; wait 1 ms; Space down, while B remains held | Start a new hold |
| Wait 200 ms; G down, while B remains held | Request G |
| B up, G up, Space up | Consume shortcut releases; no typing cooldown |

## Ownership and timing

`gesture.h` runs directly against event timestamps. `consumed` and `releaseOnly`
track swallowed downs so their repeat/up edges cannot leak as text. These sets
are not global locks on the next gesture. `typingDown` accounts only for input
actually passed as typing, while the native bridge records copy-failure and
buffered-Space replay paths consistently.

Fresh non-repeat downs identify fresh presses. A current HID key-state sample
is not used to reject a queued historical event: the physical keyboard may
already have advanced beyond that event when its callback runs. Missing a
Space-up without a subsequent fresh down, or reordering an old same-key up past
a new down, remain event-continuity boundaries that require native evidence.

## Verification

| Command | Evidence |
| --- | --- |
| `make test-gesture` | Original regressions, independent adversarial traces, and deterministic user scripts against the production recognizer |
| `make verify-gesture` | CBMC checks production C within explicit bounds and proves each behavioral assertion fails on a temporary production mutation |
| `make test-native` | macOS compilation and callback/focus/launch boundary tests with explicitly substituted system services |
| `make test` | Recognizer, native boundary, and Go tests on macOS |
| `make build-e2e` | Compile the production listener and two isolated fixture applications |
| `make test-e2e` | Real Quartz delivery and real foreground checks using synthetic input on an authorized macOS desktop |

See [formal verification](tests/formal/README.md) for symbolic bounds, replay
assumptions, exact tool version, and coverage limits.

The generated user scripts compare application actions and ordinary downstream
edges, not internal phases or counters. Seeds and timing parameters are printed
on failure. Simulated time is not wall-clock soak testing.

The native integration harness reports `PASSED`, `FAILED`, or `BLOCKED` and
records source hashes. Lack of an interactive desktop or required permissions
is a blocker, never a pass. See [native acceptance](tests/macos/README.md) for
its bounded behavior and evidence limits.

The [Arena review](ARENA_REVIEW.md) records the independent adversaries,
run-proven findings, fixes, and before/after evidence. Its retained regressions
run through `make test-gesture` and `make test-native`.

A release-level claim for an intermittent field failure additionally requires
the affected Mac, the exact candidate binary, real target applications, ordinary
typing, actual Tinycast Command-Space open/close, and repeated use across the
reported failure sequences. Neither a launch completion nor a green recognizer
test alone establishes that the target reached the foreground.
