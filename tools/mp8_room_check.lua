-- 8 人房间：难度倍数补到 8 人、房主换人后新房主认得谁开了 8 人模式（2026-11-28）离线检查。
-- 用法：luajit tools/mp8_room_check.lua [hellbox_8p.lua]
--   1. difficulty_points_scale 补到 8 档；照抄原版 calculate_current_difficulty 1～8 人都算得出、人越多越难
--   2. 房主把认得的人写进房间数据 hb8p（末 6 位）；原版只认前 21 格的解析不受影响；房间数据串不太长
--   3. 客机收到房间数据记下谁开了；房主换成这个客机后，第 5 个开了 8 人模式的人能进（修之前会被拒「房间满了」）
--   4. 房里有原版玩家（不在名单里）时，新房主照样按 4 人挡人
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

local fh = assert(io.open(path, "rb"))
local src = fh:read("*a"):gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"rows"')
fh:close()

local ROOM_KEYS = { "build_game_hash", "num_players", "standing", "privacy", "region", "campaign_season", "allow_join",
	"planet_name", "planet_enemy", "planet_environment", "planet_difficulty", "planet_reward", "planet_missions",
	"planet_event_id", "planet_type", "seed", "mission_time", "objectives", "emergency_beacon", "position", "provinggrounds_seed" }

local function bimap(list)
	local t = {}

	for i, k in ipairs(list) do
		t[i] = k
		t[k] = i
	end

	return t
end

-- 照抄原版 network_global 62-92 行
local function data_string_to_table(str, keys)
	local out, i = {}, 1

	for part in str:gmatch("([^|]+)") do
		if part ~= "" and part ~= " " and keys[i] then
			out[keys[i]] = part
		end

		i = i + 1
	end

	return out
end

local function data_table_to_string(t)
	local s = ""

	for _, v in ipairs(t) do
		s = s .. tostring(v) .. "|"
	end

	return s
end

-- 假 NetworkRoom（照原版 network_room：init 时每个键填 " "，set_data 只有房主能写）
local function new_lobby(peers, host_peer, me)
	local lobby = { members_list = peers, host_peer = host_peer, me = me, updates = 0 }

	function lobby:members() return self.members_list end
	function lobby:is_valid() return true end
	function lobby:is_host() return self.host_peer == self.me end
	function lobby:update_room_values() self.updates = self.updates + 1 end
	function lobby:set_data(k, v)
		if not self:is_host() then
			return
		end

		if v == nil or v == "" then
			v = " "
		end

		self.data[self.data_table[k]] = v
	end
	function lobby:get_room_data_string() return data_table_to_string(self.data) end

	return lobby
end

