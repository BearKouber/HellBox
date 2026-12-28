"""
HellBox V1.20.0 永久参数 ID 注册表 & 特性卡片库（mod_registry.py）：
- 为每一项自定义玩法参数分配「永久数字 ID（永不复用）」，保证未来扩充到 200+ 项时旧分享码永久兼容
- 采用「10 大主分类 + 特性开关卡片（三层折叠）+ 拼音/中英文模糊搜索 + 冲突检测 + 联机徽章」架构
- 涵盖：潜兵身体、动作畸变、武器弹道、战备呼叫、载具炮台、敌军生态、出怪与任务、队友羁绊、世界与生存、信息与感官
"""

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

# ---------------------------------------------------------------- 10 大主分类（+ 独立 ECA 工坊 = 11 项左侧导航）
# 每项：(key, label_zh, color_hex, has_classic_editor, desc_zh)
CATEGORIES = [
    ("player", "潜兵身体", "#8fd3c1", True, "血量/移速/护甲/无敌 + 体型缩放（可选作用目标）"),
    ("action", "动作畸变", "#80cbc4", False, "步法与冲刺/鱼跃与跳包/近战格斗/搬箱冲刺"),
    ("weapon", "武器与弹道", "#a9bccf", True, "弹头魔改/射击手感/条件增伤/弹匣换枪/手雷 + 全武器细改/万物霰弹/爆炸畸变"),
    ("strat", "战备呼叫", "#7fa8e0", True, "节奏冷却/次数槽位/搓招/信标/空投轰炸/增援仓/战备平衡 + 战备细改"),
    ("vehicle", "载具与炮台", "#b5ada0", False, "爆车保命/车体护盾/冲撞踩踏/开局载具/炮台寿命/特斯拉/无人机/雷区"),
    ("enemy", "敌军生态", "#c3a6e0", True, "攻防免控/回血速攻/附魔枪法/成长光环/冠军词缀/招牌兵种 + 怪物细改"),
    ("spawn", "出怪与任务", "#e3b38c", True, "出怪表 + 巡逻警报/兵种池/上限/驻军/任务机关/撤离/判负 + Boss入侵"),
    ("squad", "队友与角色", "#f48fb1", False, "倒地救援/队友羁绊/友伤物理 + VIP总统/护卫/灵魂乱换/山芋/大魔王"),
    ("world", "世界与生存", "#64b5f6", False, "行星天灾/重力/时间昼夜气候/补给箱/样本经济增援 + 生存限制/地形火毒"),
    ("sense", "信息与感官", "#90a4ae", False, "镜头俯角醉酒/震屏/眨眼低血/精神反转/停电/故障雷达/赏金目标"),
    ("bindings", "自由合体矩阵", "#f48fb1", False, "万物自由组合：[目标(VIP/护卫/大魔王/山芋/残血/重甲…)] × [词条(体型/血量/移速/吸血/反伤/越杀越大…)]"),
    ("rules", "ECA 脚本工坊", "#ffb74d", False, "ECA v3：14 事件 × 9 条件 × 9 目标 × 27 动作 + 20 套官方整合创意模式"),
]

CAT_NAME = {c[0]: c[1] for c in CATEGORIES}
CAT_COLOR = {c[0]: c[2] for c in CATEGORIES}
CAT_DESC = {c[0]: c[4] for c in CATEGORIES}

# ---------------------------------------------------------------- 永久参数 ID 特性卡片注册表
# 约定：每个参数 pid 永久唯一，绝不复用！
# pid 区间规划：
#   100-149: 潜兵身体 (player)
#   150-199: 动作畸变 (action)
#   200-299: 武器与弹道 (weapon)
#   300-349: 战备呼叫 (strat)
#   350-399: 载具与炮台 (vehicle)
#   400-499: 敌军生态 (enemy)
#   500-599: 出怪与任务 (spawn)
#   600-699: 队友羁绊 (squad)
#   700-799: 世界与生存 (world)
#   800-899: 信息与感官 (sense)
#
# 参数定义：(pid, key, typ, default, label_zh, values_or_opts, help_zh, expert=False)
#   typ: "bool" | "int" | "f100" | "enum"

