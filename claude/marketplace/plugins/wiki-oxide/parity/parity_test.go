// Black-box MCP stdio parity suite for the wiki-oxide server.
//
// Run against any server with WIKI_OXIDE_CMD. With it unset the suite runs
// the Go binary built by TestMain.
//
// Python mode: server.py was deleted from the tree (sp053 Task 7). To run
// the suite against it, restore it from git history at the last commit that
// has it, ce24d847, into a scratch file:
//
//	git show ce24d847:claude/marketplace/plugins/wiki-oxide/server.py >/tmp/server.py
//	WIKI_OXIDE_CMD="uv run --quiet --script /tmp/server.py" go test ./parity/
//
// The server is spawned once per test over stdio (mcp.CommandTransport) and
// driven with ClientSession.CallTool; every scenario asserts the full decoded
// JSON result. With WIKI_OXIDE_CMD unset every test skips (no Go server yet).
//
// Each test is named after the python test in tests/ it replaces
// (TestDetectVault_Inside <- test_detect_vault.py::test_inside_vault, ...).
// Tests added beyond those 32 cover tool surface the python tests never
// reached from outside (wiki_read, wiki_preview, wiki_grep, error forms,
// akm-root, unicode paths). Dropped, with no outside view: the in-process
// pool tests test_pool_miss_then_hit and test_pool_two_vaults_two_clients
// (pool identity is only observable through the multi-vault and respawn
// tests below).
//
// Known python quirks asserted as-is (python is right until Task 7):
//   - wiki_search / wiki_references return LSP URIs percent-encoded
//     ("Notiz%20%C3%A4.md") while wiki_list / wiki_read / wiki_grep return
//     raw paths.
//   - wiki_tags' no-vault error says "no vault marker above <cwd>" while
//     wiki_root / wiki_list use the longer "no vault detected: ..." text.
//   - wiki_read of an absolute path outside the vault raises (isError).
package parity

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

const noVaultMsg = "no vault detected: run from a directory containing .moxide.toml or .obsidian, or set WIKI_ROOT"

// symPair is the two workspace symbols markdown-oxide reports for a note:
// the file itself and its first heading.
func symPair(vault, file, heading string) []any {
	p := filepath.Join(vault, file+".md")
	return []any{
		m{"name": file, "kind": "File", "path": p},
		m{"name": file + "#" + heading, "kind": "Key", "path": p},
	}
}

// sortPaths orders a result list of objects by path, line, then text: rg and
// LSP reply order across files is not stable, the contents are.
func sortPaths(t testing.TB, got any) []any {
	t.Helper()
	l, ok := norm(t, got).([]any)
	if !ok {
		t.Fatalf("want a list, got %T", got)
	}
	key := func(v any) string {
		o, _ := v.(map[string]any)
		return strings.Join([]string{
			asString(o["path"]), pad(o["line"]), pad(o["character"]), asString(o["text"]),
		}, "\x00")
	}
	sort.Slice(l, func(i, j int) bool { return key(l[i]) < key(l[j]) })
	return l
}

func asString(v any) string { s, _ := v.(string); return s }

func pad(v any) string {
	f, ok := v.(float64)
	if !ok {
		return "null"
	}
	return fmt.Sprintf("%06d", int(f))
}

// ---------- tools/list ----------

