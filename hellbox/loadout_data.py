"""
战绩页玩家装备名称对照、feed #L 格式编解码与 .nrec 录像高速装备提取（纯 Python，无 Qt 依赖）。

名称对照全部复用 HellBox 现有数据文件：
- ai/loadout_items.json（天赋、主武器、非静态战备）
- ai/weapon_fields.json（主武器、副武器、支援武器的 unit_path 短名 -> 中英文名）
- ai/strat_fields.json（全部战备含静态 4 项的中英文名与分类）
"""

from __future__ import annotations

import json
import os
import re
import struct
import threading
import time
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

try:
    import paths as _paths
    _ROOT = Path(_paths.ROOT)
except ImportError:
    _ROOT = Path(__file__).resolve().parent.parent

# ---------------------------------------------------------------- 游戏静态编号表
# 来源：lua/settings/loadout_settings.lua（LoadoutSettings.perks 1..15, LoadoutSettings.stratagems 1..55）
STATIC_STRAT_KEYS = (
    "stratagem_reinforce",
    "stratagem_hellbomb",
    "stratagem_metaldetector",
    "stratagem_emergency_beacon",
)
STATIC_STRAT_IDS = frozenset({1, 2, 3, 4})

# 来源：lua/generated/unit_paths.lua（装备、手雷、武器、背包、信标 1-based 整数编号）
UNIT_PATH_BY_ID: dict[int, str] = {
    63: "equipment_drone_defensive_01",
    64: "equipment_drone_defensive_backpack_01",
    66: "equipment_drone_heal_01",
    67: "equipment_drone_heal_backpack_01",
    69: "equipment_grenade_01",
    70: "equipment_grenade_incendiary",
    71: "equipment_grenade_smoke",
    72: "equipment_grenade_stun",
    78: "equipment_jumppack_01",
    80: "equipment_projected_shield_backpack_01",
    82: "equipment_satchelcharge_01",
    83: "equipment_satchelcharge_02",
    84: "equipment_shield",
    85: "equipment_shield_generator_pack_01",
    89: "wep_20mm_cannon",
    91: "wep_ammo_backpack_01",
    93: "wep_arcrifle_01",
    94: "wep_arcshotgun_01",
    95: "wep_assaultrifle_01",
    96: "wep_assaultrifle_02",
    97: "wep_assaultrifle_03",
    98: "wep_bolt_action_01",
    99: "wep_canisterrifle_01",
    100: "wep_chemthrower_01",
    102: "wep_flamepistol_01",
    103: "wep_flamethrower_01",
    105: "wep_grenadelauncher_01",
    107: "wep_lasercannon_01",
    109: "wep_laserrifle_01",
    110: "wep_laserrifle_02",
    111: "wep_lasershotgun_01",
    112: "wep_lasersmg_01",
    113: "wep_law_01",
    115: "wep_machinegun_light",
    116: "wep_marksmanrifle_01",
    117: "wep_metaldetector_01",
    119: "wep_mg_01",
    120: "wep_mg_02",
    123: "wep_missile_launcher_01",
    125: "wep_missile_launcher_backpack_01",
    127: "wep_mortar_01",
    129: "wep_nailgun_01",
    130: "wep_pistol_01",
    131: "wep_plasma_01",
    132: "wep_plasmapistol_01",
    133: "wep_railgun_01",
    134: "wep_repairtool_01",
    136: "wep_revolver_01",
    137: "wep_rpg_01",
    138: "wep_rpg_backpack_01",
    141: "wep_saber_01",
    142: "wep_satchelcharge_01",
    144: "wep_shotgun_01",
    145: "wep_shotgun_02",
    146: "wep_shotgun_03",
    147: "wep_submachinegun_01",
    148: "wep_submachinegun_02",
    149: "wep_submachinegun_03",
    157: "flare_01",
    303: "tutorial_wep_assaultrifle_01",
}

PERK_GRENADE_CODE: dict[int, str] = {
    5: "grenade_incendiary",
    6: "grenade_stun",
    7: "grenade_smoke",
}

BACKPACK_TO_STRAT_KEY: dict[str, str] = {
    "equipment_shield_generator_pack_01": "stratagem_shield_generator_pack",
    "equipment_projected_shield_backpack_01": "stratagem_projected_shield",
    "equipment_jumppack_01": "stratagem_jumppack",
    "wep_ammo_backpack_01": "stratagem_ammo_backpack",
    "equipment_drone_defensive_backpack_01": "stratagem_drone_defensive_backpack",
    "equipment_drone_heal_backpack_01": "stratagem_drone_heal_backpack",
}

_BACKPACK_EXTRA: dict[str, tuple[str, str]] = {
    "wep_rpg_backpack_01": ("RL112 弹药包", "RL-112 Support Pack"),
    "wep_missile_launcher_backpack_01": ("MLS4X 弹药包", "MLS-4X Support Pack"),
}

_CATALOG_LOCK = threading.Lock()
_CATALOG: dict[str, Any] | None = None


def _is_en(en: bool | None = None) -> bool:
    if en is not None:
        return bool(en)
    try:
        from i18n import is_en
        return bool(is_en())
    except ImportError:
        return False


def _clean_display(text: str) -> str:
    return text.replace("\xa0", " ").strip()


