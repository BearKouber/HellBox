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
-- 2026-12-02 用户定：分屏页删掉，改成「玩法」页修正参数里的「分头行动」，跟随房主（客机自己开不了）。
--   开不开问 hellbox_play.lua 的 HellBoxPlay.split_on()（房主 / 一个人 = 自己的设置；客机 = 房主房间数据里的；
--   HellBox 关了 = 关）；开 = 掩码 7（视角 + 位置 + 房主刷怪扩展），关 = 0。hellbox-split.txt 不再读，画面比例固定跟随游戏。
--   以前「普通模式一律关」的 dev.txt 判断去掉：普通模式看不到玩法页，玩法设置会被清回原版，分头行动自然是关。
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

	local function read_settings()
		local a = rawget(_G, "HellBoxAlive")

		if type(a) == "table" and type(a.off) == "function" and a.off() then
			return 0, 4, 4, 0
		end

		local play = rawget(_G, "HellBoxPlay")
		local on = type(play) == "table" and type(play.split_on) == "function" and play.split_on()

		if not on or not room_ok() then
			return 0, 4, 4, 0
		end

		return 7, 4, 4, 0
	end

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

		G.serial = G.serial + 1
		G.mask = mask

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
