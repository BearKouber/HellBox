-- 8 人房间落地前加载界面摆法离线检查（2026-11-29）。
-- 用法：luajit tools/mp8_loading_layout_check.lua [hellbox_8p.lua]
-- 下面的 FakeGui 照抄原版 foundation/lua/gui/gui_manager 的 begin_layout / end_layout / begin_group / end_group /
-- begin_scale / get_scale / calculate_pos（位置、大小怎么随缩放算），假的 StateMissionStart 照原版
-- lua__states__state_mission_start.lua:1311-1422（draw_player_huds PC 分支 + draw_player_hud：
-- x = 96 + 280 × (col − 1) − 640，y = 54，"center"/"bottom"，名牌宽 248、高 minimized = 35，
-- 见 lua__settings__hud_settings_default.lua:150）。量出每块名牌在屏幕上的左、右、底、宽，检查：
--   1. 16:9（1920×1080）、21:9（2560×1080）、720p（1280×720）及 ui_scale_user 1 / 0.8
--   2. 1～4 人：每块名牌与原版（不挂 hellbox_8p）位置、底边、宽度完全一样
--   3. 5～8 人：都在屏幕里、左右对称居中、等距不重叠、底边与原版一样、比原版窄、整排宽 = 1200 设计像素
--   4. 画完缩放、偏移、group_stack 都恢复原样，返回值照原版传出
--   5. ignore_scale 开着时照原版；原版抛错时错照样抛出、缩放和偏移都恢复
--   6. 回放在放（HellBoxNetPlayState.active = true）时 5～8 人也不缩不挪，和原版一致
--   7. hook_all 多次定时触发（WorldManager:update）只包一层，原函数每画一块只调 1 次
--   8. 结算界面 results_place 不传 bottom 时与改前公式完全一致
local path = arg[1] or "mod/src/hellbox_8p.lua"
local pass, fail = 0, 0

local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. msg)
	end
end

local function near(a, b, eps)
	return math.abs(a - b) <= (eps or 1.01)
end

local function V3(x, y, z)
	return { x = x, y = y, z = z or 0 }
end

local function V2(x, y)
	return { x = x, y = y }
end

local LAYOUT = {
	{
		left = function(p, s, v, a) return p - (a or 0) end,
		center = function(p, s, v, a) return p + v / 2 - (a or s / 2) end,
		right = function(p, s, v, a) return p + v - (a or s) end,
	},
	{
		top = function(p, s, v, a) return p + v - (a or s) end,
		center = function(p, s, v, a) return p + v / 2 - (a or s / 2) end,
		bottom = function(p, s, v, a) return p - (a or 0) end,
	},
}

local FakeGui = {}
FakeGui.__index = FakeGui

local function new_gui(w, h, user)
	return setmetatable({
		gui_settings = { design_width = 1280, design_height = 720 },
		w_scale = w / 1280, h_scale = h / 720, ui_scale_user = user,
		rect = { w = w, h = h }, docking = { x = 0, y = 0 }, offset = { x = 0, y = 0 },
		view_size = { x = 0, y = 0 }, layout_stack = {}, group_stack = {},
	}, FakeGui)
end

