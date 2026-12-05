-- 离线校验：HellBox 批次 3 B/C/D 部分（mod/src/weapon_params.lua 控件层 + hellbox_controls_weapon.lua K07/K08/K09 + hellbox_controls_ammo.lua K10/K11 + better_gear.lua 手雷上限协调）
-- 用法：luajit.exe tools/hellbox_weapon_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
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
-- 公共假环境（屏蔽真实 APPDATA；核心武器组件延后定义以测踩坑 #1 晚到补装）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 100.0
Application = {
	time_since_launch = function() return SIM_TIME end,
}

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

Quaternion = setmetatable({
	identity = function() return { fx = 1, fy = 0, fz = 0 } end,
	forward = function(q) return { x = q.fx or 1, y = q.fy or 0, z = q.fz or 0 } end,
}, { __call = function(_, fx, fy) return { fx = fx or 1, fy = fy or 0, fz = 0 } end })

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

local FLOW_EVENTS = {}
local CMD_LOG = {}
local MOVER_GROUND = true

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	get_data = function(u, k) return u and u._data and u._data[k] end,
	world_position = function(u) return { x = u.x or 0, y = u.y or 0, z = 0 } end,
	world_rotation = function(u) return u._rot or { fx = 1, fy = 0, fz = 0 } end,
	is_a = function(u, path) return type(u) == "table" and u._path == path end,
	mover = function(u) return type(u) == "table" and u._mover or nil end,
	flow_event = function(u, ev)
		FLOW_EVENTS[#FLOW_EVENTS + 1] = { u = u, ev = ev }
	end,
}

Mover = {
	standing_frames = function(m)
		if type(m) == "table" and m.standing ~= nil then return m.standing end
		return MOVER_GROUND and 5 or 0
	end,
}

local SETTINGS_BY_PATH = {}
LuaSettingsManager = {
	get_settings_by_unit_path = function(self, path)
		return SETTINGS_BY_PATH[path]
	end,
	get_settings_by_unit = function(self, u)
		return type(u) == "table" and u._base_settings or (type(u) == "table" and u._settings or nil)
	end,
	get_modified_settings = function(self, path, upg)
		return SETTINGS_BY_PATH[path] or { weapon_info = { magazine_capacity = 30 } }
	end,
}

local TIMPANI_EVENTS = {}
TimpaniWorld = {
	trigger_event = function(tw, name)
		TIMPANI_EVENTS[#TIMPANI_EVENTS + 1] = { name = name, param = nil }
		return #TIMPANI_EVENTS
	end,
	set_parameter = function(tw, id, k, v)
		if TIMPANI_EVENTS[id] then TIMPANI_EVENTS[id].param = { k = k, v = v } end
	end,
}

ProvinggroundsConditions = {
	get_random_upgraded_primary_weapon_by_filter = function(filter, upgrades, cur_path)
		return { unit_path = "equipment/wep_assaultrifle_02" }, 3
	end,
}

LoadoutSettings = {
	get_upgraded_settings = function(unit, upg)
		if type(unit) == "table" then
			if upg and type(unit._upg_settings) == "table" and unit._upg_settings[upg] then
				return unit._upg_settings[upg]
			end
			return unit._settings
		end
		return nil
	end,
}

local cur_state = nil
local cur_state_name = "menu"

EntityAux = {
	has_component = function(u, c)
		return type(u) == "table" and type(u._comps) == "table" and u._comps[c] == true
	end,
	has_component_master = function(u, c)
		if cur_state and cur_state.entity_manager then
			local grp = cur_state.entity_manager.component_name_to_contexts[c]
			if grp and grp.master and grp.master[u] then return true end
		end
		return type(u) == "table" and type(u._mstates) == "table" and u._mstates[c] ~= nil
	end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
	state = function(u, c)
		if cur_state and cur_state.entity_manager then
			local grp = cur_state.entity_manager.component_name_to_contexts[c]
			if grp and grp.slave and grp.slave[u] then return grp.slave[u].state end
		end
		return type(u) == "table" and type(u._states) == "table" and u._states[c] or nil
	end,
	state_master = function(u, c)
		if cur_state and cur_state.entity_manager then
			local grp = cur_state.entity_manager.component_name_to_contexts[c]
			if grp and grp.master and grp.master[u] then return grp.master[u].state end
		end
		return type(u) == "table" and type(u._mstates) == "table" and u._mstates[c] or nil
	end,
	queue_command_master = function(u, comp, cmd, arg)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
		if comp == "mover" and (cmd == "impulse" or cmd == "velocity") and type(arg) == "table" then
			local ms = EntityAux.state_master(u, "mover")
			if type(ms) == "table" then
				ms.velocity = { x = arg.x, y = arg.y, z = arg.z }
			end
		end
	end,
	queue_command_master_interface = function(u, iface, cmd, arg)
		CMD_LOG[#CMD_LOG + 1] = { u = u, iface = iface, cmd = cmd, arg = arg }
	end,
}

WorldManager = { update = function(self, dt) end }
StateGame = {
	on_exit = function(self) end,
	on_killed = function(self, victim, attacker, owner) end,
	rpc_add_to_stat = function(self, sender, player_unit, killed_unit, attacker_unit, stat_name, amt) end,
}
Boot = {
	state_machine = {
		get_current_state_name = function() return cur_state_name end,
		get_current_state = function() return cur_state end,
	},
}

-- 加载模块（按 build.py 顺序：weapon_params -> hellbox_bus -> custom_modifiers -> hellbox_controls -> hellbox_controls_action -> hellbox_controls_weapon -> hellbox_controls_ammo）
-- 此时 HealthComponent / ShieldComponent / CharacterComponent / FirearmComponent 等尚未定义，检验晚到补装！
dofile("mod/src/weapon_params.lua")
dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")
dofile("mod/src/hellbox_controls.lua")
dofile("mod/src/hellbox_controls_action.lua")
dofile("mod/src/hellbox_controls_weapon.lua")
dofile("mod/src/hellbox_controls_ammo.lua")

local WP = WeaponParamsMod
local B = HellBoxBus
local CM = CustomModifiersMod
local C = HellBoxControls

check(type(WP) == "table" and type(WP.set_ctl_layer) == "function", "WeaponParamsMod.set_ctl_layer exists")
check(type(CM.reapply_weapon_mods) == "function", "CustomModifiersMod.reapply_weapon_mods exported")
check(type(CM.safe_explosion) == "function" and type(CM.trigger_random_weapon_unit) == "function", "CustomModifiersMod.safe_explosion & trigger_random_weapon_unit exported")
check(type(C.WEAPON_KIND) == "table" and type(C.build_weapon_layer) == "function", "HellBoxControls weapon layer APIs exist")

-- 构造模拟武器设置表（全部按原版 unknown_*.lua 真实字段）
local function mk_ar()
	return {
		weapon_info = {
			power = 75, power_crit = 100, firerate = 650, range = 30,
			spread_min = 0, spread_max = 15, magazine_capacity = 30, magazines = 6, magazines_max = 12,
			reload_duration = 2.5, reload_duration_fast = 1.25,
			attributes = { fully_automatic = true, semi_automatic = true, chambered = true, armorpiercing = false },
		},
	}
end

local function mk_shotgun()
	return {
		weapon_info = {
			power = 80, power_crit = 80, firerate = 200, range = 13,
			spread = 12, shots_per_round = 10, magazine_capacity = 12, magazines = 4, magazines_max = 8,
			reload_duration = 2.0,
			attributes = { fully_automatic = true, semi_automatic = true, fixed_spread = true, armorpiercing = false },
		},
	}
end

local function mk_shotgun_03_upg()
	return {
		weapon_info = {
			power = 85, firerate = 400, spread = 30, shots_per_round = 16, magazine_capacity = 2, magazines = 32, magazines_max = 64,
			attributes = { fully_automatic = true, semi_automatic = true, fixed_spread = true, armorpiercing = false, ignore_status_effects_if_no_damage = true },
			hit_status_effects = { "heavy_burn" },
		},
	}
end

local function mk_plasma()
	return {
		weapon_info = {
			power = 200, firerate = 300, spread = 0, magazine_capacity = 10, magazines = 4, magazines_max = 8,
			attributes = { fully_automatic = false, semi_automatic = true, explosive = true, armorpiercing = true, piercing = false },
		},
		explosive_info = {
			always_explode = true, blast_radius = 2, blast_power = 75,
			effect = "effects/generated/wep_plasma_explosion_01", force = 100, center_radius = 0, center_power = 0,
		},
	}
end

local function mk_beam()
	return {
		weapon_info = {
			power = 200, heat_capacity = 10, magazines = 3, magazines_max = 6,
			attributes = { fully_automatic = true, semi_automatic = true, continous = true, armorpiercing = false },
		},
	}
end

local function mk_trident()
	return {
		weapon_info = {
			power = 90, heat_capacity = 8, spread = 0.3, shots_per_round = 3,
			attributes = { fully_automatic = true, semi_automatic = true, continous = false, fixed_spread = true, armorpiercing = false },
		},
	}
end

local function mk_arc()
	return {
		weapon_info = {
			max_charge_time = 1.0, spread = 2, magazine_capacity = 1, magazines = 0, magazines_max = 0,
			attributes = { fully_automatic = false, semi_automatic = true, armorpiercing = false },
		},
	}
end

local function mk_chem()
	return {
		weapon_info = {
			power = 50, spread = 0, magazine_capacity = 110, magazines = 3, magazines_max = 6,
			attributes = { fully_automatic = true, semi_automatic = true, armorpiercing = false },
			hit_status_effects = { "poison_slow", "heavy_poison_damage" },
		},
	}
end

local function mk_launcher()
	return {
		weapon_info = {
			power = 1, spread = 3, magazine_capacity = 6, magazines = 4, magazines_max = 8,
			attributes = { fully_automatic = true, semi_automatic = true, armorpiercing = false },
		},
	}
end

local function mk_proj_grenade()
	return {
		explosive_info = {
			blast_radius = 4, blast_power = 250, center_radius = 1, center_power = 500,
		},
		throwable_info = { fuse_time = 2.0 },
	}
end

local function mk_player_grenade()
	return {
		explosive_info = {
			blast_radius = 5, blast_power = 300, explode_on_impact = false,
		},
		throwable_info = { fuse_time = 1.5 },
	}
end

local function mk_satchel()
	return {
		weapon_info = { magazine_capacity = 1, magazines = 3, magazines_max = 5, attributes = {} },
	}
end

local function mk_repair()
	return {
		weapon_info = { max_num_targets = 1, attributes = { fully_automatic = true, semi_automatic = false } },
	}
end

local function mk_enemy_gun()
	return {
		enemy_info = { enemy_name = "cyborg_trooper" },
		weapon_info = {
			power = 50, spread_min = 2, spread_max = 8, magazine_capacity = 20,
			attributes = { fully_automatic = true, armorpiercing = false },
		},
	}
end

local function mk_turret_gun()
	return {
		weapon_info = {
			power = 100, spread_min = 1, spread_max = 5, magazine_capacity = 100,
			attributes = { fully_automatic = true, armorpiercing = false },
		},
	}
end

local function mk_unit(path, settings, comps, extra)
	local u = {
		_alive = true,
		_path = path,
		_settings = settings,
		_base_settings = settings,
		_comps = comps or {},
		_states = {},
		_mstates = {},
	}
	if extra then
		for k, v in pairs(extra) do u[k] = v end
	end
	if path and settings then
		SETTINGS_BY_PATH[path] = settings
	end
	return u
end

local ar_cfg = mk_ar()
local sg_cfg = mk_shotgun()
local sg3_cfg = mk_shotgun_03_upg()
local sg3_orig_hse = sg3_cfg.weapon_info.hit_status_effects
local plasma_cfg = mk_plasma()
local plasma_orig_ei = plasma_cfg.explosive_info
local beam_cfg = mk_beam()
local trident_cfg = mk_trident()
local arc_cfg = mk_arc()
local chem_cfg = mk_chem()
local chem_orig_hse = chem_cfg.weapon_info.hit_status_effects
local lnch_cfg = mk_launcher()
local proj_cfg = mk_proj_grenade()
local gren_cfg = mk_player_grenade()
local satchel_cfg = mk_satchel()
local repair_cfg = mk_repair()
local enemy_gun_cfg = mk_enemy_gun()
local turret_gun_cfg = mk_turret_gun()

local u_ar = mk_unit("equipment/wep_assaultrifle_01", ar_cfg, { equipment = true, firearm = true })
local u_sg = mk_unit("equipment/wep_shotgun_01", sg_cfg, { equipment = true, firearm = true })
local u_sg3 = mk_unit("equipment/wep_shotgun_03", sg3_cfg, { equipment = true, firearm = true })
local u_plasma = mk_unit("equipment/wep_plasma_01", plasma_cfg, { equipment = true, firearm = true })
local u_beam = mk_unit("equipment/wep_laserrifle_01", beam_cfg, { equipment = true, beamweapon = true })
local u_trident = mk_unit("equipment/wep_lasershotgun_01", trident_cfg, { equipment = true, beamweapon = true })
local u_arc = mk_unit("equipment/wep_arcrifle_01", arc_cfg, { equipment = true, arcweapon = true })
local u_chem = mk_unit("equipment/wep_chemthrower_01", chem_cfg, { equipment = true, flameweapon = true })
local u_lnch = mk_unit("equipment/wep_grenadelauncher_01", lnch_cfg, { equipment = true, launcher = true })
local u_proj = mk_unit("equipment/equipment_impact_grenade_02", proj_cfg, { explosive = true })
local u_gren = mk_unit("equipment/equipment_grenade_01", gren_cfg, { explosive = true, throwable = true })
local u_satchel = mk_unit("equipment/wep_satchelcharge_01", satchel_cfg, { equipment = true, throwable_weapon = true })
local u_repair = mk_unit("equipment/wep_repairtool_01", repair_cfg, { equipment = true, healbeam = true })
local u_enemy_gun = mk_unit("characters/cyborg_trooper_gun", enemy_gun_cfg, { firearm = true })
local u_turret_gun = mk_unit("equipment/turret_mg_01", turret_gun_cfg, { turret = true, firearm = true })

local ALL_WEP_UNITS = {
	u_ar, u_sg, u_sg3, u_plasma, u_beam, u_trident, u_arc, u_chem, u_lnch, u_proj, u_gren, u_satchel, u_repair, u_enemy_gun, u_turret_gun,
}
local function touch_all_weapons()
	for i = 1, #ALL_WEP_UNITS do
		LoadoutSettings.get_upgraded_settings(ALL_WEP_UNITS[i], 0)
	end
end

-- ============================================================================
-- 测试 1：武器表控件层（mult / set / raw / 不累乘 / reset 保留 / 非白名单不改 / 手雷 / G.gen）
-- ============================================================================
do
	-- 1.1 数据页 ×2 + 控件层 ×1.5 = 原值 ×3，反复 apply 100 次不累乘
	WP.apply("set=wep_assaultrifle_01.weapon_info.magazine_capacity*2")
	local gen0 = WP.gen
	local changed1 = WP.set_ctl_layer({
		wep_assaultrifle_01 = {
			["weapon_info.magazine_capacity"] = { mult = 1.5 },
			["weapon_info.attributes.piercing"] = { set = true },
			["weapon_info.hit_status_effects"] = { raw = { "small_burn" } },
		},
		equipment_grenade_01 = {
			["explosive_info.explode_on_impact"] = { set = true },
		},
		enemy_fake_gun = {
			["weapon_info.power"] = { mult = 10 },
		},
	})
	check(changed1 == true, "set_ctl_layer returns true on change")
	check(WP.gen == gen0 + 1, "set_ctl_layer increments G.gen")

	-- 相同层重复调用不触发重建
	local gen_same = WP.gen
	local changed_same = WP.set_ctl_layer({
		wep_assaultrifle_01 = {
			["weapon_info.magazine_capacity"] = { mult = 1.5 },
			["weapon_info.attributes.piercing"] = { set = true },
			["weapon_info.hit_status_effects"] = { raw = { "small_burn" } },
		},
		equipment_grenade_01 = {
			["explosive_info.explode_on_impact"] = { set = true },
		},
	})
	check(changed_same == false and WP.gen == gen_same, "identical ctl_layer does not bump G.gen")

	for _ = 1, 100 do
		touch_all_weapons()
	end
	check(ar_cfg.weapon_info.magazine_capacity == 90, "data x2 + ctl x1.5 = 30*3=90 after 100 applies (got " .. tostring(ar_cfg.weapon_info.magazine_capacity) .. ")")
	check(ar_cfg.weapon_info.attributes.piercing == true, "ctl set boolean applied")
	check(type(ar_cfg.weapon_info.hit_status_effects) == "table" and ar_cfg.weapon_info.hit_status_effects[1] == "small_burn", "ctl raw list applied")
	check(gren_cfg.explosive_info.explode_on_impact == true, "ctl extra grenade whitelist applied")
	check(enemy_gun_cfg.weapon_info.power == 50 and enemy_gun_cfg.weapon_info.attributes.armorpiercing == false, "enemy gun untouched")
	check(turret_gun_cfg.weapon_info.power == 100, "non-whitelist turret gun untouched")

	-- 数据页 common 不影响额外手雷白名单
	WP.apply("common=explosive_info.blast_radius*2;set=wep_assaultrifle_01.weapon_info.magazine_capacity*2")
	touch_all_weapons()
	check(approx(gren_cfg.explosive_info.blast_radius, 5.0), "data common does not touch CTL_EXTRA_KEYS grenade")
	check(approx(proj_cfg.explosive_info.blast_radius, 8.0), "data common still affects KEYS projectile")

	-- raw 写入的是新表，改写层入参原表不影响写入表，且恢复后原版表干净
	local tpl_raw = { "bullet_stun" }
	WP.set_ctl_layer({
		wep_chemthrower_01 = { ["weapon_info.hit_status_effects"] = { raw = tpl_raw } },
	})
	touch_all_weapons()
	check(chem_cfg.weapon_info.hit_status_effects ~= chem_orig_hse, "raw replaces with new table")
	check(chem_cfg.weapon_info.hit_status_effects ~= tpl_raw, "raw deep-copies template table")
	check(#chem_orig_hse == 2 and chem_orig_hse[1] == "poison_slow" and chem_orig_hse[2] == "heavy_poison_damage", "vanilla hit_status_effects table intact")

	-- 数据页 reset 后控件层仍在！
	WP.set_ctl_layer({
		wep_assaultrifle_01 = {
			["weapon_info.magazine_capacity"] = { mult = 1.5 },
			["weapon_info.attributes.piercing"] = { set = true },
		},
	})
	touch_all_weapons()
	check(ar_cfg.weapon_info.magazine_capacity == 90, "before data reset: 90")
	WP.apply("reset")
	check(ar_cfg.weapon_info.magazine_capacity == 45, "after data reset: ctl x1.5 preserved (30*1.5=45, got " .. tostring(ar_cfg.weapon_info.magazine_capacity) .. ")")
	check(ar_cfg.weapon_info.attributes.piercing == true, "after data reset: ctl bool preserved")
	check(approx(proj_cfg.explosive_info.blast_radius, 4.0), "after data reset: data common restored")

	-- 清空控件层 -> 全部放回原值
	WP.set_ctl_layer({})
	check(ar_cfg.weapon_info.magazine_capacity == 30, "clear ctl restores magazine_capacity=30")
	check(ar_cfg.weapon_info.attributes.piercing == nil, "clear ctl restores absent attribute to nil")
	check(ar_cfg.weapon_info.hit_status_effects == nil, "clear ctl restores hit_status_effects=nil")
	check(chem_cfg.weapon_info.hit_status_effects == chem_orig_hse, "clear ctl restores original chem hse ref")
	check(gren_cfg.explosive_info.explode_on_impact == false, "clear ctl restores grenade explode_on_impact=false")
end

-- ============================================================================
-- 测试 2：与 custom_modifiers 命中补给 / 霰弹同开不累乘 + G.gen 触发组件重跑
-- ============================================================================
do
	local reload_m_cnt, reload_s_cnt = 0, 0
	FirearmComponent = {
		name = "firearm",
		setup_master = function(self, u, ctx, arg) end,
		setup_slave = function(self, u, ctx, arg) end,
		reload_master = function(self, u, ctx, arg)
			reload_m_cnt = reload_m_cnt + 1
			local cfg = LoadoutSettings.get_upgraded_settings(u, arg and arg.upgrade_value)
			ctx.state.weapon_info = cfg.weapon_info
			ctx.state.magazine_capacity = cfg.weapon_info.magazine_capacity
			ctx.state.spread = math.rad(cfg.weapon_info.spread or 0)
			ctx.state.spread_min = math.rad(cfg.weapon_info.spread_min or 0)
			ctx.state.spread_max = math.rad(cfg.weapon_info.spread_max or 3)
		end,
		reload_slave = function(self, u, ctx, arg)
			reload_s_cnt = reload_s_cnt + 1
			local cfg = LoadoutSettings.get_upgraded_settings(u, arg and arg.upgrade_value)
			ctx.state.weapon_info = cfg.weapon_info
			ctx.state.magazine_capacity = cfg.weapon_info.magazine_capacity
			ctx.state.spread = math.rad(cfg.weapon_info.spread or 0)
			ctx.state.spread_min = math.rad(cfg.weapon_info.spread_min or 0)
			ctx.state.spread_max = math.rad(cfg.weapon_info.spread_max or 3)
		end,
		set_protected = function(self, st, k, v) st[k] = v end,
		command_master = function(self, u, ctx, cmd, arg)
			if cmd == "firing_single" then
				ctx.state._single_rpc_count = (ctx.state._single_rpc_count or 0) + 1
				ctx.state.firing_single = true
			elseif cmd == "firing_auto" then
				ctx.state.firing_auto = arg
			end
		end,
		update_masters = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				if st._throw_on_um then error("boom_fc_um") end
				st._seen_spread_m = st.spread
				st._seen_smin_m = st.spread_min
				st._seen_smax_m = st.spread_max
				st._seen_rd_m = st.round_delay
				if type(st.reload_time) == "number" and st.reload_time >= 0 then
					st.reload_time = st.reload_time - dt
					if st.reload_time < 0 then
						st.reload_time = -1
						st.is_reloading = false
						st._reload_done = true
					end
				end
				if (st.firing_auto or st.firing_single) and (st.rounds or 0) > 0 and (st.fire_timer or 0) - dt < 0 then
					st.rounds = st.rounds - 1
					st.firing_single = false
					st.fire_timer = st.round_delay or 0.1
				end
			end
		end,
		update_slaves = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				if st._throw_on_us then error("boom_fc_us") end
				st._seen_spread_s = st.spread
				st._seen_smin_s = st.spread_min
				st._seen_smax_s = st.spread_max
				st._seen_rd_s = st.round_delay
			end
		end,
	}

	-- 让 weapon_params 与 custom_modifiers 补装 FirearmComponent 钩子
	WP.hook_all()
	CM.install_hooks()

	local fc_m_ctx = { state = { weapon_info = ar_cfg.weapon_info, magazine_capacity = 30, rounds = 30, num_mags = 6, magazines_max = 12, spread = 0, spread_min = 0, spread_max = math.rad(15) } }
	local fc_s_ctx = { state = { weapon_info = ar_cfg.weapon_info, magazine_capacity = 30, rounds = 30, spread = 0, spread_min = 0, spread_max = math.rad(15) } }
	FirearmComponent:setup_master(u_ar, fc_m_ctx, { upgrade_value = 0 })
	FirearmComponent:setup_slave(u_ar, fc_s_ctx, { upgrade_value = 0 })

	-- 2.1 命中补给开（kill_refill + hit_ammo_mag=0.5 -> eff_mag_m=0.5）+ 控件层弹匣 x2 -> x3 -> 关掉
	CM.apply_mods("hit_ammo_on=1;hit_ammo_mode=kill_refill;hit_ammo_mag=0.5")
	WP.set_ctl_layer({ wep_assaultrifle_01 = { ["weapon_info.magazine_capacity"] = { mult = 2.0 } } })
	local rm0, rs0 = reload_m_cnt, reload_s_cnt
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = fc_s_ctx }, 0.016)
	check(reload_m_cnt > rm0 and reload_s_cnt > rs0, "G.gen bump triggers reload_master and reload_slave")
	check(ar_cfg.weapon_info.magazine_capacity == 30, "hit_ammo x0.5 + ctl x2 = 30*2*0.5=30 (got " .. tostring(ar_cfg.weapon_info.magazine_capacity) .. ")")

	-- 反复调用 get_upgraded_settings 多次不累乘
	for _ = 1, 10 do LoadoutSettings.get_upgraded_settings(u_ar, 0) end
	check(ar_cfg.weapon_info.magazine_capacity == 30, "repeated get_upgraded_settings with hit_ammo+ctl no compounding")

	-- 控件层改成 x3 -> 30 * 3 * 0.5 = 45
	WP.set_ctl_layer({ wep_assaultrifle_01 = { ["weapon_info.magazine_capacity"] = { mult = 3.0 } } })
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = fc_s_ctx }, 0.016)
	check(ar_cfg.weapon_info.magazine_capacity == 45, "hit_ammo x0.5 + ctl x3 = 45 (got " .. tostring(ar_cfg.weapon_info.magazine_capacity) .. ")")

	-- 关掉控件层 -> 30 * 0.5 = 15
	WP.set_ctl_layer({})
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	check(ar_cfg.weapon_info.magazine_capacity == 15, "ctl off + hit_ammo x0.5 = 15 (got " .. tostring(ar_cfg.weapon_info.magazine_capacity) .. ")")

	-- 再关掉命中补给 -> 回到真原值 30
	CM.apply_mods("reset")
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	check(ar_cfg.weapon_info.magazine_capacity == 30, "both off restores vanilla magazine_capacity=30 (got " .. tostring(ar_cfg.weapon_info.magazine_capacity) .. ")")

	-- 2.2 万物皆霰弹开 + K08 散布 x0 -> 改 x3 -> 关 K08 -> 关霰弹，最终回到真原值 0 / 15
	CM.apply_mods("shotgun_on=1")
	WP.set_ctl_layer({
		wep_assaultrifle_01 = {
			["weapon_info.spread_min"] = { mult = 0 },
			["weapon_info.spread_max"] = { mult = 0 },
		},
	})
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	check(approx(ar_cfg.weapon_info.spread_min, 4.5) and approx(ar_cfg.weapon_info.spread_max, 12.0), "shotgun + spread x0 yields shotgun floor 4.5/12.0")

	WP.set_ctl_layer({
		wep_assaultrifle_01 = {
			["weapon_info.spread_min"] = { mult = 3.0 },
			["weapon_info.spread_max"] = { mult = 3.0 },
		},
	})
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	check(approx(ar_cfg.weapon_info.spread_min, 4.5) and approx(ar_cfg.weapon_info.spread_max, 45.0), "shotgun + spread x3 yields 4.5/45.0 (no compounding)")

	WP.set_ctl_layer({})
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	check(approx(ar_cfg.weapon_info.spread_min, 4.5) and approx(ar_cfg.weapon_info.spread_max, 15.0), "ctl off with shotgun on -> 4.5/15.0")

	CM.apply_mods("reset")
	FirearmComponent:update_masters({ [u_ar] = fc_m_ctx }, 0.016)
	check(approx(ar_cfg.weapon_info.spread_min, 0.0) and approx(ar_cfg.weapon_info.spread_max, 15.0), "shotgun+ctl both off restores vanilla spread 0/15")
