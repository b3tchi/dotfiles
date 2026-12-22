// Package tools implements the eight wiki-oxide MCP tools. Each handler is a
// port of the same-named @mcp.tool() function in server.py: python is the
// reference, including its quirks (percent-encoded LSP paths, differing
// no-vault messages, python str/Path semantics).
package tools

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"wiki-oxide/internal/lsp"
	"wiki-oxide/internal/tags"
	"wiki-oxide/internal/vault"
)

const (
	noVaultMsg     = "no vault detected: run from a directory containing .moxide.toml or .obsidian, or set WIKI_ROOT"
	previewMaxChar = 1200
	searchCap      = 50
)

// symbolKindNames is python's _SYMBOL_KIND_NAMES.
var symbolKindNames = map[int]string{
	1: "File", 2: "Module", 3: "Namespace", 4: "Package", 5: "Class",
	6: "Method", 7: "Property", 8: "Field", 9: "Constructor", 10: "Enum",
	11: "Interface", 12: "Function", 13: "Variable", 14: "Constant",
	15: "String", 16: "Number", 17: "Boolean", 18: "Array", 19: "Object",
	20: "Key", 21: "Null", 22: "EnumMember", 23: "Struct", 24: "Event",
	25: "Operator", 26: "TypeParameter",
}

// tagSymbolKind is SymbolKind.Constant, which markdown-oxide uses for inline
// body `#tag` markers.
const tagSymbolKind = 14

// Server holds what the handlers share.
type Server struct {
	Pool *lsp.Pool
	// Resolve is a seam for tests; nil means vault.Resolve.
	Resolve func(cwd string) (string, error)
}

// ---------- registration ----------

type cwdArgs struct {
	Cwd *string `json:"cwd,omitempty"`
}
type searchArgs struct {
	Query string  `json:"query"`
	Cwd   *string `json:"cwd,omitempty"`
}
type tagsArgs struct {
	Prefix string  `json:"prefix"`
	Cwd    *string `json:"cwd,omitempty"`
}
type grepArgs struct {
	Pattern    string  `json:"pattern"`
	MaxResults int     `json:"max_results"`
	Cwd        *string `json:"cwd,omitempty"`
}
type nameArgs struct {
	Name string  `json:"name"`
	Cwd  *string `json:"cwd,omitempty"`
}

var cwdProp = map[string]any{"title": "Cwd", "anyOf": []any{map[string]any{"type": "string"}, map[string]any{"type": "null"}}}

func schema(required []string, props map[string]any) map[string]any {
	s := map[string]any{"type": "object", "properties": props}
	if len(required) > 0 {
		s["required"] = required
	}
	return s
}

func strProp(title string) map[string]any { return map[string]any{"title": title, "type": "string"} }

