package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var errShortcutTap = errors.New("event tap failed")

func writeShortcutTestFile(t *testing.T, path string, data []byte) {
	t.Helper()
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
}

func readStoredShortcutPreference(t *testing.T, s *Settings) (bool, bool) {
	t.Helper()
	data, err := os.ReadFile(s.shortcutsPath())
	if os.IsNotExist(err) {
		return false, false
	}
	if err != nil {
		t.Fatal(err)
	}
	var preference shortcutPreference
	if err := json.Unmarshal(data, &preference); err != nil {
		t.Fatal(err)
	}
	return preference.Enabled, true
}

func reopenShortcutSettings(t *testing.T, path string, f activationSystem) *Settings {
	t.Helper()
	s := &Settings{path: path, system: f}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	if err := s.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	return s
}

func seedShortcutPreferenceOn(t *testing.T, path string) {
	t.Helper()
	s := &Settings{path: path}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	f := &activationTestSystem{isTrusted: true}
	s.system = f
	state, err := s.Enable(true)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if !s.shortcutsEnabled {
		t.Fatal("successful enable was not stored")
	}
}

// blockShortcutDirectory replaces dir with a regular file so persistJSON cannot create
// its temporary file. It returns a function that puts the original directory
// back.
func blockShortcutDirectory(t *testing.T, dir string) func() {
	t.Helper()
	backup := dir + ".backup"
	if err := os.Rename(dir, backup); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(dir, []byte("not a directory"), 0600); err != nil {
		t.Fatal(err)
	}
	return func() {
		if err := os.Remove(dir); err != nil {
			t.Fatal(err)
		}
		if err := os.Rename(backup, dir); err != nil {
			t.Fatal(err)
		}
	}
}

func TestShortcutPreferenceOffOnOffAcrossRestarts(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	mappings := []byte(`[{"key":"B","path":"/System/Applications/Calculator.app"}]`)
	timing := []byte(`{"holdMs":135,"guardMs":25}`)
	writeShortcutTestFile(t, path, mappings)
	writeShortcutTestFile(t, (&Settings{path: path}).timingPath(), timing)

	first := &Settings{path: path}
	if err := first.load(); err != nil {
		t.Fatal(err)
	}
	if first.shortcutsEnabled {
		t.Fatal("shortcuts were stored on by default")
	}
	f := &activationTestSystem{isTrusted: true}
	first.system = f
	if state := first.State(); state.Enabled {
		t.Fatalf("first run reported live shortcuts: %+v", state)
	}
	if err := first.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	if f.starts != 0 {
		t.Fatalf("off preference started the listener %d times", f.starts)
	}
	state, err := first.Enable(true)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if !first.shortcutsEnabled {
		t.Fatal("successful enable was not stored")
	}
	if on, exists := readStoredShortcutPreference(t, first); !exists || !on {
		t.Fatalf("stored preference = %v (exists %v), want on", on, exists)
	}

	secondSystem := &activationTestSystem{isTrusted: true}
	second := reopenShortcutSettings(t, path, secondSystem)
	if !second.shortcutsEnabled {
		t.Fatal("restart did not load the stored on preference")
	}
	state = second.State()
	expectActivation(t, state, "active", true)
	if secondSystem.starts != 1 || secondSystem.prompts != 0 || secondSystem.opens != 0 || secondSystem.stops != 0 {
		t.Fatalf("restore did too much: %+v", secondSystem)
	}

	state, err = second.Enable(false)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "off", false)
	if second.shortcutsEnabled {
		t.Fatal("explicit disable was not stored")
	}
	if on, exists := readStoredShortcutPreference(t, second); !exists || on {
		t.Fatalf("stored preference = %v (exists %v), want off", on, exists)
	}

	thirdSystem := &activationTestSystem{isTrusted: true}
	third := reopenShortcutSettings(t, path, thirdSystem)
	if third.shortcutsEnabled {
		t.Fatal("restart loaded a preference that was explicitly disabled")
	}
	if state = third.State(); state.Enabled || thirdSystem.starts != 0 {
		t.Fatalf("disabled preference started shortcuts: state=%+v system=%+v", state, thirdSystem)
	}

	for file, want := range map[string][]byte{path: mappings, third.timingPath(): timing} {
		got, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if string(got) != string(want) {
			t.Fatalf("%s changed: %q", file, got)
		}
	}
}

