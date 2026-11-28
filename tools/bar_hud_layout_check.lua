-- =============================================================================
-- 任务 J-2 & J-3 离线校验：
--   1) 进度条纯屏幕几何定位 + 自动展开/收起状态机 + 悬停/拖动/ESC 钉住 + 去除 CAM: 文字
--   2) 8 人 HUD 第三种摆法 sides（左右两列）完整仿真（含 1~4/5~8 位置、solo、空位加入字、
--      KIA 动画目标点、NPC 对话框回退）+ 三种摆法下与进度条零重叠 2D 碰撞校验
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
-- 3. 加载并仿真 hellbox_8p.lua 三种 HUD 摆法（rows / small / sides）+ solo
-- -----------------------------------------------------------------------------
print("\n[2] 8 人 HUD 三种摆法仿真（hellbox_8p.lua）")
local f_8p = assert(io.open(HB8P_PATH, "rb"))
local hb8_src_raw = f_8p:read("*a")
f_8p:close()

local function run_8p_mode(hud_cfg)
	-- 构造最小 Bitsquid/HD1 模拟环境
	local vec3_mt = {}
	local function mk_vec3(x, y, z)
		return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec3_mt)
	end
	_G.Vector3 = function(x, y, z) return mk_vec3(x, y, z) end
	_G.Vector3Aux = {
		unbox = function(t) return mk_vec3(t.x, t.y, t.z) end,
		box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
	}
	_G.QuaternionAux = { box_elements = function(t, a, b, c, d) return { a, b, c, d } end }
	_G.Application = { time_since_launch = function() return 0 end }
	_G.GameSettings = { player_colors = {}, player_names = {}, room_data_values = {}, friends_data_values = {}, multiplayer_filters = {} }
	_G.HudSettings = {
		settings = {
			player_hud = {
				spacing = 32,
				margin = { x = 96, y = 54, z = 0 },
				margin_menu = { x = 96, y = 90, z = 0 },
				hud_heights = { map = 230, color_bar = 6, name_bar = 29, minimized = 35, normal = 76 },
			}
		}
	}

	local destroyed_calls = {}
	local join_text_positions = {}
	local dialogue_pos_seen = nil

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
	function Hud:draw_hud(dt, unit, vp, i, pos, health, inv, char, p)
		local ppos = self:get_player_hud_pos(i)
		self.hud_info[i]._drawn_pos = { x = ppos.x, y = ppos.y, scale = self.hd_gui.ui_scale }
	end
	function Hud:draw_kia_transition(dt, info, i, at)
		return self:get_player_hud_pos(i)
	end
	function Hud:draw_dialogue()
		dialogue_pos_seen = self:get_player_hud_pos(1)
		return dialogue_pos_seen
	end
	function Hud:destroy_gui_objects(info)
		destroyed_calls[#destroyed_calls + 1] = info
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
		hd_gui = { ui_scale = 1.0 },
		map_hd_gui = {},
		hud_info = {},
	}, { __index = Hud })
	for i = 1, 8 do
		inst.hud_info[i] = { width = 248, state = "normal" }
		inst.map_hd_gui[i] = { ui_scale = 1.0 }
	end

	local panels = {}
	for i = 1, 8 do
		local p = { player_go = { exists = function() return true end, owned = function() return i == 1 end } }
		inst:draw_hud(0.016, nil, nil, i, nil, nil, nil, nil, p)
		local dp = inst.hud_info[i]._drawn_pos
		if dp then
			-- 还原为设计分辨率 1280x720 坐标与尺寸（考虑 small 模式的 ui_scale）
			local k = dp.scale
			panels[i] = {
				x = dp.x * k,
				y = dp.y * k,
				w = 248 * k,
				h = 76 * k,
				k = k,
			}
		end
	end

	-- 测空位「按 A 加入」位置
	for i = 1, 8 do
		local empty_p = { player_go = { exists = function() return false end, owned = function() return false end } }
		inst:pre_update_and_draw_hud(0.016, {}, nil, i, empty_p)
	end

	-- 测对话弹窗位置
	inst:draw_dialogue()

	return {
		inst = inst,
		panels = panels,
		join_pos = join_text_positions,
		dialogue_pos = dialogue_pos_seen,
		destroyed = destroyed_calls,
	}
end

local res_rows = run_8p_mode("rows")
local res_small = run_8p_mode("small")
local res_sides = run_8p_mode("sides")
local res_sides_solo = run_8p_mode("sides+solo")

-- 验证 sides 左右两列精确坐标（设计分辨率 1280x720）
print("  sides 8 块面板设计坐标（1280x720）:")
for i = 1, 8 do
	local p = res_sides.panels[i]
	print(sformat("    P%d: x=%.1f..%.1f y=%.1f..%.1f (%.0fx%.0f, k=%.2f)",
		i, p.x, p.x + p.w, p.y, p.y + p.h, p.w, p.h, p.k))
