r"""HellBox 原游戏引擎 3D 回放控制器 & 实时打分校准悬浮条（PySide6，方案 A v4 全真轨版）。

V4 方案 A 核心升级：
- 支持 `.hdrec` v4（同时兼容 v3 与自动转换 `.jsonl.gz`）
- 动画直通（`anim`）、全量 26 种原版 TracerSettings 弹道、真实爆炸特效/持续粒子/3D 音效（通过 `STR_RING0` 零截断直传）
- 3D 抛射物轨（M-25 迫击炮弹抛物线、手雷、RPG/导弹、毒池/火墙）与场景道具轨（战备红蓝光柱+倒计时、空投仓高空砸落、撤离信标）
- 载具独立炮塔角度（`trot_norm`）+ 潜兵 6 件套真实外观（`appearances`）+ 底部 4 格战备冷却条
- 屏幕右上角实时击杀/死亡播报条（Killfeed，明确显示队友友伤/空投砸死/载具碾压/具体怪物击杀）
- 精确 6DoF 镜头（优先用新录像 `cam_exact`，老录像无缝回退公式）

用法：
    P:\Claude\Helldivers\.venv\Scripts\python.exe P:\Claude\HellBox\tools\replay_player.py [录像.hdrec | 录像.jsonl.gz]
"""
import bisect
import collections
import concurrent.futures
import json
import math
import os
import struct
import sys
import time
import uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for sub in ("ai", "mod"):
    p = os.path.join(ROOT, sub)
    if p not in sys.path:
        sys.path.insert(0, p)

import hdrec  # noqa: E402
import rec_score  # noqa: E402
import room_name_live as rnl  # noqa: E402

from PySide6 import QtCore, QtGui, QtWidgets  # noqa: E402

MAGIC_REPLAY = struct.pack("<4d", 41827364.5, -314159.25, 2718.125, 4294967296.625)
MB_VERSION = 4
DATA0 = 32
EVRING0 = 1600
EVRING_CAP = 64
EVRING_STRIDE = 10
STR_RING0 = 2300
STR_CAP = 32
STR_SL = 64
META0 = 4400
META_MAX = 2048
OUT0 = 6500
OUT_MAX = 256

FACTION_ZH = {0: "虫族", 1: "生化人", 2: "光能者"}
FACTION_EN = {0: "bugs", 1: "cyborgs", 2: "illuminates"}
PHASE_ZH = {
    "extraction": "撤离", "objective": "目标/增援", "combat_high": "高压交战",
    "combat_low": "普通交战", "transit": "转场",
}
SPEEDS = [0.25, 0.5, 1.0, 1.5, 2.0, 4.0]

# 与 mod/src/replay_puppet.lua v4 1-indexed 严格一致
ENEMY_IDS = {name: i + 1 for i, name in enumerate([
    "bug_hls", "bug_impaler", "bug_scout", "bug_scout_jumping", "bug_stalker",
    "bug_tank", "bug_tank_heavy", "bug_warrior", "bug_warrior_commander", "bug_warrior_elite", "bug_boss",
    "cyborg_berserker", "cyborg_berserker_elite", "cyborg_dog", "cyborg_dog_01",
    "cyborg_hulk", "cyborg_hulk_assassinate", "cyborg_ifv", "cyborg_initiate", "cyborg_initiate_elite",
    "cyborg_soldier", "cyborg_soldier_squadleader", "cyborg_soldier_cannon",
    "cyborg_soldier_grenadelauncher", "cyborg_soldier_machinegun", "cyborg_soldier_shield", "cyborg_boss",
    "illuminate_apprentice", "illuminate_hunter", "illuminate_hunter_elite",
    "illuminate_illusionist", "illuminate_illusionist_assassinate", "illuminate_obelisk",
    "illuminate_observer", "illuminate_observer_elite", "illuminate_observer_obsidian",
    "illuminate_trickster", "illuminate_tripod", "illuminate_tripod_elite", "illuminate_boss",
])}

ENEMY_ZH = {
    "bug_scout": "侦察虫", "bug_scout_jumping": "跳虫", "bug_warrior": "战士虫",
    "bug_warrior_elite": "精英战士虫", "bug_warrior_commander": "指挥官虫", "bug_stalker": "潜行虫",
    "bug_hls": "毒虫", "bug_impaler": "穿刺虫", "bug_tank": "冲锋虫", "bug_tank_heavy": "重甲巨兽", "bug_boss": "虫族领主",
    "cyborg_initiate": "生化巡逻兵", "cyborg_initiate_elite": "生化精英巡逻兵", "cyborg_soldier": "生化士兵",
    "cyborg_soldier_squadleader": "生化小队长", "cyborg_soldier_shield": "生化盾兵", "cyborg_soldier_cannon": "生化炮兵",
    "cyborg_soldier_grenadelauncher": "生化榴弹兵", "cyborg_soldier_machinegun": "生化机枪兵",
    "cyborg_dog": "生化猎犬", "cyborg_dog_01": "生化猎犬", "cyborg_berserker": "生化狂战士",
    "cyborg_berserker_elite": "生化屠夫", "cyborg_hulk": "生化浩克", "cyborg_hulk_assassinate": "生化督军",
    "cyborg_ifv": "生化装甲车", "cyborg_boss": "生化攻城机甲",
    "illuminate_observer": "光能侦察球", "illuminate_observer_elite": "光能精英侦察球", "illuminate_observer_obsidian": "黑曜石侦察球",
    "illuminate_tripod": "三脚架", "illuminate_tripod_elite": "精英三脚架", "illuminate_apprentice": "光能学徒",
    "illuminate_trickster": "光能欺诈者", "illuminate_obelisk": "光能方尖碑",
    "illuminate_hunter": "光能狙击手", "illuminate_hunter_elite": "精英狙击手",
    "illuminate_illusionist": "光能幻术师", "illuminate_illusionist_assassinate": "光能议长", "illuminate_boss": "光能大眼",
}

WEAPON_LIST = [
    "wepicon_assaultrifle_01", "wepicon_assaultrifle_02", "wepicon_assaultrifle_03",
    "wepicon_shotgun_01", "wepicon_shotgun_02", "wepicon_shotgun_03",
    "wepicon_laserrifle_01", "wepicon_laserrifle_02", "wepicon_lasershotgun_01", "wepicon_lasersmg_01",
    "wepicon_submachinegun_01", "wepicon_submachinegun_02", "wepicon_submachinegun_03",
    "wepicon_marksmanrifle_01", "wepicon_canisterrifle_01", "wepicon_railgun_01", "wepicon_plasmarifle_01",
    "wepicon_arcrifle_01", "wepicon_arcshotgun_01", "wepicon_bolt_action_01", "wepicon_nailgun_01",
    "wepicon_pistol_01", "wepicon_pistol_revolver", "wepicon_pistol_flame", "wepicon_pistol_plasma",
    "wepicon_mortar_01",
    "wepicon_machinegun_01", "wepicon_machinegun_02", "wepicon_lightmachinegun_01",
    "wepicon_rpg_01", "wepicon_law_01", "wepicon_missile_launcher_01", "wepicon_grenadelauncher_01",
    "wepicon_flamethrower_01", "wepicon_chemthrower_01", "wepicon_lasercannon_01",
    "wepicon_20mm_cannon", "wepicon_repairtool_01", "wepicon_saber_01",
]
WEAPON_IDS = {name: i + 1 for i, name in enumerate(WEAPON_LIST)}
for _n, _i in list(WEAPON_IDS.items()):
    WEAPON_IDS[_n + "_small"] = _i

VEHICLE_PATHS = [
    "gameobjects/gameobject_mechsuit_01",
    "gameobjects/gameobject_mechsuit_02",
    "gameobjects/gameobject_mechsuit_03",
    "gameobjects/gameobject_infantryvehicle",
    "gameobjects/gameobject_infantryvehicle_cannon",
    "gameobjects/gameobject_bike_01",
    "gameobjects/gameobject_tankdestroyer_01",
    "gameobjects/gameobject_mannable_turret_01",
    "gameobjects/gameobject_hellpod_minigun_turret",
    "gameobjects/gameobject_hellpod_railcannon_turret",
    "gameobjects/gameobject_hellpod_grenade_turret",
    "gameobjects/gameobject_hellpod_tesla_01",
]
VEHICLE_IDS = {p: i + 1 for i, p in enumerate(VEHICLE_PATHS)}
VEHICLE_IDS.update({
    "mechsuit_01": 1, "exosuit": 1, "mechsuit_02": 2, "mechsuit_03": 3,
    "apc": 4, "hav": 5, "bike": 6, "tankdestroyer": 7,
    "mannable_turret": 8, "minigun_turret": 9, "railcannon_turret": 10, "grenade_turret": 11, "tesla": 12,
})

