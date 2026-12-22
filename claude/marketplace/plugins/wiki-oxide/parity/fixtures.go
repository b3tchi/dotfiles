// Package parity is a black-box MCP stdio suite for the wiki-oxide server.
//
// The server under test is whatever WIKI_OXIDE_CMD names (a command line);
// the suite never imports server code. This file holds the fixture vault
// builders and the PATH stubs the tests put in front of the server.
package parity

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

// Resolved returns p with symlinks resolved. The server resolves vault paths
// (python Path.resolve()), so expected paths must be resolved the same way
// or /tmp-as-symlink hosts would compare unequal.
func Resolved(t testing.TB, p string) string {
	t.Helper()
	r, err := filepath.EvalSymlinks(p)
	if err != nil {
		t.Fatalf("EvalSymlinks(%s): %v", p, err)
	}
	return r
}

// WriteFile writes content under dir (creating parents) and returns the path.
func WriteFile(t testing.TB, dir, rel, content string) string {
	t.Helper()
	p := filepath.Join(dir, rel)
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

// Marker creates the .moxide.toml vault marker in dir.
func Marker(t testing.TB, dir string) {
	t.Helper()
	WriteFile(t, dir, ".moxide.toml", "")
}

// FixtureVault builds <tmp>/docs/wiki with three notes (alpha links beta)
// and returns its resolved path. Mirrors tests/conftest.py fixture_vault.
func FixtureVault(t testing.TB) string {
	t.Helper()
	v := filepath.Join(t.TempDir(), "docs", "wiki")
	if err := os.MkdirAll(v, 0o755); err != nil {
		t.Fatal(err)
	}
	Marker(t, v)
	WriteFile(t, v, "alpha.md", "# Alpha\n\nRefers to [[beta]].\n\n#topic-a\n")
	WriteFile(t, v, "beta.md", "# Beta\n\nBacklink target for alpha.\n\n#topic-b\n")
	WriteFile(t, v, "gamma.md", "# Gamma\n\nNo links here.\n")
	return Resolved(t, v)
}

// TwoVaults builds two independent vaults in one tree (note-a.md, note-b.md).
// Mirrors tests/conftest.py two_vaults.
func TwoVaults(t testing.TB) (a, b string) {
	t.Helper()
	repo := t.TempDir()
	mk := func(label string) string {
		v := filepath.Join(repo, "projects", label, "docs", "wiki")
		if err := os.MkdirAll(v, 0o755); err != nil {
			t.Fatal(err)
		}
		Marker(t, v)
		WriteFile(t, v, "note-"+label+".md", "# Note "+label+"\n")
		return Resolved(t, v)
	}
	return mk("a"), mk("b")
}

// EmptyVault builds a marker-only vault and returns its resolved path.
func EmptyVault(t testing.TB) string {
	t.Helper()
	v := filepath.Join(t.TempDir(), "wiki")
	if err := os.MkdirAll(v, 0o755); err != nil {
		t.Fatal(err)
	}
	Marker(t, v)
	return Resolved(t, v)
}

// StubAkmRoot writes an akm-root stub into a fresh dir and returns the dir.
// The script body is sh; stdout/stderr/exit are whatever it does.
func StubAkmRoot(t testing.TB, body string) string {
	t.Helper()
	dir := t.TempDir()
	p := WriteFile(t, dir, "akm-root", "#!/bin/sh\n"+body+"\n")
	if err := os.Chmod(p, 0o755); err != nil {
		t.Fatal(err)
	}
	return dir
}

// StubRg writes an rg wrapper that appends its argv to logFile, then execs
// the real rg. Returns the dir to put first on PATH.
func StubRg(t testing.TB, logFile string) string {
	t.Helper()
	real, err := exec.LookPath("rg")
	if err != nil {
		t.Skipf("rg not installed: %v", err)
	}
	dir := t.TempDir()
	p := WriteFile(t, dir, "rg", "#!/bin/sh\necho \"$*\" >> '"+logFile+"'\nexec '"+real+"' \"$@\"\n")
	if err := os.Chmod(p, 0o755); err != nil {
		t.Fatal(err)
	}
	return dir
}
