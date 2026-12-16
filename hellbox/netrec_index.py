"""
战绩回放录像索引与管理（.nrec v1）。

职责：
1. 录制开关管理：默认在 HellBox 启动时若 netrec-on.txt 与 netrec-off.txt 都不存在，
   创建 netrec-on.txt；关掉时改名成 netrec-off.txt，打开时再改回；两个都在时以 off 为准。
2. 轻量扫描录像目录：只读文件头与末尾 16 字节 NEND + Footer 前缀（拿 duration_ms），
   绝不读取正文；按文件名 + 修改时间 + 大小缓存，读不了的损坏文件跳过不报错。
3. 战绩行匹配：mission_seed == row["seed"]，且 录像开始时间 + 录像时长 落在 row["epoch"]
   前后 3 分钟以内；多个符合取时间最接近的。
4. 触发回放：把 .nrec 完整路径原子写入 netplay.txt（先 .tmp 再 os.replace），
   用 mod/gameproc.py 判断游戏是否运行，没开则通过 steam://rungameid/394510 启动。
5. 旧录像清理：录像目录按修改时间最多保留最近 100 个 .nrec，修改时间在 1 分钟以内的不删。
"""

from __future__ import annotations

import os
import shutil
import struct
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

MAGIC_HEADER = b"NREC"
MAGIC_TRAILER = b"NEND"
FORMAT_VERSION = 1
REC_FOOTER = 0xFF

STEAM_APP_ID = "394510"
GAME_EXE = "helldivers.exe"

VANILLA_MAX_PLAYERS = 4  # 【源码】lua__states__state_game.lua:402
MP8_MAX_PLAYERS = 13     # 【源码】mod/eight_players.py（已拓展至 13 人）
FOOTER_FIXED_BYTES = 76  # 【源码】mod/src/netplay.lua:857-875 (4+4+8 + 9*4 + 4+8+4+4+4)
MAX_FOOTER_ROSTER_BYTES = 16384  # 【暂定】只读 Footer 开头到 roster 末尾的上限，不读后续 kf_index/dict

MATCH_WINDOW_SEC = 180.0      # 前后 3 分钟
DEFAULT_KEEP = 100            # 最多保留最近 100 个 .nrec
PROTECT_RECENT_SEC = 60.0     # 修改时间在 1 分钟以内的正在写，不删
MAX_HEADER_BODY_BYTES = 1024 * 1024  # 防止坏文件宣称超大 header 占内存
MAX_FALLBACK_DURATION_SEC = 4 * 3600.0


def default_hellbox_dir() -> Path:
    import places  # 这里在找到 mod 文件夹之后才调（app.py 顶上就导入本模块，所以不放在文件开头）
    return Path(places.HB_DIR)


NETREC_DIR_FILE = "netrec-dir.txt"   # 2026-11-28 用户选的录像文件夹（系统 ANSI 编码，游戏里 Lua 的 io.open 用的就是它）


def builtin_netrec_dir(hellbox_dir: Path | str | None = None) -> Path:
    """原来的默认位置：%APPDATA%\\Arrowhead\\Helldivers\\hellbox\\netrec。"""
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    return base / "netrec"


def custom_netrec_dir(hellbox_dir: Path | str | None = None) -> Path | None:
    """用户在「录制」页选的文件夹；没选（或文件是空的）返回 None。"""
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    try:
        data = (base / NETREC_DIR_FILE).read_bytes()
    except OSError:
        return None
    try:
        text = data.decode("mbcs")
    except (UnicodeDecodeError, LookupError):
        text = data.decode("utf-8", errors="replace")
    text = text.strip()
    return Path(text) if text else None


def default_netrec_dir(hellbox_dir: Path | str | None = None) -> Path:
    """录像固定存在 HellBox 数据目录下的 netrec 文件夹，不再支持自定义路径。"""
    return builtin_netrec_dir(hellbox_dir)


