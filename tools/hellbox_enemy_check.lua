-- 离线校验：HellBox 批次 5 B 部分（数据页怪物属性客机生效 + 敌军表层控件层 + 敌军公共底子 + K16 E097/E098/E100/E103/E104/E106 + custom_modifiers 小接口）
-- 用法：luajit.exe tools/hellbox_enemy_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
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
-- 公共假环境（屏蔽真实 APPDATA；EnemyComponent 延后定义以测踩坑 #1 晚到补装）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 100.0
local CAN_GET_PARTICLES = true
Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function(kind, path)
		if kind == "particles" then
			return CAN_GET_PARTICLES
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

Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
	up = function() return { x = 0, y = 0, z = 1 } end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })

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

local FX_LOG = {}
World = {
	create_particles = function(w, path, pos, rot)
		FX_LOG[#FX_LOG + 1] = { world = w, path = path, pos = pos }
	end,
}

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	is_a = function(u, path) return type(u) == "table" and u._path == path end,
	get_data = function(u, k) return type(u) == "table" and type(u._data) == "table" and u._data[k] or nil end,
	world_position = function(u, node)
		if type(u) ~= "table" then return nil end
		return { x = u.x or 0, y = u.y or 0, z = u.z or 0 }
	end,
}

-- 构造 __protected_table 代理壳（模拟原版 loadout_settings.lua:4420）
local function wrap_protected(raw_tbl)
	return setmetatable({}, {
		__index = function(_, k)
			if k == "__protected_table" then return raw_tbl end
			return raw_tbl[k]
		end,
		__newindex = function()
			error("attempted to write protected settings table directly")
		end,
	})
end

-- 原版敌人 / 潜兵 / 追踪球设置表（全部按原版核查原文建桩）
local SETTINGS_BY_PATH = {}

local function make_enemy_tables()
	local tank_zones = {
		{ event = "damage_front", size = 150, dir = 0 },
		{ event = "damage_right", size = 70, dir = -90 },
		{ event = "damage_left", size = 70, dir = 90 },
		{ event = "damage_back", armor_min = 45, armor_max = 45, dir = 180, size = 140 },
	}
	SETTINGS_BY_PATH["characters/bug_tank/bug_tank"] = {
		unit_path = "characters/bug_tank/bug_tank",
		heavy = true,
		damage_zones = tank_zones,
		health_info = { health = 2100, armor_min = 1000, armor_max = 1500, constitution = 0 },
		enemy_info = {
			enemy_name = "bug_tank",
			movement_speed = 3.0,
			patrol_speed = 1.5,
			wounded_movement_speed = 2.0,
			rush_movement_speed = 8.0,
			rush_cooldown = 6.0,
			aoe_cooldown = 5.0,
		},
		melee_info = { duration = 1.5, delay = 0.633 },
	}
	SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"] = {
		unit_path = "characters/bug_warrior/bug_warrior",
		health_info = { health = 350, armor_min = 0, armor_max = 20, constitution = 0 },
		enemy_info = {
			enemy_name = "bug_warrior",
			movement_speed = 4.0,
			patrol_speed = 2.0,
		},
		melee_info = { duration = 0.9, delay = 0.35 },
	}
	SETTINGS_BY_PATH["characters/bug_impaler/bug_impaler"] = {
		unit_path = "characters/bug_impaler/bug_impaler",
		heavy = true,
		health_info = { health = 2200, armor_min = 1000, armor_max = 1500, constitution = 0 },
		enemy_info = {
			enemy_name = "bug_impaler",
			burrow_cooldown = 1.0,
			burrow_num_tentacles = 3,
		},
		melee_info = { duration = 1.65, delay = 0.633 },
	}
	SETTINGS_BY_PATH["characters/bug_boss/bug_boss"] = {
		unit_path = "characters/bug_boss/bug_boss",
		heavy = true,
		health_info = { health = 40000, armor_min = 1000, armor_max = 1500, constitution = 0 },
		enemy_info = {
			enemy_name = "bug_boss",
			enemy_type = "bug_boss",
			rush_movement_speed = 9.0,
			spawn_adds_cooldown = 10.0,
		},
	}
	SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"] = {
		unit_path = "characters/cyborg_dog/cyborg_dog_01",
		health_info = { health = 180, armor_min = 0, armor_max = 10, constitution = 0 },
		enemy_info = {
			enemy_name = "cyborg_dog",
			rush_movement_speed = 10.0,
			rush_cooldown = 1.0,
		},
		melee_info = { duration = 1.0, delay = 0.3 },
	}
	SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"] = {
		unit_path = "characters/cyborg_ifv/cyborg_ifv",
		heavy = true,
		health_info = { health = 160, armor_min = 2000, armor_max = 2250, constitution = 1000 },
		damage_zones = {
			{ event = "damage_front", size = 80, dir = 0 },
			{ event = "damage_back", armor_min = 1000, armor_max = 1250, dir = 180, size = 80 },
		},
		enemy_info = {
			enemy_name = "cyborg_ifv",
			rush_movement_speed = 6.0,
			spawn_group_cooldown = 15.0,
			spawn_interval = 1.0,
			turret_turn_cooldown = 1.0,
			shoot_cooldown_time = 8.0, -- 死字段（原版 L35 每帧归零），E104 不应改
		},
		weapon_info = { firerate = 450, spread = 0 }, -- 单发窗口，E104 不应改 firerate
		melee_info = { duration = 0.1, delay = 0.05 }, -- 0.1 占位值，E104 不应改
	}
	SETTINGS_BY_PATH["characters/cyborg_hulk/cyborg_hulk"] = {
		unit_path = "characters/cyborg_hulk/cyborg_hulk",
		heavy = true,
		health_info = { health = 2000, armor_min = 200, armor_max = 600, constitution = 400 },
		damage_zones = {
			{ dir = 0, armor_min = 5000, armor_max = 5000, disabled = true, event = "damage_active_shield", size = 140 },
			{ dir = 80, armor_min = 5000, armor_max = 5000, disabled = false, event = "damage_held_shield", size = 45 },
		},
		enemy_info = {
			enemy_name = "cyborg_hulk",
			shoot_cooldown = 1.0,
		},
		weapon_info = { firerate = 1800, spread = math.rad(4) },
		melee_info = { duration = 1.5, delay = 0.4 },
	}
	SETTINGS_BY_PATH["characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate"] = {
		unit_path = "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate",
		heavy = true,
		health_info = { health = 2500, armor_min = 200, armor_max = 600, constitution = 400 },
		enemy_info = {
			enemy_name = "cyborg_hulk_assassinate",
			shoot_cooldown = 1.5,
		},
		weapon_info = { firerate = 200, spread = math.rad(5) },
	}
	SETTINGS_BY_PATH["characters/cyborg_soldier_cannon/cyborg_soldier_cannon"] = {
		unit_path = "characters/cyborg_soldier_cannon/cyborg_soldier_cannon",
		health_info = { health = 500, armor_min = 10, armor_max = 30, constitution = 0 },
		enemy_info = {
			enemy_name = "cyborg_soldier_cannon",
			shoot_cooldown = 3.0,
		},
		weapon_info = { firerate = 30, spread = 0 }, -- 单发窗口，E104 不应改 firerate
	}
	SETTINGS_BY_PATH["characters/cyborg_soldier_shield/cyborg_soldier_shield"] = {
		unit_path = "characters/cyborg_soldier_shield/cyborg_soldier_shield",
		health_info = { health = 400, armor_min = 0, armor_max = 20, constitution = 0 },
		enemy_info = {
			enemy_name = "cyborg_soldier_shield",
			shoot_cooldown = 4.0,
			power = 10.0,
			attack_range_shoot_max = 12.0,
			z_direction = 0.7,
		},
	}
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"] = {
		unit_path = "characters/illuminate_tripod/illuminate_tripod",
		health_info = { health = 250, armor_min = 0, armor_max = 0, constitution = 0 },
		shield_info = { shield = 100, shield_regen_delay = 4.0, shield_regen = 666 },
		enemy_info = { enemy_name = "illuminate_tripod" },
		melee_info = { duration = 2.0, delay = 0.5 },
	}
	SETTINGS_BY_PATH["characters/illuminate_illusionist/illuminate_illusionist"] = {
		unit_path = "characters/illuminate_illusionist/illuminate_illusionist",
		heavy = true,
		health_info = { health = 800, armor_min = 0, armor_max = 0, constitution = 0 },
		shield_info = { shield = 450, shield_regen_delay = 1.5, shield_regen = 666 },
		enemy_info = {
			enemy_name = "illuminate_illusionist",
			teleport_cooldown = 2.0,
			emergency_teleport_cooldown = 1.0,
		},
	}
	SETTINGS_BY_PATH["characters/illuminate_hunter/illuminate_hunter"] = {
		unit_path = "characters/illuminate_hunter/illuminate_hunter",
		health_info = { health = 200, armor_min = 0, armor_max = 0, constitution = 0 },
		enemy_info = {
			enemy_name = "illuminate_hunter",
			shoot_charge = 1.0,
		},
		weapon_info = { firerate = 450, spread = 0 }, -- 单发狙击，E104 不应改 firerate
	}
	SETTINGS_BY_PATH["characters/illuminate_hunter/illuminate_hunter_elite"] = {
		unit_path = "characters/illuminate_hunter/illuminate_hunter_elite",
		health_info = { health = 250, armor_min = 0, armor_max = 0, constitution = 0 },
		shield_info = { shield = 200, shield_regen_delay = 4.0, shield_regen = 666 },
		enemy_info = {
			enemy_name = "illuminate_hunter_elite",
			shoot_charge = 0.8, -- 测试 0.8 * 0.4 = 0.32 钳到 0.35
		},
		weapon_info = { firerate = 450, spread = 0 },
	}
	SETTINGS_BY_PATH["characters/illuminate_obelisk/illuminate_obelisk"] = {
		unit_path = "characters/illuminate_obelisk/illuminate_obelisk",
		heavy = true,
		health_info = { health = 800, armor_min = 1000, armor_max = 1000, constitution = 0 },
		shield_info = { shield = 400, shield_regen_delay = 3.0, shield_regen = 666 },
		enemy_info = {
			enemy_name = "illuminate_obelisk",
			shield_wall_cooldown = 4.0,
			teleport_cooldown_on_success = 2.0,
		},
	}
	-- 不带 enemy_info 的潜兵本体 + SH-20 背包 + 光能追踪球（带 __protected_table 壳）
	SETTINGS_BY_PATH["characters/helldiver_private_01/helldiver_private_01"] = {
		unit_path = "characters/helldiver_private_01/helldiver_private_01",
		character_info = { move_speed_sprint_max = 7.0 },
		health_info = { health = 100, armor_min = 0, armor_max = 35, constitution = 100 },
		shield_info = { shield = 0, shield_regen_delay = 10.0, shield_regen = 20 },
		damage_zones = { { dir = 0, size = 120, armor_min = 100, armor_max = 100, disabled = true } },
	}
	SETTINGS_BY_PATH["equipment/equipment_shield_generator_pack_01"] = {
		unit_path = "equipment/equipment_shield_generator_pack_01",
		backpack_info = {
			character_shield_info = { shield = 50, shield_regen_delay = 15, shield_regen = 20 },
		},
	}
	local orb_raw = {
		unit_path = "characters/illuminate_illusionist/illuminate_illusionist_bomb",
		health_info = { health = 60, armor_min = 0, armor_max = 0 },
		homing_info = { max_velocity = 8, acceleration = 6 },
		explosive_info = { blast_power = 40, center_power = 40 },
	}
	SETTINGS_BY_PATH["characters/illuminate_illusionist/illuminate_illusionist_bomb"] = wrap_protected(orb_raw)
	return tank_zones, orb_raw
end

local ORIG_TANK_ZONES, ORB_RAW = make_enemy_tables()

LuaSettingsManager = {
	get_settings_by_unit_path = function(self, path)
		return SETTINGS_BY_PATH[path]
	end,
	get_settings_by_unit = function(self, u)
		return type(u) == "table" and (SETTINGS_BY_PATH[u._path] or u._settings) or nil
	end,
	get_modified_settings = function(self, path_or_u, upg)
		local p = type(path_or_u) == "string" and path_or_u or (type(path_or_u) == "table" and path_or_u._path or nil)
		return p and SETTINGS_BY_PATH[p] or nil
	end,
	unit_path_to_settings_iterator = function(self)
		return pairs(SETTINGS_BY_PATH)
	end,
}

LoadoutSettings = {
	get_upgraded_settings = function(unit, upgrade)
		if type(unit) == "string" then
			return SETTINGS_BY_PATH[unit]
		end
		return LuaSettingsManager:get_settings_by_unit(unit)
	end,
}

-- 假 EntityManager / EntityAux / Boot / WorldManager
local MASTER_HEALTH = {}
local SLAVE_HEALTH = {}
local SLAVE_ENEMY = {}
local MASTER_ENEMY = {}
local PROTECTED_LOG = {}

local fake_hcomp = {
	set_protected = function(self, st, k, v)
		st[k] = v
		PROTECTED_LOG[#PROTECTED_LOG + 1] = { state = st, key = k, val = v }
	end,
}

local fake_em = {
	components = { health = fake_hcomp },
	component_name_to_contexts = {
		health = { master = MASTER_HEALTH, slave = SLAVE_HEALTH },
		enemy = { master = MASTER_ENEMY, slave = SLAVE_ENEMY },
	},
	get_master_entities = function(self, comp)
		if comp == "health" then return MASTER_HEALTH end
		if comp == "enemy" then return MASTER_ENEMY end
		return {}
	end,
	get_slave_entities = function(self, comp)
		if comp == "health" then return SLAVE_HEALTH end
		if comp == "enemy" then return SLAVE_ENEMY end
		return {}
	end,
	all_slaves_iterator = function(self, comp)
		local tbl = (comp == "enemy") and SLAVE_ENEMY or SLAVE_HEALTH
		local k = nil
		return function()
			k = next(tbl, k)
			return k
		end
	end,
}

local fake_world = { _id = "GAME_WORLD" }
local GAME_STATE = {
	is_server = true,
	mission_seed = 424242,
	generated_level = { enemy = "bugs", seed = 424242 },
	entity_manager = fake_em,
	players = {},
	world = fake_world,
	world_proxy = { get_world = function() return fake_world end },
}

local CUR_STATE_NAME = "game"
Boot = {
	state_machine = {
		get_current_state_name = function() return CUR_STATE_NAME end,
		get_current_state = function() return GAME_STATE end,
	},
}

EntityAux = {
	has_component = function(u, comp)
		return type(u) == "table" and type(u._comps) == "table" and u._comps[comp] == true
	end,
	has_component_master = function(u, comp)
		return type(u) == "table" and u._owned == true and type(u._comps) == "table" and u._comps[comp] == true
	end,
	owned = function(u)
		return type(u) == "table" and u._owned == true
	end,
	go_id = function(u)
		return type(u) == "table" and u._go_id or nil
	end,
	state = function(u, comp)
		if comp == "health" and SLAVE_HEALTH[u] then return SLAVE_HEALTH[u].state end
		if comp == "enemy" and SLAVE_ENEMY[u] then return SLAVE_ENEMY[u].state end
		return nil
	end,
	state_master = function(u, comp)
		if comp == "health" and MASTER_HEALTH[u] then return MASTER_HEALTH[u].state end
		if comp == "enemy" and MASTER_ENEMY[u] then return MASTER_ENEMY[u].state end
		return nil
	end,
}

WorldManager = {
	update = function(self, dt) end,
}

-- 加载模块（按 build.py 真实顺序；此时 EnemyComponent 尚未定义，验证晚到补装）
dofile("mod/src/enemy_params.lua")
dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")
dofile("mod/src/hellbox_controls.lua")
dofile("mod/src/hellbox_controls_enemy.lua")
dofile("mod/src/hellbox_controls_elite.lua")

local B = HellBoxBus
local C = HellBoxControls
local EP = EnemyParamsMod
local CM = CustomModifiersMod

check(type(EP) == "table" and type(EP.set_ctl_layer) == "function" and type(EP.hp_over_dr) == "function",
	"Load: EnemyParamsMod exports set_ctl_layer and hp_over_dr")
check(type(CM.is_heavy_enemy) == "function" and type(CM.is_boss_enemy) == "function",
	"Load: CustomModifiersMod exports is_heavy_enemy and is_boss_enemy")
check(type(C.add_enemy_layer_contrib) == "function" and type(C.add_enemy_speed_contrib) == "function"
	and type(C.enemy_roll) == "function" and type(C.on_enemy_dead) == "function"
	and type(C.on_enemy_spawned) == "function" and type(C.enemy_ring) == "function",
	"Load: HellBoxControls enemy foundation APIs present")

-- 辅助：生成并注册一只敌军实体
local function spawn_enemy(opts)
	local path = opts.path or "characters/bug_warrior/bug_warrior"
	local s = LoadoutSettings.get_upgraded_settings(path)
	local base_hp = (s and s.health_info and s.health_info.health) or 100
	local cons = -((s and s.health_info and s.health_info.constitution) or 0)
	local u = {
		_alive = true,
		_path = path,
		_data = { settings_path = path },
		_comps = { enemy = true, health = true },
		_owned = opts.owned == true,
		_go_id = opts.go_id,
		x = opts.x or 0,
		y = opts.y or 0,
		z = opts.z or 0,
	}
	local hp_init = opts.hp ~= nil and opts.hp or base_hp
	local s_hs = {
		max_hitpoints = base_hp,
		hitpoints = hp_init,
		predicted_hitpoints = hp_init,
		constitution = cons,
		is_dead = opts.is_dead == true,
	}
	SLAVE_HEALTH[u] = { state = s_hs }
	local m_hs = nil
	if u._owned then
		m_hs = {
			max_hitpoints = base_hp,
			hitpoints = hp_init,
			hitpoints_real = hp_init,
			constitution = cons,
			is_dead = opts.is_dead == true,
			dirty = false,
		}
		MASTER_HEALTH[u] = { state = m_hs }
	end
	local es = {
		settings = s,
		enemy_helper = opts.helper or { _h = path },
		wanted_speed = opts.wanted_speed or 4.0,
		mover_state = { slow_multiplier = opts.slow_mult or 1.0 },
	}
	SLAVE_ENEMY[u] = { state = es }
	if u._owned then
		MASTER_ENEMY[u] = { state = es }
	end
	return u, m_hs, s_hs, es
end

local function clear_entities()
	for k in pairs(MASTER_HEALTH) do MASTER_HEALTH[k] = nil end
	for k in pairs(SLAVE_HEALTH) do SLAVE_HEALTH[k] = nil end
	for k in pairs(SLAVE_ENEMY) do SLAVE_ENEMY[k] = nil end
	for k in pairs(MASTER_ENEMY) do MASTER_ENEMY[k] = nil end
end

local function set_mods(tbl)
	CM.mods = {}
	if type(tbl) == "table" then
		for k, v in pairs(tbl) do CM.mods[k] = v end
	end
	C.sync_enemy_layer()
end

local function step_world(dt)
	SIM_TIME = SIM_TIME + (dt or 0.1)
	WorldManager.update(WorldManager, dt or 0.1)
end

-- ============================================================================
-- 1. 3.1 节 enemy_params 客机跟随 + 主从 patch_live_health + 总线协同 + 生成钳上限与 hp_over_dr
-- ============================================================================
do
	-- 1a. 客机 follow=true -> 设置表被改，在场主端怪改上限+按比例血+set_protected+dirty，从端怪只改上限，倒地/死怪不拉血
	clear_entities()
	GAME_STATE.is_server = false
	EP.follow = true
	step_world(0.1) -- 同步 G.guest=true, blocked=false
	check(EP.guest == true and EP.data_blocked() == false, "3.1a: guest with follow=true -> not blocked")

	local u_m, m_hs, s_hs = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 101, hp = 175 }) -- 50% 血
	local u_s, _, s_only_hs = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 102, hp = 200 })
	local u_down, d_m_hs, d_s_hs = spawn_enemy({ path = "characters/cyborg_ifv/cyborg_ifv", owned = true, go_id = 103, hp = -50 }) -- 倒地负血

	PROTECTED_LOG = {}
	local res = EP.apply("common=health_info.health*3")
	check(res:sub(1, 3) == "ok:", "3.1a: apply common*3 ok, got " .. tostring(res))
	check(approx(SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"].health_info.health, 1050),
		"3.1a: guest follow=true modifies settings table 350*3=1050")
	check(m_hs.max_hitpoints == 1050 and approx(m_hs.hitpoints_real, 525, 1) and m_hs.dirty == true,
		"3.1a: owned master max=1050, hp_real proportional 525, dirty=true, got " .. tostring(m_hs.max_hitpoints) .. "/" .. tostring(m_hs.hitpoints_real))
	check(#PROTECTED_LOG >= 1 and PROTECTED_LOG[1].key == "hitpoints_real",
		"3.1a: master hitpoints_real written via set_protected")
	check(s_hs.max_hitpoints == 1050 and s_hs.hitpoints == 175,
		"3.1a: slave mirror of owned unit updates max_hitpoints only, hitpoints untouched (175)")
	check(s_only_hs.max_hitpoints == 1050 and s_only_hs.hitpoints == 200,
		"3.1a: remote-owned slave updates max_hitpoints only, hitpoints untouched (200)")
	check(d_m_hs.max_hitpoints == 480 and d_m_hs.hitpoints_real == -50 and d_s_hs.max_hitpoints == 480,
		"3.1a: downed enemy (hp<=0) updates max only, never heals back to positive")

	-- 1b. follow 变 false -> tick 边沿放回设置表与在场怪血量上限
	EP.follow = false
	step_world(0.1)
	check(EP.data_blocked() == true, "3.1b: follow=false -> data_blocked=true")
	check(approx(SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"].health_info.health, 350),
		"3.1b: follow=false restores settings table to 350")
	check(m_hs.max_hitpoints == 350 and approx(m_hs.hitpoints_real, 175, 1) and s_only_hs.max_hitpoints == 350,
		"3.1b: follow=false restores live enemy max_hitpoints to 350 & proportional hp 175")

	-- follow 再变 true -> 自动重套
	EP.follow = true
	step_world(0.1)
	check(approx(SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"].health_info.health, 1050) and m_hs.max_hitpoints == 1050,
		"3.1b2: follow back to true re-applies table & live max_hitpoints")

	-- 1c. 数据页 x3 后血量总线再 x2 -> 最终 x6，反复 100 次不变；关掉数据页 -> 回到原版 x 总线(x2)；再测同倍率边界
	EP.apply("reset")
	GAME_STATE.is_server = true
	EP.follow = false
	step_world(0.1)
	clear_entities()
	local u_bus, bm_hs, bs_hs = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 104, hp = 350 })
	EP.apply("common=health_info.health*3")
	check(bm_hs.max_hitpoints == 1050, "3.1c pre: data page x3 -> 1050")
	set_mods({ k16_hp_mult = 2.0 })
	B.scan_hp(GAME_STATE)
	check(bm_hs.max_hitpoints == 2100 and bs_hs.max_hitpoints == 2100 and approx(bm_hs.hitpoints_real, 2100, 1),
		"3.1c: data x3 + bus x2 = x6 (2100), got " .. tostring(bm_hs.max_hitpoints))
	for _ = 1, 100 do
		EP.patch_live_health(false)
		B.scan_hp(GAME_STATE)
	end
	check(bm_hs.max_hitpoints == 2100 and bs_hs.max_hitpoints == 2100,
		"3.1c: 100 iterations stable at 2100 (no compounding), got " .. tostring(bm_hs.max_hitpoints))

	-- 关掉数据页 -> 回到原版(350) x 总线(2) = 700
	EP.apply("reset")
	B.scan_hp(GAME_STATE)
	check(bm_hs.max_hitpoints == 700 and bs_hs.max_hitpoints == 700 and approx(bm_hs.hitpoints_real, 700, 1),
		"3.1c: reset data page -> returns to vanilla * bus (350*2=700), got " .. tostring(bm_hs.max_hitpoints))

	-- 同倍率边界：当前只有总线 x2 (max=700, base=350)，此时数据页设 x2 (want=700) -> 总线必须更新到 700*2=1400
	EP.apply("common=health_info.health*2")
	B.scan_hp(GAME_STATE)
	check(bm_hs.max_hitpoints == 1400 and bs_hs.max_hitpoints == 1400,
		"3.1c same-mult boundary: bus x2 then data x2 -> 1400, got " .. tostring(bm_hs.max_hitpoints))

	-- 全部关掉 -> 回到 350
	EP.apply("reset")
	set_mods({})
	B.scan_hp(GAME_STATE)
	check(bm_hs.max_hitpoints == 350 and bs_hs.max_hitpoints == 350,
		"3.1c cleanup: both off -> back to 350, got " .. tostring(bm_hs.max_hitpoints))

	-- 1d. 生成时上限钳：普通怪 <= 32000，Boss <= 500000，hp_over_dr 折算减伤（仅敌人 + health）
	clear_entities()
	EP.apply("common=health_info.health*100")
	local u_norm = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 105 })
	local u_boss = spawn_enemy({ path = "characters/bug_boss/bug_boss", owned = true, go_id = 106 })
	local s_norm = LoadoutSettings.get_upgraded_settings(u_norm)
	local s_boss = LoadoutSettings.get_upgraded_settings(u_boss)
	check(s_norm.health_info.health == 32000, "3.1d: normal enemy x100 (35000) capped at 32000, got " .. tostring(s_norm.health_info.health))
	check(approx(EP.hp_over_dr(u_norm), 32000 / 35000, 1e-4),
		"3.1d: normal hp_over_dr = 32000/35000, got " .. tostring(EP.hp_over_dr(u_norm)))
	check(s_boss.health_info.health == 500000, "3.1d: boss x100 (4000000) capped at 500000, got " .. tostring(s_boss.health_info.health))
	check(approx(EP.hp_over_dr(u_boss), 500000 / 4000000, 1e-4),
		"3.1d: boss hp_over_dr = 500000/4000000 (0.125), got " .. tostring(EP.hp_over_dr(u_boss)))
	-- 伤害总线折算减伤：敌人 health 吃，shield 不吃，潜兵不吃
	local u_player = { _alive = true, _path = "characters/helldiver_private_01/helldiver_private_01", _comps = { character = true, health = true }, _owned = true }
	check(approx(B.damage_mult(GAME_STATE, u_norm, {}, "health"), 32000 / 35000, 1e-4),
		"3.1d: damage bus applies hp_over_dr to enemy health")
	check(approx(B.damage_mult(GAME_STATE, u_norm, {}, "shield"), 1.0, 1e-4),
		"3.1d: damage bus does NOT apply hp_over_dr to shield")
	check(approx(B.damage_mult(GAME_STATE, u_player, {}, "health"), 1.0, 1e-4),
		"3.1d: damage bus does NOT apply hp_over_dr to helldiver")

	-- Boss 未超 500000 时不折减伤（40000 * 10 = 400000 <= 500000）
	EP.apply("common=health_info.health*10")
	check(SETTINGS_BY_PATH["characters/bug_boss/bug_boss"].health_info.health == 400000 and approx(EP.hp_over_dr(u_boss), 1.0),
		"3.1d: boss 40000*10=400000 <= 500000 -> uncapped, dr=1.0")
	EP.apply("reset")
	check(approx(EP.hp_over_dr(u_norm), 1.0) and approx(B.damage_mult(GAME_STATE, u_norm, {}, "health"), 1.0),
		"3.1d: reset clears hp_over_dr back to 1.0")
