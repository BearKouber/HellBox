-- 离线校验：HellBox 批次 4 D/E 部分（mod/src/hellbox_controls_vehicle.lua K14 E076～E084 + K15 E085～E095 + better_gear/strat_params/weapon_params 洋葱协调）
-- 用法：luajit.exe tools/hellbox_vehicle_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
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

-- ============================================================================
-- 公共假环境（屏蔽真实 APPDATA；K14 核心类延后定义以测踩坑 #1 晚到补装）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 200.0
Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function(kind, path)
		if kind == "particles" and path == "effects/surface_effects/projectile_shield" then
			return true
		end
		return true
	end,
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

BitAux = {
	is_bit_set = function(mask, idx)
		if type(mask) ~= "number" then return false end
		local bitv = math.pow(2, idx - 1)
		return math.floor(mask / bitv) % 2 == 1
	end,
}

Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
	up = function() return { x = 0, y = 0, z = 1 } end,
	down = function() return { x = 0, y = 0, z = -1 } end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })

Vector3Aux = {
	box = function(t, v) t = t or {}; t.x, t.y, t.z = v.x, v.y, v.z; return t end,
	unbox = function(t) return { x = t.x or 0, y = t.y or 0, z = t.z or 0 } end,
}

Quaternion = setmetatable({
	identity = function() return { fx = 1, fy = 0, fz = 0 } end,
}, { __call = function(_, fx, fy) return { fx = fx or 1, fy = fy or 0, fz = 0 } end })

Matrix4x4 = {
	from_translation = function(v) return { tx = v.x or 0, ty = v.y or 0, tz = v.z or 0 } end,
}

Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end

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

local FX_LOG = {}
SurfaceEffectManager = {
	play_effect_linked = function(self, unit, eff, pos, nrm, up, surf)
		FX_LOG[#FX_LOG + 1] = { kind = "surface", unit = unit, eff = eff, surf = surf }
	end,
}

World = {
	physics_world = function(w) return w and w._pw or nil end,
	create_particles = function(w, path, pos, rot)
		FX_LOG[#FX_LOG + 1] = { kind = "particle", path = path, pos = pos }
	end,
}

local OVERLAP_ACTORS = nil
local RAYCAST_FN = nil
PhysicsWorld = {
	immediate_raycast = function(pw, from, dir, len, mode, cf_k, cf_v)
		if type(RAYCAST_FN) == "function" then
			return RAYCAST_FN(from, dir, len, mode, cf_k, cf_v)
		end
		return true, { x = from.x, y = from.y, z = 0 }, 4.0, { x = 0, y = 0, z = 1 }, { _unit = { _alive = true, _data = { surface_properties = true } } }
	end,
	immediate_overlap = function(pw, ...)
		return OVERLAP_ACTORS
	end,
}

Actor = {
	unit = function(a) return type(a) == "table" and a._unit or nil end,
}

local MOVER_FITS_FN = nil
Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	is_a = function(u, path) return type(u) == "table" and u._path == path end,
	get_data = function(u, k) return type(u) == "table" and type(u._data) == "table" and u._data[k] or nil end,
	has_data = function(u, k) return type(u) == "table" and type(u._data) == "table" and u._data[k] ~= nil end,
	world_position = function(u) return { x = (u and u.x) or 0, y = (u and u.y) or 0, z = (u and u.z) or 0 } end,
	level = function(u) return type(u) == "table" and u._level or nil end,
	mover_fits_at = function(u, idx, pos)
		if type(MOVER_FITS_FN) == "function" then return MOVER_FITS_FN(u, idx, pos) end
		return true
	end,
	node = function(u, name)
		-- 精确复刻原版 exosuit_inventory_component.lua:90，若访问越界 g_rocket_0 / g_rocket_9 直接抛错崩溃！
		if type(name) == "string" and name:match("^g_rocket_") then
			local n = tonumber(name:match("^g_rocket_(%-?%d+)$"))
			assert(n and n >= 1 and n <= 8, "CRASH: invalid rocket bone " .. tostring(name))
			return n
		end
		return 0
	end,
}

-- 单位设置表（原版 + 升级排列缓存表）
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

local function reg_unit(path, base_tbl, upgs)
	UNIT_BASE[path] = base_tbl
	UNIT_MOD[path] = upgs or {}
end

-- 注册全部 8 项正式载具 + 11 项子炮塔 + 4 项自动炮台 + 敌方单位 + 舰桥空投舱 + 护盾背包
reg_unit("gameobjects/gameobject_mechsuit_01", {
	health_info = { health = 1000, constitution = 500, armor_min = 0, armor_max = 1000, authoritative = true, large = true },
	seat_info = { { enter_time = 1.13333, exit_time = 0.666 } },
	vehicle_info = { vehicle_type = "exosuit", turn_speed = 0.5, has_grenade_launcher = true },
	weapon_info = { magazine_capacity = 1000, attributes = {} },
	upgrade_info = { {}, {} },
}, {
	[1] = {
		health_info = { health = 1000, constitution = 500, armor_min = 0, armor_max = 1000, authoritative = true, large = true },
		seat_info = { { enter_time = 1.13333, exit_time = 0.666 } },
		vehicle_info = { vehicle_type = "exosuit", turn_speed = 0.5, has_grenade_launcher = true },
		weapon_info = { magazine_capacity = 2000, attributes = {} },
	},
})
reg_unit("gameobjects/gameobject_mechsuit_02", {
	health_info = { health = 1000, constitution = 500, authoritative = true, large = true },
	seat_info = { { enter_time = 1.13333, exit_time = 0.666 } },
	vehicle_info = { vehicle_type = "exosuit", turn_speed = 0.5 },
})
reg_unit("gameobjects/gameobject_mechsuit_02_autocannon_arm", {
	stationary_info = { turn_speed = 0.4 },
	weapon_info = { magazine_capacity = 250, power = 180, power_crit = 250, attributes = {} },
})
reg_unit("gameobjects/gameobject_mechsuit_02_autocannon_arm_right", {
	stationary_info = { turn_speed = 0.4 },
	weapon_info = { magazine_capacity = 250, power = 180, power_crit = 250, attributes = {} },
})
reg_unit("gameobjects/gameobject_mechsuit_03", {
	health_info = { health = 1000, constitution = 500, authoritative = true, large = true },
	seat_info = { { enter_time = 1.13333, exit_time = 0.666 } },
	vehicle_info = { vehicle_type = "exosuit", turn_speed = 0.5 },
})
reg_unit("gameobjects/gameobject_mechsuit_03_cannon", {
	stationary_info = { turn_speed = 0.4 },
	weapon_info = { magazine_capacity = 10 },
	upgrade_info = { {} },
}, {
	[1] = { stationary_info = { turn_speed = 0.4 }, weapon_info = { magazine_capacity = 15 } },
})
reg_unit("gameobjects/gameobject_mechsuit_03_flamethrower", {
	stationary_info = { turn_speed = 0.4 },
	weapon_info = { magazine_capacity = 200, power = 250, power_crit = 250 },
	upgrade_info = { {} },
}, {
	[1] = { stationary_info = { turn_speed = 0.4 }, weapon_info = { magazine_capacity = 300, power = 250, power_crit = 250 } },
})
reg_unit("gameobjects/gameobject_infantryvehicle", {
	health_info = { health = 1000, constitution = 1000, armor_min = 20, armor_max = 2000, authoritative = true, large = true },
	seat_info = {
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
	},
	vehicle_info = {
		vehicle_type = "apc",
		turn_speed = 55,
		explosion_min_speed = 0.5,
		explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
	},
	upgrade_info = { {}, {} },
}, {
	[2] = {
		seat_info = {
			{ enter_time = 2.0, exit_time = 0.9 },
			{ enter_time = 2.0, exit_time = 0.9 },
			{ enter_time = 2.0, exit_time = 0.9 },
			{ enter_time = 2.0, exit_time = 0.9 },
		},
		vehicle_info = {
			vehicle_type = "apc",
			turn_speed = 70,
			explosion_min_speed = 0.5,
			explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
		},
	},
})
reg_unit("gameobjects/gameobject_infantryvehicle_main_turret", {
	stationary_info = { turn_speed = 0.4 },
	weapon_info = { power = 150, power_crit = 200, attributes = {} },
	upgrade_info = { {} },
}, {
	[1] = { stationary_info = { turn_speed = 0.3 }, weapon_info = { power = 150, power_crit = 200, attributes = {} } },
})
reg_unit("gameobjects/gameobject_infantryvehicle_minigun_turret", { stationary_info = { turn_speed = 0.4 } })
reg_unit("gameobjects/gameobject_infantryvehicle_cannon", {
	health_info = { health = 1000, constitution = 1000, armor_min = 20, armor_max = 2000, authoritative = true, large = true },
	seat_info = {
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
	},
	vehicle_info = {
		vehicle_type = "apc",
		turn_speed = 55,
		explosion_min_speed = 0.5,
		explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
	},
})
reg_unit("gameobjects/gameobject_infantryvehicle_cannon_turret", { stationary_info = { turn_speed = 0.4 } })
reg_unit("gameobjects/gameobject_tankdestroyer_01", {
	health_info = { health = 1200, constitution = 800, armor_min = 30, armor_max = 3000, authoritative = true, large = true },
	seat_info = {
		{ enter_time = 2.0, exit_time = 0.9 },
		{ enter_time = 2.0, exit_time = 0.9 },
	},
	vehicle_info = {
		vehicle_type = "apc",
		input_type = "tank",
		turn_speed = 55,
		explosion_min_speed = 1.0,
		explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
	},
	upgrade_info = { {} },
}, {
	[1] = {
		seat_info = {
			{ enter_time = 2.0, exit_time = 0.9 },
			{ enter_time = 2.0, exit_time = 0.9 },
		},
		vehicle_info = {
			vehicle_type = "apc",
			input_type = "tank",
			turn_speed = 55,
			explosion_min_speed = 1.0,
			explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
		},
	},
})
reg_unit("gameobjects/gameobject_tankdestroyer_turret", { stationary_info = { turn_speed = 0.7 } })
reg_unit("gameobjects/gameobject_tankdestroyer_machinegun", { stationary_info = { turn_speed = 0.7 } })
reg_unit("gameobjects/gameobject_bike_01", {
	health_info = { health = 600, constitution = 300, armor_min = 0, armor_max = 80, authoritative = true, large = true },
	seat_info = {
		{ enter_time = 2.0, exit_time = 1.2 },
		{ enter_time = 1.0, exit_time = 1.1 },
	},
	vehicle_info = {
		vehicle_type = "bike",
		turn_speed = 100,
		explosion_min_speed = 0.5,
		explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
	},
	upgrade_info = { {} },
}, {
	[1] = {
		seat_info = {
			{ enter_time = 2.0, exit_time = 1.2 },
			{ enter_time = 0.2, exit_time = 0.2 }, -- 特意放极小值测试 0.05 下限钳位
		},
		vehicle_info = {
			vehicle_type = "bike",
			turn_speed = 100,
			explosion_min_speed = 0.5,
			explosive_info = { center_power = 100, blast_power = 100, ignore_shields = true },
		},
	},
})
reg_unit("gameobjects/gameobject_bike_minigun_turret", { stationary_info = { turn_speed = 0.4 } })
reg_unit("gameobjects/gameobject_empty_stationary_weapon", { stationary_info = { turn_speed = 0.1 } }) -- 特意放 0.1 测试 0.0005 下限钳位
reg_unit("gameobjects/gameobject_mannable_turret_01", {
	health_info = { health = 1000, constitution = 0, armor_min = 20, armor_max = 140, authoritative = true },
	seat_info = { { enter_time = 0.8, exit_time = 0.666 } },
	vehicle_info = { vehicle_type = "mannable_turret", turn_speed = 0.6 },
	upgrade_info = { {} },
}, {
	[1] = {
		seat_info = { { enter_time = 0.8, exit_time = 0.666 } },
		vehicle_info = { vehicle_type = "mannable_turret", turn_speed = 0.4 },
	},
})
-- 舰桥选关空投舱（必须严格排除）
reg_unit("gameobjects/gameobject_hellpod_menu", {
	seat_info = { { enter_time = 3.0, exit_time = 2.4 } },
})
-- 自动炮台与特斯拉电塔（E083 转向提速 + K15 E085～E090）
reg_unit("gameobjects/gameobject_hellpod_minigun_turret", {
	turret_info = { turn_speed_target = 0.19, check_for_enemies_radius = 16, infinite_ammo = true },
	health_info = { health = 400, authoritative = true },
	ttl_info = { time_until_dead = 120, time_until_despawn = 4 },
	weapon_info = { range = 25, firerate = 1300, attributes = {} },
})
reg_unit("gameobjects/gameobject_hellpod_railcannon_turret", {
	turret_info = { turn_speed_target = 0.23, check_for_enemies_radius = 16, infinite_ammo = true },
	health_info = { health = 400, authoritative = true },
	ttl_info = { time_until_dead = 120, time_until_despawn = 4 },
	weapon_info = { range = 50, firerate = 15, attributes = {} },
})
reg_unit("gameobjects/gameobject_hellpod_grenade_turret", {
	turret_info = { turn_speed_target = 0.23, check_for_enemies_radius = 14, target_min_distance = 8, infinite_ammo = true },
	health_info = { health = 400, authoritative = true },
	ttl_info = { time_until_dead = 120, time_until_despawn = 4 },
	weapon_info = { range = 30, firerate = 90, power = 1 },
})
reg_unit("gameobjects/gameobject_hellpod_minigun_turret_tutorial", {
	turret_info = { turn_speed_target = 0.19, check_for_enemies_radius = 16, infinite_ammo = true },
	health_info = { health = 400, authoritative = true },
	ttl_info = { time_until_dead = 120, time_until_despawn = 4 },
	weapon_info = { range = 25, firerate = 1300, attributes = {} },
})
local TESLA_ORIG_IGNORE = { "objective_destroy_object", "objective_defend_object", "static_position" }
reg_unit("gameobjects/gameobject_hellpod_tesla_01", {
	health_info = { health = 800, authoritative = true },
	ttl_info = { time_until_dead = 150, time_until_despawn = 4 },
	tesla_info = {
		power = 1200,
		range = 8,
		cooldown = 0.1,
		charge_time = 1.5,
		num_bolts = 1,
		ignore_components = TESLA_ORIG_IGNORE,
	},
	upgrade_info = { {}, {} },
}, {
	[1] = {
		health_info = { health = 800, authoritative = true },
		ttl_info = { time_until_dead = 150, time_until_despawn = 4 },
		tesla_info = {
			power = 1200,
			range = 8,
			cooldown = 0.1,
			charge_time = 1.5,
			num_bolts = 2,
			ignore_components = { "objective_destroy_object", "objective_defend_object", "static_position" },
		},
	},
	[2] = {
		health_info = { health = 800, authoritative = true },
		ttl_info = { time_until_dead = 150, time_until_despawn = 4 },
		tesla_info = {
			power = 1200,
			range = 8,
			cooldown = 0.1,
			charge_time = 1.5,
			num_bolts = 3,
			ignore_components = { "objective_destroy_object", "objective_defend_object", "static_position" },
		},
	},
})
-- 天使无人机与 REP-80 治疗枪（E092）
reg_unit("equipment/equipment_drone_heal_01", {
	drone_info = { target_friendly = true, check_for_target_radius = 6 },
	weapon_info = { heal_per_second = 20, magazine_capacity = 50, range = 12 }, -- 原版无 max_num_targets（默认 1）
	upgrade_info = { {}, {} },
}, {
	[1] = {
		drone_info = { target_friendly = true, check_for_target_radius = 6 },
		weapon_info = { heal_per_second = 20, magazine_capacity = 100, range = 12 },
	},
})
reg_unit("equipment/wep_repairtool_01", {
	weapon_info = { heal_per_second = 300, max_num_targets = 1, range = 12 }, -- 原版无 magazine_capacity
	upgrade_info = { {}, {} },
}, {
	[1] = {
		weapon_info = { heal_per_second = 300, max_num_targets = 3, range = 12 },
	},
	[2] = {
		weapon_info = { heal_per_second = 300, max_num_targets = 3, range = 18 },
	},
})
-- 敌方单位（绝不能被碰）
reg_unit("characters/illuminate_summon/enemy_tesla_01", {
	health_info = { health = 300 },
	ttl_info = { time_until_dead = 8, time_until_despawn = 2 },
	tesla_info = { range = 3, cooldown = 0.5, charge_time = 1.0, num_bolts = 1, ignore_components = {} },
})
reg_unit("characters/cyborg_ifv/cyborg_ifv", {
	heavy = true,
	health_info = { health = 160, armor_min = 2000, armor_max = 2250, large = true },
	enemy_info = { enemy_name = "cyborg_ifv", enemy_type = "cyborg_ifv" },
	vehicle_info = { turn_speed = 40 },
})
reg_unit("characters/bug_scout/bug_scout", {
	health_info = { health = 60, armor_min = 0, armor_max = 0 },
	enemy_info = { enemy_name = "bug_scout", enemy_type = "bug_scout" },
})
reg_unit("characters/bug_warrior/bug_warrior", {
	health_info = { health = 350, armor_min = 0, armor_max = 10 },
	enemy_info = { enemy_name = "bug_warrior", enemy_type = "bug_warrior" },
})
reg_unit("characters/bug_boss/bug_boss", {
	health_info = { health = 250000, armor_min = 30, armor_max = 400 },
	enemy_info = { enemy_name = "bug_boss", enemy_type = "bug_boss" },
})
reg_unit("gameobjects/enemy_tesla_01", {
	turret_info = { turn_speed_target = 0.5 },
	tesla_info = { range = 8, num_bolts = 2 },
})
-- 护盾背包（SH-20 与 SH-32）
reg_unit("equipment/equipment_shield_generator_pack_01", {
	backpack_info = { character_shield_info = { shield = 50, shield_regen = 20, shield_regen_delay = 15 } },
	upgrade_info = { {}, {} },
}, {
	[2] = { backpack_info = { character_shield_info = { shield = 100, shield_regen = 40, shield_regen_delay = 10 } } },
})
reg_unit("equipment/equipment_projected_shield_backpack_01", {
	backpack_info = { enable_damage_zone = 1 },
	upgrade_info = { {} },
}, {
	[1] = { backpack_info = { enable_damage_zone = 2 } },
})

LoadoutSettings = {
	static_stratagems = { "stratagem_reinforce", "stratagem_hellbomb", "stratagem_metaldetector", "stratagem_emergency_beacon" },
	stratagems = {
		{ id = 1, name = "stratagem_reinforce", stratagem_type = "special", combo = { "up", "down" } },
		{ id = 2, name = "stratagem_exosuit", stratagem_type = "supply", stratagem_subtypes = { "vehicle" }, cooldown_time = 0, num_uses = 1, combo = { "down", "right", "up" } },
		{ id = 3, name = "stratagem_apc", stratagem_type = "supply", stratagem_subtypes = { "vehicle" }, cooldown_time = 0, num_uses = 1, combo = { "down", "left", "up" } },
		{ id = 4, name = "stratagem_airstrike", stratagem_type = "offensive", cooldown_time = 90, combo = { "right", "up", "down" } },
		{ id = 5, name = "stratagem_mannable_turret", stratagem_type = "defensive", stratagem_subtypes = { "turret", "defensive" }, spawn_hellpod = true, cooldown_time = 180, num_uses = 3, combo = { "left", "left", "up" } },
	},
	get_upgraded_settings = function(u, upg)
		if type(u) == "table" then
			local uv = upg or (u._upg or 0)
			if uv > 0 and UNIT_MOD[u._path] and UNIT_MOD[u._path][uv] then
				return UNIT_MOD[u._path][uv]
			end
			return UNIT_BASE[u._path] or u._settings
		end
		return nil
	end,
	get_upgraded_stratagem = function(id)
		return LoadoutSettings.stratagems[id]
	end,
}

-- 模拟 EntityManager & EntityAux
local CMD_LOG = {}
local IFACE_LOG = {}
local RPC_LOG = {}
local EXPL_LOG = {}
local DROP_LOG = {}

local COMPS = {
	character = { master = {}, slave = {} },
	health = { master = {}, slave = {} },
	vehicle = { master = {}, slave = {} },
	seat = { master = {}, slave = {} },
	mover = { master = {}, slave = {} },
	inventory = { master = {}, slave = {} },
	drone_station = { master = {}, slave = {} },
	enemy = { master = {}, slave = {} },
	exosuit_inventory = { master = {}, slave = {} },
	upgradeable = { master = {}, slave = {} },
	turret = { master = {}, slave = {} },
	launcher_turret = { master = {}, slave = {} },
	tesla = { master = {}, slave = {} },
	time_to_live = { master = {}, slave = {} },
	healbeam = { master = {}, slave = {} },
	mine = { master = {}, slave = {} },
	minedrop = { master = {}, slave = {} },
}

local GAME_STATE = {
	is_server = true,
	generated_level = { id = "gl_1" },
	players = {},
	world = { _pw = {} },
	world_proxy = {
		get_world = function() return GAME_STATE.world end,
		get_physics_world = function() return GAME_STATE.world._pw end,
	},
	hud = {
		_plugins = {},
		_next = 1,
		register_plugin = function(self, fn)
			local id = self._next
			self._next = id + 1
			self._plugins[id] = fn
			return id
		end,
		unregister_plugin = function(self, id) self._plugins[id] = nil end,
		destroy_all_gui_objects = function(self) self._destroyed = (self._destroyed or 0) + 1 end,
	},
	entity_manager = {
		component_name_to_contexts = COMPS,
		components = {},
		get_master_entities = function(self, cname) return COMPS[cname] and COMPS[cname].master or {} end,
		get_slave_entities = function(self, cname) return COMPS[cname] and COMPS[cname].slave or {} end,
	},
}

Boot = {
	state_machine = {
		get_current_state_name = function() return "game" end,
		get_current_state = function() return GAME_STATE end,
	},
}

EntityAux = {
	has_component = function(u, cname)
		if not u or not COMPS[cname] then return false end
		return (COMPS[cname].master[u] ~= nil) or (COMPS[cname].slave[u] ~= nil)
	end,
	has_component_master = function(u, cname)
		if not u or not COMPS[cname] then return false end
		return COMPS[cname].master[u] ~= nil
	end,
	owned = function(u)
		return type(u) == "table" and u._owned ~= false
	end,
	owner = function(u)
		return type(u) == "table" and (u._owner or "peer_host") or "peer_host"
	end,
	state = function(u, cname)
		local grp = COMPS[cname]
		if not grp then return nil end
		local ctx = grp.slave[u] or grp.master[u]
		return ctx and ctx.state or nil
	end,
	state_master = function(u, cname)
		local grp = COMPS[cname]
		if not grp then return nil end
		local ctx = grp.master[u]
		return ctx and ctx.state or nil
	end,
	queue_command_master = function(u, comp, cmd, data)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, data = data, side = "master" }
	end,
	queue_command_slave = function(u, comp, cmd, data)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, data = data, side = "slave" }
	end,
	queue_command = function(u, comp, cmd, data)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, data = data, any = true }
	end,
	queue_command_interface = function(u, iface, cmd, data)
		IFACE_LOG[#IFACE_LOG + 1] = { u = u, iface = iface, cmd = cmd, data = data }
	end,
}

