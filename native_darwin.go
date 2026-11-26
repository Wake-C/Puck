package main

/*
#cgo LDFLAGS: -framework Cocoa -framework ApplicationServices -framework Carbon
#include <stdint.h>
#include <stdlib.h>
const char *sl_start(void);
void sl_stop(void);
int sl_active(void);
int sl_other(void);
int sl_trusted(void);
int sl_request_access(void);
int sl_open_permission_settings(void);
int sl_permission_round_trip(void);
void sl_set(uint16_t *keys, char **paths, int n);
void sl_timing(uint64_t holdMs, uint64_t guardMs);
*/
import "C"
import (
	"errors"
	"unsafe"
)

func nativeStart() error {
	if failure := C.sl_start(); failure != nil {
		return errors.New(C.GoString(failure))
	}
	return nil
}
func nativeStop()                     { C.sl_stop() }
func nativeActive() bool              { return C.sl_active() != 0 }
func nativeOtherRunning() bool        { return C.sl_other() != 0 }
func nativeTrusted() bool             { return C.sl_trusted() != 0 }
func nativeRequestAccess() bool       { return C.sl_request_access() != 0 }
func nativePermissionRoundTrip() bool { return C.sl_permission_round_trip() != 0 }
func nativeOpenPermissionSettings() error {
	if C.sl_open_permission_settings() == 0 {
		return errors.New("Could not open the Accessibility settings pane.")
	}
	return nil
}
func nativeTiming(holdMs, guardMs int) { C.sl_timing(C.uint64_t(holdMs), C.uint64_t(guardMs)) }

func nativeSet(m map[uint16]string) {
	if len(m) == 0 {
		C.sl_set(nil, nil, 0)
		return
	}
	keys := make([]C.uint16_t, 0, len(m))
	paths := make([]*C.char, 0, len(m))
	for k, path := range m {
		keys = append(keys, C.uint16_t(k))
		paths = append(paths, C.CString(path))
	}
	C.sl_set(&keys[0], &paths[0], C.int(len(keys)))
	for _, p := range paths {
		C.free(unsafe.Pointer(p))
	}
}
