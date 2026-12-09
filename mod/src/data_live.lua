-- [data live] HellBox「数据修改」页的游戏这边（2026-11-14，V0.91）。由 build.py 追加到 character_state_machine 末尾，
-- 要在 spawn_rules.lua、enemy_params.lua 后面（用它们放出来的 SpawnRulesMod.apply / EnemyParamsMod.apply）。
--
-- HellBox 把右边「当前对局数据」里放的块写成一个文件，这里每秒读一次，内容变了就交给对应的模块：
--   %APPDATA%/Arrowhead/Helldivers/hellbox/data-live.txt，一行一条：
--     HBDATA1
--     seq=数字                     HellBox 每写一次加 1
--     params=common=...;set=...    怪物属性（格式见 enemy_params.lua；reset = 原版）
--     spawn.bugs=...               出怪逻辑，三个阵营各一份（格式见 spawn_rules.lua；reset = 原版）
--     spawn.cyborgs=...
--     spawn.illuminates=...
--     player=god=heal;common=...   潜兵（格式见 player_params.lua；2026-11-15）
--   出怪按当前地图的阵营挑那一份；不知道阵营（菜单里）时先不动，进了地图知道阵营再套。
--   所以 HellBox 开着改 = 下一秒生效；HellBox 关着 = 全部按原版（2026-11-25 用户定，以前是照样套上），再打开就套回去。
-- 处理结果写回 data-live-ack.txt（HellBox 用来显示「游戏已收到」）：
--     seq=收到的数字 \n where=game|menu|boot \n race=... \n params=结果 \n spawn=结果
-- 2026-12-04（批次 0d，用户定「中途换房主这一局沿用老房主的配置直到这局结束」）：
--   当客机（HellBox 房间、没被挡）时每秒把这一秒实际用的那份（客机的 data-live.txt 是 HellBox 照房主分享码写的镜像，
--   含数据页、修正参数 / 控件、难度增强、怪物属性、出怪）留在 G.inherit_data。这一局中途换我当房主
--   （HellBoxRoomGate.inherit_round()）时不再读文件，照这份执行（新房主管怪了，怪物属性 / 出怪也照它），
--   CustomModifiersMod 的 sync_code / cards_str 也就还是老房主那份，hellbox_play 照它广播给其他客机；
--   回到飞船（或不回飞船直接下一关）再读文件按自己的设置。ack 多一项 inherit=1。
do
	local G = HellBoxDataLive or {}
	local STRAT_CATS = { "blue", "red", "green", "vehicle", "yellow" }
	local HEX_KEYS = {
		"params", "weapon", "player",
		"strat.blue", "strat.red", "strat.green", "strat.vehicle", "strat.yellow",
		"mech", "world", "mods", "bindings", "rules",
	}
	local SPAWN_KEYS = { "spawn.bugs", "spawn.cyborgs", "spawn.illuminates" }

	HellBoxDataLive = G
	G.last = G.last or -100

	local function dir()
		local appdata = os.getenv("APPDATA")

		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function read_file(path)
		local f = io.open(path, "rb")

		if not f then
			return nil
		end

		local text = f:read("*a")

		f:close()

		return text
	end

	local function parse(text)
		if type(text) ~= "string" or not text:match("^HBDATA1") then
			return nil
		end

		local out = {}

		for line in text:gmatch("[^\r\n]+") do
			local k, v = line:match("^([%w_%.]+)=(.*)$")

			if k then
				out[k] = v
			end
		end

		return out
	end

	local function where()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		return sm and sm:get_current_state_name() or "boot"
	end

	local function clean(s)
		return (tostring(s or ""):gsub("[%c]", " "))
	end

	local function write_ack(d, data)
		local lines = {
			"seq=" .. clean(data.seq),
			"where=" .. clean(where()),
			"race=" .. clean(G.race_now),
			-- 2026-11-18 V0.96：在别人房间里（客机）出怪和怪物属性不生效，HellBox 拿它提示
			--   2026-11-19：武器 / 战备 / 潜兵也一样（上面 is_guest）
			"guest=" .. ((G.guest or (type(rawget(_G, "EnemyParamsMod")) == "table" and EnemyParamsMod.guest)) and "1" or "0"),
			"cmod_match=" .. (G.cmod_match and "1" or "0"),
			"off=" .. (G.off and "1" or "0"),
			"plain=" .. (G.plain and "1" or "0"),
			"inherit=" .. (G.inherit_on and "1" or "0"),
			"params=" .. clean(G.params_res),
			"spawn=" .. clean(G.spawn_res),
			"weapon=" .. clean(G.weapon_res),
			"player=" .. clean(G.player_res),
			"mech=" .. clean(G.mech_res),
			"world=" .. clean(G.world_res),
			"mods=" .. clean(G.mods_res),
			"bindings=" .. clean(G.bindings_res),
			"rules=" .. clean(G.rules_res),
		}

		for _, cat in ipairs(STRAT_CATS) do
			lines[#lines + 1] = "strat." .. cat .. "=" .. clean((G.strat_res or {})[cat])
		end

		lines[#lines + 1] = ""

		local text = table.concat(lines, "\n")

		if text == G.ack_text then
			return
		end

		local tmp = d .. "data-live-ack.tmp"
		local f = io.open(tmp, "wb")

		if not f then
			return
		end

		f:write(text)
		f:close()
		os.remove(d .. "data-live-ack.txt")
		os.rename(tmp, d .. "data-live-ack.txt")
		G.ack_text = text
	end

	-- 2026-11-19 发行抢先版 用户定：开着 MOD 进别人的房间（客机）不带我们的数据——武器、战备、潜兵也和怪物属性 / 出怪
	--   （V0.96 起客机就不生效）一样：客机时全部按原版（reset），回到自己当房主 / 单机再套上。功能（丢装备、换弹不滑……）照常。
	--   StateGame.is_server 游戏按 lobby:is_host() 填，单机 / 本机分屏也是房主。
	-- 2026-11-20 修：以前只在关卡里（state game）才算客机，结算画面、飞船、出发界面一律当房主 → 客机打完一局在结算画面就把
	--   数据套回去，下次进别人房间的出发界面也是带着我们的数据（QiQi 日志 00:01:02「回到自己当房主」时其实还是客机）。
	--   现在：关卡里照旧看 is_server；关卡外看房间（NetworkGlobal.lobby 有效、自己不是房主 = 客机；没房间 = 不算）。
	local function is_guest()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if sm and sm:get_current_state_name() == "game" then
			local st = sm:get_current_state()

			if type(st) == "table" and st.is_server ~= nil then
				return st.is_server == false
			end
		end

		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or not lobby.lobby or type(lobby.is_valid) ~= "function" or type(lobby.is_host) ~= "function" then
			return false
		end

		local ok_v, valid = pcall(lobby.is_valid, lobby)

		if not (ok_v and valid) then
			return false
		end

		local ok, host = pcall(lobby.is_host, lobby)

		return ok and host == false
	end

	local function trim(s)
		return (tostring(s or ""):match("^%s*(.-)%s*$"))
	end

	local function non_reset(v)
		if type(v) ~= "string" then
			return false
		end

		local s = trim(v)

		return s ~= "" and s ~= "reset"
	end

	-- 移植自 hellbox/pages/room_desc.py 的 spawn_mods()：返回 changed, uncapped
	function G.spawn_changed(cmd)
		local kv = {}

		for part in (tostring(cmd or "") .. ";"):gmatch("([^;]*);") do
			local eq = part:find("=", 1, true)

			if eq then
				kv[trim(part:sub(1, eq - 1))] = trim(part:sub(eq + 1))
			else
				kv[trim(part)] = ""
			end
		end

		local changed = (kv.g == "mult" or kv.g == "none" or kv.a == "mult" or kv.a == "none" or kv.p == "mult" or kv.p == "none")
		changed = changed or (kv.gmap ~= nil and kv.gmap ~= "") or (kv.amap ~= nil and kv.amap ~= "") or (kv.pmap ~= nil and kv.pmap ~= "")
		changed = changed or (kv.v == "only" or kv.v == "none")

		local function num(k)
			local s = kv[k]

			if not s or s == "" then
				return 0
			end

			local n = tonumber(s)

			if not n then
				return 0
			end

			return n >= 0 and math.floor(n) or math.ceil(n)
		end

		changed = changed or (kv.v ~= "none" and num("vn") > 0) or num("spread") > 0

		local cap = num("cap")

		return (changed or (cap > 16 and cap <= 300)), (cap == -1)
	end

	-- 判断本机 data-live.txt 原样数据里有没有开启实际数据 / 修正参数修改（供 HellBoxRoomGate.hex_room() 查询）
	function G.hex_data()
		local raw = G.raw

		if type(raw) ~= "table" then
			return false, ""
		end

		local out = {}

		for _, k in ipairs(HEX_KEYS) do
			if non_reset(raw[k]) then
				out[#out + 1] = k
			end
		end

		for _, k in ipairs(SPAWN_KEYS) do
			local v = raw[k]

			if non_reset(v) then
				local ch, unc = G.spawn_changed(v)

				if ch or unc then
					out[#out + 1] = k
				end
			end
		end

		return #out > 0, table.concat(out, ",")
	end

	local function step()
		local d = dir()

		if not d then
			return
		end

		local data = parse(read_file(d .. "data-live.txt"))
		local guest = is_guest()

		-- 批次 0d：这一局中途换我当房主 → 照客机时留着的老房主那份（文件读不到也照它）
		local inherit = false

		if not guest and type(G.inherit_data) == "table" then
			local gate_i = rawget(_G, "HellBoxRoomGate")

			if type(gate_i) == "table" and type(gate_i.inherit_round) == "function" then
				local ok_i, yes_i = pcall(gate_i.inherit_round)

				inherit = ok_i and yes_i == true
			end
		end

		if inherit ~= (G.inherit_on == true) and rawget(_G, "HellBoxLog") then
			HellBoxLog("data_live", inherit and "这一局换我当房主：数据和修正参数沿用原房主的，回飞船再换成我的"
				or "回到飞船：数据和修正参数换成我自己的设置", "INFO")
		end

		G.inherit_on = inherit

		if inherit then
			local copy = {}

			for k, v in pairs(G.inherit_data) do
				copy[k] = v
			end

			copy.seq = data and data.seq or copy.seq
			data = copy
		elseif not guest and type(G.inherit_data) == "table" then
			-- 回到飞船（不在一局里）才清掉；换房主刚发生、还没认出来的那一下不清
			local gate_c = rawget(_G, "HellBoxRoomGate")
			local ok_r, in_round = false, false

			if type(gate_c) == "table" and type(gate_c.in_round) == "function" then
				ok_r, in_round = pcall(gate_c.in_round)
			end

			if not (ok_r and in_round == true) then
				G.inherit_data = nil
			end
		end

		if not data then
			return
		end

		-- 2026-12-06 防客机镜像串房：玩家以房主开房（非局中换房主沿用）时，若 data-live.txt 残留着上一局当客机写的 guest_mirror=1，
		-- 严禁把旧房主的 VIP/玩法参数当成自己房主配置套用，先按原版等待客户端重写房主自己的配置。
		local mirror_blocked = (not guest) and (not inherit) and data.guest_mirror == "1"

		if mirror_blocked ~= (G.guest_mirror_blocked or false) then
			G.guest_mirror_blocked = mirror_blocked

			if rawget(_G, "HellBoxLog") then
				HellBoxLog("data_live", mirror_blocked and "检测到残留客机镜像（guest_mirror=1），房主端已忽略以免串入旧房间修正参数"
					or "房主配置已刷新", "INFO")
			end
		end

		if mirror_blocked then
			data = { seq = data.seq }
		end

		local raw_copy = {}

		for k, v in pairs(data) do
			raw_copy[k] = v
		end

		G.raw = raw_copy

		if guest ~= (G.guest or false) then
			G.guest = guest

			if rawget(_G, "HellBoxLog") then
				HellBoxLog("data_live", guest and "进了别人的房间：武器 / 战备 / 潜兵数据先按原版" or "回到自己当房主：数据重新套上", "INFO")
			end
		end

		-- 2026-12-04（批次 0b）：普通房间客机或房主房里有普通玩家，数据与修正参数全部按原版
		local gate = rawget(_G, "HellBoxRoomGate")
		local plain = false

		if type(gate) == "table" then
			local fn = type(gate.play_blocked) == "function" and gate.play_blocked
				or (guest and type(gate.plain_guest) == "function" and gate.plain_guest)

			if fn then
				local ok_p, yes = pcall(fn)

				plain = ok_p and yes == true
			end
		end

		if plain ~= (G.plain or false) then
			G.plain = plain

			if rawget(_G, "HellBoxLog") then
				HellBoxLog("data_live", plain and "普通房间 / 房里有普通玩家：数据、修正参数全部按原版" or "恢复", "INFO")
			end
		end

		-- 2026-11-25 用户定：HellBox 关了（hellbox_alive.lua 心跳过期）= 这一页全部按原版，下面每一项都走 reset；再打开就套回去
		local alive = rawget(_G, "HellBoxAlive")

		G.off = type(alive) == "table" and type(alive.off) == "function" and alive.off() or false

		if G.off or plain then
			data = { seq = data.seq }
		end

		local hp = rawget(_G, "HellBoxPlay")
		local cmod_match = false

		if guest and not G.off and not plain and type(hp) == "table" and type(hp.cmod_match) == "function" then
			local ok_m, matched = pcall(hp.cmod_match, data.cmod_sync or "")

			cmod_match = ok_m and matched == true
		end

		if cmod_match ~= (G.cmod_match or false) then
			G.cmod_match = cmod_match

			if guest and rawget(_G, "HellBoxLog") then
				HellBoxLog("data_live", cmod_match and "客机分享码与房主一致：放行同步自定义修正参数" or "客机分享码未匹配房主：恢复原版", "INFO")
			end
		end

		-- 批次 0d：这一局中途换了别人当房主、新房主的分享码还没发过来（读到空）时，照留着的那份，不在局中退回原版
		local held = false

		if guest and not cmod_match and not G.off and not plain and type(G.inherit_data) == "table"
			and type(hp) == "table" and (hp.host_cmod_hash == nil or hp.host_cmod_hash == "")
			and type(gate) == "table" and type(gate.hold_round) == "function" then
			local ok_h, yes_h = pcall(gate.hold_round)

			if ok_h and yes_h == true then
				local copy = {}

				for k, v in pairs(G.inherit_data) do
					copy[k] = v
				end

				copy.seq = data.seq
				data = copy
				held = true
			end
		end

		if guest and not cmod_match and not held then
			data.weapon, data.player = "reset", "reset"
			data.mech, data.world, data.mods, data.bindings, data.rules, data.cmod_sync, data.cmod_cards = "reset", "reset", "reset", "reset", "reset", "", ""

			for _, cat in ipairs(STRAT_CATS) do
				data["strat." .. cat] = "reset"
			end
		end

		-- 批次 0d：客机（HellBox 房间、没被挡、本机开着）留一份这一秒实际用的（只在和房主对上时留，对不上时留着上一份）
		if guest then
			if not G.off and not plain and cmod_match then
				local keep = {}

				for k, v in pairs(data) do
					keep[k] = v
				end

				G.inherit_data = keep
			elseif G.off or plain then
				G.inherit_data = nil
			end
		end

		-- 2026-12-05（批次 5）：客机在开了玩法的 HellBox 房间里跟上房主时，数据页怪物属性也照房主镜像套
		local follow = guest and not G.off and not plain and (cmod_match or held)
		local params = rawget(_G, "EnemyParamsMod")

		if type(params) == "table" then
			params.follow = follow
		end

		-- 怪物属性：和上次套的不一样才套
		local pcmd = (guest and not follow) and "reset" or (data.params or "reset")

		if params and type(params.apply) == "function" and pcmd ~= G.params_cmd then
			local ok, res = pcall(params.apply, pcmd)

			G.params_cmd = pcmd
			G.params_res = ok and res or ("err:" .. tostring(res))
		end

		-- 武器属性（weapon_params.lua；格式见那边，reset = 原版）
		local weapon = rawget(_G, "WeaponParamsMod")
		local wcmd = data.weapon or "reset"

		if weapon and type(weapon.apply) == "function" and wcmd ~= G.weapon_cmd then
			local ok, res = pcall(weapon.apply, wcmd)

			G.weapon_cmd = wcmd
			G.weapon_res = ok and res or ("err:" .. tostring(res))
		end

		-- 潜兵（player_params.lua；2026-11-15）：血量、速度这些倍数和两种无敌
		local player = rawget(_G, "PlayerParamsMod")
		local pl = data.player or "reset"

		if player and type(player.apply) == "function" and pl ~= G.player_cmd then
			local ok, res = pcall(player.apply, pl)

			G.player_cmd = pl
			G.player_res = ok and res or ("err:" .. tostring(res))
		end

		-- 出怪：按当前阵营挑一份；阵营不知道就先不动
		local spawn = rawget(_G, "SpawnRulesMod")

		if spawn and type(spawn.apply) == "function" and type(spawn.race) == "function" then
			local ok, race = pcall(spawn.race)

			race = ok and race or nil

			if race then
				G.race_now = race

				local scmd = data["spawn." .. race] or "reset"
				local key = race .. "|" .. scmd

				if key ~= G.spawn_key then
					local ok2, res = pcall(spawn.apply, scmd)

					G.spawn_key = key
					G.spawn_res = ok2 and res or ("err:" .. tostring(res))
				end
			end
		end

		-- 战备属性：五类各一条（strat.blue= …），和上次套的不一样才套（StratParamsMod 在 strat_params.lua）
		local strat = rawget(_G, "StratParamsMod")

		if strat and type(strat.apply) == "function" then
			G.strat_cmd = G.strat_cmd or {}
			G.strat_res = G.strat_res or {}

			for _, cat in ipairs(STRAT_CATS) do
				local scmd = data["strat." .. cat] or "reset"

				if scmd ~= G.strat_cmd[cat] then
					local ok, res = pcall(strat.apply, cat, scmd)

					G.strat_cmd[cat] = scmd
					G.strat_res[cat] = ok and res or ("err:" .. tostring(res))
				end
			end
		end

		-- V1.20.0 自定义修正参数（战场机制 + ECA 触发规则 + 短码同步）
		local cmod = rawget(_G, "CustomModifiersMod")

		if cmod then
			local mcmd = data.mech or "reset"

			if type(cmod.apply_mech) == "function" and mcmd ~= G.mech_cmd then
				local ok, res = pcall(cmod.apply_mech, mcmd)

				G.mech_cmd = mcmd
				G.mech_res = ok and res or ("err:" .. tostring(res))
			end

			local wcmd2 = data.world or "reset"

			if type(cmod.apply_world) == "function" and wcmd2 ~= G.world_cmd then
				local ok, res = pcall(cmod.apply_world, wcmd2)

				G.world_cmd = wcmd2
				G.world_res = ok and res or ("err:" .. tostring(res))
			end

			local modscmd = data.mods or "reset"

			if type(cmod.apply_mods) == "function" and modscmd ~= G.mods_cmd then
				local ok, res = pcall(cmod.apply_mods, modscmd)

				G.mods_cmd = modscmd
				G.mods_res = ok and res or ("err:" .. tostring(res))
			end

			local bcmd = data.bindings or "reset"

			if type(cmod.apply_bindings) == "function" and bcmd ~= G.bindings_cmd then
				local ok, res = pcall(cmod.apply_bindings, bcmd)

				G.bindings_cmd = bcmd
				G.bindings_res = ok and res or ("err:" .. tostring(res))
			end

			local rcmd = data.rules or "reset"

			if type(cmod.apply_rules) == "function" and rcmd ~= G.rules_cmd then
				local ok, res = pcall(cmod.apply_rules, rcmd)

				G.rules_cmd = rcmd
				G.rules_res = ok and res or ("err:" .. tostring(res))
			end

			local scode = data.cmod_sync or ""

			if type(cmod.apply_sync) == "function" and scode ~= G.cmod_sync then
				pcall(cmod.apply_sync, scode)
				G.cmod_sync = scode
			end

			local ccards = data.cmod_cards or ""

			if type(cmod.apply_cards) == "function" and ccards ~= G.cmod_cards then
				pcall(cmod.apply_cards, ccards)
				G.cmod_cards = ccards
			end
		end

		write_ack(d, data)
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.wrapped then
		local orig = wm.update

		-- 每帧一次（原版 WorldManager:update(dt) 只传 dt，定参多留两个占位）
		G.wrapped = function(self, dt, a1, a2)
			local now = Application.time_since_launch()
			-- 读盘错峰：这一帧 IO 名额被别的模块占了就下一帧再读（HellBoxFrame.io_claim，hellbox_alive.lua）
			local F = rawget(_G, "HellBoxFrame")

			if now - G.last >= 1 and (not (type(F) == "table" and type(F.io_claim) == "function") or F.io_claim()) then
				G.last = now

				local ok, err = pcall(step)

				if not ok then
					G.errors = (G.errors or 0) + 1
					G.last_error = tostring(err)
					if rawget(_G, "HellBoxLog") then HellBoxLog("data_live", G.last_error) end
				end
			end

			return orig(self, dt, a1, a2)
		end
		wm.update = G.wrapped
	end
end