PROJECTILE_PATHS = [
    "equipment/equipment_impact_grenade_toxic",
    "equipment/equipment_impact_grenade_01",
    "equipment/equipment_impact_grenade_02",
    "equipment/equipment_impact_grenade_03",
    "equipment/equipment_impact_grenade_incendiary",
    "equipment/equipment_grenade_01",
    "equipment/equipment_grenade_incendiary",
    "equipment/equipment_grenade_smoke",
    "equipment/equipment_grenade_stun",
    "equipment/equipment_satchelcharge_01",
    "equipment/equipment_satchelcharge_02",
    "gameobjects/gameobject_homing_missile_01",
    "gameobjects/gameobject_homing_missile_02",
    "gameobjects/gameobject_homing_missile_anti_tank",
    "gameobjects/gameobject_homing_missile_mech",
    "gameobjects/gameobject_airsupport_missile",
    "characters/cyborg_soldier/cyborg_soldier_grenade",
    "characters/cyborg_boss/cyborg_boss_grenade",
    "characters/bug_boss/poison_booger",
    "characters/illuminate_apprentice/illuminate_apprentice_bomb",
    "characters/illuminate_illusionist/illuminate_illusionist_bomb",
    "characters/illuminate_illusionist/illuminate_councilmember_bomb",
    "gameobjects/gameobject_toxic_area",
    "gameobjects/gameobject_napalm_area",
    "gameobjects/gameobject_flamethrower_napalm_area",
    "gameobjects/gameobject_flamepistol_napalm_area",
    "gameobjects/gameobject_static_field",
    "gameobjects/gameobject_smoke_area",
    "gameobjects/gameobject_lava_area",
]
PROJECTILE_IDS = {p: i + 1 for i, p in enumerate(PROJECTILE_PATHS)}

PROP_PATHS = [
    "gameobjects/flare_01",
    "gameobjects/gameobject_hellpod",
    "gameobjects/gameobject_hellpod_extraction_beacon",
    "gameobjects/gameobject_hellpod_hellbomb",
    "gameobjects/gameobject_hellpod_distractor_01",
    "gameobjects/gameobject_hellpod_emergency_beacon_01",
    "gameobjects/gameobject_oildrill_beacon",
    "gameobjects/shuttle_crashed_escort",
]
PROP_IDS = {p: i + 1 for i, p in enumerate(PROP_PATHS)}

TRACER_IDS = {name: i + 1 for i, name in enumerate([
    "rifle_tracer", "rifle_bullet", "rifle_bullet_ap",
    "pistol_bullet", "pistol_bullet_ap", "pistol_bullet_stun", "pistol_bullet_stun_ap",
    "nailgun_bullet", "minigun_tracer", "strafingrun_tracer",
    "shotgun_shrapnel", "shotgun_shrapnel_flachette", "shotgun_shrapnel_burn",
    "railgun_trail", "railgun_unstop_trail", "railgun_unstop_stun_trail",
    "rpg_trail", "rpg_trail_ap", "apc_mg_trail",
    "canister_trail", "canister_trail_ap", "plasma_trail",
    "cyborg_tracer", "cyborg_tracer_long", "cyborg_cannon_tracer", "illuminate_hunter",
])}


def weapon_to_id(wp):
    if not wp:
        return 1
    if wp in WEAPON_IDS:
        return WEAPON_IDS[wp]
    wl = wp.lower()
    if "submachinegun" in wl or "smg" in wl:
        return WEAPON_IDS["wepicon_submachinegun_01"]
    if "shotgun" in wl:
        return WEAPON_IDS["wepicon_shotgun_01"]
    if "laser" in wl:
        return WEAPON_IDS["wepicon_laserrifle_01"]
    if "arc" in wl:
        return WEAPON_IDS["wepicon_arcrifle_01"]
    if "pistol" in wl or "revolver" in wl:
        return WEAPON_IDS["wepicon_pistol_01"]
    if "mortar" in wl or "rumbler" in wl:
        return WEAPON_IDS["wepicon_mortar_01"]
    if "machinegun" in wl:
        return WEAPON_IDS["wepicon_machinegun_01"]
    if "plasma" in wl:
        return WEAPON_IDS["wepicon_plasmarifle_01"]
    if "railgun" in wl:
        return WEAPON_IDS["wepicon_railgun_01"]
    return 1


def short_strat_label(name):
    s = (name or "").replace("stratagem_", "").replace("strat_", "").replace("_", " ").strip()
    if not s:
        return "SG"
    low = s.lower()
    for k, zh in (
        ("mortar", "M25"), ("rumbler", "M25"), ("reinforce", "增援"), ("resupply", "补给"),
        ("ammo", "弹药"), ("mech", "机甲"), ("exo", "机甲"), ("apc", "装甲车"),
        ("hav", "重装车"), ("tank", "坦克"), ("shield", "护盾"), ("jumppack", "跳包"),
        ("static", "静电"), ("vindicator", "复仇"), ("airstrike", "空袭"), ("shredder", "核弹"),
        ("railcannon", "轨道炮"), ("napalm", "火墙"), ("turret", "炮台"), ("tesla", "电塔"),
        ("distractor", "诱饵"), ("uav", "侦察"), ("eat", "筒子"), ("law", "筒子"), ("rpg", "无后座"),
        ("commando", "突击兵"), ("mine", "地雷"), ("barbed", "铁丝网"), ("hellbomb", "核弹"),
    ):
        if k in low:
            return zh
    return s[:6]


def format_source_zh(src):
    if not src:
        return ""
    low = src.lower()
    if "mortar" in low or "impact_grenade_toxic" in low:
        return "M-25 迫击炮"
    if "hellpod" in low:
        return "空投仓"
    if "napalm" in low or "flame" in low:
        return "火焰/火墙"
    if "toxic" in low or "chem" in low:
        return "毒气"
    if "grenade" in low:
        return "手雷/榴弹"
    if "homing" in low or "rpg" in low or "law" in low or "missile" in low:
        return "火箭/导弹"
    if "mechsuit" in low:
        return "机甲"
    if "infantryvehicle" in low or "tankdestroyer" in low:
        return "载具"
    if "turret" in low:
        return "炮台"
    if "shotgun" in low:
        return "霰弹枪"
    if "railgun" in low:
        return "磁轨枪"
    if "laser" in low:
        return "激光"
    if "arc" in low:
        return "电弧"
    if "fall" in low:
        return "坠落"
    return src.rsplit("/", 1)[-1][:16]


