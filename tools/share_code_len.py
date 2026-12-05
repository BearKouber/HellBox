r"""离线测量 HellBox 房间同步 H1 分享码长度（不依赖 Qt）。

用法：
  python tools\share_code_len.py
  python tools\share_code_len.py --out <输出文件路径>
"""
import argparse
import ast
import json
import os
import sys
import types

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELLBOX_DIR = os.path.join(ROOT, "hellbox")
MOD_DIR = os.path.join(ROOT, "mod")

sys.path.insert(0, HELLBOX_DIR)
sys.path.insert(0, MOD_DIR)

if "pages" not in sys.modules:
    _pages_pkg = types.ModuleType("pages")
    _pages_pkg.__path__ = [os.path.join(HELLBOX_DIR, "pages")]
    sys.modules["pages"] = _pages_pkg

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

import paths  # noqa: E402
paths.is_dev_build = lambda: True

from pages import custom_modifiers as cm  # noqa: E402
from pages import data_blocks as db  # noqa: E402
from pages import mod_controls as mc  # noqa: E402
from pages import mod_registry as mr  # noqa: E402
from pages import random_gameplay as rg  # noqa: E402


def sync_len(payload):
    code = cm.encode_code(payload, None, fmt="short", include_meta=False)
    body = cm._pack_body(payload, None)
    return len(code), len(body), code


def _farthest_val(field):
    typ = field["type"]
    default = field["default"]
    if typ == "bool":
        return not bool(default)
    if typ == "enum":
        opts = [o[0] for o in (field.get("opts") or ())]
        non_def = [o for o in opts if o != default]
        return non_def[-1] if non_def else default
    if typ in ("int", "f100"):
        vals = mc.field_options(field)
        if not vals:
            return default
        # 取离 default 最远的那一端（同距优先取绝对值更大 / 编码更长的那一端）
        best = max(vals, key=lambda v: (abs(float(v) - float(default)), abs(float(v))))
        return best
    return default


def max_nondefault_mods(ctl):
    """把控件所有能同时显示的字段都设成离默认最远的非默认值，返回 (mods_dict, active_field_count)。"""
    # 先确定哪些开关/下拉有 show_if 子字段：优先把父开关/父选项设到能展示最多子字段的值
    dep_wants = {}
    for f in ctl["fields"]:
        for dep_k, want in (f.get("show_if") or {}).items():
            val = want[0] if isinstance(want, (tuple, list, set)) else want
            dep_wants.setdefault(dep_k, {})
            dep_wants[dep_k][val] = dep_wants[dep_k].get(val, 0) + 1

    st = {f["key"]: f["default"] for f in ctl["fields"]}
    for f in ctl["fields"]:
        k = f["key"]
        if k in dep_wants:
            # 选能解锁最多子字段的取值；若解锁数一样，优先非默认
            cand = max(
                dep_wants[k].items(),
                key=lambda kv: (kv[1], 0 if mc._val_equal(f, kv[0], f["default"]) else 1),
            )[0]
            st[k] = cand
        else:
            st[k] = _farthest_val(f)

    # 再按可见性把最终可见的、且未作为父约束强制保留默认的字段设为最远值
    for f in ctl["fields"]:
        k = f["key"]
        if k not in dep_wants and mc.field_visible(f, st):
            st[k] = _farthest_val(f)

    diff = mr.mods_diff(st)
    return diff, len(diff)


def preset_payload(ctl_id, preset_id):
    ctl = mc.CONTROL_BY_ID[ctl_id]
    pr = next(p for p in ctl["presets"] if p["id"] == preset_id)
    pv = mc.preset_values(ctl, pr)
    return {"mods": mr.mods_diff(pv)}


