-- 离线回归测试：
-- 1. 「出击槽位拆分」与「更好的战备平衡」彻底解耦（四象限验证 + 房间门禁拦截 + 原版 100% 还原）
-- 2. 「阵地核心（perk_fortress_core）」：
--    - 移速加成/减益精确为 +10% (×1.10) / -10% (×0.90)
--    - 守卫 / 升旗 / 保护火箭 / 保护有血量阵地目标 / 装甲列车 / 撤离信标触发（含客机端判定）
--    - 人质/幸存者护送（objective_escort）与摧毁类敌方目标（objective_destroy_object）严禁触发
--    - 关闭开关与跨局清理零残留
--
-- 用法：luajit tools/better_gear_split_check.lua

local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

local function approx(a, b, eps)
	eps = eps or 1e-4
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= eps
end

-- ---------------------------------------------------------------------------
-- 1. 引擎最小桩（匹配真实 Helldivers API）
-- ---------------------------------------------------------------------------
local _now = 100.0
Application = {
	time_since_launch = function() return _now end,
	build = function() return "release" end,
}

Vector3 = setmetatable({}, {
	__call = function(_, x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end,
})
function Vector3.distance_squared(a, b)
	local dx = (a.x or 0) - (b.x or 0)
	local dy = (a.y or 0) - (b.y or 0)
	local dz = (a.z or 0) - (b.z or 0)
	return dx * dx + dy * dy + dz * dz
end
function Vector3.distance(a, b) return math.sqrt(Vector3.distance_squared(a, b)) end
function Vector3.length(v) return math.sqrt((v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2) end

local _units = {}
local function make_unit(id, x, y, comps, settings_path)
	local u = {
		_id = id,
		_alive = true,
		_pos = Vector3(x or 0, y or 0, 0),
		_comps = comps or {},
		_data = { settings_path = settings_path or "" },
	}
	_units[u] = true
	return u
end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive == true end,
	world_position = function(u) return u._pos end,
	local_position = function(u) return u._pos end,
	get_data = function(u, k) return u._data and u._data[k] end,
	set_data = function(u, k, v) u._data = u._data or {}; u._data[k] = v end,
}

EntityAux = {
	has_component = function(u, name)
		return type(u) == "table" and type(u._comps) == "table" and u._comps[name] ~= nil
	end,
	state = function(u, name)
		return type(u) == "table" and type(u._comps) == "table" and u._comps[name] or nil
	end,
	state_master = function(u, name)
		return type(u) == "table" and type(u._comps) == "table" and u._comps[name] or nil
	end,
	extension = function(u, name)
		return type(u) == "table" and type(u._comps) == "table" and u._comps[name] or nil
	end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
	get_component_property = function() return nil end,
}

-- 可控的玩法开关与房间门禁桩
local _split_live = false
local _split_game = false
local _room_blocked = false
local _cmod_params = {}

HellBoxPlay = {
	is_better_loadout_live = function() return _split_live end,
	is_better_loadout = function() return _split_game end,
}

HellBoxRoomGate = {
	play_blocked = function() return _room_blocked end,
	is_plain_guest = function() return _room_blocked end,
	is_mixed_vanilla = function() return false end,
}

CustomModifiersMod = {
	params = _cmod_params,
	param_on = function(key)
		if HellBoxRoomGate.play_blocked() then
			return false
		end
		return _cmod_params[key] == true
	end,
	param = function(key, def)
		if HellBoxRoomGate.play_blocked() then
			return def
		end
		local v = _cmod_params[key]
		if v == nil then return def end
		return v
	end,
}

-- 模拟原版 LuaSettingsManager（供 better_gear.lua 改表和还原）
local _pistol_tbl = {
	unit_path = "equipment/wep_pistol_01",
	magazine_capacity = 15,
	max_magazines = 6,
	damage = 45,
	range = 18,
}
local _tesla_tbl = {
	unit_path = "equipment/stratagem_tesla_01",
	range = 8,
	cooldown = 2.0,
	health = 1000,
	num_chains = 3,
}
local _unit_settings = {
	["equipment/wep_pistol_01"] = _pistol_tbl,
	["equipment/stratagem_tesla_01"] = _tesla_tbl,
}
LuaSettingsManager = {
	get_settings_by_unit_path = function(_, path) return _unit_settings[path] end,
	get_settings_by_unit = function(_, u) return _unit_settings[u and u._data and u._data.settings_path or ""] end,
	get_settings_by_upgrade_index = function(_, path, idx)
		if idx == 0 then return _unit_settings[path] end
		return nil
	end,
	get_permutated_settings = function(_, path, idx)
		if idx == 0 then return _unit_settings[path] end
		return nil
	end,
	settings_by_name = {
		["equipment/wep_pistol_01"] = _pistol_tbl,
		["equipment/stratagem_tesla_01"] = _tesla_tbl,
	},
}

-- 模拟原版 LocalizationManager（验证 ENHANCED_PERK_DESC 和 weapon_saber 门控）
local _orig_loc = {
	perk_lasersight_d = "VANILLA_LASERSIGHT",
	perk_heavy_armor_d = "VANILLA_HEAVY_ARMOR",
	perk_strong_arm_d = "VANILLA_STRONG_ARM",
	perk_precision_call_in_d = "VANILLA_PRECISION",
	weapon_saber = "VANILLA_SABER",
}
LocalizationManager = {
	string = function(_, key)
		return _orig_loc[key] or key
	end,
}

-- 模拟原版 MenuScreenLoadout & MenuScreenBase & LoadoutSettings
table.clone = table.clone or function(t)
	local o = {}
	for k, v in pairs(t) do o[k] = v end
	return o
end
LoadoutSettings = {
	get_item = function(_, name)
		return { name = name, icon = name }
	end,
}
MenuScreenBase = {
	get_user_inputs = function() return { is_active = false } end,
}
MenuScreenLoadout = {
	draw_menu = function() end,
	handle_input = function() end,
	update_loadout_view = function() end,
	on_exit = function() end,
}

InventoryComponent = {
	set_grenades = function(_, st, n) st.grenades = n end,
	refill_grenades = function(_, st, max_n) st.grenades = max_n end,
	get_max_grenades = function(_, st) return 2 end,
}

WorldManager = {
	update = function() end,
}

local _cur_state_name = "game"
local _cur_game_state = {
	provinggrounds_seed = 0,
	players = {},
	entity_manager = {
		component_name_to_contexts = {},
		components = {},
		get_all_components = function() return {} end,
	},
}
Boot = {
	state_machine = {
		get_current_state_name = function() return _cur_state_name end,
		get_current_state = function() return _cur_game_state end,
	},
}

-- 加载真实总线与模块
assert(loadfile("mod/src/hellbox_bus.lua"))()
assert(loadfile("mod/src/hellbox_controls.lua"))()
assert(loadfile("mod/src/hellbox_controls_weapon.lua"))()
assert(loadfile("mod/src/hellbox_controls_ammo.lua"))()
assert(loadfile("mod/src/better_loadout_menu.lua"))()
assert(loadfile("mod/src/better_perks.lua"))()
assert(loadfile("mod/src/better_gear.lua"))()

local BL = assert(BetterLoadout, "BetterLoadout loaded")
local BP = assert(BetterPerks, "BetterPerks loaded")
local BG = assert(BetterGear, "BetterGear loaded")
local C = assert(HellBoxControls, "HellBoxControls loaded")

-- 触发首次 tick 安装所有 hook
WorldManager:update(1 / 60)

-- ---------------------------------------------------------------------------
-- 2. 测试四象限解耦：分槽 vs 平衡 + 门禁回退
-- ---------------------------------------------------------------------------
-- 2A) 全关 (split=false, balance=false)
_split_live, _split_game = false, false
_cmod_params.better_gear_balance = false
_room_blocked = false
WorldManager:update(1 / 60)

