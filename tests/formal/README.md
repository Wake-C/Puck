# Space gesture verification

The verification calls production `stepWithTyping` and `resetGesture` from
`gesture.h`. CBMC 6.11.0 explores symbolic inputs and checks returned `Action`
values. `notePassedInput` and `noteTyping` run through those production calls.
The checks cover the recognizer's decisions to activate, buffer, replay,
consume, or pass an event.

## Commands

The complete command verifies the production properties, reachability goals,
mutation counterexamples, and the original source after the mutations.
On Linux x86_64, it downloads the pinned official CBMC package into `build/tools`
if needed and verifies its SHA-256 before extraction. It changes no system tools.

```sh
make verify-gesture
```

To select an existing CBMC executable, use:

```sh
CBMC=/path/to/cbmc make verify-gesture
```

The pinned Linux package is the official Ubuntu 22.04 CBMC 6.11.0 release,
SHA-256 `de9fa1cc4cf51c493e708a1c7608b192ad4956717b684d9c4501e22fd22d88a0`.
See the [official release](https://github.com/diffblue/cbmc/releases/tag/cbmc-6.11.0)
and [CBMC documentation](https://www.cprover.org/cbmc/).

`CBMC` or `--cbmc` selects the executable. The runner rejects versions other
than 6.11.0. `--case` selects one named scenario for diagnosis. JSON results,
full counterexamples, source hashes, and commands are in `build/formal/`.
`build/formal/summary.json` records the results of the last invocation.
Full acceptance requires exit status zero, `status: PASSED`, and
`complete_suite: true`. A diagnostic `--case` run cannot produce full acceptance.

## Coverage

| Scenario | Behavioral assertions | Contract checked |
| --- | ---: | --- |
| `continuous` | 7 | Three holds, each with three fresh mapped presses, permit immediate selection. Trigger and Space repeats and releases cannot leak or activate. |
| `fresh_hold_threshold` | 2 | A new Space hold has its own delay, including after a lost release or reset. An early trigger remains ordinary input. The exact boundary permits activation. |
| `released_layer` | 1 | After Space is released, a fresh mapped press becomes ordinary input. |
| `ordinary_typing` | 6 | Ordinary downs, repeats, and owned releases pass through. Typing protection survives modifier changes and reset, ends at its exact boundary, and protects the whole passed Space hold. |
| `system_shortcuts` | 5 | Modified presses and their releases pass through without a typing cooldown. A later ordinary repeat starts typing protection. |
| `orphan_releases` | 4 | Unowned releases pass through without starting typing protection or settling an accepted Space hold. |
| `recovery` | 6 | Reset drains abandoned trigger and Space edges, creates no cooldown, and permits fresh holds and triggers. |
| `replay_policy` | 6 | Approved replay returns ordinary Space and starts typing protection. Refused replay drains owned edges, preserves unrelated system input, and permits a new hold. |
| `arbitrary_inputs` | 2 | Across eight arbitrary events, only a fresh mapped unmodified trigger can activate, and only a fresh unmodified Space can be buffered. |

All proof runs enable array bounds, pointer, division, signed overflow,
unsigned overflow, and unwinding checks. The global unwind bound is nine.
The largest explicit loop has eight iterations. Unwinding assertions make an
insufficient bound a failure.

The driver uses no assertions on `Gesture.phase`, ownership bitsets, or typing
timestamps. Initial state comes from `Gesture g = {0}`. Later state comes from
the production functions.

## Input bounds and assumptions

The structured scenarios use all 127 non-Space virtual key IDs. The system
shortcut scenario also permits Space. Each timing parameter and chosen delay
is any integer from zero through 2,000,000,000 nanoseconds. The timing
parameters remain fixed within a scenario.

`continuous` checks all combinations of optional repeat delivery, trigger
release delivery, Space release delivery, and reset at the stated bounds.
Fresh presses may reuse the same key. Ownership cleanup can have changed
mapping, modifier, and typing-eligibility inputs. The scenarios do not insert
a cooldown after a shortcut.

Structured timestamps begin at 10,000,000,000 nanoseconds and never decrease.
The `arbitrary_inputs` scenario instead permits every `uint64_t` timestamp,
including backward values, zero, and `UINT64_MAX`. It permits every
`uint16_t` key ID and every boolean input. Its edge is `Down`, `Up`, or
`Interrupt`. A reset may precede each event.

The `physical` callback returns an arbitrary boolean if called. Replay approval
is an input supplied by the driver. The replay scenario checks both outcomes.
Its settling event is Space-up, an unmapped modified down that is not typing,
or an interrupt.
Each function call completes before the next call starts. `Gesture` and
`GestureTiming` pointers refer to valid objects.

A delivered non-repeat down denotes a new physical press. Omitted releases
represent an undelivered up. The verification does not establish whether the
native event stream satisfies that interpretation.

## Reachability and mutation evidence

The source reference is commit `c43d5839eaaab1f6f3a268502a0ca8ffb8900c82`.
The checked `gesture.h` SHA-256 is
`69b2807abe1f5c9db75ef47085289441fae084ba302747b967e7b60ec9370ce5`.

The full acceptance run verifies nine scenarios and reaches all 27 explicit
coverage goals. These goals include final loop iterations, repeated and
different keys, both ownership words, reset and lost-release paths, exact
timing endpoints, replay approval and refusal, and extreme timestamps.
`--drop-unused-functions` prevents unrelated entry functions from adding
vacuous success reports.

All 34 mutations in `mutations.py` produce the expected counterexamples.
Every one of the 39 behavioral assertions fails on at least one mutation.
The runner requires complete mutation evidence and successful checks of all
nine scenarios against the unchanged production header. These counts describe assertions
and reachability goals, not the number of input sequences explored.

Representative counterexamples describe the user harm directly.

| Mutation | Counterexample |
| --- | --- |
| `rehold-cooldown` | A mapped trigger remains owned from the preceding hold. A fresh Space down returns `Pass` instead of starting a new hold. |
| `same-key-lock` | A fresh down reuses a trigger whose previous up was lost. The press returns `Consume` instead of `Activate`. |
| `space-release-keeps-layer` | Space is released after activation. A later mapped down returns `Activate` instead of ordinary input. |
| `arm-protected-space` | Typing protection passes Space through. A later mapped press during that Space hold activates anyway. |
| `orphan-up-types` | Three releases arrive without ordinary downs. The following Space down returns `Pass` because the releases manufactured typing protection. |
| `recover-erase-typing` | An ordinary key release enables typing protection. Reset clears that protection, so an immediate Space down returns `HoldSpace`. |
| `reset-drops-owned-trigger` | Reset abandons a shortcut. Its trigger repeat and release return `Pass` instead of `Consume`. |
| `always-replay` | Replay approval is false. Settling the buffered hold still returns `ReplayThenPass` and incorrectly starts typing protection. |

Mutation anchors are exact source snippets. An anchor mismatch stops the run
and requires review against `gesture.h`. A failed compilation, a missing
verifier, an unreachable coverage goal, or an unexpected verifier status is
a failure.

## Boundaries

This is a bounded check of production C decisions. It does not establish
native Quartz delivery, buffered event copies, replay focus validity,
application launch or foreground behavior, physical keyboard behavior,
Secure Input handling, listener scheduling, or races between native callers.
It does not check timing preference changes during a trace or unbounded
event sequences. A passed `Activate` assertion establishes a recognizer
request, not a successful foreground switch.

Native callback behavior and real foreground changes remain covered by the
separate macOS acceptance work in `tests/macos/README.md`.
