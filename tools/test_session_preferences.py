import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "mod"))
import hellbox_hop as hop


def load_split():
    spec = importlib.util.spec_from_file_location("split_preferences", ROOT / "hellbox/pages/split.py")
    module = importlib.util.module_from_spec(spec)
    with patch.dict(sys.modules, {
        "build": types.SimpleNamespace(),
        "ui": types.SimpleNamespace(YELLOW="yellow"),
        "pages.base": types.SimpleNamespace(Page=object),
    }):
        spec.loader.exec_module(module)
    return module


class SessionPreferencesTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.patch = patch.multiple(hop, FILE=self.root / "install/hellbox_hop.json",
                                    HUD_CACHE=self.root / "cache/simple-hud.json")
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def test_hud_survives_install_directory_change_in_both_states(self):
        for enabled in (True, False):
            hop.save({"simple_hud": enabled})
            with patch.object(hop, "FILE", self.root / "new-install/hellbox_hop.json"):
                self.assertEqual(hop.load()["simple_hud"], enabled)
                self.assertEqual(hop.values()["simple_hud"], "1" if enabled else "0")

    def test_unrelated_save_preserves_cached_hud(self):
        hop.save({"simple_hud": True})
        hop.save({"bolt_reload": True})
        self.assertTrue(hop.load()["simple_hud"])
        self.assertEqual(json.loads(hop.HUD_CACHE.read_text()), {"simple_hud": True})

    def test_legacy_and_invalid_cache(self):
        hop.FILE.parent.mkdir()
        hop.FILE.write_text('{"simple_hud": true}', encoding="utf-8")
        self.assertTrue(hop.load()["simple_hud"])
        hop.HUD_CACHE.parent.mkdir()
        for text in ('broken', '[]', '{"simple_hud": "false"}'):
            hop.HUD_CACHE.write_text(text, encoding="utf-8")
            self.assertTrue(hop.load()["simple_hud"])
        hop.save({"bolt_reload": True})
        self.assertTrue(json.loads(hop.HUD_CACHE.read_text())["simple_hud"])

    def test_split_reset_clears_all_enable_masks_and_preserves_ratio(self):
        split = load_split()
        split.DIR = str(self.root)
        split.SETTINGS = str(self.root / "hellbox-split.txt")
        for mask in (0, 1, 3, 4, 5, 7):
            split.save_settings(mask, 4, 4, 1778)
            split.reset_session()
            self.assertEqual(split.load_settings(), (0, 4, 4, 1778))
            split.reset_session()
            self.assertEqual(split.load_settings()[0], 0)

    def test_split_reset_missing_or_corrupt_cache(self):
        split = load_split()
        split.DIR = str(self.root)
        split.SETTINGS = str(self.root / "hellbox-split.txt")
        split.reset_session()
        self.assertEqual(split.load_settings()[0], 0)
        Path(split.SETTINGS).write_text("broken", encoding="ascii")
        split.reset_session()
        self.assertEqual(split.load_settings()[0], 0)


if __name__ == "__main__":
    unittest.main()
