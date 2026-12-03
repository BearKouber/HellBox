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
    ("player", "潜兵身体", "#8fd3c1", True, "血量/移速/护甲/无敌 + 体型缩放（可选作用目标）与复活规则"),
    ("action", "动作畸变", "#80cbc4", False, "人肉炸弹鱼跃(magplask)/倒地主武器/搬箱冲刺/换弹赌命/跳包冲击波"),
    ("weapon", "武器与弹道", "#a9bccf", True, "全武器细改 + 万物霰弹/爆炸畸变/连锁殉爆/背刺/末发超伤/治疗弹/命中补给"),
    ("strat", "战备呼叫", "#7fa8e0", True, "蓝/红/绿/载具/黄 5 色页签 + 搓招魔改/空投散射/战备轮盘/禁战备干扰区"),
    ("vehicle", "载具与炮台", "#b5ada0", False, "开局送机甲/炮台敌我不分或叛变/载具强化/永久无人机/地雷连锁"),
    ("enemy", "敌军生态", "#c3a6e0", True, "怪物细改 + 越打越大/精英隐身/受击闪现/延迟尸爆/死亡分裂/永久仇恨"),
    ("spawn", "出怪与任务", "#e3b38c", True, "出怪表 + 任务点驻军/Boss入侵与连战/撤离时长/巡逻警报/任务目标参数"),
    ("squad", "队友与角色", "#f48fb1", False, "VIP总统自由定制(体型/血量/移速/光环/阵亡后果) + 护卫 + 膨胀山芋 + 玩家大魔王 + 血量链接"),
    ("world", "世界与生存", "#64b5f6", False, "时间流速/昼夜循环/天气粒子/怒火攻心/鲨鱼模式/地板岩浆/样本黑市"),
    ("sense", "信息与感官", "#90a4ae", False, "盲区硬核HUD/镜头距离俯角自转/光能精神反转/周期停电/鬼城/侦察兵"),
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
    {
        "id": "shared_lives",
        "cat": "player",
        "sub": "复活与命数",
        "title": "一命共享池 / 硬核复活规则",
        "desc": "限制全队共享增援次数，或取消倒地直接一击必杀。",
        "scope": "self",
        "tags": "fuhuo ming yiming yijibisha lives respawn 复活 命数 一击必杀",
        "params": [
            (102, "lives_pool_on", "bool", False, "开启共享命数池", None, "全队共享固定增援次数，用完无法再复活。"),
            (103, "lives_pool", "int", 4, "初始共享命数", [0, 1, 2, 4, 6, 10, 15], "0 = 零复活一命通关！"),
            (104, "no_downed", "bool", False, "一击必杀（跳过倒地）", None, "血量归零不再进入倒地状态，直接阵亡。"),
            (105, "auto_revive_downed", "bool", False, "倒地自动自救", None, "倒地后无需连打按键，数秒后自动爬起。", True),
        ],
    },

    # ==================== 2. 动作畸变 ====================
    {
        "id": "dive_magplask",
        "master": "dive_boom_on",
        "cat": "action",
        "sub": "鱼跃畸变",
        "title": "人肉炸弹鱼跃（官方隐藏 magplask）",
        "desc": "解锁源码内隐藏机制：每次鱼跃扑地瞬间引发爆炸冲击波！",
        "scope": "self",
        "tags": "yuyue baozha magplask dive boom 鱼跃 爆炸 人肉炸弹 肚皮砸地",
        "params": [
            (150, "dive_boom_on", "bool", False, "开启鱼跃落地爆炸", None, "每次鱼跃落地触发原生 ExplosionManager 爆炸冲击波。"),
            (151, "dive_boom_dmg", "int", 350, "爆炸伤害", [150, 350, 600, 1000, 1800], "鱼跃落地冲击波的核心伤害。"),
            (152, "dive_boom_rad", "f100", 5.0, "爆炸半径（米）", [3.0, 5.0, 8.0, 12.0], "冲击波影响半径。"),
            (153, "dive_boom_cd", "int", 2, "触发冷却（秒）", [0, 1, 2, 4, 8], "防止连续鱼跃无限引爆的冷却时间。", True),
            (154, "dive_boom_self", "bool", False, "爆炸伤害自己", None, "勾选后鱼跃自爆会炸伤自己（真·自爆特快）。", True),
        ],
    },
    {
        "id": "dive_bowling",
        "master": "dive_bowling_on",
        "cat": "action",
        "sub": "鱼跃畸变",
        "title": "鱼跃保龄球 & 超远飞扑",
        "desc": "大幅强化鱼跃距离，扑击路径直接撞飞沿途敌人。",
        "scope": "self",
        "tags": "baolingqiu feipu dive bowling 鱼跃 保龄球 飞扑",
        "params": [
            (155, "dive_bowling_on", "bool", False, "开启鱼跃保龄球", None, "鱼跃撞击沿途敌人施加击倒/击飞。"),
            (156, "dive_dist_mult", "f100", 1.5, "鱼跃速度倍率", [1.0, 1.5, 2.0, 3.0], "鱼跃初速度与飞扑距离倍率。"),
        ],
    },
    {
        "id": "downed_primary",
        "cat": "action",
        "sub": "倒地与搬运",
        "title": "倒地主武器 & 快递冲刺",
        "desc": "倒地时允许继续使用主武器，或搬运黑匣子/炮弹时直接冲刺。",
        "scope": "self",
        "tags": "daodi banxiang kuaidi carry downed 倒地 主武器 搬箱 快递 冲刺",
        "params": [
            (157, "downed_primary", "bool", False, "倒地允许开主武器", None, "暂不可用：原版 3 个倒地状态均硬编码限制副武器且无双手倒地开火动画。"),
            (158, "carry_sprint", "bool", False, "快递冲刺（搬箱不减速）", None, "搬运黑匣子/哑弹时解除减速并允许高速奔跑。"),
        ],
    },
    {
        "id": "reload_gamble",
        "cat": "action",
        "sub": "换弹与跳包",
        "title": "换弹即赌命 & 跳包冲击波",
        "desc": "战术换弹强制丢弃弹匣剩余子弹，或给跳包赋予无限连跳与落地冲击。",
        "scope": "self",
        "tags": "huandan tiaobao reload jump 换弹 丢子弹 跳包 冲击波",
        "params": [
            (159, "reload_waste_mag", "bool", False, "换弹丢弃剩余弹药", None, "非空仓换弹时直接浪费掉当前弹匣未打完的子弹（拟真硬核）。"),
            (160, "jump_inf", "bool", False, "跳包无限充能", None, "喷气跳包冷却归零，空中落地立刻可再跳。"),
            (161, "jump_slam", "bool", False, "跳包落地冲击波", None, "跳包着陆瞬间在脚下触发震荡爆炸。", True),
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
    {
        "id": "special_hits",
        "cat": "weapon",
        "sub": "特殊命中",
        "title": "末发超伤 / 背刺暴击 / 治疗弹 / 血换弹",
        "desc": "彻底改写枪械输出逻辑：弹匣最后一发爆伤、打队友变治疗、空弹扣血开火。",
        "scope": "self",
        "tags": "mofa beici zhiliaodan xuehuandan crit heal 末发 背刺 治疗弹 弹药即生命",
        "params": [
            (206, "last_round_mult", "f100", 1.0, "弹匣最后一发伤害倍率", [1.0, 2.0, 3.0, 5.0, 10.0], "仅剩最后 1 发子弹时触发毁灭级增伤。"),
            (207, "backstab_mult", "f100", 1.0, "背刺增伤倍率", [1.0, 1.5, 2.0, 3.0], "从敌人背后命中时额外放大伤害。"),
            (208, "heal_bullets", "bool", False, "治疗弹（打队友回血）", None, "友军伤害反转为治疗：拿枪扫射队友帮他回血！"),
            (209, "ammo_is_hp", "bool", False, "弹药即生命", None, "弹匣打空后继续开火会消耗自身生命值代替子弹。", True),
            (210, "laser_no_heat", "bool", False, "激光武器永不过热", None, "所有光束/激光武器热量锁定为 0。", True),
            (211, "laser_overheat_boom", "bool", False, "激光过热自爆", None, "激光武器一旦过热立刻在自身引发爆炸。", True),
        ],
    },
    {
        "id": "classic_gun_mods",
        "cat": "weapon",
        "sub": "经典玩法机制",
        "title": "命中补给 / 精确打击 / 换弹惊喜 / 副武器军刀",
        "desc": "参数化的经典试炼场枪械规则，可自由调弹匣、弱点与非弱点伤害。",
        "scope": "self",
        "tags": "mingzhongbuji jingquedaji huandanjingxi jundao 命中补给 精确打击 换弹惊喜 军刀",
        "params": [
            (212, "hit_ammo_on", "bool", False, "开启命中补给", None, "命中敌人回子弹或击杀回满弹匣。"),
            (213, "hit_ammo_mode", "enum", "vanilla", "回弹方式", [("vanilla", "原版命中回弹"), ("kill_refill", "击杀回满弹匣")], "选择回弹触发方式。"),
            (214, "hit_ammo_mag", "f100", 0.5, "弹匣容量倍率", [0.25, 0.5, 0.75, 1.0, 1.5, 2.0], "原版命中补给为 0.5×。", True),
            (215, "marksman_on", "bool", False, "开启精确打击", None, "强化弱点伤害并控制非弱点伤害。"),
            (216, "marksman_crit", "f100", 2.0, "弱点伤害倍率", [1.5, 2.0, 3.0, 5.0], "击中弱点时的倍率。", True),
            (217, "marksman_body", "f100", 0.0, "非弱点伤害比例", [0.0, 0.25, 0.5, 1.0], "0 = 仅弱点有伤。", True),
            (218, "reload_surprise", "bool", False, "开启换弹惊喜", None, "每次换弹随机换一把新枪。"),
            (219, "sidearm_saber", "bool", False, "副武器替换为军刀", None, "把副武器格强制替换成近战军刀。"),
        ],
    },

    # ==================== 4. 战备呼叫 ====================
    {
        "id": "strat_input_chaos",
        "cat": "strat",
        "sub": "搓招魔改",
        "title": "搓招魔改（走动搓招 / 打乱指令 / 按错惩罚）",
        "desc": "支持一边走动一边搓招，或者每局打乱指令、按错一步扣血或招来巡逻！",
        "scope": "self",
        "tags": "cuozhao zhiling stratagem input 搓招 打乱 按错 走动",
        "params": [
            (300, "strat_move_input", "bool", False, "允许走动中搓招", None, "搓战备指令时不再原地罚站，可慢走躲怪。"),
            (301, "strat_scramble", "bool", False, "每局随机打乱搓招码", None, "所有战备的方向序列每局重新洗牌，肌肉记忆彻底作废！"),
            (302, "strat_mistake", "enum", "none", "搓招按错惩罚",
             [("none", "无惩罚（原版）"), ("hurt", "按错扣 20 血"), ("boom", "按错原地炸自己"), ("patrol", "按错招来一队巡逻")],
             "手残党噩梦：输错一个方向立刻触发惩罚。"),
        ],
    },
    {
        "id": "strat_drop_chaos",
        "cat": "strat",
        "sub": "空投、轮盘与干扰",
        "title": "空投仓砸击×5 / 呼叫散射 / 战备轮盘 / 禁战备光环",
        "desc": "空投砸地小型核爆、战备落点随机偏移、定时重洗战备、或让 Boss/任务点自带禁战备圈！",
        "scope": "self",
        "tags": "kongtou lunpan jammer drop emp 空投 散射 轮盘 干扰 禁战备",
        "params": [
            (303, "hellpod_boom", "bool", False, "空投仓落地小型核爆", None, "任何空投仓砸地瞬间附带大范围冲击波。"),
            (304, "strat_scatter", "int", 0, "战备落点随机偏移（米）", [0, 5, 10, 16, 25], "战备落地前随机偏离信标位置（天命轰炸）。"),
            (305, "strat_roulette_sec", "int", 0, "战备轮盘间隔（秒，0=关）", [0, 30, 60, 90, 120], "每隔 N 秒随机重洗玩家手上的 4 格战备。"),
            (306, "jammer_aura", "enum", "off", "禁战备干扰光环",
             [("off", "关闭"), ("boss", "Boss 周围 22m 禁战备"), ("objective", "任务点周围 15m 禁战备"), ("both", "Boss 与任务点双禁")],
             "基于原生 StratagemsDisabledArea 逻辑，在目标周围形成无法呼叫战备的盲区。"),
            (307, "drop_on", "bool", False, "开启周期随机空投", None, "每隔固定时间在活着的队友身边自动空投战备。"),
            (308, "drop_interval", "int", 20, "空投间隔（秒）", [5, 10, 15, 20, 30, 45], "两次空投间隔。", True),
            (309, "drop_pool", "enum", "red", "空投掉落池",
             [("red", "全部红色进攻"), ("blue", "全部蓝色补给"), ("green", "全部绿色防御"), ("mixed", "红/蓝/绿混合")], "空投抽取池。", True),
            (310, "emp_on", "bool", False, "开启周期电磁干扰（EMP）", None, "周期性触发全队 EMP 禁战备。"),
            (311, "emp_interval", "int", 55, "EMP 间隔（秒）", [25, 40, 55, 75, 100], "两次 EMP 间隔。", True),
        ],
    },

    # ==================== 5. 载具与炮台 ====================
    {
        "id": "vehicle_starter",
        "cat": "vehicle",
        "sub": "机甲与载具",
        "title": "开局空投载具 & 载具强化",
        "desc": "落地即送一台指定机甲/战车，支持无限弹药、高速飙车与载具自回血！",
        "scope": "self",
        "tags": "jijia zaiju mech vehicle 机甲 载具 坦克 无限弹 飙车",
        "params": [
            (350, "starter_veh", "enum", "none", "开局空投赠送载具",
             [("none", "不赠送"), ("walker", "践踏者机甲"), ("obsidian", "黑曜石机甲"), ("lumberer", "伐木工机甲"), ("apc", "装甲运兵车"), ("hav", "重型坦克 HAV"), ("bike", "摩托车")],
             "进图 5 秒后在队首自动空投一台指定载具。"),
            (351, "veh_speed_mult", "f100", 1.0, "全载具移速倍率", [0.75, 1.0, 1.35, 1.75, 2.5], "让装甲车/机甲健步如飞。"),
            (352, "veh_regen", "bool", False, "载具脱战自动回血", None, "载具/机甲缓慢自动修复装甲。"),
            (353, "veh_inf_ammo", "bool", False, "载具/机甲无限弹药", None, "机甲和载具车载武器不再耗尽弹药。", True),
        ],
    },
    {
        "id": "turret_drone_mine",
        "cat": "vehicle",
        "sub": "炮台、无人机与地雷",
        "title": "智能防友伤炮台 / 永久护卫犬 / 超级地雷",
        "desc": "改写防线与辅助装备：炮台防误伤队友、地雷不炸队友，或开局全员白嫖护卫犬。",
        "scope": "self",
        "tags": "paotai wurenji dilei turret drone mine 炮台 叛变 无人机 护卫犬 地雷",
        "params": [
            (354, "turret_mode", "enum", "vanilla", "炮台敌我识别模式",
             [("vanilla", "原版"), ("safe", "智能停火（尽量不误伤队友）"), ("rogue", "叛变炮台（暂不可用）")],
             "控制炮台防误伤；叛变模式因原版无动态改阵营机制暂不可用。"),
            (355, "free_drone", "enum", "none", "开局全员自带无人机",
             [("none", "无"), ("guard_dog", "护卫犬（自动打怪）"), ("angel", "天使（自动奶人）"), ("uav", "蜜蜂（雷达侦察）")],
             "不占背包格，开局赠送无人机支援。"),
            (356, "mine_safe", "bool", False, "地雷不炸队友", None, "己方反步兵/反坦克地雷只对敌军触发。", True),
        ],
    },

    # ==================== 6. 敌军生态 ====================
    {
        "id": "enemy_mutations",
        "cat": "enemy",
        "sub": "敌军异变（缩放/隐身/闪现）",
        "title": "巨物时代 / 越打越大 / 精英隐身 / 受击闪现",
        "desc": "利用 ScaleManager 与 CloakingComponent 赋予敌军科幻级变异特性！",
        "scope": "self",
        "tags": "juwu bianyi yinshen shanxian scale cloak blink 巨物 变大 隐身 闪现 变异",
        "params": [
            (400, "enemy_scale", "f100", 1.0, "敌军基础体型倍率", [0.5, 0.75, 1.0, 1.35, 1.75, 2.5], "0.5× 迷你怪群 ~ 2.5× 进击的泰坦怪。"),
            (401, "enemy_grow_hit", "bool", False, "越打越大（残血狂暴膨胀）", None, "敌人受伤或存活越久，体型与伤害逐步膨胀！"),
            (402, "enemy_cloak", "enum", "off", "隐身怪潮",
             [("off", "原版"), ("elites", "仅精英/重甲隐身"), ("all", "全体敌人隐身")],
             "暂不可用：原版仅 5 种天生隐身轻怪带 cloaking 组件，重甲与生化人无此组件。"),
            (403, "enemy_blink_pct", "int", 0, "受击闪现概率（%）", [0, 10, 20, 35, 50], "敌人挨打时有概率瞬间闪现位移。"),
        ],
    },
    {
        "id": "enemy_death_chaos",
        "cat": "enemy",
        "sub": "尸爆、分裂与仇恨",
        "title": "延迟尸爆 / 死亡分裂 / 永久全图仇恨 / 密集怪潮",
        "desc": "房主生效（野人同玩）：怪死后原地自爆或分裂出小怪，或出生即全图死追到底！",
        "scope": "team",
        "tags": "shibao fenlie chouhen dense split corpse 尸爆 分裂 仇恨 密集",
        "params": [
            (404, "corpse_boom", "enum", "off", "死亡尸爆",
             [("off", "关闭"), ("small", "全员死后小型爆炸"), ("heavy", "仅重甲/精英死后大爆炸"), ("poison", "死后释放剧毒毒云")],
             "敌人阵亡后原地引爆或留下毒区，贴脸近战高危！"),
            (405, "death_split", "int", 0, "重甲死亡分裂小怪数", [0, 2, 3, 4, 6], "大型敌人阵亡后原地分裂出 N 只同阵营小怪（防递归，仅分裂 1 层）。"),
            (406, "perma_aggro", "bool", False, "永久全图仇恨", None, "暂不可用：原版巡逻警报仅影响未接战巡逻队，无法令全图已交战敌人持续索敌。"),
            (407, "enemy_dense", "bool", False, "敌人可更密集扎堆", None, "缩小群体排斥半径，允许恐怖怪海压境。"),
        ],
    },

    # ==================== 7. 出怪与任务 ====================
    {
        "id": "obj_garrison",
        "cat": "spawn",
        "sub": "任务点驻军",
        "title": "任务点重兵驻守",
        "desc": "让地图上每个任务点都有一堆重兵把守（接近伏击或开局满驻），野人无缝同玩！",
        "scope": "team",
        "tags": "zhujun renwudian fujie garrison objective 任务点 驻军 伏击 守军",
        "params": [
            (500, "garrison_mode", "enum", "off", "驻军方式",
             [("off", "原版（无额外驻军）"), ("approach", "接近任务点伏击"), ("start", "开局全部任务点满驻")],
             "控制任务点守军的出现时机。"),
            (501, "garrison_count", "int", 12, "每点守军人数", [4, 6, 8, 12, 16, 20, 30], "每个任务点周围额外刷出的敌军数。"),
            (502, "garrison_style", "enum", "mixed", "守军兵种配置",
             [("mixed", "常规混编"), ("heavy", "重甲精锐"), ("rush", "高速突袭（狗/跳虫/猎手）"), ("boss", "含阵营 Boss 镇守")],
             "定制任务点守军的兵种风格。"),
            (503, "garrison_radius", "int", 28, "接近触发半径（米）", [15, 22, 28, 36, 48], "接近伏击模式下的警戒半径。", True),
        ],
    },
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
             [("match", "当前地图阵营"), ("random", "随机三族 Boss"), ("bugs", "虫王"), ("cyborgs", "攻城机甲"), ("illuminates", "大眼")], "指定或随机阵营 Boss。"),
            (510, "boss_max", "int", 1, "同场上限", [1, 2, 3], "同时存活的 Boss 上限。", True),
            (511, "boss_hp", "f100", 1.0, "Boss 血量倍率", [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0], "独立缩放 Boss 血量。", True),
            (512, "boss_rush", "bool", False, "Boss Rush 模式（杀完立刻刷下一只）", None, "击杀一只 Boss 后自动补给并立即召唤下一只！", True),
        ],
    },
    {
        "id": "mission_pacing",
        "cat": "spawn",
        "sub": "撤离、占点与生态",
        "title": "撤离倒计时 / 占点速度 / 巡逻警报 / 追杀距离",
        "desc": "自由拉长或缩短撤离时间（15s~240s）、占点速度、巡逻密度与脱战清理距离。",
        "scope": "team",
        "tags": "cheli zhandian xunluo jingbao extract patrol wave 撤离 占点 巡逻 警报 脱战",
        "params": [
            (513, "extract_time", "int", 90, "撤离倒计时（秒）", [15, 30, 45, 60, 90, 120, 150, 240], "原版 90 秒；15s 极速撤离 / 240s 地狱死守。"),
            (514, "obj_hold_speed", "f100", 1.0, "占点/防守速度倍率", [0.5, 0.75, 1.0, 1.5, 2.0, 3.0], "升旗、防空、发射台进度速度。"),
            (515, "patrol_freq", "f100", 1.0, "巡逻刷新间隔倍率", [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0], "越小巡逻队刷得越勤。"),
            (516, "patrol_max", "f100", 1.0, "巡逻最大支数倍率", [0.5, 1.0, 1.5, 2.0, 3.0, 4.0], "同时活跃巡逻队上限倍率。", True),
            (517, "wave_speed", "f100", 1.0, "警报波次间隔倍率", [0.25, 0.5, 0.75, 1.0, 1.5, 2.0], "警报增援波次节奏。", True),
            (518, "despawn_dist", "int", 40, "敌人远离清理距离（米）", [25, 40, 60, 80, 120, 200], "原版 40m；200m = 甩不掉追杀到底。", True),
            (519, "sample_reveal", "bool", False, "全图样本显形（免蜜蜂）", None, "小地图直接显示全部研究样本位置。", True),
        ],
    },

    # ==================== 8. 队友羁绊 ====================
    {
        "id": "squad_bond",
        "cat": "squad",
        "sub": "生命链接与距离惩罚",
        "title": "血量链接 / 社交距离电击 / 脐带惩罚",
        "desc": "开黑神级整活：伤害全队平摊、靠太近掉血、离太远掉血（组合出精准甜蜜区间）！",
        "scope": "self",
        "tags": "xueliang lianjie shejiao qidai link distance 血量链接 社交距离 脐带 队友",
        "params": [
            (600, "hp_link", "enum", "off", "血量链接模式",
             [("off", "关闭"), ("share", "伤害均摊（一人挨打全队分摊）"), ("soul", "命运共同体（一人阵亡全队重伤）")],
             "将全队生命绑在一起，考验终极配合！"),
            (601, "social_dist_min", "int", 0, "社交距离下限（米，0=关）", [0, 3, 5, 7, 10], "两名队友距离小于该值时持续静电减速并掉血。"),
            (602, "umbilical_max", "int", 0, "脐带距离上限（米，0=关）", [0, 8, 12, 16, 22], "远离最近队友超过该距离时持续掉血。"),
        ],
    },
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
            (617, "vip_on_death", "enum", "penalize", "VIP 阵亡后果",
             [("penalize", "全队重伤 + 原地爆炸"), ("wipe", "全队直接团灭！"),
              ("transfer", "王权交接（最近护卫继位）"), ("boss", "立刻召唤 Boss 惩罚"), ("lose_life", "额外扣除 2 条共享命")],
             "自定义 VIP 倒下后触发的戏剧性后果。"),
            (618, "vip_aggro", "bool", False, "VIP 仇恨磁铁", None, "暂不可用：原版巡逻警报无法令已交战敌人优先转火 VIP。", True),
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
        "title": "灵魂乱换 / 膨胀山芋 / 玩家大魔王 / 以牙还牙 / 友伤",
        "desc": "派对核弹：定时互换站位、越快炸越大的膨胀山芋、或选出 1 人变身超高血量吸血大魔王！",
        "scope": "self",
        "tags": "linghun huhuan shanyu damowang juggernaut yiyahuanya swap potato 灵魂乱换 烫手山芋 大魔王 暴君 以牙还牙 友伤",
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
            (606, "wga_on", "bool", False, "开启以牙还牙", None, "打中队友的伤害同样反弹给自己。"),
            (607, "ff_mult", "f100", 1.0, "友军伤害倍率", [0.0, 0.25, 0.5, 1.0, 1.5, 2.0, 3.0], "0 = 免友伤；3 = 擦枪即死。"),
        ],
    },

    # ==================== 9. 世界与生存 ====================
    {
        "id": "time_control",
        "cat": "world",
        "sub": "时间与昼夜天气",
        "title": "时间流速 / 实时昼夜循环 / 跨星球强制天气",
        "desc": "改写引擎原生 TIME_SCALE、平滑过渡黎明→白天→黄昏→夜晚、跨星球强加暴风雪/夜雨！",
        "scope": "self",
        "tags": "shijian zhouye tianqi time day night weather 时间 流速 昼夜 天气 暴风雪",
        "params": [
            (700, "time_scale", "f100", 1.0, "全局时间流速", [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], "直接改变物理、弹道、AI 与冷却的全局流速。"),
            (701, "time_mode", "enum", "fixed", "时间变化模式",
             [("fixed", "固定倍速"), ("ramp", "渐进加速（越打越快）"), ("wave", "波浪变速（快慢交替）")], "动态时间波动曲线。"),
            (702, "tod_mode", "enum", "vanilla", "地图昼夜模式",
             [("vanilla", "原版时段"), ("dawn", "固定黎明"), ("day", "固定白天"), ("dusk", "固定黄昏"),
              ("night", "固定夜晚"), ("ghost_town", "固定鬼城"), ("cycle", "实时昼夜循环")], "锁定时间段或实时昼夜交替。"),
            (703, "tod_cycle_sec", "int", 120, "昼夜一整天周期（秒）", [40, 60, 90, 120, 180, 300], "实时昼夜循环一圈时长。", True),
            (704, "weather", "enum", "vanilla", "强制天气粒子",
             [("vanilla", "原版天气"), ("clear", "强制晴朗"), ("blizzard", "暴风雪"), ("snow", "飘雪"),
              ("rain", "森林夜雨"), ("embers", "火山余烬"), ("sandstorm", "沙漠风沙")], "跨星球加载镜头天气粒子。"),
        ],
    },
    {
        "id": "ghost_lights",
        "cat": "world",
        "sub": "鬼城灯光（仅开发者工坊）",
        "title": "鬼城三盏灯开关与亮度",
        "desc": "调整鬼城模式下的无人机探照灯、战备信标补光与载具车灯（普通玩家固定默认值，房主广播给全队）。",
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
        "sub": "地形、火毒与经济成长",
        "title": "地形阻力 / 火毒强化 / 杀敌爆装 / 样本黑市",
        "desc": "全员免费雪地靴或泥潭陷脚、杀重甲随机掉支援武器、捡样本直接换全队补给！",
        "scope": "self",
        "tags": "dixing huodu baozhuang heishi terrain sample loot 地形 减速 火毒 爆装 样本",
        "params": [
            (709, "terrain_slow", "f100", 1.0, "雪地/深水减速倍率", [0.0, 0.5, 1.0, 1.4, 1.8], "0 = 全员免费全地形军靴。"),
            (710, "carry_slow", "f100", 1.0, "搬箱负重减速倍率", [0.0, 0.5, 1.0, 2.0], "0 = 搬箱健步如飞。"),
            (711, "status_mult", "f100", 1.0, "火/毒状态伤害时长倍率", [0.5, 1.0, 1.5, 2.0, 3.0, 4.0], "燃烧与毒素威力缩放。"),
            (712, "kill_loot_pct", "int", 0, "杀重甲掉落补给/武器概率（%）", [0, 15, 30, 50, 100], "击杀大型敌人时在原地空投补给或随机支援武器。"),
            (713, "sample_shop", "bool", False, "样本黑市（每捡 3 样本全队回满+减CD）", None, "把研究样本变成局内即时战力补给！"),
        ],
    },

    # ==================== 10. 信息与感官 ====================
    {
        "id": "hardcore_hud",
        "cat": "sense",
        "sub": "信息战与硬核拟真",
        "title": "盲区生存（隐藏地图 / 雷达 / 血条 / 准星）",
        "desc": "关闭关键战场情报 UI，打造极度紧张的沉浸拟真硬核模式！",
        "scope": "self",
        "tags": "mangqu hud ditv leida xuetiao hardcore 盲区 隐藏 地图 雷达 血条 拟真",
        "params": [
            (800, "hud_no_map", "bool", False, "禁用战术小地图", None, "暂不可用：原版 Hud 不存在按玩家禁地图字段。"),
            (801, "hud_minimal", "bool", False, "极简盲打模式（隐藏血条与弹药提示）", None, "暂不可用：原版 Hud 不支持仅隐藏血条与弹药（self.hidden 会连插件与回放 UI 一并隐藏）。"),
        ],
    },
    {
        "id": "camera_mind",
        "cat": "sense",
        "sub": "镜头畸变、精神反转与停电",
        "title": "镜头距离与俯角 / 视角自转 / 精神反转 / 周期停电 / 侦察兵",
        "desc": "贴身压迫或 30m 上帝视角、电影低俯角、视角缓慢旋转、周期停电与光能按键反转！",
        "scope": "self",
        "tags": "jingtou shijiao jingshen tingdian zhenchabing camera confuse blackout 镜头 距离 俯角 旋转 精神反转 停电 侦察兵",
        "params": [
            (802, "cam_dist", "int", 17, "镜头高度距离（米）", [11, 14, 17, 21, 25, 30], "原版 17m；11m 贴身压迫 / 30m 上帝视角。"),
            (803, "cam_angle", "int", 65, "镜头俯仰角（度）", [35, 45, 55, 65, 78, 88], "原版 65°；35° 电影斜视角 / 88° 纯顶视平面！"),
            (804, "cam_spin", "enum", "0", "镜头旋转视角",
             [("0", "0° 原版"), ("90", "90° 侧视"), ("180", "180° 上下颠倒"), ("spin", "缓慢自转（眩晕挑战）")], "旋转整个战场朝向。"),
            (805, "confuse_mode", "enum", "off", "精神反转模式",
             [("off", "关闭"), ("periodic", "周期反转（每45秒反转10秒）"), ("always", "全程按键反转"), ("strat_only", "仅搓招方向反转")],
             "复用光能者原生精神混乱状态。"),
            (806, "blackout_interval", "int", 0, "周期停电间隔（秒，0=关）", [0, 30, 45, 60, 90], "每隔 N 秒全图陷入 15 秒鬼城停电！"),
            (807, "boots_on", "bool", False, "开启侦察兵（心肺+受伤缩放）", None, "无限冲刺体力，同时自定义受伤倍率。"),
            (808, "boots_dmg_taken", "f100", 1.5, "侦察兵受击倍率", [0.5, 1.0, 1.5, 2.0, 3.0], "侦察兵状态下承受伤害倍率。", True),
        ],
    },
]

