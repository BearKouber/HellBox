"""N12～N15 快捷配怪（巡逻固定+随机池 & 警报/报复波次分组）唯一正本。

本模块遵循单一数据源契约：
- P:\\Claude\\HellBox 为权威正本，零 Qt 依赖，纯标准库实现；
- P:\\Bot\\hellbox-hub 通过 tools/sync_codec.py 直接同步复用；
- 单位编号 idx 永久稳定，用于分享码节位 20 与 data-live.txt hb_epacks= 紧凑编码。
"""
from __future__ import annotations

import copy
from typing import Any

RACES = ("bugs", "cyborgs", "illuminates")
RACE_CODE = {"bugs": "b", "cyborgs": "c", "illuminates": "i"}
CODE_RACE = {"b": "bugs", "c": "cyborgs", "i": "illuminates"}
RACE_ZH = {"bugs": "虫族", "cyborgs": "生化人", "illuminates": "光能者"}
DIFFS = ("12", "13", "14", "15")
SCOPES = ("both", "a", "g")
SCOPE_CODE = {"both": "b", "a": "a", "g": "g"}
CODE_SCOPE = {"b": "both", "a": "a", "g": "g"}
SCOPE_ZH = {"both": "警报 + 报复", "a": "仅正常关卡警报", "g": "仅报复打击"}

MAX_FIXED_TYPES = 6
MAX_FIXED_COUNT = 10
MAX_RAND_COUNT = 12
MAX_WAVES_PER_DIFF = 12
MAX_WAVE_UNIT_TYPES = 6
MAX_WAVE_UNIT_COUNT = 15

WAVE_TIERS = (
    {"tier": 0, "label": "轻", "cost": 5},
    {"tier": 1, "label": "中", "cost": 11},
    {"tier": 2, "label": "重", "cost": 18},
)
WAVE_TIER_LABEL = {0: "轻", 1: "中", 2: "重"}

# 永久稳定单位表（经原版 EnemyGroupSettings 核实的全服役非 Boss 单位，idx 永不复用）
UNITS_BY_RACE: dict[str, list[dict[str, Any]]] = {
    "bugs": [
        {"idx": 0, "path": "bug_scout/bug_scout", "zh": "侦察虫", "heavy": False, "leader": False},
        {"idx": 1, "path": "bug_scout_jumping/bug_scout_jumping", "zh": "弹跳虫", "heavy": False, "leader": False},
        {"idx": 2, "path": "bug_stalker/bug_stalker", "zh": "潜行虫", "heavy": False, "leader": False},
        {"idx": 3, "path": "bug_hls/bug_hls", "zh": "黑暗影者", "heavy": False, "leader": False},
        {"idx": 4, "path": "bug_warrior/bug_warrior", "zh": "虫族战士", "heavy": False, "leader": False},
        {"idx": 5, "path": "bug_warrior/bug_warrior_elite", "zh": "精英战士", "heavy": False, "leader": False},
        {"idx": 6, "path": "bug_warrior/bug_warrior_commander", "zh": "虫族指挥官", "heavy": False, "leader": True},
        {"idx": 7, "path": "bug_impaler/bug_impaler", "zh": "刺钉虫", "heavy": False, "leader": False},
        {"idx": 8, "path": "bug_tank/bug_tank", "zh": "坦克虫", "heavy": True, "leader": False},
        {"idx": 9, "path": "bug_tank/bug_tank_heavy", "zh": "巨兽", "heavy": True, "leader": False},
    ],
    "cyborgs": [
        {"idx": 0, "path": "cyborg_initiate/cyborg_initiate", "zh": "新兵", "heavy": False, "leader": False},
        {"idx": 1, "path": "cyborg_initiate/cyborg_initiate_elite", "zh": "精英新兵", "heavy": False, "leader": False},
        {"idx": 2, "path": "cyborg_soldier/cyborg_soldier", "zh": "军团士兵", "heavy": False, "leader": False},
        {"idx": 3, "path": "cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher", "zh": "榴弹兵", "heavy": False, "leader": False},
        {"idx": 4, "path": "cyborg_soldier_cannon/cyborg_soldier_cannon", "zh": "加农炮兵", "heavy": False, "leader": False},
        {"idx": 5, "path": "cyborg_soldier_shield/cyborg_soldier_shield", "zh": "带盾军团士兵", "heavy": False, "leader": False},
        {"idx": 6, "path": "cyborg_dog/cyborg_dog_01", "zh": "机械猎犬", "heavy": False, "leader": False},
        {"idx": 7, "path": "cyborg_berserker/cyborg_berserker", "zh": "狂战士", "heavy": False, "leader": False},
        {"idx": 8, "path": "cyborg_berserker/cyborg_berserker_elite", "zh": "屠夫", "heavy": False, "leader": False},
        {"idx": 9, "path": "cyborg_hulk/cyborg_hulk", "zh": "巨型者", "heavy": False, "leader": True},
        {"idx": 10, "path": "cyborg_hulk_assassinate/cyborg_hulk_assassinate", "zh": "生化首领", "heavy": True, "leader": False},
        {"idx": 11, "path": "cyborg_ifv/cyborg_ifv", "zh": "步兵战车", "heavy": True, "leader": False},
    ],
    "illuminates": [
        {"idx": 0, "path": "illuminate_observer/illuminate_observer", "zh": "观测者", "heavy": False, "leader": False},
        {"idx": 1, "path": "illuminate_observer/illuminate_observer_elite", "zh": "精英观测者", "heavy": False, "leader": False},
        {"idx": 2, "path": "illuminate_observer/illuminate_observer_obsidian", "zh": "黑曜石观测者", "heavy": False, "leader": False},
        {"idx": 3, "path": "illuminate_apprentice/illuminate_apprentice", "zh": "学徒", "heavy": False, "leader": False},
        {"idx": 4, "path": "illuminate_tripod/illuminate_tripod", "zh": "三脚架", "heavy": False, "leader": False},
        {"idx": 5, "path": "illuminate_tripod/illuminate_tripod_elite", "zh": "精英三脚架", "heavy": False, "leader": False},
        {"idx": 6, "path": "illuminate_hunter/illuminate_hunter", "zh": "光猎者", "heavy": False, "leader": False},
        {"idx": 7, "path": "illuminate_hunter/illuminate_hunter_elite", "zh": "精英光猎者", "heavy": False, "leader": False},
        {"idx": 8, "path": "illuminate_trickster/illuminate_trickster", "zh": "光弃者", "heavy": False, "leader": False},
        {"idx": 9, "path": "illuminate_illusionist/illuminate_illusionist", "zh": "幻光大师", "heavy": False, "leader": True},
        {"idx": 10, "path": "illuminate_illusionist_assassinate/illuminate_illusionist_assassinate", "zh": "光能决策者", "heavy": True, "leader": False},
        {"idx": 11, "path": "illuminate_obelisk/illuminate_obelisk", "zh": "方尖碑", "heavy": True, "leader": False},
    ],
}

