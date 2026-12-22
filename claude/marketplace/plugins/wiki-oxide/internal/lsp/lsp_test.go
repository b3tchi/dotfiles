package lsp

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// ---- fake LSP server: this test binary re-executed as a child ----------

func fakeWrite(w io.Writer, v any) {
	b, _ := json.Marshal(v)
	fmt.Fprintf(w, "Content-Length: %d\r\n\r\n%s", len(b), b)
}

func fakeRead(r *bufio.Reader) (map[string]any, bool) {
	length := 0
	for {
		line, err := r.ReadString('\n')
		if err != nil {
			return nil, false
		}
		line = strings.TrimRight(line, "\r\n")
		if line == "" {
			break
		}
		if k, v, _ := strings.Cut(line, ":"); strings.EqualFold(k, "content-length") {
			length, _ = strconv.Atoi(strings.TrimSpace(v))
		}
	}
	body := make([]byte, length)
	if _, err := io.ReadFull(r, body); err != nil {
		return nil, false
	}
	var m map[string]any
	_ = json.Unmarshal(body, &m)
	return m, true
}

func TestHelperProcess(t *testing.T) {
	if os.Getenv("FAKE_LSP") != "1" {
		return
	}
	mode := os.Getenv("FAKE_MODE")
	logf, _ := os.OpenFile(os.Getenv("FAKE_LOG"), os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	in := bufio.NewReader(os.Stdin)
	out := os.Stdout
	var wmu sync.Mutex
	reply := func(id any, result any) {
		wmu.Lock()
		defer wmu.Unlock()
		fakeWrite(out, map[string]any{"jsonrpc": "2.0", "id": id, "result": result})
	}
	for {
		m, ok := fakeRead(in)
		if !ok {
			os.Exit(0)
		}
		line, _ := json.Marshal(m)
		fmt.Fprintf(logf, "%s\n", line)
		method, _ := m["method"].(string)
		id := m["id"]
		if id == nil {
			continue
		}
		switch method {
		case "initialize":
			reply(id, map[string]any{"capabilities": map[string]any{}})
		case "workspace/symbol":
			q, _ := m["params"].(map[string]any)["query"].(string)
			switch mode {
			case "exit":
				os.Exit(0)
			case "late":
				go func() { time.Sleep(300 * time.Millisecond); reply(id, []any{map[string]any{"name": q}}) }()
			case "echo":
				go func() {
					n, _ := strconv.Atoi(q)
					time.Sleep(time.Duration(n%5) * 5 * time.Millisecond)
					reply(id, []any{map[string]any{"name": q}})
				}()
			case "autoreply":
				fakeWrite(out, map[string]any{"jsonrpc": "2.0", "id": 100, "method": "client/registerCapability", "params": map[string]any{}})
				fakeWrite(out, map[string]any{"jsonrpc": "2.0", "id": 101, "method": "workspace/configuration",
					"params": map[string]any{"items": []any{map[string]any{}, map[string]any{}, map[string]any{}}}})
				got := map[float64]any{}
				for len(got) < 2 {
					r, ok := fakeRead(in)
					if !ok {
						os.Exit(0)
					}
					rid, _ := r["id"].(float64)
					got[rid] = r["result"]
					b, _ := json.Marshal(r)
					fmt.Fprintf(logf, "%s\n", b)
				}
				cfg, _ := got[101].([]any)
				_, hasReg := got[100]
				name := "ok"
				if len(cfg) != 3 || cfg[0] != nil || !hasReg || got[100] != nil {
					name = "bad"
				}
				reply(id, []any{map[string]any{"name": name}})
			case "framing":
				wmu.Lock()
				fmt.Fprint(out, "Content-Length: 9\r\n\r\n{not json")                                                       // malformed body
				fakeWrite(out, map[string]any{"jsonrpc": "2.0", "method": "window/logMessage", "params": map[string]any{}}) // no id
				b, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "result": []any{map[string]any{"name": "split"}}})
				fmt.Fprintf(out, "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\nContent-Length: %d\r\n\r\n", len(b))
				for i := 0; i < len(b); i += 7 {
					end := min(i+7, len(b))
					out.Write(b[i:end])
					time.Sleep(2 * time.Millisecond)
				}
				wmu.Unlock()
			default:
				reply(id, []any{map[string]any{"name": q}})
			}
		case "textDocument/references":
			reply(id, []any{map[string]any{"uri": "file:///x.md"}})
		}
	}
}

// helper wires a client/pool to the fake.
func fakeArgv() []string { return []string{os.Args[0], "-test.run=TestHelperProcess", "--"} }