FEATURE_CARDS = [
    # ==================== 1. 潜兵身体 ====================
    {
        "id": "player_scale",
        "master": "p_scale_on",
        "cat": "player",
        "sub": "体型与物理",
        "title": "潜兵体型缩放（迷你 / 巨人 · 可指定作用目标）",
        "desc": "改变潜兵 3D 模型大小，可直接指定只让「全体 / VIP / 护卫 / 房主 / 大魔王 / 持山芋者」变大或变小！",
        "scope": "self",
        "tags": "tixing suofang mini juren vip scale 体型 迷你 巨人 变大 变小",
        "params": [
            (100, "p_scale_on", "bool", False, "开启潜兵缩放", None, "开启后按设定倍率与作用目标缩放潜兵体型。"),
            (101, "p_scale", "f100", 1.0, "潜兵体型倍率", [0.4, 0.6, 0.8, 1.0, 1.4, 1.8, 2.2, 2.5], "0.4× 迷你小人 ~ 2.5× 泰坦巨人。"),
            (106, "p_scale_target", "enum", "all_players", "缩放作用目标",
             [("all_players", "全体潜兵"), ("vip", "仅 VIP 对象"), ("guards", "仅非 VIP 护卫"),
              ("host", "仅房主"), ("juggernaut", "仅玩家大魔王"), ("potato", "仅持山芋者")],
             "自由决定谁变大/变小！例如选「仅 VIP 对象」即可直接和 VIP 模式合体。"),
        ],
    },
    # 原 shared_lives (102..105) 已拆分并入控件 K28 (102..103) 与 K23 (104..105)

    # ==================== 2. 动作畸变 ====================
    {
        "id": "carry_sprint",
        "cat": "action",
        "sub": "搬运冲刺",
        "title": "快递冲刺（搬箱不减速）",
        "desc": "搬运黑匣子或炮弹时解除减速，允许直接冲刺。",
        "scope": "self",
        "tags": "banxiang kuaidi carry sprint 搬箱 快递 冲刺",
        "params": [
            (158, "carry_sprint", "bool", False, "快递冲刺（搬箱不减速）", None, "搬运黑匣子/哑弹时解除减速并允许高速奔跑。"),
        ],
    },

    # ==================== 3. 武器与弹道 ====================
    {
        "id": "all_shotgun",
        "master": "shotgun_on",
        "cat": "weapon",
        "sub": "弹道畸变",
        "title": "万物皆霰弹",
        "desc": "把所有实弹武器改造成多弹丸霰弹喷子，满屏弹幕！",
        "scope": "self",
        "tags": "xiandan danwan shotgun pellets 霰弹 弹丸 多重射击",
        "params": [
            (200, "shotgun_on", "bool", False, "开启万物皆霰弹", None, "所有直射武器单发拆分为多颗弹丸喷射。"),
            (201, "shotgun_pellets", "int", 5, "每发弹丸数", [3, 5, 8, 12], "每次开火同时射出的弹丸数量。"),
            (202, "shotgun_dmg", "f100", 0.35, "单弹丸伤害倍率", [0.2, 0.35, 0.5, 0.75, 1.0], "控制每颗弹丸伤害（1.0 = 恐怖全伤散射）。"),
        ],
    },
    {
        "id": "explosion_chaos",
        "cat": "weapon",
        "sub": "爆炸畸变",
        "title": "全局爆炸畸变 & 连锁殉爆",
        "desc": "放大所有手雷/火箭/空袭爆炸半径，且被炸死的敌人原地二次殉爆！",
        "scope": "self",
        "tags": "baozha xunbao explosion chain 爆炸 半径 连锁 殉爆",
        "params": [
            (203, "exp_rad_mult", "f100", 1.0, "全局爆炸半径倍率", [0.5, 1.0, 1.5, 2.0, 3.0], "缩放 ExplosionManager 全局爆炸范围。"),
            (204, "exp_dmg_mult", "f100", 1.0, "全局爆炸伤害倍率", [0.5, 1.0, 1.5, 2.0, 3.0], "缩放所有爆炸的威力。"),
            (205, "exp_chain", "bool", False, "开启连锁殉爆", None, "被爆炸杀死的敌人会立刻在原地再触发一次爆炸（带上限防卡死）。"),
        ],
    },

    # ==================== 4. 战备呼叫 ====================
    # 原 strat_input_chaos (300..302) 与 strat_drop_chaos (303..311) 已并入控件 K12 / K13
    {
        "id": "better_gear_balance",
        "master": "better_gear_balance",
        "cat": "strat",
        "sub": "战备与天赋平衡重做",
        "title": "更好的战备平衡",
        "desc": "重做武器、背包、载具、炮台、战备与天赋数值机制，新增 6 项专属天赋（不含更自由的战备选择）。",
        "scope": "self",
        "tags": "zhanbei pingheng better gear perks 战备 平衡 重做 天赋 阵地核心 装填大师 静默协议",
        "params": [
            (1900, "better_gear_balance", "bool", False, "开启更好的战备平衡", None, "开启武器、背包、载具、炮台、战备与天赋平衡重做（含 6 项新天赋与 4 项原版天赋增强）；可与更自由的战备选择及 K01～K29 叠加。"),
        ],
    },

    # ==================== 5. 载具与炮台 ====================
    # 原 vehicle_starter (350..353) 与 turret_drone_mine (354..356) 已并入控件 K14 / K15

    # ==================== 6. 敌军生态 ====================
    # 原 enemy_mutations (400..403) 与 enemy_death_chaos (404..407) 已并入控件 K17
    {
        "id": "better_enemy_balance",
        "master": "better_enemy_balance",
        "cat": "enemy",
        "sub": "敌军与高难全兵种重做",
        "title": "更好的怪物平衡",
        "desc": "带盾军团 15m 低平快雷、光能加血 +25%（原版移速与原版同屏上限），N12～N15 协同巡逻（3%～5% 小概率出重甲/精英，其余随机普通怪），并重做 N12～N15 警报与报复波次。",
        "scope": "self",
        "tags": "guaiwu dijun pingheng better enemy patrol wave 怪物 敌军 平衡 巡逻 警报 报复 指挥官 巨型者 幻光大师 重甲",
        "params": [
            (1901, "better_enemy_balance", "bool", False, "开启更好的怪物平衡", None, "保留原版敌军移速与原版同屏上限（全局 16、巡逻 虫9/生化8/光能6、警报 12）；生化带盾军团士兵 15m 低平快雷、光能全员本体血量 +25%；N12～N15 普通关卡三族巡逻队替换为原版体量协同编组（虫/生化 2~4 只、光能 2~3 只，1~2 警报员 + 95%～97% 随机普通怪，仅 3%～5% 小概率互斥出 1 只重甲/高危精英如触手怪、盾哥、大轮椅且单人限 1 / 多人限 2，警报期主动让路）；同步重做 N12～N15 正常关卡警报与报复打击波次（单波 ≤ 8 只，N1～N11 保持原版）。"),
        ],
    },

    # ==================== 7. 出怪与任务 ====================
    # 原 obj_garrison (500..503) 与 mission_pacing (513..519) 已并入控件 K19 / K20 / K21
    {
        "id": "boss_invasion_pro",
        "master": "boss_on",
        "cat": "spawn",
        "sub": "Boss 入侵 & 连战",
        "title": "Boss 入侵 & Boss Rush 车轮战",
        "desc": "自定义 Boss 击杀/定时触发、跨阵营、同场多只、甚至关闭小怪纯打 Boss 连战！（单人可直接玩，联机需开启多人拓展）",
        "scope": "multi",
        "tags": "boss ruqin rush 虫王 攻城机甲 大眼 车轮战",
        "params": [
            (504, "boss_on", "bool", False, "开启 Boss 入侵", None, "满足条件时在普通图动态召唤阵营 Boss。"),
            (505, "boss_trigger", "enum", "kills", "触发方式", [("kills", "按击杀数"), ("timer", "按时间间隔")], "击杀计数或定时刷新。"),
            (506, "boss_kills", "int", 200, "击杀阈值", [25, 50, 75, 100, 150, 200, 300, 500], "每杀 N 只刷 1 只 Boss。"),
            (507, "boss_interval", "int", 180, "时间间隔（秒）", [45, 60, 90, 120, 180, 300], "定时模式下的刷新周期。", True),
            (508, "boss_min_diff", "int", 12, "最低难度", [1, 3, 6, 9, 12, 15], "最低触发难度（1 = 全难度可刷）。"),
            (509, "boss_race", "enum", "match", "Boss 类型",
             [("match", "默认（随地图 / 三族混编自动轮换）"),
              ("planet_only", "仅当前地图阵营（不受三族混编影响）"),
              ("all_mix", "三族 Boss 混出（轮换/三王同屏）"),
              ("random", "随机三族 Boss（整局固定 1 种）"),
              ("bugs", "虫王"), ("cyborgs", "攻城机甲"), ("illuminates", "大眼")],
             "默认随地图阵营（开启三族怪物混编时自动按混编阵营轮换 Boss，配同场上限 2~3 可三王同屏）；也可选「仅当前地图阵营」或单独强制「三族 Boss 混出」。"),
            (510, "boss_max", "int", 1, "同场上限", [1, 2, 3], "同时存活的 Boss 上限。", True),
            (511, "boss_hp", "f100", 1.0, "Boss 血量倍率", [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0], "独立缩放 Boss 血量。", True),
            (512, "boss_rush", "bool", False, "Boss Rush 模式（杀完立刻刷下一只）", None, "击杀一只 Boss 后自动补给并立即召唤下一只！", True),
        ],
    },
    {
        "id": "multi_race_mix",
        "master": "mix_race_on",
        "cat": "spawn",
        "sub": "三族混编",
        "title": "三族怪物混编（跨阵营联合入侵）",
        "desc": "自由定制虫族、生化人、光能者同图混编：可细分开启巡逻/警报/报复关、挑选外族组合、调节外族比例，并支持按波或同波大乱斗！（单人可直接玩，联机需开启多人拓展）",
        "scope": "multi",
        "tags": "sanzu hunbian kuazhenying chongzu shenghua guangneng multirace mix bugs cyborgs illuminates 三族 混编 跨阵营 联合入侵 大乱斗",
        "params": [
            (520, "mix_race_on", "bool", False, "开启三族怪物混编", None, "加载额外阵营资源包，让虫族、生化人、光能者在同一张地图联合作战！（单人可直接玩，联机需开启多人拓展防野人缺包）"),
            (521, "mix_races", "enum", "all", "加入混编的阵营",
             [("all", "三族全混（虫+生化+光能）"),
              ("bugs", "仅额外加入虫族"),
              ("cyborgs", "仅额外加入生化人"),
              ("illuminates", "仅额外加入光能者"),
              ("bugs_cyborgs", "虫族 + 生化人"),
              ("bugs_illuminates", "虫族 + 光能者"),
              ("cyborgs_illuminates", "生化人 + 光能者")],
             "自由选择要加入战场的跨阵营敌军；当前星球的原生阵营默认保留（除非下方选择「全外族入侵」）。"),
            (522, "mix_patrol_on", "bool", True, "巡逻队混编", None, "普通任务图的地图巡逻队也会按设定比例刷出外族侦察与巡逻小队。"),
            (523, "mix_alarm_on", "bool", True, "警报增援混编", None, "触发警报与撤离增援时，从混编阵营池中抽取对应难度的增援波次。"),
            (524, "mix_genocide_on", "bool", True, "报复关波次混编", None, "报复关（歼灭战）每波按已选各阵营各自的原版难度波次逻辑并行出兵（三族同开即三倍波次兵力，并按阵营数同步倍增总击杀目标与同屏上限）。"),
            (525, "mix_ratio", "enum", "equal", "本族与外族比例",
             [("equal", "各阵营均等"),
              ("home_heavy", "本族为主（约 60% 本族）"),
              ("foreign_heavy", "外族为主（约 75% 外族）"),
              ("foreign_only", "全外族入侵（100% 外族）")],
             "调节当前星球原生阵营与外族阵营的刷新权重比例。"),
            (526, "mix_wave_style", "enum", "per_wave", "警报同波混编方式",
             [("per_wave", "按波混编（每波一个阵营）"),
              ("in_wave", "波内大乱斗（单波多族同降）")],
             "按波混编保持原版各族波次编组手感；波内大乱斗把单波拆混成虫族/生化/光能同时降临！"),
        ],
    },

    # ==================== 8. 队友羁绊 ====================
    # 原 squad_bond (600..602) 与 squad_party_chaos 友伤项 (606..607) 已并入控件 K24
    {
        "id": "vip_system",
        "master": "vip_mode",
        "cat": "squad",
        "sub": "VIP 总统自由定制（支持与变大/变小/血量/核爆合体）",
        "title": "VIP 模式深度定制（选人 / 血量 / 体型 / 移速 / 阵亡后果）",
        "desc": "全维度自由捏造 VIP：可造 2.5× 五倍血泰坦 VIP，也可造 0.5× 脆皮迷你总统，支持王权交接、自回血与鱼跃核爆！",
        "scope": "self",
        "tags": "vip zongtong xueliang tixing juren mini 总统 护卫 血量 体型 变大 王权",
        "params": [
            (605, "vip_mode", "bool", False, "开启 VIP 总统模式", None, "开启后按规则选出 1 名 VIP，并应用下方全部 VIP 与护卫词条。"),
            (610, "vip_pick", "enum", "random", "VIP 选人方式",
             [("random", "每局随机 1 人"), ("host", "固定房主 (P1)"), ("rotate", "每 90 秒轮换"),
              ("kill_leader", "击杀王当 VIP"), ("p2", "指定 2 号位"), ("p3", "指定 3 号位"), ("p4", "指定 4 号位")],
             "决定由谁担任 VIP 角色。"),
            (611, "vip_hp_mult", "f100", 3.0, "VIP 血量倍率", [0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 5.0, 8.0, 10.0], "0.25× 纸糊总统 ~ 10× 移动要塞！"),
            (612, "vip_scale", "f100", 1.0, "VIP 专属体型倍率", [0.4, 0.6, 0.8, 1.0, 1.4, 1.8, 2.2, 2.5], "直接与体型缩放合体：让 VIP 变身巨人或迷你小人！"),
            (613, "vip_speed_mult", "f100", 0.85, "VIP 移速倍率", [0.6, 0.85, 1.0, 1.25, 1.5, 1.8], "调节 VIP 机动性。"),
            (614, "vip_dmg_mult", "f100", 1.0, "VIP 输出伤害倍率", [0.0, 0.5, 1.0, 1.5, 2.0, 3.0], "0 = 纯脆皮零输出总统，全靠护卫！", True),
            (615, "vip_regen", "int", 0, "VIP 每秒自回血", [0, 3, 8, 15, 30], "VIP 持续恢复生命值（HP/秒）。", True),
            (616, "vip_dive_boom", "bool", False, "VIP 专属鱼跃核爆", None, "VIP 每次鱼跃扑地自带高伤爆炸冲击波！", True),
            (617, "vip_on_death", "enum", "wipe", "VIP 阵亡后果",
             [("penalize", "全队重伤 + 原地爆炸"), ("wipe", "任务直接失败（游戏结束）"),
              ("transfer", "王权交接（最近护卫继位）"), ("boss", "立刻召唤 Boss 惩罚"), ("lose_life", "额外扣除 2 条共享命")],
             "自定义 VIP 倒下后触发的戏剧性后果。"),
            (619, "vip_hud_mark", "bool", True, "局内 HUD 显示 VIP 血量标记", None, "在屏幕左上角状态栏实时显示 VIP 名字与血量百分比。", True),
        ],
    },
    {
        "id": "vip_escort",
        "cat": "squad",
        "sub": "护卫（非 VIP 队友）专属词条 & 贴身光环",
        "title": "护卫定制（护卫体型 / 血量 / 伤害 / 贴身替伤光环）",
        "desc": "为非 VIP 护卫独立设定体型、血量、伤害，还可开启「护卫替 VIP 承伤 50%」「远离 VIP 掉血」等羁绊光环！",
        "scope": "self",
        "tags": "huwei baobiao guanghuan tishang escort guard aura 护卫 保镖 光环 替伤 拴绳",
        "params": [
            (620, "guard_scale", "f100", 1.0, "护卫体型倍率", [0.4, 0.6, 0.8, 1.0, 1.4, 1.8, 2.2], "搭配 VIP 体型造出「巨人VIP + 迷你护卫」或「宝宝VIP + 巨人保镖」！"),
            (621, "guard_hp_mult", "f100", 1.0, "护卫血量倍率", [0.5, 0.75, 1.0, 1.5, 2.0, 3.0], "独立调整护卫坦度。"),
            (622, "guard_dmg_mult", "f100", 1.35, "护卫伤害倍率", [0.5, 1.0, 1.35, 1.75, 2.5], "独立调整护卫火力。"),
            (623, "guard_speed_mult", "f100", 1.0, "护卫移速倍率", [0.75, 1.0, 1.25, 1.5, 1.8], "让护卫机动驰援 VIP。", True),
            (624, "guard_aura_range", "int", 0, "VIP 贴身光环半径（米，0=关）", [0, 6, 10, 15, 22], "护卫与 VIP 距离触发光环的判定半径。"),
            (625, "guard_aura_effect", "enum", "none", "光环羁绊效果",
             [("none", "无光环"), ("dr_35", "铁壁护卫（范围内双方减伤35%）"),
              ("bodyguard_share", "肉盾替伤（护卫替 VIP 承伤50%！）"),
              ("heal_aura", "圣光互奶（贴近彼此持续回血）"),
              ("dmg_boost", "御前猛攻（贴近 VIP 护卫增伤50%）"),
              ("leash_hurt", "王权拴绳（离 VIP 过远持续掉血！）")],
             "把 VIP 与护卫紧紧绑在一起的核心战术机制！"),
        ],
    },
    {
        "id": "squad_party_chaos",
        "cat": "squad",
        "sub": "整蛊、膨胀山芋与玩家大魔王",
        "title": "灵魂乱换 / 膨胀山芋 / 玩家大魔王",
        "desc": "定时互换站位、越快炸越大的膨胀山芋、或选出 1 人变身超高血量吸血大魔王。",
        "scope": "self",
        "tags": "linghun huhuan shanyu damowang juggernaut swap potato 灵魂乱换 烫手山芋 大魔王 暴君",
        "params": [
            (603, "soul_swap_sec", "int", 0, "灵魂乱换周期（秒，0=关）", [0, 20, 35, 45, 60, 90], "每隔 N 秒随机交换队友的站位！"),
            (604, "hot_potato_sec", "int", 0, "烫手山芋倒计时（秒，0=关）", [0, 15, 25, 35, 45], "随机 1 人身背炸弹，靠近队友自动传递，归零原地核爆！"),
            (626, "potato_grow", "bool", False, "膨胀山芋（越快炸越大越快！）", None, "倒计时越接近 0，持山芋者体型最高膨胀至 2.4× 且移速飙升！"),
            (627, "potato_pass_mode", "enum", "touch", "山芋传递方式",
             [("touch", "贴近 2.3m 自动甩锅"), ("melee_or_touch", "贴近或击中队友甩锅")],
             "允许打队友一枪直接把炸弹甩过去！", True),
            (628, "juggernaut_mode", "bool", False, "开启玩家大魔王（Juggernaut）", None, "随机 1 名玩家变身巨型吸血暴君，硬扛尸潮！"),
            (629, "jugg_scale", "f100", 2.0, "魔王体型倍率", [1.4, 1.8, 2.0, 2.2, 2.5], "玩家大魔王体型大小。"),
            (630, "jugg_hp_mult", "f100", 5.0, "魔王血量倍率", [3.0, 5.0, 8.0, 10.0], "玩家大魔王生命倍率。"),
            (631, "jugg_vampire_pct", "int", 15, "魔王击杀吸血（%）", [0, 5, 10, 15, 25, 35], "大魔王每次击杀回复最大血量的百分比。", True),
        ],
    },

    # ==================== 9. 世界与生存 ====================
    # 原 time_control (700..704) 已并入控件 K26；terrain_and_economy 的 sample_shop (713) 已并入 K28
    {
        "id": "ghost_lights",
        "cat": "world",
        "sub": "鬼城灯光",
        "title": "鬼城三盏灯开关与亮度",
        "desc": "调整鬼城模式下的无人机探照灯、战备信标补光与载具车灯（房主广播给全队）。",
        "scope": "self",
        "tags": "guicheng dengguang ghost light drone beacon vehicle 鬼城 灯光 探照灯 信标 车灯",
        "params": [
            (720, "ghost_drone_light", "bool", True, "无人机探照灯", None, "鬼城下给无人机开探照灯（默认开）。"),
            (721, "ghost_drone_pct", "int", 80, "无人机灯亮度（%）", [20, 40, 60, 80, 100], "默认 80%。"),
            (722, "ghost_beacon_light", "bool", True, "战备信标补光", None, "鬼城下给落下的战备信标加光柱（默认开）。"),
            (723, "ghost_beacon_pct", "int", 30, "信标亮度（%）", [10, 20, 30, 50, 80, 100], "默认 30%。"),
            (724, "ghost_veh_light", "bool", True, "载具车灯", None, "鬼城下给载具开前照车灯（默认开）。"),
            (725, "ghost_veh_pct", "int", 100, "载具车灯亮度（%）", [20, 40, 60, 80, 100], "默认 100%。"),
        ],
    },
    {
        "id": "survival_pressure",
        "cat": "world",
        "sub": "生存限制（怒火/鲨鱼/岩浆）",
        "title": "怒火攻心 / 鲨鱼永动 / 地板是岩浆 / 任务倒计时",
        "desc": "不杀怪就掉血、停下不动就掉血、周期性地面灼烧、或整局限时核爆！",
        "scope": "self",
        "tags": "nuhuo shayu yanjiang cranked shark lava 怒火攻心 鲨鱼 岩浆 掉血 限时",
        "params": [
            (705, "cranked_sec", "int", 0, "怒火攻心：无击杀限时（秒，0=关）", [0, 8, 12, 18, 25, 40], "超过该秒数没有击杀敌人就开始高速流血！"),
            (706, "shark_sec", "int", 0, "鲨鱼模式：静止限时（秒，0=关）", [0, 1, 2, 3, 5], "站立不动超过该秒数开始持续掉血（永动狂奔）！"),
            (707, "floor_lava_sec", "int", 0, "地板岩浆周期（秒，0=关）", [0, 20, 30, 45, 60], "每隔 N 秒地面灼烧 5 秒，必须鱼跃/跳包/进载具躲避。"),
            (708, "mission_limit_min", "int", 0, "全局限时核爆（分钟，0=关）", [0, 5, 8, 10, 15], "超时后全图进入无限轨道轰炸惩罚。", True),
        ],
    },
    {
        "id": "terrain_and_economy",
        "cat": "world",
        "sub": "地形与火毒",
        "title": "地形阻力 / 火毒强化 / 杀敌爆装",
        "desc": "调整雪地泥潭与搬箱减速、燃烧毒素威力，或击杀重甲随机掉落补给武器。",
        "scope": "self",
        "tags": "dixing huodu baozhuang terrain loot 地形 减速 火毒 爆装",
        "params": [
            (709, "terrain_slow", "f100", 1.0, "雪地/深水减速倍率", [0.0, 0.5, 1.0, 1.4, 1.8], "0 = 全员免费全地形军靴。"),
            (710, "carry_slow", "f100", 1.0, "搬箱负重减速倍率", [0.0, 0.5, 1.0, 2.0], "0 = 搬箱健步如飞。"),
            (711, "status_mult", "f100", 1.0, "火/毒状态伤害时长倍率", [0.5, 1.0, 1.5, 2.0, 3.0, 4.0], "燃烧与毒素威力缩放。"),
            (712, "kill_loot_pct", "int", 0, "杀重甲掉落补给/武器概率（%）", [0, 15, 30, 50, 100], "击杀大型敌人时在原地空投补给或随机支援武器。"),
        ],
    },

    # ==================== 10. 信息与感官 ====================
    # 原 camera_mind (802..806) 已并入控件 K29；原 hardcore_hud (800..801) 已退役
]

