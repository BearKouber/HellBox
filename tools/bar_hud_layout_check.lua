-- =============================================================================
-- 任务 J-2 & 2026-11-29 多人 HUD 离线校验：
--   1) 进度条纯屏幕几何定位 + 自动展开/收起状态机 + 悬停/拖动
--   2) 8 人 HUD 两种摆法（rows / small）× 省略显示（compact）完整仿真：
--      - rows 完整显示 / 省略显示 / 飞船 menu 坐标与 always_minimized
--      - rows 1～4 号开地图时 5～8 号让位（一步到位、收起未完成保持、收完落回、不在场不让位、清缓存+重建且不动 last_state）
--      - small 按在场人数居中（8 人 / 5 人稀疏 / 名单变化清缓存重排 / 空位加入字 / KIA 目标）
--      - 本机玩家名字栏高亮（亮色底+白字、倒地闪红原样、调用后及抛错后还原、非本机不动）
--   3) 进度条 & 8 人 Toast vs 4 种模式（rows / rows+compact / small / small+compact）多分辨率零重叠校验
-- 用法：luajit.exe tools/bar_hud_layout_check.lua mod/src/netplay.lua mod/src/hellbox_8p.lua
-- =============================================================================

if jit and jit.off then
	jit.off()
end

local NETPLAY_PATH = arg[1] or "mod/src/netplay.lua"
local HB8P_PATH = arg[2] or "mod/src/hellbox_8p.lua"

local sformat = string.format
local floor = math.floor
local min = math.min

local pass_cnt, fail_cnt = 0, 0
local function check(cond, msg)
	if cond then
		pass_cnt = pass_cnt + 1
	else
		fail_cnt = fail_cnt + 1
		print("[FAIL] " .. tostring(msg))
	end
end

print("======================================================================")
print("  任务 J-2/J-3 进度条与 8 人 HUD 离线布局/状态机校验")
print("======================================================================")

-- -----------------------------------------------------------------------------
-- 1. 加载 netplay.lua 纯核心层 & 源码文本检查（确保不再画 CAM:）
-- -----------------------------------------------------------------------------
_G._HELLBOX_NETPLAY_LOADED = nil
assert(loadfile(NETPLAY_PATH))()
local Core = assert(_G.HellBoxNetPlayCore, "加载 HellBoxNetPlayCore 失败")
local CFG = Core.CFG

check(CFG.BAR_HIDE_DELAY == 2.0, "BAR_HIDE_DELAY 应为 2.0 秒，实际=" .. tostring(CFG.BAR_HIDE_DELAY))
check(type(Core.compute_bar_layout) == "function", "应导出 Core.compute_bar_layout")
check(type(Core.eval_bar_visibility) == "function", "应导出 Core.eval_bar_visibility")

local f_np = assert(io.open(NETPLAY_PATH, "rb"))
local np_src = f_np:read("*a")
f_np:close()
check(not np_src:find('"CAM: "', 1, true), "netplay.lua 中不应再绘制左上角 'CAM: ' 文字")
check(not np_src:find("max_hud_design_top", 1, true), "netplay.lua 进度条不应再读取 HUD 面板位置来定位")

-- -----------------------------------------------------------------------------
-- 2. 进度条状态机（自动展开/收起、悬停不收、拖动不收；ESC 已改为两下退出不再钉住）
-- -----------------------------------------------------------------------------
print("\n[1] 进度条展开/收起状态机校验")
local lay1080 = Core.compute_bar_layout(1920, 1080)
print(sformat("  1920x1080 进度条: bar=(%d,%d,%dx%d) outer=[%d..%d, %d..%d] slim=(%d,%d,%dx%d)",
	lay1080.bar_x, lay1080.bar_y, lay1080.bar_w, lay1080.bar_h,
	lay1080.outer_x1, lay1080.outer_x2, lay1080.outer_y1, lay1080.outer_y2,
	lay1080.slim_x, lay1080.slim_y, lay1080.slim_w, lay1080.slim_h))

local ui = {
	mx = -1, my = -1, has_mouse = false,
	last_mouse_move = 100.0 - CFG.BAR_HIDE_DELAY - 1,
	dragging = false, bar_visible = false,
}

-- t=100.0 进局首帧记录鼠标初始坐标，不动 -> 保持收起（细黄条）
local v = Core.eval_bar_visibility(ui, 100.0, 500, 500, true, lay1080, false)
check(v == false, "进局首帧鼠标未移动时应为收起态细黄条")

-- t=100.5 鼠标仍不动 -> 仍收起
v = Core.eval_bar_visibility(ui, 100.5, 500, 500, true, lay1080, false)
check(v == false, "鼠标持续不动时应保持收起态")