func TestToolsList(t *testing.T) {
	t.Parallel()
	s := start(t, opts{Dir: FixtureVault(t)})
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	lt, err := s.sess.ListTools(ctx, nil)
	if err != nil {
		t.Fatal(err)
	}
	type schema struct {
		props    []string
		required []string
	}
	want := map[string]schema{
		"wiki_root":       {[]string{"cwd"}, nil},
		"wiki_list":       {[]string{"cwd"}, nil},
		"wiki_search":     {[]string{"cwd", "query"}, []string{"query"}},
		"wiki_tags":       {[]string{"cwd", "prefix"}, nil},
		"wiki_grep":       {[]string{"cwd", "max_results", "pattern"}, []string{"pattern"}},
		"wiki_read":       {[]string{"cwd", "name"}, []string{"name"}},
		"wiki_preview":    {[]string{"cwd", "name"}, []string{"name"}},
		"wiki_references": {[]string{"cwd", "name"}, []string{"name"}},
	}
	got := map[string]schema{}
	defaults := map[string]any{}
	for _, tl := range lt.Tools {
		in, _ := norm(t, tl.InputSchema).(map[string]any)
		props, _ := in["properties"].(map[string]any)
		var sc schema
		for name, p := range props {
			sc.props = append(sc.props, name)
			if pm, ok := p.(map[string]any); ok {
				if d, ok := pm["default"]; ok && d != nil {
					defaults[tl.Name+"."+name] = d
				}
			}
		}
		req, _ := in["required"].([]any)
		for _, r := range req {
			sc.required = append(sc.required, asString(r))
		}
		sort.Strings(sc.props)
		sort.Strings(sc.required)
		got[tl.Name] = sc
	}
	if len(lt.Tools) != len(want) {
		t.Errorf("got %d tools, want %d", len(lt.Tools), len(want))
	}
	eq(t, map[string]any(toAny(got)), map[string]any(toAny(want)))
	// cwd is optional on every tool (never required); the two non-trivial
	// defaults are part of the contract. (cwd's null default is not
	// asserted: it has no portable schema form.)
	eq(t, defaults, m{"wiki_tags.prefix": "", "wiki_grep.max_results": 100})
}

func toAny[T any](in map[string]T) map[string]any {
	out := map[string]any{}
	for k, v := range in {
		out[k] = v
	}
	return out
}

// ---------- startup ----------

const startupMsg = "wiki-oxide: no vault detected.\n" +
	"Run from a directory containing a vault marker (.moxide.toml or .obsidian),\n" +
	"or set the WIKI_ROOT environment variable to an existing vault path.\n"

// runToExit starts the server and returns its exit code and stderr.
func runToExit(t *testing.T, o opts) (int, string) {
	t.Helper()
	argv := serverCmd(t)
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Dir = o.Dir
	cmd.Env = buildEnv(t, o)
	var stderr strings.Builder
	cmd.Stderr = &stderr
	done := make(chan error, 1)
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	pid := cmd.Process.Pid
	go func() { done <- cmd.Wait() }()
	select {
	case err := <-done:
		if ee, ok := err.(*exec.ExitError); ok {
			return ee.ExitCode(), stderr.String()
		}
		if err != nil {
			t.Fatal(err)
		}
		return 0, stderr.String()
	case <-time.After(30 * time.Second):
		syscall.Kill(pid, syscall.SIGKILL) // our own child
		t.Fatalf("server did not exit; stderr so far: %q", stderr.String())
		return -1, ""
	}
}

func TestStartupOutsideVault(t *testing.T) {
	t.Parallel()
	code, stderr := runToExit(t, opts{Dir: t.TempDir()})
	if code != 1 {
		t.Errorf("exit code = %d, want 1", code)
	}
	if !strings.Contains(stderr, startupMsg) {
		t.Errorf("stderr missing the no-vault message\n got: %q\nwant: %q", stderr, startupMsg)
	}
}

// ---------- vault detection (via wiki_root) ----------

func TestDetectVault_Inside(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_root", m{"cwd": v}), v)
}

func TestDetectVault_DeepInside(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	WriteFile(t, v, "sub/note.md", "# note\n")
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_root", m{"cwd": filepath.Join(v, "sub")}), v)
}

func TestDetectVault_OutsideAny(t *testing.T) {
	t.Parallel()
	s := start(t, opts{Dir: FixtureVault(t)})
	eq(t, s.call("wiki_root", m{"cwd": t.TempDir()}), "error: "+noVaultMsg)
}

func TestDetectVault_MonorepoSubVaultWins(t *testing.T) {
	t.Parallel()
	a, b := TwoVaults(t)
	s := start(t, opts{Dir: a})
	eq(t, s.call("wiki_root", m{"cwd": a}), a)
	eq(t, s.call("wiki_root", m{"cwd": b}), b)
}

func TestDetectVault_NestedDeepestWins(t *testing.T) {
	t.Parallel()
	outer := Resolved(t, t.TempDir())
	inner := filepath.Join(outer, "inner")
	Marker(t, outer)
	Marker(t, inner)
	WriteFile(t, outer, "other/x.md", "# x\n")
	s := start(t, opts{Dir: outer})
	eq(t, s.call("wiki_root", m{"cwd": inner}), inner)
	eq(t, s.call("wiki_root", m{"cwd": filepath.Join(outer, "other")}), outer)
}