-- 假 CustomModifiersMod（与真实 C.p / safe_explosion / safe_drop_strat 一致）
local PARAMS = {}
CustomModifiersMod = {
	starter_veh_done = false,
	STARTER_VEH_STRAT = {
		walker = "stratagem_exosuit",
		obsidian = "stratagem_exosuit_2",
		lumberer = "stratagem_exosuit_3",
		apc = "stratagem_apc",
		hav = "stratagem_apc_cannon",
		bike = "stratagem_bike",
	},
	param = function(k, def)
		if PLAY_BLOCKED or not HellBoxAlive.on() then return def end
		if PARAMS[k] ~= nil then return PARAMS[k] end
		return def
	end,
	safe_explosion = function(state, pos, dmg, rad, ignore_u)
		EXPL_LOG[#EXPL_LOG + 1] = { pos = pos, dmg = dmg, rad = rad, ignore = ignore_u }
		return true
	end,
	safe_drop_strat = function(state, sname, near_pos)
		DROP_LOG[#DROP_LOG + 1] = { sname = sname, pos = near_pos }
		return true
	end,
}

-- 加载真实模块（延后定义游戏类以验证晚到补装）
WorldManager = { update = function() end }
dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/strat_params.lua")
dofile("mod/src/weapon_params.lua")
dofile("mod/src/better_gear.lua")
dofile("mod/src/hellbox_controls.lua")
dofile("mod/src/hellbox_controls_action.lua")
dofile("mod/src/hellbox_controls_weapon.lua")
dofile("mod/src/hellbox_controls_strat.lua")
dofile("mod/src/hellbox_controls_vehicle.lua")

local B = HellBoxBus
local C = HellBoxControls
local SP = StratParamsMod
local BG = BetterGear

local function clear_logs()
	CMD_LOG = {}
	IFACE_LOG = {}
	RPC_LOG = {}
	EXPL_LOG = {}
	DROP_LOG = {}
	FX_LOG = {}
end

local function clear_world()
	for _, grp in pairs(COMPS) do
		grp.master = {}
		grp.slave = {}
	end
	GAME_STATE.players = {}
end

local function add_comp(u, cname, st, side)
	local ctx = { state = st, settings = UNIT_BASE[u._path] or u._settings }
	if side == "both" or side == "master" then
		COMPS[cname].master[u] = ctx
	end
	if side == "both" or side == "slave" then
		COMPS[cname].slave[u] = { state = st, settings = ctx.settings }
	end
	return ctx
end

local function mk_player(name, x, y, hp, max_hp, owned)
	local u = { _name = name, _alive = true, _owned = (owned ~= false), x = x or 0, y = y or 0, z = 0 }
	local side = (owned == false) and "slave" or "both"
	local hs = { hitpoints = hp or 100, hitpoints_real = hp or 100, max_hitpoints = max_hp or 100, constitution = -100, is_dead = false, armor_min = 0, armor_max = 0, invincible = false }
	local cs = { current_state = nil, current_seat_unit = nil, current_seat_index = 1, collision_enabled = true, inventory_state = {} }
	local inv = { backpack = nil, stratagems = {} }
	cs.inventory_state = inv
	add_comp(u, "character", cs, side)
	add_comp(u, "health", hs, side)
	add_comp(u, "inventory", inv, side)
	GAME_STATE.players[#GAME_STATE.players + 1] = {
		player_go = {
			exists = function() return true end,
			get = function(_, k) return (k == "avatar_unit") and u or nil end,
		},
	}
	return u, cs, hs, inv
end

local function mk_vehicle(path, x, y, hp, side)
	side = side or "both"
	local cfg = UNIT_BASE[path] or {}
	local hi = cfg.health_info or {}
	local max_hp = hp or hi.health or 1000
	local cons = -(hi.constitution or 0)
	local u = { _path = path, _alive = true, _owned = (side ~= "slave"), x = x or 0, y = y or 0, z = 0 }
	local hs = {
		hitpoints = max_hp,
		hitpoints_real = max_hp,
		max_hitpoints = max_hp,
		constitution = cons,
		is_dead = false,
		armor_min = hi.armor_min or 0,
		armor_max = hi.armor_max or 0,
		invincible = false,
	}
	local seat_st = { seated_units = {} }
	local mover_st = { move_speed = 0 }
	local vst = { seat_state = seat_st, mover_state = mover_st, health_state = hs }
	local vctx = add_comp(u, "vehicle", vst, side)
	add_comp(u, "health", hs, side)
	add_comp(u, "seat", seat_st, side)
	add_comp(u, "mover", mover_st, side)
	return u, vst, hs, seat_st, mover_st, vctx
end

local function mk_enemy(path, x, y, hp)
	local cfg = UNIT_BASE[path] or {}
	local hi = cfg.health_info or {}
	local max_hp = hp or hi.health or 100
	local u = { _path = path, _alive = true, _owned = false, x = x or 0, y = y or 0, z = 0 }
	local hs = { hitpoints = max_hp, hitpoints_real = max_hp, max_hitpoints = max_hp, constitution = 0, is_dead = false, armor_min = hi.armor_min or 0, armor_max = hi.armor_max or 0 }
	local es = { settings = cfg }
	add_comp(u, "enemy", es, "slave")
	add_comp(u, "health", hs, "slave")
	return u, hs
end

local function collect_hud_texts()
	local out = {}
	local now = SIM_TIME
	for id, p in pairs(B._hud_providers) do
		local ok, lines = pcall(p.fn, GAME_STATE, now)
		if ok and type(lines) == "table" then
			for _, it in ipairs(lines) do
				if type(it) == "table" and type(it[1]) == "string" then
					out[#out + 1] = it[1]
				end
			end
		end
	end
	return out
end

-- ============================================================================
-- T1: 晚到补装（踩坑 #1）与白名单敌我隔离（踩坑 #12）
-- ============================================================================
-- 模拟游戏运行后才 require 核心组件
CharacterStateIdle = { name = "CharacterStateIdle" }
CharacterStateExtract = { name = "CharacterStateExtract" }
CharacterStateMachine = {
	change_state = function(unit, ctx, target)
		if ctx and ctx.state and ctx.state.current_state == CharacterStateSeated and CharacterStateSeated.on_exit then
			CharacterStateSeated.on_exit(unit, ctx, nil, ctx._comp)
		end
		if ctx and ctx.state then
			ctx.state.current_state = target
		end
	end,
}

local SEATED_ORIG_KILL_COUNT = 0
CharacterStateSeated = {
	name = "CharacterStateSeated",
	on_enter = function(unit, ctx, _, _, comp)
		local cs = ctx.state
		EntityAux.queue_command_master(unit, "customization", "set_silhouette_visible", false)
		if cs.inventory_state and cs.inventory_state.backpack then
			EntityAux.queue_command_master(cs.inventory_state.backpack, "drone_station", "set_force_dock", true)
		end
	end,
	update = function(unit, ctx, dt, comp)
		local cs = ctx.state
		if cs.current_seat_unit and cs.current_seat_unit_health_state and cs.current_seat_unit_health_state.is_dead then
			SEATED_ORIG_KILL_COUNT = SEATED_ORIG_KILL_COUNT + 1
			EntityAux.queue_command_master(unit, "health", "set_hitpoints", -100)
			return
		end
	end,
	on_exit = function(unit, ctx, _, comp)
		local cs = ctx.state
		cs.current_seat_unit = nil
		cs.current_seat_unit_health_state = nil
		cs.collision_enabled = true
		EntityAux.queue_command_master(unit, "mover", "enable")
		EntityAux.queue_command_master(unit, "customization", "set_visible", true)
		if cs.inventory_state and cs.inventory_state.backpack then
			EntityAux.queue_command_master(cs.inventory_state.backpack, "drone_station", "set_force_dock", false)
		end
	end,
}

local INTERACT_ORIG_KILL_COUNT = 0
CharacterStateInteract = {
	name = "CharacterStateInteract",
	update = function(unit, ctx, dt, comp)
		local cs = ctx.state
		if cs.current_seat_unit and EntityAux.state(cs.current_seat_unit, "health") and EntityAux.state(cs.current_seat_unit, "health").is_dead then
			INTERACT_ORIG_KILL_COUNT = INTERACT_ORIG_KILL_COUNT + 1
			cs.current_seat_unit = nil
			EntityAux.queue_command_master(unit, "health", "set_hitpoints", -100)
			return
		end
	end,
}

-- 原版风格 HealthComponent（供 HellBoxBus + K14 共同挂钩）
HealthComponent = {
	calculate_damage = function(unit, power, armorignore, armorpiercing, ang_inc, ang_hit, dt_mul, ignore_armor)
		local hs = EntityAux.state(unit, "health")
		if not power or power <= 0 then return 0, 0, false end
		local armor = 0
		if hs and not armorignore then
			local t = math.clamp(((ang_inc or 0) * 2) / math.pi, 0, 1)
			armor = math.lerp(hs.armor_min or 0, hs.armor_max or 0, t)
			if ignore_armor then armor = 0
			elseif armorpiercing then armor = math.max(0, armor - 15) end
		end
		local dmg = math.max((power - armor) * (dt_mul or 1), 0)
		local lethal = hs and (hs.hitpoints - dmg <= (hs.constitution or 0)) or false
		return dmg, 0, lethal
	end,
	command_master = function(self, unit, ctx, cmd, data)
		local hs = ctx.state
		if cmd == "do_damage" then
			local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
			self._last_master_dmg = dmg
			if dmg > 0 and not hs.invincible then
				hs.hitpoints_real = hs.hitpoints_real - dmg
				hs.hitpoints = math.ceil(hs.hitpoints_real)
				if hs.hitpoints_real <= (hs.constitution or 0) then
					hs.is_dead = true
				end
			end
			-- 模拟同帧派发 command_slave
			HealthComponent.command_slave(self, unit, ctx, "do_damage", data)
		elseif cmd == "set_hitpoints" then
			hs.hitpoints_real = data
			hs.hitpoints = math.ceil(data)
			if hs.hitpoints_real <= (hs.constitution or 0) then
				hs.is_dead = true
			end
		end
	end,
	command_slave = function(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
			self._last_slave_dmg = dmg
		end
	end,
	filter_slave_command = function(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
			self._last_fsc_dmg = dmg
		end
	end,
}

local ROCKET_LAUNCH_LOG = {}
ExosuitInventoryComponent = {
	setup_master = function(self, unit, ctx, data)
		ctx.state.num_grenades = 8
	end,
	command_master = function(self, unit, ctx, cmd, data)
		local st = ctx.state
		if cmd == "launch_grenade" then
			if (st.num_grenades or 0) > 0 then
				-- 原版 L90 骨骼查找（越界即崩溃！）
				local bone = Unit.node(unit, string.format("g_rocket_%i", 9 - st.num_grenades))
				ROCKET_LAUNCH_LOG[#ROCKET_LAUNCH_LOG + 1] = { unit = unit, pre = st.num_grenades, bone = bone }
				st.num_grenades = st.num_grenades - 1
			end
		elseif cmd == "set_full_ammo" then
			st.num_grenades = 8
		end
	end,
}

-- 触发两帧 tick 验证晚到补装 + 幂等
B.tick(0.05)
local log_n1 = #LOGS
B.tick(0.05)
check(CharacterStateSeated._hb_ctl_k14_css_upd == true, "T1: CharacterStateSeated.update late-hook installed")
check(CharacterStateInteract._hb_ctl_k14_csi_upd == true, "T1: CharacterStateInteract.update late-hook installed")
check(CharacterStateSeated._hb_ctl_k14_css_enter == true, "T1: CharacterStateSeated.on_enter late-hook installed")
check(CharacterStateSeated._hb_ctl_k14_css_exit == true, "T1: CharacterStateSeated.on_exit late-hook installed")
check(HealthComponent._hb_ctl_k14_hc_cm == true, "T1: HealthComponent.command_master late-hook installed")
check(ExosuitInventoryComponent._hb_ctl_k14_eic_sm == true, "T1: ExosuitInventoryComponent.setup_master late-hook installed")
check(ExosuitInventoryComponent._hb_ctl_k14_eic_cm == true, "T1: ExosuitInventoryComponent.command_master late-hook installed")
check(#LOGS == log_n1, "T1: idempotent hook install logs strictly once")

-- 白名单校验（8 玩家载具全部接受，敌方 IFV/坦克/电塔/舰桥空投舱/未启用原型全部拒绝）
local ALL_8 = {
	"gameobjects/gameobject_mechsuit_01",
	"gameobjects/gameobject_mechsuit_02",
	"gameobjects/gameobject_mechsuit_03",
	"gameobjects/gameobject_infantryvehicle",
	"gameobjects/gameobject_infantryvehicle_cannon",
	"gameobjects/gameobject_tankdestroyer_01",
	"gameobjects/gameobject_bike_01",
	"gameobjects/gameobject_mannable_turret_01",
}
for _, p in ipairs(ALL_8) do
	check(C.is_player_vehicle({ _path = p, _alive = true }), "T1: whitelist accepts " .. p)
end
local REJECTS = {
	"characters/cyborg_ifv/cyborg_ifv",
	"characters/bug_tank/bug_tank",
	"characters/bug_tank/bug_tank_heavy",
	"gameobjects/gameobject_hellpod_menu",
	"gameobjects/enemy_tesla_01",
	"gameobjects/gameobject_hellpod_tesla_01",
	"gameobjects/gameobject_mechsuit_autocannon_01",
	"gameobjects/gameobject_stationary_minigun_turret",
}
for _, p in ipairs(REJECTS) do
	check(not C.is_player_vehicle({ _path = p, _alive = true }), "T1: whitelist rejects " .. p)
end
-- 即使被错放进玩家路径，只要挂了 enemy 组件也拒绝
local fake_enemy_veh = { _path = "gameobjects/gameobject_infantryvehicle", _alive = true }
add_comp(fake_enemy_veh, "enemy", {}, "slave")
check(not C.is_player_vehicle(fake_enemy_veh), "T1: enemy component always rejected even with vehicle path")
clear_world()

-- ============================================================================
-- T2: E076 载具毁灭弹射逃生
-- ============================================================================
clear_logs()
clear_world()
PARAMS = {}
local p1, cs1, hs1 = mk_player("p1", 10, 20, 100, 100, true)
local v1, vst1, vhs1 = mk_vehicle("gameobjects/gameobject_infantryvehicle", 10, 20, 1000, "both")
vhs1.hitpoints_real = -1000
vhs1.hitpoints = -1000
vhs1.is_dead = true
cs1.current_state = CharacterStateSeated
cs1.current_seat_unit = v1
cs1.current_seat_index = 1
cs1.current_seat_unit_health_state = vhs1

local comp_stub = {
	queue_command_master = function(self, u, c, cmd, data)
		EntityAux.queue_command_master(u, c, cmd, data)
	end,
	trigger_rpc_event_to = function(self, peer, rpc, ...)
		RPC_LOG[#RPC_LOG + 1] = { peer = peer, rpc = rpc, args = { ... } }
	end,
}
local ctx1 = { state = cs1, _comp = comp_stub }

-- 开关关着：走原版秒杀 set_hitpoints(-100)
SEATED_ORIG_KILL_COUNT = 0
CharacterStateSeated.update(p1, ctx1, 0.05, comp_stub)
check(SEATED_ORIG_KILL_COUNT == 1, "T2: eject off -> vanilla set_hitpoints(-100) runs")

-- 开关打开 + 30% 保留血量
clear_logs()
SEATED_ORIG_KILL_COUNT = 0
PARAMS.k14_eject_on = true
PARAMS.k14_eject_hp = 0.3
CharacterStateSeated.update(p1, ctx1, 0.05, comp_stub)
check(SEATED_ORIG_KILL_COUNT == 0, "T2: eject on -> skips vanilla set_hitpoints(-100)")
check(cs1.current_state == CharacterStateIdle, "T2: transitioned to CharacterStateIdle")
check(cs1.current_seat_unit == nil, "T2: cleared current_seat_unit")
check(hs1.invincible == true, "T2: immediate hs.invincible=true closes same-frame nuke window")

local hp_cmd, inv_cmd, en_idx, pos_idx, vel_idx = nil, nil, nil, nil, nil
for i, c in ipairs(CMD_LOG) do
	if c.u == p1 and c.comp == "health" and c.cmd == "set_hitpoints" then hp_cmd = c.data end
	if c.u == p1 and c.comp == "health" and c.cmd == "set_invincible" then inv_cmd = c.data end
	if c.u == p1 and c.comp == "mover" and c.cmd == "enable" and not en_idx then en_idx = i end
	if c.u == p1 and c.comp == "mover" and c.cmd == "position" and not pos_idx then pos_idx = i end
	if c.u == p1 and c.comp == "mover" and c.cmd == "velocity" and not vel_idx then vel_idx = i end
end
check(hp_cmd == 30, "T2: set_hitpoints = 30% of 100 max_hp")
check(inv_cmd == true, "T2: queued set_invincible(true)")
check(en_idx ~= nil and pos_idx ~= nil and vel_idx ~= nil and en_idx < pos_idx and pos_idx < vel_idx, "T2: mover:enable strictly precedes position and velocity")
check(#RPC_LOG == 1 and RPC_LOG[1].rpc == "rpc_on_want_to_exit_seat", "T2: notifies vehicle owner via rpc_on_want_to_exit_seat")

-- 1.0 秒时仍无敌，1.85 秒后自动放回无敌
clear_logs()
SIM_TIME = SIM_TIME + 1.0
B.tick(0.05)
check(hs1.invincible == true, "T2: still invincible at +1.0s")
SIM_TIME = SIM_TIME + 0.85
B.tick(0.05)
check(hs1.invincible == false, "T2: invincibility cleared after 1.8s")
local inv_off = false
for _, c in ipairs(CMD_LOG) do
	if c.u == p1 and c.comp == "health" and c.cmd == "set_invincible" and c.data == false then inv_off = true end
end
check(inv_off, "T2: queued set_invincible(false) on expiry")

-- 乘员 2（300 max_hp 缩放）与乘员 1 不同角度弹射，且进入撤离状态后不剥离撤离无敌
local p2, cs2, hs2 = mk_player("p2", 10, 20, 300, 300, true)
cs2.current_state = CharacterStateSeated
cs2.current_seat_unit = v1
cs2.current_seat_index = 2
cs2.current_seat_unit_health_state = vhs1
clear_logs()
CharacterStateSeated.update(p2, { state = cs2, _comp = comp_stub }, 0.05, comp_stub)
local p2_hp, p2_pos = nil, nil
for _, c in ipairs(CMD_LOG) do
	if c.u == p2 and c.comp == "health" and c.cmd == "set_hitpoints" then p2_hp = c.data end
	if c.u == p2 and c.comp == "mover" and c.cmd == "position" then p2_pos = c.data end
end
check(p2_hp == 90, "T2: eject HP scales with 300 max_hp (300*0.3=90)")
check(p2_pos ~= nil and Vector3.distance(p2_pos, { x = 10, y = 20 }) >= 1.5, "T2: seat 2 ejects away from wreck")
-- 进入撤离后 1.8s 到期不剥离撤离无敌
cs2.current_state = CharacterStateExtract
clear_logs()
SIM_TIME = SIM_TIME + 2.0
B.tick(0.05)
check(hs2.invincible == true, "T2: does NOT strip invincibility while in CharacterStateExtract")

-- CharacterStateInteract 上车过渡帧载具死亡也安全弹射
local p3, cs3, hs3 = mk_player("p3", 10, 20, 100, 100, true)
cs3.current_state = CharacterStateInteract
cs3.current_seat_unit = v1
cs3.current_seat_index = 3
clear_logs()
INTERACT_ORIG_KILL_COUNT = 0
CharacterStateInteract.update(p3, { state = cs3, _comp = comp_stub }, 0.05, comp_stub)
check(INTERACT_ORIG_KILL_COUNT == 0 and cs3.current_state == CharacterStateIdle and hs3.invincible == true, "T2: CharacterStateInteract enter-frame death also ejects safely")

-- 真无敌（PlayerParamsMod.god == "true"）且未开 k14_eject_on：载具爆毁自动满血安全弹射且不残留 hs.invincible=true
do
	local saved_ppm = rawget(_G, "PlayerParamsMod")
	local saved_eject_on = PARAMS.k14_eject_on
	PARAMS.k14_eject_on = false
	PlayerParamsMod = { god = "true" }

	local pg1, csg1, hsg1 = mk_player("pg1", 10, 20, 150, 150, true)
	csg1.current_state = CharacterStateSeated
	csg1.current_seat_unit = v1
	csg1.current_seat_index = 1
	csg1.current_seat_unit_health_state = vhs1
	clear_logs()
	SEATED_ORIG_KILL_COUNT = 0
	CharacterStateSeated.update(pg1, { state = csg1, _comp = comp_stub }, 0.05, comp_stub)
	local god_hp_drop, god_inv_cmd = false, false
	for _, c in ipairs(CMD_LOG) do
		if c.u == pg1 and c.comp == "health" and c.cmd == "set_hitpoints" and type(c.data) == "number" and c.data < 150 then
			god_hp_drop = true
		end
		if c.u == pg1 and c.comp == "health" and c.cmd == "set_invincible" then
			god_inv_cmd = true
		end
	end
	check(SEATED_ORIG_KILL_COUNT == 0, "T2(god): seated vehicle death skips vanilla set_hitpoints(-100)")
	check(csg1.current_state == CharacterStateIdle and csg1.current_seat_unit == nil, "T2(god): seated player safely ejected to Idle")
	check(not god_hp_drop, "T2(god): does not drop HP to 30% on god-mode eject")
	check(hsg1.invincible ~= true and not god_inv_cmd and C._k14_eject_inv[pg1] == nil,
		"T2(god): does not leave dangling hs.invincible=true when k14_eject_on=false")

	local pg2, csg2, hsg2 = mk_player("pg2", 10, 20, 150, 150, true)
	csg2.current_state = CharacterStateInteract
	csg2.current_seat_unit = v1
	csg2.current_seat_index = 2
	clear_logs()
	INTERACT_ORIG_KILL_COUNT = 0
	CharacterStateInteract.update(pg2, { state = csg2, _comp = comp_stub }, 0.05, comp_stub)
	check(INTERACT_ORIG_KILL_COUNT == 0 and csg2.current_state == CharacterStateIdle and hsg2.invincible ~= true,
		"T2(god): interact-frame vehicle death safely ejects without dangling invincible")

	PARAMS.k14_eject_on = saved_eject_on
	PlayerParamsMod = saved_ppm
end

-- 远程非主端潜兵不误处理
local p_rem, cs_rem = mk_player("p_rem", 10, 20, 100, 100, false)
cs_rem.current_seat_unit = v1
cs_rem.current_seat_unit_health_state = vhs1
SEATED_ORIG_KILL_COUNT = 0
CharacterStateSeated.update(p_rem, { state = cs_rem, _comp = comp_stub }, 0.05, comp_stub)
check(SEATED_ORIG_KILL_COUNT == 1, "T2: non-master remote character untouched")

-- ============================================================================
-- T3: E077 载具核融自爆（medium / hellbomb / 每车一次 / 排敌方 IFV / 遗骸不追溯）
-- ============================================================================
clear_logs()
clear_world()
PARAMS = { k14_nuke_mode = "medium" }
local m1, mv1, mhs1, _, _, mctx1 = mk_vehicle("gameobjects/gameobject_mechsuit_01", 5, 6, 1000, "both")
B.tick(0.05) -- 活车记录
check(#EXPL_LOG == 0, "T3: alive mech does not explode")
-- 烧毁 decay 致死边沿
mhs1.hitpoints_real = -500
mhs1.hitpoints = -500
mhs1.is_dead = true
B.tick(0.05)
check(#EXPL_LOG == 1 and EXPL_LOG[1].dmg == 800 and approx(EXPL_LOG[1].rad, 7.5), "T3: medium nuke triggers once (800 / 7.5m)")
B.tick(0.05)
B.tick(0.05)
check(#EXPL_LOG == 1, "T3: dead wreck never explodes a second time")

-- hellbomb 模式 + HealthComponent.command_master 直接击杀边沿（也不重爆）
clear_logs()
PARAMS.k14_nuke_mode = "hellbomb"
local m2, mv2, mhs2 = mk_vehicle("gameobjects/gameobject_infantryvehicle_cannon", 12, 14, 1000, "both")
B.tick(0.05)
HealthComponent:command_master(m2, COMPS.health.master[m2], "do_damage", { power = 3000, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(#EXPL_LOG == 1 and EXPL_LOG[1].dmg == 2500 and approx(EXPL_LOG[1].rad, 15.0), "T3: hellbomb nuke triggers on direct kill (2500 / 15m)")
B.tick(0.05)
check(#EXPL_LOG == 1, "T3: subsequent tick after direct kill does not double-nuke")

-- 敌方 IFV 死亡绝不核爆
clear_logs()
local ifv, ifv_hs = mk_enemy("characters/cyborg_ifv/cyborg_ifv", 20, 20, 160)
add_comp(ifv, "vehicle", {}, "both") -- 即使强塞进 vehicle 也不进白名单
B.tick(0.05)
ifv_hs.hitpoints_real = 0
ifv_hs.is_dead = true
B.tick(0.05)
check(#EXPL_LOG == 0, "T3: enemy cyborg_ifv NEVER triggers vehicle nuke")

-- 关闭时已死的车，事后切开核爆不追溯引爆
clear_logs()
PARAMS.k14_nuke_mode = "off"
local m3, mv3, mhs3 = mk_vehicle("gameobjects/gameobject_bike_01", 30, 30, 600, "both")
B.tick(0.05)
mhs3.hitpoints_real = -300
mhs3.is_dead = true
B.tick(0.05)
check(#EXPL_LOG == 0, "T3: nuke off -> no explosion")
PARAMS.k14_nuke_mode = "hellbomb"
B.tick(0.05)
check(#EXPL_LOG == 0, "T3: turning nuke on does not retroactively explode already-dead wreck")

-- ============================================================================
-- T4: E078 载具能量护盾（扣盾 / 不重扣 slave / 穿透比例 / 脱战回充 / SH-20+SH-32 继承 / HUD / 清零）
-- ============================================================================
clear_logs()
clear_world()
PARAMS = { k14_shield = 600, k14_shield_delay = 4, k14_shield_inherit_on = false }
local sv1, svst1, svhs1, svseat1 = mk_vehicle("gameobjects/gameobject_infantryvehicle", 0, 0, 1000, "both")
local drv1, dcs1, dhs1, dinv1 = mk_player("drv1", 0, 0, 100, 100, true)
svseat1.seated_units[1] = drv1
dcs1.current_seat_unit = sv1
B.tick(0.05)
check(C._k14_veh_shields[sv1] and approx(C._k14_veh_shields[sv1].cur, 600) and approx(C._k14_veh_shields[sv1].max, 600), "T4: vehicle shield initialized to 600/600")

-- 命中 200（无视甲）：盾 600->400，车血仍 1000，同帧 command_slave 不重扣盾且收到 0 伤，触发蓝闪特效
clear_logs()
HealthComponent:command_master(sv1, COMPS.health.master[sv1], "do_damage", { power = 200, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(approx(C._k14_veh_shields[sv1].cur, 400), "T4: 200 dmg deducts shield once (600->400, slave did not double deduct)")
check(svhs1.hitpoints_real == 1000, "T4: fully absorbed hit deals 0 hull HP damage")
check(HealthComponent._last_slave_dmg == 0, "T4: slave sees 0 dmg for fully shielded hit")
check(#FX_LOG >= 1, "T4: shield hit particle/surface feedback triggered")

-- HUD 检查（坐车潜兵看到「车盾 400/600」）
local hlines = collect_hud_texts()
local found_sh_hud = false
for _, s in ipairs(hlines) do
	if s == "车盾 400/600" then found_sh_hud = true end
end
check(found_sh_hud, "T4: HUD shows '车盾 400/600' for seated local player")

-- 跳弹（10 伤害 < 20 护甲）：不扣盾
HealthComponent:command_master(sv1, COMPS.health.master[sv1], "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
check(approx(C._k14_veh_shields[sv1].cur, 400), "T4: armor-deflected hit does not waste shield")

-- 破盾穿透（500 伤害 vs 400 剩盾）：盾清 0，余 100 穿入车身 (1000->900)
HealthComponent:command_master(sv1, COMPS.health.master[sv1], "do_damage", { power = 500, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(approx(C._k14_veh_shields[sv1].cur, 0), "T4: shield depleted to 0")
check(approx(svhs1.hitpoints_real, 900, 0.5), "T4: remaining 100 damage bleeds to hull (1000->900)")

-- 脱战回充：2 秒内不回，4 秒后回充 150/s
SIM_TIME = SIM_TIME + 2.0
B.tick(1.0)
check(approx(C._k14_veh_shields[sv1].cur, 0), "T4: no recharge during 4s delay")
SIM_TIME = SIM_TIME + 2.5
B.tick(1.0)
check(approx(C._k14_veh_shields[sv1].cur, 150), "T4: recharges 150/s after delay elapsed")

-- 继承乘员 SH-20 Mk3 (100) + SH-32 Mk2 (150)（即便基础盾=0）
PARAMS.k14_shield = 0
PARAMS.k14_shield_inherit_on = true
local bp20 = { _path = "equipment/equipment_shield_generator_pack_01", _alive = true, _upg = 2 }
add_comp(bp20, "upgradeable", { upgrade_value = 2 }, "both")
dinv1.backpack = bp20
local gun1, gcs1, ghs1, ginv1 = mk_player("gun1", 0, 0, 100, 100, true)
local bp32 = { _path = "equipment/equipment_projected_shield_backpack_01", _alive = true, _upg = 1 }
add_comp(bp32, "upgradeable", { upgrade_value = 1 }, "both")
ginv1.backpack = bp32
svseat1.seated_units[2] = gun1
SIM_TIME = SIM_TIME + 5.0
B.tick(0.05)
check(approx(C._k14_veh_shields[sv1].max, 250), "T4: inherits SH-20 Mk3 (100) + SH-32 Mk2 (150) = 250")

-- 交战中防上下车反复白嫖满盾
HealthComponent:command_master(sv1, COMPS.health.master[sv1], "do_damage", { power = 200, angle_incidence = 0, angle_hit = 0, armorignore = true })
local post_hit_cur = C._k14_veh_shields[sv1].cur
svseat1.seated_units[2] = nil
B.tick(0.05)
svseat1.seated_units[2] = gun1
B.tick(0.05)
check(C._k14_veh_shields[sv1].cur <= post_hit_cur + 1e-4, "T4: re-boarding in combat does not exploit instant full shield")

-- 敌方 IFV 绝无护盾
local ifv2, ifv2_hs = mk_enemy("characters/cyborg_ifv/cyborg_ifv", 10, 10, 160)
add_comp(ifv2, "vehicle", {}, "both")
B.tick(0.05)
check(C._k14_veh_shields[ifv2] == nil, "T4: enemy cyborg_ifv never gets shield")

-- 关掉 / play_blocked / 跨局清零
PARAMS.k14_shield = 0
PARAMS.k14_shield_inherit_on = false
B.tick(0.05)
check(next(C._k14_veh_shields) == nil, "T4: turning shield off clears shield table")
PARAMS.k14_shield = 600
B.tick(0.05)
check(C._k14_veh_shields[sv1] ~= nil, "T4: shield re-enabled")
B.reset_session(false)
check(next(C._k14_veh_shields) == nil, "T4: reset_session clears vehicle shields")

-- ============================================================================
-- T5: E079 坐车保留无人机（on_enter 只拦 true / on_exit 防白嫖装填 / force_dock=true 仍放行）
-- ============================================================================
clear_logs()
clear_world()
local dp1, dcs_p1, dhs_p1, dinv_p1 = mk_player("dp1", 0, 0, 100, 100, true)
local drone_bp = { _name = "drone_bp", _alive = true }
local ds_st = { force_dock = false, docked_timer = 5 }
add_comp(drone_bp, "drone_station", ds_st, "both")
dinv_p1.backpack = drone_bp

-- 开关关闭：on_enter 发 true，on_exit 发 false
PARAMS = { k14_keep_drone_on = false }
CharacterStateSeated.on_enter(dp1, { state = dcs_p1 }, nil, nil, comp_stub)
CharacterStateSeated.on_exit(dp1, { state = dcs_p1 }, nil, comp_stub)
local saw_t, saw_f = false, false
for _, c in ipairs(CMD_LOG) do
	if c.comp == "drone_station" and c.cmd == "set_force_dock" and c.data == true then saw_t = true end
	if c.comp == "drone_station" and c.cmd == "set_force_dock" and c.data == false then saw_f = true end
end
check(saw_t and saw_f, "T5: keep_drone off -> forwards set_force_dock true/false")

-- 开关打开：on_enter 仅拦 set_force_dock(true) 不拦 customization；on_exit 在 force_dock==false 时拦 false 防瞬时装填
clear_logs()
PARAMS.k14_keep_drone_on = true
CharacterStateSeated.on_enter(dp1, { state = dcs_p1 }, nil, nil, comp_stub)
CharacterStateSeated.on_exit(dp1, { state = dcs_p1 }, nil, comp_stub)
local saw_dock_any, saw_cust_enter, saw_cust_exit = false, false, false
for _, c in ipairs(CMD_LOG) do
	if c.comp == "drone_station" and c.cmd == "set_force_dock" then saw_dock_any = true end
	if c.comp == "customization" and c.cmd == "set_silhouette_visible" then saw_cust_enter = true end
	if c.comp == "customization" and c.cmd == "set_visible" then saw_cust_exit = true end
end
check(not saw_dock_any, "T5: keep_drone on -> suppresses set_force_dock(true) and redundant set_force_dock(false)")
check(saw_cust_enter and saw_cust_exit, "T5: keep_drone on -> forwards all other commands verbatim")

-- 若上车前已 force_dock=true（半途开开关），下车时放行 set_force_dock(false) 不卡死无人机
clear_logs()
ds_st.force_dock = true
CharacterStateSeated.on_exit(dp1, { state = dcs_p1 }, nil, comp_stub)
local saw_unlock = false
for _, c in ipairs(CMD_LOG) do
	if c.comp == "drone_station" and c.cmd == "set_force_dock" and c.data == false then saw_unlock = true end
end
check(saw_unlock, "T5: force_dock==true -> allows set_force_dock(false) on exit")

-- ============================================================================
-- T6: E080 上下车耗时倍率（8 载具基础+升级表 / >=0.05 下限 / 排舰桥空投舱 / 放回）
-- ============================================================================
PARAMS = { k14_seat_time = 0.15 }
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].seat_info[1].enter_time, 0.30), "T6: APC seat 1 enter_time 2.0*0.15=0.30")
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].seat_info[4].exit_time, 0.135), "T6: APC seat 4 exit_time 0.9*0.15=0.135")
check(approx(UNIT_MOD["gameobjects/gameobject_tankdestroyer_01"][1].seat_info[2].enter_time, 0.30), "T6: Bastion upgraded seat_info[2] scaled")
check(approx(UNIT_BASE["gameobjects/gameobject_mannable_turret_01"].seat_info[1].enter_time, 0.12), "T6: AT-47 enter_time 0.8*0.15=0.12")
check(approx(UNIT_MOD["gameobjects/gameobject_bike_01"][1].seat_info[2].enter_time, 0.05), "T6: tiny seat_time clamped >= 0.05 (0.2*0.15=0.03 -> 0.05)")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_menu"].seat_info[1].enter_time, 3.0), "T6: bridge drop pod gameobject_hellpod_menu UNTOUCHED")

-- 回默认与 play_blocked 放回原值
PARAMS = {}
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].seat_info[1].enter_time, 2.0), "T6: APC enter_time restored to 2.0")
check(approx(UNIT_MOD["gameobjects/gameobject_bike_01"][1].seat_info[2].enter_time, 0.2), "T6: Bike upgraded seat_info restored to 0.2")

-- ============================================================================
-- T7: E081 只有一辆车（锁 vehicle 槽 / 不锁其他与豁免 / 房主追踪死亡倒数重投 / 客机仅 HUD）
-- ============================================================================
clear_logs()
clear_world()
B.reset_session(false)
local up1, ucs1, uhs1, uinv1 = mk_player("up1", 50, 60, 100, 100, true)
uinv1.stratagems = {
	{ id = 1, blocked = nil }, -- reinforce (exempt)
	{ id = 2, blocked = nil }, -- exosuit (vehicle)
	{ id = 3, blocked = nil }, -- apc (vehicle)
	{ id = 4, blocked = nil }, -- airstrike (offensive)
	{ id = 5, blocked = nil }, -- AT-47 (defensive)
}
PARAMS = { k14_unique_on = true, k14_unique_respawn = 30, starter_veh = "none" }
B.tick(0.05)
check(uinv1.stratagems[2].blocked == nil, "T7: starter_veh=none -> does not lock vehicle slots")

PARAMS.starter_veh = "apc"
CustomModifiersMod.starter_veh_done = true
B.tick(0.05)
check(uinv1.stratagems[1].blocked == nil, "T7: reinforce exempt slot stays unlocked")
check(uinv1.stratagems[2].blocked == true and uinv1.stratagems[3].blocked == true, "T7: vehicle slots (exosuit/apc) locked via K12 slot_block framework")
check(uinv1.stratagems[4].blocked == nil and uinv1.stratagems[5].blocked == nil, "T7: offensive & AT-47 defensive slots stay unlocked")
check(C._k14_unique.phase == "wait_spawn", "T7: host enters wait_spawn after starter_veh_done")

-- 唯一 APC 落地 -> 被追踪 -> 死亡 -> 30s 倒数 + HUD -> 房主重投 -> 新车恢复 alive
local uapc, _, uapc_hs = mk_vehicle("gameobjects/gameobject_infantryvehicle", 52, 60, 1000, "both")
B.tick(0.05)
check(C._k14_unique.phase == "alive" and C._k14_unique.veh_unit == uapc, "T7: unique APC tracked in alive phase")
uapc_hs.hitpoints_real = -1000
uapc_hs.is_dead = true
B.tick(0.05)
check(C._k14_unique.phase == "cooldown" and approx(C._k14_unique.respawn_rem, 30), "T7: dead APC starts 30s cooldown")
local uhud = collect_hud_texts()
local has_cd_hud = false
for _, s in ipairs(uhud) do
	if s == "唯一载具重生：30s" then has_cd_hud = true end
end
check(has_cd_hud, "T7: HUD displays '唯一载具重生：30s'")

B.tick(15.0)
check(#DROP_LOG == 0 and approx(C._k14_unique.respawn_rem, 15.0), "T7: mid-cooldown does not drop early")
B.tick(15.1)
check(#DROP_LOG == 1 and DROP_LOG[1].sname == "stratagem_apc", "T7: host respawns stratagem_apc after 30s")
check(DROP_LOG[1].pos ~= nil and Vector3.distance(DROP_LOG[1].pos, { x = 50, y = 60 }) >= 4.0 and Vector3.distance(DROP_LOG[1].pos, { x = 50, y = 60 }) <= 6.0, "T7: respawn drop is 4~6m safe distance from alive Helldiver")
check(C._k14_unique.phase == "wait_spawn", "T7: returns to wait_spawn after respawn drop")

-- 客机只显示倒数不调用 safe_drop_strat
clear_logs()
GAME_STATE.is_server = false
local uapc2, _, uapc2_hs = mk_vehicle("gameobjects/gameobject_infantryvehicle", 55, 60, 1000, "slave")
B.tick(0.05)
check(C._k14_unique.phase == "alive", "T7: client observes new APC alive")
uapc2_hs.hitpoints_real = -1000
uapc2_hs.is_dead = true
B.tick(0.05)
B.tick(35.0)
check(#DROP_LOG == 0, "T7: client NEVER calls safe_drop_strat")
GAME_STATE.is_server = true

-- 关掉 E081 -> 载具槽恢复原状
PARAMS.k14_unique_on = false
B.tick(0.05)
check(uinv1.stratagems[2].blocked == nil and uinv1.stratagems[3].blocked == nil, "T7: turning off unique mode restores vehicle slot.blocked")

-- ============================================================================
-- T8: E082 冲撞与机甲踩踏 + 免友伤（含全默认保持原版）
-- ============================================================================
clear_logs()
clear_world()
B.reset_session(false)
local apc_r = mk_vehicle("gameobjects/gameobject_infantryvehicle", 0, 0, 1000, "both")
local apc_turret_u = { _path = "gameobjects/gameobject_infantryvehicle_main_turret", _alive = true }
local fp1 = mk_player("fp1", 1, 0, 100, 100, true)
local e_small = mk_enemy("characters/bug_scout/bug_scout", 1, 0, 60)

-- 参数全默认（即使 ff_safe 默认 True）：绝不改原版 APC 冲撞友伤
PARAMS = {}
check(approx(B.damage_mult(GAME_STATE, fp1, { attacker_unit = apc_r, power = 100 }, "health"), 1.0), "T8: all-default keeps vanilla APC friendly-fire crush (1.0)")

-- 开冲撞倍率 4.0 + 速度门槛 0.3
PARAMS = { k14_ram_mult = 4.0, k14_ram_speed = 0.3, k14_stomp_ff_safe_on = true }
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].vehicle_info.explosive_info.center_power, 400), "T8: APC ram center_power 100*4=400")
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].vehicle_info.explosion_min_speed, 0.15), "T8: APC ram min_speed 0.5*0.3=0.15")
check(approx(UNIT_BASE["gameobjects/gameobject_tankdestroyer_01"].vehicle_info.explosion_min_speed, 0.3), "T8: Bastion ram min_speed 1.0*0.3=0.3")
check(approx(B.damage_mult(GAME_STATE, fp1, { attacker_unit = apc_r, power = 400 }, "health"), 0.0), "T8: ff_safe=true blocks APC hull ramming damage to teammate")
check(approx(B.damage_mult(GAME_STATE, fp1, { attacker_unit = apc_r, power = 400 }, "shield"), 0.0), "T8: ff_safe=true also blocks APC ramming damage to teammate shield")
check(approx(B.damage_mult(GAME_STATE, e_small, { attacker_unit = apc_r, power = 400 }, "health"), 1.0), "T8: enemy still takes full APC ramming damage")
check(approx(B.damage_mult(GAME_STATE, fp1, { attacker_unit = apc_turret_u, power = 150 }, "health"), 1.0), "T8: APC child turret gunfire FF untouched")

PARAMS.k14_stomp_ff_safe_on = false
check(approx(B.damage_mult(GAME_STATE, fp1, { attacker_unit = apc_r, power = 400 }, "health"), 1.0), "T8: ff_safe=false allows APC ramming FF")

-- 机甲重步踩踏：每 0.2s 一次一只小怪、不踩重甲/IFV/Boss、不踩队友
clear_logs()
clear_world()
PARAMS = { k14_stomp_on = true, k14_stomp_ff_safe_on = true }
local smech, _, _, sseat, smover = mk_vehicle("gameobjects/gameobject_mechsuit_01", 0, 0, 1000, "both")
local sdrv = mk_player("sdrv", 0, 0, 100, 100, true)
local smate = mk_player("smate", 0.7, 0, 100, 100, true)
sseat.seated_units[1] = sdrv
local e_ifv = mk_enemy("characters/cyborg_ifv/cyborg_ifv", 0.4, 0, 160)
local e_boss = mk_enemy("characters/bug_boss/bug_boss", 0.5, 0, 250000)
local e_scout = mk_enemy("characters/bug_scout/bug_scout", 1.0, 0, 60)
local e_war = mk_enemy("characters/bug_warrior/bug_warrior", 1.4, 0, 350)

-- 静止时不踩
smover.move_speed = 0
B.tick(0.25)
check(#IFACE_LOG == 0, "T8: stationary mech does not stomp")

-- 移动时每 0.2s 只踩最近的 1 只小怪（bug_scout），跳过更近的 IFV / Boss / 队友，也不一次踩两只
smover.move_speed = 4.0
B.tick(0.25)
check(#IFACE_LOG == 1, "T8: mech stomp hits strictly 1 target per 0.2s tick (no batch kill)")
check(IFACE_LOG[1].u == e_scout and IFACE_LOG[1].iface == "damageable" and IFACE_LOG[1].cmd == "do_damage", "T8: stomped closest small enemy (bug_scout), skipped IFV/Boss/teammate")
check(IFACE_LOG[1].data.angle_incidence == 0 and IFACE_LOG[1].data.angle_hit == 0 and IFACE_LOG[1].data.power >= 300 and IFACE_LOG[1].data.owner_unit == sdrv, "T8: stomp do_damage has valid required fields & driver owner_unit")

-- 关免友伤且队友比小怪近时可踩队友
clear_logs()
PARAMS.k14_stomp_ff_safe_on = false
B.tick(0.25)
check(#IFACE_LOG == 1 and IFACE_LOG[1].u == smate, "T8: ff_safe=false allows stomping non-pilot teammate")

-- ============================================================================
-- T9: E083 炮塔与载具转向提速（四类方向 + 指数钳位 + 摩托封顶 2.5x + 还原）
-- ============================================================================
PARAMS = { k14_turn_mult = 4.0 }
C.sync_strat_layer()
-- 指数 lerp（越小越快）：v^4
check(approx(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].vehicle_info.turn_speed, 0.0625), "T9: Walker exp turn 0.5^4=0.0625")
check(approx(UNIT_BASE["gameobjects/gameobject_mannable_turret_01"].vehicle_info.turn_speed, math.pow(0.6, 4)), "T9: AT-47 base exp turn 0.6^4")
check(approx(UNIT_MOD["gameobjects/gameobject_mannable_turret_01"][1].vehicle_info.turn_speed, math.pow(0.4, 4)), "T9: AT-47 Mk2 exp turn 0.4^4")
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle_main_turret"].stationary_info.turn_speed, math.pow(0.4, 4)), "T9: APC main turret exp turn 0.4^4")
check(approx(UNIT_MOD["gameobjects/gameobject_infantryvehicle_main_turret"][1].stationary_info.turn_speed, math.pow(0.3, 4)), "T9: APC main turret Mk3 exp turn 0.3^4")
check(approx(UNIT_BASE["gameobjects/gameobject_tankdestroyer_turret"].stationary_info.turn_speed, math.pow(0.7, 4)), "T9: Bastion turret exp turn 0.7^4")
check(approx(UNIT_BASE["gameobjects/gameobject_empty_stationary_weapon"].stationary_info.turn_speed, 0.0005), "T9: extreme exp turn clamped >= 0.0005 (0.1^4=0.0001 -> 0.0005)")
-- 线性底盘（越大越快）与摩托封顶 2.5x
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].vehicle_info.turn_speed, 220), "T9: APC linear turn 55*4=220")
check(approx(UNIT_MOD["gameobjects/gameobject_infantryvehicle"][2].vehicle_info.turn_speed, 280), "T9: APC Mk3 linear turn 70*4=280")
check(approx(UNIT_BASE["gameobjects/gameobject_bike_01"].vehicle_info.turn_speed, 250), "T9: Bike chassis capped at 2.5x (100*2.5=250, not 400)")
-- 自动炮台线性提速
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].turret_info.turn_speed_target, 0.76), "T9: Minigun auto-turret 0.19*4=0.76")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_railcannon_turret"].turret_info.turn_speed_target, 0.92), "T9: Railcannon auto-turret 0.23*4=0.92")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_grenade_turret"].turret_info.turn_speed_target, 0.92), "T9: Grenade auto-turret 0.23*4=0.92")
-- 敌方完全不受影响
check(approx(UNIT_BASE["characters/cyborg_ifv/cyborg_ifv"].vehicle_info.turn_speed, 40), "T9: enemy IFV turn untouched")
check(approx(UNIT_BASE["gameobjects/enemy_tesla_01"].turret_info.turn_speed_target, 0.5), "T9: enemy_tesla_01 untouched")

PARAMS = {}
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].vehicle_info.turn_speed, 0.5), "T9: Walker turn restored to 0.5")
check(approx(UNIT_BASE["gameobjects/gameobject_bike_01"].vehicle_info.turn_speed, 100), "T9: Bike turn restored to 100")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].turret_info.turn_speed_target, 0.19), "T9: Auto-turret turn restored to 0.19")

