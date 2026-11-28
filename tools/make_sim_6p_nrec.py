#!/usr/bin/env python3
"""将一份真实的 4 人房主 .nrec 改写成合法的 6 人模拟 .nrec（供离线测试 5～8 人回放）。

原理：
- 原版引擎给每个 peer 分配 4096 对齐的 go_id 区间（slot 1: 0..4095, slot 2: 4096..8191,
  slot 3: 8192..12287, slot 4: 12288..16383）。
- 本工具完整保留原 4 名玩家与全部敌怪/关卡物件，再把 3 号与 4 号玩家的专属 go_id 区间
  各复制一份到 5 号（16384..20479）和 6 号（20480..24575）区间，分配新 peer_id、
  新 slot_index（5 / 6）、新玩家名（含中文验证 UTF-8 截断）与微微错开的潜兵坐标；
- 对所有记录（Header / GO_CREATE / GO_UPDATE / GO_DESTROY / GO_MIGRATE / RPC /
  PLAYER_META / KEYFRAME Section 1 & 2 / Footer / NEND）施加同一确定性克隆规则，
  保证顺序播放与前后 Seek 100% 逐字段一致。

用法：
  python tools/make_sim_6p_nrec.py <src_4p.nrec> <dst_6p.nrec>
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

REC_DICT_ADD = 0x01
REC_FRAME = 0x02
REC_GO_CREATE = 0x03
REC_GO_UPDATE = 0x04
REC_GO_DESTROY = 0x05
REC_GO_MIGRATE = 0x06
REC_RPC = 0x07
REC_KEYFRAME = 0x08
REC_PLAYER_META = 0x09
REC_FOOTER = 0xFF

# VTYPE 常量（【源码】C-netrec/delivery/format.md & mod/src/netplay.lua:174-189）
VTYPE_NIL = 0x00
VTYPE_FALSE = 0x01
VTYPE_TRUE = 0x02
VTYPE_INT = 0x03
VTYPE_UINT32 = 0x04
VTYPE_F32 = 0x05
VTYPE_F64 = 0x06
VTYPE_STR = 0x07
VTYPE_VEC3 = 0x08
VTYPE_QUAT = 0x09
VTYPE_VEC2 = 0x0A
VTYPE_ARRAY = 0x0B
VTYPE_INLINE_STR = 0x0C
VTYPE_GOID = 0x0D

INVALID_GO_ID = 65535  # 【源码】foundation/lua/util/network_util.lua:1
GOID_BLOCK = 4096      # 【源码】Bitsquid 引擎按 peer 分配 4096 块 go_id（实测 20261128_115915_12102155.nrec）

# 仅操作全局关卡状态、不应被克隆玩家重复触发的 RPC（避免重复删物件或重复结算）
SKIP_CLONE_RPCS = {
    "rpc_sync_deleted_level_entity",
    "rpc_on_mission_done",
    "rpc_on_mission_state_changed",
    "rpc_extraction_countdown",
    "rpc_update_objectve",
    "rpc_on_objective_completed",
}


class Reader:
    __slots__ = ("buf", "pos", "end")

    def __init__(self, buf: bytes, pos: int = 0, end: int | None = None):
        self.buf = buf
        self.pos = pos
        self.end = len(buf) if end is None else end

    def read(self, n: int) -> bytes:
        if n < 0 or self.pos + n > self.end:
            raise EOFError(f"EOF at {self.pos}+{n} > {self.end}")
        out = self.buf[self.pos:self.pos + n]
        self.pos += n
        return out

    def u8(self) -> int:
        b = self.buf[self.pos]
        self.pos += 1
        return b

    def u16(self) -> int:
        return struct.unpack("<H", self.read(2))[0]

    def u32(self) -> int:
        return struct.unpack("<I", self.read(4))[0]

    def u64(self) -> int:
        return struct.unpack("<Q", self.read(8))[0]

    def f32(self) -> float:
        return struct.unpack("<f", self.read(4))[0]

    def f64(self) -> float:
        return struct.unpack("<d", self.read(8))[0]

    def uvarint(self) -> int:
        res = 0
        shift = 0
        while True:
            b = self.u8()
            res |= (b & 0x7F) << shift
            if (b & 0x80) == 0:
                return res
            shift += 7

    def svarint(self) -> int:
        u = self.uvarint()
        return (u >> 1) ^ -(u & 1)

    def raw_str(self) -> str:
        n = self.uvarint()
        return self.read(n).decode("utf-8", errors="replace")

    def str_id(self, d: dict[int, str]) -> str:
        sid = self.uvarint()
        return d.get(sid, "")

    def value(self, d: dict[int, str]):
        t = self.u8()
        if t == VTYPE_NIL:
            return (t, None)
        if t == VTYPE_FALSE:
            return (t, False)
        if t == VTYPE_TRUE:
            return (t, True)
        if t == VTYPE_INT:
            return (t, self.svarint())
        if t == VTYPE_UINT32 or t == VTYPE_GOID:
            return (t, self.uvarint())
        if t == VTYPE_F32:
            return (t, self.f32())
        if t == VTYPE_F64:
            return (t, self.f64())
        if t == VTYPE_STR:
            return (t, self.str_id(d))
        if t == VTYPE_INLINE_STR:
            return (t, self.raw_str())
        if t == VTYPE_VEC3:
            return (t, (self.f32(), self.f32(), self.f32()))
        if t == VTYPE_QUAT:
            return (t, (self.f32(), self.f32(), self.f32(), self.f32()))
        if t == VTYPE_VEC2:
            return (t, (self.f32(), self.f32()))
        if t == VTYPE_ARRAY:
            n = self.uvarint()
            return (t, [self.value(d) for _ in range(n)])
        raise ValueError(f"Unknown VTYPE {t} at {self.pos - 1}")


def enc_uvarint(v: int) -> bytes:
    if v < 0:
        v = 0
    out = bytearray()
    while v >= 0x80:
        out.append((v & 0x7F) | 0x80)
        v >>= 7
    out.append(v)
    return bytes(out)


def enc_svarint(v: int) -> bytes:
    u = (-v * 2 - 1) if v < 0 else (v * 2)
    return enc_uvarint(u)


def enc_raw_str(s: str) -> bytes:
    b = s.encode("utf-8")
    return enc_uvarint(len(b)) + b


class DictTable:
    def __init__(self):
        self.id_to_str: list[str] = []
        self.str_to_id: dict[str, int] = {}

    def intern(self, s: str, emit_fn=None) -> int:
        if s == "":
            return 0
        existing = self.str_to_id.get(s)
        if existing is not None:
            return existing
        new_id = len(self.id_to_str) + 1
        self.id_to_str.append(s)
        self.str_to_id[s] = new_id
        if emit_fn is not None:
            emit_fn(REC_DICT_ADD, enc_uvarint(new_id) + enc_raw_str(s))
        return new_id


def intern_value_strings(val, dtab: DictTable, emit_fn) -> None:
    t, v = val
    if t == VTYPE_STR:
        dtab.intern(v, emit_fn)
    elif t == VTYPE_ARRAY:
        for item in v:
            intern_value_strings(item, dtab, emit_fn)


def enc_value(val, dtab: DictTable, emit_fn=None) -> bytes:
    t, v = val
    if t == VTYPE_NIL:
        return bytes([VTYPE_NIL])
    if t == VTYPE_FALSE:
        return bytes([VTYPE_FALSE])
    if t == VTYPE_TRUE:
        return bytes([VTYPE_TRUE])
    if t == VTYPE_INT:
        return bytes([VTYPE_INT]) + enc_svarint(v)
    if t == VTYPE_UINT32 or t == VTYPE_GOID:
        return bytes([t]) + enc_uvarint(v)
    if t == VTYPE_F32:
        return bytes([VTYPE_F32]) + struct.pack("<f", v)
    if t == VTYPE_F64:
        return bytes([VTYPE_F64]) + struct.pack("<d", v)
    if t == VTYPE_STR:
        return bytes([VTYPE_STR]) + enc_uvarint(dtab.intern(v, emit_fn))
    if t == VTYPE_INLINE_STR:
        return bytes([VTYPE_INLINE_STR]) + enc_raw_str(v)
    if t == VTYPE_VEC3:
        return bytes([VTYPE_VEC3]) + struct.pack("<fff", *v)
    if t == VTYPE_QUAT:
        return bytes([VTYPE_QUAT]) + struct.pack("<ffff", *v)
    if t == VTYPE_VEC2:
        return bytes([VTYPE_VEC2]) + struct.pack("<ff", *v)
    if t == VTYPE_ARRAY:
        return bytes([VTYPE_ARRAY]) + enc_uvarint(len(v)) + b"".join(enc_value(x, dtab, emit_fn) for x in v)
    raise ValueError(f"Unknown VTYPE {t}")


def _is_character_go_type(gtype: str) -> bool:
    """与 mod/src/netplay.lua CoreUtil.is_character_go_type 一致（注意潜兵类型含 enemy_target）。"""
    cleaned = gtype.replace("enemy_target", "")
    return "character" in cleaned and "enemy" not in cleaned


def _remap_value(val, gid_base: int, gid_delta: int, field_name: str | None = None,
                 is_pm: bool = False, is_char: bool = False,
                 new_slot: int = 0, new_name: str = "", pos_shift: tuple[float, float, float] = (0.0, 0.0, 0.0)):
    t, v = val
    if is_pm and field_name == "index":
        return (t if t in (VTYPE_INT, VTYPE_UINT32) else VTYPE_INT, new_slot)
    if is_pm and field_name == "name":
        if t == VTYPE_ARRAY:
            return (VTYPE_ARRAY, [(VTYPE_INT, b) for b in new_name.encode("utf-8")])
        if t in (VTYPE_STR, VTYPE_INLINE_STR):
            return (t, new_name)
    if is_char and field_name == "position" and t == VTYPE_VEC3:
        return (VTYPE_VEC3, (v[0] + pos_shift[0], v[1] + pos_shift[1], v[2] + pos_shift[2]))
    if t == VTYPE_GOID:
        if v != INVALID_GO_ID and gid_base <= v < gid_base + GOID_BLOCK:
            return (VTYPE_GOID, v + gid_delta)
        return val
    if t == VTYPE_ARRAY:
        return (VTYPE_ARRAY, [_remap_value(x, gid_base, gid_delta) for x in v])
    return val


def build_sim_6p(src_path: Path, dst_path: Path) -> dict:
    raw = src_path.read_bytes()
    r = Reader(raw)
    magic = r.read(4)
    assert magic == b"NREC", f"Invalid magic: {magic!r}"
    version = r.u16()
    flags = r.u16()
    assert version == 1, f"Unsupported version: {version}"
    hbody_len = r.u32()
    body_start = r.pos + hbody_len

    # 解析文件头
    recorded_unix_time = r.u32()
    base_game_time = r.f64()
    sample_interval_ms = r.u16()
    keyframe_interval_ms = r.u32()
    mission_seed = r.u32()
    pg_seed = r.u32()
    planet_region = r.u16()
    planet_reward = r.u32()
    hflags = r.u8()
    planet_name = r.raw_str()
    game_id = r.raw_str()
    local_peer_id = r.raw_str()
    host_peer_id = r.raw_str()
    build_game_rev = r.raw_str()
    build_game_hash = r.raw_str()
    build_engine_hash = r.raw_str()
    platform = r.raw_str()

    init_cnt = r.u8()
    init_players = []
    for _ in range(init_cnt):
        init_players.append({
            "slot": r.u8(),
            "pflags": r.u8(),
            "xp": r.u32(),
            "name": r.raw_str(),
            "peer_id": r.raw_str(),
            "platform": r.raw_str(),
        })

    # 解析尾标记与 Footer（拿到 body_end 与原字典）
    assert raw[-4:] == b"NEND", "Source file must have valid NEND trailer"
    footer_offset, t_ver, _t_res = struct.unpack("<QHH", raw[-16:-4])
    assert t_ver == 1
    fr = Reader(raw, footer_offset, len(raw) - 16)
    assert fr.u8() == REC_FOOTER
    _flen = fr.uvarint()
    ft_total_frames = fr.u32()
    ft_duration_ms = fr.u32()
    _ft_body_bytes = fr.u64()
    _ft_counts = [fr.u32() for _ in range(9)]
    ft_perf = (fr.u32(), fr.f64(), fr.f32(), fr.f32(), fr.u32())
    ft_end_reason = fr.raw_str()
    rcnt = fr.u8()
    ft_roster = []
    for _ in range(rcnt):
        ft_roster.append({
            "slot": r_slot if False else fr.u8(),
            "pflags": fr.u8(),
            "xp": fr.u32(),
            "peer_id": fr.raw_str(),
            "name": fr.raw_str(),
            "platform": fr.raw_str(),
        })
    kfcnt = fr.u32()
    for _ in range(kfcnt):
        fr.u32(); fr.u32(); fr.u32(); fr.u64()
    dcnt = fr.u32()
    src_dict = {i: fr.raw_str() for i in range(1, dcnt + 1)}

    # 找 3 号、4 号作为模板克隆成 5 号、6 号
    by_slot = {p["slot"]: p for p in ft_roster}
    assert 3 in by_slot and 4 in by_slot, f"Source must have slots 3 and 4, got {list(by_slot)}"

    # 两名新增模拟玩家规格（与 Bitsquid 4096 go_id 块及 hellbox_8p.lua 5~8 号默认名一致）
    clones = [
        {
            "src_slot": 3,
            "src_peer": by_slot[3]["peer_id"],
            "gid_base": 8192,      # slot 3 块
            "gid_delta": 8192,     # -> 16384..20479
            "new_slot": 5,
            "new_peer": "110000199000005",
            "new_name": "E. Eriksson",
            "new_xp": 2150000,
            "pos_shift": (2.5, 2.0, 0.0),
        },
        {
            "src_slot": 4,
            "src_peer": by_slot[4]["peer_id"],
            "gid_base": 12288,     # slot 4 块
            "gid_delta": 8192,     # -> 20480..24575
            "new_slot": 6,
            "new_peer": "110000199000006",
            "new_name": "F. Moreau(测试六号潜兵)",
            "new_xp": 1850000,
            "pos_shift": (-2.5, 2.0, 0.0),
        },
    ]

    def find_clone_for_gid(gid: int):
        for cl in clones:
            if cl["gid_base"] <= gid < cl["gid_base"] + GOID_BLOCK:
                return cl
        return None

    def find_clone_for_peer(peer: str):
        for cl in clones:
            if cl["src_peer"] == peer:
                return cl
        return None

    # 1) 写出新文件头（追加 5、6 号初始玩家）
    new_init = list(init_players)
    for cl in clones:
        new_init.append({
            "slot": cl["new_slot"],
            "pflags": 0,  # owned=false
            "xp": cl["new_xp"],
            "name": cl["new_name"],
            "peer_id": cl["new_peer"],
            "platform": "win32",
        })

    hbuf = bytearray()
    hbuf += struct.pack(
        "<IdHIIIHIB",
        recorded_unix_time,
        base_game_time,
        sample_interval_ms,
        keyframe_interval_ms,
        mission_seed,
        pg_seed,
        planet_region,
        planet_reward,
        hflags,
    )
    for s in (planet_name, game_id, local_peer_id, host_peer_id, build_game_rev, build_game_hash, build_engine_hash, platform):
        hbuf += enc_raw_str(s)
    hbuf += struct.pack("<B", len(new_init))
    for p in new_init:
        hbuf += struct.pack("<BBI", p["slot"], p["pflags"], p["xp"])
        hbuf += enc_raw_str(p["name"]) + enc_raw_str(p["peer_id"]) + enc_raw_str(p["platform"])

    out = bytearray()
    out += b"NREC" + struct.pack("<HHI", 1, flags, len(hbuf)) + hbuf
    out_body_start = len(out)

    dtab = DictTable()
    counts = {
        REC_DICT_ADD: 0,
        REC_FRAME: 0,
        REC_GO_CREATE: 0,
        REC_GO_UPDATE: 0,
        REC_GO_DESTROY: 0,
        REC_GO_MIGRATE: 0,
        REC_RPC: 0,
        REC_KEYFRAME: 0,
        REC_PLAYER_META: 0,
    }
    kf_index_out: list[tuple[int, int, int, int]] = []

    def emit(rtype: int, payload: bytes) -> int:
        off = len(out)
        out.append(rtype)
        out.extend(enc_uvarint(len(payload)))
        out.extend(payload)
        counts[rtype] += 1
        return off

    # 预先把两位新 peer_id 登记入字典（保证后续引用有 id）
    for cl in clones:
        dtab.intern(cl["new_peer"], emit)
        dtab.intern(cl["new_name"], emit)

    # 追踪源对象类型，以便在 GO_UPDATE 时知道该 go_id 是不是 player_mission / character
    src_obj_type: dict[int, str] = {}
    stream_dict: dict[int, str] = {}

    sr = Reader(raw, body_start, footer_offset)
    while sr.pos < footer_offset:
        rtype = sr.u8()
        plen = sr.uvarint()
        pend = sr.pos + plen
        pr = Reader(raw, sr.pos, pend)
        sr.pos = pend

        if rtype == REC_DICT_ADD:
            sid = pr.uvarint()
            sval = pr.raw_str()
            stream_dict[sid] = sval
            dtab.intern(sval, emit)

        elif rtype == REC_FRAME:
            emit(REC_FRAME, pr.buf[pr.pos:pr.end])

        elif rtype == REC_GO_CREATE:
            gid = pr.uvarint()
            kind = pr.u8()
            gtype = pr.str_id(stream_dict)
            owner = pr.str_id(stream_dict)
            fcnt = pr.uvarint()
            fields = [(pr.str_id(stream_dict), pr.value(stream_dict)) for _ in range(fcnt)]
            src_obj_type[gid] = gtype

            # 原始对象原样重编码
            p1 = bytearray()
            p1 += enc_uvarint(gid) + bytes([kind])
            p1 += enc_uvarint(dtab.intern(gtype, emit))
            p1 += enc_uvarint(dtab.intern(owner, emit))
            p1 += enc_uvarint(len(fields))
            for fn, fv in fields:
                p1 += enc_uvarint(dtab.intern(fn, emit)) + enc_value(fv, dtab, emit)
            emit(REC_GO_CREATE, bytes(p1))

            # 若属于 3/4 号块，同步写出克隆对象（5/6 号）
            cl = find_clone_for_gid(gid)
            if cl is not None:
                is_pm = (gtype == "player_mission")
                is_char = _is_character_go_type(gtype)
                new_gid = gid + cl["gid_delta"]
                new_owner = cl["new_peer"] if owner == cl["src_peer"] else owner
                p2 = bytearray()
                p2 += enc_uvarint(new_gid) + bytes([kind])
                p2 += enc_uvarint(dtab.intern(gtype, emit))
                p2 += enc_uvarint(dtab.intern(new_owner, emit))
                p2 += enc_uvarint(len(fields))
                for fn, fv in fields:
                    rv = _remap_value(
                        fv, cl["gid_base"], cl["gid_delta"],
                        field_name=fn, is_pm=is_pm, is_char=is_char,
                        new_slot=cl["new_slot"], new_name=cl["new_name"], pos_shift=cl["pos_shift"],
                    )
                    p2 += enc_uvarint(dtab.intern(fn, emit)) + enc_value(rv, dtab, emit)
                emit(REC_GO_CREATE, bytes(p2))

        elif rtype == REC_GO_UPDATE:
            gid = pr.uvarint()
            uflags = pr.u8()
            fcnt = pr.uvarint()
            fields = [(pr.str_id(stream_dict), pr.value(stream_dict)) for _ in range(fcnt)]

            p1 = bytearray()
            p1 += enc_uvarint(gid) + bytes([uflags]) + enc_uvarint(len(fields))
            for fn, fv in fields:
                p1 += enc_uvarint(dtab.intern(fn, emit)) + enc_value(fv, dtab, emit)
            emit(REC_GO_UPDATE, bytes(p1))

            cl = find_clone_for_gid(gid)
            if cl is not None:
                gtype = src_obj_type.get(gid, "")
                is_pm = (gtype == "player_mission")
                is_char = _is_character_go_type(gtype)
                p2 = bytearray()
                p2 += enc_uvarint(gid + cl["gid_delta"]) + bytes([uflags]) + enc_uvarint(len(fields))
                for fn, fv in fields:
                    rv = _remap_value(
                        fv, cl["gid_base"], cl["gid_delta"],
                        field_name=fn, is_pm=is_pm, is_char=is_char,
                        new_slot=cl["new_slot"], new_name=cl["new_name"], pos_shift=cl["pos_shift"],
                    )
                    p2 += enc_uvarint(dtab.intern(fn, emit)) + enc_value(rv, dtab, emit)
                emit(REC_GO_UPDATE, bytes(p2))

        elif rtype == REC_GO_DESTROY:
            gid = pr.uvarint()
            peer = pr.str_id(stream_dict)
            emit(REC_GO_DESTROY, enc_uvarint(gid) + enc_uvarint(dtab.intern(peer, emit)))
            cl = find_clone_for_gid(gid)
            if cl is not None:
                new_peer = cl["new_peer"] if peer == cl["src_peer"] else peer
                emit(REC_GO_DESTROY, enc_uvarint(gid + cl["gid_delta"]) + enc_uvarint(dtab.intern(new_peer, emit)))

        elif rtype == REC_GO_MIGRATE:
            gid = pr.uvarint()
            new_owner = pr.str_id(stream_dict)
            old_owner = pr.str_id(stream_dict)
            emit(
                REC_GO_MIGRATE,
                enc_uvarint(gid) + enc_uvarint(dtab.intern(new_owner, emit)) + enc_uvarint(dtab.intern(old_owner, emit)),
            )
            cl = find_clone_for_gid(gid)
            if cl is not None:
                no2 = cl["new_peer"] if new_owner == cl["src_peer"] else new_owner
                oo2 = cl["new_peer"] if old_owner == cl["src_peer"] else old_owner
                emit(
                    REC_GO_MIGRATE,
                    enc_uvarint(gid + cl["gid_delta"]) + enc_uvarint(dtab.intern(no2, emit)) + enc_uvarint(dtab.intern(oo2, emit)),
                )

        elif rtype == REC_RPC:
            direction = pr.u8()
            tmode = pr.u8()
            sender = pr.str_id(stream_dict)
            rname = pr.str_id(stream_dict)
            tp_cnt = pr.uvarint()
            target_peers = [pr.str_id(stream_dict) for _ in range(tp_cnt)]
            acnt = pr.uvarint()
            args = [pr.value(stream_dict) for _ in range(acnt)]

            p1 = bytearray([direction, tmode])
            p1 += enc_uvarint(dtab.intern(sender, emit))
            p1 += enc_uvarint(dtab.intern(rname, emit))
            p1 += enc_uvarint(len(target_peers))
            for tp in target_peers:
                p1 += enc_uvarint(dtab.intern(tp, emit))
            p1 += enc_uvarint(len(args))
            for a in args:
                p1 += enc_value(a, dtab, emit)
            emit(REC_RPC, bytes(p1))

            cl = find_clone_for_peer(sender)
            if cl is not None and rname not in SKIP_CLONE_RPCS:
                p2 = bytearray([direction, tmode])
                p2 += enc_uvarint(dtab.intern(cl["new_peer"], emit))
                p2 += enc_uvarint(dtab.intern(rname, emit))
                p2 += enc_uvarint(len(target_peers))
                for tp in target_peers:
                    tp2 = cl["new_peer"] if tp == cl["src_peer"] else tp
                    p2 += enc_uvarint(dtab.intern(tp2, emit))
                p2 += enc_uvarint(len(args))
                for a in args:
                    ra = _remap_value(a, cl["gid_base"], cl["gid_delta"])
                    p2 += enc_value(ra, dtab, emit)
                emit(REC_RPC, bytes(p2))

        elif rtype == REC_PLAYER_META:
            gid = pr.uvarint()
            slot = pr.u8()
            pflags = pr.u8()
            xp = pr.u32()
            owner_peer = pr.str_id(stream_dict)
            name = pr.str_id(stream_dict)
            plat = pr.str_id(stream_dict)

            def _enc_pm(g, sl, pf, x, op, nm, pl):
                return (
                    enc_uvarint(g)
                    + struct.pack("<BBI", sl, pf, x)
                    + enc_uvarint(dtab.intern(op, emit))
                    + enc_uvarint(dtab.intern(nm, emit))
                    + enc_uvarint(dtab.intern(pl, emit))
                )

            emit(REC_PLAYER_META, _enc_pm(gid, slot, pflags, xp, owner_peer, name, plat))
            cl = find_clone_for_gid(gid)
            if cl is not None:
                emit(REC_PLAYER_META, _enc_pm(gid + cl["gid_delta"], cl["new_slot"], 0, cl["new_xp"], cl["new_peer"], cl["new_name"], plat))

        elif rtype == REC_KEYFRAME:
            assert pr.read(4) == b"KFRM"
            kf_idx = pr.uvarint()
            t_ms = pr.uvarint()
            frame = pr.uvarint()

            # Section 1: alive objects
            ocnt = pr.uvarint()
            objs_out = []
            for _ in range(ocnt):
                gid = pr.uvarint()
                kind = pr.u8()
                gtype = pr.str_id(stream_dict)
                owner = pr.str_id(stream_dict)
                fcnt = pr.uvarint()
                fields = [(pr.str_id(stream_dict), pr.value(stream_dict)) for _ in range(fcnt)]
                objs_out.append((gid, kind, gtype, owner, fields))

                cl = find_clone_for_gid(gid)
                if cl is not None:
                    is_pm = (gtype == "player_mission")
                    is_char = _is_character_go_type(gtype)
                    new_owner = cl["new_peer"] if owner == cl["src_peer"] else owner
                    new_fields = [
                        (
                            fn,
                            _remap_value(
                                fv, cl["gid_base"], cl["gid_delta"],
                                field_name=fn, is_pm=is_pm, is_char=is_char,
                                new_slot=cl["new_slot"], new_name=cl["new_name"], pos_shift=cl["pos_shift"],
                            ),
                        )
                        for fn, fv in fields
                    ]
                    objs_out.append((gid + cl["gid_delta"], kind, gtype, new_owner, new_fields))

            # Section 2: world / component snapshots
            dl_cnt = pr.uvarint()
            destroyed_levels = [pr.uvarint() for _ in range(dl_cnt)]

            fh_cnt = pr.uvarint()
            found_hidden = [pr.uvarint() for _ in range(fh_cnt)]

            st_cnt = pr.uvarint()
            strat_infos = []
            for _ in range(st_cnt):
                e = (pr.uvarint(), pr.u8(), pr.uvarint(), pr.u8(), pr.f32())
                strat_infos.append(e)
                cl = find_clone_for_gid(e[0])
                if cl is not None:
                    strat_infos.append((e[0] + cl["gid_delta"], e[1], e[2], e[3], e[4]))

            gr_cnt = pr.uvarint()
            gren_infos = []
            for _ in range(gr_cnt):
                e = (pr.uvarint(), pr.str_id(stream_dict))
                gren_infos.append(e)
                cl = find_clone_for_gid(e[0])
                if cl is not None:
                    gren_infos.append((e[0] + cl["gid_delta"], e[1]))

            ms_cnt = pr.uvarint()
            mission_states = [(pr.uvarint(), pr.u8()) for _ in range(ms_cnt)]

            an_cnt = pr.uvarint()
            anim_states = []
            for _ in range(an_cnt):
                e = (pr.uvarint(), pr.value(stream_dict))
                anim_states.append(e)
                cl = find_clone_for_gid(e[0])
                if cl is not None:
                    anim_states.append((e[0] + cl["gid_delta"], e[1]))

            ex_cnt = pr.uvarint()
            extract_cds = [(pr.uvarint(), pr.f32(), pr.f32()) for _ in range(ex_cnt)]

            fo_cnt = pr.uvarint()
            fortify_states = [(pr.uvarint(), pr.uvarint(), pr.uvarint(), pr.u8(), pr.f32()) for _ in range(fo_cnt)]

            ph_cnt = pr.uvarint()
            patrol_hud = [(pr.f32(), pr.f32(), pr.uvarint()) for _ in range(ph_cnt)]

            extras_rest = pr.buf[pr.pos:pr.end]

            # 先把关键帧中出现的全部字符串登记进字典（确保 DICT_ADD 在 KEYFRAME 之前）
            for _gid, _kind, gtype, owner, fields in objs_out:
                dtab.intern(gtype, emit)
                dtab.intern(owner, emit)
                for fn, fv in fields:
                    dtab.intern(fn, emit)
                    intern_value_strings(fv, dtab, emit)
            for _gid, gname in gren_infos:
                dtab.intern(gname, emit)
            for _gid, av in anim_states:
                intern_value_strings(av, dtab, emit)

            kp = bytearray(b"KFRM")
            kp += enc_uvarint(kf_idx) + enc_uvarint(t_ms) + enc_uvarint(frame)
            kp += enc_uvarint(len(objs_out))
            for gid, kind, gtype, owner, fields in objs_out:
                kp += enc_uvarint(gid) + bytes([kind])
                kp += enc_uvarint(dtab.intern(gtype))
                kp += enc_uvarint(dtab.intern(owner))
                kp += enc_uvarint(len(fields))
                for fn, fv in fields:
                    kp += enc_uvarint(dtab.intern(fn)) + enc_value(fv, dtab)

            kp += enc_uvarint(len(destroyed_levels)) + b"".join(enc_uvarint(x) for x in destroyed_levels)
            kp += enc_uvarint(len(found_hidden)) + b"".join(enc_uvarint(x) for x in found_hidden)
            kp += enc_uvarint(len(strat_infos))
            for g, a, b, c, d in strat_infos:
                kp += enc_uvarint(g) + bytes([a]) + enc_uvarint(b) + bytes([c]) + struct.pack("<f", d)
            kp += enc_uvarint(len(gren_infos))
            for g, gn in gren_infos:
                kp += enc_uvarint(g) + enc_uvarint(dtab.intern(gn))
            kp += enc_uvarint(len(mission_states))
            for g, s_val in mission_states:
                kp += enc_uvarint(g) + bytes([s_val])
            kp += enc_uvarint(len(anim_states))
            for g, av in anim_states:
                kp += enc_uvarint(g) + enc_value(av, dtab)
            kp += enc_uvarint(len(extract_cds))
            for g, t1, t2 in extract_cds:
                kp += enc_uvarint(g) + struct.pack("<ff", t1, t2)
            kp += enc_uvarint(len(fortify_states))
            for g, a, b, c, d in fortify_states:
                kp += enc_uvarint(g) + enc_uvarint(a) + enc_uvarint(b) + bytes([c]) + struct.pack("<f", d)
            kp += enc_uvarint(len(patrol_hud))
            for x, y, c in patrol_hud:
                kp += struct.pack("<ff", x, y) + enc_uvarint(c)
            kp += extras_rest

            kf_off = emit(REC_KEYFRAME, bytes(kp))
            kf_index_out.append((kf_idx, t_ms, frame, kf_off))

        else:
            raise ValueError(f"Unexpected record type {rtype:#x}")

    # 2) 写出 REC_FOOTER + NEND
    new_roster = list(ft_roster)
    for cl in clones:
        new_roster.append({
            "slot": cl["new_slot"],
            "pflags": 0,
            "xp": cl["new_xp"],
            "peer_id": cl["new_peer"],
            "name": cl["new_name"],
            "platform": "win32",
        })

    new_footer_offset = len(out)
    body_bytes = new_footer_offset - out_body_start
    fp = bytearray()
    fp += struct.pack("<IIQ", ft_total_frames, ft_duration_ms, body_bytes)
    fp += struct.pack(
        "<9I",
        counts[REC_DICT_ADD],
        counts[REC_FRAME],
        counts[REC_GO_CREATE],
        counts[REC_GO_UPDATE],
        counts[REC_GO_DESTROY],
        counts[REC_GO_MIGRATE],
        counts[REC_RPC],
        counts[REC_KEYFRAME],
        counts[REC_PLAYER_META],
    )
    fp += struct.pack("<IdffI", *ft_perf)
    fp += enc_raw_str(ft_end_reason)
    fp += struct.pack("<B", len(new_roster))
    for p in new_roster:
        fp += struct.pack("<BBI", p["slot"], p["pflags"], p["xp"])
        fp += enc_raw_str(p["peer_id"]) + enc_raw_str(p["name"]) + enc_raw_str(p["platform"])
    fp += struct.pack("<I", len(kf_index_out))
    for kidx, t_ms, frame, foff in kf_index_out:
        fp += struct.pack("<IIIQ", kidx, t_ms, frame, foff)
    fp += struct.pack("<I", len(dtab.id_to_str))
    for s in dtab.id_to_str:
        fp += enc_raw_str(s)

    out.append(REC_FOOTER)
    out += enc_uvarint(len(fp))
    out += fp
    out += struct.pack("<QHH", new_footer_offset, 1, 0) + b"NEND"

    dst_path.parent.mkdir(parents=True, exist_ok=True)
    dst_path.write_bytes(bytes(out))

    return {
        "src": str(src_path),
        "dst": str(dst_path),
        "size": len(out),
        "seed": mission_seed,
        "duration_ms": ft_duration_ms,
        "roster": [(p["slot"], p["name"], p["peer_id"]) for p in new_roster],
        "counts": counts,
        "kfs": len(kf_index_out),
    }


def main() -> int:
    if len(sys.argv) != 3:
        print("Usage: python tools/make_sim_6p_nrec.py <src_4p.nrec> <dst_6p.nrec>", file=sys.stderr)
        return 2
    info = build_sim_6p(Path(sys.argv[1]), Path(sys.argv[2]))
    print(f"[OK] 已生成模拟 6 人录像: {info['dst']} ({info['size']} 字节, seed={info['seed']}, dur={info['duration_ms']}ms, kfs={info['kfs']})")
    for slot, name, peer in info["roster"]:
        print(f"  P{slot}: {name} (peer={peer})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