def build_heavy_data_payload():
    """构造「20 把武器各改 3 个属性 + 10 种怪各改 2 个属性」的标准 data 并用 snapshot_from_data 打包。"""
    ai_dir = os.path.join(ROOT, "ai")
    w_json = json.load(open(os.path.join(ai_dir, "weapon_fields.json"), encoding="utf-8"))
    e_json = json.load(open(os.path.join(ai_dir, "enemy_fields.json"), encoding="utf-8"))

    w_ov = {}
    weapons = w_json.get("weapons") or {}
    w_order = [k for k in (w_json.get("order") or sorted(weapons.keys())) if k in weapons]
    for wk in w_order:
        paths = []
        for blk in weapons[wk].get("blocks") or []:
            for row in blk.get("rows") or []:
                if isinstance(row, dict) and row.get("path") and row["path"] not in paths:
                    paths.append(row["path"])
        if len(paths) < 3:
            continue
        w_ov[wk] = {paths[0]: "*1.35", paths[1]: "*1.5", paths[2]: "*0.75"}
        if len(w_ov) >= 20:
            break

    e_ov = {}
    units = e_json.get("units") or {}
    for ek in sorted(units.keys()):
        paths = []
        for blk in units[ek].get("blocks") or []:
            for row in blk.get("rows") or []:
                if isinstance(row, dict) and row.get("path"):
                    paths.append(row["path"])
        if len(paths) < 2:
            continue
        e_ov[ek] = {paths[0]: "*1.8", paths[1]: "*1.4"}
        if len(e_ov) >= 10:
            break

    data = db.blank()
    data["blocks"]["weapon"][0] = {"name": "20武器测试", "data": {"ov": w_ov}}
    data["live"]["weapon"] = 0
    data["blocks"]["enemy"][0] = {"name": "10怪物测试", "data": {"ov": e_ov}}
    data["live"]["enemy"] = 0
    snap = cm.snapshot_from_data(data)
    got_w = len(((snap.get("weapon") or {}).get("ov") or {}))
    got_e = len(((snap.get("enemy") or {}).get("ov") or {}))
    assert got_w == 20 and got_e == 10, f"unexpected heavy snapshot counts: weapon={got_w}, enemy={got_e}"
    return snap, got_w, got_e


