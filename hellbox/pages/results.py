"""
战绩页：任务结算时由 mod/src/hellbox_results.lua 记一行，这里列出每局并可查看战绩卡片。
"""
import copy
import json
import os
import re
import shutil
import sys
import threading
import time
import zipfile
from datetime import datetime
from pathlib import Path

from PySide6.QtCore import QEvent, QPoint, QRect, Qt, QTimer
from PySide6.QtGui import QCursor, QGuiApplication
from PySide6.QtWidgets import QDialog, QFileDialog, QVBoxLayout

import build
import loadout_data
import netrec_index
import places
import replay_uploader
import safe_write
import ui
from pages.base import Page
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

FOLDER = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "HellBox"
FILE = FOLDER / "results.json"
DELETED_FILE = FOLDER / "deleted_results.json"
SETTINGS_FILE = FOLDER / "results_settings.json"
AI_NOTICE_OFF = FOLDER / "results-ai-notice-off.txt"
FEED = Path(places.GAME_DATA) / "hellbox-results-feed.txt"
LIVE_STATS_FILE = Path(places.GAME_DATA) / "hellbox" / "live-stats.txt"
SHARE_FORMAT = "hellbox-match"
SHARE_VERSION = 1
LIST_RIGHT_PAD = 136
SELECT_LEFT_PAD = 38
SELECT_RIGHT_PAD = 112
UPLOADED_ROW_BG = "#d8efe0"
UPLOADED_ROW_STRIPE = "#cee8d7"
SHARED_ROW_BG = "#dfe7f2"
SHARED_ROW_STRIPE = "#d5dfed"
SHARED_BAR = "#4b73a8"
MULTI_ROW_BG = "#eae0f5"
MULTI_ROW_STRIPE = "#dfd2ef"
MULTI_BAR = "#7b5ea7"
PLAY_ROW_BG = "#f6e6c4"
PLAY_ROW_STRIPE = "#efdbb2"
PLAY_BAR = "#b88424"
DELETE_BAR_BG = "#f7d5cc"
DELETE_SEL_BG = "#f8d8cf"
DELETE_SEL_HOVER = "#f5c5b8"
FIELDS = ("epoch", "seed", "race", "difficulty", "mode", "won", "extracted", "stars", "seconds",
          "done", "total", "kills", "deaths", "samples", "teamkills", "players")
PFIELDS = ("kills", "deaths", "teamkills", "shots", "hits", "samples", "extracted", "me")
RACES = ("虫族", "生化人", "光能者")
MODES = ("普通任务", "原版选图", "自定义选图", "自定义任务")
# 2026-11-28 用户定：分类改成 报复 / 大图 / Boss（按地图编号里的任务类型分，老战绩也能分），
# 改过数据（mode 2、3，不管有没有增强）的局另外在「自定义任务」里也放一份。
KIND_NAMES = {0: "大图", 1: "Boss", 2: "报复", 3: "训练场", 4: "训练场"}
CUSTOM = 9
FILTERS = [(-1, "全部"), (2, "报复"), (0, "大图"), (1, "Boss"), (CUSTOM, "自定义任务")]
COLS = [("日期", 3), ("类型", 2), ("阵营", 2), ("难度", 1), ("结果", 3), ("星级", 2), ("用时", 2)]


def mission_kind(row):
    """地图编号后两位 // 20 = 任务类型（lua__settings__difficulty_settings.lua get_mission_params：
    0 mission 大图、1 boss、2 genocide 报复、3/4 训练场）。"""
    return (int(row.get("seed") or 0) % 100) // 20 % 5


def is_custom(row):
    return row.get("mode") in (2, 3)


def is_multi(row):
    """是否为多人拓展对局（超过原版 4 人上限，或带 MP: 标记）。"""
    if not isinstance(row, dict):
        return False
    try:
        if int(row.get("players") or 0) > 4:
            return True
    except (TypeError, ValueError):
        pass
    plist = row.get("list")
    if isinstance(plist, list) and len(plist) > 4:
        return True
    for m in (row.get("mods") or ()):
        if isinstance(m, str) and m.startswith("MP:"):
            return True
    return False


def is_gameplay(row):
    """是否开启了玩法 / 自定义修正参数 / 自定义数据。"""
    if not isinstance(row, dict):
        return False
    if is_custom(row):
        return True
    mods = row.get("mods")
    if isinstance(mods, list) and any(isinstance(m, str) and m and not m.startswith("MP:") for m in mods):
        return True
    return False


def is_shared(row, ident=None):
    """是否来自他人分享/导入的战绩或回放录像。"""
    if isinstance(row, dict):
        if row.get("shared") or row.get("rec_only"):
            return True
        rec_name = str(row.get("rec") or "")
        if rec_name.lower().startswith("shared_"):
            return True
    if ident and str(ident).startswith("imp-"):
        return True
    return False


def in_filter(row, f):
    if f < 0:
        return True
    if f == CUSTOM:
        return is_custom(row)
    return mission_kind(row) == f
SHOW_MAX = 100
MAX_MATCHES = 100
MIN_KEEP_MATCHES = 50
UNLIMITED_KEEP = -1
KEEP_VALUES = (50, 100, 150, 200, 300, 500, UNLIMITED_KEEP)


def normalize_keep_limit(raw):
    """规范化战绩保留上限：-1 表示无上限，其余为 >= 50 的整数；无效值回退默认 100。"""
    if raw is None or isinstance(raw, bool):
        return MAX_MATCHES
    try:
        iv = int(round(float(raw)))
    except (TypeError, ValueError):
        return MAX_MATCHES
    if iv <= 0:
        return UNLIMITED_KEEP
    return max(MIN_KEEP_MATCHES, min(99999, iv))


