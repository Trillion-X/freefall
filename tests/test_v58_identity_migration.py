"""Tests for V58 identity rename: xdive package, freefall compatibility shim, and data folder migration."""

import importlib
import sys
from pathlib import Path

from xdive.migrate import migrate_folder, migrate_home_dirs


def test_migrate_folder_moves_once_and_never_overwrites(tmp_path):
    old = tmp_path / ".freefall"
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


def test_migrate_home_dirs_moves_all_legacy_folders(tmp_path):
    (tmp_path / ".freefall").mkdir()
    (tmp_path / ".freefall/tasks.sqlite").write_text("db")
    if sys.platform == "darwin":
        (tmp_path / "Library/Application Support/Freefall").mkdir(parents=True)
        (tmp_path / "Library/Application Support/Freefall/readiness.json").write_text("{}")
        (tmp_path / "Library/Logs/Freefall").mkdir(parents=True)
        (tmp_path / "Library/Logs/Freefall/brain.log").write_text("ok")

    moved = migrate_home_dirs(tmp_path)
    assert moved["data"] is True
    assert (tmp_path / ".xdive/tasks.sqlite").read_text() == "db"
    if sys.platform == "darwin":
        assert moved["support"] is True
        assert moved["logs"] is True
        assert (tmp_path / "Library/Application Support/xdive/readiness.json").read_text() == "{}"
        assert (tmp_path / "Library/Logs/xdive/brain.log").read_text() == "ok"


def test_freefall_compat_shim_resolves_to_xdive():
    ff = importlib.import_module("freefall")
    xd = importlib.import_module("xdive")
    assert ff is xd
    ff_srv = importlib.import_module("freefall.server")
    xd_srv = importlib.import_module("xdive.server")
    assert ff_srv is xd_srv


def test_every_xdive_json_file_is_in_package_data():
    import tomllib

    root = Path(__file__).resolve().parent.parent
    data = tomllib.loads((root / "pyproject.toml").read_text(encoding="utf-8"))
    listed = set(data["tool"]["setuptools"]["package-data"]["xdive"])
    actual = {p.relative_to(root / "src/xdive").as_posix() for p in (root / "src/xdive").rglob("*.json")}
    missing = sorted(actual - listed)
    assert not missing, f"JSON files under src/xdive missing from pyproject.toml package-data: {missing}"
