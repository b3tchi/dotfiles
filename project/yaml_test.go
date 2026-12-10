package main

import (
	"bytes"
	"encoding/json"
	"io"
	"os/exec"
	"strings"
	"testing"
)

// nushell is the oracle: every document below goes through
// `from json | to yaml` in nu and through toYAML here, and the bytes must
// be equal. Skips without nu.
var yamlStrings = []string{
	"plain", "/home/x", "yes", "no", "on", "off", "y", "Yes", "true", "True",
	"TRUE", "false", "null", "Null", "NULL", "~", "123", "1.5", "1e3", "0x1F",
	"0o17", "017", "+1", "-1", ".5", ".inf", ".nan", "-.inf", "1_000",
	"2001-12-14", "", " lead", "trail ", "- x", "-x", "x-", "? x", "?x", ": x",
	":x", "x:", "x: y", "x:y", "x #y", "x#y", "#x", ",x", "x,y", "[x", "x]",
	"{x", "x}", "&x", "*x", "!x", "|x", ">x", "'x", "\"x", "%x", "@x", "`x",
	"x\"y", "x'y", "---", "--- x", "...", "a\tb", "ü", "日本", "a\\b", "=",
	"<<", "x\x7f", "\x01x", "multi word path", "C:\\x", "x  y", "-", "?", ":",
	"/home/jan/repos/b3tchi/kwi3/main", "/srv/my project (2)", "a\nb",
	"a\nb\n", "1.", "1e", "0b101", "+.5", "e3", "0x", "nan", "inf",
	"x[y", "x{y", "x?y", "x!y", "x&y", "x*y", "x|y", "x>y", "x@y", "x%y",
	"x`y", "x=y", "x-y", "x.y", "x\ty", "Infinity", "-inf", "+inf", "NaN",
	"INF", "infinity", "-nan", "x?", "x!",
}

func nuYAML(t *testing.T, js string) string {
	t.Helper()
	cmd := exec.Command("nu", "-n", "--stdin", "-c", "$in | from json | to yaml")
	cmd.Stdin = strings.NewReader(js)
	out, err := cmd.Output()
	if err != nil {
		t.Fatalf("nu on %s: %v", js, err)
	}
	// `nu -c` prints the result with a newline of its own after the one
	// `to yaml` ends with; `save` writes the string alone
	return strings.TrimSuffix(string(out), "\n")
}

// fromJSON builds a val from JSON, key order kept, as nu's `from json` does.
func fromJSON(t *testing.T, js string) *val {
	d := json.NewDecoder(strings.NewReader(js))
	d.UseNumber()
	var walk func() *val
	walk = func() *val {
		tok, err := d.Token()
		if err != nil && err != io.EOF {
			t.Fatal(err)
		}
		switch x := tok.(type) {
		case json.Delim:
			if x == '{' {
				o := &val{k: kMap}
				for d.More() {
					k, _ := d.Token()
					o.m = append(o.m, kv{k.(string), walk()})
				}
				d.Token()
				return o
			}
			o := &val{k: kList}
			for d.More() {
				o.l = append(o.l, walk())
			}
			d.Token()
			return o
		case string:
			return &val{k: kStr, s: x}
		case json.Number:
			if i, err := x.Int64(); err == nil && !strings.ContainsAny(string(x), ".eE") {
				return &val{k: kInt, i: i}
			}
			f, _ := x.Float64()
			return &val{k: kFloat, f: f}
		case bool:
			return &val{k: kBool, b: x}
		}
		return &val{k: kNull}
	}
	return walk()
}

func TestToYAMLMatchesNu(t *testing.T) {
	if _, err := exec.LookPath("nu"); err != nil {
		t.Skip("no nu: it is the oracle")
	}
	var docs []string
	for _, s := range yamlStrings {
		q, _ := json.Marshal(s)
		docs = append(docs, `{"projects":{"k":{"path":`+string(q)+`}}}`)
		docs = append(docs, `{"projects":{`+string(q)+`:{"path":"/x"}}}`)
	}
	docs = append(docs,
		`{"projects":{}}`,
		`{"projects":{"a":{"path":"/x","ssh":"h"},"b":{"path":"/y"}}}`,
		`{"projects":{"a":{"path":5,"n":null,"t":true,"f":1.5,"g":1.0,"e":[],"m":{}}}}`,
		`{"projects":{"a":{"path":"/x","extra":[1,"two",[3,4],{"k":"v","w":2}],"nested":{"x":{"y":"z"}}}}}`,
		`{"projects":{"a":{"path":"/x","lines":"one\ntwo"}}}`,
	)
	for _, js := range docs {
		want := nuYAML(t, js)
		got := string(toYAML(fromJSON(t, js)))
		if got != want {
			t.Errorf("%s:\n go:\n%s\n nu:\n%s", js, got, want)
		}
	}
}

// What toYAML writes reads back, through data()'s reader, as the same value.
func TestYAMLRoundTrip(t *testing.T) {
	for _, s := range yamlStrings {
		v := &val{k: kMap, m: []kv{{"projects", &val{k: kMap, m: []kv{{s, &val{k: kMap, m: []kv{{"path", &val{k: kStr, s: s}}}}}}}}}}
		var a, b bytes.Buffer
		toJSON(&a, v)
		n, err := parseYAML(toYAML(v))
		if err != nil {
			t.Errorf("%q: %v", s, err)
			continue
		}
		toJSON(&b, n)
		if a.String() != b.String() {
			t.Errorf("%q: wrote %q, read back %s", s, toYAML(v), b.String())
		}
	}
}