def load_keep_limit(settings_file=None):
    """读取用户设置的战绩保留上限（默认 100，-1 表示无上限）。"""
    sfile = Path(settings_file) if settings_file is not None else SETTINGS_FILE
    try:
        data = json.loads(sfile.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        return MAX_MATCHES
    if not isinstance(data, dict) or "keep_limit" not in data:
        return MAX_MATCHES
    return normalize_keep_limit(data.get("keep_limit"))


def save_keep_limit(val, settings_file=None):
    """持久化战绩保留上限到 results_settings.json，返回规范化后的值。"""
    norm = normalize_keep_limit(val)
    sfile = Path(settings_file) if settings_file is not None else SETTINGS_FILE
    try:
        cur = json.loads(sfile.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        cur = {}
    if not isinstance(cur, dict):
        cur = {}
    cur["keep_limit"] = norm
    _write_json_atomic(sfile, cur)
    return norm


def keep_limit_label(val):
    v = normalize_keep_limit(val)
    if v == UNLIMITED_KEEP:
        return tr("无上限")
    return T("{0} 局", v)


def _keep_note_text(val):
    v = normalize_keep_limit(val)
    if v == UNLIMITED_KEEP:
        return tr("不限保留局数")
    return T("始终保留最近 {0} 局", v)


def _parse_keep_limit_input(text):
    s = str(text or "").strip().lower()
    if s in ("无上限", "不限", "unlimited", "inf", "∞", "-1", "0"):
        return UNLIMITED_KEEP
    m = re.search(r"-?\d+(?:\.\d+)?", s)
    if not m:
        return None
    try:
        iv = int(round(float(m.group(0))))
    except ValueError:
        return None
    if iv <= 0:
        return UNLIMITED_KEEP
    return max(MIN_KEEP_MATCHES, min(99999, iv))


def parse_line(line):
    parts = line.strip().split("|")
    if len(parts) < 1 + len(FIELDS):
        return None, None
    try:
        values = [int(p) for p in parts[1:1 + len(FIELDS)]]
    except ValueError:
        return None, None
    if not 0 <= values[4] < len(MODES):
        return None, None
    row = dict(zip(FIELDS, values))
    players = []
    loadouts = {}
    for cell in parts[1 + len(FIELDS):]:
        if cell.startswith("#M"):
            row["mods"] = [m for m in cell[2:].split(";") if m]
            continue
        if cell.startswith("#L"):
            parsed = loadout_data.parse_loadout_cell(cell)
            if parsed is not None:
                loadouts[parsed[0]] = parsed[1]
            continue
        bits = cell.split("\t")
        if len(bits) != 1 + len(PFIELDS):
            continue
        try:
            nums = [int(b) for b in bits[1:]]
        except ValueError:
            continue
        players.append({"name": bits[0].strip() or "?", **dict(zip(PFIELDS, nums))})
    for idx, pl in enumerate(players):
        if idx in loadouts:
            pl["loadout"] = loadouts[idx]
    row["list"] = players
    return parts[0], row


def _write_json_atomic(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    safe_write.write_text(path, json.dumps(obj, ensure_ascii=False))


def load_deleted():
    try:
        raw = json.loads(DELETED_FILE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        raw = {}
    if not isinstance(raw, dict):
        raw = {}
    return {
        "ids": set(str(x) for x in (raw.get("ids") or []) if x),
        "recs": set(str(x) for x in (raw.get("recs") or []) if x),
    }


def save_deleted(deleted):
    payload = {
        "ids": sorted(deleted.get("ids") or ()),
        "recs": sorted(deleted.get("recs") or ()),
    }
    _write_json_atomic(DELETED_FILE, payload)


def _unmark_deleted(ident=None, rec_name=None):
    deleted = load_deleted()
    changed = False
    if ident and ident in deleted["ids"]:
        deleted["ids"].discard(ident)
        changed = True
    if rec_name and rec_name in deleted["recs"]:
        deleted["recs"].discard(rec_name)
        changed = True
    if rec_name and (LOST_PREFIX + rec_name) in deleted["ids"]:
        deleted["ids"].discard(LOST_PREFIX + rec_name)
        changed = True
    if changed:
        save_deleted(deleted)


def ingest(text):
    FOLDER.mkdir(parents=True, exist_ok=True)
    deleted = load_deleted()
    try:
        saved = json.loads(FILE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        saved = {}
    current = {k: v for k, v in saved.items() if k not in deleted["ids"]}
    for line in text.splitlines():
        ident, row = parse_line(line)
        if not ident or ident in deleted["ids"]:
            continue
        if ident not in current or len(row["list"]) >= len(current[ident].get("list") or []):
            current[ident] = row
    if current != saved:
        _write_json_atomic(FILE, current)
    for row in current.values():
        row.setdefault("list", [])
    return current


def read():
    try:
        text = FEED.read_text(encoding="utf-8", errors="replace")
    except FileNotFoundError:
        text = ""
    from room_name_live import MAGIC_RESULTS, live_read
    try:
        _, live = live_read(MAGIC_RESULTS, tries=1)
    except (RuntimeError, OSError):
        live = ""
    return ingest(text + "\n" + live)


# ---------------------------------------------------------------- 闪退 / 中断的局
# 2026-11-28 用户定：「游戏进行中闪退也会保留战绩而不是只保留打完的，给闪退的标注黄色」。
# 战绩是任务结束时游戏写的，闪退、掉线、房间散了的局没有；但录像打着就在写（每 32 KB 写一次盘），闪退前的都在。
# 录像里有、战绩里没有的局补成一行：没有结尾（录像没收尾）= 闪退，有结尾 = 未结算（掉线、房间散了，或旧版漏记）；阵营、难度、类型从地图编号算
# （DifficultySettings.get_mission_params：百位 = 阵营，后两位 % 20 = 难度），人从录像的花名册来，杀敌这些没记下。
LOST_SETTLE_SEC = 120   # 录像 2 分钟没再写才算断了（打着的局几秒就写一次）
LOST_KEEP_SEC = 600     # 断了 10 分钟以上的记进 results.json，录像以后被清掉这一行也还在
LOST_MIN_SEC = 30       # 不到 30 秒的不算一局（2026-11-28 那局开打 35 秒就闪退了）
LOST_PREFIX = "lost-"


def load_live_stats(path=None):
    """读取 mod/src/hellbox_results.lua 写出的局内实时战绩快照（LIVE1|...）。"""
    p = Path(path) if path is not None else LIVE_STATS_FILE
    snaps = []
    try:
        lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return snaps
    for line in lines:
        if not line.startswith("LIVE1|"):
            continue
        parts = line.split("|")
        if len(parts) < 8:
            continue
        try:
            start_ep = int(parts[2])
            last_ep = int(parts[3])
            seed = int(parts[4])
            elapsed = int(parts[5])
            done_obj = int(parts[6])
            total_obj = int(parts[7])
        except ValueError:
            continue
        players = []
        for cell in parts[8:]:
            cols = cell.split("\t")
            if len(cols) < 9:
                continue
            try:
                players.append({
                    "name": cols[0],
                    "kills": int(cols[1]),
                    "deaths": int(cols[2]),
                    "teamkills": int(cols[3]),
                    "shots": int(cols[4]),
                    "hits": int(cols[5]),
                    "samples": int(cols[6]),
                    "me": int(cols[7]),
                    "has_stats": bool(int(cols[8])),
                })
            except ValueError:
                continue
        if seed > 0 and players:
            snaps.append({
                "key": parts[1],
                "start_epoch": start_ep,
                "last_epoch": last_ep,
                "seed": seed,
                "seconds": elapsed,
                "done": done_obj,
                "total": total_obj,
                "players": players,
            })
    return snaps


def _match_live_snap(seed, epoch, live_snaps):
    if not live_snaps or not seed:
        return None
    best = None
    best_dist = 10**9
    for s in live_snaps:
        if s["seed"] != seed:
            continue
        lo, hi = s["start_epoch"] - 120, s["last_epoch"] + 240
        if not (lo <= epoch <= hi):
            continue
        dist = abs(epoch - s["last_epoch"])
        if dist < best_dist:
            best = s
            best_dist = dist
    return best


def _apply_live_snap(row, snap):
    """把局内实时统计快照合并进未结算战绩行，返回是否有改动。"""
    if not snap or not isinstance(row, dict):
        return False
    by_name = {}
    by_lower = {}
    for sp in snap["players"]:
        if not sp.get("has_stats"):
            continue
        nm = sp["name"]
        by_name[nm] = sp
        by_lower[nm.lower()] = sp
    if not by_name:
        return False

    changed = False
    plist = row.get("list") or []
    any_applied = False
    for pl in plist:
        nm = str(pl.get("name") or "")
        sp = by_name.get(nm) or by_lower.get(nm.lower())
        if sp is None and pl.get("me"):
            sp = next((x for x in snap["players"] if x.get("me") and x.get("has_stats")), None)
        if sp is None:
            continue
        any_applied = True
        for k in ("kills", "deaths", "teamkills", "shots", "hits", "samples"):
            if pl.get(k) != sp[k]:
                pl[k] = sp[k]
                changed = True
        if sp.get("me") and not pl.get("me"):
            pl["me"] = 1
            changed = True
        if pl.pop("lost", None) is not None:
            changed = True
    if not plist:
        row["list"] = [
            {
                "name": sp["name"],
                "kills": sp["kills"],
                "deaths": sp["deaths"],
                "teamkills": sp["teamkills"],
                "shots": sp["shots"],
                "hits": sp["hits"],
                "samples": sp["samples"],
                "extracted": 0,
                "me": sp["me"],
                **({} if sp.get("has_stats") else {"lost": 1}),
            }
            for sp in snap["players"]
        ]
        any_applied = True
        changed = True
    if not any_applied:
        return False
    if snap["total"] > 0 and (row.get("total", 0) != snap["total"] or row.get("done", 0) != snap["done"]):
        row["done"] = snap["done"]
        row["total"] = snap["total"]
        changed = True
    me_pl = next((p for p in row["list"] if p.get("me")), None)
    if me_pl:
        for k in ("kills", "deaths", "teamkills", "samples"):
            if row.get(k) != me_pl[k]:
                row[k] = me_pl[k]
                changed = True
    if not row.get("partial_stats"):
        row["partial_stats"] = True
        changed = True
    return changed


def lost_row(rec, now, live_snaps=None):
    """一个录像补成一行战绩；不该补的（太短、还在写、回放时自己一个人的客机录像）返回 None。"""
    if now - rec.mtime < LOST_SETTLE_SEC:
        return None
    seconds = int(round(rec.duration_sec))
    if seconds < LOST_MIN_SEC:
        return None
    roster = list(rec.roster) or [(i + 1, "", n) for i, n in enumerate(rec.players)]
    if not rec.is_server and len(roster) < 2:  # 当客机一定还有房主；只有自己一个的是异常录像
        return None
    seed = int(rec.mission_seed)
    players = [{"name": name or "?", "kills": 0, "deaths": 0, "teamkills": 0, "shots": 0, "hits": 0, "samples": 0,
                "extracted": 0, "me": 1 if (peer and peer == rec.local_peer_id) else 0, "lost": 1}
               for _slot, peer, name in roster]
    row = {"epoch": int(rec.end_time), "seed": seed, "race": seed // 100 % 10 % 3,
           "difficulty": max(1, min(15, seed % 100 % 20)), "mode": 0, "won": 0, "extracted": 0, "stars": 0,
           "seconds": seconds, "done": 0, "total": 0, "kills": 0, "deaths": 0, "samples": 0, "teamkills": 0,
           "players": len(players), "list": players, "lost": "cut" if rec.has_footer else "crash", "rec": rec.filename}
    snap = _match_live_snap(seed, row["epoch"], live_snaps)
    if snap is not None:
        _apply_live_snap(row, snap)
    return row


def rec_for(row, recs):
    """这行战绩对应的录像：补出来的行认文件名，正常的行按地图编号 + 时间配。"""
    name = row.get("rec")
    if name:
        return next((r for r in recs if r.filename == name), None)
    return netrec_index.match_recording(row, recs)


def add_lost(rows, recs, now=None):
    """rows（read() 的结果）里加上闪退 / 中断的局；断了够久的写进 results.json。返回新的 dict。"""
    now = time.time() if now is None else now
    deleted = load_deleted()
    live_snaps = load_live_stats()
    real = {k: r for k, r in rows.items() if not r.get("lost") and k not in deleted["ids"]}
    used = set()
    for r in real.values():
        if r.get("rec"):
            used.add(r["rec"])
        elif not r.get("shared"):
            m = netrec_index.match_recording(r, recs)
            if m is not None:
                used.add(m.filename)
    out = dict(real)
    keep = {}
    enriched = False
    for k, r in rows.items():  # 以前记下的：后来正常战绩配上了同一个录像、或已被用户删除就不要了
        if k in deleted["ids"] or (r.get("rec") and r.get("rec") in deleted["recs"]):
            continue
        if r.get("lost") and r.get("rec") not in used:
            if not r.get("partial_stats") and live_snaps:
                snap = _match_live_snap(int(r.get("seed") or 0), int(r.get("epoch") or 0), live_snaps)
                if snap is not None and _apply_live_snap(r, snap):
                    enriched = True
            out[k] = r
            keep[k] = r
    for rec in recs:
        key = LOST_PREFIX + rec.filename
        if rec.filename in used or key in out or key in deleted["ids"] or rec.filename in deleted["recs"]:
            continue
        if rec.filename.lower().startswith("shared_"):
            continue
        row = lost_row(rec, now, live_snaps=live_snaps)
        if row is None:
            continue
        out[key] = row
        if now - rec.mtime >= LOST_KEEP_SEC:
            keep[key] = row
    old = {k for k, r in rows.items() if r.get("lost")}
    if set(keep) != old or enriched:
        try:
            saved = json.loads(FILE.read_text(encoding="utf-8"))
        except (FileNotFoundError, ValueError):
            saved = {}
        saved = {k: r for k, r in saved.items() if not r.get("lost") and k not in deleted["ids"]}
        saved.update(keep)
        _write_json_atomic(FILE, saved)
    return out


# ---------------------------------------------------------------- 超出保留上限自动清理（战绩 + 对应录像一起删；-1 表示无上限不清理）
def prune_excess_matches(
    rows,
    recs=None,
    *,
    keep=None,
    results_file=None,
    deleted_file=None,
    netrec_dir=None,
    protect_recent_sec=netrec_index.PROTECT_RECENT_SEC,
    now=None,
):
    """超过 keep（默认读取用户配置，初始 100；-1 为无上限不清理）局时，自动删掉最旧的战绩和对应 .nrec 录像，始终保留最近 keep 局。
    导入的他人战绩（shared）与正在写入的录像（protect_recent_sec 内）受保护不删。
    返回 (pruned_rows, removed_match_count, removed_rec_count)。
    """
    if keep is None:
        keep = load_keep_limit()
    else:
        keep = int(keep)
    if keep < 0:
        return dict(rows or {}), 0, 0
    keep = max(1, keep)
    cur_now = time.time() if now is None else float(now)
    rfile = Path(results_file) if results_file is not None else FILE
    dfile = Path(deleted_file) if deleted_file is not None else DELETED_FILE
    ndir = Path(netrec_dir) if netrec_dir is not None else netrec_index.builtin_netrec_dir()

    if recs is None:
        recs = netrec_index.NetrecIndex(ndir).scan()

    own_items = []
    out = dict(rows or {})
    for ident, row in out.items():
        if not isinstance(row, dict):
            continue
        if row.get("shared"):
            continue
        rname = str(row.get("rec") or "")
        if rname.lower().startswith("shared_"):
            continue
        own_items.append((int(row.get("epoch") or 0), str(ident), row))

    removed_matches = 0
    removed_recs = 0
    if len(own_items) > keep:
        own_items.sort(key=lambda item: (item[0], item[1]), reverse=True)
        excess = own_items[keep:]

        try:
            raw_del = json.loads(dfile.read_text(encoding="utf-8"))
        except (FileNotFoundError, ValueError, OSError):
            raw_del = {}
        if not isinstance(raw_del, dict):
            raw_del = {}
        del_ids = set(str(x) for x in (raw_del.get("ids") or []) if x)
        del_recs = set(str(x) for x in (raw_del.get("recs") or []) if x)

        try:
            saved = json.loads(rfile.read_text(encoding="utf-8"))
        except (FileNotFoundError, ValueError, OSError):
            saved = {}
        if not isinstance(saved, dict):
            saved = {}

        saved_changed = False
        del_changed = False
        for _epoch, ident, row in excess:
            rec = rec_for(row, recs)
            rec_name = (rec.filename if rec is not None else None) or row.get("rec")
            if rec is not None and rec.path.is_file():
                if not rec.filename.lower().startswith("shared_") and (cur_now - rec.mtime >= protect_recent_sec):
                    try:
                        os.remove(rec.path)
                        removed_recs += 1
                    except OSError:
                        pass
            if ident not in del_ids:
                del_ids.add(ident)
                del_changed = True
            if rec_name:
                rn = str(rec_name)
                if rn not in del_recs:
                    del_recs.add(rn)
                    del_changed = True
                lost_k = LOST_PREFIX + rn
                if lost_k not in del_ids:
                    del_ids.add(lost_k)
                    del_changed = True
            if ident in saved:
                del saved[ident]
                saved_changed = True
            if ident in out:
                del out[ident]
                removed_matches += 1

        if del_changed:
            _write_json_atomic(dfile, {"ids": sorted(del_ids), "recs": sorted(del_recs)})
        if saved_changed:
            _write_json_atomic(rfile, saved)

    orphan_deleted = netrec_index.prune_old_recordings(
        ndir, keep=keep, protect_recent_sec=protect_recent_sec, now=cur_now
    )
    removed_recs += len(orphan_deleted)
    return out, removed_matches, removed_recs


def prune_startup():
    """启动时按用户保留上限清理历史战绩与录像（在迁移旧自定义录像目录后运行；无上限时跳过）。"""
    keep = load_keep_limit()
    if keep < 0:
        return
    recs = netrec_index.NetrecIndex().scan()
    rows = add_lost(read(), recs)
    prune_excess_matches(rows, recs, keep=keep)


# ---------------------------------------------------------------- 删除、导出分享、导入他人回放
def delete_result(ident, row, rec=None, *, delete_rec=False):
    """删除一条战绩；记入 deleted_results.json 防止 feed / 内存信箱 / .nrec 重新导入。"""
    deleted = load_deleted()
    if ident:
        deleted["ids"].add(str(ident))
    rec_name = (rec.filename if rec is not None else None) or (row.get("rec") if isinstance(row, dict) else None)
    if rec_name:
        deleted["recs"].add(str(rec_name))
        deleted["ids"].add(LOST_PREFIX + str(rec_name))
    save_deleted(deleted)

    try:
        saved = json.loads(FILE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        saved = {}
    if ident in saved:
        del saved[ident]
        _write_json_atomic(FILE, saved)

    removed_rec = False
    if delete_rec and rec is not None and rec.path.is_file():
        os.remove(rec.path)
        removed_rec = True
    return removed_rec


def delete_results_batch(items, *, delete_rec=False, results_file=None, deleted_file=None):
    """批量删除多条战绩（可选连同回放录像一起删）。
    items: list of (ident, row, rec)
    返回 (removed_matches, removed_recs, removed_rec_names, rec_errors)。
    """
    rfile = Path(results_file) if results_file is not None else FILE
    dfile = Path(deleted_file) if deleted_file is not None else DELETED_FILE

    if dfile == DELETED_FILE:
        deleted = load_deleted()
    else:
        try:
            raw = json.loads(dfile.read_text(encoding="utf-8"))
            deleted = {"ids": set(raw.get("ids") or []), "recs": set(raw.get("recs") or [])}
        except (FileNotFoundError, ValueError, OSError):
            deleted = {"ids": set(), "recs": set()}

    try:
        saved = json.loads(rfile.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        saved = {}

    del_changed = False
    saved_changed = False
    removed_matches = 0
    seen_ids = set()
    rec_targets = []
    seen_rec_paths = set()

    for ident, row, rec in items:
        if not ident or ident in seen_ids:
            continue
        seen_ids.add(ident)
        removed_matches += 1
        sid = str(ident)
        if sid not in deleted["ids"]:
            deleted["ids"].add(sid)
            del_changed = True
        rec_name = (rec.filename if rec is not None else None) or (row.get("rec") if isinstance(row, dict) else None)
        if rec_name:
            rname = str(rec_name)
            if rname not in deleted["recs"]:
                deleted["recs"].add(rname)
                del_changed = True
            lost_id = LOST_PREFIX + rname
            if lost_id not in deleted["ids"]:
                deleted["ids"].add(lost_id)
                del_changed = True
        if ident in saved:
            del saved[ident]
            saved_changed = True
        if delete_rec and rec is not None and getattr(rec, "path", None):
            norm_p = os.path.normcase(os.path.abspath(str(rec.path)))
            if norm_p not in seen_rec_paths:
                seen_rec_paths.add(norm_p)
                rec_targets.append(rec)

    if del_changed:
        _write_json_atomic(dfile, {"ids": sorted(deleted["ids"]), "recs": sorted(deleted["recs"])})
    if saved_changed:
        _write_json_atomic(rfile, saved)

    removed_recs = 0
    removed_rec_names = set()
    rec_errors = []
    for rec in rec_targets:
        try:
            if rec.path.is_file():
                os.remove(rec.path)
                removed_recs += 1
                if getattr(rec, "filename", None):
                    removed_rec_names.add(rec.filename)
        except OSError as e:
            rec_errors.append(f"{getattr(rec, 'filename', rec.path.name)}: {e}")

    return removed_matches, removed_recs, removed_rec_names, rec_errors


def _safe_filename(text):
    return re.sub(r'[\\/:*?"<>|\s]+', "_", str(text or "")).strip("_") or "match"


def default_export_name(row):
    race = RACES[row["race"]] if 0 <= int(row.get("race") or 0) < len(RACES) else "其他"
    stamp = datetime.fromtimestamp(int(row.get("epoch") or time.time())).strftime("%Y%m%d_%H%M")
    diff = int(row.get("difficulty") or 0)
    return f"HellBox_{_safe_filename(race)}_N{diff}_{stamp}.hbmatch"


def export_match(ident, row, rec, dst_path):
    """把一条战绩与对应录像打包为单个 .hbmatch（ZIP）文件，方便直接发给别人。返回 (dst_path, has_rec)。"""
    dst = Path(dst_path)
    dst.parent.mkdir(parents=True, exist_ok=True)
    clean_row = copy.deepcopy(row)
    clean_row.setdefault("list", [])
    has_rec = bool(rec is not None and rec.path.is_file())
    rec_name = rec.filename if has_rec else ""
    manifest = {
        "format": SHARE_FORMAT,
        "version": SHARE_VERSION,
        "exported_at": int(time.time()),
        "ident": str(ident or f"{clean_row.get('epoch', 0)}-{clean_row.get('seed', 0)}"),
        "row": clean_row,
        "has_rec": has_rec,
        "rec_name": rec_name,
    }
    tmp = dst.with_suffix(dst.suffix + ".tmp")
    try:
        with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            zf.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False, indent=2).encode("utf-8"))
            if has_rec:
                zf.write(rec.path, arcname="recording.nrec")
        os.replace(tmp, dst)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass
    return dst, has_rec


def _alloc_shared_nrec_path(netrec_dir, desired_name, expected_size=None):
    """在录像目录分配一个以 shared_ 开头、受自动清理保护且不覆盖已有文件的路径。"""
    netrec_dir = Path(netrec_dir)
    netrec_dir.mkdir(parents=True, exist_ok=True)
    base = Path(desired_name or "replay.nrec").name
    if not base.lower().endswith(".nrec"):
        base += ".nrec"
    if not base.lower().startswith("shared_"):
        base = "shared_" + base
    stem = Path(base).stem
    cand = netrec_dir / f"{stem}.nrec"
    if cand.exists() and expected_size is not None:
        try:
            if cand.stat().st_size == expected_size:
                return cand, True
        except OSError:
            pass
    idx = 2
    while cand.exists():
        cand = netrec_dir / f"{stem}_{idx}.nrec"
        idx += 1
    return cand, False


def _save_imported_row(ident, row):
    FOLDER.mkdir(parents=True, exist_ok=True)
    _unmark_deleted(ident=ident, rec_name=row.get("rec"))
    try:
        saved = json.loads(FILE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        saved = {}
    saved[ident] = row
    _write_json_atomic(FILE, saved)
    return ident, row


def _row_from_shared_nrec(meta):
    roster = list(meta.roster) or [(i + 1, "", n) for i, n in enumerate(meta.players)]
    seed = int(meta.mission_seed)
    players = [{
        "name": name or "?",
        "kills": 0, "deaths": 0, "teamkills": 0, "shots": 0, "hits": 0, "samples": 0,
        "extracted": 0, "me": 0,
        "sharer": 1 if (peer and peer == meta.local_peer_id) else 0,
        "lost": 1,
    } for _slot, peer, name in roster]
    return {
        "epoch": int(meta.end_time),
        "seed": seed,
        "race": seed // 100 % 10 % 3,
        "difficulty": max(1, min(15, seed % 100 % 20)),
        "mode": 0, "won": 0, "extracted": 0, "stars": 0,
        "seconds": max(0, int(round(meta.duration_sec))),
        "done": 0, "total": 0, "kills": 0, "deaths": 0, "samples": 0, "teamkills": 0,
        "players": len(players),
        "list": players,
        "shared": True,
        "rec_only": True,
        "rec": meta.filename,
    }


def _normalize_imported_row(raw_row):
    if not isinstance(raw_row, dict):
        raise ValueError("战绩包里的战绩数据无效。")
    row = copy.deepcopy(raw_row)
    for k in FIELDS:
        row[k] = int(row.get(k) or 0)
    plist = []
    for pl in (row.get("list") or []):
        if not isinstance(pl, dict):
            continue
        item = {
            "name": str(pl.get("name") or "?"),
            **{k: int(pl.get(k) or 0) for k in PFIELDS},
        }
        if item["me"]:
            item["me"] = 0
            item["sharer"] = 1
        elif pl.get("sharer"):
            item["sharer"] = 1
        if pl.get("lost"):
            item["lost"] = 1
        if isinstance(pl.get("loadout"), dict):
            item["loadout"] = pl["loadout"]
        plist.append(item)
    row["list"] = plist
    if row["players"] <= 0:
        row["players"] = len(plist) or 1
    row["shared"] = True
    row.pop("lost", None)  # 独立作为已导入战绩保留，不走 add_lost 临时清理逻辑
    return row


def import_match_file(src_path, *, netrec_dir=None):
    """导入别人发来的 .hbmatch / .zip 战绩包或裸 .nrec 录像文件。返回 (ident, row, has_rec)。"""
    src = Path(src_path)
    if not src.is_file():
        raise FileNotFoundError(str(src))
    dest_dir = Path(netrec_dir) if netrec_dir is not None else netrec_index.default_netrec_dir()

    # 1. 裸 .nrec 文件（检查文件头魔数 NREC）
    with open(src, "rb") as fh:
        head = fh.read(4)
    if head == netrec_index.MAGIC_HEADER:
        meta_in = netrec_index.read_nrec_meta(src)
        if meta_in is None:
            raise ValueError("这个录像文件已损坏或格式不支持。")
        same_dir = False
        try:
            same_dir = os.path.normcase(os.path.abspath(src.parent)) == os.path.normcase(os.path.abspath(dest_dir))
        except OSError:
            same_dir = False
        if same_dir:
            target = src
        else:
            target, reused = _alloc_shared_nrec_path(dest_dir, src.name, expected_size=meta_in.size)
            if not reused:
                shutil.copyfile(src, target)
            os.utime(target, None)
        meta = netrec_index.read_nrec_meta(target)
        if meta is None:
            raise ValueError("复制后的录像无法读取。")
        row = _row_from_shared_nrec(meta)
        ident = "imp-nrec-" + target.stem
        _save_imported_row(ident, row)
        return ident, row, True

    # 2. .hbmatch / .zip 战绩分享包
    if not zipfile.is_zipfile(src):
        raise ValueError("不支持的文件格式，请选择 .hbmatch、.zip 或 .nrec 文件。")
    with zipfile.ZipFile(src, "r") as zf:
        try:
            manifest = json.loads(zf.read("manifest.json").decode("utf-8"))
        except (KeyError, ValueError, UnicodeDecodeError) as e:
            raise ValueError("这不是有效的 HellBox 战绩分享包。") from e
        if not isinstance(manifest, dict) or manifest.get("format") != SHARE_FORMAT:
            raise ValueError("这不是有效的 HellBox 战绩分享包。")
        row = _normalize_imported_row(manifest.get("row"))
        has_rec = False
        if "recording.nrec" in zf.namelist():
            info = zf.getinfo("recording.nrec")
            rec_name = manifest.get("rec_name") or f"{row['epoch']}_{row['seed']}.nrec"
            target, reused = _alloc_shared_nrec_path(dest_dir, rec_name, expected_size=info.file_size)
            if not reused:
                tmp = target.with_suffix(".nrec.tmp")
                try:
                    with zf.open(info, "r") as zin, open(tmp, "wb") as zout:
                        shutil.copyfileobj(zin, zout)
                    if netrec_index.read_nrec_meta(tmp) is None:
                        raise ValueError("分享包里的录像文件已损坏。")
                    os.replace(tmp, target)
                finally:
                    if tmp.exists():
                        try:
                            tmp.unlink()
                        except OSError:
                            pass
            os.utime(target, None)
            row["rec"] = target.name
            has_rec = True
        else:
            row.pop("rec", None)
        if manifest.get("row", {}).get("lost") in ("crash", "cut"):
            row["rec_only"] = True
        orig_id = str(manifest.get("ident") or f"{row['epoch']}-{row['seed']}")
        ident = orig_id if orig_id.startswith("imp-") else ("imp-" + orig_id)
        _save_imported_row(ident, row)
        return ident, row, has_rec


# ---------------------------------------------------------------- 这局改了什么
SRC_ZH = {"g": "报复关", "a": "警报", "p": "巡逻"}
SPREAD_ZH = {1: "小", 2: "中", 3: "大"}
ENEMY_ZH = {"health_info.health": "血量", "health_info.armor_max": "装甲", "health_info.armor_min": "装甲",
            "enemy_info.movement_speed": "移动速度", "melee_info.power": "攻击伤害", "weapon_info.power": "攻击伤害"}
STRAT_ZH = {"cooldown_time": "冷却时间", "activation_time": "呼叫时间", "num_uses": "使用次数"}


def _mult(e):
    if "*" in e:
        path, m = e.rsplit("*", 1)
        try:
            return path, "×" + f"{float(m):g}"
        except ValueError:
            return path, tr("改过")
    return e.split("=", 1)[0], tr("改过")


def mods_text(items):
    out = []

    def add(text):
        if text not in out:
            out.append(text)

    player_names, weapon_groups = {}, {}
    try:
        from pages.player_editor import ROWS
        player_names = {p: n.split("（")[0] for _s, rows in ROWS for p, n, *_ in rows}
    except Exception:  # noqa: BLE001
        pass
    try:
        from pages.weapon_editor import fields
        meta = fields()
        labels = {g["key"]: g["label"] for g in meta.get("common") or []}
        for (_unit, path), r in (meta.get("_index") or {}).items():
            if r.get("common") in labels:
                weapon_groups.setdefault(path, labels[r["common"]])
    except Exception:  # noqa: BLE001
        pass
    for item in items or []:
        kind, _, e = item.partition(":")
        if kind == "P":
            if e == "god=heal":
                add(tr("加血无敌"))
            elif e == "god=true":
                add(tr("真无敌"))
            else:
                path, m = _mult(e)
                add(T("绝地潜兵{0} {1}", tr(player_names.get(path, path.rsplit(".", 1)[-1])), m))
        elif kind == "E":
            if e.startswith("set="):
                add(T("单只怪改了 {0} 项", e[4:]))
            else:
                path, m = _mult(e)
                name = ENEMY_ZH.get(path)
                if not name:
                    try:
                        from pages.enemy_zh import describe
                        name = describe(path)[0]
                    except Exception:  # noqa: BLE001
                        name = path.rsplit(".", 1)[-1]
                add(T("敌人{0} {1}", tr(name), m))
        elif kind == "W":
            path, m = _mult(e)
            add(T("武器{0} {1}", tr(weapon_groups.get(path, "单独改")), m if path in weapon_groups else ""))
        elif kind == "T":
            path, m = _mult(e)
            add(T("战略配备{0} {1}", tr(STRAT_ZH.get(path, "单独改")), m if path in STRAT_ZH else ""))
        elif kind == "S":
            key, _, val = e.partition("=")
            if key == "spread":
                add(T("出生散开 {0}", tr(SPREAD_ZH.get(int(val or 0), val))))
            elif key == "vn":
                add(T("战车每次放 {0} 只", val))
            elif key == "cap":
                add(tr("场上上限 破限") if val.strip() == "-1" else T("场上上限 {0}", val))
            elif key == "v":
                add(tr("载具不放兵") if val == "none" else tr("载具放兵换怪"))
            elif key in SRC_ZH:
                src = tr(SRC_ZH[key])
                if val.startswith("mult*"):
                    add(T("{0}数量 ×{1}", src, val[5:]))
                elif val == "only":
                    add(T("{0}只出选中的怪", src))
                elif val == "none":
                    add(T("{0}不出怪", src))
                else:
                    add(T("{0}自己改", src))
        elif kind == "D" and e.startswith("wave="):
            add(T("从第 {0} 波开始", e[5:]))
        elif kind == "G":
            if e == "play":
                add(tr("玩法模式"))
            elif e == "limit":
                add(tr("房主定配装"))
            elif e.startswith("cmod="):
                val = e[5:].strip()
                add(T("玩法修正：{0}", val) if val else tr("玩法修正参数"))
            elif e == "cmod":
                add(tr("玩法修正参数"))
        elif kind == "MP":
            add(tr("多人拓展"))
    return [t.strip() for t in out]


def time_text(seconds):
    return f"{seconds // 60}:{seconds % 60:02d}"


def outcome(row):
    if row.get("rec_only"):
        return "他人回放", ui.GOOD
    if row.get("lost") == "crash":
        return "闪退", ui.WARN
    if row.get("lost"):
        return "未结算", ui.WARN
    if row["won"] and row["extracted"]:
        return "通关并撤离", ui.GOOD
    if row["won"]:
        return "通关", ui.GOOD
    return "失败", ui.BAD


def cells(row):
    stamp = datetime.fromtimestamp(row["epoch"]).strftime("%m-%d %H:%M")
    race = RACES[row["race"]] if 0 <= row["race"] < len(RACES) else "其他"
    word, color = outcome(row)
    stars = "★" * row["stars"] + "☆" * (3 - row["stars"]) if row["stars"] else "—"
    return [(stamp, ui.INK), (KIND_NAMES.get(mission_kind(row), "其他"), ui.INK), (race, ui.INK),
            (str(row["difficulty"]), ui.INK), (word, color), (stars, ui.INK), (time_text(row["seconds"]), ui.INK)]


STRAT_CAT_COLOR = {
    "blue": ui.SKY,
    "red": ui.SALMON,
    "green": ui.MINT,
    "vehicle": ui.TAN,
    "yellow": ui.YELLOW,
}


def _paint_cols(p, rect, texts, font, weights, right_pad=12, translate=True, left_pad=12):
    total = sum(weights)
    x = rect.left() + left_pad
    width = rect.width() - left_pad - right_pad
    p.setFont(font)
    fm = ui._fm(font)
    for (text, color), wt in zip(texts, weights):
        w = int(width * wt / total)
        p.setPen(ui.qc(color))
        shown = tr(text) if translate else text
        shown = fm.elidedText(shown, Qt.TextElideMode.ElideRight, max(8, w - 6))
        p.drawText(QRect(x, rect.top(), max(8, w - 4), rect.height()),
                   Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter, shown)
        x += w


class _HideFilter(ui.QObject):
    """在卡片隐藏或窗口失活时立刻收起悬停小窗。"""

    def __init__(self, parent, callback):
        super().__init__(parent)
        self._cb = callback

    def eventFilter(self, _obj, ev):
        if ev.type() in (QEvent.Type.Hide, QEvent.Type.WindowDeactivate):
            self._cb()
        return False


class _MiniTag(ui.QWidget):
    """玩家名旁的小标签牌（「我」/「房主」），沿用 ui.Tag 的黑边方块风格。"""

    def __init__(self, text, fill=ui.YELLOW, parent=None):
        super().__init__(parent)
        self._text = tr(text)
        self.fill = fill
        self.setFont(ui.f_zh(8, True))
        f = self.font()
        self.setFixedSize(ui._tw(f, self._text) + 12, ui._lh(f) + 4)

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            r = ui.paint_box(p, self.width(), self.height(), self.fill, 1, 0)
            p.setFont(self.font())
            p.setPen(ui.qc(ui.INK))
            p.drawText(r, Qt.AlignmentFlag.AlignCenter, self._text)


class _CatDot(ui.QWidget):
    """战备分类小色块（蓝/红/绿/车/黄），全部使用 ui.py 现有色板。"""

    def __init__(self, color, parent=None):
        super().__init__(parent)
        self.color = color
        self.setFixedSize(10, 12)

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            ui.paint_box(p, self.width(), self.height(), self.color, 1, 0)


def _add_section_title(lay, title, top=8):
    if top:
        lay.addSpacing(top)
    lab = ui.Label(title, font=ui.f_zh(8, True), fg=ui.MUTED)
    lab.setContentsMargins(0, 0, 0, 2)
    lay.addWidget(lab)


def _make_kv_line(label_text, value_text, label_w=52, font_size=9):
    w, hl = ui.hbox(spacing=8)
    vc = Qt.AlignmentFlag.AlignVCenter
    kl = ui.Label(label_text, font=ui.f_zh(font_size), fg=ui.MUTED)
    need_w = ui._tw(kl.font(), kl.text()) + 6
    kl.setFixedWidth(max(label_w, need_w))
    kl.setContentsMargins(0, 1, 0, 1)
    vl = ui.Label("", font=ui.f_zh(font_size, True), fg=ui.INK, wrap=True)
    vl.setText(value_text)
    vl.setContentsMargins(0, 1, 0, 1)
    hl.addWidget(kl, 0, Qt.AlignmentFlag.AlignTop)
    hl.addWidget(vl, 1, vc)
    return w


def _make_strat_row(slot_num, strat_id, font_size=9):
    w, hl = ui.hbox(spacing=6)
    vc = Qt.AlignmentFlag.AlignVCenter
    cat = loadout_data.strat_cat(strat_id)
    dot = _CatDot(STRAT_CAT_COLOR.get(cat, ui.SKY))
    num_lab = ui.Label("", font=ui.f_mono(font_size, True), fg=ui.MUTED)
    num_lab.setText(f"{slot_num}.")
    num_lab.setContentsMargins(0, 1, 0, 1)
    name_lab = ui.Label("", font=ui.f_zh(font_size, True), fg=ui.INK)
    name_lab.setText(loadout_data.strat_name(strat_id))
    name_lab.setContentsMargins(0, 1, 0, 1)
    hl.addWidget(dot, 0, vc)
    hl.addWidget(num_lab, 0, vc)
    hl.addWidget(name_lab, 1, vc)
    return w


def _build_title_row(name, is_me, is_host, font_size=10, right_note="", is_sharer=False):
    w, hl = ui.hbox(spacing=6)
    vc = Qt.AlignmentFlag.AlignVCenter
    nm = ui.Label("", font=ui.f_zh(font_size, True), fg=ui.INK)
    nm.setText(name)
    nm.setContentsMargins(0, 0, 0, 0)
    hl.addWidget(nm, 0, vc)
    if is_me:
        hl.addWidget(_MiniTag("我", fill=ui.YELLOW), 0, vc)
    elif is_sharer:
        hl.addWidget(_MiniTag("分享者", fill=ui.TAN), 0, vc)
    if is_host:
        hl.addWidget(_MiniTag("房主", fill=ui.SKY), 0, vc)
    hl.addStretch(1)
    if right_note:
        nl = ui.Label(right_note, font=ui.f_zh(8), fg=ui.MUTED)
        nl.setContentsMargins(0, 0, 0, 0)
        hl.addWidget(nl, 0, vc)
    return w


def _empty_loadout_reason(has_rec):
    if has_rec:
        return tr("录像里没抓到这名玩家的装备")
    return tr("这局没记装备（装了新版之后打的局才有）")


class LoadoutPopup(ui.QWidget):
    """玩家行悬停 1 秒后弹出的装备小窗：不抢焦点、鼠标穿透不闪烁、边缘自动避让。"""

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowFlags(
            Qt.WindowType.ToolTip
            | Qt.WindowType.FramelessWindowHint
            | Qt.WindowType.WindowStaysOnTopHint
        )
        self.setAttribute(Qt.WidgetAttribute.WA_ShowWithoutActivating, True)
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground, True)
        self.setFocusPolicy(Qt.FocusPolicy.NoFocus)

        outer = ui.QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        self.box = ui.Box(self, fill=ui.CARD, border=2, shadow=5, pad=(12, 10, 12, 10))
        self.box.setMinimumWidth(270)
        self.box.setMaximumWidth(400)
        outer.addWidget(self.box)
        self._body, self._lay = ui.vbox(spacing=2)
        self.box.lay.addWidget(self._body)

    def set_content(self, player, loadout, *, loading=False, has_rec=False):
        ui.clear_layout(self._lay)
        is_me = bool(player.get("me"))
        is_sharer = bool(player.get("sharer"))
        is_host = bool(loadout and loadout.get("is_host"))
        self._lay.addWidget(_build_title_row(player.get("name") or "?", is_me, is_host, font_size=10, is_sharer=is_sharer))
        self._lay.addSpacing(5)
        self._lay.addWidget(ui.ink_line(1))

        if loading:
            self._lay.addSpacing(6)
            lab = ui.Label("正在读取录像中的装备…", font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
            lab.setContentsMargins(0, 2, 0, 2)
            self._lay.addWidget(lab)
        elif not loadout_data.has_loadout_content(loadout):
            self._lay.addSpacing(6)
            lab = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
            lab.setText(_empty_loadout_reason(has_rec))
            lab.setContentsMargins(0, 2, 0, 2)
            self._lay.addWidget(lab)
        else:
            # 1. 武器：主武器、副武器、手雷
            weap_items = []
            if loadout.get("primary"):
                weap_items.append(("主武器", loadout_data.weapon_name(loadout["primary"])))
            if loadout.get("sidearm"):
                weap_items.append(("副武器", loadout_data.weapon_name(loadout["sidearm"])))
            if loadout.get("grenade"):
                weap_items.append(("手雷", loadout_data.grenade_name(loadout["grenade"])))
            if weap_items:
                _add_section_title(self._lay, "武器", top=6)
                for k_lbl, val in weap_items:
                    self._lay.addWidget(_make_kv_line(k_lbl, val, label_w=46, font_size=9))

            # 2. 天赋
            if loadout.get("perk"):
                _add_section_title(self._lay, "天赋", top=7)
                plab = ui.Label("", font=ui.f_zh(9, True), fg=ui.INK)
                plab.setText(loadout_data.perk_name(loadout["perk"]))
                plab.setContentsMargins(0, 1, 0, 1)
                self._lay.addWidget(plab)

            # 3. 战备（按当局槽位顺序排）
            strats = loadout.get("strats") or []
            if strats:
                _add_section_title(self._lay, "战备", top=7)
                for idx, sid in enumerate(strats, 1):
                    self._lay.addWidget(_make_strat_row(idx, sid, font_size=9))

            # 4. 护甲（只显示重甲 / 全地形靴等影响玩法的）
            armors = [a for a in loadout_data.armor_names(loadout.get("armor"))
                      if not loadout.get("perk") or a != loadout_data.perk_name(loadout["perk"])]  # 重甲 / 全地形靴本身就是天赋，和天赋一样就不重复写
            if armors:
                _add_section_title(self._lay, "护甲", top=7)
                alab = ui.Label("", font=ui.f_zh(9, True), fg=ui.INK)
                alab.setText(" / ".join(armors))
                alab.setContentsMargins(0, 1, 0, 1)
                self._lay.addWidget(alab)

        self._lay.activate()
        self.box.adjustSize()
        self.adjustSize()

    def show_near(self, global_pos, bounds=None):
        self.adjustSize()
        w, h = max(self.width(), self.sizeHint().width()), max(self.height(), self.sizeHint().height())
        if bounds is None:
            scr = QGuiApplication.screenAt(global_pos) or QGuiApplication.primaryScreen()
            bounds = scr.availableGeometry() if scr is not None else QRect(0, 0, 1920, 1080)
        x = global_pos.x() + 14
        y = global_pos.y() + 16
        if x + w > bounds.right() - 4:
            x = global_pos.x() - w - 14
        if y + h > bounds.bottom() - 4:
            y = global_pos.y() - h - 14
        x = max(bounds.left() + 4, min(x, bounds.right() - w - 4))
        y = max(bounds.top() + 4, min(y, bounds.bottom() - h - 4))
        self.move(x, y)
        self.show()


class _MiniStat(ui.QWidget):
    """展开详情里的紧凑单项数据格，沿用 Stat 风格。"""

    def __init__(self, title, value, fg=ui.INK, parent=None):
        super().__init__(parent)
        self.title = tr(title)
        self.value = value
        self.fg = fg
        self.setFixedHeight(44)
        self.setMinimumWidth(72)

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            r = ui.paint_box(p, self.width(), self.height(), ui.CARD, 1, 0)
            p.setPen(ui.qc(ui.MUTED))
            p.setFont(ui.f_zh(8, True))
            p.drawText(r.adjusted(7, 3, -5, 0), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop, self.title)
            p.setPen(ui.qc(self.fg))
            p.setFont(ui.f_mono(10, True))
            p.drawText(r.adjusted(7, 0, -5, -3), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignBottom, self.value)


class PlayerDetailPanel(ui.QWidget):
    """点击玩家行后在下方就地展开的装备与详细数据块。"""

    def __init__(self, player, loadout, *, loading=False, has_rec=False, parent=None):
        super().__init__(parent)
        self.me = bool(player.get("me"))
        self._lay = ui.QVBoxLayout(self)
        self._lay.setContentsMargins(16, 12, 14, 12)
        self._lay.setSpacing(8)
        self.update_content(player, loadout, loading=loading, has_rec=has_rec)

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            p.fillRect(self.rect(), ui.qc(ui.WHITE))
            p.fillRect(0, 0, 4, self.height(), ui.qc(ui.YELLOW if self.me else ui.MINT))
            p.fillRect(0, self.height() - 1, self.width(), 1, ui.qc(ui.DOT))

    def update_content(self, player, loadout, *, loading=False, has_rec=False):
        ui.clear_layout(self._lay)
        is_me = bool(player.get("me"))
        is_sharer = bool(player.get("sharer"))
        is_host = bool(loadout and loadout.get("is_host"))
        src = loadout.get("source") if loadout else None
        src_note = ""
        if loadout_data.has_loadout_content(loadout):
            if src in ("nrec", "feed+nrec"):
                src_note = "装备来自本局录像"
            elif src == "feed":
                src_note = "装备来自战绩记录"
        self._lay.addWidget(_build_title_row(player.get("name") or "?", is_me, is_host, font_size=11, right_note=src_note, is_sharer=is_sharer))

        # 1. 详细数据（击杀、死亡、误杀、开枪、命中和命中率、样本、是否撤离）
        shots = int(player.get("shots") or 0)
        hits = int(player.get("hits") or 0)
        acc = f"{hits / shots:.0%}" if shots else "—"
        hits_val = f"{hits} ({acc})" if shots else "0 (—)"
        deaths = int(player.get("deaths") or 0)
        tks = int(player.get("teamkills") or 0)
        extracted = bool(player.get("extracted"))
        stats_row, sl = ui.hbox(spacing=6)
        stat_specs = [
            ("杀敌", str(int(player.get("kills") or 0)), ui.INK, 1),
            ("死亡", str(deaths), ui.BAD if deaths else ui.INK, 1),
            ("误杀", str(tks), ui.BAD if tks else ui.INK, 1),
            ("开枪", str(shots), ui.INK, 1),
            ("命中", hits_val, ui.INK, 2),
            ("样本", str(int(player.get("samples") or 0)), ui.INK, 1),
            ("撤离", tr("已撤离") if extracted else tr("未撤离"), ui.GOOD if extracted else ui.MUTED, 1),
        ]
        if player.get("lost"):
            stat_specs = [(st_title, "—", ui.MUTED, wt) for st_title, _v, _f, wt in stat_specs]
        for st_title, st_val, st_fg, wt in stat_specs:
            sl.addWidget(_MiniStat(st_title, st_val, fg=st_fg), wt)
        self._lay.addWidget(stats_row)

        # 2. 装备区（宽松两栏：左 武器+天赋+护甲，右 4 个战备）
        sep = ui.QWidget()
        sep.setFixedHeight(1)
        ui.filled(sep, ui.DOT)
        self._lay.addWidget(sep)

        if loading:
            lab = ui.Label("正在读取录像中的装备…", font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
            self._lay.addWidget(lab)
        elif not loadout_data.has_loadout_content(loadout):
            lab = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
            lab.setText(_empty_loadout_reason(has_rec))
            self._lay.addWidget(lab)
        else:
            left_w, ll = ui.vbox(spacing=2)
            right_w, rl = ui.vbox(spacing=3)
            has_left = False
            has_right = False

            weap_items = []
            if loadout.get("primary"):
                weap_items.append(("主武器", loadout_data.weapon_name(loadout["primary"])))
            if loadout.get("sidearm"):
                weap_items.append(("副武器", loadout_data.weapon_name(loadout["sidearm"])))
            if loadout.get("grenade"):
                weap_items.append(("手雷", loadout_data.grenade_name(loadout["grenade"])))
            if weap_items:
                has_left = True
                _add_section_title(ll, "武器", top=0)
                for k_lbl, val in weap_items:
                    ll.addWidget(_make_kv_line(k_lbl, val, label_w=54, font_size=10))

            if loadout.get("perk"):
                has_left = True
                _add_section_title(ll, "天赋", top=8 if weap_items else 0)
                plab = ui.Label("", font=ui.f_zh(10, True), fg=ui.INK)
                plab.setText(loadout_data.perk_name(loadout["perk"]))
                plab.setContentsMargins(0, 1, 0, 1)
                ll.addWidget(plab)

            armors = [a for a in loadout_data.armor_names(loadout.get("armor"))
                      if not loadout.get("perk") or a != loadout_data.perk_name(loadout["perk"])]  # 重甲 / 全地形靴本身就是天赋，和天赋一样就不重复写
            if armors:
                has_left = True
                _add_section_title(ll, "护甲", top=8 if (weap_items or loadout.get("perk")) else 0)
                alab = ui.Label("", font=ui.f_zh(10, True), fg=ui.INK)
                alab.setText(" / ".join(armors))
                alab.setContentsMargins(0, 1, 0, 1)
                ll.addWidget(alab)
            ll.addStretch(1)

            strats = loadout.get("strats") or []
            if strats:
                has_right = True
                _add_section_title(rl, "战备", top=0)
                for idx, sid in enumerate(strats, 1):
                    rl.addWidget(_make_strat_row(idx, sid, font_size=10))
            rl.addStretch(1)

            if has_left or has_right:
                cols_w, cl = ui.hbox(spacing=20)
                if has_left:
                    cl.addWidget(left_w, 1)
                if has_right:
                    cl.addWidget(right_w, 1)
                self._lay.addWidget(cols_w)

            # 3. 局内动态（呼叫战备次数、中途换武器/战备、拿过的支援武器与背包）
            activity_rows = []
            calls = loadout.get("calls") or []
            if calls:
                call_parts = [f"{loadout_data.strat_name(sid)} ×{cnt}" for sid, cnt in calls]
                activity_rows.append(("呼叫战备", "  ·  ".join(call_parts)))
            p_hist = loadout.get("primary_history") or []
            if len(p_hist) > 1:
                activity_rows.append(("主武器更换", " → ".join(loadout_data.weapon_name(w) for w in p_hist)))
            s_hist = loadout.get("sidearm_history") or []
            if len(s_hist) > 1:
                activity_rows.append(("副武器更换", " → ".join(loadout_data.weapon_name(w) for w in s_hist)))
            init_strats = loadout.get("init_strats") or []
            if init_strats and strats and list(init_strats) != list(strats):
                activity_rows.append(("开局战备", tr("、").join(loadout_data.strat_name(s) for s in init_strats)))
            sup_weaps = loadout.get("support_weapons") or []
            if sup_weaps:
                activity_rows.append(("使用过的支援武器", tr("、").join(loadout_data.weapon_name(w) for w in sup_weaps)))
            bps = loadout.get("backpacks") or []
            if bps:
                activity_rows.append(("使用过的背包", tr("、").join(loadout_data.backpack_name(b) for b in bps)))

            if activity_rows:
                sep2 = ui.QWidget()
                sep2.setFixedHeight(1)
                ui.filled(sep2, ui.DOT)
                self._lay.addWidget(sep2)
                _add_section_title(self._lay, "局内动态", top=0)
                for k_lbl, val in activity_rows:
                    self._lay.addWidget(_make_kv_line(k_lbl, val, label_w=112, font_size=9))


class HeaderRow(ui.QWidget):
    def __init__(self, cols, right_pad=12, on_toggle_all=None):
        super().__init__()
        self.cols = cols
        self.right_pad = right_pad
        self.on_toggle_all = on_toggle_all
        self.select_mode = None
        self.all_checked = False
        self.partial_checked = False
        self.has_selectable = False
        self.setMouseTracking(True)
        self.setFixedHeight(30)

    def set_select_state(self, select_mode, *, all_checked=False, partial_checked=False, has_uploadable=False, has_selectable=None):
        if select_mode in ("upload", "delete"):
            self.select_mode = select_mode
        else:
            self.select_mode = "upload" if select_mode else None
        self.all_checked = bool(all_checked)
        self.partial_checked = bool(partial_checked)
        self.has_selectable = bool(has_uploadable if has_selectable is None else has_selectable)
        if not self.select_mode:
            self.setCursor(Qt.CursorShape.ArrowCursor)
        self.update()

    def _in_checkbox(self, pos):
        return bool(self.select_mode) and self.has_selectable and 0 <= pos.x() <= SELECT_LEFT_PAD + 4 and 0 <= pos.y() < self.height()

    def mouseMoveEvent(self, e):
        super().mouseMoveEvent(e)
        self.setCursor(
            Qt.CursorShape.PointingHandCursor if self._in_checkbox(e.position().toPoint()) else Qt.CursorShape.ArrowCursor
        )

    def leaveEvent(self, e):
        super().leaveEvent(e)
        self.setCursor(Qt.CursorShape.ArrowCursor)

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self._in_checkbox(e.position().toPoint()):
            if self.on_toggle_all:
                self.on_toggle_all()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            p.fillRect(self.rect(), ui.qc(ui.INK))
            if self.select_mode:
                s = 16
                bx = 12
                by = (self.height() - s) // 2
                checked_fill = ui.SALMON if self.select_mode == "delete" else ui.MINT
                border_col = ui.CARD if self.has_selectable else ui.MUTED
                fill_col = (checked_fill if self.all_checked else ui.WHITE) if self.has_selectable else ui.INK
                p.fillRect(bx, by, s, s, ui.qc(border_col))
                p.fillRect(bx + 2, by + 2, s - 4, s - 4, ui.qc(fill_col))
                if self.has_selectable and self.all_checked:
                    p.fillRect(bx + 5, by + 5, 6, 6, ui.qc(ui.INK))
                elif self.has_selectable and self.partial_checked:
                    p.fillRect(bx + 4, by + 7, 8, 2, ui.qc(ui.INK))
                _paint_cols(
                    p, self.rect(), [(c, ui.CARD) for c, _w in self.cols], ui.f_zh(9, True),
                    [w for _c, w in self.cols], right_pad=SELECT_RIGHT_PAD, left_pad=SELECT_LEFT_PAD,
                )
                p.setFont(ui.f_zh(9, True))
                p.setPen(ui.qc(ui.CARD))
                p.drawText(
                    self.rect().adjusted(0, 0, -12, 0),
                    Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter,
                    tr("录像"),
                )
            else:
                _paint_cols(
                    p, self.rect(), [(c, ui.CARD) for c, _w in self.cols], ui.f_zh(9, True),
                    [w for _c, w in self.cols], right_pad=self.right_pad,
                )


class ResultRow(ui.Clickable):

    def __init__(
        self,
        ident,
        row,
        stripe,
        command,
        on_delete=None,
        rec=None,
        *,
        select_mode=None,
        selected=False,
        uploaded=False,
        uploadable=False,
        raw_bytes=0,
        on_toggle=None,
    ):
        super().__init__()
        self.ident, self.row, self.stripe, self.command, self.rec = ident, row, stripe, command, rec
        if select_mode in ("upload", "delete"):
            self.select_mode = select_mode
        else:
            self.select_mode = "upload" if select_mode else None
        self.shared = is_shared(row, ident)
        self.multi = is_multi(row)
        self.gameplay = is_gameplay(row)
        self.uploadable = bool(uploadable)
        self.uploaded = bool(uploaded)
        self.selectable = (
            True if self.select_mode == "delete"
            else (self.uploadable and not self.uploaded if self.select_mode == "upload" else False)
        )
        self.selected = bool(selected) and self.selectable
        self.raw_bytes = int(raw_bytes or 0)
        self.on_toggle = on_toggle
        self.texts = cells(row)
        self.setFixedHeight(32)
        if self.select_mode and not self.selectable:
            self.setCursor(Qt.CursorShape.ArrowCursor)
        self.trash_btn = None
        if on_delete is not None and not self.select_mode:
            self.trash_btn = ui.TrashButton(
                self,
                lambda: on_delete(self.ident, self.row, self.rec),
                size=24,
                compact=True,
                tip="删除这条战绩",
            )
            self._place_trash()

    def set_selected(self, on):
        on = bool(on) and self.selectable
        if on != self.selected:
            self.selected = on
            self.update()

    def set_uploaded(self, on):
        on = bool(on)
        if on != self.uploaded:
            self.uploaded = on
            if self.select_mode == "upload":
                self.selectable = self.uploadable and not self.uploaded
                if not self.selectable:
                    self.selected = False
                    self.setCursor(Qt.CursorShape.ArrowCursor)
            self.update()

    def _place_trash(self):
        if self.trash_btn is not None:
            w, h = self.trash_btn.width(), self.trash_btn.height()
            self.trash_btn.move(max(0, self.width() - 26 - w), (self.height() - h) // 2)

    def resizeEvent(self, e):
        super().resizeEvent(e)
        self._place_trash()

    @staticmethod
    def _draw_badge(p, right_x, row_h, text, fill):
        label = tr(text)
        f = ui.f_zh(8, True)
        tw = ui._tw(f, label)
        bw = tw + 10
        bh = min(row_h - 10, ui._lh(f) + 4)
        bx = right_x - bw
        by = (row_h - bh) // 2
        p.fillRect(bx, by, bw, bh, ui.qc(ui.INK))
        p.fillRect(bx + 1, by + 1, bw - 2, bh - 2, ui.qc(fill))
        p.setFont(f)
        p.setPen(ui.qc(ui.INK))
        p.drawText(QRect(bx, by, bw, bh), Qt.AlignmentFlag.AlignCenter, label)
        return bx

    @classmethod
    def _draw_uploaded_badge(cls, p, right_x, row_h):
        return cls._draw_badge(p, right_x, row_h, "已上传", ui.MINT)

    def _category_palette(self):
        """按战绩类型返回 (普通底色, 隔行底色, 左侧色条)；普通模式返回原默认底色。"""
        if self.shared:
            return SHARED_ROW_BG, SHARED_ROW_STRIPE, SHARED_BAR
        if self.multi:
            return MULTI_ROW_BG, MULTI_ROW_STRIPE, MULTI_BAR
        if self.gameplay:
            return PLAY_ROW_BG, PLAY_ROW_STRIPE, PLAY_BAR
        return ui.CARD, ui.INSET, None

    def _base_bg(self):
        bg, stripe_bg, bar = self._category_palette()
        if bar is not None:
            return stripe_bg if self.stripe else bg
        if self.uploaded:
            return UPLOADED_ROW_STRIPE if self.stripe else UPLOADED_ROW_BG
        return stripe_bg if self.stripe else bg

    def _draw_left_accent(self, p):
        _bg, _stripe_bg, bar = self._category_palette()
        if bar and self.uploaded:
            mid = self.height() // 2
            p.fillRect(0, 0, 3, mid, ui.qc(bar))
            p.fillRect(0, mid, 3, self.height() - mid, ui.qc(ui.GOOD))
        elif bar:
            p.fillRect(0, 0, 3, self.height(), ui.qc(bar))
        elif self.uploaded:
            p.fillRect(0, 0, 3, self.height(), ui.qc(ui.GOOD))

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            if self.select_mode == "delete":
                if self.selected:
                    bg = DELETE_SEL_HOVER if self.hovered else DELETE_SEL_BG
                else:
                    hover_bg = ui.MINT_HOVER if (self.uploaded and not (self.shared or self.multi or self.gameplay)) else ui.PLAIN_HOVER
                    bg = hover_bg if self.hovered else self._base_bg()
                p.fillRect(self.rect(), ui.qc(bg))
                if self.selected:
                    p.fillRect(0, 0, 3, self.height(), ui.qc(ui.BAD))
                else:
                    self._draw_left_accent(p)
                p.fillRect(0, self.height() - 1, self.width(), 1, ui.qc(ui.DOT))

                s = 16
                bx = 12
                by = (self.height() - s) // 2
                p.fillRect(bx + 2, by + 2, s, s, ui.qc(ui.INK))
                p.fillRect(bx, by, s, s, ui.qc(ui.INK))
                p.fillRect(bx + 2, by + 2, s - 4, s - 4, ui.qc(ui.SALMON if self.selected else ui.WHITE))
                if self.selected:
                    p.fillRect(bx + 5, by + 5, 6, 6, ui.qc(ui.INK))

                _paint_cols(
                    p, self.rect(), self.texts, ui.f_zh(10, True),
                    [w for _c, w in COLS], right_pad=SELECT_RIGHT_PAD, left_pad=SELECT_LEFT_PAD,
                )

                right_rect = self.rect().adjusted(0, 0, -12, 0)
                align_r = Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter
                if self.uploadable:
                    f_sz = ui.f_mono(8, True)
                    lbl_sz = f"{max(0.1, self.raw_bytes / (1024 * 1024)):.1f} MB"
                    p.setFont(f_sz)
                    p.setPen(ui.qc(ui.INK if self.selected else ui.MUTED))
                    p.drawText(right_rect, align_r, lbl_sz)
                else:
                    f_no = ui.f_zh(8, True)
                    lbl_no = tr("无录像")
                    p.setFont(f_no)
                    p.setPen(ui.qc(ui.MUTED))
                    p.drawText(right_rect, align_r, lbl_no)
                return

            if self.select_mode == "upload":
                if self.uploaded:
                    bg = self._base_bg()
                elif not self.uploadable:
                    bg = self._base_bg()
                elif self.selected:
                    bg = ui.MINT_HOVER if self.hovered else ui.YELLOW_HOVER
                else:
                    bg = ui.MINT_HOVER if self.hovered else self._base_bg()
                p.fillRect(self.rect(), ui.qc(bg))
                self._draw_left_accent(p)
                p.fillRect(0, self.height() - 1, self.width(), 1, ui.qc(ui.DOT))

                s = 16
                bx = 12
                by = (self.height() - s) // 2
                if self.uploaded:
                    p.fillRect(bx, by, s, s, ui.qc(ui.GOOD))
                    p.fillRect(bx + 2, by + 2, s - 4, s - 4, ui.qc(ui.MINT))
                    p.setFont(ui.f_mono(9, True))
                    p.setPen(ui.qc(ui.INK))
                    p.drawText(QRect(bx, by, s, s), Qt.AlignmentFlag.AlignCenter, "✓")
                elif self.uploadable:
                    p.fillRect(bx + 2, by + 2, s, s, ui.qc(ui.INK))
                    p.fillRect(bx, by, s, s, ui.qc(ui.INK))
                    p.fillRect(bx + 2, by + 2, s - 4, s - 4, ui.qc(ui.MINT if self.selected else ui.WHITE))
                    if self.selected:
                        p.fillRect(bx + 5, by + 5, 6, 6, ui.qc(ui.INK))
                else:
                    p.fillRect(bx, by, s, s, ui.qc(ui.MUTED))
                    p.fillRect(bx + 2, by + 2, s - 4, s - 4, ui.qc(ui.DISABLED))

                row_texts = self.texts if (self.uploadable and not self.uploaded) else (
                    self.texts if self.uploaded else [(t, ui.MUTED) for t, _c in self.texts]
                )
                _paint_cols(
                    p, self.rect(), row_texts, ui.f_zh(10, True),
                    [w for _c, w in COLS], right_pad=SELECT_RIGHT_PAD, left_pad=SELECT_LEFT_PAD,
                )

                right_rect = self.rect().adjusted(0, 0, -12, 0)
                align_r = Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter
                if self.uploaded:
                    self._draw_uploaded_badge(p, self.width() - 12, self.height())
                elif not self.uploadable:
                    f_no = ui.f_zh(8, True)
                    lbl_no = tr("无录像")
                    p.setFont(f_no)
                    p.setPen(ui.qc(ui.MUTED))
                    p.drawText(right_rect, align_r, lbl_no)
                else:
                    f_sz = ui.f_mono(8, True)
                    lbl_sz = f"{max(0.1, self.raw_bytes / (1024 * 1024)):.1f} MB"
                    p.setFont(f_sz)
                    p.setPen(ui.qc(ui.MUTED))
                    p.drawText(right_rect, align_r, lbl_sz)
                return

            bg = ui.MINT_HOVER if self.hovered else self._base_bg()
            p.fillRect(self.rect(), ui.qc(bg))
            self._draw_left_accent(p)
            p.fillRect(0, self.height() - 1, self.width(), 1, ui.qc(ui.DOT))
            _paint_cols(p, self.rect(), self.texts, ui.f_zh(10, True), [w for _c, w in COLS], right_pad=LIST_RIGHT_PAD)
            badge_right = self.width() - 74
            if self.uploaded:
                self._draw_uploaded_badge(p, badge_right, self.height())
            if self.rec is not None:
                tri_color = ui.GOOD
                tx = self.width() - 66
                cy = self.height() // 2
                for i in range(6):
                    h = 11 - 2 * i
                    p.fillRect(tx + i, cy - h // 2, 1, h, ui.qc(tri_color))
            p.setPen(ui.qc(ui.MUTED))
            p.setFont(ui.f_mono(10, True))
            p.drawText(self.rect().adjusted(0, 0, -12, 0), Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter, "›")

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self.rect().contains(e.position().toPoint()):
            if self.select_mode:
                if self.on_toggle:
                    self.on_toggle(self.ident, self.uploadable, self.uploaded)
                return
            if self.trash_btn is not None and self.trash_btn.geometry().contains(e.position().toPoint()):
                return
            self.command(self.ident, self.row)


class Stat(ui.QWidget):

    def __init__(self, title, value, fill=ui.WHITE, font=None):
        super().__init__()
        self.title, self.value, self.fill = title, value, fill
        self.vfont = font or ui.f_mono(15, True)
        self.setFixedHeight(64)
        self.setMinimumWidth(90)

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            r = ui.paint_box(p, self.width(), self.height(), self.fill, 2, 3)
            p.setPen(ui.qc(ui.MUTED))
            p.setFont(ui.f_zh(9, True))
            p.drawText(r.adjusted(10, 4, -6, 0), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop, tr(self.title))
            p.setPen(ui.qc(ui.INK))
            p.setFont(self.vfont)
            p.drawText(r.adjusted(10, 0, -6, -4), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignBottom, tr(self.value))


class _UploadNoteDialog(QDialog):
    """确认上传回放并填写备注的轻量弹窗（单局与列表多选共用）。"""

    def __init__(self, parent, items):
        """items: list of (ident, row, rec, brief_text, raw_bytes, was_uploaded)"""
        super().__init__(parent)
        self.setWindowFlags(Qt.WindowType.Dialog | Qt.WindowType.FramelessWindowHint)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setModal(True)
        self.note_var = ui.Var("")
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        box = ui.Box(self, fill=ui.CARD, border=2, shadow=6, pad=(20, 16, 20, 16))
        outer.addWidget(box)

        count = len(items)
        total_raw = sum(int(it[4] or 0) for it in items)
        dup_count = sum(1 for it in items if it[5])
        raw_mb = total_raw / (1024 * 1024)
        est_mb = max(0.1, raw_mb * 0.5)

        head, hl = ui.hbox(spacing=8)
        hl.addWidget(ui.Label("上传回放给作者", font=ui.f_zh(12, True)), 0, Qt.AlignmentFlag.AlignVCenter)
        if count == 1 and dup_count:
            hl.addWidget(ui.Tag(None, "已上传过", fill=ui.MINT, font=ui.f_zh(8, True)), 0, Qt.AlignmentFlag.AlignVCenter)
        elif count > 1:
            hl.addWidget(ui.Tag(None, T("已选 {0} 局", count), fill=ui.MINT, font=ui.f_zh(8, True)), 0, Qt.AlignmentFlag.AlignVCenter)
        hl.addStretch(1)
        box.lay.addWidget(head)
        box.lay.addSpacing(8)

        if count == 1:
            desc = T("{0}\n原始录像约 {1:.1f} MB，将自动压缩为 .hbmatch（预计约 {2:.1f} MB）发送给作者。", items[0][3], raw_mb, est_mb)
        else:
            desc = T("共选 {0} 局回放（原始录像约 {1:.1f} MB，预计压缩后约 {2:.1f} MB），将自动打包发送给作者。", count, raw_mb, est_mb)
            if dup_count:
                desc += "\n" + T("（其中 {0} 局之前已上传过）", dup_count)
        info = ui.Label(desc, font=ui.f_zh(9), wrap=True)
        info.setMinimumWidth(ui.px(400))
        info.setMaximumWidth(ui.px(520))
        box.lay.addWidget(info)
        box.lay.addSpacing(10)

        box.lay.addWidget(ui.Label("附言备注（选填，例如：Bug 对局说明 / AI 训练素材）：", font=ui.f_zh(9), fg=ui.MUTED))
        box.lay.addSpacing(4)
        self.entry = ui.Entry(None, self.note_var, width=42, font=ui.f_zh(10), shadow=2, expand=True)
        self.entry.edit.setMaxLength(240)
        self.entry.edit.setPlaceholderText(tr("留空也可直接上传…"))
        self.entry.edit.returnPressed.connect(self.accept)
        box.lay.addWidget(self.entry)
        box.lay.addSpacing(8)

        priv = ui.Label("仅上传战绩与游戏内回放数据（无画面与声音），仅作者可见，不对外公开。", font=ui.f_zh(8), fg=ui.MUTED, wrap=True)
        priv.setMaximumWidth(ui.px(520))
        box.lay.addWidget(priv)
        box.lay.addSpacing(14)

        row, rl = ui.hbox(spacing=10)
        rl.addStretch(1)
        rl.addWidget(ui.Button(None, "确认上传", self.accept, kind="primary", padx=14, pady=4))
        rl.addWidget(ui.Button(None, "取消", self.reject, padx=12, pady=4))
        box.lay.addWidget(row)

    def showEvent(self, e):
        super().showEvent(e)
        self.adjustSize()
        par = self.parentWidget()
        if par is not None:
            win = par.window()
            c = win.mapToGlobal(win.rect().center())
            self.move(c.x() - self.width() // 2, c.y() - self.height() // 2)
        self.entry.edit.setFocus()


class ResultsPage(Page):
    key = "results"
    tab = "战绩"
    when = ""

    def build(self):
        self.rows = {}
        self.recs = []
        self.rec_index = netrec_index.NetrecIndex()
        self.reading = False
        self.opened = None
        self.opened_ident = None
        self.opened_rec = None
        self.replay_triggered = False
        self._opened_players = []
        self._resolved_loadouts = []
        self._rec_loadout = None
        self._rec_loading = False
        self._rec_load_token = 0
        self._expanded_idx = None
        self._detail_panel = None
        self._player_rows = []
        self._hover_idx = None
        self._hover_pos = None
        self._select_mode = None
        self._selected_idents = set()
        self._result_rows = []
        self._uploaded_map = {}
        self._batch_uploading = False
        self._upload_cancel_flag = False
        self._upload_bridge = ui.Bridge()
        self._list_scroll_pos = 0
        self._keep_limit = load_keep_limit()
        self._display_limit = SHOW_MAX

        # ---- 列表
        self.list_card = ui.Card(self.view, "RESULTS", "最近的战斗", fill=ui.MINT, note=_keep_note_text(self._keep_limit))
        vc = Qt.AlignmentFlag.AlignVCenter
        # 战绩保留上限控件（最低 50，最右侧红格为无上限，同刷怪上限滑条样式）
        self.v_keep = ui.Var(self._keep_limit)
        self.sl_keep = ui.StepSlider(
            None, [(v, keep_limit_label(v)) for v in KEEP_VALUES], self.v_keep,
            command=self._on_keep_limit_changed, width=220, text_width=86, tail=True,
            on_type=_parse_keep_limit_input, format_val=keep_limit_label,
        )
        if self._keep_limit not in KEEP_VALUES:
            self.sl_keep.set_current(keep_limit_label(self._keep_limit), changed=True)
        self.keep_hint_lbl = ui.ElideLabel("", font=ui.f_zh(9), fg=ui.MUTED)
        self._sync_keep_hint()
        keep_bar = ui.Box(None, fill=ui.PANEL, border=1, shadow=0, pad=(10, 5, 10, 5), vertical=False)
        keep_bar.lay.setSpacing(10)
        keep_lbl = ui.Label("战绩保留", font=ui.f_zh(10, True), fg=ui.INK)
        ui.hover_help(
            keep_bar, "战绩保留上限",
            "控制本地自动保留的最近战绩与回放局数（最低 50 局；最右侧红格为「无上限」，点击数值可手打输入）。超过上限时自动清理最旧的战绩与对应录像，导入的他人分享不受影响。",
        )
        keep_bar.lay.addWidget(keep_lbl, 0, vc)
        keep_bar.lay.addWidget(self.sl_keep, 0, vc)
        keep_bar.lay.addWidget(self.keep_hint_lbl, 1, vc)
        self.list_card.add(keep_bar)

        self.filter = ui.Var(-1)
        self.seg = ui.Segmented(None, FILTERS, self.filter, command=lambda _v: self._on_filter_changed(), padx=9, pady=4, shadow=3)
        self.btn_batch_upload = ui.Button(None, "上传回放", self._open_batch_upload, kind="primary", font=ui.f_zh(9, True), padx=10, pady=3, shadow=3)
        ui.hover_help(self.btn_batch_upload, "上传回放给作者", "直接在当前战绩列表多选（支持全选），填写备注后一键压缩打包上传给作者（用于 AI 潜兵训练与研究，无需翻墙或登 Google）。")
        self.btn_import = ui.Button(None, "导入战绩 / 回放", self._import_files, kind="accent", font=ui.f_zh(9, True), padx=10, pady=3, shadow=3)
        ui.hover_help(self.btn_import, "导入别人的战绩或回放", "支持导入别人发来的 HellBox 战绩包（.hbmatch / .zip）或录像文件（.nrec），导入后可在列表里直接回放。")
        self.btn_batch_delete = ui.Button(None, "批量删除", self._open_batch_delete, kind="danger", font=ui.f_zh(9, True), padx=10, pady=3, shadow=3)
        ui.hover_help(self.btn_batch_delete, "批量删除战绩", "在当前战绩列表多选要删除的对局（支持全选 / 全选他人分享），确认后可一并删除对应的战绩与回放录像。")
        bar_w, bar_lay = ui.hbox()
        bar_lay.addWidget(self.seg, 0, vc)
        bar_lay.addStretch(1)
        bar_lay.addWidget(self.btn_batch_upload, 0, vc)
        bar_lay.addSpacing(8)
        bar_lay.addWidget(self.btn_import, 0, vc)
        bar_lay.addSpacing(8)
        bar_lay.addWidget(self.btn_batch_delete, 0, vc)
        self.list_card.add(bar_w, top=8)

        # 原地多选工具栏（点击「上传回放」或「批量删除」后显示）
        self.select_bar = ui.Box(None, fill=ui.YELLOW_HOVER, border=2, shadow=3, pad=(10, 6, 10, 6), vertical=False)
        self.select_bar.lay.setSpacing(6)
        self.btn_sel_all = ui.Button(None, "全选", self._toggle_select_all_shown, kind="accent", font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        self.btn_sel_new = ui.Button(None, "全选未上传", self._select_unuploaded_shown, font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        self.btn_sel_shared = ui.Button(None, "全选他人分享", self._select_shared_shown, font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        self.btn_sel_clear = ui.Button(None, "清空", self._clear_upload_selection, font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        self.sel_info_lbl = ui.Label("", font=ui.f_zh(9, True), fg=ui.INK)
        self.btn_sel_confirm = ui.Button(None, "确定上传", self._confirm_selected_upload, kind="primary", font=ui.f_zh(9, True), padx=12, pady=2, shadow=2)
        self.btn_sel_del_confirm = ui.Button(None, "确定删除", self._confirm_selected_delete, kind="danger", font=ui.f_zh(9, True), padx=12, pady=2, shadow=2)
        self.btn_sel_cancel = ui.Button(None, "取消", self._exit_select_mode, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2)
        self.select_bar.lay.addWidget(self.btn_sel_all, 0, vc)
        self.select_bar.lay.addWidget(self.btn_sel_new, 0, vc)
        self.select_bar.lay.addWidget(self.btn_sel_shared, 0, vc)
        self.select_bar.lay.addWidget(self.btn_sel_clear, 0, vc)
        self.select_bar.lay.addSpacing(4)
        self.select_bar.lay.addWidget(self.sel_info_lbl, 0, vc)
        self.select_bar.lay.addStretch(1)
        self.select_bar.lay.addWidget(self.btn_sel_confirm, 0, vc)
        self.select_bar.lay.addWidget(self.btn_sel_del_confirm, 0, vc)
        self.select_bar.lay.addWidget(self.btn_sel_cancel, 0, vc)
        self.list_card.add(self.select_bar, top=8)
        self.select_bar.hide()

        # 后台上传进度条（上传期间在列表顶部展示，不阻塞浏览）
        self.progress_bar = ui.Box(None, fill=ui.SKY, border=2, shadow=3, pad=(10, 6, 10, 6), vertical=False)
        self.progress_lbl = ui.Label("", font=ui.f_zh(9, True), fg=ui.INK)
        self.btn_cancel_queue = ui.Button(None, "取消剩余", self._cancel_upload_queue, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2)
        self.progress_bar.lay.addWidget(self.progress_lbl, 0, vc)
        self.progress_bar.lay.addStretch(1)
        self.progress_bar.lay.addWidget(self.btn_cancel_queue, 0, vc)
        self.list_card.add(self.progress_bar, top=8)
        self.progress_bar.hide()

        self.summary = self.list_card.add(ui.text(self.list_card.body, "", bold=True, size=10), top=8)
        frame = ui.Box(fill=ui.CARD, border=2, shadow=4)
        self.header_row = HeaderRow(COLS, right_pad=LIST_RIGHT_PAD, on_toggle_all=self._toggle_select_all_shown)
        frame.lay.addWidget(self.header_row)
        self.list_box, self.list_lay = ui.vbox()
        frame.lay.addWidget(self.list_box)
        self.empty = ui.text(None, "还没有记录。打完一局（结算画面出来）就会自动记下来。", muted=True, size=10)
        self.empty.setContentsMargins(12, 14, 12, 14)
        frame.lay.addWidget(self.empty)
        self.more_bar, ml = ui.hbox()
        self.more_bar.setContentsMargins(10, 8, 10, 8)
        self.btn_load_more = ui.Button(None, "显示更多战绩", self._load_more_rows, font=ui.f_zh(9, True), padx=14, pady=3, shadow=2)
        ml.addStretch(1)
        ml.addWidget(self.btn_load_more, 0, vc)
        ml.addStretch(1)
        self.more_bar.hide()
        frame.lay.addWidget(self.more_bar)
        self.list_card.add(frame, top=8)
        self.list_row = self.view.row(self.list_card)

        # ---- 战绩卡片
        self.card = ui.Card(self.view, "REPORT", "战绩卡片", fill=ui.YELLOW)
        top_bar, top_lay = ui.hbox()
        self.btn_back = ui.Button(None, "‹ 返回列表", self.close_detail, padx=10, pady=3)
        self.btn_replay = ui.Button(None, tr("回放"), self._start_replay, kind="primary", padx=12, pady=3)
        self.btn_share = ui.Button(None, "发给别人", self._export_opened, kind="accent", padx=10, pady=3)
        ui.hover_help(self.btn_share, "发给别人", "把这局的战绩和回放录像打包成一个 .hbmatch 文件，发给好友导入即可查看战绩并播放回放。")
        self.btn_upload = ui.Button(None, "上传给作者", self._upload_opened, kind="accent", padx=10, pady=3)
        ui.hover_help(self.btn_upload, "上传给作者", "一键把这局战绩与回放录像压缩上传给作者（用于 AI 潜兵训练与研究，仅作者可见，无需翻墙）。")
        self.btn_delete = ui.TrashButton(None, self._delete_opened, size=26, compact=False, tip="删除这条战绩")
        ui.hover_help(self.btn_delete, "删除战绩", "删除当前这条战绩记录（如有录像，可选择是否连同录像一起删除）。")
        self.replay_note = ui.text(None, "", muted=True, size=9)
        top_lay.addWidget(self.btn_back, 0, vc)
        top_lay.addSpacing(10)
        top_lay.addWidget(self.btn_replay, 0, vc)
        top_lay.addSpacing(8)
        top_lay.addWidget(self.btn_share, 0, vc)
        top_lay.addSpacing(8)
        top_lay.addWidget(self.btn_upload, 0, vc)
        top_lay.addSpacing(10)
        top_lay.addWidget(self.replay_note, 1, vc)
        top_lay.addSpacing(8)
        top_lay.addWidget(self.btn_delete, 0, vc)
        self.card.add(top_bar)
        head_w, head_lay = ui.hbox(spacing=10)
        self.head = ui.Label("", font=ui.f_zh(15, True))
        self.shared_tag = _MiniTag("他人分享", fill=ui.SKY)
        self.shared_tag.hide()
        self.uploaded_tag = _MiniTag("已上传", fill=ui.MINT)
        self.uploaded_tag.hide()
        head_lay.addWidget(self.head, 0, vc)
        head_lay.addWidget(self.shared_tag, 0, vc)
        head_lay.addWidget(self.uploaded_tag, 0, vc)
        head_lay.addStretch(1)
        self.card.add(head_w, top=12)
        self.sub = self.card.add(ui.text(self.card.body, "", muted=True, size=10), top=2)
        self.mods = self.card.add(ui.text(self.card.body, "", size=10), top=6)
        self.stats_w, self.stats_lay = ui.hbox(spacing=12)
        self.card.add(self.stats_w, top=12)
        self.players_title = self.card.add(ui.Label("玩家", font=ui.f_zh(11, True)), top=16)
        self.players_frame = ui.Box(fill=ui.CARD, border=2, shadow=4)
        self.players_frame.lay.addWidget(HeaderRow(self.PCOLS, right_pad=26))
        self.players_box, self.players_lay = ui.vbox()
        self.players_frame.lay.addWidget(self.players_box)
        self.card.add(self.players_frame, top=6)
        self.players_note = self.card.add(ui.text(self.card.body, "", muted=True, size=9), top=8)
        self.card_row = self.view.row(self.card)
        self.card_row.hide()
        self._popup = LoadoutPopup(self.card)
        self._hover_timer = QTimer(self.card)
        self._hover_timer.setSingleShot(True)
        self._hover_timer.setInterval(1000)
        self._hover_timer.timeout.connect(self._show_hover_popup)
        self.view.verticalScrollBar().valueChanged.connect(lambda _v: self._cancel_hover())
        self._hide_filter = _HideFilter(self.card, self._cancel_hover)
        self.card.installEventFilter(self._hide_filter)
        self.app.after(400, self._tick)

    PCOLS = [("玩家", 4), ("杀敌", 1), ("死亡", 1), ("误杀", 1), ("命中率", 2), ("样本", 1), ("撤离", 1)]

    # 2026-11-28 录制开关挪到「录制」页（pages/record.py）
    def on_show(self):
        if self.opened is not None:
            self._update_replay_bar(keep_feedback=True)
        self._maybe_show_ai_notice()

    def _maybe_show_ai_notice(self):
        """2026-12-17 用户定：点开战绩/回放页弹窗提醒作者在做 AI 潜兵、可上传回放帮忙；取消「不再提醒」，每次启动进页均提醒一次。"""
        if "--check-ui" in sys.argv or getattr(self, "_ai_notice_shown", False):
            return
        self._ai_notice_shown = True
        self.app.after(150, self._show_ai_notice_dialog)

    def _show_ai_notice_dialog(self):
        d = ui.MessageDialog(
            self.app,
            "作者正在做一个 AI 潜兵，需要高质量的真人战斗回放数据。如果你有打得好的精彩对局，可以直接在本页点「上传回放」多选（或点开某局按「上传给作者」）一键发给作者，传不传完全由你决定。",
            "info", "知道了", title="AI 潜兵回放征集")
        d.exec()

    def sync(self):
        if self.opened is not None:
            self._update_replay_bar(keep_feedback=True)

    def _sync_keep_hint(self):
        v = normalize_keep_limit(self._keep_limit)
        if v == UNLIMITED_KEEP:
            self.keep_hint_lbl.config(text=tr("不自动清理旧战绩与录像（点数值可手打）"))
        else:
            self.keep_hint_lbl.config(text=tr("超出清理最旧本地战绩与录像（点数值可手打）"))
        if hasattr(self, "list_card") and hasattr(self.list_card, "note_lab"):
            self.list_card.note_lab.config(text=_keep_note_text(v))

    def _on_filter_changed(self):
        self._display_limit = SHOW_MAX
        self.refresh()

    def _load_more_rows(self):
        self._display_limit += SHOW_MAX
        self.refresh()

    def _on_keep_limit_changed(self, val):
        new_val = normalize_keep_limit(val)
        old_val = self._keep_limit
        if new_val == old_val:
            self.sl_keep.set_current(keep_limit_label(new_val) if new_val not in KEEP_VALUES else None, changed=(new_val != MAX_MATCHES))
            return
        if new_val != UNLIMITED_KEEP:
            own_cnt = sum(1 for k, r in (self.rows or {}).items() if isinstance(r, dict) and not is_shared(r, k))
            if own_cnt > new_val:
                excess_n = own_cnt - new_val
                ok = self.app.ask(T(
                    "当前已有 {0} 局本地战绩，将保留上限调为 {1} 局会立刻清理最旧的 {2} 局战绩及对应录像。\n\n确定继续吗？",
                    own_cnt, new_val, excess_n,
                ))
                if not ok:
                    self.v_keep.set(old_val)
                    self.sl_keep.set_current(keep_limit_label(old_val) if old_val not in KEEP_VALUES else None, changed=(old_val != MAX_MATCHES))
                    self.sl_keep.update()
                    return
        try:
            saved = save_keep_limit(new_val)
        except OSError as e:
            self.app.say(T("保存战绩保留上限失败：{0}", e), "err")
            self.v_keep.set(old_val)
            self.sl_keep.set_current(keep_limit_label(old_val) if old_val not in KEEP_VALUES else None, changed=(old_val != MAX_MATCHES))
            self.sl_keep.update()
            return
        self._keep_limit = saved
        self.v_keep.set(saved)
        self.sl_keep.set_current(keep_limit_label(saved) if saved not in KEEP_VALUES else None, changed=(saved != MAX_MATCHES))
        self.sl_keep.update()
        self._sync_keep_hint()
        if saved == UNLIMITED_KEEP:
            self.app.say(tr("战绩保留已设为「无上限」，将不再自动清理旧战绩与录像。"), "ok")
            return
        rows, rm_m, rm_r = prune_excess_matches(self.rows, self.recs, keep=saved)
        if rm_m or rm_r:
            self.rec_index.clear_cache()
            self.recs = self.rec_index.scan()
            self.rows = rows
            self.refresh()
            self.app.say(T("战绩保留上限已设为 {0} 局，已清理超出上限的 {1} 局旧战绩与 {2} 个录像。", saved, rm_m, rm_r), "ok")
        else:
            self.app.say(T("战绩保留上限已设为 {0} 局。", saved), "ok")

    # ------------------------------------------------------------ 读记录
    def _load_all(self):
        recs = self.rec_index.scan()
        rows = add_lost(read(), recs)
        rows, rm_m, rm_r = prune_excess_matches(rows, recs, keep=self._keep_limit)
        if rm_m or rm_r:
            recs = self.rec_index.scan()
        return rows, recs

    def _tick(self):
        if not self.reading:
            self.reading = True
            self.app.bg(self._load_all, self._got)
        self.app.after(3000, self._tick)

    def _got(self, ok, result):
        self.reading = False
        if ok:
            rows, recs = result
            changed = rows != self.rows or recs != self.recs
            self.rows, self.recs = rows, recs
            if changed:
                self.refresh()
                if self.opened is not None:
                    self._update_replay_bar(keep_feedback=True)
        elif self.app.current is self:
            self.summary.config(text=T('读取战绩失败：{0}', result))

    # ------------------------------------------------------------ 列表
    def _rec_file_info(self, row):
        if not isinstance(row, dict):
            return None, False, 0
        rec = rec_for(row, self.recs)
        if rec is None or not getattr(rec, "path", None):
            return None, False, 0
        try:
            if not rec.path.is_file():
                return rec, False, 0
            return rec, True, rec.path.stat().st_size
        except OSError:
            return rec, False, 0

    def _sync_list_bars(self):
        in_sel = bool(self._select_mode)
        is_del = (self._select_mode == "delete")
        self.btn_batch_upload.setVisible(not in_sel)
        self.btn_import.setVisible(not in_sel)
        self.btn_batch_delete.setVisible(not in_sel)
        self.btn_batch_upload.set_enabled(not self._batch_uploading)
        self.btn_batch_delete.set_enabled(not self._batch_uploading)
        self.btn_batch_upload.set_text("正在上传…" if self._batch_uploading else "上传回放")
        self.select_bar.set_fill(DELETE_BAR_BG if is_del else ui.YELLOW_HOVER)
        self.btn_sel_new.setVisible(self._select_mode == "upload")
        self.btn_sel_confirm.setVisible(self._select_mode == "upload")
        self.btn_sel_del_confirm.setVisible(is_del)
        if not is_del:
            self.btn_sel_shared.setVisible(False)
        self.select_bar.setVisible(in_sel)
        self.progress_bar.setVisible(self._batch_uploading and not in_sel)
        self.summary.setVisible(not in_sel)

    def _sync_selection_ui(self):
        self._sync_list_bars()
        if not self._select_mode:
            self.header_row.set_select_state(None)
            return

        if self._select_mode == "delete":
            for r in self._result_rows:
                r.set_selected(r.ident in self._selected_idents)

            selectable_rows = list(self._result_rows)
            has_sel = bool(selectable_rows)
            sel_in_view = sum(1 for r in selectable_rows if r.ident in self._selected_idents)
            all_checked = has_sel and sel_in_view == len(selectable_rows)
            partial_checked = has_sel and 0 < sel_in_view < len(selectable_rows)
            has_shared_in_view = any(r.shared for r in selectable_rows)

            self.header_row.set_select_state(
                "delete",
                all_checked=all_checked,
                partial_checked=partial_checked,
                has_selectable=has_sel,
            )
            self.btn_sel_all.set_enabled(has_sel)
            self.btn_sel_all.set_text("取消全选" if all_checked else "全选")
            self.btn_sel_shared.setVisible(has_shared_in_view)
            self.btn_sel_shared.set_enabled(has_shared_in_view)

            row_rec_by_id = {r.ident: (r.uploadable, r.raw_bytes) for r in selectable_rows}
            valid_ids = set()
            n_rec = 0
            total_bytes = 0
            for ident in list(self._selected_idents):
                if ident not in self.rows:
                    continue
                valid_ids.add(ident)
                if ident in row_rec_by_id:
                    ok_file, raw_bytes = row_rec_by_id[ident]
                else:
                    _rec, ok_file, raw_bytes = self._rec_file_info(self.rows.get(ident))
                if ok_file:
                    n_rec += 1
                    total_bytes += raw_bytes
            self._selected_idents = valid_ids

            n_sel = len(self._selected_idents)
            self.btn_sel_clear.set_enabled(n_sel > 0)
            self.btn_sel_del_confirm.set_enabled(n_sel > 0)
            if n_sel > 0:
                if n_rec > 0:
                    rec_mb = max(0.1, total_bytes / (1024 * 1024))
                    self.sel_info_lbl.config(
                        text=T("已选 {0} 条战绩（含 {1} 个回放录像，约 {2:.1f} MB）", n_sel, n_rec, rec_mb),
                        fg=ui.INK,
                    )
                else:
                    self.sel_info_lbl.config(text=T("已选 {0} 条战绩（不含回放录像）", n_sel), fg=ui.INK)
            else:
                self.sel_info_lbl.config(text=tr("请勾选要删除的战绩"), fg=ui.MUTED)
            return

        for r in self._result_rows:
            if r.uploaded:
                self._selected_idents.discard(r.ident)
            r.set_selected(r.ident in self._selected_idents)

        selectable_rows = [r for r in self._result_rows if r.uploadable and not r.uploaded]
        has_up = bool(selectable_rows)
        sel_in_view = sum(1 for r in selectable_rows if r.ident in self._selected_idents)
        all_checked = has_up and sel_in_view == len(selectable_rows)
        partial_checked = has_up and 0 < sel_in_view < len(selectable_rows)

        self.header_row.set_select_state(
            "upload",
            all_checked=all_checked,
            partial_checked=partial_checked,
            has_selectable=has_up,
        )
        self.btn_sel_all.set_enabled(has_up)
        self.btn_sel_all.set_text("取消全选" if all_checked else "全选")
        self.btn_sel_new.set_enabled(has_up)

        size_by_id = {r.ident: r.raw_bytes for r in selectable_rows}
        valid_ids = set()
        total_bytes = 0
        for ident in list(self._selected_idents):
            if str(ident) in self._uploaded_map:
                continue
            if ident in size_by_id:
                valid_ids.add(ident)
                total_bytes += size_by_id[ident]
            else:
                row = self.rows.get(ident)
                _rec, ok_file, raw_bytes = self._rec_file_info(row)
                if ok_file:
                    valid_ids.add(ident)
                    total_bytes += raw_bytes
        self._selected_idents = valid_ids

        n_sel = len(self._selected_idents)
        self.btn_sel_clear.set_enabled(n_sel > 0)
        self.btn_sel_confirm.set_enabled(n_sel > 0)
        if n_sel > 0:
            est_mb = max(0.1, total_bytes / (1024 * 1024) * 0.5)
            self.sel_info_lbl.config(text=T("已选 {0} 局 · 预计约 {1:.1f} MB", n_sel, est_mb), fg=ui.INK)
        else:
            self.sel_info_lbl.config(text=tr("请勾选要上传的回放"), fg=ui.MUTED)

    def refresh(self):
        f = self.filter.get()
        shown = sorted(((k, r) for k, r in self.rows.items() if in_filter(r, f)),
                       key=lambda kv: kv[1]["epoch"], reverse=True)
        self._uploaded_map = replay_uploader.load_uploaded_map()
        ui.clear_layout(self.list_lay)
        self._result_rows = []
        vis_limit = max(SHOW_MAX, int(self._display_limit or SHOW_MAX))
        for i, (ident, row) in enumerate(shown[:vis_limit]):
            rec, ok_file, raw_bytes = self._rec_file_info(row)
            rwidget = ResultRow(
                ident,
                row,
                i % 2,
                self.open_detail,
                on_delete=self._delete_row,
                rec=rec,
                select_mode=self._select_mode,
                selected=(ident in self._selected_idents),
                uploaded=(str(ident) in self._uploaded_map),
                uploadable=ok_file,
                raw_bytes=raw_bytes,
                on_toggle=self._on_row_toggle,
            )
            self._result_rows.append(rwidget)
            self.list_lay.addWidget(rwidget)
        self.empty.setVisible(not shown)
        remain = len(shown) - vis_limit
        if remain > 0:
            self.btn_load_more.set_text(T("显示更多战绩（还有 {0} 局）", remain))
            self.more_bar.show()
        else:
            self.more_bar.hide()
        recent = [r for _k, r in shown[:20]]
        wins = sum(r["won"] for r in recent)
        shared_cnt = sum(1 for k, r in shown if is_shared(r, k))
        if not recent:
            summary_txt = ""
        elif shared_cnt > 0:
            summary_txt = T("共 {0} 局（含 {1} 局他人分享） · 最近 {2} 局通关 {3} 局", len(shown), shared_cnt, len(recent), wins)
        else:
            summary_txt = T("共 {0} 局 · 最近 {1} 局通关 {2} 局", len(shown), len(recent), wins)
        self.summary.config(text=summary_txt)
        self._sync_selection_ui()

    # ------------------------------------------------------------ 删除、分享导出与导入
    def _delete_opened(self):
        if self.opened is None:
            return
        self._delete_row(self.opened_ident, self.opened, self.opened_rec)

    def _delete_row(self, ident, row, rec):
        if not ident:
            return
        has_rec = bool(rec is not None and rec.path.is_file())
        delete_rec = False
        if has_rec:
            choice = ui.choose(
                self.app,
                tr("删除这条战绩？\n\n这局还带有回放录像，要一起删掉吗？"),
                tr("连同录像一起删"),
                tr("只删战绩，留着录像"),
                cancel=tr("取消"),
                kind="warn",
            )
            if choice is None:
                return
            delete_rec = (choice == "first")
        else:
            if not self.app.ask(tr("删除这条战绩？（删掉后不会再出现）")):
                return
        try:
            removed_rec = delete_result(ident, row, rec, delete_rec=delete_rec)
        except OSError as e:
            self.app.say(T("没删掉：{0}", e), "err")
            return
        if removed_rec:
            self.rec_index.clear_cache()
            self.recs = [r for r in self.recs if r.filename != rec.filename]
        self.rows.pop(ident, None)
        if self.opened_ident == ident:
            self.close_detail()
        self.refresh()
        msg = tr("已删除战绩与回放录像。") if removed_rec else tr("已删除这条战绩。")
        self.app.say(msg, "ok")

    def _export_opened(self):
        if self.opened is None:
            return
        row = self.opened
        ident = self.opened_ident
        rec = self.opened_rec
        default_dir = str(Path.home() / "Desktop") if (Path.home() / "Desktop").is_dir() else str(Path.home())
        default_path = os.path.join(default_dir, default_export_name(row))
        chosen, _flt = QFileDialog.getSaveFileName(
            self.view,
            tr("导出战绩发给别人"),
            default_path,
            tr("HellBox 战绩包 (*.hbmatch);;ZIP 压缩包 (*.zip)"),
        )
        if not chosen:
            return
        self.app.say(tr("正在打包战绩…"), "info")

        def done(ok, res):
            if not ok:
                self.app.say(T("导出失败：{0}", res), "err")
                return
            dst, has_rec = res
            note = tr("已导出（含战绩和回放录像），可直接把文件发给别人。") if has_rec else tr("已导出战绩卡片（这局没有回放录像），可直接把文件发给别人。")
            self.app.say(note, "ok")
            if self.app.ask(T("{0}\n\n文件位置：{1}\n\n要打开所在文件夹方便发送吗？", note, dst)):
                try:
                    import subprocess
                    subprocess.Popen(["explorer", "/select,", os.path.normpath(str(dst))])
                except OSError:
                    try:
                        os.startfile(str(Path(dst).parent))
                    except OSError:
                        pass

        self.app.bg(lambda: export_match(ident, row, rec, chosen), done)

    # ------------------------------------------------------------ 上传给作者（单局 / 原地多选批量）
    @staticmethod
    def _match_brief_line(row):
        when = datetime.fromtimestamp(int(row.get("epoch") or 0)).strftime("%m-%d %H:%M") if row.get("epoch") else "-"
        race_i = int(row.get("race") if row.get("race") is not None else -1)
        race = tr(RACES[race_i]) if 0 <= race_i < len(RACES) else tr("其他")
        diff = int(row.get("difficulty") or 0)
        word, _color = outcome(row)
        players = int(row.get("players") or len(row.get("list") or []) or 1)
        sec = int(row.get("seconds") or 0)
        dur = time_text(sec) if sec > 0 else ""
        parts = [when, f"N{diff}" if diff > 0 else "", race, tr(word), T("{0} 人", players), dur]
        return " · ".join(p for p in parts if p)

    def _on_row_toggle(self, ident, uploadable, uploaded=False):
        if not self._select_mode:
            return
        if self._select_mode == "delete":
            if ident in self._selected_idents:
                self._selected_idents.discard(ident)
            else:
                self._selected_idents.add(ident)
            self._sync_selection_ui()
            return
        if not uploadable:
            self.app.say(tr("这局没有可上传的回放录像文件。"), "warn")
            return
        if uploaded or str(ident) in self._uploaded_map or replay_uploader.is_uploaded(ident):
            self._selected_idents.discard(ident)
            self.app.say(tr("这局战绩已经上传过了，不能重复上传。"), "info")
            self._sync_selection_ui()
            return
        if ident in self._selected_idents:
            self._selected_idents.discard(ident)
        else:
            self._selected_idents.add(ident)
        self._sync_selection_ui()

    def _toggle_select_all_shown(self):
        if not self._select_mode:
            return
        if self._select_mode == "delete":
            selectable_ids = [r.ident for r in self._result_rows]
            if not selectable_ids:
                return
            if all(i in self._selected_idents for i in selectable_ids):
                for i in selectable_ids:
                    self._selected_idents.discard(i)
            else:
                self._selected_idents.update(selectable_ids)
            self._sync_selection_ui()
            return
        selectable_ids = [r.ident for r in self._result_rows if r.uploadable and not r.uploaded]
        if not selectable_ids:
            if any(r.uploadable and r.uploaded for r in self._result_rows):
                self.app.say(tr("当前列表中的回放都已上传过。"), "info")
            return
        if all(i in self._selected_idents for i in selectable_ids):
            for i in selectable_ids:
                self._selected_idents.discard(i)
        else:
            self._selected_idents.update(selectable_ids)
        self._sync_selection_ui()

    def _select_unuploaded_shown(self):
        if self._select_mode != "upload":
            return
        uploadable_rows = [r for r in self._result_rows if r.uploadable]
        new_ids = [r.ident for r in uploadable_rows if not r.uploaded]
        if not new_ids:
            self.app.say(tr("当前列表中的回放都已上传过。"), "info")
            return
        for r in uploadable_rows:
            if r.uploaded:
                self._selected_idents.discard(r.ident)
            else:
                self._selected_idents.add(r.ident)
        self._sync_selection_ui()

    def _select_shared_shown(self):
        if self._select_mode != "delete":
            return
        shared_ids = [r.ident for r in self._result_rows if r.shared]
        if not shared_ids:
            self.app.say(tr("当前列表里没有他人分享的战绩。"), "info")
            return
        if all(i in self._selected_idents for i in shared_ids):
            for i in shared_ids:
                self._selected_idents.discard(i)
        else:
            self._selected_idents.update(shared_ids)
        self._sync_selection_ui()

    def _clear_upload_selection(self):
        if not self._select_mode:
            return
        self._selected_idents.clear()
        self._sync_selection_ui()

    def _exit_select_mode(self):
        if not self._select_mode:
            return
        self._select_mode = None
        self._selected_idents.clear()
        self.refresh()

    _exit_upload_select = _exit_select_mode

    def _open_batch_delete(self):
        if self._batch_uploading:
            self.app.say(tr("正在上传中，请稍候…"), "info")
            return
        if self.opened is not None:
            self.close_detail()
        if self._select_mode:
            return
        if not self.rows:
            self.app.say(tr("当前没有可删除的战绩。"), "info")
            return
        f = self.filter.get()
        if not any(in_filter(r, f) for r in self.rows.values()):
            self.filter.set(-1)
        self._select_mode = "delete"
        self._selected_idents.clear()
        self.refresh()

    def _confirm_selected_delete(self):
        if self._batch_uploading:
            self.app.say(tr("正在上传中，请稍候…"), "info")
            return
        chosen = []
        for ident in list(self._selected_idents):
            row = self.rows.get(ident)
            if row is None:
                continue
            rec, ok_file, raw_bytes = self._rec_file_info(row)
            chosen.append((ident, row, rec, ok_file, raw_bytes))
        if not chosen:
            self.app.say(tr("请先勾选至少一条要删除的战绩。"), "warn")
            self._sync_selection_ui()
            return

        n_total = len(chosen)
        n_rec = sum(1 for _id, _r, _rec, ok_file, _sz in chosen if ok_file)
        if n_rec > 0:
            rec_mb = max(0.1, sum(sz for _id, _r, _rec, ok_file, sz in chosen if ok_file) / (1024 * 1024))
            choice = ui.choose(
                self.app,
                T(
                    "确定删除选中的 {0} 条战绩吗？\n\n其中 {1} 条带有回放录像（共约 {2:.1f} MB），点「确定删除（含回放）」将同时删除这些战绩和对应的回放录像，删除后不会再恢复。",
                    n_total,
                    n_rec,
                    rec_mb,
                ),
                tr("确定删除（含回放）"),
                tr("只删战绩，留着录像"),
                cancel=tr("取消"),
                kind="warn",
            )
            if choice is None:
                return
            delete_rec = (choice == "first")
        else:
            if not self.app.ask(T("确定删除选中的 {0} 条战绩吗？（这些对局没有本地回放录像，删除后不会再恢复）", n_total)):
                return
            delete_rec = False

        try:
            removed_matches, removed_recs, removed_rec_names, rec_errors = delete_results_batch(
                [(ident, row, rec) for ident, row, rec, _ok, _sz in chosen],
                delete_rec=delete_rec,
            )
        except OSError as e:
            self.app.say(T("没删掉：{0}", e), "err")
            return

        if removed_recs > 0:
            self.rec_index.clear_cache()
            self.recs = [r for r in self.recs if r.filename not in removed_rec_names]
        deleted_ids = {ident for ident, _row, _rec, _ok, _sz in chosen}
        for ident in deleted_ids:
            self.rows.pop(ident, None)
        if self.opened_ident in deleted_ids:
            self.close_detail()
        self._select_mode = None
        self._selected_idents.clear()
        self.refresh()

        if rec_errors:
            self.app.say(
                T("已删除 {0} 条战绩（{1} 个回放录像删除失败：{2}）。", removed_matches, len(rec_errors), rec_errors[0]),
                "warn",
            )
        elif removed_recs > 0:
            self.app.say(T("已删除 {0} 条战绩和 {1} 个回放录像。", removed_matches, removed_recs), "ok")
        else:
            self.app.say(T("已删除 {0} 条战绩。", removed_matches), "ok")

    def _open_batch_upload(self):
        if self._batch_uploading:
            self.app.say(tr("正在上传中，请稍候…"), "info")
            return
        if self.opened is not None:
            self.close_detail()
        if self._select_mode:
            return

        f = self.filter.get()
        umap = replay_uploader.load_uploaded_map()
        cur_has = any(self._rec_file_info(r)[1] and str(k) not in umap for k, r in self.rows.items() if in_filter(r, f))
        if not cur_has:
            any_rec = any(self._rec_file_info(r)[1] for r in self.rows.values())
            if not any_rec:
                self.app.say(tr("当前列表里没有带回放录像的战绩可上传。"), "warn")
                return
            any_unup = any(self._rec_file_info(r)[1] and str(k) not in umap for k, r in self.rows.items())
            if not any_unup:
                self.app.say(tr("当前所有带录像的战绩都已上传过，无需重复上传。"), "info")
                return
            self.filter.set(-1)

        self._select_mode = "upload"
        self._selected_idents.clear()
        self.refresh()

    def _confirm_selected_upload(self):
        if self._batch_uploading:
            self.app.say(tr("正在上传中，请稍候…"), "info")
            return
        umap = replay_uploader.load_uploaded_map()
        self._uploaded_map = umap
        chosen = []
        for ident in list(self._selected_idents):
            if str(ident) in umap:
                continue
            row = self.rows.get(ident)
            if row is None:
                continue
            rec, ok_file, raw_bytes = self._rec_file_info(row)
            if ok_file:
                chosen.append((ident, row, rec, self._match_brief_line(row), raw_bytes, False))
        chosen.sort(key=lambda it: int(it[1].get("epoch") or 0), reverse=True)
        if not chosen:
            self.app.say(tr("请先勾选至少一局未上传且带录像的战绩。"), "warn")
            self._sync_selection_ui()
            return
        dlg = _UploadNoteDialog(self.app, chosen)
        if dlg.exec() != QDialog.DialogCode.Accepted:
            return
        note = dlg.note_var.get().strip()
        self._select_mode = None
        self._selected_idents.clear()
        self.refresh()
        self._start_upload_queue(chosen, note)

    def _upload_opened(self):
        if self.opened is None:
            return
        if self._batch_uploading:
            self.app.say(tr("正在上传中，请稍候…"), "info")
            return
        ident = self.opened_ident
        if replay_uploader.is_uploaded(ident):
            self._update_replay_bar(keep_feedback=True)
            self.app.say(tr("这局战绩已经上传过了，不能重复上传。"), "info")
            return
        row = self.opened
        rec, ok_file, raw_bytes = self._rec_file_info(row)
        if not ok_file:
            self.app.say(tr("这局没有可上传的回放录像文件。"), "warn")
            return
        item = (ident, row, rec, self._match_brief_line(row), raw_bytes, False)
        dlg = _UploadNoteDialog(self.app, [item])
        if dlg.exec() != QDialog.DialogCode.Accepted:
            return
        note = dlg.note_var.get().strip()
        self._start_upload_queue([item], note)

    def _cancel_upload_queue(self):
        if not self._batch_uploading:
            return
        self._upload_cancel_flag = True
        self.btn_cancel_queue.set_enabled(False)
        self.progress_lbl.config(text=tr("正在等待当前这一局完成后停止…"), fg=ui.WARN)

    def _start_upload_queue(self, items, note):
        if self._batch_uploading or not items:
            return
        self._batch_uploading = True
        self._upload_cancel_flag = False
        total = len(items)
        ver = str(getattr(self.app, "version", "") or "")

        self.btn_cancel_queue.setVisible(total > 1)
        self.btn_cancel_queue.set_enabled(True)
        self.btn_cancel_queue.set_text("取消剩余")
        init_msg = tr("正在压缩打包…") if total > 1 else tr("正在压缩并上传回放给作者…")
        self.progress_lbl.config(
            text=T("正在上传回放 [{0}/{1}]：{2}", 1, total, init_msg) if total > 1 else init_msg,
            fg=ui.INK,
        )
        self._sync_list_bars()
        if self.opened is not None:
            self._update_replay_bar(keep_feedback=True)
        self.app.say(tr("正在压缩并上传回放给作者…"), "info")

        def _emit(ev):
            self._upload_bridge.call.emit(lambda e=ev: self._on_upload_event(e))

        def worker():
            ok_cnt = 0
            dup_cnt = 0
            sent_bytes = 0
            fail_list = []
            for idx, (ident, row, rec, _brief, _raw, _was_up) in enumerate(items, start=1):
                if self._upload_cancel_flag:
                    break
                _emit(("progress", idx, total, tr("正在压缩打包…")))
                try:
                    def _on_stage(st, i=idx):
                        if st == "uploading":
                            _emit(("progress", i, total, tr("正在上传…")))

                    def _on_prog(sent, tot, i=idx):
                        pct = int(sent * 100 / max(1, tot))
                        _emit(("progress", i, total, T("正在上传 {0}%…", pct)))

                    res = replay_uploader.upload_match_replay(
                        ident,
                        row,
                        rec,
                        note=note,
                        hellbox_version=ver,
                        on_stage=_on_stage,
                        on_progress=_on_prog,
                    )
                    sent_bytes += int(res.get("file_size") or 0)
                    if res.get("duplicate"):
                        dup_cnt += 1
                    else:
                        ok_cnt += 1
                    _emit(("item_done", ident, res))
                except Exception as exc:  # noqa: BLE001
                    fail_list.append(str(exc) if total == 1 else f"#{idx}: {exc}")
            _emit(("done", total, ok_cnt, dup_cnt, sent_bytes, fail_list, self._upload_cancel_flag))

        threading.Thread(target=worker, daemon=True).start()

    def _on_upload_event(self, ev):
        kind = ev[0]
        if kind == "progress":
            _, idx, total, msg = ev
            if not self._upload_cancel_flag:
                shown_txt = T("正在上传回放 [{0}/{1}]：{2}", idx, total, msg) if total > 1 else msg
                self.progress_lbl.config(text=shown_txt, fg=ui.INK)
        elif kind == "item_done":
            _, done_ident, res = ev
            self._uploaded_map[str(done_ident)] = res
            for r in self._result_rows:
                if r.ident == done_ident:
                    r.set_uploaded(True)
                    break
            if self.opened_ident == done_ident:
                self._update_replay_bar(keep_feedback=True)
        elif kind == "done":
            _, total, ok_cnt, dup_cnt, sent_bytes, fail_list, cancelled = ev
            self._batch_uploading = False
            self._upload_cancel_flag = False
            self._sync_list_bars()
            if self.opened is not None:
                self._update_replay_bar(keep_feedback=True)

            mb = sent_bytes / (1024 * 1024)
            if total == 1:
                if fail_list:
                    self.app.say(T("上传失败：{0}", fail_list[0]), "err")
                elif dup_cnt:
                    self.app.say(tr("这局回放之前已上传过（服务端已保留记录），感谢分享！"), "ok")
                else:
                    self.app.say(T("上传成功（{0:.1f} MB）！感谢为 AI 潜兵贡献对局回放。", mb), "ok")
                return

            parts = []
            if ok_cnt:
                parts.append(T("新上传 {0} 局（{1:.1f} MB）", ok_cnt, mb))
            if dup_cnt:
                parts.append(T("服务端已有 {0} 局", dup_cnt))
            if fail_list:
                parts.append(T("失败 {0} 局（{1}）", len(fail_list), fail_list[0]))
            if cancelled:
                parts.append(tr("已取消剩余队列"))
            if not parts:
                self.app.say(tr("未上传任何回放。"), "info")
                return
            summary = T("完成：{0}", tr("，").join(parts))
            lvl = "err" if (fail_list and not ok_cnt and not dup_cnt) else ("warn" if (fail_list or cancelled) else "ok")
            self.app.say(summary, lvl)

    def _import_files(self):
        paths, _flt = QFileDialog.getOpenFileNames(
            self.view,
            tr("选择别人发来的战绩包或回放录像"),
            str(Path.home() / "Desktop") if (Path.home() / "Desktop").is_dir() else str(Path.home()),
            tr("HellBox 战绩与录像 (*.hbmatch *.zip *.nrec);;全部文件 (*.*)"),
        )
        if not paths:
            return
        self.app.say(tr("正在导入…"), "info")

        def work():
            imported = []
            errors = []
            for p in paths:
                try:
                    imported.append(import_match_file(p))
                except Exception as e:  # noqa: BLE001
                    errors.append(f"{Path(p).name}: {e}")
            self.rec_index.clear_cache()
            recs = self.rec_index.scan()
            rows = add_lost(read(), recs)
            return imported, errors, rows, recs

        def done(ok, res):
            if not ok:
                self.app.say(T("导入失败：{0}", res), "err")
                return
            imported, errors, rows, recs = res
            self.rows, self.recs = rows, recs
            self.refresh()
            if imported:
                n_rec = sum(1 for _id, _r, hr in imported if hr)
                if len(imported) == 1:
                    ident, row, hr = imported[0]
                    msg = tr("已导入战绩和回放录像，点击「回放」即可观看。") if hr else tr("已导入战绩卡片（不含录像）。")
                    self.app.say(msg, "ok")
                    self.open_detail(ident, self.rows.get(ident, row))
                else:
                    self.app.say(T("已导入 {0} 条战绩（其中 {1} 条带回放录像）。", len(imported), n_rec), "ok")
            if errors:
                self.app.warn(T("有 {0} 个文件导入失败：\n", len(errors)) + "\n".join(errors))

        self.app.bg(work, done)

    # ------------------------------------------------------------ 回放
    def _replay_capacity_state(self, *, refresh_status=False):
        try:
            eight_on = build.get_eight_players()
        except OSError:
            eight_on = False
        script = self.app.state.get("script")
        if refresh_status and script is None:
            try:
                script = build.status()
            except Exception:
                script = "unknown"
        try:
            out_stale = False
            if script == "on":
                if not os.path.exists(build.OUT) or not os.path.exists(build.OUT_PATCH):
                    out_stale = True
                elif not build.eight_capable_now():
                    out_stale = True
        except OSError:
            out_stale = False
        running = bool(self.app.state.get("running"))
        return eight_on, script, out_stale, running

    def _replay_capacity_check(self, rec, row, *, refresh_status=False):
        eight_on, script, out_stale, running = self._replay_capacity_state(refresh_status=refresh_status)
        return netrec_index.check_replay_capacity(
            rec,
            row,
            eight_on=eight_on,
            script_status=script,
            out_stale=out_stale,
            game_running=running,
        )

    def _update_replay_bar(self, keep_feedback=False):
        prev_rec = self.opened_rec
        rec = rec_for(self.opened, self.recs) if self.opened else None
        self.opened_rec = rec
        is_up = bool(self.opened_ident and replay_uploader.is_uploaded(self.opened_ident))
        if hasattr(self, "uploaded_tag"):
            self.uploaded_tag.setVisible(is_up)
        if rec is None:
            self.btn_replay.set_enabled(False)
            self.btn_upload.set_enabled(False)
            self.btn_upload.set_text("已上传" if is_up else "上传给作者")
            note = tr("这局没有录像") if netrec_index.is_recording_enabled() else tr("这局没有录像（录制没开，在「录制」页打开）")
            self.replay_note.config(text=note, fg=ui.MUTED)
        else:
            self.btn_replay.set_enabled(True)
            if self._batch_uploading:
                self.btn_upload.set_enabled(False)
                self.btn_upload.set_text("正在上传…")
            elif is_up:
                self.btn_upload.set_enabled(False)
                self.btn_upload.set_text("已上传")
            else:
                self.btn_upload.set_enabled(True)
                self.btn_upload.set_text("上传给作者")
            ok_cap, _dlg_msg, short_hint = self._replay_capacity_check(rec, self.opened)
            if not ok_cap:
                self.replay_note.config(text=short_hint, fg=ui.BAD)
            elif not (keep_feedback and self.replay_triggered):
                self.replay_note.config(text="", fg=ui.MUTED)
        if keep_feedback and rec != prev_rec and self._opened_players:
            self._start_rec_loadout_load(rec)
            self._refresh_player_loadout_views()

    def _start_replay(self):
        rec = self.opened_rec
        if rec is None:
            return
        if not rec.path.is_file():
            self.recs = self.rec_index.scan()
            self._update_replay_bar()
            self.app.say(tr("找不到这局的录像文件"), "err")
            return
        eight_on, script, out_stale, running = self._replay_capacity_state(refresh_status=True)
        ok_cap, dlg_msg, short_hint = netrec_index.check_replay_capacity(
            rec,
            self.opened,
            eight_on=eight_on,
            script_status=script,
            out_stale=out_stale,
            game_running=running,
        )
        enabled_eight_now = False
        if not ok_cap:
            if netrec_index.can_hot_enable_eight(
                rec,
                self.opened,
                eight_on=eight_on,
                script_status=script,
                out_stale=out_stale,
            ):
                if self.app.busy:
                    self.app.say(self.app._busy_hint(), "warn")
                    return
                if not ui.message(self.app, dlg_msg, "ask", ok="确定", cancel="取消"):
                    self.replay_note.config(text=short_hint, fg=ui.BAD)
                    return
                try:
                    build.set_eight_players(True)
                    build.write_live_options()
                    from pages import room_desc
                    room_desc.refresh()
                except OSError as e:
                    self.app.say(T("没有完成：{0}", e), "err")
                    return
                multi = next((p for p in getattr(self.app, "pages", ()) if p.key == "multi"), None)
                if multi is not None:
                    multi.sync()
                enabled_eight_now = True
            else:
                self.replay_note.config(text=short_hint, fg=ui.BAD)
                self.app.warn(dlg_msg)
                return
        try:
            netrec_index.write_netplay_trigger(rec.path)
        except OSError as e:
            self.app.say(T("没有完成：{0}", e), "err")
            return
        if netrec_index.is_game_running():
            msg = tr("已开启「13 人房间」，回到飞船后会自动开始回放") if enabled_eight_now else tr("回到飞船后会自动开始回放")
            self.replay_triggered = True
            self.replay_note.config(text=msg, fg=ui.GOOD)
            self.app.say(msg, "ok")
        else:
            try:
                netrec_index.launch_game()
            except OSError as e:
                err = T("打不开 Steam：{0}", e)
                self.replay_note.config(text=err, fg=ui.BAD)
                self.app.say(err, "err")
                return
            msg = tr("已开启「13 人房间」，游戏启动后到飞船会自动开始回放") if enabled_eight_now else tr("游戏启动后到飞船会自动开始回放")
            self.replay_triggered = True
            self.replay_note.config(text=msg, fg=ui.GOOD)
            self.app.say(msg, "ok")

    # ------------------------------------------------------------ 悬停小窗与就地展开
    def _cancel_hover(self):
        self._hover_idx = None
        self._hover_pos = None
        if getattr(self, "_hover_timer", None) is not None:
            self._hover_timer.stop()
        if getattr(self, "_popup", None) is not None:
            self._popup.hide()

    def _on_player_enter(self, idx, global_pos):
        self._cancel_hover()
        if idx == self._expanded_idx:
            return
        self._hover_idx = idx
        self._hover_pos = global_pos
        self._hover_timer.start(1000)

    def _on_player_move(self, idx, global_pos):
        if idx == self._hover_idx:
            self._hover_pos = global_pos

    def _on_player_leave(self, idx):
        if idx == self._hover_idx:
            self._cancel_hover()

    def _show_hover_popup(self):
        idx = self._hover_idx
        if idx is None or idx == self._expanded_idx or not (0 <= idx < len(self._opened_players)):
            return
        if not self.card_row.isVisible():
            return
        pl = self._opened_players[idx]
        lo = self._resolved_loadouts[idx] if idx < len(self._resolved_loadouts) else None
        loading = self._rec_loading and not loadout_data.has_loadout_content(lo)
        self._popup.set_content(pl, lo, loading=loading, has_rec=self.opened_rec is not None)
        pos = self._hover_pos if self._hover_pos is not None else QCursor.pos()
        self._popup.show_near(pos)

    def _on_player_click(self, idx):
        self._cancel_hover()
        if not (0 <= idx < len(self._opened_players)):
            return
        if self._expanded_idx == idx:
            self._collapse_detail_panel()
            return
        self._collapse_detail_panel()
        self._expanded_idx = idx
        pl = self._opened_players[idx]
        lo = self._resolved_loadouts[idx] if idx < len(self._resolved_loadouts) else None
        loading = self._rec_loading and not loadout_data.has_loadout_content(lo)
        panel = PlayerDetailPanel(pl, lo, loading=loading, has_rec=self.opened_rec is not None)
        self._detail_panel = panel
        row_widget = self._player_rows[idx]
        layout_pos = self.players_lay.indexOf(row_widget)
        self.players_lay.insertWidget(layout_pos + 1 if layout_pos >= 0 else self.players_lay.count(), panel)
        self._sync_player_rows_state()

    def _collapse_detail_panel(self):
        if self._detail_panel is not None:
            self.players_lay.removeWidget(self._detail_panel)
            self._detail_panel.hide()
            self._detail_panel.setParent(None)
            self._detail_panel.deleteLater()
            self._detail_panel = None
        self._expanded_idx = None
        self._sync_player_rows_state()

    def _sync_player_rows_state(self):
        for i, prow in enumerate(self._player_rows):
            prow.set_expanded(i == self._expanded_idx)

    def _refresh_player_loadout_views(self):
        self._resolved_loadouts = loadout_data.match_players_to_rec(self._opened_players, self._rec_loadout)
        if self._detail_panel is not None and self._expanded_idx is not None and self._expanded_idx < len(self._opened_players):
            idx = self._expanded_idx
            pl = self._opened_players[idx]
            lo = self._resolved_loadouts[idx]
            loading = self._rec_loading and not loadout_data.has_loadout_content(lo)
            self._detail_panel.update_content(pl, lo, loading=loading, has_rec=self.opened_rec is not None)
        if self._popup.isVisible() and self._hover_idx is not None and self._hover_idx < len(self._opened_players):
            self._show_hover_popup()

    def _start_rec_loadout_load(self, rec):
        self._rec_load_token += 1
        token = self._rec_load_token
        self._rec_loadout = None
        self._rec_loading = False
        if rec is None or not rec.path.is_file():
            self._resolved_loadouts = [pl.get("loadout") for pl in self._opened_players]
            return
        cached = loadout_data.get_cached_nrec_loadout(rec.path)
        if cached is not None:
            self._rec_loadout = cached
            self._resolved_loadouts = loadout_data.match_players_to_rec(self._opened_players, cached)
            return
        self._resolved_loadouts = [pl.get("loadout") for pl in self._opened_players]
        self._rec_loading = True
        rec_path = rec.path
        self.app.bg(
            lambda: loadout_data.extract_nrec_loadout(rec_path),
            lambda ok, data, tk=token: self._got_rec_loadout(tk, ok, data),
        )

    def _got_rec_loadout(self, token, ok, data):
        if token != self._rec_load_token or self.opened is None:
            return
        self._rec_loading = False
        self._rec_loadout = data if ok and isinstance(data, dict) else None
        self._refresh_player_loadout_views()

    # ------------------------------------------------------------ 战绩卡片
    def open_detail(self, ident, row):
        if self.opened is None:
            self._list_scroll_pos = self.view.verticalScrollBar().value()
        self._cancel_hover()
        self._detail_panel = None
        self._expanded_idx = None
        self.opened_ident = ident
        self.opened = row
        self.replay_triggered = False
        self._update_replay_bar(keep_feedback=False)
        race = RACES[row["race"]] if 0 <= row["race"] < len(RACES) else "其他"
        word, color = outcome(row)
        self.head.config(text=T('{0} · 难度 {1} · {2}', race, row['difficulty'], word), fg=color)
        when = datetime.fromtimestamp(row["epoch"]).strftime("%Y-%m-%d %H:%M")
        kind = tr(KIND_NAMES.get(mission_kind(row), "其他"))
        if is_custom(row):
            kind = T("{0}（自定义）", kind)
        sub_text = T('{0}  ·  {1}  ·  地图 {2}  ·  {3} 人', when, kind, row['seed'], row['players'])
        shared_flag = is_shared(row, ident)
        if hasattr(self, "shared_tag"):
            self.shared_tag.setVisible(shared_flag)
        if shared_flag:
            sub_text += "  ·  " + tr("来自他人分享")
        self.sub.config(text=sub_text)
        mods = mods_text(row.get("mods"))
        mods_line = (tr("这局改了：") + tr("、").join(mods) if mods else
                     (tr("这局是旧版 MOD 记的，没记下改了什么。") if row["mode"] in (2, 3) else ""))
        self.mods.config(text=mods_line)
        self.mods.setVisible(bool(mods_line))
        ui.clear_layout(self.stats_lay)
        stars = "★" * row["stars"] + "☆" * (3 - row["stars"]) if row["stars"] else "—"
        lost = bool(row.get("lost") or row.get("rec_only"))
        has_partial = bool(row.get("partial_stats"))
        if row.get("rec_only"):
            fill = ui.SKY
        elif row.get("lost"):
            fill = ui.YELLOW
        else:
            fill = ui.MINT if row["won"] else ui.SALMON
        obj_val = "—" if (lost and not (has_partial and row.get("total", 0) > 0)) else f"{row['done']}/{row['total']}"
        kills_val = "—" if (lost and not has_partial) else str(sum(p["kills"] for p in row["list"]) or row["kills"])
        for title, value, f in (("结果", word, fill), ("星级", stars, ui.WHITE), ("用时", time_text(row["seconds"]), ui.WHITE),
                                ("目标", obj_val, ui.WHITE),
                                ("全队杀敌", kills_val, ui.WHITE)):
            self.stats_lay.addWidget(Stat(title, value, f, ui.f_zh(13, True) if title == "结果" else None), 1)
        ui.clear_layout(self.players_lay)
        players = row["list"] or [{"name": tr("我"), "kills": row["kills"], "deaths": row["deaths"],
                                   "teamkills": row["teamkills"], "shots": 0, "hits": 0,
                                   "samples": row["samples"], "extracted": row["extracted"], "me": 1}]
        self._opened_players = list(players)
        self._start_rec_loadout_load(self.opened_rec)
        self._player_rows = []
        for i, pl in enumerate(players):
            acc = f"{pl['hits'] / pl['shots']:.0%}" if pl["shots"] else "—"
            if pl.get("me"):
                disp_name = pl["name"] + tr("（我）")
            elif pl.get("sharer"):
                disp_name = pl["name"] + tr("（分享者）")
            else:
                disp_name = pl["name"]
            if pl.get("lost"):
                texts = [(disp_name, ui.INK)] + [("—", ui.MUTED)] * 6
            else:
                texts = [(disp_name, ui.INK), (str(pl["kills"]), ui.INK),
                         (str(pl["deaths"]), ui.BAD if pl["deaths"] else ui.INK),
                         (str(pl["teamkills"]), ui.BAD if pl["teamkills"] else ui.INK), (acc, ui.INK),
                         (str(pl["samples"]), ui.INK), (tr("是" if pl["extracted"] else "否"), ui.GOOD if pl["extracted"] else ui.MUTED)]
            prow = PlayerRow(
                texts, i % 2, bool(pl.get("me")), self.PCOLS,
                on_click=lambda idx=i: self._on_player_click(idx),
                on_enter=lambda pos, idx=i: self._on_player_enter(idx, pos),
                on_move=lambda pos, idx=i: self._on_player_move(idx, pos),
                on_leave=lambda idx=i: self._on_player_leave(idx),
            )
            self._player_rows.append(prow)
            self.players_lay.addWidget(prow)
        if row.get("rec_only"):
            note = tr("这是导入的他人回放录像：点击上方「回放」观看，点击玩家行可查看装备。")
        elif row.get("lost") and row.get("partial_stats"):
            note = tr("这局未正常结算，已从局内实时快照恢复本机（及房主视角下队友）的杀敌/死亡等统计；点击玩家行可查看装备。")
        elif row.get("lost") == "crash":
            note = tr("这局中途闪退，只留下了闪退前的录像：能回放、能看装备，杀敌这些数据没记下。")
        elif row.get("lost"):
            note = tr("这局没有正常结算（掉线、房间散了，或旧版 HellBox 漏记），只留下了录像：能回放、能看装备，杀敌这些数据没记下。")
        elif row["list"]:
            note = tr("点击玩家行展开详情，悬停 1 秒查看装备。")
        else:
            note = tr("这局是旧版 MOD 记的，只有你自己的数据（新版 MOD 会记下所有玩家）。")
        self.players_note.config(text=note)
        self.list_row.hide()
        self.card_row.show()
        self.view.yview_moveto(0)

    def close_detail(self):
        self._cancel_hover()
        self._rec_load_token += 1
        self._collapse_detail_panel()
        self.opened = None
        self.opened_ident = None
        self.opened_rec = None
        self.replay_triggered = False
        self._opened_players = []
        self._resolved_loadouts = []
        self._rec_loadout = None
        self._rec_loading = False
        self._player_rows = []
        self.card_row.hide()
        self.list_row.show()
        pos = int(getattr(self, "_list_scroll_pos", 0) or 0)

        def _restore_scroll():
            if self.opened is not None:
                return
            sb = self.view.verticalScrollBar()
            sb.setValue(min(max(0, pos), sb.maximum()))

        QTimer.singleShot(0, _restore_scroll)


class PlayerRow(ui.Clickable):
    def __init__(self, texts, stripe, me, cols, on_click=None, on_enter=None, on_move=None, on_leave=None):
        super().__init__()
        self.texts, self.stripe, self.me, self.cols = texts, stripe, me, cols
        self._on_click = on_click
        self._on_enter = on_enter
        self._on_move = on_move
        self._on_leave = on_leave
        self.expanded = False
        self.setMouseTracking(True)
        self.setFixedHeight(32)

    def set_expanded(self, on):
        on = bool(on)
        if on != self.expanded:
            self.expanded = on
            self.update()

    def enterEvent(self, e):
        super().enterEvent(e)
        if self._on_enter:
            self._on_enter(e.globalPosition().toPoint())

    def mouseMoveEvent(self, e):
        super().mouseMoveEvent(e)
        if self._on_move:
            self._on_move(e.globalPosition().toPoint())

    def leaveEvent(self, e):
        super().leaveEvent(e)
        if self._on_leave:
            self._on_leave()

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self.rect().contains(e.position().toPoint()):
            if self._on_click:
                self._on_click()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            if self.expanded:
                bg = ui.YELLOW if self.me else ui.MINT_HOVER
            elif self.hovered:
                bg = ui.YELLOW if self.me else ui.PLAIN_HOVER
            else:
                bg = ui.YELLOW_HOVER if self.me else (ui.INSET if self.stripe else ui.CARD)
            p.fillRect(self.rect(), ui.qc(bg))
            p.fillRect(0, self.height() - 1, self.width(), 1, ui.qc(ui.DOT))
            _paint_cols(p, self.rect(), self.texts, ui.f_zh(10, True), [w for _c, w in self.cols], right_pad=26, translate=False)
            tri = ui.qc(ui.INK if self.expanded else ui.MUTED)
            cx = self.width() - 15
            cy = self.height() // 2
            if self.expanded:
                for i in range(4):
                    w = 7 - 2 * i
                    p.fillRect(cx - w // 2, cy - 2 + i, w, 1, tri)
            else:
                for i in range(4):
                    h = 7 - 2 * i
                    p.fillRect(cx - 2 + i, cy - h // 2, 1, h, tri)