// The python walk also descends up to 4 levels below cwd when nothing is
// found above it, skipping dot-directories.
func TestDetectVault_DescendsBelowCwd(t *testing.T) {
	t.Parallel()
	root := Resolved(t, t.TempDir())
	deep := filepath.Join(root, "p", "q", "vault")
	Marker(t, deep)
	hidden := t.TempDir()
	Marker(t, filepath.Join(hidden, ".h", "vault"))
	s := start(t, opts{Dir: deep})
	eq(t, s.call("wiki_root", m{"cwd": root}), deep)
	eq(t, s.call("wiki_root", m{"cwd": hidden}), "error: "+noVaultMsg)
}

// WIKI_ROOT pointing at a missing path: no vault, so the server refuses to
// start (the startup check honours WIKI_ROOT too).
func TestDetectVault_WikiRootEnvMissing(t *testing.T) {
	t.Parallel()
	code, stderr := runToExit(t, opts{
		Dir: FixtureVault(t),
		Env: []string{"WIKI_ROOT=" + filepath.Join(t.TempDir(), "nope")},
	})
	if code != 1 {
		t.Errorf("exit code = %d, want 1", code)
	}
	if !strings.Contains(stderr, startupMsg) {
		t.Errorf("stderr missing the no-vault message: %q", stderr)
	}
}

// WIKI_ROOT set to a real vault overrides the marker walk for every call.
func TestDetectVault_WikiRootEnvWins(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: t.TempDir(), Env: []string{"WIKI_ROOT=" + v}})
	eq(t, s.call("wiki_root", nil), v)
	eq(t, s.call("wiki_root", m{"cwd": t.TempDir()}), v)
	eq(t, s.call("wiki_list", nil), []any{"alpha.md", "beta.md", "gamma.md"})
}

// ---------- multi-vault ----------

func TestMultiVaultRoundTrip(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	a, b := TwoVaults(t)
	s := start(t, opts{Dir: a})
	eq(t, s.call("wiki_list", m{"cwd": a}), []any{"note-a.md"})
	eq(t, s.call("wiki_list", m{"cwd": b}), []any{"note-b.md"})
	eq(t, s.call("wiki_search", m{"query": "note", "cwd": a}), symPair(a, "note-a", "Note a"))
	eq(t, s.call("wiki_search", m{"query": "note", "cwd": b}), symPair(b, "note-b", "Note b"))
}

func TestWikiRootPicksCorrectVaultPerCall(t *testing.T) {
	t.Parallel()
	a, b := TwoVaults(t)
	s := start(t, opts{Dir: a})
	eq(t, s.call("wiki_root", m{"cwd": a}), a)
	eq(t, s.call("wiki_root", m{"cwd": b}), b)
}

func TestWikiSearchTwoVaultsNoCrossLeak(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	a, b := TwoVaults(t)
	s := start(t, opts{Dir: a})
	eq(t, s.call("wiki_search", m{"query": "note-a", "cwd": a}), symPair(a, "note-a", "Note a"))
	eq(t, s.call("wiki_search", m{"query": "note-a", "cwd": b}), []any{})
}

// ---------- regressions ----------

func TestCacheStaleness(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_search", m{"query": "delta", "cwd": v}), []any{})
	WriteFile(t, v, "delta.md", "# Delta\n\nFresh note.\n")
	time.Sleep(100 * time.Millisecond)
	eq(t, s.call("wiki_search", m{"query": "delta", "cwd": v}), symPair(v, "delta", "Delta"))
}

func TestHoverWedgeDoesNotHang(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	want := m{
		"name":      "alpha",
		"path":      filepath.Join(v, "alpha.md"),
		"preview":   "# Alpha\n\nRefers to [[beta]].\n\n#topic-a\n",
		"truncated": false,
		"backlinks": []any{},
	}
	begin := time.Now()
	for i := 0; i < 20; i++ {
		eq(t, s.call("wiki_preview", m{"name": "alpha", "cwd": v}), want)
	}
	if d := time.Since(begin); d > 10*time.Second {
		t.Fatalf("20 wiki_preview calls took %v, want < 10s", d)
	}
}