def migrate_custom_netrec_dir(
    hellbox_dir: Path | str | None = None,
    *,
    protect_recent_sec: float = PROTECT_RECENT_SEC,
) -> tuple[int, int, Path | None]:
    """迁移老玩家通过 netrec-dir.txt 设置的自定义录像目录到固定目录 builtin_netrec_dir()。

    搬不动的 .nrec（占用、同名冲突、1 分钟内正在写、IO 失败）留在原地并记日志，绝不删除玩家文件。
    返回 (moved, skipped, old_dir_or_None)。
    """
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    cfg_file = base / NETREC_DIR_FILE
    old_dir = custom_netrec_dir(base)
    if old_dir is None:
        return 0, 0, None

    builtin = builtin_netrec_dir(base)
    builtin.mkdir(parents=True, exist_ok=True)
    same = os.path.normcase(os.path.abspath(str(old_dir))) == os.path.normcase(os.path.abspath(str(builtin)))
    moved = skipped = 0

    def _log(level: str, msg: str) -> None:
        try:
            import logbook
            getattr(logbook, level, logbook.info)("NetrecMigrate", msg)
        except Exception:
            pass

    if not same and old_dir.is_dir():
        now = time.time()
        try:
            nrecs = sorted(old_dir.glob("*.nrec"))
        except OSError as e:
            _log("warn", f"cannot list old netrec dir {old_dir}: {e}")
            nrecs = []
        for p in nrecs:
            try:
                if not p.is_file():
                    continue
                if now - p.stat().st_mtime < protect_recent_sec:
                    skipped += 1
                    _log("warn", f"kept recent recording in place (still writing): {p}")
                    continue
                dst = builtin / p.name
                if dst.exists():
                    skipped += 1
                    _log("warn", f"kept recording in place (target already exists): {p}")
                    continue
                shutil.move(str(p), str(dst))
                moved += 1
            except OSError as e:
                skipped += 1
                _log("warn", f"failed to move recording, kept in place: {p} ({e})")
        _log("info", f"migrated recordings from {old_dir} -> {builtin}: moved={moved}, kept_in_place={skipped}")
    elif not same:
        _log("warn", f"old custom netrec dir not found, switching to builtin: {old_dir}")

    # 停用旧的 netrec-dir.txt（改名留底，避免游戏或旧工具再往旧目录写）
    if cfg_file.is_file():
        archived = base / "netrec-dir.migrated.txt"
        try:
            os.replace(cfg_file, archived)
        except OSError as e:
            _log("warn", f"could not archive {cfg_file}: {e}")
    return moved, skipped, old_dir


def set_netrec_dir(folder: Path | str | None, hellbox_dir: Path | str | None = None) -> Path:
    """录像路径已固定为 builtin_netrec_dir()，不再写入 netrec-dir.txt。"""
    _ = folder
    builtin = builtin_netrec_dir(hellbox_dir)
    builtin.mkdir(parents=True, exist_ok=True)
    return builtin


def move_recordings(src: Path | str, dst: Path | str, protect_recent_sec: float = PROTECT_RECENT_SEC) -> tuple[int, int]:
    """把 src 里的 .nrec 搬到 dst；正在写的（1 分钟内改过的）不搬。返回（搬了几个，没搬几个）。"""
    src, dst = Path(src), Path(dst)
    if not src.is_dir() or os.path.normcase(os.path.abspath(src)) == os.path.normcase(os.path.abspath(dst)):
        return 0, 0
    dst.mkdir(parents=True, exist_ok=True)
    moved = skipped = 0
    now = time.time()
    for p in sorted(src.glob("*.nrec")):
        try:
            if now - p.stat().st_mtime < protect_recent_sec or (dst / p.name).exists():
                skipped += 1
                continue
            shutil.move(str(p), str(dst / p.name))
            moved += 1
        except OSError:
            skipped += 1
    return moved, skipped


