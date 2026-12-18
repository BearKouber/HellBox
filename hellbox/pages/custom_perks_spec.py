"""自定义天赋（预埋 8 槽 + 28 条词条积木）与平台武器改造（39 把公开武器 × 12 条词条）唯一正本。

本模块遵循单一数据源契约：
- P:\\Claude\\HellBox 为权威正本，零 Qt 依赖，纯标准库实现；
- P:\\Bot\\hellbox-hub 通过 tools/sync_codec.py 直接同步复用，严禁手抄字段表；
- 武器清单严格来自公开安全文件 ai/weapon_fields.json，不引用任何私有/敏感数据。
"""
from __future__ import annotations

import json
import math
from pathlib import Path
from urllib.parse import quote

MAX_CUSTOM_PERKS = 8
MAX_AFFIXES_PER_PERK = 8
MAX_PERK_NAME_BYTES = 24
MAX_PERK_DESC_BYTES = 120
MAX_WEAPON_MODS = 39

CUSTOM_PERK_SLOTS = tuple(f"perk_hb_custom_{i}" for i in range(1, MAX_CUSTOM_PERKS + 1))

# 8 枚通用战术徽章（与 mod/better_icons.py 的 CUSTOM_ICON_NAMES 一一对应）
CUSTOM_PERK_ICONS = [
    {"idx": 0, "icon": "perk_hb_custom_01", "key": "assault", "label": "突击矛头", "en": "Assault", "hint": "突击兵 / 游侠 / 速攻"},
    {"idx": 1, "icon": "perk_hb_custom_02", "key": "heavy", "label": "重装堡垒", "en": "Heavy", "hint": "坦克 / 重甲 / 盾卫"},
    {"idx": 2, "icon": "perk_hb_custom_03", "key": "medic", "label": "战地医疗", "en": "Medic", "hint": "医生 / 吸血 / 续航"},
    {"idx": 3, "icon": "perk_hb_custom_04", "key": "engineer", "label": "工程炮台", "en": "Engineer", "hint": "炮台 / 阵地 / 防御"},
    {"idx": 4, "icon": "perk_hb_custom_05", "key": "demo", "label": "爆破火力", "en": "Demolition", "hint": "手雷 / 爆破 / 轨道打击"},
    {"idx": 5, "icon": "perk_hb_custom_06", "key": "recon", "label": "侦察幽灵", "en": "Recon", "hint": "狙击 / 潜行 / 孤狼"},
    {"idx": 6, "icon": "perk_hb_custom_07", "key": "support", "label": "补给支援", "en": "Support", "hint": "满弹 / 光环 / 团队辅助"},
    {"idx": 7, "icon": "perk_hb_custom_08", "key": "berserk", "label": "狂战异变", "en": "Berserker", "hint": "残血狂暴 / 玻璃大炮 / 整活"},
]
CUSTOM_ICON_NAMES = tuple(item["icon"] for item in CUSTOM_PERK_ICONS)

PERK_AFFIX_GROUPS = [
    ("survive", "生存与防御", "#88CCA4"),
    ("mobility", "机动与身法", "#64B5F6"),
    ("firepower", "火力与弹药", "#E5734D"),
    ("strat", "战备与装备", "#7FA8E0"),
    ("aura", "成长与光环", "#F4D068"),
    ("drawback", "特殊代价", "#C3A6E0"),
]

