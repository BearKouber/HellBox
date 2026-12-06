#!/usr/bin/env python3
"""
离线检查脚本：
1. 只读扫描真实录像目录与真实战绩数据（results.json + hellbox-results-feed.txt），
   打印每局战绩的匹配结果与未匹配原因（绝不向 AppData / LocalAppData 写入任何文件）。
2. 在临时目录里造假文件，验证：
   - 录制开关默认建立、改名切换、双文件以 off 为准
   - 100 个上限旧录像清理、修改时间 1 分钟内不删、非 .nrec 不删
   - 坏文件跳过不报错、大文件只读头尾不读正文、按文件名 + 修改时间缓存生效
   - 匹配窗口（3 分钟内取最近、超窗不配、种子不等不配、房主/客机区分）
   - netplay.txt 原子写入（不残留 .tmp）
   - lang_en.json JSON 合法且新增词条完整
"""

from __future__ import annotations

import json
import os
import struct
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HELLBOX_DIR = ROOT / "hellbox"
if str(HELLBOX_DIR) not in sys.path:
    sys.path.insert(0, str(HELLBOX_DIR))

import netrec_index  # noqa: E402

# 与 hellbox/pages/results.py 保持一致（纯只读解析，避免触发 ingest 写盘或导入 Qt）
RESULTS_FILE = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "HellBox" / "results.json"
RESULTS_FEED = Path(os.getenv("APPDATA") or Path.home()) / "Arrowhead" / "Helldivers" / "hellbox-results-feed.txt"
REAL_NETREC_DIR = Path(os.getenv("APPDATA") or Path.home()) / "Arrowhead" / "Helldivers" / "hellbox" / "netrec"

FIELDS = (
    "epoch", "seed", "race", "difficulty", "mode", "won", "extracted", "stars", "seconds",
    "done", "total", "kills", "deaths", "samples", "teamkills", "players",
)
PFIELDS = ("kills", "deaths", "teamkills", "shots", "hits", "samples", "extracted", "me")
RACES = ("虫族", "生化人", "光能者")
MODES = ("普通任务", "原版选图", "自定义选图", "自定义任务")


def parse_feed_line(line: str):
    parts = line.strip().split("|")
    if len(parts) < 1 + len(FIELDS):
        return None, None
    try:
        values = [int(p) for p in parts[1:1 + len(FIELDS)]]
    except ValueError:
        return None, None
    if not 0 <= values[4] < len(MODES):
        return None, None
    row = dict(zip(FIELDS, values))
    players = []
    for cell in parts[1 + len(FIELDS):]:
        if cell.startswith("#M"):
            row["mods"] = [m for m in cell[2:].split(";") if m]
            continue
        bits = cell.split("\t")
        if len(bits) != 1 + len(PFIELDS):
            continue
        try:
            nums = [int(b) for b in bits[1:]]
        except ValueError:
            continue
        players.append({"name": bits[0].strip() or "?", **dict(zip(PFIELDS, nums))})
    row["list"] = players
    return parts[0], row


def load_real_results_readonly(results_file: Path = RESULTS_FILE, feed_file: Path = RESULTS_FEED) -> dict[str, dict]:
    """纯只读合并 results.json 与 hellbox-results-feed.txt，绝不写磁盘。"""
    current: dict[str, dict] = {}
    if results_file.is_file():
        try:
            saved = json.loads(results_file.read_text(encoding="utf-8"))
            if isinstance(saved, dict):
                current.update(saved)
        except (OSError, ValueError):
            pass
    if feed_file.is_file():
        try:
            text = feed_file.read_text(encoding="utf-8")
        except OSError:
            text = ""
        for line in text.splitlines():
            ident, row = parse_feed_line(line)
            if ident and (ident not in current or len(row["list"]) >= len(current[ident].get("list") or [])):
                current[ident] = row
    for row in current.values():
        row.setdefault("list", [])
    return current


# ---------------------------------------------------------------- 构造假 .nrec 文件

def _uvarint(v: int) -> bytes:
    out = bytearray()
    while v >= 0x80:
        out.append((v & 0x7F) | 0x80)
        v >>= 7
    out.append(v)
    return bytes(out)


def _raw_str(s: str) -> bytes:
    b = s.encode("utf-8")
    return _uvarint(len(b)) + b


