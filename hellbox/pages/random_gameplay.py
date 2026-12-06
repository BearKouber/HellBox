"""
随机玩法生成器 & 14 套一键整合创意模式（V1.20.0）：
- 支持开发者版与发行版一键「随机生成玩法」（按风格：轻松整活 / 高难硬核 / 肉鸽爽局 / 全维度大乱炖）
- 自动冲突规避、自动生成中文标题、自动导出超短码/纯数字码，支持不满意继续再摇
- 内置 14 套官方创意整合模式（鲨鱼小队、烫手山芋、总统快跑、感染撤离、军备竞赛、大逃杀缩圈、塔防地狱、赌狗潜兵、连体婴、自爆特快、吸血鬼之夜、巨物时代、亡命快递、灵魂乱换）
"""
import copy
import random

from pages import custom_modifiers as cm
from pages import mod_controls as mc
from pages import mod_registry as mr

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

# ---------------------------------------------------------------- 14 套官方整合创意模式（极短预设 ID 1..14）
OFFICIAL_MODES = [
    {
        "pid": 1,
        "name": "鲨鱼小队",
        "desc": "静止 2 秒开始掉血 + 允许走动搓招 + 击杀回血 + 移速强化，永动狂奔！",
        "color_idx": 0,
        "payload": {
            "player": {"common": {"character_info.move_speed_jog": 1.25, "character_info.move_speed_sprint_max": 1.25}},
            "mods": {"shark_sec": 2, "strat_move_input": True, "terrain_slow": 0.0},
            "rules": [
                {"event": "kill", "cond": "always", "cond_val": 0, "target": "self", "action": "heal_pct", "val": 12, "dur": 0, "chance": 100, "cd": 1},
            ],
        },
    },
    {
        "pid": 2,
        "name": "烫手山芋",
        "desc": "随机 1 人身背 25 秒定时炸弹，贴近队友自动传递，归零核爆后重抽！",
        "color_idx": 3,
        "payload": {
            "mods": {"hot_potato_sec": 25, "dive_bowling_on": True, "dive_dist_mult": 1.5},
            "rules": [
                {"event": "take_damage", "cond": "hp_below", "cond_val": 35, "target": "self", "action": "speed_buff", "val": 35, "dur": 4, "chance": 100, "cd": 8},
            ],
        },
    },
    {
        "pid": 3,
        "name": "总统快跑",
        "desc": "VIP 总统护卫模式 + 45 秒快速撤离 + 搬箱快递冲刺，死保 VIP 活到撤离！",
        "color_idx": 2,
        "payload": {
            "mods": {"vip_mode": True, "extract_time": 45, "carry_sprint": True, "garrison_mode": "approach", "garrison_count": 8, "garrison_style": "mixed"},
            "rules": [
                {"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "all_players", "action": "heal_pct", "val": 20, "dur": 0, "chance": 100, "cd": 5},
            ],
        },
    },
    {
        "pid": 4,
        "name": "感染撤离",
        "desc": "夜晚受击挂「感染」标签，定时身边刷伏击怪 + 毒爆尸潮；拾取样本当解药清除感染！",
        "color_idx": 4,
        "payload": {
            "mods": {"tod_mode": "night", "sample_reveal": True, "corpse_boom": "poison"},
            "rules": [
                {"event": "take_damage", "cond": "always", "cond_val": 0, "target": "self", "action": "set_tag", "val": 1, "dur": 60, "chance": 45, "cd": 8},
                {"event": "timer", "cond": "has_tag", "cond_val": 1, "target": "self", "action": "ambush_here", "val": 3, "dur": 0, "chance": 100, "cd": 25},
                {"event": "pickup_sample", "cond": "has_tag", "cond_val": 1, "target": "self", "action": "clear_tag", "val": 1, "dur": 0, "chance": 100, "cd": 0},
            ],
        },
    },
    {
        "pid": 5,
        "name": "军备竞赛",
        "desc": "换弹惊喜 + 击杀重甲强制随机换枪 + 击杀回满弹匣，全武器大阅兵！",
        "color_idx": 1,
        "payload": {
            "mods": {"reload_surprise": True, "hit_ammo_on": True, "hit_ammo_mode": "kill_refill", "hit_ammo_mag": 1.0},
            "rules": [
                {"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "self", "action": "random_weapon", "val": 1, "dur": 0, "chance": 100, "cd": 6},
                {"event": "timer", "cond": "always", "cond_val": 0, "target": "self", "action": "random_weapon", "val": 1, "dur": 0, "chance": 100, "cd": 35},
            ],
        },
    },
    {
        "pid": 6,
        "name": "大逃杀缩圈",
        "desc": "每 30 秒以撤离点为圆心安全圈缩小，圈外持续掉血；杀重甲爆装备 + 定时空投补给！",
        "color_idx": 5,
        "payload": {
            "mods": {"kill_loot_pct": 50, "drop_on": True, "drop_interval": 25, "drop_pool": "blue"},
            "rules": [
                {"event": "timer", "cond": "always", "cond_val": 0, "target": "all_players", "action": "shrink_zone", "val": 12, "dur": 0, "chance": 100, "cd": 30},
            ],
        },
    },
    {
        "pid": 7,
        "name": "塔防地狱",
        "desc": "150 秒死守撤离 + 任务点 16 只重甲驻军 + 样本黑市换补给 + 炮台智能防友伤！",
        "color_idx": 6,
        "payload": {
            "mods": {
                "extract_time": 150, "garrison_mode": "start", "garrison_count": 16, "garrison_style": "heavy",
                "sample_shop": True, "turret_mode": "safe", "enemy_dense": True,
            },
            "rules": [
                {"event": "pickup_sample", "cond": "always", "cond_val": 0, "target": "all_players", "action": "reduce_cd", "val": 15, "dur": 0, "chance": 100, "cd": 2},
            ],
        },
    },
    {
        "pid": 8,
        "name": "赌狗潜兵",
        "desc": "每次换弹触发随机抽奖池（增伤/加速/空投/核爆/混乱）+ 战备轮盘 + 呼叫散射！",
        "color_idx": 2,
        "payload": {
            "mods": {"strat_roulette_sec": 45, "strat_scatter": 10, "strat_scramble": True},
            "rules": [
                {"event": "reload", "cond": "always", "cond_val": 0, "target": "self", "action": "roll_pool", "val": 1, "dur": 0, "chance": 100, "cd": 4},
                {"event": "throw_strat", "cond": "always", "cond_val": 0, "target": "self", "action": "drop_strat", "val": 1, "dur": 0, "chance": 25, "cd": 8},
            ],
        },
    },
    {
        "pid": 9,
        "name": "连体婴",
        "desc": "全队血量链接均摊伤害 + 距队友 3~12m 甜蜜区间 + 治疗弹扫队友回血！",
        "color_idx": 4,
        "payload": {
            "mods": {"hp_link": "share", "social_dist_min": 3, "umbilical_max": 12, "heal_bullets": True},
        },
    },
    {
        "pid": 10,
        "name": "自爆特快",
        "desc": "解锁官方隐藏鱼跃爆炸(magplask) + 飞扑保龄球 + 爆炸半径×1.5 + 连锁殉爆！",
        "color_idx": 3,
        "payload": {
            "mods": {
                "dive_boom_on": True, "dive_boom_dmg": 600, "dive_boom_rad": 8.0, "dive_boom_cd": 1,
                "dive_bowling_on": True, "dive_dist_mult": 2.0, "exp_rad_mult": 1.5, "exp_chain": True,
            },
        },
    },
    {
        "pid": 11,
        "name": "吸血鬼之夜",
        "desc": "全程鬼城 + 怒火攻心(12秒不杀掉血) + 敌军受击闪现 + 击杀吸血回血！",
        "color_idx": 4,
        "payload": {
            "mods": {"tod_mode": "ghost_town", "cranked_sec": 12, "enemy_blink_pct": 20},
            "rules": [
                {"event": "kill", "cond": "always", "cond_val": 0, "target": "self", "action": "heal_pct", "val": 15, "dur": 0, "chance": 100, "cd": 1},
            ],
        },
    },
    {
        "pid": 12,
        "name": "巨物时代",
        "desc": "敌军体型×1.75 + 越打越大 + 重甲分裂 + Boss 入侵(联机需开多人) + 斩将子弹时间！",
        "color_idx": 5,
        "payload": {
            "mods": {"enemy_scale": 1.75, "enemy_grow_hit": True, "death_split": 3, "boss_on": True, "boss_kills": 100, "boss_min_diff": 1},
            "rules": [
                {"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "self", "action": "bullet_time", "val": 3, "dur": 3, "chance": 100, "cd": 8},
            ],
        },
    },
    {
        "pid": 13,
        "name": "亡命快递",
        "desc": "搬箱冲刺狂奔 + 巡逻翻倍 + 200m 追杀到底 + 15 秒极速撤离！",
        "color_idx": 6,
        "payload": {
            "mods": {"carry_sprint": True, "patrol_freq": 0.5, "despawn_dist": 200, "extract_time": 15},
            "rules": [
                {"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "all_players", "action": "refill_ammo", "val": 2, "dur": 0, "chance": 100, "cd": 4},
            ],
        },
    },
    {
        "pid": 14,
        "name": "灵魂乱换",
        "desc": "每 35 秒随机互换队友站位 + 搓招指令每局打乱 + 周期光能精神反转！",
        "color_idx": 0,
        "payload": {
            "mods": {"soul_swap_sec": 35, "strat_scramble": True, "confuse_mode": "periodic"},
        },
    },
    {
        "pid": 15,
        "name": "泰坦VIP与迷你护卫",
        "desc": "2.4× 五倍血巨人 VIP 自带鱼跃核爆 + 0.6× 迷你护卫高速贴身替伤 50%！",
        "color_idx": 2,
        "payload": {
            "mods": {
                "vip_mode": True, "vip_pick": "random", "vip_hp_mult": 5.0, "vip_scale": 2.4,
                "vip_speed_mult": 0.85, "vip_dive_boom": True, "vip_on_death": "penalize",
                "guard_scale": 0.6, "guard_dmg_mult": 1.35, "guard_speed_mult": 1.5,
                "guard_aura_range": 10, "guard_aura_effect": "bodyguard_share",
            },
            "bindings": [
                {"target": "vip", "effect": "thorns_pct", "val": 60},
                {"target": "guards", "effect": "cd_mult", "val": 0.75},
            ],
            "rules": [
                {"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "vip", "action": "heal_vip", "val": 25, "dur": 0, "chance": 100, "cd": 4},
            ],
        },
    },
    {
        "pid": 16,
        "name": "宝宝总统大逃亡",
        "desc": "0.5× 迷你零输出脆皮 VIP + 2.0× 巨人保镖团 + 王权拴绳光环，极限护送！",
        "color_idx": 4,
        "payload": {
            "mods": {
                "vip_mode": True, "vip_pick": "random", "vip_hp_mult": 0.5, "vip_scale": 0.5,
                "vip_speed_mult": 1.5, "vip_dmg_mult": 0.0, "vip_on_death": "wipe",
                "guard_scale": 2.0, "guard_hp_mult": 2.0, "guard_dmg_mult": 1.75,
                "guard_aura_range": 12, "guard_aura_effect": "leash_hurt", "extract_time": 45,
            },
            "rules": [
                {"event": "vip_damaged", "cond": "always", "cond_val": 0, "target": "vip", "action": "gravity_push", "val": 220, "dur": 0, "chance": 100, "cd": 6},
            ],
        },
    },
    {
        "pid": 17,
        "name": "膨胀山芋狂欢",
        "desc": "持山芋者倒计时越短体型越大越快，贴近或开枪甩锅给队友，归零核爆！",
        "color_idx": 3,
        "payload": {
            "mods": {"hot_potato_sec": 25, "potato_grow": True, "potato_pass_mode": "melee_or_touch", "ff_mult": 0.25},
            "bindings": [
                {"target": "potato", "effect": "dive_boom", "val": 500},
            ],
        },
    },
    {
        "pid": 18,
        "name": "绝地大魔王",
        "desc": "1 人变身 2.2× 六倍血吸血反伤大魔王，硬刚 Boss 连战（单人直玩，联机需开多人）！",
        "color_idx": 5,
        "payload": {
            "mods": {
                "juggernaut_mode": True, "jugg_scale": 2.2, "jugg_hp_mult": 6.0, "jugg_vampire_pct": 20,
                "boss_on": True, "boss_kills": 80, "boss_min_diff": 1, "boss_max": 2,
            },
            "bindings": [
                {"target": "juggernaut", "effect": "thorns_pct", "val": 100},
                {"target": "juggernaut", "effect": "cd_mult", "val": 0.5},
            ],
        },
    },
    {
        "pid": 19,
        "name": "雪球进化肉鸽",
        "desc": "全员越杀越大 + 击杀吸血 + 残血狂暴 + 杀重甲爆装 + 斩将子弹时间！",
        "color_idx": 1,
        "payload": {
            "mods": {"kill_loot_pct": 50, "sample_shop": True, "sample_reveal": True},
            "bindings": [
                {"target": "all_players", "effect": "grow_on_kill", "val": 5},
                {"target": "all_players", "effect": "vampire_pct", "val": 12},
                {"target": "low_hp_player", "effect": "berserk_low_hp", "val": 150},
            ],
            "rules": [
                {"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "self", "action": "bullet_time", "val": 3, "dur": 3, "chance": 100, "cd": 8},
            ],
        },
    },
    {
        "pid": 20,
        "name": "王权交替死斗",
        "desc": "VIP 阵亡由最近护卫继位王权 + 6 命共享池 + 一击必杀 + 任务点伏击！",
        "color_idx": 6,
        "payload": {
            "mods": {
                "vip_mode": True, "vip_pick": "kill_leader", "vip_hp_mult": 2.0, "vip_scale": 1.6,
                "vip_on_death": "transfer", "guard_aura_range": 10, "guard_aura_effect": "dmg_boost",
                "lives_pool_on": True, "lives_pool": 6, "no_downed": True,
                "garrison_mode": "approach", "garrison_count": 8, "garrison_style": "mixed",
            },
        },
    },
]

OFFICIAL_BY_PID = {m["pid"]: m for m in OFFICIAL_MODES}

# ---------------------------------------------------------------- 随机玩法生成器
RANDOM_STYLES = [
    ("chaos", "全维度大乱炖（什么都可能摇到）"),
    ("fun", "开黑整活（欢乐派对 / 趣味畸变）"),
    ("hardcore", "高难受苦（地狱压迫 / 硬核生存）"),
    ("roguelike", "肉鸽爽局（滚雪球 / 爆装 / 子弹时间）"),
]

# 按风格精选可随机抽取的原子玩法模块（每条是一个 (label, mods_patch, rules_list, conflict_group)）
_ATOMS_FUN = [
    ("鱼跃爆炸", {"dive_boom_on": True, "dive_boom_dmg": 450, "dive_boom_rad": 6.0, "dive_boom_cd": 2}, [], "dive"),
    ("鱼跃保龄球", {"dive_bowling_on": True, "dive_dist_mult": 2.0}, [], "dive2"),
    ("万物霰弹", {"shotgun_on": True, "shotgun_pellets": 5, "shotgun_dmg": 0.4}, [], "gun"),
    ("连锁殉爆", {"exp_rad_mult": 1.5, "exp_chain": True}, [], "exp"),
    ("治疗弹", {"heal_bullets": True}, [], "ff"),
    ("迷你小人国", {"p_scale_on": True, "p_scale": 0.6, "enemy_scale": 1.35}, [], "scale"),
    ("灵魂乱换", {"soul_swap_sec": 45}, [], "squad"),
    ("烫手山芋", {"hot_potato_sec": 30}, [], "squad"),
    ("开局送机甲", {"starter_veh": "walker", "veh_speed_mult": 1.35}, [], "veh"),
    ("走动搓招", {"strat_move_input": True}, [], "strat_in"),
    ("空投核爆", {"hellpod_boom": True, "drop_on": True, "drop_interval": 20, "drop_pool": "mixed"}, [], "drop"),
    ("广角上帝视野", {"cam_dist": 25}, [], "cam"),
    ("昼夜循环", {"tod_mode": "cycle", "tod_cycle_sec": 90}, [], "tod"),
    ("倒地核爆", {}, [{"event": "downed", "cond": "always", "cond_val": 0, "target": "self", "action": "drop_strat", "val": 2, "dur": 0, "chance": 100, "cd": 15}], "r_down"),
    ("换弹抽奖", {}, [{"event": "reload", "cond": "always", "cond_val": 0, "target": "self", "action": "roll_pool", "val": 1, "dur": 0, "chance": 100, "cd": 4}], "r_reload"),
    ("巨人VIP+迷你护卫", {"vip_mode": True, "vip_hp_mult": 5.0, "vip_scale": 2.2, "guard_scale": 0.6, "guard_aura_range": 10, "guard_aura_effect": "bodyguard_share"}, [], "vip"),
    ("膨胀山芋", {"hot_potato_sec": 25, "potato_grow": True, "potato_pass_mode": "melee_or_touch"}, [], "squad"),
    ("玩家大魔王", {"juggernaut_mode": True, "jugg_scale": 2.2, "jugg_hp_mult": 6.0, "jugg_vampire_pct": 15}, [], "jugg"),
]

_ATOMS_HARDCORE = [
    ("任务点重甲驻军", {"garrison_mode": "approach", "garrison_count": 12, "garrison_style": "heavy"}, [], "gar"),
    ("Boss 提前入侵", {"boss_on": True, "boss_kills": 100, "boss_min_diff": 1, "boss_max": 2}, [], "boss"),
    ("怒火攻心", {"cranked_sec": 15}, [], "surv"),
    ("鲨鱼永动", {"shark_sec": 2, "strat_move_input": True}, [], "surv"),
    ("地板岩浆", {"floor_lava_sec": 30}, [], "lava"),
    ("延迟尸爆", {"corpse_boom": "heavy"}, [], "death"),
    ("死亡分裂", {"death_split": 3}, [], "split"),
    ("受击闪现怪潮", {"enemy_blink_pct": 35}, [], "blink"),
    ("搓招打乱", {"strat_scramble": True, "strat_mistake": "hurt"}, [], "strat_in"),
    ("禁战备光环", {"jammer_aura": "both"}, [], "jam"),
    ("暴风雪停电", {"weather": "blizzard", "blackout_interval": 45}, [], "tod"),
    ("血量链接", {"hp_link": "share"}, [], "squad"),
    ("150秒死守撤离", {"extract_time": 150, "despawn_dist": 120}, [], "pace"),
    ("换弹丢余弹", {"reload_waste_mag": True, "strat_scatter": 10}, [], "hud"),
    ("样本伏击", {}, [{"event": "pickup_sample", "cond": "always", "cond_val": 0, "target": "self", "action": "ambush_here", "val": 5, "dur": 0, "chance": 100, "cd": 6}], "r_samp"),
    ("更好的怪物平衡", {"better_enemy_balance": True}, [], "better_enemy_balance"),
]

_ATOMS_ROGUELIKE = [
    ("斩将子弹时间", {}, [{"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "self", "action": "bullet_time", "val": 3, "dur": 3, "chance": 100, "cd": 8}], "r_bt"),
    ("斩将减CD", {}, [{"event": "kill_heavy", "cond": "always", "cond_val": 0, "target": "all_players", "action": "reduce_cd", "val": 8, "dur": 0, "chance": 100, "cd": 2}], "r_cd"),
    ("嗜血狂战", {}, [{"event": "kill", "cond": "always", "cond_val": 0, "target": "self", "action": "heal_pct", "val": 12, "dur": 0, "chance": 100, "cd": 1}], "r_heal"),
    ("样本叠伤", {"sample_shop": True, "sample_reveal": True}, [{"event": "pickup_sample", "cond": "always", "cond_val": 0, "target": "self", "action": "dmg_buff", "val": 8, "dur": 0, "chance": 100, "cd": 0}], "r_samp"),
    ("杀敌爆装", {"kill_loot_pct": 50, "garrison_mode": "approach", "garrison_count": 12, "garrison_style": "mixed"}, [], "gar"),
    ("渐进加速", {"time_scale": 1.1, "time_mode": "ramp"}, [], "time"),
    ("末发超伤", {"last_round_mult": 5.0, "hit_ammo_on": True, "hit_ammo_mode": "kill_refill", "hit_ammo_mag": 1.0}, [], "gun"),
    ("越打越大", {"enemy_grow_hit": True, "boss_on": True, "boss_kills": 120, "boss_min_diff": 1}, [], "boss"),
    ("激光无限", {"laser_no_heat": True, "jump_inf": True}, [], "act"),
    ("开局送机甲", {"starter_veh": "obsidian", "veh_regen": True}, [], "veh"),
    ("免费护卫犬", {"free_drone": "guard_dog", "terrain_slow": 0.0}, [], "drone"),
    ("45秒快撤", {"extract_time": 45, "obj_hold_speed": 1.5}, [], "pace"),
    ("击杀王VIP光环", {"vip_mode": True, "vip_pick": "kill_leader", "vip_hp_mult": 3.0, "vip_scale": 1.6, "guard_aura_range": 12, "guard_aura_effect": "dmg_boost"}, [], "vip"),
    ("更好的战备平衡", {"better_gear_balance": True}, [], "better_balance"),
]

_TITLE_PREFIX = {
    "fun": ["欢乐", "整活", "奇葩", "派对", "鬼畜"],
    "hardcore": ["炼狱", "绝望", "硬核", "血战", "死斗"],
    "roguelike": ["肉鸽", "爽刷", "狂飙", "神装", "进化"],
    "chaos": ["混沌", "狂想", "异变", "乱炖", "天命"],
}


def _control_preset_atoms(style):
    """按风格从 K01～K29 全部预设构建候选原子（自带 diff / chaos / perf / mutex / buckets）。"""
    from pages import mod_controls as mc
    out = []
    for ctl in mc.CONTROLS:
        cid = ctl["id"]
        ctl_mutex = list(ctl.get("mutex") or ())
        ctl_buckets = list(ctl.get("buckets") or ())
        for pr in ctl.get("presets") or ():
            d = float(pr.get("diff", 0.0))
            ch = float(pr.get("chaos", 0.0))
            pf = int(pr.get("perf", 0))
            if style == "fun" and not (ch >= 1.0 and d <= 1.5):
                continue
            if style == "hardcore" and not (d >= 1.0):
                continue
            if style == "roguelike" and not (d <= 0.5 and ch >= 0.5):
                continue
            mutex = list(dict.fromkeys(ctl_mutex + list(pr.get("mutex") or ())))
            buckets = list(dict.fromkeys(ctl_buckets + list(pr.get("buckets") or ())))
            out.append({
                "label": pr["name"],
                "mods": dict(pr.get("values") or {}),
                "rules": [],
                "group": f"ctl_{cid}",
                "mutex": mutex,
                "buckets": buckets,
                "perf": pf,
                "diff": d,
                "chaos": ch,
            })
    return out


def _wrap_legacy_atoms(raw_atoms):
    out = []
    for label, mpatch, rlist, grp in raw_atoms:
        perf = 1 if (mpatch.get("death_split") or mpatch.get("corpse_boom") or mpatch.get("garrison_count", 0) >= 12) else 0
        out.append({
            "label": label,
            "mods": dict(mpatch or {}),
            "rules": list(rlist or ()),
            "group": grp,
            "mutex": [],
            "buckets": [],
            "perf": perf,
            "diff": 0.0,
            "chaos": 1.0,
        })
    return out


def _has_random_conflict(mods):
    m = mr.clean_mods(mods)
    if mc.controls_conflicts(m):
        return True
    if any(lvl == "error" for lvl, _ in mr.detect_conflicts_typed(m)):
        return True
    if m.get("k08_bipod_on") and (m.get("k04_never_stop_on") or int(m.get("shark_sec", 0)) > 0):
        return True
    if m.get("k09_overheat_on") and m.get("laser_no_heat"):
        return True
    if m.get("k24_medic_on") and m.get("heal_bullets"):
        return True
    if m.get("k23_self_revive_mode") == "ban" and m.get("auto_revive_downed"):
        return True
    if int(m.get("k24_ff_push", 0)) > 0 and (m.get("heal_bullets") or float(m.get("ff_mult", 1.0)) <= 1e-6):
        return True
    if int(m.get("k22_death_limit", -1)) == 0 and (int(m.get("k17_grow_hp", 0)) > 0 or int(m.get("k17_grow_scale", 0)) > 0):
        return True
    if m.get("k19_patrol_mode") == "off" and (float(m.get("k19_alarm_delay", 0.0)) > 1e-6 or abs(float(m.get("k19_detect", 1.0)) - 1.0) > 1e-6 or m.get("k19_ignore_prone_on")):
        return True
    if m.get("lives_pool_on") and (int(m.get("k28_solo_start", 1)) > 1 or int(m.get("k28_solo_cap", 2)) > 2):
        return True
    if int(m.get("k13_blind_pct", 0)) > 0 and int(m.get("strat_roulette_sec", 0)) > 0:
        return True
    if int(m.get("k24_lone_r", 0)) > 0 and int(m.get("umbilical_max", 0)) > 0 and int(m["k24_lone_r"]) >= int(m["umbilical_max"]):
        return True
    return False


def generate_random_gameplay(style="chaos", count=None, seed=None, allow_boss=True, max_perf=3):
    """
    一键摇出一套可直接游玩的随机自定义修正参数：
    - 融合经典原子 + K01～K29 控件预设 + 「更好的战备平衡」
    - 严格遵守同控件唯一、mutex 互斥槽唯一、红线桶（buckets）≤ 1、性能分 perf ≤ max_perf、零冲突
    返回 (meta, payload, picked_labels)。
    """
    rng = random.Random(seed)
    if style == "fun":
        pool = _wrap_legacy_atoms(_ATOMS_FUN) + _control_preset_atoms("fun")
    elif style == "hardcore":
        pool = _wrap_legacy_atoms(_ATOMS_HARDCORE) + _control_preset_atoms("hardcore")
    elif style == "roguelike":
        pool = _wrap_legacy_atoms(_ATOMS_ROGUELIKE) + _control_preset_atoms("roguelike")
    else:
        pool = _wrap_legacy_atoms(_ATOMS_FUN + _ATOMS_HARDCORE + _ATOMS_ROGUELIKE) + _control_preset_atoms("chaos")

    rng.shuffle(pool)
    target_n = count or rng.randint(4, 6)
    picked = []
    used_groups = set()
    used_mutex = set()
    used_buckets = set()
    perf_sum = 0
    mods_acc = {}
    rules_acc = []

    for atom in pool:
        label = atom["label"]
        mpatch = atom["mods"]
        rlist = atom["rules"]
        grp = atom["group"]
        if grp in used_groups:
            continue
        if any(s in used_mutex for s in atom["mutex"]):
            continue
        if any(b in used_buckets for b in atom["buckets"]):
            continue
        if perf_sum + atom["perf"] > max_perf:
            continue
        if not allow_boss and (mpatch.get("boss_on") or mpatch.get("garrison_style") == "boss"):
            continue
        # 避免跨组抽取仅重复写入相同键值的原子或覆写已写键值
        if mpatch and not rlist and any(k in mods_acc for k in mpatch):
            continue
        # 避免与已有项产生严重冲突、互斥槽、红线桶或语义矛盾
        cand_mods = dict(mods_acc)
        cand_mods.update(mpatch)
        if _has_random_conflict(cand_mods):
            continue
        used_groups.add(grp)
        used_mutex.update(atom["mutex"])
        used_buckets.update(atom["buckets"])
        perf_sum += atom["perf"]
        picked.append(label)
        mods_acc.update(mpatch)
        for r in rlist:
            if len(rules_acc) < cm.MAX_RULES:
                rules_acc.append(copy.deepcopy(r))
        if len(picked) >= target_n:
            break

    payload = {}
    if mods_acc:
        payload["mods"] = mr.mods_diff(mods_acc)
    if rules_acc:
        payload["rules"] = rules_acc
    payload = cm.normalize_payload(payload)

    prefix = tr(rng.choice(_TITLE_PREFIX.get(style, _TITLE_PREFIX["chaos"])))
    picked_t = [tr(x) for x in picked]
    core_name = " × ".join(picked_t[:2]) if len(picked_t) >= 2 else (picked_t[0] if picked_t else tr("随机"))
    name = f"{prefix} · {core_name}"[:24]
    desc = T("随机词条：{0}", tr("、").join(picked_t))
    meta = {"name": name, "desc": desc[:64], "color_idx": rng.randrange(len(cm.CARD_COLORS))}
    return meta, payload, picked
