from pathlib import Path


class SandboxViolationError(Exception):
    """Raised when a resolved path escapes every allowed root."""


def resolve_and_validate(path: str, allowed_roots: list[str]) -> Path:
    """Resolve `path` to a canonical, symlink-free absolute Path and verify it
    stays inside one of `allowed_roots`.

    Relative paths are resolved against each allowed root in turn — never
    against the process's working directory, which would make the sandbox
    check meaningless. Callers (the LLM, via function calling) should pass
    paths relative to the sandbox root, or absolute paths already inside it.
    """
    resolved_roots = [Path(root).expanduser().resolve() for root in allowed_roots]
    raw = Path(path).expanduser()

    candidates = (
        [raw.resolve()] if raw.is_absolute() else [(root / raw).resolve() for root in resolved_roots]
    )

    for candidate in candidates:
        for root in resolved_roots:
            if candidate == root or root in candidate.parents:
                return candidate

    raise SandboxViolationError(f"'{path}' is outside every allowed root")
