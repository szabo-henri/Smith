from jarvis_backend.actions import protected_files
from jarvis_backend.api import protected_files as protected_files_api


async def test_list_directory_reflects_protected_flag_per_entry(client, monkeypatch, tmp_path):
    db_path = tmp_path / "protected.db"
    monkeypatch.setattr(protected_files, "DEFAULT_DB_PATH", db_path)
    monkeypatch.setattr(protected_files_api.settings, "whitelisted_folders", [str(tmp_path)])

    (tmp_path / "a.txt").write_text("a")
    (tmp_path / "b.txt").write_text("b")
    (tmp_path / "sub").mkdir()
    protected_files.mark_protected(tmp_path / "a.txt", db_path)

    response = await client.get("/protected-files/list", params={"path": "."})
    assert response.status_code == 200
    body = response.json()
    by_name = {e["name"]: e for e in body["entries"]}

    assert by_name["a.txt"]["protected"] is True
    assert by_name["b.txt"]["protected"] is False
    assert by_name["sub"]["is_dir"] is True


async def test_list_directory_hides_noise_directories(client, monkeypatch, tmp_path):
    db_path = tmp_path / "protected.db"
    monkeypatch.setattr(protected_files, "DEFAULT_DB_PATH", db_path)
    monkeypatch.setattr(protected_files_api.settings, "whitelisted_folders", [str(tmp_path)])

    (tmp_path / ".git").mkdir()
    (tmp_path / ".venv").mkdir()
    (tmp_path / "__pycache__").mkdir()
    (tmp_path / "real_folder").mkdir()

    response = await client.get("/protected-files/list", params={"path": "."})
    assert response.status_code == 200
    names = {e["name"] for e in response.json()["entries"]}
    assert names == {"real_folder"}


async def test_list_directory_rejects_path_outside_sandbox(client, monkeypatch, tmp_path):
    monkeypatch.setattr(protected_files_api.settings, "whitelisted_folders", [str(tmp_path / "sandbox")])
    (tmp_path / "sandbox").mkdir()

    response = await client.get("/protected-files/list", params={"path": "/etc"})
    assert response.status_code == 400


async def test_toggle_marks_and_unmarks(client, monkeypatch, tmp_path):
    db_path = tmp_path / "protected.db"
    monkeypatch.setattr(protected_files, "DEFAULT_DB_PATH", db_path)
    monkeypatch.setattr(protected_files_api.settings, "whitelisted_folders", [str(tmp_path)])

    (tmp_path / "important.txt").write_text("x")

    on_response = await client.post(
        "/protected-files/toggle", json={"path": "important.txt", "protected": True}
    )
    assert on_response.status_code == 200
    assert on_response.json()["protected"] is True
    assert protected_files.is_protected(tmp_path / "important.txt", db_path) is True

    off_response = await client.post(
        "/protected-files/toggle", json={"path": "important.txt", "protected": False}
    )
    assert off_response.status_code == 200
    assert off_response.json()["protected"] is False
    assert protected_files.is_protected(tmp_path / "important.txt", db_path) is False


async def test_toggle_rejects_path_outside_sandbox(client, monkeypatch, tmp_path):
    monkeypatch.setattr(protected_files_api.settings, "whitelisted_folders", [str(tmp_path / "sandbox")])
    (tmp_path / "sandbox").mkdir()

    response = await client.post(
        "/protected-files/toggle", json={"path": "/etc/hostname", "protected": True}
    )
    assert response.status_code == 400


async def test_list_protected_endpoint_returns_marked_entries(client, monkeypatch, tmp_path):
    db_path = tmp_path / "protected.db"
    monkeypatch.setattr(protected_files, "DEFAULT_DB_PATH", db_path)
    monkeypatch.setattr(protected_files_api.settings, "whitelisted_folders", [str(tmp_path)])

    (tmp_path / "sub").mkdir()
    protected_files.mark_protected(tmp_path / "sub" / "a.txt", db_path)

    response = await client.get("/protected-files/")
    assert response.status_code == 200
    body = response.json()
    assert len(body) == 1
    assert body[0]["path"] == str(tmp_path / "sub" / "a.txt")
    # Enriched with a sandbox-relative display path and the parent
    # directory's absolute path, so the marking UI's side panel can both
    # show a friendly path and jump the browser straight to it.
    assert body[0]["display_path"] == "sub/a.txt"
    assert body[0]["parent_path"] == str(tmp_path / "sub")
    assert body[0]["marked_at"]


async def test_recent_actions_endpoint_only_includes_move_and_rename(client, monkeypatch, tmp_path):
    audit_db_path = tmp_path / "audit.db"
    monkeypatch.setattr(protected_files_api.audit, "DEFAULT_DB_PATH", audit_db_path)

    protected_files_api.audit.log_action("read_file", {"path": "x"}, "success", db_path=audit_db_path)
    protected_files_api.audit.log_action(
        "move_file", {"source": "a.txt", "destination": "sub/a.txt"}, "success", db_path=audit_db_path
    )
    protected_files_api.audit.log_action(
        "rename_file", {"path": "b.txt", "new_name": "c.txt"}, "blocked", db_path=audit_db_path
    )

    response = await client.get("/protected-files/recent-actions")
    assert response.status_code == 200
    body = response.json()
    assert len(body) == 2
    assert {entry["action_name"] for entry in body} == {"move_file", "rename_file"}


async def test_recent_actions_endpoint_orders_newest_first_and_summarizes(client, monkeypatch, tmp_path):
    audit_db_path = tmp_path / "audit.db"
    monkeypatch.setattr(protected_files_api.audit, "DEFAULT_DB_PATH", audit_db_path)

    protected_files_api.audit.log_action(
        "move_file", {"source": "a.txt", "destination": "b.txt"}, "success", db_path=audit_db_path
    )
    protected_files_api.audit.log_action(
        "rename_file",
        {"path": "old.txt", "new_name": "new.txt"},
        "blocked",
        protected=True,
        db_path=audit_db_path,
    )

    response = await client.get("/protected-files/recent-actions")
    assert response.status_code == 200
    body = response.json()

    assert body[0]["action_name"] == "rename_file"
    assert body[0]["summary"] == "old.txt → new.txt"
    assert body[0]["result_status"] == "blocked"
    assert body[0]["protected"] is True

    assert body[1]["action_name"] == "move_file"
    assert body[1]["summary"] == "a.txt → b.txt"
    assert body[1]["protected"] is False


async def test_recent_actions_endpoint_respects_limit(client, monkeypatch, tmp_path):
    audit_db_path = tmp_path / "audit.db"
    monkeypatch.setattr(protected_files_api.audit, "DEFAULT_DB_PATH", audit_db_path)

    for i in range(5):
        protected_files_api.audit.log_action(
            "rename_file", {"path": str(i), "new_name": "x"}, "success", db_path=audit_db_path
        )

    response = await client.get("/protected-files/recent-actions", params={"limit": 2})
    assert response.status_code == 200
    assert len(response.json()) == 2
