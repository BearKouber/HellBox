-- Three-Race Monster Mix (multi_race_mix) offline LuaJIT unit test suite
-- Run: luajit.exe P:\Claude\HellBox\tools\mix_race_check.lua

local pass, fail = 0, 0
local function check(cond, name)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("[FAIL] " .. tostring(name))
	end
end

local SRC = [[P:\Claude\HellBox\mod\src\]]

-- Minimal global mocks
_G.Application = {
	time_since_launch = function() return 100.0 end,
	can_get = function(kind, path)
		if kind == "unit" and type(path) == "string" then
			return true
		end
		return false
	end,
	user_settings_path = function() return "" end,
}

local pkg_state = { loaded = {}, online = {}, sizes = {
	["resource_packages/race_bugs"] = 1000,
	["resource_packages/race_cyborgs"] = 2000,
	["resource_packages/race_illuminates"] = 3000,
	["resource_packages/race_bugs_boss"] = 500,
	["resource_packages/race_cyborgs_boss"] = 600,
	["resource_packages/race_illuminates_boss"] = 700,
} }

_G.Boot = {
	package_manager = {
		load_package = function(self, pkg, sync)
			pkg_state.loaded[pkg] = (pkg_state.loaded[pkg] or 0) + 1
			pkg_state.online[pkg] = true
		end,
		unload_package = function(self, pkg)
			pkg_state.loaded[pkg] = (pkg_state.loaded[pkg] or 1) - 1
			if pkg_state.loaded[pkg] <= 0 then
				pkg_state.loaded[pkg] = nil
				pkg_state.online[pkg] = nil
			end
		end,
		is_package_online = function(self, pkg)
			return pkg_state.online[pkg] == true
		end,
		get_size_in_bytes = function(self, pkg)
			return pkg_state.sizes[pkg] or 0
		end,
		get_loaded_bytes = function(self, pkg)
			return pkg_state.online[pkg] and (pkg_state.sizes[pkg] or 0) or 0
		end,
	},
}

-- Mock lobby & HellBoxMulti
local mock_lobby_data = {}
local mock_is_host = false
local mock_in_lobby = false
local mock_multi_on = false

_G.SteamLobby = {
	data = function(_, k) return mock_lobby_data[k] end,
	set_data = function(_, k, v) mock_lobby_data[k] = v end,
}
_G.NetworkGlobal = {
	lobby = {
		lobby = {},
		backend_type = "STEAM",
		is_valid = function() return mock_in_lobby end,
		is_host = function() return mock_is_host end,
	},
}
_G.HellBox8P = { on = false }
_G.HellBoxAlive = { off = false }

-- Mock GeneratedLevel class
_G.GeneratedLevel = {
	load_resources = function(self, sync) return "base_load" end,
	has_loaded_resources = function(self) return true end,
	get_package_size_in_bytes = function(self) return 10000 end,
	get_package_loaded_bytes = function(self) return 10000 end,
	release_enemy_package = function(self) return true end,
	unload_resources = function(self) return true end,
}

-- Mock CustomModifiersMod
local mock_params = {}
local mock_replay_params = {}
_G.CustomModifiersMod = {
	mods = mock_params,
	param = function(k, d)
		if mock_params[k] ~= nil then return mock_params[k] end
		return d
	end,
	param_on = function(k) return mock_params[k] == true end,
	replay_param = function(k, d)
		if mock_replay_params[k] ~= nil then return mock_replay_params[k] end
		return d
	end,
	replay_param_on = function(k) return mock_replay_params[k] == true end,
	overlay_events = function(ev, env, cond) return ev, env, cond end,
	boss_params = function() return nil end,
	rules = {},
}

-- Load hellbox_play.lua
local ok_hp, err_hp = pcall(dofile, SRC .. "hellbox_play.lua")
check(ok_hp, "load hellbox_play.lua: " .. tostring(err_hp))
local HP = _G.HellBoxPlay
check(type(HP) == "table", "HellBoxPlay global exists")

-- Wrap GeneratedLevel
HP.wrap_boss_level(_G.GeneratedLevel)
check(_G.GeneratedLevel._hb_play_boss_level == true, "GeneratedLevel wrapped by hellbox_play")

-- 1. Test solo package load / online / bytes / unload
mock_in_lobby = false
_G.HellBox8P.on = false
mock_params.mix_race_on = true
mock_params.mix_races = "all"

local gl_solo = setmetatable({
	enemy = "bugs",
	enemy_package_name = "resource_packages/race_bugs",
	mission_type_name = "mission",
	difficulty = 12,
	seed = 12345,
}, { __index = _G.GeneratedLevel })

