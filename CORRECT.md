# Repeated input mistakes and enforcement

Puck's input checks retain two repeated mistake classes. Historical checks use
the same tests against current source and actual pre-fix source. The checks
require both a passing current run and the named historical behavior failures.
A compiler error, crash, missing SDK, or absent commit cannot count as proof.

## Deferred activation survives later intent

The failure repeated across independent changes.

| Source | Counterexample | Correction |
| --- | --- | --- |
| `ee9f19b9204a3f4efbfb15865f3e39ac7beb8e16` | An old completion activates after a newer completion or after listener stop. | `b5422f4119529dca47cb73e4005197290cb3a8b3` adds current-request tickets and opens applications without automatic activation. |
| `b5422f4119529dca47cb73e4005197290cb3a8b3` | Later Command-Space, ordinary input, or replay does not cancel the ticket. | `fa783a2594cb687a60e8257cbcd2f67e6a14092c` cancels on those delivered events. |
| `ff747ca63db51d18c35bef5fcb4f68d38742977a`, retained by `eefc1648e245ba5a0bd81909174478b6718c3275` | No-mapping and Secure Input early returns bypass cancellation. A deferred completion adds an unwanted activation after passed input. | The outer `handle` finalizes every event returned by `filterInput` and every requested Space replay. |

The [macOS counterexample run](https://github.com/Wake-C/Puck/actions/runs/46524613025)
recorded `xX!` instead of `xX` after mapping removal and `m!` instead of `m`
after mapping removal or a Secure Input mouse event. Its ordinary callback
suites passed before those additional probes ran.

Architecture enforces cancellation at the delivery boundary. The inner filter
returns the actual event and explicit replay metadata. The outer callback
invalidates the old ticket before passing or replaying new input. A helper that
each branch must remember would preserve the original omission risk. A ticket
type alone cannot require all callback returns to cancel it.

`tests/arena_input_test.m` retains the bypass traces with positive controls for
shortcut cleanup, timeout recovery, and fresh holds across mapping replacement.
`make test-native` runs them with the earlier callback regressions. Every case
restores its normal B/G mappings before the event sequence starts.

## Delivered typing is lost from protection history

Two independent paths in `b5422f4119529dca47cb73e4005197290cb3a8b3` discard
ordinary input that has already reached the recipient.

| Path | Required output | Historical output |
| --- | --- | --- |
| A plain repeat after Command release | `x+xXsbBS` | `x+xX!` |
| Recovery after genuine typing | `xXsbBS` | `xX!` |
| Ordinary repeats after recovery | `xxXsbBS` | `xxX!` |

`fa783a2594cb687a60e8257cbcd2f67e6a14092c` makes delivered plain downs,
including repeats, establish typing ownership. Recovery clears shortcut state
and preserves genuine typing history. `notePassedInput` owns normal accounting;
`resetGesture` owns continuity recovery.

Behavior checks enforce these temporal rules. A C type cannot prove which event
the recipient received or whether a later hold falls inside its configured
guard. A source-pattern lint would constrain branch spelling without proving
the delivered output. The retained traces check output and activation directly.

## Reproduce the checks

Run `python3 tests/correct_history.py` for portable proof. Run the same command
with `--native` on macOS for callback proof. Both CI jobs run these commands with
full Git history. Compiler commands and failure labels appear in the job log;
complete output is retained under `build/correct-history/`.

Each native historical counterexample runs in its own process with
`PUCK_TEST_CASE` set to the exact retained case name. The runner requires one
executed case, one expected behavioral failure, and exit status one. This
prevents another defect in the old implementation from aborting the suite
before the named check completes. Current-source runs always execute the full
suite. An unmatched case name exits two and cannot count as a successful proof.

Native callback tests substitute system services. The Secure Input key case is
conditional robustness if such a key is delivered. Only the separate real
Quartz mouse probe establishes delivery during Secure Input. These checks do
not establish affected-Mac, physical-keyboard, or real Tinycast acceptance.