def _load_json(path: Path) -> dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def load_catalog() -> dict[str, Any]:
    """懒加载并缓存装备名称对照表（来自 ai/*.json）。"""
    global _CATALOG
    if _CATALOG is not None:
        return _CATALOG
    with _CATALOG_LOCK:
        if _CATALOG is not None:
            return _CATALOG
        ai_dir = _ROOT / "ai"
        lo = _load_json(ai_dir / "loadout_items.json")
        wf = _load_json(ai_dir / "weapon_fields.json")
        import private_overlay
        sf = _load_json(Path(private_overlay.path("ai/strat_fields.json")))

        # 1. Perks: 1..15（顺序严格与 LoadoutSettings.perks 一致）
        perk_id_to_key: dict[int, str] = {}
        perk_names: dict[str, tuple[str, str]] = {}
        for idx, item in enumerate(lo.get("perk") or [], 1):
            if len(item) >= 3:
                key, zh, en = item[0], _clean_display(item[1]), _clean_display(item[2])
                perk_id_to_key[idx] = key
                perk_names[key] = (zh, en)

        # 2. Stratagems: 1..4 静态 + 5..55 玩家战备（顺序严格与 LoadoutSettings.stratagems 一致）
        sf_strats = sf.get("strats") or {}
        strat_id_to_key: dict[int, str] = {}
        strat_names: dict[str, tuple[str, str]] = {}
        strat_cats: dict[str, str] = {}
        for idx, key in enumerate(STATIC_STRAT_KEYS, 1):
            strat_id_to_key[idx] = key
            info = sf_strats.get(key) or {}
            strat_names[key] = (
                _clean_display(info.get("zh") or key),
                _clean_display(info.get("en") or key),
            )
            strat_cats[key] = info.get("cat") or "yellow"
        for offset, item in enumerate(lo.get("strat") or [], 5):
            if len(item) >= 3:
                key, zh, en = item[0], _clean_display(item[1]), _clean_display(item[2])
                strat_id_to_key[offset] = key
                strat_names[key] = (zh, en)
                info = sf_strats.get(key) or {}
                strat_cats[key] = info.get("cat") or "blue"
        # 兜底补齐 strat_fields 里其余战备
        for key, info in sf_strats.items():
            if key not in strat_names:
                strat_names[key] = (
                    _clean_display(info.get("zh") or key),
                    _clean_display(info.get("en") or key),
                )
            strat_cats.setdefault(key, info.get("cat") or "blue")

        # 3. Weapons: unit short name (e.g. wep_shotgun_01) & loadout key -> (zh, en)
        weapon_names: dict[str, tuple[str, str]] = {}
        weapon_groups: dict[str, str] = {}
        for short, info in (wf.get("weapons") or {}).items():
            zh = _clean_display(info.get("zh") or short)
            en = _clean_display(info.get("en") or zh)
            weapon_names[short] = (zh, en)
            weapon_groups[short] = info.get("group") or ""
            key = info.get("key")
            if key and key not in weapon_names:
                weapon_names[key] = (zh, en)
                weapon_groups[key] = info.get("group") or ""
        for item in lo.get("primary") or []:
            if len(item) >= 3:
                key, zh, en = item[0], _clean_display(item[1]), _clean_display(item[2])
                weapon_names.setdefault(key, (zh, en))
        # 特殊武器兜底（不在 weapon_fields.json 里的试炼场军刀、金属探测器、教学枪）
        weapon_names.setdefault("wep_saber_01", ("军刀", "Saber"))
        weapon_names.setdefault("weapon_saber", ("军刀", "Saber"))
        md = strat_names.get("stratagem_metaldetector", ("金属探测器", "Metal Detector"))
        weapon_names.setdefault("wep_metaldetector_01", md)
        ar19 = weapon_names.get("wep_assaultrifle_01", ("AR19“解放者”", "AR-19 'Liberator'"))
        weapon_names.setdefault("tutorial_wep_assaultrifle_01", ar19)

        # 4. Grenades（复用 perk 名字 + 标准破片手雷）
        grenade_names: dict[str, tuple[str, str]] = {
            "grenade_01": ("破片手雷", "Frag Grenades"),
            "grenade_incendiary": perk_names.get("perk_grenade_incendiary", ("燃烧弹", "Incendiary Grenades")),
            "grenade_stun": perk_names.get("perk_grenade_stun", ("晕眩弹", "Stun Grenades")),
            "grenade_smoke": perk_names.get("perk_grenade_smoke", ("烟雾弹", "Smoke Grenades")),
        }

        # 5. Armor（玩法相关：仅重甲与全地形靴，复用 perk 名字）
        armor_names: dict[str, tuple[str, str]] = {
            "H": perk_names.get("perk_heavy_armor", ("重型护甲", "Heavy Armor")),
            "B": perk_names.get("perk_all_terrain_boots", ("全地形军靴", "All Terrain Boots")),
        }

        _CATALOG = {
            "perk_id_to_key": perk_id_to_key,
            "perk_names": perk_names,
            "strat_id_to_key": strat_id_to_key,
            "strat_names": strat_names,
            "strat_cats": strat_cats,
            "weapon_names": weapon_names,
            "weapon_groups": weapon_groups,
            "grenade_names": grenade_names,
            "armor_names": armor_names,
        }
        return _CATALOG


def short_weapon_code(path: str | None) -> str | None:
    if not path:
        return None
    s = str(path).strip()
    if s.startswith("equipment/"):
        s = s[len("equipment/"):]
    return s or None


def short_grenade_code(path: str | None) -> str | None:
    if not path:
        return None
    s = str(path).strip()
    if s.startswith("equipment/"):
        s = s[len("equipment/"):]
    if s.startswith("equipment_"):
        s = s[len("equipment_"):]
    return s or None


def weapon_name(code: str | None, en: bool | None = None) -> str:
    if not code:
        return ""
    c = short_weapon_code(code) or ""
    cat = load_catalog()
    pair = cat["weapon_names"].get(c)
    if pair:
        return pair[1] if _is_en(en) else pair[0]
    return c


def grenade_name(code: str | None, en: bool | None = None) -> str:
    if not code:
        return ""
    c = short_grenade_code(code) or ""
    cat = load_catalog()
    pair = cat["grenade_names"].get(c)
    if pair:
        return pair[1] if _is_en(en) else pair[0]
    return c


def perk_name(perk: int | str | None, en: bool | None = None) -> str:
    if not perk:
        return ""
    cat = load_catalog()
    if isinstance(perk, int):
        key = cat["perk_id_to_key"].get(perk)
        if not key:
            return f"#{perk}"
    else:
        key = str(perk)
    pair = cat["perk_names"].get(key)
    if pair:
        return pair[1] if _is_en(en) else pair[0]
    return key


def strat_name(strat: int | str | None, en: bool | None = None) -> str:
    if not strat:
        return ""
    cat = load_catalog()
    if isinstance(strat, int):
        key = cat["strat_id_to_key"].get(strat)
        if not key:
            return f"#{strat}"
    else:
        key = str(strat)
    pair = cat["strat_names"].get(key)
    if pair:
        return pair[1] if _is_en(en) else pair[0]
    return key


def strat_cat(strat: int | str | None) -> str:
    if not strat:
        return "blue"
    cat = load_catalog()
    key = cat["strat_id_to_key"].get(strat, "") if isinstance(strat, int) else str(strat)
    return cat["strat_cats"].get(key, "blue")


def backpack_name(code: str | None, en: bool | None = None) -> str:
    if not code:
        return ""
    c = short_weapon_code(code) or ""
    skey = BACKPACK_TO_STRAT_KEY.get(c)
    if skey:
        return strat_name(skey, en=en)
    pair = _BACKPACK_EXTRA.get(c)
    if pair:
        return pair[1] if _is_en(en) else pair[0]
    return c


def armor_names(flags: list[str] | tuple[str, ...] | str | None, en: bool | None = None) -> list[str]:
    if not flags:
        return []
    cat = load_catalog()
    use_en = _is_en(en)
    out: list[str] = []
    seq = list(flags) if isinstance(flags, str) else list(flags)
    for f in seq:
        pair = cat["armor_names"].get(f)
        if pair:
            name = pair[1] if use_en else pair[0]
            if name not in out:
                out.append(name)
    return out


