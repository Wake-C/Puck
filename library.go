package main

import (
	"encoding/base64"
	"os"
	"slices"
	"strings"

	"github.com/egoist/mygo"
)

// Missing is a property of the disk now, not part of the saved shortcut.
type ShortcutRow struct {
	Mapping
	Missing bool `json:"missing"`
}

// snapshot calls this while holding the settings lock.
func (s *Settings) shortcutRows() []ShortcutRow {
	rows := make([]ShortcutRow, len(s.mappings))
	for i, m := range s.mappings {
		info, err := os.Stat(m.Path)
		rows[i] = ShortcutRow{Mapping: m, Missing: err != nil || !info.IsDir()}
	}
	return rows
}

// The local page may request artwork for its own targets, not browse arbitrary files.
func (s *Settings) AppIcon(path string) string {
	s.mu.Lock()
	mapped := slices.ContainsFunc(s.mappings, func(m Mapping) bool { return m.Path == path })
	s.mu.Unlock()
	if !mapped {
		return ""
	}
	png, err := mygo.Shell.FileIcon(path, 64)
	if err != nil || len(png) == 0 {
		return ""
	}
	const prefix = "data:image/png;base64,"
	var uri strings.Builder
	uri.Grow(len(prefix) + base64.StdEncoding.EncodedLen(len(png)))
	uri.WriteString(prefix)
	enc := base64.NewEncoder(base64.StdEncoding, &uri)
	enc.Write(png)
	enc.Close()
	return uri.String()
}