func fakeEnv(t *testing.T, mode string) (logPath string) {
	t.Helper()
	logPath = filepath.Join(t.TempDir(), "log")
	t.Setenv("GORACE", "atexit_sleep_ms=0") // race-built child otherwise lingers 1s at exit
	t.Setenv("FAKE_LSP", "1")
	t.Setenv("FAKE_MODE", mode)
	t.Setenv("FAKE_LOG", logPath)
	return logPath
}

func newClient(t *testing.T, mode string) (*Client, string, string) {
	t.Helper()
	logPath := fakeEnv(t, mode)
	vault := t.TempDir()
	c, err := Start(vault, fakeArgv())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.Kill)
	return c, vault, logPath
}

func logged(t *testing.T, path string) []map[string]any {
	t.Helper()
	b, _ := os.ReadFile(path)
	var out []map[string]any
	for _, l := range strings.Split(strings.TrimSpace(string(b)), "\n") {
		var m map[string]any
		if json.Unmarshal([]byte(l), &m) == nil {
			out = append(out, m)
		}
	}
	return out
}

func methods(msgs []map[string]any) []string {
	var out []string
	for _, m := range msgs {
		if s, ok := m["method"].(string); ok {
			out = append(out, s)
		}
	}
	return out
}

func firstName(t *testing.T, syms []map[string]any) string {
	t.Helper()
	if len(syms) != 1 {
		t.Fatalf("want 1 symbol, got %v", syms)
	}
	return syms[0]["name"].(string)
}

// ---- tests --------------------------------------------------------------

func TestHandshake(t *testing.T) {
	c, vault, lp := newClient(t, "")
	if got := firstName(t, mustSym(t, c, "q")); got != "q" {
		t.Fatal(got)
	}
	msgs := logged(t, lp)
	init := msgs[0]
	if init["method"] != "initialize" {
		t.Fatalf("first message %v", init)
	}
	p := init["params"].(map[string]any)
	if p["rootUri"] != "file://"+vault || p["processId"] != nil {
		t.Fatalf("params %v", p)
	}
	wf := p["workspaceFolders"].([]any)
	if len(wf) != 1 || wf[0].(map[string]any)["name"] != filepath.Base(vault) {
		t.Fatalf("folders %v", wf)
	}
	if len(p["capabilities"].(map[string]any)) != 0 {
		t.Fatal("capabilities not empty")
	}
	if ms := methods(msgs); ms[1] != "initialized" {
		t.Fatalf("methods %v", ms)
	}
}