# 单参数级作用域覆盖（区分纯房主共享 team / 需多人拓展 multi / 客户端本地 self）
PARAM_SCOPE_OVERRIDE = {
    "drop_on": "team", "drop_interval": "team", "drop_pool": "team",
    "emp_on": "team", "emp_interval": "team",
    "starter_veh": "team", "veh_regen": "team", "free_drone": "team",
    "corpse_boom": "team", "death_split": "team", "enemy_dense": "team",
    "k16_spawn_mult": "team",
    "garrison_mode": "team", "garrison_count": "team", "garrison_style": "team", "garrison_radius": "team",
    "extract_time": "team", "obj_hold_speed": "team", "patrol_freq": "team", "patrol_max": "team",
    "wave_speed": "team", "despawn_dist": "team",
    "kill_loot_pct": "team",
    "sample_reveal": "self",
}

from pages import mod_controls as mc

# 索引表：pid -> param_meta, key -> param_meta
PARAM_BY_ID = {}
PARAM_BY_KEY = {}
CARD_BY_ID = {}
CARDS_BY_CAT = {c[0]: [] for c in CATEGORIES}
CONTROLS = mc.CONTROLS
CONTROL_BY_ID = mc.CONTROL_BY_ID
CONTROLS_BY_CAT = {c[0]: [] for c in CATEGORIES}