def _atomic_write_text(path: Path, text: str, encoding: str = "utf-8") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    import safe_write
    safe_write.write_bytes(path, text.encode(encoding))


# ---------------------------------------------------------------- 录制开关

def _flag_paths(hellbox_dir: Path | str | None = None) -> tuple[Path, Path]:
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    return base / "netrec-on.txt", base / "netrec-off.txt"


def is_recording_enabled(hellbox_dir: Path | str | None = None) -> bool:
    """检查每局录制开关是否开启；两个文件都在时以 netrec-off.txt 为准。"""
    on_file, off_file = _flag_paths(hellbox_dir)
    if off_file.is_file():
        return False
    return on_file.is_file()


def ensure_default_recording(hellbox_dir: Path | str | None = None) -> bool:
    """启动时调用：第一次（两个开关文件都没有）默认开启录制，并确保固定录像目录存在。
    2026-12-03 用户定：录像开关放回「关于」页，玩家关了就尊重，不再强制改回开启。

    返回是否新建或重新启用了 netrec-on.txt。
    """
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    on_file, off_file = _flag_paths(base)
    builtin_netrec_dir(base).mkdir(parents=True, exist_ok=True)
    changed = False
    if not on_file.is_file() and not off_file.is_file():
        _atomic_write_text(on_file, "on\n", encoding="ascii")
        changed = True
    return changed


def set_recording_enabled(enabled: bool, hellbox_dir: Path | str | None = None) -> bool:
    """切换录制开关：关掉把 netrec-on.txt 改名成 netrec-off.txt，打开再改回来。"""
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    on_file, off_file = _flag_paths(base)
    base.mkdir(parents=True, exist_ok=True)
    if enabled:
        default_netrec_dir(base).mkdir(parents=True, exist_ok=True)
        if off_file.is_file():
            # 若两个文件都在，os.replace 会原子覆盖 on_file 并移除 off_file
            os.replace(off_file, on_file)
        elif not on_file.is_file():
            _atomic_write_text(on_file, "on\n", encoding="ascii")
    else:
        if on_file.is_file():
            # 若两个文件都在，os.replace 会原子覆盖 off_file 并移除 on_file
            os.replace(on_file, off_file)
        elif not off_file.is_file():
            _atomic_write_text(off_file, "on\n", encoding="ascii")
    return is_recording_enabled(base)


# ---------------------------------------------------------------- 二进制头读取

class _BufReader:
    __slots__ = ("buf", "pos", "end")

    def __init__(self, buf: bytes):
        self.buf = buf
        self.pos = 0
        self.end = len(buf)

    def read_bytes(self, n: int) -> bytes:
        if n < 0 or self.pos + n > self.end:
            raise EOFError("unexpected EOF")
        out = self.buf[self.pos:self.pos + n]
        self.pos += n
        return out

    def u8(self) -> int:
        if self.pos + 1 > self.end:
            raise EOFError("unexpected EOF")
        v = self.buf[self.pos]
        self.pos += 1
        return v

    def u16(self) -> int:
        return struct.unpack("<H", self.read_bytes(2))[0]

    def u32(self) -> int:
        return struct.unpack("<I", self.read_bytes(4))[0]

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
                raise ValueError("uvarint overflow")

    def raw_str(self) -> str:
        n = self.uvarint()
        return self.read_bytes(n).decode("utf-8", errors="replace")


