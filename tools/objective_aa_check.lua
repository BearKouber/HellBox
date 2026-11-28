-- =============================================================================
-- 防空炮（多物件目标）离线检查脚本（任务 J-1）
-- 用法：luajit.exe tools/objective_aa_check.lua mod/src/netplay.lua <防空炮录像.nrec> [--baseline]
--
-- 检查两层：
--   1) 录像离线证据 + 模拟原版 ObjectiveDestroyObjectComponent / ObjectiveInteractObjectComponent /
--      MissionManager 与 LevelRec 换新，验证顺序播放与来回拖进度时发给游戏几次"目标完成"；
--   2) IntensityScanner 进度条"任务完成"标记：验证 3 门防空炮合并为 1 次（且排除 ignore_objective_logic
--      防空干扰终端）、部分打掉不标完成、多组不同子关卡互不干扰。
-- =============================================================================

if jit and jit.off then
	jit.off()
end

local NETPLAY_PATH = arg[1] or "mod/src/netplay.lua"
local NREC_PATH = arg[2]
local BASELINE_MODE = (arg[3] == "--baseline")
local EXTRA_NREC_PATH = (arg[3] and arg[3] ~= "--baseline") and arg[3] or nil

if not NREC_PATH then
	local appdata = os.getenv("APPDATA") or ""
	NREC_PATH = appdata .. "\\Arrowhead\\Helldivers\\hellbox\\netrec\\20261128_140654_1862102104.nrec"
end

local sformat = string.format
local floor = math.floor
local tconcat = table.concat
local tsort = table.sort

local pass_cnt, fail_cnt = 0, 0
local function check(cond, msg)
	if cond then
		pass_cnt = pass_cnt + 1
	else
		fail_cnt = fail_cnt + 1
		print("[FAIL] " .. tostring(msg))
	end
end

local function fmt_t(ms)
	return sformat("%.2fs (%dms)", (ms or 0) / 1000, floor((ms or 0) + 0.5))
end

_G._HELLBOX_NETPLAY_LOADED = nil
assert(loadfile(NETPLAY_PATH))()
local Core = assert(_G.HellBoxNetPlayCore, "加载 HellBoxNetPlayCore 失败")

print("======================================================================")
print("  防空炮多物件目标离线检查" .. (BASELINE_MODE and "（改前基线）" or "（改后验收）"))
print("======================================================================")
print("脚本: " .. NETPLAY_PATH)
print("录像: " .. NREC_PATH)

local nf, nerr = Core.NrecFile.open(NREC_PATH)
assert(nf, "打开录像失败: " .. tostring(nerr))