# ---------------------------------------------------------------- feed #L 格解析与统一结构

def _parse_int_list(s: str) -> list[int]:
    out: list[int] = []
    for part in s.split(","):
        part = part.strip()
        if not part:
            continue
        try:
            v = int(part)
            if v > 0:
                out.append(v)
        except ValueError:
            continue
    return out


def _parse_str_list(s: str) -> list[str]:
    return [x.strip() for x in s.split(",") if x.strip()]


def parse_loadout_cell(cell: str) -> tuple[int, dict[str, Any]] | None:
    """解析 feed 里的 #L<idx>;k=v;... 装备格。返回 (player_index, loadout_dict) 或 None。"""
    if not cell or not cell.startswith("#L"):
        return None
    parts = cell[2:].split(";")
    if not parts:
        return None
    try:
        pidx = int(parts[0])
    except ValueError:
        return None
    if pidx < 0:
        return None
    lo: dict[str, Any] = {
        "is_host": False,
        "primary": None,
        "sidearm": None,
        "grenade": None,
        "perk": None,
        "strats": [],
        "armor": [],
        "init_primary": None,
        "init_sidearm": None,
        "init_strats": [],
        "primary_history": [],
        "sidearm_history": [],
        "support_weapons": [],
        "backpacks": [],
        "calls": [],
        "source": "feed",
    }
    for tok in parts[1:]:
        k, sep, v = tok.partition("=")
        if not sep or not v:
            continue
        if k == "h":
            lo["is_host"] = (v == "1")
        elif k == "p":
            lo["primary"] = short_weapon_code(v)
        elif k == "s":
            lo["sidearm"] = short_weapon_code(v)
        elif k == "g":
            lo["grenade"] = short_grenade_code(v)
        elif k == "k":
            try:
                pk = int(v)
                if pk > 0:
                    lo["perk"] = pk
            except ValueError:
                pass
        elif k == "t":
            lo["strats"] = _parse_int_list(v)
        elif k == "a":
            lo["armor"] = [ch for ch in ("H", "B") if ch in v]
        elif k == "ip":
            lo["init_primary"] = short_weapon_code(v)
        elif k == "is":
            lo["init_sidearm"] = short_weapon_code(v)
        elif k == "it":
            lo["init_strats"] = _parse_int_list(v)
        elif k == "wp":
            lo["primary_history"] = [x for x in (short_weapon_code(i) for i in _parse_str_list(v)) if x]
        elif k == "sw":
            lo["support_weapons"] = [x for x in (short_weapon_code(i) for i in _parse_str_list(v)) if x]
        elif k == "bp":
            lo["backpacks"] = [x for x in (short_weapon_code(i) for i in _parse_str_list(v)) if x]
        elif k == "c":
            calls: list[tuple[int, int]] = []
            for item in v.split(","):
                sid_s, _, cnt_s = item.partition(":")
                try:
                    sid, cnt = int(sid_s), int(cnt_s)
                    if sid > 0 and cnt > 0:
                        calls.append((sid, cnt))
                except ValueError:
                    continue
            lo["calls"] = calls

    if not lo["primary_history"]:
        if lo["init_primary"] and lo["primary"] and lo["init_primary"] != lo["primary"]:
            lo["primary_history"] = [lo["init_primary"], lo["primary"]]
        elif lo["primary"]:
            lo["primary_history"] = [lo["primary"]]
    if not lo["sidearm_history"]:
        if lo["init_sidearm"] and lo["sidearm"] and lo["init_sidearm"] != lo["sidearm"]:
            lo["sidearm_history"] = [lo["init_sidearm"], lo["sidearm"]]
        elif lo["sidearm"]:
            lo["sidearm_history"] = [lo["sidearm"]]
    if not lo["grenade"] and lo["perk"] in PERK_GRENADE_CODE:
        lo["grenade"] = PERK_GRENADE_CODE[lo["perk"]]
    return pidx, lo


def has_loadout_content(lo: dict[str, Any] | None) -> bool:
    """判断一份装备字典里是否包含至少一项实际装备内容（不含纯房主标记）。"""
    if not lo:
        return False
    return bool(
        lo.get("primary")
        or lo.get("sidearm")
        or lo.get("grenade")
        or lo.get("perk")
        or lo.get("strats")
        or lo.get("armor")
        or lo.get("support_weapons")
        or lo.get("calls")
    )


def merge_player_loadouts(feed_lo: dict[str, Any] | None, rec_lo: dict[str, Any] | None) -> dict[str, Any] | None:
    """合并 feed 装备与录像提取装备：feed 优先，录像补缺（尤其是呼叫次数与中途换武器）。"""
    if not feed_lo and not rec_lo:
        return None
    if not feed_lo:
        return dict(rec_lo)  # type: ignore[arg-type]
    if not rec_lo:
        return dict(feed_lo)
    merged = dict(feed_lo)
    merged["is_host"] = bool(feed_lo.get("is_host") or rec_lo.get("is_host"))
    for key in ("primary", "sidearm", "grenade", "perk", "init_primary", "init_sidearm"):
        if not merged.get(key) and rec_lo.get(key):
            merged[key] = rec_lo[key]
    for key in ("strats", "armor", "init_strats", "support_weapons", "backpacks", "calls"):
        if not merged.get(key) and rec_lo.get(key):
            merged[key] = list(rec_lo[key])
    # 录像记录的换武器轨迹更细（30ms 级别，不是 2s 采样），若录像里发现更多变化则采用录像轨迹
    for key in ("primary_history", "sidearm_history"):
        r_hist = rec_lo.get(key) or []
        f_hist = merged.get(key) or []
        if len(r_hist) > len(f_hist):
            merged[key] = list(r_hist)
    if has_loadout_content(feed_lo) and has_loadout_content(rec_lo):
        merged["source"] = "feed+nrec"
    elif has_loadout_content(rec_lo):
        merged["source"] = "nrec"
    return merged


# ---------------------------------------------------------------- .nrec 高速装备解析器

_MAGIC_HEADER = b"NREC"
_MAGIC_TRAILER = b"NEND"
_MAGIC_KEYFRAME = b"KFRM"
_INVALID_GOID = 65535

_REC_DICT_ADD = 0x01
_REC_FRAME = 0x02
_REC_GO_CREATE = 0x03
_REC_GO_UPDATE = 0x04
_REC_GO_DESTROY = 0x05
_REC_GO_MIGRATE = 0x06
_REC_RPC = 0x07
_REC_KEYFRAME = 0x08
_REC_PLAYER_META = 0x09
_REC_FOOTER = 0xFF

