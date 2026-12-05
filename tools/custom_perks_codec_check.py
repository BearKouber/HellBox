"""话题 C 离线编解码、双向兼容性、长度预算与 data-live 下发检查。"""
import os
import sys
import zlib
import struct

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "hellbox"))
sys.path.insert(0, os.path.join(ROOT, "mod"))

from pages import custom_modifiers as cm
from pages import custom_perks_spec as cps
from pages import data_blocks as db

FAIL = 0


def check(cond, msg):
    global FAIL
    if cond:
        print(f"  PASS: {msg}")
    else:
        print(f"  FAIL: {msg}")
        FAIL += 1


def main():
    # 1. 构造 8 个满配自定义天赋 + 10 把武器精调 + 常规控件混合负载
    perks = []
    for idx in range(8):
        p = cps.PERK_PRESETS[idx % len(cps.PERK_PRESETS)]
        perks.append({
            "icon": idx,
            "name": f"{p['name']}{idx + 1}",
            "desc": p["desc"],
            "affixes": dict(p["affixes"]),
        })
    wmods = {
        "wep_assaultrifle_01": {"dmg": 1.5, "rof": 1.4, "mag": 2.0, "ap": True, "pierce": "unstoppable", "elem": "burn"},
        "wep_lasershotgun_01": {"dmg": 1.3, "heat": 0.5, "spread": 0.6, "pierce": "unstoppable"},  # beam pierce 应被清洗过滤
        "wep_law_01": {"dmg": 2.5, "mag": 3.0, "res": 3.0, "blast": 1.5},  # EAT-17 mag/res 应被清洗过滤
        "wep_grenadelauncher_01": {"dmg": 1.8, "res": 4.0, "blast": 1.6, "ap": True},
        "wep_arcrifle_01": {"dmg": 1.6, "rof": 2.0, "elem": "stun"},
        "wep_repairtool_01": {"dmg": 2.2, "range": 1.5, "mag": 2.0},
    }
    payload = {
        "mods": {"k01_dmg_in": 1.2, "better_gear_balance": True},
        "custom_perks": perks,
        "weapon_mods": wmods,
    }
    meta = {"name": "职业大乱斗", "desc": "8 职业 + 武器大修", "color_idx": 3}

    # 2. H1 与 81 双格式无损往返
    code_short = cm.encode_code(payload, meta, fmt="short", include_meta=True)
    code_digits = cm.encode_code(payload, meta, fmt="digits", include_meta=True)
    print(f"  INFO: 8 perks + 6 weapon mods -> short len={len(code_short)}, digits len={len(code_digits)}")
    check(len(code_short) <= 1800, f"8 满配天赋 + 6 武器改造短码 <= 1800 ({len(code_short)})")

    meta2, dec = cm.decode_code(code_short)
    _, dec_d = cm.decode_code(code_digits)
    check(meta2["name"] == meta["name"], "元信息名称无损还原")
    check(len(dec["custom_perks"]) == 8, f"自定义天赋数量=8 ({len(dec.get('custom_perks', []))})")
    check(dec["custom_perks"][0]["name"] == perks[0]["name"], "中文天赋名无损还原")
    check(dec["custom_perks"][0]["affixes"] == perks[0]["affixes"], "天赋词条字典无损还原")
    check(dec == dec_d, "H1 短码与 81 纯数字码解码完全一致")

    # 3. 安全清洗规则核查
    check("pierce" not in dec["weapon_mods"]["wep_lasershotgun_01"], "激光武器禁止 pierce 防崩清洗生效")
    check("mag" not in dec["weapon_mods"]["wep_law_01"] and "res" not in dec["weapon_mods"]["wep_law_01"], "EAT-17 禁用 mag/res 清洗生效")
    check("mag" not in dec["weapon_mods"]["wep_repairtool_01"], "REP-80 禁用 mag 清洗生效")
    check(cm.modifier_scope(dec) == "self", "含自定义天赋/武器改造 scope == self")
    # 3.1 新增武器改造词条 + 触发条件清洗与往返检查
    fg_preset = [p for p in cps.PERK_PRESETS if p["key"] == "fortress_gunner"][0]
    fg_code = cm.encode_code({"custom_perks": [fg_preset]}, {"name": "阵地火控"}, fmt="short", include_meta=True)
    _, fg_dec = cm.decode_code(fg_code)
    fg_aff = fg_dec["custom_perks"][0]["affixes"]
    check(fg_aff.get("wep_trigger") == "fortress" and fg_aff.get("wep_ap_tier") == "antitank", "阵地火控预设无损往返 (wep_trigger=fortress, wep_ap_tier=antitank)")
    orphan_clean = cps.clean_custom_perks([{"icon": 0, "name": "孤立条件", "affixes": {"wep_trigger": "fortress"}}])
    check(orphan_clean == [], "仅含 wep_trigger 而无武器词条的天赋自动过滤")

    # 4. 向后兼容模拟：验证老解码器（读完 bit 16 即返回）不受 bit 17/18 影响
    body = cm._pack_body(payload, meta)
    mask, _ = cm._get_varint(body, 0)
    check((mask & (1 << 17)) != 0 and (mask & (1 << 18)) != 0, "bit 17 与 bit 18 独立置位")
    # 模拟老解码器：把 mask 的高两位清零再喂给 _unpack_body，确认前 17 段零报错完全可读
    old_mask_buf = bytearray()
    cm._put_varint(old_mask_buf, mask & ((1 << 17) - 1))
    _, pos_after_mask = cm._get_varint(body, 0)
    old_body = bytes(old_mask_buf) + body[pos_after_mask:]
    old_meta, old_dec = cm._unpack_body(old_body)
    check(old_meta["name"] == meta["name"] and old_dec["mods"]["better_gear_balance"] is True, "老解码器忽略 bit 17/18 无报错")

    # 5. 向前兼容：bit 17 注入未来版本 ver=2 仍可被安全跳过而不崩溃
    fut_sec = bytes([2, 0xAA, 0xBB, 0xCC])
    fut_body = bytearray(old_body)
    # 构造仅带 bit 17 (ver=2) + bit 0 的包
    b_only = bytearray()
    cm._put_varint(b_only, (1 << 0) | (1 << 17))
    cm._put_str(b_only, "未来码")
    cm._put_str(b_only, "")
    b_only.append(0)
    cm._put_varint(b_only, len(fut_sec))
    b_only.extend(fut_sec)
    fmeta, fdec = cm._unpack_body(bytes(b_only))
    check(fmeta["name"] == "未来码" and "custom_perks" not in fdec, "未来版本 bit 17 安全跳过不崩溃")

    # 6. data-live.txt 下发格式检查（零分号/换行注入，不碰 data_live.lua）
    base = db.blank()
    txt = db.live_text(base, custom_merged=dec)
    mods_line = [ln for ln in txt.splitlines() if ln.startswith("mods=")][0]
    check("hb_cperks=" in mods_line and "hb_cweps=" in mods_line, "data-live.txt mods= 行正确包含 hb_cperks 与 hb_cweps")
    # 确保名称含特殊分隔符 ; = | ~ 时转义安全
    evil_perks = [{"icon": 0, "name": "A;B=C|D~E", "desc": "换行\n测试;=", "affixes": {"hp_mult": 1.5}}]
    evil_cmd = cps.custom_perks_command(evil_perks)
    check(";" not in evil_cmd and "=" not in evil_cmd and "\n" not in evil_cmd, "特殊字符 ; = \\n 转义后无注入风险")

    # 7. merge_payloads 合并测试
    merged = cm.merge_payloads([
        {"custom_perks": perks[:2], "weapon_mods": {"wep_assaultrifle_01": {"dmg": 1.5}}},
        {"custom_perks": perks[2:4], "weapon_mods": {"wep_assaultrifle_01": {"dmg": 2.0, "ap": True}}},
    ])
    check(len(merged["custom_perks"]) == 4, "merge_payloads 合并 2+2=4 自定义天赋")
    check(abs(merged["weapon_mods"]["wep_assaultrifle_01"]["dmg"] - 3.0) < 1e-4 and merged["weapon_mods"]["wep_assaultrifle_01"]["ap"] is True, "merge_payloads 武器倍率连乘 1.5×2.0=3.0")

    print(f"RESULT: FAIL={FAIL}")
    return 1 if FAIL else 0


if __name__ == "__main__":
    raise SystemExit(main())
