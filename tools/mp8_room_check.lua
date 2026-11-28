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
	return { transmit_to = function(_, peer, name) denied[#denied + 1] = peer .. ":" .. name end }
end

-- ========== 1. 难度
do
	local lobby = new_lobby({ "p1" }, "p1", "p1")
	local env = make_env("p1", lobby)
	local ds = env.DifficultySettings

	check(#ds.difficulty_points_scale == 8, "难度倍数补到 8 档")
	check(ds.difficulty_points_scale[4] == 2, "1～4 档不动")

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

	for n = 1, 8 do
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

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
