-- 离线校验：HellBox 批次 4 B/C 部分（mod/src/strat_params.lua 控件层 + weapon_params.lua/better_gear.lua 剥洋葱协调 + hellbox_controls_strat.lua K12 E057～E064 & K13 E065～E075）
-- 用法：luajit.exe tools/hellbox_strat_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

local function approx(a, b, eps)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 1e-4)
end

local function combo_str(c)
	if type(c) ~= "table" then return "" end
	return table.concat(c, ",")
end

-- ============================================================================
-- 公共假环境（屏蔽真实 APPDATA；核心组件延后定义以测踩坑 #1 晚到补装）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 100.0
Application = {
	time_since_launch = function() return SIM_TIME end,
}
REAL_TIME_DT = 0.05

local LOGS = {}
function HellBoxLog(src, msg, lvl)
	LOGS[#LOGS + 1] = { src = src, msg = msg, lvl = lvl }
end

math.clamp = function(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end
math.lerp = function(a, b, t) return a + (b - a) * t end

Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
	up = function() return { x = 0, y = 0, z = 1 } end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })

Vector3Aux = {
	box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
	unbox = function(t) return { x = t.x or 0, y = t.y or 0, z = t.z or 0 } end,
}

Quaternion = setmetatable({
	identity = function() return { fx = 1, fy = 0, fz = 0 } end,
	forward = function(q) return { x = q.fx or 1, y = q.fy or 0, z = q.fz or 0 } end,
	look = function(v) return { fx = v.x or 1, fy = v.y or 0, fz = v.z or 0 } end,
	normalize = function(q) return q end,
}, { __call = function(_, fx, fy) return { fx = fx or 1, fy = fy or 0, fz = 0 } end })

QuaternionAux = {
	box = function(t, q) t = t or {}; t.fx, t.fy, t.fz = q.fx, q.fy, q.fz; return t end,
	unbox = function(t) return t or { fx = 1, fy = 0, fz = 0 } end,
}

Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end

Network = {
	peer_id = function() return "peer_local" end,
}

local PLAY_BLOCKED = false
HellBoxAlive = {
	_on = true,
	on = function() return HellBoxAlive._on end,
	off = function() return not HellBoxAlive._on end,
}
HellBoxRoomGate = {
	plain_guest = function() return false end,
	play_blocked = function() return PLAY_BLOCKED end,
}

local BG_ACTIVE = false
BetterLoadout = {
	is_active_game = function() return BG_ACTIVE end,
}

