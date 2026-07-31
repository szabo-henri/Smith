from pathlib import Path

from jarvis_backend.actions.protected_files import (
    is_protected,
    list_protected,
    mark_protected,
    unmark_protected,
)


def test_mark_then_is_protected(tmp_path):
    db_path = tmp_path / "protected.db"
    target = tmp_path / "important.txt"

    assert is_protected(target, db_path) is False
    mark_protected(target, db_path)
    assert is_protected(target, db_path) is True


def test_unmark_reverts_to_unprotected(tmp_path):
    db_path = tmp_path / "protected.db"
    target = tmp_path / "important.txt"

    mark_protected(target, db_path)
    assert is_protected(target, db_path) is True
    unmark_protected(target, db_path)
    assert is_protected(target, db_path) is False


def test_unmark_a_never_marked_path_is_a_no_op(tmp_path):
    db_path = tmp_path / "protected.db"
    target = tmp_path / "never_marked.txt"

    unmark_protected(target, db_path)
    assert is_protected(target, db_path) is False


def test_mark_is_idempotent_not_a_duplicate_row(tmp_path):
    db_path = tmp_path / "protected.db"
    target = tmp_path / "important.txt"

    mark_protected(target, db_path)
    mark_protected(target, db_path)

    entries = list_protected(db_path)
    assert len(entries) == 1
    assert entries[0]["path"] == str(target)


def test_list_protected_returns_path_and_marked_at(tmp_path):
    db_path = tmp_path / "protected.db"
    a = tmp_path / "a.txt"
    b = tmp_path / "b.txt"

    mark_protected(a, db_path)
    mark_protected(b, db_path)

    entries = list_protected(db_path)
    paths = {e["path"] for e in entries}
    assert paths == {str(a), str(b)}
    assert all(e["marked_at"] for e in entries)


def test_protected_files_keyed_on_resolved_absolute_string(tmp_path):
    """Storage does exact-string lookups (see module doc) — callers are
    responsible for resolving via sandbox.resolve_and_validate first, so two
    different-looking-but-equivalent raw strings for the same file must be
    marked/checked using the *same* canonical Path, not independently.
    """
    db_path = tmp_path / "protected.db"
    resolved = Path(tmp_path / "sub" / "file.txt")

    mark_protected(resolved, db_path)
    assert is_protected(Path(str(resolved)), db_path) is True
