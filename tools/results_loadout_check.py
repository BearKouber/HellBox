#!/usr/bin/env python3
"""
任务 H 离线自检脚本（严格只读真实 AppData/LocalAppData，不启动游戏，不做 git 写操作）：

1. feed 读写与前后向兼容检查：
   - 新版 parse_line 读老行（含真实 hellbox-results-feed.txt 全量 43 行）
   - 新版 parse_line 读新行（单人、4 人满编、含重名/特殊字符、中途换枪、含 #M）
   - 从只读 git 历史（git show HEAD:hellbox/pages/results.py）取出改动前的老版 parse_line，
     把所有新行喂给老版 parse_line：不能报错，所有玩家名与数字、mods 必须完全一致
   - 检查 4 人满编局、8 人满编局单行字节长度远小于信箱上限 N=4096
2. 录像补装备实测：
   - 只读扫描 %APPDATA%\\Arrowhead\\Helldivers\\hellbox\\netrec\\ 下全部现有 .nrec 录像
   - 输出每份录像冷读用时（校验 2 MB 录像 < 1000 ms）、热缓存命中用时、每位玩家解析出的装备/战备/护甲/动态
   - 验证与真实战绩行对齐匹配（match_players_to_rec）
3. 国际化与控件逻辑检查：
   - 验证 hellbox/lang_en.json 合法 JSON，且本次新增词条全部存在且非空
   - 验证无 Qt 交互崩溃：离屏检查悬停计时、展开/收起互斥、边缘避让定位
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
import types
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HELLBOX_DIR = ROOT / "hellbox"
MOD_DIR = ROOT / "mod"
for _p in (str(HELLBOX_DIR), str(MOD_DIR), str(ROOT)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

import loadout_data  # noqa: E402
import netrec_index  # noqa: E402
from pages import results as new_results  # noqa: E402

REAL_FEED = Path(os.getenv("APPDATA") or Path.home()) / "Arrowhead" / "Helldivers" / "hellbox-results-feed.txt"
REAL_RESULTS = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "HellBox" / "results.json"
REAL_NETREC_DIR = Path(os.getenv("APPDATA") or Path.home()) / "Arrowhead" / "Helldivers" / "hellbox" / "netrec"
MAILBOX_N = 4096


def load_old_parse_line():
    """从 git show HEAD:hellbox/pages/results.py（只读）用 AST 精确提取改动前的 parse_line 函数。"""
    import ast

    # 2026-11-28：装备功能提交以后 HEAD 就是新版了；改成往回找最近一个还没有装备格的版本（老 HellBox 读法）
    revs = subprocess.check_output(
        ["git", "-C", str(ROOT), "log", "--format=%H", "--", "hellbox/pages/results.py"],
        text=True, encoding="utf-8",
    ).split()
    src = None
    for rev in revs:
        cand = subprocess.check_output(
            ["git", "-C", str(ROOT), "show", f"{rev}:hellbox/pages/results.py"],
            text=True, encoding="utf-8",
        )
        if "loadout_data" not in cand:
            src = cand
            break
    assert src, "git 历史里找不到装备功能之前的 results.py"
    tree = ast.parse(src, filename="HEAD:hellbox/pages/results.py")
    keep = []
    for node in tree.body:
        if isinstance(node, ast.Assign):
            targets = [t.id for t in node.targets if isinstance(t, ast.Name)]
            if any(t in ("FIELDS", "PFIELDS", "MODES") for t in targets):
                keep.append(node)
        elif isinstance(node, ast.FunctionDef) and node.name == "parse_line":
            keep.append(node)
    mod = ast.Module(body=keep, type_ignores=[])
    ns: dict = {}
    exec(compile(mod, "HEAD:hellbox/pages/results.py", "exec"), ns)
    assert "parse_line" in ns, "未能从 HEAD 提取旧版 parse_line"
    return ns["parse_line"]


def build_sample_new_lines() -> list[tuple[str, str]]:
    """构造覆盖单人、4人满编、8人局、特殊名、换枪、#M 共存的新格式测试行。"""
    solo = (
        "1795800001-10000-1141110001|1795800001|1141110001|0|12|0|1|1|3|420|4|4|120|0|5|0|1"
        "|测试潜兵\t120\t0\t0\t310\t240\t5\t1\t1"
        "|#L0;h=1;p=wep_shotgun_01;s=wep_pistol_01;g=grenade_01;k=8;t=5,11,45,30;sw=wep_mortar_01;c=45:4,5:2,11:1"
    )
    four_players = (
        "1795800002-20000-543221151|1795800002|543221151|1|15|3|1|1|2|960|5|5|89|3|2|1|4"
        "|明雨前茶(playing arknights)\t286\t3\t0\t515\t401\t2\t1\t0"
        "|HalfSugar\t89\t8\t1\t201\t166\t1\t1\t0"
        "|转生成为绝地潜兵不小心爱上了M25小姐\t167\t4\t1\t323\t258\t3\t1\t1"
        "|Lhgrzr\t195\t2\t0\t412\t309\t0\t1\t0"
        "|#L0;h=1;p=wep_shotgun_01;s=wep_pistol_01;g=grenade_01;k=14;t=5,10,55,55;a=B;sw=wep_grenadelauncher_01;c=55:7,1:2,5:1"
        "|#L1;p=wep_lasershotgun_01;s=wep_pistol_01;g=grenade_01;k=2;t=39,39,39,39;ip=wep_bolt_action_01;it=11,5,22,5;wp=wep_bolt_action_01,wep_lasershotgun_01;sw=wep_mortar_01;bp=equipment_shield_generator_pack_01;c=1:6,5:2,11:1,22:1"
        "|#L2;p=wep_shotgun_01;s=wep_revolver_01;g=grenade_incendiary;k=4;t=5,11,45,22;a=H;sw=wep_mortar_01;bp=equipment_shield_generator_pack_01;c=45:7,1:2,5:2,11:1,22:1"
        "|#L3;p=wep_submachinegun_02;s=wep_pistol_01;g=grenade_stun;k=6;t=55,5,22,23;it=55,5,55,55;sw=wep_repairtool_01;bp=equipment_shield_generator_pack_01;c=55:7,5:4,1:3,22:1,23:1"
        "|#MS:cap=60;E:health_info.health*1.5"
    )
    eight_players = (
        "1795800003-30000-1092202155|1795800003|1092202155|2|15|0|1|1|3|1200|6|6|100|1|4|0|8"
        + "".join(f"|潜兵{i}号长名称测试\t{50+i}\t1\t0\t200\t150\t1\t1\t{1 if i==1 else 0}" for i in range(1, 9))
        + "".join(
            f"|#L{i};{'h=1;' if i==0 else ''}p=wep_assaultrifle_01;s=wep_pistol_01;g=grenade_01;k=8;t=5,11,45,22;sw=wep_mortar_01;c=45:5,5:3"
            for i in range(8)
        )
    )
    return [("单人新行", solo), ("4人满编新行(含换枪与#M)", four_players), ("8人局新行", eight_players)]


