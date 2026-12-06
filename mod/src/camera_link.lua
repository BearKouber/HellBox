-- [camera link] 分屏（HalfSugar 的 CameraCTRL，作者同意收进 HellBox，2026-11-14）。由 build.py 追加到 character_state_machine 末尾。
--
-- 分屏模块（桥接）在游戏里每 0.2 秒读一次控制文件 control-request.txt，5 秒没收到新请求就自动关掉分屏
-- （原来要一直开着 CameraCTRL.exe 发请求，防止控制程序崩了分屏还开着）。
-- 这里改成游戏自己每秒发一次请求（开不开见下面 2026-12-02 那段）。
--   掩码：0 关；1 解除视角限制；3 视角 + 位置；+4 房主刷怪区域扩展。
--   画面比例不是 0 时照作者 lib.rs 在 SPAWN 后面加 VIEW 行（2026-12-02 起固定 0 = 跟随游戏，不发 VIEW）。
--   倍率：HellBox 固定写 4 = "分开几个人就几份、同屏按原版"（作者的倍率是全场份数的封顶，HD1 最多 4 人）。
-- 请求格式照 CameraCTRL 的 lib.rs（CAM2），会话号直接读桥接放在全局的 CameraCTRLBridge.session。
-- 队友有没有开分屏是桥接自己通过联机数据知道的，和这里无关。没装分屏模块（自用版）时这里什么都不做。
-- 2026-12-02 用户定：分屏改成「玩法」页修正参数里的「分头行动」，跟随房主（客机自己开不了）。
--   开不开问 hellbox_play.lua 的 HellBoxPlay.split_on()（内部走 HellBoxFollow.get("split", ...)）；
--   开 = 掩码 7（视角 + 位置 + 房主刷怪扩展），关 = 0。hellbox-split.txt 不再读，画面比例固定跟随游戏。
-- 2026-12-03 用户定（「全部分屏」+「人质保护也看房主」）：
--   1) 房主只开了单独版 CameraCTRL、没开 HellBox 分头行动时，客机从 HellBoxRoomGate.host_camera_mode() 读到房主的分屏模式
--      （1 = 仅解视角，3 = 视角 + 位置），自动跟着房主开分屏；房主关掉后客机跟着关。
--   2) 分屏模块 runtime.luac 里的人质保护（escort.tick 挂在 NpcEscortComponent.update_derived_master）原本只要有任何队友开分屏就保护人质；
--      现在在外面包一层门控：只有当房主（或本机单人）自己开着分屏时才放行，房主没开分屏时直接走原版函数。
-- 2026-12-04 用户定（批次 0b）：当客机进普通房间（plain_guest() 为真：房主没装 HellBox、关着 HellBox、或只开单独版 CameraCTRL）时，
--   分屏默认关闭且不能开启（分头行动与跟随单独版 CameraCTRL 均关，人质保护也按原版）。
-- 2026-12-04 用户定（批次 0c）：房主开的是单独版分屏（CameraCTRL，不是 HellBox 的「分头行动」）时，客机恢复 12-03 的跟随，
--   照「分头行动」那样自动跟着房主开 / 关分屏（模式跟房主一样：1 = 仅解视角，3 = 视角 + 位置），哪怕这个房主算普通房间；
--   普通房间里只放行这一项，房主的「分头行动」设置和其他跟随房主的功能仍按普通房间关掉。
-- 2026-12-04 用户定（批次 0d）：跟随单独版分屏一律用完整模式（3 = 视角 + 位置），不再照房主的模式（房主只解视角也一样）；
--   房主开 / 关照旧跟着开 / 关。
do
	local G = HellBoxCameraLink or {}

	HellBoxCameraLink = G
	G.serial = G.serial or 0
	G.last = G.last or -100

	local OWNER = "hellbox"

	local function root()
		local appdata = os.getenv("APPDATA")

		return appdata and (appdata .. "/Arrowhead/Helldivers/camera_ctrl_v1/")
	end

	-- 2026-11-23 V1.07 联机限制：当客机时只在有 MOD 的房间开分屏（房主装了 HellBox 或开着分屏，hellbox_room_gate.lua）
	local function room_ok()
		local gate = rawget(_G, "HellBoxRoomGate")

		return not (type(gate) == "table" and type(gate.ok) == "function") or gate.ok()
	end

	local function host_standalone_cam_mode()
		local gate = rawget(_G, "HellBoxRoomGate")

		if type(gate) == "table" and type(gate.host_camera_mode) == "function" then
			local ok, m = pcall(gate.host_camera_mode)

			if ok and (m == 1 or m == 3) then
				return m
			end
		end

		return 0
	end

	local function read_settings()
		local a = rawget(_G, "HellBoxAlive")

		if type(a) == "table" and type(a.off) == "function" and a.off() then
			return 0, 4, 4, 0
		end

		local gate = rawget(_G, "HellBoxRoomGate")
		local plain = false

		if type(gate) == "table" and type(gate.plain_guest) == "function" then
			local ok_p, yes = pcall(gate.plain_guest)

			plain = ok_p and yes == true
		end

		-- 普通房间客机：不看「分头行动」，只在下面跟随房主的单独版分屏
		if not plain then
			local play = rawget(_G, "HellBoxPlay")
			local on = type(play) == "table" and type(play.split_on) == "function" and play.split_on()

			if on and room_ok() then
				return 7, 4, 4, 0
			end
		end

		-- 全部分屏：房主没开 HellBox 分头行动、但开着单独版 CameraCTRL 分屏时，客机也跟着开分屏；
		-- 2026-12-04（批次 0d）一律用完整模式 3（视角 + 位置），不照房主的模式
		local cam_mode = host_standalone_cam_mode()

		if cam_mode > 0 then
			return 3, 4, 4, 0
		end

		return 0, 4, 4, 0
	end

	-- ---------------------------------------------------------------- 人质保护看房主
	-- NpcEscortComponent.update_derived_master 只在房主 / 单机端（master）执行。
	-- runtime.luac 的 escort.tick 在进入任务时会替换它；这里在任务外记住原版函数，进任务后在 runtime.luac 的包装外再包一层：
	-- 房主开着分屏（read_settings() 返回 mask > 0）才放行保护；房主没开分屏时直接跑原版函数；离开任务还原原版，防止多局叠层。
	local function in_game_now()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		return type(sm) == "table" and sm.current_state_name == "game"
	end

	local function escort_allowed()
		local mask = read_settings()

		return (tonumber(mask) or 0) > 0
	end

	local function sync_escort_gate()
		local cls = rawget(_G, "NpcEscortComponent")

		if type(cls) ~= "table" or type(cls.update_derived_master) ~= "function" then
			return
		end

		local cur = cls.update_derived_master
		local in_game = in_game_now()

		if G.escort_class ~= cls then
			G.escort_class = cls
			G.escort_native = not in_game and cur or nil
			G.escort_wrapped = nil
			G.escort_gate = nil
		end

		if not in_game then
			if G.escort_gate and cur == G.escort_gate and G.escort_native then
				cls.update_derived_master = G.escort_native
			elseif cur ~= G.escort_gate then
				G.escort_native = cur
			end

			G.escort_wrapped = nil

			return
		end

		if not G.escort_native then
			return
		end

		if cur ~= G.escort_native and cur ~= G.escort_gate then
			G.escort_wrapped = cur
			G.escort_gate = function(controller, unit, context, dt, full, ...)
				if escort_allowed() and type(G.escort_wrapped) == "function" then
					return G.escort_wrapped(controller, unit, context, dt, full, ...)
				end

				return G.escort_native(controller, unit, context, dt, full, ...)
			end
			cls.update_derived_master = G.escort_gate
		end
	end

	G.read_settings = read_settings
	G.sync_escort_gate = sync_escort_gate
	pcall(sync_escort_gate)

	local function send()
		local bridge = rawget(_G, "CameraCTRLBridge")

		if type(bridge) ~= "table" or type(bridge.session) ~= "string" then
			return
		end

		local dir = root()

		if not dir then
			return
		end

		local mask, enc, pat, ratio = read_settings()
		G.mask = mask

		-- 分屏关闭且上次已发过 mask=0（或从未开启）：无需每秒重复写盘（CameraCTRL 5 秒无请求也会自动归 0）
		if mask == 0 and (G.last_sent_mask == nil or G.last_sent_mask == 0) then
			return
		end

		G.serial = G.serial + 1
		G.last_sent_mask = mask

		local nonce = "hb" .. tostring(G.serial)
		local parts = { "CAM2", nonce, bridge.session, OWNER, tostring(G.serial), tostring(mask),
			"SPAWN", tostring(enc), tostring(pat) }

		if ratio ~= 0 then
			parts[#parts + 1] = "VIEW"
			parts[#parts + 1] = tostring(ratio)
		end

		parts[#parts + 1] = "END"
		parts[#parts + 1] = ""

		local text = table.concat(parts, "\n")
		local tmp = dir .. "control-request.hellbox.tmp"
		local f = io.open(tmp, "wb")

		if not f then
			return
		end

		f:write(text)
		f:close()
		os.remove(dir .. "control-request.txt")
		os.rename(tmp, dir .. "control-request.txt")
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.wrapped then
		local orig = wm.update

		G.wrapped = function(self, dt, ...)
			local now = Application.time_since_launch()

			if now - G.last >= 1 then
				G.last = now
				pcall(sync_escort_gate)

				local ok, err = pcall(send)

				if not ok then
					G.errors = (G.errors or 0) + 1
					G.last_error = tostring(err)
					if rawget(_G, "HellBoxLog") then HellBoxLog("camera_link", G.last_error) end
				end
			end

			return orig(self, dt, ...)
		end
		wm.update = G.wrapped
	end
end
