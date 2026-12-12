#!/usr/bin/env python3
"""HD1 联机录像 (.nrec v1) 检查与完整性校验工具。

用法：
    python tools/netrec_inspect.py <文件.nrec>

按 delivery/format.md 规范解析文件头、正文流、关键帧、文件尾统计与索引，并校验：
- 字典与时间轴单调性
- 每个被引用的 go_id 在引用前已创建且尚未销毁；无重复创建活跃 go_id
- 每个关键帧的存活对象集合与逐个字段值，与从头顺序累加到该时刻的结果完全一致
- 文件尾统计、关键帧索引偏移与全量字典一致性（同时兼容无 Footer 的崩溃残档）
"""

from __future__ import annotations

import datetime
import math
import struct
import sys
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

# 格式常量（与 delivery/format.md、mod/src/netrec.lua 一致）
MAGIC_HEADER = b"NREC"
MAGIC_KEYFRAME = b"KFRM"
MAGIC_TRAILER = b"NEND"
FORMAT_VERSION = 1          # 【暂定】.nrec 文件格式版本号
INVALID_GAME_OBJECT_ID = 65535  # 【源码】foundation/lua/util/network_util.lua:1
MAX_REPORTED_ISSUES = 20    # 【暂定】完整性问题最多列出的条数

REC_DICT_ADD = 0x01
REC_FRAME = 0x02
REC_GO_CREATE = 0x03
REC_GO_UPDATE = 0x04
REC_GO_DESTROY = 0x05
REC_GO_MIGRATE = 0x06
REC_RPC = 0x07
REC_KEYFRAME = 0x08
REC_PLAYER_META = 0x09
REC_HB_STATE = 0x0A
REC_FOOTER = 0xFF

REC_NAMES = {
    REC_DICT_ADD: "REC_DICT_ADD",
    REC_FRAME: "REC_FRAME",
    REC_GO_CREATE: "REC_GO_CREATE",
    REC_GO_UPDATE: "REC_GO_UPDATE",
    REC_GO_DESTROY: "REC_GO_DESTROY",
    REC_GO_MIGRATE: "REC_GO_MIGRATE",
    REC_RPC: "REC_RPC",
    REC_KEYFRAME: "REC_KEYFRAME",
    REC_PLAYER_META: "REC_PLAYER_META",
    REC_HB_STATE: "REC_HB_STATE",
    REC_FOOTER: "REC_FOOTER",
}

VT_NIL = 0x00
VT_FALSE = 0x01
VT_TRUE = 0x02
VT_INT = 0x03
VT_UINT32 = 0x04
VT_F32 = 0x05
VT_F64 = 0x06
VT_STR = 0x07
VT_VEC3 = 0x08
VT_QUAT = 0x09
VT_VEC2 = 0x0A
VT_ARRAY = 0x0B
VT_INLINE_STR = 0x0C
VT_GOID = 0x0D

GOKIND_NAMES = {
    0: "pre_defined",
    1: "dynamic",
    2: "level",
    3: "parented",
}

TMODE_NAMES = {
    0: "ALL",
    1: "OTHERS",
    2: "OTHERS_EXCEPT",
    3: "TO",
    4: "SPECIFIED",
    5: "RECEIVED",
}


class Reader:
    """小端序二进制切片读取器。"""

    __slots__ = ("buf", "pos", "end")

    def __init__(self, buf: bytes | memoryview, pos: int = 0, end: int | None = None):
        self.buf = buf
        self.pos = pos
        self.end = len(buf) if end is None else end

    def remaining(self) -> int:
        return self.end - self.pos

    def read_bytes(self, n: int) -> bytes:
        if self.pos + n > self.end:
            raise EOFError(f"需要 {n} 字节但仅剩 {self.end - self.pos} 字节（偏移 {self.pos}）")
        out = bytes(self.buf[self.pos : self.pos + n])
        self.pos += n
        return out

    def u8(self) -> int:
        if self.pos + 1 > self.end:
            raise EOFError(f"读取 u8 越界（偏移 {self.pos}）")
        v = self.buf[self.pos]
        self.pos += 1
        return int(v)

    def u16(self) -> int:
        return struct.unpack("<H", self.read_bytes(2))[0]

    def u32(self) -> int:
        return struct.unpack("<I", self.read_bytes(4))[0]

    def u64(self) -> int:
        return struct.unpack("<Q", self.read_bytes(8))[0]

    def f32(self) -> float:
        return struct.unpack("<f", self.read_bytes(4))[0]

    def f64(self) -> float:
        return struct.unpack("<d", self.read_bytes(8))[0]

    def uvarint(self) -> int:
        result = 0
        shift = 0
        while True:
            b = self.u8()
            result |= (b & 0x7F) << shift
            if (b & 0x80) == 0:
                return result
            shift += 7
            if shift > 70:
                raise ValueError(f"uvarint 过长（偏移 {self.pos}）")

    def svarint(self) -> int:
        u = self.uvarint()
        return (u >> 1) if (u & 1) == 0 else -((u + 1) >> 1)

    def raw_str(self) -> str:
        n = self.uvarint()
        return self.read_bytes(n).decode("utf-8", errors="replace")


