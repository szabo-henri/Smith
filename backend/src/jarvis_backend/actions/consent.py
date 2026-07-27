from pathlib import Path

from jarvis_backend.actions.sandbox import SandboxViolationError

# session_id -> set of authorized "project" root strings, in memory only.
# Cleared on disconnect (see clear_session) — never persisted, never shared
# across sessions/conversations. Long-term/cross-session memory is Phase 3.
_authorized_projects: dict[str, set[str]] = {}


def project_for_path(resolved_path: Path, allowed_roots: list[str]) -> Path:
    """The "project" a path belongs to: the first path segment directly under
    whichever whitelisted root contains it, or the root itself if the path
    *is* that root. This is the granularity consent is requested/granted at
    — e.g. under root `~/Documents/Smith`, both `backend/` and
    `backend/src/jarvis_backend/main.py` belong to project `backend`.
    """
    for root in allowed_roots:
        root_path = Path(root).expanduser().resolve()
        if resolved_path == root_path:
            return root_path
        if root_path in resolved_path.parents:
            relative = resolved_path.relative_to(root_path)
            return root_path / relative.parts[0]

    raise SandboxViolationError(f"'{resolved_path}' is not under any allowed root")


def display_path(project_path: Path, allowed_roots: list[str]) -> str:
    """Short, relative-to-root string for showing the project in the UI."""
    for root in allowed_roots:
        root_path = Path(root).expanduser().resolve()
        try:
            relative = project_path.relative_to(root_path)
        except ValueError:
            continue
        return str(relative) if str(relative) != "." else root_path.name
    return str(project_path)


def is_project_authorized(session_id: str, project_path: Path) -> bool:
    return str(project_path) in _authorized_projects.get(session_id, set())


def authorize_project(session_id: str, project_path: Path) -> None:
    _authorized_projects.setdefault(session_id, set()).add(str(project_path))


def clear_session(session_id: str) -> None:
    """Drops every authorization granted in this session — call on disconnect."""
    _authorized_projects.pop(session_id, None)