func TestHidingWindowKeepsSavedOnRestore(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	seedShortcutPreferenceOn(t, path)

	conflictSystem := &activationTestSystem{isTrusted: true, hasConflict: true}
	s := &Settings{path: path, system: conflictSystem}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	if err := s.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	expectActivation(t, s.State(), "conflict", false)

	s.cancelPending(s.intentGeneration.Add(1))
	state := s.State()
	expectActivation(t, state, "conflict", false)
	if !s.shortcutsEnabled {
		t.Fatal("hiding the window erased the saved preference")
	}

	conflictSystem.hasConflict = false
	state, err := s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if conflictSystem.starts != 1 {
		t.Fatalf("saved restore did not resume after conflict cleared: %+v", conflictSystem)
	}

	unsavedSystem := &activationTestSystem{}
	unsaved := newActivationSettings(t, unsavedSystem)
	if _, err := unsaved.Enable(true); err != nil {
		t.Fatal(err)
	}
	expectActivation(t, unsaved.State(), "waiting", false)
	unsaved.cancelPending(unsaved.intentGeneration.Add(1))
	expectActivation(t, unsaved.State(), "off", false)
	unsavedSystem.isTrusted = true
	if state, err = unsaved.ResumeEnable(); err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "off", false)
	if unsavedSystem.starts != 0 {
		t.Fatal("hiding an unsaved enable left it pending")
	}
}

func TestUnreadableShortcutPreferenceFailsClosed(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	s := &Settings{path: path}
	if err := os.MkdirAll(filepath.Dir(s.shortcutsPath()), 0700); err != nil {
		t.Fatal(err)
	}
	writeShortcutTestFile(t, s.shortcutsPath(), []byte("{not json"))

	if err := s.load(); err == nil {
		t.Fatal("corrupt preference loaded without an error")
	}
	if s.shortcutsEnabled {
		t.Fatal("corrupt preference was treated as on")
	}
	f := &activationTestSystem{isTrusted: true}
	s.system = f
	if err := s.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	if f.starts != 0 {
		t.Fatal("corrupt preference started shortcuts")
	}

	writeShortcutTestFile(t, s.shortcutsPath(), []byte(`{"enabled":true}`))
	fixedSystem := &activationTestSystem{isTrusted: true}
	fixed := reopenShortcutSettings(t, path, fixedSystem)
	if !fixed.shortcutsEnabled || fixedSystem.starts != 1 {
		t.Fatalf("repaired preference was not restored: %+v", fixedSystem)
	}
	expectActivation(t, fixed.State(), "active", true)
}

func TestFailedActivationDoesNotBecomeStoredPreference(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	s := &Settings{path: path}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	f := &activationTestSystem{isTrusted: true, startError: errShortcutTap}
	s.system = f
	state, err := s.Enable(true)
	if err == nil || err.Error() != errShortcutTap.Error() {
		t.Fatalf("error = %v", err)
	}
	expectActivation(t, state, "failed", false)
	if s.shortcutsEnabled {
		t.Fatal("failed activation was stored as on")
	}
	if on, exists := readStoredShortcutPreference(t, s); exists {
		t.Fatalf("failed activation wrote a preference: on=%v", on)
	}

	freshSystem := &activationTestSystem{isTrusted: true}
	fresh := reopenShortcutSettings(t, path, freshSystem)
	if fresh.shortcutsEnabled || freshSystem.starts != 0 {
		t.Fatalf("failed activation became an auto-enable: %+v", freshSystem)
	}
	expectActivation(t, fresh.State(), "off", false)
}

func TestRestoreStartFailureKeepsSavedIntent(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	seedShortcutPreferenceOn(t, path)

	failing := &activationTestSystem{isTrusted: true, startError: errShortcutTap}
	s := &Settings{path: path, system: failing}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	err := s.restoreShortcuts()
	if err == nil || err.Error() != errShortcutTap.Error() {
		t.Fatalf("error = %v", err)
	}
	state := s.State()
	expectActivation(t, state, "failed", false)
	if !s.shortcutsEnabled {
		t.Fatal("restore failure erased the stored preference")
	}
	if on, exists := readStoredShortcutPreference(t, s); !exists || !on {
		t.Fatalf("stored preference = %v (exists %v), want on", on, exists)
	}

	recoveredSystem := &activationTestSystem{isTrusted: true}
	recovered := reopenShortcutSettings(t, path, recoveredSystem)
	if !recovered.shortcutsEnabled || recoveredSystem.starts != 1 {
		t.Fatalf("saved intent was not retried after a failed restore: %+v", recoveredSystem)
	}
	expectActivation(t, recovered.State(), "active", true)
}