-- ============================================================================
-- T10: E084 机甲弹舱与火箭舱扩容（表层 + BetterGear 洋葱 + Walker 外置储备 <=8）
-- ============================================================================
-- 10a) 主/副臂弹匣 + BetterGear 剥洋葱协调
BG_ACTIVE = true
WorldManager.update(WorldManager, 0.05)
check(UNIT_BASE["gameobjects/gameobject_mechsuit_02_autocannon_arm"].weapon_info.magazine_capacity == 125, "T10: BG halves Obsidian mag 250->125")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_03_cannon"].weapon_info.magazine_capacity == 15, "T10: BG 1.5x Lumberer cannon 10->15")
PARAMS = { k14_rocket_mult = 2.0 }
C.sync_strat_layer()
check(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].weapon_info.magazine_capacity == 2000, "T10: Walker mag 1000*2=2000")
check(UNIT_MOD["gameobjects/gameobject_mechsuit_01"][1].weapon_info.magazine_capacity == 4000, "T10: Walker Mk2 mag 2000*2=4000")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_02_autocannon_arm"].weapon_info.magazine_capacity == 250, "T10: BG(0.5) * E084(2.0) Obsidian mag = 250")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_03_cannon"].weapon_info.magazine_capacity == 30, "T10: BG(1.5) * E084(2.0) Lumberer cannon = 30")
-- 关 BG 保留 E084
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
check(UNIT_BASE["gameobjects/gameobject_mechsuit_02_autocannon_arm"].weapon_info.magazine_capacity == 500, "T10: BG off keeps E084 250*2=500")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_03_cannon"].weapon_info.magazine_capacity == 20, "T10: BG off keeps E084 10*2=20")
-- 关 E084 回真原版
PARAMS = {}
C.sync_strat_layer()
check(UNIT_BASE["gameobjects/gameobject_mechsuit_02_autocannon_arm"].weapon_info.magazine_capacity == 250, "T10: all off restores Obsidian 250")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_03_cannon"].weapon_info.magazine_capacity == 10, "T10: all off restores Lumberer 10")