// Register adds the eight tools to srv.
func (s *Server) Register(srv *mcp.Server) {
	mcp.AddTool(srv, &mcp.Tool{
		Name:         "wiki_search",
		OutputSchema: map[string]any{"title": "wiki_searchOutput", "type": "object", "required": []string{"result"}, "properties": map[string]any{"result": map[string]any{"title": "Result", "type": "array", "items": map[string]any{"type": "object", "additionalProperties": true}}}},
		Description:  descSearch,
		InputSchema:  schema([]string{"query"}, map[string]any{"query": strProp("Query"), "cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a searchArgs) (*mcp.CallToolResult, any, error) {
		return listResult(s.search(a.Query, deref(a.Cwd))), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:         "wiki_tags",
		OutputSchema: map[string]any{"title": "wiki_tagsOutput", "type": "object", "required": []string{"result"}, "properties": map[string]any{"result": map[string]any{"title": "Result", "type": "array", "items": map[string]any{"type": "string"}}}},
		Description:  descTags,
		InputSchema:  schema(nil, map[string]any{"prefix": map[string]any{"title": "Prefix", "type": "string", "default": ""}, "cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a tagsArgs) (*mcp.CallToolResult, any, error) {
		return listResult(s.tags(a.Prefix, deref(a.Cwd))), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:         "wiki_grep",
		OutputSchema: map[string]any{"title": "wiki_grepOutput", "type": "object", "required": []string{"result"}, "properties": map[string]any{"result": map[string]any{"title": "Result", "type": "array", "items": map[string]any{"type": "object", "additionalProperties": true}}}},
		Description:  descGrep,
		InputSchema:  schema([]string{"pattern"}, map[string]any{"pattern": strProp("Pattern"), "max_results": map[string]any{"title": "Max Results", "type": "integer", "default": 100}, "cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a grepArgs) (*mcp.CallToolResult, any, error) {
		return listResult(s.grep(a.Pattern, a.MaxResults, deref(a.Cwd))), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:         "wiki_list",
		OutputSchema: map[string]any{"title": "wiki_listOutput", "type": "object", "required": []string{"result"}, "properties": map[string]any{"result": map[string]any{"title": "Result", "type": "array", "items": map[string]any{"type": "string"}}}},
		Description:  descList,
		InputSchema:  schema(nil, map[string]any{"cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a cwdArgs) (*mcp.CallToolResult, any, error) {
		return listResult(s.list(deref(a.Cwd))), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:         "wiki_root",
		OutputSchema: map[string]any{"title": "wiki_rootOutput", "type": "object", "required": []string{"result"}, "properties": map[string]any{"result": map[string]any{"title": "Result", "type": "string"}}},
		Description:  descRoot,
		InputSchema:  schema(nil, map[string]any{"cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a cwdArgs) (*mcp.CallToolResult, any, error) {
		return textResult(s.root(deref(a.Cwd))), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "wiki_read",
		Description: descRead,
		InputSchema: schema([]string{"name"}, map[string]any{"name": strProp("Name"), "cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a nameArgs) (*mcp.CallToolResult, any, error) {
		out, err := s.read(a.Name, deref(a.Cwd))
		if err != nil {
			return nil, nil, err
		}
		return dictResult(out), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "wiki_preview",
		Description: descPreview,
		InputSchema: schema([]string{"name"}, map[string]any{"name": strProp("Name"), "cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a nameArgs) (*mcp.CallToolResult, any, error) {
		return dictResult(s.preview(a.Name, deref(a.Cwd))), nil, nil
	})
	mcp.AddTool(srv, &mcp.Tool{
		Name:         "wiki_references",
		OutputSchema: map[string]any{"title": "wiki_referencesOutput", "type": "object", "required": []string{"result"}, "properties": map[string]any{"result": map[string]any{"title": "Result", "type": "array", "items": map[string]any{"type": "object", "additionalProperties": true}}}},
		Description:  descReferences,
		InputSchema:  schema([]string{"name"}, map[string]any{"name": strProp("Name"), "cwd": cwdProp}),
	}, func(_ context.Context, _ *mcp.CallToolRequest, a nameArgs) (*mcp.CallToolResult, any, error) {
		return listResult(s.references(a.Name, deref(a.Cwd))), nil, nil
	})
}

func deref(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}

// The result forms FastMCP produces, byte for byte:
//   - list: one text block per element (strings raw, dicts as indent-2
//     JSON), none for an empty list; structuredContent {"result": [...]}.
//   - str:  the raw string; structuredContent {"result": "..."}.
//   - dict: one indent-2 JSON block in insertion order; no structuredContent.
//
// FastMCP uses json.dumps(indent=2, ensure_ascii=False).
func listResult[T any](l []T) *mcp.CallToolResult {
	if l == nil {
		l = []T{}
	}
	res := &mcp.CallToolResult{StructuredContent: map[string]any{"result": l}, Content: []mcp.Content{}}
	for _, e := range l {
		if str, ok := any(e).(string); ok {
			res.Content = append(res.Content, &mcp.TextContent{Text: str})
		} else {
			res.Content = append(res.Content, &mcp.TextContent{Text: pyIndent(e)})
		}
	}
	return res
}

func textResult(s string) *mcp.CallToolResult {
	return &mcp.CallToolResult{
		StructuredContent: map[string]any{"result": s},
		Content:           []mcp.Content{&mcp.TextContent{Text: s}},
	}
}

func dictResult(o obj) *mcp.CallToolResult {
	return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: pyIndent(o)}}}
}

// encode marshals v compactly without HTML escaping.
func encode(v any, indent bool) string {
	var sb strings.Builder
	enc := json.NewEncoder(&sb)
	enc.SetEscapeHTML(false)
	if indent {
		enc.SetIndent("", "  ")
	}
	_ = enc.Encode(v)
	return strings.TrimSuffix(sb.String(), "\n")
}

// pyIndent is json.dumps(v, indent=2, ensure_ascii=False). Go still escapes
// U+2028/U+2029; python leaves them raw.
func pyIndent(v any) string {
	s := encode(v, true)
	s = strings.ReplaceAll(s, `\u2028`, "\u2028")
	return strings.ReplaceAll(s, `\u2029`, "\u2029")
}

// kv is one field of an ordered JSON object.
type kv struct {
	K string
	V any
}

// obj is a JSON object that keeps python's insertion order.
type obj []kv

func ob(kvs ...any) obj {
	o := make(obj, 0, len(kvs)/2)
	for i := 0; i+1 < len(kvs); i += 2 {
		o = append(o, kv{kvs[i].(string), kvs[i+1]})
	}
	return o
}

func (o obj) MarshalJSON() ([]byte, error) {
	var sb strings.Builder
	sb.WriteByte('{')
	for i, f := range o {
		if i > 0 {
			sb.WriteByte(',')
		}
		sb.WriteString(encode(f.K, false))
		sb.WriteByte(':')
		sb.WriteString(encode(f.V, false))
	}
	sb.WriteByte('}')
	return []byte(sb.String()), nil
}

// ---------- vault resolution ----------

// vaultFor resolves the call's vault. refused carries the akm-root refusal
// text; vp == "" with no refusal means no vault.
func (s *Server) vaultFor(cwd string) (vp string, refused string, isRefused bool) {
	resolve := s.Resolve
	if resolve == nil {
		resolve = vault.Resolve
	}
	v, err := resolve(cwd)
	if err != nil {
		if errors.Is(err, vault.ErrRefused) {
			return "", err.Error(), true
		}
		return "", "", false
	}
	return v, "", false
}

// noMarker is python's f"no vault marker above {cwd or Path.cwd()}".
func noMarker(cwd string) string {
	if cwd == "" {
		cwd, _ = os.Getwd()
	}
	return "no vault marker above " + cwd
}

// ---------- wiki_root / wiki_list ----------

func (s *Server) root(cwd string) string {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return "error: " + refused
	}
	if v == "" {
		return "error: " + noVaultMsg
	}
	return v
}

func (s *Server) list(cwd string) []string {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return []string{"error: " + refused}
	}
	if v == "" {
		return []string{"error: " + noVaultMsg}
	}
	out := []string{}
	for _, p := range globMD(v) {
		out = append(out, strings.TrimPrefix(p, v+"/"))
	}
	sort.Strings(out)
	return out
}

// globMD lists entries named *.md below root, like python's rglob("*.md"):
// files, dirs and symlinks alike, symlinked directories not descended.
func globMD(root string) []string {
	return globName(root, func(name string) bool { return strings.HasSuffix(name, ".md") })
}

func globName(root string, match func(string) bool) []string {
	var out []string
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if p != root && match(d.Name()) {
			out = append(out, p)
		}
		return nil
	})
	return out
}

// ---------- python text and path helpers ----------

// readText mirrors Path.read_text(errors="replace"): invalid UTF-8 becomes
// U+FFFD per bad byte, and universal newlines turn \r\n and \r into \n.
func readText(p string) (string, error) {
	b, err := os.ReadFile(p)
	if err != nil {
		return "", err
	}
	s := string(b)
	if !utf8.ValidString(s) {
		var sb strings.Builder
		for i := 0; i < len(b); {
			r, n := utf8.DecodeRune(b[i:])
			if r == utf8.RuneError && n == 1 {
				sb.WriteRune(utf8.RuneError)
			} else {
				sb.Write(b[i : i+n])
			}
			i += n
		}
		s = sb.String()
	}
	if strings.ContainsRune(s, '\r') {
		s = strings.ReplaceAll(s, "\r\n", "\n")
		s = strings.ReplaceAll(s, "\r", "\n")
	}
	return s, nil
}

// pyNorm normalizes a path as pathlib does: collapses repeated slashes and
// "." segments, keeps "..".
func pyNorm(p string) string {
	abs := strings.HasPrefix(p, "/")
	var parts []string
	for _, seg := range strings.Split(p, "/") {
		if seg != "" && seg != "." {
			parts = append(parts, seg)
		}
	}
	j := strings.Join(parts, "/")
	if abs {
		return "/" + j
	}
	if j == "" {
		return "."
	}
	return j
}

// pyJoin is vault / name: an absolute name replaces the base.
func pyJoin(base, name string) string {
	if strings.HasPrefix(name, "/") {
		return pyNorm(name)
	}
	return pyNorm(base + "/" + name)
}

func pyBase(p string) string {
	p = pyNorm(p)
	if p == "." || p == "/" {
		return ""
	}
	return p[strings.LastIndexByte(p, '/')+1:]
}

func pySuffix(name string) string {
	i := strings.LastIndexByte(name, '.')
	if i > 0 && i < len(name)-1 {
		return name[i:]
	}
	return ""
}

// pyStem is Path(name).stem.
func pyStem(p string) string {
	n := pyBase(p)
	return n[:len(n)-len(pySuffix(n))]
}

// pyWithSuffix is PurePath.with_suffix on a normalized path.
func pyWithSuffix(p, suffix string) string {
	n := pyBase(p)
	if n == "" {
		return p
	}
	dir := p[:len(p)-len(n)]
	return dir + n[:len(n)-len(pySuffix(n))] + suffix
}

func isFile(p string) bool {
	fi, err := os.Stat(p)
	return err == nil && fi.Mode().IsRegular()
}

// resolveNote is python's _resolve_note: absolute inside the vault, then
// name, name.md, the with_suffix candidate, then a unique basename match
// anywhere below the vault. Two matches count as not found.
func resolveNote(vaultPath, name string) (string, bool) {
	if strings.HasPrefix(name, "/") {
		p := pyNorm(name)
		if _, err := os.Stat(p); err == nil && strings.HasPrefix(p, vaultPath) {
			return p, true
		}
	}
	var candidate string
	if strings.HasSuffix(name, ".md") {
		candidate = pyWithSuffix(pyJoin(vaultPath, name), "")
	} else {
		candidate = pyJoin(vaultPath, name+".md")
	}
	for _, c := range []string{
		pyJoin(vaultPath, name),
		pyJoin(vaultPath, name+".md"),
		pyWithSuffix(candidate, ".md"),
	} {
		if isFile(c) {
			return c, true
		}
	}
	pat := pyStem(name) + ".md"
	matches := globName(vaultPath, func(n string) bool {
		ok, err := filepath.Match(pat, n)
		return err == nil && ok
	})
	if len(matches) == 1 {
		return matches[0], true
	}
	return "", false
}

// relativeTo is p.relative_to(vault) on lexically normalized parts. It
// fails when p is not below vault.
func relativeTo(p, vaultPath string) (string, bool) {
	pp := strings.Split(strings.Trim(pyNorm(p), "/"), "/")
	vp := strings.Split(strings.Trim(pyNorm(vaultPath), "/"), "/")
	if len(vp) == 1 && vp[0] == "" {
		vp = nil
	}
	if len(pp) < len(vp) {
		return "", false
	}
	for i := range vp {
		if pp[i] != vp[i] {
			return "", false
		}
	}
	rest := pp[len(vp):]
	if len(rest) == 0 {
		return ".", true
	}
	return strings.Join(rest, "/"), true
}

// pyIsSpace mirrors python str.isspace for one rune.
func pyIsSpace(r rune) bool { return unicode.IsSpace(r) || (r >= 0x1c && r <= 0x1f) }

// pyUnquote mirrors urllib.parse.unquote: %XX sequences decode as UTF-8
// (bad bytes become U+FFFD); malformed escapes stay as they are.
func pyUnquote(s string) string {
	if !strings.Contains(s, "%") {
		return s
	}
	var b []byte
	for i := 0; i < len(s); i++ {
		if s[i] == '%' && i+2 < len(s)+0 && isHex(s[i+1]) && isHex(s[i+2]) {
			v, _ := strconv.ParseUint(s[i+1:i+3], 16, 8)
			b = append(b, byte(v))
			i += 2
			continue
		}
		b = append(b, s[i])
	}
	if utf8.Valid(b) {
		return string(b)
	}
	var sb strings.Builder
	for i := 0; i < len(b); {
		r, n := utf8.DecodeRune(b[i:])
		sb.WriteRune(r)
		i += n
	}
	return sb.String()
}

func isHex(c byte) bool {
	return c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F'
}

// pyEscape is re.escape (python >= 3.7).
func pyEscape(s string) string {
	const special = "()[]{}?*+-|^$\\.&~# \t\n\r\v\f"
	var sb strings.Builder
	for _, r := range s {
		if r < 128 && strings.ContainsRune(special, r) {
			sb.WriteByte('\\')
		}
		sb.WriteRune(r)
	}
	return sb.String()
}

// pyEnd resolves a python slice end ([:n]) against length l.
func pyEnd(n, l int) int {
	if n < 0 {
		n += l
		if n < 0 {
			n = 0
		}
	}
	if n > l {
		n = l
	}
	return n
}

// ---------- ripgrep ----------

// runRg returns rg's stdout lines for pattern over vault; ok is false when
// rg is not installed. Exit status is ignored (python check=False).
func runRg(pattern, vaultPath string) (lines []string, ok bool) {
	if _, err := exec.LookPath("rg"); err != nil {
		return nil, false
	}
	out, _ := exec.Command("rg", "-n", "--follow", "--no-heading", "--color=never", pattern, vaultPath).Output()
	return tags.PySplitLines(string(out)), true
}

// rgLine splits one rg output line at the first two colons, as python does
// (a colon inside the path breaks it; kept, not fixed). Line is nil when the
// number is missing.
func rgLine(line string) (path string, lineNo any, text string) {
	path, rest, _ := strings.Cut(line, ":")
	num, text, _ := strings.Cut(rest, ":")
	if n, err := strconv.Atoi(num); err == nil && isDigits(num) {
		return path, n, text
	}
	return path, nil, text
}

func isDigits(s string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

// ---------- LSP-backed ----------

func symbolName(sym map[string]any) string {
	n, _ := sym["name"].(string)
	return n
}

func symbolURI(sym map[string]any) string {
	loc, _ := sym["location"].(map[string]any)
	u, _ := loc["uri"].(string)
	return u
}

func lspErr(err error) string {
	if errors.Is(err, lsp.ErrTimeout) {
		return "lsp timeout: " + err.Error()
	}
	return "lsp error: " + err.Error()
}

// nudge warms the pooled client before the query, as python does before
// _stale_retry. Failures here surface in the query itself.
func (s *Server) nudge(v string) error {
	c, err := s.Pool.Get(v)
	if err != nil {
		return err
	}
	_ = c.Nudge(v)
	return nil
}

func (s *Server) search(query, cwd string) []obj {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return []obj{ob("error", refused)}
	}
	if v == "" {
		return []obj{ob("error", noMarker(cwd))}
	}
	q := strings.TrimFunc(query, pyIsSpace)
	if q == "" {
		return []obj{}
	}
	if err := s.nudge(v); err != nil {
		return []obj{ob("error", lspErr(err))}
	}
	// Lowercase upstream: markdown-oxide is smart-case.
	ql := strings.ToLower(q)
	symbols, err := lsp.WithRetry(s.Pool, v, func(c *lsp.Client) ([]map[string]any, error) { return c.WorkspaceSymbol(ql) })
	if err != nil {
		return []obj{ob("error", lspErr(err))}
	}
	// markdown-oxide matches fuzzily; narrow to the substring contract first.
	var matched []map[string]any
	for _, sym := range symbols {
		if strings.Contains(strings.ToLower(symbolName(sym)), ql) {
			matched = append(matched, sym)
		}
	}
	if len(matched) > searchCap {
		matched = matched[:searchCap]
	}
	out := []obj{}
	for _, sym := range matched {
		kind := "None"
		if k, ok := sym["kind"].(float64); ok {
			if name, ok := symbolKindNames[int(k)]; ok {
				kind = name
			} else {
				kind = strconv.FormatFloat(k, 'f', -1, 64)
			}
		}
		out = append(out, ob("name", symbolName(sym), "kind", kind, "path", strings.TrimPrefix(symbolURI(sym), "file://")))
	}
	return out
}

func (s *Server) tags(prefix, cwd string) []string {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return []string{"error: " + refused}
	}
	if v == "" {
		return []string{"error: " + noMarker(cwd)}
	}
	if err := s.nudge(v); err != nil {
		return []string{"error: " + lspErr(err)}
	}
	query := "#"
	if prefix != "" {
		query = "#" + prefix
	}
	symbols, err := lsp.WithRetry(s.Pool, v, func(c *lsp.Client) ([]map[string]any, error) { return c.WorkspaceSymbol(query) })
	if err != nil {
		return []string{"error: " + lspErr(err)}
	}
	// markdown-oxide mangles frontmatter tags; drop symbols inside a note's
	// frontmatter, NoteTags parses those properly.
	fmEnd := map[string]int{}
	inFrontmatter := func(sym map[string]any) bool {
		u := symbolURI(sym)
		end, seen := fmEnd[u]
		if !seen {
			end = -1
			if text, err := readText(pyUnquote(strings.TrimPrefix(u, "file://"))); err == nil {
				end = tags.FrontmatterEnd(tags.PySplitLines(text))
			}
			fmEnd[u] = end
		}
		line := -1.0
		if loc, ok := sym["location"].(map[string]any); ok {
			if rng, ok := loc["range"].(map[string]any); ok {
				if st, ok := rng["start"].(map[string]any); ok {
					if l, ok := st["line"].(float64); ok {
						line = l
					}
				}
			}
		}
		return line >= 0 && line <= float64(end)
	}
	want := "#" + prefix
	set := map[string]struct{}{}
	for _, sym := range symbols {
		name := symbolName(sym)
		if k, _ := sym["kind"].(float64); k != tagSymbolKind {
			continue
		}
		if strings.HasPrefix(name, want) && !tags.IsHexColour(name) && !inFrontmatter(sym) {
			set[name] = struct{}{}
		}
	}
	for _, p := range globMD(v) {
		text, err := readText(p)
		if err != nil {
			continue
		}
		for _, t := range tags.NoteTags(text) {
			if strings.HasPrefix(t, want) {
				set[t] = struct{}{}
			}
		}
	}
	out := make([]string, 0, len(set))
	for t := range set {
		out = append(out, t)
	}
	sort.Strings(out)
	return out
}

func (s *Server) references(name, cwd string) []obj {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return []obj{ob("error", refused)}
	}
	if v == "" {
		return []obj{ob("error", noMarker(cwd))}
	}
	p, ok := resolveNote(v, name)
	if !ok {
		return []obj{ob("error", "note not found: "+name)}
	}
	if err := s.nudge(v); err != nil {
		return []obj{ob("error", lspErr(err))}
	}
	uri := "file://" + p
	locs, err := lsp.WithRetry(s.Pool, v, func(c *lsp.Client) ([]map[string]any, error) { return c.References(uri, p) })
	if err != nil {
		return []obj{ob("error", lspErr(err))}
	}
	out := []obj{}
	for _, loc := range locs {
		u, _ := loc["uri"].(string)
		lp := u
		if strings.HasPrefix(u, "file://") {
			lp = strings.TrimPrefix(u, "file://")
		}
		if lp == p {
			continue
		}
		var line, char any
		if rng, ok := loc["range"].(map[string]any); ok {
			if st, ok := rng["start"].(map[string]any); ok {
				line, char = st["line"], st["character"]
			}
		}
		out = append(out, ob("path", lp, "line", line, "character", char))
	}
	return out
}

// ---------- wiki_grep ----------

func (s *Server) grep(pattern string, maxResults int, cwd string) []obj {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return []obj{ob("error", refused)}
	}
	if v == "" {
		return []obj{ob("error", noVaultMsg)}
	}
	lines, ok := runRg(pattern, v)
	if !ok {
		return []obj{ob("error", "ripgrep not installed")}
	}
	out := []obj{}
	for _, line := range lines[:pyEnd(maxResults, len(lines))] {
		path, no, text := rgLine(line)
		out = append(out, ob("path", path, "line", no, "text", text))
	}
	return out
}

// ---------- wiki_read ----------

// errOutsideVault is returned for an absolute name outside the vault.
//
// QUIRK (python parity): server.py resolves such a name (vault / "/abs" is
// "/abs"), then Path.relative_to(vault) raises ValueError, which FastMCP
// surfaces as an MCP isError tool result, not the in-band {"error": ...}
// form. The user has not decided whether to keep this. To flip it to
// {"error": ...}, change the one call site in read() (see outsideVault).
func errOutsideVault(p, vaultPath string) error {
	return fmt.Errorf("Error executing tool wiki_read: '%s' is not in the subpath of '%s'", p, vaultPath)
}

// outsideVault is the single switch for the quirk above: it turns the
// not-under-vault condition into read()'s result.
func outsideVault(p, vaultPath string) (obj, error) {
	return nil, errOutsideVault(p, vaultPath)
}

func (s *Server) read(name, cwd string) (obj, error) {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return ob("error", refused), nil
	}
	if v == "" {
		return ob("error", noVaultMsg), nil
	}
	p, ok := resolveNote(v, name)
	if !ok {
		return ob("error", "note not found: "+name), nil
	}
	text, err := readText(p)
	if err != nil {
		return ob("error", "read failed: "+pyOSError(err, p), "path", p), nil
	}
	rel, ok := relativeTo(p, v)
	if !ok {
		return outsideVault(p, v)
	}
	return ob("path", p, "relative", rel, "content", text, "lines", strings.Count(text, "\n")+1), nil
}

// pyOSError formats an os error like python's str(OSError).
func pyOSError(err error, p string) string {
	var pe *os.PathError
	if errors.As(err, &pe) {
		msg := pe.Err.Error()
		if len(msg) > 0 {
			msg = strings.ToUpper(msg[:1]) + msg[1:]
		}
		return fmt.Sprintf("[Errno]%s: '%s'", " "+msg, p)
	}
	return err.Error()
}

// ---------- wiki_preview ----------

func (s *Server) preview(name, cwd string) obj {
	v, refused, isRefused := s.vaultFor(cwd)
	if isRefused {
		return ob("error", refused)
	}
	if v == "" {
		return ob("error", noVaultMsg)
	}
	target := pyStem(name)
	p, ok := resolveNote(v, name)
	if !ok {
		return ob("error", "note not found: "+target)
	}
	text, err := readText(p)
	if err != nil {
		return ob("error", "read failed: "+pyOSError(err, p), "path", p)
	}
	runes := []rune(text)
	truncated := len(runes) > previewMaxChar
	prev := text
	if truncated {
		prev = string(runes[:previewMaxChar]) + "\n…"
	}
	backlinks := []obj{}
	et := pyEscape(target)
	pattern := `\[\[` + et + `(?:#[^\]]*)?(?:\|[^\]]*)?\]\]` + `|\]\([^)]*?` + et + `(?:\.md)?(?:#[^)]*)?\)`
	if lines, ok := runRg(pattern, v); ok {
		for _, line := range lines {
			path, rest, _ := strings.Cut(line, ":")
			if path == p {
				continue
			}
			num, lt, _ := strings.Cut(rest, ":")
			var no any
			if isDigits(num) {
				if n, err := strconv.Atoi(num); err == nil {
					no = n
				}
			}
			backlinks = append(backlinks, ob("path", path, "line", no, "text", lt))
		}
	}
	return ob("name", target, "path", p, "preview", prev, "truncated", truncated, "backlinks", backlinks)
}