func TestPoolRespawnsAfterProcessDeath(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	want := symPair(v, "alpha", "Alpha")
	eq(t, s.call("wiki_search", m{"query": "alpha", "cwd": v}), want)
	old := descendants(s.pid, "markdown-oxide")
	if len(old) != 1 {
		t.Fatalf("want exactly 1 markdown-oxide child of the server, got %v", old)
	}
	syscall.Kill(old[0], syscall.SIGKILL) // our own server's child, recorded above
	for i := 0; i < 100 && !deadOrZombie(old[0]); i++ {
		time.Sleep(50 * time.Millisecond)
	}
	eq(t, s.call("wiki_search", m{"query": "alpha", "cwd": v}), want)
	var fresh []int
	for _, p := range descendants(s.pid, "markdown-oxide") {
		if p != old[0] {
			fresh = append(fresh, p)
		}
	}
	if len(fresh) != 1 {
		t.Errorf("want a new markdown-oxide child after the kill, got %v (old %d)", fresh, old[0])
	}
}

func deadOrZombie(pid int) bool {
	b, err := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/stat")
	if err != nil {
		return true
	}
	i := strings.LastIndexByte(string(b), ')')
	return i >= 0 && strings.HasPrefix(strings.TrimSpace(string(b[i+1:])), "Z")
}

// ---------- symlinked notes (rg --follow) ----------

// linkNote makes <v>/linked.md a symlink to a note outside the vault.
func linkNote(t *testing.T, v string) {
	t.Helper()
	real := WriteFile(t, t.TempDir(), "elsewhere/linked.md", "# Linked\n\nsymlinkmarker [[beta]]\n")
	if err := os.Symlink(real, filepath.Join(v, "linked.md")); err != nil {
		t.Fatal(err)
	}
}

func TestWikiGrepFollowsSymlinkedNotes(t *testing.T) {
	needRg(t)
	t.Parallel()
	v := FixtureVault(t)
	linkNote(t, v)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_grep", m{"pattern": "symlinkmarker", "cwd": v}), []any{
		m{"path": filepath.Join(v, "linked.md"), "line": 3, "text": "symlinkmarker [[beta]]"},
	})
}

func TestWikiPreviewBacklinksIncludeSymlinkedNotes(t *testing.T) {
	needRg(t)
	t.Parallel()
	v := FixtureVault(t)
	linkNote(t, v)
	s := start(t, opts{Dir: v})
	got := s.call("wiki_preview", m{"name": "beta", "cwd": v}).(map[string]any)
	got["backlinks"] = sortPaths(t, got["backlinks"])
	eq(t, got, m{
		"name":      "beta",
		"path":      filepath.Join(v, "beta.md"),
		"preview":   "# Beta\n\nBacklink target for alpha.\n\n#topic-b\n",
		"truncated": false,
		"backlinks": []any{
			m{"path": filepath.Join(v, "alpha.md"), "line": 3, "text": "Refers to [[beta]]."},
			m{"path": filepath.Join(v, "linked.md"), "line": 3, "text": "symlinkmarker [[beta]]"},
		},
	})
}

// ---------- explicit cwd ----------

func TestWikiRootWithExplicitCwd(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_root", m{"cwd": v}), v)
	eq(t, s.call("wiki_root", nil), v)
}

func TestWikiListWithExplicitCwd(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	WriteFile(t, v, "sub/deep.md", "# Deep\n")
	WriteFile(t, v, "notes.txt", "not markdown\n")
	other := FixtureVault(t)
	s := start(t, opts{Dir: other})
	eq(t, s.call("wiki_list", m{"cwd": v}), []any{"alpha.md", "beta.md", "gamma.md", "sub/deep.md"})
}

func TestWikiRootNoMarkerReturnsError(t *testing.T) {
	t.Parallel()
	s := start(t, opts{Dir: FixtureVault(t)})
	eq(t, s.call("wiki_root", m{"cwd": t.TempDir()}), "error: "+noVaultMsg)
}

// ---------- wiki_references ----------

func TestWikiReferencesFindsBacklinks(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_references", m{"name": "beta", "cwd": v}), []any{
		m{"path": filepath.Join(v, "alpha.md"), "line": 2, "character": 10},
	})
}