end

-- ============================================================================
-- 2. 3.2 节 敌军表层控件层（mult/add/set/min/max/units/不累乘/reset保留/客机挡数据页不挡控件层/better_gear零重叠）
-- ============================================================================
do
	local tank_s = SETTINGS_BY_PATH["characters/bug_tank/bug_tank"]
	local war_s = SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"]
	local hd_s = SETTINGS_BY_PATH["characters/helldiver_private_01/helldiver_private_01"]

	-- 2a. 控件层 mult / add / set / min / max / round / units（含 __protected_table 代理）
	EP.set_ctl_layer({
		all = {
			["enemy_info.aoe_cooldown"] = { mult = 0.5, min = 0.25 }, -- 只有 tank 有，warrior 不应被误造键
			["health_info.armor_min"] = { add = 15, max = 1010 },
		},
		names = {
			bug_impaler = {
				["enemy_info.burrow_num_tentacles"] = { set = 5.6, round = true, min = 3, max = 8 },
			},
		},
		units = {
			["characters/illuminate_illusionist/illuminate_illusionist_bomb"] = {
				["homing_info.max_velocity"] = { mult = 2.0, max = 20 },
				["health_info.health"] = { mult = 2.5 },
			},
		},
	}, "test_ctl_ops")

	check(approx(tank_s.enemy_info.aoe_cooldown, 2.5), "3.2a: ctl mult 5*0.5=2.5")
	check(war_s.enemy_info.aoe_cooldown == nil, "3.2a: ctl all skips missing field on bug_warrior")
	check(tank_s.health_info.armor_min == 1010 and war_s.health_info.armor_min == 15,
		"3.2a: ctl add + max clamp (tank 1000+15->1010, warrior 0+15->15)")
	check(SETTINGS_BY_PATH["characters/bug_impaler/bug_impaler"].enemy_info.burrow_num_tentacles == 6,
		"3.2a: ctl set + round 5.6 -> 6")
	check(approx(ORB_RAW.homing_info.max_velocity, 16) and approx(ORB_RAW.health_info.health, 150) and ORB_RAW.explosive_info.blast_power == 40,
		"3.2a: ctl units writes through __protected_table proxy cleanly, leaves explosive_info untouched")
	check(hd_s.health_info.armor_min == 0, "3.2a: helldiver settings untouched by enemy ctl layer")

	-- 2b. 数据页 x2 + 控件层 x1.5 = 原值 x3，反复 100 次 get_upgraded_settings 不累乘
	EP.set_ctl_layer({}, "")
	check(approx(tank_s.enemy_info.aoe_cooldown, 5.0) and tank_s.health_info.armor_min == 1000 and approx(ORB_RAW.homing_info.max_velocity, 8),
		"3.2b pre: empty ctl layer restores all enemy & unit fields")

	EP.apply("common=enemy_info.aoe_cooldown*2")
	check(approx(tank_s.enemy_info.aoe_cooldown, 10.0), "3.2b: data page x2 -> 10.0")
	EP.set_ctl_layer({ all = { ["enemy_info.aoe_cooldown"] = { mult = 1.5 } } }, "test_mul_15")
	check(approx(tank_s.enemy_info.aoe_cooldown, 15.0), "3.2b: data x2 + ctl x1.5 = orig x3 (15.0)")
	for _ = 1, 100 do
		LoadoutSettings.get_upgraded_settings("characters/bug_tank/bug_tank")
	end
	check(approx(tank_s.enemy_info.aoe_cooldown, 15.0), "3.2b: 100x get_upgraded_settings never compounds (15.0)")

	-- 2c. 清层放回但保留数据页改动；数据页 reset 后控件层还在；客机数据页被挡时控件层照样生效
	EP.set_ctl_layer({}, "")
	check(approx(tank_s.enemy_info.aoe_cooldown, 10.0), "3.2c: clear ctl layer preserves data page x2 (10.0)")

	EP.set_ctl_layer({ all = { ["enemy_info.aoe_cooldown"] = { mult = 1.5 } } }, "test_mul_15")
	EP.apply("reset")
	check(approx(tank_s.enemy_info.aoe_cooldown, 7.5), "3.2c: data reset preserves ctl layer (5*1.5=7.5)")

	EP.apply("common=enemy_info.aoe_cooldown*2")
	check(approx(tank_s.enemy_info.aoe_cooldown, 15.0), "3.2c pre: data x2 + ctl x1.5 = 15.0")
	GAME_STATE.is_server = false
	EP.follow = false
	EP.tick(0.1)
	check(EP.data_blocked() == true and approx(tank_s.enemy_info.aoe_cooldown, 7.5),
		"3.2c: guest data_blocked suppresses data page but keeps manual ctl layer active (5*1.5=7.5)")
	-- 再用真实 K16 参数走整帧 step_world 验证：客机数据页被挡时 K16 控件层照样生效
	set_mods({ k16_cd = 1.5 })
	step_world(0.55)
	check(EP.data_blocked() == true and approx(tank_s.enemy_info.aoe_cooldown, 7.5),
		"3.2c2: guest data_blocked keeps K16 ctl layer active across WorldManager ticks (5*1.5=7.5)")
	set_mods({})

	GAME_STATE.is_server = true
	step_world(0.1)
	EP.apply("reset")
	EP.set_ctl_layer({}, "")
	check(approx(tank_s.enemy_info.aoe_cooldown, 5.0), "3.2c cleanup: back to vanilla 5.0")

	-- 2d. better_gear 7 字段不在任何 K16 表层里
	set_mods({
		k16_armor_mode = "add",
		k16_armor_add = 30,
		k16_illum_delay = 0.2,
		k16_illum_rate = 2.0,
		k16_speed = 1.6,
		k16_cd = 0.5,
		k16_spread = 0.2,
		k16_snipe = 0.5,
	})
	local full_layer = C.build_enemy_layer()
	local bg_hit = nil
	for p in pairs(full_layer.all) do
		if C.BETTER_GEAR_ENEMY_FIELDS[p] then bg_hit = "all:" .. p end
	end
	for ename, ops in pairs(full_layer.names) do
		for p in pairs(ops) do
			if C.BETTER_GEAR_ENEMY_FIELDS[p] then bg_hit = ename .. ":" .. p end
		end
	end
	check(bg_hit == nil, "3.2d: K16 ctl layer has ZERO overlap with better_gear 7 enemy fields, hit=" .. tostring(bg_hit))
	set_mods({})
end