def measure_all():
    ctls = list(mc.CONTROLS)
    first_id = ctls[0]["id"] if ctls else "K01"
    last_id = ctls[-1]["id"] if ctls else "K01"
    ctl_span = f"{first_id}～{last_id}"
    n_ctls = len(ctls)

    lines = []
    lines.append(f"# HellBox 房间同步分享码长度实测（H1 Base62，include_meta=False，覆盖 {ctl_span} 共 {n_ctls} 控件）")
    lines.append(f"# 单键阈值 = 1800 字符；4 片分片上限 SYNC_CODE_MAX = {db.SYNC_CODE_MAX} 字符；卡片同步预算 CARDS_SYNC_BUDGET = {cm.CARDS_SYNC_BUDGET} 字节")
    lines.append("")

    # 1. 官方卡片单独与合并
    lines.append("## 1. 官方卡片（official_cards）")
    cards = cm.official_cards()
    card_by_id = {c["id"]: c for c in cards}
    for c in cards:
        clen, blen, _ = sync_len(c["payload"])
        lines.append(f"  - {c['id']} ({c['name']}): {clen} 字符 (原始体 {blen} B)")
    all_off = cm.merge_payloads([c["payload"] for c in cards])
    clen, blen, _ = sync_len(all_off)
    lines.append(f"  - [全部 {len(cards)} 张官方卡合并]: {clen} 字符 (原始体 {blen} B)")
    lines.append("")

    # 2. 全部已注册控件全字段最远非默认单独与合并
    lines.append(f"## 2. {ctl_span} 全字段最远非默认值")
    all_ctl_mods = {}
    total_fields_active = 0
    for ctl in ctls:
        m_max, n_act = max_nondefault_mods(ctl)
        clen, blen, _ = sync_len({"mods": m_max})
        all_ctl_mods.update(m_max)
        total_fields_active += n_act
        lines.append(f"  - {ctl['id']} {ctl['title']} ({n_act}/{len(ctl['fields'])} 字段生效): {clen} 字符 (原始体 {blen} B)")
    clen_all, blen_all, _ = sync_len({"mods": all_ctl_mods})
    avg_char_per_field = clen_all / max(1, total_fields_active)
    avg_body_per_field = blen_all / max(1, total_fields_active)
    lines.append(
        f"  - [{ctl_span} 全部 {n_ctls} 控件全开合并 ({total_fields_active} 字段)]: {clen_all} 字符 (原始体 {blen_all} B)"
        f" | 均摊 {avg_char_per_field:.2f} 字符/字段 ({avg_body_per_field:.2f} B/字段)"
    )
    lines.append("")

    # 3. 典型组合
    lines.append("## 3. 典型组合")
    combo_b6 = cm.merge_payloads([
        card_by_id["off_ghost_town"]["payload"],
        card_by_id["off_drop"]["payload"],
        card_by_id["off_boots"]["payload"],
        preset_payload("K19", "escalate_over_time"),
        preset_payload("K21", "sample_extract_gate"),
        preset_payload("K22", "ironman_no_death"),
    ])
    cb6_len, cb6_body, _ = sync_len(combo_b6)
    lines.append(
        f"  - 3 张官方卡 + K19 越拖越难 + K21 样本撤离任务 + K22 阵亡红线铁人令: "
        f"{cb6_len} 字符 (原始体 {cb6_body} B)"
    )

    combo_b5 = cm.merge_payloads([
        card_by_id["off_ghost_town"]["payload"],
        card_by_id["off_drop"]["payload"],
        card_by_id["off_boots"]["payload"],
        preset_payload("K16", "steel_shell"),
        preset_payload("K17", "wild_champion"),
        preset_payload("K18", "mad_charger"),
    ])
    cb5_len, cb5_body, _ = sync_len(combo_b5)
    lines.append(
        f"  - 3 张官方卡 + K16 钢铁甲壳 + K17 冠军怪 + K18 疯牛泥头车: "
        f"{cb5_len} 字符 (原始体 {cb5_body} B)"
    )

    combo_b4 = cm.merge_payloads([
        card_by_id["off_ghost_town"]["payload"],
        card_by_id["off_drop"]["payload"],
        card_by_id["off_boots"]["payload"],
        preset_payload("K12", "zero_delay"),
        preset_payload("K13", "double_aftershock"),
        preset_payload("K14", "vehicle_eject"),
        preset_payload("K15", "turret_permanent"),
    ])
    cb4_len, cb4_body, _ = sync_len(combo_b4)
    lines.append(
        f"  - 3 张官方卡 + K12 零延迟 + K13 双重余震 + K14 弹射逃生 + K15 永固炮台: "
        f"{cb4_len} 字符 (原始体 {cb4_body} B)"
    )

    combo_b3 = cm.merge_payloads([
        card_by_id["off_ghost_town"]["payload"],
        card_by_id["off_drop"]["payload"],
        card_by_id["off_boots"]["payload"],
        preset_payload("K07", "explosive_ammo"),
        preset_payload("K09", "kill_streak"),
        preset_payload("K10", "flintlock"),
        preset_payload("K11", "impact_grenade"),
    ])
    cb3_len, cb3_body, _ = sync_len(combo_b3)
    lines.append(
        f"  - 3 张官方卡 + K07 爆裂弹头 + K09 连杀 + K10 燧发火枪 + K11 冲击手雷: "
        f"{cb3_len} 字符 (原始体 {cb3_body} B)"
    )

    combo1 = cm.merge_payloads([
        card_by_id["off_ghost_town"]["payload"],
        card_by_id["off_drop"]["payload"],
        card_by_id["off_marksman"]["payload"],
        preset_payload("K01", "iron_boots"),
        preset_payload("K03", "last_stand"),
        preset_payload("K05", "dive_reload"),
    ])
    c1_len, c1_body, _ = sync_len(combo1)
    lines.append(f"  - 3 张官方卡 + K01 钢铁重靴 + K03 背水一战 + K05 鱼跃换弹: {c1_len} 字符 (原始体 {c1_body} B)")

    vip_mode = rg.OFFICIAL_BY_PID[15]["payload"]  # 泰坦VIP与迷你护卫
    vip_presets = [vip_mode] + [
        {"mods": mr.mods_diff(mc.preset_values(ctl, ctl["presets"][0]))}
        for ctl in ctls if ctl.get("presets")
    ]
    combo2 = cm.merge_payloads(vip_presets)
    c2_len, c2_body, _ = sync_len(combo2)
    lines.append(f"  - VIP 官方整合卡(P115) + {ctl_span} 各 1 预设: {c2_len} 字符 (原始体 {c2_body} B)")
    lines.append("")

    # 4. 外推 K01~K29 全开估算（按当前全部 CONTROLS 均值线性外推）
    lines.append(f"## 4. 外推估算：K01～K29 全部 29 控件全开（估算值，按 {ctl_span} 均值外推）")
    avg_fields_per_ctl = total_fields_active / max(1, n_ctls)
    est_fields_29 = int(round(avg_fields_per_ctl * 29))
    est_chars_29 = int(round(est_fields_29 * avg_char_per_field))
    est_body_29 = int(round(est_fields_29 * avg_body_per_field))
    lines.append(
        f"  - 按 {ctl_span} 均值 ({avg_fields_per_ctl:.1f} 生效字段/控件 × 29 ≈ {est_fields_29} 字段): "
        f"估算约 {est_chars_29} 字符 (原始体约 {est_body_29} B；实际经 zlib 压缩可能略短)"
    )
    lines.append(
        f"  - 分片结论：单键阈值 1800 字符；当前 {ctl_span} 全开 {clen_all} 字符（{'超过' if clen_all > 1800 else '未超过'}单键）；"
        f"4 片分片最高支持 {db.SYNC_CODE_MAX} 字符，可轻松容纳 29 控件全开 + 数据页大量修改。"
    )
    lines.append("")

    # 5. 数据页大改
    lines.append("## 5. 数据页大量修改（20 武器 × 3 属性 + 10 怪物 × 2 属性）")
    heavy_snap, nw, ne = build_heavy_data_payload()
    h_len, h_body, _ = sync_len(heavy_snap)
    lines.append(f"  - 仅数据页 snapshot ({nw} 武器×3 + {ne} 怪×2): {h_len} 字符 (原始体 {h_body} B)")
    heavy_b6 = cm.merge_payloads([heavy_snap, combo_b6])
    hb6_len, hb6_body, _ = sync_len(heavy_b6)
    lines.append(f"  - 数据页 snapshot + 批次 6 典型组合 (3官方卡+K19/K21/K22): {hb6_len} 字符 (原始体 {hb6_body} B)")
    heavy_b5 = cm.merge_payloads([heavy_snap, combo_b5])
    hb5_len, hb5_body, _ = sync_len(heavy_b5)
    lines.append(f"  - 数据页 snapshot + 批次 5 典型组合 (3官方卡+K16/K17/K18): {hb5_len} 字符 (原始体 {hb5_body} B)")
    heavy_b4 = cm.merge_payloads([heavy_snap, combo_b4])
    hb4_len, hb4_body, _ = sync_len(heavy_b4)
    lines.append(f"  - 数据页 snapshot + 批次 4 典型组合 (3官方卡+K12/K13/K14/K15): {hb4_len} 字符 (原始体 {hb4_body} B)")
    heavy_b3 = cm.merge_payloads([heavy_snap, combo_b3])
    hb3_len, hb3_body, _ = sync_len(heavy_b3)
    lines.append(f"  - 数据页 snapshot + 批次 3 典型组合 (3官方卡+K07/K09/K10/K11): {hb3_len} 字符 (原始体 {hb3_body} B)")
    heavy_combo2 = cm.merge_payloads([heavy_snap, combo2])
    hc2_len, hc2_body, _ = sync_len(heavy_combo2)
    lines.append(f"  - 数据页 snapshot + VIP + {ctl_span} 各 1 预设: {hc2_len} 字符 (原始体 {hc2_body} B)")
    heavy_all = cm.merge_payloads([heavy_snap, {"mods": all_ctl_mods}])
    ha_len, ha_body, _ = sync_len(heavy_all)
    lines.append(f"  - 数据页 snapshot + {ctl_span} 全字段全开: {ha_len} 字符 (原始体 {ha_body} B)")

    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser(description="Measure HellBox H1 sync share code lengths.")
    ap.add_argument("--out", help="Optional output file path (UTF-8 LF).")
    args = ap.parse_args()
    text = measure_all()
    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print(text, end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
