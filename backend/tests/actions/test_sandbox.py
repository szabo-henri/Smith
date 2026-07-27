import pytest

from jarvis_backend.actions.sandbox import SandboxViolationError, resolve_and_validate


def test_relative_path_inside_root_is_accepted(tmp_path):
    (tmp_path / "sub").mkdir()
    resolved = resolve_and_validate("sub", [str(tmp_path)])
    assert resolved == (tmp_path / "sub").resolve()


def test_absolute_path_inside_root_is_accepted(tmp_path):
    target = tmp_path / "file.txt"
    target.write_text("hi")
    resolved = resolve_and_validate(str(target), [str(tmp_path)])
    assert resolved == target.resolve()


def test_root_itself_is_accepted_via_dot(tmp_path):
    resolved = resolve_and_validate(".", [str(tmp_path)])
    assert resolved == tmp_path.resolve()


def test_relative_traversal_outside_root_is_rejected(tmp_path):
    with pytest.raises(SandboxViolationError):
        resolve_and_validate("../../etc/passwd", [str(tmp_path)])


def test_absolute_path_outside_root_is_rejected(tmp_path):
    with pytest.raises(SandboxViolationError):
        resolve_and_validate("/etc/passwd", [str(tmp_path)])


def test_absolute_path_matching_root_prefix_but_outside_is_rejected(tmp_path):
    # e.g. root = /tmp/foo, candidate = /tmp/foobar — must not pass on a
    # naive string-prefix check.
    sibling = tmp_path.parent / f"{tmp_path.name}-sibling"
    with pytest.raises(SandboxViolationError):
        resolve_and_validate(str(sibling), [str(tmp_path)])


def test_symlink_escaping_root_is_rejected(tmp_path, tmp_path_factory):
    outside = tmp_path_factory.mktemp("outside")
    link = tmp_path / "escape"
    link.symlink_to(outside)
    with pytest.raises(SandboxViolationError):
        resolve_and_validate("escape", [str(tmp_path)])


def test_no_allowed_roots_rejects_everything(tmp_path):
    with pytest.raises(SandboxViolationError):
        resolve_and_validate(str(tmp_path), [])
