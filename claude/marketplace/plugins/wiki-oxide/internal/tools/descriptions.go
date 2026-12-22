package tools

// Tool descriptions: python's docstrings (inspect.cleandoc form).
const (
	descSearch = "Search vault notes via markdown-oxide LSP workspaceSymbol.\n\n" +
		"Returns up to 50 symbols matching `query` substring (case-insensitive).\n" +
		"Each result includes `name`, `kind` (LSP SymbolKind name), and `path`.\n" +
		"LSP-backed — note headings, filenames, and frontmatter/heading tags\n" +
		"surface here. Inline #tag body markers are not indexed by\n" +
		"markdown-oxide; use wiki_grep for raw text lookup."

	descTags = "List vault tags: inline `#tag` markers plus frontmatter tags.\n\n" +
		"Inline body markers come from markdown-oxide LSP workspaceSymbol\n" +
		"(SymbolKind.Constant); CSS hex colours (`#CB4B16`, `#000`) among them\n" +
		"are filtered out. markdown-oxide does not index frontmatter, so\n" +
		"`tags:` / `tag:` entries (list or comma/space string) are parsed from\n" +
		"each note's leading YAML block. All tags are returned as `#name`.\n\n" +
		"`prefix` narrows by leading characters after `#` (e.g. \"v\" → tags\n" +
		"starting with #v). Empty prefix returns all tags."

	descGrep = "Search vault file contents via ripgrep. Returns matching lines with paths.\n\n" +
		"Pattern is treated as a regex by ripgrep. Examples:\n" +
		"  - \"openvpn\"\n" +
		"  - \"^#\\s\"              (top-level headings)\n" +
		"  - \"\\[\\[.+?\\]\\]\"    (any wikilink)"

	descList = "List all markdown files in the vault, relative to the vault root."

	descRoot = "Return the configured vault root path."

	descRead = "Read full content of a wiki note.\n\n" +
		"`name` accepts wikilink-style names (\"ovpn-home\"), relative paths\n" +
		"(\"notes/ovpn-home.md\"), or absolute paths within the vault."

	descPreview = "Compact file preview + backlinks for a wiki note.\n\n" +
		"Returns the first ~1200 chars of the note plus any backlinks found\n" +
		"via ripgrep. For full text use `wiki_read`; for backlinks only use\n" +
		"`wiki_references`. Built directly from the filesystem — no LSP\n" +
		"hover involved (markdown-oxide hover wedges after a few calls)."

	descReferences = "Find backlinks to a wiki note via markdown-oxide LSP references.\n\n" +
		"Backed by `textDocument/references` against the resolved note URI.\n" +
		"Wikilink forms `[[name]]`, `[[name#heading]]`, `[[name|alias]]` and\n" +
		"markdown `](name.md)` style links all surface here, depending on\n" +
		"markdown-oxide's reference resolution."
)