# 28 条联机零坑天赋词条积木（稳定 id 永不复用；数值型天然正负双向）
# type: "bool" | "int" | "f100" | "enum"
PERK_AFFIX_SPEC = [
    # --- A. 生存与防御 (1..7) ---
    {
        "id": 1, "key": "hp_mult", "group": "survive", "type": "f100", "default": 1.0,
        "range": (0.4, 3.0), "step": 0.05, "unit": "x",
        "label": "最大血量倍率", "en": "Max Health Multiplier",
        "tip": "按倍率缩放个人最大生命值（<1 脆皮，>1 血牛），走血量安全总线。",
    },
    {
        "id": 2, "key": "dmg_in_mult", "group": "survive", "type": "f100", "default": 1.0,
        "range": (0.4, 2.5), "step": 0.05, "unit": "x",
        "label": "受到伤害倍率", "en": "Damage Taken Multiplier",
        "tip": "护甲之后结算，同时覆盖生命与护盾（<1 减伤，>1 易伤）。",
    },
    {
        "id": 3, "key": "armor_tier", "group": "survive", "type": "enum", "default": "vanilla",
        "opts": [("vanilla", "原版"), ("none", "无甲(0/0)"), ("light", "轻甲(5/60)"), ("heavy", "重甲(15/100)")],
        "label": "护甲等级覆写", "en": "Armor Tier Override",
        "tip": "直接覆写个人护甲阈值（无甲更脆、重甲高跳弹）。",
    },
    {
        "id": 4, "key": "knockdown_immune", "group": "survive", "type": "bool", "default": False,
        "label": "免疫击倒", "en": "Knockdown Immunity",
        "tip": "免疫普通冲撞与爆炸击倒效果，保持站立输出。",
    },
    {
        "id": 5, "key": "kill_heal_pct", "group": "survive", "type": "int", "default": 0,
        "range": (0, 30), "step": 1, "unit": "pct",
        "label": "击杀回血%", "en": "Heal On Kill %",
        "tip": "每次击杀敌军按自身最大生命百分比回复生命（带 0.25 秒节流）。",
    },
    {
        "id": 6, "key": "regen_pct", "group": "survive", "type": "int", "default": 0,
        "range": (0, 15), "step": 1, "unit": "pct_s",
        "label": "脱战每秒回血%", "en": "Idle Regen %/s",
        "tip": "站定脱战时每秒按最大生命百分比持续回复（倒地不触发）。",
    },
    {
        "id": 7, "key": "bleedout_mult", "group": "survive", "type": "f100", "default": 1.0,
        "range": (0.25, 3.0), "step": 0.05, "unit": "x",
        "label": "倒地流血速度", "en": "Bleedout Rate",
        "tip": "<1 延长倒地待救时间，>1 倒地后更快流血阵亡。",
    },
    # --- B. 机动与身法 (8..12) ---
    {
        "id": 8, "key": "speed_mult", "group": "mobility", "type": "f100", "default": 1.0,
        "range": (0.7, 1.5), "step": 0.05, "unit": "x",
        "label": "移动速度倍率", "en": "Move Speed Multiplier",
        "tip": "个人移动速度缩放（硬上限 1.5× 防止原版动画滑步）。",
    },
    {
        "id": 9, "key": "stamina_drain", "group": "mobility", "type": "f100", "default": 1.0,
        "range": (0.0, 2.5), "step": 0.05, "unit": "x",
        "label": "冲刺体力消耗", "en": "Sprint Stamina Cost",
        "tip": "0.0× 为无限冲刺体力（心肺级），>1.0× 体力消耗更快。",
    },
    {
        "id": 10, "key": "dive_reload", "group": "mobility", "type": "bool", "default": False,
        "label": "鱼跃自动换弹散热", "en": "Dive Auto Reload & Cool",
        "tip": "执行鱼跃扑倒瞬间自动补满当前武器弹匣并清零激光热量。",
    },
    {
        "id": 11, "key": "dive_invuln", "group": "mobility", "type": "bool", "default": False,
        "label": "鱼跃短暂无敌", "en": "Dive Invulnerability",
        "tip": "鱼跃空中/翻滚阶段免疫伤害，适合高操作游侠流派。",
    },
    {
        "id": 12, "key": "stealth_cloak", "group": "mobility", "type": "bool", "default": False,
        "label": "脱战隐身(静默协议)", "en": "Out-of-Combat Stealth",
        "tip": "脱战 8 秒后进入烟雾级隐身，开枪/丢球/受击破隐，破隐前 1.5 秒枪械伤害 +100%。",
    },
    # --- C. 火力与弹药 (13..19) ---
    {
        "id": 13, "key": "dmg_out_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.4, 3.0), "step": 0.05, "unit": "x",
        "label": "枪械造成伤害", "en": "Weapon Damage Multiplier",
        "tip": "仅缩放佩戴者手持武器的造成伤害（不影响战备与队友）。",
    },
    {
        "id": 14, "key": "crit_dmg_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.5, 3.0), "step": 0.05, "unit": "x",
        "label": "直射暴击增幅", "en": "Crit Damage Multiplier",
        "tip": "仅缩放佩戴者垂直命中弱点时的暴击伤害。",
    },
    {
        "id": 15, "key": "melee_dmg_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.5, 4.0), "step": 0.05, "unit": "x",
        "label": "近战伤害倍率", "en": "Melee Damage Multiplier",
        "tip": "缩放个人近战挥击、刺刀与军刀伤害。",
    },
    {
        "id": 16, "key": "reload_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.4, 2.0), "step": 0.05, "unit": "x",
        "label": "换弹耗时倍率", "en": "Reload Time Multiplier",
        "tip": "<1.0× 换弹更快，>1.0× 换弹更慢；按人独立生效不污染他人。",
    },
    {
        "id": 17, "key": "laser_heat_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.3, 2.0), "step": 0.05, "unit": "x",
        "label": "激光发热倍率", "en": "Laser Heat Multiplier",
        "tip": "<1.0× 激光枪散热更快/更难过热，>1.0× 更容易过热。",
    },
    {
        "id": 18, "key": "vamp_hit_pct", "group": "firepower", "type": "int", "default": 0,
        "range": (0, 25), "step": 1, "unit": "pct",
        "label": "命中吸血%", "en": "Lifesteal On Hit %",
        "tip": "命中敌军按造成伤害的百分比回复自身生命（带 0.2s CD，打队友不触发）。",
    },
    {
        "id": 19, "key": "start_full_ammo", "group": "firepower", "type": "bool", "default": False,
        "label": "出生/落地满备弹", "en": "Full Reserve On Spawn",
        "tip": "出生及自己呼叫的战备武器落地自动满备弹（严守网络上限）。",
    },
    # --- D. 战备与装备 (20..24) ---
    {
        "id": 20, "key": "strat_cd_mult", "group": "strat", "type": "f100", "default": 1.0,
        "range": (0.3, 2.5), "step": 0.05, "unit": "x",
        "label": "战备冷却倍率", "en": "Stratagem Cooldown",
        "tip": "<1.0× 缩短个人战备冷却，>1.0× 延长冷却。",
    },
    {
        "id": 21, "key": "strat_callin_mult", "group": "strat", "type": "f100", "default": 1.0,
        "range": (0.3, 2.0), "step": 0.05, "unit": "x",
        "label": "呼叫落地时间", "en": "Call-In Time Multiplier",
        "tip": "<1.0× 战备更快落地，>1.0× 延迟更久。",
    },
    {
        "id": 22, "key": "red_strat_dmg", "group": "strat", "type": "f100", "default": 1.0,
        "range": (0.5, 2.5), "step": 0.05, "unit": "x",
        "label": "红色进攻战备伤害", "en": "Red Stratagem Damage",
        "tip": "缩放佩戴者呼叫的红色轨道/空袭战备伤害。",
    },
    {
        "id": 23, "key": "green_turret_dmg", "group": "strat", "type": "f100", "default": 1.0,
        "range": (0.5, 2.5), "step": 0.05, "unit": "x",
        "label": "绿色防御战备伤害", "en": "Green Turret Damage",
        "tip": "缩放佩戴者部署的己方防御炮台与地雷伤害。",
    },
    {
        "id": 24, "key": "grenade_bonus", "group": "strat", "type": "int", "default": 0,
        "range": (-2, 4), "step": 1, "unit": "delta",
        "label": "手雷携带上限增减", "en": "Grenade Capacity Delta",
        "tip": "增减个人手雷上限与初始携带量（最终钳制于 0～15）。",
    },
    # --- E. 成长与团队光环 (25..27) ---
    {
        "id": 25, "key": "low_hp_berserk", "group": "aura", "type": "int", "default": 0,
        "range": (0, 150), "step": 5, "unit": "pct",
        "label": "残血狂暴最高增伤%", "en": "Low-HP Berserk Max %",
        "tip": "血量越低枪械伤害越高，濒死时最高达到 +N% 增伤。",
    },
    {
        "id": 26, "key": "proximity_mode", "group": "aura", "type": "enum", "default": "off",
        "opts": [
            ("off", "无"),
            ("buddy_dmg", "贴贴增伤(+25%)"),
            ("buddy_dr", "贴贴减伤(-20%)"),
            ("lone_dmg", "孤狼增伤(+30%)"),
            ("lone_dr", "孤狼减伤(-25%)"),
        ],
        "label": "编队距离光环", "en": "Squad Proximity Aura",
        "tip": "贴贴=10m 内有存活队友；孤狼=15m 外无队友（需局内≥2名存活玩家生效）。",
    },
    {
        "id": 27, "key": "sample_dmg_pct", "group": "aura", "type": "int", "default": 0,
        "range": (0, 15), "step": 1, "unit": "pct",
        "label": "拾荒成长(每样本%)", "en": "Scavenger %/Sample",
        "tip": "本局每拾取 1 枚研究样本，个人伤害叠加 +N%（上限 +150%）。",
    },
    # --- F. 专属高风险代价 (28) ---
    {
        "id": 28, "key": "drawback_flag", "group": "drawback", "type": "enum", "default": "none",
        "opts": [
            ("none", "无"),
            ("no_dive", "禁止鱼跃"),
            ("no_regen", "禁用自动回血"),
            ("glass_down", "倒地即阵亡"),
        ],
        "label": "特殊限制代价", "en": "Special Drawback",
        "tip": "搭配强力正面词条使用的高风险负面限制。",
    },
    # --- G. 按人独立武器改造词条 + 触发条件 (29..35，不污染队友共享武器表) ---
    {
        "id": 29, "key": "wep_trigger", "group": "firepower", "type": "enum", "default": "always",
        "opts": [
            ("always", "常驻生效"),
            ("fortress", "阵地模式(绿战备/阵地30m内)"),
            ("bipod", "架枪模式(站定瞄准)"),
            ("low_hp", "残血触发(血量<50%)"),
            ("buddy", "编队协同(10m内有队友)"),
            ("lone", "孤狼触发(15m外无队友)"),
        ],
        "label": "武器改造触发条件", "en": "Weapon Mod Trigger",
        "tip": "控制本天赋内的武器改造词条（穿甲/元素/射速/散布/弹匣/穿透）何时激活；可复刻阵地核心等条件联动。",
    },
    {
        "id": 30, "key": "wep_ap_tier", "group": "firepower", "type": "enum", "default": "vanilla",
        "opts": [
            ("vanilla", "原版"),
            ("ap", "穿甲（AP）"),
            ("antitank", "反重甲（无视重甲）"),
        ],
        "label": "武器穿甲强化", "en": "Weapon Armor Piercing",
        "tip": "按佩戴者独立生效（主客机双端同步），不污染队友同款枪；受「武器改造触发条件」控制。",
    },
    {
        "id": 31, "key": "wep_elem", "group": "firepower", "type": "enum", "default": "none",
        "opts": [
            ("none", "无"),
            ("burn", "燃烧"),
            ("poison", "剧毒 DOT"),
            ("frost", "强力减速"),
            ("stun", "震荡顿挫"),
        ],
        "label": "弹头元素附魔", "en": "Weapon Elemental Rounds",
        "tip": "佩戴者枪械命中敌军时附加原版状态效果（主端直发/客机走 RPC，带防刷屏节流）；受触发条件控制。",
    },
    {
        "id": 32, "key": "wep_rof_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.5, 2.5), "step": 0.05, "unit": "x",
        "label": "个人射速倍率", "en": "Personal Fire Rate",
        "tip": "按持枪人独立缩放实弹与发射器的开火间隔，不改共享武器表；受触发条件控制。",
    },
    {
        "id": 33, "key": "wep_spread_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.2, 2.0), "step": 0.05, "unit": "x",
        "label": "个人精准/散布倍率", "en": "Personal Spread Multiplier",
        "tip": "<1.0× 弹道更集中精准，仅在佩戴者射击瞬间生效并立即还原；受触发条件控制。",
    },
    {
        "id": 34, "key": "wep_mag_mult", "group": "firepower", "type": "f100", "default": 1.0,
        "range": (0.5, 3.0), "step": 0.05, "unit": "x",
        "label": "个人弹匣容量倍率", "en": "Personal Magazine Size",
        "tip": "按武器实例独立扩容弹匣上限（严守网络上限，条件失效或换人自动还原）；受触发条件控制。",
    },
    {
        "id": 35, "key": "wep_pierce", "group": "firepower", "type": "enum", "default": "vanilla",
        "opts": [
            ("vanilla", "原版"),
            ("piercing", "穿透"),
            ("unstoppable", "不可阻挡"),
        ],
        "label": "实弹穿透等级", "en": "Ballistic Piercing",
        "tip": "仅对实弹枪械生效（激光类自动跳过防崩），开火瞬间生效并立即还原；受触发条件控制。",
    },
]

