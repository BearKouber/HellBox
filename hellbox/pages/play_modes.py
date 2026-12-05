"""
「玩法」页的数据：训练场的目标、装备规则、场上事件，哪些组合游戏不允许，以及和游戏之间的通信格式。
"""
import json
import os
import random
import uuid

import places
import private_overlay
import safe_write

HB_DIR = places.HB_DIR
PLAY = os.path.join(HB_DIR, "play.txt")
STATUS = os.path.join(HB_DIR, "play-status.txt")

CHALLENGES = [
    ("exterminate_determined_by_enemy", "歼灭", "把指定的敌人清掉。"),
    ("survivors", "护送幸存者", "把幸存者带到撤离点。"),
    ("activate_sam_site", "启动防空装置", "启动地图上的防空导弹站。"),
    ("active_and_defend_launchpad", "防守火箭发射台", "启动发射台并守到发射。"),
    ("undetonated_shells", "拆除哑弹", "找到没爆的炮弹拆掉。"),
    ("assasinate_determined_by_enemy", "暗杀", "干掉指定的目标。"),
    ("secure_flagpost", "升旗", "占住旗杆守一段时间。"),
    ("single_point_fortify", "报复", "守一个点打一波波敌人，像报复关。只有困难难度能选。"),
]

CONDITIONS = [
    ("reload_surprise", "weapon_expertise", "换弹惊喜", "每次换弹，手里的枪随机换成另一把。", "self"),
    ("random_weapons", "weapon_expertise", "随机武器", "主武器和副武器随机。", None),
    ("pistols_only", "weapon_expertise", "只用手枪", "无主武器，副武器随机。", None),
    ("anti_tank_pistols_only", "weapon_expertise", "手枪+反坦克", "无主武器，副武器随机，战略配备随机反坦克。", None),
    ("flamethrower_or_tox_avenger", "weapon_expertise", "喷火 / 喷毒", "主武器是喷火器，战略配备是喷火器或杀虫剂。", None),
    ("double_barrel_and_grenades", "weapon_expertise", "双管+手雷", "双管，无副武器，手雷天赋，战略配备地雷。", None),
    ("support_weapons_strats_only", "weapon_expertise", "只有支援武器", "无主武器，副武器和天赋随机，战略配备随机支援武器。", None),
    ("community_favorites", "weapon_expertise", "社区最爱", "从几套社区经典武装配置里随机一套。", None),
    ("liberty_day_veteran", "weapon_expertise", "自由日老兵", "建构+强心剂。", None),
    ("one_armed_angel", "weapon_expertise", "独臂天使", "冲锋枪 + 重甲；补给、医疗无人机、眩晕雷、地雷。", None),
    ("new_and_improved", "weapon_expertise", "新式装备", "达姆+强臂，战略配备包含护卫犬或天使。", None),
    ("no_primary", "stratagem_mastery", "没有主武器", "没有主武器。", None),
    ("defensive_strats_only", "stratagem_mastery", "只有防御战略配备", "无主武器，副武器和天赋随机，战略配备随机防御。", None),
    ("random_stratagems", "stratagem_mastery", "随机战略配备", "随机战略配备。", None),
    ("vehicles_stratagems_only", "stratagem_mastery", "只有载具", "无主武器，副武器和天赋随机，战略配备随机载具。", None),
    ("mines_and_machineguns", "stratagem_mastery", "地雷+步枪", "战略配备随机地雷，主武器为步枪或盟友。", None),
    ("nailgun_and_support_or_strike", "stratagem_mastery", "钉枪", "钉枪 + 重甲；战略配备是支援和打击类。", None),
    ("melee_only", "wildcard", "只有近战", "军刀+强臂，无副武器，战略配备无杀伤能力。", None),
]