func TestWikiReferencesNoSelfLink(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	WriteFile(t, v, "alpha.md", "# Alpha\n\nRefers to [[beta]] and itself [[alpha]].\n")
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_references", m{"name": "alpha", "cwd": v}), []any{})
}

// ---------- rg must not be shelled to by LSP tools ----------

// rgGuard puts an rg wrapper first on PATH that logs each call. The control
// wiki_grep call proves the wrapper is live, so an empty log afterwards is
// meaningful.
func rgGuard(t *testing.T, v string, tool string, args m) {
	t.Helper()
	log := filepath.Join(t.TempDir(), "rg.log")
	s := start(t, opts{Dir: v, PathDirs: []string{StubRg(t, log)}})
	s.call("wiki_grep", m{"pattern": "Alpha", "cwd": v})
	if b, _ := os.ReadFile(log); len(b) == 0 {
		t.Fatal("control failed: rg wrapper not used by wiki_grep")
	}
	os.Truncate(log, 0)
	s.call(tool, args)
	if b, _ := os.ReadFile(log); len(b) != 0 {
		t.Fatalf("%s invoked ripgrep: %q", tool, b)
	}
}

func TestWikiReferencesNoRg(t *testing.T) {
	needMarkdownOxide(t)
	needRg(t)
	t.Parallel()
	v := FixtureVault(t)
	rgGuard(t, v, "wiki_references", m{"name": "beta", "cwd": v})
}

func TestWikiSearchNoRgInvocation(t *testing.T) {
	needMarkdownOxide(t)
	needRg(t)
	t.Parallel()
	v := FixtureVault(t)
	rgGuard(t, v, "wiki_search", m{"query": "alpha", "cwd": v})
}

func TestWikiTagsNoRg(t *testing.T) {
	needMarkdownOxide(t)
	needRg(t)
	t.Parallel()
	v := FixtureVault(t)
	rgGuard(t, v, "wiki_tags", m{"cwd": v})
}

// ---------- wiki_search ----------

func TestWikiSearchFindsNoteByName(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_search", m{"query": "alpha", "cwd": v}), symPair(v, "alpha", "Alpha"))
}

func TestWikiSearchFindsNoteByHeading(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_search", m{"query": "Beta", "cwd": v}), symPair(v, "beta", "Beta"))
}

// markdown-oxide matches fuzzily ("aa" hits "Alpha"); the contract is a
// case-insensitive substring, and "LPH" must not go case-sensitive upstream.
func TestWikiSearchIsSubstringNotFuzzy(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_search", m{"query": "aa", "cwd": v}), []any{})
	eq(t, s.call("wiki_search", m{"query": "LPH", "cwd": v}), symPair(v, "alpha", "Alpha"))
}

func TestWikiSearchEmptyQueryReturnsEmpty(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_search", m{"query": "", "cwd": v}), []any{})
	eq(t, s.call("wiki_search", m{"query": "  \t ", "cwd": v}), []any{})
}

func TestWikiSearchCapsAt50(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := EmptyVault(t)
	for i := 0; i < 60; i++ {
		WriteFile(t, v, "item-"+pad(float64(i))+".md", "# Item\n")
	}
	s := start(t, opts{Dir: v})
	got, _ := norm(t, s.call("wiki_search", m{"query": "item", "cwd": v})).([]any)
	if len(got) != 50 {
		t.Fatalf("got %d results, want 50", len(got))
	}
	for _, r := range got {
		o := r.(map[string]any)
		if len(o) != 3 || !strings.Contains(asString(o["name"]), "item-") ||
			!strings.HasPrefix(asString(o["path"]), v+"/item-") ||
			(o["kind"] != "File" && o["kind"] != "Key") {
			t.Fatalf("bad result element: %v", o)
		}
	}
}

func TestWikiSearchNoVaultReturnsError(t *testing.T) {
	t.Parallel()
	s := start(t, opts{Dir: FixtureVault(t)})
	cwd := t.TempDir()
	eq(t, s.call("wiki_search", m{"query": "x", "cwd": cwd}), []any{m{"error": "no vault marker above " + cwd}})
}

// ---------- wiki_tags ----------

