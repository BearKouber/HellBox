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
check(#BL.SPLIT_SIDEARMS == 5, "2B: SPLIT_SIDEARMS has 5 sidearms (4 pistols + vanilla saber)")
local has_saber_in_split = false
for _, s in ipairs(BL.SPLIT_SIDEARMS) do
	if s.id == "weapon_saber" then has_saber_in_split = true end
end
check(has_saber_in_split, "2B: weapon_saber available in SPLIT_SIDEARMS with vanilla stats")
check(LocalizationManager:string("hb_bl_desc_weapon_saber"):find("原版", 1, true) ~= nil, "2B: weapon_saber shows vanilla desc when balance off")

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

-- 3A) 空场无绿战备、无阵地目标 -> 范围外：in_zone=false, velocity_scale=0.90 (-10%), 自身攻/防 -10%
local in_z, vel = run_fc_case({}, 0, 0)
check(in_z == false and approx(vel, 0.90), "3A: outside zone -> in_zone=false, speed=0.90 (-10%), got " .. tostring(in_z) .. "/" .. tostring(vel))
check(approx(BP.get_incoming_defense_mult(p_unit), 1.10), "3A: outside zone incoming defense mult = 1.10")
local dummy_enemy = make_unit("fc_dummy_e", 5, 0, { health = { is_dead = false }, enemy = {} })
check(approx(BP.compute_outgoing_damage_mult(dummy_enemy, { owner_unit = p_unit }), 0.90), "3A: outside zone outgoing damage mult = 0.90")

-- 3A2) 己方绿色炮台在 30m 外（40m）：玩家不在圈内，但 30m 外防御塔保持原本 100% 伤害与防御（不削减！）
local far_turret_u = make_unit("turret_far", 40, 0, { turret = { owner_unit = p_unit, deployed = true } }, "gameobjects/gameobject_hellpod_minigun_turret")
in_z, vel = run_fc_case({
	turret = { master = { [far_turret_u] = { state = { owner_unit = p_unit, deployed = true } } } },
}, 0, 0)
check(in_z == false and approx(vel, 0.90), "3A2: turret at 40m -> player outside zone")
check(approx(BP.get_incoming_defense_mult(far_turret_u), 1.0), "3A2: turret outside 30m keeps 1.0 incoming defense (not nerfed)")
check(approx(BP.compute_outgoing_damage_mult(dummy_enemy, { attacker_unit = far_turret_u, owner_unit = p_unit }), 1.0),
	"3A2: turret outside 30m keeps 1.0 outgoing damage (not nerfed)")

-- 3B) 己方绿色炮台 20m 内 -> 范围内：in_zone=true, velocity_scale=1.05 (+5%), 自身攻/防 +5%, 防御塔攻/防 +25%
local turret_u = make_unit("turret1", 20, 0, { turret = { owner_unit = p_unit, deployed = true } }, "equipment/stratagem_turret_01")
in_z, vel = run_fc_case({
	turret = { master = { [turret_u] = { state = { owner_unit = p_unit, deployed = true } } } },
}, 0, 0)
check(in_z == true and approx(vel, 1.05), "3B: within 20m of own turret -> in_zone=true, speed=1.05 (+5%), got " .. tostring(in_z) .. "/" .. tostring(vel))
check(approx(BP.get_incoming_defense_mult(p_unit), 0.95), "3B: inside zone incoming defense mult = 0.95")
check(approx(BP.compute_outgoing_damage_mult(dummy_enemy, { owner_unit = p_unit }), 1.05), "3B: inside zone outgoing damage mult = 1.05")
check(approx(BP.get_incoming_defense_mult(turret_u), 0.75)
	and approx(BP.compute_outgoing_damage_mult(dummy_enemy, { attacker_unit = turret_u, owner_unit = p_unit }), 1.25),
	"3B: turret within 30m still gets +25% damage & 25% DR")

-- 3C) 保护火箭 / 防御目标（objective_defend_object, mission_state="pending", activated=true, 25m 内）-> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3C: active objective_defend_object (protect rocket) within 25m triggers (+5%)")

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

-- 3D) 升旗（objective_hold_object）：主机 percent_done > 0 -> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3D: active objective_hold_object (flag raising, host) triggers (+5%)")

-- 3D2) 升旗客机端刚进圈（percent_done=0, num_characters_in_radius=0, 玩家在 hold_radius=12 内）-> 触发 +5%
in_z, vel = run_fc_case({
	objective_hold_object = {
		slave = {
			[flag_u] = {
				state = { mission_state = "pending", percent_done = 0, current_stage = { hold_radius = 12 }, num_characters_in_radius = 0 },
			},
		},
	},
}, 4, 0)
check(in_z == true and approx(vel, 1.05), "3D2: objective_hold_object slave inside hold_radius triggers (+5%)")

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

-- 3E) 守卫点 / 报复防守（objective_fortify_object）：主机 capture_time_left <= 0 -> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3E: objective_fortify_object master running triggers (+5%)")

-- 3E2) 守卫点客机端（slave 无 mission_state，current_wave=1）-> 触发 +5%
in_z, vel = run_fc_case({
	objective_fortify_object = {
		slave = {
			[fort_u] = {
				state = { current_wave = 1, capture_radius = 12 },
			},
		},
	},
}, 0, 0, { objective_fortify_object = { objective = { state = "pending" } } })
check(in_z == true and approx(vel, 1.05), "3E2: objective_fortify_object slave active wave triggers (+5%)")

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

-- 3F) 保护有血量目标：objective_interact_object 带 defend_units（抽油/地质勘探）-> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3F: objective_interact_object with active defend_units (oil/geo) triggers (+5%)")

-- 3F2) 保护有血量目标：objective_interact_object 本体带 health 且已启动倒计时 -> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3F2: active countdown objective_interact_object with self health triggers (+5%)")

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

-- 3G) 护送装甲列车（objective_convoy，原版启用时 enabled==false 且本体带 health）-> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3G: active objective_convoy (armored train) triggers (+5%)")

-- 3H) 进行中的撤离信标（extract_beacon, activated=true）-> 触发 +5%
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
check(in_z == true and approx(vel, 1.05), "3H: active extract_beacon triggers (+5%)")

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
check(approx(vel, 1.05), "3L setup: velocity_scale=1.05 before disabling balance")
_cmod_params.better_gear_balance = false
WorldManager:update(1 / 60)
check(approx(p_mover.velocity_scale, 1.0), "3L: disabling better_gear_balance auto-resets velocity_scale to 1.0, got " .. tostring(p_mover.velocity_scale))
check(next(BP.fortress_player) == nil, "3L: disabling better_gear_balance clears fortress_player")

