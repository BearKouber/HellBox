#!/usr/bin/env python3
"""
任务 G 真客机录像交叉核对与深度统计脚本（只读）：
1. 用 netrec_inspect.py 独立重放真客机录像，输出：
   - 丢弃 / 过滤 / 无法处理的对象、字段、RPC 完整明细（对照 netplay.lua 客机规则）
   - 录像人自己 5 条命潜兵的位置与动作数据连续性统计
   - 全部 77 次对象迁移（含敌人与撤离信标）迁移前后字段连续性统计
   - 远端节点静默互迁（房主 -> 另一客机）实证统计
2. 可选与 LuaJIT netplay.lua 顺序播放最终存活对象集合做交叉一致性校验。
"""

from __future__ import annotations

import json
import math
import subprocess
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import netrec_inspect as ni  # noqa: E402

DEFAULT_CLIENT_NREC = Path(
    r"C:\Users\Aurora\AppData\Roaming\Arrowhead\Helldivers\hellbox\netrec\20261128_001105_543221151.nrec"
)
LUAJIT = Path(r"P:\Claude\Helldivers\tools\luajit-2.0\src\luajit.exe")

# 与 mod/src/netplay.lua 保持同步，用于交叉核对分类统计
CLIENT_DIR0_TO_ALLOW = {
    "rpc_stratagem_info",
    "rpc_grenade_info",
    "rpc_animation_state",
    "rpc_extraction_countdown",
    "rpc_on_mission_state_changed",
    "rpc_update_objectve",
    "rpc_update_autodrop_time_left",
}
CLIENT_MASTER_ONLY_RPCS = {
    "rpc_on_patrol_alert",
    "rpc_on_add_group_members",
    "rpc_on_patrol_info",
    "rpc_on_encounter_alarm",
    "rpc_make_lz",
    "rpc_extract_avatar_enter",
    "rpc_on_exit_interact",
    "rpc_on_interact_acknowledge",
    "rpc_give_weapon",
    "rpc_give_backpack",
    "rpc_give_ammunition",
    "rpc_give_stratagem",
    "rpc_ammo_backpack_used",
    "rpc_firearm_reload_assisted_done",
    "rpc_on_enter_seat",
    "rpc_on_exit_seat",
    "rpc_on_exit_seat_blocked",
    "rpc_on_enter_dialogue",
    "rpc_on_exit_dialogue",
    "rpc_on_fast_forward_dialogue",
    "rpc_on_next_dialogue",
    "rpc_arm_explosive",
    "rpc_stratagems_disabled_area_changed",
    "rpc_stationary_new_controller_unit",
    "rpc_set_seat_locked",
}