func TestWikiTagsReturnsInlineTags(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := EmptyVault(t)
	WriteFile(t, v, "tagged.md", "# Tagged\n\nSome content with #planned and #urgent tags.\n")
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_tags", m{"cwd": v}), []any{"#planned", "#urgent"})
}

func TestWikiTagsEmptyVaultReturnsEmptyList(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := EmptyVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_tags", m{"cwd": v}), []any{})
}

func TestWikiTagsNoVaultReturnsError(t *testing.T) {
	t.Parallel()
	s := start(t, opts{Dir: FixtureVault(t)})
	cwd := t.TempDir()
	eq(t, s.call("wiki_tags", m{"cwd": cwd}), []any{"error: no vault marker above " + cwd})
}

func TestWikiTagsDropsHexColours(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	WriteFile(t, v, "colours.md",
		"# Colours\n\naccent #CB4B16 bg #fdf6e3 fg #000 alpha #11223344\n\n#cafe #v2\n")
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_tags", m{"cwd": v}), []any{"#cafe", "#topic-a", "#topic-b", "#v2"})
}

func TestWikiTagsReadsFrontmatterTags(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := EmptyVault(t)
	WriteFile(t, v, "flow.md", "---\ntags: [infra, '#vpn']\n---\n# Flow\n")
	WriteFile(t, v, "block.md", "---\ntags:\n  - project/akm\n  - draft\n---\n# Block\n")
	WriteFile(t, v, "string.md", "---\ntags: alpha, beta gamma\n---\n# String\n")
	WriteFile(t, v, "single.md", "---\ntag: solo\n---\n# Single\n#inline\n")
	WriteFile(t, v, "broken.md", "---\ntags: [unclosed\n---\n# Broken\n")
	WriteFile(t, v, "late.md", "# Late\n\n---\ntags: [notfrontmatter]\n---\n")
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_tags", m{"cwd": v}), []any{
		"#alpha", "#beta", "#draft", "#gamma", "#infra", "#inline",
		"#project/akm", "#solo", "#vpn",
	})
	eq(t, s.call("wiki_tags", m{"prefix": "pro", "cwd": v}), []any{"#project/akm"})
}

// ---------- wiki_grep / wiki_read / wiki_preview ----------

func TestWikiGrep(t *testing.T) {
	needRg(t)
	t.Parallel()
	v := FixtureVault(t)
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_grep", m{"pattern": "^# Alpha", "cwd": v}), []any{
		m{"path": filepath.Join(v, "alpha.md"), "line": 1, "text": "# Alpha"},
	})
	eq(t, s.call("wiki_grep", m{"pattern": "no-such-text-anywhere", "cwd": v}), []any{})
	// An invalid regex makes rg fail; the tool returns an empty list.
	eq(t, s.call("wiki_grep", m{"pattern": "[", "cwd": v}), []any{})
	// max_results caps the list (rg output within one file is ordered).
	WriteFile(t, v, "many.md", "hit 1\nhit 2\nhit 3\n")
	eq(t, s.call("wiki_grep", m{"pattern": "^hit", "max_results": 2, "cwd": v}), []any{
		m{"path": filepath.Join(v, "many.md"), "line": 1, "text": "hit 1"},
		m{"path": filepath.Join(v, "many.md"), "line": 2, "text": "hit 2"},
	})
}

func TestWikiRead(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	WriteFile(t, v, "notes/deep.md", "line one\nline two") // no trailing newline
	WriteFile(t, v, "dup/x.md", "x1\n")
	WriteFile(t, v, "dup2/x.md", "x2\n")
	WriteFile(t, v, "bad.md", "ok \xff end\n")
	s := start(t, opts{Dir: v})
	beta := m{
		"path": filepath.Join(v, "beta.md"), "relative": "beta.md",
		"content": "# Beta\n\nBacklink target for alpha.\n\n#topic-b\n", "lines": 6,
	}
	eq(t, s.call("wiki_read", m{"name": "beta", "cwd": v}), beta)
	eq(t, s.call("wiki_read", m{"name": "beta.md", "cwd": v}), beta)
	eq(t, s.call("wiki_read", m{"name": filepath.Join(v, "beta.md"), "cwd": v}), beta)
	deep := m{
		"path": filepath.Join(v, "notes/deep.md"), "relative": "notes/deep.md",
		"content": "line one\nline two", "lines": 2,
	}
	eq(t, s.call("wiki_read", m{"name": "notes/deep.md", "cwd": v}), deep)
	eq(t, s.call("wiki_read", m{"name": "deep", "cwd": v}), deep)                         // unique basename anywhere
	eq(t, s.call("wiki_read", m{"name": "x", "cwd": v}), m{"error": "note not found: x"}) // ambiguous
	eq(t, s.call("wiki_read", m{"name": "nope", "cwd": v}), m{"error": "note not found: nope"})
	// Invalid UTF-8 is replaced, not an error.
	eq(t, s.call("wiki_read", m{"name": "bad", "cwd": v}), m{
		"path": filepath.Join(v, "bad.md"), "relative": "bad.md",
		"content": "ok \uFFFD end\n", "lines": 2,
	})
}

