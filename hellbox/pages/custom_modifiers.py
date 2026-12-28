"""
自定义修正参数（V1.20.0）：
- 三层结构：1) 静态属性块（潜兵/怪物/出怪/武器/战备） 2) 参数化战场机制（Boss入侵/命中补给/精确打击/侦察兵/空投/EMP/环境/友伤等） 3) 事件-条件-动作规则（ECA）
- 紧凑索引二进制编解码：支持「超短码（H1 + Base62）」与「纯数字码（81 + 纯 0-9）」两种格式，自动带 CRC16 校验与可选 zlib 压缩
- 持久化存储于 mod/custom_modifiers.json，供「玩法 → 修正参数」与「数据 → 导出/导入」共用
"""
import copy
import functools
import hashlib
import json
import math
import re
import struct
import zlib
from pathlib import Path

import paths
import safe_write
from pages import play_modes as pm

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

FILE = Path(paths.MOD) / "custom_modifiers.json"
MAX_ITEMS = 64
MAX_RULES = 12

# 卡片配色选项（与 ui.py 调色板一致）
CARD_COLORS = [
    ("#7fa8e0", "天蓝"),
    ("#8fd3c1", "薄荷"),
    ("#f6d469", "明黄"),
    ("#ec7a60", "珊瑚"),
    ("#c3a6e0", "浅紫"),
    ("#e3b38c", "暖橙"),
    ("#86c98f", "草绿"),
    ("#b5ada0", "银灰"),
]

# ---------------------------------------------------------------- 第 2 层：参数化战场机制
BOSS_TRIGGER_MODES = [("kills", "按击杀数"), ("timer", "按时间间隔")]
BOSS_RACES = [
    ("match", "默认（随地图 / 三族混编自动轮换）"),
    ("planet_only", "仅当前地图阵营（不受三族混编影响）"),
    ("all_mix", "三族 Boss 混出（轮换/三王同屏）"),
    ("random", "随机三族 Boss"),
    ("bugs", "虫族 · 虫王"),
    ("cyborgs", "生化人 · 攻城机甲"),
    ("illuminates", "光能者 · 大眼"),
]
HIT_AMMO_MODES = [("vanilla", "原版命中回弹"), ("kill_refill", "击杀回满弹匣")]
ENV_MODES = [("vanilla", "原版光照"), ("ghost_town", "鬼城（全程黑夜）"), ("blackout", "周期停电")]
SIDEARM_MODES = [("vanilla", "原版副武器"), ("saber", "军刀")]
DROP_POOL_MODES = [
    ("red", "全部红色进攻"),
    ("blue", "全部蓝色补给"),
    ("green", "全部绿色防御"),
    ("mixed", "红/蓝/绿混合"),
    ("custom", "自选战备"),
]


@functools.lru_cache(maxsize=1)
def _drop_strat_catalog():
    """所有允许用于超级地球支援自选的战备字典 {key: (zh, en, color)}。"""
    cat = {}
    for color, rows in pm.drop_pool():
        for k, zh, en, _veh in rows:
            if k not in pm.DROP_BAN:
                cat[k] = (zh, en, color)
    return cat


def clean_drop_strats(raw):
    """清洗超级地球支援自选战备列表（支持 list/tuple/set/逗号字符串，剔除禁用项与未知 key，去重保序）。"""
    if isinstance(raw, str):
        items = pm.split_list(raw)
    elif isinstance(raw, (list, tuple, set)):
        items = list(raw)
    else:
        return []
    cat = _drop_strat_catalog()
    out = []
    seen = set()
    for x in items:
        if not isinstance(x, str):
            continue
        k = x.strip()
        if not k or k in seen or k in pm.DROP_BAN:
            continue
        if cat and k not in cat:
            continue
        seen.add(k)
        out.append(k)
    return out


def drop_strats_command(raw):
    keys = clean_drop_strats(raw)
    return ",".join(keys)


def drop_strats_summary(raw, limit=4):
    """返回人类可读的自选战备摘要（如「已选 5 个（空袭、补给…）」）。"""
    keys = clean_drop_strats(raw)
    if not keys:
        return tr("未选（按上方默认池）")
    cat = _drop_strat_catalog()
    try:
        from i18n import is_en
        en = is_en()
    except ImportError:
        en = False
    names = []
    for k in keys[:limit]:
        info = cat.get(k)
        names.append((info[1] if en else info[0]) if info else k)
    tail = "…" if len(keys) > limit else ""
    return T("已选 {0} 个（{1}）", len(keys), tr("、").join(names) + tail)

# 每项：(id, key, type, default, label_zh)
# type: "bool" | "int" | "f100" | "enum"
MECH_SPEC = [
    # Boss 入侵
    (0, "boss_on", "bool", False, "开启 Boss 入侵"),
    (1, "boss_trigger", "enum", "kills", "Boss 触发方式"),
    (2, "boss_kills", "int", 200, "Boss 击杀阈值"),
    (3, "boss_interval", "int", 180, "Boss 时间间隔（秒）"),
    (4, "boss_min_diff", "int", 12, "Boss 最低难度"),
    (5, "boss_race", "enum", "match", "Boss 阵营"),
    (6, "boss_max", "int", 1, "同场 Boss 上限"),
    (7, "boss_hp", "f100", 0.3, "Boss 血量倍率"),
    # 命中补给
    (8, "hit_ammo_on", "bool", False, "开启命中补给"),
    (9, "hit_ammo_mode", "enum", "vanilla", "命中回弹模式"),
    (10, "hit_ammo_mag", "f100", 0.5, "命中补给弹匣倍率"),
    (11, "hit_ammo_reload", "f100", 1.0, "命中补给换弹倍率"),
    # 精确打击
    (12, "marksman_on", "bool", False, "开启精确打击"),
    (13, "marksman_crit", "f100", 2.0, "弱点伤害倍率"),
    (14, "marksman_body", "f100", 0.0, "非弱点伤害倍率"),
    # 侦察兵 / 敏捷强化
    (15, "boots_on", "bool", False, "开启侦察兵"),
    (16, "boots_stamina", "bool", True, "体力无限（心肺）"),
    (17, "boots_dmg_taken", "f100", 1.5, "受到伤害倍率"),
    # 友伤 / 以牙还牙
    (18, "wga_on", "bool", False, "开启以牙还牙"),
    (19, "ff_mult", "f100", 1.0, "友军伤害倍率"),
    # 换弹惊喜 / 副武器
    (20, "reload_surprise", "bool", False, "开启换弹惊喜"),
    (21, "sidearm", "enum", "vanilla", "副武器替换"),
    # 周期空投
    (22, "drop_on", "bool", False, "开启随机空投"),
    (23, "drop_interval", "int", 20, "空投间隔（秒）"),
    (24, "drop_pool", "enum", "red", "空投掉落池"),
    # 电磁干扰
    (25, "emp_on", "bool", False, "开启电磁干扰"),
    (26, "emp_interval", "int", 55, "EMP 间隔（秒）"),
    (27, "emp_duration", "int", 15, "EMP 持续（秒）"),
    # 环境光照
    (28, "env_mode", "enum", "vanilla", "环境光照"),
    (29, "blackout_interval", "int", 60, "停电周期（秒）"),
    (30, "blackout_duration", "int", 20, "停电持续（秒）"),
    # AI 群体密度
    (31, "enemy_dense", "bool", False, "敌人可更密集"),
]

MECH_BY_ID = {row[0]: row for row in MECH_SPEC}
MECH_BY_KEY = {row[1]: row for row in MECH_SPEC}
MECH_ENUMS = {
    "boss_trigger": [k for k, _ in BOSS_TRIGGER_MODES],
    "boss_race": [k for k, _ in BOSS_RACES],
    "hit_ammo_mode": [k for k, _ in HIT_AMMO_MODES],
    "env_mode": [k for k, _ in ENV_MODES],
    "sidearm": [k for k, _ in SIDEARM_MODES],
    "drop_pool": [k for k, _ in DROP_POOL_MODES],
}
DEFAULT_MECH = {row[1]: row[3] for row in MECH_SPEC}

# 仅需房主生效的机制键（其余涉及客户端表现或本机武器/潜兵）
HOST_ONLY_MECH_KEYS = {
    "boss_on", "boss_trigger", "boss_kills", "boss_interval", "boss_min_diff",
    "boss_race", "boss_max", "boss_hp",
    "drop_on", "drop_interval", "drop_pool",
    "emp_on", "emp_interval", "emp_duration",
    "enemy_dense",
}


def clean_mech(raw):
    out = dict(DEFAULT_MECH)
    if not isinstance(raw, dict):
        return out
    for _id, key, typ, default, _lab in MECH_SPEC:
        if key not in raw:
            continue
        v = raw[key]
        if typ == "bool":
            out[key] = bool(v)
        elif typ == "int":
            try:
                out[key] = max(0, min(10000, int(v)))
            except (TypeError, ValueError):
                out[key] = default
        elif typ == "f100":
            try:
                out[key] = round(max(0.0, min(50.0, float(v))), 2)
            except (TypeError, ValueError):
                out[key] = default
        elif typ == "enum":
            opts = MECH_ENUMS[key]
            out[key] = v if v in opts else default
    return out


def mech_diff(raw):
    m = clean_mech(raw)
    diff = {}
    for _id, key, typ, default, _lab in MECH_SPEC:
        v = m[key]
        if typ == "f100":
            if abs(float(v) - float(default)) > 1e-6:
                diff[key] = v
        elif v != default:
            diff[key] = v
    # 依赖关掉的父开关，不把子字段当有效改动
    if not m["boss_on"]:
        for k in ("boss_trigger", "boss_kills", "boss_interval", "boss_min_diff", "boss_race", "boss_max", "boss_hp"):
            diff.pop(k, None)
    if not m["hit_ammo_on"]:
        for k in ("hit_ammo_mode", "hit_ammo_mag", "hit_ammo_reload"):
            diff.pop(k, None)
    if not m["marksman_on"]:
        for k in ("marksman_crit", "marksman_body"):
            diff.pop(k, None)
    if not m["boots_on"]:
        for k in ("boots_stamina", "boots_dmg_taken"):
            diff.pop(k, None)
    if not m["drop_on"]:
        for k in ("drop_interval", "drop_pool"):
            diff.pop(k, None)
    if not m["emp_on"]:
        for k in ("emp_interval", "emp_duration"):
            diff.pop(k, None)
    if m["env_mode"] != "blackout":
        for k in ("blackout_interval", "blackout_duration"):
            diff.pop(k, None)
    else:
        diff["blackout_interval"] = m["blackout_interval"]
        diff["blackout_duration"] = m["blackout_duration"]
    return diff


def mech_command(raw):
    diff = mech_diff(raw)
    if not diff:
        return "reset"
    parts = []
    for k, v in sorted(diff.items()):
        if isinstance(v, bool):
            parts.append(f"{k}={'1' if v else '0'}")
        elif isinstance(v, float):
            parts.append(f"{k}={v:g}")
        else:
            parts.append(f"{k}={v}")
    return ";".join(parts)


def mech_summary(raw):
    m = clean_mech(raw)
    diff = mech_diff(m)
    if not diff:
        return tr("全原版")
    parts = []
    if m["boss_on"]:
        trig = (T("每 {0} 杀", m["boss_kills"]) if m["boss_trigger"] == "kills" else T("每 {0} 秒", m["boss_interval"]))
        parts.append(T("Boss 入侵（{0} / N{1}+）", trig, m["boss_min_diff"]))
    if m["hit_ammo_on"]:
        mode = tr("击杀回满") if m["hit_ammo_mode"] == "kill_refill" else T("弹匣 ×{0:g}", m["hit_ammo_mag"])
        parts.append(T("命中补给（{0}）", mode))
    if m["marksman_on"]:
        parts.append(T("精确打击（弱点 ×{0:g}）", m["marksman_crit"]))
    if m["boots_on"]:
        parts.append(T("侦察兵（受伤 ×{0:g}）", m["boots_dmg_taken"]))
    if m["wga_on"]:
        parts.append(tr("以牙还牙"))
    if abs(m["ff_mult"] - 1.0) > 1e-6:
        parts.append(T("友伤 ×{0:g}", m["ff_mult"]))
    if m["reload_surprise"]:
        parts.append(tr("换弹惊喜"))
    if m["sidearm"] == "saber":
        parts.append(tr("副武器军刀"))
    if m["drop_on"]:
        parts.append(T("空投（每 {0} 秒）", m["drop_interval"]))
    if m["emp_on"]:
        parts.append(T("EMP（每 {0} 秒）", m["emp_interval"]))
    if m["env_mode"] == "ghost_town":
        parts.append(tr("鬼城"))
    elif m["env_mode"] == "blackout":
        parts.append(T("周期停电（{0}s / {1}s）", m["blackout_interval"], m["blackout_duration"]))
    if m["enemy_dense"]:
        parts.append(tr("敌人密集"))
    return tr("、").join(parts) or tr("全原版")


# ---------------------------------------------------------------- 第 2.5 层：世界、时间、昼夜天气、任务驻军与镜头规则
TIME_MODES = [("fixed", "固定倍速"), ("ramp", "渐进加速（越打越快）"), ("wave", "波浪变速（快慢交替）")]
TOD_MODES = [
    ("vanilla", "原版时段"),
    ("dawn", "固定黎明"),
    ("day", "固定白天"),
    ("dusk", "固定黄昏"),
    ("night", "固定夜晚"),
    ("ghost_town", "固定鬼城"),
    ("cycle", "实时昼夜循环"),
]
WEATHER_MODES = [
    ("vanilla", "原版天气"),
    ("clear", "强制晴朗"),
    ("blizzard", "暴风雪"),
    ("snow", "飘雪"),
    ("rain", "森林夜雨"),
    ("embers", "火山余烬"),
    ("sandstorm", "沙漠风沙"),
]
GARRISON_MODES = [
    ("off", "原版（无额外驻军）"),
    ("approach", "接近任务点伏击"),
    ("start", "开局全部任务点满驻"),
]
GARRISON_STYLES = [
    ("mixed", "常规混编守军"),
    ("heavy", "重甲精锐（坦克/巨兽/三脚架）"),
    ("rush", "高速突袭（狗/猎手/跳虫）"),
    ("boss", "含阵营 Boss 镇守"),
]
CONFUSE_MODES = [
    ("off", "原版（无干扰）"),
    ("periodic", "周期精神干扰（每45秒反转10秒）"),
    ("always", "全程按键反转"),
    ("strat_only", "仅搓招方向反转"),
]
CAM_SPIN_MODES = [
    ("0", "0° 原版"),
    ("90", "90° 侧视角"),
    ("180", "180° 上下颠倒"),
    ("spin", "缓慢自转（眩晕挑战）"),
]

# 每项：(id, key, type, default, label_zh)
WORLD_SPEC = [
    # 时间流速（_G.TIME_SCALE）
    (0, "time_scale", "f100", 1.0, "全局时间流速"),
    (1, "time_mode", "enum", "fixed", "时间变化模式"),
    # 昼夜与天气
    (2, "tod_mode", "enum", "vanilla", "地图昼夜模式"),
    (3, "tod_cycle_sec", "int", 120, "昼夜一整天周期（秒）"),
    (4, "weather", "enum", "vanilla", "强制天气粒子"),
    # 任务点驻军
    (5, "garrison_mode", "enum", "off", "任务点驻军模式"),
    (6, "garrison_count", "int", 12, "每任务点守军数量"),
    (7, "garrison_style", "enum", "mixed", "任务点守军兵种"),
    (8, "garrison_radius", "int", 28, "驻军警戒半径（米）"),
    # 撤离、任务与巡逻/警报生态
    (9, "extract_time", "int", 90, "撤离飞船倒计时（秒）"),
    (10, "obj_hold_speed", "f100", 1.0, "占点/防守进度倍率"),
    (11, "patrol_freq", "f100", 1.0, "巡逻刷新间隔倍率"),
    (12, "patrol_max", "f100", 1.0, "巡逻最大支数倍率"),
    (13, "wave_speed", "f100", 1.0, "警报波次间隔倍率"),
    (14, "despawn_dist", "int", 40, "敌人远离清理距离（米）"),
    # 地形、精神混乱、异常状态与镜头
    (15, "terrain_slow", "f100", 1.0, "雪地/深水减速倍率"),
    (16, "carry_slow", "f100", 1.0, "搬箱负重减速倍率"),
    (17, "confuse_mode", "enum", "off", "精神混乱模式"),
    (18, "status_mult", "f100", 1.0, "燃烧/毒素伤害时长倍率"),
    (19, "cam_dist", "int", 17, "镜头拉远距离（米）"),
    (20, "cam_spin", "enum", "0", "镜头旋转视角"),
]

WORLD_BY_ID = {r[0]: r for r in WORLD_SPEC}
WORLD_BY_KEY = {r[1]: r for r in WORLD_SPEC}
WORLD_ENUMS = {
    "time_mode": [k for k, _ in TIME_MODES],
    "tod_mode": [k for k, _ in TOD_MODES],
    "weather": [k for k, _ in WEATHER_MODES],
    "garrison_mode": [k for k, _ in GARRISON_MODES],
    "garrison_style": [k for k, _ in GARRISON_STYLES],
    "confuse_mode": [k for k, _ in CONFUSE_MODES],
    "cam_spin": [k for k, _ in CAM_SPIN_MODES],
}
DEFAULT_WORLD = {r[1]: r[3] for r in WORLD_SPEC}

HOST_ONLY_WORLD_KEYS = {
    "garrison_mode", "garrison_count", "garrison_style", "garrison_radius",
    "extract_time", "obj_hold_speed", "patrol_freq", "patrol_max", "wave_speed", "despawn_dist",
}


def clean_world(raw):
    out = dict(DEFAULT_WORLD)
    if not isinstance(raw, dict):
        return out
    for _id, key, typ, default, _lab in WORLD_SPEC:
        if key not in raw:
            continue
        v = raw[key]
        if typ == "int":
            try:
                out[key] = max(0, min(10000, int(v)))
            except (TypeError, ValueError):
                out[key] = default
        elif typ == "f100":
            try:
                out[key] = round(max(0.0, min(50.0, float(v))), 2)
            except (TypeError, ValueError):
                out[key] = default
        elif typ == "enum":
            opts = WORLD_ENUMS[key]
            out[key] = v if v in opts else default
    return out


def world_diff(raw):
    w = clean_world(raw)
    diff = {}
    for _id, key, typ, default, _lab in WORLD_SPEC:
        v = w[key]
        if typ == "f100":
            if abs(float(v) - float(default)) > 1e-6:
                diff[key] = v
        elif v != default:
            diff[key] = v
    if w["tod_mode"] != "cycle":
        diff.pop("tod_cycle_sec", None)
    if w["garrison_mode"] == "off":
        for k in ("garrison_count", "garrison_style", "garrison_radius"):
            diff.pop(k, None)
    return diff


