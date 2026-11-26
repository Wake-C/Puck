package main

/*
#cgo LDFLAGS: -framework ServiceManagement
#include <stdint.h>
#include <stdlib.h>

int32_t puckLoginItemStatus(char **error);
int32_t puckLoginItemSet(int32_t enable, char **error);
int32_t puckLoginItemOpenSettings(char **error);
*/
import "C"

import (
	"errors"
	"unsafe"
)

// LoginItemState is what macOS says about Puck as a login item. Status is the
// system's answer, never a remembered copy: "enabled", "off",
// "requiresApproval", "notFound", or "error".
type LoginItemState struct {
	Status          string `json:"status"`
	Message         string `json:"message,omitempty"`
	CanOpenSettings bool   `json:"canOpenSettings"`
}

func loginItemString(p *C.char) string {
	if p == nil {
		return ""
	}
	defer C.free(unsafe.Pointer(p))
	return C.GoString(p)
}

func loginItemState(code int32, message string) LoginItemState {
	state := LoginItemState{Message: message}
	switch code {
	case 0:
		state.Status = "off"
	case 1:
		state.Status = "enabled"
	case 2:
		state.Status = "requiresApproval"
		state.CanOpenSettings = true
	case 3:
		state.Status = "notFound"
	default:
		state.Status = "error"
	}
	return state
}

// LoginItemStatus reads the main app's login item status from macOS. It is
// read-only, so the page may call it when it appears and whenever settings
// regain focus.
func (s *Settings) LoginItemStatus() LoginItemState {
	var message *C.char
	code := C.puckLoginItemStatus(&message)
	return loginItemState(int32(code), loginItemString(message))
}

// SetLaunchAtLogin is the only path that registers or unregisters Puck as a
// login item. It reports the status macOS has after the attempt, even when
// the attempt failed, so the page never shows an assumed value.
func (s *Settings) SetLaunchAtLogin(enabled bool) LoginItemState {
	enable := C.int32_t(0)
	if enabled {
		enable = 1
	}
	var message *C.char
	code := C.puckLoginItemSet(enable, &message)
	return loginItemState(int32(code), loginItemString(message))
}

// OpenLoginItemsSettings is an explicit user action for a pending approval.
// It only opens System Settings and never changes the login item.
func (s *Settings) OpenLoginItemsSettings() error {
	var message *C.char
	code := C.puckLoginItemOpenSettings(&message)
	text := loginItemString(message)
	if code == 0 {
		return nil
	}
	if text == "" {
		text = "Could not open Login Items settings."
	}
	return errors.New(text)
}
