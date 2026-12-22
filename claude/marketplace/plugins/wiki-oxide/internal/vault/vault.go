// Package vault resolves the wiki vault root for a tool call. It ports
// _resolve_call_vault / _detect_vault from the python server.
package vault

import (
	"bytes"
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

var markers = []string{".moxide.toml", ".obsidian"}

const descendMaxDepth = 4

// akmTimeout bounds the akm-root helper call (python: timeout=5).
var akmTimeout = 5 * time.Second

var (
	// ErrRefused wraps the akm-root exit-2 refusal; the message is the
	// helper's trimmed stderr, or "AKM access refused" when empty.
	ErrRefused = errors.New("AKM access refused")
	// ErrNotFound means no vault could be detected.
	ErrNotFound = errors.New("not found")
)

type refusal struct{ msg string }

func (r *refusal) Error() string { return r.msg }
func (r *refusal) Unwrap() error { return ErrRefused }

// resolve mimics python's non-strict Path.resolve(): absolute, symlinks
// resolved for the longest existing prefix, never an error.
func resolve(p string) string {
	abs, err := filepath.Abs(p)
	if err != nil {
		return filepath.Clean(p)
	}
	rest := ""
	cur := abs
	for {
		if r, err := filepath.EvalSymlinks(cur); err == nil {
			return filepath.Join(r, rest)
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			return abs
		}
		rest = filepath.Join(filepath.Base(cur), rest)
		cur = parent
	}
}

func exists(p string) bool {
	_, err := os.Stat(p)
	return err == nil
}

func hasMarker(d string) bool {
	for _, m := range markers {
		if exists(filepath.Join(d, m)) {
			return true
		}
	}
	return false
}

func walkUp(start string) (string, bool) {
	for d := start; ; d = filepath.Dir(d) {
		if hasMarker(d) {
			return d, true
		}
		if filepath.Dir(d) == d {
			return "", false
		}
	}
}

func walkDown(start string) (string, bool) {
	type item struct {
		dir   string
		depth int
	}
	queue := []item{{start, 0}}
	for len(queue) > 0 {
		it := queue[0]
		queue = queue[1:]
		if hasMarker(it.dir) {
			return it.dir, true
		}
		if it.depth >= descendMaxDepth {
			continue
		}
		entries, err := os.ReadDir(it.dir)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if strings.HasPrefix(e.Name(), ".") {
				continue
			}
			child := filepath.Join(it.dir, e.Name())
			if fi, err := os.Stat(child); err == nil && fi.IsDir() {
				queue = append(queue, item{child, it.depth + 1})
			}
		}
	}
	return "", false
}

func startDir(cwd string) string {
	if cwd == "" {
		wd, err := os.Getwd()
		if err != nil {
			return "."
		}
		return wd
	}
	return resolve(cwd)
}

// Detect finds the vault by WIKI_ROOT, else a marker walk up then BFS down.
func Detect(cwd string) (string, error) {
	return detect(startDir(cwd))
}

func detect(start string) (string, error) {
	if env := os.Getenv("WIKI_ROOT"); env != "" {
		p := resolve(env)
		if exists(p) {
			return p, nil
		}
		return "", ErrNotFound
	}
	if d, ok := walkUp(start); ok {
		return resolve(d), nil
	}
	if d, ok := walkDown(start); ok {
		return resolve(d), nil
	}
	return "", ErrNotFound
}

// Resolve resolves the vault for one tool call: akm-root first, then Detect.
func Resolve(cwd string) (string, error) {
	start := startDir(cwd)

	ctx, cancel := context.WithTimeout(context.Background(), akmTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "akm-root")
	cmd.Dir = start
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	cmd.WaitDelay = 200 * time.Millisecond // don't hang on orphaned children holding the pipes
	err := cmd.Run()

	var ee *exec.ExitError
	switch {
	case err == nil:
		if p := strings.TrimSpace(stdout.String()); p != "" {
			docs := resolve(filepath.Join(p, "docs"))
			if exists(docs) {
				return docs, nil
			}
		}
	case errors.As(err, &ee) && ctx.Err() == nil && ee.ExitCode() == 2:
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = "AKM access refused"
		}
		return "", &refusal{msg}
	}
	return detect(start)
}