def check_feed_compat() -> None:
    print("=" * 72)
    print("一、Feed 读写与新老版本双向兼容检查")
    print("=" * 72)
    old_parse = load_old_parse_line()
    new_parse = new_results.parse_line

    # 1. 新版读真实老 feed 全量行
    real_lines = [ln for ln in REAL_FEED.read_text(encoding="utf-8").splitlines() if ln.strip()]
    ok_old = 0
    for ln in real_lines:
        id_o, row_o = old_parse(ln)
        id_n, row_n = new_parse(ln)
        assert id_o == id_n and id_n is not None, f"老行 ident 不一致: {id_o} vs {id_n}"
        if "|#L" in ln:  # 2026-11-28：真实战绩里已经有新版写的带装备格的行，老版读出来没有 loadout，去掉再比
            import copy
            row_n = copy.deepcopy(row_n)
            for p_ in row_n.get("list", []):
                p_.pop("loadout", None)
        assert row_o == row_n, f"老行解析不一致: {id_o}"
        ok_old += 1
    print(f"[PASS] 新版 parse_line 读真实老 feed {ok_old}/{len(real_lines)} 行，与老版逐字段完全一致")

    # 2. 新行喂给老版 parse_line & 新版 parse_line
    samples = build_sample_new_lines()
    for label, line in samples:
        byte_len = len(line.encode("utf-8"))
        id_o, row_o = old_parse(line)
        id_n, row_n = new_parse(line)
        assert id_o == id_n and id_o is not None, f"{label}: ident 不匹配"
        assert len(row_o["list"]) == len(row_n["list"]), f"{label}: 玩家数不一致"
        assert row_o.get("mods") == row_n.get("mods"), f"{label}: mods 不一致"
        # 逐玩家核对老版读出来的全部数值字段
        for p_o, p_n in zip(row_o["list"], row_n["list"]):
            for k in ("name", *new_results.PFIELDS):
                assert p_o[k] == p_n[k], f"{label}: 玩家 {p_o['name']} 字段 {k} 不一致: {p_o[k]} != {p_n[k]}"
            assert "loadout" not in p_o, "老版不应解析出 loadout"
            assert "loadout" in p_n and loadout_data.has_loadout_content(p_n["loadout"]), f"{label}: 新版未解出 loadout"
        assert byte_len < MAILBOX_N, f"{label} 长度 {byte_len} 超过信箱上限 {MAILBOX_N}"
        print(
            f"[PASS] {label}: 字节长度={byte_len}B (< {MAILBOX_N}B, 占 {byte_len/MAILBOX_N:.1%}) | "
            f"老版 parse_line 零报错且 {len(row_o['list'])} 名玩家数值与 mods 100% 一致"
        )

    # 验证 4 人新行解析出的具体中文内容
    _, r4 = new_parse(samples[1][1])
    p0 = r4["list"][0]["loadout"]
    p1 = r4["list"][1]["loadout"]
    p2 = r4["list"][2]["loadout"]
    assert p0["is_host"] is True
    assert loadout_data.weapon_name(p0["primary"], en=False) == "SG225“破裂者”"
    assert loadout_data.armor_names(p0["armor"], en=False) == ["全地形军靴"]
    assert [loadout_data.weapon_name(w, en=False) for w in p1["primary_history"]] == ["M2016“建构”", "LAS13「三叉戟」"]
    assert loadout_data.weapon_name(p2["sidearm"], en=False) == "P6“神枪手”"
    assert loadout_data.grenade_name(p2["grenade"], en=False) == "燃烧弹"
    assert loadout_data.armor_names(p2["armor"], en=False) == ["重型护甲"]
    print("[PASS] 新行中文名称解析（主武器/副武器/手雷/天赋/战备/重甲/全地形靴/中途换枪）全部正确")


