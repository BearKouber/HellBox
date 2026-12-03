r"""HellBox 统一紧凑二进制录像格式 `.hdrec` (v4 TLV 可扩展段式) 编解码器、流式写入器与 `rec_score` 精确对拍适配器。

一份 `.hdrec` 同时服务三件事：
1. AI 训练（含 5Hz 地形射线、玩家输入/状态、武器/战备冷却、精准击杀归因）
2. 本地快速打分（与 `rec_score.read` 逐项一致且快 10~15 倍）
3. 原游戏引擎 3D 木偶回放（2ms 任意关键帧跳转 + 真实动作/弹道/3D 抛射物/空投/载具/外观/HUD/死因播报/3D 音效）

v4 架构升级（魔数 `HDREC04\0` / `HDEND04\0`，同时向下兼容读取 v3 `HDREC03\0`）：
- 单帧采用 TLV 分段格式（`tag: u8, len: u16`），未来任意新增分段绝不破坏旧读取器：
  - `0x01 PLAYERS`     玩家位置/速度/朝向/状态/武器弹药/护盾/体力/载具座位/`idle`
  - `0x02 ENEMIES`     敌人增删改（真实 `z`、真实精英变体 `et`、`u32` 血量、`u16` `[0,1)` 归一化角）
  - `0x03 VEHICLES`    机甲/装甲车/摩托/炮台（含车身角 `rot` 与独立炮塔角 `trot`）
  - `0x04 PROJECTILES` 飞行中 3D 抛射物 & 持续危害区（M-25 迫击炮弹、手雷、RPG、毒雾/火墙）
  - `0x05 PROPS`       战备信标（红/蓝、倒计时）、降落中空投仓（含 `z`）、撤离信标与撤离机
  - `0x06 CAMERA`      精确 6DoF 镜头（ground_pos + exact `position` + `follow_spin`/`angle`/`distance`）
  - `0x07 SLOW`        5Hz 地形射线 `rk`、任务目标与撤离状态、玩家 4+ 格战备冷却/剩余次数
  - `0x08 EVENTS`      零降频精确事件流（Legacy 兼容事件 + `anim` + `tracer` + `explosion` + `particle` + `sound` + `killfeed`）
- 文件头新增 `player_names`、`appearances`（6 件套外观索引/路径）、`stratagems`、`enemy_z`
- 提供 `HdrecStreamWriter` 支持 `ai/recorder.py` 边录边按 30s 关键帧块流式压缩落盘（极低内存占用）

CLI 用法：
    python ai\hdrec.py convert 录像.jsonl.gz [输出.hdrec]
    python ai\hdrec.py info 录像.hdrec
"""
import argparse
import bisect
import collections
import compression.zstd as zstd
import gzip
import json
import math
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

MAGIC_HEAD_V3 = b"HDREC03\0"
MAGIC_TAIL_V3 = b"HDEND03\0"
MAGIC_HEAD_V4 = b"HDREC04\0"
MAGIC_TAIL_V4 = b"HDEND04\0"
MAGIC_HEAD = MAGIC_HEAD_V4
MAGIC_TAIL = MAGIC_TAIL_V4
FORMAT_VERSION = 4

DEFAULT_HZ = 30.0
SLOW_EVERY = 6          # 30Hz / 6 = 5Hz
KEYFRAME_SECS = 30.0
COORD_SCALE = 50.0      # 0.02m 精度

# TLV 分段 Tag（v4）
TAG_PLAYERS = 0x01
TAG_ENEMIES = 0x02
TAG_VEHICLES = 0x03
TAG_PROJECTILES = 0x04
TAG_PROPS = 0x05
TAG_CAMERA = 0x06
TAG_SLOW = 0x07
TAG_EVENTS = 0x08

# v4 EVENTS 子类型
EV_LEGACY = 1
EV_ANIM = 2
EV_TRACER = 3
EV_EXPLOSION = 4
EV_PARTICLE = 5
EV_SOUND = 6
EV_KILLFEED = 7

# 固定结构体格式（严格用 struct.calcsize 计算偏移）
# Player:
#   uid(I), qx(i), qy(i), qz(i), vx100(h), vy100(h), hp10(H), mhp10(H),
#   pflags(H), st_i(H), qfx(b), qfy(b), wp_i(H), rnd10(H), mag10(H), heat1k(H),
#   sh10(H), stam100(H), mx(b), my(b), ax(b), ay(b), slot(b), veh_uid(I), seat_idx(b)
P_FMT = "<IiiihhHHHHbbHHHHHHbbbbbIb"
P_SZ = struct.calcsize(P_FMT)

# Enemy add (keyframe / new):
#   eid(I), et_i(H), mhp10(I), qx(i), qy(i), qz(i), hp10(I), eflags(B), urot(H), st_i(H)
EA_FMT = "<IHIiiiIBHH"
EA_SZ = struct.calcsize(EA_FMT)

# Enemy update (delta):
#   eid(I), dx(h), dy(h), dz(h), hp10(I), eflags(B), urot(H), st_i(H)
EU_FMT = "<IhhhIBHH"
EU_SZ = struct.calcsize(EU_FMT)

# Vehicle / turret:
#   vid(I), vt_i(H), qx(i), qy(i), qz(i), urot(H), utrot(H), hp10(I), vflags(B)
VH_FMT = "<IHiiiHHIB"
VH_SZ = struct.calcsize(VH_FMT)

# Projectile / active area effect:
#   pid(I), pr_i(H), qx(i), qy(i), qz(i), urot(H), pflags(B)
PRJ_FMT = "<IHiiiHB"
PRJ_SZ = struct.calcsize(PRJ_FMT)

# Prop (beacon / hellpod / extract beacon / shuttle):
#   id(I), pr_i(H), qx(i), qy(i), qz(i), urot(H), timer10(H), prop_flags(B)
PROP_FMT = "<IHiiiHHB"
PROP_SZ = struct.calcsize(PROP_FMT)

# Camera 6DoF (v4):
#   gx50(i), gy50(i), cx50(i), cy50(i), cz50(i), spin10(h), ang10(h), dist10(H), cflags(B: bit0=exact_pos)
CAM_FMT = "<iiiiihhHB"
CAM_SZ = struct.calcsize(CAM_FMT)

# Legacy / v3 Event:
#   ki(H), egt_ms(I), eflags(B: bit0=has_a, bit1=has_b, bit2..3=tkind, bit4..5=okind),
#   a(I), b(I), ex10(h), ey10(h), ez10(h), tx10(h), ty10(h), aux(H), val(H)
EV_FMT = "<HIBIIhhhhhHH"
EV_SZ = struct.calcsize(EV_FMT)

# v4 Event sub-record formats (after ev_type(B) + egt_ms(I)):
EV_LEG_FMT = "<HBIIhhhhhHH"
EV_LEG_SZ = struct.calcsize(EV_LEG_FMT)
EV_ANIM_FMT = "<IBH"
EV_ANIM_SZ = struct.calcsize(EV_ANIM_FMT)
EV_TRACER_FMT = "<HiiiiiiB"
EV_TRACER_SZ = struct.calcsize(EV_TRACER_FMT)
EV_EXPL_FMT = "<IBiiiHHH"
EV_EXPL_SZ = struct.calcsize(EV_EXPL_FMT)
EV_PART_FMT = "<Hiii"
EV_PART_SZ = struct.calcsize(EV_PART_FMT)
EV_SND_FMT = "<Hhhh"
EV_SND_SZ = struct.calcsize(EV_SND_FMT)
EV_KF_FMT = "<BIIBHHHB"
EV_KF_SZ = struct.calcsize(EV_KF_FMT)

KIND_TO_CODE = {"": 0, None: 0, "enemy": 1, "player": 2, "other": 3}
CODE_TO_KIND = {0: "", 1: "enemy", 2: "player", 3: "other"}
KF_KILLER_TO_CODE = {"": 0, None: 0, "other": 0, "enemy": 1, "player": 2, "hellpod": 3, "vehicle": 4}
KF_CODE_TO_KILLER = {0: "other", 1: "enemy", 2: "player", 3: "hellpod", 4: "vehicle"}
KF_KIND_TO_CODE = {"dead": 1, "downed": 2, "up": 3, "teamkill": 4}
KF_CODE_TO_KIND = {1: "dead", 2: "downed", 3: "up", 4: "teamkill"}


class StrDict:
    def __init__(self, initial=None):
        self.s2i = {}
        self.i2s = []
        for s in (initial or [""]):
            self.id(s)

    def id(self, s):
        s = "" if s is None else str(s)
        i = self.s2i.get(s)
        if i is None:
            if len(self.i2s) >= 65535:
                raise OverflowError("StrDict 超过 u16 上限 (65535)")
            i = len(self.i2s)
            self.s2i[s] = i
            self.i2s.append(s)
        return i


def _q16(v, scale=COORD_SCALE):
    iv = int(round((v or 0.0) * scale))
    return max(-32768, min(32767, iv))


def _q8(v, scale=127.0):
    iv = int(round((v or 0.0) * scale))
    return max(-128, min(127, iv))


def _u16(v, scale=1.0):
    iv = int(round((v or 0.0) * scale))
    return max(0, min(65535, iv))


