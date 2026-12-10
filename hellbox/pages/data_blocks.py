"""
数据修改页的存档和写给游戏的文件：存档在 mod/data_blocks.json，游戏端由 mod/src/data_live.lua 每秒读取 data-live.txt。
"""
import copy
import json
from pathlib import Path

import paths
import places
import safe_write
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

COUNT = 8
FILE = Path(paths.MOD) / "data_blocks.json"
# 房间同步分享码最大长度：单键上限 1800，mod/src/hellbox_play.lua 支持最多 4 片分片发送（hellbox_cmod_code_1..4）
SYNC_CODE_MAX = 4 * 1800
GAME_DIR = Path(places.HB_DIR)
LIVE = GAME_DIR / "data-live.txt"
ACK = GAME_DIR / "data-live-ack.txt"
RACES = ("bugs", "cyborgs", "illuminates")
STRAT_CATS = ("blue", "red", "green", "vehicle", "yellow")

TYPES = [
    ("player", "绝地潜兵", "#8fd3c1", True),
    ("enemy", "怪物属性", "#c3a6e0", True),
    ("spawn", "出怪逻辑", "#e3b38c", True),
    ("weapon", "武器属性", "#a9bccf", True),
    ("strat_blue", "战略配备 · 蓝", "#7fa8e0", True),
    ("strat_red", "战略配备 · 红", "#ec7a60", True),
    ("strat_green", "战略配备 · 绿", "#86c98f", True),
    ("strat_vehicle", "战略配备 · 车辆", "#b5ada0", True),
    ("strat_yellow", "战略配备 · 黄", "#f6d469", True),
    ("world", "世界与地图", "#64b5f6", True),
    ("mechanics", "战场机制", "#4dd0e1", True),
    ("rules", "触发规则", "#ffb74d", True),
]
TYPE_NAME = {t: n for t, n, _c, _r in TYPES}
TYPE_COLOR = {t: c for t, _n, c, _r in TYPES}
READY = {t for t, _n, _c, r in TYPES if r}

is_dev_build = paths.is_dev_build
FULL = is_dev_build()
OPEN_KINDS = {t for t, *_ in TYPES} if FULL else {"enemy", "spawn"}
OPEN_GROUPS = {"player", "enemy", "weapon", "strat"} if FULL else {"enemy"}
SHOWN = [t for t in TYPES if t[0] in OPEN_KINDS]


# ---------------------------------------------------------------- 普通模式的滑条
CAP_VALUES = tuple(range(16, 301, 4)) + (-1,)
MULT_BIG = (0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 5.0, 10.0)
MULT_MID = (0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0)
MULT_SPEED = (0.5, 0.75, 1.0, 1.25, 1.5, 2.0)
PLAYER_SPEED = ["character_info.move_speed_jog", "character_info.move_speed_sprint_min",
                "character_info.move_speed_sprint_max", "character_info.move_speed_aim", "character_info.move_speed_carry",
                "character_info.move_speed_crawl"]
