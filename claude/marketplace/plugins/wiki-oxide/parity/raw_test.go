package parity

import (
	"context"
	"encoding/json"
	"path/filepath"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// Raw content-block tests: what Claude actually reads from a CallToolResult.
// The expected text is python FastMCP's (json.dumps(indent=2,
// ensure_ascii=False), one block per list element); these pass against the
// python server first and then against Go.

// texts returns the text of every content block, failing on non-text ones.
func texts(t testing.TB, res *mcp.CallToolResult) []string {
	t.Helper()
	out := []string{}
	for _, c := range res.Content {
		tc, ok := c.(*mcp.TextContent)
		if !ok {
			t.Fatalf("content block is %T, want text", c)
		}
		out = append(out, tc.Text)
	}
	return out
}

func rawVault(t *testing.T) (string, *srv) {
	t.Helper()
	v := EmptyVault(t)
	WriteFile(t, v, "Notiz ä.md", "# Notiz ä\n[[beta]]\n")
	WriteFile(t, v, "beta.md", "# Beta\n")
	return v, start(t, opts{Dir: v})
}

func TestRawContent_String(t *testing.T) {
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_root", m{"cwd": v})
	if res.IsError {
		t.Fatal("isError")
	}
	eq(t, texts(t, res), []any{v})
	eq(t, res.StructuredContent, m{"result": v})
}

func TestRawContent_List(t *testing.T) {
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_list", m{"cwd": v})
	eq(t, texts(t, res), []any{"Notiz ä.md", "beta.md"}) // strings raw, non-ASCII unescaped
	eq(t, res.StructuredContent, m{"result": []any{"Notiz ä.md", "beta.md"}})
	// An error list is still a list of raw strings.
	res = s.callRaw("wiki_list", m{"cwd": t.TempDir()})
	eq(t, texts(t, res), []any{"error: " + noVaultMsg})
}

func TestRawContent_EmptyList(t *testing.T) {
	needRg(t)
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_grep", m{"pattern": "no-such-text-anywhere", "cwd": v})
	if len(res.Content) != 0 {
		t.Fatalf("empty list must have no content blocks, got %+v", res.Content)
	}
	eq(t, res.StructuredContent, m{"result": []any{}})
}

func TestRawContent_ListOfDicts(t *testing.T) {
	needRg(t)
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_grep", m{"pattern": "^# Notiz", "cwd": v})
	p := filepath.Join(v, "Notiz ä.md")
	eq(t, texts(t, res), []any{
		"{\n  \"path\": " + jsonStr(p) + ",\n  \"line\": 1,\n  \"text\": \"# Notiz ä\"\n}",
	})
	eq(t, res.StructuredContent, m{"result": []any{m{"path": p, "line": 1, "text": "# Notiz ä"}}})
	// Error dict inside a list: same one-block-per-element form.
	res = s.callRaw("wiki_search", m{"query": "x", "cwd": t.TempDir()})
	if len(res.Content) != 1 {
		t.Fatalf("content = %+v", res.Content)
	}
}

func TestRawContent_Dict(t *testing.T) {
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_read", m{"name": "Notiz ä", "cwd": v})
	p := filepath.Join(v, "Notiz ä.md")
	// insertion order (path, relative, content, lines), indent 2, no structuredContent
	eq(t, texts(t, res), []any{
		"{\n  \"path\": " + jsonStr(p) + ",\n  \"relative\": \"Notiz ä.md\",\n  \"content\": \"# Notiz ä\\n[[beta]]\\n\",\n  \"lines\": 3\n}",
	})
	if res.StructuredContent != nil {
		t.Fatalf("dict result must have no structuredContent, got %+v", res.StructuredContent)
	}
	if res.IsError {
		t.Fatal("isError")
	}
}

func TestRawContent_ErrorDict(t *testing.T) {
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_read", m{"name": "nope", "cwd": v})
	eq(t, texts(t, res), []any{"{\n  \"error\": \"note not found: nope\"\n}"})
	if res.StructuredContent != nil || res.IsError {
		t.Fatalf("unexpected result: %+v", res)
	}
}

func TestRawContent_PreviewDictOrder(t *testing.T) {
	needRg(t)
	t.Parallel()
	v, s := rawVault(t)
	res := s.callRaw("wiki_preview", m{"name": "beta", "cwd": v})
	p := filepath.Join(v, "beta.md")
	eq(t, texts(t, res), []any{
		"{\n  \"name\": \"beta\",\n  \"path\": " + jsonStr(p) + ",\n  \"preview\": \"# Beta\\n\",\n  \"truncated\": false,\n  \"backlinks\": [\n    {\n      \"path\": " +
			jsonStr(filepath.Join(v, "Notiz ä.md")) + ",\n      \"line\": 2,\n      \"text\": \"[[beta]]\"\n    }\n  ]\n}",
	})
}

// TestOutputSchemas pins the outputSchema FastMCP publishes: list and str
// tools declare {"result": ...}; dict tools declare none.
func TestOutputSchemas(t *testing.T) {
	t.Parallel()
	s := start(t, opts{Dir: FixtureVault(t)})
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	lt, err := s.sess.ListTools(ctx, nil)
	if err != nil {
		t.Fatal(err)
	}
	arr := func(items m) m {
		return m{"title": "Result", "type": "array", "items": items}
	}
	out := func(name string, result m) m {
		return m{"title": name + "Output", "type": "object", "required": []any{"result"}, "properties": m{"result": result}}
	}
	objs := arr(m{"type": "object", "additionalProperties": true})
	strs := arr(m{"type": "string"})
	want := m{
		"wiki_search":     out("wiki_search", objs),
		"wiki_tags":       out("wiki_tags", strs),
		"wiki_grep":       out("wiki_grep", objs),
		"wiki_list":       out("wiki_list", strs),
		"wiki_root":       out("wiki_root", m{"title": "Result", "type": "string"}),
		"wiki_references": out("wiki_references", objs),
		"wiki_read":       nil,
		"wiki_preview":    nil,
	}
	got := m{}
	for _, tl := range lt.Tools {
		got[tl.Name] = norm(t, tl.OutputSchema)
	}
	eq(t, got, want)
}

// jsonStr is a JSON string literal as python's json.dumps(ensure_ascii=False)
// writes it, for the paths used here (no escapes beyond what Marshal does).
func jsonStr(s string) string {
	b, _ := json.Marshal(s)
	return string(b)
}
