package main

// toYAML writes what nushell's `to yaml` writes for the same value, so an
// add/remove leaves the file the nushell module would have left: 2-space indents, a list's items at its key's indent, `{}`/`[]` for
// empty ones, and a string plain unless it would read back as something
// else or start/hold a yaml indicator - then double-quoted, `-` alone
// single-quoted, and a multi-line one a `|-` block. The quoting rule was
// taken from nushell 0.115's own output over a corpus of strings
// (yaml_test.go keeps it there, with nu as the oracle).

import (
	"bytes"
	"fmt"
	"math"
	"regexp"
	"strconv"
	"strings"
)

func toYAML(v *val) []byte {
	var b bytes.Buffer
	if v.k == kMap && len(v.m) > 0 {
		emitMap(&b, v, 0)
	} else if v.k == kList && len(v.l) > 0 {
		emitList(&b, v, 0)
	} else {
		b.WriteString(inline(v, 0))
		b.WriteByte('\n')
	}
	return b.Bytes()
}

func pad(n int) string { return strings.Repeat(" ", n) }

// inline renders a value that fits after "key: " / "- ", or "" for one that
// needs its own lines.
func inline(v *val, indent int) string {
	switch v.k {
	case kNull:
		return "null"
	case kBool:
		return strconv.FormatBool(v.b)
	case kInt:
		return strconv.FormatInt(v.i, 10)
	case kFloat:
		switch {
		case math.IsInf(v.f, 1):
			return ".inf"
		case math.IsInf(v.f, -1):
			return "-.inf"
		case math.IsNaN(v.f):
			return ".nan"
		}
		s := strconv.FormatFloat(v.f, 'f', -1, 64)
		if !strings.Contains(s, ".") {
			s += ".0"
		}
		return s
	case kStr:
		return yamlString(v.s, indent)
	case kList:
		if len(v.l) == 0 {
			return "[]"
		}
	case kMap:
		if len(v.m) == 0 {
			return "{}"
		}
	}
	return ""
}

func emitMap(b *bytes.Buffer, v *val, indent int) {
	for _, e := range v.m {
		b.WriteString(pad(indent))
		b.WriteString(yamlKey(e.k))
		b.WriteByte(':')
		if s := inline(e.v, indent+2); s != "" {
			b.WriteByte(' ')
			b.WriteString(s)
			b.WriteByte('\n')
			continue
		}
		b.WriteByte('\n')
		if e.v.k == kMap {
			emitMap(b, e.v, indent+2)
		} else {
			emitList(b, e.v, indent) // a list sits at its key's indent
		}
	}
}

func emitList(b *bytes.Buffer, v *val, indent int) {
	for _, x := range v.l {
		b.WriteString(pad(indent))
		b.WriteString("-")
		if s := inline(x, indent+2); s != "" {
			b.WriteByte(' ')
			b.WriteString(s)
			b.WriteByte('\n')
			continue
		}
		// a map or a list starts on the dash's line, the rest under it
		var sub bytes.Buffer
		if x.k == kMap {
			emitMap(&sub, x, indent+2)
		} else {
			emitList(&sub, x, indent+2)
		}
		b.WriteByte(' ')
		b.WriteString(strings.TrimPrefix(sub.String(), pad(indent+2)))
	}
}

var (
	reInt   = regexp.MustCompile(`^[-+]?([0-9][0-9_]*|0x[0-9a-fA-F_]+|0o[0-7_]+|0b[01_]+)$`)
	reFloat = regexp.MustCompile(`^[-+]?(\.[0-9]+|[0-9][0-9_]*(\.[0-9_]*)?)([eE][-+]?[0-9]+)?$`)
	reSpec  = regexp.MustCompile(`^[-+]?\.(inf|Inf|INF|nan|NaN|NAN)$`)
)

// ambiguous: a plain scalar that would not read back as this string.
func ambiguous(s string) bool {
	switch s {
	case "~", "null", "Null", "NULL", "true", "True", "TRUE", "false", "False", "FALSE":
		return true
	}
	l := strings.ToLower(s)
	if l == "nan" || strings.TrimPrefix(strings.TrimPrefix(l, "-"), "+") == "inf" && len(l) <= 4 {
		return true // "-nan" and "infinity" stay plain, as nu writes them
	}
	return reInt.MatchString(s) || reFloat.MatchString(s) || reSpec.MatchString(s)
}

// yamlKey: a mapping key is quoted by the value rule and also when it holds
// a flow indicator or a colon anywhere, is the merge key `<<`, or is `-`;
// a multi-line one is double-quoted with \n.
func yamlKey(s string) string {
	if strings.Contains(s, "\n") || s == "-" || s == "<<" ||
		strings.ContainsAny(s, ":,[]{}") || needsQuotes(s) {
		return quote(s)
	}
	return s
}

func yamlString(s string, indent int) string {
	if strings.Contains(s, "\n") {
		// a block one step under its key: |- with no final newline, | with
		// one, |+ with more
		body := strings.TrimRight(s, "\n")
		head := "|-"
		switch n := len(s) - len(body); {
		case n == 1:
			head = "|"
		case n > 1:
			head, body = "|+", s[:len(s)-1]
		}
		var b strings.Builder
		b.WriteString(head)
		for _, l := range strings.Split(body, "\n") {
			b.WriteByte('\n')
			if l != "" {
				b.WriteString(pad(indent))
				b.WriteString(l)
			}
		}
		return b.String()
	}
	if s == "-" {
		return "'-'"
	}
	if needsQuotes(s) {
		return quote(s)
	}
	return s
}

func needsQuotes(s string) bool {
	if s == "" || ambiguous(s) {
		return true
	}
	if s[0] == ' ' || s[len(s)-1] == ' ' {
		return true
	}
	if strings.ContainsAny(s[:1], "#,[{&*!|>'\"%@`:") {
		return true
	}
	if strings.HasPrefix(s, "- ") || strings.HasPrefix(s, "? ") || s == "?" ||
		strings.HasPrefix(s, "---") || strings.HasPrefix(s, "...") {
		return true
	}
	if strings.Contains(s, ": ") || strings.HasSuffix(s, ":") || strings.Contains(s, "#") {
		return true
	}
	for _, r := range s {
		if r < 0x20 || r == 0x7f {
			return true
		}
	}
	return false
}

func quote(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for _, r := range s {
		switch r {
		case '"':
			b.WriteString(`\"`)
		case '\\':
			b.WriteString(`\\`)
		case '\t':
			b.WriteString(`\t`)
		case '\n':
			b.WriteString(`\n`)
		case '\r':
			b.WriteString(`\r`)
		case 0:
			b.WriteString(`\0`)
		default:
			if r < 0x20 || r == 0x7f {
				fmt.Fprintf(&b, `\x%02X`, r)
			} else {
				b.WriteRune(r)
			}
		}
	}
	b.WriteByte('"')
	return b.String()
}
