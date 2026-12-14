from pathlib import Path

import pytest

from core.directory_manager import DirectoryManager


@pytest.fixture
def manager() -> DirectoryManager:
    return DirectoryManager()


def test_creates_a_nested_folder(manager: DirectoryManager, tmp_path: Path) -> None:
    target = tmp_path / "a" / "b"
    manager.create_directory(target)
    assert target.is_dir()


def test_to_remove_clears_an_existing_folder(
    manager: DirectoryManager, tmp_path: Path
) -> None:
    target = tmp_path / "keep"
    target.mkdir()
    (target / "old.txt").write_text("x")
    manager.create_directory(target, to_remove=True)
    assert target.is_dir()
    assert not (target / "old.txt").exists()


def test_create_directory_reports_a_failure(
    manager: DirectoryManager, tmp_path: Path
) -> None:
    blocker = tmp_path / "file"
    blocker.write_text("x")
    with pytest.raises(OSError, match="Failed to create directory"):
        manager.create_directory(blocker / "child")


def test_removal_failure_is_reported(
    manager: DirectoryManager, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    target = tmp_path / "locked"
    target.mkdir()

    def fail(_path: Path) -> None:
        raise PermissionError("denied")

    monkeypatch.setattr("core.directory_manager.rmtree", fail)
    with pytest.raises(OSError, match="Failed to remove existing directory"):
        manager.create_directory(target, to_remove=True)


def test_creates_subdirectories_and_rejects_non_strings(
    manager: DirectoryManager, tmp_path: Path
) -> None:
    manager.create_subdirectories(tmp_path, ["x", "y"])
    assert (tmp_path / "x").is_dir()
    assert (tmp_path / "y").is_dir()
    with pytest.raises(TypeError):
        manager.create_subdirectories(tmp_path, [1])