-- 10b) Walker 火箭舱外置储备：2.0x = 16 发，num_grenades 永远 <= 8，骨骼索引永远 1..8
clear_world()
B.reset_session(false)
ROCKET_LAUNCH_LOG = {}
PARAMS = { k14_rocket_mult = 2.0 }
local wk, _, _, wk_seat = mk_vehicle("gameobjects/gameobject_mechsuit_01", 0, 0, 1000, "both")
local wk_drv, wk_dcs = mk_player("wk_drv", 0, 0, 100, 100, true)
wk_seat.seated_units[1] = wk_drv
wk_dcs.current_seat_unit = wk
local ei_st = { num_grenades = 8 }
local ei_ctx = add_comp(wk, "exosuit_inventory", ei_st, "both")
ExosuitInventoryComponent:setup_master(wk, ei_ctx, {})
check(ei_st.num_grenades == 8 and C._k14_rocket_res[wk].rem == 8, "T10: Walker 2.0x setup_master -> 8 in pod + 8 reserve")

-- 检验 HUD 显示储备
local rhud = collect_hud_texts()
local has_rkt_hud = false
for _, s in ipairs(rhud) do
	if s == "机甲火箭储备：+8（总 16 发）" then has_rkt_hud = true end
end
check(has_rkt_hud, "T10: HUD shows '机甲火箭储备：+8（总 16 发）'")