local function make_env(me, lobby)
	local gs = { player_colors = { 1, 2, 3, 4 }, player_names = { "A", "B", "C", "D" }, room_data_values = bimap(ROOM_KEYS),
		friends_data_values = bimap({ "room_id", "num_players" }), multiplayer_filters = {} }
	local ds = { difficulty_points_scale = { 1, 1.5, 1.75, 2 }, difficulty_exponent = 1.25, difficulty_base = 1 }
	local denied = {}
	local accepted = {}
	local function state_class()
		local cls = {}

		function cls.rpc_on_join_request(self, peer) accepted[#accepted + 1] = peer end
		function cls.rpc_on_lobby_data_changed(self, sender, str) self.got = str end

		return cls
	end
	local env = setmetatable({
		HellBoxLog = function() end,
		BUILD_ENGINE_HASH = "test_hash",
		Application = { time_since_launch = function() return 0 end },
		QuaternionAux = { box_elements = function(_, a, b, c, d) return { a, b, c, d } end },
		Network = { peer_id = function() return me end },
		NetworkGlobal = { lobby = lobby, data_string_to_table = data_string_to_table, data_table_to_string = data_table_to_string },
		GameSettings = gs,
		DifficultySettings = ds,
		StateGame = state_class(),
		StateMenu = state_class(),
		StateMissionStart = state_class(),
		StateMissionEnd = state_class(),
	}, { __index = _G })
	env._G = env

	local function run()
		local chunk = assert(loadstring(src, "hellbox_8p"))

		setfenv(chunk, env)

		local ok, err = pcall(chunk)

		check(ok, "hellbox_8p 运行 " .. tostring(err))
	end

	-- 原版 NetworkRoom.init：房间数据每格先填 " "（这时 hb8 / hb8p 还没加，加的那两格是空的，照真游戏）
	lobby.data_table = gs.room_data_values
	lobby.data = {}

	for i = 1, #ROOM_KEYS do
		lobby.data[i] = " "
	end

	run()

	return env, run, denied, accepted
end

local function players_of(peers)
	local list = {}

	for i, p in ipairs(peers) do
		list[i] = { player_go = { exists = function() return true end, owner = function() return p end } }
	end

	return list
end

local function router(denied)
	return { transmit_to = function(_, peer, name, reason) denied[#denied + 1] = peer .. ":" .. name .. ":" .. tostring(reason) end }
end

-- ========== 1. 难度
do
	local lobby = new_lobby({ "p1" }, "p1", "p1")
	local env = make_env("p1", lobby)
	local ds = env.DifficultySettings

	check(#ds.difficulty_points_scale == 15, "难度倍数补到 15 档")
	check(ds.difficulty_points_scale[4] == 2, "1～4 档不动")
	check(ds.difficulty_points_scale[13] == 4.25, "13 人档为 4.25")

	-- 照抄原版 difficulty_settings 172-192 行
	local function calc(mission_diff, dist, pct, n)
		if n == 0 then
			return 0
		end

		local a = 0.5 + pct * 0.5
		local b = math.pow(mission_diff, ds.difficulty_exponent) * ds.difficulty_base * ds.difficulty_points_scale[n]

		return math.max(1, 1 + a * b)
	end

	local last = 0

	for n = 1, 13 do
		local ok, v = pcall(calc, 10, 0.5, 0.5, n)

		check(ok and type(v) == "number", n .. " 人难度算得出 " .. tostring(v))
		check(ok and v > last, n .. " 人比 " .. (n - 1) .. " 人难")
		last = ok and v or last
	end
end

-- ========== 2～4. 房主换人
local P = { "11000014312d77f", "11000011b176f55", "110000171754675", "11000013220ca09", "11000013c1f7665", "110000145e47753", "11000012f70d21e" }
local VANILLA = "11000019999aaaa"

do
	-- 房主 P[1] 认得 P[2]～P[6] 开了 8 人模式（加入申请时记的）
	local hl = new_lobby({ P[1], P[2], P[3], P[4], P[5], P[6] }, P[1], P[1])
	local henv, hrun = make_env(P[1], hl)

	for i = 2, 6 do
		henv.HellBox8P.peers[P[i]] = true
	end

	hrun() -- 再跑一次 = 0.5 秒后的 hook_all

	local str = hl:get_room_data_string()
	local parsed = data_string_to_table(str, henv.GameSettings.room_data_values)

	check(parsed.hb8 == "1", "房主写了 hb8")
	check(type(parsed.hb8p) == "string" and #parsed.hb8p == 6 * 6 + 5, "房主写了 6 个人的末 6 位 " .. tostring(parsed.hb8p))
	check(hl.updates > 0, "写完马上通知房间数据变了")
	check(#str < 200, "房间数据串不太长（" .. #str .. " 字）")

	local vanilla = data_string_to_table(str, bimap(ROOM_KEYS))

	check(vanilla.hb8p == nil and vanilla.hb8 == nil, "原版只认前 21 格，不受影响")

	-- 客机 P[2]：一开始谁也不认得
	local cl = new_lobby({ P[1], P[2], P[3], P[4], P[5], P[6], P[7] }, P[1], P[2])
	local cenv, crun, denied, accepted = make_env(P[2], cl)

	check(cenv.HellBox8P.peers[P[3]] == nil, "客机原来不认得别人")

	local st = setmetatable({}, { __index = cenv.StateGame })

	cenv.StateGame.rpc_on_lobby_data_changed(st, P[1], str)
	check(st.got == str, "原版的房间数据处理照常走")

	for i = 3, 6 do
		check(cenv.HellBox8P.peers[P[i]] == true, "客机记下 " .. P[i] .. " 开了 8 人模式")
	end

	check(cenv.HellBox8P.peers[P[7]] ~= true, "名单里没有的人不记")

	-- 房主 P[1] 闪退：P[2] 接手当房主。房里剩 P[2]～P[5]（4 个人），P[6] 重新申请加入
	cl.host_peer = P[2]
	cl.members_list = { P[2], P[3], P[4], P[5], P[6] }

	local menu = setmetatable({ players = players_of({ P[2], P[3], P[4], P[5] }), network_router = router(denied) }, { __index = cenv.StateMenu })

	cenv.StateMenu.rpc_on_join_request(menu, P[6], "hash", "eh|hb8", "np", 1)
	check(#accepted == 1 and accepted[1] == P[6] and #denied == 0, "新房主让第 5 个开了 8 人模式的人进来")

	-- 对照：新房主不认得房里的人（修之前的样子）→ 会被拒
	local ol = new_lobby({ P[2], P[3], P[4], P[5], P[6] }, P[2], P[2])
	local oenv, _, odenied, oaccepted = make_env(P[2], ol)
	local omenu = setmetatable({ players = players_of({ P[2], P[3], P[4], P[5] }), network_router = router(odenied) }, { __index = oenv.StateMenu })

	oenv.StateMenu.rpc_on_join_request(omenu, P[6], "hash", "eh|hb8", "np", 1)
	check(#oaccepted == 0 and #odenied == 1, "对照：不认得房里的人时第 5 个人被拒（就是这次的毛病）")

	-- 房里有原版玩家：照样按 4 人挡
	local vl = new_lobby({ P[2], P[3], P[4], VANILLA, P[6] }, P[2], P[2])
	local venv, _, vdenied, vaccepted = make_env(P[2], vl)

	venv.StateGame.rpc_on_lobby_data_changed(setmetatable({}, { __index = venv.StateGame }), P[1], str)

	local vmenu = setmetatable({ players = players_of({ P[2], P[3], P[4], VANILLA }), network_router = router(vdenied) }, { __index = venv.StateMenu })

	venv.StateMenu.rpc_on_join_request(vmenu, P[6], "hash", "eh|hb8", "np", 1)
	check(#vaccepted == 0 and #vdenied == 1, "房里有原版玩家时照样按 4 人挡")

	-- 新房主接着写 hb8p：把自己和认得的人写进去，下一个接手的也认得
	crun()

	local p2 = data_string_to_table(cl:get_room_data_string(), cenv.GameSettings.room_data_values)

	check(type(p2.hb8p) == "string" and p2.hb8p:find(P[2]:sub(-6), 1, true) and p2.hb8p:find(P[6]:sub(-6), 1, true), "新房主接着写名单 " .. tostring(p2.hb8p))

	-- 2026-11-28 实机（用户：房主掉了以后房间显示 8 人，房里剩 4 个人时就进不去）：刚进房时 Steam 房间成员表还没同步全，
	-- 收到名单那一刻只看得到房主和自己（日志 20:49:22「learned 1」，开局才「learned 7」）；名单要等下次有变化才再发。
	-- 这时房主掉线、他接手，房里的人他一个都不认得 → 按 4 人挡。名单里的人要先记下来，等成员表同步了也认得。
	local ll = new_lobby({ P[1], P[2] }, P[1], P[2])
	local lenv, _, ldenied, laccepted = make_env(P[2], ll)

	lenv.StateMenu.rpc_on_lobby_data_changed(setmetatable({}, { __index = lenv.StateMenu }), P[1], str)
	ll.members_list = { P[1], P[2], P[3], P[4], P[5], P[6] } -- 成员表随后同步全
	ll.host_peer = P[2]
	ll.members_list = { P[2], P[3], P[4], P[5], P[6] }

	local lmenu = setmetatable({ players = players_of({ P[2], P[3], P[4], P[5] }), network_router = router(ldenied) }, { __index = lenv.StateMenu })

	lenv.StateMenu.rpc_on_join_request(lmenu, P[6], "hash", "eh|hb8", "np", 1)
	check(#laccepted == 1 and #ldenied == 0, "收名单时成员表没同步全，接手当房主后第 5 个人照样能进")

	-- 原版玩家（名单里没有）还是挡；有人这次申请时说自己是原版，以申请时说的为准
	local nl = new_lobby({ P[1], P[2] }, P[1], P[2])
	local nenv, _, ndenied, naccepted = make_env(P[2], nl)

	nenv.StateMenu.rpc_on_lobby_data_changed(setmetatable({}, { __index = nenv.StateMenu }), P[1], str)
	nl.host_peer = P[2]
	nl.members_list = { P[2], P[3], P[4], VANILLA, P[6] }

	local nmenu = setmetatable({ players = players_of({ P[2], P[3], P[4], VANILLA }), network_router = router(ndenied) }, { __index = nenv.StateMenu })

	nenv.StateMenu.rpc_on_join_request(nmenu, P[6], "hash", "eh|hb8", "np", 1)
	check(#naccepted == 0 and #ndenied == 1, "名单里没有的原版玩家在房里时照样按 4 人挡")

	nenv.HellBox8P.peers[P[3]] = false -- P[3] 后来关了 8 人模式重新申请过
	nl.members_list = { P[2], P[3], P[4], P[5], P[6] }
	nmenu.players = players_of({ P[2], P[3], P[4], P[5] })
	nenv.StateMenu.rpc_on_join_request(nmenu, P[6], "hash", "eh|hb8", "np", 1)
	check(#naccepted == 0 and #ndenied == 2, "申请时说自己是原版的，名单里有也按原版算")
end

-- ========== 5. 三级版本兼容（原版 4 / 老版 8 / 新版 13）与 13 人房主迁移
do
	local P13 = {}

	for i = 1, 14 do
		P13[i] = string.format("11000013000%04x", i)
	end

	local LEGACY8 = "110000180008888"
	local hl = new_lobby({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8], P13[9] }, P13[1], P13[1])
	local henv, hrun, hdenied, haccepted = make_env(P13[1], hl)

	for i = 2, 8 do
		henv.HellBox8P.peer_cap[P13[i]] = 13
		henv.HellBox8P.peers[P13[i]] = true
	end

	hrun()

	local str13 = hl:get_room_data_string()
	local parsed13 = data_string_to_table(str13, henv.GameSettings.room_data_values)

	check(parsed13.hb8 == "1" and parsed13.hb13 == "1", "房间数据同时写 hb8=1 与 hb13=1")
	check(type(parsed13.hb13p) == "string" and parsed13.hb13p:find(P13[8]:sub(-6), 1, true), "房间数据写 13p 末 6 位名单")

	-- 全员 13 人版：第 9～13 人可进，第 14 人被拒
	local hmenu = setmetatable({ players = players_of({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8] }), network_router = router(hdenied) }, { __index = henv.StateMenu })

	henv.StateMenu.rpc_on_join_request(hmenu, P13[9], "hash", "eh|hb8|hb13", "np", 1)
	check(#haccepted == 1 and haccepted[1] == P13[9], "全员新版允许第 9 人加入")

	-- 老版 8 人客户端试图进已有第 9 号位的房间：必须拒绝防对方闪退，发版本不符
	hmenu.players = players_of({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8], P13[9] })
	henv.StateMenu.rpc_on_join_request(hmenu, LEGACY8, "hash", "eh|hb8", "np", 1)
	check(#hdenied == 1, "9 号位有人时拒绝老版 8 人客户端")
	check(hdenied[1]:find("network_join_denied_wrong_version", 1, true) ~= nil, "9 号位拒老版 8 人客户端发 wrong_version: " .. tostring(hdenied[1]))

	-- 房里有老版 8 人客户端（在 1～8 号内）：上限降为 8，第 9 人（新版）被拒。2026-12-04 批次 0c：房间自己的上限坐满 = 真满，发房间已满
	henv.HellBox8P.peer_cap[LEGACY8] = 8
	henv.HellBox8P.peers[LEGACY8] = true
	hmenu.players = players_of({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], LEGACY8 })
	henv.StateMenu.rpc_on_join_request(hmenu, P13[10], "hash", "eh|hb8|hb13", "np", 1)
	check(#hdenied == 2, "房里有老版 8 人玩家时按 8 人上限拒第 9 人")
	check(hdenied[2]:find("network_join_denied_game_full", 1, true) ~= nil, "房间上限（8）坐满拒新版第 9 人发 game_full: " .. tostring(hdenied[2]))

	-- 全员新版 13 人已满：第 14 人被拒（真满了，发房间已满 game_full）
	local full13 = {}

	for i = 1, 13 do
		full13[i] = P13[i]
		henv.HellBox8P.peer_cap[P13[i]] = 13
		henv.HellBox8P.peers[P13[i]] = true
	end

	hmenu.players = players_of(full13)
	henv.StateMenu.rpc_on_join_request(hmenu, P13[14], "hash", "eh|hb8|hb13", "np", 1)
	check(#hdenied == 3, "13 人满员时拒第 14 人")
	check(hdenied[3]:find("network_join_denied_game_full", 1, true) ~= nil, "13 人真满拒第 14 人发 game_full: " .. tostring(hdenied[3]))

	-- 2026-12-04 批次 0c：房里 8 个新版玩家（房间上限 13 没满），老版 8 人客户端来当第 9 人：是它自己版本上限不够，发版本不符
	local LEGACY8B = "legacy8b"
	hmenu.players = players_of({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8] })
	henv.StateMenu.rpc_on_join_request(hmenu, LEGACY8B, "hash", "eh|hb8", "np", 1)
	check(#hdenied == 4, "老版 8 人客户端当第 9 人被拒")
	check(hdenied[4]:find("network_join_denied_wrong_version", 1, true) ~= nil, "对方版本上限不够发 wrong_version: " .. tostring(hdenied[4]))

	-- 仅限 HellBox（hb_only）拒原版玩家：发版本不符
	local hb_only_src = src:gsub('"@HELLBOX_8P_ONLY@"', '"1"')
	local hl_o = new_lobby({ P13[1], P13[2] }, P13[1], P13[1])
	local o_denied = {}
	local o_env = make_env(P13[1], hl_o)
	local o_chunk = assert(loadstring(hb_only_src, "hellbox_8p_only"))
	o_env.StateMenu._hb8_join = nil
	setfenv(o_chunk, o_env)
	o_chunk()
	local o_menu = setmetatable({ players = players_of({ P13[1], P13[2] }), network_router = router(o_denied) }, { __index = o_env.StateMenu })
	o_env.StateMenu.rpc_on_join_request(o_menu, VANILLA, "hash", "eh", "np", 1)
	check(#o_denied == 1 and o_denied[1]:find("network_join_denied_wrong_version", 1, true) ~= nil,
		"hb_only 拒原版玩家发 wrong_version: " .. tostring(o_denied[1]))

	-- 新版房主迁移后通过 hb13p 认得 13p 玩家，可继续放进第 9 人
	local cl13 = new_lobby({ P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8], P13[9], P13[10] }, P13[1], P13[2])
	local cenv13, _, cdenied13, caccepted13 = make_env(P13[2], cl13)

	cenv13.StateMenu.rpc_on_lobby_data_changed(setmetatable({}, { __index = cenv13.StateMenu }), P13[1], str13)
	cl13.host_peer = P13[2]

	local cmenu13 = setmetatable({ players = players_of({ P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8], P13[1] }), network_router = router(cdenied13) }, { __index = cenv13.StateMenu })

	cenv13.StateMenu.rpc_on_join_request(cmenu13, P13[9], "hash", "eh|hb8|hb13", "np", 1)
	check(#caccepted13 == 1 and #cdenied13 == 0, "13 人房主迁移后凭 hb13p 允许第 9 人加入")
end

-- ========== 6. 关闭 HellBox（HellBoxAlive.on() == false）时多人不生效，按原版 4 人运行
do
	local alive_flag = true
	local created_n = {}
	local hl = new_lobby({ P[1], P[2], P[3], P[4] }, P[1], P[1])
	local henv, hrun, hdenied, haccepted = make_env(P[1], hl)
	henv.HellBoxAlive = { on = function() return alive_flag end, off = function() return not alive_flag end }
	henv.NetworkRoom = { create = function(_self, n) created_n[#created_n + 1] = n end }
	henv.MenuScreenCampaignMultiplayer = {
		extract_room_info = function(_self, _name, _data) return { num_players = 4 } end,
		extract_friend_room_info = function(_self, _name, _info) return { num_players = 4 } end,
		draw_rooms_info = function() end,
		trigger_join_dialog = function(self) self.last_join_n = self.displayable_rooms[self.selected_room].num_players end,
	}
	for i = 2, 4 do
		henv.HellBox8P.peer_cap[P[i]] = 13
		henv.HellBox8P.peers[P[i]] = true
	end

	-- 开着 HellBox：engine_hash 带 |hb8|hb13、建房用 13、房间数据有 hb8/hb13、第 5 人可进
	hrun()
	check(henv.BUILD_ENGINE_HASH == "test_hash|hb8|hb13", "HellBox 开着时 engine_hash 带 |hb8|hb13")
	henv.NetworkRoom:create(4)
	check(created_n[#created_n] == 13, "HellBox 开着时建房上限改为 13")
	local on_data = data_string_to_table(hl:get_room_data_string(), henv.GameSettings.room_data_values)
	check(on_data.hb8 == "1" and on_data.hb13 == "1", "HellBox 开着时房间数据带 hb8/hb13")

	-- 关闭 HellBox：engine_hash 还原、建房用 4、房间数据清空、第 5 人被拒、<=4 人允许原版玩家进、房间列表按 4 人算
	alive_flag = false
	hrun()
	check(henv.BUILD_ENGINE_HASH == "test_hash", "HellBox 关闭后 engine_hash 还原为原版")
	henv.NetworkRoom:create(4)
	check(created_n[#created_n] == 4, "HellBox 关闭后建房上限保持原版 4")
	local off_data = data_string_to_table(hl:get_room_data_string(), henv.GameSettings.room_data_values)
	check(off_data.hb8 == nil and off_data.hb13 == nil and off_data.hb8p == nil and off_data.hb13p == nil, "HellBox 关闭后房间数据清空 hb8/hb13")

	local menu = setmetatable({ players = players_of({ P[1], P[2], P[3], P[4] }), network_router = router(hdenied) }, { __index = henv.StateMenu })
	henv.StateMenu.rpc_on_join_request(menu, P[5], "hash", "eh|hb8|hb13", "np", 1)
	check(#haccepted == 0 and #hdenied == 1, "HellBox 关闭后第 5 人（即使有 HellBox）也被拒")
	check(hdenied[1]:find("network_join_denied_game_full", 1, true) ~= nil, "HellBox 关闭后超过 4 人发 game_full: " .. tostring(hdenied[1]))

	-- HellBox 关闭后 <=4 人但占着 >4 号槽位（hb_off_high_slot）：2026-12-04 批次 0d 用户定改发 game_full（房间已满）
	local hi_players = players_of({ P[1] })
	hi_players[2] = { player_go = { exists = function() return false end } }
	hi_players[3] = { player_go = { exists = function() return false end } }
	hi_players[4] = { player_go = { exists = function() return false end } }
	hi_players[5] = { player_go = { exists = function() return true end, owner = function() return P[2] end } }
	menu.players = hi_players
	henv.StateMenu.rpc_on_join_request(menu, P[6], "hash", "eh|hb8|hb13", "np", 1)
	check(#hdenied == 2 and hdenied[2]:find("network_join_denied_game_full", 1, true) ~= nil,
		"HellBox 关闭后高槽位拦截发 game_full（批次 0d）: " .. tostring(hdenied[2]))

	menu.players = players_of({ P[1], P[2], P[3] })
	henv.StateMenu.rpc_on_join_request(menu, VANILLA, "hash", "eh", "np", 1)
	check(#haccepted == 1 and haccepted[1] == VANILLA, "HellBox 关闭后 <=4 人时允许原版无 MOD 玩家进房")

	local mp = setmetatable({ displayable_rooms = {}, selected_room = 1 }, { __index = henv.MenuScreenCampaignMultiplayer })
	local r13 = mp:extract_room_info("room", hl:get_room_data_string() .. "|1| |1| ")
	r13._hb8_cap = 13
	mp.displayable_rooms[1] = r13
	mp:draw_rooms_info()
	check(r13["#MAX_PLAYERS"] == 4, "HellBox 关闭后房间列表显示上限按原版 4")
	mp:trigger_join_dialog()
	check(mp.last_join_n == 4, "HellBox 关闭后进房校验不做 13 人偏移")

	-- 重新打开 HellBox：恢复多人上限与标记
	alive_flag = true
	hrun()
	check(henv.BUILD_ENGINE_HASH == "test_hash|hb8|hb13", "重新打开 HellBox 后恢复 engine_hash 多人标记")
	mp:draw_rooms_info()
	check(r13["#MAX_PLAYERS"] == 13, "重新打开 HellBox 后房间列表恢复显示 13")
end

-- ========== 7. 开发者全数据版隐藏开关（allow_plain_join）：<=4 人同步放行原版，>4 人仍防闪退拦截，公开版编译态锁死
do
	local function run_hb_only_case(dev_flag)
		local s = src:gsub('"@HELLBOX_8P_ONLY@"', '"1"'):gsub('"@HELLBOX_DEV_BUILD@"', dev_flag and '"1"' or '""')
		local hl_d = new_lobby({ P[1], P[2] }, P[1], P[1])
		local denied, accepted = {}, {}
		local env = make_env(P[1], hl_d)
		env.StateMenu = {
			rpc_on_join_request = function(_self, peer) accepted[#accepted + 1] = peer end,
		}
		env.HellBoxOptions = { eight_players = true, allow_plain_join = false }
		local chunk = assert(loadstring(s, "hellbox_8p_plain_" .. tostring(dev_flag)))
		setfenv(chunk, env)
		chunk()
		local menu = setmetatable({ players = players_of({ P[1], P[2] }), network_router = router(denied) }, { __index = env.StateMenu })
		return env, menu, denied, accepted
	end

	-- 7a) 公开发行版（DEV_BUILD=false）：即使硬写 allow_plain_join=true，依然被 hb_only 拦截
	local penv, pmenu, pdenied, paccepted = run_hb_only_case(false)
	penv.HellBoxOptions.allow_plain_join = true
	penv.StateMenu.rpc_on_join_request(pmenu, VANILLA, "hash", "eh", "np", 1)
	check(#paccepted == 0 and #pdenied == 1 and pdenied[1]:find("network_join_denied_wrong_version", 1, true) ~= nil,
		"公开版编译态锁死 allow_plain_join，依然拦截原版无 MOD 玩家")

	-- 7b) 全数据版（DEV_BUILD=true）：默认仍拦 -> 开启后 <=4 人放行 -> 超过 4 人仍拦防闪退 -> 关闭后立刻恢复拦截
	local denv, dmenu, ddenied, daccepted = run_hb_only_case(true)
	denv.StateMenu.rpc_on_join_request(dmenu, VANILLA, "hash", "eh", "np", 1)
	check(#daccepted == 0 and #ddenied == 1, "全数据版默认关闭 allow_plain_join 时照常拦截原版玩家")

	denv.HellBoxOptions.allow_plain_join = true
	denv.StateMenu.rpc_on_join_request(dmenu, VANILLA, "hash", "eh", "np", 1)
	check(#daccepted == 1 and daccepted[1] == VANILLA and #ddenied == 1,
		"全数据版开启 allow_plain_join 后 <=4 人同步放行原版无 MOD 玩家")

	-- 已满 4 人时原版玩家申请当第 5 人：仍拦截防对方 4 人数组闪退
	dmenu.players = players_of({ P[1], P[2], P[3], P[4] })
	denv.StateMenu.rpc_on_join_request(dmenu, VANILLA, "hash", "eh", "np", 1)
	check(#daccepted == 1 and #ddenied == 2,
		"全数据版开启 allow_plain_join 但房内已满 4 人时仍拦截原版玩家防闪退")

	-- 切回关闭：<=4 人立刻恢复 hb_only 拦截
	dmenu.players = players_of({ P[1], P[2] })
	denv.HellBoxOptions.allow_plain_join = false
	denv.StateMenu.rpc_on_join_request(dmenu, VANILLA, "hash", "eh", "np", 1)
	check(#daccepted == 1 and #ddenied == 3,
		"全数据版关闭 allow_plain_join 后立刻恢复无 MOD 玩家拦截")
end

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