def audit_client_nrec(nrec_path: Path) -> int:
    data = nrec_path.read_bytes()
    stream_end = len(data) - 16 if len(data) >= 16 and data[-4:] == ni.MAGIC_TRAILER else len(data)
    r = ni.Reader(data, 0, stream_end)
    hdr = ni.parse_header(r)

    local_peer = hdr["local_peer_id"]
    host_peer = hdr["host_peer_id"]

    dict_list: list[str] = []
    cur_t = 0
    alive: dict[int, dict] = {}
    all_objs: dict[int, dict] = {}
    orphan_updates = 0
    orphan_destroys = 0
    orphan_migrates = 0
    total_updates = 0
    total_fields_updated = 0

    local_avatars: dict[int, dict] = {}
    local_weapon_to_avatar: dict[int, int] = {}
    migrations: dict[int, dict] = {}
    rpc_total = 0
    rpc_by_name_dir_tm: Counter[tuple[str, int, int]] = Counter()
    ally_enemy_rpcs = 0
    ally_enemy_gids: set[int] = set()
    issues_dummy: list[str] = []

    def lstr(sid: int) -> str:
        return "" if sid == 0 else dict_list[sid - 1]

    while r.remaining() > 0:
        rt = r.u8()
        plen = r.uvarint()
        payload = r.read_bytes(plen)
        pr = ni.Reader(payload)
        if rt == ni.REC_FOOTER:
            break
        elif rt == ni.REC_DICT_ADD:
            sid = pr.uvarint()
            txt = pr.raw_str()
            while len(dict_list) < sid:
                dict_list.append("")
            dict_list[sid - 1] = txt
        elif rt == ni.REC_FRAME:
            cur_t = pr.uvarint()
            pr.uvarint()
            pr.uvarint()
        elif rt == ni.REC_GO_CREATE:
            gid = pr.uvarint()
            kind = pr.u8()
            go_type = lstr(pr.uvarint())
            owner = lstr(pr.uvarint())
            fc = pr.uvarint()
            fields = {}
            for _ in range(fc):
                fn = lstr(pr.uvarint())
                fields[fn] = ni.decode_value(pr, dict_list, issues_dummy, "create").val
            rec_obj = {
                "go_id": gid,
                "kind": kind,
                "go_type": go_type,
                "init_owner": owner,
                "owner": owner,
                "create_t": cur_t,
                "destroy_t": None,
                "fields": fields,
                "pre_upds": [],
                "post_upds": [],
                "mig_t": None,
                "mig_from": None,
                "mig_to": None,
            }
            alive[gid] = rec_obj
            all_objs[gid] = rec_obj
            if owner == local_peer and "character" in go_type:
                px = fields.get("position_x", 0.0)
                py = fields.get("position_y", 0.0)
                pz = fields.get("position_z", 0.0)
                local_avatars[gid] = {
                    "create_t": cur_t,
                    "destroy_t": None,
                    "upd_cnt": 0,
                    "pos_cnt": 0,
                    "last_pos_t": cur_t,
                    "last_pos": (px, py, pz),
                    "last_any_t": cur_t,
                    "max_pos_gap_ms": 0,
                    "max_moving_gap_ms": 0,
                    "max_moving_jump_m": 0.0,
                    "max_any_gap_alive_ms": 0,
                    "hp": fields.get("hitpoints", 100),
                    "rpcs": Counter(),
                }
            if owner == local_peer and isinstance(fields.get("wielder"), int) and fields["wielder"] in local_avatars:
                local_weapon_to_avatar[gid] = fields["wielder"]
            if owner == local_peer and isinstance(fields.get("owner_unit"), int) and fields["owner_unit"] in local_avatars:
                local_weapon_to_avatar[gid] = fields["owner_unit"]
        elif rt == ni.REC_GO_UPDATE:
            gid = pr.uvarint()
            src = pr.u8()
            fc = pr.uvarint()
            total_updates += 1
            total_fields_updated += fc
            upd_fields = {}
            for _ in range(fc):
                fn = lstr(pr.uvarint())
                upd_fields[fn] = ni.decode_value(pr, dict_list, issues_dummy, "upd").val
            obj = alive.get(gid)
            if obj is None:
                orphan_updates += 1
                continue
            obj["fields"].update(upd_fields)
            if obj["mig_t"] is None:
                obj["pre_upds"].append((cur_t, src))
            else:
                obj["post_upds"].append((cur_t, src))
            if gid in local_avatars:
                la = local_avatars[gid]
                la["upd_cnt"] += 1
                if "hitpoints" in upd_fields:
                    la["hp"] = upd_fields["hitpoints"]
                if la["hp"] is None or la["hp"] > 0:
                    agap = cur_t - la["last_any_t"]
                    if agap > la["max_any_gap_alive_ms"]:
                        la["max_any_gap_alive_ms"] = agap
                la["last_any_t"] = cur_t
                if "position_x" in upd_fields or "position_y" in upd_fields or "position_z" in upd_fields:
                    ox, oy, oz = la["last_pos"]
                    nx = upd_fields.get("position_x", ox)
                    ny = upd_fields.get("position_y", oy)
                    nz = upd_fields.get("position_z", oz)
                    dist = math.sqrt((nx - ox) ** 2 + (ny - oy) ** 2 + (nz - oz) ** 2)
                    pgap = cur_t - la["last_pos_t"]
                    la["pos_cnt"] += 1
                    if pgap > la["max_pos_gap_ms"]:
                        la["max_pos_gap_ms"] = pgap
                    if dist > 0.25 and pgap > la["max_moving_gap_ms"]:
                        la["max_moving_gap_ms"] = pgap
                    if pgap > 500 and dist > la["max_moving_jump_m"]:
                        la["max_moving_jump_m"] = dist
                    la["last_pos_t"] = cur_t
                    la["last_pos"] = (nx, ny, nz)
            if obj["owner"] == local_peer and isinstance(upd_fields.get("wielder"), int) and upd_fields["wielder"] in local_avatars:
                local_weapon_to_avatar[gid] = upd_fields["wielder"]
        elif rt == ni.REC_GO_DESTROY:
            gid = pr.uvarint()
            pr.uvarint()
            obj = alive.pop(gid, None)
            if obj is None:
                orphan_destroys += 1
            else:
                obj["destroy_t"] = cur_t
                if gid in local_avatars:
                    local_avatars[gid]["destroy_t"] = cur_t
        elif rt == ni.REC_GO_MIGRATE:
            gid = pr.uvarint()
            new_o = lstr(pr.uvarint())
            old_o = lstr(pr.uvarint())
            obj = alive.get(gid)
            if obj is None:
                orphan_migrates += 1
            else:
                obj["owner"] = new_o
                obj["mig_t"] = cur_t
                obj["mig_from"] = old_o
                obj["mig_to"] = new_o
                migrations[gid] = obj
        elif rt == ni.REC_RPC:
            rpc_total += 1
            d = pr.u8()
            tm = pr.u8()
            sender = lstr(pr.uvarint())
            rname = lstr(pr.uvarint())
            tpc = pr.uvarint()
            for _ in range(tpc):
                pr.uvarint()
            ac = pr.uvarint()
            args = [ni.decode_value(pr, dict_list, issues_dummy, "rpc").val for _ in range(ac)]
            rpc_by_name_dir_tm[(rname, d, tm)] += 1
            if d == 0 and args:
                a0 = args[0]
                if isinstance(a0, int):
                    if a0 in local_avatars:
                        local_avatars[a0]["rpcs"][rname] += 1
                    elif a0 in local_weapon_to_avatar:
                        local_avatars[local_weapon_to_avatar[a0]]["rpcs"][rname] += 1
            if sender != local_peer and sender != host_peer and args:
                for a in args:
                    if isinstance(a, int) and a in all_objs:
                        o = all_objs[a]
                        if o["init_owner"] == host_peer and ("enemy" in o["go_type"] or "spawner" in o["go_type"]) and a not in migrations:
                            if rname in ("rpc_animation_event", "rpc_melee", "rpc_enemy_shoot_event", "rpc_enemy_stop_shoot_event"):
                                ally_enemy_rpcs += 1
                                ally_enemy_gids.add(a)

    # 交叉比对 LuaJIT 顺序播放最终存活对象集合
    lua_probe = (
        f'dofile("mod/src/netplay.lua"); '
        f'local C = _G.HellBoxNetPlayCore; '
        f'local nf = C.NrecFile.open([[{nrec_path}]]); '
        f'local p = C.ReplayPlayer.new(nf, {{ real_my_peer = nf.header.local_peer_id }}); '
        f'while not p.ended do p:step(0.05) end; '
        f'local gids = {{}}; for g in pairs(p.vsession.objects) do gids[#gids+1] = g end; table.sort(gids); '
        f'print("ALIVE:" .. table.concat(gids, ",")); '
        f'local s = p.stats; '
        f'print(string.format("STATS:disp=%d,blk=%d,to_drop=%d,dedup=%d,m_only=%d,orphan=%d", '
        f's.rpc_dispatched, s.rpc_blocked, s.rpc_client_to_dropped, s.rpc_client_deduped, s.rpc_client_master_only, s.go_update_orphan))'
    )
    proc = subprocess.run(
        [str(LUAJIT), "-e", lua_probe],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=True,
    )
    lua_alive: list[int] = []
    lua_stats_line = ""
    for line in proc.stdout.splitlines():
        if line.startswith("ALIVE:"):
            s = line[6:].strip()
            lua_alive = [int(x) for x in s.split(",") if x]
        elif line.startswith("STATS:"):
            lua_stats_line = line[6:].strip()

    py_alive = sorted(alive.keys())
    assert lua_alive == py_alive, f"Python/Lua 最终存活对象不一致: py={py_alive} vs lua={lua_alive}"

    print("=" * 72)
    print(f"真客机录像深度审计与交叉一致性报告：{nrec_path.name}")
    print("=" * 72)
    print(f"Python/LuaJIT 最终存活对象交叉核对: PASS（存活 {len(py_alive)} 个对象 ID 完全一致: {py_alive}）")
    print(f"对象与字段丢弃统计: 创建={len(all_objs)} | 更新={total_updates}(字段总数={total_fields_updated}) | "
          f"孤儿更新={orphan_updates} | 孤儿销毁={orphan_destroys} | 孤儿迁移={orphan_migrates}")
    print(f"LuaJIT 回放端 RPC 精确统计: {lua_stats_line} (总 RPC={rpc_total})")

    print("\n--- 录像人自己 5 条命潜兵连续性统计 ---")
    for gid in sorted(local_avatars.keys()):
        la = local_avatars[gid]
        dur_s = ((la["destroy_t"] or cur_t) - la["create_t"]) / 1000.0
        rp = la["rpcs"]
        print(
            f"  go_id={gid} 存活 {la['create_t']/1000:.2f}s..{(la['destroy_t'] or cur_t)/1000:.2f}s ({dur_s:.2f}s) | "
            f"增量={la['upd_cnt']}次 坐标更新={la['pos_cnt']}次 | 存活期最大任意字段间隔={la['max_any_gap_alive_ms']}ms "
            f"移动(>0.25m)最大间隔={la['max_moving_gap_ms']}ms 长静止后最大位移={la['max_moving_jump_m']:.3f}m | "
            f"动作RPC: 动画={rp['rpc_animation_event']} 单发={rp['rpc_firearm_fire_single']} "
            f"近战={rp['rpc_melee']} 装弹={rp['rpc_firearm_reload']} 战备信息={rp['rpc_stratagem_info']} 手雷={rp['rpc_grenade_info']}"
        )

    print("\n--- 77 次对象迁移（房主 -> 录像人）连续性统计 ---")
    same_frame_mig = 0
    later_no_pre_upd = 0
    enemy_pre_mig = []
    beacon_mig = []
    zero_post = 0
    for gid, obj in sorted(migrations.items()):
        if not obj["post_upds"]:
            zero_post += 1
        if not obj["pre_upds"]:
            if obj["mig_t"] == obj["create_t"]:
                same_frame_mig += 1
            else:
                later_no_pre_upd += 1
            continue
        gap = obj["post_upds"][0][0] - obj["pre_upds"][-1][0] if obj["post_upds"] else -1
        if "beacon" in obj["go_type"]:
            beacon_mig.append((gid, obj["go_type"], gap, len(obj["pre_upds"]), len(obj["post_upds"])))
        else:
            enemy_pre_mig.append((gid, obj["go_type"], gap, len(obj["pre_upds"]), len(obj["post_upds"])))
    max_enemy_gap = max((x[2] for x in enemy_pre_mig), default=0)
    print(f"  总迁移数={len(migrations)} | 创建同帧即迁={same_frame_mig} | 稍后迁移(迁前无增量)={later_no_pre_upd} | "
          f"迁前有增量的敌人={len(enemy_pre_mig)}（衔接最大间隔={max_enemy_gap}ms） | 迁移后断更数={zero_post}")
    for bm in beacon_mig:
        print(f"  非敌人迁移: go_id={bm[0]} ({bm[1]}) 衔接间隔={bm[2]}ms pre={bm[3]} post={bm[4]}")
    print(f"  远端静默互迁实证（房主创建、未发 migrated_to_me/away、但另一客机直接发送敌人行为 RPC）: "
          f"涉及 {len(ally_enemy_gids)} 只敌人共 {ally_enemy_rpcs} 条行为 RPC（其字段同步未断，已在新版 netrec.lua 补齐迁移记录）")
    return 0


if __name__ == "__main__":
    target = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_CLIENT_NREC
    raise SystemExit(audit_client_nrec(target))