check(BL.is_split_live() == false and BL.is_split_game() == false, "2A: split off")
check(BL.is_balance_live() == false and BL.is_balance_game() == false, "2A: balance off")
check(BG.is_active() == false and BP.is_active() == false, "2A: BetterGear/BetterPerks inactive")
check(BG.applied ~= true, "2A: BetterGear not applied")
check(C._is_better_gear_active() == false, "2A: controls_ammo sees balance off")
check(_pistol_tbl.magazine_capacity == 15 and _tesla_tbl.range == 8, "2A: vanilla stats intact")
check(LocalizationManager:string("perk_lasersight_d") == "VANILLA_LASERSIGHT", "2A: vanilla perk desc intact")
check(LocalizationManager:string("weapon_saber") == "VANILLA_SABER", "2A: weapon_saber loc not hijacked when balance off")

-- 2B) 仅开「出击槽位拆分」 (split=true, balance=false) -> 100% 原版数值、不露平衡新天赋与军刀
_split_live, _split_game = true, true
_cmod_params.better_gear_balance = false
WorldManager:update(1 / 60)

check(BL.is_split_live() == true and BL.is_split_game() == true, "2B: split on")
check(BL.is_balance_live() == false and BL.is_balance_game() == false, "2B: balance strictly off when only split on")
check(BG.is_active() == false and BP.is_active() == false, "2B: BetterGear & BetterPerks strictly inactive when only split on")
check(BG.applied ~= true, "2B: BetterGear.applied stays false when only split on")
check(C._is_better_gear_active() == false, "2B: controls_ammo stays vanilla (2 grenades) when only split on")
check(_pistol_tbl.magazine_capacity == 15 and _pistol_tbl.damage == 45 and _tesla_tbl.range == 8 and _tesla_tbl.num_chains == 3,
	"2B: weapon & turret settings 100% vanilla when only split on")