-- ---------------------------------------------------------------------------
-- 4. 测试太刀挥砍命中所有敌方目标（去重 / 豁免队友 / 浅拷贝 dmg_data / 强臂兼容 / 非太刀不受影响 / 开关还原）
-- ---------------------------------------------------------------------------
do
	Quaternion = Quaternion or {
		forward = function() return Vector3(1, 0, 0) end,
	}
	Vector3.normalize = Vector3.normalize or function(v)
		local l = math.sqrt((v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2)
		if l < 1e-6 then return Vector3(1, 0, 0) end
		return Vector3((v.x or 0) / l, (v.y or 0) / l, (v.z or 0) / l)
	end
	Vector3.dot = Vector3.dot or function(a, b)
		return (a.x or 0)*(b.x or 0) + (a.y or 0)*(b.y or 0) + (a.z or 0)*(b.z or 0)
	end
	Unit.world_rotation = Unit.world_rotation or function() return {} end
	Unit.is_a = Unit.is_a or function(u, path)
		return type(u) == "table" and u._data and u._data.settings_path == path
	end
	Actor = Actor or {
		unit = function(a) return type(a) == "table" and a.unit or nil end,
	}

	local saber_tbl = {
		unit_path = "equipment/wep_saber_01",
		weapon_info = { attributes = { sword = true } },
		melee_info = { power = 250, radius = 1.25, duration = 0.33, center_distance = 1.2 },
	}
	_unit_settings["equipment/wep_saber_01"] = saber_tbl
	LuaSettingsManager.settings_by_name["equipment/wep_saber_01"] = saber_tbl

	local dmg_log = {}
	local zero_first = false
	MeleeComponent = {}
	MeleeComponent.__index = MeleeComponent
	function MeleeComponent:do_damage(dmg_data, origin, hit_unit, hit_pos)
		dmg_log[#dmg_log + 1] = { target = hit_unit, data = dmg_data, power = dmg_data.power }
		if zero_first and #dmg_log == 1 then
			dmg_data.power = 0 -- 模拟首目标护盾/计算覆写 dmg_data
		end
	end
	function MeleeComponent:overlap_callback(ctx_pair, actors)
		local m_unit, m_ctx = unpack(ctx_pair)
		local st = m_ctx.state
		local minfo = st.melee_info
		local origin = Unit.world_position(m_unit, 0)
		local fwd = Quaternion.forward(Unit.world_rotation(m_unit, 0))
		local dmg_data = {
			power = (minfo.power or 50) + (st.extra_melee_power or 0),
			armorpiercing = minfo.armorpiercing,
			owner_unit = st.wielder or m_unit,
			attacker_unit = m_unit,
			damage_type = "melee",
		}
		local best_score, best_u, best_p = math.huge, nil, nil
		for _, actor in ipairs(actors or {}) do
			local hu = Actor.unit(actor)
			if hu and Unit.alive(hu) and hu ~= m_unit and hu ~= st.wielder and EntityAux.has_component(hu, "health") then
				local hp = Unit.world_position(hu, 0)
				if minfo.hit_all then
					self:do_damage(dmg_data, origin, hu, hp)
					st.melee_hit = true
				else
					local dx, dy = hp.x - origin.x, hp.y - origin.y
					local score = math.sqrt(dx * dx + dy * dy)
					if score < best_score then
						best_score, best_u, best_p = score, hu, hp
					end
				end
			end
		end
		if best_u then
			self:do_damage(dmg_data, origin, best_u, best_p)
			st.melee_hit = true
		end
	end

	-- 触发 1s 钩子安装（安装 better_gear 的 hook_saber_sweep 与 better_perks 的 _hb_bp_melee2）
	_cmod_params.better_gear_balance = true
	BG._hook_acc = 2.0
	BP._hook_acc = 2.0
	WorldManager:update(1 / 60)

	check(MeleeComponent._hb_bg_saber_sweep == true, "4A: BetterGear installed MeleeComponent._hb_bg_saber_sweep")
	check(saber_tbl.melee_info.hit_all == true
		and saber_tbl.melee_info.power == 300
		and saber_tbl.melee_info.ignore_armor == nil
		and saber_tbl.melee_info.armorignore == nil
		and saber_tbl.melee_info.armorpiercing == nil,
		"4A: apply_all_tables sets saber power=300 & hit_all=true without ignore_armor/armorpiercing")

	local mc_inst = setmetatable({}, MeleeComponent)
	local w_saber = make_unit("saber1", 0, 0, {}, "equipment/wep_saber_01")
	local w_rifle = make_unit("rifle1", 0, 0, {}, "equipment/wep_assaultrifle_01")
	local e1 = make_unit("enemy1", 1, 0, { health = { is_dead = false }, enemy = {} }, "characters/bug_warrior/bug_warrior")
	local e2 = make_unit("enemy2", 1.5, 0.2, { health = { is_dead = false }, enemy = {} }, "characters/bug_warrior/bug_warrior")
	local e3 = make_unit("enemy3", 1.2, -0.3, { health = { is_dead = false }, enemy = {} }, "characters/bug_warrior/bug_warrior")
	local ally = make_unit("ally1", 1.1, 0.1, { health = { is_dead = false }, character = {} }, "characters/helldiver")

	-- 4B) 太刀挥砍（不带强臂）：威力=300（<=首领 300 护甲，0 伤；<坦克 1000 护甲，0 伤）、命中全部 3 敌+队友各 1 次（含友伤、绝不伤挥刀者本人）、dmg_data 独立浅拷贝
	dmg_log = {}
	zero_first = true
	local st_saber = { wielder = p_unit, melee_info = saber_tbl.melee_info, extra_melee_power = 0, melee_hit = false }
	mc_inst:overlap_callback(
		{ w_saber, { state = st_saber, settings = saber_tbl } },
		{ { unit = p_unit }, { unit = e1 }, { unit = e1 }, { unit = ally }, { unit = ally }, { unit = e2 }, { unit = e3 } }
	)
	zero_first = false
	check(#dmg_log == 4 and dmg_log[1].target == e1 and dmg_log[2].target == ally and dmg_log[3].target == e2 and dmg_log[4].target == e3
		and dmg_log[1].data ~= dmg_log[2].data and dmg_log[2].power == 300 and dmg_log[3].power == 300 and dmg_log[4].power == 300
		and not dmg_log[2].data.ignore_armor and not dmg_log[2].data.armorpiercing
		and math.max(0, dmg_log[3].power - 300) == 0
		and st_saber.melee_hit == true and rawget(mc_inst, "do_damage") == nil,
		"4B: saber without Strong Arm has power=300, hits all 3 enemies + ally once (friendly fire, skips wielder)")

	-- 4C) 太刀仅扫到队友 -> 造成友伤且 melee_hit=true；仅扫到挥刀者本人 -> 0 伤
	dmg_log = {}
	st_saber.melee_hit = false
	mc_inst:overlap_callback({ w_saber, { state = st_saber, settings = saber_tbl } }, { { unit = ally } })
	check(#dmg_log == 1 and dmg_log[1].target == ally and st_saber.melee_hit == true,
		"4C: ally-only saber sweep deals friendly-fire dmg and sets melee_hit=true")
	dmg_log = {}
	st_saber.melee_hit = false
	mc_inst:overlap_callback({ w_saber, { state = st_saber, settings = saber_tbl } }, { { unit = p_unit } })
	check(#dmg_log == 0 and st_saber.melee_hit == false,
		"4C2: self-only saber sweep deals 0 dmg and keeps melee_hit=false")

	-- 4D) 强臂天赋（perk_strong_arm）+ 太刀（模拟远端客机从端 character.extra_melee_power=0）：
	--     仍命中全部 3 敌且威力=300+100=400（对首领 300 甲造 100 伤，对坦克 1000 甲仍为 0 伤），调用后还原从端 extra_melee_power=0
	local prev_get_perk = BL.get_unit_perk
	BL.get_unit_perk = function(u)
		if u == p_unit then return "perk_strong_arm" end
		return nil
	end
	p_unit._comps.character.extra_melee_power = 0
	dmg_log = {}
	local st_saber_sa = { wielder = p_unit, melee_info = saber_tbl.melee_info, extra_melee_power = 0, melee_hit = false }
	mc_inst:overlap_callback(
		{ w_saber, { state = st_saber_sa, settings = saber_tbl } },
		{ { unit = e1 }, { unit = e2 }, { unit = e3 } }
	)
	check(#dmg_log == 3 and dmg_log[1].power == 400 and dmg_log[3].power == 400
		and math.max(0, dmg_log[1].power - 300) == 100
		and math.max(0, dmg_log[1].power - 1000) == 0
		and p_unit._comps.character.extra_melee_power == 0,
		"4D: Strong Arm + Saber (even remote slave emp=0) hits all 3 enemies with power=400 (100 vs Warlord, 0 vs Tank), got n=" .. tostring(#dmg_log) .. " p=" .. tostring(dmg_log[1] and dmg_log[1].power))
	BL.get_unit_perk = prev_get_perk

	-- 4E) 非太刀（步枪枪托，非强臂）：严格保持原版单目标行为
	dmg_log = {}
	local rifle_minfo = { power = 50, radius = 1.0 }
	local st_rifle = { wielder = p_unit, melee_info = rifle_minfo, extra_melee_power = 0, melee_hit = false }
	mc_inst:overlap_callback(
		{ w_rifle, { state = st_rifle, settings = {} } },
		{ { unit = e1 }, { unit = e2 }, { unit = e3 } }
	)
	check(#dmg_log == 1 and rifle_minfo.hit_all == nil, "4E: non-saber melee stays single-target")

	-- 4F) 关闭「更好的战备平衡」：还原 saber_tbl.melee_info 为原版 power=250 / hit_all=nil 且回到单目标
	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
	check(saber_tbl.melee_info.hit_all == nil and saber_tbl.melee_info.power == 250 and saber_tbl.melee_info.ignore_armor == nil,
		"4F: disabling balance restores saber melee_info to vanilla power=250")
	dmg_log = {}
	st_saber.melee_hit = false
	mc_inst:overlap_callback(
		{ w_saber, { state = st_saber, settings = saber_tbl } },
		{ { unit = e1 }, { unit = e2 }, { unit = e3 } }
	)
	check(#dmg_log == 1, "4F: saber reverts to single-target when balance is off")

	-- 4G) 副武器带军刀时，无刺刀主武器与战备支援武器均默认近战瞬切军刀，有刺刀武器保持刺刀不瞬切
	_cmod_params.better_gear_balance = true
	for _ = 1, 3 do WorldManager:update(0.4) end
	local entered_melee_wep = nil
	CharacterStateMelee = {
		name = "CharacterStateMelee",
		on_enter = function(unit, ctx)
			entered_melee_wep = ctx.state.current_weapon
		end,
		on_exit = function() end,
	}
	InventoryComponent = InventoryComponent or {}
	InventoryComponent.is_weapon_wieldable = function() return true end
	BG._hook_smg_quick_saber()
	check(CharacterStateMelee._hb_bg_smg_qsaber == true, "4G: installed quick-saber hook on CharacterStateMelee")

	local w_rumbler = make_unit("rumbler1", 0, 0, {
		melee = { melee_info = { power = 50, bayonet = false } },
		equipment = {},
	}, "equipment/wep_mortar_01")
	local w_bayonet_rifle = make_unit("bayo_rifle", 0, 0, {
		melee = { melee_info = { power = 150, bayonet = true } },
		equipment = {},
	}, "equipment/wep_assaultrifle_01")
	local w_plain_sg = make_unit("sg_plain", 0, 0, {
		melee = { melee_info = { power = 50 } },
		equipment = {},
	}, "equipment/wep_shotgun_01")
	local w_saber_side = make_unit("saber_side", 0, 0, {
		melee = { melee_info = saber_tbl.melee_info },
		equipment = {},
	}, "equipment/wep_saber_01")
	w_saber_side._owned = true
	EntityAux.has_interface = EntityAux.has_interface or function() return false end
	EntityAux.queue_command_master = EntityAux.queue_command_master or function() end
	EntityAux.queue_command_slave = EntityAux.queue_command_slave or function() end

	local inv_q = {
		primary_weapon = w_plain_sg,
		support_weapon = w_rumbler,
		sidearm_weapon = w_saber_side,
		current_weapon = w_rumbler,
		last_weapon = w_rumbler,
	}
	local q_char = make_unit("q_char", 0, 0, {
		health = { is_dead = false, is_downed = false },
		inventory = inv_q,
		character = {},
	}, "characters/helldiver")
	q_char._owned = true
	local q_ctx = { state = { current_weapon = w_rumbler } }

	-- 持战备武器（雷鸣迫击炮，无刺刀）按近战 -> 瞬切军刀，退出自动切回雷鸣
	entered_melee_wep = nil
	CharacterStateMelee.on_enter(q_char, q_ctx, nil, nil, nil)
	check(entered_melee_wep == w_saber_side and inv_q.current_weapon == w_saber_side,
		"4G1: bayonetless support weapon (Rumbler) quick-switches to saber on melee")
	CharacterStateMelee.on_exit(q_char, q_ctx, { name = "CharacterStateIdle" }, nil)
	check(inv_q.current_weapon == w_rumbler and q_ctx.state.current_weapon == w_rumbler,
		"4G2: exits melee and restores support weapon (Rumbler)")

	-- 持有刺刀武器按近战 -> 保持刺刀不瞬切军刀
	inv_q.primary_weapon = w_bayonet_rifle
	inv_q.current_weapon = w_bayonet_rifle
	q_ctx.state.current_weapon = w_bayonet_rifle
	entered_melee_wep = nil
	CharacterStateMelee.on_enter(q_char, q_ctx, nil, nil, nil)
	check(entered_melee_wep == w_bayonet_rifle and inv_q.current_weapon == w_bayonet_rifle,
		"4G3: weapon with bayonet keeps bayonet melee and does not swap to saber")
	CharacterStateMelee.on_exit(q_char, q_ctx, { name = "CharacterStateIdle" }, nil)
end

-- ---------------------------------------------------------------------------
-- 5. 测试阵地核心（perk_fortress_core）：全部 5 种防御塔无限使用、CD 正常、不误伤非防御塔、不污染队友、关模式还原
-- ---------------------------------------------------------------------------
do
	local STRATS = {
		[1] = { id = 1, name = "stratagem_turret", stratagem_type = "defensive", num_uses = 3, cooldown_time = 180 },
		[2] = { id = 2, name = "stratagem_turret_railcannon", stratagem_type = "defensive", num_uses = 3, cooldown_time = 120 },
		[3] = { id = 3, name = "stratagem_turret_grenadelauncher", stratagem_type = "defensive", num_uses = 3, cooldown_time = 120 },
		[4] = { id = 4, name = "stratagem_tesla_tower", stratagem_type = "defensive", num_uses = 3, cooldown_time = 180 },
		[5] = { id = 5, name = "stratagem_mannable_turret", stratagem_type = "defensive", num_uses = 3, cooldown_time = 180 },
		[6] = { id = 6, name = "stratagem_minedrop", stratagem_type = "defensive", num_uses = 5, cooldown_time = 45 },
		[7] = { id = 7, name = "stratagem_barricade", stratagem_type = "defensive", num_uses = 5, cooldown_time = 60 },
		[8] = { id = 8, name = "stratagem_airstrike", stratagem_type = "offensive", num_uses = nil, cooldown_time = 90 },
		[9] = { id = 9, name = "stratagem_mech", stratagem_type = "supply", num_uses = 1, cooldown_time = 0 },
	}
	LoadoutSettings.stratagems = STRATS
	LoadoutSettings.get_upgraded_stratagem = function(id) return STRATS[id] end

	local hud_rebuilds = 0
	_cur_game_state.hud = {
		destroy_all_gui_objects = function() hud_rebuilds = hud_rebuilds + 1 end,
	}

	-- 模拟 InventoryComponent（含 set_protected、set_loadout、throw_stratagem 扣次数+起正常 CD）
	InventoryComponent.set_protected = function(_, tbl, key, val)
		tbl[key] = val
	end
	InventoryComponent.set_loadout = function() end
	InventoryComponent.command_master = function(self, unit, ctx, cmd, strat_id)
		if cmd == "throw_stratagem" and ctx and ctx.state and ctx.state.stratagems then
			for _, s in ipairs(ctx.state.stratagems) do
				if s.id == strat_id and (tonumber(s.cooldown_timer) or 0) <= 0 then
					if type(s.uses_left) == "number" then
						self:set_protected(s, "uses_left", s.uses_left - 1)
					end
					local cd = s.loadout_info and tonumber(s.loadout_info.cooldown_time) or 0
					self:set_protected(s, "cooldown_timer", cd)
					break
				end
			end
		end
	end
	InventoryComponent._hb_bp_prec_dup = nil
	InventoryComponent._hb_bp_prec_cd = nil

	local function make_slots(ids)
		local out = {}
		for _, sid in ipairs(ids) do
			local def = STRATS[sid]
			out[#out + 1] = {
				id = sid,
				upgrade_value = 2,
				cooldown_timer = 0,
				uses_left = def.num_uses,
				loadout_info = def,
			}
		end
		return out
	end

	local fc_m_inv = { stratagems = make_slots({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }) }
	local fc_s_inv = { stratagems = make_slots({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }) }
	local other_inv = { stratagems = make_slots({ 1, 4, 6 }) }

	local fc_u = make_unit("fc_p1", 0, 0, { character = {}, health = { is_dead = false }, mover = { velocity_scale = 1.0 }, inventory = fc_m_inv })
	fc_u._owned = true
	local other_u = make_unit("other_p2", 5, 0, { character = {}, health = { is_dead = false }, mover = { velocity_scale = 1.0 }, inventory = other_inv })
	other_u._owned = true

	local prev_state_fn = EntityAux.state
	local prev_state_master_fn = EntityAux.state_master
	EntityAux.state = function(u, name)
		if u == fc_u and name == "inventory" then return fc_s_inv end
		return prev_state_fn(u, name)
	end
	EntityAux.state_master = function(u, name)
		if u == fc_u and name == "inventory" then return fc_m_inv end
		return prev_state_master_fn(u, name)
	end

	local function make_go(av, idx)
		return {
			exists = function() return true end,
			owned = function() return true end,
			has = function(_, k) return k == "avatar_unit" or k == "index" end,
			get = function(_, k) return k == "avatar_unit" and av or idx end,
		}
	end
	_cur_game_state.players = {
		{ player_go = make_go(fc_u, 0) },
		{ player_go = make_go(other_u, 1) },
	}
	_cur_game_state.entity_manager.components = { inventory = InventoryComponent }
	BL.get_unit_perk = function(u)
		if u == fc_u then return "perk_fortress_core" end
		if u == other_u then return "perk_lasersight" end
		return nil
	end

	-- 开启 balance 并触发 tick 安装 InventoryComponent hooks + 执行 update_fortress_core
	_cmod_params.better_gear_balance = true
	BP._hook_acc = 2.0
	BP._fortress_acc = 1.0
	WorldManager:update(1 / 60)

	-- 5A) 阵地核心玩家全部有限次数的绿色防御战备（5种防御塔 3->6，地雷/铁丝网 5->10）：master + slave 均 ×2 次数，冷却保持原版
	for i = 1, 7 do
		local ms = fc_m_inv.stratagems[i]
		local ss = fc_s_inv.stratagems[i]
		local want_u = STRATS[i].num_uses * 2
		check(ms.uses_left == want_u and ms.loadout_info.num_uses == want_u,
			"5A master: fortress core green slot " .. i .. " (" .. STRATS[i].name .. ") doubled uses to " .. tostring(want_u))
		check(ss.uses_left == want_u and ss.loadout_info.num_uses == want_u,
			"5A slave: fortress core green slot " .. i .. " HUD shows doubled uses " .. tostring(want_u))
		check(ms.loadout_info.cooldown_time == STRATS[i].cooldown_time,
			"5A cd: green slot " .. i .. " keeps vanilla cooldown_time=" .. tostring(STRATS[i].cooldown_time))
	end
	check(hud_rebuilds >= 1, "5A: HUD gui objects refreshed after doubling green stratagem uses")

	-- 5B) 红/蓝战备（如机甲 1 次、空袭 nil）不被误改次数
	check(fc_m_inv.stratagems[8].uses_left == nil and fc_m_inv.stratagems[9].uses_left == 1,
		"5B: red/blue stratagems (airstrike, mech) keep their original uses_left")

	-- 5C) 同局未装备阵地核心的队友 & 全局 LoadoutSettings.stratagems 绝不被污染
	check(other_inv.stratagems[1].uses_left == 3 and other_inv.stratagems[2].uses_left == 3 and other_inv.stratagems[3].uses_left == 5,
		"5C: non-fortress teammate green stratagems still have vanilla 3/3/5 uses")
	check(STRATS[1].num_uses == 3 and STRATS[4].num_uses == 3 and STRATS[5].num_uses == 3 and STRATS[6].num_uses == 5,
		"5C: global LoadoutSettings.stratagems tables untouched")

	-- 5D) 阵地核心玩家扔出防御塔后：uses_left 从 6 扣减为 5（且后续 tick 不会无限回满），cooldown_timer 精确为原版正常 CD（180s / 120s）
	InventoryComponent:command_master(fc_u, { state = fc_m_inv }, "throw_stratagem", 1)
	InventoryComponent:command_master(fc_u, { state = fc_m_inv }, "throw_stratagem", 2)
	BP._fortress_acc = 1.0
	WorldManager:update(1 / 60)
	check(fc_m_inv.stratagems[1].uses_left == 5 and fc_s_inv.stratagems[1].uses_left == 5 and fc_m_inv.stratagems[1].cooldown_timer == 180,
		"5D: throwing minigun turret decrements 6->5 (synced to slave, not refilled on tick) and starts 180s cd, got uses=" .. tostring(fc_m_inv.stratagems[1].uses_left))
	check(fc_m_inv.stratagems[2].uses_left == 5 and fc_m_inv.stratagems[2].cooldown_timer == 120,
		"5D: throwing Mk3 railcannon turret decrements 6->5 and starts normal 120s cooldown, got cd=" .. tostring(fc_m_inv.stratagems[2].cooldown_timer))

	-- 5D2) 非阵地核心队友扔出炮台：正常扣减次数 3 -> 2
	InventoryComponent:command_master(other_u, { state = other_inv }, "throw_stratagem", 1)
	check(other_inv.stratagems[1].uses_left == 2 and other_inv.stratagems[1].cooldown_timer == 180,
		"5D2: non-fortress teammate throwing turret decrements uses 3->2 and starts 180s cd")

	-- 5E) 关闭「更好的战备平衡」后自动还原原版 uses_left（已用过 1 次的 5->2，未用过的 6->3 / 10->5）与 loadout_info
	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
	check(fc_m_inv.stratagems[1].uses_left == 2 and fc_m_inv.stratagems[1].loadout_info == STRATS[1]
		and fc_s_inv.stratagems[1].uses_left == 2 and fc_s_inv.stratagems[1].loadout_info == STRATS[1]
		and fc_m_inv.stratagems[3].uses_left == 3 and fc_m_inv.stratagems[6].uses_left == 5,
		"5E: disabling balance restores green uses_left (5->2 used, 6->3 & 10->5 unused) and vanilla loadout_info on master & slave")

	EntityAux.state = prev_state_fn
	EntityAux.state_master = prev_state_master_fn
end

