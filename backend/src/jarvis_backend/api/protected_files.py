from pathlib import Path

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from jarvis_backend.actions import audit, consent, protected_files
from jarvis_backend.actions.sandbox import SandboxViolationError, resolve_and_validate
from jarvis_backend.config import settings

# Only these two ever go through the "Simple/strict confirmation" write path
# (see api/websocket.py's _WRITE_ACTIONS) — the journal panel is about
# filesystem-mutating attempts specifically, not every audit-logged action
# (reads, consent grants, etc.), which would just be noise for it.
_JOURNAL_ACTIONS = ("move_file", "rename_file")

router = APIRouter(prefix="/protected-files", tags=["protected-files"])

# Hidden from the marking UI's directory listing — noise no one is ever
# going to mark "important" (VCS internals, dependency/build trees), and
# collectively tens of thousands of entries in this project's own sandbox
# root. Filtered here, at the API layer, rather than in
# actions/filesystem.py's list_directory, which other, unrelated callers
# (the LLM's own list_directory tool) must keep seeing unfiltered.
_NOISE_DIR_NAMES = {
    ".git",
    ".venv",
    "venv",
    "__pycache__",
    ".pytest_cache",
    ".mypy_cache",
    ".dart_tool",
    "build",
    "node_modules",
    ".claude",
}


class ToggleRequest(BaseModel):
    path: str
    protected: bool


def _resolve_or_400(path: str) -> Path:
    try:
        return resolve_and_validate(path, settings.whitelisted_folders)
    except SandboxViolationError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/list")
async def list_directory_for_marking(path: str = ".") -> dict:
    """One directory level at a time (not a full recursive dump — the
    sandbox root is this project's own repo, tens of thousands of files
    once `.venv`/`.git`/build artifacts are counted) — the marking UI drills
    down by calling this again with a child's `path`, mirroring how a file
    manager expands a tree lazily instead of rendering it all upfront.
    """
    target = _resolve_or_400(path)
    if not target.is_dir():
        raise HTTPException(status_code=400, detail=f"'{path}' is not a directory")

    allowed_roots = settings.whitelisted_folders
    entries = []
    for child in sorted(target.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower())):
        if child.name in _NOISE_DIR_NAMES:
            continue
        entries.append(
            {
                "path": str(child),
                "display_path": consent.display_path(child, allowed_roots),
                "name": child.name,
                "is_dir": child.is_dir(),
                "protected": protected_files.is_protected(child, protected_files.DEFAULT_DB_PATH),
            }
        )

    return {
        "path": str(target),
        "display_path": consent.display_path(target, allowed_roots),
        "entries": entries,
    }


@router.get("/")
async def list_protected() -> list[dict]:
    """Every currently-marked path sandbox-wide (not scoped to any one
    directory) — the marking UI's own "Fichiers protégés" side panel, which
    needs to show the full set regardless of which folder is browsed on the
    left. Enriched with `display_path` (relative to the sandbox root, for
    display) and `parent_path` (absolute, so the panel can jump the
    directory browser straight to it) — `actions/protected_files.py` itself
    only stores/returns the raw resolved path, deliberately staying
    unaware of sandbox-relative display concerns.
    """
    allowed_roots = settings.whitelisted_folders
    entries = protected_files.list_protected(protected_files.DEFAULT_DB_PATH)
    return [
        {
            "path": entry["path"],
            "display_path": consent.display_path(Path(entry["path"]), allowed_roots),
            "parent_path": str(Path(entry["path"]).parent),
            "marked_at": entry["marked_at"],
        }
        for entry in entries
    ]


@router.get("/recent-actions")
async def list_recent_actions(limit: int = 20) -> list[dict]:
    """Most-recent-first move_file/rename_file attempts, condensed for the
    marking UI's "Journal récent" panel — full audit detail (raw
    parameters, sandbox rejections, read actions, consent grants) stays in
    the audit log itself, not duplicated here.
    """
    rows = audit.list_recent(audit.DEFAULT_DB_PATH, action_names=_JOURNAL_ACTIONS, limit=limit)
    results = []
    for row in rows:
        params = row["parameters"]
        if row["action_name"] == "move_file":
            summary = f"{params.get('source', '?')} → {params.get('destination', '?')}"
        else:
            summary = f"{params.get('path', '?')} → {params.get('new_name', '?')}"
        results.append(
            {
                "timestamp": row["timestamp"],
                "action_name": row["action_name"],
                "summary": summary,
                "result_status": row["result_status"],
                "protected": row["protected"],
            }
        )
    return results


@router.post("/toggle")
async def toggle_protection(payload: ToggleRequest) -> dict:
    target = _resolve_or_400(payload.path)

    if payload.protected:
        protected_files.mark_protected(target, protected_files.DEFAULT_DB_PATH)
    else:
        protected_files.unmark_protected(target, protected_files.DEFAULT_DB_PATH)

    return {"path": str(target), "protected": payload.protected}