GOD_LABEL = {0: "关", 1: "加血无敌", 2: "真无敌"}
GOD_KEY = {0: "off", 1: "heal", 2: "true"}
SPREAD_LABEL = {0: "原版", 1: "小", 2: "中", 3: "大"}
SIMPLE = [
    ("player", "绝地潜兵", "#8fd3c1", "你自己（和本机 2P），联机时只管自己", [
        ("player.god", "无敌", (0, 1, 2), 0, ("player", "god"),
         "加血无敌：掉血马上补满、倒地马上站起来，但一下打掉太多血（重炮、自己的空袭）还是会死。"
         "真无敌：完全不掉血，掉出地图除外。只管你和本机 2P。"),
        ("player.hp", "血量", MULT_BIG, 1.0, ("player", ["health_info.health"]), "你的血条有多长，按原版 100 乘。"),
        ("player.speed", "移动速度", MULT_SPEED, 1.0, ("player", PLAYER_SPEED), "跑步、冲刺、瞄准、扛东西、匍匐一起按倍数乘。"),
        ("player.stamina", "冲刺体力", MULT_BIG, 1.0, ("player", ["character_info.sprint_stamina"]),
         "能一口气冲刺多久，按原版 5 秒乘。"),
    ]),
    ("enemy", "敌人", "#ec7a60", "三个种族一起改", [
        ("enemy.hp", "血量", MULT_BIG, 1.0, ("enemy", ["health_info.health"]),
         "所有敌人的生命值，按每只自己的原版数值乘。"),
        ("enemy.armor", "装甲", MULT_BIG, 1.0, ("enemy", ["health_info.armor_max", "health_info.armor_min"]),
         "正面、背面装甲一起按倍数乘。装甲高了，小口径打不动。"),
        ("enemy.speed", "移动速度", MULT_SPEED, 1.0, ("enemy", ["enemy_info.movement_speed"]), "敌人跑得多快。"),
        ("enemy.damage", "攻击伤害", MULT_BIG, 1.0, ("enemy", ["melee_info.power", "weapon_info.power"]),
         "近战和武器伤害一起按倍数乘。"),
        ("spawn.count", "敌人数量", (1, 2, 3, 4, 5), 1, ("spawn", "count"),
         "报复关每一波、每次警报、每支巡逻队来的怪按倍数多出。倍数开大时把下面的「场上上限」也拉大，"
         "不然超过上限的会拆成小包一点一点补。"),
        ("spawn.limit", "场上上限", CAP_VALUES, 16, ("spawn", "limit"),
         "场上同时最多几只敌人（活的和没消失的尸体一起算）。16 是游戏原版。往右拖 = 固定这么多：改过的报复关 / 警报"
         "按这个数整包下，比它大的拆成几包陆续来。最右边隔开的红格「破限」= 不设固定数，按每一波自动放开，最多 1000 只；"
         "几百只同时在场可能会卡。只有房主的设置管用。"),
        ("spawn.spread", "出生时散开", (0, 1, 2, 3), 0, ("spawn", "spread"),
         "一捆怪刷出来时站得多开。原版挤在中心几米内，几捆叠在一起；小 / 中 / 大 越来越开。"),
    ]),
    ("weapon", "武器", "#f6d469", "主武器、副武器、支援武器一起改", [
        ("weapon.damage", "伤害", MULT_BIG, 1.0, ("weapon", ["damage"]), "子弹、激光、电弧、爆炸伤害一起按倍数乘。"),
        ("weapon.firerate", "射速", MULT_MID, 1.0, ("weapon", ["firerate"]), "每分钟打多少发。"),
        ("weapon.magazine", "弹匣容量", MULT_BIG, 1.0, ("weapon", ["magazine"]), "一个弹匣装多少发。"),
        ("weapon.reserve", "备用弹匣", MULT_BIG, 1.0, ("weapon", ["reserve"]), "带多少个备用弹匣。原版是 0 的还是 0。"),
        ("weapon.reload", "换弹时间", MULT_MID, 1.0, ("weapon", ["reload"]), "换弹要多久。倍数小 = 换得快。"),
    ]),
    ("strat", "战略配备", "#86c98f", "所有战略配备一起改", [
        ("strat.cooldown", "冷却时间", MULT_MID, 1.0, ("strat", ["cooldown_time"]),
         "叫完一次要等多久才能再叫。倍数小 = 等得短。"),
        ("strat.activation", "呼叫时间", MULT_MID, 1.0, ("strat", ["activation_time"]), "信标落地到东西下来要多久。"),
        ("strat.uses", "使用次数", MULT_BIG, 1.0, ("strat", ["num_uses"]),
         "有次数限制的战略配备每局能叫几次。没有次数限制的不受影响。"),
    ]),
]
SIMPLE_ROWS = {r[0]: r for _g, _t, _c, _n, rows in SIMPLE for r in rows}
_ER = next(g[4] for g in SIMPLE if g[0] == "enemy")
HARD_GROUPS = [
    ("enemy", "怪物属性", "#ec7a60", "三个种族一起改", [r for r in _ER if r[0].startswith("enemy.")]),
    ("spawn", "出怪", "#e3b38c", "三个种族一起改", [r for r in _ER if r[0].startswith("spawn.")]),
]
HARD_ROWS = {r[0] for _g, _t, _c, _n, rows in HARD_GROUPS for r in rows}
SIMPLE_SHOWN = list(HARD_GROUPS)
SHOWN_ROWS = set(HARD_ROWS)


VEH_RACE = "cyborgs"
VEH_MODES = ("vanilla", "only", "none")

# ---------------------------------------------------------------- K-ON! 增强定制版
KON_TANK_CD_VALUES = (0, 4, 8, 12, 16, 24, 32, 60, 999, -1)
KON_TANK_CD_DEFAULT = 16
KON_PATROL_MODES = (
    ("vanilla", "原版"),
    ("alarm", "仅立即警报"),
    ("mid", "中距离榴弹"),
    ("far_flat", "远距离榴弹贴地"),
    ("far_arc", "远距离榴弹抛物线"),
    ("ultra_flat", "超远距离榴弹贴地"),
    ("ultra_arc", "超远距离榴弹抛物线"),
    ("melee", "仅近战（军团士兵）"),
)
KON_PATROL_KEYS = {k for k, _ in KON_PATROL_MODES}
KON_PATROL_LABEL = dict(KON_PATROL_MODES)

KON_DENSE_FIELDS = {
    "flocking_info.cohesion_factor": 0,
    "flocking_info.separation_radius": 1,
    "flocking_info.separation_factor": 999,
    "flocking_info.update_nearby_entities_interval": 0,
}

KON_TANK_BASE_FIELDS = {
    "enemy_info.movement_speed": 4,
    "enemy_info.rush_movement_speed": 5.5,
    "enemy_info.turn_speed": 0.8,
    "enemy_info.turret_turn_speed": 0.5,
    "enemy_info.turret_turn_cooldown": 1,
    "enemy_info.patrol_range": 40,
    "enemy_info.attack_range_shoot_min": 0,
    "enemy_info.attack_range_shoot_max": 80,
    "enemy_info.attack_range_shoot_preferred": 40,
    "enemy_info.spawn_amount": 35,
    "enemy_info.spawn_interval": 0.01,
}