@dataclass(frozen=True)
class NrecMeta:
    path: Path
    filename: str
    mtime: float
    mtime_ns: int
    size: int
    version: int
    recorded_unix_time: int
    mission_seed: int
    provinggrounds_seed: int
    planet_name: str
    is_training: bool
    is_last_mission: bool
    is_server: bool
    hotjoined_game: bool
    players: tuple[str, ...]
    duration_ms: int | None
    has_footer: bool
    roster_players: tuple[str, ...] = ()
    max_slot: int = 1
    required_slots: int = 1
    local_peer_id: str = ""
    roster: tuple[tuple[int, str, str], ...] = ()  # (位置, peer_id, 名字)，有 Footer 用 Footer 的，没有用文件头的

    @property
    def duration_sec(self) -> float:
        if self.duration_ms is not None:
            return self.duration_ms / 1000.0
        # 无 Footer 残档（如游戏崩溃未收尾）时，若 mtime 合理则用 mtime 估算结束时刻
        est = self.mtime - self.recorded_unix_time
        if 0.0 <= est <= MAX_FALLBACK_DURATION_SEC:
            return est
        return 0.0

    @property
    def end_time(self) -> float:
        return self.recorded_unix_time + self.duration_sec


def _sanitize_roster_entries(entries: list[tuple[int, str, str]]) -> list[tuple[int, str, str]]:
    """与 mod/src/netplay.lua sanitize_roster 对齐：去掉热加入残留的旧 1 号槽位重复条目并按槽位排序。"""
    if len(entries) <= 1:
        return list(entries)
    max_slot_for_pn: dict[tuple[str, str], int] = {}
    for slot, peer, name in entries:
        if peer and name:
            pk = (peer, name)
            if pk not in max_slot_for_pn or slot > max_slot_for_pn[pk]:
                max_slot_for_pn[pk] = slot
    out: list[tuple[int, str, str]] = []
    seen: set[tuple[int, str, str]] = set()
    for slot, peer, name in entries:
        pk = (peer, name) if (peer and name) else None
        is_stale_slot1 = slot == 1 and pk is not None and max_slot_for_pn.get(pk, 1) > 1
        key = (slot, peer, name)
        if not is_stale_slot1 and key not in seen:
            seen.add(key)
            out.append(key)
    if not out:
        return list(entries)
    out.sort(key=lambda item: (item[0], item[2]))
    return out


def required_slots_for_match(rec: NrecMeta | None, row: dict | None = None) -> int:
    """估算播放该局录像至少需要多少个玩家槽位（看回放者占 0 槽位，见 design.md）。"""
    need = rec.required_slots if rec is not None else 1
    if row and (rec is None or not rec.has_footer):
        # 崩溃无 Footer 残档可能只有开局玩家，结合战绩人数兜底避免漏判 5~8 人局
        try:
            row_players = int(row.get("players") or 0)
        except (TypeError, ValueError):
            row_players = 0
        row_list_len = len(row.get("list") or ())
        need = max(need, row_players, row_list_len)
    return max(1, need)


def can_hot_enable_eight(
    rec: NrecMeta | None,
    row: dict | None = None,
    *,
    eight_on: bool,
    script_status: str | None,
    out_stale: bool = False,
) -> bool:
    """仅因多人模式开关未开而被拦、且多人核心已就绪，可通过热切换直接开启并播放。"""
    need = required_slots_for_match(rec, row)
    return (
        need > VANILLA_MAX_PLAYERS
        and not eight_on
        and script_status == "on"
        and not out_stale
    )


