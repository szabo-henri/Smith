import pytest

from jarvis_backend.actions.filesystem import (
    list_directory,
    move_file,
    read_file,
    rename_file,
    search_files,
    validate_filename,
)
from jarvis_backend.config import settings


@pytest.fixture
def sandbox(tmp_path, monkeypatch):
    (tmp_path / "sub").mkdir()
    (tmp_path / "notes.txt").write_text("hello world\nsecond line\n")
    (tmp_path / "sub" / "code.py").write_text("def hello():\n    return 42\n")
    (tmp_path / "image.png").write_bytes(b"\x89PNG\r\n\x1a\nnot really a png")
    monkeypatch.setattr(settings, "whitelisted_folders", [str(tmp_path)])
    return tmp_path


def test_list_directory_lists_entries(sandbox):
    result = list_directory(str(sandbox))
    names = {entry["name"] for entry in result["entries"]}
    assert names == {"sub", "notes.txt", "image.png"}
    sub_entry = next(e for e in result["entries"] if e["name"] == "sub")
    assert sub_entry["type"] == "directory"


def test_list_directory_rejects_path_outside_sandbox(sandbox):
    result = list_directory("/etc")
    assert "error" in result


def test_list_directory_rejects_missing_path(sandbox):
    result = list_directory("does-not-exist")
    assert "error" in result


def test_read_file_returns_content(sandbox):
    result = read_file("notes.txt")
    assert result["content"] == "hello world\nsecond line\n"
    assert result["size_bytes"] == len("hello world\nsecond line\n")


def test_read_file_rejects_binary_extension(sandbox):
    result = read_file("image.png")
    assert "error" in result


def test_read_file_rejects_oversized_file(sandbox):
    big = sandbox / "big.txt"
    big.write_text("x" * 1_000_001)
    result = read_file("big.txt")
    assert "error" in result


def test_read_file_rejects_path_outside_sandbox(sandbox):
    result = read_file("/etc/passwd")
    assert "error" in result


def test_search_files_by_glob(sandbox):
    result = search_files("*.py", str(sandbox))
    paths = {m["path"] for m in result["matches"]}
    assert str((sandbox / "sub" / "code.py").resolve()) in paths


def test_search_files_by_content(sandbox):
    result = search_files("second line", str(sandbox))
    paths = {m["path"] for m in result["matches"]}
    assert str((sandbox / "notes.txt").resolve()) in paths


def test_search_files_by_filename_substring(sandbox):
    result = search_files("notes", str(sandbox))
    paths = {m["path"] for m in result["matches"]}
    assert str((sandbox / "notes.txt").resolve()) in paths


def test_search_files_caps_at_50_results(sandbox, monkeypatch):
    monkeypatch.setattr("jarvis_backend.actions.filesystem.MAX_SEARCH_RESULTS", 2)
    for i in range(5):
        (sandbox / f"match_{i}.txt").write_text("x")
    result = search_files("match", str(sandbox))
    assert len(result["matches"]) == 2
    assert result["truncated"] is True


def test_validate_filename_rejects_separators_and_dots():
    assert validate_filename("a/b.txt") is not None
    assert validate_filename("..") is not None
    assert validate_filename(".") is not None
    assert validate_filename("") is not None
    assert validate_filename("valid_name.txt") is None


def test_move_file_moves_into_existing_directory(sandbox):
    result = move_file("notes.txt", "sub")
    assert "error" not in result
    assert not (sandbox / "notes.txt").exists()
    assert (sandbox / "sub" / "notes.txt").exists()


def test_move_file_with_exact_destination_path_renames_too(sandbox):
    result = move_file("notes.txt", "sub/renamed.txt")
    assert "error" not in result
    assert not (sandbox / "notes.txt").exists()
    assert (sandbox / "sub" / "renamed.txt").exists()


def test_move_file_refuses_to_overwrite_existing_destination(sandbox):
    (sandbox / "sub" / "notes.txt").write_text("already here")
    result = move_file("notes.txt", "sub/notes.txt")
    assert "error" in result
    assert (sandbox / "notes.txt").exists()
    assert (sandbox / "sub" / "notes.txt").read_text() == "already here"


def test_move_file_rejects_missing_source(sandbox):
    result = move_file("does-not-exist.txt", "sub")
    assert "error" in result


def test_move_file_rejects_source_outside_sandbox(sandbox):
    result = move_file("/etc/hostname", "sub")
    assert "error" in result


def test_move_file_rejects_destination_outside_sandbox(sandbox):
    result = move_file("notes.txt", "/tmp/elsewhere.txt")
    assert "error" in result
    assert (sandbox / "notes.txt").exists()


def test_rename_file_renames_in_place(sandbox):
    result = rename_file("notes.txt", "renamed.txt")
    assert "error" not in result
    assert not (sandbox / "notes.txt").exists()
    assert (sandbox / "renamed.txt").exists()


def test_rename_file_refuses_to_overwrite_existing_name(sandbox):
    result = rename_file("notes.txt", "sub")
    assert "error" in result
    assert (sandbox / "notes.txt").exists()


def test_rename_file_rejects_path_separators_in_new_name(sandbox):
    result = rename_file("notes.txt", "../escaped.txt")
    assert "error" in result
    assert (sandbox / "notes.txt").exists()


def test_rename_file_rejects_missing_source(sandbox):
    result = rename_file("does-not-exist.txt", "renamed.txt")
    assert "error" in result


@pytest.fixture
def link_to_outside(sandbox, tmp_path_factory):
    outside = tmp_path_factory.mktemp("outside")
    (outside / "secret.txt").write_text("TOPSECRET")
    (sandbox / "link.txt").symlink_to(outside / "secret.txt")
    (sandbox / "linkdir").symlink_to(outside, target_is_directory=True)
    return sandbox


def test_search_files_does_not_follow_links_out_of_the_sandbox(link_to_outside):
    assert search_files("TOPSECRET")["matches"] == []
    assert search_files("secret")["matches"] == []


def test_list_directory_does_not_describe_the_target_of_an_outside_link(link_to_outside):
    entries = {e["name"]: e for e in list_directory(str(link_to_outside))["entries"]}
    assert entries["linkdir"]["type"] == "file"
    assert entries["link.txt"]["size_bytes"] == (link_to_outside / "link.txt").lstat().st_size


def test_read_file_rejects_a_link_out_of_the_sandbox(link_to_outside):
    assert "error" in read_file("link.txt")