func mustSym(t *testing.T, c *Client, q string) []map[string]any {
	t.Helper()
	s, err := c.WorkspaceSymbol(q)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestFraming_SplitBody(t *testing.T) {
	c, _, _ := newClient(t, "framing")
	if got := firstName(t, mustSym(t, c, "q")); got != "split" {
		t.Fatal(got)
	}
}

func TestFraming_ExtraHeaders(t *testing.T) { // Content-Type precedes Content-Length in "framing"
	c, _, _ := newClient(t, "framing")
	mustSym(t, c, "a")
	mustSym(t, c, "b") // stream still in sync for a second message
}

func TestFraming_MalformedJSONSkipped(t *testing.T) {
	c, _, _ := newClient(t, "framing")
	if len(mustSym(t, c, "q")) != 1 { // garbage + id-less notification came first
		t.Fatal("response lost behind malformed body")
	}
}

func TestAutoReply(t *testing.T) { // fake blocks until it gets both replies
	c, _, lp := newClient(t, "autoreply")
	c.timeout = 2 * time.Second
	if got := firstName(t, mustSym(t, c, "q")); got != "ok" {
		t.Fatalf("auto-replies wrong: %s", got)
	}
	_ = lp
}

func TestReferences_NoDidClose(t *testing.T) {
	c, vault, lp := newClient(t, "")
	note := filepath.Join(vault, "n.md")
	os.WriteFile(note, []byte("# n\nbody é\n"), 0o644)
	uri := "file://" + note
	for i := 0; i < 2; i++ {
		res, err := c.References(uri, note)
		if err != nil || len(res) != 1 {
			t.Fatalf("%v %v", res, err)
		}
	}
	msgs := logged(t, lp)
	for _, m := range methods(msgs) {
		if m == "textDocument/didClose" {
			t.Fatal("didClose sent")
		}
	}
	var opens, refs int
	for _, m := range msgs {
		p, _ := m["params"].(map[string]any)
		switch m["method"] {
		case "textDocument/didOpen":
			opens++
			td := p["textDocument"].(map[string]any)
			if td["text"] != "# n\nbody é\n" || td["uri"] != uri || td["languageId"] != "markdown" {
				t.Fatalf("didOpen %v", td)
			}
		case "textDocument/references":
			refs++
			pos := p["position"].(map[string]any)
			if pos["line"] != float64(1) || pos["character"] != float64(0) ||
				p["context"].(map[string]any)["includeDeclaration"] != false {
				t.Fatalf("refs params %v", p)
			}
		}
	}
	if opens != 2 || refs != 2 {
		t.Fatalf("opens=%d refs=%d", opens, refs)
	}
}

func TestNudge(t *testing.T) {
	old := nudgeSleep
	nudgeSleep = time.Millisecond
	defer func() { nudgeSleep = old }()
	c, vault, lp := newClient(t, "")
	if err := c.Nudge(vault); err != nil { // empty vault
		t.Fatal(err)
	}
	mustSym(t, c, "sync")
	for _, m := range methods(logged(t, lp)) {
		if m == "workspace/didChangeWatchedFiles" {
			t.Fatal("sent for empty vault")
		}
	}
	os.MkdirAll(filepath.Join(vault, "sub"), 0o755)
	os.WriteFile(filepath.Join(vault, "a.md"), nil, 0o644)
	os.WriteFile(filepath.Join(vault, "sub", "b.md"), nil, 0o644)
	os.WriteFile(filepath.Join(vault, "c.txt"), nil, 0o644)
	if err := c.Nudge(vault); err != nil {
		t.Fatal(err)
	}
	mustSym(t, c, "sync")
	for _, m := range logged(t, lp) {
		if m["method"] == "workspace/didChangeWatchedFiles" {
			ch := m["params"].(map[string]any)["changes"].([]any)
			if len(ch) != 2 || ch[0].(map[string]any)["type"] != float64(2) {
				t.Fatalf("changes %v", ch)
			}
			return
		}
	}
	t.Fatal("no didChangeWatchedFiles")
}

func TestNudge_Sleeps(t *testing.T) {
	c, vault, _ := newClient(t, "")
	os.WriteFile(filepath.Join(vault, "a.md"), nil, 0o644)
	start := time.Now()
	c.Nudge(vault)
	if time.Since(start) < 450*time.Millisecond {
		t.Fatal("no 0.5s sleep after nudge")
	}
}

func TestTimeout_LateResponseDropped(t *testing.T) {
	c, _, _ := newClient(t, "late")
	c.timeout = 100 * time.Millisecond
	if _, err := c.WorkspaceSymbol("slow"); !errors.Is(err, ErrTimeout) {
		t.Fatalf("want ErrTimeout, got %v", err)
	}
	if IsStale(ErrTimeout) {
		t.Fatal("timeout is not stale")
	}
	time.Sleep(400 * time.Millisecond) // late reply arrives
	c.mu.Lock()
	n := len(c.pending)
	c.mu.Unlock()
	if n != 0 {
		t.Fatalf("pending leak: %d", n)
	}
	c.timeout = 2 * time.Second
	if got := firstName(t, mustSym(t, c, "next")); got != "next" {
		t.Fatal(got)
	}
}

func TestChildExit_FailsPending(t *testing.T) {
	c, _, _ := newClient(t, "exit")
	start := time.Now()
	_, err := c.WorkspaceSymbol("q")
	if !IsStale(err) {
		t.Fatalf("want stale error, got %v", err)
	}
	if time.Since(start) > time.Second {
		t.Fatalf("took %s, should fail promptly", time.Since(start))
	}
	// writes to the dead child also stale
	if _, err := c.WorkspaceSymbol("again"); !IsStale(err) {
		t.Fatalf("write to dead child: %v", err)
	}
	if c.Alive() {
		t.Fatal("still alive")
	}
}

func TestConcurrentRequests_UniqueIDs(t *testing.T) {
	c, _, lp := newClient(t, "echo")
	var wg sync.WaitGroup
	for i := 0; i < 40; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			q := strconv.Itoa(i)
			s, err := c.WorkspaceSymbol(q)
			if err != nil || len(s) != 1 || s[0]["name"] != q {
				t.Errorf("q=%s got %v %v", q, s, err)
			}
		}()
	}
	wg.Wait()
	seen := map[float64]bool{}
	for _, m := range logged(t, lp) {
		if id, ok := m["id"].(float64); ok {
			if seen[id] {
				t.Fatalf("duplicate id %v", id)
			}
			seen[id] = true
		}
	}
	if len(seen) != 41 { // initialize + 40
		t.Fatalf("ids %d", len(seen))
	}
}

// ---- pool ---------------------------------------------------------------