def check_replay_capacity(
    rec: NrecMeta | None,
    row: dict | None = None,
    *,
    eight_on: bool,
    script_status: str | None,
    out_stale: bool = False,
    game_running: bool = False,
) -> tuple[bool, str, str]:
    """开播前检查本机槽位上限能否放下这局录像。

    返回 (ok, dialog_msg, short_hint)：
    - ok=True 时允许播放，dialog_msg / short_hint 均为空；
    - ok=False 时拦截播放，dialog_msg 用于弹窗说明原因和做法，short_hint 用于按钮旁提示。
    """
    _ = game_running
    need = required_slots_for_match(rec, row)
    if need <= VANILLA_MAX_PLAYERS:
        return True, "", ""

    if script_status is None:
        return (
            False,
            tr("正在读取游戏状态，请稍等片刻再点回放。"),
            T("这局需要 {0} 人位置，多人核心尚未生效", need),
        )

    if script_status == "unknown":
        return (
            False,
            T(
                "这局录像有 {0} 个玩家位置，但当前游戏脚本无法识别，没法确认多人模式已装好，直接播会闪退。\n\n"
                "请先关闭游戏，到「关于」页恢复原版并重新打开「核心」，再点回放。",
                need,
            ),
            T("这局需要 {0} 人位置，游戏脚本状态异常", need),
        )

    if script_status == "off":
        if eight_on:
            msg = T(
                "这局录像有 {0} 个玩家位置，你虽然开了「13 人房间」开关，但「核心」还没开，游戏现在还是 4 人原版，直接播会闪退。\n\n"
                "请先关闭游戏，在「关于」页打开「核心」装好 13 人版，再重新开游戏点回放。",
                need,
            )
        else:
            msg = T(
                "这局录像有 {0} 个玩家位置，但「核心」还没开，游戏现在还是 4 人原版，直接播会闪退。\n\n"
                "请先关闭游戏，打开「核心」并开启「13 人房间」后再点回放。",
                need,
            )
        return (
            False,
            msg,
            T("这局需要 {0} 人位置，请先打开「核心」", need),
        )

    if script_status == "old" or out_stale:
        return (
            False,
            T(
                "这局录像有 {0} 个玩家位置，但 13 人版核心还没装进游戏里，直接播会闪退。\n\n"
                "请先关闭游戏，等 HellBox 自动把 13 人版核心装好，再重新打开游戏点回放。",
                need,
            ),
            T("这局需要 {0} 人位置，多人核心尚未生效", need),
        )

    if not eight_on:
        return (
            False,
            T(
                "当前未开启多人模式（「13 人房间」），这局录像有 {0} 个玩家位置，需要开启多人模式后才能观看多人回放。\n\n"
                "是否现在开启多人模式并观看回放？",
                need,
            ),
            T("这局需要 {0} 人位置，需先开启「13 人房间」", need),
        )

    return True, "", ""


