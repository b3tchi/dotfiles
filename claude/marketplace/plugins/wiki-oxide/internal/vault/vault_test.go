package vault

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func mkdir(t *testing.T, p string) string {
	t.Helper()
	if err := os.MkdirAll(p, 0o755); err != nil {
		t.Fatal(err)
	}
	return p
}

func touch(t *testing.T, p string) {
	t.Helper()
	mkdir(t, filepath.Dir(p))
	if err := os.WriteFile(p, nil, 0o644); err != nil {
		t.Fatal(err)
	}
}

func real(t *testing.T, p string) string {
	t.Helper()
	r, err := filepath.EvalSymlinks(p)
	if err != nil {
		t.Fatal(err)
	}
	return r
}

// stubAkm puts an `akm-root` script first on PATH. An empty body means no stub
// (PATH holds only an empty dir plus the system tools needed by sh).
func stubAkm(t *testing.T, script string) {
	t.Helper()
	bin := t.TempDir()
	if script != "" {
		p := filepath.Join(bin, "akm-root")
		if err := os.WriteFile(p, []byte("#!/bin/sh\n"+script+"\n"), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", bin+":/usr/bin:/bin")
	// make sure a real akm-root elsewhere on PATH cannot leak in
	if script == "" {
		t.Setenv("PATH", bin)
	}
}

func clearEnv(t *testing.T) { t.Setenv("WIKI_ROOT", "") }

func TestResolve_AkmRootOK(t *testing.T) {
	clearEnv(t)
	root := real(t, t.TempDir())
	mkdir(t, filepath.Join(root, "docs"))
	stubAkm(t, "echo "+root)
	got, err := Resolve(root)
	if err != nil || got != filepath.Join(root, "docs") {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestResolve_AkmRootResolvesSymlink(t *testing.T) {
	clearEnv(t)
	root := real(t, t.TempDir())
	mkdir(t, filepath.Join(root, "docs"))
	link := filepath.Join(real(t, t.TempDir()), "l")
	if err := os.Symlink(root, link); err != nil {
		t.Fatal(err)
	}
	stubAkm(t, "echo "+link)
	got, err := Resolve(root)
	if err != nil || got != filepath.Join(root, "docs") {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestResolve_AkmRootRefusal(t *testing.T) {
	clearEnv(t)
	stubAkm(t, "echo '  feature worktree  ' >&2; exit 2")
	_, err := Resolve(t.TempDir())
	if !errors.Is(err, ErrRefused) || !strings.Contains(err.Error(), "feature worktree") {
		t.Fatalf("err = %v", err)
	}
	if strings.Contains(err.Error(), "  feature") {
		t.Fatalf("stderr not trimmed: %q", err.Error())
	}
}

func TestResolve_AkmRootRefusalEmptyStderr(t *testing.T) {
	clearEnv(t)
	stubAkm(t, "exit 2")
	_, err := Resolve(t.TempDir())
	if !errors.Is(err, ErrRefused) || !strings.Contains(err.Error(), "AKM access refused") {
		t.Fatalf("err = %v", err)
	}
}

func TestResolve_AkmRootMissing(t *testing.T) {
	clearEnv(t)
	stubAkm(t, "")
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".obsidian"))
	got, err := Resolve(d)
	if err != nil || got != d {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestResolve_AkmRootTimeout(t *testing.T) {
	clearEnv(t)
	old := akmTimeout
	akmTimeout = 300 * time.Millisecond
	t.Cleanup(func() { akmTimeout = old })
	stubAkm(t, "sleep 6")
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".moxide.toml"))
	start := time.Now()
	got, err := Resolve(d)
	if err != nil || got != d {
		t.Fatalf("got %q, %v", got, err)
	}
	if time.Since(start) > 3*time.Second {
		t.Fatalf("timeout not enforced: %v", time.Since(start))
	}
}

func TestResolve_AkmRootNoDocs(t *testing.T) {
	clearEnv(t)
	root := real(t, t.TempDir())
	touch(t, filepath.Join(root, ".obsidian"))
	stubAkm(t, "echo "+root)
	got, err := Resolve(root)
	if err != nil || got != root {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestResolve_AkmRootOtherFailureFallsThrough(t *testing.T) {
	clearEnv(t)
	stubAkm(t, "echo boom >&2; exit 1")
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".obsidian"))
	got, err := Resolve(d)
	if err != nil || got != d {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestResolve_NonexistentCwdNoError(t *testing.T) {
	clearEnv(t)
	stubAkm(t, "exit 1")
	base := real(t, t.TempDir())
	touch(t, filepath.Join(base, ".obsidian"))
	got, err := Resolve(filepath.Join(base, "no", "such"))
	if err != nil || got != base {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestResolve_EmptyCwdUsesProcessCwd(t *testing.T) {
	clearEnv(t)
	stubAkm(t, "exit 1")
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".obsidian"))
	t.Chdir(d)
	got, err := Resolve("")
	if err != nil || got != d {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestDetect_WikiRootSet(t *testing.T) {
	d := real(t, t.TempDir())
	t.Setenv("WIKI_ROOT", d)
	got, err := Detect(t.TempDir())
	if err != nil || got != d {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestDetect_WikiRootMissing(t *testing.T) {
	// a marker exists upward, but WIKI_ROOT must win with no further search
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".obsidian"))
	t.Setenv("WIKI_ROOT", filepath.Join(d, "gone"))
	_, err := Detect(d)
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("err = %v", err)
	}
}

func TestDetect_WalkUp(t *testing.T) {
	clearEnv(t)
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".moxide.toml"))
	sub := mkdir(t, filepath.Join(d, "a", "b", "c"))
	got, err := Detect(sub)
	if err != nil || got != d {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestDetect_BFSDepth4(t *testing.T) {
	clearEnv(t)
	d := real(t, t.TempDir())
	m := filepath.Join(d, "a", "b", "c", "d")
	touch(t, filepath.Join(m, ".obsidian"))
	got, err := Detect(d)
	if err != nil || got != m {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestDetect_BFSDepth5NotFound(t *testing.T) {
	clearEnv(t)
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, "a", "b", "c", "d", "e", ".obsidian"))
	_, err := Detect(d)
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("err = %v", err)
	}
}

func TestDetect_BFSShallowestWins(t *testing.T) {
	clearEnv(t)
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, "a", "b", "c", ".obsidian"))
	touch(t, filepath.Join(d, "z", ".obsidian"))
	got, err := Detect(d)
	if err != nil || got != filepath.Join(d, "z") {
		t.Fatalf("got %q, %v", got, err)
	}
}

func TestDetect_SkipsDotDirs(t *testing.T) {
	clearEnv(t)
	d := real(t, t.TempDir())
	touch(t, filepath.Join(d, ".hidden", ".obsidian"))
	_, err := Detect(d)
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("err = %v", err)
	}
}

func TestDetect_UnreadableDirSkipped(t *testing.T) {
	clearEnv(t)
	if os.Geteuid() == 0 {
		t.Skip("root ignores permissions")
	}
	d := real(t, t.TempDir())
	locked := mkdir(t, filepath.Join(d, "a", "locked"))
	if err := os.Chmod(locked, 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.Chmod(locked, 0o755) })
	touch(t, filepath.Join(d, "b", ".obsidian"))
	got, err := Detect(d)
	if err != nil || got != filepath.Join(d, "b") {
		t.Fatalf("got %q, %v", got, err)
	}
}