gl_solo:load_resources(false)
check(pkg_state.loaded["resource_packages/race_cyborgs"] == 1, "solo loads race_cyborgs")
check(pkg_state.loaded["resource_packages/race_illuminates"] == 1, "solo loads race_illuminates")
check(pkg_state.loaded["resource_packages/race_bugs"] == nil, "solo does not double-load home race_bugs")
check(gl_solo:has_loaded_resources() == true, "solo has_loaded_resources true when online")
pkg_state.online["resource_packages/race_cyborgs"] = false
check(gl_solo:has_loaded_resources() == false, "solo has_loaded_resources false while extra pkg loading")
pkg_state.online["resource_packages/race_cyborgs"] = true
check(gl_solo:get_package_size_in_bytes() == 15000, "size includes cyborgs+illuminates (10000+2000+3000)")
check(gl_solo:get_package_loaded_bytes() == 15000, "loaded bytes includes cyborgs+illuminates")
local online_r = HP.online_mix_races(gl_solo)
check(type(online_r) == "table" and #online_r == 2, "online_mix_races returns 2 foreign races")

gl_solo:unload_resources()
check(pkg_state.loaded["resource_packages/race_cyborgs"] == nil, "unload frees race_cyborgs")
check(pkg_state.loaded["resource_packages/race_illuminates"] == nil, "unload frees race_illuminates")

-- 2. Test public 4P host safety gate (multi_on = false -> MUST NOT load extra packages)
mock_in_lobby = true
mock_is_host = true
_G.HellBox8P.on = false
local gl_pub = setmetatable({
	enemy = "bugs",
	enemy_package_name = "resource_packages/race_bugs",
	mission_type_name = "mission",
	difficulty = 12,
}, { __index = _G.GeneratedLevel })
gl_pub:load_resources(false)
check(pkg_state.loaded["resource_packages/race_cyborgs"] == nil, "public 4P host blocks race_cyborgs")
check(pkg_state.loaded["resource_packages/race_illuminates"] == nil, "public 4P host blocks race_illuminates")
check(HP.online_mix_races(gl_pub) == nil, "public 4P host online_mix_races is nil")

-- 3. Test multi-player host broadcast & guest preload (even with follow = false!)
mock_in_lobby = true
mock_is_host = true
_G.HellBox8P.on = true
mock_params.mix_races = "bugs_cyborgs"
HP.refresh_role("ship", {})
local published = mock_lobby_data["hellbox_play"]
check(type(published) == "string" and published:find("mr=bugs_cyborgs", 1, true) ~= nil, "multi host publishes mr=bugs_cyborgs: " .. tostring(published))

-- Switch to guest with follow = false
mock_is_host = false
HP.cfg.follow = false
mock_params.mix_race_on = false
HP.refresh_role("ship", {})
check(HP.host_mix_races == "bugs_cyborgs", "guest reads host_mix_races even when follow=false")

local gl_guest = setmetatable({
	enemy = "illuminates",
	enemy_package_name = "resource_packages/race_illuminates",
	mission_type_name = "mission",
	difficulty = 12,
}, { __index = _G.GeneratedLevel })
gl_guest:load_resources(false)
check(pkg_state.loaded["resource_packages/race_bugs"] == 1, "guest preloads race_bugs")
check(pkg_state.loaded["resource_packages/race_cyborgs"] == 1, "guest preloads race_cyborgs")
gl_guest:release_enemy_package()
check(pkg_state.loaded["resource_packages/race_bugs"] == nil and pkg_state.loaded["resource_packages/race_cyborgs"] == nil, "guest release_enemy_package unloads mix pkgs")

-- 4. Test Replay: replay_param AND footer dict fallback
_G.HellBoxNetPlayState = { active = true, player = { nrec = { dict = {} } } }
mock_replay_params.mix_race_on = true
mock_replay_params.mix_races = "illuminates"
local gl_rep1 = setmetatable({
	enemy = "bugs",
	enemy_package_name = "resource_packages/race_bugs",
	mission_type_name = "mission",
	difficulty = 12,
}, { __index = _G.GeneratedLevel })
gl_rep1:load_resources(false)
check(pkg_state.loaded["resource_packages/race_illuminates"] == 1, "replay loads extra race from replay_param")
check(pkg_state.loaded["resource_packages/race_cyborgs"] == nil, "replay does not load unselected race")
gl_rep1:unload_resources()

-- Replay footer dict fallback (no replay_param, dict contains foreign cyborg unit + bug_boss)
mock_replay_params.mix_race_on = false
_G.HellBoxNetPlayState.player.nrec.dict = {
	"characters/bug_boss/bug_boss",
	"characters/cyborg_hulk/cyborg_hulk",
	"characters/illuminate_illusionist/illuminate_illusionist",
}
local gl_rep2 = setmetatable({
	enemy = "bugs",
	enemy_package_name = "resource_packages/race_bugs",
	mission_type_name = "mission",
	difficulty = 12,
}, { __index = _G.GeneratedLevel })
gl_rep2:load_resources(false)
check(pkg_state.loaded["resource_packages/race_cyborgs"] == 1, "replay dict fallback loads race_cyborgs")
check(pkg_state.loaded["resource_packages/race_illuminates"] == 1, "replay dict fallback loads race_illuminates")
gl_rep2:unload_resources()
_G.HellBoxNetPlayState = nil

-- 5. Test Gameplay Spawning Hooks (PatrolManager, EncounterManager, ObjectiveGenocideComponent)
mock_in_lobby = false
_G.HellBox8P.on = false
mock_params.mix_race_on = true
mock_params.mix_races = "all"
mock_params.mix_patrol_on = true
mock_params.mix_alarm_on = true
mock_params.mix_genocide_on = true
mock_params.mix_ratio = "equal"
mock_params.mix_wave_style = "per_wave"

-- Reload gl_solo so packages are online
gl_solo:load_resources(false)

local cur_state = {
	is_server = true,
	is_training = false,
	generated_level = gl_solo,
}

-- Mock HellBoxBus + HellBoxControls base
_G.HellBoxBus = {
	add = function() end,
	on_tick = function() end,
	on_reset = function() end,
	hud_add = function() end,
	cancel = function() end,
}
_G.HellBoxControls = {
	p = function(k, d)
		if mock_params[k] ~= nil then return mock_params[k] end
		return d
	end,
	on = function(k, d)
		if mock_params[k] ~= nil then return mock_params[k] == true end
		return d == true
	end,
	num = function(k, d) return tonumber(mock_params[k]) or d end,
	is_finite = function(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end,
	clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
	now_sec = function() return 100.0 end,
	log = function() end,
	log_limited = function() end,
	current_game_state = function() return cur_state end,
	mission_type = function(st) return st.generated_level.mission_type_name end,
	is_regular_mission = function(st) return type(st) == "table" and st.generated_level.mission_type_name == "mission" end,
	current_race = function(st) return st.generated_level.enemy end,
	enemy_zh_name = function(p) return tostring(p) end,
	_hooks_due = function() return true end,
	_idle_skip = function() return false end,
	_reg_ordered = function(map, order, id, fn)
		if map[id] == nil then order[#order + 1] = id end
		map[id] = fn
		return true
	end,
}

-- Mock Vanilla Settings & Managers
_G.EnemyGroupSettings = {
	bug_patrol_1 = { units = { { unit_path = "characters/bug_scout/bug_scout", amount = 3 } } },
	cyborg_patrol_1 = { units = { { unit_path = "characters/cyborg_scout/cyborg_scout", amount = 3 } } },
	illuminate_patrol_1 = { units = { { unit_path = "characters/illuminate_scout/illuminate_scout", amount = 2 } } },
	bug_wave_g1 = { units = { { unit_path = "characters/bug_warrior/bug_warrior", amount = 4 } } },
	bug_wave_g2 = { units = { { unit_path = "characters/bug_tank/bug_tank", amount = 1 } } },
	cyborg_wave_g1 = { units = { { unit_path = "characters/cyborg_butcher/cyborg_butcher", amount = 4 } } },
	illuminate_wave_g1 = { units = { { unit_path = "characters/illuminate_strider/illuminate_strider", amount = 3 } } },
}
_G.PatrolSettings = {
	bugs = { { group_info = "bug_patrol_1", difficulty_range = { min = 1, max = 15 } } },
	cyborgs = { { group_info = "cyborg_patrol_1", difficulty_range = { min = 1, max = 15 } } },
	illuminates = { { group_info = "illuminate_patrol_1", difficulty_range = { min = 1, max = 15 } } },
}
local bug_w = { cost = 10, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "bug_wave_g1" }, { group = "bug_wave_g2" } } } } }
local cyb_w = { cost = 10, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "cyborg_wave_g1" } } } } }
local ill_w = { cost = 10, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "illuminate_wave_g1" } } } } }
_G.EncounterSettings = {
	bugs = { bug_w },
	cyborgs = { cyb_w },
	illuminates = { ill_w },
}
_G.GenocideGroupSettings = {
	gen_bug = { units = { { unit_path = "characters/bug_warrior/bug_warrior", amount = 4 } } },
	gen_cyb = { units = { { unit_path = "characters/cyborg_hulk/cyborg_hulk", amount = 2 } } },
	gen_ill = { units = { { unit_path = "characters/illuminate_illusionist/illuminate_illusionist", amount = 1 } } },
}

