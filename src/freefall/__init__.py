"""Backward-compatibility alias: `import freefall` transparently resolves to `xdive` (V58)."""

from __future__ import annotations

import importlib
import importlib.abc
import importlib.machinery
import sys


class _FreefallAliasFinder(importlib.abc.MetaPathFinder, importlib.abc.Loader):
    def find_spec(self, fullname, path, target=None):
        if fullname == "freefall" or fullname.startswith("freefall."):
            return importlib.machinery.ModuleSpec(fullname, self, is_package=True)
        return None

    def create_module(self, spec):
        target = "xdive" + spec.name[len("freefall"):]
        mod = importlib.import_module(target)
        sys.modules[spec.name] = mod
        return mod

    def exec_module(self, module):
        pass


if not any(isinstance(f, _FreefallAliasFinder) for f in sys.meta_path):
    sys.meta_path.insert(0, _FreefallAliasFinder())

_xdive = importlib.import_module("xdive")
sys.modules[__name__] = _xdive