KON_PATROL_COMMON = {
    "enemy_info.patrol_range": 24,
    "enemy_info.encounter_countdown_time": 0,
    **KON_DENSE_FIELDS,
}

KON_PATROL_PRESETS = {
    "alarm": {
        "enemy_info.movement_speed": 4.5,
        "enemy_info.power": 1,
        "enemy_info.attack_range_shoot_min": 6,
        "enemy_info.attack_range_shoot_max": 10,
        "enemy_info.z_direction": 0.87266,
        "enemy_info.aim_time": 1.3,
    },
    "mid": {
        "enemy_info.movement_speed": 5,
        "enemy_info.power": 1.4,
        "enemy_info.attack_range_shoot_min": 12,
        "enemy_info.attack_range_shoot_max": 16,
        "enemy_info.z_direction": 0.87266,
        "enemy_info.aim_time": 1.3,
    },
    "far_flat": {
        "enemy_info.movement_speed": 5,
        "enemy_info.power": 2.4,
        "enemy_info.attack_range_shoot_min": 18,
        "enemy_info.attack_range_shoot_max": 22,
        "enemy_info.z_direction": 0,
        "enemy_info.aim_time": 1.3,
    },
    "far_arc": {
        "enemy_info.movement_speed": 5,
        "enemy_info.power": 1.5,
        "enemy_info.attack_range_shoot_min": 18,
        "enemy_info.attack_range_shoot_max": 22,
        "enemy_info.z_direction": 0.87266,
        "enemy_info.aim_time": 1.3,
    },
    "ultra_flat": {
        "enemy_info.movement_speed": 5,
        "enemy_info.power": 2.4,
        "enemy_info.attack_range_shoot_min": 22,
        "enemy_info.attack_range_shoot_max": 28,
        "enemy_info.z_direction": 0,
        "enemy_info.aim_time": 1.3,
    },
    "ultra_arc": {
        "enemy_info.movement_speed": 5,
        "enemy_info.power": 1.7,
        "enemy_info.attack_range_shoot_min": 22,
        "enemy_info.attack_range_shoot_max": 28,
        "enemy_info.z_direction": 0.87266,
        "enemy_info.aim_time": 1.3,
    },
    "melee": {
        "enemy_info.movement_speed": 5,
        "enemy_info.turn_speed": 0.02,
        "enemy_info.attack_range_shoot_min": 0.85,
        "enemy_info.attack_range_shoot_max": 0,
        "melee_info.duration": 0.8,
    },
}


# ---------------------------------------------------------------- 虫族 / 光能者阵营增强（难度页）
ILLUMINATE_SHIELD_UNITS = (
    "illuminate_tripod",
    "illuminate_tripod_elite",
    "illuminate_hunter_elite",
    "illuminate_observer_elite",
    "illuminate_observer_obsidian",
    "illuminate_obelisk",
    "illuminate_illusionist",
    "illuminate_illusionist_assassinate",
)

# 每项：(key, race, name, values, default, units, path, mode, fmt_kind, help_text)
# mode: "set"（绝对值）| "mult"（按原值乘 *val）
# fmt_kind: "ratio" | "sec" | "tentacle" | "mult"
FACTION_SPECS = (
    # ---- 虫族（4 项）
    ("bug_rush_speed", "bugs", "冲锋虫冲锋速度", (8, 10, 12, 14, 16), 8,
     ("bug_tank", "bug_tank_heavy"), "enemy_info.rush_movement_speed", "set", "ratio",
     "冲锋虫和巨兽冲起来有多快。原版 8。"),
    ("bug_rush_turn", "bugs", "冲锋虫冲锋转向", (0.4, 0.8, 1.2, 1.6, 2.0), 0.4,
     ("bug_tank", "bug_tank_heavy"), "enemy_info.rush_turn_speed", "set", "ratio",
     "冲的过程中能拐多急。调高后侧闪很难躲开。"),
    ("bug_rush_cd", "bugs", "冲锋虫冲锋间隔", (6, 4, 3, 2, 1), 6,
     ("bug_tank", "bug_tank_heavy"), "enemy_info.rush_cooldown", "set", "sec",
     "冲完一次要等多久才能再冲。"),
    ("bug_impaler_tentacles", "bugs", "刺钉虫触手数量", (3, 4, 5, 6), 3,
     ("bug_impaler",), "enemy_info.burrow_num_tentacles", "set", "tentacle",
     "刺钉虫钻地后放出的触手数量。原版 3 根。"),
    # ---- 光能者（6 项）
    ("ill_wall_cd", "illuminates", "奥贝利斯盾墙间隔", (4, 3, 2, 1), 4,
     ("illuminate_obelisk",), "enemy_info.shield_wall_cooldown", "set", "sec",
     "奥贝利斯收起能量盾墙后，隔多久就能再立下一道。"),
    ("ill_tp_cd", "illuminates", "幻光与决策者瞬移", (2.0, 1.5, 1.0, 0.5), 2.0,
     ("illuminate_illusionist", "illuminate_illusionist_assassinate"), "enemy_info.teleport_cooldown", "set", "sec",
     "幻光大师和光能决策者两次瞬移之间隔多久。"),
    ("ill_avoid_cd", "illuminates", "学徒和光弃者闪避", (2.0, 1.5, 1.0, 0.5), 2.0,
     ("illuminate_apprentice", "illuminate_trickster"), "enemy_info.avoid_cooldown", "set", "sec",
     "光能学徒和光弃者躲避瞄准的侧闪冷却时间。"),
    ("ill_shoot_cd", "illuminates", "光能学徒扔光弹", (10, 8, 6, 4, 2), 10,
     ("illuminate_apprentice",), "enemy_info.shoot_cooldown", "set", "sec",
     "光能学徒两次扔光弹之间的间隔，越短压制越密。"),
    ("ill_shield_regen", "illuminates", "光能护盾更快回满", (1.0, 0.75, 0.5, 0.25), 1.0,
     ILLUMINATE_SHIELD_UNITS, "shield_info.shield_regen_delay", "mult", "mult",
     "所有带蓝盾的光能单位破盾后开始回盾的等待时间倍率，越小越快开始回盾。"),
    ("ill_confuse_cd", "illuminates", "决策者精神干扰间隔", (20, 12, 8, 5), 20,
     ("illuminate_illusionist_assassinate",), "enemy_info.confuse_cooldown", "set", "sec",
     "光能决策者释放范围精神干扰（操作反转）的间隔。"),
)
FACTION_BY_KEY = {s[0]: s for s in FACTION_SPECS}