_VT_NIL = 0x00
_VT_FALSE = 0x01
_VT_TRUE = 0x02
_VT_INT = 0x03
_VT_UINT32 = 0x04
_VT_F32 = 0x05
_VT_F64 = 0x06
_VT_STR = 0x07
_VT_VEC3 = 0x08
_VT_QUAT = 0x09
_VT_VEC2 = 0x0A
_VT_ARRAY = 0x0B
_VT_INLINE_STR = 0x0C
_VT_GOID = 0x0D

_WANT_FIELDS = frozenset({
    "name",
    "index",
    "avatar_unit",
    "primary_weapon",
    "sidearm_weapon",
    "support_weapon",
    "backpack",
    "held_grenade",
    "perk",
    "heavy_armor",
    "all_terrain_boots",
    "unit_path",
})

_CACHE_LOCK = threading.Lock()
_NREC_CACHE: dict[tuple[str, int, int], dict[str, Any]] = {}
_NREC_CACHE_MAX = 64


def _read_uvarint(buf: bytes, pos: int) -> tuple[int, int]:
    b = buf[pos]
    if b < 0x80:
        return b, pos + 1
    result = b & 0x7F
    shift = 7
    pos += 1
    while True:
        b = buf[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if b < 0x80:
            return result, pos
        shift += 7
        if shift > 70:
            raise ValueError("uvarint overflow")


def _skip_value(buf: bytes, pos: int) -> int:
    vt = buf[pos]
    pos += 1
    if vt <= _VT_TRUE:
        return pos
    if vt == _VT_INT or vt == _VT_UINT32 or vt == _VT_STR or vt == _VT_GOID:
        while buf[pos] >= 0x80:
            pos += 1
        return pos + 1
    if vt == _VT_F32:
        return pos + 4
    if vt == _VT_F64 or vt == _VT_VEC2:
        return pos + 8
    if vt == _VT_VEC3:
        return pos + 12
    if vt == _VT_QUAT:
        return pos + 16
    if vt == _VT_INLINE_STR:
        n, pos = _read_uvarint(buf, pos)
        return pos + n
    if vt == _VT_ARRAY:
        cnt, pos = _read_uvarint(buf, pos)
        for _ in range(cnt):
            pos = _skip_value(buf, pos)
        return pos
    raise ValueError(f"unknown vtype 0x{vt:02x}")


def _decode_value(buf: bytes, pos: int, dict_list: list[str]) -> tuple[Any, int]:
    vt = buf[pos]
    pos += 1
    if vt == _VT_NIL:
        return None, pos
    if vt == _VT_FALSE:
        return False, pos
    if vt == _VT_TRUE:
        return True, pos
    if vt == _VT_INT:
        u, pos = _read_uvarint(buf, pos)
        return ((u >> 1) if (u & 1) == 0 else -((u + 1) >> 1)), pos
    if vt == _VT_UINT32 or vt == _VT_GOID:
        return _read_uvarint(buf, pos)
    if vt == _VT_F32:
        return struct.unpack_from("<f", buf, pos)[0], pos + 4
    if vt == _VT_F64:
        return struct.unpack_from("<d", buf, pos)[0], pos + 8
    if vt == _VT_STR:
        sid, pos = _read_uvarint(buf, pos)
        return (dict_list[sid - 1] if 1 <= sid <= len(dict_list) else ""), pos
    if vt == _VT_VEC2:
        return struct.unpack_from("<2f", buf, pos), pos + 8
    if vt == _VT_VEC3:
        return struct.unpack_from("<3f", buf, pos), pos + 12
    if vt == _VT_QUAT:
        return struct.unpack_from("<4f", buf, pos), pos + 16
    if vt == _VT_INLINE_STR:
        n, pos = _read_uvarint(buf, pos)
        return buf[pos:pos + n].decode("utf-8", errors="replace"), pos + n
    if vt == _VT_ARRAY:
        cnt, pos = _read_uvarint(buf, pos)
        items = []
        for _ in range(cnt):
            v, pos = _decode_value(buf, pos, dict_list)
            items.append(v)
        return items, pos
    raise ValueError(f"unknown vtype 0x{vt:02x}")


def _decode_char_array(val: Any) -> str:
    if val is None:
        return ""
    if isinstance(val, str):
        return val
    if isinstance(val, list):
        bs = bytes(int(x) & 0xFF for x in val if isinstance(x, int))
        return bs.decode("utf-8", errors="replace")
    return str(val)


def _read_raw_str(buf: bytes, pos: int) -> tuple[str, int]:
    n, pos = _read_uvarint(buf, pos)
    return buf[pos:pos + n].decode("utf-8", errors="replace"), pos + n


def _parse_footer_dict_and_kf(buf: bytes, footer_offset: int, end_limit: int) -> tuple[list[str], list[int]]:
    """从 REC_FOOTER 快速解出完整字典与关键帧偏移列表。"""
    if footer_offset >= end_limit or buf[footer_offset] != _REC_FOOTER:
        return [], []
    plen, pos = _read_uvarint(buf, footer_offset + 1)
    pend = pos + plen
    if pend > end_limit:
        return [], []
    # 固定头部：total_frames(4) + duration_ms(4) + body_bytes(8) + 9*u32(36) + perf(4+8+4+4+4=24) = 76 字节
    pos += 76
    if pos >= pend:
        return [], []
    _end_reason, pos = _read_raw_str(buf, pos)
    rcount = buf[pos]
    pos += 1
    for _ in range(rcount):
        pos += 6  # slot(1) + flags(1) + xp(4)
        _, pos = _read_raw_str(buf, pos)
        _, pos = _read_raw_str(buf, pos)
        _, pos = _read_raw_str(buf, pos)
    kf_count = struct.unpack_from("<I", buf, pos)[0]
    pos += 4
    kf_offsets: list[int] = []
    for _ in range(kf_count):
        _kfi, _tms, _frm, foff = struct.unpack_from("<IIIQ", buf, pos)
        pos += 20
        kf_offsets.append(foff)
    dict_count = struct.unpack_from("<I", buf, pos)[0]
    pos += 4
    dict_list: list[str] = []
    for _ in range(dict_count):
        s, pos = _read_raw_str(buf, pos)
        dict_list.append(s)
    return dict_list, kf_offsets


def _parse_keyframe_part2(
    buf: bytes,
    kf_offset: int,
    dict_list: list[str],
) -> tuple[list[tuple[int, int, int]], list[tuple[int, str]]]:
    """从单条 REC_KEYFRAME 跳到 Part 2，提取 stratagem_info 与 grenade_info（兜底用）。"""
    if kf_offset >= len(buf) or buf[kf_offset] != _REC_KEYFRAME:
        return [], []
    plen, pos = _read_uvarint(buf, kf_offset + 1)
    pend = pos + plen
    if pend > len(buf) or buf[pos:pos + 4] != _MAGIC_KEYFRAME:
        return [], []
    pos += 4
    _, pos = _read_uvarint(buf, pos)  # kf_index
    _, pos = _read_uvarint(buf, pos)  # t_ms
    _, pos = _read_uvarint(buf, pos)  # frame
    obj_count, pos = _read_uvarint(buf, pos)
    for _ in range(obj_count):
        _, pos = _read_uvarint(buf, pos)  # go_id
        pos += 1  # kind
        _, pos = _read_uvarint(buf, pos)  # go_type
        _, pos = _read_uvarint(buf, pos)  # owner_peer
        fc, pos = _read_uvarint(buf, pos)
        for _ in range(fc):
            _, pos = _read_uvarint(buf, pos)  # field_name
            pos = _skip_value(buf, pos)
    # Part 2: destroyed_level, found_hidden, stratagem_info, grenade_info
    dl_cnt, pos = _read_uvarint(buf, pos)
    for _ in range(dl_cnt):
        _, pos = _read_uvarint(buf, pos)
    fh_cnt, pos = _read_uvarint(buf, pos)
    for _ in range(fh_cnt):
        _, pos = _read_uvarint(buf, pos)
    si_cnt, pos = _read_uvarint(buf, pos)
    strats: list[tuple[int, int, int]] = []
    for _ in range(si_cnt):
        gid, pos = _read_uvarint(buf, pos)
        sidx = buf[pos]
        pos += 1
        sid, pos = _read_uvarint(buf, pos)
        pos += 1 + 4  # upgrade_value(1) + cooldown(4)
        strats.append((gid, sidx, sid))
    gi_cnt, pos = _read_uvarint(buf, pos)
    grens: list[tuple[int, str]] = []
    for _ in range(gi_cnt):
        gid, pos = _read_uvarint(buf, pos)
        gsid, pos = _read_uvarint(buf, pos)
        gpath = dict_list[gsid - 1] if 1 <= gsid <= len(dict_list) else ""
        if gpath:
            grens.append((gid, gpath))
    return strats, grens


def _parse_nrec_loadout_uncached(path: Path) -> dict[str, Any]:
    t0 = time.perf_counter()
    buf = path.read_bytes()
    size = len(buf)
    if size < 12 or buf[:4] != _MAGIC_HEADER:
        raise ValueError("not a valid .nrec file")
    version, _flags, body_len = struct.unpack_from("<HHI", buf, 4)
    if version != 1:
        raise ValueError(f"unsupported .nrec version {version}")
    header_end = 12 + body_len
    if header_end > size:
        raise ValueError("truncated .nrec header")

    # 解析 Header 关键字段
    hpos = 12
    # recorded_unix_time(4)+base_game_time(8)+sample_ms(2)+kf_ms(4)+seed(4)+pg_seed(4)+region(2)+reward(4) = 32
    hpos += 32
    hflags = buf[hpos]
    hpos += 1
    is_server = bool(hflags & 0x04)
    hotjoined = bool(hflags & 0x08)
    _planet, hpos = _read_raw_str(buf, hpos)
    _game_id, hpos = _read_raw_str(buf, hpos)
    local_peer, hpos = _read_raw_str(buf, hpos)
    host_peer, hpos = _read_raw_str(buf, hpos)

    # 定位 Footer（若存在，一次性读完整字典并跳过正文 REC_DICT_ADD）
    end_pos = size
    dict_list: list[str] = []
    kf_offsets: list[int] = []
    has_footer_dict = False
    if size >= header_end + 16 and buf[size - 4:size] == _MAGIC_TRAILER:
        fo, t_ver, _t_res = struct.unpack_from("<QHH", buf, size - 16)
        if t_ver == 1 and header_end <= fo < size - 16:
            end_pos = fo
            try:
                dict_list, kf_offsets = _parse_footer_dict_and_kf(buf, fo, size - 16)
                has_footer_dict = bool(dict_list)
            except (IndexError, ValueError, struct.error):
                dict_list, kf_offsets, has_footer_dict = [], [], False

    # 预计算所有关心的字典 str_id（整数比较，零字符串开销）
    sid_pm = 0
    avatar_type_sids: set[int] = set()
    equip_type_sids: set[int] = set()
    field_sid_to_name: dict[int, str] = {}
    sid_rpc_strat = 0
    sid_rpc_gren = 0
    sid_rpc_act = 0

    def _register_dict_str(sid: int, s: str) -> None:
        nonlocal sid_pm, sid_rpc_strat, sid_rpc_gren, sid_rpc_act
        if s == "player_mission":
            sid_pm = sid
        elif s == "rpc_stratagem_info":
            sid_rpc_strat = sid
        elif s == "rpc_grenade_info":
            sid_rpc_gren = sid
        elif s == "rpc_activate_stratagem":
            sid_rpc_act = sid
        elif s in _WANT_FIELDS:
            field_sid_to_name[sid] = s
        elif "inventory" in s and "customization" in s:
            avatar_type_sids.add(sid)
        elif "equipment" in s:
            equip_type_sids.add(sid)

    if has_footer_dict:
        for i, s in enumerate(dict_list, 1):
            _register_dict_str(i, s)

    # 追踪状态
    # tracked_kind: gid -> 1 (player_mission) | 2 (avatar)
    tracked_kind: dict[int, int] = {}
    active_equip_up: dict[int, str] = {}  # 当前存活武器/装备 gid -> 短路径
    # pending_wrefs: w_gid -> list[(av_gid, slot_name)]，解决乱序创建且防 gid 复用污染
    pending_wrefs: dict[int, list[tuple[int, str]]] = defaultdict(list)

    pms: list[dict[str, Any]] = []
    pm_active: dict[int, dict[str, Any]] = {}
    av_to_pm: dict[int, dict[str, Any]] = {}
    av_owner: dict[int, str] = {}
    av_data: dict[int, dict[str, Any]] = {}  # av_gid -> 收集到的单次复活装备信息
    pm_by_peer: dict[str, list[dict[str, Any]]] = defaultdict(list)

    act_events: list[tuple[str, int, int]] = []  # (sender_peer, strat_id, owner_av_gid)

    def _ensure_av(av_gid: int, owner_peer: str = "") -> dict[str, Any]:
        d = av_data.get(av_gid)
        if d is None:
            d = {
                "owner": owner_peer,
                "primary": [],
                "sidearm": [],
                "support": [],
                "backpack": [],
                "perk": 0,
                "heavy_armor": None,
                "all_terrain_boots": None,
                "grenade": None,
                "strats": {},  # slot_idx -> strat_id
            }
            av_data[av_gid] = d
        elif owner_peer and not d["owner"]:
            d["owner"] = owner_peer
        return d

    def _record_weapon_path(av_gid: int, slot: str, upath: str) -> None:
        ad = _ensure_av(av_gid)
        if slot == "primary_weapon":
            if not ad["primary"] or ad["primary"][-1] != upath:
                ad["primary"].append(upath)
        elif slot == "sidearm_weapon":
            if not ad["sidearm"] or ad["sidearm"][-1] != upath:
                ad["sidearm"].append(upath)
        elif slot == "support_weapon":
            if upath not in ad["support"]:
                ad["support"].append(upath)
        elif slot == "backpack":
            if upath not in ad["backpack"]:
                ad["backpack"].append(upath)
        elif slot == "held_grenade" and "grenade_" in upath and not ad["grenade"]:
            ad["grenade"] = short_grenade_code(upath)

    def _bind_weapon_ref(av_gid: int, slot: str, wgid: int) -> None:
        if not isinstance(wgid, int) or wgid == _INVALID_GOID or wgid <= 0:
            return
        up = active_equip_up.get(wgid)
        if up:
            _record_weapon_path(av_gid, slot, up)
        else:
            pending_wrefs[wgid].append((av_gid, slot))

    pos = header_end
    while pos < end_pos:
        rt = buf[pos]
        plen, pos = _read_uvarint(buf, pos + 1)
        pend = pos + plen
        if pend > end_pos:
            break

        if rt == _REC_GO_UPDATE:
            gid, pos = _read_uvarint(buf, pos)
            kind = tracked_kind.get(gid)
            if kind is None:
                pos = pend
                continue
            pos += 1  # source
            fc, pos = _read_uvarint(buf, pos)
            if kind == 1:  # player_mission
                pm = pm_active.get(gid)
                for _ in range(fc):
                    fsid, pos = _read_uvarint(buf, pos)
                    fname = field_sid_to_name.get(fsid)
                    if fname is None:
                        pos = _skip_value(buf, pos)
                    else:
                        fv, pos = _decode_value(buf, pos, dict_list)
                        if pm is not None:
                            if fname == "name":
                                nm = _decode_char_array(fv).strip()
                                if nm:
                                    pm["name"] = nm
                            elif fname == "index" and isinstance(fv, int):
                                pm["index"] = fv
                            elif fname == "avatar_unit" and isinstance(fv, int) and fv != _INVALID_GOID:
                                av_to_pm[fv] = pm
                                if fv not in pm["avatars"]:
                                    pm["avatars"].append(fv)
            else:  # avatar
                ad = _ensure_av(gid, av_owner.get(gid, ""))
                for _ in range(fc):
                    fsid, pos = _read_uvarint(buf, pos)
                    fname = field_sid_to_name.get(fsid)
                    if fname is None:
                        pos = _skip_value(buf, pos)
                    else:
                        fv, pos = _decode_value(buf, pos, dict_list)
                        if fname in ("primary_weapon", "sidearm_weapon", "support_weapon", "backpack", "held_grenade"):
                            _bind_weapon_ref(gid, fname, fv)
                        elif fname == "perk" and isinstance(fv, int) and fv > 0:
                            ad["perk"] = fv
                        elif fname == "heavy_armor" and isinstance(fv, int) and fv in (1, 2):
                            ad["heavy_armor"] = (fv == 2)
                        elif fname == "all_terrain_boots" and isinstance(fv, int) and fv in (1, 2):
                            ad["all_terrain_boots"] = (fv == 2)

        elif rt == _REC_RPC:
            pos += 2  # direction(1) + target_mode(1)
            sender_sid, pos = _read_uvarint(buf, pos)
            rpc_sid, pos = _read_uvarint(buf, pos)
            if rpc_sid != sid_rpc_strat and rpc_sid != sid_rpc_gren and rpc_sid != sid_rpc_act:
                pos = pend
                continue
            tc, pos = _read_uvarint(buf, pos)
            for _ in range(tc):
                _, pos = _read_uvarint(buf, pos)
            ac, pos = _read_uvarint(buf, pos)
            args = []
            for _ in range(ac):
                av, pos = _decode_value(buf, pos, dict_list)
                args.append(av)
            if rpc_sid == sid_rpc_strat and len(args) >= 3:
                av_gid, sidx, strat_id = args[0], args[1], args[2]
                if isinstance(av_gid, int) and isinstance(sidx, int) and isinstance(strat_id, int) and strat_id > 0:
                    _ensure_av(av_gid)["strats"][sidx] = strat_id
            elif rpc_sid == sid_rpc_gren and len(args) >= 2:
                av_gid, gpath = args[0], args[1]
                if isinstance(av_gid, int) and isinstance(gpath, str) and gpath:
                    _ensure_av(av_gid)["grenade"] = short_grenade_code(gpath)
            elif rpc_sid == sid_rpc_act and len(args) >= 4:
                strat_id, owner_av = args[1], args[3]
                if isinstance(strat_id, int) and strat_id > 0:
                    sender = dict_list[sender_sid - 1] if 1 <= sender_sid <= len(dict_list) else ""
                    act_events.append((sender, strat_id, owner_av if isinstance(owner_av, int) else _INVALID_GOID))

        elif rt == _REC_GO_CREATE:
            gid, pos = _read_uvarint(buf, pos)
            pos += 1  # kind
            gtype_sid, pos = _read_uvarint(buf, pos)
            if gtype_sid == sid_pm:
                owner_sid, pos = _read_uvarint(buf, pos)
                owner = dict_list[owner_sid - 1] if 1 <= owner_sid <= len(dict_list) else ""
                fc, pos = _read_uvarint(buf, pos)
                pm: dict[str, Any] = {"gid": gid, "owner": owner, "name": "", "index": 0, "avatars": []}
                for _ in range(fc):
                    fsid, pos = _read_uvarint(buf, pos)
                    fname = field_sid_to_name.get(fsid)
                    if fname is None:
                        pos = _skip_value(buf, pos)
                    else:
                        fv, pos = _decode_value(buf, pos, dict_list)
                        if fname == "name":
                            pm["name"] = _decode_char_array(fv).strip()
                        elif fname == "index" and isinstance(fv, int):
                            pm["index"] = fv
                        elif fname == "avatar_unit" and isinstance(fv, int) and fv != _INVALID_GOID:
                            av_to_pm[fv] = pm
                            pm["avatars"].append(fv)
                pms.append(pm)
                pm_active[gid] = pm
                pm_by_peer[owner].append(pm)
                tracked_kind[gid] = 1
            elif gtype_sid in avatar_type_sids:
                owner_sid, pos = _read_uvarint(buf, pos)
                owner = dict_list[owner_sid - 1] if 1 <= owner_sid <= len(dict_list) else ""
                av_owner[gid] = owner
                tracked_kind[gid] = 2
                ad = _ensure_av(gid, owner)
                fc, pos = _read_uvarint(buf, pos)
                for _ in range(fc):
                    fsid, pos = _read_uvarint(buf, pos)
                    fname = field_sid_to_name.get(fsid)
                    if fname is None:
                        pos = _skip_value(buf, pos)
                    else:
                        fv, pos = _decode_value(buf, pos, dict_list)
                        if fname in ("primary_weapon", "sidearm_weapon", "support_weapon", "backpack", "held_grenade"):
                            _bind_weapon_ref(gid, fname, fv)
                        elif fname == "perk" and isinstance(fv, int) and fv > 0:
                            ad["perk"] = fv
                        elif fname == "heavy_armor" and isinstance(fv, int) and fv in (1, 2):
                            ad["heavy_armor"] = (fv == 2)
                        elif fname == "all_terrain_boots" and isinstance(fv, int) and fv in (1, 2):
                            ad["all_terrain_boots"] = (fv == 2)
            elif gtype_sid in equip_type_sids:
                _, pos = _read_uvarint(buf, pos)  # owner_sid
                fc, pos = _read_uvarint(buf, pos)
                for _ in range(fc):
                    fsid, pos = _read_uvarint(buf, pos)
                    if field_sid_to_name.get(fsid) == "unit_path":
                        fv, pos = _decode_value(buf, pos, dict_list)
                        if isinstance(fv, int) and fv in UNIT_PATH_BY_ID:
                            upath = UNIT_PATH_BY_ID[fv]
                            active_equip_up[gid] = upath
                            if gid in pending_wrefs:
                                for pav, pslot in pending_wrefs.pop(gid):
                                    _record_weapon_path(pav, pslot, upath)
                        break
                    else:
                        pos = _skip_value(buf, pos)
            else:
                # 非关注对象，若先前 gid 存在则清除追踪
                tracked_kind.pop(gid, None)
                active_equip_up.pop(gid, None)

        elif rt == _REC_GO_DESTROY:
            gid, pos = _read_uvarint(buf, pos)
            tracked_kind.pop(gid, None)
            active_equip_up.pop(gid, None)
            pm_active.pop(gid, None)

        elif rt == _REC_DICT_ADD and not has_footer_dict:
            sid, pos = _read_uvarint(buf, pos)
            s, pos = _read_raw_str(buf, pos)
            if sid == len(dict_list) + 1:
                dict_list.append(s)
            else:
                while len(dict_list) < sid:
                    dict_list.append("")
                dict_list[sid - 1] = s
            _register_dict_str(sid, s)

        pos = pend

    # 若部分 avatar 没通过 rpc_stratagem_info / rpc_grenade_info 拿到战备或手雷，且有关键帧索引，用最后一个关键帧 Part 2 兜底
    if kf_offsets and any(not ad["strats"] for ad in av_data.values()):
        try:
            k_strats, k_grens = _parse_keyframe_part2(buf, kf_offsets[-1], dict_list)
            for av_gid, sidx, sid in k_strats:
                if av_gid in av_data and sid > 0 and sidx not in av_data[av_gid]["strats"]:
                    av_data[av_gid]["strats"][sidx] = sid
            for av_gid, gpath in k_grens:
                if av_gid in av_data and not av_data[av_gid]["grenade"]:
                    av_data[av_gid]["grenade"] = short_grenade_code(gpath)
        except (IndexError, ValueError, struct.error):
            pass

    # 将孤立 avatar（创建于 player_mission 关联之前，或同 peer 唯一玩家）绑定到对应 pm
    def _resolve_pm(av_gid: int, peer: str) -> dict[str, Any] | None:
        pm = av_to_pm.get(av_gid)
        if pm is not None:
            return pm
        cands = pm_by_peer.get(peer)
        if cands:
            # 同一 peer 在不同时段退出重进时，按创建先后取最近一次关联或唯一一次
            if len(cands) == 1:
                return cands[0]
            # 同一 peer 多个重进 pm（且名字相同）选最后一个
            names = {c["name"] for c in cands if c["name"]}
            if len(names) <= 1:
                return cands[-1]
        return None

    for av_gid, ad in av_data.items():
        if av_gid not in av_to_pm:
            pm = _resolve_pm(av_gid, ad["owner"])
            if pm is not None:
                av_to_pm[av_gid] = pm
                if av_gid not in pm["avatars"]:
                    pm["avatars"].append(av_gid)

    # 按玩家身份合并多次重进的 player_mission（保留顺序、开局装备、最终装备、换武器历史与呼叫统计）
    # 合并键：(owner_peer, name)（若 name 为空则用 (owner_peer, slot)）
    merged_order: list[tuple[str, str]] = []
    merged_map: dict[tuple[str, str], dict[str, Any]] = {}
    pm_to_mkey: dict[int, tuple[str, str]] = {}

    for pm in pms:
        peer = pm["owner"]
        nm = pm["name"]
        mkey = (peer, nm) if nm else (peer, f"#slot:{pm['index']}")
        pm_to_mkey[id(pm)] = mkey
        if mkey not in merged_map:
            merged_order.append(mkey)
            merged_map[mkey] = {
                "slot": pm["index"],
                "name": nm,
                "owner_peer": peer,
                "is_host": bool(host_peer and peer == host_peer),
                "is_local": bool(local_peer and peer == local_peer),
                "primary": None,
                "sidearm": None,
                "grenade": None,
                "perk": None,
                "strats": [],
                "armor": [],
                "init_primary": None,
                "init_sidearm": None,
                "init_strats": [],
                "primary_history": [],
                "sidearm_history": [],
                "support_weapons": [],
                "backpacks": [],
                "calls_counter": Counter(),
                "source": "nrec",
            }
        rec = merged_map[mkey]
        if pm["index"] and not rec["slot"]:
            rec["slot"] = pm["index"]
        if nm:
            rec["name"] = nm

        # 按该 pm 下的所有 avatar 依次更新
        for av_gid in pm["avatars"]:
            ad = av_data.get(av_gid)
            if not ad:
                continue
            for p_code in ad["primary"]:
                if not rec["init_primary"]:
                    rec["init_primary"] = p_code
                rec["primary"] = p_code
                if not rec["primary_history"] or rec["primary_history"][-1] != p_code:
                    rec["primary_history"].append(p_code)
            for s_code in ad["sidearm"]:
                if not rec["init_sidearm"]:
                    rec["init_sidearm"] = s_code
                rec["sidearm"] = s_code
                if not rec["sidearm_history"] or rec["sidearm_history"][-1] != s_code:
                    rec["sidearm_history"].append(s_code)
            for sw_code in ad["support"]:
                if sw_code not in rec["support_weapons"]:
                    rec["support_weapons"].append(sw_code)
            for bp_code in ad["backpack"]:
                if bp_code not in rec["backpacks"]:
                    rec["backpacks"].append(bp_code)
            if ad["perk"]:
                rec["perk"] = ad["perk"]
            if ad["grenade"]:
                rec["grenade"] = ad["grenade"]
            if ad["heavy_armor"] is True and "H" not in rec["armor"]:
                rec["armor"].append("H")
            elif ad["heavy_armor"] is False and "H" in rec["armor"]:
                rec["armor"].remove("H")
            if ad["all_terrain_boots"] is True and "B" not in rec["armor"]:
                rec["armor"].append("B")
            elif ad["all_terrain_boots"] is False and "B" in rec["armor"]:
                rec["armor"].remove("B")
            if ad["strats"]:
                non_static = [
                    sid for _sidx, sid in sorted(ad["strats"].items())
                    if sid not in STATIC_STRAT_IDS
                ]
                if non_static:
                    if not rec["init_strats"]:
                        rec["init_strats"] = list(non_static)
                    rec["strats"] = list(non_static)

    # 归属 rpc_activate_stratagem 呼叫计数
    mkeys_by_peer: dict[str, list[tuple[str, str]]] = defaultdict(list)
    for mk in merged_order:
        mkeys_by_peer[mk[0]].append(mk)

    for sender, sid, owner_av in act_events:
        mkey = None
        if owner_av != _INVALID_GOID:
            pm = av_to_pm.get(owner_av)
            if pm is not None:
                mkey = pm_to_mkey.get(id(pm))
        if mkey is None and sender:
            cands = mkeys_by_peer.get(sender)
            if cands and len(cands) == 1:
                mkey = cands[0]
        if mkey is not None and mkey in merged_map:
            merged_map[mkey]["calls_counter"][sid] += 1

    players_out: list[dict[str, Any]] = []
    for mk in merged_order:
        rec = merged_map[mk]
        if not rec["grenade"] and rec["perk"] in PERK_GRENADE_CODE:
            rec["grenade"] = PERK_GRENADE_CODE[rec["perk"]]
        rec["armor"] = [a for a in ("H", "B") if a in rec["armor"]]
        cnt: Counter = rec.pop("calls_counter")
        rec["calls"] = sorted(cnt.items(), key=lambda kv: (-kv[1], kv[0]))
        players_out.append(rec)

    players_out.sort(key=lambda r: (r["slot"] or 99, r["name"]))
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return {
        "path": str(path),
        "size": size,
        "is_server": is_server,
        "hotjoined": hotjoined,
        "host_peer": host_peer,
        "local_peer": local_peer,
        "players": players_out,
        "parse_ms": elapsed_ms,
    }


def extract_nrec_loadout(path: Path | str, *, use_cache: bool = True) -> dict[str, Any]:
    """从 .nrec 文件提取所有玩家装备与局内动态（带线程安全 mtime+size 缓存）。"""
    p = Path(path)
    st = p.stat()
    ckey = (os.path.normcase(os.path.abspath(str(p))), st.st_mtime_ns, st.st_size)
    if use_cache:
        with _CACHE_LOCK:
            cached = _NREC_CACHE.get(ckey)
            if cached is not None:
                return cached
    data = _parse_nrec_loadout_uncached(p)
    if use_cache:
        with _CACHE_LOCK:
            if len(_NREC_CACHE) >= _NREC_CACHE_MAX:
                _NREC_CACHE.pop(next(iter(_NREC_CACHE)))
            _NREC_CACHE[ckey] = data
    return data


def get_cached_nrec_loadout(path: Path | str) -> dict[str, Any] | None:
    """只查缓存不触发磁盘读取，供 UI 立即判断录像装备是否已就绪。"""
    p = Path(path)
    try:
        st = p.stat()
    except OSError:
        return None
    ckey = (os.path.normcase(os.path.abspath(str(p))), st.st_mtime_ns, st.st_size)
    with _CACHE_LOCK:
        return _NREC_CACHE.get(ckey)


def clear_nrec_cache() -> None:
    with _CACHE_LOCK:
        _NREC_CACHE.clear()


# ---------------------------------------------------------------- 战绩玩家与录像玩家对齐

def _norm_name(s: str | None) -> str:
    return re.sub(r"[|\t\r\n]+", " ", str(s or "")).strip()


def match_players_to_rec(
    row_players: list[dict[str, Any]],
    rec_data: dict[str, Any] | None,
) -> list[dict[str, Any] | None]:
    """把录像里的玩家装备列表逐一对齐到战绩行 row['list'] 的每个玩家。

    返回与 row_players 等长的列表，每项为合并后的玩家装备字典（或 None）。
    """
    n = len(row_players)
    if not rec_data or not rec_data.get("players"):
        return [pl.get("loadout") for pl in row_players]

    rplayers = list(rec_data["players"])
    matched_rec: list[dict[str, Any] | None] = [None] * n
    used: set[int] = set()

    # 1. 精确名字匹配
    for i, pl in enumerate(row_players):
        pn = (pl.get("name") or "").strip()
        if not pn:
            continue
        for j, rp in enumerate(rplayers):
            if j not in used and (rp.get("name") or "").strip() == pn:
                matched_rec[i] = rp
                used.add(j)
                break

    # 2. 规范化名字匹配（feed 会把 |\t\r\n 替换为空格）
    for i, pl in enumerate(row_players):
        if matched_rec[i] is not None:
            continue
        pn = _norm_name(pl.get("name"))
        if not pn:
            continue
        for j, rp in enumerate(rplayers):
            if j not in used and _norm_name(rp.get("name")) == pn:
                matched_rec[i] = rp
                used.add(j)
                break

    # 3. 本机玩家（me == 1）对齐录像里唯一的 is_local 玩家
    local_indices = [j for j, rp in enumerate(rplayers) if j not in used and rp.get("is_local")]
    if len(local_indices) == 1:
        me_indices = [i for i, pl in enumerate(row_players) if matched_rec[i] is None and pl.get("me")]
        if len(me_indices) == 1:
            matched_rec[me_indices[0]] = rplayers[local_indices[0]]
            used.add(local_indices[0])

    # 4. 槽位兜底：若尚有未匹配玩家且剩余录像玩家正好按 slot 对上（或只剩 1 对 1）
    unmatched_row = [i for i in range(n) if matched_rec[i] is None]
    unmatched_rec = [j for j in range(len(rplayers)) if j not in used]
    if len(unmatched_row) == 1 and len(unmatched_rec) == 1:
        matched_rec[unmatched_row[0]] = rplayers[unmatched_rec[0]]
        used.add(unmatched_rec[0])
    elif unmatched_row and unmatched_rec:
        by_slot = {rplayers[j].get("slot"): j for j in unmatched_rec if rplayers[j].get("slot")}
        for i in unmatched_row:
            j = by_slot.get(i + 1)
            if j is not None and j not in used:
                matched_rec[i] = rplayers[j]
                used.add(j)

    return [merge_player_loadouts(pl.get("loadout"), matched_rec[i]) for i, pl in enumerate(row_players)]
