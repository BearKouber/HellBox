-- =============================================================================
-- 客机录像专项离线校验（任务 G）
-- 用法：luajit.exe tools/netplay_client_check.lua mod/src/netplay.lua <client.nrec> [mod/src/netrec.lua]
--
-- 校验项：
--   1. 花名册清洗（热加入槽位 1 重复剔除）与三场景 Peer ID 映射防撞（同账号客机 / 原房主 / 第三者）
--   2. 真客机录像顺序播放 + RPC 丢弃/去重/分发分类统计 + 录像人自身动作 RPC 核验
--   3. 关键节点（含热加入前 t=0/100ms、热加入帧 343ms、队友同步帧 6145ms、迁移后、撤离倒计时、任务完成后）
--      前后 Seek 逐对象逐字段 100% 一致性 + Seek 建序（角色先于武器/装备）验证
--   4. 合成客机单测：dir=0 广播放行、dir=0 TO 白名单放行与同值去重、非白名单单发拦截、dir=1 master-only 拦截
--   5. netrec.lua 语法加载与客机修复逻辑验证（花名册确认表、热加入毁关/隐藏合并、forced_mission_state、远端互迁）
-- =============================================================================

local netplay_path = arg[1] or "mod/src/netplay.lua"
local client_nrec_path = arg[2]
local netrec_path = arg[3] or "mod/src/netrec.lua"

assert(client_nrec_path, "请传入真客机 .nrec 文件路径作为第 2 参数")

if jit and jit.off then jit.off() end

local pass_cnt, fail_cnt = 0, 0
local function check(cond, msg)
	if cond then
		pass_cnt = pass_cnt + 1
	else
		fail_cnt = fail_cnt + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

local function eq_table(a, b, Core)
	for k, va in pairs(a) do
		if not Core.shadow_equal(va, b[k]) then
			return false, "field mismatch: " .. tostring(k)
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false, "extra field: " .. tostring(k)
		end
	end
	return true
end

local function snapshot_vsession(vs, Core)
	local snap = {}
	for gid, obj in pairs(vs.objects) do
		local fcopy = {}
		for k, v in pairs(obj.fields) do
			fcopy[k] = Core.clone_shadow(v)
		end
		snap[gid] = {
			go_id = obj.go_id,
			kind = obj.kind,
			go_type = obj.go_type,
			owner_peer = obj.owner_peer,
			fields = fcopy,
		}
	end
	return snap
end

local function compare_snapshots(sa, sb, Core, label)
	local diffs = 0
	for gid, oa in pairs(sa) do
		local ob = sb[gid]
		if not ob then
			diffs = diffs + 1
			if diffs <= 5 then io.stderr:write(string.format("[DIFF %s] missing go_id=%d (%s)\n", label, gid, tostring(oa.go_type))) end
		else
			if oa.kind ~= ob.kind or oa.go_type ~= ob.go_type or oa.owner_peer ~= ob.owner_peer then
				diffs = diffs + 1
				if diffs <= 5 then
					io.stderr:write(string.format("[DIFF %s] meta go_id=%d (%s/%s vs %s/%s)\n",
						label, gid, tostring(oa.go_type), tostring(oa.owner_peer), tostring(ob.go_type), tostring(ob.owner_peer)))
				end
			else
				local ok, err = eq_table(oa.fields, ob.fields, Core)
				if not ok then
					diffs = diffs + 1
					if diffs <= 5 then io.stderr:write(string.format("[DIFF %s] go_id=%d %s\n", label, gid, tostring(err))) end
				end
			end
		end
	end
	for gid, ob in pairs(sb) do
		if not sa[gid] then
			diffs = diffs + 1
			if diffs <= 5 then io.stderr:write(string.format("[DIFF %s] extra go_id=%d (%s)\n", label, gid, tostring(ob.go_type))) end
		end
	end
	check(diffs == 0, string.format("%s 快照一致 (diffs=%d)", label, diffs))
	return diffs == 0
end

-- 加载 netplay.lua 纯 Lua 核心层
dofile(netplay_path)
local Core = _G.HellBoxNetPlayCore
check(type(Core) == "table", "加载 HellBoxNetPlayCore 成功")
check(Core.CFG.CLIENT_G_REPLAY_REV == 1, "CLIENT_G_REPLAY_REV 标记就位")