def read_nrec_meta(
    path: Path | str,
    *,
    mtime: float | None = None,
    mtime_ns: int | None = None,
    size: int | None = None,
) -> NrecMeta | None:
    """只读 .nrec 文件头和末尾 16 字节 NEND + Footer 前缀/花名册（绝不读正文）。

    任何无法读取或格式错误的文件返回 None，不抛异常。
    """
    p = Path(path)
    try:
        with open(p, "rb") as f:
            if mtime is None or mtime_ns is None or size is None:
                st = os.fstat(f.fileno())
                if mtime is None:
                    mtime = st.st_mtime
                if mtime_ns is None:
                    mtime_ns = st.st_mtime_ns
                if size is None:
                    size = st.st_size
            if size < 12:
                return None

            lead = f.read(12)
            if len(lead) != 12:
                return None
            magic = lead[:4]
            if magic != MAGIC_HEADER:
                return None
            version, _flags, body_len = struct.unpack("<HHI", lead[4:12])
            if version != FORMAT_VERSION:
                return None
            if body_len < 36 or body_len > MAX_HEADER_BODY_BYTES:
                return None
            header_end = 12 + body_len
            if header_end > size:
                return None

            body = f.read(body_len)
            if len(body) != body_len:
                return None
            hr = _BufReader(body)
            recorded_unix_time = hr.u32()
            _base_game_time = hr.f64()
            _sample_interval_ms = hr.u16()
            _keyframe_interval_ms = hr.u32()
            mission_seed = hr.u32()
            provinggrounds_seed = hr.u32()
            _planet_region = hr.u16()
            _planet_reward = hr.u32()
            hflags = hr.u8()
            is_training = bool(hflags & 0x01)
            is_last_mission = bool(hflags & 0x02)
            is_server = bool(hflags & 0x04)
            hotjoined_game = bool(hflags & 0x08)

            planet_name = hr.raw_str()
            _game_id = hr.raw_str()
            local_peer_id = hr.raw_str()
            _host_peer_id = hr.raw_str()
            _build_game_rev = hr.raw_str()
            _build_game_hash = hr.raw_str()
            _build_engine_hash = hr.raw_str()
            _platform = hr.raw_str()

            pcount = hr.u8()
            players: list[str] = []
            header_roster: list[tuple[int, str, str]] = []
            for idx_p in range(1, pcount + 1):
                slot = hr.u8() or idx_p
                _pflags = hr.u8()
                _xp = hr.u32()
                pname = hr.raw_str()
                peer_id = hr.raw_str()
                _plat = hr.raw_str()
                players.append(pname)
                header_roster.append((slot, peer_id, pname))

            # O(1) 读末尾 16 字节 NEND 尾标记，再 seek 到 Footer 开头只读 duration_ms 与 roster（绝不读正文/kf_index/dict）
            duration_ms: int | None = None
            has_footer = False
            footer_roster: list[tuple[int, str, str]] = []
            if size >= header_end + 16:
                f.seek(size - 16)
                tail = f.read(16)
                if len(tail) == 16 and tail[12:16] == MAGIC_TRAILER:
                    footer_offset, t_ver, _t_res = struct.unpack("<QHH", tail[:12])
                    if t_ver == FORMAT_VERSION and header_end <= footer_offset <= size - 16 - 10:
                        f.seek(footer_offset)
                        fhead = f.read(16)
                        try:
                            fr = _BufReader(fhead)
                            rec_type = fr.u8()
                            if rec_type == REC_FOOTER:
                                payload_len = fr.uvarint()
                                payload_start = footer_offset + fr.pos
                                if payload_len >= 8 and payload_start + payload_len <= size - 16:
                                    want = min(payload_len, MAX_FOOTER_ROSTER_BYTES)
                                    chunk = fhead[fr.pos:]
                                    if len(chunk) < want:
                                        chunk += f.read(want - len(chunk))
                                    pr = _BufReader(chunk[:want])
                                    _total_frames = pr.u32()
                                    duration_ms = pr.u32()
                                    has_footer = True
                                    if len(chunk) >= FOOTER_FIXED_BYTES:
                                        try:
                                            pr.pos = FOOTER_FIXED_BYTES
                                            _end_reason = pr.raw_str()
                                            rcount = pr.u8()
                                            parsed_roster: list[tuple[int, str, str]] = []
                                            for r_idx in range(1, rcount + 1):
                                                r_slot = pr.u8() or r_idx
                                                _r_flags = pr.u8()
                                                _r_xp = pr.u32()
                                                r_peer = pr.raw_str()
                                                r_name = pr.raw_str()
                                                _r_plat = pr.raw_str()
                                                parsed_roster.append((r_slot, r_peer, r_name))
                                            footer_roster = parsed_roster
                                        except (EOFError, ValueError, struct.error):
                                            footer_roster = []
                        except (EOFError, ValueError, struct.error):
                            duration_ms = None
                            has_footer = False

            clean_header = _sanitize_roster_entries(header_roster)
            clean_roster = _sanitize_roster_entries(footer_roster) if footer_roster else clean_header
            valid_slots = [s for s, _peer, _name in clean_roster if 1 <= s <= MP8_MAX_PLAYERS]
            valid_slots.extend(s for s, _peer, _name in clean_header if 1 <= s <= MP8_MAX_PLAYERS)
            max_slot = max(valid_slots) if valid_slots else max(1, len(players))
            required_slots = max(1, max_slot)
            roster_players = tuple(name for _s, _peer, name in clean_roster)

            return NrecMeta(
                path=p,
                filename=p.name,
                mtime=mtime,
                mtime_ns=mtime_ns,
                size=size,
                version=version,
                recorded_unix_time=recorded_unix_time,
                mission_seed=mission_seed,
                provinggrounds_seed=provinggrounds_seed,
                planet_name=planet_name,
                is_training=is_training,
                is_last_mission=is_last_mission,
                is_server=is_server,
                hotjoined_game=hotjoined_game,
                players=tuple(players),
                duration_ms=duration_ms,
                has_footer=has_footer,
                roster_players=roster_players,
                max_slot=max_slot,
                required_slots=required_slots,
                local_peer_id=local_peer_id,
                roster=tuple(clean_roster),
            )
    except (OSError, EOFError, ValueError, struct.error):
        return None