local max_seen_gren = 0
for shot = 1, 17 do
	ExosuitInventoryComponent:command_master(wk, ei_ctx, "launch_grenade", nil)
	if ei_st.num_grenades > max_seen_gren then max_seen_gren = ei_st.num_grenades end
end
check(#ROCKET_LAUNCH_LOG == 16, "T10: 2.0x fires exactly 16 rockets (17th is empty)")
check(max_seen_gren <= 8, "T10: num_grenades NEVER exceeds 8")
check(ei_st.num_grenades == 0 and C._k14_rocket_res[wk].rem == 0, "T10: pod and reserve both 0 after 16 shots")

-- set_full_ammo 补满舱内与储备
ExosuitInventoryComponent:command_master(wk, ei_ctx, "set_full_ammo", nil)
check(ei_st.num_grenades == 8 and C._k14_rocket_res[wk].rem == 8, "T10: set_full_ammo refills both pod(8) and reserve(8)")

-- 1.5x = 12 发、3.0x = 24 发
ROCKET_LAUNCH_LOG = {}
PARAMS.k14_rocket_mult = 1.5
ExosuitInventoryComponent:setup_master(wk, ei_ctx, {})
for _ = 1, 15 do ExosuitInventoryComponent:command_master(wk, ei_ctx, "launch_grenade", nil) end
check(#ROCKET_LAUNCH_LOG == 12, "T10: 1.5x fires exactly 12 rockets")

ROCKET_LAUNCH_LOG = {}
PARAMS.k14_rocket_mult = 3.0
ExosuitInventoryComponent:setup_master(wk, ei_ctx, {})
for _ = 1, 26 do ExosuitInventoryComponent:command_master(wk, ei_ctx, "launch_grenade", nil) end
check(#ROCKET_LAUNCH_LOG == 24, "T10: 3.0x fires exactly 24 rockets")

-- play_blocked / 调回 1.0 立即停止补发并隐藏 HUD；非步行者机甲（黑曜石）不受影响
ExosuitInventoryComponent:setup_master(wk, ei_ctx, {})
PLAY_BLOCKED = true
ROCKET_LAUNCH_LOG = {}
for _ = 1, 12 do ExosuitInventoryComponent:command_master(wk, ei_ctx, "launch_grenade", nil) end
check(#ROCKET_LAUNCH_LOG == 8, "T10: play_blocked reverts Walker rockets to vanilla 8")
PLAY_BLOCKED = false

ExosuitInventoryComponent:setup_master(wk, ei_ctx, {})
PARAMS.k14_rocket_mult = 1.0
local rhud_off = collect_hud_texts()
local any_rkt_hud = false
for _, s in ipairs(rhud_off) do
	if s:find("机甲火箭储备", 1, true) then any_rkt_hud = true end
end
check(not any_rkt_hud, "T10: HUD hides when k14_rocket_mult returns to 1.0")
local obs_u = mk_vehicle("gameobjects/gameobject_mechsuit_02", 0, 0, 1000, "both")
local obs_ei = { num_grenades = 8 }
local obs_ctx = add_comp(obs_u, "exosuit_inventory", obs_ei, "both")
PARAMS.k14_rocket_mult = 2.0
ExosuitInventoryComponent:setup_master(obs_u, obs_ctx, {})
check(C._k14_rocket_res[obs_u] == nil, "T10: Obsidian mech not given Walker rocket reserve")

-- ============================================================================
-- T11: 组合边界（E076+E077 核爆保命 / 既有无敌不剥离 / 抛错还原 / 100 次不累乘 / play_blocked 表层还原）
-- ============================================================================
clear_logs()
clear_world()
B.reset_session(false)
PARAMS = { k14_eject_on = true, k14_eject_hp = 0.5, k14_nuke_mode = "hellbomb" }
local cp1, ccs1, chs1 = mk_player("cp1", 0, 0, 100, 100, true)
local cv1, _, cvhs1 = mk_vehicle("gameobjects/gameobject_infantryvehicle", 0, 0, 1000, "both")
B.tick(0.05)
ccs1.current_state = CharacterStateSeated
ccs1.current_seat_unit = cv1
ccs1.current_seat_index = 1
ccs1.current_seat_unit_health_state = cvhs1
-- 载具被击毁触发核爆 + 乘员弹射
HealthComponent:command_master(cv1, COMPS.health.master[cv1], "do_damage", { power = 3000, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(#EXPL_LOG == 1 and EXPL_LOG[1].dmg == 2500, "T11: E076+E077 combo vehicle explodes")
CharacterStateSeated.update(cp1, { state = ccs1, _comp = comp_stub }, 0.05, comp_stub)
check(chs1.invincible == true, "T11: ejected pilot has immediate invincibility")
-- 核爆 2500 伤害打到刚弹出的潜兵身上 -> 0 伤存活！
chs1.hitpoints_real = 50
chs1.hitpoints = 50
HealthComponent:command_master(cp1, COMPS.health.master[cp1], "do_damage", { power = 2500, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(chs1.hitpoints_real == 50 and not chs1.is_dead, "T11: ejected pilot survives 2500-dmg hellbomb nuke via 1.8s invincibility")

-- 既有无敌（如无敌模式）在 1.8s 到期后不被剥离
local cp2, ccs2, chs2 = mk_player("cp2", 0, 0, 100, 100, true)
chs2.invincible = true
ccs2.current_state = CharacterStateSeated
ccs2.current_seat_unit = cv1
ccs2.current_seat_index = 2
ccs2.current_seat_unit_health_state = cvhs1
CharacterStateSeated.update(cp2, { state = ccs2, _comp = comp_stub }, 0.05, comp_stub)
SIM_TIME = SIM_TIME + 2.5
B.tick(0.05)
check(chs2.invincible == true, "T11: pre-existing invincible=true NOT stripped after eject expiry")

-- E079 抛错必还原 EntityAux.queue_command_master
local saved_qcm = EntityAux.queue_command_master
local orig_enter_wrapped = CharacterStateSeated.on_enter
-- 模拟原函数抛错：直接在 with_overrides 下验还原
local ok_err = pcall(C.with_overrides, EntityAux, { queue_command_master = function() end }, function() error("boom") end)
check(not ok_err and EntityAux.queue_command_master == saved_qcm, "T11: with_overrides restores EntityAux.queue_command_master on error")

-- 100 次反复 sync_strat_layer 不累乘 + play_blocked 自动放回原版
PARAMS = { k14_seat_time = 0.5, k14_ram_mult = 3.0, k14_ram_speed = 0.5, k14_turn_mult = 2.0, k14_rocket_mult = 2.0 }
for _ = 1, 100 do
	SP.set_ctl_layer(select(1, C.build_strat_layer()), "force_" .. tostring(_))
end
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].seat_info[1].enter_time, 1.0), "T11: 100x apply no accumulation (seat_time)")
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].vehicle_info.explosive_info.center_power, 300), "T11: 100x apply no accumulation (ram_mult)")
check(approx(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].vehicle_info.turn_speed, 0.25), "T11: 100x apply no accumulation (exp turn 0.5^2=0.25)")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].weapon_info.magazine_capacity == 2000, "T11: 100x apply no accumulation (rocket mag)")

