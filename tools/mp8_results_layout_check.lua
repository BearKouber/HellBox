-- 8 人房间结算界面摆法离线检查（2026-11-28）。
-- 用法：luajit tools/mp8_results_layout_check.lua [hellbox_8p.lua]
-- 下面的 FakeGui 照抄原版 foundation/lua/gui/gui_manager 的 begin_layout / end_layout / begin_group / end_group /
-- begin_scale / get_scale / calculate_pos（位置、大小怎么随缩放算），假的 draw_player_stats 照原版 state_mission_end 1424 行
-- 摆一栏（宽 248，从底边往上 300 高）。量出每栏在屏幕上的左、右、底，检查：
--   1. 1～4 人：和不挂 hellbox_8p 时一模一样
--   2. 5～8 人：每栏都在屏幕里、左右对称居中、等距不重叠、底边和原版一样、比原版窄；能放下时不缩
--   3. 不同分辨率（16:9、21:9）和游戏里的界面缩放（ui_scale 1 / 0.8）
--   4. 画完缩放和偏移都恢复原样；中间有人退出（players 里有空位）时按在场的人排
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

local function make_state()
	local St = {}

	-- 照原版：x = 96 + 280 × (栏 − 1) − 640，底边 92，"center"/"bottom"；栏里的框从左下角画，宽 248、高 300
	function St.draw_player_stats(self, idx, player, a, b, c, col)
		if not player.player_go:exists() then
			return
		end

		local g = self.gui_manager
		local p = V3(96 + 280 * (col - 1), 92, 0)

		p.x = p.x - 640
		g:begin_layout(p, nil, "center", "bottom")

		local at, size = g:calculate_pos(V3(0, 0), V2(248, 300), V2(0, 0))

		self.drawn[idx] = { left = at.x, right = at.x + size.x, bottom = at.y, width = size.x }
		g:end_layout()

		return "ret" .. idx
	end

	return St
end

local function players(list)
	local out = {}

	for i, on in ipairs(list) do
		out[i] = { player_go = { exists = function() return on end } }
	end

	return out
end

local function draw(St, gui, plist)
	local st = setmetatable({ gui_manager = gui, players = plist, drawn = {} }, { __index = St })

	for i, p in ipairs(plist) do
		local r = St.draw_player_stats(st, i, p, nil, nil, nil, i)

		if p.player_go:exists() then
			check(r == "ret" .. i, "返回值照原版传出来")
		end
	end

	return st.drawn
end

local fh = assert(io.open(path, "rb"))
local src = fh:read("*a"):gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"rows"')
fh:close()

local Vanilla = make_state()
local St = make_state()
local env = setmetatable({
	HellBoxLog = function() end,
	BUILD_ENGINE_HASH = "test_hash",
	Application = { time_since_launch = function() return 0 end },
	QuaternionAux = { box_elements = function(_, a, b, c, d) return { a, b, c, d } end },
	GameSettings = { player_colors = { 1, 2, 3, 4 }, player_names = { "A", "B", "C", "D" }, room_data_values = {},
		friends_data_values = {}, multiplayer_filters = {} },
	StateMissionEnd = St,
}, { __index = _G })
env._G = env

local chunk = assert(loadstring(src, "hellbox_8p"))
setfenv(chunk, env)
check(pcall(chunk), "hellbox_8p 运行")
check(rawget(St, "_hb8_results") == true, "结算界面已挂上")