end

-- ============================================================================
-- 建立完整游戏对局桩与晚到组件（Health / Shield / Character / Launcher / Beam / Flame / Arc）
-- ============================================================================
HealthComponent = {
	calculate_damage = function(u, power, armorignore, armorpiercing, angle_incidence, angle_hit, dt, ignore_armor)
		if u._immune_armor and not armorpiercing and not armorignore then
			return 0, 0, false
		end
		return power or 0, 0, false
	end,
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			local dmg = HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
			if type(ctx) == "table" and type(ctx.state) == "table" and ctx.state._apply_hp and type(dmg) == "number" and dmg > 0 then
				ctx.state.hitpoints_real = (ctx.state.hitpoints_real or ctx.state.hitpoints or 0) - dmg
				ctx.state.hitpoints = math.ceil(ctx.state.hitpoints_real)
			end
			return dmg
		end
	end,
	filter_slave_command = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			return HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
		end
	end,
	command_slave = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			return HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
		end
	end,
}

ShieldComponent = {
	calculate_damage = function(u, power)
		return power or 0, false
	end,
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			local dmg = ShieldComponent.calculate_damage(u, data.power)
			if type(ctx) == "table" and type(ctx.state) == "table" and ctx.state._apply_sp and type(dmg) == "number" and dmg > 0 then
				ctx.state.shieldpoints = math.max(0, (ctx.state.shieldpoints or 0) - dmg)
			end
			return dmg
		end
	end,
	filter_slave_command = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			return ShieldComponent.calculate_damage(u, data.power)
		end
	end,
}

CharacterComponent = {
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			local cs = ctx.state
			if cs._throw_cc then error("boom_cc") end
			cs._seen_fire = cs.input.fire
			cs._seen_fire_auto = cs.input.fire_auto
		end
	end,
}

LauncherComponent = {
	name = "launcher",
	setup_master = function() end,
	setup_slave = function() end,
	reload_master = function(self, u, ctx, arg)
		local cfg = LoadoutSettings.get_upgraded_settings(u, arg and arg.upgrade_value)
		if type(cfg) == "table" and type(cfg.weapon_info) == "table" then
			local wi = cfg.weapon_info
			ctx.state.weapon_info = wi
			ctx.state.magazine_capacity = wi.magazine_capacity
			ctx.state.magazines = wi.magazines
			ctx.state.magazines_max = wi.magazines_max
			ctx.state.move_speed_reload = wi.move_speed_reload
			ctx.state.turn_speed_reload = wi.turn_speed_reload
			ctx.state.reload_duration = wi.reload_duration
			-- 忠实还原原版 launcher_component.lua:139-177：reload_master 不重抄 assisted_reload！
		end
	end,
	reload_slave = function(self, u, ctx, arg)
		local cfg = LoadoutSettings.get_upgraded_settings(u, arg and arg.upgrade_value)
		if type(cfg) == "table" and type(cfg.weapon_info) == "table" then
			ctx.state.weapon_info = cfg.weapon_info
			ctx.state.magazine_capacity = cfg.weapon_info.magazine_capacity
		end
	end,
	command_master = function(self, u, ctx, cmd, arg)
		if cmd == "firing_single" then
			ctx.state._single_rpc_count = (ctx.state._single_rpc_count or 0) + 1
			ctx.state.firing_single = true
		elseif cmd == "firing_auto" then
			ctx.state.firing_auto = arg
			if ctx.state.attributes and ctx.state.attributes.fire_on_release then
				ctx.state.charging_shot = arg and (ctx.state.rounds or 0) > 0
			end
		end
	end,
	do_fire = function(self, u, st)
		st._do_fire_count = (st._do_fire_count or 0) + 1
		if (st.rounds or 0) > 0 then st.rounds = st.rounds - 1 end
	end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			if st._throw_lc then error("boom_lc") end
			st._seen_spread = st.spread
			st._seen_rd_m = st.round_delay
			st._seen_brd_m = st.burst_round_delay
			if type(st.reload_time) == "number" and st.reload_time >= 0 then
				st.reload_time = st.reload_time - dt
				if st.reload_time < 0 then st.reload_time = -1; st.is_reloading = false end
			end
		end
	end,
	update_slaves = function(self, entities, dt)
		for u, ctx in pairs(entities or {}) do
			local st = ctx.state
			if type(st) == "table" then
				st._seen_rd_s = st.round_delay
			end
		end
	end,
}

BeamweaponComponent = {
	setup_master = function() end,
	setup_slave = function() end,
	reload_master = function() end,
	reload_slave = function() end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities or {}) do
			local st = ctx.state
			if type(st) == "table" then
				st._seen_rd_m = st.round_delay
				st._seen_hi_m = st.heat_increase
				if type(st._sim_heat_add) == "number" then
					st.heat = math.min(1.0, (st.heat or 0) + st._sim_heat_add)
				end
			end
		end
	end,
	update_slaves = function(self, entities, dt)
		for u, ctx in pairs(entities or {}) do
			local st = ctx.state
			if type(st) == "table" then
				st._seen_rd_s = st.round_delay
			end
		end
	end,
}
FlameweaponComponent = {
	setup_master = function() end,
	setup_slave = function() end,
	reload_slave = function() end,
	set_protected = function(self, st, k, v) st[k] = v end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities or {}) do
			local st = ctx.state
			if type(st) == "table" and type(st._sim_drain) == "number" then
				st.rounds = (st.rounds or 0) - st._sim_drain
			end
		end
	end,
	update_slaves = function() end,
}
ArcweaponComponent = {
	setup_master = function() end,
	setup_slave = function() end,
	reload_master = function() end,
	reload_slave = function() end,
	command_slave = function(self, u, ctx, cmd, arg) end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			st._seen_hps = st.heat_per_second
			if st.was_charging and not st.charging then
				st.shot_heat = st.heat
				st.heat = 0
			end
		end
	end,
	update_slaves = function() end,
}
MeleeComponent = {
	command_master = function(self, u, ctx, cmd, arg) end,
}
local RELOAD_SURPRISE_FIRES = 0
CharacterStateReload = {
	on_exit = function(u, ctx)
		if type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.reload_surprise == true then
			local cur_w = ctx.state.current_weapon
			local ws = cur_w and EntityAux.state_master(cur_w, "firearm") or nil
			if not (type(ws) == "table" and ws.is_reloading == true) then
				RELOAD_SURPRISE_FIRES = RELOAD_SURPRISE_FIRES + 1
			end
		end
	end,
}

-- 构造潜兵 1P（本机主端）、2P（本机主端）、远端队友 3P（非本机主端）、敌人
local p1 = mk_unit("characters/helldiver", nil, { character = true, health = true, mover = true, inventory = true }, { _owned = true, _mover = { standing = 5 }, _rot = { fx = 1, fy = 0, fz = 0 }, x = 0, y = 0 })
local p2 = mk_unit("characters/helldiver", nil, { character = true, health = true, mover = true, inventory = true }, { _owned = true, _mover = { standing = 5 }, _rot = { fx = 0, fy = 1, fz = 0 }, x = 5, y = 0 })
local p3_remote = mk_unit("characters/helldiver", nil, { character = true, health = true, inventory = true }, { _owned = false, x = 10, y = 0 })
local enemy1 = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true, shield = true }, { x = 8, y = 0 })
local turret1 = mk_unit("equipment/turret_mg_01", turret_gun_cfg, { turret = true })

u_ar._states.equipment = { wielder = p1 }
u_plasma._states.equipment = { wielder = p1 }
u_lnch._states.equipment = { wielder = p1 }
u_beam._states.equipment = { wielder = p1 }
u_chem._states.equipment = { wielder = p1 }
u_arc._states.equipment = { wielder = p1 }
u_sg._states.equipment = { wielder = p2 }
u_satchel._states.equipment = { wielder = p1 }
u_repair._states.equipment = { wielder = p1 }

local p1_char_m = { current_state = { name = "CharacterStateAim" }, is_aiming = true, mover_state = { velocity = { x = 0, y = 0, z = 0 } }, input = { fire = false, fire_auto = false } }
local p2_char_m = { current_state = { name = "CharacterStateAim" }, is_aiming = true, mover_state = { velocity = { x = 0, y = 0, z = 0 } }, input = { fire = false, fire_auto = false } }
local p1_mover_m = { velocity = { x = 0, y = 0, z = 0 }, disabled = false }
local p2_mover_m = { velocity = { x = 0, y = 0, z = 0 }, disabled = false }
local p1_health_m = { hitpoints = 60, hitpoints_real = 60, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = false }
local p2_health_m = { hitpoints = 50, hitpoints_real = 50, max_hitpoints = 200, constitution = -100, is_dead = false, is_downed = false }
local p3_health_s = { hitpoints = 80, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = false }
local enemy_health_m = { hitpoints = 500, hitpoints_real = 500, max_hitpoints = 500, constitution = 0, is_dead = false, is_downed = false }
local enemy_shield_m = { shieldpoints = 300, max_shieldpoints = 300 }

local p1_inv = { primary_weapon = u_ar, sidearm_weapon = u_plasma, support_weapon = u_lnch, current_weapon = u_ar }
local p2_inv = { primary_weapon = u_sg, current_weapon = u_sg }
local p3_inv = { primary_weapon = u_sg3, current_weapon = u_sg3 }
u_sg3._states.equipment = { wielder = p3_remote }

local u_law = mk_unit("equipment/wep_law_01", { weapon_info = { magazine_capacity = 1, magazines = 0, magazines_max = 0, attributes = { explosive = true } } }, { equipment = true, firearm = true })
u_law._states.equipment = { wielder = p1 }

local function make_pgo(av)
	return { exists = function() return true end, get = function(self, k) return k == "avatar_unit" and av or nil end }
end

local registered_hud_fn = nil
cur_state_name = "game"
cur_state = {
	generated_level = {},
	is_server = true,
	players = {
		{ player_go = make_pgo(p1) },
		{ player_go = make_pgo(p2) },
		{ player_go = make_pgo(p3_remote) },
	},
	hud = {
		register_plugin = function(self, fn) registered_hud_fn = fn; return 1 end,
		unregister_plugin = function() end,
	},
	entity_manager = {
		component_name_to_contexts = {
			character = { master = { [p1] = { state = p1_char_m }, [p2] = { state = p2_char_m } }, slave = { [p1] = { state = p1_char_m }, [p2] = { state = p2_char_m }, [p3_remote] = { state = { current_state = { name = "CharacterStateAim" } } } } },
			mover = { master = { [p1] = { state = p1_mover_m }, [p2] = { state = p2_mover_m } }, slave = {} },
			health = {
				master = { [p1] = { state = p1_health_m }, [p2] = { state = p2_health_m }, [enemy1] = { state = enemy_health_m } },
				slave = { [p1] = { state = p1_health_m }, [p2] = { state = p2_health_m }, [p3_remote] = { state = p3_health_s }, [enemy1] = { state = enemy_health_m } },
			},
			shield = { master = { [enemy1] = { state = enemy_shield_m } }, slave = { [enemy1] = { state = enemy_shield_m } } },
			inventory = {
				master = { [p1] = { state = p1_inv }, [p2] = { state = p2_inv } },
				slave = { [p1] = { state = p1_inv }, [p2] = { state = p2_inv }, [p3_remote] = { state = p3_inv } },
			},
			firearm = { master = {}, slave = {} },
			launcher = { master = {}, slave = {} },
			beamweapon = { master = {}, slave = {} },
			flameweapon = { master = {}, slave = {} },
			arcweapon = { master = {}, slave = {} },
		},
		get_slave_entities = function(self, name)
			local g = self.component_name_to_contexts[name]
			return g and g.slave or {}
		end,
		get_master_entities = function(self, name)
			local g = self.component_name_to_contexts[name]
			return g and g.master or {}
		end,
	},
}

-- 触发一次 tick，验证全部晚到挂钩幂等安装且写了「装上了」日志
B.tick(0.016)
local hook_logs = 0
for _, lg in ipairs(LOGS) do
	if lg.src == "ctl" and type(lg.msg) == "string" and lg.msg:find("装上了：", 1, true) then
		hook_logs = hook_logs + 1
	end
end
check(HealthComponent._hb_ctl_wep_hc_calc == true, "late-hook HealthComponent.calculate_damage installed")
check(ShieldComponent._hb_ctl_wep_sc_calc == true, "late-hook ShieldComponent.calculate_damage installed")
check(CharacterComponent._hb_ctl_wep_cc == true, "late-hook CharacterComponent.update_masters installed")
check(FirearmComponent._hb_ctl_wep_fc_cm == true and FirearmComponent._hb_ctl_wep_fc_um == true and FirearmComponent._hb_ctl_wep_fc_us == true, "late-hook FirearmComponent installed")
check(LauncherComponent._hb_ctl_wep_lc_cm == true and LauncherComponent._hb_ctl_wep_lc_df == true and LauncherComponent._hb_ctl_wep_lc_um == true, "late-hook LauncherComponent installed")
check(BeamweaponComponent._hb_ctl_wep_bc_um == true and FlameweaponComponent._hb_ctl_wep_flc_um == true and ArcweaponComponent._hb_ctl_wep_ac_um == true, "late-hook Beam/Flame/Arc installed")
check(hook_logs >= 10, "hook install logs recorded (" .. tostring(hook_logs) .. ")")