end

-- 1~4 左列贴左，5~8 右列贴右，大小 248x76，上下居中且等距
for i = 1, 4 do
	check(res_sides.panels[i].x == 16, "sides 左列 P" .. i .. " x 应为 16")
	check(res_sides.panels[i].w == 248 and res_sides.panels[i].h == 76, "sides 面板大小应与原版一致 248x76")
end
for i = 5, 8 do
	check(res_sides.panels[i].x == 1012, "sides 右列 P" .. i .. " x 应为 1012 (1280-20-248)")
	check(res_sides.panels[i].w == 248 and res_sides.panels[i].h == 76, "sides 面板大小应与原版一致 248x76")
end
-- 上下居中：P4 底边 == 720 - P1 顶边
local bot_margin = res_sides.panels[4].y
local top_margin = 720 - (res_sides.panels[1].y + res_sides.panels[1].h)
check(bot_margin == top_margin and bot_margin == 160,
	sformat("sides 应上下严格居中 (bot=%.1f top=%.1f 预期=160)", bot_margin, top_margin))
-- 等距：相邻两块净间距全为 32（容得下头顶 30 高冷却战备图标）
for i = 1, 3 do
	local g_l = res_sides.panels[i].y - (res_sides.panels[i + 1].y + res_sides.panels[i + 1].h)
	local g_r = res_sides.panels[i + 4].y - (res_sides.panels[i + 5].y + res_sides.panels[i + 5].h)
	check(g_l == 32 and g_r == 32, sformat("sides 第%d/%d间距应等距=32，实际左=%s 右=%s", i, i + 1, tostring(g_l), tostring(g_r)))
end
-- 1 号 / 5 号打开 230 高小地图不出屏顶（484 + 230 = 714 <= 720）
check(res_sides.panels[1].y + 230 <= 720, "sides 1 号打开小地图不应顶出屏外")
-- NPC/教程对话框应退回原版 1 号底排基准（y=54），不顶出屏外
check(res_sides.dialogue_pos and res_sides.dialogue_pos.x == 96 and res_sides.dialogue_pos.y == 54,
	sformat("sides 对话框基准应回退原版 (96,54)，实际=(%s,%s)",
		tostring(res_sides.dialogue_pos and res_sides.dialogue_pos.x),
		tostring(res_sides.dialogue_pos and res_sides.dialogue_pos.y)))
-- 空位「按 A 加入」应落到对应面板位置 (x, y+6)
for i = 1, 8 do
	local jp = res_sides.join_pos[i]
	local p = res_sides.panels[i]
	check(jp and math.abs(jp.x - p.x) < 0.01 and math.abs(jp.y - (p.y + 6)) < 0.01,
		sformat("sides 空位 P%d 加入文字位置应匹配面板 (%.1f,%.1f)，实际=(%s,%s)",
			i, p.x, p.y + 6, tostring(jp and jp.x), tostring(jp and jp.y)))
end

-- 验证 sides + solo：任务中仅画本机（1 号），2~8 号隐藏；1 号开地图后 2~8 号恢复显示
check(res_sides_solo.panels[1] ~= nil, "sides+solo 本机 P1 应显示在左列")
for i = 2, 8 do
	check(res_sides_solo.panels[i] == nil, "sides+solo 未开地图时队友 P" .. i .. " 应隐藏")
end
res_sides_solo.inst.hud_info[1].state = "map"
local p1_owned = { player_go = { exists = function() return true end, owned = function() return true end } }
res_sides_solo.inst:draw_hud(0.016, nil, nil, 1, nil, nil, nil, nil, p1_owned)
local p6_remote = { player_go = { exists = function() return true end, owned = function() return false end } }
res_sides_solo.inst:draw_hud(0.016, nil, nil, 6, nil, nil, nil, nil, p6_remote)
check(res_sides_solo.inst.hud_info[6]._drawn_pos ~= nil and res_sides_solo.inst.hud_info[6]._drawn_pos.x == 1012,
	"sides+solo 本机按 Tab 开地图后队友 P6 应在右列显示")

-- -----------------------------------------------------------------------------
-- 4. 全分辨率 × 3 种 8 人摆法：进度条外框 vs 全部 8 块 HUD 面板外框 2D 零重叠校验
-- -----------------------------------------------------------------------------
print("\n[3] 进度条 vs 3 种 8 人 HUD 摆法零重叠校验（多分辨率）")
local resolutions = {
	{ 1920, 1080, "1080p 16:9" },
	{ 1280, 720,  "720p 16:9" },
	{ 2560, 1440, "1440p 16:9" },
	{ 2560, 1080, "1080p 21:9" },
	{ 1920, 1200, "1200p 16:10" },
}
local modes = {
	{ "rows",  res_rows.panels },
	{ "small", res_small.panels },
	{ "sides", res_sides.panels },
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