def world_command(raw):
    diff = world_diff(raw)
    if not diff:
        return "reset"
    parts = []
    for k, v in sorted(diff.items()):
        if isinstance(v, float):
            parts.append(f"{k}={v:g}")
        else:
            parts.append(f"{k}={v}")
    return ";".join(parts)


def world_summary(raw):
    w = clean_world(raw)
    diff = world_diff(w)
    if not diff:
        return tr("全原版")
    parts = []
    if abs(w["time_scale"] - 1.0) > 1e-6 or w["time_mode"] != "fixed":
        tm_zh = tr(dict(TIME_MODES).get(w["time_mode"], ""))
        ts = f"×{w['time_scale']:g}" if abs(w["time_scale"] - 1.0) > 1e-6 else ""
        parts.append(T("时间流速 {0}", ts) + (f" ({tm_zh})" if w["time_mode"] != "fixed" else ""))
    if w["tod_mode"] == "cycle":
        parts.append(T("昼夜循环（{0} 秒/天）", w["tod_cycle_sec"]))
    elif w["tod_mode"] != "vanilla":
        parts.append(tr(dict(TOD_MODES).get(w["tod_mode"], w["tod_mode"])))
    if w["weather"] != "vanilla":
        parts.append(T("天气：{0}", tr(dict(WEATHER_MODES).get(w["weather"], w["weather"]))))
    if w["garrison_mode"] != "off":
        gm = tr("接近伏击" if w["garrison_mode"] == "approach" else "开局满驻")
        gs = tr({"mixed": "混编", "heavy": "重甲", "rush": "突袭", "boss": "含 Boss"}.get(w["garrison_style"], ""))
        parts.append(T("任务点驻军（{0} / {1} 只 {2}）", gm, w["garrison_count"], gs))
    if w["extract_time"] != 90:
        parts.append(T("撤离 {0} 秒", w["extract_time"]))
    if abs(w["obj_hold_speed"] - 1.0) > 1e-6:
        parts.append(T("占点速度 ×{0:g}", w["obj_hold_speed"]))
    if abs(w["patrol_freq"] - 1.0) > 1e-6 or abs(w["patrol_max"] - 1.0) > 1e-6:
        parts.append(T("巡逻（间隔 ×{0:g} / 上限 ×{1:g}）", w["patrol_freq"], w["patrol_max"]))
    if abs(w["wave_speed"] - 1.0) > 1e-6:
        parts.append(T("警报波次 ×{0:g}", w["wave_speed"]))
    if w["despawn_dist"] != 40:
        parts.append(T("脱战距离 {0}m", w["despawn_dist"]))
    if abs(w["terrain_slow"] - 1.0) > 1e-6:
        parts.append(tr("无视雪水减速") if w["terrain_slow"] == 0 else T("雪水减速 ×{0:g}", w["terrain_slow"]))
    if abs(w["carry_slow"] - 1.0) > 1e-6:
        parts.append(tr("搬箱不减速") if w["carry_slow"] == 0 else T("搬箱减速 ×{0:g}", w["carry_slow"]))
    if w["confuse_mode"] != "off":
        parts.append(tr(dict(CONFUSE_MODES).get(w["confuse_mode"], w["confuse_mode"])))
    if abs(w["status_mult"] - 1.0) > 1e-6:
        parts.append(T("火毒状态 ×{0:g}", w["status_mult"]))
    if w["cam_dist"] != 17:
        parts.append(T("镜头距离 {0}m", w["cam_dist"]))
    if w["cam_spin"] != "0":
        parts.append(T("镜头：{0}", tr(dict(CAM_SPIN_MODES).get(w["cam_spin"], w["cam_spin"]))))
    return tr("、").join(parts) or tr("全原版")


# ---------------------------------------------------------------- 第 3 层：ECA 触发规则积木
RULE_EVENTS = [
    (0, "kill", "击杀任意敌人"),
    (1, "kill_heavy", "击杀重甲/精英/Boss"),
    (2, "hit_enemy", "命中敌人"),
    (3, "take_damage", "受到伤害"),
    (4, "downed", "玩家倒地"),
    (5, "death", "玩家死亡"),
    (6, "reload", "换弹完成"),
    (7, "throw_strat", "投掷战备球"),
    (8, "pickup_sample", "拾取样本"),
    (9, "timer", "每隔周期（秒）"),
    (10, "dive_land", "鱼跃落地"),
    (11, "vip_damaged", "VIP 受到伤害"),
    (12, "vip_downed", "VIP 倒地"),
    (13, "obj_complete", "任务点完成"),
]
RULE_EVENT_BY_ID = {r[0]: r[1] for r in RULE_EVENTS}
RULE_EVENT_BY_KEY = {r[1]: r[0] for r in RULE_EVENTS}
RULE_EVENT_LABEL = {r[1]: r[2] for r in RULE_EVENTS}

# ECA v3 条件与目标（保留永久 ID）
RULE_CONDS = [
    (0, "always", "无条件（总是触发）"),
    (1, "hp_below", "自身血量低于 %"),
    (2, "var_ge", "计数器变量 ≥"),
    (3, "has_tag", "身上有标签 #"),
    (4, "dist_teammate_gt", "距最近队友大于(米)"),
    (5, "dist_extract_gt", "距撤离点大于(米)"),
    (6, "night_only", "仅夜晚/鬼城触发"),
    (7, "is_vip", "仅 VIP 触发"),
    (8, "vip_hp_below", "VIP 血量低于 %"),
]
RULE_COND_BY_ID = {r[0]: r[1] for r in RULE_CONDS}
RULE_COND_BY_KEY = {r[1]: r[0] for r in RULE_CONDS}
RULE_COND_LABEL = {r[1]: r[2] for r in RULE_CONDS}

RULE_TARGETS = [
    (0, "self", "自己"),
    (1, "all_players", "全队潜兵"),
    (2, "random_player", "随机 1 名队友"),
    (3, "near_enemies", "周围敌人"),
    (4, "boss", "场上 Boss"),
    (5, "vip", "仅 VIP 对象"),
    (6, "guards", "仅非 VIP 护卫"),
    (7, "juggernaut", "仅玩家大魔王"),
    (8, "potato", "仅持山芋者"),
]
RULE_TARGET_BY_ID = {r[0]: r[1] for r in RULE_TARGETS}
RULE_TARGET_BY_KEY = {r[1]: r[0] for r in RULE_TARGETS}
RULE_TARGET_LABEL = {r[1]: r[2] for r in RULE_TARGETS}

RULE_ACTIONS = [
    (0, "heal_pct", "回复血量 %", "回血比例(%)", 15),
    (1, "refill_mag", "补满当前弹匣", "回复比例(%)", 100),
    (2, "refill_ammo", "补充备用弹匣", "弹匣个数", 1),
    (3, "reduce_cd", "缩短战备冷却", "减少秒数", 5),
    (4, "dmg_buff", "提升伤害 %", "增伤比例(%)", 25),
    (5, "speed_buff", "提升移速 %", "加速比例(%)", 25),
    (6, "drop_strat", "原地呼叫战备", "战备", 0),
    (7, "spawn_boss", "召唤阵营 Boss", "数量", 1),
    (8, "god_brief", "获得短暂无敌", "持续秒数", 3),
    (9, "random_weapon", "随机切换武器", "模式", 1),
    (10, "bullet_time", "触发子弹时间（0.35×）", "持续秒数", 3),
    (11, "confuse_brief", "触发精神反转", "持续秒数", 4),
    (12, "ambush_here", "玩家身边伏击刷怪", "刷怪数量", 6),
    (13, "flash_night", "瞬间黑夜停电", "持续秒数", 15),
    (14, "add_var", "计数器变量 +N", "增量", 1),
    (15, "set_tag", "挂上状态标签 #", "标签号(1-9)", 1),
    (16, "clear_tag", "清除状态标签 #", "标签号(1-9)", 1),
    (17, "shrink_zone", "安全圈半径收缩(米)", "缩圈米数", 12),
    (18, "roll_pool", "抽取随机事件奖池", "奖池号", 1),
    (19, "swap_pos", "随机交换队友位置", "次数", 1),
    (20, "dive_boom", "原地引爆冲击波", "伤害", 450),
    (21, "scale_target", "改变目标体型(%)", "体型比例(%)", 180),
    (22, "heal_vip", "治疗 VIP 血量%", "回血比例(%)", 25),
    (23, "transfer_vip", "随机更换 VIP", "次数", 1),
    (24, "gravity_push", "震荡击飞冲击波", "伤害", 220),
    (25, "spawn_mines", "原地空投地雷阵", "次数", 1),
    (26, "orbital_rain", "触发轨道炮雨", "齐射轮数", 1),
]
RULE_ACTION_BY_ID = {r[0]: r[1] for r in RULE_ACTIONS}
RULE_ACTION_BY_KEY = {r[1]: r[0] for r in RULE_ACTIONS}
RULE_ACTION_LABEL = {r[1]: r[2] for r in RULE_ACTIONS}
RULE_ACTION_DEFAULT = {r[1]: r[4] for r in RULE_ACTIONS}

# 常用空投战备快捷表（ID 固定，保证编码超短；名称严格对齐原版 LoadoutSettings / ai/strat_fields.json）
RULE_DROP_STRATS = [
    (0, "stratagem_resupply", "补给箱"),
    (1, "stratagem_airstrike", "空袭"),
    (2, "stratagem_missile_strike", "撕裂者核弹"),
    (3, "stratagem_dive_bomb", "俯冲炸弹"),
    (4, "stratagem_staticfield", "静滞力场"),
    (5, "stratagem_railcannon_strike", "轨道磁轨炮"),
    (6, "stratagem_turret", "机枪炮台"),
    (7, "stratagem_minedrop", "反步兵地雷"),
    (8, "stratagem_artillery", "轨道重炮齐射"),
    (9, "stratagem_close_air_support", "近距空中支援"),
]
RULE_DROP_BY_ID = {r[0]: r[1] for r in RULE_DROP_STRATS}
RULE_DROP_BY_KEY = {r[1]: r[0] for r in RULE_DROP_STRATS}
RULE_DROP_LABEL = {r[1]: r[2] for r in RULE_DROP_STRATS}

# 运行时不读取 val 或不按 target 区分的 ECA 动作（供编辑器隐藏/提示，避免误导）
RULE_NO_VAL_ACTIONS = {"random_weapon", "swap_pos", "transfer_vip", "spawn_mines", "roll_pool"}
RULE_FIXED_TARGET_ACTIONS = {
    "bullet_time", "flash_night", "add_var", "set_tag", "clear_tag",
    "shrink_zone", "roll_pool", "swap_pos", "heal_vip", "transfer_vip", "spawn_boss",
}
RULE_GLOBAL_NOTE_ACTIONS = {"dmg_buff", "speed_buff", "god_brief", "confuse_brief", "random_weapon"}

# 开发者一键体验的脑洞模板
RULE_TEMPLATES = [
    ("嗜血狂战", {"event": "kill", "action": "heal_pct", "val": 12, "dur": 0, "chance": 100, "cd": 1}),
    ("斩将减CD", {"event": "kill_heavy", "action": "reduce_cd", "val": 8, "dur": 0, "chance": 100, "cd": 2}),
    ("样本叠伤", {"event": "pickup_sample", "action": "dmg_buff", "val": 8, "dur": 0, "chance": 100, "cd": 0}),
    ("倒地核爆", {"event": "downed", "action": "drop_strat", "val": 2, "dur": 0, "chance": 100, "cd": 15}),
    ("战地赌狗", {"event": "throw_strat", "action": "drop_strat", "val": 1, "dur": 0, "chance": 25, "cd": 8}),
    ("换弹加速", {"event": "reload", "action": "speed_buff", "val": 35, "dur": 4, "chance": 100, "cd": 4}),
    ("绝处逢生", {"event": "take_damage", "action": "god_brief", "val": 3, "dur": 3, "chance": 30, "cd": 15}),
    ("击杀回弹", {"event": "kill", "action": "refill_mag", "val": 100, "dur": 0, "chance": 50, "cd": 1}),
    ("子弹斩将", {"event": "kill_heavy", "action": "bullet_time", "val": 3, "dur": 3, "chance": 100, "cd": 8}),
    ("样本伏击", {"event": "pickup_sample", "action": "ambush_here", "val": 6, "dur": 0, "chance": 100, "cd": 5}),
    ("受击混乱", {"event": "take_damage", "action": "confuse_brief", "val": 4, "dur": 4, "chance": 40, "cd": 12}),
    ("倒地熄灯", {"event": "downed", "action": "flash_night", "val": 15, "dur": 15, "chance": 100, "cd": 20}),
    ("斩将奶VIP", {"event": "kill_heavy", "target": "vip", "action": "heal_vip", "val": 25, "dur": 0, "chance": 100, "cd": 4}),
    ("VIP受击震波", {"event": "vip_damaged", "target": "vip", "action": "gravity_push", "val": 260, "dur": 0, "chance": 100, "cd": 6}),
    ("VIP变巨无敌", {"event": "vip_damaged", "cond": "vip_hp_below", "cond_val": 40, "target": "vip", "action": "scale_target", "val": 240, "dur": 0, "chance": 100, "cd": 20}),
    ("任务轨道炮雨", {"event": "obj_complete", "target": "all_players", "action": "orbital_rain", "val": 1, "dur": 0, "chance": 100, "cd": 10}),
]


def clean_rule(r):
    if not isinstance(r, dict):
        return None
    ev = r.get("event")
    act = r.get("action")
    if ev not in RULE_EVENT_BY_KEY or act not in RULE_ACTION_BY_KEY:
        return None
    cond = r.get("cond") if r.get("cond") in RULE_COND_BY_KEY else "always"
    try:
        cond_val = max(0, min(1000, int(r.get("cond_val", 0))))
    except (TypeError, ValueError):
        cond_val = 0
    target = r.get("target") if r.get("target") in RULE_TARGET_BY_KEY else "self"
    try:
        val = max(0, min(5000, int(r.get("val", RULE_ACTION_DEFAULT[act]))))
    except (TypeError, ValueError):
        val = RULE_ACTION_DEFAULT[act]
    try:
        dur = max(0, min(600, int(r.get("dur", 0))))
    except (TypeError, ValueError):
        dur = 0
    try:
        chance = max(1, min(100, int(r.get("chance", 100))))
    except (TypeError, ValueError):
        chance = 100
    try:
        cd = max(0, min(600, int(r.get("cd", 0))))
    except (TypeError, ValueError):
        cd = 0
    if cond == "has_tag":
        cond_val = max(1, min(9, cond_val))
    if act == "drop_strat" and val not in RULE_DROP_BY_ID:
        val = 0
    return {
        "event": ev, "cond": cond, "cond_val": cond_val, "target": target,
        "action": act, "val": val, "dur": dur, "chance": chance, "cd": cd,
    }


def _rule_dedup_key(r):
    return (r["event"], r["cond"], r["cond_val"], r["target"], r["action"], r["val"], r["dur"], r["chance"], r["cd"])


def clean_rules(raw, limit=MAX_RULES, dedup=False):
    items = raw.get("rules") if isinstance(raw, dict) else raw
    if not isinstance(items, list):
        return []
    out = []
    seen = set()
    for item in items:
        c = clean_rule(item)
        if not c:
            continue
        if dedup:
            k = _rule_dedup_key(c)
            if k in seen:
                continue
            seen.add(k)
        out.append(c)
        if len(out) >= limit:
            break
    return out


def rule_text(r):
    ev = tr(RULE_EVENT_LABEL.get(r["event"], r["event"]))
    if r["event"] == "timer":
        ev = T("每 {0} 秒", max(5, r["cd"] or 30))
    cond = r.get("cond", "always")
    cval = r.get("cond_val", 0)
    ctext = ""
    if cond == "hp_below":
        ctext = T(" 且血量 < {0}%", cval)
    elif cond == "var_ge":
        ctext = T(" 且变量 ≥ {0}", cval)
    elif cond == "has_tag":
        ctext = T(" 且有标签 #{0}", cval)
    elif cond == "dist_teammate_gt":
        ctext = T(" 且距队友 > {0}m", cval)
    elif cond == "dist_extract_gt":
        ctext = T(" 且距撤离点 > {0}m", cval)
    elif cond == "night_only":
        ctext = tr(" 且处于黑夜")
    elif cond == "is_vip":
        ctext = tr(" 且触发者为 VIP")
    elif cond == "vip_hp_below":
        ctext = T(" 且 VIP 血量 < {0}%", cval)
    tgt = r.get("target", "self")
    ttext = "" if tgt == "self" else T("对 [{0}] ", tr(RULE_TARGET_LABEL.get(tgt, tgt)))
    act = r["action"]
    val = r["val"]
    dur = r["dur"]
    if act == "heal_pct":
        atext = T("回血 {0}%", val)
    elif act == "refill_mag":
        atext = tr("补满当前弹匣") if val >= 100 else T("当前弹匣 +{0}%", val)
    elif act == "refill_ammo":
        atext = T("备弹 +{0} 匣", val)
    elif act == "reduce_cd":
        atext = T("全战备冷却 -{0} 秒", val)
    elif act == "dmg_buff":
        atext = T("伤害 +{0}%", val) + (T(" ({0} 秒)", dur) if dur > 0 else tr(" (整局叠层)"))
    elif act == "speed_buff":
        atext = T("移速 +{0}%", val) + (T(" ({0} 秒)", dur) if dur > 0 else tr(" (整局叠层)"))
    elif act == "drop_strat":
        sname = tr(RULE_DROP_LABEL.get(RULE_DROP_BY_ID.get(val, ""), "补给箱"))
        atext = T("原地落「{0}」", sname)
    elif act == "spawn_boss":
        atext = T("刷出 {0} 只 Boss", max(1, val))
    elif act == "god_brief":
        atext = T("无敌 {0} 秒", max(1, val))
    elif act == "random_weapon":
        atext = tr("随机换枪")
    elif act == "bullet_time":
        atext = T("子弹时间 (0.35×) {0} 秒", max(1, val))
    elif act == "confuse_brief":
        atext = T("精神反转 {0} 秒", max(1, val))
    elif act == "ambush_here":
        atext = T("身边伏击刷 {0} 只怪", max(1, val))
    elif act == "flash_night":
        atext = T("瞬间黑夜 {0} 秒", max(1, val))
    elif act == "add_var":
        atext = T("计数器 +{0}", max(1, val))
    elif act == "set_tag":
        atext = T("挂上标签 #{0}", max(1, val)) + (f" ({dur}s)" if dur > 0 else "")
    elif act == "clear_tag":
        atext = T("清除标签 #{0}", max(1, val))
    elif act == "shrink_zone":
        atext = T("安全圈收缩 {0}m", max(5, val))
    elif act == "roll_pool":
        atext = tr("抽随机事件奖池")
    elif act == "swap_pos":
        atext = tr("随机互换队友位置")
    elif act == "dive_boom":
        atext = T("原地冲击波 ({0} 伤)", val)
    elif act == "scale_target":
        atext = T("体型变为 {0}%", max(40, val))
    elif act == "heal_vip":
        atext = T("治疗 VIP {0}%", max(1, val))
    elif act == "transfer_vip":
        atext = tr("随机更换 VIP")
    elif act == "gravity_push":
        atext = T("震荡击飞周围敌人 ({0} 伤)", val)
    elif act == "spawn_mines":
        atext = tr("原地空投地雷阵")
    elif act == "orbital_rain":
        atext = T("轨道炮雨 ×{0}", max(1, val))
    else:
        atext = f"{act}({val})"
    extra = []
    if r["chance"] < 100:
        extra.append(T("{0}% 概率", r["chance"]))
    if r["cd"] > 0 and r["event"] != "timer":
        extra.append(f"CD {r['cd']}s")
    tail = T("（{0}）", tr("，").join(extra)) if extra else ""
    return T("当 [{0}]{1} → {2}{3}{4}", ev, ctext, ttext, atext, tail)