// Python quirk: an absolute name outside the vault resolves (vault / name
// with an absolute name is that name), then relative_to(vault) raises, so
// the call comes back as an MCP tool error (isError), not the in-band
// {"error"} form. Asserted as-is until Task 7; nothing is leaked.
// TestWikiReadAbsoluteOutsideVault: an absolute name outside the vault is
// refused in-band like every other wiki_read failure. Deliberate deviation
// from the python server, which raised ValueError (an MCP isError result);
// decided 2026-12-22, see sp053 ## retro.
func TestWikiReadAbsoluteOutsideVault(t *testing.T) {
	t.Parallel()
	v := FixtureVault(t)
	out := WriteFile(t, Resolved(t, t.TempDir()), "outside.md", "secret\n")
	s := start(t, opts{Dir: v})
	res := s.callRaw("wiki_read", m{"name": out, "cwd": v})
	if res.IsError {
		t.Fatalf("want an in-band error result, got isError: %+v", res.Content)
	}
	eq(t, s.call("wiki_read", m{"name": out, "cwd": v}), m{"error": "note outside vault: " + out})
}

func TestWikiPreview(t *testing.T) {
	needRg(t)
	t.Parallel()
	v := EmptyVault(t)
	long := strings.Repeat("ä", 1300) // 1200 characters, not bytes
	WriteFile(t, v, "long.md", long)
	WriteFile(t, v, "beta.md", "# Beta\n\nself [[beta]]\n")
	WriteFile(t, v, "a-wiki.md", "x [[beta]] y\n")
	WriteFile(t, v, "b-alias.md", "[[beta|Bee]]\n")
	WriteFile(t, v, "c-head.md", "[[beta#sec]]\n")
	WriteFile(t, v, "d-md.md", "see [b](beta.md) and [c](notes/beta.md#h)\n")
	WriteFile(t, v, "e-none.md", "[[betamax]]\n")
	WriteFile(t, v, "f-loose.md", "[x](alphabeta.md)\n") // python's pattern matches any "...beta" target
	s := start(t, opts{Dir: v})

	got := s.call("wiki_preview", m{"name": "notes/beta.md", "cwd": v}) // stem "beta" resolves by basename
	o := got.(map[string]any)
	o["backlinks"] = sortPaths(t, o["backlinks"])
	eq(t, o, m{
		"name":      "beta",
		"path":      filepath.Join(v, "beta.md"),
		"preview":   "# Beta\n\nself [[beta]]\n",
		"truncated": false,
		"backlinks": []any{
			m{"path": filepath.Join(v, "a-wiki.md"), "line": 1, "text": "x [[beta]] y"},
			m{"path": filepath.Join(v, "b-alias.md"), "line": 1, "text": "[[beta|Bee]]"},
			m{"path": filepath.Join(v, "c-head.md"), "line": 1, "text": "[[beta#sec]]"},
			m{"path": filepath.Join(v, "d-md.md"), "line": 1, "text": "see [b](beta.md) and [c](notes/beta.md#h)"},
			m{"path": filepath.Join(v, "f-loose.md"), "line": 1, "text": "[x](alphabeta.md)"},
		},
	})

	eq(t, s.call("wiki_preview", m{"name": "long", "cwd": v}), m{
		"name":      "long",
		"path":      filepath.Join(v, "long.md"),
		"preview":   strings.Repeat("ä", 1200) + "\n…",
		"truncated": true,
		"backlinks": []any{},
	})
	eq(t, s.call("wiki_preview", m{"name": "nope", "cwd": v}), m{"error": "note not found: nope"})
}

