package main

import "fmt"

// activationSystem isolates the system boundary so permission transitions can be
// exercised without changing the machine's permissions.
type activationSystem interface {
	active() bool
	trusted() bool
	conflict() bool
	request() bool
	openSettings() error
	roundTrip() bool
	start(*Settings) error
	stop()
}

type macActivationSystem struct{}

func (macActivationSystem) active() bool        { return nativeActive() }
func (macActivationSystem) trusted() bool       { return nativeTrusted() }
func (macActivationSystem) conflict() bool      { return nativeOtherRunning() }
func (macActivationSystem) request() bool       { return nativeRequestAccess() }
func (macActivationSystem) openSettings() error { return nativeOpenPermissionSettings() }
func (macActivationSystem) roundTrip() bool     { return nativePermissionRoundTrip() }
func (macActivationSystem) start(s *Settings) error {
	s.apply(s.mappings)
	nativeTiming(s.timing.HoldMS, s.timing.GuardMS)
	return nativeStart()
}
func (macActivationSystem) stop() { nativeStop() }

func (s *Settings) activationSystem() activationSystem {
	if s.system != nil {
		return s.system
	}
	return macActivationSystem{}
}
func (s *Settings) cancelPending(generation uint64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	// Hiding the window is not the explicit Cancel action. A pending restore
	// of a saved-on choice survives it; only Cancel (Enable(false)) persists
	// an off choice.
	if s.intentGeneration.Load() == generation && s.pending && !s.shortcutsEnabled {
		s.pending = false
		s.activation = "off"
		s.activationMessage = ""
	}
}

func (s *Settings) startActivation(sys activationSystem) error {
	s.pending = false
	if err := sys.start(s); err != nil {
		s.activation = "failed"
		if sys.conflict() {
			s.pending = true
			s.activation = "conflict"
			s.activationMessage = ""
			return nil
		}
		if !sys.trusted() {
			s.activation = "needsAccess"
			s.activationMessage = ""
			return nil
		}
		s.activationMessage = err.Error()
		return err
	}
	if !sys.active() {
		err := fmt.Errorf("The keyboard event tap did not start.")
		s.activation = "failed"
		s.activationMessage = err.Error()
		return err
	}
	s.activation = "active"
	s.activationMessage = ""
	return nil
}

// Enable is the only action that requests the native Accessibility prompt.
func (s *Settings) Enable(enable bool) (State, error) {
	s.intentGeneration.Add(1)
	s.mu.Lock()
	defer s.mu.Unlock()
	sys := s.activationSystem()
	if !enable {
		if err := s.saveShortcutPreference(false); err != nil {
			s.activationMessage = err.Error()
			return s.snapshot(), err
		}
		s.pending = false
		s.activation = "off"
		s.activationMessage = ""
		sys.stop()
		return s.snapshot(), nil
	}
	if sys.conflict() {
		s.pending = true
		s.activation = "conflict"
		s.activationMessage = ""
		return s.snapshot(), nil
	}
	if sys.active() {
		if err := s.confirmShortcutEnabled(); err != nil {
			s.activationMessage = err.Error()
			return s.snapshot(), err
		}
		return s.snapshot(), nil
	}
	s.activationMessage = ""
	if sys.trusted() {
		err := s.startUserActivation(sys)
		return s.snapshot(), err
	}
	if s.pending && s.activation == "waiting" {
		return s.snapshot(), nil
	}
	s.pending = true
	s.activation = "waiting"
	if sys.request() {
		if sys.conflict() {
			s.activation = "conflict"
		} else {
			err := s.startUserActivation(sys)
			return s.snapshot(), err
		}
	}
	return s.snapshot(), nil
}

// ResumeEnable is a silent reconciliation, both on return and on Check again.
func (s *Settings) ResumeEnable() (State, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	sys := s.activationSystem()
	if s.pending {
		if sys.conflict() {
			s.activation = "conflict"
		} else if sys.trusted() {
			err := s.startUserActivation(sys)
			return s.snapshot(), err
		} else if s.activation == "conflict" || sys.roundTrip() {
			s.pending = false
			s.activation = "needsAccess"
		}
	}
	return s.snapshot(), nil
}

// OpenPermissionSettings is an explicit user action and re-arms the intent.
func (s *Settings) OpenPermissionSettings() (State, error) {
	s.intentGeneration.Add(1)
	s.mu.Lock()
	defer s.mu.Unlock()
	sys := s.activationSystem()
	if sys.conflict() {
		s.pending = true
		s.activation = "conflict"
		s.activationMessage = ""
		return s.snapshot(), nil
	}
	if sys.active() {
		if err := s.confirmShortcutEnabled(); err != nil {
			s.activationMessage = err.Error()
			return s.snapshot(), err
		}
		return s.snapshot(), nil
	}
	if sys.trusted() {
		err := s.startUserActivation(sys)
		return s.snapshot(), err
	}
	s.pending = true
	s.activation = "waiting"
	s.activationMessage = ""
	if err := sys.openSettings(); err != nil {
		s.pending = false
		s.activation = "needsAccess"
		return s.snapshot(), err
	}
	return s.snapshot(), nil
}