-- ---------------------------------------------------------------------------
-- 6. 测试「更好的怪物平衡」独立解耦 + 全三族 N12~N15 1+0..1+3 精锐巡逻 + 防卡重甲机制
-- ---------------------------------------------------------------------------
do
	-- 加载 hellbox_controls_spawn.lua 以验证与 SpawnRulesMod / add_spawn_layer_contrib 的复用联动
	assert(loadfile("mod/src/hellbox_controls_spawn.lua"))()

	local cyb_shield_tbl = {
		unit_path = "characters/cyborg_soldier_shield/cyborg_soldier_shield",
		enemy_info = { power = 1.0, attack_range_shoot_max = 10, z_direction = 0.873, movement_speed = 4.5, patrol_speed = 2.0, wounded_movement_speed = 2.0 },
	}
	local ill_obs_tbl = {
		unit_path = "characters/illuminate_observer/illuminate_observer",
		health_info = { health = 50 },
		enemy_info = { movement_speed = 7.0, patrol_speed = 5.0, wounded_movement_speed = 3.0 },
	}
	_unit_settings["characters/cyborg_soldier_shield/cyborg_soldier_shield"] = cyb_shield_tbl
	_unit_settings["characters/illuminate_observer/illuminate_observer"] = ill_obs_tbl
	LuaSettingsManager.settings_by_name["characters/cyborg_soldier_shield/cyborg_soldier_shield"] = cyb_shield_tbl
	LuaSettingsManager.settings_by_name["characters/illuminate_observer/illuminate_observer"] = ill_obs_tbl

	local seen_spawn_units = nil
	local last_qgs_migrate = "unset"
	local last_gsp_radius = nil
	SpawnManager = {
		queue_group_spawn = function(self, pos, group_info, cb_obj, cb_param, setup_info, spawn_delay, migrate_peer)
			last_qgs_migrate = migrate_peer
			return 1
		end,
		get_spawn_points = function(self, pos, radius, group)
			last_gsp_radius = radius
			group.queued_raycasts = { "ring0_center", "ring1_a", "ring1_b", "ring2_outer" }
		end,
	}
	local hulk_wander_called = 0
	EnemyUtility = {
		wander = function(unit, dt, enemy_comp, st, settings)
			hulk_wander_called = hulk_wander_called + 1
		end,
	}
	CyborgHulkStateWander = {
		update = function(unit, context, dt, enemy_comp)
			context.state.wanted_speed = context.settings.enemy_info.movement_speed * 0.5
		end,
	}
	EnemyComponent = EnemyComponent or {}
	EnemyComponent.update_masters = function(self, entities, dt) end

	local seen_max_spawned = nil
	PatrolManager = {
		init_host = function(self, diff, race)
			self.mission_difficulty = diff
			self.mission_enemy = race
			self.max_num_patrol_units = (race == "bugs" and 9) or (race == "cyborgs" and 8) or 6
		end,
		update_host = function() end,
		on_group_done = function(self, group, patrol) end,
		spawn_patrol = function(self, patrol)
			local info = patrol.patrol_settings.group_info
			seen_max_spawned = patrol.patrol_settings.max_spawned
			local g = EnemyGroupSettings[info]
			seen_spawn_units = {}
			for _, u in ipairs(g.units) do
				seen_spawn_units[#seen_spawn_units + 1] = { unit_path = u.unit_path, amount = u.amount }
			end
			return true
		end,
	}
	EnemyGroupSettings = {
		bug_scout_jumping_x3 = { units = { { unit_path = "characters/bug_scout_jumping/bug_scout_jumping", amount = 3 } } },
		cyborg_soldiers_shield_x4 = { units = { { unit_path = "characters/cyborg_soldier_shield/cyborg_soldier_shield", amount = 4 } } },
		cyborg_ifv_scoutgroup = { units = { { unit_path = "characters/cyborg_ifv/cyborg_ifv", amount = 1 } } },
		cyborg_dog_x6 = { units = { { unit_path = "characters/cyborg_dog/cyborg_dog_01", amount = 6 } } },
		illuminate_observer_obsidian_x1 = { units = { { unit_path = "characters/illuminate_observer/illuminate_observer_obsidian", amount = 1 } } },
	}
	GameSettings = { MAX_NUM_ALLOWED_ENEMIES = 16 }
	DifficultySettings = {
		get_mission_type = function(seed) return seed == 999 and "genocide" or "mission" end,
		get_mission_difficulty = function(seed) return seed end,
	}
	local last_ctl_layer = nil
	SpawnRulesMod = {
		set_ctl = function(layer) last_ctl_layer = layer; return true end,
		active = function() return { p = "vanilla" } end,
	}

	-- 重新挂钩 PatrolManager & 注册 spawn_layer_contrib
	BG._hook_acc = 2.0
	_cmod_params.better_gear_balance = true
	_cmod_params.better_enemy_balance = false
	_cur_game_state.is_server = true
	_cur_game_state.is_training = false
	_cur_game_state.generated_level = { seed = 15, mission_type_name = "mission" }
	_cur_game_state.players = {
		{ player_go = { exists = function() return true end } },
		{ player_go = { exists = function() return true end } },
	}
	WorldManager:update(1 / 60)

	-- 6A) 仅开战备平衡、关怪物平衡：敌军表数值、多人移速和巡逻队保持 100% 原版
	check(BG.applied == true and BG.enemy_applied == false, "6A: gear balance on does NOT enable enemy balance")
	check(approx(cyb_shield_tbl.enemy_info.power, 1.0) and ill_obs_tbl.health_info.health == 50,
		"6A: cyborg grenade & illuminate HP remain vanilla when only gear balance is on")
	check(approx(cyb_shield_tbl.enemy_info.movement_speed, 4.5),
		"6A: multiplayer enemy speed remains vanilla when only gear balance is on")

	-- 6B) 仅开怪物平衡、关战备平衡：敌军表数值生效，但全局多人 1.25x 移速已取消（保持原版移速）
	_cmod_params.better_gear_balance = false
	_cmod_params.better_enemy_balance = true
	WorldManager:update(1 / 60)
	check(BG.applied == false and BG.enemy_applied == true, "6B: enemy balance works independently of gear balance")
	check(approx(cyb_shield_tbl.enemy_info.power, 1.5) and cyb_shield_tbl.enemy_info.attack_range_shoot_max == 15
		and approx(cyb_shield_tbl.enemy_info.z_direction, 0.58),
		"6B: cyborg Legionnaire grenade buff applied")
	check(ill_obs_tbl.health_info.health == 63, "6B: illuminate HP +25% applied (50 -> 63), got " .. tostring(ill_obs_tbl.health_info.health))
	check(approx(cyb_shield_tbl.enemy_info.movement_speed, 4.5)
		and approx(cyb_shield_tbl.enemy_info.patrol_speed, 2.0)
		and approx(ill_obs_tbl.enemy_info.movement_speed, 7.0),
		"6B: global 1.25x MP enemy speed is removed (vanilla speed preserved in MP)")

	-- 6C) 全三族 N12~N15 原版上限协同巡逻（95%~97% 普通怪主体 + 3%~5% 互斥稀有精英/重甲 + 触手怪移出普通池）
	local tier_expect = {
		bugs = {
			[12] = { sz_min = 2, sz_max = 3, rare_p = 0.03, allow_heavy = false },
			[13] = { sz_min = 2, sz_max = 4, rare_p = 0.03, allow_heavy = false },
			[14] = { sz_min = 3, sz_max = 4, rare_p = 0.04, allow_heavy = true },
			[15] = { sz_min = 3, sz_max = 4, rare_p = 0.05, allow_heavy = true },
		},
		cyborgs = {
			[12] = { sz_min = 2, sz_max = 3, rare_p = 0.03, allow_heavy = false },
			[13] = { sz_min = 2, sz_max = 4, rare_p = 0.03, allow_heavy = false },
			[14] = { sz_min = 3, sz_max = 4, rare_p = 0.04, allow_heavy = true },
			[15] = { sz_min = 3, sz_max = 4, rare_p = 0.05, allow_heavy = true },
		},
		illuminates = {
			[12] = { sz_min = 2, sz_max = 3, rare_p = 0.03, allow_heavy = false },
			[13] = { sz_min = 2, sz_max = 3, rare_p = 0.03, allow_heavy = false },
			[14] = { sz_min = 2, sz_max = 3, rare_p = 0.04, allow_heavy = true },
			[15] = { sz_min = 2, sz_max = 3, rare_p = 0.05, allow_heavy = true },
		},
	}
	local race_cases = {
		{ race = "bugs", group = "bug_scout_jumping_x3", orig_patrol = 9,
			leaders = { ["characters/bug_warrior/bug_warrior_commander"] = true, ["characters/bug_impaler/bug_impaler"] = true },
			heavy = "characters/bug_tank/bug_tank_heavy" },
		{ race = "cyborgs", group = "cyborg_soldiers_shield_x4", orig_patrol = 8,
			leaders = { ["characters/cyborg_hulk/cyborg_hulk"] = true },
			heavy = "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate" },
		{ race = "illuminates", group = "illuminate_observer_obsidian_x1", orig_patrol = 6,
			leaders = { ["characters/illuminate_illusionist/illuminate_illusionist"] = true },
			heavy = "characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate" },
	}
	-- 校验触手怪（bug_impaler）已移出虫族普通随从池
	do
		local imp_in_pool = false
		for _, p in ipairs(BG.PATROL_ELITE_SPEC.bugs.pool) do
			if p == "characters/bug_impaler/bug_impaler" then imp_in_pool = true end
		end
		check(not imp_in_pool, "6C bugs: bug_impaler is removed from ordinary patrol pool")
	end
	for _, rc in ipairs(race_cases) do
		local spec = BG.PATROL_ELITE_SPEC[rc.race]
		local alarmer_set, pool_set = {}, {}
		for _, p in ipairs(spec.alarmers) do alarmer_set[p] = true end
		for _, p in ipairs(spec.pool) do pool_set[p] = true end
		for diff = 12, 15 do
			local te = tier_expect[rc.race][diff]
			local pm = setmetatable({}, { __index = PatrolManager })
			_cur_game_state.patrol_manager = pm
			_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
			_cur_game_state.generated_level = { seed = diff, mission_type_name = "mission" }
			pm:init_host(diff, rc.race)
			check(pm.max_num_patrol_units == rc.orig_patrol,
				string.format("6C %s N%d: patrol cap stays vanilla %d, got %s", rc.race, diff, rc.orig_patrol, tostring(pm.max_num_patrol_units)))
			local layer = C.build_spawn_layer(_cur_game_state)
			check(layer.cap == 0,
				string.format("6C %s N%d: spawn_layer.cap stays vanilla (0 -> 16), got %s", rc.race, diff, tostring(layer.cap)))
			local seen_sizes = {}
			local rare_hits = 0
			local trials = 400
			for roll = 1, trials do
				BG.clear_match_state()
				seen_spawn_units = nil
				local pat_obj = { patrol_settings = { group_info = rc.group } }
				local ok_sp = pm:spawn_patrol(pat_obj)
				check(ok_sp == true and type(seen_spawn_units) == "table", "6C " .. rc.race .. " N" .. diff .. ": spawn_patrol succeeded")
				local squad_total, got_alarmers, got_heavy, got_leader = 0, 0, 0, 0
				for k = 1, #seen_spawn_units do
					local entry = seen_spawn_units[k]
					local p = entry.unit_path
					local amt = entry.amount or 0
					squad_total = squad_total + amt
					if alarmer_set[p] then
						got_alarmers = got_alarmers + amt
					elseif p == rc.heavy then
						got_heavy = got_heavy + amt
					elseif rc.leaders[p] then
						got_leader = got_leader + amt
					else
						check(pool_set[p] == true,
							string.format("6C %s N%d roll%d: unit %s is in ordinary pool", rc.race, diff, roll, tostring(p)))
					end
				end
				seen_sizes[squad_total] = true
				if got_heavy + got_leader > 0 then
					rare_hits = rare_hits + 1
				end
				local max_a = math.min(spec.alarmer_max, math.max(1, squad_total - 2))
				check(squad_total >= te.sz_min and squad_total <= te.sz_max
					and got_alarmers >= spec.alarmer_min and got_alarmers <= max_a,
					string.format("6C %s N%d: squad=%d(%d~%d) alarmers=%d(%d~%d)", rc.race, diff, squad_total, te.sz_min, te.sz_max, got_alarmers, spec.alarmer_min, max_a))
				-- 单次互斥：单队稀有精英+重甲合计至多 1 只，绝不叠出双稀有
				check((got_leader + got_heavy) <= 1 and got_heavy <= (te.allow_heavy and 1 or 0),
					string.format("6C %s N%d: leader=%d heavy=%d mutually exclusive <=1", rc.race, diff, got_leader, got_heavy))
				check((pat_obj._hb_eb_has_heavy == true) == (got_heavy > 0),
					string.format("6C %s N%d: _hb_eb_has_heavy matches heavy spawn", rc.race, diff))
			end
			-- 统计校验：稀有精英/重甲实际出率落在小概率区间（目标 3%~5%，容忍随机波动 0.5%~11%）
			local rate = rare_hits / trials
			check(rate >= 0.005 and rate <= 0.11,
				string.format("6C %s N%d: rare patrol rate=%.3f (target %.3f) stays low", rc.race, diff, rate, te.rare_p))
			local distinct_sz = 0
			for _ in pairs(seen_sizes) do distinct_sz = distinct_sz + 1 end
			check(distinct_sz >= 2, "6C " .. rc.race .. " N" .. diff .. ": squad size varies randomly across rolls")
			check(#EnemyGroupSettings[rc.group].units == 1,
				"6C " .. rc.race .. " N" .. diff .. ": global EnemyGroupSettings not mutated")
		end
	end

	-- 6D) 防卡重甲：原版 16 上限下警报排队且场上敌军 >= 6（预留 10 空位）时巡逻让路（return false）
	local pm_y = setmetatable({}, { __index = PatrolManager })
	_cur_game_state.patrol_manager = pm_y
	_cur_game_state.generated_level = { seed = 15, mission_type_name = "mission" }
	pm_y:init_host(15, "bugs")
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 16
	local fake_enemies = {}
	for i = 1, 7 do
		fake_enemies[make_unit("fe" .. i, i, 0, {})] = true
	end
	_cur_game_state.entity_manager.get_slave_entities = function(_, comp)
		return comp == "enemy" and fake_enemies or {}
	end
	_cur_game_state.encounter_manager = { selected_waves = { { name = "heavy_wave" } }, active_events = {} }
	seen_spawn_units = nil
	local yielded = pm_y:spawn_patrol({ patrol_settings = { group_info = "bug_scout_jumping_x3" } })
	check(yielded == false and seen_spawn_units == nil, "6D: patrol yields (returns false) during active alert when field enemies >= max(6, cap-10)")

	-- 6E) N11 低难度与非普通任务图(报复关)不抬上限、不加巡逻精锐；关闭怪物平衡 100% 还原
	_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
	_cur_game_state.generated_level = { seed = 11, mission_type_name = "mission" }
	pm_y:init_host(11, "bugs")
	check(C.build_spawn_layer(_cur_game_state).cap == 0 and pm_y.max_num_patrol_units == 9, "6E: N11 stays vanilla")
	_cur_game_state.generated_level = { seed = 999, mission_type_name = "genocide" }
	check(C.build_spawn_layer(_cur_game_state).cap == 0, "6E: genocide map cap untouched")

	-- 6G) 巡逻同刷协同（内环紧刷 + 房主AI归属 + 巨型者巡逻修复 + 同步起步/弹性编队 + 遇敌相互掩护）
	do
		_cmod_params.better_enemy_balance = true
		_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
		_cur_game_state.generated_level = { seed = 15, mission_type_name = "mission" }

		local pm_c = setmetatable({}, { __index = PatrolManager })
		pm_c:init_host(15, "bugs")
		local pat = { patrol_settings = { group_info = "bug_scout_jumping_x3" }, direction = { 1, 0, 0 } }
		check(pm_c:spawn_patrol(pat) == true and pat._hb_eb_enhanced == true,
			"6G: enhanced N15 patrol flagged _hb_eb_enhanced")

		-- 6G-1) SpawnManager: 增强巡逻不迁移客机 + 含重甲用 1.15m / 无重甲用 1.0m + 反转射线队列优先中心与内环
		last_qgs_migrate = "peer_2"
		SpawnManager:queue_group_spawn({ 0, 0, 0 }, {}, pm_c, pat, { spawn_event = "patrol" }, nil, "peer_2")
		check(last_qgs_migrate == nil, "6G-1: enhanced patrol stays host-owned (migrate_peer=nil)")
		local pat_heavy = { _hb_eb_enhanced = true, _hb_eb_has_heavy = true }
		local grp_sp = { callback_param = pat_heavy }
		SpawnManager:get_spawn_points({ 0, 0, 0 }, 1.25, grp_sp)
		check(approx(last_gsp_radius, 1.15) and grp_sp.queued_raycasts[#grp_sp.queued_raycasts] == "ring0_center",
			"6G-1: heavy patrol uses tight radius 1.15 and pops ring0_center first")
		local pat_light = { _hb_eb_enhanced = true, _hb_eb_has_heavy = false }
		local grp_sp14 = { callback_param = pat_light }
		SpawnManager:get_spawn_points({ 0, 0, 0 }, 1.25, grp_sp14)
		check(approx(last_gsp_radius, 1.0) and grp_sp14.queued_raycasts[#grp_sp14.queued_raycasts] == "ring0_center",
			"6G-1: non-heavy patrol uses tight radius 1.0 and pops ring0_center first")

		-- 6G-2) CyborgHulkStateWander.update 巡逻修复：调 EnemyUtility.wander 并保留编队速度
		local hulk_u = make_unit("hulk_patrol", 0, 0, {})
		local hulk_ctx = {
			state = { current_state = CyborgHulkStateWander, patroling = true, target_unit = nil, _hb_cohort_speed = 2.6 },
			settings = { enemy_info = { movement_speed = 3.0 } },
		}
		hulk_wander_called = 0
		CyborgHulkStateWander.update(hulk_u, hulk_ctx, 1 / 60, EnemyComponent)
		check(hulk_wander_called == 1 and approx(hulk_ctx.state.wanted_speed, 2.6),
			"6G-2: CyborgHulkStateWander calls EnemyUtility.wander and honors cohort speed")

		-- 6G-3) 黑暗影者 + 虫族指挥官 + 精英战士 编队协同：同步起步 -> 弹性限速/追赶 -> 遇敌全队联动仇恨
		local stalker_u = make_unit("bug_stalker_1", 10, 0, {})
		local cmdr_u = make_unit("bug_cmdr_1", 0, 0, {})
		local elite_u = make_unit("bug_elite_1", 5, 0, {})
		local ent_map = {
			[stalker_u] = {
				state = { patroling = true, spawn_timer = 0, wanted_speed = 5.0, target_patrol = { 45, 0, 0 }, health_state = { is_dead = false } },
				settings = { enemy_info = { patrol_speed = 5.0, movement_speed = 7.0 } },
			},
			[cmdr_u] = {
				state = { patroling = true, spawn_timer = 0.8, wanted_speed = 2.0, target_patrol = { 45, 0, 0 }, health_state = { is_dead = false } },
				settings = { enemy_info = { patrol_speed = 2.0, movement_speed = 4.0 } },
			},
			[elite_u] = {
				state = { patroling = true, spawn_timer = 0, wanted_speed = 2.2, target_patrol = { 45, 0, 0 }, health_state = { is_dead = false } },
				settings = { enemy_info = { patrol_speed = 2.2, movement_speed = 4.2 } },
			},
		}
		pm_c:on_group_done({ members = { { unit = stalker_u }, { unit = cmdr_u }, { unit = elite_u } } }, pat)

		-- 出场同步等待：指挥官还在 spawn_timer=0.8 时，已就绪的影者与精英暂缓起步（wanted_speed=0）
		EnemyComponent:update_masters(ent_map, 1 / 60)
		check(approx(ent_map[stalker_u].state.wanted_speed, 0) and approx(ent_map[elite_u].state.wanted_speed, 0),
			"6G-3: ready patrol members wait at speed 0 while another member finishes spawning")

		-- 全部出场完毕：影者在质心(5,0)前方 +5m（领跑减速），指挥官在后方 -5m（加速归队并向质心前方靠拢）
		ent_map[cmdr_u].state.spawn_timer = 0
		EnemyComponent:update_masters(ent_map, 1 / 60)
		local base_spd = math.min(5.0, 4.0 * 0.95) -- 3.8
		check(ent_map[stalker_u].state.wanted_speed < base_spd * 0.6,
			"6G-3: fast leading bug_stalker slows down to wait for escorts, got " .. tostring(ent_map[stalker_u].state.wanted_speed))
		check(ent_map[cmdr_u].state.wanted_speed > base_spd and ent_map[cmdr_u].state.wanted_speed <= 4.0,
			"6G-3: lagging commander speeds up (capped at movement_speed) to catch up, got " .. tostring(ent_map[cmdr_u].state.wanted_speed))
		check(ent_map[cmdr_u].state.target_patrol[1] < 20,
			"6G-3: lagging commander steers toward squad centroid rather than 45m waypoint")
		check(approx(ent_map[elite_u].state.wanted_speed, base_spd),
			"6G-3: in-formation elite matches unified squad patrol speed")

		-- 相互掩护：黑暗影者发现可见潜兵 -> 立刻向同队指挥官与精英广播 aggro 并解除巡逻限速
		local player_u = make_unit("helldiver_p1", 18, 0, { enemy_target = { targetable = true } })
		local aggro_sent = {}
		local orig_qcm = EntityAux.queue_command_master
		EntityAux.queue_command_master = function(u, comp, cmd, data)
			if comp == "enemy" and cmd == "aggro" then
				aggro_sent[u] = data
			end
			return orig_qcm(u, comp, cmd, data)
		end
		ent_map[stalker_u].state.target_unit = player_u
		EnemyComponent:update_masters(ent_map, 1 / 60)
		EntityAux.queue_command_master = orig_qcm
		check(aggro_sent[cmdr_u] ~= nil and aggro_sent[cmdr_u].unit == player_u
			and aggro_sent[elite_u] ~= nil and aggro_sent[elite_u].unit == player_u,
			"6G-3: when bug_stalker spots player, commander & elite immediately receive aggro for mutual cover")
		check(ent_map[stalker_u].state._hb_cohort_speed == nil and ent_map[cmdr_u].state._hb_cohort_speed == nil,
			"6G-3: patrol cohort dissolves cleanly on combat engagement")
	end

	-- 6H) N12~N15 正常关卡警报（EncounterSettings）与报复打击（ObjectiveGenocideComponent）波次重做、N1~N11 原版保留、SpawnRulesMod 让路与关闭无损还原
	do
		local function make_van_list(prefix)
			return {
				{ name = prefix .. "_low", cost = 2, difficulty_range = { min = 1, max = 9 }, events = { { groups = { { group = "van_low" } } } } },
				{ name = prefix .. "_overlap", cost = 8, difficulty_range = { min = 8, max = 15 }, events = { { groups = { { group = "van_ov" } } } } },
				{ name = prefix .. "_hi12", cost = 14, difficulty_range = { min = 12, max = 15 }, events = { { groups = { { group = "van_hi" } } } } },
			}
		end
		EncounterSettings = {
			bugs = make_van_list("eb_van_b"),
			cyborgs = make_van_list("eb_van_c"),
			illuminates = make_van_list("eb_van_i"),
		}
		EncounterManager = { init_host = function(self, diff, race) end }
		GenocideGroupSettings = {}
		local gen_groups = {
			bugs = make_van_list("gen_van_b"),
			cyborgs = make_van_list("gen_van_c"),
			illuminates = make_van_list("gen_van_i"),
		}
		ObjectiveGenocideComponent = { update_masters = function(self, entities, dt) end }
		local gen_entities = { [1] = { settings = { objective_info = { groups = gen_groups } } } }

		local sr_cfg = { p = "vanilla", a = "vanilla", g = "vanilla" }
		local orig_sr_active = SpawnRulesMod.active
		SpawnRulesMod.active = function() return sr_cfg end

		_cmod_params.better_enemy_balance = true
		BG._hook_acc = 2.0
		WorldManager:update(1 / 60)

		-- 验证 EncounterSettings 全部三族：保留 low & overlap(max截断为11)，移除 hi12，追加 N12~N15 各 7 波（共 28 波）
		for _, r in ipairs({ "bugs", "cyborgs", "illuminates" }) do
			local list = EncounterSettings[r]
			check(#list == 30, string.format("6H enc %s: 2 vanilla (low+clamped) + 28 reworked waves = 30, got %d", r, #list))
			check(list[1].name:find("_low", 1, true) and list[1].difficulty_range.max == 9, "6H enc " .. r .. ": N1-N9 untouched")
			check(list[2].name:find("_overlap", 1, true) and list[2].difficulty_range.max == 11, "6H enc " .. r .. ": overlapping wave clamped max->11")
			local per_diff = { [12] = 0, [13] = 0, [14] = 0, [15] = 0 }
			for i = 3, #list do
				local w = list[i]
				check(w._hb_eb_wave == true, "6H enc " .. r .. ": wave flagged _hb_eb_wave")
				check(type(w.duration) == "number" and w.duration > 0, "6H enc " .. r .. ": wave.duration is positive number (EncounterManager.update)")
				local ev1 = w.events and w.events[1]
				check(type(ev1) == "table" and type(ev1.distance) == "number" and type(ev1.delay) == "number",
					"6H enc " .. r .. ": event has numeric distance & delay (EncounterManager.add_events)")
				local d = w.difficulty_range.min
				check(d == w.difficulty_range.max and per_diff[d] ~= nil, "6H enc " .. r .. ": single-diff wave in N12..N15")
				per_diff[d] = per_diff[d] + 1
				local wave_units = 0
				for _, ref in ipairs(w.events[1].groups) do
					local g = EnemyGroupSettings[ref.group]
					check(type(g) == "table" and type(g.units) == "table" and #g.units >= 1,
						"6H enc " .. r .. ": group " .. tostring(ref.group) .. " registered in EnemyGroupSettings")
					if type(g) == "table" and type(g.units) == "table" then
						for _, uu in ipairs(g.units) do
							wave_units = wave_units + (uu.amount or 0)
						end
					end
				end
				-- 校验单波总数 <= 8（远低于原版警报上限 12，确保原版全局上限 16 下绝不卡怪或死锁）
				check(wave_units >= 4 and wave_units <= 8,
					string.format("6H enc %s %s: wave total=%d within vanilla-safe [4, 8]", r, tostring(w.name), wave_units))
			end
			check(per_diff[12] == 7 and per_diff[13] == 7 and per_diff[14] == 7 and per_diff[15] == 7,
				string.format("6H enc %s: 7 waves each for N12..N15", r))
		end

		-- 验证 ObjectiveGenocideComponent 报复打击三族表同步接入 + GenocideGroupSettings 注册 + wave_start/limit 完整
		ObjectiveGenocideComponent:update_masters(gen_entities, 1 / 60)
		for _, r in ipairs({ "bugs", "cyborgs", "illuminates" }) do
			local list = gen_groups[r]
			check(#list == 30 and list[2].difficulty_range.max == 11,
				string.format("6H gen %s: 30 waves & overlap clamped to 11, got %d", r, #list))
			local has_ws2, has_lim1 = false, false
			for i = 3, #list do
				local w = list[i]
				if (w.wave_start or 0) >= 2 then has_ws2 = true end
				if w.wave_amount_limit == 1 then has_lim1 = true end
				for _, ref in ipairs(w.events[1].groups) do
					local g = GenocideGroupSettings[ref.group]
					check(type(g) == "table" and type(g.units) == "table" and #g.units >= 1,
						"6H gen " .. r .. ": group " .. tostring(ref.group) .. " registered in GenocideGroupSettings")
				end
			end
			check(has_ws2 and has_lim1, "6H gen " .. r .. ": heavy waves retain wave_start & wave_amount_limit")
		end

		-- 验证 SpawnRulesMod 自定义规则（a="only" / g="only"）时自动让路还原原版
		sr_cfg.a = "only"
		sr_cfg.g = "only"
		EncounterManager:init_host(15, "bugs")
		ObjectiveGenocideComponent:update_masters(gen_entities, 1 / 60)
		check(#EncounterSettings.bugs == 3 and EncounterSettings.bugs[2].difficulty_range.max == 15,
			"6H: SpawnRulesMod a='only' yields and restores EncounterSettings")
		check(#gen_groups.bugs == 3 and gen_groups.bugs[2].difficulty_range.max == 15,
			"6H: SpawnRulesMod g='only' yields and restores Genocide groups")

		-- 重新恢复 vanilla 规则，经 1s hook 周期或 init_host 再次生效，然后关闭 better_enemy_balance 验证 100% 无损还原且无 __hb_eb_g_ 残留
		sr_cfg.a = "vanilla"
		sr_cfg.g = "vanilla"
		BG._hook_acc = 2.0
		WorldManager:update(1 / 60)
		ObjectiveGenocideComponent:update_masters(gen_entities, 1 / 60)
		check(#EncounterSettings.bugs == 30 and #gen_groups.bugs == 30, "6H: re-applies cleanly when SpawnRulesMod returns to vanilla")

		_cmod_params.better_enemy_balance = false
		WorldManager:update(1 / 60)
		for _, r in ipairs({ "bugs", "cyborgs", "illuminates" }) do
			check(#EncounterSettings[r] == 3 and EncounterSettings[r][2].difficulty_range.max == 15,
				"6H restore enc " .. r .. ": restored 3 vanilla waves & original max=15")
			check(#gen_groups[r] == 3 and gen_groups[r][2].difficulty_range.max == 15,
				"6H restore gen " .. r .. ": restored 3 vanilla waves & original max=15")
		end
		local leftover_enc, leftover_gen = 0, 0
		for k in pairs(EnemyGroupSettings) do if tostring(k):sub(1, 10) == "__hb_eb_g_" then leftover_enc = leftover_enc + 1 end end
		for k in pairs(GenocideGroupSettings) do if tostring(k):sub(1, 10) == "__hb_eb_g_" then leftover_gen = leftover_gen + 1 end end
		check(leftover_enc == 0 and leftover_gen == 0,
			string.format("6H restore: zero __hb_eb_g_* leftovers (enc=%d gen=%d)", leftover_enc, leftover_gen))

		SpawnRulesMod.active = orig_sr_active
		_cmod_params.better_enemy_balance = true
		WorldManager:update(1 / 60)
	end

	-- 6I) 工坊自定义 N12~N15 配怪（hb_epacks=）：即便关闭 better_enemy_balance 也能独立驱动巡逻固定+随机池 & 部分难度波次覆写，并无损还原
	do
		_cmod_params.better_enemy_balance = false
		_cmod_params.hb_epacks = "b~3@0,3,7@14:6*2:3/15:6*1+9*2:2~b@15:0,1,0,5*4.2,2,1,9*2+7*1"
		BG._hook_acc = 2.0
		WorldManager:update(1 / 60)

		local pm_ep = setmetatable({}, { __index = PatrolManager })
		_cur_game_state.patrol_manager = pm_ep
		_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
		_cur_game_state.generated_level = { seed = 15, mission_type_name = "mission" }
		pm_ep:init_host(15, "bugs")
		check(pm_ep.max_num_patrol_units == 9 + 15, "6I: custom N15 patrol (+5 extra -> +15 bonus) lifts patrol cap, got " .. tostring(pm_ep.max_num_patrol_units))
		local layer_ep = C.build_spawn_layer(_cur_game_state)
		check(layer_ep.cap == 39, "6I: custom N15 patrol lifts spawn_layer.cap to 39, got " .. tostring(layer_ep.cap))

		seen_spawn_units = nil
		local pat15 = { patrol_settings = { group_info = "bug_scout_jumping_x3" } }
		check(pm_ep:spawn_patrol(pat15) == true and pat15._hb_eb_enhanced == true and pat15._hb_eb_has_heavy == true,
			"6I: custom N15 patrol spawns with cohesion & heavy flag even when better_enemy_balance=false")
		local c_cmd, c_beh, c_rand = 0, 0, 0
		local allowed_pool = {
			["characters/bug_scout/bug_scout"] = true,
			["characters/bug_hls/bug_hls"] = true,
			["characters/bug_impaler/bug_impaler"] = true,
		}
		for i = 2, #seen_spawn_units do
			local u = seen_spawn_units[i]
			if u.unit_path == "characters/bug_warrior/bug_warrior_commander" then c_cmd = c_cmd + u.amount
			elseif u.unit_path == "characters/bug_tank/bug_tank_heavy" then c_beh = c_beh + u.amount
			elseif allowed_pool[u.unit_path] then c_rand = c_rand + u.amount end
		end
		check(c_cmd == 1 and c_beh == 2 and c_rand == 2,
			string.format("6I: custom N15 patrol has 1 cmd + 2 beh + 2 rand from pool (got %d/%d/%d)", c_cmd, c_beh, c_rand))

		-- 验证仅覆写 bugs N15 波次：N1~N11 原样、N12~N14 克隆保留、N15 换成 2 条自定义波次
		local has_ep_15, has_van_14, has_van_15 = 0, 0, 0
		for _, w in ipairs(EncounterSettings.bugs) do
			if w._hb_ep_wave and w.difficulty_range.min == 15 then
				has_ep_15 = has_ep_15 + 1
				local ev1 = w.events and w.events[1]
				check(type(w.duration) == "number" and w.duration > 0 and type(ev1) == "table"
					and type(ev1.distance) == "number" and type(ev1.delay) == "number",
					"6I: custom ep wave has numeric duration/distance/delay")
				local g = EnemyGroupSettings[w.events[1].groups[1].group]
				check(type(g) == "table" and #g.units >= 1, "6I: custom wave group registered in EnemyGroupSettings")
			elseif not w._hb_ep_wave and w.difficulty_range.min == 14 and w.difficulty_range.max == 14 then
				has_van_14 = has_van_14 + 1
			elseif not w._hb_ep_wave and w.difficulty_range.max >= 15 then
				has_van_15 = has_van_15 + 1
			end
		end
		check(has_ep_15 == 2 and has_van_14 >= 1 and has_van_15 == 0,
			string.format("6I: partial N15 wave override works (ep15=%d van14=%d van15=%d)", has_ep_15, has_van_14, has_van_15))

		-- 清空 hb_epacks 后无损还原且零 __hb_ep_g_ 残留
		_cmod_params.hb_epacks = ""
		BG._hook_acc = 2.0
		WorldManager:update(1 / 60)
		check(#EncounterSettings.bugs == 3 and EncounterSettings.bugs[2].difficulty_range.max == 15,
			"6I: clearing hb_epacks restores vanilla EncounterSettings")
		local ep_left = 0
		for k in pairs(EnemyGroupSettings) do if tostring(k):sub(1, 10) == "__hb_ep_g_" then ep_left = ep_left + 1 end end
		check(ep_left == 0, "6I: zero __hb_ep_g_* leftovers after clearing hb_epacks")
	end

	-- 6J) HellBox 自由选图（is_training=true, planet_name="Autohost"）下，N12~N15 巡逻增强照常生效且保持原版上限；真新兵训练营跳过
	do
		_cmod_params.better_enemy_balance = true
		WorldManager:update(1 / 60)
		local pm_ah = setmetatable({}, { __index = PatrolManager })
		_cur_game_state.is_training = true
		_cur_game_state.planet_name = "Autohost"
		_cur_game_state.patrol_manager = pm_ah
		_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
		_cur_game_state.generated_level = { seed = 15, enemy = "cyborgs", mission_type_name = "mission" }
		pm_ah:init_host(15, "cyborgs")
		check(pm_ah.max_num_patrol_units == 8,
			"6J: Autohost N15 cyborgs keeps vanilla patrol_cap=8, got " .. tostring(pm_ah.max_num_patrol_units))
		local layer_ah = C.build_spawn_layer(_cur_game_state)
		check(layer_ah.cap == 0, "6J: Autohost N15 keeps vanilla global spawn_layer.cap (0 -> 16), got " .. tostring(layer_ah.cap))
		seen_spawn_units = nil
		local pat_ah = { patrol_settings = { group_info = "cyborg_soldiers_shield_x4" } }
		check(pm_ah:spawn_patrol(pat_ah) == true and pat_ah._hb_eb_enhanced == true,
			"6J: Autohost N15 spawns enhanced patrol")

		-- 真新兵训练营不生效
		_cur_game_state.generated_level = { seed = 15, enemy = "tutorial_droids", mission_type_name = "tutorial" }
		local pm_tut = setmetatable({}, { __index = PatrolManager })
		_cur_game_state.patrol_manager = pm_tut
		pm_tut:init_host(15, "cyborgs")
		check(pm_tut.max_num_patrol_units == 8, "6J: real tutorial keeps vanilla patrol_cap=8")

		_cur_game_state.is_training = false
		_cur_game_state.planet_name = nil
		_cur_game_state.generated_level = { seed = 15, mission_type_name = "mission" }
		_cur_game_state.patrol_manager = pm_y
	end

	-- 6K) 生化人专项 + 合并同屏安全帽（防连刷多盾哥/首领/坦克同屏）
	do
		_cmod_params.better_enemy_balance = true
		WorldManager:update(1 / 60)
		local spec_c = BG.PATROL_ELITE_SPEC.cyborgs
		local pool_c = {}
		for _, p in ipairs(spec_c.pool) do pool_c[p] = true end
		for _, diff in ipairs({ 12, 13, 14, 15 }) do
			BG.clear_match_state()
			local pm_c = setmetatable({}, { __index = PatrolManager })
			_cur_game_state.patrol_manager = pm_c
			_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
			_cur_game_state.generated_level = { seed = diff, enemy = "cyborgs", mission_type_name = "mission" }
			pm_c:init_host(diff, "cyborgs")

			for _ = 1, 10 do
				seen_spawn_units = nil
				seen_max_spawned = nil
				local ps_ifv = { group_info = "cyborg_ifv_scoutgroup", max_spawned = 1 }
				local pat_ifv = { patrol_settings = ps_ifv }
				check(pm_c:spawn_patrol(pat_ifv) == true and pat_ifv._hb_eb_enhanced == true and pat_ifv._hb_eb_has_heavy == true,
					"6K N" .. diff .. ": cyborg_ifv_scoutgroup spawns with cohesion + heavy flag")
				check(seen_max_spawned == 1 and ps_ifv.max_spawned == 1,
					"6K N" .. diff .. ": cyborg_ifv_scoutgroup strictly keeps vanilla max_spawned=1 (no multi-tank stack)")
				local escort_n = 0
				check(seen_spawn_units[1].unit_path == "characters/cyborg_ifv/cyborg_ifv" and seen_spawn_units[1].amount == 1,
					"6K N" .. diff .. ": keeps 1 cyborg_ifv")
				for k = 2, #seen_spawn_units do
					local u = seen_spawn_units[k]
					local usc = BG.PATROL_UNIT_SCORE[u.unit_path] or 0
					check(pool_c[u.unit_path] == true and usc >= 1 and usc <= 3,
						string.format("6K N%d: IFV escort %s score=%d in [1, 3]", diff, tostring(u.unit_path), usc))
					escort_n = escort_n + (u.amount or 0)
				end
				check(escort_n >= 0 and escort_n <= 1,
					string.format("6K N%d: IFV escort count=%d in [0, 1]", diff, escort_n))
			end
		end

		-- 原版 6 猎犬巡逻同样整队替换为标准 N15 小队（3~4 只、1~2 警报员），且不修改原 EnemyGroupSettings.cyborg_dog_x6
		BG.clear_match_state()
		local pm_dog = setmetatable({}, { __index = PatrolManager })
		_cur_game_state.patrol_manager = pm_dog
		_cur_game_state.generated_level = { seed = 15, enemy = "cyborgs", mission_type_name = "mission" }
		pm_dog:init_host(15, "cyborgs")
		seen_spawn_units = nil
		local pat_dog = { patrol_settings = { group_info = "cyborg_dog_x6", max_spawned = 1 } }
		check(pm_dog:spawn_patrol(pat_dog) == true, "6K N15: cyborg_dog_x6 spawns as replaced tactical squad")
		check(EnemyGroupSettings.cyborg_dog_x6.units[1].amount == 6,
			"6K N15: original EnemyGroupSettings.cyborg_dog_x6 remains 6")
		local dog_total, dog_alarmers = 0, 0
		local alarmer_c = {}
		for _, p in ipairs(spec_c.alarmers) do alarmer_c[p] = true end
		for _, u in ipairs(seen_spawn_units) do
			dog_total = dog_total + (u.amount or 0)
			if alarmer_c[u.unit_path] then dog_alarmers = dog_alarmers + (u.amount or 0) end
		end
		check(dog_total >= 3 and dog_total <= 4 and dog_alarmers >= 1 and dog_alarmers <= 2,
			string.format("6K N15: cyborg_dog_x6 replaced with vanilla-sized squad, got total=%d alarmers=%d", dog_total, dog_alarmers))

		-- 单人连续缓存 250 支巡逻队（模拟原版 4 槽 state.players 仅 1 人活跃）：合并同屏安全帽确保 盾哥+首领 合计 <= 1，绝不抽出额外坦克
		BG.clear_match_state()
		_cur_game_state.players = { { joined = true }, {}, {}, {} }
		_cur_game_state.get_active_players = function() return { { slot = 1 } } end
		local solo_specials, solo_ifvs = 0, 0
		for _ = 1, 250 do
			seen_spawn_units = nil
			local pat_s = { patrol_settings = { group_info = "cyborg_soldiers_shield_x4" } }
			pm_dog:spawn_patrol(pat_s)
			for k = 2, #seen_spawn_units do
				local p = seen_spawn_units[k].unit_path
				if p == spec_c.leader or p == spec_c.heavy then solo_specials = solo_specials + 1 end
				if p == "characters/cyborg_ifv/cyborg_ifv" then solo_ifvs = solo_ifvs + 1 end
			end
		end
		check(solo_specials == 1 and solo_ifvs == 0,
			string.format("6K N15 solo burst combined cap (4-slot state.players): specials=%d(want 1) extra_ifv=%d(want 0)", solo_specials, solo_ifvs))

		-- 多人(>=2人)连续缓存 300 支巡逻队：合并同屏安全帽允许合计最多 2 只稀有单位；前队脱屏(spawned=false)后名额立刻释放
		BG.clear_match_state()
		_cur_game_state.players = { { joined = true }, { joined = true }, {}, {} }
		_cur_game_state.get_active_players = function() return { { slot = 1 }, { slot = 2 } } end
		local mp_specials = 0
		local mp_pats = {}
		for _ = 1, 300 do
			seen_spawn_units = nil
			local pat_s = { patrol_settings = { group_info = "cyborg_soldiers_shield_x4" } }
			pm_dog:spawn_patrol(pat_s)
			mp_pats[#mp_pats + 1] = pat_s
			for k = 2, #seen_spawn_units do
				local p = seen_spawn_units[k].unit_path
				if p == spec_c.leader or p == spec_c.heavy then mp_specials = mp_specials + 1 end
			end
		end
		check(mp_specials == 2,
			string.format("6K N15 coop burst combined cap: specials=%d(want 2)", mp_specials))
		for _, pt in ipairs(mp_pats) do pt.spawned = false end
		local resp_sp = 0
		for _ = 1, 300 do
			seen_spawn_units = nil
			local pat_s = { patrol_settings = { group_info = "cyborg_soldiers_shield_x4" } }
			pm_dog:spawn_patrol(pat_s)
			for k = 2, #seen_spawn_units do
				local p = seen_spawn_units[k].unit_path
				if p == spec_c.leader or p == spec_c.heavy then resp_sp = resp_sp + 1 end
			end
		end
		check(resp_sp == 2, "6K N15: despawned patrols release combined special cap immediately, got " .. tostring(resp_sp))

		_cur_game_state.players = nil
		_cur_game_state.get_active_players = nil
		_cur_game_state.patrol_manager = pm_y
	end

	_cmod_params.better_enemy_balance = false
	WorldManager:update(1 / 60)
	check(BG.enemy_applied == false and approx(cyb_shield_tbl.enemy_info.power, 1.0)
		and ill_obs_tbl.health_info.health == 50 and approx(cyb_shield_tbl.enemy_info.movement_speed, 4.5),
		"6F: disabling better_enemy_balance restores 100% vanilla enemy stats & speed")
	pm_y:update_host(1 / 60)
	check(pm_y.max_num_patrol_units == 9, "6F: disabling better_enemy_balance restores vanilla max_num_patrol_units")
end

-- ---------------------------------------------------------------------------
-- 7. 测试新一轮平衡改动（霰弹枪 / 冲锋枪射程 / 轨道激光 x5 / 激光瞄准护甲后暴击 / 重甲 / 驾驶证减伤 / 拾荒者无样本图与补给 / 轨道火力权限半径 / 静默协议进烟秒隐身）
-- ---------------------------------------------------------------------------
do
	local sg02 = {
		unit_path = "equipment/wep_shotgun_02",
		weapon_info = { shots_per_round = 10, power = 80, power_crit = 80, attributes = { armorpiercing = false } },
	}
	local sg03 = {
		unit_path = "equipment/wep_shotgun_03",
		weapon_info = { shots_per_round = 16, power = 85, power_crit = 85, spread = 30, range = 13, reload_duration = 1.5, reload_duration_fast = 1.5, move_speed_reload = 1 },
	}
	local smg1 = { unit_path = "equipment/wep_submachinegun_01", weapon_info = { power = 60, power_crit = 70, firerate = 500, range = 13, reload_duration = 2.0, reload_duration_fast = 1.0, move_speed_reload = 1 } }
	local smg2 = { unit_path = "equipment/wep_submachinegun_02", weapon_info = { power = 60, power_crit = 70, magazines = 6, magazines_max = 12, range = 13, reload_duration = 2.0, reload_duration_fast = 1.0, move_speed_reload = 1 } }
	local smg3 = { unit_path = "equipment/wep_submachinegun_03", weapon_info = { power = 70, power_crit = 80, range = 13, reload_duration = 2.0, reload_duration_fast = 1.0, move_speed_reload = 1, attributes = { armorpiercing = true } } }
	local camper = { unit_path = "equipment/wep_marksmanrifle_01", weapon_info = { power = 200, power_crit = 300, range = 30 } }
	local mg94 = {
		unit_path = "equipment/wep_mg_01",
		weapon_info = { magazine_capacity = 150, reload_duration = 5.0, reload_duration_fast = 5.0, attributes = { armorpiercing = false } },
	}
	local orb = { unit_path = "gameobjects/orbital_strike", explosive_info = { center_power = 400, blast_power = 200 }, homing_info = { check_for_targets_radius = 15, untargetable_units = { "tank" } } }
	local hd_char = { unit_path = "characters/helldiver", character_info = { move_speed_sprint_max = 7, move_speed_sprint_min = 5 } }

	for k, v in pairs({
		["equipment/wep_shotgun_02"] = sg02,
		["equipment/wep_shotgun_03"] = sg03,
		["equipment/wep_submachinegun_01"] = smg1,
		["equipment/wep_submachinegun_02"] = smg2,
		["equipment/wep_submachinegun_03"] = smg3,
		["equipment/wep_marksmanrifle_01"] = camper,
		["equipment/wep_mg_01"] = mg94,
		["gameobjects/orbital_strike"] = orb,
		["characters/helldiver"] = hd_char,
	}) do
		_unit_settings[k] = v
		LuaSettingsManager.settings_by_name[k] = v
	end

	-- 模拟 ExplosionManager / StateGame / PerkSettings.perk_heavy_armor
	local last_expl_info = nil
	ExplosionManager = {
		do_explosion = function(_, _, _, expl_info)
			last_expl_info = expl_info
		end,
	}
	StateGame = {
		on_research_sample_picked_up = function() end,
	}
	local queued_cmds = {}
	EntityAux.queue_command_master = function(u, comp, cmd, val)
		queued_cmds[#queued_cmds + 1] = { u = u, comp = comp, cmd = cmd, val = val }
	end
	EntityAux.queue_command_master_interface = function(u, iface, cmd, val)
		queued_cmds[#queued_cmds + 1] = { u = u, iface = iface, cmd = cmd, val = val }
	end
	EntityAux.has_interface = function(u, iface)
		return type(u) == "table" and u._ifaces and u._ifaces[iface] == true
	end
	PerkSettings = {
		perk_heavy_armor = {
			setup_master = function(u)
				EntityAux.queue_command_master(u, "character", "move_speed_sprint_max", 5)
			end,
		},
	}

	-- 重新启用 better_gear_balance 并挂载新 hooks
	_cmod_params.better_gear_balance = true
	BG._hook_acc = 2.0
	BP._hook_acc = 2.0
	WorldManager:update(1 / 60)

	-- 7A) 武器与轨道激光表数值 + 关闭还原
	check(sg02.weapon_info.shots_per_round == 10 and sg02.weapon_info.power == 80
		and sg02.weapon_info.power_crit == 80 and sg02.weapon_info.attributes.armorpiercing == true,
		"7A: Punisher keeps vanilla 10x80 (800 raw) + armorpiercing")
	check(sg03.weapon_info.spread == 30 and sg03.weapon_info.power == 85 and sg03.weapon_info.range == 13
		and approx(sg03.weapon_info.reload_duration, 1.3) and approx(sg03.weapon_info.reload_duration_fast, 1.3)
		and approx(sg03.weapon_info.move_speed_reload, 1.0),
		"7A: Double Freedom keeps 30 spread / 85 power / 13m range / 1.0 move_speed_reload, reload=1.3s")
	check(smg1.weapon_info.range == 15 and smg2.weapon_info.range == 15 and smg3.weapon_info.range == 16,
		"7A: SMG ranges tuned to 15/15/16m")
	check(camper.weapon_info.power == 325 and camper.weapon_info.power_crit == 900,
		"7A: Camper tuned to 325 base / 900 crit")
	check(mg94.weapon_info.magazine_capacity == 200
		and approx(mg94.weapon_info.reload_duration, 2.5)
		and approx(mg94.weapon_info.reload_duration_fast, 2.5)
		and mg94.weapon_info.attributes.armorpiercing == true,
		"7A: MG-94 tuned to cap +50 (150->200), reload 2.5s + armorpiercing")
	check(orb.explosive_info.center_power == 2000 and orb.explosive_info.blast_power == 1000 and orb.explosive_info.ignore_armor == true
		and orb.homing_info.check_for_targets_radius == 30,
		"7A: Orbital Laser scaled x5 (400->2000 / 200->1000) and search radius x2 (15->30)")

	-- 7B) 激光瞄准模块：不改面板 power_crit（严守 1000 坦克重甲墙），护甲后乘算主/副 +10%、支援 +30%
	local w_pri = make_unit("ls_pri", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_assaultrifle_01")
	w_pri._ifaces = { weapon = true }
	local w_sup = make_unit("ls_sup", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_20mm_cannon")
	w_sup._ifaces = { weapon = true }
	local w_tri = make_unit("ls_tri", 0, 0, { equipment = {}, beamweapon = {} }, "equipment/wep_lasershotgun_01")
	local ls_inv = { primary_weapon = w_pri, support_weapon = w_sup, num_grenades = 1 }
	local ls_u = make_unit("ls_p", 0, 0, { character = {}, health = { is_dead = false, hitpoints = 100 }, inventory = ls_inv }, "characters/helldiver")
	ls_u._owned = true
	local pri_wi = { power = 100, power_crit = 120, range = 20 }
	local sup_wi = { power = 600, power_crit = 720, range = 30 }
	_cur_game_state.entity_manager.component_name_to_contexts.firearm = {
		master = {
			[w_pri] = { state = { weapon_info = pri_wi }, settings = { weapon_info = pri_wi } },
			[w_sup] = { state = { weapon_info = sup_wi }, settings = { weapon_info = sup_wi } },
		},
	}
	_cur_game_state.players = {
		{ player_go = {
			exists = function() return true end,
			owned = function() return true end,
			has = function(_, k) return k == "avatar_unit" or k == "index" or k == "research_samples" end,
			get = function(_, k)
				if k == "avatar_unit" then return ls_u end
				if k == "research_samples" then return 0 end
				return 0
			end,
		} },
	}
	BL.get_unit_perk = function(u)
		if u == ls_u then return "perk_lasersight" end
		return nil
	end
	for _ = 1, 15 do WorldManager:update(1 / 60) end
	local mod_sup_wi = _cur_game_state.entity_manager.component_name_to_contexts.firearm.master[w_sup].state.weapon_info
	check(mod_sup_wi.power_crit == 720 and approx(mod_sup_wi.range, 45),
		"7B: Laser Sight keeps AC-22 panel power_crit=720 (<1000 Tank wall) while boosting range 30->45")
	local tgt_e = make_unit("ls_tgt", 5, 0, { health = { is_dead = false }, enemy = {} })
	check(approx(BP.compute_outgoing_damage_mult(tgt_e, {
		owner_unit = ls_u, attacker_unit = w_pri, angle_incidence = 0.1, surface_effect_info = {},
	}), 1.10), "7B: Laser Sight primary weapon crit post-armor mult = 1.10 (+10%)")
	check(approx(BP.compute_outgoing_damage_mult(tgt_e, {
		owner_unit = ls_u, attacker_unit = w_sup, angle_incidence = 0.1, surface_effect_info = {},
	}), 1.30), "7B: Laser Sight support weapon crit post-armor mult = 1.30 (+30%)")
	check(approx(BP.compute_outgoing_damage_mult(tgt_e, {
		owner_unit = ls_u, attacker_unit = w_sup, angle_incidence = 0.8, surface_effect_info = {},
	}), 1.0), "7B: Laser Sight non-crit hit stays 1.0")
	check(approx(BP.compute_outgoing_damage_mult(tgt_e, {
		owner_unit = ls_u, attacker_unit = w_sup, angle_incidence = 0, -- 无 surface_effect_info 的爆炸不触发暴击加成
	}), 1.0), "7B: Explosion damage does NOT trigger Laser Sight crit bonus")
	check(approx(BP.compute_outgoing_damage_mult(tgt_e, {
		owner_unit = ls_u, attacker_unit = w_tri, angle_incidence = 0.1, surface_effect_info = {},
	}), 1.0), "7B: Trident excluded from Laser Sight crit bonus")

	-- 7C) 重型护甲（冲刺 -8% = 6.44，减伤 20% = 0.80）与机动车驾驶证（驾驶载具减伤 20% = 0.80）
	BL.get_unit_perk = function(u)
		if u == ls_u then return "perk_heavy_armor" end
		return nil
	end
	queued_cmds = {}
	PerkSettings.perk_heavy_armor.setup_master(ls_u)
	local last_sprint = nil
	for _, c in ipairs(queued_cmds) do
		if c.cmd == "move_speed_sprint_max" then last_sprint = c.val end
	end
	check(approx(last_sprint, 7 * 0.92) and approx(BP.get_incoming_defense_mult(ls_u), 0.80),
		"7C: Heavy Armor sets sprint speed=6.44 (-8%) and incoming defense mult=0.80 (-20%)")

	local veh_u = make_unit("veh1", 0, 0, { vehicle = {}, seat = { seated_units = { [1] = ls_u } } }, "gameobjects/gameobject_mechsuit_01")
	check(approx(BP.get_incoming_defense_mult(veh_u), 1.0), "7C: Vehicle driven by non-driver-license player has 1.0 defense mult")
	BL.get_unit_perk = function(u)
		if u == ls_u then return "perk_driver_license" end
		return nil
	end
	check(approx(BP.get_incoming_defense_mult(veh_u), 0.80), "7C: Vehicle driven by perk_driver_license player gets 0.80 (-20% DR)")

	-- 7C2) 机动车驾驶证：载具/机甲战备使用次数翻倍（1->2）+ 防连拍冷却（机甲/装甲车 180s、摩托 90s），非载具不受影响，还原恢复原值
	local dl_m_slots = {
		{ id = 25, uses_left = 1, upgrade_value = 0, loadout_info = { name = "stratagem_exosuit", stratagem_type = "supply", num_uses = 1, cooldown_time = 0 } },
		{ id = 30, uses_left = 1, upgrade_value = 0, loadout_info = { name = "stratagem_bike", stratagem_type = "supply", num_uses = 1, cooldown_time = 0 } },
		{ id = 35, uses_left = 3, upgrade_value = 0, loadout_info = { name = "stratagem_turret", stratagem_type = "defensive", num_uses = 3, cooldown_time = 180 } },
	}
	local dl_s_slots = {
		{ id = 25, uses_left = 1, upgrade_value = 0, loadout_info = dl_m_slots[1].loadout_info },
		{ id = 30, uses_left = 1, upgrade_value = 0, loadout_info = dl_m_slots[2].loadout_info },
		{ id = 35, uses_left = 3, upgrade_value = 0, loadout_info = dl_m_slots[3].loadout_info },
	}
	local dl_m_inv = { stratagems = dl_m_slots }
	local dl_s_inv = { stratagems = dl_s_slots }
	local dl_u = make_unit("driver_2x_u", 0, 0, {
		character = {},
		inventory = dl_m_inv,
	})
	dl_u._owned = true
	local orig_ea_state = EntityAux.state
	local orig_ea_state_master = EntityAux.state_master
	EntityAux.state = function(u, comp)
		if u == dl_u and comp == "inventory" then return dl_s_inv end
		return orig_ea_state(u, comp)
	end
	EntityAux.state_master = function(u, comp)
		if u == dl_u and comp == "inventory" then return dl_m_inv end
		return orig_ea_state_master(u, comp)
	end
	BP.apply_driver_vehicle_2x(dl_u, _cur_game_state, nil)
	check(dl_m_slots[1].uses_left == 2 and dl_m_slots[1].loadout_info.num_uses == 2
		and dl_m_slots[1].loadout_info.cooldown_time == 180 and dl_s_slots[1].loadout_info.cooldown_time == 180
		and dl_m_slots[2].uses_left == 2 and dl_m_slots[2].loadout_info.cooldown_time == 90
		and dl_s_slots[1].uses_left == 2 and dl_m_slots[3].uses_left == 3,
		"7C2: perk_driver_license doubles vehicle/mech uses (1->2) and adds 180s/90s CD on master/slave without touching turrets")
	BP.restore_driver_vehicle_2x(dl_u, _cur_game_state, nil)
	check(dl_m_slots[1].uses_left == 1 and dl_m_slots[1].loadout_info.num_uses == 1
		and dl_m_slots[1].loadout_info.cooldown_time == 0
		and dl_m_slots[2].uses_left == 1 and dl_m_slots[2].loadout_info.cooldown_time == 0
		and dl_s_slots[1].uses_left == 1,
		"7C2: restore_driver_vehicle_2x cleanly restores vehicle uses back to 1 and cooldown_time back to 0")

	-- 7C3) 2026-12-16 回归：CD 期间死亡（尸体未腐烂 Unit.alive==true 且 player.stratagems 共享尸体表引用）
	--      绝不可在尸体上扣减 bonus 吞掉剩余次数；复活执行 set_loadout -> command_master("stratagems") 后
	--      精确保留剩余次数、冷却时间与 2x loadout_info（同时覆盖机动车驾驶证与阵地核心，及战备轮盘下发干净原版战备）
	do
		local function sim_vanilla_stratagems_cmd(inv_comp, inv_st, src_list, orig_info_fn)
			for i, src in ipairs(src_list) do
				inv_st.stratagems[i] = inv_st.stratagems[i] or {}
				for k, v in pairs(src) do
					if k == "cooldown_timer" or k == "uses_left" then
						inv_comp:set_protected(inv_st.stratagems[i], k, v)
					elseif type(k) ~= "number" then
						inv_st.stratagems[i][k] = v
					end
				end
				-- 原版 InventoryComponent.command_master("stratagems") PC 612-619 会把 loadout_info 重置回原版
				inv_st.stratagems[i].loadout_info = orig_info_fn(src.id)
			end
		end

		local exo_orig = { name = "stratagem_exosuit", stratagem_type = "supply", num_uses = 1, cooldown_time = 0 }
		local tur_orig = { name = "stratagem_mannable_turret", stratagem_type = "defensive", num_uses = 2, cooldown_time = 180 }

		-- 模拟原版 InventoryComponent.command_master 的 "stratagems" 分支（挂到当前 hooked command_master 底层）
		local fake_ic_orig_cm = InventoryComponent.command_master
		-- 构造一套独立 InventoryComponent 复用已安装的钩子：我们直接通过已有 InventoryComponent.command_master 测试
		-- （注意：better_perks_check 前面已给 InventoryComponent.command_master 装好钩子，底层 orig_cm 需能处理 "stratagems"）
		local test_ic = setmetatable({}, { __index = InventoryComponent })
		local base_orig_cm = nil
		-- 借用临时表拦截底层调用：在已有钩子外再包不住内部 orig_cm，故直接检查 InventoryComponent._hb_bp_prec_cd 下的真实行为
		-- 先用真实 dl_u (尸体) 与 u2 (复活新潜兵) 测试 restore 护盾 + command_master("stratagems")！
		local saved_ic_cm = InventoryComponent.command_master
		local saved_ic_flag = rawget(InventoryComponent, "_hb_bp_prec_cd")
		local saved_myst_flag = rawget(InventoryComponent, "_hb_bp_myst_strat")
		InventoryComponent._hb_bp_prec_cd = nil
		InventoryComponent.command_master = function(self, u, ctx, cmd, data)
			if cmd == "stratagems" and type(ctx) == "table" and type(ctx.state) == "table" and type(data) == "table" then
				sim_vanilla_stratagems_cmd(self, ctx.state, data, function(id)
					if id == 25 then return exo_orig end
					if id == 36 then return tur_orig end
					return exo_orig
				end)
			end
		end
		-- 触发重新挂接 command_master 钩子（通过 WorldManager:update）
		BP._hook_acc = 2.0
		WorldManager:update(1 / 60)

		-- A) 机动车驾驶证：开局 2 辆 -> 用 1 辆进 150s CD（剩 1 辆）-> CD 期间死亡（尸体 is_dead=true 但 Unit.alive==true）
		local u1_m_slots = { { id = 25, uses_left = 1, cooldown_timer = 0, upgrade_value = 0, loadout_info = exo_orig } }
		local u1_s_slots = { { id = 25, uses_left = 1, cooldown_timer = 0, upgrade_value = 0, loadout_info = exo_orig } }
		local u1_m_inv = { stratagems = u1_m_slots }
		local u1_s_inv = { stratagems = u1_s_slots }
		local u1_health = { is_dead = false }
		local u1 = make_unit("dl_dead_u1", 0, 0, { character = {}, health = u1_health, inventory = u1_m_inv })
		u1._owned = true

		local u2_m_slots = { { id = 25, uses_left = 1, cooldown_timer = 0, upgrade_value = 0, loadout_info = exo_orig } }
		local u2_s_slots = { { id = 25, uses_left = 1, cooldown_timer = 0, upgrade_value = 0, loadout_info = exo_orig } }
		local u2_m_inv = { stratagems = u2_m_slots }
		local u2_s_inv = { stratagems = u2_s_slots }
		local u2 = make_unit("dl_respawn_u2", 0, 0, { character = {}, health = { is_dead = false }, inventory = u2_m_inv })
		u2._owned = true

		local fc1_m_slots = { { id = 36, uses_left = 2, cooldown_timer = 0, upgrade_value = 0, loadout_info = tur_orig } }
		local fc1_s_slots = { { id = 36, uses_left = 2, cooldown_timer = 0, upgrade_value = 0, loadout_info = tur_orig } }
		local fc1_m_inv = { stratagems = fc1_m_slots }
		local fc1_s_inv = { stratagems = fc1_s_slots }
		local fc1_health = { is_dead = false }
		local fc1 = make_unit("fc_dead_u1", 0, 0, { character = {}, health = fc1_health, inventory = fc1_m_inv })
		fc1._owned = true

		local fc2_m_slots = { { id = 36, uses_left = 2, cooldown_timer = 0, upgrade_value = 0, loadout_info = tur_orig } }
		local fc2_s_slots = { { id = 36, uses_left = 2, cooldown_timer = 0, upgrade_value = 0, loadout_info = tur_orig } }
		local fc2_m_inv = { stratagems = fc2_m_slots }
		local fc2_s_inv = { stratagems = fc2_s_slots }
		local fc2 = make_unit("fc_respawn_u2", 0, 0, { character = {}, health = { is_dead = false }, inventory = fc2_m_inv })
		fc2._owned = true

		local orig_bl_perk = BL.get_unit_perk
		BL.get_unit_perk = function(u)
			if u == u1 or u == u2 then return "perk_driver_license" end
			if u == fc1 or u == fc2 then return "perk_fortress_core" end
			return orig_bl_perk(u)
		end
		EntityAux.state = function(u, comp)
			if u == u1 and comp == "inventory" then return u1_s_inv end
			if u == u2 and comp == "inventory" then return u2_s_inv end
			if u == fc1 and comp == "inventory" then return fc1_s_inv end
			if u == fc2 and comp == "inventory" then return fc2_s_inv end
			return orig_ea_state(u, comp)
		end
		EntityAux.state_master = function(u, comp)
			if u == u1 and comp == "inventory" then return u1_m_inv end
			if u == u2 and comp == "inventory" then return u2_m_inv end
			if u == fc1 and comp == "inventory" then return fc1_m_inv end
			if u == fc2 and comp == "inventory" then return fc2_m_inv end
			return orig_ea_state_master(u, comp)
		end

		-- 开局套用 2x：机甲 1->2，阵地核心 AT-47 2->4
		BP.apply_driver_vehicle_2x(u1, _cur_game_state, InventoryComponent)
		BP.apply_fortress_unlimited_turrets(fc1, _cur_game_state, InventoryComponent)
		check(u1_m_slots[1].uses_left == 2 and fc1_m_slots[1].uses_left == 4,
			"7C3: initial 2x uses applied (driver=2, fortress=4)")

		-- 扔出 1 次进入 CD
		u1_m_slots[1].uses_left = 1
		u1_m_slots[1].cooldown_timer = 150
		fc1_m_slots[1].uses_left = 3
		fc1_m_slots[1].cooldown_timer = 120

		-- CD 期间死亡：原版 StateGame 令 player.stratagems 共享尸体 inv.stratagems 引用，尸体在地上仍 alive
		local saved_dl_strats = u1_m_inv.stratagems
		local saved_fc_strats = fc1_m_inv.stratagems
		u1_health.is_dead = true
		fc1_health.is_dead = true
		-- 模拟 avatar_unit 切换/置空触发 restore_* 清理循环
		BP.restore_driver_vehicle_2x(u1, _cur_game_state, InventoryComponent)
		BP.restore_fortress_unlimited_turrets(fc1, _cur_game_state, InventoryComponent)
		check(saved_dl_strats[1].uses_left == 1 and saved_dl_strats[1]._hb_dl_patched == true
			and BP.driver_2x_units[u1] == nil,
			"7C3: dead driver corpse skips restore_driver_vehicle_2x so shared player.stratagems retains uses_left=1")
		check(saved_fc_strats[1].uses_left == 3 and saved_fc_strats[1]._hb_fc_patched == true
			and BP.fortress_inf_units[fc1] == nil,
			"7C3: dead fortress corpse skips restore_fortress_unlimited_turrets so shared player.stratagems retains uses_left=3")

		-- 复活新潜兵 u2/fc2：先走 set_loadout（已打 2x 标记），再走原版 command_master("stratagems", player.stratagems)
		BP.apply_driver_vehicle_2x(u2, _cur_game_state, InventoryComponent)
		BP.apply_fortress_unlimited_turrets(fc2, _cur_game_state, InventoryComponent)
		InventoryComponent:command_master(u2, { state = u2_m_inv }, "stratagems", saved_dl_strats)
		InventoryComponent:command_master(fc2, { state = fc2_m_inv }, "stratagems", saved_fc_strats)
		check(u2_m_slots[1].uses_left == 1 and u2_m_slots[1].cooldown_timer == 150
			and u2_m_slots[1].loadout_info.num_uses == 2 and u2_m_slots[1].loadout_info.cooldown_time == 180
			and u2_s_slots[1].uses_left == 1 and u2_s_slots[1].cooldown_timer == 150,
			"7C3: respawned driver keeps exact uses_left=1, CD=150s, 2x loadout_info & slave HUD sync")
		check(fc2_m_slots[1].uses_left == 3 and fc2_m_slots[1].cooldown_timer == 120
			and fc2_m_slots[1].loadout_info.num_uses == 4
			and fc2_s_slots[1].uses_left == 3 and fc2_s_slots[1].cooldown_timer == 120,
			"7C3: respawned fortress keeps exact uses_left=3, CD=120s, 2x loadout_info & slave HUD sync")

		-- 外部（如战备轮盘）下发全新干净原版战备（无 _hb_*_patched）时，应清旧标记并正确翻倍
		InventoryComponent:command_master(u2, { state = u2_m_inv }, "stratagems", {
			{ id = 25, uses_left = 1, cooldown_timer = 0, upgrade_value = 0, loadout_info = exo_orig },
		})
		check(u2_m_slots[1].uses_left == 2 and u2_m_slots[1].loadout_info.num_uses == 2,
			"7C3: fresh unpatched stratagems command clears stale slot tag and doubles cleanly to 2")

		BL.get_unit_perk = orig_bl_perk
		InventoryComponent.command_master = saved_ic_cm
		InventoryComponent._hb_bp_prec_cd = saved_ic_flag
		InventoryComponent._hb_bp_myst_strat = saved_myst_flag
	end
	EntityAux.state = orig_ea_state
	EntityAux.state_master = orig_ea_state_master

	-- 7D) 拾荒者：5 项全属性 85% 起手，每样本 +3% 伤害/血量/防御/战备冷却效率 & +1.5% 无上限移速 + 回弹回雷；无样本图固定全属性 110% + 105% 移速
	BL.get_unit_perk = function(u)
		if u == ls_u then return "perk_scavenger" end
		return nil
	end
	BP.match_samples = 0
	_cur_game_state.generated_level = { seed = 12, mission_type_name = "mission" }
	check(approx(BP.get_scavenger_mult(ls_u, _cur_game_state), 0.85)
		and approx(BP.get_scavenger_hp_mult(ls_u, _cur_game_state), 0.85)
		and approx(BP.get_scavenger_defense_mult(ls_u, _cur_game_state), 1.0 / 0.85)
		and approx(BP.get_scavenger_cd_mult(ls_u, _cur_game_state), 1.0 / 0.85)
		and approx(BP.get_scavenger_speed_mult(ls_u, _cur_game_state), 0.85)
		and approx(BP.get_incoming_defense_mult(ls_u), 1.0 / 0.85),
		"7D: Scavenger starts at 85% across all 5 stats (dmg/hp/def/cd-eff/speed) on normal mission")
	BP.apply_scavenger_cd(ls_u, _cur_game_state)
	check(approx(ls_u._comps.inventory.stratagem_cooldown_multiplier, 1.0 / 0.85),
		"7D: Scavenger 0-sample stratagem_cooldown_multiplier starts slower at 1/0.85")
	queued_cmds = {}
	local smp1 = make_unit("sample_1", 1, 1, {})
	StateGame.on_research_sample_picked_up(_cur_game_state, smp1)
	local ammo_pickups, gren_set = 0, nil
	for _, c in ipairs(queued_cmds) do
		if c.cmd == "ammo_pickup" then ammo_pickups = ammo_pickups + 1 end
		if c.cmd == "set_grenades" then gren_set = c.val end
	end
	check(BP.match_samples == 1 and approx(BP.get_scavenger_mult(ls_u, _cur_game_state), 0.88)
		and approx(BP.get_scavenger_speed_mult(ls_u, _cur_game_state), 0.865)
		and approx(ls_u._comps.inventory.stratagem_cooldown_multiplier, 1.0 / 0.88)
		and ammo_pickups == 2 and gren_set == 2,
		"7D: Picking up 1 sample raises stats to 88% / speed 86.5%, updates CD, refills 2 weapons & +1 grenade")
	BP.match_samples = 5
	check(approx(BP.get_scavenger_mult(ls_u, _cur_game_state), 1.0)
		and approx(BP.get_scavenger_defense_mult(ls_u, _cur_game_state), 1.0)
		and approx(BP.get_scavenger_cd_mult(ls_u, _cur_game_state), 1.0)
		and approx(BP.get_scavenger_speed_mult(ls_u, _cur_game_state), 0.925),
		"7D: 5 samples breaks even at 100% dmg/hp/def/cd & 92.5% speed")
	BP.match_samples = 40
	BP.apply_scavenger_cd(ls_u, _cur_game_state)
	check(approx(BP.get_scavenger_mult(ls_u, _cur_game_state), 2.05)
		and approx(BP.get_scavenger_speed_mult(ls_u, _cur_game_state), 1.45)
		and approx(BP.get_scavenger_defense_mult(ls_u, _cur_game_state), 1.0 / 2.05)
		and approx(ls_u._comps.inventory.stratagem_cooldown_multiplier, 1.0 / 2.05),
		"7D: 40 samples scales uncapped to 205% stats, 145% speed, and 1/2.05 CD & incoming dmg")
	BP.restore_scavenger_cd(ls_u, _cur_game_state)
	check(approx(ls_u._comps.inventory.stratagem_cooldown_multiplier, 1.0),
		"7D: restore_scavenger_cd restores stratagem_cooldown_multiplier back to 1.0")
	BP.match_samples = 0
	_cur_game_state.generated_level = { seed = 999, mission_type_name = "genocide" }
	check(approx(BP.get_scavenger_mult(ls_u, _cur_game_state), 1.10)
		and approx(BP.get_scavenger_speed_mult(ls_u, _cur_game_state), 1.05),
		"7D: 0-sample Retaliatory Strike (genocide) grants fixed 110% all-stats & 105% speed")
	_cur_game_state.generated_level = { seed = 12, mission_type_name = "mission" }
	_cur_game_state.is_server = false
	_cur_game_state.get_num_spawned_research_samples = function() return 0 end
	check(approx(BP.get_scavenger_mult(ls_u, _cur_game_state), 1.10),
		"7D: 0-sample custom mission map also grants 110% all-stats for guests/hosts")
	_cur_game_state.get_num_spawned_research_samples = nil
	_cur_game_state.is_server = true

	-- 7E) 轨道火力权限：红战备伤害 +25% 且爆炸内外圈半径 +15%（不污染原表）
	BL.get_unit_perk = function(u)
		if u == ls_u then return "perk_orbital_authority" end
		return nil
	end
	local dive_u = make_unit("dive_bomb_1", 3, 0, {}, "gameobjects/dive_bomb")
	BP.red_units[dive_u] = ls_u
	local orig_expl = { center_radius = 2.0, blast_radius = 6.0, center_power = 2000, blast_power = 750 }
	ExplosionManager:do_explosion(dive_u, Vector3(3, 0, 0), orig_expl, dive_u, ls_u)
	check(last_expl_info ~= orig_expl and approx(last_expl_info.center_radius, 2.3) and approx(last_expl_info.blast_radius, 6.9)
		and orig_expl.center_radius == 2.0 and orig_expl.blast_radius == 6.0,
		"7E: Orbital Authority scales red stratagem center_radius & blast_radius by +15% without mutating original table")
	check(approx(BP.compute_outgoing_damage_mult(tgt_e, { owner_unit = ls_u, attacker_unit = dive_u }), 1.25),
		"7E: Orbital Authority keeps +25% red stratagem damage")

	-- 7F) 静默协议：进入烟雾弹/烟雾弹幕生效区域立即进入静默隐身，且同一团烟雾破隐后不会无限连刷
	BL.get_unit_perk = function(u)
		if u == ls_u then return "perk_mysterious" end
		return nil
	end
	ls_u._pos = Vector3(0, 0, 0)
	_cur_game_state.entity_manager.component_name_to_contexts.spawn_area_effect = { master = {} }
	WorldManager:update(1 / 60)
	check(BP.is_unit_mysterious_stealthed(ls_u) == false, "7F: starts unstealthed with 8s cooldown")
	local smoke1 = make_unit("smoke_cloud_1", 2, 0, {}, "gameobjects/gameobject_smoke_area")
	_cur_game_state.entity_manager.component_name_to_contexts.spawn_area_effect.master[smoke1] = {
		state = { field_active = true, time_until_activation = 0, time_until_end = 10, explosive_info = { blast_radius = 6 } },
	}
	WorldManager:update(1 / 60)
	check(BP.is_unit_mysterious_stealthed(ls_u) == true, "7F: stepping into active smoke cloud immediately enters stealth")
	BP.break_mysterious(ls_u, false, true)
	check(BP.is_unit_mysterious_stealthed(ls_u) == false and BP.is_mysterious_ambush(ls_u) == true,
		"7F: breaking stealth inside smoke grants 1.5s x2 ambush window")
	WorldManager:update(1 / 60)
	check(BP.is_unit_mysterious_stealthed(ls_u) == false,
		"7F: staying in the SAME already-consumed smoke cloud does NOT infinitely re-enter stealth")
	local smoke2 = make_unit("smoke_cloud_2", 1, 0, {}, "gameobjects/gameobject_smoke_area")
	_cur_game_state.entity_manager.component_name_to_contexts.spawn_area_effect.master[smoke2] = {
		state = { field_active = true, time_until_activation = 0, time_until_end = 10, explosive_info = { blast_radius = 6 } },
	}
	WorldManager:update(1 / 60)
	check(BP.is_unit_mysterious_stealthed(ls_u) == true,
		"7F: throwing a NEW smoke cloud immediately triggers stealth again")

	-- 7G) 关闭「更好的战备平衡」：所有新改表项 100% 还原原版
	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
	check(sg02.weapon_info.power == 80 and sg02.weapon_info.power_crit == 80 and sg02.weapon_info.attributes.armorpiercing == false
		and sg03.weapon_info.reload_duration == 1.5 and sg03.weapon_info.move_speed_reload == 1
		and smg1.weapon_info.range == 13 and smg2.weapon_info.range == 13 and smg3.weapon_info.range == 13
		and mg94.weapon_info.magazine_capacity == 150 and mg94.weapon_info.reload_duration == 5.0 and mg94.weapon_info.attributes.armorpiercing == false
		and orb.explosive_info.center_power == 400 and orb.explosive_info.blast_power == 200,
		"7G: disabling better_gear_balance restores 100% vanilla shotguns, SMGs, MG-94, and Orbital Laser")
