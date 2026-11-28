#!/usr/bin/env luajit
-- =============================================================================
-- 任务 I（5～8 人房间回放适配）离线专项校验脚本
-- 用法：luajit tools/netplay_mp8_check.lua <netplay.lua> <hellbox_8p.lua> <sim_6p.nrec> [rejoin_4p.nrec]
--
-- 验证内容：
--   1. 模拟 6 人录像：VirtualGameSession 完整出现 6 名玩家（slot 1..6）、6 个潜兵与装备
--   2. 6 人录像前后 Seek 逐字段一致性验证（抽样多时刻前进/后退）
--   3. 镜头切换覆盖 ALL -> P1..P6 -> ALL，实时名字与 UTF-8 中文安全截断
--   4. 开播前槽位容量检查：6 人录像在 4 人模式被拦、8 人模式放行；
--      4 人换槽局（5 条花名册但最大槽位 4）在 4 人模式放行；稀疏槽位（1,3,5）在 4 人模式被拦
--   5. 清理死代码核验 + 加载界面名牌去重与第 5～8 号第二排坐标
--   6. hellbox_8p.lua 在 4 种新模式（rows / small / rows+compact / small+compact）下：
--      回放态与真联机态都不隐藏面板、5~8 号颜色/默认名照常补齐、compact 正确设 always_minimized、回放态不触发本机高亮
-- =============================================================================

local netplay_path = arg[1] or "mod/src/netplay.lua"
local hb8_path = arg[2] or "mod/src/hellbox_8p.lua"
local sim6_path = arg[3]
local rejoin4_path = arg[4]

if not sim6_path then
	io.stderr:write("用法: luajit tools/netplay_mp8_check.lua <netplay.lua> <hellbox_8p.lua> <sim_6p.nrec> [rejoin_4p.nrec]\n")
	os.exit(2)
end

local pass_cnt, fail_cnt = 0, 0
local function check(cond, msg)
	if cond then
		pass_cnt = pass_cnt + 1
	else
		fail_cnt = fail_cnt + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

local function section(title)
	print("\n" .. string.rep("=", 64))
	print("  " .. title)
	print(string.rep("=", 64))
end

dofile(netplay_path)
local Core = _G.HellBoxNetPlayCore
check(type(Core) == "table", "加载 HellBoxNetPlayCore 失败")
check(Core.CFG.MP8_REPLAY_REV == 1, "MP8_REPLAY_REV 标记存在")

-- =============================================================================
-- 校验 1：模拟 6 人录像解析 + VirtualGameSession 6 玩家完整存在
-- =============================================================================
section("校验 1：模拟 6 人录像解析与 VirtualGameSession 6 玩家验证")

local nf6, err6 = Core.NrecFile.open(sim6_path)
check(nf6 ~= nil, "打开 sim_6p.nrec 失败: " .. tostring(err6))
if not nf6 then os.exit(1) end