UNIT_BY_PATH: dict[str, dict[str, dict[str, Any]]] = {
    r: {u["path"]: u for u in ulist} for r, ulist in UNITS_BY_RACE.items()
}
UNIT_BY_IDX: dict[str, dict[int, dict[str, Any]]] = {
    r: {u["idx"]: u for u in ulist} for r, ulist in UNITS_BY_RACE.items()
}


def _strip_chars(p: str) -> str:
    s = str(p or "").strip()
    if s.startswith("characters/"):
        s = s[len("characters/"):]
    return s


def _non_heavy_pool(race: str) -> list[str]:
    return [u["path"] for u in UNITS_BY_RACE[race] if not u["heavy"] and not u["leader"]]


def _w(tier: int, units: dict[str, int], ws: int = 1, lim: int = 0) -> dict[str, Any]:
    return {"tier": tier, "units": dict(units), "ws": ws, "lim": lim}


def build_official_template() -> dict[str, Any]:
    """返回与「更好的怪物平衡」完全一致的 N12～N15 三族模板，供工坊一键载入微调。"""
    b_war = "bug_warrior/bug_warrior"
    b_elt = "bug_warrior/bug_warrior_elite"
    b_cmd = "bug_warrior/bug_warrior_commander"
    b_hls = "bug_hls/bug_hls"
    b_jmp = "bug_scout_jumping/bug_scout_jumping"
    b_imp = "bug_impaler/bug_impaler"
    b_beh = "bug_tank/bug_tank_heavy"

    c_shd = "cyborg_soldier_shield/cyborg_soldier_shield"
    c_grn = "cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher"
    c_can = "cyborg_soldier_cannon/cyborg_soldier_cannon"
    c_dog = "cyborg_dog/cyborg_dog_01"
    c_brk = "cyborg_berserker/cyborg_berserker"
    c_but = "cyborg_berserker/cyborg_berserker_elite"
    c_hlk = "cyborg_hulk/cyborg_hulk"
    c_wrl = "cyborg_hulk_assassinate/cyborg_hulk_assassinate"
    c_ifv = "cyborg_ifv/cyborg_ifv"

    i_app = "illuminate_apprentice/illuminate_apprentice"
    i_tri = "illuminate_tripod/illuminate_tripod"
    i_tre = "illuminate_tripod/illuminate_tripod_elite"
    i_hnt = "illuminate_hunter/illuminate_hunter"
    i_hne = "illuminate_hunter/illuminate_hunter_elite"
    i_trk = "illuminate_trickster/illuminate_trickster"
    i_ill = "illuminate_illusionist/illuminate_illusionist"
    i_cnc = "illuminate_illusionist_assassinate/illuminate_illusionist_assassinate"
    i_obe = "illuminate_obelisk/illuminate_obelisk"

    return {
        "bugs": {
            "patrol": {
                "cohesion": True,
                "no_dup": True,
                "pool": _non_heavy_pool("bugs"),
                "tiers": {
                    "12": {"fixed": {b_cmd: 1}, "rand": 1},
                    "13": {"fixed": {b_cmd: 1}, "rand": 2},
                    "14": {"fixed": {b_cmd: 1}, "rand": 4},
                    "15": {"fixed": {b_cmd: 1, b_beh: 1}, "rand": 4},
                },
            },
            "waves": {
                "scope": "both",
                "diffs": {
                    "12": [
                        _w(0, {b_elt: 3, b_war: 2}),
                        _w(0, {b_hls: 2, b_elt: 2}),
                        _w(1, {b_imp: 1, b_cmd: 1, b_elt: 3}, 1, 2),
                        _w(1, {b_cmd: 2, b_elt: 3, b_hls: 1}, 1, 2),
                        _w(2, {b_beh: 1, b_cmd: 1, b_elt: 3}, 2, 1),
                        _w(2, {b_beh: 1, b_imp: 1, b_elt: 3}, 2, 1),
                        _w(2, {b_beh: 2, b_elt: 4}, 3, 1),
                    ],
                    "13": [
                        _w(0, {b_elt: 4, b_hls: 1}),
                        _w(0, {b_hls: 2, b_jmp: 2, b_elt: 2}),
                        _w(1, {b_imp: 1, b_cmd: 2, b_elt: 3}, 1, 2),
                        _w(1, {b_cmd: 3, b_elt: 3, b_hls: 1}, 1, 2),
                        _w(2, {b_beh: 2, b_cmd: 1, b_elt: 3}, 2, 1),
                        _w(2, {b_beh: 1, b_imp: 2, b_elt: 4}, 2, 1),
                        _w(2, {b_beh: 2, b_imp: 1, b_cmd: 2, b_elt: 3}, 3, 1),
                    ],
                    "14": [
                        _w(0, {b_elt: 5, b_hls: 2}),
                        _w(0, {b_cmd: 3, b_elt: 4}, 1, 2),
                        _w(1, {b_imp: 2, b_cmd: 2, b_elt: 3}, 1, 2),
                        _w(1, {b_cmd: 4, b_elt: 3, b_hls: 2}, 1, 2),
                        _w(2, {b_beh: 2, b_cmd: 2, b_elt: 4}, 2, 1),
                        _w(2, {b_beh: 2, b_imp: 2, b_elt: 4}, 2, 1),
                        _w(2, {b_beh: 3, b_imp: 1, b_elt: 4}, 3, 1),
                    ],
                    "15": [
                        _w(0, {b_elt: 5, b_hls: 3}),
                        _w(0, {b_cmd: 4, b_elt: 4, b_hls: 2}, 1, 2),
                        _w(1, {b_imp: 2, b_cmd: 3, b_elt: 4}, 1, 2),
                        _w(1, {b_cmd: 5, b_elt: 4, b_hls: 2}, 1, 1),
                        _w(2, {b_beh: 2, b_imp: 2, b_cmd: 2, b_elt: 3}, 2, 1),
                        _w(2, {b_beh: 3, b_cmd: 2, b_elt: 4}, 2, 1),
                        _w(2, {b_beh: 3, b_imp: 2, b_elt: 3}, 3, 1),
                    ],
                },
            },
        },
        "cyborgs": {
            "patrol": {
                "cohesion": True,
                "no_dup": True,
                "pool": _non_heavy_pool("cyborgs"),
                "tiers": {
                    "12": {"fixed": {c_hlk: 1}, "rand": 1},
                    "13": {"fixed": {c_hlk: 1}, "rand": 2},
                    "14": {"fixed": {c_hlk: 1}, "rand": 4},
                    "15": {"fixed": {c_hlk: 1, c_wrl: 1}, "rand": 4},
                },
            },
            "waves": {
                "scope": "both",
                "diffs": {
                    "12": [
                        _w(0, {c_shd: 2, c_grn: 2, c_can: 1}),
                        _w(0, {c_dog: 3, c_brk: 2, c_grn: 2}),
                        _w(1, {c_hlk: 2, c_shd: 2, c_can: 2}, 1, 2),
                        _w(1, {c_but: 3, c_shd: 2, c_grn: 2}, 1, 2),
                        _w(2, {c_wrl: 1, c_shd: 2, c_can: 2}, 2, 1),
                        _w(2, {c_ifv: 1, c_dog: 3, c_grn: 2}, 2, 1),
                        _w(2, {c_wrl: 1, c_ifv: 1, c_shd: 2}, 3, 1),
                    ],
                    "13": [
                        _w(0, {c_shd: 3, c_grn: 2, c_can: 2}),
                        _w(0, {c_dog: 4, c_but: 2, c_grn: 2}),
                        _w(1, {c_hlk: 2, c_but: 3, c_can: 2}, 1, 2),
                        _w(1, {c_but: 4, c_shd: 2, c_grn: 2}, 1, 2),
                        _w(2, {c_wrl: 2, c_shd: 2, c_can: 2}, 2, 1),
                        _w(2, {c_wrl: 1, c_ifv: 1, c_dog: 3, c_grn: 2}, 2, 1),
                        _w(2, {c_ifv: 2, c_hlk: 1, c_shd: 3}, 3, 1),
                    ],
                    "14": [
                        _w(0, {c_shd: 3, c_grn: 3, c_can: 2}),
                        _w(0, {c_dog: 4, c_hlk: 2, c_grn: 2}),
                        _w(1, {c_but: 4, c_hlk: 2, c_can: 2}, 1, 2),
                        _w(1, {c_wrl: 1, c_but: 3, c_shd: 3}, 1, 2),
                        _w(2, {c_wrl: 2, c_dog: 3, c_grn: 2, c_can: 2}, 2, 1),
                        _w(2, {c_wrl: 1, c_ifv: 1, c_hlk: 2, c_shd: 3}, 2, 1),
                        _w(2, {c_wrl: 2, c_ifv: 1, c_but: 3}, 3, 1),
                    ],
                    "15": [
                        _w(0, {c_shd: 4, c_grn: 3, c_can: 2}),
                        _w(0, {c_dog: 4, c_hlk: 2, c_but: 3}),
                        _w(1, {c_but: 5, c_hlk: 2, c_can: 2}, 1, 2),
                        _w(1, {c_wrl: 2, c_shd: 3, c_grn: 2}, 1, 1),
                        _w(2, {c_wrl: 2, c_ifv: 1, c_dog: 3, c_can: 2}, 2, 1),
                        _w(2, {c_wrl: 3, c_shd: 3, c_grn: 2}, 2, 1),
                        _w(2, {c_wrl: 2, c_ifv: 1, c_but: 3, c_hlk: 1}, 3, 1),
                    ],
                },
            },
        },
        "illuminates": {
            "patrol": {
                "cohesion": True,
                "no_dup": True,
                "pool": _non_heavy_pool("illuminates"),
                "tiers": {
                    "12": {"fixed": {i_ill: 1}, "rand": 1},
                    "13": {"fixed": {i_ill: 1}, "rand": 2},
                    "14": {"fixed": {i_ill: 1}, "rand": 4},
                    "15": {"fixed": {i_ill: 1, i_cnc: 1}, "rand": 4},
                },
            },
            "waves": {
                "scope": "both",
                "diffs": {
                    "12": [
                        _w(0, {i_tre: 3, i_app: 3}),
                        _w(0, {i_hne: 2, i_trk: 3}),
                        _w(1, {i_ill: 1, i_tre: 3, i_hnt: 2}, 1, 2),
                        _w(1, {i_obe: 1, i_tre: 2, i_trk: 3}, 1, 2),
                        _w(2, {i_cnc: 1, i_tre: 3, i_hne: 1}, 2, 1),
                        _w(2, {i_cnc: 1, i_obe: 1, i_trk: 3}, 2, 1),
                        _w(2, {i_cnc: 2, i_tre: 2, i_app: 2}, 3, 1),
                    ],
                    "13": [
                        _w(0, {i_tre: 4, i_tri: 2}),
                        _w(0, {i_hne: 2, i_trk: 4}),
                        _w(1, {i_ill: 2, i_tre: 3, i_hne: 1}, 1, 2),
                        _w(1, {i_obe: 1, i_ill: 1, i_trk: 3}, 1, 2),
                        _w(2, {i_cnc: 1, i_obe: 1, i_tre: 3, i_hne: 1}, 2, 1),
                        _w(2, {i_cnc: 2, i_trk: 4}, 2, 1),
                        _w(2, {i_cnc: 1, i_obe: 1, i_ill: 1, i_tre: 2}, 3, 1),
                    ],
                    "14": [
                        _w(0, {i_tre: 4, i_hne: 2}),
                        _w(0, {i_trk: 5, i_hne: 2}),
                        _w(1, {i_ill: 2, i_tre: 4, i_trk: 2}, 1, 2),
                        _w(1, {i_obe: 2, i_tre: 3, i_hne: 2}, 1, 1),
                        _w(2, {i_cnc: 2, i_tre: 3, i_hne: 2}, 2, 1),
                        _w(2, {i_cnc: 2, i_obe: 1, i_trk: 4}, 2, 1),
                        _w(2, {i_cnc: 2, i_obe: 1, i_tre: 3, i_hne: 1}, 3, 1),
                    ],
                    "15": [
                        _w(0, {i_tre: 5, i_hne: 2}),
                        _w(0, {i_trk: 5, i_hne: 3}),
                        _w(1, {i_ill: 3, i_tre: 3, i_trk: 3}, 1, 2),
                        _w(1, {i_obe: 2, i_ill: 1, i_tre: 3, i_hne: 2}, 1, 1),
                        _w(2, {i_cnc: 2, i_obe: 1, i_tre: 4, i_hne: 2}, 2, 1),
                        _w(2, {i_cnc: 3, i_tre: 3, i_trk: 3}, 2, 1),
                        _w(2, {i_cnc: 2, i_obe: 1, i_ill: 1, i_trk: 4}, 3, 1),
                    ],
                },
            },
        },
    }


