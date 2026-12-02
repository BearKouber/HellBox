"""
「玩法」页的配装块：房主为六格各选固定 / 自由 / 随机，可存成块，存在 mod/loadout_blocks.json。
"""
import json
import os

import paths

HB_DIR = os.path.join(os.environ.get("APPDATA", ""), "Arrowhead", "Helldivers", "hellbox")
RULE = os.path.join(HB_DIR, "host-loadout.txt")
STATUS = os.path.join(HB_DIR, "host-loadout-status.txt")
ITEMS = os.path.join(HB_DIR, "loadout-items.json")
BUILTIN = os.path.join(paths.ROOT, "ai", "loadout_items.json")

SLOTS = ("perk", "primary", "sidearm", "grenade", "s5", "s6", "s7", "s8")
BASE_SLOTS = ("perk", "primary", "s5", "s6", "s7", "s8")
RANDOM = "?"
BLOCKS = os.path.join(paths.MOD, "loadout_blocks.json")
BLOCK_MAX = 20
STATIC = {"stratagem_metaldetector", "stratagem_hellbomb", "stratagem_emergency_beacon", "stratagem_reinforce"}

SPLIT_PERKS = {
    "perk_revolver_sidearm", "perk_flamepistol_sidearm", "perk_plasmapistol_sidearm",
    "perk_grenade_incendiary", "perk_grenade_stun", "perk_grenade_smoke",
}
EXTRA_PERKS = [
    ("perk_reload_master", "装填大师", "Reload Master"),
    ("perk_driver_license", "机动车驾驶证", "Vehicle License"),
    ("perk_mysterious", "静默协议", "Silent Protocol"),
    ("perk_fortress_core", "阵地核心", "Fortress Core"),
    ("perk_scavenger", "拾荒者", "Scavenger"),
    ("perk_orbital_authority", "轨道火力权限", "Orbital Authority"),
]
EXTRA_PERK_KEYS = {k for k, _zh, _en in EXTRA_PERKS}
SIDEARMS = [
    ("weapon_pistol", "P2“和平制造者”", "P-2 'Peacemaker'"),
    ("perk_revolver_sidearm", "P6“神枪手”", "P-6 'Gunslinger'"),
    ("perk_flamepistol_sidearm", "FLAM24“烈焰”", "FLAM-24 'Pyro'"),
    ("perk_plasmapistol_sidearm", "PLAS3“焦痕”", "PLAS-3 'Singe'"),
    ("weapon_saber", "军刀", "Saber"),
]
GRENADES = [
    ("grenade_frag", "破片手雷", "Frag Grenades"),
    ("perk_grenade_incendiary", "燃烧弹", "Incendiary Grenades"),
    ("perk_grenade_stun", "晕眩弹", "Stun Grenades"),
    ("perk_grenade_smoke", "烟雾弹", "Smoke Grenades"),
]
FREE_ITEMS = {
    "weapon_pistol", "weapon_saber", "grenade_frag",
    "perk_reload_master", "perk_driver_license", "perk_mysterious",
    "perk_fortress_core", "perk_scavenger", "perk_orbital_authority",
}


def default():
    return {"on": "1", **{k: "" for k in SLOTS}, **{"name." + k: "" for k in SLOTS}}


def load():
    cfg = default()
    try:
        with open(RULE, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return cfg
    if text.startswith("HBLO1"):
        for line in text.splitlines()[1:]:
            k, _, v = line.partition("=")
            if k in cfg:
                cfg[k] = v.strip()
    # 2026-11-29 用户定：玩法默认一直开着、不能关；旧设置里存的「关」改成开着并清空六格（= 不限制）
    if cfg["on"] != "1":
        cfg["on"] = "1"
        for k in SLOTS:
            cfg[k] = ""
            cfg["name." + k] = ""
        cfg["_was_off"] = "1"
    return cfg


def save(cfg):
    os.makedirs(HB_DIR, exist_ok=True)
    keys = ["on", *SLOTS, *("name." + k for k in SLOTS)]
    text = "HBLO1\n" + "".join(f"{k}={cfg.get(k, '')}\n" for k in keys)
    tmp = RULE + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(tmp, RULE)


def locked_count(cfg, slots=SLOTS):
    return sum(1 for k in slots if cfg.get(k))


def counts(values):
    vals = list(values)
    return sum(1 for v in vals if v and v != RANDOM), sum(1 for v in vals if v == RANDOM)


def mode_of(value):
    return "random" if value == RANDOM else "fixed" if value else "free"


# ---------------------------------------------------------------- 存好的配装块
def load_blocks():
    try:
        with open(BLOCKS, encoding="utf-8") as f:
            d = json.load(f)
        out = []
        for b in d.get("blocks") or []:
            if isinstance(b, dict) and isinstance(b.get("name"), str) and b["name"].strip():
                slots = b.get("slots") or {}
                out.append({"name": b["name"].strip(), "slots": {k: str(slots.get(k) or "") for k in SLOTS},
                            "names": {k: str((b.get("names") or {}).get(k) or "") for k in SLOTS}})
        return out[:BLOCK_MAX]
    except (OSError, ValueError, TypeError, AttributeError):
        return []


def save_blocks(blocks):
    os.makedirs(os.path.dirname(BLOCKS), exist_ok=True)
    tmp = BLOCKS + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"version": 1, "blocks": blocks[:BLOCK_MAX]}, f, ensure_ascii=False, indent=1)
    os.replace(tmp, BLOCKS)


def read_status():
    try:
        with open(STATUS, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return {}
    return dict(line.split("=", 1) for line in lines if "=" in line)


def items_from_feed(st):
    def pairs(rows, skip=()):
        return [(r["key"], r["name"]) for r in rows if r["key"] and r["key"] not in skip]
    return {"perk": pairs(st.get("perks") or []), "primary": pairs(st.get("weapons") or []),
            "strat": pairs(st.get("strats") or [], STATIC), "loadout": st.get("loadout")}


def save_items(items):
    if not (items["perk"] and items["primary"] and items["strat"]):
        return
    os.makedirs(HB_DIR, exist_ok=True)
    tmp = ITEMS + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False)
    os.replace(tmp, ITEMS)


def builtin_items():
    try:
        with open(BUILTIN, encoding="utf-8") as f:
            d = json.load(f)
        try:
            from i18n import is_en
            en = is_en()
        except ImportError:
            en = False
        out = {k: [(r[0], r[2] if en else r[1]) for r in d.get(k) or []] for k in ("perk", "primary", "strat")}
    except (OSError, ValueError, TypeError, IndexError):
        return None
    return out if all(out.values()) else None


def _lang_pairs(rows):
    try:
        from i18n import is_en
        en = is_en()
    except ImportError:
        en = False
    return [(r[0], r[2] if en else r[1]) for r in rows]


def extra_pools():
    return {
        "sidearm": _lang_pairs(SIDEARMS),
        "grenade": _lang_pairs(GRENADES),
        "extra_perk": _lang_pairs(EXTRA_PERKS),
    }


def load_items():
    extras = extra_pools()
    b = builtin_items()
    if b:
        return b | extras | {"loadout": None}
    try:
        with open(ITEMS, encoding="utf-8") as f:
            d = json.load(f)
        return {k: [tuple(p) for p in d.get(k) or []] for k in ("perk", "primary", "strat")} | extras | {"loadout": d.get("loadout")}
    except (OSError, ValueError, TypeError):
        return {"perk": [], "primary": [], "strat": [], "loadout": None} | extras


def kind_of(slot):
    return slot if slot in ("perk", "primary", "sidearm", "grenade") else "strat"
