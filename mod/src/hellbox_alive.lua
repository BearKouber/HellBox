-- [hellbox alive] HellBox 开没开着（2026-11-25 用户定：HellBox 关了，影响平衡的东西马上全部按原版）。
-- 由 build.py 追加到 character_state_machine 末尾，排在 hb_log 后面、用它的脚本（data_live / hellbox_strong / hellbox_play /
-- host_loadout）前面。
--
-- HellBox 开着时每 3 秒往 %APPDATA%/Arrowhead/Helldivers/hellbox/hellbox-alive.txt 写当前时间（秒，os.time 同一种），
-- 正常关掉时写 0（hellbox/alive.py）。这里每秒最多读一次：时间在 ALIVE_SECS 以内 = 开着；文件没有、写的 0、过期了
-- （HellBox 闪退 / 被强关）= 关了。
--   HellBoxAlive.on()       开着 → true（对局中按「这一局快照」，见下面 2026-12-04）
--   HellBoxAlive.off()      = not on()
--   HellBoxAlive.live()     心跳本身（不管这一局），只给「要 HellBox 程序在跑才有的东西」用（自动录像等）
--   HellBoxAlive.live_off() = not live()
--   HellBoxAlive.held()     HellBox 其实已经关了 / 闪退了，但这一局还照开着时的配置在打
-- 2026-11-30：关闭 HellBox 后除已写入游戏存档的修改外，全部功能退回原版（数据、玩法、房主配装、变强、多人拓展、
-- 功能页、显示页、语音、昵称/房名、分屏、自动录像、软光标指针、常驻修复等）。
-- 仅保留两处底线兜底：电塔 1x 原版蓝圈补画（与电塔粒子补丁配套）、5～13 人局中途关闭防闪退。
-- HellBox 再打开，下一次检查时自动恢复。已经发生的不倒回：已生成的鬼城地图、已换上的军刀、变强已经跳过的波数。
-- 2026-12-04（HD1-045 批次 0 补充 3，用户定）：对局中途 HellBox 闪退或主动关掉（心跳过期 / 写 0），这一局照开着时的配置打完，
--   回飞船才算关（改的是上面 11-25 / 11-30「关了马上全按原版」在对局中的部分；飞船上关照旧马上生效）。
--   「一局」= 进关卡（state game）到回飞船，结算画面（mission_end）和中间过场（transition）也算，不回飞船直接进下一关算新的一局
--   （和 hellbox_room_gate 的整局锁定同一个口径）。这一局里只要 HellBox 开着过（开局时开着，或中途打开过），on() 就一直是 true
--   到这一局结束；开局时就关着、中途也没开过的，照旧按原版。
--   所以房主闪退：照常广播 HellBox 开着、玩法 / 数据照旧，客机照常跟随；客机闪退：成员数据照旧写「开着」，房主不当他是普通玩家。
--   只有要 HellBox 程序在跑才有的东西这一局会停：界面上实时改数（没人写文件了）、自动录像（netrec 改看 live()）。
--   上面两处底线兜底照旧保留。
-- 注意：本文件拼进 character_state_machine，严禁顶层 return。
do
	local G = rawget(_G, "HellBoxAlive") or {}

	HellBoxAlive = G

	local ALIVE_SECS = 15 -- HellBox 3 秒写一次，留出 HellBox 忙、硬盘慢的余量
	local CHECK_EVERY = 1
	-- 这一局里除了关卡本身（game）还算「还在这一局」的 state
	local ROUND_KEEP = { mission_end = true, transition = true }

	local function path()
		local appdata = os.getenv and os.getenv("APPDATA")

		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/hellbox-alive.txt")
	end

	local function fresh()
		local p = path()
		local f = p and io.open(p, "rb")

		if not f then
			return false
		end

		local s = f:read("*l")

		f:close()

		local ts = tonumber(s)

		if not ts or ts <= 0 then
			return false
		end

		local age = os.time() - ts

		return age >= -ALIVE_SECS and age <= ALIVE_SECS
	end

	local function clock()
		local app = rawget(_G, "Application")
		if type(app) == "table" then
			local fn = app.time_since_launch
			if type(fn) == "function" then
				local t = fn()
				if type(t) == "number" then
					return t
				end
			end
		end
		return os.clock()
	end

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "hellbox_alive", msg, "INFO")
		end
	end

	-- 现在的 state 名字和 state 表（拿不到返回 nil）
	local function state_now()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if type(sm) ~= "table" then
			return nil, nil
		end

		local name, st

		if type(sm.get_current_state_name) == "function" then
			local ok, n = pcall(sm.get_current_state_name, sm)

			name = ok and type(n) == "string" and n or nil
		end

		if name == nil and type(sm.current_state_name) == "string" then
			name = sm.current_state_name
		end

		if type(sm.get_current_state) == "function" then
			local ok, s = pcall(sm.get_current_state, sm)

			st = ok and type(s) == "table" and s or nil
		end

		if st == nil and type(sm.state) == "table" then
			st = sm.state
		end

		return name, st
	end

	-- 这一局的快照：开局（新的关卡 state）时记下 HellBox 开没开；这一局里开着过就一直算开着；回飞船（离开这一局）清掉。
	-- 返回 true = 这一局按「开着」打
	local function round_step(live)
		local name, st = state_now()

		if name == "game" and st ~= nil then
			if G.round_key ~= st then
				G.round_key = st
				G.round_on = live == true
			elseif live then
				G.round_on = true
			end
		elseif G.round_key ~= nil and ROUND_KEEP[name or ""] then
			if live then
				G.round_on = true
			end
		else
			G.round_key = nil
			G.round_on = false
		end

		return G.round_key ~= nil and G.round_on == true
	end

	-- 2026-12-10 性能：全局帧号 HellBoxFrame.n（WorldManager:update 每帧 +1，原版每帧只调一次）。
	-- HD1 win32 是 jit.off() 纯解释器：on() 被 is_off / hop 配置 / 画字等高频路径每帧问上百次，
	-- 同一帧里直接返回上一次的结果，不再每次调 Application.time_since_launch()。
	-- 帧号是 0（没装上 / 离线测试）时照旧每次现算。别的脚本（custom_modifiers.is_off、name_font）也用这个帧号做每帧缓存。
	local F = rawget(_G, "HellBoxFrame")

	if type(F) ~= "table" then
		F = { n = 0 }
		rawset(_G, "HellBoxFrame", F)
	end

	G.frame = F

	-- 主线程定时读写盘错峰：每帧最多一个模块拿到「IO 名额」，拿不到的这一帧先不读（计时不前进，下一帧再试），
	-- 避免 hop / options / play / alive / data-live / perf / names 各自的 1 秒计时碰巧落在同一帧叠成尖刺。
	-- 帧号为 0（没装上 / 离线测试）时永远给名额。
	if type(F.io_claim) ~= "function" then
		function F.io_claim()
			local n = F.n

			if n > 0 and F.io_n == n then
				return false
			end

			F.io_n = n

			return true
		end
	end

	local function install_frame_tick()
		local wm = rawget(_G, "WorldManager")

		if type(wm) ~= "table" or type(wm.update) ~= "function" or rawget(wm, "_hb_frame_tick") then
			return
		end

		local orig = wm.update

		wm.update = function(self, dt, a1, a2)
			F.n = F.n + 1

			return orig(self, dt, a1, a2)
		end
		wm._hb_frame_tick = true
	end

	pcall(install_frame_tick)

	function G.on()
		local fn = F.n

		if fn > 0 and G.frame_n == fn and G.result ~= nil then
			return G.result == true
		end

		G.frame_n = fn

		local t = clock()
		local due = G.alive == nil or G.result == nil or not G.checked or t - G.checked >= CHECK_EVERY or t < G.checked

		-- 已经有结果时，这一帧别的模块占了 IO 名额就先用上次的结果，下一帧再读
		if due and G.alive ~= nil and G.result ~= nil and not F.io_claim() then
			due = false
		end

		if due then
			G.checked = t

			if fn == 0 then
				pcall(install_frame_tick) -- 加载时 WorldManager 还没有：每秒补装一次
			end

			local ok, yes = pcall(fresh)
			local live = ok and yes == true
			local okr, keep = pcall(round_step, live)
			local now = live or (okr and keep == true)

			if live ~= G.alive then
				if G.alive ~= nil then
					if live then
						log("HellBox 打开了：数据和玩法重新套上")
					elseif now then
						log("HellBox 关了（这一局还在打）：这一局照开着时的配置打完，回到飞船才算关")
					else
						log("HellBox 关了：数据和玩法全部按原版")
					end
				end

				G.alive = live
			elseif G.result == true and not now then
				log("这一局结束（回到飞船）：HellBox 关着，数据和玩法按原版")
			end

			G.result = now
		end

		return G.result == true
	end

	function G.off()
		return not G.on()
	end

	function G.live()
		G.on()

		return G.alive == true
	end

	function G.live_off()
		return not G.live()
	end

	function G.held()
		return G.on() and G.alive ~= true
	end
end