local picked_patrols = {}
_G.PatrolManager = {
	init_host = function(self, diff, race)
		self.mission_difficulty = diff
		self.mission_enemy = race
		self.applicable_patrol_groups = { _G.PatrolSettings[race][1] }
	end,
	add_patrol = function(self, pos, dir, a3, forced)
		if forced then
			picked_patrols[#picked_patrols + 1] = forced
			return forced
		end
		local ent = self.applicable_patrol_groups[1]
		picked_patrols[#picked_patrols + 1] = ent.group_info
		return ent.group_info
	end,
	spawn_patrol = function(self, patrol)
		return patrol.patrol_settings.group_info
	end,
	despawn_patrol = function(self, patrol)
		patrol.spawned = false
		return true
	end,
}

_G.EncounterManager = {
	init_host = function(self, diff, race)
		self.mission_difficulty = diff
		self.mission_enemy = race
		self.waves_easy = { bug_w }
		self.waves_medium = { bug_w }
		self.waves_hard = { bug_w }
		self.wave_sizes = { [bug_w] = 5 }
	end,
	build_encounter = function(self, rem)
		return { bug_w, bug_w, bug_w }
	end,
	start_encounter = function(self) end,
	add_events = function(self) end,
}

_G.ObjectiveGenocideComponent = {
	set_protected = function(self, st, k, v)
		st[k] = v
	end,
	setup_master = function(self, unit, inst)
		local st = inst.state
		local oi = inst.settings and inst.settings.objective_info
		local enemy = cur_state.generated_level.enemy
		local diff = cur_state.generated_level.difficulty or 12
		if st and oi and oi.enemies_to_kill and oi.enemies_to_kill[enemy] then
			self:set_protected(st, "enemies_to_kill", oi.enemies_to_kill[enemy][diff])
		end
	end,
	setup_slave = function(self, unit, inst)
		local st = inst.state
		local oi = inst.settings and inst.settings.objective_info
		local enemy = cur_state.generated_level.enemy
		local diff = cur_state.generated_level.difficulty or 12
		if st and oi and oi.enemies_to_kill and oi.enemies_to_kill[enemy] then
			self:set_protected(st, "enemies_to_kill", oi.enemies_to_kill[enemy][diff])
		end
	end,
	entity_manager = {
		all_slaves_iterator = function(_, comp)
			if comp ~= "character" then
				return function() return nil end
			end
			local i = 0
			return function()
				i = i + 1
				if i <= 2 then return i end
				return nil
			end
		end,
	},
	update_masters = function(self, entities, dt)
		for _, inst in pairs(entities) do
			local st = inst.state
			local oi = inst.settings and inst.settings.objective_info
			if st and oi and st.trigger_next_wave then
				st.trigger_next_wave = false
				st.current_wave = (st.current_wave or 0) + 1
				local race = cur_state.generated_level.enemy
				local diff = cur_state.generated_level.difficulty or 12
				local pts = oi.calculate_wave_points(diff, st.current_wave, 2)
				local glist = oi.groups[race] or {}
				local q = {}
				local tries = 100
				while pts > 0 and tries > 0 do
					tries = tries - 1
					local e = glist[1]
					if e then
						pts = pts - (e.cost or 10)
						q[#q + 1] = e
					else
						break
					end
				end
				st.queued_wave_groups = q
			end
		end
	end,
}

local ok_cs, err_cs = pcall(dofile, SRC .. "hellbox_controls_spawn.lua")
check(ok_cs, "load hellbox_controls_spawn.lua: " .. tostring(err_cs))
local C = _G.HellBoxControls
C.install_spawn_hooks()

-- Deterministic PRNG for testing (each pick calls rand once for race and once for item when non-home)
local rand_i = 0
local rand_seq = { 0.05, 0.0, 0.45, 0.0, 0.85, 0.0 }
C._spawn_rand = function()
	rand_i = (rand_i % #rand_seq) + 1
	return rand_seq[rand_i]
end

-- Test PatrolManager mixing (equal)
local pm_inst = setmetatable({}, { __index = _G.PatrolManager })
pm_inst:init_host(12, "bugs")
local orig_apg = pm_inst.applicable_patrol_groups
picked_patrols = {}
pm_inst:add_patrol(nil, nil, nil, nil)
pm_inst:add_patrol(nil, nil, nil, nil)
pm_inst:add_patrol(nil, nil, nil, nil)
check(picked_patrols[1] == "bug_patrol_1" and picked_patrols[2] == "cyborg_patrol_1" and picked_patrols[3] == "illuminate_patrol_1",
	"patrol equal picks bugs/cyborgs/illuminates: " .. table.concat(picked_patrols, ","))
check(pm_inst.applicable_patrol_groups == orig_apg, "applicable_patrol_groups restored cleanly")

-- Test PatrolManager forced_group_info passthrough
local forced_res = pm_inst:add_patrol(nil, nil, nil, "scripted_bug_patrol")
check(forced_res == "scripted_bug_patrol", "forced_group_info bypasses mixing")

-- Test PatrolManager foreign_only
mock_params.mix_ratio = "foreign_only"
rand_i = 0
picked_patrols = {}
for _ = 1, 6 do pm_inst:add_patrol(nil, nil, nil, nil) end
local has_bug_fo = false
for i = 1, #picked_patrols do if picked_patrols[i] == "bug_patrol_1" then has_bug_fo = true end end
check(not has_bug_fo, "foreign_only never picks home bug patrol")

-- Test EncounterManager per_wave mixing (home wave calls rand once; foreign wave calls rand twice)
mock_params.mix_ratio = "equal"
mock_params.mix_wave_style = "per_wave"
rand_seq = { 0.05, 0.45, 0.0, 0.85, 0.0 }
rand_i = 0
local em_inst = setmetatable({}, { __index = _G.EncounterManager })
em_inst:init_host(12, "bugs")
local ws = em_inst:build_encounter(0)
check(#ws == 3 and ws[1] == bug_w and ws[2] == cyb_w and ws[3] == ill_w, "per_wave picks bugs, cyborgs, illuminates waves")
check(em_inst.wave_sizes[cyb_w] == 4 and em_inst.wave_sizes[ill_w] == 3, "per_wave registers wave_sizes for foreign waves")

-- Test EncounterManager in_wave mixing
mock_params.mix_wave_style = "in_wave"
rand_seq = { 0.05, 0.45, 0.0, 0.85, 0.0 }
rand_i = 0
local ws2 = em_inst:build_encounter(0)
local g1 = ws2[1].events[1].groups[1].group
local g2 = ws2[1].events[1].groups[2].group
check(g1 == "bug_wave_g1" and g2 == "cyborg_wave_g1", "in_wave mixes multiple races inside single wave: " .. tostring(g1) .. "+" .. tostring(g2))
check(em_inst.wave_sizes[ws2[1]] == 8, "in_wave registers composite wave_size (4+4=8): " .. tostring(em_inst.wave_sizes[ws2[1]]))

-- Test ObjectiveGenocideComponent parallel per-race wave generation (3x vanilla wave logic + interleave + wave_start/limit + cap)
local gen_bug_w1 = { name = "bug_early", cost = 10, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "gen_bug" } } } } }
local gen_cyb_w1 = { name = "cyb_early", cost = 10, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "gen_cyb" } } } } }
local gen_cyb_w4 = { name = "cyb_late", cost = 10, wave_start = 4, wave_amount_limit = 1, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "gen_cyb" } } } } }
local gen_ill_w1 = { name = "ill_early", cost = 10, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "gen_ill" } } } } }
local gen_ill_w1_lim = { name = "ill_lim", cost = 10, wave_amount_limit = 1, difficulty_range = { min = 1, max = 15 }, events = { { groups = { { group = "gen_ill" } } } } }
local gen_bug_list = { gen_bug_w1 }
local gen_cyb_list = { gen_cyb_w4, gen_cyb_w1 }
local gen_ill_list = { gen_ill_w1_lim, gen_ill_w1 }
local gen_groups_map = { bugs = gen_bug_list, cyborgs = gen_cyb_list, illuminates = gen_ill_list }
gl_solo.mission_type_name = "genocide"
gl_solo.difficulty = 12
mock_params.mix_ratio = "equal"
mock_params.mix_genocide_on = true
rand_seq = { 0.0, 0.9 } -- alternates index 1 and 2 to test wave_start & wave_amount_limit
rand_i = 0
local gen_st = { initial_wait_time = 0, current_wave = 0, queued_wave_groups = {}, trigger_next_wave = true }
local gen_entities = { {
	state = gen_st,
	settings = {
		objective_info = {
			groups = gen_groups_map,
			calculate_wave_points = function(diff, wave, nplayers)
				return diff * 2 + wave * 4 * (nplayers / 2)
			end,
		},
	},
} }
-- Wave 1: N12 2p -> 24 + 4 = 28 pts/race -> 3 pkgs (cost 10 each) per race = 9 pkgs total (3x!)
_G.ObjectiveGenocideComponent:update_masters(gen_entities, 0.016)
check(gen_groups_map.bugs == gen_bug_list, "genocide parallel wave never mutates original objective_info.groups[home]")
local q1 = gen_st.queued_wave_groups
local cnt_b, cnt_c, cnt_c_late, cnt_i, cnt_i_lim = 0, 0, 0, 0, 0
for i = 1, #q1 do
	local nm = q1[i].name
	if nm == "bug_early" then cnt_b = cnt_b + 1
	elseif nm == "cyb_early" then cnt_c = cnt_c + 1
	elseif nm == "cyb_late" then cnt_c_late = cnt_c_late + 1
	elseif nm == "ill_early" then cnt_i = cnt_i + 1
	elseif nm == "ill_lim" then cnt_i_lim = cnt_i_lim + 1 end