# ---------------------------------------------------------------- 缓存扫描与匹配

class NetrecIndex:
    """按文件名 + 修改时间缓存的录像目录索引。"""

    def __init__(self, netrec_dir: Path | str | None = None):
        # 没指定就每次扫描时现查（用户在「录制」页换了文件夹，战绩马上跟着走）
        self._fixed_dir = Path(netrec_dir) if netrec_dir is not None else None
        self._lock = threading.Lock()
        self._cache: dict[str, tuple[int, int, NrecMeta | None]] = {}
        self.parse_count = 0

    def clear_cache(self) -> None:
        with self._lock:
            self._cache.clear()

    @property
    def netrec_dir(self) -> Path:
        return self._fixed_dir if self._fixed_dir is not None else default_netrec_dir()

    def scan(self) -> list[NrecMeta]:
        with self._lock:
            if not self.netrec_dir.is_dir():
                self._cache.clear()
                return []
            seen: set[str] = set()
            valid: list[NrecMeta] = []
            try:
                it = os.scandir(self.netrec_dir)
            except OSError:
                return []
            with it:
                for entry in it:
                    name = entry.name
                    if not name.lower().endswith(".nrec"):
                        continue
                    try:
                        if not entry.is_file():
                            continue
                        st = entry.stat()
                    except OSError:
                        continue
                    seen.add(name)
                    cached = self._cache.get(name)
                    if cached is not None and cached[0] == st.st_mtime_ns and cached[1] == st.st_size:
                        meta = cached[2]
                    else:
                        meta = read_nrec_meta(
                            entry.path,
                            mtime=st.st_mtime,
                            mtime_ns=st.st_mtime_ns,
                            size=st.st_size,
                        )
                        self.parse_count += 1
                        self._cache[name] = (st.st_mtime_ns, st.st_size, meta)
                    if meta is not None:
                        valid.append(meta)
            stale = [k for k in self._cache if k not in seen]
            for k in stale:
                del self._cache[k]
            valid.sort(key=lambda m: (m.mtime_ns, m.filename), reverse=True)
            return valid

    def match(
        self,
        row: dict,
        entries: list[NrecMeta] | None = None,
        window_sec: float = MATCH_WINDOW_SEC,
    ) -> NrecMeta | None:
        recs = self.scan() if entries is None else entries
        return match_recording(row, recs, window_sec=window_sec)


def match_recording_detail(
    row: dict,
    entries: Iterable[NrecMeta],
    window_sec: float = MATCH_WINDOW_SEC,
) -> tuple[NrecMeta | None, str]:
    """为一条战绩匹配最接近的录像，并返回可读诊断原因。"""
    seed = row.get("seed")
    epoch = row.get("epoch")
    if seed is None or epoch is None:
        return None, "战绩行缺少 seed 或 epoch"

    all_entries = list(entries)
    if not all_entries:
        return None, "录像目录里没有可用录像"

    same_seed = [e for e in all_entries if e.mission_seed == seed]
    if not same_seed:
        return None, f"没有种子 {seed} 的录像"

    scored = [(abs(e.end_time - epoch), e) for e in same_seed]
    within = [(delta, e) for delta, e in scored if delta <= window_sec]
    if not within:
        min_delta, nearest = min(scored, key=lambda x: x[0])
        return (
            None,
            f"有同种子录像 {nearest.filename}，但结束时间相差 {min_delta:.1f} 秒（超过 {int(window_sec)} 秒窗口）",
        )

    best_delta, best = min(
        within,
        key=lambda x: (
            x[0],
            0 if x[1].is_server else 1,
            0 if x[1].has_footer else 1,
            -x[1].mtime_ns,
            x[1].filename,
        ),
    )
    role = "房主录" if best.is_server else "客机录"
    return best, f"匹配到 {best.filename}（结束时间差 {best_delta:.1f} 秒，{role}）"


