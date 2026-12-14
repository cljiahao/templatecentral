from pathlib import Path

import pytest

from core.directory_manager import DirectoryManager


def test_creates_replaces_and_reports_failures(tmp_path: Path) -> None:
    manager = DirectoryManager()
    target = tmp_path / "a" / "b"
    manager.create_directory(target)
    (target / "old.txt").write_text("x")
    manager.create_directory(target, to_remove=True)
    assert target.is_dir()
    assert not (target / "old.txt").exists()
    (tmp_path / "file").write_text("x")
    with pytest.raises(OSError, match="Failed to create directory"):
        manager.create_directory(tmp_path / "file" / "child")


def test_creates_subdirectories_and_rejects_non_strings(tmp_path: Path) -> None:
    DirectoryManager().create_subdirectories(tmp_path, ["x", "y"])
    assert (tmp_path / "x").is_dir()
    with pytest.raises(TypeError):
        DirectoryManager().create_subdirectories(tmp_path, [1])