def make_fake_nrec(
    path: Path,
    *,
    mission_seed: int,
    recorded_unix_time: int,
    duration_ms: int | None = 60_000,
    is_server: bool = True,
    is_training: bool = False,
    planet_name: str = "planet_test",
    players: tuple[str, ...] = ("Helldiver",),
    footer_roster: list[tuple[int, str, str]] | None = None,
    body_padding: int = 0,
    with_footer: bool = True,
) -> Path:
    hflags = (0x01 if is_training else 0) | (0x04 if is_server else 0)
    body = bytearray()
    body += struct.pack(
        "<IdHIIIHIB",
        recorded_unix_time,
        12.5,
        30,
        10000,
        mission_seed,
        0,
        1,
        100,
        hflags,
    )
    for s in (planet_name, "gid-1", "peer-local", "peer-host", "32148", "hash1", "hash2", "win32"):
        body += _raw_str(s)
    body += struct.pack("<B", len(players))
    for i, pname in enumerate(players, 1):
        body += struct.pack("<BBI", i, 0x02, 1000)
        body += _raw_str(pname)
        body += _raw_str(f"peer-{i}")
        body += _raw_str("win32")

    data = bytearray()
    data += b"NREC" + struct.pack("<HHI", 1, 0, len(body)) + body
    if body_padding > 0:
        data += b"\x00" * body_padding

    if with_footer and duration_ms is not None:
        footer_offset = len(data)
        # 构造最小合法 REC_FOOTER（含总帧数 + 时长 + 可选 roster）
        fpayload = bytearray()
        fpayload += struct.pack("<IIQ", 1800, duration_ms, footer_offset)
        fpayload += struct.pack("<9I", 0, 0, 0, 0, 0, 0, 0, 0, 0)
        fpayload += struct.pack("<IdffI", 1800, 1.0, 0.01, 0.1, 1)
        fpayload += _raw_str("on_exit")
        roster = footer_roster or []
        fpayload += struct.pack("<B", len(roster))  # roster_count
        for slot, peer, pname in roster:
            fpayload += struct.pack("<BBI", slot, 0x00, 1000)
            fpayload += _raw_str(peer)
            fpayload += _raw_str(pname)
            fpayload += _raw_str("win32")
        fpayload += struct.pack("<I", 0)  # kf_count
        fpayload += struct.pack("<I", 0)  # dict_count
        data += bytes([0xFF]) + _uvarint(len(fpayload)) + fpayload
        data += struct.pack("<QHH", footer_offset, 1, 0) + b"NEND"

    path.write_bytes(bytes(data))
    return path


# ---------------------------------------------------------------- 真实数据检查