@dataclass(frozen=True)
class WireValue:
    """保留原始值类型标记的网络原值，用于精确对比与 GOID 引用提取。"""

    vtype: int
    val: Any


def decode_value(r: Reader, dict_list: list[str], issues: list[str], ctx: str) -> WireValue:
    vt = r.u8()
    if vt == VT_NIL:
        return WireValue(vt, None)
    if vt == VT_FALSE:
        return WireValue(vt, False)
    if vt == VT_TRUE:
        return WireValue(vt, True)
    if vt == VT_INT:
        return WireValue(vt, r.svarint())
    if vt == VT_UINT32:
        return WireValue(vt, r.uvarint())
    if vt == VT_F32:
        return WireValue(vt, r.f32())
    if vt == VT_F64:
        return WireValue(vt, r.f64())
    if vt == VT_STR:
        sid = r.uvarint()
        s = lookup_str(dict_list, sid, issues, ctx)
        return WireValue(vt, s)
    if vt == VT_VEC3:
        return WireValue(vt, (r.f32(), r.f32(), r.f32()))
    if vt == VT_QUAT:
        return WireValue(vt, (r.f32(), r.f32(), r.f32(), r.f32()))
    if vt == VT_VEC2:
        return WireValue(vt, (r.f32(), r.f32()))
    if vt == VT_ARRAY:
        cnt = r.uvarint()
        items = tuple(decode_value(r, dict_list, issues, ctx) for _ in range(cnt))
        return WireValue(vt, items)
    if vt == VT_INLINE_STR:
        return WireValue(vt, r.raw_str())
    if vt == VT_GOID:
        return WireValue(vt, r.uvarint())
    raise ValueError(f"未知 Value 类型标记 0x{vt:02X}（{ctx}）")


def lookup_str(dict_list: list[str], sid: int, issues: list[str], ctx: str) -> str:
    if sid == 0:
        return ""
    if 1 <= sid <= len(dict_list):
        return dict_list[sid - 1]
    issues.append(f"[{ctx}] 引用了尚未定义的字典 str_id={sid}（当前字典大小={len(dict_list)}）")
    return f"<undef_str_{sid}>"


def float_equal(a: float, b: float) -> bool:
    if math.isnan(a) and math.isnan(b):
        return True
    return a == b


def wire_value_equal(a: WireValue, b: WireValue) -> bool:
    if a.vtype != b.vtype:
        return False
    vt = a.vtype
    if vt in (VT_F32, VT_F64):
        return float_equal(a.val, b.val)
    if vt in (VT_VEC3, VT_QUAT, VT_VEC2):
        return len(a.val) == len(b.val) and all(float_equal(x, y) for x, y in zip(a.val, b.val))
    if vt == VT_ARRAY:
        return len(a.val) == len(b.val) and all(wire_value_equal(x, y) for x, y in zip(a.val, b.val))
    return a.val == b.val


def iter_goids(wv: WireValue):
    if wv.vtype == VT_GOID:
        yield wv.val
    elif wv.vtype == VT_ARRAY:
        for item in wv.val:
            yield from iter_goids(item)


def format_wire_value(wv: WireValue) -> str:
    if wv.vtype == VT_NIL:
        return "nil"
    if wv.vtype in (VT_FALSE, VT_TRUE):
        return "true" if wv.val else "false"
    if wv.vtype == VT_GOID:
        return f"GOID({wv.val})"
    if wv.vtype in (VT_F32, VT_F64):
        return f"{wv.val:.4f}"
    if wv.vtype in (VT_VEC3, VT_QUAT, VT_VEC2):
        return "(" + ", ".join(f"{x:.3f}" for x in wv.val) + ")"
    if wv.vtype == VT_ARRAY:
        inner = ", ".join(format_wire_value(x) for x in wv.val[:6])
        if len(wv.val) > 6:
            inner += f", ...({len(wv.val)})"
        return "[" + inner + "]"
    return repr(wv.val)


@dataclass
class AliveObj:
    go_id: int
    kind: int
    go_type: str
    owner_peer: str
    fields: dict[str, WireValue] = field(default_factory=dict)


