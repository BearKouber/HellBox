-- [cursor_color] 2026-11-03：瞄准指针 mod 的脚本部分。
-- 松开瞄准后，系统指针藏起来，input_component 自己画一个小十字飘回角色：
--     Gui.bitmap_uv(cursor_gui, "cursor_game", uv0, uv1, pos, size, Color(255 * t * t, 255, 255, 255))
-- 原版白色、边飞边变淡。这里把它换成指针 mod 选的颜色和固定不透明度（大小照旧边飞边缩）。
-- 设置由 build.py 从 cursor_settings.json 填进来："r,g,b,a"，空 = 原版。
-- 2026-12-03：以前一直包着全局 Gui.bitmap_uv，所有 UI 图标都先过一层判断（掉帧排查的疑点）。
-- 现在只在 InputComponent.update_masters（画小十字的地方）里临时换上改色版，出来马上换回。
do
	local setting = "@CURSOR_COLOR@"
	local r, g, b, a = string.match(setting, "^(%d+),(%d+),(%d+),(%d+)$")

	if r and type(Gui) == "table" and type(Gui.bitmap_uv) == "function" and not rawget(_G, "CursorColorModHooked") then
		CursorColorModHooked = true
		r, g, b, a = tonumber(r), tonumber(g), tonumber(b), tonumber(a)

		local base = Gui.bitmap_uv

		local function colored(gui, material, ...)
			if material == "cursor_game" then
				local uv0, uv1, pos, size = ...

				return base(gui, material, uv0, uv1, pos, size, Color(a, r, g, b))
			end

			return base(gui, material, ...)
		end

		local function finish(prev, ok, ...)
			Gui.bitmap_uv = prev

			if not ok then
				error((...), 0)
			end

			return ...
		end

		local function hook_input()
			local ic = rawget(_G, "InputComponent")

			if type(ic) ~= "table" or type(ic.update_masters) ~= "function" then
				return false
			end

			if rawget(ic, "_hb_cursor_color") then
				return true
			end

			local upd = ic.update_masters

			ic.update_masters = function(...)
				local prev = Gui.bitmap_uv

				base = prev
				Gui.bitmap_uv = colored

				return finish(prev, pcall(upd, ...))
			end
			ic._hb_cursor_color = true

			return true
		end

		-- InputComponent 可能比这里晚加载：没找到就在 WorldManager.update 里每帧再试，装上后不再试
		if not hook_input() then
			local wm = rawget(_G, "WorldManager")

			if type(wm) == "table" and type(wm.update) == "function" then
				local orig_update = wm.update
				local done = false

				wm.update = function(...)
					if not done then
						local ok, res = pcall(hook_input)

						done = ok and res == true
					end

					return orig_update(...)
				end
			end
		end
	end
end