# 暂不可用项清单（保留永久 ID 与枚举下标以兼容旧分享码，UI 禁选并从随机池与官方预设排除）
UNAVAILABLE_KEYS = {
    "downed_primary",
    "enemy_cloak",
    "perma_aggro",
    "vip_aggro",
    "hud_no_map",
    "hud_minimal",
}
UNAVAILABLE_ENUMS = {
    "turret_mode": {"rogue"},
}
UNAVAILABLE_BIND_EFFECTS = {"cloak"}


def is_param_unavailable(key):
    return key in UNAVAILABLE_KEYS


def is_enum_val_unavailable(key, val):
    return val in UNAVAILABLE_ENUMS.get(key, ())


def is_bind_effect_unavailable(eff):
    return eff in UNAVAILABLE_BIND_EFFECTS


# 单参数级作用域覆盖（区分纯房主共享 team / 需多人拓展 multi / 客户端本地 self）
PARAM_SCOPE_OVERRIDE = {
    "drop_on": "team", "drop_interval": "team", "drop_pool": "team",
    "emp_on": "team", "emp_interval": "team",
    "starter_veh": "team", "veh_regen": "team", "free_drone": "team",
    "kill_loot_pct": "team",
    "sample_reveal": "self",
}

# 索引表：pid -> param_meta, key -> param_meta
PARAM_BY_ID = {}
PARAM_BY_KEY = {}
CARD_BY_ID = {}
CARDS_BY_CAT = {c[0]: [] for c in CATEGORIES}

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
            "unavailable": key in UNAVAILABLE_KEYS,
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
    (16, "cloak", "光学隐身", "int", 1, [1], "enemy", ""),
    (17, "blink_pct", "受击闪现概率", "int", 25, [15, 25, 40, 60], "enemy", "%"),
]
BIND_EFFECT_BY_ID = {r[0]: r for r in BIND_EFFECTS}
BIND_EFFECT_BY_KEY = {r[1]: r for r in BIND_EFFECTS}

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

    if m.get("no_downed") and m.get("downed_primary"):
        out.append(("error", "冲突：「一击必杀（跳过倒地）」开启后不会进入倒地状态，「倒地主武器」将不会触发。"))
    if m.get("no_downed") and m.get("auto_revive_downed"):
        out.append(("error", "冲突：「一击必杀（跳过倒地）」开启后不会进入倒地状态，「倒地自动自救」将不会触发。"))
    if m.get("death_split", 0) >= 4 and m.get("corpse_boom") != "off" and m.get("garrison_count", 0) >= 20:
        out.append(("warn", "性能提醒：高数量驻军 + 死亡分裂 + 尸爆同时开启非常激烈（引擎已内置 55 怪硬上限与每帧 4 爆护栏防崩）。"))
    if m.get("vip_mode") and m.get("vip_on_death") == "wipe" and float(m.get("vip_hp_mult", 3.0)) <= 0.5:
        out.append(("warn", "极难提醒：VIP 设为「阵亡即团灭」且血量 ≤0.5×，强烈建议搭配「护卫替伤光环」或给 VIP 加移速！"))
    if m.get("vip_mode") and int(m.get("hot_potato_sec", 0)) > 0 and m.get("vip_on_death") == "wipe":
        out.append(("warn", "高危派对：烫手山芋可能抽中 VIP，若来不及甩锅会直接触发团灭！"))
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
    diff_now = mods_diff(m)
    unavail_names = []
    for k, v in diff_now.items():
        if is_param_unavailable(k) or is_enum_val_unavailable(k, v):
            unavail_names.append(tr(PARAM_BY_KEY[k]["label"]))
    for b in bs:
        if is_bind_effect_unavailable(b["effect"]):
            unavail_names.append(T("合体:{0}", tr(BIND_EFFECT_BY_KEY[b["effect"]][2])))
    if unavail_names:
        out.append(("warn", T("暂不可用提醒：{0} 受原版引擎限制当前暂不可用，局内将安全跳过。", tr("、").join(dict.fromkeys(unavail_names)))))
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
    if m.get("garrison_mode") != "off": diff += 0.8 + (0.4 if m.get("garrison_style") in ("heavy", "boss") else 0)
    if m.get("boss_on"): diff += 1.0 + (0.5 if m.get("boss_rush") else 0)
    if int(m.get("cranked_sec", 0)) > 0: diff += 0.8
    if int(m.get("shark_sec", 0)) > 0: diff += 0.7
    if int(m.get("floor_lava_sec", 0)) > 0: diff += 0.8
    if m.get("corpse_boom") != "off": diff += 0.5
    if int(m.get("death_split", 0)) > 0: diff += 0.7
    if m.get("enemy_cloak") != "off": diff += 0.6
    if m.get("strat_scramble") or m.get("strat_mistake") != "none": diff += 0.7
    if m.get("jammer_aura") != "off": diff += 0.6
    if m.get("vip_mode") and m.get("vip_on_death") == "wipe": diff += 0.9
    if m.get("hud_no_map") or m.get("hud_minimal"): diff += 0.5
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
        "dive_boom_on": ("dive_boom_dmg", "dive_boom_rad", "dive_boom_cd", "dive_boom_self"),
        "dive_bowling_on": ("dive_dist_mult",),
        "shotgun_on": ("shotgun_pellets", "shotgun_dmg"),
        "hit_ammo_on": ("hit_ammo_mode", "hit_ammo_mag"),
        "marksman_on": ("marksman_crit", "marksman_body"),
        "drop_on": ("drop_interval", "drop_pool"),
        "emp_on": ("emp_interval",),
        "boss_on": ("boss_trigger", "boss_kills", "boss_interval", "boss_min_diff", "boss_race", "boss_max", "boss_hp", "boss_rush"),
        "boots_on": ("boots_dmg_taken",),
        "vip_mode": ("vip_pick", "vip_hp_mult", "vip_scale", "vip_speed_mult", "vip_dmg_mult",
                     "vip_regen", "vip_dive_boom", "vip_on_death", "vip_aggro", "vip_hud_mark",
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
    if m.get("garrison_mode") == "off":
        for ch in ("garrison_count", "garrison_style", "garrison_radius"):
            diff.pop(ch, None)
    if m.get("tod_mode") != "cycle":
        diff.pop("tod_cycle_sec", None)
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
    if typ == "f100":
        return f"×{float(v):g}"
    return str(v)


def mods_summary_by_cat(raw, cat=None):
    diff = mods_diff(raw)
    if not diff:
        return []
    parts = []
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
