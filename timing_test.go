package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestTimingAlongsideExistingMappings(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "mappings.json")
	original := `[{"key":"B","path":"/System/Applications/Calculator.app"}]`
	if err := os.WriteFile(path, []byte(original), 0600); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		file string
		want Timing
	}{
		{"", Timing{HoldMS: 200, GuardMS: 200}},
		{`{"holdMs":135,"guardMs":0}`, Timing{HoldMS: 135, GuardMS: 0}},
	} {
		s := Settings{path: path}
		if tc.file != "" {
			if err := os.WriteFile(s.timingPath(), []byte(tc.file), 0600); err != nil {
				t.Fatal(err)
			}
		}
		if err := s.load(); err != nil {
			t.Fatal(err)
		}
		if s.timing != tc.want || len(s.mappings) != 1 || s.mappings[0].Key != "B" {
			t.Fatalf("reopened with timing %+v and mappings %+v", s.timing, s.mappings)
		}
	}
}