def parse_header(r: Reader) -> dict[str, Any]:
    magic = r.read_bytes(4)
    if magic != MAGIC_HEADER:
        raise ValueError(f"文件魔数错误：期望 {MAGIC_HEADER!r}，实际 {magic!r}")
    version = r.u16()
    flags = r.u16()
    if version != FORMAT_VERSION:
        raise ValueError(f"不支持的文件版本：{version}（仅支持 v{FORMAT_VERSION}）")
    body_len = r.u32()
    body_bytes = r.read_bytes(body_len)
    hr = Reader(body_bytes)

    hdr: dict[str, Any] = {
        "version": version,
        "flags": flags,
        "header_bytes": 12 + body_len,
        "recorded_unix_time": hr.u32(),
        "base_game_time": hr.f64(),
        "sample_interval_ms": hr.u16(),
        "keyframe_interval_ms": hr.u32(),
        "mission_seed": hr.u32(),
        "provinggrounds_seed": hr.u32(),
        "planet_region": hr.u16(),
        "planet_reward": hr.u32(),
    }
    hflags = hr.u8()
    hdr["is_training"] = bool(hflags & 0x01)
    hdr["is_last_mission"] = bool(hflags & 0x02)
    hdr["is_server"] = bool(hflags & 0x04)
    hdr["hotjoined_game"] = bool(hflags & 0x08)
    hdr["is_hb_ghost"] = bool(hflags & 0x10)
    hdr["planet_name"] = hr.raw_str()
    hdr["game_id"] = hr.raw_str()
    hdr["local_peer_id"] = hr.raw_str()
    hdr["host_peer_id"] = hr.raw_str()
    hdr["build_game_rev"] = hr.raw_str()
    hdr["build_game_hash"] = hr.raw_str()
    hdr["build_engine_hash"] = hr.raw_str()
    hdr["platform"] = hr.raw_str()

    pcount = hr.u8()
    players = []
    for _ in range(pcount):
        slot = hr.u8()
        pflags = hr.u8()
        xp = hr.u32()
        name = hr.raw_str()
        peer_id = hr.raw_str()
        plat = hr.raw_str()
        players.append(
            {
                "slot_index": slot,
                "using_random_loadout": bool(pflags & 0x01),
                "owned": bool(pflags & 0x02),
                "xp": xp,
                "name": name,
                "peer_id": peer_id,
                "platform": plat,
            }
        )
    hdr["initial_players"] = players
    ext: dict[str, str] = {}
    if hr.remaining() > 0:
        ext_n = hr.u8()
        for _ in range(ext_n):
            if hr.remaining() <= 0:
                break
            ek = hr.raw_str()
            ev = hr.raw_str()
            ext[ek] = ev
    hdr["ext"] = ext
    if hr.remaining() != 0:
        hdr["extra_header_bytes"] = hr.remaining()
    return hdr


def parse_footer_payload(payload: bytes) -> dict[str, Any]:
    fr = Reader(payload)
    foot: dict[str, Any] = {
        "total_frames": fr.u32(),
        "duration_ms": fr.u32(),
        "body_bytes": fr.u64(),
        "counts": {
            REC_DICT_ADD: fr.u32(),
            REC_FRAME: fr.u32(),
            REC_GO_CREATE: fr.u32(),
            REC_GO_UPDATE: fr.u32(),
            REC_GO_DESTROY: fr.u32(),
            REC_GO_MIGRATE: fr.u32(),
            REC_RPC: fr.u32(),
            REC_KEYFRAME: fr.u32(),
            REC_PLAYER_META: fr.u32(),
        },
        "perf_measured_frames": fr.u32(),
        "perf_total_ms": fr.f64(),
        "perf_avg_ms": fr.f32(),
        "perf_max_ms": fr.f32(),
        "perf_flushes": fr.u32(),
        "end_reason": fr.raw_str(),
    }
    rcount = fr.u8()
    roster = []
    for _ in range(rcount):
        slot = fr.u8()
        pflags = fr.u8()
        xp = fr.u32()
        owner_peer = fr.raw_str()
        name = fr.raw_str()
        plat = fr.raw_str()
        roster.append(
            {
                "slot_index": slot,
                "using_random_loadout": bool(pflags & 0x01),
                "owned": bool(pflags & 0x02),
                "xp": xp,
                "owner_peer": owner_peer,
                "name": name,
                "platform": plat,
            }
        )
    foot["roster"] = roster

    kf_count = fr.u32()
    kf_index = []
    for _ in range(kf_count):
        kf_index.append(
            {
                "kf_index": fr.u32(),
                "t_ms": fr.u32(),
                "frame": fr.u32(),
                "file_offset": fr.u64(),
            }
        )
    foot["kf_index"] = kf_index

    dict_count = fr.u32()
    foot["dict"] = [fr.raw_str() for _ in range(dict_count)]
    foot["trailing_bytes"] = fr.remaining()
    return foot


