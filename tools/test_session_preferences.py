"""PR #5（HalfSugar）的两条规则，在临时文件夹里核对（不碰真实设置）：

1. 「简化 HUD」另存在 APPDATA 的 simple-hud.json，换程序目录后还记得（开 / 关两种都要对）；
2. 「分头行动」只在这次 HellBox 开着时有效：play_modes.clear_split() 把 split 从 event 里去掉，其余设置一个字不动。

    python tools\\test_session_preferences.py
"""
import importlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "mod"))
sys.path.insert(0, str(ROOT / "hellbox"))
import hellbox_hop as hop  # noqa: E402


class SimpleHudCacheTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        p = patch.multiple(hop, FILE=self.root / "install/hellbox_hop.json", HUD_CACHE=self.root / "cache/simple-hud.json")
        p.start()
        self.addCleanup(p.stop)

    def test_survives_install_directory_change(self):
        for enabled in (True, False):
            hop.save({"simple_hud": enabled})
            with patch.object(hop, "FILE", self.root / "new-install/hellbox_hop.json"):
                self.assertEqual(hop.load()["simple_hud"], enabled)
                self.assertEqual(hop.values()["simple_hud"], "1" if enabled else "0")

    def test_unrelated_save_keeps_hud(self):
        hop.save({"simple_hud": True})
        hop.save({"bolt_reload": True})
        self.assertTrue(hop.load()["simple_hud"])
        cached = json.loads(hop.HUD_CACHE.read_text())
        self.assertEqual(cached["simple_hud"], True)
        self.assertEqual(cached["center_map"], True)

    def test_center_map_default_on_and_toggle(self):
        self.assertTrue(hop.load()["center_map"])
        self.assertEqual(hop.values()["center_map"], "1")
        hop.save({"center_map": False})
        with patch.object(hop, "FILE", self.root / "new-install/hellbox_hop.json"):
            self.assertFalse(hop.load()["center_map"])
            self.assertEqual(hop.values()["center_map"], "0")

    def test_old_settings_and_bad_cache(self):
        hop.FILE.parent.mkdir()
        hop.FILE.write_text('{"simple_hud": true}', encoding="utf-8")
        self.assertTrue(hop.load()["simple_hud"])
        hop.HUD_CACHE.parent.mkdir()
        for text in ("broken", "[]", '{"simple_hud": "false"}'):
            hop.HUD_CACHE.write_text(text, encoding="utf-8")
            self.assertTrue(hop.load()["simple_hud"])


class ClearSplitTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        p = patch.dict(os.environ, {"APPDATA": self.temp.name})
        p.start()
        self.addCleanup(p.stop)
        import paths  # noqa: F401  （play_modes 导入要用）
        if "pages.play_modes" in sys.modules:
            self.pm = importlib.reload(sys.modules["pages.play_modes"])
        else:
            self.pm = importlib.import_module("pages.play_modes")
        os.makedirs(self.pm.HB_DIR, exist_ok=True)

    def write(self, event):
        text = f"HBPLAY1\ncustom=1\nfollow=1\ncond=\nevent={event}\ndrop=a,b\nenv=\nterrain=30000000\n"
        with open(self.pm.PLAY, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        return text

    def read(self):
        with open(self.pm.PLAY, encoding="utf-8", newline="") as f:
            return f.read()

    def test_removes_only_split(self):
        before = self.write("drop,split,env")
        self.assertTrue(self.pm.clear_split())
        self.assertEqual(self.read(), before.replace("event=drop,split,env", "event=drop,env"))
        self.assertFalse(self.pm.clear_split())

    def test_no_split_no_write(self):
        before = self.write("drop")
        self.assertFalse(self.pm.clear_split())
        self.assertEqual(self.read(), before)

    def test_missing_or_foreign_file(self):
        self.assertFalse(self.pm.clear_split())
        with open(self.pm.PLAY, "w", encoding="utf-8") as f:
            f.write("not a play file\nevent=split\n")
        self.assertFalse(self.pm.clear_split())


if __name__ == "__main__":
    unittest.main()
