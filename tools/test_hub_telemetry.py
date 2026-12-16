"""Tests for hellbox/hub_telemetry.py (5-layer anti-retry-storm protection)."""
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "hellbox"))
sys.path.insert(0, str(ROOT / "mod"))

import hub_telemetry as ht  # noqa: E402


def _make_row(epoch, seconds=300, players=4, seed=105, lost=None, shared=False):
    row = {
        "epoch": epoch,
        "seed": seed,
        "race": 1,
        "difficulty": 12,
        "seconds": seconds,
        "players": players,
        "list": [{"name": "Alice"}, {"name": "Bob"}],
    }
    if lost:
        row["lost"] = lost
    if shared:
        row["shared"] = True
    return row


def test_all():
    with tempfile.TemporaryDirectory() as td:
        p = Path(td) / "telemetry.json"
        t0 = 1_760_000_000.0
        mods = [{"code": "H1M6fMMUDk451", "name": "超级地球支援", "author": "", "note": ""}]
        feats = [{"key": "ime_fix"}]

        # 0. Enabled by default; prompt shows at most once per day unless "don't remind" ticked
        assert ht.is_enabled(p) is True
        assert ht.should_prompt(p, today="2026-12-05") is True
        ht.mark_prompted(today="2026-12-05", path=p)
        assert ht.should_prompt(p, today="2026-12-05") is False
        assert ht.should_prompt(p, today="2026-12-06") is True
        ht.set_no_remind(True, p)
        assert ht.should_prompt(p, today="2026-12-06") is False
        # Version-scoped refresh: old legacy no_remind (without version) refreshes on V1.20.14;
        # ticking no_remind on V1.20.14 suppresses V1.20.14, then upgrading to V1.20.15 refreshes again even on same day
        assert ht.should_prompt(p, today="2026-12-06", current_version="V1.20.14") is True
        ht.mark_prompted(today="2026-12-06", path=p, current_version="V1.20.14")
        assert ht.should_prompt(p, today="2026-12-06", current_version="V1.20.14") is False
        assert ht.should_prompt(p, today="2026-12-07", current_version="V1.20.14") is True
        ht.set_no_remind(True, p, current_version="V1.20.14")
        assert ht.should_prompt(p, today="2026-12-07", current_version="V1.20.14") is False
        assert ht.should_prompt(p, today="2026-12-07", current_version="V1.20.15") is True
        ht.mark_prompted(today="2026-12-07", path=p, current_version="V1.20.15")
        assert ht.should_prompt(p, today="2026-12-07", current_version="V1.20.15") is False
        ht.set_no_remind(False, p)
        # Turning off stops enqueueing
        ht.set_enabled(False, p)
        assert ht.enqueue_new_matches({"x": _make_row(int(t0))}, now=t0, path=p, modifiers_override=mods, features_override=feats) == 0
        ht.set_enabled(True, p)

        # 1. Baseline init must NOT backfill old historical matches
        old_rows = {"old1": _make_row(int(t0) - 500)}
        assert ht.enqueue_new_matches(old_rows, now=t0, path=p, modifiers_override=mods, features_override=feats) == 0
        assert ht.load_state(p)["queue"] == []

        # 2. Ineligible matches (<5 min, training seed 165 -> kind=3, lost, shared) are filtered
        bad_rows = {
            **old_rows,
            "short": _make_row(int(t0) + 100, seconds=45),
            "four_min": _make_row(int(t0) + 105, seconds=240),
            "train": _make_row(int(t0) + 110, seed=165),
            "crash": _make_row(int(t0) + 120, lost="crash"),
            "shared": _make_row(int(t0) + 130, shared=True),
        }
        assert ht.enqueue_new_matches(bad_rows, now=t0 + 150, path=p, modifiers_override=mods, features_override=feats) == 0

        # 3. Eligible new match enters queue with jitter (3~15s)
        good_rows = {**bad_rows, "m1": _make_row(int(t0) + 200, seconds=600, players=3)}
        assert ht.enqueue_new_matches(good_rows, now=t0 + 205, path=p, modifiers_override=mods, features_override=feats) == 1
        st = ht.load_state(p)
        assert len(st["queue"]) == 1
        assert t0 + 208 <= st["queue"][0]["next_retry_at"] <= t0 + 220

        # Duplicate scan of same match must NOT re-enqueue
        assert ht.enqueue_new_matches(good_rows, now=t0 + 206, path=p, modifiers_override=mods, features_override=feats) == 0

        # Before jitter expires -> skipped (backoff)
        calls = []
        r0 = ht.flush_queue(now=t0 + 206, path=p, sender=lambda u, b, to: (calls.append(b), (200, "ok"))[1])
        assert r0.get("skipped") == "backoff" and not calls

        # 4. Network failure -> exponential backoff + consecutive failure circuit breaker
        r1 = ht.flush_queue(now=t0 + 230, path=p, sender=lambda u, b, to: (503, "down"))
        assert r1["status"] == 503 and r1["remaining"] == 1
        st = ht.load_state(p)
        assert st["queue"][0]["attempts"] == 1
        assert st["queue"][0]["next_retry_at"] == t0 + 230 + ht.BACKOFF_STEPS_SEC[0]

        # Second failure triggers 30-min global cooldown
        r2 = ht.flush_queue(now=t0 + 230 + ht.BACKOFF_STEPS_SEC[0] + 1, path=p, sender=lambda u, b, to: (0, "timeout"))
        assert r2["status"] == 0 and r2["remaining"] == 1
        st = ht.load_state(p)
        assert st["consecutive_failures"] == 2
        assert st["cooldown_until"] > t0 + 230 + ht.BACKOFF_STEPS_SEC[0]

        # During cooldown -> skipped
        r_cd = ht.flush_queue(now=t0 + 230 + ht.BACKOFF_STEPS_SEC[0] + 50, path=p, sender=lambda u, b, to: (200, "ok"))
        assert r_cd.get("skipped") == "cooldown"

        # Third failure -> permanently dropped (MAX_ATTEMPTS = 3), never infinite retry!
        t_after_cd = st["cooldown_until"] + 10
        r3 = ht.flush_queue(now=t_after_cd, path=p, sender=lambda u, b, to: (500, "err"))
        assert r3["remaining"] == 0
        assert ht.load_state(p)["queue"] == []

        # 5. After cooldown expires, HTTP 200 clears queue & resets failure counters
        t_ready = ht.load_state(p)["cooldown_until"] + 20
        m2_rows = {**good_rows, "m2": _make_row(int(t_ready) + 50, seconds=400, players=2)}
        assert ht.enqueue_new_matches(m2_rows, now=t_ready + 60, path=p, modifiers_override=mods, features_override=feats) == 1
        r_ok = ht.flush_queue(now=t_ready + 100, path=p, sender=lambda u, b, to: (200, '{"ok":true}'))
        assert r_ok["status"] == 200 and r_ok["sent"] == 1 and r_ok["remaining"] == 0
        assert ht.load_state(p)["consecutive_failures"] == 0

        # 6. Cross-player match_fingerprint consistency (different player order, slight clock drift within 2min bucket)
        row_a = {"epoch": 1760000100, "seed": 105, "race": 1, "difficulty": 12, "list": [{"name": "Bob"}, {"name": "Alice"}]}
        row_b = {"epoch": 1760000115, "seed": 105, "race": 1, "difficulty": 12, "list": [{"name": "alice"}, {"name": "bob"}]}
        assert ht.compute_match_fingerprint(row_a, ["H1B", "H1A"]) == ht.compute_match_fingerprint(row_b, ["H1A", "H1B"])

        # 7. Disabling clears queue cleanly
        ht.set_enabled(False, path=p)
        assert not ht.is_enabled(path=p)
        assert ht.load_state(p)["queue"] == []

    print("ALL hub_telemetry tests PASSED!")


if __name__ == "__main__":
    test_all()