-- -----------------------------------------------------------------------------
-- 一、录像原始数据取证：每个任务物件的创建、mission_state=1、RPC 时刻
-- -----------------------------------------------------------------------------
print("\n[1] 录像原始数据取证（防空炮及附属物件）")
nf:seek_to_body_start()
local raw_objs = {}
local raw_events = {}
local cur_t = 0
while true do
	local rt, rec = nf:read_next_record(true)
	if not rt then break end
	if rt == Core.REC.FRAME then
		cur_t = rec.t_ms
	elseif rt == Core.REC.GO_CREATE then
		local lid = rec.fields and rec.fields.identifier
		raw_objs[rec.go_id] = { go_id = rec.go_id, kind = rec.kind, go_type = rec.go_type, lid = lid }
		if rec.go_type and rec.go_type:find("objective", 1, true) then
			print(sformat("  CREATE t=%s go=%d lid=%s type=%s ms=%s hp=%s",
				fmt_t(cur_t), rec.go_id, tostring(lid), tostring(rec.go_type),
				tostring(rec.fields and rec.fields.mission_state),
				tostring(rec.fields and rec.fields.hitpoints)))
		end
	elseif rt == Core.REC.GO_UPDATE then
		local o = raw_objs[rec.go_id]
		if o and o.go_type and o.go_type:find("objective", 1, true) then
			for _, pair in ipairs(rec.updates or {}) do
				if pair[1] == "mission_state" and pair[2] == 1 then
					raw_events[#raw_events + 1] = { t_ms = cur_t, src = "GO_UPDATE.mission_state=1", go_id = o.go_id, lid = o.lid, go_type = o.go_type }
				end
			end
		end
	elseif rt == Core.REC.RPC then
		if rec.rpc_name == "rpc_on_mission_state_changed" or rec.rpc_name == "rpc_update_objectve" then
			local gid = rec.args and rec.args[1]
			local o = gid and raw_objs[gid]
			raw_events[#raw_events + 1] = {
				t_ms = cur_t,
				src = "RPC." .. tostring(rec.rpc_name) .. "(" .. tostring(gid) .. "," .. tostring(rec.args and rec.args[2]) .. ")",
				go_id = gid,
				lid = o and o.lid or nil,
				go_type = o and o.go_type or "?",
			}
		end
	end
end
for i, ev in ipairs(raw_events) do
	print(sformat("  事件#%d t=%s %s go=%s lid=%s type=%s",
		i, fmt_t(ev.t_ms), ev.src, tostring(ev.go_id), tostring(ev.lid), tostring(ev.go_type)))
end

-- -----------------------------------------------------------------------------
-- 二、模拟原版游戏组件（ObjectiveDestroyObjectComponent + ObjectiveInteractObjectComponent
--     + MissionManager）+ 回放端 ReplayPlayer：顺序播放 & 来回拖进度
-- -----------------------------------------------------------------------------
-- 按原版 mission_2x2_cyborgaa_* 结构映射子关卡 Level ID 与 ignore_objective_logic
-- （源码：lua__settings__environment_settings.lua:3234,9872 / unknown_35fbd095777eef03.lua:3）
local LEVEL_META_1862102104 = {
	[1] = { level_gid = 1, ignore = false, name_single = "interact_1", name_plural = "interact_1" },
	[2] = { level_gid = 2, ignore = false, name_single = "hold_1", name_plural = "hold_1" },
	[3] = { level_gid = 3, ignore = false, name_single = "mission_objective_cyborg_aa_single", name_plural = "mission_objective_cyborg_aa" },
	[4] = { level_gid = 3, ignore = false, name_single = "mission_objective_cyborg_aa_single", name_plural = "mission_objective_cyborg_aa" },
	[6] = { level_gid = 3, ignore = true,  name_single = nil, name_plural = nil }, -- gameobject_anti_air_support_central_01
	[7] = { level_gid = 3, ignore = false, name_single = "mission_objective_cyborg_aa_single", name_plural = "mission_objective_cyborg_aa" },
}

local function build_mock_game(player_ref)
	local G = {
		slaves = {}, -- [go_id] = { go_id, lid, go_type, level_gid, ignore, mission_state, forced_mission_state }
		obj_data = {}, -- [comp_lvl_key] = { key, state, last_state, params={0,0}, name }
		dirty_levels = {},
		recovered_lids = {},
		banners = {}, -- { t_ms, key, phase }
		rpc_mission_state_calls = 0,
		suppress_banner = false,
	}

	local function comp_key(s)
		return s.go_type .. "#L" .. tostring(s.level_gid)
	end

	local function ensure_obj_data(s)
		if s.ignore then return nil end
		local k = comp_key(s)
		if not G.obj_data[k] then
			G.obj_data[k] = { key = k, state = "pending", last_state = nil, params = { 0, 0 }, name = s.go_type }
		end
		return G.obj_data[k]
	end

	function G.recompute_and_tick_mm(phase)
		local touched = {}
		local groups = {}
		for _, s in pairs(G.slaves) do
			if not s.ignore then
				local k = comp_key(s)
				touched[k] = true
				local g = groups[k]
				if not g then g = { total = 0, done = 0, failed = false }; groups[k] = g end
				g.total = g.total + 1
				if s.mission_state == 1 or s.forced_mission_state == 1 then
					g.done = g.done + 1
				elseif s.mission_state == 2 or s.forced_mission_state == 2 then
					g.failed = true
				end
			end
		end
		for k, g in pairs(groups) do
			local od = G.obj_data[k]
			if od then
				od.params[1] = g.done
				od.params[2] = g.total
				if g.failed then od.state = "failed"
				elseif g.done == g.total and g.total > 0 then od.state = "complete"
				else od.state = "pending" end
			end
		end
		for k, od in pairs(G.obj_data) do
			if od.last_state ~= od.state then
				if od.last_state ~= nil and od.state == "complete" then
					if not (player_ref.p and player_ref.p.is_seeking) and not G.suppress_banner then
						G.banners[#G.banners + 1] = {
							t_ms = player_ref.p and player_ref.p.stream_t_ms or 0,
							key = k,
							phase = phase,
							params = sformat("%d/%d", od.params[1], od.params[2]),
						}
					end
				end
				od.last_state = od.state
			end
		end
	end

	function G.sync_after_seek(target_objs, mstate_map)
		local touched = {}
		for gid, s in pairs(G.slaves) do
			local tobj = target_objs[gid]
			local tms = tobj and tobj.fields and tobj.fields.mission_state
			local fms = mstate_map and mstate_map[gid]
			if (tms == nil or tms == 0) and (fms == nil or fms == 0) then
				s.forced_mission_state = nil
				s.mission_state = 0
			elseif fms == 1 or tms == 1 then
				if fms == 1 then s.forced_mission_state = 1 end
				s.mission_state = 1
			elseif fms == 2 or tms == 2 then
				if fms == 2 then s.forced_mission_state = 2 end
				s.mission_state = 2
			end
			if not s.ignore then touched[comp_key(s)] = true end
		end
		-- 模拟改后对空 slaves 的复位
		if not BASELINE_MODE then
			for k, od in pairs(G.obj_data) do
				if not touched[k] then
					od.state = "pending"
					od.params[1] = 0
					od.params[2] = 0
				end
			end
		end
		G.suppress_banner = true
		G.recompute_and_tick_mm("seek_sync")
		G.suppress_banner = false
	end

	G.adapter = {
		on_go_created = function(gid, _owner, kind, gtype)
			if kind == 2 and gtype and gtype:find("objective", 1, true) and not gtype:find("extract_lz", 1, true) then
				local obj = player_ref.p.vsession.objects[gid]
				local lid = obj and obj.fields and obj.fields.identifier
				local meta = lid and LEVEL_META_1862102104[lid] or { level_gid = lid or gid, ignore = false }
				local s = {
					go_id = gid,
					lid = lid,
					go_type = gtype,
					level_gid = meta.level_gid,
					ignore = meta.ignore == true,
					mission_state = obj and obj.fields and obj.fields.mission_state or 0,
					forced_mission_state = nil,
				}
				G.slaves[gid] = s
				ensure_obj_data(s)
				if not player_ref.p.is_seeking then
					G.recompute_and_tick_mm("live")
				end
			end
		end,
		on_go_updated = function(gid, updates)
			local s = G.slaves[gid]
			if not s then return end
			for _, pair in ipairs(updates) do
				if pair[1] == "mission_state" then
					s.mission_state = pair[2]
				end
			end
			if not player_ref.p.is_seeking then
				G.recompute_and_tick_mm("live")
			end
		end,
		on_go_destroyed = function(gid)
			G.slaves[gid] = nil
		end,
		on_rpc = function(rname, _sender, args)
			if rname == "rpc_on_mission_state_changed" then
				G.rpc_mission_state_calls = G.rpc_mission_state_calls + 1
				local gid, ms = args[1], args[2]
				local s = gid and G.slaves[gid]
				if s then
					s.forced_mission_state = ms
					if not player_ref.p.is_seeking then
						G.recompute_and_tick_mm("live")
					end
				end
			end
		end,
		on_level_dirty = function(lid) G.dirty_levels[lid] = true end,
		is_level_dirty = function(lid) return G.dirty_levels[lid] == true end,
		on_recover_level_unit = function(lid)
			G.dirty_levels[lid] = nil
			G.recovered_lids[#G.recovered_lids + 1] = lid
		end,
		on_sync_objectives_after_seek = function(target_objs, mstate_map)
			G.sync_after_seek(target_objs, mstate_map)
		end,
	}
	return G
end

print("\n[2] 顺序播放 + 来回拖进度游戏内 MissionManager 目标完成次数验证")
local pref = {}
local game = build_mock_game(pref)
local player = Core.ReplayPlayer.new(nf, { real_my_peer = "spectator", adapter = game.adapter })
pref.p = player

local sc_meta = Core.IntensityScanner.from_nrec(nf, LEVEL_META_1862102104)
sc_meta:run_all()
player:set_level_first_changes(sc_meta.level_first_change_ms)

-- 2a) 完整顺序播放
while not player.ended do
	player:step(0.05)
end
print(sformat("  顺序播放结束: MissionManager 弹出目标完成=%d 次, rpc_on_mission_state_changed=%d 次",
	#game.banners, game.rpc_mission_state_calls))
for i, b in ipairs(game.banners) do
	print(sformat("    横幅#%d t=%s key=%s params=%s phase=%s", i, fmt_t(b.t_ms), b.key, b.params, b.phase))
end
check(#game.banners == 1, "顺序播放防空炮目标应只触发 1 次 MissionManager 完成，实际=" .. tostring(#game.banners))
if #game.banners == 1 then
	check(game.banners[1].t_ms == 69744 and game.banners[1].params == "3/3",
		"唯一完成横幅应在 69744ms (3/3)，实际=" .. tostring(game.banners[1].t_ms) .. " " .. tostring(game.banners[1].params))
end

-- 2b) 来回拖进度（覆盖用户实测轨迹 + 拖回 t=0 + 重播跨过第 3 门炮）
game.banners = {}
local seek_seq = { 45120, 67830, 58280, 48590, 59350, 70080, 80430, 0, 72130, 50000 }
for _, tms in ipairs(seek_seq) do
	player:seek(tms)
	game.recompute_and_tick_mm("post_seek")
end
local aa_od = game.obj_data["level_entity_health_objective_destroy_object#L3"]
print(sformat("  10 次前后 Seek 期间误弹完成横幅=%d 次, 换新次数=%d, 停在 50s 时防空炮状态=%s (%d/%d)",
	#game.banners, #game.recovered_lids,
	tostring(aa_od and aa_od.state), aa_od and aa_od.params[1] or -1, aa_od and aa_od.params[2] or -1))
check(#game.banners == 0, "来回拖进度落地不应误弹目标完成横幅，实际=" .. tostring(#game.banners))
check(aa_od and aa_od.state == "pending" and aa_od.params[1] == 1 and aa_od.params[2] == 3,
	"回拖到 50s 时防空炮进度应精确回退到 pending 1/3")

-- 从 50s 继续顺播到 75s，确认能干净重新触发且只触发 1 次（69744ms）
player.paused = false
while player.time_ms < 75000 and not player.ended do
	player:step(0.05)
end
print(sformat("  从 50s 续播至 75s 弹出目标完成=%d 次 (预期=1 次 @ 69.74s)", #game.banners))
check(#game.banners == 1 and game.banners[1].t_ms == 69744,
	"回拖到 50s 再续播至 75s 应恰好触发 1 次防空炮目标完成 @69744ms")

-- 验证拖回 t=0 时空 slaves 也能把防空炮状态回退为 pending 0/0
player:seek(0)
if not BASELINE_MODE then
	check(aa_od and aa_od.state == "pending" and aa_od.params[1] == 0 and aa_od.params[2] == 0,
		"回拖到 t=0s（关卡实体未建）时防空炮目标应复位为 pending 0/0，实际=" .. tostring(aa_od and aa_od.state))
end

-- -----------------------------------------------------------------------------
-- 三、IntensityScanner 进度条"任务完成"标记验证（运行时 level_meta & 纯离线）
-- -----------------------------------------------------------------------------
print("\n[3] 进度条关键时刻（IntensityScanner）'任务完成'标记统计")
local function collect_obj_markers(sc)
	local out = {}
	for _, m in ipairs(sc.markers or {}) do
		if m.kind == "objective" then
			out[#out + 1] = m
		end
	end
	return out
end

local sc_offline = Core.IntensityScanner.from_nrec(nf)
sc_offline:run_all()
local om_meta = collect_obj_markers(sc_meta)
local om_off = collect_obj_markers(sc_offline)

print(sformat("  带引擎 level_meta: objective 标记=%d 个", #om_meta))
for i, m in ipairs(om_meta) do
	print(sformat("    #%d t=%s go=%s lid=%s type=%s group_total=%s",
		i, fmt_t(m.t_ms), tostring(m.go_id), tostring(m.level_id), tostring(m.go_type), tostring(m.group_total)))
end
print(sformat("  纯离线（无 level_meta）: objective 标记=%d 个", #om_off))
for i, m in ipairs(om_off) do
	print(sformat("    #%d t=%s go=%s lid=%s type=%s group_total=%s",
		i, fmt_t(m.t_ms), tostring(m.go_id), tostring(m.level_id), tostring(m.go_type), tostring(m.group_total)))
end

if not BASELINE_MODE then
	check(#om_meta == 1, "带 level_meta 时防空炮录像应只有 1 个任务完成标记，实际=" .. tostring(#om_meta))
	if #om_meta == 1 then
		check(om_meta[1].t_ms == 69744 and om_meta[1].go_id == 2 and om_meta[1].level_id == 3 and om_meta[1].group_total == 3,
			"唯一完成标记应在第 3 门炮炸毁时刻 69744ms (go=2, lid=3, group_total=3)")
	end
	check(#om_off == 1, "纯离线模式下防空炮录像也应合并为 1 个任务完成标记，实际=" .. tostring(#om_off))
	if #om_off == 1 then
		check(om_off[1].t_ms == 69744 and om_off[1].go_id == 2 and om_off[1].group_total == 3,
			"纯离线模式下唯一完成标记应在 69744ms (go=2, group_total=3)")
	end
end

-- 同 seed 另一局录像（如果存在，3 门炮同时炸 + 另有 2 个单物件目标）
local extra_path = EXTRA_NREC_PATH or ((os.getenv("APPDATA") or "") .. "\\Arrowhead\\Helldivers\\hellbox\\netrec\\20261128_135450_1862102104.nrec")
local nf2 = Core.NrecFile.open(extra_path)
if nf2 then
	local sc2_meta = Core.IntensityScanner.from_nrec(nf2, LEVEL_META_1862102104)
	sc2_meta:run_all()
	local sc2_off = Core.IntensityScanner.from_nrec(nf2)
	sc2_off:run_all()
	local om2_m = collect_obj_markers(sc2_meta)
	local om2_o = collect_obj_markers(sc2_off)
	print(sformat("\n[4] 同 seed 整局录像 (%s): level_meta=%d 个, 离线=%d 个（预期=3: 终端1 + 占点1 + 防空炮3合1）",
		extra_path, #om2_m, #om2_o))
	for i, m in ipairs(om2_m) do
		print(sformat("    #%d t=%s go=%s lid=%s type=%s group_total=%s",
			i, fmt_t(m.t_ms), tostring(m.go_id), tostring(m.level_id), tostring(m.go_type), tostring(m.group_total)))
	end
	if not BASELINE_MODE then
		check(#om2_m == 3, "整局 3 个目标（含 3 门同炸防空炮）应恰好产出 3 个标记，实际=" .. tostring(#om2_m))
		check(#om2_o == 3, "离线模式整局应恰好产出 3 个标记，实际=" .. tostring(#om2_o))
	end
	nf2:close()
end

-- -----------------------------------------------------------------------------
-- 四、合成边界测试：3 门炮只打 2 门（未完成=0）+ 两个独立子关卡各 3 门炮
-- -----------------------------------------------------------------------------
if not BASELINE_MODE then
	print("\n[5] 合成边界测试（半途未完成 / 双独立子关卡 / 热加入已有 1 门炸毁）")
	local function enc_u8(v) return string.char(v % 256) end
	local function enc_u16le(v) return string.char(v % 256, floor(v / 256) % 256) end
	local function enc_u32le(v)
		local b1 = v % 256; local b2 = floor(v / 256) % 256
		local b3 = floor(v / 65536) % 256; local b4 = floor(v / 16777216) % 256
		return string.char(b1, b2, b3, b4)
	end
	local function enc_u64le(v) return enc_u32le(v) .. enc_u32le(0) end
	local function enc_uvarint(v)
		local out = {}
		while v >= 128 do out[#out + 1] = string.char((v % 128) + 128); v = floor(v / 128) end
		out[#out + 1] = string.char(v)
		return tconcat(out)
	end
	local function enc_raw_str(s) return enc_uvarint(#s) .. s end
	local function enc_f32le(v) return enc_u32le(0) end
	local function enc_f64le(v) return enc_u64le(0) end
	local function enc_val(v)
		if type(v) == "number" then
			local zz = v >= 0 and (v * 2) or ((-v) * 2 - 1)
			return enc_u8(Core.VTYPE.INT) .. enc_uvarint(zz)
		elseif type(v) == "boolean" then
			return enc_u8(v and Core.VTYPE.TRUE or Core.VTYPE.FALSE)
		end
		return enc_u8(Core.VTYPE.NIL)
	end

	local chunks, cur_len = {}, 0
	local function push(s) chunks[#chunks + 1] = s; cur_len = cur_len + #s end
	local function emit_rec(rt, pl) push(enc_u8(rt) .. enc_uvarint(#pl) .. pl) end
	local dict_map, dict_list = {}, {}
	local function sid(s)
		if not dict_map[s] then
			dict_list[#dict_list + 1] = s
			dict_map[s] = #dict_list
			emit_rec(Core.REC.DICT_ADD, enc_uvarint(#dict_list) .. enc_raw_str(s))
		end
		return dict_map[s]
	end
	-- Header
	local hp = tconcat({
		enc_u32le(12345), enc_u32le(0), enc_raw_str("planet_test"), enc_u16le(1), enc_u16le(0),
		enc_u8(0), enc_u8(0), enc_u8(1), enc_u8(0), enc_raw_str("g1"), enc_raw_str("p_host"), enc_raw_str("p_host"),
		enc_u8(0),
	})
	push("NREC" .. enc_u16le(1) .. enc_u16le(0) .. enc_u32le(#hp) .. hp)

	local function eframe(t, f) emit_rec(Core.REC.FRAME, enc_uvarint(t) .. enc_uvarint(f)) end
	local function ecreate(gid, kind, gtype, fields)
		local p = { enc_uvarint(gid), enc_u8(kind), enc_uvarint(sid(gtype)), enc_uvarint(sid("p_host")) }
		local ks = {}
		for k in pairs(fields) do ks[#ks + 1] = k end
		tsort(ks)
		p[#p + 1] = enc_uvarint(#ks)
		for _, k in ipairs(ks) do p[#p + 1] = enc_uvarint(sid(k)) .. enc_val(fields[k]) end
		emit_rec(Core.REC.GO_CREATE, tconcat(p))
	end
	local function eupdate(gid, ups)
		local p = { enc_uvarint(gid), enc_u8(0), enc_uvarint(#ups) }
		for _, u in ipairs(ups) do p[#p + 1] = enc_uvarint(sid(u[1])) .. enc_val(u[2]) end
		emit_rec(Core.REC.GO_UPDATE, tconcat(p))
	end

	eframe(100, 6)
	-- 组 A (level_gid=10): 3 门防空炮 (lid=1,2,3)，热加入时 lid=1 已炸(ms=1)，后续打完 lid=2,3 -> 应只在 t=3000 标 1 次
	ecreate(10, 2, "level_entity_health_objective_destroy_object", { identifier = 1, mission_state = 1, hitpoints = -500 })
	ecreate(11, 2, "level_entity_health_objective_destroy_object", { identifier = 2, mission_state = 0, hitpoints = 100 })
	ecreate(12, 2, "level_entity_health_objective_destroy_object", { identifier = 3, mission_state = 0, hitpoints = 100 })
	-- 组 B (level_gid=20): 3 个虫巢 (lid=20,21,22)，只打掉 2 个 -> 未完成，0 次！
	ecreate(20, 2, "level_entity_health_objective_destroy_object", { identifier = 20, mission_state = 0, hitpoints = 100 })
	ecreate(21, 2, "level_entity_health_objective_destroy_object", { identifier = 21, mission_state = 0, hitpoints = 100 })
	ecreate(22, 2, "level_entity_health_objective_destroy_object", { identifier = 22, mission_state = 0, hitpoints = 100 })

	eframe(2000, 120)
	eupdate(11, { { "mission_state", 1 }, { "hitpoints", -500 } })
	eupdate(20, { { "mission_state", 1 }, { "hitpoints", -500 } })
	eframe(3000, 180)
	eupdate(12, { { "mission_state", 1 }, { "hitpoints", -500 } }) -- 组 A 第 3 门炮完成！
	eframe(4000, 240)
	eupdate(21, { { "mission_state", 1 }, { "hitpoints", -500 } }) -- 组 B 仅 2/3，未完成！
	eframe(5000, 300)

	local foff = cur_len
	local fp = {
		enc_u32le(300), enc_u32le(5000), enc_u64le(foff),
		enc_u32le(#dict_list), enc_u32le(5), enc_u32le(6), enc_u32le(4),
		enc_u32le(0), enc_u32le(0), enc_u32le(0), enc_u32le(0), enc_u32le(0),
		enc_u32le(300), enc_f64le(5), enc_f32le(0), enc_f32le(0), enc_u32le(0),
		enc_raw_str("on_exit"), enc_u8(0), enc_u32le(0), enc_u32le(#dict_list),
	}
	for _, s in ipairs(dict_list) do fp[#fp + 1] = enc_raw_str(s) end
	emit_rec(Core.REC.FOOTER, tconcat(fp))
	push(enc_u64le(foff) .. enc_u16le(1) .. enc_u16le(0) .. "NEND")

	local syn_nf = assert(Core.NrecFile.from_string(tconcat(chunks), "syn_aa.nrec"))
	local syn_meta = {
		[1] = { level_gid = 10, ignore = false },
		[2] = { level_gid = 10, ignore = false },
		[3] = { level_gid = 10, ignore = false },
		[20] = { level_gid = 20, ignore = false },
		[21] = { level_gid = 20, ignore = false },
		[22] = { level_gid = 20, ignore = false },
	}
	local sc_syn = Core.IntensityScanner.from_nrec(syn_nf, syn_meta)
	sc_syn:run_all()
	local som = collect_obj_markers(sc_syn)
	print(sformat("  合成边界测试: objective 标记=%d 个（预期=1: 仅组 A @3000ms，组 B 2/3 不标）", #som))
	check(#som == 1 and som[1].t_ms == 3000 and som[1].go_id == 12 and som[1].group_total == 3,
		"合成边界测试应只在组 A 第 3 门炮 @3000ms 产生 1 个完成标记")
	syn_nf:close()
end

nf:close()
print(sformat("\n================ 结果：PASS=%d FAIL=%d ================", pass_cnt, fail_cnt))
if not BASELINE_MODE and fail_cnt > 0 then
	os.exit(1)
end