# 已退役的旧永久参数 / 合体效果类型表（用于兼容旧分享码跳过已删除的字段，绝不删除登记）：
# 以后删掉的老 pid 必须登记进来 {pid: "bool"|"int"|"f100"|"enum"}，否则旧码读不了。
RETIRED_PARAMS = {
    157: "bool",   # downed_primary
    402: "enum",   # enemy_cloak
    406: "bool",   # perma_aggro
    618: "bool",   # vip_aggro
    800: "bool",   # hud_no_map
    801: "bool",   # hud_minimal
}
# 以后删掉的老合体效果必须登记进来 {eid: "int"|"f100"}，否则旧码读不了。
RETIRED_BIND_EFFECTS = {
    16: "int",     # cloak
}

# 折算型老参数：不属于任何卡片或控件，任何界面/随机/摘要/预设都不显示，
# 仅留在 PARAM_BY_ID / PARAM_BY_KEY 供旧分享码第 13 节解码后由 fold_legacy_mods 折算进新控件。
FOLDED_LEGACY_PARAMS = [
    (807, "boots_on", "bool", False, "开启侦察兵（心肺+受伤缩放）", None, "已并入 K01 受击倍率与 K04 无限冲刺体力。"),
    (808, "boots_dmg_taken", "f100", 1.5, "侦察兵受击倍率", [0.5, 1.0, 1.5, 2.0, 3.0], "已并入 K01 受击倍率。"),
]

for _card in FEATURE_CARDS:
    CARD_BY_ID[_card["id"]] = _card
    CARDS_BY_CAT[_card["cat"]].append(_card)
    for _p in _card["params"]:
        pid, key, typ, default, label, opts, help_txt = _p[:7]
        expert = _p[7] if len(_p) > 7 else False
        assert pid not in PARAM_BY_ID, f"Duplicate permanent param ID: {pid}"
        assert key not in PARAM_BY_KEY, f"Duplicate param key: {key}"
        meta = {
            "id": pid,
            "key": key,
            "type": typ,
            "default": default,
            "label": label,
            "opts": opts,
            "help": help_txt,
            "expert": expert,
            "card_id": _card["id"],
            "cat": _card["cat"],
            "scope": PARAM_SCOPE_OVERRIDE.get(key, _card["scope"]),
        }
        PARAM_BY_ID[pid] = meta
        PARAM_BY_KEY[key] = meta

for _ctl in CONTROLS:
    CONTROLS_BY_CAT[_ctl["cat"]].append(_ctl)
    for _f in _ctl["fields"]:
        pid = _f["pid"]
        key = _f["key"]
        assert pid not in PARAM_BY_ID, f"Duplicate permanent param ID: {pid}"
        assert key not in PARAM_BY_KEY, f"Duplicate param key: {key}"
        meta = {
            "id": pid,
            "key": key,
            "type": _f["type"],
            "default": _f["default"],
            "label": _f["label"],
            "opts": _f.get("opts"),
            "help": _f.get("help", ""),
            "expert": False,
            "card_id": _ctl["id"],
            "control_id": _ctl["id"],
            "cat": _ctl["cat"],
            "scope": PARAM_SCOPE_OVERRIDE.get(key, _ctl["scope"]),
            "range": _f.get("range"),
            "values": _f.get("values"),
            "legacy": bool(_f.get("legacy")),
            "unit": _f.get("unit"),
            "show_if": _f.get("show_if"),
        }
        PARAM_BY_ID[pid] = meta
        PARAM_BY_KEY[key] = meta

for _fp in FOLDED_LEGACY_PARAMS:
    pid, key, typ, default, label, opts, help_txt = _fp[:7]
    assert pid not in PARAM_BY_ID, f"Duplicate permanent param ID: {pid}"
    assert key not in PARAM_BY_KEY, f"Duplicate param key: {key}"
    meta = {
        "id": pid,
        "key": key,
        "type": typ,
        "default": default,
        "label": label,
        "opts": opts,
        "help": help_txt,
        "expert": False,
        "card_id": None,
        "cat": None,
        "scope": "self",
        "folded": True,
    }
    PARAM_BY_ID[pid] = meta
    PARAM_BY_KEY[key] = meta

DEFAULT_MODS = {k: m["default"] for k, m in PARAM_BY_KEY.items()}

# ---------------------------------------------------------------- 自由合体矩阵：目标 × 词条（永久数字 ID）
MAX_BINDINGS = 16

# (tid, key, label_zh, kind)  kind: "player" | "enemy"
BIND_TARGETS = [
    (0, "all_players", "全体潜兵", "player"),
    (1, "vip", "仅 VIP 对象", "player"),
    (2, "guards", "仅非 VIP 护卫", "player"),
    (3, "host", "仅房主 (P1)", "player"),
    (4, "non_host", "仅非房主队友", "player"),
    (5, "potato", "仅持烫手山芋者", "player"),
    (6, "juggernaut", "仅玩家大魔王", "player"),
    (7, "low_hp_player", "残血潜兵(<40%血)", "player"),
    (8, "all_enemies", "全体敌军", "enemy"),
    (9, "heavy_enemies", "重甲/精英/Boss", "enemy"),
]
BIND_TARGET_BY_ID = {r[0]: r for r in BIND_TARGETS}
BIND_TARGET_BY_KEY = {r[1]: r for r in BIND_TARGETS}
BIND_TARGET_LABEL = {r[1]: r[2] for r in BIND_TARGETS}

