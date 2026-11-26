package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestMissingShortcutRemainsRepairable(t *testing.T) {
	target := filepath.Join(t.TempDir(), "Editor.app")
	binding := Mapping{Key: "E", Name: "Editor", Path: target}
	s := Settings{mappings: []Mapping{binding}}
	rows := s.shortcutRows()
	if len(rows) != 1 || rows[0].Mapping != binding || !rows[0].Missing {
		t.Fatalf("missing target lost its repairable binding: %+v", rows)
	}
	if err := os.Mkdir(target, 0700); err != nil {
		t.Fatal(err)
	}
	rows = s.shortcutRows()
	if len(rows) != 1 || rows[0].Missing || rows[0].Mapping != binding {
		t.Fatalf("target restored on disk still needs repair: %+v", rows)
	}
}