func newPool(t *testing.T, mode string) (*Pool, string, *int) {
	t.Helper()
	fakeEnv(t, mode)
	n := 0
	p := NewPoolWith(func(cwd string) (*Client, error) {
		n++
		return Start(cwd, fakeArgv())
	})
	t.Cleanup(func() {
		p.mu.Lock()
		for _, c := range p.clients {
			c.Kill()
		}
		p.mu.Unlock()
	})
	return p, t.TempDir(), &n
}

func TestPool_ReusesAndResolves(t *testing.T) {
	p, vault, n := newPool(t, "")
	link := filepath.Join(t.TempDir(), "link")
	os.Symlink(vault, link)
	a, err := p.Get(vault)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := p.Get(link)
	if a != b || *n != 1 {
		t.Fatalf("not reused: n=%d", *n)
	}
}

func TestPool_RespawnAfterExit(t *testing.T) {
	p, vault, n := newPool(t, "")
	a, _ := p.Get(vault)
	a.Kill()
	select {
	case <-a.closed:
	case <-time.After(3 * time.Second):
		t.Fatal("child did not exit")
	}
	b, err := p.Get(vault)
	if err != nil || b == a || !b.Alive() || *n != 2 {
		t.Fatalf("no respawn: %v n=%d", err, *n)
	}
}

func TestPool_Evict(t *testing.T) {
	p, vault, _ := newPool(t, "")
	a, _ := p.Get(vault)
	p.Evict(vault)
	p.Evict(vault + "/nope") // absent: safe
	select {
	case <-a.closed:
	case <-time.After(3 * time.Second):
		t.Fatal("evicted client still alive")
	}
	if b, _ := p.Get(vault); b == a {
		t.Fatal("evicted client reused")
	}
}

func TestWithRetry_OnceOnStale(t *testing.T) {
	p, vault, n := newPool(t, "")
	var seen []*Client
	v, err := WithRetry(p, vault, func(c *Client) (string, error) {
		seen = append(seen, c)
		if len(seen) == 1 {
			return "", fmt.Errorf("write: %w", ErrClosed)
		}
		return "ok", nil
	})
	if err != nil || v != "ok" || len(seen) != 2 || seen[0] == seen[1] || *n != 2 {
		t.Fatalf("v=%q err=%v calls=%d spawns=%d", v, err, len(seen), *n)
	}
	// timeouts retry too
	calls := 0
	WithRetry(p, vault, func(c *Client) (int, error) {
		calls++
		if calls == 1 {
			return 0, ErrTimeout
		}
		return 1, nil
	})
	if calls != 2 {
		t.Fatalf("timeout calls=%d", calls)
	}
}

func TestWithRetry_GivesUpAfterOne(t *testing.T) {
	p, vault, _ := newPool(t, "")
	calls := 0
	_, err := WithRetry(p, vault, func(c *Client) (int, error) {
		calls++
		return 0, fmt.Errorf("try %d: %w", calls, ErrTimeout)
	})
	if calls != 2 || !errors.Is(err, ErrTimeout) || !strings.Contains(err.Error(), "try 2") {
		t.Fatalf("calls=%d err=%v", calls, err)
	}
	calls = 0
	_, err = WithRetry(p, vault, func(c *Client) (int, error) { calls++; return 0, fmt.Errorf("boom") })
	if calls != 1 || err == nil {
		t.Fatalf("non-stale retried: calls=%d", calls)
	}
}

func TestWithRetry_RealDeadChild(t *testing.T) {
	// first call finds the child exiting mid-request; retry spawns afresh
	// (fake still in exit mode, so the second also fails: exactly 2 spawns).
	p, vault, n := newPool(t, "exit")
	_, err := WithRetry(p, vault, func(c *Client) ([]map[string]any, error) { return c.WorkspaceSymbol("q") })
	if !IsStale(err) || *n != 2 {
		t.Fatalf("err=%v spawns=%d", err, *n)
	}
}

func TestPool_CloseKillsAll(t *testing.T) {
	p, vault, _ := newPool(t, "")
	a, _ := p.Get(vault)
	other := t.TempDir()
	b, err := p.Get(other)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	p.Close()
	for _, c := range []*Client{a, b} {
		select {
		case <-c.closed:
		default:
			t.Fatal("Close returned before a child exited")
		}
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Errorf("Close took %v", d)
	}
	p.Close() // idempotent
	if c, err := p.Get(vault); err != nil || c == a || !c.Alive() {
		t.Fatalf("Get after Close: %v", err) // a closed pool still serves
	}
}

func TestStart_ParentDeathSignal(t *testing.T) {
	fakeEnv(t, "")
	c, err := Start(t.TempDir(), fakeArgv())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Kill()
	if !hasDeathSignal(c.cmd) {
		t.Error("markdown-oxide is started without a parent-death signal")
	}
}