-- t=101.0 鼠标移动 10px（在空白处）-> 立即展开
v = Core.eval_bar_visibility(ui, 101.0, 510, 500, true, lay1080, false)
check(v == true, "鼠标移动后应立即展开完整进度条")

-- t=102.9 未满 2 秒 -> 仍展开
v = Core.eval_bar_visibility(ui, 102.9, 510, 500, true, lay1080, false)
check(v == true, "停住 1.9s (<2.0s) 时应保持展开")

-- t=103.05 超过 2 秒 -> 自动收起
v = Core.eval_bar_visibility(ui, 103.05, 510, 500, true, lay1080, false)
check(v == false, "空白处停住超过 2.0s 应自动收回细黄条")

-- t=104.0 移动鼠标到进度条内部 -> 展开
local in_x = lay1080.bar_x + 100
local in_y = lay1080.bar_y + 20
v = Core.eval_bar_visibility(ui, 104.0, in_x, in_y, true, lay1080, false)
check(v == true, "移到进度条上应展开")

-- t=115.0 鼠标停在进度条上 11 秒不动 -> 悬停不收
v = Core.eval_bar_visibility(ui, 115.0, in_x, in_y, true, lay1080, false)
check(v == true, "鼠标悬停在进度条上 11s 不动时不应收起")

-- t=115.5 移出进度条到空白处 -> 刷新 last_mouse_move，2s 后才收
v = Core.eval_bar_visibility(ui, 115.5, 500, 500, true, lay1080, false)
check(v == true, "移离进度条当帧仍展开")
v = Core.eval_bar_visibility(ui, 117.6, 500, 500, true, lay1080, false)
check(v == false, "移离进度条后空白处停住 2.1s 应自动收起")

-- 拖动中哪怕鼠标离开进度条且超过 2s -> 不收
ui.dragging = true
v = Core.eval_bar_visibility(ui, 125.0, 500, 500, true, lay1080, false)
check(v == true, "拖动进度条期间不应收起")
ui.dragging = false

-- 2026-11-29：ESC 已改为两下退出回放，不再钉住进度条；刷新 last_mouse_move 展开，超过 BAR_HIDE_DELAY 后自动收回
ui.bar_visible = true
ui.last_mouse_move = 130.0
v = Core.eval_bar_visibility(ui, 131.5, 500, 500, true, lay1080, false)
check(v == true, "第一下 ESC 刷新 last_mouse_move 后 1.5s 内应保持展开")
v = Core.eval_bar_visibility(ui, 132.5, 500, 500, true, lay1080, false)
check(v == false, "ESC 不再钉住，超过 BAR_HIDE_DELAY(2.0s) 后应自动收回")

print("  状态机全部转移通过！")

-- -----------------------------------------------------------------------------
-- 3. 加载并仿真 hellbox_8p.lua 新 HUD（rows / rows+compact / small / small+compact）
-- -----------------------------------------------------------------------------
print("\n[2] 8 人 HUD 新摆法与交互仿真（hellbox_8p.lua）")
local f_8p = assert(io.open(HB8P_PATH, "rb"))
local hb8_src_raw = f_8p:read("*a")
f_8p:close()