def _clean_unit_counts(raw: Any, valid_map: dict[str, dict[str, Any]], max_types: int, max_cnt: int) -> dict[str, int]:
    if not isinstance(raw, dict):
        return {}
    out: dict[str, int] = {}
    for k, v in raw.items():
        sp = _strip_chars(str(k))
        if sp not in valid_map:
            continue
        try:
            cnt = int(float(v))
        except (TypeError, ValueError):
            continue
        cnt = max(0, min(max_cnt, cnt))
        if cnt >= 1:
            out[sp] = cnt
            if len(out) >= max_types:
                break
    return out


def clean_n12_packs(raw: Any) -> dict[str, Any]:
    """严格清洗 N12～N15 快捷配怪配置，剔除非法兵种/空难度/空阵营。"""
    if not isinstance(raw, dict):
        return {}
    out: dict[str, Any] = {}
    for race in RACES:
        rd = raw.get(race)
        if not isinstance(rd, dict):
            continue
        valid_map = UNIT_BY_PATH[race]
        race_out: dict[str, Any] = {}

        # 1. Patrol (N12..N15)
        pr = rd.get("patrol")
        if isinstance(pr, dict):
            cohesion = bool(pr.get("cohesion", True))
            no_dup = bool(pr.get("no_dup", True))
            pool_in = pr.get("pool") if isinstance(pr.get("pool"), list) else []
            pool_out: list[str] = []
            seen_p: set[str] = set()
            for item in pool_in:
                sp = _strip_chars(str(item))
                if sp in valid_map and sp not in seen_p:
                    seen_p.add(sp)
                    pool_out.append(sp)
            tiers_in = pr.get("tiers") if isinstance(pr.get("tiers"), dict) else {}
            tiers_out: dict[str, Any] = {}
            for dk in DIFFS:
                td = tiers_in.get(dk)
                if not isinstance(td, dict):
                    continue
                fixed = _clean_unit_counts(td.get("fixed"), valid_map, MAX_FIXED_TYPES, MAX_FIXED_COUNT)
                try:
                    rn = int(float(td.get("rand", 0)))
                except (TypeError, ValueError):
                    rn = 0
                rn = max(0, min(MAX_RAND_COUNT, rn))
                if not pool_out:
                    rn = 0
                if fixed or rn > 0:
                    tiers_out[dk] = {"fixed": fixed, "rand": rn}
            if tiers_out:
                race_out["patrol"] = {
                    "cohesion": cohesion,
                    "no_dup": no_dup,
                    "pool": pool_out,
                    "tiers": tiers_out,
                }

        # 2. Waves (N12..N15)
        wr = rd.get("waves")
        if isinstance(wr, dict):
            scope = str(wr.get("scope") or "both").strip()
            if scope not in SCOPES:
                scope = "both"
            diffs_in = wr.get("diffs") if isinstance(wr.get("diffs"), dict) else {}
            diffs_out: dict[str, list[dict[str, Any]]] = {}
            for dk in DIFFS:
                wlist = diffs_in.get(dk)
                if not isinstance(wlist, list):
                    continue
                clean_list: list[dict[str, Any]] = []
                for w in wlist:
                    if not isinstance(w, dict):
                        continue
                    units = _clean_unit_counts(w.get("units"), valid_map, MAX_WAVE_UNIT_TYPES, MAX_WAVE_UNIT_COUNT)
                    if not units:
                        continue
                    try:
                        tier = int(w.get("tier", 1))
                    except (TypeError, ValueError):
                        tier = 1
                    tier = max(0, min(2, tier))
                    try:
                        ws = int(w.get("ws", 1))
                    except (TypeError, ValueError):
                        ws = 1
                    ws = max(1, min(5, ws))
                    try:
                        lim = int(w.get("lim", 0))
                    except (TypeError, ValueError):
                        lim = 0
                    lim = max(0, min(5, lim))
                    clean_list.append({"tier": tier, "units": units, "ws": ws, "lim": lim})
                    if len(clean_list) >= MAX_WAVES_PER_DIFF:
                        break
                if clean_list:
                    diffs_out[dk] = clean_list
            if diffs_out:
                race_out["waves"] = {"scope": scope, "diffs": diffs_out}

        if race_out:
            out[race] = race_out
    return out