for _, scr in ipairs({ { 1920, 1080 }, { 2560, 1080 }, { 1280, 720 } }) do
	for _, user in ipairs({ 1, 0.8 }) do
		local tag = string.format("%dx%d ui=%.1f", scr[1], scr[2], user)
		local base = draw(Vanilla, new_gui(scr[1], scr[2], user), players({ true, true, true, true }))
		local unit = base[2].left - base[1].left -- 原版一个栏距在屏幕上多宽

		for n = 1, 4 do
			local on = {}

			for i = 1, n do
				on[i] = true
			end

			local gui = new_gui(scr[1], scr[2], user)
			local a = draw(Vanilla, new_gui(scr[1], scr[2], user), players(on))
			local b = draw(St, gui, players(on))

			for i = 1, n do
				check(near(a[i].left, b[i].left, 0.001) and near(a[i].bottom, b[i].bottom, 0.001) and near(a[i].width, b[i].width, 0.001),
					tag .. " " .. n .. " 人第 " .. i .. " 栏和原版一样")
			end
		end

		for n = 5, 8 do
			local on = {}

			for i = 1, n do
				on[i] = true
			end

			local gui = new_gui(scr[1], scr[2], user)
			local d = draw(St, gui, players(on))
			local mid = scr[1] / 2
			local pitch = d[2].left - d[1].left

			check(gui.offset.x == 0 and gui.offset.y == 0 and #gui.group_stack == 0, tag .. " " .. n .. " 人画完偏移恢复")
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

			-- 宽度：整排 = RESULT_W 设计像素（放不下才缩）
			local design = (d[n].right - d[1].left) / (unit / 280)

			check(near(design, 1200, 1.5), tag .. " " .. n .. " 人整排宽 1200 设计像素（实际 " .. string.format("%.1f", design) .. "）")
		end

		-- 9～13 人：自动折成上下两排居中，宽度不超过 1200、不重叠、左右对称、上排顶边不压顶部标题（<= 510 设计像素）
		local mid2 = scr[1] / 2

		for n = 9, 13 do
			local mask = {}

			for i = 1, n do
				mask[i] = true
			end

			local d = draw(St, new_gui(scr[1], scr[2], user), players(mask))
			local n_top = math.ceil(n / 2)

			check(d[1].left >= 0 and d[n_top].right <= scr[1], tag .. " " .. n .. " 人上排都在屏幕里")
			check(d[n_top + 1].left >= 0 and d[n].right <= scr[1], tag .. " " .. n .. " 人下排都在屏幕里")
			check(near(mid2 - d[1].left, d[n_top].right - mid2), tag .. " " .. n .. " 人上排左右对称居中")
			check(near(mid2 - d[n_top + 1].left, d[n].right - mid2), tag .. " " .. n .. " 人下排左右对称居中")
			check(d[1].bottom > d[n_top + 1].bottom, tag .. " " .. n .. " 人上排在下排上方")

			for i = 2, n_top do
				check(d[i].left > d[i - 1].right, tag .. " " .. n .. " 人上排不重叠")
			end

			for i = n_top + 2, n do
				check(d[i].left > d[i - 1].right, tag .. " " .. n .. " 人下排不重叠")
			end
		end

		-- 中间有人退出：在场 5 人，按在场的人排（没有空位）
		local gui = new_gui(scr[1], scr[2], user)
		local gap = draw(St, gui, players({ true, false, true, true, true, true }))
		local full = draw(St, new_gui(scr[1], scr[2], user), players({ true, true, true, true, true }))

		check(gap[2] == nil and near(gap[3].left, full[2].left) and near(gap[6].left, full[5].left), tag .. " 有空位时按在场的人排")
	end
end

-- ignore_scale 开着时不动
do
	local gui = new_gui(1920, 1080, 1)

	gui.ignore_scale = true

	local a = draw(Vanilla, (function() local g = new_gui(1920, 1080, 1) g.ignore_scale = true return g end)(), players({ true, true, true, true, true }))
	local b = draw(St, gui, players({ true, true, true, true, true }))

	check(near(a[5].left, b[5].left, 0.001), "ignore_scale 时照原版")
end

-- 原版画的时候出错：缩放和偏移也要恢复
do
	local Bad = { draw_player_stats = function(self) self.gui_manager:begin_group(5, 5) error("boom") end }
	local env2 = setmetatable({ StateMissionEnd = Bad }, { __index = env })

	env2.HellBox8P = nil
	env2._G = env2

	local c2 = assert(loadstring(src, "hellbox_8p"))

	setfenv(c2, env2)
	pcall(c2)

	local gui = new_gui(1920, 1080, 1)
	local st = setmetatable({ gui_manager = gui, players = players({ true, true, true, true, true }) }, { __index = Bad })
	local ok, err = pcall(Bad.draw_player_stats, st, 5, st.players[5], nil, nil, nil, 5)

	check(not ok and tostring(err):find("boom"), "原版的错照样抛出")
	check((gui.scale_horizontal or 1) == 1, "出错后缩放恢复")
end

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