local function setup_8p_env(hud_cfg)
	local vec3_mt = {}
	local function mk_vec3(x, y, z)
		return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec3_mt)
	end
	local function mk_color(a, r, g, b)
		return { a = a, r = r, g = g, b = b }
	end
	local orig_color_ref = mk_color
	_G.Color = orig_color_ref
	_G.Vector3 = function(x, y, z) return mk_vec3(x, y, z) end
	_G.Vector3Aux = {
		unbox = function(t) return mk_vec3(t.x, t.y, t.z) end,
		box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
	}
	_G.QuaternionAux = { box_elements = function(t, a, b, c, d) return { x = a, y = b, z = c, w = d } end }
	_G.Application = { time_since_launch = function() return 0 end }
	_G.GameSettings = { player_colors = {}, player_names = {}, room_data_values = {}, friends_data_values = {}, multiplayer_filters = {} }

	local vanilla_bar_color = _G.QuaternionAux.box_elements({}, 180, 35, 35, 35)
	_G.HudSettings = {
		settings = {
			player_hud = {
				spacing = 32,
				margin = { x = 96, y = 54, z = 0 },
				margin_menu = { x = 96, y = 90, z = 0 },
				hud_heights = { map = 230, color_bar = 6, name_bar = 29, minimized = 35, normal = 76 },
				title_info = {
					name_bar = { color = vanilla_bar_color },
				},
			}
		}
	}

	local unit_hud_state = {}
	local err_unit_armed = true
	_G.CharacterComponent = {
		get_hud_state = function(unit)
			if unit == "ERR_UNIT" and err_unit_armed then
				err_unit_armed = false
				error("simulated get_hud_state error")
			end
			return unit_hud_state[unit] or "normal"
		end,
	}

	local destroyed_by_slot = {}
	local join_text_positions = {}
	local rank_seen = {}
	local rank_should_error = false

	local Hud = {}
	function Hud:get_player_hud_pos(i)
		local s = HudSettings.settings.player_hud
		local m = self.state_name == "menu" and s.margin_menu or s.margin
		local x = 0
		for j = 1, i - 1 do
			x = x + self.hud_info[j].width + s.spacing
		end
		return Vector3(m.x + x, m.y, 0)
	end
	function Hud:update(dt, players)
		self.players = players
	end
	function Hud:draw_hud(dt, unit, vp, i, pos, health, inv, char, p)
		local info = self.hud_info[i]
		-- 模拟原版 state / target_height 判定（lua__hud__hud.lua:1301-1376）
		if info.respawn_countdown then
			info.state = "countdown"
		elseif self.state_name == "menu" or self.minimize_huds then
			info.state = "dead"
		else
			info.state = CharacterComponent.get_hud_state(unit)
		end
		local hh = HudSettings.settings.player_hud.hud_heights
		if info.always_minimized then
			info.target_height = hh.minimized
		elseif info.state == "map" then
			info.target_height = hh.map
		elseif info.state == "stratagems" then
			info.target_height = 180
		elseif info.state == "dead" then
			info.target_height = hh.minimized
		else
			info.target_height = hh.normal
		end
		-- 模拟原版 player_hud_pos 缓存（lua__hud__hud.lua:1407-1416）
		local ppos
		if info.player_hud_pos then
			ppos = Vector3Aux.unbox(info.player_hud_pos)
		else
			ppos = self:get_player_hud_pos(i)
			info.player_hud_pos = Vector3Aux.box({ x = 0, y = 0, z = 0 }, ppos)
		end
		info._drawn_pos = { x = ppos.x, y = ppos.y, scale = self.hd_gui.ui_scale }
	end
	function Hud:draw_rank_and_title(info, width, height, player, name, unit, health, force, color_slot)
		local nb = HudSettings.settings.player_hud.title_info.name_bar.color
		rank_seen[#rank_seen + 1] = {
			bar_color = { nb.x, nb.y, nb.z, nb.w },
			name_color = Color(255, 178, 178, 178),
			downed_color = Color(255, 178, 100, 100),
			rank_color = Color(255, 240, 175, 80),
		}
		if rank_should_error then
			error("simulated draw_rank_and_title error")
		end
		return "rank_ok"
	end
	function Hud:draw_kia_transition(dt, info, i, at)
		return self:get_player_hud_pos(i)
	end
	function Hud:destroy_gui_objects(info)
		local slot = info._slot or 0
		destroyed_by_slot[slot] = (destroyed_by_slot[slot] or 0) + 1
	end
	function Hud:pre_update_and_draw_hud(dt, pads, vp, i, p)
		local s = HudSettings.settings.player_hud
		local m = self.state_name == "menu" and s.margin_menu or s.margin
		local w = self.hud_info[i].width
		local x = m.x + (w + s.spacing) * (i - 1)
		local y = m.y + 6
		join_text_positions[i] = { x = x * self.hd_gui.ui_scale, y = y * self.hd_gui.ui_scale }
	end

	_G.Hud = Hud
	_G.HellBox8P = nil
	_G.WorldManager = nil
	_G.HellBoxLog = nil

	local code = hb8_src_raw:gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"' .. hud_cfg .. '"')
	assert(loadstring(code, "@hellbox_8p_" .. hud_cfg))()

	local inst = setmetatable({
		state_name = "game",
		minimize_huds = false,
		hd_gui = { ui_scale = 1.0 },
		map_hd_gui = {},
		hud_info = {},
	}, { __index = Hud })
	for i = 1, 8 do
		inst.hud_info[i] = {
			_slot = i,
			width = 248,
			state = "normal",
			last_state = "normal",
			always_minimized = false,
			was_active = true,
			current_height = 76,
			target_height = 76,
		}
		inst.map_hd_gui[i] = { ui_scale = 1.0 }
	end

	local function make_players(active_set)
		local pls = {}
		for i = 1, 8 do
			local on = active_set == nil or active_set[i] == true
			pls[i] = {
				player_go = {
					exists = function() return on end,
					owned = function() return i == 1 end,
				},
			}
			inst.hud_info[i].was_active = on
		end
		return pls
	end

	local function draw_frame(pls, units)
		inst:update(0.016, pls)
		local panels = {}
		for i = 1, 8 do
			if pls[i].player_go:exists() then
				local u = units and units[i] or ("U" .. i)
				inst:draw_hud(0.016, u, nil, i, nil, nil, nil, nil, pls[i])
				local dp = inst.hud_info[i]._drawn_pos
				if dp then
					local k = dp.scale
					local h = inst.hud_info[i].always_minimized and 35 or 76
					panels[i] = { x = dp.x * k, y = dp.y * k, w = 248 * k, h = h * k, k = k }
				end
			end
		end
		return panels
	end

	return {
		inst = inst,
		unit_hud_state = unit_hud_state,
		destroyed_by_slot = destroyed_by_slot,
		join_pos = join_text_positions,
		rank_seen = rank_seen,
		set_rank_error = function(v) rank_should_error = v end,
		vanilla_bar_color = vanilla_bar_color,
		orig_color_ref = orig_color_ref,
		make_players = make_players,
		draw_frame = draw_frame,
	}