# (eid, key, label_zh, typ, default, opts, allowed_kind, unit_suffix)
# allowed_kind: "both" | "player" | "enemy"
BIND_EFFECTS = [
    (0, "scale", "体型缩放倍率", "f100", 1.8, [0.4, 0.6, 0.8, 1.4, 1.8, 2.2, 2.5, 3.0], "both", "×"),
    (1, "hp_mult", "最大血量倍率", "f100", 3.0, [0.25, 0.5, 0.75, 1.5, 2.0, 3.0, 5.0, 8.0, 10.0], "both", "×"),
    (2, "dmg_mult", "造成伤害倍率", "f100", 1.5, [0.0, 0.5, 1.5, 2.0, 3.0, 5.0], "player", "×"),
    (3, "dmg_taken", "受到伤害倍率", "f100", 0.5, [0.2, 0.5, 0.75, 1.5, 2.0, 3.0, 4.0], "both", "×"),
    (4, "speed_mult", "移动速度倍率", "f100", 1.35, [0.6, 0.8, 1.25, 1.5, 1.75, 2.0], "player", "×"),
    (5, "regen_ps", "每秒自动回血", "int", 8, [3, 6, 10, 18, 30], "player", "HP/s"),
    (6, "drain_ps", "每秒持续流血", "int", 6, [3, 6, 10, 16, 22], "player", "HP/s"),
    (7, "vampire_pct", "击杀吸血比例", "int", 15, [5, 10, 15, 25, 40], "player", "%"),
    (8, "dive_boom", "鱼跃落地爆炸伤害", "int", 450, [200, 350, 500, 800, 1200], "player", "伤"),
    (9, "corpse_boom", "阵亡自爆冲击波", "int", 500, [250, 450, 700, 1200], "both", "伤"),
    (10, "thorns_pct", "荆棘反伤比例", "int", 60, [25, 50, 80, 120, 200], "player", "%"),
    (11, "cd_mult", "战备冷却倍率", "f100", 0.5, [0.25, 0.5, 0.75, 1.5, 2.0, 3.0], "player", "×"),
    (12, "no_strat", "禁止呼叫战备", "int", 1, [1], "player", ""),
    (13, "grow_on_kill", "越杀越大(每杀体型+%)", "int", 5, [3, 5, 8, 12, 20], "player", "%/杀"),
    (14, "grow_on_hit", "越挨打越大(每击体型+%)", "int", 8, [4, 8, 12, 20], "both", "%/击"),
    (15, "berserk_low_hp", "残血狂暴(最高增伤%)", "int", 120, [50, 100, 150, 250], "player", "%"),
    (17, "blink_pct", "受击闪现概率", "int", 25, [15, 25, 40, 60], "enemy", "%"),
]
BIND_EFFECT_BY_ID = {r[0]: r for r in BIND_EFFECTS}
BIND_EFFECT_BY_KEY = {r[1]: r for r in BIND_EFFECTS}

# 全体潜兵的血量 / 伤害 / 受伤 / 移速并入 K01，残血狂暴并入 K03，战备冷却并入 K12；
# 全体敌军的血量并入 K16，体型与受击闪现并入 K17，合体矩阵不再重复提供
K01_BIND_FOLD = {
    "hp_mult": "k01_hp_mult",
    "dmg_mult": "k01_dmg_out",
    "dmg_taken": "k01_dmg_in",
    "speed_mult": "k01_move",
}
K03_BIND_FOLD = {
    "berserk_low_hp": "k03_berserk",
}
K12_BIND_FOLD = {
    "cd_mult": "k12_cd_mult",
}
ENEMY_BIND_FOLD = {
    "hp_mult": "k16_hp_mult",
    "scale": "enemy_scale",
    "blink_pct": "enemy_blink_pct",
}


def is_bind_combo_forbidden(target, effect):
    if target == "all_players":
        return effect in K01_BIND_FOLD or effect in K03_BIND_FOLD or effect in K12_BIND_FOLD
    if target == "all_enemies":
        return effect in ENEMY_BIND_FOLD
    return False


def fold_legacy_mods(mods, mech=None):
    """将折算型老参数（侦察兵 807/808 与旧 mechanics.boots_*）安静折算进 K01 / K04，返回 (mods2, notes)。"""
    raw_mods = mods if isinstance(mods, dict) else {}
    raw_mech = mech if isinstance(mech, dict) else {}
    m = clean_mods(raw_mods)
    notes = []

    mod_boots = bool(m.get("boots_on"))
    mech_boots = bool(raw_mech.get("boots_on"))
    if mod_boots or mech_boots:
        # 无限冲刺体力：mech 里 boots_stamina 明确为假时不设
        if raw_mech.get("boots_stamina") is not False:
            m["k04_inf_stamina_on"] = True

        # 受击伤害倍率：mods 开启了侦察兵且显式提供了 boots_dmg_taken 时优先用 mods，其次用 mech，再没有默认 1.5
        dmg_mult = None
        if mod_boots and "boots_dmg_taken" in raw_mods and raw_mods["boots_dmg_taken"] is not None:
            dmg_mult = float(m["boots_dmg_taken"])
        elif mech_boots and "boots_dmg_taken" in raw_mech and raw_mech["boots_dmg_taken"] is not None:
            try:
                dmg_mult = float(raw_mech["boots_dmg_taken"])
            except (TypeError, ValueError):
                dmg_mult = None
        if dmg_mult is None:
            dmg_mult = 1.5

        meta_in = PARAM_BY_KEY["k01_dmg_in"]
        raw_in = float(m["k01_dmg_in"]) * float(dmg_mult)
        snapped_in = mc.snap(meta_in, raw_in)
        lo, hi = meta_in["range"][0], meta_in["range"][1]
        if raw_in > hi + 1e-6:
            notes.append(T("侦察兵已并入 K01/K04，受击倍率钳到上限 {0}", format_param_value(meta_in, snapped_in)))
        elif raw_in < lo - 1e-6:
            notes.append(T("侦察兵已并入 K01/K04，受击倍率钳到下限 {0}", format_param_value(meta_in, snapped_in)))
        else:
            notes.append(T("侦察兵已并入 K01/K04（受击倍率 {0}）", format_param_value(meta_in, snapped_in)))
        m["k01_dmg_in"] = snapped_in

    m["boots_on"] = DEFAULT_MODS["boots_on"]
    m["boots_dmg_taken"] = DEFAULT_MODS["boots_dmg_taken"]
    return mods_diff(m), notes


