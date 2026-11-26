package main

/*
#cgo LDFLAGS: -framework UniformTypeIdentifiers
#include <stdint.h>
void puckChooseApplication(uintptr_t parent, uintptr_t request);
*/
import "C"

import (
	"errors"
	"runtime/cgo"
)

// Pick returns a single app bundle path, or an empty string when the sheet is canceled.
func (s *Settings) Pick() (string, error) {
	window := s.win.NativeHandle()
	if window == 0 {
		return "", errors.New("Open Puck settings before choosing an application")
	}
	result := make(chan string, 1)
	handle := cgo.NewHandle(result)
	defer handle.Delete()
	C.puckChooseApplication(C.uintptr_t(window), C.uintptr_t(handle))
	return <-result, nil
}

//export puckPickerReturned
func puckPickerReturned(request C.uintptr_t, path *C.char) {
	result := cgo.Handle(request).Value().(chan string)
	result <- C.GoString(path)
}