end

-- (2a) rows 完整显示
local env_rows = setup_8p_env("rows")
local pls8_r = env_rows.make_players(nil)
local panels_rows = env_rows.draw_frame(pls8_r)
for i = 1, 4 do
	local p = panels_rows[i]
	check(p and p.x == 96 + 280 * (i - 1) and p.y == 54,
		sformat("rows 完整 P%d 应照原版 (%d,54)，实际=(%s,%s)", i, 96 + 280 * (i - 1), tostring(p and p.x), tostring(p and p.y)))
	check(env_rows.inst.hud_info[i].always_minimized == false, "rows 完整 P" .. i .. " 不应修改 always_minimized")
end
for i = 5, 8 do
	local p = panels_rows[i]
	check(p and p.x == 96 + 280 * (i - 5) and p.y == 181,
		sformat("rows 完整 P%d 应在 (%d,181)，实际=(%s,%s)", i, 96 + 280 * (i - 5), tostring(p and p.x), tostring(p and p.y)))
	check(env_rows.inst.hud_info[i].always_minimized == false, "rows 完整 P" .. i .. " 不应修改 always_minimized")
end
-- 验证老设置 "sides" 宽容落回 rows
local env_legacy = setup_8p_env("sides+solo")
local panels_legacy = env_legacy.draw_frame(env_legacy.make_players(nil))
check(panels_legacy[5] and panels_legacy[5].y == 181 and panels_legacy[5].x == 96,
	"旧配置 sides+solo 应宽容落回 rows 且不藏面板 (P5=(96,181))")

-- (2b) rows + compact 省略显示
local env_rc = setup_8p_env("rows+compact")
local pls8_rc = env_rc.make_players(nil)
local panels_rc = env_rc.draw_frame(pls8_rc)
for i = 1, 4 do
	check(panels_rc[i].y == 54 and env_rc.inst.hud_info[i].always_minimized == true,
		sformat("rows+compact normal P%d 应在 y=54 且 always_minimized=true", i))
end
for i = 5, 8 do
	check(panels_rc[i].y == 140 and env_rc.inst.hud_info[i].always_minimized == true,
		sformat("rows+compact normal P%d 应在 y=140 且 always_minimized=true，实际 y=%s", i, tostring(panels_rc[i].y)))
end
-- compact 下预判 stratagems / map -> always_minimized = false；respawn_countdown / menu / 报错兜底 -> true
env_rc.unit_hud_state["U2"] = "stratagems"
env_rc.unit_hud_state["U3"] = "map"
env_rc.unit_hud_state["U4"] = "map"
env_rc.inst.hud_info[4].respawn_countdown = 3.0
env_rc.draw_frame(pls8_rc, { "ERR_UNIT", "U2", "U3", "U4", "U5", "U6", "U7", "U8" })
check(env_rc.inst.hud_info[1].always_minimized == true, "compact get_hud_state 抛错应安全兜底为 normal -> always_minimized=true")
check(env_rc.inst.hud_info[2].always_minimized == false, "compact 预判 stratagems 时 always_minimized 应为 false")
check(env_rc.inst.hud_info[3].always_minimized == false, "compact 预判 map 时 always_minimized 应为 false")
check(env_rc.inst.hud_info[4].always_minimized == true, "compact respawn_countdown 优先级应高于 map -> always_minimized=true")
-- 还原 P2/P3/P4
env_rc.unit_hud_state["U2"] = "normal"
env_rc.unit_hud_state["U3"] = "normal"
env_rc.unit_hud_state["U4"] = "normal"
env_rc.inst.hud_info[4].respawn_countdown = nil
env_rc.inst.hud_info[3].current_height = 35
env_rc.draw_frame(pls8_rc)