def _match_step(val, values, default):
    try:
        fv = float(val)
    except (TypeError, ValueError):
        return default
    for opt in values:
        if abs(fv - float(opt)) < 1e-6:
            return opt
    return default


def faction_is_default(spec, val):
    return abs(float(val) - float(spec[4])) < 1e-6


def faction_val_label(spec, val):
    _key, _race, _name, _vals, default, _units, _path, _mode, fmt_kind, _help = spec
    is_def = abs(float(val) - float(default)) < 1e-6
    if fmt_kind == "ratio":
        if is_def:
            return tr("原版")
        return f"×{float(val) / float(default):g}"
    if fmt_kind == "mult":
        base = f"×{float(val):g}"
        return T("原版 {0}", base) if is_def else base
    if fmt_kind == "sec":
        s = f"{float(val):g}"
        return T("原版 {0} 秒", s) if is_def else T("{0} 秒", s)
    if fmt_kind == "tentacle":
        n = int(val)
        return T("原版 {0} 根", n) if is_def else T("{0} 根", n)
    return str(val)


def faction_active_counts(k):
    k = clean_kon(k)
    bugs = sum(1 for s in FACTION_SPECS if s[1] == "bugs" and not faction_is_default(s, k[s[0]]))
    ills = sum(1 for s in FACTION_SPECS if s[1] == "illuminates" and not faction_is_default(s, k[s[0]]))
    cyb = int(bool(k["tank"])) + int(bool(k["tank_base"])) + int(k["patrol"] != "vanilla")
    return {"bugs": bugs, "cyborgs": cyb, "illuminates": ills}


def kon_tank_cd_label(val, mark=" 默认"):
    v = int(val)
    if v == -1:
        return tr("不释放")
    if v == 999:
        return tr("仅一次")
    if v == 0:
        return tr("无间隔")
    base = T("{0}秒", v)
    return base + (tr(mark) if v == KON_TANK_CD_DEFAULT else "")


def clean_kon(k):
    k = k if isinstance(k, dict) else {}
    try:
        cd = int(k.get("tank_cd"))
    except (TypeError, ValueError):
        cd = KON_TANK_CD_DEFAULT
    if cd not in KON_TANK_CD_VALUES:
        cd = KON_TANK_CD_DEFAULT
    patrol = k.get("patrol") if k.get("patrol") in KON_PATROL_KEYS else "vanilla"
    out = {
        "tank": bool(k.get("tank")),
        "tank_cd": cd,
        "tank_base": bool(k.get("tank_base")),
        "patrol": patrol,
        "dense": bool(k.get("dense")),
    }
    for spec in FACTION_SPECS:
        key, _race, _name, values, default = spec[:5]
        out[key] = _match_step(k.get(key, default), values, default)
    return out


def has_kon(data):
    k = clean_kon((data or {}).get("kon"))
    if k["tank"] or k["tank_base"] or k["patrol"] != "vanilla" or k["dense"]:
        return True
    return any(not faction_is_default(s, k[s[0]]) for s in FACTION_SPECS)


