-- 话题 C 离线 Lua 行为回归检查：
-- 验证双端多玩家自定义天赋完全独立生效、动态显隐与中文覆写、普通房间门禁还原、以及平台武器改造安全上限。
local FAIL = 0
local function check(cond, msg)
	if cond then
		print("  PASS: " .. msg)
	else
		print("  FAIL: " .. msg)
		FAIL = FAIL + 1
	end
end

-- 最小引擎桩环境
local now_t = 100.0
Application = { time_since_launch = function() return now_t end }
Color = function(a, r, g, b) return { a, r, g, b } end
Vector3 = setmetatable({ zero = function() return { x = 0, y = 0, z = 0 } end }, {
	__call = function(_, x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end,
})
Vector2 = setmetatable({}, { __call = function(_, x, y) return { x = x or 0, y = y or 0 } end })
table.clone = function(t)
	local o = {}
	for k, v in pairs(t) do o[k] = v end
	return o
end

local unit_pos_map = {}
local dead_get_data_hits = 0
local raw_unit_get_data = function(u, k)
	if type(u) == "table" and u._alive == false then
		dead_get_data_hits = dead_get_data_hits + 1
		error("C++ CRASH: Unit.get_data called on destroyed unit")
	end
	return u and u[k]
end
Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	world_position = function(u) return unit_pos_map[u] or { x = 0, y = 0, z = 0 } end,
	get_data = raw_unit_get_data,
	has_data = function(u, k)
		if type(u) == "table" and u._alive == false then
			error("C++ CRASH: Unit.has_data called on destroyed unit")
		end
		return u and u[k] ~= nil
	end,
}

local host_unit = { _alive = true, _is_player = true, _name = "host" }
local guest_unit = { _alive = true, _is_player = true, _name = "guest" }
local enemy_unit = { _alive = true, _is_enemy = true, _name = "bug" }
unit_pos_map[host_unit] = { x = 0, y = 0, z = 0 }
unit_pos_map[guest_unit] = { x = 25, y = 0, z = 0 } -- >15m 触发孤狼

local char_master = {
	[host_unit] = { hb_better_perk = "perk_hb_custom_1", current_state = { name = "CharacterStateIdle" }, sprint_stamina = 5.0 },
	[guest_unit] = { current_state = { name = "CharacterStateDodge" }, sprint_stamina = 5.0 },
}
local health_master = {
	[host_unit] = { max_hitpoints = 100, hitpoints_real = 100, hitpoints = 100, constitution = -100, hitpoints_decay = -5, armor_min = 0, armor_max = 35 },
	[guest_unit] = { max_hitpoints = 100, hitpoints_real = 60, hitpoints = 60, constitution = -100, hitpoints_decay = -5, armor_min = 0, armor_max = 35 },
	[enemy_unit] = { max_hitpoints = 200, hitpoints_real = 200, hitpoints = 200, constitution = 0, is_dead = false },
}
local inv_master = {
	[host_unit] = { stratagem_cooldown_multiplier = 1.0, max_grenades = 2, num_grenades = 2 },
	[guest_unit] = { stratagem_cooldown_multiplier = 1.0, max_grenades = 2, num_grenades = 2 },
}