-- (2c) 飞船（state_name = "menu"）rows：5～8 号 y = 90 + 35 + 35 + 16 = 176
local env_menu = setup_8p_env("rows")
env_menu.inst.state_name = "menu"
local panels_menu = env_menu.draw_frame(env_menu.make_players(nil))
for i = 1, 4 do
	check(panels_menu[i].y == 90, sformat("飞船 menu rows P%d 应在 y=90，实际=%s", i, tostring(panels_menu[i].y)))
end
for i = 5, 8 do
	check(panels_menu[i].y == 176, sformat("飞船 menu rows P%d 应在 y=176，实际=%s", i, tostring(panels_menu[i].y)))
end

-- (2d) 地图让位（完整显示 rows 与省略显示 rows+compact 均测试）
local function test_map_lift(cfg_name, rest_y, rest_h)
	local env = setup_8p_env(cfg_name)
	local pls = env.make_players(nil)
	-- 第 1 帧：建立缓存
	local p0 = env.draw_frame(pls)
	for i = 5, 8 do
		check(p0[i].y == rest_y and env.inst.hud_info[i].player_hud_pos.y == rest_y,
			sformat("%s 初始 P%d 应缓存 y=%d", cfg_name, i, rest_y))
		env.inst.hud_info[i].last_state = "normal"
	end
	local d_before = {}
	for i = 5, 8 do d_before[i] = env.destroyed_by_slot[i] or 0 end

	-- 1 号打开地图（target_height = 230）-> 同一帧 5～8 号跳到 335，且清缓存+调 destroy_gui_objects，不动 last_state
	env.unit_hud_state["U1"] = "map"
	local p1 = env.draw_frame(pls)
	check(env.inst.hud_info[1].state == "map" and env.inst.hud_info[1].target_height == 230,
		cfg_name .. " 1 号开地图后 state=map target_height=230")
	for i = 5, 8 do
		check(p1[i].y == 335, sformat("%s 1 号开地图同帧 P%d 应让位到 y=335，实际=%s", cfg_name, i, tostring(p1[i].y)))
		check((env.destroyed_by_slot[i] or 0) == d_before[i] + 1,
			sformat("%s 1 号开地图时 P%d 应清缓存并调 destroy_gui_objects", cfg_name, i))
		check(env.inst.hud_info[i].last_state == "normal", cfg_name .. " 换位不得修改 last_state")
	end

	-- 地图持续打开的下一帧：不得重复重建
	env.draw_frame(pls)
	for i = 5, 8 do
		check((env.destroyed_by_slot[i] or 0) == d_before[i] + 1,
			sformat("%s 地图保持打开期间 P%d 不应每帧重建", cfg_name, i))
	end

	-- 1 号关地图回到 normal，但 current_height 还在 150（未缩完）-> 5～8 号仍在 335，不重建
	env.unit_hud_state["U1"] = "normal"
	env.inst.hud_info[1].current_height = 150
	local p2 = env.draw_frame(pls)
	for i = 5, 8 do
		check(p2[i].y == 335, sformat("%s 地图收起中(h=150) P%d 应保持 y=335，实际=%s", cfg_name, i, tostring(p2[i].y)))
		check((env.destroyed_by_slot[i] or 0) == d_before[i] + 1,
			sformat("%s 地图收起中 P%d 不应触发重建", cfg_name, i))
	end

	-- 1 号 current_height 回到 target（差 < 1）-> 同帧落回 rest_y，清缓存+重建
	env.inst.hud_info[1].current_height = rest_h + 0.5
	local p3 = env.draw_frame(pls)
	for i = 5, 8 do
		check(p3[i].y == rest_y, sformat("%s 地图缩完后 P%d 应落回 y=%d，实际=%s", cfg_name, i, rest_y, tostring(p3[i].y)))
		check((env.destroyed_by_slot[i] or 0) == d_before[i] + 2,
			sformat("%s 地图缩完后 P%d 应清缓存并重建", cfg_name, i))
	end

	-- 1 号不在场（was_active=false）即使 state 残留 map 且 _hb8_map_h 残留 230，也不让位
	env.inst.hud_info[1].state = "map"
	env.inst.hud_info[1]._hb8_map_h = 230
	local pls_no1 = env.make_players({ [2]=true, [3]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true })
	local p4 = env.draw_frame(pls_no1)
	for i = 5, 8 do
		check(p4[i].y == rest_y, sformat("%s 1 号不在场(was_active=false)残留 map 时 P%d 不应让位，实际=%s", cfg_name, i, tostring(p4[i].y)))
	end