end

-- ---------------------------------------------------------------------------
-- 8. V1.20.14 回归：破裂者移除不可阻挡 / 雷鸣满级 4->3 轮（未升级不变）/
--    拾荒者换弹速度与回血速度同比例缩放（85% + 3%/样本，无样本图 110%）/
--    装填大师脱手 5s 自动换弹（多弹 <50%、单发、逐发、背包、过热激光、切手重置、不影响载具）
-- ---------------------------------------------------------------------------
do
	-- 8A) SG-225 破裂者（移除 unstoppable）与 M-25 雷鸣（升级 12->9，未升级 6 不变）+ 关闭无损还原
	local sg01_base = {
		unit_path = "equipment/wep_shotgun_01",
		weapon_info = { power = 80, magazine_capacity = 12, attributes = { chambered = true, fully_automatic = true } },
		upgrade_info = {
			type = "bitmask",
			[1] = { weapon_info = { range = 18 } },
			[2] = { weapon_info = { attributes = { unstoppable = true } } },
		},
	}
	local sg01_up2 = {
		unit_path = "equipment/wep_shotgun_01",
		weapon_info = { power = 80, magazine_capacity = 12, attributes = { chambered = true, unstoppable = true } },
	}
	local sg01_up3 = {
		unit_path = "equipment/wep_shotgun_01",
		weapon_info = { power = 80, magazine_capacity = 12, range = 18, attributes = { chambered = true, unstoppable = true } },
	}
	local mortar_base = {
		unit_path = "equipment/wep_mortar_01",
		weapon_info = { burst_rounds = 3, magazine_capacity = 6, magazines = 2, magazines_max = 4, reload_duration = 4.5 },
		upgrade_info = {
			[1] = { weapon_info = { magazine_capacity = 12 } },
			[2] = { weapon_info = { projectile = "equipment/equipment_impact_grenade_toxic" } },
		},
	}
	local mortar_up0 = {
		unit_path = "equipment/wep_mortar_01",
		weapon_info = { burst_rounds = 3, magazine_capacity = 6, magazines = 2, magazines_max = 4 },
	}
	local mortar_up1 = {
		unit_path = "equipment/wep_mortar_01",
		weapon_info = { burst_rounds = 3, magazine_capacity = 12, magazines = 2, magazines_max = 4 },
	}
	local mortar_up3 = {
		unit_path = "equipment/wep_mortar_01",
		weapon_info = { burst_rounds = 3, magazine_capacity = 12, magazines = 2, magazines_max = 4 },
	}

	_unit_settings["equipment/wep_shotgun_01"] = sg01_base
	_unit_settings["equipment/wep_mortar_01"] = mortar_base
	local orig_get_mod = LuaSettingsManager.get_modified_settings
	LuaSettingsManager.get_modified_settings = function(_, path, up)
		if path == "equipment/wep_shotgun_01" then
			if up == 2 then return sg01_up2 end
			if up == 3 then return sg01_up3 end
		elseif path == "equipment/wep_mortar_01" then
			if up == 0 then return mortar_up0 end
			if up == 1 then return mortar_up1 end
			if up == 3 then return mortar_up3 end
		end
		return orig_get_mod and orig_get_mod(_, path, up) or nil
	end

	_cmod_params.better_gear_balance = true
	BG._hook_acc = 2.0
	WorldManager:update(1 / 60)

	check(sg01_base.upgrade_info[2].weapon_info.attributes.unstoppable == nil
		and sg01_up2.weapon_info.attributes.unstoppable == nil
		and sg01_up3.weapon_info.attributes.unstoppable == nil,
		"8A: SG-225 Breaker removes unstoppable across base upgrade_info[2] and upgraded tables")
	check(mortar_base.weapon_info.magazine_capacity == 6
		and mortar_up0.weapon_info.magazine_capacity == 6
		and mortar_base.upgrade_info[1].weapon_info.magazine_capacity == 9
		and mortar_up1.weapon_info.magazine_capacity == 9
		and mortar_up3.weapon_info.magazine_capacity == 9,
		"8A: M-25 Rumbler reduces upgraded magazine_capacity 12->9 (4->3 salvos) while keeping unupgraded 6 unchanged")

	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
	check(sg01_base.upgrade_info[2].weapon_info.attributes.unstoppable == true
		and sg01_up2.weapon_info.attributes.unstoppable == true
		and sg01_up3.weapon_info.attributes.unstoppable == true
		and mortar_base.upgrade_info[1].weapon_info.magazine_capacity == 12
		and mortar_up1.weapon_info.magazine_capacity == 12
		and mortar_up0.weapon_info.magazine_capacity == 6,
		"8A: disabling better_gear_balance cleanly restores Breaker unstoppable and Rumbler capacity 12")

	_cmod_params.better_gear_balance = true
	for _ = 1, 3 do WorldManager:update(0.4) end
	LuaSettingsManager.get_modified_settings = orig_get_mod

	-- 8B) 拾荒者：回血速度（hitpoints_decay 负值缩放 + do_heal 缩放 + 绝不放大正值倒地失血）与换弹速度（firearm / launcher / beamweapon）
	local heal_log = {}
	local decay_log = {}
	local saved_hc = HealthComponent
	HealthComponent = {
		command_master = function(self, u, ctx, cmd, data)
			if cmd == "do_heal" then
				heal_log[#heal_log + 1] = data
			elseif cmd == "set_health_decay" then
				decay_log[#decay_log + 1] = data
				if type(ctx) == "table" and type(ctx.state) == "table" then
					ctx.state.hitpoints_decay = data or (ctx.state.health_info and ctx.state.health_info.health_decay) or 0
				end
			end
		end,
	}
	BP._hook_acc = 2.0
	WorldManager:update(1 / 60)

	local sc_pri = make_unit("sc_pri", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_assaultrifle_01")
	sc_pri._owned = true
	local sc_lau = make_unit("sc_lau", 0, 0, { equipment = {}, launcher = {} }, "equipment/wep_mortar_01")
	sc_lau._owned = true
	local sc_beam = make_unit("sc_beam", 0, 0, { equipment = {}, beamweapon = {} }, "equipment/wep_laserrifle_01")
	sc_beam._owned = true
	local sc_h = { is_dead = false, hitpoints = 100, max_hitpoints = 100, hitpoints_decay = -2.0, health_info = { health_decay = -2.0 } }
	local sc_inv = { primary_weapon = sc_pri, sidearm_weapon = sc_beam, support_weapon = sc_lau, current_weapon = sc_pri, num_grenades = 1 }
	local sc_u = make_unit("sc_u", 0, 0, { character = {}, health = sc_h, inventory = sc_inv }, "characters/helldiver")
	sc_u._owned = true

	local sc_pri_wi = { reload_duration = 2.0, reload_duration_fast = 1.0 }
	local sc_lau_wi = { reload_duration = 4.5, reload_duration_fast = 4.5 }
	local sc_beam_wi = { reload_duration = 3.0 }
	_cur_game_state.entity_manager.component_name_to_contexts.firearm = {
		master = { [sc_pri] = { state = { weapon_info = sc_pri_wi, reload_duration = 2.0, reload_time = -1 }, settings = { weapon_info = sc_pri_wi } } },
	}
	_cur_game_state.entity_manager.component_name_to_contexts.launcher = {
		master = { [sc_lau] = { state = { weapon_info = sc_lau_wi, reload_duration = 4.5, reload_time = -1 }, settings = { weapon_info = sc_lau_wi } } },
	}
	_cur_game_state.entity_manager.component_name_to_contexts.beamweapon = {
		master = { [sc_beam] = { state = { weapon_info = sc_beam_wi, reload_duration = 3.0, reload_time = -1 }, settings = { weapon_info = sc_beam_wi } } },
	}
	_cur_game_state.players = {
		{ player_go = {
			exists = function() return true end,
			owned = function() return true end,
			has = function(_, k) return k == "avatar_unit" or k == "index" or k == "research_samples" end,
			get = function(_, k)
				if k == "avatar_unit" then return sc_u end
				return 0
			end,
		} },
	}
	BL.get_unit_perk = function(u)
		if u == sc_u then return "perk_scavenger" end
		return nil
	end
	BP.match_samples = 0
	_cur_game_state.generated_level = { seed = 12, mission_type_name = "mission" }

	for _ = 1, 15 do WorldManager:update(1 / 60) end
	local pri_st = _cur_game_state.entity_manager.component_name_to_contexts.firearm.master[sc_pri].state
	local lau_st = _cur_game_state.entity_manager.component_name_to_contexts.launcher.master[sc_lau].state
	local beam_st = _cur_game_state.entity_manager.component_name_to_contexts.beamweapon.master[sc_beam].state
	check(approx(BP.get_scavenger_regen_mult(sc_u, _cur_game_state), 0.85)
		and approx(BP.get_scavenger_reload_mult(sc_u, _cur_game_state), 0.85)
		and approx(sc_h.hitpoints_decay, -2.0 * 0.85)
		and approx(pri_st.weapon_info.reload_duration, 2.0 / 0.85)
		and approx(pri_st.weapon_info.reload_duration_fast, 1.0 / 0.85)
		and approx(lau_st.weapon_info.reload_duration, 4.5 / 0.85)
		and approx(beam_st.reload_duration, 3.0 / 0.85),
		"8B: Scavenger 0-sample applies 0.85x regen (-1.7/s) and 0.85x reload speed across firearm/launcher/beamweapon")

	-- do_heal 缩放 & set_health_decay 负值缩放、正值倒地失血绝不放大
	heal_log = {}
	HealthComponent:command_master(sc_u, { state = sc_h }, "do_heal", 20)
	check(approx(heal_log[1], 20 * 0.85), "8B: Scavenger 0-sample scales do_heal by 0.85x (20->17)")
	HealthComponent:command_master(sc_u, { state = sc_h }, "set_health_decay", 5.0)
	BP.apply_scavenger_regen(sc_u, _cur_game_state)
	check(approx(sc_h.hitpoints_decay, 5.0), "8B: positive downed bleedout (+5.0) is NEVER amplified by Scavenger")
	HealthComponent:command_master(sc_u, { state = sc_h }, "set_health_decay", nil)
	check(approx(sc_h.hitpoints_decay, -2.0 * 0.85), "8B: reviving (set_health_decay nil -> default -2) resumes scaled Scavenger regen")

	-- 拾取 10 样本 -> 115%（1.15x）换弹速度与回血速度
	BP.match_samples = 9
	local smp_sc = make_unit("sample_sc_10", 1, 1, {})
	StateGame.on_research_sample_picked_up(_cur_game_state, smp_sc)
	check(BP.match_samples == 10
		and approx(sc_h.hitpoints_decay, -2.0 * 1.15)
		and approx(pri_st.weapon_info.reload_duration, 2.0 / 1.15)
		and approx(lau_st.weapon_info.reload_duration, 4.5 / 1.15)
		and approx(beam_st.reload_duration, 3.0 / 1.15),
		"8B: picking up 10th sample immediately updates Scavenger regen & reload speed to 1.15x")

	-- 无样本地图（genocide）固定 110%
	BP.match_samples = 0
	_cur_game_state.generated_level = { seed = 999, mission_type_name = "genocide" }
	for _ = 1, 15 do WorldManager:update(1 / 60) end
	heal_log = {}
	HealthComponent:command_master(sc_u, { state = sc_h }, "do_heal", 20)
	check(approx(sc_h.hitpoints_decay, -2.0 * 1.10)
		and approx(heal_log[1], 20 * 1.10)
		and approx(pri_st.weapon_info.reload_duration, 2.0 / 1.10)
		and approx(lau_st.weapon_info.reload_duration, 4.5 / 1.10)
		and approx(beam_st.reload_duration, 3.0 / 1.10),
		"8B: no-sample map locks Scavenger regen, do_heal, and reload speed at 110%")

	-- 关闭后无损还原
	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
	check(approx(sc_h.hitpoints_decay, -2.0)
		and approx(pri_st.weapon_info.reload_duration, 2.0)
		and approx(lau_st.weapon_info.reload_duration, 4.5)
		and approx(beam_st.reload_duration, 3.0),
		"8B: disabling restores vanilla regen (-2.0) and reload durations across all weapon types")

	-- 8C) 装填大师脱手 5s 自动换弹：多发(<50%)、>=50%不触发、手持不触发、切回重置、单发背包、逐发填装、激光过热、载具绝不受影响
	_cmod_params.better_gear_balance = true
	_cur_game_state.generated_level = { seed = 12, mission_type_name = "mission" }

	local rm_cmds = {}
	local rm_slave_cmds = {}
	local orig_qcm = EntityAux.queue_command_master
	local orig_qcs = EntityAux.queue_command_slave
	EntityAux.queue_command_master = function(u, comp, cmd, val)
		rm_cmds[#rm_cmds + 1] = { u = u, comp = comp, cmd = cmd, val = val }
		if cmd == "set_ammo" and type(val) == "table" then
			local m = _cur_game_state.entity_manager.component_name_to_contexts[comp]
			local st = m and m.master and m.master[u] and m.master[u].state
			if type(st) == "table" then
				if val.num_mags ~= nil then st.num_mags = val.num_mags end
				if val.num_rounds ~= nil then
					if comp == "beamweapon" then st.heat = val.num_rounds else st.rounds = val.num_rounds end
				end
			end
		elseif cmd == "backpack_used" and u and u._comps and u._comps.ammo_backpack then
			u._comps.ammo_backpack.num_uses = math.max(0, (u._comps.ammo_backpack.num_uses or 0) - (tonumber(val) or 1))
		end
	end
	EntityAux.queue_command_slave = function(u, comp, cmd, val)
		rm_slave_cmds[#rm_slave_cmds + 1] = { u = u, comp = comp, cmd = cmd, val = val }
	end

	local rm_pri = make_unit("rm_pri", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_shotgun_01")
	rm_pri._owned = true
	local rm_side = make_unit("rm_side", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_pistol_01")
	rm_side._owned = true
	local rm_sup = make_unit("rm_sup", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_mg_01")
	rm_sup._owned = true
	local rm_veh_arm = make_unit("rm_veh_arm", 0, 0, { firearm = {} }, "gameobjects/gameobject_mechsuit_02_autocannon_arm")
	rm_veh_arm._owned = true

	local rm_pri_st = { magazine_capacity = 12, rounds = 5, num_mags = 4, infinite_mags = false, reload_time = -1, weapon_info = { magazine_capacity = 12, attributes = {} } }
	local rm_side_st = { magazine_capacity = 10, rounds = 5, num_mags = 4, infinite_mags = false, reload_time = -1, weapon_info = { magazine_capacity = 10, attributes = {} } }
	local rm_sup_st = { magazine_capacity = 200, rounds = 20, num_mags = 2, infinite_mags = false, reload_time = -1, weapon_info = { magazine_capacity = 200, attributes = {} } }
	local rm_veh_st = { magazine_capacity = 125, rounds = 10, num_mags = 2, infinite_mags = false, reload_time = -1, weapon_info = { magazine_capacity = 125, attributes = {} } }

	_cur_game_state.entity_manager.component_name_to_contexts.firearm = {
		master = {
			[rm_pri] = { state = rm_pri_st, settings = { weapon_info = rm_pri_st.weapon_info } },
			[rm_side] = { state = rm_side_st, settings = { weapon_info = rm_side_st.weapon_info } },
			[rm_sup] = { state = rm_sup_st, settings = { weapon_info = rm_sup_st.weapon_info } },
			[rm_veh_arm] = { state = rm_veh_st, settings = { weapon_info = rm_veh_st.weapon_info } },
		},
	}

	local rm_inv = {
		primary_weapon = rm_pri,
		sidearm_weapon = rm_side,
		support_weapon = rm_sup,
		current_weapon = rm_sup, -- 手里拿着支援武器：检测主武器(5/12 <50%)与副武器(5/10 ==50%)
	}
	local rm_u = make_unit("rm_u", 0, 0, { character = { current_weapon = rm_sup }, health = { is_dead = false }, inventory = rm_inv }, "characters/helldiver")
	rm_u._owned = true
	_cur_game_state.players = {
		{ player_go = {
			exists = function() return true end,
			owned = function() return true end,
			has = function(_, k) return k == "avatar_unit" or k == "index" end,
			get = function(_, k) return k == "avatar_unit" and rm_u or 0 end,
		} },
	}
	BL.get_unit_perk = function(u)
		if u == rm_u then return "perk_reload_master" end
		return nil
	end
	BP.rm_holster_timers = {}

	-- 4.5s 时：主武器仍在计时，未提前换弹；切回主武器立即重置计时！
	for _ = 1, 9 do BP.update_rm_holster_autoreload(_cur_game_state, 0.5) end
	check(rm_pri_st.rounds == 5 and rm_pri_st.num_mags == 4 and approx(BP.rm_holster_timers[rm_pri], 4.5)
		and BP.rm_holster_timers[rm_side] == nil and BP.rm_holster_timers[rm_sup] == nil,
		"8C: at 4.5s only holstered <50% primary is ticking; 50% sidearm & in-hand support do NOT tick")

	-- 切回主武器手里：立即清零计时器
	rm_inv.current_weapon = rm_pri
	BP.update_rm_holster_autoreload(_cur_game_state, 0.5)
	check(BP.rm_holster_timers[rm_pri] == nil and rm_pri_st.rounds == 5,
		"8C: switching primary back into hand resets its 5s timer immediately")

	-- 切回支援武器：重新累计满 5.0s 后主武器自动耗 1 弹匣换满，副武器(50%)与手持支援武器、载具武器均不受影响
	rm_inv.current_weapon = rm_sup
	rm_cmds = {}
	rm_slave_cmds = {}
	for _ = 1, 9 do BP.update_rm_holster_autoreload(_cur_game_state, 0.5) end
	check(rm_pri_st.rounds == 5 and rm_pri_st.num_mags == 4, "8C: after reset, 4.5s is still not enough")
	BP.update_rm_holster_autoreload(_cur_game_state, 0.5)
	check(rm_pri_st.rounds == 12 and rm_pri_st.num_mags == 3 and BP.rm_holster_timers[rm_pri] == nil
		and rm_side_st.rounds == 5 and rm_side_st.num_mags == 4
		and rm_sup_st.rounds == 20 and rm_sup_st.num_mags == 2
		and rm_veh_st.rounds == 10 and rm_veh_st.num_mags == 2
		and #rm_slave_cmds == 1 and rm_slave_cmds[1].u == rm_pri and rm_slave_cmds[1].cmd == "reload_done",
		"8C: at full 5.0s holstered primary (<50%) auto-reloads & consumes 1 mag; 50% sidearm, in-hand support, and vehicle weapon untouched")

	-- 手里拿主武器时：检测脱手支援武器（20/200 < 50%）与副武器（改成 4/10 < 50%），5s 后两者均自动换弹
	rm_inv.current_weapon = rm_pri
	rm_side_st.rounds = 4
	for _ = 1, 10 do BP.update_rm_holster_autoreload(_cur_game_state, 0.5) end
	check(rm_sup_st.rounds == 200 and rm_sup_st.num_mags == 1
		and rm_side_st.rounds == 10 and rm_side_st.num_mags == 3,
		"8C: holding primary auto-reloads holstered support (<50%) and sidearm (<50%) after 5s")

	-- 单发背包武器（RL-112）+ 逐发武器（制裁者 add_single_rounds）+ 激光过热/未过热
	local rm_rpg = make_unit("rm_rpg", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_rpg_01")
	rm_rpg._owned = true
	local rm_rpg_bp = make_unit("rm_rpg_bp", 0, 0, { ammo_backpack = { num_uses = 4 } }, "equipment/wep_rpg_backpack_01")
	rm_rpg_bp._owned = true
	local rm_pun = make_unit("rm_pun", 0, 0, { equipment = {}, firearm = {} }, "equipment/wep_shotgun_02")
	rm_pun._owned = true
	local rm_las = make_unit("rm_las", 0, 0, { equipment = {}, beamweapon = {} }, "equipment/wep_laserrifle_01")
	rm_las._owned = true

	local rm_rpg_st = {
		magazine_capacity = 1, rounds = 0, num_mags = 0, assisted_reload = true, backpack_for_reload = rm_rpg_bp, reload_time = -1,
		weapon_info = { magazine_capacity = 1, attributes = { assisted_reload = true, self_reload_required_item = "equipment/wep_rpg_backpack_01" } },
	}
	local rm_pun_st = {
		magazine_capacity = 6, rounds = 2, num_mags = 20, infinite_mags = false, reload_time = -1,
		weapon_info = { magazine_capacity = 6, attributes = { add_single_rounds = true } },
	}
	local rm_las_st = { heat = 0.8, overheated = false, reloadable = false, num_mags = 3, reload_time = -1, weapon_info = {} }
	_cur_game_state.entity_manager.component_name_to_contexts.firearm.master[rm_rpg] = { state = rm_rpg_st, settings = { weapon_info = rm_rpg_st.weapon_info } }
	_cur_game_state.entity_manager.component_name_to_contexts.firearm.master[rm_pun] = { state = rm_pun_st, settings = { weapon_info = rm_pun_st.weapon_info } }
	_cur_game_state.entity_manager.component_name_to_contexts.beamweapon.master[rm_las] = { state = rm_las_st, settings = { weapon_info = rm_las_st.weapon_info } }

	rm_inv.primary_weapon = rm_pun
	rm_inv.sidearm_weapon = rm_las
	rm_inv.support_weapon = rm_rpg
	rm_inv.backpack = rm_rpg_bp
	rm_inv.current_weapon = rm_side -- 拿其他武器在手，使三把测试枪均处于脱手状态
	for _ = 1, 10 do BP.update_rm_holster_autoreload(_cur_game_state, 0.5) end
	check(rm_rpg_st.rounds == 1 and rm_rpg_bp._comps.ammo_backpack.num_uses == 3,
		"8C: holstered empty RL-112 consumes 1 rocket from worn RPG backpack after 5s")
	check(rm_pun_st.rounds == 6 and rm_pun_st.num_mags == 16,
		"8C: holstered single-shell shotgun (<50%, 2/6) consumes exactly 4 shells from reserve (20->16)")
	check(rm_las_st.num_mags == 3 and approx(rm_las_st.heat, 0.8),
		"8C: non-overheated beamweapon cools naturally and does NOT waste ICE heatsink")

	rm_las_st.heat = 1.0
	rm_las_st.overheated = true
	rm_las_st.reloadable = true
	for _ = 1, 10 do BP.update_rm_holster_autoreload(_cur_game_state, 0.5) end
	check(rm_las_st.num_mags == 2 and rm_las_st.heat == 0 and rm_las_st.overheated == false,
		"8C: overheated holstered beamweapon swaps 1 ICE heatsink after 5s")

	EntityAux.queue_command_master = orig_qcm
	EntityAux.queue_command_slave = orig_qcs
	HealthComponent = saved_hc
	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
end

-- ============================================================================
-- 9. 轨道激光炮 HomingComponent 死单位异步 PhysX 回调防崩 + 独立零向量防崩（2026-12-18）
-- ============================================================================
do
	local saved_hc = rawget(_G, "HomingComponent")
	local saved_v3a = rawget(_G, "Vector3Aux")
	local saved_qa = rawget(_G, "QuaternionAux")
	local saved_q = rawget(_G, "Quaternion")
	local saved_v3 = rawget(_G, "Vector3")

	Vector3 = function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
	Vector3Aux = {
		unbox = function(b) return { x = b.x or 0, y = b.y or 0, z = b.z or 0 } end,
		box = function(dst, v)
			dst = dst or {}
			dst.x, dst.y, dst.z = v.x, v.y, v.z
			return dst
		end,
	}
	Quaternion = {
		look = function(v)
			local l2 = (v.x or 0) * (v.x or 0) + (v.y or 0) * (v.y or 0) + (v.z or 0) * (v.z or 0)
			if l2 < 1e-8 then error("C++ assertion failed: Quaternion.look(0,0,0)") end
			return { x = v.x, y = v.y, z = v.z, w = 1 }
		end,
		normalize = function(q) return q end,
	}
	QuaternionAux = {
		box = function(dst, q) return q end,
	}

	local orig_cb_calls = 0
	local um_checked_nonzero = false
	HomingComponent = {
		setup_master = function(self, unit, ctx, data)
			ctx.state.nearby_targets_callback = function(actors)
				orig_cb_calls = orig_cb_calls + 1
				-- 模拟原版回调：对已销毁单位无条件调 Unit.world_rotation 会 C++ 崩
				if not Unit.alive(unit) then
					error("C++ crash: Unit.world_rotation on dead orbital_strike unit")
				end
				ctx.state.nearby_targets = actors or {}
			end
		end,
		update_masters = function(self, entities, dt, a1)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				if st and st.homing_info and not st.homing_info.rotate_with_velocity then
					local v = st.velocity
					Quaternion.look(Vector3(v.x, v.y, 0))
					if st.target_unit and Unit.alive(st.target_unit) then
						local tp = Unit.world_position(st.target_unit, 0)
						local dx, dy = tp.x - st.position.x, tp.y - st.position.y
						Quaternion.look(Vector3(dx, dy, 0))
					end
					um_checked_nonzero = true
				end
			end
		end,
	}

	_cmod_params.better_gear_balance = true
	for _ = 1, 3 do WorldManager:update(0.4) end

	-- 9A) 轨道激光炮死单位异步回调（模拟到期销毁后下一帧 PhysX overlap 回调触发）：绝不能调 orig_cb
	local orb_u = make_unit("orb1", 10, 10, {}, "gameobjects/orbital_strike")
	local obj_u = make_unit("aa_gun", 15, 10, { health = { is_dead = false } }, "objectives/cyborg_aa_gun")
	_cur_game_state.entity_manager.component_name_to_contexts.objective_destroy_object = {
		master = { [obj_u] = { state = { mission_state = "pending" } } },
		slave = {},
	}
	local orb_st = {
		alive_timer = 10.0,
		has_exploded = false,
		position = { x = 10, y = 10, z = 0 },
		velocity = { x = 0, y = 0, z = 0 },
		homing_info = { check_for_targets_radius = 30, rotate_with_velocity = false, max_velocity = 6 },
	}
	local orb_ctx = { state = orb_st }
	HomingComponent:setup_master(orb_u, orb_ctx, {})

	-- 存活且 alive_timer > 0：正常调用原版回调并锁定射程内防空炮目标
	orb_st.nearby_targets_callback({})
	check(orig_cb_calls == 1 and orb_st.target_unit == obj_u and orb_st.has_target == true,
		"9A: alive orbital_strike callback invokes orig_cb and locks pending objective")

	-- alive_timer <= 0（到期同帧排队销毁）：直接早退，不再调原版回调
	orb_st.alive_timer = 0
	orb_st.nearby_targets_callback({})
	check(orig_cb_calls == 1, "9A: expiring orbital_strike (alive_timer<=0) skips orig_cb")

	-- has_exploded == true：直接早退
	orb_st.alive_timer = 5.0
	orb_st.has_exploded = true
	orb_st.nearby_targets_callback({})
	check(orig_cb_calls == 1, "9A: exploded orbital_strike skips orig_cb")

	-- Unit 刚销毁（Unit.alive == false）：直接早退不崩
	orb_st.has_exploded = false
	orb_u._alive = false
	local ok_dead_cb = pcall(orb_st.nearby_targets_callback, {})
	check(ok_dead_cb and orig_cb_calls == 1, "9A: destroyed orbital_strike unit callback returns safely without calling orig_cb")

	-- 9B) 即使关闭 better_gear 平衡，普通追踪弹（如突击队火箭）销毁后回调同样受死单位护栏保护
	_cmod_params.better_gear_balance = false
	local mis_u = make_unit("mls_missile", 0, 0, {}, "equipment/wep_missile_01")
	local mis_ctx = { state = { alive_timer = 4.0, has_exploded = false, homing_info = { rotate_with_velocity = true } } }
	HomingComponent:setup_master(mis_u, mis_ctx, {})
	mis_u._alive = false
	local ok_mis_cb = pcall(mis_ctx.state.nearby_targets_callback, {})
	check(ok_mis_cb and orig_cb_calls == 1, "9B: non-orbital homing unit also guarded against dead-unit PhysX callback when BG off")

	-- 9C) 独立零向量护栏：未加载 custom_modifiers 时，velocity=(0,0,0) 且与目标重合，update_masters 也不会崩 Quaternion.look(0,0,0)
	local orb2 = make_unit("orb2", 15, 10, {}, "gameobjects/orbital_strike")
	local orb2_st = {
		alive_timer = 8.0,
		has_exploded = false,
		target_unit = obj_u,
		target_unit_health_state = obj_u._comps.health,
		position = { x = 15, y = 10, z = 0 },
		velocity = { x = 0, y = 0, z = 0 },
		homing_info = { check_for_targets_radius = 30, rotate_with_velocity = false, max_velocity = 6 },
	}
	local ok_um, err_um = pcall(HomingComponent.update_masters, HomingComponent, { [orb2] = { state = orb2_st } }, 0.016, nil)
	check(ok_um and um_checked_nonzero, "9C: standalone HomingComponent.update_masters guards Quaternion.look(0,0,0): " .. tostring(err_um))

	_cur_game_state.entity_manager.component_name_to_contexts.objective_destroy_object = nil
	HomingComponent, Vector3Aux, QuaternionAux, Quaternion, Vector3 = saved_hc, saved_v3a, saved_qa, saved_q, saved_v3
end

print(string.format("BETTER_GEAR_SPLIT_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