// ---------- unicode and space paths ----------

func TestUnicodeAndSpacePaths(t *testing.T) {
	needMarkdownOxide(t)
	t.Parallel()
	v := FixtureVault(t)
	WriteFile(t, v, "Notiz ä.md", "# Notiz\n\nsee [[beta]]\n")
	s := start(t, opts{Dir: v})
	eq(t, s.call("wiki_list", m{"cwd": v}), []any{"Notiz ä.md", "alpha.md", "beta.md", "gamma.md"})
	eq(t, s.call("wiki_read", m{"name": "Notiz ä", "cwd": v}), m{
		"path": filepath.Join(v, "Notiz ä.md"), "relative": "Notiz ä.md",
		"content": "# Notiz\n\nsee [[beta]]\n", "lines": 4,
	})
	// LSP URIs come back percent-encoded and are not decoded (python quirk).
	enc := filepath.Join(v, "Notiz%20%C3%A4.md")
	eq(t, s.call("wiki_search", m{"query": "notiz", "cwd": v}), []any{
		m{"name": "Notiz ä", "kind": "File", "path": enc},
		m{"name": "Notiz ä#Notiz", "kind": "Key", "path": enc},
	})
}

// ---------- akm-root ----------

func TestAkmRootRefusal(t *testing.T) {
	t.Parallel()
	dir := StubAkmRoot(t, `cat "$(dirname "$0")/msg" >&2; exit 2`)
	v := FixtureVault(t)
	msgFile := filepath.Join(dir, "msg")
	WriteFile(t, dir, "msg", "refused: feature worktree, use the main one\n")
	s := start(t, opts{Dir: v, PathDirs: []string{dir}})
	const msg = "refused: feature worktree, use the main one"
	args := func(extra m) m {
		a := m{"cwd": v}
		for k, x := range extra {
			a[k] = x
		}
		return a
	}
	eq(t, s.call("wiki_root", args(nil)), "error: "+msg)
	eq(t, s.call("wiki_list", args(nil)), []any{"error: " + msg})
	eq(t, s.call("wiki_tags", args(nil)), []any{"error: " + msg})
	eq(t, s.call("wiki_search", args(m{"query": "alpha"})), []any{m{"error": msg}})
	eq(t, s.call("wiki_grep", args(m{"pattern": "Alpha"})), []any{m{"error": msg}})
	eq(t, s.call("wiki_read", args(m{"name": "alpha"})), m{"error": msg})
	eq(t, s.call("wiki_preview", args(m{"name": "alpha"})), m{"error": msg})
	eq(t, s.call("wiki_references", args(m{"name": "alpha"})), []any{m{"error": msg}})
	// Exit 2 with empty stderr gets the fixed fallback text.
	if err := os.WriteFile(msgFile, nil, 0o644); err != nil {
		t.Fatal(err)
	}
	eq(t, s.call("wiki_root", args(nil)), "error: AKM access refused")
}

// akm-root exit 0 with a docs/ dir below the printed path wins over markers;
// anything else falls through to the marker walk.
func TestAkmRootDocsWins(t *testing.T) {
	t.Parallel()
	dir := StubAkmRoot(t, `cat "$(dirname "$0")/out"; exit 0`)
	out := filepath.Join(dir, "out")
	v := FixtureVault(t)
	ws := Resolved(t, t.TempDir())
	WriteFile(t, ws, "docs/only.md", "# Only\n")
	s := start(t, opts{Dir: v, PathDirs: []string{dir}})

	WriteFile(t, dir, "out", ws+"\n")
	eq(t, s.call("wiki_root", m{"cwd": v}), filepath.Join(ws, "docs"))
	eq(t, s.call("wiki_list", m{"cwd": v}), []any{"only.md"})

	WriteFile(t, dir, "out", t.TempDir()+"\n") // no docs/ below it
	eq(t, s.call("wiki_root", m{"cwd": v}), v)
	if err := os.WriteFile(out, nil, 0o644); err != nil { // empty stdout
		t.Fatal(err)
	}
	eq(t, s.call("wiki_root", m{"cwd": v}), v)
}
