r"""读取游戏内 mod/src/replay_rec.lua 写出的高精度 3D 回放采集表（ReplayRecMod.t）。

与 bridge.py / mech_feed.py 并行工作，提供方案 A 所需的全部增强轨：
- 玩家真实 UTF-8 昵称、外观 6 件套索引、载具座位
- 载具/炮台（含独立炮塔朝向）
- 飞行中 3D 抛射物（M-25 迫击炮弹、手雷、RPG/导弹）与持续危害区（毒池/火墙）
- 战备信标（红/蓝/倒计时）、空投仓（含下落高度 z）、撤离信标
- 精确 6DoF 镜头（CameraManager.position + follow_spin/angle/distance）
- 零降频事件环：anim / tracer / explosion_v4 / sound / killfeed / particle
"""
import ctypes
import struct
import time
from dataclasses import dataclass, field

from bridge import Bridge, k32

VERSION = 1
MAGIC_VALUES = (51827364.5, -414159.25, 3718.125, 5294967296.625)
MAGIC = struct.pack("<4d", *MAGIC_VALUES)

H = 32
MAX_PLAYERS, PMF = 8, 10
MAX_VEH, VF = 16, 10
MAX_PROJ, PJF = 32, 8
MAX_PROPS, PPF = 24, 9
MAX_EV, EVF = 512, 14
MAX_STRINGS, SL = 512, 64
ERR_LEN = 200

PM0 = H + 1
V0 = PM0 + MAX_PLAYERS * PMF
PJ0 = V0 + MAX_VEH * VF
PP0 = PJ0 + MAX_PROJ * PJF
EV0 = PP0 + MAX_PROPS * PPF
S0 = EV0 + MAX_EV * EVF
ERR0 = S0 + MAX_STRINGS * SL
TOTAL_N = ERR0 + ERR_LEN

WHO_KIND = {0: "other", 1: "player", 2: "enemy", 3: "hellpod", 4: "vehicle"}
KF_KIND = {1: "dead", 2: "downed", 3: "up", 4: "teamkill"}
KF_KILLER_KIND = {0: "other", 1: "enemy", 2: "player", 3: "hellpod", 4: "vehicle"}


def _T(v, i):
    return v[i - 1]


@dataclass
class ReplayFrame:
    frame: int
    game_time: float
    dt: float
    players_meta: dict = field(default_factory=dict)  # uid -> {name, appearance, veh, seat}
    vehicles: list = field(default_factory=list)
    projectiles: list = field(default_factory=list)
    props: list = field(default_factory=list)
    cam: dict = None
    events: list = field(default_factory=list)
    lost_events: int = 0
    errors: int = 0
    hook_errors: int = 0
    bridge_frame: int = -1