PLAY_BLOCKED = true
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].seat_info[1].enter_time, 2.0), "T11: play_blocked restores seat_time")
check(approx(UNIT_BASE["gameobjects/gameobject_infantryvehicle"].vehicle_info.explosive_info.center_power, 100), "T11: play_blocked restores ram_mult")
check(approx(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].vehicle_info.turn_speed, 0.5), "T11: play_blocked restores turn_speed")
check(UNIT_BASE["gameobjects/gameobject_mechsuit_01"].weapon_info.magazine_capacity == 1000, "T11: play_blocked restores magazine_capacity")
PLAY_BLOCKED = false

-- 跨局清理
B.reset_session(true)
check(next(C._k14_rocket_res) == nil and next(C._k14_eject_inv) == nil and next(C._k14_nuked) == nil and next(C._k14_veh_shields) == nil, "T11: reset_session clears all K14 unit caches")

-- ============================================================================
-- T12: K15 晚到补装（踩坑 #1）与己方防御设施白名单（严排 enemy_tesla_01）
-- ============================================================================
local WP = WeaponParamsMod
local K15_TURRET_ROF_SEEN = {}
local K15_LAUNCH_ROF_SEEN = {}
local K15_SPAWNED_PROJ = nil

-- 延后定义 K15 涉及的全部游戏类（此前均未存在）
TurretComponent = {
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "time_to_die" and type(ctx) == "table" and type(ctx.state) == "table" then
			ctx.state.time_to_die = true
		end
	end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			K15_TURRET_ROF_SEEN["m"] = ctx.state.round_delay
			if ctx.state._force_err then error("turret_um_err") end
		end
	end,
	update_slaves = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			K15_TURRET_ROF_SEEN["s"] = ctx.state.round_delay
		end
	end,
}

LauncherTurretComponent = {
	entity_spawner = {
		spawn_entity = function(self, path, ...)
			local p = { _path = path, _alive = true }
			K15_SPAWNED_PROJ = p
			return p
		end,
	},
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "time_to_die" and type(ctx) == "table" and type(ctx.state) == "table" then
			ctx.state.time_to_die = true
		end
	end,
	do_fire = function(self, unit, st)
		return self.entity_spawner:spawn_entity("equipment/equipment_impact_grenade_02")
	end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			K15_LAUNCH_ROF_SEEN["m"] = ctx.state.round_delay
		end
	end,
}

TeslaComponent = {
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "stop_attacking" and type(ctx) == "table" and type(ctx.state) == "table" then
			ctx.state.active = false
			ctx.state.time_to_die = true
		end
	end,
}

DroneStationComponent = {
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "drone_reload" and type(ctx) == "table" and type(ctx.state) == "table" then
			if (ctx.state.num_uses or 1) > 0 and not ctx.state.force_dock then
				ctx.state.docked_timer = 10
			end
		end
	end,
	update_masters = function(self, entities, dt)
		for _, ctx in pairs(entities) do
			if ctx.state.docked_timer and ctx.state.docked_timer >= 0 then
				ctx.state.docked_timer = ctx.state.docked_timer - dt
			end
		end
	end,
}

-- E093 MinedropComponent 真实上值 var_0_0 = 5
local _fake_md_cap = 5
MinedropComponent = {
	setup_slave = function(self)
		return _fake_md_cap
	end,
}
local function read_md_cap() return _fake_md_cap end

-- E094/E095 MineComponent 共享真实上值 var_0_2 = 0.3（setup_master 与 update_masters 共享同一上值）
local _fake_mine_rad = 0.3
local RESUMED_MINES = {}
MineComponent = {
	groups = {},
	_paused = {},
	is_paused = function(self, u) return self._paused[u] == true end,
	setup_master = function(self)
		return _fake_mine_rad
	end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			if ctx.state._will_explode_m then
				ctx.state.has_exploded = true
				ctx.state._will_explode_m = nil
			end
		end
		return _fake_mine_rad
	end,
	update_slaves = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			if ctx.state._will_explode then
				ctx.state.has_exploded = true
				ctx.state._will_explode = nil
			end
		end
	end,
}
GAME_STATE.entity_manager.components.mine = MineComponent
GAME_STATE.entity_manager.resume_all_components = function(self, u)
	RESUMED_MINES[#RESUMED_MINES + 1] = u
	MineComponent._paused[u] = false
end
MineComponent.entity_manager = GAME_STATE.entity_manager

StateGame = {
	on_killed = function(self, victim, attacker, owner) end,
	rpc_add_to_stat = function(self, sender, player_unit, killed_unit, attacker_unit, stat_name) end,
}

-- 同步挂上 WeaponParamsMod 的 LoadoutSettings.get_upgraded_settings 拦截
WP.hook_all()

LOGS = {}
B.tick(0.05)
check(TurretComponent._hb_ctl_k15_tc_cm == true and TurretComponent._hb_ctl_k15_tc_um == true and TurretComponent._hb_ctl_k15_tc_us == true, "T12: TurretComponent K15 hooks late-installed")
check(LauncherTurretComponent._hb_ctl_k15_ltc_cm == true and LauncherTurretComponent._hb_ctl_k15_ltc_um == true and LauncherTurretComponent._hb_ctl_k15_ltc_df == true, "T12: LauncherTurretComponent K15 hooks late-installed")
check(TeslaComponent._hb_ctl_k15_tesla_cm == true, "T12: TeslaComponent K15 hook late-installed")
check(DroneStationComponent._hb_ctl_k15_dsc_cm == true and DroneStationComponent._hb_ctl_k15_dsc_um == true, "T12: DroneStationComponent K15 hooks late-installed")
check(StateGame._hb_ctl_k15_sg_ok == true and StateGame._hb_ctl_k15_sg_stat == true, "T12: StateGame K15 kill hooks late-installed")
check(MineComponent._hb_ctl_k15_mc_us == true and MineComponent._hb_ctl_k15_mc_um == true, "T12: MineComponent K15 hooks late-installed")

local k15_log_n = 0
for _, l in ipairs(LOGS) do
	if l.msg:find("k15_", 1, true) then k15_log_n = k15_log_n + 1 end
end
check(k15_log_n == 13, "T12: all 13 K15 hook install logs emitted once (got " .. tostring(k15_log_n) .. ")")
LOGS = {}
B.tick(0.05)
local k15_log_again = 0
for _, l in ipairs(LOGS) do
	if l.msg:find("k15_", 1, true) then k15_log_again = k15_log_again + 1 end
end
check(k15_log_again == 0, "T12: K15 hook installation idempotent on subsequent ticks")

-- 白名单校验：5 己方防御设施入列，严排敌方 enemy_tesla_01 与载具
for _, entry in ipairs(C.K15_DEFENSE_UNIT_LIST) do
	check(C.is_player_defense({ _path = entry.path, _alive = true }), "T12: defense whitelist accepts " .. entry.path)
end
check(not C.is_player_auto_turret({ _path = C.K15_TESLA_PATH, _alive = true }), "T12: tesla excluded from auto_turret list")
check(C.is_player_tesla({ _path = C.K15_TESLA_PATH, _alive = true }), "T12: player tesla identified")
check(not C.is_player_defense({ _path = "characters/illuminate_summon/enemy_tesla_01", _alive = true }), "T12: enemy_tesla_01 (illuminate_summon) strictly excluded")
check(not C.is_player_defense({ _path = "gameobjects/enemy_tesla_01", _alive = true }), "T12: enemy_tesla_01 strictly excluded")
check(not C.is_player_defense({ _path = "gameobjects/gameobject_mechsuit_01", _alive = true }), "T12: mechsuit excluded from defense list")

-- 辅助：构造炮台/电塔实体
local function mk_defense(path, comp_name, x, y, hp, side)
	side = side or "both"
	local cfg = UNIT_BASE[path] or {}
	local max_hp = hp or (cfg.health_info and cfg.health_info.health) or 400
	local ttl_v = (cfg.ttl_info and cfg.ttl_info.time_until_dead) or 120
	local u = { _path = path, _alive = true, _owned = (side ~= "slave"), x = x or 0, y = y or 0, z = 0 }
	local hs = { hitpoints = max_hp, hitpoints_real = max_hp, max_hitpoints = max_hp, constitution = 0, is_dead = false }
	local dst = { time_to_die = false, out_of_ammo = false, round_delay = 0.05 }
	local ttl_m = { time_until_dead = ttl_v, infinite_time = false }
	local ttl_s = { time_until_dead = ttl_v, infinite_time = false }
	add_comp(u, "health", hs, side)
	add_comp(u, comp_name, dst, side)
	if side == "both" or side == "master" then
		COMPS.time_to_live.master[u] = { state = ttl_m, settings = cfg }
	end
	if side == "both" or side == "slave" then
		COMPS.time_to_live.slave[u] = { state = ttl_s, settings = cfg }
	end
	return u, dst, hs, ttl_m, ttl_s
end

-- ============================================================================
-- T13: E085 防御设施寿命三档 + E086 续航倍率与索敌/射程同步拉长
-- ============================================================================
do
clear_logs()
clear_world()
B.reset_session(false)
PARAMS = { k15_life_mode = "vanilla", k15_ammo_mult = 2.0, k15_range_mult = 2.0 }
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].ttl_info.time_until_dead, 240), "T13: E086 ammo_mult=2.0 doubles minigun ttl 120->240")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_railcannon_turret"].ttl_info.time_until_dead, 240), "T13: E086 ammo_mult=2.0 doubles railcannon ttl")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"].ttl_info.time_until_dead, 150), "T13: E086 ammo_mult does NOT alter tesla ttl")
check(approx(UNIT_BASE["characters/illuminate_summon/enemy_tesla_01"].ttl_info.time_until_dead, 8), "T13: enemy_tesla_01 ttl untouched")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].turret_info.check_for_enemies_radius, 32), "T13: E086 minigun check radius 16*2=32")
check(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].weapon_info.range >= 32, "T13: E086 minigun weapon_info.range raised to cover 32m (" .. tostring(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].weapon_info.range) .. ")")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_railcannon_turret"].weapon_info.range, 50), "T13: E086 railcannon weapon_info.range stays 50 (already enough)")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_grenade_turret"].turret_info.check_for_enemies_radius, 28), "T13: E086 grenade check radius 14*2=28")

