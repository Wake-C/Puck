# Puck input reliability: Arena review

## Intent

An ordinary Space hold enables repeated mapped application choices after its
configured delay. Trigger keys may overlap. Releasing Space ends the hold;
another hold may begin immediately and has only its own hold delay. Genuine
typing keeps its configured protection, and Command-Space remains available to
the system or Tinycast.

## Method and scope

This review used the public Pstack
[Interrogate](https://github.com/cursor/plugins/blob/837719080ab799afe01f1ed142f0feb64a6302bf/pstack/skills/interrogate/SKILL.md)
workflow, which calls Arena's isolated fan-out and verification phases. Three
fresh adversaries received the same brief and separate worktrees. Every retained
finding was rerun by the parent. Findings sharing a cause were merged. Arena's
cross-judge, pick, and graft phases were skipped as Interrogate specifies: every
distinct proven failure survives, rather than selecting one reviewer's list.
The user separately requested fixes for confirmed P0/P1/P2 findings.

The default Claude/Gemini seats were unavailable in this environment. The
`poteto-mode` fallback used three inherited-model agents. This is an independent
three-agent review, not a cross-vendor review. No candidate dropped out.

- Public comparison base: `6d01329bba56c1489001273d1b1835894ee6fbe5`.
- Reviewed source: `b5422f4119529dca47cb73e4005197290cb3a8b3`, tree
  `5644e1248b6a2b29423daf353339df59e7987bd4`.
- Fixed production source: `ff747ca63db51d18c35bef5fcb4f68d38742977a`, tree
  `7e3a28fa030d973dff0e10be1828a7d2664ba8ee`.
- Later changes described in the owner's unpublished local checkout were not
  available in this repository. This review does not cover that binary.

## Verified findings and disposition

The isolated review retained three distinct P2 findings. Native follow-up
verification established a fourth P2. All four have code fixes and retained
regressions. No P0 or P1 was established by the review's executed input traces.
An additional, unclassified integration failure remains open below; final
acceptance is not complete.

### P2: passed ordinary repeats can bypass typing protection

**Found by:** adversaries 1, 2, and 3. **Classification:** regression.

A key begins as a Command shortcut. Command is released while that key remains
held. Its plain repeat and release pass as text, but the recognizer did not record
them as typing. Space immediately afterward armed the launcher and swallowed
the following mapped letter. Continuing ordinary repeats after listener
recovery exposed the same ownership assumption.

The native reproducer printed:

```text
FAIL plain text repeats after Command release protect the next Space: expected xxXsbBS, got xxX!
```

Lowercase denotes a delivered down, uppercase a delivered up, and `!` an app
activation. The required output delivers the ordinary Space and B without
activating an app. The public base passed the modifier-repeat probe.

**Fix:** every plain down actually passed to the recipient, including a repeat,
establishes typing ownership. Shortcut-owned repeats are consumed before this
accounting. Orphan releases still cannot start or renew the guard.

### P2: listener recovery erases known recent typing protection

**Found by:** adversaries 1 and 2. **Classification:** persistent base defect.

Recovery cleared known ordinary typing history. A Space/letter sequence still
inside the configured typing interval could then launch an app. A second probe
used the supported 2,000 ms guard: X-up at 110 ms, recovery at 700 ms, Space at
710 ms, and the mapped letter at 910 ms. Both delivered downs incorrectly armed
and activated the launcher.

The native reproducer printed:

```text
FAIL timeout recovery preserves genuine typing protection: expected xXsbBS, got xX!
```

**Fix:** recovery abandons the shortcut phase and drains its owned edges while
preserving genuine typing timestamps and paired-release ownership. It neither
invents a new guard nor erases an existing one.

### P2: a deferred activation overrides later system input

**Found by:** adversaries 1 and 3; confirmed by the parent's macOS callback run.
**Classification:** native completion-policy defect in the reviewed source;
the public base was not executed for this exact trace.

A mapped launch is deferred. The user releases the chord, presses Command-Space,
and another application becomes frontmost. The old completion still explicitly
activated its target, taking focus away from that later interaction.

The native reproducer printed:

```text
FAIL later Command Space focus is not stolen by an outstanding launch: expected sS, got sS!
```

**Fix:** ordinary input, system shortcuts, mouse-down, and ordinary Space replay
invalidate unfinished activation intent. Consumed shortcut edges, unrelated
releases, and a new pending Space hold preserve valid requests. A buffered-Space
copy failure also counts as passed input. Completion activates only the current
ticket; application opening itself uses `activates = NO`.

Positive regressions preserve repeated switching, orphan-release handling,
normal shortcut cleanup, an old completion during a fresh hold, and an immediate
new mapped request after Command-Space. A short Space tap is covered because its
replay must invalidate intent even when the current event is Space-up.

### P2: a neutral modifier notification cancels an accepted Space hold

**Found by:** native follow-up investigation, with independent review by
adversary 3. **Classification:** native input interruption defect.

A real Quartz experiment held Space, posted a tagged `flagsChanged` event with
no active blocking modifiers, and pressed mapped B after the hold threshold.
The callback treated that notification as an interrupt, replayed Space and
became Idle. B then reached the old application as ordinary input.

The [failing native run](https://github.com/Wake-C/Puck/actions/runs/46462130603/job/142000913281)
executed the real listener and actual fixture applications. Its
[trace artifact](https://github.com/Wake-C/Puck/actions/runs/46462130603/artifacts/15399526553)
establishes the causal sequence:

| Trace record | Observed result |
| --- | --- |
| Space-down, records 56–57 | Swallowed; phase becomes Pending. |
| Neutral flags event, record 59 | Arrives 133.658754 ms later with no Shift/Control/Option/Command/Fn bits. |
| Replay, record 60 | Original Space-down is posted downstream; phase is Idle. |
| Fresh plain B, records 63–64 | Arrives 263.824118 ms after Space, exceeding the 200 ms threshold, but passes as ordinary input. |
| Recipient and foreground | FixtureA receives the extra Space/B downs; expected PID 5149 does not become frontmost, and PID 5143 remains frontmost. |

An independent artifact check verified trace continuity, the five recorded
source hashes against the actual fix parent, the modifier mask, event timing,
recipient edges and foreground result. This is a deterministic native
counterexample, not an attribution of the separate uninstrumented failure below.

**Fix:** pass only neutral `flagsChanged` events without mutating the existing
gesture or activation ticket. A blocking modifier still interrupts Pending;
mouse-down retains its interruption behavior. A neutral release never starts a
new hold from an earlier Command-Space press. The callback matrix explicitly
covers each of Shift, Control, Option, Command and Fn, nonblocking flag bits,
repeated neutral events, taps, continuous chords, delayed activations and fresh
holds after system shortcuts. The real test also observes neutral-event
passthrough at a separate downstream tap.

## Executed evidence

The [before-fix macOS run](https://github.com/Wake-C/Puck/actions/runs/46452063906/job/141964959213)
executed the production callback with substituted system services and reproduced
all three failures. Commit `e12b082a` adds the probes and CI configuration while
retaining the reviewed production source. Its exact command was:

```sh
cc -Wall -Wextra -Werror -Wno-unused-parameter tests/arena_input_test.m \
  -framework Cocoa -framework ApplicationServices -framework Carbon \
  -o build/arena-input-test
./build/arena-input-test
```

It exited 1 with `3 failures`. This is a callback-level proof; it is not a real
Tinycast interaction. The same job independently proved that the prior launch
implementation failed both out-of-order completion and stop-during-launch tests.

The fixed portable suites pass:

- Original recognizer regressions.
- 35 adversarial checks: 16,703 events and 4,339 expected activations.
- 48 deterministic seeds: 7,680 user scripts, 386,173 events, 100,822 expected
  launches, and 28,934 ordinary downstream edges.
- Three retained Arena typing traces in `tests/gesture_review_test.c`.
- Independent targeted validation of seven typing boundaries, including orphan
  Up, consumed repeats, expired history after recovery, and genuine release
  ownership: 58 events, zero failures.

The generated script duration is 7.8 **simulated** hours, not a wall-clock soak.

The complete
[verification run](https://github.com/Wake-C/Puck/actions/runs/46463186401)
passed for fixed production commit `ff747ca6`:

| Check | Executed result |
| --- | --- |
| `make test-native` | 29 native callback/focus checks, all 25 Arena callback cases, and application-panel tests passed. System services are explicitly substituted in these tests. |
| `go test ./...` | Passed on macOS. |
| `go build -trimpath -o build/Puck .` | Full application compilation passed without installation. |
| Real Quartz harness | 11 cases and 1,254 independent foreground-PID assertions passed on macOS 15.7.9; 478.62 seconds of elapsed time. |

The Quartz run includes 1,200 immediately restarted holds with varying previous-key
release order, 20 rapid B/G bursts checked for stable final focus, one-hold B/G/B,
same-key reholds, ordinary input/replay, no leaked shortcut edges, Command-Space
passthrough, a pending hold across a neutral modifier notification, and an
immediate new hold after Command-Space. A separate preflight
verifies injection and recipient readiness before Puck starts.

The [result artifact](https://github.com/Wake-C/Puck/actions/runs/46463186401/artifacts/15401105403)
records Actions merge commit `cccf8948868cab84870b398a4d294b9ce0eb29eb`, a clean
checkout, and hashes for all five production/harness source files. Those hashes
were checked against the fixed source. Every recorded expected/actual PID pair
matched. The result explicitly records `physical_keyboard_tested: false` and
`tinycast_end_to_end_tested: false`.

## Excluded hypotheses

| Adversary | Excluded hypotheses | Reason |
| --- | --- | --- |
| 1 | 6 | Overlap/rearm, orphan release, and normal Command-Space traces passed; missing Space-up and contrary asynchronous-focus behavior lacked evidence; source-tree identity matched. |
| 2 | 3 discarded; 1 pending Secure Input hypothesis | No failing trace survived for overlap, historical HID state, or unrelated release ordering. The Secure Input hypothesis lacked evidence of that event delivery on macOS. The separately suggested late-Command-Space case is included in finding 3 after the parent's native run. |
| 3 | 5 | Overlap, repeated mapped choices, fresh hold delay, and Command-Space release tests passed. Repeating ordinary spaces during an uncommitted hold was outside the established contract. |

The Secure Input hypothesis is not counted as a verified defect or a successful
test. No mitigation is justified by a substituted service's hypothetical
delivery alone.

## Open integration observation

An [uninstrumented repeat](https://github.com/Wake-C/Puck/actions/runs/46455696175)
on the same production/harness hashes as the initial passing run failed at
`overlapping new hold 17`. The old fixture received tagged Space/B downs. It had
no callback trace, so the triggering event sequence and received hold timing
cannot be recovered from that artifact.

A subsequent trace-enabled run passed, followed by a
[1,200-hold run](https://github.com/Wake-C/Puck/actions/runs/46459038412)
with 1,252 matching foreground assertions over 450.78 seconds. Those passes do
not identify the cause of the earlier failure. The deterministic neutral-flags
experiment above establishes a separate matching failure path, but does not
prove that this notification occurred during overlap 17. Timestamp assignment,
delivery interruption and that notification remain unconfirmed explanations
for the uninstrumented occurrence. No production timing threshold was relaxed,
and no failure was reclassified as a pass or dismissed as flaky.

## Acceptance boundary

This branch supplies code fixes, portable regression tests, native callback
tests, and a real Quartz integration harness. The harness independently checks
actual recipient input and foreground PIDs; it always identifies its input as
synthetic and reports permission or desktop blockers separately from success.

The affected Mac, physical keyboard, actual destination applications, installed
candidate binary, Tinycast open/close, and sustained field use remain a separate
acceptance gate. No application installation, login-item change, release, or
claim that the owner's intermittent field issue is fully resolved follows from
these tests. See [native acceptance](tests/macos/README.md).