end
check(#q1 == 9 and cnt_b == 3 and cnt_c == 3 and (cnt_i + cnt_i_lim) == 3,
	string.format("genocide wave #1 spawns 3x (3 bugs + 3 cyborgs + 3 illuminates = 9): total=%d b=%d c=%d i=%d", #q1, cnt_b, cnt_c, cnt_i + cnt_i_lim))
check(cnt_c_late == 0, "genocide wave #1 respects foreign wave_start=4: late=" .. tostring(cnt_c_late))
check(cnt_i_lim == 1, "genocide wave #1 respects foreign wave_amount_limit=1: lim=" .. tostring(cnt_i_lim))
-- Tail 3 items (popped first by vanilla LIFO) must cover all 3 races immediately
local tail_races = {}
for i = #q1, #q1 - 2, -1 do
	local nm = q1[i].name
	if nm:find("^bug") then tail_races.bugs = true
	elseif nm:find("^cyb") then tail_races.cyborgs = true
	elseif nm:find("^ill") then tail_races.illuminates = true end
end
check(tail_races.bugs and tail_races.cyborgs and tail_races.illuminates,
	"genocide queue tail interleaves all 3 factions so LIFO pop spawns 3 races immediately")

-- Wave 4: cyb_late (wave_start=4, limit=1) unlocks and appears at most once; wave_points = 24 + 16 = 40 -> 4 pkgs/race = 12 total
gen_st.current_wave = 3
gen_st.queued_wave_groups = {}
gen_st.trigger_next_wave = true
rand_i = 0
_G.ObjectiveGenocideComponent:update_masters(gen_entities, 0.016)
local q4 = gen_st.queued_wave_groups
local w4_c_late = 0
for i = 1, #q4 do
	if q4[i].name == "cyb_late" then w4_c_late = w4_c_late + 1 end
end
check(#q4 == 12 and w4_c_late == 1,
	string.format("genocide wave #4 spawns 12 pkgs (4/race) and unlocks cyb_late once: total=%d late=%d", #q4, w4_c_late))

-- Genocide auto-lifts spawn layer cap: 3 races -> 48, 2 races (foreign_only) -> 32, and foreign_only omits home bugs
local lg3 = C.build_spawn_layer(cur_state)
check(lg3.cap == 48, "3-race genocide auto-lifts spawn cap to 48 (3x16): got " .. tostring(lg3.cap))
mock_params.mix_ratio = "foreign_only"
local lg2 = C.build_spawn_layer(cur_state)
check(lg2.cap == 32, "2-race genocide (foreign_only) auto-lifts spawn cap to 32 (2x16): got " .. tostring(lg2.cap))
gen_st.current_wave = 0
gen_st.queued_wave_groups = {}
gen_st.trigger_next_wave = true
rand_i = 0
_G.ObjectiveGenocideComponent:update_masters(gen_entities, 0.016)
local q_fo = gen_st.queued_wave_groups
local fo_bugs = 0
for i = 1, #q_fo do
	if q_fo[i].name:find("^bug") then fo_bugs = fo_bugs + 1 end
end
check(#q_fo == 6 and fo_bugs == 0,
	string.format("foreign_only genocide spawns 2x foreign waves (6 pkgs) with 0 home bugs: total=%d bugs=%d", #q_fo, fo_bugs))
mock_params.mix_ratio = "equal"

-- Test genocide enemies_to_kill scaling: host 3x (400->1200) idempotent across setup_master+setup_slave, foreign_only 2x (400->800), guest without follow (400->1200)
local etk_settings = {
	objective_info = {
		enemies_to_kill = { bugs = { [12] = 400 }, cyborgs = { [12] = 400 }, illuminates = { [12] = 400 } },
	},
}
local host_gen_inst = { state = {}, settings = etk_settings }
_G.ObjectiveGenocideComponent:setup_master("u1", host_gen_inst)
check(host_gen_inst.state.enemies_to_kill == 1200, "3-race genocide setup_master scales enemies_to_kill 400 -> 1200: got " .. tostring(host_gen_inst.state.enemies_to_kill))
_G.ObjectiveGenocideComponent:setup_slave("u1", host_gen_inst)
check(host_gen_inst.state.enemies_to_kill == 1200, "3-race genocide setup_slave on same state is idempotent (stays 1200): got " .. tostring(host_gen_inst.state.enemies_to_kill))

mock_params.mix_ratio = "foreign_only"
local fo_gen_inst = { state = {}, settings = etk_settings }
_G.ObjectiveGenocideComponent:setup_master("u2", fo_gen_inst)
check(fo_gen_inst.state.enemies_to_kill == 800, "foreign_only (2 foreign races) scales enemies_to_kill 400 -> 800: got " .. tostring(fo_gen_inst.state.enemies_to_kill))

-- Guest (is_server=false) with local mix_race_on=false still scales slave enemies_to_kill via online_mix_races
mock_params.mix_ratio = "equal"
mock_params.mix_race_on = false
cur_state.is_server = false
local guest_gen_inst = { state = {}, settings = etk_settings }
_G.ObjectiveGenocideComponent:setup_slave("u3", guest_gen_inst)
check(guest_gen_inst.state.enemies_to_kill == 1200, "guest (follow=false) setup_slave scales enemies_to_kill 400 -> 1200 to match host: got " .. tostring(guest_gen_inst.state.enemies_to_kill))
cur_state.is_server = true
mock_params.mix_race_on = true

C.reset_spawn(true)
check(gen_groups_map.bugs == gen_bug_list, "reset_spawn leaves original genocide objective_info.groups[home] untouched")

-- Test HellBox 选图 Autohost (is_training = true with real bugs/cyborgs/illuminates mission) works, while real tutorial is blocked
gl_solo.mission_type_name = "mission"
cur_state.is_training = true
mock_params.mix_ratio = "foreign_only"
rand_seq = { 0.05, 0.0, 0.85, 0.0 }
rand_i = 0
picked_patrols = {}
pm_inst:add_patrol(nil, nil, nil, nil)
pm_inst:add_patrol(nil, nil, nil, nil)
check(picked_patrols[1] == "cyborg_patrol_1" and picked_patrols[2] == "illuminate_patrol_1",
	"Autohost (is_training=true, mission) still mixes foreign patrols: " .. table.concat(picked_patrols, ","))
local tut_state = { is_server = true, is_training = true, generated_level = { enemy = "tutorial_droids", mission_type_name = "tutorial" } }
check(C._mix_context(tut_state) == nil, "real tutorial (tutorial_droids) never activates mix_race")
cur_state.is_training = false

-- Test spawn_patrol rerolls pre-existing initial home patrols immediately & despawn_patrol resets roll flag
mock_params.mix_ratio = "foreign_only"
rand_seq = { 0.05, 0.0, 0.85, 0.0 }
rand_i = 0
_G.PatrolSettings.cyborgs[1].patrol_objectives = true
_G.PatrolSettings.illuminates[1].patrol_objectives = false
local init_p = { patrol_settings = _G.PatrolSettings.bugs[1], spawned = false, amount = 99 }
local sp_g1 = pm_inst:spawn_patrol(init_p)
check(sp_g1 == "cyborg_patrol_1" and init_p._hb_mix_rolled == true, "spawn_patrol immediately rerolls pre-existing bug initial patrol -> cyborg: " .. tostring(sp_g1))
check(init_p.change_target_timer == 0, "spawn_patrol initializes change_target_timer=0 when new patrol_settings.patrol_objectives=true")
check(init_p.amount == 3, "spawn_patrol syncs patrol.amount from EnemyGroupSettings: got " .. tostring(init_p.amount))
pm_inst:despawn_patrol(init_p)
check(init_p._hb_mix_rolled == nil, "despawn_patrol clears _hb_mix_rolled for fresh roll next spawn")
-- Simulate update_host having set change_target_timer > 0 and target_objective_position before switching to false and back to true
init_p.change_target_timer = 13.5
init_p.target_objective_position = { 1, 2, 3 }
local sp_g2 = pm_inst:spawn_patrol(init_p)
check(sp_g2 == "illuminate_patrol_1", "spawn_patrol rolls illuminate after despawn: " .. tostring(sp_g2))
check(init_p.objective_waypoints == nil and init_p.target_objective_position == nil and init_p.change_target_timer == nil,
	"spawn_patrol clears objective fields AND change_target_timer when switching to patrol_objectives=false")
pm_inst:despawn_patrol(init_p)
init_p.change_target_timer = 12.0
init_p.target_objective_position = nil
rand_i = 0
local sp_g3 = pm_inst:spawn_patrol(init_p)
check(sp_g3 == "cyborg_patrol_1" and init_p.change_target_timer == 0 and init_p.target_objective_position == nil,
	"spawn_patrol resets stale change_target_timer=12 -> 0 when switching back to patrol_objectives=true")

-- Cleanup
gl_solo:unload_resources()

-- ============================================================
-- Multi-Race Patrol Cap Auto-Optimization Tests
-- ============================================================
mock_params.mix_race_on = true
mock_params.mix_races = "all"
mock_params.mix_ratio = "equal"
mock_params.mix_patrol_on = true
gl_solo:load_resources(false)
pm_inst.max_num_patrol_units = 9
pm_inst._hb_mix_orig_patrol_cap = nil
pm_inst._hb_mix_patrol_cap = nil
pm_inst:init_host(12, "bugs")
check(pm_inst.max_num_patrol_units == 15, "3-race mix auto-lifts patrol unit cap 9 -> 15: got " .. tostring(pm_inst.max_num_patrol_units))
local l3 = C.build_spawn_layer(cur_state)
local p3 = C.spawn_pacing_extra(cur_state)
check(l3.cap == 28, "3-race mix lifts global spawn layer cap to 28: got " .. tostring(l3.cap))
check(math.abs(p3.patrol_max - 1.35) < 1e-4, "3-race mix lifts patrol_max pacing to 1.35: got " .. tostring(p3.patrol_max))

-- Autohost (is_training=true with bugs mission) ALSO gets automatic cap & pacing boost
cur_state.is_training = true
local l3_ah = C.build_spawn_layer(cur_state)
local p3_ah = C.spawn_pacing_extra(cur_state)
check(l3_ah.cap == 28 and math.abs(p3_ah.patrol_max - 1.35) < 1e-4, "Autohost (is_training=true) still gets 3-race cap=28 & patrol_max=1.35")
local l_tut = C.build_spawn_layer(tut_state)
check(l_tut.cap == 0, "Real tutorial stays cap=0")
cur_state.is_training = false

-- 2-race active (foreign_only on bugs -> cyborgs+illuminates) lifts 9 -> 13, cap -> 24, pacing -> 1.2
mock_params.mix_ratio = "foreign_only"
pm_inst.max_num_patrol_units = 9
pm_inst._hb_mix_orig_patrol_cap = nil
pm_inst._hb_mix_patrol_cap = nil
pm_inst:init_host(12, "bugs")
local l2 = C.build_spawn_layer(cur_state)
local p2 = C.spawn_pacing_extra(cur_state)
check(pm_inst.max_num_patrol_units == 13, "2-race mix auto-lifts patrol unit cap 9 -> 13: got " .. tostring(pm_inst.max_num_patrol_units))
check(l2.cap == 24 and math.abs(p2.patrol_max - 1.2) < 1e-4, "2-race mix lifts global cap=24 & patrol_max=1.2")

-- Turning mix off cleanly restores patrol cap back to 9 and layer cap to 0
mock_params.mix_race_on = false
C._mix_sync_patrol_cap(pm_inst, nil)
check(pm_inst.max_num_patrol_units == 9 and pm_inst._hb_mix_patrol_cap == nil, "mix off restores patrol cap to 9: got " .. tostring(pm_inst.max_num_patrol_units))
check(C.build_spawn_layer(cur_state).cap == 0, "mix off restores global layer cap to 0")
gl_solo:unload_resources()

-- ============================================================
-- Multi-Boss Preload, Co-op, Replay & Shuffle-Bag Rotation Tests
-- ============================================================
local function reset_boss_env()
	mock_params.mix_race_on = false
	mock_params.mix_races = "all"
	mock_params.mix_boss_mode = "all_mix"
	mock_params.boss_on = false
	mock_params.boss_race = "match"
	mock_params.boss_min_diff = 12
	mock_replay_params.mix_race_on = nil
	mock_replay_params.mix_races = nil
	mock_replay_params.mix_boss_mode = nil
	mock_replay_params.boss_on = nil
	mock_replay_params.boss_race = nil
	mock_in_lobby = false
	mock_is_host = false
	_G.HellBox8P.on = false
	_G.HellBoxNetPlayState = nil
	mock_lobby_data = {}
	_G.CustomModifiersMod.boss_params = function()
		if not mock_params.boss_on then return nil end
		return {
			on = true,
			race = mock_params.boss_race or "match",
			min_diff = mock_params.boss_min_diff or 12,
			max = 3,
			hp = 0.3,
			kills = 200,
			trigger = "kills",
			rush = false,
		}
	end
end

-- 1) Explicit boss_race = "all_mix" loads all 3 Boss pkgs even when mix_race_on is false
reset_boss_env()
mock_params.boss_on = true
mock_params.boss_race = "all_mix"
local gl_b1 = setmetatable({ enemy = "bugs", enemy_package_name = "resource_packages/race_bugs", mission_type_name = "mission", difficulty = 12 }, { __index = _G.GeneratedLevel })
gl_b1:load_resources(false)
check(type(gl_b1._hb_boss_pkgs) == "table" and #gl_b1._hb_boss_pkgs == 3, "boss_race=all_mix loads all 3 Boss pkgs: n=" .. tostring(gl_b1._hb_boss_pkgs and #gl_b1._hb_boss_pkgs))
check(pkg_state.online["resource_packages/race_bugs_boss"] and pkg_state.online["resource_packages/race_cyborgs_boss"] and pkg_state.online["resource_packages/race_illuminates_boss"],
	"all 3 Boss pkgs online")
check(gl_b1:get_package_size_in_bytes() == 10000 + 500 + 600 + 700, "get_package_size_in_bytes sums all 3 Boss pkgs: " .. tostring(gl_b1:get_package_size_in_bytes()))
check(gl_b1:has_loaded_resources() == true, "has_loaded_resources true when all 3 Boss pkgs online")
pkg_state.online["resource_packages/race_illuminates_boss"] = false
check(gl_b1:has_loaded_resources() == false, "has_loaded_resources false if 3rd Boss pkg not yet online")
pkg_state.online["resource_packages/race_illuminates_boss"] = true

-- Test shuffle-bag Boss rotation (3 picks cover all 3 races; 4th pick never repeats 3rd)
local bs_test = {
	enemy = gl_b1._hb_boss_race,
	pkg = gl_b1._hb_boss_pkg,
	boss_entries = gl_b1._hb_boss_pkgs,
	boss_bag = {},
	last_boss_race = nil,
}
math.randomseed(42)
local seen_b = {}
local r1, p1 = HP.pick_next_boss(bs_test)
local r2, p2 = HP.pick_next_boss(bs_test)
local r3, p3 = HP.pick_next_boss(bs_test)
local r4, p4 = HP.pick_next_boss(bs_test)
seen_b[r1] = true; seen_b[r2] = true; seen_b[r3] = true
check(seen_b.bugs and seen_b.cyborgs and seen_b.illuminates, "shuffle-bag 3 consecutive Boss picks cover all 3 factions: " .. tostring(r1) .. "," .. tostring(r2) .. "," .. tostring(r3))
check(r4 ~= r3 and p4 ~= nil, "shuffle-bag 4th Boss pick avoids repeating 3rd: r3=" .. tostring(r3) .. " r4=" .. tostring(r4))
gl_b1:unload_resources()
check(not pkg_state.online["resource_packages/race_bugs_boss"] and not pkg_state.online["resource_packages/race_cyborgs_boss"] and not pkg_state.online["resource_packages/race_illuminates_boss"],
	"unload_resources unloads all 3 Boss pkgs cleanly")

-- 2) mix_race_on=true + boss_on=true + boss_race="match" (default) -> 2 Boss pkgs for bugs_cyborgs
reset_boss_env()
mock_params.mix_race_on = true
mock_params.mix_races = "bugs_cyborgs"
mock_params.boss_on = true
mock_params.boss_race = "match"
local gl_b2 = setmetatable({ enemy = "bugs", enemy_package_name = "resource_packages/race_bugs", mission_type_name = "mission", difficulty = 12 }, { __index = _G.GeneratedLevel })
gl_b2:load_resources(false)
check(type(gl_b2._hb_boss_pkgs) == "table" and #gl_b2._hb_boss_pkgs == 2, "mix bugs_cyborgs + boss_race=match loads 2 Boss pkgs: n=" .. tostring(gl_b2._hb_boss_pkgs and #gl_b2._hb_boss_pkgs))
check(pkg_state.online["resource_packages/race_bugs_boss"] and pkg_state.online["resource_packages/race_cyborgs_boss"] and not pkg_state.online["resource_packages/race_illuminates_boss"],
	"only bugs + cyborgs Boss pkgs loaded for bugs_cyborgs mix")
gl_b2:unload_resources()

-- 3) boss_race="planet_only" restricts Boss back to current planet (bugs only) even when mix_race_on=true
reset_boss_env()
mock_params.mix_race_on = true
mock_params.mix_races = "all"
mock_params.boss_on = true
mock_params.boss_race = "planet_only"
local gl_b3 = setmetatable({ enemy = "bugs", enemy_package_name = "resource_packages/race_bugs", mission_type_name = "mission", difficulty = 12 }, { __index = _G.GeneratedLevel })
gl_b3:load_resources(false)
check(type(gl_b3._hb_boss_pkgs) == "table" and #gl_b3._hb_boss_pkgs == 1 and gl_b3._hb_boss_race == "bugs",
	"boss_race=planet_only loads only current planet Boss (bugs)")
gl_b3:unload_resources()

-- 4) End-to-end multi host -> guest (follow=false) lobby broadcast & preload of all 3 Boss pkgs
reset_boss_env()
mock_in_lobby = true
mock_is_host = true
_G.HellBox8P.on = true
mock_params.mix_race_on = true
mock_params.mix_races = "all"
mock_params.mix_boss_mode = "all_mix"
mock_params.boss_on = true
mock_params.boss_race = "match"
HP.refresh_role("ship", {})
local pub_boss = mock_lobby_data["hellbox_play"]
check(type(pub_boss) == "string" and pub_boss:find("b=12:mix", 1, true) ~= nil and pub_boss:find("mr=all", 1, true) ~= nil,
	"multi host publishes boss+mix lobby string: " .. tostring(pub_boss))

mock_is_host = false
HP.cfg.follow = false
mock_params.mix_race_on = false
mock_params.boss_on = false
HP.refresh_role("ship", {})
check(HP.host_boss_on == true and HP.host_boss_race == "mix" and HP.host_mix_races == "all",
	"guest (follow=false) reads host_boss_on/host_boss_race=mix/host_mix_races=all")
local gl_bg = setmetatable({ enemy = "bugs", enemy_package_name = "resource_packages/race_bugs", mission_type_name = "mission", difficulty = 12 }, { __index = _G.GeneratedLevel })
gl_bg:load_resources(false)
check(type(gl_bg._hb_boss_pkgs) == "table" and #gl_bg._hb_boss_pkgs == 3, "guest (follow=false) preloads all 3 Boss pkgs from host broadcast")
gl_bg:unload_resources()

-- 5) Replay with footer dict containing cyborg_boss + illuminate_boss preloads both even without cmod params
reset_boss_env()
_G.HellBoxNetPlayState = {
	active = true,
	player = {
		nrec = {
			dict = { "characters/cyborg_boss/cyborg_boss", "characters/illuminate_boss/illuminate_boss" },
		},
	},
}
local gl_br = setmetatable({ enemy = "bugs", enemy_package_name = "resource_packages/race_bugs", mission_type_name = "mission", difficulty = 12 }, { __index = _G.GeneratedLevel })
gl_br:load_resources(false)
check(type(gl_br._hb_boss_pkgs) == "table" and #gl_br._hb_boss_pkgs >= 2, "replay footer dict preloads multi-Boss pkgs without cmod: n=" .. tostring(gl_br._hb_boss_pkgs and #gl_br._hb_boss_pkgs))
check(pkg_state.online["resource_packages/race_cyborgs_boss"] and pkg_state.online["resource_packages/race_illuminates_boss"],
	"replay footer dict loaded cyborgs_boss + illuminates_boss")
gl_br:unload_resources()
_G.HellBoxNetPlayState = nil

-- 6) Localized Boss names use BossSettings + LocalizationManager for all 3 races (respecting client language)
_G.BossSettings = {
	boss_prefix_names = {
		bugs = { "bp_bug_1" },
		cyborgs = { "bp_cyb_1" },
		illuminates = { "bp_ill_1" },
	},
	boss_suffix_names = {
		bugs = { "bs_bug_1" },
		cyborgs = { "bs_cyb_1" },
		illuminates = { "bs_ill_1" },
	},
}
local mock_loc = {
	bp_bug_1 = "古老的", bs_bug_1 = "霸王虫",
	bp_cyb_1 = "钢铁", bs_cyb_1 = "攻城机甲",
	bp_ill_1 = "全知的", bs_ill_1 = "巨眼",
}
_G.LocalizationManager = {
	string = function(_, k) return mock_loc[k] or k end,
	string_format = function(_, fmt, k1, v1, k2, v2)
		if fmt == "boss_name_format" then return tostring(v1) .. tostring(v2) end
		return fmt
	end,
}
check(HP.localized_boss_name("bugs", 12345, "cyborgs", "本地攻城机甲") == "古老的霸王虫",
	"localized_boss_name returns localized bugs Boss name on cyborg planet")
check(HP.localized_boss_name("cyborgs", 12345, "cyborgs", "本地攻城机甲") == "本地攻城机甲",
	"localized_boss_name keeps home BossUtility name when race matches home")
check(HP.localized_boss_name("illuminates", 12345, "cyborgs", "本地攻城机甲") == "全知的巨眼",
	"localized_boss_name returns localized illuminates Boss name")
_G.BossSettings = nil
_G.LocalizationManager = nil

print(string.format("mix_race_check: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