class ReplayFeed:
    def __init__(self, pid, addr):
        self.pid, self.addr = pid, addr
        self.handle = k32.OpenProcess(0x0010 | 0x0400, False, pid)
        self.buf = ctypes.create_string_buffer(TOTAL_N * 8)
        self.strings = {}
        self.last_frame = None
        self.last_seq = None

    @classmethod
    def attach(cls, pid, wait=0.3):
        cands = []
        for a in Bridge.scan(pid, magic=MAGIC):
            t = cls(pid, a)
            v = t.raw()
            if v and int(v[4]) == VERSION:
                cands.append((t, v[5]))
            else:
                t.close()
        if not cands:
            return None
        if len(cands) > 1:
            time.sleep(wait)
            moving = [(t, f) for t, f in cands if (t.raw() or [0] * 6)[5] != f]
            cands = moving or cands
        best = max(cands, key=lambda c: c[1])[0]
        for t, _ in cands:
            if t is not best:
                t.close()
        return best

    def close(self):
        if self.handle:
            k32.CloseHandle(self.handle)
            self.handle = None

    def raw(self):
        got = ctypes.c_size_t()
        if (
            not self.handle
            or not k32.ReadProcessMemory(self.handle, self.addr, self.buf, TOTAL_N * 8, ctypes.byref(got))
            or got.value != TOTAL_N * 8
        ):
            return None
        v = memoryview(self.buf.raw).cast("d")
        if tuple(v[0:4]) != MAGIC_VALUES:
            return None
        return v

    def string(self, v, idx):
        i = int(idx)
        if i < 0:
            return ""
        s = self.strings.get(i)
        if s is None:
            base = S0 + i * SL
            n = int(_T(v, base))
            if n <= 0 or n >= SL:
                return ""
            s = bytes(int(c) & 0xFF for c in v[base:base + n]).decode("utf-8", errors="replace")
            self.strings[i] = s
        return s

    def read(self, only_new=True):
        for _ in range(3):
            v = self.raw()
            if v is None:
                return None
            if _T(v, 6) == _T(v, 7):
                break
        else:
            return None
        frame = int(_T(v, 6))
        if only_new and frame == self.last_frame:
            return None
        self.last_frame = frame
        return self._parse(v, frame)

    def _parse(self, v, frame):
        S = lambda idx: self.string(v, idx)  # noqa: E731
        rf = ReplayFrame(
            frame=frame,
            game_time=_T(v, 9),
            dt=_T(v, 8),
            errors=int(_T(v, 11)),
            hook_errors=int(_T(v, 12)),
            bridge_frame=int(_T(v, 29)),
        )

        # 玩家元数据
        np = min(MAX_PLAYERS, max(0, int(_T(v, 16))))
        for i in range(np):
            b = PM0 + i * PMF
            uid = int(_T(v, b))
            if uid <= 0:
                continue
            rf.players_meta[uid] = {
                "name": S(_T(v, b + 1)),
                "appearance": [
                    int(_T(v, b + 2)), int(_T(v, b + 3)), int(_T(v, b + 4)),
                    int(_T(v, b + 5)), int(_T(v, b + 6)), int(_T(v, b + 7)),
                ],
                "veh": int(_T(v, b + 8)),
                "seat": int(_T(v, b + 9)),
            }

        # 载具与炮台
        nv = min(MAX_VEH, max(0, int(_T(v, 17))))
        for i in range(nv):
            b = V0 + i * VF
            vid = int(_T(v, b))
            vtype = S(_T(v, b + 1))
            if vid > 0 and vtype:
                rf.vehicles.append({
                    "id": vid, "type": vtype,
                    "x": _T(v, b + 2), "y": _T(v, b + 3), "z": _T(v, b + 4),
                    "rot_norm": _T(v, b + 5), "trot_norm": _T(v, b + 6),
                    "hp": _T(v, b + 7), "flags": int(_T(v, b + 8)),
                })

        # 飞行抛射物 & 持续危害区
        npj = min(MAX_PROJ, max(0, int(_T(v, 18))))
        for i in range(npj):
            b = PJ0 + i * PJF
            pid = int(_T(v, b))
            path = S(_T(v, b + 1))
            if pid > 0 and path:
                rf.projectiles.append({
                    "id": pid, "path": path,
                    "x": _T(v, b + 2), "y": _T(v, b + 3), "z": _T(v, b + 4),
                    "rot_norm": _T(v, b + 5), "flags": int(_T(v, b + 6)),
                })

        # 战备信标 / 空投仓 / 撤离信标
        npp = min(MAX_PROPS, max(0, int(_T(v, 19))))
        for i in range(npp):
            b = PP0 + i * PPF
            ppid = int(_T(v, b))
            if ppid > 0:
                rf.props.append({
                    "id": ppid, "path": S(_T(v, b + 1)),
                    "x": _T(v, b + 2), "y": _T(v, b + 3), "z": _T(v, b + 4),
                    "rot_norm": _T(v, b + 5), "timer": _T(v, b + 6),
                    "kind": int(_T(v, b + 7)), "active": _T(v, b + 8) == 1,
                })

        # 精确 6DoF 镜头
        if _T(v, 20) == 1:
            rf.cam = {
                "gx": _T(v, 21), "gy": _T(v, 22),
                "cx": _T(v, 23), "cy": _T(v, 24), "cz": _T(v, 25),
                "spin": _T(v, 26), "angle": _T(v, 27), "dist": _T(v, 28),
                "exact": True,
            }

        # 事件环
        rf.events, rf.lost_events = self._events(v, S)
        return rf

    def _events(self, v, S):
        seq = int(_T(v, 14))
        if self.last_seq is None:
            self.last_seq = seq
            return [], 0
        if seq < self.last_seq:
            self.last_seq = 0
        lost = max(0, seq - self.last_seq - MAX_EV)
        out = []
        for n in range(max(self.last_seq + 1, seq - MAX_EV + 1), seq + 1):
            b = EV0 + ((n - 1) % MAX_EV) * EVF
            if int(_T(v, b)) != n:
                lost += 1
                continue
            gt = _T(v, b + 1)
            k = int(_T(v, b + 2))
            if k == 1:  # ANIM
                ev_name = S(_T(v, b + 5))
                if ev_name:
                    out.append({
                        "k": "anim", "gt": gt,
                        "id": int(_T(v, b + 3)),
                        "is_enemy": int(_T(v, b + 4)) == 1,
                        "ev": ev_name,
                    })
            elif k == 2:  # TRACER
                out.append({
                    "k": "tracer", "gt": gt,
                    "tracer": S(_T(v, b + 3)) or "rifle_tracer",
                    "x": _T(v, b + 4), "y": _T(v, b + 5), "z": _T(v, b + 6),
                    "tx": _T(v, b + 7), "ty": _T(v, b + 8), "tz": _T(v, b + 9),
                    "bounce": int(_T(v, b + 10)) == 1,
                })
            elif k == 3:  # EXPLOSION_V4
                out.append({
                    "k": "explosion_v4", "gt": gt,
                    "owner": int(_T(v, b + 3)),
                    "owner_kind": WHO_KIND.get(int(_T(v, b + 4)), "other"),
                    "x": _T(v, b + 5), "y": _T(v, b + 6), "z": _T(v, b + 7),
                    "radius": _T(v, b + 8),
                    "effect": S(_T(v, b + 9)),
                    "audio": S(_T(v, b + 10)),
                })
            elif k == 4:  # SOUND
                sn = S(_T(v, b + 3))
                if sn:
                    out.append({
                        "k": "sound", "gt": gt, "sound": sn,
                        "x": _T(v, b + 4), "y": _T(v, b + 5), "z": _T(v, b + 6),
                    })
            elif k == 5:  # KILLFEED
                kff = int(_T(v, b + 10))
                out.append({
                    "k": "killfeed", "gt": gt,
                    "kf_kind": KF_KIND.get(int(_T(v, b + 3)), "dead"),
                    "victim": int(_T(v, b + 4)),
                    "killer": int(_T(v, b + 5)),
                    "killer_kind": KF_KILLER_KIND.get(int(_T(v, b + 6)), "other"),
                    "victim_name": S(_T(v, b + 7)),
                    "killer_name": S(_T(v, b + 8)),
                    "source": S(_T(v, b + 9)),
                    "ff": bool(kff & 1), "self": bool(kff & 2), "fell": bool(kff & 4),
                })
            elif k == 6:  # PARTICLE
                fx = S(_T(v, b + 3))
                if fx:
                    out.append({
                        "k": "particle", "gt": gt, "effect": fx,
                        "x": _T(v, b + 4), "y": _T(v, b + 5), "z": _T(v, b + 6),
                    })
        self.last_seq = seq
        return out, lost