MODIFIERS = [
    # 真试炼场：键要在游戏 ProvinggroundsSettings 的修正参数表里（军刀 sidearm_saber 不在，只在 HellBox 版有）；
    # 侦察兵在这里是游戏原版规则（跑快 40%、挨怪打翻倍），HellBox 版的心肺 + 受伤 +50% 不管真试炼场
    ("ghost_town", "鬼城", "深夜作战，只能用手电筒和无人机探照。", None),
    ("orbital_bombardments", "轨道轰炸", "隔一阵在队友身边落一发打击类战略配备。", "team"),
    ("orbital_support", "超级地球支援", "隔一阵在队友身边落一个战略配备。", "team"),
    ("emp", "电磁干扰", "每55秒遭到15秒电磁干扰。", "team"),
    ("get_ammo_from_hits_double_reload_time", "命中补给", "打中敌人回子弹，但弹匣只有一半。", None),
    ("marksman", "精确打击", "只有打中弱点才有伤害，打中加倍。", None),
    ("super_boots", "侦察兵", "跑得快 40%，挨怪打伤害翻倍。", None),
    ("what_goes_around", "以牙还牙", "你打到队友的伤害，同样打回你自己。", None),
]

# ---------------------------------------------------------------- HellBox 版的场上事件
CUSTOM_EVENTS = [
    ("drop", "超级地球支援", "隔一阵在队友身边落一个战略配备。", "team"),
    ("emp", "电磁干扰", "每55秒遭到15秒电磁干扰。", "team"),
    ("get_ammo_from_hits_double_reload_time", "命中补给", "打中敌人回子弹，但弹匣只有一半。", "self"),
    ("marksman", "精确打击", "只有打中弱点才有伤害，打中加倍。", "self"),
    ("super_boots", "侦察兵", "自带心肺加速器，但受到伤害+50%。", "self"),
    ("what_goes_around", "以牙还牙", "你打到队友的伤害，同样打回你自己。", "self"),
    ("sidearm_saber", "军刀", "把副武器替换为军刀。", "self"),
    ("boss_invasion", "Boss 入侵", "≥N12 关卡每杀 200 敌人出现阵营 Boss。", "multi"),
    ("better_loadout", "更自由的战备选择", "把手枪、手雷、天赋拆开独立选择，不改任何数值或平衡。", "self"),
    # 2026-12-02 用户定：原「分屏」页改成这一项，跟随房主（客机自己开不了）；游戏端 camera_link.lua 问 HellBoxPlay.split_on()
    ("split", "分头行动", "镜头只跟着自己，全队能各自走开。", "self"),
]
CUSTOM_KEYS = [e[0] for e in CUSTOM_EVENTS]
CONFLICTS = {}  # 2026-11-23：侦察兵改走 HellBox 自己的 boots_update，不再和以牙还牙抢 command_master，可以一起开

# ---------------------------------------------------------------- HellBox 版的环境
ENVS = [
    ("", "原版", "照关卡本来的时间段光照。", None),
    ("ghost_town", "鬼城", "深夜作战，只能用手电筒和无人机探照。", "self"),
]
ENV_KEYS = [e[0] for e in ENVS]

DROP_COLORS = [("red", "红色", "offensive"), ("blue", "蓝色", "supply"), ("green", "绿色", "defensive"),
               ("yellow", "黄色", "special")]
DROP_BAN = {
    "stratagem_reinforce": "增援落下来要带上扔它的人（游戏发复活消息时用），随机落的没有，可能出错。",
    "stratagem_emergency_beacon": "求救信标一落就会把房间改成公开，不让随机落。",
}
STRAT_FIELDS = private_overlay.path("ai/strat_fields.json")


def drop_pool():
    try:
        with open(STRAT_FIELDS, encoding="utf-8") as f:
            strats = json.load(f).get("strats") or {}
    except (OSError, ValueError):
        return []
    out = []
    for color, _name, typ in DROP_COLORS:
        rows = [(k, v.get("zh") or k, v.get("en") or v.get("zh") or k, v.get("cat") == "vehicle")
                for k, v in strats.items() if v.get("type") == typ]
        rows.sort(key=lambda r: r[3])
        out.append((color, rows))
    return out


def split_list(text):
    return [x for x in (text or "").replace(" ", "").split(",") if x]


UNLOCKS = os.path.join(HB_DIR, "strat-unlocks.txt")