local CMD_LOG = {}
local DESTROYED_ACTORS = {}
local TELEPORT_LOG = {}
Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	get_data = function(u, k) return u and u._data and u._data[k] end,
	world_position = function(u) return { x = u.x or 0, y = u.y or 0, z = u.z or 0 } end,
	world_rotation = function(u) return u._rot or { fx = 1, fy = 0, fz = 0 } end,
	is_a = function(u, path) return type(u) == "table" and u._path == path end,
	actor = function(u, name) return u and u._actors and u._actors[name] or nil end,
	destroy_actor = function(u, name)
		DESTROYED_ACTORS[#DESTROYED_ACTORS + 1] = { u = u, name = name }
		if type(u) == "table" and type(u._actors) == "table" then
			u._actors[name] = nil
		end
	end,
	teleport_local_position = function(u, node, pos)
		TELEPORT_LOG[#TELEPORT_LOG + 1] = { u = u, x = pos.x, y = pos.y, z = pos.z }
		if type(u) == "table" and type(pos) == "table" then
			u.x, u.y, u.z = pos.x, pos.y, pos.z
		end
	end,
}

local function deep_copy(v)
	if type(v) ~= "table" then return v end
	local o = {}
	for k, val in pairs(v) do
		o[k] = deep_copy(val)
	end
	return o
end

local function rec_override(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" and type(dst[k]) == "table" and k ~= "combo" and k ~= "stratagem_subtypes" then
			rec_override(dst[k], v)
		else
			dst[k] = deep_copy(v)
		end
	end
end

-- 单位设置表（原版 + 升级等级表）
local UNIT_BASE = {}
local UNIT_MOD = {}
LuaSettingsManager = {
	get_settings_by_unit_path = function(self, path)
		return UNIT_BASE[path]
	end,
	get_settings_by_unit = function(self, u)
		return type(u) == "table" and (UNIT_BASE[u._path] or u._settings) or nil
	end,
	get_modified_settings = function(self, path_or_u, upg)
		local p = type(path_or_u) == "string" and path_or_u or (type(path_or_u) == "table" and path_or_u._path or nil)
		if not p then return nil end
		if upg and UNIT_MOD[p] and UNIT_MOD[p][upg] then
			return UNIT_MOD[p][upg]
		end
		return UNIT_BASE[p]
	end,
}

local function register_unit_settings(path, base_tbl, upg_tables)
	UNIT_BASE[path] = base_tbl
	UNIT_MOD[path] = upg_tables or {}
end

-- 注册测试用单位设置表（炮台、电塔、轨道激光、机枪、6 种背包）
register_unit_settings("gameobjects/gameobject_hellpod_minigun_turret", {
	health_info = { health = 1000 },
	ttl_info = { time_until_dead = 120 },
	seat_info = { { enter_time = 0.2, exit_time = 0.2 } },
	upgrade_info = { {}, {} },
}, {
	[1] = { health_info = { health = 1200 }, ttl_info = { time_until_dead = 150 }, seat_info = { { enter_time = 0.2, exit_time = 0.2 } } },
	[2] = { health_info = { health = 1500 }, ttl_info = { time_until_dead = 180 }, seat_info = { { enter_time = 0.2, exit_time = 0.2 } } },
})

register_unit_settings("gameobjects/gameobject_hellpod_tesla_01", {
	health_info = { health = 800 },
	tesla_info = { range = 8, num_bolts = 1, cooldown = 1.0, ignore_components = { "enemy_tesla" } },
	upgrade_info = { {}, {} },
}, {
	[1] = { health_info = { health = 800 }, tesla_info = { range = 8, num_bolts = 2, cooldown = 1.0, ignore_components = { "enemy_tesla" } } },
	[2] = { health_info = { health = 800 }, tesla_info = { range = 8, num_bolts = 3, cooldown = 1.0, ignore_components = { "enemy_tesla" } } },
})

register_unit_settings("gameobjects/orbital_strike", {
	explosive_info = { center_power = 350, blast_power = 90, ignore_armor = false },
	homing_info = {
		alive_time = 5,
		max_velocity = 3,
		check_for_targets_radius = 15,
		untargetable_units = { "characters/cyborg_ifv/cyborg_ifv", "characters/bug_tank/bug_tank_heavy" },
	},
	upgrade_info = { {}, {} },
}, {
	[1] = {
		explosive_info = { center_power = 350, blast_power = 90, ignore_armor = false },
		homing_info = {
			alive_time = 10,
			max_velocity = 4,
			check_for_targets_radius = 15,
			untargetable_units = { "characters/cyborg_ifv/cyborg_ifv", "characters/bug_tank/bug_tank_heavy" },
		},
	},
	[2] = {
		explosive_info = { center_power = 350, blast_power = 90, ignore_armor = false },
		homing_info = {
			alive_time = 10,
			max_velocity = 6,
			check_for_targets_radius = 15,
			untargetable_units = { "characters/cyborg_ifv/cyborg_ifv", "characters/bug_tank/bug_tank_heavy" },
		},
	},
})

-- K13 单位设置表（E071 空袭/扫射/近距支援、E072 轨道炮/雷霆/烟雾、E074 全部 7 种封锁区）
register_unit_settings("gameobjects/airstrike_01", {
	airstrike_info = { num_bombs = 4, bomb_area_length = 15, time_until_bombs = 0.75, time_between_bombs_min = 0.07, time_between_bombs_max = 0.07 },
	upgrade_info = { {}, {} },
}, {
	[1] = { airstrike_info = { num_bombs = 8, bomb_area_length = 15, time_until_bombs = 0.75, time_between_bombs_min = 0.07, time_between_bombs_max = 0.07 } },
	[2] = { airstrike_info = { num_bombs = 8, bomb_area_length = 15, time_until_bombs = 0.75, time_between_bombs_min = 0.07, time_between_bombs_max = 0.07 } },
})
register_unit_settings("gameobjects/dive_bomb_01", {
	airstrike_info = { num_bombs = 1, bomb_area_length = 1, time_until_bombs = 0.8, time_between_bombs_min = 0, time_between_bombs_max = 0 },
	upgrade_info = { {}, {} },
}, {
	[1] = { airstrike_info = { num_bombs = 1, bomb_area_length = 1, time_until_bombs = 0.8, time_between_bombs_min = 0, time_between_bombs_max = 0 } },
})
register_unit_settings("gameobjects/napalmstrike_01", {
	airstrike_info = { num_bombs = 4, bomb_area_length = 15, time_until_bombs = 0.5, time_between_bombs_min = 0.05, time_between_bombs_max = 0.06 },
	upgrade_info = { {}, {} },
}, {
	[2] = { airstrike_info = { num_bombs = 6, bomb_area_length = 20, time_until_bombs = 0.5, time_between_bombs_min = 0.05, time_between_bombs_max = 0.06 } },
})
register_unit_settings("gameobjects/strafingrun_01", {
	strafingrun_info = { duration = 1.8, length_start = -10, length_end = 10, flyby_delay = 1.8 },
	upgrade_info = { {}, {} },
}, {
	[2] = { strafingrun_info = { duration = 2.2, length_start = -13, length_end = 13, flyby_delay = 2.2 } },
})
register_unit_settings("gameobjects/strafingrun_02", {
	strafingrun_info = { duration = 1.8, length_start = -10, length_end = 10, flyby_delay = 2.0 },
	upgrade_info = { {}, {} },
}, {
	[2] = { strafingrun_info = { duration = 2.2, length_start = -13, length_end = 13, flyby_delay = 2.4 } },
})
register_unit_settings("gameobjects/close_air_support_01", {
	strafingrun_info = { duration = 2.4, length_start = -12, length_end = 12, flyby_delay = 2.4 },
	spawn_unit_info = {
		{ unit_path = "gameobjects/gameobject_airsupport_missile", timer = 0.8 },
		{ unit_path = "gameobjects/gameobject_airsupport_missile", timer = 1.8 },
	},
	upgrade_info = { {}, {} },
}, {
	[2] = {
		strafingrun_info = { duration = 2.4, length_start = -12, length_end = 12, flyby_delay = 2.4 },
		spawn_unit_info = {
			{ unit_path = "gameobjects/gameobject_airsupport_missile", timer = 0.8 },
			{ unit_path = "gameobjects/gameobject_airsupport_missile", timer = 1.2 },
			{ unit_path = "gameobjects/gameobject_airsupport_missile", timer = 1.6 },
			{ unit_path = "gameobjects/gameobject_airsupport_missile", timer = 1.8 },
		},
	},
})
register_unit_settings("gameobjects/artillery_01", {
	artillery_info = { duration = 5, salvo_interval = 2, salvo_rounds = 3, diameter = 8 },
	upgrade_info = { {}, {} },
}, {
	[1] = { artillery_info = { duration = 11, salvo_interval = 2, salvo_rounds = 3, diameter = 8 } },
	[2] = { artillery_info = { duration = 18, salvo_interval = 2, salvo_rounds = 3, diameter = 8 } },
})
register_unit_settings("gameobjects/missile_barrage_01", {
	artillery_info = { duration = 5, salvo_interval = 15, salvo_rounds = 6, diameter = 10 },
	upgrade_info = { {}, {} },
}, {
	[2] = { artillery_info = { duration = 5, salvo_interval = 15, salvo_rounds = 6, diameter = 10 } },
})
register_unit_settings("gameobjects/artillery_02", {
	artillery_info = { duration = 1, salvo_interval = 10, salvo_rounds = 1, diameter = 2 },
	upgrade_info = { {}, {} },
})
register_unit_settings("gameobjects/gameobject_static_field", {
	field_info = { time_until_end = 15, time_until_activation = 1 },
	upgrade_info = { {}, {} },
}, {
	[1] = { field_info = { time_until_end = 30, time_until_activation = 1 } },
})
register_unit_settings("gameobjects/gameobject_napalm_area", {
	field_info = { time_until_end = 14, time_until_activation = 0.1 },
	upgrade_info = { {}, {} },
}, {
	[1] = { field_info = { time_until_end = 20, time_until_activation = 0.1 } },
})
register_unit_settings("gameobjects/gameobject_flamethrower_napalm_area", {
	field_info = { time_until_end = 5, time_until_activation = 0.1 },
})
register_unit_settings("gameobjects/gameobject_flamepistol_napalm_area", {
	field_info = { time_until_end = 5, time_until_activation = 0.1 },
})
register_unit_settings("gameobjects/gameobject_smoke_area", {
	field_info = { time_until_end = 12, time_until_activation = 0.1 },
})
register_unit_settings("gameobjects/gameobject_toxic_area", {
	field_info = { time_until_end = 10, time_until_activation = 0.1 },
})
register_unit_settings("gameobjects/gameobject_lava_area", {
	field_info = { time_until_end = 5, time_until_activation = 0.1 },
})

register_unit_settings("equipment/wep_mg_01", {
	weapon_info = { magazine_capacity = 150, magazines = 2, magazines_max = 4, reload_duration = 5.0, reload_duration_fast = 5.0, power = 90 },
	upgrade_info = { {} },
}, {
	[1] = { weapon_info = { magazine_capacity = 250, magazines = 2, magazines_max = 4, reload_duration = 5.0, reload_duration_fast = 5.0, power = 90 } },
})

-- 6 种独立背包设置表（核实自原版 unknown_*.lua）
register_unit_settings("equipment/wep_ammo_backpack_01", { backpack_info = { num_uses = 2, num_uses_max = 2 } })
register_unit_settings("equipment/equipment_jumppack_01", { backpack_info = { num_uses = 60, num_uses_max = 60 } })
register_unit_settings("equipment/equipment_drone_defensive_backpack_01", { backpack_info = { num_uses = 1, num_uses_max = 1 } })
register_unit_settings("equipment/equipment_drone_heal_backpack_01", { backpack_info = { num_uses = 1, num_uses_max = 1 } })
register_unit_settings("equipment/equipment_shield_generator_pack_01", { backpack_info = { num_uses = 0, num_uses_max = 0 } })
register_unit_settings("equipment/equipment_projected_shield_backpack_01", { backpack_info = { num_uses = 0, num_uses_max = 0 } })

-- 构造覆盖全部类型（special / supply / vehicle / defensive / offensive + upgrades）的 LoadoutSettings
local function build_vanilla_stratagems()
	local list = {
		-- 1..4 黄色 special（全部 4 项公共豁免）
		{ id = 1, name = "stratagem_reinforce", stratagem_type = "special", cooldown_time = 60, num_uses = nil, activation_time = 3, patrol_alert_radius = 80, combo = { "up", "down", "right", "left", "up" } },
		{ id = 2, name = "stratagem_hellbomb", stratagem_type = "special", cooldown_time = 35, num_uses = nil, activation_time = 25, patrol_alert_radius = 160, spawn_hellpod = true, unit = "gameobjects/gameobject_hellpod_hellbomb", combo = { "up", "left", "right", "down", "up", "down" }, upgrades = { { activation_time = 15 } } },
		{ id = 3, name = "stratagem_metaldetector", stratagem_type = "special", cooldown_time = 35, num_uses = nil, activation_time = 10, patrol_alert_radius = 80, spawn_hellpod = true, unit = "equipment/wep_metaldetector_01", combo = { "down", "down", "right", "up" } },
		{ id = 4, name = "stratagem_emergency_beacon", stratagem_type = "special", cooldown_time = 0, num_uses = 1, activation_time = 2, patrol_alert_radius = 80, spawn_hellpod = true, combo = { "up", "down", "right", "up" } },
		-- 5..8 蓝色 supply（非载具）
		{ id = 5, name = "stratagem_resupply", stratagem_type = "supply", cooldown_time = 180, num_uses = nil, activation_time = 15, patrol_alert_radius = 80, spawn_hellpod = true, unit = "gameobjects/gameobject_ammobox", combo = { "down", "down", "up", "right" }, upgrades = { { activation_time = 10 }, { activation_time = 5 } } },
		{ id = 6, name = "stratagem_machinegun", stratagem_type = "supply", cooldown_time = 0, num_uses = 1, activation_time = 3, patrol_alert_radius = 80, spawn_hellpod = true, unit = "equipment/wep_mg_01", stratagem_subtypes = { "support_weapon", "weapon" }, combo = { "down", "left", "down", "up", "right" } },
		{ id = 7, name = "stratagem_ammo_backpack", stratagem_type = "supply", cooldown_time = 0, num_uses = 1, activation_time = 3, patrol_alert_radius = 80, spawn_hellpod = true, unit = "equipment/wep_ammo_backpack_01", stratagem_subtypes = { "support", "ammo" }, combo = { "down", "left", "down", "up", "down" }, upgrades = { { num_uses = 2 } } },
		{ id = 8, name = "stratagem_law", stratagem_type = "supply", cooldown_time = 120, num_uses = nil, activation_time = 3, patrol_alert_radius = 80, spawn_hellpod = true, unit = "equipment/wep_law_01", stratagem_subtypes = { "anti_tank", "weapon" }, combo = { "down", "left", "right", "up", "down" } },
		-- 9..11 载具（supply + subtypes vehicle + 无 spawn_hellpod）
		{ id = 9, name = "stratagem_exosuit", stratagem_type = "supply", cooldown_time = 0, num_uses = 1, activation_time = 3, patrol_alert_radius = 80, unit = "gameobjects/gameobject_mechsuit_01", stratagem_subtypes = { "vehicle" }, combo = { "down", "right", "up", "left", "down", "down" } },
		{ id = 10, name = "stratagem_apc", stratagem_type = "supply", cooldown_time = 0, num_uses = 1, activation_time = 3, patrol_alert_radius = 80, unit = "gameobjects/gameobject_apc_01", stratagem_subtypes = { "vehicle" }, combo = { "down", "right", "down", "left", "left", "right" } },
		{ id = 11, name = "stratagem_bike", stratagem_type = "supply", cooldown_time = 0, num_uses = 1, activation_time = 3, patrol_alert_radius = 80, unit = "gameobjects/gameobject_bike_01", stratagem_subtypes = { "vehicle" }, combo = { "down", "right", "down", "left", "left", "up" } },
		-- 12..15 绿色 defensive（含原版 patrol_alert_radius=0 的 UAV，以及 23 诱饵信标 / 24 烟雾炮击）
		{ id = 12, name = "stratagem_turret", stratagem_type = "defensive", cooldown_time = 180, num_uses = 3, activation_time = 7, patrol_alert_radius = 80, spawn_hellpod = true, unit = "gameobjects/gameobject_hellpod_minigun_turret", stratagem_subtypes = { "turret", "defensive" }, combo = { "down", "left", "up", "right", "left" } },
		{ id = 13, name = "stratagem_minedrop", stratagem_type = "defensive", cooldown_time = 45, num_uses = 5, activation_time = 5, patrol_alert_radius = 80, unit = "gameobjects/minedrop_01", stratagem_subtypes = { "mine", "defensive" }, combo = { "left", "right", "down", "up" }, upgrades = { { num_uses = 10 } } },
		{ id = 14, name = "stratagem_tesla_tower", stratagem_type = "defensive", cooldown_time = 180, num_uses = 3, activation_time = 7, patrol_alert_radius = 80, spawn_hellpod = true, unit = "gameobjects/gameobject_hellpod_tesla_01", stratagem_subtypes = { "turret", "defensive" }, combo = { "down", "down", "up", "right", "left", "right" } },
		{ id = 15, name = "stratagem_uav_drone", stratagem_type = "defensive", cooldown_time = 90, num_uses = nil, activation_time = 3, patrol_alert_radius = 0, unit = "gameobjects/uav_drone_01", combo = { "left", "up", "right" } },
		-- 16..22 红色 offensive（原版 patrol_alert_radius 均为 nil）
		{ id = 16, name = "stratagem_airstrike", stratagem_type = "offensive", cooldown_time = 90, num_uses = nil, activation_time = 2, unit = "gameobjects/airstrike_01", stratagem_subtypes = { "strike" }, combo = { "right", "up", "down", "right", "left" } },
		{ id = 17, name = "stratagem_dive_bomb", stratagem_type = "offensive", cooldown_time = 10, num_uses = 10, activation_time = 0.5, unit = "gameobjects/dive_bomb_01", stratagem_subtypes = { "strike" }, combo = { "right", "up", "right" }, upgrades = { { num_uses = 15 } } },
		{ id = 18, name = "stratagem_strafingrun", stratagem_type = "offensive", cooldown_time = 15, num_uses = nil, activation_time = 0.1, unit = "gameobjects/strafingrun_01", stratagem_subtypes = { "strike" }, combo = { "right", "right", "up" }, upgrades = { { cooldown_time = 10 } } },
		{ id = 19, name = "stratagem_artillery", stratagem_type = "offensive", cooldown_time = 180, num_uses = nil, activation_time = 4, unit = "gameobjects/artillery_01", stratagem_subtypes = { "strike" }, combo = { "right", "down", "up", "up", "left", "down" } },
		{ id = 20, name = "stratagem_orbital_strike", stratagem_type = "offensive", cooldown_time = 180, num_uses = nil, activation_time = 2, unit = "gameobjects/orbital_strike", stratagem_subtypes = { "strike" }, combo = { "right", "up", "left", "up", "right", "left" } },
		{ id = 21, name = "stratagem_missile_strike", stratagem_type = "offensive", cooldown_time = 210, num_uses = 1, activation_time = 6, unit = "gameobjects/missile_strike", stratagem_subtypes = { "strike" }, combo = { "right", "up", "up", "down", "right", "left", "down" }, upgrades = { { num_uses = 5 } } },
		{ id = 22, name = "stratagem_railcannon_strike", stratagem_type = "offensive", cooldown_time = 120, num_uses = nil, activation_time = 2, unit = "gameobjects/railcannon_strike", stratagem_subtypes = { "strike" }, combo = { "right", "down", "up", "down", "left" }, upgrades = { { cooldown_time = 60 } } },
		-- 23 诱饵信标（E065 必须不受影响）
		{ id = 23, name = "stratagem_distractor", stratagem_type = "defensive", cooldown_time = 120, num_uses = 4, activation_time = 4, patrol_alert_radius = 80, spawn_hellpod = true, unit = "gameobjects/gameobject_distractor", stratagem_subtypes = { "defensive" }, combo = { "left", "down", "right", "up", "left", "down" } },
	}
	return list
end

LoadoutSettings = {
	static_stratagems = {
		"stratagem_metaldetector",
		"stratagem_hellbomb",
		"stratagem_emergency_beacon",
		"stratagem_reinforce",
	},
	stratagems = build_vanilla_stratagems(),
	get_item = function(cat, name)
		local arr = LoadoutSettings[cat]
		if type(arr) ~= "table" then return nil end
		for _, v in ipairs(arr) do
			if v.name == name then return v end
		end
		return nil
	end,
	get_item_name_by_id = function(cat, id)
		local arr = LoadoutSettings[cat]
		return arr and arr[id] and arr[id].name or nil
	end,
	get_upgraded_stratagem = function(id_or_name, upg)
		local base
		if type(id_or_name) == "string" then
			base = LoadoutSettings.get_item("stratagems", id_or_name)
		else
			base = LoadoutSettings.stratagems[id_or_name]
		end
		if not base then return nil end
		if not upg or upg == 0 or not base.upgrades or not base.upgrades[upg] then
			return base
		end
		local copy = deep_copy(base)
		for k = 1, upg do
			if base.upgrades[k] then
				rec_override(copy, base.upgrades[k])
			end
		end
		return copy
	end,
	get_upgraded_settings = function(unit, upg)
		return LuaSettingsManager:get_modified_settings(unit, upg)
	end,
}

WorldManager = { update = function() end }

-- 构造假游戏 state 与本机实体表
local INV_MASTERS = {}
local INV_SLAVES = {}
local CHAR_MASTERS = {}
local HEALTH_MASTERS = {}
local HEALTH_SLAVES = {}
local ENEMY_MASTERS = {}
local ENEMY_SLAVES = {}
local VEH_MASTERS = {}
local VEH_SLAVES = {}
local STRAT_MASTERS = {}
local HELLBOMB_MASTERS = {}
local OBJ_DESTROY_MASTERS = {}
local HUD_DESTROY_ALL_CALLS = 0
local RPC_LOG = {}
local PROTECTED_LOG = {}

local INV_COMP_INSTANCE = {
	set_protected = function(self, tbl, key, val)
		PROTECTED_LOG[#PROTECTED_LOG + 1] = { tbl = tbl, key = key, val = val }
		tbl[key] = val
	end,
	trigger_rpc_event_to_others = function(self, ev, unit, idx, id, upg, cd)
		RPC_LOG[#RPC_LOG + 1] = { ev = ev, unit = unit, idx = idx, id = id, upg = upg, cd = cd }
	end,
}

local GAME_STATE = {
	is_server = true,
	players = {},
	hud = {
		destroy_all_gui_objects = function(self)
			HUD_DESTROY_ALL_CALLS = HUD_DESTROY_ALL_CALLS + 1
		end,
	},
	entity_manager = {
		components = {
			inventory = INV_COMP_INSTANCE,
		},
		component_name_to_contexts = {
			inventory = { master = INV_MASTERS, slave = INV_SLAVES },
			character = { master = CHAR_MASTERS, slave = {} },
			health = { master = HEALTH_MASTERS, slave = HEALTH_SLAVES },
			enemy = { master = ENEMY_MASTERS, slave = ENEMY_SLAVES },
			vehicle = { master = VEH_MASTERS, slave = VEH_SLAVES },
			stratagem = { master = STRAT_MASTERS, slave = {} },
			hellbomb = { master = HELLBOMB_MASTERS, slave = {} },
			objective_destroy_object = { master = OBJ_DESTROY_MASTERS, slave = {} },
		},
		get_master_entities = function(self, name)
			local g = self.component_name_to_contexts[name]
			return g and g.master or {}
		end,
		get_slave_entities = function(self, name)
			local g = self.component_name_to_contexts[name]
			return g and g.slave or {}
		end,
	},
}

Boot = {
	_state_name = "game",
	state_machine = {
		get_current_state_name = function() return Boot._state_name end,
		get_current_state = function() return Boot._state_name == "game" and GAME_STATE or nil end,
	},
}

EntityAux = {
	has_component = function(u, comp)
		if type(u) ~= "table" then return false end
		local g = GAME_STATE.entity_manager.component_name_to_contexts[comp]
		return type(g) == "table" and ((g.master and g.master[u] ~= nil) or (g.slave and g.slave[u] ~= nil)) or false
	end,
	has_component_master = function(u, comp)
		local g = GAME_STATE.entity_manager.component_name_to_contexts[comp]
		return g and g.master[u] ~= nil or false
	end,
	state = function(u, comp)
		local g = GAME_STATE.entity_manager.component_name_to_contexts[comp]
		local c = g and (g.master[u] or g.slave[u]) or nil
		return c and c.state or nil
	end,
	state_master = function(u, comp)
		local g = GAME_STATE.entity_manager.component_name_to_contexts[comp]
		local c = g and g.master[u] or nil
		return c and c.state or nil
	end,
	owned = function(u) return type(u) == "table" and u._owned ~= false end,
	queue_command_master = function(u, comp, cmd, data)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, data = data }
		-- 模拟原版 inventory/"stratagems" 命令立刻生效（与 inventory_component.lua:706-723 一致）
		if comp == "inventory" and cmd == "stratagems" and type(data) == "table" and INV_MASTERS[u] then
			local st = INV_MASTERS[u].state
			for i, entry in ipairs(data) do
				st.stratagems[i] = st.stratagems[i] or {}
				for k, v in pairs(entry) do
					if k == "cooldown_timer" or k == "uses_left" then
						INV_COMP_INSTANCE:set_protected(st.stratagems[i], k, v)
					elseif type(k) ~= "number" then
						st.stratagems[i][k] = v
					end
				end
				st.stratagems[i].loadout_info = LoadoutSettings.get_upgraded_stratagem(entry.id, entry.upgrade_value or 0)
			end
		end
	end,
}

-- ============================================================================
-- 加载真实模块（按 build.py 顺序，但故意延后定义 InventoryComponent / Hud / StratagemComponent）
-- ============================================================================
dofile("mod/src/weapon_params.lua")
dofile("mod/src/strat_params.lua")
dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")
dofile("mod/src/hellbox_controls.lua")
dofile("mod/src/hellbox_controls_action.lua")
dofile("mod/src/hellbox_controls_weapon.lua")
dofile("mod/src/hellbox_controls_ammo.lua")
dofile("mod/src/hellbox_controls_strat.lua")
dofile("mod/src/better_gear.lua")

local SP = StratParamsMod
local WP = WeaponParamsMod
local BG = BetterGear
local B = HellBoxBus
local CM = CustomModifiersMod
local C = HellBoxControls

check(type(SP) == "table" and type(SP.set_ctl_layer) == "function" and type(SP.around) == "function", "StratParamsMod exports set_ctl_layer and around")
check(type(WP) == "table" and type(WP.around) == "function", "WeaponParamsMod exports around")
check(type(BG) == "table" and type(BG.orig_value) == "function", "BetterGear exports orig_value")
check(type(CM) == "table" and type(CM.apply_strat_scramble) == "function", "CustomModifiersMod exports apply_strat_scramble")
check(type(C) == "table" and type(C.add_strat_layer_contrib) == "function" and type(C.build_strat_layer) == "function", "HellBoxControls exports strat layer framework")

local function step_all(dt)
	dt = dt or 0.5
	SIM_TIME = SIM_TIME + dt
	WorldManager.update(WorldManager, dt)
end

local function make_slot(id, upg)
	upg = upg or 0
	local li = LoadoutSettings.get_upgraded_stratagem(id, upg)
	return {
		id = id,
		upgrade_value = upg,
		cooldown_timer = 0,
		uses_left = li.num_uses,
		loadout_info = li,
	}
end

local function make_helldiver(name, slot_ids, upgs, x, y)
	local u = { _name = name, _alive = true, _owned = true, x = x or 10, y = y or 20, z = 0 }
	local slots = {}
	for i, sid in ipairs(slot_ids) do
		slots[i] = make_slot(sid, upgs and upgs[i] or 0)
	end
	local inv_st = {
		stratagems = slots,
		item_upgrades = {},
		primary_weapon = { _name = "primary" },
		sidearm_weapon = { _name = "sidearm" },
		stratagem_cooldown_multiplier = 1,
	}
	INV_MASTERS[u] = { state = inv_st }
	CHAR_MASTERS[u] = { state = { current_state = { name = "CharacterStateIdle" } } }
	HEALTH_MASTERS[u] = { state = { hitpoints_real = 100, hitpoints = 100, max_hitpoints = 100, constitution = -100, is_dead = false } }
	return u, inv_st
end

local function clear_entities()
	for k in pairs(INV_MASTERS) do INV_MASTERS[k] = nil end
	for k in pairs(INV_SLAVES) do INV_SLAVES[k] = nil end
	for k in pairs(CHAR_MASTERS) do CHAR_MASTERS[k] = nil end
	for k in pairs(HEALTH_MASTERS) do HEALTH_MASTERS[k] = nil end
	for k in pairs(HEALTH_SLAVES) do HEALTH_SLAVES[k] = nil end
	for k in pairs(ENEMY_MASTERS) do ENEMY_MASTERS[k] = nil end
	for k in pairs(ENEMY_SLAVES) do ENEMY_SLAVES[k] = nil end
	for k in pairs(VEH_MASTERS) do VEH_MASTERS[k] = nil end
	for k in pairs(VEH_SLAVES) do VEH_SLAVES[k] = nil end
	for k in pairs(STRAT_MASTERS) do STRAT_MASTERS[k] = nil end
	for k in pairs(HELLBOMB_MASTERS) do HELLBOMB_MASTERS[k] = nil end
	for k in pairs(OBJ_DESTROY_MASTERS) do OBJ_DESTROY_MASTERS[k] = nil end
	GAME_STATE.players = {}
end

-- ============================================================================
-- 测试 1：战备表层基础操作（mult / set / raw / unset / vmult / min + INT_KEYS + MAX_VALUE）
-- ============================================================================
do
	local orig_untarget = UNIT_BASE["gameobjects/orbital_strike"].homing_info.untargetable_units
	local raw_input = { "custom_only" }
	local ok1 = SP.set_ctl_layer({
		strats = {
			stratagem_airstrike = {
				cooldown_time = { mult = 0.5 },
				activation_time = { set = 0.5, min = 0.5 },
			},
			stratagem_turret = {
				num_uses = { unset = true },
			},
			stratagem_minedrop = {
				num_uses = { mult = 1.5 }, -- INT_KEYS: 5*1.5=7.5 -> 8; upgrade 10*1.5=15
			},
		},
		units = {
			["gameobjects/gameobject_hellpod_minigun_turret"] = {
				["seat_info.1.enter_time"] = { mult = 0.1, min = 0.05 }, -- 0.2*0.1=0.02 -> 钳到 0.05
				["health_info.health"] = { mult = 2.0 },
			},
			["gameobjects/orbital_strike"] = {
				["homing_info.untargetable_units"] = { raw = raw_input },
			},
		},
	})
	check(ok1 == true, "T1: set_ctl_layer returns true on change")
	local air = LoadoutSettings.get_item("stratagems", "stratagem_airstrike")
	local tur = LoadoutSettings.get_item("stratagems", "stratagem_turret")
	local md = LoadoutSettings.get_item("stratagems", "stratagem_minedrop")
	check(approx(air.cooldown_time, 45), "T1: mult cooldown_time 90*0.5=45")
	check(approx(air.activation_time, 0.5), "T1: set activation_time=0.5")
	check(tur.num_uses == nil, "T1: unset num_uses -> nil")
	check(md.num_uses == 8 and md.upgrades[1].num_uses == 15, "T1: INT_KEYS + upgrades updated (5->8, 10->15)")
	check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].seat_info[1].enter_time, 0.05), "T1: min clamp 0.02 -> 0.05")
	check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 2000), "T1: unit base health 1000->2000")
	check(approx(UNIT_MOD["gameobjects/gameobject_hellpod_minigun_turret"][1].health_info.health, 2400), "T1: unit upg1 health 1200->2400")
	check(approx(UNIT_MOD["gameobjects/gameobject_hellpod_minigun_turret"][2].health_info.health, 3000), "T1: unit upg2 health 1500->3000")
	local written_raw = UNIT_BASE["gameobjects/orbital_strike"].homing_info.untargetable_units
	check(written_raw ~= orig_untarget and written_raw ~= raw_input and #written_raw == 1 and written_raw[1] == "custom_only", "T1: raw writes fresh cloned table")
	check(#orig_untarget == 2 and orig_untarget[1] == "characters/cyborg_ifv/cyborg_ifv", "T1: vanilla table untouched by raw")

	-- 相同签名跳过重套
	local ok_same = SP.set_ctl_layer({
		strats = {
			stratagem_airstrike = { cooldown_time = { mult = 0.5 }, activation_time = { set = 0.5, min = 0.5 } },
			stratagem_turret = { num_uses = { unset = true } },
			stratagem_minedrop = { num_uses = { mult = 1.5 } },
		},
		units = {
			["gameobjects/gameobject_hellpod_minigun_turret"] = {
				["seat_info.1.enter_time"] = { mult = 0.1, min = 0.05 },
				["health_info.health"] = { mult = 2.0 },
			},
			["gameobjects/orbital_strike"] = {
				["homing_info.untargetable_units"] = { raw = raw_input },
			},
		},
	})
	check(ok_same == false, "T1: identical layer sig skips reapply")

	-- MAX_VALUE 钳位验证
	SP.set_ctl_layer({ strats = { stratagem_airstrike = { cooldown_time = { mult = 1e9 } } } }, "t1_max")
	check(approx(air.cooldown_time, 1000000), "T1: MAX_VALUE clamp -> 1000000")

	-- 清层全部放回原值
	local ok_clr = SP.set_ctl_layer({}, "")
	check(ok_clr == true, "T1: clearing ctl layer returns true")
	check(approx(air.cooldown_time, 90) and approx(air.activation_time, 2), "T1: airstrike restored")
	check(tur.num_uses == 3, "T1: unset turret num_uses restored to 3")
	check(md.num_uses == 5 and md.upgrades[1].num_uses == 10, "T1: minedrop base & upgrade restored")
	check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 1000), "T1: turret base health restored")
	check(approx(UNIT_MOD["gameobjects/gameobject_hellpod_minigun_turret"][2].health_info.health, 1500), "T1: turret upg2 health restored")
	check(UNIT_BASE["gameobjects/orbital_strike"].homing_info.untargetable_units == orig_untarget, "T1: raw table restored to exact vanilla ref")
end

