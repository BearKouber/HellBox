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

	-- 4B) 太刀挥砍（不带强臂）：威力=300（<=首领 300 护甲，0 伤；<坦克 1000 护甲，0 伤）、命中全部 3 敌各 1 次、跳过队友、dmg_data 独立浅拷贝
	dmg_log = {}
	zero_first = true
	local st_saber = { wielder = p_unit, melee_info = saber_tbl.melee_info, extra_melee_power = 0, melee_hit = false }
	mc_inst:overlap_callback(
		{ w_saber, { state = st_saber, settings = saber_tbl } },
		{ { unit = e1 }, { unit = e1 }, { unit = ally }, { unit = e2 }, { unit = e3 } }
	)
	zero_first = false
	check(#dmg_log == 3 and dmg_log[1].target == e1 and dmg_log[2].target == e2 and dmg_log[3].target == e3
		and dmg_log[1].data ~= dmg_log[2].data and dmg_log[2].power == 300 and dmg_log[3].power == 300
		and not dmg_log[2].data.ignore_armor and not dmg_log[2].data.armorpiercing
		and math.max(0, dmg_log[2].power - 300) == 0
		and st_saber.melee_hit == true and rawget(mc_inst, "do_damage") == nil,
		"4B: saber without Strong Arm has power=300 (0 dmg vs Warlord 300 armor), hits all 3 enemies once, skips ally")

	-- 4C) 太刀仅扫到队友 -> 0 伤害且撤销假 melee_hit
	dmg_log = {}
	st_saber.melee_hit = false
	mc_inst:overlap_callback({ w_saber, { state = st_saber, settings = saber_tbl } }, { { unit = ally } })
	check(#dmg_log == 0 and st_saber.melee_hit == false, "4C: ally-only saber sweep deals 0 dmg and keeps melee_hit=false")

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

	-- 5A) 阵地核心玩家全部 5 种防御塔：master + slave 均 uses_left=nil 且 loadout_info.num_uses=nil，冷却保持原版 180/120
	for i = 1, 5 do
		local ms = fc_m_inv.stratagems[i]
		local ss = fc_s_inv.stratagems[i]
		check(ms.uses_left == nil and ms.loadout_info.num_uses == nil,
			"5A master: fortress core turret slot " .. i .. " (" .. STRATS[i].name .. ") has unlimited uses")
		check(ss.uses_left == nil and ss.loadout_info.num_uses == nil,
			"5A slave: fortress core turret slot " .. i .. " HUD shows unlimited uses")
		check(ms.loadout_info.cooldown_time == STRATS[i].cooldown_time,
			"5A cd: turret slot " .. i .. " keeps vanilla cooldown_time=" .. tostring(STRATS[i].cooldown_time))
	end
	check(hud_rebuilds >= 1, "5A: HUD gui objects refreshed after clearing turret uses_left")

	-- 5B) 非防御塔绿战备（地雷/铁丝网）与红/蓝战备不被误改为无限次数
	check(fc_m_inv.stratagems[6].uses_left == 5 and fc_m_inv.stratagems[7].uses_left == 5 and fc_m_inv.stratagems[9].uses_left == 1,
		"5B: non-turret stratagems (mines, barricade, mech) keep their original uses_left")

	-- 5C) 同局未装备阵地核心的队友 & 全局 LoadoutSettings.stratagems 绝不被污染
	check(other_inv.stratagems[1].uses_left == 3 and other_inv.stratagems[2].uses_left == 3,
		"5C: non-fortress teammate turrets still have 3 uses")
	check(STRATS[1].num_uses == 3 and STRATS[4].num_uses == 3 and STRATS[5].num_uses == 3,
		"5C: global LoadoutSettings.stratagems tables untouched")

	-- 5D) 阵地核心玩家扔出防御塔后：uses_left 保持 nil（不消耗次数），cooldown_timer 精确为原版正常 CD（180s / 120s）
	InventoryComponent:command_master(fc_u, { state = fc_m_inv }, "throw_stratagem", 1)
	InventoryComponent:command_master(fc_u, { state = fc_m_inv }, "throw_stratagem", 2)
	check(fc_m_inv.stratagems[1].uses_left == nil and fc_m_inv.stratagems[1].cooldown_timer == 180,
		"5D: throwing minigun turret consumes 0 uses and starts normal 180s cooldown, got cd=" .. tostring(fc_m_inv.stratagems[1].cooldown_timer))
	check(fc_m_inv.stratagems[2].uses_left == nil and fc_m_inv.stratagems[2].cooldown_timer == 120,
		"5D: throwing Mk3 railcannon turret consumes 0 uses and starts normal 120s cooldown, got cd=" .. tostring(fc_m_inv.stratagems[2].cooldown_timer))

	-- 5D2) 非阵地核心队友扔出炮台：正常扣减次数 3 -> 2
	InventoryComponent:command_master(other_u, { state = other_inv }, "throw_stratagem", 1)
	check(other_inv.stratagems[1].uses_left == 2 and other_inv.stratagems[1].cooldown_timer == 180,
		"5D2: non-fortress teammate throwing turret decrements uses 3->2 and starts 180s cd")

	-- 5E) 关闭「更好的战备平衡」后自动还原原版 uses_left 与 loadout_info
	_cmod_params.better_gear_balance = false
	WorldManager:update(1 / 60)
	check(fc_m_inv.stratagems[1].uses_left == 3 and fc_m_inv.stratagems[1].loadout_info == STRATS[1]
		and fc_s_inv.stratagems[1].uses_left == 3 and fc_s_inv.stratagems[1].loadout_info == STRATS[1],
		"5E: disabling balance restores turret uses_left=3 and vanilla loadout_info on master & slave")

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
	PatrolManager = {
		init_host = function(self, diff, race)
			self.mission_difficulty = diff
			self.mission_enemy = race
			self.max_num_patrol_units = (race == "bugs" and 9) or (race == "cyborgs" and 8) or 6
		end,
		update_host = function() end,
		spawn_patrol = function(self, patrol)
			local info = patrol.patrol_settings.group_info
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

	-- 6B) 仅开怪物平衡、关战备平衡：敌军表数值 & 多人移速生效，战备表完全还原
	_cmod_params.better_gear_balance = false
	_cmod_params.better_enemy_balance = true
	BG._mpspd_acc = 1.0
	WorldManager:update(1 / 60)
	check(BG.applied == false and BG.enemy_applied == true, "6B: enemy balance works independently of gear balance")
	check(approx(cyb_shield_tbl.enemy_info.power, 1.5) and cyb_shield_tbl.enemy_info.attack_range_shoot_max == 15
		and approx(cyb_shield_tbl.enemy_info.z_direction, 0.58),
		"6B: cyborg Legionnaire grenade buff applied")
	check(ill_obs_tbl.health_info.health == 63, "6B: illuminate HP +25% applied (50 -> 63), got " .. tostring(ill_obs_tbl.health_info.health))
	check(approx(cyb_shield_tbl.enemy_info.movement_speed, 4.5 * 1.25), "6B: MP enemy speed +25% applied")

	-- 6C) 全三族 N12~N15 1+0 ~ 1+3 并行附加编组（保留原巡逻内容 + 不污染 EnemyGroupSettings + 复用 spawn_layer 抬高上限）
	local race_cases = {
		{ race = "bugs", group = "bug_scout_jumping_x3", orig_patrol = 9, leader = "characters/bug_warrior/bug_warrior_commander", escort = "characters/bug_warrior/bug_warrior_elite" },
		{ race = "cyborgs", group = "cyborg_soldiers_shield_x4", orig_patrol = 8, leader = "characters/cyborg_hulk/cyborg_hulk", escort = "characters/cyborg_berserker/cyborg_berserker_elite" },
		{ race = "illuminates", group = "illuminate_observer_obsidian_x1", orig_patrol = 6, leader = "characters/illuminate_illusionist/illuminate_illusionist", escort = "characters/illuminate_trickster/illuminate_trickster" },
	}
	for _, rc in ipairs(race_cases) do
		for diff = 12, 15 do
			local want_escort = diff - 12
			local want_extra = 1 + want_escort
			local want_cap = 16 + want_extra * 3 + 8
			local pm = setmetatable({}, { __index = PatrolManager })
			_cur_game_state.patrol_manager = pm
			_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
			_cur_game_state.generated_level = { seed = diff, mission_type_name = "mission" }
			pm:init_host(diff, rc.race)
			check(pm.max_num_patrol_units == rc.orig_patrol + want_extra * 3,
				string.format("6C %s N%d: patrol cap scaled to %d, got %s", rc.race, diff, rc.orig_patrol + want_extra * 3, tostring(pm.max_num_patrol_units)))
			local layer = C.build_spawn_layer(_cur_game_state)
			check(layer.cap == want_cap,
				string.format("6C %s N%d: spawn_layer.cap=%d (headroom=%d), got %s", rc.race, diff, want_cap, want_cap - pm.max_num_patrol_units, tostring(layer.cap)))
			seen_spawn_units = nil
			local ok_sp = pm:spawn_patrol({ patrol_settings = { group_info = rc.group } })
			check(ok_sp == true and type(seen_spawn_units) == "table", "6C " .. rc.race .. " N" .. diff .. ": spawn_patrol succeeded")
			local want_len = (want_escort > 0) and 3 or 2
			check(#seen_spawn_units == want_len
				and seen_spawn_units[1].unit_path == EnemyGroupSettings[rc.group].units[1].unit_path
				and seen_spawn_units[2].unit_path == rc.leader and seen_spawn_units[2].amount == 1
				and (want_escort == 0 or (seen_spawn_units[3].unit_path == rc.escort and seen_spawn_units[3].amount == want_escort)),
				string.format("6C %s N%d: preserves vanilla patrol + 1 leader + %d escorts", rc.race, diff, want_escort))
			check(#EnemyGroupSettings[rc.group].units == 1,
				"6C " .. rc.race .. " N" .. diff .. ": global EnemyGroupSettings not mutated")
		end
	end

	-- 6D) 防卡重甲：警报波次排队且场上敌军 >= cap - 10 时巡逻让路（return false）
	local pm_y = setmetatable({}, { __index = PatrolManager })
	_cur_game_state.patrol_manager = pm_y
	_cur_game_state.generated_level = { seed = 15, mission_type_name = "mission" }
	pm_y:init_host(15, "bugs")
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 36
	local fake_enemies = {}
	for i = 1, 27 do
		fake_enemies[make_unit("fe" .. i, i, 0, {})] = true
	end
	_cur_game_state.entity_manager.get_slave_entities = function(_, comp)
		return comp == "enemy" and fake_enemies or {}
	end
	_cur_game_state.encounter_manager = { selected_waves = { { name = "heavy_wave" } }, active_events = {} }
	seen_spawn_units = nil
	local yielded = pm_y:spawn_patrol({ patrol_settings = { group_info = "bug_scout_jumping_x3" } })
	check(yielded == false and seen_spawn_units == nil, "6D: patrol yields (returns false) during active alert when field enemies >= cap-10")

	-- 6E) N11 低难度与非普通任务图(报复关)不抬上限、不加巡逻精锐；关闭怪物平衡 100% 还原
	_cur_game_state.encounter_manager = { selected_waves = {}, active_events = {} }
	_cur_game_state.generated_level = { seed = 11, mission_type_name = "mission" }
	pm_y:init_host(11, "bugs")
	check(C.build_spawn_layer(_cur_game_state).cap == 0 and pm_y.max_num_patrol_units == 9, "6E: N11 stays vanilla")
	_cur_game_state.generated_level = { seed = 999, mission_type_name = "genocide" }
	check(C.build_spawn_layer(_cur_game_state).cap == 0, "6E: genocide map cap untouched")

	_cmod_params.better_enemy_balance = false
	BG._mpspd_acc = 1.0
	WorldManager:update(1 / 60)
	check(BG.enemy_applied == false and approx(cyb_shield_tbl.enemy_info.power, 1.0)
		and ill_obs_tbl.health_info.health == 50 and approx(cyb_shield_tbl.enemy_info.movement_speed, 4.5),
		"6F: disabling better_enemy_balance restores 100% vanilla enemy stats & speed")
	pm_y:update_host(1 / 60)
	check(pm_y.max_num_patrol_units == 9, "6F: disabling better_enemy_balance restores vanilla max_num_patrol_units")
end

print(string.format("BETTER_GEAR_SPLIT_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
