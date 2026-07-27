import fnmatch
from datetime import datetime, timezone

from jarvis_backend.actions.sandbox import SandboxViolationError, resolve_and_validate
from jarvis_backend.config import settings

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
            stat = entry.stat()
        except OSError:
            continue
        entries.append(
            {
                "name": entry.name,
                "type": "directory" if entry.is_dir() else "file",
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
        if not candidate.is_file():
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