func TestPermissionGrantStoresUserEnable(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	s := &Settings{path: path}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	f := &activationTestSystem{}
	s.system = f
	state, err := s.Enable(true)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "waiting", false)
	if s.shortcutsEnabled {
		t.Fatal("pending permission flow was stored before the listener started")
	}
	f.isTrusted = true
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if !s.shortcutsEnabled {
		t.Fatal("enable after permission grant was not stored")
	}
	if on, exists := readStoredShortcutPreference(t, s); !exists || !on {
		t.Fatalf("stored preference = %v (exists %v), want on", on, exists)
	}

	freshSystem := &activationTestSystem{isTrusted: true}
	fresh := reopenShortcutSettings(t, path, freshSystem)
	if !fresh.shortcutsEnabled || freshSystem.starts != 1 {
		t.Fatalf("granted enable did not survive restart: %+v", freshSystem)
	}
	expectActivation(t, fresh.State(), "active", true)
}

func TestCanceledActivationDoesNotBecomeStoredPreference(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	s := &Settings{path: path}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	f := &activationTestSystem{}
	s.system = f
	if state, err := s.Enable(true); err != nil {
		t.Fatal(err)
	} else {
		expectActivation(t, state, "waiting", false)
	}
	state, err := s.Enable(false)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "off", false)
	if s.shortcutsEnabled {
		t.Fatal("canceled activation was stored as on")
	}
	if on, exists := readStoredShortcutPreference(t, s); !exists || on {
		t.Fatalf("stored preference = %v (exists %v), want off", on, exists)
	}

	freshSystem := &activationTestSystem{isTrusted: true}
	fresh := reopenShortcutSettings(t, path, freshSystem)
	if fresh.shortcutsEnabled || freshSystem.starts != 0 {
		t.Fatalf("canceled activation became an auto-enable: %+v", freshSystem)
	}
}

func TestBlockedRestorePreservesStoredPreference(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mappings.json")
	mappings := []byte(`[{"key":"E","path":"/System/Applications/TextEdit.app"}]`)
	timing := []byte(`{"holdMs":90,"guardMs":150}`)
	writeShortcutTestFile(t, path, mappings)
	writeShortcutTestFile(t, (&Settings{path: path}).timingPath(), timing)
	seedShortcutPreferenceOn(t, path)

	conflictSystem := &activationTestSystem{isTrusted: true, hasConflict: true}
	conflict := &Settings{path: path, system: conflictSystem}
	if err := conflict.load(); err != nil {
		t.Fatal(err)
	}
	if err := conflict.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	state := conflict.State()
	expectActivation(t, state, "conflict", false)
	if !conflict.shortcutsEnabled {
		t.Fatal("conflict erased the stored preference")
	}
	if conflictSystem.starts != 0 || conflictSystem.prompts != 0 || conflictSystem.opens != 0 || conflictSystem.stops != 0 {
		t.Fatalf("load-time conflict touched the system: %+v", conflictSystem)
	}
	if on, exists := readStoredShortcutPreference(t, conflict); !exists || !on {
		t.Fatalf("stored preference = %v (exists %v), want on", on, exists)
	}

	conflictSystem.hasConflict = false
	conflictSystem.isTrusted = false
	state, err := conflict.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "needsAccess", false)
	if conflictSystem.prompts != 0 || conflictSystem.opens != 0 {
		t.Fatalf("passive conflict check requested access: %+v", conflictSystem)
	}
	if !conflict.shortcutsEnabled {
		t.Fatal("passive resume erased the stored preference")
	}

	deniedSystem := &activationTestSystem{}
	denied := &Settings{path: path, system: deniedSystem}
	if err := denied.load(); err != nil {
		t.Fatal(err)
	}
	if err := denied.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	state = denied.State()
	expectActivation(t, state, "needsAccess", false)
	if deniedSystem.starts != 0 || deniedSystem.prompts != 0 || deniedSystem.opens != 0 {
		t.Fatalf("load-time denied permission touched the system: %+v", deniedSystem)
	}
	if !denied.shortcutsEnabled {
		t.Fatal("denied permission erased the stored preference")
	}
	if on, exists := readStoredShortcutPreference(t, denied); !exists || !on {
		t.Fatalf("stored preference = %v (exists %v), want on", on, exists)
	}

	deniedSystem.isTrusted = true
	state, err = denied.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if deniedSystem.starts != 1 || deniedSystem.prompts != 0 || deniedSystem.opens != 0 {
		t.Fatalf("permission grant did not silently start: %+v", deniedSystem)
	}

	for file, want := range map[string][]byte{path: mappings, denied.timingPath(): timing} {
		got, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if string(got) != string(want) {
			t.Fatalf("%s changed: %q", file, got)
		}
	}
}

