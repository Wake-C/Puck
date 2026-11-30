# Input reliability review

## Intent and result

Holding ordinary Space must permit repeated mapped application choices after
its configured delay. Trigger keys may overlap. A fresh hold has its own delay
and no shortcut cooldown. Ordinary typing keeps its protection, Command-Space
passes through, and a delayed launch cannot override later delivered input.

Three independent reviewers checked the public branch through
`eefc1648e245ba5a0bd81909174478b6718c3275` against base
`6d01329bba56c1489001273d1b1835894ee6fbe5`. The review retained one P2 root cause
with two bypass paths. It is fixed. No executed trace established a P0 or P1.
The earlier findings and unresolved field observation remain in
[ARENA_REVIEW.md](ARENA_REVIEW.md).

The review used Pstack Interrogate's isolated Arena fan-out and parent
verification. Each reviewer had the same intent and its own worktree. Only
executed failures survived, and findings with the same cause were merged.
The default Claude/Gemini seats were unavailable, so all three reviewers used
the available inherited model. This is independent review, not a cross-vendor
comparison. No reviewer dropped out.

## P2: bypassed delivery leaves a deferred activation current

The callback invalidated an old activation ticket only after normal gesture
classification. Its Secure Input and no-mapping early returns skipped that
invalidation. Input reached the recipient, then an old launch completion still
requested activation.

Reviewer 1 supplied the mapping-removal trace. Reviewers 2 and 3 independently
supplied the Secure Input mouse trace. The parent executed all three native
probes against the unchanged production callback in
[run 46524613025](https://github.com/Wake-C/Puck/actions/runs/46524613025/job/142222181220).
Probe source is preserved at
[`13258c7`](https://github.com/Wake-C/Puck/tree/13258c774acde0a09c1efcd61d3bb1addb9763d8/tests/interrogate).

The command was `make -k test-interrogate`. Its constituent compile commands
and complete output are in the job log. It exited nonzero with these failures:

```text
FAIL ordinary input after last mapping removal supersedes deferred launch: expected xX, got xX!
FAIL mouse input after last mapping removal supersedes deferred launch: expected m, got m!
FAIL mouse input during Secure Input cancels an outstanding activation: expected m, got m!
FAIL Secure Input mouse click cancels an outstanding request: expected m, got m!
```

`xX` is a passed ordinary key-down/up, `m` is a passed mouse-down, and `!` is an
explicit activation request. The required output has no activation after the
new input. The existing 29 native callback cases and 25 Arena cases passed in
that same run, which establishes why the additional traces were necessary.

### Native delivery and reachability

The callback tests substitute launch and foreground services. They prove an
unwanted activation call, not actual focus theft on the affected Mac. A
separate real Quartz probe uses a default session tap and consumes only its
own tagged mouse events. The first run enabled Secure Input in the same
process. The fixed-source run tightened that experiment to a separate child
process that owns and releases Secure Input.

`make test-secure-mouse-delivery` printed:

```text
OWNER READY secure_input=1
ENABLED separate_process=1 secure_input=1
OBSERVED phase=secure type=left_down secure_input=1 consumed=1
OBSERVED phase=secure type=left_up secure_input=1 consumed=1
OWNER CLEANUP DisableSecureEventInput=0 secure_input=0
PASSED real Quartz delivered a tagged mouse-down and mouse-up while another process owned Secure Input; both were consumed by the probe
```

This establishes the mouse-delivery premise. The Secure Input keyboard case
is retained as conditional callback robustness; it is not evidence that the
system delivers such keys to Puck.

An ordinary Delete click after a launch already cancels the request. The
mapping-removal trace instead exercises an update that completes after a
newer launch request. `Settings.Delete` persists the settings before applying
them through `sl_set`. The callback state is supported, but the review did not
delay a real settings write through the UI. That distinction is retained in
the scope of the finding.

### Fix and verification

`filterInput` now returns the passed event and explicit replay metadata.
The outer `handle` invalidates old intent before returning new input or
posting buffered Space. Every early return passes through that finalizer.
Consumed shortcut edges, neutral flags, unrelated releases, and a fresh
pending hold retain their existing behavior.

The [fixed-source run](https://github.com/Wake-C/Puck/actions/runs/46525377294/job/142224869380)
passed all original suites, the three independent callback probes, the
separate-process Secure Input delivery probe, Go tests, and application
compilation. Fixed production commit is
`c43d5839eaaab1f6f3a268502a0ca8ffb8900c82`.

That run also passed 11 real Quartz cases, 1,200 restarted holds, and 1,254
independent foreground-PID assertions in 467.203 seconds. The
[artifact](https://github.com/Wake-C/Puck/actions/runs/46525377294/artifacts/15428388953)
records clean Actions merge commit `d3fdd2886217512a363949aac64a74b2602bbc01`.
All five source hashes and every expected/actual PID pair were checked.
The artifact explicitly sets physical-keyboard and Tinycast acceptance false.

The unique callback regressions are retained in `tests/arena_input_test.m`
and run through `make test-native`. Duplicate probe entry points have been
removed. [CORRECT.md](CORRECT.md) records the structural prevention and the
history check that requires the old code to fail those same regressions.

## Dropped hypotheses

| Reviewer | Dropped hypotheses | Executed reason |
| --- | --- | --- |
| 1 | 12 recognizer cases | Timestamp zero, modifier ownership, exact guard boundaries, recovery, denied replay, overlap, and zero timing returned the required actions and input. |
| 2 | 6 groups across 17 cases | Fresh-press ownership, repeats, recovery, replay refusal, guard boundaries, and unused high key IDs matched the contract. AddressSanitizer and UndefinedBehaviorSanitizer found no error. |
| 3 | 6 groups across 12 cases | Modifier/repeat ownership, abandoned cleanup, replay refusal, unrelated releases, and historical HID-state behavior matched the contract. AddressSanitizer and UndefinedBehaviorSanitizer found no error. |

Leak detection was disabled for the sanitizer probes because the Linux runner
uses ptrace. Those probes allocate no heap memory. All reviewers also ran the
retained portable suites. The Secure Input keyboard-delivery hypothesis was
not promoted to an additional verified finding.

## Acceptance boundary

Formal verification in [tests/formal/README.md](tests/formal/README.md) checks
bounded decisions in production C. It does not establish Quartz delivery or
foreground activation. Native callback tests and actual Quartz experiments
remain separate evidence.

The affected Mac's unpublished `bfeffa7075d32edbfd010a8a1081b5254adc5c82`
source and installed binary were unavailable. This PR uses the public base.
The earlier uninstrumented `overlapping new hold 17` failure remains
unattributed. These fixes and passes do not identify that occurrence's cause.
Physical keys, real target applications, actual Tinycast open/close, and
sustained use on the affected Mac remain unverified.
