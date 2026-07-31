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
    # `protected` didn't exist in the original schema — `CREATE TABLE IF NOT
    # EXISTS` above is a no-op against a pre-existing DB file, so it has to
    # be added out-of-band for anyone with an audit.db from before Phase 5's
    # protected-files feature. `PRAGMA table_info` + conditional `ALTER
    # TABLE` is idempotent and cheap enough to just run on every connect.
    existing_columns = {row[1] for row in conn.execute("PRAGMA table_info(audit_log)")}
    if "protected" not in existing_columns:
        conn.execute("ALTER TABLE audit_log ADD COLUMN protected INTEGER NOT NULL DEFAULT 0")
    return conn


def log_action(
    action_name: str,
    parameters: dict,
    result_status: str,
    reason: str | None = None,
    protected: bool = False,
    db_path: Path = DEFAULT_DB_PATH,
) -> None:
    """Append one row to the audit log. `result_status` is one of "success",
    "error", "denied", "blocked", or "awaiting_consent" — consent requests/
    decisions are logged the same way as any other action outcome, not as a
    separate table. "denied" is a user's volitional "Refuser" on a
    confirmation card; "blocked" is the sandbox itself refusing a path
    outside every whitelisted root, before any card is ever shown — the two
    must stay distinguishable in the log, since one reflects a user decision
    and the other a system-enforced boundary (see api/websocket.py's
    `_reject_out_of_sandbox`).

    `protected` flags whether this attempt concerned a path marked in
    `actions/protected_files.py` — i.e. whether the *strict* confirmation
    card was shown rather than the simple one — so a later audit/analysis
    pass (or an eventual "auto mode") can tell the two apart without having
    to re-derive it from `parameters` and the current (possibly since
    changed) protected-files table.
    """
    conn = _connect(db_path)
    try:
        conn.execute(
            "INSERT INTO audit_log (timestamp, action_name, parameters, result_status, reason, protected) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (
                datetime.now(tz=timezone.utc).isoformat(),
                action_name,
                json.dumps(parameters),
                result_status,
                reason,
                int(protected),
            ),
        )
        conn.commit()
    finally:
        conn.close()


def list_recent(
    db_path: Path = DEFAULT_DB_PATH,
    action_names: tuple[str, ...] | None = None,
    limit: int = 20,
) -> list[dict]:
    """Most-recent-first rows, optionally restricted to `action_names` — used
    by api/protected_files.py's "Journal récent" panel, which only cares
    about move_file/rename_file attempts, not the whole audit trail.
    """
    conn = _connect(db_path)
    try:
        if action_names:
            placeholders = ", ".join("?" for _ in action_names)
            query = (
                "SELECT timestamp, action_name, parameters, result_status, reason, protected "
                f"FROM audit_log WHERE action_name IN ({placeholders}) ORDER BY id DESC LIMIT ?"
            )
            params: tuple = (*action_names, limit)
        else:
            query = (
                "SELECT timestamp, action_name, parameters, result_status, reason, protected "
                "FROM audit_log ORDER BY id DESC LIMIT ?"
            )
            params = (limit,)

        rows = conn.execute(query, params).fetchall()
        return [
            {
                "timestamp": row[0],
                "action_name": row[1],
                "parameters": json.loads(row[2]),
                "result_status": row[3],
                "reason": row[4],
                "protected": bool(row[5]),
            }
            for row in rows
        ]
    finally:
        conn.close()