def check_real_data() -> None:
    print("=" * 72)
    print("一、真实录像目录与战绩匹配检查（严格只读）")
    print("=" * 72)
    print(f"录像目录  : {REAL_NETREC_DIR}")
    print(f"results.json: {RESULTS_FILE} ({'存在' if RESULTS_FILE.is_file() else '不存在'})")
    print(f"feed 文件 : {RESULTS_FEED} ({'存在' if RESULTS_FEED.is_file() else '不存在'})")
    print(f"当前录制开关状态（只读）: {'开' if netrec_index.is_recording_enabled() else '关'}")

    idx = netrec_index.NetrecIndex(REAL_NETREC_DIR)
    recs = idx.scan()
    first_parses = idx.parse_count
    recs_again = idx.scan()
    # 真实目录里游戏可能正在后台录制新局（mtime/size 增长或刚生成新文件）；对未变化的旧文件要求缓存完全命中
    map1 = {r.filename: r for r in recs}
    map2 = {r.filename: r for r in recs_again}
    changed_live = []
    for fn, r2 in map2.items():
        r1 = map1.get(fn)
        if r1 is None or r1.mtime_ns != r2.mtime_ns or r1.size != r2.size:
            changed_live.append((fn, None if r1 is None else r1.size, r2.size))
    if changed_live or set(map1.keys()) != set(map2.keys()):
        print(f"[注意] 检测到游戏正在实时写入或新建录像，跳过真实目录二次完全相等断言：{changed_live}")
        # 未变化文件的内容必须完全一致，且新增解析数仅等于变化文件数
        unchanged_keys = [fn for fn in map1 if fn in map2 and fn not in {c[0] for c in changed_live}]
        for fn in unchanged_keys:
            assert map1[fn] == map2[fn], f"未变化文件 {fn} 二次扫描结果不一致"
        recs = recs_again
    else:
        assert recs_again == recs, "二次扫描结果不一致"
        assert idx.parse_count == first_parses, f"缓存未命中：首次解析 {first_parses}，二次变为 {idx.parse_count}"

    print(f"\n录像目录解析结果：有效录像 {len(recs)} 个（首次解析文件数={first_parses}，二次新增解析={idx.parse_count - first_parses}）")
    for r in recs:
        st_str = datetime.fromtimestamp(r.recorded_unix_time).strftime("%Y-%m-%d %H:%M:%S")
        ed_str = datetime.fromtimestamp(r.end_time).strftime("%Y-%m-%d %H:%M:%S")
        role = "房主" if r.is_server else "客机"
        dur_src = f"{r.duration_sec:.2f}s(Footer)" if r.has_footer else f"{r.duration_sec:.2f}s(mtime估算)"
        print(
            f"  - {r.filename} | seed={r.mission_seed} | {role} | 开始={st_str} | 时长={dur_src} | "
            f"结束={ed_str} | 大小={r.size}B | 玩家={list(r.players)}"
        )

    rows = load_real_results_readonly()
    ordered = sorted(rows.items(), key=lambda kv: kv[1]["epoch"], reverse=True)
    print(f"\n真实战绩总数：{len(ordered)} 局（按时间从新到旧逐局匹配）：")

    matched_host = 0
    matched_client = 0
    unmatched = 0
    for i, (_ident, row) in enumerate(ordered, 1):
        rec, reason = netrec_index.match_recording_detail(row, recs)
        stamp = datetime.fromtimestamp(row["epoch"]).strftime("%Y-%m-%d %H:%M:%S")
        race = RACES[row["race"]] if 0 <= row["race"] < len(RACES) else f"阵营{row['race']}"
        secs = row["seconds"]
        dur = f"{secs // 60}:{secs % 60:02d}"
        tag = "[匹配-房主可回放]" if (rec and rec.is_server) else ("[匹配-客机可回放]" if rec else "[未匹配]")
        if rec is None:
            unmatched += 1
        elif rec.is_server:
            matched_host += 1
        else:
            matched_client += 1
        print(
            f"  {i:3d}. {stamp} | {race:3s} N{row['difficulty']:2d} | seed={row['seed']:10d} | "
            f"用时={dur:>5s} | epoch={row['epoch']} | {tag} {reason}"
        )

    print(
        f"\n匹配统计：共 {len(ordered)} 局战绩 -> 可回放 {matched_host + matched_client} 局"
        f"（房主录 {matched_host} 局，客机录 {matched_client} 局），未匹配 {unmatched} 局。"
    )


# ---------------------------------------------------------------- 临时目录单元测试