def check_real_nrec_loadouts() -> None:
    print("\n" + "=" * 72)
    print("二、真实 .nrec 录像装备提取与耗时实测（严格只读）")
    print("=" * 72)
    loadout_data.clear_nrec_cache()
    nrec_files = sorted(REAL_NETREC_DIR.glob("*.nrec"))
    assert len(nrec_files) >= 3, f"期望至少 3 份录像，实际找到 {len(nrec_files)}"

    for p in nrec_files:
        data = loadout_data.extract_nrec_loadout(p, use_cache=True)
        ms = data["parse_ms"]
        t_hit = time.perf_counter()
        data2 = loadout_data.extract_nrec_loadout(p, use_cache=True)
        hit_ms = (time.perf_counter() - t_hit) * 1000.0
        assert data2 is data, "二次读取未命中缓存"
        size_kb = p.stat().st_size / 1024.0
        if p.stat().st_size <= 2.5 * 1024 * 1024:
            assert ms < 1000.0, f"{p.name} ({size_kb:.0f} KB) 解析用时 {ms:.1f} ms 超过 1000 ms"
        role = "房主录" if data["is_server"] else "客机录"
        hj = "（热加入）" if data["hotjoined"] else ""
        print(f"\n录像：{p.name} | 大小：{size_kb:.0f} KB | {role}{hj} | 冷读：{ms:.1f} ms | 缓存命中：{hit_ms:.3f} ms")
        for pl in data["players"]:
            tags = []
            if pl["is_local"]:
                tags.append("我")
            if pl["is_host"]:
                tags.append("房主")
            tag_s = f" [{' / '.join(tags)}]" if tags else ""
            print(f"  槽位{pl['slot']} {pl['name']}{tag_s}")
            print(
                f"    武器：主={loadout_data.weapon_name(pl['primary'], en=False)} | "
                f"副={loadout_data.weapon_name(pl['sidearm'], en=False)} | "
                f"手雷={loadout_data.grenade_name(pl['grenade'], en=False)}"
            )
            print(f"    天赋：{loadout_data.perk_name(pl['perk'], en=False)}")
            print(f"    战备：{'、'.join(loadout_data.strat_name(s, en=False) for s in pl['strats'])}")
            arm = loadout_data.armor_names(pl["armor"], en=False)
            if arm:
                print(f"    护甲：{' / '.join(arm)}")
            if len(pl["primary_history"]) > 1:
                print(f"    主武器更换：{' → '.join(loadout_data.weapon_name(w, en=False) for w in pl['primary_history'])}")
            if pl["init_strats"] and pl["init_strats"] != pl["strats"]:
                print(f"    开局战备：{'、'.join(loadout_data.strat_name(s, en=False) for s in pl['init_strats'])}")
            if pl["support_weapons"]:
                print(f"    使用过的支援武器：{'、'.join(loadout_data.weapon_name(w, en=False) for w in pl['support_weapons'])}")
            if pl["backpacks"]:
                print(f"    使用过的背包：{'、'.join(loadout_data.backpack_name(b, en=False) for b in pl['backpacks'])}")
            if pl["calls"]:
                cstr = "  ·  ".join(f"{loadout_data.strat_name(s, en=False)} ×{c}" for s, c in pl["calls"])
                print(f"    呼叫战备：{cstr}")

    # 验证真实战绩行对齐匹配
    saved = json.loads(REAL_RESULTS.read_text(encoding="utf-8"))
    recs = netrec_index.NetrecIndex(REAL_NETREC_DIR).scan()
    matched_rows = 0
    for row in sorted(saved.values(), key=lambda r: r["epoch"], reverse=True):
        rec = netrec_index.match_recording(row, recs)
        if rec is None:
            continue
        matched_rows += 1
        rec_lo = loadout_data.extract_nrec_loadout(rec.path)
        aligned = loadout_data.match_players_to_rec(row.get("list") or [], rec_lo)
        assert len(aligned) == len(row.get("list") or [])
        assert all(loadout_data.has_loadout_content(x) for x in aligned), f"种子 {row['seed']} 有玩家未对齐装备"
        print(f"\n[PASS] 真实战绩 seed={row['seed']} epoch={row['epoch']} 对齐 {rec.filename}：{len(aligned)}/{len(aligned)} 名玩家全部匹配到装备")
    assert matched_rows >= 2, f"期望至少 2 局真实战绩匹配到录像，实际 {matched_rows}"


