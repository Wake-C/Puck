# Native macOS input acceptance

This harness compiles the production `input_darwin.m` directly. It installs the
real Quartz event tap, injects tagged keyboard events upstream of that tap, and
checks the actual foreground process independently through `NSWorkspace`.
Two disposable fixture applications receive ordinary input. The harness does not
substitute Quartz, the workspace, the launch implementation, or the gesture state.

## Build and run

```sh
tests/macos/run.sh --build-only
tests/macos/run.sh --run
```

The build requires macOS and Xcode command-line tools. The run requires an
unlocked interactive desktop and existing Accessibility/event-post permissions
for the harness or its responsible launching application. It refuses to run when
Puck or SpaceLauncher is already running. It never changes permission databases,
login items, application settings, user mappings, or the installed Puck bundle.

The test creates ad hoc signed fixture bundles under `build/macos-e2e/`. It opens
and terminates only its own fixture instances. All typed characters go to those
fixtures. Before each injected key, it verifies that a fixture still owns focus;
an external focus change fails the run before the next key is sent. Fixture logs
contain only test-tagged key edges, never text or untagged user keys.

Exit status is part of the acceptance contract:

| Status | Meaning |
| --- | --- |
| `0` | All native synthetic-input cases passed |
| `1` | The listener, receiver, or foreground assertions failed |
| `2` | Invocation/build error |
| `77` | The required macOS desktop or permissions are unavailable; **not a pass** |

The structured result is `build/macos-e2e/result.json`. Upload it with the fixture
`.events` files in CI even when the run fails. A build-only job provides compilation
evidence, not native input acceptance.

## Behaviors exercised

- A single Space reaches the real receiver exactly once.
- An early ordinary key receives its buffered Space before that key.
- One Space hold can launch B, G, then B across overlapping trigger presses,
  repeats, and a pause.
- 120 immediately restarted holds verify the actual target PID, including the
  previous trigger remaining held into the next hold or through its activation.
- The same trigger can activate again after a fresh Space hold.
- Twenty short B/G bursts verify that the final target keeps focus after earlier
  asynchronous activations settle.
- Shortcut down/up edges do not leak into either receiver.
- Command-Space passes the real Puck tap. A downstream sink consumes only the
  harness's tagged Command-Space events so the test does not open another launcher
  or replace an existing global hotkey registration.

## Evidence limits

Synthetic Quartz input does not reproduce physical keyboard firmware, every
event-tap ordering interaction, Secure Input transitions, wake/unlock, long-term
process survival, or every application activation policy. The Command-Space test
does not operate Tinycast. The JSON therefore always records
`physical_keyboard_tested: false` and `tinycast_end_to_end_tested: false`.

A release claiming the reported intermittent problem is resolved additionally
requires the affected Mac, the exact candidate binary/commit, physical continuous
and immediately restarted holds, real destination applications, ordinary typing,
and Tinycast's actual Command-Space open/close behavior. The source checkout must
also be reconciled with any newer unpushed local Puck changes before installation.