PERK_AFFIX_BY_ID = {row["id"]: row for row in PERK_AFFIX_SPEC}
PERK_AFFIX_BY_KEY = {row["key"]: row for row in PERK_AFFIX_SPEC}

# 一键职业模板（供网页工坊快速起步）
PERK_PRESETS = [
    {
        "key": "medic", "icon": 2, "name": "战地医疗兵",
        "desc": "团队续航手：高血量、击杀与脱战回血、贴贴减伤，但枪械输出略降。",
        "affixes": {"hp_mult": 1.3, "kill_heal_pct": 12, "regen_pct": 4, "proximity_mode": "buddy_dr", "dmg_out_mult": 0.85},
    },
    {
        "key": "juggernaut", "icon": 1, "name": "重装堡垒",
        "desc": "重甲免疫击倒、受击减伤、高血量，代价是移速偏慢且禁止鱼跃。",
        "affixes": {"hp_mult": 1.6, "dmg_in_mult": 0.75, "armor_tier": "heavy", "knockdown_immune": True, "speed_mult": 0.85, "drawback_flag": "no_dive"},
    },
    {
        "key": "assassin", "icon": 5, "name": "幽灵刺客",
        "desc": "脱战隐身 + 孤狼增伤 + 暴击增幅 + 鱼跃换弹，身板极脆。",
        "affixes": {"stealth_cloak": True, "proximity_mode": "lone_dmg", "crit_dmg_mult": 1.5, "dive_reload": True, "hp_mult": 0.65},
    },
    {
        "key": "demoman", "icon": 4, "name": "轨道爆破手",
        "desc": "红战备高伤、急速冷却与落地、多带手雷，枪械换弹偏慢。",
        "affixes": {"red_strat_dmg": 1.5, "strat_cd_mult": 0.7, "strat_callin_mult": 0.6, "grenade_bonus": 3, "reload_mult": 1.3},
    },
    {
        "key": "engineer", "icon": 3, "name": "阵地工程师",
        "desc": "绿战备炮台高伤、战备冷却加快、开局满备弹。",
        "affixes": {"green_turret_dmg": 1.5, "strat_cd_mult": 0.75, "start_full_ammo": True, "hp_mult": 1.15},
    },
    {
        "key": "berserker", "icon": 7, "name": "血怒狂战士",
        "desc": "残血最高 +120% 增伤 + 命中吸血 + 无限体力，但禁用自动回血且倒地即死。",
        "affixes": {"low_hp_berserk": 120, "vamp_hit_pct": 10, "stamina_drain": 0.0, "speed_mult": 1.2, "drawback_flag": "glass_down"},
    },
    {
        "key": "fortress_gunner", "icon": 3, "name": "阵地火控核心",
        "desc": "靠近己方绿战备或阵地目标 30m 内时，手持枪械获得反重甲、射速 +30%、散布减半，并强化炮台输出。",
        "affixes": {
            "wep_trigger": "fortress",
            "wep_ap_tier": "antitank",
            "wep_rof_mult": 1.3,
            "wep_spread_mult": 0.5,
            "green_turret_dmg": 1.3,
            "dmg_in_mult": 0.85,
        },
    },
]