check(LocalizationManager:string("perk_lasersight_d") == "VANILLA_LASERSIGHT"
	and LocalizationManager:string("perk_heavy_armor_d") == "VANILLA_HEAVY_ARMOR",
	"2B: ENHANCED_PERK_DESC not applied when balance off")
check(LocalizationManager:string("weapon_saber") == "VANILLA_SABER", "2B: weapon_saber loc not hijacked when only split on")
check(#BL.SPLIT_SIDEARMS == 4, "2B: SPLIT_SIDEARMS has 4 vanilla pistols (no saber)")
local has_saber_in_split = false
for _, s in ipairs(BL.SPLIT_SIDEARMS) do
	if s.id == "weapon_saber" then has_saber_in_split = true end
end
check(not has_saber_in_split, "2B: weapon_saber excluded from SPLIT_SIDEARMS")

-- 验证 MenuScreenLoadout 天赋过滤四象限
local function make_mock_loadout_screen()
	local m = {
		is_owned = true,
		enabled = true,
		available_items = {
			perks = {
				groups = {
					{
						name = "g_normal",
						items = {
							{ name = "perk_lasersight" },
							{ name = "perk_heavy_armor" },
						},
					},
					{
						name = "g_split",
						items = {
							{ name = "perk_revolver_sidearm" },
							{ name = "perk_flamepistol_sidearm" },
							{ name = "perk_plasmapistol_sidearm" },
							{ name = "perk_grenade_incendiary" },
							{ name = "perk_grenade_stun" },
							{ name = "perk_grenade_smoke" },
						},
					},
				},
			},
		},
		loadout_menu = {
			{ type = "perks", item = { name = "perk_lasersight" } },
		},
	}
	local go = {
		exists = function() return true end,
		owned = function() return true end,
		get = function(_, k) if k == "index" then return 1 end end,
	}
	local screen = {
		is_proving_ground_trial = false,
		option_menus = { m },
		parent = { players = { { player_go = go, pad_number = 0 } } },
	}
	return screen, m, go
end

local function perk_set(avp)
	local s = {}
	for _, g in ipairs((avp and avp.groups) or {}) do
		for _, it in ipairs((g and g.items) or {}) do
			if type(it) == "table" and it.name then s[it.name] = true end
		end
	end
	return s
end

local scr_so, m_so = make_mock_loadout_screen()
MenuScreenLoadout.handle_input(scr_so, 1 / 60)
local ps_so = perk_set(m_so.available_items.perks)
check(ps_so.perk_lasersight and ps_so.perk_heavy_armor, "2B menu: keeps normal vanilla perks")
check(not ps_so.perk_revolver_sidearm and not ps_so.perk_grenade_incendiary, "2B menu: removes split sidearm/grenade perks")
check(not ps_so.perk_fortress_core and not ps_so.perk_reload_master and not ps_so.perk_mysterious,
	"2B menu: does NOT expose balance EXTRA_PERKS when balance is off")

-- 2C) 仅开「更好的战备平衡」 (split=false, balance=true) -> 平衡生效、新天赋出现、保留原版手枪/手雷天赋
_split_live, _split_game = false, false
_cmod_params.better_gear_balance = true
WorldManager:update(1 / 60)