def check_synthetic_tests() -> None:
    print("\n" + "=" * 72)
    print("二、临时目录离线功能单元测试")
    print("=" * 72)

    with tempfile.TemporaryDirectory(prefix="hellbox_netrec_test_") as tmp_str:
        tmp = Path(tmp_str)

        # ---- 1. 开关改名与默认开启、双文件以 off 为准
        hb_dir = tmp / "hellbox_flags"
        hb_dir.mkdir()
        assert not netrec_index.is_recording_enabled(hb_dir), "空目录应为关"
        created = netrec_index.ensure_default_recording(hb_dir)
        assert created is True, "首次启动应创建 netrec-on.txt"
        assert (hb_dir / "netrec-on.txt").is_file()
        assert not (hb_dir / "netrec-off.txt").exists()
        assert netrec_index.is_recording_enabled(hb_dir) is True

        # 再次启动不重复建
        assert netrec_index.ensure_default_recording(hb_dir) is False

        # 关掉 -> 改名成 netrec-off.txt
        assert netrec_index.set_recording_enabled(False, hb_dir) is False
        assert not (hb_dir / "netrec-on.txt").exists()
        assert (hb_dir / "netrec-off.txt").is_file()
        # 已有 off 时再次启动不改成 on
        assert netrec_index.ensure_default_recording(hb_dir) is False
        assert netrec_index.is_recording_enabled(hb_dir) is False

        # 打开 -> 改名回 netrec-on.txt
        assert netrec_index.set_recording_enabled(True, hb_dir) is True
        assert (hb_dir / "netrec-on.txt").is_file()
        assert not (hb_dir / "netrec-off.txt").exists()

        # 双文件并存 -> 以 off 为准
        (hb_dir / "netrec-off.txt").write_text("on\n", encoding="ascii")
        assert (hb_dir / "netrec-on.txt").is_file() and (hb_dir / "netrec-off.txt").is_file()
        assert netrec_index.is_recording_enabled(hb_dir) is False, "双文件并存时必须以 off 为准"

        # 双文件时切开 -> 清理 off 只留 on
        assert netrec_index.set_recording_enabled(True, hb_dir) is True
        assert (hb_dir / "netrec-on.txt").is_file() and not (hb_dir / "netrec-off.txt").exists()

        # 双文件时切关 -> 清理 on 只留 off
        (hb_dir / "netrec-off.txt").write_text("on\n", encoding="ascii")
        assert netrec_index.set_recording_enabled(False, hb_dir) is False
        assert not (hb_dir / "netrec-on.txt").exists() and (hb_dir / "netrec-off.txt").is_file()
        print("[PASS] 测试 1：默认建 netrec-on.txt、开关改名、双文件并存以 off 为准")

        # ---- 2. 100 个上限清理 + 1 分钟内不删 + 非 .nrec 保留
        prune_dir = tmp / "prune_100"
        prune_dir.mkdir()
        now = 1_800_000_000.0
        # 造 105 个老录像（10 分钟前 ~ 27 分钟前）+ 1 个非 .nrec 文件
        for i in range(105):
            fp = prune_dir / f"old_{i:03d}.nrec"
            fp.write_bytes(b"NREC")
            mt = now - 600 - (104 - i) * 10  # i=0 最旧，i=104 最新
            os.utime(fp, (mt, mt))
        keep_txt = prune_dir / "readme.txt"
        keep_txt.write_text("do not delete", encoding="utf-8")

        deleted = netrec_index.prune_old_recordings(prune_dir, keep=100, protect_recent_sec=60, now=now)
        deleted_names = sorted(p.name for p in deleted)
        assert deleted_names == [f"old_{i:03d}.nrec" for i in range(5)], f"删除列表不符: {deleted_names}"
        rem_nrec = sorted(p.name for p in prune_dir.glob("*.nrec"))
        assert len(rem_nrec) == 100 and rem_nrec[0] == "old_005.nrec" and rem_nrec[-1] == "old_104.nrec"
        assert keep_txt.is_file(), "非 .nrec 文件不应被删除"

        # 全部都在 1 分钟内（105 个最近 30 秒内修改的文件）：一个都不能删
        recent_dir = tmp / "prune_recent"
        recent_dir.mkdir()
        for i in range(105):
            fp = recent_dir / f"writing_{i:03d}.nrec"
            fp.write_bytes(b"NREC")
            mt = now - 59 + i * 0.5  # 全部在 1 分钟内
            os.utime(fp, (mt, mt))
        deleted_recent = netrec_index.prune_old_recordings(recent_dir, keep=100, protect_recent_sec=60, now=now)
        assert deleted_recent == [], f"1 分钟内正在写的文件不应被删: {deleted_recent}"
        assert len(list(recent_dir.glob("*.nrec"))) == 105
        print("[PASS] 测试 2：100 个上限清理删除最旧 5 个、1 分钟内文件全部受保护、非 .nrec 保留")

        # ---- 3. 坏文件跳过 + 大文件只读头尾 + 按文件名和修改时间缓存
        scan_dir = tmp / "scan_mix"
        scan_dir.mkdir()
        # 4 个坏文件
        (scan_dir / "bad_empty.nrec").write_bytes(b"")
        (scan_dir / "bad_magic.nrec").write_bytes(b"XXXX" + b"\x00" * 64)
        (scan_dir / "bad_ver.nrec").write_bytes(b"NREC" + struct.pack("<HHI", 99, 0, 64) + b"\x00" * 64)
        (scan_dir / "bad_trunc.nrec").write_bytes(b"NREC" + struct.pack("<HHI", 1, 0, 500_000) + b"\x00" * 20)

        # 3 个合法文件：2MB 大文件房主录、客机录、无 Footer 残档
        big_host = make_fake_nrec(
            scan_dir / "host_big.nrec",
            mission_seed=222222,
            recorded_unix_time=1_795_800_000,
            duration_ms=120_000,
            is_server=True,
            players=("HostPlayer", "Ally"),
            body_padding=2 * 1024 * 1024,  # 2MB 伪正文
            with_footer=True,
        )
        client_rec = make_fake_nrec(
            scan_dir / "client_join.nrec",
            mission_seed=333333,
            recorded_unix_time=1_795_801_000,
            duration_ms=90_000,
            is_server=False,
            players=("OtherHost", "Me"),
            with_footer=True,
        )
        crash_rec = make_fake_nrec(
            scan_dir / "crash_nofooter.nrec",
            mission_seed=444444,
            recorded_unix_time=1_795_802_000,
            duration_ms=None,
            is_server=True,
            with_footer=False,
        )
        os.utime(crash_rec, (1_795_802_050, 1_795_802_050))  # 50 秒后崩溃

        idx = netrec_index.NetrecIndex(scan_dir)
        metas = idx.scan()
        names = sorted(m.filename for m in metas)
        assert names == ["client_join.nrec", "crash_nofooter.nrec", "host_big.nrec"], f"解析列表不符: {names}"
        assert idx.parse_count == 7, f"首次应尝试解析 7 个 .nrec（含 4 坏 3 好），实际 {idx.parse_count}"

        # 二次扫描应完全命中缓存（包含坏文件也不重读！）
        metas2 = idx.scan()
        assert metas2 == metas
        assert idx.parse_count == 7, f"二次扫描应命中缓存，但 parse_count 变为 {idx.parse_count}"

        # 改一个文件的 mtime 后，应只重读那 1 个文件
        st_old = client_rec.stat()
        os.utime(client_rec, (st_old.st_atime, st_old.st_mtime + 5))
        idx.scan()
        assert idx.parse_count == 8, f"单文件 mtime 变化应仅重读 1 个文件，实际 parse_count={idx.parse_count}"

        by_name = {m.filename: m for m in metas}
        assert by_name["host_big.nrec"].is_server is True
        assert by_name["host_big.nrec"].duration_ms == 120_000
        assert by_name["host_big.nrec"].players == ("HostPlayer", "Ally")
        assert by_name["client_join.nrec"].is_server is False
        assert by_name["crash_nofooter.nrec"].has_footer is False
        assert abs(by_name["crash_nofooter.nrec"].duration_sec - 50.0) < 0.01
        print("[PASS] 测试 3：坏文件静默跳过、2MB 大文件轻量解析、无 Footer 残档兼容、mtime 缓存命中与单文件失效")

        # ---- 4. 匹配窗口与多候选取最近
        match_dir = tmp / "match_cases"
        match_dir.mkdir()
        make_fake_nrec(match_dir / "far_ok.nrec", mission_seed=777, recorded_unix_time=1000, duration_ms=100_000, is_server=True)
        # end_time = 1100
        make_fake_nrec(match_dir / "near_ok.nrec", mission_seed=777, recorded_unix_time=1120, duration_ms=100_000, is_server=True)
        # end_time = 1220
        make_fake_nrec(match_dir / "other_seed.nrec", mission_seed=888, recorded_unix_time=1130, duration_ms=100_000, is_server=True)
        # end_time = 1230

        m_idx = netrec_index.NetrecIndex(match_dir)
        m_recs = m_idx.scan()

        # epoch=1230, seed=777 -> 两者都在 180s 内（差 130s vs 差 10s），应选 near_ok.nrec
        got = netrec_index.match_recording({"seed": 777, "epoch": 1230}, m_recs)
        assert got is not None and got.filename == "near_ok.nrec", f"应选最近的 near_ok.nrec，实际 {got}"

        # epoch=1401, seed=777 -> 距 near_ok(1220) 差 181s，超 3 分钟应不匹配
        got_out = netrec_index.match_recording({"seed": 777, "epoch": 1401}, m_recs)
        assert got_out is None, f"超过 180 秒不应匹配，实际 {got_out}"

        # epoch=1400, seed=777 -> 正好差 180s 边界内应匹配
        got_edge = netrec_index.match_recording({"seed": 777, "epoch": 1400}, m_recs)
        assert got_edge is not None and got_edge.filename == "near_ok.nrec"

        # 种子不存在 -> 不匹配
        assert netrec_index.match_recording({"seed": 999, "epoch": 1230}, m_recs) is None

        # 客机录像匹配标签应为"客机录"（不再提示暂不能回放），且可直接写触发文件
        make_fake_nrec(match_dir / "client_ok.nrec", mission_seed=666, recorded_unix_time=1150, duration_ms=90_000, is_server=False)
        m_recs2 = netrec_index.NetrecIndex(match_dir).scan()
        c_rec, c_reason = netrec_index.match_recording_detail({"seed": 666, "epoch": 1245}, m_recs2)
        assert c_rec is not None and c_rec.filename == "client_ok.nrec" and not c_rec.is_server
        assert "客机录" in c_reason and "暂不能回放" not in c_reason, f"客机标签不符: {c_reason}"
        print("[PASS] 测试 4：3 分钟窗口匹配、多候选取最接近、边界 180s / 181s、种子过滤与客机录可匹配准确")

        # ---- 5. netplay.txt 原子写入（房主录 & 客机录）
        trig_dir = tmp / "trigger_test"
        trig_path = netrec_index.write_netplay_trigger(big_host, hellbox_dir=trig_dir)
        assert trig_path == trig_dir / "netplay.txt"
        assert trig_path.read_text(encoding="utf-8").strip() == os.path.abspath(str(big_host))
        assert not (trig_dir / "netplay.txt.tmp").exists(), "不应残留 .tmp 文件"
        trig_client = netrec_index.write_netplay_trigger(client_rec, hellbox_dir=trig_dir)
        assert trig_client.read_text(encoding="utf-8").strip() == os.path.abspath(str(client_rec))
        assert not (trig_dir / "netplay.txt.tmp").exists(), "不应残留 .tmp 文件"
        print("[PASS] 测试 5：netplay.txt 原子写入（房主/客机录像）内容正确且无 .tmp 残留")

        # ---- 6. lang_en.json 检查
        lang_path = HELLBOX_DIR / "lang_en.json"
        en_map = json.loads(lang_path.read_text(encoding="utf-8"))
        required_keys = [
            "录下每局（可回放）",
            "开着时进任务会自动录下这局，之后可以在战绩里点「回放」。最多保留最近 100 个录像。",
            "已开启每局录制：下次进任务自动录。",
            "已关闭每局录制。",
            "回放",
            "这局没有录像",
            "这局没有录像（录制没开）",
            "客机录",
            "游戏启动后到飞船会自动开始回放",
            "回到飞船后会自动开始回放",
            "找不到这局的录像文件",
            "这局需要 {0} 人位置，需先开启「8 人房间」",
            "这局需要 {0} 人位置，请先打开「核心」",
            "这局需要 {0} 人位置，8 人核心尚未生效",
            "这局需要 {0} 人位置，游戏脚本状态异常",
        ]
        missing = [k for k in required_keys if not en_map.get(k)]
        assert not missing, f"lang_en.json 缺少词条: {missing}"
        print(f"[PASS] 测试 6：lang_en.json 解析正常（共 {len(en_map)} 条），新增 {len(required_keys)} 条英文翻译齐全")

        # ---- 7. 5～8 人局 Footer 花名册解析 + 开播前容量拦截检查
        mp8_dir = tmp / "mp8_cases"
        mp8_dir.mkdir()
        # 7a) 开局 1 人、中途加入成 6 人（验证 O(1) 读 Footer roster 不会漏判）
        mid6 = make_fake_nrec(
            mp8_dir / "mid_join_6p.nrec",
            mission_seed=555006,
            recorded_unix_time=1_795_810_000,
            duration_ms=180_000,
            is_server=True,
            players=("Host1",),
            footer_roster=[
                (1, "p1", "Host1"),
                (2, "p2", "Diver2"),
                (3, "p3", "Diver3"),
                (4, "p4", "Diver4"),
                (5, "p5", "Diver5"),
                (6, "p6", "Diver6"),
            ],
            body_padding=64 * 1024,
            with_footer=True,
        )
        # 7b) 4 人局中途换人：Footer 有 5 条但最大槽位仍是 4（不得误拦）
        rejoin4 = make_fake_nrec(
            mp8_dir / "rejoin_4p_5entries.nrec",
            mission_seed=555004,
            recorded_unix_time=1_795_811_000,
            duration_ms=120_000,
            is_server=True,
            players=("Host1",),
            footer_roster=[
                (1, "p1", "Host1"),
                (2, "p2a", "Old2"),
                (2, "p2b", "New2"),
                (3, "p3", "Diver3"),
                (4, "p4", "Diver4"),
            ],
            with_footer=True,
        )
        # 7c) 客机热加入 4 人局：Footer 残留旧 1 号槽重复条目（清洗后 3 人 3 槽）
        hotjoin3 = make_fake_nrec(
            mp8_dir / "hotjoin_3p.nrec",
            mission_seed=555003,
            recorded_unix_time=1_795_812_000,
            duration_ms=90_000,
            is_server=False,
            players=("Me",),
            footer_roster=[
                (1, "p-me", "Me"),
                (1, "p-host", "Host"),
                (2, "p-ally", "Ally"),
                (3, "p-me", "Me"),
            ],
            with_footer=True,
        )
        # 7d) 6 人崩溃无 Footer 残档（header 只有 1 人，靠 row["players"]=6 兜底拦截）
        crash6 = make_fake_nrec(
            mp8_dir / "crash_6p.nrec",
            mission_seed=555009,
            recorded_unix_time=1_795_813_000,
            duration_ms=None,
            is_server=True,
            players=("Host1",),
            with_footer=False,
        )

        m6 = netrec_index.read_nrec_meta(mid6)
        m4r = netrec_index.read_nrec_meta(rejoin4)
        m3h = netrec_index.read_nrec_meta(hotjoin3)
        mc6 = netrec_index.read_nrec_meta(crash6)
        assert m6 is not None and m6.max_slot == 6 and m6.required_slots == 6 and len(m6.roster_players) == 6
        assert m4r is not None and m4r.max_slot == 4 and m4r.required_slots == 4
        assert m3h is not None and m3h.max_slot == 3 and m3h.required_slots == 3 and m3h.roster_players == ("Host", "Ally", "Me")
        assert mc6 is not None and mc6.has_footer is False and mc6.required_slots == 1

        # 容量拦截判定矩阵
        ok1, msg1, hint1 = netrec_index.check_replay_capacity(m6, None, eight_on=False, script_status="on")
        assert not ok1 and "6" in msg1 and "13 人房间" in msg1 and "开启多人模式" in msg1 and "关闭游戏" not in msg1 and "6" in hint1
        assert netrec_index.can_hot_enable_eight(m6, None, eight_on=False, script_status="on")
        assert not netrec_index.can_hot_enable_eight(m6, None, eight_on=False, script_status="off")
        assert not netrec_index.can_hot_enable_eight(m6, None, eight_on=False, script_status="on", out_stale=True)
        ok2, msg2, _ = netrec_index.check_replay_capacity(m6, None, eight_on=True, script_status="off")
        assert not ok2 and "核心" in msg2
        ok2b, msg2b, _ = netrec_index.check_replay_capacity(m6, None, eight_on=False, script_status="off")
        assert not ok2b and "核心" in msg2b
        ok3, msg3, _ = netrec_index.check_replay_capacity(m6, None, eight_on=True, script_status="old")
        assert not ok3 and "核心" in msg3
        ok4, msg4, _ = netrec_index.check_replay_capacity(m6, None, eight_on=True, script_status="on", out_stale=True)
        assert not ok4 and "核心" in msg4
        ok5, msg5, _ = netrec_index.check_replay_capacity(m6, None, eight_on=True, script_status="on", out_stale=False)
        assert ok5 and msg5 == ""
        # 4 人换人局（5 条花名册但最大槽位 4）在 4 人模式下必须放行
        ok6, _, _ = netrec_index.check_replay_capacity(m4r, {"players": 4}, eight_on=False, script_status="on")
        assert ok6
        # 无 Footer 残档结合战绩 6 人必须拦下
        ok7, msg7, _ = netrec_index.check_replay_capacity(mc6, {"players": 6}, eight_on=False, script_status="on")
        assert not ok7 and "6" in msg7
        print("[PASS] 测试 7：5～8 人局 Footer 花名册 O(1) 解析、4 人换槽不误拦、热加入清洗与开播前拦截矩阵全部通过")

    print("\n全部离线单元测试通过！")


def main() -> int:
    check_real_data()
    check_synthetic_tests()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
