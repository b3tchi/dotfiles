package parity

import (
	"os"
	"strings"
	"syscall"
	"testing"
	"time"
)

// The server must not outlive itself through its markdown-oxide children,
// however it ends (dotfiles-uxvk). The python server leaked them (quirk 5
// in the suite header), so these run against the Go server only.

func needGoServer(t *testing.T) {
	t.Helper()
	if strings.Contains(os.Getenv("WIKI_OXIDE_CMD"), "server.py") {
		t.Skip("the python server leaves its markdown-oxide child behind (quirk 5); Go-only check")
	}
}

// lspChildren starts a server, makes it spawn its markdown-oxide child and
// returns the server and that child's pid.
func lspChildren(t *testing.T) (*srv, []int) {
	t.Helper()
	needMarkdownOxide(t)
	needGoServer(t)
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	s.call("wiki_search", m{"query": "alpha", "cwd": v})
	kids := descendants(s.pid, "markdown-oxide")
	if len(kids) != 1 {
		t.Fatalf("want exactly 1 markdown-oxide child of the server, got %v", kids)
	}
	// The harness's own cleanup finds children through the server, which
	// these tests end first: kill the recorded child here if the fix failed.
	t.Cleanup(func() {
		for _, p := range kids {
			if commOf(p) == "markdown-oxide" {
				syscall.Kill(p, syscall.SIGKILL)
			}
		}
	})
	return s, kids
}

// assertGone waits up to 3 s for every pid to be dead (or a zombie).
func assertGone(t *testing.T, how string, pids []int) {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for _, p := range pids {
		for !deadOrZombie(p) && time.Now().Before(deadline) {
			time.Sleep(50 * time.Millisecond)
		}
		if !deadOrZombie(p) {
			t.Errorf("after %s, markdown-oxide %d is still running", how, p)
		}
	}
}

func TestLSPChildEndsWithServer_StdinClosed(t *testing.T) {
	t.Parallel()
	s, kids := lspChildren(t)
	s.sess.Close() // stdin EOF: how Claude Code ends a session
	assertGone(t, "stdin closed", kids)
}

func TestLSPChildEndsWithServer_SIGTERM(t *testing.T) {
	t.Parallel()
	s, kids := lspChildren(t)
	syscall.Kill(s.pid, syscall.SIGTERM) // our own server, started above
	assertGone(t, "SIGTERM", kids)
}

func TestLSPChildEndsWithServer_SIGKILL(t *testing.T) {
	t.Parallel()
	s, kids := lspChildren(t)
	syscall.Kill(s.pid, syscall.SIGKILL) // our own server, started above
	assertGone(t, "SIGKILL", kids)
}
