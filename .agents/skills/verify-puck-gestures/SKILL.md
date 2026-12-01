---
name: verify-puck-gestures
description: Verify Puck's Space-hold recognition, typing protection, key ownership, and recovery directly against gesture.h with CBMC. Use when changing gesture.h, its timing or replay contract, the input_darwin.m adapter, or tests/formal. Distinguish bounded recognizer proof from native Quartz and foreground acceptance.
---

# Verify Puck gestures

## Contract and covered code

Read `INPUT_CONTRACT.md` and `tests/formal/README.md` from the repository root.
The property is that a valid held Space can request each mapped application,
while shortcut cleanup cannot create a cooldown or become text. Genuine typing
keeps its configured protection. A violation loses a requested app switch,
steals ordinary input, or inserts a shortcut key into an application.

The verification includes the production `gesture.h`. It does not copy the
recognizer into a second implementation. `tests/formal/gesture_contract.c`
defines inputs and assertions. `tests/formal/verify.py` runs CBMC and checks its
result. `tests/formal/mutations.py` temporarily breaks production-header copies
to prove the assertions can detect a defect.

Last confirmed covered source commit:
`c43d5839eaaab1f6f3a268502a0ca8ffb8900c82`.

| Covered production functions | Verification entry points |
| --- | --- |
| `stepWithTyping` | `continuous`, `fresh_hold_threshold`, `released_layer`, `system_shortcuts`, `orphan_releases`, `replay_policy`, `arbitrary_inputs` |
| `noteTyping`, `notePassedInput` | `ordinary_typing`, `system_shortcuts`, `orphan_releases`, `replay_policy` |
| `resetGesture` | `continuous`, `ordinary_typing`, `recovery`, `arbitrary_inputs` |

The native adapter is outside the formal proof. If `input_darwin.m` changes,
review how it derives `plain`, `mapped`, and `typingEligible`, handles replay,
and supplies timestamps. Run the native checks as well.

## Run the check

1. Compare the covered source with the sync commit above. Review changes to
   event ownership, timing, and callback assumptions before trusting a pass.
2. From the repository root, run `make verify-gesture`.
   The command uses CBMC 6.11.0. On Linux x86_64 it can download the pinned,
   checksum-verified package into `build/tools`. On another platform, provide
   CBMC 6.11.0 with `CBMC=/path/to/cbmc make verify-gesture`.
3. Require successful production proofs, reachable branch witnesses, detected
   mutations, and successful proofs after the temporary mutations are removed.
   Inspect `build/formal/summary.json` and the referenced raw JSON logs. Require
   `status: PASSED`, `complete_suite: true`, and command exit status zero.
4. Run `make test-gesture` for the retained user traces. On macOS, run
   `make test-native`. For a change to native delivery or activation, also run
   `make test-secure-mouse-delivery` and `make test-e2e` on an authorized desktop.

To inspect one proof, run
`python3 tests/formal/verify.py --case continuous --mutations` with the same
CBMC executable. A partial run does not replace `make verify-gesture`.

## Interpret a failure

Read the failing assertion and its CBMC counterexample in the JSON log. Explain
it as the input sequence, the action production C returned, and the action the
contract requires. Keep event timestamps in nanoseconds. Use a small ordinary
C reproducer when the symbolic trace needs clarification.

A contract assertion failure is a candidate product bug. A missing mutation
anchor, unreachable coverage goal, tool error, timeout, or unwinding assertion
requires repair of the verification or its stated bound. None is a pass. Do
not remove an input order, disable unwinding assertions, or weaken a property
just to make the check pass. Reconcile a disputed property with the user-visible
contract before changing it.

The continuous scenario bounds three Space holds with three choices each. The
arbitrary-input safety scenario bounds eight events. Timing configurations span
0 through 2,000,000,000 ns. Read the source and README for the exact generated
sequences, clocks, and replay assumptions. A pass is limited to those scopes.
It does not prove indefinite use, native event delivery, focus, physical key
state, actual Tinycast behavior, or the affected Mac's installed binary.

## Maintain the verification

Keep every source change that intentionally alters the contract paired with an
updated assertion and a real production-code mutation that makes it fail.
Preserve the positive and negative cases for the new behavior. Rerun the full
command, then remove the temporary change and rerun against the restored code.

Move the sync commit forward only after confirming that the scenarios still
describe the covered functions at the new commit and the full command passes.
Record the new source commit and evidence in the PR. A compile-only check does
not advance this record. Use Pstack `/maintain-formal-verification-skill` when
covered code changed without checking that correspondence.