def inspect_file(path: Path) -> int:
    data = path.read_bytes()
    file_size = len(data)
    issues: list[str] = []

    if file_size < 12:
        print(f"错误：文件过小（{file_size} 字节），不是合法的 .nrec 文件。")
        return 1

    # 检查定长 16 字节 NEND 尾标记
    has_trailer = False
    trailer_footer_offset: int | None = None
    stream_end = file_size
    if file_size >= 16 and data[-4:] == MAGIC_TRAILER:
        f_off, t_ver, t_res = struct.unpack("<QHH", data[-16:-4])
        has_trailer = True
        trailer_footer_offset = f_off
        stream_end = file_size - 16
        if t_ver != FORMAT_VERSION:
            issues.append(f"[Trailer] 尾标记版本 {t_ver} != {FORMAT_VERSION}")
        if t_res != 0:
            issues.append(f"[Trailer] 保留字段 {t_res} != 0")

    r = Reader(data, 0, stream_end)
    hdr = parse_header(r)

    dict_list: list[str] = []
    rec_counts: Counter[int] = Counter()
    rpc_total: Counter[str] = Counter()
    rpc_tx: Counter[str] = Counter()
    rpc_rx: Counter[str] = Counter()
    obj_type_counts: Counter[str] = Counter()
    obj_type_kinds: dict[str, set[int]] = {}

    alive_objs: dict[int, AliveObj] = {}
    ever_created: set[int] = set()
    destroyed_goids: set[int] = set()
    reused_goids = 0
    goid_refs_checked = 0

    cur_t_ms = 0
    cur_frame = -1
    first_t_ms: int | None = None
    last_t_ms = 0
    max_frame = 0

    kf_records: list[dict[str, Any]] = []
    kf_fields_compared = 0
    player_metas: list[dict[str, Any]] = []
    footer: dict[str, Any] | None = None
    footer_actual_offset: int | None = None
    truncated = False

    def check_goid_ref(gid: int, ctx: str):
        nonlocal goid_refs_checked
        if gid == INVALID_GAME_OBJECT_ID:
            return
        goid_refs_checked += 1
        if gid not in alive_objs:
            if gid in destroyed_goids:
                issues.append(f"[{ctx}] 引用了已销毁的 go_id={gid}")
            else:
                issues.append(f"[{ctx}] 引用了从未创建的 go_id={gid}")

    rec_seq = 0
    while r.remaining() > 0:
        rec_off = r.pos
        try:
            rec_type = r.u8()
            payload_len = r.uvarint()
            payload = r.read_bytes(payload_len)
        except EOFError as e:
            truncated = True
            issues.append(f"[偏移 {rec_off}] 文件末尾记录截断：{e}")
            break

        rec_seq += 1
        ctx_base = f"rec#{rec_seq}@t={cur_t_ms}ms/f={cur_frame}"
        pr = Reader(payload)

        if rec_type == REC_FOOTER:
            footer_actual_offset = rec_off
            footer = parse_footer_payload(payload)
            if footer["trailing_bytes"] != 0:
                issues.append(f"[Footer] 存在未解析尾部字节：{footer['trailing_bytes']}")
            if r.remaining() != 0:
                issues.append(f"[Footer] Footer 之后正文区仍剩 {r.remaining()} 字节")
            break

        rec_counts[rec_type] += 1

        if rec_type == REC_DICT_ADD:
            sid = pr.uvarint()
            text = pr.raw_str()
            expected_sid = len(dict_list) + 1
            if sid != expected_sid:
                issues.append(f"[{ctx_base} DICT_ADD] str_id={sid} 不连续（期望 {expected_sid}）")
            while len(dict_list) < sid:
                dict_list.append("")
            dict_list[sid - 1] = text

        elif rec_type == REC_FRAME:
            t_ms = pr.uvarint()
            frame = pr.uvarint()
            _dt_ms = pr.uvarint()
            if first_t_ms is None:
                first_t_ms = t_ms
            if t_ms < cur_t_ms:
                issues.append(f"[{ctx_base} FRAME] 时间戳倒退：{t_ms}ms < {cur_t_ms}ms")
            if frame < cur_frame:
                issues.append(f"[{ctx_base} FRAME] 帧号倒退：{frame} < {cur_frame}")
            cur_t_ms = t_ms
            cur_frame = frame
            last_t_ms = max(last_t_ms, t_ms)
            max_frame = max(max_frame, frame)

        elif rec_type == REC_GO_CREATE:
            go_id = pr.uvarint()
            kind = pr.u8()
            go_type = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_CREATE.type")
            owner_peer = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_CREATE.owner")
            fcnt = pr.uvarint()
            fields: dict[str, WireValue] = {}
            for _ in range(fcnt):
                fname = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_CREATE.field")
                fval = decode_value(pr, dict_list, issues, f"{ctx_base} GO_CREATE({go_id}).{fname}")
                fields[fname] = fval

            if go_id in alive_objs:
                issues.append(
                    f"[{ctx_base} GO_CREATE] go_id={go_id}（{go_type}）重复创建：此前已存活且未销毁"
                )
            elif go_id in ever_created:
                reused_goids += 1

            alive_objs[go_id] = AliveObj(go_id, kind, go_type, owner_peer, fields)
            ever_created.add(go_id)
            destroyed_goids.discard(go_id)
            obj_type_counts[go_type] += 1
            obj_type_kinds.setdefault(go_type, set()).add(kind)

            for fname, fval in fields.items():
                for ref_gid in iter_goids(fval):
                    check_goid_ref(ref_gid, f"{ctx_base} GO_CREATE({go_id}:{go_type}).{fname}")

        elif rec_type == REC_GO_UPDATE:
            go_id = pr.uvarint()
            _source = pr.u8()
            fcnt = pr.uvarint()
            obj = alive_objs.get(go_id)
            if obj is None:
                if go_id in destroyed_goids:
                    issues.append(f"[{ctx_base} GO_UPDATE] 更新了已销毁的 go_id={go_id}")
                else:
                    issues.append(f"[{ctx_base} GO_UPDATE] 更新了未创建的 go_id={go_id}")
            for _ in range(fcnt):
                fname = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_UPDATE.field")
                fval = decode_value(pr, dict_list, issues, f"{ctx_base} GO_UPDATE({go_id}).{fname}")
                if obj is not None:
                    obj.fields[fname] = fval
                for ref_gid in iter_goids(fval):
                    check_goid_ref(ref_gid, f"{ctx_base} GO_UPDATE({go_id}).{fname}")

        elif rec_type == REC_GO_DESTROY:
            go_id = pr.uvarint()
            _destroyer = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_DESTROY.peer")
            if go_id not in alive_objs:
                if go_id in destroyed_goids:
                    issues.append(f"[{ctx_base} GO_DESTROY] 重复销毁 go_id={go_id}")
                else:
                    issues.append(f"[{ctx_base} GO_DESTROY] 销毁了从未创建的 go_id={go_id}")
            else:
                del alive_objs[go_id]
                destroyed_goids.add(go_id)

        elif rec_type == REC_GO_MIGRATE:
            go_id = pr.uvarint()
            new_owner = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_MIGRATE.new")
            _old_owner = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} GO_MIGRATE.old")
            obj = alive_objs.get(go_id)
            if obj is None:
                issues.append(f"[{ctx_base} GO_MIGRATE] 迁移了非存活的 go_id={go_id}")
            else:
                obj.owner_peer = new_owner

        elif rec_type == REC_RPC:
            direction = pr.u8()
            _tmode = pr.u8()
            _sender = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} RPC.sender")
            rpc_name = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} RPC.name")
            tcnt = pr.uvarint()
            for _ in range(tcnt):
                lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} RPC.target")
            acnt = pr.uvarint()
            args = []
            for ai in range(acnt):
                av = decode_value(pr, dict_list, issues, f"{ctx_base} RPC({rpc_name})[{ai + 1}]")
                args.append(av)
                for ref_gid in iter_goids(av):
                    check_goid_ref(ref_gid, f"{ctx_base} RPC({rpc_name}) arg#{ai + 1}")

            rpc_total[rpc_name] += 1
            if direction == 0:
                rpc_tx[rpc_name] += 1
            else:
                rpc_rx[rpc_name] += 1

        elif rec_type == REC_KEYFRAME:
            kf_magic = pr.read_bytes(4)
            if kf_magic != MAGIC_KEYFRAME:
                issues.append(f"[{ctx_base} KEYFRAME] 魔数错误：{kf_magic!r}")
            kf_idx = pr.uvarint()
            kf_t_ms = pr.uvarint()
            kf_frame = pr.uvarint()
            expected_kf_idx = len(kf_records)
            if kf_idx != expected_kf_idx:
                issues.append(f"[{ctx_base} KEYFRAME] kf_index={kf_idx} 不连续（期望 {expected_kf_idx}）")

            obj_cnt = pr.uvarint()
            kf_objs: dict[int, AliveObj] = {}
            for _ in range(obj_cnt):
                gid = pr.uvarint()
                kind = pr.u8()
                gtype = lookup_str(dict_list, pr.uvarint(), issues, f"KF#{kf_idx}.type")
                owner = lookup_str(dict_list, pr.uvarint(), issues, f"KF#{kf_idx}.owner")
                fcnt = pr.uvarint()
                kfields: dict[str, WireValue] = {}
                for _ in range(fcnt):
                    fname = lookup_str(dict_list, pr.uvarint(), issues, f"KF#{kf_idx}.field")
                    fval = decode_value(pr, dict_list, issues, f"KF#{kf_idx}({gid}).{fname}")
                    kfields[fname] = fval
                kf_objs[gid] = AliveObj(gid, kind, gtype, owner, kfields)

            # 校验关键帧对象集合与逐个字段值 == 从头累积的状态
            acc_ids = set(alive_objs.keys())
            kf_ids = set(kf_objs.keys())
            missing_in_kf = sorted(acc_ids - kf_ids)
            extra_in_kf = sorted(kf_ids - acc_ids)
            if missing_in_kf:
                issues.append(f"[KF#{kf_idx}@t={kf_t_ms}ms] 关键帧缺少累积存活对象：{missing_in_kf[:10]}")
            if extra_in_kf:
                issues.append(f"[KF#{kf_idx}@t={kf_t_ms}ms] 关键帧多出非存活对象：{extra_in_kf[:10]}")

            for gid in sorted(acc_ids & kf_ids):
                ao = alive_objs[gid]
                ko = kf_objs[gid]
                if ao.kind != ko.kind or ao.go_type != ko.go_type or ao.owner_peer != ko.owner_peer:
                    issues.append(
                        f"[KF#{kf_idx}] go_id={gid} 元信息不一致："
                        f"累积=({ao.kind},{ao.go_type},{ao.owner_peer}) vs "
                        f"关键帧=({ko.kind},{ko.go_type},{ko.owner_peer})"
                    )
                af_keys = set(ao.fields.keys())
                kf_keys = set(ko.fields.keys())
                if af_keys != kf_keys:
                    diff_a = sorted(af_keys - kf_keys)
                    diff_k = sorted(kf_keys - af_keys)
                    issues.append(
                        f"[KF#{kf_idx}] go_id={gid}({ao.go_type}) 字段集不一致："
                        f"关键帧缺={diff_a[:5]} 多={diff_k[:5]}"
                    )
                for fname in sorted(af_keys & kf_keys):
                    kf_fields_compared += 1
                    if not wire_value_equal(ao.fields[fname], ko.fields[fname]):
                        issues.append(
                            f"[KF#{kf_idx}] go_id={gid}({ao.go_type}).{fname} 值不一致："
                            f"累积={format_wire_value(ao.fields[fname])} vs "
                            f"关键帧={format_wire_value(ko.fields[fname])}"
                        )

            # 解析关键帧部分二（中途加入补发状态）并校验其引用的 go_id 存活
            n_del_lvl = pr.uvarint()
            del_lvls = [pr.uvarint() for _ in range(n_del_lvl)]
            n_hidden = pr.uvarint()
            hidden_objs = [pr.uvarint() for _ in range(n_hidden)]
            n_strat = pr.uvarint()
            for _ in range(n_strat):
                sgid = pr.uvarint()
                _slot = pr.u8()
                _sid = pr.uvarint()
                _upg = pr.u8()
                _cd = pr.f32()
                if sgid not in kf_objs:
                    issues.append(f"[KF#{kf_idx}] stratagem_info 引用了不在关键帧中的 go_id={sgid}")
            n_gren = pr.uvarint()
            for _ in range(n_gren):
                ggid = pr.uvarint()
                lookup_str(dict_list, pr.uvarint(), issues, f"KF#{kf_idx}.grenade")
                if ggid not in kf_objs:
                    issues.append(f"[KF#{kf_idx}] grenade_info 引用了不在关键帧中的 go_id={ggid}")
            n_mstate = pr.uvarint()
            for _ in range(n_mstate):
                mgid = pr.uvarint()
                _ms = pr.u8()
                if mgid not in kf_objs:
                    issues.append(f"[KF#{kf_idx}] mission_state 引用了不在关键帧中的 go_id={mgid}")
            n_anim = pr.uvarint()
            for _ in range(n_anim):
                agid = pr.uvarint()
                _av = decode_value(pr, dict_list, issues, f"KF#{kf_idx}.anim({agid})")
                if agid not in kf_objs:
                    issues.append(f"[KF#{kf_idx}] anim_state 引用了不在关键帧中的 go_id={agid}")
            n_ext = pr.uvarint()
            for _ in range(n_ext):
                egid = pr.uvarint()
                _t1 = pr.f32()
                _t2 = pr.f32()
                if egid not in kf_objs:
                    issues.append(f"[KF#{kf_idx}] extract_countdown 引用了不在关键帧中的 go_id={egid}")
            n_fort = pr.uvarint()
            for _ in range(n_fort):
                fgid = pr.uvarint()
                _wave = pr.uvarint()
                _cap = pr.uvarint()
                _allw = pr.u8()
                _auto = pr.f32()
                if fgid not in kf_objs:
                    issues.append(f"[KF#{kf_idx}] fortify_state 引用了不在关键帧中的 go_id={fgid}")
            n_patrol = pr.uvarint()
            for _ in range(n_patrol):
                _px = pr.f32()
                _py = pr.f32()
                _pamt = pr.uvarint()
            eflags = pr.u8()
            if eflags & 0x01:
                _pg_t = pr.f32()
            if eflags & 0x02:
                _rx, _ry, _rz = pr.f32(), pr.f32(), pr.f32()
            if eflags & 0x04:
                _cx, _cy, _cz = pr.f32(), pr.f32(), pr.f32()

            kf_records.append(
                {
                    "kf_index": kf_idx,
                    "t_ms": kf_t_ms,
                    "frame": kf_frame,
                    "file_offset": rec_off,
                    "obj_count": obj_cnt,
                    "midjoin_summary": {
                        "del_lvl": len(del_lvls),
                        "hidden": len(hidden_objs),
                        "strat": n_strat,
                        "gren": n_gren,
                        "mstate": n_mstate,
                        "anim": n_anim,
                        "extract": n_ext,
                        "fortify": n_fort,
                        "patrol": n_patrol,
                    },
                }
            )

        elif rec_type == REC_PLAYER_META:
            go_id = pr.uvarint()
            slot = pr.u8()
            pflags = pr.u8()
            xp = pr.u32()
            owner_peer = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} PLAYER_META.peer")
            name = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} PLAYER_META.name")
            plat = lookup_str(dict_list, pr.uvarint(), issues, f"{ctx_base} PLAYER_META.plat")
            check_goid_ref(go_id, f"{ctx_base} PLAYER_META")
            player_metas.append(
                {
                    "go_id": go_id,
                    "slot_index": slot,
                    "using_random_loadout": bool(pflags & 0x01),
                    "owned": bool(pflags & 0x02),
                    "xp": xp,
                    "owner_peer": owner_peer,
                    "name": name,
                    "platform": plat,
                }
            )

        elif rec_type == REC_HB_STATE:
            _ver = pr.u8()
            _flags = pr.u8()
            _tod = pr.raw_str()
            _weather = pr.raw_str()
            pcnt = pr.u8()
            for _ in range(pcnt):
                _pslot = pr.u8()
                _ppeer = pr.raw_str()
                _pperk = pr.raw_str()
                _pflags = pr.u8()
                _va = pr.u16()
                _vb = pr.u16()
            hcnt = pr.u8()
            for _ in range(hcnt):
                _htxt = pr.raw_str()
                _ha = pr.u8()
                _hr = pr.u8()
                _hg = pr.u8()
                _hb = pr.u8()
            if pr.remaining() >= 3:
                _vip_slot = pr.u8()
                _jugg_slot = pr.u8()
                scnt = pr.u8()
                for _ in range(scnt):
                    _sslot = pr.u8()
                    _ssc100 = pr.u16()
                if pr.remaining() >= 1:
                    vcnt = pr.u8()
                    for _ in range(vcnt):
                        _vgid = pr.u16()
                        _vsc100 = pr.u16()

        else:
            issues.append(f"[{ctx_base}] 未知记录类型 0x{rec_type:02X}（长度 {payload_len}）")

        if pr.remaining() != 0 and rec_type in REC_NAMES:
            issues.append(
                f"[{ctx_base} {REC_NAMES[rec_type]}] 负载未完全消耗，剩余 {pr.remaining()} 字节"
            )

    # 校验 Footer 与 Trailer 一致性
    if has_trailer:
        if footer is None:
            issues.append("[Trailer] 存在 NEND 尾标记但正文中未找到 REC_FOOTER")
        elif trailer_footer_offset != footer_actual_offset:
            issues.append(
                f"[Trailer] footer_offset={trailer_footer_offset} != 实际 Footer 偏移 {footer_actual_offset}"
            )
    if footer is not None:
        if footer["body_bytes"] != footer_actual_offset:
            issues.append(f"[Footer] body_bytes={footer['body_bytes']} != 实际 {footer_actual_offset}")
        for rt, fc in footer["counts"].items():
            if fc != rec_counts.get(rt, 0):
                issues.append(
                    f"[Footer] {REC_NAMES[rt]} 计数不一致：Footer={fc} vs 实际={rec_counts.get(rt, 0)}"
                )
        if len(footer["kf_index"]) != len(kf_records):
            issues.append(
                f"[Footer] 关键帧索引数量不一致：Footer={len(footer['kf_index'])} vs 实际={len(kf_records)}"
            )
        else:
            for fk, ak in zip(footer["kf_index"], kf_records):
                if (
                    fk["kf_index"] != ak["kf_index"]
                    or fk["t_ms"] != ak["t_ms"]
                    or fk["frame"] != ak["frame"]
                    or fk["file_offset"] != ak["file_offset"]
                ):
                    issues.append(
                        f"[Footer] 关键帧索引 #{fk['kf_index']} 不匹配：Footer={fk} vs 实际="
                        f"{{kf_index={ak['kf_index']}, t_ms={ak['t_ms']}, frame={ak['frame']}, file_offset={ak['file_offset']}}}"
                    )
        if footer["dict"] != dict_list:
            issues.append(
                f"[Footer] 全量字典与正文 REC_DICT_ADD 不一致（Footer={len(footer['dict'])} 条 vs 正文={len(dict_list)} 条）"
            )

    # 输出可读报告
    duration_ms = footer["duration_ms"] if footer is not None else last_t_ms
    duration_sec = duration_ms / 1000.0
    bytes_per_min = (file_size / (duration_sec / 60.0)) if duration_sec > 0 else 0.0
    rec_dt = datetime.datetime.fromtimestamp(hdr["recorded_unix_time"]).strftime("%Y-%m-%d %H:%M:%S")

    print("=" * 68)
    print(f"HD1 录像检查报告：{path}")
    print("=" * 68)
    print(f"文件大小    : {file_size:,} 字节（{file_size / 1024:.2f} KB）")
    print(f"文件完整性  : {'正常收尾（含 Footer + NEND 索引）' if (footer and has_trailer) else ('已截断残档（无 Footer）' if truncated else '缺少 NEND/Footer')}")
    print(f"对局时长    : {duration_sec:.2f} 秒（{duration_ms:,} ms）")
    if duration_sec > 0:
        print(f"码率        : {bytes_per_min:,.0f} 字节/分钟（{bytes_per_min / 1024:.1f} KB/分钟，{bytes_per_min / 1048576:.2f} MB/分钟）")
    else:
        print("码率        : N/A（时长为 0）")

    print("\n--- 1. 文件头与对局信息 ---")
    print(f"格式版本    : v{hdr['version']}  |  录制时间: {rec_dt} (unix={hdr['recorded_unix_time']})")
    print(f"采样配置    : 字段采样={hdr['sample_interval_ms']}ms  |  关键帧间隔={hdr['keyframe_interval_ms']}ms")
    print(
        f"任务种子    : mission_seed={hdr['mission_seed']}  |  provinggrounds_seed={hdr['provinggrounds_seed']}"
    )
    print(
        f"星球信息    : planet={hdr['planet_name']!r}  region={hdr['planet_region']}  reward={hdr['planet_reward']}"
    )
    print(
        f"对局标志    : is_server={hdr['is_server']}  is_training={hdr['is_training']}  "
        f"is_last_mission={hdr['is_last_mission']}  hotjoin={hdr['hotjoined_game']}"
    )
    print(f"会话标识    : game_id={hdr['game_id']!r}")
    print(f"节点信息    : local_peer={hdr['local_peer_id']!r}  host_peer={hdr['host_peer_id']!r}")
    print(
        f"游戏版本    : rev={hdr['build_game_rev']!r}  game_hash={hdr['build_game_hash']!r}  "
        f"engine_hash={hdr['build_engine_hash']!r}  platform={hdr['platform']!r}"
    )

    roster_to_show = footer["roster"] if (footer and footer["roster"]) else hdr["initial_players"]
    roster_src = "文件尾完整花名册" if (footer and footer["roster"]) else "文件头初始玩家"
    print(f"玩家列表（{roster_src}，共 {len(roster_to_show)} 人）：")
    for p in roster_to_show:
        peer = p.get("owner_peer", p.get("peer_id", ""))
        print(
            f"  槽位 {p['slot_index']}: {p['name']!r} | xp={p['xp']} | "
            f"random_loadout={p['using_random_loadout']} | owned={p['owned']} | "
            f"platform={p['platform']!r} | peer={peer!r}"
        )

    print("\n--- 2. 各类记录条数 ---")
    total_recs = sum(rec_counts.values())
    print(f"正文记录总数: {total_recs:,} 条（字符串字典 {len(dict_list):,} 项）")
    for rt in (
        REC_DICT_ADD,
        REC_FRAME,
        REC_GO_CREATE,
        REC_GO_UPDATE,
        REC_GO_DESTROY,
        REC_GO_MIGRATE,
        REC_RPC,
        REC_KEYFRAME,
        REC_PLAYER_META,
    ):
        print(f"  {REC_NAMES[rt]:18s}: {rec_counts.get(rt, 0):,}")

    print("\n--- 3. RPC 统计（按次数排前 30） ---")
    if not rpc_total:
        print("  （无 RPC 记录）")
    else:
        for rank, (name, cnt) in enumerate(rpc_total.most_common(30), 1):
            print(f"  {rank:2d}. {name:42s} 总={cnt:6d}  发={rpc_tx.get(name, 0):6d}  收={rpc_rx.get(name, 0):6d}")

    print("\n--- 4. 游戏对象类型统计（按创建数量排） ---")
    if not obj_type_counts:
        print("  （无对象创建记录）")
    else:
        for rank, (gtype, cnt) in enumerate(obj_type_counts.most_common(), 1):
            kinds_s = "/".join(GOKIND_NAMES.get(k, str(k)) for k in sorted(obj_type_kinds.get(gtype, set())))
            print(f"  {rank:2d}. {gtype:48s} 数量={cnt:5d}  分类={kinds_s}")
    print(f"  （结束时仍存活对象={len(alive_objs)}，累计销毁={rec_counts.get(REC_GO_DESTROY, 0)}，销毁后复用 go_id 次数={reused_goids}）")

    print("\n--- 5. 关键帧检查 ---")
    print(f"关键帧数量  : {len(kf_records)} 个（逐字段比对总数={kf_fields_compared:,}）")
    if len(kf_records) >= 2:
        intervals = [
            (kf_records[i]["t_ms"] - kf_records[i - 1]["t_ms"]) / 1000.0
            for i in range(1, len(kf_records))
        ]
        print(
            f"关键帧间隔  : 最小={min(intervals):.2f}s  平均={sum(intervals) / len(intervals):.2f}s  最大={max(intervals):.2f}s"
        )
    elif len(kf_records) == 1:
        print("关键帧间隔  : 仅 1 个关键帧（无间隔）")
    for kf in kf_records:
        ms = kf["midjoin_summary"]
        print(
            f"  KF#{kf['kf_index']:2d} @ t={kf['t_ms'] / 1000.0:7.2f}s (frame={kf['frame']:5d}, off={kf['file_offset']:,}) "
            f"存活对象={kf['obj_count']} | 中途状态: 毁关={ms['del_lvl']} 隐藏={ms['hidden']} "
            f"战备={ms['strat']} 手雷={ms['gren']} 任务={ms['mstate']} 动画={ms['anim']} "
            f"撤离={ms['extract']} 据点={ms['fortify']} 巡逻={ms['patrol']}"
        )

    print("\n--- 6. 完整性校验结果 ---")
    print(f"已校验 GOID 引用数: {goid_refs_checked:,}")
    if not issues:
        print("校验结果    : PASS（未发现任何完整性问题）")
    else:
        print(f"校验结果    : FAIL（共发现 {len(issues)} 个问题，下面列出前 {min(len(issues), MAX_REPORTED_ISSUES)} 条）")
        for idx, msg in enumerate(issues[:MAX_REPORTED_ISSUES], 1):
            print(f"  {idx:2d}. {msg}")

    print("\n--- 7. 录制端性能统计（来自 Footer） ---")
    if footer is None:
        print("  （无 Footer，无法读取录制耗时统计）")
    else:
        print(f"结束原因    : {footer['end_reason']}")
        print(f"录制总帧数  : {footer['total_frames']:,} 帧（计时帧数={footer['perf_measured_frames']:,}）")
        print(f"总耗时      : {footer['perf_total_ms']:.3f} ms")
        print(f"每帧平均耗时: {footer['perf_avg_ms']:.4f} ms（目标 < 0.5000 ms）")
        print(f"单帧最大耗时: {footer['perf_max_ms']:.4f} ms")
        print(f"磁盘刷新次数: {footer['perf_flushes']:,} 次")

    print("=" * 68)
    return 0 if not issues else 2


def main() -> int:
    if len(sys.argv) != 2:
        print(f"用法: python {sys.argv[0]} <文件.nrec>", file=sys.stderr)
        return 1
    p = Path(sys.argv[1])
    if not p.is_file():
        print(f"错误：找不到文件 {p}", file=sys.stderr)
        return 1
    return inspect_file(p)


if __name__ == "__main__":
    sys.exit(main())