check(BL.is_split_live() == false and BL.is_balance_live() == true and BL.is_balance_game() == true, "2C: split off, balance on")
check(BG.is_active() == true and BP.is_active() == true, "2C: BetterGear & BetterPerks active")
check(BG.applied == true, "2C: BetterGear.applied becomes true")
check(C._is_better_gear_active() == true, "2C: controls_ammo sees balance on (3-grenade default)")
check(LocalizationManager:string("perk_lasersight_d") ~= "VANILLA_LASERSIGHT"
	and LocalizationManager:string("perk_heavy_armor_d") ~= "VANILLA_HEAVY_ARMOR",
	"2C: ENHANCED_PERK_DESC applied when balance on")
check(LocalizationManager:string("weapon_saber") == "军刀", "2C: weapon_saber loc enabled when balance on")

local scr_bo, m_bo = make_mock_loadout_screen()
MenuScreenLoadout.handle_input(scr_bo, 1 / 60)
local ps_bo = perk_set(m_bo.available_items.perks)
check(ps_bo.perk_revolver_sidearm and ps_bo.perk_grenade_incendiary, "2C menu: keeps vanilla sidearm/grenade perks when split off")
check(ps_bo.perk_fortress_core and ps_bo.perk_reload_master and ps_bo.perk_orbital_authority,
	"2C menu: exposes 6 balance EXTRA_PERKS when balance on")

-- 2D) 两者同开 (split=true, balance=true) -> 分槽移除 6 个 + 平衡追加 6 个
_split_live, _split_game = true, true
_cmod_params.better_gear_balance = true
WorldManager:update(1 / 60)

local scr_both, m_both = make_mock_loadout_screen()
MenuScreenLoadout.handle_input(scr_both, 1 / 60)
local ps_both = perk_set(m_both.available_items.perks)
check(not ps_both.perk_revolver_sidearm and not ps_both.perk_grenade_incendiary, "2D menu: removes split perks")
check(ps_both.perk_fortress_core and ps_both.perk_reload_master and ps_both.perk_scavenger, "2D menu: adds EXTRA_PERKS")

-- 2D2) 两个都关闭后 draw_menu 自动还原原版天赋池并净化新天赋槽位
_split_live, _split_game = false, false
_cmod_params.better_gear_balance = false
m_both.loadout_menu[1].item = { name = "perk_fortress_core" }
MenuScreenLoadout.draw_menu(scr_both, 1 / 60, {}, nil, nil, 300, 400, 1, m_both, {}, scr_both.parent.players[1].player_go)
local ps_rest = perk_set(m_both.available_items.perks)
check(ps_rest.perk_revolver_sidearm and not ps_rest.perk_fortress_core, "2D2 menu: restores vanilla perks when both turned off")
check(m_both.loadout_menu[1].item.name ~= "perk_fortress_core", "2D2 menu: sanitizes extra perk slot back to safe vanilla perk")

-- 2E) 房间门禁拦截（普通房间客机/整局原版锁）-> 必须 100% 自动回退原版数值
_split_live, _split_game = true, true
_cmod_params.better_gear_balance = true
WorldManager:update(1 / 60)
check(BG.applied == true, "2E setup: BetterGear applied before room gate block")
_room_blocked = true
WorldManager:update(1 / 60)
check(BL.is_balance_game() == false and BG.is_active() == false and BP.is_active() == false, "2E: room gate blocks balance")
check(BG.applied == false, "2E: BetterGear automatically restores tables on room gate block")
check(_pistol_tbl.magazine_capacity == 15 and _pistol_tbl.damage == 45 and _tesla_tbl.range == 8 and _tesla_tbl.num_chains == 3,
	"2E: weapon & turret settings 100% restored to vanilla after room gate block")
check(C._is_better_gear_active() == false, "2E: controls_ammo falls back to vanilla on room gate block")