-- fixed 模式：ammo_mult 失效，全 5 项均固定为 45s
PARAMS = { k15_life_mode = "fixed", k15_life_sec = 45, k15_ammo_mult = 3.0 }
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].ttl_info.time_until_dead, 45), "T13: E085 fixed 45s overrides minigun ttl and ignores ammo_mult")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"].ttl_info.time_until_dead, 45), "T13: E085 fixed 45s applies to player tesla")
check(approx(UNIT_BASE["characters/illuminate_summon/enemy_tesla_01"].ttl_info.time_until_dead, 8), "T13: E085 fixed does NOT touch enemy_tesla_01")

-- permanent 模式：表层 86400 + 原版 infinite_time 命令（主+从），死亡/空弹/关闭自动清 infinite_time=false
PARAMS = { k15_life_mode = "permanent" }
C.sync_strat_layer()
check(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].ttl_info.time_until_dead == 86400, "T13: E085 permanent sets table ttl=86400")
local dt1, dst1, dhs1, ttl_m1, ttl_s1 = mk_defense("gameobjects/gameobject_hellpod_minigun_turret", "turret", 0, 0, 400, "both")
local et1, _, _, ettl_m, ettl_s = mk_defense("characters/illuminate_summon/enemy_tesla_01", "tesla", 5, 0, 300, "both")
clear_logs()
B.tick(0.05)
local inf_m, inf_s, inf_enemy = false, false, false
for _, c in ipairs(CMD_LOG) do
	if c.comp == "time_to_live" and c.cmd == "infinite_time" then
		if c.u == dt1 and c.side == "master" then inf_m = true end
		if c.u == dt1 and c.side == "slave" then inf_s = true end
		if c.u == et1 then inf_enemy = true end
	end
end
check(inf_m and inf_s and not inf_enemy, "T13: E085 permanent queues infinite_time for master+slave player turret only (never enemy_tesla)")
ttl_m1.infinite_time = true
ttl_s1.infinite_time = true
-- 炮台空弹时自动撤掉 infinite_time=false 允许原版自然退场
dst1.out_of_ammo = true
B.tick(0.05)
check(ttl_m1.infinite_time == false and ttl_s1.infinite_time == false, "T13: E085 permanent releases infinite_time when out_of_ammo")
-- 另一台活炮台关闭 permanent 回 vanilla：撤 infinite_time 且压回 120s
local dt2, dst2, dhs2, ttl_m2, ttl_s2 = mk_defense("gameobjects/gameobject_hellpod_minigun_turret", "turret", 2, 0, 400, "both")
ttl_m2.time_until_dead = 86400
ttl_s2.time_until_dead = 86400
B.tick(0.05)
ttl_m2.infinite_time = true
ttl_s2.infinite_time = true
PARAMS = {}
B.tick(0.05)
C.sync_strat_layer()
check(ttl_m2.infinite_time == false and ttl_s2.infinite_time == false and ttl_m2.time_until_dead <= 120, "T13: E085 closing permanent releases infinite_time and clamps ttl<=120")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].ttl_info.time_until_dead, 120), "T13: E085/E086 restores minigun ttl=120")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].weapon_info.range, 25), "T13: E086 restores minigun range=25")
end

-- ============================================================================
-- T14: E087 防御设施耐久 + BetterGear 1.4 节第 1 条完整洋葱序列
-- ============================================================================
do
PARAMS = {}
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 400), "T14: baseline turret hp=400")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"].health_info.health, 800), "T14: baseline tesla hp=800")