-- ============================================================================
-- 测试 2：数据页 ×2 + 控件层 ×1.5 = 原值 ×3，反复 apply 100 次不累乘；数据页 reset 不清控件层
-- ============================================================================
do
	local air = LoadoutSettings.get_item("stratagems", "stratagem_airstrike")
	local res = SP.apply("red", "common=cooldown_time*2")
	check(string.sub(res, 1, 3) == "ok:", "T2: data page red common*2 ok")
	check(approx(air.cooldown_time, 180), "T2: after data page *2 -> 180")

	SP.set_ctl_layer({ strats = { stratagem_airstrike = { cooldown_time = { mult = 1.5 } } } }, "t2_a")
	check(approx(air.cooldown_time, 270), "T2: data*2 then ctl*1.5 -> 270 (90*3)")

	for k = 1, 100 do
		SP.set_ctl_layer({ strats = { stratagem_airstrike = { cooldown_time = { mult = 1.5 } } } }, "t2_loop_" .. k)
	end
	check(approx(air.cooldown_time, 270), "T2: 100x reapply stays exact 270 (no compounding)")

	-- 数据页 reset 后控件层仍在
	SP.apply("red", "reset")
	check(approx(air.cooldown_time, 135), "T2: after data page reset, ctl*1.5 stays (90*1.5=135)")

	SP.set_ctl_layer({}, "")
	check(approx(air.cooldown_time, 90), "T2: after ctl clear -> back to vanilla 90")
end

-- ============================================================================
-- 测试 3：patch_live 有限 <-> 无限切换 + HUD 刷新 + 仅改本机主端
-- ============================================================================
do
	clear_entities()
	local u1, inv1 = make_helldiver("p1", { 1, 9, 12, 16 }) -- reinforce(nil), exosuit(1), turret(3), airstrike(nil)
	-- 构造一个远程客机从端（不应被 patch_live 改）
	local u_rem = { _name = "remote", _alive = true, _owned = false }
	local rem_slot = make_slot(9, 0)
	INV_SLAVES[u_rem] = { state = { stratagems = { rem_slot } } }

	HUD_DESTROY_ALL_CALLS = 0
	PROTECTED_LOG = {}
	-- 3.1 有限 -> 无限（exosuit 1->nil, turret 3->nil）
	SP.set_ctl_layer({
		strats = {
			stratagem_exosuit = { num_uses = { unset = true }, cooldown_time = { set = 90 } },
			stratagem_turret = { num_uses = { unset = true } },
		},
	}, "t3_inf")
	check(inv1.stratagems[2].uses_left == nil, "T3: live exosuit finite->nil")
	check(inv1.stratagems[3].uses_left == nil, "T3: live turret finite->nil")
	check(approx(inv1.stratagems[2].loadout_info.cooldown_time, 90), "T3: live exosuit loadout_info refreshed to 90s")
	check(HUD_DESTROY_ALL_CALLS >= 1, "T3: HUD destroy_all_gui_objects called on finite->nil")
	check(rem_slot.uses_left == 1, "T3: remote slave slot untouched by patch_live")

	-- 验证是通过 set_protected 写的 nil
	local saw_nil_prot = false
	for _, rec in ipairs(PROTECTED_LOG) do
		if rec.tbl == inv1.stratagems[2] and rec.key == "uses_left" and rec.val == nil then
			saw_nil_prot = true
		end
	end
	check(saw_nil_prot, "T3: finite->nil wrote uses_left=nil via set_protected")

	-- 3.2 无限 -> 有限（清层还原 exosuit=1, turret=3；同时给 airstrike 设为限次 4）
	HUD_DESTROY_ALL_CALLS = 0
	SP.set_ctl_layer({
		strats = {
			stratagem_airstrike = { num_uses = { set = 4, only_if_nil = true } },
		},
	}, "t3_lim")
	check(inv1.stratagems[2].uses_left == 1, "T3: live exosuit nil->finite 1")
	check(inv1.stratagems[3].uses_left == 3, "T3: live turret nil->finite 3")
	check(inv1.stratagems[4].uses_left == 4, "T3: live airstrike nil->finite 4")
	check(HUD_DESTROY_ALL_CALLS >= 1, "T3: HUD refreshed on nil->finite")

	-- 3.3 有限 -> 有限差值变化（airstrike 4 剩余 2 -> 改成 6 应变为 4）
	inv1.stratagems[4].uses_left = 2
	SP.set_ctl_layer({
		strats = {
			stratagem_airstrike = { num_uses = { set = 6, only_if_nil = true } },
		},
	}, "t3_lim6")
	check(inv1.stratagems[4].uses_left == 4, "T3: live finite->finite delta (2 + 6 - 4 = 4)")

	SP.set_ctl_layer({}, "")
	check(inv1.stratagems[4].uses_left == nil, "T3: live airstrike restored back to nil")
	clear_entities()
end

-- ============================================================================
-- 测试 4：1.4 节洋葱序列（BetterGear + StratParamsMod + WeaponParamsMod + vmult + 抛错还原）
-- ============================================================================
do
	local t_base = UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"]
	local t_upg2 = UNIT_MOD["gameobjects/gameobject_hellpod_minigun_turret"][2]
	local tesla_base = UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"]

	-- 4.1 炮台耐久洋葱 6 步序列（原版 1000，BG ×3，控件层 ×0.5）
	BG_ACTIVE = true
	step_all(0.05)
	check(BG.applied == true, "T4: BetterGear applied")
	check(approx(t_base.health_info.health, 3000) and approx(t_upg2.health_info.health, 4500), "T4 step1: BG on -> 3000/4500")

	SP.set_ctl_layer({
		units = { ["gameobjects/gameobject_hellpod_minigun_turret"] = { ["health_info.health"] = { mult = 0.5 } } },
	}, "t4_tur05")
	check(approx(t_base.health_info.health, 1500) and approx(t_upg2.health_info.health, 2250), "T4 step2: BG on + K15*0.5 -> 1500/2250")

	BG_ACTIVE = false
	step_all(0.05)
	check(BG.applied == false, "T4: BetterGear restored")
	check(approx(t_base.health_info.health, 500) and approx(t_upg2.health_info.health, 750), "T4 step3: BG off + K15*0.5 -> 500/750")

	BG_ACTIVE = true
	step_all(0.05)
	check(approx(t_base.health_info.health, 1500) and approx(t_upg2.health_info.health, 2250), "T4 step4: BG on again + K15*0.5 -> 1500/2250")

	SP.set_ctl_layer({}, "")
	check(approx(t_base.health_info.health, 3000) and approx(t_upg2.health_info.health, 4500), "T4 step5: K15 default + BG on -> 3000/4500")

	BG_ACTIVE = false
	step_all(0.05)
	check(approx(t_base.health_info.health, 1000) and approx(t_upg2.health_info.health, 1500), "T4 step6: BG off -> exact vanilla 1000/1500")

	-- 4.2 vmult 测试（特斯拉射程原版 8；BG 开变 10 = 8*1.25；vmult=1.56 从原版 8 乘得 12.48，不在 10 上再乘）
	BG_ACTIVE = true
	step_all(0.05)
	check(approx(tesla_base.tesla_info.range, 10), "T4 vmult: BG on tesla range 8->10")
	check(approx(BG.orig_value(tesla_base.tesla_info, "range"), 8), "T4 vmult: BG.orig_value returns vanilla 8")

	SP.set_ctl_layer({
		units = { ["gameobjects/gameobject_hellpod_tesla_01"] = { ["tesla_info.range"] = { vmult = 1.56 } } },
	}, "t4_vmult")
	check(approx(tesla_base.tesla_info.range, 8 * 1.56), "T4 vmult: BG on + vmult 1.56 -> 12.48 (from vanilla 8)")

	BG_ACTIVE = false
	step_all(0.05)
	check(BG.orig_value(tesla_base.tesla_info, "range") == nil, "T4 vmult: BG off -> orig_value returns nil")
	check(approx(tesla_base.tesla_info.range, 8 * 1.56), "T4 vmult: BG off + vmult 1.56 -> 12.48")

	-- BG 关 + 数据页改单位射程 *2 -> vmult 退化成 mult，叠乘数据页
	SP.apply("green", "set=stratagem_tesla_tower.@gameobjects/gameobject_hellpod_tesla_01@tesla_info.range*2")
	check(approx(tesla_base.tesla_info.range, 8 * 2 * 1.56), "T4 vmult: BG off + data*2 + vmult -> 24.96")
	SP.apply("green", "reset")
	SP.set_ctl_layer({}, "")
	check(approx(tesla_base.tesla_info.range, 8), "T4 vmult: reset -> vanilla 8")

	-- 4.3 武器洋葱测试（MG-94 wep_mg_01：原版弹匣 150，BG +50 -> 200，武器控件层 ×2 -> 400）
	local mg_unit = { _path = "equipment/wep_mg_01", _alive = true }
	local mg_tbl = UNIT_BASE["equipment/wep_mg_01"]
	-- 触发 WeaponParamsMod 识别并记录 mg_tbl
	WP.hook_all()
	BG_ACTIVE = true
	step_all(0.05)
	check(mg_tbl.weapon_info.magazine_capacity == 200, "T4 wep step1: BG on MG-94 cap 150->200")
	WP.set_ctl_layer({ wep_mg_01 = { ["weapon_info.magazine_capacity"] = { mult = 2.0 } } }, "t4_mg2")
	LoadoutSettings.get_upgraded_settings(mg_unit, 0)
	check(mg_tbl.weapon_info.magazine_capacity == 400, "T4 wep step2: BG on + wep ctl*2 -> 400")

	BG_ACTIVE = false
	step_all(0.05)
	check(mg_tbl.weapon_info.magazine_capacity == 300, "T4 wep step3: BG off + wep ctl*2 -> 300 (150*2)")

	BG_ACTIVE = true
	step_all(0.05)
	check(mg_tbl.weapon_info.magazine_capacity == 400, "T4 wep step4: BG on + wep ctl*2 -> 400")

	WP.set_ctl_layer({}, "")
	check(mg_tbl.weapon_info.magazine_capacity == 200, "T4 wep step5: wep ctl clear + BG on -> 200")

	BG_ACTIVE = false
	step_all(0.05)
	check(mg_tbl.weapon_info.magazine_capacity == 150, "T4 wep step6: BG off -> exact vanilla 150")

	-- 4.4 around 抛错必重套
	SP.set_ctl_layer({ strats = { stratagem_airstrike = { cooldown_time = { mult = 0.5 } } } }, "t4_err")
	local ok_e = pcall(SP.around, function() error("boom_in_around") end)
	check(ok_e == false, "T4 around: error rethrown")
	check(approx(LoadoutSettings.get_item("stratagems", "stratagem_airstrike").cooldown_time, 45), "T4 around: layer reapplied even after error")
	SP.set_ctl_layer({}, "")
end