local kd_calls = {}
CharacterComponent = {
	command_master = function(self, u, ctx, cmd, data)
		kd_calls[u] = (kd_calls[u] or 0) + 1
	end,
	update_masters = function() end,
}
StatusSettings = {
	knockdown = {
		activate_master = function(u, sc, inst)
			kd_calls[u] = (kd_calls[u] or 0) + 1
		end,
	},
}
local dive_calls = {}
CharacterStateMachine = {
	change_state = function(u, ctx, next_state)
		dive_calls[u] = (dive_calls[u] or 0) + 1
	end,
}
local last_reload_dt = {}
CharacterStateReload = {
	update = function(u, ctx, dt)
		last_reload_dt[u] = dt
	end,
}
BeamweaponComponent = {
	update_masters = function(self, entities, dt)
		for _, ctx in pairs(entities) do
			ctx.state.heat = ctx.state.heat + 0.4
		end
	end,
}
StratagemComponent = {
	setup_master = function(self, u, ctx, data)
		ctx.state.activation_time = ctx.state.stratagem_info.activation_time
	end,
}
local last_dmg_data = nil
local last_slave_dmg_data = nil
local status_applied = {}
local rpc_heals = {}
local queued_set_hp = {}
HealthComponent = {
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			last_dmg_data = data
			ctx.state.hitpoints_real = ctx.state.hitpoints_real - (data.damage or 0)
			ctx.state.hitpoints = ctx.state.hitpoints_real
			if ctx.state.hitpoints_real <= 0 then ctx.state.is_dead = true end
		end
	end,
	filter_slave_command = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then last_slave_dmg_data = data end
		return true
	end,
	set_protected = function(self, st, k, v) st[k] = v end,
	trigger_rpc_event_to = function(self, peer, rpc_name, u, amt)
		if rpc_name == "rpc_heal_request" then
			rpc_heals[#rpc_heals + 1] = { peer = peer, unit = u, amount = amt }
		end
	end,
}
local observed_fc = {}
FirearmComponent = {
	update_masters = function(self, entities, dt)
		for wu, ctx in pairs(entities) do
			local st = ctx.state
			local attrs = ctx.settings and ctx.settings.weapon_info and ctx.settings.weapon_info.attributes
			observed_fc[wu] = {
				round_delay = st.round_delay,
				spread = st.spread,
				magazine_capacity = st.magazine_capacity,
				unstoppable = attrs and attrs.unstoppable or false,
			}
		end
	end,
	update_slaves = function(self, entities, dt) end,
}
LauncherComponent = {
	update_masters = function(self, entities, dt) end,
}
LocalizationManager = {
	string = function(self, k) return "VANILLA:" .. tostring(k) end,
}
WorldManager = { update = function() end }

EntityAux = {
	has_component = function(u, comp)
		if comp == "character" then return u._is_player == true end
		if comp == "enemy" then return u._is_enemy == true end
		if comp == "inventory" then return u._is_player == true end
		if comp == "status" then return u._is_enemy == true end
		return false
	end,
	has_component_master = function(u, comp)
		if comp == "health" then return health_master[u] ~= nil end
		if comp == "character" then return char_master[u] ~= nil end
		if comp == "inventory" then return inv_master[u] ~= nil end
		if comp == "status" then return u._is_enemy == true end
		return false
	end,
	state_master = function(u, comp)
		if comp == "character" then return char_master[u] end
		if comp == "health" then return health_master[u] end
		if comp == "inventory" then return inv_master[u] end
		return nil
	end,
	state = function(u, comp)
		return EntityAux.state_master(u, comp)
	end,
	queue_command_master = function(u, comp, cmd, val)
		if comp == "health" and cmd == "set_health_decay" and health_master[u] then
			health_master[u].hitpoints_decay = val
		elseif comp == "health" and cmd == "set_hitpoints" and health_master[u] then
			queued_set_hp[#queued_set_hp + 1] = { unit = u, val = val }
			local nh = type(val) == "table" and val.new_hitpoints or val
			health_master[u].hitpoints_real = nh
			health_master[u].hitpoints = math.floor(nh)
		elseif comp == "status" and cmd == "add_status" then
			status_applied[#status_applied + 1] = { u = u, val = val }
		end
	end,
	owned = function(u) return u == host_unit end,
	owner = function(u) return u == guest_unit and "guest_peer" or "host_peer" end,
}

-- 模拟 SteamLobby 成员数据（客机选 perk_hb_custom_2）
SteamLobby = {
	member_data = function(lobby, peer, key)
		if peer == "guest_peer" and key == "hb_perk" then
			return "perk_hb_custom_2"
		end
		return ""
	end,
	set_member_data = function() end,
}
NetworkGlobal = { lobby = { lobby = "L1", backend_type = "STEAM", is_valid = function() return true end, is_host = function() return true end } }
Steam = { user_id = function() return "host_peer" end }

local function make_go(av, peer, owned)
	return {
		exists = function() return true end,
		owned = function() return owned end,
		owner = function() return peer end,
		has = function(_, k) return k == "avatar_unit" end,
		get = function(_, k)
			if k == "avatar_unit" then return av end
			if k == "peer_id" then return peer end
			if k == "index" then return owned and 1 or 2 end
			return nil
		end,
	}
end

local fake_state = {
	is_server = true,
	players = {
		{ pad_number = 1, player_go = make_go(host_unit, "host_peer", true) },
		{ pad_number = 2, player_go = make_go(guest_unit, "guest_peer", false) },
	},
	entity_manager = {
		components = { health = HealthComponent },
		component_name_to_contexts = {
			health = {
				master = {
					[host_unit] = { state = health_master[host_unit] },
					[guest_unit] = { state = health_master[guest_unit] },
					[enemy_unit] = { state = health_master[enemy_unit] },
				},
				slave = {},
			},
			character = {
				master = {
					[host_unit] = { state = char_master[host_unit] },
					[guest_unit] = { state = char_master[guest_unit] },
				},
				slave = {},
			},
			inventory = {
				master = {
					[host_unit] = { state = inv_master[host_unit] },
					[guest_unit] = { state = inv_master[guest_unit] },
				},
				slave = {},
			},
		},
		get_slave_entities = function() return {} end,
	},
	get_num_spawned_research_samples = function() return 10 end,
}
Boot = {
	state_machine = {
		get_current_state_name = function() return "game" end,
		get_current_state = function() return fake_state end,
	},
}

-- 模拟 CustomModifiersMod.param（开启两个自定义天赋 + 武器改造）
local active_params = {
	hb_cperks = "1~1~%E9%87%8D%E8%A3%85%E5%A0%A1%E5%9E%92~%E9%AB%98%E8%A1%80%E5%87%8F%E4%BC%A4~hp_mult:1.6,dmg_in_mult:0.75,speed_mult:0.85,knockdown_immune:1,drawback_flag:no_dive,strat_cd_mult:0.5"
		.. "|2~5~%E5%B9%BD%E7%81%B5%E5%88%BA%E5%AE%A2~%E5%AD%A4%E7%8B%BC%E7%88%86%E5%8F%91~hp_mult:0.65,dmg_out_mult:1.8,speed_mult:1.4,dive_invuln:1,reload_mult:0.5,proximity_mode:lone_dmg,laser_heat_mult:0.5,strat_callin_mult:0.5,kill_heal_pct:20",
	hb_cweps = "wep_assaultrifle_01~dmg:1.5,ap:1,pierce:unstoppable,elem:burn|wep_grenadelauncher_01~dmg:2,res:4,blast:1.5|wep_lasershotgun_01~spread:2,pierce:unstoppable",
}
CustomModifiersMod = {
	param = function(k, def)
		if active_params[k] ~= nil then return active_params[k] end
		return def
	end,
	param_on = function(k) return active_params[k] == true end,
}

-- 加载模块（按 build.py 顺序，使用脚本自身路径定位仓库根目录，兼容本机与 GitHub Actions CI）
local self_src = (debug and debug.getinfo and debug.getinfo(1, "S").source) or ""
local self_dir = self_src:match("^@(.+)[/\\][^/\\]+$")
local root = self_dir and (self_dir .. "/../mod/src/") or "mod/src/"
dofile(root .. "hellbox_bus.lua")
dofile(root .. "hellbox_controls.lua")
dofile(root .. "hellbox_controls_weapon.lua")
dofile(root .. "better_loadout_menu.lua")
dofile(root .. "hellbox_custom_perks.lua")

-- 1. 动态解析与 LocalizationManager 中文覆写
check(BetterLoadout.has_custom_perks_live() == true, "自定义天赋门控在配置存在时开启")
local clist, cmap = BetterLoadout.get_custom_perks()
check(#clist == 2 and cmap.perk_hb_custom_1 and cmap.perk_hb_custom_2, "成功解析 2 个自定义天赋槽位")
check(cmap.perk_hb_custom_1.icon == "perk_hb_custom_02", "槽位 1 徽章映射正确 (icon_idx=1 -> perk_hb_custom_02)")
check(cmap.perk_hb_custom_1.zh == "重装堡垒", "槽位 1 中文名 UTF-8 解码正确")
-- 驱动 WorldManager.update 与 HellBoxBus.tick
WorldManager:update(0.1)
HellBoxBus.tick(0.1)
check(LocalizationManager:string("perk_hb_custom_1") == "重装堡垒", "LocalizationManager 动态覆写槽位 1 中文名")
check(LocalizationManager:string("perk_hb_custom_2_d") == "孤狼爆发", "LocalizationManager 动态覆写槽位 2 中文说明")

-- 2. 房主与客机双人独立天赋解析
check(BetterLoadout.get_unit_perk(host_unit, fake_state) == "perk_hb_custom_1", "房主天赋读到 perk_hb_custom_1")
check(BetterLoadout.get_unit_perk(guest_unit, fake_state) == "perk_hb_custom_2", "客机天赋通过 SteamLobby member_data 读到 perk_hb_custom_2")

-- 3. 血量 / 移速 / 伤害总线按人独立生效
check(math.abs(HellBoxBus.hp_mult(fake_state, host_unit) - 1.6) < 1e-4, "房主血量倍率 1.6x")
check(math.abs(HellBoxBus.hp_mult(fake_state, guest_unit) - 0.65) < 1e-4, "客机血量倍率 0.65x（互不串味）")
check(math.abs(HellBoxBus.speed_mult(fake_state, host_unit) - 0.85) < 1e-4, "房主移速 0.85x")
check(math.abs(HellBoxBus.speed_mult(fake_state, guest_unit) - 1.40) < 1e-4, "客机移速 1.40x")
check(math.abs(HellBoxBus.damage_mult(fake_state, host_unit, { attacker_unit = enemy_unit }, "health") - 0.75) < 1e-4, "房主受击减伤 0.75x (health)")
check(math.abs(HellBoxBus.damage_mult(fake_state, host_unit, { attacker_unit = enemy_unit }, "shield") - 0.75) < 1e-4, "房主受击减伤 0.75x (shield，防 VIP 坑 #7)")
check(HellBoxBus.damage_mult(fake_state, guest_unit, { attacker_unit = enemy_unit }, "health") == 0.0, "客机鱼跃期无敌 (dive_invuln -> 0)")
local guest_out = HellBoxBus.damage_mult(fake_state, enemy_unit, { attacker_unit = guest_unit }, "health")
check(math.abs(guest_out - (1.8 * 1.3)) < 1e-4, "客机输出=枪械1.8x × 孤狼1.3x = 2.34x")

-- 4. 免疫击倒 / 禁止鱼跃 / 换弹 dt 缩放 / 激光发热 / 呼叫时间 / 战备冷却倍率
CharacterComponent:command_master(host_unit, {}, "do_knockdown", {})
CharacterComponent:command_master(guest_unit, {}, "do_knockdown", {})
check((kd_calls[host_unit] or 0) == 0 and (kd_calls[guest_unit] or 0) == 1, "仅房主免疫击倒，客机照常受击倒")

CharacterStateMachine.change_state(host_unit, { state = char_master[host_unit] }, { name = "CharacterStateDodge" })
CharacterStateMachine.change_state(guest_unit, { state = char_master[guest_unit] }, { name = "CharacterStateDodge" })
check((dive_calls[host_unit] or 0) == 0 and (dive_calls[guest_unit] or 0) == 1, "仅房主禁鱼跃，客机可正常鱼跃")

CharacterStateReload.update(host_unit, {}, 0.1)
CharacterStateReload.update(guest_unit, {}, 0.1)
check(math.abs(last_reload_dt[host_unit] - 0.1) < 1e-4 and math.abs(last_reload_dt[guest_unit] - 0.2) < 1e-4, "仅客机换弹速度 ×2 (dt 0.1 -> 0.2)")

local b_st = { owner_unit = guest_unit, heat = 0.0 }
BeamweaponComponent:update_masters({ [{}] = { state = b_st } }, 0.1)
check(math.abs(b_st.heat - 0.2) < 1e-4, "客机激光发热 ×0.5 (0.4 -> 0.2)")

local strat_ctx = { state = { owner_unit = guest_unit, stratagem_info = { activation_time = 4.0 } } }
StratagemComponent:setup_master({}, strat_ctx, {})
check(math.abs(strat_ctx.state.activation_time - 2.0) < 1e-4, "客机战备呼叫落地时间 ×0.5 (4s -> 2s)")
check(math.abs(inv_master[host_unit].stratagem_cooldown_multiplier - 0.5) < 1e-4, "房主战备冷却倍率 0.5x")
check(math.abs(inv_master[guest_unit].stratagem_cooldown_multiplier - 1.0) < 1e-4, "客机战备冷却保持 1.0x")

-- 5. 击杀回血按最大生命百分比（防 VIP 坑 #5：按实际 max_hitpoints 缩放而非写死点数）
local pre_g_max = health_master[guest_unit].max_hitpoints
health_master[guest_unit].hitpoints_real = 30
health_master[guest_unit].hitpoints = 30
HealthComponent:command_master(enemy_unit, { state = health_master[enemy_unit] }, "do_damage", { attacker_unit = guest_unit, damage = 250 })
check(math.abs(health_master[guest_unit].hitpoints_real - (30 + pre_g_max * 0.20)) < 1e-4, "客机击杀回血按最大生命 20% 缩放 (30 -> " .. tostring(health_master[guest_unit].hitpoints_real) .. ")")

-- 6. 平台武器改造控件层校验（含联动抛射物与引擎安全上限）
local layer, sig = HellBoxControls.build_weapon_layer()
check(sig ~= "" and layer.wep_assaultrifle_01 ~= nil, "武器改造控件层生成 wep_assaultrifle_01")
check(layer.wep_assaultrifle_01["weapon_info.power"].mult == 1.5, "AR-19 伤害 1.5x")
check(layer.wep_assaultrifle_01["weapon_info.attributes.unstoppable"].set == true, "AR-19 实弹穿透生效")
check(layer.wep_grenadelauncher_01["weapon_info.magazines_max"].max == 15, "发射器备弹硬钳 uint4=15")
check(layer.equipment_impact_grenade_02["explosive_info.blast_power"].mult == 2.0, "榴弹发射器联动抛射物伤害 2.0x")
check(layer.wep_lasershotgun_01["weapon_info.spread"].max == 1.48, "三叉戟散布弧度硬钳 1.48")
check(layer.wep_lasershotgun_01["weapon_info.attributes.unstoppable"] == nil, "激光武器禁止 unstoppable 防崩生效")

-- 6.5 自定义天赋内置武器改造词条 + 阵地触发条件（按人隔离、不污染队友共享武器表）
local turret_unit = { _alive = true, _name = "host_turret" }
unit_pos_map[turret_unit] = { x = 10, y = 0, z = 0 } -- 距离房主 10m (<=30m)
fake_state.entity_manager.component_groups = {
	turret = { master = { [turret_unit] = { state = { owner_unit = host_unit } } }, slave = {} },
}
active_params.hb_cperks = "1~3~%E9%98%B5%E5%9C%B0%E7%81%AB%E6%8E%A7~~wep_trigger:fortress,wep_ap_tier:antitank,wep_elem:burn,wep_rof_mult:2,wep_spread_mult:0.5,wep_mag_mult:2,wep_pierce:unstoppable"
	.. "|2~5~%E5%B9%BD%E7%81%B5~~hp_mult:1.0,dmg_out_mult:1.2"
now_t = now_t + 1.0
HellBoxBus.tick(0.1)

local shared_attrs = { piercing = false, unstoppable = false }
local w_host = { _alive = true, settings_path = "equipment/wep_assaultrifle_01" }
local w_guest = { _alive = true, settings_path = "equipment/wep_assaultrifle_01" }
local st_wh = { owner_unit = host_unit, round_delay = 0.2, spread = 10, magazine_capacity = 30, rounds = 30, firing_auto = true }
local st_wg = { owner_unit = guest_unit, round_delay = 0.2, spread = 10, magazine_capacity = 30, rounds = 30, firing_auto = false }
FirearmComponent:update_masters({
	[w_host] = { state = st_wh, settings = { weapon_info = { attributes = shared_attrs } } },
	[w_guest] = { state = st_wg, settings = { weapon_info = { attributes = shared_attrs } } },
}, 0.016)
check(math.abs(observed_fc[w_host].round_delay - 0.1) < 1e-4 and math.abs(observed_fc[w_guest].round_delay - 0.2) < 1e-4, "阵地内仅房主射速 2x (0.2 -> 0.1)，客机不受影响")
check(math.abs(observed_fc[w_host].spread - 5.0) < 1e-4 and math.abs(observed_fc[w_guest].spread - 10.0) < 1e-4, "阵地内仅房主散布 0.5x (10 -> 5)，客机保持 10")
check(observed_fc[w_host].magazine_capacity == 60 and observed_fc[w_guest].magazine_capacity == 30, "阵地内仅房主弹匣 2x (30 -> 60)，客机保持 30")
check(observed_fc[w_host].unstoppable == true and shared_attrs.unstoppable == false, "开火瞬间实弹穿透生效，调用后共享表立即还原")
check(math.abs(st_wh.round_delay - 0.2) < 1e-4 and math.abs(st_wh.spread - 10) < 1e-4, "update_masters 返回后房主状态表 round_delay/spread 立即还原")

-- 反重甲 + 元素附魔（主客机双端同步）
local enemy2 = { _alive = true, _is_enemy = true, _name = "tank" }
health_master[enemy2] = { max_hitpoints = 500, hitpoints_real = 500, hitpoints = 500, constitution = 0, is_dead = false }
last_dmg_data = nil
last_slave_dmg_data = nil
status_applied = {}
HealthComponent:command_master(enemy2, { state = health_master[enemy2] }, "do_damage", { attacker_unit = host_unit, damage = 50 })
HealthComponent:filter_slave_command(enemy2, { state = health_master[enemy2] }, "do_damage", { attacker_unit = host_unit, damage = 50 })
check(last_dmg_data and last_dmg_data.ignore_armor == true and last_dmg_data.armorpiercing == true, "阵地内主端伤害注入反重甲 ignore_armor + armorpiercing")
check(last_slave_dmg_data and last_slave_dmg_data.ignore_armor == true, "阵地内客机侧 filter_slave_command 同步注入反重甲")
check(#status_applied == 1 and status_applied[1].val.status_effect == "small_burn", "阵地内枪械命中敌军触发燃烧弹头 (small_burn)")

-- 离开阵地 >30m 后条件自动关闭并还原弹匣上限
unit_pos_map[turret_unit] = { x = 60, y = 0, z = 0 }
now_t = now_t + 1.0
observed_fc = {}
FirearmComponent:update_masters({
	[w_host] = { state = st_wh, settings = { weapon_info = { attributes = shared_attrs } } },
}, 0.016)
check(math.abs(observed_fc[w_host].round_delay - 0.2) < 1e-4 and observed_fc[w_host].magazine_capacity == 30, "离开阵地 >30m 后武器改造条件失效，射速与弹匣上限自动还原")
last_dmg_data = nil
HealthComponent:command_master(enemy2, { state = health_master[enemy2] }, "do_damage", { attacker_unit = host_unit, damage = 50 })
check(last_dmg_data and last_dmg_data.ignore_armor == nil, "离开阵地 >30m 后不再注入反重甲")

-- 6.8 回归检查：毒枪销毁后遗留 DoT 不崩溃 + 联机跨端 kill_heal_pct + glass_down 走原版 set_hitpoints
do
	-- A) 模拟毒枪已销毁（_alive=false），而玩家角色仍存在，敌人持续毒跳伤触发 resolve_attacker_owner
	local dead_chem = { _alive = false, settings_path = "equipment/wep_chemthrower_01" }
	active_params.hb_cperks = "1~7~%E5%97%9C%E8%A1%80%E6%88%90%E6%80%A7~~hp_mult:2,kill_heal_pct:20,low_hp_berserk:60,drawback_flag:glass_down"
		.. "|2~5~%E5%B9%BD%E7%81%B5~~kill_heal_pct:20"
	now_t = now_t + 1.0
	HellBoxBus.tick(0.1)
	local enemy3 = { _alive = true, _is_enemy = true, _name = "commander" }
	health_master[enemy3] = { max_hitpoints = 1600, hitpoints_real = 1000, hitpoints = 1000, constitution = 0, is_dead = false }
	local ok_d1 = pcall(HellBoxBus.damage_mult, fake_state, enemy3, { attacker_unit = dead_chem, owner_unit = host_unit, armorignore = true, ignore_authoritative = true }, "health")
	local ok_d2 = pcall(HealthComponent.command_master, HealthComponent, enemy3, { state = health_master[enemy3] }, "do_damage", { attacker_unit = dead_chem, owner_unit = host_unit, damage = 40, armorignore = true, ignore_authoritative = true })
	check(ok_d1 and ok_d2 and dead_get_data_hits == 0, "已销毁毒枪遗留 DoT 绝不触发死 Unit.get_data（防 C++ 闪退）")
	check(rawget(Unit, "_hb_safe_get_data") == nil and rawget(Unit, "_hb_safe_has_data") == nil and rawget(Unit, "_hb_safe_is_a") == nil,
		"HellBoxBus 不覆写全局 Unit.get_data / has_data / is_a（遵守 LuaJIT 2.0 性能红线）")

	-- B) 联机跨端击杀回血：客机角色为远端 slave（无 master health），击杀房主权威敌军时走 rpc_heal_request
	local saved_guest_master = fake_state.entity_manager.component_name_to_contexts.health.master[guest_unit]
	local saved_guest_hm = health_master[guest_unit]
	fake_state.entity_manager.component_name_to_contexts.health.master[guest_unit] = nil
	health_master[guest_unit] = nil
	fake_state.entity_manager.component_name_to_contexts.health.slave[guest_unit] = {
		state = { max_hitpoints = 200, hitpoints = 80, constitution = -100, is_dead = false, is_downed = false }
	}
	rpc_heals = {}
	local enemy4 = { _alive = true, _is_enemy = true, _name = "warrior" }
	health_master[enemy4] = { max_hitpoints = 100, hitpoints_real = 50, hitpoints = 50, constitution = 0, is_dead = false }
	now_t = now_t + 1.0
	HealthComponent:command_master(enemy4, { state = health_master[enemy4] }, "do_damage", { attacker_unit = guest_unit, owner_unit = guest_unit, damage = 100 })
	check(#rpc_heals == 1 and rpc_heals[1].peer == "guest_peer" and rpc_heals[1].unit == guest_unit and rpc_heals[1].amount == 40,
		"联机跨端 kill_heal_pct 通过 rpc_heal_request 给远端权威客机回血 (+40)")
	fake_state.entity_manager.component_name_to_contexts.health.slave[guest_unit] = nil
	fake_state.entity_manager.component_name_to_contexts.health.master[guest_unit] = saved_guest_master
	health_master[guest_unit] = saved_guest_hm

	-- C) glass_down 走原版 queue_command_master("set_hitpoints")，过滤已销毁 attacker_unit 且仅触发一次
	queued_set_hp = {}
	health_master[host_unit].hitpoints_real = -11
	health_master[host_unit].hitpoints = -11
	health_master[host_unit].last_damage_owner_unit = enemy3
	health_master[host_unit].last_damage_attacker_unit = dead_chem
	now_t = now_t + 1.0
	HellBoxBus.tick(0.1)
	HellBoxBus.tick(0.1)
	check(#queued_set_hp == 1 and type(queued_set_hp[1].val) == "table"
		and queued_set_hp[1].val.new_hitpoints == -101
		and queued_set_hp[1].val.owner_unit == enemy3
		and queued_set_hp[1].val.attacker_unit == nil,
		"glass_down 走原版 set_hitpoints 触发死亡统计，过滤已销毁 attacker 且不重复派发")
	health_master[host_unit].hitpoints_real = 100
	health_master[host_unit].hitpoints = 100
	HellBoxBus.tick(0.1)
end

-- 7. 普通房间门禁 / 关掉还原检查
active_params.hb_cperks = ""
active_params.hb_cweps = ""
HellBoxBus.tick(0.1)
check(BetterLoadout.has_custom_perks_live() == false, "清空 hb_cperks 后自定义天赋门控关闭并隐藏槽位")
check(math.abs(HellBoxBus.hp_mult(fake_state, host_unit) - 1.0) < 1e-4, "关闭后房主血量倍率还原 1.0x")
check(math.abs(HellBoxBus.speed_mult(fake_state, guest_unit) - 1.0) < 1e-4, "关闭后客机移速倍率还原 1.0x")
check(math.abs(inv_master[host_unit].stratagem_cooldown_multiplier - 1.0) < 1e-4, "关闭后房主战备冷却倍率还原 1.0x")
local layer2, sig2 = HellBoxControls.build_weapon_layer()
check(sig2 == "" and next(layer2) == nil, "清空 hb_cweps 后武器控件层 100% 还原")

print("RESULT: FAIL=" .. tostring(FAIL))
os.exit(FAIL == 0 and 0 or 1)