def _u32(v, scale=1.0):
    iv = int(round((v or 0.0) * scale))
    return max(0, min(4294967295, iv))


def _i32(v, scale=COORD_SCALE):
    iv = int(round((v or 0.0) * scale))
    return max(-2147483648, min(2147483647, iv))


def _urot_norm(rot_norm):
    """Helldivers normalized_angle 周期为 [0, 1)，量化为 uint16 [0, 65535]。"""
    r = (rot_norm or 0.0) % 1.0
    return min(65535, max(0, int(round(r * 65535.0))))


def _pack_tlv(tag, payload):
    if len(payload) > 65535:
        raise ValueError(f"TLV 段 tag=0x{tag:02X} 超过 65535 字节 ({len(payload)})")
    return struct.pack("<BH", tag, len(payload)) + payload


class HdrecStreamWriter:
    """流式 `.hdrec` v4 写入器：每 30 秒压缩一个关键帧块落盘到临时 `.part`，结束时原子生成完整 `.hdrec`。"""

    def __init__(self, dst_path, hz=DEFAULT_HZ, enemy_z=True):
        self.dst_path = os.path.abspath(dst_path)
        self.part_path = self.dst_path + ".chunks.part"
        self.hz = float(hz)
        self.dt_step = 1.0 / self.hz
        self.enemy_z = bool(enemy_z)

        self.sd_st = StrDict()
        self.sd_wp = StrDict()
        self.sd_et = StrDict()
        self.sd_vh = StrDict()
        self.sd_sg = StrDict()
        self.sd_ev = StrDict()
        self.sd_pr = StrDict()
        self.sd_an = StrDict()
        self.sd_fx = StrDict()
        self.sd_sn = StrDict()
        self.sd_tx = StrDict()

        self.weapon_specs = {}
        self.player_names = {}
        self.appearances = {}
        self.stratagems = {}
        self.game_meta = {}
        self.lost_frames = 0
        self.frames_orig = 0

        self._cur_buf = bytearray()
        self._cur_gt0 = None
        self._cur_gt_end = None
        self._cur_nframes = 0
        self._prev_en = {}
        self._next_gt = None
        self._last_gt = None
        self._last_frame_args = None
        self.gt_base = None
        self.frame_idx = 0
        self.total_frames = 0
        self._chunks_meta = []  # (gt0, gt1, part_off, comp_len, nf)
        self._pending_evs = []
        self._btn_acc = collections.defaultdict(lambda: [0, 0, 0])  # uid -> [fire, aim, shot]

        os.makedirs(os.path.dirname(self.dst_path), exist_ok=True)
        self._part_fh = open(self.part_path, "wb")
        self._closed = False

    def set_player_meta(self, uid, name=None, appearance=None, stratagems=None):
        k = str(int(uid))
        if name:
            self.player_names[k] = str(name)
        if appearance:
            self.appearances[k] = list(appearance)
        if stratagems:
            self.stratagems[k] = [str(s) for s in stratagems]

    def register_weapon_spec(self, name, kind=None, rng=None, rate=None, mag=None):
        if name and name not in self.weapon_specs:
            self.weapon_specs[name] = [kind, rng, rate, mag]

    def add_event(self, ev):
        """缓存一条事件（零降频，会在下一个写入帧打包进 TAG_EVENTS）。"""
        self._pending_evs.append(ev)

    def _flush_chunk(self):
        if self._cur_nframes == 0:
            return
        comp = zstd.compress(bytes(self._cur_buf), level=9)
        off = self._part_fh.tell()
        self._part_fh.write(comp)
        self._chunks_meta.append((
            self._cur_gt0,
            self._cur_gt_end if self._cur_gt_end is not None else self._cur_gt0,
            off,
            len(comp),
            self._cur_nframes,
        ))
        self._cur_buf = bytearray()
        self._cur_gt0 = None
        self._cur_gt_end = None
        self._cur_nframes = 0
        self._prev_en = {}

    def _pack_events(self, fallback_gt):
        out = bytearray()
        out += struct.pack("<H", len(self._pending_evs))
        for ev in self._pending_evs:
            egt = ev.get("gt")
            egt_ms = max(0, int(round(((egt if egt is not None else fallback_gt) - self.gt_base) * 1000)))
            k = ev.get("k") or ""
            if k == "anim":
                out += struct.pack("<BI", EV_ANIM, egt_ms)
                out += struct.pack(
                    EV_ANIM_FMT,
                    int(ev.get("id") or 0) & 0xFFFFFFFF,
                    1 if ev.get("is_enemy") else 0,
                    self.sd_an.id(ev.get("ev") or ev.get("name") or ""),
                )
            elif k == "tracer":
                out += struct.pack("<BI", EV_TRACER, egt_ms)
                out += struct.pack(
                    EV_TRACER_FMT,
                    self.sd_et.id(ev.get("tracer") or ev.get("aux") or "rifle_tracer"),
                    _i32(ev.get("x") or 0.0), _i32(ev.get("y") or 0.0), _i32(ev.get("z") or 0.0),
                    _i32(ev.get("tx") or 0.0), _i32(ev.get("ty") or 0.0), _i32(ev.get("tz") or 0.0),
                    1 if ev.get("bounce") else 0,
                )
            elif k == "explosion_v4":
                out += struct.pack("<BI", EV_EXPLOSION, egt_ms)
                out += struct.pack(
                    EV_EXPL_FMT,
                    int(ev.get("owner") or 0) & 0xFFFFFFFF,
                    KIND_TO_CODE.get(ev.get("owner_kind"), 0),
                    _i32(ev.get("x") or 0.0), _i32(ev.get("y") or 0.0), _i32(ev.get("z") or 0.0),
                    _u16(max(0.0, ev.get("radius") or ev.get("blast_radius") or 0.0), 10.0),
                    self.sd_fx.id(ev.get("effect") or ""),
                    self.sd_sn.id(ev.get("audio") or ""),
                )
            elif k == "particle":
                out += struct.pack("<BI", EV_PARTICLE, egt_ms)
                out += struct.pack(
                    EV_PART_FMT,
                    self.sd_fx.id(ev.get("effect") or ""),
                    _i32(ev.get("x") or 0.0), _i32(ev.get("y") or 0.0), _i32(ev.get("z") or 0.0),
                )
            elif k == "sound":
                out += struct.pack("<BI", EV_SOUND, egt_ms)
                out += struct.pack(
                    EV_SND_FMT,
                    self.sd_sn.id(ev.get("sound") or ev.get("aux") or ""),
                    _q16(ev.get("x") or 0.0, 10.0), _q16(ev.get("y") or 0.0, 10.0), _q16(ev.get("z") or 0.0, 10.0),
                )
            elif k == "killfeed":
                out += struct.pack("<BI", EV_KILLFEED, egt_ms)
                kflags = (
                    (1 if ev.get("ff") else 0)
                    | (2 if ev.get("self") else 0)
                    | (4 if ev.get("fell") else 0)
                )
                out += struct.pack(
                    EV_KF_FMT,
                    KF_KIND_TO_CODE.get(ev.get("kf_kind"), 1),
                    int(ev.get("victim") or 0) & 0xFFFFFFFF,
                    int(ev.get("killer") or 0) & 0xFFFFFFFF,
                    KF_KILLER_TO_CODE.get(ev.get("killer_kind"), 0),
                    self.sd_tx.id(ev.get("victim_name") or ""),
                    self.sd_tx.id(ev.get("killer_name") or ""),
                    self.sd_tx.id(ev.get("source") or ""),
                    kflags,
                )
            else:
                ki = self.sd_ev.id(k)
                a_raw = None
                for ak in ("who", "owner", "attacker", "enemy"):
                    if ev.get(ak) is not None:
                        a_raw = ev[ak]
                        break
                b_raw = ev.get("target")
                has_a = 1 if a_raw is not None else 0
                has_b = 1 if b_raw is not None else 0
                tk = KIND_TO_CODE.get(ev.get("target_kind"), 0)
                ok = KIND_TO_CODE.get(ev.get("owner_kind"), 0)
                eflags = has_a | (has_b << 1) | ((tk & 3) << 2) | ((ok & 3) << 4)
                a = int(a_raw) & 0xFFFFFFFF if has_a else 0
                b = int(b_raw) & 0xFFFFFFFF if has_b else 0

                ex = _q16(ev.get("x") if ev.get("x") is not None else ev.get("ox"), 10.0)
                ey = _q16(ev.get("y") if ev.get("y") is not None else ev.get("oy"), 10.0)
                ez = _q16(ev.get("z"), 10.0)
                if k == "shot" and ev.get("dir") is not None:
                    dr = ev["dir"]
                    if isinstance(dr, (list, tuple)) and len(dr) >= 2:
                        tx = _q16(float(dr[0]), 1000.0)
                        ty = _q16(float(dr[1]), 1000.0)
                    else:
                        d_rad = float(dr)
                        tx = _q16(math.cos(d_rad), 1000.0)
                        ty = _q16(math.sin(d_rad), 1000.0)
                else:
                    tx = _q16(ev.get("tx"), 10.0)
                    ty = _q16(ev.get("ty"), 10.0)
                aux_s = ""
                for auxk in ("target_type", "type", "weapon", "owner_type"):
                    if ev.get(auxk):
                        aux_s = str(ev[auxk])
                        break
                aux = self.sd_et.id(aux_s)
                val = _u16(max(0.0, ev.get("blast_radius") or ev.get("power") or 0.0), 10.0)
                out += struct.pack("<BI", EV_LEGACY, egt_ms)
                out += struct.pack(EV_LEG_FMT, ki, eflags, a, b, ex, ey, ez, tx, ty, aux, val)
        self._pending_evs.clear()
        return bytes(out)

    def feed_frame(
        self,
        gt,
        players,
        enemies,
        cam=None,
        vehicles=None,
        projectiles=None,
        props=None,
        rocks=None,
        mission=None,
        strats=None,
        force_keep=False,
    ):
        """写入一帧（内部自动做 30Hz 固定网格抽帧，按键脉冲自动累加不丢，事件零降频）。

        参数格式：
        - players: list of dict {id, x, y, z, vx, vy, hp, mhp, pad, dn, dead, dg, fire, aim, shot, melee, idle,
                                 st, fx, fy, wp, rnd, mag, heat, sh, stam, mx, my, ax, ay, slot, veh, seat}
        - enemies: list of tuple (eid, et_str, mhp, x, y, z, hp, dead, alert, rot_norm, st_str)
        - cam: dict {gx, gy, cx, cy, cz, spin, angle, dist, exact} 或 5 元 list [gx, gy, hw, hh, spin]
        - vehicles: list of dict {id, type, x, y, z, rot_norm, trot_norm, hp, flags}
        - projectiles: list of dict {id, path, x, y, z, rot_norm, flags}
        - props: list of dict {id, path, x, y, z, rot_norm, timer, kind, active}
        - rocks: 16 floats or None
        - mission: (valid, done, total, fail, ext) or None
        - strats: dict {uid: [(name, cd, uses), ...]} or None
        """
        self.frames_orig += 1
        if self.gt_base is None:
            self.gt_base = gt
        if self._last_gt is not None and gt < self._last_gt - 0.5:
            self._flush_chunk()
            self._next_gt = None
        self._last_gt = gt

        # 累加两次抽帧之间的瞬时开火/瞄准/射击脉冲
        for p in players:
            acc = self._btn_acc[p["id"]]
            acc[0] |= int(bool(p.get("fire")))
            acc[1] |= int(bool(p.get("aim")))
            acc[2] |= int(bool(p.get("shot")))

        if not force_keep and self._next_gt is not None and gt < self._next_gt - (self.dt_step * 0.45):
            self._last_frame_args = (gt, players, enemies, cam, vehicles, projectiles, props, rocks, mission, strats)
            return False
        self._last_frame_args = None
        if self._next_gt is None or gt - self._next_gt > self.dt_step * 3.0:
            self._next_gt = gt + self.dt_step
        else:
            self._next_gt += self.dt_step

        if self._cur_gt0 is not None and (gt - self._cur_gt0) >= KEYFRAME_SECS:
            self._flush_chunk()
        if self._cur_gt0 is None:
            self._cur_gt0 = gt
        self._cur_gt_end = gt

        is_key = (self._cur_nframes == 0)
        is_slow = is_key or (self.frame_idx % SLOW_EVERY == 0)
        gt_ms = max(0, int(round((gt - self.gt_base) * 1000)))

        tlvs = []

        # 0x01 PLAYERS
        pbuf = bytearray(struct.pack("<B", len(players)))
        for p in players:
            uid = p["id"]
            acc = self._btn_acc.pop(uid, [0, 0, 0])
            pflags = (
                (1 if p.get("local") else 0)
                | (2 if p.get("dn") else 0)
                | (4 if p.get("dead") else 0)
                | (8 if p.get("dg") else 0)
                | (16 if (acc[0] or p.get("fire")) else 0)
                | (32 if (acc[1] or p.get("aim")) else 0)
                | (64 if (acc[2] or p.get("shot")) else 0)
                | (128 if p.get("melee") else 0)
                | (256 if p.get("idle") else 0)
            )
            pbuf += struct.pack(
                P_FMT,
                int(uid) & 0xFFFFFFFF,
                _i32(p.get("x") or 0.0), _i32(p.get("y") or 0.0), _i32(p.get("z") or 0.0),
                _q16(p.get("vx") or 0.0, 100.0), _q16(p.get("vy") or 0.0, 100.0),
                _u16(p.get("hp") or 0.0, 10.0), _u16(p.get("mhp") or 100.0, 10.0),
                pflags,
                self.sd_st.id(p.get("st") or ""),
                _q8(p.get("fx") or 0.0), _q8(p.get("fy") or 0.0),
                self.sd_wp.id(p.get("wp") or ""),
                _u16(max(0.0, p.get("rnd") or 0.0), 10.0),
                _u16(max(0.0, p.get("mag") or 0.0), 10.0),
                _u16(max(0.0, p.get("heat") or 0.0), 1000.0),
                _u16(max(0.0, p.get("sh") or 0.0), 10.0),
                _u16(max(0.0, p.get("stam") or 0.0), 100.0),
                _q8(p.get("mx") or 0.0), _q8(p.get("my") or 0.0),
                _q8(p.get("ax") or 0.0), _q8(p.get("ay") or 0.0),
                max(-128, min(127, int(p.get("slot") or 0))),
                int(p.get("veh") or 0) & 0xFFFFFFFF,
                max(-128, min(127, int(p.get("seat") if p.get("seat") is not None else -1))),
            )
        tlvs.append(_pack_tlv(TAG_PLAYERS, bytes(pbuf)))

        # 0x02 ENEMIES (增量差值编码)
        cur_e_map = {}
        e_add, e_upd = [], []
        for en in enemies:
            eid, et_str, mhp, ex, ey, ez, hp, dead, alert, rot_norm, st_str = en
            qx, qy, qz = _i32(ex), _i32(ey), _i32(ez)
            hp10 = _u32(max(0.0, hp or 0.0), 10.0)
            dead_i = 1 if dead else 0
            alert_i = 1 if alert else 0
            urot = _urot_norm(rot_norm)
            st_i = self.sd_st.id(st_str or "")
            st_tup = (qx, qy, qz, hp10, dead_i, alert_i, urot, st_i)
            cur_e_map[eid] = st_tup
            prev = self._prev_en.get(eid)
            if is_key or prev is None:
                e_add.append((
                    int(eid) & 0xFFFFFFFF, self.sd_et.id(et_str or ""),
                    _u32(max(0.0, mhp or 100.0), 10.0),
                    qx, qy, qz, hp10, dead_i | (alert_i << 1), urot, st_i,
                ))
            elif prev != st_tup:
                dx, dy, dz = qx - prev[0], qy - prev[1], qz - prev[2]
                drot = abs(urot - prev[6])
                if drot > 32768:
                    drot = 65536 - drot
                if (abs(dx) >= 2 or abs(dy) >= 2 or abs(dz) >= 2
                        or drot >= 200
                        or prev[3] != hp10 or prev[4] != dead_i or prev[5] != alert_i or prev[7] != st_i):
                    if -32768 <= dx <= 32767 and -32768 <= dy <= 32767 and -32768 <= dz <= 32767:
                        e_upd.append((
                            int(eid) & 0xFFFFFFFF, dx, dy, dz,
                            hp10, dead_i | (alert_i << 1), urot, st_i,
                        ))
                    else:
                        e_add.append((
                            int(eid) & 0xFFFFFFFF, self.sd_et.id(et_str or ""),
                            _u32(max(0.0, mhp or 100.0), 10.0),
                            qx, qy, qz, hp10, dead_i | (alert_i << 1), urot, st_i,
                        ))
                else:
                    cur_e_map[eid] = prev
        e_rem = [eid for eid in self._prev_en if eid not in cur_e_map] if not is_key else []
        self._prev_en = cur_e_map
        if e_add or e_upd or e_rem:
            ebuf = bytearray(struct.pack("<HHH", len(e_add), len(e_upd), len(e_rem)))
            for item in e_add:
                ebuf += struct.pack(EA_FMT, *item)
            for item in e_upd:
                ebuf += struct.pack(EU_FMT, *item)
            for eid in e_rem:
                ebuf += struct.pack("<I", int(eid) & 0xFFFFFFFF)
            tlvs.append(_pack_tlv(TAG_ENEMIES, bytes(ebuf)))

        # 0x03 VEHICLES
        if vehicles:
            vbuf = bytearray(struct.pack("<H", len(vehicles)))
            for v in vehicles:
                vbuf += struct.pack(
                    VH_FMT,
                    int(v["id"]) & 0xFFFFFFFF,
                    self.sd_vh.id(v.get("type") or ""),
                    _i32(v.get("x") or 0.0), _i32(v.get("y") or 0.0), _i32(v.get("z") or 0.0),
                    _urot_norm(v.get("rot_norm", 0.0)),
                    _urot_norm(v.get("trot_norm", v.get("rot_norm", 0.0))),
                    _u32(max(0.0, v.get("hp") or 0.0), 10.0),
                    int(v.get("flags") or 0) & 0xFF,
                )
            tlvs.append(_pack_tlv(TAG_VEHICLES, bytes(vbuf)))

        # 0x04 PROJECTILES
        if projectiles:
            prbuf = bytearray(struct.pack("<H", len(projectiles)))
            for pr in projectiles:
                prbuf += struct.pack(
                    PRJ_FMT,
                    int(pr["id"]) & 0xFFFFFFFF,
                    self.sd_pr.id(pr.get("path") or ""),
                    _i32(pr.get("x") or 0.0), _i32(pr.get("y") or 0.0), _i32(pr.get("z") or 0.0),
                    _urot_norm(pr.get("rot_norm", 0.0)),
                    int(pr.get("flags") or 0) & 0xFF,
                )
            tlvs.append(_pack_tlv(TAG_PROJECTILES, bytes(prbuf)))

        # 0x05 PROPS
        if props:
            ppbuf = bytearray(struct.pack("<H", len(props)))
            for pp in props:
                pflags = (int(pp.get("kind") or 0) & 7) | ((1 if pp.get("active") else 0) << 3)
                ppbuf += struct.pack(
                    PROP_FMT,
                    int(pp["id"]) & 0xFFFFFFFF,
                    self.sd_pr.id(pp.get("path") or ""),
                    _i32(pp.get("x") or 0.0), _i32(pp.get("y") or 0.0), _i32(pp.get("z") or 0.0),
                    _urot_norm(pp.get("rot_norm", 0.0)),
                    _u16(max(0.0, pp.get("timer") or 0.0), 10.0),
                    pflags,
                )
            tlvs.append(_pack_tlv(TAG_PROPS, bytes(ppbuf)))

        # 0x06 CAMERA
        if cam is not None:
            if isinstance(cam, dict):
                gx = cam.get("gx") or 0.0
                gy = cam.get("gy") or 0.0
                cx = cam.get("cx") or 0.0
                cy = cam.get("cy") or 0.0
                cz = cam.get("cz") or 0.0
                spin = cam.get("spin") if cam.get("spin") is not None else -45.0
                ang = cam.get("angle") if cam.get("angle") is not None else 65.0
                dist = cam.get("dist") if cam.get("dist") is not None else 17.0
                cflags = 1 if cam.get("exact") else 0
            else:
                gx = cam[0] if len(cam) > 0 else 0.0
                gy = cam[1] if len(cam) > 1 else 0.0
                cx = cy = cz = 0.0
                spin = cam[4] if len(cam) > 4 else -45.0
                ang, dist, cflags = 65.0, 17.0, 0
            tlvs.append(_pack_tlv(TAG_CAMERA, struct.pack(
                CAM_FMT,
                _i32(gx), _i32(gy), _i32(cx), _i32(cy), _i32(cz),
                _q16(spin, 10.0), _q16(ang, 10.0), _u16(max(0.0, dist), 10.0), cflags,
            )))

        # 0x07 SLOW (5Hz)
        if is_slow:
            sbuf = bytearray()
            if rocks and len(rocks) >= 16:
                sbuf += struct.pack(
                    "<B16B", 1,
                    *(min(254, max(0, int(round(v * 10)))) if v >= 0 else 255 for v in rocks[:16])
                )
            else:
                sbuf += b"\x00"
            if mission and mission[0]:
                sbuf += struct.pack(
                    "<BbbbB",
                    1,
                    max(-128, min(127, int(mission[1]))),
                    max(-128, min(127, int(mission[2]))),
                    max(-128, min(127, int(mission[3]))),
                    1 if mission[4] else 0,
                )
            else:
                sbuf += b"\x00\x00\x00\x00\x00"
            if strats:
                items = list(strats.items())[:8]
                sbuf += struct.pack("<B", len(items))
                for suid, slots in items:
                    slots_c = list(slots)[:8]
                    sbuf += struct.pack("<IB", int(suid) & 0xFFFFFFFF, len(slots_c))
                    for sname, cd, uses in slots_c:
                        sbuf += struct.pack(
                            "<Hhb",
                            self.sd_sg.id(sname or ""),
                            _q16(cd or 0.0, 10.0),
                            max(-128, min(127, int(uses if uses is not None else -1))),
                        )
            else:
                sbuf += b"\x00"
            tlvs.append(_pack_tlv(TAG_SLOW, bytes(sbuf)))

        # 0x08 EVENTS
        if self._pending_evs:
            tlvs.append(_pack_tlv(TAG_EVENTS, self._pack_events(gt)))

        fflags = (1 if is_key else 0)
        self._cur_buf += struct.pack("<BIB", fflags, gt_ms, len(tlvs))
        for seg in tlvs:
            self._cur_buf += seg

        self._cur_nframes += 1
        self.frame_idx += 1
        self.total_frames += 1
        return True

    def finish(self, game_meta=None, lost_frames=None, frames_orig=None):
        """封口写盘，原子生成最终 `.hdrec` v4 文件并返回路径；若 0 帧则返回 None。"""
        if self._closed:
            return self.dst_path if self._chunks_meta else None
        if self._pending_evs and self._last_frame_args is not None:
            self.feed_frame(*self._last_frame_args, force_keep=True)
        self._closed = True
        self._flush_chunk()
        self._part_fh.close()

        if not self._chunks_meta:
            try:
                os.remove(self.part_path)
            except OSError:
                pass
            return None

        if game_meta:
            self.game_meta.update(game_meta)
        if lost_frames is not None:
            self.lost_frames = int(lost_frames)
        if frames_orig is not None:
            self.frames_orig = int(frames_orig)

        header_obj = {
            "v": FORMAT_VERSION,
            "hz": self.hz,
            "gt_base": self.gt_base or 0.0,
            "enemy_z": self.enemy_z,
            "game": self.game_meta,
            "lost_frames": self.lost_frames,
            "frames_orig": self.frames_orig or self.total_frames,
            "weapons": self.weapon_specs,
            "appearances": self.appearances,
            "player_names": self.player_names,
            "stratagems": self.stratagems,
            "dict": {
                "st": self.sd_st.i2s, "wp": self.sd_wp.i2s, "et": self.sd_et.i2s,
                "vh": self.sd_vh.i2s, "sg": self.sd_sg.i2s, "ev": self.sd_ev.i2s,
                "pr": self.sd_pr.i2s, "an": self.sd_an.i2s, "fx": self.sd_fx.i2s,
                "sn": self.sd_sn.i2s, "tx": self.sd_tx.i2s,
            },
        }
        hdr_z = zstd.compress(
            json.dumps(header_obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8"),
            level=9,
        )

        tmp_final = self.dst_path + ".tmp"
        index_entries = []
        try:
            with open(tmp_final, "wb") as out, open(self.part_path, "rb") as pin:
                out.write(MAGIC_HEAD_V4)
                out.write(struct.pack("<I", len(hdr_z)))
                out.write(hdr_z)
                for gt0, gt1, poff, blen, nf in self._chunks_meta:
                    pin.seek(poff)
                    data = pin.read(blen)
                    off = out.tell()
                    out.write(data)
                    index_entries.append((gt0, gt1, off, blen, nf))
                idx_off = out.tell()
                out.write(struct.pack("<I", len(index_entries)))
                for gt0, gt1, off, blen, nf in index_entries:
                    out.write(struct.pack("<ddQII", gt0, gt1, off, blen, nf))
                out.write(struct.pack("<Q", idx_off))
                out.write(MAGIC_TAIL_V4)
            os.replace(tmp_final, self.dst_path)
        finally:
            try:
                os.remove(self.part_path)
            except OSError:
                pass
            if os.path.exists(tmp_final):
                try:
                    os.remove(tmp_final)
                except OSError:
                    pass
        return self.dst_path

    def abort(self):
        if not self._closed:
            self._closed = True
            try:
                self._part_fh.close()
            except OSError:
                pass
        try:
            os.remove(self.part_path)
        except OSError:
            pass


def _parse_strats_raw(sg_raw):
    """解析 ai_bridge M10 战略配备格子（8 × 6：[name, code, cd, uses, can_call, kind]）-> [(name, cd, uses), ...]。"""
    if not sg_raw:
        return []
    out = []
    for i in range(0, len(sg_raw) - 5, 6):
        nm = sg_raw[i]
        if isinstance(nm, str) and nm:
            cd = float(sg_raw[i + 2]) if isinstance(sg_raw[i + 2], (int, float)) and sg_raw[i + 2] >= 0 else 0.0
            uses = int(sg_raw[i + 3]) if isinstance(sg_raw[i + 3], (int, float)) else -1
            out.append((nm, cd, uses))
    return out


def _parse_beacons_raw(bc_raw):
    """解析 ai_bridge M10 信标格子（8 × 8：[uid, who, name, x, y, timer, danger_r, landed]）-> props list。"""
    if not bc_raw:
        return []
    out = []
    for i in range(0, len(bc_raw) - 7, 8):
        bid = bc_raw[i]
        if not isinstance(bid, (int, float)) or bid < 0:
            continue
        nm = bc_raw[i + 2] if isinstance(bc_raw[i + 2], str) else ""
        bx = float(bc_raw[i + 3]) if isinstance(bc_raw[i + 3], (int, float)) else 0.0
        by = float(bc_raw[i + 4]) if isinstance(bc_raw[i + 4], (int, float)) else 0.0
        tm = float(bc_raw[i + 5]) if isinstance(bc_raw[i + 5], (int, float)) and bc_raw[i + 5] >= 0 else 0.0
        dr = float(bc_raw[i + 6]) if isinstance(bc_raw[i + 6], (int, float)) else -99.0
        landed = bool(bc_raw[i + 7]) if isinstance(bc_raw[i + 7], (int, float)) else False
        # danger_r > 0 视为红光柱（攻击战备），否则蓝光柱
        kind = 1 if dr > 0 else 2
        out.append({
            "id": int(bid), "path": nm, "x": bx, "y": by, "z": 0.0,
            "rot_norm": 0.0, "timer": tm, "kind": kind, "active": landed,
        })
    return out


def convert_jsonl_to_hdrec(src_path, dst_path=None, hz=DEFAULT_HZ):
    """把现有 fmt 2 / fmt 3 `.jsonl.gz` 录像转换为 `.hdrec` v4（TLV 分段格式）。"""
    import rec_score

    if dst_path is None:
        dst_path = src_path.replace(".jsonl.gz", ".hdrec")
        if dst_path == src_path:
            dst_path = src_path + ".hdrec"

    writer = HdrecStreamWriter(dst_path, hz=hz, enemy_z=True)
    end_hdr = None
    EI = {
        "id": 0, "type": 1, "x": 2, "y": 3, "z": 4, "hp": 5, "mhp": 6,
        "dead": 7, "st": 8, "alert": 9, "rot": 14, "name": 15,
    }
    static_en = {}      # eid -> (et_str, mhp)
    last_enemies = []
    last_cam = [0.0, 0.0, 20.0, 11.0, -45.0]
    last_rocks = {}
    last_strats = {}
    last_beacons = []
    last_mission = None
    last_valid_mission = None
    total_in = 0

    try:
        with gzip.open(src_path, "rt", encoding="utf-8") as fh:
            for line in fh:
                d = json.loads(line)
                t = d.get("t")
                if t == "start":
                    if d.get("fmt", 2) >= 3:
                        cols = d["enemy_cols"]
                        EI = {
                            c: cols.index(c)
                            for c in ("id", "type", "name", "x", "y", "z", "hp", "mhp", "dead", "st", "alert", "rot")
                            if c in cols
                        }
                        writer.enemy_z = "z" in EI
                    else:
                        writer.enemy_z = "z" in EI
                    continue
                if t == "end":
                    end_hdr = d
                    continue
                if t == "ev":
                    writer.add_event(d)
                    continue
                if t != "f":
                    continue

                total_in += 1
                gt = d["gt"]
                s = d.get("s") or {}
                if "en" in s and s["en"]:
                    for k_id, v in s["en"].items():
                        # 优先使用真实变体名 v[1]（如 bug_warrior_elite），否则 v[0]
                        et_str = (v[1] if len(v) > 1 and v[1] else v[0]) or ""
                        mhp_v = float(v[2]) if len(v) > 2 and v[2] is not None else 100.0
                        static_en[int(k_id)] = (et_str, mhp_v)
                if "camera" in s and s["camera"] and len(s["camera"]) >= 5 and s["camera"][0] != -99:
                    last_cam = s["camera"][:5]
                if "beacons" in s:
                    last_beacons = _parse_beacons_raw(s["beacons"])
                if "mission" in s and s["mission"] and len(s["mission"]) > 8:
                    last_mission = s["mission"]
                    if last_mission[1]:
                        last_valid_mission = last_mission
                for sk, sv in s.items():
                    if sk.startswith("rk") and sv:
                        try:
                            last_rocks[int(sk[2:])] = sv[:16]
                        except ValueError:
                            pass
                    elif sk.startswith("sg") and sv:
                        try:
                            suid = int(sk[2:])
                            parsed_sg = _parse_strats_raw(sv)
                            last_strats[suid] = parsed_sg
                            if parsed_sg and str(suid) not in writer.stratagems:
                                writer.set_player_meta(suid, stratagems=[x[0] for x in parsed_sg[:4]])
                        except ValueError:
                            pass
                if "e" in d:
                    last_enemies = d["e"]
                    if "type" in EI:
                        ti = EI["type"]
                        ni = EI.get("name")
                        mi = EI.get("mhp")
                        ii = EI["id"]
                        for e in last_enemies:
                            eid = e[ii]
                            if eid not in static_en:
                                et_s = (e[ni] if (ni is not None and e[ni]) else e[ti]) or ""
                                mhp_v = float(e[mi]) if (mi is not None and e[mi] is not None) else 100.0
                                static_en[eid] = (et_s, mhp_v)

                ps_out = []
                for p in d["p"]:
                    uid = p["id"]
                    if p.get("name"):
                        writer.set_player_meta(uid, name=p["name"])
                    inp = p.get("in")
                    inp7 = inp or [0, 0, 0, 0, 0, 0, 0]
                    w = p.get("w") or {}
                    if w.get("name"):
                        writer.register_weapon_spec(w["name"], w.get("kind"), w.get("range"), w.get("rate"), w.get("mag"))
                    sh = p.get("sh") or [0, 0, 0, 0]
                    st_str = p.get("st") or ""
                    alive = not p.get("dead")
                    is_idle = (
                        alive and not p.get("dn") and st_str not in rec_score.PASSIVE
                        and not (inp and any(inp)) and not p.get("btn")
                    )
                    ps_out.append({
                        "id": uid,
                        "local": p.get("pad", -1) >= 0,
                        "x": p["x"], "y": p["y"], "z": p.get("z") or 0.0,
                        "vx": p.get("vx") or 0.0, "vy": p.get("vy") or 0.0,
                        "hp": p.get("hp") or 0.0, "mhp": p.get("mhp") or 100.0,
                        "dn": bool(p.get("dn")), "dead": bool(p.get("dead")), "dg": bool(p.get("dg")),
                        "fire": bool(inp7[0] or "Fire" in st_str),
                        "aim": bool(inp7[1] or p.get("aiming")),
                        "shot": bool(inp7[6]),
                        "melee": bool(st_str == "CharacterStateMelee" or (p.get("ln") and p["ln"][0])),
                        "idle": is_idle,
                        "st": st_str,
                        "fx": p.get("fx") or 0.0, "fy": p.get("fy") or 0.0,
                        "wp": w.get("name") or "",
                        "rnd": max(0.0, w.get("rnd") or 0.0),
                        "mag": max(0.0, w.get("mag") or 0.0),
                        "heat": max(0.0, w.get("heat") or 0.0),
                        "sh": max(0.0, sh[0] or 0.0),
                        "stam": max(0.0, p.get("stam") or 0.0),
                        "mx": inp7[2], "my": inp7[3], "ax": inp7[4], "ay": inp7[5],
                        "slot": int(p.get("s") or 0),
                        "veh": int(p.get("veh") or 0),
                        "seat": int(p.get("seat") if p.get("seat") is not None else -1),
                    })

                es_out = []
                for e in last_enemies:
                    eid = e[EI["id"]]
                    et_str, mhp_v = static_en.get(eid, ("", 100.0))
                    es_out.append((
                        eid, et_str, mhp_v,
                        e[EI["x"]], e[EI["y"]],
                        e[EI["z"]] if "z" in EI else 0.0,
                        e[EI["hp"]] or 0.0,
                        bool(e[EI["dead"]]),
                        bool(e[EI["alert"]]),
                        e[EI["rot"]] if "rot" in EI else 0.0,
                        e[EI["st"]] if "st" in EI else "",
                    ))

                loc_uid = next((p["id"] for p in ps_out if p["local"] and not p["dead"]), None)
                rk = last_rocks.get(loc_uid) if loc_uid is not None else None
                m_tup = (
                    (1, last_mission[7], last_mission[6], last_mission[8], 1 if last_mission[2] == 1 else 0)
                    if (last_mission and len(last_mission) > 8 and last_mission[1])
                    else None
                )
                cur_strats = {p["id"]: last_strats[p["id"]] for p in ps_out if p["id"] in last_strats}
                writer.feed_frame(
                    gt, ps_out, es_out,
                    cam=last_cam,
                    props=last_beacons or None,
                    rocks=rk,
                    mission=m_tup,
                    strats=cur_strats or None,
                )

        game_meta = dict((end_hdr or {}).get("game") or {})
        if last_valid_mission:
            game_meta.setdefault("objectives", [last_valid_mission[7], last_valid_mission[6], last_valid_mission[8]])
        return writer.finish(
            game_meta=game_meta,
            lost_frames=(end_hdr or {}).get("lost_frames") or 0,
            frames_orig=(end_hdr or {}).get("frames") or total_in,
        )
    except Exception:
        writer.abort()
        raise


class HdrecReader:
    """支持 ~2ms 关键帧随机跳转与按帧读取的 `.hdrec` (v3 / v4) 统一解码器。"""

    def __init__(self, path):
        self.path = os.path.abspath(path)
        self._fh = open(self.path, "rb")
        magic = self._fh.read(8)
        if magic == MAGIC_HEAD_V4:
            self.version = 4
            tail_want = MAGIC_TAIL_V4
        elif magic == MAGIC_HEAD_V3:
            self.version = 3
            tail_want = MAGIC_TAIL_V3
        else:
            self.close()
            raise ValueError(f"不支持的 .hdrec 文件头 {magic!r}（需要 {MAGIC_HEAD_V4!r} 或 {MAGIC_HEAD_V3!r}）")

        hlen, = struct.unpack("<I", self._fh.read(4))
        self.header = json.loads(zstd.decompress(self._fh.read(hlen)))
        if self.header.get("v") != self.version:
            self.close()
            raise ValueError(f".hdrec 头版本不一致 v={self.header.get('v')} != {self.version}")

        self._fh.seek(-16, os.SEEK_END)
        idx_off, tail_magic = struct.unpack("<Q8s", self._fh.read(16))
        if tail_magic != tail_want:
            self.close()
            raise ValueError("文件尾校验失败（.hdrec 文件可能损坏或未写完）")

        self._fh.seek(idx_off)
        n_chunks, = struct.unpack("<I", self._fh.read(4))
        self.index = [struct.unpack("<ddQII", self._fh.read(32)) for _ in range(n_chunks)]
        self.chunk_gts = [c[0] for c in self.index]
        self.gt_base = self.header["gt_base"]
        self.enemy_z = bool(self.header.get("enemy_z", True))
        dct = self.header["dict"]
        self.d_st = dct["st"]
        self.d_wp = dct["wp"]
        self.d_et = dct["et"]
        self.d_vh = dct.get("vh", [""])
        self.d_sg = dct.get("sg", [""])
        self.d_ev = dct["ev"]
        self.d_pr = dct.get("pr", [""])
        self.d_an = dct.get("an", [""])
        self.d_fx = dct.get("fx", [""])
        self.d_sn = dct.get("sn", [""])
        self.d_tx = dct.get("tx", [""])
        self._cache = collections.OrderedDict()  # 缓存最近 3 个块，支持无缝跨块插值
        self.t0 = self.index[0][0] if self.index else 0.0
        self.t1 = self.index[-1][1] if self.index else self.t0

    def close(self):
        if self._fh:
            self._fh.close()
            self._fh = None

    def _unpack_players(self, buf, pos, np):
        players = []
        for _ in range(np):
            (uid, qx, qy, qz, vx100, vy100, hp10, mhp10, pf, st_i, qfx, qfy, wp_i, rnd10, mag10, heat1k,
             sh10, stam100, mx, my, ax, ay, slot, veh_uid, seat_idx) = struct.unpack_from(P_FMT, buf, pos)
            pos += P_SZ
            players.append({
                "id": uid, "slot": slot, "local": bool(pf & 1),
                "x": qx / COORD_SCALE, "y": qy / COORD_SCALE, "z": qz / COORD_SCALE,
                "vx": vx100 / 100.0, "vy": vy100 / 100.0,
                "hp": hp10 / 10.0, "mhp": mhp10 / 10.0,
                "dn": bool(pf & 2), "dead": bool(pf & 4), "dg": bool(pf & 8),
                "fire": bool(pf & 16), "aim": bool(pf & 32), "shot": bool(pf & 64), "melee": bool(pf & 128),
                "idle": bool(pf & 256),
                "st": self.d_st[st_i], "fx": qfx / 127.0, "fy": qfy / 127.0,
                "wp": self.d_wp[wp_i], "rnd": rnd10 / 10.0, "mag": mag10 / 10.0, "heat": heat1k / 1000.0,
                "sh": sh10 / 10.0, "stam": stam100 / 100.0,
                "mx": mx / 127.0, "my": my / 127.0, "ax": ax / 127.0, "ay": ay / 127.0,
                "veh": veh_uid, "seat": seat_idx,
            })
        return players, pos

    def _unpack_enemies_delta(self, buf, pos, enemies):
        n_add, n_upd, n_rem = struct.unpack_from("<HHH", buf, pos)
        pos += 6
        for _ in range(n_add):
            eid, et_i, mhp10, qx, qy, qz, hp10, ef, urot, st_i = struct.unpack_from(EA_FMT, buf, pos)
            pos += EA_SZ
            enemies[eid] = [
                eid, self.d_et[et_i], mhp10 / 10.0,
                qx / COORD_SCALE, qy / COORD_SCALE, qz / COORD_SCALE,
                hp10 / 10.0, bool(ef & 1), bool(ef & 2), urot / 65535.0, self.d_st[st_i],
            ]
        for _ in range(n_upd):
            eid, dx, dy, dz, hp10, ef, urot, st_i = struct.unpack_from(EU_FMT, buf, pos)
            pos += EU_SZ
            en = enemies.get(eid)
            if en is not None:
                en[3] += dx / COORD_SCALE
                en[4] += dy / COORD_SCALE
                en[5] += dz / COORD_SCALE
                en[6] = hp10 / 10.0
                en[7] = bool(ef & 1)
                en[8] = bool(ef & 2)
                en[9] = urot / 65535.0
                en[10] = self.d_st[st_i]
        for _ in range(n_rem):
            eid, = struct.unpack_from("<I", buf, pos)
            pos += 4
            enemies.pop(eid, None)
        return pos

    def _decode_chunk_v3(self, buf, nf):
        frames = []
        pos = 0
        enemies = {}
        last_rk = None
        last_m = (0, 0, 0, 0, 0)

        for _ in range(nf):
            flags, gt_ms, np = struct.unpack_from("<BIB", buf, pos)
            pos += 6
            gt = self.gt_base + gt_ms / 1000.0
            players, pos = self._unpack_players(buf, pos, np)
            pos = self._unpack_enemies_delta(buf, pos, enemies)

            vehicles = []
            if flags & 8:
                n_vh, = struct.unpack_from("<H", buf, pos)
                pos += 2
                for _v in range(n_vh):
                    vid, vt_i, qx, qy, qz, urot, utrot, hp10, vf = struct.unpack_from(VH_FMT, buf, pos)
                    pos += VH_SZ
                    vehicles.append({
                        "id": vid, "type": self.d_vh[vt_i],
                        "x": qx / COORD_SCALE, "y": qy / COORD_SCALE, "z": qz / COORD_SCALE,
                        "rot": (urot / 65535.0) * 2.0 * math.pi, "trot": (utrot / 65535.0) * 2.0 * math.pi,
                        "rot_norm": urot / 65535.0, "trot_norm": utrot / 65535.0,
                        "hp": hp10 / 10.0, "flags": vf,
                    })

            cam = [v / 10.0 for v in struct.unpack_from("<hhhhh", buf, pos)]
            pos += 10

            if flags & 2:
                has_rk = buf[pos]
                pos += 1
                if has_rk:
                    last_rk = [(-1.0 if b == 255 else b / 10.0) for b in buf[pos:pos + 16]]
                    pos += 16
                else:
                    last_rk = None
                last_m = struct.unpack_from("<BbbbB", buf, pos)
                pos += 5

            evs = []
            if flags & 4:
                nev, = struct.unpack_from("<H", buf, pos)
                pos += 2
                for _e in range(nev):
                    ki, egt_ms, ef, a, b, ex10, ey10, ez10, tx10, ty10, aux, val = struct.unpack_from(EV_FMT, buf, pos)
                    pos += EV_SZ
                    kname = self.d_ev[ki]
                    evs.append({
                        "k": kname, "gt": self.gt_base + egt_ms / 1000.0,
                        "a": a if (ef & 1) else None,
                        "b": b if (ef & 2) else None,
                        "tkind": CODE_TO_KIND.get((ef >> 2) & 3, ""),
                        "okind": CODE_TO_KIND.get((ef >> 4) & 3, ""),
                        "x": ex10 / 10.0, "y": ey10 / 10.0, "z": ez10 / 10.0,
                        "tx": (tx10 / 1000.0) if kname == "shot" else (tx10 / 10.0),
                        "ty": (ty10 / 1000.0) if kname == "shot" else (ty10 / 10.0),
                        "aux": self.d_et[aux], "val": val / 10.0,
                    })

            frames.append({
                "gt": gt, "players": players,
                "enemies": [list(v) for v in enemies.values()],
                "vehicles": vehicles, "projectiles": [], "props": [],
                "cam": cam, "cam_exact": None,
                "rocks": last_rk, "mission": last_m, "strats": {}, "events": evs,
            })
        return frames

    def _decode_chunk_v4(self, buf, nf):
        frames = []
        pos = 0
        enemies = {}
        last_rk = None
        last_m = (0, 0, 0, 0, 0)
        last_strats = {}
        last_cam = [0.0, 0.0, 20.0, 11.0, -45.0]
        last_cam_exact = None

        for _ in range(nf):
            fflags, gt_ms, n_tags = struct.unpack_from("<BIB", buf, pos)
            pos += 6
            gt = self.gt_base + gt_ms / 1000.0
            if fflags & 1:
                enemies = {}

            players = []
            vehicles = []
            projectiles = []
            props = []
            evs = []

            for _t in range(n_tags):
                tag, tlen = struct.unpack_from("<BH", buf, pos)
                pos += 3
                seg_end = pos + tlen

                if tag == TAG_PLAYERS:
                    np = buf[pos]
                    players, _ = self._unpack_players(buf, pos + 1, np)
                elif tag == TAG_ENEMIES:
                    self._unpack_enemies_delta(buf, pos, enemies)
                elif tag == TAG_VEHICLES:
                    p = pos
                    n_vh, = struct.unpack_from("<H", buf, p)
                    p += 2
                    for _v in range(n_vh):
                        vid, vt_i, qx, qy, qz, urot, utrot, hp10, vf = struct.unpack_from(VH_FMT, buf, p)
                        p += VH_SZ
                        rn, trn = urot / 65535.0, utrot / 65535.0
                        vehicles.append({
                            "id": vid, "type": self.d_vh[vt_i],
                            "x": qx / COORD_SCALE, "y": qy / COORD_SCALE, "z": qz / COORD_SCALE,
                            "rot": rn * 2.0 * math.pi, "trot": trn * 2.0 * math.pi,
                            "rot_norm": rn, "trot_norm": trn,
                            "hp": hp10 / 10.0, "flags": vf,
                        })
                elif tag == TAG_PROJECTILES:
                    p = pos
                    n_pr, = struct.unpack_from("<H", buf, p)
                    p += 2
                    for _pr in range(n_pr):
                        pid, pr_i, qx, qy, qz, urot, pf = struct.unpack_from(PRJ_FMT, buf, p)
                        p += PRJ_SZ
                        projectiles.append({
                            "id": pid, "path": self.d_pr[pr_i],
                            "x": qx / COORD_SCALE, "y": qy / COORD_SCALE, "z": qz / COORD_SCALE,
                            "rot_norm": urot / 65535.0, "flags": pf,
                        })
                elif tag == TAG_PROPS:
                    p = pos
                    n_pp, = struct.unpack_from("<H", buf, p)
                    p += 2
                    for _pp in range(n_pp):
                        pid, pr_i, qx, qy, qz, urot, tm10, pf = struct.unpack_from(PROP_FMT, buf, p)
                        p += PROP_SZ
                        props.append({
                            "id": pid, "path": self.d_pr[pr_i],
                            "x": qx / COORD_SCALE, "y": qy / COORD_SCALE, "z": qz / COORD_SCALE,
                            "rot_norm": urot / 65535.0, "timer": tm10 / 10.0,
                            "kind": pf & 7, "active": bool(pf & 8),
                        })
                elif tag == TAG_CAMERA:
                    gx50, gy50, cx50, cy50, cz50, spin10, ang10, dist10, cf = struct.unpack_from(CAM_FMT, buf, pos)
                    gx, gy = gx50 / COORD_SCALE, gy50 / COORD_SCALE
                    spin = spin10 / 10.0
                    last_cam = [gx, gy, 20.0, 11.0, spin]
                    last_cam_exact = {
                        "gx": gx, "gy": gy,
                        "cx": cx50 / COORD_SCALE, "cy": cy50 / COORD_SCALE, "cz": cz50 / COORD_SCALE,
                        "spin": spin, "angle": ang10 / 10.0, "dist": dist10 / 10.0,
                        "exact": bool(cf & 1),
                    }
                elif tag == TAG_SLOW:
                    p = pos
                    has_rk = buf[p]
                    p += 1
                    if has_rk:
                        last_rk = [(-1.0 if b == 255 else b / 10.0) for b in buf[p:p + 16]]
                        p += 16
                    else:
                        last_rk = None
                    last_m = struct.unpack_from("<BbbbB", buf, p)
                    p += 5
                    if p < seg_end:
                        n_psg = buf[p]
                        p += 1
                        cur_sg = {}
                        for _ in range(n_psg):
                            suid, ns = struct.unpack_from("<IB", buf, p)
                            p += 5
                            slots = []
                            for _s in range(ns):
                                sgi, cd10, uses = struct.unpack_from("<Hhb", buf, p)
                                p += 5
                                slots.append((self.d_sg[sgi], cd10 / 10.0, uses))
                            cur_sg[suid] = slots
                        last_strats = cur_sg
                elif tag == TAG_EVENTS:
                    p = pos
                    nev, = struct.unpack_from("<H", buf, p)
                    p += 2
                    for _e in range(nev):
                        etp, egt_ms = struct.unpack_from("<BI", buf, p)
                        p += 5
                        egt = self.gt_base + egt_ms / 1000.0
                        if etp == EV_LEGACY:
                            ki, ef, a, b, ex10, ey10, ez10, tx10, ty10, aux, val = struct.unpack_from(EV_LEG_FMT, buf, p)
                            p += EV_LEG_SZ
                            kname = self.d_ev[ki]
                            evs.append({
                                "k": kname, "gt": egt,
                                "a": a if (ef & 1) else None,
                                "b": b if (ef & 2) else None,
                                "tkind": CODE_TO_KIND.get((ef >> 2) & 3, ""),
                                "okind": CODE_TO_KIND.get((ef >> 4) & 3, ""),
                                "x": ex10 / 10.0, "y": ey10 / 10.0, "z": ez10 / 10.0,
                                "tx": (tx10 / 1000.0) if kname == "shot" else (tx10 / 10.0),
                                "ty": (ty10 / 1000.0) if kname == "shot" else (ty10 / 10.0),
                                "aux": self.d_et[aux], "val": val / 10.0,
                            })
                        elif etp == EV_ANIM:
                            tid, is_en, ani = struct.unpack_from(EV_ANIM_FMT, buf, p)
                            p += EV_ANIM_SZ
                            evs.append({
                                "k": "anim", "gt": egt,
                                "id": tid, "is_enemy": bool(is_en), "ev": self.d_an[ani],
                            })
                        elif etp == EV_TRACER:
                            tri, sx50, sy50, sz50, tx50, ty50, tz50, bnc = struct.unpack_from(EV_TRACER_FMT, buf, p)
                            p += EV_TRACER_SZ
                            evs.append({
                                "k": "tracer", "gt": egt,
                                "aux": self.d_et[tri],
                                "x": sx50 / COORD_SCALE, "y": sy50 / COORD_SCALE, "z": sz50 / COORD_SCALE,
                                "tx": tx50 / COORD_SCALE, "ty": ty50 / COORD_SCALE, "tz": tz50 / COORD_SCALE,
                                "val": 1.0 if bnc else 0.0, "bounce": bool(bnc),
                            })
                        elif etp == EV_EXPLOSION:
                            oid, okc, x50, y50, z50, rad10, fxi, sni = struct.unpack_from(EV_EXPL_FMT, buf, p)
                            p += EV_EXPL_SZ
                            evs.append({
                                "k": "explosion_v4", "gt": egt,
                                "owner": oid, "okind": CODE_TO_KIND.get(okc, ""),
                                "x": x50 / COORD_SCALE, "y": y50 / COORD_SCALE, "z": z50 / COORD_SCALE,
                                "val": rad10 / 10.0, "effect": self.d_fx[fxi], "audio": self.d_sn[sni],
                            })
                        elif etp == EV_PARTICLE:
                            fxi, x50, y50, z50 = struct.unpack_from(EV_PART_FMT, buf, p)
                            p += EV_PART_SZ
                            evs.append({
                                "k": "particle", "gt": egt,
                                "effect": self.d_fx[fxi],
                                "x": x50 / COORD_SCALE, "y": y50 / COORD_SCALE, "z": z50 / COORD_SCALE,
                            })
                        elif etp == EV_SOUND:
                            sni, x10, y10, z10 = struct.unpack_from(EV_SND_FMT, buf, p)
                            p += EV_SND_SZ
                            evs.append({
                                "k": "sound", "gt": egt,
                                "aux": self.d_sn[sni],
                                "x": x10 / 10.0, "y": y10 / 10.0, "z": z10 / 10.0,
                            })
                        elif etp == EV_KILLFEED:
                            kfk, vid, kid, kkc, vni, kni, srci, kff = struct.unpack_from(EV_KF_FMT, buf, p)
                            p += EV_KF_SZ
                            evs.append({
                                "k": "killfeed", "gt": egt,
                                "kf_kind": KF_CODE_TO_KIND.get(kfk, "dead"),
                                "victim": vid, "killer": kid,
                                "killer_kind": KF_CODE_TO_KILLER.get(kkc, "other"),
                                "victim_name": self.d_tx[vni], "killer_name": self.d_tx[kni],
                                "source": self.d_tx[srci],
                                "ff": bool(kff & 1), "self": bool(kff & 2), "fell": bool(kff & 4),
                            })
                        else:
                            break  # 未知事件子类型：结束本段事件扫描
                # 未知 TLV tag 自动跳过
                pos = seg_end

            frames.append({
                "gt": gt, "players": players,
                "enemies": [list(v) for v in enemies.values()],
                "vehicles": vehicles, "projectiles": projectiles, "props": props,
                "cam": list(last_cam), "cam_exact": dict(last_cam_exact) if last_cam_exact else None,
                "rocks": last_rk, "mission": last_m, "strats": dict(last_strats), "events": evs,
            })
        return frames

    def decode_chunk(self, ci):
        cached = self._cache.get(ci)
        if cached is not None:
            self._cache.move_to_end(ci)
            return cached
        _, _, off, blen, nf = self.index[ci]
        with open(self.path, "rb") as rf:
            rf.seek(off)
            raw_comp = rf.read(blen)
        buf = zstd.decompress(raw_comp)
        frames = self._decode_chunk_v4(buf, nf) if self.version >= 4 else self._decode_chunk_v3(buf, nf)
        self._cache[ci] = frames
        while len(self._cache) > 3:
            self._cache.popitem(last=False)
        return frames

    def seek(self, gt):
        """~2ms 随机跳转到任意 gt，返回 (chunk_idx, frame_idx_in_chunk, frame_dict)。"""
        if not self.index:
            return 0, 0, None
        ci = max(0, bisect.bisect_right(self.chunk_gts, gt) - 1)
        fs = self.decode_chunk(ci)
        lo, hi = 0, len(fs) - 1
        while lo < hi:
            m = (lo + hi) >> 1
            if fs[m]["gt"] < gt:
                lo = m + 1
            else:
                hi = m
        return ci, lo, fs[lo]

    def iter_all(self):
        for ci in range(len(self.index)):
            for fr in self.decode_chunk(ci):
                yield fr


def read_for_score(path, pause=None):
    """直接从 `.hdrec` (v3 / v4) 构建 `rec_score.score_game()` 所需的输入结构（与 `rec_score.read` 严密对拍）。"""
    import rec_score

    rd = HdrecReader(path)
    lives = {}

    def life(uid):
        L = lives.get(uid)
        if L is None:
            L = lives[uid] = rec_score.Life(uid)
        return L

    enemy_hp, last_hit = {}, {}
    pose, last_shoot = {}, {}
    obj_times, extract_t, spawns = [], None, []
    prev_obj_done = None
    last_valid_m = None
    next_sample = None
    n_bb_kills = n_x_enemy = 0
    first_gt = None

    def best_shooter(gt, x, y, loose=False):
        best = bs = None
        for uid, (px, py, fx, fy, alive) in pose.items():
            ls = last_shoot.get(uid)
            if not alive or ls is None or gt - ls > (1.0 if loose else rec_score.SHOOT_WINDOW):
                continue
            dx, dy = x - px, y - py
            d = math.hypot(dx, dy)
            if d > rec_score.MAX_DIST:
                continue
            fl = math.hypot(fx, fy)
            if d < 2.5:
                ang = 0.0
            elif fl < 1e-6:
                continue
            else:
                ang = math.acos(max(-1.0, min(1.0, (dx * fx + dy * fy) / (d * fl))))
            if ang > rec_score.MAX_ANGLE * (1.5 if loose else 1.0):
                continue
            sc = ang + d / 200.0
            if bs is None or sc < bs:
                best, bs = uid, sc
        return best

    try:
        for fi, fr in enumerate(rd.iter_all()):
            if pause is not None and fi % 2000 == 0:
                pause()
            gt = fr["gt"]
            if first_gt is None:
                first_gt = gt
            seen = set()
            ps_meta = []
            for p in fr["players"]:
                uid = p["id"]
                alive = not p["dead"]
                st = p["st"]
                seen.add(uid)
                L = life(uid)
                L.t0 = gt if L.t0 is None else L.t0
                if alive:
                    if p["local"]:
                        L.local = True
                    if L.t_active is None and st not in ("CharacterStateCutscene", ""):
                        L.t_active = gt
                    L.t1 = gt
                if (p["fire"] or p["shot"] or "Fire" in st) and alive:
                    last_shoot[uid] = gt
                if st == "CharacterStateStratagemsThrow" and (not L.throws or gt - L.throws[-1] > 2):
                    L.throws.append(gt)
                pose[uid] = (p["x"], p["y"], p["fx"], p["fy"], alive)
                ps_meta.append((uid, p["x"], p["y"], p["dead"], p["idle"]))
            for uid in list(pose):
                if uid not in seen:
                    del pose[uid]

            en_alert = {}
            for en in fr["enemies"]:
                eid, hp, dead = en[0], en[6], en[7]
                en_alert[eid] = en[8]
                old = enemy_hp.get(eid)
                enemy_hp[eid] = hp
                if old is not None and hp < old - 0.01:
                    who = best_shooter(gt, en[3], en[4])
                    if who is not None and (not dead or eid not in last_hit):
                        last_hit[eid] = (who, gt)

            m_valid, ob_done, ob_tot, ob_fail, ext_f = fr["mission"]
            if m_valid:
                if prev_obj_done is not None and ob_done > prev_obj_done >= 0:
                    obj_times.append(gt)
                if extract_t is None and ext_f == 1:
                    extract_t = gt
                prev_obj_done = ob_done
                last_valid_m = (ob_done, ob_tot, ob_fail)

            for ev in fr["events"]:
                k = ev["k"]
                if k in ("anim", "tracer", "explosion_v4", "particle", "sound", "killfeed"):
                    continue
                egt, a, b, tk = ev["gt"], ev["a"], ev["b"], ev["tkind"]
                if k == "kill":
                    n_bb_kills += 1
                    h = last_hit.get(a)
                    who = h[0] if h and egt - h[1] <= rec_score.CREDIT_SECS and h[0] in lives else best_shooter(egt, ev["x"], ev["y"], True)
                    if who is not None:
                        lives[who].est_kills.append((egt, ev["aux"] or None, not en_alert.get(a, False)))
                elif k == "kill_by":
                    if tk == "enemy":
                        n_x_enemy += 1
                        if a in lives:
                            lives[a].x_kills.append((egt, ev["aux"] or "?", not en_alert.get(b, False)))
                    elif tk == "player" and a in lives and a != b:
                        lives[a].teamkills.append(egt)
                        if b in lives:
                            lives[b].killed_by_mate = True
                elif k == "melee_hit":
                    if a in lives and tk == "enemy" and b is not None:
                        last_hit[b] = (a, egt)
                elif k == "hurt":
                    if b in lives:
                        mate = a in lives and a != b
                        (lives[b].hurt_by_mate if mate else lives[b].hurt).append(egt)
                        lives[b].last_hurt = (egt, mate)
                        if mate:
                            lives[a].ff.append(egt)
                elif k == "downed" and a in lives:
                    lives[a].downs.append(egt)
                elif k == "up" and a in lives:
                    lives[a].ups.append(egt)
                elif k == "dead" and a in lives:
                    lives[a].t_dead = egt
                    lives[a].t1 = egt
                elif k == "spawn" and a is not None:
                    spawns.append((egt, a))

            if next_sample is None or gt >= next_sample:
                next_sample = gt + 1.0 / rec_score.P["sample_hz"]
                alive_e = [en for en in fr["enemies"] if not en[7]]
                for uid, px, py, dead, idle in ps_meta:
                    L = lives[uid]
                    if not L.local or dead:
                        continue
                    thr = 0.0
                    for en in alive_e:
                        dist = math.hypot(en[3] - px, en[4] - py)
                        if dist <= rec_score.P["near"]:
                            thr += rec_score.cost(en[1])
                        elif dist <= rec_score.P["mid"]:
                            thr += rec_score.P["mid_coef"] * rec_score.cost(en[1])
                    L.samples.append((gt, px, py, thr, idle))

        exact = n_x_enemy >= max(5, 0.3 * n_bb_kills)
        for L in lives.values():
            L.kills = L.x_kills if exact else L.est_kills
        g = dict(rd.header.get("game") or {})
        if last_valid_m:
            g.setdefault("objectives", list(last_valid_m))
        return {
            "file": rd.path, "lives": lives, "obj_times": obj_times, "extract_t": extract_t,
            "spawns": spawns, "exact": exact, "game": g,
            "lost_frames": rd.header.get("lost_frames") or 0,
            "frames": rd.header.get("frames_orig") or 1, "first_gt": first_gt,
        }
    finally:
        rd.close()


def main():
    ap = argparse.ArgumentParser(description="HellBox .hdrec v4 紧凑录像工具")
    sub = ap.add_subparsers(dest="cmd", required=True)
    c1 = sub.add_parser("convert", help="将 .jsonl.gz 转换为 .hdrec v4")
    c1.add_argument("src")
    c1.add_argument("dst", nargs="?")
    c2 = sub.add_parser("info", help="查看 .hdrec 摘要")
    c2.add_argument("src")
    args = ap.parse_args()
    if args.cmd == "convert":
        dst = convert_jsonl_to_hdrec(args.src, args.dst)
        print(f"已转换: {dst} ({os.path.getsize(dst) / 1e6:.2f} MB)")
    elif args.cmd == "info":
        rd = HdrecReader(args.src)
        g = rd.header.get("game") or {}
        print(
            f"{os.path.basename(rd.path)} (v{rd.version}): {rd.t1 - rd.t0:.1f}s, {len(rd.index)} 关键帧块, "
            f"enemy_z={rd.enemy_z}, names={len(rd.header.get('player_names') or {})}, "
            f"apps={len(rd.header.get('appearances') or {})}, seed={g.get('seed')} "
            f"diff={g.get('difficulty')} enemy={g.get('enemy')} obj={g.get('objectives')}"
        )
        rd.close()


if __name__ == "__main__":
    main()