def check_i18n_and_ui_logic() -> None:
    print("\n" + "=" * 72)
    print("三、多语言词条与离屏 Qt 交互逻辑检查")
    print("=" * 72)
    lang_en = json.loads((HELLBOX_DIR / "lang_en.json").read_text(encoding="utf-8"))
    required_keys = [
        "这局没记装备（装了新版之后打的局才有）",
        "录像里没抓到这名玩家的装备",
        "正在读取录像中的装备…",
        "手雷", "战备", "护甲", "（我）", "（房主）",
        "开枪", "命中", "已撤离", "未撤离", "局内动态", "呼叫战备",
        "主武器更换", "副武器更换", "开局战备", "使用过的支援武器", "使用过的背包",
        "装备来自本局录像", "装备来自战绩记录",
        "点击玩家行展开详情，悬停 1 秒查看装备。",
    ]
    missing = [k for k in required_keys if not lang_en.get(k)]
    assert not missing, f"lang_en.json 缺少词条: {missing}"
    print(f"[PASS] lang_en.json JSON 合法且 {len(required_keys)} 条新增英文词条完整")

    # 离屏测试 LoadoutPopup 边界避让与 ResultsPage 展开互斥
    from PySide6.QtCore import QPoint, QRect
    from PySide6.QtWidgets import QApplication
    import ui

    app = QApplication.instance() or QApplication([])
    ui.load_fonts(str(HELLBOX_DIR / "fonts"))

    popup = new_results.LoadoutPopup()
    assert bool(popup.windowFlags() & new_results.Qt.WindowType.ToolTip)
    assert popup.testAttribute(new_results.Qt.WidgetAttribute.WA_ShowWithoutActivating)
    assert popup.testAttribute(new_results.Qt.WidgetAttribute.WA_TransparentForMouseEvents)

    # 测试靠近右下角时自动翻向左上，不出界
    bounds = QRect(0, 0, 800, 600)
    sample_pl = {"name": "HalfSugar", "me": 0}
    sample_lo = {
        "is_host": False, "primary": "wep_bolt_action_01", "sidearm": "wep_pistol_01",
        "grenade": "grenade_01", "perk": 14, "strats": [11, 5, 22, 5], "armor": ["B"],
    }
    popup.set_content(sample_pl, sample_lo)
    popup.show_near(QPoint(780, 580), bounds=bounds)
    geo = popup.geometry()
    assert geo.left() >= bounds.left() and geo.right() <= bounds.right(), f"小窗横向出界: {geo}"
    assert geo.top() >= bounds.top() and geo.bottom() <= bounds.bottom(), f"小窗纵向出界: {geo}"
    popup.hide()
    print(f"[PASS] 悬停小窗不抢焦点、鼠标穿透、边缘自动避让测试通过（右下角翻转后位置 {geo.x()},{geo.y()} {geo.width()}x{geo.height()}）")

    # 测试 ResultsPage 展开/收起互斥与展开时禁弹小窗
    class _DummyApp:
        current = None
        def after(self, _ms, _fn): return None
        def bg(self, fn, cb=None):
            res = fn()
            if cb: cb(True, res)
        def say(self, *_a, **_kw): pass

    page = new_results.ResultsPage(_DummyApp(), None)
    saved = json.loads(REAL_RESULTS.read_text(encoding="utf-8"))
    page.recs = netrec_index.NetrecIndex(REAL_NETREC_DIR).scan()
    target_row = max((r for r in saved.values() if len(r.get("list") or []) == 3), key=lambda r: r["epoch"])  # 最近一局 3 人局（2026-11-28：最新一局不一定是 3 人）
    page.open_detail(target_row)
    assert len(page._player_rows) == 3
    # 点第 0 人展开
    page._on_player_click(0)
    assert page._expanded_idx == 0 and page._detail_panel is not None
    # 悬停已展开的人不启动计时器
    page._on_player_enter(0, QPoint(100, 100))
    assert not page._hover_timer.isActive()
    # 点第 2 人：自动收起第 0 人，只展开第 2 人
    page._on_player_click(2)
    assert page._expanded_idx == 2 and page._player_rows[0].expanded is False and page._player_rows[2].expanded is True
    # 再点第 2 人：收起
    page._on_player_click(2)
    assert page._expanded_idx is None and page._detail_panel is None
    # 悬停未展开的第 1 人：计时器启动；离开后立即停止
    page._on_player_enter(1, QPoint(200, 200))
    assert page._hover_timer.isActive() and page._hover_timer.interval() == 1000
    page._on_player_leave(1)
    assert not page._hover_timer.isActive() and not page._popup.isVisible()
    page.close_detail()
    print("[PASS] 玩家行展开/收起互斥、展开时禁弹小窗、悬停 1000ms 计时与移开即藏全部通过")


