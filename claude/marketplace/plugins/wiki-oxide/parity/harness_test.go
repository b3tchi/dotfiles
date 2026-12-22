package parity

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// serverSlots bounds concurrently running servers: this suite also runs on
// a phone (8 cores, ~7 GB), and each python server plus its markdown-oxide
// children costs ~100+ MB.
var serverSlots = make(chan struct{}, 3)

// goServer is the Go server binary built by TestMain, used when
// WIKI_OXIDE_CMD is unset.
var goServer string

func TestMain(m *testing.M) {
	code := 1
	func() {
		if strings.TrimSpace(os.Getenv("WIKI_OXIDE_CMD")) == "" {
			dir, err := os.MkdirTemp("", "wiki-oxide-parity-")
			if err != nil {
				fmt.Fprintln(os.Stderr, err)
				return
			}
			defer os.RemoveAll(dir)
			goServer = filepath.Join(dir, "wiki-oxide")
			build := exec.Command("go", "build", "-o", goServer, "..")
			build.Stdout, build.Stderr = os.Stderr, os.Stderr
			if err := build.Run(); err != nil {
				fmt.Fprintln(os.Stderr, "building the Go server:", err)
				return
			}
		}
		code = m.Run()
	}()
	os.Exit(code)
}

// serverCmd returns the server command line: WIKI_OXIDE_CMD when set (e.g.
// "uv run --quiet --script /abs/server.py", server.py taken from git history
// at ce24d847, see parity_test.go), else the Go binary built by TestMain.
func serverCmd(t testing.TB) []string {
	t.Helper()
	if line := strings.TrimSpace(os.Getenv("WIKI_OXIDE_CMD")); line != "" {
		return strings.Fields(line)
	}
	return []string{goServer}
}

func needMarkdownOxide(t testing.TB) {
	t.Helper()
	if _, err := exec.LookPath("markdown-oxide"); err != nil {
		t.Skip("markdown-oxide not installed")
	}
}

func needRg(t testing.TB) {
	t.Helper()
	if _, err := exec.LookPath("rg"); err != nil {
		t.Skip("rg not installed")
	}
}

// opts configures one server launch.
type opts struct {
	Dir      string   // launch cwd (a vault, except in the outside-vault test)
	Env      []string // extra KEY=VAL entries
	PathDirs []string // dirs put first on PATH (stubs)
}

// buildEnv returns the server environment: the parent's, minus WIKI_ROOT,
// with a hermetic default akm-root stub (exit 1: "no AKM workspace") ahead
// of the real one so results never depend on where TMPDIR sits in git.
func buildEnv(t testing.TB, o opts) []string {
	t.Helper()
	pathDirs := o.PathDirs
	hasAkm := false
	for _, d := range pathDirs {
		if _, err := os.Stat(filepath.Join(d, "akm-root")); err == nil {
			hasAkm = true
		}
	}
	if !hasAkm {
		pathDirs = append(append([]string{}, pathDirs...), StubAkmRoot(t, "exit 1"))
	}
	var env []string
	for _, kv := range os.Environ() {
		if strings.HasPrefix(kv, "WIKI_ROOT=") || strings.HasPrefix(kv, "PATH=") {
			continue
		}
		env = append(env, kv)
	}
	env = append(env, "PATH="+strings.Join(append(pathDirs, os.Getenv("PATH")), string(os.PathListSeparator)))
	return append(env, o.Env...)
}

// srv is a running server under test.
type srv struct {
	t    testing.TB
	sess *mcp.ClientSession
	pid  int
}

// start launches the server named by WIKI_OXIDE_CMD over stdio.
func start(t *testing.T, o opts) *srv {
	t.Helper()
	argv := serverCmd(t)
	serverSlots <- struct{}{}
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Dir = o.Dir
	cmd.Env = buildEnv(t, o)
	client := mcp.NewClient(&mcp.Implementation{Name: "parity", Version: "1"}, nil)
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	sess, err := client.Connect(ctx, &mcp.CommandTransport{Command: cmd}, nil)
	if err != nil {
		<-serverSlots
		t.Fatalf("connect to server %v: %v", argv, err)
	}
	s := &srv{t: t, sess: sess, pid: cmd.Process.Pid}
	t.Cleanup(func() {
		// Record the markdown-oxide descendants we started before closing,
		// then make sure none outlive the test.
		kids := descendants(s.pid, "markdown-oxide")
		sess.Close()
		for _, p := range kids {
			if commOf(p) == "markdown-oxide" {
				syscall.Kill(p, syscall.SIGKILL)
			}
		}
		<-serverSlots
	})
	return s
}

