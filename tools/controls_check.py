r"""离线校验：HellBox 控件注册表、分享码第 16 节兼容与互斥/红线桶提示（不依赖 Qt）。

用法：python tools\controls_check.py
"""
import ast
import copy
import json
import os
import struct
import sys
import types
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELLBOX_DIR = os.path.join(ROOT, "hellbox")
MOD_DIR = os.path.join(ROOT, "mod")

sys.path.insert(0, HELLBOX_DIR)
sys.path.insert(0, MOD_DIR)

# 避免 import pages 触发 pages/__init__.py 拉起 PySide6，确保无 Qt 环境下也可直接运行
if "pages" not in sys.modules:
    _pages_pkg = types.ModuleType("pages")
    _pages_pkg.__path__ = [os.path.join(HELLBOX_DIR, "pages")]
    sys.modules["pages"] = _pages_pkg

# 若当前 Python 环境未安装 PySide6，为 custom_modifiers._dicts() 读取 player_editor.ROWS 提供纯 AST 桩
try:
    import PySide6  # noqa: F401
except ImportError:
    if "pages.player_editor" not in sys.modules:
        _pe_src = open(os.path.join(HELLBOX_DIR, "pages", "player_editor.py"), encoding="utf-8").read()
        _pe_tree = ast.parse(_pe_src)
        _rows_val = []
        for _node in _pe_tree.body:
            if isinstance(_node, ast.Assign):
                for _t in _node.targets:
                    if isinstance(_t, ast.Name) and _t.id == "ROWS":
                        _rows_val = ast.literal_eval(_node.value)
        _pe_mod = types.ModuleType("pages.player_editor")
        _pe_mod.ROWS = _rows_val
        sys.modules["pages.player_editor"] = _pe_mod

from pages import custom_modifiers as cm  # noqa: E402
from pages import mod_controls as mc  # noqa: E402
from pages import mod_registry as mr  # noqa: E402

_PASS = 0
_FAIL = 0


def check(cond, msg):
    global _PASS, _FAIL
    if cond:
        _PASS += 1
    else:
        _FAIL += 1
        print("FAIL:", msg)


def approx(a, b, eps=1e-6):
    return abs(float(a) - float(b)) <= eps


def _wrap_raw_body_as_h1(body_bytes):
    blob = bytes([0x01]) + bytes(body_bytes)
    crc = cm._crc16(blob)
    packet = blob + struct.pack(">H", crc)
    return "H1" + cm._bytes_to_base(packet, cm.B62)


def test_registry_integrity():
    seen_pids = set()
    seen_keys = set()
    # 校验扩展区登记表互不重叠且全部 >= 1600（不撞 K01..K29 基础号段 1020..1599）
    ext_ranges = getattr(mc, "PID_EXT_RANGES", {})
    ext_items = sorted(ext_ranges.items(), key=lambda kv: kv[1][0])
    prev_hi = 1599
    for ecid, (elo, ehi) in ext_items:
        check(elo >= 1600 and elo <= ehi, f"PID_EXT_RANGES[{ecid}] invalid range {(elo, ehi)}")
        check(elo > prev_hi, f"PID_EXT_RANGES[{ecid}] {(elo, ehi)} overlaps previous hi {prev_hi}")
        prev_hi = ehi

    # K16 控制免疫 5 个多选 bool 按任务说明定名（不带 _on 后缀）
    bool_no_on_allowed = {
        "k16_imm_stun", "k16_imm_slow", "k16_imm_knock", "k16_imm_poison", "k16_imm_shock",
    }

    for ctl in mc.CONTROLS:
        cid = ctl["id"]
        check(cid.startswith("K") and cid[1:].isdigit(), f"control id format invalid: {cid}")
        k_num = int(cid[1:])
        lo_pid, hi_pid = 1000 + k_num * 20, 1000 + k_num * 20 + 19
        ext_rng = ext_ranges.get(cid)

        # 分数范围检查（diff -3~+4, chaos 0~3, perf 0~3）
        sc = ctl["score"]
        for name, lo_lim, hi_lim in (("diff", -3.0, 4.0), ("chaos", 0.0, 3.0), ("perf", 0, 3)):
            v = sc[name]
            if isinstance(v, (tuple, list)):
                check(len(v) == 2 and lo_lim <= v[0] <= v[1] <= hi_lim, f"{cid} score.{name} out of range: {v}")
            else:
                check(lo_lim <= v <= hi_lim, f"{cid} score.{name} out of range: {v}")

        by_key = {}
        for f in ctl["fields"]:
            pid, key, typ, default = f["pid"], f["key"], f["type"], f["default"]
            is_legacy = bool(f.get("legacy"))
            if is_legacy:
                check(pid < 1000, f"{cid}.{key} legacy pid {pid} should be < 1000")
            else:
                in_base = (lo_pid <= pid <= hi_pid)
                in_ext = bool(ext_rng and ext_rng[0] <= pid <= ext_rng[1])
                check(
                    in_base or in_ext,
                    f"{cid}.{key} pid {pid} not in base [{lo_pid}, {hi_pid}] or ext {ext_rng}",
                )
            check(pid not in seen_pids, f"duplicate control pid: {pid}")
            check(key not in seen_keys, f"duplicate control key: {key}")
            seen_pids.add(pid)
            seen_keys.add(key)
            by_key[key] = f

            check(pid in mr.PARAM_BY_ID and key in mr.PARAM_BY_KEY, f"{key} registered in mod_registry")
            check(mr.PARAM_BY_KEY[key].get("control_id") == cid, f"{key} has control_id={cid}")

            if typ == "bool":
                if not is_legacy:
                    check(key.endswith("_on") or key in bool_no_on_allowed, f"bool field {key} must end with _on")
            elif typ == "enum":
                opts = [o[0] for o in (f.get("opts") or ())]
                check(default in opts, f"{key} enum default {default!r} not in {opts}")
                for opt_v in opts:
                    if not f.get("legacy"):
                        check(isinstance(opt_v, str) and not opt_v.isdigit() and opt_v == opt_v.lower(),
                              f"{key} enum opt {opt_v!r} must be lowercase non-digit string")
                    else:
                        check(isinstance(opt_v, str) and opt_v == opt_v.lower(),
                              f"{key} legacy enum opt {opt_v!r} must be lowercase string")
            elif typ in ("int", "f100"):
                vals = f.get("values")
                if vals is not None:
                    check(isinstance(vals, (list, tuple)) and len(vals) >= 2, f"{key} invalid values list: {vals}")
                    check(all(float(vals[i]) < float(vals[i + 1]) for i in range(len(vals) - 1)),
                          f"{key} values must be strictly ascending: {vals}")
                    check(any(mc._val_equal(f, x, default) for x in vals),
                          f"{key} default {default} not in values {vals}")
                else:
                    rng = f.get("range")
                    check(isinstance(rng, (tuple, list)) and len(rng) == 3, f"{key} missing range")
                    lo, hi, step = rng
                    check(lo <= default <= hi, f"{key} default {default} not in [{lo}, {hi}]")
                    snapped = mc.snap(f, default)
                    check(mc._val_equal(f, snapped, default), f"{key} default {default} not aligned to step {step} (got {snapped})")

        # show_if 引用字段必须存在
        for f in ctl["fields"]:
            for dep in (f.get("show_if") or {}):
                check(dep in by_key, f"{cid}.{f['key']} show_if references unknown field {dep}")

        # 预设检查
        for p in ctl.get("presets") or ():
            check(-3.0 <= p["diff"] <= 4.0, f"{cid}.{p['id']} preset diff out of range")
            check(0.0 <= p["chaos"] <= 3.0, f"{cid}.{p['id']} preset chaos out of range")
            check(0 <= p.get("perf", 0) <= 3, f"{cid}.{p['id']} preset perf out of range")
            for k, v in (p.get("values") or {}).items():
                check(k in by_key, f"{cid}.{p['id']} references non-member field {k}")
                if k in by_key:
                    snapped = mc.snap(by_key[k], v)
                    check(mc._val_equal(by_key[k], snapped, v), f"{cid}.{p['id']}.{k}={v} invalid/unaligned (snap={snapped})")


def test_snap_clean_diff():
    k01 = mc.CONTROL_BY_ID["K01"]
    fmap = {f["key"]: f for f in k01["fields"]}

    # snap 钳制与步长对齐
    check(approx(mc.snap(fmap["k01_hp_mult"], 0.33), 0.35), "snap f100 0.33 -> 0.35")
    check(approx(mc.snap(fmap["k01_hp_mult"], 9.9), 5.0), "snap f100 clamp hi 5.0")
    check(approx(mc.snap(fmap["k01_hp_mult"], 0.01), 0.10), "snap f100 clamp lo 0.10")
    check(mc.snap(fmap["k01_hp_fixed"], 0) == 1, "snap int clamp lo 1")
    check(mc.snap(fmap["k01_hp_fixed"], 999) == 500, "snap int clamp hi 500")
    check(mc.snap(fmap["k01_shell_angle"], 156) == 150, "snap int step 15: 156 -> 150")
    check(mc.snap(fmap["k01_armor"], "unknown") == "vanilla", "snap enum invalid -> default")

    # clean_mods 对控件字段走 snap
    cleaned = mr.clean_mods({"k01_hp_mult": 0.32, "k01_armor": "bogus", "k01_shell_angle": 250})
    check(approx(cleaned["k01_hp_mult"], 0.30), "clean_mods snaps k01_hp_mult 0.32 -> 0.30")
    check(cleaned["k01_armor"] == "vanilla", "clean_mods resets unknown k01_armor")
    check(cleaned["k01_shell_angle"] == 240, "clean_mods clamps k01_shell_angle -> 240")

    # mods_diff 对 show_if 的处理
    d1 = mr.mods_diff({"k01_hp_mode": "mult", "k01_hp_fixed": 1, "k01_hp_mult": 0.30, "k01_armor": "heavy", "k01_shell_angle": 210})
    check("k01_hp_fixed" not in d1, "show_if hides k01_hp_fixed in mult mode")
    check("k01_shell_angle" not in d1, "show_if hides k01_shell_angle when armor != shell")
    check(approx(d1.get("k01_hp_mult", 0), 0.30) and d1.get("k01_armor") == "heavy", "visible modified fields kept in diff")

    d2 = mr.mods_diff({"k01_hp_mode": "fixed", "k01_hp_fixed": 1, "k01_hp_mult": 0.30, "k01_armor": "shell", "k01_shell_angle": 210})
    check("k01_hp_mult" not in d2, "show_if hides k01_hp_mult in fixed mode")
    check(d2.get("k01_hp_fixed") == 1 and d2.get("k01_shell_angle") == 210, "visible fields in fixed+shell mode kept")

    # format_param_value 单位格式
    check(mr.format_param_value(mr.PARAM_BY_KEY["k01_dmg_out"], 1.5) == "150%", "format pct 1.5 -> 150%")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k01_shell_angle"], 150) == "150°", "format deg 150 -> 150°")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k01_hp_fixed"], 1) == "1 点", "format pt 1 -> 1 点")
    check(mr.format_param_value(mr.PARAM_BY_KEY["dive_dist_mult"], 1.5) == "1.5×", "format mult 1.5 -> 1.5×")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k04_sprint_speed"], 1.5) == "1.5×", "format k04 mult 1.5 -> 1.5×")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k08_jam_chance"], 0.5) == "0.5%", "format pct_num 0.5 -> 0.5%")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k08_jam_chance"], 3.0) == "3%", "format pct_num 3.0 -> 3%")


def test_presets_and_command():
    st = dict(mr.DEFAULT_MODS)
    for ctl in mc.CONTROLS:
        cid = ctl["id"]
        check(mc.match_preset(ctl, st) == "default", f"{cid} all default -> match_preset == 'default'")
        check(not mc.control_active(ctl, st), f"{cid} all default -> control_active False")
        check(mc.control_score(ctl, st) is None, f"{cid} all default -> control_score None")
        for pr in ctl.get("presets") or ():
            pv = mc.preset_values(ctl, pr)
            m = mc.match_preset(ctl, pv)
            check(isinstance(m, dict) and m["id"] == pr["id"], f"{cid} preset {pr['id']} matches itself")
            sc = mc.control_score(ctl, pv)
            check(sc and sc["preset"] == pr["id"] and sc["diff"] == pr["diff"] and sc["chaos"] == pr["chaos"],
                  f"{cid} preset {pr['id']} score matches")

    # 钢铁重靴改移速 -> 自定义 None，分数返回控件区间
    k01 = mc.CONTROL_BY_ID["K01"]
    iron = next(p for p in k01["presets"] if p["id"] == "iron_boots")
    st2 = {}
    mc.apply_preset(k01, iron, st2)
    st2["k01_move"] = 0.70
    check(mc.match_preset(k01, st2) is None, "tweaked preset -> match_preset None (custom)")
    sc2 = mc.control_score(k01, st2)
    check(sc2 and sc2["preset"] is None and sc2["diff"] == (-1.5, 3.0), "custom score uses control range")

    # mods_command 输出含 k01_ 键值且不含隐藏字段
    st2["k01_hp_fixed"] = 1
    cmd = mr.mods_command(st2)
    check("k01_armor=heavy" in cmd and "k01_dmg_in=0.75" in cmd and "k01_move=0.7" in cmd and "k01_turn=0.35" in cmd,
          f"mods_command contains k01 keys: {cmd}")
    check("k01_hp_fixed=" not in cmd, f"mods_command omits hidden k01_hp_fixed: {cmd}")


