package main

import (
	"errors"
	"path/filepath"
	"testing"
)

type activationTestSystem struct {
	isActive, isTrusted, hasConflict, departed bool
	promptResult                               bool
	startError, openError                      error
	prompts, opens, starts, stops              int
}

func (f *activationTestSystem) active() bool   { return f.isActive }
func (f *activationTestSystem) trusted() bool  { return f.isTrusted }
func (f *activationTestSystem) conflict() bool { return f.hasConflict }
func (f *activationTestSystem) request() bool  { f.prompts++; return f.promptResult }
func (f *activationTestSystem) openSettings() error {
	f.opens++
	f.departed = false
	return f.openError
}
func (f *activationTestSystem) roundTrip() bool { v := f.departed; f.departed = false; return v }
func (f *activationTestSystem) start(*Settings) error {
	f.starts++
	if f.startError != nil {
		return f.startError
	}
	f.isActive = true
	return nil
}
func (f *activationTestSystem) stop() { f.stops++; f.isActive = false }

func newActivationSettings(t *testing.T, f activationSystem) *Settings {
	t.Helper()
	return &Settings{path: filepath.Join(t.TempDir(), "mappings.json"), system: f}
}

func expectActivation(t *testing.T, state State, want string, enabled bool) {
	t.Helper()
	if state.Activation != want || state.Enabled != enabled {
		t.Fatalf("activation = %q, enabled = %v; want %q, %v", state.Activation, state.Enabled, want, enabled)
	}
}

func TestActivationRequestAndGrant(t *testing.T) {
	f := &activationTestSystem{}
	s := newActivationSettings(t, f)
	expectActivation(t, s.State(), "off", false)
	state, err := s.Enable(true)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "waiting", false)
	for range 3 {
		state, err = s.ResumeEnable()
		if err != nil {
			t.Fatal(err)
		}
		expectActivation(t, state, "waiting", false)
		_ = s.State()
	}
	if f.prompts != 1 || f.starts != 0 {
		t.Fatalf("prompts=%d starts=%d", f.prompts, f.starts)
	}
	f.isTrusted = true
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if f.starts != 1 || f.prompts != 1 {
		t.Fatalf("prompts=%d starts=%d", f.prompts, f.starts)
	}
}

func TestActivationConflictBeforePermissionActions(t *testing.T) {
	f := &activationTestSystem{hasConflict: true}
	s := newActivationSettings(t, f)
	state, err := s.Enable(true)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "conflict", false)
	state, err = s.OpenPermissionSettings()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "conflict", false)
	if f.prompts != 0 || f.opens != 0 || f.starts != 0 {
		t.Fatalf("permission action occurred during conflict: %+v", f)
	}
	f.hasConflict = false
	state, err = s.Enable(true)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "waiting", false)
	f.hasConflict, f.isTrusted = true, true
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "conflict", false)
	if f.starts != 0 {
		t.Fatal("started despite conflict on return")
	}
}

func TestCheckAgainAfterCompetingLauncherQuits(t *testing.T) {
	for _, trusted := range []bool{false, true} {
		f := &activationTestSystem{isTrusted: trusted, hasConflict: true}
		s := newActivationSettings(t, f)
		initial, _ := s.Enable(true)
		expectActivation(t, initial, "conflict", false)
		f.hasConflict = false
		next, err := s.ResumeEnable()
		if err != nil {
			t.Fatal(err)
		}
		if trusted {
			expectActivation(t, next, "active", true)
		} else {
			expectActivation(t, next, "needsAccess", false)
		}
		if f.prompts != 0 || f.opens != 0 {
			t.Fatal("silent recheck requested system access")
		}
	}
}

func TestActivationDeniedThenExplicitSettings(t *testing.T) {
	f := &activationTestSystem{}
	s := newActivationSettings(t, f)
	if _, err := s.Enable(true); err != nil {
		t.Fatal(err)
	}
	f.departed = true
	state, err := s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "needsAccess", false)
	f.isTrusted = true
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "off", false)
	if f.starts != 0 {
		t.Fatal("denied intent persisted")
	}
	f.isTrusted = false
	state, err = s.OpenPermissionSettings()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "waiting", false)
	f.isTrusted = true
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "active", true)
	if f.prompts != 1 || f.opens != 1 || f.starts != 1 {
		t.Fatalf("prompts=%d opens=%d starts=%d", f.prompts, f.opens, f.starts)
	}
}

func TestActivationCancel(t *testing.T) {
	f := &activationTestSystem{}
	s := newActivationSettings(t, f)
	if _, err := s.Enable(true); err != nil {
		t.Fatal(err)
	}
	state, err := s.Enable(false)
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "off", false)
	f.isTrusted = true
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "off", false)
	if f.starts != 0 {
		t.Fatal("started after cancel")
	}
}

func TestActivationTapFailure(t *testing.T) {
	f := &activationTestSystem{isTrusted: true, startError: errors.New("event tap failed")}
	s := newActivationSettings(t, f)
	state, err := s.Enable(true)
	if err == nil || err.Error() != "event tap failed" {
		t.Fatalf("error = %v", err)
	}
	expectActivation(t, state, "failed", false)
	if state.ActivationMessage != "event tap failed" {
		t.Fatalf("message = %q", state.ActivationMessage)
	}
	state, err = s.ResumeEnable()
	if err != nil {
		t.Fatal(err)
	}
	expectActivation(t, state, "failed", false)
	if f.starts != 1 {
		t.Fatalf("starts = %d", f.starts)
	}
}