end
test_map_lift("rows", 181, 76)
test_map_lift("rows+compact", 140, 35)

-- (2e) small 小一号一排按在场人数居中 + 名单变动清缓存重排
local env_small = setup_8p_env("small")
local pls8_s = env_small.make_players(nil)
local panels_small = env_small.draw_frame(pls8_s)
local s8_left = panels_small[1].x
local s8_right = 1280 - (panels_small[8].x + panels_small[8].w)
check(math.abs(s8_left - s8_right) < 0.01,
	sformat("small 8 人在场应严格居中 (left=%.4f right=%.4f)", s8_left, s8_right))
for i = 1, 7 do
	local gap = panels_small[i + 1].x - (panels_small[i].x + panels_small[i].w)
	check(math.abs(gap - 10) < 0.01, sformat("small 8 人相邻间距应为 10，实际=%.4f", gap))
end
-- 5 人在场（1、2、4、6、7 号）：连续排、居中、顺序按号、缓存被清、last_state 不变
local d_small_before = {}
for _, slot in ipairs({ 1, 2, 4, 6, 7 }) do
	d_small_before[slot] = env_small.destroyed_by_slot[slot] or 0
	env_small.inst.hud_info[slot].last_state = "normal"
end
local pls5 = env_small.make_players({ [1]=true, [2]=true, [4]=true, [6]=true, [7]=true })
local panels_s5 = env_small.draw_frame(pls5)
local active5 = { 1, 2, 4, 6, 7 }
local s5_left = panels_s5[1].x
local s5_right = 1280 - (panels_s5[7].x + panels_s5[7].w)
check(math.abs(s5_left - s5_right) < 0.01,
	sformat("small 5 人在场(1,2,4,6,7)应严格居中 (left=%.4f right=%.4f)", s5_left, s5_right))
for idx = 1, #active5 - 1 do
	local a, b = active5[idx], active5[idx + 1]
	local gap = panels_s5[b].x - (panels_s5[a].x + panels_s5[a].w)
	check(panels_s5[a].x < panels_s5[b].x and math.abs(gap - 10) < 0.01,
		sformat("small 5 人 P%d->P%d 应顺序连续间距=10，实际=%.4f", a, b, gap))
end
for _, slot in ipairs(active5) do
	check((env_small.destroyed_by_slot[slot] or 0) == d_small_before[slot] + 1,
		sformat("small 8->5 人变位后 P%d 应清缓存并调 destroy_gui_objects", slot))
	check(env_small.inst.hud_info[slot].last_state == "normal", "small 换位不得修改 last_state")
end
-- 名单再变（2 号离开 -> 1、4、6、7 四人）：再重排居中
local pls4 = env_small.make_players({ [1]=true, [4]=true, [6]=true, [7]=true })
local panels_s4 = env_small.draw_frame(pls4)
local s4_left = panels_s4[1].x
local s4_right = 1280 - (panels_s4[7].x + panels_s4[7].w)
check(math.abs(s4_left - s4_right) < 0.01,
	sformat("small 4 人在场(1,4,6,7)应重新居中 (left=%.4f right=%.4f)", s4_left, s4_right))
check((env_small.destroyed_by_slot[1] or 0) == d_small_before[1] + 2,
	"small 5->4 人变位后 P1 应再次清缓存并重建")
-- small 空位「按 A 加入」位置应落在 order 右侧对应位置
local empty_p3 = { player_go = { exists = function() return false end, owned = function() return false end } }
env_small.inst:pre_update_and_draw_hud(0.016, {}, nil, 3, empty_p3)
check(env_small.join_pos[3] and env_small.join_pos[3].x > panels_s4[7].x + panels_s4[7].w,
	"small 空位加入文字应排在在场玩家右侧")
-- small+compact
local env_sc = setup_8p_env("small+compact")
local panels_sc = env_sc.draw_frame(env_sc.make_players(nil))
check(panels_sc[1].h == 35 * 0.58 and env_sc.inst.hud_info[1].always_minimized == true,
	"small+compact 普通状态 always_minimized=true 且面板高度为 35*0.58")