# ---------------------------------------------------------------- 平台武器改造（39 把公开武器 × 12 项词条）
# 稳定武器 ID 顺序（严格与 ai/weapon_fields.json order 对齐，永不重排已有序号）
WEAPON_ORDER_FALLBACK = (
    ("wep_assaultrifle_01", "primary", "firearm", "AR19“解放者”", "AR-19 'Liberator'"),
    ("wep_assaultrifle_02", "primary", "firearm", "AR20L“正义”", "AR-20L 'Justice'"),
    ("wep_assaultrifle_03", "primary", "firearm", "AR22C“爱国者”", "AR-22C 'Patriot'"),
    ("wep_nailgun_01", "primary", "firearm", "AR14D“典范”", "AR-14D 'Paragon'"),
    ("wep_machinegun_light", "primary", "firearm", "MG105“盟友”", "MG-105 'Stalwart'"),
    ("wep_shotgun_01", "primary", "firearm", "SG225“破裂者”", "SG-225 'Breaker'"),
    ("wep_shotgun_02", "primary", "firearm", "SG8“制裁者”", "SG-8 'Punisher'"),
    ("wep_shotgun_03", "primary", "firearm", "DBS2“双重解放”", "DBS-2 'Double Freedom'"),
    ("wep_submachinegun_01", "primary", "firearm", "SMG45“防卫者”", "SMG-45 'Defender'"),
    ("wep_submachinegun_02", "primary", "firearm", "MP98“骑士”冲锋枪", "MP-98 'Knight'"),
    ("wep_submachinegun_03", "primary", "firearm", "SMG34“忍者”", "SMG-34 'Ninja'"),
    ("wep_marksmanrifle_01", "primary", "firearm", "LHO63“野营者”", "LHO-63 'Camper'"),
    ("wep_bolt_action_01", "primary", "firearm", "M2016“建构”", "M2016 'Constitution'"),
    ("wep_railgun_01", "primary", "firearm", "RX1轨道枪", "RX-1 Rail Gun"),
    ("wep_canisterrifle_01", "primary", "firearm", "CR9“抑制者”", "CR-9 'Suppressor'"),
    ("wep_plasma_01", "primary", "firearm", "PLAS1“焦土”", "PLAS-1 'Scorcher'"),
    ("wep_laserrifle_01", "primary", "beam", "LAS5“长柄镰”", "LAS-5 'Scythe'"),
    ("wep_laserrifle_02", "primary", "beam", "LAS16“镰刀”", "LAS-16 'Sickle'"),
    ("wep_lasersmg_01", "primary", "beam", "LAS12“短刀”", "LAS-12 'Tanto'"),
    ("wep_lasershotgun_01", "primary", "beam", "LAS13「三叉戟」", "LAS-13 'Trident'"),
    ("wep_arcrifle_01", "primary", "arc", "AC3电弧发射器", "AC-3 Arc Thrower"),
    ("wep_arcshotgun_01", "primary", "arc", "AC5电弧霰弹枪", "AC-5 Arc Shotgun"),
    ("wep_pistol_01", "sidearm", "firearm", "P2“和平制造者”", "P-2 'Peacemaker'"),
    ("wep_revolver_01", "sidearm", "firearm", "P6“神枪手”", "P-6 'Gunslinger'"),
    ("wep_flamepistol_01", "sidearm", "flame", "FLAM24“烈焰”", "FLAM-24 'Pyro'"),
    ("wep_plasmapistol_01", "sidearm", "firearm", "PLAS3“焦痕”", "PLAS-3 'Singe'"),
    ("wep_mg_01", "support", "firearm", "MG94机枪", "MG-94 Machine Gun"),
    ("wep_mg_02", "support", "firearm", "MGX42机枪", "MGX-42 Machine Gun"),
    ("wep_lasercannon_01", "support", "beam", "LAS98 激光大炮", "LAS-98 Laser Cannon"),
    ("wep_20mm_cannon", "support", "firearm", "AC22“达姆”", "AC-22 Dum-Dum"),
    ("wep_grenadelauncher_01", "support", "launcher", "“消灭者”榴弹发射器", "M-25 'Obliterator'"),
    ("wep_mortar_01", "support", "launcher", "M25“雷鸣者”", "M-25 'Rumbler'"),
    ("wep_flamethrower_01", "support", "flame", "FLAM40“焚化炉”", "FLAM-40 'Incinerator'"),
    ("wep_chemthrower_01", "support", "flame", "TOX13“复仇者”", "TOX-13 'Avenger'"),
    ("wep_rpg_01", "support", "firearm", "RL112 无后座力步枪", "RL-112 Recoilless Rifle"),
    ("wep_law_01", "support", "firearm", "EAT17 抛弃式反战车火箭", "EAT-17"),
    ("wep_missile_launcher_01", "support", "launcher", "MLS4X“突击队”", "MLS-4X 'Commando'"),
    ("wep_satchelcharge_01", "support", "throwable", "REC6“爆破者”", "REC-6 'Demolisher'"),
    ("wep_repairtool_01", "support", "healbeam", "REP80维修工具", "REP-80"),
)

