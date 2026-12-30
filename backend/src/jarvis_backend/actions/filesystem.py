import fnmatch
import logging
import shutil
from datetime import datetime, timezone
from pathlib import Path

from jarvis_backend.actions.sandbox import SandboxViolationError, resolve_and_validate
from jarvis_backend.config import settings

logger = logging.getLogger(__name__)

MAX_READ_FILE_BYTES = 1_000_000
MAX_SEARCH_RESULTS = 50

# Refused outright for read_file/content-search rather than attempting a
# UTF-8 decode that would likely fail anyway (or "succeed" on garbage).
_BINARY_EXTENSIONS = {
    ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".ico", ".webp",
    ".pdf", ".zip", ".tar", ".gz", ".7z", ".rar",
    ".exe", ".dll", ".so", ".bin", ".o", ".class", ".pyc",
    ".sqlite", ".db", ".jar",
    ".woff", ".woff2", ".ttf", ".otf",
    ".mp3", ".mp4", ".mov", ".wav", ".ogg",
}

_GLOB_CHARS = set("*?[")


def _allowed_roots() -> list[str]:
    return settings.whitelisted_folders


def _is_inside_sandbox(path: Path) -> bool:
    """False for a symlink (found while walking a folder) that points outside."""
    try:
        resolve_and_validate(str(path), _allowed_roots())
    except (SandboxViolationError, OSError, RuntimeError):
        return False
    return True


def list_directory(path: str) -> dict:
    """List a directory's immediate contents: name, type, size, mtime."""
    try:
        target = resolve_and_validate(path, _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}

    if not target.exists():
        return {"error": f"'{path}' does not exist"}
    if not target.is_dir():
        return {"error": f"'{path}' is not a directory"}

    try:
        children = sorted(target.iterdir(), key=lambda p: p.name)
    except OSError as exc:
        return {"error": f"failed to list '{path}': {exc}"}

    entries = []
    for entry in children:
        try:
            # A link pointing outside is listed, but its target stays private.
            escapes = entry.is_symlink() and not _is_inside_sandbox(entry)
            stat = entry.lstat() if escapes else entry.stat()
        except OSError:
            continue
        entries.append(
            {
                "name": entry.name,
                "type": "directory" if not escapes and entry.is_dir() else "file",
                "size_bytes": stat.st_size,
                "modified_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(),
            }
        )

    return {"path": str(target), "entries": entries}


def read_file(path: str) -> dict:
    """Read a text file's content. Refuses binaries and files over 1 MB."""
    try:
        target = resolve_and_validate(path, _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}

    if not target.exists():
        return {"error": f"'{path}' does not exist"}
    if not target.is_file():
        return {"error": f"'{path}' is not a file"}
    if target.suffix.lower() in _BINARY_EXTENSIONS:
        return {"error": f"'{path}' looks like a binary file, refusing to read"}

    try:
        size = target.stat().st_size
    except OSError as exc:
        return {"error": f"failed to stat '{path}': {exc}"}
    if size > MAX_READ_FILE_BYTES:
        return {"error": f"'{path}' is {size} bytes, exceeds the 1 MB limit"}

    try:
        content = target.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        return {"error": f"'{path}' isn't valid UTF-8 text, refusing to read"}
    except OSError as exc:
        return {"error": f"failed to read '{path}': {exc}"}

    return {"path": str(target), "content": content, "size_bytes": size}


def _filename_matches(name: str, query: str, is_glob: bool) -> bool:
    if is_glob:
        return fnmatch.fnmatch(name.lower(), query.lower())
    return query.lower() in name.lower()


def search_files(query: str, path: str = ".") -> dict:
    """Search under `path` by filename (glob, e.g. '*.py') or, for plain
    non-glob queries, by text content too. Capped at 50 matches.
    """
    try:
        root = resolve_and_validate(path, _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}

    if not root.exists() or not root.is_dir():
        return {"error": f"'{path}' is not a searchable directory"}

    try:
        candidates = sorted(root.rglob("*"))
    except OSError as exc:
        return {"error": f"failed to search '{path}': {exc}"}

    is_glob = bool(_GLOB_CHARS & set(query))
    matches: list[dict] = []

    for candidate in candidates:
        if len(matches) >= MAX_SEARCH_RESULTS:
            break
        if not _is_inside_sandbox(candidate) or not candidate.is_file():
            continue

        if _filename_matches(candidate.name, query, is_glob):
            matches.append({"path": str(candidate), "match_type": "filename"})
            continue

        if is_glob or candidate.suffix.lower() in _BINARY_EXTENSIONS:
            continue

        try:
            if candidate.stat().st_size > MAX_READ_FILE_BYTES:
                continue
            text = candidate.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue

        if query.lower() in text.lower():
            matches.append({"path": str(candidate), "match_type": "content"})

    return {
        "query": query,
        "matches": matches,
        "truncated": len(matches) >= MAX_SEARCH_RESULTS,
    }


def validate_filename(name: str) -> str | None:
    """Returns an error message if `name` isn't a safe bare filename (no path
    separators, not "." or ".."), else None. Shared with the websocket layer
    (see api/websocket.py's pre-consent path checks) so a traversal attempt
    via `new_name` is rejected identically whether it's caught before a
    confirmation card is even shown or here, inside the action itself.
    """
    if not name or "/" in name or name in {".", ".."}:
        return f"'{name}' n'est pas un nom de fichier valide"
    return None


def move_file(source: str, destination: str) -> dict:
    """Move (or move-and-rename) a file or directory. If `destination` is an
    existing directory, `source` is moved into it keeping its name;
    otherwise `destination` is used as the exact new path. Refuses to
    overwrite anything already at the final destination.
    """
    try:
        source_path = resolve_and_validate(source, _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}
    try:
        destination_path = resolve_and_validate(destination, _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}

    logger.debug(
        f"[path-debug] move_file: source raw='{source}' -> '{source_path}' "
        f"(exists={source_path.exists()}); destination raw='{destination}' -> '{destination_path}'"
    )

    if not source_path.exists():
        return {"error": f"'{source}' does not exist"}

    final_path = destination_path / source_path.name if destination_path.is_dir() else destination_path

    if final_path.exists():
        return {"error": f"'{final_path.name}' already exists at the destination, refusing to overwrite"}

    try:
        shutil.move(str(source_path), str(final_path))
    except OSError as exc:
        return {"error": f"failed to move '{source}' to '{destination}': {exc}"}

    return {"source": str(source_path), "destination": str(final_path)}


def rename_file(path: str, new_name: str) -> dict:
    """Rename a file or directory in place, keeping it in the same
    directory. `new_name` must be a plain filename — no path separators.
    Refuses to overwrite anything already at the new name.
    """
    try:
        target = resolve_and_validate(path, _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}

    logger.debug(
        f"[path-debug] rename_file: path raw='{path}' -> '{target}' (exists={target.exists()}); "
        f"new_name='{new_name}'"
    )

    if not target.exists():
        return {"error": f"'{path}' does not exist"}

    name_error = validate_filename(new_name)
    if name_error is not None:
        return {"error": name_error}

    try:
        new_path = resolve_and_validate(str(target.parent / new_name), _allowed_roots())
    except SandboxViolationError as exc:
        return {"error": str(exc)}

    if new_path.exists():
        return {"error": f"'{new_name}' already exists, refusing to overwrite"}

    try:
        target.rename(new_path)
    except OSError as exc:
        return {"error": f"failed to rename '{path}' to '{new_name}': {exc}"}

    return {"source": str(target), "destination": str(new_path)}
