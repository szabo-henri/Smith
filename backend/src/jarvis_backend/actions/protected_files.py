"""SQLite-backed storage for "important" files/directories — see CLAUDE.md's
Phase 5 note. A path is either marked protected or it isn't; no intermediate
levels. Mirrors actions/audit.py's `_connect` + `CREATE TABLE IF NOT EXISTS`
pattern rather than introducing a second DB-access style.

Paths are always stored and looked up as the canonical, resolved absolute
string `resolve_and_validate` produces — never the raw string a caller typed
— so `is_protected` can do an exact-string lookup instead of re-resolving
symlinks/`..`/`~` on every check.
"""

import sqlite3
from datetime import datetime, timezone
from pathlib import Path

DEFAULT_DB_PATH = Path.home() / ".local" / "share" / "jarvis" / "jarvis_protected_files.db"


def _connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(db_path)
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS protected_files (
            path TEXT PRIMARY KEY,
            marked_at TEXT NOT NULL
        )
        """
    )
    return conn


def mark_protected(path: Path, db_path: Path = DEFAULT_DB_PATH) -> None:
    """Idempotent: re-marking an already-protected path just refreshes
    `marked_at` rather than erroring.
    """
    conn = _connect(db_path)
    try:
        conn.execute(
            "INSERT INTO protected_files (path, marked_at) VALUES (?, ?) "
            "ON CONFLICT(path) DO UPDATE SET marked_at = excluded.marked_at",
            (str(path), datetime.now(tz=timezone.utc).isoformat()),
        )
        conn.commit()
    finally:
        conn.close()


def unmark_protected(path: Path, db_path: Path = DEFAULT_DB_PATH) -> None:
    """Removing a path that isn't marked is a no-op, not an error — matches
    the toggle UI's "set to OFF" semantics regardless of prior state.
    """
    conn = _connect(db_path)
    try:
        conn.execute("DELETE FROM protected_files WHERE path = ?", (str(path),))
        conn.commit()
    finally:
        conn.close()


def is_protected(path: Path, db_path: Path = DEFAULT_DB_PATH) -> bool:
    conn = _connect(db_path)
    try:
        row = conn.execute(
            "SELECT 1 FROM protected_files WHERE path = ?", (str(path),)
        ).fetchone()
        return row is not None
    finally:
        conn.close()


def list_protected(db_path: Path = DEFAULT_DB_PATH) -> list[dict]:
    conn = _connect(db_path)
    try:
        rows = conn.execute(
            "SELECT path, marked_at FROM protected_files ORDER BY path"
        ).fetchall()
        return [{"path": row[0], "marked_at": row[1]} for row in rows]
    finally:
        conn.close()