-- 解除门禁并恢复 balance=true，进入阵地核心测试
_room_blocked = false
_cmod_params.better_gear_balance = true
WorldManager:update(1 / 60)
check(BG.applied == true and BP.is_active() == true, "2F: balance re-enables cleanly after unblocking")

-- ---------------------------------------------------------------------------
-- 3. 测试「阵地核心（perk_fortress_core）」：移速 ±10% + 扩展目标触发 + 人质排除
-- ---------------------------------------------------------------------------
local p_mover = { velocity_scale = 1.0 }
local p_health = { is_dead = false, health = 100, max_health = 100 }
local p_unit = make_unit("player1", 0, 0, {
	character = {},
	health = p_health,
	mover = p_mover,
	inventory = { perk = "perk_fortress_core" },
})
p_unit._owned = true

local p_go = {
	_exists = true,
	_owned = true,
	_fields = {
		avatar_unit = p_unit,
		perk = "perk_fortress_core",
		index = 0,
	},
	exists = function(self) return self._exists end,
	owned = function(self) return self._owned end,
	has = function(self, k) return self._fields[k] ~= nil end,
	get = function(self, k) return self._fields[k] end,
}

_cur_game_state.players = { { player_go = p_go } }
BL.get_unit_perk = function(u)
	if u == p_unit then return "perk_fortress_core" end
	return nil
end

local function run_fc_case(groups, pos_x, pos_y, components)
	p_unit._pos = Vector3(pos_x or 0, pos_y or 0, 0)
	_cur_game_state.entity_manager.component_name_to_contexts = groups or {}
	_cur_game_state.entity_manager.components = components or {}
	BP.green_units = {}
	BP.update_fortress_core(_cur_game_state, 1 / 60)
	local fp = BP.fortress_player[p_unit]
	return fp and fp.in_zone == true, p_mover.velocity_scale
end

-- 3A) 空场无绿战备、无阵地目标 -> 范围外：in_zone=false, velocity_scale=0.90 (-10%)
local in_z, vel = run_fc_case({}, 0, 0)
check(in_z == false and approx(vel, 0.90), "3A: outside zone -> in_zone=false, speed=0.90 (-10%), got " .. tostring(in_z) .. "/" .. tostring(vel))
check(approx(BP.get_incoming_defense_mult(p_unit), 1.25), "3A: outside zone incoming defense mult = 1.25")

