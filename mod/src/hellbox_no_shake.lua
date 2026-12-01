-- [hellbox no shake] 关闭画面震动（2026-12-01 用户要）。
-- 在「显示」页提供「关闭画面震动」开关（hop.txt 的 no_screen_shake，热生效，默认关闭 = 原版震动）。
-- 做法：开启时拦截 CameraManager.add_shake / CameraShaker.add_shake / FlowCallbacks.camera_shake，
-- 并在 CameraShaker.update 中仍推进原版计时器但归零返回偏移，使热开启瞬间立刻停止正在进行的震动、热关闭后也不会重放旧震动。
-- 仅影响本机镜头画面，不改动网络同步，也不改动游戏内手柄震动设置。
do
	local G = HellBoxNoShake or {}

	HellBoxNoShake = G

	local function is_on()
		local hop = rawget(_G, "HellBoxHop")
		local hcfg = hop and hop.config
		if type(hcfg) == "table" and hcfg.no_screen_shake == "1" then
			return true
		end
		local perf = rawget(_G, "HellBoxPerf")
		local pcfg = perf and perf.cfg
		return type(pcfg) == "table" and pcfg.no_shake == "1"
	end

	local function zero_offset(r)
		if type(r) == "table" then
			return { x = 0, y = 0, z = 0 }
		end

		if r ~= nil then
			local ok, z = pcall(function()
				return r * 0
			end)

			if ok and z ~= nil then
				return z
			end
		end

		return { x = 0, y = 0, z = 0 }
	end

	local function hook_shaker_tbl(tbl)
		if type(tbl) ~= "table" or rawget(tbl, "_hb_no_shake") then
			return
		end

		if type(tbl.add_shake) == "function" then
			local orig_add = tbl.add_shake

			tbl.add_shake = function(self, ...)
				if is_on() then
					return
				end

				return orig_add(self, ...)
			end
		end

		if type(tbl.update) == "function" then
			local orig_upd = tbl.update

			tbl.update = function(self, ...)
				local r = orig_upd(self, ...)

				if is_on() then
					return zero_offset(r)
				end

				return r
			end
		end

		rawset(tbl, "_hb_no_shake", true)
	end

	local function hook_all()
		local cm = rawget(_G, "CameraManager")

		if type(cm) == "table" then
			if type(cm.add_shake) == "function" and not rawget(cm, "_hb_no_shake") then
				local orig_cm_add = cm.add_shake

				cm.add_shake = function(self, ...)
					if is_on() then
						return
					end

					return orig_cm_add(self, ...)
				end
				rawset(cm, "_hb_no_shake", true)
			end

			if cm.camera_shaker ~= nil then
				local mt = getmetatable(cm.camera_shaker)

				if type(mt) == "table" then
					if type(mt.__index) == "table" then
						hook_shaker_tbl(mt.__index)
					else
						hook_shaker_tbl(mt)
					end
				elseif type(cm.camera_shaker) == "table" then
					hook_shaker_tbl(cm.camera_shaker)
				end
			end
		end

		local cs = rawget(_G, "CameraShaker")

		if type(cs) == "table" then
			hook_shaker_tbl(cs)
		end

		local fc = rawget(_G, "FlowCallbacks")

		if type(fc) == "table" and type(fc.camera_shake) == "function" and not rawget(fc, "_hb_no_shake") then
			local orig_fc = fc.camera_shake

			fc.camera_shake = function(...)
				if is_on() then
					return
				end

				return orig_fc(...)
			end
			rawset(fc, "_hb_no_shake", true)
		end
	end

	pcall(hook_all)

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_hb_no_shake") then
		local orig_wm = wm.update
		local next_t = 0

		wm.update = function(self, ...)
			local t = Application.time_since_launch and Application.time_since_launch() or 0

			if t >= next_t then
				next_t = t + 0.5
				pcall(hook_all)
			end

			return orig_wm(self, ...)
		end
		rawset(wm, "_hb_no_shake", true)
	end
end