def _with_kon_enemy(d, data):
    d = copy.deepcopy(d or {})
    k = clean_kon((data or {}).get("kon"))
    active_factions = [s for s in FACTION_SPECS if not faction_is_default(s, k[s[0]])]
    if not (k["dense"] or k["tank"] or k["patrol"] != "vanilla" or active_factions):
        return d
    ov = copy.deepcopy(d.get("ov") or {})
    if k["dense"]:
        all_f = ov.setdefault("all", {})
        for path, val in KON_DENSE_FIELDS.items():
            all_f.setdefault(path, val)
    if k["tank"]:
        ifv = ov.setdefault("cyborg_ifv", {})
        for path, val in KON_TANK_BASE_FIELDS.items():
            ifv[path] = val
        cd = k["tank_cd"]
        if cd == -1:
            ifv["enemy_info.rush_distance"] = 4000
        elif cd == 999:
            ifv["enemy_info.spawn_group_cooldown"] = 999
            ifv["enemy_info.rush_distance"] = 0
        elif cd == 0:
            ifv["enemy_info.spawn_group_cooldown"] = 0
            ifv["enemy_info.rush_distance"] = 0
        else:
            ifv["enemy_info.spawn_group_cooldown"] = max(0, cd - 1)
            ifv["enemy_info.rush_distance"] = 0
    if k["patrol"] != "vanilla":
        preset = KON_PATROL_PRESETS.get(k["patrol"]) or {}
        units = ("cyborg_soldier_shield",) if k["patrol"] == "melee" else (
            "cyborg_soldier_grenadelauncher", "cyborg_soldier_shield"
        )
        for u in units:
            uf = ov.setdefault(u, {})
            for path, val in KON_PATROL_COMMON.items():
                uf[path] = val
            for path, val in preset.items():
                uf[path] = val
    for spec in active_factions:
        key, _race, _name, _vals, _def, units, path, mode, _fmt, _help = spec
        val = k[key]
        written = f"*{float(val):g}" if mode == "mult" else val
        for u in units:
            ov.setdefault(u, {})[path] = written
    d["ov"] = ov
    return d


def clean_veh(v):
    v = v if isinstance(v, dict) else {}
    mode = v.get("mode") if v.get("mode") in VEH_MODES else "vanilla"
    sel = {k: 1 for k in (v.get("sel") or {}) if isinstance(k, str) and k.startswith("characters/")}
    try:
        count = int(v.get("count") or 0)
    except (TypeError, ValueError):
        count = 0
    return {"mode": mode, "sel": sel, "count": count if 1 <= count <= 50 else 0}


def simple_veh(data):
    v = clean_veh(data.get("veh"))
    if v["mode"] == "only" and not v["sel"]:
        v["mode"] = "vanilla"
    if v["mode"] == "none":
        v["count"] = 0
    if v["mode"] == "vanilla" and not v["count"]:
        return None
    return v


def shown_simple(data):
    return {k: v for k, v in (data.get("simple") or {}).items() if k in HARD_ROWS}


def effective(data):
    out = dict(data)
    out["live"] = {k: (v if k in OPEN_KINDS else None) for k, v in (data.get("live") or {}).items()}
    out["simple"] = shown_simple(data)
    out["veh"] = clean_veh(data.get("veh"))
    out["kon"] = clean_kon(data.get("kon"))
    return out


def blank():
    return {"version": 1, "seq": 0, "blocks": {t: [None] * COUNT for t, *_ in TYPES},
            "live": {t: None for t, *_ in TYPES}, "simple": {}, "veh": clean_veh(None),
            "kon": clean_kon(None), "mods": {}, "bindings": [], "drop_strats": []}