-- (2f) 本机玩家名字栏更亮（正常调用、抛错还原、非本机原样）
local env_hl = setup_8p_env("rows")
local p_local = { player_go = { exists = function() return true end, owned = function() return true end } }
local p_remote = { player_go = { exists = function() return true end, owned = function() return false end } }
local ret_loc = env_hl.inst:draw_rank_and_title(env_hl.inst.hud_info[1], 248, 76, p_local, "Me", "U1", nil, true, 1)
check(ret_loc == "rank_ok", "本机玩家 draw_rank_and_title 返回值应透传")
local s_loc = env_hl.rank_seen[1]
check(s_loc.bar_color[1] == 200 and s_loc.bar_color[2] == 80 and s_loc.bar_color[3] == 80 and s_loc.bar_color[4] == 80,
	"本机玩家名字条底色应为 (200,80,80,80)")
check(s_loc.name_color.a == 255 and s_loc.name_color.r == 255 and s_loc.name_color.g == 255 and s_loc.name_color.b == 255,
	"本机玩家 Color(255,178,178,178) 应返回纯白 (255,255,255,255)")
check(s_loc.downed_color.a == 255 and s_loc.downed_color.r == 178 and s_loc.downed_color.g == 100 and s_loc.downed_color.b == 100,
	"本机玩家倒地闪红 Color(255,178,100,100) 应原样返回")
check(s_loc.rank_color.a == 255 and s_loc.rank_color.r == 240 and s_loc.rank_color.g == 175 and s_loc.rank_color.b == 80,
	"本机玩家军衔金字 Color(255,240,175,80) 应原样返回")
check(HudSettings.settings.player_hud.title_info.name_bar.color == env_hl.vanilla_bar_color and _G.Color == env_hl.orig_color_ref,
	"本机玩家 draw_rank_and_title 结束后 name_bar.color 和全局 Color 必须还原")

-- 原版抛错时也必须还原
env_hl.set_rank_error(true)
local ok_err, err_msg = pcall(env_hl.inst.draw_rank_and_title, env_hl.inst, env_hl.inst.hud_info[1], 248, 76, p_local, "Me", "U1", nil, true, 1)
check(not ok_err and tostring(err_msg):find("simulated draw_rank_and_title error", 1, true) ~= nil,
	"draw_rank_and_title 原版抛错应继续抛出")
check(HudSettings.settings.player_hud.title_info.name_bar.color == env_hl.vanilla_bar_color and _G.Color == env_hl.orig_color_ref,
	"draw_rank_and_title 抛错后 name_bar.color 和全局 Color 也必须还原")
env_hl.set_rank_error(false)