def fold_all_players_bindings(mods, bindings, prefer_last=False, mech=None):
    """先折算老侦察兵参数，再把全体潜兵六项并入 K01/K03/K12、全体敌军三项并入 K16/K17，返回 (mods2, bindings2, notes)。"""
    m_leg, legacy_notes = fold_legacy_mods(mods, mech=mech)
    m = clean_mods(m_leg)
    raw_items = bindings.get("bindings") if isinstance(bindings, dict) else bindings
    if not isinstance(raw_items, list):
        return mods_diff(m), [], legacy_notes

    folded = {}
    enemy_folded = {}
    kept_raw = []
    for it in raw_items:
        c = clean_binding(it)
        if not c:
            continue
        if c["target"] == "all_players" and (
            c["effect"] in K01_BIND_FOLD or c["effect"] in K03_BIND_FOLD or c["effect"] in K12_BIND_FOLD
        ):
            folded.setdefault(c["effect"], []).append(float(c["val"]))
        elif c["target"] == "all_enemies" and c["effect"] in ENEMY_BIND_FOLD:
            enemy_folded.setdefault(c["effect"], []).append(float(c["val"]))
        else:
            kept_raw.append(c)

    notes = list(legacy_notes)
    for eff, vals in folded.items():
        if eff in K03_BIND_FOLD:
            k03_key = K03_BIND_FOLD[eff]
            meta = PARAM_BY_KEY[k03_key]
            total_mult = 1.0 + float(m[k03_key])
            for b in vals:
                total_mult *= (1.0 + float(b) / 100.0)
            raw_val = total_mult - 1.0
            snapped = mc.snap(meta, raw_val)
            lo, hi = meta["range"][0], meta["range"][1]
            if raw_val > hi + 1e-6:
                notes.append(T("全体潜兵「{0}」并入 K03 并钳到上限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            elif raw_val < lo - 1e-6:
                notes.append(T("全体潜兵「{0}」并入 K03 并钳到下限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            else:
                notes.append(T("全体潜兵「{0}」已并入 K03（{1}）", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            m[k03_key] = snapped
            continue

        if eff in K12_BIND_FOLD:
            k12_key = K12_BIND_FOLD[eff]
            meta = PARAM_BY_KEY[k12_key]
            raw_val = float(m[k12_key])
            for v in vals:
                raw_val *= float(v)
            snapped = mc.snap(meta, raw_val)
            lo, hi = meta["range"][0], meta["range"][1]
            if raw_val > hi + 1e-6:
                notes.append(T("全体潜兵「{0}」并入 K12 并钳到上限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            elif raw_val < lo - 1e-6:
                notes.append(T("全体潜兵「{0}」并入 K12 并钳到下限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            else:
                notes.append(T("全体潜兵「{0}」已并入 K12（{1}）", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            m[k12_key] = snapped
            continue

        k01_key = K01_BIND_FOLD[eff]
        meta = PARAM_BY_KEY[k01_key]
        if eff == "hp_mult" and m.get("k01_hp_mode") == "fixed":
            notes.append(T("跳过全体潜兵「{0}」合体（K01 当前为固定锁血模式）", tr(BIND_EFFECT_BY_KEY[eff][2])))
            continue
        raw_val = float(m[k01_key])
        for v in vals:
            raw_val *= float(v)
        snapped = mc.snap(meta, raw_val)
        lo, hi = meta["range"][0], meta["range"][1]
        if raw_val > hi + 1e-6:
            notes.append(T("全体潜兵「{0}」并入 K01 并钳到上限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
        elif raw_val < lo - 1e-6:
            notes.append(T("全体潜兵「{0}」并入 K01 并钳到下限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
        else:
            notes.append(T("全体潜兵「{0}」已并入 K01（{1}）", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
        m[k01_key] = snapped

    for eff, vals in enemy_folded.items():
        ekey = ENEMY_BIND_FOLD[eff]
        meta = PARAM_BY_KEY[ekey]
        if eff == "hp_mult":
            raw_val = float(m[ekey])
            for v in vals:
                raw_val *= float(v)
            snapped = mc.snap(meta, raw_val)
            lo, hi = meta["range"][0], meta["range"][1]
            if raw_val > hi + 1e-6:
                notes.append(T("全体敌军「{0}」并入 K16 并钳到上限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            elif raw_val < lo - 1e-6:
                notes.append(T("全体敌军「{0}」并入 K16 并钳到下限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            else:
                notes.append(T("全体敌军「{0}」已并入 K16（{1}）", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            m[ekey] = snapped
        elif eff == "scale":
            raw_val = float(m[ekey])
            for v in vals:
                raw_val *= float(v)
            snapped = mc.snap(meta, raw_val)
            lo, hi = (meta["range"][0], meta["range"][1]) if meta.get("range") else (meta["values"][0], meta["values"][-1])
            if raw_val > hi + 1e-6:
                notes.append(T("全体敌军「{0}」并入 K17 并钳到上限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            elif raw_val < lo - 1e-6:
                notes.append(T("全体敌军「{0}」并入 K17 并钳到下限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            else:
                notes.append(T("全体敌军「{0}」已并入 K17（{1}）", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            m[ekey] = snapped
        elif eff == "blink_pct":
            raw_val = max([float(m[ekey])] + [float(v) for v in vals])
            snapped = mc.snap(meta, raw_val)
            lo, hi = (meta["range"][0], meta["range"][1]) if meta.get("range") else (meta["values"][0], meta["values"][-1])
            if raw_val > hi + 1e-6:
                notes.append(T("全体敌军「{0}」并入 K17 并钳到上限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            elif raw_val < lo - 1e-6:
                notes.append(T("全体敌军「{0}」并入 K17 并钳到下限 {1}", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            else:
                notes.append(T("全体敌军「{0}」已并入 K17（{1}）", tr(BIND_EFFECT_BY_KEY[eff][2]), format_param_value(meta, snapped)))
            m[ekey] = snapped

    return mods_diff(m), clean_bindings(kept_raw, prefer_last=prefer_last), notes

# 一键合体灵感套餐（追加到自由合体矩阵，自动同时勾起对应角色开关）
BIND_PRESETS = [
    ("泰坦VIP + 迷你护卫", {"vip_mode": True, "vip_hp_mult": 5.0, "vip_scale": 2.4, "guard_scale": 0.6, "guard_aura_range": 10, "guard_aura_effect": "bodyguard_share"},
     [{"target": "vip", "effect": "dive_boom", "val": 600}, {"target": "guards", "effect": "speed_mult", "val": 1.5}]),
    ("宝宝VIP + 巨人保镖", {"vip_mode": True, "vip_hp_mult": 0.5, "vip_scale": 0.5, "vip_speed_mult": 1.4, "vip_dmg_mult": 0.0, "guard_scale": 2.0, "guard_aura_range": 12, "guard_aura_effect": "leash_hurt"},
     [{"target": "guards", "effect": "hp_mult", "val": 2.5}, {"target": "guards", "effect": "thorns_pct", "val": 80}]),
    ("越杀越大雪球进化", {},
     [{"target": "all_players", "effect": "grow_on_kill", "val": 6}, {"target": "all_players", "effect": "vampire_pct", "val": 12}, {"target": "low_hp_player", "effect": "berserk_low_hp", "val": 150}]),
    ("反伤泰坦大魔王", {"juggernaut_mode": True, "jugg_scale": 2.2, "jugg_hp_mult": 8.0, "jugg_vampire_pct": 20},
     [{"target": "juggernaut", "effect": "thorns_pct", "val": 120}, {"target": "juggernaut", "effect": "cd_mult", "val": 0.5}]),
    ("残血绝境狂战", {},
     [{"target": "low_hp_player", "effect": "berserk_low_hp", "val": 200}, {"target": "low_hp_player", "effect": "speed_mult", "val": 1.5}, {"target": "low_hp_player", "effect": "vampire_pct", "val": 25}]),
    ("自爆重甲闪现潮", {},
     [{"target": "heavy_enemies", "effect": "scale", "val": 2.2}, {"target": "heavy_enemies", "effect": "corpse_boom", "val": 700}, {"target": "heavy_enemies", "effect": "blink_pct", "val": 25}]),
]


def clean_binding(b):
    if not isinstance(b, dict):
        return None
    tgt = b.get("target")
    eff = b.get("effect")
    if tgt not in BIND_TARGET_BY_KEY or eff not in BIND_EFFECT_BY_KEY:
        return None
    spec = BIND_EFFECT_BY_KEY[eff]
    typ, default = spec[3], spec[4]
    raw_v = b.get("val", default)
    try:
        if typ == "f100":
            val = round(max(0.0, min(15.0, float(raw_v))), 2)
        else:
            val = max(0, min(3000, int(round(float(raw_v)))))
    except (TypeError, ValueError):
        val = default
    return {"target": tgt, "effect": eff, "val": val}


def clean_bindings(raw, prefer_last=False):
    items = raw.get("bindings") if isinstance(raw, dict) else raw
    if not isinstance(items, list):
        return []
    if prefer_last:
        cleaned = [c for c in (clean_binding(it) for it in items) if c]
        pos = {}
        out = []
        for c in cleaned:
            k = (c["target"], c["effect"])
            if k in pos:
                out[pos[k]] = c
            elif len(out) < MAX_BINDINGS:
                pos[k] = len(out)
                out.append(c)
        return out
    out = []
    seen = set()
    for it in items:
        c = clean_binding(it)
        if not c:
            continue
        k = (c["target"], c["effect"])
        if k in seen:
            continue
        seen.add(k)
        out.append(c)
        if len(out) >= MAX_BINDINGS:
            break
    return out


def binding_text(b):
    tlab = tr(BIND_TARGET_LABEL.get(b["target"], b["target"]))
    spec = BIND_EFFECT_BY_KEY.get(b["effect"])
    if not spec:
        return f"[{tlab}] {b['effect']}:{b['val']}"
    _eid, _k, elab, typ, _def, _opts, _ak, suf = spec
    elab = tr(elab)
    if not suf:
        return f"[{tlab}] {elab}"
    v = b["val"]
    vtxt = f"{float(v):g}" if typ == "f100" else str(int(v))
    return f"[{tlab}] {elab} {vtxt}{tr(suf)}"


def bindings_summary(raw):
    bs = clean_bindings(raw)
    if not bs:
        return ""
    if len(bs) <= 2:
        return tr("；").join(binding_text(b) for b in bs)
    return T("{0} 条合体：{1}…", len(bs), tr("；").join(binding_text(b) for b in bs[:2]))


def bindings_command(raw, prefer_last=False):
    bs = clean_bindings(raw, prefer_last=prefer_last)
    if not bs:
        return "reset"
    parts = []
    for b in bs:
        v = b["val"]
        vs = f"{v:g}" if isinstance(v, float) else str(v)
        parts.append(f"{b['target']}:{b['effect']}:{vs}")
    return "|".join(parts)


# 三级冲突 / 平衡检测表：(level, pred_fn, msg)
# level: "error"（红：逻辑冲突/死循环风险） | "warn"（黄：极高难度/平衡提醒） | "info"（灰：联动/冗余提示）
def detect_conflicts_typed(raw, bindings=None):
    m = clean_mods(raw)
    bs = clean_bindings(bindings)
    out = []

    if m.get("no_downed") and m.get("auto_revive_downed"):
        out.append(("error", "冲突：「一击必杀（跳过倒地）」开启后不会进入倒地状态，「倒地自动自救」将不会触发。"))
    if m.get("death_split", 0) >= 4 and m.get("corpse_boom") != "off" and m.get("garrison_count", 0) >= 20:
        out.append(("warn", "性能提醒：高数量驻军 + 死亡分裂 + 尸爆同时开启非常激烈（引擎已内置 55 怪硬上限与每帧 4 爆护栏防崩）。"))
    if m.get("vip_mode") and m.get("vip_on_death") == "wipe" and float(m.get("vip_hp_mult", 3.0)) <= 0.5:
        out.append(("warn", "极难提醒：VIP 设为「阵亡即任务失败」且血量 ≤0.5×，强烈建议搭配「护卫替伤光环」或给 VIP 加移速！"))
    if m.get("vip_mode") and int(m.get("hot_potato_sec", 0)) > 0 and m.get("vip_on_death") == "wipe":
        out.append(("warn", "高危派对：烫手山芋可能抽中 VIP，若来不及甩锅会直接任务失败！"))
    if m.get("lives_pool_on") and int(m.get("lives_pool", 4)) == 0 and m.get("no_downed"):
        out.append(("warn", "地狱硬核：0 命共享池 + 一击必杀，容错率为零！"))
    if int(m.get("shark_sec", 0)) > 0 and not m.get("strat_move_input"):
        out.append(("info", "提示：「鲨鱼模式（停下掉血）」建议同时开启「允许走动中搓招」，否则搓战备时站立会掉血。"))
    if int(m.get("social_dist_min", 0)) > 0 and int(m.get("umbilical_max", 0)) > 0:
        if int(m["social_dist_min"]) >= int(m["umbilical_max"]):
            out.append(("error", "冲突：社交距离下限 ≥ 脐带距离上限，无论怎么站位都会持续掉血！"))
        else:
            out.append(("info", T("提示：社交下限({0}m)与脐带上限({1}m)组合出了精准「甜蜜站位环」！", m["social_dist_min"], m["umbilical_max"])))
    if m.get("vip_mode") and m.get("p_scale_on") and m.get("p_scale_target") == "vip" and abs(float(m.get("vip_scale", 1.0)) - 1.0) > 1e-3:
        out.append(("info", "提示：同时设置了「潜兵缩放(仅VIP)」与「VIP专属体型」，两者倍率会相乘（最终自动夹取在 0.4×~2.6×）。"))
    if any(b["target"] in ("vip", "guards") for b in bs) and not m.get("vip_mode"):
        out.append(("warn", "提示：自由合体矩阵里有「VIP / 护卫」词条，但尚未开启「VIP 总统模式」，开启后才会生效。"))
    if any(b["target"] == "juggernaut" for b in bs) and not m.get("juggernaut_mode"):
        out.append(("warn", "提示：自由合体矩阵里有「大魔王」词条，请先开启「玩家大魔王」模式。"))
    if any(b["target"] == "potato" for b in bs) and int(m.get("hot_potato_sec", 0)) == 0:
        out.append(("warn", "提示：自由合体矩阵里有「持山芋者」词条，请先开启「烫手山芋」倒计时。"))
    if m.get("reload_surprise") and m.get("k10_empty_swap_on"):
        out.append(("info", "换弹惊喜和打空换枪同时开，打空时只换一次"))
    if m.get("k08_bipod_on") and (m.get("k04_never_stop_on") or int(m.get("shark_sec", 0)) > 0):
        out.append(("warn", "提醒：「站定架枪稳枪」需要站立不动，与「永不停步」或「鲨鱼模式」互相矛盾。"))
    if m.get("k09_overheat_on") and m.get("laser_no_heat"):
        out.append(("warn", "提醒：「过热/蓄力超频」与「激光武器永不过热」互斥，激光热量为 0 时无法触发激光超频。"))
    if float(m.get("k08_jam_chance", 0.0)) > 1e-6 and m.get("k10_mag_mode") == "single":
        out.append(("info", "提示：「开火随机卡壳」与「强制单发」同开时几乎每枪都可能卡壳，操作难度极高。"))
    if m.get("k07_explosive_on") and (m.get("shotgun_on") or float(m.get("exp_rad_mult", 1.0)) > 1.0 + 1e-6):
        out.append(("warn", "性能提醒：「爆裂弹头」搭配「万物皆霰弹」或「全局爆炸半径倍率」爆炸数量激增，可能影响帧率并提高自伤风险。"))
    if int(m.get("k13_blind_pct", 0)) > 0 and int(m.get("strat_roulette_sec", 0)) > 0:
        out.append(("info", "盲盒空投和战备轮盘同时开，随机组合时只会抽一个"))
    if int(m.get("k22_time_limit", 0)) > 0 and int(m.get("mission_limit_min", 0)) > 0:
        out.append(("info", "提示：「绝对限时竞速」与「全局限时核爆」同时开启，建议二选一。"))
    if int(m.get("k22_death_limit", -1)) == 0 and (int(m.get("k17_grow_hp", 0)) > 0 or int(m.get("k17_grow_scale", 0)) > 0):
        out.append(("info", "提示：「阵亡红线 0 次（零死通关）」与「死一次怪强一点」同时开启，阵亡即判负无法触发敌军成长。"))
    if int(m.get("k22_kill_limit", 0)) > 0 and int(m.get("k21_need_kills", 0)) > int(m.get("k22_kill_limit", 0)) and not m.get("k21_instant_win_on"):
        out.append(("error", "冲突：「解锁撤离所需杀敌数」高于「全队杀敌数红线」，无法达成撤离条件！"))
    if m.get("k19_patrol_mode") == "off" and (float(m.get("k19_alarm_delay", 0.0)) > 1e-6 or abs(float(m.get("k19_detect", 1.0)) - 1.0) > 1e-6 or m.get("k19_ignore_prone_on")):
        out.append(("warn", "提醒：「巡逻全程禁用」开启后没有巡逻队，拉警报前摇与巡逻侦测强化不会触发。"))
    if int(m.get("k24_lone_r", 0)) > 0 and int(m.get("umbilical_max", 0)) > 0 and int(m["k24_lone_r"]) >= int(m["umbilical_max"]):
        out.append(("warn", "提醒：「孤狼起效距离」不小于「脐带距离上限」，远离队友增伤时会持续掉血。"))
    if m.get("k24_medic_on") and m.get("heal_bullets"):
        out.append(("warn", "提醒：「唯一医生」与「治疗弹」同时开启，全员子弹都会治疗，唯一医生失去专属意义。"))
    if m.get("lives_pool_on") and (int(m.get("k28_solo_start", 1)) > 1 or int(m.get("k28_solo_cap", 2)) > 2):
        out.append(("warn", "提醒：「共享命数池」开启时会覆盖单人多命银行的命数设置。"))
    if int(m.get("k26_weather_cycle", 0)) > 0 and m.get("weather") != "vanilla":
        out.append(("info", "提示：「气候光影轮盘」与「强制天气粒子」同时开启，轮盘会定时切换天气。"))
    if m.get("k23_self_revive_mode") == "ban" and m.get("auto_revive_downed"):
        out.append(("warn", "提醒：「禁止自救」与「倒地自动自救」同时开启，倒地自动自救优先生效。"))
    if m.get("k23_self_revive_mode") == "ban" and not m.get("no_downed") and not m.get("auto_revive_downed"):
        out.append(("warn", "提醒：单人模式下开启「禁止自救」后倒地将无法自行爬起，只能流血阵亡。"))
    if int(m.get("k24_ff_push", 0)) > 0 and (m.get("heal_bullets") or float(m.get("ff_mult", 1.0)) <= 1e-6):
        out.append(("warn", "提醒：「友伤击飞」与「治疗弹」或「关闭友伤」同时开启时，友伤伤害被抵消会影响击飞触发。"))
    if m.get("mix_race_on") and not m.get("mix_patrol_on") and not m.get("mix_alarm_on") and not m.get("mix_genocide_on"):
        out.append(("warn", "提醒：「三族怪物混编」已开启，但巡逻、警报和报复关混编全部关闭，本局不会刷出外族敌人。"))
    out.extend(mc.controls_conflicts(m))
    return out


def detect_conflicts(raw, bindings=None):
    return [msg for _lvl, msg in detect_conflicts_typed(raw, bindings)]


def calc_rating(payload):
    """估算玩法的「难度星级(1~5)」与「混乱度星级(1~5)」，便于分享码挑选与平衡参考。"""
    p = payload if isinstance(payload, dict) else {}
    m = clean_mods(p.get("mods"))
    bs = clean_bindings(p.get("bindings"))
    rules = p.get("rules") or []
    diff = 1.0
    chaos = 1.0

    # 难度加权
    if m.get("no_downed"): diff += 1.0
    if m.get("lives_pool_on") and int(m.get("lives_pool", 4)) <= 2: diff += 1.0
    if m.get("garrison_mode") != "off": diff += 0.8 + (0.4 if m.get("garrison_style") in ("heavy", "boss", "elite") else 0)
    if m.get("boss_on"): diff += 1.0 + (0.5 if m.get("boss_rush") else 0)
    if m.get("mix_race_on"): diff += 0.8 + (0.4 if m.get("mix_wave_style") == "in_wave" else 0)
    if int(m.get("cranked_sec", 0)) > 0: diff += 0.8
    if int(m.get("shark_sec", 0)) > 0: diff += 0.7
    if int(m.get("floor_lava_sec", 0)) > 0: diff += 0.8
    if m.get("corpse_boom") != "off": diff += 0.5
    if int(m.get("death_split", 0)) > 0: diff += 0.7
    if m.get("strat_scramble") or m.get("strat_mistake") != "none": diff += 0.7
    if m.get("jammer_aura") != "off": diff += 0.6
    if m.get("vip_mode") and m.get("vip_on_death") == "wipe": diff += 0.9
    if m.get("juggernaut_mode"): diff -= 0.4
    if m.get("starter_veh") != "none": diff -= 0.4
    if m.get("heal_bullets"): diff -= 0.3

    # 混乱/娱乐度加权
    for k in ("dive_boom_on", "dive_bowling_on", "shotgun_on", "exp_chain", "reload_surprise",
              "hellpod_boom", "vip_mode", "juggernaut_mode", "potato_grow", "enemy_grow_hit"):
        if m.get(k): chaos += 0.6
    if int(m.get("soul_swap_sec", 0)) > 0: chaos += 1.0
    if int(m.get("hot_potato_sec", 0)) > 0: chaos += 1.0
    if int(m.get("strat_roulette_sec", 0)) > 0: chaos += 0.8
    if m.get("cam_spin") != "0": chaos += 0.8
    if m.get("confuse_mode") != "off": chaos += 0.8
    if m.get("p_scale_on") or abs(float(m.get("vip_scale", 1.0)) - 1.0) > 0.1 or abs(float(m.get("guard_scale", 1.0)) - 1.0) > 0.1:
        chaos += 0.6
    if m.get("mix_race_on"): chaos += 1.0
    chaos += min(1.5, len(bs) * 0.25 + len(rules) * 0.2)

    d_stars = max(1, min(5, int(round(diff))))
    c_stars = max(1, min(5, int(round(chaos))))
    return d_stars, c_stars


def clean_mods(raw):
    out = dict(DEFAULT_MODS)
    if not isinstance(raw, dict):
        return out
    for key, m in PARAM_BY_KEY.items():
        if key not in raw:
            continue
        v = raw[key]
        if m.get("control_id") is not None:
            out[key] = mc.snap(m, v)
            continue
        typ = m["type"]
        default = m["default"]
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
            valid = [o[0] for o in m["opts"]]
            out[key] = v if v in valid else default
    return out


def mods_diff(raw):
    m = clean_mods(raw)
    diff = {}
    for key, meta in PARAM_BY_KEY.items():
        v = m[key]
        d = meta["default"]
        if meta["type"] == "f100":
            if abs(float(v) - float(d)) > 1e-6:
                diff[key] = v
        elif v != d:
            diff[key] = v
    # 父开关关闭时清理从属子参数，保持分享码极致精简
    parent_deps = {
        "p_scale_on": ("p_scale", "p_scale_target"),
        "lives_pool_on": ("lives_pool",),
        "shotgun_on": ("shotgun_pellets", "shotgun_dmg"),
        "boss_on": ("boss_trigger", "boss_kills", "boss_interval", "boss_min_diff", "boss_race", "boss_max", "boss_hp", "boss_rush"),
        "mix_race_on": ("mix_races", "mix_patrol_on", "mix_alarm_on", "mix_genocide_on", "mix_ratio", "mix_wave_style"),
        "boots_on": ("boots_dmg_taken",),
        "vip_mode": ("vip_pick", "vip_hp_mult", "vip_scale", "vip_speed_mult", "vip_dmg_mult",
                     "vip_regen", "vip_dive_boom", "vip_on_death", "vip_hud_mark",
                     "guard_scale", "guard_hp_mult", "guard_dmg_mult", "guard_speed_mult",
                     "guard_aura_range", "guard_aura_effect"),
        "juggernaut_mode": ("jugg_scale", "jugg_hp_mult", "jugg_vampire_pct"),
    }
    for parent, children in parent_deps.items():
        if not m.get(parent):
            for ch in children:
                diff.pop(ch, None)
    if int(m.get("hot_potato_sec") or 0) == 0:
        diff.pop("potato_grow", None)
        diff.pop("potato_pass_mode", None)
    if m.get("tod_mode") != "cycle":
        diff.pop("tod_cycle_sec", None)
    # 控件字段不满足 show_if 时从 diff 中移除
    for key, meta in PARAM_BY_KEY.items():
        if meta.get("show_if") and key in diff and not mc.field_visible(meta, m):
            diff.pop(key, None)
    return diff


def card_active(card, state):
    """判断某张特性卡片里是否有任何非默认改动。"""
    diff = mods_diff(state)
    return any(p[1] in diff for p in card["params"])


def format_param_value(meta, v):
    typ = meta["type"]
    if typ == "bool":
        return tr("开") if v else tr("关")
    if typ == "enum":
        return tr(dict(meta["opts"]).get(v, str(v)))
    unit = meta.get("unit")
    if unit == "pct":
        return f"{round(float(v) * 100, 2):g}%"
    if unit == "pct_num":
        return f"{float(v):g}%"
    if unit == "mult":
        return f"{float(v):g}×"
    if unit == "deg":
        return f"{int(round(float(v)))}°"
    if unit == "pt":
        return T("{0} 点", int(round(float(v))))
    if unit in ("s", "sec"):
        return T("{0} 秒", f"{float(v):g}" if typ == "f100" else int(round(float(v))))
    if unit == "min":
        return T("{0} 分钟", int(round(float(v))))
    if unit == "hp_s":
        return f"{int(round(float(v)))} HP/s"
    if unit == "m":
        return f"{float(v):g}m" if typ == "f100" else f"{int(round(float(v)))}m"
    if typ == "f100":
        return f"×{float(v):g}"
    return str(v)


ZERO_MEANS_VANILLA = {"k19_alarm_delay", "k19_spawn_dist", "k19_gen_skip"}
ZERO_MEANS_UNLIMITED = {"k21_need_samples", "k21_need_kills", "k22_kill_limit", "k22_time_limit"}
ZERO_KEEP_NUMERIC = {"marksman_body", "k24_alive_dmg", "k24_down_dmg"}


def format_slider_option(meta, v):
    """格式化滑条单档标签：把 0 = 关闭 / 0 = 原版 / -1 = 不限 清晰展示，不再出现「0 秒 原版」。"""
    key = meta["key"]
    typ = meta["type"]
    default = meta["default"]
    is_def = (abs(float(v) - float(default)) < 1e-6) if typ == "f100" else (v == default)
    if key == "lives_pool" and v == 0:
        return tr("0(零复活)") + ((" " + tr("原版")) if is_def else "")
    if default == -1 and v == -1:
        return tr("不限")
    if is_def and abs(float(v)) < 1e-6:
        if key in ZERO_MEANS_VANILLA:
            return tr("原版")
        if key in ZERO_MEANS_UNLIMITED:
            return tr("不限")
        if key not in ZERO_KEEP_NUMERIC:
            off_txt = tr("关闭")
            return "Off" if off_txt == "off" else off_txt
    txt = format_param_value(meta, v)
    if is_def:
        return txt + " " + tr("原版")
    return txt


def mods_summary_by_cat(raw, cat=None):
    m = clean_mods(raw)
    diff = mods_diff(m)
    if not diff:
        return []
    parts = []
    for ctl in CONTROLS:
        if cat and ctl["cat"] != cat:
            continue
        if not mc.control_active(ctl, m):
            continue
        title = f"{ctl['id']} {tr(ctl['title'])}"
        mp = mc.match_preset(ctl, m)
        if isinstance(mp, dict):
            parts.append(f"{title}:{tr(mp['name'])}")
            continue
        hit = []
        for f in ctl["fields"]:
            key = f["key"]
            if key in diff:
                meta = PARAM_BY_KEY[key]
                v = diff[key]
                if meta["type"] == "bool" and v is True:
                    hit.append(tr(meta["label"]))
                else:
                    hit.append(f"{tr(meta['label'])} {format_param_value(meta, v)}")
        if hit:
            parts.append(f"{title}:{' / '.join(hit[:3])}")
    for card in FEATURE_CARDS:
        if cat and card["cat"] != cat:
            continue
        hit = []
        for p in card["params"]:
            key = p[1]
            if key in diff:
                meta = PARAM_BY_KEY[key]
                v = diff[key]
                if meta["type"] == "bool" and v is True:
                    lbl = meta["label"].replace("开启", "")
                    hit.append(tr(lbl))
                else:
                    hit.append(f"{tr(meta['label'])}:{format_param_value(meta, v)}")
        if hit:
            parts.append(" / ".join(hit[:3]))
    return parts


def mods_command(raw):
    """生成给游戏 Lua 端（data-live.txt 的 mods= 行）的紧凑键值命令。"""
    diff = mods_diff(raw)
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