def load():
    try:
        data = json.loads(FILE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        data = {}
    out = blank()
    if not isinstance(data, dict):
        return out
    out["seq"] = int(data.get("seq") or 0)
    for t, *_ in TYPES:
        cells = (data.get("blocks") or {}).get(t)
        if isinstance(cells, list):
            cells = [c if isinstance(c, dict) and isinstance(c.get("name"), str) else None for c in cells[:COUNT]]
            out["blocks"][t] = cells + [None] * (COUNT - len(cells))
        live = (data.get("live") or {}).get(t)
        if isinstance(live, int) and 0 <= live < COUNT and out["blocks"][t][live]:
            out["live"][t] = live
    for key, val in (data.get("simple") or {}).items():
        row = SIMPLE_ROWS.get(key)
        if row and isinstance(val, (int, float)) and val in row[2] and val != row[3]:
            out["simple"][key] = val
    out["veh"] = clean_veh(data.get("veh"))
    out["kon"] = clean_kon(data.get("kon"))
    from pages import custom_modifiers as cm
    from pages import mod_registry as mr
    out["mods"], out["bindings"], _notes = mr.fold_all_players_bindings(data.get("mods"), data.get("bindings"))
    out["drop_strats"] = cm.clean_drop_strats(data.get("drop_strats"))
    return out


def simple_adds(data, group):
    out = {}
    for key, val in (data.get("simple") or {}).items():
        row = SIMPLE_ROWS.get(key)
        if row and row[4][0] == group and isinstance(row[4][1], list):
            for path in row[4][1]:
                out[path] = out.get(path, 1.0) * float(val)
    return out


def _with_common(d, adds):
    d = copy.deepcopy(d or {})
    if adds:
        common = dict(d.get("common") or {})
        for path, m in adds.items():
            common[path] = float(common.get(path, 1.0)) * m
        d["common"] = common
    return d


def _with_spawn(rd, data, race=None):
    simple = data.get("simple") or {}
    count, spread = int(simple.get("spawn.count") or 1), int(simple.get("spawn.spread") or 0)
    limit = int(simple.get("spawn.limit") or 16)
    rd = copy.deepcopy(rd or {})
    rd.pop("veh", None)  # 2026-11-28 用户：出怪块里的载具放兵删了，以前存的不再生效；只认普通模式卡片
    if limit != 16 and not rd.get("cap"):
        rd["cap"] = limit
    sv = simple_veh(data)
    kon = clean_kon(data.get("kon"))
    if race == VEH_RACE and kon["tank_base"]:
        rd["ifv_base"] = 1
    if race == VEH_RACE and sv and not kon["tank"]:
        rd["veh"] = copy.deepcopy(sv)
    if count <= 1 and not spread:
        return rd
    src = rd.setdefault("src", {})
    for s in ("g", "a", "p"):
        e = src.setdefault(s, {})
        if count > 1 and (e.get("mode") or "vanilla") == "vanilla":
            e["mode"], e["mult"] = "mult", count
    if spread and not rd.get("spread"):
        rd["spread"] = spread
    return rd


def simple_summary(data):
    parts = []
    for key, val in shown_simple(data).items():
        row = SIMPLE_ROWS.get(key)
        if row:
            parts.append(T("{0} {1}", tr(row[1]), simple_label(row, val)))
    sv = simple_veh(data)
    kon = clean_kon(data.get("kon"))
    if sv and not kon["tank"]:
        parts.append(tr("坦克屁股出兵改过"))
    if kon["tank"]:
        parts.append(T("坦克出兵增强（{0}）", kon_tank_cd_label(kon["tank_cd"], "")))
    if kon["tank_base"]:
        parts.append(tr("增加坦克基数"))
    if kon["patrol"] != "vanilla":
        parts.append(T("班长和军团：{0}", tr(KON_PATROL_LABEL.get(kon["patrol"], kon["patrol"]))))
    if kon["dense"]:
        parts.append(tr("敌人可更密集"))
    return tr("、").join(parts)


def simple_label(row, val, mark="（原版）"):
    if row[0] == "player.god":
        base = tr(GOD_LABEL.get(int(val), "关"))
    elif row[0] == "spawn.limit":
        if int(val) < 0:
            return tr("破限")
        base = T("{0} 只", int(val))
    elif row[0] == "spawn.spread":
        base = tr(SPREAD_LABEL.get(int(val), "原版"))
        mark = "" if val == row[3] else mark
    else:
        base = f"×{val:g}"
    return base + (tr(mark) if val == row[3] else "")


def save(data):
    from pages import mod_registry as mr
    to_save = dict(data)
    to_save["mods"], to_save["bindings"], _notes = mr.fold_all_players_bindings(data.get("mods"), data.get("bindings"))
    safe_write.write_text(FILE, json.dumps(to_save, ensure_ascii=False, indent=1), crlf=True)


# ---------------------------------------------------------------- 块 -> 命令
def enemy_command(d):
    d = d or {}
    common = ",".join(f"{p}*{float(m):g}" for p, m in sorted((d.get("common") or {}).items())
                      if abs(float(m) - 1.0) > 1e-9)
    sets = []
    for name, fields in sorted((d.get("ov") or {}).items()):
        for path, val in sorted(fields.items()):
            val = str(val)
            sets.append(f"{name}.{path}{val}" if val.startswith("*") else f"{name}.{path}={val}")
    if not common and not sets:
        return "reset"
    return f"common={common};set={','.join(sets)}"


def _merge_dict_block(base, extra):
    if not extra:
        return base
    out = copy.deepcopy(base or {})
    if extra.get("common"):
        c = out.setdefault("common", {})
        for k, v in extra["common"].items():
            c[k] = float(c.get(k, 1.0)) * float(v)
    if extra.get("ov"):
        ov = out.setdefault("ov", {})
        for u, fs in extra["ov"].items():
            uf = ov.setdefault(u, {})
            for k, v in fs.items():
                uf[k] = v
    if extra.get("god") == "true" or (extra.get("god") == "heal" and out.get("god") != "true"):
        out["god"] = extra["god"]
    return out


def live_text(data, custom_merged=None, custom_sync_code=None, custom_cards_sync=None):
    from pages import custom_modifiers as cm
    from pages import spawn
    lines = ["HBDATA1", f"seq={data['seq']}"]
    data = effective(data)
    if custom_merged is None:
        custom_merged = cm.active_merged()

    def cell_data(kind):
        i = data["live"].get(kind)
        cell = data["blocks"][kind][i] if i is not None else None
        return (cell or {}).get("data") or {}

    from pages.player_editor import player_command
    pd = _with_common(cell_data("player"), simple_adds(data, "player"))
    god = GOD_KEY.get(int((data.get("simple") or {}).get("player.god") or 0), "off")
    if god != "off":
        pd["god"] = god
    pd = _merge_dict_block(pd, custom_merged.get("player"))
    lines.append("player=" + player_command(pd))

    en = _with_kon_enemy(_with_common(cell_data("enemy"), simple_adds(data, "enemy")), data)
    en = _merge_dict_block(en, custom_merged.get("enemy"))
    lines.append("params=" + enemy_command(en))

    sp = cell_data("spawn")
    cm_sp = custom_merged.get("spawn") or {}
    for race in RACES:
        base_rd = sp.get(race)
        if race in cm_sp:
            base_rd = copy.deepcopy(cm_sp[race])
        rd = _with_spawn(base_rd, data, race)
        lines.append(f"spawn.{race}=" + (spawn.race_command(rd, race) if rd else "reset"))

    from pages.weapon_editor import weapon_command
    wp = _merge_dict_block(_with_common(cell_data("weapon"), simple_adds(data, "weapon")), custom_merged.get("weapon"))
    lines.append("weapon=" + weapon_command(wp))

    from pages import strat_editor
    for c in STRAT_CATS:
        d = _with_common(cell_data("strat_" + c), simple_adds(data, "strat"))
        d = _merge_dict_block(d, custom_merged.get("strat_" + c))
        lines.append(f"strat.{c}=" + strat_editor.strat_command(d, c))

    # V1.20.0 第 2 层战场机制、世界与地图规则、第 3 层 ECA 触发规则
    mech_base = cm.clean_mech(cell_data("mechanics"))
    for k, v in (custom_merged.get("mechanics") or {}).items():
        mech_base[k] = v
    boots_mech = None
    if mech_base.get("boots_on"):
        boots_mech = {
            "boots_on": True,
            "boots_stamina": mech_base.get("boots_stamina", True),
            "boots_dmg_taken": mech_base.get("boots_dmg_taken", 1.5),
        }
    mech_base["boots_on"] = False
    mech_base["boots_stamina"] = True
    mech_base["boots_dmg_taken"] = 1.5
    lines.append("mech=" + cm.mech_command(mech_base))

    world_base = cm.clean_world(cell_data("world"))
    for k, v in (custom_merged.get("world") or {}).items():
        world_base[k] = v
    lines.append("world=" + cm.world_command(world_base))

    # V1.20.0 永久 ID 特性卡片层（合并开发者页特性卡片 + 玩法页导入的自定义修正参数）
    from pages import mod_registry as mr
    mods_acc = mr.clean_mods(data.get("mods"))
    for k, v in (custom_merged.get("mods") or {}).items():
        mods_acc[k] = v
    raw_bindings = list(data.get("bindings") or []) + list(custom_merged.get("bindings") or [])
    mods_folded, bindings_folded, _notes = mr.fold_all_players_bindings(
        mods_acc, raw_bindings, prefer_last=True, mech=boots_mech
    )
    mods_cmd = mr.mods_command(mods_folded)
    from pages import custom_perks_spec as cps
    extra_parts = []
    cperks_cmd = cps.custom_perks_command(custom_merged.get("custom_perks"))
    if cperks_cmd:
        extra_parts.append("hb_cperks=" + cperks_cmd)
    cweps_cmd = cps.weapon_mods_command(custom_merged.get("weapon_mods"))
    if cweps_cmd:
        extra_parts.append("hb_cweps=" + cweps_cmd)
    from pages import n12_packs_spec as n12s
    epacks_cmd = n12s.n12_packs_command(custom_merged.get("n12_packs"))
    if epacks_cmd:
        extra_parts.append("hb_epacks=" + epacks_cmd)
    # 超级地球支援自选战备（合并工坊与玩法页启用卡：任一方开启 drop_on 且配置了自选列表即下发，游戏端按房主等级与解锁核对）
    drop_active = bool(mech_base.get("drop_on")) or bool(mods_folded.get("drop_on"))
    if drop_active:
        drop_pool_eff = mods_folded.get("drop_pool") if mods_folded.get("drop_on") else mech_base.get("drop_pool")
        ds_custom = cm.clean_drop_strats(custom_merged.get("drop_strats"))
        ds_ws = cm.clean_drop_strats(data.get("drop_strats")) if drop_pool_eff == "custom" else []
        ds_eff = ds_custom or ds_ws
        if ds_eff:
            extra_parts.append("drop_strats=" + cm.drop_strats_command(ds_eff))
    if extra_parts:
        mods_cmd = ";".join(extra_parts) if mods_cmd == "reset" else (mods_cmd + ";" + ";".join(extra_parts))
    lines.append("mods=" + mods_cmd)
    lines.append("bindings=" + mr.bindings_command(bindings_folded, prefer_last=True))

    rules_all = list(cm.clean_rules(cell_data("rules"))) + list(cm.clean_rules(custom_merged.get("rules"), limit=cm.MAX_RULES * 2))
    lines.append("rules=" + cm.rules_command(rules_all, limit=cm.MAX_RULES * 2))

    if custom_sync_code is None:
        sync_payload = cm.merge_payloads([cm.snapshot_from_data(data), custom_merged or {}])
        if sync_payload:
            try:
                c = cm.encode_code(sync_payload, None, fmt="short", include_meta=False)
                custom_sync_code = c if len(c) <= SYNC_CODE_MAX else ""
            except Exception:
                custom_sync_code = ""
        else:
            custom_sync_code = ""
    lines.append("cmod_sync=" + (custom_sync_code or ""))
    if custom_cards_sync is None:
        try:
            custom_cards_sync = cm.active_cards_sync()
        except Exception:
            custom_cards_sync = ""
    lines.append("cmod_cards=" + (custom_cards_sync or ""))
    return "\n".join(lines) + "\n"


def _read_live_meta():
    """读取当前 data-live.txt 的 seq 和是否为客机临时镜像。"""
    seq = 0
    mirror = False
    try:
        text = LIVE.read_text(encoding="utf-8")
    except OSError:
        return seq, mirror
    for line in text.splitlines():
        k, _, v = line.partition("=")
        ks = k.strip()
        if ks == "seq":
            try:
                seq = int(v.strip())
            except ValueError:
                pass
        elif ks == "guest_mirror":
            mirror = v.strip() == "1"
    return seq, mirror


def is_guest_mirror_live():
    return _read_live_meta()[1]


def write_live(data, custom_merged=None):
    cur_seq, _ = _read_live_meta()
    data["seq"] = max(int(data.get("seq") or 0), cur_seq) + 1
    GAME_DIR.mkdir(parents=True, exist_ok=True)
    safe_write.write_text(LIVE, live_text(data, custom_merged=custom_merged), crlf=True)
    save(data)


def write_guest_live(host_payload, host_code="", host_cards_raw=""):
    """客机自动跟随房主自定义修正参数：仅写临时 data-live.txt，绝不改写本地 data_blocks.json 与 custom_modifiers.json。"""
    cur_seq, _ = _read_live_meta()
    base = blank()
    base["seq"] = max(cur_seq, int(load().get("seq") or 0)) + 1
    code = (host_code or "").strip() or None
    text = live_text(
        base,
        custom_merged=host_payload or {},
        custom_sync_code=code,
        custom_cards_sync=host_cards_raw or "",
    )
    text = text + "guest_mirror=1\n"
    GAME_DIR.mkdir(parents=True, exist_ok=True)
    safe_write.write_text(LIVE, text, crlf=True)


def sync_live_from_disk():
    """供玩法页切换自定义修正参数时调用，立即重写 data-live.txt。"""
    data = load()
    write_live(data)
    return data


def _strip_seq_lines(text):
    return "\n".join(
        line.rstrip("\r") for line in (text or "").splitlines()
        if not line.strip().startswith("seq=")
    )


def is_live_stale():
    """判断共享 data-live.txt 是否与本目录当前配置不一致（切新版本目录、残留客机镜像或尚未写出）。"""
    want = live_text(load())
    try:
        cur = LIVE.read_text(encoding="utf-8")
    except OSError:
        return True
    return _strip_seq_lines(cur) != _strip_seq_lines(want)


def read_ack():
    try:
        text = ACK.read_text(encoding="utf-8")
    except (OSError, ValueError):
        return {}
    out = {}
    for line in text.splitlines():
        k, _, v = line.partition("=")
        if k:
            out[k.strip()] = v.strip()
    return out


# ---------------------------------------------------------------- 方块上的一句话
def enemy_summary(d):
    d = d or {}
    n_common = len([m for m in (d.get("common") or {}).values() if abs(float(m) - 1.0) > 1e-9])
    n_units = len([f for f in (d.get("ov") or {}).values() if f])
    n_rows = sum(len(f) for f in (d.get("ov") or {}).values())
    parts = []
    if n_common:
        parts.append(T("全体 {0} 项", n_common))
    if n_units:
        parts.append(T("{0} 只怪 {1} 项", n_units, n_rows))
    return tr("，").join(parts) or tr("全原版")


def spawn_summary(d):
    from pages import spawn
    zh = {"bugs": "虫", "cyborgs": "生", "illuminates": "光"}
    parts = []
    for race in RACES:
        s = spawn.summary((d or {}).get(race))
        if s:
            parts.append(tr(zh[race]) + tr("：") + "/".join(s))
    return tr("；").join(parts) or tr("全原版")


def summary(kind, cell):
    if not cell:
        return ""
    if kind == "enemy":
        return enemy_summary(cell.get("data"))
    if kind == "player":
        from pages.player_editor import summary as player_summary
        return player_summary(cell.get("data"))
    if kind == "spawn":
        return spawn_summary(cell.get("data"))
    if kind == "weapon":
        from pages.weapon_editor import summary as weapon_summary
        return weapon_summary(cell.get("data"))
    if kind.startswith("strat_"):
        from pages import strat_editor
        return strat_editor.summary(cell.get("data"))
    if kind == "world":
        from pages import custom_modifiers as cm
        return cm.world_summary(cell.get("data"))
    if kind == "mechanics":
        from pages import custom_modifiers as cm
        return cm.mech_summary(cell.get("data"))
    if kind == "rules":
        from pages import custom_modifiers as cm
        return cm.rules_summary(cell.get("data"))
    return ""