# 非付费 DLC 的按等级解锁原版装备/天赋（与 ProgressionSettings.ranks 完全一致）：
# 开启「经验冻结」时即使游戏未开、strat-unlocks.txt 仍为低等级快照，也直接放行等级限制；
# 所有付费 DLC 物品（如 P6/烈焰/焦痕手枪、全地形军靴、精准呼叫、DLC 武器与战备）仍严格按 strat-unlocks.txt / 真实 DLC 权限校验。
LEVEL_UNLOCKS = {
    # 按等级解锁的 10 个原版天赋（含燃烧/晕眩/烟雾雷）
    "perk_lasersight", "perk_adrenaline", "perk_cardio", "perk_heavy_armor",
    "perk_grenade_incendiary", "perk_grenade_stun", "perk_grenade_smoke",
    "perk_stratagem_expert", "perk_teleport_shield", "perk_strong_arm",
    # 按等级解锁的 13 把原版主武器
    "weapon_assaultrifle", "weapon_lasershotgun", "weapon_bolt_action",
    "weapon_shotgun", "weapon_submachinegun", "weapon_laserrifle",
    "weapon_carbine", "weapon_railgun", "weapon_shotgunpump",
    "weapon_combatrifle", "weapon_machinepistol", "weapon_arcrifle",
    "weapon_shotgundouble",
    # 1 级自带的 4 个原版基础战略配备
    "stratagem_resupply", "stratagem_turret", "stratagem_machinegun", "stratagem_dive_bomb",
}


def xp_freeze_on():
    try:
        import hellbox_options as options
        return bool(options.load().get("xp_freeze"))
    except Exception:
        return False


