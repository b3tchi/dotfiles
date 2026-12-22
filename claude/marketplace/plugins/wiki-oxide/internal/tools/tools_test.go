package tools

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func write(t *testing.T, root, rel, body string) string {
	t.Helper()
	p := filepath.Join(root, rel)
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func newVault(t *testing.T) string {
	t.Helper()
	v, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return v
}

func TestResolveNote_Order(t *testing.T) {
	v := newVault(t)
	exact := write(t, v, "exact", "no extension file")
	write(t, v, "exact.md", "md twin")
	write(t, v, "dir/note.md", "x")
	write(t, v, "dup/x.md", "1")
	write(t, v, "dup2/x.md", "2")
	write(t, v, "a.b.md", "dotted")
	write(t, v, "a.md", "short")
	outside := write(t, newVault(t), "out.md", "o")

	cases := []struct {
		name string
		arg  string
		want string // "" = not found
	}{
		{"name as given wins over name.md", "exact", exact},
		{"name.md", "dir/note.md", filepath.Join(v, "dir/note.md")},
		{"stem plus .md", "dir/note", filepath.Join(v, "dir/note.md")},
		{"unique basename anywhere", "note", filepath.Join(v, "dir/note.md")},
		{"two matches is not found", "x", ""},
		{"missing", "nope", ""},
		{"absolute inside vault", filepath.Join(v, "dir/note.md"), filepath.Join(v, "dir/note.md")},
		{"dotted name with .md keeps its file", "a.b.md", filepath.Join(v, "a.b.md")},
		// python: vault / "/abs" is "/abs", so an existing absolute file outside
		// the vault resolves; wiki_read then fails in relative_to (the quirk).
		{"absolute outside vault resolves", outside, outside},
	}
	for _, c := range cases {
		got, ok := resolveNote(v, c.arg)
		if c.want == "" {
			if ok {
				t.Errorf("%s: resolved %q, want not found", c.name, got)
			}
			continue
		}
		if !ok || got != c.want {
			t.Errorf("%s: got %q ok=%v, want %q", c.name, got, ok, c.want)
		}
	}
}

func TestRgLineSplit(t *testing.T) {
	cases := []struct {
		line, path, text string
		no               any
	}{
		{"/v/a.md:3:hello", "/v/a.md", "hello", 3},
		{"/v/a.md:12:with: colons", "/v/a.md", "with: colons", 12},
		{"/v/a.md:x:text", "/v/a.md", "text", nil},
		{"/v/a.md", "/v/a.md", "", nil},
		{"/v/a:b.md:4:t", "/v/a", "4:t", nil}, // colon in path splits at the first colon, as python
	}
	for _, c := range cases {
		p, n, txt := rgLine(c.line)
		if p != c.path || !reflect.DeepEqual(n, c.no) || txt != c.text {
			t.Errorf("%q: got (%q,%v,%q) want (%q,%v,%q)", c.line, p, n, txt, c.path, c.no, c.text)
		}
	}
}

func fakeResolve(v string) *Server {
	return &Server{Resolve: func(string) (string, error) { return v, nil }}
}

func TestPreviewTruncation(t *testing.T) {
	v := newVault(t)
	for _, n := range []int{1199, 1200, 1201} {
		write(t, v, "n.md", strings.Repeat("ä", n)) // runes, not bytes
		got := fakeResolve(v).preview("n", "")
		prev := got.get("preview").(string)
		wantTrunc := n > 1200
		if got.get("truncated") != wantTrunc {
			t.Errorf("%d: truncated=%v", n, got.get("truncated"))
		}
		want := strings.Repeat("ä", min(n, 1200))
		if wantTrunc {
			want += "\n…"
		}
		if prev != want {
			t.Errorf("%d: preview has %d runes, want %d", n, len([]rune(prev)), len([]rune(want)))
		}
	}
}

func TestReadLinesAndEncoding(t *testing.T) {
	v := newVault(t)
	write(t, v, "empty.md", "")
	write(t, v, "bad.md", "ok \xff end\r\nx")
	s := fakeResolve(v)
	e, _ := s.read("empty", "")
	if e.get("lines") != 1 {
		t.Errorf("empty file lines = %v, want 1", e.get("lines"))
	}
	b, _ := s.read("bad", "")
	if b.get("content") != "ok \uFFFD end\nx" || b.get("lines") != 2 {
		t.Errorf("bad = %+v", b)
	}
}

func TestReadOutsideVaultQuirk(t *testing.T) {
	v := newVault(t)
	out := write(t, newVault(t), "o.md", "secret")
	// Through read(): an existing absolute path outside the vault resolves,
	// then relative_to fails and the call is an error result, not {"error"}.
	if _, err := fakeResolve(v).read(out, ""); err == nil || !strings.Contains(err.Error(), "wiki_read") || strings.Contains(err.Error(), "secret") {
		t.Errorf("read err = %v", err)
	}
	if _, err := outsideVault(out, v); err == nil || !strings.Contains(err.Error(), "wiki_read") || strings.Contains(err.Error(), "secret") {
		t.Errorf("err = %v", err)
	}
	if _, ok := relativeTo(out, v); ok {
		t.Error("relativeTo accepted a path outside the vault")
	}
	if rel, ok := relativeTo(filepath.Join(v, "a/b.md"), v); !ok || rel != "a/b.md" {
		t.Errorf("rel = %q %v", rel, ok)
	}
}

func TestPyEnd(t *testing.T) {
	for _, c := range []struct{ n, l, want int }{{2, 5, 2}, {10, 5, 5}, {-1, 5, 4}, {-9, 5, 0}, {0, 5, 0}} {
		if got := pyEnd(c.n, c.l); got != c.want {
			t.Errorf("pyEnd(%d,%d)=%d want %d", c.n, c.l, got, c.want)
		}
	}
}

func (o obj) get(k string) any {
	for _, f := range o {
		if f.K == k {
			return f.V
		}
	}
	return nil
}

func TestPyIndentAndOrder(t *testing.T) {
	o := ob("path", "/v/Notiz ä.md", "relative", "a<b>&.md", "content", "x\u2028y\n", "lines", 2, "line", nil)
	want := "{\n  \"path\": \"/v/Notiz ä.md\",\n  \"relative\": \"a<b>&.md\",\n  \"content\": \"x\u2028y\\n\",\n  \"lines\": 2,\n  \"line\": null\n}"
	if got := pyIndent(o); got != want {
		t.Errorf("got %q\nwant %q", got, want)
	}
	if got := pyIndent([]any{}); got != "[]" {
		t.Errorf("empty list = %q", got)
	}
}

func TestListResultBlocks(t *testing.T) {
	r := listResult([]string{})
	if len(r.Content) != 0 || r.Content == nil {
		t.Errorf("empty list content = %#v", r.Content)
	}
	r = listResult([]string{"a.md", "b.md"})
	if len(r.Content) != 2 {
		t.Errorf("want one block per element, got %d", len(r.Content))
	}
}