def test_share_code_v16_and_compat():
    # 1) K01 + 老参数(pid<1000) + 合体 往返一致（short 与 digits 两种编码）
    payload = {
        "mods": {
            "dive_boom_on": True,
            "dive_boom_dmg": 600,
            "k01_hp_mode": "mult",
            "k01_hp_mult": 0.30,
            "k01_dmg_out": 2.0,
            "k01_armor": "shell",
            "k01_shell_angle": 180,
            "k01_move": 1.25,
        },
        "bindings": [
            {"target": "all_players", "effect": "vampire_pct", "val": 15},
            {"target": "heavy_enemies", "effect": "hp_mult", "val": 2.5},
        ],
    }
    norm = cm.normalize_payload(payload)
    body = cm._pack_body(norm, None)
    mask, _ = cm._get_varint(body, 0)
    check(bool(mask & (1 << 13)) and bool(mask & (1 << 15)) and bool(mask & (1 << 16)),
          f"pack_body sets bits 13, 15, 16 (mask=0x{mask:x})")

    for fmt in ("short", "digits"):
        code = cm.encode_code(norm, {"name": "K01测试", "desc": "往返", "color_idx": 2}, fmt=fmt, include_meta=True)
        meta2, dec2 = cm.decode_code(code)
        check(dec2 == norm, f"encode/decode ({fmt}) roundtrip exact match")
        check(meta2["name"] == "K01测试", f"encode/decode ({fmt}) meta name kept")

    # 2) 纯 K01 不应写入第 13 节，仅写第 16 节
    body_only_ctl = cm._pack_body({"mods": {"k01_dmg_out": 2.0}}, None)
    mask_only_ctl, _ = cm._get_varint(body_only_ctl, 0)
    check(not (mask_only_ctl & (1 << 13)) and bool(mask_only_ctl & (1 << 16)),
          "pure control payload sets bit 16 only (not bit 13)")

    # 3) 手工拼第 16 节：含 1 条合法 K01 + 5 条未知 pid（类型 0/1/2/3/4 各一）+ 1 条类型不匹配 + 1 条 enum 越界 + 1 条数值越界
    buf = bytearray()
    cm._put_varint(buf, 1 << 16)
    cm._put_varint(buf, 9)
    # 合法：k01_dmg_out (pid 1023, f100) = 2.0
    cm._put_varint(buf, 1023); buf.append(2); cm._put_f100(buf, 2.0)
    # 5 条未知未来 pid（每种类型码各一条）
    cm._put_varint(buf, 9001); buf.append(0); buf.append(1)
    cm._put_varint(buf, 9002); buf.append(1); cm._put_zigzag(buf, -42)
    cm._put_varint(buf, 9003); buf.append(2); cm._put_f100(buf, 3.75)
    cm._put_varint(buf, 9004); buf.append(3); cm._put_varint(buf, 7)
    cm._put_varint(buf, 9005); buf.append(4); cm._put_str(buf, "future_str")
    # 已知 pid 但类型码不匹配：k01_move (pid 1027, 应为 f100=2，故意写 int=1)
    cm._put_varint(buf, 1027); buf.append(1); cm._put_zigzag(buf, 123)
    # 已知 enum pid 但序号越界：k01_armor (pid 1025, 只有 5 项，写 99)
    cm._put_varint(buf, 1025); buf.append(3); cm._put_varint(buf, 99)
    # 已知数值 pid 但值越界：k01_hp_mult (pid 1021, 范围 0.10~5.00，写 9.99)
    cm._put_varint(buf, 1021); buf.append(2); cm._put_f100(buf, 9.99)

    _m_unk, p_unk = cm.decode_code(_wrap_raw_body_as_h1(buf))
    check(p_unk == {"mods": {"k01_dmg_out": 2.0}}, f"v16 skips unknown/mismatched/oob fields cleanly: {p_unk}")

    # 4) 第 13 节 RETIRED_PARAMS 兼容 + enum 越界丢弃不报错 + 未登记未知 pid 仍报错
    saved_retired = dict(mr.RETIRED_PARAMS)
    try:
        mr.RETIRED_PARAMS[991] = "bool"
        mr.RETIRED_PARAMS[992] = "int"
        mr.RETIRED_PARAMS[993] = "f100"
        mr.RETIRED_PARAMS[994] = "enum"

        b13 = bytearray()
        cm._put_varint(b13, 1 << 13)
        cm._put_varint(b13, 6)
        cm._put_varint(b13, 991); b13.append(1)
        cm._put_varint(b13, 992); cm._put_varint(b13, 77)
        cm._put_varint(b13, 993); cm._put_f100(b13, 1.75)
        cm._put_varint(b13, 994); cm._put_varint(b13, 2)
        # 已知 enum pid 302 (strat_mistake) 越界索引 99 -> 安静丢弃
        cm._put_varint(b13, 302); cm._put_varint(b13, 99)
        # 合法老参数 pid 150 (dive_boom_on) = True
        cm._put_varint(b13, 150); b13.append(1)

        _, p13 = cm.decode_code(_wrap_raw_body_as_h1(b13))
        check(p13 == {"mods": {"dive_boom_on": True}}, f"v13 skips RETIRED_PARAMS and oob enum: {p13}")

        # 未登记的未知 pid 仍应报错
        b13_bad = bytearray()
        cm._put_varint(b13_bad, 1 << 13)
        cm._put_varint(b13_bad, 1)
        cm._put_varint(b13_bad, 999)
        b13_bad.append(0)
        raised = False
        try:
            cm.decode_code(_wrap_raw_body_as_h1(b13_bad))
        except ValueError:
            raised = True
        check(raised, "v13 unretired unknown pid still raises ValueError")
    finally:
        mr.RETIRED_PARAMS.clear()
        mr.RETIRED_PARAMS.update(saved_retired)

    # 5) 第 15 节 RETIRED_BIND_EFFECTS 与未知 target id 兼容
    saved_rb = dict(mr.RETIRED_BIND_EFFECTS)
    try:
        mr.RETIRED_BIND_EFFECTS[99] = "f100"
        b15 = bytearray()
        cm._put_varint(b15, 1 << 15)
        cm._put_varint(b15, 3)
        # 退役 effect 99 (f100)
        cm._put_varint(b15, 0); cm._put_varint(b15, 99); cm._put_f100(b15, 2.5)
        # 未知 target 99，但认识 effect 0 (scale, f100) -> 读完丢弃
        cm._put_varint(b15, 99); cm._put_varint(b15, 0); cm._put_f100(b15, 1.8)
        # 合法合体：target 0 (all_players), effect 7 (vampire_pct, int) = 15
        cm._put_varint(b15, 0); cm._put_varint(b15, 7); cm._put_varint(b15, 15)

        _, p15 = cm.decode_code(_wrap_raw_body_as_h1(b15))
        check(p15 == {"bindings": [{"target": "all_players", "effect": "vampire_pct", "val": 15}]},
              f"v15 skips retired effect and unknown target: {p15}")
    finally:
        mr.RETIRED_BIND_EFFECTS.clear()
        mr.RETIRED_BIND_EFFECTS.update(saved_rb)