# 原生爆炸武器（用于判定 blast 词条可用性）
NATIVE_EXPLOSIVE_KEYS = frozenset({
    "wep_canisterrifle_01", "wep_plasma_01", "wep_plasmapistol_01",
    "wep_rpg_01", "wep_law_01", "wep_grenadelauncher_01",
    "wep_mortar_01", "wep_missile_launcher_01", "wep_satchelcharge_01",
})

# 无备弹一次性武器（跳过 reserve，wep_law_01 也跳过 mag）
NO_RESERVE_KEYS = frozenset({"wep_law_01", "wep_mg_02", "wep_repairtool_01"})
NO_MAG_KEYS = frozenset({"wep_law_01", "wep_satchelcharge_01", "wep_repairtool_01"})


def _load_weapon_catalog():
    """优先从公开 ai/weapon_fields.json 补充最新译名，顺序锁定 WEAPON_ORDER_FALLBACK 保协议稳定。"""
    zh_map = {}
    en_map = {}
    here = Path(__file__).resolve()
    candidates = [
        here.parents[2] / "ai" / "weapon_fields.json",
        here.parents[1] / "ai" / "weapon_fields.json",
    ]
    for path in candidates:
        if path.is_file():
            try:
                raw = json.loads(path.read_text(encoding="utf-8"))
                for k, v in (raw.get("weapons") or {}).items():
                    if isinstance(v, dict):
                        zh_map[k] = str(v.get("zh") or "").replace("\xa0", " ").strip()
                        en_map[k] = str(v.get("en") or "").replace("\xa0", " ").strip()
            except Exception:
                pass
            break
    out = []
    for idx, (k, grp, comp, zh_fb, en_fb) in enumerate(WEAPON_ORDER_FALLBACK):
        out.append({
            "id": idx,
            "key": k,
            "group": grp,
            "component": comp,
            "zh": zh_map.get(k) or zh_fb,
            "en": en_map.get(k) or en_fb,
            "explosive": k in NATIVE_EXPLOSIVE_KEYS,
        })
    return out


