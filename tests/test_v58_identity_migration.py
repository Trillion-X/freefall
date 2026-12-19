"""Tests for xdive package identity, data folder creation, and package-data completeness."""

from pathlib import Path

from xdive.migrate import migrate_folder, migrate_home_dirs


def test_migrate_folder_moves_once_and_never_overwrites(tmp_path):
    old = tmp_path / ".legacy"
    new = tmp_path / ".xdive"
    old.mkdir()
    (old / "memory.json").write_text('{"keep": 1}')

    assert migrate_folder(old, new, mode=0o700) is True
    assert not old.exists()
    assert (new / "memory.json").read_text() == '{"keep": 1}'

    # Second run is a no-op; recreating old must not overwrite new.
    old.mkdir()
    (old / "memory.json").write_text('{"stale": 2}')
    assert migrate_folder(old, new, mode=0o700) is False
    assert (new / "memory.json").read_text() == '{"keep": 1}'


def test_migrate_home_dirs_creates_private_xdive_dir(tmp_path):
    moved = migrate_home_dirs(tmp_path)
    assert isinstance(moved, dict)
    assert (tmp_path / ".xdive").is_dir()


def test_no_legacy_freefall_package_in_src():
    root = Path(__file__).resolve().parent.parent
    assert not (root / "src" / "freefall").exists()


def test_every_xdive_json_file_is_in_package_data():
    import tomllib

    root = Path(__file__).resolve().parent.parent
    data = tomllib.loads((root / "pyproject.toml").read_text(encoding="utf-8"))
    listed = set(data["tool"]["setuptools"]["package-data"]["xdive"])
    actual = {p.relative_to(root / "src/xdive").as_posix() for p in (root / "src/xdive").rglob("*.json")}
    missing = sorted(actual - listed)
    assert not missing, f"JSON files under src/xdive missing from pyproject.toml package-data: {missing}"
