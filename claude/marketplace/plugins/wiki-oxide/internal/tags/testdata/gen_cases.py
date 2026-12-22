# GENERATOR (not a test): regenerates python_cases.json from the python
# reference in ../../../server.py. Run:
#   uv run --with pyyaml python3 gen_cases.py > python_cases.json
# Expected tags are python's own _note_frontmatter_tags output (sorted);
# "crash" marks inputs where python raises a non-YAMLError exception.
import json, re, sys, pathlib, yaml

src = (pathlib.Path(__file__).resolve().parents[3] / "server.py").read_text()
a = src.index("def _frontmatter_end")
b = src.index("def _frontmatter_tags")
ns = {"re": re, "yaml": yaml}
exec(src[a:b], ns)
note = ns["_note_frontmatter_tags"]

def fm(body, close="---"):
    return "---\n" + body + "\n" + close + "\n"

C = {
 "list": fm("tags: [a, b]"),
 "block list": fm("tags:\n  - a\n  - b"),
 "comma string": fm("tags: a, b,c"),
 "space string": fm("tags: a b  c"),
 "tag key": fm("tag: solo"),
 "both keys": fm("tags: [a]\ntag: b"),
 "leading hash": fm("tags: ['#a', '##b', '# c']"),
 "hash comment": fm("tags: #a"),
 "empty items": fm("tags: [a, '', ' ', '#']"),
 "int": fm("tags: 2024"),
 "list mixed int": fm("tags: [a, 1]"),
 "bool yes": fm("tags: yes"),
 "bool No": fm("tags: No"),
 "bool on": fm("tags: on"),
 "bool off": fm("tags: OFF"),
 "bool true": fm("tags: true"),
 "bool False": fm("tags: False"),
 "list bools": fm("tags: [yes, no, on, off, true, Y, n]"),
 "null": fm("tags:"),
 "null tilde": fm("tags: ~"),
 "null word": fm("tags: null"),
 "list nulls": fm("tags: [~, null, a]"),
 "float": fm("tags: 1.5"),
 "float exp": fm("tags: 1.0e+3"),
 "float big": fm("tags: 1e3"),
 "float small": fm("tags: [0.00001, 1e-7]"),
 "float large": fm("tags: [1.0e+20, 123456789012345678.0]"),
 "float inf": fm("tags: [.inf, -.inf, .NaN]"),
 "float trailing dot": fm("tags: [1., .5]"),
 "int underscore": fm("tags: [1_000, 0x1F, 0b101, 0o17, 017, 0777, 089]"),
 "int signs": fm("tags: [+5, -5, 007]"),
 "int huge": fm("tags: 123456789012345678901234567890"),
 "sexagesimal": fm("tags: [1:30, 190:20:30, 1:30.5]"),
 "date": fm("tags: 2024-01-02"),
 "date list": fm("tags: [2024-01-02, 2024-1-2]"),
 "datetime": fm("tags: 2001-12-14t21:59:43.10-05:00"),
 "datetime space": fm("tags: 2001-12-14 21:59:43.10"),
 "datetime z": fm("tags: 2001-12-14T21:59:43Z"),
 "datetime tz short": fm("tags: 2001-12-14T21:59:43+5"),
 "datetime frac": fm("tags: 2001-12-14T21:59:43.123456789"),
 "date invalid": fm("tags: 2024-13-45"),
 "quoted int": fm("tags: '2024'"),
 "quoted bool": fm("tags: 'yes'"),
 "tagged str": fm("tags: !!str 123"),
 "tagged int": fm("tags: !!int '7'"),
 "nested list": fm("tags: [[a, b], c]"),
 "nested map": fm("tags: [{a: 1}, c]"),
 "map value": fm("tags: {a: 1, b: x}"),
 "map empty": fm("tags: {}"),
 "list empty": fm("tags: []"),
 "list of str quote": fm("tags: [\"it's\", 'say \"hi\"', 'both '' and \"']"),
 "str special": fm("tags: [\"tab\\there\", \"nl\\nx\", \"uni\\u00e9\"]"),
 "nested str": fm("tags: [[\"it's\", 'é', 1.5, yes, ~]]"),
 "nested map str": fm("tags: [{k: v, 1: 2, yes: no}]"),
 "nested date": fm("tags: [[2024-01-02]]"),
 "alias": fm("x: &a [p, q]\ntags: *a"),
 "alias scalar": fm("x: &a hello\ntags: [*a, *a]"),
 "dup keys": fm("tags: [a]\ntags: [b]"),
 "dup keys null last": fm("tags: [a]\ntags:"),
 "merge key": fm("base: &b {tags: [m]}\n<<: *b"),
 "quoted key": fm("\"tags\": [q]"),
 "int key": fm("1: a\ntags: [k]"),
 "other keys": fm("title: x\naliases: [y]"),
 "scalar document": fm("just text"),
 "list document": fm("- a\n- b"),
 "empty frontmatter": "---\n---\nbody\n",
 "empty text": "",
 "no fence": "tags: [a]\n",
 "unclosed": "---\ntags: [a]\nbody\n",
 "dots close": fm("tags: [a]", "..."),
 "fence trailing space": "---  \ntags: [a]\n--- \n",
 "fence leading space": " ---\ntags: [a]\n---\n",
 "malformed": fm("tags: [a, b"),
 "malformed colon": fm("tags: a: b"),
 "malformed tab": fm("tags:\n\t- a"),
 "malformed dup anchor": fm("a: &x 1\nb: *y"),
 "crlf": "---\r\ntags: [a, b]\r\n---\r\nbody\r\n",
 "crlf string": "---\r\ntags: x y\r\n---\r\n",
 "cr only": "---\rtags: [a]\r---\r",
 "unicode sep": "---\ntags: [a]\u2028tag: b\n---\n",
 "vt ff": "---\x0b\ntags: [a]\x0c\n---\n",
 "nel": "---\ntags: [a]\x85tag: b\n---\n",
 "string nbsp": fm("tags: 'a\u00a0b'"),
 "string 1c": fm("tags: \"a\\x1cb\""),
 "string unicode": fm("tags: [été, 日本]"),
 "hash only": fm("tags: '#'"),
 "nested hash": fm("tags: 'a/b, #c/d'"),
 "multi docs": fm("tags: [a]\n---\ntags: [b]"),
 "multi docs dots": "---\ntags: [a]\n...\ntags: [b]\n---\n",
 "block scalar": fm("tags: |\n  a b\n  c"),
 "folded scalar": fm("tags: >\n  a b\n  c"),
 "multiline plain": fm("tags: a\n  b\n  c"),
 "key with spaces": fm("tags : [s]"),
 "tags upper": fm("Tags: [u]"),
 "cafe": fm("tags: [cafe, cafe1, 12345]"),
 "float underscore": fm("tags: [1_0.5, 1_.5]"),
 "bool str mix": fm("tags: [Yes, yEs, y, Y, N, NO]"),
 "inf plain": fm("tags: [inf, nan, Infinity]"),
 "float neg exp": fm("tags: [1.5e-3, 1.5E+3, 1.5e3]"),
 "ver": fm("tags: [1.2.3, 1.10]"),
 "zero": fm("tags: [0, -0, 00, 0.0]"),
}
out = []
for name, text in C.items():
    try:
        tags = sorted(note(text))
        out.append({"name": name, "text": text, "tags": tags})
    except Exception as e:
        out.append({"name": name, "text": text, "crash": type(e).__name__})
json.dump(out, sys.stdout, ensure_ascii=False, indent=1)
print()