WEAPON_CATALOG = _load_weapon_catalog()
WEAPON_BY_ID = {w["id"]: w for w in WEAPON_CATALOG}
WEAPON_BY_KEY = {w["key"]: w for w in WEAPON_CATALOG}

WEAPON_GROUPS = [
    ("primary", "主武器"),
    ("sidearm", "副武器"),
    ("support", "支援武器"),
]

# 12 条公开安全武器改造词条（稳定 id 0..11）
WEAPON_MOD_SPEC = [
    {
        "id": 0, "key": "dmg", "type": "f100", "default": 1.0,
        "range": (0.2, 5.0), "step": 0.05, "unit": "x",
        "label": "伤害倍率", "en": "Damage Multiplier",
        "tip": "缩放武器伤害、暴击与爆炸威力（REP-80 缩放修理量）。",
        "comps": ("firearm", "beam", "arc", "flame", "launcher", "throwable", "healbeam"),
    },
    {
        "id": 1, "key": "rof", "type": "f100", "default": 1.0,
        "range": (0.3, 4.0), "step": 0.05, "unit": "x",
        "label": "射速倍率", "en": "Fire Rate Multiplier",
        "tip": "缩放武器射速（电弧类缩短蓄力耗时）。",
        "comps": ("firearm", "launcher", "arc"),
    },
    {
        "id": 2, "key": "mag", "type": "f100", "default": 1.0,
        "range": (0.25, 4.0), "step": 0.05, "unit": "x",
        "label": "弹匣容量倍率", "en": "Magazine Size Multiplier",
        "tip": "缩放单弹匣容量，取整至少 1（激光/电弧/一次性武器不适用）。",
        "comps": ("firearm", "launcher", "flame"),
    },
    {
        "id": 3, "key": "res", "type": "f100", "default": 1.0,
        "range": (0.25, 4.0), "step": 0.05, "unit": "x",
        "label": "备弹数量倍率", "en": "Reserve Ammo Multiplier",
        "tip": "缩放开局与上限备弹（自动严守 uint4=15 / uint8=99 网络上限）。",
        "comps": ("firearm", "beam", "launcher", "flame", "throwable"),
    },
    {
        "id": 4, "key": "reload", "type": "f100", "default": 1.0,
        "range": (0.25, 3.0), "step": 0.05, "unit": "x",
        "label": "换弹时间倍率", "en": "Reload Time Multiplier",
        "tip": "<1.0× 换弹更快，>1.0× 换弹更慢（含激光换散热片）。",
        "comps": ("firearm", "beam", "launcher", "flame"),
    },
    {
        "id": 5, "key": "spread", "type": "f100", "default": 1.0,
        "range": (0.0, 4.0), "step": 0.05, "unit": "x",
        "label": "散布倍率", "en": "Spread Multiplier",
        "tip": "<1.0× 更精准（三叉戟自动按弧度安全钳制）。",
        "comps": ("firearm", "launcher", "beam_trident"),
    },
    {
        "id": 6, "key": "range", "type": "f100", "default": 1.0,
        "range": (0.4, 3.0), "step": 0.05, "unit": "x",
        "label": "射程倍率", "en": "Range Multiplier",
        "tip": "缩放子弹、光束、火焰、电弧与修理光束射程。",
        "comps": ("firearm", "beam", "arc", "flame", "healbeam"),
    },
    {
        "id": 7, "key": "heat", "type": "f100", "default": 1.0,
        "range": (0.2, 3.0), "step": 0.05, "unit": "x",
        "label": "激光发热倍率", "en": "Laser Heat Multiplier",
        "tip": "仅激光武器适用（<1.0× 更不容易过热）。",
        "comps": ("beam",),
    },
    {
        "id": 8, "key": "blast", "type": "f100", "default": 1.0,
        "range": (0.4, 2.5), "step": 0.05, "unit": "x",
        "label": "爆炸范围倍率", "en": "Blast Radius Multiplier",
        "tip": "仅原生爆炸武器、榴弹/导弹发射器与 C4 适用。",
        "comps": ("explosive",),
    },
    {
        "id": 9, "key": "ap", "type": "bool", "default": False,
        "label": "赋予穿甲", "en": "Armor Piercing",
        "tip": "赋予武器或爆炸抛射物穿甲属性。",
        "comps": ("firearm", "beam", "arc", "flame", "launcher", "throwable"),
    },
    {
        "id": 10, "key": "pierce", "type": "enum", "default": "vanilla",
        "opts": [("vanilla", "原版"), ("piercing", "轻穿透"), ("unstoppable", "不可阻挡")],
        "label": "实弹穿透模式", "en": "Penetration Mode",
        "tip": "仅实弹武器适用（严禁用于激光以避开引擎漏参崩溃）。",
        "comps": ("firearm",),
    },
    {
        "id": 11, "key": "elem", "type": "enum", "default": "vanilla",
        "opts": [
            ("vanilla", "原版"),
            ("burn", "燃烧附魔"),
            ("poison", "剧毒附魔"),
            ("frost", "冰冻减速"),
            ("stun", "电击轻顿"),
        ],
        "label": "命中元素附魔", "en": "Elemental On-Hit",
        "tip": "直射武器命中附加原版异常状态模板。",
        "comps": ("firearm", "beam", "arc", "flame"),
    },
]

