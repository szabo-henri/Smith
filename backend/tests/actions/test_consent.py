from jarvis_backend.actions.consent import (
    authorize_project,
    clear_session,
    display_path,
    is_project_authorized,
    project_for_path,
)


def test_authorization_persists_for_same_session(tmp_path):
    project = tmp_path / "backend"
    assert not is_project_authorized("session-a", project)
    authorize_project("session-a", project)
    assert is_project_authorized("session-a", project)


def test_authorization_does_not_leak_to_other_sessions(tmp_path):
    project = tmp_path / "backend"
    authorize_project("session-a", project)
    assert not is_project_authorized("session-b", project)


def test_denial_is_not_recorded_as_authorization(tmp_path):
    project = tmp_path / "backend"
    # Simulates the websocket handler's denial path: it simply never calls
    # authorize_project() when the user says no.
    assert not is_project_authorized("session-a", project)


def test_clear_session_revokes_all_authorizations(tmp_path):
    project = tmp_path / "backend"
    authorize_project("session-a", project)
    clear_session("session-a")
    assert not is_project_authorized("session-a", project)


def test_project_for_path_is_first_level_subfolder(tmp_path):
    root = tmp_path
    (root / "backend" / "src").mkdir(parents=True)
    resolved_file = (root / "backend" / "src" / "main.py").resolve()

    project = project_for_path(resolved_file, [str(root)])

    assert project == (root / "backend").resolve()


def test_project_for_path_root_itself(tmp_path):
    project = project_for_path(tmp_path.resolve(), [str(tmp_path)])
    assert project == tmp_path.resolve()


def test_display_path_is_relative_to_root(tmp_path):
    (tmp_path / "backend").mkdir()
    project = project_for_path((tmp_path / "backend").resolve(), [str(tmp_path)])
    assert display_path(project, [str(tmp_path)]) == "backend"


def test_display_path_for_root_itself_uses_root_name(tmp_path):
    assert display_path(tmp_path.resolve(), [str(tmp_path)]) == tmp_path.name