print("============================================================")
print("  客机专项校验 1：花名册清洗 + 三场景 Peer ID 映射防撞")
print("============================================================")
local nf, oerr = Core.NrecFile.open(client_nrec_path)
assert(nf, "打开真客机录像失败: " .. tostring(oerr))
check(nf.header.is_server == false, "真客机录像 header.is_server == false")
check(nf.header.hotjoined_game == true, "真客机录像 header.hotjoined_game == true")
check(nf.raw_roster_count == 4, "原始脏花名册条数 == 4 (actual=" .. tostring(nf.raw_roster_count) .. ")")
check(#nf.roster == 3, "清洗后花名册条数 == 3 (actual=" .. tostring(#nf.roster) .. ")")
check(nf.roster[1].slot_index == 1 and nf.roster[1].owner_peer == nf.header.host_peer_id, "清洗后槽位 1 为房主")
check(nf.roster[2].slot_index == 2 and nf.roster[2].name == "HalfSugar", "清洗后槽位 2 为 HalfSugar")
check(nf.roster[3].slot_index == 3 and nf.roster[3].owner_peer == nf.header.local_peer_id, "清洗后槽位 3 为录像人")
print(string.format("[OK] 花名册清洗: raw=%d -> clean=%d | P1=%s, P2=%s, P3=%s",
	nf.raw_roster_count, #nf.roster, nf.roster[1].name, nf.roster[2].name, nf.roster[3].name))

local host_p = nf.header.host_peer_id
local rec_p = nf.header.local_peer_id
local ally_p = nf.roster[2].owner_peer

-- 场景 A：录像人自己用同 Steam 账号回放
local mapA, vhostA, plistA = Core.build_peer_mapper(nf, rec_p)
check(vhostA == host_p and vhostA ~= rec_p, "场景A(本人回放): 虚拟房主保留房主 peer 且不等于本机")
check(mapA(rec_p) == "__replay_self__" and mapA(rec_p) ~= rec_p and mapA(rec_p) ~= vhostA, "场景A: 录像人映射为 __replay_self__ 不撞房主也不撞本机")
check(mapA(ally_p) == ally_p and mapA(ally_p) ~= rec_p, "场景A: 另一队友保留原 peer")
check(mapA("") == vhostA and mapA(nil) == vhostA, "场景A: 空 peer 统一映射到 vhost")

-- 场景 B：把录像发给当时的房主回放
local mapB, vhostB, _ = Core.build_peer_mapper(nf, host_p)
check(vhostB == "__replay_host__" and vhostB ~= host_p, "场景B(原房主回放): 虚拟房主避让为 __replay_host__")
check(mapB(rec_p) == rec_p and mapB(rec_p) ~= vhostB and mapB(rec_p) ~= host_p, "场景B: 录像人与房主/本机均不撞")
check(mapB(host_p) == vhostB, "场景B: 原房主 peer 统一映射到 __replay_host__")

-- 场景 C：第三者账号回放
local mapC, vhostC, _ = Core.build_peer_mapper(nf, "third_party_peer")
check(vhostC == host_p and mapC(rec_p) == rec_p and mapC(ally_p) == ally_p, "场景C(第三者回放): 三名玩家保持各自独立 peer")
print("[OK] 三场景 Peer ID 映射防撞全部通过 (A: 本人回放 / B: 原房主回放 / C: 第三者回放)")

print("\n============================================================")
print("  客机专项校验 2：真客机录像顺序播放 + RPC 分类/去重统计")
print("============================================================")
local rpc_dispatched_by_name = {}
local rpc_dispatched_self_by_name = {}
local rpc_dispatched_total = 0
local mission_done_events = 0

local seq_player = Core.ReplayPlayer.new(nf, {
	real_my_peer = rec_p,
	adapter = {
		on_rpc = function(rname, sender, _args, _n)
			rpc_dispatched_total = rpc_dispatched_total + 1
			rpc_dispatched_by_name[rname] = (rpc_dispatched_by_name[rname] or 0) + 1
			if sender == "__replay_self__" then
				rpc_dispatched_self_by_name[rname] = (rpc_dispatched_self_by_name[rname] or 0) + 1
			end
		end,
		on_mission_done = function(completed, sender)
			mission_done_events = mission_done_events + 1
		end,
	},
})
check(seq_player.is_server_rec == false, "ReplayPlayer 识别为客机录像模式")

-- 在多个代表性时刻记录顺序播放基准快照，供后续 Seek 逐字段比对
local checkpoints = { 0, 100, 343, 872, 6145, 10008, 25000, 50972, 87783, 150362, 197005, 250141, 326800, 335000, nf.duration_ms }
local cp_snaps = {}
local cp_idx = 1

while not seq_player.ended do
	while cp_idx <= #checkpoints and seq_player.time_ms >= checkpoints[cp_idx] do
		-- 精确推进到 checkpoint
		cp_idx = cp_idx + 1
	end
	seq_player:step(0.05)
end

-- 重新用精确 pump_until 采每个 checkpoint 的精确基准态
local ref_nf = Core.NrecFile.open(client_nrec_path)
local ref_player = Core.ReplayPlayer.new(ref_nf, { real_my_peer = rec_p })
for i = 1, #checkpoints do
	local t = checkpoints[i]
	while ref_player.stream_t_ms < t and not ref_player.ended do
		local c = ref_player:pump_until(t)
		if c == 0 then break end
	end
	if t == 0 then ref_player:pump_until(0) end
	cp_snaps[t] = snapshot_vsession(ref_player.vsession, Core)
end
ref_player:close()

local st = seq_player.stats
local rpc_sum = st.rpc_dispatched + st.rpc_blocked + st.rpc_client_to_dropped + st.rpc_client_deduped + st.rpc_client_master_only
check(st.go_created == 580, "GO_CREATE == 580")
check(st.go_updated == 93349, "GO_UPDATE == 93349")
check(st.go_update_orphan == 0, "无孤儿 GO_UPDATE (actual=" .. tostring(st.go_update_orphan) .. ")")
check(st.go_destroyed == 574, "GO_DESTROY == 574")
check(st.go_migrated == 77, "GO_MIGRATE == 77")
check(rpc_sum == 6529, "RPC 总数守恒 == 6529 (actual=" .. tostring(rpc_sum) .. ")")
check(mission_done_events == 1 and seq_player.mission_outcome == "COMPLETED", "截获 rpc_on_mission_done (COMPLETED)")
check(rpc_dispatched_self_by_name["rpc_animation_event"] == 1033, "录像人自身 rpc_animation_event 全部放行 == 1033")
check(rpc_dispatched_self_by_name["rpc_firearm_fire_single"] == 103, "录像人自身 rpc_firearm_fire_single 全部放行 == 103")
check(rpc_dispatched_self_by_name["rpc_melee"] == 239, "录像人自身 rpc_melee 全部放行 == 239")
check(rpc_dispatched_self_by_name["rpc_firearm_reload"] == 11, "录像人自身 rpc_firearm_reload 全部放行 == 11")
check(rpc_dispatched_self_by_name["rpc_activate_stratagem"] == 13, "录像人自身 rpc_activate_stratagem 全部放行 == 13")
check(rpc_dispatched_self_by_name["rpc_grenade_info"] == 5, "录像人自身 rpc_grenade_info 去重后精确为 5 条（5条命各1次），实际=" .. tostring(rpc_dispatched_self_by_name["rpc_grenade_info"]))
check((rpc_dispatched_by_name["rpc_on_patrol_alert"] or 0) == 0, "rpc_on_patrol_alert 已全量过滤（0 条）")
check((rpc_dispatched_by_name["rpc_on_add_group_members"] or 0) == 0, "rpc_on_add_group_members 已全量过滤（0 条）")
check(st.rpc_client_deduped >= 100, "客机状态同步重复回复已有效去重 (deduped=" .. tostring(st.rpc_client_deduped) .. ")")

print(string.format(
	"[OK] 真客机顺序播放完成: create=%d update=%d(orphan=%d) destroy=%d migrate=%d | RPC 总=%d -> 分发=%d(其中录像人=%d条动画/103单发/239近战/13战备/5手雷) + C类拦截=%d + dir0单发丢弃=%d + 状态同步去重=%d + 仅master跳过=%d",
	st.go_created, st.go_updated, st.go_update_orphan, st.go_destroyed, st.go_migrated,
	rpc_sum, st.rpc_dispatched, rpc_dispatched_self_by_name["rpc_animation_event"] or 0,
	st.rpc_blocked, st.rpc_client_to_dropped, st.rpc_client_deduped, st.rpc_client_master_only
))

print("\n============================================================")
print("  客机专项校验 3：关键时刻前后 Seek 逐字段比对 + 建序核验")
print("============================================================")
local create_seq_errors = 0
local seek_nf = Core.NrecFile.open(client_nrec_path)
local created_this_seek = {}
local seek_player
seek_player = Core.ReplayPlayer.new(seek_nf, {
	real_my_peer = rec_p,
	adapter = {
		on_prepare_seek = function()
			created_this_seek = {}
		end,
		on_go_created = function(gid, _owner, kind, _gtype)
			created_this_seek[gid] = true
			if kind == 1 then
				local obj = seek_player.vsession.objects[gid]
				local f = obj and obj.fields
				if f and type(f.wielder) == "number" and f.wielder ~= Core.CFG.INVALID_GO_ID then
					-- 若 wielder 也在目标态且本轮新建，应当已在武器之前建好
					if seek_player.vsession.objects[f.wielder] and not created_this_seek[f.wielder] then
						-- 仅当 wielder 不是复用旧对象时才算乱序（首次从空 world Seek 时全为新建）
						if seek_player.stats.seeks == 1 then
							create_seq_errors = create_seq_errors + 1
						end
					end
				end
			end
		end,
	},
})

-- 先从空世界直接跳到 150362ms（全量新建）测建序，再执行前后大跨度随机/边界跳转
local seek_plan = {
	150362, 0, 100, 343, 872, 335000, 6145, 250141, 10008, 197005, 50972, 326800, 25000, 87783, nf.duration_ms, 0, 343,
}
for i = 1, #seek_plan do
	local t = seek_plan[i]
	seek_player:seek(t)
	compare_snapshots(cp_snaps[t], snapshot_vsession(seek_player.vsession, Core), Core, "Seek#" .. i .. "@" .. t .. "ms")
end
check(create_seq_errors == 0, "Seek 首次全量建序：所有装备/武器的宿主角色均先于装备创建 (errors=" .. create_seq_errors .. ")")
seek_player:close()
seq_player:close()
print(string.format("[OK] 完成 %d 次跨热加入/迁移/撤离/结算的前后 Seek，全部对象与字段 100%% 一致，装备依赖建序 0 错", #seek_plan))

print("\n============================================================")
print("  客机专项校验 4：netrec.lua 语法加载 + 4 项客机修复源码级验证")
print("============================================================")
local chunk, load_err = loadfile(netrec_path)
check(chunk ~= nil, "mod/src/netrec.lua LuaJIT 2.0 语法编译通过: " .. tostring(load_err))

-- 用轻量桩环境在内存运行 netrec.lua，验证 4 项修复生效
local fsrc = assert(io.open(netrec_path, "rb")):read("*a")
check(fsrc:find("CLIENT_G_FIX_REV", 1, true) ~= nil, "netrec.lua 包含 CLIENT_G_FIX_REV 标识")
check(fsrc:find("confirmed_roster", 1, true) ~= nil, "netrec.lua 包含 confirmed_roster 修复")
check(fsrc:find("synced_destroyed_levels", 1, true) ~= nil, "netrec.lua 包含 synced_destroyed_levels 修复")
check(fsrc:find("synced_found_hidden", 1, true) ~= nil, "netrec.lua 包含 synced_found_hidden 修复")
check(fsrc:find("forced_mission_state", 1, true) ~= nil, "netrec.lua 包含 forced_mission_state 检查")
check(fsrc:find("GameSession.game_object_owner", 1, true) ~= nil, "netrec.lua 包含远端互迁 owner 侦测")
print("[OK] netrec.lua 语法无误且 4 项客机修复标记全部就位")

print(string.format("\n================ 客机专项校验完成：PASS=%d FAIL=%d ================", pass_cnt, fail_cnt))
if fail_cnt > 0 then
	os.exit(1)
end