def test_official_cards_regression():
    cards = cm.official_cards()
    check(len(cards) > 0, f"official_cards count={len(cards)}")
    decoded = {}
    for c in cards:
        if c.get("code"):
            meta, pl = cm.decode_code(c["code"])
            decoded[c["id"]] = [meta, pl]
            check(pl == c["payload"], f"official card {c['id']} decode matches payload")

    expected_boots_payload = {"mods": {"k01_dmg_in": 1.5, "k04_inf_stamina_on": True}}
    check("off_boots" in decoded and decoded["off_boots"][1] == expected_boots_payload,
          f"off_boots migrated to K01 1.5 + K04 inf stamina, got {decoded.get('off_boots')}")
    k01_m = mc.match_preset(mc.CONTROL_BY_ID["K01"], expected_boots_payload["mods"])
    k04_m = mc.match_preset(mc.CONTROL_BY_ID["K04"], expected_boots_payload["mods"])
    check(isinstance(k01_m, dict) and k01_m["id"] == "recon_boots", f"off_boots matches K01 recon_boots preset: {k01_m}")
    check(isinstance(k04_m, dict) and k04_m["id"] == "recon_boots", f"off_boots matches K04 recon_boots preset: {k04_m}")

    # 批次 6 / 批次 5 / 批次 4 基线：移除已下架官方卡 off_saber / off_blackout，其余完全一致 + 新增 off_better_gear_balance / off_better_enemy_balance
    retired_off = getattr(cm, "RETIRED_OFFICIAL_IDS", {"off_saber", "off_blackout"})
    added_official_ids = {"off_better_gear_balance", "off_better_enemy_balance"}
    for bp_name, baseline_path in (
        ("batch6", r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次6\official_before.json"),
        ("batch5", r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次5\official_before.json"),
        ("batch4", r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次4\official_before.json"),
    ):
        if os.path.isfile(baseline_path):
            before_cur = json.loads(open(baseline_path, encoding="utf-8").read())
            kept_ids = set(before_cur.keys()) - retired_off
            check(set(decoded.keys()) == kept_ids | added_official_ids,
                  f"official card ids match {bp_name} baseline - retired + better balance cards")
            check(all(decoded[cid] == before_cur[cid] for cid in kept_ids),
                  f"all kept baseline official cards decode identically to {bp_name} official_before.json")

    # 官方卡超级地球支援 / 电磁干扰在 K13 对应老字段与预设匹配
    k13_drop = mc.match_preset(mc.CONTROL_BY_ID["K13"], {"drop_on": True})
    k13_emp = mc.match_preset(mc.CONTROL_BY_ID["K13"], {"emp_on": True})
    check(isinstance(k13_drop, dict) and k13_drop["id"] == "super_earth_support",
          f"drop_on matches K13 super_earth_support preset: {k13_drop}")
    check(isinstance(k13_emp, dict) and k13_emp["id"] == "emp_jamming",
          f"emp_on matches K13 emp_jamming preset: {k13_emp}")

    # 批次 3 基线：除 off_boots 外其余保留官方卡与 official_before.json 完全一致
    for bp_name, baseline_path in (
        ("batch3", r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次3\official_before.json"),
        ("batch2", r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次2\official_before.json"),
        ("batch1", r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次1\official_before.json"),
    ):
        if os.path.isfile(baseline_path):
            before = json.loads(open(baseline_path, encoding="utf-8").read())
            kept_ids = set(before.keys()) - retired_off
            check(set(decoded.keys()) == kept_ids | added_official_ids,
                  f"official card ids match {bp_name} baseline - retired + better balance cards")
            other_same = all(decoded[cid] == before[cid] for cid in kept_ids if cid != "off_boots")
            check(other_same, f"kept non-boots official cards decode identically to {bp_name} official_before.json")
            check(decoded["off_boots"][0] == before["off_boots"][0],
                  f"off_boots meta (name/desc/color_idx) unchanged vs {bp_name}")


def test_legacy_fields_and_cards():
    # 旧卡合并检查（批次 2 + 批次 3）
    check("dive_magplask" not in mr.CARD_BY_ID and "dive_bowling" not in mr.CARD_BY_ID,
          "dive_magplask and dive_bowling removed from FEATURE_CARDS")
    for removed_card in ("reload_gamble", "special_hits", "classic_gun_mods"):
        check(removed_card not in mr.CARD_BY_ID, f"{removed_card} removed from FEATURE_CARDS")
    check("all_shotgun" in mr.CARD_BY_ID and "explosion_chaos" in mr.CARD_BY_ID,
          "all_shotgun and explosion_chaos kept in FEATURE_CARDS")

    # 老字段归属 K05 / K06 / K07 / K09 / K10 且标记 legacy=True
    for pid in (150, 151, 152, 153, 154, 155, 156, 160, 161):
        meta = mr.PARAM_BY_ID[pid]
        check(meta.get("control_id") == "K05" and meta.get("legacy") is True,
              f"legacy pid {pid} belongs to K05 with legacy=True")
    m219 = mr.PARAM_BY_ID[219]
    check(m219.get("control_id") == "K06" and m219.get("legacy") is True,
          "legacy pid 219 belongs to K06 with legacy=True")
    for pid, want_ctl in (
        (208, "K07"),
        (206, "K09"), (207, "K09"), (210, "K09"), (211, "K09"), (215, "K09"), (216, "K09"), (217, "K09"),
        (159, "K10"), (209, "K10"), (212, "K10"), (213, "K10"), (214, "K10"), (218, "K10"),
    ):
        meta = mr.PARAM_BY_ID[pid]
        check(meta.get("control_id") == want_ctl and meta.get("legacy") is True,
              f"legacy pid {pid} ({meta['key']}) belongs to {want_ctl} with legacy=True")

    # 156 新默认 1.0，不依赖 dive_bowling_on 独立生效
    m156 = mr.PARAM_BY_ID[156]
    check(approx(m156["default"], 1.0) and m156.get("range") == (1.0, 3.0, 0.05),
          "pid 156 dive_dist_mult default=1.0 and range=(1.0, 3.0, 0.05)")
    diff_indep = mr.mods_diff({"dive_bowling_on": False, "dive_dist_mult": 2.0})
    check(approx(diff_indep.get("dive_dist_mult", 0), 2.0), "pid 156 dive_dist_mult works without dive_bowling_on")
    check("dive_dist_mult" not in mr.mods_diff({"dive_bowling_on": True, "dive_dist_mult": 1.0}),
          "pid 156 at 1.0 omitted from diff")

    # 构造纯第 13 节老格式码含 150..156, 160, 161, 219
    b13 = bytearray()
    cm._put_varint(b13, 1 << 13)
    cm._put_varint(b13, 10)
    cm._put_varint(b13, 150); b13.append(1)
    cm._put_varint(b13, 151); cm._put_varint(b13, 1000)
    cm._put_varint(b13, 152); cm._put_f100(b13, 8.0)
    cm._put_varint(b13, 153); cm._put_varint(b13, 4)
    cm._put_varint(b13, 154); b13.append(1)
    cm._put_varint(b13, 155); b13.append(1)
    cm._put_varint(b13, 156); cm._put_f100(b13, 2.5)
    cm._put_varint(b13, 160); b13.append(1)
    cm._put_varint(b13, 161); b13.append(1)
    cm._put_varint(b13, 219); b13.append(1)
    _, dec_leg = cm.decode_code(_wrap_raw_body_as_h1(b13))
    dm = dec_leg.get("mods") or {}
    check(
        dm.get("dive_boom_on") is True and dm.get("dive_boom_dmg") == 1000
        and approx(dm.get("dive_boom_rad", 0), 8.0) and dm.get("dive_boom_cd") == 4
        and dm.get("dive_boom_self") is True and dm.get("dive_bowling_on") is True
        and approx(dm.get("dive_dist_mult", 0), 2.5) and dm.get("jump_inf") is True
        and dm.get("jump_slam") is True and dm.get("sidearm_saber") is True,
        f"legacy v13 code decodes all 10 migrated fields intact: {dm}",
    )

    # 老码里超出 values 档位的值 -> 安静 snap 到最近档，不报错
    b13_oob = bytearray()
    cm._put_varint(b13_oob, 1 << 13)
    cm._put_varint(b13_oob, 4)
    cm._put_varint(b13_oob, 150); b13_oob.append(1)
    cm._put_varint(b13_oob, 151); cm._put_varint(b13_oob, 9999)   # -> 1800
    cm._put_varint(b13_oob, 152); cm._put_f100(b13_oob, 5.1)      # -> 5.0 (default -> dropped from diff)
    cm._put_varint(b13_oob, 156); cm._put_f100(b13_oob, 5.0)      # -> 3.0
    _, dec_oob = cm.decode_code(_wrap_raw_body_as_h1(b13_oob))
    dmo = dec_oob.get("mods") or {}
    check(dmo.get("dive_boom_dmg") == 1800 and "dive_boom_rad" not in dmo and approx(dmo.get("dive_dist_mult", 0), 3.0),
          f"legacy out-of-range values snap to nearest option cleanly: {dmo}")

    # 批次 3 老格式码（纯第 13 节）含 159 / 206..218 -> 解码值不变、归属 K07/K09/K10
    b13_w = bytearray()
    cm._put_varint(b13_w, 1 << 13)
    cm._put_varint(b13_w, 14)
    cm._put_varint(b13_w, 159); b13_w.append(1)                      # reload_waste_mag (K10)
    cm._put_varint(b13_w, 206); cm._put_f100(b13_w, 5.0)             # last_round_mult (K09)
    cm._put_varint(b13_w, 207); cm._put_f100(b13_w, 2.0)             # backstab_mult (K09)
    cm._put_varint(b13_w, 208); b13_w.append(1)                      # heal_bullets (K07)
    cm._put_varint(b13_w, 209); b13_w.append(1)                      # ammo_is_hp (K10)
    cm._put_varint(b13_w, 210); b13_w.append(1)                      # laser_no_heat (K09)
    cm._put_varint(b13_w, 211); b13_w.append(1)                      # laser_overheat_boom (K09)
    cm._put_varint(b13_w, 212); b13_w.append(1)                      # hit_ammo_on (K10)
    cm._put_varint(b13_w, 213); cm._put_varint(b13_w, 1)             # hit_ammo_mode = kill_refill (K10)
    cm._put_varint(b13_w, 214); cm._put_f100(b13_w, 1.5)             # hit_ammo_mag (K10)
    cm._put_varint(b13_w, 215); b13_w.append(1)                      # marksman_on (K09)
    cm._put_varint(b13_w, 216); cm._put_f100(b13_w, 3.0)             # marksman_crit (K09)
    cm._put_varint(b13_w, 217); cm._put_f100(b13_w, 0.5)             # marksman_body (K09)
    cm._put_varint(b13_w, 218); b13_w.append(1)                      # reload_surprise (K10)
    _, dec_w = cm.decode_code(_wrap_raw_body_as_h1(b13_w))
    dmw = dec_w.get("mods") or {}
    check(
        dmw.get("reload_waste_mag") is True and approx(dmw.get("last_round_mult", 0), 5.0)
        and approx(dmw.get("backstab_mult", 0), 2.0) and dmw.get("heal_bullets") is True
        and dmw.get("ammo_is_hp") is True and dmw.get("laser_no_heat") is True
        and dmw.get("laser_overheat_boom") is True and dmw.get("hit_ammo_on") is True
        and dmw.get("hit_ammo_mode") == "kill_refill" and approx(dmw.get("hit_ammo_mag", 0), 1.5)
        and dmw.get("marksman_on") is True and approx(dmw.get("marksman_crit", 0), 3.0)
        and approx(dmw.get("marksman_body", -1), 0.5) and dmw.get("reload_surprise") is True,
        f"legacy v13 code decodes all 14 K07/K09/K10 migrated fields intact: {dmw}",
    )

    # 批次 3 老字段超出 values 档位 -> snap 到最近档
    b13_woob = bytearray()
    cm._put_varint(b13_woob, 1 << 13)
    cm._put_varint(b13_woob, 7)
    cm._put_varint(b13_woob, 206); cm._put_f100(b13_woob, 99.0)      # -> 10.0
    cm._put_varint(b13_woob, 207); cm._put_f100(b13_woob, 2.02)      # -> 2.0
    cm._put_varint(b13_woob, 212); b13_woob.append(1)
    cm._put_varint(b13_woob, 214); cm._put_f100(b13_woob, 9.0)       # -> 2.0
    cm._put_varint(b13_woob, 215); b13_woob.append(1)
    cm._put_varint(b13_woob, 216); cm._put_f100(b13_woob, 9.0)       # -> 5.0
    cm._put_varint(b13_woob, 217); cm._put_f100(b13_woob, 1.5)       # -> 1.0
    _, dec_woob = cm.decode_code(_wrap_raw_body_as_h1(b13_woob))
    dmwo = dec_woob.get("mods") or {}
    check(
        approx(dmwo.get("last_round_mult", 0), 10.0)
        and approx(dmwo.get("backstab_mult", 0), 2.0)
        and approx(dmwo.get("hit_ammo_mag", 0), 2.0)
        and approx(dmwo.get("marksman_crit", 0), 5.0)
        and approx(dmwo.get("marksman_body", -1), 1.0),
        f"batch3 legacy oob values snap cleanly: {dmwo}",
    )

    # 换弹惊喜 + 打空换枪同开 -> info 提示
    typed_swap = mr.detect_conflicts_typed({"reload_surprise": True, "k10_empty_swap_on": True})
    check(
        any(lvl == "info" and "打空时只换一次" in msg for lvl, msg in typed_swap),
        f"reload_surprise + k10_empty_swap_on emits info tip: {typed_swap}",
    )

    # 批次 4 旧卡搬家检查：四张旧卡整张删除，strat 仅保留新增的 better_gear_balance 卡，vehicle 无老卡片
    for removed_card in ("strat_input_chaos", "strat_drop_chaos", "vehicle_starter", "turret_drone_mine"):
        check(removed_card not in mr.CARD_BY_ID, f"{removed_card} removed from FEATURE_CARDS")
    check([c["id"] for c in mr.CARDS_BY_CAT["strat"]] == ["better_gear_balance"] and mr.CARDS_BY_CAT["vehicle"] == [],
          f"strat only has better_gear_balance and vehicle has no legacy FEATURE_CARDS: strat={[c['id'] for c in mr.CARDS_BY_CAT['strat']]}, vehicle={mr.CARDS_BY_CAT['vehicle']}")

    # 19 个老字段归属 K12 / K13 / K14 / K15 且 legacy=True，原 team 作用域保留
    for pid, want_ctl in (
        (300, "K12"), (301, "K12"), (302, "K12"),
        (303, "K13"), (304, "K13"), (305, "K13"), (306, "K13"),
        (307, "K13"), (308, "K13"), (309, "K13"), (310, "K13"), (311, "K13"),
        (350, "K14"), (351, "K14"), (352, "K14"), (353, "K14"),
        (354, "K15"), (355, "K15"), (356, "K15"),
    ):
        meta = mr.PARAM_BY_ID[pid]
        check(meta.get("control_id") == want_ctl and meta.get("legacy") is True,
              f"legacy pid {pid} ({meta['key']}) belongs to {want_ctl} with legacy=True")
    for team_k in ("drop_on", "drop_interval", "drop_pool", "emp_on", "emp_interval", "starter_veh", "veh_regen", "free_drone"):
        check(mr.PARAM_BY_KEY[team_k]["scope"] == "team", f"legacy {team_k} keeps team scope override")

    # K13 env 标签、K14 0.15 步长与只有一辆车 apc、K15 原版默认值及 turret_mode rogue 不可用保护
    check("has_patrols" in (next(p for p in mc.CONTROL_BY_ID["K13"]["presets"] if p["id"] == "silent_beacon").get("env") or ()) and not mc.CONTROL_BY_ID["K13"].get("env"), "K13 silent_beacon preset (only) has has_patrols env tag")
    check(approx(mc.snap(mr.PARAM_BY_KEY["k14_seat_time"], 0.15), 0.15), "k14_seat_time snaps 0.15 exactly")
    check(mr.PARAM_BY_KEY["k15_tesla_bolts"]["default"] == 3, "k15_tesla_bolts default=3 (max vanilla)")
    check(mr.PARAM_BY_KEY["k15_heal_links"]["default"] == 1, "k15_heal_links default=1 (vanilla Angel)")
    check(1314 not in mr.PARAM_BY_ID and "k15_drone_radius" not in mr.PARAM_BY_KEY,
          "E091 k15_drone_radius (pid 1314) removed and pid reserved")
    pr_dr = next(p for p in mc.CONTROL_BY_ID["K15"]["presets"] if p["id"] == "drone_perpetual")
    check(pr_dr["values"] == {"k15_drone_dock": 2}, f"K15 drone_perpetual preset only sets k15_drone_dock: {pr_dr}")
    check([o[0] for o in mr.PARAM_BY_KEY["turret_mode"]["opts"]] == ["vanilla", "safe"],
          "turret_mode rogue option removed (only vanilla/safe remain)")
    pr_u = next(p for p in mc.CONTROL_BY_ID["K14"]["presets"] if p["id"] == "only_one_vehicle")
    check(pr_u["values"].get("starter_veh") == "apc", f"K14 only_one_vehicle preset uses starter_veh=apc: {pr_u}")

    # show_if 隐藏 drop_interval/drop_pool/emp_interval
    d_hide = mr.mods_diff({"drop_on": False, "drop_interval": 10, "drop_pool": "mixed", "emp_on": False, "emp_interval": 25})
    check(not any(k in d_hide for k in ("drop_interval", "drop_pool", "emp_interval")),
          f"show_if hides drop/emp children when off: {d_hide}")

    # 批次 4 纯第 13 节老格式码含全部 19 个老字段 300..311, 350..356 -> 解码后值不变
    b13_b4 = bytearray()
    cm._put_varint(b13_b4, 1 << 13)
    cm._put_varint(b13_b4, 19)
    cm._put_varint(b13_b4, 300); b13_b4.append(1)                      # strat_move_input
    cm._put_varint(b13_b4, 301); b13_b4.append(1)                      # strat_scramble
    cm._put_varint(b13_b4, 302); cm._put_varint(b13_b4, 2)             # strat_mistake = boom
    cm._put_varint(b13_b4, 303); b13_b4.append(1)                      # hellpod_boom
    cm._put_varint(b13_b4, 304); cm._put_varint(b13_b4, 16)            # strat_scatter
    cm._put_varint(b13_b4, 305); cm._put_varint(b13_b4, 60)            # strat_roulette_sec
    cm._put_varint(b13_b4, 306); cm._put_varint(b13_b4, 3)             # jammer_aura = both
    cm._put_varint(b13_b4, 307); b13_b4.append(1)                      # drop_on
    cm._put_varint(b13_b4, 308); cm._put_varint(b13_b4, 15)            # drop_interval
    cm._put_varint(b13_b4, 309); cm._put_varint(b13_b4, 3)             # drop_pool = mixed
    cm._put_varint(b13_b4, 310); b13_b4.append(1)                      # emp_on
    cm._put_varint(b13_b4, 311); cm._put_varint(b13_b4, 40)            # emp_interval
    cm._put_varint(b13_b4, 350); cm._put_varint(b13_b4, 4)             # starter_veh = apc
    cm._put_varint(b13_b4, 351); cm._put_f100(b13_b4, 1.75)            # veh_speed_mult
    cm._put_varint(b13_b4, 352); b13_b4.append(1)                      # veh_regen
    cm._put_varint(b13_b4, 353); b13_b4.append(1)                      # veh_inf_ammo
    cm._put_varint(b13_b4, 354); cm._put_varint(b13_b4, 1)             # turret_mode = safe
    cm._put_varint(b13_b4, 355); cm._put_varint(b13_b4, 2)             # free_drone = angel
    cm._put_varint(b13_b4, 356); b13_b4.append(1)                      # mine_safe
    _, dec_b4 = cm.decode_code(_wrap_raw_body_as_h1(b13_b4))
    dmb4 = dec_b4.get("mods") or {}
    check(
        dmb4.get("strat_move_input") is True and dmb4.get("strat_scramble") is True
        and dmb4.get("strat_mistake") == "boom" and dmb4.get("hellpod_boom") is True
        and dmb4.get("strat_scatter") == 16 and dmb4.get("strat_roulette_sec") == 60
        and dmb4.get("jammer_aura") == "both" and dmb4.get("drop_on") is True
        and dmb4.get("drop_interval") == 15 and dmb4.get("drop_pool") == "mixed"
        and dmb4.get("emp_on") is True and dmb4.get("emp_interval") == 40
        and dmb4.get("starter_veh") == "apc" and approx(dmb4.get("veh_speed_mult", 0), 1.75)
        and dmb4.get("veh_regen") is True and dmb4.get("veh_inf_ammo") is True
        and dmb4.get("turret_mode") == "safe" and dmb4.get("free_drone") == "angel"
        and dmb4.get("mine_safe") is True,
        f"legacy v13 code decodes all 19 K12..K15 migrated fields intact: {dmb4}",
    )

    # 批次 4 老字段超出 values 档位 -> snap 到最近档
    b13_b4_oob = bytearray()
    cm._put_varint(b13_b4_oob, 1 << 13)
    cm._put_varint(b13_b4_oob, 7)
    cm._put_varint(b13_b4_oob, 304); cm._put_varint(b13_b4_oob, 99)    # -> 25
    cm._put_varint(b13_b4_oob, 305); cm._put_varint(b13_b4_oob, 10)    # -> 0 (default, dropped)
    cm._put_varint(b13_b4_oob, 307); b13_b4_oob.append(1)
    cm._put_varint(b13_b4_oob, 308); cm._put_varint(b13_b4_oob, 99)    # -> 45
    cm._put_varint(b13_b4_oob, 310); b13_b4_oob.append(1)
    cm._put_varint(b13_b4_oob, 311); cm._put_varint(b13_b4_oob, 10)    # -> 25
    cm._put_varint(b13_b4_oob, 351); cm._put_f100(b13_b4_oob, 9.9)     # -> 2.5
    _, dec_b4_oob = cm.decode_code(_wrap_raw_body_as_h1(b13_b4_oob))
    dmb4o = dec_b4_oob.get("mods") or {}
    check(
        dmb4o.get("strat_scatter") == 25 and "strat_roulette_sec" not in dmb4o
        and dmb4o.get("drop_interval") == 45 and dmb4o.get("emp_interval") == 25
        and approx(dmb4o.get("veh_speed_mult", 0), 2.5),
        f"batch4 legacy oob values snap cleanly: {dmb4o}",
    )

    # 盲盒空投 + 战备轮盘同开 -> info 提示
    typed_blind = mr.detect_conflicts_typed({"k13_blind_pct": 50, "strat_roulette_sec": 60})
    check(
        any(lvl == "info" and "随机组合时只会抽一个" in msg for lvl, msg in typed_blind),
        f"k13_blind_pct + strat_roulette_sec emits info tip: {typed_blind}",
    )

    # 批次 5 旧卡搬家检查：enemy_mutations / enemy_death_chaos 整张删除，enemy 分类不再有老卡片
    for removed_card in ("enemy_mutations", "enemy_death_chaos"):
        check(removed_card not in mr.CARD_BY_ID, f"{removed_card} removed from FEATURE_CARDS")
    check([c["id"] for c in mr.CARDS_BY_CAT["enemy"]] == ["better_enemy_balance"],
          f"enemy category only has better_enemy_balance: {[c['id'] for c in mr.CARDS_BY_CAT['enemy']]}")
    check([c["id"] for c in mr.CONTROLS_BY_CAT["enemy"]] == ["K16", "K17", "K18"],
          f"enemy category controls are K16/K17/K18: {[c['id'] for c in mr.CONTROLS_BY_CAT['enemy']]}")

    # 老字段归属 K17 且 legacy=True，402/406 已在批次 7 收尾彻底删除并进入 RETIRED_PARAMS
    k17_fmap = {f["key"]: f for f in mc.CONTROL_BY_ID["K17"]["fields"]}
    for pid, want_grp in (
        (400, "体型与异变"), (401, "体型与异变"),
        (403, "体型与异变"),
        (404, "尸爆、分裂与密集"), (405, "尸爆、分裂与密集"),
        (407, "尸爆、分裂与密集"),
    ):
        meta = mr.PARAM_BY_ID[pid]
        check(meta.get("control_id") == "K17" and meta.get("legacy") is True,
              f"legacy pid {pid} ({meta['key']}) belongs to K17 with legacy=True")
        check(k17_fmap[meta["key"]].get("group") == want_grp,
              f"legacy pid {pid} ({meta['key']}) in K17 group {want_grp!r}")
    for team_k in ("corpse_boom", "death_split", "enemy_dense"):
        check(mr.PARAM_BY_KEY[team_k]["scope"] == "team", f"legacy {team_k} keeps team scope override")
    check(402 not in mr.PARAM_BY_ID and 406 not in mr.PARAM_BY_ID
          and mr.RETIRED_PARAMS.get(402) == "enum" and mr.RETIRED_PARAMS.get(406) == "bool",
          "402 enemy_cloak and 406 perma_aggro permanently retired")

    # 批次 5 原版默认值与 env/race 标签校验（1604 已在批次 6 正式启用为 k16_spawn_mult）
    m1604 = mr.PARAM_BY_ID.get(1604)
    check(
        m1604 is not None and m1604["key"] == "k16_spawn_mult" and m1604.get("control_id") == "K16"
        and m1604.get("scope") == "team" and approx(m1604["default"], 1.0) and m1604.get("range") == (0.5, 3.0, 0.05),
        f"pid 1604 k16_spawn_mult registered in K16 with team scope: {m1604}",
    )
    pr_paper = next((p for p in mc.CONTROL_BY_ID["K16"]["presets"] if p["id"] == "paper_enemies"), None)
    check(
        pr_paper is not None and pr_paper["values"] == {"k16_hp_mult": 0.5, "k16_spawn_mult": 2.0},
        f"K16 paper_enemies (#179) preset present: {pr_paper}",
    )
    check(mr.PARAM_BY_KEY["k18_impaler_n"]["default"] == 3, "k18_impaler_n default=3 (vanilla burrow_num_tentacles)")
    check(mr.PARAM_BY_KEY["k18_ifv_cd"]["default"] == 15, "k18_ifv_cd default=15 (vanilla spawn_group_cooldown)")
    check(mc.snap(mr.PARAM_BY_KEY["k17_revenge_radius"], 15) == 15, "k17_revenge_radius aligns 15m exactly")
    check(all(any(e.startswith("race:") for e in (p.get("env") or ())) for p in mc.CONTROL_BY_ID["K18"]["presets"]),
          "all K18 presets carry race:* env tags")
    pr_illum = next(p for p in mc.CONTROL_BY_ID["K16"]["presets"] if p["id"] == "illuminate_fast_shield")
    check("race:illuminates" in (pr_illum.get("env") or ()), "K16 illuminate_fast_shield has race:illuminates env tag")
    pr_bcall = next(p for p in mc.CONTROL_BY_ID["K17"]["presets"] if p["id"] == "boss_summon")
    check("has_boss" in (pr_bcall.get("env") or ()), "K17 boss_summon has has_boss env tag")

    # K16/K17/K18 show_if 隐藏子参数
    d_b5_hide = mr.mods_diff({
        "k16_armor_mode": "vanilla", "k16_armor_add": 40,
        "k16_vshield": 0, "k16_vshield_scope": "all", "k16_vshield_delay": 7,
        "k16_regen_pct": 0, "k16_regen_delay": 10,
        "k16_enchant": "none", "k16_enchant_pct": 50,
        "k16_light_slow": 0, "k16_light_scope": "all",
        "k17_frenzy_every": 0, "k17_frenzy_dur": 15, "k17_frenzy_speed": 1.8,
        "k17_revenge": "off", "k17_revenge_radius": 18, "k17_revenge_boost": 80, "k17_revenge_dur": 12,
        "k17_aura": "off", "k17_aura_radius": 14, "k17_aura_power": 70, "k17_aura_ring_on": False,
        "k17_champ_pct": 0, "k17_champ_hp": 7, "k17_champ_scale": 1.6, "k17_champ_loot_on": False,
        "k17_affix_n": 0, "k17_affix_regen_on": False, "k17_affix_thorns_pct": 40,
        "k17_boss_call": "off", "k17_boss_call_n": 10,
        "k18_tripod_tp_on": False, "k18_tripod_tp_cd": 12,
    })
    check(d_b5_hide == {}, f"K16..K18 show_if hides all inactive children: {d_b5_hide}")

    # 批次 5 纯第 13 节老格式码含全部 8 个老字段 400..407 -> 解码后值不变、归属 K17
    b13_b5 = bytearray()
    cm._put_varint(b13_b5, 1 << 13)
    cm._put_varint(b13_b5, 8)
    cm._put_varint(b13_b5, 400); cm._put_f100(b13_b5, 1.75)             # enemy_scale
    cm._put_varint(b13_b5, 401); b13_b5.append(1)                       # enemy_grow_hit
    cm._put_varint(b13_b5, 402); cm._put_varint(b13_b5, 1)              # enemy_cloak = elites
    cm._put_varint(b13_b5, 403); cm._put_varint(b13_b5, 35)             # enemy_blink_pct
    cm._put_varint(b13_b5, 404); cm._put_varint(b13_b5, 2)              # corpse_boom = heavy
    cm._put_varint(b13_b5, 405); cm._put_varint(b13_b5, 4)              # death_split
    cm._put_varint(b13_b5, 406); b13_b5.append(1)                       # perma_aggro
    cm._put_varint(b13_b5, 407); b13_b5.append(1)                       # enemy_dense
    _, dec_b5 = cm.decode_code(_wrap_raw_body_as_h1(b13_b5))
    dmb5 = dec_b5.get("mods") or {}
    check(
        approx(dmb5.get("enemy_scale", 0), 1.75) and dmb5.get("enemy_grow_hit") is True
        and "enemy_cloak" not in dmb5 and dmb5.get("enemy_blink_pct") == 35
        and dmb5.get("corpse_boom") == "heavy" and dmb5.get("death_split") == 4
        and "perma_aggro" not in dmb5 and dmb5.get("enemy_dense") is True,
        f"legacy v13 code skips retired 402/406 and decodes remaining 6 K17 fields intact: {dmb5}",
    )

    # 批次 5 老字段超出 values 档位 -> snap 到最近档
    b13_b5_oob = bytearray()
    cm._put_varint(b13_b5_oob, 1 << 13)
    cm._put_varint(b13_b5_oob, 3)
    cm._put_varint(b13_b5_oob, 400); cm._put_f100(b13_b5_oob, 9.0)      # -> 2.5
    cm._put_varint(b13_b5_oob, 403); cm._put_varint(b13_b5_oob, 22)     # -> 20
    cm._put_varint(b13_b5_oob, 405); cm._put_varint(b13_b5_oob, 99)     # -> 6
    _, dec_b5_oob = cm.decode_code(_wrap_raw_body_as_h1(b13_b5_oob))
    dmb5o = dec_b5_oob.get("mods") or {}
    check(
        approx(dmb5o.get("enemy_scale", 0), 2.5) and dmb5o.get("enemy_blink_pct") == 20 and dmb5o.get("death_split") == 6,
        f"batch5 legacy oob values snap cleanly: {dmb5o}",
    )

    # 批次 6 旧卡搬家检查：obj_garrison / mission_pacing 整张删除，boss_invasion_pro 保留，spawn 分类控件为 K19..K22
    for removed_card in ("obj_garrison", "mission_pacing"):
        check(removed_card not in mr.CARD_BY_ID, f"{removed_card} removed from FEATURE_CARDS")
    check("boss_invasion_pro" in mr.CARD_BY_ID, "boss_invasion_pro preserved in FEATURE_CARDS")
    check([c["id"] for c in mr.CARDS_BY_CAT["spawn"]] == ["boss_invasion_pro", "multi_race_mix"],
          f"spawn category keeps boss_invasion_pro + multi_race_mix cards: {[c['id'] for c in mr.CARDS_BY_CAT['spawn']]}")
    check([c["id"] for c in mr.CONTROLS_BY_CAT["spawn"]] == ["K19", "K20", "K21", "K22"],
          f"spawn category controls are K19/K20/K21/K22: {[c['id'] for c in mr.CONTROLS_BY_CAT['spawn']]}")

    # 老字段 500..503 / 513..519 归属 K19 / K20 / K21 对应分组且 legacy=True，原作用域保留
    fmap_k19 = {f["key"]: f for f in mc.CONTROL_BY_ID["K19"]["fields"]}
    fmap_k20 = {f["key"]: f for f in mc.CONTROL_BY_ID["K20"]["fields"]}
    fmap_k21 = {f["key"]: f for f in mc.CONTROL_BY_ID["K21"]["fields"]}
    for pid, want_ctl, want_grp, fmap_ref, want_scope in (
        (515, "K19", "巡逻与警报节奏", fmap_k19, "team"),
        (516, "K19", "巡逻与警报节奏", fmap_k19, "team"),
        (517, "K19", "巡逻与警报节奏", fmap_k19, "team"),
        (518, "K19", "巡逻与警报节奏", fmap_k19, "team"),
        (500, "K19", "任务点驻军", fmap_k19, "team"),
        (501, "K19", "任务点驻军", fmap_k19, "team"),
        (502, "K19", "任务点驻军", fmap_k19, "team"),
        (503, "K19", "任务点驻军", fmap_k19, "team"),
        (514, "K20", "防守与占点", fmap_k20, "team"),
        (513, "K21", "撤离倒计时与守圈", fmap_k21, "team"),
        (519, "K21", "解锁撤离的条件", fmap_k21, "self"),
    ):
        meta = mr.PARAM_BY_ID[pid]
        check(meta.get("control_id") == want_ctl and meta.get("legacy") is True,
              f"legacy pid {pid} ({meta['key']}) belongs to {want_ctl} with legacy=True")
        check(fmap_ref[meta["key"]].get("group") == want_grp,
              f"legacy pid {pid} ({meta['key']}) in {want_ctl} group {want_grp!r}")
        check(meta.get("scope") == want_scope, f"legacy pid {pid} ({meta['key']}) keeps scope={want_scope}")

    # 批次 6 保留号未被占用，不做预设未加入，原版默认值核对
    for rpid, rdesc in ((1398, "E129 tri-faction"), (1403, "E141 sequential"), (1424, "K21 true boss"), (1444, "E159 ff red card")):
        check(rpid not in mr.PARAM_BY_ID, f"reserved pid {rpid} ({rdesc}) stays unused")
    check(all(p.get("src") != "#181" for p in mc.CONTROL_BY_ID["K19"]["presets"]), "K19 excludes #181 tri-faction preset")
    check(all(p.get("src") != "#203" for p in mc.CONTROL_BY_ID["K20"]["presets"]), "K20 excludes #203 sequential preset")
    check(all(p.get("src") != "#293" for p in mc.CONTROL_BY_ID["K22"]["presets"]), "K22 excludes #293 ff red card preset")
    check(mc.PID_EXT_RANGES.get("K19") == (1640, 1649), f"PID_EXT_RANGES registers K19 1640..1649: {mc.PID_EXT_RANGES}")
    check(mr.PARAM_BY_KEY["k21_zone_r"]["default"] == 25 and mr.PARAM_BY_KEY["k21_zone_grace"]["default"] == 8,
          "K21 zone_r=25 and zone_grace=8 match vanilla extract_beacon_info")
    check(mr.PARAM_BY_KEY["k21_board_window"]["default"] == 20, "K21 board_window=20 matches vanilla abandon_timer")
    check(mr.PARAM_BY_KEY["k22_death_limit"]["default"] == -1 and mr.PARAM_BY_KEY["k22_hit_limit"]["default"] == -1,
          "K22 death_limit and hit_limit default to -1 (unlimited)")

    # 单位格式化 min / hp_s
    check(mr.format_param_value(mr.PARAM_BY_KEY["k19_escalate"], 3) == "3 分钟", "format min 3 -> 3 分钟")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k20_obj_regen"], 10) == "10 HP/s", "format hp_s 10 -> 10 HP/s")

    # 502 opts 末尾追加 elite 不影响前 4 个老序号；501 含 1/2；513/514 新档位
    opts502 = [o[0] for o in mr.PARAM_BY_ID[502]["opts"]]
    check(opts502 == ["mixed", "heavy", "rush", "boss", "elite"], f"pid 502 opts appended elite at end: {opts502}")
    check(mr.PARAM_BY_ID[501]["values"][:3] == [1, 2, 4], f"pid 501 values start with [1, 2, 4]: {mr.PARAM_BY_ID[501]['values']}")
    check(mr.PARAM_BY_ID[513]["values"] == list(range(15, 241, 15)), "pid 513 extract_time values 15..240 step 15")
    check(mr.PARAM_BY_ID[514]["range"] == (0.25, 3.0, 0.05), "pid 514 obj_hold_speed 0.25..3.0 step 0.05")

    # 纯第 13 节老格式码含全部 11 个老字段 500..503, 513..519 -> 解码后值不变
    b13_b6 = bytearray()
    cm._put_varint(b13_b6, 1 << 13)
    cm._put_varint(b13_b6, 11)
    cm._put_varint(b13_b6, 500); cm._put_varint(b13_b6, 1)              # garrison_mode = approach
    cm._put_varint(b13_b6, 501); cm._put_varint(b13_b6, 16)             # garrison_count = 16
    cm._put_varint(b13_b6, 502); cm._put_varint(b13_b6, 2)              # garrison_style = rush
    cm._put_varint(b13_b6, 503); cm._put_varint(b13_b6, 36)             # garrison_radius = 36
    cm._put_varint(b13_b6, 513); cm._put_varint(b13_b6, 150)            # extract_time = 150
    cm._put_varint(b13_b6, 514); cm._put_f100(b13_b6, 0.5)              # obj_hold_speed = 0.5
    cm._put_varint(b13_b6, 515); cm._put_f100(b13_b6, 0.5)              # patrol_freq = 0.5
    cm._put_varint(b13_b6, 516); cm._put_f100(b13_b6, 2.0)              # patrol_max = 2.0
    cm._put_varint(b13_b6, 517); cm._put_f100(b13_b6, 0.75)             # wave_speed = 0.75
    cm._put_varint(b13_b6, 518); cm._put_varint(b13_b6, 120)            # despawn_dist = 120
    cm._put_varint(b13_b6, 519); b13_b6.append(1)                       # sample_reveal = True
    _, dec_b6 = cm.decode_code(_wrap_raw_body_as_h1(b13_b6))
    dmb6 = dec_b6.get("mods") or {}
    check(
        dmb6.get("garrison_mode") == "approach" and dmb6.get("garrison_count") == 16
        and dmb6.get("garrison_style") == "rush" and dmb6.get("garrison_radius") == 36
        and dmb6.get("extract_time") == 150 and approx(dmb6.get("obj_hold_speed", 0), 0.5)
        and approx(dmb6.get("patrol_freq", 0), 0.5) and approx(dmb6.get("patrol_max", 0), 2.0)
        and approx(dmb6.get("wave_speed", 0), 0.75) and dmb6.get("despawn_dist") == 120
        and dmb6.get("sample_reveal") is True,
        f"legacy v13 code decodes all 11 K19..K21 migrated fields intact: {dmb6}",
    )

    # 502=elite、501=1、513=75、514=0.25 编解码往返
    new_leg_pl = cm.normalize_payload({
        "mods": {
            "garrison_mode": "approach", "garrison_count": 1, "garrison_style": "elite",
            "extract_time": 75, "obj_hold_speed": 0.25,
        }
    })
    for fmt in ("short", "digits"):
        c_nl = cm.encode_code(new_leg_pl, None, fmt=fmt, include_meta=False)
        _, d_nl = cm.decode_code(c_nl)
        check(d_nl == new_leg_pl, f"502=elite / 501=1 / 513=75 / 514=0.25 roundtrip ({fmt}): {d_nl}")

    # K19..K22 show_if 隐藏子参数（含 K21 免撤离折叠其余全部分组）
    d_b6_hide = mr.mods_diff({
        "k19_escalate": 0, "k19_escalate_cap": 32,
        "k19_pool": "vanilla", "k19_pool_scope": "all",
        "garrison_mode": "off", "garrison_count": 1, "garrison_style": "elite", "garrison_radius": 48,
        "k20_code_mult": 1.0, "k20_code_sweep_exempt_on": False,
        "k20_carry_shock_on": False, "k20_carry_shock_r": 8,
        "k20_wild_mines": 0, "k20_wild_mine_ff_on": False,
        "k20_flee_on": False, "k20_flee_speed": 2.0, "k20_flee_guards": 6,
        "k22_hit_limit": -1, "k22_hit_shield_on": True, "k22_hit_debounce": 2.0,
    })
    check(d_b6_hide == {}, f"K19..K22 show_if hides all inactive children: {d_b6_hide}")

    d_k21_iw = mr.mods_diff({
        "k21_instant_win_on": True,
        "k21_need_samples": 10, "sample_reveal": True, "k21_need_kills": 200,
        "k21_boss_mode": "both", "extract_time": 180, "k21_zone_r": 12, "k21_zone_grace": 4,
        "k21_board_window": 5, "k21_all_aboard_on": True, "k21_ext_wave": 0.5, "k21_ext_assault_on": True,
    })
    check(d_k21_iw == {"k21_instant_win_on": True}, f"K21 instant_win_on folds all other K21 fields: {d_k21_iw}")

    # K22 限时 + world 708 / K22 0死 + K17 成长 / K21 杀敌 > K22 杀敌红线 / K21 全员登机 + K22 红线桶
    t_b6_c1 = mr.detect_conflicts_typed({"k22_time_limit": 10, "mission_limit_min": 10})
    check(any(lvl == "info" and "全局限时核爆" in msg for lvl, msg in t_b6_c1), f"K22 time_limit + 708 emits info: {t_b6_c1}")
    t_b6_c2 = mr.detect_conflicts_typed({"k22_death_limit": 0, "k17_grow_hp": 15})
    check(any(lvl == "info" and "死一次怪强一点" in msg for lvl, msg in t_b6_c2), f"K22 0-death + K17 growth emits info: {t_b6_c2}")
    t_b6_c3 = mr.detect_conflicts_typed({"k22_kill_limit": 30, "k21_need_kills": 150})
    check(any(lvl == "error" and "冲突" in msg for lvl, msg in t_b6_c3), f"K21 need_kills > K22 kill_limit emits error: {t_b6_c3}")
    t_b6_c4 = mr.detect_conflicts_typed({"k21_all_aboard_on": True, "k22_death_limit": 0})
    check(any(lvl == "warn" and "硬性判负红线" in msg for lvl, msg in t_b6_c4), f"K21 all_aboard + K22 triggers strict_fail_cond bucket: {t_b6_c4}")

    # random_gameplay 里 501 / 513 / 514 全部对齐新档位
    from pages import random_gameplay as rg
    for om in rg.OFFICIAL_MODES:
        om_m = (om.get("payload") or {}).get("mods") or {}
        for lk in ("garrison_count", "extract_time", "obj_hold_speed"):
            if lk in om_m:
                check(mc._val_equal(mr.PARAM_BY_KEY[lk], mc.snap(mr.PARAM_BY_KEY[lk], om_m[lk]), om_m[lk]),
                      f"random_gameplay official mode {om['name']} {lk}={om_m[lk]} aligned")
    for atom_pool in (rg._ATOMS_FUN, rg._ATOMS_HARDCORE, rg._ATOMS_ROGUELIKE):
        for albl, apatch, _r, _g in atom_pool:
            for lk in ("garrison_count", "extract_time", "obj_hold_speed"):
                if lk in apatch:
                    check(mc._val_equal(mr.PARAM_BY_KEY[lk], mc.snap(mr.PARAM_BY_KEY[lk], apatch[lk]), apatch[lk]),
                          f"random_gameplay atom {albl} {lk}={apatch[lk]} aligned")

    # K08 卡壳两个字段文案已按新规矩更新且 pid / key / range 不变
    k08_fmap = {f["key"]: f for f in mc.CONTROL_BY_ID["K08"]["fields"]}
    f_jc, f_jd = k08_fmap["k08_jam_chance"], k08_fmap["k08_jam_dur"]
    check(
        f_jc["pid"] == 1169 and f_jc["range"] == (0.0, 15.0, 0.5) and "按一下换弹键才能排除" in f_jc["help"],
        f"K08 k08_jam_chance updated help & kept pid/range: {f_jc}",
    )
    check(
        f_jd["pid"] == 1170 and f_jd["range"] == (0.3, 1.5, 0.1)
        and f_jd["label"] == "按换弹键后排障耗时" and "卡壳以后按换弹键" in f_jd["help"],
        f"K08 k08_jam_dur updated label/help & kept pid/range: {f_jd}",
    )


def test_fold_all_players_bindings():
    # 1) 四种效果各自并入 K01
    for eff, kkey, bval, want in (
        ("hp_mult", "k01_hp_mult", 2.0, 2.0),
        ("dmg_mult", "k01_dmg_out", 1.5, 1.5),
        ("dmg_taken", "k01_dmg_in", 0.5, 0.5),
        ("speed_mult", "k01_move", 1.25, 1.25),
    ):
        m2, b2, notes = mr.fold_all_players_bindings({}, [{"target": "all_players", "effect": eff, "val": bval}])
        check(approx(m2.get(kkey, 0), want) and b2 == [] and len(notes) == 1,
              f"fold all_players.{eff}={bval} -> {kkey}={want}, got m2={m2}, b2={b2}")

    # 2) 与已有 K01 值连乘 + 多条同效果连乘
    m2, b2, _ = mr.fold_all_players_bindings(
        {"k01_hp_mult": 1.5},
        [
            {"target": "all_players", "effect": "hp_mult", "val": 2.0},
            {"target": "all_players", "effect": "hp_mult", "val": 1.5},
        ],
    )
    check(approx(m2.get("k01_hp_mult", 0), 4.5) and b2 == [], f"chained fold 1.5*2.0*1.5=4.5, got {m2}")

    # 3) 超范围钳制：10x hp -> 5.0；0 dmg -> 0.25；2.0 speed -> 1.60
    m_cl, b_cl, _ = mr.fold_all_players_bindings(
        {},
        [
            {"target": "all_players", "effect": "hp_mult", "val": 10.0},
            {"target": "all_players", "effect": "dmg_mult", "val": 0.0},
            {"target": "all_players", "effect": "speed_mult", "val": 2.0},
        ],
    )
    check(
        approx(m_cl.get("k01_hp_mult", 0), 5.0)
        and approx(m_cl.get("k01_dmg_out", 0), 0.25)
        and approx(m_cl.get("k01_move", 0), 1.60)
        and b_cl == [],
        f"fold clamps out-of-range values to K01 range: {m_cl}",
    )

    # 4) 固定锁血模式下跳过血量合体、不改 K01
    m_fx, b_fx, notes_fx = mr.fold_all_players_bindings(
        {"k01_hp_mode": "fixed", "k01_hp_fixed": 1},
        [{"target": "all_players", "effect": "hp_mult", "val": 3.0}],
    )
    check(m_fx == {"k01_hp_mode": "fixed", "k01_hp_fixed": 1} and b_fx == [] and len(notes_fx) == 1,
          f"fixed hp mode skips all_players.hp_mult fold: {m_fx}, {b_fx}")

    # 5) 其他目标（VIP / 敌人）与全体潜兵其他效果（吸血/体型）全部保留
    kept_in = [
        {"target": "vip", "effect": "hp_mult", "val": 3.0},
        {"target": "all_enemies", "effect": "dmg_taken", "val": 2.0},
        {"target": "all_players", "effect": "vampire_pct", "val": 15},
        {"target": "all_players", "effect": "scale", "val": 1.8},
        {"target": "all_players", "effect": "dmg_mult", "val": 2.0},
    ]
    m_kp, b_kp, _ = mr.fold_all_players_bindings({}, kept_in)
    check(approx(m_kp.get("k01_dmg_out", 0), 2.0) and len(b_kp) == 4,
          f"non-folded bindings preserved intact: m={m_kp}, b={b_kp}")

    # 6) 拼一个含这 4 项的老第 15 节分享码 -> decode 后 bindings 无这 4 项、K01 有对应值、不报错
    b15 = bytearray()
    cm._put_varint(b15, 1 << 15)
    cm._put_varint(b15, 6)
    cm._put_varint(b15, 0); cm._put_varint(b15, 1); cm._put_f100(b15, 2.0)   # all_players hp_mult 2.0
    cm._put_varint(b15, 0); cm._put_varint(b15, 2); cm._put_f100(b15, 1.5)   # all_players dmg_mult 1.5
    cm._put_varint(b15, 0); cm._put_varint(b15, 3); cm._put_f100(b15, 0.75)  # all_players dmg_taken 0.75
    cm._put_varint(b15, 0); cm._put_varint(b15, 4); cm._put_f100(b15, 1.25)  # all_players speed_mult 1.25
    cm._put_varint(b15, 1); cm._put_varint(b15, 1); cm._put_f100(b15, 5.0)   # vip hp_mult 5.0 (保留)
    cm._put_varint(b15, 0); cm._put_varint(b15, 7); cm._put_varint(b15, 15)  # all_players vampire_pct 15 (保留)
    _, dec_fold = cm.decode_code(_wrap_raw_body_as_h1(b15))
    dm_f = dec_fold.get("mods") or {}
    bs_f = dec_fold.get("bindings") or []
    check(
        approx(dm_f.get("k01_hp_mult", 0), 2.0)
        and approx(dm_f.get("k01_dmg_out", 0), 1.5)
        and approx(dm_f.get("k01_dmg_in", 0), 0.75)
        and approx(dm_f.get("k01_move", 0), 1.25)
        and len(bs_f) == 2
        and all(not mr.is_bind_combo_forbidden(x["target"], x["effect"]) for x in bs_f),
        f"legacy v15 share code folds 4 all_players bindings into K01: {dec_fold}",
    )

    # 7) 批次 4：全体潜兵 · 战备冷却（cd_mult）并入 K12
    check(mr.is_bind_combo_forbidden("all_players", "cd_mult") is True,
          "is_bind_combo_forbidden blocks all_players.cd_mult")
    for allowed_tgt in ("vip", "guards", "host", "non_host", "potato", "juggernaut", "low_hp_player"):
        check(mr.is_bind_combo_forbidden(allowed_tgt, "cd_mult") is False,
              f"is_bind_combo_forbidden allows {allowed_tgt}.cd_mult")

    m_cd1, b_cd1, n_cd1 = mr.fold_all_players_bindings({}, [{"target": "all_players", "effect": "cd_mult", "val": 0.5}])
    check(approx(m_cd1.get("k12_cd_mult", 0), 0.5) and b_cd1 == [] and len(n_cd1) == 1,
          f"all_players cd_mult=0.5 -> k12_cd_mult=0.5: {m_cd1}, {b_cd1}")

    # K12 已有 0.5 + 全体潜兵 0.5 -> 0.25 吸到 0.2（step=0.1 下实测 snap(0.25)=0.2）
    m_cd2, b_cd2, _ = mr.fold_all_players_bindings(
        {"k12_cd_mult": 0.5},
        [{"target": "all_players", "effect": "cd_mult", "val": 0.5}],
    )
    check(approx(m_cd2.get("k12_cd_mult", 0), 0.2) and b_cd2 == [],
          f"k12_cd_mult 0.5 * all_players cd_mult 0.5 = 0.25 snaps to 0.2: {m_cd2}")

    # k12_cd_filter != all 时照样乘并保留 filter
    m_cdf, b_cdf, _ = mr.fold_all_players_bindings(
        {"k12_cd_mult": 0.5, "k12_cd_filter": "red"},
        [{"target": "all_players", "effect": "cd_mult", "val": 0.5}],
    )
    check(approx(m_cdf.get("k12_cd_mult", 0), 0.2) and m_cdf.get("k12_cd_filter") == "red" and b_cdf == [],
          f"cd_mult fold still multiplies when k12_cd_filter!=all: {m_cdf}")

    # 多条连乘超下限 / 超上限钳制
    m_cd_lo, b_cd_lo, n_cd_lo = mr.fold_all_players_bindings(
        {},
        [
            {"target": "all_players", "effect": "cd_mult", "val": 0.25},
            {"target": "all_players", "effect": "cd_mult", "val": 0.5},
        ],
    )
    check(approx(m_cd_lo.get("k12_cd_mult", 0), 0.2) and b_cd_lo == [] and any("下限" in s for s in n_cd_lo),
          f"all_players cd_mult underflow clamps to 0.2: {m_cd_lo}, {n_cd_lo}")
    m_cd_hi, b_cd_hi, n_cd_hi = mr.fold_all_players_bindings(
        {"k12_cd_mult": 2.0},
        [{"target": "all_players", "effect": "cd_mult", "val": 2.0}],
    )
    check(approx(m_cd_hi.get("k12_cd_mult", 0), 3.0) and b_cd_hi == [] and any("上限" in s for s in n_cd_hi),
          f"all_players cd_mult overflow clamps to 3.0: {m_cd_hi}, {n_cd_hi}")

    # VIP / 大魔王 / 护卫的 cd_mult 原样保留不动
    m_cdk, b_cdk, _ = mr.fold_all_players_bindings(
        {},
        [
            {"target": "vip", "effect": "cd_mult", "val": 0.5},
            {"target": "juggernaut", "effect": "cd_mult", "val": 0.5},
            {"target": "guards", "effect": "cd_mult", "val": 0.75},
        ],
    )
    check("k12_cd_mult" not in m_cdk and len(b_cdk) == 3,
          f"vip/juggernaut/guards cd_mult preserved untouched: m={m_cdk}, b={b_cdk}")

    # 老第 15 节分享码含 all_players.cd_mult=0.5 + vip.cd_mult=0.5 + juggernaut.cd_mult=0.5
    b15_cd = bytearray()
    cm._put_varint(b15_cd, 1 << 15)
    cm._put_varint(b15_cd, 3)
    cm._put_varint(b15_cd, 0); cm._put_varint(b15_cd, 11); cm._put_f100(b15_cd, 0.5)   # all_players cd_mult 0.5
    cm._put_varint(b15_cd, 1); cm._put_varint(b15_cd, 11); cm._put_f100(b15_cd, 0.5)   # vip cd_mult 0.5
    cm._put_varint(b15_cd, 6); cm._put_varint(b15_cd, 11); cm._put_f100(b15_cd, 0.5)   # juggernaut cd_mult 0.5
    _, dec_cd = cm.decode_code(_wrap_raw_body_as_h1(b15_cd))
    check(
        approx((dec_cd.get("mods") or {}).get("k12_cd_mult", 0), 0.5)
        and dec_cd.get("bindings") == [
            {"target": "vip", "effect": "cd_mult", "val": 0.5},
            {"target": "juggernaut", "effect": "cd_mult", "val": 0.5},
        ],
        f"legacy v15 code folds all_players.cd_mult into K12 while keeping vip/juggernaut: {dec_cd}",
    )

    # 8) 批次 5：全体敌军 hp_mult / scale / blink_pct 并入 K16 / K17
    for eff in ("hp_mult", "scale", "blink_pct"):
        check(mr.is_bind_combo_forbidden("all_enemies", eff) is True,
              f"is_bind_combo_forbidden blocks all_enemies.{eff}")
        check(mr.is_bind_combo_forbidden("heavy_enemies", eff) is False,
              f"is_bind_combo_forbidden allows heavy_enemies.{eff}")
    for allowed_eff in ("dmg_taken", "corpse_boom", "grow_on_hit", "cloak"):
        check(mr.is_bind_combo_forbidden("all_enemies", allowed_eff) is False,
              f"is_bind_combo_forbidden allows all_enemies.{allowed_eff}")

    # hp 2.0 -> K16 2.0；已有 1.5 + 2.0 -> 3.0；8.0 -> 钳 5.0 有 note；0.1 -> 钳 0.2 有 note
    m_eh1, b_eh1, n_eh1 = mr.fold_all_players_bindings({}, [{"target": "all_enemies", "effect": "hp_mult", "val": 2.0}])
    check(approx(m_eh1.get("k16_hp_mult", 0), 2.0) and b_eh1 == [] and len(n_eh1) == 1,
          f"all_enemies hp_mult=2.0 -> k16_hp_mult=2.0: {m_eh1}, {b_eh1}, {n_eh1}")

    m_eh2, b_eh2, _ = mr.fold_all_players_bindings(
        {"k16_hp_mult": 1.5}, [{"target": "all_enemies", "effect": "hp_mult", "val": 2.0}]
    )
    check(approx(m_eh2.get("k16_hp_mult", 0), 3.0) and b_eh2 == [],
          f"k16_hp_mult 1.5 * all_enemies 2.0 = 3.0: {m_eh2}")

    m_eh3, b_eh3, n_eh3 = mr.fold_all_players_bindings(
        {}, [{"target": "all_enemies", "effect": "hp_mult", "val": 8.0}]
    )
    check(approx(m_eh3.get("k16_hp_mult", 0), 5.0) and b_eh3 == [] and any("上限" in s for s in n_eh3),
          f"all_enemies hp_mult=8.0 clamps to 5.0 with note: {m_eh3}, {n_eh3}")

    m_eh4, b_eh4, n_eh4 = mr.fold_all_players_bindings(
        {}, [{"target": "all_enemies", "effect": "hp_mult", "val": 0.1}]
    )
    check(approx(m_eh4.get("k16_hp_mult", 0), 0.2) and b_eh4 == [] and any("下限" in s for s in n_eh4),
          f"all_enemies hp_mult=0.1 clamps to 0.2 with note: {m_eh4}, {n_eh4}")

    # scale 2.23 -> enemy_scale 吸到最近档 2.25（细化后 0.05 步进，2.2 精确保留）；blink 25 -> 精确保留 25（5% 步进）；已有 35 + 25 -> 保留 max=35；60 -> 钳 50 有 note
    m_es1, b_es1, n_es1 = mr.fold_all_players_bindings(
        {}, [{"target": "all_enemies", "effect": "scale", "val": 2.23}]
    )
    check(approx(m_es1.get("enemy_scale", 0), 2.25) and b_es1 == [] and len(n_es1) == 1,
          f"all_enemies scale=2.23 snaps to 2.25: {m_es1}, {n_es1}")

    m_eb1, b_eb1, n_eb1 = mr.fold_all_players_bindings(
        {}, [{"target": "all_enemies", "effect": "blink_pct", "val": 25}]
    )
    check(m_eb1.get("enemy_blink_pct") == 25 and b_eb1 == [] and len(n_eb1) == 1,
          f"all_enemies blink_pct=25 stays 25 on 5% grid: {m_eb1}, {n_eb1}")

    m_eb2, b_eb2, _ = mr.fold_all_players_bindings(
        {"enemy_blink_pct": 35}, [{"target": "all_enemies", "effect": "blink_pct", "val": 25}]
    )
    check(m_eb2.get("enemy_blink_pct") == 35 and b_eb2 == [],
          f"enemy_blink_pct max(35, 25) stays 35: {m_eb2}")

    m_eb3, b_eb3, n_eb3 = mr.fold_all_players_bindings(
        {}, [{"target": "all_enemies", "effect": "blink_pct", "val": 60}]
    )
    check(m_eb3.get("enemy_blink_pct") == 50 and b_eb3 == [] and any("上限" in s for s in n_eb3),
          f"all_enemies blink_pct=60 clamps to 50 with note: {m_eb3}, {n_eb3}")

    # 重甲目标同名项 & 全体敌军其他项保留不动
    m_ek, b_ek, _ = mr.fold_all_players_bindings(
        {},
        [
            {"target": "heavy_enemies", "effect": "hp_mult", "val": 3.0},
            {"target": "heavy_enemies", "effect": "scale", "val": 2.2},
            {"target": "heavy_enemies", "effect": "blink_pct", "val": 25},
            {"target": "all_enemies", "effect": "dmg_taken", "val": 2.0},
            {"target": "all_enemies", "effect": "corpse_boom", "val": 700},
            {"target": "all_enemies", "effect": "grow_on_hit", "val": 8},
        ],
    )
    check(m_ek == {} and len(b_ek) == 6,
          f"heavy_enemies and other all_enemies bindings preserved untouched: m={m_ek}, b={b_ek}")

    # 老第 15 节分享码含 all_enemies 三项 + heavy_enemies.scale + all_enemies.dmg_taken
    b15_en = bytearray()
    cm._put_varint(b15_en, 1 << 15)
    cm._put_varint(b15_en, 5)
    cm._put_varint(b15_en, 8); cm._put_varint(b15_en, 1); cm._put_f100(b15_en, 2.0)    # all_enemies hp_mult 2.0
    cm._put_varint(b15_en, 8); cm._put_varint(b15_en, 0); cm._put_f100(b15_en, 2.2)    # all_enemies scale 2.2
    cm._put_varint(b15_en, 8); cm._put_varint(b15_en, 17); cm._put_varint(b15_en, 25)  # all_enemies blink_pct 25
    cm._put_varint(b15_en, 9); cm._put_varint(b15_en, 0); cm._put_f100(b15_en, 2.2)    # heavy_enemies scale 2.2 (保留)
    cm._put_varint(b15_en, 8); cm._put_varint(b15_en, 3); cm._put_f100(b15_en, 1.5)    # all_enemies dmg_taken 1.5 (保留)
    _, dec_en = cm.decode_code(_wrap_raw_body_as_h1(b15_en))
    dme = dec_en.get("mods") or {}
    check(
        approx(dme.get("k16_hp_mult", 0), 2.0)
        and approx(dme.get("enemy_scale", 0), 2.2)
        and dme.get("enemy_blink_pct") == 25
        and dec_en.get("bindings") == [
            {"target": "heavy_enemies", "effect": "scale", "val": 2.2},
            {"target": "all_enemies", "effect": "dmg_taken", "val": 1.5},
        ],
        f"legacy v15 code folds all_enemies 3 bindings into K16/K17 while preserving others: {dec_en}",
    )


def test_batch2_wrapup_three():
    # ① 全体潜兵 · 残血狂暴并入 K03
    check(mr.is_bind_combo_forbidden("all_players", "berserk_low_hp") is True,
          "is_bind_combo_forbidden blocks all_players.berserk_low_hp")
    for allowed_tgt in ("low_hp_player", "vip", "guards", "host", "non_host", "potato", "juggernaut"):
        check(mr.is_bind_combo_forbidden(allowed_tgt, "berserk_low_hp") is False,
              f"is_bind_combo_forbidden allows {allowed_tgt}.berserk_low_hp")

    m_b1, b_b1, n_b1 = mr.fold_all_players_bindings({}, [{"target": "all_players", "effect": "berserk_low_hp", "val": 150}])
    check(approx(m_b1.get("k03_berserk", 0), 1.5) and b_b1 == [] and len(n_b1) == 1,
          f"all_players berserk 150 -> k03_berserk 1.5: {m_b1}, {b_b1}")

    m_b2, b_b2, _ = mr.fold_all_players_bindings(
        {"k03_berserk": 0.5},
        [{"target": "all_players", "effect": "berserk_low_hp", "val": 100}],
    )
    check(approx(m_b2.get("k03_berserk", 0), 2.0) and b_b2 == [],
          f"k03_berserk 0.5 + berserk 100 -> 2.0: {m_b2}")

    m_b3, b_b3, _ = mr.fold_all_players_bindings(
        {"k03_berserk": 1.0},
        [
            {"target": "all_players", "effect": "berserk_low_hp", "val": 150},
            {"target": "all_players", "effect": "berserk_low_hp", "val": 100},
        ],
    )
    check(approx(m_b3.get("k03_berserk", 0), 3.0) and b_b3 == [],
          f"all_players berserk overflow clamps to 3.0: {m_b3}")

    m_b4, b_b4, _ = mr.fold_all_players_bindings(
        {},
        [
            {"target": "low_hp_player", "effect": "berserk_low_hp", "val": 150},
            {"target": "vip", "effect": "berserk_low_hp", "val": 100},
        ],
    )
    check("k03_berserk" not in m_b4 and len(b_b4) == 2,
          f"low_hp_player and vip berserk preserved untouched: m={m_b4}, b={b_b4}")

    # 老第 15 节分享码含 all_players.berserk_low_hp=150 + low_hp_player.berserk_low_hp=100
    b15_bk = bytearray()
    cm._put_varint(b15_bk, 1 << 15)
    cm._put_varint(b15_bk, 2)
    cm._put_varint(b15_bk, 0); cm._put_varint(b15_bk, 15); cm._put_varint(b15_bk, 150)  # all_players berserk 150
    cm._put_varint(b15_bk, 7); cm._put_varint(b15_bk, 15); cm._put_varint(b15_bk, 100)  # low_hp_player berserk 100
    _, dec_bk = cm.decode_code(_wrap_raw_body_as_h1(b15_bk))
    check(
        approx((dec_bk.get("mods") or {}).get("k03_berserk", 0), 1.5)
        and dec_bk.get("bindings") == [{"target": "low_hp_player", "effect": "berserk_low_hp", "val": 100}],
        f"legacy v15 code folds all_players.berserk_low_hp into K03: {dec_bk}",
    )

    # ② 侦察兵（807/808 与 mechanics.boots_*）折算进 K01 / K04（camera_mind 已在批次 7 并入 K29）
    cam_keys = [f["key"] for f in mc.CONTROL_BY_ID["K29"]["fields"]]
    check("boots_on" not in cam_keys and "boots_dmg_taken" not in cam_keys,
          f"K29 no longer contains boots_on/boots_dmg_taken: {cam_keys}")
    check("侦察兵" not in mc.CONTROL_BY_ID["K29"]["title"] and "侦察兵" not in mr.CAT_DESC["sense"],
          "K29 title and sense category desc no longer mention 侦察兵")
    for fpid, fkey in ((807, "boots_on"), (808, "boots_dmg_taken")):
        fm = mr.PARAM_BY_ID.get(fpid)
        check(
            fm is not None and fm["key"] == fkey and fm.get("folded") is True
            and fm.get("card_id") is None and fm.get("cat") is None,
            f"folded legacy param {fpid}/{fkey} registered with folded=True and no card/cat",
        )
    check(mr.mods_summary_by_cat({"boots_on": True, "boots_dmg_taken": 2.0}) == [],
          "folded legacy boots params never appear in mods_summary_by_cat")

    # 老第 13 节码：807+808=1.5、807+808=2.0、仅 807（缺省 808）
    for dmg_in_code, want_in in ((1.5, 1.5), (2.0, 2.0), (None, 1.5)):
        b13_bt = bytearray()
        cm._put_varint(b13_bt, 1 << 13)
        cm._put_varint(b13_bt, 1 if dmg_in_code is None else 2)
        cm._put_varint(b13_bt, 807); b13_bt.append(1)
        if dmg_in_code is not None:
            cm._put_varint(b13_bt, 808); cm._put_f100(b13_bt, dmg_in_code)
        _, dec_bt = cm.decode_code(_wrap_raw_body_as_h1(b13_bt))
        dm_bt = dec_bt.get("mods") or {}
        check(
            "boots_on" not in dm_bt and "boots_dmg_taken" not in dm_bt
            and dm_bt.get("k04_inf_stamina_on") is True and approx(dm_bt.get("k01_dmg_in", 0), want_in),
            f"legacy v13 boots (808={dmg_in_code}) folds to K01={want_in} + K04=True: {dec_bt}",
        )

    # 老卡片 mechanics.boots_on（含 boots_stamina=False）
    norm_b_true = cm.normalize_payload({"mechanics": {"boots_on": True}})
    check(
        "mechanics" not in norm_b_true
        and norm_b_true.get("mods") == {"k01_dmg_in": 1.5, "k04_inf_stamina_on": True},
        f"legacy mechanics boots_on=True folds cleanly: {norm_b_true}",
    )
    norm_b_nostam = cm.normalize_payload({"mechanics": {"boots_on": True, "boots_stamina": False}})
    check(
        "mechanics" not in norm_b_nostam
        and norm_b_nostam.get("mods") == {"k01_dmg_in": 1.5},
        f"legacy mechanics boots_stamina=False keeps K04 off: {norm_b_nostam}",
    )

    # 与已有 K01 受击 0.8 叠成 1.2 + 超范围钳到 3.0 + bindings 非列表时照常折算
    m_ov, _ = mr.fold_legacy_mods({"k01_dmg_in": 0.8, "boots_on": True})
    check(
        approx(m_ov.get("k01_dmg_in", 0), 1.2) and m_ov.get("k04_inf_stamina_on") is True
        and "boots_on" not in m_ov and "boots_dmg_taken" not in m_ov,
        f"boots_on stacks with k01_dmg_in=0.8 -> 1.2: {m_ov}",
    )
    m_hi, _ = mr.fold_legacy_mods({"k01_dmg_in": 2.5, "boots_on": True, "boots_dmg_taken": 2.0})
    check(approx(m_hi.get("k01_dmg_in", 0), 3.0), f"boots_on overflow clamps k01_dmg_in to 3.0: {m_hi}")
    m_nob, b_nob, _ = mr.fold_all_players_bindings({"boots_on": True}, None)
    check(m_nob == {"k01_dmg_in": 1.5, "k04_inf_stamina_on": True} and b_nob == [],
          f"fold_all_players_bindings still folds legacy mods when bindings is None: {m_nob}")

    # data_blocks.live_text：mech= 行不再发 boots_on，mods= 行发 K01 / K04
    from pages import data_blocks as db
    d_legacy = db.blank()
    d_legacy["mods"] = {"boots_on": True}
    lt1 = db.live_text(d_legacy, custom_merged={}, custom_sync_code="", custom_cards_sync="")
    lt1_map = dict(line.split("=", 1) for line in lt1.splitlines() if "=" in line)
    check("boots_on" not in lt1_map.get("mech", ""), f"live_text (legacy mods) mech= omits boots_on: {lt1_map.get('mech')}")
    check("k01_dmg_in=1.5" in lt1_map.get("mods", "") and "k04_inf_stamina_on=1" in lt1_map.get("mods", ""),
          f"live_text (legacy mods) mods= emits folded K01/K04: {lt1_map.get('mods')}")

    lt2 = db.live_text(
        db.blank(),
        custom_merged={"mechanics": {"boots_on": True, "boots_dmg_taken": 2.0}},
        custom_sync_code="",
        custom_cards_sync="",
    )
    lt2_map = dict(line.split("=", 1) for line in lt2.splitlines() if "=" in line)
    check("boots_on" not in lt2_map.get("mech", ""), f"live_text (raw mech boots) mech= omits boots_on: {lt2_map.get('mech')}")
    check("k01_dmg_in=2" in lt2_map.get("mods", "") and "k04_inf_stamina_on=1" in lt2_map.get("mods", ""),
          f"live_text (raw mech boots) mods= emits folded K01/K04: {lt2_map.get('mods')}")

    off_boots_pl = next(c["payload"] for c in cm.official_cards() if c["id"] == "off_boots")
    lt3 = db.live_text(db.blank(), custom_merged=off_boots_pl, custom_sync_code="", custom_cards_sync="")
    lt3_map = dict(line.split("=", 1) for line in lt3.splitlines() if "=" in line)
    check(lt3_map.get("mech") == "reset", f"live_text (off_boots) mech= is reset: {lt3_map.get('mech')}")
    check("k01_dmg_in=1.5" in lt3_map.get("mods", "") and "k04_inf_stamina_on=1" in lt3_map.get("mods", ""),
          f"live_text (off_boots) mods= emits K01/K04: {lt3_map.get('mods')}")

    # ③ 近战强控「轻顿」文字 0.5 秒 -> 0.3 秒
    k06_stun_f = next(f for f in mc.CONTROL_BY_ID["K06"]["fields"] if f["key"] == "k06_stun_level")
    light_lbl = dict(k06_stun_f["opts"]).get("light", "")
    check(light_lbl == "轻顿打断（0.3 秒）", f"K06 light stun label updated to 0.3s: {light_lbl!r}")
    check("约 0.3 秒" in k06_stun_f["help"] and "0.5 秒" not in k06_stun_f["help"],
          f"K06 light stun help updated to 0.3s: {k06_stun_f['help']!r}")


def test_k01_to_k06_all_on_roundtrip():
    mods_all = {
        # K01
        "k01_hp_mode": "fixed", "k01_hp_fixed": 25, "k01_dmg_out": 2.5, "k01_dmg_in": 0.5,
        "k01_armor": "shell", "k01_shell_angle": 210, "k01_move": 1.35, "k01_turn": 0.40,
        # K02
        "k02_regen_mode": "still", "k02_still_rate": 0.25, "k02_still_delay": 0.8,
        "k02_shield_on": True, "k02_shield_cap": 1.5, "k02_shield_delay": 3.0, "k02_shield_rate": 100,
        "k02_overheal_on": True, "k02_overheal_ratio": 0.75, "k02_overheal_cap": 0.80, "k02_overheal_decay": 0.08,
        "k02_shield_bleed_on": True, "k02_shield_bleed_side": "player",
        # K03
        "k03_berserk": 1.8, "k03_knockdown_on": True, "k03_knockdown_thresh": 0.25,
        "k03_cripple_on": True, "k03_cripple_hp": 0.45, "k03_cripple_slow": 0.35, "k03_cripple_no_sprint_on": False,
        "k03_tp_on": True, "k03_tp_cd": 12,
        "k03_blink_on": True, "k03_blink_chance": 0.60, "k03_blink_dist": 7.5, "k03_blink_cd": 2.0,
        "k03_flammable_on": True, "k03_burn_expl_on": False, "k03_burn_dur": 2.25, "k03_burn_rolls": 3,
        # K04
        "k04_inf_stamina_on": True, "k04_sprint_stamina": 8.5, "k04_sprint_speed": 1.45, "k04_stamina_regen": 2.5,
        "k04_exhaust_stop_on": True, "k04_inertia": 0.20, "k04_never_stop_on": True, "k04_never_stop_min": 0.80,
        "k04_ram_on": True,
        "k04_crawl_speed": 3.25, "k04_crawl_turn": 8.0,
        "k04_reload_speed": 0.30, "k04_reload_turn": 0.45, "k04_fire_speed": 0.50,
        # K05 (new + legacy)
        "k05_dive_on": True, "dive_dist_mult": 2.5, "k05_dive_recovery": 0.20, "k05_dive_chain_on": True,
        "k05_dive_reload_on": True, "k05_dive_reload_cost_on": False, "k05_dive_iframe": 0.45,
        "dive_boom_on": True, "dive_boom_dmg": 600, "dive_boom_rad": 8.0, "dive_boom_cd": 1, "dive_boom_self": True,
        "dive_bowling_on": True, "jump_inf": True, "jump_slam": True,
        "k05_jump_dist": 20, "k05_jump_air": 1.4, "k05_jump_charges": 2,
        "k05_switch_speed": 0.15, "k05_interact_speed": 0.40,
        # K06 (new + legacy)
        "sidearm_saber": True, "k06_shock_on": True, "k06_shock_rad": 3.25, "k06_shock_dmg": 150,
        "k06_shock_fx": "plasma_wave", "k06_shock_cd": 0.5, "k06_saber_sweep_on": True,
        "k06_stun_on": True, "k06_stun_level": "light", "k06_stun_no_ff_on": False,
        # K07 (new + legacy 208)
        "k07_pierce": "unstoppable", "k07_ap_on": True,
        "k07_explosive_on": True, "k07_explosive_rad": 2.4, "k07_explosive_dmg": 155, "k07_explosive_self": 0.60,
        "k07_element": "frost",
        "k07_vamp_on": True, "k07_vamp_mode": "hp_pct", "k07_vamp_val": 0.08, "k07_vamp_cd": 0.7,
        "heal_bullets": True,
        # K08
        "k08_spread_mult": 2.8, "k08_shotgun_spread_on": False,
        "k08_bipod_on": True, "k08_bipod_spread": 0.80, "k08_bipod_reload": 2.25,
        "k08_recoil_force": 15, "k08_recoil_power_on": False,
        "k08_trigger_lock_on": True, "k08_trigger_charge": "skip",
        "k08_jam_chance": 4.5, "k08_jam_dur": 1.1,
        # K09 (new + legacy 206/207/210/211/215-217)
        "k09_streak_on": True, "k09_streak_move": 0.11, "k09_streak_rof": 0.16, "k09_streak_max": 10, "k09_streak_shield_reset_on": True,
        "k09_first_shot_mult": 4.75, "last_round_mult": 5.0, "backstab_mult": 3.0,
        "marksman_on": True, "marksman_crit": 3.0, "marksman_body": 0.25,
        "laser_no_heat": True, "laser_overheat_boom": True,
        "k09_overheat_on": True, "k09_overheat_mult": 2.6, "k09_arc_overload_on": True, "k09_arc_grace": 2.1, "k09_arc_punish": "self_boom",
        "k09_near_dist": 8, "k09_near_mult": 2.4, "k09_far_dist": 26, "k09_far_mult": 0.45,
        "k09_focus_on": True, "k09_focus_step": 0.25, "k09_focus_cap": 4.5, "k09_focus_timeout": 3.5,
        # K10 (new + legacy 159/209/212-214/218)
        "k10_mag_mode": "single", "k10_single_keep_ammo_on": False, "k10_reload_mult": 0.55, "reload_waste_mag": True,
        "k10_heavy_reload_mode": "no_pack", "k10_heavy_reload_dur": 1.75, "k10_heavy_reload_move": 0.80, "k10_heavy_reload_mags": 9,
        "reload_surprise": True, "k10_empty_swap_on": True, "k10_empty_swap_hits": 22,
        "hit_ammo_on": True, "hit_ammo_mode": "kill_refill", "hit_ammo_mag": 1.5,
        "ammo_is_hp": True,
        # K11
        "k11_grenade_cap": 9, "k11_fuse_mode": "random", "k11_fuse_min": 0.7, "k11_fuse_max": 4.5,
        "k11_rand_elem_on": True, "k11_pool_frag_on": False, "k11_pool_incendiary_on": True, "k11_pool_stun_on": False, "k11_pool_smoke_on": True,
        "k11_cluster_on": True, "k11_cluster_count": 5, "k11_cluster_delay": 1.2, "k11_cluster_power": 0.85,
        # K12 (new + legacy 300..302)
        "k12_combo_mode": "extra", "k12_combo_extra": 5, "strat_move_input": True, "strat_scramble": True, "strat_mistake": "boom",
        "k12_delay_mode": "fixed", "k12_delay_fixed": 2.5,
        "k12_cd_mult": 0.4, "k12_cd_filter": "red", "k12_gcd": 12, "k12_overload_pct": 25,
        "k12_uses_mode": "limited", "k12_uses_limit": 4, "k12_lock_slots": 2, "k12_spec": "offensive", "k12_spec_replace_on": True,
        "k12_force_pack_on": True,
        # K13 (new + legacy 303..311)
        "k13_alert_radius": 20, "k13_stick_mode": "enemy_vehicle",
        "k13_blind_pct": 60, "k13_aftershock_n": 2, "k13_aftershock_delay": 6,
        "k13_guide_radius": 14, "k13_summon_n": 6, "k13_summon_delay": 5,
        "k13_airstrike_mult": 2.5, "k13_artillery_dur": 2.25, "k13_artillery_spread": 0.65, "k13_area_dur": 3.5,
        "k13_orbital_hunt_on": True, "k13_orbital_dur": 1.75, "k13_hellbomb_fragile_on": True,
        "hellpod_boom": True, "strat_scatter": 16, "strat_roulette_sec": 90, "jammer_aura": "both",
        "drop_on": True, "drop_interval": 15, "drop_pool": "mixed", "emp_on": True, "emp_interval": 40,
        # K14 (new + legacy 350..353)
        "starter_veh": "apc", "k14_unique_on": True, "k14_unique_respawn": 90,
        "k14_eject_on": True, "k14_eject_hp": 0.6, "k14_nuke_mode": "hellbomb",
        "k14_shield": 1200, "k14_shield_delay": 6, "k14_shield_inherit_on": True, "k14_keep_drone_on": True, "veh_regen": True,
        "veh_speed_mult": 1.75, "k14_seat_time": 0.15, "k14_ram_mult": 4.5, "k14_ram_speed": 0.4,
        "k14_stomp_on": True, "k14_stomp_ff_safe_on": False,
        "k14_turn_mult": 3.5, "k14_rocket_mult": 2.5, "veh_inf_ammo": True,
        # K15 (new + legacy 354..356)
        "turret_mode": "safe", "k15_life_mode": "fixed", "k15_life_sec": 75, "k15_hp_mult": 2.25, "k15_boom_mode": "both",
        "k15_ammo_mult": 3.0, "k15_range_mult": 1.6, "k15_grow_on": True, "k15_grow_kills": 8, "k15_grow_pct": 25,
        "k15_tesla_safe_on": True, "k15_tesla_bolts": 6, "k15_tesla_interval": 0.5, "k15_tesla_range": 1.56,
        "free_drone": "angel", "k15_drone_dock": 3, "k15_heal_links": 3, "k15_heal_mult": 2.5,
        "mine_safe": True, "k15_mine_cap": 18, "k15_mine_radius": 1.6, "k15_mine_chain": 4.5,
        # K16 (base 1320..1339 + ext 1600..1604)
        "k16_hp_mult": 2.8, "k16_spawn_mult": 2.25, "k16_armor_mode": "add", "k16_armor_add": 45,
        "k16_vshield": 650, "k16_vshield_scope": "all", "k16_vshield_delay": 6,
        "k16_illum_delay": 0.3, "k16_illum_rate": 2.25,
        "k16_imm_stun": True, "k16_imm_slow": True, "k16_imm_knock": True, "k16_imm_poison": True, "k16_imm_shock": True,
        "k16_imm_scope": "heavy",
        "k16_regen_pct": 9, "k16_regen_delay": 8,
        "k16_speed": 1.6, "k16_cd": 0.5,
        "k16_enchant": "mix", "k16_enchant_pct": 70,
        "k16_spread": 0.35, "k16_snipe": 0.6,
        "k16_light_slow": 70, "k16_light_scope": "all",
        # K17 (legacy 400..407 + base 1340..1359 + ext 1610..1618)
        "enemy_scale": 1.75, "enemy_grow_hit": True, "enemy_blink_pct": 35,
        "corpse_boom": "heavy", "death_split": 4, "enemy_dense": True,
        "k17_grow_hp": 20, "k17_grow_scale": 6, "k17_grow_max": 12,
        "k17_frenzy_every": 75, "k17_frenzy_dur": 14, "k17_frenzy_speed": 1.8,
        "k17_revenge": "heavy", "k17_revenge_radius": 15, "k17_revenge_boost": 65, "k17_revenge_dur": 11,
        "k17_aura": "regen", "k17_aura_radius": 14, "k17_aura_power": 65, "k17_aura_ring_on": False,
        "k17_champ_pct": 20, "k17_champ_hp": 7, "k17_champ_scale": 1.5, "k17_champ_loot_on": False,
        "k17_affix_n": 2, "k17_affix_regen_on": False, "k17_affix_speed_on": True,
        "k17_affix_boom_on": False, "k17_affix_thorns_on": True, "k17_affix_thorns_pct": 35,
        "k17_size_min": 0.6, "k17_size_max": 1.7,
        "k17_escort": 3,
        "k17_boss_call": "three", "k17_boss_call_n": 10,
        # K18 (1360..1375)
        "k18_charge_cd": 0.5, "k18_charge_dur": 2.25, "k18_charge_nostun_on": True,
        "k18_impaler_n": 7, "k18_impaler_cd": 0.4,
        "k18_obelisk_len": 1.8, "k18_obelisk_cd": 0.5,
        "k18_ifv_cd": 6, "k18_ifv_mult": 3, "k18_ifv_downed_on": True,
        "k18_tripod_tp_on": True, "k18_tripod_tp_cd": 9,
        "k18_hulk_noshield_on": True,
        "k18_orb_speed": 2.25, "k18_orb_hp": 2.5, "k18_orb_salvo": 3,
        # K19 (legacy 500..503, 515..518 + base 1380..1397)
        "patrol_freq": 0.5, "patrol_max": 2.0, "wave_speed": 0.5, "despawn_dist": 120,
        "k19_patrol_mode": "quiet", "k19_alarm_delay": 0.4, "k19_alarm_gap": 0.5, "k19_alarm_waves": 3,
        "k19_detect": 1.8, "k19_ignore_prone_on": True,
        "k19_force_wave": 50, "k19_escalate": 3, "k19_escalate_cap": 40,
        "k19_pool": "rush", "k19_pool_scope": "all", "k19_cap": 36,
        "k19_spawn_dir": "surround", "k19_spawn_dist": 6.5, "k19_onscreen_on": True,
        "k19_gen_skip": 2, "k19_gen_gap": 1.5, "k19_gen_wait": 5,
        "garrison_mode": "approach", "garrison_count": 2, "garrison_style": "elite", "garrison_radius": 36,
        # K20 (legacy 514 + base 1400..1412)
        "k20_obj_hp": 3.25, "k20_obj_regen": 15, "obj_hold_speed": 0.5, "k20_hide_obj_on": True,
        "k20_code_mult": 2.0, "k20_code_sweep_exempt_on": False,
        "k20_carry_shock_on": True, "k20_carry_shock_r": 7,
        "k20_wild_mines": 35, "k20_wild_mine_ff_on": False,
        "k20_flee_on": True, "k20_flee_speed": 1.8, "k20_flee_guards": 5,
        # K21 (legacy 513, 519 + base 1421..1430; instant_win_on=False so all 10 extraction fields active)
        "k21_instant_win_on": False, "k21_need_samples": 12, "sample_reveal": True, "k21_need_kills": 180,
        "k21_boss_mode": "both", "extract_time": 135, "k21_zone_r": 14, "k21_zone_grace": 5,
        "k21_board_window": 7, "k21_all_aboard_on": True, "k21_ext_wave": 0.45, "k21_ext_assault_on": True,
        # K22 (base 1440..1447)
        "k22_obj_fail_on": True, "k22_kill_limit": 25, "k22_death_limit": 0, "k22_time_limit": 12,
        "k22_hit_limit": 0, "k22_hit_shield_on": True, "k22_hit_debounce": 1.5,
    }
    norm = cm.normalize_payload({"mods": mods_all})
    for fmt in ("short", "digits"):
        code = cm.encode_code(norm, None, fmt=fmt, include_meta=False)
        _, dec = cm.decode_code(code)
        check(dec == norm, f"K01..K22 all-on roundtrip exact match ({fmt}), len={len(code)}")
    # 单独测 K21 免撤离开关往返
    iw_pl = cm.normalize_payload({"mods": {"k21_instant_win_on": True}})
    for fmt in ("short", "digits"):
        c_iw = cm.encode_code(iw_pl, None, fmt=fmt, include_meta=False)
        _, d_iw = cm.decode_code(c_iw)
        check(d_iw == iw_pl, f"K21 instant_win_on roundtrip exact match ({fmt})")


def test_controls_conflicts():
    fake1 = {
        "id": "K91",
        "key": "k91_a",
        "cat": "player",
        "title": "测试控件甲",
        "fields": [{"pid": 1920, "key": "k91_on", "type": "bool", "default": False, "label": "开甲"}],
        "presets": [
            {"id": "p_a", "name": "脆皮档", "values": {"k91_on": True}, "diff": 2.0, "chaos": 1.0, "perf": 0,
             "buckets": ["instant_wipe_risk"], "mutex": []},
        ],
        "score": {"diff": (0.0, 2.0), "chaos": (0.0, 1.0), "perf": 0},
        "mutex": ["player_hp"],
        "buckets": [],
    }
    fake2 = {
        "id": "K92",
        "key": "k92_b",
        "cat": "player",
        "title": "测试控件乙",
        "fields": [{"pid": 1940, "key": "k92_on", "type": "bool", "default": False, "label": "开乙"}],
        "presets": [],
        "score": {"diff": (1.0, 3.0), "chaos": (0.5, 1.5), "perf": 0},
        "mutex": ["player_hp"],
        "buckets": ["instant_wipe_risk"],
    }
    # 只开一个无冲突
    c0 = mc.controls_conflicts({"k91_on": True, "k92_on": False}, controls=[fake1, fake2])
    check(len(c0) == 0, f"single active control has 0 conflicts, got {c0}")
    # 两个都开：命中互斥槽 player_hp + 红线桶 instant_wipe_risk，且消息全中文不露英文 key
    c2 = mc.controls_conflicts({"k91_on": True, "k92_on": True}, controls=[fake1, fake2])
    check(len(c2) == 2, f"two conflicting controls emit 2 warnings, got {len(c2)}: {c2}")
    if len(c2) == 2:
        check(all(lvl == "warn" for lvl, _ in c2), "all conflicts are warn level")
        joined = " | ".join(msg for _, msg in c2)
        check("潜兵血量体格" in joined and "极端暴毙" in joined, f"Chinese slot/bucket names present: {joined}")
        check("player_hp" not in joined and "instant_wipe_risk" not in joined,
              f"raw English slot/bucket keys must not leak: {joined}")


def test_batch7_k23_k29():
    # 1) K23~K29 注册表完整存在且旧卡干净移除
    for cid in ("K23", "K24", "K25", "K26", "K27", "K28", "K29"):
        check(cid in mc.CONTROL_BY_ID, f"{cid} registered in mod_controls")
    for removed in ("shared_lives", "squad_bond", "time_control", "camera_mind"):
        check(removed not in mr.CARD_BY_ID, f"legacy card {removed} removed after migration")
    # 2) 老字段全部迁入 K23/K24/K26/K28/K29 且老码编解码值不变
    legacy_expect = {
        "lives_pool_on": True, "lives_pool": 6, "no_downed": False, "auto_revive_downed": True,
        "hp_link": "share", "social_dist_min": 5, "umbilical_max": 16,
        "wga_on": True, "ff_mult": 0.1,
        "time_scale": 1.25, "time_mode": "wave", "tod_mode": "cycle", "tod_cycle_sec": 90, "weather": "rain",
        "sample_shop": True,
        "cam_dist": 21, "cam_angle": 45, "cam_spin": "90", "confuse_mode": "periodic", "blackout_interval": 45,
    }
    norm_leg = cm.normalize_payload({"mods": legacy_expect})
    code_leg = cm.encode_code(norm_leg, None, fmt="short", include_meta=False)
    _, dec_leg_pl = cm.decode_code(code_leg)
    dec_leg = dec_leg_pl["mods"]
    for k, v in legacy_expect.items():
        got = dec_leg.get(k, mr.PARAM_BY_KEY[k]["default"])
        if isinstance(v, float):
            check(abs(float(got) - v) < 1e-4, f"legacy migrated {k} roundtrip: {got} != {v}")
        else:
            check(got == v, f"legacy migrated {k} roundtrip: {got} != {v}")
    # 3) K01~K29 全开分享码超过单键 1800 字符时自动分片 + 往返无损
    all_mods = {}
    for ctl in mc.CONTROLS:
        for f in ctl["fields"]:
            k = f["key"]
            t = f["type"]
            if t == "bool":
                # 保持不把所有子项折叠掉的互斥父开关为 False
                if k in ("k21_instant_win_on", "no_downed"):
                    all_mods[k] = False
                else:
                    all_mods[k] = not bool(f["default"])
            elif t == "enum":
                opts = [o[0] for o in f["opts"] if o[0] != f["default"]]
                if opts:
                    all_mods[k] = opts[-1]
            elif t in ("int", "f100"):
                vals = f.get("values")
                if vals:
                    cands = [x for x in vals if x != f["default"]]
                    if cands:
                        all_mods[k] = cands[-1]
                elif f.get("range"):
                    lo, hi, _st = f["range"]
                    all_mods[k] = hi if hi != f["default"] else lo
    norm_full = cm.normalize_payload({"mods": all_mods})
    full_code = cm.encode_code(norm_full, None, fmt="short", include_meta=False)
    check(len(full_code) > 1800, f"K01~K29 all-on share code exceeds 1800 ({len(full_code)})")
    # 模拟 4×1800 分片与重组
    chunk_sz = 1800
    chunks = [full_code[i:i + chunk_sz] for i in range(0, len(full_code), chunk_sz)]
    check(2 <= len(chunks) <= 4, f"auto-split into {len(chunks)} chunks (<=4)")
    rejoined = "".join(chunks)
    _, dec_full = cm.decode_code(rejoined)
    check(dec_full == norm_full, "K01~K29 chunked roundtrip exact match")
    # 4) 11 张官方卡与 批次7/official_before.json 的非默认 mods 完全一致
    b7_off = r"P:\Claude\Neuro\.work\hellbox-modifiers-1204\开发\批次7\official_before.json"
    if os.path.exists(b7_off):
        before = json.load(open(b7_off, encoding="utf-8"))
        for c in cm.official_cards():
            if c["id"] in ("off_better_gear_balance", "off_better_enemy_balance"):
                continue
            _, dec = cm.decode_code(c["code"])
            b_rec = before.get(c["id"]) or {}
            b_pl = b_rec[1] if isinstance(b_rec, list) and len(b_rec) >= 2 else (b_rec.get("payload") if isinstance(b_rec, dict) and "payload" in b_rec else b_rec)
            check(mr.mods_diff(dec.get("mods", {})) == mr.mods_diff((b_pl or {}).get("mods", {})),
                  f"official card {c['id']} mods_diff unchanged from batch7 baseline")
    # 5) aura_ring_mod 预设与版本标签
    import aura_ring_mod as arm
    check(len(arm.PRESETS) >= 6, "aura_ring_mod has >=6 presets")
    check(arm.version_tag({"on": False, "color": [1, 2, 3]}) == "default", "aura_ring_mod off tag is default")
    check(arm.version_tag({"on": True, "color": [255, 55, 45]}) == "rgb_255_55_45", "aura_ring_mod rgb tag ok")


def test_topic_a_wrapup():
    from pages import random_gameplay as rg

    # 1) 6 个退休参数 + 1 个退休合体词条 + turret_mode=rogue 均已彻底删除并支持老码安全跳过
    retired_pids = (157, 402, 406, 618, 800, 801)
    for pid in retired_pids:
        check(pid not in mr.PARAM_BY_ID, f"retired pid {pid} absent from PARAM_BY_ID")
        check(pid in mr.RETIRED_PARAMS, f"retired pid {pid} registered in RETIRED_PARAMS")
    for k in ("downed_primary", "enemy_cloak", "perma_aggro", "vip_aggro", "hud_no_map", "hud_minimal"):
        check(k not in mr.PARAM_BY_KEY, f"retired key {k} absent from PARAM_BY_KEY")
    check("hardcore_hud" not in mr.CARD_BY_ID, "hardcore_hud card removed")
    check(16 not in mr.BIND_EFFECT_BY_ID and "cloak" not in mr.BIND_EFFECT_BY_KEY, "binding cloak (eid 16) removed")
    check(16 in mr.RETIRED_BIND_EFFECTS, "binding eid 16 registered in RETIRED_BIND_EFFECTS")

    # 合成含全部 6 个退休参数 + turret_mode=2(rogue) + 有效参数的 v13 老码 + 含 eid=16(cloak) 的 v15 码
    body = bytearray()
    cm._put_varint(body, (1 << 13) | (1 << 15))
    cm._put_varint(body, 9)
    cm._put_varint(body, 157); body.append(1)                  # downed_primary (retired)
    cm._put_varint(body, 402); cm._put_varint(body, 2)         # enemy_cloak (retired)
    cm._put_varint(body, 406); body.append(1)                  # perma_aggro (retired)
    cm._put_varint(body, 618); body.append(1)                  # vip_aggro (retired)
    cm._put_varint(body, 800); body.append(1)                  # hud_no_map (retired)
    cm._put_varint(body, 801); body.append(1)                  # hud_minimal (retired)
    cm._put_varint(body, 354); cm._put_varint(body, 2)         # turret_mode=rogue (removed enum)
    cm._put_varint(body, 158); body.append(1)                  # carry_sprint (active)
    cm._put_varint(body, 356); body.append(1)                  # mine_safe (active)
    # section 15: 2 bindings (1 retired eid=16 cloak, 1 active eid=1 speed)
    cm._put_varint(body, 2)
    cm._put_varint(body, 1); cm._put_varint(body, 16); cm._put_varint(body, 2)
    cm._put_varint(body, 1); cm._put_varint(body, 1); cm._put_f100(body, 1.5)
    _, dec_ret = cm.decode_code(_wrap_raw_body_as_h1(body))
    dmr = dec_ret.get("mods") or {}
    check(dmr.get("carry_sprint") is True and dmr.get("mine_safe") is True and "turret_mode" not in dmr,
          f"retired v13 params & removed turret_mode=rogue skipped cleanly: {dmr}")
    dbr = dec_ret.get("bindings") or []
    check(len(dbr) == 1 and dbr[0]["effect"] == "hp_mult" and approx(dbr[0]["val"], 1.5),
          f"retired v15 binding eid=16 skipped cleanly: {dbr}")

    # 2) better_gear_balance (pid=1900) & better_enemy_balance (pid=1901) 走第 16 节往返无损 & 官方卡默认开启与增量补发
    bg_meta = mr.PARAM_BY_KEY.get("better_gear_balance")
    check(bg_meta is not None and bg_meta["id"] == 1900 and bg_meta["type"] == "bool" and bg_meta["default"] is False,
          f"better_gear_balance registered at pid=1900: {bg_meta}")
    be_meta = mr.PARAM_BY_KEY.get("better_enemy_balance")
    check(be_meta is not None and be_meta["id"] == 1901 and be_meta["type"] == "bool" and be_meta["default"] is False,
          f"better_enemy_balance registered at pid=1901: {be_meta}")
    for key in ("better_gear_balance", "better_enemy_balance"):
        pl = cm.normalize_payload({"mods": {key: True}})
        for fmt in ("short", "digits"):
            code_v = cm.encode_code(pl, None, fmt=fmt, include_meta=False)
            _, dec_v = cm.decode_code(code_v)
            check(dec_v == pl, f"{key} roundtrip exact ({fmt})")
    check("off_better_gear_balance" in cm.OFFICIAL_BY_ID, "off_better_gear_balance in OFFICIAL_BY_ID")
    check("off_better_enemy_balance" in cm.OFFICIAL_BY_ID, "off_better_enemy_balance in OFFICIAL_BY_ID")
    # 模拟老用户库（official_init=True 但不含 official_seen）自动补发新官方卡且默认开启，已 seen 的不重复补发
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        p0 = os.path.join(td, "fresh.json")
        items_fresh, changed_fresh = cm.ensure_official_cards(p0, migrate_play=False)
        fresh_on = {it["id"] for it in items_fresh if it.get("enabled")}
        check(changed_fresh and fresh_on == {"off_better_gear_balance", "off_better_enemy_balance"},
              f"fresh official cards enable gear+enemy balance by default, got {fresh_on}")
        p1 = os.path.join(td, "legacy.json")
        with open(p1, "w", encoding="utf-8") as f:
            json.dump({"official_init": True, "items": [cm.official_cards()[0]]}, f)
        items_out, changed = cm.ensure_official_cards(p1)
        by_id = {it["id"]: it for it in items_out}
        check(changed and by_id.get("off_better_gear_balance", {}).get("enabled") is True
              and by_id.get("off_better_enemy_balance", {}).get("enabled") is True,
              "ensure_official_cards incrementally adds gear+enemy balance enabled by default to legacy library")
        p2 = os.path.join(td, "seen.json")
        with open(p2, "w", encoding="utf-8") as f:
            json.dump({"official_init": True, "official_seen": [s[0] for s in cm.OFFICIAL_SPECS], "items": []}, f)
        items_seen, changed_seen = cm.ensure_official_cards(p2)
        check(not changed_seen and items_seen == [],
              "ensure_official_cards respects official_seen and does not re-add deleted cards")
        p3 = os.path.join(td, "retired.json")
        with open(p3, "w", encoding="utf-8") as f:
            json.dump({
                "official_init": True,
                "official_seen": [s[0] for s in cm.OFFICIAL_SPECS],
                "items": [
                    cm.official_cards()[0],
                    {"id": "off_saber", "name": "军刀", "official": True, "enabled": True, "payload": {"mechanics": {"sidearm": "saber"}}},
                    {"id": "off_blackout", "name": "周期停电", "official": True, "enabled": True, "payload": {"mechanics": {"env_mode": "blackout"}}},
                ],
            }, f)
        items_ret, changed_ret = cm.ensure_official_cards(p3)
        ret_ids = {it["id"] for it in items_ret}
        check(changed_ret and "off_saber" not in ret_ids and "off_blackout" not in ret_ids,
              "ensure_official_cards removes retired off_saber and off_blackout from legacy library")
        # 老版本官方卡旧文案/元信息在升级后自动刷新到最新 OFFICIAL_SPECS，且完整保留用户开关与自定义卡片
        p4 = os.path.join(td, "stale_desc.json")
        stale_enemy = {
            "id": "off_better_enemy_balance",
            "name": "更好的怪物平衡",
            "desc": "多人敌军提速、军团扔雷、光能加血与三族 N12+ 精锐巡逻",
            "color_idx": 1,
            "enabled": False,
            "official": True,
            "code": "H1STALE",
            "payload": {"mods": {"better_enemy_balance": True}},
        }
        custom_card = cm.make_item({"name": "我的自建卡", "desc": "不要覆盖我", "color_idx": 2}, {"mods": {"k01_hp_mult": 2.0}}, enabled=True)
        with open(p4, "w", encoding="utf-8") as f:
            json.dump({
                "official_init": True,
                "official_seen": [s[0] for s in cm.OFFICIAL_SPECS],
                "items": [stale_enemy, custom_card],
            }, f)
        items_ref, changed_ref = cm.ensure_official_cards(p4)
        ref_by_id = {it["id"]: it for it in items_ref}
        latest_enemy = {c["id"]: c for c in cm.official_cards()}["off_better_enemy_balance"]
        check(changed_ref and ref_by_id["off_better_enemy_balance"]["desc"] == latest_enemy["desc"]
              and ref_by_id["off_better_enemy_balance"]["color_idx"] == latest_enemy["color_idx"]
              and ref_by_id["off_better_enemy_balance"]["code"] == latest_enemy["code"]
              and ref_by_id["off_better_enemy_balance"]["enabled"] is False
              and ref_by_id[custom_card["id"]]["desc"] == "不要覆盖我"
              and ref_by_id[custom_card["id"]]["enabled"] is True,
              "ensure_official_cards refreshes stale official card desc/meta while preserving enabled state & custom cards")
        items_ref2, changed_ref2 = cm.ensure_official_cards(p4)
        check(not changed_ref2 and len(items_ref2) == 2,
              "ensure_official_cards is idempotent after refreshing official cards")
        restored, added_r = cm.restore_official_cards([stale_enemy, custom_card])
        rest_by_id = {it["id"]: it for it in restored}
        check(rest_by_id["off_better_enemy_balance"]["desc"] == latest_enemy["desc"]
              and rest_by_id["off_better_enemy_balance"]["enabled"] is False
              and added_r == len(cm.OFFICIAL_SPECS) - 1,
              "restore_official_cards also refreshes stale official card desc while preserving enabled state")

    # 3) 0 = 关闭 / 0 = 原版 / -1 = 不限 滑条标签检查
    for k in ("k12_gcd", "k25_meteor_sec", "k17_frenzy_every", "cranked_sec", "k26_weather_cycle"):
        lbl = mr.format_slider_option(mr.PARAM_BY_KEY[k], 0)
        check(lbl == "关闭" and "原版" not in lbl, f"0=off slider {k} displays '关闭', got {lbl!r}")
    check(mr.format_slider_option(mr.PARAM_BY_KEY["k19_alarm_delay"], 0.0) == "原版",
          "k19_alarm_delay=0 displays '原版'")
    check(mr.format_slider_option(mr.PARAM_BY_KEY["k22_death_limit"], -1) == "不限",
          "k22_death_limit=-1 displays '不限'")
    check(mr.format_slider_option(mr.PARAM_BY_KEY["k22_time_limit"], 0) == "不限",
          "k22_time_limit=0 displays '不限'")
    check(mr.format_param_value(mr.PARAM_BY_KEY["k25_meteor_sec"], 30) == "30 秒",
          "unit='sec' formats with '秒'")

    # 4) 随机玩法生成 4 种风格 × 25 种子零冲突、零互斥、零红线桶超限
    bad_runs = []
    for style in ("fun", "hardcore", "roguelike", "chaos"):
        for seed in range(25):
            _meta, pl, _picked = rg.generate_random_gameplay(style=style, seed=seed)
            mods = pl.get("mods") or {}
            if rg._has_random_conflict(mods):
                bad_runs.append((style, seed, mods))
    check(not bad_runs, f"random_gameplay 100 runs have 0 conflicts: bad={bad_runs[:3]}")


def main():
    test_registry_integrity()
    test_snap_clean_diff()
    test_presets_and_command()
    test_share_code_v16_and_compat()
    test_official_cards_regression()
    test_legacy_fields_and_cards()
    test_fold_all_players_bindings()
    test_batch2_wrapup_three()
    test_k01_to_k06_all_on_roundtrip()
    test_controls_conflicts()
    test_batch7_k23_k29()
    test_topic_a_wrapup()
    print(f"CONTROLS_CHECK: PASS={_PASS} FAIL={_FAIL}")
    return 1 if _FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
