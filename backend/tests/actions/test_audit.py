import json
import sqlite3

from jarvis_backend.actions.audit import list_recent, log_action


def _rows(db_path):
    conn = sqlite3.connect(db_path)
    try:
        return conn.execute(
            "SELECT action_name, parameters, result_status, reason FROM audit_log ORDER BY id"
        ).fetchall()
    finally:
        conn.close()


def test_log_action_writes_a_row(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("read_file", {"path": "notes.txt"}, "success", db_path=db_path)

    rows = _rows(db_path)
    assert len(rows) == 1
    action_name, parameters, result_status, reason = rows[0]
    assert action_name == "read_file"
    assert json.loads(parameters) == {"path": "notes.txt"}
    assert result_status == "success"
    assert reason is None


def test_log_action_records_consent_decisions(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action(
        "read_file", {"path": "x"}, "awaiting_consent", reason="project not yet authorized", db_path=db_path
    )
    log_action("read_file", {"path": "x"}, "denied", reason="user denied consent", db_path=db_path)

    statuses = [row[2] for row in _rows(db_path)]
    assert statuses == ["awaiting_consent", "denied"]


def test_log_action_creates_parent_directory(tmp_path):
    db_path = tmp_path / "nested" / "does" / "not" / "exist" / "audit.db"
    log_action("list_directory", {"path": "."}, "success", db_path=db_path)
    assert db_path.exists()


def test_sandbox_violation_is_logged_as_denied(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("read_file", {"path": "/etc/passwd"}, "denied", reason="outside sandbox", db_path=db_path)

    action_name, _parameters, result_status, reason = _rows(db_path)[0]
    assert action_name == "read_file"
    assert result_status == "denied"
    assert reason == "outside sandbox"


def test_protected_flag_defaults_to_false(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("rename_file", {"path": "x"}, "success", db_path=db_path)

    conn = sqlite3.connect(db_path)
    try:
        protected = conn.execute("SELECT protected FROM audit_log").fetchone()[0]
    finally:
        conn.close()
    assert protected == 0


def test_protected_flag_recorded_when_set(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("rename_file", {"path": "x"}, "awaiting_consent", protected=True, db_path=db_path)

    conn = sqlite3.connect(db_path)
    try:
        protected = conn.execute("SELECT protected FROM audit_log").fetchone()[0]
    finally:
        conn.close()
    assert protected == 1


def test_protected_column_is_added_to_a_pre_existing_db_without_it(tmp_path):
    """Migration path for anyone with an audit.db from before Phase 5's
    protected-files feature — `CREATE TABLE IF NOT EXISTS` alone is a no-op
    against a table that already exists without the new column, so
    `_connect` must `ALTER TABLE` it in instead of every subsequent insert
    failing with "table audit_log has no column named protected".
    """
    db_path = tmp_path / "audit.db"
    conn = sqlite3.connect(db_path)
    conn.execute(
        """
        CREATE TABLE audit_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp TEXT NOT NULL,
            action_name TEXT NOT NULL,
            parameters TEXT NOT NULL,
            result_status TEXT NOT NULL,
            reason TEXT
        )
        """
    )
    conn.commit()
    conn.close()

    log_action("read_file", {"path": "x"}, "success", db_path=db_path)

    action_name, _parameters, result_status, _reason = _rows(db_path)[0]
    assert action_name == "read_file"
    assert result_status == "success"


def test_list_recent_returns_newest_first(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("rename_file", {"path": "a"}, "success", db_path=db_path)
    log_action("rename_file", {"path": "b"}, "success", db_path=db_path)
    log_action("rename_file", {"path": "c"}, "success", db_path=db_path)

    rows = list_recent(db_path)
    assert [r["parameters"]["path"] for r in rows] == ["c", "b", "a"]


def test_list_recent_filters_by_action_names(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("read_file", {"path": "a"}, "success", db_path=db_path)
    log_action("move_file", {"source": "a", "destination": "b"}, "success", db_path=db_path)
    log_action("rename_file", {"path": "a", "new_name": "b"}, "success", db_path=db_path)

    rows = list_recent(db_path, action_names=("move_file", "rename_file"))
    assert {r["action_name"] for r in rows} == {"move_file", "rename_file"}


def test_list_recent_respects_limit(tmp_path):
    db_path = tmp_path / "audit.db"
    for i in range(5):
        log_action("rename_file", {"path": str(i)}, "success", db_path=db_path)

    rows = list_recent(db_path, limit=2)
    assert len(rows) == 2
    assert [r["parameters"]["path"] for r in rows] == ["4", "3"]


def test_list_recent_includes_protected_flag(tmp_path):
    db_path = tmp_path / "audit.db"
    log_action("rename_file", {"path": "a"}, "success", protected=True, db_path=db_path)

    rows = list_recent(db_path)
    assert rows[0]["protected"] is True
