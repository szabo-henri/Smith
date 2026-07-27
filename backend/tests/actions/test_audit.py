import json
import sqlite3

from jarvis_backend.actions.audit import log_action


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