WEAPON_MOD_BY_ID = {row["id"]: row for row in WEAPON_MOD_SPEC}
WEAPON_MOD_BY_KEY = {row["key"]: row for row in WEAPON_MOD_SPEC}


def weapon_supports_mod(wep_key: str, mod_key: str) -> bool:
    """精确校验某把武器是否支持该改造词条（与客户端防崩红线一致）。"""
    w = WEAPON_BY_KEY.get(wep_key)
    m = WEAPON_MOD_BY_KEY.get(mod_key)
    if not w or not m:
        return False
    comp = w["component"]
    if mod_key == "mag" and wep_key in NO_MAG_KEYS:
        return False
    if mod_key == "res" and wep_key in NO_RESERVE_KEYS:
        return False
    if mod_key == "blast":
        return w["explosive"]
    if mod_key == "spread":
        return comp in ("firearm", "launcher") or wep_key == "wep_lasershotgun_01"
    return comp in m["comps"]


def _trim_utf8(text: str, max_bytes: int) -> str:
    s = str(text or "").replace("\r", " ").replace("\n", " ").strip()
    raw = s.encode("utf-8")
    if len(raw) <= max_bytes:
        return s
    return raw[:max_bytes].decode("utf-8", errors="ignore").strip()


def _clean_typed_val(spec: dict, val):
    typ = spec["type"]
    default = spec["default"]
    if typ == "bool":
        return bool(val)
    if typ == "int":
        try:
            iv = int(round(float(val)))
        except (TypeError, ValueError):
            return default
        lo, hi = spec["range"]
        return max(int(lo), min(int(hi), iv))
    if typ == "f100":
        try:
            fv = float(val)
        except (TypeError, ValueError):
            return default
        if not math.isfinite(fv):
            return default
        lo, hi = spec["range"]
        return round(max(float(lo), min(float(hi), fv)), 2)
    if typ == "enum":
        opts = [o[0] for o in spec["opts"]]
        return val if val in opts else default
    return default


def _is_non_default(spec: dict, val) -> bool:
    if spec["type"] == "f100":
        return abs(float(val) - float(spec["default"])) > 1e-6
    return val != spec["default"]


WEP_MOD_AFFIX_KEYS = frozenset({
    "wep_ap_tier", "wep_elem", "wep_rof_mult", "wep_spread_mult", "wep_mag_mult", "wep_pierce",
})


def clean_custom_perks(raw) -> list[dict]:
    """清洗自定义天赋列表（最多 8 个、每个最多 8 条非默认词条）。"""
    if not isinstance(raw, list):
        return []
    out = []
    for item in raw:
        if len(out) >= MAX_CUSTOM_PERKS:
            break
        if not isinstance(item, dict):
            continue
        try:
            icon = int(item.get("icon", 0))
        except (TypeError, ValueError):
            icon = 0
        icon = max(0, min(len(CUSTOM_PERK_ICONS) - 1, icon))
        name = _trim_utf8(item.get("name") or "", MAX_PERK_NAME_BYTES)
        desc = _trim_utf8(item.get("desc") or "", MAX_PERK_DESC_BYTES)
        raw_aff = item.get("affixes")
        affixes = {}
        if isinstance(raw_aff, dict):
            for k, v in raw_aff.items():
                spec = PERK_AFFIX_BY_KEY.get(k)
                if not spec:
                    continue
                cv = _clean_typed_val(spec, v)
                if _is_non_default(spec, cv):
                    affixes[k] = cv
                    if len(affixes) >= MAX_AFFIXES_PER_PERK:
                        break
        if "wep_trigger" in affixes and not any(k in affixes for k in WEP_MOD_AFFIX_KEYS):
            affixes.pop("wep_trigger", None)
        if not affixes:
            continue
        if not name:
            name = f"自定义天赋 {len(out) + 1}"
        out.append({
            "icon": icon,
            "name": name,
            "desc": desc,
            "affixes": affixes,
        })
    return out