def rules_summary(raw):
    rs = clean_rules(raw, limit=MAX_RULES * 2)
    if not rs:
        return tr("无触发规则")
    if len(rs) == 1:
        return rule_text(rs[0])
    return T("{0} 条规则：{1}…", len(rs), rule_text(rs[0]))


def rules_command(raw, limit=MAX_RULES * 2):
    rs = clean_rules(raw, limit=limit, dedup=True)
    if not rs:
        return "reset"
    parts = []
    for r in rs:
        act_param = RULE_DROP_BY_ID.get(r["val"], "stratagem_resupply") if r["action"] == "drop_strat" else str(r["val"])
        parts.append(
            f"{r['event']}:{r['action']}:{act_param}:{r['dur']}:{r['chance']}:{r['cd']}"
            f":{r.get('cond', 'always')}:{r.get('cond_val', 0)}:{r.get('target', 'self')}"
        )
    return "|".join(parts)


# ---------------------------------------------------------------- 静态索引字典（让二进制编码极致压缩）
@functools.lru_cache(maxsize=1)
def _dicts():
    ai_dir = Path(paths.ROOT) / "ai"

    # 1. Player paths
    from pages.player_editor import ROWS as P_ROWS
    player_paths = [p for _sec, rows in P_ROWS for p, *_ in rows]

    # 2. Enemy units & field paths
    enemy_units, enemy_paths = [], set()
    try:
        ed = json.loads((ai_dir / "enemy_fields.json").read_text(encoding="utf-8"))
        units = ed.get("units") or {}
        enemy_units = sorted(units.keys())
        for u in units.values():
            for sec in (u.get("fields") or u.get("sections") or []):
                if isinstance(sec, dict):
                    for f in sec.get("fields") or sec.get("rows") or []:
                        if isinstance(f, dict) and f.get("path"):
                            enemy_paths.add(f["path"])
                        elif isinstance(f, list) and f:
                            enemy_paths.add(f[0])
                    if sec.get("path"):
                        enemy_paths.add(sec["path"])
    except (OSError, ValueError):
        pass
    # 补充常用 enemy 路径（含 K-ON / common）
    for extra in (
        "health_info.health", "health_info.armor_max", "health_info.armor_min",
        "enemy_info.movement_speed", "enemy_info.rush_movement_speed",
        "enemy_info.turn_speed", "enemy_info.turret_turn_speed", "enemy_info.turret_turn_cooldown",
        "enemy_info.patrol_range", "enemy_info.encounter_countdown_time",
        "enemy_info.attack_range_shoot_min", "enemy_info.attack_range_shoot_max",
        "enemy_info.attack_range_shoot_preferred", "enemy_info.spawn_amount",
        "enemy_info.spawn_interval", "enemy_info.spawn_group_cooldown",
        "enemy_info.rush_distance", "enemy_info.power", "enemy_info.z_direction",
        "enemy_info.aim_time", "melee_info.power", "melee_info.duration",
        "weapon_info.power", "flocking_info.cohesion_factor",
        "flocking_info.separation_radius", "flocking_info.separation_factor",
        "flocking_info.update_nearby_entities_interval",
    ):
        enemy_paths.add(extra)
    enemy_paths = sorted(enemy_paths)

    # 3. Weapons & paths
    weapon_keys, weapon_paths = [], set()
    try:
        wd = json.loads((ai_dir / "weapon_fields.json").read_text(encoding="utf-8"))
        weapons = wd.get("weapons") or {}
        weapon_keys = sorted(weapons.keys())
        for c in wd.get("common") or []:
            if isinstance(c, dict) and c.get("key"):
                weapon_paths.add(c["key"])
            elif isinstance(c, str):
                weapon_paths.add(c)
        for w in weapons.values():
            for f in w.get("fields") or []:
                if isinstance(f, dict) and f.get("path"):
                    weapon_paths.add(f["path"])
    except (OSError, ValueError):
        pass
    for extra in ("damage", "firerate", "magazine", "reserve", "reload"):
        weapon_paths.add(extra)
    weapon_paths = sorted(weapon_paths)

    # 4. Strats & paths
    strat_keys, strat_paths = [], set()
    try:
        import private_overlay
        with open(private_overlay.path("ai/strat_fields.json"), encoding="utf-8") as f:
            sd = json.load(f)
        strats = sd.get("strats") or {}
        strat_keys = sorted(strats.keys())
        for c in sd.get("common") or []:
            if isinstance(c, dict) and c.get("key"):
                strat_paths.add(c["key"])
            elif isinstance(c, str):
                strat_paths.add(c)
        for s in strats.values():
            for f in s.get("fields") or []:
                if isinstance(f, dict) and f.get("path"):
                    strat_paths.add(f["path"])
    except (OSError, ValueError):
        pass
    for extra in ("cooldown_time", "activation_time", "num_uses", "patrol_alert_radius"):
        strat_paths.add(extra)
    strat_paths = sorted(strat_paths)

    # 5. Monsters for spawn
    monster_paths = []
    try:
        md = json.loads((ai_dir / "drill_monsters.json").read_text(encoding="utf-8"))
        ms = set()
        for items in (md.get("races") or {}).values():
            for m in items or []:
                if isinstance(m, dict) and m.get("path"):
                    ms.add(m["path"])
        monster_paths = sorted(ms)
    except (OSError, ValueError):
        pass

    return {
        "player_p": player_paths,
        "enemy_u": enemy_units,
        "enemy_p": enemy_paths,
        "weapon_u": weapon_keys,
        "weapon_p": weapon_paths,
        "strat_u": strat_keys,
        "strat_p": strat_paths,
        "monster": monster_paths,
    }


# ---------------------------------------------------------------- 底层紧凑二进制读写
def _put_varint(buf, n):
    n = int(n)
    if n < 0:
        raise ValueError("varint must be non-negative")
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            buf.append(b | 0x80)
        else:
            buf.append(b)
            break