def format_killfeed(ev, rel_gt, name_map):
    """格式化右上角实时播报条文本与颜色 ID（1红 2友伤玫红 3空投/倒地橙 4拉起绿 5灰蓝）。"""
    mm = int(max(0.0, rel_gt) // 60)
    ss = int(max(0.0, rel_gt) % 60)
    ts = f"[{mm:02d}:{ss:02d}]"
    k = ev["k"]
    if k == "killfeed":
        kfk = ev.get("kf_kind", "dead")
        vname = ev.get("victim_name") or name_map.get(str(ev.get("victim"))) or f"P#{ev.get('victim')}"
        kname = ev.get("killer_name") or name_map.get(str(ev.get("killer"))) or ""
        kkind = ev.get("killer_kind", "other")
        src_zh = format_source_zh(ev.get("source") or "")
        if kfk == "downed":
            return 3, f"{ts} {vname} 倒地"
        if kfk == "up":
            return 4, f"{ts} {vname} 起身"
        if ev.get("fell"):
            return 3, f"{ts} {vname} 坠崖阵亡"
        if kkind == "hellpod":
            by = f"队友{kname}的" if (ev.get("ff") and kname) else ""
            return 3, f"{ts} {vname} 被 {by}空投仓 砸死"
        if kkind == "vehicle":
            return 3, f"{ts} {vname} 被 载具({kname or src_zh}) 碾压"
        if ev.get("self"):
            w = f" ({src_zh})" if src_zh else ""
            return 3, f"{ts} {vname} 误炸自己{w}"
        if ev.get("ff") or kkind == "player":
            w = f" ({src_zh})" if src_zh else ""
            return 2, f"{ts} {vname} 被队友 {kname or '友军'}{w} 误杀"
        if kkind == "enemy":
            ezh = ENEMY_ZH.get(kname, kname or "敌人")
            return 1, f"{ts} {vname} 被 {ezh} 击杀"
        w = f" ({src_zh})" if src_zh else ""
        return 1, f"{ts} {vname} 阵亡{w}"

    # 兼容旧 v3 / jsonl.gz 的 kill_by / downed / up / dead 事件
    if k == "kill_by" and ev.get("tkind") == "player":
        vname = name_map.get(str(ev.get("b"))) or f"P#{ev.get('b')}"
        okind = ev.get("okind", "")
        if okind == "player":
            if ev.get("a") == ev.get("b"):
                return 3, f"{ts} {vname} 自杀/误炸"
            kname = name_map.get(str(ev.get("a"))) or f"队友#{ev.get('a')}"
            return 2, f"{ts} {vname} 被队友 {kname} 误杀"
        if okind == "enemy":
            ezh = ENEMY_ZH.get(ev.get("aux") or "", ev.get("aux") or "敌人")
            return 1, f"{ts} {vname} 被 {ezh} 击杀"
        return 1, f"{ts} {vname} 阵亡"
    if k == "downed" and ev.get("a") is not None:
        vname = name_map.get(str(ev["a"])) or f"P#{ev['a']}"
        return 3, f"{ts} {vname} 倒地"
    if k == "up" and ev.get("a") is not None:
        vname = name_map.get(str(ev["a"])) or f"P#{ev['a']}"
        return 4, f"{ts} {vname} 起身"
    return None, None


def shortest_norm_lerp(a, b, alpha):
    a = a % 1.0
    b = b % 1.0
    d = b - a
    if d > 0.5:
        d -= 1.0
    elif d < -0.5:
        d += 1.0
    return (a + d * alpha) % 1.0


def shortest_deg_lerp(a, b, alpha):
    d = ((b - a + 180.0) % 360.0) - 180.0
    return a + d * alpha


class ChunkSmoothTrack:
    """为单个 30s Keyframe 块预构建平滑敌人轨迹索引。"""

    def __init__(self, frames):
        self.frames = frames
        self.gts = [f["gt"] for f in frames]
        self.e_keys = {}
        self.e_gts = {}
        self.e_dead_gt = {}
        for fr in frames:
            gt = fr["gt"]
            for en in fr["enemies"]:
                eid = en[0]
                et_id = ENEMY_IDS.get(en[1], 0)
                if et_id == 0:
                    continue
                x, y, z, hp, dead, alert, rot, st = en[3], en[4], en[5], en[6], en[7], en[8], en[9], en[10]
                if dead and eid not in self.e_dead_gt:
                    self.e_dead_gt[eid] = gt
                atk = 1 if ("Melee" in st or "Fire" in st or "Shoot" in st or "Charge" in st or "Swipe" in st) else 0
                ks = self.e_keys.get(eid)
                if ks is None:
                    self.e_keys[eid] = [(gt, x, y, z, rot, hp, dead, alert, atk, et_id)]
                    self.e_gts[eid] = [gt]
                else:
                    prev = ks[-1]
                    drot = abs((rot % 1.0) - (prev[4] % 1.0))
                    if drot > 0.5:
                        drot = 1.0 - drot
                    if (abs(x - prev[1]) > 0.01 or abs(y - prev[2]) > 0.01 or abs(z - prev[3]) > 0.02
                            or drot > 0.003 or dead != prev[6] or atk != prev[8]):
                        ks.append((gt, x, y, z, rot, hp, dead, alert, atk, et_id))
                        self.e_gts[eid].append(gt)

    def sample_enemy(self, eid, gt):
        ks = self.e_keys.get(eid)
        if not ks:
            return None
        gts = self.e_gts[eid]
        i = bisect.bisect_right(gts, gt) - 1
        if i < 0:
            i = 0
        a = ks[i]
        if i + 1 < len(ks):
            b = ks[i + 1]
            dt = b[0] - a[0]
            if 0.005 < dt <= 0.45 and not a[6]:
                u = max(0.0, min(1.0, (gt - a[0]) / dt))
                x = a[1] + (b[1] - a[1]) * u
                y = a[2] + (b[2] - a[2]) * u
                z = a[3] + (b[3] - a[3]) * u
                rot = shortest_norm_lerp(a[4], b[4], u)
                spd = math.hypot(b[1] - a[1], b[2] - a[2]) / dt
                dead = 1 if (b[6] and u > 0.85) else 0
                flags = dead | (2 if a[7] else 0) | (4 if a[8] else 0)
                return (a[9], x, y, z, rot, a[5], spd, flags)
        flags = (1 if a[6] else 0) | (2 if a[7] else 0) | (4 if a[8] else 0)
        return (a[9], a[1], a[2], a[3], a[4] % 1.0, a[5], 0.0, flags)


class ReplayMailboxV4:
    """面向 replay_puppet.lua v4 的 Seqlock + 独立事件环 + 动态字符串环高速信箱客户端。"""

    def __init__(self):
        self.pid = None
        self.handle = None
        self.addr = None
        self.seq = 0
        self.ev_seq = 0
        self.meta_seq = 0
        self._str_cursor = 0

    def close(self):
        if self.handle:
            rnl.k32.CloseHandle(self.handle)
            self.handle = None
        self.pid = self.addr = None

    def connect(self):
        pid = rnl.find_pid("helldivers.exe")
        if not pid:
            self.close()
            raise RuntimeError("未检测到运行中的 helldivers.exe")
        if pid == self.pid and self.handle and self.addr:
            head = rnl._read(self.handle, self.addr, 8)
            if head and struct.pack("<4d", *head[:4]) == MAGIC_REPLAY and int(head[4]) == MB_VERSION:
                return True
        self.close()
        access = rnl.PROCESS_VM_READ | rnl.PROCESS_VM_WRITE | rnl.PROCESS_VM_OPERATION | rnl.PROCESS_QUERY_INFORMATION
        h = rnl.k32.OpenProcess(access, False, pid)
        if not h:
            raise RuntimeError("无法打开游戏进程（若游戏以管理员运行，请用管理员运行本工具）")

        cands = []
        for addr in rnl._scan(h, MAGIC_REPLAY):
            head = rnl._read(h, addr, 8)
            if head and int(head[4]) == MB_VERSION:
                m0 = rnl._read(h, addr + (OUT0 - 1) * 8, 1)
                cands.append((addr, int(head[5]), int(m0[0]) if m0 else 0))

        found = None
        if len(cands) == 1:
            found = cands[0][0]
        elif len(cands) > 1:
            time.sleep(0.45)
            for addr, _, o0 in cands:
                m1 = rnl._read(h, addr + (OUT0 - 1) * 8, 1)
                if m1 and int(m1[0]) > o0:
                    found = addr
                    break
            if found is None:
                found = cands[-1][0]

        if found is None:
            rnl.k32.CloseHandle(h)
            raise RuntimeError("未找到 v4 replay_puppet 信箱表（请关闭游戏并运行 mod\\build.py install 更新补丁）")

        head = rnl._read(h, found, 8) or [0] * 8
        ev_h = rnl._read(h, found + (EVRING0 - 1) * 8, 1) or [0]
        mt_h = rnl._read(h, found + (META0 - 1) * 8, 1) or [0]
        self.seq = max(0, int(abs(head[5])))
        self.ev_seq = max(0, int(ev_h[0]))
        self.meta_seq = max(0, int(mt_h[0]))
        self.pid, self.handle, self.addr = pid, h, found
        return True

    def is_acked(self):
        if not self.handle or not self.addr or self.seq == 0:
            return True
        head = rnl._read(self.handle, self.addr, 8)
        if not head:
            raise RuntimeError("游戏进程句柄失效")
        return int(head[6]) == self.seq

    def alloc_str_slot(self, text):
        """把 UTF-8 字符串写入 STR_RING0 并返回 1-based 槽位号（0 表示空）。"""
        if not self.handle or not self.addr or not text:
            return 0
        raw = str(text).encode("utf-8")[:STR_SL - 1]
        if not raw:
            return 0
        self._str_cursor = (self._str_cursor % STR_CAP) + 1
        slot = self._str_cursor
        base_0 = (STR_RING0 - 1) + (slot - 1) * STR_SL
        vals = [float(len(raw))] + [float(b) for b in raw]
        rnl._write(self.handle, self.addr + base_0 * 8, vals)
        return slot

    def send_meta_block(self, name_map=None, app_map=None, strats_map=None):
        """发送结构化 UTF-8 元数据（玩家名 / 6 件套外观 / 4 格战备冷却）。"""
        if not self.handle or not self.addr:
            return
        lines = []
        for uid, nm in (name_map or {}).items():
            if nm:
                lines.append(f"N:{int(uid)}={str(nm).replace(chr(10), ' ')}")
        for uid, app in (app_map or {}).items():
            if app and len(app) >= 4:
                lines.append(f"A:{int(uid)}=" + ",".join(str(int(x)) for x in app[:6]))
        for uid, slots in (strats_map or {}).items():
            parts = [f"{short_strat_label(s[0])}|{s[1]:.1f}|{int(s[2])}" for s in (slots or [])[:4]]
            if parts:
                lines.append(f"S:{int(uid)}=" + ";".join(parts))
        if not lines:
            return
        raw = "\n".join(lines).encode("utf-8")[:META_MAX - 2]
        self.meta_seq += 1
        vals = [float(self.meta_seq), float(len(raw))] + [float(b) for b in raw]
        rnl._write(self.handle, self.addr + META0 * 8, vals[1:])
        rnl._write(self.handle, self.addr + (META0 - 1) * 8, [vals[0]])

    def push_events(self, events):
        if not self.handle or not self.addr or not events:
            return
        for ev in events:
            self.ev_seq += 1
            slot = (self.ev_seq - 1) % EVRING_CAP
            base_off = (EVRING0 + slot * EVRING_STRIDE) * 8
            row = [float(self.ev_seq)] + [float(x) for x in ev[:9]]
            while len(row) < EVRING_STRIDE:
                row.append(0.0)
            rnl._write(self.handle, self.addr + base_off, row)
        rnl._write(self.handle, self.addr + (EVRING0 - 1) * 8, [float(self.ev_seq)])

    def send_frame(self, cmd_mode, cam8, counts6, meta8, body_doubles, wait_ack_s=0.0, force=False):
        if not self.handle or not self.addr:
            return False
        if not force and not self.is_acked():
            return False
        self.seq += 1
        rnl._write(self.handle, self.addr + 5 * 8, [float(-self.seq)])
        block = (
            [float(cmd_mode)]
            + [float(x) for x in cam8]
            + [float(x) for x in counts6]
            + [float(x) for x in meta8]
            + [0.0]  # slot 31 padding before DATA0=32
        )
        block.extend(body_doubles)
        rnl._write(self.handle, self.addr + 7 * 8, block)
        rnl._write(self.handle, self.addr + 5 * 8, [float(self.seq)])
        if wait_ack_s > 0:
            deadline = time.perf_counter() + wait_ack_s
            while time.perf_counter() < deadline:
                head = rnl._read(self.handle, self.addr, 8)
                if head and int(head[6]) == self.seq:
                    return True
                time.sleep(0.008)
            return False
        return True

    def read_status(self):
        if not self.handle or not self.addr:
            return None
        meta = rnl._read(self.handle, self.addr + (OUT0 - 1) * 8, 2)
        if not meta:
            return None
        n = int(meta[1])
        if n <= 0 or n > OUT_MAX:
            return {}
        raw = rnl._read(self.handle, self.addr + (OUT0 + 1) * 8, n)
        if not raw:
            return {}
        txt = bytes(max(0, min(255, int(v))) for v in raw).decode("ascii", errors="ignore")
        out = {}
        for part in txt.split(";"):
            if "=" in part:
                k, v = part.split("=", 1)
                out[k] = v
        return out


def send_seed_launch(seed):
    conf = os.path.join(os.environ.get("APPDATA", os.path.expanduser("~")), "Arrowhead", "Helldivers", "hellbox")
    os.makedirs(conf, exist_ok=True)
    path = os.path.join(conf, "start-training.txt")
    tmp = path + ".tmp"
    text = f"HBSTART1\nid={uuid.uuid4().hex[:12]}\ntime={int(time.time())}\nseed={int(seed)}\nmode=solo\nwait=1\n"
    with open(tmp, "w", encoding="ascii") as fh:
        fh.write(text)
    os.replace(tmp, path)
    return path


def weight_qcolor(w, is_mask=False):
    if is_mask or w <= 0.01:
        return QtGui.QColor("#7f1d1d")
    if w >= 1.8:
        return QtGui.QColor("#16a34a")
    if w >= 1.2:
        return QtGui.QColor("#22c55e")
    if w >= 0.85:
        return QtGui.QColor("#38bdf8")
    if w >= 0.5:
        return QtGui.QColor("#f59e0b")
    return QtGui.QColor("#ea580c")


class HeatTimeline(QtWidgets.QWidget):
    seekRequested = QtCore.Signal(float)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setMinimumHeight(44)
        self.setCursor(QtCore.Qt.PointingHandCursor)
        self.t0 = 0.0
        self.t1 = 1.0
        self.cur_gt = 0.0
        self.spans = []
        self.overrides = {}
        self.events = []
        self._dragging = False

    def set_data(self, t0, t1, spans, events, overrides):
        self.t0, self.t1 = t0, max(t0 + 0.1, t1)
        self.spans, self.events, self.overrides = spans, events, overrides
        self.update()

    def set_gt(self, gt):
        self.cur_gt = gt
        self.update()

    def _x_to_gt(self, x):
        frac = max(0.0, min(1.0, x / max(1, self.width())))
        return self.t0 + frac * (self.t1 - self.t0)

    def mousePressEvent(self, e):
        if e.button() == QtCore.Qt.LeftButton:
            self._dragging = True
            self.seekRequested.emit(self._x_to_gt(e.position().x()))

    def mouseMoveEvent(self, e):
        if self._dragging:
            self.seekRequested.emit(self._x_to_gt(e.position().x()))

    def mouseReleaseEvent(self, e):
        self._dragging = False

    def paintEvent(self, _):
        p = QtGui.QPainter(self)
        w, h = self.width(), self.height()
        p.fillRect(0, 0, w, h, QtGui.QColor("#0b0f17"))
        span_t = max(0.1, self.t1 - self.t0)
        to_x = lambda t: (t - self.t0) / span_t * w  # noqa: E731

        for sp in self.spans:
            for wi, win in enumerate(sp["windows"]):
                x0 = to_x(win["t0"])
                x1 = to_x(min(win["t0"] + rec_score.P["step"], win["t1"]))
                key = f"{sp['life']}_{wi}"
                ov = self.overrides.get(key)
                wt = ov["weight"] if ov else win["weight"]
                p.fillRect(QtCore.QRectF(x0, 3, max(2.0, x1 - x0 - 1), 22), weight_qcolor(wt, wt <= 0.01))
                if ov:
                    p.setPen(QtGui.QPen(QtGui.QColor("#facc15"), 1.5))
                    p.drawRect(QtCore.QRectF(x0 + 0.5, 3.5, max(2.0, x1 - x0 - 2), 21))
            for mk in sp.get("masks") or []:
                x0, x1 = to_x(mk["t0"]), to_x(mk["t1"])
                p.fillRect(QtCore.QRectF(x0, 3, max(3.0, x1 - x0), 22), QtGui.QColor(127, 29, 29, 220))

        p.setPen(QtGui.QColor("#1e293b"))
        p.drawLine(0, 28, w, 28)
        for gt, kind in self.events:
            x = to_x(gt)
            col = "#ef4444" if kind == "dead" else "#f97316" if kind == "downed" else "#c084fc" if kind == "ff" else "#f87171"
            p.setBrush(QtGui.QColor(col))
            p.setPen(QtCore.Qt.NoPen)
            r = 4.0 if kind in ("dead", "downed") else 2.5
            p.drawEllipse(QtCore.QPointF(x, 36), r, r)

        cx = to_x(self.cur_gt)
        p.setPen(QtGui.QPen(QtGui.QColor("#ffffff"), 2))
        p.drawLine(QtCore.QPointF(cx, 0), QtCore.QPointF(cx, h))
        p.end()


def emit_weapon_tracers(sx, sy, sz, dx, dy, wp_name, enemies_sampled, ev_out):
    """老录像无原生 tracer 事件时的武器弹道兜底合成。"""
    fl = math.hypot(dx, dy)
    if fl < 0.01:
        return
    dx, dy = dx / fl, dy / fl
    base_ang = math.atan2(dy, dx)
    wp = (wp_name or "").lower()

    def raycast(ang, max_d):
        rx, ry = math.cos(ang), math.sin(ang)
        best_d, bounce = max_d, 0
        for eid, et_id, ex, ey, ez, _rot, _hp, _spd, ef in enemies_sampled:
            if ef & 1:
                continue
            vx, vy = ex - sx, ey - sy
            proj = vx * rx + vy * ry
            if 0.4 < proj < best_d:
                perp = abs(vx * ry - vy * rx)
                if perp < 1.05:
                    best_d = proj
                    bounce = 1 if et_id in (6, 7, 11, 16, 17, 18, 27, 40) else 0
        return sx + rx * best_d, sy + ry * best_d, sz - 0.12, bounce

    if "shotgun" in wp and "laser" not in wp and "arc" not in wp:
        tr_id = TRACER_IDS["shotgun_shrapnel_flachette"] if "01" in wp else TRACER_IDS["shotgun_shrapnel"]
        for k in (-2, -1, 0, 1, 2):
            ang = base_ang + math.radians(k * 3.8)
            tx, ty, tz, b = raycast(ang, 14.5)
            ev_out.append((1, sx, sy, sz, tx, ty, tz, tr_id, b))
    elif "mortar" in wp or "rpg" in wp or "law" in wp or "grenade" in wp:
        tx, ty, tz, _ = raycast(base_ang, 15.0)
        ev_out.append((1, sx, sy, sz + 0.35, tx, ty, tz, TRACER_IDS["rpg_trail"], 0))
        ev_out.append((2, tx, ty, max(0.2, tz), 4.0, 0, 0, 0, 0))
    elif "railgun" in wp:
        tx, ty, tz, b = raycast(base_ang, 24.0)
        ev_out.append((1, sx, sy, sz, tx, ty, tz, TRACER_IDS["railgun_trail"], b))
    elif "laser" in wp:
        tx, ty, tz, b = raycast(base_ang, 22.0)
        ev_out.append((1, sx, sy, sz, tx, ty, tz, TRACER_IDS["canister_trail"], b))
    elif "arc" in wp or "plasma" in wp:
        tx, ty, tz, b = raycast(base_ang, 15.0)
        ev_out.append((1, sx, sy, sz, tx, ty, tz, TRACER_IDS["plasma_trail"], b))
    elif "pistol" in wp or "revolver" in wp:
        tx, ty, tz, b = raycast(base_ang, 17.0)
        ev_out.append((1, sx, sy, sz, tx, ty, tz, TRACER_IDS["pistol_bullet"], b))
    elif "machinegun" in wp or "submachinegun" in wp:
        tx, ty, tz, b = raycast(base_ang, 20.0)
        ev_out.append((1, sx, sy, sz, tx, ty, tz, TRACER_IDS["minigun_tracer"], b))
    else:
        tr_id = TRACER_IDS["rifle_bullet_ap"] if ("marksman" in wp or "02" in wp) else TRACER_IDS["rifle_tracer"]
        tx, ty, tz, b = raycast(base_ang, 21.0)
        ev_out.append((1, sx, sy, sz, tx, ty, tz, tr_id, b))


def pack_interpolated_frame(
    fa, fb, track_a, alpha, cur_gt, t0, pending_evs, emit_shots,
    play_rate, paused, handshake_seed, need_raycast_z, prev_sent_eids,
    name_map=None, alloc_str=None, max_enemies=80,
):
    """打包 v4 数值帧（含 6DoF 镜头 / 玩家 / 怪物 / 载具炮塔 / 3D 抛射物 / 道具）+ 独立环形事件列表。"""
    name_map = name_map or {}
    alloc_str = alloc_str or (lambda _s: 0)

    # 1. 精确 6DoF 镜头（优先用 cam_exact）
    cea, ceb = fa.get("cam_exact"), fb.get("cam_exact")
    if cea and cea.get("exact"):
        if ceb and ceb.get("exact"):
            gx = cea["gx"] + (ceb["gx"] - cea["gx"]) * alpha
            gy = cea["gy"] + (ceb["gy"] - cea["gy"]) * alpha
            cx = cea["cx"] + (ceb["cx"] - cea["cx"]) * alpha
            cy = cea["cy"] + (ceb["cy"] - cea["cy"]) * alpha
            cz = cea["cz"] + (ceb["cz"] - cea["cz"]) * alpha
            spin = shortest_deg_lerp(cea["spin"], ceb["spin"], alpha)
            ang = cea["angle"] + (ceb["angle"] - cea["angle"]) * alpha
            dist = cea["dist"] + (ceb["dist"] - cea["dist"]) * alpha
        else:
            gx, gy, cx, cy, cz = cea["gx"], cea["gy"], cea["cx"], cea["cy"], cea["cz"]
            spin, ang, dist = cea["spin"], cea["angle"], cea["dist"]
        cam8 = (gx, gy, spin, dist, cx, cy, cz, abs(ang) if ang > 1 else 65.0)
    else:
        ca, cb = fa["cam"], fb["cam"]
        if ca and (ca[0] != 0 or ca[1] != 0):
            if cb and (cb[0] != 0 or cb[1] != 0):
                gx = ca[0] + (cb[0] - ca[0]) * alpha
                gy = ca[1] + (cb[1] - ca[1]) * alpha
                spin = shortest_deg_lerp(ca[4], cb[4], alpha)
            else:
                gx, gy, spin = ca[0], ca[1], ca[4]
        else:
            loc = next((p for p in fa["players"] if p["local"] and not p["dead"]), None) or (fa["players"][0] if fa["players"] else None)
            gx, gy, spin = (loc["x"], loc["y"], -45.0) if loc else (0.0, 0.0, -45.0)
        cam8 = (gx, gy, spin, 17.0, 0.0, 0.0, 0.0, -65.0)

    # 2. Players (18 doubles each)
    pb_map = {p["id"]: p for p in fb["players"]}
    body = []
    p_interp = []
    p_by_id = {}
    for pa in fa["players"][:8]:
        pb = pb_map.get(pa["id"])
        if pb and math.hypot(pb["x"] - pa["x"], pb["y"] - pa["y"]) < 4.0:
            x = pa["x"] + (pb["x"] - pa["x"]) * alpha
            y = pa["y"] + (pb["y"] - pa["y"]) * alpha
            z = pa["z"] + (pb["z"] - pa["z"]) * alpha
            vx = pa["vx"] + (pb["vx"] - pa["vx"]) * alpha
            vy = pa["vy"] + (pb["vy"] - pa["vy"]) * alpha
            dot = pa["fx"] * pb["fx"] + pa["fy"] * pb["fy"]
            if dot < 0.34:
                fx, fy = pb["fx"], pb["fy"]
            else:
                fx = pa["fx"] + (pb["fx"] - pa["fx"]) * alpha
                fy = pa["fy"] + (pb["fy"] - pa["fy"]) * alpha
        else:
            x, y, z, vx, vy, fx, fy = pa["x"], pa["y"], pa["z"], pa["vx"], pa["vy"], pa["fx"], pa["fy"]

        flags = (
            (1 if pa["local"] else 0) | (2 if pa["dn"] else 0) | (4 if pa["dead"] else 0)
            | (8 if pa["dg"] else 0) | (16 if pa["fire"] else 0) | (32 if pa["aim"] else 0)
            | (64 if pa["shot"] else 0) | (128 if pa["melee"] else 0)
        )
        wp_id = weapon_to_id(pa["wp"])
        body.extend((
            float(pa["id"]), x, y, z, fx, fy, vx, vy, float(flags), float(wp_id),
            float(pa["veh"]), float(pa["seat"]),
            pa["hp"], pa.get("mhp", 100.0), pa["sh"], pa["rnd"], pa.get("mag", 0.0), float(pa["slot"]),
        ))
        pi = {
            "id": pa["id"], "x": x, "y": y, "z": z, "fx": fx, "fy": fy,
            "wp": pa["wp"], "dead": pa["dead"], "shot": pa["shot"],
        }
        p_interp.append(pi)
        p_by_id[pa["id"]] = pi

    # 3. Enemies (9 doubles each)
    enemies_sampled = []
    for en in fa["enemies"]:
        eid = en[0]
        d_gt = track_a.e_dead_gt.get(eid)
        if d_gt is not None and (cur_gt - d_gt) > 1.2:
            continue
        s = track_a.sample_enemy(eid, cur_gt)
        if s is None:
            continue
        et_id, ex, ey, ez, rot, hp, spd, ef = s
        enemies_sampled.append((eid, et_id, ex, ey, ez, rot, hp, spd, ef))

    def _en_sort_key(item):
        eid, _, ex, ey, *_ = item
        return math.hypot(ex - gx, ey - gy) - (10.0 if eid in prev_sent_eids else 0.0)

    enemies_sampled.sort(key=_en_sort_key)
    enemies_sampled = enemies_sampled[:max_enemies]
    new_sent_eids = {item[0] for item in enemies_sampled}
    for eid, et_id, ex, ey, ez, rot, hp, spd, ef in enemies_sampled:
        body.extend((float(eid), float(et_id), ex, ey, ez, rot, hp, spd, float(ef)))

    # 4. Vehicles (9 doubles each, normalized [0,1) rot & trot!)
    vb_map = {v["id"]: v for v in fb.get("vehicles") or ()}
    v_count = 0
    for va in (fa.get("vehicles") or ())[:16]:
        vt_id = VEHICLE_IDS.get(va["type"], 0)
        if vt_id == 0:
            continue
        rn_a = va.get("rot_norm", va.get("rot", 0.0) / (2.0 * math.pi))
        trn_a = va.get("trot_norm", va.get("trot", 0.0) / (2.0 * math.pi))
        vb = vb_map.get(va["id"])
        if vb and math.hypot(vb["x"] - va["x"], vb["y"] - va["y"]) < 4.0:
            vx = va["x"] + (vb["x"] - va["x"]) * alpha
            vy = va["y"] + (vb["y"] - va["y"]) * alpha
            vz = va["z"] + (vb["z"] - va["z"]) * alpha
            rn_b = vb.get("rot_norm", vb.get("rot", 0.0) / (2.0 * math.pi))
            trn_b = vb.get("trot_norm", vb.get("trot", 0.0) / (2.0 * math.pi))
            vrot = shortest_norm_lerp(rn_a, rn_b, alpha)
            vtrot = shortest_norm_lerp(trn_a, trn_b, alpha)
        else:
            vx, vy, vz, vrot, vtrot = va["x"], va["y"], va["z"], rn_a % 1.0, trn_a % 1.0
        body.extend((float(va["id"]), float(vt_id), vx, vy, vz, vrot, vtrot, va["hp"], float(va["flags"])))
        v_count += 1

    # 5. Projectiles & Area Effects (7 doubles each)
    prb_map = {pr["id"]: pr for pr in fb.get("projectiles") or ()}
    pj_count = 0
    for pra in (fa.get("projectiles") or ())[:32]:
        pr_id = PROJECTILE_IDS.get(pra["path"], 0)
        if pr_id == 0:
            continue
        prb = prb_map.get(pra["id"])
        if prb and math.hypot(prb["x"] - pra["x"], prb["y"] - pra["y"]) < 8.0:
            px = pra["x"] + (prb["x"] - pra["x"]) * alpha
            py = pra["y"] + (prb["y"] - pra["y"]) * alpha
            pz = pra["z"] + (prb["z"] - pra["z"]) * alpha
            prot = shortest_norm_lerp(pra["rot_norm"], prb["rot_norm"], alpha)
        else:
            px, py, pz, prot = pra["x"], pra["y"], pra["z"], pra["rot_norm"] % 1.0
        body.extend((float(pra["id"]), float(pr_id), px, py, pz, prot, float(pra["flags"])))
        pj_count += 1

    # 6. Props: beacons / hellpods / extraction (8 doubles each)
    ppb_map = {pp["id"]: pp for pp in fb.get("props") or ()}
    pp_count = 0
    for ppa in (fa.get("props") or ())[:24]:
        kind = ppa.get("kind", 0)
        prop_id = PROP_IDS.get(ppa.get("path") or "", 0)
        if prop_id == 0:
            prop_id = 2 if kind == 3 else (3 if kind == 4 else 1)
        ppb = ppb_map.get(ppa["id"])
        if ppb and math.hypot(ppb["x"] - ppa["x"], ppb["y"] - ppa["y"]) < 6.0:
            px = ppa["x"] + (ppb["x"] - ppa["x"]) * alpha
            py = ppa["y"] + (ppb["y"] - ppa["y"]) * alpha
            pz = ppa["z"] + (ppb["z"] - ppa["z"]) * alpha
            prot = shortest_norm_lerp(ppa["rot_norm"], ppb["rot_norm"], alpha)
            tm = ppa["timer"] + (ppb["timer"] - ppa["timer"]) * alpha
        else:
            px, py, pz, prot, tm = ppa["x"], ppa["y"], ppa["z"], ppa["rot_norm"] % 1.0, ppa["timer"]
        body.extend((float(ppa["id"]), float(prop_id), px, py, pz, prot, tm, float(kind)))
        pp_count += 1

    # 7. 独立事件环形队列（v4 全事件：tracer / explosion_v4 / anim / sound / particle / killfeed）
    ev_out = []
    has_native_tracer = False
    has_v4_expl = any(e["k"] == "explosion_v4" for e in pending_evs)
    has_v4_kf = any(e["k"] == "killfeed" for e in pending_evs)

    for ev in pending_evs:
        k = ev["k"]
        if k == "tracer":
            has_native_tracer = True
            tr_id = TRACER_IDS.get(ev.get("aux") or ev.get("tracer"), 1)
            tz = ev.get("tz") if ev.get("tz") is not None else max(0.3, ev["z"])
            bnc = 1 if (ev.get("bounce") or (ev.get("val") or 0) > 0) else 0
            ev_out.append((1, ev["x"], ev["y"], ev["z"], ev["tx"], ev["ty"], tz, tr_id, bnc))
        elif k == "explosion_v4":
            fx_slot = alloc_str(ev.get("effect")) if ev.get("effect") else 0
            sn_slot = alloc_str(ev.get("audio")) if ev.get("audio") else 0
            ev_out.append((2, ev["x"], ev["y"], ev["z"], ev.get("val", 4.0), fx_slot, sn_slot, 0, 0))
        elif k == "explosion" and not has_v4_expl:
            ev_out.append((2, ev["x"], ev["y"], ev["z"], ev.get("val", 4.0), 0, 0, 0, 0))
        elif k == "anim":
            an_slot = alloc_str(ev.get("ev"))
            if an_slot:
                ev_out.append((3, ev["id"], 1 if ev.get("is_enemy") else 0, an_slot, 0, 0, 0, 0, 0))
        elif k == "melee" and ev.get("a") is not None:
            an_slot = alloc_str("melee")
            ev_out.append((3, ev["a"], 0, an_slot, 0, 0, 0, 0, 0))
        elif k == "sound":
            sn_slot = alloc_str(ev.get("aux") or ev.get("sound"))
            if sn_slot:
                ev_out.append((4, ev["x"], ev["y"], ev["z"], sn_slot, 0, 0, 0, 0))
        elif k == "particle":
            fx_slot = alloc_str(ev.get("effect"))
            if fx_slot:
                ev_out.append((5, ev["x"], ev["y"], ev["z"], fx_slot, 0, 0, 0, 0))
        elif k == "killfeed" or (not has_v4_kf and k in ("kill_by", "downed", "up")):
            col_id, kf_txt = format_killfeed(ev, max(0.0, ev["gt"] - t0), name_map)
            if kf_txt:
                kf_slot = alloc_str(kf_txt)
                if kf_slot:
                    ev_out.append((6, col_id, kf_slot, 0, 0, 0, 0, 0, 0))
        elif k == "shot" and not has_native_tracer:
            dx, dy = ev["tx"], ev["ty"]
            if math.hypot(dx, dy) < 0.01 and ev["a"] in p_by_id:
                dx, dy = p_by_id[ev["a"]]["fx"], p_by_id[ev["a"]]["fy"]
            wp_s = ev["aux"] or (p_by_id[ev["a"]]["wp"] if ev["a"] in p_by_id else "")
            emit_weapon_tracers(ev["x"], ev["y"], max(0.9, ev["z"]), dx, dy, wp_s, enemies_sampled, ev_out)

    if emit_shots and not has_native_tracer and not any(e["k"] == "shot" for e in pending_evs):
        for pi in p_interp:
            if pi["shot"] and not pi["dead"]:
                fl = math.hypot(pi["fx"], pi["fy"])
                if fl > 0.01:
                    dx, dy = pi["fx"] / fl, pi["fy"] / fl
                    emit_weapon_tracers(
                        pi["x"] + dx * 0.65, pi["y"] + dy * 0.65, pi["z"] + 1.12,
                        dx, dy, pi["wp"], enemies_sampled, ev_out,
                    )

    m = fa["mission"]
    meta8 = (
        max(0.0, cur_gt - t0),
        float(max(0, m[1])), float(max(0, m[2])), float(m[4]),
        float(play_rate), 1.0 if paused else 0.0,
        float(handshake_seed), 1.0 if need_raycast_z else 0.0,
    )
    counts6 = (len(p_interp), len(enemies_sampled), v_count, pj_count, pp_count, 0)
    return cam8, counts6, meta8, body, ev_out[:48], new_sent_eids


class ReplayPlayerWindow(QtWidgets.QWidget):
    def __init__(self, initial_path=None):
        super().__init__()
        self.setWindowTitle("HellBox 3D 原引擎回放器 v4（方案 A 全真轨）")
        self.setWindowFlags(self.windowFlags() | QtCore.Qt.WindowStaysOnTopHint)
        self.resize(980, 224)
        self.setStyleSheet("""
            QWidget { background: #101622; color: #e6edf7; font-family: 'Microsoft YaHei'; font-size: 12px; }
            QPushButton { background: #1a2436; border: 1px solid #2b3a54; border-radius: 5px; padding: 5px 9px; }
            QPushButton:hover { border-color: #38bdf8; background: #223049; }
            QPushButton[role="good"] { background: #143624; border-color: #22c55e; color: #bbf7d0; }
            QPushButton[role="warn"] { background: #3b2a10; border-color: #f59e0b; color: #fef08a; }
            QPushButton[role="bad"]  { background: #3c161a; border-color: #ef4444; color: #fecaca; }
            QPushButton[role="accent"] { background: #12314a; border-color: #38bdf8; color: #bae6fd; }
            QLineEdit { background: #0a0f18; border: 1px solid #2b3a54; border-radius: 5px; padding: 4px 7px; }
            QLabel[muted="true"] { color: #8b9bb4; }
        """)

        self.mb = ReplayMailboxV4()
        self.reader = None
        self.score_gm = None
        self.overrides = {}
        self.jump_events = []
        self.playing = False
        self.replay_on = False
        self.cam_mode = "replay"
        self.speed_idx = 2
        self.cur_ci = 0
        self.cur_fi = 0
        self.cur_gt = 0.0
        self.handshake_seed = -1
        self._last_tick = time.perf_counter()
        self._last_hb = 0.0
        self._last_sg_push = 0.0
        self._last_emitted_fi = (-1, -1)
        self._prev_sent_eids = set()

        self._tracks = collections.OrderedDict()
        self._prefetch_pool = concurrent.futures.ThreadPoolExecutor(max_workers=1)
        self._prefetch_fut = {}

        self._build_ui()

        self.timer = QtCore.QTimer(self)
        self.timer.setTimerType(QtCore.Qt.PreciseTimer)
        self.timer.timeout.connect(self._on_tick)
        self.timer.start(16)

        self.status_timer = QtCore.QTimer(self)
        self.status_timer.timeout.connect(self._poll_status)
        self.status_timer.start(500)

        if initial_path and os.path.exists(initial_path):
            QtCore.QTimer.singleShot(100, lambda: self.load_file(initial_path))

    def _build_ui(self):
        lay = QtWidgets.QVBoxLayout(self)
        lay.setContentsMargins(10, 8, 10, 8)
        lay.setSpacing(6)

        r1 = QtWidgets.QHBoxLayout()
        self.btn_open = QtWidgets.QPushButton("📂 打开录像 (.hdrec / .jsonl.gz)")
        self.btn_open.clicked.connect(self._pick_file)
        self.btn_seed = QtWidgets.QPushButton("🚀 同种子进图")
        self.btn_seed.setProperty("role", "accent")
        self.btn_seed.clicked.connect(self._launch_seed)
        self.btn_conn = QtWidgets.QPushButton("🔗 接管游戏 3D 回放")
        self.btn_conn.setProperty("role", "good")
        self.btn_conn.clicked.connect(self._toggle_replay)
        self.btn_cam = QtWidgets.QPushButton("🎥 镜头：跟随录像")
        self.btn_cam.clicked.connect(self._toggle_cam)
        self.lbl_status = QtWidgets.QLabel("未加载录像")
        self.lbl_status.setProperty("muted", "true")
        r1.addWidget(self.btn_open)
        r1.addWidget(self.btn_seed)
        r1.addWidget(self.btn_conn)
        r1.addWidget(self.btn_cam)
        r1.addWidget(self.lbl_status, 1)
        lay.addLayout(r1)

        self.timeline = HeatTimeline()
        self.timeline.seekRequested.connect(self._seek_gt)
        lay.addWidget(self.timeline)

        r3 = QtWidgets.QHBoxLayout()
        self.btn_play = QtWidgets.QPushButton("▶ 播放 [Space]")
        self.btn_play.setProperty("role", "accent")
        self.btn_play.clicked.connect(self._toggle_play)
        btn_b5 = QtWidgets.QPushButton("-5s")
        btn_b5.clicked.connect(lambda: self._seek_gt(self.cur_gt - 5))
        btn_f5 = QtWidgets.QPushButton("+5s")
        btn_f5.clicked.connect(lambda: self._seek_gt(self.cur_gt + 5))
        self.btn_spd = QtWidgets.QPushButton("1.0x")
        self.btn_spd.clicked.connect(self._cycle_speed)
        self.lbl_time = QtWidgets.QLabel("00:00.0 / 00:00.0")
        self.lbl_time.setMinimumWidth(125)
        btn_pe = QtWidgets.QPushButton("◀ 上一红点")
        btn_pe.setProperty("role", "bad")
        btn_pe.clicked.connect(self._prev_ev)
        btn_ne = QtWidgets.QPushButton("下一红点 ▶")
        btn_ne.setProperty("role", "bad")
        btn_ne.clicked.connect(self._next_ev)
        self.lbl_score = QtWidgets.QLabel("分数：-")
        r3.addWidget(self.btn_play)
        r3.addWidget(btn_b5)
        r3.addWidget(btn_f5)
        r3.addWidget(self.btn_spd)
        r3.addWidget(self.lbl_time)
        r3.addWidget(btn_pe)
        r3.addWidget(btn_ne)
        r3.addWidget(self.lbl_score, 1)
        lay.addLayout(r3)

        r4 = QtWidgets.QHBoxLayout()
        b1 = QtWidgets.QPushButton("⭐ 极品 2.5 [1]")
        b1.setProperty("role", "good")
        b1.clicked.connect(lambda: self._mark_win(2.5, "highlight"))
        b2 = QtWidgets.QPushButton("✅ 正常 1.0 [2]")
        b2.clicked.connect(lambda: self._mark_win(1.0, "normal"))
        b3 = QtWidgets.QPushButton("⚠️ 偏弱 0.3 [3]")
        b3.setProperty("role", "warn")
        b3.clicked.connect(lambda: self._mark_win(0.3, "weak"))
        b4 = QtWidgets.QPushButton("🚫 排除 0.0 [4]")
        b4.setProperty("role", "bad")
        b4.clicked.connect(lambda: self._mark_win(0.0, "mask"))
        self.edit_note = QtWidgets.QLineEdit()
        self.edit_note.setPlaceholderText("备注（如：Q转帅 / 救人抗伤 / 贴墙摸鱼）")
        btn_exp = QtWidgets.QPushButton("💾 导出 .review.json")
        btn_exp.clicked.connect(self._export_review)
        r4.addWidget(b1)
        r4.addWidget(b2)
        r4.addWidget(b3)
        r4.addWidget(b4)
        r4.addWidget(self.edit_note, 1)
        r4.addWidget(btn_exp)
        lay.addLayout(r4)

    def keyPressEvent(self, e):
        if self.edit_note.hasFocus():
            return super().keyPressEvent(e)
        k = e.key()
        if k == QtCore.Qt.Key_Space:
            self._toggle_play()
        elif k == QtCore.Qt.Key_J:
            self._seek_gt(self.cur_gt - 5)
        elif k == QtCore.Qt.Key_L:
            self._seek_gt(self.cur_gt + 5)
        elif k == QtCore.Qt.Key_1:
            self._mark_win(2.5, "highlight")
        elif k == QtCore.Qt.Key_2:
            self._mark_win(1.0, "normal")
        elif k == QtCore.Qt.Key_3:
            self._mark_win(0.3, "weak")
        elif k == QtCore.Qt.Key_4:
            self._mark_win(0.0, "mask")
        else:
            super().keyPressEvent(e)

    def _get_track(self, ci):
        tr = self._tracks.get(ci)
        if tr is not None:
            self._tracks.move_to_end(ci)
            return tr
        fut = self._prefetch_fut.pop(ci, None)
        if fut is not None:
            tr = fut.result()
        else:
            tr = ChunkSmoothTrack(self.reader.decode_chunk(ci))
        self._tracks[ci] = tr
        while len(self._tracks) > 3:
            self._tracks.popitem(last=False)
        return tr

    def _maybe_prefetch(self, ci):
        nxt = ci + 1
        if not self.reader or nxt >= len(self.reader.index):
            return
        if nxt in self._tracks or nxt in self._prefetch_fut:
            return
        rd = self.reader
        self._prefetch_fut[nxt] = self._prefetch_pool.submit(lambda: ChunkSmoothTrack(rd.decode_chunk(nxt)))

    def _pick_file(self):
        p, _ = QtWidgets.QFileDialog.getOpenFileName(
            self, "选择录像文件", r"P:\Claude\Recoding\shrunk", "HellBox 录像 (*.hdrec *.jsonl.gz)"
        )
        if p:
            self.load_file(p)

    def load_file(self, path):
        if path.endswith(".jsonl.gz"):
            dst = path.replace(".jsonl.gz", ".hdrec")
            need = not os.path.exists(dst)
            if not need:
                try:
                    rd_chk = hdrec.HdrecReader(dst)
                    need = rd_chk.version < 4
                    rd_chk.close()
                except Exception:
                    need = True
            if need:
                self.lbl_status.setText("正在转换/升级 .jsonl.gz → .hdrec v4 ...")
                QtWidgets.QApplication.processEvents()
                hdrec.convert_jsonl_to_hdrec(path, dst)
            path = dst

        if self.reader:
            self.reader.close()
        self._tracks.clear()
        self._prefetch_fut.clear()
        self._prev_sent_eids.clear()
        try:
            self.reader = hdrec.HdrecReader(path)
        except ValueError:
            src_gz = path.replace(".hdrec", ".jsonl.gz")
            if os.path.exists(src_gz):
                self.lbl_status.setText("检测到旧版 .hdrec，正在自动重建为 v4 ...")
                QtWidgets.QApplication.processEvents()
                hdrec.convert_jsonl_to_hdrec(src_gz, path)
                self.reader = hdrec.HdrecReader(path)
            else:
                raise

        self.lbl_status.setText("正在本地快速打分...")
        QtWidgets.QApplication.processEvents()
        G = hdrec.read_for_score(path)
        self.score_gm = rec_score.score_game(G)
        rec_score.finish([self.score_gm])

        evs = []
        for L in G["lives"].values():
            if not L.local:
                continue
            for t in rec_score.pulses(L.hurt, 1.0):
                evs.append((t, "hurt"))
            for t in L.downs:
                evs.append((t, "downed"))
            for t in rec_score.pulses(L.ff, 1.0):
                evs.append((t, "ff"))
            if L.t_dead is not None:
                evs.append((L.t_dead, "dead"))
        evs.sort()
        self.jump_events = evs
        self.overrides = {}
        self.timeline.set_data(self.reader.t0, self.reader.t1, self.score_gm["spans"], evs, self.overrides)

        g = self.reader.header.get("game") or {}
        fac = FACTION_ZH.get(g.get("enemy"), "未知")
        self.lbl_status.setText(
            f"{os.path.basename(path)} (v{self.reader.version}, {os.path.getsize(path) / 1e6:.2f}MB) | {fac} N{g.get('difficulty')} "
            f"seed={g.get('seed')} | 有效段 {len(self.score_gm['spans'])} 条"
        )
        start_gt = self.score_gm["spans"][0]["t0"] if self.score_gm["spans"] else self.reader.t0
        self._seek_gt(start_gt)
        if self.replay_on:
            self._push_meta()

    def _push_meta(self, strats_map=None):
        if not self.reader:
            return
        try:
            self.mb.send_meta_block(
                name_map=self.reader.header.get("player_names") or {},
                app_map=self.reader.header.get("appearances") or {},
                strats_map=strats_map,
            )
        except Exception:
            pass

    def _launch_seed(self):
        if not self.reader:
            return
        seed = (self.reader.header.get("game") or {}).get("seed")
        if seed is None:
            QtWidgets.QMessageBox.warning(self, "无种子", "这份录像文件头里没有任务种子。")
            return
        send_seed_launch(seed)
        self.lbl_status.setText(f"已发送单人同种子进图请求 (seed={seed})：若游戏在飞船上将自动进入同一张 3D 地图！")

    def _cmd_mode(self):
        return 2 if self.cam_mode == "free" else 1

    def _exit_replay_ui(self, msg):
        self.playing = False
        self.replay_on = False
        self.btn_play.setText("▶ 播放 [Space]")
        self.btn_conn.setText("🔗 接管游戏 3D 回放")
        self.btn_conn.setProperty("role", "good")
        self.btn_conn.style().polish(self.btn_conn)
        self.lbl_status.setText(msg)

    def _toggle_replay(self):
        if not self.reader:
            QtWidgets.QMessageBox.information(self, "提示", "请先打开一份 .hdrec 或 .jsonl.gz 录像。")
            return
        if not self.replay_on:
            try:
                self.mb.connect()
                st = self.mb.read_status() or {}
                if st.get("game") != "1":
                    QtWidgets.QMessageBox.information(
                        self, "请先进图",
                        "已连上游戏，但你现在还在飞船或菜单里。\n\n请先点「🚀 同种子进图」，等人物落地进关卡后再点「🔗 接管游戏 3D 回放」！"
                    )
                    return
                if st.get("mp") == "1":
                    QtWidgets.QMessageBox.warning(
                        self, "联机保护已拦截",
                        "检测到当前房间有多名联机玩家！为避免同步清怪影响队友，3D 回放仅允许在单人任务中启用。"
                    )
                    return
                try:
                    self.handshake_seed = int(st.get("seed", "-1"))
                except ValueError:
                    self.handshake_seed = -1
                self._push_meta()
                acked = self._push_interpolated_frame([], emit_shots=False, wait_ack_s=0.6, force=True)
                if not acked:
                    QtWidgets.QMessageBox.warning(
                        self, "未收到游戏回执",
                        "写入了接管帧，但游戏内 0.6 秒未回应。\n请确认已进入任务画面（非暂停/加载）。"
                    )
                    return
                self.replay_on = True
                self.btn_conn.setText("⏹ 退出 3D 回放")
                self.btn_conn.setProperty("role", "bad")
                self.btn_conn.style().polish(self.btn_conn)
                if not self.playing:
                    self._toggle_play()
                self.lbl_status.setText("✅ 已接管游戏 3D 视角与原版风格 HUD（v4 方案 A 全真轨模式）！")
            except Exception as e:
                QtWidgets.QMessageBox.warning(self, "连接失败", str(e))
        else:
            try:
                self.mb.send_frame(0, (0, 0, -45, 17, 0, 0, 0, -65), (0, 0, 0, 0, 0, 0), (0, 0, 0, 0, 0, 1, -1, 0), [], wait_ack_s=0.4, force=True)
            except Exception:
                pass
            self._exit_replay_ui("已退出 3D 回放并恢复原游戏视角与原版 HUD")

    def _toggle_cam(self):
        self.cam_mode = "free" if self.cam_mode == "replay" else "replay"
        self.btn_cam.setText("🎥 镜头：跟随录像" if self.cam_mode == "replay" else "🎥 镜头：自由原版")
        if self.replay_on:
            try:
                self._push_interpolated_frame([], emit_shots=False, force=True)
            except Exception:
                pass

    def _toggle_play(self):
        if not self.reader:
            return
        self.playing = not self.playing
        self._last_tick = time.perf_counter()
        self.btn_play.setText("⏸ 暂停 [Space]" if self.playing else "▶ 播放 [Space]")
        if self.replay_on:
            try:
                self._push_interpolated_frame([], emit_shots=False, force=True)
            except Exception:
                pass

    def _cycle_speed(self):
        self.speed_idx = (self.speed_idx + 1) % len(SPEEDS)
        self.btn_spd.setText(f"{SPEEDS[self.speed_idx]:g}x")

    def _seek_gt(self, gt):
        if not self.reader:
            return
        gt = max(self.reader.t0, min(self.reader.t1, gt))
        ci, fi, fr = self.reader.seek(gt)
        self.cur_ci, self.cur_fi = ci, fi
        self.cur_gt = fr["gt"] if fr else gt
        self._last_emitted_fi = (ci, fi)
        self._prev_sent_eids.clear()
        self.timeline.set_gt(self.cur_gt)
        self._update_hud()
        if self.replay_on and fr:
            try:
                if fr.get("strats"):
                    self._push_meta(fr["strats"])
                self._push_interpolated_frame([], emit_shots=False, force=True)
            except Exception:
                pass

    def _prev_ev(self):
        for gt, _ in reversed(self.jump_events):
            if gt < self.cur_gt - 0.5:
                self._seek_gt(gt - 2.0)
                return

    def _next_ev(self):
        for gt, _ in self.jump_events:
            if gt > self.cur_gt + 2.2:
                self._seek_gt(gt - 2.0)
                return

    def _current_window(self):
        if not self.score_gm:
            return None, None, None
        for sp in self.score_gm["spans"]:
            wins = sp.get("windows") or []
            if not wins:
                continue
            if sp["t0"] <= self.cur_gt <= sp["t1"]:
                for wi, w in enumerate(wins):
                    if w["t0"] <= self.cur_gt <= min(w["t0"] + rec_score.P["step"], w["t1"]) + 0.05:
                        return sp, wi, w
                return sp, 0, wins[0]
        return None, None, None

    def _mark_win(self, weight, tag):
        sp, wi, w = self._current_window()
        if sp is None:
            return
        key = f"{sp['life']}_{wi}"
        self.overrides[key] = {
            "life": sp["life"], "t0": w["t0"], "t1": w["t1"],
            "algo_weight": w["weight"], "weight": weight, "tag": tag,
            "note": self.edit_note.text().strip(),
        }
        self.timeline.update()
        self._update_hud()

    def _export_review(self):
        if not self.reader:
            return
        dst = self.reader.path.replace(".hdrec", ".review.json")
        payload = {
            "version": 2,
            "file": os.path.basename(self.reader.path),
            "full_path": self.reader.path,
            "window_overrides": list(self.overrides.values()),
            "params": rec_score.P,
        }
        with open(dst, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, ensure_ascii=False, indent=2)
        self.lbl_status.setText(f"已保存人工校准：{dst}（共 {len(self.overrides)} 条修改）")

    def _update_hud(self):
        if not self.reader:
            return
        rel, tot = self.cur_gt - self.reader.t0, self.reader.t1 - self.reader.t0
        fmt = lambda s: f"{int(max(0, s) // 60):02d}:{max(0, s) % 60:04.1f}"  # noqa: E731
        self.lbl_time.setText(f"{fmt(rel)} / {fmt(tot)}")
        sp, wi, w = self._current_window()
        if sp and w:
            ov = self.overrides.get(f"{sp['life']}_{wi}")
            wt = ov["weight"] if ov else w["weight"]
            mark = " ✎人工" if ov else ""
            self.lbl_score.setText(
                f"命{sp['life']} | {PHASE_ZH.get(w['phase'], w['phase'])} | 原分 {w['raw']} | 权重 {wt:.2f}{mark} | 威胁 {w['threat']}"
            )
        else:
            self.lbl_score.setText("非训练有效段（过场/阵亡/尾段）")

    def _push_interpolated_frame(self, pending_evs, emit_shots=True, wait_ack_s=0.0, force=False):
        if not self.reader:
            return False
        track_a = self._get_track(self.cur_ci)
        fs_a = track_a.frames
        if not (0 <= self.cur_fi < len(fs_a)):
            return False
        fa = fs_a[self.cur_fi]
        if self.cur_fi + 1 < len(fs_a):
            fb = fs_a[self.cur_fi + 1]
        elif self.cur_ci + 1 < len(self.reader.index):
            fs_b = self._get_track(self.cur_ci + 1).frames
            fb = fs_b[0] if fs_b else fa
        else:
            fb = fa

        now = time.perf_counter()
        if fa.get("strats") and (now - self._last_sg_push) >= 0.45:
            self._last_sg_push = now
            self._push_meta(fa["strats"])

        gt_a, gt_b = fa["gt"], fb["gt"]
        alpha = max(0.0, min(1.0, (self.cur_gt - gt_a) / (gt_b - gt_a))) if gt_b > gt_a + 1e-5 else 0.0
        rate = SPEEDS[self.speed_idx] if self.playing else 0.0
        cam8, counts6, meta8, body, ev_out, new_sent = pack_interpolated_frame(
            fa, fb, track_a, alpha, self.cur_gt, self.reader.t0,
            pending_evs, emit_shots, rate, not self.playing,
            self.handshake_seed, not self.reader.enemy_z, self._prev_sent_eids,
            name_map=self.reader.header.get("player_names") or {},
            alloc_str=self.mb.alloc_str_slot,
        )
        if ev_out:
            self.mb.push_events(ev_out)
        ok = self.mb.send_frame(self._cmd_mode(), cam8, counts6, meta8, body, wait_ack_s=wait_ack_s, force=force)
        if ok:
            self._prev_sent_eids = new_sent
        return ok

    def _on_tick(self):
        now = time.perf_counter()
        dt = min(0.08, now - self._last_tick)
        self._last_tick = now
        if not self.reader:
            return

        if not self.playing:
            if self.replay_on and (now - self._last_hb) >= 0.10:
                self._last_hb = now
                try:
                    self._push_interpolated_frame([], emit_shots=False)
                except Exception as exc:
                    self._exit_replay_ui(f"与游戏连接断开（{exc}）")
            return

        target_gt = self.cur_gt + dt * SPEEDS[self.speed_idx]
        if target_gt >= self.reader.t1:
            self.playing = False
            self.btn_play.setText("▶ 播放 [Space]")
            return

        collected_evs = []
        while True:
            tr = self._get_track(self.cur_ci)
            fs = tr.frames
            if len(fs) > 0 and self.cur_fi >= int(len(fs) * 0.70):
                self._maybe_prefetch(self.cur_ci)
            if self.cur_fi + 1 < len(fs):
                if fs[self.cur_fi + 1]["gt"] <= target_gt:
                    self.cur_fi += 1
                    collected_evs.extend(fs[self.cur_fi]["events"])
                else:
                    break
            elif self.cur_ci + 1 < len(self.reader.index):
                fs2 = self._get_track(self.cur_ci + 1).frames
                if fs2 and fs2[0]["gt"] <= target_gt:
                    self.cur_ci += 1
                    self.cur_fi = 0
                    collected_evs.extend(fs2[0]["events"])
                else:
                    break
            else:
                break

        self.cur_gt = target_gt
        self.timeline.set_gt(self.cur_gt)
        self._update_hud()

        if self.replay_on:
            cur_key = (self.cur_ci, self.cur_fi)
            emit_shots = (cur_key != self._last_emitted_fi)
            self._last_emitted_fi = cur_key
            try:
                self._push_interpolated_frame(collected_evs, emit_shots=emit_shots)
            except Exception as exc:
                self._exit_replay_ui(f"与游戏连接断开（{exc}）")

    def _poll_status(self):
        if not self.mb.handle:
            return
        try:
            st = self.mb.read_status()
            if st and self.reader:
                want_race = FACTION_EN.get((self.reader.header.get("game") or {}).get("enemy"), "")
                cur_race = st.get("race", "none")
                warn = "" if (not want_race or cur_race == want_race or cur_race == "none") else f" ⚠当前图阵营({cur_race})≠录像({want_race})，请点同种子进图!"
                if st.get("mp") == "1":
                    warn += " ⚠联机房禁止回放"
                self.setWindowTitle(
                    f"HellBox 3D 回放 v4 | 游戏:{'局内' if st.get('game') == '1' else '飞船/菜单'} "
                    f"木偶(人{st.get('p', 0)}/怪{st.get('e', 0)}/车{st.get('v', 0)}/弹{st.get('pj', 0)}/具{st.get('pp', 0)}){warn}"
                )
        except Exception:
            pass

    def closeEvent(self, e):
        if self.replay_on:
            try:
                self.mb.send_frame(0, (0, 0, -45, 17, 0, 0, 0, -65), (0, 0, 0, 0, 0, 0), (0, 0, 0, 0, 0, 1, -1, 0), [], force=True)
            except Exception:
                pass
        self.mb.close()
        self._prefetch_pool.shutdown(wait=False)
        if self.reader:
            self.reader.close()
        super().closeEvent(e)


def main():
    app = QtWidgets.QApplication(sys.argv)
    init = sys.argv[1] if len(sys.argv) > 1 else None
    win = ReplayPlayerWindow(init)
    win.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