def clean_weapon_mods(raw) -> dict[str, dict]:
    """清洗平台武器改造字典 {wep_key: {mod_key: val}}。"""
    if not isinstance(raw, dict):
        return {}
    out = {}
    for wep_key, mods in raw.items():
        if len(out) >= MAX_WEAPON_MODS:
            break
        if wep_key not in WEAPON_BY_KEY or not isinstance(mods, dict):
            continue
        clean_m = {}
        for mk, mv in mods.items():
            if not weapon_supports_mod(wep_key, mk):
                continue
            spec = WEAPON_MOD_BY_KEY[mk]
            cv = _clean_typed_val(spec, mv)
            if _is_non_default(spec, cv):
                clean_m[mk] = cv
        if clean_m:
            out[wep_key] = clean_m
    return out


def _fmt_spec_val(spec: dict, val) -> str:
    typ = spec["type"]
    if typ == "bool":
        return "开" if val else "关"
    if typ == "enum":
        opt_map = {k: lab for k, lab in spec["opts"]}
        return opt_map.get(val, str(val))
    unit = spec.get("unit")
    if unit == "x":
        return f"×{float(val):g}"
    if unit == "pct":
        return f"+{int(val)}%"
    if unit == "pct_s":
        return f"{int(val)}%/秒"
    if unit == "delta":
        iv = int(val)
        return f"+{iv}" if iv > 0 else str(iv)
    return str(val)


def format_affix(key: str, val) -> str:
    spec = PERK_AFFIX_BY_KEY.get(key)
    if not spec:
        return f"{key}={val}"
    if spec["type"] == "bool":
        return spec["label"]
    return f"{spec['label']} {_fmt_spec_val(spec, val)}"


def format_weapon_mod(key: str, val) -> str:
    spec = WEAPON_MOD_BY_KEY.get(key)
    if not spec:
        return f"{key}={val}"
    if spec["type"] == "bool":
        return spec["label"]
    return f"{spec['label']} {_fmt_spec_val(spec, val)}"


def perk_auto_desc(perk: dict) -> str:
    """生成飞船出击界面与名片展示用的完整中文说明（玩家手写说明 + 自动词条摘要）。"""
    parts = [format_affix(k, v) for k, v in (perk.get("affixes") or {}).items()]
    tag_line = "、".join(parts)
    user_desc = (perk.get("desc") or "").strip()
    if user_desc and tag_line:
        return f"{user_desc}（{tag_line}）"
    return user_desc or tag_line


def _esc_token(s: str) -> str:
    """百分号转义：保证不含 ; = | ~ , \\r \\n，Lua 端可直接 %XX 还原 UTF-8。"""
    return quote(str(s or ""), safe="")


def _cmd_val(v) -> str:
    if isinstance(v, bool):
        return "1" if v else "0"
    if isinstance(v, float):
        return f"{v:g}"
    return str(v)


def custom_perks_command(perks) -> str:
    """编码为挂在 data-live.txt mods= 行的紧凑串（无分号/换行，不改 data_live.lua）。
    格式：slot_idx~icon_idx~esc_name~esc_desc~k:v,k:v|...
    """
    cleaned = clean_custom_perks(perks)
    if not cleaned:
        return ""
    rows = []
    for idx, pk in enumerate(cleaned, start=1):
        full_desc = _trim_utf8(perk_auto_desc(pk), 220)
        aff_str = ",".join(f"{k}:{_cmd_val(v)}" for k, v in sorted(pk["affixes"].items()))
        rows.append(
            f"{idx}~{pk['icon']}~{_esc_token(pk['name'])}~{_esc_token(full_desc)}~{aff_str}"
        )
    return "|".join(rows)


def weapon_mods_command(wmods) -> str:
    """编码为挂在 data-live.txt mods= 行的紧凑串：wep_key~k:v,k:v|..."""
    cleaned = clean_weapon_mods(wmods)
    if not cleaned:
        return ""
    rows = []
    for wep_key in sorted(cleaned.keys()):
        mods = cleaned[wep_key]
        mstr = ",".join(f"{k}:{_cmd_val(v)}" for k, v in sorted(mods.items()))
        if mstr:
            rows.append(f"{wep_key}~{mstr}")
    return "|".join(rows)


def export_workshop_spec() -> dict:
    """导出给 HellBox Hub /api/workshop/schema 使用的完整结构化定义。"""
    weapons_out = []
    for w in WEAPON_CATALOG:
        supported = [m["key"] for m in WEAPON_MOD_SPEC if weapon_supports_mod(w["key"], m["key"])]
        weapons_out.append({
            **w,
            "supported_mods": supported,
        })
    return {
        "max_custom_perks": MAX_CUSTOM_PERKS,
        "max_affixes_per_perk": MAX_AFFIXES_PER_PERK,
        "max_perk_name_bytes": MAX_PERK_NAME_BYTES,
        "max_perk_desc_bytes": MAX_PERK_DESC_BYTES,
        "icons": CUSTOM_PERK_ICONS,
        "affix_groups": [{"key": k, "label": lab, "color": col} for k, lab, col in PERK_AFFIX_GROUPS],
        "affixes": PERK_AFFIX_SPEC,
        "perk_presets": PERK_PRESETS,
        "weapon_groups": [{"key": k, "label": lab} for k, lab in WEAPON_GROUPS],
        "weapon_mods": WEAPON_MOD_SPEC,
        "weapons": weapons_out,
    }
