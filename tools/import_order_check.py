"""Check that app.py's top-level imports work before paths.setup() adds the mod folder to sys.path.

The packaged HellBox.exe only has hellbox/ code inside; mod/ is read from disk and put on sys.path
by paths.setup() in App.__init__. Anything app.py imports at the top must not import a mod/ module
at import time (2026-12-03: hub_telemetry imported safe_write at the top and the exe would not start).

Usage: python tools/import_order_check.py
"""
import ast
import importlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HB = os.path.join(ROOT, "hellbox")
MOD = os.path.normcase(os.path.join(ROOT, "mod"))


def top_level_imports(path):
    tree = ast.parse(open(path, encoding="utf-8").read())
    names = []
    for node in tree.body:
        if isinstance(node, ast.Import):
            names += [a.name.split(".")[0] for a in node.names]
        elif isinstance(node, ast.ImportFrom) and node.module and node.level == 0:
            names.append(node.module.split(".")[0])
    return names


def main():
    sys.path[:] = [p for p in sys.path if p and os.path.normcase(os.path.abspath(p)) not in (MOD, os.path.normcase(ROOT))]
    sys.path.insert(0, HB)
    bad = []
    for name in top_level_imports(os.path.join(HB, "app.py")):
        if os.path.isfile(os.path.join(HB, name + ".py")):
            try:
                importlib.import_module(name)
            except ModuleNotFoundError as e:
                bad.append(f"{name}: {e}")
    if bad:
        print("FAIL: app.py top-level imports need the mod folder before paths.setup():")
        for b in bad:
            print("  " + b)
        return 1
    print("import order OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
