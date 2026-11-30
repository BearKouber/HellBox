-- 8 人房间：原版只留 4 格的两处（成就击杀表、飞船 NPC 对话）离线检查。2026-11-28。
-- 用法：luajit tools/mp8_slots_check.lua [hellbox_8p.lua]
-- 假的 TrophyManager / InteractableNpcDialogueComponent 照原版源码出错的那几行写（trophy_manager 52、720 行；
-- interactable_npc_dialogue_component 634、1087、1186-1195、1214、1222-1231、1282 行）：
--   1. 没挂 hellbox_8p 时，第 5 号击杀 / 建对话队列 / 按交互都会报错（证明假类和原版出错方式一样）
--   2. 挂上以后：第 5～8 号击杀记进第 5～8 格；对话队列只建 1～4 号、不改调用方传进来的表；5 号按交互被忽略；1～4 号照常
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

local function make_classes()
	local Trophy = {}

	function Trophy.set_players(self, players)
		self.players = players
		self.player_kill_infos = { {}, {}, {}, {} }
	end

	function Trophy.update(self, dt) end

	function Trophy.on_enemy_killed(self, killed, attacker, owner)
		for i, p in ipairs(self.players) do
			if p.owned and p.avatar == owner then
				self.player_kill_infos[i][#self.player_kill_infos[i] + 1] = 1
			end
		end
	end

	local Npc = {}

	local function queue_for(state, id)
		local q = state.dialogue_queues[id]

		for _, item in pairs(q) do
			item.remove = true
		end

		q[#q + 1] = { category = "default", notice = false }
	end

	function Npc.command_master(self, unit, context, command, data)
		local state = context.state

		if command == "interact" then
			local who = type(data) == "table" and data.interacting_unit or data
			local id = state.player_unit_info[who].player_id

			state.talking = state.dialogue_queues[id][#state.dialogue_queues[id]].category ~= nil
			state.interacting_unit = who
		elseif command == "create_dialogue_queues" or command == "add_category_to_queue" then
			for id, info in pairs(data.player_info) do
				if info then
					queue_for(state, id)
				end
			end
		elseif command == "create_single_dialogue_queue" then
			queue_for(state, data.player_id)
		elseif command == "queue_all_dialogues" then
			for id, on in pairs(data) do
				if on then
					state.dialogue_queues[id] = { { category = "all" } }
					state.next_dialogue_ids[id] = 1
				end
			end
		end
	end

	return Trophy, Npc
end

local function new_npc_state()
	local info = {}

	for i = 1, 8 do
		info["unit" .. i] = { player_id = i }
	end

	return { state = { dialogue_queues = { {}, {}, {}, {} }, next_dialogue_ids = { 0, 0, 0, 0 }, player_unit_info = info } }
end

local function players8()
	local list = {}

	for i = 1, 8 do
		list[i] = { owned = true, avatar = "unit" .. i }
	end

	return list
end

-- 1. 原版样子：5 号出错
do
	local Trophy, Npc = make_classes()
	local t = setmetatable({}, { __index = Trophy })

	t:set_players(players8())
	check(not pcall(t.on_enemy_killed, t, "bug", "gun", "unit5"), "原版：5 号击杀应报错（假类要和原版一样）")

	local ctx = new_npc_state()
	local info = {}

	for i = 1, 5 do
		info[i] = { xp = 0 }
	end

	check(not pcall(Npc.command_master, {}, "npc", ctx, "create_dialogue_queues", { player_info = info }), "原版：5 人建对话队列应报错")
	check(not pcall(Npc.command_master, {}, "npc", new_npc_state(), "interact", "unit5"), "原版：5 号按交互应报错")
end

-- 2. 挂上 hellbox_8p
local fh = assert(io.open(path, "rb"))
local src = fh:read("*a"):gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"rows"')
fh:close()

local Trophy, Npc = make_classes()
local env = setmetatable({
	HellBox8P = nil,
	HellBoxLog = function() end,
	BUILD_ENGINE_HASH = "test_hash",
	Application = { time_since_launch = function() return 0 end },
	QuaternionAux = { box_elements = function(_, a, b, c, d) return { a, b, c, d } end },
	GameSettings = { player_colors = { 1, 2, 3, 4 }, player_names = { "A", "B", "C", "D" }, room_data_values = {},
		friends_data_values = {}, multiplayer_filters = {} },
	TrophyManager = Trophy,
	InteractableNpcDialogueComponent = Npc,
}, { __index = _G })
env._G = env

local chunk = assert(loadstring(src, "hellbox_8p"))
setfenv(chunk, env)
check(pcall(chunk), "hellbox_8p 运行")
check(rawget(Trophy, "_hb8_trophy") == true, "成就类已挂上")
check(rawget(Npc, "_hb8_npc") == true, "NPC 对话类已挂上")

do
	local t = setmetatable({}, { __index = Trophy })

	local function players13()
		local ps = {}

		for i = 1, 13 do
			ps[i] = { owned = true, avatar = "unit" .. i }
		end

		return ps
	end

	t:set_players(players13())
	check(#t.player_kill_infos == 13, "成就击杀表补到 13 格")

	for i = 1, 13 do
		local ok, err = pcall(t.on_enemy_killed, t, "bug", "gun", "unit" .. i)

		check(ok, i .. " 号击杀不报错 " .. tostring(err))
		check(#t.player_kill_infos[i] == 1, i .. " 号击杀记进自己那格")
	end

	-- 挂上之前就建好的 4 格表：下一帧 update 补上
	local old = setmetatable({ players = players13(), player_kill_infos = { {}, {}, {}, {} } }, { __index = Trophy })

	old:update(0.016)
	check(#old.player_kill_infos == 13, "旧的 4 格表在 update 时补到 13 格")
	check(pcall(old.on_enemy_killed, old, "bug", "gun", "unit13"), "补上后 13 号击杀不报错")
end

do
	local ctx = new_npc_state()
	local info = {}

	for i = 1, 8 do
		info[i] = { xp = 0 }
	end

	local data = { player_info = info, planet_name = "p" }
	local ok, err = pcall(Npc.command_master, {}, "npc", ctx, "create_dialogue_queues", data)

	check(ok, "8 人建对话队列不报错 " .. tostring(err))

	for i = 1, 4 do
		check(#ctx.state.dialogue_queues[i] == 1, i .. " 号照常建了队列")
	end

	check(ctx.state.dialogue_queues[5] == nil and #ctx.state.dialogue_queues == 4, "5～8 号没建队列（格子还是 4 个）")
	check(data.player_info == info and info[8] ~= nil, "没改调用方传进来的表")

	ok, err = pcall(Npc.command_master, {}, "npc", ctx, "add_category_to_queue", { player_info = info, category_to_add = "unlock" })
	check(ok, "8 人加对话类别不报错 " .. tostring(err))

	ok = pcall(Npc.command_master, {}, "npc", ctx, "create_single_dialogue_queue", { player_id = 6 })
	check(ok and ctx.state.dialogue_queues[6] == nil, "6 号单独建队列被跳过")
	local n2 = #ctx.state.dialogue_queues[2]

	ok = pcall(Npc.command_master, {}, "npc", ctx, "create_single_dialogue_queue", { player_id = 2 })
	check(ok and #ctx.state.dialogue_queues[2] == n2 + 1, "2 号单独建队列照常")

	ok = pcall(Npc.command_master, {}, "npc", ctx, "queue_all_dialogues", { true, true, true, true, true, true })
	check(ok and ctx.state.dialogue_queues[5] == nil and #ctx.state.next_dialogue_ids == 4, "全部排队只排 1～4 号（网络数组不变长）")

	ok, err = pcall(Npc.command_master, {}, "npc", ctx, "interact", { interacting_unit = "unit5" })
	check(ok and ctx.state.interacting_unit == nil, "5 号按交互被忽略、不报错 " .. tostring(err))
	ok = pcall(Npc.command_master, {}, "npc", ctx, "interact", "unit8")
	check(ok and ctx.state.interacting_unit == nil, "8 号按交互（直接传单位）被忽略")
	ok, err = pcall(Npc.command_master, {}, "npc", ctx, "interact", "unit3")
	check(ok and ctx.state.interacting_unit == "unit3" and ctx.state.talking, "3 号按交互照常对话 " .. tostring(err))
end

-- 再挂一次（每 0.5 秒 hook_all）不套第二层
do
	local before_t, before_n = Trophy.set_players, Npc.command_master

	env.HellBox8P.tick = nil
	local again = assert(loadstring(src, "hellbox_8p"))

	setfenv(again, env)
	check(pcall(again), "再跑一次")
	check(Trophy.set_players == before_t and Npc.command_master == before_n, "不重复包")
end

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