check(#nf6.roster == 6, "sim_6p.nrec 花名册应为 6 人，实际 " .. tostring(#nf6.roster))
local need6, cnt6, max6 = Core.required_player_slots(nf6)
check(need6 == 6 and cnt6 == 6 and max6 == 6,
	string.format("required_player_slots 应为 (6,6,6)，实际 (%s,%s,%s)", tostring(need6), tostring(cnt6), tostring(max6)))

local pl = Core.ReplayPlayer.new(nf6, { real_my_peer = "__viewer_pc__" })
local seen_pm_slots = {}
local seen_pm_names = {}
local seen_chars_by_peer = {}
local orig_create = pl.vsession.replay_create
pl.vsession.replay_create = function(self, go_id, kind, go_type, owner_peer, fields)
	if go_type == "player_mission" and fields then
		local sl = fields.index
		if sl then
			seen_pm_slots[sl] = go_id
			seen_pm_names[sl] = fields.name
		end
	elseif Core.CoreUtil.is_character_go_type(go_type) then
		seen_chars_by_peer[owner_peer] = (seen_chars_by_peer[owner_peer] or 0) + 1
	end
	return orig_create(self, go_id, kind, go_type, owner_peer, fields)
end

-- 步进到 20 秒检查场上同时存活的 6 名玩家与潜兵
while pl.time_ms < 20000 and not pl.ended do
	pl:step(0.1)
end

local alive_pm_slots = {}
local alive_chars = 0
for _gid, obj in pairs(pl.vsession.objects) do
	if obj.go_type == "player_mission" and obj.fields and obj.fields.index then
		alive_pm_slots[obj.fields.index] = obj
	elseif Core.CoreUtil.is_character_go_type(obj.go_type) then
		alive_chars = alive_chars + 1
	end
end

for slot = 1, 6 do
	check(seen_pm_slots[slot] ~= nil, "全过程缺少 P" .. slot .. " 的 player_mission 对象")
	check(alive_pm_slots[slot] ~= nil, "t=20s 时 VirtualGameSession 缺少 P" .. slot .. " 的 player_mission")
	local av = alive_pm_slots[slot] and alive_pm_slots[slot].fields and alive_pm_slots[slot].fields.avatar_unit
	check(av ~= nil and av ~= Core.CFG.INVALID_GO_ID and pl.vsession.objects[av] ~= nil,
		"t=20s 时 P" .. slot .. " 缺少有效的 avatar_unit 对象 (av=" .. tostring(av) .. ")")
end
check(alive_chars >= 6, "t=20s 时场上存活潜兵角色应 >= 6，实际 " .. tostring(alive_chars))

-- 继续播完到结尾
while not pl.ended do
	pl:step(0.25)
end
local peer_char_cnt = 0
for _p, _c in pairs(seen_chars_by_peer) do peer_char_cnt = peer_char_cnt + 1 end
check(peer_char_cnt >= 6, "出现过潜兵的独立 peer 数应 >= 6，实际 " .. tostring(peer_char_cnt))
print(string.format("[OK] 6 人虚拟会话完整：slots 1..6 均有 player_mission + 存活 avatar_unit，t=20s 存活潜兵=%d，独立潜兵 peer=%d",
	alive_chars, peer_char_cnt))

-- =============================================================================
-- 校验 2：6 人录像前进/后退 Seek 与从头顺播逐字段比对
-- =============================================================================
section("校验 2：模拟 6 人录像前后 Seek 逐字段比对")

local function snap_vsession(vs)
	local out = {}
	for gid, obj in pairs(vs.objects) do
		local fcopy = {}
		for k, v in pairs(obj.fields) do
			fcopy[k] = Core.clone_shadow(v)
		end
		out[gid] = {
			kind = obj.kind,
			go_type = obj.go_type,
			owner_peer = obj.owner_peer,
			fields = fcopy,
		}
	end
	return out
end

local seek_targets = { 5000, 15000, 28000, 42000, 58000 }
local ref_snaps = {}
local nf_ref = Core.NrecFile.open(sim6_path)
local pl_ref = Core.ReplayPlayer.new(nf_ref, { real_my_peer = "__viewer_pc__" })
local prev_t = 0
for _, t_ms in ipairs(seek_targets) do
	-- 每秒步进一次 pump_until，避免单次跨度超过 CFG.MAX_RECORDS_PER_FRAME (8000) 提前截断
	local cur_t = prev_t
	while cur_t < t_ms do
		cur_t = math.min(t_ms, cur_t + 1000)
		pl_ref.time_ms = cur_t
		pl_ref:pump_until(cur_t)
	end
	prev_t = t_ms
	ref_snaps[t_ms] = snap_vsession(pl_ref.vsession)
end
nf_ref:close()

local seek_order = { 42000, 15000, 58000, 5000, 28000, 15000, 58000 }
local mismatch = 0
for _, t_ms in ipairs(seek_order) do
	pl:seek(t_ms)
	local got = pl.vsession.objects
	local ref = ref_snaps[t_ms]
	local ref_cnt, got_cnt = 0, 0
	for gid, robj in pairs(ref) do
		ref_cnt = ref_cnt + 1
		local gobj = got[gid]
		if not gobj or gobj.go_type ~= robj.go_type or gobj.owner_peer ~= robj.owner_peer then
			mismatch = mismatch + 1
		else
			for fn, rv in pairs(robj.fields) do
				if not Core.shadow_equal(rv, gobj.fields[fn]) then
					mismatch = mismatch + 1
				end
			end
			for fn, gv in pairs(gobj.fields) do
				if robj.fields[fn] == nil and gv ~= nil then
					mismatch = mismatch + 1
				end
			end
		end
	end
	for _ in pairs(got) do got_cnt = got_cnt + 1 end
	check(ref_cnt == got_cnt, string.format("t=%dms 对象数不符 ref=%d got=%d", t_ms, ref_cnt, got_cnt))
end
check(mismatch == 0, "6 人录像前后 Seek 存在字段差异: " .. tostring(mismatch))
if mismatch == 0 then
	print(string.format("[OK] 6 人录像 %d 次前进/后退 Seek 全部与顺播 100%% 逐字段一致！", #seek_order))
end

-- =============================================================================
-- 校验 3：镜头切换（ALL -> P1..P6 -> ALL）与 UTF-8 安全截断
-- =============================================================================
section("校验 3：镜头切换 6 人循环与人名 UTF-8 安全显示")

local slots6 = Core.collect_cam_slots(nf6.roster, nil)
check(#slots6 == 6, "collect_cam_slots 应返回 6 个槽位，实际 " .. tostring(#slots6))
local seq = {}
local cur = 0
for _ = 1, 7 do
	cur = Core.next_cam_slot(cur, slots6)
	seq[#seq + 1] = cur
end
check(table.concat(seq, ",") == "1,2,3,4,5,6,0", "6 人镜头循环应为 1,2,3,4,5,6,0，实际 " .. table.concat(seq, ","))

-- 稀疏槽位测试（如 1, 3, 5）
local sparse = Core.collect_cam_slots({ { slot_index = 1 }, { slot_index = 3 }, { slot_index = 5 } }, nil)
local sseq = {}
cur = 0
for _ = 1, 4 do
	cur = Core.next_cam_slot(cur, sparse)
	sseq[#sseq + 1] = cur
end
check(table.concat(sseq, ",") == "1,3,5,0", "稀疏槽位循环应为 1,3,5,0，实际 " .. table.concat(sseq, ","))

-- 2026-11-28 W/A/S/D 换人：只在玩家之间轮、首尾相接、不经过 ALL；从 ALL 出发 S/D 到第一位、W/A 到最后一位
local function walk(start, dir, n)
	local out, c = {}, start
	for _ = 1, n do c = Core.step_cam_slot(c, sparse, dir); out[#out + 1] = c end
	return table.concat(out, ",")
end
check(walk(1, 1, 4) == "3,5,1,3", "S/D 下一位应为 3,5,1,3，实际 " .. walk(1, 1, 4))
check(walk(1, -1, 4) == "5,3,1,5", "W/A 上一位应为 5,3,1,5，实际 " .. walk(1, -1, 4))
check(Core.step_cam_slot(0, sparse, 1) == 1 and Core.step_cam_slot(0, sparse, -1) == 5, "从 ALL 出发应到首 / 末位")
check(Core.step_cam_slot(4, sparse, 1) == 1, "当前槽位不在名单里时 S/D 回到第一位")
check(Core.step_cam_slot(3, {}, 1) == 0, "没有玩家时回 ALL")
-- 开场默认跟录像的人自己（owned），没有就第一位，花名册空回 ALL
check(Core.default_cam_slot({ { slot_index = 2 }, { slot_index = 4, owned = true } }) == 4, "默认跟 owned 的那位")
check(Core.default_cam_slot({ { slot_index = 3 }, { slot_index = 6 } }) == 3, "没有 owned 时跟第一位")
check(Core.default_cam_slot({}) == 0 and Core.default_cam_slot(nil) == 0, "花名册空时回 ALL")
print("[OK] W/A/S/D 换人与开场默认跟录像人")

-- 标签与 UTF-8 截断验证（P6 名字含中文：F. Moreau(测试六号潜兵) -> 前 10 字符为 "F. Moreau(" 或含中文不被劈半）
local lbl0 = Core.format_cam_label(0, nil, nf6.roster)
local lbl5 = Core.format_cam_label(5, nil, nf6.roster)
local lbl6 = Core.format_cam_label(6, nil, nf6.roster)
check(lbl0 == "ALL", "slot 0 标签应为 ALL，实际 " .. tostring(lbl0))
check(lbl5 == "P5:E. Eriksso", "P5 标签不符: " .. tostring(lbl5))
check(lbl6 == "P6:F. Moreau(", "P6 标签不符: " .. tostring(lbl6))

-- 纯中文长昵称截断必须合法 UTF-8（每个汉字 3 字节，10 个字符 = 30 字节）
local zh_name = "转生成为绝地潜兵不小心爱上了M25小姐"
local zh_trunc = Core.utf8_truncate(zh_name, 10)
check(zh_trunc == "转生成为绝地潜兵不小" and #zh_trunc == 30, "UTF-8 中文截断失败: " .. tostring(zh_trunc) .. " len=" .. #zh_trunc)

-- 局内实时 player_go 名字优先于静态 roster（处理中途同槽换人）
local mock_live = {
	[2] = {
		player_go = {
			exists = function() return true end,
			get = function(_, k) if k == "name" then return "新进来的队友" end end,
		},
	},
}
local lbl2_live = Core.format_cam_label(2, mock_live, nf6.roster)
check(lbl2_live == "P2:新进来的队友", "局内实时名应优先于静态 roster，实际 " .. tostring(lbl2_live))
print(string.format("[OK] 镜头 6 人循环通过: ALL -> %s / %s / 中文安全截断=%s / 实时换槽名=%s", lbl5, lbl6, zh_trunc, lbl2_live))

-- =============================================================================
-- 校验 4：开播前槽位容量检查（4 槽拦截 6 人 / 8 槽放行 / 4 人换槽不误拦）
-- =============================================================================
section("校验 4：开播前槽位容量判定")

local ok4, need4, cap4, msg4 = Core.check_slot_capacity(nf6, 4)
check(not ok4 and need4 == 6 and cap4 == 4 and type(msg4) == "string" and msg4:find("8 人房间", 1, true) ~= nil,
	"6 人录像在 4 人模式下必须被拦截并提示 8 人房间，实际: ok=" .. tostring(ok4) .. " msg=" .. tostring(msg4))

local ok8, need8, cap8, msg8 = Core.check_slot_capacity(nf6, 8)
check(ok8 and need8 == 6 and cap8 == 8 and msg8 == nil, "6 人录像在 8 人模式下必须放行")

-- 稀疏 4 人但用了 5 号槽（1,2,3,5）必须在 4 槽模式下被拦截
local fake_slot5 = { roster = { { slot_index = 1 }, { slot_index = 2 }, { slot_index = 3 }, { slot_index = 5 } } }
local ok_s5, need_s5 = Core.check_slot_capacity(fake_slot5, 4)
check(not ok_s5 and need_s5 == 5, "占用 5 号槽位在 4 槽模式下必须被拦截")

if rejoin4_path then
	local nf4r, err4r = Core.NrecFile.open(rejoin4_path)
	check(nf4r ~= nil, "打开 4 人换槽真录像失败: " .. tostring(err4r))
	if nf4r then
		local ok_r4, need_r4 = Core.check_slot_capacity(nf4r, 4)
		check(#nf4r.roster == 5 and ok_r4 and need_r4 == 4,
			string.format("4 人换槽真录像(5条花名册)应被判为 4 槽并在 4 人模式放行，实际 roster=%d need=%s ok=%s",
				#nf4r.roster, tostring(need_r4), tostring(ok_r4)))
		-- 同时测试加载界面按槽位去重
		local dedup4 = Core.dedup_mission_start_players(nf4r.roster)
		check(#dedup4 == 4, "4 人换槽录像加载界面去重后应为 4 张名牌，实际 " .. tostring(#dedup4))
		nf4r:close()
	end
end
print("[OK] 容量拦截逻辑全部通过（6 人在 4 槽拦下、8 槽放行；4 人换槽 5 条花名册放行且加载名牌去重）")

-- =============================================================================
-- 校验 5：死代码清理核验 + 加载界面第 5～8 号第二排坐标
-- =============================================================================
section("校验 5：死代码清理核验 + 加载界面第二排坐标")

check(Core.compute_bar_design_y == nil and Core.CoreUtil.compute_bar_design_y == nil,
	"已弃用的 compute_bar_design_y 必须已删除")
check(Core.CFG.HUD_SOLO_BAR_Y == nil and Core.CFG.HUD_BAR_FLOOR_ROWS == nil and Core.CFG.HUD_BAR_FLOOR_SMALL == nil,
	"已弃用的 HUD_SOLO_BAR_Y / HUD_BAR_FLOOR_* 常量必须已删除")
local f_np_src = assert(io.open(netplay_path, "rb"))
local np_src_text = f_np_src:read("*a")
f_np_src:close()
check(not np_src_text:find('"CAM: "', 1, true), "屏幕上不得再绘制 CAM: 镜头文字")
check(not np_src_text:find("compute_bar_design_y", 1, true), "netplay.lua 不应残留 compute_bar_design_y")

-- 加载界面坐标检查：1..4 在第一排 (y=54)，5..8 在第二排 (y=101) 且 x 在 [-544, 296] 内
local x1, y1 = Core.mission_start_card_pos(1)
local x5, y5 = Core.mission_start_card_pos(5)
local x8, y8 = Core.mission_start_card_pos(8)
check(x1 == -544 and y1 == 54, string.format("加载卡 P1 坐标不符 (%s,%s)", tostring(x1), tostring(y1)))
check(x5 == -544 and y5 == 101, string.format("加载卡 P5 坐标不符 (%s,%s)", tostring(x5), tostring(y5)))
check(x8 == 296 and y8 == 101, string.format("加载卡 P8 坐标不符 (%s,%s)", tostring(x8), tostring(y8)))
print(string.format("[OK] 死代码清理与加载界面坐标验证通过: P1=(%d,%d) P5=(%d,%d) P8=(%d,%d)", x1, y1, x5, y5, x8, y8))

-- =============================================================================
-- 校验 6：hellbox_8p.lua 四种 HUD 模式（rows / small / rows+compact / small+compact）
--        回放态与真联机态均不隐藏任何面板、5～8 号颜色/默认名补齐、回放态无本机高亮
-- =============================================================================
section("校验 6：hellbox_8p.lua 四种模式回放与真联机面板校验")

local fh8 = assert(io.open(hb8_path, "rb"))
local hb8_src_raw = fh8:read("*a")
fh8:close()

local vec3_mt = {}
local function mk_vec3(x, y, z)
	return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec3_mt)
end

for _, cfg in ipairs({ "rows", "small", "rows+compact", "small+compact" }) do
	local is_compact = cfg:find("compact", 1, true) ~= nil
	local is_small = cfg:find("small", 1, true) ~= nil
	local hb8_src = hb8_src_raw:gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"' .. cfg .. '"')
	local orig_draws = 0
	local destroyed_cnt = 0
	local last_pos_p5 = nil
	local rank_bar_seen = nil
	local vanilla_bar = { x = 180, y = 35, z = 35, w = 35 }
	local env = setmetatable({
		HellBox8P = nil,
		HellBoxNetPlayState = { active = false },
		HellBoxLog = function() end,
		BUILD_ENGINE_HASH = "test_hash",
		Application = { time_since_launch = function() return 0 end },
		Color = function(a, r, g, b) return { a, r, g, b } end,
		Vector3 = mk_vec3,
		Vector3Aux = {
			unbox = function(t) return mk_vec3(t.x, t.y, t.z) end,
			box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
		},
		QuaternionAux = { box_elements = function(t, a, b, c, d) return { x = a, y = b, z = c, w = d } end },
		CharacterComponent = { get_hud_state = function() return "normal" end },
		GameSettings = {
			player_colors = { 1, 2, 3, 4 },
			player_names = { "A", "B", "C", "D" },
			room_data_values = {},
			friends_data_values = {},
			multiplayer_filters = {},
		},
		HudSettings = {
			settings = {
				player_hud = {
					spacing = 32,
					margin = { x = 96, y = 54, z = 0 },
					margin_menu = { x = 96, y = 90, z = 0 },
					hud_heights = { map = 230, color_bar = 6, name_bar = 29, minimized = 35, normal = 76 },
					title_info = { name_bar = { color = vanilla_bar } },
				},
			},
		},
		Hud = {
			get_player_hud_pos = function(self, i)
				return mk_vec3(96 + 280 * (i - 1), 54, 0)
			end,
			draw_hud = function(self, _dt, _u, _vp, i)
				orig_draws = orig_draws + 1
				local ppos = self:get_player_hud_pos(i)
				if i == 5 then
					last_pos_p5 = { x = ppos.x * self.hd_gui.ui_scale, y = ppos.y * self.hd_gui.ui_scale }
				end
			end,
			draw_rank_and_title = function(self)
				rank_bar_seen = self and HudSettings and HudSettings.settings.player_hud.title_info.name_bar.color
			end,
		},
		WorldManager = nil,
	}, { __index = _G })
	env._G = env
	env.Hud.draw_rank_and_title = function()
		rank_bar_seen = env.HudSettings.settings.player_hud.title_info.name_bar.color
	end

	local chunk, lerr = loadstring(hb8_src, "hellbox_8p_" .. cfg)
	check(chunk ~= nil, "编译 hellbox_8p.lua (" .. cfg .. ") 失败: " .. tostring(lerr))
	if chunk then
		setfenv(chunk, env)
		local ok_run, rerr = pcall(chunk)
		check(ok_run, "运行 hellbox_8p.lua (" .. cfg .. ") 失败: " .. tostring(rerr))
		check(type(env.HellBox8P) == "table" and env.HellBox8P.on == true, cfg .. " HellBox8P.on 应为 true")
		check(#env.GameSettings.player_colors == 8 and #env.GameSettings.player_names == 8,
			cfg .. " 应补齐 5～8 号玩家颜色与默认名")

		local hud_info = {}
		local map_hd_gui = {}
		for i = 1, 8 do
			hud_info[i] = { width = 248, was_active = true, state = "normal", always_minimized = false }
			map_hd_gui[i] = { ui_scale = 1.0 }
		end
		local fake_hud = setmetatable({
			state_name = "game",
			hd_gui = { ui_scale = 1.0 },
			map_hd_gui = map_hd_gui,
			hud_info = hud_info,
			destroy_gui_objects = function() destroyed_cnt = destroyed_cnt + 1 end,
		}, { __index = env.Hud })
		local remote_p = { player_go = { exists = function() return true end, owned = function() return false end } }

		-- 情况 A：真联机（HellBoxNetPlayState.active == false）-> SOLO 已删，远端面板照常绘制不隐藏
		env.HellBoxNetPlayState.active = false
		fake_hud:draw_hud(0.016, nil, nil, 5, nil, nil, nil, nil, remote_p)
		check(orig_draws == 1 and destroyed_cnt == 0 and fake_hud.hud_info[5]._hb8_hidden == nil,
			cfg .. " 真联机态不应隐藏远端面板")
		check(fake_hud.hud_info[5].always_minimized == is_compact,
			cfg .. " 真联机态 always_minimized 应匹配 compact=" .. tostring(is_compact))

		-- 情况 B：回放中（HellBoxNetPlayState.active == true）-> 同样照常绘制不隐藏，且不触发本机高亮
		env.HellBoxNetPlayState.active = true
		fake_hud:draw_hud(0.016, nil, nil, 5, nil, nil, nil, nil, remote_p)
		check(orig_draws == 2 and destroyed_cnt == 0 and fake_hud.hud_info[5]._hb8_hidden == nil,
			cfg .. " 回放态不应隐藏面板，必须正常绘制")
		fake_hud:draw_rank_and_title(fake_hud.hud_info[5], 248, 76, remote_p, "P5", nil, nil, true, 5)
		check(rank_bar_seen == vanilla_bar, cfg .. " 回放态(owned=false)不应触发本机高亮")

		local exp_y = is_small and 54 or (is_compact and 140 or 181)
		check(last_pos_p5 and math.abs(last_pos_p5.y - exp_y) < 0.01,
			string.format("%s 回放态 P5 y 应为 %d，实际 %s", cfg, exp_y, tostring(last_pos_p5 and last_pos_p5.y)))
	end
end
print("[OK] hellbox_8p.lua 四种模式（rows / small / rows+compact / small+compact）验证全部通过！")

nf6:close()

print(string.format("\n================ 8 人回放专项校验完成：PASS=%d FAIL=%d ================", pass_cnt, fail_cnt))
os.exit(fail_cnt == 0 and 0 or 1)