// callRaw invokes a tool and returns the undecoded result.
func (s *srv) callRaw(tool string, args map[string]any) *mcp.CallToolResult {
	s.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	res, err := s.sess.CallTool(ctx, &mcp.CallToolParams{Name: tool, Arguments: args})
	if err != nil {
		s.t.Fatalf("CallTool %s: %v", tool, err)
	}
	return res
}

// call invokes a tool and returns its decoded JSON result: the
// structuredContent "result" value when the tool declares an output
// schema, else the JSON text of the first content item (dict returns).
func (s *srv) call(tool string, args map[string]any) any {
	s.t.Helper()
	res := s.callRaw(tool, args)
	if res.IsError {
		s.t.Fatalf("CallTool %s: IsError result: %+v", tool, res.Content)
	}
	return decodeResult(s.t, tool, res)
}

func decodeResult(t testing.TB, tool string, res *mcp.CallToolResult) any {
	t.Helper()
	if sc, ok := res.StructuredContent.(map[string]any); ok {
		if v, ok := sc["result"]; ok && len(sc) == 1 {
			return v
		}
		return sc
	}
	if res.StructuredContent != nil {
		// Typed (non-map) structured content: re-decode through JSON.
		b, _ := json.Marshal(res.StructuredContent)
		var m map[string]any
		if json.Unmarshal(b, &m) == nil {
			if v, ok := m["result"]; ok && len(m) == 1 {
				return v
			}
			return m
		}
	}
	if len(res.Content) == 0 {
		t.Fatalf("%s: no structured content and no content", tool)
	}
	tc, ok := res.Content[0].(*mcp.TextContent)
	if !ok {
		t.Fatalf("%s: first content is %T, want text", tool, res.Content[0])
	}
	var v any
	if err := json.Unmarshal([]byte(tc.Text), &v); err != nil {
		t.Fatalf("%s: content text is not JSON: %q", tool, tc.Text)
	}
	return v
}

// norm round-trips v through JSON so ints, structs and maps compare as the
// decoded wire form.
func norm(t testing.TB, v any) any {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	var out any
	if err := json.Unmarshal(b, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

// eq asserts the full decoded JSON value equals want.
func eq(t testing.TB, got, want any) {
	t.Helper()
	g, w := norm(t, got), norm(t, want)
	if !reflect.DeepEqual(g, w) {
		gb, _ := json.MarshalIndent(g, "", "  ")
		wb, _ := json.MarshalIndent(w, "", "  ")
		t.Fatalf("result mismatch\n got: %s\nwant: %s", gb, wb)
	}
}

// m is shorthand for a JSON object.
type m = map[string]any

// descendants returns pids below root (any depth) whose comm equals comm.
func descendants(root int, comm string) []int {
	ents, err := os.ReadDir("/proc")
	if err != nil {
		return nil
	}
	parent := map[int]int{}
	for _, e := range ents {
		pid, err := strconv.Atoi(e.Name())
		if err != nil {
			continue
		}
		b, err := os.ReadFile("/proc/" + e.Name() + "/stat")
		if err != nil {
			continue
		}
		i := bytes.LastIndexByte(b, ')')
		if i < 0 {
			continue
		}
		f := strings.Fields(string(b[i+1:]))
		if len(f) < 2 {
			continue
		}
		pp, _ := strconv.Atoi(f[1])
		parent[pid] = pp
	}
	var out []int
	for pid := range parent {
		for p, n := pid, 0; p > 1 && n < 64; p, n = parent[p], n+1 {
			if p == root && pid != root {
				if commOf(pid) == comm {
					out = append(out, pid)
				}
				break
			}
		}
	}
	return out
}

func commOf(pid int) string {
	b, err := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/comm")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}