def read_unlocks():
    try:
        with open(UNLOCKS, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return None
    if not lines or lines[0].strip() != "HBUNLK1":
        return None
    for line in lines[1:]:
        if line.startswith("on="):
            out = set(split_list(line[3:]))
            if xp_freeze_on():
                out |= LEVEL_UNLOCKS
            return out
    return None


RACES = [("bugs", "虫族"), ("cyborgs", "生化人"), ("illuminates", "光能者")]
TIMES = [("dawn", "黎明"), ("day", "白天"), ("dusk", "黄昏"), ("night", "夜晚")]
DIFFS = [("1", "简单"), ("2", "中等"), ("3", "困难")]
TERRAINS = 214

DIFF_BLACK = {"1": {"single_point_fortify"}, "2": {"single_point_fortify"},
              "3": {"pistols_only", "wildcard", "melee_only"}}
CHAL_BLACK = {
    "exterminate_determined_by_enemy": {"random_stratagems"},
    "active_and_defend_launchpad": {"orbital_bombardments", "orbital_support"},
    "assasinate_determined_by_enemy": {"melee_only", "pistols_only", "random_stratagems", "one_armed_angel"},
    "single_point_fortify": {"melee_only", "what_goes_around"},
}
COND_BLACK = {
    "flamethrower_or_tox_avenger": {"marksman"},
    "support_weapons_strats_only": {"marksman"},
    "melee_only": {"get_ammo_from_hits_double_reload_time", "marksman"},
}
COND_GROUP = {c[0]: c[1] for c in CONDITIONS}
NAMES = {**{c[0]: c[1] for c in CHALLENGES}, **{c[0]: c[2] for c in CONDITIONS}, **{m[0]: m[1] for m in MODIFIERS}, **{e[0]: e[1] for e in CUSTOM_EVENTS},
         "weapon_expertise": "武器类规则", "stratagem_mastery": "战略配备类规则", "wildcard": "近战规则"}
DIFF_NAMES = dict(DIFFS)


def blocked(diff, chal, cond, mod):
    sources = [(DIFF_BLACK.get(diff, set()), f"{DIFF_NAMES.get(diff, diff)}难度"),
               (CHAL_BLACK.get(chal, set()), NAMES.get(chal, chal)),
               (COND_BLACK.get(cond, set()), NAMES.get(cond, cond))]
    for names, who in sources:
        for item in (chal, cond, COND_GROUP.get(cond), mod):
            if item and item in names:
                return item, who
    return None


DEFAULT = {"custom": "1", "follow": "1", "cond": "", "event": "", "drop": "", "env": "", "trial": "",
           "race": "bugs", "tod": "night", "diff": "1", "chal": "exterminate_determined_by_enemy",
           "pcond": "reload_surprise", "pmod": "ghost_town", "terrain": ""}
ORDER = ["custom", "follow", "cond", "event", "drop", "env", "trial", "race", "tod", "diff", "chal", "pcond", "pmod", "terrain"]


def _migrate_events(cfg):
    evs = split_list(cfg.get("event"))
    drops = split_list(cfg.get("drop"))
    pool = {c: rows for c, rows in drop_pool()}
    if "orbital_bombardments" in evs:
        drops += [r[0] for r in pool.get("red", [])]
    if "orbital_support" in evs:
        drops += [r[0] for r in pool.get("blue", []) if not r[3] and r[0] != "stratagem_resupply"]
    if ("orbital_bombardments" in evs or "orbital_support" in evs) and "drop" not in evs:
        evs.append("drop")
    if not drops and "drop" not in (cfg.get("drop_seen") or ""):
        drops = [r[0] for r in pool.get("red", [])]
    evs = [e for e in CUSTOM_KEYS if e in evs]
    for a, b in CONFLICTS.items():
        if a in evs and b in evs:
            evs.remove(b)
    cfg["event"] = ",".join(evs)
    cfg["drop"] = ",".join(dict.fromkeys(d for d in drops if d not in DROP_BAN))


def load():
    cfg = dict(DEFAULT)
    try:
        with open(PLAY, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        text = ""
    if text.startswith("HBPLAY1"):
        for line in text.splitlines()[1:]:
            k, _, v = line.partition("=")
            if k in cfg:
                cfg[k] = v.strip()
    # 2026-11-29 用户定：玩法默认一直开着、不能关；旧设置里存的「关」改成开着但清空选中项（效果照原版）
    was_off = False
    if cfg["custom"] != "1":
        cfg["custom"] = "1"
        cfg["cond"] = ""
        cfg["event"] = ""
        cfg["env"] = ""
        was_off = True
    if cfg["follow"] != "1":
        cfg["follow"] = "1"
        was_off = True
    if was_off:
        cfg["_was_off"] = "1"
    try:
        idx = int(cfg["terrain"]) // 10000000
    except ValueError:
        idx = random.randrange(TERRAINS)
    cfg["terrain"] = str(max(0, min(TERRAINS - 1, idx)) * 10000000)
    if cfg["env"] not in ENV_KEYS:
        cfg["env"] = ""
    if cfg["pmod"] not in [m[0] for m in MODIFIERS]:
        cfg["pmod"] = DEFAULT["pmod"]
    had_drop_line = "\ndrop=" in text
    if not had_drop_line:
        _migrate_events(cfg)
    else:
        cfg["drop_seen"] = "drop"
        _migrate_events(cfg)
        cfg.pop("drop_seen", None)
    return cfg


def save(cfg):
    os.makedirs(HB_DIR, exist_ok=True)
    text = "HBPLAY1\n" + "".join(f"{k}={cfg.get(k, '')}\n" for k in ORDER)
    safe_write.write_text(PLAY, text)


def update_keys(updates):
    cfg = load()
    cfg.pop("_was_off", None)
    cfg.update(updates)
    save(cfg)
    return cfg


def split_on(cfg=None):
    if cfg is None:
        cfg = load()
    return "split" in split_list(cfg.get("event"))


def set_split(on):
    cfg = load()
    evs = split_list(cfg.get("event"))
    if on and "split" not in evs:
        evs.append("split")
    elif not on and "split" in evs:
        evs = [e for e in evs if e != "split"]
    new_event = ",".join(e for e in CUSTOM_KEYS if e in evs)
    update_keys({"event": new_event})
    return new_event


def clear_split():
    """2026-12-03 用户定（从 HalfSugar 的 PR #5 改过来）：「分头行动」只在这次 HellBox 开着时有效。
    HellBox 启动时和正常退出时把它从 play.txt 的 event 里去掉，其余设置一个字不动。
    异常退出（崩溃、被结束进程）时没机会清，游戏端靠心跳超时（hellbox_alive.lua，15 秒）关掉，下次启动再清。
    返回有没有改。"""
    try:
        with open(PLAY, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return False
    if not text.startswith("HBPLAY1"):
        return False
    lines = text.split("\n")
    changed = False
    for i, line in enumerate(lines):
        if line.startswith("event="):
            evs = split_list(line[len("event="):])
            if "split" in evs:
                lines[i] = "event=" + ",".join(e for e in evs if e != "split")
                changed = True
    if changed:
        safe_write.write_text(PLAY, "\n".join(lines))
    return changed


def new_trial_id():
    return uuid.uuid4().hex[:10]


def read_status():
    try:
        with open(STATUS, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return {}
    if not lines or lines[0] != "HBPLAYST1":
        return {}
    return dict(line.split("=", 1) for line in lines[1:] if "=" in line)


def parse_host(raw):
    parts = (raw or "").split("|")
    if len(parts) < 5 or parts[0] != "1":
        return None
    return {"custom": parts[1] == "1", "cond": parts[2] if parts[2] == "reload_surprise" else "",
            "events": [e for e in CUSTOM_KEYS if e in split_list(parts[3])],
            "env": parts[4] if parts[4] in ENV_KEYS else ""}


def parse_host_follow(raw):
    """解析 HellBoxFollow 的 HBF1|key=1;key=0 串。"""
    if not isinstance(raw, str) or not raw.startswith("HBF1|"):
        return {}
    out = {}
    for item in raw[5:].split(";"):
        if "=" not in item:
            continue
        k, v = item.split("=", 1)
        k = k.strip()
        if not k:
            continue
        if v in ("1", "true"):
            out[k] = True
        elif v in ("0", "false"):
            out[k] = False
        else:
            out[k] = v
    return out


def guest_info(running=True):
    """读取客机看到的房主状态（游戏未运行时一律返回 guest=False，防止残留状态文件误锁界面）。"""
    empty = {
        "guest": False, "host_name": "", "host_state": "", "host_hb": False, "plain_room": False,
        "follow": {}, "host_play": None, "host_cmod_cards_raw": "", "host_cmod_code": "", "host_cam": 0,
    }
    if not running:
        return empty
    st = read_status()
    if st.get("role") != "guest":
        return empty
    follow = parse_host_follow(st.get("host_follow") or "")
    host_play = parse_host(st.get("host") or "")
    host_state = st.get("host_state") or "none"
    cards_raw = st.get("host_cmod_cards") or ""
    code_raw = (st.get("host_cmod_code") or "").strip()
    host_hb = (host_state == "ok") or bool(follow) or bool(cards_raw) or bool(code_raw)
    room = (st.get("room") or "").strip()
    plain_room = (room in ("vanilla", "hellbox_off", "camera")) if room else (not host_hb)
    # 2026-12-04（批次 0c）：房主开着单独版分屏（CameraCTRL）时的模式（1 / 3），客机照「分头行动」那样跟着分屏
    try:
        host_cam = int((st.get("host_cam") or "0").strip() or 0)
    except ValueError:
        host_cam = 0
    return {
        "guest": True,
        "host_name": (st.get("host_name") or "").strip(),
        "host_state": host_state,
        "host_hb": host_hb,
        "plain_room": plain_room,
        "follow": follow,
        "host_play": host_play,
        "host_cmod_cards_raw": cards_raw,
        "host_cmod_code": code_raw,
        "host_cam": host_cam if host_cam in (1, 3) else 0,
    }


def room_mixed(running=True):
    """游戏在跑、本机当房主、且房里有普通玩家（mixed=1）时返回 True。"""
    if not running:
        return False
    st = read_status()
    return st.get("role") == "host" and st.get("mixed") == "1"


def room_inherit(running=True):
    """游戏在跑、本机当房主、且这一局是中途换我当房主、沿用原房主配置（inherit=1，2026-12-04 批次 0d）时返回 True。"""
    if not running:
        return False
    st = read_status()
    return st.get("role") == "host" and st.get("inherit") == "1"


INHERIT_TEXT = "这一局中途换你当房主：照原房主的配置打完这一局，回到飞船后换成你自己的设置"
MIXED_TEXT = "房间有普通玩家，不支持开启玩法"
MIXED_ROUND_TEXT = "这一局有普通玩家参与过，本局按原版到底，回到飞船后恢复"


def mixed_text(running=True):
    """红条文字（2026-12-04 批次 0c）：房里现在有普通玩家 / 这一局有过普通玩家（已经走了）但整局锁定。"""
    if not running:
        return MIXED_TEXT
    st = read_status()
    if st.get("role") == "host" and st.get("mixed") == "1" and st.get("mixed_round") == "1":
        return MIXED_ROUND_TEXT
    return MIXED_TEXT
