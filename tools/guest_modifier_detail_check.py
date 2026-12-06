"""客机房间参数详情解析与 UI 对话框自动化测试。

用法：python tools/guest_modifier_detail_check.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "hellbox"))
sys.path.insert(0, os.path.join(ROOT, "mod"))
sys.path.insert(0, ROOT)

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from pages import custom_modifiers as cm

PASS = 0
FAIL = 0


def check(cond, msg):
    global PASS, FAIL
    if cond:
        PASS += 1
    else:
        FAIL += 1
        print(f"FAIL: {msg}", file=sys.stderr)


def main():
    # 1. 全 12 层负载测试（mods 控件/特性卡 + mechanics + world + player + enemy + spawn + weapon + strat_* + custom_perks + weapon_mods + bindings + rules）
    rich_payload = {
        "mods": {
            "k16_spawn_mult": 1.5,
            "k17_champ_pct": 15,
            "turret_mode": "safe",
            "better_gear_balance": True,
            "p_scale_on": True,
            "p_scale": 1.4,
            "p_scale_target": "all_players",
        },
        "mechanics": {
            "boss_on": True,
            "boss_trigger": "kills",
            "boss_kills": 150,
            "boss_min_diff": 9,
            "env_mode": "ghost_town",
        },
        "world": {
            "weather": "blizzard",
            "extract_time": 120,
        },
        "player": {
            "god": "heal",
            "common": {"health_info.health": 2.0},
        },
        "enemy": {
            "common": {"health_info.health": 1.5},
            "ov": {"bug_tank": {"enemy_info.rush_movement_speed": "14"}},
        },
        "spawn": {
            "bugs": {
                "src": {"g": {"mode": "mult", "mult": 2}},
                "cap": -1,
                "spread": 2,
            },
        },
        "weapon": {
            "common": {"damage": 1.5},
            "ov": {"wep_assaultrifle_01": {"weapon_info.power": "120"}},
        },
        "strat_green": {
            "common": {"cooldown_time": 0.5},
            "ov": {"stratagem_turret": {"cooldown_time": "90"}},
        },
        "custom_perks": [
            {
                "icon": 3,
                "name": "测试工程核心",
                "desc": "测试自定义天赋",
                "affixes": {"hp_mult": 1.2, "green_turret_dmg": 1.5, "start_full_ammo": True},
            }
        ],
        "weapon_mods": {
            "wep_assaultrifle_01": {"dmg": 1.4, "ap": "ap"},
        },
        "bindings": [
            {"target": "vip", "effect": "scale", "val": 1.8},
        ],
        "rules": [
            {"event": "kill", "action": "heal_pct", "val": 10, "dur": 0, "chance": 100, "cd": 1},
        ],
    }

    sections = cm.describe_modifier_sections(rich_payload)
    sec_keys = {s["key"] for s in sections}
    for expected in (
        "mechanics", "world", "player", "enemy", "spawn", "weapon",
        "strat_green", "custom_perks", "weapon_mods", "bindings", "rules",
    ):
        check(expected in sec_keys, f"section '{expected}' present, got {sorted(sec_keys)}")
    check(any(k.startswith("mods_") for k in sec_keys), "mods_* sections present")

    all_items = [it for s in sections for it in s["items"]]
    all_text = "\n".join(f"{it.get('group', '')}|{it.get('name', '')}|{it.get('value', '')}|{it.get('default', '')}" for it in all_items)
    check("1.5" in all_text and "15%" in all_text, "control numerical values (1.5, 15%) present in detail items")
    check("×2 (200)" in all_text, "player health multiplier computes effective value ×2 (200)")
    check("破限" in all_text, "spawn uncapped cap shown clearly")
    check("90 秒" in all_text, "stratagem override cooldown formatted with seconds")
    check("测试工程核心" in all_text, "custom perk name and affixes included")
    check("120" in all_text, "weapon override power included")

    # 2. 分享码往返 + resolve_guest_room_details（含卡片 + 额外数据页修改 + 房主武装配置限制）
    card1_payload = {"mods": {"k16_spawn_mult": 1.5, "k17_champ_pct": 15}}
    card1_code = cm.encode_code(card1_payload, {"name": "高难虫潮", "desc": "虫潮测试", "color_idx": 3}, fmt="short", include_meta=True)
    card1 = cm.make_item({"name": "高难虫潮", "desc": "虫潮测试", "color_idx": 3}, card1_payload, code=card1_code, enabled=True)
    card2 = cm.official_cards(["off_better_gear_balance"])[9]
    cards_raw = cm.encode_cards_sync([card1, card2])

    # 合并分享码额外包含房主直接在「数据/难度」页改的怪物血量 ×2
    merged_host_payload = cm.merge_payloads([card1_payload, card2["payload"], {"enemy": {"common": {"health_info.health": 2.0}}}])
    host_code = cm.encode_code(merged_host_payload, None, fmt="short", include_meta=False)

    ginfo = {
        "guest": True,
        "host_name": "TestHost",
        "host_hb": True,
        "plain_room": False,
        "follow": {"split": True},
        "host_play": {"custom": True, "cond": "", "events": ["better_loadout", "split"], "env": ""},
        "host_cmod_cards_raw": cards_raw,
        "host_cmod_code": host_code,
        "host_cam": 0,
    }
    host_rule = {"perk": "perk_fortress_core", "s5": "*"}
    details = cm.resolve_guest_room_details(ginfo, host_rule=host_rule)
    check(len(details["cards"]) == 2, f"decoded 2 host cards, got {len(details['cards'])}")
    check(details["cards"][0]["item_count"] >= 2, "custom card decoded concrete control items")
    check(details["cards"][1]["id"] == "off_better_gear_balance" and details["cards"][1]["item_count"] >= 1,
          "official card decoded concrete items")
    check(details["has_unlinked_data"] is True, "detects extra Data/Hard overrides beyond enabled cards")
    check(any(s["key"] == "enemy" for s in details["merged_sections"]), "merged_sections includes direct enemy HP override")
    check(any(s["key"] == "room_modes" for s in details["all_sections"]), "all_sections includes room_modes (split, better_loadout, loadout rules)")

    # 3. 房主没开任何玩法卡、只在难度页改了数据（cards_raw="" 但 host_cmod_code 非空）
    data_only_code = cm.encode_code({"enemy": {"common": {"health_info.health": 3.0}}}, None, fmt="short", include_meta=False)
    ginfo_data_only = {
        "guest": True, "host_name": "DataHost", "host_hb": True, "plain_room": False,
        "follow": {}, "host_play": {"custom": True, "cond": "", "events": [], "env": ""},
        "host_cmod_cards_raw": "", "host_cmod_code": data_only_code, "host_cam": 0,
    }
    d2 = cm.resolve_guest_room_details(ginfo_data_only)
    check(len(d2["cards"]) == 0 and d2["has_unlinked_data"] is True and d2["mod_items_count"] == 1,
          f"data-only host detected cleanly: cards={len(d2['cards'])}, unlinked={d2['has_unlinked_data']}, cnt={d2['mod_items_count']}")

    # 4. 文本导出格式测试
    txt = cm.format_sections_text(
        "房主「TestHost」房间参数详情", details["all_sections"],
        subtitle="测试副标题", scope_text="客机也要装", rating_text="难度 2/5 · 混乱度 1/5", cards=details["cards"],
    )
    check("高难虫潮" in txt and "×2" in txt and "分头行动" in txt and "原版：" in txt,
          "format_sections_text contains card names, exact values, room modes, and vanilla comparison")

    # 5. 无头 PySide6 弹窗渲染烟雾测试
    from PySide6.QtWidgets import QApplication
    from pages.modifier_dialogs import HostModifierDetailDialog

    app = QApplication.instance() or QApplication([])
    dlg = HostModifierDetailDialog(
        None,
        "房主「TestHost」房间参数详情",
        details["all_sections"],
        subtitle="测试弹窗",
        scope=details["scope"],
        rating=details["rating"],
        cards=details["cards"],
        share_code=details["share_code"],
    )
    check(dlg is not None, "HostModifierDetailDialog constructed cleanly")
    dlg.close()

    # 空节情况（卡片分享码被省略）也不崩
    dlg_empty = HostModifierDetailDialog(None, "修正参数详情 · 空卡", [], extra_note="提示信息")
    check(dlg_empty is not None, "HostModifierDetailDialog handles empty sections cleanly")
    dlg_empty.close()

    print(f"GUEST_MODIFIER_DETAIL_CHECK: PASS={PASS} FAIL={FAIL}")
    if FAIL > 0:
        sys.exit(1)


if __name__ == "__main__":
    main()
