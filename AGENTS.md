# Puck repository context

Puck is a macOS Space-hold application switcher. Read [INPUT_CONTRACT.md](INPUT_CONTRACT.md)
before changing input behavior. [ARENA_REVIEW.md](ARENA_REVIEW.md) records proven
failures and the limits of the native evidence. [CORRECT.md](CORRECT.md) pairs
repeated mistake classes with their enforcement and historical counterexamples.

## Code map

| File | Responsibility |
| --- | --- |
| `gesture.h` | Event-time recognition, swallowed-key ownership, and typing protection. |
| `input_darwin.m` | Quartz delivery, buffered Space ownership, and asynchronous application activation. Mutable state belongs to the main run loop. |
| `activation.go` | Settings activation, permission requests, and cancellation of pending enable requests. |
| `tests/macos/` | Real Quartz delivery and independent foreground-PID checks with synthetic input. |

## Rules and enforcement

| Rule | Enforcement |
| --- | --- |
| Every delivered ordinary Down counts as typing, including a repeat after Command release. Recovery preserves known typing history. | `notePassedInput`, `resetGesture`, and `make test-gesture` run the retained repeat and recovery counterexamples. |
| Swallowed trigger cleanup cannot block a fresh Space hold or become ordinary typing. | Per-key ownership in `gesture.h`; `make test-gesture` checks overlapping holds, fresh downs, orphan releases, and lost ups. |
| A completion activates only the latest request. Later delivered input and ordinary Space replay supersede it. | The outer callback finalizes actual delivery; activation tickets reject stale completions. `make test-native` checks ordinary input, system shortcuts, replay, no mappings, Secure Input, and preserved shortcut cleanup. |

Changes to `gesture.h` or its event contract also use the project-local
`verify-puck-gestures` skill. Its coverage record and sync commit identify when
the bounded model last matched production C. See `tests/formal/README.md`.

## Commands and evidence

| Command | Evidence |
| --- | --- |
| `make test-gesture` | Portable recognizer behavior. |
| `make verify-gesture` | Bounded production C proof, reachable goals, mutation witnesses, and restored-source checks with CBMC 6.11.0. |
| `make test-native` | All callback regressions and application-panel tests on macOS. System services are substituted. |
| `make test` | Recognizer, native boundary, and Go tests on macOS. |
| `python3 tests/correct_history.py` | Current portable behavior passes; real pre-fix source fails the named repeat and recovery traces. |
| `python3 tests/correct_history.py --native` | The same proof for native activation and bypass traces on macOS. |
| `make test-secure-mouse-delivery` | Real Quartz mouse delivery during another process's Secure Input session. |
| `make test-e2e` | Synthetic Quartz delivery and actual foreground checks on an authorized macOS desktop. |

History proofs require the named commits in local Git history. Both CI jobs
fetch full history and run the same proof commands.

Callback tests substitute system services. Simulated event time is not elapsed
soak time. A Quartz pass does not establish physical keyboard, real Tinycast, or
affected-Mac acceptance. Report `BLOCKED` separately from `PASSED`; preserve the
candidate commit, source hashes, and result files for native claims.
