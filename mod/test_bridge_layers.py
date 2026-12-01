"""Offline regression tests; no game installation or game files required.

Run: python -m unittest discover -s mod -p 'test_bridge_layers.py' -v
"""
import hashlib
import json
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build
import camera_stack
import patch_files


def tiny(value, boot=False):
    """Synthetic stripped LuaJIT prototype, matching BridgeCore's test fixture."""
    body = bytearray([3 if boot else 2, 0, 16 if boot else 2, 0,
                      2 if boot else 1, 0, 2, 37, 0, 0, 0, 71, 0, 1, 0])
    camera_stack._put_uleb(body, len(value) + 5)
    body.extend(value.encode('ascii'))
    chunk = bytearray(camera_stack.LJ_HEADER)
    if boot:
        # Real game boot already has children and enough registers for hooks.
        chunk.extend(tiny('child')[5:-1])
        body.append(0)  # KGC_CHILD
    camera_stack._put_uleb(chunk, len(body))
    return bytes(chunk + body + b'\0')


class BridgeLayerTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.contents = self.root / 'contents'
        self.contents.mkdir()
        self.bundle = build.BUNDLE_NAME
        self.base = tiny('boot', boot=True)
        self.mods = {name: tiny(name) for name in ('captain', 'camera', 'optimization')}
        self.enterContext(patch.object(camera_stack, 'VANILLA_SCRIPT_SHA', hashlib.sha256(self.base).hexdigest()))
        self.enterContext(patch.object(build, 'camera_enabled', return_value=False))
        self.enterContext(patch.object(patch_files, 'RECORD', str(self.root / 'records.json')))
        self.write_layer(None, self.mods)

    def entries(self, modules):
        chunk = camera_stack.compose_boot(self.base, modules)
        return {build._BOOT_KEY: (0, [(0, struct.pack('<II', len(chunk), 0) + chunk, 0)])}

    def write_entries(self, slot, entries):
        name = self.bundle if slot is None else f'{self.bundle}.patch_{slot}'
        path = self.contents / name
        path.write_bytes(patch_files.make_patch(bytes(256), entries))
        return path

    def write_layer(self, slot, modules):
        return self.write_entries(slot, self.entries(modules))

    def scan(self):
        return build.scan_external_bridge_modules(str(self.contents), self.bundle)

    def test_base_modules_are_preserved(self):
        self.assertEqual(self.scan(), self.mods)

    def test_highest_boot_replaces_lower_modules(self):
        self.write_layer(0, {'captain': tiny('new captain')})
        self.assertEqual(self.scan(), {'captain': tiny('new captain')})

    def test_unwrapped_top_does_not_resurrect_removed_modules(self):
        self.write_layer(0, {})
        self.assertEqual(self.scan(), {})

    def test_patch_without_boot_does_not_hide_lower_modules(self):
        self.write_entries(0, {(1, 2): (0, [(0, b'other resource', 0)])})
        self.assertEqual(self.scan(), self.mods)

    def test_unreachable_patch_after_gap_is_ignored(self):
        self.write_entries(1, {build._BOOT_KEY: (0, [])})
        self.assertEqual(self.scan(), self.mods)

    def test_invalid_boot_never_falls_back_and_changes_no_files(self):
        chunk = tiny('foreign boot')
        blob = struct.pack('<II', len(chunk), 0) + chunk
        invalid = [
            (0, []),
            (0, [(0, b'bad header', 0)]),
            (0, [(0, struct.pack('<II', 3, 0) + b'\x1bLJ', 0)]),
            (0, [(0, struct.pack('<II', len(chunk) + 1, 0) + chunk, 0)]),
            (0, [(0, blob, 0), (1, blob, 0)]),
            # A well-formed but unverified boot is also authoritative.
            (0, [(0, blob, 0)]),
        ]
        for entry in invalid:
            with self.subTest(entry=entry):
                self.write_entries(0, {build._BOOT_KEY: entry})
                before = {p.name: p.read_bytes() for p in self.contents.iterdir()}
                with self.assertRaisesRegex(RuntimeError, r'patch_0'):
                    self.scan()
                self.assertEqual({p.name: p.read_bytes() for p in self.contents.iterdir()}, before)

    def test_unreadable_top_layer_stops_scan(self):
        path = self.contents / f'{self.bundle}.patch_0'
        path.write_bytes(b'corrupt bundle')
        with self.assertRaisesRegex(RuntimeError, r'patch_0'):
            self.scan()

    def test_valid_higher_boot_can_override_unsupported_lower_boot(self):
        self.write_entries(0, {build._BOOT_KEY: (0, [])})
        self.write_layer(1, {'captain': self.mods['captain']})
        self.assertEqual(self.scan(), {'captain': self.mods['captain']})

    def test_no_boot_anywhere_returns_empty(self):
        self.write_entries(None, {})
        self.write_entries(0, {})
        self.assertEqual(self.scan(), {})

    def test_owned_camera_is_excluded_after_validating_layer(self):
        with patch.object(build, 'camera_enabled', return_value=True):
            self.assertEqual(self.scan(), {k: v for k, v in self.mods.items() if k != 'camera'})

    def test_force_slot_updates_preserved_modules_without_old_guard(self):
        original = patch_files.make_patch(bytes(256), self.entries({}))
        mixed = self.write_layer(0, self.mods)
        # HellBox's record predates the bridge installation.
        record = {'slot': 0, 'sha256': hashlib.sha256(original).hexdigest(),
                  'size': len(original), 'empty': False, 'what': 'core'}
        Path(patch_files.RECORD).write_text(json.dumps({self.bundle: record}))
        next_entries = self.entries(self.scan())
        next_entries[(1, 2)] = (0, [(0, b'updated HellBox resource', 0)])
        merged = patch_files.make_patch(bytes(256), next_entries)
        for _ in range(2):
            self.assertEqual(patch_files.put(str(self.contents), self.bundle, merged, 'core', force_slot=0), 0)
        self.assertEqual(patch_files.slots(str(self.contents), self.bundle), [0])
        self.assertEqual(mixed.read_bytes(), merged)
        self.assertEqual(self.scan(), self.mods)


if __name__ == '__main__':
    unittest.main()
