package main

import (
	"embed"
	"encoding/json"
	"fmt"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/egoist/mygo"
)

//go:embed web/*
var assets embed.FS

//go:embed packaging/hotkey-menu.png
var trayMark []byte

type Mapping struct {
	Key  string `json:"key"`
	Path string `json:"path"`
	Name string `json:"name"`
}
type Timing struct {
	HoldMS  int `json:"holdMs"`
	GuardMS int `json:"guardMs"`
}

func recommendedTiming() Timing { return Timing{HoldMS: 200, GuardMS: 200} }

func (t Timing) validate() error {
	if t.HoldMS < 0 || t.HoldMS > 2000 || t.GuardMS < 0 || t.GuardMS > 2000 {
		return fmt.Errorf("Timing must be between 0 and 2000 milliseconds")
	}
	return nil
}

type State struct {
	Mappings          []ShortcutRow `json:"mappings"`
	Enabled           bool          `json:"enabled"`
	Trusted           bool          `json:"trusted"`
	Conflict          bool          `json:"conflict"`
	Activation        string        `json:"activation"`
	ActivationMessage string        `json:"activationMessage"`
	Timing            Timing        `json:"timing"`
	RecommendedTiming Timing        `json:"recommendedTiming"`
}
type Settings struct {
	mu                sync.Mutex
	mappings          []Mapping
	timing            Timing
	path              string
	win               *mygo.Window
	tray              *mygo.Tray
	quitting          bool
	system            activationSystem
	pending           bool
	activation        string
	activationMessage string
	shortcutsEnabled  bool
	intentGeneration  atomic.Uint64
}

// Values are macOS hardware virtual keycodes, independent of the current input source.
var keycodes = map[string]uint16{
	"A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15, "Y": 16, "T": 17,
	"1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "O": 31, "U": 32, "I": 34, "P": 35, "L": 37, "J": 38, "K": 40, "N": 45, "M": 46,
}

func (s *Settings) snapshot() State {
	sys := s.activationSystem()
	active, trusted, conflict := sys.active(), sys.trusted(), sys.conflict()
	activation := s.activation
	if active {
		activation = "active"
	} else if conflict && (s.pending || activation == "conflict" || activation == "active") {
		activation = "conflict"
	} else if activation == "" || activation == "active" || (activation == "needsAccess" && trusted) || (activation == "conflict" && !conflict && !s.pending) {
		activation = "off"
	}
	return State{Mappings: s.shortcutRows(), Enabled: active, Trusted: trusted, Conflict: conflict, Activation: activation, ActivationMessage: s.activationMessage, Timing: s.timing, RecommendedTiming: recommendedTiming()}
}
func (s *Settings) State() State { s.mu.Lock(); defer s.mu.Unlock(); return s.snapshot() }
func validate(m Mapping) (Mapping, error) {
	m.Key = strings.ToUpper(strings.TrimSpace(m.Key))
	if _, ok := keycodes[m.Key]; !ok {
		return m, fmt.Errorf("Choose a letter or number on a US physical keyboard")
	}
	if !filepath.IsAbs(m.Path) || !strings.EqualFold(filepath.Ext(m.Path), ".app") {
		return m, fmt.Errorf("Choose an application bundle")
	}
	m.Path = filepath.Clean(m.Path)
	info, err := os.Stat(m.Path)
	if err != nil || !info.IsDir() {
		return m, fmt.Errorf("Application not found: %s", m.Path)
	}
	m.Name = strings.TrimSuffix(filepath.Base(m.Path), filepath.Ext(m.Path))
	return m, nil
}
func persistJSON(path string, value any) error {
	data, err := json.MarshalIndent(value, "", "  ")
	if err != nil {
		return err
	}
	if err = os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(path), ".puck-*")
	if err != nil {
		return err
	}
	name := f.Name()
	defer os.Remove(name)
	if err = f.Chmod(0600); err == nil {
		_, err = f.Write(append(data, '\n'))
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(name, path)
}
func (s *Settings) apply(items []Mapping) {
	m := make(map[uint16]string, len(items))
	for _, item := range items {
		m[keycodes[item.Key]] = item.Path
	}
	nativeSet(m)
}
func (s *Settings) Save(oldKey string, item Mapping) (State, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	item, err := validate(item)
	if err != nil {
		return s.snapshot(), err
	}
	oldKey = strings.ToUpper(oldKey)
	items := make([]Mapping, 0, len(s.mappings)+1)
	found := oldKey == ""
	for _, existing := range s.mappings {
		if existing.Key == oldKey {
			found = true
			continue
		}
		if existing.Key == item.Key {
			return s.snapshot(), fmt.Errorf("%s is already assigned to %s", item.Key, existing.Name)
		}
		items = append(items, existing)
	}
	if !found {
		return s.snapshot(), fmt.Errorf("Mapping no longer exists")
	}
	items = append(items, item)
	sort.Slice(items, func(i, j int) bool { return items[i].Key < items[j].Key })
	if err := persistJSON(s.path, items); err != nil {
		return s.snapshot(), fmt.Errorf("Could not save mappings: %w", err)
	}
	s.mappings = items
	s.apply(items)
	return s.snapshot(), nil
}
func (s *Settings) Delete(key string) (State, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	items := make([]Mapping, 0, len(s.mappings))
	found := false
	for _, item := range s.mappings {
		if item.Key == key {
			found = true
		} else {
			items = append(items, item)
		}
	}
	if !found {
		return s.snapshot(), fmt.Errorf("Mapping no longer exists")
	}
	if err := persistJSON(s.path, items); err != nil {
		return s.snapshot(), fmt.Errorf("Could not save mappings: %w", err)
	}
	s.mappings = items
	s.apply(items)
	return s.snapshot(), nil
}
func (s *Settings) timingPath() string {
	return filepath.Join(filepath.Dir(s.path), "timing.json")
}

