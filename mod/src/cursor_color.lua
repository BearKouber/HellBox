-- [cursor_color] 2026-11-30：纯 Lua 热切换自定义指针（软光标 + 飘回小十字），无需修改游戏贴图 .patch_N。
-- 设置从 HellBoxOptions（options.txt 每秒热读）获取：
--   cursor_on (bool) / cursor_color ("r,g,b,a") / cursor_outline (bool)
-- 关闭指针开关或关闭 HellBox 窗口（HellBoxAlive.off()）后，下一帧立即恢复原版 Windows 系统硬件光标。
do
	local G = rawget(_G, "HellBoxCursorMod") or {}

	HellBoxCursorMod = G

	local INVISIBLE = "hud/cursors/invisible"
	local Z_LAYER = 999

	local function get_cfg()
		local opts = rawget(_G, "HellBoxOptions")

		if type(opts) ~= "table" or opts.cursor_on ~= true then
			return nil
		end

		local s = opts.cursor_color

		if type(s) ~= "string" then
			return nil
		end

		local r, g, b, a = string.match(s, "^(%d+),(%d+),(%d+),(%d+)$")

		if not r then
			return nil
		end

		return tonumber(r), tonumber(g), tonumber(b), tonumber(a), opts.cursor_outline == true
	end

	-- 1) 飘回角色的小十字（input_component 调 Gui.bitmap_uv(cursor_gui, "cursor_game", ...)）
	if type(Gui) == "table" and type(Gui.bitmap_uv) == "function" and not G.bitmap_hooked then
		G.bitmap_hooked = true

		local orig_bitmap = Gui.bitmap_uv

		G.orig_bitmap_uv = orig_bitmap
		Gui.bitmap_uv = function(gui, material, ...)
			if material == "cursor_game" and not G._drawing_self then
				local r, g, b, a, outline = get_cfg()

				if r then
					local uv0, uv1, pos, size = ...

					if outline and pos and size then
						local col_o = Color(a, 0, 0, 0)
						local px, py, pz = pos.x, pos.y, pos.z or 0

						orig_bitmap(gui, material, uv0, uv1, Vector3(px - 1, py, pz), size, col_o)
						orig_bitmap(gui, material, uv0, uv1, Vector3(px + 1, py, pz), size, col_o)
						orig_bitmap(gui, material, uv0, uv1, Vector3(px, py - 1, pz), size, col_o)
						orig_bitmap(gui, material, uv0, uv1, Vector3(px, py + 1, pz), size, col_o)
					end

					return orig_bitmap(gui, material, uv0, uv1, pos, size, Color(a, r, g, b))
				end
			end

			return orig_bitmap(gui, material, ...)
		end
	end

	-- 2) 拦截 Window.set_cursor：启用软光标时把系统光标切为 invisible，关闭时立刻恢复游戏原本的光标
	local win = rawget(_G, "Window")

	if type(win) == "table" and type(win.set_cursor) == "function" and not G.win_hooked then
		G.win_hooked = true

		local orig_set_cursor = win.set_cursor

		G.orig_set_cursor = orig_set_cursor
		win.set_cursor = function(path, ...)
			if not G._restoring_cursor and type(path) == "string" then
				G.want_cursor = path

				if get_cfg() ~= nil then
					local suffix = path:sub(-3) == "_64" and "_64" or ""

					return orig_set_cursor(INVISIBLE .. suffix, ...)
				end
			end

			return orig_set_cursor(path, ...)
		end
	end

	-- 3) 软光标渲染器
	local function ensure_gui()
		local wm = rawget(_G, "WorldManager")

		if type(wm) ~= "table" or type(wm.get_world_proxy) ~= "function" then
			return nil
		end

		local wp = wm:get_world_proxy("game_world") or wm:get_world_proxy("menu_world") or wm:get_world_proxy("loading_world")

		if not wp then
			local proxies = rawget(wm, "world_proxies")

			if type(proxies) == "table" then
				for _, p in pairs(proxies) do
					if type(p) == "table" and type(p.get_world) == "function" then
						wp = p
						break
					end
				end
			end
		end

		local world = wp and type(wp.get_world) == "function" and wp:get_world() or nil

		if not world then
			G.gui = nil
			G.gui_world = nil

			return nil
		end

		if G.gui and G.gui_world == world then
			return G.gui
		end

		local ok, gui = pcall(World.create_screen_gui, world, "material", "hud/cursors", "immediate")

		if ok and gui then
			G.gui = gui
			G.gui_world = world

			return gui
		end

		return nil
	end

	-- 经典左上尖端军事菜单箭头（行宽像素表，热点在 (0, 0) 左上角尖端）
	local ARROW_ROWS = {
		{ 0, 1 },
		{ 0, 2 },
		{ 0, 3 },
		{ 0, 4 },
		{ 0, 5 },
		{ 0, 6 },
		{ 0, 7 },
		{ 0, 8 },
		{ 0, 9 },
		{ 0, 10 },
		{ 0, 11 },
		{ 0, 7 },
		{ 0, 4, 5, 8 },
		{ 0, 3, 6, 9 },
		{ 0, 2, 6, 9 },
		{ 7, 10 },
		{ 7, 10 },
	}

	local function draw_arrow(gui, mx, my, scale, r, g, b, a, outline)
		local s = scale

		if outline then
			local oc = Color(a, 0, 0, 0)

			for row, segs in ipairs(ARROW_ROWS) do
				local y = my - row * s

				for j = 1, #segs, 2 do
					local x0, x1 = segs[j], segs[j + 1]

					Gui.rect(gui, Vector3(mx + x0 * s - s, y - s, Z_LAYER - 0.1), Vector2((x1 - x0 + 2) * s, s * 3), oc)
				end
			end
		end

		local mc = Color(a, r, g, b)

		for row, segs in ipairs(ARROW_ROWS) do
			local y = my - row * s

			for j = 1, #segs, 2 do
				local x0, x1 = segs[j], segs[j + 1]

				Gui.rect(gui, Vector3(mx + x0 * s, y, Z_LAYER), Vector2((x1 - x0) * s, s), mc)
			end
		end
	end

	local function draw_cross(gui, mx, my, sz, r, g, b, a, outline)
		local orig_bitmap = G.orig_bitmap_uv or Gui.bitmap_uv
		local uv0, uv1 = Vector2(0, 0), Vector2(1, 1)
		local half = sz * 0.5
		local size = Vector2(sz, sz)
		local px, py = mx - half, my - half

		G._drawing_self = true

		if outline then
			local step = sz >= 48 and 2 or 1
			local oc = Color(a, 0, 0, 0)

			orig_bitmap(gui, "cursor_game", uv0, uv1, Vector3(px - step, py, Z_LAYER - 0.1), size, oc)
			orig_bitmap(gui, "cursor_game", uv0, uv1, Vector3(px + step, py, Z_LAYER - 0.1), size, oc)
			orig_bitmap(gui, "cursor_game", uv0, uv1, Vector3(px, py - step, Z_LAYER - 0.1), size, oc)
			orig_bitmap(gui, "cursor_game", uv0, uv1, Vector3(px, py + step, Z_LAYER - 0.1), size, oc)
		end

		orig_bitmap(gui, "cursor_game", uv0, uv1, Vector3(px, py, Z_LAYER), size, Color(a, r, g, b))
		G._drawing_self = false
	end

	local function sync_hardware_cursor(active)
		if G.last_active == active then
			return
		end

		G.last_active = active

		local orig_set = G.orig_set_cursor

		if type(orig_set) ~= "function" then
			return
		end

		local cm = rawget(_G, "CursorManager")
		local large = type(cm) == "table" and cm.use_large_cursor == true
		local suffix = large and "_64" or ""

		G._restoring_cursor = true

		if active then
			pcall(orig_set, INVISIBLE .. suffix)
		else
			local shown = type(cm) ~= "table" or cm.shown ~= false
			local cur = G.want_cursor or (type(cm) == "table" and type(cm.current_cursor) == "string" and (cm.current_cursor .. suffix)) or ("hud/cursors/menu" .. suffix)

			pcall(orig_set, shown and cur or (INVISIBLE .. suffix))
		end

		G._restoring_cursor = false
	end

	local function mouse_pos()
		local m = rawget(_G, "Mouse")

		if type(m) ~= "table" or type(m.axis) ~= "function" or type(m.axis_index) ~= "function" then
			return nil
		end

		if G.cursor_axis == nil then
			local ok, idx = pcall(m.axis_index, "cursor")

			G.cursor_axis = ok and idx or false
		end

		if not G.cursor_axis then
			return nil
		end

		local ok, p = pcall(m.axis, G.cursor_axis)

		if ok and p and type(p.x) == "number" and type(p.y) == "number" then
			return p.x, p.y
		end

		return nil
	end

	local function tick()
		local r, g, b, a, outline = get_cfg()
		local active = r ~= nil

		sync_hardware_cursor(active)

		if not active then
			return
		end

		local w = rawget(_G, "Window")

		if type(w) == "table" and type(w.has_focus) == "function" then
			local okf, focused = pcall(w.has_focus)

			if okf and not focused then
				return
			end
		end

		local cm = rawget(_G, "CursorManager")

		if type(cm) == "table" and cm.shown == false then
			return
		end

		local cur = G.want_cursor or (type(cm) == "table" and cm.current_cursor) or ""

		if cur == "" or cur:find("invisible", 1, true) then
			return
		end

		local mx, my = mouse_pos()

		if not mx then
			return
		end

		local gui = ensure_gui()

		if not gui then
			return
		end

		local large = cur:sub(-3) == "_64" or (type(cm) == "table" and cm.use_large_cursor == true)

		if cur:find("menu", 1, true) then
			draw_arrow(gui, mx, my, large and 2 or 1.4, r, g, b, a, outline)
		elseif cur:find("game_inactive", 1, true) then
			draw_cross(gui, mx, my, large and 44 or 24, r, g, b, math.max(30, math.floor(a * 0.45)), outline)
		else
			local tr = cur:match("transition_0(%d)")

			if tr then
				local k = 1 - (tonumber(tr) or 3) * 0.1
				local sz = math.floor((large and 64 or 32) * (0.72 + 0.28 * k))

				draw_cross(gui, mx, my, sz, r, g, b, math.max(35, math.floor(a * k)), outline)
			else
				draw_cross(gui, mx, my, large and 64 or 32, r, g, b, a, outline)
			end
		end
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.wrapped then
		local orig = wm.update

		G.wrapped = function(self, dt, ...)
			local r1, r2, r3, r4 = orig(self, dt, ...)

			pcall(tick)

			return r1, r2, r3, r4
		end
		wm.update = G.wrapped
	end
end