def merge_n12_packs(acc: dict[str, Any], incoming: dict[str, Any]) -> dict[str, Any]:
    """按阵营与子项（patrol / waves）合并多张修正卡的 N12～N15 编队配置，后者覆盖前者。"""
    out = copy.deepcopy(acc) if isinstance(acc, dict) else {}
    cleaned = clean_n12_packs(incoming)
    for race, rd in cleaned.items():
        dst = out.setdefault(race, {})
        if "patrol" in rd:
            dst["patrol"] = copy.deepcopy(rd["patrol"])
        if "waves" in rd:
            dst["waves"] = copy.deepcopy(rd["waves"])
    return clean_n12_packs(out)


# ---------------------------------------------------------------- 紧凑二进制编解码（供分享码节位 20）
def _put_uvar(buf: bytearray, n: int) -> None:
    n = max(0, int(n))
    while n >= 0x80:
        buf.append((n & 0x7F) | 0x80)
        n >>= 7
    buf.append(n)


def _get_uvar(data: bytes, pos: int) -> tuple[int, int]:
    val = 0
    shift = 0
    while True:
        if pos >= len(data):
            raise ValueError("N12 编队段不完整")
        b = data[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            return val, pos
        shift += 7
        if shift > 35:
            raise ValueError("N12 编队段数值溢出")


def pack_n12_packs(raw: Any) -> bytes:
    cleaned = clean_n12_packs(raw)
    if not cleaned:
        return b""
    sec = bytearray()
    sec.append(1)  # version = 1
    rmask = 0
    for ri, race in enumerate(RACES):
        if race in cleaned:
            rmask |= 1 << ri
    sec.append(rmask)
    for ri, race in enumerate(RACES):
        if not (rmask & (1 << ri)):
            continue
        rd = cleaned[race]
        umap = UNIT_BY_PATH[race]
        has_p = "patrol" in rd
        has_w = "waves" in rd
        smask = (1 if has_p else 0) | (2 if has_w else 0)
        sec.append(smask)

        if has_p:
            pr = rd["patrol"]
            pflags = (1 if pr.get("cohesion", True) else 0) | (2 if pr.get("no_dup", True) else 0)
            sec.append(pflags)
            pool = pr.get("pool") or []
            _put_uvar(sec, len(pool))
            for up in pool:
                sec.append(umap[up]["idx"])
            tiers = pr.get("tiers") or {}
            tmask = 0
            for di, dk in enumerate(DIFFS):
                if dk in tiers:
                    tmask |= 1 << di
            sec.append(tmask)
            for di, dk in enumerate(DIFFS):
                if not (tmask & (1 << di)):
                    continue
                td = tiers[dk]
                fixed = sorted(td.get("fixed", {}).items(), key=lambda kv: umap[kv[0]]["idx"])
                sec.append(len(fixed))
                for up, cnt in fixed:
                    sec.append(umap[up]["idx"])
                    sec.append(int(cnt))
                sec.append(int(td.get("rand", 0)))

        if has_w:
            wr = rd["waves"]
            sec.append(SCOPES.index(wr.get("scope", "both")))
            diffs = wr.get("diffs") or {}
            dmask = 0
            for di, dk in enumerate(DIFFS):
                if dk in diffs:
                    dmask |= 1 << di
            sec.append(dmask)
            for di, dk in enumerate(DIFFS):
                if not (dmask & (1 << di)):
                    continue
                wlist = diffs[dk]
                sec.append(len(wlist))
                for w in wlist:
                    meta_b = (int(w["tier"]) & 0x03) | (((int(w["ws"]) - 1) & 0x07) << 2) | ((int(w["lim"]) & 0x07) << 5)
                    sec.append(meta_b)
                    uitems = sorted(w["units"].items(), key=lambda kv: umap[kv[0]]["idx"])
                    sec.append(len(uitems))
                    for up, cnt in uitems:
                        sec.append(umap[up]["idx"])
                        sec.append(int(cnt))
    return bytes(sec)


def unpack_n12_packs(data: bytes) -> dict[str, Any]:
    if not data:
        return {}
    pos = 0
    ver = data[pos]
    pos += 1
    if ver != 1:
        return {}
    if pos >= len(data):
        return {}
    rmask = data[pos]
    pos += 1
    out: dict[str, Any] = {}
    for ri, race in enumerate(RACES):
        if not (rmask & (1 << ri)):
            continue
        if pos >= len(data):
            break
        smask = data[pos]
        pos += 1
        imap = UNIT_BY_IDX[race]
        rd: dict[str, Any] = {}

        if smask & 1:
            pflags = data[pos]
            pos += 1
            npool, pos = _get_uvar(data, pos)
            pool = []
            for _ in range(npool):
                uidx = data[pos]
                pos += 1
                u = imap.get(uidx)
                if u:
                    pool.append(u["path"])
            tmask = data[pos]
            pos += 1
            tiers: dict[str, Any] = {}
            for di, dk in enumerate(DIFFS):
                if not (tmask & (1 << di)):
                    continue
                nf = data[pos]
                pos += 1
                fixed: dict[str, int] = {}
                for _ in range(nf):
                    uidx = data[pos]
                    cnt = data[pos + 1]
                    pos += 2
                    u = imap.get(uidx)
                    if u and cnt >= 1:
                        fixed[u["path"]] = cnt
                rn = data[pos]
                pos += 1
                tiers[dk] = {"fixed": fixed, "rand": rn}
            rd["patrol"] = {
                "cohesion": bool(pflags & 1),
                "no_dup": bool(pflags & 2),
                "pool": pool,
                "tiers": tiers,
            }

        if smask & 2:
            sc_idx = data[pos]
            pos += 1
            scope = SCOPES[sc_idx] if sc_idx < len(SCOPES) else "both"
            dmask = data[pos]
            pos += 1
            diffs: dict[str, list[dict[str, Any]]] = {}
            for di, dk in enumerate(DIFFS):
                if not (dmask & (1 << di)):
                    continue
                nw = data[pos]
                pos += 1
                wlist: list[dict[str, Any]] = []
                for _ in range(nw):
                    meta_b = data[pos]
                    nu = data[pos + 1]
                    pos += 2
                    tier = meta_b & 0x03
                    ws = ((meta_b >> 2) & 0x07) + 1
                    lim = (meta_b >> 5) & 0x07
                    units: dict[str, int] = {}
                    for _ in range(nu):
                        uidx = data[pos]
                        cnt = data[pos + 1]
                        pos += 2
                        u = imap.get(uidx)
                        if u and cnt >= 1:
                            units[u["path"]] = cnt
                    if units:
                        wlist.append({"tier": tier, "units": units, "ws": ws, "lim": lim})
                if wlist:
                    diffs[dk] = wlist
            rd["waves"] = {"scope": scope, "diffs": diffs}

        if rd:
            out[race] = rd
    return clean_n12_packs(out)


# ---------------------------------------------------------------- data-live.txt hb_epacks= 紧凑串
def n12_packs_command(raw: Any) -> str:
    """编码为挂在 data-live.txt mods= 行的紧凑串（无分号/等号/换行）。
    格式：race~patrol_part~waves_part|...
      race: b | c | i
      patrol_part: flags@pool_csv@diff:u*n+u*n:rand/...
      waves_part: scope@diff:tier,ws,lim,u*n+u*n.tier,ws,lim,u*n+u*n/...
    """
    cleaned = clean_n12_packs(raw)
    if not cleaned:
        return ""
    race_chunks: list[str] = []
    for race in RACES:
        rd = cleaned.get(race)
        if not rd:
            continue
        umap = UNIT_BY_PATH[race]
        p_part = ""
        if "patrol" in rd:
            pr = rd["patrol"]
            flags = (1 if pr.get("cohesion", True) else 0) | (2 if pr.get("no_dup", True) else 0)
            pool_csv = ",".join(str(umap[up]["idx"]) for up in (pr.get("pool") or []))
            t_parts = []
            for dk in DIFFS:
                td = (pr.get("tiers") or {}).get(dk)
                if not td:
                    continue
                fixed_str = "+".join(
                    f"{umap[up]['idx']}*{cnt}"
                    for up, cnt in sorted(td.get("fixed", {}).items(), key=lambda kv: umap[kv[0]]["idx"])
                )
                t_parts.append(f"{dk}:{fixed_str}:{int(td.get('rand', 0))}")
            if t_parts:
                p_part = f"{flags}@{pool_csv}@{'/'.join(t_parts)}"

        w_part = ""
        if "waves" in rd:
            wr = rd["waves"]
            sc = SCOPE_CODE.get(wr.get("scope", "both"), "b")
            d_parts = []
            for dk in DIFFS:
                wlist = (wr.get("diffs") or {}).get(dk)
                if not wlist:
                    continue
                w_strs = []
                for w in wlist:
                    u_str = "+".join(
                        f"{umap[up]['idx']}*{cnt}"
                        for up, cnt in sorted(w["units"].items(), key=lambda kv: umap[kv[0]]["idx"])
                    )
                    w_strs.append(f"{w['tier']},{w['ws']},{w['lim']},{u_str}")
                d_parts.append(f"{dk}:{'.'.join(w_strs)}")
            if d_parts:
                w_part = f"{sc}@{'/'.join(d_parts)}"

        if p_part or w_part:
            race_chunks.append(f"{RACE_CODE[race]}~{p_part}~{w_part}")
    return "|".join(race_chunks)


# ---------------------------------------------------------------- 人类可读摘要与详单
def _fmt_units(race: str, umap_cnt: dict[str, int]) -> str:
    um = UNIT_BY_PATH[race]
    parts = [
        f"{um[up]['zh']}×{cnt}"
        for up, cnt in sorted(umap_cnt.items(), key=lambda kv: um[kv[0]]["idx"])
        if up in um
    ]
    return " + ".join(parts)


def n12_packs_summary(raw: Any) -> str:
    cleaned = clean_n12_packs(raw)
    if not cleaned:
        return ""
    segs = []
    for race in RACES:
        rd = cleaned.get(race)
        if not rd:
            continue
        sub = []
        if "patrol" in rd:
            ts = rd["patrol"]["tiers"]
            sub.append(f"巡逻N{'/'.join(ts.keys())}")
        if "waves" in rd:
            ds = rd["waves"]["diffs"]
            cnt = sum(len(v) for v in ds.values())
            sub.append(f"波次{cnt}组")
        if sub:
            segs.append(f"{RACE_ZH[race]}（{' · '.join(sub)}）")
    return "；".join(segs)


def n12_packs_detail_items(raw: Any) -> list[dict[str, str]]:
    cleaned = clean_n12_packs(raw)
    items: list[dict[str, str]] = []
    for race in RACES:
        rd = cleaned.get(race)
        if not rd:
            continue
        rzh = RACE_ZH[race]
        um = UNIT_BY_PATH[race]
        if "patrol" in rd:
            pr = rd["patrol"]
            tier_parts = []
            for dk in DIFFS:
                td = (pr.get("tiers") or {}).get(dk)
                if not td:
                    continue
                f_txt = _fmt_units(race, td.get("fixed") or {})
                rn = int(td.get("rand", 0))
                if f_txt and rn > 0:
                    tier_parts.append(f"N{dk}: {f_txt} + 随机{rn}只")
                elif f_txt:
                    tier_parts.append(f"N{dk}: {f_txt}")
                else:
                    tier_parts.append(f"N{dk}: 随机{rn}只")
            pool_names = "、".join(um[up]["zh"] for up in (pr.get("pool") or []) if up in um)
            flags_txt = []
            if pr.get("cohesion", True):
                flags_txt.append("同刷协同")
            if pr.get("no_dup", True):
                flags_txt.append("排除原巡逻重复")
            detail = (f"随机池（{len(pr.get('pool') or [])}种）：{pool_names}" if pool_names else "无随机池")
            if flags_txt:
                detail += " · " + " / ".join(flags_txt)
            items.append({
                "group": f"{rzh} · N12～N15 快捷配怪",
                "name": "巡逻队增编",
                "value": "；".join(tier_parts),
                "default": "原版",
                "detail": detail,
            })
        if "waves" in rd:
            wr = rd["waves"]
            sc_zh = SCOPE_ZH.get(wr.get("scope", "both"), "警报 + 报复")
            d_parts = []
            sample_lines = []
            for dk in DIFFS:
                wlist = (wr.get("diffs") or {}).get(dk)
                if not wlist:
                    continue
                d_parts.append(f"N{dk}({len(wlist)}波)")
                w_desc = " / ".join(
                    f"[{WAVE_TIER_LABEL.get(w['tier'], '中')}]{_fmt_units(race, w['units'])}"
                    for w in wlist[:4]
                )
                if len(wlist) > 4:
                    w_desc += f" 等{len(wlist)}波"
                sample_lines.append(f"N{dk}: {w_desc}")
            items.append({
                "group": f"{rzh} · N12～N15 快捷配怪",
                "name": f"波次分组（{sc_zh}）",
                "value": " · ".join(d_parts),
                "default": "原版",
                "detail": "；".join(sample_lines),
            })
    return items


def export_workshop_spec() -> dict[str, Any]:
    return {
        "races": [
            {
                "key": r,
                "zh": RACE_ZH[r],
                "units": UNITS_BY_RACE[r],
                "non_heavy_pool": _non_heavy_pool(r),
            }
            for r in RACES
        ],
        "diffs": list(DIFFS),
        "wave_tiers": list(WAVE_TIERS),
        "scopes": [{"key": k, "label": SCOPE_ZH[k]} for k in SCOPES],
        "limits": {
            "max_fixed_types": MAX_FIXED_TYPES,
            "max_fixed_count": MAX_FIXED_COUNT,
            "max_rand_count": MAX_RAND_COUNT,
            "max_waves_per_diff": MAX_WAVES_PER_DIFF,
            "max_wave_unit_types": MAX_WAVE_UNIT_TYPES,
            "max_wave_unit_count": MAX_WAVE_UNIT_COUNT,
        },
        "official_template": build_official_template(),
    }