-- ============================================================================
-- 测试 5：晚到补装（踩坑 #1：在模块加载后定义 InventoryComponent / Hud / StratagemComponent）
-- ============================================================================
do
	-- 构造带原版 var_0_3 行为的假 InventoryComponent
	local function vanilla_var_0_3(st, sid, ignore_cd)
		local best_list = {}
		for i, s in ipairs(st.stratagems) do
			if s.id == sid and (s.cooldown_timer <= 0 or ignore_cd) then
				if s.uses_left then
					best_list[#best_list + 1] = i
				else
					return s, LoadoutSettings.get_upgraded_stratagem(s.id, s.upgrade_value or 0), i
				end
			end
		end
		if #best_list == 1 then
			local idx = best_list[1]
			local s = st.stratagems[idx]
			return s, LoadoutSettings.get_upgraded_stratagem(s.id, s.upgrade_value or 0), idx
		elseif #best_list > 1 then
			local best_i, best_u = nil, -1
			for _, idx in ipairs(best_list) do
				local s = st.stratagems[idx]
				if best_u < s.uses_left then
					best_u = s.uses_left
					best_i = idx
				end
			end
			local s = st.stratagems[best_i]
			return s, LoadoutSettings.get_upgraded_stratagem(s.id, s.upgrade_value or 0), best_i
		end
	end

	InventoryComponent = {
		set_protected = INV_COMP_INSTANCE.set_protected,
		trigger_rpc_event_to_others = INV_COMP_INSTANCE.trigger_rpc_event_to_others,
		command_master = function(self, unit, ctx, cmd, data)
			if cmd == "throw_stratagem" then
				local st = ctx.state
				local slot, info, idx = vanilla_var_0_3(st, data)
				if slot then
					self:set_protected(slot, "cooldown_timer", info.cooldown_time * (st.stratagem_cooldown_multiplier or 1))
					if slot.uses_left then
						self:set_protected(slot, "uses_left", math.max(slot.uses_left - 1, 0))
					end
					self:trigger_rpc_event_to_others("rpc_stratagem_info", unit, idx, slot.id, slot.upgrade_value or 0, slot.cooldown_timer)
					slot.last_sync = slot.cooldown_timer
				end
				return "thrown_ok"
			elseif cmd == "throw_err_test" then
				error("fake_icm_err")
			end
		end,
	}

	-- 构造复刻 hud.lua:3219-3226 原版双销毁 Bug 的假 Hud
	local HUD_DOUBLE_DESTROY = 0
	local HUD_DESTROY_GUI_CALLS = 0
	Hud = {
		destroy_gui_objects = function(self, hud_info)
			HUD_DESTROY_GUI_CALLS = HUD_DESTROY_GUI_CALLS + 1
			for _, tbl in pairs(hud_info.gui_objects) do
				for k, h in pairs(tbl) do
					if h._destroyed then
						HUD_DOUBLE_DESTROY = HUD_DOUBLE_DESTROY + 1
					end
					h._destroyed = true
					tbl[k] = nil
				end
			end
		end,
		draw_stratagem = function(self, hud_info, pos, sz, dsz, slot, q, c1, c2, c3, mini, dirty, sid, sidx)
			local k1 = tostring(sid) .. ":" .. tostring(sidx) .. ":bg"
			if slot.blocked then
				-- 原版 bug：destroy 后漏置 nil！
				if hud_info.gui_objects.images[k1] then
					local h = hud_info.gui_objects.images[k1]
					if h._destroyed then
						HUD_DOUBLE_DESTROY = HUD_DOUBLE_DESTROY + 1
					end
					h._destroyed = true
					-- 故意不置 nil，复刻 hud.lua:3221
				end
			else
				if not hud_info.gui_objects.images[k1] then
					hud_info.gui_objects.images[k1] = { _destroyed = false }
				end
			end
			return "drawn_ok"
		end,
	}

	-- 构造假 StratagemComponent（含类元表继承，测试 raw 影子清理）
	local SC_SPAWN_LOG = {}
	local SC_RPC_LOG = {}
	StratagemComponent = {}
	StratagemComponent.__index = StratagemComponent
	function StratagemComponent:spawn_stratagem_hellpod(peer_id, pos, dir, strat_id, upg, owner_unit)
		SC_SPAWN_LOG[#SC_SPAWN_LOG + 1] = {
			peer_id = peer_id, pos = pos, dir = dir, strat_id = strat_id, upg = upg, owner_unit = owner_unit,
		}
	end
	function StratagemComponent:trigger_rpc_event(ev_name, pos, strat_id, upg, owner_unit)
		SC_RPC_LOG[#SC_RPC_LOG + 1] = {
			ev_name = ev_name, pos = pos, strat_id = strat_id, upg = upg, owner_unit = owner_unit,
		}
	end
	function StratagemComponent:update_masters(entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			if st._force_err then
				error("fake_sc_err")
			end
			if st.has_been_thrown and (st.idle_frames or 0) > 5 and st.activation_time > 0 and not st.abort then
				st.activation_time = math.max(st.activation_time - REAL_TIME_DT, 0)
				if st.activation_time <= 0 then
					local p = Unit.world_position(u, 0)
					self:spawn_stratagem_hellpod(Network.peer_id(), p, Vector3Aux.unbox(st.thrown_direction), st.stratagem_id, st.upgrade_value or 0, st.owner_unit)
					self:trigger_rpc_event("rpc_activate_stratagem", p, st.stratagem_id, st.upgrade_value or 0, st.owner_unit)
				end
			end
		end
	end

	LOGS = {}
	step_all(0.05)
	check(InventoryComponent._hb_ctl_strat_ic_cm == true, "T5: InventoryComponent late-hooked")
	check(Hud._hb_ctl_strat_hud_draw == true, "T5: Hud.draw_stratagem late-hooked")
	check(StratagemComponent._hb_ctl_strat_sc_um == true, "T5: StratagemComponent late-hooked")
	local want_hooks = {
		["装上了：InventoryComponent.command_master (k12_gcd/k12_block_guard)"] = 0,
		["装上了：Hud.draw_stratagem (k12_blocked_hud_guard)"] = 0,
		["装上了：StratagemComponent.update_masters (k12_overload/k13_blind_aftershock_stick)"] = 0,
	}
	for _, l in ipairs(LOGS) do
		if l.src == "ctl" and want_hooks[l.msg] ~= nil then
			want_hooks[l.msg] = want_hooks[l.msg] + 1
		end
	end
	local all_three_once = true
	for _, cnt in pairs(want_hooks) do
		if cnt ~= 1 then all_three_once = false end
	end
	check(all_three_once, "T5: 3 strat hook install logs each written exactly once")
	local prev_logs = #LOGS
	step_all(0.05)
	check(#LOGS == prev_logs, "T5: idempotent hook install writes no duplicate logs")

	-- 把检查变量暴露到后续测试块
	_G._TEST_HUD_DD = function() return HUD_DOUBLE_DESTROY, HUD_DESTROY_GUI_CALLS end
	_G._TEST_HUD_RESET = function() HUD_DOUBLE_DESTROY = 0; HUD_DESTROY_GUI_CALLS = 0 end
	_G._TEST_SC_LOGS = function() return SC_SPAWN_LOG, SC_RPC_LOG end
	_G._TEST_SC_CLEAR = function()
		for i = #SC_SPAWN_LOG, 1, -1 do SC_SPAWN_LOG[i] = nil end
		for i = #SC_RPC_LOG, 1, -1 do SC_RPC_LOG[i] = nil end
	end
end

-- ============================================================================
-- 测试 6：K12 E057 到达延迟（倍率 / 固定 / 升级表 / 公共豁免 / play_blocked 自动停）
-- ============================================================================
do
	local reinf = LoadoutSettings.get_item("stratagems", "stratagem_reinforce")
	local hb = LoadoutSettings.get_item("stratagems", "stratagem_hellbomb")
	local resup = LoadoutSettings.get_item("stratagems", "stratagem_resupply")
	local air = LoadoutSettings.get_item("stratagems", "stratagem_airstrike")

	-- 6.1 倍率模式 2.5×
	CM.apply_mods("k12_delay_mode=mult;k12_delay_mult=2.5")
	step_all(0.5)
	check(approx(resup.activation_time, 37.5), "E057 mult: resupply base 15*2.5=37.5")
	check(approx(resup.upgrades[1].activation_time, 25.0) and approx(resup.upgrades[2].activation_time, 12.5), "E057 mult: resupply upgrades 10->25, 5->12.5")
	check(approx(air.activation_time, 5.0), "E057 mult: airstrike 2*2.5=5.0")
	check(approx(reinf.activation_time, 3) and approx(hb.activation_time, 25) and approx(hb.upgrades[1].activation_time, 15), "E057 mult: exempt special unchanged")

	-- 6.2 固定模式 0.5s（零延迟瞬降战备）
	CM.apply_mods("k12_delay_mode=fixed;k12_delay_fixed=0.5")
	step_all(0.5)
	check(approx(resup.activation_time, 0.5) and approx(resup.upgrades[2].activation_time, 0.5), "E057 fixed: resupply base & upg -> 0.5s")
	check(approx(air.activation_time, 0.5), "E057 fixed: airstrike -> 0.5s")
	check(approx(reinf.activation_time, 3) and approx(hb.activation_time, 25), "E057 fixed: exempt special unchanged")

	-- 6.3 play_blocked -> 自动停并放回原版
	PLAY_BLOCKED = true
	step_all(0.5)
	check(approx(resup.activation_time, 15) and approx(resup.upgrades[2].activation_time, 5) and approx(air.activation_time, 2), "E057 play_blocked restores vanilla")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	step_all(0.5)
end

-- ============================================================================
-- 测试 7：K12 E058 冷却倍率 + 5 档类别筛选 + <=0 不改 + 叠乘不累乘
-- ============================================================================
do
	local reinf = LoadoutSettings.get_item("stratagems", "stratagem_reinforce")
	local resup = LoadoutSettings.get_item("stratagems", "stratagem_resupply")
	local mg = LoadoutSettings.get_item("stratagems", "stratagem_machinegun")
	local exo = LoadoutSettings.get_item("stratagems", "stratagem_exosuit")
	local tur = LoadoutSettings.get_item("stratagems", "stratagem_turret")
	local air = LoadoutSettings.get_item("stratagems", "stratagem_airstrike")
	local strafe = LoadoutSettings.get_item("stratagems", "stratagem_strafingrun")

	-- 7.1 仅红色进攻 0.5×
	CM.apply_mods("k12_cd_mult=0.5;k12_cd_filter=red")
	step_all(0.5)
	check(approx(air.cooldown_time, 45) and approx(strafe.cooldown_time, 7.5) and approx(strafe.upgrades[1].cooldown_time, 5), "E058 red: offensive halved including upgrades")
	check(approx(resup.cooldown_time, 180) and approx(tur.cooldown_time, 180) and approx(reinf.cooldown_time, 60), "E058 red: non-red & exempt untouched")

	-- 7.2 仅蓝色支援 0.5×（cooldown_time=0 的机枪/机甲仍为 0）
	CM.apply_mods("k12_cd_mult=0.5;k12_cd_filter=blue")
	step_all(0.5)
	check(approx(resup.cooldown_time, 90), "E058 blue: resupply 180->90")
	check(approx(mg.cooldown_time, 0) and approx(exo.cooldown_time, 0), "E058 blue: cooldown<=0 untouched")
	check(approx(air.cooldown_time, 90) and approx(tur.cooldown_time, 180), "E058 blue: red/green restored/untouched")

	-- 7.3 仅绿色防御 2.0×
	CM.apply_mods("k12_cd_mult=2.0;k12_cd_filter=green")
	step_all(0.5)
	check(approx(tur.cooldown_time, 360) and approx(resup.cooldown_time, 180) and approx(air.cooldown_time, 90), "E058 green: only defensive doubled")

	-- 7.4 仅载具（当数据页给机甲设了 60s 时生效，否则 0 不改）
	CM.apply_mods("k12_cd_mult=0.5;k12_cd_filter=vehicle")
	step_all(0.5)
	check(approx(exo.cooldown_time, 0) and approx(resup.cooldown_time, 180), "E058 vehicle: vanilla 0-cd vehicle untouched")
	SP.apply("vehicle", "set=stratagem_exosuit.cooldown_time=60")
	check(approx(exo.cooldown_time, 30), "E058 vehicle: data-page 60s * 0.5 = 30s")
	SP.apply("vehicle", "reset")
	check(approx(exo.cooldown_time, 0), "E058 vehicle: back to 0 after data reset")

	-- 7.5 全部 + 还原
	CM.apply_mods("k12_cd_mult=0.5;k12_cd_filter=all")
	step_all(0.5)
	check(approx(resup.cooldown_time, 90) and approx(tur.cooldown_time, 90) and approx(air.cooldown_time, 45) and approx(reinf.cooldown_time, 60), "E058 all: all non-exempt >0 halved, exempt unchanged")
	CM.apply_mods("reset")
	step_all(0.5)
	check(approx(resup.cooldown_time, 180) and approx(tur.cooldown_time, 180) and approx(air.cooldown_time, 90), "E058 reset restores vanilla")
end

-- ============================================================================
-- 测试 8：K12 E059 共享冷却 GCD（不超 [0,1]、跳过 <=0、豁免不吃不触发、广播、关掉停）
-- ============================================================================
do
	clear_entities()
	-- 槽位：1=增援(special,60s), 2=俯冲(10s), 3=空袭(90s), 4=机甲(0s,1次), 5=炮台(180s,3次)
	local u1, inv1 = make_helldiver("p1_gcd", { 1, 17, 16, 9, 12 })
	-- 预设炮台已在 50s 冷却中（大于 GCD=20，不应被缩短）
	inv1.stratagems[5].cooldown_timer = 50

	CM.apply_mods("k12_gcd=20")
	step_all(0.5)

	RPC_LOG = {}
	-- 8.1 扔空袭(id=16)：空袭进 90s，俯冲(自身10s)被钳到 10s（ratio=1.0 <=1!），机甲(cd=0)严格跳过为 0，炮台保持 50s，增援(special)保持 0
	InventoryComponent:command_master(u1, INV_MASTERS[u1], "throw_stratagem", 16)
	check(approx(inv1.stratagems[3].cooldown_timer, 90), "E059: thrown airstrike has own 90s cd")
	check(approx(inv1.stratagems[2].cooldown_timer, 10), "E059: dive_bomb(10s) clamped to min(20,10)=10 (ratio 1.0 <= 1)")
	check(inv1.stratagems[2].cooldown_timer / inv1.stratagems[2].loadout_info.cooldown_time <= 1.0 + 1e-6, "E059: HUD ratio in [0,1]")
	check(approx(inv1.stratagems[4].cooldown_timer, 0), "E059: 0-cd exosuit skipped (no div-by-zero)")
	check(approx(inv1.stratagems[5].cooldown_timer, 50), "E059: existing 50s cd not shortened by 20s GCD")
	check(approx(inv1.stratagems[1].cooldown_timer, 0), "E059: exempt reinforce gets no GCD")
	check(approx(inv1.stratagems[2].last_sync, 10), "E059: last_sync updated")
	local saw_gcd_rpc = false
	for _, r in ipairs(RPC_LOG) do
		if r.ev == "rpc_stratagem_info" and r.idx == 2 and approx(r.cd, 10) then
			saw_gcd_rpc = true
		end
	end
	check(saw_gcd_rpc, "E059: rpc_stratagem_info broadcast for GCD slot")

	-- 8.2 扔豁免战备（增援 id=1）：不给其他格加 GCD
	inv1.stratagems[2].cooldown_timer = 0
	inv1.stratagems[3].cooldown_timer = 0
	InventoryComponent:command_master(u1, INV_MASTERS[u1], "throw_stratagem", 1)
	check(approx(inv1.stratagems[2].cooldown_timer, 0) and approx(inv1.stratagems[3].cooldown_timer, 0), "E059: throwing exempt reinforce triggers no GCD")

	-- 8.3 叠加：E058 (k12_cd_mult=0.5) + 单目标合体 cd_mult=0.5 + E059 GCD=15 协同不打架
	-- 空袭原版 90s -> 表层 45s -> 扔出后单目标合体再 *0.5 = 22.5s；俯冲原版 10s -> 表层 5s -> GCD 钳到 min(15, 5)=5s
	inv1.stratagems[2].cooldown_timer = 0
	inv1.stratagems[3].cooldown_timer = 0
	inv1.stratagems[5].cooldown_timer = 0
	GAME_STATE.players = { { player_go = { exists = function() return true end, owned = function() return true end, get = function(self, k) return k == "avatar_unit" and u1 or nil end } } }
	CM.apply_mods("k12_cd_mult=0.5;k12_gcd=15")
	CM.apply_bindings("host:cd_mult:0.5")
	step_all(0.5)
	InventoryComponent:command_master(u1, INV_MASTERS[u1], "throw_stratagem", 16)
	check(approx(inv1.stratagems[3].cooldown_timer, 22.5), "E058+binding+E059: thrown airstrike 90*0.5*0.5=22.5s")
	check(approx(inv1.stratagems[2].cooldown_timer, 5.0), "E058+binding+E059: other slot dive_bomb(5s) GCD clamped to 5.0s")
	check(approx(inv1.stratagems[5].cooldown_timer, 15.0), "E058+binding+E059: other slot turret(90s) GCD set to 15.0s")
	CM.apply_bindings("reset")
	GAME_STATE.players = {}

	-- 8.4 关掉 / play_blocked 不触发
	inv1.stratagems[2].cooldown_timer = 0
	inv1.stratagems[3].cooldown_timer = 0
	PLAY_BLOCKED = true
	InventoryComponent:command_master(u1, INV_MASTERS[u1], "throw_stratagem", 16)
	check(approx(inv1.stratagems[2].cooldown_timer, 0), "E059: play_blocked disables GCD")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	step_all(0.5)
	clear_entities()
end

-- ============================================================================
-- 测试 9：K12 E060 次数规则（无限次 + 0 冷却补 90s / 全局限次 / 豁免 / 与 better_gear 俯冲协调）
-- ============================================================================
do
	local sos = LoadoutSettings.get_item("stratagems", "stratagem_emergency_beacon")
	local reinf = LoadoutSettings.get_item("stratagems", "stratagem_reinforce")
	local exo = LoadoutSettings.get_item("stratagems", "stratagem_exosuit")
	local tur = LoadoutSettings.get_item("stratagems", "stratagem_turret")
	local md = LoadoutSettings.get_item("stratagems", "stratagem_minedrop")
	local air = LoadoutSettings.get_item("stratagems", "stratagem_airstrike")
	local dive = LoadoutSettings.get_item("stratagems", "stratagem_dive_bomb")

	-- 9.1 无限次模式
	CM.apply_mods("k12_uses_mode=unlimited")
	step_all(0.5)
	check(exo.num_uses == nil and approx(exo.cooldown_time, 90), "E060 unlimited: 0-cd exosuit -> nil uses + 90s cd")
	check(tur.num_uses == nil and approx(tur.cooldown_time, 180), "E060 unlimited: turret -> nil uses, keeps 180s cd")
	check(md.num_uses == nil and md.upgrades[1].num_uses == nil, "E060 unlimited: minedrop base & upgrade -> nil uses")
	check(sos.num_uses == 1 and approx(sos.cooldown_time, 0), "E060 unlimited: exempt SOS untouched")

	-- 无限次 + 冷却倍率 0.5×：原 >0 的炮台 180->90，原 <=0 的机甲固定补 90s（不缩到 45s）
	CM.apply_mods("k12_uses_mode=unlimited;k12_cd_mult=0.5")
	step_all(0.5)
	check(approx(tur.cooldown_time, 90) and approx(exo.cooldown_time, 90), "E060+E058: >0 cd halved, 0-cd stays fixed 90s")

	-- 9.2 全局限次（N=3）
	CM.apply_mods("k12_uses_mode=limited;k12_uses_limit=3")
	step_all(0.5)
	check(air.num_uses == 3, "E060 limited: unlimited airstrike -> 3 uses")
	check(exo.num_uses == 1 and approx(exo.cooldown_time, 0), "E060 limited: already-limited exosuit stays 1 use / 0 cd")
	check(md.num_uses == 5 and md.upgrades[1].num_uses == 10, "E060 limited: minedrop stays 5/10 uses")
	check(reinf.num_uses == nil and sos.num_uses == 1, "E060 limited: exempt special untouched")

	-- 9.3 与 BetterGear 俯冲轰炸（原版 10 次 -> BG 无限次）洋葱协同
	BG_ACTIVE = true
	step_all(0.05)
	check(dive.num_uses == 3 and approx(dive.cooldown_time, 15), "E060+BG: BG makes dive_bomb nil -> limited sets 3, cd=15")
	BG_ACTIVE = false
	step_all(0.05)
	check(dive.num_uses == 10 and approx(dive.cooldown_time, 10), "E060+BG off: dive_bomb returns to vanilla 10 uses & 10s cd")

	CM.apply_mods("reset")
	step_all(0.5)
	check(air.num_uses == nil and exo.num_uses == 1 and approx(exo.cooldown_time, 0), "E060 reset restores vanilla")
end

-- ============================================================================
-- 测试 10：K12 E061 锁槽 + 类别专精 + 自动替换 + HUD 双销毁保护 + var_0_3 重复战备保护
-- ============================================================================
do
	clear_entities()
	-- 1..4 静态 special；5..8 玩家自选：5=空袭(red), 6=补给(blue), 7=炮台(green), 8=炮台(green,重复同名!)
	local u1, inv1 = make_helldiver("p1_e061", { 1, 2, 3, 4, 16, 5, 12, 12 })

	-- 10.1 锁 1 格：从第 4 自选格（索引 8）锁，前 4 个静态格绝不锁
	CM.apply_mods("k12_lock_slots=1")
	step_all(0.1)
	check(not inv1.stratagems[1].blocked and not inv1.stratagems[4].blocked, "E061 lock=1: static special slots never locked")
	check(not inv1.stratagems[5].blocked and not inv1.stratagems[7].blocked and inv1.stratagems[8].blocked == true, "E061 lock=1: only 4th player slot(idx 8) locked")

	-- 10.2 var_0_3 重复同名战备保护：槽 7(未锁, uses=2) 与 槽 8(已锁, uses=3) 同为 id=12
	inv1.stratagems[7].uses_left = 2
	inv1.stratagems[8].uses_left = 3
	InventoryComponent:command_master(u1, INV_MASTERS[u1], "throw_stratagem", 12)
	check(inv1.stratagems[7].uses_left == 1 and inv1.stratagems[8].uses_left == 3, "E061 var_0_3 guard: deducts unblocked slot 7, never blocked slot 8")
	check(inv1.stratagems[8].id == 12, "E061 var_0_3 guard: blocked slot id restored after throw")

	-- 10.2b 即使原函数抛错，被隐藏的 blocked slot id 也必还原
	local orig_t_cmd = InventoryComponent.command_master
	local saved_slots_ref = inv1.stratagems
	inv1.stratagems[7].cooldown_timer = 0
	inv1.stratagems[8].cooldown_timer = 0
	local old_sp = InventoryComponent.set_protected
	InventoryComponent.set_protected = function() error("boom_in_icm") end
	local ok_icm_err = pcall(InventoryComponent.command_master, InventoryComponent, u1, INV_MASTERS[u1], "throw_stratagem", 12)
	InventoryComponent.set_protected = old_sp
	check(ok_icm_err == false and saved_slots_ref[8].id == 12, "E061 var_0_3 guard: error restores blocked slot id")

	-- 锁 3 格：锁索引 6, 7, 8，保留索引 5
	CM.apply_mods("k12_lock_slots=3")
	step_all(0.1)
	check(not inv1.stratagems[5].blocked and inv1.stratagems[6].blocked == true and inv1.stratagems[7].blocked == true and inv1.stratagems[8].blocked == true, "E061 lock=3: locks player slots 2..4")

	-- 10.3 类别专精（仅红、不替换）：只放行红(idx 5) 与 静态豁免(idx 1..4)，锁蓝(6) 绿(7,8)
	CM.apply_mods("k12_spec=offensive;k12_spec_replace_on=false")
	step_all(0.1)
	check(not inv1.stratagems[1].blocked and not inv1.stratagems[5].blocked, "E061 spec=red: exempt & red unlocked")
	check(inv1.stratagems[6].blocked == true and inv1.stratagems[7].blocked == true and inv1.stratagems[8].blocked == true, "E061 spec=red: blue & green locked")

	-- 10.4 HUD 双销毁保护测试（复刻原版 hud.lua:3219-3226 漏置 nil Bug）
	_G._TEST_HUD_RESET()
	local hud_info = { gui_objects = { images = {}, rotated_images = {}, texts = {}, rects = {} } }
	local slot_test = { id = 12, blocked = false }
	Hud:draw_stratagem(hud_info, {}, {}, {}, slot_test, nil, nil, nil, nil, false, false, 12, 7)
	local dd0, dg0 = _G._TEST_HUD_DD()
	check(dd0 == 0 and dg0 == 0, "E061 HUD: normal frame causes 0 destroy_gui_objects")

	-- 边沿 false -> true：应触发 1 次 destroy_gui_objects，且连续 5 帧 0 次双销毁
	slot_test.blocked = true
	for _ = 1, 5 do
		Hud:draw_stratagem(hud_info, {}, {}, {}, slot_test, nil, nil, nil, nil, false, false, 12, 7)
	end
	local dd1, dg1 = _G._TEST_HUD_DD()
	check(dd1 == 0 and dg1 == 1, "E061 HUD: false->true triggers destroy_gui_objects once and 0 double-destroy over 5 frames")

	-- 边沿 true -> false -> true：各触发 1 次，仍 0 双销毁
	slot_test.blocked = false
	Hud:draw_stratagem(hud_info, {}, {}, {}, slot_test, nil, nil, nil, nil, false, false, 12, 7)
	Hud:draw_stratagem(hud_info, {}, {}, {}, slot_test, nil, nil, nil, nil, false, false, 12, 7)
	slot_test.blocked = true
	Hud:draw_stratagem(hud_info, {}, {}, {}, slot_test, nil, nil, nil, nil, false, false, 12, 7)
	Hud:draw_stratagem(hud_info, {}, {}, {}, slot_test, nil, nil, nil, nil, false, false, 12, 7)
	local dd2, dg2 = _G._TEST_HUD_DD()
	check(dd2 == 0 and dg2 == 3, "E061 HUD: true->false->true edges safe (dd=0, dg=3)")

	-- 10.5 非合规自动替换为随机同类（仅红 + 替换开）：不锁，且把蓝/绿槽替换成非重复、非豁免、非 DROP_BAN 的红战备
	CMD_LOG = {}
	CM.apply_mods("k12_spec=offensive;k12_spec_replace_on=true")
	step_all(0.5)
	check(not inv1.stratagems[6].blocked and not inv1.stratagems[7].blocked and not inv1.stratagems[8].blocked, "E061 replace: slots unblocked")
	local all_red_unique = true
	local seen_red = {}
	for i = 5, 8 do
		local sid = inv1.stratagems[i].id
		local sdef = LoadoutSettings.stratagems[sid]
		if not sdef or sdef.stratagem_type ~= "offensive" or C.is_strat_exempt(sdef) or C.STRAT_DROP_BAN[sdef.name] or seen_red[sid] then
			all_red_unique = false
		end
		seen_red[sid] = true
	end
	check(all_red_unique, "E061 replace: all 4 player slots replaced with distinct non-exempt offensive stratagems")
	check(inv1.stratagems[1].id == 1 and inv1.stratagems[4].id == 4, "E061 replace: static special slots untouched")

	-- 10.6 关掉 & play_blocked & 跨局清理：blocked 全部放回原值
	CM.apply_mods("k12_lock_slots=2")
	step_all(0.1)
	check(inv1.stratagems[7].blocked == true and inv1.stratagems[8].blocked == true, "E061: lock=2 applied")
	PLAY_BLOCKED = true
	step_all(0.1)
	check(inv1.stratagems[7].blocked == nil and inv1.stratagems[8].blocked == nil, "E061: play_blocked restores blocked to nil")
	PLAY_BLOCKED = false
	step_all(0.1)
	check(inv1.stratagems[7].blocked == true, "E061: re-enables when unblocked")
	C.reset_strat(true)
	check(inv1.stratagems[7].blocked == nil and inv1.stratagems[8].blocked == nil, "E061: reset_strat clears blocked")
	CM.apply_mods("reset")
	step_all(0.1)
	clear_entities()
end

-- ============================================================================
-- 测试 11：K12 E062 搓招长度（额外加长 / 与 301 打乱同开 / 两键极简 <=16 与 >16 退回 3 键 / 放回原版）
-- ============================================================================
do
	clear_entities()
	local orig_snap = {}
	for i, s in ipairs(LoadoutSettings.stratagems) do
		orig_snap[i] = { ref = s.combo, str = combo_str(s.combo), len = #s.combo }
	end

	local function check_prefix_free(combos_list)
		for i = 1, #combos_list do
			for j = i + 1, #combos_list do
				local a, b = combos_list[i], combos_list[j]
				local m = math.min(#a, #b)
				local same = true
				for k = 1, m do
					if a[k] ~= b[k] then same = false; break end
				end
				if same then return false end
			end
		end
		return true
	end

	-- 11.1 额外加长 +4 键（不改原表，互不为前缀）
	CM.apply_mods("k12_combo_mode=extra;k12_combo_extra=4")
	step_all(0.1)
	local all_ext = {}
	local ext_len_ok = true
	for i, s in ipairs(LoadoutSettings.stratagems) do
		if #s.combo < orig_snap[i].len + 4 or s.combo == orig_snap[i].ref then
			ext_len_ok = false
		end
		all_ext[#all_ext + 1] = s.combo
	end
	check(ext_len_ok, "E062 extra+4: all stratagems extended by >=4 with fresh tables")
	check(check_prefix_free(all_ext), "E062 extra+4: all 22 combos mutually prefix-free")

	-- 11.2 与 301 打乱同开再全关 -> 回到真正原版
	CM.apply_mods("strat_scramble=1;k12_combo_mode=extra;k12_combo_extra=3")
	step_all(0.1)
	local ext3_all = {}
	for _, s in ipairs(LoadoutSettings.stratagems) do ext3_all[#ext3_all + 1] = s.combo end
	check(check_prefix_free(ext3_all), "E062+301 scramble+extra: prefix-free")
	CM.apply_mods("reset")
	step_all(0.1)
	local all_restored = true
	for i, s in ipairs(LoadoutSettings.stratagems) do
		if combo_str(s.combo) ~= orig_snap[i].str then all_restored = false end
	end
	check(all_restored, "E062+301 reset: exact vanilla combos restored")

	-- 11.3 两键极简（1P 带 4 格 + 4 豁免 = 8 个 <= 16）：全 2 键互不重复，未带战备不动
	local u1 = make_helldiver("p1_two", { 1, 2, 3, 4, 5, 9, 12, 16 })
	CM.apply_mods("k12_combo_mode=two")
	step_all(0.1)
	local carried_set = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [9] = true, [12] = true, [16] = true }
	local two_seen = {}
	local two_ok, untouched_ok = true, true
	local two_count = 0
	for i, s in ipairs(LoadoutSettings.stratagems) do
		if carried_set[i] then
			if #s.combo ~= 2 then two_ok = false end
			local cs = combo_str(s.combo)
			if two_seen[cs] then two_ok = false end
			two_seen[cs] = true
			two_count = two_count + 1
		else
			if combo_str(s.combo) ~= orig_snap[i].str then untouched_ok = false end
		end
	end
	check(two_ok and two_count == 8, "E062 two (<=16): 8 distinct 2-key combos assigned")
	check(untouched_ok, "E062 two: uncarried stratagems untouched")

	-- 11.4 两键极简超过 16 个（多本地玩家合计 18 个不同战备）：2 键总数 <=16，溢出退回 3 键，18 个互不为前缀且无重复
	local u2 = make_helldiver("p2_two", { 6, 7, 8, 10 })
	local u3 = make_helldiver("p3_two", { 11, 13, 14, 15 })
	local u4 = make_helldiver("p4_two", { 17, 18 })
	step_all(0.1)
	local big_ids = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
	local big_combos = {}
	local cnt2, cnt3, bad_len = 0, 0, false
	for _, id in ipairs(big_ids) do
		local c = LoadoutSettings.stratagems[id].combo
		big_combos[#big_combos + 1] = c
		if #c == 2 then cnt2 = cnt2 + 1
		elseif #c == 3 then cnt3 = cnt3 + 1
		else bad_len = true end
	end
	check(not bad_len and cnt2 <= 16 and cnt3 > 0 and (cnt2 + cnt3 == 18), "E062 two (>16): 2-key<=16 + overflow 3-key total 18 (" .. cnt2 .. "+" .. cnt3 .. ")")
	check(check_prefix_free(big_combos), "E062 two (>16): all 18 assigned combos mutually prefix-free")

	-- 11.5 play_blocked 自动停回原版
	PLAY_BLOCKED = true
	step_all(0.1)
	local restored_pb = true
	for i, s in ipairs(LoadoutSettings.stratagems) do
		if combo_str(s.combo) ~= orig_snap[i].str then restored_pb = false end
	end
	check(restored_pb, "E062 play_blocked: combos restored to exact vanilla")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	step_all(0.1)
	clear_entities()
end

-- ============================================================================
-- 测试 12：K12 E063 开局/复活强制随机背包（6 种独立背包 / 每命一次 / 等待就绪 / 复活再给）
-- ============================================================================
do
	clear_entities()
	local VALID_BP = {
		["equipment/wep_ammo_backpack_01"] = 2,
		["equipment/equipment_jumppack_01"] = 60,
		["equipment/equipment_drone_defensive_backpack_01"] = 1,
		["equipment/equipment_drone_heal_backpack_01"] = 1,
		["equipment/equipment_shield_generator_pack_01"] = 0,
		["equipment/equipment_projected_shield_backpack_01"] = 0,
	}
	check(#C.K12_BACKPACK_POOL == 6, "E063: pool has exactly 6 independent backpacks")
	local pool_ok = true
	for _, bp in ipairs(C.K12_BACKPACK_POOL) do
		if VALID_BP[bp.path] == nil then pool_ok = false end
		if string.find(bp.path, "rpg_backpack", 1, true) or string.find(bp.path, "missile_launcher_backpack", 1, true) then
			pool_ok = false
		end
	end
	check(pool_ok, "E063: pool contains only 6 verified independent backpacks (no recoilless/commando)")

	local u1, inv1 = make_helldiver("p1_bp", { 1, 5 })
	-- 处于睡眠状态（落地动画中）时不发
	CHAR_MASTERS[u1].state.current_state = { name = "CharacterStateSleep" }
	CMD_LOG = {}
	CM.apply_mods("k12_force_pack_on=1")
	step_all(0.1)
	check(#CMD_LOG == 0, "E063: waits while CharacterStateSleep")

	-- 落地进入 Idle 后立刻发 1 次
	CHAR_MASTERS[u1].state.current_state = { name = "CharacterStateIdle" }
	step_all(0.1)
	check(#CMD_LOG == 1 and CMD_LOG[1].comp == "inventory" and CMD_LOG[1].cmd == "set_backpack", "E063: grants 1 backpack once ready")
	local d1 = CMD_LOG[1].data
	check(type(d1) == "table" and VALID_BP[d1.backpack_path] == d1.num_uses and d1.upgrade_value == 0, "E063: set_backpack payload matches path/num_uses/upgrade_value=0")

	-- 同一条命继续 tick（即使丢包）不重复给
	inv1.backpack = nil
	step_all(0.1)
	step_all(0.1)
	check(#CMD_LOG == 1, "E063: never re-grants within same life")

	-- 复活生成新单位（u2）后再给 1 次
	local u2 = make_helldiver("p1_respawn", { 1, 5 })
	step_all(0.1)
	check(#CMD_LOG == 2 and CMD_LOG[2].u == u2 and CMD_LOG[2].cmd == "set_backpack", "E063: grants again on respawned avatar")

	-- 同单位死亡再活也重给
	HEALTH_MASTERS[u1].state.is_dead = true
	step_all(0.1)
	HEALTH_MASTERS[u1].state.is_dead = false
	step_all(0.1)
	check(#CMD_LOG == 3 and CMD_LOG[3].u == u1, "E063: grants again after death->alive cycle")

	-- 关掉 / play_blocked 不发
	local u3 = make_helldiver("p3_off", { 1, 5 })
	PLAY_BLOCKED = true
	step_all(0.1)
	check(#CMD_LOG == 3, "E063: play_blocked suppresses force backpack")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	step_all(0.1)
	check(#CMD_LOG == 3, "E063: off suppresses force backpack")
	clear_entities()
end

-- ============================================================================
-- 测试 13：K12 E064 过载误砸自身（仅换位置、坐车取载具位置、死人/豁免不改、HUD 提示、抛错恢复）
-- ============================================================================
do
	clear_entities()
	local sc_inst = setmetatable({}, StratagemComponent)
	local owner = make_helldiver("p1_ovl", { 1, 16 }, nil, 42, 88)
	local dir_box = { x = 1, y = 0, z = 0 }

	local function make_beacon(strat_id, owner_u, bx, by, upg)
		local b = { _alive = true, x = bx, y = by, z = 0 }
		return b, {
			state = {
				has_been_thrown = true,
				idle_frames = 6,
				activation_time = 0.02,
				abort = false,
				stratagem_id = strat_id,
				upgrade_value = upg or 2,
				owner_unit = owner_u,
				thrown_direction = dir_box,
			},
		}
	end

	-- 13.1 命中过载（rand 固定返回 0.0 < 50%）：仅位置换为扔球者 (42, 88)，其他参数原样不变
	CM.apply_mods("k12_overload_pct=50")
	C._strat_rand_override = function() return 0.0 end
	_G._TEST_SC_CLEAR()
	local b1, ctx1 = make_beacon(16, owner, 100, 200, 2)
	sc_inst:update_masters({ [b1] = ctx1 }, 0.05)
	local sp_log, rpc_log = _G._TEST_SC_LOGS()
	check(#sp_log == 1 and #rpc_log == 1, "E064 hit: both spawn and rpc fired once")
	check(approx(sp_log[1].pos.x, 42) and approx(sp_log[1].pos.y, 88), "E064 hit: spawn pos redirected to owner (42,88)")
	check(approx(rpc_log[1].pos.x, 42) and approx(rpc_log[1].pos.y, 88), "E064 hit: rpc pos redirected to owner (42,88)")
	check(sp_log[1].peer_id == "peer_local" and sp_log[1].strat_id == 16 and sp_log[1].upg == 2 and sp_log[1].owner_unit == owner and approx(sp_log[1].dir.x, 1), "E064 hit: all non-pos args untouched")
	check(rawget(sc_inst, "spawn_stratagem_hellpod") == nil and rawget(sc_inst, "trigger_rpc_event") == nil, "E064 hit: no raw shadow left on instance")

	-- 检查 HUD 提示（通过 HellBoxBus._hud_providers.k12_overload）
	local prov = B._hud_providers and B._hud_providers.k12_overload
	local hud_lines = (type(prov) == "table" and type(prov.fn) == "function") and prov.fn(GAME_STATE, SIM_TIME) or nil
	check(type(hud_lines) == "table" and #hud_lines == 1 and hud_lines[1][1] == "战备过载：砸向自己！", "E064 hit: HUD shows '战备过载：砸向自己！'")
	local hud_expired = (type(prov) == "table" and type(prov.fn) == "function") and prov.fn(GAME_STATE, SIM_TIME + 4.0) or nil
	check(hud_expired == nil, "E064 hit: HUD expires after 3s")

	-- 13.2 扔球者坐车 -> 位置取载具位置 (77, 99)
	local veh = { _alive = true, x = 77, y = 99, z = 0 }
	CHAR_MASTERS[owner].state.current_seat_unit = veh
	_G._TEST_SC_CLEAR()
	local b2, ctx2 = make_beacon(16, owner, 100, 200, 1)
	sc_inst:update_masters({ [b2] = ctx2 }, 0.05)
	check(approx(sp_log[1].pos.x, 77) and approx(sp_log[1].pos.y, 99) and approx(rpc_log[1].pos.x, 77), "E064 seated: redirected to vehicle pos (77,99)")
	CHAR_MASTERS[owner].state.current_seat_unit = nil

	-- 13.3 豁免战备（增援 id=1）-> 不改位置
	_G._TEST_SC_CLEAR()
	local b3, ctx3 = make_beacon(1, owner, 100, 200, 0)
	sc_inst:update_masters({ [b3] = ctx3 }, 0.05)
	check(approx(sp_log[1].pos.x, 100) and approx(sp_log[1].pos.y, 200) and approx(rpc_log[1].pos.x, 100), "E064 exempt: reinforce never redirected")

	-- 13.4 扔球者已死或 owner_unit=nil -> 不改位置
	owner._alive = false
	_G._TEST_SC_CLEAR()
	local b4, ctx4 = make_beacon(16, owner, 100, 200, 0)
	sc_inst:update_masters({ [b4] = ctx4 }, 0.05)
	check(approx(sp_log[1].pos.x, 100) and approx(sp_log[1].pos.y, 200), "E064 dead owner: pos untouched")
	owner._alive = true
	_G._TEST_SC_CLEAR()
	local b5, ctx5 = make_beacon(16, nil, 100, 200, 0)
	sc_inst:update_masters({ [b5] = ctx5 }, 0.05)
	check(approx(sp_log[1].pos.x, 100) and approx(sp_log[1].pos.y, 200), "E064 nil owner: pos untouched")

	-- 13.5 掷骰未命中（rand = 0.99 >= 0.50）-> 不改位置
	C._strat_rand_override = function() return 0.99 end
	_G._TEST_SC_CLEAR()
	local b6, ctx6 = make_beacon(16, owner, 100, 200, 0)
	sc_inst:update_masters({ [b6] = ctx6 }, 0.05)
	check(approx(sp_log[1].pos.x, 100) and approx(rpc_log[1].pos.x, 100), "E064 miss: pos untouched")

	-- 13.5b 同帧双信标（A 命中、B 未命中）：仅 A 改位置，B 保持原位
	local rolls = { 0.0, 0.99 }
	local r_idx = 0
	C._strat_rand_override = function()
		r_idx = r_idx + 1
		return rolls[r_idx] or 0.99
	end
	_G._TEST_SC_CLEAR()
	local ba, ctxa = make_beacon(16, owner, 100, 200, 0)
	local bb, ctxb = make_beacon(19, owner, 300, 400, 0)
	sc_inst:update_masters({ [ba] = ctxa, [bb] = ctxb }, 0.05)
	local hit_cnt, miss_cnt = 0, 0
	for i = 1, #sp_log do
		if approx(sp_log[i].pos.x, 42) and approx(rpc_log[i].pos.x, 42) then
			hit_cnt = hit_cnt + 1
		elseif (approx(sp_log[i].pos.x, 100) or approx(sp_log[i].pos.x, 300)) and approx(sp_log[i].pos.x, rpc_log[i].pos.x) then
			miss_cnt = miss_cnt + 1
		end
	end
	check(#sp_log == 2 and #rpc_log == 2 and hit_cnt == 1 and miss_cnt == 1, "E064 dual-beacon same frame: 1 hit + 1 miss independent")

	-- 13.6 orig_um 抛错时方法必须恢复且不留影子
	C._strat_rand_override = function() return 0.0 end
	local b_err, ctx_err = make_beacon(16, owner, 100, 200, 0)
	ctx_err.state._force_err = true
	local ok_err = pcall(sc_inst.update_masters, sc_inst, { [b_err] = ctx_err }, 0.05)
	check(ok_err == false, "E064 error: original error rethrown")
	check(rawget(sc_inst, "spawn_stratagem_hellpod") == nil and rawget(sc_inst, "trigger_rpc_event") == nil, "E064 error: overrides cleanly restored")

	-- 13.7 play_blocked / 跨局清 HUD
	C.reset_strat(true)
	check(C._k12_overload_hud_until == 0, "E064 reset: HUD timer cleared")
	PLAY_BLOCKED = true
	_G._TEST_SC_CLEAR()
	local b7, ctx7 = make_beacon(16, owner, 100, 200, 0)
	sc_inst:update_masters({ [b7] = ctx7 }, 0.05)
	check(approx(sp_log[1].pos.x, 100), "E064 play_blocked: disabled")
	PLAY_BLOCKED = false
	C._strat_rand_override = nil
	CM.apply_mods("reset")
	step_all(0.5)
	clear_entities()
end

-- ============================================================================
-- 测试 14：stale() 检测控件层（游戏重载 LoadoutSettings.stratagems 后自动重套）
-- ============================================================================
do
	CM.apply_mods("k12_delay_mode=fixed;k12_delay_fixed=1.0")
	step_all(0.5)
	check(approx(LoadoutSettings.get_item("stratagems", "stratagem_airstrike").activation_time, 1.0), "T14: ctl active before reload")

	-- 模拟游戏重新加载 LoadoutSettings.stratagems 表
	LoadoutSettings.stratagems = build_vanilla_stratagems()
	check(approx(LoadoutSettings.get_item("stratagems", "stratagem_airstrike").activation_time, 2.0), "T14: freshly reloaded table has vanilla 2.0")

	-- 推进 >2s 触发 strat_params 的 WorldManager.update stale() 重套
	SIM_TIME = SIM_TIME + 3.0
	WorldManager.update(WorldManager, 0.05)
	check(approx(LoadoutSettings.get_item("stratagems", "stratagem_airstrike").activation_time, 1.0), "T14: stale() detects ctl layer and reapplies 1.0")

	CM.apply_mods("reset")
	step_all(0.5)
	check(approx(LoadoutSettings.get_item("stratagems", "stratagem_airstrike").activation_time, 2.0), "T14: reset restores vanilla")
end

-- ============================================================================
-- 测试 15：K13 晚到补装（PatrolManager / ThrowableComponent / StateGame / FlowCallbacks /
--          SpawnAreaEffectComponent / HomingComponent / HealthComponent / HellbombComponent）
-- ============================================================================
local PM_ALERT_LOG = {}
local SPAWN_LOCAL_LOG = {}
local SAFE_RING_LOG = {}
local SAE_CREATED = {}
do
	-- 给 StratagemComponent 补上 update_slaves 与 rpc_activate_stratagem（模拟原版 stratagem_component.lua:246,424）
	PatrolManager = {
		alert = function(self, pos, radius, unit)
			PM_ALERT_LOG[#PM_ALERT_LOG + 1] = { pos = pos, radius = radius, unit = unit }
		end,
	}
	StratagemComponent.patrol_manager = PatrolManager
	function StratagemComponent:update_slaves(entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			local info = st.stratagem_info or LoadoutSettings.stratagems[st.stratagem_id]
			if info then
				self.patrol_manager:alert(Unit.world_position(u, 0), info.patrol_alert_radius or 80)
			end
		end
	end
	function StratagemComponent:rpc_activate_stratagem(sender, pos, strat_id, upg, owner)
		local info = LoadoutSettings.get_upgraded_stratagem(strat_id, upg or 0)
		if info and info.patrol_alert_radius then
			self.patrol_manager:alert(pos, info.patrol_alert_radius)
		end
	end

	-- 假 ThrowableComponent（复刻 throwable_component.lua:87-96：has_been_thrown 且非 static 时写 position/dirty）
	ThrowableComponent = {
		update_masters = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				if st.has_been_thrown and not st.is_static then
					local p = Unit.world_position(u, 0)
					st.position = st.position or { x = 0, y = 0, z = 0 }
					st.position.x, st.position.y, st.position.z = p.x, p.y, p.z
					st.dirty = true
				end
			end
		end,
	}

	-- 假 StateGame（E068 spawn_local_player + E069 rpc_on_respawn）
	StateGame = {
		spawn_local_player = function(self, pos, player_index, pad_number)
			SPAWN_LOCAL_LOG[#SPAWN_LOCAL_LOG + 1] = {
				x = pos and pos.x, y = pos and pos.y, z = pos and pos.z,
				player_index = player_index, pad_number = pad_number,
			}
			return "slp_ok"
		end,
		rpc_on_respawn = function(self, sender, pos, owner_u, flare_u, indices)
			self.respawn_position = pos and { x = pos.x, y = pos.y, z = pos.z } or nil
			return "ror_ok"
		end,
	}

	-- 假 SpawnAreaEffectComponent + FlowCallbacks（E074 玩家雷霆毒云 vs 虫 Boss 毒池）
	SpawnAreaEffectComponent = {
		setup_master = function(self, unit, ctx, data)
			local cfg = LuaSettingsManager:get_settings_by_unit(unit)
			local fi = cfg and cfg.field_info or { time_until_end = 10 }
			ctx.state.time_until_end = fi.time_until_end
			SAE_CREATED[#SAE_CREATED + 1] = { unit = unit, state = ctx.state }
			return "sae_ok"
		end,
	}
	FlowCallbacks = {
		spawn_entity_on_position = function(args)
			local u = { _alive = true, _path = args.unit_path, _data = { settings_path = args.unit_path } }
			local ctx = { state = {} }
			SpawnAreaEffectComponent:setup_master(u, ctx, nil)
			return u, ctx.state
		end,
	}

	-- 假 HomingComponent（E073 轨道激光 better_gear 钩子验证）
	HomingComponent = {
		setup_master = function(self, unit, ctx, data)
			local st = ctx.state
			st.nearby_targets_callback = function(actors)
				-- 原版默认只保留 st.nearby_targets，不扫 objective_destroy_object
			end
			return "hc_sm_ok"
		end,
		update_masters = function(self, entities, dt)
			return "hc_um_ok"
		end,
	}

	-- 假 HealthComponent + HellbombComponent（E075 脆皮地狱火 better_gear 钩子验证）
	HealthComponent = {
		set_protected = function(self, tbl, k, v) tbl[k] = v end,
		on_damage_taken_master = function(self, unit, ctx, dmg)
			local st = ctx.state
			st.hitpoints_real = (st.hitpoints_real or 0) - dmg
			if st.hitpoints_real <= (st.constitution or 0) then
				st.is_dead = true
			end
		end,
	}
	HellbombComponent = {
		update_masters = function(self, entities, dt) return "hb_um_ok" end,
		update_slaves = function(self, entities, dt) return "hb_us_ok" end,
	}

	-- 拦截 CustomModifiersMod.safe_spawn_ring 供 E069 观测
	CM.safe_spawn_ring = function(state, pos, count, style, rmin, rmax)
		SAFE_RING_LOG[#SAFE_RING_LOG + 1] = {
			state = state, x = pos.x, y = pos.y, count = count, style = style, rmin = rmin, rmax = rmax,
		}
		return count
	end

	LOGS = {}
	step_all(0.05)
	check(StratagemComponent._hb_ctl_k13_sc_us == true and StratagemComponent._hb_ctl_k13_sc_rpc == true, "T15: K13 StratagemComponent alert guards late-hooked")
	check(PatrolManager._hb_ctl_k13_pm_alert == true, "T15: K13 PatrolManager.alert late-hooked")
	check(ThrowableComponent._hb_ctl_k13_tc_um == true, "T15: K13 ThrowableComponent.update_masters late-hooked")
	check(StateGame._hb_ctl_k13_sg_slp == true and StateGame._hb_ctl_k13_sg_ror == true, "T15: K13 StateGame respawn hooks late-hooked")
	check(FlowCallbacks._hb_ctl_k13_fc_spawn == true and SpawnAreaEffectComponent._hb_ctl_k13_sae_sm == true, "T15: K13 FlowCallbacks & SpawnAreaEffectComponent late-hooked")
	check(HomingComponent._hb_bg_orbital_obj == true and HomingComponent._hb_bg_orbital_steer == true, "T15: better_gear orbital hooks installed even when BG off")
	check(HealthComponent._hb_bg_hb_dmg == true and HellbombComponent._hb_bg_hb_arm == true, "T15: better_gear hellbomb hooks installed even when BG off")

	local prev_n = #LOGS
	step_all(0.05)
	check(#LOGS == prev_n, "T15: idempotent K13 hook installs write no duplicate logs")
end

-- ============================================================================
-- 测试 16：K13 E065 信标惊动半径（0 半径拦广播 / 非 nil / 诱饵与撤离与 unlock_wall 不受影响 / 还原）
-- ============================================================================
do
	local air = LoadoutSettings.get_item("stratagems", "stratagem_airstrike") -- 原版 nil
	local resup = LoadoutSettings.get_item("stratagems", "stratagem_resupply") -- 原版 80
	local uav = LoadoutSettings.get_item("stratagems", "stratagem_uav_drone") -- 原版 0
	local dist = LoadoutSettings.get_item("stratagems", "stratagem_distractor") -- 诱饵 80
	local reinf = LoadoutSettings.get_item("stratagems", "stratagem_reinforce") -- 豁免 80
	local hb = LoadoutSettings.get_item("stratagems", "stratagem_hellbomb") -- 豁免 160

	-- 16.1 设为 0（静音隐形信标）
	CM.apply_mods("k13_alert_radius=0")
	step_all(0.5)
	check(air.patrol_alert_radius == 0 and type(air.patrol_alert_radius) == "number", "E065 r=0: offensive airstrike set to numeric 0 (not nil)")
	check(resup.patrol_alert_radius == 0 and uav.patrol_alert_radius == 0, "E065 r=0: supply/uav set to 0")
	check(dist.patrol_alert_radius == 80, "E065 r=0: distractor beacon untouched (80)")
	check(reinf.patrol_alert_radius == 80 and hb.patrol_alert_radius == 160, "E065 r=0: exempt special untouched")

	-- 信标来源 update_slaves 与 rpc_activate_stratagem 的 0 半径警报必须被拦
	PM_ALERT_LOG = {}
	local b_air = { _alive = true, x = 10, y = 20, z = 0 }
	StratagemComponent:update_slaves({ [b_air] = { state = { stratagem_id = 16, stratagem_info = air } } }, 0.05)
	StratagemComponent:rpc_activate_stratagem("peer1", { x = 10, y = 20, z = 0 }, 5, 0, nil)
	check(#PM_ALERT_LOG == 0, "E065 r=0: StratagemComponent update_slaves & rpc_activate_stratagem blocked (no broadcast)")

	-- 诱饵(125)、撤离信标(1000)、以及原版 unlock_wall(0 半径非信标来源) 均不受影响
	local decoy_u = { _alive = true }
	PatrolManager:alert({ x = 1, y = 2, z = 0 }, 125, decoy_u)
	PatrolManager:alert({ x = 3, y = 4, z = 0 }, 1000)
	PatrolManager:alert({ x = 5, y = 6, z = 0 }, 0) -- 模拟 unlock_wall 非信标 0 半径
	check(#PM_ALERT_LOG == 3 and PM_ALERT_LOG[1].radius == 125 and PM_ALERT_LOG[2].radius == 1000 and PM_ALERT_LOG[3].radius == 0,
		"E065 r=0: distractor(125), extract(1000), non-beacon unlock_wall(0) all pass untouched")

	-- 诱饵投放球本身在 update_slaves 传 80 (>0) 也正常通过
	PM_ALERT_LOG = {}
	StratagemComponent:update_slaves({ [b_air] = { state = { stratagem_id = 23, stratagem_info = dist } } }, 0.05)
	check(#PM_ALERT_LOG == 1 and PM_ALERT_LOG[1].radius == 80, "E065 r=0: distractor flare (radius=80) still alerts")

	-- 16.2 调大到 120 后关掉回默认 80：原版 nil 恢复为 nil、0 恢复为 0、80 恢复为 80
	CM.apply_mods("k13_alert_radius=120")
	step_all(0.5)
	check(air.patrol_alert_radius == 120 and resup.patrol_alert_radius == 120 and dist.patrol_alert_radius == 80, "E065 r=120: non-exempt=120, distractor stays 80")

	-- 16.3 play_blocked 时自动停回原版并放行信标警报
	CM.apply_mods("k13_alert_radius=0")
	step_all(0.5)
	PLAY_BLOCKED = true
	step_all(0.5)
	check(air.patrol_alert_radius == nil and resup.patrol_alert_radius == 80, "E065 play_blocked: restores vanilla patrol_alert_radius")
	PM_ALERT_LOG = {}
	StratagemComponent:update_slaves({ [b_air] = { state = { stratagem_id = 16, stratagem_info = air } } }, 0.05)
	check(#PM_ALERT_LOG == 1 and PM_ALERT_LOG[1].radius == 80, "E065 play_blocked: beacon alert unblocked")
	PLAY_BLOCKED = false

	CM.apply_mods("reset")
	step_all(0.5)
	check(air.patrol_alert_radius == nil and resup.patrol_alert_radius == 80 and uav.patrol_alert_radius == 0, "E065 reset: offensive back to nil, resupply=80, uav=0")
end

-- ============================================================================
-- 测试 17：K13 E066 战备球粘附移动目标（粘敌 / 粘载具 / idle_frames>=6 / 宿主死停原地 / 防坐车自粘 / 不粘手雷与豁免）
-- ============================================================================
do
	clear_entities()
	local owner = make_helldiver("p1_stick", { 1, 16 }, nil, 0, 0)
	local enemy_u = { _alive = true, x = 20, y = 30, z = 0, _settings = { unit_radius = 1.0 } }
	ENEMY_MASTERS[enemy_u] = { state = {} }
	HEALTH_MASTERS[enemy_u] = { state = { hitpoints_real = 500, is_dead = false } }

	local veh_u = { _alive = true, x = 50, y = 60, z = 0, _settings = { unit_radius = 2.0 } }
	VEH_MASTERS[veh_u] = { state = {} }
	HEALTH_MASTERS[veh_u] = { state = { hitpoints_real = 2000, is_dead = false } }

	-- 17.1 enemy 模式：球飞近敌人立即粘附，销毁 g_grenade actor，is_static 保持 false，idle_frames=6
	CM.apply_mods("k13_stick_mode=enemy")
	local flare1 = { _alive = true, x = 20.5, y = 30.2, z = 0.6, _actors = { g_grenade = { _ok = true } } }
	local throw1 = { has_been_thrown = true, is_static = false, position = { x = 20.5, y = 30.2, z = 0.6 }, dirty = false }
	local strat1 = {
		has_been_thrown = true, has_been_enabled = false, abort = false, idle_frames = 0,
		activation_time = 0.1, stratagem_id = 16, upgrade_value = 0, owner_unit = owner,
		previous_position = { x = 0, y = 0, z = 0 }, thrown_direction = { x = 1, y = 0, z = 0 },
	}
	STRAT_MASTERS[flare1] = { state = strat1 }

	DESTROYED_ACTORS = {}
	TELEPORT_LOG = {}
	ThrowableComponent:update_masters({ [flare1] = { state = throw1 } }, 0.05)
	check(C._k13_stuck[flare1] ~= nil and C._k13_stuck[flare1].target == enemy_u, "E066: flare stuck onto nearby enemy")
	check(#DESTROYED_ACTORS == 1 and DESTROYED_ACTORS[1].name == "g_grenade" and flare1._actors.g_grenade == nil, "E066: g_grenade actor destroyed")
	check(throw1.is_static == false and throw1.dirty == true, "E066: keeps is_static=false & marks dirty for network sync")
	check(strat1.idle_frames == 6, "E066: sets idle_frames=6 on stick")

	-- 17.2 敌人高速移动：球每帧跟随，StratagemComponent.update_masters 保持 idle_frames>=6 并在敌人最新位置激活
	enemy_u.x, enemy_u.y = 35, 45
	ThrowableComponent:update_masters({ [flare1] = { state = throw1 } }, 0.05)
	check(approx(flare1.x, 35 + C._k13_stuck[flare1].ox) and approx(throw1.position.x, flare1.x), "E066: flare teleports & syncs position to moving enemy")

	-- 模拟原版 StratagemComponent.update_masters 里的距离位移检测，确认不会清零 idle_frames
	local sc_inst = setmetatable({}, StratagemComponent)
	_G._TEST_SC_CLEAR()
	strat1.activation_time = 0.02
	sc_inst:update_masters({ [flare1] = { state = strat1 } }, 0.05)
	local sp_log = _G._TEST_SC_LOGS()
	check(strat1.idle_frames >= 6, "E066: idle_frames stays >= 6 while moving")
	check(#sp_log == 1 and approx(sp_log[1].pos.x, 35 + (flare1.x - 35)), "E066: activates at enemy's latest moved position")

	-- 17.3 宿主死亡 -> 解除粘附，球停在死亡原地不再跟随
	local flare2 = { _alive = true, x = 35.1, y = 45.1, z = 0.5, _actors = { g_grenade = true } }
	local throw2 = { has_been_thrown = true, is_static = false, position = { x = 35.1, y = 45.1, z = 0.5 } }
	local strat2 = { has_been_thrown = true, has_been_enabled = false, abort = false, idle_frames = 0, activation_time = 2, stratagem_id = 16, owner_unit = owner, previous_position = { x = 0, y = 0, z = 0 } }
	STRAT_MASTERS[flare2] = { state = strat2 }
	ThrowableComponent:update_masters({ [flare2] = { state = throw2 } }, 0.05)
	check(C._k13_stuck[flare2] ~= nil, "E066: flare2 stuck before host death")
	local dead_x, dead_y = flare2.x, flare2.y
	HEALTH_MASTERS[enemy_u].state.is_dead = true
	enemy_u.x, enemy_u.y = 99, 99
	ThrowableComponent:update_masters({ [flare2] = { state = throw2 } }, 0.05)
	check(C._k13_stuck[flare2] == nil and approx(flare2.x, dead_x) and approx(flare2.y, dead_y), "E066: dead host releases flare in place")

	-- 17.4 enemy 模式不粘载具；enemy_vehicle 模式粘载具；坐车扔球前 0.35s 不自粘座驾
	local flare3 = { _alive = true, x = 50.5, y = 60.5, z = 0.5, _actors = { g_grenade = true } }
	local throw3 = { has_been_thrown = true, is_static = false, position = { x = 50.5, y = 60.5, z = 0.5 } }
	local strat3 = { has_been_thrown = true, has_been_enabled = false, abort = false, idle_frames = 0, activation_time = 2, stratagem_id = 16, owner_unit = owner, previous_position = { x = 0, y = 0, z = 0 } }
	STRAT_MASTERS[flare3] = { state = strat3 }
	ThrowableComponent:update_masters({ [flare3] = { state = throw3 } }, 0.05)
	check(C._k13_stuck[flare3] == nil, "E066 enemy-only: does not stick to vehicle")

	-- 玩家正坐在这辆车里扔出新球 -> 不自粘座驾
	CM.apply_mods("k13_stick_mode=enemy_vehicle")
	CHAR_MASTERS[owner].state.current_seat_unit = veh_u
	local flare3s = { _alive = true, x = 50.5, y = 60.5, z = 0.5, _actors = { g_grenade = true } }
	local throw3s = { has_been_thrown = true, is_static = false, position = { x = 50.5, y = 60.5, z = 0.5 } }
	local strat3s = { has_been_thrown = true, has_been_enabled = false, abort = false, idle_frames = 0, activation_time = 2, stratagem_id = 16, owner_unit = owner, previous_position = { x = 0, y = 0, z = 0 } }
	STRAT_MASTERS[flare3s] = { state = strat3s }
	ThrowableComponent:update_masters({ [flare3s] = { state = throw3s } }, 0.05)
	check(C._k13_stuck[flare3s] == nil, "E066 seated guard: does not self-stick to own vehicle")

	-- 下车（非座驾）的新球可以粘载具
	CHAR_MASTERS[owner].state.current_seat_unit = nil
	local flare4 = { _alive = true, x = 50.5, y = 60.5, z = 0.5, _actors = { g_grenade = true } }
	local throw4 = { has_been_thrown = true, is_static = false, position = { x = 50.5, y = 60.5, z = 0.5 } }
	local strat4 = { has_been_thrown = true, has_been_enabled = false, abort = false, idle_frames = 0, activation_time = 2, stratagem_id = 16, owner_unit = owner, previous_position = { x = 0, y = 0, z = 0 } }
	STRAT_MASTERS[flare4] = { state = strat4 }
	ThrowableComponent:update_masters({ [flare4] = { state = throw4 } }, 0.05)
	check(C._k13_stuck[flare4] ~= nil and C._k13_stuck[flare4].target == veh_u, "E066 enemy_vehicle: sticks to vehicle")

	-- 17.5 普通手雷（无 stratagem 组件）与豁免战备（增援 id=1）不粘附
	local gren = { _alive = true, x = 50.2, y = 60.2, z = 0.5, _actors = { g_grenade = true } }
	local throw_g = { has_been_thrown = true, is_static = false, position = { x = 50.2, y = 60.2, z = 0.5 } }
	local flare_reinf = { _alive = true, x = 50.2, y = 60.2, z = 0.5, _actors = { g_grenade = true } }
	local throw_r = { has_been_thrown = true, is_static = false, position = { x = 50.2, y = 60.2, z = 0.5 } }
	STRAT_MASTERS[flare_reinf] = { state = { has_been_thrown = true, has_been_enabled = false, abort = false, idle_frames = 0, activation_time = 2, stratagem_id = 1, owner_unit = owner } }
	ThrowableComponent:update_masters({ [gren] = { state = throw_g }, [flare_reinf] = { state = throw_r } }, 0.05)
	check(C._k13_stuck[gren] == nil and C._k13_stuck[flare_reinf] == nil, "E066: grenade & exempt reinforce never stick")

	C.reset_strat(true)
	check(next(C._k13_stuck) == nil, "E066: reset_strat clears stuck map")
	CM.apply_mods("reset")
	clear_entities()
end

-- ============================================================================
-- 测试 18：K13 E067 盲盒空投（池排豁免与 DROP_BAN / upgrade_value=0 / 主端 state 同步 / 盲盒+过载联动）
-- ============================================================================
do
	clear_entities()
	local owner = make_helldiver("p1_blind", { 1, 16 }, nil, 44, 55)
	local sc_inst = setmetatable({}, StratagemComponent)

	-- 18.1 盲盒池严格不含 special 豁免与 DROP_BAN
	local pool = C._k13_blind_pool(16)
	check(#pool >= 10, "E067: blind pool populated (" .. #pool .. ")")
	local pool_clean = true
	for _, sid in ipairs(pool) do
		local def = LoadoutSettings.stratagems[sid]
		if not def or C.is_strat_exempt(def) or C.STRAT_DROP_BAN[def.name] or sid == 16 then
			pool_clean = false
		end
	end
	check(pool_clean, "E067: blind pool excludes exempt special, DROP_BAN, and self")

	-- 18.2 100% 盲盒替换：连测 30 次全部合法、upgrade_value=0、spawn 与 rpc 与 state.stratagem_id 一致
	CM.apply_mods("k13_blind_pct=100")
	local all_blind_ok = true
	for k = 1, 30 do
		_G._TEST_SC_CLEAR()
		local b = { _alive = true, x = 100, y = 200, z = 0 }
		local st = {
			has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false,
			stratagem_id = 16, upgrade_value = 2, owner_unit = owner, thrown_direction = { x = 0, y = 1, z = 0 },
		}
		sc_inst:update_masters({ [b] = { state = st } }, 0.05)
		local sp_log, rpc_log = _G._TEST_SC_LOGS()
		if #sp_log ~= 1 or #rpc_log ~= 1 then all_blind_ok = false end
		local nid = sp_log[1].strat_id
		local ndef = LoadoutSettings.stratagems[nid]
		if nid == 16 or not ndef or C.is_strat_exempt(ndef) or C.STRAT_DROP_BAN[ndef.name]
			or sp_log[1].upg ~= 0 or rpc_log[1].strat_id ~= nid or rpc_log[1].upg ~= 0
			or st.stratagem_id ~= nid or st.upgrade_value ~= 0 or st.stratagem_info ~= ndef then
			all_blind_ok = false
		end
	end
	check(all_blind_ok, "E067 100%: 30 trials all replaced with legal id, upg=0, state/spawn/rpc in sync")

	-- 18.3 豁免战备（增援 id=1 / 地狱火 id=2）绝不进盲盒
	_G._TEST_SC_CLEAR()
	local br = { _alive = true, x = 10, y = 20, z = 0 }
	local str = { has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false, stratagem_id = 2, upgrade_value = 1, owner_unit = owner, thrown_direction = { x = 1, y = 0, z = 0 } }
	sc_inst:update_masters({ [br] = { state = str } }, 0.05)
	local sp_log, rpc_log = _G._TEST_SC_LOGS()
	check(sp_log[1].strat_id == 2 and sp_log[1].upg == 1 and rpc_log[1].strat_id == 2, "E067 exempt: hellbomb untouched by blind box")

	-- 18.4 盲盒(100%) + 过载(50%) 同帧同时命中：spawn 与 rpc 同时拿到新 id + upg=0 + 投掷者坐标 (44, 55)
	CM.apply_mods("k13_blind_pct=100;k12_overload_pct=50")
	C._strat_rand_override = function() return 0.0 end
	_G._TEST_SC_CLEAR()
	local bc = { _alive = true, x = 100, y = 200, z = 0 }
	local stc = { has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false, stratagem_id = 16, upgrade_value = 2, owner_unit = owner, thrown_direction = { x = 1, y = 0, z = 0 } }
	sc_inst:update_masters({ [bc] = { state = stc } }, 0.05)
	check(sp_log[1].strat_id ~= 16 and sp_log[1].upg == 0 and approx(sp_log[1].pos.x, 44) and approx(sp_log[1].pos.y, 55), "E067+E064: spawn got new id, upg=0, owner pos")
	check(rpc_log[1].strat_id == sp_log[1].strat_id and rpc_log[1].upg == 0 and approx(rpc_log[1].pos.x, 44) and approx(rpc_log[1].pos.y, 55), "E067+E064: rpc matched updated eff_id and redirected pos")

	C._strat_rand_override = nil
	CM.apply_mods("reset")
	clear_entities()
end

-- ============================================================================
-- 测试 19：K13 E068 增援仓制导（unit_radius 排序 / IFV 胜步兵 / 消除随机偏移 / 首降保护 / 屏幕外回退）
-- ============================================================================
do
	clear_entities()
	-- 构造各体型敌人：小兵(rad 0.4, hp 250)、生化 IFV(rad 2.0, hp 160, armor 2250)、坦克虫(rad 2.0, hp 3500, armor 1500)、圈外 Boss(rad 4.0)
	local e_small = { _alive = true, x = 101, y = 100, z = 0, _settings = { unit_radius = 0.4, health_info = { health = 250, armor_max = 30 } } }
	local e_ifv = { _alive = true, x = 104, y = 100, z = 0, _settings = { unit_radius = 2.0, health_info = { health = 160, armor_max = 2250 } } }
	local e_tank = { _alive = true, x = 106, y = 102, z = 0, _settings = { unit_radius = 2.0, health_info = { health = 3500, armor_max = 1500 } } }
	local e_boss_far = { _alive = true, x = 120, y = 100, z = 0, _settings = { unit_radius = 4.0, health_info = { health = 10000, armor_max = 2000 } } }
	ENEMY_SLAVES[e_small] = { state = {} }
	ENEMY_SLAVES[e_ifv] = { state = {} }
	ENEMY_SLAVES[e_tank] = { state = {} }
	ENEMY_SLAVES[e_boss_far] = { state = {} }
	HEALTH_SLAVES[e_small] = { state = { is_dead = false } }
	HEALTH_SLAVES[e_ifv] = { state = { is_dead = false } }
	HEALTH_SLAVES[e_tank] = { state = { is_dead = false } }
	HEALTH_SLAVES[e_boss_far] = { state = { is_dead = false } }

	local sg_inst = setmetatable({
		is_server = true,
		entity_manager = GAME_STATE.entity_manager,
		respawn_position = { x = 100, y = 100, z = 0 },
		players = { [1] = { is_first_spawn = false }, [2] = { is_first_spawn = true } },
	}, { __index = StateGame })

	CM.apply_mods("k13_guide_radius=10")

	-- 19.1 半径 10m 内同时有小兵/IFV/坦克虫，圈外有 Boss：应选坦克虫(rad 2.0, tough 3500 > IFV 2250)
	SPAWN_LOCAL_LOG = {}
	sg_inst:spawn_local_player({ x = 103, y = 102, z = 0 }, 1, 1) -- 模拟原版带 3.6m 随机偏移
	check(#SPAWN_LOCAL_LOG == 1 and approx(SPAWN_LOCAL_LOG[1].x, 106) and approx(SPAWN_LOCAL_LOG[1].y, 102), "E068: guides to biggest+toughest enemy in radius (tank, ignores out-of-range boss)")

	-- 19.2 坦克虫死了 -> 选生化 IFV（rad 2.0 尽管 hp 只有 160，仍胜小兵 rad 0.4 hp 250！）
	HEALTH_SLAVES[e_tank].state.is_dead = true
	SPAWN_LOCAL_LOG = {}
	sg_inst:spawn_local_player({ x = 102, y = 100, z = 0 }, 1, 1)
	check(approx(SPAWN_LOCAL_LOG[1].x, 104) and approx(SPAWN_LOCAL_LOG[1].y, 100), "E068: skips dead tank & picks IFV (unit_radius=2) over soldier (hp=250)")

	-- 19.3 首次开局空降（is_first_spawn=true）绝不制导
	SPAWN_LOCAL_LOG = {}
	sg_inst:spawn_local_player({ x = 101, y = 100, z = 0 }, 2, 1)
	check(approx(SPAWN_LOCAL_LOG[1].x, 101) and approx(SPAWN_LOCAL_LOG[1].y, 100), "E068: first spawn never guided")

	-- 19.4 屏幕外回退（传入 pos 离 respawn_position > 10m）：改以 pos 为圆心，不拉回屏幕外
	SPAWN_LOCAL_LOG = {}
	sg_inst:spawn_local_player({ x = 200, y = 200, z = 0 }, 1, 1)
	check(approx(SPAWN_LOCAL_LOG[1].x, 200) and approx(SPAWN_LOCAL_LOG[1].y, 200), "E068: screen-fallback pos uses pos as search center")

	-- 19.5 play_blocked / 关掉时不改坐标
	PLAY_BLOCKED = true
	SPAWN_LOCAL_LOG = {}
	sg_inst:spawn_local_player({ x = 102, y = 100, z = 0 }, 1, 1)
	check(approx(SPAWN_LOCAL_LOG[1].x, 102), "E068: play_blocked disables guidance")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	clear_entities()
end

-- ============================================================================
-- 测试 20：K13 E069 增援落地招怪（房主每次增援只入队 1 次 / 延迟刷怪 / 客机不刷 / 跨局清队列）
-- ============================================================================
do
	clear_entities()
	GAME_STATE.is_server = true
	setmetatable(GAME_STATE, { __index = StateGame })

	CM.apply_mods("k13_summon_n=4;k13_summon_delay=3")
	SAFE_RING_LOG = {}

	-- 20.1 房主收到 1 次 rpc_on_respawn（3 人同时复活）：只入队 1 条，延迟 3s 后刷 4 只
	GAME_STATE:rpc_on_respawn("peer2", { x = 55, y = 66, z = 0 }, nil, nil, { 1, 2, 3 })
	check(#C._k13_summon_q == 1, "E069 host: 3-player reinforce queues exactly 1 wave")
	step_all(2.0)
	check(#SAFE_RING_LOG == 0, "E069 host: does not spawn before delay (2s < 3s)")
	step_all(1.1)
	check(#SAFE_RING_LOG == 1 and SAFE_RING_LOG[1].count == 4 and approx(SAFE_RING_LOG[1].x, 55) and approx(SAFE_RING_LOG[1].y, 66) and SAFE_RING_LOG[1].style == "rush",
		"E069 host: spawns 4 rush enemies at (55,66) after 3s delay")

	-- 20.2 客机（is_server=false）不入队不刷怪
	GAME_STATE.is_server = false
	SAFE_RING_LOG = {}
	GAME_STATE:rpc_on_respawn("peer1", { x = 10, y = 20, z = 0 }, nil, nil, { 1 })
	check(#C._k13_summon_q == 0, "E069 client: non-host does not queue summon")
	GAME_STATE.is_server = true

	-- 20.3 跨局 reset_strat 清空队列，不再触发
	GAME_STATE:rpc_on_respawn("peer2", { x = 77, y = 88, z = 0 }, nil, nil, { 2 })
	check(#C._k13_summon_q == 1, "E069: queued before reset")
	C.reset_strat(true)
	step_all(5.0)
	check(#SAFE_RING_LOG == 0 and #C._k13_summon_q == 0, "E069: reset_strat clears pending summon queue")

	setmetatable(GAME_STATE, nil)
	CM.apply_mods("reset")
	clear_entities()
end

-- ============================================================================
-- 测试 21：K13 E070 进攻战备余震（余震次数=N / 不再生余震 / 不重掷盲盒过载 / 保留方向 / 死人 owner 置 nil / 仅红 / 跨局清）
-- ============================================================================
do
	clear_entities()
	local owner = make_helldiver("p1_aft", { 1, 16, 5 }, nil, 11, 22)
	local sc_inst = setmetatable({}, StratagemComponent)
	GAME_STATE.entity_manager.components.stratagem = sc_inst

	CM.apply_mods("k13_aftershock_n=2;k13_aftershock_delay=4")
	_G._TEST_SC_CLEAR()
	local dir_orig = { x = 0.6, y = 0.8, z = 0 }
	local b_red = { _alive = true, x = 80, y = 90, z = 0 }
	local st_red = {
		has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false,
		stratagem_id = 16, upgrade_value = 2, owner_unit = owner, thrown_direction = dir_orig,
	}
	sc_inst:update_masters({ [b_red] = { state = st_red } }, 0.05)
	-- 模拟信标激活后原表被篡改/销毁
	dir_orig.x, dir_orig.y = 0, 0
	b_red._alive = false

	local sp_log, rpc_log = _G._TEST_SC_LOGS()
	check(#sp_log == 1 and #C._k13_aftershock_q == 1, "E070: offensive airstrike queues aftershock (remaining=2)")

	-- 期间同时打开 100% 盲盒与 50% 过载，验证余震绝不重掷盲盒与过载
	CM.apply_mods("k13_aftershock_n=2;k13_aftershock_delay=4;k13_blind_pct=100;k12_overload_pct=50")
	C._strat_rand_override = function() return 0.0 end

	-- 推进 3s：未到 4s 不触发
	step_all(3.0)
	check(#sp_log == 1, "E070: waits until 4s delay")

	-- 再推进 1.1s：第 1 次余震触发，坐标 (80,90) 不被过载挪到 (11,22)、id=16 不被盲盒换掉、dir 仍为缓存的 (0.6, 0.8)
	step_all(1.1)
	check(#sp_log == 2 and #rpc_log == 2, "E070: 1st aftershock fires spawn + rpc pair")
	check(sp_log[2].strat_id == 16 and sp_log[2].upg == 2 and approx(sp_log[2].pos.x, 80) and approx(sp_log[2].pos.y, 90), "E070: 1st aftershock keeps original id/upg/pos (no blind/overload)")
	check(approx(sp_log[2].dir.x, 0.6) and approx(sp_log[2].dir.y, 0.8), "E070: 1st aftershock preserves cached thrown_direction")
	check(C._k13_in_aftershock == false and #C._k13_aftershock_q == 1 and C._k13_aftershock_q[1].remaining == 1, "E070: aftershock does not spawn nested aftershock")
	local aft_prov = B._hud_providers and B._hud_providers.k13_aftershock
	local aft_hud = (type(aft_prov) == "table" and type(aft_prov.fn) == "function") and aft_prov.fn(GAME_STATE, SIM_TIME) or nil
	check(type(aft_hud) == "table" and #aft_hud == 1 and aft_hud[1][1] == "战备余震：二次打击！", "E070: HUD shows aftershock banner")

	-- 投掷者阵亡后触发第 2 次余震：safe_owner 置 nil 防死句柄报错
	owner._alive = false
	step_all(4.1)
	check(#sp_log == 3 and #rpc_log == 3 and sp_log[3].owner_unit == nil and rpc_log[3].owner_unit == nil, "E070: 2nd aftershock fires with safe nil owner when thrower dead")
	check(#C._k13_aftershock_q == 0, "E070: queue empty after 2 aftershocks")

	-- 再推进 10s：绝不再生第 3 次
	step_all(10.0)
	check(#sp_log == 3, "E070: exactly N=2 aftershocks total, never cascades")

	-- 非红色（蓝色补给 id=5）与黄色豁免（地狱火 id=2）不入队余震
	CM.apply_mods("k13_aftershock_n=2;k13_aftershock_delay=4")
	_G._TEST_SC_CLEAR()
	local b_blue = { _alive = true, x = 10, y = 10, z = 0 }
	local st_blue = { has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false, stratagem_id = 5, upgrade_value = 0, owner_unit = nil, thrown_direction = { x = 1, y = 0, z = 0 } }
	local b_hb = { _alive = true, x = 10, y = 10, z = 0 }
	local st_hb = { has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false, stratagem_id = 2, upgrade_value = 0, owner_unit = nil, thrown_direction = { x = 1, y = 0, z = 0 } }
	sc_inst:update_masters({ [b_blue] = { state = st_blue }, [b_hb] = { state = st_hb } }, 0.05)
	check(#C._k13_aftershock_q == 0, "E070: supply & special stratagems never trigger aftershock")

	-- 跨局清队列
	local b_red2 = { _alive = true, x = 5, y = 5, z = 0 }
	local st_red2 = { has_been_thrown = true, idle_frames = 6, activation_time = 0.02, abort = false, stratagem_id = 16, upgrade_value = 0, owner_unit = nil, thrown_direction = { x = 1, y = 0, z = 0 } }
	sc_inst:update_masters({ [b_red2] = { state = st_red2 } }, 0.05)
	check(#C._k13_aftershock_q == 1, "E070: queued before reset")
	C.reset_strat(true)
	check(#C._k13_aftershock_q == 0, "E070: reset_strat clears aftershock queue")

	GAME_STATE.entity_manager.components.stratagem = nil
	C._strat_rand_override = nil
	CM.apply_mods("reset")
	clear_entities()
end

-- ============================================================================
-- 测试 22：K13 E071 空袭加倍（6 单位表层 / 负 length_start 不被截 0 / close_air 导弹克隆 / 3.0x 全不超 15s）
-- ============================================================================
do
	local orig_cas_base = UNIT_BASE["gameobjects/close_air_support_01"].spawn_unit_info
	local orig_cas_mk3 = UNIT_MOD["gameobjects/close_air_support_01"][2].spawn_unit_info

	CM.apply_mods("k13_airstrike_mult=3.0")
	step_all(0.5)

	local a1_b = UNIT_BASE["gameobjects/airstrike_01"].airstrike_info
	local a1_u = UNIT_MOD["gameobjects/airstrike_01"][1].airstrike_info
	check(a1_b.num_bombs == 12 and approx(a1_b.bomb_area_length, 45), "E071 3x: airstrike_01 base 4->12, len 15->45")
	check(a1_u.num_bombs == 24 and (a1_u.time_until_bombs + a1_u.num_bombs * a1_u.time_between_bombs_max) < 15, "E071 3x: airstrike_01 Mk2 8->24 & time < 15s")

	local db = UNIT_BASE["gameobjects/dive_bomb_01"].airstrike_info
	check(db.num_bombs == 3 and approx(db.bomb_area_length, 3), "E071 3x: dive_bomb_01 1->3 bombs")

	local np_b = UNIT_BASE["gameobjects/napalmstrike_01"].airstrike_info
	local np_u = UNIT_MOD["gameobjects/napalmstrike_01"][2].airstrike_info
	check(np_b.num_bombs == 12 and np_u.num_bombs == 18 and approx(np_u.bomb_area_length, 60), "E071 3x: napalmstrike_01 4->12, Mk3 6->18, len 20->60")
	check((np_u.time_until_bombs + np_u.num_bombs * np_u.time_between_bombs_max) < 15, "E071 3x: napalmstrike_01 time < 15s")

	local sr1_b = UNIT_BASE["gameobjects/strafingrun_01"].strafingrun_info
	local sr1_u = UNIT_MOD["gameobjects/strafingrun_01"][2].strafingrun_info
	local sr2_u = UNIT_MOD["gameobjects/strafingrun_02"][2].strafingrun_info
	check(approx(sr1_b.duration, 5.4) and approx(sr1_b.length_start, -30) and approx(sr1_b.length_end, 30), "E071 3x: strafingrun_01 negative length_start preserved (-10->-30)")
	check(approx(sr1_u.duration, 6.6) and approx(sr1_u.length_start, -39) and sr1_u.duration < 15, "E071 3x: strafingrun_01 Mk3 dur 6.6s < 15s, length_start=-39")
	check(approx(sr2_u.duration, 6.6) and approx(sr2_u.flyby_delay, 7.2) and sr2_u.flyby_delay < 15, "E071 3x: strafingrun_02 Mk3 flyby 7.2s < 15s")

	local cas_b = UNIT_BASE["gameobjects/close_air_support_01"]
	local cas_u = UNIT_MOD["gameobjects/close_air_support_01"][2]
	check(approx(cas_b.strafingrun_info.duration, 7.2) and cas_b.strafingrun_info.duration < 15, "E071 3x: close_air_support dur 7.2s < 15s")
	check(cas_b.spawn_unit_info ~= orig_cas_base and #cas_b.spawn_unit_info == 6 and #orig_cas_base == 2, "E071 3x: close_air base missiles cloned 2->6 without mutating vanilla")
	check(cas_u.spawn_unit_info ~= orig_cas_mk3 and #cas_u.spawn_unit_info == 12 and #orig_cas_mk3 == 4, "E071 3x: close_air Mk3 missiles cloned 4->12 without mutating vanilla")
	local all_timers_safe = true
	for _, m in ipairs(cas_u.spawn_unit_info) do
		if type(m.timer) ~= "number" or m.timer >= 15 then all_timers_safe = false end
	end
	check(all_timers_safe, "E071 3x: all close_air missile timers < 15s")

	-- 关掉恢复原版
	CM.apply_mods("reset")
	step_all(0.5)
	check(a1_b.num_bombs == 4 and a1_u.num_bombs == 8 and approx(sr1_b.length_start, -10), "E071 reset: airstrike & strafingrun restored")
	check(cas_b.spawn_unit_info == orig_cas_base and cas_u.spawn_unit_info == orig_cas_mk3, "E071 reset: close_air spawn_unit_info restored to vanilla refs")
end

-- ============================================================================
-- 测试 23：K13 E072 轨道炮雨（artillery_01 duration / missile_barrage_01 salvo_rounds / 排除烟雾 artillery_02 / 散布下限 0.4）
-- ============================================================================
do
	local art1_b = UNIT_BASE["gameobjects/artillery_01"].artillery_info
	local art1_u2 = UNIT_MOD["gameobjects/artillery_01"][2].artillery_info
	local mb_b = UNIT_BASE["gameobjects/missile_barrage_01"].artillery_info
	local smoke = UNIT_BASE["gameobjects/artillery_02"].artillery_info

	CM.apply_mods("k13_artillery_dur=2.0;k13_artillery_spread=0.65")
	step_all(0.5)
	check(approx(art1_b.duration, 10) and approx(art1_u2.duration, 36) and approx(art1_b.diameter, 5.2), "E072: artillery_01 dur*2 (5->10, 18->36) & diameter*0.65 (8->5.2)")
	check(mb_b.salvo_rounds == 12 and approx(mb_b.duration, 5) and approx(mb_b.diameter, 6.5), "E072: missile_barrage_01 salvo_rounds*2 (6->12) & diameter*0.65 (10->6.5)")
	check(approx(smoke.duration, 1) and smoke.salvo_rounds == 1 and approx(smoke.diameter, 2), "E072: smoke artillery_02 strictly excluded")

	-- 散布下限 0.4 钳位测试（即使传入 0.1 也按注册表 range 钳到 0.4）
	CM.apply_mods("k13_artillery_spread=0.1")
	step_all(0.5)
	check(approx(art1_b.diameter, 8 * 0.4) and approx(mb_b.diameter, 10 * 0.4), "E072: spread clamped to min 0.4x")

	CM.apply_mods("reset")
	step_all(0.5)
	check(approx(art1_b.duration, 5) and approx(art1_u2.duration, 18) and mb_b.salvo_rounds == 6 and approx(art1_b.diameter, 8), "E072 reset: restored to vanilla")
end

-- ============================================================================
-- 测试 24：K13 E074 封锁区域时长（纯玩家 5 单位表层 / 雷霆 Mk3 毒云运行时 / 火山岩浆与虫 Boss 毒池 100% 免疫）
-- ============================================================================
do
	local sf_b = UNIT_BASE["gameobjects/gameobject_static_field"].field_info
	local sf_u1 = UNIT_MOD["gameobjects/gameobject_static_field"][1].field_info
	local np_b = UNIT_BASE["gameobjects/gameobject_napalm_area"].field_info
	local np_u1 = UNIT_MOD["gameobjects/gameobject_napalm_area"][1].field_info
	local ft = UNIT_BASE["gameobjects/gameobject_flamethrower_napalm_area"].field_info
	local fp = UNIT_BASE["gameobjects/gameobject_flamepistol_napalm_area"].field_info
	local sm = UNIT_BASE["gameobjects/gameobject_smoke_area"].field_info
	local tx = UNIT_BASE["gameobjects/gameobject_toxic_area"].field_info
	local lv = UNIT_BASE["gameobjects/gameobject_lava_area"].field_info

	CM.apply_mods("k13_area_dur=3.0")
	step_all(0.5)
	check(approx(sf_b.time_until_end, 45) and approx(sf_u1.time_until_end, 90), "E074 3x: static_field 15->45, Mk2 30->90")
	check(approx(np_b.time_until_end, 42) and approx(np_u1.time_until_end, 60), "E074 3x: napalm_area 14->42, Mk2 20->60")
	check(approx(ft.time_until_end, 15) and approx(fp.time_until_end, 15) and approx(sm.time_until_end, 36), "E074 3x: flamethrower/flamepistol/smoke scaled 3x")
	check(approx(lv.time_until_end, 5) and approx(tx.time_until_end, 10), "E074 3x: lava_area & shared toxic_area static tables untouched")

	-- 运行时区分：玩家雷霆 Mk3 毒云走 FlowCallbacks -> 30s；虫 Boss 毒池直调 setup_master -> 10s；火山岩浆走 FlowCallbacks -> 5s
	local _, st_player_toxic = FlowCallbacks.spawn_entity_on_position({ unit_path = "gameobjects/gameobject_toxic_area" })
	check(approx(st_player_toxic.time_until_end, 30), "E074 runtime: player missile_toxic via FlowCallbacks scaled 10->30s")

	local boss_toxic_u = { _alive = true, _path = "gameobjects/gameobject_toxic_area", _data = { settings_path = "gameobjects/gameobject_toxic_area" } }
	local boss_ctx = { state = {} }
	SpawnAreaEffectComponent:setup_master(boss_toxic_u, boss_ctx, nil)
	check(approx(boss_ctx.state.time_until_end, 10), "E074 runtime: Bug Boss poison_booger toxic_area strictly untouched (10s)")

	local _, st_lava = FlowCallbacks.spawn_entity_on_position({ unit_path = "gameobjects/gameobject_lava_area" })
	check(approx(st_lava.time_until_end, 5), "E074 runtime: volcanic lava_area via FlowCallbacks strictly untouched (5s)")

	-- 关掉全部还原
	CM.apply_mods("reset")
	step_all(0.5)
	check(approx(sf_b.time_until_end, 15) and approx(np_b.time_until_end, 14) and approx(sm.time_until_end, 12), "E074 reset: static tables restored")
	local _, st_player_toxic_off = FlowCallbacks.spawn_entity_on_position({ unit_path = "gameobjects/gameobject_toxic_area" })
	check(approx(st_player_toxic_off.time_until_end, 10), "E074 reset: player toxic_area back to 10s")
end

-- ============================================================================
-- 测试 25：K13 E073 轨道激光猎杀重甲 + E075 脆皮地狱火（better_gear 关、控件开时仅钩子生效且不改 better_gear 其他表）
-- ============================================================================
do
	clear_entities()
	BG_ACTIVE = false
	step_all(0.05)
	check(BG.applied == false, "T25 pre: BetterGear off")

	local orb_b = UNIT_BASE["gameobjects/orbital_strike"]
	local orb_u1 = UNIT_MOD["gameobjects/orbital_strike"][1]
	local orig_orb_ut = orb_b.homing_info.untargetable_units
	local tur_hp_before = UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health
	local mg_cap_before = UNIT_BASE["equipment/wep_mg_01"].weapon_info.magazine_capacity

	-- 25.1 仅开 E073 (k13_orbital_hunt_on + k13_orbital_dur=1.5)，BG 关
	CM.apply_mods("k13_orbital_hunt_on=1;k13_orbital_dur=1.5")
	step_all(0.5)
	check(orb_b.homing_info.untargetable_units ~= orig_orb_ut and #orb_b.homing_info.untargetable_units == 0, "E073: untargetable_units replaced with fresh empty table")
	check(#orig_orb_ut == 2, "E073: vanilla untargetable_units table untouched")
	check(approx(orb_b.homing_info.alive_time, 7.5) and approx(orb_u1.homing_info.alive_time, 15.0), "E073: alive_time scaled 1.5x (5->7.5, 10->15)")
	check(approx(orb_b.explosive_info.center_power, 350) and approx(orb_b.explosive_info.blast_power, 90) and orb_b.explosive_info.ignore_armor == false,
		"E073: does NOT pull in better_gear 10x damage or ignore_armor")
	check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, tur_hp_before)
		and UNIT_BASE["equipment/wep_mg_01"].weapon_info.magazine_capacity == mg_cap_before,
		"E073: other better_gear tables completely untouched")

	-- 验证 better_gear 的 HomingComponent 追踪钩子在 BG 关、E073 开时生效
	local orb_u = { _alive = true, _path = "gameobjects/orbital_strike", _data = { settings_path = "gameobjects/orbital_strike" }, x = 0, y = 0, z = 0 }
	local obj_u = { _alive = true, x = 5, y = 0, z = 0 }
	OBJ_DESTROY_MASTERS[obj_u] = { state = { mission_state = "pending" } }
	HEALTH_MASTERS[obj_u] = { state = { is_dead = false } }
	local orb_ctx = {
		state = {
			homing_info = { check_for_targets_radius = 15, max_velocity = 6 },
			position = { x = 0, y = 0, z = 0 },
			velocity = { x = 0, y = 6, z = 0 },
			rotation = { fx = 0, fy = 1, fz = 0 },
			nearby_targets = {},
		},
	}
	HomingComponent:setup_master(orb_u, orb_ctx, nil)
	orb_ctx.state.nearby_targets_callback({})
	check(orb_ctx.state.target_unit == obj_u and orb_ctx.state.has_target == true, "E073 hook: orbital strike locks onto objective_destroy_object when BG off & K13 on")
	HomingComponent:update_masters({ [orb_u] = orb_ctx }, 0.1)
	check(orb_ctx.state.position.x > 0, "E073 hook: orbital steer corrects velocity directly toward target (x>0)")

	-- E073 + BetterGear 洋葱协调：BG 开(10x+无视甲) + E073(1.5x时长) -> BG 关(10x与无视甲消失，只剩 E073) -> E073 关(全回原版)
	BG_ACTIVE = true
	step_all(0.05)
	check(approx(orb_b.explosive_info.center_power, 3500) and orb_b.explosive_info.ignore_armor == true and approx(orb_b.homing_info.alive_time, 7.5),
		"E073+BG onion on: BG 10x/ignore_armor + E073 alive_time 7.5")
	BG_ACTIVE = false
	step_all(0.05)
	check(approx(orb_b.explosive_info.center_power, 350) and orb_b.explosive_info.ignore_armor == false and #orb_b.homing_info.untargetable_units == 0 and approx(orb_b.homing_info.alive_time, 7.5),
		"E073+BG onion BG off: BG removed cleanly while E073 stays intact")

	-- 关掉 E073（且 BG 关）：表恢复、钩子不再锁 objective
	CM.apply_mods("reset")
	step_all(0.5)
	check(orb_b.homing_info.untargetable_units == orig_orb_ut and approx(orb_b.homing_info.alive_time, 5) and approx(orb_u1.homing_info.alive_time, 10), "E073 reset: orbital table restored")
	local orb_ctx2 = { state = { homing_info = { check_for_targets_radius = 15 }, position = { x = 0, y = 0, z = 0 }, nearby_targets = {} } }
	HomingComponent:setup_master(orb_u, orb_ctx2, nil)
	orb_ctx2.state.nearby_targets_callback({})
	check(orb_ctx2.state.target_unit == nil, "E073 off: orbital hook inactive when both BG & K13 off")

	-- 25.2 仅开 E075 (k13_hellbomb_fragile_on)，BG 关
	CM.apply_mods("k13_hellbomb_fragile_on=1")
	step_all(0.05)
	check(BG.applied == false and approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, tur_hp_before),
		"E075: better_gear remains off and other tables untouched")

	-- 路径 1：HealthComponent.on_damage_taken_master 致命伤害锁 1 HP 并立刻引爆
	local hb_u = { _alive = true, _path = "gameobjects/gameobject_hellpod_hellbomb" }
	local hb_st = { is_armed = true, has_exploded = false, was_dead = false, detonation_timer = 4.5 }
	local hb_hst = { hitpoints_real = 50, hitpoints = 50, constitution = 0, invincible = false, is_dead = false }
	HELLBOMB_MASTERS[hb_u] = { state = hb_st }
	HEALTH_MASTERS[hb_u] = { state = hb_hst }
	HealthComponent:on_damage_taken_master(hb_u, { state = hb_hst }, 100)
	check(hb_hst.is_dead == false and hb_hst.hitpoints_real == 1 and hb_hst.invincible == true, "E075 hook1: locks 1 HP & invincible before fatal death")
	check(hb_st.has_exploded == true and hb_st.detonation_timer == 0, "E075 hook1: armed hellbomb explodes immediately on fatal hit")

	-- 路径 2：HellbombComponent.update_masters 兜底拉起并起爆
	local hb_u2 = { _alive = true }
	local hb_st2 = { is_armed = true, has_exploded = false, was_dead = false, detonation_timer = 3.0 }
	local hb_hst2 = { hitpoints_real = 0, constitution = 0, is_dead = true }
	HELLBOMB_MASTERS[hb_u2] = { state = hb_st2 }
	HEALTH_MASTERS[hb_u2] = { state = hb_hst2 }
	HellbombComponent:update_masters({ [hb_u2] = { state = hb_st2 } }, 0.05)
	check(hb_st2.has_exploded == true and hb_st2.detonation_timer == 0, "E075 hook2: update_masters fallback triggers explosion")

	-- 路径 3：HellbombComponent.update_slaves 对已爆炸地狱火置 was_dead=true 防 close 打断
	HellbombComponent:update_slaves({ [hb_u2] = { state = hb_st2 } }, 0.05)
	check(hb_st2.was_dead == true, "E075 hook3: update_slaves sets was_dead=true on exploded hellbomb")

	-- 关掉 E075（且 BG 关）与 play_blocked：回到原版被打死成哑弹
	CM.apply_mods("reset")
	local hb_u3 = { _alive = true }
	local hb_st3 = { is_armed = true, has_exploded = false, was_dead = false, detonation_timer = 4.5 }
	local hb_hst3 = { hitpoints_real = 50, hitpoints = 50, constitution = 0, invincible = false, is_dead = false }
	HELLBOMB_MASTERS[hb_u3] = { state = hb_st3 }
	HEALTH_MASTERS[hb_u3] = { state = hb_hst3 }
	HealthComponent:on_damage_taken_master(hb_u3, { state = hb_hst3 }, 100)
	check(hb_hst3.is_dead == true and hb_st3.has_exploded == false, "E075 off: armed hellbomb dies as dud (vanilla)")

	-- play_blocked 同样停用 E075
	CM.apply_mods("k13_hellbomb_fragile_on=1")
	PLAY_BLOCKED = true
	local hb_u4 = { _alive = true }
	local hb_st4 = { is_armed = true, has_exploded = false, was_dead = false, detonation_timer = 4.5 }
	local hb_hst4 = { hitpoints_real = 50, hitpoints = 50, constitution = 0, invincible = false, is_dead = false }
	HELLBOMB_MASTERS[hb_u4] = { state = hb_st4 }
	HEALTH_MASTERS[hb_u4] = { state = hb_hst4 }
	HealthComponent:on_damage_taken_master(hb_u4, { state = hb_hst4 }, 100)
	check(hb_hst4.is_dead == true and hb_st4.has_exploded == false, "E075 play_blocked: disabled when play_blocked")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	step_all(0.5)
	clear_entities()
end

print(string.format("HELLBOX_STRAT_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
