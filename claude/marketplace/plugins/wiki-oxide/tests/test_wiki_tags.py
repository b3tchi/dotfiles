"""wiki_tags must be LSP-backed; frontmatter tags are a documented gap.

Deviation from spec Task 7:
  The spec states markdown-oxide indexes frontmatter/heading tags as
  SymbolKind.Constant (14). Empirical probing shows the opposite:
  - SymbolKind.Constant (14) = inline body `#tag` markers
  - SymbolKind.Key (20) = file/heading anchors (filename#Heading)
  - Frontmatter `tags: [...]` entries = NOT indexed by markdown-oxide at all

  Consequently test_wiki_tags_returns_frontmatter_tags is replaced by
  test_wiki_tags_returns_inline_tags (inline body tags DO surface via kind
  14). The no-rg guard and error path tests are unchanged.
"""
from pathlib import Path

import pytest

from server import wiki_tags


def test_wiki_tags_returns_inline_tags(require_markdown_oxide, tmp_path: Path):
    """Inline body #tag markers surface via LSP as SymbolKind.Constant (14).

    Frontmatter tags are NOT indexed by markdown-oxide — they are absent from
    workspace/symbol results regardless of SymbolKind filter.
    """
    vault = tmp_path / "wiki"
    vault.mkdir()
    (vault / ".moxide.toml").write_text("")
    (vault / "tagged.md").write_text(
        "# Tagged\n\nSome content with #planned and #urgent tags.\n"
    )
    tags = wiki_tags(cwd=str(vault))
    assert isinstance(tags, list)
    assert any(t in ("#planned", "#urgent") for t in tags), (
        f"inline body tags not surfaced; got {tags}"
    )


def test_wiki_tags_empty_vault_returns_empty_list(require_markdown_oxide, tmp_path: Path):
    vault = tmp_path / "empty"
    vault.mkdir()
    (vault / ".moxide.toml").write_text("")
    assert wiki_tags(cwd=str(vault)) == []


def test_wiki_tags_no_rg(monkeypatch, require_markdown_oxide, fixture_vault: Path):
    import subprocess as sp
    real_run = sp.run

    def guarded(args, *a, **kw):
        if isinstance(args, list) and args and args[0] == "rg":
            raise AssertionError("wiki_tags must not invoke ripgrep")
        return real_run(args, *a, **kw)

    monkeypatch.setattr(sp, "run", guarded)
    wiki_tags(cwd=str(fixture_vault))


def test_wiki_tags_no_vault_returns_error(tmp_path: Path):
    result = wiki_tags(cwd=str(tmp_path))
    assert isinstance(result, list)
    assert result and result[0].startswith("error:")


def test_wiki_tags_drops_hex_colours(require_markdown_oxide, fixture_vault: Path):
    # CSS colours in note bodies (`#CB4B16`, `#fdf6e3`, `#000`) are indexed by
    # markdown-oxide as tags; they are noise, not tags. Hex-only words with no
    # digit (#cafe) stay — they are plausible real tags.
    (fixture_vault / "colours.md").write_text(
        "# Colours\n\naccent #CB4B16 bg #fdf6e3 fg #000 alpha #11223344\n\n#cafe #v2\n"
    )
    tags = wiki_tags(cwd=str(fixture_vault))
    for colour in ("#CB4B16", "#fdf6e3", "#000", "#11223344"):
        assert colour not in tags
    assert {"#cafe", "#v2", "#topic-a"} <= set(tags)


def test_wiki_tags_reads_frontmatter_tags(require_markdown_oxide, tmp_path: Path):
    # markdown-oxide does not index frontmatter; wiki_tags reads it itself.
    # Obsidian forms: flow list, block list, comma/space string, `tag:` key,
    # optional leading '#'.
    vault = tmp_path / "wiki"
    vault.mkdir()
    (vault / ".moxide.toml").write_text("")
    (vault / "flow.md").write_text("---\ntags: [infra, '#vpn']\n---\n# Flow\n")
    (vault / "block.md").write_text("---\ntags:\n  - project/akm\n  - draft\n---\n# Block\n")
    (vault / "string.md").write_text("---\ntags: alpha, beta gamma\n---\n# String\n")
    (vault / "single.md").write_text("---\ntag: solo\n---\n# Single\n#inline\n")
    (vault / "broken.md").write_text("---\ntags: [unclosed\n---\n# Broken\n")
    (vault / "late.md").write_text("# Late\n\n---\ntags: [notfrontmatter]\n---\n")
    tags = wiki_tags(cwd=str(vault))
    assert set(tags) == {
        "#infra", "#vpn", "#project/akm", "#draft",
        "#alpha", "#beta", "#gamma", "#solo", "#inline",
    }
    assert tags == sorted(tags)
    assert wiki_tags(prefix="pro", cwd=str(vault)) == ["#project/akm"]