-- 序列：BG开(1200) -> K15*0.5(600) -> BG关(200) -> BG再开(600) -> K15回默认(1200) -> BG关(400)
BG_ACTIVE = true
WorldManager.update(WorldManager, 0.05)
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 1200), "T14: step1 BG on -> turret hp=400*3=1200")
PARAMS = { k15_hp_mult = 0.5 }
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 600), "T14: step2 BG on + K15 0.5 -> turret hp=600")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"].health_info.health, 400), "T14: step2 tesla hp=800*0.5=400")
check(approx(UNIT_BASE["characters/illuminate_summon/enemy_tesla_01"].health_info.health, 300), "T14: enemy_tesla_01 hp untouched=300")
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 200), "T14: step3 BG off + K15 0.5 -> turret hp=200")
BG_ACTIVE = true
WorldManager.update(WorldManager, 0.05)
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 600), "T14: step4 BG re-on + K15 0.5 -> turret hp=600")
PARAMS = {}
C.sync_strat_layer()
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 1200), "T14: step5 K15 default + BG on -> turret hp=1200")
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_minigun_turret"].health_info.health, 400), "T14: step6 all off -> turret hp=400")
check(approx(UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"].health_info.health, 800), "T14: step6 all off -> tesla hp=800")
end

-- ============================================================================
-- T15: E077 炮台/电塔殉爆（destroyed / expired / both + 防重 + 排 enemy_tesla_01）
-- ============================================================================
do
clear_logs()
clear_world()
B.reset_session(false)
PARAMS = { k15_boom_mode = "destroyed" }
local bt1, bdst1, bhs1 = mk_defense("gameobjects/gameobject_hellpod_minigun_turret", "turret", 1, 1, 400, "both")
local bt2, bdst2, bhs2 = mk_defense("gameobjects/gameobject_hellpod_tesla_01", "tesla", 2, 2, 800, "both")
local bet1, _, behs1 = mk_defense("characters/illuminate_summon/enemy_tesla_01", "tesla", 3, 3, 300, "both")
B.tick(0.05)
-- bt1 被怪打爆 -> 炸 1 次；下一帧 TTL 发的 time_to_die 不再炸
HealthComponent:command_master(bt1, COMPS.health.master[bt1], "do_damage", { power = 900, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(#EXPL_LOG == 1 and EXPL_LOG[1].dmg == 600 and EXPL_LOG[1].rad == 6.0, "T15: destroyed mode explodes once on turret kill")
TurretComponent:command_master(bt1, COMPS.turret.master[bt1], "time_to_die", nil)
B.tick(0.05)
check(#EXPL_LOG == 1, "T15: follow-up time_to_die does NOT double explode")
-- bt2 仅到期退场在 destroyed 模式不炸
TeslaComponent:command_master(bt2, COMPS.tesla.master[bt2], "stop_attacking", nil)
check(#EXPL_LOG == 1, "T15: expired tesla does NOT explode in destroyed-only mode")
-- 敌方电塔打爆 0 爆
HealthComponent:command_master(bet1, COMPS.health.master[bet1], "do_damage", { power = 900, angle_incidence = 0, angle_hit = 0, armorignore = true })
check(#EXPL_LOG == 1, "T15: enemy_tesla_01 NEVER explodes")

-- expired 模式：真到期爆 1 次；先被打爆随后 TTL 发 time_to_die 严格 0 爆！
clear_logs()
PARAMS = { k15_boom_mode = "expired" }
local bt3, bdst3, bhs3 = mk_defense("gameobjects/gameobject_hellpod_railcannon_turret", "turret", 4, 4, 400, "both")
local bt4, bdst4, bhs4 = mk_defense("gameobjects/gameobject_hellpod_minigun_turret", "turret", 5, 5, 400, "both")
local bt5, bdst5, bhs5 = mk_defense("gameobjects/gameobject_hellpod_tesla_01", "tesla", 6, 6, 800, "both")
B.tick(0.05)
TurretComponent:command_master(bt3, COMPS.turret.master[bt3], "time_to_die", nil)
check(#EXPL_LOG == 1, "T15: expired mode explodes on turret time_to_die")
TeslaComponent:command_master(bt5, COMPS.tesla.master[bt5], "stop_attacking", nil)
check(#EXPL_LOG == 2, "T15: expired mode explodes on tesla stop_attacking")
-- bt4 先被怪打爆 -> 再来 TTL time_to_die -> 严格不炸！
HealthComponent:command_master(bt4, COMPS.health.master[bt4], "do_damage", { power = 900, angle_incidence = 0, angle_hit = 0, armorignore = true })
TurretComponent:command_master(bt4, COMPS.turret.master[bt4], "time_to_die", nil)
B.tick(0.05)
check(#EXPL_LOG == 2, "T15: killed turret in expired-only mode does NOT falsely explode on subsequent time_to_die")

-- both 模式：打爆和到期各一次且均防重
clear_logs()
PARAMS = { k15_boom_mode = "both" }
local bt6 = mk_defense("gameobjects/gameobject_hellpod_grenade_turret", "launcher_turret", 7, 7, 400, "both")
B.tick(0.05)
LauncherTurretComponent:command_master(bt6, COMPS.launcher_turret.master[bt6], "time_to_die", nil)
LauncherTurretComponent:command_master(bt6, COMPS.launcher_turret.master[bt6], "time_to_die", nil)
check(#EXPL_LOG == 1, "T15: both mode launcher_turret explodes exactly once")
end

-- ============================================================================
-- T16: E088 炮台击杀成长射速（主从双缩/恢复、去重、封顶 150%、发射器榴弹反查、不含电塔）
-- ============================================================================
do
clear_logs()
clear_world()
B.reset_session(false)
PARAMS = { k15_grow_on = true, k15_grow_kills = 10, k15_grow_pct = 15 }
local gt_mg, gdst_mg = mk_defense("gameobjects/gameobject_hellpod_minigun_turret", "turret", 0, 0, 400, "both")
gdst_mg.round_delay = 0.05
local gt_gl, gdst_gl = mk_defense("gameobjects/gameobject_hellpod_grenade_turret", "launcher_turret", 2, 0, 400, "both")
gdst_gl.round_delay = 0.60
local gt_ts = mk_defense("gameobjects/gameobject_hellpod_tesla_01", "tesla", 4, 0, 800, "both")

-- 10 只敌人死亡，其中第 1 只三通道重复触发只计 1 次
local ge1, ge1_hs = mk_enemy("characters/bug_scout/bug_scout", 1, 0, 60)
add_comp(ge1, "health", ge1_hs, "master")
StateGame:on_killed(ge1, gt_mg, nil)
StateGame:rpc_add_to_stat("peer", nil, ge1, gt_mg, "kills")
HealthComponent:command_master(ge1, COMPS.health.master[ge1], "do_damage", { power = 200, attacker_unit = gt_mg, armorignore = true, angle_incidence = 0, angle_hit = 0 })
check(C._k15_turret_kills[gt_mg] and C._k15_turret_kills[gt_mg].kills == 1, "T16: triple-channel kill deduped to 1")
-- 单独验第 3 通道（HealthComponent.command_master 兜底）独立击杀归因
local ge2, ge2_hs = mk_enemy("characters/bug_scout/bug_scout", 2, 0, 60)
add_comp(ge2, "health", ge2_hs, "master")
HealthComponent:command_master(ge2, COMPS.health.master[ge2], "do_damage", { power = 200, attacker_unit = gt_mg, armorignore = true, angle_incidence = 0, angle_hit = 0 })
check(C._k15_turret_kills[gt_mg].kills == 2, "T16: HealthComponent.command_master fallback records turret kill")
for i = 3, 10 do
	local ge = mk_enemy("characters/bug_scout/bug_scout", i, 0, 60)
	StateGame:on_killed(ge, gt_mg, nil)
end
check(approx(C.k15_turret_rof_mult(gt_mg), 1.15), "T16: 10 kills -> +15% rof (1.15x)")
K15_TURRET_ROF_SEEN = {}
TurretComponent:update_masters({ [gt_mg] = { state = gdst_mg } }, 0.05)
TurretComponent:update_slaves({ [gt_mg] = { state = gdst_mg } }, 0.05)
check(approx(K15_TURRET_ROF_SEEN.m, 0.05 / 1.15) and approx(K15_TURRET_ROF_SEEN.s, 0.05 / 1.15), "T16: both master & slave round_delay divided by 1.15 during update")
check(approx(gdst_mg.round_delay, 0.05), "T16: round_delay restored immediately after update")

-- 200 只击杀封顶 +150%（2.5x），且抛错也必须还原 round_delay
for i = 11, 200 do
	local ge = mk_enemy("characters/bug_scout/bug_scout", i, 0, 60)
	StateGame:on_killed(ge, gt_mg, nil)
end
check(approx(C.k15_turret_rof_mult(gt_mg), 2.5), "T16: 200 kills capped at +150% (2.5x)")
gdst_mg._force_err = true
local ok_te = pcall(TurretComponent.update_masters, TurretComponent, { [gt_mg] = { state = gdst_mg } }, 0.05)
gdst_mg._force_err = nil
check((not ok_te) and approx(gdst_mg.round_delay, 0.05), "T16: round_delay restored even when orig update throws")

-- A/GL-8 发射器炮台：通过 do_fire 映射榴弹实体，榴弹击杀准确归因炮台
for i = 1, 10 do
	local proj = LauncherTurretComponent:do_fire(gt_gl, gdst_gl)
	local ge = mk_enemy("characters/bug_scout/bug_scout", i, 2, 60)
	StateGame:on_killed(ge, proj, nil)
end
check(approx(C.k15_turret_rof_mult(gt_gl), 1.15), "T16: launcher_turret grenade kills attributed via do_fire map -> 1.15x")
K15_LAUNCH_ROF_SEEN = {}
LauncherTurretComponent:update_masters({ [gt_gl] = { state = gdst_gl } }, 0.05)
check(approx(K15_LAUNCH_ROF_SEEN.m, 0.60 / 1.15) and approx(gdst_gl.round_delay, 0.60), "T16: launcher_turret round_delay temporarily scaled and restored")

-- 特斯拉电塔击杀不计入炮台成长
for i = 1, 15 do
	local ge = mk_enemy("characters/bug_scout/bug_scout", i, 4, 60)
	StateGame:on_killed(ge, gt_ts, nil)
end
check(C._k15_turret_kills[gt_ts] == nil and approx(C.k15_turret_rof_mult(gt_ts), 1.0), "T16: tesla kills excluded from turret growth")
B.reset_session(false)
check(next(C._k15_turret_kills) == nil and next(C._k15_proj_to_turret) == nil, "T16: reset_session clears growth caches")
end

-- ============================================================================
-- T17: E089 特斯拉防误伤（新表防污染）+ E090 特斯拉三字段独立判断与 BetterGear 协调
-- ============================================================================
do
PARAMS = { k15_tesla_safe_on = true }
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
C.sync_strat_layer()
local ti0 = UNIT_BASE["gameobjects/gameobject_hellpod_tesla_01"].tesla_info
local has_char, has_veh = false, false
for _, comp_s in ipairs(ti0.ignore_components) do
	if comp_s == "character" then has_char = true end
	if comp_s == "vehicle" then has_veh = true end
end
check(ti0.ignore_components ~= TESLA_ORIG_IGNORE, "T17: E089 writes a brand-new ignore_components table")
check(#TESLA_ORIG_IGNORE == 3, "T17: E089 does NOT mutate original TESLA_ORIG_IGNORE in place")
check(has_char and has_veh and #ti0.ignore_components == 5, "T17: E089 adds character+vehicle while keeping original 3")
check(#UNIT_BASE["characters/illuminate_summon/enemy_tesla_01"].tesla_info.ignore_components == 0, "T17: E089 never touches enemy_tesla_01")
PARAMS = {}
C.sync_strat_layer()
check(ti0.ignore_components == TESLA_ORIG_IGNORE, "T17: E089 off restores exact original ignore_components reference")

-- E090 1.4 节第 2 条 + A 审要求（三字段独立判断，默认听 BG/原版，非默认听 K15 且 vmult 不在 BG 上重复乘）
BG_ACTIVE = true
WorldManager.update(WorldManager, 0.05)
PARAMS = {}
C.sync_strat_layer()
check(ti0.num_bolts == 5 and approx(ti0.range, 10.0) and approx(ti0.cooldown, 0.1) and approx(ti0.charge_time, 1.5), "T17: BG on + K15 all default -> BG values (5 bolts, 10m)")

-- 仅改 bolts=4（非默认）：全升级等级设 4，range 仍走 BG 10m
PARAMS = { k15_tesla_bolts = 4 }
C.sync_strat_layer()
check(ti0.num_bolts == 4 and UNIT_MOD["gameobjects/gameobject_hellpod_tesla_01"][1].tesla_info.num_bolts == 4 and UNIT_MOD["gameobjects/gameobject_hellpod_tesla_01"][2].tesla_info.num_bolts == 4, "T17: non-default bolts=4 sets all upgrade tiers")
check(approx(ti0.range, 10.0), "T17: default range keeps BG 10m while bolts=4 active")

-- 仅改 range=1.25 与 1.56：用 vmult 从原版 8m 乘（绝不在 BG 10m 上再乘）
PARAMS = { k15_tesla_range = 1.25 }
C.sync_strat_layer()
check(ti0.num_bolts == 5 and approx(ti0.range, 10.0), "T17: BG on + range=1.25 uses vmult 8*1.25=10.0 (not 12.5), default bolts keeps BG 5")
PARAMS = { k15_tesla_range = 1.56, k15_tesla_interval = 0.5 }
C.sync_strat_layer()
check(approx(ti0.range, 8 * 1.56) and approx(ti0.cooldown, 0.05) and approx(ti0.charge_time, 0.75) and ti0.num_bolts == 5, "T17: BG on + range=1.56 + interval=0.5 -> 12.48m, 0.05s/0.75s, BG 5 bolts")

-- 回默认 -> 回到 BG；再关 BG -> 回到原版各级 1/2/3 & 8m
PARAMS = {}
C.sync_strat_layer()
check(ti0.num_bolts == 5 and approx(ti0.range, 10.0) and approx(ti0.cooldown, 0.1) and approx(ti0.charge_time, 1.5), "T17: K15 back to default -> BG values restored")
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
check(ti0.num_bolts == 1 and UNIT_MOD["gameobjects/gameobject_hellpod_tesla_01"][1].tesla_info.num_bolts == 2 and UNIT_MOD["gameobjects/gameobject_hellpod_tesla_01"][2].tesla_info.num_bolts == 3 and approx(ti0.range, 8.0), "T17: BG off -> exact vanilla 1/2/3 bolts & 8m restored")
-- BG 关 + bolts=2（非默认）-> 全等级 2，回默认 3 -> 原版 1/2/3
PARAMS = { k15_tesla_bolts = 2 }
C.sync_strat_layer()
check(ti0.num_bolts == 2 and UNIT_MOD["gameobjects/gameobject_hellpod_tesla_01"][2].tesla_info.num_bolts == 2, "T17: BG off + bolts=2 sets all tiers to 2")
PARAMS = {}
C.sync_strat_layer()
check(ti0.num_bolts == 1 and UNIT_MOD["gameobjects/gameobject_hellpod_tesla_01"][2].tesla_info.num_bolts == 3, "T17: bolts back to default 3 restores vanilla 1/2/3")
end

-- ============================================================================
-- T18: E091 无人机回背包停歇时长（边沿只改一次，play_blocked 恢复 10s）
-- ============================================================================
do
PARAMS = { k15_drone_dock = 2 }
local ds_u = { _path = "equipment/equipment_drone_defensive_backpack_01", _alive = true }
local ds_st = { num_uses = 1, force_dock = false, docked_timer = 0 }
DroneStationComponent:command_master(ds_u, { state = ds_st }, "drone_reload", nil)
check(approx(ds_st.docked_timer, 2.0), "T18: E091 drone_reload edge clamps docked_timer 10->2")
-- 倒计时期间绝不反复重置为 2
DroneStationComponent:update_masters({ [ds_u] = { state = ds_st } }, 0.5)
check(approx(ds_st.docked_timer, 1.5), "T18: E091 docked_timer counts down normally without re-clamping")
-- 兜底 update_masters 边沿也生效且只改一次
local ds_st2 = { num_uses = 1, force_dock = false, docked_timer = 10 }
DroneStationComponent:update_masters({ [ds_u] = { state = ds_st2 } }, 0.5)
check(approx(ds_st2.docked_timer, 1.5), "T18: E091 update_masters edge fallback clamps 10->2 then subtracts 0.5")
PLAY_BLOCKED = true
DroneStationComponent:command_master(ds_u, { state = ds_st }, "drone_reload", nil)
check(approx(ds_st.docked_timer, 10.0), "T18: E091 play_blocked restores vanilla 10s dock")
PLAY_BLOCKED = false
end

-- ============================================================================
-- T19: E092 治疗光束（A 审 max(原表值,参数)、天使容量同乘+BG 200 叠乘、REP-80 走 WeaponParamsMod）
-- ============================================================================
do
clear_world()
B.reset_session(false)
local ang_u = { _path = "equipment/equipment_drone_heal_01", _alive = true, _upg = 0 }
local rep0_u = { _path = "equipment/wep_repairtool_01", _alive = true, _upg = 0 }
local rep2_u = { _path = "equipment/wep_repairtool_01", _alive = true, _upg = 1 } -- Mk2: 原版 max_num_targets=3
local ang_hbs = { max_num_targets = 1 }
add_comp(ang_u, "healbeam", ang_hbs, "both")

-- 先让 WeaponParamsMod 认识 REP-80 Lv0 与 Mk2 两张表
local rep0_t = LoadoutSettings.get_upgraded_settings(rep0_u, 0)
local rep2_t = LoadoutSettings.get_upgraded_settings(rep2_u, 1)
check(rep0_t.weapon_info.max_num_targets == 1 and rep2_t.weapon_info.max_num_targets == 3, "T19: REP-80 baseline Lv0=1, Mk2=3")

-- A 审关键用例：k15_heal_links = 2 -> 天使变 2，REP-80 Lv0 变 2，REP-80 Mk2 保持 max(3,2)=3 绝不压低！
PARAMS = { k15_heal_links = 2 }
C.sync_strat_layer()
C.sync_weapon_layer()
-- 模拟游戏内 HealbeamComponent.setup/reload 通过 LoadoutSettings.get_upgraded_settings 取表
rep0_t = LoadoutSettings.get_upgraded_settings(rep0_u, 0)
rep2_t = LoadoutSettings.get_upgraded_settings(rep2_u, 1)
C.step_k15_angel_sync(GAME_STATE)
check(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.max_num_targets == 2, "T19: A-review links=2 sets Angel nil->2")
check(ang_hbs.max_num_targets == 2, "T19: deployed Angel healbeam state hot-synced to 2")
check(rep0_t.weapon_info.max_num_targets == 2, "T19: A-review links=2 raises REP-80 Lv0 1->2")
check(rep2_t.weapon_info.max_num_targets == 3, "T19: A-review links=2 keeps REP-80 Mk2 at max(3,2)=3 (NEVER lowers!)")

-- links=3 + heal_mult=2.0 + BetterGear 开（天使 cap=200）-> 天使 cap=400 叠乘防腰斩，REP-80 hps=600
BG_ACTIVE = true
WorldManager.update(WorldManager, 0.05)
PARAMS = { k15_heal_links = 3, k15_heal_mult = 2.0 }
C.sync_strat_layer()
C.sync_weapon_layer()
rep0_t = LoadoutSettings.get_upgraded_settings(rep0_u, 0)
rep2_t = LoadoutSettings.get_upgraded_settings(rep2_u, 1)
check(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.max_num_targets == 3, "T19: Angel links=3")
check(approx(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.heal_per_second, 40), "T19: Angel hps 20*2=40")
check(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.magazine_capacity == 400, "T19: Angel cap stacks with BG 200*2=400 (no endurance cut)")
check(rep0_t.weapon_info.max_num_targets == 3 and approx(rep0_t.weapon_info.heal_per_second, 600), "T19: REP-80 Lv0 links=3 hps=600")
check(rep0_t.weapon_info.magazine_capacity == nil, "T19: REP-80 stays infinite ammo (no magazine_capacity added)")
-- 关 BG：天使 cap 精准回到 50*2=100 / Mk2 100*2=200
BG_ACTIVE = false
WorldManager.update(WorldManager, 0.05)
check(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.magazine_capacity == 100 and UNIT_MOD["equipment/equipment_drone_heal_01"][1].weapon_info.magazine_capacity == 200, "T19: BG off -> Angel cap cleanly 50*2=100 / Mk2 100*2=200")
-- 全回默认 -> 天使 max_num_targets 还原回 nil、cap=50/100，REP-80 还原回 Lv0=1 / Mk2=3 / hps=300
PARAMS = {}
C.sync_strat_layer()
C.sync_weapon_layer()
C.step_k15_angel_sync(GAME_STATE)
check(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.max_num_targets == nil and ang_hbs.max_num_targets == 1, "T19: Angel restored to nil (state=1)")
check(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.magazine_capacity == 50 and approx(UNIT_BASE["equipment/equipment_drone_heal_01"].weapon_info.heal_per_second, 20), "T19: Angel cap/hps restored")
check(rep0_t.weapon_info.max_num_targets == 1 and rep2_t.weapon_info.max_num_targets == 3 and approx(rep0_t.weapon_info.heal_per_second, 300), "T19: REP-80 fully restored")
end

-- ============================================================================
-- T20: E093 雷区上限 & E094 地雷感应半径（两处上值改写、老雷组唤醒盒重算、放回原值）
-- ============================================================================
do
clear_world()
B.reset_session(false)
local m_a = { _path = "gameobjects/mine_01", _alive = true, x = 0, y = 0, z = 0 }
local m_b = { _path = "gameobjects/mine_01", _alive = true, x = 2, y = 0, z = 0 }
MineComponent.groups = {
	[1] = { center = { x = 1, y = 0, z = 0.5 }, size = { x = 1.3, y = 0.3, z = 0.3 }, units = { m_a, m_b } },
}
PARAMS = { k15_mine_cap = 20, k15_mine_radius = 1.5 }
B.tick(0.05)
check(read_md_cap() == 20 and MinedropComponent:setup_slave() == 20, "T20: E093 minedrop cap upvalue updated 5->20")
check(approx(MineComponent:setup_master(), 1.5) and approx(MineComponent:update_masters({}, 0.05), 1.5), "T20: E094 shared mine radius upvalue updated 0.3->1.5 in both setup_master & update_masters")
check(approx(MineComponent.groups[1].size.x, 2.5) and approx(MineComponent.groups[1].size.y, 1.5), "T20: E094 existing mine group wake AABB rebuilt for new radius 1.5")

PLAY_BLOCKED = true
B.tick(0.05)
check(read_md_cap() == 5 and approx(MineComponent:setup_master(), 0.3), "T20: play_blocked restores both upvalues to 5 and 0.3")
check(approx(MineComponent.groups[1].size.x, 1.3) and approx(MineComponent.groups[1].size.y, 0.3), "T20: mine group AABB shrunk back to 0.3")
PLAY_BLOCKED = false

PARAMS = { k15_mine_cap = 15, k15_mine_radius = 1.8 }
B.tick(0.05)
check(read_md_cap() == 15 and approx(MineComponent:setup_master(), 1.8), "T20: upvalues re-applied 15 and 1.8")
B.reset_session(true)
check(read_md_cap() == 5 and approx(MineComponent:setup_master(), 0.3), "T20: reset_session forces both upvalues back to 5 and 0.3")
end

-- ============================================================================
-- T21: E095 己方地雷 0.15s 错峰连锁引爆（唤醒休眠邻雷、只连本机主端玩家雷、跨局清队）
-- ============================================================================
do
clear_world()
B.reset_session(false)
RESUMED_MINES = {}
MineComponent._paused = {}
MineComponent.groups = {}
PARAMS = { k15_mine_chain = 3.5 }

local function mk_mine(name, x, y, side, is_strat, paused)
	local u = { _name = name, _path = "gameobjects/mine_01", _alive = true, _level = (is_strat == false) and "lvl1" or nil, x = x, y = y, z = 0 }
	local st = { is_stratagem = is_strat, triggered = false, armed = false, has_exploded = false, countdown = 0.5, became_dirty = false, dirty = false }
	add_comp(u, "mine", st, side)
	if paused then MineComponent._paused[u] = true end
	return u, st
end

local m0, m0s = mk_mine("m0_src", 0, 0, "slave", true, false)        -- 队友的源雷（仅 slave 在本机）
local m1, m1s = mk_mine("m1_near_paused", 1.5, 0, "both", true, true) -- 本机主端休眠近雷（应第 1 批 +0.15s 唤醒并引爆）
local m2, m2s = mk_mine("m2_mid", 3.0, 0, "both", true, false)       -- 本机主端中距雷（应第 2 批 +0.30s 错峰引爆）
local m3, m3s = mk_mine("m3_far", 5.0, 0, "both", true, false)       -- 超出 3.5m 半径（不连）
local m4, m4s = mk_mine("m4_remote", 1.0, 0, "slave", true, false)   -- 客机他人雷（非本机主端，不连）
local m5, m5s = mk_mine("m5_level", 1.0, 0, "both", false, false)    -- 关卡预设雷（is_stratagem=false，不连）
MineComponent.groups[1] = { units = { m1, m2, m3, m5 } }

-- 源雷 M0 爆炸
m0s._will_explode = true
MineComponent:update_slaves({ [m0] = { state = m0s } }, 0.05)
check(#C._k15_mine_chain_q == 2, "T21: E095 queues exactly 2 eligible local player mines (excludes far/remote/level)")

-- +0.05s 未到 0.15s：均未触发
SIM_TIME = SIM_TIME + 0.05
B.tick(0.05)
check((not m1s.triggered) and (not m2s.triggered), "T21: staggered delay holds before 0.15s")

-- +0.11s（总 +0.16s）：M1 唤醒并触发，M2 尚未触发
SIM_TIME = SIM_TIME + 0.11
B.tick(0.05)
check(m1s.triggered == true and m1s.became_dirty == true and m1s.dirty == true, "T21: M1 triggered at 0.15s with dirty flags set")
check(#RESUMED_MINES == 1 and RESUMED_MINES[1] == m1, "T21: paused M1 resumed via resume_all_components")
check(m2s.triggered == false, "T21: M2 still waiting for 0.30s stagger")

-- +0.16s（总 +0.32s）：M2 触发；M3/M4/M5 全程未触发
SIM_TIME = SIM_TIME + 0.16
B.tick(0.05)
check(m2s.triggered == true and m2s.became_dirty == true, "T21: M2 triggered at 0.30s")
check((not m3s.triggered) and (not m4s.triggered) and (not m5s.triggered), "T21: far, remote-owned, and level mines NEVER triggered")

-- 关闭或 reset 立即清空队列
local m6, m6s = mk_mine("m6_src", 10, 0, "both", true, false)
local m7, m7s = mk_mine("m7_near", 11, 0, "both", true, false)
m6s._will_explode = true
MineComponent:update_slaves({ [m6] = { state = m6s } }, 0.05)
check(#C._k15_mine_chain_q == 1, "T21: second wave queued")
PARAMS = { k15_mine_chain = 0 }
SIM_TIME = SIM_TIME + 0.5
B.tick(0.05)
check(#C._k15_mine_chain_q == 0 and m7s.triggered == false, "T21: disabling k15_mine_chain clears pending queue immediately")
end

print(string.format("HELLBOX_VEHICLE_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