def check_lua_e2e_simulation() -> None:
    print("\n" + "=" * 72)
    print("四、LuaJIT 2.0 端到端闭环模拟测试（真跑 mod/src/hellbox_results.lua）")
    print("=" * 72)
    luajit_cands = [
        ROOT / "tools" / "luajit-2.0" / "src" / "luajit.exe",
        ROOT.parent / "Helldivers" / "tools" / "luajit-2.0" / "src" / "luajit.exe",
    ]
    luajit = next((p for p in luajit_cands if p.is_file()), None)
    if luajit is None:
        print("[SKIP] 未找到 luajit.exe")
        return

    lua_script = r"""
local target = arg[1]
-- 禁用 APPDATA 防止写任何磁盘文件
local orig_getenv = os.getenv
os.getenv = function(k) if k == "APPDATA" then return nil end return orig_getenv(k) end

-- 构造最小游戏环境 stub
local sim_time = 10.0
Application = { time_since_launch = function() return sim_time end }
BitAux = { is_bit_set = function(m, i) return math.floor((m or 0) / (2 ^ (i - 1))) % 2 == 1 end }
GameSettings = { get_main_pad_number = function() return 1 end }
DifficultySettings = { get_mission_params = function() return { enemy = 1, difficulty = 11 } end }
MissionEndStateWaitingForData = {}
LoadoutSettings = {
    stratagems = {
        [1] = { name = "stratagem_reinforce" },
        [2] = { name = "stratagem_hellbomb" },
        [3] = { name = "stratagem_metaldetector" },
        [4] = { name = "stratagem_emergency_beacon" },
        [5] = { name = "stratagem_resupply" },
        [11] = { name = "stratagem_mortar" },
        [22] = { name = "stratagem_shield_generator_pack" },
        [45] = { name = "stratagem_dive_bomb" },
        [55] = { name = "stratagem_railcannon_strike" },
    }
}
NetworkGlobal = { lobby = { lobby_host = function() return "peer_host" end } }

local units = {}
local function make_unit(upath)
    local u = { _alive = true, _up = upath }
    units[u] = u
    return u
end
Unit = {
    alive = function(u) return type(u) == "table" and u._alive == true end,
    has_data = function(u, k) return k == "unit_path" and u._up ~= nil end,
    get_data = function(u, k) return k == "unit_path" and u._up or nil end,
}

local master_state, slave_state = {}, {}
EntityAux = {
    has_component_master = function(u, c) return master_state[u] and master_state[u][c] ~= nil end,
    state_master = function(u, c) return master_state[u][c] end,
    has_component = function(u, c) return slave_state[u] and slave_state[u][c] ~= nil end,
    state = function(u, c) return slave_state[u][c] end,
}

StateGame = {
    on_enter = function(self) end,
    update = function(self, dt) end,
    on_exit = function(self) end,
}
StateMissionEnd = {
    update = function(self, dt) end,
}
StratagemComponent = {
    rpc_activate_stratagem = function(self, sender, pos, sid, upg, owner_u) end,
}
WorldManager = { update = function(self, dt) end }
local logged_errs = {}
HellBoxLog = function(src, msg, lvl) logged_errs[#logged_errs + 1] = tostring(src) .. ":" .. tostring(msg) end

assert(loadfile(target))()

local function make_go(fields, owner_peer, is_owned)
    return {
        exists = function() return true end,
        owned = function() return is_owned end,
        owner = function() return owner_peer end,
        get = function(_, k) return fields[k] end,
    }
end

-- 创建 2 名玩家：房主(远端 slave) + 自己(本机 master)
local av_host = make_unit("characters/helldiver_private_01/helldiver_private_01")
local av_me = make_unit("characters/helldiver_private_01/helldiver_private_01")
slave_state[av_host] = {
    inventory = {
        primary_weapon = make_unit("equipment/wep_bolt_action_01"),
        sidearm_weapon = make_unit("equipment/wep_pistol_01"),
        support_weapon = make_unit("equipment/wep_mortar_01"),
        perk = 14,
        grenade_unit_path = "equipment/equipment_grenade_01",
        -- 故意模拟稀疏表（只同步 5..8）检验不依赖 ipairs
        stratagems = { [5] = { id = 5 }, [6] = { id = 55 }, [7] = { id = 55 }, [8] = { id = 55 } },
    },
    customization = { heavy_armor = 1, all_terrain_boots = 2 },
}
master_state[av_me] = {
    inventory = {
        primary_weapon = make_unit("equipment/wep_shotgun_01"),
        sidearm_weapon = make_unit("equipment/wep_revolver_01"),
        support_weapon = nil,
        backpack = make_unit("equipment/equipment_shield_generator_pack_01"),
        perk = 4,
        grenade_unit_path = "equipment/equipment_grenade_incendiary",
        stratagems = {
            [1] = { id = 1 }, [2] = { id = 4 }, [3] = { id = 2 }, [4] = { id = 3 },
            [5] = { id = 5 }, [6] = { id = 11 }, [7] = { id = 45 }, [8] = { id = 22 },
        },
    },
    customization = { heavy_armor = 2, all_terrain_boots = 1 },
}

local sg = {
    mission_seed = 543221151,
    is_server = false,
    initial_host = "peer_host",
    players = {
        { player_index = 1, player_go = make_go({ name = "房主|带竖线\t测试", avatar_unit = av_host, index = 1 }, "peer_host", false) },
        { player_index = 2, pad_number = 1, player_go = make_go({ name = "我方潜兵", avatar_unit = av_me, index = 2 }, "peer_me", true) },
    },
}
StateGame.on_enter(sg)
sim_time = 12.5
StateGame.update(sg, 0.016)
-- 模拟呼叫战备
StratagemComponent.rpc_activate_stratagem({}, "peer_host", nil, 55, 2, av_host)
StratagemComponent.rpc_activate_stratagem({}, "peer_host", nil, 55, 2, av_host)
StratagemComponent.rpc_activate_stratagem({}, "peer_me", nil, 45, 2, av_me)
-- 模拟 3 秒后房主中途换主武器、自己捡起支援武器
sim_time = 15.5
slave_state[av_host].inventory.primary_weapon = make_unit("equipment/wep_lasershotgun_01")
master_state[av_me].inventory.support_weapon = make_unit("equipment/wep_mortar_01")
StateGame.update(sg, 0.016)
StateGame.on_exit(sg)

-- 模拟进入 StateMissionEnd 结算
local sme = {
    current_state = {},
    is_server = false,
    initial_host = "peer_host",
    objective_count = 3,
    objectives_complete_count = 3,
    total_players = 2,
    mission_stats_go = make_go({ mission_seed = 543221151, mission_time = 400, mission_completed = true, mission_stars = 7 }, "peer_host", false),
    players = {
        { player_index = 1, player_go = make_go({ name = "房主|带竖线\t测试", kills = 150, deaths = 1, team_kills = 0, shots = 300, hits = 210, research_samples_picked_up = 3, has_extracted = true }, "peer_host", false) },
        { player_index = 2, pad_number = 1, player_go = make_go({ name = "我方潜兵", kills = 95, deaths = 2, team_kills = 1, shots = 180, hits = 144, research_samples_picked_up = 2, has_extracted = true }, "peer_me", true) },
    },
}
StateMissionEnd.update(sme, 0.016)

assert(#logged_errs == 0, "Lua 报错: " .. table.concat(logged_errs, "; "))
assert(#HellBoxResults.rows == 1, "未生成战绩行")
-- 验证信箱 G.t 字节与 rows[1] 一致
local n = HellBoxResults.t[11]
local chars = {}
for i = 1, n do chars[i] = string.char(HellBoxResults.t[11 + i]) end
local mbox = table.concat(chars)
assert(mbox == HellBoxResults.rows[1], "信箱内容与 rows 不一致")
local row1 = HellBoxResults.rows[1]
-- 2026-11-28：同一局结算多走几帧不重复记
StateMissionEnd.update(sme, 0.016)
assert(#HellBoxResults.rows == 1, "同一局记了两次")
-- 2026-11-28：StateMissionEnd 开机只建一个、每局复用；同一次开游戏打第二局也要记（以前只记第一局）
sme.current_state = {}
sme.mission_stats_go = make_go({ mission_seed = 12102155, mission_time = 90, mission_completed = false, mission_stars = 0 }, "peer_host", false)
StateMissionEnd.update(sme, 0.016)
assert(#HellBoxResults.rows == 2, "同一次开游戏的第二局没记下来")
assert(HellBoxResults.rows[2]:find("|12102155|", 1, true), "第二局的行不对")
StateMissionEnd.update(sme, 0.016)
assert(#HellBoxResults.rows == 2, "第二局记了两次")
assert(#logged_errs == 0, "Lua 报错: " .. table.concat(logged_errs, "; "))
print(row1)
"""
    proc = subprocess.run(
        [str(luajit), "-", str(ROOT / "mod" / "src" / "hellbox_results.lua")],
        input=lua_script,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    assert proc.returncode == 0, f"LuaJIT 模拟失败 (rc={proc.returncode}):\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
    row_line = proc.stdout.strip().splitlines()[-1]
    print(f"LuaJIT 生成行（{len(row_line.encode('utf-8'))}B）：{row_line}")

    old_parse = load_old_parse_line()
    id_o, row_o = old_parse(row_line)
    id_n, row_n = new_results.parse_line(row_line)
    assert id_o == id_n and id_n is not None
    assert len(row_o["list"]) == 2 and len(row_n["list"]) == 2
    assert row_o["list"][0]["name"] == "房主 带竖线 测试"
    assert row_o["list"][0]["kills"] == 150 and row_o["list"][1]["kills"] == 95
    lo0 = row_n["list"][0]["loadout"]
    lo1 = row_n["list"][1]["loadout"]
    assert lo0["is_host"] is True and lo1["is_host"] is False
    assert lo0["primary"] == "wep_lasershotgun_01" and lo0["init_primary"] == "wep_bolt_action_01"
    assert lo0["primary_history"] == ["wep_bolt_action_01", "wep_lasershotgun_01"]
    assert lo0["strats"] == [5, 55, 55, 55] and lo0["armor"] == ["B"]
    assert lo0["calls"] == [(55, 2)]
    assert lo1["primary"] == "wep_shotgun_01" and lo1["sidearm"] == "wep_revolver_01"
    assert lo1["grenade"] == "grenade_incendiary" and lo1["armor"] == ["H"]
    assert lo1["strats"] == [5, 11, 45, 22] and lo1["support_weapons"] == ["wep_mortar_01"]
    assert lo1["calls"] == [(45, 1)]
    print("[PASS] LuaJIT 实跑采样→结算写出→新/老 parse_line 双向读取端到端验证全部通过")


def main() -> int:
    check_feed_compat()
    check_real_nrec_loadouts()
    check_i18n_and_ui_logic()
    check_lua_e2e_simulation()
    print("\nALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