-- ============================================================================
-- 测试 3：K07 E033 贯穿 / 穿甲、E034 爆裂弹头与射手自伤、E035 元素附魔合并
-- ============================================================================
do
	-- 3.1 E033 贯穿 + 穿甲
	CM.apply_mods("k07_pierce=unstoppable;k07_ap_on=1")
	C.sync_weapon_layer()
	touch_all_weapons()
	check(ar_cfg.weapon_info.attributes.unstoppable == true, "E033 firearm unstoppable=true")
	check(beam_cfg.weapon_info.attributes.unstoppable == nil, "E033 beam MUST NOT get unstoppable (vanilla WU:562 bug)")
	check(arc_cfg.weapon_info.attributes.unstoppable == nil, "E033 arc no unstoppable")
	check(chem_cfg.weapon_info.attributes.unstoppable == nil, "E033 flame no unstoppable")
	check(lnch_cfg.weapon_info.attributes.unstoppable == nil, "E033 launcher no unstoppable")
	check(enemy_gun_cfg.weapon_info.attributes.unstoppable == nil, "E033 enemy gun no unstoppable")

	check(ar_cfg.weapon_info.attributes.armorpiercing == true, "E033 AP firearm")
	check(beam_cfg.weapon_info.attributes.armorpiercing == true, "E033 AP beam")
	check(arc_cfg.weapon_info.attributes.armorpiercing == true, "E033 AP arc")
	check(chem_cfg.weapon_info.attributes.armorpiercing == true, "E033 AP flame")
	check(proj_cfg.explosive_info.armorpiercing == true, "E033 AP projectile explosive_info")
	check(plasma_cfg.explosive_info.armorpiercing == true, "E033 AP native explosive weapon explosive_info")
	check(satchel_cfg.weapon_info.attributes.armorpiercing == nil, "E033 AP skips satchel")
	check(repair_cfg.weapon_info.attributes.armorpiercing == nil, "E033 AP skips repair")
	check(enemy_gun_cfg.weapon_info.attributes.armorpiercing == false, "E033 AP skips enemy gun")

	-- 3.2 E034 爆裂弹头 + 霰弹衰减 + 原生爆炸排除 + 射手自伤倍率
	CM.apply_mods("k07_explosive_on=1;k07_explosive_rad=2.2;k07_explosive_dmg=100;k07_explosive_self=0.30;k07_ap_on=1")
	C.sync_weapon_layer()
	touch_all_weapons()
	check(ar_cfg.weapon_info.attributes.explosive == true, "E034 AR gets explosive=true")
	check(type(ar_cfg.explosive_info) == "table" and approx(ar_cfg.explosive_info.blast_radius, 2.2) and ar_cfg.explosive_info.blast_power == 100, "E034 AR explosive_info radius/power")
	check(ar_cfg.explosive_info.audio == nil and ar_cfg.explosive_info.always_explode == true and ar_cfg.explosive_info.armorpiercing == true, "E034 AR explosive_info template clean & AP synced")
	local expected_sg_dmg = math.floor(100 / math.sqrt(10) + 0.5)
	check(type(sg_cfg.explosive_info) == "table" and sg_cfg.explosive_info.blast_power == expected_sg_dmg, "E034 shotgun dmg scaled by 1/sqrt(10)=" .. tostring(expected_sg_dmg) .. " (got " .. tostring(sg_cfg.explosive_info and sg_cfg.explosive_info.blast_power) .. ")")
	check(plasma_cfg.explosive_info == plasma_orig_ei and plasma_cfg.explosive_info.blast_power == 75 and approx(plasma_cfg.explosive_info.blast_radius, 2.0), "E034 native explosive plasma rifle NOT overwritten")
	check(beam_cfg.explosive_info == nil and chem_cfg.explosive_info == nil and arc_cfg.explosive_info == nil, "E034 skips beam/flame/arc")

	-- 射手自伤倍率：仅对射手本人爆炸自伤生效，队友照常 1.0，原生爆炸枪照常 1.0，直击照常 1.0
	local expl_data_self = { power = 100, owner_unit = p1, attacker_unit = u_ar, ignore_shields = false }
	local d_self_h = HealthComponent:command_master(p1, { state = p1_health_m }, "do_damage", expl_data_self)
	local d_self_s = ShieldComponent:command_master(p1, { state = enemy_shield_m }, "do_damage", expl_data_self)
	local d_ally = HealthComponent:command_master(p2, { state = p2_health_m }, "do_damage", expl_data_self)
	local d_native = HealthComponent:command_master(p1, { state = p1_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_plasma, ignore_shields = false })
	local d_direct = HealthComponent:command_master(p1, { state = p1_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar, surface_effect_info = {} })
	check(approx(d_self_h, 30.0), "E034 self-damage health x0.3 = 30 (got " .. tostring(d_self_h) .. ")")
	check(approx(d_self_s, 30.0), "E034 self-damage shield x0.3 = 30 (got " .. tostring(d_self_s) .. ")")
	check(approx(d_ally, 100.0), "E034 teammate takes full friendly fire 100")
	check(approx(d_native, 100.0), "E034 native explosive plasma self-damage unchanged 100")
	check(approx(d_direct, 100.0), "E034 non-explosion bullet damage unchanged 100")

	-- 3.3 E035 元素附魔合并与原表保护
	CM.apply_mods("k07_element=frost")
	C.sync_weapon_layer()
	touch_all_weapons()
	check(type(ar_cfg.weapon_info.hit_status_effects) == "table" and ar_cfg.weapon_info.hit_status_effects[1] == "flashbang_slow", "E035 frost adds flashbang_slow to AR")
	check(type(beam_cfg.weapon_info.hit_status_effects) == "table" and beam_cfg.weapon_info.hit_status_effects[1] == "flashbang_slow", "E035 frost adds to beam")
	check(type(arc_cfg.weapon_info.hit_status_effects) == "table" and arc_cfg.weapon_info.hit_status_effects[1] == "flashbang_slow", "E035 frost adds to arc")
	check(chem_cfg.weapon_info.hit_status_effects ~= chem_orig_hse and #chem_cfg.weapon_info.hit_status_effects == 3 and chem_cfg.weapon_info.hit_status_effects[1] == "poison_slow" and chem_cfg.weapon_info.hit_status_effects[2] == "heavy_poison_damage" and chem_cfg.weapon_info.hit_status_effects[3] == "flashbang_slow", "E035 merges with chemthrower native effects without mutating original")
	check(#chem_orig_hse == 2, "E035 original chemthrower hit_status_effects unmutated")
	check(sg3_cfg.weapon_info.hit_status_effects ~= sg3_orig_hse and #sg3_cfg.weapon_info.hit_status_effects == 2 and sg3_cfg.weapon_info.hit_status_effects[1] == "heavy_burn" and sg3_cfg.weapon_info.hit_status_effects[2] == "flashbang_slow", "E035 merges with upgraded shotgun_03 heavy_burn")
	check(#sg3_orig_hse == 1, "E035 original upgraded shotgun_03 hit_status_effects unmutated")
	check(lnch_cfg.weapon_info.hit_status_effects == nil and satchel_cfg.weapon_info.hit_status_effects == nil and enemy_gun_cfg.weapon_info.hit_status_effects == nil, "E035 skips launcher/satchel/enemy")

	-- 关掉全部 K07 -> 完全还原
	CM.apply_mods("reset")
	C.sync_weapon_layer()
	check(ar_cfg.explosive_info == nil and ar_cfg.weapon_info.attributes.explosive == nil and ar_cfg.weapon_info.hit_status_effects == nil, "K07 reset restores AR completely")
	check(chem_cfg.weapon_info.hit_status_effects == chem_orig_hse, "K07 reset restores chem hse ref")
	check(sg3_cfg.weapon_info.hit_status_effects == sg3_orig_hse, "K07 reset restores sg3 hse ref")
	check(proj_cfg.explosive_info.armorpiercing == nil and plasma_cfg.explosive_info.armorpiercing == nil, "K07 reset restores explosive AP")
end

-- ============================================================================
-- 测试 4：K07 E037 命中吸血（本机限制 / 独立冷却 / Health+Shield / 倒地不回 / 非手持不回）
-- ============================================================================
do
	CMD_LOG = {}
	SIM_TIME = 200.0
	CM.apply_mods("k07_vamp_on=1;k07_vamp_mode=dmg_pct;k07_vamp_val=0.10;k07_vamp_cd=0.5")
	-- p1 打敌人 health 造成 100 伤 -> 回 10 血
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(#CMD_LOG == 1 and CMD_LOG[1].u == p1 and CMD_LOG[1].comp == "health" and CMD_LOG[1].cmd == "do_heal" and approx(CMD_LOG[1].arg, 10.0), "E037 dmg_pct heals p1 by 10")

	-- 冷却内（+0.2s）再次命中不回血
	SIM_TIME = 200.2
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(#CMD_LOG == 1, "E037 p1 cooldown blocks repeat heal")

	-- p2 独立冷却：同帧打中敌人护盾（Shield 路径）立刻回血！
	ShieldComponent:command_master(enemy1, { state = enemy_shield_m }, "do_damage", { power = 80, owner_unit = p2, attacker_unit = u_sg })
	check(#CMD_LOG == 2 and CMD_LOG[2].u == p2 and CMD_LOG[2].cmd == "do_heal" and approx(CMD_LOG[2].arg, 8.0), "E037 p2 independent cooldown & ShieldComponent path heals 8")

	-- 远端队友 p3 打中敌人不触发本机吸血
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p3_remote, attacker_unit = u_sg3 })
	check(#CMD_LOG == 2, "E037 remote shooter does not trigger local heal")

	-- 过冷却（+0.6s），测非手持（炮台）、DOT、打队友、弹弹 0 伤、射线试探（无 dmg_stack）均不触发
	SIM_TIME = 200.8
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = turret1 })
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar, armorignore = true, ignore_authoritative = true })
	HealthComponent:command_master(p2, { state = p2_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	enemy1._immune_armor = true
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	enemy1._immune_armor = false
	HealthComponent.calculate_damage(enemy1, 100) -- 直接试探调用，无 _dmg_stack
	check(#CMD_LOG == 2, "E037 ignores turret/DOT/teammate/0-dmg/raycast-probe")

	-- 倒地潜兵不吸血（防 do_heal 自动拉起）
	p1_health_m.is_downed = true
	p1_health_m.hitpoints = -20
	p1_health_m.hitpoints_real = -20
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(#CMD_LOG == 2, "E037 downed player does not heal")
	p1_health_m.is_downed = false
	p1_health_m.hitpoints = 60
	p1_health_m.hitpoints_real = 60

	-- 固定百分比模式（hp_pct）：p2 max_hp=200, val=5% -> 回 10
	SIM_TIME = 202.0
	CM.apply_mods("k07_vamp_on=1;k07_vamp_mode=hp_pct;k07_vamp_val=0.05;k07_vamp_cd=0.4")
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 5, owner_unit = p2, attacker_unit = u_sg })
	check(#CMD_LOG == 3 and CMD_LOG[3].u == p2 and approx(CMD_LOG[3].arg, 10.0), "E037 hp_pct heals by 5% of max_hp=200 -> 10")

	-- 发射器抛射物（p1 装备了 u_lnch）也算手持武器
	HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 200, owner_unit = p1, attacker_unit = u_proj })
	check(#CMD_LOG == 4 and CMD_LOG[4].u == p1 and approx(CMD_LOG[4].arg, 5.0), "E037 launcher projectile heals wielding p1")

	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 5：K08 E038 全局散布倍率（0% / 350% / 霰弹开关 / 三叉戟弧度 / 非散布类跳过）
-- ============================================================================
do
	CM.apply_mods("k08_spread_mult=0.0;k08_shotgun_spread_on=0")
	C.sync_weapon_layer()
	touch_all_weapons()
	check(approx(ar_cfg.weapon_info.spread_min, 0.0) and approx(ar_cfg.weapon_info.spread_max, 0.0), "E038 0% AR spread=0")
	check(approx(lnch_cfg.weapon_info.spread, 0.0), "E038 0% launcher spread=0")
	check(approx(sg_cfg.weapon_info.spread, 12.0), "E038 shotgun_spread_on=false keeps fixed_spread shotgun=12")
	check(approx(trident_cfg.weapon_info.spread, 0.3), "E038 shotgun_spread_on=false keeps fixed_spread trident=0.3")
	check(approx(arc_cfg.weapon_info.spread, 2.0), "E038 skips arc")

	CM.apply_mods("k08_spread_mult=3.5;k08_shotgun_spread_on=1")
	C.sync_weapon_layer()
	touch_all_weapons()
	check(approx(ar_cfg.weapon_info.spread_max, 52.5), "E038 350% AR spread_max=52.5")
	check(approx(sg_cfg.weapon_info.spread, 42.0), "E038 350% shotgun_spread_on=true scales shotgun to 42")
	check(approx(sg3_cfg.weapon_info.spread, 85.0), "E038 350% shotgun_03 clamped at 85 deg (30*3.5=105->85)")
	check(approx(trident_cfg.weapon_info.spread, 1.05), "E038 350% trident radian spread=0.3*3.5=1.05")
	check(approx(lnch_cfg.weapon_info.spread, 10.5), "E038 350% launcher spread=10.5")
	check(approx(enemy_gun_cfg.weapon_info.spread_max, 8.0), "E038 skips enemy gun")

	CM.apply_mods("reset")
	C.sync_weapon_layer()
	check(approx(ar_cfg.weapon_info.spread_max, 15.0) and approx(sg_cfg.weapon_info.spread, 12.0) and approx(trident_cfg.weapon_info.spread, 0.3), "E038 reset restores all spreads")
end

-- ============================================================================
-- 测试 6：K08 E039 站定架枪稳枪（0.3s 判定 / 临时覆写与抛错还原 / resync 不覆盖 / 换弹加速不负 / 迈步恢复）
-- ============================================================================
do
	CM.apply_mods("k08_bipod_on=1;k08_bipod_spread=0.70;k08_bipod_reload=2.0")
	p1_char_m.current_state = { name = "CharacterStateAim" }
	p1_char_m.is_aiming = true
	p1_char_m.mover_state.velocity = { x = 0, y = 0, z = 0 }

	local m_st = { spread = 1.0, spread_min = 0.2, spread_max = 1.0, reload_time = -1, rounds = 10, fire_timer = 1 }
	local s_st = { spread = 1.0, spread_min = 0.2, spread_max = 1.0 }
	local l_st = { spread = 0.5, reload_time = 0.15 }

	-- 先消化测试 5 reset 留下的挂起 resync，再设测试基线值
	FirearmComponent:update_masters({ [u_ar] = { state = m_st } }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	LauncherComponent:update_masters({ [u_lnch] = { state = l_st } }, 0.016)
	m_st.spread, m_st.spread_min, m_st.spread_max = 1.0, 0.2, 1.0
	s_st.spread, s_st.spread_min, s_st.spread_max = 1.0, 0.2, 1.0
	l_st.spread = 0.5

	-- 站定 0.2s (< 0.3s) 尚未生效
	B.tick(0.2)
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	check(approx(s_st._seen_spread_s, 1.0), "E039 not active before 0.3s")

	-- 再站定 0.15s (>= 0.3s) -> 散布收束 70%（乘 0.3），调完立刻还原！
	B.tick(0.15)
	FirearmComponent:update_masters({ [u_ar] = { state = m_st } }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	LauncherComponent:update_masters({ [u_lnch] = { state = l_st } }, 0.016)
	check(approx(m_st._seen_spread_m, 0.3) and approx(m_st._seen_smin_m, 0.06) and approx(m_st._seen_smax_m, 0.3), "E039 master spread shrunk by 70%")
	check(approx(m_st.spread, 1.0) and approx(m_st.spread_min, 0.2) and approx(m_st.spread_max, 1.0), "E039 master spread restored after call")
	check(approx(s_st._seen_spread_s, 0.3) and approx(s_st.spread, 1.0), "E039 slave spread shrunk and restored")
	check(approx(l_st._seen_spread, 0.15) and approx(l_st.spread, 0.5), "E039 launcher spread shrunk and restored")

	-- 抛错时仍 100% 恢复原状态并重抛错误
	s_st._throw_on_us = true
	local ok_err, err_msg = pcall(FirearmComponent.update_slaves, FirearmComponent, { [u_ar] = { state = s_st } }, 0.016)
	s_st._throw_on_us = nil
	check(not ok_err and tostring(err_msg):find("boom_fc_us", 1, true) ~= nil, "E039 rethrows original error")
	check(approx(s_st.spread, 1.0) and approx(s_st.spread_min, 0.2) and approx(s_st.spread_max, 1.0), "E039 restores spread even on error")

	-- resync 竞态回归：站定期间改变全局散布倍率 -> 首帧允许 reload_slave 写入新值不被 bipod 还原盖掉，下一帧正常收束新值！
	CM.apply_mods("k08_bipod_on=1;k08_bipod_spread=0.70;k08_spread_mult=2.0")
	C.sync_weapon_layer()
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	local new_smax = math.rad(30)
	check(approx(s_st.spread_max, new_smax), "E039 does not clobber newly reloaded spread_max during resync frame")
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	check(approx(s_st._seen_smax_s, new_smax * 0.3) and approx(s_st.spread_max, new_smax), "E039 shrinks and restores newly reloaded spread_max on next frame")
	CM.apply_mods("k08_bipod_on=1;k08_bipod_spread=0.70;k08_bipod_reload=2.0")
	C.sync_weapon_layer()
	FirearmComponent:update_masters({ [u_ar] = { state = m_st } }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	s_st.spread = 1.0

	-- 换弹加速（换弹时 is_aiming=false，仅需站定；reload_time 推进不扣成负跳过完成分支）
	p1_char_m.current_state = { name = "CharacterStateReload" }
	p1_char_m.is_aiming = false
	B.tick(0.05)
	m_st.reload_time = 0.05
	m_st.is_reloading = true
	m_st._reload_done = false
	FirearmComponent:update_masters({ [u_ar] = { state = m_st } }, 0.1) -- extra_dt = 1.0*0.1 = 0.1 -> clamp to 0 -> orig subtracts 0.1 -> <0 completes!
	check(m_st._reload_done == true and m_st.is_reloading == false, "E039 reload boost clamps >=0 before orig so completion triggers cleanly")

	-- 迈步立刻恢复
	p1_char_m.current_state = { name = "CharacterStateAimWalk" }
	p1_char_m.is_aiming = true
	p1_char_m.mover_state.velocity = { x = 3.0, y = 0, z = 0 }
	B.tick(0.016)
	FirearmComponent:update_slaves({ [u_ar] = { state = s_st } }, 0.016)
	check(approx(s_st._seen_spread_s, 1.0), "E039 moving immediately resets bipod")
	p1_char_m.mover_state.velocity = { x = 0, y = 0, z = 0 }
	p1_char_m.current_state = { name = "CharacterStateAim" }
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 7：K08 E040 开火物理后坐力（枪口反方向 / 防浮空 / 上限 / 坐车与无 mover 不发）
-- ============================================================================
do
	CMD_LOG = {}
	SIM_TIME = 300.0
	p1_mover_m.velocity = { x = 0, y = 0, z = 0 }
	p1._rot = { fx = 1, fy = 0, fz = 0 }
	CM.apply_mods("k08_recoil_force=10;k08_recoil_power_on=1")

	-- 7.1 Firearm 首击落地 -> 发 mover impulse，方向 (-1, 0, 0)
	local fm = { weapon_info = { power = 100 }, firing_auto = true, rounds = 10, fire_timer = 0, round_delay = 0.1 }
	FirearmComponent:update_masters({ [u_ar] = { state = fm } }, 0.016)
	check(#CMD_LOG == 1 and CMD_LOG[1].comp == "mover" and CMD_LOG[1].cmd == "impulse" and CMD_LOG[1].arg.x < -10 and approx(CMD_LOG[1].arg.y, 0) and approx(CMD_LOG[1].arg.z, 0), "E040 first ground shot sends backward impulse")

	-- 7.2 0.05s 内高频连发 -> 改发 velocity 防浮空，且速率上限 <= 24.0
	SIM_TIME = 300.05
	fm.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = fm } }, 0.016)
	check(#CMD_LOG == 2 and CMD_LOG[2].comp == "mover" and CMD_LOG[2].cmd == "velocity", "E040 rapid follow-up switches to velocity to prevent floating")
	check(math.abs(CMD_LOG[2].arg.x) <= 24.0 + 1e-4, "E040 horizontal speed clamped <= 24")

	-- 7.3 连续激光 / 喷火器 / 电弧 / 发射器均触发
	SIM_TIME = 301.0
	p1_mover_m.velocity = { x = 0, y = 0, z = 0 }
	BeamweaponComponent:update_masters({ [u_beam] = { state = { weapon_info = { power = 200 }, firing_auto = true, continous = true, round_delay = 0, overheated = false, disabled_timer = 0 } } }, 0.02)
	check(#CMD_LOG == 3 and CMD_LOG[3].comp == "mover", "E040 continuous beam applies dt-scaled recoil")
	FlameweaponComponent:update_masters({ [u_chem] = { state = { weapon_info = { power = 50 }, firing_auto = true, rounds = 50 } } }, 0.02)
	check(#CMD_LOG == 4 and CMD_LOG[4].comp == "mover", "E040 flame applies dt-scaled recoil")
	ArcweaponComponent:update_masters({ [u_arc] = { state = { was_charging = true, charging = false, heat = 0.8, heat_dissipation_per_second = 0.5, min_heat_to_fire = 0.2 } } }, 0.016)
	check(#CMD_LOG == 5 and CMD_LOG[5].comp == "mover", "E040 arc release applies recoil")
	LauncherComponent:do_fire(u_lnch, { rounds = 5 })
	check(#CMD_LOG == 6 and CMD_LOG[6].comp == "mover", "E040 launcher do_fire applies recoil")

	-- 7.4 坐车 / 倒地 / 鱼跃 / Unit.mover==nil 绝不发 mover 命令！
	local cnt_before = #CMD_LOG
	p1_char_m.current_state = { name = "CharacterStateSeated" }
	p1_char_m.is_seated = true
	LauncherComponent:do_fire(u_lnch, { rounds = 4 })
	p1_char_m.is_seated = false
	p1_char_m.current_state = { name = "CharacterStateDodge" }
	LauncherComponent:do_fire(u_lnch, { rounds = 3 })
	p1_char_m.current_state = { name = "CharacterStateAim" }
	p1_health_m.is_downed = true
	LauncherComponent:do_fire(u_lnch, { rounds = 2 })
	p1_health_m.is_downed = false
	local saved_mover = p1._mover
	p1._mover = nil
	LauncherComponent:do_fire(u_lnch, { rounds = 1 })
	p1._mover = saved_mover
	check(#CMD_LOG == cnt_before, "E040 sends NO mover command when seated/dodging/downed/mover==nil")

	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 8：K08 E041 扳机焊死（全自动 / 半自动 / 电弧满蓄 / 蓄力发射器防卡死 / 解焊 / 还原）
-- ============================================================================
do
	CMD_LOG = {}
	CM.apply_mods("k08_trigger_lock_on=1;k08_trigger_charge=auto_fire")
	local ws_ar = { rounds = 5, fully_automatic = true, semi_automatic = true, fire_timer = 0, is_reloading = false }
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = ws_ar }
	p1_inv.current_weapon = u_ar
	p1_char_m.current_state = { name = "CharacterStateAim" }

	-- 8.1 扣 1 帧扳机入焊
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == true and p1_char_m._seen_fire_auto == true, "E041 engages on trigger press")
	-- 松手后仍保持焊死，且退出后 input 还原为 false！
	p1_char_m.input.fire = false
	p1_char_m.input.fire_auto = false
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == true and p1_char_m._seen_fire_auto == true, "E041 holds trigger after player release")
	check(p1_char_m.input.fire == false and p1_char_m.input.fire_auto == false, "E041 restores cs.input table after orig_um")

	-- 8.2 打空弹匣立刻解焊
	ws_ar.rounds = 0
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == false and C._weld[p1] == nil, "E041 releases weld on empty magazine")

	-- 8.3 纯半自动枪：处于 Fire 状态且 fire_timer==0 时补发原版 firing_single
	ws_ar.rounds = 5
	ws_ar.fully_automatic = false
	ws_ar.semi_automatic = true
	ws_ar.fire_timer = 0
	ws_ar.firing_single = false
	p1_char_m.current_state = { name = "CharacterStateAimFire" }
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.fire = false
	CMD_LOG = {}
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(#CMD_LOG == 1 and CMD_LOG[1].iface == "weapon" and CMD_LOG[1].cmd == "firing_single", "E041 semi-auto sends vanilla firing_single")

	-- 8.4 扔雷状态 / 鱼跃输入立即解焊
	p1_char_m.current_state = { name = "CharacterStateThrow" }
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == false and C._weld[p1] == nil, "E041 breaks weld in CharacterStateThrow (no stuck grenade)")

	-- 8.5 电弧枪满蓄自动释放 & 保持松开直到 heat < min_heat_to_fire
	local ws_arc = { heat = 0.5, min_heat_to_fire = 0.2 }
	cur_state.entity_manager.component_name_to_contexts.arcweapon.master[u_arc] = { state = ws_arc }
	p1_inv.current_weapon = u_arc
	p1_char_m.current_state = { name = "CharacterStateAimFire" }
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.fire = false
	ws_arc.heat = 1.0
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == false and C._weld[p1].release_hold == true, "E041 arc releases trigger at full charge")
	ws_arc.heat = 0.0
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == true and C._weld[p1].release_hold == false, "E041 arc resumes charging after discharge")

	-- 8.6 蓄力发射器（fire_on_release）必须等到 burst_timer==nil 且 waiting_for_charge_release==nil 才重新蓄力
	local ws_mortar = { rounds = 6, attributes = { fire_on_release = true }, shot_charge_timer = 0.4, max_charge_time = 1.0, burst_timer = nil, waiting_for_charge_release = nil }
	cur_state.entity_manager.component_name_to_contexts.launcher.master[u_lnch] = { state = ws_mortar }
	p1_inv.current_weapon = u_lnch
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.fire = false
	ws_mortar.shot_charge_timer = 1.0
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == false and C._weld[p1].release_hold == true, "E041 mortar releases at max charge")
	-- 模拟原版开火后置 waiting_for_charge_release=true 和 burst_timer=0.1：必须继续保持松开！
	ws_mortar.shot_charge_timer = 0
	ws_mortar.waiting_for_charge_release = true
	ws_mortar.burst_timer = 0.1
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == false and C._weld[p1].release_hold == true, "E041 mortar stays released during burst_timer/waiting_for_charge_release")
	ws_mortar.waiting_for_charge_release = nil
	ws_mortar.burst_timer = nil
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == true and C._weld[p1].release_hold == false, "E041 mortar resumes charge once cleared")

	-- 8.7 策略 skip 跳过蓄力武器，C4 / 维修工具不焊
	CM.apply_mods("k08_trigger_lock_on=1;k08_trigger_charge=skip")
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(C._weld[p1] == nil, "E041 charge=skip does not weld mortar")
	p1_inv.current_weapon = u_satchel
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(C._weld[p1] == nil, "E041 does not weld satchel C4")
	p1_inv.current_weapon = u_repair
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(C._weld[p1] == nil, "E041 does not weld repair tool")
	p1_char_m.input.fire = false
	p1_inv.current_weapon = u_ar
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 9：K08 E042 开火随机卡壳（百分点 /100、拦开火与 RPC、不丢弹、按换弹键排障与 HUD、换枪/按住不放/持枪人死亡保底、排除一次性火箭）
-- ============================================================================
do
	SIM_TIME = 400.0
	FLOW_EVENTS = {}
	p1_char_m.input.reload = false
	p1_health_m.is_dead = false
	CM.apply_mods("k08_jam_chance=5.0;k08_jam_dur=0.6") -- 5.0 百分点 -> 0.05 概率
	local jam_m = { weapon_info = ar_cfg.weapon_info, magazine_capacity = 30, magazines_max = 12, rounds = 20, firing_auto = true, firing_single = false, fire_timer = 0, round_delay = 0.1, _single_rpc_count = 0 }
	local jam_s = { firing_auto = true, firing_single = false }
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = jam_m }
	cur_state.entity_manager.component_name_to_contexts.firearm.slave[u_ar] = { state = jam_s }
	p1_inv.current_weapon = u_ar
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)

	-- 9.1 随机数 0.06 >= 0.05 -> 不卡壳（证明百分点已除以 100！）
	C._wep_rand_override = function() return 0.06 end
	FirearmComponent:update_masters({ [u_ar] = { state = jam_m } }, 0.016)
	check(not C.is_weapon_jammed(u_ar, SIM_TIME), "E042 0.06 >= 5.0/100 does not jam")
	check(jam_m.rounds == 19, "E042 normal shot consumed 1 round")

	-- 9.2 随机数 0.04 < 0.05 -> 触发卡壳，清主从端 firing_auto，播 fire_empty，且为 wait_reload=true 不设到期时间
	C._wep_rand_override = function() return 0.04 end
	jam_m.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = jam_m } }, 0.016)
	local is_j0, rec0 = C.is_weapon_jammed(u_ar, SIM_TIME)
	check(is_j0 and type(rec0) == "table" and rec0.wait_reload == true and rec0.expire == nil, "E042 0.04 < 5.0/100 triggers wait_reload jam without auto-expire")
	check(jam_m.firing_auto == false and jam_s.firing_auto == false, "E042 clears master and local slave firing_auto")
	check(#FLOW_EVENTS >= 1 and FLOW_EVENTS[#FLOW_EVENTS].ev == "fire_empty", "E042 triggers fire_empty flow event")
	local rounds_at_jam = jam_m.rounds

	-- 9.3 卡壳期间：拦截 firing_single（不增 RPC 计数）和 firing_auto（变 false），不扣子弹
	FirearmComponent:command_master(u_ar, { state = jam_m }, "firing_single", nil)
	FirearmComponent:command_master(u_ar, { state = jam_m }, "firing_auto", true)
	FirearmComponent:update_masters({ [u_ar] = { state = jam_m } }, 0.016)
	check(jam_m._single_rpc_count == 0, "E042 blocks firing_single before RPC")
	check(jam_m.firing_auto == false and jam_m.rounds == rounds_at_jam, "E042 blocks firing_auto and wastes 0 rounds")

	-- 9.4 HUD 等按键时显示「卡壳！按换弹键排障」
	local hud_texts = {}
	local fake_gui = {
		current_font = "body",
		ui_scale_user = 1,
		move = function() end,
		set_ignore_position_scale = function() end,
		set_current_font = function() end,
		text = function(self, txt) hud_texts[#hud_texts + 1] = txt end,
	}
	registered_hud_fn(fake_gui, 0.016)
	local found_wait_hud = false
	for _, t in ipairs(hud_texts) do
		if tostring(t) == "卡壳！按换弹键排障" then found_wait_hud = true end
	end
	check(found_wait_hud, "E042 HUD displays wait-reload jam prompt")

	-- 9.5a 不按换弹 10 秒后仍卡着（绝不到期自动解除）
	SIM_TIME = 410.0
	C._wep_rand_override = function() return 0.99 end
	B.tick(0.016)
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(C.is_weapon_jammed(u_ar, SIM_TIME), "E042 stays jammed 10s later without reload press")
	FirearmComponent:command_master(u_ar, { state = jam_m }, "firing_single", nil)
	check(jam_m._single_rpc_count == 0, "E042 still blocks firing_single after 10s without reload")

	-- 9.5b 换枪（切副武器按换弹）再换回仍卡着
	p1_inv.current_weapon = u_plasma
	p1_char_m.input.reload = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.reload = false
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_inv.current_weapon = u_ar
	local j_back, r_back = C.is_weapon_jammed(u_ar, SIM_TIME)
	check(j_back and type(r_back) == "table" and r_back.wait_reload == true, "E042 switching weapon away and back keeps jam waiting for reload")

	-- 9.5c 手持卡壳枪按下换弹键：不拦原版 input.reload，进入排障倒计时，HUD 显示「排障中 0.4s」，dur 秒后放开
	p1_char_m.input.reload = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m.input.reload == true, "E042 does not block vanilla reload input")
	local j_clearing, r_clearing = C.is_weapon_jammed(u_ar, SIM_TIME)
	check(j_clearing and type(r_clearing) == "table" and r_clearing.wait_reload == false and approx(r_clearing.expire, 410.6), "E042 reload press starts dur countdown")
	SIM_TIME = 410.2
	check(C.is_weapon_jammed(u_ar, SIM_TIME), "E042 still jammed during clearing duration")
	hud_texts = {}
	registered_hud_fn(fake_gui, 0.016)
	local found_clearing_hud = false
	for _, t in ipairs(hud_texts) do
		if tostring(t) == "排障中 0.4s" then found_clearing_hud = true end
	end
	check(found_clearing_hud, "E042 HUD displays clearing countdown 0.4s")
	SIM_TIME = 410.65
	check(not C.is_weapon_jammed(u_ar, SIM_TIME), "E042 jam clears after k08_jam_dur elapsed post reload press")
	FirearmComponent:command_master(u_ar, { state = jam_m }, "firing_single", nil)
	check(jam_m._single_rpc_count == 1, "E042 firing_single works again after clearing finishes")
	hud_texts = {}
	registered_hud_fn(fake_gui, 0.016)
	check(#hud_texts == 0, "E042 HUD clears after jam ends")

	-- 9.5d 按住换弹键不放只算一次（不松手时再次卡壳不会立刻触发排障；松手再按才开始）
	C._trigger_weapon_jam(cur_state, u_ar, "firearm", jam_m, p1)
	-- 此时 p1_char_m.input.reload 仍保持 true（自 9.5c 一直按住未松）
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	B.tick(0.016)
	local j_held, r_held = C.is_weapon_jammed(u_ar, SIM_TIME)
	check(j_held and type(r_held) == "table" and r_held.wait_reload == true, "E042 holding reload continuously only counts once (does not clear new jam)")
	p1_char_m.input.reload = false
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.reload = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	local j_repress, r_repress = C.is_weapon_jammed(u_ar, SIM_TIME)
	check(j_repress and type(r_repress) == "table" and r_repress.wait_reload == false, "E042 releasing then pressing reload triggers clearing")
	p1_char_m.input.reload = false
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)

	-- 9.5e 保底：持枪人死亡自动清掉卡壳
	C._trigger_weapon_jam(cur_state, u_ar, "firearm", jam_m, p1)
	check(C.is_weapon_jammed(u_ar, SIM_TIME), "E042 jam active before wielder death")
	p1_health_m.is_dead = true
	B.tick(0.016)
	check(not C.is_weapon_jammed(u_ar, SIM_TIME), "E042 clears jam when wielder dies")
	p1_health_m.is_dead = false

	-- 9.6 一次性火箭（wep_law_01）与敌人枪绝不卡壳
	C._wep_rand_override = function() return 0.0 end
	local law_m = { magazine_capacity = 1, magazines_max = 0, rounds = 1, firing_auto = true, fire_timer = 0 }
	local enemy_m = { magazine_capacity = 20, magazines_max = 5, rounds = 20, firing_auto = true, fire_timer = 0 }
	FirearmComponent:update_masters({ [u_law] = { state = law_m }, [u_enemy_gun] = { state = enemy_m } }, 0.016)
	check(not C.is_weapon_jammed(u_law, SIM_TIME), "E042 skips single-use rocket wep_law_01")
	check(not C.is_weapon_jammed(u_enemy_gun, SIM_TIME), "E042 skips enemy gun")
	C._wep_rand_override = nil
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 10：play_blocked / 整局锁定 -> 层清空、全部放回原版 + on_reset 清理
-- ============================================================================
do
	CM.apply_mods("k07_pierce=piercing;k07_ap_on=1;k07_explosive_on=1;k07_element=burn;k08_spread_mult=0.0;k08_jam_chance=10.0")
	B.tick(0.55)
	touch_all_weapons()
	check(ar_cfg.weapon_info.attributes.piercing == true and ar_cfg.explosive_info ~= nil and approx(ar_cfg.weapon_info.spread_max, 0.0), "K07+K08 active before play_blocked")

	-- 模拟房里有普通玩家 / 整局锁定：PLAY_BLOCKED = true
	PLAY_BLOCKED = true
	B.tick(0.55)
	check(WP.ctl_sig == "", "play_blocked clears WeaponParamsMod ctl_sig")
	check(ar_cfg.weapon_info.attributes.piercing == nil and ar_cfg.weapon_info.attributes.armorpiercing == false, "play_blocked restores AR attributes")
	check(ar_cfg.explosive_info == nil and ar_cfg.weapon_info.hit_status_effects == nil, "play_blocked restores AR explosive_info & hse")
	check(approx(ar_cfg.weapon_info.spread_max, 15.0), "play_blocked restores AR spread_max=15")
	check(chem_cfg.weapon_info.hit_status_effects == chem_orig_hse, "play_blocked restores chem hse")

	-- 解除 play_blocked -> 自动恢复生效
	PLAY_BLOCKED = false
	B.tick(0.55)
	check(WP.ctl_sig ~= "" and ar_cfg.weapon_info.attributes.piercing == true and ar_cfg.explosive_info ~= nil, "unblocking play_blocked reapplies K07+K08")

	-- reset_session 清空按单位缓存
	C._k07_vamp_cd[p1] = { expire = 999 }
	C._weld[p1] = { weapon = u_ar }
	C._jam_until[u_ar] = { expire = 999 }
	B.reset_session(true)
	check(next(C._k07_vamp_cd) == nil and next(C._weld) == nil and next(C._jam_until) == nil and next(C._bipod_state) == nil, "reset_session clears all per-unit caches")
end

-- ============================================================================
-- 测试 11：补充边界回归（WEAPON_KIND 全覆盖 / 元素 4 档与去重 / 点射与过热解焊 / 威力加权 / Launcher 卡壳）
-- ============================================================================
do
	-- 11.1 WEAPON_KIND 覆盖全部 47 KEYS + 4 CTL_EXTRA_KEYS（一个不漏）
	local missing_kind = 0
	for _, k in ipairs(WP.KEYS) do
		if not C.WEAPON_KIND[k] then missing_kind = missing_kind + 1 end
	end
	for _, k in ipairs(WP.CTL_EXTRA_KEYS) do
		if C.WEAPON_KIND[k] ~= "grenade" then missing_kind = missing_kind + 1 end
	end
	check(missing_kind == 0 and #WP.KEYS == 47 and #WP.CTL_EXTRA_KEYS == 4, "WEAPON_KIND covers all 47 KEYS + 4 player grenades")

	-- 11.2 E035 全部 4 档映射 + 已有同名模板去重（wep_submachinegun_01 原版带 bullet_stun）
	local smg_cfg = {
		weapon_info = {
			power = 60, firerate = 700, spread_min = 0.5, spread_max = 4, magazine_capacity = 50,
			attributes = { fully_automatic = true, armorpiercing = false },
			hit_status_effects = { "bullet_stun" },
		},
	}
	local smg_orig_hse = smg_cfg.weapon_info.hit_status_effects
	local u_smg = mk_unit("equipment/wep_submachinegun_01", smg_cfg, { equipment = true, firearm = true })
	local expect_map = { burn = "small_burn", poison = "poison_damage", frost = "flashbang_slow", stun = "bullet_stun" }
	for opt, tpl in pairs(expect_map) do
		CM.apply_mods("k07_element=" .. opt)
		C.sync_weapon_layer()
		LoadoutSettings.get_upgraded_settings(u_ar, 0)
		LoadoutSettings.get_upgraded_settings(u_smg, 0)
		check(type(ar_cfg.weapon_info.hit_status_effects) == "table" and ar_cfg.weapon_info.hit_status_effects[1] == tpl, "E035 element " .. opt .. " -> " .. tpl)
		if opt == "stun" then
			check(#smg_cfg.weapon_info.hit_status_effects == 1 and smg_cfg.weapon_info.hit_status_effects[1] == "bullet_stun" and smg_cfg.weapon_info.hit_status_effects ~= smg_orig_hse, "E035 stun deduplicates existing bullet_stun without mutating orig")
		else
			check(#smg_cfg.weapon_info.hit_status_effects == 2 and smg_cfg.weapon_info.hit_status_effects[1] == "bullet_stun" and smg_cfg.weapon_info.hit_status_effects[2] == tpl, "E035 " .. opt .. " appends to smg bullet_stun")
		end
	end
	CM.apply_mods("reset")
	C.sync_weapon_layer()
	check(smg_cfg.weapon_info.hit_status_effects == smg_orig_hse, "E035 reset restores smg original hit_status_effects ref")

	-- 11.3 E040 威力加权开/关对比 + 远端射手不发 mover 命令
	SIM_TIME = 500.0
	p1_mover_m.velocity = { x = 0, y = 0, z = 0 }
	p1._rot = { fx = 1, fy = 0, fz = 0 }
	CMD_LOG = {}
	CM.apply_mods("k08_recoil_force=8;k08_recoil_power_on=1")
	C.apply_k08_recoil(cur_state, u_ar, { weapon_info = { power = 60 } }, false, 1, "firearm")
	local spd_light = math.abs(CMD_LOG[#CMD_LOG].arg.x)
	SIM_TIME = 501.0
	p1_mover_m.velocity = { x = 0, y = 0, z = 0 }
	C.apply_k08_recoil(cur_state, u_ar, { weapon_info = { power = 400 } }, false, 1, "firearm")
	local spd_heavy = math.abs(CMD_LOG[#CMD_LOG].arg.x)
	check(spd_heavy > spd_light * 1.5, "E040 power weight makes heavy weapon recoil stronger than light")

	CM.apply_mods("k08_recoil_force=8;k08_recoil_power_on=0")
	SIM_TIME = 502.0
	p1_mover_m.velocity = { x = 0, y = 0, z = 0 }
	C.apply_k08_recoil(cur_state, u_ar, { weapon_info = { power = 60 } }, false, 1, "firearm")
	local spd_nw1 = math.abs(CMD_LOG[#CMD_LOG].arg.x)
	SIM_TIME = 503.0
	p1_mover_m.velocity = { x = 0, y = 0, z = 0 }
	C.apply_k08_recoil(cur_state, u_ar, { weapon_info = { power = 400 } }, false, 1, "firearm")
	local spd_nw2 = math.abs(CMD_LOG[#CMD_LOG].arg.x)
	check(approx(spd_nw1, spd_nw2), "E040 power_on=false gives equal recoil regardless of weapon power")

	local log_n = #CMD_LOG
	C.apply_k08_recoil(cur_state, u_sg3, { weapon_info = { power = 200 } }, false, 1, "firearm")
	check(#CMD_LOG == log_n, "E040 remote shooter p3 does not send local mover command")

	-- 11.4 E041 点射重置、激光过热解焊、dodge 中断按键解焊、抛错恢复 cs.input
	CM.apply_mods("k08_trigger_lock_on=1")
	local ws_burst = { rounds = 15, fully_automatic = false, semi_automatic = true, burst_rounds = 3, burst_rounds_fired = 0 }
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = ws_burst }
	p1_inv.current_weapon = u_ar
	p1_char_m.current_state = { name = "CharacterStateAimFire" }
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.fire = false
	ws_burst.burst_rounds_fired = 3
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == false and C._weld[p1].burst_reset == true, "E041 burst weapon releases 1 frame to reset burst_rounds_fired")
	ws_burst.burst_rounds_fired = 0
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(p1_char_m._seen_fire == true and C._weld[p1].burst_reset == false, "E041 burst weapon resumes firing next frame")

	-- 抛错时 cs.input 依然恢复为 false
	p1_char_m._throw_cc = true
	local ok_cc_err = pcall(CharacterComponent.update_masters, CharacterComponent, { [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m._throw_cc = nil
	check(not ok_cc_err and p1_char_m.input.fire == false and p1_char_m.input.fire_auto == false, "E041 restores cs.input even on error")

	-- dodge 按键立即解焊
	p1_char_m.input.dodge = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.dodge = false
	check(C._weld[p1] == nil and p1_char_m._seen_fire == false, "E041 dodge input immediately breaks weld")

	-- 激光过热解焊
	local ws_beam = { heat = 0.5, overheated = false, disabled_timer = 0 }
	cur_state.entity_manager.component_name_to_contexts.beamweapon.master[u_beam] = { state = ws_beam }
	p1_inv.current_weapon = u_beam
	p1_char_m.input.fire = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	p1_char_m.input.fire = false
	check(C._weld[p1] ~= nil, "E041 beam welds while cool")
	ws_beam.overheated = true
	CharacterComponent:update_masters({ [p1] = { state = p1_char_m } }, 0.016)
	check(C._weld[p1] == nil and p1_char_m._seen_fire == false, "E041 beam breaks weld on overheat")

	-- 11.5 E042 Launcher 卡壳与关开关立刻解卡
	SIM_TIME = 600.0
	CM.apply_mods("k08_jam_chance=10.0;k08_jam_dur=1.0")
	C._wep_rand_override = function() return 0.01 end
	local ljam = { magazine_capacity = 6, magazines_max = 4, rounds = 6, firing_auto = true, _do_fire_count = 0, _single_rpc_count = 0 }
	LauncherComponent:do_fire(u_lnch, ljam)
	check(ljam._do_fire_count == 1 and C.is_weapon_jammed(u_lnch, SIM_TIME), "E042 launcher jams after shot")
	LauncherComponent:do_fire(u_lnch, ljam)
	LauncherComponent:command_master(u_lnch, { state = ljam }, "firing_single", nil)
	check(ljam._do_fire_count == 1 and ljam._single_rpc_count == 0 and ljam.rounds == 5, "E042 launcher blocks firing while jammed without losing rounds")
	CM.apply_mods("k08_jam_chance=0")
	B.tick(0.016)
	check(not C.is_weapon_jammed(u_lnch, SIM_TIME), "E042 turning jam_chance to 0 clears active jam immediately")
	C._wep_rand_override = nil
	CM.apply_mods("reset")
	C.sync_weapon_layer()
end

-- ============================================================================
-- 测试 12：K09 E043 连杀加速（多通道击杀去重 / 封顶 / 移速 / 各类武器射速临时改后恢复 / 掉血与顶盾清零 / HUD）
-- ============================================================================
do
	SIM_TIME = 700.0
	p1_health_m.hitpoints = 100
	p1_health_m.hitpoints_real = 100
	p1_health_m.max_hitpoints = 100
	p1_health_m.is_dead = false
	p1_health_m.is_downed = false
	local p1_shield_m = { shieldpoints = 100, max_shieldpoints = 100, _apply_sp = true }
	cur_state.entity_manager.component_name_to_contexts.shield.master[p1] = { state = p1_shield_m }
	p1_inv.current_weapon = u_ar
	p1_inv.primary_weapon = u_ar

	-- 补装 K09/K10 全部晚到钩子
	B.tick(0.016)
	check(StateGame._hb_ctl_wep_sg_kill == true and StateGame._hb_ctl_wep_sg_stat == true, "late-hook StateGame.on_killed/rpc_add_to_stat installed")
	check(HealthComponent._hb_ctl_wep_hc_cm == true and ShieldComponent._hb_ctl_wep_sc_cm == true, "late-hook Health/Shield command_master (k09_streak) installed")
	check(ArcweaponComponent._hb_ctl_wep_ac_cs == true and BeamweaponComponent._hb_ctl_wep_bc_us == true and LauncherComponent._hb_ctl_wep_lc_us == true, "late-hook Arc cs & Beam/Launcher us installed")
	check(FirearmComponent._hb_ctl_ammo_fc_um == true and FlameweaponComponent._hb_ctl_ammo_flc_um == true and LauncherComponent._hb_ctl_ammo_lc_df == true, "late-hook K10 Firearm/Flame/Launcher empty_swap installed")
	check(BeamweaponComponent._hb_ctl_ammo_bc_um == true and ArcweaponComponent._hb_ctl_ammo_ac_um == true and MeleeComponent._hb_ctl_ammo_mc_cm == true and CharacterStateReload._hb_ctl_ammo_csr_exit == true, "late-hook K10 Beam/Arc/Melee/ReloadExit installed")

	CM.apply_mods("k09_streak_on=1;k09_streak_move=0.10;k09_streak_rof=0.10;k09_streak_max=4;k09_streak_shield_reset_on=0")

	-- 12.1 多通道同怪击杀去重（on_killed + rpc_add_to_stat + HealthComponent 仅计 1 层）
	local bug_a = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true })
	local bug_a_hm = { hitpoints = 10, hitpoints_real = 10, max_hitpoints = 100, constitution = 0, _apply_hp = true }
	StateGame.on_killed(cur_state, bug_a, u_ar, p1)
	StateGame.rpc_add_to_stat(cur_state, "host", p1, bug_a, u_ar, "kills", 1)
	HealthComponent:command_master(bug_a, { state = bug_a_hm }, "do_damage", { power = 50, owner_unit = p1, attacker_unit = u_ar })
	check(C.get_k09_streak(p1) == 1, "E043 deduplicates same-victim kill across all 3 channels (got " .. tostring(C.get_k09_streak(p1)) .. ")")

	-- 远端玩家 p3 击杀不叠本机，友杀不叠
	local bug_rem = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true })
	StateGame.on_killed(cur_state, bug_rem, u_sg3, p3_remote)
	StateGame.on_killed(cur_state, p2, u_ar, p1)
	check(C.get_k09_streak(p3_remote) == 0 and C.get_k09_streak(p1) == 1, "E043 ignores remote player and friendly kill")

	-- 叠至封顶 4 层（杀 6 只只停在 4）
	for i = 1, 5 do
		local b = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true })
		StateGame.rpc_add_to_stat(cur_state, "host", p1, b, u_ar, "kills", 1)
	end
	check(C.get_k09_streak(p1) == 4, "E043 caps stacks at k09_streak_max=4 (got " .. tostring(C.get_k09_streak(p1)) .. ")")

	-- 12.2 移速总线加成 = 1 + 4 * 0.10 = 1.4
	check(approx(B.speed_mult(cur_state, p1), 1.4), "E043 speed bus mult = 1.4x (got " .. tostring(B.speed_mult(cur_state, p1)) .. ")")

	-- 12.3 射速：先跑 1 帧消化此前测试留下的 WP.gen resync 帧，再测稳态临时修改与 100% 还原
	local st_fa_m = { round_delay = 0.28, rounds = 20, magazine_capacity = 30, firing_auto = false }
	local st_fa_s = { round_delay = 0.28 }
	FirearmComponent:update_masters({ [u_ar] = { state = st_fa_m } }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = { state = st_fa_s } }, 0.016)
	FirearmComponent:update_masters({ [u_ar] = { state = st_fa_m } }, 0.016)
	FirearmComponent:update_slaves({ [u_ar] = { state = st_fa_s } }, 0.016)
	check(approx(st_fa_m._seen_rd_m, 0.20) and approx(st_fa_m.round_delay, 0.28), "E043 firearm master round_delay 0.28/1.4=0.20 and restored")
	check(approx(st_fa_s._seen_rd_s, 0.20) and approx(st_fa_s.round_delay, 0.28), "E043 firearm slave round_delay 0.28/1.4=0.20 and restored")
	st_fa_m._throw_on_um = true
	local ok_e = pcall(FirearmComponent.update_masters, FirearmComponent, { [u_ar] = { state = st_fa_m } }, 0.016)
	st_fa_m._throw_on_um = nil
	check(not ok_e and approx(st_fa_m.round_delay, 0.28), "E043 restores round_delay even when orig throws")

	-- Launcher 主从双端 round_delay + burst_round_delay + 蓄力加速
	local st_lc_m = { round_delay = 0.70, burst_round_delay = 0.14, charging_shot = false, shot_charge_timer = 0.2, max_charge_time = 1.0 }
	local st_lc_s = { round_delay = 0.70 }
	LauncherComponent:update_masters({ [u_lnch] = { state = st_lc_m } }, 0.016)
	LauncherComponent:update_slaves({ [u_lnch] = { state = st_lc_s } }, 0.016)
	st_lc_m.charging_shot = true
	LauncherComponent:update_masters({ [u_lnch] = { state = st_lc_m } }, 0.1)
	LauncherComponent:update_slaves({ [u_lnch] = { state = st_lc_s } }, 0.1)
	check(approx(st_lc_m._seen_rd_m, 0.50) and approx(st_lc_m._seen_brd_m, 0.10) and approx(st_lc_m.round_delay, 0.70), "E043 launcher master round/burst delay scaled and restored")
	check(approx(st_lc_m.shot_charge_timer, 0.24), "E043 launcher charging accelerated by (rof-1)*dt")
	check(approx(st_lc_s._seen_rd_s, 0.50) and approx(st_lc_s.round_delay, 0.70), "E043 launcher slave round_delay scaled and restored")

	-- 激光（脉冲缩 round_delay / 持续降 heat_increase）+ 电弧（增 heat_per_second）
	local st_bm_pulse_m = { continous = false, round_delay = 0.28 }
	local st_bm_pulse_s = { continous = false, round_delay = 0.28 }
	local st_bm_cont_m = { continous = true, round_delay = 0, heat_increase = 0.70 }
	BeamweaponComponent:update_masters({ [u_beam] = { state = st_bm_pulse_m } }, 0.016)
	BeamweaponComponent:update_slaves({ [u_beam] = { state = st_bm_pulse_s } }, 0.016)
	BeamweaponComponent:update_masters({ [u_beam] = { state = st_bm_pulse_m } }, 0.016)
	BeamweaponComponent:update_slaves({ [u_beam] = { state = st_bm_pulse_s } }, 0.016)
	check(approx(st_bm_pulse_m._seen_rd_m, 0.20) and approx(st_bm_pulse_m.round_delay, 0.28) and approx(st_bm_pulse_s._seen_rd_s, 0.20), "E043 pulse beam round_delay scaled both ends")
	BeamweaponComponent:update_masters({ [u_beam] = { state = st_bm_cont_m } }, 0.016)
	check(approx(st_bm_cont_m._seen_hi_m, 0.50) and approx(st_bm_cont_m.heat_increase, 0.70), "E043 continuous beam heat_increase lowered and restored")

	local st_arc_m = { heat_per_second = 0.5, charging = true, heat = 0.2 }
	ArcweaponComponent:update_masters({ [u_arc] = { state = st_arc_m } }, 0.016)
	ArcweaponComponent:update_masters({ [u_arc] = { state = st_arc_m } }, 0.016)
	check(approx(st_arc_m._seen_hps, 0.70) and approx(st_arc_m.heat_per_second, 0.5), "E043 arc heat_per_second x1.4=0.70 and restored")

	-- 12.4 HUD 显示「连杀 x4」
	local hud_texts = {}
	local fake_gui = {
		current_font = "body", ui_scale_user = 1,
		move = function() end, set_ignore_position_scale = function() end, set_current_font = function() end,
		text = function(self, txt) hud_texts[#hud_texts + 1] = txt end,
	}
	registered_hud_fn(fake_gui, 0.016)
	local found_streak_hud = false
	for _, t in ipairs(hud_texts) do
		if tostring(t):find("连杀 x4", 1, true) then found_streak_hud = true end
	end
	check(found_streak_hud, "E043 HUD displays '连杀 x4'")

	-- 12.5 顶盾挨打：k09_streak_shield_reset_on=0 不清零，开=1 清零；真实掉血清零；0 伤不清零
	ShieldComponent:command_master(p1, { state = p1_shield_m }, "do_damage", { power = 20 })
	check(C.get_k09_streak(p1) == 4, "E043 shield hit does NOT reset when k09_streak_shield_reset_on=0")
	CM.apply_mods("k09_streak_on=1;k09_streak_shield_reset_on=1")
	ShieldComponent:command_master(p1, { state = p1_shield_m }, "do_damage", { power = 20 })
	check(C.get_k09_streak(p1) == 0, "E043 shield hit resets when k09_streak_shield_reset_on=1")

	-- 重新叠 2 层再测 0 伤不清空 & 真掉血清空
	local b1 = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true })
	local b2 = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true })
	StateGame.on_killed(cur_state, b1, u_ar, p1)
	StateGame.on_killed(cur_state, b2, u_ar, p1)
	check(C.get_k09_streak(p1) == 2, "E043 rebuilt 2 stacks")
	p1_health_m._apply_hp = true
	p1._immune_armor = true
	HealthComponent:command_master(p1, { state = p1_health_m }, "do_damage", { power = 25 })
	p1._immune_armor = nil
	check(C.get_k09_streak(p1) == 2, "E043 0-damage deflected hit does NOT reset streak")
	HealthComponent:command_master(p1, { state = p1_health_m }, "do_damage", { power = 15 })
	p1_health_m._apply_hp = nil
	p1_health_m.hitpoints = 100
	p1_health_m.hitpoints_real = 100
	check(C.get_k09_streak(p1) == 0, "E043 real HP loss clears streak to 0")
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 13：K09 E044 满匣首击超伤（含 chambered cap+1 防误判、激光冷管、发射器抛射物、与 206 取较大值）
-- ============================================================================
do
	SIM_TIME = 750.0
	CM.apply_mods("k09_first_shot_mult=4.0")
	p1_inv.current_weapon = u_ar
	p1_inv.primary_weapon = u_ar

	-- 13.1 chambered 满匣（cap=30, rounds=31）：第 1 发开窗，霰弹多丸共享；第 2 发（rounds=30）绝不误触！
	local f_st = { magazine_capacity = 30, rounds = 31, firing_auto = true, fire_timer = 0, round_delay = 0.1, is_reloading = false }
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = f_st }
	FirearmComponent:update_masters({ [u_ar] = { state = f_st } }, 0.016)
	check(f_st.rounds == 30, "E044 chambered shot 1 consumed 1 round (31->30)")
	local d1 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	local d1_pellet2 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d1, 400.0) and approx(d1_pellet2, 400.0), "E044 shot 1 pellets share 4.0x window (" .. tostring(d1) .. ")")

	-- 窗口 0.15s 后过期
	SIM_TIME = 750.20
	local d_exp = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d_exp, 100.0), "E044 window expires after 0.15s")

	-- 第 2 发（此时 rounds == 30 == cap，chambered 退膛后绝不能再算首发！）
	f_st.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = f_st } }, 0.016)
	check(f_st.rounds == 29, "E044 chambered shot 2 consumed 1 round (30->29)")
	local d2 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d2, 100.0), "E044 chambered shot 2 (rounds==cap) MUST NOT re-trigger first shot (" .. tostring(d2) .. ")")

	-- 换弹补满到 30（空仓重装）后重新获得首发资格
	f_st.rounds = 30
	f_st.firing_auto = false
	FirearmComponent:update_masters({ [u_ar] = { state = f_st } }, 0.016)
	f_st.firing_auto = true
	f_st.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = f_st } }, 0.016)
	local d3 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d3, 400.0), "E044 reloaded to full mag re-arms first shot 4.0x")

	-- 13.2 激光冷管起射（heat <= 0.02）开 0.3s 窗口，热管起射不触发
	SIM_TIME = 751.0
	p1_inv.current_weapon = u_beam
	local bm_st = { heat = 0.01, firing_auto = false, overheated = false, disabled_timer = 0 }
	cur_state.entity_manager.component_name_to_contexts.beamweapon.master[u_beam] = { state = bm_st }
	BeamweaponComponent:update_masters({ [u_beam] = { state = bm_st } }, 0.016)
	bm_st.firing_auto = true
	BeamweaponComponent:update_masters({ [u_beam] = { state = bm_st } }, 0.016)
	local db_cold = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_beam })
	check(approx(db_cold, 400.0), "E044 beam cold start (heat<=0.02) gets 4.0x")
	SIM_TIME = 751.35
	local db_late = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_beam })
	check(approx(db_late, 100.0), "E044 beam cold window expires after 0.3s")
	-- 停火再热管起射（heat=0.25）不触发
	bm_st.firing_auto = false
	bm_st.heat = 0.25
	BeamweaponComponent:update_masters({ [u_beam] = { state = bm_st } }, 0.016)
	bm_st.firing_auto = true
	BeamweaponComponent:update_masters({ [u_beam] = { state = bm_st } }, 0.016)
	local db_hot = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_beam })
	check(approx(db_hot, 100.0), "E044 beam hot start (heat=0.25) does not trigger first shot")

	-- 13.3 发射器首发抛射物 AoE 共享（同颗榴弹炸两只怪均 4x，第二颗普通榴弹 1x）
	SIM_TIME = 752.0
	local l_st = { magazine_capacity = 6, rounds = 6, is_reloading = false }
	LauncherComponent:do_fire(u_lnch, l_st)
	local proj_a = mk_unit("equipment/equipment_impact_grenade_02", proj_cfg, { explosive = true })
	local proj_b = mk_unit("equipment/equipment_impact_grenade_02", proj_cfg, { explosive = true })
	local enemy2 = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true }, { x = 9, y = 0 })
	local dp1 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = proj_a, ignore_shields = false })
	local dp2 = HealthComponent:command_master(enemy2, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = proj_a, ignore_shields = false })
	local dp3 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = proj_b, ignore_shields = false })
	check(approx(dp1, 400.0) and approx(dp2, 400.0) and approx(dp3, 100.0), "E044 launcher first projectile AoE shared and 2nd projectile is 1x")

	-- 13.4 单发弹匣 + 老字段 206（last_round_mult）取较大值不连乘！
	SIM_TIME = 753.0
	p1_inv.current_weapon = u_ar
	CM.apply_mods("k09_first_shot_mult=4.0;last_round_mult=3.0")
	local single_st = { magazine_capacity = 1, rounds = 1, firing_auto = true, fire_timer = 0, round_delay = 0.2, is_reloading = false }
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = single_st }
	FirearmComponent:update_masters({ [u_ar] = { state = single_st } }, 0.016)
	check(single_st.rounds == 0, "E044 single-shot mag depleted to 0 (both first and last round)")
	local d_max1 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d_max1, 400.0), "E044 + 206 takes max(4.0, 3.0)=4.0 without multiplying (got " .. tostring(d_max1) .. ")")

	CM.apply_mods("k09_first_shot_mult=2.5;last_round_mult=5.0")
	local d_max2 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d_max2, 500.0), "E044 + 206 takes max(2.5, 5.0)=5.0 without multiplying (got " .. tostring(d_max2) .. ")")
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 14：K09 E045 过热超频（激光/电弧）与电弧满蓄力过载惩罚（倒数/警报/松手清零/三档惩罚只罚本人一次）
-- ============================================================================
do
	SIM_TIME = 800.0
	CM.apply_mods("k09_overheat_on=1;k09_overheat_mult=2.0;k09_arc_overload_on=1;k09_arc_grace=1.0;k09_arc_punish=half_hp")

	-- 14.1 激光按热量比例增伤（heat=0 -> 1.0, 0.5 -> 1.5, 1.0 -> 2.0）
	local bm_st = { heat = 0.0 }
	cur_state.entity_manager.component_name_to_contexts.beamweapon.master[u_beam] = { state = bm_st }
	p1_inv.current_weapon = u_beam
	local d_b0 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_beam })
	bm_st.heat = 0.5
	local d_b5 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_beam })
	bm_st.heat = 1.0
	local d_b1 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_beam })
	check(approx(d_b0, 100.0) and approx(d_b5, 150.0) and approx(d_b1, 200.0), "E045 beam linear overheat mult 1.0/1.5/2.0")

	-- 14.2 电弧松手 heat 立刻清 0 后，command_slave show_hits 传 arg.heat=0.8 仍准确算 1.8x
	local arc_st = { heat = 0.0, charging = false, was_charging = false }
	cur_state.entity_manager.component_name_to_contexts.arcweapon.master[u_arc] = { state = arc_st }
	p1_inv.current_weapon = u_arc
	ArcweaponComponent:command_slave(u_arc, { state = arc_st }, "show_hits", { heat = 0.8, hits = { enemy1 } })
	local d_arc = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_arc })
	check(approx(d_arc, 180.0), "E045 arc uses cached command_slave arg.heat=0.8 -> 1.8x (got " .. tostring(d_arc) .. ")")

	-- 14.3 电弧满蓄力过载倒数、警报音、HUD、松手清零
	cur_state.world_proxy = { get_timpani_world = function() return {} end }
	TIMPANI_EVENTS = {}
	CMD_LOG = {}
	arc_st.charging = true
	arc_st.heat = 1.0
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.4)
	check(type(C._k09_arc_overload[u_arc]) == "table" and approx(C._k09_arc_overload[u_arc].hold, 0.4), "E045 overload timer counts while full-charged")
	check(#TIMPANI_EVENTS >= 1 and TIMPANI_EVENTS[1].name == "game_hellbomb_count", "E045 triggers vanilla game_hellbomb_count alarm")
	local hud_texts = {}
	local fake_gui = {
		current_font = "body", ui_scale_user = 1,
		move = function() end, set_ignore_position_scale = function() end, set_current_font = function() end,
		text = function(self, txt) hud_texts[#hud_texts + 1] = txt end,
	}
	registered_hud_fn(fake_gui, 0.016)
	local found_ov_hud = false
	for _, t in ipairs(hud_texts) do
		if tostring(t):find("电弧过载", 1, true) then found_ov_hud = true end
	end
	check(found_ov_hud, "E045 HUD shows red arc overload countdown")

	-- 宽限内松手 -> 立刻清零，不惩罚
	arc_st.charging = false
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.1)
	check(C._k09_arc_overload[u_arc] == nil and #CMD_LOG == 0, "E045 releasing before grace clears timer without penalty")

	-- 14.4 超时惩罚 1：half_hp（精准按最大血量 50% 只打自己一人一次）
	p1_health_m.hitpoints = 100
	p1_health_m.hitpoints_real = 100
	p1_health_m.max_hitpoints = 200
	CMD_LOG = {}
	arc_st.charging = true
	arc_st.heat = 1.0
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.6)
	SIM_TIME = 800.6
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.5)
	check(#CMD_LOG == 1 and CMD_LOG[1].u == p1 and CMD_LOG[1].comp == "health" and CMD_LOG[1].cmd == "do_damage" and approx(CMD_LOG[1].arg.power, 100.0), "E045 half_hp deals 50% of max_hp=200 (100) only to self")
	check(arc_st.charging == false and arc_st.heat == 0, "E045 overload aborts charge and resets heat")
	-- 若外部未松手重塞满蓄，同一周期不二次惩罚
	arc_st.charging = true
	arc_st.heat = 1.0
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.5)
	check(#CMD_LOG == 1, "E045 overload punishes only once per full-charge hold")

	-- 14.5 超时惩罚 2：instant_kill（扣穿 constitution 跳过倒地直接电死本人）
	arc_st.charging = false
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.05)
	CM.apply_mods("k09_overheat_on=1;k09_arc_overload_on=1;k09_arc_grace=0.5;k09_arc_punish=instant_kill")
	CMD_LOG = {}
	arc_st.charging = true
	arc_st.heat = 1.0
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.6)
	check(#CMD_LOG == 1 and CMD_LOG[1].u == p1 and CMD_LOG[1].arg.power >= 9999 and CMD_LOG[1].arg.ignore_shields == true and CMD_LOG[1].arg.armorignore == true, "E045 instant_kill sends lethal armor+shield-ignoring damage only to self")

	-- 14.6 超时惩罚 3：self_boom（走 CustomModifiersMod.safe_explosion 在自己位置自爆）
	arc_st.charging = false
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.05)
	local boom_calls = 0
	cur_state.explosion_manager = {
		do_explosion = function(self, ign, pos, info)
			boom_calls = boom_calls + 1
		end,
	}
	Vector3Aux = { box = function(t, v) return v end, unbox = function(v) return v end }
	CM.apply_mods("k09_overheat_on=1;k09_arc_overload_on=1;k09_arc_grace=0.5;k09_arc_punish=self_boom")
	arc_st.charging = true
	arc_st.heat = 1.0
	ArcweaponComponent:update_masters({ [u_arc] = { state = arc_st } }, 0.6)
	check(boom_calls == 1, "E045 self_boom triggers safe_explosion once at self pos")
	p1_health_m.max_hitpoints = 100
	cur_state.world_proxy = nil
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 15：K09 E046 距离伤害曲线 & E047 专注火力
-- ============================================================================
do
	SIM_TIME = 850.0
	p1.x, p1.y = 0, 0
	p1_inv.current_weapon = u_ar
	p1_inv.primary_weapon = u_ar
	CM.apply_mods("k09_near_dist=5;k09_near_mult=2.0;k09_far_dist=20;k09_far_mult=0.5")

	-- 15.1 三段距离（近 4m -> 2.0x、中 12m -> 1.0x、远 25m -> 0.5x），手雷/榴弹用射手距离，炮台/DOT 排除
	enemy1.x, enemy1.y = 4, 0
	local dn = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	enemy1.x, enemy1.y = 12, 0
	local dm = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	enemy1.x, enemy1.y = 25, 0
	local df = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	local dg = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_gren, ignore_shields = false })
	local dt_tur = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = turret1 })
	local dt_dot = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar, armorignore = true, ignore_authoritative = true })
	check(approx(dn, 200.0) and approx(dm, 100.0) and approx(df, 50.0), "E046 3-segment distance curve (4m=2x, 12m=1x, 25m=0.5x)")
	check(approx(dg, 50.0), "E046 player grenade uses shooter-to-victim horizontal distance")
	check(approx(dt_tur, 100.0) and approx(dt_dot, 100.0), "E046 excludes turret and DOT damage")
	enemy1.x, enemy1.y = 8, 0

	-- 15.2 E047 专注火力：首击 1.0 -> 0.25s 节流 -> 叠层含光能盾 -> 封顶 -> 换目标清零 -> 超时清零
	CM.apply_mods("k09_focus_on=1;k09_focus_step=0.20;k09_focus_cap=1.50;k09_focus_timeout=2.0")
	local enemy_b = mk_unit("characters/bug_warrior", nil, { enemy = true, health = true })
	local f0 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	SIM_TIME = 850.10 -- <0.25s 节流不叠层
	local f0_th = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	SIM_TIME = 850.30 -- >=0.25s 叠第 1 层 -> 1.2x
	local f1 = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	SIM_TIME = 850.60 -- 打光能盾同样叠第 2 层 -> 1.4x
	local f2_sh = ShieldComponent:command_master(enemy1, { state = enemy_shield_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	SIM_TIME = 850.90 -- 第 3 层 1.6x 钳制到封顶 1.5x
	local f3_cap = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(f0, 100.0) and approx(f0_th, 100.0) and approx(f1, 120.0) and approx(f2_sh, 140.0) and approx(f3_cap, 150.0), "E047 focus fire throttle 0.25s, shield stack, and cap=1.5x")

	-- 换目标清零
	SIM_TIME = 851.20
	local f_sw = HealthComponent:command_master(enemy_b, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(f_sw, 100.0) and C._k09_focus[p1].stacks == 0, "E047 switching target resets stacks to 0")

	-- 再叠 1 层后超时 > 2.0s 清零
	SIM_TIME = 851.50
	local f_b1 = HealthComponent:command_master(enemy_b, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	SIM_TIME = 853.60
	local f_to = HealthComponent:command_master(enemy_b, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(f_b1, 120.0) and approx(f_to, 100.0), "E047 timeout >2.0s clears stacks")
	CM.apply_mods("reset")
end

-- ============================================================================
-- 测试 16：K10 E048 弹匣容量 / 强制单发（chambered、保总弹量网络上限、add_single_rounds 特判）/ 换弹耗时 + 喷火冷表 + 命中补给防累乘
-- ============================================================================
do
	-- 构造额外武器：逐发装填 SG-8 惩罚者、一次性 MGX-42、掉地支援 MG-94、两把辅助重炮
	local sg2_cfg = {
		weapon_info = {
			power = 150, magazine_capacity = 6, magazines = 36, magazines_max = 72,
			reload_duration = 0.9, reload_duration_fast = 0.55,
			attributes = { semi_automatic = true, chambered = true, add_single_rounds = true, refillable = true },
		},
	}
	local mg02_cfg = {
		weapon_info = {
			power = 70, magazine_capacity = 300, magazines = 0, magazines_max = 0,
			reload_duration = 5.0, reload_duration_fast = 5.0,
			attributes = { fully_automatic = true },
		},
	}
	local mg01_cfg = {
		weapon_info = {
			power = 90, magazine_capacity = 150, magazines = 2, magazines_max = 4,
			reload_duration = 4.0, reload_duration_fast = 3.0,
			attributes = { fully_automatic = true, chambered = true },
		},
	}
	local rpg_cfg = {
		weapon_info = {
			power = 3000, magazine_capacity = 1, magazines = 0, magazines_max = 0,
			reload_duration = 5.0, reload_duration_fast = 5.0,
			move_speed_reload = 0, turn_speed_reload = 0,
			attributes = { semi_automatic = true, assisted_reload = true, explosive = true, self_reload_required_item = "equipment/wep_rpg_backpack_01" },
		},
	}
	local mls_cfg = {
		weapon_info = {
			power = 1, magazine_capacity = 4, magazines = 0, magazines_max = 0,
			reload_duration = 5.0, reload_duration_fast = 5.0,
			move_speed_reload = 0, turn_speed_reload = 0,
			attributes = { fully_automatic = true, semi_automatic = true, chambered = true, assisted_reload = true, self_reload_required_item = "equipment/wep_rpg_backpack_01" },
		},
	}
	-- 补给 chem_cfg 换弹时长用于测试喷火器换弹倍率与冷表 resync
	chem_cfg.weapon_info.reload_duration = 3.0
	chem_cfg.weapon_info.reload_duration_fast = 2.0
	lnch_cfg.weapon_info.reload_duration = 2.4
	lnch_cfg.weapon_info.reload_duration_fast = 1.8

	local u_sg2 = mk_unit("equipment/wep_shotgun_02", sg2_cfg, { equipment = true, firearm = true })
	local u_mg02 = mk_unit("equipment/wep_mg_02", mg02_cfg, { equipment = true, firearm = true })
	local u_mg01 = mk_unit("equipment/wep_mg_01", mg01_cfg, { equipment = true, firearm = true })
	local u_rpg = mk_unit("equipment/wep_rpg_01", rpg_cfg, { equipment = true, firearm = true })
	local u_mls = mk_unit("equipment/wep_missile_launcher_01", mls_cfg, { equipment = true, launcher = true })

	local function touch_k10()
		touch_all_weapons()
		LoadoutSettings.get_upgraded_settings(u_sg2, 0)
		LoadoutSettings.get_upgraded_settings(u_mg02, 0)
		LoadoutSettings.get_upgraded_settings(u_mg01, 0)
		LoadoutSettings.get_upgraded_settings(u_rpg, 0)
		LoadoutSettings.get_upgraded_settings(u_mls, 0)
	end

	-- 16.1 倍率模式 + 换弹耗时倍率
	CM.apply_mods("k10_mag_mode=mult;k10_mag_mult=2.0;k10_reload_mult=0.50")
	C.sync_weapon_layer()
	touch_k10()
	check(ar_cfg.weapon_info.magazine_capacity == 60, "E048 mult x2 AR mag 30->60")
	check(approx(ar_cfg.weapon_info.reload_duration, 1.25) and approx(ar_cfg.weapon_info.reload_duration_fast, 0.625), "E048 reload x0.5 scales both reload_duration and reload_duration_fast")
	check(lnch_cfg.weapon_info.magazine_capacity == 12 and approx(lnch_cfg.weapon_info.reload_duration, 1.2), "E048 scales launcher mag and reload")
	check(chem_cfg.weapon_info.magazine_capacity == 220 and approx(chem_cfg.weapon_info.reload_duration_fast, 1.0), "E048 scales flame mag and reload_duration_fast")
	check(mg02_cfg.weapon_info.magazine_capacity == 600 and approx(mg02_cfg.weapon_info.reload_duration, 5.0), "E048 scales MGX-42 mag in mult mode without touching reload")
	check(rpg_cfg.weapon_info.magazine_capacity == 1 and approx(rpg_cfg.weapon_info.reload_duration, 5.0), "E048 does NOT touch assisted RPG")
	check(mls_cfg.weapon_info.magazine_capacity == 4 and approx(mls_cfg.weapon_info.reload_duration, 5.0), "E048 does NOT touch assisted MLS")
	check(satchel_cfg.weapon_info.magazine_capacity == 1 and enemy_gun_cfg.weapon_info.magazine_capacity == 20, "E048 skips satchel and enemy gun")

	-- 16.2 喷火器冷表热同步测试（weapon_params.lua 修复验证）
	local fl_ctx = { state = { weapon_info = { magazine_capacity = 110, magazines_max = 6, reload_duration = 3.0 }, magazine_capacity = 110, rounds = 110, num_mags = 3, magazines_max = 6, reload_duration = 3.0 } }
	WP.hook_all()
	FlameweaponComponent:setup_master(u_chem, fl_ctx, { upgrade_value = 0 })
	WP.gen = WP.gen + 1
	FlameweaponComponent:update_masters({ [u_chem] = fl_ctx }, 0.016)
	check(fl_ctx.state.magazine_capacity == 220 and approx(fl_ctx.state.reload_duration, 1.5), "E048 FlameweaponComponent resync refreshes cold weapon_info & reload_duration")

	-- 16.3 强制单发模式（保总弹量开：常规枪 <=99，发射器/喷火/掉地机枪 <=15，add_single_rounds 不误乘）
	CM.apply_mods("k10_mag_mode=single;k10_single_keep_ammo_on=1;k10_reload_mult=1.0")
	C.sync_weapon_layer()
	touch_k10()
	check(ar_cfg.weapon_info.magazine_capacity == 1 and ar_cfg.weapon_info.attributes.chambered == false, "E048 single sets AR cap=1 and chambered=false")
	check(ar_cfg.weapon_info.magazines == 99 and ar_cfg.weapon_info.magazines_max == 99, "E048 single keep_ammo clamps AR mags 30*6=180 -> 99")
	check(sg2_cfg.weapon_info.magazine_capacity == 1 and sg2_cfg.weapon_info.attributes.chambered == false and sg2_cfg.weapon_info.magazines == 36 and sg2_cfg.weapon_info.magazines_max == 72, "E048 add_single_rounds SG-8 keeps single-round mags 36/72 without multiplying by cap=6")
	check(lnch_cfg.weapon_info.magazine_capacity == 1 and lnch_cfg.weapon_info.magazines == 15 and lnch_cfg.weapon_info.magazines_max == 15, "E048 single clamps launcher mags to uint4 limit 15")
	check(chem_cfg.weapon_info.magazine_capacity == 1 and chem_cfg.weapon_info.magazines == 15 and chem_cfg.weapon_info.magazines_max == 15, "E048 single clamps flame mags to uint4 limit 15")
	check(mg01_cfg.weapon_info.magazine_capacity == 1 and mg01_cfg.weapon_info.magazines == 15 and mg01_cfg.weapon_info.magazines_max == 15, "E048 single clamps pickup firearm MG-94 mags to weapon_pickup uint4 limit 15")
	check(mg02_cfg.weapon_info.magazine_capacity == 300, "E048 single skips disposable MGX-42")
	check(rpg_cfg.weapon_info.magazines == 0 and mls_cfg.weapon_info.magazine_capacity == 4, "E048 single skips assisted heavy weapons")

	-- 保总弹量关 -> 原备弹数不动
	CM.apply_mods("k10_mag_mode=single;k10_single_keep_ammo_on=0")
	C.sync_weapon_layer()
	touch_k10()
	check(ar_cfg.weapon_info.magazine_capacity == 1 and ar_cfg.weapon_info.magazines == 6 and ar_cfg.weapon_info.magazines_max == 12, "E048 single keep_ammo=0 preserves original mags 6/12")

	-- 16.4 命中补给开 + K10 弹匣 x2 -> 改 x3 -> 关掉，全程不累乘并精确放回原值
	CM.apply_mods("hit_ammo_on=1;hit_ammo_mode=kill_refill;hit_ammo_mag=0.5;k10_mag_mode=mult;k10_mag_mult=2.0")
	C.sync_weapon_layer()
	for _ = 1, 5 do LoadoutSettings.get_upgraded_settings(u_ar, 0) end
	check(ar_cfg.weapon_info.magazine_capacity == 30, "E048 x2 + hit_ammo x0.5 = 30*2*0.5 = 30")
	CM.apply_mods("hit_ammo_on=1;hit_ammo_mode=kill_refill;hit_ammo_mag=0.5;k10_mag_mode=mult;k10_mag_mult=3.0")
	C.sync_weapon_layer()
	for _ = 1, 5 do LoadoutSettings.get_upgraded_settings(u_ar, 0) end
	check(ar_cfg.weapon_info.magazine_capacity == 45, "E048 x3 + hit_ammo x0.5 = 30*3*0.5 = 45 without compounding")
	CM.apply_mods("reset")
	C.sync_weapon_layer()
	touch_k10()
	check(ar_cfg.weapon_info.magazine_capacity == 30 and ar_cfg.weapon_info.attributes.chambered == true and ar_cfg.weapon_info.magazines == 6 and approx(ar_cfg.weapon_info.reload_duration, 2.5), "E048 reset restores AR completely")

	-- ============================================================================
	-- 测试 17：K10 E049 重炮单人快装（with_pack / no_pack / 手上已有重炮热同步与关回清 reloadable）
	-- ============================================================================
	-- 17.1 with_pack：保留背包规则，改时长 + 移速 + 解锁 turn_speed_reload
	CM.apply_mods("k10_heavy_reload_mode=with_pack;k10_heavy_reload_dur=1.25;k10_heavy_reload_move=0.60")
	C.sync_weapon_layer()
	touch_k10()
	check(rpg_cfg.weapon_info.attributes.assisted_reload == true and rpg_cfg.weapon_info.magazines == 0 and rpg_cfg.weapon_info.magazines_max == 0, "E049 with_pack preserves RPG assisted_reload=true & mags=0")
	check(approx(rpg_cfg.weapon_info.reload_duration, 1.25) and approx(rpg_cfg.weapon_info.reload_duration_fast, 1.25) and approx(rpg_cfg.weapon_info.move_speed_reload, 0.60) and approx(rpg_cfg.weapon_info.turn_speed_reload, 1.0), "E049 with_pack sets RPG dur/fast/move/turn")
	check(mls_cfg.weapon_info.attributes.assisted_reload == true and approx(mls_cfg.weapon_info.reload_duration, 1.25) and approx(mls_cfg.weapon_info.turn_speed_reload, 1.0), "E049 with_pack sets MLS dur/turn")
	check(approx(ar_cfg.weapon_info.reload_duration, 2.5), "E049 does NOT affect normal AR")

	-- 17.2 no_pack：assisted_reload=false，双写 magazines & magazines_max，手上已有重炮热同步补弹，关回清 reloadable
	local rpg_ctx = { state = { weapon_info = rpg_cfg.weapon_info, magazine_capacity = 1, rounds = 0, magazines = 0, magazines_max = 0, num_mags = 0, assisted_reload = true, reloadable = false } }
	local mls_ctx = { state = { weapon_info = mls_cfg.weapon_info, magazine_capacity = 4, rounds = 0, magazines = 0, magazines_max = 0, num_mags = 0, assisted_reload = true, reloadable = false } }
	FirearmComponent:setup_master(u_rpg, rpg_ctx, { upgrade_value = 0 })
	LauncherComponent:setup_master(u_mls, mls_ctx, { upgrade_value = 0 })

	CM.apply_mods("k10_heavy_reload_mode=no_pack;k10_heavy_reload_dur=1.0;k10_heavy_reload_move=0.50;k10_heavy_reload_mags=6")
	C.sync_weapon_layer()
	touch_k10()
	check(rpg_cfg.weapon_info.attributes.assisted_reload == false and rpg_cfg.weapon_info.magazines == 6 and rpg_cfg.weapon_info.magazines_max == 6, "E049 no_pack sets RPG assisted=false & mags=6/6")
	check(mls_cfg.weapon_info.attributes.assisted_reload == false and mls_cfg.weapon_info.magazines == 6 and mls_cfg.weapon_info.magazines_max == 6, "E049 no_pack sets MLS assisted=false & mags=6/6")

	FirearmComponent:update_masters({ [u_rpg] = rpg_ctx }, 0.016)
	LauncherComponent:update_masters({ [u_mls] = mls_ctx }, 0.016)
	check(rpg_ctx.state.assisted_reload == false and rpg_ctx.state.num_mags == 6 and rpg_ctx.state.magazines_max == 6, "E049 no_pack resyncs held RPG assisted=false & grants 6 initial mags")
	check(mls_ctx.state.assisted_reload == false and mls_ctx.state.num_mags == 6 and mls_ctx.state.magazines_max == 6, "E049 no_pack resyncs held MLS assisted=false & grants 6 initial mags")

	-- 切回 vanilla -> 全部放回原值且 num_mags 归 0、reloadable 清 false
	mls_ctx.state.reloadable = true
	CM.apply_mods("reset")
	C.sync_weapon_layer()
	FirearmComponent:update_masters({ [u_rpg] = rpg_ctx }, 0.016)
	LauncherComponent:update_masters({ [u_mls] = mls_ctx }, 0.016)
	check(rpg_cfg.weapon_info.attributes.assisted_reload == true and rpg_cfg.weapon_info.magazines == 0 and rpg_cfg.weapon_info.magazines_max == 0 and approx(rpg_cfg.weapon_info.turn_speed_reload, 0), "E049 reset restores RPG config")
	check(mls_cfg.weapon_info.attributes.assisted_reload == true and mls_cfg.weapon_info.magazines == 0 and mls_cfg.weapon_info.magazines_max == 0, "E049 reset restores MLS config")
	check(rpg_ctx.state.assisted_reload == true and rpg_ctx.state.num_mags == 0, "E049 reset restores held RPG state")
	check(mls_ctx.state.assisted_reload == true and mls_ctx.state.num_mags == 0 and mls_ctx.state.reloadable == false, "E049 reset restores held MLS state & clears reloadable")
end

-- ============================================================================
-- 测试 18：K10 E051 打空换枪（边沿触发 / 仅主武器 / 激光过热 / 电弧与太刀兜底计数 / 1 秒防抖 / 与 218 防连换）
-- ============================================================================
do
	SIM_TIME = 900.0
	C.reset_ammo(false)
	CM.apply_mods("k10_empty_swap_on=1;k10_empty_swap_hits=5")
	p1_inv.primary_weapon = u_ar
	p1_inv.sidearm_weapon = u_plasma
	p1_inv.support_weapon = u_lnch
	p1_inv.current_weapon = u_ar
	p1_char_m.current_state = { name = "CharacterStateAim" }
	p1_char_m.is_seated = false

	local function count_set_weapon_cmds()
		local n = 0
		for _, c in ipairs(CMD_LOG) do
			if c.comp == "inventory" and c.cmd == "set_weapon" then n = n + 1 end
		end
		return n
	end

	-- 18.1 实弹主武器 rounds 1->0 触发换枪；停在 0 不重复；副武器打空不触发；战术换弹清 0 不触发
	CMD_LOG = {}
	local es_fa = { magazine_capacity = 30, rounds = 1, firing_auto = true, fire_timer = 0, round_delay = 0.1, is_reloading = false }
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 1, "E051 primary firearm 1->0 triggers set_weapon once")
	-- 停在 0 不再触发
	SIM_TIME = 902.0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 1, "E051 staying at 0 rounds does not re-trigger")
	-- 副武器打空不触发
	local es_side = { magazine_capacity = 10, rounds = 1, firing_auto = true, fire_timer = 0, is_reloading = false }
	FirearmComponent:update_masters({ [u_plasma] = { state = es_side } }, 0.016)
	check(count_set_weapon_cmds() == 1, "E051 sidearm emptying does NOT trigger primary swap")
	-- 战术换弹（is_reloading=true）不触发
	local es_rel = { magazine_capacity = 30, rounds = 1, firing_auto = true, fire_timer = 0, is_reloading = true }
	FirearmComponent:update_masters({ [u_ar] = { state = es_rel } }, 0.016)
	check(count_set_weapon_cmds() == 1, "E051 tactical reload (is_reloading=true) does NOT trigger swap")

	-- 18.2 1 秒防抖：0.4s 内再次打空被拦，1.1s 后恢复
	SIM_TIME = 905.0
	es_fa.rounds = 1
	es_fa.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 2, "E051 swaps at t=905.0")
	SIM_TIME = 905.4
	es_fa.rounds = 1
	es_fa.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 2, "E051 1s debounce blocks swap at t=905.4")
	SIM_TIME = 906.1
	es_fa.rounds = 1
	es_fa.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 3, "E051 allows swap after 1s debounce at t=906.1")

	-- 18.3 与 218 reload_surprise 同开：同次打空 1 秒内 CharacterStateReload.on_exit 屏蔽 218；超过 1 秒正常换弹允许 218 并刷防抖；打断换弹不刷防抖
	CM.apply_mods("k10_empty_swap_on=1;reload_surprise=1;k10_empty_swap_hits=5")
	RELOAD_SURPRISE_FIRES = 0
	p1_char_m.reload_surprise = true
	p1_char_m.current_weapon = u_ar
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = { is_reloading = false } }
	SIM_TIME = 906.5 -- 距 906.1 的 E051 换枪仅 0.4s
	CharacterStateReload.on_exit(p1, { state = p1_char_m })
	check(RELOAD_SURPRISE_FIRES == 0 and p1_char_m.reload_surprise == true, "E051+218 suppresses reload_surprise within 1s and restores cs.reload_surprise")

	SIM_TIME = 908.0 -- 超过 1 秒，正常非空仓换弹退出触发 218 并刷新防抖
	CharacterStateReload.on_exit(p1, { state = p1_char_m })
	check(RELOAD_SURPRISE_FIRES == 1, "E051+218 allows normal reload_surprise after 1s")
	SIM_TIME = 908.4 -- 218 刚换完 0.4s 内打空被防抖挡住不连换
	es_fa.rounds = 1
	es_fa.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 3, "E051 respects 1s cooldown after 218 reload_surprise")

	-- 打断换弹（is_reloading=true）不刷新防抖
	SIM_TIME = 910.0
	cur_state.entity_manager.component_name_to_contexts.firearm.master[u_ar] = { state = { is_reloading = true } }
	CharacterStateReload.on_exit(p1, { state = p1_char_m })
	SIM_TIME = 910.2
	es_fa.rounds = 1
	es_fa.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 4, "aborted reload exit does not falsely debounce E051")
	p1_char_m.reload_surprise = false

	-- 18.4 激光主武器 heat 跨 1 边沿 + 喷火主武器扣负边沿
	SIM_TIME = 912.0
	p1_inv.primary_weapon = u_beam
	local es_bm = { heat = 0.9, _sim_heat_add = 0.15, overheated = false }
	BeamweaponComponent:update_masters({ [u_beam] = { state = es_bm } }, 0.016)
	check(count_set_weapon_cmds() == 5, "E051 primary beam crossing heat>=1.0 triggers swap")
	-- 保持 heat=1.0 不再触发
	SIM_TIME = 914.0
	es_bm._sim_heat_add = 0
	BeamweaponComponent:update_masters({ [u_beam] = { state = es_bm } }, 0.016)
	check(count_set_weapon_cmds() == 5, "E051 primary beam staying at heat=1.0 does not re-trigger")

	SIM_TIME = 916.0
	p1_inv.primary_weapon = u_chem
	local es_fl = { rounds = 0.1, _sim_drain = 0.2, is_reloading = false }
	FlameweaponComponent:update_masters({ [u_chem] = { state = es_fl } }, 0.016)
	check(count_set_weapon_cmds() == 6, "E051 primary flame dropping to negative rounds triggers swap")

	-- 18.5 电弧与太刀主武器按兜底攻击次数（5 次）触发；实弹枪刺刀挥砍不计数
	SIM_TIME = 918.0
	p1_inv.primary_weapon = u_arc
	local es_arc = { was_charging = true, charging = false, heat = 0.8, heat_dissipation_per_second = 0.1, min_heat_to_fire = 0.2 }
	for _ = 1, 4 do
		es_arc.heat = 0.8
		ArcweaponComponent:update_masters({ [u_arc] = { state = es_arc } }, 0.016)
	end
	check(count_set_weapon_cmds() == 6, "E051 arc 4 shots < 5 does not swap yet")
	es_arc.heat = 0.8
	ArcweaponComponent:update_masters({ [u_arc] = { state = es_arc } }, 0.016)
	check(count_set_weapon_cmds() == 7, "E051 arc 5th shot triggers fallback swap")

	SIM_TIME = 920.0
	local u_saber = mk_unit("equipment/wep_saber_01", { weapon_info = { magazine_capacity = 12, magazines = 0, magazines_max = 0 } }, { equipment = true, meleeweapon = true, melee = true })
	u_saber._states.equipment = { wielder = p1 }
	-- 实弹步枪挥刺刀不计数
	p1_inv.primary_weapon = u_ar
	for _ = 1, 6 do
		MeleeComponent:command_master(u_ar, { state = {} }, "melee", nil)
	end
	check(count_set_weapon_cmds() == 7, "E051 rifle bayonet melee does NOT count for saber fallback")
	-- 太刀主武器挥 5 下触发换枪
	p1_inv.primary_weapon = u_saber
	for _ = 1, 4 do
		MeleeComponent:command_master(u_saber, { state = {} }, "melee", nil)
	end
	check(count_set_weapon_cmds() == 7, "E051 saber 4 swings < 5 does not swap yet")
	MeleeComponent:command_master(u_saber, { state = {} }, "melee", nil)
	check(count_set_weapon_cmds() == 8, "E051 saber 5th swing triggers fallback swap")

	-- ============================================================================
	-- 测试 19：K09 / K10 play_blocked 自动停放回 + reset_session 全清
	-- ============================================================================
	SIM_TIME = 930.0
	p1_inv.primary_weapon = u_ar
	p1_inv.current_weapon = u_ar
	CM.apply_mods("k09_streak_on=1;k09_near_mult=2.5;k09_focus_on=1;k10_mag_mode=single;k10_heavy_reload_mode=no_pack;k10_empty_swap_on=1")
	B.tick(0.55)
	touch_all_weapons()
	check(ar_cfg.weapon_info.magazine_capacity == 1, "K10 active before play_blocked")

	PLAY_BLOCKED = true
	B.tick(0.55)
	check(ar_cfg.weapon_info.magazine_capacity == 30 and ar_cfg.weapon_info.attributes.chambered == true, "play_blocked restores K10 AR magazine_capacity & chambered")
	enemy1.x, enemy1.y = 3, 0
	local d_blk = HealthComponent:command_master(enemy1, { state = enemy_health_m }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = u_ar })
	check(approx(d_blk, 100.0), "play_blocked disables K09 distance & focus damage multipliers")
	es_fa.rounds = 1
	es_fa.fire_timer = 0
	FirearmComponent:update_masters({ [u_ar] = { state = es_fa } }, 0.016)
	check(count_set_weapon_cmds() == 8, "play_blocked disables K10 empty_swap")
	PLAY_BLOCKED = false

	-- reset_session 清空所有 K09/K10 缓存
	C._k09_streak[p1] = { count = 3 }
	C._k09_focus[p1] = { target = enemy1, stacks = 2 }
	C._k10_last_swap_at[p1] = SIM_TIME
	C._k10_swap_hits[u_arc] = { count = 3 }
	B.reset_session(true)
	check(next(C._k09_streak) == nil and next(C._k09_focus) == nil and next(C._k09_first_win) == nil and next(C._k09_arc_overload) == nil, "reset_session clears all K09 caches")
	check(next(C._k10_last_swap_at) == nil and next(C._k10_empty_swap_at) == nil and next(C._k10_swap_hits) == nil, "reset_session clears all K10 caches")
	CM.apply_mods("reset")
	C.sync_weapon_layer()