def match_recording(
    row: dict,
    entries: Iterable[NrecMeta],
    window_sec: float = MATCH_WINDOW_SEC,
) -> NrecMeta | None:
    rec, _reason = match_recording_detail(row, entries, window_sec=window_sec)
    return rec


# ---------------------------------------------------------------- 触发回放与进程检查

def write_netplay_trigger(nrec_path: Path | str, hellbox_dir: Path | str | None = None) -> Path:
    """把 .nrec 完整路径原子写入 netplay.txt（先写 .tmp 再 os.replace）。"""
    base = Path(hellbox_dir) if hellbox_dir is not None else default_hellbox_dir()
    target = base / "netplay.txt"
    full_path = os.path.abspath(str(nrec_path))
    # 游戏里 Lua 的 io.open 按系统 ANSI 编码认路径（中文用户名 / 中文文件夹用 UTF-8 会打不开）
    try:
        full_path.encode("mbcs", errors="strict")
        enc = "mbcs"
    except (UnicodeEncodeError, LookupError):
        enc = "utf-8"
    _atomic_write_text(target, full_path + "\n", encoding=enc)
    return target


def is_game_running() -> bool:
    """游戏开没开着（mod/gameproc.py）。"""
    import gameproc
    return bool(gameproc.find_pid(GAME_EXE))


def launch_game() -> None:
    """通过 Steam 协议启动 HELLDIVERS。"""
    os.startfile(f"steam://rungameid/{STEAM_APP_ID}")


# ---------------------------------------------------------------- 旧录像清理

def prune_old_recordings(
    netrec_dir: Path | str | None = None,
    *,
    keep: int = DEFAULT_KEEP,
    protect_recent_sec: float = PROTECT_RECENT_SEC,
    now: float | None = None,
) -> list[Path]:
    """最多保留最近 keep 个 .nrec（按修改时间），删除最旧的；keep < 0 表示无上限不清理；修改时间在 protect_recent_sec 秒内的不删。"""
    keep = int(keep)
    if keep < 0:
        return []
    folder = Path(netrec_dir) if netrec_dir is not None else default_netrec_dir()
    if not folder.is_dir():
        return []

    keep = max(0, keep)
    cur_now = time.time() if now is None else float(now)
    items: list[tuple[float, str, Path]] = []
    try:
        it = os.scandir(folder)
    except OSError:
        return []
    with it:
        for entry in it:
            if not entry.name.lower().endswith(".nrec"):
                continue
            if entry.name.lower().startswith("shared_"):
                continue  # 别人分享的回放不占 100 局名额，也不删
            try:
                if not entry.is_file():
                    continue
                st = entry.stat()
            except OSError:
                continue
            items.append((st.st_mtime, entry.name, Path(entry.path)))

    if len(items) <= keep:
        return []

    items.sort(key=lambda x: (x[0], x[1]), reverse=True)
    deleted: list[Path] = []
    for mtime, name, path in items[keep:]:
        if cur_now - mtime < protect_recent_sec:
            continue
        try:
            os.remove(path)
            deleted.append(path)
        except OSError:
            continue
    return deleted


def startup_init(hellbox_dir: Path | str | None = None) -> list[Path]:
    """HellBox 启动时一次性初始化：迁移旧自定义目录 + 默认开启录制 + 清理旧录像。"""
    migrate_custom_netrec_dir(hellbox_dir)
    ensure_default_recording(hellbox_dir)
    return prune_old_recordings(builtin_netrec_dir(hellbox_dir))
