package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
)

// shortcutPreference is the user's last explicit choice, kept separate from
// whether the keyboard listener happens to be running right now.
type shortcutPreference struct {
	Enabled bool `json:"enabled"`
}

func (s *Settings) shortcutsPath() string {
	return filepath.Join(filepath.Dir(s.path), "shortcuts.json")
}

func (s *Settings) loadShortcutPreference() error {
	s.shortcutsEnabled = false
	enabled, err := readShortcutPreference(s.shortcutsPath())
	if err != nil {
		return err
	}
	s.shortcutsEnabled = enabled
	return nil
}

func readShortcutPreference(path string) (bool, error) {
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	var preference shortcutPreference
	if err := json.Unmarshal(data, &preference); err != nil {
		return false, fmt.Errorf("invalid shortcut preference: %w", err)
	}
	return preference.Enabled, nil
}

// saveShortcutPreference records an explicit user choice. A quit, a competing
// launcher, or a transient tap state never calls it.
func (s *Settings) saveShortcutPreference(enabled bool) error {
	if err := persistJSON(s.shortcutsPath(), shortcutPreference{Enabled: enabled}); err != nil {
		return fmt.Errorf("Could not save shortcut preference: %w", err)
	}
	s.shortcutsEnabled = enabled
	return nil
}

// confirmShortcutEnabled remembers an enable that already took effect.
func (s *Settings) confirmShortcutEnabled() error {
	if s.shortcutsEnabled {
		return nil
	}
	return s.saveShortcutPreference(true)
}

// startUserActivation starts the listener for an explicit user request and
// remembers only a listener that actually started.
func (s *Settings) startUserActivation(sys activationSystem) error {
	if err := s.startActivation(sys); err != nil {
		return err
	}
	if !sys.active() {
		return nil
	}
	if err := s.confirmShortcutEnabled(); err != nil {
		s.activationMessage = err.Error()
		return err
	}
	return nil
}

// restoreShortcuts honors a saved choice at launch. It never prompts for
// permission, opens System Settings, quits another app, or registers a login
// item; a blocked restore stays blocked until the user acts.
func (s *Settings) restoreShortcuts() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.shortcutsEnabled {
		return nil
	}
	sys := s.activationSystem()
	switch {
	case sys.active():
		s.pending = false
		s.activation = "active"
		s.activationMessage = ""
	case sys.conflict():
		s.pending = true
		s.activation = "conflict"
		s.activationMessage = ""
	case !sys.trusted():
		s.pending = true
		s.activation = "needsAccess"
		s.activationMessage = ""
	default:
		if err := s.startUserActivation(sys); err != nil {
			return err
		}
	}
	return nil
}