end

-- ============================================================================
-- 测试 20：K11 E052 手雷携带上限（与 better_gear.lua 协同 + 1~12 档位 + HUD + 关掉放回）
-- ============================================================================
do
	SIM_TIME = 950.0
	local BG_ACTIVE = false
	BetterLoadout = {
		is_active_game = function() return BG_ACTIVE end,
	}
	-- 构造带真实局部上值 var_0_0 = 2 的 InventoryComponent（模拟原版 inventory_component.lua:5,424,512-548,834,1054,1175）
	local SIM_GREN_CAP = 2
	local SPAWNED_GRENS = {}
	InventoryComponent = {
		set_protected = function(self, st, k, v)
			st[k] = v
		end,
		has_full_ammo = function(inv_state)
			if inv_state.num_grenades ~= SIM_GREN_CAP then
				return false
			end
			return true
		end,
		set_loadout = function(self, unit, ctx)
			self:set_protected(ctx.state, "num_grenades", SIM_GREN_CAP)
			return "ok_loadout"
		end,
		ammo_pickup = function(self, unit, ctx)
			self:set_protected(ctx.state, "num_grenades", SIM_GREN_CAP)
			return "ok_pickup"
		end,
		command_master = function(self, unit, ctx, cmd, arg)
			local st = ctx.state
			if cmd == "prepare_throw" then
				if (st.num_grenades or 0) > 0 or arg then
					local path = arg or st.grenade_unit_path
					SPAWNED_GRENS[#SPAWNED_GRENS + 1] = { u = unit, path = path, is_c4 = (arg ~= nil) }
					if not arg then
						st.num_grenades = (st.num_grenades or 0) - 1
					end
					if st._throw_err then error("boom_prepare_throw") end
					return path
				end
			elseif cmd == "set_grenades" then
				local v = (arg > SIM_GREN_CAP) and SIM_GREN_CAP or arg
				self:set_protected(st, "num_grenades", v)
			end
		end,
	}
	local function read_inv_upv()
		return SIM_GREN_CAP
	end

	-- 加载真实 better_gear.lua，并确保 InventoryComponent 挂钩都装上
	local old_wm_upd = WorldManager and WorldManager.update or nil
	WorldManager = WorldManager or { update = function() end }
	dofile("mod/src/better_gear.lua")
	check(type(BetterGear) == "table" and type(BetterGear.sync_grenade_cap) == "function", "better_gear.lua exports BetterGear.sync_grenade_cap")

	local function step_all(dt)
		WorldManager:update(dt or 0.016)
		B.tick(dt or 0.016)
	end

	local function get_k11_hud_lines()
		local p = B._hud_providers["k11_grenade_cap"]
		if not p or type(p.fn) ~= "function" then return nil end
		return p.fn(cur_state, SIM_TIME)
	end

	-- 20.1 默认 K11=2 + BetterGear 关 -> 上限 2，无 HUD
	CM.apply_mods("reset")
	BG_ACTIVE = false
	step_all(0.05)
	check(read_inv_upv() == 2 and _G._hb_grenade_cap == 2, "E052 default + BG off => upvalue=2")
	local st_g = { num_grenades = 0, grenade_unit_path = "equipment/equipment_grenade_01" }
	InventoryComponent:set_loadout(p1, { state = st_g })
	check(st_g.num_grenades == 2 and InventoryComponent.has_full_ammo(st_g) == true, "E052 default set_loadout=2 & has_full_ammo=true")
	check(get_k11_hud_lines() == nil, "E052 default cap=2 shows no extra HUD")

	-- 20.2 默认 K11=2 + BetterGear 开 -> 上限 3（沿用更好的战略配备），无 K11 HUD
	BG_ACTIVE = true
	step_all(0.05)
	check(read_inv_upv() == 3 and _G._hb_grenade_cap == 3, "E052 default + BG on => upvalue=3")
	InventoryComponent:set_loadout(p1, { state = st_g })
	check(st_g.num_grenades == 3 and InventoryComponent.has_full_ammo(st_g) == true, "E052 default + BG on set_loadout=3")
	st_g.num_grenades = 2
	check(InventoryComponent.has_full_ammo(st_g) == false, "E052 BG on: 2 < 3 not full ammo")
	InventoryComponent:ammo_pickup(p1, { state = st_g })
	check(st_g.num_grenades == 3, "E052 BG on: ammo_pickup refills to 3")
	check(get_k11_hud_lines() == nil, "E052 K11=2 with BG on still hides K11 HUD")

	-- 20.3 K11=6 + BetterGear 开 -> K11 覆盖为 6，不被 better_gear 盖回 3
	CM.apply_mods("k11_grenade_cap=6")
	step_all(0.05)
	check(read_inv_upv() == 6 and _G._hb_grenade_cap == 6, "E052 K11=6 + BG on => upvalue=6")
	InventoryComponent:set_loadout(p1, { state = st_g })
	check(st_g.num_grenades == 6, "E052 K11=6 + BG on set_loadout=6 (not overwritten to 3)")
	st_g.num_grenades = 3
	check(InventoryComponent.has_full_ammo(st_g) == false, "E052 K11=6: 3 < 6 not full ammo")
	InventoryComponent:ammo_pickup(p1, { state = st_g })
	check(st_g.num_grenades == 6 and InventoryComponent.has_full_ammo(st_g) == true, "E052 K11=6: ammo_pickup refills to 6")
	p1_inv.num_grenades = 6
	p2_inv.num_grenades = 4
	local hud6 = get_k11_hud_lines()
	check(type(hud6) == "table" and #hud6 == 2 and hud6[1][1] == "手雷 x6" and hud6[2][1] == "手雷 x4", "E052 K11=6 shows HUD '手雷 x6' / '手雷 x4' for local players")

	-- 20.4 K11=6 + BetterGear 关 -> 仍保持 6（better_gear restore 不把 K11 盖回 2）
	BG_ACTIVE = false
	step_all(0.05)
	check(read_inv_upv() == 6 and _G._hb_grenade_cap == 6, "E052 K11=6 survives BG turning off")
	InventoryComponent:set_loadout(p1, { state = st_g })
	check(st_g.num_grenades == 6, "E052 K11=6 + BG off set_loadout=6")

	-- 20.5 K11=1 + BetterGear 开 -> 规则：K11≠2 优先 K11=1（哪怕比 BG 的 3 小）
	BG_ACTIVE = true
	CM.apply_mods("k11_grenade_cap=1")
	step_all(0.05)
	check(read_inv_upv() == 1 and _G._hb_grenade_cap == 1, "E052 K11=1 + BG on => upvalue=1")
	InventoryComponent:set_loadout(p1, { state = st_g })
	check(st_g.num_grenades == 1 and InventoryComponent.has_full_ammo(st_g) == true, "E052 K11=1 + BG on set_loadout=1 & full_ammo=true")
	p1_inv.num_grenades = 1
	p2_inv.num_grenades = 1
	local hud1 = get_k11_hud_lines()
	check(type(hud1) == "table" and #hud1 == 2 and hud1[1][1] == "手雷 x1", "E052 K11=1 shows HUD '手雷 x1'")

	-- 20.6 K11=20 越界钳到 12（防 uint4=15 溢出）
	CM.apply_mods("k11_grenade_cap=20")
	step_all(0.05)
	check(read_inv_upv() == 12 and _G._hb_grenade_cap == 12, "E052 K11=20 clamped to 12 (<= uint4 15)")
	InventoryComponent:ammo_pickup(p1, { state = st_g })
	check(st_g.num_grenades == 12, "E052 K11=12 ammo_pickup refills to 12")

	-- 20.7 play_blocked -> K11 自动停回 BetterGear(3) 或 原版(2)，并下发 set_grenades 钳回超额手雷
	p1_inv.num_grenades = 12
	CMD_LOG = {}
	PLAY_BLOCKED = true
	step_all(0.05)
	check(read_inv_upv() == 3 and get_k11_hud_lines() == nil, "E052 play_blocked with BG on restores cap=3 & hides HUD")
	local saw_clamp3 = false
	for i = 1, #CMD_LOG do
		if CMD_LOG[i].u == p1 and CMD_LOG[i].comp == "inventory" and CMD_LOG[i].cmd == "set_grenades" and CMD_LOG[i].arg == 3 then
			saw_clamp3 = true
		end
	end
	check(saw_clamp3, "E052 lowering cap queues set_grenades clamp for local avatar")
	BG_ACTIVE = false
	step_all(0.05)
	check(read_inv_upv() == 2, "E052 play_blocked + BG off restores cap=2")
	PLAY_BLOCKED = false

	-- 20.8 关掉 K11 放回原版 2
	CM.apply_mods("reset")
	p1_inv.num_grenades = 2
	step_all(0.05)
	check(read_inv_upv() == 2 and _G._hb_grenade_cap == 2, "E052 reset restores upvalue=2")

	-- ============================================================================
	-- 测试 21：K11 E053 手雷引信（碰地即爆冲击雷 + 盲盒随机引信 + 严守 4 手雷白名单）
	-- ============================================================================
	SIM_TIME = 970.0
	local function mk_gren_cfg(power, rad, hse, on_exp)
		return {
			explosive_info = {
				time_until_unit_invisible = 0.35,
				blast_radius = rad,
				time_until_unit_removed = 2.5,
				time_until_explosion = 1.9,
				blast_power = power,
				force = 200,
				center_radius = rad * 0.5,
				center_power = power,
				hit_status_effects = hse,
				on_explode_unit_path = on_exp,
			},
			throwable_info = { throw_distance_min = 2, actor_name = "g_grenade", throw_distance_max = 9, rotation_type = "random" },
		}
	end
	local g_frag_cfg = mk_gren_cfg(600, 3.5, nil, nil)
	g_frag_cfg.explosive_info.blast_power = 250
	local g_inc_cfg = mk_gren_cfg(64, 5.0, { "heavy_burn" }, "gameobjects/gameobject_napalm_area")
	local g_stun_cfg = mk_gren_cfg(0, 6.0, { "flashbang_stun", "flashbang_slow" }, nil)
	local g_smoke_cfg = mk_gren_cfg(0, 5.0, nil, "gameobjects/gameobject_smoke_area")
	local c4_unit_cfg = {
		explosive_info = { blast_radius = 4, time_until_unit_removed = 2.5, time_until_explosion = 0, blast_power = 400, center_radius = 2, center_power = 2400 },
		throwable_info = { actor_name = "g_satchel", throw_distance_min = 1, throw_distance_max = 5 },
	}
	local enemy_gren_cfg = {
		explosive_info = { blast_radius = 3.5, time_until_unit_removed = 2.5, time_until_explosion = 2.1, blast_power = 200, center_radius = 1.5, center_power = 400 },
		throwable_info = { actor_name = "g_grenade", throw_distance_min = 2, throw_distance_max = 9 },
	}
	SETTINGS_BY_PATH["equipment/equipment_grenade_01"] = g_frag_cfg
	SETTINGS_BY_PATH["equipment/equipment_grenade_incendiary"] = g_inc_cfg
	SETTINGS_BY_PATH["equipment/equipment_grenade_stun"] = g_stun_cfg
	SETTINGS_BY_PATH["equipment/equipment_grenade_smoke"] = g_smoke_cfg
	SETTINGS_BY_PATH["equipment/equipment_satchelcharge_01"] = c4_unit_cfg
	SETTINGS_BY_PATH["characters/cyborg_soldier/cyborg_soldier_grenade"] = enemy_gren_cfg
	WP._rev_built = false -- 强制 weapon_params 重新映射新注册的 4 种手雷表

	local u_g_frag = mk_unit("equipment/equipment_grenade_01", g_frag_cfg, { explosive = true, throwable = true })
	local u_g_inc = mk_unit("equipment/equipment_grenade_incendiary", g_inc_cfg, { explosive = true, throwable = true })
	local u_g_stun = mk_unit("equipment/equipment_grenade_stun", g_stun_cfg, { explosive = true, throwable = true })
	local u_g_smoke = mk_unit("equipment/equipment_grenade_smoke", g_smoke_cfg, { explosive = true, throwable = true })
	local u_c4_bomb = mk_unit("equipment/equipment_satchelcharge_01", c4_unit_cfg, { explosive = true, throwable = true })
	local u_enemy_gren = mk_unit("characters/cyborg_soldier/cyborg_soldier_grenade", enemy_gren_cfg, { explosive = true, throwable = true })

	local function touch_k11_tables()
		LoadoutSettings.get_upgraded_settings(u_g_frag, 0)
		LoadoutSettings.get_upgraded_settings(u_g_inc, 0)
		LoadoutSettings.get_upgraded_settings(u_g_stun, 0)
		LoadoutSettings.get_upgraded_settings(u_g_smoke, 0)
		LoadoutSettings.get_upgraded_settings(u_c4_bomb, 0)
		LoadoutSettings.get_upgraded_settings(u_proj, 0)
		LoadoutSettings.get_upgraded_settings(u_enemy_gren, 0)
	end

	-- 构造模拟 ExplosiveComponent（逐行复刻原版 lua__components__explosive_component.lua:12-174）
	local SLAVE_BOOMS = {}
	ExplosiveComponent = {
		setup_master = function(self, u, ctx, arg)
			local ei = LoadoutSettings.get_upgraded_settings(u, arg and arg.upgrade_value).explosive_info
			local st = ctx.state
			st.explosive_info = ei
			st.has_exploded = false
			st.detonation_timer = ei.time_until_explosion
			st.removal_timer = 0
			st.armed = false
			st.has_collided = false
			if ei.sweep_info then
				st.sweep_timer = ei.sweep_info.start_delay or ei.sweep_info.interval
			end
			if arg then st.owner_unit = arg.owner_unit end
		end,
		setup_slave = function(self, u, ctx, arg)
			local ei = LoadoutSettings.get_upgraded_settings(u, arg and arg.upgrade_value).explosive_info
			local st = ctx.state
			st.explosive_info = ei
			st.was_armed = false
			st.armed = false
			st.has_exploded = false
			st.has_collided = false
			st.vfx_timer = ei.time_until_explosion
		end,
		command_master = function(self, u, ctx, cmd, arg)
			local st = ctx.state
			if cmd == "arm" then
				st.armed = true
			elseif cmd == "on_collided" then
				if st.armed then st.has_collided = true end
			end
		end,
		update_masters = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				local ei = st.explosive_info
				if st.armed then
					st.dirty = true
					if not st.has_exploded then
						if st.detonation_timer then
							st.detonation_timer = st.detonation_timer - dt
						end
						if (ei.explode_on_impact or ei.sweep_info) and st.has_collided
							or (st.detonation_timer and st.detonation_timer < 0) then
							st.has_exploded = true
						end
						if ei.sweep_info then
							st.sweep_timer = st.sweep_timer - dt -- 若未补初值此处会抛 nil 运算错
						end
					end
				end
			end
		end,
		update_slaves = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				local ei = st.explosive_info
				if st.armed and not st.has_exploded then
					if st.vfx_timer then
						st.vfx_timer = st.vfx_timer - dt
					end
					if (ei.explode_on_impact or ei.sweep_info) and st.has_collided
						or (st.vfx_timer and st.vfx_timer < 0) then
						SLAVE_BOOMS[#SLAVE_BOOMS + 1] = { u = u, t = SIM_TIME }
						st.has_exploded = true
					end
				end
			end
		end,
	}
	step_all(0.05) -- 晚到补装 ExplosiveComponent 挂钩

	-- 21.1 碰地即爆冲击雷：只改 4 种玩家手雷，不碰 C4 / 发射器榴弹 / 敌雷
	CM.apply_mods("k11_fuse_mode=impact")
	C.sync_weapon_layer()
	touch_k11_tables()
	check(g_frag_cfg.explosive_info.explode_on_impact == true and type(g_frag_cfg.explosive_info.sweep_info) == "table", "E053 impact sets explode_on_impact & sweep_info on frag grenade")
	check(g_inc_cfg.explosive_info.explode_on_impact == true and type(g_inc_cfg.explosive_info.sweep_info) == "table", "E053 impact sets explode_on_impact & sweep_info on incendiary grenade")
	check(g_stun_cfg.explosive_info.explode_on_impact == true and type(g_stun_cfg.explosive_info.sweep_info) == "table", "E053 impact sets explode_on_impact & sweep_info on stun grenade")
	check(g_smoke_cfg.explosive_info.explode_on_impact == true and type(g_smoke_cfg.explosive_info.sweep_info) == "table", "E053 impact sets explode_on_impact & sweep_info on smoke grenade")
	check(c4_unit_cfg.explosive_info.explode_on_impact == nil and c4_unit_cfg.explosive_info.sweep_info == nil, "E053 impact does NOT touch C4 satchel")
	check(proj_cfg.explosive_info.sweep_info == nil, "E053 impact does NOT add sweep_info to launcher impact grenade")
	check(enemy_gren_cfg.explosive_info.explode_on_impact == nil and enemy_gren_cfg.explosive_info.sweep_info == nil, "E053 impact does NOT touch enemy grenade")

	-- 热切进 impact 时已捏在手里的手雷 sweep_timer==nil 不会崩
	local hot_ctx = { state = { explosive_info = g_frag_cfg.explosive_info, armed = true, has_exploded = false, has_collided = false, detonation_timer = 1.9, sweep_timer = nil }, settings = g_frag_cfg }
	local ok_hot = pcall(ExplosiveComponent.update_masters, ExplosiveComponent, { [u_g_frag] = hot_ctx }, 0.016)
	check(ok_hot and type(hot_ctx.state.sweep_timer) == "number", "E053 impact hot-toggle initializes missing sweep_timer safely")

	-- 21.2 盲盒随机引信：主端随机倒数 + 拦弹跳 on_collided + 到点 has_collided=true 同步全端从端起爆
	CM.apply_mods("k11_fuse_mode=random;k11_fuse_min=0.4;k11_fuse_max=5.0")
	C.sync_weapon_layer()
	touch_k11_tables()
	check(g_frag_cfg.explosive_info.explode_on_impact == true and g_frag_cfg.explosive_info.time_until_explosion == 999 and g_frag_cfg.explosive_info.sweep_info == nil, "E053 random sets explode_on_impact=true & time_until_explosion=999 & no sweep_info")
	check(c4_unit_cfg.explosive_info.time_until_explosion == 0 and enemy_gren_cfg.explosive_info.time_until_explosion == 2.1, "E053 random does NOT touch C4 or enemy grenade")

	C._wep_rand_override = function() return 0.5 end -- 0.4 + 0.5*(5.0-0.4) = 2.7s
	local rm_ctx = { state = {}, settings = g_frag_cfg }
	local rs_ctx = { state = {}, settings = g_frag_cfg }
	ExplosiveComponent:setup_master(u_g_frag, rm_ctx, { owner_unit = p1 })
	ExplosiveComponent:setup_slave(u_g_frag, rs_ctx, { owner_unit = p1 })
	check(approx(rm_ctx.state.detonation_timer, 2.7), "E053 random master rolls detonation_timer in [0.4,5.0] (got " .. tostring(rm_ctx.state.detonation_timer) .. ")")
	check(rs_ctx.state.vfx_timer == 999, "E053 random slave delays vfx_timer=999")
	rm_ctx.state.armed = true
	rs_ctx.state.armed = true
	-- 弹跳触发 on_collided 必须被拦截，不会提前爆
	ExplosiveComponent:command_master(u_g_frag, rm_ctx, "on_collided")
	check(rm_ctx.state.has_collided == false, "E053 random blocks bounce on_collided")
	-- 经过 2.0s（超过原版 1.9s，但 < 2.7s）：主从均不提前爆
	SLAVE_BOOMS = {}
	ExplosiveComponent:update_masters({ [u_g_frag] = rm_ctx }, 2.0)
	rs_ctx.state.has_collided = rm_ctx.state.has_collided
	ExplosiveComponent:update_slaves({ [u_g_frag] = rs_ctx }, 2.0)
	check(rm_ctx.state.has_exploded == false and rs_ctx.state.has_exploded == false and #SLAVE_BOOMS == 0, "E053 random does NOT explode early at 2.0s (> vanilla 1.9s)")
	-- 再过 0.8s（总 2.8s > 2.7s）：主端置 has_collided=true 并爆炸，同步给从端同帧爆炸
	ExplosiveComponent:update_masters({ [u_g_frag] = rm_ctx }, 0.8)
	check(rm_ctx.state.has_collided == true and rm_ctx.state.dirty == true and rm_ctx.state.has_exploded == true, "E053 random sets has_collided=true on expiry & explodes master")
	rs_ctx.state.has_collided = rm_ctx.state.has_collided
	ExplosiveComponent:update_slaves({ [u_g_frag] = rs_ctx }, 0.8)
	check(rs_ctx.state.has_exploded == true and #SLAVE_BOOMS == 1, "E053 random syncs slave explosion via has_collided")

	-- 热关回 vanilla 时在途从端 vfx_timer=999 不会卡死
	local rs_mid = { state = {}, settings = g_frag_cfg }
	ExplosiveComponent:setup_slave(u_g_frag, rs_mid, { owner_unit = p1 })
	rs_mid.state.armed = true
	CM.apply_mods("k11_fuse_mode=vanilla")
	C.sync_weapon_layer()
	check(g_frag_cfg.explosive_info.explode_on_impact == nil and g_frag_cfg.explosive_info.sweep_info == nil and approx(g_frag_cfg.explosive_info.time_until_explosion, 1.9), "E053 vanilla restores all grenade explosive_info fields")
	ExplosiveComponent:update_slaves({ [u_g_frag] = rs_mid }, 0.1)
	check(rs_mid.state.vfx_timer < 2.0, "E053 turning off random mid-flight clamps in-flight slave vfx_timer safely")
	C._wep_rand_override = nil

	-- ============================================================================
	-- 测试 22：K11 E054 随机元素手雷池（全关不换 / 单开必出 / 全开覆盖 / 不碰 C4 / 抛错还原）
	-- ============================================================================
	SIM_TIME = 980.0
	local inv_st = { num_grenades = 20, grenade_unit_path = "equipment/equipment_grenade_01" }
	local inv_ctx = { state = inv_st }

	-- 22.1 开关关 -> 原路径
	SPAWNED_GRENS = {}
	CM.apply_mods("reset")
	InventoryComponent:command_master(p1, inv_ctx, "prepare_throw", nil)
	check(#SPAWNED_GRENS == 1 and SPAWNED_GRENS[1].path == "equipment/equipment_grenade_01" and inv_st.num_grenades == 19, "E054 off keeps original grenade path & decrements num_grenades")

	-- 22.2 开关开但 4 项池全关 -> 不替换
	SPAWNED_GRENS = {}
	CM.apply_mods("k11_rand_elem_on=1;k11_pool_frag_on=0;k11_pool_incendiary_on=0;k11_pool_stun_on=0;k11_pool_smoke_on=0")
	InventoryComponent:command_master(p1, inv_ctx, "prepare_throw", nil)
	check(#SPAWNED_GRENS == 1 and SPAWNED_GRENS[1].path == "equipment/equipment_grenade_01" and inv_st.num_grenades == 18, "E054 all pool flags off does NOT replace grenade")

	-- 22.3 只开眩晕雷 -> 连续 5 次必出眩晕雷，且玩家原 grenade_unit_path 还原不污染
	SPAWNED_GRENS = {}
	CM.apply_mods("k11_rand_elem_on=1;k11_pool_frag_on=0;k11_pool_incendiary_on=0;k11_pool_stun_on=1;k11_pool_smoke_on=0")
	for _ = 1, 5 do
		InventoryComponent:command_master(p1, inv_ctx, "prepare_throw", nil)
	end
	local all_stun = (#SPAWNED_GRENS == 5)
	for i = 1, #SPAWNED_GRENS do
		if SPAWNED_GRENS[i].path ~= "equipment/equipment_grenade_stun" or SPAWNED_GRENS[i].is_c4 then
			all_stun = false
		end
	end
	check(all_stun and inv_st.grenade_unit_path == "equipment/equipment_grenade_01" and inv_st.num_grenades == 13, "E054 single-enabled pool always picks stun, decrements ammo & restores grenade_unit_path")

	-- 22.4 四项全开 -> 覆盖全部 4 种元素雷
	SPAWNED_GRENS = {}
	CM.apply_mods("k11_rand_elem_on=1;k11_pool_frag_on=1;k11_pool_incendiary_on=1;k11_pool_stun_on=1;k11_pool_smoke_on=1")
	local seq_r = { 0.05, 0.30, 0.60, 0.90 }
	local seq_i = 0
	C._wep_rand_override = function()
		seq_i = seq_i + 1
		return seq_r[seq_i] or 0.0
	end
	for _ = 1, 4 do
		InventoryComponent:command_master(p1, inv_ctx, "prepare_throw", nil)
	end
	C._wep_rand_override = nil
	check(#SPAWNED_GRENS == 4
		and SPAWNED_GRENS[1].path == "equipment/equipment_grenade_01"
		and SPAWNED_GRENS[2].path == "equipment/equipment_grenade_incendiary"
		and SPAWNED_GRENS[3].path == "equipment/equipment_grenade_stun"
		and SPAWNED_GRENS[4].path == "equipment/equipment_grenade_smoke",
		"E054 full pool draws all 4 grenade types")

	-- 22.5 C4 (arg ~= nil) 绝不替换；远端玩家 p2 不替换；orig_cm 抛错仍还原 grenade_unit_path
	SPAWNED_GRENS = {}
	local n_before_c4 = inv_st.num_grenades
	InventoryComponent:command_master(p1, inv_ctx, "prepare_throw", "equipment/equipment_satchelcharge_01")
	check(#SPAWNED_GRENS == 1 and SPAWNED_GRENS[1].path == "equipment/equipment_satchelcharge_01" and SPAWNED_GRENS[1].is_c4 and inv_st.num_grenades == n_before_c4, "E054 never replaces C4 satchel throw")

	SPAWNED_GRENS = {}
	local p3_inv_ctx = { state = { num_grenades = 2, grenade_unit_path = "equipment/equipment_grenade_01" } }
	InventoryComponent:command_master(p3_remote, p3_inv_ctx, "prepare_throw", nil)
	check(#SPAWNED_GRENS == 1 and SPAWNED_GRENS[1].path == "equipment/equipment_grenade_01", "E054 does not modify non-local player p3_remote")

	inv_st._throw_err = true
	C._wep_rand_override = function() return 0.90 end
	local ok_throw_err = pcall(InventoryComponent.command_master, InventoryComponent, p1, inv_ctx, "prepare_throw", nil)
	inv_st._throw_err = nil
	C._wep_rand_override = nil
	check(not ok_throw_err and inv_st.grenade_unit_path == "equipment/equipment_grenade_01", "E054 restores grenade_unit_path even if orig_cm throws")

	-- ============================================================================
	-- 测试 23：K11 E055 子母分裂手雷（次数=N / 360°/N 2.5m / 威力与半径 / 仅主端 / 不递归 / N=5 帧预算重试 / 清理）
	-- ============================================================================
	SIM_TIME = 1000.0
	local CL_BOOMS = {}
	cur_state.explosion_manager = {
		do_explosion = function(self, ign, pos_box, info, atk, own)
			CL_BOOMS[#CL_BOOMS + 1] = {
				ign = ign,
				x = pos_box.x,
				y = pos_box.y,
				z = pos_box.z,
				center_power = info.center_power,
				blast_radius = info.blast_radius,
				hit_status_effects = info.hit_status_effects,
				t = SIM_TIME,
			}
		end,
	}
	CM.apply_mods("k11_cluster_on=1;k11_cluster_count=3;k11_cluster_delay=0.8;k11_cluster_power=0.55")
	C.sync_weapon_layer()
	touch_k11_tables()

	-- 23.1 玩家主端破片雷在 (10, 20) 爆炸 -> 延迟 0.8s 后在 2.5m 圆周均匀炸 3 次，不递归
	u_g_frag.x, u_g_frag.y = 10, 20
	C._wep_rand_override = function() return 0.0 end -- base_ang = 0
	local cl_m = { state = {}, settings = g_frag_cfg }
	ExplosiveComponent:setup_master(u_g_frag, cl_m, { owner_unit = p1 })
	cl_m.state.armed = true
	cl_m.state.detonation_timer = 0.01
	ExplosiveComponent:update_masters({ [u_g_frag] = cl_m }, 0.05)
	C._wep_rand_override = nil
	check(cl_m.state.has_exploded == true and #C._k11_cluster_queue == 3, "E055 master frag explosion enqueues 3 sub-blasts")
	check(#CL_BOOMS == 0, "E055 sub-blasts do not fire before delay")

	-- 0.5s < 0.8s 尚未到期
	SIM_TIME = 1000.5
	CM.frame_explosions = 0
	B.tick(0.05)
	check(#CL_BOOMS == 0, "E055 0.5s < 0.8s still 0 sub-blasts")

	-- 逐步推进到 1001.0s：3 颗全部起爆
	for step = 1, 10 do
		SIM_TIME = 1000.5 + step * 0.05
		CM.frame_explosions = 0
		B.tick(0.05)
	end
	check(#CL_BOOMS == 3, "E055 fires exactly N=3 sub-blasts (got " .. tostring(#CL_BOOMS) .. ")")
	local geom_ok = (#CL_BOOMS == 3)
	for i = 1, #CL_BOOMS do
		local b = CL_BOOMS[i]
		local d = math.sqrt((b.x - 10) ^ 2 + (b.y - 20) ^ 2)
		if not approx(d, 2.5, 0.05) or b.center_power ~= 330 or not approx(b.blast_radius, 2.52, 0.05) then
			geom_ok = false
		end
	end
	-- 检查第 1、2 颗夹角为 120°（距离 = 2 * 2.5 * sin(60°) ≈ 4.33）
	local d12 = (#CL_BOOMS >= 2) and math.sqrt((CL_BOOMS[1].x - CL_BOOMS[2].x) ^ 2 + (CL_BOOMS[1].y - CL_BOOMS[2].y) ^ 2) or 0
	check(geom_ok and approx(d12, 2 * 2.5 * math.sin(math.pi / 3), 0.05), "E055 sub-blasts placed evenly 360/N at r=2.5m with scaled power=330 & radius=2.52")

	-- 再推进 5 秒：子爆炸绝不递归分裂
	for step = 1, 10 do
		SIM_TIME = 1001.0 + step * 0.5
		CM.frame_explosions = 0
		B.tick(0.5)
	end
	check(#CL_BOOMS == 3 and #C._k11_cluster_queue == 0, "E055 sub-blasts never split recursively")

	-- 23.2 仅在主端触发：从端 update_slaves 爆炸不入队
	local cl_s = { state = {}, settings = g_frag_cfg }
	ExplosiveComponent:setup_slave(u_g_frag, cl_s, { owner_unit = p1 })
	cl_s.state.armed = true
	cl_s.state.vfx_timer = 0.01
	ExplosiveComponent:update_slaves({ [u_g_frag] = cl_s }, 0.05)
	check(#C._k11_cluster_queue == 0, "E055 slave explosion does NOT enqueue cluster sub-blasts")

	-- 23.3 敌军手雷与 C4 即使在主端爆炸也绝不触发子母分裂
	local cl_e = { state = {}, settings = enemy_gren_cfg }
	ExplosiveComponent:setup_master(u_enemy_gren, cl_e, { owner_unit = enemy1 })
	cl_e.state.armed = true
	cl_e.state.detonation_timer = 0.01
	ExplosiveComponent:update_masters({ [u_enemy_gren] = cl_e }, 0.05)
	local cl_c4 = { state = {}, settings = c4_unit_cfg }
	ExplosiveComponent:setup_master(u_c4_bomb, cl_c4, { owner_unit = p1 })
	cl_c4.state.armed = true
	cl_c4.state.detonation_timer = 0.01
	ExplosiveComponent:update_masters({ [u_c4_bomb] = cl_c4 }, 0.05)
	check(#C._k11_cluster_queue == 0, "E055 enemy grenade & C4 never trigger cluster")

	-- 23.4 N=5 + 单大步触发 safe_explosion 每帧上限 4 时，第 5 颗次帧重试不丢失；且燃烧雷继承 heavy_burn
	CL_BOOMS = {}
	SIM_TIME = 1010.0
	CM.apply_mods("k11_cluster_on=1;k11_cluster_count=5;k11_cluster_delay=0.4;k11_cluster_power=1.0")
	u_g_inc.x, u_g_inc.y = 0, 0
	local cl_inc = { state = {}, settings = g_inc_cfg }
	ExplosiveComponent:setup_master(u_g_inc, cl_inc, { owner_unit = p1 })
	cl_inc.state.armed = true
	cl_inc.state.detonation_timer = 0.01
	ExplosiveComponent:update_masters({ [u_g_inc] = cl_inc }, 0.05)
	check(#C._k11_cluster_queue == 5, "E055 N=5 enqueues 5 sub-blasts")
	-- 一次性跳到 1011.0s：本帧 frame_explosions 上限 4 -> 先炸 4 颗、保留第 5 颗重试
	SIM_TIME = 1011.0
	CM.frame_explosions = 0
	B.tick(0.05)
	check(#CL_BOOMS == 4 and #C._k11_cluster_queue == 1, "E055 N=5 respects frame_explosions=4 budget and retries 5th")
	CM.frame_explosions = 0
	B.tick(0.05)
	check(#CL_BOOMS == 5 and #C._k11_cluster_queue == 0, "E055 N=5 5th sub-blast fires on next frame without drop")
	check(type(CL_BOOMS[1].hit_status_effects) == "table" and CL_BOOMS[1].hit_status_effects[1] == "heavy_burn", "E055 incendiary sub-blasts inherit heavy_burn status")

	-- 23.5 play_blocked 与 reset_session 清空在途队列
	SIM_TIME = 1020.0
	local cl_blk = { state = {}, settings = g_frag_cfg }
	ExplosiveComponent:setup_master(u_g_frag, cl_blk, { owner_unit = p1 })
	cl_blk.state.armed = true
	cl_blk.state.detonation_timer = 0.01
	ExplosiveComponent:update_masters({ [u_g_frag] = cl_blk }, 0.05)
	check(#C._k11_cluster_queue == 5, "E055 queue populated before play_blocked")
	PLAY_BLOCKED = true
	B.tick(0.05)
	check(#C._k11_cluster_queue == 0, "E055 play_blocked clears pending cluster queue")
	PLAY_BLOCKED = false

	C._k11_cluster_queue = { { due = 9999, x = 0, y = 0, z = 0, dmg = 100, rad = 2.5 } }
	B.reset_session(true)
	check(#C._k11_cluster_queue == 0, "E055 reset_session clears pending cluster queue")

	CM.apply_mods("reset")
	C.sync_weapon_layer()
	if old_wm_upd then WorldManager.update = old_wm_upd end
end

print(string.format("HELLBOX_WEAPON_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
