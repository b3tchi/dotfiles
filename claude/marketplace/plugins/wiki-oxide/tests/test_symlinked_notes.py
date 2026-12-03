"""Notes that are symlinks into the repo must be visible to rg-backed tools."""
from pathlib import Path

from server import wiki_grep, wiki_preview


def _link_note(fixture_vault: Path, tmp_path: Path) -> None:
    real = tmp_path / "elsewhere" / "linked.md"
    real.parent.mkdir()
    real.write_text("# Linked\n\nsymlinkmarker [[beta]]\n")
    (fixture_vault / "linked.md").symlink_to(real)


def test_wiki_grep_follows_symlinked_notes(fixture_vault: Path, tmp_path: Path):
    _link_note(fixture_vault, tmp_path)
    results = wiki_grep("symlinkmarker", cwd=str(fixture_vault))
    assert [Path(r["path"]).name for r in results] == ["linked.md"]


def test_wiki_preview_backlinks_include_symlinked_notes(fixture_vault: Path, tmp_path: Path):
    _link_note(fixture_vault, tmp_path)
    result = wiki_preview("beta", cwd=str(fixture_vault))
    assert "linked.md" in {Path(b["path"]).name for b in result["backlinks"]}