def _get_varint(data, pos):
    shift = 0
    val = 0
    while True:
        if pos >= len(data):
            raise ValueError("代码不完整")
        b = data[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            return val, pos
        shift += 7
        if shift > 56:
            raise ValueError("数值格式异常")


def _put_zigzag(buf, n):
    n = int(n)
    _put_varint(buf, (n << 1) ^ (n >> 63))


def _get_zigzag(data, pos):
    v, pos = _get_varint(data, pos)
    return (v >> 1) ^ -(v & 1), pos


def _put_str(buf, s):
    raw = (s or "").encode("utf-8")
    _put_varint(buf, len(raw))
    buf.extend(raw)


def _get_str(data, pos):
    n, pos = _get_varint(data, pos)
    if pos + n > len(data):
        raise ValueError("字符串长度超出范围")
    return data[pos:pos + n].decode("utf-8"), pos + n


def _put_sym(buf, s, table):
    """字典命中：写 (idx + 1)；未命中：写 0 + 原始字符串。"""
    try:
        idx = table.index(s)
        _put_varint(buf, idx + 1)
    except ValueError:
        _put_varint(buf, 0)
        _put_str(buf, s)


def _get_sym(data, pos, table):
    idx, pos = _get_varint(data, pos)
    if idx == 0:
        return _get_str(data, pos)
    if idx - 1 >= len(table):
        raise ValueError("字典索引越界（可能由更新版本 HellBox 生成）")
    return table[idx - 1], pos


def _safe_float(v, default=None):
    try:
        fv = float(v)
        if not math.isfinite(fv):
            return default
        return fv
    except (TypeError, ValueError, OverflowError):
        return default


def _put_f100(buf, f):
    """常见两位小数倍率/数值用 zigzag varint(round(f*100)) 存，仅 1~2 字节。"""
    v = _safe_float(f)
    if v is None:
        raise ValueError(T("非法浮点数值：{0}", f))
    q = int(round(v * 100.0))
    if abs(q / 100.0 - v) < 1e-5 and -1000000 <= q <= 1000000:
        buf.append(0)
        _put_zigzag(buf, q)
    else:
        buf.append(1)
        try:
            buf.extend(struct.pack("<f", v))
        except (OverflowError, struct.error):
            raise ValueError(T("浮点数值超出范围：{0}", f))


def _get_f100(data, pos):
    if pos >= len(data):
        raise ValueError("浮点数据不完整")
    tag = data[pos]
    pos += 1
    if tag == 0:
        q, pos = _get_zigzag(data, pos)
        return round(q / 100.0, 2), pos
    if tag == 1:
        if pos + 4 > len(data):
            raise ValueError("浮点数据不完整")
        fv = struct.unpack("<f", data[pos:pos + 4])[0]
        if not math.isfinite(fv):
            raise ValueError("浮点数值无效")
        return round(fv, 4), pos + 4
    raise ValueError("未知数值编码")


def _put_ov_val(buf, val):
    """写属性覆写值：*倍率 / 数值 / bool / 字符串。"""
    s = str(val)
    if s.startswith("*"):
        fv = _safe_float(s[1:])
        if fv is None:
            buf.append(5)
            _put_str(buf, s)
            return
        buf.append(1)
        _put_f100(buf, fv)
    elif s in ("true", "True"):
        buf.append(2)
    elif s in ("false", "False"):
        buf.append(3)
    else:
        fv = _safe_float(s)
        if fv is not None:
            buf.append(4)
            _put_f100(buf, fv)
        else:
            buf.append(5)
            _put_str(buf, s)


def _get_ov_val(data, pos):
    if pos >= len(data):
        raise ValueError("覆写值不完整")
    tag = data[pos]
    pos += 1
    if tag == 1:
        v, pos = _get_f100(data, pos)
        return f"*{v:g}", pos
    if tag == 2:
        return "true", pos
    if tag == 3:
        return "false", pos
    if tag == 4:
        v, pos = _get_f100(data, pos)
        return f"{v:g}", pos
    if tag == 5:
        return _get_str(data, pos)
    raise ValueError("未知覆写值类型")


def _crc16(raw):
    crc = 0xFFFF
    for b in raw:
        crc ^= b << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


# ---------------------------------------------------------------- Base62 & Pure Digits
B62 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
B62_MAP = {c: i for i, c in enumerate(B62)}


def _bytes_to_base(raw, alphabet):
    # 头部补 0x01 防止丢失前导零字节
    n = int.from_bytes(b"\x01" + raw, "big")
    base = len(alphabet)
    out = []
    while n:
        n, r = divmod(n, base)
        out.append(alphabet[r])
    return "".join(reversed(out))


def _base_to_bytes(s, amap, base):
    n = 0
    for ch in s:
        if ch not in amap:
            raise ValueError(T("包含无法识别的字符：{0}", ch))
        n = n * base + amap[ch]
    if n <= 1:
        raise ValueError("代码内容无效")
    blen = (n.bit_length() + 7) // 8
    raw = n.to_bytes(blen, "big")
    if raw[0] != 1:
        raise ValueError("代码头校验失败")
    return raw[1:]


# ---------------------------------------------------------------- 打包与解包（核心）
def normalize_payload(payload):
    """清洗并精简修正参数负载（只保留非原版改动）。"""
    p = payload if isinstance(payload, dict) else {}
    out = {}

    # 1. player
    pl = p.get("player")
    if isinstance(pl, dict):
        common = {}
        for k, v in (pl.get("common") or {}).items():
            fv = _safe_float(v)
            if fv is not None and abs(fv - 1.0) > 1e-6:
                common[k] = round(fv, 2)
        god = pl.get("god") if pl.get("god") in ("heal", "true") else "off"
        if common or god != "off":
            d = {}
            if common:
                d["common"] = common
            if god != "off":
                d["god"] = god
            out["player"] = d

    # 2. enemy
    en = p.get("enemy")
    if isinstance(en, dict):
        common = {}
        for k, v in (en.get("common") or {}).items():
            fv = _safe_float(v)
            if fv is not None and abs(fv - 1.0) > 1e-6:
                common[k] = round(fv, 2)
        ov = {}
        for u, fs in (en.get("ov") or {}).items():
            if isinstance(fs, dict) and fs:
                ov[u] = dict(fs)
        if common or ov:
            d = {}
            if common:
                d["common"] = common
            if ov:
                d["ov"] = ov
            out["enemy"] = d

    # 3. spawn
    sp = p.get("spawn")
    if isinstance(sp, dict):
        clean_sp = {}
        for race in ("bugs", "cyborgs", "illuminates"):
            rd = sp.get(race)
            if isinstance(rd, dict) and rd:
                clean_sp[race] = copy.deepcopy(rd)
        if clean_sp:
            out["spawn"] = clean_sp

    # 4. weapon
    wp = p.get("weapon")
    if isinstance(wp, dict):
        common = {}
        for k, v in (wp.get("common") or {}).items():
            fv = _safe_float(v)
            if fv is not None and abs(fv - 1.0) > 1e-6:
                common[k] = round(fv, 2)
        ov = {}
        for u, fs in (wp.get("ov") or {}).items():
            if isinstance(fs, dict) and fs:
                ov[u] = dict(fs)
        if common or ov:
            d = {}
            if common:
                d["common"] = common
            if ov:
                d["ov"] = ov
            out["weapon"] = d

    # 5. strats
    for cat in ("blue", "red", "green", "vehicle", "yellow"):
        k = "strat_" + cat
        st = p.get(k)
        if isinstance(st, dict):
            common = {}
            for fp, v in (st.get("common") or {}).items():
                fv = _safe_float(v)
                if fv is not None and abs(fv - 1.0) > 1e-6:
                    common[fp] = round(fv, 2)
            ov = {}
            for u, fs in (st.get("ov") or {}).items():
                if isinstance(fs, dict) and fs:
                    ov[u] = dict(fs)
            if common or ov:
                d = {}
                if common:
                    d["common"] = common
                if ov:
                    d["ov"] = ov
                out[k] = d

    # 6. mechanics（旧侦察兵 boots_* 取出交给 fold_legacy_mods 折算进 K01 / K04，不再保留在 mechanics 中）
    raw_mech = p.get("mechanics")
    boots_mech = None
    if isinstance(raw_mech, dict) and any(k in raw_mech for k in ("boots_on", "boots_stamina", "boots_dmg_taken")):
        cm_mech = clean_mech(raw_mech)
        if cm_mech.get("boots_on"):
            boots_mech = {
                "boots_on": True,
                "boots_stamina": cm_mech.get("boots_stamina", True),
                "boots_dmg_taken": cm_mech.get("boots_dmg_taken", 1.5),
            }
    md = mech_diff(raw_mech)
    for _bk in ("boots_on", "boots_stamina", "boots_dmg_taken"):
        md.pop(_bk, None)
    if md:
        out["mechanics"] = md

    # 7. rules（保留合并后的最多 24 条规则）
    rs = clean_rules(p.get("rules"), limit=MAX_RULES * 2)
    if rs:
        out["rules"] = rs

    # 8. world（旧兼容层）
    wd = world_diff(p.get("world"))
    if wd:
        out["world"] = wd

    # 9 & 10. mods（永久 ID 特性卡片与控件）+ bindings（自由合体矩阵），先折算侦察兵与全体潜兵五项合体
    from pages import mod_registry as mr
    md2, bs, _fold_notes = mr.fold_all_players_bindings(p.get("mods"), p.get("bindings"), mech=boots_mech)
    if md2:
        out["mods"] = md2
    if bs:
        out["bindings"] = bs

    # 11 & 12. 话题 C：自定义天赋（最多 8 槽）与平台武器改造（39 把公开武器）
    from pages import custom_perks_spec as cps
    cperks = cps.clean_custom_perks(p.get("custom_perks"))
    if cperks:
        out["custom_perks"] = cperks
    wmods = cps.clean_weapon_mods(p.get("weapon_mods"))
    if wmods:
        out["weapon_mods"] = wmods

    # 13. 超级地球支援自选战备列表（drop_strats）
    dstrats = clean_drop_strats(p.get("drop_strats"))
    drop_active = bool((out.get("mechanics") or {}).get("drop_on")) or bool((out.get("mods") or {}).get("drop_on"))
    if dstrats and drop_active:
        out["drop_strats"] = dstrats

    # 14. N12～N15 快捷配怪（巡逻固定+随机池 & 警报/报复波次分组）
    from pages import n12_packs_spec as n12s
    n12p = n12s.clean_n12_packs(p.get("n12_packs"))
    if n12p:
        out["n12_packs"] = n12p

    return out


def _pack_common_ov(buf, d, u_table, p_table):
    common = sorted((d.get("common") or {}).items())
    ov = sorted((d.get("ov") or {}).items())
    _put_varint(buf, len(common))
    for path, mult in common:
        _put_sym(buf, path, p_table)
        _put_f100(buf, mult)
    _put_varint(buf, len(ov))
    for unit, fields in ov:
        _put_sym(buf, unit, u_table)
        f_items = sorted(fields.items())
        _put_varint(buf, len(f_items))
        for path, val in f_items:
            _put_sym(buf, path, p_table)
            _put_ov_val(buf, val)


def _unpack_common_ov(data, pos, u_table, p_table):
    d = {}
    nc, pos = _get_varint(data, pos)
    if nc:
        common = {}
        for _ in range(nc):
            path, pos = _get_sym(data, pos, p_table)
            mult, pos = _get_f100(data, pos)
            common[path] = mult
        d["common"] = common
    nu, pos = _get_varint(data, pos)
    if nu:
        ov = {}
        for _ in range(nu):
            unit, pos = _get_sym(data, pos, u_table)
            nf, pos = _get_varint(data, pos)
            fs = {}
            for _ in range(nf):
                path, pos = _get_sym(data, pos, p_table)
                val, pos = _get_ov_val(data, pos)
                fs[path] = val
            ov[unit] = fs
        d["ov"] = ov
    return d, pos


def _pack_body(payload, meta=None):
    dicts = _dicts()
    p = normalize_payload(payload)
    body = bytearray()

    # 节位图（varint，支持 >16 位）：
    # 0: meta, 1: player, 2: enemy, 3: spawn, 4: weapon,
    # 5..9: strat_blue/red/green/vehicle/yellow, 10: mechanics, 11: rules,
    # 12: world, 13: mods(pid<1000), 14: rules_v2, 15: bindings, 16: controls(pid>=1000)
    from pages import mod_registry as mr
    old_mods = {}
    ctl_mods = {}
    if "mods" in p:
        for k, v in p["mods"].items():
            meta2 = mr.PARAM_BY_KEY.get(k)
            if not meta2:
                continue
            if meta2["id"] >= 1000:
                ctl_mods[k] = v
            else:
                old_mods[k] = v

    mask = 0
    if meta and (meta.get("name") or meta.get("desc") or meta.get("color_idx", 0)):
        mask |= 1 << 0
    if "player" in p:
        mask |= 1 << 1
    if "enemy" in p:
        mask |= 1 << 2
    if "spawn" in p:
        mask |= 1 << 3
    if "weapon" in p:
        mask |= 1 << 4
    strat_cats = ("blue", "red", "green", "vehicle", "yellow")
    for i, cat in enumerate(strat_cats):
        if ("strat_" + cat) in p:
            mask |= 1 << (5 + i)
    if "mechanics" in p:
        mask |= 1 << 10
    if "rules" in p:
        has_v2 = any(r.get("cond", "always") != "always" or r.get("target", "self") != "self" for r in p["rules"])
        mask |= (1 << 14) if has_v2 else (1 << 11)
    if "world" in p:
        mask |= 1 << 12
    if old_mods:
        mask |= 1 << 13
    if "bindings" in p:
        mask |= 1 << 15
    if ctl_mods:
        mask |= 1 << 16
    if "custom_perks" in p:
        mask |= 1 << 17
    if "weapon_mods" in p:
        mask |= 1 << 18
    if "drop_strats" in p:
        mask |= 1 << 19
    if "n12_packs" in p:
        mask |= 1 << 20

    _put_varint(body, mask)

    if mask & (1 << 0):
        _put_str(body, (meta.get("name") or "")[:24])
        _put_str(body, (meta.get("desc") or "")[:64])
        body.append(int(meta.get("color_idx") or 0) & 0x07)

    if mask & (1 << 1):
        pl = p["player"]
        god_id = {"off": 0, "heal": 1, "true": 2}.get(pl.get("god", "off"), 0)
        body.append(god_id)
        common = sorted((pl.get("common") or {}).items())
        _put_varint(body, len(common))
        for path, mult in common:
            _put_sym(body, path, dicts["player_p"])
            _put_f100(body, mult)

    if mask & (1 << 2):
        _pack_common_ov(body, p["enemy"], dicts["enemy_u"], dicts["enemy_p"])

    if mask & (1 << 3):
        # spawn 结构较灵活，先做精简 JSON 写入（外层 zlib 会自动压得极小）
        _put_str(body, json.dumps(p["spawn"], ensure_ascii=False, separators=(",", ":")))

    if mask & (1 << 4):
        _pack_common_ov(body, p["weapon"], dicts["weapon_u"], dicts["weapon_p"])

    for i, cat in enumerate(strat_cats):
        if mask & (1 << (5 + i)):
            _pack_common_ov(body, p["strat_" + cat], dicts["strat_u"], dicts["strat_p"])

    if mask & (1 << 10):
        md = p["mechanics"]
        items = sorted(md.items(), key=lambda kv: MECH_BY_KEY[kv[0]][0])
        _put_varint(body, len(items))
        for k, v in items:
            fid, _k, typ, _def, _lab = MECH_BY_KEY[k]
            _put_varint(body, fid)
            if typ == "bool":
                body.append(1 if v else 0)
            elif typ == "int":
                _put_varint(body, int(v))
            elif typ == "f100":
                _put_f100(body, v)
            elif typ == "enum":
                _put_varint(body, MECH_ENUMS[k].index(v))

    if mask & (1 << 11):
        rs = p["rules"]
        _put_varint(body, len(rs))
        for r in rs:
            body.append(RULE_EVENT_BY_KEY[r["event"]])
            body.append(RULE_ACTION_BY_KEY[r["action"]])
            _put_varint(body, r["val"])
            _put_varint(body, r["dur"])
            body.append(r["chance"])
            _put_varint(body, r["cd"])

    if mask & (1 << 12):
        wd = p["world"]
        items = sorted(wd.items(), key=lambda kv: WORLD_BY_KEY[kv[0]][0])
        _put_varint(body, len(items))
        for k, v in items:
            fid, _k, typ, _def, _lab = WORLD_BY_KEY[k]
            _put_varint(body, fid)
            if typ == "int":
                _put_varint(body, int(v))
            elif typ == "f100":
                _put_f100(body, v)
            elif typ == "enum":
                _put_varint(body, WORLD_ENUMS[k].index(v))

    if mask & (1 << 13):
        items = sorted(old_mods.items(), key=lambda kv: mr.PARAM_BY_KEY[kv[0]]["id"])
        _put_varint(body, len(items))
        for k, v in items:
            meta2 = mr.PARAM_BY_KEY[k]
            _put_varint(body, meta2["id"])
            typ = meta2["type"]
            if typ == "bool":
                body.append(1 if v else 0)
            elif typ == "int":
                _put_varint(body, int(v))
            elif typ == "f100":
                _put_f100(body, v)
            elif typ == "enum":
                opts = [o[0] for o in meta2["opts"]]
                _put_varint(body, opts.index(v))

    if mask & (1 << 14):
        rs = p["rules"]
        _put_varint(body, len(rs))
        for r in rs:
            body.append(RULE_EVENT_BY_KEY[r["event"]])
            body.append(RULE_COND_BY_KEY[r.get("cond", "always")])
            _put_varint(body, r.get("cond_val", 0))
            body.append(RULE_TARGET_BY_KEY[r.get("target", "self")])
            body.append(RULE_ACTION_BY_KEY[r["action"]])
            _put_varint(body, r["val"])
            _put_varint(body, r["dur"])
            body.append(r["chance"])
            _put_varint(body, r["cd"])

    if mask & (1 << 15):
        bs = p["bindings"]
        _put_varint(body, len(bs))
        for b in bs:
            tid = mr.BIND_TARGET_BY_KEY[b["target"]][0]
            espec = mr.BIND_EFFECT_BY_KEY[b["effect"]]
            eid, typ = espec[0], espec[3]
            _put_varint(body, tid)
            _put_varint(body, eid)
            if typ == "f100":
                _put_f100(body, b["val"])
            else:
                _put_varint(body, int(b["val"]))

    if mask & (1 << 16):
        # 节位 16：控件字段（pid >= 1000），每条自带 1 字节类型码以便向前兼容跳过未知 pid
        # 类型码：0=bool, 1=int(zigzag), 2=f100, 3=enum(varint 选项序号), 4=str
        items = sorted(ctl_mods.items(), key=lambda kv: mr.PARAM_BY_KEY[kv[0]]["id"])
        _put_varint(body, len(items))
        for k, v in items:
            meta2 = mr.PARAM_BY_KEY[k]
            _put_varint(body, meta2["id"])
            typ = meta2["type"]
            if typ == "bool":
                body.append(0)
                body.append(1 if v else 0)
            elif typ == "int":
                body.append(1)
                _put_zigzag(body, int(v))
            elif typ == "f100":
                body.append(2)
                _put_f100(body, v)
            elif typ == "enum":
                opts = [o[0] for o in meta2["opts"]]
                body.append(3)
                _put_varint(body, opts.index(v))
            else:
                body.append(4)
                _put_str(body, str(v))

    if mask & (1 << 17):
        # 节位 17：自定义天赋段（长度前缀 + 版本字节 + 自描述词条类型码，老解码器天然静默忽略）
        from pages import custom_perks_spec as cps
        sec = bytearray()
        sec.append(1)  # ver = 1
        perks = p["custom_perks"]
        _put_varint(sec, len(perks))
        for pk in perks:
            sec.append(int(pk["icon"]) & 0xFF)
            _put_str(sec, pk["name"])
            _put_str(sec, pk.get("desc") or "")
            affs = sorted(pk["affixes"].items(), key=lambda kv: cps.PERK_AFFIX_BY_KEY[kv[0]]["id"])
            _put_varint(sec, len(affs))
            for ak, av in affs:
                aspec = cps.PERK_AFFIX_BY_KEY[ak]
                _put_varint(sec, aspec["id"])
                typ = aspec["type"]
                if typ == "bool":
                    sec.append(0)
                    sec.append(1 if av else 0)
                elif typ == "int":
                    sec.append(1)
                    _put_zigzag(sec, int(av))
                elif typ == "f100":
                    sec.append(2)
                    _put_f100(sec, av)
                elif typ == "enum":
                    opts = [o[0] for o in aspec["opts"]]
                    sec.append(3)
                    _put_varint(sec, opts.index(av))
        _put_varint(body, len(sec))
        body.extend(sec)

    if mask & (1 << 18):
        # 节位 18：平台武器改造段（长度前缀 + 版本字节 + 自描述词条类型码，老解码器天然静默忽略）
        from pages import custom_perks_spec as cps
        sec = bytearray()
        sec.append(1)  # ver = 1
        witems = sorted(p["weapon_mods"].items(), key=lambda kv: cps.WEAPON_BY_KEY[kv[0]]["id"])
        _put_varint(sec, len(witems))
        for wk, mods in witems:
            _put_varint(sec, cps.WEAPON_BY_KEY[wk]["id"])
            mitems = sorted(mods.items(), key=lambda kv: cps.WEAPON_MOD_BY_KEY[kv[0]]["id"])
            _put_varint(sec, len(mitems))
            for mk, mv in mitems:
                mspec = cps.WEAPON_MOD_BY_KEY[mk]
                _put_varint(sec, mspec["id"])
                typ = mspec["type"]
                if typ == "bool":
                    sec.append(0)
                    sec.append(1 if mv else 0)
                elif typ == "int":
                    sec.append(1)
                    _put_zigzag(sec, int(mv))
                elif typ == "f100":
                    sec.append(2)
                    _put_f100(sec, mv)
                elif typ == "enum":
                    opts = [o[0] for o in mspec["opts"]]
                    sec.append(3)
                    _put_varint(sec, opts.index(mv))
        _put_varint(body, len(sec))
        body.extend(sec)

    if mask & (1 << 19):
        # 节位 19：超级地球支援自选战备列表（长度前缀 + 版本字节 + strat_u 符号索引表，老解码器天然静默忽略）
        sec = bytearray()
        sec.append(1)  # ver = 1
        dlist = clean_drop_strats(p.get("drop_strats"))
        _put_varint(sec, len(dlist))
        for sk in dlist:
            _put_sym(sec, sk, dicts["strat_u"])
        _put_varint(body, len(sec))
        body.extend(sec)

    if mask & (1 << 20):
        # 节位 20：N12～N15 快捷配怪段（长度前缀 + 版本字节，老解码器天然静默忽略）
        from pages import n12_packs_spec as n12s
        sec = n12s.pack_n12_packs(p.get("n12_packs"))
        _put_varint(body, len(sec))
        body.extend(sec)

    return bytes(body)


def _unpack_body(body):
    dicts = _dicts()
    pos = 0
    mask, pos = _get_varint(body, pos)
    meta = {"name": "", "desc": "", "color_idx": 0}
    p = {}

    if mask & (1 << 0):
        meta["name"], pos = _get_str(body, pos)
        meta["desc"], pos = _get_str(body, pos)
        if pos >= len(body):
            raise ValueError("元信息不完整")
        meta["color_idx"] = body[pos] & 0x07
        pos += 1

    if mask & (1 << 1):
        if pos >= len(body):
            raise ValueError("潜兵段不完整")
        god = {0: "off", 1: "heal", 2: "true"}.get(body[pos], "off")
        pos += 1
        nc, pos = _get_varint(body, pos)
        common = {}
        for _ in range(nc):
            path, pos = _get_sym(body, pos, dicts["player_p"])
            mult, pos = _get_f100(body, pos)
            common[path] = mult
        d = {}
        if common:
            d["common"] = common
        if god != "off":
            d["god"] = god
        p["player"] = d

    if mask & (1 << 2):
        p["enemy"], pos = _unpack_common_ov(body, pos, dicts["enemy_u"], dicts["enemy_p"])

    if mask & (1 << 3):
        s, pos = _get_str(body, pos)
        p["spawn"] = json.loads(s)

    if mask & (1 << 4):
        p["weapon"], pos = _unpack_common_ov(body, pos, dicts["weapon_u"], dicts["weapon_p"])

    strat_cats = ("blue", "red", "green", "vehicle", "yellow")
    for i, cat in enumerate(strat_cats):
        if mask & (1 << (5 + i)):
            p["strat_" + cat], pos = _unpack_common_ov(body, pos, dicts["strat_u"], dicts["strat_p"])

    if mask & (1 << 10):
        nm, pos = _get_varint(body, pos)
        md = {}
        for _ in range(nm):
            fid, pos = _get_varint(body, pos)
            spec = MECH_BY_ID.get(fid)
            if not spec:
                raise ValueError(T("未知机制字段 ID={0}（请更新 HellBox）", fid))
            _id, key, typ, _def, _lab = spec
            if typ == "bool":
                if pos >= len(body):
                    raise ValueError("机制段不完整")
                md[key] = body[pos] != 0
                pos += 1
            elif typ == "int":
                md[key], pos = _get_varint(body, pos)
            elif typ == "f100":
                md[key], pos = _get_f100(body, pos)
            elif typ == "enum":
                eidx, pos = _get_varint(body, pos)
                opts = MECH_ENUMS[key]
                if eidx >= len(opts):
                    raise ValueError("机制枚举值越界")
                md[key] = opts[eidx]
        p["mechanics"] = md

    if mask & (1 << 11):
        nr, pos = _get_varint(body, pos)
        rs = []
        for _ in range(nr):
            if pos + 2 > len(body):
                raise ValueError("规则段不完整")
            ev_id, act_id = body[pos], body[pos + 1]
            pos += 2
            val, pos = _get_varint(body, pos)
            dur, pos = _get_varint(body, pos)
            if pos >= len(body):
                raise ValueError("规则概率不完整")
            chance = body[pos]
            pos += 1
            cd, pos = _get_varint(body, pos)
            ev = RULE_EVENT_BY_ID.get(ev_id)
            act = RULE_ACTION_BY_ID.get(act_id)
            if ev and act:
                rs.append({"event": ev, "action": act, "val": val, "dur": dur, "chance": chance, "cd": cd})
        p["rules"] = clean_rules(rs, limit=MAX_RULES * 2)

    if mask & (1 << 12):
        nw, pos = _get_varint(body, pos)
        wd = {}
        for _ in range(nw):
            fid, pos = _get_varint(body, pos)
            spec = WORLD_BY_ID.get(fid)
            if not spec:
                raise ValueError(T("未知世界规则字段 ID={0}（请更新 HellBox）", fid))
            _id, key, typ, _def, _lab = spec
            if typ == "int":
                wd[key], pos = _get_varint(body, pos)
            elif typ == "f100":
                wd[key], pos = _get_f100(body, pos)
            elif typ == "enum":
                eidx, pos = _get_varint(body, pos)
                opts = WORLD_ENUMS[key]
                if eidx >= len(opts):
                    raise ValueError("世界规则枚举值越界")
                wd[key] = opts[eidx]
        p["world"] = wd

    if mask & (1 << 13):
        from pages import mod_registry as mr
        nm2, pos = _get_varint(body, pos)
        md2 = {}
        for _ in range(nm2):
            pid, pos = _get_varint(body, pos)
            meta2 = mr.PARAM_BY_ID.get(pid)
            if not meta2:
                # 第 13 节老格式不带类型字节：已退役 pid 查 RETIRED_PARAMS 按类型读完丢弃；
                # 未登记的未知 pid 无法确定字节长度，是唯一不能安静跳过的情况。
                rtyp = mr.RETIRED_PARAMS.get(pid)
                if not rtyp:
                    raise ValueError(T("未知永久参数 ID={0}（请升级 HellBox）", pid))
                if rtyp == "bool":
                    if pos >= len(body):
                        raise ValueError("扩展玩法段不完整")
                    pos += 1
                elif rtyp == "int" or rtyp == "enum":
                    _, pos = _get_varint(body, pos)
                elif rtyp == "f100":
                    _, pos = _get_f100(body, pos)
                else:
                    raise ValueError(T("未知永久参数 ID={0}（请升级 HellBox）", pid))
                continue
            key = meta2["key"]
            typ = meta2["type"]
            if typ == "bool":
                if pos >= len(body):
                    raise ValueError("扩展玩法段不完整")
                md2[key] = body[pos] != 0
                pos += 1
            elif typ == "int":
                md2[key], pos = _get_varint(body, pos)
            elif typ == "f100":
                md2[key], pos = _get_f100(body, pos)
            elif typ == "enum":
                eidx, pos = _get_varint(body, pos)
                opts = [o[0] for o in meta2["opts"]]
                if eidx < len(opts):
                    md2[key] = opts[eidx]
        p["mods"] = md2

    if mask & (1 << 14):
        nr, pos = _get_varint(body, pos)
        rs = []
        for _ in range(nr):
            if pos + 2 > len(body):
                raise ValueError("ECA v2 规则段不完整")
            ev_id, cond_id = body[pos], body[pos + 1]
            pos += 2
            cond_val, pos = _get_varint(body, pos)
            if pos + 2 > len(body):
                raise ValueError("ECA v2 目标/动作段不完整")
            tgt_id, act_id = body[pos], body[pos + 1]
            pos += 2
            val, pos = _get_varint(body, pos)
            dur, pos = _get_varint(body, pos)
            if pos >= len(body):
                raise ValueError("ECA v2 概率不完整")
            chance = body[pos]
            pos += 1
            cd, pos = _get_varint(body, pos)
            ev = RULE_EVENT_BY_ID.get(ev_id)
            act = RULE_ACTION_BY_ID.get(act_id)
            if ev and act:
                rs.append({
                    "event": ev,
                    "cond": RULE_COND_BY_ID.get(cond_id, "always"),
                    "cond_val": cond_val,
                    "target": RULE_TARGET_BY_ID.get(tgt_id, "self"),
                    "action": act, "val": val, "dur": dur, "chance": chance, "cd": cd,
                })
        p["rules"] = clean_rules(rs, limit=MAX_RULES * 2)

    if mask & (1 << 15):
        from pages import mod_registry as mr
        nb, pos = _get_varint(body, pos)
        bs = []
        for _ in range(nb):
            tid, pos = _get_varint(body, pos)
            eid, pos = _get_varint(body, pos)
            tspec = mr.BIND_TARGET_BY_ID.get(tid)
            espec = mr.BIND_EFFECT_BY_ID.get(eid)
            if not espec:
                rtyp = mr.RETIRED_BIND_EFFECTS.get(eid)
                if not rtyp:
                    raise ValueError(T("未知自由合体项 T={0}/E={1}（请升级 HellBox）", tid, eid))
                if rtyp == "f100":
                    _, pos = _get_f100(body, pos)
                else:
                    _, pos = _get_varint(body, pos)
                continue
            if espec[3] == "f100":
                val, pos = _get_f100(body, pos)
            else:
                val, pos = _get_varint(body, pos)
            if tspec:
                bs.append({"target": tspec[1], "effect": espec[1], "val": val})
        p["bindings"] = bs

    if mask & (1 << 16):
        from pages import mod_registry as mr
        _tmap = {"bool": 0, "int": 1, "f100": 2, "enum": 3, "str": 4}
        nc, pos = _get_varint(body, pos)
        md_ctl = dict(p.get("mods") or {})
        for _ in range(nc):
            pid, pos = _get_varint(body, pos)
            if pos >= len(body):
                raise ValueError("控件段不完整")
            tcode = body[pos]
            pos += 1
            if tcode == 0:
                if pos >= len(body):
                    raise ValueError("控件段不完整")
                raw_v = body[pos] != 0
                pos += 1
            elif tcode == 1:
                raw_v, pos = _get_zigzag(body, pos)
            elif tcode == 2:
                raw_v, pos = _get_f100(body, pos)
            elif tcode == 3:
                raw_v, pos = _get_varint(body, pos)
            elif tcode == 4:
                raw_v, pos = _get_str(body, pos)
            else:
                raise ValueError(T("未知控件字段类型码={0}（请升级 HellBox）", tcode))
            meta2 = mr.PARAM_BY_ID.get(pid)
            if not meta2:
                continue
            if _tmap.get(meta2["type"]) != tcode:
                continue
            if tcode == 3:
                opts = [o[0] for o in (meta2.get("opts") or ())]
                if raw_v < 0 or raw_v >= len(opts):
                    continue
                val = opts[raw_v]
            else:
                val = raw_v
                rng = meta2.get("range")
                if rng and tcode in (1, 2):
                    lo, hi = rng[0], rng[1]
                    if val < lo - 1e-6 or val > hi + 1e-6:
                        continue
            md_ctl[meta2["key"]] = val
        p["mods"] = md_ctl

    if mask & (1 << 17):
        from pages import custom_perks_spec as cps
        seg_len, pos = _get_varint(body, pos)
        seg_end = pos + seg_len
        if seg_end > len(body):
            raise ValueError("自定义天赋段不完整")
        spos = pos
        pos = seg_end
        if spos < seg_end:
            sver = body[spos]
            spos += 1
            if sver == 1:
                _tmap = {"bool": 0, "int": 1, "f100": 2, "enum": 3}
                n_perks, spos = _get_varint(body, spos)
                perks = []
                for _ in range(n_perks):
                    if spos >= seg_end:
                        break
                    icon_idx = body[spos]
                    spos += 1
                    pname, spos = _get_str(body, spos)
                    pdesc, spos = _get_str(body, spos)
                    n_aff, spos = _get_varint(body, spos)
                    affixes = {}
                    for _ in range(n_aff):
                        aid, spos = _get_varint(body, spos)
                        if spos >= seg_end:
                            break
                        tcode = body[spos]
                        spos += 1
                        if tcode == 0:
                            if spos >= seg_end:
                                break
                            raw_v = body[spos] != 0
                            spos += 1
                        elif tcode == 1:
                            raw_v, spos = _get_zigzag(body, spos)
                        elif tcode == 2:
                            raw_v, spos = _get_f100(body, spos)
                        elif tcode == 3:
                            raw_v, spos = _get_varint(body, spos)
                        elif tcode == 4:
                            raw_v, spos = _get_str(body, spos)
                        else:
                            spos = seg_end
                            break
                        aspec = cps.PERK_AFFIX_BY_ID.get(aid)
                        if not aspec or _tmap.get(aspec["type"]) != tcode:
                            continue
                        if tcode == 3:
                            opts = [o[0] for o in aspec["opts"]]
                            if 0 <= raw_v < len(opts):
                                affixes[aspec["key"]] = opts[raw_v]
                        else:
                            affixes[aspec["key"]] = raw_v
                    perks.append({"icon": icon_idx, "name": pname, "desc": pdesc, "affixes": affixes})
                cperks = cps.clean_custom_perks(perks)
                if cperks:
                    p["custom_perks"] = cperks

    if mask & (1 << 18):
        from pages import custom_perks_spec as cps
        seg_len, pos = _get_varint(body, pos)
        seg_end = pos + seg_len
        if seg_end > len(body):
            raise ValueError("武器改造段不完整")
        spos = pos
        pos = seg_end
        if spos < seg_end:
            sver = body[spos]
            spos += 1
            if sver == 1:
                _tmap = {"bool": 0, "int": 1, "f100": 2, "enum": 3}
                n_weps, spos = _get_varint(body, spos)
                wmods = {}
                for _ in range(n_weps):
                    if spos >= seg_end:
                        break
                    wid, spos = _get_varint(body, spos)
                    n_m, spos = _get_varint(body, spos)
                    wmeta = cps.WEAPON_BY_ID.get(wid)
                    cur_m = {}
                    for _ in range(n_m):
                        mid, spos = _get_varint(body, spos)
                        if spos >= seg_end:
                            break
                        tcode = body[spos]
                        spos += 1
                        if tcode == 0:
                            if spos >= seg_end:
                                break
                            raw_v = body[spos] != 0
                            spos += 1
                        elif tcode == 1:
                            raw_v, spos = _get_zigzag(body, spos)
                        elif tcode == 2:
                            raw_v, spos = _get_f100(body, spos)
                        elif tcode == 3:
                            raw_v, spos = _get_varint(body, spos)
                        elif tcode == 4:
                            raw_v, spos = _get_str(body, spos)
                        else:
                            spos = seg_end
                            break
                        mspec = cps.WEAPON_MOD_BY_ID.get(mid)
                        if not mspec or _tmap.get(mspec["type"]) != tcode:
                            continue
                        if tcode == 3:
                            opts = [o[0] for o in mspec["opts"]]
                            if 0 <= raw_v < len(opts):
                                cur_m[mspec["key"]] = opts[raw_v]
                        else:
                            cur_m[mspec["key"]] = raw_v
                    if wmeta and cur_m:
                        wmods[wmeta["key"]] = cur_m
                cleaned_w = cps.clean_weapon_mods(wmods)
                if cleaned_w:
                    p["weapon_mods"] = cleaned_w

    if mask & (1 << 19):
        seg_len, pos = _get_varint(body, pos)
        seg_end = pos + seg_len
        if seg_end > len(body):
            raise ValueError("空投自选战备段不完整")
        spos = pos
        pos = seg_end
        if spos < seg_end:
            sver = body[spos]
            spos += 1
            if sver == 1:
                nd, spos = _get_varint(body, spos)
                dlist = []
                for _ in range(nd):
                    if spos >= seg_end:
                        break
                    sk, spos = _get_sym(body, spos, dicts["strat_u"])
                    dlist.append(sk)
                cleaned_d = clean_drop_strats(dlist)
                if cleaned_d:
                    p["drop_strats"] = cleaned_d

    if mask & (1 << 20):
        seg_len, pos = _get_varint(body, pos)
        seg_end = pos + seg_len
        if seg_end > len(body):
            raise ValueError("N12 编队段不完整")
        seg_bytes = body[pos:seg_end]
        pos = seg_end
        from pages import n12_packs_spec as n12s
        cleaned_n12 = n12s.unpack_n12_packs(seg_bytes)
        if cleaned_n12:
            p["n12_packs"] = cleaned_n12

    return meta, normalize_payload(p)


def encode_code(payload, meta=None, fmt="short", include_meta=True):
    """
    编码为极短分享码：
      fmt="short"  -> H1 + Base62（数字+字母，最短，双击可整串选中）
      fmt="digits" -> 81 + 纯数字 0-9（全数字，支持任意空格/短横线分段）
    """
    body = _pack_body(payload, meta if include_meta else None)
    comp = zlib.compress(body, level=9)
    if len(comp) < len(body):
        hdr = 0x11  # ver=1 (low nibble 1), compressed=1 (bit 4)
        blob = bytes([hdr]) + comp
    else:
        hdr = 0x01  # ver=1, raw
        blob = bytes([hdr]) + body
    crc = _crc16(blob)
    packet = blob + struct.pack(">H", crc)
    if fmt == "digits":
        return "81" + _bytes_to_base(packet, "0123456789")
    return "H1" + _bytes_to_base(packet, B62)


def decode_code(code_str):
    """解码分享码，自动识别 P1（极短预设码）、H1（超短码）与 81（纯数字码）。返回 (meta, payload)。"""
    s = "".join((code_str or "").split()).replace("-", "")
    if len(s) < 3:
        raise ValueError(tr("分享码太短，请粘贴完整的分享码。"))
    if s.startswith(("P1", "p1")) and s[2:].isdigit():
        from pages import random_gameplay as rg
        pid = int(s[2:])
        preset = rg.OFFICIAL_BY_PID.get(pid)
        if not preset:
            raise ValueError(T("未找到官方模式预设 P1{0}。", pid))
        return (
            {"name": tr(preset["name"]), "desc": tr(preset["desc"]), "color_idx": preset["color_idx"]},
            normalize_payload(copy.deepcopy(preset["payload"])),
        )
    if s.startswith(("H1", "h1")):
        packet = _base_to_bytes(s[2:], B62_MAP, 62)
    elif s.startswith("81") and s.isdigit():
        packet = _base_to_bytes(s[2:], {str(i): i for i in range(10)}, 10)
    else:
        raise ValueError(tr("无法识别的分享码前缀（应以 H1、81 或 P1 开头）。"))
    if len(packet) < 4:
        raise ValueError(tr("分享码内容损坏。"))
    blob, crc_bytes = packet[:-2], packet[-2:]
    want_crc = struct.unpack(">H", crc_bytes)[0]
    if _crc16(blob) != want_crc:
        raise ValueError(tr("分享码校验不通过（可能漏复制了字符或打错字）。"))
    hdr = blob[0]
    ver = hdr & 0x0F
    if ver != 1:
        raise ValueError(T("不支持的分享码版本 v{0}（请升级 HellBox）。", ver))
    compressed = bool(hdr & 0x10)
    try:
        raw_body = zlib.decompress(blob[1:]) if compressed else blob[1:]
    except zlib.error:
        raise ValueError(tr("分享码压缩数据损坏。"))
    try:
        meta, payload = _unpack_body(raw_body)
    except ValueError:
        raise
    except (UnicodeDecodeError, struct.error, json.JSONDecodeError, KeyError, IndexError, OverflowError):
        raise ValueError(tr("分享码数据格式损坏。"))
    return meta, payload


def migrate_legacy_to_mods(payload):
    """将 V1.20-alpha 旧分享码里的 world / mechanics 字段迁移到永久 mods 注册表，消除幽灵块。"""
    from pages import mod_registry as mr
    p = normalize_payload(payload)
    if "world" not in p and "mechanics" not in p:
        return p
    out = copy.deepcopy(p)
    mods = mr.clean_mods(out.get("mods"))
    if "world" in out:
        for k, v in out.pop("world").items():
            if k in mr.PARAM_BY_KEY:
                mods[k] = v
    if "mechanics" in out:
        mech = out.pop("mechanics")
        for k, v in mech.items():
            if k == "sidearm" and v == "saber":
                mods["sidearm_saber"] = True
            elif k == "env_mode" and v == "ghost_town":
                mods["tod_mode"] = "ghost_town"
            elif k == "env_mode" and v == "blackout":
                mods["blackout_interval"] = int(mech.get("blackout_interval") or 60)
            elif k in mr.PARAM_BY_KEY:
                mods[k] = v
    md = mr.mods_diff(mods)
    if md:
        out["mods"] = md
    return normalize_payload(out)


# ---------------------------------------------------------------- 语义分析与人话说明书
def payload_empty(payload):
    return not normalize_payload(payload)


def needs_boss_multi(payload):
    """判断负载是否触发 Boss 入侵/召唤或三族怪物混编（单人可直接玩，联机需开启多人拓展防野人缺包）。"""
    p = normalize_payload(payload)
    m = p.get("mods") or {}
    if m.get("boss_on") or m.get("mix_race_on"):
        return True
    if m.get("garrison_mode") and m.get("garrison_mode") != "off" and m.get("garrison_style") == "boss":
        return True
    if m.get("vip_mode") and m.get("vip_on_death") == "boss":
        return True
    mech = p.get("mechanics") or {}
    if mech.get("boss_on"):
        return True
    w = p.get("world") or {}
    if w.get("garrison_mode") and w.get("garrison_mode") != "off" and w.get("garrison_style") == "boss":
        return True
    for r in (p.get("rules") or []):
        if r.get("action") == "spawn_boss":
            return True
    return False


_TEAM_BIND_EFFECTS = {"hp_mult", "dmg_taken", "corpse_boom"}


def modifier_scope(payload):
    """返回：
    - 'team' ：仅房主生效，野人无需装 HellBox
    - 'multi'：房主权威但含 Boss 召唤，单人可直接玩，联机需开启多人拓展
    - 'self' ：含客户端本地效果/装备改数，需全队装 HellBox 并启用同一份分享码
    """
    from pages import mod_registry as mr
    p = normalize_payload(payload)
    if any(k in p for k in ("player", "weapon", "strat_blue", "strat_red", "strat_green", "strat_vehicle", "strat_yellow", "custom_perks", "weapon_mods")):
        return "self"
    for k in (p.get("mechanics") or {}):
        if k not in HOST_ONLY_MECH_KEYS:
            return "self"
    for k in (p.get("world") or {}):
        if k not in HOST_ONLY_WORLD_KEYS:
            return "self"
    for k in (p.get("mods") or {}):
        meta = mr.PARAM_BY_KEY.get(k)
        if meta and meta["scope"] == "self":
            return "self"
    for b in (p.get("bindings") or []):
        if b.get("target") not in ("all_enemies", "heavy_enemies") or b.get("effect") not in _TEAM_BIND_EFFECTS:
            return "self"
    for r in (p.get("rules") or []):
        if r["action"] not in ("spawn_boss", "drop_strat", "ambush_here") or r["event"] not in ("kill", "kill_heavy", "timer"):
            return "self"
    if needs_boss_multi(p):
        return "multi"
    return "team"


def auto_name(payload):
    from pages import mod_registry as mr
    p = normalize_payload(payload)
    tags = []
    ms = mr.mods_summary_by_cat(p.get("mods"))
    if ms:
        tags.extend(x.split(":")[0].split("/")[0].strip() for x in ms[:2])
    w = p.get("world") or {}
    if w.get("garrison_mode") and w["garrison_mode"] != "off":
        tags.append(tr("任务点驻军"))
    if w.get("tod_mode") == "cycle":
        tags.append(tr("昼夜循环"))
    if w.get("time_scale") or (w.get("time_mode") and w["time_mode"] != "fixed"):
        tags.append(tr("时间变速"))
    if w.get("weather") and w["weather"] != "vanilla":
        tags.append(tr(dict(WEATHER_MODES).get(w["weather"], "天气")))
    if w.get("confuse_mode") and w["confuse_mode"] != "off":
        tags.append(tr("精神混乱"))
    m = p.get("mechanics") or {}
    if m.get("boss_on"):
        tags.append(tr("Boss 入侵"))
    if (p.get("mods") or {}).get("mix_race_on"):
        tags.append(tr("三族混编"))
    if m.get("hit_ammo_on"):
        tags.append(tr("命中补给"))
    if m.get("drop_on"):
        tags.append(tr("随机空投"))
    if m.get("env_mode") == "ghost_town":
        tags.append(tr("鬼城"))
    elif m.get("env_mode") == "blackout":
        tags.append(tr("周期停电"))
    if p.get("custom_perks"):
        tags.append(T("{0} 个自定义天赋", len(p["custom_perks"])))
    if p.get("weapon_mods"):
        tags.append(T("{0} 把武器改造", len(p["weapon_mods"])))
    if p.get("bindings"):
        tags.append(T("{0} 项合体", len(p["bindings"])))
    if p.get("rules"):
        tags.append(T("{0} 条规则", len(p["rules"])))
    if p.get("weapon") or any(("strat_" + c) in p for c in ("blue", "red", "green", "vehicle", "yellow")):
        tags.append(tr("装备改数"))
    if p.get("enemy") or p.get("spawn"):
        tags.append(tr("敌军改数"))
    if p.get("n12_packs"):
        tags.append(tr("N12～N15 配怪"))
    if p.get("player"):
        tags.append(tr("潜兵强化"))
    uniq = list(dict.fromkeys(t for t in tags if t))
    return " · ".join(uniq[:2]) if uniq else tr("自定义修正参数")


def describe_modifier(payload):
    """生成给发行版玩家看的人话清单（list[str]）。"""
    from pages import mod_registry as mr
    p = normalize_payload(payload)
    lines = []
    if "mods" in p:
        for cat_key, cat_zh, *_ in mr.CATEGORIES:
            if cat_key == "rules":
                continue
            parts = mr.mods_summary_by_cat(p["mods"], cat=cat_key)
            if parts:
                lines.append(tr(cat_zh) + tr("：") + tr("；").join(parts))
    if "world" in p:
        lines.append(tr("世界：") + world_summary(p["world"]))
    if "player" in p:
        from pages.player_editor import summary as p_sum
        lines.append(tr("潜兵：") + p_sum(p["player"]))
    if "enemy" in p:
        from pages import data_blocks as db
        lines.append(tr("怪物：") + db.enemy_summary(p["enemy"]))
    if "spawn" in p:
        from pages import data_blocks as db
        lines.append(tr("出怪：") + db.spawn_summary(p["spawn"]))
    if "weapon" in p:
        from pages.weapon_editor import summary as w_sum
        lines.append(tr("武器：") + w_sum(p["weapon"]))
    strat_names = {"blue": "蓝战备", "red": "红战备", "green": "绿战备", "vehicle": "载具", "yellow": "黄战备"}
    for cat, zh in strat_names.items():
        k = "strat_" + cat
        if k in p:
            from pages import strat_editor
            lines.append(tr(zh) + tr("：") + strat_editor.summary(p[k]))
    if "mechanics" in p:
        lines.append(tr("机制：") + mech_summary(p["mechanics"]))
    if p.get("drop_strats"):
        lines.append(tr("超级地球支援战备：") + drop_strats_summary(p["drop_strats"]))
    if p.get("n12_packs"):
        from pages import n12_packs_spec as n12s
        lines.append(tr("N12～N15 配怪：") + n12s.n12_packs_summary(p["n12_packs"]))
    if p.get("custom_perks"):
        from pages import custom_perks_spec as cps
        pk_parts = [f"{pk['name']} ({cps.perk_auto_desc(pk)})" for pk in p["custom_perks"]]
        lines.append(tr("自定义天赋：") + tr("；").join(pk_parts))
    if p.get("weapon_mods"):
        from pages import custom_perks_spec as cps
        wm_parts = []
        for wk, mods in p["weapon_mods"].items():
            wmeta = cps.WEAPON_BY_KEY.get(wk)
            wname = wmeta["zh"] if wmeta else wk
            mstr = tr("、").join(cps.format_weapon_mod(mk, mv) for mk, mv in mods.items())
            wm_parts.append(f"{wname} ({mstr})")
        lines.append(tr("武器改造：") + tr("；").join(wm_parts))
    for b in (p.get("bindings") or []):
        lines.append(tr("合体：") + mr.binding_text(b))
    for r in (p.get("rules") or []):
        lines.append(tr("规则：") + rule_text(r))
    if not lines:
        return [tr("（无改动，与原版相同）")]
    if needs_boss_multi(p):
        mods_p = p.get("mods") or {}
        if mods_p.get("mix_race_on") and not mods_p.get("boss_on") and not (p.get("mechanics") or {}).get("boss_on"):
            lines.append(tr("联机前置：含跨阵营怪物资源包，单人可直接玩；联机需开 13 人房防野人缺包"))
        else:
            lines.append(tr("联机前置：含 Boss 召唤，单人可直接玩；联机需开 13 人房防野人缺包"))
    d_st, c_st = mr.calc_rating(p)
    lines.append(T("平衡参考：难度 {0}/5 · 混乱度 {1}/5", d_st, c_st))
    return lines


def short_desc(payload):
    ref = tr("平衡参考：")
    lines = [ln for ln in describe_modifier(payload) if not ln.startswith(ref)]
    return tr("；").join(lines[:2]) if lines else tr("（无改动，与原版相同）")


# ---------------------------------------------------------------- 详细参数清单（客机查看房主改动明细 / 单卡详情弹窗）
def _fmt_num(v):
    if isinstance(v, bool):
        return tr("是") if v else tr("否")
    if isinstance(v, (int, float)):
        if isinstance(v, float) and abs(v - round(v)) < 1e-6:
            return str(int(round(v)))
        return f"{float(v):g}"
    return str(v)


def _fmt_unit_val(v, kind=""):
    if v is None:
        return tr("无")
    if isinstance(v, bool):
        return tr("是") if v else tr("否")
    if not isinstance(v, (int, float)):
        return str(v)
    if kind == "time":
        return T("{0} 秒", _fmt_num(v))
    if kind in ("angle", "elev"):
        return f"{_fmt_num(v)}°"
    if kind == "count":
        return str(int(round(v)))
    return _fmt_num(v)


def _fmt_ov_value(raw_val, base=None, kind=""):
    s = str(raw_val)
    if s.startswith("*"):
        m = _safe_float(s[1:])
        if m is None:
            return s
        if isinstance(base, (int, float)) and not isinstance(base, bool):
            eff = base * m
            if kind == "count":
                eff = int(math.floor(eff + 0.5))
            return f"×{m:g} ({_fmt_unit_val(eff, kind)})"
        return f"×{m:g}"
    if s in ("true", "True"):
        return tr("是")
    if s in ("false", "False"):
        return tr("否")
    fv = _safe_float(s)
    if fv is not None:
        return _fmt_unit_val(fv, kind)
    return s


@functools.lru_cache(maxsize=1)
def _detail_catalogs():
    ai_dir = Path(paths.ROOT) / "ai"

    # 1. Player fields
    player_rows = {}
    try:
        from pages.player_editor import ROWS as P_ROWS
        for _sec, rows in P_ROWS:
            for path, label, orig, _help in rows:
                player_rows[path] = (label, orig)
    except Exception:
        pass

    # 2. Enemy fields & unit names
    enemy_common = {}
    enemy_zh_field = {}
    try:
        from pages.enemy_editor import COMMON_NAME
        enemy_common = dict(COMMON_NAME)
    except Exception:
        pass
    try:
        from pages import enemy_zh as ezh
        enemy_zh_field = {k: v[0] for k, v in (getattr(ezh, "FIELD", None) or {}).items() if isinstance(v, tuple) and v}
    except Exception:
        pass
    enemy_units = {}
    try:
        ed = json.loads((ai_dir / "enemy_fields.json").read_text(encoding="utf-8"))
        for uname, uinfo in (ed.get("units") or {}).items():
            rmap = {}
            for blk in uinfo.get("blocks") or []:
                for row in blk.get("rows") or []:
                    p = row.get("path")
                    if p:
                        rmap[p] = (row.get("label") or enemy_zh_field.get(p) or p, row.get("value"), row.get("kind") or "")
            enemy_units[uname] = {"zh": uinfo.get("zh") or uname, "rows": rmap}
    except (OSError, ValueError):
        pass

    # 3. Weapon fields & names
    weapon_common = {}
    weapon_units = {}
    weapon_rows = {}
    try:
        wd = json.loads((ai_dir / "weapon_fields.json").read_text(encoding="utf-8"))
        for c in wd.get("common") or []:
            if isinstance(c, dict) and c.get("key"):
                weapon_common[c["key"]] = c.get("label") or c["key"]
        for short, winfo in (wd.get("weapons") or {}).items():
            wzh = str(winfo.get("zh") or short).replace("\xa0", " ").strip()
            weapon_units[short] = wzh
            for blk in winfo.get("blocks") or []:
                for row in blk.get("rows") or []:
                    u = row.get("unit") or short
                    p = row.get("path")
                    weapon_units.setdefault(u, wzh)
                    if p:
                        weapon_rows[(u, p)] = (row.get("label") or p, row.get("value"), row.get("kind") or "")
    except (OSError, ValueError):
        pass

    # 4. Stratagem fields & names
    strat_common = {}
    strat_info = {}
    try:
        import private_overlay
        with open(private_overlay.path("ai/strat_fields.json"), encoding="utf-8") as f:
            sd = json.load(f)
        for c in sd.get("common") or []:
            if isinstance(c, dict) and c.get("path"):
                strat_common[c["path"]] = c.get("label") or c["path"]
        for sname, sinfo in (sd.get("strats") or {}).items():
            szh = str(sinfo.get("zh") or sname).replace("\xa0", " ").strip()
            rmap = {}
            for blk in sinfo.get("blocks") or []:
                for row in blk.get("rows") or []:
                    p = row.get("path")
                    if p:
                        rmap[p] = (row.get("label") or p, row.get("value"), row.get("kind") or "")
            strat_info[sname] = {"zh": szh, "rows": rmap}
    except (OSError, ValueError):
        pass

    return {
        "player_rows": player_rows,
        "enemy_common": enemy_common,
        "enemy_zh_field": enemy_zh_field,
        "enemy_units": enemy_units,
        "weapon_common": weapon_common,
        "weapon_units": weapon_units,
        "weapon_rows": weapon_rows,
        "strat_common": strat_common,
        "strat_info": strat_info,
    }


def _fmt_mod_default(mr, meta):
    typ = meta.get("type")
    d = meta.get("default")
    if typ not in ("int", "f100"):
        return mr.format_param_value(meta, d)
    raw_txt = mr.format_slider_option(meta, d)
    suf = " " + tr("原版")
    if raw_txt.endswith(suf) and len(raw_txt) > len(suf):
        return raw_txt[:-len(suf)]
    return raw_txt


def _fmt_mech_val(key, typ, v):
    if typ == "bool":
        return tr("开") if v else tr("关")
    if typ == "enum":
        enum_labels = {
            "boss_trigger": dict(BOSS_TRIGGER_MODES),
            "boss_race": dict(BOSS_RACES),
            "hit_ammo_mode": dict(HIT_AMMO_MODES),
            "env_mode": dict(ENV_MODES),
            "sidearm": dict(SIDEARM_MODES),
            "drop_pool": dict(DROP_POOL_MODES),
        }
        return tr((enum_labels.get(key) or {}).get(v, str(v)))
    if typ == "f100":
        return f"×{float(v):g}"
    if key in ("boss_interval", "drop_interval", "emp_interval", "emp_duration", "blackout_interval", "blackout_duration"):
        return T("{0} 秒", int(v))
    if key == "boss_min_diff":
        return f"N{int(v)}"
    return str(v)


def _fmt_world_val(key, typ, v):
    if typ == "enum":
        enum_labels = {
            "time_mode": dict(TIME_MODES),
            "tod_mode": dict(TOD_MODES),
            "weather": dict(WEATHER_MODES),
            "garrison_mode": dict(GARRISON_MODES),
            "garrison_style": dict(GARRISON_STYLES),
            "confuse_mode": dict(CONFUSE_MODES),
            "cam_spin": dict(CAM_SPIN_MODES),
        }
        return tr((enum_labels.get(key) or {}).get(v, str(v)))
    if typ == "f100":
        return f"×{float(v):g}"
    if key in ("tod_cycle_sec", "extract_time"):
        return T("{0} 秒", int(v))
    if key in ("garrison_radius", "despawn_dist", "cam_dist"):
        return f"{int(v)}m"
    return str(v)


def describe_modifier_sections(payload, official_notes=None):
    """将一份修正参数负载展开为完整、分组清晰、带精确数值与原版对比的明细列表（供客机详情弹窗使用）。"""
    from pages import mod_controls as mc
    from pages import mod_registry as mr

    p = normalize_payload(payload)
    cats = _detail_catalogs()
    sections = []

    # 1. 200+ 控件与特性卡片（按主分类展开每一项非默认字段，绝不截断）
    if "mods" in p:
        m_full = mr.clean_mods(p["mods"])
        diff = mr.mods_diff(m_full)
        seen_keys = set()
        for cat_key, cat_zh, cat_col, *_ in mr.CATEGORIES:
            if cat_key in ("rules", "bindings"):
                continue
            items = []
            for ctl in mr.CONTROLS:
                if ctl["cat"] != cat_key or not mc.control_active(ctl, m_full):
                    continue
                grp = f"{ctl['id']} {tr(ctl['title'])}"
                mp = mc.match_preset(ctl, m_full)
                if isinstance(mp, dict):
                    grp = T("{0}（预设：{1}）", grp, tr(mp["name"]))
                for f in ctl["fields"]:
                    key = f["key"]
                    if key in diff and key not in seen_keys:
                        seen_keys.add(key)
                        meta = mr.PARAM_BY_KEY[key]
                        items.append({
                            "group": grp,
                            "name": tr(meta["label"]),
                            "value": mr.format_param_value(meta, diff[key]),
                            "default": _fmt_mod_default(mr, meta),
                            "detail": "",
                        })
            for card in mr.FEATURE_CARDS:
                if card["cat"] != cat_key:
                    continue
                grp = tr(card["title"])
                for param in card["params"]:
                    key = param[1]
                    if key in diff and key not in seen_keys:
                        seen_keys.add(key)
                        meta = mr.PARAM_BY_KEY[key]
                        detail = ""
                        if key == "better_gear_balance" and isinstance(official_notes, dict):
                            detail = tr(official_notes.get("off_better_gear_balance") or "")
                        elif key == "better_enemy_balance" and isinstance(official_notes, dict):
                            detail = tr(official_notes.get("off_better_enemy_balance") or "")
                        items.append({
                            "group": grp,
                            "name": tr(meta["label"]),
                            "value": mr.format_param_value(meta, diff[key]),
                            "default": _fmt_mod_default(mr, meta),
                            "detail": detail,
                        })
            if items:
                sections.append({
                    "key": "mods_" + cat_key,
                    "title": tr(cat_zh),
                    "color": cat_col,
                    "items": items,
                })
        leftover = []
        for key, val in sorted(diff.items()):
            if key in seen_keys:
                continue
            meta = mr.PARAM_BY_KEY.get(key)
            if meta:
                leftover.append({
                    "group": "",
                    "name": tr(meta["label"]),
                    "value": mr.format_param_value(meta, val),
                    "default": _fmt_mod_default(mr, meta),
                    "detail": "",
                })
            else:
                leftover.append({"group": "", "name": key, "value": str(val), "default": "", "detail": ""})
        if leftover:
            sections.append({"key": "mods_other", "title": tr("其他修正参数"), "color": "#7fa8e0", "items": leftover})

    # 2. 战场机制（mechanics）
    if "mechanics" in p:
        md = mech_diff(p["mechanics"])
        m_items = []
        for _id, key, typ, default, lab in MECH_SPEC:
            if key not in md:
                continue
            m_items.append({
                "group": "",
                "name": tr(lab),
                "value": _fmt_mech_val(key, typ, md[key]),
                "default": _fmt_mech_val(key, typ, default),
                "detail": "",
            })
        if m_items:
            sections.append({"key": "mechanics", "title": tr("战场机制"), "color": "#4dd0e1", "items": m_items})

    # 3. 世界规则（旧兼容 world）
    if "world" in p:
        wd = world_diff(p["world"])
        w_items = []
        for _id, key, typ, default, lab in WORLD_SPEC:
            if key not in wd:
                continue
            w_items.append({
                "group": "",
                "name": tr(lab),
                "value": _fmt_world_val(key, typ, wd[key]),
                "default": _fmt_world_val(key, typ, default),
                "detail": "",
            })
        if w_items:
            sections.append({"key": "world", "title": tr("世界与地图规则"), "color": "#64b5f6", "items": w_items})

    # 4. 绝地潜兵静态属性块（player）
    if "player" in p:
        pl = p["player"]
        p_items = []
        if pl.get("god") in ("heal", "true"):
            god_zh = tr("加血无敌") if pl["god"] == "heal" else tr("真无敌")
            p_items.append({"group": "", "name": tr("无敌模式"), "value": god_zh, "default": tr("关"), "detail": ""})
        prows = cats["player_rows"]
        for path, mult in sorted((pl.get("common") or {}).items()):
            lbl, base = prows.get(path, (path, None))
            val_txt = f"×{float(mult):g}"
            if isinstance(base, (int, float)):
                val_txt = f"×{float(mult):g} ({_fmt_num(base * float(mult))})"
            p_items.append({
                "group": "",
                "name": tr(lbl),
                "value": val_txt,
                "default": _fmt_num(base) if base is not None else "×1",
                "detail": "",
            })
        if p_items:
            sections.append({"key": "player", "title": tr("绝地潜兵属性修改"), "color": "#8fd3c1", "items": p_items})

    # 5. 怪物静态属性块（enemy）
    if "enemy" in p:
        en = p["enemy"]
        e_items = []
        for path, mult in sorted((en.get("common") or {}).items()):
            lbl = cats["enemy_common"].get(path) or cats["enemy_zh_field"].get(path) or path
            e_items.append({
                "group": tr("全怪物通用"),
                "name": tr(lbl),
                "value": f"×{float(mult):g}",
                "default": "×1",
                "detail": "",
            })
        for uname, fs in sorted((en.get("ov") or {}).items()):
            uinfo = cats["enemy_units"].get(uname) or {"zh": uname, "rows": {}}
            uzh = tr(uinfo["zh"])
            rmap = uinfo["rows"]
            for path, raw_v in sorted((fs or {}).items()):
                if path in rmap:
                    lbl, base, kind = rmap[path]
                else:
                    lbl, base, kind = (cats["enemy_zh_field"].get(path) or path, None, "")
                e_items.append({
                    "group": uzh,
                    "name": tr(lbl),
                    "value": _fmt_ov_value(raw_v, base, kind),
                    "default": _fmt_unit_val(base, kind) if base is not None else "",
                    "detail": "",
                })
        if e_items:
            sections.append({"key": "enemy", "title": tr("怪物属性修改"), "color": "#c3a6e0", "items": e_items})

    # 6. 出怪逻辑静态属性块（spawn）
    if "spawn" in p:
        sp = p["spawn"]
        race_zh = {"bugs": "虫族", "cyborgs": "生化人", "illuminates": "光能者"}
        src_zh = (("g", "报复关"), ("a", "警报"), ("p", "巡逻"))
        spread_zh = {1: "小", 2: "中", 3: "大"}
        veh_zh = {"only": "只放坦克/战车兵", "none": "不放兵"}
        sp_items = []
        for race in ("bugs", "cyborgs", "illuminates"):
            rd = sp.get(race)
            if not isinstance(rd, dict) or not rd:
                continue
            r_grp = tr(race_zh[race])
            for sk, szh in src_zh:
                sd = (rd.get("src") or {}).get(sk) or {}
                mode = sd.get("mode") or "vanilla"
                if mode == "mult":
                    m = _safe_float(sd.get("mult"), 1.0)
                    sp_items.append({
                        "group": r_grp,
                        "name": T("{0}刷怪数量", tr(szh)),
                        "value": f"×{m:g}",
                        "default": "×1",
                        "detail": "",
                    })
                elif mode == "none":
                    sp_items.append({
                        "group": r_grp,
                        "name": T("{0}出怪", tr(szh)),
                        "value": tr("不出"),
                        "default": tr("原版"),
                        "detail": "",
                    })
                elif mode == "custom":
                    n_map = len(sd.get("map") or {}) if isinstance(sd.get("map"), dict) else 0
                    val_s = T("自定义编组（{0} 项）", n_map) if n_map else tr("自定义编组")
                    sp_items.append({
                        "group": r_grp,
                        "name": T("{0}出怪", tr(szh)),
                        "value": val_s,
                        "default": tr("原版"),
                        "detail": "",
                    })
                sc = int(sd.get("cap") or 0)
                if sc > 0:
                    sp_items.append({
                        "group": r_grp,
                        "name": T("{0}同屏上限", tr(szh)),
                        "value": T("{0} 只", sc),
                        "default": tr("原版"),
                        "detail": "",
                    })
            cap = int(rd.get("cap") or 0)
            if cap < 0:
                sp_items.append({
                    "group": r_grp,
                    "name": tr("场上敌人上限"),
                    "value": tr("破限（不设固定上限）"),
                    "default": T("{0} 只", 16),
                    "detail": "",
                })
            elif cap > 16:
                sp_items.append({
                    "group": r_grp,
                    "name": tr("场上敌人上限"),
                    "value": T("{0} 只", cap),
                    "default": T("{0} 只", 16),
                    "detail": "",
                })
            spr = int(rd.get("spread") or 0)
            if spr in spread_zh:
                sp_items.append({
                    "group": r_grp,
                    "name": tr("出生时散开"),
                    "value": tr(spread_zh[spr]),
                    "default": tr("原版"),
                    "detail": "",
                })
            veh = rd.get("veh")
            if isinstance(veh, dict):
                vmode = veh.get("mode") or "vanilla"
                vn = int(veh.get("n") or 0)
                if vmode in veh_zh:
                    sp_items.append({
                        "group": r_grp,
                        "name": tr("步兵战车放兵"),
                        "value": tr(veh_zh[vmode]),
                        "default": tr("原版"),
                        "detail": "",
                    })
                elif vn > 0:
                    sp_items.append({
                        "group": r_grp,
                        "name": tr("步兵战车放兵数量"),
                        "value": T("{0} 只", vn),
                        "default": tr("原版"),
                        "detail": "",
                    })
        if sp_items:
            sections.append({"key": "spawn", "title": tr("出怪逻辑修改"), "color": "#e3b38c", "items": sp_items})

    # 7. 武器静态属性块（weapon）
    if "weapon" in p:
        wp = p["weapon"]
        w_items = []
        for key, mult in sorted((wp.get("common") or {}).items()):
            lbl = cats["weapon_common"].get(key) or key
            w_items.append({
                "group": tr("全部武器通用"),
                "name": tr(lbl),
                "value": f"×{float(mult):g}",
                "default": "×1",
                "detail": "",
            })
        for unit, fs in sorted((wp.get("ov") or {}).items()):
            wzh = tr(cats["weapon_units"].get(unit) or unit)
            for path, raw_v in sorted((fs or {}).items()):
                lbl, base, kind = cats["weapon_rows"].get((unit, path), (path, None, ""))
                w_items.append({
                    "group": wzh,
                    "name": tr(lbl),
                    "value": _fmt_ov_value(raw_v, base, kind),
                    "default": _fmt_unit_val(base, kind) if base is not None else "",
                    "detail": "",
                })
        if w_items:
            sections.append({"key": "weapon", "title": tr("武器属性修改"), "color": "#a9bccf", "items": w_items})

    # 8. 五类战略配备静态属性块（strat_*）
    strat_meta = (
        ("blue", "战略配备 · 蓝", "#7fa8e0"),
        ("red", "战略配备 · 红", "#ec7a60"),
        ("green", "战略配备 · 绿", "#86c98f"),
        ("vehicle", "战略配备 · 车辆", "#b5ada0"),
        ("yellow", "战略配备 · 黄", "#f6d469"),
    )
    for cat, czh, ccol in strat_meta:
        k = "strat_" + cat
        if k not in p:
            continue
        st = p[k]
        s_items = []
        for path, mult in sorted((st.get("common") or {}).items()):
            lbl = cats["strat_common"].get(path) or path
            s_items.append({
                "group": tr("本类全部通用"),
                "name": tr(lbl),
                "value": f"×{float(mult):g}",
                "default": "×1",
                "detail": "",
            })
        for sname, fs in sorted((st.get("ov") or {}).items()):
            sinfo = cats["strat_info"].get(sname) or {"zh": sname, "rows": {}}
            szh = tr(sinfo["zh"])
            rmap = sinfo["rows"]
            for path, raw_v in sorted((fs or {}).items()):
                lbl, base, kind = rmap.get(path, (path, None, ""))
                s_items.append({
                    "group": szh,
                    "name": tr(lbl),
                    "value": _fmt_ov_value(raw_v, base, kind),
                    "default": _fmt_unit_val(base, kind) if base is not None else "",
                    "detail": "",
                })
        if s_items:
            sections.append({"key": k, "title": tr(czh), "color": ccol, "items": s_items})

    # 9. 自定义天赋（custom_perks）
    if p.get("custom_perks"):
        from pages import custom_perks_spec as cps
        cp_items = []
        for pk in p["custom_perks"]:
            grp = pk.get("name") or tr("自定义天赋")
            pdesc = (pk.get("desc") or "").strip()
            affs = pk.get("affixes") or {}
            first = True
            for ak, av in affs.items():
                aspec = cps.PERK_AFFIX_BY_KEY.get(ak)
                if aspec:
                    albl = tr(aspec["label"])
                    if aspec["type"] == "bool":
                        aval = tr("开") if av else tr("关")
                        adef = tr("关")
                    elif aspec["type"] == "enum":
                        om = dict(aspec["opts"])
                        aval = tr(om.get(av, str(av)))
                        adef = tr(om.get(aspec["default"], str(aspec["default"])))
                    else:
                        unit = aspec.get("unit") or ""
                        if unit == "x":
                            aval = f"×{float(av):g}"
                            adef = f"×{float(aspec['default']):g}"
                        elif unit == "pct":
                            aval = f"{int(av)}%"
                            adef = f"{int(aspec['default'])}%"
                        elif unit == "pct_s":
                            aval = f"{int(av)}%/s"
                            adef = f"{int(aspec['default'])}%/s"
                        elif unit == "delta":
                            aval = f"{int(av):+d}"
                            adef = "0"
                        else:
                            aval = str(av)
                            adef = str(aspec["default"])
                else:
                    albl, aval, adef = ak, str(av), ""
                cp_items.append({
                    "group": grp,
                    "name": albl,
                    "value": aval,
                    "default": adef,
                    "detail": pdesc if first else "",
                })
                first = False
        if cp_items:
            sections.append({"key": "custom_perks", "title": tr("自定义天赋"), "color": "#f6d469", "items": cp_items})

    # 10. 平台武器改造（weapon_mods）
    if p.get("weapon_mods"):
        from pages import custom_perks_spec as cps
        wm_items = []
        for wk, mods in p["weapon_mods"].items():
            wmeta = cps.WEAPON_BY_KEY.get(wk)
            wzh = tr(wmeta["zh"]) if wmeta else wk
            for mk, mv in (mods or {}).items():
                mspec = cps.WEAPON_MOD_BY_KEY.get(mk)
                if mspec:
                    mlbl = tr(mspec["label"])
                    mval = cps.format_weapon_mod(mk, mv)
                    if mval.startswith(mlbl):
                        mval = mval[len(mlbl):].lstrip(" ：:") or mval
                    mdef = tr("原版")
                else:
                    mlbl, mval, mdef = mk, str(mv), ""
                wm_items.append({"group": wzh, "name": mlbl, "value": mval, "default": mdef, "detail": ""})
        if wm_items:
            sections.append({"key": "weapon_mods", "title": tr("平台武器改造"), "color": "#a9bccf", "items": wm_items})

    # 10.5 超级地球支援自选战备（drop_strats）
    if p.get("drop_strats"):
        ds_list = clean_drop_strats(p["drop_strats"])
        cat = _drop_strat_catalog()
        try:
            from i18n import is_en
            _en = is_en()
        except ImportError:
            _en = False
        ds_names = [((cat[k][1] if _en else cat[k][0]) if k in cat else k) for k in ds_list]
        sections.append({
            "key": "drop_strats",
            "title": tr("超级地球支援自选战备"),
            "color": "#8fd3c1",
            "items": [{
                "group": tr("周期随机空投（按房主等级与解锁过滤）"),
                "name": T("自选战备（共 {0} 个）", len(ds_list)),
                "value": tr("、").join(ds_names),
                "default": tr("全部红色进攻"),
                "detail": tr("对局中仅掉落房主已解锁的战备，且等级沿用房主军械库升级。"),
            }],
        })

    # 10.6 N12～N15 快捷配怪（n12_packs）
    if p.get("n12_packs"):
        from pages import n12_packs_spec as n12s
        n12_items = n12s.n12_packs_detail_items(p["n12_packs"])
        if n12_items:
            sections.append({
                "key": "n12_packs",
                "title": tr("N12～N15 快捷配怪"),
                "color": "#c3a6e0",
                "items": n12_items,
            })

    # 11. 自由合体矩阵（bindings）
    if p.get("bindings"):
        b_items = [
            {"group": "", "name": T("合体 #{0}", idx), "value": mr.binding_text(b), "default": "", "detail": ""}
            for idx, b in enumerate(p["bindings"], 1)
        ]
        sections.append({"key": "bindings", "title": tr("自由合体矩阵"), "color": "#f48fb1", "items": b_items})

    # 12. ECA 触发规则（rules）
    if p.get("rules"):
        r_items = [
            {"group": "", "name": T("规则 #{0}", idx), "value": rule_text(r), "default": "", "detail": ""}
            for idx, r in enumerate(p["rules"], 1)
        ]
        sections.append({"key": "rules", "title": tr("ECA 触发规则"), "color": "#ffb74d", "items": r_items})

    return sections


def count_section_items(sections):
    return sum(len(sec.get("items") or ()) for sec in (sections or ()))


def preview_section_lines(sections, limit=6):
    """提取前 N 条人类可读的参数改动行，供卡片悬停与客机速览使用。"""
    out = []
    for sec in sections or ():
        for it in sec.get("items") or ():
            grp = (it.get("group") or "").strip()
            nm = (it.get("name") or "").strip()
            val = (it.get("value") or "").strip()
            if grp and sec.get("key") in ("enemy", "weapon", "spawn", "custom_perks", "weapon_mods",
                                          "strat_blue", "strat_red", "strat_green", "strat_vehicle", "strat_yellow"):
                line = f"{grp} · {nm}：{val}" if nm else f"{grp}：{val}"
            elif nm and val:
                line = f"{nm}：{val}"
            else:
                line = val or nm
            if line:
                out.append(line)
                if len(out) >= limit:
                    return out
    return out


def format_sections_text(title, sections, subtitle="", scope_text="", rating_text="", cards=None):
    """格式化为纯文本清单，方便客机一键复制到剪贴板。"""
    lines = [title]
    if subtitle:
        lines.append(subtitle)
    meta_parts = [x for x in (scope_text, rating_text) if x]
    if meta_parts:
        lines.append(" | ".join(meta_parts))
    if cards:
        cnames = [tr(c.get("name") or "") for c in cards if c.get("name")]
        if cnames:
            lines.append(T("已启用卡片（{0}）：{1}", len(cnames), tr("、").join(cnames)))
    lines.append("")
    if not sections:
        lines.append(tr("（无非原版改动）"))
        return "\n".join(lines)
    for sec in sections:
        items = sec.get("items") or []
        lines.append(f"[{sec['title']}] ({len(items)})")
        last_grp = None
        for it in items:
            grp = (it.get("group") or "").strip()
            if grp and grp != last_grp:
                lines.append(f"  - {grp}")
                last_grp = grp
            nm = it.get("name") or ""
            val = it.get("value") or ""
            dflt = it.get("default") or ""
            prefix = "    · " if grp else "  · "
            row = f"{prefix}{nm}：{val}" if nm else f"{prefix}{val}"
            if dflt:
                row += T("（原版：{0}）", dflt)
            lines.append(row)
            if it.get("detail"):
                lines.append(f"      {it['detail']}")
        lines.append("")
    return "\n".join(lines).rstrip()


def _guest_legacy_cards(ginfo):
    hp = ginfo.get("host_play")
    if not hp or not hp.get("custom"):
        return []
    ids = []
    if hp.get("env") == "ghost_town":
        ids.append("off_ghost_town")
    if hp.get("cond") == "reload_surprise":
        ids.append("off_reload_surprise")
    for ev in hp.get("events") or ():
        oid = LEGACY_TO_OFFICIAL.get(("event", ev))
        if oid and oid not in ids:
            ids.append(oid)
    out = []
    for oid in ids:
        spec = OFFICIAL_BY_ID.get(oid)
        if spec:
            out.append({"id": oid, "name": spec[1], "desc": spec[2], "code": ""})
    return out


def resolve_guest_room_details(ginfo, host_rule=None, local_items=None, official_notes=None, lo_name_fn=None):
    """解析客机收到的全部房主房间参数（卡片 + 合并分享码 + 基础模式 + 武装配置），返回结构化详情。"""
    from pages import mod_registry as mr

    ginfo = ginfo or {}
    local_by_id = {it["id"]: it for it in (local_items or ()) if isinstance(it, dict) and it.get("id")}
    raw_cards = decode_cards_sync(ginfo.get("host_cmod_cards_raw") or "")
    if not raw_cards:
        raw_cards = _guest_legacy_cards(ginfo)

    enriched_cards = []
    card_payloads = []
    any_card_missing_payload = False
    for card in raw_cards:
        cid = card.get("id") or ""
        ccode = (card.get("code") or "").strip()
        payload = None
        if ccode:
            try:
                _m, payload = decode_code(ccode)
            except Exception:
                payload = None
        if payload is None and cid in OFFICIAL_BY_ID:
            payload = normalize_payload(OFFICIAL_BY_ID[cid][4])
        if payload is None and cid in local_by_id:
            payload = normalize_payload(local_by_id[cid].get("payload"))
        if payload:
            card_payloads.append(payload)
            sections = describe_modifier_sections(payload, official_notes=official_notes)
        else:
            any_card_missing_payload = True
            sections = []
        note = ""
        if isinstance(official_notes, dict) and cid in official_notes:
            note = tr(official_notes[cid])
        enriched_cards.append({
            "id": cid,
            "name": card.get("name") or "",
            "desc": card.get("desc") or "",
            "code": ccode,
            "payload": payload,
            "sections": sections,
            "item_count": count_section_items(sections),
            "preview_lines": preview_section_lines(sections, limit=6),
            "official_note": note,
        })

    host_code = (ginfo.get("host_cmod_code") or "").strip()
    merged_payload = None
    if host_code:
        try:
            _m, merged_payload = decode_code(host_code)
        except Exception:
            merged_payload = None
    cards_merged = merge_payloads(card_payloads) if card_payloads else {}
    if not merged_payload:
        merged_payload = cards_merged

    merged_sections = describe_modifier_sections(merged_payload, official_notes=official_notes) if merged_payload else []
    has_unlinked_data = bool(merged_payload) and (
        (not enriched_cards) or any_card_missing_payload or (merged_payload != cards_merged)
    )

    # 房间基础玩法开关（分头行动 / 更自由的战备选择 / 武装配置限制）
    room_items = []
    fl = ginfo.get("follow") or {}
    hp = ginfo.get("host_play") or {}
    evs = hp.get("events") or ()
    split_on = bool(fl["split"]) if "split" in fl else ("split" in evs)
    if split_on:
        room_items.append({"group": tr("房间模式"), "name": tr("分头行动"), "value": tr("开"), "default": tr("关"), "detail": ""})
    elif ginfo.get("plain_room") and ginfo.get("host_cam"):
        room_items.append({"group": tr("房间模式"), "name": tr("分头行动"), "value": tr("开（单独版分屏）"), "default": tr("关"), "detail": ""})
    better_lo = ("better_loadout" in evs) or bool(host_rule and (host_rule.get("sidearm") or host_rule.get("grenade")))
    if better_lo:
        room_items.append({"group": tr("房间模式"), "name": tr("更自由的战备选择"), "value": tr("开"), "default": tr("关"), "detail": ""})

    if isinstance(host_rule, dict) and host_rule:
        slot_labels = (
            ("perk", "天赋"), ("primary", "主武器"), ("sidearm", "副武器"), ("grenade", "手雷"),
            ("s5", "战略配备 1"), ("s6", "战略配备 2"), ("s7", "战略配备 3"), ("s8", "战略配备 4"),
        )
        for sk, slab in slot_labels:
            val = (host_rule.get(sk) or "").strip()
            if not val:
                continue
            if val == "*":
                vtxt = tr("随机")
            else:
                nm = lo_name_fn(sk, val) if callable(lo_name_fn) else ""
                vtxt = T("固定：{0}", tr(nm) if nm else val)
            room_items.append({
                "group": tr("武装配置限制"),
                "name": tr(slab),
                "value": vtxt,
                "default": tr("自由"),
                "detail": "",
            })

    all_sections = []
    if room_items:
        all_sections.append({"key": "room_modes", "title": tr("房间基础模式与武装"), "color": "#7fa8e0", "items": room_items})
    all_sections.extend(merged_sections)

    share_code = host_code
    if not share_code and merged_payload:
        try:
            share_code = encode_code(merged_payload, None, fmt="short", include_meta=False)
        except Exception:
            share_code = ""

    scope = modifier_scope(merged_payload) if merged_payload else "team"
    rating = mr.calc_rating(merged_payload) if merged_payload else (0, 0)

    return {
        "cards": enriched_cards,
        "merged_payload": merged_payload or {},
        "merged_sections": merged_sections,
        "room_items": room_items,
        "all_sections": all_sections,
        "total_items": count_section_items(all_sections),
        "mod_items_count": count_section_items(merged_sections),
        "has_unlinked_data": has_unlinked_data,
        "scope": scope,
        "rating": rating,
        "share_code": share_code,
    }


# ---------------------------------------------------------------- 从当前数据页快照打包 / 反导
def snapshot_from_data(data):
    """把数据页当前激活的块（以及普通/K-ON/特性卡片改动）打包成一个标准修正参数负载。"""
    from pages import data_blocks as db
    from pages import mod_registry as mr
    eff = db.effective(data)

    def live_cell(kind):
        i = eff["live"].get(kind)
        if i is None:
            return {}
        cells = (eff.get("blocks") or {}).get(kind) or []
        return copy.deepcopy((cells[i] or {}).get("data") or {}) if 0 <= i < len(cells) else {}

    payload = {}
    pl = db._with_common(live_cell("player"), db.simple_adds(eff, "player"))
    god = db.GOD_KEY.get(int((eff.get("simple") or {}).get("player.god") or 0), "off")
    if god != "off":
        pl["god"] = god
    if pl.get("common") or pl.get("god") in ("heal", "true"):
        payload["player"] = pl

    en = db._with_kon_enemy(db._with_common(live_cell("enemy"), db.simple_adds(eff, "enemy")), eff)
    if en.get("common") or en.get("ov"):
        payload["enemy"] = en

    sp_raw = live_cell("spawn")
    sp_out = {}
    for race in db.RACES:
        rd = db._with_spawn(sp_raw.get(race), eff, race)
        if rd:
            sp_out[race] = rd
    if sp_out:
        payload["spawn"] = sp_out

    wp = db._with_common(live_cell("weapon"), db.simple_adds(eff, "weapon"))
    if wp.get("common") or wp.get("ov"):
        payload["weapon"] = wp

    for cat in db.STRAT_CATS:
        st = db._with_common(live_cell("strat_" + cat), db.simple_adds(eff, "strat"))
        if st.get("common") or st.get("ov"):
            payload["strat_" + cat] = st

    mech = live_cell("mechanics")
    if mech_diff(mech):
        payload["mechanics"] = mech_diff(mech)

    world = live_cell("world")
    if world_diff(world):
        payload["world"] = world_diff(world)

    mods = mr.mods_diff(data.get("mods"))
    if mods:
        payload["mods"] = mods

    bindings = mr.clean_bindings(data.get("bindings"))
    if bindings:
        payload["bindings"] = bindings

    rules = clean_rules(live_cell("rules"))
    if rules:
        payload["rules"] = rules

    dstrats = clean_drop_strats(data.get("drop_strats"))
    if dstrats and (
        (payload.get("mods") or {}).get("drop_on")
        or (payload.get("mechanics") or {}).get("drop_on")
    ):
        payload["drop_strats"] = dstrats

    return normalize_payload(payload)


# ---------------------------------------------------------------- 合并多张自定义修正参数
def merge_payloads(payloads):
    """将多个勾选的自定义修正参数合成为一份最终负载（倍率连乘、覆写按顺序叠加、特性卡片与规则合并）。"""
    from pages import mod_registry as mr
    out = {}

    def merge_common_ov(target, src):
        if src.get("common"):
            c = target.setdefault("common", {})
            for k, v in src["common"].items():
                c[k] = round(float(c.get(k, 1.0)) * float(v), 4)
        if src.get("ov"):
            ov = target.setdefault("ov", {})
            for u, fs in src["ov"].items():
                uf = ov.setdefault(u, {})
                for k, v in fs.items():
                    uf[k] = v

    mech_acc = dict(DEFAULT_MECH)
    world_acc = dict(DEFAULT_WORLD)
    mods_acc = dict(mr.DEFAULT_MODS)
    bindings_acc = []
    rules_acc = []
    custom_perks_acc = []
    weapon_mods_acc = {}
    drop_strats_acc = []
    n12_packs_acc = {}
    for raw in payloads:
        p = normalize_payload(raw)
        if "player" in p:
            pl = out.setdefault("player", {})
            merge_common_ov(pl, p["player"])
            if p["player"].get("god") == "true" or (p["player"].get("god") == "heal" and pl.get("god") != "true"):
                pl["god"] = p["player"]["god"]
        for k in ("enemy", "weapon", "strat_blue", "strat_red", "strat_green", "strat_vehicle", "strat_yellow"):
            if k in p:
                merge_common_ov(out.setdefault(k, {}), p[k])
        if "spawn" in p:
            sp = out.setdefault("spawn", {})
            for race, rd in p["spawn"].items():
                sp[race] = copy.deepcopy(rd)
        if "mechanics" in p:
            for k, v in p["mechanics"].items():
                mech_acc[k] = v
        if "world" in p:
            for k, v in p["world"].items():
                world_acc[k] = v
        if "mods" in p:
            for k, v in p["mods"].items():
                mods_acc[k] = v
        if "bindings" in p:
            for b in p["bindings"]:
                bindings_acc.append(copy.deepcopy(b))
        if "rules" in p:
            for r in p["rules"]:
                if len(rules_acc) < MAX_RULES * 2:
                    rules_acc.append(copy.deepcopy(r))
        if "custom_perks" in p:
            from pages import custom_perks_spec as cps
            for pk in p["custom_perks"]:
                if len(custom_perks_acc) >= cps.MAX_CUSTOM_PERKS:
                    break
                replaced = False
                for i, cur in enumerate(custom_perks_acc):
                    if cur.get("name") == pk.get("name"):
                        custom_perks_acc[i] = copy.deepcopy(pk)
                        replaced = True
                        break
                if not replaced:
                    custom_perks_acc.append(copy.deepcopy(pk))
        if "weapon_mods" in p:
            from pages import custom_perks_spec as cps
            for wk, mods in p["weapon_mods"].items():
                dst = weapon_mods_acc.setdefault(wk, {})
                for mk, mv in mods.items():
                    mspec = cps.WEAPON_MOD_BY_KEY.get(mk)
                    if mspec and mspec["type"] == "f100" and mk in dst:
                        dst[mk] = round(float(dst[mk]) * float(mv), 2)
                    else:
                        dst[mk] = mv
        if "drop_strats" in p:
            drop_strats_acc = list(p["drop_strats"])
        if "n12_packs" in p:
            from pages import n12_packs_spec as n12s
            n12_packs_acc = n12s.merge_n12_packs(n12_packs_acc, p["n12_packs"])

    md = mech_diff(mech_acc)
    if md:
        out["mechanics"] = md
    wd = world_diff(world_acc)
    if wd:
        out["world"] = wd
    m2 = mr.mods_diff(mods_acc)
    if m2:
        out["mods"] = m2
    b2 = mr.clean_bindings(bindings_acc, prefer_last=True)
    if b2:
        out["bindings"] = b2
    r2 = clean_rules(rules_acc, limit=MAX_RULES * 2, dedup=True)
    if r2:
        out["rules"] = r2
    if custom_perks_acc:
        from pages import custom_perks_spec as cps
        cp2 = cps.clean_custom_perks(custom_perks_acc)
        if cp2:
            out["custom_perks"] = cp2
    if weapon_mods_acc:
        from pages import custom_perks_spec as cps
        wm2 = cps.clean_weapon_mods(weapon_mods_acc)
        if wm2:
            out["weapon_mods"] = wm2
    if drop_strats_acc and (mech_acc.get("drop_on") or mods_acc.get("drop_on")):
        ds2 = clean_drop_strats(drop_strats_acc)
        if ds2:
            out["drop_strats"] = ds2
    if n12_packs_acc:
        from pages import n12_packs_spec as n12s
        n12_2 = n12s.clean_n12_packs(n12_packs_acc)
        if n12_2:
            out["n12_packs"] = n12_2
    return out


# ---------------------------------------------------------------- 官方内置修正参数卡（UI Batch 5）
# (id, name_zh, desc_zh, color_idx, payload, legacy_src)
# legacy_src: ("env"|"cond"|"event", legacy_key) | None，用于老玩家首次升级时一次性从 play.txt 迁移启用状态。
OFFICIAL_SPECS = [
    ("off_ghost_town", "鬼城", "深夜作战，只剩手电、探照灯和车灯", 0,
     {"mechanics": {"env_mode": "ghost_town"}}, ("env", "ghost_town")),
    ("off_drop", "超级地球支援", "隔一阵在队友身边落一个战略配备", 1,
     {"mechanics": {"drop_on": True}}, ("event", "drop")),
    ("off_emp", "电磁干扰", "每 55 秒遭到 15 秒电磁干扰", 0,
     {"mechanics": {"emp_on": True}}, ("event", "emp")),
    ("off_reload_surprise", "换弹惊喜", "每次换弹，手里的枪随机换一把", 2,
     {"mechanics": {"reload_surprise": True}}, ("cond", "reload_surprise")),
    ("off_hit_ammo", "命中补给", "打中敌人回子弹，但弹匣只有一半", 1,
     {"mechanics": {"hit_ammo_on": True}}, ("event", "get_ammo_from_hits_double_reload_time")),
    ("off_marksman", "精确打击", "只有打中弱点才有伤害，打中加倍", 3,
     {"mechanics": {"marksman_on": True}}, ("event", "marksman")),
    ("off_boots", "侦察兵", "自带心肺加速器，但受到伤害 +50%", 2,
     {"mods": {"k01_dmg_in": 1.5, "k04_inf_stamina_on": True}}, ("event", "super_boots")),
    ("off_wga", "以牙还牙", "你打到队友的伤害，同样打回你自己", 3,
     {"mechanics": {"wga_on": True}}, ("event", "what_goes_around")),
    ("off_boss_invasion", "Boss 入侵", "≥N12 关卡每杀 200 敌人出现阵营 Boss", 3,
     {"mechanics": {"boss_on": True}}, ("event", "boss_invasion")),
    ("off_better_gear_balance", "更好的战备平衡", "重做武器/载具/炮台/战备与天赋，新增 6 项专属天赋", 1,
     {"mods": {"better_gear_balance": True}}, None),
    ("off_better_enemy_balance", "更好的怪物平衡", "盾兵远雷、光能加血、原版上限协同巡逻（3~5%稀有重甲）与警报报复重做", 3,
     {"mods": {"better_enemy_balance": True}}, None),
]
DEFAULT_ENABLED_OFFICIAL_IDS = {"off_better_gear_balance", "off_better_enemy_balance"}
RETIRED_OFFICIAL_IDS = {"off_saber", "off_blackout"}
OFFICIAL_IDS = {row[0] for row in OFFICIAL_SPECS}
OFFICIAL_BY_ID = {row[0]: row for row in OFFICIAL_SPECS}
LEGACY_TO_OFFICIAL = {row[5]: row[0] for row in OFFICIAL_SPECS if row[5] is not None}
MIGRATED_LEGACY_EVENTS = {row[5][1] for row in OFFICIAL_SPECS if row[5] and row[5][0] == "event"}


def official_cards(enabled_ids=None):
    on_set = set(enabled_ids or ())
    out = []
    for oid, name, desc, cidx, payload, _legacy in OFFICIAL_SPECS:
        it = make_item({"name": name, "desc": desc, "color_idx": cidx}, payload, enabled=(oid in on_set))
        it["id"] = oid
        it["official"] = True
        out.append(it)
    return out


def _sync_official_cards(items):
    """用最新 OFFICIAL_SPECS 刷新本地已存在官方卡的 name/desc/color_idx/code/payload/official，
    完整保留用户原有的 enabled 开关状态与自定义卡片顺序。返回 (新列表, 是否有字段变化)。"""
    latest = {c["id"]: c for c in official_cards()}
    out = []
    changed = False
    for it in (items or []):
        if not isinstance(it, dict):
            continue
        oid = it.get("id")
        ref = latest.get(oid)
        if ref is not None:
            synced = dict(ref)
            synced["enabled"] = bool(it.get("enabled"))
            if (
                it.get("name") != synced["name"]
                or it.get("desc") != synced["desc"]
                or it.get("color_idx") != synced["color_idx"]
                or it.get("code") != synced["code"]
                or it.get("payload") != synced["payload"]
                or it.get("official") is not True
            ):
                changed = True
            out.append(synced)
        else:
            out.append(it)
    return out, changed


def restore_official_cards(items):
    existing = {it["id"]: it for it in (items or []) if isinstance(it, dict) and it.get("id")}
    added = 0
    officials = []
    for card in official_cards():
        oid = card["id"]
        if oid in existing:
            cur = dict(card)
            cur["enabled"] = bool(existing[oid].get("enabled"))
            officials.append(cur)
        else:
            officials.append(card)
            added += 1
    customs = [it for it in (items or []) if isinstance(it, dict) and it.get("id") not in OFFICIAL_IDS]
    return (officials + customs)[:MAX_ITEMS], added


def _legacy_enabled_from_play():
    cfg = pm.load()
    on_ids = set()
    if cfg.get("env") == "ghost_town":
        on_ids.add("off_ghost_town")
    if cfg.get("cond") == "reload_surprise":
        on_ids.add("off_reload_surprise")
    for ev in pm.split_list(cfg.get("event")):
        oid = LEGACY_TO_OFFICIAL.get(("event", ev))
        if oid:
            on_ids.add(oid)
    return cfg, on_ids


def ensure_official_cards(path=None, migrate_play=True, write=True):
    """首次升级时生成官方卡并一次性把 play.txt 旧内置玩法迁到官方卡（保留备份；不碰 split 与 better_loadout）；
    后续版本新增的官方卡会按 official_seen 增量补入一次（用户主动删除过的不再强加）；
    DEFAULT_ENABLED_OFFICIAL_IDS 在首次初始化或首次补发时默认开启。"""
    fp = Path(path) if path else FILE
    raw = None
    try:
        raw = json.loads(fp.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        raw = None
    if isinstance(raw, dict) and raw.get("official_init"):
        existing = load_library(fp)
        cleaned = [it for it in existing if it.get("id") not in RETIRED_OFFICIAL_IDS]
        removed_retired = len(cleaned) != len(existing)
        cleaned, refreshed_officials = _sync_official_cards(cleaned)
        seen_officials = raw.get("official_seen")
        if not isinstance(seen_officials, list):
            # 老版本尚无 official_seen：视原官方卡已发放过，仅补发后续新增官方卡
            seen_set = set(OFFICIAL_IDS) - {"off_better_gear_balance", "off_better_enemy_balance"}
        else:
            seen_set = set(seen_officials)
        missing_new = [oid for oid, *_ in OFFICIAL_SPECS if oid not in seen_set]
        if not missing_new and not removed_retired and not refreshed_officials:
            return cleaned, False
        existing_ids = {it["id"] for it in cleaned}
        add_cards = [
            c for c in official_cards(DEFAULT_ENABLED_OFFICIAL_IDS)
            if c["id"] in missing_new and c["id"] not in existing_ids
        ]
        if add_cards:
            officials = [it for it in cleaned if it.get("id") in OFFICIAL_IDS]
            customs = [it for it in cleaned if it.get("id") not in OFFICIAL_IDS]
            order = {row[0]: i for i, row in enumerate(OFFICIAL_SPECS)}
            officials = sorted(officials + add_cards, key=lambda it: order.get(it["id"], 999))
            merged = (officials + customs)[:MAX_ITEMS]
        else:
            merged = cleaned
        if write:
            try:
                save_library(merged, fp)
            except OSError:
                return merged, False
        return merged, bool(add_cards or removed_retired or refreshed_officials)

    existing = load_library(fp)
    on_ids = set(DEFAULT_ENABLED_OFFICIAL_IDS)
    cfg = None
    if migrate_play and path is None:
        cfg, legacy_on = _legacy_enabled_from_play()
        on_ids |= legacy_on

    cards = official_cards(on_ids)
    seen = {c["id"] for c in cards}
    for it in existing:
        if it["id"] not in seen:
            seen.add(it["id"])
            cards.append(it)
    cards = cards[:MAX_ITEMS]

    if write:
        try:
            save_library(cards, fp)
        except OSError:
            return cards, False
        if migrate_play and path is None and cfg is not None and on_ids:
            # 备份旧 play.txt（只留一次，不覆盖已有备份）
            try:
                play_fp = Path(pm.PLAY)
                bak_fp = Path(pm.PLAY + ".pre_cards.bak")
                if play_fp.exists() and not bak_fp.exists():
                    safe_write.write_text(bak_fp, play_fp.read_text(encoding="utf-8"))
            except OSError:
                pass
            # 清掉已迁移走的内置 event / cond / env，保留 split、better_loadout 和试炼场参数
            kept_evs = [e for e in pm.split_list(cfg.get("event")) if e not in MIGRATED_LEGACY_EVENTS]
            updates = {"event": ",".join(kept_evs)}
            if cfg.get("cond") == "reload_surprise":
                updates["cond"] = ""
            if cfg.get("env") == "ghost_town":
                updates["env"] = ""
            try:
                pm.update_keys(updates)
            except OSError:
                pass
    return cards, True


# ---------------------------------------------------------------- 持久化库（mod/custom_modifiers.json）
def make_item(meta, payload, code="", enabled=False):
    p = normalize_payload(payload)
    name = (meta.get("name") or "").strip() or auto_name(p)
    desc = (meta.get("desc") or "").strip() or short_desc(p)
    cidx = int(meta.get("color_idx") or 0) % len(CARD_COLORS)
    if not code:
        code = encode_code(p, {"name": name, "desc": desc, "color_idx": cidx}, fmt="short", include_meta=True)
    canon = encode_code(p, None, fmt="short", include_meta=False) if p else code
    digest = hashlib.sha1(canon.encode("ascii", errors="ignore")).hexdigest()[:10]
    return {
        "id": "cm_" + digest,
        "name": name[:24],
        "desc": desc[:64],
        "color_idx": cidx,
        "enabled": bool(enabled),
        "code": code,
        "payload": p,
    }


def load_library(path=None):
    fp = Path(path) if path else FILE
    try:
        raw = json.loads(fp.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    out = []
    seen_ids = set()
    items_raw = raw.get("items") if isinstance(raw, dict) else []
    if not isinstance(items_raw, list):
        return []
    for item in items_raw[:MAX_ITEMS]:
        if not isinstance(item, dict) or not isinstance(item.get("payload"), dict):
            continue
        try:
            p = normalize_payload(item["payload"])
            if not p:
                continue
            meta = {"name": item.get("name", ""), "desc": item.get("desc", ""), "color_idx": item.get("color_idx", 0)}
            built = make_item(meta, p, code=item.get("code", ""), enabled=bool(item.get("enabled")))
            if isinstance(item.get("id"), str) and item["id"]:
                built["id"] = item["id"]
            if item.get("official") or built["id"] in OFFICIAL_IDS:
                built["official"] = True
            if built["id"] in seen_ids:
                continue
            seen_ids.add(built["id"])
            out.append(built)
        except Exception:
            continue
    return out


def save_library(items, path=None):
    fp = Path(path) if path else FILE
    fp.parent.mkdir(parents=True, exist_ok=True)
    safe_write.write_text(
        fp,
        json.dumps(
            {"version": 1, "official_init": True, "official_seen": sorted(OFFICIAL_IDS), "items": items[:MAX_ITEMS]},
            ensure_ascii=False, indent=1,
        ),
        crlf=True,
    )


def active_payloads(path=None):
    return [it["payload"] for it in load_library(path) if it.get("enabled")]


def active_merged(path=None):
    return merge_payloads(active_payloads(path))


# ---------------------------------------------------------------- 房主活跃卡片同步串（hellbox_cmod_cards）
# 格式：HBC1|<id>^<name>^<desc>^<code>|<id>^<name>^<desc>^<code>
# 供游戏写进 Steam 房间数据 hellbox_cmod_cards，客机界面展示房主开着的卡（即使客机本地没有该卡）。
# 预算策略：总 UTF-8 字节不超过 budget（默认 3500，远低于 Steam 单值 8192 上限）；
# 优先保证所有启用卡的 id / name / desc 完整发出，再在剩余预算内逐张填入分享码 code（超长则省略 code）。
CARDS_SYNC_PREFIX = "HBC1|"
CARDS_SYNC_BUDGET = 3500


def _esc_card_field(s):
    out = str(s or "")
    for ch, rep in (("%", "%25"), ("|", "%7C"), ("^", "%5E"), ("\r", "%0D"), ("\n", "%0A")):
        out = out.replace(ch, rep)
    return out


def _unesc_card_field(s):
    return re.sub(r"%([0-9A-Fa-f]{2})", lambda m: chr(int(m.group(1), 16)), str(s or ""))


def encode_cards_sync(items, budget=CARDS_SYNC_BUDGET):
    enabled = [it for it in (items or []) if isinstance(it, dict) and it.get("enabled")]
    if not enabled:
        return ""
    budget = max(64, int(budget or CARDS_SYNC_BUDGET))
    prefix_bytes = len(CARDS_SYNC_PREFIX.encode("utf-8"))

    # 第一轮：优先塞进所有卡的 id / name / desc（不含 code）
    bases = []
    codes = []
    used = prefix_bytes
    for it in enabled:
        cid = _esc_card_field((it.get("id") or "")[:32])
        name = _esc_card_field((it.get("name") or "")[:24])
        desc = _esc_card_field((it.get("desc") or "")[:64])
        base = f"{cid}^{name}^{desc}^"
        sep = 1 if bases else 0
        need = sep + len(base.encode("utf-8"))
        if used + need > budget:
            break
        bases.append(base)
        codes.append(_esc_card_field((it.get("code") or "").strip()))
        used += need

    if not bases:
        return ""

    # 第二轮：剩余预算依次填入每张卡的分享码（单张放不下就省略，不影响其他较短的卡）
    parts = []
    for base, code in zip(bases, codes):
        if code:
            cbytes = len(code.encode("utf-8"))
            if used + cbytes <= budget:
                parts.append(base + code)
                used += cbytes
                continue
        parts.append(base)
    return CARDS_SYNC_PREFIX + "|".join(parts)


def decode_cards_sync(text):
    if not isinstance(text, str) or not text.startswith(CARDS_SYNC_PREFIX):
        return []
    body = text[len(CARDS_SYNC_PREFIX):]
    if not body:
        return []
    out = []
    for chunk in body.split("|"):
        fields = chunk.split("^")
        if len(fields) < 3:
            continue
        out.append({
            "id": _unesc_card_field(fields[0]),
            "name": _unesc_card_field(fields[1]),
            "desc": _unesc_card_field(fields[2]),
            "code": _unesc_card_field(fields[3]) if len(fields) >= 4 else "",
        })
    return out


def active_cards_sync(path=None, budget=CARDS_SYNC_BUDGET):
    return encode_cards_sync(load_library(path), budget=budget)
