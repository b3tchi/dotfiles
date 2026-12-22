// Package tags ports wiki-oxide's frontmatter tag logic from server.py
// (_HEX_COLOUR_RE, _frontmatter_end, _note_frontmatter_tags).
//
// Python reads frontmatter with PyYAML (YAML 1.1); Go's yaml.v3 is YAML 1.2.
// The two disagree on scalars (`yes`, `on`, `010`, `2024-01-02`, ...), and
// python then stringifies with str(item). To stay byte-identical this package
// uses yaml.v3 only as a parser (yaml.Node tree) and re-resolves every plain
// scalar with PyYAML's YAML 1.1 rules, then formats with python's str()/repr().
package tags

import (
	"errors"
	"fmt"
	"io"
	"math"
	"math/big"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"gopkg.in/yaml.v3"
)

// IsHexColour reports whether name is a CSS hex colour as python's
// _HEX_COLOUR_RE.fullmatch: '#', 3/4/6/8 hex digits, at least one 0-9.
func IsHexColour(name string) bool {
	if len(name) < 1 || name[0] != '#' {
		return false
	}
	rest := name[1:]
	switch len(rest) {
	case 3, 4, 6, 8:
	default:
		return false
	}
	digit := false
	for i := 0; i < len(rest); i++ {
		c := rest[i]
		switch {
		case c >= '0' && c <= '9':
			digit = true
		case c >= 'a' && c <= 'f', c >= 'A' && c <= 'F':
		default:
			return false
		}
	}
	return digit
}

// pyIsSpace mirrors python str.isspace for one rune.
func pyIsSpace(r rune) bool {
	return unicode.IsSpace(r) || (r >= 0x1c && r <= 0x1f)
}

func pyStrip(s string) string { return strings.TrimFunc(s, pyIsSpace) }

// PySplitLines mirrors python str.splitlines() (no keepends).
func PySplitLines(s string) []string {
	var out []string
	start := 0
	i := 0
	for i < len(s) {
		r, size := utf8.DecodeRuneInString(s[i:])
		switch r {
		case '\n', '\v', '\f', 0x1c, 0x1d, 0x1e, 0x85, 0x2028, 0x2029:
			out = append(out, s[start:i])
			i += size
			start = i
		case '\r':
			out = append(out, s[start:i])
			i += size
			if i < len(s) && s[i] == '\n' {
				i++
			}
			start = i
		default:
			i += size
		}
	}
	if start < len(s) {
		out = append(out, s[start:])
	}
	return out
}

// FrontmatterEnd returns the 0-based index of the closing fence (--- or ...)
// when lines[0] is a --- fence, else -1.
func FrontmatterEnd(lines []string) int {
	if len(lines) == 0 || pyStrip(lines[0]) != "---" {
		return -1
	}
	for i := 1; i < len(lines); i++ {
		if t := pyStrip(lines[i]); t == "---" || t == "..." {
			return i
		}
	}
	return -1
}