-- 非本机玩家看到的是原版值
env_hl.inst:draw_rank_and_title(env_hl.inst.hud_info[2], 248, 76, p_remote, "Ally", "U2", nil, true, 2)
local s_rem = env_hl.rank_seen[#env_hl.rank_seen]
check(s_rem.bar_color[1] == 180 and s_rem.bar_color[2] == 35 and s_rem.bar_color[3] == 35 and s_rem.bar_color[4] == 35,
	"非本机玩家名字条底色应保持原版 (180,35,35,35)")
check(s_rem.name_color.a == 255 and s_rem.name_color.r == 178 and s_rem.name_color.g == 178 and s_rem.name_color.b == 178,
	"非本机玩家名字字色应保持原版 (255,178,178,178)")
print("  rows / rows+compact / menu / map 让位 / small 居中 / 本机高亮 全部通过！")

-- -----------------------------------------------------------------------------
-- 4. 全分辨率 × 4 种 8 人摆法：进度条外框 & Toast vs 全部 8 块 HUD 面板外框 2D 零重叠校验
-- -----------------------------------------------------------------------------
print("\n[3] 进度条 vs 4 种 8 人 HUD 模式零重叠校验（多分辨率）")
local resolutions = {
	{ 1920, 1080, "1080p 16:9" },
	{ 1280, 720,  "720p 16:9" },
	{ 2560, 1440, "1440p 16:9" },
	{ 2560, 1080, "1080p 21:9" },
	{ 1920, 1200, "1200p 16:10" },
}
local modes = {
	{ "rows",          panels_rows },
	{ "rows+compact",  panels_rc },
	{ "small",         panels_small },
	{ "small+compact", panels_sc },
}

local function rects_overlap(ax1, ay1, ax2, ay2, bx1, by1, bx2, by2)
	return ax1 < bx2 and ax2 > bx1 and ay1 < by2 and ay2 > by1
end

for _, r in ipairs(resolutions) do
	local sw, sh, label = r[1], r[2], r[3]
	local lay = Core.compute_bar_layout(sw, sh)
	-- 按原版 HdGui:init 换算（ui_scale_user=1.0；【源码】lua__gui__hd_gui.lua:40-44）
	local ui_scale = min(sw / 1280, sh / 720)
	local off_x = (sw - 1280 * ui_scale) * 0.5
	local off_y = (sh - 720 * ui_scale) * 0.5
	for _, m in ipairs(modes) do
		local mname, panels = m[1], m[2]
		local min_gap_y = 99999
		for i = 1, 8 do
			local p = panels[i]
			-- 含 basicbox_01 外框（左-2、右+2、下-1、上+1，缩放乘 p.k * ui_scale）
			local px1 = off_x + (p.x - 2 * p.k) * ui_scale
			local py1 = off_y + (p.y - 1 * p.k) * ui_scale
			local px2 = off_x + (p.x + p.w + 2 * p.k) * ui_scale
			local py2 = off_y + (p.y + p.h + 1 * p.k) * ui_scale
			local ov_bar = rects_overlap(lay.outer_x1, lay.outer_y1, lay.outer_x2, lay.outer_y2, px1, py1, px2, py2)
			local ov_slim = rects_overlap(lay.slim_x, lay.slim_y, lay.slim_x + lay.slim_w, lay.slim_y + lay.slim_h, px1, py1, px2, py2)
			check(not ov_bar, sformat("%s %s P%d 与展开进度条重叠！bar_top=%.1f panel_bot=%.1f", label, mname, i, lay.outer_y2, py1))
			check(not ov_slim, sformat("%s %s P%d 与收起细黄条重叠！", label, mname, i))
			local gap = py1 - lay.outer_y2
			if gap < min_gap_y then min_gap_y = gap end
		end
		if sw == 1920 and sh == 1080 then
			print(sformat("  %s | %-5s: 进度条外框 y=[%d..%d], 最低面板框底 y=%.1f, 垂直净空隙=%.1fpx (0重叠)",
				label, mname, lay.outer_y1, lay.outer_y2, lay.outer_y2 + min_gap_y, min_gap_y))
		end
	end

	-- 校验 8 人模式 Toast（典型宽 480*bs、高 30*bs，含外框 ±2/±1）与全部 8 块面板及中央大图标零重叠
	if type(Core.compute_toast_y) == "function" then
		local bs = lay.bs
		local tw = floor(480 * bs + 0.5)
		local th = floor((CFG.BAR_FONT_SIZE + CFG.TOAST_PAD_Y_DESIGN * 2) * bs + 0.5)
		local ty_8p = Core.compute_toast_y(sw, sh, lay, false, true)
		local tx1 = floor((sw - tw) * 0.5) - 2
		local tx2 = floor((sw + tw) * 0.5) + 2
		local ty1 = ty_8p - 1
		local ty2 = ty_8p + th + 1
		local icon_box = floor(CFG.PLAY_ICON_BOX_DESIGN * bs + 0.5)
		local icon_bot = floor(sh * 0.5 - icon_box * 0.5) - 1
		check(ty2 < icon_bot, sformat("%s Toast 顶边(%.1f) 应低于中央大图标外框底边(%.1f)", label, ty2, icon_bot))
		for _, m in ipairs(modes) do
			local mname, panels = m[1], m[2]
			for i = 1, 8 do
				local p = panels[i]
				local px1 = off_x + (p.x - 2 * p.k) * ui_scale
				local py1 = off_y + (p.y - 1 * p.k) * ui_scale
				local px2 = off_x + (p.x + p.w + 2 * p.k) * ui_scale
				local py2 = off_y + (p.y + p.h + 1 * p.k) * ui_scale
				check(not rects_overlap(tx1, ty1, tx2, ty2, px1, py1, px2, py2),
					sformat("%s %s P%d 与 8人 Toast 重叠！toast=[%.0f..%.0f, %.0f..%.0f] panel=[%.0f..%.0f, %.0f..%.0f]",
						label, mname, i, tx1, tx2, ty1, ty2, px1, px2, py1, py2))
			end
		end
		if sw == 1920 and sh == 1080 then
			local ty_4p = Core.compute_toast_y(sw, sh, lay, false, false)
			local ty_hid = Core.compute_toast_y(sw, sh, lay, true, true)
			print(sformat("  1080p Toast 定位: HUD隐藏 y=%d, <=4人 y=%d, 5~8人 y=%d..%d (中央大图标外框底=%d, 净空=%dpx)",
				ty_hid, ty_4p, ty1, ty2, icon_bot, icon_bot - ty2))
		end
	end
end

print(sformat("\n================ 结果：PASS=%d FAIL=%d ================", pass_cnt, fail_cnt))
if fail_cnt > 0 then
	os.exit(1)
end