func (s *Settings) SaveTiming(t Timing) (State, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := t.validate(); err != nil {
		return s.snapshot(), err
	}
	if err := persistJSON(s.timingPath(), t); err != nil {
		return s.snapshot(), fmt.Errorf("Could not save timing: %w", err)
	}
	s.timing = t
	nativeTiming(t.HoldMS, t.GuardMS)
	return s.snapshot(), nil
}

func (s *Settings) load() error {
	if err := s.loadShortcutPreference(); err != nil {
		return err
	}
	s.timing = recommendedTiming()
	data, err := os.ReadFile(s.timingPath())
	if err == nil {
		if err := json.Unmarshal(data, &s.timing); err != nil {
			return fmt.Errorf("invalid timing file: %w", err)
		}
		if err := s.timing.validate(); err != nil {
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	data, err = os.ReadFile(s.path)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	var items []Mapping
	if err = json.Unmarshal(data, &items); err != nil {
		return fmt.Errorf("invalid mappings file: %w", err)
	}
	seen := map[string]bool{}
	for i, item := range items {
		item.Key = strings.ToUpper(item.Key)
		if _, ok := keycodes[item.Key]; !ok || seen[item.Key] || !filepath.IsAbs(item.Path) || !strings.EqualFold(filepath.Ext(item.Path), ".app") {
			return fmt.Errorf("invalid mapping for %q", item.Key)
		}
		seen[item.Key] = true
		item.Name = strings.TrimSuffix(filepath.Base(item.Path), filepath.Ext(item.Path))
		items[i] = item
	}
	s.mappings = items
	return nil
}
func (s *Settings) show() { s.win.Show(); s.win.Focus() }
func (s *Settings) ready() {
	var err error
	s.restoreShortcuts()
	s.tray, err = mygo.NewTray(mygo.TrayOptions{Icon: trayMark, IconIsTemplate: true, ToolTip: appName})
	if err != nil {
		log.Fatal(err)
	}
	const home = "mygo://localhost/"
	s.win = mygo.NewWindow(mygo.WindowOptions{Title: appName, URL: home, Width: 780, Height: 700, MinWidth: 580, MinHeight: 520, BackgroundColor: "#f4f1ed", Hidden: mygo.App.WasOpenedAtLogin()})
	s.win.Page().SetPermissionHandler(func(mygo.PermissionRequest) bool { return false })
	s.win.Page().OnWillNavigate(func(e *mygo.NavigateEvent) {
		if e.URL != home {
			e.PreventDefault()
		}
	})
	focus := mygo.NewEvent[struct{}]("puck:focus")
	s.win.OnFocus(func() { _ = focus.Emit(s.win, struct{}{}) })
	s.win.OnClose(func(e *mygo.CloseEvent) {
		if !s.quitting {
			e.PreventDefault()
			generation := s.intentGeneration.Add(1)
			go s.cancelPending(generation)
			s.win.Hide()
		}
	})
	menu := mygo.NewMenu([]*mygo.MenuItem{{Label: "Open settings", Click: func(*mygo.MenuItem, *mygo.Window) { s.show() }}, mygo.Separator(), {Role: mygo.RoleQuit}})
	s.tray.SetMenu(menu)
}

const appName = "Puck"

func main() {
	dir, err := os.UserConfigDir()
	if err != nil {
		log.Fatal(err)
	}
	s := &Settings{path: filepath.Join(dir, appName, "mappings.json")}
	if err := s.load(); err != nil {
		log.Fatal(err)
	}
	frontend, err := fs.Sub(assets, "web")
	if err != nil {
		log.Fatal(err)
	}
	mygo.SetFrontend(frontend)
	mygo.Bind(s)
	mygo.App.SetName(appName)
	mygo.App.SetActivationPolicy(mygo.ActivationPolicyAccessory)
	mygo.App.OnBeforeQuit(func(*mygo.QuitEvent) { s.quitting = true; nativeStop() })
	mygo.App.WhenReady(s.ready)
	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}