-- ============================================================================
-- 3. 3.2 节 公共底子：晚到补装 + 移速拦截 + 单位指纹 + 统一死亡/生成事件 + 地面光圈 + custom_modifiers 接口
-- ============================================================================
do
	-- 3a. 晚到补装（EnemyComponent 此时才定义 -> tick 补装并写 INFO 日志）
	local calc_calls = {}
	local orig_calc = function(helper, dir, speed, sf, ff, vel, dt)
		calc_calls[#calc_calls + 1] = { helper = helper, speed = speed }
		return dir, speed, 0
	end
	EnemyHelper = { calculate_movement = orig_calc }
	local should_throw = false
	EnemyComponent = {
		update_masters = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				EnemyHelper.calculate_movement(st.enemy_helper, { x = 1, y = 0, z = 0 }, st.wanted_speed * st.mover_state.slow_multiplier, nil, nil, nil, dt)
			end
			if should_throw then
				error("simulated_update_masters_crash")
			end
			return "ok_ret", 99
		end,
	}
	local log_n_before = #LOGS
	step_world(0.05)
	check(EnemyComponent._hb_ctl_enemy_speed == true, "3.2e: late-loaded EnemyComponent hooked on tick")
	local found_log = false
	for i = log_n_before + 1, #LOGS do
		if tostring(LOGS[i].msg):find("EnemyComponent.update_masters", 1, true) then found_log = true end
	end
	check(found_log, "3.2e: hook install logged INFO once")

	-- 零贡献时不换函数
	clear_entities()
	local u_own, _, _, es_own = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 201, wanted_speed = 4.0 })
	local u_rem, _, _, es_rem = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 202, wanted_speed = 4.0 })
	local ents = { [u_own] = { state = es_own }, [u_rem] = { state = es_rem } }
	local saw_same_fn = false
	local spy_orig = EnemyComponent.update_masters
	-- 直接在无贡献时检查：calculate_movement 引用保持 orig_calc
	local fn_inside = nil
	local saved_cm = EnemyHelper.calculate_movement
	EnemyHelper.calculate_movement = function(helper, dir, speed, ...)
		fn_inside = EnemyHelper.calculate_movement
		return orig_calc(helper, dir, speed, ...)
	end
	local cur_base_calc = EnemyHelper.calculate_movement
	calc_calls = {}
	local r1, r2 = EnemyComponent.update_masters(EnemyComponent, ents, 0.05)
	check(fn_inside == cur_base_calc and r1 == "ok_ret" and r2 == 99,
		"3.2f: zero active speed contrib does NOT wrap calculate_movement and preserves return values")

	-- 有贡献时：只乘本机主端第 3 参，绝不改 state.wanted_speed 与设置表，钳到 0.2~2.5
	EnemyHelper.calculate_movement = orig_calc
	C.add_enemy_speed_contrib("test_spd", function(st, u) return 1.5 end, function() return true end)
	calc_calls = {}
	EnemyComponent.update_masters(EnemyComponent, ents, 0.05)
	check(EnemyHelper.calculate_movement == orig_calc, "3.2f: calculate_movement restored after normal call")
	local own_spd, rem_spd
	for _, rec in ipairs(calc_calls) do
		if rec.helper == es_own.enemy_helper then own_spd = rec.speed end
		if rec.helper == es_rem.enemy_helper then rem_spd = rec.speed end
	end
	check(approx(own_spd, 6.0) and approx(rem_spd, 4.0),
		"3.2f: speed hook scales owned master only (6.0 vs 4.0), got " .. tostring(own_spd) .. "/" .. tostring(rem_spd))
	check(es_own.wanted_speed == 4.0 and SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"].enemy_info.movement_speed == 4.0,
		"3.2f: state.wanted_speed and settings table never mutated")

	-- 钳制 0.2 ~ 2.5
	C.add_enemy_speed_contrib("test_spd2", function() return 10.0 end, function() return true end)
	calc_calls = {}
	EnemyComponent.update_masters(EnemyComponent, { [u_own] = { state = es_own } }, 0.05)
	check(approx(calc_calls[1].speed, 4.0 * 2.5), "3.2f: speed contrib clamped at upper 2.5 (10.0), got " .. tostring(calc_calls[1].speed))
	C.add_enemy_speed_contrib("test_spd", function() return 0.01 end, function() return true end)
	C.add_enemy_speed_contrib("test_spd2", nil)
	calc_calls = {}
	EnemyComponent.update_masters(EnemyComponent, { [u_own] = { state = es_own } }, 0.05)
	check(approx(calc_calls[1].speed, 4.0 * 0.2), "3.2f: speed contrib clamped at lower 0.2 (0.8), got " .. tostring(calc_calls[1].speed))

	-- 原函数抛错：必须换回 calculate_movement 并原样把错误抛出
	should_throw = true
	local ok_err, err_msg = pcall(EnemyComponent.update_masters, EnemyComponent, { [u_own] = { state = es_own } }, 0.05)
	should_throw = false
	check(not ok_err and tostring(err_msg):find("simulated_update_masters_crash", 1, true) ~= nil,
		"3.2f: error propagated cleanly from update_masters")
	check(EnemyHelper.calculate_movement == orig_calc,
		"3.2f: calculate_movement 100% restored even when update_masters throws")
	C.add_enemy_speed_contrib("test_spd", nil)

	-- 3b. 单位指纹 C.enemy_roll(unit, salt)
	local m1_u = { _alive = true, _go_id = 7777 }
	local m2_u = { _alive = true, _go_id = 7777 } -- 另一台机器的不同 unit 句柄，相同 go_id
	local no_id_u = { _alive = true, _go_id = nil }
	local r_m1 = C.enemy_roll(m1_u, 1201)
	local r_m2 = C.enemy_roll(m2_u, 1201)
	local r_salt2 = C.enemy_roll(m1_u, 1301)
	check(type(r_m1) == "number" and r_m1 >= 0 and r_m1 < 1, "3.2g: enemy_roll returns [0, 1)")
	check(r_m1 == r_m2, "3.2g: two machines with same go_id + seed produce identical roll")
	check(r_m1 ~= r_salt2, "3.2g: different salt produces different roll")
	check(C.enemy_roll(no_id_u, 1201) == nil, "3.2g: missing go_id returns nil")
	-- 句柄复用换了 go_id -> 自动作废重算
	m1_u._go_id = 8888
	local r_reused = C.enemy_roll(m1_u, 1201)
	check(r_reused ~= r_m1, "3.2g: reused unit handle with new go_id invalidates cache")

	-- 3c. 统一死亡事件 & 新刷怪事件（每只仅触发一次，客机负责的怪在房主也触发，带上一帧坐标和 info）
	clear_entities()
	C.reset_enemy(false)
	local spawned_ev, dead_ev = {}, {}
	C.on_enemy_spawned("test_sp", function(st, u, info)
		spawned_ev[#spawned_ev + 1] = { u = u, info = info }
	end)
	C.on_enemy_dead("test_dl", function(st, u, pos, info)
		dead_ev[#dead_ev + 1] = { u = u, pos = pos, info = info }
	end)

	local u_host_tank, hm_hs, hs_hs = spawn_enemy({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 301, x = 11, y = 22 })
	local u_guest_war, _, gs_hs = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 302, x = 33, y = 44 })
	local u_vanish, _, vs_hs = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 303, x = 55, y = 66, hp = 10 })

	step_world(0.05)
	check(#spawned_ev == 3 and #dead_ev == 0, "3.2h: 3 alive enemies fire spawned once, 0 dead")
	step_world(0.05)
	check(#spawned_ev == 3, "3.2h: spawned does NOT refire on subsequent frames")

	-- 客机负责的怪死亡（is_dead 变真），房主负责的怪也死亡
	gs_hs.is_dead = true
	gs_hs.hitpoints = 0
	u_host_tank.x, u_host_tank.y = 19, 29
	step_world(0.05) -- 房主坦克更新到 (19, 29)，客机战士已死
	check(#dead_ev == 1 and dead_ev[1].u == u_guest_war and dead_ev[1].info.owned == false and dead_ev[1].info.name == "bug_warrior",
		"3.2h: guest-owned enemy death fires on host with owned=false & name")
	check(dead_ev[1].pos and dead_ev[1].pos.x == 33 and dead_ev[1].pos.y == 44,
		"3.2h: dead event carries last known pos (33, 44)")

	-- 坦克死亡且随后多帧尸体停留 -> 仅触发一次，带 heavy=true 与 (19, 29)
	hs_hs.is_dead = true
	hm_hs.is_dead = true
	u_host_tank._alive = false
	step_world(0.05)
	step_world(0.05)
	step_world(0.05)
	check(#dead_ev == 2 and dead_ev[2].u == u_host_tank and dead_ev[2].info.owned == true and dead_ev[2].info.heavy == true,
		"3.2h: heavy enemy death fires strictly once with heavy=true")
	check(dead_ev[2].pos and dead_ev[2].pos.x == 19 and dead_ev[2].pos.y == 29,
		"3.2h: dead unit uses cached last-frame pos (19, 29)")

	-- 单位消失前最后一次活且血 <= 0 -> 补发一次
	vs_hs.hitpoints = 0
	-- 模拟未设 is_dead 但同帧直接从实体表消失（先记到 0 血且下一帧移除，这里让 last_hp=0 的上一帧再消失）
	C._enemy_track[u_vanish].last_hp = 0
	SLAVE_ENEMY[u_vanish] = nil
	u_vanish._alive = false
	step_world(0.05)
	check(#dead_ev == 3 and dead_ev[3].u == u_vanish, "3.2h: vanished enemy with last_hp<=0 fires dead once")
	step_world(0.05)
	check(#dead_ev == 3, "3.2h: vanished enemy does not refire")

	C.on_enemy_spawned("test_sp", nil)
	C.on_enemy_dead("test_dl", nil)

	-- 3d. 敌人地面蓝圈 C.enemy_ring(unit, radius)
	FX_LOG = {}
	local u_ring = spawn_enemy({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 310, x = 5, y = 6 })
	check(C.enemy_ring_effect_for(6) == "effects/hb_tesla_ring_075x", "3.2i: radius 6m -> 075x")
	check(C.enemy_ring_effect_for(10) == "effects/hb_tesla_ring_125x", "3.2i: radius 10m -> 125x")
	check(C.enemy_ring_effect_for(14) == "effects/hb_tesla_ring_156x", "3.2i: radius 14m -> 156x")
	check(C.enemy_ring(u_ring, 10) == true and #FX_LOG == 1 and (FX_LOG[1].path == "effects/hb_enemy_ring_125x" or FX_LOG[1].path == "effects/hb_tesla_ring_125x"),
		"3.2i: enemy_ring draws 125x particle on local world")
	check(C.enemy_ring(u_ring, 10) == false and #FX_LOG == 1, "3.2i: enemy_ring throttled within 0.5s")
	SIM_TIME = SIM_TIME + 0.55
	check(C.enemy_ring(u_ring, 10) == true and #FX_LOG == 2, "3.2i: enemy_ring redraws after 0.5s")
	CAN_GET_PARTICLES = false
	SIM_TIME = SIM_TIME + 0.6
	check(C.enemy_ring(u_ring, 10) == false and #FX_LOG == 2, "3.2i: Application.can_get=false skips drawing")
	CAN_GET_PARTICLES = true

	-- 3e. custom_modifiers 1.6 节小接口：is_heavy_enemy / is_boss_enemy / resolve_profile enemy_scale_extra
	local u_b = spawn_enemy({ path = "characters/bug_boss/bug_boss", owned = true, go_id = 311 })
	check(CM.is_heavy_enemy(u_ring) == true and CM.is_boss_enemy(u_b) == true and CM.is_boss_enemy(u_ring) == false,
		"3.2j: CM.is_heavy_enemy / is_boss_enemy accurate")
	local saved_enemy_scale_extra = C.enemy_scale_extra
	C.enemy_scale_extra = function(st, u) return 1.5 end
	local prof1 = CM.resolve_profile(GAME_STATE, u_ring)
	check(approx(prof1.scale, 1.5), "3.2j: resolve_profile applies enemy_scale_extra (1.5), got " .. tostring(prof1.scale))
	C.enemy_scale_extra = function(st, u) return 9.0 end -- 应钳到 2.0
	local prof2 = CM.resolve_profile(GAME_STATE, u_ring)
	check(approx(prof2.scale, 2.0), "3.2j: resolve_profile clamps enemy_scale_extra to <=2.0, got " .. tostring(prof2.scale))
	C.enemy_scale_extra = function(st, u) return 0.1 end -- 应钳到 0.5
	local prof3 = CM.resolve_profile(GAME_STATE, u_ring)
	check(approx(prof3.scale, 0.5), "3.2j: resolve_profile clamps enemy_scale_extra to >=0.5, got " .. tostring(prof3.scale))
	C.enemy_scale_extra = saved_enemy_scale_extra
end

-- ============================================================================
-- 4. 3.3 节 K16 本批 6 个元素：E097 / E098 / E100 / E103 / E104 / E106
-- ============================================================================
do
	clear_entities()
	C.reset_enemy(false)
	EP.apply("reset")
	set_mods({})

	-- E097 敌军血量倍率：仅敌人吃，潜兵不吃，叠乘重甲合体，关掉/自动停放回
	local u_e, em_hs, es_hs = spawn_enemy({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 401 })
	local u_p = { _alive = true, _path = "characters/helldiver_private_01/helldiver_private_01", _comps = { character = true, health = true }, _owned = true }
	set_mods({ k16_hp_mult = 2.5 })
	check(approx(B.hp_mult(GAME_STATE, u_e), 2.5), "E097: enemy hp_mult = 2.5")
	check(approx(B.hp_mult(GAME_STATE, u_p), 1.0), "E097: helldiver hp_mult stays 1.0")
	B.scan_hp(GAME_STATE)
	check(em_hs.max_hitpoints == 5250 and es_hs.max_hitpoints == 5250,
		"E097: tank 2100*2.5 = 5250 on master & slave, got " .. tostring(em_hs.max_hitpoints))
	-- 叠加重甲合体 hp_mult = 2.0 -> 2.5 * 2.0 = 5.0 (10500)
	CM.bindings = { { target = "heavy_enemies", effect = "hp_mult", val = 2.0 } }
	B.scan_hp(GAME_STATE)
	check(em_hs.max_hitpoints == 10500, "E097: stacks multiplicatively with heavy_enemies binding (2100*5=10500), got " .. tostring(em_hs.max_hitpoints))
	CM.bindings = {}
	-- 自动停（PLAY_BLOCKED）-> 放回 2100
	PLAY_BLOCKED = true
	B.scan_hp(GAME_STATE)
	check(em_hs.max_hitpoints == 2100, "E097: PLAY_BLOCKED restores to 2100, got " .. tostring(em_hs.max_hitpoints))
	PLAY_BLOCKED = false
	set_mods({})
	B.scan_hp(GAME_STATE)
	check(em_hs.max_hitpoints == 2100, "E097: reset to 1.0 restores to 2100")

	-- E098 敌军护甲：strip（本体 + 部位甲新表不改原表）/ add（仅本体加甲）/ 不碰潜兵 / 还原
	local tank_s = SETTINGS_BY_PATH["characters/bug_tank/bug_tank"]
	local hulk_s = SETTINGS_BY_PATH["characters/cyborg_hulk/cyborg_hulk"]
	local hd_s = SETTINGS_BY_PATH["characters/helldiver_private_01/helldiver_private_01"]
	local orig_hd_zones = hd_s.damage_zones

	set_mods({ k16_armor_mode = "strip" })
	check(tank_s.health_info.armor_min == 0 and tank_s.health_info.armor_max == 0, "E098 strip: tank body armor = 0/0")
	check(tank_s.damage_zones ~= ORIG_TANK_ZONES, "E098 strip: damage_zones replaced with NEW table")
	check(tank_s.damage_zones[4].armor_min == 0 and tank_s.damage_zones[4].armor_max == 0 and tank_s.damage_zones[4].dir == 180,
		"E098 strip: tank back damage_zone armor stripped to 0/0, dir kept")
	check(ORIG_TANK_ZONES[4].armor_min == 45 and ORIG_TANK_ZONES[4].armor_max == 45,
		"E098 strip: original damage_zones subtable NEVER mutated in place")
	check(hulk_s.damage_zones[1].armor_min == 0 and hulk_s.damage_zones[2].armor_max == 0,
		"E098 strip: hulk shield zones stripped to 0/0")
	check(hd_s.health_info.armor_max == 35 and hd_s.damage_zones == orig_hd_zones and hd_s.damage_zones[1].armor_max == 100,
		"E098 strip: helldiver body & shield zones completely untouched")

	set_mods({ k16_armor_mode = "add", k16_armor_add = 25 })
	check(tank_s.health_info.armor_min == 1025 and tank_s.health_info.armor_max == 1525,
		"E098 add: tank body armor +25 -> 1025/1525")
	check(tank_s.damage_zones == ORIG_TANK_ZONES and tank_s.damage_zones[4].armor_min == 45,
		"E098 add: damage_zones restored to original (zone armor NOT increased)")
	check(hd_s.health_info.armor_min == 0 and hd_s.health_info.armor_max == 35,
		"E098 add: helldiver armor untouched")

	set_mods({ k16_armor_mode = "vanilla" })
	check(tank_s.health_info.armor_min == 1000 and tank_s.health_info.armor_max == 1500 and tank_s.damage_zones == ORIG_TANK_ZONES,
		"E098 vanilla: body armor & damage_zones restored exactly")

	-- E100 光能原生护盾回复：仅改带 enemy_info + shield_info 的光能怪，不碰虫族/潜兵/SH-20
	local tri_s = SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"]
	local ill_s = SETTINGS_BY_PATH["characters/illuminate_illusionist/illuminate_illusionist"]
	local war_s = SETTINGS_BY_PATH["characters/bug_warrior/bug_warrior"]
	local sh20_s = SETTINGS_BY_PATH["equipment/equipment_shield_generator_pack_01"]

	set_mods({ k16_illum_delay = 0.1, k16_illum_rate = 2.5 })
	check(approx(tri_s.shield_info.shield_regen_delay, 0.4) and approx(tri_s.shield_info.shield_regen, 1665),
		"E100: tripod delay 4*0.1=0.4, regen 666*2.5=1665")
	check(approx(ill_s.shield_info.shield_regen_delay, 0.15), "E100: illusionist delay 1.5*0.1=0.15 (>=0.1)")
	check(war_s.shield_info == nil, "E100: bug_warrior without shield_info not polluted")
	check(hd_s.shield_info.shield_regen_delay == 10.0 and hd_s.shield_info.shield_regen == 20,
		"E100: helldiver shield_info untouched")
	check(sh20_s.backpack_info.character_shield_info.shield_regen_delay == 15,
		"E100: SH-20 backpack untouched")
	set_mods({})
	check(approx(tri_s.shield_info.shield_regen_delay, 4.0) and approx(tri_s.shield_info.shield_regen, 666),
		"E100 restore: tripod shield_info back to 4.0 / 666")

	-- E103 敌军移速与冲锋移速：主端移速拦截 + 3 种直读冲锋怪表层（不含 Boss/IFV 防二次乘）
	local dog_s = SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"]
	local ifv_s = SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"]
	local boss_s = SETTINGS_BY_PATH["characters/bug_boss/bug_boss"]
	local u_w, _, _, es_w = spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 402, wanted_speed = 5.0 })

	set_mods({ k16_speed = 1.4 })
	local seen_spd = nil
	local orig_calc2 = EnemyHelper.calculate_movement
	EnemyHelper.calculate_movement = function(h, d, spd, ...)
		seen_spd = spd
		return d, spd, 0
	end
	EnemyComponent.update_masters(EnemyComponent, { [u_w] = { state = es_w } }, 0.05)
	EnemyHelper.calculate_movement = orig_calc2
	check(approx(seen_spd, 7.0) and es_w.wanted_speed == 5.0,
		"E103: regular enemy movement intercepted 5.0*1.4=7.0 without mutating wanted_speed")
	check(approx(tank_s.enemy_info.rush_movement_speed, 8.0 * 1.4) and approx(dog_s.enemy_info.rush_movement_speed, 10.0 * 1.4),
		"E103: tank & dog direct rush_movement_speed scaled x1.4")
	check(approx(boss_s.enemy_info.rush_movement_speed, 9.0) and approx(ifv_s.enemy_info.rush_movement_speed, 6.0),
		"E103: bug_boss & cyborg_ifv rush_movement_speed NOT modified in table (prevents double-mult with calculate_movement)")
	set_mods({})
	check(approx(tank_s.enemy_info.rush_movement_speed, 8.0) and approx(dog_s.enemy_info.rush_movement_speed, 10.0),
		"E103 restore: rush_movement_speed back to 8.0 / 10.0")

	-- E104 敌军攻击与技能冷却：白名单缩放、>=0.25s 钳制、melee_info.duration 避 0.1 且 >= delay、firerate 仅 3 种连发怪、死字段不动、与 K18 叠乘只钳一次
	local imp_s = SETTINGS_BY_PATH["characters/bug_impaler/bug_impaler"]
	local ob_s = SETTINGS_BY_PATH["characters/illuminate_obelisk/illuminate_obelisk"]
	local ha_s = SETTINGS_BY_PATH["characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate"]
	local can_s = SETTINGS_BY_PATH["characters/cyborg_soldier_cannon/cyborg_soldier_cannon"]
	local hun_s = SETTINGS_BY_PATH["characters/illuminate_hunter/illuminate_hunter"]
	local hune_s = SETTINGS_BY_PATH["characters/illuminate_hunter/illuminate_hunter_elite"]

	set_mods({ k16_cd = 0.3 })
	check(approx(tank_s.enemy_info.rush_cooldown, 1.8) and approx(tank_s.enemy_info.aoe_cooldown, 1.5),
		"E104: tank rush_cd 6*0.3=1.8, aoe_cd 5*0.3=1.5")
	check(approx(imp_s.enemy_info.burrow_cooldown, 0.3) and approx(ob_s.enemy_info.shield_wall_cooldown, 1.2),
		"E104: impaler burrow_cd 1*0.3=0.3, obelisk shield_wall_cd 4*0.3=1.2")
	check(approx(ifv_s.enemy_info.spawn_group_cooldown, 4.5) and approx(ifv_s.enemy_info.turret_turn_cooldown, 0.3),
		"E104: ifv spawn_group_cd 15*0.3=4.5, turret_turn_cd 1*0.3=0.3")
	check(approx(ifv_s.enemy_info.shoot_cooldown_time, 8.0),
		"E104: dead field ifv.shoot_cooldown_time untouched (8.0)")
	check(approx(dog_s.enemy_info.rush_cooldown, 0.3), "E104: dog rush_cd 1*0.3=0.3")
	-- 钳 >= 0.25s 验证（0.3 * 1.0 = 0.3；再叠模拟 K18 冲锋冷却 0.5 -> 1.0 * 0.3 * 0.5 = 0.15 钳 0.25）
	C.add_enemy_layer_contrib("test_k18_sim", function(layer)
		local ne = C.ensure_enemy_name_entry(layer, "cyborg_dog")
		C.merge_enemy_op(ne, "enemy_info.rush_cooldown", { mult = 0.5, min = 0.25 })
		return "k18_dog_cd=0.5"
	end)
	C.sync_enemy_layer()
	check(approx(dog_s.enemy_info.rush_cooldown, 0.25),
		"E104 + K18 stack: 1.0 * 0.3 * 0.5 = 0.15 clamped once to 0.25, got " .. tostring(dog_s.enemy_info.rush_cooldown))
	C.add_enemy_layer_contrib("test_k18_sim", nil)
	C.sync_enemy_layer()

	-- melee_info.duration：bug_warrior 0.9*0.3=0.27 -> 钳 >= delay(0.35)；bug_tank 1.5*0.3=0.45 -> 钳 >= delay(0.633)；cyborg_ifv 0.1 跳过保持 0.1
	check(approx(war_s.melee_info.duration, 0.35) and approx(tank_s.melee_info.duration, 0.633) and approx(ifv_s.melee_info.duration, 0.1),
		"E104 melee_info.duration: warrior->0.35(delay), tank->0.633(delay), ifv 0.1 untouched, got "
		.. tostring(war_s.melee_info.duration) .. "/" .. tostring(tank_s.melee_info.duration) .. "/" .. tostring(ifv_s.melee_info.duration))

	-- weapon_info.firerate：hulk_assassinate 200(0.30s) -> 间隔 0.09s 钳 0.25s => 240；hulk 1800 -> 6000；单发窗口型炮兵/IFV/狙击不动
	check(approx(ha_s.weapon_info.firerate, 240.0, 0.1) and approx(hulk_s.weapon_info.firerate, 6000.0, 0.1),
		"E104 firerate: hulk_assassinate clamped at 240rpm(0.25s), hulk 1800/0.3=6000, got "
		.. tostring(ha_s.weapon_info.firerate) .. "/" .. tostring(hulk_s.weapon_info.firerate))
	check(can_s.weapon_info.firerate == 30 and ifv_s.weapon_info.firerate == 450 and hun_s.weapon_info.firerate == 450 and hune_s.weapon_info.firerate == 450,
		"E104 firerate: single-shot window enemies (cannon/ifv/hunters) untouched")

	set_mods({})
	check(approx(tank_s.enemy_info.rush_cooldown, 6.0) and approx(war_s.melee_info.duration, 0.9)
		and approx(ha_s.weapon_info.firerate, 200.0) and approx(hulk_s.weapon_info.firerate, 1800.0),
		"E104 restore: all cooldowns, melee duration & firerate restored")

	-- E106 敌军散布与狙击蓄力（含普通与精英两个独立狙击手、>=0.35s 钳制、0 散布不变、自动停放回）
	set_mods({ k16_spread = 0.25, k16_snipe = 0.4 })
	check(approx(hulk_s.weapon_info.spread, math.rad(4) * 0.25) and approx(ha_s.weapon_info.spread, math.rad(5) * 0.25),
		"E106 spread: hulk & hulk_assassinate spread x0.25")
	check(can_s.weapon_info.spread == 0, "E106 spread: 0 spread stays 0")
	check(approx(hun_s.enemy_info.shoot_charge, 0.4), "E106 snipe: illuminate_hunter 1.0*0.4=0.4")
	check(approx(hune_s.enemy_info.shoot_charge, 0.35),
		"E106 snipe: illuminate_hunter_elite 0.8*0.4=0.32 clamped to 0.35, got " .. tostring(hune_s.enemy_info.shoot_charge))

	-- 自动停（PLAY_BLOCKED / HellBoxAlive 关）-> C.p 返回默认 -> 层清空 -> 全部放回
	PLAY_BLOCKED = true
	step_world(0.55)
	check(approx(hulk_s.weapon_info.spread, math.rad(4)) and approx(hun_s.enemy_info.shoot_charge, 1.0) and approx(hune_s.enemy_info.shoot_charge, 0.8),
		"E106 auto-stop: PLAY_BLOCKED clears ctl layer and restores vanilla spread & shoot_charge")
	PLAY_BLOCKED = false
	step_world(0.55)
	check(approx(hun_s.enemy_info.shoot_charge, 0.4), "E106 recover: resumes when PLAY_BLOCKED=false")

	HellBoxAlive._on = false
	step_world(0.55)
	check(approx(hun_s.enemy_info.shoot_charge, 1.0), "E106 auto-stop: HellBoxAlive off restores vanilla")
	HellBoxAlive._on = true

	-- 跨局清理（B.reset_session -> C.reset_enemy 清空缓存）
	C._enemy_roll_cache[u_e] = { t = SIM_TIME, go_id = 401, seed = 1, rolls = { [1] = 0.5 } }
	C._enemy_ring_last[u_e] = SIM_TIME
	C._enemy_track[u_e] = { alive = true }
	B.reset_session(true)
	check(next(C._enemy_roll_cache) == nil and next(C._enemy_ring_last) == nil and next(C._enemy_track) == nil,
		"Reset: B.reset_session clears all per-unit enemy caches (pitfall #20)")

	set_mods({})
end

-- ============================================================================
-- 5. 批次 5 C 部分：C-0（scan_enemies 性能与闸门）+ K16 运行时 5 元素（E099 / E101 / E102 / E105 / E107）
-- ============================================================================
do
	-- 扩展测试桩：补齐 status / character 容器、Quaternion、Unit.world_rotation、StatusTemplateSettings、
	-- HealthComponent（含 calculate_damage / command_master / filter_slave_command / command_slave）与 StatusComponent（晚到补装验证）
	local MASTER_STATUS = {}
	local SLAVE_STATUS = {}
	local MASTER_CHAR = {}
	local SLAVE_CHAR = {}
	local QCM_LOG = {}
	local QCS_LOG = {}

	fake_em.component_name_to_contexts.status = { master = MASTER_STATUS, slave = SLAVE_STATUS }
	fake_em.component_name_to_contexts.character = { master = MASTER_CHAR, slave = SLAVE_CHAR }

	local orig_get_masters = fake_em.get_master_entities
	local orig_get_slaves = fake_em.get_slave_entities
	local SLAVE_ENEMY_SCAN_COUNT = 0
	fake_em.get_master_entities = function(self, comp)
		if comp == "status" then return MASTER_STATUS end
		if comp == "character" then return MASTER_CHAR end
		return orig_get_masters(self, comp)
	end
	fake_em.get_slave_entities = function(self, comp)
		if comp == "enemy" then SLAVE_ENEMY_SCAN_COUNT = SLAVE_ENEMY_SCAN_COUNT + 1 end
		if comp == "status" then return SLAVE_STATUS end
		if comp == "character" then return SLAVE_CHAR end
		return orig_get_slaves(self, comp)
	end

	local orig_ea_state = EntityAux.state
	local orig_ea_state_m = EntityAux.state_master
	EntityAux.state = function(u, comp)
		if comp == "status" and SLAVE_STATUS[u] then return SLAVE_STATUS[u].state end
		if comp == "character" and SLAVE_CHAR[u] then return SLAVE_CHAR[u].state end
		return orig_ea_state(u, comp)
	end
	EntityAux.state_master = function(u, comp)
		if comp == "status" and MASTER_STATUS[u] then return MASTER_STATUS[u].state end
		if comp == "character" and MASTER_CHAR[u] then return MASTER_CHAR[u].state end
		return orig_ea_state_m(u, comp)
	end
	EntityAux.queue_command_master = function(u, comp, cmd, arg)
		QCM_LOG[#QCM_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
		if comp == "status" and MASTER_STATUS[u] then
			local ms = MASTER_STATUS[u].state
			if cmd == "add_immunity_status" then
				ms.immunities_statuses[arg] = true
			elseif cmd == "add_immunity_element" then
				ms.immunities_elements[arg] = true
			end
		end
	end
	EntityAux.queue_command_slave = function(u, comp, cmd, arg)
		QCS_LOG[#QCS_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
	end

	Unit.world_rotation = function(u, node)
		if type(u) ~= "table" then return nil end
		return { fx = u.fx or 1, fy = u.fy or 0, fz = 0 }
	end
	Quaternion = {
		identity = function() return { fx = 0, fy = 1, fz = 0 } end,
		forward = function(rot)
			if type(rot) == "table" then
				return { x = rot.fx or 0, y = rot.fy or 1, z = rot.fz or 0 }
			end
			return { x = 0, y = 1, z = 0 }
		end,
	}

	StatusTemplateSettings = {
		small_burn = { status_name = "burn", element = "fire", power = 12, duration = 2 },
		poison_damage = { status_name = "damage", element = "poison", power = 4, duration = 4 },
		poison_medium_damage = { status_name = "damage", element = "poison", power = 15, duration = 3 },
		poison_slow = { status_name = "slow", element = "poison", amount = 0.6, duration = 4 },
		lightning_slow = { status_name = "slow", element = "lightning", amount = 0.75, duration = 0.25 },
		lightning_slow_static = { status_name = "slow", element = "lightning", amount = 0.9, duration = 1 },
		lightning_stun = { status_name = "slow", element = "lightning", amount = 1.0, duration = 0.3 },
		flashbang_stun = { status_name = "stun", element = "generic_stun", amount = 1.0, duration = 3 },
		flashbang_slow = { status_name = "slow", element = "generic_stun", amount = 0.75, duration = 3 },
		bullet_stun = { status_name = "slow", element = "generic_stun", amount = 0.9, duration = 0.3 },
		regular_knockdown = { status_name = "knockdown", element = "knockdown", duration = 0.1 },
		barbwire_slow = { status_name = "slow", element = "physical", amount = 0.75, duration = 3 },
	}

	-- 晚到定义的 HealthComponent / StatusComponent（验证踩坑 #1 补装与 HellBoxBus/Controls 堆叠顺序）
	local LAST_SLAVE_DMG = 0
	local LAST_PRED_DMG = 0
	local ORIG_STATUS_FSC_LOG = {}

	HealthComponent = {
		calculate_damage = function(unit, power, armorignore, armorpiercing, angle_incidence, angle_hit, delta_time, ignore_armor)
			if type(power) ~= "number" or power <= 0 then
				return 0, 0, false
			end
			local hs = EntityAux.state(unit, "health") or EntityAux.state_master(unit, "health")
			local armor = 0
			if type(hs) == "table" and not armorignore then
				local t = math.clamp(((tonumber(angle_incidence) or 0) * 2) / math.pi, 0, 1)
				armor = math.lerp(tonumber(hs.armor_min) or 0, tonumber(hs.armor_max) or 0, t)
				if ignore_armor then
					armor = 0
				elseif armorpiercing then
					armor = math.max(0, armor - 15)
				end
			end
			local dmg = math.max((power - armor) * (delta_time or 1), 0)
			local cons = type(hs) == "table" and (hs.constitution or 0) or 0
			local hp = type(hs) == "table" and (hs.hitpoints or 0) or 0
			return dmg, 0, (hp - dmg <= cons)
		end,
		command_master = function(self, unit, ctx, cmd, data)
			local hs = ctx.state
			if cmd == "do_damage" and type(data) == "table" then
				local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
				if dmg > 0 and not hs.invincible then
					fake_hcomp:set_protected(hs, "hitpoints_real", hs.hitpoints_real - dmg)
					hs.hitpoints = math.ceil(hs.hitpoints_real)
					if SLAVE_HEALTH[unit] then
						SLAVE_HEALTH[unit].state.hitpoints = hs.hitpoints
					end
					hs.dirty = true
				end
				return dmg
			elseif cmd == "set_hitpoints" then
				local nhp = (type(data) == "table") and data.new_hitpoints or data
				fake_hcomp:set_protected(hs, "hitpoints_real", nhp)
				hs.hitpoints = math.ceil(nhp)
				if SLAVE_HEALTH[unit] then
					SLAVE_HEALTH[unit].state.hitpoints = hs.hitpoints
				end
				hs.dirty = true
			end
		end,
		filter_slave_command = function(self, unit, ctx, cmd, data)
			if cmd == "do_damage" and type(data) == "table" then
				local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
				LAST_PRED_DMG = dmg
				return dmg
			end
		end,
		command_slave = function(self, unit, ctx, cmd, data)
			if cmd == "do_damage" and type(data) == "table" then
				local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
				LAST_SLAVE_DMG = dmg
				return dmg
			end
		end,
	}

	StatusComponent = {
		filter_slave_command = function(self, unit, ctx, cmd, data)
			local copy = nil
			if type(data) == "table" and type(data.hit_status_effects) == "table" then
				copy = {}
				for i = 1, #data.hit_status_effects do copy[i] = data.hit_status_effects[i] end
			end
			ORIG_STATUS_FSC_LOG[#ORIG_STATUS_FSC_LOG + 1] = {
				unit = unit,
				cmd = cmd,
				data = data,
				hit_status_effects = copy,
			}
			return true
		end,
	}

	local function clear_all_c()
		clear_entities()
		for k in pairs(MASTER_STATUS) do MASTER_STATUS[k] = nil end
		for k in pairs(SLAVE_STATUS) do SLAVE_STATUS[k] = nil end
		for k in pairs(MASTER_CHAR) do MASTER_CHAR[k] = nil end
		for k in pairs(SLAVE_CHAR) do SLAVE_CHAR[k] = nil end
		GAME_STATE.players = {}
		QCM_LOG = {}
		QCS_LOG = {}
		FX_LOG = {}
		ORIG_STATUS_FSC_LOG = {}
	end

	local function spawn_enemy_full(opts)
		local u, m_hs, s_hs, es = spawn_enemy(opts)
		u._comps.status = true
		local s_cfg = LoadoutSettings.get_upgraded_settings(opts.path or "characters/bug_warrior/bug_warrior")
		local arm_min = (s_cfg and s_cfg.health_info and s_cfg.health_info.armor_min) or 0
		local arm_max = (s_cfg and s_cfg.health_info and s_cfg.health_info.armor_max) or 0
		s_hs.armor_min = arm_min
		s_hs.armor_max = arm_max
		if m_hs then
			m_hs.armor_min = arm_min
			m_hs.armor_max = arm_max
			m_hs.hitpoints_decay = opts.decay or 0
		end
		local s_ss = { enabled_elements = 0, enabled_statuses = 0, health_state = s_hs }
		SLAVE_STATUS[u] = { state = s_ss }
		local m_ss = nil
		if u._owned then
			m_ss = {
				status_effects = {},
				immunities_statuses = opts.native_imm_statuses or {},
				immunities_elements = opts.native_imm_elements or {},
			}
			MASTER_STATUS[u] = { state = m_ss }
		end
		return u, m_hs, s_hs, es, m_ss, s_ss
	end

	local function spawn_player_full(opts)
		opts = opts or {}
		local u = {
			_alive = true,
			_path = "characters/helldiver_private_01/helldiver_private_01",
			_comps = { character = true, health = true, status = true },
			_owned = opts.owned ~= false,
			x = opts.x or 0,
			y = opts.y or 0,
			z = opts.z or 0,
			fx = opts.fx or 1,
			fy = opts.fy or 0,
		}
		local hp = opts.hp ~= nil and opts.hp or 100
		local s_hs = {
			max_hitpoints = 100,
			hitpoints = hp,
			constitution = -100,
			armor_min = 0,
			armor_max = 0,
			is_dead = opts.is_dead == true,
			is_downed = opts.is_downed == true,
		}
		SLAVE_HEALTH[u] = { state = s_hs }
		local m_hs = nil
		if u._owned then
			m_hs = {
				max_hitpoints = 100,
				hitpoints = hp,
				hitpoints_real = hp,
				constitution = -100,
				armor_min = 0,
				armor_max = 0,
				is_dead = opts.is_dead == true,
				is_downed = opts.is_downed == true,
				invincible = opts.invincible == true,
				dirty = false,
			}
			MASTER_HEALTH[u] = { state = m_hs }
		end
		local s_cs = {
			is_seated = opts.seated == true,
			current_seat_unit = opts.seated and {} or nil,
			has_extracted = opts.extracted == true,
			health_state = s_hs,
		}
		SLAVE_CHAR[u] = { state = s_cs }
		if u._owned then
			MASTER_CHAR[u] = { state = s_cs }
			MASTER_STATUS[u] = { state = { status_effects = {}, immunities_statuses = {}, immunities_elements = {} } }
		end
		SLAVE_STATUS[u] = { state = { enabled_elements = 0, enabled_statuses = 0, health_state = s_hs } }
		GAME_STATE.players[#GAME_STATE.players + 1] = {
			player_go = {
				exists = function() return u._alive end,
				owned = function() return u._owned end,
				get = function(_, k) if k == "avatar_unit" then return u end end,
			},
		}
		return u, m_hs, s_hs, s_cs
	end

	-- 5.0 晚到补装核验：HealthComponent.command_master & StatusComponent.filter_slave_command
	local log_before_c = #LOGS
	step_world(0.05)
	check(HealthComponent._hb_bus_hc_cm == true and HealthComponent._hb_bus_calc == true and HealthComponent._hb_ctl_enemy_hc_cm == true,
		"C-hook: late-loaded HealthComponent wrapped by Bus & ControlsEnemy")
	check(StatusComponent._hb_ctl_enemy_status_fsc == true,
		"C-hook: late-loaded StatusComponent.filter_slave_command wrapped")
	local saw_hc_log, saw_sc_log = false, false
	for i = log_before_c + 1, #LOGS do
		local m = tostring(LOGS[i].msg)
		if m:find("HealthComponent.command_master (k16_enemy_runtime)", 1, true) then saw_hc_log = true end
		if m:find("StatusComponent.filter_slave_command (k16_imm)", 1, true) then saw_sc_log = true end
	end
	check(saw_hc_log and saw_sc_log, "C-hook: both new hooks logged INFO once")

	-- ------------------------------------------------------------------------
	-- 5.1 追加要求 C-0：scan_enemies 仅首见算 info、死亡只刷新 owned、add_enemy_scan_gate 跳过与关->开 preexisting
	-- ------------------------------------------------------------------------
	clear_all_c()
	C.reset_enemy(false)
	set_mods({})
	local u_c0_a, _, s_c0_a = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 501, x = 1, y = 2 })
	local u_c0_b, _, s_c0_b = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 502, x = 3, y = 4 })

	-- 5.1a 无任何 gate 且 dead/spawn 回调为空 -> 完全跳过扫描（零开销）
	SLAVE_ENEMY_SCAN_COUNT = 0
	for _ = 1, 5 do step_world(0.05) end
	check(SLAVE_ENEMY_SCAN_COUNT == 0 and next(C._enemy_track) == nil and C._enemy_scan_state == "off",
		"C-0a: scan_enemies skips completely when no gate & no callbacks (scans=" .. tostring(SLAVE_ENEMY_SCAN_COUNT) .. ")")

	-- 5.1b 注册同名 gate(false) + 同名 dead/spawn 回调 -> 仍完全跳过扫描
	local gate_open = false
	local c0_spawns, c0_deads = {}, {}
	C.add_enemy_scan_gate("c0_test", function() return gate_open end)
	C.on_enemy_spawned("c0_test", function(st, u, info) c0_spawns[#c0_spawns + 1] = { u = u, info = info } end)
	C.on_enemy_dead("c0_test", function(st, u, pos, info) c0_deads[#c0_deads + 1] = { u = u, pos = pos, info = info } end)
	SLAVE_ENEMY_SCAN_COUNT = 0
	for _ = 1, 3 do step_world(0.05) end
	check(SLAVE_ENEMY_SCAN_COUNT == 0 and #c0_spawns == 0 and next(C._enemy_track) == nil,
		"C-0b: gate=false with matching-id callbacks still skips scan completely")

	-- 5.1c 统计 _build_enemy_info 调用次数；gate 从关变开第一帧：旧怪只建记录带 preexisting=true、不发 spawned
	local build_info_calls = 0
	local orig_build_info = C._build_enemy_info
	C._build_enemy_info = function(st, u)
		build_info_calls = build_info_calls + 1
		return orig_build_info(st, u)
	end

	gate_open = true
	step_world(0.05)
	check(C._enemy_scan_state == "on" and #c0_spawns == 0,
		"C-0c: first frame OFF->ON does NOT fire spawned for preexisting enemies")
	check(C._enemy_track[u_c0_a] ~= nil and C._enemy_track[u_c0_a].preexisting == true
		and C._enemy_track[u_c0_b] ~= nil and C._enemy_track[u_c0_b].preexisting == true,
		"C-0c: preexisting enemies marked rec.preexisting=true")
	check(build_info_calls == 2, "C-0c: _build_enemy_info called once per enemy on first sight (2), got " .. tostring(build_info_calls))

	-- 5.1d 后续 10 帧存活期间零次额外调用 _build_enemy_info
	for _ = 1, 10 do step_world(0.05) end
	check(build_info_calls == 2, "C-0d: 10 alive frames invoke _build_enemy_info 0 extra times (still 2), got " .. tostring(build_info_calls))

	-- 5.1e 开着之后新刷出来的怪 -> 无 preexisting，正常触发 spawned，_build_enemy_info +1
	local u_c0_new = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 503, x = 9, y = 9 })
	step_world(0.05)
	check(#c0_spawns == 1 and c0_spawns[1].u == u_c0_new and C._enemy_track[u_c0_new].preexisting == nil,
		"C-0e: newly spawned enemy after gate ON fires spawned and has preexisting=nil")
	check(build_info_calls == 3, "C-0e: _build_enemy_info incremented only for new unit (3), got " .. tostring(build_info_calls))

	-- 5.1f 旧怪迁移（owned true->false）后死亡：仅刷新 owned，不重调 _build_enemy_info，保留 heavy/name
	u_c0_a._owned = false
	s_c0_a.is_dead = true
	s_c0_a.hitpoints = 0
	step_world(0.05)
	check(#c0_deads == 1 and c0_deads[1].u == u_c0_a and c0_deads[1].info.owned == false
		and c0_deads[1].info.heavy == true and c0_deads[1].info.name == "bug_tank",
		"C-0f: preexisting enemy death refreshes owned(false) while keeping cached heavy=true & name=bug_tank")
	check(build_info_calls == 3, "C-0f: death event does NOT re-call _build_enemy_info (still 3), got " .. tostring(build_info_calls))

	-- 5.1g ON -> OFF 清表，再 OFF -> ON 时场上旧怪再次标 preexisting 且不补发 spawned
	gate_open = false
	step_world(0.05)
	check(C._enemy_scan_state == "off" and next(C._enemy_track) == nil, "C-0g: gate OFF clears _enemy_track")
	gate_open = true
	step_world(0.05)
	check(#c0_spawns == 1 and C._enemy_track[u_c0_new] and C._enemy_track[u_c0_new].preexisting == true,
		"C-0g: ON->OFF->ON marks surviving unit preexisting without refiring spawned")

	C._build_enemy_info = orig_build_info
	C.add_enemy_scan_gate("c0_test", nil)
	C.on_enemy_spawned("c0_test", nil)
	C.on_enemy_dead("c0_test", nil)

	-- ------------------------------------------------------------------------
	-- 5.2 E099 敌军虚拟能量盾（D-0 重构为「护盾血层」：走血量总线全端一致）
	-- ------------------------------------------------------------------------
	clear_all_c()
	C.reset_enemy(false)
	set_mods({ k16_vshield = 300, k16_vshield_scope = "heavy", k16_vshield_delay = 4 })

	local u_tank, tm_hs, ts_hs = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 601, x = 5, y = 5 })
	local u_war, wm_hs, ws_hs = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 602, x = 6, y = 6 })
	local u_rem, _, rs_hs = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 603, x = 7, y = 7 })
	local u_hd, hdm_hs = spawn_player_full({ owned = true })

	-- 上限 = 基准 + 盾值，主端与远端从端各机器完全一致；轻怪与潜兵不受影响
	B.scan_hp(GAME_STATE)
	check(tm_hs.max_hitpoints == 2400 and ts_hs.max_hitpoints == 2400 and approx(tm_hs.hitpoints_real, 2400, 0.5),
		"E099(D-0): owned heavy tank max_hp = 2100 + 300 = 2400 (master & slave), got " .. tostring(tm_hs.max_hitpoints))
	check(rs_hs.max_hitpoints == 2400,
		"E099(D-0): remote-owned heavy tank slave max_hp ALSO 2400 (consistent across all machines), got " .. tostring(rs_hs.max_hitpoints))
	check(wm_hs.max_hitpoints == 350 and ws_hs.max_hitpoints == 350, "E099(D-0): light enemy excluded under scope=heavy (350)")
	check(hdm_hs.max_hitpoints == 100, "E099(D-0): helldiver untouched (100)")

	-- 和 k16_hp_mult 叠加语义：盾值按固定点数加在血条最上面，不被 k16_hp_mult 放大或缩小
	set_mods({ k16_vshield = 300, k16_vshield_scope = "heavy", k16_vshield_delay = 4, k16_hp_mult = 3.0 })
	B.scan_hp(GAME_STATE)
	check(tm_hs.max_hitpoints == 6600 and ts_hs.max_hitpoints == 6600 and rs_hs.max_hitpoints == 6600,
		"E099(D-0) + k16_hp_mult=3.0: tank max_hp = 2100*3 + 300 = 6600 (shield NOT amplified x3), got "
		.. tostring(tm_hs.max_hitpoints) .. "/" .. tostring(rs_hs.max_hitpoints))
	set_mods({ k16_vshield = 300, k16_vshield_scope = "heavy", k16_vshield_delay = 4, k16_hp_mult = 0.5 })
	B.scan_hp(GAME_STATE)
	check(tm_hs.max_hitpoints == 1350 and rs_hs.max_hitpoints == 1350,
		"E099(D-0) + k16_hp_mult=0.5: tank max_hp = 2100*0.5 + 300 = 1350 (shield NOT shrunk), got " .. tostring(tm_hs.max_hitpoints))

	-- 切回 1.0x（2400 上限，护盾层 = (2100, 2400]）测蓝火花、脱战补盾、打穿不补、不救死怪
	set_mods({ k16_vshield = 300, k16_vshield_scope = "heavy", k16_vshield_delay = 4 })
	B.scan_hp(GAME_STATE)
	tm_hs.hitpoints_real = 2400; tm_hs.hitpoints = 2400; ts_hs.hitpoints = 2400

	-- 护盾层内挨打 100 (2400->2300) -> 播蓝火花 1 次；0.1s 内再打 50 (2300->2250) -> 限频不重播
	FX_LOG = {}
	HealthComponent:command_master(u_tank, MASTER_HEALTH[u_tank], "do_damage", { power = 100, armorignore = true })
	check(approx(tm_hs.hitpoints_real, 2300, 0.1) and #FX_LOG == 1 and FX_LOG[1].path == "effects/surface_effects/projectile_shield",
		"E099(D-0): hit inside shield layer (2400->2300) plays blue shield spark once")
	SIM_TIME = SIM_TIME + 0.1
	HealthComponent:command_master(u_tank, MASTER_HEALTH[u_tank], "do_damage", { power = 50, armorignore = true })
	check(approx(tm_hs.hitpoints_real, 2250, 0.1) and #FX_LOG == 1,
		"E099(D-0): second hit within 0.3s throttles FX (still 1)")

	-- 脱战补护盾层：delay=4s，3.5s 不补；满 4s 后 0.5s 补 75 (2250->2325)，1.0s 补满到 2400
	local t_hit_sh = C._k16_last_hit[u_tank].t
	rs_hs.hitpoints = 2250 -- 远端怪也掉在护盾层内，验证本机绝不修改远端怪血量
	SIM_TIME = t_hit_sh + 3.5
	step_world(0.25)
	check(approx(tm_hs.hitpoints_real, 2250, 0.1), "E099(D-0) regen: no regen before 4s delay")
	SIM_TIME = t_hit_sh + 4.0
	step_world(0.25); step_world(0.25) -- 0.5s * 150/s = +75 -> 2325
	check(approx(tm_hs.hitpoints_real, 2325, 1.0) and tm_hs.dirty == true,
		"E099(D-0) regen: 0.5s after delay refills +75 inside shield layer (2325), got " .. tostring(tm_hs.hitpoints_real))
	check(rs_hs.hitpoints == 2250, "E099(D-0) regen: remote-owned enemy HP is NOT refilled by non-owner")
	step_world(0.25); step_world(0.25) -- +75 -> capped at 2400
	check(approx(tm_hs.hitpoints_real, 2400, 0.5),
		"E099(D-0) regen: refills cleanly to cap 2400, got " .. tostring(tm_hs.hitpoints_real))

	-- 原版光能盾先挡伤（power=0）-> 没扣血、不播火花、不刷新 last_hit
	local u_ill, im_hs = spawn_enemy_full({ path = "characters/illuminate_illusionist/illuminate_illusionist", owned = true, go_id = 604 })
	B.scan_hp(GAME_STATE)
	FX_LOG = {}
	HealthComponent:command_master(u_ill, MASTER_HEALTH[u_ill], "do_damage", { power = 0, armorignore = true })
	check(#FX_LOG == 0 and C._k16_last_hit[u_ill] == nil,
		"E099(D-0): power=0 (blocked by native ShieldComponent) plays no FX and sets no last_hit")

	-- 打穿护盾层伤到本体（2400 -> 2050 <= 2100）：打穿那一发仍在护盾层里冒 1 次火花，之后再挨打不冒火花；脱战不再补护盾层！
	FX_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	HealthComponent:command_master(u_tank, MASTER_HEALTH[u_tank], "do_damage", { power = 350, armorignore = true })
	check(approx(tm_hs.hitpoints_real, 2050, 0.1) and #FX_LOG == 1,
		"E099(D-0): shield-breaking hit (2400->2050) plays spark once")
	SIM_TIME = SIM_TIME + 0.5
	HealthComponent:command_master(u_tank, MASTER_HEALTH[u_tank], "do_damage", { power = 50, armorignore = true })
	check(approx(tm_hs.hitpoints_real, 2000, 0.1) and #FX_LOG == 1,
		"E099(D-0): body hit below shield floor (2050->2000) plays NO shield spark")
	SIM_TIME = C._k16_last_hit[u_tank].t + 6.0
	for _ = 1, 8 do step_world(0.25) end
	check(approx(tm_hs.hitpoints_real, 2000, 0.1),
		"E099(D-0): once shield layer is broken (2000 <= 2100), shield regen stops permanently without E102, got " .. tostring(tm_hs.hitpoints_real))

	-- 与 E102 联动：本体被打穿后开 E102，本体回血超过 2100 后护盾层自动恢复补满
	set_mods({ k16_vshield = 300, k16_vshield_scope = "heavy", k16_vshield_delay = 4, k16_regen_pct = 10, k16_regen_delay = 3 })
	step_world(0.25) -- E102 0.25s 回 2400*10%*0.25=60 -> 2060
	step_world(0.25) -- +60 -> 2120 (> 2100 回到护盾层)
	local hp_back_in_shield = tm_hs.hitpoints_real
	set_mods({ k16_vshield = 300, k16_vshield_scope = "heavy", k16_vshield_delay = 4 }) -- 关 E102，仅剩 E099 护盾层接力
	for _ = 1, 8 do step_world(0.25) end -- 2.0s 线性补满
	check(hp_back_in_shield > 2100 and approx(tm_hs.hitpoints_real, 2400, 0.5),
		"E099(D-0) + E102 synergy: once E102 heals above shield floor (2100), shield layer resumes refilling to 2400, got " .. tostring(tm_hs.hitpoints_real))

	-- 死怪 / 倒地怪绝不拉血
	local u_dead_sh, dm_sh, ds_sh = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 605 })
	B.scan_hp(GAME_STATE)
	dm_sh.hitpoints_real = 0; dm_sh.hitpoints = 0; dm_sh.is_dead = true; ds_sh.is_dead = true
	SIM_TIME = SIM_TIME + 10.0
	step_world(0.25)
	check(dm_sh.hitpoints_real == 0, "E099(D-0): dead enemy never revived by shield layer regen")

	-- 范围切 all -> 小怪获得 350+300=650；关掉 / PLAY_BLOCKED -> 完整放回原上限并清 FX 缓存
	set_mods({ k16_vshield = 300, k16_vshield_scope = "all", k16_vshield_delay = 4 })
	step_world(0.25) -- sig 变更自动触发 bus.scan_hp
	check(wm_hs.max_hitpoints == 650 and ws_hs.max_hitpoints == 650,
		"E099(D-0): scope=all scales light enemy max_hp 350 -> 650, got " .. tostring(wm_hs.max_hitpoints))

	PLAY_BLOCKED = true
	step_world(0.25)
	check(tm_hs.max_hitpoints == 2100 and ts_hs.max_hitpoints == 2100 and rs_hs.max_hitpoints == 2100 and wm_hs.max_hitpoints == 350
		and next(C._k16_vshield_fx) == nil,
		"E099(D-0): PLAY_BLOCKED restores all enemies to base max_hp (2100/350) and clears FX cache, got "
		.. tostring(tm_hs.max_hitpoints) .. "/" .. tostring(wm_hs.max_hitpoints))
	PLAY_BLOCKED = false
	set_mods({})
	step_world(0.25)
	B.scan_hp(GAME_STATE)

	-- ------------------------------------------------------------------------
	-- 5.3 E101 敌军控制免疫（主端命令 + 仅删自加保留原版 + 从端预测拦截不改共享表）
	-- ------------------------------------------------------------------------
	clear_all_c()
	C.reset_enemy(false)
	local u_imm_heavy, _, _, _, ms_h = spawn_enemy_full({
		path = "characters/bug_tank/bug_tank",
		owned = true,
		go_id = 611,
		native_imm_statuses = { confuse = true, stun = true }, -- 原版自带 confuse + 预先已有的 stun
		native_imm_elements = { environment = true },
	})
	local u_imm_light, _, _, _, ms_l = spawn_enemy_full({
		path = "characters/bug_warrior/bug_warrior",
		owned = true,
		go_id = 612,
	})
	local u_imm_rem = spawn_enemy_full({
		path = "characters/bug_tank/bug_tank",
		owned = false,
		go_id = 613,
	})
	local u_imm_hd = spawn_player_full({ owned = true })

	QCM_LOG = {}
	set_mods({
		k16_imm_stun = true,
		k16_imm_slow = true,
		k16_imm_knock = true,
		k16_imm_poison = true,
		k16_imm_shock = true,
		k16_imm_scope = "all",
	})
	step_world(0.25)

	-- 轻怪 5 项全加：status={stun, slow, knockdown}, element={generic_stun, knockdown, poison, lightning}
	check(ms_l.immunities_statuses.stun == true and ms_l.immunities_statuses.slow == true and ms_l.immunities_statuses.knockdown == true,
		"E101: owned enemy granted stun/slow/knockdown status immunities via queue_command_master")
	check(ms_l.immunities_elements.generic_stun == true and ms_l.immunities_elements.knockdown == true
		and ms_l.immunities_elements.poison == true and ms_l.immunities_elements.lightning == true,
		"E101: owned enemy granted generic_stun/knockdown/poison/lightning element immunities")
	local sent_to_rem, sent_to_hd = false, false
	for _, ev in ipairs(QCM_LOG) do
		if ev.u == u_imm_rem then sent_to_rem = true end
		if ev.u == u_imm_hd then sent_to_hd = true end
	end
	check(not sent_to_rem and not sent_to_hd, "E101: never sends master immunity commands to remote enemy or helldiver")

	-- 从端预测拦截（StatusComponent.filter_slave_command）
	ORIG_STATUS_FSC_LOG = {}
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "flashbang_stun")
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "bullet_stun")
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "poison_slow")
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "lightning_slow_static")
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "regular_knockdown")
	check(#ORIG_STATUS_FSC_LOG == 0, "E101 slave prediction: all 5 checked CC templates blocked on remote enemy")

	-- 未勾选燃烧 -> small_burn 放行
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "small_burn")
	check(#ORIG_STATUS_FSC_LOG == 1 and ORIG_STATUS_FSC_LOG[1].data == "small_burn",
		"E101 slave prediction: unchecked burn passes through untouched")

	-- 混合 hit_status_effects：{ "poison_slow", "small_burn" } 只滤掉毒、放行火、绝不原地改共享数组
	ORIG_STATUS_FSC_LOG = {}
	local shared_hse = { "poison_slow", "small_burn" }
	local dmg_payload = { power = 50, hit_status_effects = shared_hse }
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "do_damage", dmg_payload)
	check(#ORIG_STATUS_FSC_LOG == 1 and #ORIG_STATUS_FSC_LOG[1].hit_status_effects == 1
		and ORIG_STATUS_FSC_LOG[1].hit_status_effects[1] == "small_burn",
		"E101 slave prediction: mixed do_damage filters out poison_slow and passes small_burn")
	check(dmg_payload.hit_status_effects == shared_hse and #shared_hse == 2 and shared_hse[1] == "poison_slow",
		"E101 slave prediction: shared hit_status_effects table restored and NEVER mutated in place")

	-- 潜兵从端预测绝不被 E101 拦截
	ORIG_STATUS_FSC_LOG = {}
	StatusComponent:filter_slave_command(u_imm_hd, SLAVE_STATUS[u_imm_hd], "add_status", "poison_slow")
	check(#ORIG_STATUS_FSC_LOG == 1, "E101 slave prediction: helldiver status prediction never blocked")

	-- 范围切 heavy -> 轻怪移除自加免疫，重怪保留
	set_mods({
		k16_imm_stun = true,
		k16_imm_slow = true,
		k16_imm_knock = true,
		k16_imm_poison = true,
		k16_imm_shock = true,
		k16_imm_scope = "heavy",
	})
	step_world(0.25)
	check(ms_l.immunities_statuses.stun == nil and ms_l.immunities_elements.poison == nil,
		"E101 scope=heavy: removes added immunities from light enemy")
	check(ms_h.immunities_statuses.slow == true and ms_h.immunities_elements.poison == true,
		"E101 scope=heavy: keeps added immunities on heavy enemy")

	-- 仅取消勾选毒液 -> 仅删 poison，保留 slow/lightning
	set_mods({
		k16_imm_stun = true,
		k16_imm_slow = true,
		k16_imm_knock = true,
		k16_imm_poison = false,
		k16_imm_shock = true,
		k16_imm_scope = "heavy",
	})
	step_world(0.25)
	check(ms_h.immunities_elements.poison == nil and ms_h.immunities_elements.lightning == true and ms_h.immunities_statuses.slow == true,
		"E101 partial uncheck: removes only poison, keeps slow & lightning")

	-- 全关 -> 仅删自己加的，原版自带 confuse / 预先已有的 stun / environment 完好保留！
	set_mods({})
	step_world(0.25)
	check(ms_h.immunities_statuses.confuse == true and ms_h.immunities_statuses.stun == true and ms_h.immunities_elements.environment == true,
		"E101 restore: native & pre-existing immunities (confuse/stun/environment) 100% preserved")
	check(ms_h.immunities_statuses.slow == nil and ms_h.immunities_statuses.knockdown == nil
		and ms_h.immunities_elements.generic_stun == nil and ms_h.immunities_elements.lightning == nil
		and ms_h.immunities_elements.knockdown == nil,
		"E101 restore: all mod-added immunities cleanly removed")

	-- PLAY_BLOCKED 自动停 -> 主端移除自加免疫、从端停止拦截
	set_mods({ k16_imm_poison = true, k16_imm_scope = "all" })
	step_world(0.25)
	check(ms_h.immunities_elements.poison == true, "E101 PLAY_BLOCKED pre: poison immunity active")
	PLAY_BLOCKED = true
	step_world(0.25)
	ORIG_STATUS_FSC_LOG = {}
	StatusComponent:filter_slave_command(u_imm_rem, SLAVE_STATUS[u_imm_rem], "add_status", "poison_slow")
	check(ms_h.immunities_elements.poison == nil and #ORIG_STATUS_FSC_LOG == 1,
		"E101 PLAY_BLOCKED: removes master added immunity and stops blocking slave prediction")
	PLAY_BLOCKED = false
	set_mods({})

	-- ------------------------------------------------------------------------
	-- 5.4 E102 敌军脱战回血（主端 set_protected、钳上限、不碰 hitpoints_decay、不救倒地/死怪）
	-- ------------------------------------------------------------------------
	clear_all_c()
	C.reset_enemy(false)
	set_mods({ k16_regen_pct = 10, k16_regen_delay = 5 })

	local u_reg, rm_hs = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 621, hp = 350, decay = -20 })
	local u_down_e, dm_hs = spawn_enemy_full({ path = "characters/cyborg_ifv/cyborg_ifv", owned = true, go_id = 622, hp = -30 })
	local u_dead_e, deadm_hs = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 623, hp = 0, is_dead = true })
	local u_cap_e, capm_hs = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 624, hp = 31900 })
	capm_hs.max_hitpoints = 40000 -- 故意超 32000 验证硬上限保护

	-- 打伤 u_reg 350 -> 200（记 last_hit）
	HealthComponent:command_master(u_reg, MASTER_HEALTH[u_reg], "do_damage", { power = 150, armorignore = true })
	check(approx(rm_hs.hitpoints_real, 200, 0.1), "E102 pre: enemy damaged 350->200")
	local hit_t0 = C._k16_last_hit[u_reg].t

	-- 脱战 4.5s（<5s）不回血
	SIM_TIME = hit_t0 + 4.25
	step_world(0.25)
	check(approx(rm_hs.hitpoints_real, 200, 0.1), "E102: no regen before 5s out-of-combat delay")

	-- 超过 5s 后连走 4 步 0.25s (=1.0s) -> 回 350 * 10% * 1.0 = 35 -> 235
	PROTECTED_LOG = {}
	rm_hs.dirty = false
	SIM_TIME = hit_t0 + 5.0
	for _ = 1, 4 do step_world(0.25) end
	check(approx(rm_hs.hitpoints_real, 235, 0.5) and rm_hs.hitpoints == math.ceil(rm_hs.hitpoints_real) and rm_hs.dirty == true,
		"E102: after delay, regens 10%/s (200->235) with dirty=true, got " .. tostring(rm_hs.hitpoints_real))
	local used_prot = false
	for _, ev in ipairs(PROTECTED_LOG) do
		if ev.state == rm_hs and ev.key == "hitpoints_real" then used_prot = true end
	end
	check(used_prot, "E102: writes hitpoints_real via set_protected")
	check(rm_hs.hitpoints_decay == -20, "E102: NEVER touches hitpoints_decay (stays -20)")

	-- 持续回血严格钳到 max_hitpoints(350) 与普通怪硬上限 32000，不救倒地/死怪
	for _ = 1, 20 do step_world(0.25) end
	check(approx(rm_hs.hitpoints_real, 350, 0.01), "E102: clamped at max_hitpoints 350, got " .. tostring(rm_hs.hitpoints_real))
	check(approx(capm_hs.hitpoints_real, 32000, 0.01), "E102: clamped at network cap 32000, got " .. tostring(capm_hs.hitpoints_real))
	check(dm_hs.hitpoints_real == -30 and deadm_hs.hitpoints_real == 0, "E102: never revives downed (-30) or dead (0) enemy")

	-- 再次挨打重置脱战计时
	HealthComponent:command_master(u_reg, MASTER_HEALTH[u_reg], "do_damage", { power = 100, armorignore = true })
	check(approx(rm_hs.hitpoints_real, 250, 0.1), "E102: damaged again 350->250")
	SIM_TIME = C._k16_last_hit[u_reg].t + 2.0
	step_world(0.25)
	check(approx(rm_hs.hitpoints_real, 250, 0.1), "E102: new hit resets out-of-combat timer (stays 250)")

	-- PLAY_BLOCKED / 关掉停止回血
	PLAY_BLOCKED = true
	SIM_TIME = C._k16_last_hit[u_reg].t + 10.0
	for _ = 1, 4 do step_world(0.25) end
	check(approx(rm_hs.hitpoints_real, 250, 0.1), "E102: PLAY_BLOCKED stops regen")
	PLAY_BLOCKED = false
	set_mods({})

	-- ------------------------------------------------------------------------
	-- 5.5 E105 敌军攻击附魔（仅本机潜兵、power>0、排 DOT 防死循环、5 档模板、概率与 0.5s 冷却、严禁从端 add_status）
	-- ------------------------------------------------------------------------
	clear_all_c()
	C.reset_enemy(false)
	local u_atk_bug = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 631 })
	local u_p1, p1m_hs = spawn_player_full({ owned = true, hp = 100 })
	local u_p2, p2m_hs = spawn_player_full({ owned = true, hp = 100 })
	local u_p_rem = spawn_player_full({ owned = false, hp = 100 })
	local u_p_seat, psm_hs = spawn_player_full({ owned = true, hp = 100, seated = true })

	-- 逐个测试 4 个固定模板（burn / poison / poison_slow / shock_slow）
	-- 注：poison 组合原版标准毒伤+毒减速（poison_medium_damage + poison_slow）
	local expected_tpls = {
		{ mode = "burn", tpls = { "small_burn" } },
		{ mode = "poison", tpls = { "poison_medium_damage", "poison_slow" } },
		{ mode = "poison_slow", tpls = { "poison_slow" } },
		{ mode = "shock_slow", tpls = { "lightning_slow_static" } },
	}
	for _, tc in ipairs(expected_tpls) do
		QCM_LOG = {}
		QCS_LOG = {}
		SIM_TIME = SIM_TIME + 1.0
		p1m_hs.hitpoints_real = 100
		set_mods({ k16_enchant = tc.mode, k16_enchant_pct = 100 })
		HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", {
			power = 20,
			attacker_unit = u_atk_bug,
			owner_unit = u_atk_bug,
		})
		local ok_tpl = (#QCM_LOG == #tc.tpls)
		if ok_tpl then
			for idx, want in ipairs(tc.tpls) do
				local entry = QCM_LOG[idx]
				if not (entry and entry.u == u_p1 and entry.comp == "status"
					and entry.cmd == "add_status" and entry.arg.status_effect == want) then
					ok_tpl = false
					break
				end
			end
		end
		check(ok_tpl, "E105 mode=" .. tc.mode .. ": queues master status add_status " .. table.concat(tc.tpls, "+"))
		check(#QCS_LOG == 0, "E105 mode=" .. tc.mode .. ": NEVER calls slave add_status")
	end

	-- mix 毒火随机（可控 RNG 验证两分支：火=small_burn，毒=poison_medium_damage+poison_slow）
	set_mods({ k16_enchant = "mix", k16_enchant_pct = 100 })
	QCM_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	C._k16_rand_override = function() return 0.2 end
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 15, owner_unit = u_atk_bug })
	SIM_TIME = SIM_TIME + 1.0
	C._k16_rand_override = function() return 0.8 end
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 15, owner_unit = u_atk_bug })
	C._k16_rand_override = nil
	check(#QCM_LOG == 3
		and QCM_LOG[1].arg.status_effect == "small_burn"
		and QCM_LOG[2].arg.status_effect == "poison_medium_damage"
		and QCM_LOG[3].arg.status_effect == "poison_slow",
		"E105 mix: picks small_burn (<0.5) and poison_medium_damage+poison_slow (>=0.5)")

	-- 0.5s 同潜兵冷却（防机枪连射刷状态），另一名潜兵独立冷却
	set_mods({ k16_enchant = "burn", k16_enchant_pct = 100 })
	QCM_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	p1m_hs.hitpoints_real = 100
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	SIM_TIME = SIM_TIME + 0.2 -- <0.5s
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	HealthComponent:command_master(u_p2, MASTER_HEALTH[u_p2], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	check(#QCM_LOG == 2 and QCM_LOG[1].u == u_p1 and QCM_LOG[2].u == u_p2,
		"E105 cooldown: throttles p1 within 0.5s while p2 triggers independently")
	SIM_TIME = SIM_TIME + 0.4 -- total 0.6s >= 0.5s
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	check(#QCM_LOG == 3 and QCM_LOG[3].u == u_p1, "E105 cooldown: p1 triggers again after 0.5s")

	-- 概率控制：50% 掷骰未中不触发、也不消耗冷却；掷中触发（poison 同时挂毒伤+毒减速）；5% 低概率档也能正常生效
	set_mods({ k16_enchant = "poison", k16_enchant_pct = 50 })
	QCM_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	C._k16_rand_override = function() return 0.6 end -- 60 >= 50 -> miss
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	check(#QCM_LOG == 0, "E105 chance: roll miss does not apply status")
	C._k16_rand_override = function() return 0.3 end -- 30 < 50 -> hit immediately (no cooldown burned by miss)
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	C._k16_rand_override = nil
	check(#QCM_LOG == 2
		and QCM_LOG[1].arg.status_effect == "poison_medium_damage"
		and QCM_LOG[2].arg.status_effect == "poison_slow",
		"E105 chance: roll hit applies poison_medium_damage+poison_slow and miss did not waste cooldown")

	set_mods({ k16_enchant = "poison", k16_enchant_pct = 5 })
	QCM_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	C._k16_rand_override = function() return 0.08 end -- 8 >= 5 -> miss（确认不会被夹回 20%）
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	check(#QCM_LOG == 0, "E105 low chance 5%: roll 0.08 misses (not clamped up to 20%)")
	C._k16_rand_override = function() return 0.02 end -- 2 < 5 -> hit
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 10, attacker_unit = u_atk_bug })
	C._k16_rand_override = nil
	check(#QCM_LOG == 2, "E105 low chance 5%: roll 0.02 hits and queues both poison statuses")

	-- 敌方手雷/投射物兜底：无 enemy 组件但 settings_path 为敌方投射物、且原发射者已销毁时仍触发附魔且不传死句柄
	local u_enemy_grenade = { _alive = true, _data = { settings_path = "characters/cyborg_soldier/cyborg_soldier_grenade" } }
	local u_dead_owner = { _alive = false, _comps = { enemy = true } }
	set_mods({ k16_enchant = "poison", k16_enchant_pct = 100 })
	QCM_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", {
		power = 15,
		attacker_unit = u_enemy_grenade,
		owner_unit = u_dead_owner,
	})
	check(#QCM_LOG == 2
		and QCM_LOG[1].arg.status_effect == "poison_medium_damage"
		and QCM_LOG[2].arg.status_effect == "poison_slow"
		and QCM_LOG[1].arg.attacker_unit == u_enemy_grenade
		and QCM_LOG[1].arg.owner_unit == nil,
		"E105 enemy projectile fallback: triggers poison even when owner died and omits dead owner_unit")

	-- 安全守卫：power=0（护盾/位移挡下）、DOT 跳伤（armorignore+ignore_authoritative）、友伤、远端潜兵、坐车、PLAY_BLOCKED 均不挂
	set_mods({ k16_enchant = "burn", k16_enchant_pct = 100 })
	QCM_LOG = {}
	SIM_TIME = SIM_TIME + 1.0
	p1m_hs.hitpoints_real = 100
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 0, attacker_unit = u_atk_bug })
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 12, armorignore = true, ignore_authoritative = true, attacker_unit = u_atk_bug, owner_unit = u_atk_bug, delta_time = 0.25 })
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 20, attacker_unit = u_p2, owner_unit = u_p2 })
	HealthComponent:command_master(u_p_seat, MASTER_HEALTH[u_p_seat], "do_damage", { power = 20, attacker_unit = u_atk_bug })
	-- 远端潜兵直接调 _handle_k16_enchant 也不应挂
	C._handle_k16_enchant(GAME_STATE, u_p_rem, { power = 20, attacker_unit = u_atk_bug }, 20, SLAVE_HEALTH[u_p_rem].state)
	PLAY_BLOCKED = true
	HealthComponent:command_master(u_p1, MASTER_HEALTH[u_p1], "do_damage", { power = 20, attacker_unit = u_atk_bug })
	PLAY_BLOCKED = false
	check(#QCM_LOG == 0,
		"E105 guards: power=0 / DOT tick / friendly fire / seated / remote player / PLAY_BLOCKED all blocked (0), got " .. tostring(#QCM_LOG))
	set_mods({})

	-- ------------------------------------------------------------------------
	-- 5.6 E107 鬼城手电筒照怪减速（14m / 半角 25° / 夜图与鬼城判定 / 全图 / 客机潜兵 / 倒地坐车排除 / E101 减速免疫优先）
	-- ------------------------------------------------------------------------
	clear_all_c()
	C.reset_enemy(false)
	GAME_STATE.generated_level.time_of_day = "day"

	-- 本地潜兵在 (0,0) 朝 +X (1,0)；远端客机潜兵在 (50,0) 朝 +Y (0,1)
	local u_lp = spawn_player_full({ owned = true, x = 0, y = 0, fx = 1, fy = 0 })
	local u_rp = spawn_player_full({ owned = false, x = 50, y = 0, fx = 0, fy = 1 })
	local u_down_p = spawn_player_full({ owned = true, x = 0, y = 100, fx = 1, fy = 0, is_downed = true })
	local u_seat_p = spawn_player_full({ owned = true, x = 0, y = 200, fx = 1, fy = 0, seated = true })

	local u_lit_center, _, _, es_lc = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 641, x = 10, y = 0, wanted_speed = 5.0 })
	local u_lit_edge, _, _, es_le = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 642, x = 10, y = 4, wanted_speed = 5.0 }) -- 21.8° < 25°, dist 10.77m
	local u_out_ang, _, _, es_oa = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 643, x = 10, y = 6, wanted_speed = 5.0 }) -- 31.0° > 25°
	local u_out_dist, _, _, es_od = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 644, x = 15, y = 0, wanted_speed = 5.0 }) -- 15m > 14m
	local u_behind, _, _, es_bh = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 645, x = -5, y = 0, wanted_speed = 5.0 }) -- 180°
	local u_by_rem, _, _, es_br = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 646, x = 50, y = 10, wanted_speed = 5.0 }) -- 被远端客机潜兵照到
	local u_by_down, _, _, es_bd = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 647, x = 5, y = 100, wanted_speed = 5.0 }) -- 倒地潜兵前方不应减速
	local u_by_seat, _, _, es_bs = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 648, x = 5, y = 200, wanted_speed = 5.0 }) -- 坐车潜兵前方不应减速
	local u_lit_tank, _, _, es_lt = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 649, x = 8, y = 0, wanted_speed = 5.0 }) -- 重甲在扇形内

	-- 白天 + night 范围 -> 不生效
	set_mods({ k16_light_slow = 60, k16_light_scope = "night" })
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 1.0), "E107: day map with scope=night does NOT slow")

	-- 夜图 + night 范围 -> 扇形内减速 60%（0.4x）
	GAME_STATE.generated_level.time_of_day = "night"
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 0.4), "E107: night map center (10m, 0°) slowed to 0.4x")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_edge), 0.4), "E107: edge (10.8m, 21.8° < 25°) slowed to 0.4x")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_out_ang), 1.0), "E107: outside angle (31° > 25°) NOT slowed")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_out_dist), 1.0), "E107: outside range (15m > 14m) NOT slowed")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_behind), 1.0), "E107: behind player NOT slowed")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_by_rem), 0.4), "E107: remote client helldiver cone ALSO slows our owned enemy")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_by_down), 1.0) and approx(C.eval_enemy_speed(GAME_STATE, u_by_seat), 1.0),
		"E107: downed & seated helldivers do NOT slow enemies")

	-- 走完整 EnemyComponent.update_masters 移速拦截验证与 E103 叠乘（1.5 * 0.4 = 0.6 -> 5.0*0.6=3.0）
	set_mods({ k16_light_slow = 60, k16_light_scope = "night", k16_speed = 1.5 })
	step_world(0.25)
	local got_spd = {}
	local saved_calc_c = EnemyHelper.calculate_movement
	EnemyHelper.calculate_movement = function(h, d, spd, ...)
		got_spd[h] = spd
		return d, spd, 0
	end
	EnemyComponent.update_masters(EnemyComponent, {
		[u_lit_center] = { state = es_lc },
		[u_out_dist] = { state = es_od },
	}, 0.05)
	EnemyHelper.calculate_movement = saved_calc_c
	check(approx(got_spd[es_lc.enemy_helper], 3.0) and approx(got_spd[es_od.enemy_helper], 7.5),
		"E107 + E103 stack via update_masters: lit=5*1.5*0.4=3.0, unlit=5*1.5=7.5, got "
		.. tostring(got_spd[es_lc.enemy_helper]) .. "/" .. tostring(got_spd[es_od.enemy_helper]))

	-- ghost_town 与全图（all）白天均生效
	GAME_STATE.generated_level.time_of_day = "ghost_town"
	set_mods({ k16_light_slow = 60, k16_light_scope = "night" })
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 0.4), "E107: ghost_town with scope=night slows to 0.4x")

	GAME_STATE.generated_level.time_of_day = "day"
	set_mods({ k16_light_slow = 60, k16_light_scope = "all" })
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 0.4), "E107: day map with scope=all slows to 0.4x")

	-- E101 减速与静滞免疫优先：scope=heavy 时重甲不减速、小怪仍减速；scope=all 时全敌不减速
	set_mods({ k16_light_slow = 60, k16_light_scope = "all", k16_imm_slow = true, k16_imm_scope = "heavy" })
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_tank), 1.0) and approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 0.4),
		"E107 + E101(slow, heavy): heavy immune to flashlight slow (1.0), light still slowed (0.4)")
	set_mods({ k16_light_slow = 60, k16_light_scope = "all", k16_imm_slow = true, k16_imm_scope = "all" })
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_tank), 1.0) and approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 1.0),
		"E107 + E101(slow, all): all enemies immune to flashlight slow (1.0)")

	-- 怪移出光锥 -> 0.2s 重算恢复原速
	set_mods({ k16_light_slow = 60, k16_light_scope = "all" })
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 0.4), "E107 move-out pre: lit 0.4x")
	u_lit_center.x, u_lit_center.y = -10, 0
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 1.0), "E107 move-out: recovers 1.0x after 0.2s recompute")

	-- PLAY_BLOCKED / 关掉立即恢复
	u_lit_center.x, u_lit_center.y = 10, 0
	step_world(0.25)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 0.4), "E107 auto-stop pre: lit 0.4x")
	PLAY_BLOCKED = true
	step_world(0.05)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_lit_center), 1.0) and next(C._k16_light_lit) == nil,
		"E107 auto-stop: PLAY_BLOCKED clears lit set immediately")
	PLAY_BLOCKED = false

	-- 5.7 跨局清理（踩坑 #20）：全部 C/D-0 状态表均清空 + command_master 抛错透传
	local orig_calc_err = HealthComponent.calculate_damage
	HealthComponent.calculate_damage = function() error("simulated_hc_cm_boom") end
	local u_err_e = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 699 })
	local ok_hc_err, hc_err_msg = pcall(HealthComponent.command_master, HealthComponent, u_err_e, MASTER_HEALTH[u_err_e], "do_damage", { power = 50 })
	HealthComponent.calculate_damage = orig_calc_err
	check(not ok_hc_err and tostring(hc_err_msg):find("simulated_hc_cm_boom", 1, true) ~= nil,
		"C-Error: command_master error propagates cleanly")

	C._k16_vshield_fx[u_lit_tank] = { t = SIM_TIME, go_id = 1 }
	C._k16_last_hit[u_lit_tank] = { t = SIM_TIME }
	C._k16_imm_added[u_lit_tank] = { statuses = { slow = true }, elements = {} }
	C._k16_enchant_cd[u_lp] = SIM_TIME
	C._k16_light_lit[u_lit_tank] = true
	B.reset_session(true)
	check(next(C._k16_vshield_fx) == nil and next(C._k16_last_hit) == nil and next(C._k16_imm_added) == nil
		and next(C._k16_enchant_cd) == nil and next(C._k16_light_lit) == nil and C._enemy_scan_state == nil,
		"C-Reset: B.reset_session clears all C/D-0 runtime tables (pitfall #20)")

	set_mods({})

	-- ========================================================================
	-- 6. 批次 5 D 部分：5.1 尸爆/分裂/掉落老毛病 + K17 全部 9 个元素（E108～E116）
	-- ========================================================================
	;(function()
	-- 补全爆炸 / 刷怪 / 掉落 / 缩放 / 护盾测试桩
	local EXP_LOG, SPAWN_LOG, DROP_LOG, SCALE_LOG = {}, {}, {}, {}
	Vector3Aux = {
		box = function(dst, src)
			dst.x, dst.y, dst.z = src.x or 0, src.y or 0, src.z or 0
			return dst
		end,
	}
	local orig_Q = Quaternion
	Quaternion = setmetatable({
		identity = function() return { _id = true } end,
		forward = orig_Q and orig_Q.forward or function() return { x = 1, y = 0, z = 0 } end,
	}, { __call = function(_, axis, ang) return { axis = axis, ang = ang } end })
	Unit.set_local_scale = function(u, node, v)
		u._scale = v and v.x or 1.0
		SCALE_LOG[#SCALE_LOG + 1] = { u = u, s = u._scale }
	end
	Unit.local_scale = function(u, node)
		local s = u._scale or 1.0
		return { x = s, y = s, z = s }
	end
	GAME_STATE.explosion_manager = {
		do_explosion = function(self, ign, pos, info, a, b)
			EXP_LOG[#EXP_LOG + 1] = { pos = pos, dmg = info.center_power, rad = info.blast_radius, status = info.hit_status_effects }
		end,
	}
	GAME_STATE.spawn_manager = {
		queue_spawn = function(self, upath, pos, rot, cb)
			local rec = { path = upath, pos = pos, cb = cb }
			SPAWN_LOG[#SPAWN_LOG + 1] = rec
			if type(cb) == "table" and type(cb.on_entity_spawned) == "function" then
				local fake_child = { _path = upath, _alive = true }
				rec.spawned_unit = fake_child
				cb:on_entity_spawned(fake_child)
			end
		end,
	}
	LoadoutSettings.get_item_id_by_name = function(cat, name)
		return (type(name) == "string" and name ~= "") and 42 or 0
	end
	HellBoxPlay = {
		spawn_custom_drop = function(st, sname, pos)
			DROP_LOG[#DROP_LOG + 1] = { strat = sname, pos = pos }
			return true
		end,
	}
	GameSettings = { MAX_NUM_ALLOWED_ENEMIES = 16 }
	-- 构造 ShieldComponent 以测 E113 护盾反伤与 E110/E111 护盾伤害总线
	local SLAVE_SHIELD = {}
	ShieldComponent = {
		calculate_damage = function(unit, power)
			return (type(power) == "number" and power > 0) and power or 0, false
		end,
		command_master = function(self, unit, ctx, cmd, data)
			if cmd == "do_damage" and type(data) == "table" then
				return ShieldComponent.calculate_damage(unit, data.power)
			end
		end,
		filter_slave_command = function(self, unit, ctx, cmd, data)
			if cmd == "do_damage" and type(data) == "table" then
				return ShieldComponent.calculate_damage(unit, data.power)
			end
		end,
	}
	local orig_ea_state_d = EntityAux.state
	EntityAux.state = function(u, comp)
		if comp == "shield" and SLAVE_SHIELD[u] then return SLAVE_SHIELD[u].state end
		return orig_ea_state_d(u, comp)
	end

	local function clear_all_d()
		clear_all_c()
		EXP_LOG, SPAWN_LOG, DROP_LOG, SCALE_LOG = {}, {}, {}, {}
		for k in pairs(SLAVE_SHIELD) do SLAVE_SHIELD[k] = nil end
		GAME_STATE.is_server = true
		GAME_STATE.player_deaths = 0
		CM.bindings = {}
		CM.counted_kills = {}
		CM.split_children = {}
		CM.scaled_units = {}
		CM.last_loot_at = 0
		CM.frame_explosions = 0
		CM.exp_depth = 0
		B.reset_session(false)
	end

	-- 6.0 晚到补装核验 + K17 全默认零扫描核验
	local log_before_d = #LOGS
	set_mods({})
	clear_all_d()
	step_world(0.05)
	check(HealthComponent._hb_ctl_elite_hc_cs == true and HealthComponent._hb_ctl_elite_hc_calc == true
		and ShieldComponent._hb_ctl_elite_sc_calc == true,
		"D-hook: HealthComponent.command_slave/calculate_damage & ShieldComponent.calculate_damage wrapped")
	local saw_cs_log, saw_th_hc_log, saw_th_sc_log = false, false, false
	for i = 1, #LOGS do
		local m = tostring(LOGS[i].msg)
		if m:find("HealthComponent.command_slave (k17_thorns_guard)", 1, true) then saw_cs_log = true end
		if m:find("HealthComponent.calculate_damage (k17_thorns)", 1, true) then saw_th_hc_log = true end
		if m:find("ShieldComponent.calculate_damage (k17_thorns)", 1, true) then saw_th_sc_log = true end
	end
	check(saw_cs_log and saw_th_hc_log and saw_th_sc_log, "D-hook: all 3 K17 hooks logged INFO once")
	check(type(CM.LOOT_STRATS) == "table" and #CM.LOOT_STRATS >= 1, "D-export: CustomModifiersMod.LOOT_STRATS exported")

	-- K17 全默认时 scan_enemies 仍零开销跳过
	SLAVE_ENEMY_SCAN_COUNT = 0
	for _ = 1, 5 do step_world(0.05) end
	check(SLAVE_ENEMY_SCAN_COUNT == 0 and C._enemy_scan_state == "off",
		"D-0gate: K17 all-default keeps scan_enemies completely skipped (0 scans)")

	-- ------------------------------------------------------------------------
	-- 6.1 5.1 老毛病修复：房主对客机负责的怪补做尸爆 / 分裂 / 杀重甲掉落，房主怪不重复
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	CM._all_hooks_done = false
	CM.install_hooks() -- 装上 custom_modifiers 的 HealthComponent.command_master 击杀挂钩
	set_mods({ corpse_boom = "heavy", death_split = 3, kill_loot_pct = 100 })
	C._k17_rand_override = function() return 0.1 end

	local u_host_tk, htk_m, htk_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 701, x = 2, y = 2 })
	local u_guest_tk, _, gtk_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 702, x = 10, y = 10 })
	local u_guest_tk2, _, gtk2_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 703, x = 12, y = 12 })
	local u_guest_war, _, gwar_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 704, x = 15, y = 15 })
	step_world(0.05) -- 建立追踪记录

	-- 房主主端重甲被主端击杀 -> custom_modifiers 炸 1 次 / 分裂 3 只 / 掉 1 次；随后 scan_enemies 绝不重复！
	EXP_LOG, SPAWN_LOG, DROP_LOG = {}, {}, {}
	HealthComponent:command_master(u_host_tk, MASTER_HEALTH[u_host_tk], "do_damage", { power = 5000, armorignore = true })
	htk_s.is_dead = true; htk_s.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 1 and EXP_LOG[1].dmg == 480 and EXP_LOG[1].rad == 6.0,
		"5.1 host-owned heavy kill: explodes EXACTLY ONCE (480/6.0), got count=" .. tostring(#EXP_LOG))
	check(#SPAWN_LOG == 3, "5.1 host-owned heavy kill: splits EXACTLY ONCE (3 rush adds), got " .. tostring(#SPAWN_LOG))
	check(#DROP_LOG == 1, "5.1 host-owned heavy kill: drops loot EXACTLY ONCE, got " .. tostring(#DROP_LOG))

	-- 客机主端重甲在房主视角死亡（12s 冷却内）-> 房主补炸 1 次 + 补分裂 3 只（rush 并打 split_children）+ 12s 冷却内不重掉！
	EXP_LOG, SPAWN_LOG, DROP_LOG = {}, {}, {}
	gtk_s.is_dead = true; gtk_s.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 1 and EXP_LOG[1].dmg == 480 and EXP_LOG[1].rad == 6.0,
		"5.1 guest-owned heavy death: host backfills corpse_boom (480/6.0), got " .. tostring(#EXP_LOG))
	check(#SPAWN_LOG == 3 and SPAWN_LOG[1].path:find("bug_stalker", 1, true) ~= nil
		and CM.split_children[SPAWN_LOG[1].spawned_unit] == true,
		"5.1 guest-owned heavy death: host backfills 3 rush split adds and marks CM.split_children")
	check(#DROP_LOG == 0, "5.1 guest-owned heavy death: respects shared 12s CM.last_loot_at cooldown (0 drops)")

	-- 12 秒后另一只客机重甲死亡 -> 冷却结束，成功掉落并刷新 CM.last_loot_at
	SIM_TIME = SIM_TIME + 13.0
	EXP_LOG, SPAWN_LOG, DROP_LOG = {}, {}, {}
	gtk2_s.is_dead = true; gtk2_s.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 1 and #SPAWN_LOG == 3 and #DROP_LOG == 1 and approx(CM.last_loot_at, SIM_TIME, 0.2),
		"5.1 guest-owned heavy after 13s: backfills boom(1) + split(3) + loot(1) and updates CM.last_loot_at")

	-- 带 split_children 标记的客机重甲死 -> 绝不二次分裂（防递归，仅 1 层）
	local u_split_heavy, _, sh_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 705, x = 20, y = 20 })
	CM.split_children[u_split_heavy] = true
	step_world(0.05)
	SPAWN_LOG = {}
	sh_s.is_dead = true; sh_s.hitpoints = 0
	step_world(0.05)
	check(#SPAWN_LOG == 0, "5.1 split recursion guard: unit in CM.split_children does NOT split again")

	-- 客机轻怪在 heavy 模式下不炸不分裂；合体矩阵 corpse_boom=600 + poison -> 600 毒爆
	EXP_LOG, SPAWN_LOG = {}, {}
	gwar_s.is_dead = true; gwar_s.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 0 and #SPAWN_LOG == 0, "5.1 guest light enemy: no boom/split under heavy mode")

	set_mods({ corpse_boom = "poison" })
	CM.bindings = { { target = "all_enemies", effect = "corpse_boom", val = 600 } }
	local u_gp, _, gp_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 706, x = 8, y = 8 })
	step_world(0.05)
	EXP_LOG = {}
	gp_s.is_dead = true; gp_s.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 1 and EXP_LOG[1].dmg == 600 and type(EXP_LOG[1].status) == "table" and EXP_LOG[1].status[1] == "poison_damage",
		"5.1 guest enemy: corpse_boom=poison + binding(600) merges into single 600 poison explosion")

	-- 非房主（is_server=false）：不补做任何爆炸/分裂/掉落
	GAME_STATE.is_server = false
	local u_cli_tk, _, ctk_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 707, x = 4, y = 4 })
	set_mods({ corpse_boom = "small", death_split = 3, kill_loot_pct = 100 })
	step_world(0.05)
	EXP_LOG, SPAWN_LOG, DROP_LOG = {}, {}, {}
	ctk_s.is_dead = true; ctk_s.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 0 and #SPAWN_LOG == 0 and #DROP_LOG == 0,
		"5.1 non-host: never triggers corpse boom / split / loot")
	C._k17_rand_override = nil
	end

	-- ------------------------------------------------------------------------
	-- 6.2 E108 阵亡成长（只影响新怪、封顶、HUD、preexisting 旧怪定成当前等级）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({ k17_grow_hp = 15, k17_grow_scale = 5, k17_grow_max = 10 })
	GAME_STATE.player_deaths = 0
	local u_g0, g0_m, g0_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 711 })
	step_world(0.05)
	B.scan_hp(GAME_STATE)
	local hud_g0 = B._hud_providers.k17_grow.fn(GAME_STATE, SIM_TIME)
	check(g0_m.max_hitpoints == 350 and approx(C.enemy_scale_extra(GAME_STATE, u_g0), 1.0) and hud_g0 == nil,
		"E108 Lv.0: initial enemy unchanged (350 HP, 1.0x scale), HUD hidden at Lv.0")

	-- 玩家死 2 次：旧怪 A 仍锁定 Lv.0 不变强；新刷怪 B 锁定 Lv.2 (+30% HP = 455, +10% scale = 1.1x)
	GAME_STATE.player_deaths = 2
	local u_g2, g2_m, g2_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 712 })
	step_world(0.05) -- spawned 回调立即同步血量
	B.scan_hp(GAME_STATE)
	local hud_g2 = B._hud_providers.k17_grow.fn(GAME_STATE, SIM_TIME)
	check(g0_m.max_hitpoints == 350 and approx(C.enemy_scale_extra(GAME_STATE, u_g0), 1.0),
		"E108 Lv.2: earlier enemy A stays locked at Lv.0 (350 HP / 1.0x)")
	check(g2_m.max_hitpoints == 455 and g2_s.max_hitpoints == 455 and approx(C.enemy_scale_extra(GAME_STATE, u_g2), 1.1),
		"E108 Lv.2: newly spawned enemy B locked at Lv.2 (455 HP / 1.1x), got " .. tostring(g2_m.max_hitpoints))
	check(type(hud_g2) == "table" and hud_g2[1][1] == "敌军进化 Lv.2",
		"E108 Lv.2: HUD shows '敌军进化 Lv.2'")

	-- 封顶测试：player_deaths = 25 > max 10 -> 封顶 Lv.10 (+150% HP = 875, +50% scale = 1.5x)
	GAME_STATE.player_deaths = 25
	local u_g10, g10_m = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 713 })
	step_world(0.05)
	B.scan_hp(GAME_STATE)
	local hud_g10 = B._hud_providers.k17_grow.fn(GAME_STATE, SIM_TIME)
	check(g10_m.max_hitpoints == 875 and approx(C.enemy_scale_extra(GAME_STATE, u_g10), 1.5)
		and hud_g10[1][1] == "敌军进化 Lv.10",
		"E108 cap: deaths=25 capped at Lv.10 (875 HP, 1.5x scale, HUD Lv.10)")

	-- 中途从关→开（preexisting 旧怪定成当前等级且之后不再涨）
	set_mods({})
	step_world(0.05) -- scan_enemies -> off
	B.scan_hp(GAME_STATE)
	check(g2_m.max_hitpoints == 350 and g10_m.max_hitpoints == 350, "E108 off: HP restored to 350")
	GAME_STATE.player_deaths = 4
	set_mods({ k17_grow_hp = 10, k17_grow_max = 10 })
	step_world(0.05) -- OFF->ON: u_g0 标 preexisting 不发 spawned
	B.scan_hp(GAME_STATE)
	check(g0_m.max_hitpoints == 490, "E108 preexisting: locked at current Lv.4 (+40% -> 490), got " .. tostring(g0_m.max_hitpoints))
	GAME_STATE.player_deaths = 10
	B.scan_hp(GAME_STATE)
	check(g0_m.max_hitpoints == 490, "E108 preexisting: stays locked at Lv.4 after further deaths")
	end

	-- ------------------------------------------------------------------------
	-- 6.3 E109 周期狂暴潮（计时、前 3s 预警、剩余秒数、只乘本机主端、关掉放回）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({ k17_frenzy_every = 30, k17_frenzy_dur = 10, k17_frenzy_speed = 1.6 })
	local u_fr_loc, _, _, es_fr_loc = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 721 })
	local u_fr_rem, _, _, es_fr_rem = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 722 })

	-- 推进到 26s：未预警、未狂暴
	step_world(26.0)
	check(B._hud_providers.k17_frenzy.fn(GAME_STATE, SIM_TIME) == nil and approx(C.eval_enemy_speed(GAME_STATE, u_fr_loc), 1.0),
		"E109 t=26s: no warning yet, speed 1.0x")

	-- 推进到 28s（剩 2s）：预警出现、移速仍 1.0
	step_world(2.0)
	local hud_warn = B._hud_providers.k17_frenzy.fn(GAME_STATE, SIM_TIME)
	check(type(hud_warn) == "table" and hud_warn[1][1]:find("敌军狂暴潮来袭", 1, true) ~= nil
		and approx(C.eval_enemy_speed(GAME_STATE, u_fr_loc), 1.0),
		"E109 t=28s: 3s warning shown ('敌军狂暴潮来袭'), speed still 1.0x")

	-- 推进到 30.5s：进入狂暴，HUD 显示剩余秒数，update_masters 只乘本机主端
	step_world(2.5)
	local hud_act = B._hud_providers.k17_frenzy.fn(GAME_STATE, SIM_TIME)
	check(type(hud_act) == "table" and hud_act[1][1]:find("敌军狂暴潮", 1, true) ~= nil
		and hud_act[1][1]:find("来袭", 1, true) == nil,
		"E109 t=30.5s: active frenzy HUD shows remaining seconds")
	local got_fr = {}
	local saved_calc_fr = EnemyHelper.calculate_movement
	EnemyHelper.calculate_movement = function(h, d, spd, ...)
		got_fr[h] = spd
		return d, spd, 0
	end
	EnemyComponent.update_masters(EnemyComponent, {
		[u_fr_loc] = { state = es_fr_loc },
		[u_fr_rem] = { state = es_fr_rem },
	}, 0.05)
	EnemyHelper.calculate_movement = saved_calc_fr
	check(approx(got_fr[es_fr_loc.enemy_helper], 4.0 * 1.6) and approx(got_fr[es_fr_rem.enemy_helper], 4.0),
		"E109 active: update_masters boosts ONLY local-owned enemy (6.4) and leaves remote untouched (4.0)")

	-- 推进 10.5s 潮退：移速回到 1.0、HUD 清空
	step_world(10.5)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_fr_loc), 1.0) and B._hud_providers.k17_frenzy.fn(GAME_STATE, SIM_TIME) == nil,
		"E109 after 10s dur: frenzy ends cleanly (1.0x speed, HUD cleared)")
	end

	-- ------------------------------------------------------------------------
	-- 6.4 E110 同伴阵亡狂暴（触发对象、刷新时间不叠倍、伤害在挨打潜兵本机乘、硬钳 <= 2.0）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({ k17_revenge = "heavy", k17_revenge_radius = 10, k17_revenge_boost = 50, k17_revenge_dur = 8 })
	local u_rv_light_dead, _, rvl_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 731, x = 0, y = 0 })
	local u_rv_heavy1, _, rvh1_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 732, x = 0, y = 0 })
	local u_rv_heavy2, _, rvh2_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 733, x = 1, y = 0 })
	local u_rv_near = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 734, x = 6, y = 0 })
	local u_rv_near_rem = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 735, x = 7, y = 0 })
	local u_rv_far = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 736, x = 15, y = 0 })
	local u_rv_hd = spawn_player_full({ owned = true })
	step_world(0.05)

	-- 轻怪死在 heavy 模式下不触发
	rvl_s.is_dead = true; rvl_s.hitpoints = 0
	step_world(0.05)
	check(next(C._k17_revenge_until) == nil, "E110 heavy-only: light enemy death does NOT trigger revenge")

	-- 重甲 1 死（客机主端）：10m 内所有活怪（含本机主端与远端主端）入狂暴名单，15m 外不入
	rvh1_s.is_dead = true; rvh1_s.hitpoints = 0
	step_world(0.05)
	local until1 = C._k17_revenge_until[u_rv_near] and C._k17_revenge_until[u_rv_near].until_t or 0
	check(until1 > SIM_TIME and C._k17_revenge_until[u_rv_near_rem] ~= nil and C._k17_revenge_until[u_rv_far] == nil,
		"E110 heavy death: all live enemies within 10m enraged (owned & remote), 15m excluded")
	check(approx(C.eval_enemy_speed(GAME_STATE, u_rv_near), 1.5) and approx(C.eval_enemy_speed(GAME_STATE, u_rv_far), 1.0),
		"E110 speed: enraged enemy 1.5x, non-enraged 1.0x")
	local dmg_enraged = HealthComponent:command_master(u_rv_hd, MASTER_HEALTH[u_rv_hd], "do_damage", {
		power = 20, armorignore = true, attacker_unit = u_rv_near_rem, owner_unit = u_rv_near_rem,
	})
	local dmg_calm = HealthComponent:command_master(u_rv_hd, MASTER_HEALTH[u_rv_hd], "do_damage", {
		power = 20, armorignore = true, attacker_unit = u_rv_far, owner_unit = u_rv_far,
	})
	check(approx(dmg_enraged, 30, 0.1) and approx(dmg_calm, 20, 0.1),
		"E110 damage: enraged enemy hits local helldiver for 1.5x (30), calm enemy 1.0x (20), got " .. tostring(dmg_enraged))

	-- 4 秒后重甲 2 死 -> 刷新时间但不叠倍率（仍 1.5x 不是 2.25x！）
	SIM_TIME = SIM_TIME + 4.0
	rvh2_s.is_dead = true; rvh2_s.hitpoints = 0
	step_world(0.05)
	local until2 = C._k17_revenge_until[u_rv_near].until_t
	check(until2 > until1 + 3.0 and approx(C.eval_enemy_speed(GAME_STATE, u_rv_near), 1.5)
		and approx(B.damage_mult(GAME_STATE, u_rv_hd, { attacker_unit = u_rv_near }, "health"), 1.5),
		"E110 refresh: second death extends duration without stacking multiplier (still 1.5x)")

	-- boost=100 钳 <= 2.0；过期后归 1.0
	set_mods({ k17_revenge = "heavy", k17_revenge_radius = 10, k17_revenge_boost = 100, k17_revenge_dur = 8 })
	check(approx(C.eval_enemy_speed(GAME_STATE, u_rv_near), 2.0)
		and approx(B.damage_mult(GAME_STATE, u_rv_hd, { attacker_unit = u_rv_near }, "health"), 2.0),
		"E110 clamp: boost=100% clamped at 2.0x speed & 2.0x damage")
	SIM_TIME = until2 + 1.0
	check(approx(C.eval_enemy_speed(GAME_STATE, u_rv_near), 1.0)
		and approx(B.damage_mult(GAME_STATE, u_rv_hd, { attacker_unit = u_rv_near }, "health"), 1.0),
		"E110 expire: returns to 1.0x after duration")
	end

	-- ------------------------------------------------------------------------
	-- 6.5 E111 头目光环（guard 主从一致且取最强不叠、speed、regen、0.3s 更新、画圈上限 8）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({ k17_aura = "guard", k17_aura_radius = 10, k17_aura_power = 50, k17_aura_ring_on = true })
	local u_au_hd = spawn_player_full({ owned = true, x = 0, y = 0 })
	local u_au_L1 = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 741, x = 0, y = 0 })
	local u_au_L2 = spawn_enemy_full({ path = "characters/bug_boss/bug_boss", owned = false, go_id = 742, x = 2, y = 0 }) -- Boss 也带光环
	local u_au_in, au_in_m, au_in_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 743, x = 5, y = 0 })
	local u_au_in_rem = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = 744, x = 6, y = 0 })
	local u_au_out = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 745, x = 25, y = 0 })
	step_world(0.05) -- 初始 acc=0.3 立刻更新

	-- 双头目同时覆盖 u_au_in：只算一次 0.5x（不叠成 0.25x），主端与预测一致；头目自己（除非在另一头目内）且 25m 外小怪 1.0x
	HealthComponent:filter_slave_command(u_au_in_rem, SLAVE_HEALTH[u_au_in_rem], "do_damage", { power = 100, armorignore = true })
	local dmg_in_m = HealthComponent:command_master(u_au_in, MASTER_HEALTH[u_au_in], "do_damage", { power = 100, armorignore = true })
	local dmg_out_m = HealthComponent:command_master(u_au_out, MASTER_HEALTH[u_au_out], "do_damage", { power = 100, armorignore = true })
	check(approx(dmg_in_m, 50, 0.1) and approx(LAST_PRED_DMG, 50, 0.1) and approx(dmg_out_m, 100, 0.1),
		"E111 guard: overlapping 2 leaders apply ONCE (0.5x=50) on both master & prediction; outside=100")

	-- 只有单个头目时，头目自己不吃自己光环
	u_au_L2.x = 100
	step_world(0.3)
	check(approx(B.damage_mult(GAME_STATE, u_au_L1, { power = 100 }, "health"), 1.0)
		and approx(B.damage_mult(GAME_STATE, u_au_in, { power = 100 }, "health"), 0.5),
		"E111 guard: solo leader does NOT buff itself (1.0x), nearby grunt gets 0.5x")
	-- 头目移走后 0.3s 恢复 1.0
	u_au_L1.x = 100
	step_world(0.3)
	check(approx(B.damage_mult(GAME_STATE, u_au_in, { power = 100 }, "health"), 1.0),
		"E111 guard: 0.3s after leader leaves, grunt returns to 1.0x")

	-- speed 与 regen（50% 强度 -> 每秒 5% 上限，仅本机主端）
	u_au_L1.x = 0
	set_mods({ k17_aura = "speed", k17_aura_radius = 10, k17_aura_power = 50, k17_aura_ring_on = true })
	step_world(0.3)
	check(approx(C.eval_enemy_speed(GAME_STATE, u_au_in), 1.5) and approx(C.eval_enemy_speed(GAME_STATE, u_au_L1), 1.0),
		"E111 speed: covered grunt 1.5x, solo leader 1.0x")

	set_mods({ k17_aura = "regen", k17_aura_radius = 10, k17_aura_power = 50, k17_aura_ring_on = false })
	au_in_m.hitpoints_real = 200; au_in_m.hitpoints = 200
	step_world(0.3)
	for _ = 1, 4 do step_world(0.25) end -- 共 1.3s -> 350 * 5% * 1.3 = +22.75 -> 222.75
	check(approx(au_in_m.hitpoints_real, 222.75, 1.0),
		"E111 regen: 50% power heals 5%/s (1.3s -> 222.75), got " .. tostring(au_in_m.hitpoints_real))

	-- 画圈上限 8 个：放 12 个头目（距离 2,4,...,24m），验证只画离潜兵最近的 8 个
	clear_all_d()
	set_mods({ k17_aura = "guard", k17_aura_radius = 10, k17_aura_power = 50, k17_aura_ring_on = true })
	spawn_player_full({ owned = true, x = 0, y = 0 })
	for i = 1, 12 do
		spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 750 + i, x = i * 2, y = 0 })
	end
	FX_LOG = {}
	step_world(0.05) -- aura_acc=0.3 + ring_acc=0.5 同时触发
	local max_x_drawn = 0
	for i = 1, #FX_LOG do
		if FX_LOG[i].pos and (FX_LOG[i].pos.x or 0) > max_x_drawn then max_x_drawn = FX_LOG[i].pos.x end
	end
	check(#FX_LOG == 8 and max_x_drawn <= 16,
		"E111 rings: capped at 8 nearest leaders (count=" .. tostring(#FX_LOG) .. ", max_x=" .. tostring(max_x_drawn) .. ")")
	end

	-- ------------------------------------------------------------------------
	-- 6.6 E112 野生冠军怪 + E114 体型乱序（跨机一致、冠军不吃乱序、乱序钳 0.5~1.8、必掉补给无 12s 冷却）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	-- 找一个 roll(1201) < 0.30（必中冠军）和一个 roll(1201) >= 0.30（非冠军）的 go_id
	local champ_gid, norm_gid = nil, nil
	for g = 800, 950 do
		local r = C.enemy_roll({ _go_id = g }, 1201)
		if r and r < 0.25 and not champ_gid then champ_gid = g end
		if r and r >= 0.35 and not norm_gid then norm_gid = g end
		if champ_gid and norm_gid then break end
	end
	check(champ_gid ~= nil and norm_gid ~= nil, "E112 setup: found deterministic champion & normal go_ids")

	set_mods({
		k17_champ_pct = 30, k17_champ_hp = 5, k17_champ_scale = 1.4, k17_champ_loot_on = true,
		k17_size_min = 0.6, k17_size_max = 1.8,
	})
	local u_ch, ch_m, ch_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = champ_gid, x = 3, y = 3 })
	local u_nm, nm_m = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = norm_gid, x = 5, y = 5 })
	local u_hv_ch = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = champ_gid, x = 7, y = 7 })
	local u_bs_ch = spawn_enemy_full({ path = "characters/bug_boss/bug_boss", owned = true, go_id = champ_gid, x = 9, y = 9 })

	-- 两台「机器」一致性：清 roll/champ 缓存后重算完全一致
	local ch_first = C.is_champion_enemy(u_ch)
	local nm_scale_first = C.enemy_scale_extra(GAME_STATE, u_nm)
	C._enemy_roll_cache = {}; C._k17_champ_marked = {}
	local ch_second = C.is_champion_enemy(u_ch)
	local nm_scale_second = C.enemy_scale_extra(GAME_STATE, u_nm)
	check(ch_first == true and ch_second == true and approx(nm_scale_first, nm_scale_second),
		"E112/E114 deterministic: two machines produce identical champion flag & random size")
	check(C.is_champion_enemy(u_hv_ch) == false and C.is_champion_enemy(u_bs_ch) == false,
		"E112: heavy & boss enemies NEVER become wild champions")
	check(approx(C.enemy_scale_extra(GAME_STATE, u_ch), 1.4),
		"E112 + E114: champion is immune to size chaos (exact 1.4x), got " .. tostring(C.enemy_scale_extra(GAME_STATE, u_ch)))
	check(nm_scale_first >= 0.6 - 1e-4 and nm_scale_first <= 1.8 + 1e-4,
		"E114: normal enemy random size within [0.6, 1.8], got " .. tostring(nm_scale_first))
	check(approx(C.enemy_scale_extra(GAME_STATE, u_bs_ch), 1.0),
		"E114: Boss excluded from size chaos (1.0x)")

	-- 冠军血量总线 ×5（含客机从端 350*5=1750）+ 蓝色 6m 小圈 + custom_modifiers 真实扫描缩放
	FX_LOG = {}
	SCALE_LOG = {}
	step_world(0.05)
	B.scan_hp(GAME_STATE)
	CM.scan_acc = 1.0
	CM.tick(0.05) -- 验证 custom_modifiers need_enemy_scan 接入 enemy_scale_active
	check(ch_s.max_hitpoints == 1750, "E112 HP: remote-owned champion slave max_hp = 350*5 = 1750, got " .. tostring(ch_s.max_hitpoints))
	check(#FX_LOG >= 1 and (FX_LOG[1].path == "effects/hb_enemy_ring_075x" or FX_LOG[1].path == "effects/hb_tesla_ring_075x"),
		"E112 ring: champion draws smallest blue ring (075x)")
	check(C.enemy_scale_active() == true and approx(u_ch._scale or 1, 1.4, 0.03),
		"E114/custom_modifiers: CM.tick scans and applies enemy_scale_extra via safe_scale (1.4x)")

	-- 合并体型钳制：成长 Lv.10 (+100%) × 冠军 (1.6) = 3.2 -> 先钳到 1.8
	GAME_STATE.player_deaths = 10
	set_mods({ k17_grow_scale = 10, k17_grow_max = 10, k17_champ_pct = 30, k17_champ_scale = 1.6, k17_champ_loot_on = true })
	C._k17_grow_level = {}
	check(approx(C.enemy_scale_extra(GAME_STATE, u_ch), 1.8),
		"E114 clamp: grow*champ (2.0*1.6=3.2) clamped to 1.8")

	-- 冠军死必掉补给（即使 CM.last_loot_at 刚刷新也在 12s 内照掉！），但同帧/同点连杀多只冠军受 8s 冷却与 14m/20s 空间去重保护
	CM.last_loot_at = SIM_TIME
	DROP_LOG = {}
	ch_s.is_dead = true; ch_s.hitpoints = 0
	step_world(0.05)
	check(#DROP_LOG == 1, "E112 loot: champion death drops supply bypassing 12s cooldown (drops=" .. tostring(#DROP_LOG) .. ")")

	-- 紧接着同一位置再杀 2 只冠军（模拟 IFV 密集卸兵 + 10% 冠军叠加）：8s 内不重复堆叠蓝色战备
	local u_ch2, _, ch2_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = champ_gid, x = 4, y = 4 })
	local u_ch3, _, ch3_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = champ_gid, x = 5, y = 4 })
	local u_ch4, _, ch4_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = champ_gid, x = 6, y = 4 })
	local u_ch5, _, ch5_s = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = false, go_id = champ_gid, x = 40, y = 40 })
	step_world(0.05) -- 先让扫描器登记 4 只存活冠军
	ch2_s.is_dead = true; ch2_s.hitpoints = 0
	ch3_s.is_dead = true; ch3_s.hitpoints = 0
	step_world(0.05)
	check(#DROP_LOG == 1, "E112 loot throttle: rapid multi-champion clump kills do NOT stack blue beacons (drops=" .. tostring(#DROP_LOG) .. ")")

	-- 推进 9s 后在同点 (<14m, <20s) 杀冠军仍被空间去重拦下；在远处 (>14m) 杀冠军正常掉落
	SIM_TIME = SIM_TIME + 9.0
	ch4_s.is_dead = true; ch4_s.hitpoints = 0
	step_world(0.05)
	check(#DROP_LOG == 1, "E112 loot spatial dedupe: same hotspot within 14m/20s still skipped (drops=" .. tostring(#DROP_LOG) .. ")")
	ch5_s.is_dead = true; ch5_s.hitpoints = 0
	step_world(0.05)
	check(#DROP_LOG == 2, "E112 loot far spot: >14m after 8s cooldown drops normally (drops=" .. tostring(#DROP_LOG) .. ")")
	end

	-- ------------------------------------------------------------------------
	-- 6.7 E113 精英随机词缀（不放回跨机一致、再生、加速、尸爆与 404 合并只炸一次、反伤封顶 25 + 0.3s 冷却 + 排除 command_slave）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({
		k17_affix_n = 2,
		k17_affix_regen_on = true, k17_affix_speed_on = true,
		k17_affix_boom_on = true, k17_affix_thorns_on = true,
		k17_affix_thorns_pct = 20,
	})
	local u_af_e, af_m, af_s = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 961, x = 4, y = 4 })
	local u_af_l = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 961, x = 5, y = 5 })
	local set1 = C.enemy_affixes(u_af_e)
	local cnt1 = 0
	if set1 then for _ in pairs(set1) do cnt1 = cnt1 + 1 end end
	C._enemy_roll_cache = {}; C._k17_affix_marked = {}
	local set2 = C.enemy_affixes(u_af_e)
	local same_set = (set1 ~= nil and set2 ~= nil)
	if same_set then
		for k in pairs(set1) do if not set2[k] then same_set = false end end
		for k in pairs(set2) do if not set1[k] then same_set = false end end
	end
	check(cnt1 == 2 and same_set and C.enemy_affixes(u_af_l) == nil,
		"E113 roll: heavy gets 2 distinct affixes deterministically across machines; light gets nil")

	-- 单独测再生词缀（无论是否刚挨打，每秒回 2%）+ 加速词缀（1.3x）
	set_mods({
		k17_affix_n = 2,
		k17_affix_regen_on = true, k17_affix_speed_on = true,
		k17_affix_boom_on = false, k17_affix_thorns_on = false,
	})
	af_m.hitpoints_real = 1000; af_m.hitpoints = 1000
	C._k16_last_hit[u_af_e] = { t = SIM_TIME, go_id = 961 } -- 刚挨打也在交战中
	for _ = 1, 4 do step_world(0.25) end -- 1.0s -> 2100 * 2% = +42 -> 1042
	check(approx(af_m.hitpoints_real, 1042, 1.0) and approx(C.eval_enemy_speed(GAME_STATE, u_af_e), 1.3),
		"E113 regen & speed: heals 2%/s even in combat (1042) and speed=1.3x, got hp=" .. tostring(af_m.hitpoints_real))

	-- 单独测反伤词缀：本机潜兵打 500 伤 -> 500*20%=100 封顶 25 点；command_slave 不重复；0.3s 冷却；远端潜兵不反伤
	set_mods({
		k17_affix_n = 1,
		k17_affix_regen_on = false, k17_affix_speed_on = false,
		k17_affix_boom_on = false, k17_affix_thorns_on = true,
		k17_affix_thorns_pct = 20,
	})
	local u_th_loc = spawn_player_full({ owned = true })
	local u_th_rem = spawn_player_full({ owned = false })
	QCM_LOG = {}
	local d_th = { power = 500, armorignore = true, owner_unit = u_th_loc, attacker_unit = u_th_loc }
	HealthComponent:command_master(u_af_e, MASTER_HEALTH[u_af_e], "do_damage", d_th)
	check(#QCM_LOG == 1 and QCM_LOG[1].u == u_th_loc and QCM_LOG[1].comp == "health" and QCM_LOG[1].cmd == "do_damage"
		and approx(QCM_LOG[1].arg.power, 25.0) and QCM_LOG[1].arg._hb_thorns == true and QCM_LOG[1].arg.armorignore == true,
		"E113 thorns: 500 dmg * 20% capped at 25 to local shooter via master do_damage, got count=" .. tostring(#QCM_LOG))

	-- 反伤命令走本机潜兵 command_master 时绝不触发 E105 附魔也不吃 E110 增伤
	set_mods({
		k17_affix_n = 1,
		k17_affix_regen_on = false, k17_affix_speed_on = false,
		k17_affix_boom_on = false, k17_affix_thorns_on = true,
		k17_affix_thorns_pct = 20,
		k16_enchant = "burn", k16_enchant_pct = 100,
		k17_revenge = "any", k17_revenge_boost = 100,
	})
	C._k17_revenge_until[u_af_e] = { until_t = SIM_TIME + 10, go_id = 961 }
	local qcm_before_self = #QCM_LOG
	local self_ref_dmg = HealthComponent:command_master(u_th_loc, MASTER_HEALTH[u_th_loc], "do_damage", QCM_LOG[1].arg)
	check(approx(self_ref_dmg, 25.0) and #QCM_LOG == qcm_before_self,
		"E113 thorns safety: reflected _hb_thorns damage stays exact 25 (no E110 boost) and never triggers E105 enchant")
	set_mods({
		k17_affix_n = 1,
		k17_affix_regen_on = false, k17_affix_speed_on = false,
		k17_affix_boom_on = false, k17_affix_thorns_on = true,
		k17_affix_thorns_pct = 20,
	})

	-- 冷却 0.3s 内再打不触发；过 0.35s 后同机 command_slave 绝不触发（_elite_in_cs 保护）
	HealthComponent:filter_slave_command(u_af_e, SLAVE_HEALTH[u_af_e], "do_damage", { power = 80, armorignore = true, owner_unit = u_th_loc })
	check(#QCM_LOG == 1, "E113 thorns: throttled within 0.3s cooldown")
	SIM_TIME = SIM_TIME + 0.35
	HealthComponent:command_slave(u_af_e, SLAVE_HEALTH[u_af_e], "do_damage", { power = 80, armorignore = true, owner_unit = u_th_loc })
	check(#QCM_LOG == 1, "E113 thorns: command_slave FX recalc NEVER triggers thorns")
	-- 预测路径（打远端怪）正常触发 80 * 20% = 16 点
	local u_af_rem = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 962 })
	HealthComponent:filter_slave_command(u_af_rem, SLAVE_HEALTH[u_af_rem], "do_damage", { power = 80, armorignore = true, owner_unit = u_th_loc })
	check(#QCM_LOG == 2 and approx(QCM_LOG[2].arg.power, 16.0),
		"E113 thorns: prediction hit on remote thorns elite reflects 16 (80*20%) to local shooter")
	-- ShieldComponent 命中光能反伤精英同样触发反伤
	SIM_TIME = SIM_TIME + 0.35
	local u_af_ill = spawn_enemy_full({ path = "characters/illuminate_illusionist/illuminate_illusionist", owned = false, go_id = 969 })
	SLAVE_SHIELD[u_af_ill] = { state = { shieldpoints = 500 } }
	ShieldComponent:filter_slave_command(u_af_ill, SLAVE_SHIELD[u_af_ill], "do_damage", { power = 100, owner_unit = u_th_loc })
	check(#QCM_LOG == 3 and approx(QCM_LOG[3].arg.power, 20.0),
		"E113 thorns: ShieldComponent hit on Illuminate thorns elite reflects 20 (100*20%)")
	-- 远端潜兵打中 -> 本机绝不替别人扣血
	SIM_TIME = SIM_TIME + 0.5
	HealthComponent:command_master(u_af_e, MASTER_HEALTH[u_af_e], "do_damage", { power = 200, armorignore = true, owner_unit = u_th_rem })
	check(#QCM_LOG == 3, "E113 thorns: remote shooter never hurt from this machine")
	-- 有词缀精英画最小蓝圈 075x
	FX_LOG = {}
	step_world(0.55)
	local saw_affix_ring = false
	for i = 1, #FX_LOG do
		if FX_LOG[i].path == "effects/hb_enemy_ring_075x" or FX_LOG[i].path == "effects/hb_tesla_ring_075x" then saw_affix_ring = true end
	end
	check(saw_affix_ring, "E113 visual: affixed elite draws smallest blue ring (075x)")

	-- 单独测尸爆词缀 + 与 404 尸爆同开只炸一次（房主怪 & 客机怪各测一次）
	set_mods({
		k17_affix_n = 1,
		k17_affix_regen_on = false, k17_affix_speed_on = false,
		k17_affix_boom_on = true, k17_affix_thorns_on = false,
		corpse_boom = "off",
	})
	local u_bm_host, bm_hm, bm_hs = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 963, x = 2, y = 2 })
	local u_bm_guest, _, bm_gs = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 964, x = 4, y = 4 })
	step_world(0.05)
	EXP_LOG = {}
	bm_hs.is_dead = true; bm_hs.hitpoints = 0
	bm_gs.is_dead = true; bm_gs.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 2 and EXP_LOG[1].dmg == 480 and EXP_LOG[2].dmg == 480,
		"E113 boom affix alone: both host & guest elites explode 480/6.0 once each, got " .. tostring(#EXP_LOG))

	-- 与 404 corpse_boom="heavy" 同开 -> 房主怪与客机怪都各自只炸一次！
	set_mods({
		k17_affix_n = 1,
		k17_affix_regen_on = false, k17_affix_speed_on = false,
		k17_affix_boom_on = true, k17_affix_thorns_on = false,
		corpse_boom = "heavy",
	})
	local u_bm2_h, _, bm2_hs = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 965, x = 2, y = 2 })
	local u_bm2_g, _, bm2_gs = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = false, go_id = 966, x = 4, y = 4 })
	step_world(0.05)
	EXP_LOG = {}
	HealthComponent:command_master(u_bm2_h, MASTER_HEALTH[u_bm2_h], "do_damage", { power = 5000, armorignore = true })
	bm2_hs.is_dead = true; bm2_hs.hitpoints = 0
	bm2_gs.is_dead = true; bm2_gs.hitpoints = 0
	step_world(0.05)
	check(#EXP_LOG == 2, "E113 boom + 404 heavy: host & guest elites each explode EXACTLY ONCE (total 2), got " .. tostring(#EXP_LOG))
	end

	-- ------------------------------------------------------------------------
	-- 6.8 E115 精英出生自带跟班（房主刷 rush 轻怪、不递归、preexisting 旧精英不补刷）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({})
	local u_es_old = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 971, x = 1, y = 1 })
	step_world(0.05) -- scan_enemies -> off

	set_mods({ k17_escort = 2 })
	SPAWN_LOG = {}
	step_world(0.05) -- OFF->ON: u_es_old 标 preexisting，不刷跟班！
	check(#SPAWN_LOG == 0, "E115 preexisting: existing heavy does NOT spawn escorts when enabled mid-match")

	local u_es_new = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 972, x = 10, y = 10 })
	local u_es_light = spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 973, x = 12, y = 12 })
	step_world(0.05)
	check(#SPAWN_LOG == 2 and SPAWN_LOG[1].path:find("bug_stalker", 1, true) ~= nil
		and CM.split_children[SPAWN_LOG[1].spawned_unit] == true,
		"E115 new heavy: host spawns 2 rush light escorts with split_children anti-recursion mark")

	-- 带 split_children 标记的重甲出生绝不连环刷跟班
	local u_es_rec = spawn_enemy_full({ path = "characters/bug_tank/bug_tank", owned = true, go_id = 974, x = 15, y = 15 })
	CM.split_children[u_es_rec] = true
	SPAWN_LOG = {}
	step_world(0.05)
	check(#SPAWN_LOG == 0, "E115 anti-recursion: unit in CM.split_children never triggers escorts")
	end

	-- ------------------------------------------------------------------------
	-- 6.9 E116 Boss 血量阈值召唤小怪（half / three、每阈值一次、含客机主端 Boss、守同屏上限）
	-- ------------------------------------------------------------------------
	do
	clear_all_d()
	set_mods({ k17_boss_call = "three", k17_boss_call_n = 4 })
	local u_boss, _, bs_s = spawn_enemy_full({ path = "characters/bug_boss/bug_boss", owned = false, go_id = 981, x = 0, y = 0 })
	-- max_hp = 40000；80% (32000) 不召
	bs_s.hitpoints = 32000
	SPAWN_LOG = {}
	step_world(0.25)
	check(#SPAWN_LOG == 0, "E116 three: 80% HP triggers 0 spawns")

	-- 75% (30000) 召 4 只；保持 70% (28000) 不再召
	bs_s.hitpoints = 30000
	step_world(0.25)
	check(#SPAWN_LOG == 4, "E116 three: crossing 75% spawns 4 adds on remote-owned Boss, got " .. tostring(#SPAWN_LOG))
	bs_s.hitpoints = 28000
	step_world(0.25)
	check(#SPAWN_LOG == 4, "E116 three: 75% threshold never fires twice")

	-- 50% (20000) 再召 4 只；25% (10000) 再召 4 只；10% (4000) 不再召
	bs_s.hitpoints = 20000
	step_world(0.25)
	check(#SPAWN_LOG == 8, "E116 three: crossing 50% spawns 4 more adds (total 8)")
	bs_s.hitpoints = 10000
	step_world(0.25)
	check(#SPAWN_LOG == 12, "E116 three: crossing 25% spawns 4 more adds (total 12)")
	bs_s.hitpoints = 4000
	step_world(0.25)
	check(#SPAWN_LOG == 12, "E116 three: no extra spawns below 25%")

	-- half 模式 + 同屏上限守卫 + 客机不召
	clear_all_d()
	set_mods({ k17_boss_call = "half", k17_boss_call_n = 6 })
	local u_boss2, _, bs2_s = spawn_enemy_full({ path = "characters/bug_boss/bug_boss", owned = true, go_id = 982, x = 0, y = 0 })
	bs2_s.hitpoints = 25000 -- 62.5%
	step_world(0.25)
	check(#SPAWN_LOG == 0, "E116 half: 62.5% HP triggers 0 spawns")
	bs2_s.hitpoints = 19000 -- 47.5%
	GAME_STATE.is_server = false
	step_world(0.25)
	check(#SPAWN_LOG == 0, "E116 half: non-host never spawns Boss adds")
	GAME_STATE.is_server = true
	-- 填满同屏 16 怪，守同屏上限不超刷
	for i = 1, 16 do
		spawn_enemy_full({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 990 + i })
	end
	step_world(0.25)
	check(#SPAWN_LOG == 0, "E116 cap: respects MAX_NUM_ALLOWED_ENEMIES cap (0 spawned when full)")

	-- 6.10 K17 自动停（PLAY_BLOCKED）与跨局清理（踩坑 #20）
	set_mods({
		k17_grow_hp = 15, k17_grow_scale = 5, k17_frenzy_every = 30, k17_revenge = "any",
		k17_aura = "guard", k17_champ_pct = 30, k17_affix_n = 2, k17_size_min = 0.6, k17_size_max = 1.8,
		k17_escort = 2, k17_boss_call = "half",
	})
	GAME_STATE.player_deaths = 5
	C._k17_frenzy.rem = 5
	C._k17_revenge_until[u_boss2] = { until_t = SIM_TIME + 5 }
	C._k17_aura_covered[u_boss2] = true
	PLAY_BLOCKED = true
	step_world(0.25)
	check(C.enemy_scale_active() == false and C._k17_frenzy.rem == 0
		and next(C._k17_revenge_until) == nil and next(C._k17_aura_covered) == nil
		and next(C._k17_grow_level) == nil and next(C._k17_champ_marked) == nil and next(C._k17_affix_marked) == nil
		and B._hud_providers.k17_grow.fn(GAME_STATE, SIM_TIME) == nil
		and B._hud_providers.k17_frenzy.fn(GAME_STATE, SIM_TIME) == nil,
		"D-AutoStop: PLAY_BLOCKED shuts down all K17 effects, HUDs & runtime tables immediately")
	PLAY_BLOCKED = false

	C._k17_grow_level[u_boss2] = { lvl = 3 }
	C._k17_revenge_until[u_boss2] = { until_t = SIM_TIME + 5 }
	C._k17_aura_covered[u_boss2] = true
	C._k17_champ_marked[u_boss2] = { yes = true }
	C._k17_affix_marked[u_boss2] = { set = { speed = true } }
	C._k17_thorns_cd[u_boss2] = SIM_TIME
	C._k17_escort_done[u_boss2] = { t = SIM_TIME }
	C._k17_boss_called[u_boss2] = { fired = { [0.5] = true } }
	C._k17_frenzy.rem = 5
	B.reset_session(true)
	check(next(C._k17_grow_level) == nil and next(C._k17_revenge_until) == nil and next(C._k17_aura_covered) == nil
		and next(C._k17_champ_marked) == nil and next(C._k17_affix_marked) == nil and next(C._k17_thorns_cd) == nil
		and next(C._k17_escort_done) == nil and next(C._k17_boss_called) == nil and C._k17_frenzy.rem == 0,
		"D-Reset: B.reset_session clears all K17 runtime tables (pitfall #20)")
	end

	set_mods({})
	end)()
end

-- ============================================================================
-- 7. 批次 5 E 部分：K18（三族招牌兵种魔改，E117～E123）
-- ============================================================================
do
	-- 补齐 K18 所需的原版单位表与字段（仅在 1～6 节跑完后扩展，不影响前面 297 条测试）
	SETTINGS_BY_PATH["characters/bug_tank/bug_tank"].enemy_info.rush_time = 6.0
	SETTINGS_BY_PATH["characters/bug_tank/bug_tank"].enemy_info.rush_hit_obstacle_time = 1.5
	SETTINGS_BY_PATH["characters/bug_tank/bug_tank_heavy"] = {
		unit_path = "characters/bug_tank/bug_tank_heavy",
		heavy = true,
		health_info = { health = 2400, armor_min = 1500, armor_max = 1500, constitution = 0 },
		enemy_info = {
			enemy_name = "bug_tank_heavy",
			rush_cooldown = 6.0,
			rush_time = 6.0,
			rush_hit_obstacle_time = 1.5,
		},
	}
	SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"].enemy_info.rush_time = 6.0
	SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"].enemy_info.rush_hit_obstacle_stun_effect = "dog_hit_obstacle_stun"
	SETTINGS_BY_PATH["characters/illuminate_obelisk/illuminate_obelisk"].enemy_info.shield_wall_max_length = 40.0
	SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"].enemy_info.spawn_amount = 3
	SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"].enemy_info.spawn_unit_path = "characters/cyborg_patrol/cyborg_patrol"
	SETTINGS_BY_PATH["characters/cyborg_hulk/cyborg_hulk"].enemy_info.shield_players_within_angle = 60
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"].enemy_info.teleport_charge_time = 1.2
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"].enemy_info.teleport_duration = 0.05
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"].enemy_info.teleport_recovery = 1.0
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"].enemy_info.teleport_cooldown = 6.0
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"].enemy_info.movement_speed = 3.0
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"].enemy_info.turn_speed = 2.0
	SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod_elite"] = {
		unit_path = "characters/illuminate_tripod/illuminate_tripod_elite",
		health_info = { health = 350, armor_min = 0, armor_max = 0, constitution = 0 },
		shield_info = { shield = 200, shield_regen_delay = 4.0, shield_regen = 666 },
		enemy_info = {
			enemy_name = "illuminate_tripod_elite",
			teleport_charge_time = 1.2,
			teleport_duration = 0.05,
			teleport_recovery = 1.0,
			teleport_cooldown = 6.0,
			movement_speed = 3.0,
			turn_speed = 2.0,
		},
	}
	ORB_RAW.homing_info.start_velocity = 0
	ORB_RAW.homing_info.height_above_ground = 1.0
	local ORB_APP_RAW = {
		unit_path = "characters/illuminate_apprentice/illuminate_apprentice_bomb",
		health_info = { health = 60, armor_min = 0, armor_max = 0 },
		homing_info = { start_velocity = 8, max_velocity = 12, acceleration = 3, height_above_ground = 1.0 },
		explosive_info = { blast_power = 40, center_power = 40 },
	}
	local ORB_CM_RAW = {
		unit_path = "characters/illuminate_illusionist/illuminate_councilmember_bomb",
		health_info = { health = 60, armor_min = 0, armor_max = 0 },
		homing_info = { start_velocity = 0, max_velocity = 8, acceleration = 6, height_above_ground = 1.0 },
		explosive_info = { blast_power = 40, center_power = 40 },
	}
	SETTINGS_BY_PATH["characters/illuminate_apprentice/illuminate_apprentice_bomb"] = wrap_protected(ORB_APP_RAW)
	SETTINGS_BY_PATH["characters/illuminate_illusionist/illuminate_councilmember_bomb"] = wrap_protected(ORB_CM_RAW)

	-- K18 运行期假引擎桩（晚到定义，同步验证 install_elite_hooks 补装与幂等）
	local K18_QCM_LOG = {}
	local orig_qcm_k18 = EntityAux.queue_command_master
	EntityAux.queue_command_master = function(u, comp, cmd, arg, ...)
		K18_QCM_LOG[#K18_QCM_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
		if orig_qcm_k18 then
			return orig_qcm_k18(u, comp, cmd, arg, ...)
		end
	end

	local K18_ANIM_LOG = {}
	EntityStateMachine = {
		change_state = function(unit, ctx, next_st, params)
			assert(next_st ~= nil, "Attempting to set nil state")
			assert(ctx.state.new_state == nil, "Setting multiple states in one frame")
			if next_st == ctx.state.current_state then return end
			ctx.state.new_state = next_st
			ctx.state.new_state_params = params
		end,
		animation_event = function(unit, ev)
			K18_ANIM_LOG[#K18_ANIM_LOG + 1] = { u = unit, ev = ev }
		end,
	}

	Unit.has_node = function(u, name)
		return type(u) == "table" and (u._no_spawner ~= true) and name == "j_spawner"
	end
	Unit.node = function(u, name)
		return name == "j_spawner" and 7 or 0
	end
	Unit.has_data = function(u, k)
		if type(u) == "table" and u._surface_properties == false and k == "surface_properties" then
			return false
		end
		return true
	end
	local orig_unit_wp_k18 = Unit.world_position
	Unit.world_position = function(u, node)
		if type(u) == "table" and node == 7 and type(u._spawner_pos) == "table" then
			return { x = u._spawner_pos.x, y = u._spawner_pos.y, z = u._spawner_pos.z or 0 }
		end
		return orig_unit_wp_k18(u, node)
	end

	-- E117 猎犬冲锋状态机桩（忠实还原 cyborg_dog_states.lua:467-472）
	local DOG_THROW_ERR = false
	CyborgDogStateAttack = { name = "CyborgDogStateAttack" }
	CyborgDogStateRush = {
		name = "CyborgDogStateRush",
		update = function(unit, ctx, dt, comp, full_update)
			if DOG_THROW_ERR then
				error("simulated dog rush error")
			end
			local st = ctx.state
			local ei = ctx.settings.enemy_info
			if st.hit_obstacle then
				EntityAux.queue_command_master(unit, "status", "add_status", ei.rush_hit_obstacle_stun_effect)
			end
			return "dog_ok"
		end,
	}

	-- E120 IFV 瘫痪状态机桩（忠实还原 cyborg_ifv_states.lua:201-230）
	local IFV_ORIG_ENTER_CALLS = 0
	CyborgIfvStateConstitution = {
		name = "CyborgIfvStateConstitution",
		on_enter = function(unit, ctx, prev_state, params, comp)
			IFV_ORIG_ENTER_CALLS = IFV_ORIG_ENTER_CALLS + 1
		end,
		update = function(unit, ctx, dt, comp, full_update)
			return "ifv_cons_ok"
		end,
		on_exit = function(unit, ctx, next_state, comp)
		end,
	}

	-- E121 光能三脚架状态机与射线回调桩（忠实还原 enemy_utility.lua:345-359 & illuminate_tripod_states.lua:310-419）
	IlluminateTripodStateWander = { name = "IlluminateTripodStateWander" }
	IlluminateTripodStateAttack = { name = "IlluminateTripodStateAttack" }
	IlluminateTripodStateWounded = { name = "IlluminateTripodStateWounded" }
	IlluminateTripodStateStunned = { name = "IlluminateTripodStateStunned" }
	IlluminateTripodStateDead = { name = "IlluminateTripodStateDead" }

	EnemyUtility = {
		group_teleport_check_callback = function(ctx)
			local st = ctx.state
			return function(hit, pos, dist, norm, actor)
				-- 原版漏洞：hit=false 时未清 waiting_for_teleport_raycast！
				if hit then
					st.can_teleport = true
					st.waiting_for_teleport_raycast = false
				end
			end
		end,
	}

	IlluminateTripodStateTeleport = {
		name = "IlluminateTripodStateTeleport",
		update = function(unit, ctx, dt, comp)
			local st = ctx.state
			local ei = ctx.settings.enemy_info
			if st.waiting_for_teleport_raycast then return end
			if st.is_teleporting and st.has_landed then
				-- 原版 L324-329 浮点严格不等：< rec 与 > rec（== rec 时卡死）
				if st.teleport_recovery_timer < ei.teleport_recovery then
					st.teleport_recovery_timer = st.teleport_recovery_timer + dt
				elseif st.teleport_recovery_timer > ei.teleport_recovery then
					st.is_teleporting = false
					EntityStateMachine.change_state(unit, ctx, IlluminateTripodStateAttack, nil)
				end
			end
		end,
		on_exit = function(unit, ctx, next_state, comp)
			-- 原版 L413-419 漏恢复 constant_movement / shield / 标记
			ctx.state.wanted_speed = ctx.settings.enemy_info.movement_speed
		end,
	}

	local RAYCAST_MODE = "ok" -- "ok" | "miss" | "bad_z" | "no_surface"
	local RAYCAST_CALLS = 0
	Actor = {
		unit = function(a) return a and a._unit or nil end,
	}
	PhysicsWorld = {
		immediate_raycast = function(pw, from, dir, dist, mode, k, filter)
			RAYCAST_CALLS = RAYCAST_CALLS + 1
			assert(filter == "enemy_ground_check", "must use enemy_ground_check collision_filter")
			if RAYCAST_MODE == "miss" then
				return false
			elseif RAYCAST_MODE == "bad_z" then
				return true, { x = from.x, y = from.y, z = 2.5 }, 47.5, { x = 0, y = 0, z = 1 }, { _unit = { _alive = true } }
			elseif RAYCAST_MODE == "no_surface" then
				return true, { x = from.x, y = from.y, z = 0.0 }, 50.0, { x = 0, y = 0, z = 1 }, { _unit = { _alive = true, _surface_properties = false } }
			end
			return true, { x = from.x, y = from.y, z = 0.0 }, 50.0, { x = 0, y = 0, z = 1 }, { _unit = { _alive = true } }
		end,
	}
	local FAKE_PW = { _pw = true }
	World.physics_world = function(w) return FAKE_PW end
	GAME_STATE.world_proxy = {
		get_world = function() return GAME_STATE.world end,
		get_physics_world = function() return FAKE_PW end,
	}

	-- E123 幻术师 / 议会成员 Shoot 状态机桩（忠实还原 illuminate_illusionist(_assassinate)_states.lua）
	local ORB_SPAWN_LOG = {}
	local fake_orb_spawner = {
		spawn_entity = function(self, path, pos)
			local orb = { _alive = true, _path = path, _pos = pos, _orb_idx = #ORB_SPAWN_LOG + 1 }
			ORB_SPAWN_LOG[#ORB_SPAWN_LOG + 1] = { path = path, pos = pos, orb = orb }
			return orb
		end,
	}
	IlluminateIllusionistStateAttack = { name = "IlluminateIllusionistStateAttack" }
	IlluminateIllusionistStateDead = { name = "IlluminateIllusionistStateDead" }
	IlluminateIllusionistStateShoot = {
		name = "IlluminateIllusionistStateShoot",
		update = function(unit, ctx, dt, comp)
			local st = ctx.state
			local ei = ctx.settings.enemy_info
			if st.health_state and st.health_state.is_dead then
				EntityStateMachine.change_state(unit, ctx, IlluminateIllusionistStateDead, nil)
				return
			end
			if st.ground_found then
				local gp = st.ground_position
				local orb = comp.entity_spawner:spawn_entity(ei.shoot_unit, { x = gp.x, y = gp.y, z = (gp.z or 0) + 1.0 })
				EntityAux.queue_command_master(orb, "homing", "set_target_unit", st.target_unit)
				EntityAux.queue_command_master(orb, "explosive", "arm")
				EntityStateMachine.change_state(unit, ctx, IlluminateIllusionistStateAttack, nil)
				return
			elseif st.checked_for_ground then
				EntityStateMachine.change_state(unit, ctx, IlluminateIllusionistStateAttack, nil)
				return
			end
		end,
	}
	IlluminateIllusionistAssassinateStateAttack = { name = "IlluminateIllusionistAssassinateStateAttack" }
	IlluminateIllusionistAssassinateStateDead = { name = "IlluminateIllusionistAssassinateStateDead" }
	IlluminateIllusionistAssassinateStateShoot = {
		name = "IlluminateIllusionistAssassinateStateShoot",
		update = function(unit, ctx, dt, comp)
			local st = ctx.state
			local ei = ctx.settings.enemy_info
			if st.health_state and st.health_state.is_dead then
				EntityStateMachine.change_state(unit, ctx, IlluminateIllusionistAssassinateStateDead, nil)
				return
			end
			if st.ground_found then
				local gp = st.ground_position
				local orb = comp.entity_spawner:spawn_entity(ei.shoot_unit, { x = gp.x, y = gp.y, z = (gp.z or 0) + 1.0 })
				EntityAux.queue_command_master(orb, "homing", "set_target_unit", st.target_unit)
				EntityAux.queue_command_master(orb, "explosive", "arm")
				EntityStateMachine.change_state(unit, ctx, IlluminateIllusionistAssassinateStateAttack, nil)
				return
			end
		end,
	}

	-- 7.0 晚到补装 + 幂等 + INFO 日志 + 与 better_gear.lua 0 重叠验证
	local log_before_e = #LOGS
	set_mods({})
	B.reset_session(false)
	step_world(0.05)
	step_world(0.05) -- 第二次验证幂等不重复挂
	check(CyborgDogStateRush._hb_ctl_elite_dog_rush == true
		and CyborgIfvStateConstitution._hb_ctl_elite_ifv_cons == true
		and EnemyUtility._hb_ctl_elite_eu_gtcb == true
		and IlluminateTripodStateTeleport._hb_ctl_elite_tripod_tp == true
		and IlluminateIllusionistStateShoot._hb_ctl_elite_ill_shoot == true
		and IlluminateIllusionistAssassinateStateShoot._hb_ctl_elite_ill_ass_shoot == true,
		"E-hook: all 6 K18 runtime hooks late-installed idempotently")
	local k18_hook_logs = 0
	for i = log_before_e + 1, #LOGS do
		local m = tostring(LOGS[i].msg)
		if m:find("k18_", 1, true) then k18_hook_logs = k18_hook_logs + 1 end
	end
	check(k18_hook_logs == 6, "E-hook: each of 6 K18 hooks logged INFO exactly once, got " .. tostring(k18_hook_logs))

	-- K18 全开时，k18 贡献层字段与 better_gear.lua 7 个敌军字段 0 重叠，且绝不碰 explosive_info
	set_mods({
		k18_charge_cd = 0.25, k18_charge_dur = 2.0, k18_charge_nostun_on = true,
		k18_impaler_n = 8, k18_impaler_cd = 0.3,
		k18_obelisk_len = 2.0, k18_obelisk_cd = 0.3,
		k18_ifv_cd = 4, k18_ifv_mult = 3, k18_ifv_downed_on = true,
		k18_tripod_tp_on = true, k18_tripod_tp_cd = 4,
		k18_hulk_noshield_on = true,
		k18_orb_speed = 2.5, k18_orb_hp = 3.0, k18_orb_salvo = 3,
	})
	local k18_probe_layer = { all = {}, names = {}, units = {} }
	local k18_contrib = C._enemy_layer_contribs and C._enemy_layer_contribs["k18"] or nil
	check(type(k18_contrib) == "function", "E-layer: k18 enemy layer contributor registered")
	k18_contrib(k18_probe_layer)
	local overlap_bg, bad_unit, touched_exp = false, false, false
	local orb_allow = {
		["characters/illuminate_apprentice/illuminate_apprentice_bomb"] = true,
		["characters/illuminate_illusionist/illuminate_illusionist_bomb"] = true,
		["characters/illuminate_illusionist/illuminate_councilmember_bomb"] = true,
	}
	for fk in pairs(k18_probe_layer.all) do
		if C.BETTER_GEAR_ENEMY_FIELDS[fk] then overlap_bg = true end
		if fk:find("explosive_info", 1, true) then touched_exp = true end
	end
	for _, ops in pairs(k18_probe_layer.names) do
		for fk in pairs(ops) do
			if C.BETTER_GEAR_ENEMY_FIELDS[fk] then overlap_bg = true end
			if fk:find("explosive_info", 1, true) then touched_exp = true end
		end
	end
	for upath, ops in pairs(k18_probe_layer.units) do
		if not orb_allow[upath] then bad_unit = true end
		for fk in pairs(ops) do
			if fk ~= "health_info.health" and C.BETTER_GEAR_ENEMY_FIELDS[fk] then overlap_bg = true end
			if fk:find("explosive_info", 1, true) then touched_exp = true end
		end
	end
	check(not overlap_bg and not bad_unit, "E-layer: K18 full-on has ZERO overlap with better_gear.lua enemy fields (units limited to 3 *_bomb orbs)")
	check(not touched_exp, "E-layer: K18 full-on NEVER touches explosive_info")
	set_mods({})
	step_world(0.05)

	-- ------------------------------------------------------------------------
	-- 7.1 E117 冲锋怪强化（坦克/巨兽/猎犬冷却与时长 + K16 合并单钳 + 撞墙免晕含猎犬）
	-- ------------------------------------------------------------------------
	do
	set_mods({ k18_charge_cd = 0.5, k18_charge_dur = 2.0, k18_charge_nostun_on = true })
	step_world(0.05)
	local tk_ei = SETTINGS_BY_PATH["characters/bug_tank/bug_tank"].enemy_info
	local tkh_ei = SETTINGS_BY_PATH["characters/bug_tank/bug_tank_heavy"].enemy_info
	local dog_ei = SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"].enemy_info
	check(approx(tk_ei.rush_cooldown, 3.0) and approx(tkh_ei.rush_cooldown, 3.0) and approx(dog_ei.rush_cooldown, 0.5),
		"E117 cd=0.5: bug_tank(3.0), bug_tank_heavy(3.0), cyborg_dog(0.5)")
	check(approx(tk_ei.rush_time, 12.0) and approx(tkh_ei.rush_time, 12.0) and approx(dog_ei.rush_time, 12.0),
		"E117 dur=2.0: all 3 chargers rush_time=12.0")
	check(approx(tk_ei.rush_hit_obstacle_time, 0.1) and approx(tkh_ei.rush_hit_obstacle_time, 0.1),
		"E117 nostun: tank & behemoth rush_hit_obstacle_time=0.1")
	check(dog_ei.rush_hit_obstacle_stun_effect == "dog_hit_obstacle_stun",
		"E117 nostun: cyborg_dog rush_hit_obstacle_stun_effect NEVER set to nil")

	-- 与 K16 E104 冷却相乘且只钳一次 >= 0.25：cyborg_dog 1.0 * 0.5 (K16) * 0.25 (K18) = 0.125 -> 钳 0.25；tank 6.0 * 0.5 * 0.25 = 0.75
	set_mods({ k16_cd = 0.5, k18_charge_cd = 0.25, k18_charge_nostun_on = true })
	step_world(0.05)
	check(approx(dog_ei.rush_cooldown, 0.25) and approx(tk_ei.rush_cooldown, 0.75),
		"E117 + K16 E104: dog clamped once to 0.25, tank=0.75, got "
		.. tostring(dog_ei.rush_cooldown) .. "/" .. tostring(tk_ei.rush_cooldown))

	-- 猎犬撞墙免晕运行期：开时拦截 add_status("dog_hit_obstacle_stun")、清 hit_obstacle、播 charge_abort 并切 CyborgDogStateAttack
	local u_dog = { _alive = true, _path = "characters/cyborg_dog/cyborg_dog_01", _owned = true }
	local dog_ctx = {
		state = { hit_obstacle = true, new_state = nil, health_state = { is_dead = false } },
		settings = SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"],
	}
	K18_QCM_LOG = {}
	K18_ANIM_LOG = {}
	local qcm_before_dog = EntityAux.queue_command_master
	local dog_ret = CyborgDogStateRush.update(u_dog, dog_ctx, 0.05, {}, true)
	check(dog_ret == "dog_ok" and #K18_QCM_LOG == 0 and dog_ctx.state.hit_obstacle == nil
		and dog_ctx.state.new_state == CyborgDogStateAttack
		and #K18_ANIM_LOG == 1 and K18_ANIM_LOG[1].ev == "charge_abort"
		and EntityAux.queue_command_master == qcm_before_dog,
		"E117 dog nostun ON: suppresses dog_hit_obstacle_stun, clears hit_obstacle, plays charge_abort, changes to Attack, restores QCM")

	-- 异常安全：即使 orig_upd 抛错，EntityAux.queue_command_master 仍完整恢复
	DOG_THROW_ERR = true
	local ok_dog_err = pcall(CyborgDogStateRush.update, u_dog, dog_ctx, 0.05, {}, true)
	DOG_THROW_ERR = false
	check(not ok_dog_err and EntityAux.queue_command_master == qcm_before_dog,
		"E117 dog nostun pcall safety: restores EntityAux.queue_command_master even on error")

	-- 开关关闭：表全部放回原值，且猎犬撞墙晕正常透传
	set_mods({})
	step_world(0.05)
	check(approx(tk_ei.rush_cooldown, 6.0) and approx(tk_ei.rush_time, 6.0) and approx(tk_ei.rush_hit_obstacle_time, 1.5)
		and approx(tkh_ei.rush_cooldown, 6.0) and approx(tkh_ei.rush_hit_obstacle_time, 1.5)
		and approx(dog_ei.rush_cooldown, 1.0) and approx(dog_ei.rush_time, 6.0),
		"E117 OFF: all 3 chargers restored to exact original values")
	local dog_ctx2 = {
		state = { hit_obstacle = true, new_state = nil, health_state = { is_dead = false } },
		settings = SETTINGS_BY_PATH["characters/cyborg_dog/cyborg_dog_01"],
	}
	K18_QCM_LOG = {}
	CyborgDogStateRush.update(u_dog, dog_ctx2, 0.05, {}, true)
	check(#K18_QCM_LOG == 1 and K18_QCM_LOG[1].cmd == "add_status" and K18_QCM_LOG[1].arg == "dog_hit_obstacle_stun"
		and dog_ctx2.state.new_state == nil,
		"E117 dog nostun OFF: vanilla dog_hit_obstacle_stun passes through normally")
	end

	-- ------------------------------------------------------------------------
	-- 7.2 E118 穿刺虫（触手整数 3~8、下潜冷却与 K16 合并单钳 >= 0.25、关掉放回）
	-- ------------------------------------------------------------------------
	do
	local imp_ei = SETTINGS_BY_PATH["characters/bug_impaler/bug_impaler"].enemy_info
	set_mods({ k18_impaler_n = 7, k18_impaler_cd = 0.5 })
	step_world(0.05)
	check(imp_ei.burrow_num_tentacles == 7 and approx(imp_ei.burrow_cooldown, 0.5),
		"E118: burrow_num_tentacles=7, burrow_cooldown=0.5, got " .. tostring(imp_ei.burrow_num_tentacles) .. "/" .. tostring(imp_ei.burrow_cooldown))

	-- 超界钳 <= 8 + 与 K16 E104 冷却合并（1.0 * 0.5 * 0.3 = 0.15 -> 钳 0.25）
	set_mods({ k18_impaler_n = 12, k18_impaler_cd = 0.3, k16_cd = 0.5 })
	step_world(0.05)
	check(imp_ei.burrow_num_tentacles == 8 and approx(imp_ei.burrow_cooldown, 0.25),
		"E118 clamp + K16: tentacles clamped at 8, burrow_cooldown clamped once at 0.25, got "
		.. tostring(imp_ei.burrow_num_tentacles) .. "/" .. tostring(imp_ei.burrow_cooldown))

	set_mods({})
	step_world(0.05)
	check(imp_ei.burrow_num_tentacles == 3 and approx(imp_ei.burrow_cooldown, 1.0),
		"E118 OFF: restored to 3 tentacles & 1.0s cooldown")
	end

	-- ------------------------------------------------------------------------
	-- 7.3 E119 光能方尖碑（墙长倍率 <= 80 整数、冷却与 K16 合并 >= 0.25、关掉放回）
	-- ------------------------------------------------------------------------
	do
	local ob_ei = SETTINGS_BY_PATH["characters/illuminate_obelisk/illuminate_obelisk"].enemy_info
	set_mods({ k18_obelisk_len = 1.75, k18_obelisk_cd = 0.5, k16_cd = 0.5 })
	step_world(0.05)
	check(ob_ei.shield_wall_max_length == 70 and approx(ob_ei.shield_wall_cooldown, 1.0),
		"E119 + K16: wall_len=40*1.75=70, cd=4*0.5*0.5=1.0, got "
		.. tostring(ob_ei.shield_wall_max_length) .. "/" .. tostring(ob_ei.shield_wall_cooldown))

	set_mods({ k18_obelisk_len = 2.0, k18_obelisk_cd = 0.3 })
	step_world(0.05)
	check(ob_ei.shield_wall_max_length == 80 and approx(ob_ei.shield_wall_cooldown, 1.2),
		"E119 max: wall_len=80 (uint16-safe), cd=1.2")

	set_mods({})
	step_world(0.05)
	check(approx(ob_ei.shield_wall_max_length, 40.0) and approx(ob_ei.shield_wall_cooldown, 4.0),
		"E119 OFF: restored to 40.0 & 4.0")
	end

	-- ------------------------------------------------------------------------
	-- 7.4 E120 生化人 IFV（卸兵间隔/数量表层 + K16 合并 + 断履带瘫痪继续卸兵与上限守卫）
	-- ------------------------------------------------------------------------
	do
	local ifv_ei = SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"].enemy_info
	set_mods({ k18_ifv_cd = 5, k18_ifv_mult = 2, k16_cd = 0.5 })
	step_world(0.05)
	check(approx(ifv_ei.spawn_group_cooldown, 2.5) and ifv_ei.spawn_amount == 6,
		"E120 + K16: spawn_group_cooldown=5*0.5=2.5, spawn_amount=3*2=6, got "
		.. tostring(ifv_ei.spawn_group_cooldown) .. "/" .. tostring(ifv_ei.spawn_amount))

	-- 瘫痪继续卸兵：每次进瘫痪最多卸 spawn_amount 只，走 j_spawner，绝不强切状态，严守同屏上限
	clear_entities()
	local IFV_SPAWNS = {}
	local ifv_comp = {
		entity_manager = fake_em,
		encounter_manager = {
			spawn_enemy = function(self, path, pos, rot, cb, params)
				IFV_SPAWNS[#IFV_SPAWNS + 1] = { path = path, pos = pos, params = params }
			end,
		},
	}
	local u_ifv = spawn_enemy({ path = "characters/cyborg_ifv/cyborg_ifv", owned = true, go_id = 1001, x = 20, y = 20 })
	u_ifv._spawner_pos = { x = 18, y = 20, z = 0 }
	local ifv_ctx = {
		state = { new_state = nil, health_state = { is_dead = false, is_downed = true } },
		settings = SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"],
	}

	-- 开关关闭时不卸兵
	set_mods({ k18_ifv_downed_on = false })
	step_world(0.05)
	CyborgIfvStateConstitution.on_enter(u_ifv, ifv_ctx, nil, nil, ifv_comp)
	for _ = 1, 5 do CyborgIfvStateConstitution.update(u_ifv, ifv_ctx, 0.5, ifv_comp, true) end
	check(#IFV_SPAWNS == 0, "E120 downed OFF: spawns 0 troops in Constitution state")

	-- 开关开启（mult=2 -> spawn_amount=6，先刷 3 个验证间隔与位置，再刷到 6 个封顶停止）
	set_mods({ k18_ifv_mult = 2, k18_ifv_downed_on = true })
	step_world(0.05)
	CyborgIfvStateConstitution.on_enter(u_ifv, ifv_ctx, nil, nil, ifv_comp)
	for _ = 1, 20 do
		CyborgIfvStateConstitution.update(u_ifv, ifv_ctx, 0.6, ifv_comp, true)
	end
	check(#IFV_SPAWNS == 6 and ifv_ctx.state.new_state == nil
		and IFV_SPAWNS[1].path == "characters/cyborg_patrol/cyborg_patrol"
		and approx(IFV_SPAWNS[1].pos.x, 18) and IFV_SPAWNS[1].params and IFV_SPAWNS[1].params.spawn_event == "ifv",
		"E120 downed ON: spawns exact spawn_amount(6) from j_spawner with spawn_event='ifv' & no state transition, got " .. tostring(#IFV_SPAWNS))

	-- 同屏上限守卫（16 只怪满编时 0 刷出）+ 非本机主端绝不刷
	IFV_SPAWNS = {}
	CyborgIfvStateConstitution.on_exit(u_ifv, ifv_ctx, nil, ifv_comp)
	CyborgIfvStateConstitution.on_enter(u_ifv, ifv_ctx, nil, nil, ifv_comp)
	for i = 1, 16 do
		spawn_enemy({ path = "characters/bug_warrior/bug_warrior", owned = true, go_id = 1010 + i })
	end
	for _ = 1, 6 do CyborgIfvStateConstitution.update(u_ifv, ifv_ctx, 0.6, ifv_comp, true) end
	check(#IFV_SPAWNS == 0, "E120 downed cap: stops spawning when live enemies >= MAX_NUM_ALLOWED_ENEMIES")

	clear_entities()
	local u_ifv_rem = spawn_enemy({ path = "characters/cyborg_ifv/cyborg_ifv", owned = false, go_id = 1002 })
	u_ifv_rem._spawner_pos = { x = 5, y = 5, z = 0 }
	local ifv_rem_ctx = {
		state = { new_state = nil, health_state = { is_dead = false, is_downed = true } },
		settings = SETTINGS_BY_PATH["characters/cyborg_ifv/cyborg_ifv"],
	}
	for _ = 1, 6 do CyborgIfvStateConstitution.update(u_ifv_rem, ifv_rem_ctx, 0.6, ifv_comp, true) end
	check(#IFV_SPAWNS == 0, "E120 downed remote: non-owned IFV never spawns from this machine")

	set_mods({})
	step_world(0.05)
	check(approx(ifv_ei.spawn_group_cooldown, 15.0) and ifv_ei.spawn_amount == 3,
		"E120 OFF: restored spawn_group_cooldown=15.0 & spawn_amount=3")
	end

	-- ------------------------------------------------------------------------
	-- 7.5 E121 光能三脚架群体瞬移（原版双漏洞修补 + 0.5s 超时 + 浮点边界 + 定时触发与编队联动）
	-- ------------------------------------------------------------------------
	do
	-- (a) 漏洞修补 1：EnemyUtility.group_teleport_check_callback 射线未命中时清 waiting_for_teleport_raycast
	local tp_ctx_miss = { state = { waiting_for_teleport_raycast = true, can_teleport = true } }
	local cb_miss = EnemyUtility.group_teleport_check_callback(tp_ctx_miss)
	cb_miss(false)
	check(tp_ctx_miss.state.waiting_for_teleport_raycast == false and tp_ctx_miss.state.can_teleport == false,
		"E121 bugfix #1: raycast miss clears waiting_for_teleport_raycast & can_teleport")

	-- (b) 旧三脚架回调兜底：waiting_for_teleport_raycast 超过 0.5s 自动清掉不卡死
	local tp_ctx_old = {
		state = { waiting_for_teleport_raycast = true, can_teleport = true },
		settings = SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"],
	}
	IlluminateTripodStateTeleport.update({ _alive = true }, tp_ctx_old, 0.3, {})
	check(tp_ctx_old.state.waiting_for_teleport_raycast == true, "E121 raycast wait timeout: still waiting at 0.3s")
	IlluminateTripodStateTeleport.update({ _alive = true }, tp_ctx_old, 0.25, {})
	check(tp_ctx_old.state.waiting_for_teleport_raycast == false and tp_ctx_old.state.can_teleport == false,
		"E121 raycast wait timeout: cleared cleanly after 0.55s")

	-- (c) 浮点边界兜底：teleport_recovery_timer == teleport_recovery 时也能干净退出回 Attack
	local tp_ctx_eq = {
		state = {
			is_teleporting = true,
			has_landed = true,
			teleport_recovery_timer = 1.0, -- 恰好等于 teleport_recovery(1.0)
			new_state = nil,
		},
		settings = SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"],
	}
	IlluminateTripodStateTeleport.update({ _alive = true }, tp_ctx_eq, 0.05, {})
	check(tp_ctx_eq.state.is_teleporting == false and tp_ctx_eq.state.new_state == IlluminateTripodStateAttack,
		"E121 float-equality guard: timer == teleport_recovery exits cleanly to Attack")

	-- (d) 漏洞修补 2：on_exit 被打断（非死亡）时恢复 constant_movement=false、shield=true、dodge=false 并清全部瞬移标记
	local u_tp_ex = { _alive = true, _comps = { shield = true, health = true, navmesh_mover = true } }
	local tp_ctx_ex = {
		state = {
			is_teleporting = true,
			is_charging_teleport = true,
			has_landed = true,
			has_moved = true,
			waiting_for_teleport_raycast = true,
			can_teleport = true,
			health_state = { is_dead = false, is_dodging = false },
		},
		settings = SETTINGS_BY_PATH["characters/illuminate_tripod/illuminate_tripod"],
	}
	K18_QCM_LOG = {}
	IlluminateTripodStateTeleport.on_exit(u_tp_ex, tp_ctx_ex, IlluminateTripodStateStunned, {})
	local saw_cm, saw_sh, saw_dg = false, false, false
	for i = 1, #K18_QCM_LOG do
		local e = K18_QCM_LOG[i]
		if e.comp == "navmesh_mover" and e.cmd == "constant_movement" and e.arg == false then saw_cm = true end
		if e.comp == "shield" and e.cmd == "set_shield_activated" and e.arg == true then saw_sh = true end
		if e.comp == "health" and e.cmd == "dodge" and e.arg == false then saw_dg = true end
	end
	check(saw_cm and saw_sh and saw_dg
		and tp_ctx_ex.state.is_teleporting == false and tp_ctx_ex.state.is_charging_teleport == false
		and tp_ctx_ex.state.has_landed == false and tp_ctx_ex.state.has_moved == false
		and tp_ctx_ex.state.waiting_for_teleport_raycast == false,
		"E121 bugfix #2: interrupted on_exit restores constant_movement, shield, dodge & resets flags")

	-- 切到 Dead 态不发护盾/移速恢复命令
	K18_QCM_LOG = {}
	tp_ctx_ex.state.health_state.is_dead = true
	IlluminateTripodStateTeleport.on_exit(u_tp_ex, tp_ctx_ex, IlluminateTripodStateDead, {})
	check(#K18_QCM_LOG == 0, "E121 on_exit to Dead: skips mover/shield restore commands")

	-- (e) 定时群体瞬移触发器：>15m、本机主端、非巡逻、有地面 -> 给队长及同机编队队员发 teleport_group；<=15m/无地面/客机/未警戒巡逻不触发
	clear_entities()
	GAME_STATE.players = {}
	local u_tp_pl = { _alive = true, _owned = true, x = 0, y = 0, z = 0, _comps = { character = true, health = true } }
	SLAVE_HEALTH[u_tp_pl] = { state = { is_dead = false } }
	GAME_STATE.players[1] = {
		player_go = {
			exists = function() return true end,
			owned = function() return true end,
			get = function(_, k) if k == "avatar_unit" then return u_tp_pl end end,
		},
	}

	local u_tp_far, _, _, es_far = spawn_enemy({ path = "characters/illuminate_tripod/illuminate_tripod", owned = true, go_id = 1101, x = 25, y = 0 })
	local u_tp_mate, _, _, es_mate = spawn_enemy({ path = "characters/illuminate_tripod/illuminate_tripod_elite", owned = true, go_id = 1102, x = 27, y = 2 })
	local u_tp_rem, _, _, es_rem = spawn_enemy({ path = "characters/illuminate_tripod/illuminate_tripod", owned = false, go_id = 1103, x = 26, y = -2 })
	local u_tp_near, _, _, es_near = spawn_enemy({ path = "characters/illuminate_tripod/illuminate_tripod", owned = true, go_id = 1104, x = 10, y = 0 })
	local u_tp_patrol, _, _, es_pat = spawn_enemy({ path = "characters/illuminate_tripod/illuminate_tripod", owned = true, go_id = 1105, x = 30, y = 0 })

	es_far.current_state = IlluminateTripodStateAttack
	es_far.target_unit = u_tp_pl
	es_far.health_state = SLAVE_HEALTH[u_tp_far].state
	es_far.group_entities = { u_tp_far, u_tp_mate, u_tp_rem }

	es_mate.current_state = IlluminateTripodStateWounded
	es_mate.target_unit = u_tp_pl
	es_mate.health_state = SLAVE_HEALTH[u_tp_mate].state

	es_rem.current_state = IlluminateTripodStateAttack
	es_rem.target_unit = u_tp_pl
	es_rem.health_state = SLAVE_HEALTH[u_tp_rem].state

	es_near.current_state = IlluminateTripodStateAttack
	es_near.target_unit = u_tp_pl
	es_near.health_state = SLAVE_HEALTH[u_tp_near].state

	es_pat.current_state = IlluminateTripodStateWander
	es_pat.patroling = true
	es_pat.target_unit = nil
	es_pat.health_state = SLAVE_HEALTH[u_tp_patrol].state

	-- 射线找不到地面（miss / bad_z / no_surface）时绝不乱传
	set_mods({ k18_tripod_tp_on = true, k18_tripod_tp_cd = 6 })
	for _, bad_mode in ipairs({ "miss", "bad_z", "no_surface" }) do
		RAYCAST_MODE = bad_mode
		K18_QCM_LOG = {}
		C._k18_tripod_tp_cd = {}
		step_world(0.25)
		check(#K18_QCM_LOG == 0, "E121 ground check (" .. bad_mode .. "): refuses unsafe landing spot")
	end

	-- 正常地面：far(>15m) + 同机 elite mate 同时触发 teleport_group；rem(远端)、near(10m)、patrol(未警戒) 不触发
	RAYCAST_MODE = "ok"
	K18_QCM_LOG = {}
	C._k18_tripod_tp_cd = {}
	C._k17_rand_override = function() return 0.5 end -- rad = 6 + 3 = 9m
	step_world(0.25)
	C._k17_rand_override = nil
	local tp_sent = {}
	local tp_dists_ok = true
	for i = 1, #K18_QCM_LOG do
		local e = K18_QCM_LOG[i]
		if e.comp == "enemy" and e.cmd == "teleport_group" then
			tp_sent[e.u] = e.arg
			local d = math.sqrt((e.arg.x or 0) ^ 2 + (e.arg.y or 0) ^ 2)
			if e.u == u_tp_far and (d < 5.9 or d > 12.1) then tp_dists_ok = false end
		end
	end
	check(tp_sent[u_tp_far] ~= nil and tp_sent[u_tp_mate] ~= nil
		and tp_sent[u_tp_rem] == nil and tp_sent[u_tp_near] == nil and tp_sent[u_tp_patrol] == nil and tp_dists_ok,
		"E121 trigger: fires teleport_group for local >15m leader & local elite squadmate (6~12m from player), skips remote/near/unalerted")

	-- 6s 冷却内不重复发；过 6s 后再次触发
	K18_QCM_LOG = {}
	step_world(2.0)
	check(#K18_QCM_LOG == 0, "E121 cooldown: does not re-trigger within 6s")
	step_world(4.5)
	check(#K18_QCM_LOG >= 1, "E121 cooldown: re-triggers cleanly after 6s")

	-- 关闭开关清冷却缓存
	set_mods({ k18_tripod_tp_on = false })
	step_world(0.25)
	check(next(C._k18_tripod_tp_cd) == nil, "E121 OFF: clears per-unit teleport cooldown table")
	end

	-- ------------------------------------------------------------------------
	-- 7.6 E122 巨型生化人弃盾前压（shield_players_within_angle=-1、不动 damage_zones、关掉放回 60）
	-- ------------------------------------------------------------------------
	do
	local hulk_cfg = SETTINGS_BY_PATH["characters/cyborg_hulk/cyborg_hulk"]
	local z0_dis = hulk_cfg.damage_zones[1].disabled
	local z1_dis = hulk_cfg.damage_zones[2].disabled
	set_mods({ k18_hulk_noshield_on = true })
	step_world(0.05)
	check(hulk_cfg.enemy_info.shield_players_within_angle == -1
		and hulk_cfg.damage_zones[1].disabled == z0_dis and hulk_cfg.damage_zones[2].disabled == z1_dis,
		"E122 ON: cyborg_hulk shield_players_within_angle=-1 and damage_zones untouched")

	set_mods({})
	step_world(0.05)
	check(hulk_cfg.enemy_info.shield_players_within_angle == 60,
		"E122 OFF: cyborg_hulk shield_players_within_angle restored to 60")
	end

	-- ------------------------------------------------------------------------
	-- 7.7 E123 追踪混乱球（3 球单位表速/血、不动 explosive_info、start_velocity=0 保持 0、普通与刺杀齐射 1/2/3）
	-- ------------------------------------------------------------------------
	do
	set_mods({ k18_orb_speed = 2.0, k18_orb_hp = 2.5, k18_orb_salvo = 1 })
	step_world(0.05)
	check(approx(ORB_RAW.homing_info.max_velocity, 16) and approx(ORB_RAW.homing_info.acceleration, 12)
		and ORB_RAW.homing_info.start_velocity == 0 and ORB_RAW.health_info.health == 150
		and ORB_RAW.explosive_info.blast_power == 40 and ORB_RAW.explosive_info.center_power == 40,
		"E123 illusionist_bomb: speed x2 (16/12, start=0 kept), hp x2.5 (150), explosive_info untouched")
	check(approx(ORB_APP_RAW.homing_info.max_velocity, 24) and approx(ORB_APP_RAW.homing_info.acceleration, 6)
		and approx(ORB_APP_RAW.homing_info.start_velocity, 16) and ORB_APP_RAW.health_info.health == 150
		and ORB_APP_RAW.explosive_info.blast_power == 40,
		"E123 apprentice_bomb: speed x2 (24/6/start=16), hp x2.5 (150), explosive_info untouched")
	check(approx(ORB_CM_RAW.homing_info.max_velocity, 16) and approx(ORB_CM_RAW.homing_info.acceleration, 12)
		and ORB_CM_RAW.homing_info.start_velocity == 0 and ORB_CM_RAW.health_info.health == 150
		and ORB_CM_RAW.explosive_info.blast_power == 40,
		"E123 councilmember_bomb: speed x2 (16/12, start=0 kept), hp x2.5 (150), explosive_info untouched")

	-- 齐射 1 / 2 / 3（普通幻术师 + 刺杀议会成员两条状态机都测）
	local u_ill = { _alive = true, x = 0, y = 0, z = 0 }
	local u_tgt = { _alive = true, x = 10, y = 0, z = 0 }
	local ill_comp = { entity_spawner = fake_orb_spawner }
	local function make_ill_ctx(shoot_unit, ground_found, dead)
		return {
			state = {
				ground_found = ground_found,
				checked_for_ground = not ground_found,
				ground_position = ground_found and { x = 3, y = 0, z = 0 } or nil,
				target_unit = u_tgt,
				new_state = nil,
				health_state = { is_dead = dead == true },
			},
			settings = { enemy_info = { shoot_unit = shoot_unit } },
		}
	end

	-- salvo=1：仅原版 1 颗
	ORB_SPAWN_LOG = {}; K18_QCM_LOG = {}
	IlluminateIllusionistStateShoot.update(u_ill, make_ill_ctx("characters/illuminate_illusionist/illuminate_illusionist_bomb", true, false), 0.05, ill_comp)
	check(#ORB_SPAWN_LOG == 1, "E123 salvo=1: spawns exact vanilla 1 orb")

	-- salvo=2：原版 1 颗 + 补发 1 颗（偏 +10°，y > 0，带 set_target_unit + arm + set_velocity）
	set_mods({ k18_orb_speed = 2.0, k18_orb_hp = 2.5, k18_orb_salvo = 2 })
	step_world(0.05)
	ORB_SPAWN_LOG = {}; K18_QCM_LOG = {}
	IlluminateIllusionistStateShoot.update(u_ill, make_ill_ctx("characters/illuminate_illusionist/illuminate_illusionist_bomb", true, false), 0.05, ill_comp)
	local extra_arm, extra_tgt, extra_vel = false, false, false
	if #ORB_SPAWN_LOG == 2 then
		local o2 = ORB_SPAWN_LOG[2].orb
		for i = 1, #K18_QCM_LOG do
			local e = K18_QCM_LOG[i]
			if e.u == o2 and e.comp == "homing" and e.cmd == "set_target_unit" and e.arg == u_tgt then extra_tgt = true end
			if e.u == o2 and e.comp == "explosive" and e.cmd == "arm" then extra_arm = true end
			if e.u == o2 and e.comp == "homing" and e.cmd == "set_velocity" and type(e.arg) == "table" and (e.arg.y or 0) > 0 then extra_vel = true end
		end
	end
	check(#ORB_SPAWN_LOG == 2 and (ORB_SPAWN_LOG[2].pos.y or 0) > 0 and extra_tgt and extra_arm and extra_vel,
		"E123 salvo=2 (Illusionist): spawns 2 orbs total with +10deg offset, set_target_unit, arm & lateral velocity, got " .. tostring(#ORB_SPAWN_LOG))

	-- salvo=3：刺杀议会成员状态机 -> 原版 1 颗 + 左右 ±10° 共 3 颗
	set_mods({ k18_orb_salvo = 3 })
	step_world(0.05)
	ORB_SPAWN_LOG = {}; K18_QCM_LOG = {}
	IlluminateIllusionistAssassinateStateShoot.update(u_ill, make_ill_ctx("characters/illuminate_illusionist/illuminate_councilmember_bomb", true, false), 0.05, ill_comp)
	check(#ORB_SPAWN_LOG == 3 and (ORB_SPAWN_LOG[2].pos.y or 0) < 0 and (ORB_SPAWN_LOG[3].pos.y or 0) > 0
		and ORB_SPAWN_LOG[2].path == "characters/illuminate_illusionist/illuminate_councilmember_bomb",
		"E123 salvo=3 (CouncilMember Assassinate): spawns 3 orbs total (-10deg / 0 / +10deg), got " .. tostring(#ORB_SPAWN_LOG))

	-- 未找到地面或已死亡 -> 0 颗补发
	ORB_SPAWN_LOG = {}
	IlluminateIllusionistStateShoot.update(u_ill, make_ill_ctx("characters/illuminate_illusionist/illuminate_illusionist_bomb", false, false), 0.05, ill_comp)
	IlluminateIllusionistStateShoot.update(u_ill, make_ill_ctx("characters/illuminate_illusionist/illuminate_illusionist_bomb", true, true), 0.05, ill_comp)
	check(#ORB_SPAWN_LOG == 0, "E123 salvo abort: no ground or dead spawns 0 orbs")

	-- 关闭开关 + PLAY_BLOCKED + B.reset_session 完整放回所有 K18 值与缓存
	set_mods({
		k18_charge_cd = 0.5, k18_charge_dur = 2.0, k18_charge_nostun_on = true,
		k18_impaler_n = 8, k18_impaler_cd = 0.3,
		k18_obelisk_len = 2.0, k18_obelisk_cd = 0.3,
		k18_ifv_cd = 4, k18_ifv_mult = 3, k18_ifv_downed_on = true,
		k18_tripod_tp_on = true, k18_tripod_tp_cd = 4,
		k18_hulk_noshield_on = true,
		k18_orb_speed = 2.0, k18_orb_hp = 2.0, k18_orb_salvo = 3,
	})
	step_world(0.25)
	C._k18_tripod_tp_cd[u_ill] = { t = SIM_TIME }
	PLAY_BLOCKED = true
	step_world(0.25)
	check(approx(ORB_RAW.homing_info.max_velocity, 8) and approx(ORB_RAW.homing_info.acceleration, 6)
		and ORB_RAW.health_info.health == 60
		and approx(ORB_APP_RAW.homing_info.start_velocity, 8) and ORB_APP_RAW.health_info.health == 60
		and approx(ORB_CM_RAW.homing_info.max_velocity, 8) and ORB_CM_RAW.health_info.health == 60
		and SETTINGS_BY_PATH["characters/cyborg_hulk/cyborg_hulk"].enemy_info.shield_players_within_angle == 60
		and next(C._k18_tripod_tp_cd) == nil,
		"E-AutoStop: PLAY_BLOCKED restores all K18 tables & clears K18 caches immediately")
	PLAY_BLOCKED = false

	C._k18_tripod_tp_cd[u_ill] = { t = SIM_TIME }
	B.reset_session(true)
	check(next(C._k18_tripod_tp_cd) == nil, "E-Reset: B.reset_session clears C._k18_tripod_tp_cd (pitfall #20)")
	set_mods({})
	step_world(0.05)
	end
end

print(string.format("HELLBOX_ENEMY_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