func TestBlockedStoredPreferenceCanBeCanceled(t *testing.T) {
	for _, tc := range []struct {
		name       string
		system     *activationTestSystem
		activation string
	}{
		{"conflict", &activationTestSystem{isTrusted: true, hasConflict: true}, "conflict"},
		{"denied", &activationTestSystem{}, "needsAccess"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "mappings.json")
			seedShortcutPreferenceOn(t, path)

			s := &Settings{path: path, system: tc.system}
			if err := s.load(); err != nil {
				t.Fatal(err)
			}
			if err := s.restoreShortcuts(); err != nil {
				t.Fatal(err)
			}
			expectActivation(t, s.State(), tc.activation, false)
			if !s.shortcutsEnabled {
				t.Fatal("blocked restore lost the stored preference")
			}

			state, err := s.Enable(false)
			if err != nil {
				t.Fatal(err)
			}
			expectActivation(t, state, "off", false)
			if s.shortcutsEnabled {
				t.Fatal("explicit cancel was not stored")
			}
			if on, exists := readStoredShortcutPreference(t, s); !exists || on {
				t.Fatalf("stored preference = %v (exists %v), want off", on, exists)
			}

			freshSystem := &activationTestSystem{isTrusted: true}
			fresh := reopenShortcutSettings(t, path, freshSystem)
			if fresh.shortcutsEnabled || freshSystem.starts != 0 {
				t.Fatalf("canceled blocked preference auto-enabled: %+v", freshSystem)
			}
		})
	}
}

func TestShortcutPreferenceSaveFailureOnEnableIsVisible(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "settings")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "mappings.json")
	s := &Settings{path: path}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	f := &activationTestSystem{isTrusted: true}
	s.system = f

	unblock := blockShortcutDirectory(t, dir)
	state, err := s.Enable(true)
	if err == nil || !strings.Contains(err.Error(), "Could not save shortcut preference") {
		unblock()
		t.Fatalf("error = %v", err)
	}
	if !state.Enabled || !f.isActive {
		unblock()
		t.Fatalf("live listener status was hidden: state=%+v system=%+v", state, f)
	}
	if s.shortcutsEnabled {
		unblock()
		t.Fatal("failed save claimed a stored on preference")
	}
	unblock()

	freshSystem := &activationTestSystem{isTrusted: true}
	fresh := reopenShortcutSettings(t, path, freshSystem)
	if fresh.shortcutsEnabled || freshSystem.starts != 0 {
		t.Fatalf("failed save became an auto-enable: %+v", freshSystem)
	}
}

func TestShortcutPreferenceSaveFailureOnDisableIsVisible(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "settings")
	path := filepath.Join(dir, "mappings.json")
	seedShortcutPreferenceOn(t, path)

	s := &Settings{path: path}
	if err := s.load(); err != nil {
		t.Fatal(err)
	}
	f := &activationTestSystem{isTrusted: true}
	s.system = f
	if err := s.restoreShortcuts(); err != nil {
		t.Fatal(err)
	}
	expectActivation(t, s.State(), "active", true)

	unblock := blockShortcutDirectory(t, dir)
	state, err := s.Enable(false)
	if err == nil || !strings.Contains(err.Error(), "Could not save shortcut preference") {
		unblock()
		t.Fatalf("error = %v", err)
	}
	if !state.Enabled || f.stops != 0 {
		unblock()
		t.Fatalf("unsaved disable changed the live listener: state=%+v system=%+v", state, f)
	}
	if !s.shortcutsEnabled {
		unblock()
		t.Fatal("failed save claimed a stored off preference")
	}
	unblock()

	if on, exists := readStoredShortcutPreference(t, s); !exists || !on {
		t.Fatalf("stored preference after failed save = %v (exists %v), want on", on, exists)
	}
	freshSystem := &activationTestSystem{isTrusted: true}
	fresh := reopenShortcutSettings(t, path, freshSystem)
	if !fresh.shortcutsEnabled || freshSystem.starts != 1 {
		t.Fatalf("saved on preference was not restored: %+v", freshSystem)
	}
	expectActivation(t, fresh.State(), "active", true)
}