// NoteTags returns the frontmatter tags of one note as sorted, unique
// "#name" strings; malformed YAML or a non-mapping gives nil.
func NoteTags(text string) []string {
	lines := PySplitLines(text)
	end := FrontmatterEnd(lines)
	if end < 0 {
		return nil
	}
	meta, err := parseMeta(strings.Join(lines[1:end], "\n"))
	if err != nil || meta == nil {
		return nil
	}
	set := map[string]struct{}{}
	for _, key := range []string{"tags", "tag"} {
		raw, ok := meta.get(key)
		if !ok || raw == nil {
			continue
		}
		var items []string
		if l, isList := raw.([]any); isList {
			for _, it := range l {
				items = append(items, pyStr(it))
			}
		} else {
			items = splitCommaSpace(pyStr(raw))
		}
		for _, it := range items {
			name := strings.TrimLeft(pyStrip(it), "#")
			if name != "" {
				set["#"+name] = struct{}{}
			}
		}
	}
	if len(set) == 0 {
		return nil
	}
	out := make([]string, 0, len(set))
	for k := range set {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// splitCommaSpace mirrors re.split(r"[,\s]+", s) (empty pieces kept; the
// caller drops them).
func splitCommaSpace(s string) []string {
	var out []string
	cur := strings.Builder{}
	inSep := false
	for _, r := range s {
		if r == ',' || pyIsSpace(r) {
			if !inSep {
				out = append(out, cur.String())
				cur.Reset()
				inSep = true
			}
			continue
		}
		inSep = false
		cur.WriteRune(r)
	}
	out = append(out, cur.String())
	return out
}

// ---- YAML 1.1 construction (PyYAML safe_load emulation) ----

type pyDict struct {
	keys []any
	vals []any
}

func (d *pyDict) get(key string) (any, bool) {
	for i, k := range d.keys {
		if s, ok := k.(string); ok && s == key {
			return d.vals[i], true
		}
	}
	return nil, false
}

func (d *pyDict) set(k, v any) {
	rk := hashKey(k)
	for i, ek := range d.keys {
		if hashKey(ek) == rk {
			d.vals[i] = v
			return
		}
	}
	d.keys = append(d.keys, k)
	d.vals = append(d.vals, v)
}

// hashKey mirrors python dict key equality: True == 1 == 1.0.
func hashKey(k any) string {
	switch x := k.(type) {
	case bool:
		if x {
			return "n:1"
		}
		return "n:0"
	case *big.Int:
		return "n:" + x.String()
	case float64:
		if x == math.Trunc(x) && !math.IsInf(x, 0) {
			return "n:" + new(big.Float).SetFloat64(x).Text('f', 0)
		}
	}
	return fmt.Sprintf("%T:%s", k, pyRepr(k))
}

type pyDate struct{ y, m, d int }
type pyDateTime struct {
	y, m, d, hh, mm, ss, us int
	tz                      bool
	offsetSec               int
}

var errYAML = errors.New("yaml: not constructible")

func parseMeta(src string) (*pyDict, error) {
	for _, r := range src {
		// PyYAML Reader.NON_PRINTABLE
		if !(r == 0x09 || r == 0x0a || r == 0x0d || (r >= 0x20 && r <= 0x7e) ||
			r == 0x85 || (r >= 0xa0 && r <= 0xd7ff) || (r >= 0xe000 && r <= 0xfffd) ||
			(r >= 0x10000 && r <= 0x10ffff)) {
			return nil, errYAML
		}
	}
	dec := yaml.NewDecoder(strings.NewReader(src))
	var doc yaml.Node
	if err := dec.Decode(&doc); err != nil {
		if errors.Is(err, io.EOF) {
			return nil, nil
		}
		return nil, err
	}
	var extra yaml.Node
	if err := dec.Decode(&extra); !errors.Is(err, io.EOF) {
		return nil, errYAML // PyYAML safe_load rejects multiple documents
	}
	if doc.Kind != yaml.DocumentNode || len(doc.Content) == 0 {
		return nil, nil
	}
	v, err := construct(doc.Content[0], 0)
	if err != nil {
		return nil, err
	}
	d, _ := v.(*pyDict)
	return d, nil
}

const maxDepth = 100

func construct(n *yaml.Node, depth int) (any, error) {
	if depth > maxDepth {
		return nil, errYAML
	}
	switch n.Kind {
	case yaml.AliasNode:
		if n.Alias == nil {
			return nil, errYAML
		}
		return construct(n.Alias, depth+1)
	case yaml.ScalarNode:
		return constructScalar(n)
	case yaml.SequenceNode:
		if err := checkCollectionTag(n); err != nil {
			return nil, err
		}
		out := make([]any, 0, len(n.Content))
		for _, c := range n.Content {
			v, err := construct(c, depth+1)
			if err != nil {
				return nil, err
			}
			out = append(out, v)
		}
		return out, nil
	case yaml.MappingNode:
		if err := checkCollectionTag(n); err != nil {
			return nil, err
		}
		pairs, err := flattenMapping(n, depth)
		if err != nil {
			return nil, err
		}
		d := &pyDict{}
		for i := 0; i+1 < len(pairs); i += 2 {
			if k := resolveAlias(pairs[i]); k.Kind != yaml.ScalarNode {
				return nil, errYAML // unhashable key
			}
			k, err := construct(pairs[i], depth+1)
			if err != nil {
				return nil, err
			}
			v, err := construct(pairs[i+1], depth+1)
			if err != nil {
				return nil, err
			}
			d.set(k, v)
		}
		return d, nil
	}
	return nil, errYAML
}

func resolveAlias(n *yaml.Node) *yaml.Node {
	for n.Kind == yaml.AliasNode && n.Alias != nil {
		n = n.Alias
	}
	return n
}

func checkCollectionTag(n *yaml.Node) error {
	if n.Style&yaml.TaggedStyle == 0 {
		return nil
	}
	switch n.Tag {
	case "!!seq", "!!map":
		return nil
	}
	return errYAML // unknown or unsupported tag: safe_load raises
}

func isMerge(k *yaml.Node) bool {
	return k.Kind == yaml.ScalarNode && k.Value == "<<" &&
		k.Style&(yaml.DoubleQuotedStyle|yaml.SingleQuotedStyle|yaml.LiteralStyle|yaml.FoldedStyle) == 0
}

// flattenMapping mirrors SafeConstructor.flatten_mapping: merged pairs first
// (earlier merge sources win), own pairs after so they override.
func flattenMapping(n *yaml.Node, depth int) ([]*yaml.Node, error) {
	if depth > maxDepth {
		return nil, errYAML
	}
	var own, merged []*yaml.Node
	for i := 0; i+1 < len(n.Content); i += 2 {
		k, v := n.Content[i], n.Content[i+1]
		if !isMerge(k) {
			own = append(own, k, v)
			continue
		}
		v = resolveAlias(v)
		switch v.Kind {
		case yaml.MappingNode:
			p, err := flattenMapping(v, depth+1)
			if err != nil {
				return nil, err
			}
			merged = append(merged, p...)
		case yaml.SequenceNode:
			var sub [][]*yaml.Node
			for _, c := range v.Content {
				c = resolveAlias(c)
				if c.Kind != yaml.MappingNode {
					return nil, errYAML
				}
				p, err := flattenMapping(c, depth+1)
				if err != nil {
					return nil, err
				}
				sub = append(sub, p)
			}
			for j := len(sub) - 1; j >= 0; j-- {
				merged = append(merged, sub[j]...)
			}
		default:
			return nil, errYAML
		}
	}
	return append(merged, own...), nil
}

var (
	reBool  = regexp.MustCompile(`^(?:yes|Yes|YES|no|No|NO|true|True|TRUE|false|False|FALSE|on|On|ON|off|Off|OFF)$`)
	reFloat = regexp.MustCompile(`^(?:[-+]?(?:[0-9][0-9_]*)\.[0-9_]*(?:[eE][-+][0-9]+)?` +
		`|\.[0-9][0-9_]*(?:[eE][-+][0-9]+)?` +
		`|[-+]?[0-9][0-9_]*(?::[0-5]?[0-9])+\.[0-9_]*` +
		`|[-+]?\.(?:inf|Inf|INF)` +
		`|\.(?:nan|NaN|NAN))$`)
	reInt = regexp.MustCompile(`^(?:[-+]?0b[0-1_]+` +
		`|[-+]?0[0-7_]+` +
		`|[-+]?(?:0|[1-9][0-9_]*)` +
		`|[-+]?0x[0-9a-fA-F_]+` +
		`|[-+]?[1-9][0-9_]*(?::[0-5]?[0-9])+)$`)
	reNull = regexp.MustCompile(`^(?:~|null|Null|NULL|)$`)
	reTS   = regexp.MustCompile(`^(?:[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]` +
		`|[0-9][0-9][0-9][0-9]-[0-9][0-9]?-[0-9][0-9]?` +
		`(?:[Tt]|[ \t]+)[0-9][0-9]?:[0-9][0-9]:[0-9][0-9](?:\.[0-9]*)?` +
		`(?:[ \t]*(?:Z|[-+][0-9][0-9]?(?::[0-9][0-9])?))?)$`)
	reTSParts = regexp.MustCompile(`^([0-9]{4})-([0-9][0-9]?)-([0-9][0-9]?)` +
		`(?:(?:[Tt]|[ \t]+)([0-9][0-9]?):([0-9][0-9]):([0-9][0-9])(?:\.([0-9]*))?` +
		`(?:[ \t]*(Z|([-+])([0-9][0-9]?)(?::([0-9][0-9]))?))?)?$`)
)

func constructScalar(n *yaml.Node) (any, error) {
	const quoted = yaml.DoubleQuotedStyle | yaml.SingleQuotedStyle | yaml.LiteralStyle | yaml.FoldedStyle
	if n.Style&yaml.TaggedStyle != 0 {
		switch n.Tag {
		case "!!str":
			return n.Value, nil
		case "!!int":
			return constructInt(n.Value)
		case "!!float":
			return constructFloat(n.Value)
		case "!!bool":
			switch strings.ToLower(n.Value) {
			case "yes", "true", "on":
				return true, nil
			case "no", "false", "off":
				return false, nil
			}
			return nil, errYAML
		case "!!null":
			return nil, nil
		case "!!timestamp":
			return constructTimestamp(n.Value)
		}
		return nil, errYAML
	}
	if n.Style&quoted != 0 {
		return n.Value, nil
	}
	v := n.Value
	switch {
	case reBool.MatchString(v):
		switch strings.ToLower(v) {
		case "yes", "true", "on":
			return true, nil
		}
		return false, nil
	case reFloat.MatchString(v):
		return constructFloat(v)
	case reInt.MatchString(v):
		return constructInt(v)
	case reNull.MatchString(v):
		return nil, nil
	case reTS.MatchString(v):
		return constructTimestamp(v)
	}
	return v, nil
}

func constructInt(s string) (any, error) {
	v := strings.ReplaceAll(s, "_", "")
	neg := false
	if v != "" && (v[0] == '-' || v[0] == '+') {
		neg = v[0] == '-'
		v = v[1:]
	}
	r := new(big.Int)
	switch {
	case v == "0":
	case strings.HasPrefix(v, "0b"):
		if _, ok := r.SetString(v[2:], 2); !ok {
			return nil, errYAML
		}
	case strings.HasPrefix(v, "0x"):
		if _, ok := r.SetString(v[2:], 16); !ok {
			return nil, errYAML
		}
	case strings.HasPrefix(v, "0"):
		if _, ok := r.SetString(v, 8); !ok {
			return nil, errYAML
		}
	case strings.Contains(v, ":"):
		parts := strings.Split(v, ":")
		base := big.NewInt(1)
		for i := len(parts) - 1; i >= 0; i-- {
			p, ok := new(big.Int).SetString(parts[i], 10)
			if !ok {
				return nil, errYAML
			}
			r.Add(r, p.Mul(p, base))
			base = new(big.Int).Mul(base, big.NewInt(60))
		}
	default:
		if _, ok := r.SetString(v, 10); !ok {
			return nil, errYAML
		}
	}
	if neg {
		r.Neg(r)
	}
	return r, nil
}

func constructFloat(s string) (any, error) {
	v := strings.ToLower(strings.ReplaceAll(s, "_", ""))
	sign := 1.0
	if v != "" && (v[0] == '-' || v[0] == '+') {
		if v[0] == '-' {
			sign = -1
		}
		v = v[1:]
	}
	switch v {
	case ".inf":
		return sign * math.Inf(1), nil
	case ".nan":
		return math.NaN(), nil
	}
	if strings.Contains(v, ":") {
		parts := strings.Split(v, ":")
		base, val := 1.0, 0.0
		for i := len(parts) - 1; i >= 0; i-- {
			p, err := strconv.ParseFloat(parts[i], 64)
			if err != nil {
				return nil, errYAML
			}
			val += p * base
			base *= 60
		}
		return sign * val, nil
	}
	f, err := strconv.ParseFloat(v, 64)
	if err != nil && !errors.Is(err, strconv.ErrRange) {
		return nil, errYAML
	}
	return sign * f, nil
}

func constructTimestamp(s string) (any, error) {
	m := reTSParts.FindStringSubmatch(s)
	if m == nil {
		return nil, errYAML
	}
	y, _ := strconv.Atoi(m[1])
	mo, _ := strconv.Atoi(m[2])
	d, _ := strconv.Atoi(m[3])
	if y < 1 || mo < 1 || mo > 12 || d < 1 ||
		d > time.Date(y, time.Month(mo)+1, 0, 0, 0, 0, 0, time.UTC).Day() {
		return nil, errYAML // python ValueError
	}
	if m[4] == "" {
		return pyDate{y, mo, d}, nil
	}
	hh, _ := strconv.Atoi(m[4])
	mm, _ := strconv.Atoi(m[5])
	ss, _ := strconv.Atoi(m[6])
	if hh > 23 || mm > 59 || ss > 59 {
		return nil, errYAML
	}
	us := 0
	if frac := m[7]; frac != "" {
		if len(frac) > 6 {
			frac = frac[:6]
		}
		for len(frac) < 6 {
			frac += "0"
		}
		us, _ = strconv.Atoi(frac)
	}
	dt := pyDateTime{y: y, m: mo, d: d, hh: hh, mm: mm, ss: ss, us: us}
	if m[8] != "" {
		dt.tz = true
		if m[8] != "Z" {
			th, _ := strconv.Atoi(m[10])
			tm := 0
			if m[11] != "" {
				tm, _ = strconv.Atoi(m[11])
			}
			off := th*3600 + tm*60
			if m[9] == "-" {
				off = -off
			}
			if off <= -86400 || off >= 86400 {
				return nil, errYAML
			}
			dt.offsetSec = off
		}
	}
	return dt, nil
}

// ---- python str() / repr() ----

func pyStr(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case pyDateTime:
		s := fmt.Sprintf("%04d-%02d-%02d %02d:%02d:%02d", x.y, x.m, x.d, x.hh, x.mm, x.ss)
		if x.us != 0 {
			s += fmt.Sprintf(".%06d", x.us)
		}
		if x.tz {
			off, sign := x.offsetSec, "+"
			if off < 0 {
				off, sign = -off, "-"
			}
			s += fmt.Sprintf("%s%02d:%02d", sign, off/3600, off%3600/60)
		}
		return s
	case pyDate:
		return fmt.Sprintf("%04d-%02d-%02d", x.y, x.m, x.d)
	}
	return pyRepr(v)
}

func pyRepr(v any) string {
	switch x := v.(type) {
	case nil:
		return "None"
	case bool:
		if x {
			return "True"
		}
		return "False"
	case *big.Int:
		return x.String()
	case float64:
		return pyFloat(x)
	case string:
		return pyStrRepr(x)
	case pyDate:
		return fmt.Sprintf("datetime.date(%d, %d, %d)", x.y, x.m, x.d)
	case pyDateTime:
		f := []int{x.y, x.m, x.d, x.hh, x.mm, x.ss, x.us}
		if f[6] == 0 {
			f = f[:6]
			if f[5] == 0 {
				f = f[:5]
			}
		}
		parts := make([]string, len(f))
		for i, n := range f {
			parts[i] = strconv.Itoa(n)
		}
		s := "datetime.datetime(" + strings.Join(parts, ", ")
		if x.tz {
			if x.offsetSec == 0 {
				s += ", tzinfo=datetime.timezone.utc"
			} else {
				days, secs := floorDiv(x.offsetSec, 86400)
				var td []string
				if days != 0 {
					td = append(td, fmt.Sprintf("days=%d", days))
				}
				if secs != 0 {
					td = append(td, fmt.Sprintf("seconds=%d", secs))
				}
				s += ", tzinfo=datetime.timezone(datetime.timedelta(" + strings.Join(td, ", ") + "))"
			}
		}
		return s + ")"
	case []any:
		parts := make([]string, len(x))
		for i, e := range x {
			parts[i] = pyRepr(e)
		}
		return "[" + strings.Join(parts, ", ") + "]"
	case *pyDict:
		parts := make([]string, len(x.keys))
		for i := range x.keys {
			parts[i] = pyRepr(x.keys[i]) + ": " + pyRepr(x.vals[i])
		}
		return "{" + strings.Join(parts, ", ") + "}"
	}
	return fmt.Sprint(v)
}

func floorDiv(a, b int) (q, r int) {
	q = a / b
	r = a % b
	if r < 0 {
		q--
		r += b
	}
	return
}

// pyFloat mirrors python float repr (shortest round-trip; exponent form when
// exp < -4 or >= 16).
func pyFloat(f float64) string {
	switch {
	case math.IsNaN(f):
		return "nan"
	case math.IsInf(f, 1):
		return "inf"
	case math.IsInf(f, -1):
		return "-inf"
	}
	e := strconv.FormatFloat(f, 'e', -1, 64) // d.ddde±XX
	idx := strings.IndexByte(e, 'e')
	exp, _ := strconv.Atoi(e[idx+1:])
	if exp >= -4 && exp < 16 {
		s := strconv.FormatFloat(f, 'f', -1, 64)
		if !strings.Contains(s, ".") {
			s += ".0"
		}
		return s
	}
	mant := e[:idx]
	sign := "+"
	if exp < 0 {
		sign, exp = "-", -exp
	}
	return fmt.Sprintf("%se%s%02d", mant, sign, exp)
}

// pyStrRepr mirrors python repr(str).
func pyStrRepr(s string) string {
	quote := byte('\'')
	if strings.Contains(s, "'") && !strings.Contains(s, `"`) {
		quote = '"'
	}
	var b strings.Builder
	b.WriteByte(quote)
	for _, r := range s {
		switch {
		case r == rune(quote) || r == '\\':
			b.WriteByte('\\')
			b.WriteRune(r)
		case r == '\n':
			b.WriteString(`\n`)
		case r == '\r':
			b.WriteString(`\r`)
		case r == '\t':
			b.WriteString(`\t`)
		case r < 0x20 || r == 0x7f:
			fmt.Fprintf(&b, `\x%02x`, r)
		case r < 0x7f:
			b.WriteRune(r)
		case unicode.IsPrint(r):
			b.WriteRune(r)
		case r <= 0xff:
			fmt.Fprintf(&b, `\x%02x`, r)
		case r <= 0xffff:
			fmt.Fprintf(&b, `\u%04x`, r)
		default:
			fmt.Fprintf(&b, `\U%08x`, r)
		}
	}
	b.WriteByte(quote)
	return b.String()
}