function FakeGui:begin_group(x, y)
	self.group_stack[#self.group_stack + 1] = { x, y }
	self.offset.x = self.offset.x + x
	self.offset.y = self.offset.y + y
end

function FakeGui:end_group()
	local g = table.remove(self.group_stack)

	self.offset.x = self.offset.x - g[1]
	self.offset.y = self.offset.y - g[2]
end

function FakeGui:begin_layout(pos, size, lx, ly)
	self:begin_group(pos.x, pos.y)
	size = size or V2(1280, 720)
	self.layout_stack[#self.layout_stack + 1] = { lx, ly, size.x, size.y }
	self.layout_x, self.layout_y, self.view_size.x, self.view_size.y = lx, ly, size.x, size.y
end

function FakeGui:end_layout()
	table.remove(self.layout_stack)

	local top = self.layout_stack[#self.layout_stack]

	self.layout_x, self.layout_y = top and top[1], top and top[2]
	self.view_size.x, self.view_size.y = top and top[3], top and top[4]
	self:end_group()
end

function FakeGui:begin_scale(h, v)
	self.scale_horizontal, self.scale_vertical = h, v
end

function FakeGui:end_scale()
	self.scale_horizontal, self.scale_vertical = 1, 1
end

function FakeGui:get_scale()
	if self.ignore_scale then
		return 1, 1
	end

	return self.w_scale * (self.scale_horizontal or 1) * self.ui_scale_user, self.h_scale * (self.scale_vertical or 1) * self.ui_scale_user
end

function FakeGui:calculate_pos(pos, size, anchor)
	local x, y = pos.x, pos.y
	local sw, sh = self:get_scale()
	local s = math.min(sw, sh)

	if size then
		if self.layout_x then
			x = LAYOUT[1][self.layout_x](x, size.x, self.view_size.x / self.ui_scale_user, anchor and anchor.x)
		end

		if self.layout_y then
			y = LAYOUT[2][self.layout_y](y, size.y, self.view_size.y / self.ui_scale_user, anchor and anchor.y)
		end
	end

	local X = self.docking.x + s * (x + self.offset.x)
	local Y = self.docking.y + s * (y + self.offset.y)

	if not self.ignore_scale and not self.ignore_rect_scale then
		X = X + (self.rect.w - 1280 * s / self.ui_scale_user) * 0.5
		Y = Y + (self.rect.h - 720 * s / self.ui_scale_user) * 0.5
	end

	return V3(X, Y), V2(size.x * s, size.y * s)
end

-- 照原版 lua__states__state_mission_start.lua:1311-1422（PC 分支）+ lua__settings__hud_settings_default.lua:150（minimized = 35）
local function make_state()
	local St = {}

	function St.draw_player_huds(self)
		for i, info in ipairs(self.active_players) do
			self.rets[i] = self:draw_player_hud(i, info)
		end
	end

	function St.draw_player_hud(self, col, info)
		self.calls[col] = (self.calls[col] or 0) + 1

		local g = self.gui_manager
		local p = V3(96 + 280 * (col - 1), 54, 0)

		p.x = p.x - 640
		g:begin_layout(p, nil, "center", "bottom")

		local at, size = g:calculate_pos(V3(0, 0), V2(248, 35), V2(0, 0))

		self.drawn[col] = {
			left = at.x,
			right = at.x + size.x,
			bottom = at.y,
			width = size.x,
			height = size.y,
			name = info.name,
		}
		g:end_layout()

		return "ret" .. col, info.player_index
	end

	return St
end

local function make_active_players(n)
	local out = {}

	for i = 1, n do
		out[i] = { player_index = i, name = "Player_" .. i, xp = i * 1000 }
	end

	return out
end

local function draw(St, gui, n)
	local st = setmetatable({
		gui_manager = gui,
		active_players = make_active_players(n),
		drawn = {},
		rets = {},
		calls = {},
	}, { __index = St })

	st:draw_player_huds()

	for i = 1, n do
		check(st.rets[i] == "ret" .. i, n .. " 人第 " .. i .. " 栏返回值照原版传出来")
	end

	return st.drawn, st
end

local fh = assert(io.open(path, "rb"))
local src = fh:read("*a"):gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"rows"')
fh:close()

local now_t = 0
local Vanilla = make_state()
local St = make_state()
local wm_updates = 0
local env = setmetatable({
	HellBoxLog = function() end,
	BUILD_ENGINE_HASH = "test_hash",
	Application = { time_since_launch = function() return now_t end },
	QuaternionAux = { box_elements = function(_, a, b, c, d) return { a, b, c, d } end },
	GameSettings = {
		player_colors = { 1, 2, 3, 4 },
		player_names = { "A", "B", "C", "D" },
		room_data_values = {},
		friends_data_values = {},
		multiplayer_filters = {},
	},
	WorldManager = {
		update = function()
			wm_updates = wm_updates + 1
		end,
	},
	StateMissionStart = St,
}, { __index = _G })
env._G = env

local chunk = assert(loadstring(src, "hellbox_8p"))
setfenv(chunk, env)
check(pcall(chunk), "hellbox_8p 运行")
check(rawget(St, "_hb8_loading") == true, "加载界面已挂上 _hb8_loading")

-- 1. 16:9 / 21:9 / 720p + ui_scale_user 1 / 0.8，1～4 人与原版一致，5～8 人缩小居中
for _, scr in ipairs({ { 1920, 1080 }, { 2560, 1080 }, { 1280, 720 } }) do
	for _, user in ipairs({ 1, 0.8 }) do
		local tag = string.format("%dx%d ui=%.1f", scr[1], scr[2], user)
		local base = draw(Vanilla, new_gui(scr[1], scr[2], user), 4)
		local unit = base[2].left - base[1].left -- 原版一个栏距在屏幕上多宽

		for n = 1, 4 do
			local gui = new_gui(scr[1], scr[2], user)
			local a = draw(Vanilla, new_gui(scr[1], scr[2], user), n)
			local b = draw(St, gui, n)

			check(gui.offset.x == 0 and gui.offset.y == 0 and #gui.group_stack == 0, tag .. " " .. n .. " 人画完偏移和栈恢复")
			check((gui.scale_horizontal or 1) == 1 and (gui.scale_vertical or 1) == 1, tag .. " " .. n .. " 人画完缩放恢复")

			for i = 1, n do
				check(near(a[i].left, b[i].left, 0.001) and near(a[i].bottom, b[i].bottom, 0.001) and near(a[i].width, b[i].width, 0.001),
					tag .. " " .. n .. " 人第 " .. i .. " 栏和原版一样")
			end
		end

		for n = 5, 8 do
			local gui = new_gui(scr[1], scr[2], user)
			local d = draw(St, gui, n)
			local mid = scr[1] / 2
			local pitch = d[2].left - d[1].left

			check(gui.offset.x == 0 and gui.offset.y == 0 and #gui.group_stack == 0, tag .. " " .. n .. " 人画完偏移和栈恢复")
			check((gui.scale_horizontal or 1) == 1 and (gui.scale_vertical or 1) == 1, tag .. " " .. n .. " 人画完缩放恢复")
			check(d[1].left >= 0 and d[n].right <= scr[1], tag .. " " .. n .. " 人都在屏幕里（" .. math.floor(d[1].left) .. "～" .. math.floor(d[n].right) .. "）")
			check(near(mid - d[1].left, d[n].right - mid), tag .. " " .. n .. " 人左右对称居中")
			check(d[1].width < base[1].width, tag .. " " .. n .. " 人比原版窄")

			for i = 1, n do
				check(near(d[i].bottom, base[1].bottom), tag .. " " .. n .. " 人第 " .. i .. " 栏底边和原版一样")

				if i > 1 then
					check(near(d[i].left - d[i - 1].left, pitch), tag .. " " .. n .. " 人等距")
					check(d[i].left > d[i - 1].right, tag .. " " .. n .. " 人不重叠")
				end
			end

			local design = (d[n].right - d[1].left) / (unit / 280)

			check(near(design, 1200, 1.5), tag .. " " .. n .. " 人整排宽 1200 设计像素（实际 " .. string.format("%.1f", design) .. "）")
		end

		-- 9～13 人加载界面：自动折成两排居中，都在屏幕内、对称、不重叠
		local mid2 = scr[1] / 2

		for n = 9, 13 do
			local d = draw(St, new_gui(scr[1], scr[2], user), n)
			local n_top = math.ceil(n / 2)

			check(d[1].left >= 0 and d[n_top].right <= scr[1], tag .. " " .. n .. " 人加载上排在屏幕里")
			check(d[n_top + 1].left >= 0 and d[n].right <= scr[1], tag .. " " .. n .. " 人加载下排在屏幕里")
			check(near(mid2 - d[1].left, d[n_top].right - mid2), tag .. " " .. n .. " 人加载上排左右对称居中")
			check(near(mid2 - d[n_top + 1].left, d[n].right - mid2), tag .. " " .. n .. " 人加载下排左右对称居中")
			check(d[1].bottom > d[n_top + 1].bottom, tag .. " " .. n .. " 人加载上排在下排上方")

			for i = 2, n_top do
				check(d[i].left > d[i - 1].right, tag .. " " .. n .. " 人加载上排不重叠")
			end

			for i = n_top + 2, n do
				check(d[i].left > d[i - 1].right, tag .. " " .. n .. " 人加载下排不重叠")
			end
		end
	end
end

-- 2. 多返回值原样传出
do
	local gui = new_gui(1920, 1080, 1)
	local st = setmetatable({
		gui_manager = gui,
		active_players = make_active_players(6),
		drawn = {},
		rets = {},
		calls = {},
	}, { __index = St })
	local r1, r2 = st:draw_player_hud(5, st.active_players[5])

	check(r1 == "ret5" and r2 == 5, "多返回值原样传出")
end

-- 3. ignore_scale 开着时照原版
do
	local gui = new_gui(1920, 1080, 1)

	gui.ignore_scale = true

	local g2 = new_gui(1920, 1080, 1)

	g2.ignore_scale = true

	local a = draw(Vanilla, g2, 6)
	local b = draw(St, gui, 6)

	for i = 1, 6 do
		check(near(a[i].left, b[i].left, 0.001) and near(a[i].bottom, b[i].bottom, 0.001) and near(a[i].width, b[i].width, 0.001),
			"ignore_scale 时第 " .. i .. " 栏照原版")
	end
end

-- 4. 原版画的时候抛错：错照样抛出、缩放和偏移都恢复（含非默认初始缩放）
do
	local Bad = {
		draw_player_hud = function()
			error("loading_boom")
		end,
	}
	local env2 = setmetatable({ StateMissionStart = Bad, WorldManager = nil }, { __index = env })

	env2.HellBox8P = nil
	env2._G = env2

	local c2 = assert(loadstring(src, "hellbox_8p_bad"))

	setfenv(c2, env2)
	check(pcall(c2), "抛错测试环境加载 hellbox_8p")

	local gui = new_gui(1920, 1080, 1)

	gui.scale_horizontal, gui.scale_vertical = 1.25, 0.75

	local st = setmetatable({ gui_manager = gui, active_players = make_active_players(6) }, { __index = Bad })
	local ok, err = pcall(Bad.draw_player_hud, st, 5, st.active_players[5])

	check(not ok and tostring(err):find("loading_boom", 1, true) ~= nil, "原版的错照样抛出")
	check(gui.scale_horizontal == 1.25 and gui.scale_vertical == 0.75, "出错后缩放恢复原值")
	check(gui.offset.x == 0 and gui.offset.y == 0 and #gui.group_stack == 0, "出错后偏移和 group_stack 恢复")
end

-- 5. 回放在放（HellBoxNetPlayState.active == true）：5～8 人与原版调用完全一样（不缩不挪）
do
	env.HellBoxNetPlayState = { active = true }

	for n = 5, 8 do
		local a = draw(Vanilla, new_gui(1920, 1080, 1), n)
		local gui = new_gui(1920, 1080, 1)
		local b = draw(St, gui, n)

		for i = 1, n do
			check(near(a[i].left, b[i].left, 0.001) and near(a[i].bottom, b[i].bottom, 0.001) and near(a[i].width, b[i].width, 0.001),
				"回放中 " .. n .. " 人第 " .. i .. " 栏不缩不挪")
		end
	end

	-- 关掉回放后恢复缩小居中
	env.HellBoxNetPlayState.active = false

	local d = draw(St, new_gui(1920, 1080, 1), 6)

	check(d[1].left >= 0 and d[6].right <= 1920 and near(960 - d[1].left, d[6].right - 960), "退出回放后恢复 5～8 人缩小居中")
	env.HellBoxNetPlayState = nil
end

-- 6. hook_all 多跑几次（模拟 0.5 秒定时）：只包一层，每画一块原函数只调 1 次
do
	local wrapped_fn = St.draw_player_hud

	for step = 1, 5 do
		now_t = step * 0.6
		env.WorldManager:update()
	end

	check(wm_updates == 5, "WorldManager.update 触发 5 次")
	check(St.draw_player_hud == wrapped_fn, "多次 hook_all 后 draw_player_hud 只包一层")

	local _, st = draw(St, new_gui(1920, 1080, 1), 6)

	for i = 1, 6 do
		check(st.calls[i] == 1, "多次 hook_all 后第 " .. i .. " 栏原函数只调 1 次")
	end
end

-- 7. 结算界面 results_place 不传 bottom 时和改前公式算出来的一样
do
	local function orig_results_place(n, slot, col, user)
		local k = math.min(1, 1200 / ((n - 1) * 280 + 248))
		local dx = 280 * (slot - col) + 140 * (4 - n)
		local u = (type(user) == "number" and user > 0) and user or 1
		local dy = (92 - 360 * (1 - k) / u) / k - 92

		return k, dx, dy
	end

	local rp = env.HellBox8P.results_place

	check(type(rp) == "function", "HellBox8P.results_place 存在")

	for _, case in ipairs({
		{ 5, 1, 1, 1 },
		{ 5, 3, 4, 0.8 },
		{ 6, 6, 7, 1 },
		{ 7, 4, 5, 0.8 },
		{ 8, 8, 8, 1 },
		{ 8, 2, 2, nil },
	}) do
		local k0, dx0, dy0 = orig_results_place(case[1], case[2], case[3], case[4])
		local k1, dx1, dy1 = rp(case[1], case[2], case[3], case[4])

		check(near(k0, k1, 1e-12) and near(dx0, dx1, 1e-12) and near(dy0, dy1, 1e-12),
			string.format("results_place(%d,%d,%d,%s) 不传 bottom 与改前完全一致", case[1], case[2], case[3], tostring(case[4])))
	end

	local k_def, dx_def, dy_def = rp(6, 2, 2, 1)
	local k_load, dx_load, dy_load = rp(6, 2, 2, 1, 54)

	check(near(k_def, k_load, 1e-12) and near(dx_def, dx_load, 1e-12) and dy_def ~= dy_load,
		"results_place 传 bottom=54 时 k/dx 相同且 dy 按 54 重算")
end

-- 8. 异常参数保护：col 超界 / 非数字时原样调原函数不崩
do
	local gui = new_gui(1920, 1080, 1)
	local st = setmetatable({
		gui_manager = gui,
		active_players = { { player_index = 1, name = "A" }, "not_a_table", { player_index = 2, name = "B" },
			{ player_index = 3, name = "C" }, { player_index = 4, name = "D" }, { player_index = 5, name = "E" } },
		drawn = {},
		rets = {},
		calls = {},
	}, { __index = St })
	-- 只有 5 个 table，col=6 超过 n=5，应不缩不挪直接调原函数
	local base_st = setmetatable({ gui_manager = new_gui(1920, 1080, 1), drawn = {}, rets = {}, calls = {} }, { __index = Vanilla })

	st:draw_player_hud(6, { player_index = 6, name = "F" })
	base_st:draw_player_hud(6, { player_index = 6, name = "F" })
	check(near(st.drawn[6].left, base_st.drawn[6].left, 0.001), "col > n（只数 table）时原样调原函数")
end

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