-- 3B) 己方绿色炮台 20m 内 -> 范围内：in_zone=true, velocity_scale=1.10 (+10%)
local turret_u = make_unit("turret1", 20, 0, { turret = { owner_unit = p_unit, deployed = true } }, "equipment/stratagem_turret_01")
in_z, vel = run_fc_case({
	turret = { master = { [turret_u] = { state = { owner_unit = p_unit, deployed = true } } } },
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3B: within 20m of own turret -> in_zone=true, speed=1.10 (+10%), got " .. tostring(in_z) .. "/" .. tostring(vel))
check(approx(BP.get_incoming_defense_mult(p_unit), 0.75), "3B: inside zone incoming defense mult = 0.75")

-- 3C) 保护火箭 / 防御目标（objective_defend_object, mission_state="pending", activated=true, 25m 内）-> 触发 +10%
local rocket_u = make_unit("rocket1", 25, 0, { health = { is_dead = false } })
local ramp_u = make_unit("ramp1", 25, 0, {})
in_z, vel = run_fc_case({
	objective_defend_object = {
		master = {
			[ramp_u] = {
				state = { mission_state = "pending", activated = true, defend_unit_spawned = true, defend_unit = rocket_u },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3C: active objective_defend_object (protect rocket) within 25m triggers (+10%)")

-- 3C2) 超过 30m（35m）的保护火箭 -> 不触发 (-10%)
in_z, vel = run_fc_case({
	objective_defend_object = {
		master = {
			[ramp_u] = {
				state = { mission_state = "pending", activated = true, defend_unit_spawned = true, defend_unit = rocket_u },
			},
		},
	},
}, -10, 0)
check(in_z == false and approx(vel, 0.90), "3C2: active objective_defend_object at 35m does NOT trigger (-10%)")

-- 3C3) 已完成的保护火箭（mission_state="complete"）3m 内 -> 不触发 (-10%)
in_z, vel = run_fc_case({
	objective_defend_object = {
		master = {
			[ramp_u] = {
				state = { mission_state = "complete", activated = true, defend_unit = rocket_u },
			},
		},
	},
}, 22, 0)
check(in_z == false and approx(vel, 0.90), "3C3: completed objective_defend_object does NOT trigger")

-- 3D) 升旗（objective_hold_object）：主机 percent_done > 0 -> 触发 +10%
local flag_u = make_unit("flag1", 10, 0, {})
in_z, vel = run_fc_case({
	objective_hold_object = {
		master = {
			[flag_u] = {
				state = { mission_state = "pending", percent_done = 0.35, current_stage = { hold_radius = 12 }, num_characters_in_radius = 1 },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3D: active objective_hold_object (flag raising, host) triggers (+10%)")

-- 3D2) 升旗客机端刚进圈（percent_done=0, num_characters_in_radius=0, 玩家在 hold_radius=12 内）-> 触发 +10%
in_z, vel = run_fc_case({
	objective_hold_object = {
		slave = {
			[flag_u] = {
				state = { mission_state = "pending", percent_done = 0, current_stage = { hold_radius = 12 }, num_characters_in_radius = 0 },
			},
		},
	},
}, 4, 0)
check(in_z == true and approx(vel, 1.10), "3D2: objective_hold_object slave inside hold_radius triggers (+10%)")

-- 3D3) 未开始的升旗（percent_done=0, 玩家在 hold_radius 外 25m）-> 不触发
in_z, vel = run_fc_case({
	objective_hold_object = {
		master = {
			[flag_u] = {
				state = { mission_state = "pending", percent_done = 0, current_stage = { hold_radius = 10 }, num_characters_in_radius = 0 },
			},
		},
	},
}, -15, 0)
check(in_z == false and approx(vel, 0.90), "3D3: unstarted objective_hold_object outside hold_radius does NOT trigger")

-- 3E) 守卫点 / 报复防守（objective_fortify_object）：主机 capture_time_left <= 0 -> 触发 +10%
local fort_u = make_unit("fort1", 15, 0, {})
in_z, vel = run_fc_case({
	objective_fortify_object = {
		master = {
			[fort_u] = {
				state = { mission_state = "pending", capture_time_left = 0, capture_radius = 12, current_wave = 2, num_enemies = 5 },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3E: objective_fortify_object master running triggers (+10%)")

-- 3E2) 守卫点客机端（slave 无 mission_state，current_wave=1）-> 触发 +10%
in_z, vel = run_fc_case({
	objective_fortify_object = {
		slave = {
			[fort_u] = {
				state = { current_wave = 1, capture_radius = 12 },
			},
		},
	},
}, 0, 0, { objective_fortify_object = { objective = { state = "pending" } } })
check(in_z == true and approx(vel, 1.10), "3E2: objective_fortify_object slave active wave triggers (+10%)")

-- 3E3) 守卫点客机端已完成（comp.objective.state == "complete"）-> 不触发
in_z, vel = run_fc_case({
	objective_fortify_object = {
		slave = {
			[fort_u] = {
				state = { current_wave = 3, capture_radius = 12 },
			},
		},
	},
}, 10, 0, { objective_fortify_object = { objective = { state = "complete" } } })
check(in_z == false and approx(vel, 0.90), "3E3: completed objective_fortify_object slave does NOT trigger")

-- 3F) 保护有血量目标：objective_interact_object 带 defend_units（抽油/地质勘探）-> 触发 +10%
local drill_u = make_unit("drill1", 12, 0, { health = { is_dead = false } })
local console_u = make_unit("console1", 10, 0, {})
in_z, vel = run_fc_case({
	objective_interact_object = {
		master = {
			[console_u] = {
				state = { mission_state = "pending", defend_units = { drill_u } },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3F: objective_interact_object with active defend_units (oil/geo) triggers (+10%)")

-- 3F2) 保护有血量目标：objective_interact_object 本体带 health 且已启动倒计时 -> 触发 +10%
local silo_u = make_unit("silo1", 18, 0, { health = { is_dead = false } })
in_z, vel = run_fc_case({
	objective_interact_object = {
		master = {
			[silo_u] = {
				state = { mission_state = "pending", event_duration = 45, current_stage = { interact_type = "countdown" } },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3F2: active countdown objective_interact_object with self health triggers (+10%)")

-- 3F3) 未启动的 objective_interact_object（无 defend_units、无交互、无倒计时）-> 不触发
in_z, vel = run_fc_case({
	objective_interact_object = {
		master = {
			[silo_u] = {
				state = { mission_state = "pending", event_duration = 0, current_stage_index = 1, current_stage = { interact_type = "button" } },
			},
		},
	},
}, 15, 0)
check(in_z == false and approx(vel, 0.90), "3F3: unactivated objective_interact_object does NOT trigger")

-- 3G) 护送装甲列车（objective_convoy，原版启用时 enabled==false 且本体带 health）-> 触发 +10%
local train_u = make_unit("train1", 20, 0, { health = { is_dead = false } })
in_z, vel = run_fc_case({
	objective_convoy = {
		master = {
			[train_u] = {
				state = { mission_state = "pending", enabled = false },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3G: active objective_convoy (armored train) triggers (+10%)")

-- 3H) 进行中的撤离信标（extract_beacon, activated=true）-> 触发 +10%
local beacon_u = make_unit("beacon1", 10, 0, {})
in_z, vel = run_fc_case({
	extract_beacon = {
		master = {
			[beacon_u] = {
				state = { activated = true, too_far_away = false },
			},
		},
	},
}, 0, 0)
check(in_z == true and approx(vel, 1.10), "3H: active extract_beacon triggers (+10%)")

-- 3I) 人质/幸存者护送（objective_escort，2m 内）-> 严禁触发！！
local hostage_u = make_unit("hostage1", 2, 0, { health = { is_dead = false } })
local escort_u = make_unit("escort1", 2, 0, { health = { is_dead = false } })
in_z, vel = run_fc_case({
	objective_escort = {
		master = {
			[escort_u] = {
				state = {
					mission_state = "pending",
					activated = true,
					survivors = { hostage_u },
					defend_units = { hostage_u },
				},
			},
		},
	},
}, 0, 0)
check(in_z == false and approx(vel, 0.90), "3I: objective_escort (hostage/survivor escort) MUST NOT trigger!")

-- 3J) 摧毁虫巢/敌方建筑（objective_destroy_object，3m 内）-> 不触发
local nest_u = make_unit("nest1", 3, 0, { health = { is_dead = false } })
in_z, vel = run_fc_case({
	objective_destroy_object = {
		master = {
			[nest_u] = {
				state = { mission_state = "pending", activated = true },
			},
		},
	},
}, 0, 0)
check(in_z == false and approx(vel, 0.90), "3J: objective_destroy_object (enemy nest) MUST NOT trigger!")

-- 3K) restore_fortress_runtime -> mover.velocity_scale 100% 归回 1.0，fortress_player 清空零残留
BP.restore_fortress_runtime(_cur_game_state)
check(approx(p_mover.velocity_scale, 1.0), "3K: restore_fortress_runtime resets velocity_scale to 1.0, got " .. tostring(p_mover.velocity_scale))
check(BP.fortress_player[p_unit] == nil, "3K: restore_fortress_runtime clears fortress_player")

-- 3L) 关闭「更好的战备平衡」后 WorldManager:update 自动还原 velocity_scale=1.0 并清空 fortress_player
in_z, vel = run_fc_case({
	objective_defend_object = {
		master = {
			[ramp_u] = { state = { mission_state = "pending", activated = true, defend_unit = rocket_u } },
		},
	},
}, 0, 0)
check(approx(vel, 1.10), "3L setup: velocity_scale=1.10 before disabling balance")
_cmod_params.better_gear_balance = false
WorldManager:update(1 / 60)
check(approx(p_mover.velocity_scale, 1.0), "3L: disabling better_gear_balance auto-resets velocity_scale to 1.0, got " .. tostring(p_mover.velocity_scale))
check(next(BP.fortress_player) == nil, "3L: disabling better_gear_balance clears fortress_player")

print(string.format("BETTER_GEAR_SPLIT_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
