import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

# Outside the repo entirely (XDG data dir), so it can never end up committed
# — nothing to add to .gitignore for a path git's working tree doesn't cover.
DEFAULT_DB_PATH = Path.home() / ".local" / "share" / "jarvis" / "jarvis_audit.db"


def _connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(db_path)
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS audit_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp TEXT NOT NULL,
            action_name TEXT NOT NULL,
            parameters TEXT NOT NULL,
            result_status TEXT NOT NULL,
            reason TEXT
        )
        """
    )
    return conn


def log_action(
    action_name: str,
    parameters: dict,
    result_status: str,
    reason: str | None = None,
    db_path: Path = DEFAULT_DB_PATH,
) -> None:
    """Append one row to the audit log. `result_status` is one of "success",
    "error", "denied", or "awaiting_consent" — consent requests/decisions are
    logged the same way as any other action outcome, not as a separate table.
    """
    conn = _connect(db_path)
    try:
        conn.execute(
            "INSERT INTO audit_log (timestamp, action_name, parameters, result_status, reason) "
            "VALUES (?, ?, ?, ?, ?)",
            (
                datetime.now(tz=timezone.utc).isoformat(),
                action_name,
                json.dumps(parameters),
                result_status,
                reason,
            ),
        )
        conn.commit()
    finally:
        conn.close()
