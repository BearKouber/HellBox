-- [custom modifiers] HellBox V1.20.0 自定义修正参数 & 自由合体玩法工坊 Lua 引擎运行时：
--   - SafeAPI 防崩层：SafeSpawn（can_get 资源检测 + 非空回调 + 数量预算）/ SafeExplosion（真实 blast_radius + magplask 官方特效）/
--     SafeHealth（真实 hitpoints/max_hitpoints + 完整 command_master 签名）/ 熔断器错误隔离
--   - RoleManager + BindingResolver：VIP / 护卫 / 烫手山芋 / 玩家大魔王 + 通用「目标 × 词条」自由合体矩阵
--   - 10 大分类全量特性实装（含共享命数池/一击必杀/倒地自救/鱼跃爆炸与保龄球/万物霰弹/激光过热/搓招打乱与按错惩罚/
--     空投散射与核爆/载具强化与炮台防误伤/敌军隐身闪现尸爆分裂/地板岩浆/限时核爆/样本黑市/盲区HUD等）
--   - ECA v3 迷你脚本引擎（14 事件 × 9 条件 × 9 目标 × 27 动作 + 变量/标签/安全圈/随机奖池）
--   - 100% 纯数据解析，绝不执行任何脚本字符串，确保导入分享码绝对安全。
do
	local G = CustomModifiersMod or {}

	CustomModifiersMod = G
	G.mech = G.mech or {}
	G.world = G.world or {}
	G.mods = G.mods or {}
	G.bindings = G.bindings or {}
	G.rules = G.rules or {}
	G.sync_code = G.sync_code or ""
	G.cards_str = G.cards_str or ""

	-- 运行期状态
	G.rule_cd = G.rule_cd or {}
	G.vars = G.vars or {}
	G.tags = G.tags or {}
	G.safe_zone_rad = G.safe_zone_rad or 0
	G.buff_dmg = G.buff_dmg or 0
	G.buff_dmg_until = G.buff_dmg_until or 0
	G.buff_speed = G.buff_speed or 0
	G.buff_speed_until = G.buff_speed_until or 0
	G.god_until = G.god_until or 0
	G.bullet_time_until = G.bullet_time_until or 0
	G.flash_night_until = G.flash_night_until or 0
	G.dive_boom_cd_until = G.dive_boom_cd_until or 0
	G.exp_depth = 0
	G.frame_explosions = 0
	G.frame_actions = 0
	G.timer_acc = G.timer_acc or {}
	G.session_gl = G.session_gl or nil
	G.mission_elapsed = G.mission_elapsed or 0
	G.garrison_done = G.garrison_done or {}
	G.confuse_timer = G.confuse_timer or 0
	G.spin_angle = G.spin_angle or 0
	G.active_weather = G.active_weather or nil
	G.orig_status = G.orig_status or nil
	G.orig_combos = G.orig_combos or nil
	G.orig_combos_ref = G.orig_combos_ref or nil
	G.orig_flocking = G.orig_flocking or nil
	G.orig_weapons = G.orig_weapons or nil
	G.weapon_mod_gen = G.weapon_mod_gen or 0
	G.emp_acc = G.emp_acc or 0
	G.emp_active_until = G.emp_active_until or 0
	G.patched_mgrs = G.patched_mgrs or nil
	G.orig_pm = G.orig_pm or nil
	G.orig_em = G.orig_em or nil
	G.orig_cam = G.orig_cam or nil
	G.orig_tod = G.orig_tod or nil
	G.tod_dirty = G.tod_dirty or false
	G.tod_used_ghost = G.tod_used_ghost or false
	G.real_ghost_cache = G.real_ghost_cache or nil
	G.was_off = G.was_off or false
	G.time_scale_dirty = G.time_scale_dirty or false
	G.orig_infinite_respawns = G.orig_infinite_respawns
	G.vanilla_weather_fx = G.vanilla_weather_fx or {}
	G._cmod_clearing_weather = false
	G._vanilla_weather_cleared = false
	G._all_hooks_done = false
	G._jump_wrapped = G._jump_wrapped or nil
	G._jump_active_fn = G._jump_active_fn or nil
	G.hud_minimal_active = G.hud_minimal_active or false
	G.lives_synced_solo = G.lives_synced_solo or false
	G.vip_pick_seq = G.vip_pick_seq or 0
	G.aggro_acc = G.aggro_acc or 0
	G.recent_explosions = G.recent_explosions or {}
	G.last_kill_at = G.last_kill_at or 0
	G.still_time = G.still_time or {}
	G.last_pos = G.last_pos or {}
	G.downed_sec = G.downed_sec or {}
	G.lava_acc = G.lava_acc or 0
	G.lava_active_until = G.lava_active_until or 0
	G.lava_tick_acc = G.lava_tick_acc or 0
	G.swap_acc = G.swap_acc or 0
	G.roulette_acc = G.roulette_acc or 0
	G.limit_barrage_acc = G.limit_barrage_acc or 0
	G.starter_veh_done = G.starter_veh_done or false
	G.free_drone_done = G.free_drone_done or false
	G.sample_count = G.sample_count or 0
	G.lives_left = G.lives_left or nil
	G.lives_max = G.lives_max or nil
	G.potato_holder = G.potato_holder or nil
	G.potato_timer = G.potato_timer or 0
	G.vip_unit = G.vip_unit or nil
	G.vip_rotate_acc = G.vip_rotate_acc or 0
	G.jugg_unit = G.jugg_unit or nil
	G.pulse_acc = G.pulse_acc or 0
	G.hud_id = G.hud_id or nil
	G.hud_ref = G.hud_ref or nil
	G.err_counts = G.err_counts or {}
	G.disabled_tags = G.disabled_tags or {}
	G.extra_spawned = G.extra_spawned or 0
	G.last_loot_at = G.last_loot_at or 0

	-- Unit 键缓存（Unit 为 lightuserdata，必须由 reset_session 与 StateGame.on_exit 显式重建清空）
	G.split_children = G.split_children or {}
	G.scaled_units = G.scaled_units or {}
	G.orig_max_hp = G.orig_max_hp or {}
	G.applied_hp_mult = G.applied_hp_mult or {}
	G.applied_hp_target = G.applied_hp_target or {}
	G.kill_counts = G.kill_counts or {}
	G.hit_counts = G.hit_counts or {}
	G.eca_scale_bonus = G.eca_scale_bonus or {}
	G.blink_cd = G.blink_cd or {}
	G.cloaked_units = G.cloaked_units or {}
	G.counted_kills = G.counted_kills or {}
	G.dive_boom_cd_by_unit = G.dive_boom_cd_by_unit or {}
	G.dive_hit_enemies = G.dive_hit_enemies or {}
	G.ammo_hp_cd = G.ammo_hp_cd or {}
	G.turret_projectiles = G.turret_projectiles or {}
	G.weapon_synced_m = G.weapon_synced_m or {}
	G.weapon_synced_s = G.weapon_synced_s or {}
	G.weapon_setup_arg = G.weapon_setup_arg or {}

	local TOD_CYCLE = { "dawn", "day", "dusk", "night" }
	local WEATHER_FX = {
		blizzard = "effects/generated/camera_snow_blowing_snow",
		snow = "effects/generated/camera_snow_light_snow",
		rain = "effects/generated/camera_forest_light_rain",
		embers = "effects/generated/camera_city_embers",
		sandstorm = "effects/generated/camera_desert_wind",
	}
	local WEATHER_ENV_OK = {
		blizzard = { env_snow = true },
		snow = { env_snow = true },
		rain = { env_forest = true },
		embers = { env_lava = true, env_city = true },
		sandstorm = { env_desert = true },
	}

	-- 安全驻军池（全部路径已对照原版 lua__generated__unit_paths.lua 核实）
	local GARRISON_POOL = {
		bugs = {
			mixed = { "characters/bug_warrior/bug_warrior", "characters/bug_scout/bug_scout", "characters/bug_tank/bug_tank" },
			heavy = { "characters/bug_tank/bug_tank", "characters/bug_tank/bug_tank_heavy", "characters/bug_impaler/bug_impaler", "characters/bug_warrior/bug_warrior" },
			rush = { "characters/bug_stalker/bug_stalker", "characters/bug_scout_jumping/bug_scout_jumping", "characters/bug_scout/bug_scout" },
		},
		cyborgs = {
			mixed = { "characters/cyborg_soldier/cyborg_soldier", "characters/cyborg_initiate/cyborg_initiate_elite", "characters/cyborg_berserker/cyborg_berserker" },
			heavy = { "characters/cyborg_hulk/cyborg_hulk", "characters/cyborg_ifv/cyborg_ifv", "characters/cyborg_soldier_cannon/cyborg_soldier_cannon", "characters/cyborg_berserker/cyborg_berserker" },
			rush = { "characters/cyborg_dog/cyborg_dog_01", "characters/cyborg_berserker/cyborg_berserker", "characters/cyborg_soldier/cyborg_soldier" },
		},
		illuminates = {
			mixed = { "characters/illuminate_tripod/illuminate_tripod", "characters/illuminate_hunter/illuminate_hunter", "characters/illuminate_apprentice/illuminate_apprentice" },
			heavy = { "characters/illuminate_illusionist/illuminate_illusionist", "characters/illuminate_obelisk/illuminate_obelisk", "characters/illuminate_tripod/illuminate_tripod" },
			rush = { "characters/illuminate_hunter/illuminate_hunter_elite", "characters/illuminate_trickster/illuminate_trickster", "characters/illuminate_hunter/illuminate_hunter" },
		},
	}

	local STARTER_VEH_STRAT = {
		walker = "stratagem_exosuit",
		obsidian = "stratagem_exosuit_2",
		lumberer = "stratagem_exosuit_3",
		apc = "stratagem_apc",
		hav = "stratagem_apc_cannon",
		bike = "stratagem_bike",
	}
	local FREE_DRONE_STRAT = {
		guard_dog = "stratagem_drone_defensive_backpack",
		angel = "stratagem_drone_heal_backpack",
		uav = "stratagem_uav_drone",
	}
	local LOOT_STRATS = {
		"stratagem_resupply", "stratagem_law", "stratagem_machinegun",
		"stratagem_recoilless", "stratagem_flamethrower", "stratagem_lasercannon",
	}
	-- 兼容旧版/旧分享码里编造的战备名，防止 get_item_id_by_name 返回 0 闪退
	local STRAT_ALIAS = {
		stratagem_exo_44_walker = "stratagem_exosuit",
		stratagem_exo_48_obsidian = "stratagem_exosuit_2",
		stratagem_exo_51_lumberer = "stratagem_exosuit_3",
		stratagem_m5_apc = "stratagem_apc",
		stratagem_m5_32_hav = "stratagem_apc_cannon",
		stratagem_mc_109_hammer = "stratagem_bike",
		stratagem_ad_334_guard_dog = "stratagem_drone_defensive_backpack",
		stratagem_ad_289_angel = "stratagem_drone_heal_backpack",
		stratagem_humblebee = "stratagem_uav_drone",
		stratagem_eat_17 = "stratagem_law",
		stratagem_mg_94 = "stratagem_machinegun",
		stratagem_rl_112 = "stratagem_recoilless",
		stratagem_flam_40 = "stratagem_flamethrower",
		stratagem_las_98 = "stratagem_lasercannon",
		stratagem_antipersonnel_mine = "stratagem_minedrop",
		stratagem_artillery_barrage = "stratagem_artillery",
		stratagem_nuke = "stratagem_missile_strike",
		stratagem_stasis_field = "stratagem_staticfield",
		stratagem_minigun_turret = "stratagem_turret",
	}
	local BOSS_ENEMY_TYPES = {
		bug_boss = true,
		cyborg_boss = true,
		illuminate_boss = true,
	}
	local HEAVY_ENEMY_NAMES = {
		bug_boss = true, bug_tank = true, bug_tank_heavy = true, bug_impaler = true, bug_warrior_commander = true,
		cyborg_boss = true, cyborg_ifv = true, cyborg_hulk = true, cyborg_hulk_assassinate = true, cyborg_berserker_elite = true,
		illuminate_boss = true, illuminate_illusionist = true, illuminate_illusionist_assassinate = true, illuminate_obelisk = true,
	}
	local HEAVY_ENEMY_TYPES = {
		bug_boss = true, bug_tank = true, bug_impaler = true,
		cyborg_boss = true, cyborg_ifv = true, cyborg_hulk = true, cyborg_hulk_assassinate = true,
		illuminate_boss = true, illuminate_illusionist = true, illuminate_illusionist_assassinate = true, illuminate_obelisk = true,
	}
	-- 与 hellbox_play.lua 同款的真鬼城配色校验表（普通地图无 ghost_town 配色，强设会闪退）
	local GHOST_SE = {
		["env_desert/shading_environment_01"] = true, ["env_desert/shading_environment_02"] = true,
		["env_desert/shading_environment_03"] = true, ["env_desert/shading_environment_bugs"] = true,
		["env_forest/shading_environment_01"] = true, ["env_forest/shading_environment_02"] = true,
		["env_forest/shading_environment_03"] = true, ["env_forest/shading_environment_illuminates"] = true,
		["env_snow/shading_environment_01"] = true, ["env_snow/shading_environment_02"] = true,
		["env_snow/shading_environment_03"] = true, ["env_snow/shading_environment_cyborgs"] = true,
		["env_lava/shading_environment_01"] = true, ["env_lava/shading_environment_02"] = true,
		["env_lava/shading_environment_03"] = true,
		["env_city/shading_environment_01"] = true, ["env_city/shading_environment_02"] = true,
		["env_city/shading_environment_03"] = true,
	}
	local NO_GHOST_PKGS = {
		"resource_packages/tutorial",
		"env_provinggrounds/provinggrounds_bugs", "env_provinggrounds/provinggrounds_cyborgs",
		"env_provinggrounds/provinggrounds_illuminates",
		"env_provinggrounds/provinggrounds_genocide_map_bugs",
		"env_provinggrounds/provinggrounds_genocide_map_cyborgs",
		"env_provinggrounds/provinggrounds_genocide_map_illuminates",
	}

	local STRAT_ONLY_CONFUSE = {
		status_name = "confuse",
		duration = 6,
		element = "psychic",
		controls = {
			switch = {
				stratagem_down = "stratagem_up",
				stratagem_up = "stratagem_down",
				stratagem_right = "stratagem_left",
				stratagem_left = "stratagem_right",
			},
		},
	}

	local BOOL_KEYS = {
		boss_on = true, hit_ammo_on = true, marksman_on = true, boots_on = true, boots_stamina = true,
		wga_on = true, reload_surprise = true, sidearm_saber = true, drop_on = true, emp_on = true,
		enemy_dense = true, p_scale_on = true, lives_pool_on = true, no_downed = true, auto_revive_downed = true,
		dive_boom_on = true, dive_boom_self = true, dive_bowling_on = true, downed_primary = true,
		carry_sprint = true, reload_waste_mag = true, jump_inf = true, jump_slam = true,
		shotgun_on = true, exp_chain = true, heal_bullets = true, ammo_is_hp = true,
		laser_no_heat = true, laser_overheat_boom = true, strat_move_input = true, strat_scramble = true,
		hellpod_boom = true, veh_regen = true, veh_inf_ammo = true, mine_safe = true,
		enemy_grow_hit = true, perma_aggro = true, boss_rush = true, sample_reveal = true,
		vip_mode = true, vip_dive_boom = true, vip_aggro = true, vip_hud_mark = true,
		potato_grow = true, juggernaut_mode = true,
		sample_shop = true, hud_no_map = true, hud_minimal = true,
		ghost_drone_light = true, ghost_beacon_light = true, ghost_veh_light = true,
	}

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "custom_modifiers", tostring(msg))
		end
	end

	-- 熔断保护调用：同一模块连续出错 10 次自动熔断并写日志，绝不拖垮帧率或闪退
	local function safe_call(tag, fn, ...)
		if G.disabled_tags[tag] then return false end
		local ok, a, b, c = pcall(fn, ...)
		if ok then
			G.err_counts[tag] = 0
			return true, a, b, c
		end
		local n = (G.err_counts[tag] or 0) + 1
		G.err_counts[tag] = n
		if n == 1 or n == 10 then
			log(string.format("[%s] err #%d: %s", tostring(tag), n, tostring(a)))
		end
		if n >= 10 then
			G.disabled_tags[tag] = true
			log(string.format("[%s] circuit-breaker tripped (disabled for this mission)", tostring(tag)))
		end
		return false, a
	end

	local function clamp(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end

	local function current_game_state()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if type(sm) ~= "table" or type(sm.get_current_state_name) ~= "function" or sm:get_current_state_name() ~= "game" then
			return nil
		end
		return type(sm.get_current_state) == "function" and sm:get_current_state() or nil
	end

	local function is_replaying()
		local np = rawget(_G, "HellBoxNetPlayState")
		return type(np) == "table" and np.active == true
	end

	local function is_off()
		local alive = rawget(_G, "HellBoxAlive")
		if type(alive) == "table" and type(alive.off) == "function" and alive.off() then
			return true
		end
		if is_replaying() then
			return true
		end
		local st = current_game_state()
		if type(st) == "table" and st.provinggrounds_seed ~= nil and st.provinggrounds_seed ~= 0 then
			return true
		end
		return false
	end

	local function now_sec()
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local ok, t = pcall(app.time_since_launch)
			if ok and type(t) == "number" then return t end
		end
		return os.clock()
	end

	local function unit_alive(u)
		if not u then return false end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.alive) ~= "function" then return true end
		local ok, res = pcall(U.alive, u)
		return ok and res == true
	end

	-- 统一参数查询：优先 mods（永久 ID 特性层），其次 world，其次 mech
	function G.param(key, default)
		if is_off() then return default end
		if G.mods[key] ~= nil then return G.mods[key] end
		if G.world[key] ~= nil then return G.world[key] end
		if G.mech[key] ~= nil then return G.mech[key] end
		return default
	end

	function G.param_on(key)
		return G.param(key, false) == true
	end

	G.mech_val = G.param
	G.mech_on = G.param_on
	G.world_val = G.param

	-- ============================================================ SafeAPI（经过反编译源码核对的真实引擎调用）
	local function safe_hp_info(u)
		local ea = rawget(_G, "EntityAux")
		if not u or type(ea) ~= "table" or type(ea.state) ~= "function" then return nil end
		local ok, hs = pcall(ea.state, u, "health")
		if not ok or type(hs) ~= "table" then return nil end
		local hp = hs.hitpoints
		if hp == nil then hp = hs.health end
		local max_hp = hs.max_hitpoints
		if max_hp == nil then max_hp = hs.max_health end
		return {
			raw = hs,
			hp = tonumber(hp) or 0,
			max_hp = math.max(1, tonumber(max_hp) or 100),
			constitution = tonumber(hs.constitution) or 0,
			is_downed = hs.is_downed == true,
			is_dead = hs.is_dead == true,
		}
	end

	local function queue_cmd(u, comp, cmd, data)
		local ea = rawget(_G, "EntityAux")
		if not u or type(ea) ~= "table" then return false end
		local fn = ea.queue_command_master or ea.queue_command or ea.add_command
		if type(fn) ~= "function" then return false end
		local ok = pcall(fn, u, comp, cmd, data)
		return ok
	end

	local function unit_owned(u)
		local ea = rawget(_G, "EntityAux")
		if not u or type(ea) ~= "table" or type(ea.owned) ~= "function" then return true end
		local ok, res = pcall(ea.owned, u)
		return ok and res == true
	end

	local function safe_heal(u, amount)
		if not unit_alive(u) or not unit_owned(u) then return false end
		local amt = math.max(1, tonumber(amount) or 10)
		return queue_cmd(u, "health", "do_heal", amt)
	end

	local function safe_damage(u, amount, extra)
		if not unit_alive(u) then return false end
		local amt = math.max(1, tonumber(amount) or 10)
		local payload = {
			power = amt,
			angle_incidence = 0,
			angle_hit = 0,
			ignore_armor = true,
			ignore_shields = extra and extra.ignore_shields or false,
			ignore_authoritative = true,
			armorpiercing = true,
			owner_unit = extra and extra.owner_unit or nil,
			attacker_unit = extra and extra.attacker_unit or nil,
			_hb_internal = true,
			_hb_shared = extra and extra._hb_shared or nil,
			_hb_thorns = extra and extra._hb_thorns or nil,
			_hb_guard_redir = extra and extra._hb_guard_redir or nil,
		}
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return false end
		if not payload.ignore_shields and type(ea.has_interface) == "function" and type(ea.queue_command_interface) == "function" then
			local ok_hi, has_i = pcall(ea.has_interface, u, "damageable")
			if ok_hi and has_i then
				local ok = pcall(ea.queue_command_interface, u, "damageable", "do_damage", payload)
				return ok
			end
		end
		local fn = ea.queue_command or ea.queue_command_master
		if type(fn) ~= "function" then return false end
		local ok = pcall(fn, u, "health", "do_damage", payload)
		return ok
	end

	local function ensure_custom_status_templates()
		local st = rawget(_G, "StatusTemplateSettings")
		if type(st) ~= "table" then return nil end
		if st.hb_strat_confuse == nil then
			st.hb_strat_confuse = STRAT_ONLY_CONFUSE
		end
		return st
	end

	local function safe_status(u, tpl_name)
		if not unit_alive(u) or not unit_owned(u) or type(tpl_name) ~= "string" then return false end
		local st = ensure_custom_status_templates()
		if type(st) ~= "table" or type(st[tpl_name]) ~= "table" then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.has_component_master) == "function" then
			local ok_h, has_m = pcall(ea.has_component_master, u, "status")
			if not ok_h or not has_m then return false end
		end
		return queue_cmd(u, "status", "add_status", tpl_name)
	end

	local function safe_scale(u, s)
		if not unit_alive(u) then return false end
		local sc = clamp(tonumber(s) or 1.0, 0.4, 3.0)
		local prev = G.scaled_units[u]
		if prev and math.abs(prev - sc) < 0.02 then return true end
		local U = rawget(_G, "Unit")
		local V3 = rawget(_G, "Vector3")
		if type(U) == "table" and type(U.set_local_scale) == "function" and (type(V3) == "table" or type(V3) == "function") then
			local ok = pcall(U.set_local_scale, u, 0, V3(sc, sc, sc))
			if ok then
				if math.abs(sc - 1.0) < 0.015 then
					G.scaled_units[u] = nil
				else
					G.scaled_units[u] = sc
				end
			end
			return ok
		end
		return false
	end

	local function safe_resupply(u)
		if not unit_alive(u) or not unit_owned(u) then return false end
		-- 传入合法 Unit（u）作为第 4 参，避免 AmmoBackpackComponent 调 Unit.name_hash(table) 崩溃
		return queue_cmd(u, "inventory", "ammo_pickup", u)
	end

	local function safe_refill_weapon(wu, fill_mags_pct)
		if not wu or not unit_alive(wu) or not unit_owned(wu) then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return false end
		local cname = nil
		if ea.has_component(wu, "firearm") then cname = "firearm"
		elseif ea.has_component(wu, "flameweapon") then cname = "flameweapon" end
		if not cname then return false end
		local ws = ea.state_master and ea.state_master(wu, cname) or ea.state(wu, cname)
		if type(ws) ~= "table" then return false end
		local cap = tonumber(ws.magazine_capacity) or (type(ws.weapon_info) == "table" and tonumber(ws.weapon_info.magazine_capacity))
		if not cap or cap <= 0 then return false end
		local payload = { num_rounds = cap, infinite_mags = ws.infinite_mags }
		if fill_mags_pct and fill_mags_pct > 0 then
			local max_m = tonumber(ws.magazines_max) or (type(ws.weapon_info) == "table" and tonumber(ws.weapon_info.magazines_max)) or 0
			if max_m > 0 then
				local cur_m = tonumber(ws.num_mags) or 0
				local add_m = math.max(1, math.floor(max_m * fill_mags_pct / 100.0 + 0.5))
				payload.num_mags = math.min(max_m, cur_m + add_m)
			end
		end
		return queue_cmd(wu, cname, "set_ammo", payload)
	end

	local function safe_reduce_cd(state, u, secs)
		if not unit_alive(u) or type(state) ~= "table" then return false end
		local em = state.entity_manager
		if type(em) ~= "table" then return false end
		local comps = em.components
		local inv_comp = type(comps) == "table" and comps.inventory or nil
		local groups = em.component_name_to_contexts
		local masters = type(groups) == "table" and type(groups.inventory) == "table" and groups.inventory.master or nil
		if type(masters) ~= "table" or type(masters[u]) ~= "table" then return false end
		local st = masters[u].state
		if type(st) ~= "table" then return false end
		local dec = math.max(1, tonumber(secs) or 5)
		-- 真实源码字段：st.stratagems 数组内每个槽位有受保护键 cooldown_timer
		if type(st.stratagems) == "table" then
			for i, slot in ipairs(st.stratagems) do
				if type(slot) == "table" and type(slot.cooldown_timer) == "number" and slot.cooldown_timer > 0 then
					local nv = math.max(0, slot.cooldown_timer - dec)
					if type(inv_comp) == "table" and type(inv_comp.set_protected) == "function" then
						pcall(inv_comp.set_protected, inv_comp, slot, "cooldown_timer", nv)
					else
						slot.cooldown_timer = nv
					end
					slot.last_sync = nv
					if type(inv_comp) == "table" and type(inv_comp.trigger_rpc_event_to_others) == "function" and slot.id then
						pcall(inv_comp.trigger_rpc_event_to_others, inv_comp, "rpc_stratagem_info", u, i, slot.id, slot.upgrade_value or 0, nv)
					end
				end
			end
			return true
		end
		return false
	end

	local function build_explosion_info(dmg, radius, ignore_self, extra_status)
		local r = clamp(tonumber(radius) or 5.0, 2.0, 18.0)
		local p = clamp(tonumber(dmg) or 350, 50, 3000)
		local info = {}
		-- 从全局常驻 EffectSettings 读取真实爆炸粒子与音效（原版 ProvinggroundsSettings 不存在 magplask）
		local es = rawget(_G, "EffectSettings")
		if type(es) == "table" then
			local src = (r >= 7.0 and type(es.artillery) == "table" and es.artillery.default)
				or (type(es.airstrike) == "table" and es.airstrike.default)
			if type(src) == "table" then
				if type(src.particle) == "string" then
					local app = rawget(_G, "Application")
					if type(app) == "table" and type(app.can_get) == "function" then
						local ok_c, yes = pcall(app.can_get, "particles", src.particle)
						if ok_c and yes then info.effect = src.particle end
					else
						info.effect = src.particle
					end
				end
				if type(src.audio) == "string" then
					info.audio = src.audio
				end
			end
		end
		info.audio = info.audio or "wep_handgrenade"
		info.blast_radius = r
		info.center_radius = math.max(1.0, r * 0.45)
		info.center_power = p
		info.blast_power = math.max(40, p * 0.65)
		info.force = info.force or 18
		info.armorpiercing = true
		info.ignore_self = ignore_self and true or false
		info.ignore_armor = false
		if type(extra_status) == "table" and #extra_status > 0 then
			info.hit_status_effects = extra_status
		end
		return info
	end

	local function safe_explosion(state, pos, dmg, radius, ignore_unit, extra_status)
		if type(state) ~= "table" or type(state.explosion_manager) ~= "table" or not pos then return false end
		if G.exp_depth >= 3 or G.frame_explosions >= 4 then return false end
		G.exp_depth = G.exp_depth + 1
		G.frame_explosions = G.frame_explosions + 1
		local ok = safe_call("explosion", function()
			local info = build_explosion_info(dmg, radius, ignore_unit ~= nil, extra_status)
			local box = Vector3Aux.box({ x = 0, y = 0, z = 0 }, pos)
			state.explosion_manager:do_explosion(ignore_unit, box, info, ignore_unit, ignore_unit)
		end)
		G.exp_depth = math.max(0, G.exp_depth - 1)
		return ok
	end

	-- 安全刷怪（阵营包在线校验 + 可选 can_get 过滤 + 非空回调对象 + perform_overlap=false + z=100 射线寻地 + 数量预算）
	local SAFE_SPAWN_CB = {
		on_entity_spawned = function() end,
		on_entity_spawn_failed = function() end,
		on_entity_spawn_inside_screen_failed = function() end,
	}

	local function is_race_pkg_online(gl, race)
		local pm = rawget(_G, "Boot") and Boot.package_manager
		if type(pm) ~= "table" or type(pm.is_package_online) ~= "function" then return true end
		local pkg = (type(gl) == "table" and type(gl.enemy_package_name) == "string") and gl.enemy_package_name
			or ("resource_packages/race_" .. tostring(race or "bugs"))
		local ok, on = pcall(pm.is_package_online, pm, pkg)
		if ok and on then return true end
		local ok2, on2 = pcall(pm.is_package_online, pm, "resource_packages/race_" .. tostring(race or "bugs"))
		return ok2 and on2 == true
	end

	local function filter_loaded_units(paths)
		local app = rawget(_G, "Application")
		local can_get = type(app) == "table" and type(app.can_get) == "function" and app.can_get or nil
		local out = {}
		for _, p in ipairs(paths or {}) do
			if not can_get then
				out[#out + 1] = p
			else
				local ok, yes = pcall(can_get, "unit", p)
				if ok and yes then
					out[#out + 1] = p
				end
			end
		end
		return out
	end

	local function count_alive_enemies(state)
		if type(state) ~= "table" or type(state.entity_manager) ~= "table" then return 0 end
		local ok, enemies = pcall(state.entity_manager.get_slave_entities, state.entity_manager, "enemy")
		if not ok or type(enemies) ~= "table" then return 0 end
		local n = 0
		for u in pairs(enemies) do
			if unit_alive(u) then n = n + 1 end
		end
		return n
	end

	local function safe_spawn_ring(state, center_pos, count, style, radius_min, radius_max, mark_split)
		if type(state) ~= "table" or state.is_server ~= true or not center_pos then return 0 end
		local sm = state.spawn_manager
		local gl = state.generated_level
		if type(sm) ~= "table" or type(sm.queue_spawn) ~= "function" or type(gl) ~= "table" then return 0 end

		if style == "boss" then
			local hp = rawget(_G, "HellBoxPlay")
			if type(hp) == "table" and type(hp.request_boss_spawn) == "function" then
				pcall(hp.request_boss_spawn, state, 1)
			end
		end

		local race = gl.enemy or "bugs"
		if not is_race_pkg_online(gl, race) then return 0 end

		-- 硬性敌军数量预算：对齐 spawn_rules 控制的 GameSettings.MAX_NUM_ALLOWED_ENEMIES
		local cur_alive = count_alive_enemies(state)
		local gs = rawget(_G, "GameSettings")
		local raw_cap = (type(gs) == "table" and type(gs.MAX_NUM_ALLOWED_ENEMIES) == "number") and gs.MAX_NUM_ALLOWED_ENEMIES or nil
		local max_cap
		if raw_cap ~= nil then
			if raw_cap < 16 then
				max_cap = math.max(0, raw_cap)
			elseif raw_cap <= 20 then
				max_cap = math.max(16, raw_cap - 4)
			else
				max_cap = math.min(150, raw_cap - 4)
			end
		else
			max_cap = 55
		end
		local room = math.max(0, max_cap - cur_alive)
		local base_want = style == "boss" and math.min(math.max(2, math.floor((tonumber(count) or 6) / 2)), 6) or (tonumber(count) or 6)
		local want = math.min(math.max(1, base_want), 20, room)
		if want <= 0 then return 0 end

		local rpool = GARRISON_POOL[race] or GARRISON_POOL.bugs
		local pool_key = (style == "boss") and "heavy" or style
		local pool = filter_loaded_units(rpool[pool_key] or rpool.mixed)
		if #pool == 0 then
			pool = filter_loaded_units(rpool.mixed)
		end
		if #pool == 0 then return 0 end

		local cb = mark_split and {
			on_entity_spawned = function(_, u)
				if u then G.split_children[u] = true end
			end,
			on_entity_spawn_failed = function() end,
			on_entity_spawn_inside_screen_failed = function() end,
		} or SAFE_SPAWN_CB

		local spawned = 0
		local rmin, rmax = radius_min or 4, radius_max or 12
		for i = 1, want do
			local angle = (i / math.max(1, want)) * 6.283185 + math.random() * 0.5
			local dist = rmin + math.random() * math.max(1, rmax - rmin)
			local ok = safe_call("spawn_ring", function()
				-- z=100 交给 SpawnManager 从上往下打射线找实地（与 ai_drill.lua / 引擎原生一致）
				local pos = Vector3(center_pos.x + math.cos(angle) * dist, center_pos.y + math.sin(angle) * dist, 100)
				local unit_path = pool[((i - 1) % #pool) + 1]
				local rot = Quaternion(Vector3(0, 0, 1), math.random() * 6.283185)
				-- 关键修复：callback_object 必须非 nil，perform_overlap=false 避免 overlap_size=nil 崩 C++
				sm:queue_spawn(unit_path, pos, rot, cb, nil, nil, false, nil, "spawn_check", false, nil, false)
			end)
			if ok then
				spawned = spawned + 1
				G.extra_spawned = (G.extra_spawned or 0) + 1
			end
		end
		return spawned
	end

	local function safe_drop_strat(state, sname, near_pos)
		if type(state) ~= "table" or state.is_server ~= true or type(sname) ~= "string" then return false end
		local real_name = STRAT_ALIAS[sname] or sname
		-- 强制校验战备 ID > 0，防止 get_item_id_by_name 返回 0 触发 StratagemComponent assert 闪退
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) == "table" and type(ls.get_item_id_by_name) == "function" then
			local ok_id, sid = pcall(ls.get_item_id_by_name, "stratagems", real_name)
			if not ok_id or type(sid) ~= "number" or sid <= 0 then
				return false
			end
		end
		local hp = rawget(_G, "HellBoxPlay")
		if type(hp) == "table" and type(hp.spawn_custom_drop) == "function" then
			local ok, res = pcall(hp.spawn_custom_drop, state, real_name, near_pos)
			if ok and res then return true end
		end
		return false
	end

	-- ============================================================ 地形、火毒、搓招、密集度与武器热修改与还原
	local function restore_status_templates()
		local st = rawget(_G, "StatusTemplateSettings")
		if type(st) ~= "table" or type(G.orig_status) ~= "table" then return end
		for name, orig in pairs(G.orig_status) do
			local tpl = st[name]
			if type(tpl) == "table" then
				for k, v in pairs(orig) do tpl[k] = v end
			end
		end
		G.orig_status = nil
	end

	local function apply_status_templates()
		restore_status_templates()
		if is_off() then return end
		local st = rawget(_G, "StatusTemplateSettings")
		if type(st) ~= "table" then return end

		local tslow = tonumber(G.param("terrain_slow", nil))
		local smult = tonumber(G.param("status_mult", nil))
		if not tslow and not smult then return end

		G.orig_status = {}
		local function save_set(name, field, new_val)
			local tpl = st[name]
			if type(tpl) == "table" and type(tpl[field]) == "number" then
				G.orig_status[name] = G.orig_status[name] or {}
				if G.orig_status[name][field] == nil then G.orig_status[name][field] = tpl[field] end
				tpl[field] = new_val
			end
		end

		if tslow ~= nil then
			for _, name in ipairs({ "difficult_water", "difficult_snow" }) do
				local tpl = st[name]
				if type(tpl) == "table" and type(tpl.amount) == "number" then
					save_set(name, "amount", clamp(tpl.amount * tslow, 0, 0.95))
				end
			end
		end
		if smult ~= nil and math.abs(smult - 1.0) > 1e-4 then
			for name, tpl in pairs(st) do
				if type(tpl) == "table" and (tpl.element == "fire" or tpl.element == "poison") then
					if type(tpl.power) == "number" then save_set(name, "power", tpl.power * smult) end
					if type(tpl.duration) == "number" and tpl.duration < 1000 then
						save_set(name, "duration", math.max(0.5, tpl.duration * smult))
					end
				end
			end
		end
	end

	-- 同步已生成潜兵的 slot.loadout_info.combo，保证 HUD 箭头与实际按键始终一致
	local function sync_active_stratagem_combos(state)
		state = state or current_game_state()
		local ls = rawget(_G, "LoadoutSettings")
		if type(state) ~= "table" or type(ls) ~= "table" or type(ls.stratagems) ~= "table" then return end
		local em = state.entity_manager
		local groups = type(em) == "table" and em.component_name_to_contexts or nil
		local inv_g = type(groups) == "table" and groups.inventory or nil
		if type(inv_g) ~= "table" then return end
		local changed = false
		for _, bucket in ipairs({ inv_g.master, inv_g.slave }) do
			if type(bucket) == "table" then
				for _, ctx in pairs(bucket) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and type(st.stratagems) == "table" then
						for _, slot in ipairs(st.stratagems) do
							if type(slot) == "table" and slot.id and type(ls.stratagems[slot.id]) == "table"
								and type(slot.loadout_info) == "table" and type(ls.stratagems[slot.id].combo) == "table" then
								slot.loadout_info.combo = ls.stratagems[slot.id].combo
								changed = true
							end
						end
					end
				end
			end
		end
		if changed and type(state.hud) == "table" and type(state.hud.destroy_all_gui_objects) == "function" then
			pcall(state.hud.destroy_all_gui_objects, state.hud)
		end
	end

	local function combo_prefix_conflict(c, used_list)
		local clen = #c
		for _, other in ipairs(used_list) do
			local olen = #other
			local m = clen < olen and clen or olen
			local same = true
			for k = 1, m do
				if c[k] ~= other[k] then
					same = false
					break
				end
			end
			if same then return true end
		end
		return false
	end

	-- 搓招打乱（保存/还原 LoadoutSettings.stratagems[i].combo，防前缀冲突、检测表重建并刷新在场潜兵 HUD）
	local function restore_strat_combos(skip_sync)
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" or type(G.orig_combos) ~= "table" then
			G.orig_combos = nil
			G.orig_combos_ref = nil
			return
		end
		if G.orig_combos_ref == nil or ls.stratagems == G.orig_combos_ref then
			for i, orig in pairs(G.orig_combos) do
				if type(ls.stratagems[i]) == "table" then
					ls.stratagems[i].combo = orig
				end
			end
		end
		G.orig_combos = nil
		G.orig_combos_ref = nil
		if not skip_sync then
			pcall(sync_active_stratagem_combos)
		end
	end

	local function apply_strat_scramble()
		restore_strat_combos(true)
		if is_off() or not G.param_on("strat_scramble") then
			pcall(sync_active_stratagem_combos)
			return
		end
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" then return end
		local dirs = { "up", "down", "left", "right" }
		local items = {}
		local fixed_list = {}
		for i, s in ipairs(ls.stratagems) do
			if type(s) == "table" and type(s.combo) == "table" then
				if #s.combo >= 3 then
					items[#items + 1] = { idx = i, len = #s.combo }
				else
					fixed_list[#fixed_list + 1] = s.combo
				end
			end
		end
		-- 按序列长度升序生成，避免短指令占满后长指令前缀冲突
		table.sort(items, function(a, b)
			if a.len ~= b.len then return a.len < b.len end
			return a.idx < b.idx
		end)
		local used_list = {}
		for _, fc in ipairs(fixed_list) do used_list[#used_list + 1] = fc end
		G.orig_combos = {}
		G.orig_combos_ref = ls.stratagems
		for _, it in ipairs(items) do
			local s = ls.stratagems[it.idx]
			G.orig_combos[it.idx] = s.combo
			local len = it.len
			local chosen = nil
			for _ = 1, 128 do
				local cand = {}
				for j = 1, len do cand[j] = dirs[math.random(1, 4)] end
				if not combo_prefix_conflict(cand, used_list) then
					chosen = cand
					break
				end
			end
			if not chosen then
				-- 兜底：长度 +1 保证必定存在无前缀冲突序列
				for _ = 1, 128 do
					local cand = {}
					for j = 1, len + 1 do cand[j] = dirs[math.random(1, 4)] end
					if not combo_prefix_conflict(cand, used_list) then
						chosen = cand
						break
					end
				end
			end
			if chosen then
				used_list[#used_list + 1] = chosen
				s.combo = chosen
			else
				used_list[#used_list + 1] = s.combo
			end
		end
		pcall(sync_active_stratagem_combos)
	end

	-- 敌军密集扎堆（通过真实敌人设置表修改 flocking_info，缩小排斥半径/推力而非归零聚拢）
	local function apply_enemy_dense_table(cfg)
		if type(cfg) ~= "table" or type(cfg.enemy_info) ~= "table" or type(cfg.flocking_info) ~= "table" then return end
		local fi = cfg.flocking_info
		if type(G.orig_flocking) ~= "table" then
			G.orig_flocking = {}
		end
		local saved = G.orig_flocking[fi]
		if not saved then
			saved = {
				separation_radius = fi.separation_radius,
				separation_factor = fi.separation_factor,
				cohesion_factor = fi.cohesion_factor,
			}
			G.orig_flocking[fi] = saved
		end
		if type(saved.separation_radius) == "number" then
			fi.separation_radius = math.max(0.35, math.min(saved.separation_radius * 0.45, 0.85))
		end
		if type(saved.separation_factor) == "number" then
			fi.separation_factor = saved.separation_factor * 0.3
		end
		if type(saved.cohesion_factor) == "number" and saved.cohesion_factor > 0 then
			fi.cohesion_factor = saved.cohesion_factor * 1.5
		end
	end

	local function restore_enemy_dense()
		if type(G.orig_flocking) ~= "table" then return end
		for fi, orig in pairs(G.orig_flocking) do
			if type(fi) == "table" then
				fi.separation_radius = orig.separation_radius
				fi.separation_factor = orig.separation_factor
				fi.cohesion_factor = orig.cohesion_factor
			end
		end
		G.orig_flocking = nil
	end

	local function apply_enemy_dense()
		restore_enemy_dense()
		if is_off() or not G.param_on("enemy_dense") then return end
		G.orig_flocking = {}
		local st = current_game_state()
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(st) == "table" and type(st.entity_manager) == "table" and type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok_e, enemies = pcall(st.entity_manager.get_slave_entities, st.entity_manager, "enemy")
			if ok_e and type(enemies) == "table" then
				for eu in pairs(enemies) do
					if unit_alive(eu) then
						local ok_s, cfg = pcall(lsm.get_settings_by_unit, lsm, eu)
						if ok_s and type(cfg) == "table" then
							apply_enemy_dense_table(cfg)
						end
					end
				end
			end
		end
	end

	-- 万物皆霰弹 & 命中补给弹匣倍率（通过真实武器设置表修改，区分原键 nil/有值，支持热重载与完整还原）
	local function restore_weapon_mods()
		if type(G.orig_weapons) ~= "table" then return end
		for wi, orig in pairs(G.orig_weapons) do
			if type(wi) == "table" then
				for fk, rec in pairs(orig) do
					if type(rec) == "table" then
						wi[fk] = rec.has and rec.v or nil
					end
				end
			end
		end
		G.orig_weapons = nil
		G.weapon_mod_gen = (G.weapon_mod_gen or 0) + 1
	end

	local function weapon_mods_active()
		if is_off() then return false, false, 1.0, 1.0 end
		local sg_on = G.param_on("shotgun_on")
		local ha_on = G.param_on("hit_ammo_on")
		local mag_m = ha_on and clamp(tonumber(G.param("hit_ammo_mag", 0.5)) or 0.5, 0.1, 5.0) or 1.0
		local rel_m = ha_on and clamp(tonumber(G.param("hit_ammo_reload", 1.0)) or 1.0, 0.25, 4.0) or 1.0
		-- 原版 hit_ammo_mode=="vanilla" 会在 FirearmComponent 内部自动 /2，自定义倍率相对原版 0.5 做补偿
		local eff_mag_m = mag_m
		if ha_on and tostring(G.param("hit_ammo_mode", "vanilla")) ~= "kill_refill" then
			eff_mag_m = mag_m * 2.0
		end
		local mag_changed = ha_on and math.abs(eff_mag_m - 1.0) > 1e-3
		local rel_changed = ha_on and math.abs(rel_m - 1.0) > 1e-3
		return sg_on or mag_changed or rel_changed, sg_on, eff_mag_m, rel_m
	end

	local function apply_weapon_mod_table(cfg)
		if type(cfg) ~= "table" or type(cfg.enemy_info) == "table" or type(cfg.weapon_info) ~= "table" then return end
		local active, sg_on, eff_mag_m, rel_m = weapon_mods_active()
		if not active then return end
		local wi = cfg.weapon_info
		local is_firearm_cfg = type(wi.firerate) == "number" and wi.firerate > 0
			and type(wi.heat_capacity) ~= "number" and type(wi.max_charge_time) ~= "number"
			and type(cfg.throwable_info) ~= "table"
		if not is_firearm_cfg then return end

		if type(G.orig_weapons) ~= "table" then G.orig_weapons = {} end
		local saved = G.orig_weapons[wi]
		if not saved then
			saved = {}
			G.orig_weapons[wi] = saved
		end
		local function save_field(fk)
			if saved[fk] == nil then
				saved[fk] = { has = (wi[fk] ~= nil), v = wi[fk] }
			end
		end

		if sg_on and type(wi.power) == "number" and wi.power > 0 then
			local pellets = clamp(math.floor((tonumber(G.param("shotgun_pellets", 5)) or 5) + 0.5), 2, 12)
			local pdmg = clamp(tonumber(G.param("shotgun_dmg", 0.35)) or 0.35, 0.1, 1.5)
			save_field("shots_per_round")
			save_field("power")
			save_field("spread_min")
			save_field("spread_max")
			if wi.power_crit ~= nil then save_field("power_crit") end
			local orig_spr = (saved.shots_per_round.has and tonumber(saved.shots_per_round.v)) or 1
			local orig_pow = tonumber(saved.power.v) or wi.power
			local orig_smin = (saved.spread_min.has and tonumber(saved.spread_min.v)) or 0
			local orig_smax = (saved.spread_max.has and tonumber(saved.spread_max.v)) or 3
			wi.shots_per_round = math.max(orig_spr, pellets)
			wi.power = math.max(5, orig_pow * pdmg)
			if saved.power_crit and saved.power_crit.has and type(saved.power_crit.v) == "number" then
				wi.power_crit = math.max(5, saved.power_crit.v * pdmg)
			end
			-- 原版 FirearmComponent 对 spread_min/spread_max 取 math.rad()，单位为角度
			wi.spread_min = math.max(orig_smin, 4.5)
			wi.spread_max = math.max(orig_smax, 12.0)
		end

		if math.abs(eff_mag_m - 1.0) > 1e-3 and type(wi.magazine_capacity) == "number" and wi.magazine_capacity > 1 then
			save_field("magazine_capacity")
			local orig_cap = tonumber(saved.magazine_capacity.v) or wi.magazine_capacity
			wi.magazine_capacity = math.max(1, math.floor(orig_cap * eff_mag_m + 0.5))
		end
		if math.abs(rel_m - 1.0) > 1e-3 then
			if type(wi.reload_duration) == "number" and wi.reload_duration > 0 then
				save_field("reload_duration")
				local orig_rel = tonumber(saved.reload_duration.v) or wi.reload_duration
				wi.reload_duration = math.max(0.2, orig_rel * rel_m)
			end
			if type(wi.reload_duration_fast) == "number" and wi.reload_duration_fast > 0 then
				save_field("reload_duration_fast")
				local orig_rel_f = tonumber(saved.reload_duration_fast.v) or wi.reload_duration_fast
				wi.reload_duration_fast = math.max(0.15, orig_rel_f * rel_m)
			end
		end
	end

	local function apply_weapon_mods()
		restore_weapon_mods()
		local active = weapon_mods_active()
		if not active then return end
		G.orig_weapons = {}
		G.weapon_mod_gen = (G.weapon_mod_gen or 0) + 1
	end

	-- ============================================================ 解析来自 data-live.txt 的命令
	local function parse_kv(cmd)
		local out, n = {}, 0
		if type(cmd) ~= "string" or cmd == "" or cmd == "reset" then return out, 0 end
		for part in cmd:gmatch("[^;]+") do
			local k, v = part:match("^([%w_]+)=(.+)$")
			if k and v then
				if BOOL_KEYS[k] then
					out[k] = (v == "1" or v == "true")
				elseif k == "cam_spin" then
					out[k] = v
				else
					local num = tonumber(v)
					out[k] = num ~= nil and num or v
				end
				n = n + 1
			end
		end
		return out, n
	end

	local real_ghost_ok
	local sync_defaults_now

	function G.apply_mech(cmd)
		local t, n = parse_kv(cmd)
		G.mech = t
		pcall(apply_enemy_dense)
		pcall(apply_weapon_mods)
		pcall(sync_defaults_now)
		G.pulse_acc = 1.0
		return n == 0 and "ok:reset" or ("ok:n=" .. tostring(n))
	end

	function G.apply_world(cmd)
		local t, n = parse_kv(cmd)
		G.world = t
		pcall(apply_status_templates)
		if n == 0 and next(G.mods) == nil and G.time_scale_dirty and _G.TIME_SCALE and _G.TIME_SCALE ~= 1 then
			_G.TIME_SCALE = 1
			G.time_scale_dirty = false
		end
		pcall(sync_defaults_now)
		G.pulse_acc = 1.0
		return n == 0 and "ok:reset" or ("ok:n=" .. tostring(n))
	end

	function G.apply_mods(cmd)
		local t, n = parse_kv(cmd)
		G.mods = t
		pcall(apply_status_templates)
		pcall(apply_enemy_dense)
		pcall(apply_strat_scramble)
		pcall(apply_weapon_mods)
		if n == 0 and next(G.world) == nil and G.time_scale_dirty and _G.TIME_SCALE and _G.TIME_SCALE ~= 1 then
			_G.TIME_SCALE = 1
			G.time_scale_dirty = false
		end
		pcall(sync_defaults_now)
		G.pulse_acc = 1.0
		return n == 0 and "ok:reset" or ("ok:n=" .. tostring(n))
	end

	-- 自由合体绑定矩阵解析：target:effect:val|target:effect:val
	function G.apply_bindings(cmd)
		G.bindings = {}
		if type(cmd) ~= "string" or cmd == "" or cmd == "reset" then
			G.pulse_acc = 1.0
			return "ok:reset"
		end
		for item in cmd:gmatch("[^|]+") do
			local tgt, eff, val = item:match("^([%w_]+):([%w_]+):(.+)$")
			if tgt and eff and val then
				local num = tonumber(val)
				G.bindings[#G.bindings + 1] = {
					target = tgt,
					effect = eff,
					val = num ~= nil and num or val,
				}
			end
		end
		G.pulse_acc = 1.0
		return #G.bindings == 0 and "ok:reset" or ("ok:n=" .. tostring(#G.bindings))
	end

	function G.apply_rules(cmd)
		G.rules = {}
		G.rule_cd = {}
		G.timer_acc = {}
		if type(cmd) ~= "string" or cmd == "" or cmd == "reset" then return "ok:reset" end
		for item in cmd:gmatch("[^|]+") do
			local parts = {}
			for seg in (item .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = seg end
			local ev, act = parts[1], parts[2]
			if ev and ev ~= "" and act and act ~= "" then
				G.rules[#G.rules + 1] = {
					event = ev,
					action = act,
					param = parts[3] or "",
					val = tonumber(parts[3]) or 0,
					dur = tonumber(parts[4]) or 0,
					chance = clamp(tonumber(parts[5]) or 100, 1, 100),
					cd = math.max(0, tonumber(parts[6]) or 0),
					cond = (parts[7] and parts[7] ~= "") and parts[7] or "always",
					cond_val = tonumber(parts[8]) or 0,
					target = (parts[9] and parts[9] ~= "") and parts[9] or "self",
				}
			end
		end
		return "ok:n=" .. tostring(#G.rules)
	end

	function G.apply_sync(code)
		G.sync_code = type(code) == "string" and code or ""
		return "ok"
	end

	function G.apply_cards(s)
		G.cards_str = type(s) == "string" and s or ""
		return "ok"
	end

	local function restore_camera_defaults()
		local cam = rawget(_G, "CameraManager")
		if type(cam) == "table" and type(G.orig_cam) == "table" then
			cam.follow_distance = G.orig_cam.follow_distance
			cam.max_follow_distance = G.orig_cam.max_follow_distance
			cam.min_follow_distance = G.orig_cam.min_follow_distance
			cam.follow_angle = G.orig_cam.follow_angle
			cam.follow_spin = G.orig_cam.follow_spin
		end
		G.orig_cam = nil
		G.spin_angle = 0
	end

	local function restore_tod_if_dirty(state)
		if not G.tod_dirty then return end
		if type(state) == "table" and type(state.world_proxy) == "table" and type(state.world_proxy.viewports) == "table" then
			local orig = G.orig_tod or "day"
			local gl = state.generated_level
			local ghost_can = G.tod_used_ghost or (type(real_ghost_ok) == "function" and type(gl) == "table" and real_ghost_ok(gl))
			local w = { dawn = 0, day = 0, dusk = 0, night = 0 }
			if orig == "ghost_town" then
				if ghost_can then w.ghost_town = 1.0 else w.night = 1.0 end
			elseif w[orig] ~= nil then
				w[orig] = 1.0
				if G.tod_used_ghost then w.ghost_town = 0 end
			else
				w.day = 1.0
				if G.tod_used_ghost then w.ghost_town = 0 end
			end
			for _, vp in pairs(state.world_proxy.viewports) do
				if type(vp) == "table" and type(vp.set_shading_environment_setting) == "function" then
					for sname, weight in pairs(w) do
						pcall(vp.set_shading_environment_setting, vp, sname, weight)
					end
				end
			end
		end
		G.tod_dirty = false
		G.tod_used_ghost = false
	end

	local function restore_weather_defaults(restore_vanilla)
		local cm = rawget(_G, "CameraManager")
		if type(cm) == "table" then
			if type(cm.remove_camera_particle) == "function" then
				pcall(cm.remove_camera_particle, cm, "hb_cmod_weather")
			end
			if restore_vanilla and (G.active_weather == "clear" or G._vanilla_weather_cleared) and type(cm.add_camera_particle) == "function" then
				local active_cp = type(cm.camera_particles) == "table" and cm.camera_particles or nil
				for id, rec in pairs(G.vanilla_weather_fx or {}) do
					if id ~= "hb_cmod_weather" and type(rec) == "table" and type(rec.fx) == "string"
						and not (active_cp and active_cp[id]) then
						pcall(cm.add_camera_particle, cm, id, rec.fx, rec.scale)
					end
				end
				G._vanilla_weather_cleared = false
			end
		end
		G.active_weather = nil
	end

	local function restore_infinite_respawns(state)
		if G.orig_infinite_respawns ~= nil and type(state) == "table" then
			state.infinite_respawns = G.orig_infinite_respawns
		end
		G.orig_infinite_respawns = nil
	end

	local function restore_managers(state)
		if type(state) == "table" then
			local pm = state.patrol_manager
			if type(pm) == "table" and type(G.orig_pm) == "table" then
				if G.orig_pm.patrol_spawn_interval ~= nil then pm.patrol_spawn_interval = G.orig_pm.patrol_spawn_interval end
				if G.orig_pm.max_num_patrols ~= nil then pm.max_num_patrols = G.orig_pm.max_num_patrols end
			end
			local em = state.encounter_manager
			if type(em) == "table" and type(G.orig_em) == "table" then
				if G.orig_em.wave_spawn_interval ~= nil then em.wave_spawn_interval = G.orig_em.wave_spawn_interval end
				if G.orig_em.remove_enemies_far_away_radius ~= nil then em.remove_enemies_far_away_radius = G.orig_em.remove_enemies_far_away_radius end
			end
		end
		G.orig_pm = nil
		G.orig_em = nil
		G.patched_mgrs = nil
	end

	-- 局内关闭 HellBox / 进入回放或试炼场时完整还原在场状态（血量上限/缩放/光照/天气/镜头/管理器/无限复活/表修改）
	local function restore_runtime_state(state)
		if G.time_scale_dirty or (not is_replaying() and _G.TIME_SCALE and _G.TIME_SCALE ~= 1) then
			_G.TIME_SCALE = 1
			G.time_scale_dirty = false
		end
		pcall(restore_camera_defaults)
		pcall(restore_tod_if_dirty, state)
		pcall(restore_managers, state)
		pcall(restore_infinite_respawns, state)
		if G.active_weather then
			pcall(restore_weather_defaults, not is_replaying())
		end
		G.hud_minimal_active = false
		if type(state) == "table" then
			-- 恢复场上已缩放单位
			local to_unscale = {}
			for u in pairs(G.scaled_units or {}) do to_unscale[#to_unscale + 1] = u end
			for _, u in ipairs(to_unscale) do
				if unit_alive(u) then safe_scale(u, 1.0) end
			end
			G.scaled_units = {}
			-- 恢复场上已改血量上限的单位（潜兵优先用 hs.health_info.health 避免覆盖 PlayerParamsMod）
			local em = state.entity_manager
			local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
			local groups = type(em) == "table" and em.component_name_to_contexts or nil
			local masters = type(groups) == "table" and type(groups.health) == "table" and groups.health.master or nil
			local ea = rawget(_G, "EntityAux")
			if type(masters) == "table" then
				local seen_u = {}
				for u, orig_hp in pairs(G.orig_max_hp or {}) do seen_u[u] = orig_hp end
				for u in pairs(G.applied_hp_mult or {}) do
					if seen_u[u] == nil then seen_u[u] = 0 end
				end
				for u, orig_hp in pairs(seen_u) do
					local ctx = masters[u]
					local hs = type(ctx) == "table" and ctx.state or nil
					if type(hs) == "table" and type(hs.max_hitpoints) == "number" then
						local is_p = type(ea) == "table" and type(ea.has_component) == "function" and ea.has_component(u, "character")
						local base_hp = (is_p and type(hs.health_info) == "table" and type(hs.health_info.health) == "number" and hs.health_info.health > 0)
							and hs.health_info.health or orig_hp
						if base_hp and base_hp > 0 then
							local ratio = hs.max_hitpoints > 0 and clamp((hs.hitpoints_real or hs.hitpoints or base_hp) / hs.max_hitpoints, 0.05, 1.0) or 1.0
							hs.max_hitpoints = base_hp
							local new_hp = math.max(1, base_hp * ratio)
							if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
								pcall(hcomp.set_protected, hcomp, hs, "hitpoints_real", new_hp)
							else
								hs.hitpoints_real = new_hp
							end
							hs.hitpoints = math.ceil(new_hp)
							hs.dirty = true
						end
					end
				end
			end
			G.orig_max_hp = {}
			G.applied_hp_mult = {}
			G.applied_hp_target = {}
		end
		pcall(restore_status_templates)
		pcall(restore_strat_combos)
		pcall(restore_enemy_dense)
		pcall(restore_weapon_mods)
	end

	-- 参数更新/reset 时立即将已切回默认值的镜头/天气/光照/管理器/无限复活还原，不等下一帧或换图
	sync_defaults_now = function()
		if is_off() then return end
		local st = current_game_state()
		if tostring(G.param("weather", "vanilla")) == "vanilla" and G.active_weather then
			pcall(restore_weather_defaults, true)
		end
		local cdist = tonumber(G.param("cam_dist", 17)) or 17
		local cang = tonumber(G.param("cam_angle", 65)) or 65
		local cspin = tostring(G.param("cam_spin", "0"))
		if cdist == 17 and cang == 65 and cspin == "0" and G.orig_cam then
			pcall(restore_camera_defaults)
		end
		if G.tod_dirty and st then
			local tw = G.compute_tod_weights(G.mission_elapsed, now_sec(), st.generated_level)
			if not tw then
				pcall(restore_tod_if_dirty, st)
			end
		end
		local pf = tonumber(G.param("patrol_freq", 1.0)) or 1.0
		local pmax = tonumber(G.param("patrol_max", 1.0)) or 1.0
		local ws = tonumber(G.param("wave_speed", 1.0)) or 1.0
		local dd = tonumber(G.param("despawn_dist", 40)) or 40
		if math.abs(pf - 1.0) < 1e-3 and math.abs(pmax - 1.0) < 1e-3 and math.abs(ws - 1.0) < 1e-3 and dd == 40
			and (G.orig_pm or G.orig_em) then
			pcall(restore_managers, st)
		end
		if not G.param_on("lives_pool_on") and G.orig_infinite_respawns ~= nil then
			pcall(restore_infinite_respawns, st)
		end
	end

	function G.reset_session(in_exit)
		G.rule_cd = {}
		G.timer_acc = {}
		G.vars = {}
		G.tags = {}
		G.safe_zone_rad = 0
		G.buff_dmg, G.buff_dmg_until = 0, 0
		G.buff_speed, G.buff_speed_until = 0, 0
		G.god_until = 0
		G.bullet_time_until = 0
		G.flash_night_until = 0
		G.dive_boom_cd_until = 0
		G.mission_elapsed = 0
		G.garrison_done = {}
		G.confuse_timer = 0
		G.spin_angle = 0
		G.patched_mgrs = nil
		G.orig_pm = nil
		G.orig_em = nil
		if G.orig_cam then
			pcall(restore_camera_defaults)
		else
			G.orig_cam = nil
		end
		G.orig_tod = nil
		G.tod_dirty = false
		G.tod_used_ghost = false
		G.real_ghost_cache = nil
		G.orig_infinite_respawns = nil
		G.vanilla_weather_fx = {}
		G._cmod_clearing_weather = false
		G._vanilla_weather_cleared = false
		G.emp_acc = 0
		G.emp_active_until = 0
		G.aggro_acc = 0
		G.recent_explosions = {}
		G.last_kill_at = 0
		G.still_time = {}
		G.last_pos = {}
		G.downed_sec = {}
		G.lava_acc = 0
		G.lava_active_until = 0
		G.lava_tick_acc = 0
		G.swap_acc = 0
		G.roulette_acc = 0
		G.limit_barrage_acc = 0
		G.starter_veh_done = false
		G.free_drone_done = false
		G.sample_count = 0
		G.lives_left = nil
		G.lives_max = nil
		G.lives_synced_solo = false
		G.hud_minimal_active = false
		G.potato_holder = nil
		G.potato_timer = 0
		G.vip_unit = nil
		G.vip_rotate_acc = 0
		G.vip_pick_seq = 0
		G.jugg_unit = nil
		G.pulse_acc = 0
		G.extra_spawned = 0
		G.err_counts = {}
		G.disabled_tags = {}
		G.last_loot_at = 0
		-- 硬约束：无条件重建所有以 Unit(lightuserdata) 为键的表，不调用 Unit.alive
		G.split_children = {}
		G.scaled_units = {}
		G.orig_max_hp = {}
		G.applied_hp_mult = {}
		G.applied_hp_target = {}
		G.kill_counts = {}
		G.hit_counts = {}
		G.eca_scale_bonus = {}
		G.blink_cd = {}
		G.cloaked_units = {}
		G.counted_kills = {}
		G.dive_boom_cd_by_unit = {}
		G.dive_hit_enemies = {}
		G.ammo_hp_cd = {}
		G.turret_projectiles = {}
		G.weapon_synced_m = {}
		G.weapon_synced_s = {}
		G.weapon_setup_arg = {}
		if not in_exit and G.hud_id and G.hud_ref and type(G.hud_ref.unregister_plugin) == "function" then
			pcall(G.hud_ref.unregister_plugin, G.hud_ref, G.hud_id)
		end
		G.hud_id, G.hud_ref = nil, nil
		if G.active_weather then
			if not in_exit then
				local cm = rawget(_G, "CameraManager")
				if type(cm) == "table" and type(cm.remove_camera_particle) == "function" then
					pcall(cm.remove_camera_particle, cm, "hb_cmod_weather")
				end
			end
			G.active_weather = nil
		end
		if G.time_scale_dirty or (not is_replaying() and _G.TIME_SCALE and _G.TIME_SCALE ~= 1) then
			_G.TIME_SCALE = 1
			G.time_scale_dirty = false
		end
		if not in_exit and not is_off() then
			pcall(apply_strat_scramble)
		end
	end

	-- ============================================================ 玩家列表 & RoleManager（VIP / 护卫 / 大魔王 / 山芋）
	local function lobby_host_peer()
		local ng = rawget(_G, "NetworkGlobal")
		if type(ng) == "table" and type(ng.lobby) == "table" and type(ng.lobby.lobby_host) == "function" then
			local ok, h = pcall(ng.lobby.lobby_host, ng.lobby)
			if ok then return h end
		end
		return nil
	end

	local function player_entries(state)
		local out = {}
		if type(state) ~= "table" then return out end
		local host_peer = lobby_host_peer()
		for idx, p in ipairs(state.players or {}) do
			local go = p.player_go
			local ok, av, owned, gname, gowner = pcall(function()
				if go and go:exists() then
					local nm = (type(go.has) == "function" and go:has("name")) and go:get("name") or nil
					local ow = type(go.owner) == "function" and go:owner() or nil
					return go:get("avatar_unit"), go:owned(), nm, ow
				end
				return nil, false, nil, nil
			end)
			if ok and av and unit_alive(av) then
				local hi = safe_hp_info(av)
				if not hi or not hi.is_dead then
					local is_host
					if host_peer ~= nil and gowner ~= nil then
						is_host = (gowner == host_peer)
					elseif state.is_server == true then
						is_host = (owned == true and idx == 1) or (owned == true and #out == 0)
					else
						is_host = (idx == 1)
					end
					local display_name = (type(gname) == "string" and gname ~= "") and gname
						or ((type(p.name) == "string" and p.name ~= "") and p.name or ("P" .. tostring(idx)))
					out[#out + 1] = {
						idx = idx,
						player = p,
						unit = av,
						owned = owned == true,
						is_host = is_host,
						is_host_slot = is_host,
						name = display_name,
					}
				end
			end
		end
		return out
	end

	local function has_remote_players(state)
		for _, e in ipairs(player_entries(state)) do
			if not e.owned then return true end
		end
		return false
	end

	local function owned_avatars(state)
		local out = {}
		for _, e in ipairs(player_entries(state)) do
			if e.owned then out[#out + 1] = e.unit end
		end
		return out
	end

	local function all_alive_avatars(state)
		local out = {}
		for _, e in ipairs(player_entries(state)) do
			out[#out + 1] = e.unit
		end
		return out
	end

	local function is_enemy_unit(u)
		local ea = rawget(_G, "EntityAux")
		return u and type(ea) == "table" and type(ea.has_component) == "function" and ea.has_component(u, "enemy")
	end

	local function is_player_unit(u)
		local ea = rawget(_G, "EntityAux")
		return u and type(ea) == "table" and type(ea.has_component) == "function" and ea.has_component(u, "character")
	end

	local function get_enemy_settings(u)
		local lsm = rawget(_G, "LuaSettingsManager")
		if not u or type(lsm) ~= "table" or type(lsm.get_settings_by_unit) ~= "function" then return nil end
		local ok, s = pcall(lsm.get_settings_by_unit, lsm, u)
		return (ok and type(s) == "table") and s or nil
	end

	local function is_boss_enemy(u)
		local s = get_enemy_settings(u)
		if type(s) == "table" and type(s.enemy_info) == "table" then
			local et = s.enemy_info.enemy_type
			local en = s.enemy_info.enemy_name
			return (et and BOSS_ENEMY_TYPES[et]) or (en and BOSS_ENEMY_TYPES[en]) or false
		end
		return false
	end

	local function is_heavy_enemy(u)
		local s = get_enemy_settings(u)
		if type(s) == "table" then
			if s.heavy == true then return true end
			local ei = s.enemy_info
			if type(ei) == "table" then
				if ei.enemy_name and HEAVY_ENEMY_NAMES[ei.enemy_name] then return true end
				if ei.enemy_type and HEAVY_ENEMY_TYPES[ei.enemy_type] then return true end
				return false
			end
		end
		local hi = safe_hp_info(u)
		local base_hp = G.orig_max_hp[u] or (hi and hi.max_hp or 0)
		return base_hp >= 800
	end

	local function det_pick_index(state, salt, n)
		if n <= 1 then return 1 end
		local seed = (type(state) == "table" and tonumber(state.mission_seed))
			or (type(state) == "table" and type(state.generated_level) == "table" and tonumber(state.generated_level.seed))
			or 1337
		local h = math.abs(math.floor(seed) * 1103515245 + math.floor(salt or 0) * 12345)
		return (h % n) + 1
	end

	local function ensure_roles(state, dt)
		local entries = player_entries(state)
		if #entries == 0 then return end

		-- VIP 选人逻辑（按真实 slot idx / host 匹配；随机使用基于 mission_seed 的确定性选人）
		if G.param_on("vip_mode") then
			local pick = tostring(G.param("vip_pick", "random"))
			local alive_vip = false
			for _, e in ipairs(entries) do
				if e.unit == G.vip_unit then alive_vip = true; break end
			end
			if pick == "host" then
				local host_e = nil
				for _, e in ipairs(entries) do if e.is_host then host_e = e; break end end
				G.vip_unit = host_e and host_e.unit or nil
				alive_vip = true
			elseif pick == "p1" or pick == "p2" or pick == "p3" or pick == "p4" then
				local want_idx = tonumber(string.sub(pick, 2))
				local slot_e = nil
				for _, e in ipairs(entries) do if e.idx == want_idx then slot_e = e; break end end
				G.vip_unit = slot_e and slot_e.unit or nil
				alive_vip = true
			elseif pick == "rotate" then
				G.vip_rotate_acc = (G.vip_rotate_acc or 0) + (dt or 0)
				if G.vip_rotate_acc >= 90 and #entries > 1 then
					G.vip_rotate_acc = 0
					alive_vip = false
				end
			elseif pick == "kill_leader" then
				local best_u, best_k = nil, -1
				for _, e in ipairs(entries) do
					local kc = G.kill_counts[e.unit] or 0
					if kc > best_k then best_k = kc; best_u = e.unit end
				end
				if best_u then G.vip_unit = best_u; alive_vip = true end
			end
			if not alive_vip then
				local cand = {}
				for _, e in ipairs(entries) do
					if e.unit ~= G.vip_unit or #entries == 1 then cand[#cand + 1] = e.unit end
				end
				G.vip_pick_seq = (G.vip_pick_seq or 0) + 1
				G.vip_unit = cand[det_pick_index(state, G.vip_pick_seq * 131, #cand)]
			end
		else
			G.vip_unit = nil
		end

		-- 玩家大魔王（Juggernaut）确定性选人
		if G.param_on("juggernaut_mode") then
			local alive_j = false
			for _, e in ipairs(entries) do
				if e.unit == G.jugg_unit then alive_j = true; break end
			end
			if not alive_j then
				G.jugg_unit = entries[det_pick_index(state, 997, #entries)].unit
			end
		else
			G.jugg_unit = nil
		end
	end

	-- 目标匹配器：判断单位 u 是否属于目标 target
	function G.matches_target(state, u, target)
		if not u then return false end
		local is_p = is_player_unit(u)
		local is_e = is_enemy_unit(u)
		if target == "all_players" then return is_p end
		if target == "vip" then return is_p and G.vip_unit ~= nil and u == G.vip_unit end
		if target == "guards" then return is_p and G.vip_unit ~= nil and u ~= G.vip_unit end
		if target == "potato" then return is_p and G.potato_holder ~= nil and u == G.potato_holder end
		if target == "juggernaut" then return is_p and G.jugg_unit ~= nil and u == G.jugg_unit end
		if target == "host" then
			if not is_p then return false end
			for _, e in ipairs(player_entries(state)) do
				if e.unit == u then return e.is_host == true end
			end
			return false
		end
		if target == "non_host" then
			if not is_p then return false end
			for _, e in ipairs(player_entries(state)) do
				if e.unit == u then return e.is_host ~= true end
			end
			return false
		end
		if target == "low_hp_player" then
			if not is_p then return false end
			local hi = safe_hp_info(u)
			return hi ~= nil and (hi.hp / hi.max_hp) < 0.4
		end
		if target == "all_enemies" then return is_e end
		if target == "heavy_enemies" then return is_e and is_heavy_enemy(u) end
		return false
	end

	-- ============================================================ BindingResolver（把基础 mods + 角色 + 自由合体矩阵统一解析为最终属性）
	function G.resolve_profile(state, u)
		local prof = {
			scale = 1.0,
			hp_mult = 1.0,
			dmg_mult = 1.0,
			dmg_taken = 1.0,
			speed_mult = 1.0,
			regen_ps = 0,
			drain_ps = 0,
			vampire_pct = 0,
			dive_boom_dmg = 0,
			corpse_boom_dmg = 0,
			thorns_pct = 0,
			cd_mult = 1.0,
			no_strat = false,
			grow_on_kill = 0,
			grow_on_hit = 0,
			berserk_low_hp = 0,
			cloak = false,
			blink_pct = 0,
		}
		if is_off() or not u then return prof end

		local is_p = is_player_unit(u)
		local is_e = is_enemy_unit(u)

		if is_p then
			-- 1) 潜兵缩放（支持直接选作用目标：all / vip / guards / host / juggernaut / potato）
			if G.param_on("p_scale_on") then
				local ptgt = tostring(G.param("p_scale_target", "all_players"))
				if ptgt == "all" or ptgt == "all_players" or G.matches_target(state, u, ptgt) then
					prof.scale = prof.scale * (tonumber(G.param("p_scale", 1.0)) or 1.0)
				end
			end

			-- 2) VIP 专属配置
			if G.param_on("vip_mode") and G.vip_unit ~= nil then
				if u == G.vip_unit then
					prof.hp_mult = prof.hp_mult * (tonumber(G.param("vip_hp_mult", 3.0)) or 3.0)
					prof.scale = prof.scale * (tonumber(G.param("vip_scale", 1.0)) or 1.0)
					prof.speed_mult = prof.speed_mult * (tonumber(G.param("vip_speed_mult", 0.85)) or 0.85)
					prof.dmg_mult = prof.dmg_mult * (tonumber(G.param("vip_dmg_mult", 1.0)) or 1.0)
					prof.regen_ps = prof.regen_ps + (tonumber(G.param("vip_regen", 0)) or 0)
					if G.param_on("vip_dive_boom") then
						prof.dive_boom_dmg = math.max(prof.dive_boom_dmg, 500)
					end
				else
					-- 非 VIP 护卫
					prof.scale = prof.scale * (tonumber(G.param("guard_scale", 1.0)) or 1.0)
					prof.hp_mult = prof.hp_mult * (tonumber(G.param("guard_hp_mult", 1.0)) or 1.0)
					prof.dmg_mult = prof.dmg_mult * (tonumber(G.param("guard_dmg_mult", 1.35)) or 1.35)
					prof.speed_mult = prof.speed_mult * (tonumber(G.param("guard_speed_mult", 1.0)) or 1.0)
				end
			end

			-- 3) 玩家大魔王（Juggernaut）
			if G.param_on("juggernaut_mode") and u == G.jugg_unit then
				prof.scale = prof.scale * (tonumber(G.param("jugg_scale", 2.0)) or 2.0)
				prof.hp_mult = prof.hp_mult * (tonumber(G.param("jugg_hp_mult", 5.0)) or 5.0)
				prof.dmg_mult = prof.dmg_mult * 1.5
				prof.vampire_pct = prof.vampire_pct + (tonumber(G.param("jugg_vampire_pct", 15)) or 15)
			end

			-- 4) 膨胀山芋：倒计时越短体型越大、移速越快
			local psec = tonumber(G.param("hot_potato_sec", 0)) or 0
			if psec > 0 and G.param_on("potato_grow") and u == G.potato_holder then
				local ratio = 1.0 - clamp((G.potato_timer or 0) / math.max(1, psec), 0, 1)
				prof.scale = prof.scale * (1.0 + ratio * 1.4)
				prof.speed_mult = prof.speed_mult * (1.0 + ratio * 0.45)
			end

			-- 5) 全局鱼跃爆炸 & ECA buff
			if G.param_on("dive_boom_on") then
				prof.dive_boom_dmg = math.max(prof.dive_boom_dmg, tonumber(G.param("dive_boom_dmg", 350)) or 350)
			end
			if (G.buff_speed or 0) > 0 then
				prof.speed_mult = prof.speed_mult * (1.0 + G.buff_speed / 100.0)
			end
		elseif is_e then
			local esc = tonumber(G.param("enemy_scale", 1.0)) or 1.0
			prof.scale = prof.scale * esc
			if G.param_on("enemy_grow_hit") then
				prof.grow_on_hit = prof.grow_on_hit + 8
			end
			local blk = tonumber(G.param("enemy_blink_pct", 0)) or 0
			if blk > 0 then prof.blink_pct = math.max(prof.blink_pct, blk) end
			-- enemy_cloak 暂不可用（原版仅 5 种天生隐身轻怪带 cloaking 组件，安全跳过）
		end

		-- 6) 叠加「自由合体矩阵（目标 × 词条）」Bindings
		for _, b in ipairs(G.bindings or {}) do
			if G.matches_target(state, u, b.target) then
				local e, v = b.effect, tonumber(b.val) or 0
				if e == "scale" then prof.scale = prof.scale * (v > 0 and v or 1.0)
				elseif e == "hp_mult" then prof.hp_mult = prof.hp_mult * (v > 0 and v or 1.0)
				elseif e == "dmg_mult" then prof.dmg_mult = prof.dmg_mult * (v >= 0 and v or 1.0)
				elseif e == "dmg_taken" then prof.dmg_taken = prof.dmg_taken * (v > 0 and v or 1.0)
				elseif e == "speed_mult" then prof.speed_mult = prof.speed_mult * (v > 0 and v or 1.0)
				elseif e == "regen_ps" then prof.regen_ps = prof.regen_ps + v
				elseif e == "drain_ps" then prof.drain_ps = prof.drain_ps + v
				elseif e == "vampire_pct" then prof.vampire_pct = prof.vampire_pct + v
				elseif e == "dive_boom" then prof.dive_boom_dmg = math.max(prof.dive_boom_dmg, v)
				elseif e == "corpse_boom" then prof.corpse_boom_dmg = math.max(prof.corpse_boom_dmg, v)
				elseif e == "thorns_pct" then prof.thorns_pct = prof.thorns_pct + v
				elseif e == "cd_mult" then prof.cd_mult = prof.cd_mult * (v > 0 and v or 1.0)
				elseif e == "no_strat" then if v >= 1 then prof.no_strat = true end
				elseif e == "grow_on_kill" then prof.grow_on_kill = prof.grow_on_kill + v
				elseif e == "grow_on_hit" then prof.grow_on_hit = prof.grow_on_hit + v
				elseif e == "berserk_low_hp" then prof.berserk_low_hp = prof.berserk_low_hp + v
				elseif e == "cloak" then if v >= 1 then prof.cloak = true end
				elseif e == "blink_pct" then prof.blink_pct = math.max(prof.blink_pct, v)
				end
			end
		end

		-- 7) 越杀越大 / 越打越大 / ECA 临时体型加成
		local kc = G.kill_counts[u] or 0
		if prof.grow_on_kill > 0 and kc > 0 then
			prof.scale = prof.scale * (1.0 + math.min(1.8, kc * prof.grow_on_kill / 100.0))
		end
		local hc_cnt = G.hit_counts[u] or 0
		if prof.grow_on_hit > 0 and hc_cnt > 0 then
			prof.scale = prof.scale * (1.0 + math.min(1.8, hc_cnt * prof.grow_on_hit / 100.0))
		end
		if G.eca_scale_bonus[u] then
			prof.scale = prof.scale * G.eca_scale_bonus[u]
		end

		-- 8) 平衡安全硬上限（防止穿模/飞出地图/溢出）
		prof.scale = clamp(prof.scale, 0.4, is_e and 3.0 or 2.6)
		prof.hp_mult = clamp(prof.hp_mult, 0.15, 10.0)
		prof.dmg_mult = clamp(prof.dmg_mult, 0.0, 6.0)
		prof.dmg_taken = clamp(prof.dmg_taken, 0.15, 5.0)
		prof.speed_mult = clamp(prof.speed_mult, 0.5, 2.0)
		prof.regen_ps = clamp(prof.regen_ps, 0, 40)
		prof.drain_ps = clamp(prof.drain_ps, 0, 25)
		prof.vampire_pct = clamp(prof.vampire_pct, 0, 50)
		prof.thorns_pct = clamp(prof.thorns_pct, 0, 200)
		prof.cd_mult = clamp(prof.cd_mult, 0.2, 3.0)
		prof.blink_pct = clamp(prof.blink_pct, 0, 60)
		return prof
	end

	-- 动态应用最大血量倍率（潜兵以 hs.health_info.health 为基准与 PlayerParamsMod 协同；敌军检测外部改写并归 1.0 清理基线）
	local function apply_unit_hp_mult(state, u, want_mult)
		if not unit_alive(u) or type(state) ~= "table" then return end
		local em = state.entity_manager
		if type(em) ~= "table" then return end
		local hcomp = type(em.components) == "table" and em.components.health or nil
		local groups = em.component_name_to_contexts
		local masters = type(groups) == "table" and type(groups.health) == "table" and groups.health.master or nil
		local ctx = type(masters) == "table" and masters[u] or nil
		local hs = type(ctx) == "table" and ctx.state or nil
		if type(hs) ~= "table" or type(hs.max_hitpoints) ~= "number" then return end

		local prev = G.applied_hp_mult[u] or 1.0
		local is_p = is_player_unit(u)
		local info_hp = (is_p and type(hs.health_info) == "table" and type(hs.health_info.health) == "number" and hs.health_info.health > 0)
			and hs.health_info.health or nil
		local orig
		local new_max
		if info_hp ~= nil then
			orig = info_hp
			new_max = math.max(10, math.floor(orig * want_mult + 0.5))
			if math.abs(hs.max_hitpoints - new_max) < 1 and math.abs(prev - want_mult) < 0.03 then
				return
			end
			G.orig_max_hp[u] = orig
		else
			local last_written = G.applied_hp_target[u]
			local ext_changed = (last_written ~= nil and math.abs(hs.max_hitpoints - last_written) >= 1)
			if ext_changed then
				-- 外部（如 EnemyParamsMod / Boss 血量倍率）重算了 max_hitpoints，更新基线避免覆盖打架
				G.orig_max_hp[u] = hs.max_hitpoints
			end
			if not ext_changed and math.abs(prev - want_mult) < 0.03 then return end
			if not G.orig_max_hp[u] then G.orig_max_hp[u] = hs.max_hitpoints end
			orig = G.orig_max_hp[u]
			new_max = math.max(10, math.floor(orig * want_mult + 0.5))
		end
		local ratio = hs.max_hitpoints > 0 and clamp((hs.hitpoints_real or hs.hitpoints or orig) / hs.max_hitpoints, 0.05, 1.0) or 1.0
		hs.max_hitpoints = new_max
		local new_hp = math.max(1, new_max * ratio)
		if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
			pcall(hcomp.set_protected, hcomp, hs, "hitpoints_real", new_hp)
		else
			hs.hitpoints_real = new_hp
		end
		hs.hitpoints = math.ceil(new_hp)
		hs.dirty = true
		if math.abs(want_mult - 1.0) < 0.02 then
			G.applied_hp_mult[u] = nil
			G.applied_hp_target[u] = nil
			G.orig_max_hp[u] = nil
		else
			G.applied_hp_mult[u] = want_mult
			G.applied_hp_target[u] = new_max
		end
	end

	-- ============================================================ 高级参数查询 & 真鬼城校验
	local function hellbox_dir()
		local appdata = os.getenv("APPDATA")
		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function file_exists(path)
		local f = io.open(path, "rb")
		if f then f:close(); return true end
		return false
	end

	local function ghost_maps_has(pkg)
		local d = hellbox_dir()
		local f = d and type(pkg) == "string" and io.open(d .. "ghost-maps.txt", "rb")
		if not f then return false end
		local text = "\n" .. (f:read("*a") or "")
		f:close()
		local at = string.find(text, "\n" .. pkg .. "=", 1, true)
		if not at then return false end
		local line = string.match(text, "^\n[^\n]*", at) or ""
		local fn, slot = string.match(line, "=(%x+)=%d+=(%d+)")
		if not fn then return true end
		local contents = string.match(text, "\ncontents=([^\r\n]*)")
		if not contents or contents == "" then return false end
		local base = contents .. fn .. ".patch_"
		for i = 0, tonumber(slot) do
			if not file_exists(base .. i) then return false end
		end
		return not file_exists(base .. (tonumber(slot) + 1))
	end

	-- 优先复用 F2 已导出的 HellBoxPlay.real_ghost_ok(gl)，无 HellBoxPlay 时退回本地同款校验；普通地图一律退回 night 防闪退
	real_ghost_ok = function(gl)
		if type(gl) ~= "table" then return false end
		if G.real_ghost_cache and G.real_ghost_cache.gl == gl then
			return G.real_ghost_cache.ok == true
		end
		local ok_res = false
		if gl.shading_environment_setting == "ghost_town" then
			ok_res = true
		else
			local hp = rawget(_G, "HellBoxPlay")
			if type(hp) == "table" and type(hp.real_ghost_ok) == "function" then
				local ok_h, yes = pcall(hp.real_ghost_ok, gl)
				ok_res = ok_h and yes == true
			else
				local env = type(gl.environment) == "table" and gl.environment.path
				local se_name = type(env) == "string" and type(gl.shading_environment) == "string" and (env .. gl.shading_environment)
				if se_name and GHOST_SE[se_name] and ghost_maps_has(gl.environment_package_name) then
					local pm = rawget(_G, "Boot") and Boot.package_manager
					if type(pm) == "table" and type(pm.is_package_online) == "function" then
						ok_res = true
						for _, name in ipairs(NO_GHOST_PKGS) do
							local ok_p, on = pcall(pm.is_package_online, pm, name)
							if not ok_p or on then
								ok_res = false
								break
							end
						end
					end
				end
			end
		end
		G.real_ghost_cache = { gl = gl, ok = ok_res }
		return ok_res
	end

	function G.boss_needed()
		if G.param_on("boss_on") or G.param_on("boss_rush") then return true end
		if tostring(G.param("garrison_mode", "off")) ~= "off" and tostring(G.param("garrison_style", "mixed")) == "boss" then
			return true
		end
		if G.param_on("vip_mode") and tostring(G.param("vip_on_death", "penalize")) == "boss" then
			return true
		end
		for _, r in ipairs(G.rules or {}) do
			if r.action == "spawn_boss" then return true end
		end
		return false
	end

	function G.boss_params()
		if not G.param_on("boss_on") then return nil end
		return {
			trigger = tostring(G.param("boss_trigger", "kills")),
			kills = math.max(10, tonumber(G.param("boss_kills", 200)) or 200),
			interval = math.max(20, tonumber(G.param("boss_interval", 180)) or 180),
			min_diff = math.max(1, tonumber(G.param("boss_min_diff", 12)) or 12),
			race = tostring(G.param("boss_race", "match")),
			max = clamp(tonumber(G.param("boss_max", 1)) or 1, 1, 3),
			hp = clamp(tonumber(G.param("boss_hp", 1.0)) or 1.0, 0.1, 5.0),
			rush = G.param_on("boss_rush"),
		}
	end

	function G.ff_mult()
		return clamp(tonumber(G.param("ff_mult", 1.0)) or 1.0, 0, 10)
	end

	function G.boots_dmg_mult()
		if G.param_on("boots_on") then
			return clamp(tonumber(G.param("boots_dmg_taken", 1.5)) or 1.5, 0.1, 5.0)
		end
		return 1.5
	end

	function G.boots_stamina_on()
		return G.param("boots_stamina", true) ~= false
	end

	function G.compute_time_scale(elapsed, now)
		if is_off() then return 1.0 end
		now = now or now_sec()
		if (G.bullet_time_until or 0) > now then return 0.35 end
		local base = tonumber(G.param("time_scale", 1.0)) or 1.0
		local mode = tostring(G.param("time_mode", "fixed"))
		local s = base
		if mode == "ramp" then
			s = base + math.min(0.8, (elapsed or 0) / 300.0 * 0.8)
		elseif mode == "wave" then
			s = base * (1.0 + 0.35 * math.sin((elapsed or 0) * 6.283185 / 30.0))
		end
		return clamp(s, 0.25, 2.0)
	end

	function G.compute_tod_weights(elapsed, now, gl)
		if is_off() then return nil end
		now = now or now_sec()
		local ghost_ok = gl ~= nil and real_ghost_ok(gl) or false
		if ghost_ok and type(gl) == "table" and gl.shading_environment_setting == "ghost_town" then
			G.tod_used_ghost = true
		end
		local function dark_weights()
			if ghost_ok then
				return { ghost_town = 1.0, dawn = 0, day = 0, dusk = 0, night = 0 }
			end
			return { dawn = 0, day = 0, dusk = 0, night = 1.0 }
		end
		if (G.flash_night_until or 0) > now then
			return dark_weights()
		end
		local env_m = tostring(G.param("env_mode", "vanilla"))
		local bo = tonumber(G.param("blackout_interval", 0)) or 0
		if bo <= 0 and env_m == "blackout" then
			bo = 60
		end
		local bo_def = (env_m == "blackout") and 20 or 15
		local bo_dur = math.max(3, tonumber(G.param("blackout_duration", bo_def)) or bo_def)
		if bo > 0 and ((elapsed or 0) % (bo + bo_dur)) >= bo then
			return dark_weights()
		end
		local mode = tostring(G.param("tod_mode", "vanilla"))
		if mode == "vanilla" and env_m == "ghost_town" then
			mode = "ghost_town"
		end
		if mode == "vanilla" then return nil end
		if mode == "cycle" then
			local period = math.max(20, tonumber(G.param("tod_cycle_sec", 120)) or 120)
			local phase = ((elapsed or 0) % period) / period * #TOD_CYCLE
			local i1 = math.floor(phase) % #TOD_CYCLE + 1
			local i2 = (i1 % #TOD_CYCLE) + 1
			local frac = phase - math.floor(phase)
			local w = { dawn = 0, day = 0, dusk = 0, night = 0 }
			w[TOD_CYCLE[i1]] = 1.0 - frac
			w[TOD_CYCLE[i2]] = frac
			if ghost_ok and G.tod_used_ghost then w.ghost_town = 0 end
			return w
		end
		if mode == "ghost_town" then
			return dark_weights()
		end
		local w = { dawn = 0, day = 0, dusk = 0, night = 0 }
		if w[mode] ~= nil then
			w[mode] = 1.0
		else
			return nil
		end
		if ghost_ok and G.tod_used_ghost then w.ghost_town = 0 end
		return w
	end

	function G.overlay_events(events, env, cond)
		if is_off() then return events, env, cond end
		local evs = {}
		for k, v in pairs(events or {}) do evs[k] = v end
		local hp = rawget(_G, "HellBoxPlay")
		local h8p = rawget(_G, "HellBox8P")
		local boss_ok = (type(h8p) == "table" and h8p.on == true)
			or (type(hp) ~= "table" or hp.role == nil or hp.role == "none")
		if G.boss_needed() and boss_ok then evs.boss_invasion = true end
		-- kill_refill 模式由 custom_modifiers 自行回弹，不注入原版减半弹匣+双倍换弹惩罚
		if G.param_on("hit_ammo_on") and tostring(G.param("hit_ammo_mode", "vanilla")) ~= "kill_refill" then
			evs.get_ammo_from_hits_double_reload_time = true
		end
		-- 标准精确打击（弱点×2、非弱点0）与标准 EMP（55s/15s）走 hellbox_play 原版同步链路，非默认数值由 custom_modifiers 独立驱动
		if G.param_on("marksman_on") then
			local mc = tonumber(G.param("marksman_crit", 2.0)) or 2.0
			local mb = tonumber(G.param("marksman_body", 0.0)) or 0.0
			if math.abs(mc - 2.0) < 0.01 and math.abs(mb - 0.0) < 0.01 then
				evs.marksman = true
			end
		end
		if G.param_on("emp_on") then
			local ei = tonumber(G.param("emp_interval", 55)) or 55
			local ed = tonumber(G.param("emp_duration", 15)) or 15
			if ei == 55 and ed == 15 then
				evs.emp = true
			end
		end
		if G.param_on("boots_on") then evs.super_boots = true end
		if G.param_on("wga_on") then evs.what_goes_around = true end
		if G.param_on("sidearm_saber") or G.param("sidearm", "vanilla") == "saber" then evs.sidearm_saber = true end
		if G.param_on("drop_on") then evs.drop = true end
		if G.param_on("reload_surprise") then cond = "reload_surprise" end
		if G.param("env_mode", "vanilla") == "ghost_town" or G.param("tod_mode", "vanilla") == "ghost_town" then
			env = "ghost_town"
		end
		return evs, env, cond
	end

	local function swap_two_players(state)
		-- 原版客户端对各自角色位置权威，仅对本机可控制角色（如单机多手柄同屏）安全互换
		local avs = owned_avatars(state)
		if #avs < 2 then return end
		local i = math.random(1, #avs)
		local j = ((i % #avs) + 1)
		safe_call("swap_pos", function()
			local p1 = Unit.world_position(avs[i], 0)
			local p2 = Unit.world_position(avs[j], 0)
			local m1 = Unit.mover and Unit.mover(avs[i])
			local m2 = Unit.mover and Unit.mover(avs[j])
			if m1 and m2 and Mover and Mover.set_position then
				Mover.set_position(m1, p2)
				Mover.set_position(m2, p1)
			end
			Unit.set_local_position(avs[i], 0, p2)
			Unit.set_local_position(avs[j], 0, p1)
		end)
	end

	local function apply_confuse_to_owned(state, tpl_name, targets)
		local list = (type(targets) == "table" and #targets > 0) and targets or owned_avatars(state)
		for _, u in ipairs(list) do
			if is_player_unit(u) and unit_owned(u) then
				safe_status(u, tpl_name)
			end
		end
	end

	local function trigger_random_weapon_unit(u)
		if not unit_alive(u) or not unit_owned(u) then return false end
		local ea = rawget(_G, "EntityAux")
		local pgc = rawget(_G, "ProvinggroundsConditions")
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(ea) ~= "table" or type(pgc) ~= "table" or type(lsm) ~= "table" then return false end
		if type(pgc.get_random_upgraded_primary_weapon_by_filter) ~= "function" then return false end
		local ok = safe_call("random_weapon", function()
			local inv = ea.state_master and ea.state_master(u, "inventory") or ea.state(u, "inventory")
			if type(inv) ~= "table" then return end
			local cur_w = inv.primary_weapon or inv.current_weapon
			local cur_path = (cur_w and unit_alive(cur_w) and Unit.get_data) and Unit.get_data(cur_w, "settings_path") or nil
			local upgrades = type(inv.item_upgrades) == "table" and inv.item_upgrades or {}
			local item, upg = pgc.get_random_upgraded_primary_weapon_by_filter({
				specialistweapon = "specialistweapon",
				melee = "melee",
				support = "support",
				laserrifle = "laserrifle",
				arcrifle = "arcrifle",
			}, upgrades, cur_path)
			if type(item) ~= "table" or type(item.unit_path) ~= "string" then return end
			local mod_s = lsm:get_modified_settings(item.unit_path, upg or 0)
			local cap = (type(mod_s) == "table" and type(mod_s.weapon_info) == "table" and tonumber(mod_s.weapon_info.magazine_capacity)) or 30
			queue_cmd(u, "inventory", "set_weapon", {
				weapon_slot = "primary_weapon",
				weapon_path = item.unit_path,
				num_mags = 1,
				num_rounds = cap,
				upgrade_value = upg or 0,
				infinite_mags = false,
				ignore_set_ammo = false,
			})
		end)
		return ok
	end

	-- ============================================================ ECA v3 条件评估器 & 动作执行器（27 种动作）
	function G.has_tag(tag_id, now)
		local tid = math.max(1, tonumber(tag_id) or 1)
		local exp = G.tags[tid]
		if exp == nil then return false end
		if exp == 0 then return true end
		return exp > (now or now_sec())
	end

	function G.eval_cond(rule, state, ctx, now)
		local c = rule.cond or "always"
		local cv = tonumber(rule.cond_val) or 0
		if c == "always" then return true end
		local ctx_player = (type(ctx) == "table" and ctx.unit and is_player_unit(ctx.unit) and unit_alive(ctx.unit)) and ctx.unit or nil
		if c == "var_ge" then
			return (G.vars[0] or 0) >= cv
		elseif c == "has_tag" then
			return G.has_tag(cv, now)
		elseif c == "is_vip" then
			local u = ctx_player or owned_avatars(state)[1]
			return u ~= nil and G.vip_unit ~= nil and u == G.vip_unit
		elseif c == "vip_hp_below" then
			if not G.vip_unit or not unit_alive(G.vip_unit) then return false end
			local hi = safe_hp_info(G.vip_unit)
			return hi ~= nil and (hi.hp * 100 / hi.max_hp) < cv
		elseif c == "night_only" then
			local gl = type(state) == "table" and state.generated_level or nil
			local tw = G.compute_tod_weights(G.mission_elapsed, now, gl)
			if tw and ((tw.night or 0) >= 0.5 or (tw.ghost_town or 0) >= 0.5) then return true end
			return type(gl) == "table" and (gl.time_of_day == "night" or gl.time_of_day == "ghost_town")
		elseif c == "hp_below" then
			local u = ctx_player or owned_avatars(state)[1]
			local hi = safe_hp_info(u)
			return hi ~= nil and (hi.hp * 100 / hi.max_hp) < cv
		elseif c == "dist_teammate_gt" then
			local avs = all_alive_avatars(state)
			if #avs < 2 then return false end
			local ref = ctx_player or owned_avatars(state)[1] or avs[1]
			local ok, far = pcall(function()
				local p1 = Unit.world_position(ref, 0)
				local min_d = 9999
				for _, other in ipairs(avs) do
					if other ~= ref then
						min_d = math.min(min_d, Vector3.distance(p1, Unit.world_position(other, 0)))
					end
				end
				return min_d < 9999 and min_d > cv
			end)
			return ok and far
		elseif c == "dist_extract_gt" then
			local ref = ctx_player or owned_avatars(state)[1]
			if not ref or type(state) ~= "table" or type(state.mission_manager) ~= "table" then return false end
			for _, obj in ipairs(state.mission_manager.objectives or {}) do
				if obj.name == "mission_objective_extract" and type(obj.position) == "table" and obj.position[1] then
					local ok, far = pcall(function()
						return Vector3.distance(Unit.world_position(ref, 0), Vector3Aux.unbox(obj.position[1])) > cv
					end)
					return ok and far
				end
			end
			return false
		end
		return true
	end

	local function resolve_eca_targets(state, target, ctx)
		if target == "vip" then
			return (G.vip_unit and unit_alive(G.vip_unit)) and { G.vip_unit } or {}
		elseif target == "guards" then
			local out = {}
			for _, u in ipairs(all_alive_avatars(state)) do
				if u ~= G.vip_unit then out[#out + 1] = u end
			end
			return out
		elseif target == "juggernaut" then
			return (G.jugg_unit and unit_alive(G.jugg_unit)) and { G.jugg_unit } or {}
		elseif target == "potato" then
			return (G.potato_holder and unit_alive(G.potato_holder)) and { G.potato_holder } or {}
		elseif target == "all_players" then
			return all_alive_avatars(state)
		elseif target == "random_player" then
			local avs = all_alive_avatars(state)
			if #avs > 1 then return { avs[math.random(1, #avs)] } end
			return avs
		elseif target == "near_enemies" then
			local out = {}
			local ref = (type(ctx) == "table" and ctx.unit and is_player_unit(ctx.unit) and unit_alive(ctx.unit)) and ctx.unit or owned_avatars(state)[1]
			local ok_c, center = ref and pcall(Unit.world_position, ref, 0) or false, nil
			if ok_c and center and type(state) == "table" and type(state.entity_manager) == "table" then
				local enemies = state.entity_manager:get_slave_entities("enemy") or {}
				for eu in pairs(enemies) do
					if unit_alive(eu) then
						local ok, ep = pcall(Unit.world_position, eu, 0)
						if ok and ep and Vector3.distance(center, ep) <= 18 then out[#out + 1] = eu end
					end
				end
			end
			return out
		elseif target == "boss" then
			local out = {}
			if type(state) == "table" and type(state.entity_manager) == "table" then
				local enemies = state.entity_manager:get_slave_entities("enemy") or {}
				for eu in pairs(enemies) do
					if unit_alive(eu) and is_boss_enemy(eu) then out[#out + 1] = eu end
				end
			end
			return out
		end
		if type(ctx) == "table" and ctx.unit and is_player_unit(ctx.unit) and unit_alive(ctx.unit) then
			return { ctx.unit }
		end
		return owned_avatars(state)
	end

	local function first_target_pos(state, targets)
		for _, u in ipairs(targets or {}) do
			if unit_alive(u) then
				local ok, p = pcall(Unit.world_position, u, 0)
				if ok and p then return p end
			end
		end
		local avs = all_alive_avatars(state)
		if #avs > 0 then
			local ok, p = pcall(Unit.world_position, avs[math.random(1, #avs)], 0)
			if ok and p then return p end
		end
		return nil
	end

	local function exec_action(rule, state, ctx)
		if G.frame_actions >= 24 then return end
		G.frame_actions = G.frame_actions + 1

		local act, val, dur = rule.action, rule.val, rule.dur
		local now = now_sec()
		local targets = resolve_eca_targets(state, rule.target or "self", ctx)
		local is_srv = type(state) == "table" and state.is_server == true

		if act == "heal_pct" then
			for _, u in ipairs(targets) do
				local hi = safe_hp_info(u)
				local max_hp = hi and hi.max_hp or 100
				safe_heal(u, math.max(1, max_hp * math.max(1, val) / 100.0))
			end
		elseif act == "heal_vip" then
			if G.vip_unit and unit_alive(G.vip_unit) then
				local hi = safe_hp_info(G.vip_unit)
				local max_hp = hi and hi.max_hp or 100
				safe_heal(G.vip_unit, math.max(1, max_hp * math.max(1, val) / 100.0))
			end
		elseif act == "refill_mag" then
			local ea = rawget(_G, "EntityAux")
			for _, u in ipairs(targets) do
				if unit_alive(u) and unit_owned(u) and type(ea) == "table" then
					local ok_i, inv = pcall(ea.state, u, "inventory")
					if ok_i and type(inv) == "table" and inv.current_weapon then
						safe_refill_weapon(inv.current_weapon, 0)
					end
				end
			end
		elseif act == "refill_ammo" then
			local pct = tonumber(val) or 100
			if pct <= 0 or pct >= 100 then
				for _, u in ipairs(targets) do safe_resupply(u) end
			else
				local ea = rawget(_G, "EntityAux")
				for _, u in ipairs(targets) do
					if unit_alive(u) and unit_owned(u) and type(ea) == "table" then
						local ok_i, inv = pcall(ea.state, u, "inventory")
						if ok_i and type(inv) == "table" then
							if inv.primary_weapon then safe_refill_weapon(inv.primary_weapon, pct) end
							if inv.sidearm_weapon then safe_refill_weapon(inv.sidearm_weapon, pct) end
							if inv.support_weapon then safe_refill_weapon(inv.support_weapon, pct) end
						end
					end
				end
			end
		elseif act == "reduce_cd" then
			for _, u in ipairs(targets) do safe_reduce_cd(state, u, math.max(1, val)) end
		elseif act == "dmg_buff" then
			if dur > 0 then
				G.buff_dmg = math.min(500, math.max(G.buff_dmg, val))
				G.buff_dmg_until = math.max(G.buff_dmg_until, now + dur)
			else
				G.buff_dmg = math.min(500, G.buff_dmg + val)
				G.buff_dmg_until = 0
			end
		elseif act == "speed_buff" then
			if dur > 0 then
				G.buff_speed = math.min(100, math.max(G.buff_speed, val))
				G.buff_speed_until = math.max(G.buff_speed_until, now + dur)
			else
				G.buff_speed = math.min(100, G.buff_speed + val)
				G.buff_speed_until = 0
			end
		elseif act == "god_brief" then
			G.god_until = math.max(G.god_until, now + math.max(1, val))
		elseif act == "bullet_time" then
			G.bullet_time_until = math.max(G.bullet_time_until, now + math.max(1, val))
		elseif act == "confuse_brief" then
			local st_t = ensure_custom_status_templates()
			local base = type(st_t) == "table" and (st_t.confuse_short or st_t.confuse)
			if type(base) == "table" then
				st_t.hb_confuse_brief = {
					status_name = base.status_name,
					duration = math.max(1, val > 0 and val or 4),
					element = base.element,
					controls = base.controls,
				}
				apply_confuse_to_owned(state, "hb_confuse_brief", targets)
			end
		elseif act == "ambush_here" then
			if is_srv then
				local pos = first_target_pos(state, targets)
				if pos then safe_spawn_ring(state, pos, math.max(1, val), "rush", 6, 13) end
			end
		elseif act == "flash_night" then
			G.flash_night_until = math.max(G.flash_night_until, now + math.max(2, val))
		elseif act == "add_var" then
			G.vars[0] = (G.vars[0] or 0) + math.max(1, val)
		elseif act == "set_tag" then
			local tid = math.max(1, val)
			G.tags[tid] = dur > 0 and (now + dur) or 0
		elseif act == "clear_tag" then
			G.tags[math.max(1, val)] = nil
		elseif act == "shrink_zone" then
			local step = math.max(5, val)
			G.safe_zone_rad = G.safe_zone_rad == 0 and 120 or math.max(18, G.safe_zone_rad - step)
		elseif act == "scale_target" then
			local mult = clamp((val > 0 and val or 150) / 100.0, 0.4, 2.8)
			for _, u in ipairs(targets) do
				G.eca_scale_bonus[u] = mult
				safe_scale(u, mult)
			end
		elseif act == "transfer_vip" then
			local avs = all_alive_avatars(state)
			if #avs > 1 then
				local cand = {}
				for _, u in ipairs(avs) do if u ~= G.vip_unit then cand[#cand + 1] = u end end
				if #cand > 0 then
					G.vip_pick_seq = (G.vip_pick_seq or 0) + 1
					G.vip_unit = cand[det_pick_index(state, G.vip_pick_seq * 131, #cand)]
				end
			end
		elseif act == "gravity_push" then
			for _, u in ipairs(targets) do
				if is_srv or unit_owned(u) then
					local ok, pos = pcall(Unit.world_position, u, 0)
					if ok and pos then
						local ign = is_enemy_unit(u) and nil or u
						safe_explosion(state, pos, math.max(80, val), 8.0, ign, { "flashbang_stun" })
					end
				end
			end
		elseif act == "spawn_mines" then
			if is_srv then
				safe_drop_strat(state, "stratagem_minedrop", first_target_pos(state, targets))
			end
		elseif act == "orbital_rain" then
			if is_srv then
				local pos = first_target_pos(state, targets)
				for i = 1, math.min(3, math.max(1, val)) do
					safe_drop_strat(state, "stratagem_artillery", pos)
				end
			end
		elseif act == "roll_pool" then
			local pool_id = math.floor(tonumber(val) or 0)
			local roll
			if pool_id == 2 then
				-- 增益池
				roll = ({ 1, 2, 3 })[math.random(1, 3)]
			elseif pool_id == 3 then
				-- 整蛊池
				roll = ({ 4, 5, 6 })[math.random(1, 3)]
			else
				roll = math.random(1, 6)
			end
			if roll == 1 then
				G.buff_dmg = math.min(500, G.buff_dmg + 50); G.buff_dmg_until = now + 10
			elseif roll == 2 then
				G.bullet_time_until = now + 3
			elseif roll == 3 then
				exec_action({ action = "drop_strat", param = "stratagem_resupply", val = 0, dur = 0, target = rule.target or "self" }, state, ctx)
			elseif roll == 4 then
				exec_action({ action = "confuse_brief", val = 4, dur = 4, target = rule.target or "self" }, state, ctx)
			elseif roll == 5 then
				exec_action({ action = "dive_boom", val = 450, dur = 0, target = rule.target or "self" }, state, ctx)
			else
				exec_action({ action = "scale_target", val = 180, dur = 0, target = rule.target or "self" }, state, ctx)
			end
		elseif act == "swap_pos" then
			swap_two_players(state)
		elseif act == "dive_boom" then
			for _, u in ipairs(targets) do
				if is_srv or unit_owned(u) then
					local ok, pos = pcall(Unit.world_position, u, 0)
					if ok and pos then safe_explosion(state, pos, math.max(100, val), 6.0, is_enemy_unit(u) and nil or u) end
				end
			end
		elseif act == "drop_strat" then
			if is_srv then
				local sname = type(rule.param) == "string" and rule.param ~= "" and rule.param or "stratagem_resupply"
				safe_drop_strat(state, sname, first_target_pos(state, targets))
			end
		elseif act == "spawn_boss" then
			if is_srv then
				local hp = rawget(_G, "HellBoxPlay")
				if type(hp) == "table" and type(hp.request_boss_spawn) == "function" then
					pcall(hp.request_boss_spawn, state, math.max(1, val))
				end
			end
		elseif act == "random_weapon" then
			local hp = rawget(_G, "HellBoxPlay")
			local has_hp_rw = type(hp) == "table" and type(hp.trigger_random_weapon) == "function"
			for _, u in ipairs(targets) do
				if is_player_unit(u) and unit_owned(u) then
					local done = false
					if has_hp_rw then
						local ok_rw, res_rw = pcall(hp.trigger_random_weapon, state, u)
						done = ok_rw and res_rw == true
					end
					if not done then
						trigger_random_weapon_unit(u)
					end
				end
			end
		end
	end

	function G.fire_event(ev_name, ctx)
		if is_off() or #G.rules == 0 then return 0 end
		local state = (type(ctx) == "table" and ctx.state) or current_game_state()
		local now = now_sec()
		local fired = 0
		for idx, r in ipairs(G.rules) do
			if r.event == ev_name then
				local last = G.rule_cd[idx] or -9999
				if now - last >= r.cd and G.eval_cond(r, state, ctx, now) then
					if r.chance >= 100 or math.random(1, 100) <= r.chance then
						G.rule_cd[idx] = now
						fired = fired + 1
						safe_call("eca_rule_" .. idx, exec_action, r, state, ctx)
					end
				end
			end
		end
		return fired
	end

	function G.dmg_mult()
		if is_off() then return 1.0 end
		if G.buff_dmg_until > 0 and now_sec() > G.buff_dmg_until then
			G.buff_dmg, G.buff_dmg_until = 0, 0
		end
		return 1.0 + (G.buff_dmg or 0) / 100.0
	end

	function G.is_brief_god()
		return not is_off() and (G.god_until or 0) > now_sec()
	end

	-- ============================================================ 局内实时 HUD 状态栏（安全字体恢复，绝不崩溃）
	local function draw_status_hud(state, hd_gui, dt)
		if is_off() or not state or not hd_gui then return end
		local lines = {}
		if G.param_on("vip_mode") and G.param("vip_hud_mark", true) ~= false and G.vip_unit and unit_alive(G.vip_unit) then
			local hi = safe_hp_info(G.vip_unit)
			local pct = hi and math.floor(clamp(hi.hp * 100 / hi.max_hp, 0, 100)) or 100
			local vname = "VIP"
			for _, e in ipairs(player_entries(state)) do
				if e.unit == G.vip_unit then vname = e.name; break end
			end
			lines[#lines + 1] = { string.format("[VIP] %s  HP:%d%%", vname, pct), Color(255, 255, 220, 90) }
		end
		if G.param_on("juggernaut_mode") and G.jugg_unit and unit_alive(G.jugg_unit) then
			local hi = safe_hp_info(G.jugg_unit)
			local pct = hi and math.floor(clamp(hi.hp * 100 / hi.max_hp, 0, 100)) or 100
			lines[#lines + 1] = { string.format("[JUGGERNAUT] HP:%d%%", pct), Color(255, 255, 130, 100) }
		end
		if G.param_on("lives_pool_on") and G.lives_left ~= nil then
			lines[#lines + 1] = { string.format("LIVES POOL: %d / %d", G.lives_left, G.lives_max or 0), Color(255, 150, 230, 255) }
		end
		if (tonumber(G.param("hot_potato_sec", 0)) or 0) > 0 and G.potato_holder and unit_alive(G.potato_holder) then
			local pname = "PLAYER"
			for _, e in ipairs(player_entries(state)) do
				if e.unit == G.potato_holder then pname = e.name; break end
			end
			lines[#lines + 1] = { string.format("[HOT POTATO] %s  %.1fs!", pname, math.max(0, G.potato_timer or 0)), Color(255, 255, 100, 80) }
		end
		local now = now_sec()
		if G.param_on("emp_on") and (G.emp_active_until or 0) > now then
			lines[#lines + 1] = { string.format("[EMP JAMMING] %.1fs", G.emp_active_until - now), Color(255, 110, 210, 255) }
		end
		if (G.lava_active_until or 0) > now then
			lines[#lines + 1] = { string.format("[FLOOR IS LAVA] %.1fs - DIVE / JUMP!", G.lava_active_until - now), Color(255, 255, 90, 60) }
		end
		local lim_min = tonumber(G.param("mission_limit_min", 0)) or 0
		if lim_min > 0 then
			local rem = math.max(0, lim_min * 60 - (G.mission_elapsed or 0))
			local col = rem <= 30 and Color(255, 255, 80, 80) or Color(255, 240, 220, 160)
			lines[#lines + 1] = { string.format("MISSION TIMER: %02d:%02d", math.floor(rem / 60), math.floor(rem % 60)), col }
		end
		if (G.safe_zone_rad or 0) > 0 then
			lines[#lines + 1] = { string.format("SAFE ZONE RADIUS: %dm", math.floor(G.safe_zone_rad)), Color(255, 130, 220, 255) }
		end
		if #lines == 0 then return end

		local prev_font = hd_gui.current_font
		hd_gui:move(Vector3.zero())
		hd_gui:set_ignore_position_scale(false)
		pcall(hd_gui.set_current_font, hd_gui, "body")
		local scale_user = hd_gui.ui_scale_user or 1
		-- Bitsquid 坐标系 y=0 在屏幕底部，放在左下角玩家 HUD 上方（160px 起向上排）
		for i, item in ipairs(lines) do
			local y = (160 + (i - 1) * 24) / scale_user
			pcall(hd_gui.text, hd_gui, item[1], Vector3(26, y, 2), item[2])
		end
		if prev_font and hd_gui.current_font ~= prev_font then
			hd_gui.current_font = prev_font
		end
	end

	local function weather_fx_allowed(state, want_weather, fx)
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.can_get) == "function" then
			local ok, yes = pcall(app.can_get, "particles", fx)
			return ok and yes == true
		end
		local gl = type(state) == "table" and state.generated_level or nil
		local epath = type(gl) == "table" and type(gl.environment) == "table" and tostring(gl.environment.path or "") or ""
		local env_key = epath:match("^(env_[%w_]+)")
		local ok_map = WEATHER_ENV_OK[want_weather]
		if env_key and type(ok_map) == "table" then
			return ok_map[env_key] == true
		end
		return false
	end

	local function refill_vehicle_weapons(vu)
		if not unit_alive(vu) or not unit_owned(vu) then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return end
		if ea.has_component(vu, "exosuit_inventory") then
			queue_cmd(vu, "exosuit_inventory", "set_full_ammo", nil)
		end
		local seen = {}
		local function refill_w(wu)
			if not wu or seen[wu] or not unit_alive(wu) or not unit_owned(wu) then return end
			seen[wu] = true
			local cname = nil
			if ea.has_component(wu, "firearm") then cname = "firearm"
			elseif ea.has_component(wu, "flameweapon") then cname = "flameweapon" end
			if not cname then return end
			local ws = ea.state_master and ea.state_master(wu, cname) or ea.state(wu, cname)
			if type(ws) ~= "table" then return end
			local cap = tonumber(ws.magazine_capacity) or (type(ws.weapon_info) == "table" and tonumber(ws.weapon_info.magazine_capacity))
			local max_m = tonumber(ws.magazines_max) or (type(ws.weapon_info) == "table" and tonumber(ws.weapon_info.magazines_max))
			if cap and cap > 0 then
				queue_cmd(wu, cname, "set_ammo", {
					num_rounds = cap,
					num_mags = (max_m and max_m > 0) and max_m or nil,
					infinite_mags = ws.infinite_mags,
				})
			end
		end
		refill_w(vu)
		if ea.has_component(vu, "seat") then
			local sst = ea.state(vu, "seat")
			if type(sst) == "table" and type(sst.seat_weapon_units) == "table" then
				for _, wu in pairs(sst.seat_weapon_units) do
					if type(wu) == "table" then
						for _, sub in pairs(wu) do refill_w(sub) end
					else
						refill_w(wu)
					end
				end
			end
		end
	end

	-- ============================================================ 世界、角色、生存与光环每帧驱动
	local function update_world_systems(state, dt, now)
		-- 0. 绑定局内 HUD 状态条 + 初始化共享命数池（单人同步 extra_lives）
		if not G.hud_id and type(state.hud) == "table" and type(state.hud.register_plugin) == "function" then
			local ok_reg, hid = pcall(state.hud.register_plugin, state.hud, function(hd_gui, hdt)
				safe_call("hud_draw", draw_status_hud, state, hd_gui, hdt)
			end)
			if ok_reg and hid then G.hud_id, G.hud_ref = hid, state.hud end
		end
		if G.param_on("lives_pool_on") then
			if G.lives_left == nil then
				local init_l = math.max(0, tonumber(G.param("lives_pool", 4)) or 4)
				G.lives_left, G.lives_max = init_l, init_l
				G.lives_synced_solo = false
			end
			if not G.lives_synced_solo and type(state.get_active_players) == "function" then
				local ok_ap, act = pcall(state.get_active_players, state)
				if ok_ap and type(act) == "table" and #act == 1 and type(state.set_extra_lives) == "function" then
					for _, p in ipairs(state.players or {}) do
						if p.player_go and p.player_go:exists() and p.extra_lives_protected then
							pcall(state.set_extra_lives, state, p, G.lives_left)
							G.lives_synced_solo = true
						end
					end
				end
			end
		elseif G.orig_infinite_respawns ~= nil then
			restore_infinite_respawns(state)
		end

		-- 0.5 角色维护（VIP / 大魔王）
		safe_call("roles", ensure_roles, state, dt)

		-- 1. 全局时间流速（仅单人/本地同屏生效，避免联机单端变速时钟漂移断线）
		if has_remote_players(state) then
			if G.time_scale_dirty or (_G.TIME_SCALE and _G.TIME_SCALE ~= 1) then
				_G.TIME_SCALE = 1
				G.time_scale_dirty = false
			end
		else
			local want_ts = G.compute_time_scale(G.mission_elapsed, now)
			if math.abs((_G.TIME_SCALE or 1.0) - want_ts) > 1e-3 then
				_G.TIME_SCALE = want_ts
				G.time_scale_dirty = math.abs(want_ts - 1.0) > 1e-3
			end
		end

		-- 2. 昼夜循环 / 停电 / 瞬间黑夜（严格 real_ghost_ok 防闪退 + 切回 vanilla 完整还原）
		local gl = state.generated_level
		local tod_w = G.compute_tod_weights(G.mission_elapsed, now, gl)
		if tod_w then
			if not G.orig_tod and type(gl) == "table" then
				G.orig_tod = gl.shading_environment_setting or gl.time_of_day or "day"
			end
			G.tod_dirty = true
			if tod_w.ghost_town and tod_w.ghost_town > 0 then
				G.tod_used_ghost = true
			end
			if type(state.world_proxy) == "table" and type(state.world_proxy.viewports) == "table" then
				for _, vp in pairs(state.world_proxy.viewports) do
					if type(vp) == "table" and type(vp.set_shading_environment_setting) == "function" then
						for sname, weight in pairs(tod_w) do
							pcall(vp.set_shading_environment_setting, vp, sname, weight)
						end
					end
				end
			end
		elseif G.tod_dirty then
			restore_tod_if_dirty(state)
		end

		-- 3. 强制天气粒子（校验粒子已加载，避免跨星球报错；clear 切回 vanilla 完整恢复原版天气粒子）
		local want_weather = tostring(G.param("weather", "vanilla"))
		if want_weather ~= (G.active_weather or "vanilla") then
			if want_weather == "vanilla" then
				restore_weather_defaults(true)
				G.active_weather = "vanilla"
			else
				local cm = rawget(_G, "CameraManager")
				if type(cm) == "table" then
					if type(cm.remove_camera_particle) == "function" then
						pcall(cm.remove_camera_particle, cm, "hb_cmod_weather")
					end
					if want_weather == "clear" and type(cm.camera_particles) == "table" then
						local perf = rawget(_G, "HellBoxPerf")
						if type(perf) == "table" and type(perf.cam_wanted) == "table" then
							for id, info in pairs(perf.cam_wanted) do
								if id ~= "hb_cmod_weather" and type(info) == "table" and type(info.effect) == "string" then
									G.vanilla_weather_fx[id] = { fx = info.effect, scale = info.scale }
								end
							end
						end
						local keys = {}
						for k in pairs(cm.camera_particles) do
							if k ~= "hb_cmod_weather" then keys[#keys + 1] = k end
						end
						if #keys > 0 then
							G._vanilla_weather_cleared = true
							G._cmod_clearing_weather = true
							for _, k in ipairs(keys) do
								pcall(cm.remove_camera_particle, cm, k)
							end
							G._cmod_clearing_weather = false
						end
					elseif WEATHER_FX[want_weather] and type(cm.add_camera_particle) == "function" then
						local fx = WEATHER_FX[want_weather]
						if weather_fx_allowed(state, want_weather, fx) then
							pcall(cm.add_camera_particle, cm, "hb_cmod_weather", fx)
						else
							log("weather fx not loaded on current planet: " .. tostring(want_weather))
						end
					end
				end
				G.active_weather = want_weather
			end
		end

		-- 4. 巡逻与警报管理器热更新与还原（房主）
		if state.is_server == true then
			local pm = state.patrol_manager
			if type(pm) == "table" then
				if not G.orig_pm then
					G.orig_pm = {
						patrol_spawn_interval = type(pm.patrol_spawn_interval) == "number" and pm.patrol_spawn_interval or nil,
						max_num_patrols = type(pm.max_num_patrols) == "number" and pm.max_num_patrols or nil,
					}
				end
				local pf = tonumber(G.param("patrol_freq", 1.0)) or 1.0
				local pmax = tonumber(G.param("patrol_max", 1.0)) or 1.0
				if G.orig_pm.patrol_spawn_interval then
					pm.patrol_spawn_interval = math.max(0.5, G.orig_pm.patrol_spawn_interval * clamp(pf, 0.1, 5.0))
				end
				if G.orig_pm.max_num_patrols then
					pm.max_num_patrols = math.max(1, math.floor(G.orig_pm.max_num_patrols * clamp(pmax, 0.2, 6.0) + 0.5))
				end
			end
			local em = state.encounter_manager
			if type(em) == "table" then
				if not G.orig_em then
					G.orig_em = {
						wave_spawn_interval = type(em.wave_spawn_interval) == "number" and em.wave_spawn_interval or nil,
						remove_enemies_far_away_radius = type(em.remove_enemies_far_away_radius) == "number" and em.remove_enemies_far_away_radius or nil,
					}
				end
				local ws = tonumber(G.param("wave_speed", 1.0)) or 1.0
				local dd = tonumber(G.param("despawn_dist", nil))
				if G.orig_em.wave_spawn_interval then
					em.wave_spawn_interval = math.max(0.2, G.orig_em.wave_spawn_interval * clamp(ws, 0.2, 4.0))
				end
				if G.orig_em.remove_enemies_far_away_radius then
					em.remove_enemies_far_away_radius = (dd and dd ~= 40) and math.max(15, dd) or G.orig_em.remove_enemies_far_away_radius
				end
			end
		end

		-- 4.5 开局空投载具 & 免费无人机（房主）
		if state.is_server == true then
			local sveh = tostring(G.param("starter_veh", "none"))
			if not G.starter_veh_done and sveh ~= "none" and G.mission_elapsed >= 5.0 then
				G.starter_veh_done = true
				local sn = STARTER_VEH_STRAT[sveh]
				if sn then safe_drop_strat(state, sn) end
			end
			local fdr = tostring(G.param("free_drone", "none"))
			if not G.free_drone_done and fdr ~= "none" and G.mission_elapsed >= 6.5 then
				G.free_drone_done = true
				local sn = FREE_DRONE_STRAT[fdr]
				if sn then safe_drop_strat(state, sn) end
			end
		end

		-- 5. 任务点重兵驻守（房主，使用 SafeSpawn 绝不闪退）
		local gmode = tostring(G.param("garrison_mode", "off"))
		if state.is_server == true and gmode ~= "off" and G.mission_elapsed >= 3.0 and type(state.mission_manager) == "table" then
			local objs = state.mission_manager.objectives or {}
			local gcount = tonumber(G.param("garrison_count", 12)) or 12
			local gstyle = tostring(G.param("garrison_style", "mixed"))
			local gradius = tonumber(G.param("garrison_radius", 28)) or 28
			local avs = gmode == "approach" and all_alive_avatars(state) or nil
			for oidx, obj in ipairs(objs) do
				if type(obj) == "table" and obj.name ~= "mission_objective_extract" and obj.state == "pending" and not G.garrison_done[oidx] then
					local pos_box = type(obj.position) == "table" and obj.position[1] or nil
					if pos_box then
						local ok_p, opos = pcall(Vector3Aux.unbox, pos_box)
						if ok_p and opos then
							local trigger = (gmode == "start")
							if not trigger and avs then
								for _, av in ipairs(avs) do
									local ok_a, pp = pcall(Unit.world_position, av, 0)
									if ok_a and pp and Vector3.distance(pp, opos) <= gradius then trigger = true; break end
								end
							end
							if trigger then
								G.garrison_done[oidx] = true
								safe_spawn_ring(state, opos, gcount, gstyle, 4, 14)
							end
						end
					end
				end
			end
		end

		-- 6. 精神反转模式（使用原版真实 add_status + 模板名字符串）
		local cmode = tostring(G.param("confuse_mode", "off"))
		if cmode ~= "off" then
			G.confuse_timer = (G.confuse_timer or 0) - dt
			if G.confuse_timer <= 0 then
				if cmode == "always" then
					apply_confuse_to_owned(state, "confuse"); G.confuse_timer = 7.0
				elseif cmode == "periodic" then
					apply_confuse_to_owned(state, "confuse"); G.confuse_timer = 45.0
				elseif cmode == "strat_only" then
					apply_confuse_to_owned(state, "hb_strat_confuse"); G.confuse_timer = 5.5
				end
			end
		end

		-- 7. 镜头距离、俯角与旋转（记录原值并在改回默认时立刻还原）
		local cam = rawget(_G, "CameraManager")
		if type(cam) == "table" then
			local cdist = tonumber(G.param("cam_dist", 17)) or 17
			local cang = tonumber(G.param("cam_angle", 65)) or 65
			local cspin = tostring(G.param("cam_spin", "0"))
			local cam_mod = (cdist ~= 17) or (cang ~= 65) or (cspin ~= "0")
			if cam_mod then
				if not G.orig_cam then
					G.orig_cam = {
						follow_distance = cam.follow_distance,
						max_follow_distance = cam.max_follow_distance,
						min_follow_distance = cam.min_follow_distance,
						follow_angle = cam.follow_angle,
						follow_spin = cam.follow_spin,
					}
				end
				if cdist ~= 17 then
					cam.follow_distance, cam.max_follow_distance, cam.min_follow_distance = cdist, cdist, cdist
				else
					cam.follow_distance = G.orig_cam.follow_distance
					cam.max_follow_distance = G.orig_cam.max_follow_distance
					cam.min_follow_distance = G.orig_cam.min_follow_distance
				end
				if cang ~= 65 then
					cam.follow_angle = math.rad(clamp(cang, 25, 89))
				else
					cam.follow_angle = G.orig_cam.follow_angle
				end
				if cspin == "90" then
					cam.follow_spin = math.rad(90)
				elseif cspin == "180" then
					cam.follow_spin = math.rad(180)
				elseif cspin == "spin" then
					G.spin_angle = ((G.spin_angle or 0) + dt * 18) % 360
					cam.follow_spin = math.rad(G.spin_angle)
				else
					cam.follow_spin = G.orig_cam.follow_spin
				end
			elseif G.orig_cam then
				restore_camera_defaults()
			end
		end

		-- 8. 灵魂乱换 & 烫手山芋（含膨胀山芋）& 地板岩浆 & 全局限时核爆 & 战备轮盘
		local swap_sec = tonumber(G.param("soul_swap_sec", 0)) or 0
		if state.is_server == true and swap_sec > 0 then
			G.swap_acc = (G.swap_acc or 0) + dt
			if G.swap_acc >= swap_sec then
				G.swap_acc = 0
				swap_two_players(state)
			end
		end

		local potato_sec = tonumber(G.param("hot_potato_sec", 0)) or 0
		if state.is_server == true and potato_sec > 0 then
			local avs = all_alive_avatars(state)
			if #avs >= 1 then
				if not G.potato_holder or not unit_alive(G.potato_holder) then
					G.potato_holder = avs[math.random(1, #avs)]
					G.potato_timer = potato_sec
				else
					G.potato_timer = G.potato_timer - dt
					pcall(function()
						local hp = Unit.world_position(G.potato_holder, 0)
						for _, other in ipairs(avs) do
							if other ~= G.potato_holder and Vector3.distance(hp, Unit.world_position(other, 0)) <= 2.3 then
								G.potato_holder = other
								break
							end
						end
					end)
					if G.potato_timer <= 0 then
						local ok, pos = pcall(Unit.world_position, G.potato_holder, 0)
						if ok and pos then safe_explosion(state, pos, 900, 7.5, nil) end
						G.potato_holder = nil
					end
				end
			end
		end

		-- 周期 EMP 禁战备计时器（原生全队 EMP 球运行中则让出，避免双轨冲突；非默认周期或光能者关卡由此驱动）
		local hp_emp_on = type(rawget(_G, "HellBoxPlay")) == "table" and rawget(_G, "HellBoxPlay").mgr_event == "emp"
		if G.param_on("emp_on") and not hp_emp_on then
			local ei = math.max(15, tonumber(G.param("emp_interval", 55)) or 55)
			local edur = math.max(2, tonumber(G.param("emp_duration", 15)) or 15)
			G.emp_acc = (G.emp_acc or 0) + dt
			if G.emp_acc >= ei then
				G.emp_acc = 0
				G.emp_active_until = now + edur
			end
		end

		-- 地板是岩浆（检查真实 health.is_dodging 与 character.current_state.name）
		local lava_sec = tonumber(G.param("floor_lava_sec", 0)) or 0
		if lava_sec > 0 then
			G.lava_acc = (G.lava_acc or 0) + dt
			if G.lava_acc >= lava_sec then
				G.lava_acc = 0
				G.lava_active_until = now + 5.0
			end
			if (G.lava_active_until or 0) > now then
				G.lava_tick_acc = (G.lava_tick_acc or 0) + dt
				if G.lava_tick_acc >= 0.8 then
					G.lava_tick_acc = 0
					for _, u in ipairs(owned_avatars(state)) do
						pcall(function()
							local cs = EntityAux.state(u, "character")
							local hs = EntityAux.state(u, "health")
							local cm = EntityAux.state_master and EntityAux.state_master(u, "character") or nil
							local sname = type(cm) == "table" and type(cm.current_state) == "table" and cm.current_state.name or nil
							local safe_air = (type(cs) == "table" and cs.is_seated == true)
								or (type(hs) == "table" and hs.is_dodging == true)
								or sname == "CharacterStateDodge"
								or sname == "CharacterStateJump"
							if not safe_air then
								safe_damage(u, 14)
							end
						end)
					end
				end
			end
		end

		-- 全局限时核爆（使用真实战备名 stratagem_artillery）
		local lim_min = tonumber(G.param("mission_limit_min", 0)) or 0
		if state.is_server == true and lim_min > 0 and G.mission_elapsed >= lim_min * 60 then
			G.limit_barrage_acc = (G.limit_barrage_acc or 0) + dt
			if G.limit_barrage_acc >= 6.0 then
				G.limit_barrage_acc = 0
				safe_drop_strat(state, "stratagem_artillery")
			end
		end

		-- 战备轮盘（通过官方 inventory/"stratagems" + "broadcast_stratagem_cooldown" 命令同步，清旧 uses_left 与 _hb_prec_cd_mult）
		local rsec = tonumber(G.param("strat_roulette_sec", 0)) or 0
		if rsec > 0 then
			G.roulette_acc = (G.roulette_acc or 0) + dt
			if G.roulette_acc >= rsec then
				G.roulette_acc = 0
				local ls = rawget(_G, "LoadoutSettings")
				local ea = rawget(_G, "EntityAux")
				local em = state.entity_manager
				local inv_comp = type(em) == "table" and type(em.components) == "table" and em.components.inventory or nil
				local masters = type(em) == "table" and type(em.component_name_to_contexts) == "table"
					and type(em.component_name_to_contexts.inventory) == "table"
					and em.component_name_to_contexts.inventory.master or nil
				if type(ls) == "table" and type(ls.stratagems) == "table" and type(masters) == "table" then
					local static_names = {}
					for _, sn in ipairs(ls.static_stratagems or {}) do static_names[sn] = true end
					local static_ids = {}
					local pool_ids = {}
					for _, s in ipairs(ls.stratagems) do
						if type(s) == "table" and s.id then
							if s.stratagem_type == "special" or static_names[s.name] then
								static_ids[s.id] = true
							else
								pool_ids[#pool_ids + 1] = s.id
							end
						end
					end
					if #pool_ids >= 4 then
						local changed_any = false
						local can_cmd = type(ea) == "table" and type(ea.queue_command_master) == "function"
						for _, u in ipairs(owned_avatars(state)) do
							local ctx = masters[u]
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" and type(st.stratagems) == "table" then
								local replaced = 0
								local new_list = {}
								local clear_uses_idx = {}
								for i, slot in ipairs(st.stratagems) do
									if type(slot) == "table" and slot.id and not static_ids[slot.id] and replaced < 4 then
										local new_id = pool_ids[math.random(1, #pool_ids)]
										local new_s = ls.stratagems[new_id]
										if type(new_s) == "table" then
											local upg = (type(st.item_upgrades) == "table" and st.item_upgrades[new_s.name]) or 0
											local li = type(ls.get_upgraded_stratagem) == "function" and ls.get_upgraded_stratagem(new_id, upg) or new_s
											new_list[i] = {
												id = new_id,
												upgrade_value = upg,
												cooldown_timer = 0,
												uses_left = li.num_uses,
											}
											if li.num_uses == nil then
												clear_uses_idx[#clear_uses_idx + 1] = i
											end
											slot._hb_prec_cd_mult = nil
											replaced = replaced + 1
											changed_any = true
										else
											new_list[i] = { id = slot.id, upgrade_value = slot.upgrade_value or 0 }
										end
									elseif type(slot) == "table" then
										new_list[i] = { id = slot.id, upgrade_value = slot.upgrade_value or 0 }
									end
								end
								if replaced > 0 then
									for _, idx in ipairs(clear_uses_idx) do
										local sl = st.stratagems[idx]
										if type(sl) == "table" then
											if type(inv_comp) == "table" and type(inv_comp.set_protected) == "function" then
												pcall(inv_comp.set_protected, inv_comp, sl, "uses_left", nil)
											else
												sl.uses_left = nil
											end
										end
									end
									if can_cmd then
										pcall(ea.queue_command_master, u, "inventory", "stratagems", new_list)
										pcall(ea.queue_command_master, u, "inventory", "broadcast_stratagem_cooldown", nil)
									else
										for i, entry in ipairs(new_list) do
											local sl = st.stratagems[i]
											if type(sl) == "table" and entry.cooldown_timer ~= nil then
												sl.id = entry.id
												sl.upgrade_value = entry.upgrade_value
												sl.loadout_info = type(ls.get_upgraded_stratagem) == "function" and ls.get_upgraded_stratagem(entry.id, entry.upgrade_value) or ls.stratagems[entry.id]
												if type(inv_comp) == "table" and type(inv_comp.set_protected) == "function" then
													pcall(inv_comp.set_protected, inv_comp, sl, "cooldown_timer", 0)
													if entry.uses_left ~= nil then
														pcall(inv_comp.set_protected, inv_comp, sl, "uses_left", entry.uses_left)
													end
												else
													sl.cooldown_timer = 0
													sl.uses_left = entry.uses_left
												end
											end
										end
										if type(inv_comp) == "table" and type(inv_comp.broadcast_stratagem_cooldown) == "function" then
											pcall(inv_comp.broadcast_stratagem_cooldown, inv_comp, st, u)
										end
									end
								end
							end
						end
						if changed_any and type(state.hud) == "table" and type(state.hud.destroy_all_gui_objects) == "function" then
							pcall(state.hud.destroy_all_gui_objects, state.hud)
						end
					end
				end
			end
		end

		-- 9. 1Hz 脉冲：体型缩放 / 动态血量 / 回血与流血 / 护卫光环 / 倒地自救 / 鲨鱼 / 怒火 / 距离 / 缩圈 / 载具回血与无限弹 / 敌军缩放血量与仇恨
		G.pulse_acc = (G.pulse_acc or 0) + dt
		if G.pulse_acc >= 1.0 then
			G.pulse_acc = G.pulse_acc - 1.0
			-- M3-S02：若 LoadoutSettings.stratagems 表被其他模块/重载替换，重新应用搓招乱序
			if G.param_on("strat_scramble") then
				local ls_chk = rawget(_G, "LoadoutSettings")
				if type(ls_chk) == "table" and type(ls_chk.stratagems) == "table" and ls_chk.stratagems ~= G.orig_combos_ref then
					pcall(apply_strat_scramble)
				end
			end
			local owned = owned_avatars(state)
			local all_av = all_alive_avatars(state)

			-- 潜兵统一应用 Profile（缩放 + 最大血量）
			for _, u in ipairs(all_av) do
				local prof = G.resolve_profile(state, u)
				if math.abs(prof.scale - 1.0) > 0.03 or G.scaled_units[u] ~= nil then
					safe_scale(u, prof.scale)
				end
				if math.abs(prof.hp_mult - 1.0) > 0.03 or G.applied_hp_mult[u] ~= nil then
					apply_unit_hp_mult(state, u, prof.hp_mult)
				end
			end

			-- 护卫光环（贴近 VIP 回血 / 拴绳掉血）
			local ga_rad = tonumber(G.param("guard_aura_range", 0)) or 0
			local ga_eff = tostring(G.param("guard_aura_effect", "none"))
			local vip_pos = nil
			if G.vip_unit and unit_alive(G.vip_unit) then
				local ok_vp, vp = pcall(Unit.world_position, G.vip_unit, 0)
				if ok_vp then vip_pos = vp end
			end

			local shark_lim = tonumber(G.param("shark_sec", 0)) or 0
			local cranked_lim = tonumber(G.param("cranked_sec", 0)) or 0
			local s_min = tonumber(G.param("social_dist_min", 0)) or 0
			local u_max = tonumber(G.param("umbilical_max", 0)) or 0

			for _, u in ipairs(owned) do
				safe_call("player_pulse", function()
					local prof = G.resolve_profile(state, u)
					if prof.regen_ps > 0 then safe_heal(u, prof.regen_ps) end
					if prof.drain_ps > 0 then safe_damage(u, prof.drain_ps) end

					local hi = safe_hp_info(u)
					-- 倒地自动自救（4 秒后补足到 45%+ 正血确保站起）
					if G.param_on("auto_revive_downed") and hi and hi.is_downed and not hi.is_dead then
						G.downed_sec[u] = (G.downed_sec[u] or 0) + 1
						if G.downed_sec[u] >= 4 then
							G.downed_sec[u] = 0
							local need = math.max(hi.max_hp * 0.55, -hi.hp + hi.max_hp * 0.45)
							safe_heal(u, need)
						end
					else
						G.downed_sec[u] = 0
					end

					local pos = Unit.world_position(u, 0)

					-- 护卫光环效果（回血光环 / 拴绳远离掉血）
					if vip_pos and ga_rad > 0 and G.vip_unit ~= nil and u ~= G.vip_unit then
						local dv = Vector3.distance(pos, vip_pos)
						if ga_eff == "heal_aura" and dv <= ga_rad then
							safe_heal(u, 8)
							safe_heal(G.vip_unit, 6)
						elseif ga_eff == "leash_hurt" and dv > ga_rad then
							safe_damage(u, 10)
						end
					end

					-- 鲨鱼模式
					if shark_lim > 0 then
						local lp = G.last_pos[u]
						if lp and math.abs(pos.x - lp.x) + math.abs(pos.y - lp.y) < 0.35 then
							G.still_time[u] = (G.still_time[u] or 0) + 1
							if G.still_time[u] >= shark_lim then safe_damage(u, 14) end
						else
							G.still_time[u] = 0
						end
						G.last_pos[u] = { x = pos.x, y = pos.y }
					end

					-- 怒火攻心
					if cranked_lim > 0 and G.mission_elapsed > cranked_lim and (now - (G.last_kill_at or 0)) >= cranked_lim then
						safe_damage(u, 12)
					end

					-- 社交距离 / 脐带惩罚
					if (s_min > 0 or u_max > 0) and #all_av >= 2 then
						local min_d = 9999
						for _, other in ipairs(all_av) do
							if other ~= u then
								min_d = math.min(min_d, Vector3.distance(pos, Unit.world_position(other, 0)))
							end
						end
						if s_min > 0 and min_d < s_min then
							safe_damage(u, 10)
						elseif u_max > 0 and min_d > u_max then
							safe_damage(u, 10)
						end
					end

					-- 安全圈缩圈圈外扣血
					if G.safe_zone_rad > 0 and type(state.mission_manager) == "table" then
						for _, obj in ipairs(state.mission_manager.objectives or {}) do
							if obj.name == "mission_objective_extract" and type(obj.position) == "table" and obj.position[1] then
								local d = Vector3.distance(pos, Vector3Aux.unbox(obj.position[1]))
								if d > G.safe_zone_rad then safe_damage(u, 12) end
								break
							end
						end
					end
				end)
			end

			-- 全图仇恨 / VIP 仇恨磁铁（移出逐怪循环，房主每 4 秒全局警报一次避免网络 RPC 刷屏）
			if state.is_server == true and (G.param_on("perma_aggro") or (G.param_on("vip_mode") and G.param_on("vip_aggro") and G.vip_unit)) then
				G.aggro_acc = (G.aggro_acc or 0) + 1
				if G.aggro_acc >= 4 then
					G.aggro_acc = 0
					pcall(function()
						local tgt = (G.param_on("vip_mode") and G.param_on("vip_aggro") and G.vip_unit and unit_alive(G.vip_unit))
							and G.vip_unit or (#all_av > 0 and all_av[math.random(1, #all_av)] or nil)
						if tgt and state.patrol_manager and type(state.patrol_manager.alert) == "function" then
							state.patrol_manager:alert(Unit.world_position(tgt, 0), 80)
						end
					end)
				end
			end

			-- 敌军批量处理：体型缩放 / 血量倍率（支持归默认时扫描还原）
			if type(state.entity_manager) == "table" then
				local enemies = state.entity_manager:get_slave_entities("enemy") or {}
				local need_enemy_scan = math.abs((tonumber(G.param("enemy_scale", 1.0)) or 1.0) - 1.0) > 0.05
					or (#G.bindings > 0)
					or next(G.scaled_units) ~= nil
					or next(G.applied_hp_mult) ~= nil
				if need_enemy_scan then
					for eu in pairs(enemies) do
						if unit_alive(eu) then
							local eprof = G.resolve_profile(state, eu)
							if math.abs(eprof.scale - 1.0) > 0.04 or G.scaled_units[eu] ~= nil then
								safe_scale(eu, eprof.scale)
							end
							if state.is_server == true and (math.abs(eprof.hp_mult - 1.0) > 0.04 or G.applied_hp_mult[eu] ~= nil) then
								apply_unit_hp_mult(state, eu, eprof.hp_mult)
							end
						end
					end
				end

				-- 载具自动回血 / 无限弹药（遍历车载武器与机甲导弹舱，使用 set_ammo / set_full_ammo）
				if G.param_on("veh_regen") or G.param_on("veh_inf_ammo") then
					local vehs = state.entity_manager:get_slave_entities("vehicle") or {}
					for vu in pairs(vehs) do
						if unit_alive(vu) then
							if G.param_on("veh_regen") then safe_heal(vu, 18) end
							if G.param_on("veh_inf_ammo") then
								pcall(refill_vehicle_weapons, vu)
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ 每帧更新
	local install_hooks

	function G.tick(dt)
		-- M3-01：启动后延迟加载的类在首次进入菜单/对局时幂等补装，全部装齐后置 _all_hooks_done 零开销跳过
		if not G._all_hooks_done then
			if type(install_hooks) == "function" then pcall(install_hooks) end
		else
			local jmp = rawget(_G, "CharacterStateJump")
			if type(jmp) == "table" and jmp.update ~= G._jump_wrapped and type(install_hooks) == "function" then
				G._all_hooks_done = false
				pcall(install_hooks)
			end
		end
		G.frame_actions = 0
		G.frame_explosions = 0
		local off = is_off()
		if off then
			if not G.was_off then
				G.was_off = true
				pcall(restore_runtime_state, current_game_state())
			elseif G.time_scale_dirty or (not is_replaying() and _G.TIME_SCALE and _G.TIME_SCALE ~= 1) then
				_G.TIME_SCALE = 1
				G.time_scale_dirty = false
			end
			return
		elseif G.was_off then
			G.was_off = false
			pcall(apply_status_templates)
			pcall(apply_enemy_dense)
			pcall(apply_strat_scramble)
			pcall(apply_weapon_mods)
		end
		local state = current_game_state()
		if not state then
			if G.session_gl ~= nil then
				G.session_gl = nil
				G.reset_session(true)
			end
			return
		end
		local gl = state.generated_level
		if gl ~= G.session_gl then
			G.session_gl = gl
			G.reset_session(false)
		end
		local real_dt = (type(_G.ENGINE_DT) == "number" and _G.ENGINE_DT > 0) and _G.ENGINE_DT or (type(dt) == "number" and dt or 0)
		G.mission_elapsed = (G.mission_elapsed or 0) + real_dt
		local now = now_sec()

		if G.buff_dmg_until > 0 and now > G.buff_dmg_until then G.buff_dmg, G.buff_dmg_until = 0, 0 end
		if G.buff_speed_until > 0 and now > G.buff_speed_until then G.buff_speed, G.buff_speed_until = 0, 0 end

		safe_call("world_systems", update_world_systems, state, real_dt, now)

		-- 定时 ECA 规则
		if real_dt > 0 and #G.rules > 0 then
			for idx, r in ipairs(G.rules) do
				if r.event == "timer" then
					local period = math.max(5, r.cd > 0 and r.cd or 30)
					local acc = (G.timer_acc[idx] or 0) + real_dt
					if acc >= period then
						G.timer_acc[idx] = acc - period
						if G.eval_cond(r, state, { state = state }, now) and (r.chance >= 100 or math.random(1, 100) <= r.chance) then
							safe_call("eca_timer_" .. idx, exec_action, r, state, { state = state })
						end
					else
						G.timer_acc[idx] = acc
					end
				end
			end
		end
	end

	-- ============================================================ 击杀 / 死亡统一处理器（由真实 HealthComponent & StateGame 触发）
	local function handle_unit_killed(state, unit, attacker, owner, is_exp_kill)
		if is_off() or not unit or G.counted_kills[unit] then return end
		G.counted_kills[unit] = true
		local is_srv = type(state) == "table" and state.is_server == true

		if is_enemy_unit(unit) then
			G.last_kill_at = now_sec()
			local is_heavy = is_heavy_enemy(unit)
			local ok_p, pos = pcall(Unit.world_position, unit, 0)

			-- 记录击杀数（支持击杀王 VIP / 越杀越大 / 击杀吸血 / 命中补给 kill_refill）
			local killer = (owner and is_player_unit(owner)) and owner or ((attacker and is_player_unit(attacker)) and attacker or nil)
			if killer and unit_alive(killer) then
				G.kill_counts[killer] = (G.kill_counts[killer] or 0) + 1
				local kprof = G.resolve_profile(state, killer)
				if kprof.vampire_pct > 0 then
					local khi = safe_hp_info(killer)
					local max_hp = khi and khi.max_hp or 100
					safe_heal(killer, max_hp * kprof.vampire_pct / 100.0)
				end
				if G.param_on("hit_ammo_on") and tostring(G.param("hit_ammo_mode", "vanilla")) == "kill_refill" then
					safe_resupply(killer)
				end
			end

			-- 尸爆 / 连锁殉爆（仅爆炸击杀触发 exp_chain）/ 绑定自爆（房主权威）
			local cb = tostring(G.param("corpse_boom", "off"))
			local eprof = G.resolve_profile(state, unit)
			if is_srv and ok_p and pos then
				if cb == "poison" then
					-- 使用原版真实状态模板名字符串数组（poison_damage + poison_slow）
					safe_explosion(state, pos, is_heavy and 260 or 140, is_heavy and 6.0 or 4.0, nil, { "poison_damage", "poison_slow" })
				elseif cb == "small" or (cb == "heavy" and is_heavy) or (G.param_on("exp_chain") and is_exp_kill) or eprof.corpse_boom_dmg > 0 then
					local dmg = math.max(eprof.corpse_boom_dmg, is_heavy and 480 or 220)
					safe_explosion(state, pos, dmg, is_heavy and 6.0 or 3.8, nil)
				end
			end

			-- 死亡分裂（仅重甲且仅分裂 1 层，防无限递归）
			local dsplit = tonumber(G.param("death_split", 0)) or 0
			if is_srv and ok_p and pos and dsplit > 0 and is_heavy and not G.split_children[unit] then
				G.split_children[unit] = true
				safe_spawn_ring(state, pos, math.min(6, dsplit), "rush", 2, 5, true)
			end

			-- 杀重甲掉落补给/支援武器（仅真正投放成功才消耗冷却）
			local loot_pct = tonumber(G.param("kill_loot_pct", 0)) or 0
			local now = now_sec()
			if is_srv and ok_p and pos and is_heavy and loot_pct > 0 and (now - (G.last_loot_at or 0)) >= 12 then
				if math.random(1, 100) <= loot_pct then
					if safe_drop_strat(state, LOOT_STRATS[math.random(1, #LOOT_STRATS)], pos) then
						G.last_loot_at = now
					end
				end
			end

			-- 无合法玩家击杀者时传 nil，避免把死怪误塞进 ctx.unit
			G.fire_event("kill", { state = state, unit = killer })
			if is_heavy then G.fire_event("kill_heavy", { state = state, unit = killer }) end
		elseif is_player_unit(unit) then
			local ok_p, pos = pcall(Unit.world_position, unit, 0)
			local pprof = G.resolve_profile(state, unit)
			if (is_srv or unit_owned(unit)) and ok_p and pos and pprof.corpse_boom_dmg > 0 then
				safe_explosion(state, pos, pprof.corpse_boom_dmg, 6.5, nil)
			end

			-- 命运共同体：一人阵亡全队重伤（房主权威触发，避免多端重复扣血）
			if is_srv and G.param("hp_link", "off") == "soul" then
				for _, other in ipairs(all_alive_avatars(state)) do
					if other ~= unit then
						local ohi = safe_hp_info(other)
						safe_damage(other, (ohi and ohi.max_hp or 100) * 0.45, { _hb_shared = true })
					end
				end
			end

			-- VIP 阵亡后果
			if G.param_on("vip_mode") and unit == G.vip_unit then
				local on_d = tostring(G.param("vip_on_death", "penalize"))
				local guards = {}
				for _, other in ipairs(all_alive_avatars(state)) do
					if other ~= unit then guards[#guards + 1] = other end
				end
				if on_d == "wipe" then
					if is_srv then
						for _, g in ipairs(guards) do safe_damage(g, 99999, { ignore_shields = true, _hb_shared = true }) end
					end
				elseif on_d == "transfer" and #guards > 0 then
					-- 王权交接：最近护卫继位
					local best, best_d = guards[1], 99999
					if ok_p and pos then
						for _, g in ipairs(guards) do
							local ok_g, gp = pcall(Unit.world_position, g, 0)
							if ok_g and gp then
								local d = Vector3.distance(pos, gp)
								if d < best_d then best_d, best = d, g end
							end
						end
					end
					G.vip_unit = best
				elseif on_d == "boss" then
					if is_srv then
						local hp = rawget(_G, "HellBoxPlay")
						if type(hp) == "table" and type(hp.request_boss_spawn) == "function" then
							pcall(hp.request_boss_spawn, state, 1)
						end
					end
				elseif on_d == "lose_life" and G.lives_left ~= nil then
					G.lives_left = math.max(0, G.lives_left - 2)
				else
					-- penalize：全队受创 + 原地爆炸（房主权威）
					if is_srv then
						if ok_p and pos then safe_explosion(state, pos, 400, 7.0, nil) end
						for _, g in ipairs(guards) do safe_damage(g, 45, { _hb_shared = true }) end
					end
				end
			end

			G.fire_event("death", { state = state, unit = unit })
		end
	end

	-- ============================================================ 核心引擎挂点（严格核对真实源码签名，全部 pcall 保护）
	local function is_explosion_damage(unit, data)
		if type(data) ~= "table" or data.surface_effect_info ~= nil or data.delta_time ~= nil or data._hb_internal then
			return false
		end
		local ea = rawget(_G, "EntityAux")
		local att = data.attacker_unit
		if att and unit_alive(att) and type(ea) == "table" and type(ea.has_component) == "function" then
			if ea.has_component(att, "explosive") or ea.has_component(att, "mine") or ea.has_component(att, "airstrike")
				or ea.has_component(att, "homing") or ea.has_component(att, "minedrop") or ea.has_component(att, "napalmstrike") then
				return true
			end
		end
		if data.angle_incidence == 0 and type(G.recent_explosions) == "table" and #G.recent_explosions > 0 and unit_alive(unit) then
			local ok_p, up = pcall(Unit.world_position, unit, 0)
			if ok_p and up then
				local now = now_sec()
				for i = #G.recent_explosions, 1, -1 do
					local re = G.recent_explosions[i]
					if (now - re.t) <= 0.25 then
						local dx, dy = up.x - re.x, up.y - re.y
						if (dx * dx + dy * dy) <= (re.r * re.r) then
							return true
						end
					end
				end
			end
		end
		return false
	end

	local function install_hooks_movement_and_actions()
		local all_done = true

		-- 1. 鱼跃：距离倍率 / 滑行路径保龄球（防重复+真实眩晕）/ 落地瞬间爆炸（按单位独立 CD）+ dive_land 事件
		local dodge = rawget(_G, "CharacterStateDodge")
		if type(dodge) == "table" and type(dodge.on_enter) == "function" then
			if not rawget(dodge, "_hb_cmod_dodge") then
				local orig_de = dodge.on_enter
				dodge.on_enter = function(unit, ctx, ...)
					local r1, r2, r3 = orig_de(unit, ctx, ...)
					safe_call("dodge_enter", function()
						if is_off() or type(ctx) ~= "table" or type(ctx.state) ~= "table" then return end
						ctx.state._hb_dive_landed = false
						G.dive_hit_enemies[unit] = {}
						if G.param_on("dive_bowling_on") then
							local dm = clamp(tonumber(G.param("dive_dist_mult", 1.5)) or 1.5, 1.0, 3.0)
							ctx.state.wanted_move_speed = (ctx.state.wanted_move_speed or 10) * dm
						end
					end)
					return r1, r2, r3
				end
				if type(dodge.update) == "function" then
					local orig_du = dodge.update
					dodge.update = function(unit, ctx, dt, comp, ...)
						local r1, r2, r3 = orig_du(unit, ctx, dt, comp, ...)
						safe_call("dodge_update", function()
							if is_off() or not unit_alive(unit) or type(ctx) ~= "table" or type(ctx.state) ~= "table" then return end
							local cs = ctx.state
							local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
							local move_dur = (type(ci) == "table" and tonumber(ci.dive_movement_duration)) or 0.45
							local dtimer = tonumber(cs.dive_timer) or 0
							local st = current_game_state()
							if dtimer <= move_dur then
								if G.param_on("dive_bowling_on") and st and type(st.entity_manager) == "table" then
									local hit_map = G.dive_hit_enemies[unit]
									if type(hit_map) ~= "table" then
										hit_map = {}
										G.dive_hit_enemies[unit] = hit_map
									end
									local ok_p, pos = pcall(Unit.world_position, unit, 0)
									if ok_p and pos then
										local enemies = st.entity_manager:get_slave_entities("enemy") or {}
										for eu in pairs(enemies) do
											if not hit_map[eu] and unit_alive(eu) then
												local ok_e, ep = pcall(Unit.world_position, eu, 0)
												if ok_e and ep and Vector3.distance(pos, ep) <= 2.4 then
													hit_map[eu] = true
													safe_damage(eu, 160, { owner_unit = unit, attacker_unit = unit })
													safe_status(eu, "flashbang_stun")
												end
											end
										end
									end
								end
							elseif not cs._hb_dive_landed then
								cs._hb_dive_landed = true
								G.dive_hit_enemies[unit] = nil
								local prof = G.resolve_profile(st, unit)
								if prof.dive_boom_dmg > 0 then
									local now = now_sec()
									if now >= (G.dive_boom_cd_by_unit[unit] or 0) then
										local cd = tonumber(G.param("dive_boom_cd", 2)) or 2
										G.dive_boom_cd_by_unit[unit] = now + math.max(0, cd)
										local ok_p, pos = pcall(Unit.world_position, unit, 0)
										if ok_p and pos then
											local rad = tonumber(G.param("dive_boom_rad", 5.0)) or 5.0
											local ign = G.param_on("dive_boom_self") and nil or unit
											safe_explosion(st, pos, prof.dive_boom_dmg, rad, ign)
										end
									end
								end
								G.fire_event("dive_land", { state = st, unit = unit })
							end
						end)
						return r1, r2, r3
					end
				end
				dodge._hb_cmod_dodge = true
			end
		else
			all_done = false
		end

		-- 2. 跳包无限充能 & 落地冲击波（挂在 CharacterStateJump.update 检测 4->5 真实着陆帧，兼容 hellbox_jump_fix 外层重包）
		local jump = rawget(_G, "CharacterStateJump")
		if type(jump) == "table" and type(jump.update) == "function" then
			if jump.update ~= G._jump_wrapped then
				local orig_ju = jump.update
				local my_ju
				my_ju = function(unit, ctx, dt, comp, ...)
					if G._jump_active_fn ~= my_ju then
						return orig_ju(unit, ctx, dt, comp, ...)
					end
					local prev_js = (type(ctx) == "table" and type(ctx.state) == "table") and ctx.state.jump_state or nil
					local r1, r2, r3 = orig_ju(unit, ctx, dt, comp, ...)
					safe_call("jump_land", function()
						if is_off() or not unit_alive(unit) or type(ctx) ~= "table" or type(ctx.state) ~= "table" then return end
						if prev_js == 4 and ctx.state.jump_state == 5 then
							local st = current_game_state()
							if G.param_on("jump_slam") then
								local ok_p, pos = false, nil
								if ctx.state.jump_target then
									ok_p, pos = pcall(Vector3Aux.unbox, ctx.state.jump_target)
								end
								if not ok_p or not pos then
									ok_p, pos = pcall(Unit.world_position, unit, 0)
								end
								if ok_p and pos then safe_explosion(st, pos, 450, 6.0, unit) end
							end
							if G.param_on("jump_inf") and EntityAux.has_component(unit, "inventory") then
								local inv = EntityAux.state(unit, "inventory")
								local bp = type(inv) == "table" and inv.backpack or nil
								if bp and unit_alive(bp) and EntityAux.has_component(bp, "ammo_backpack") then
									local bs = EntityAux.state_master and EntityAux.state_master(bp, "ammo_backpack") or EntityAux.state(bp, "ammo_backpack")
									local max_u = type(bs) == "table" and type(bs.backpack_info) == "table" and bs.backpack_info.num_uses_max or 12
									queue_cmd(bp, "ammo_backpack", "set_uses", max_u)
								end
							end
						end
					end)
					return r1, r2, r3
				end
				G._jump_active_fn = my_ju
				G._jump_wrapped = my_ju
				jump.update = my_ju
				jump._hb_cmod_jump = true
			end
		else
			all_done = false
		end

		-- 3. 全局爆炸半径/威力缩放（协同 better_gear._hb_cmod_dmg_mult）+ 记录近期爆炸（供 exp_chain / marksman_on 区分真实爆炸）
		local exm = rawget(_G, "ExplosionManager")
		if type(exm) == "table" and type(exm.do_explosion) == "function" then
			if not rawget(exm, "_hb_cmod_exp") then
				local orig_ex = exm.do_explosion
				exm.do_explosion = function(self, instigator, pos_box, info, ...)
					local use_info = info
					safe_call("exp_hook", function()
						if is_off() or type(info) ~= "table" then return end
						local rm = tonumber(G.param("exp_rad_mult", 1.0)) or 1.0
						local dm = tonumber(G.param("exp_dmg_mult", 1.0)) or 1.0
						if math.abs(rm - 1.0) > 1e-3 or math.abs(dm - 1.0) > 1e-3 then
							local clone = {}
							for k, v in pairs(info) do clone[k] = v end
							if type(clone.blast_radius) == "number" then clone.blast_radius = clamp(clone.blast_radius * rm, 1, 24) end
							if type(clone.center_radius) == "number" then clone.center_radius = clamp(clone.center_radius * rm, 0.5, 16) end
							if type(clone.center_power) == "number" then clone.center_power = clone.center_power * dm end
							if type(clone.blast_power) == "number" then clone.blast_power = clone.blast_power * dm end
							clone._hb_cmod_dmg_mult = dm
							use_info = clone
						end
						if (G.param_on("exp_chain") or G.param_on("marksman_on")) and pos_box then
							local ok_p, epos = pcall(Vector3Aux.unbox, pos_box)
							if ok_p and epos then
								local now = now_sec()
								local list = G.recent_explosions
								if type(list) ~= "table" then list = {}; G.recent_explosions = list end
								for i = #list, 1, -1 do
									if (now - list[i].t) > 0.25 then table.remove(list, i) end
								end
								if #list >= 16 then table.remove(list, 1) end
								list[#list + 1] = {
									x = epos.x,
									y = epos.y,
									z = epos.z,
									r = (tonumber(use_info.blast_radius) or 6.0) + 3.0,
									t = now,
								}
							end
						end
					end)
					return orig_ex(self, instigator, pos_box, use_info, ...)
				end
				exm._hb_cmod_exp = true
			end
		else
			all_done = false
		end

		-- 4. 走动中搓招（on_enter + update 双点保活）
		local css = rawget(_G, "CharacterStateStratagems")
		if type(css) == "table" and type(css.on_enter) == "function" then
			if not rawget(css, "_hb_cmod_strat") then
				local orig_se = css.on_enter
				css.on_enter = function(unit, ctx, ...)
					local r1, r2, r3 = orig_se(unit, ctx, ...)
					pcall(function()
						if not is_off() and G.param_on("strat_move_input") and type(ctx) == "table" and type(ctx.state) == "table" then
							ctx.state.wanted_move_speed = 2.6
						end
					end)
					return r1, r2, r3
				end
				if type(css.update) == "function" then
					local orig_su = css.update
					css.update = function(unit, ctx, ...)
						pcall(function()
							if not is_off() and G.param_on("strat_move_input") and type(ctx) == "table" and type(ctx.state) == "table" then
								ctx.state.wanted_move_speed = 2.6
							end
						end)
						return orig_su(unit, ctx, ...)
					end
				end
				css._hb_cmod_strat = true
			end
		else
			all_done = false
		end

		-- 4.5 搬运任务物允许疾跑 & 搬运减速倍率（0=健步如飞, 1=原版25%减速, 2=双倍减速；仅在仍处于搬运态时改速）
		local csc = rawget(_G, "CharacterStateCarry")
		if type(csc) == "table" and type(csc.update) == "function" then
			if not rawget(csc, "_hb_cmod_carry") then
				local orig_cu = csc.update
				csc.update = function(unit, ctx, dt, comp, ...)
					local r1, r2, r3 = orig_cu(unit, ctx, dt, comp, ...)
					safe_call("carry_update", function()
						if is_off() or type(ctx) ~= "table" or type(ctx.state) ~= "table" then return end
						local cs = ctx.state
						if cs.is_dropping or cs.carry_is_map then return end
						if cs.current_state ~= nil and cs.current_state ~= csc then return end
						local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
						if G.param_on("carry_sprint") and type(cs.input) == "table" and cs.input.sprint and not cs.carry_is_firing then
							cs.wanted_move_speed = (type(ci) == "table" and ci.move_speed_sprint_max) or 7
						end
						local cslow = tonumber(G.param("carry_slow", 1.0)) or 1.0
						if math.abs(cslow - 1.0) > 1e-3 and type(cs.wanted_move_speed) == "number" then
							local mult = clamp((1.0 - clamp(0.25 * cslow, 0.0, 0.75)) / 0.75, 0.33, 1.35)
							cs.wanted_move_speed = cs.wanted_move_speed * mult
						end
					end)
					return r1, r2, r3
				end
				csc._hb_cmod_carry = true
			end
		else
			all_done = false
		end

		-- 5. 搓招按错惩罚（只比对当前玩家可用战备）/ 移速倍率（拦截 mover.move_speed 防跨帧指数暴走）/ 共享命数池禁增援
		local cc = rawget(_G, "CharacterComponent")
		if type(cc) == "table" and type(cc.update_masters) == "function" then
			if not rawget(cc, "_hb_cmod_cc") then
				if type(cc.do_stratagem_input) == "function" then
					local orig_dsi = cc.do_stratagem_input
					cc.do_stratagem_input = function(self, unit, ctx, ...)
						local q = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.stratagems_queue
						local prev_len = type(q) == "table" and #q or 0
						local r1, r2, r3 = orig_dsi(self, unit, ctx, ...)
						safe_call("strat_mistake", function()
							if is_off() or type(q) ~= "table" or #q <= prev_len then return end
							local pen = tostring(G.param("strat_mistake", "none"))
							if pen == "none" then return end
							local ls = rawget(_G, "LoadoutSettings")
							if type(ls) ~= "table" or type(ls.check_stratagem) ~= "function" then return end
							local inv = EntityAux.state_master and EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")
							local slots = type(inv) == "table" and inv.stratagems or nil
							if type(slots) ~= "table" or #slots == 0 then return end
							local matched = false
							for _, slot in ipairs(slots) do
								if type(slot) == "table" and not slot.blocked
									and (not slot.uses_left or slot.uses_left > 0)
									and (slot.cooldown_timer or 0) <= 0 then
									local li = slot.loadout_info or (slot.id and type(ls.stratagems) == "table" and ls.stratagems[slot.id] or nil)
									if type(li) == "table" and type(li.combo) == "table" and ls.check_stratagem(li.combo, q) == #q then
										matched = true
										break
									end
								end
							end
							if not matched then
								for k = #q, 1, -1 do q[k] = nil end
								local st = current_game_state()
								if pen == "hurt" then
									safe_damage(unit, 20)
								elseif pen == "boom" then
									local ok_p, pos = pcall(Unit.world_position, unit, 0)
									if ok_p and pos then safe_explosion(st, pos, 260, 4.5, nil) end
								elseif pen == "patrol" and st and st.is_server == true then
									local ok_p, pos = pcall(Unit.world_position, unit, 0)
									if ok_p and pos then safe_spawn_ring(st, pos, 3, "rush", 6, 12) end
								end
							end
						end)
						return r1, r2, r3
					end
				end
				local orig_um = cc.update_masters
				cc.update_masters = function(self, entities, dt, ...)
					if not is_off() and type(entities) == "table" and type(self.queue_command_master) == "function" then
						local orig_qcm = self.queue_command_master
						local own_qcm = rawget(self, "queue_command_master")
						local st = current_game_state()
						self.queue_command_master = function(s, u, comp, cmd, val, ...)
							if comp == "mover" and cmd == "move_speed" and type(val) == "number" and val > 0 then
								local ok_p, prof = pcall(G.resolve_profile, st, u)
								if ok_p and type(prof) == "table" and math.abs((prof.speed_mult or 1.0) - 1.0) > 0.03 then
									val = val * prof.speed_mult
								end
							end
							return orig_qcm(s, u, comp, cmd, val, ...)
						end
						local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
						self.queue_command_master = own_qcm
						if not ok then
							log("cc_update_masters err: " .. tostring(r1))
							return nil
						end
						return r1, r2, r3
					end
					return orig_um(self, entities, dt, ...)
				end
				if type(cc.can_use_stratagem) == "function" then
					local orig_cus = cc.can_use_stratagem
					cc.can_use_stratagem = function(self, unit, strat_id, ...)
						local ok_b, blocked = pcall(function()
							if not is_off() and G.param_on("lives_pool_on") and G.lives_left ~= nil and G.lives_left <= 0 then
								local ls = rawget(_G, "LoadoutSettings")
								local s = type(ls) == "table" and type(ls.stratagems) == "table" and ls.stratagems[strat_id] or nil
								if type(s) == "table" and s.name == "stratagem_reinforce" then
									return true
								end
							end
							return false
						end)
						if ok_b and blocked then return false end
						return orig_cus(self, unit, strat_id, ...)
					end
				end
				cc._hb_cmod_cc = true
			end
		else
			all_done = false
		end

		-- 6. 禁战备干扰光环（EMP / 角色 no_strat / Boss / 任务点）
		local sda = rawget(_G, "StratagemsDisabledAreaComponent")
		if type(sda) == "table" and type(sda.is_unit_inside_any_area) == "function" then
			if not rawget(sda, "_hb_cmod_jam") then
				local orig_jam = sda.is_unit_inside_any_area
				sda.is_unit_inside_any_area = function(unit, em, ...)
					if orig_jam(unit, em, ...) then return true end
					if is_off() or not unit then return false end
					local ok, blocked = safe_call("jammer_aura", function()
						if G.param_on("emp_on") and (G.emp_active_until or 0) > now_sec() then return true end
						local st = current_game_state()
						if not st then return false end
						local prof = G.resolve_profile(st, unit)
						if prof.no_strat then return true end
						local aura = tostring(G.param("jammer_aura", "off"))
						if aura == "off" then return false end
						local upos = Unit.world_position(unit, 0)
						if (aura == "objective" or aura == "both") and type(st.mission_manager) == "table" then
							for _, obj in ipairs(st.mission_manager.objectives or {}) do
								if obj.state == "pending" and obj.name ~= "mission_objective_extract" and type(obj.position) == "table" and obj.position[1] then
									if Vector3.distance(upos, Vector3Aux.unbox(obj.position[1])) <= 15 then return true end
								end
							end
						end
						if (aura == "boss" or aura == "both") and type(st.entity_manager) == "table" then
							local enemies = st.entity_manager:get_slave_entities("enemy") or {}
							for eu in pairs(enemies) do
								if unit_alive(eu) and is_heavy_enemy(eu) then
									local ok_e, ep = pcall(Unit.world_position, eu, 0)
									if ok_e and ep and Vector3.distance(upos, ep) <= 22 then return true end
								end
							end
						end
						return false
					end)
					return ok and blocked or false
				end
				sda._hb_cmod_jam = true
			end
		else
			all_done = false
		end

		-- 7. 战备落点随机偏移（StratagemComponent）+ 空投仓真正落地瞬间核爆（HellpodComponent drop_state 1->2）
		local sc = rawget(_G, "StratagemComponent")
		if type(sc) == "table" and type(sc.spawn_stratagem_hellpod) == "function" then
			if not rawget(sc, "_hb_cmod_drop") then
				local orig_sh = sc.spawn_stratagem_hellpod
				sc.spawn_stratagem_hellpod = function(self, peer_id, pos, dir, strat_id, upg, owner_unit, ...)
					local use_pos = pos
					safe_call("strat_drop_hook", function()
						if is_off() or not pos then return end
						local scatter = tonumber(G.param("strat_scatter", 0)) or 0
						if scatter > 0 then
							local ang = math.random() * 6.283185
							local r = math.random() * scatter
							use_pos = Vector3(pos.x + math.cos(ang) * r, pos.y + math.sin(ang) * r, pos.z)
						end
					end)
					return orig_sh(self, peer_id, use_pos, dir, strat_id, upg, owner_unit, ...)
				end
				sc._hb_cmod_drop = true
			end
		else
			all_done = false
		end

		local hpc = rawget(_G, "HellpodComponent")
		if type(hpc) == "table" and type(hpc.update_masters) == "function" then
			if not rawget(hpc, "_hb_cmod_hp") then
				local orig_hp_um = hpc.update_masters
				hpc.update_masters = function(self, entities, dt, ...)
					local pre = nil
					safe_call("hellpod_pre", function()
						if not is_off() and G.param_on("hellpod_boom") and type(entities) == "table" then
							pre = {}
							for u, ctx in pairs(entities) do
								if type(ctx) == "table" and type(ctx.state) == "table" then
									pre[u] = ctx.state.drop_state
								end
							end
						end
					end)
					local r1, r2, r3 = orig_hp_um(self, entities, dt, ...)
					if pre then
						safe_call("hellpod_boom", function()
							local st = current_game_state()
							for u, prev_ds in pairs(pre) do
								local ctx = entities[u]
								local hs = type(ctx) == "table" and ctx.state or nil
								if prev_ds == 1 and type(hs) == "table" and hs.drop_state == 2 and hs.position then
									local ok_p, pos = pcall(Vector3Aux.unbox, hs.position)
									if ok_p and pos then
										safe_explosion(st, pos, 650, 7.5, nil)
									end
								end
							end
						end)
					end
					return r1, r2, r3
				end
				hpc._hb_cmod_hp = true
			end
		else
			all_done = false
		end

		-- 7.5 火箭/迫击炮台弹体追踪（供 turret_mode="safe" 拦截）& 地雷防误触（MineComponent.overlap_callback）
		local ltc = rawget(_G, "LauncherTurretComponent")
		if type(ltc) == "table" and type(ltc.do_fire) == "function" then
			if not rawget(ltc, "_hb_cmod_lt") then
				local orig_df = ltc.do_fire
				ltc.do_fire = function(self, unit, state, ...)
					if not is_off() and G.param("turret_mode", "vanilla") == "safe"
						and type(self.entity_spawner) == "table" and type(self.entity_spawner.spawn_entity) == "function" then
						local sp = self.entity_spawner
						local orig_se = sp.spawn_entity
						local own_se = rawget(sp, "spawn_entity")
						sp.spawn_entity = function(s, ...)
							local proj = orig_se(s, ...)
							if proj then pcall(function() G.turret_projectiles[proj] = true end) end
							return proj
						end
						local ok, r1, r2, r3 = pcall(orig_df, self, unit, state, ...)
						sp.spawn_entity = own_se
						if not ok then log("ltc_do_fire err: " .. tostring(r1)); return nil end
						return r1, r2, r3
					end
					return orig_df(self, unit, state, ...)
				end
				ltc._hb_cmod_lt = true
			end
		else
			all_done = false
		end

		local mc = rawget(_G, "MineComponent")
		if type(mc) == "table" and type(mc.overlap_callback) == "function" then
			if not rawget(mc, "_hb_cmod_mine") then
				local orig_ov = mc.overlap_callback
				mc.overlap_callback = function(self, user_data, actors, ...)
					local use_actors = actors
					local skip_all = false
					safe_call("mine_safe", function()
						if is_off() or not G.param_on("mine_safe") or type(actors) ~= "table" then return end
						local act_cls = rawget(_G, "Actor")
						local ea = rawget(_G, "EntityAux")
						if type(act_cls) ~= "table" or type(act_cls.unit) ~= "function" then return end
						local filtered = {}
						for _, a in ipairs(actors) do
							local ok_u, au = pcall(act_cls.unit, a)
							local skip = false
							if ok_u and au and unit_alive(au) then
								if is_player_unit(au) then
									skip = true
								elseif type(ea) == "table" and ea.has_component(au, "seat") then
									local sst = ea.state(au, "seat")
									if type(sst) == "table" and type(sst.seated_units) == "table" then
										for _, su in pairs(sst.seated_units) do
											if su and unit_alive(su) and is_player_unit(su) then
												skip = true
												break
											end
										end
									end
								end
							end
							if not skip then filtered[#filtered + 1] = a end
						end
						if #filtered == 0 then
							skip_all = true
						else
							use_actors = filtered
						end
					end)
					if skip_all then return end
					return orig_ov(self, user_data, use_actors, ...)
				end
				mc._hb_cmod_mine = true
			end
		else
			all_done = false
		end

		return all_done
	end

	local function install_hooks_inventory_and_weapons()
		local all_done = true

		-- 8. 战备冷却缩放（记录 pre_zero 防同战备多槽连乘 + 写 last_sync 并广播 rpc_stratagem_info）/ 投掷事件 / 跳包免消耗 / 弹药即生命 / 倒地主武器
		local ic = rawget(_G, "InventoryComponent")
		if type(ic) == "table" and type(ic.command_master) == "function" then
			if not rawget(ic, "_hb_cmod_inv") then
				local orig_icm = ic.command_master
				ic.command_master = function(self, unit, ctx, cmd, data, ...)
					if not is_off() then
						if cmd == "throw_stratagem" then
							local st = current_game_state()
							safe_call("throw_strat_ev", G.fire_event, "throw_strat", { state = st, unit = unit })
							local pre_zero = nil
							safe_call("cd_mult_pre", function()
								local slots = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.stratagems or nil
								if type(slots) == "table" then
									pre_zero = {}
									for i, s in ipairs(slots) do
										if type(s) == "table" and s.id == data and (tonumber(s.cooldown_timer) or 0) <= 0 then
											pre_zero[i] = true
										end
									end
								end
							end)
							local r1, r2, r3 = orig_icm(self, unit, ctx, cmd, data, ...)
							safe_call("cd_mult", function()
								if type(pre_zero) ~= "table" then return end
								local prof = G.resolve_profile(st, unit)
								if math.abs(prof.cd_mult - 1.0) > 0.03 and type(ctx) == "table" and type(ctx.state) == "table" and type(ctx.state.stratagems) == "table" then
									for i in pairs(pre_zero) do
										local s = ctx.state.stratagems[i]
										if type(s) == "table" and s.id == data and type(s.cooldown_timer) == "number" and s.cooldown_timer > 0 then
											local nv = s.cooldown_timer * prof.cd_mult
											if type(self.set_protected) == "function" then
												pcall(self.set_protected, self, s, "cooldown_timer", nv)
											else
												s.cooldown_timer = nv
											end
											s.last_sync = nv
											if type(self.trigger_rpc_event_to_others) == "function" then
												pcall(self.trigger_rpc_event_to_others, self, "rpc_stratagem_info", unit, i, s.id, s.upgrade_value or 0, nv)
											end
										end
									end
								end
							end)
							return r1, r2, r3
						elseif cmd == "jumped" and G.param_on("jump_inf") then
							-- 跳包无限充能：直接跳过消耗并补满使用次数
							safe_call("jump_inf_cmd", function()
								local bp = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.backpack or nil
								if bp and unit_alive(bp) and EntityAux.has_component(bp, "ammo_backpack") then
									local bs = EntityAux.state_master and EntityAux.state_master(bp, "ammo_backpack") or EntityAux.state(bp, "ammo_backpack")
									local max_u = type(bs) == "table" and type(bs.backpack_info) == "table" and bs.backpack_info.num_uses_max or 12
									queue_cmd(bp, "ammo_backpack", "set_uses", max_u)
								end
							end)
							return
						elseif cmd == "try_ammo_hint" and G.param_on("ammo_is_hp") then
							-- 弹药即生命：扣 25% 血量（至少 15）换当前武器 1 弹匣，1.5s 冷却防连刷
							safe_call("ammo_is_hp", function()
								if not unit_owned(unit) then return end
								local now = now_sec()
								if (now - (G.ammo_hp_cd[unit] or 0)) < 1.5 then return end
								local hi = safe_hp_info(unit)
								local inv = type(ctx) == "table" and ctx.state or nil
								local cw = type(inv) == "table" and inv.current_weapon or nil
								if hi and hi.hp > hi.max_hp * 0.3 and cw then
									if safe_refill_weapon(cw, 0) then
										G.ammo_hp_cd[unit] = now
										safe_damage(unit, math.max(15, hi.max_hp * 0.25))
									end
								end
							end)
						end
					end
					return orig_icm(self, unit, ctx, cmd, data, ...)
				end
				-- 修复原版 2 参数静态签名 can_switch_to_weapon(weapon_unit, only_sidearm)
				if type(ic.can_switch_to_weapon) == "function" then
					local orig_csw = ic.can_switch_to_weapon
					ic.can_switch_to_weapon = function(weapon_unit, only_sidearm, ...)
						local ok_d, allow_primary = safe_call("csw_downed", function()
							if not is_off() and G.param_on("downed_primary") and only_sidearm and weapon_unit and unit_alive(weapon_unit) then
								local ea = rawget(_G, "EntityAux")
								if type(ea) == "table" and ea.has_component(weapon_unit, "equipment") then
									local eq = ea.state(weapon_unit, "equipment")
									local w = type(eq) == "table" and eq.wielder or nil
									if w and unit_alive(w) and ea.has_component(w, "health") then
										local hs = ea.state(w, "health")
										if type(hs) == "table" and hs.is_downed then
											return true
										end
									end
								end
							end
							return false
						end)
						if ok_d and allow_primary then
							return orig_csw(weapon_unit, false, ...)
						end
						return orig_csw(weapon_unit, only_sidearm, ...)
					end
				end
				ic._hb_cmod_inv = true
			end
		else
			all_done = false
		end

		-- 8.2 真实换弹挂点：CharacterStateReload / CharacterStateDownedReload（换弹丢余弹 + ECA reload 事件）
		local function wrap_reload_state(cls_name, flag_key)
			local cls = rawget(_G, cls_name)
			if type(cls) ~= "table" or type(cls.on_enter) ~= "function" then
				return false
			end
			if not rawget(cls, flag_key) then
				local orig_re = cls.on_enter
				cls.on_enter = function(unit, ctx, ...)
					if not is_off() and G.param_on("reload_waste_mag") then
						safe_call("reload_waste_mag", function()
							local w = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.current_weapon or nil
							if w and unit_alive(w) and EntityAux.has_component(w, "firearm") then
								local ws = EntityAux.state_master and EntityAux.state_master(w, "firearm") or EntityAux.state(w, "firearm")
								if type(ws) == "table" and type(ws.rounds) == "number" and ws.rounds > 0
									and (type(ws.magazine_capacity) ~= "number" or ws.rounds < ws.magazine_capacity) then
									-- 通过 set_ammo 走 set_protected 清零余弹，避免触发反作弊且强制走空仓换弹时长
									EntityAux.queue_command_master(w, "firearm", "set_ammo", {
										num_rounds = 0,
										infinite_mags = ws.infinite_mags,
									})
								end
							end
						end)
					end
					local r1, r2, r3 = orig_re(unit, ctx, ...)
					if not is_off() then
						safe_call("reload_ev", G.fire_event, "reload", { state = current_game_state(), unit = unit })
					end
					return r1, r2, r3
				end
				cls[flag_key] = true
			end
			return true
		end
		if not wrap_reload_state("CharacterStateReload", "_hb_cmod_rel") then all_done = false end
		if not wrap_reload_state("CharacterStateDownedReload", "_hb_cmod_drel") then all_done = false end

		-- 8.3 倒地允许使用主武器（阻止倒地强制切副武器 + 倒地站/爬状态允许切回主武器）
		local dkd = rawget(_G, "CharacterStateDownedKnockedDown")
		if type(dkd) == "table" and type(dkd.on_enter) == "function" then
			if not rawget(dkd, "_hb_cmod_dp") then
				local orig_kd = dkd.on_enter
				dkd.on_enter = function(unit, ctx, ...)
					local keep_primary = false
					local ea = rawget(_G, "EntityAux")
					pcall(function()
						if not is_off() and G.param_on("downed_primary") and type(ea) == "table" then
							local inv = ea.state_master and ea.state_master(unit, "inventory") or ea.state(unit, "inventory")
							local cw = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.current_weapon or nil
							keep_primary = type(inv) == "table" and inv.primary_weapon and unit_alive(inv.primary_weapon)
								and (cw == inv.primary_weapon)
						end
					end)
					if keep_primary and type(ea) == "table" and type(ea.queue_command_master) == "function" then
						local orig_eq = ea.queue_command_master
						local own_eq = rawget(ea, "queue_command_master")
						ea.queue_command_master = function(u, comp, cmd, data, ...)
							if u == unit and comp == "inventory" and cmd == "wield"
								and type(data) == "table" and data.force == true and data.weapon == "sidearm_weapon" then
								return
							end
							return orig_eq(u, comp, cmd, data, ...)
						end
						local ok, r1, r2, r3 = pcall(orig_kd, unit, ctx, ...)
						ea.queue_command_master = own_eq
						if not ok then log("dkd_on_enter err: " .. tostring(r1)); return nil end
						return r1, r2, r3
					end
					return orig_kd(unit, ctx, ...)
				end
				dkd._hb_cmod_dp = true
			end
		else
			all_done = false
		end

		local function wrap_downed_switch(cls_name, flag_key)
			local cls = rawget(_G, cls_name)
			if type(cls) ~= "table" or type(cls.update) ~= "function" then
				return false
			end
			if not rawget(cls, flag_key) then
				local orig_du = cls.update
				cls.update = function(unit, ctx, ...)
					local r1, r2, r3 = orig_du(unit, ctx, ...)
					if not is_off() and G.param_on("downed_primary") then
						safe_call("downed_switch", function()
							if type(ctx) ~= "table" or type(ctx.state) ~= "table" then return end
							if ctx.state.current_state ~= cls then return end
							local sw = type(ctx.state.input) == "table" and ctx.state.input.switch_weapon or nil
							local inv = ctx.state.inventory_state
							local ic_cls = rawget(_G, "InventoryComponent")
							local csm = rawget(_G, "CharacterStateMachine")
							local dsw = rawget(_G, "CharacterStateDownedSwitchWeapon")
							local ls = rawget(_G, "LoadoutSettings")
							if not sw or type(inv) ~= "table" or type(ic_cls) ~= "table" or type(csm) ~= "table" or type(dsw) ~= "table" then return end
							if ic_cls.can_switch_weapon(sw, inv) then
								local slot_name = ic_cls.get_new_weapon(sw, inv)
								if slot_name == "primary_weapon" and unit_alive(inv.primary_weapon) then
									local cfg = type(ls) == "table" and type(ls.get_upgraded_settings) == "function"
										and ls.get_upgraded_settings(inv.primary_weapon) or nil
									local is_sword = type(cfg) == "table" and type(cfg.weapon_info) == "table"
										and type(cfg.weapon_info.attributes) == "table" and cfg.weapon_info.attributes.sword == true
									if not is_sword then
										csm.change_state(unit, ctx, dsw)
									end
								end
							end
						end)
					end
					return r1, r2, r3
				end
				cls[flag_key] = true
			end
			return true
		end
		if not wrap_downed_switch("CharacterStateDownedIdle", "_hb_cmod_dp") then all_done = false end
		if not wrap_downed_switch("CharacterStateDownedCrawl", "_hb_cmod_dp") then all_done = false end

		-- 9. 激光永不过热 / 过热自爆（BeamweaponComponent）
		local bw = rawget(_G, "BeamweaponComponent")
		if type(bw) == "table" and type(bw.update_masters) == "function" then
			if not rawget(bw, "_hb_cmod_bw") then
				local orig_bw = bw.update_masters
				bw.update_masters = function(self, entities, dt, ...)
					local r1, r2, r3 = orig_bw(self, entities, dt, ...)
					if not is_off() and type(entities) == "table" and (G.param_on("laser_no_heat") or G.param_on("laser_overheat_boom")) then
						safe_call("beamweapon", function()
							local st = current_game_state()
							for u, ctx in pairs(entities) do
								local bs = type(ctx) == "table" and ctx.state or nil
								if type(bs) == "table" and type(bs.heat) == "number" then
									if G.param_on("laser_no_heat") then
										bs.heat = 0
										bs.overheated = false
										bs.was_overheated = false
										bs.reloadable = false
									elseif G.param_on("laser_overheat_boom") and bs.heat >= 0.99 and not bs._hb_boom_cd then
										bs._hb_boom_cd = true
										local ok_p, pos = pcall(Unit.world_position, u, 0)
										if ok_p and pos then safe_explosion(st, pos, 450, 5.5, nil) end
									elseif bs.heat < 0.5 then
										bs._hb_boom_cd = nil
									end
								end
							end
						end)
					end
					return r1, r2, r3
				end
				bw._hb_cmod_bw = true
			end
		else
			all_done = false
		end

		-- 9.5 真实武器表 & 敌军群集表热改（替代不存在的 _G.WeaponSettings / _G.EnemySettings）
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
			if not rawget(ls, "_hb_cmod_gus") then
				local orig_gus = ls.get_upgraded_settings
				ls.get_upgraded_settings = function(unit, upg, ...)
					local cfg = orig_gus(unit, upg, ...)
					if type(cfg) == "table" and not is_off() then
						if G.param_on("enemy_dense") then pcall(apply_enemy_dense_table, cfg) end
						if weapon_mods_active() then pcall(apply_weapon_mod_table, cfg) end
					end
					return cfg
				end
				ls._hb_cmod_gus = true
			end
		else
			all_done = false
		end

		local fm = rawget(_G, "FlockingModule")
		if type(fm) == "table" and type(fm.calculate_steering) == "function" then
			if not rawget(fm, "_hb_cmod_flock") then
				local orig_cs = fm.calculate_steering
				fm.calculate_steering = function(self, pos, unit, ctx, ...)
					if not is_off() and G.param_on("enemy_dense") then
						safe_call("flock_dense", function()
							if type(ctx) == "table" and type(ctx.state) == "table" and type(ctx.state.cached_settings) == "table" then
								local orig_fl = G.orig_flocking
								for _, s in pairs(ctx.state.cached_settings) do
									if type(s) == "table" and type(s.flocking_info) == "table"
										and not (type(orig_fl) == "table" and orig_fl[s.flocking_info]) then
										apply_enemy_dense_table(s)
									end
								end
							end
						end)
					end
					return orig_cs(self, pos, unit, ctx, ...)
				end
				fm._hb_cmod_flock = true
			end
		else
			all_done = false
		end

		local fc = rawget(_G, "FirearmComponent")
		if type(fc) == "table" and type(fc.update_masters) == "function" then
			if not rawget(fc, "_hb_cmod_fc") then
				if type(fc.setup_master) == "function" then
					local orig_fsm = fc.setup_master
					fc.setup_master = function(self, u, ctx, arg, ...)
						pcall(function()
							G.weapon_setup_arg[u] = arg
							G.weapon_synced_m[u] = G.weapon_mod_gen
						end)
						return orig_fsm(self, u, ctx, arg, ...)
					end
				end
				if type(fc.setup_slave) == "function" then
					local orig_fss = fc.setup_slave
					fc.setup_slave = function(self, u, ctx, arg, ...)
						pcall(function()
							G.weapon_setup_arg[u] = arg
							G.weapon_synced_s[u] = G.weapon_mod_gen
						end)
						return orig_fss(self, u, ctx, arg, ...)
					end
				end
				local orig_fum = fc.update_masters
				fc.update_masters = function(self, entities, dt, ...)
					safe_call("fc_sync_m", function()
						local gen = G.weapon_mod_gen or 0
						if gen > 0 and type(entities) == "table" and type(self.reload_master) == "function" then
							for u, ctx in pairs(entities) do
								if G.weapon_synced_m[u] ~= gen then
									G.weapon_synced_m[u] = gen
									local ok_r = pcall(self.reload_master, self, u, ctx, G.weapon_setup_arg[u])
									if ok_r and type(ctx) == "table" and type(ctx.state) == "table" then
										local ws = ctx.state
										if type(ws.rounds) == "number" and type(ws.magazine_capacity) == "number"
											and ws.rounds > ws.magazine_capacity then
											if type(self.set_protected) == "function" then
												pcall(self.set_protected, self, ws, "rounds", ws.magazine_capacity)
											else
												ws.rounds = ws.magazine_capacity
											end
										end
										if not ws.is_reloading and type(ws.weapon_info) == "table"
											and type(ws.weapon_info.reload_duration) == "number" then
											ws.reload_duration = ws.weapon_info.reload_duration
										end
									end
								end
							end
						end
					end)
					return orig_fum(self, entities, dt, ...)
				end
				if type(fc.update_slaves) == "function" then
					local orig_fus = fc.update_slaves
					fc.update_slaves = function(self, entities, dt, ...)
						safe_call("fc_sync_s", function()
							local gen = G.weapon_mod_gen or 0
							if gen > 0 and type(entities) == "table" and type(self.reload_slave) == "function" then
								for u, ctx in pairs(entities) do
									if G.weapon_synced_s[u] ~= gen then
										G.weapon_synced_s[u] = gen
										pcall(self.reload_slave, self, u, ctx, G.weapon_setup_arg[u])
									end
								end
							end
						end)
						return orig_fus(self, entities, dt, ...)
					end
				end
				fc._hb_cmod_fc = true
			end
		else
			all_done = false
		end

		-- 10. 载具移速倍率（拦截 mover.move_speed 防每帧指数暴走）+ 共享命数池载具内禁增援
		local vc = rawget(_G, "VehicleComponent")
		if type(vc) == "table" and type(vc.update_masters) == "function" then
			if not rawget(vc, "_hb_cmod_veh") then
				local orig_vm = vc.update_masters
				vc.update_masters = function(self, entities, dt, ...)
					local vm = tonumber(G.param("veh_speed_mult", 1.0)) or 1.0
					if not is_off() and math.abs(vm - 1.0) > 0.03 and type(entities) == "table" and type(self.queue_command_master) == "function" then
						local mult = clamp(vm, 0.5, 2.5)
						local orig_qcm = self.queue_command_master
						local own_qcm = rawget(self, "queue_command_master")
						self.queue_command_master = function(s, u, comp, cmd, val, ...)
							if comp == "mover" and cmd == "move_speed" and type(val) == "number" and val > 0 then
								val = val * mult
							end
							return orig_qcm(s, u, comp, cmd, val, ...)
						end
						local ok, r1, r2, r3 = pcall(orig_vm, self, entities, dt, ...)
						self.queue_command_master = own_qcm
						if not ok then log("vc_update_masters err: " .. tostring(r1)); return nil end
						return r1, r2, r3
					end
					return orig_vm(self, entities, dt, ...)
				end
				if type(vc.can_use_stratagem) == "function" then
					local orig_vcus = vc.can_use_stratagem
					vc.can_use_stratagem = function(self, unit, strat_id, ...)
						local ok_b, blocked = pcall(function()
							if not is_off() and G.param_on("lives_pool_on") and G.lives_left ~= nil and G.lives_left <= 0 then
								local ls_cls = rawget(_G, "LoadoutSettings")
								local s = type(ls_cls) == "table" and type(ls_cls.stratagems) == "table" and ls_cls.stratagems[strat_id] or nil
								if type(s) == "table" and s.name == "stratagem_reinforce" then
									return true
								end
							end
							return false
						end)
						if ok_b and blocked then return false end
						return orig_vcus(self, unit, strat_id, ...)
					end
				end
				vc._hb_cmod_veh = true
			end
		else
			all_done = false
		end

		return all_done
	end

	local function install_hooks_combat_and_world()
		local all_done = true

		-- 11. 样本拾取事件 & 样本黑市（校验 enabled true->false 防止重复计数，并传拾取者 unit）
		local rsp = rawget(_G, "ResearchSamplePickupComponent")
		if type(rsp) == "table" and type(rsp.command_master) == "function" then
			if not rawget(rsp, "_hb_cmod_rsp") then
				local orig_rsp = rsp.command_master
				rsp.command_master = function(self, unit, ctx, cmd, data, ...)
					local was_enabled = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.enabled == true
					local r1, r2, r3 = orig_rsp(self, unit, ctx, cmd, data, ...)
					if not is_off() and cmd == "interact" and was_enabled
						and type(ctx) == "table" and type(ctx.state) == "table" and not ctx.state.enabled then
						safe_call("sample_pickup", function()
							local st = current_game_state()
							G.sample_count = (G.sample_count or 0) + 1
							if G.param_on("sample_shop") and (G.sample_count % 3 == 0) then
								for _, av in ipairs(all_alive_avatars(st)) do
									local hi = safe_hp_info(av)
									safe_heal(av, (hi and hi.max_hp or 100))
									safe_reduce_cd(st, av, 15)
								end
							end
							local picker = (data and is_player_unit(data)) and data or nil
							G.fire_event("pickup_sample", { state = st, unit = picker })
						end)
					end
					return r1, r2, r3
				end
				rsp._hb_cmod_rsp = true
			end
		else
			all_done = false
		end

		-- 12. 伤害结算（支持 do_damage + request_do_damage / PlayerParamsMod.god 协同 / marksman 排除爆炸 / 全程异常兜底）
		local hc = rawget(_G, "HealthComponent")
		if type(hc) == "table" and type(hc.command_master) == "function" then
			if not rawget(hc, "_hb_cmod_wrapped") then
				local orig_cm = hc.command_master
				hc.command_master = function(self, unit, ctx, cmd, data, ...)
					local st = current_game_state()
					local pre_hs = type(ctx) == "table" and ctx.state or nil
					local was_alive = type(pre_hs) == "table" and (pre_hs.hitpoints_real or pre_hs.hitpoints or 1) > (pre_hs.constitution or 0)
					local was_up = type(pre_hs) == "table" and (pre_hs.hitpoints_real or pre_hs.hitpoints or 1) > 0
					local exp_kill_flag = false
					local pp_god = nil

					local ok_pre, abort_dmg = safe_call("health_pre", function()
						if is_off() or type(data) ~= "table" then return false end
						if cmd == "request_do_damage" and is_player_unit(unit) then
							if G.is_brief_god() then return true end
							if unit_owned(unit) then
								local ppm = rawget(_G, "PlayerParamsMod")
								if type(ppm) == "table" and type(ppm.god) == "string" and ppm.god ~= "false" and ppm.god ~= "" then
									pp_god = ppm.god
								end
							end
							local req_owner = data.owner_unit
							if req_owner and req_owner ~= unit and is_player_unit(req_owner) then
								if tostring(G.param("potato_pass_mode", "touch")) == "melee_or_touch" and req_owner == G.potato_holder then
									G.potato_holder = unit
								end
								if G.param_on("heal_bullets") and type(data.damage_hitpoints) == "number" and data.damage_hitpoints > 0 then
									safe_heal(unit, data.damage_hitpoints * 0.65)
									return true
								end
								local ffm = G.ff_mult()
								if ffm <= 0 then
									return true
								elseif math.abs(ffm - 1.0) > 1e-4 and type(data.damage_hitpoints) == "number" then
									data.damage_hitpoints = data.damage_hitpoints * ffm
									local rd = type(pre_hs) == "table" and type(pre_hs.requested_damage) == "table" and pre_hs.requested_damage[req_owner] or nil
									if type(rd) == "table" and type(rd.predicted_damage_hitpoints) == "number" then
										rd.predicted_damage_hitpoints = rd.predicted_damage_hitpoints * ffm
									end
								end
							end
							return false
						elseif cmd == "do_damage" and not data._hb_internal then
							local ea = rawget(_G, "EntityAux")
							local is_p = is_player_unit(unit)
							local is_e = is_enemy_unit(unit)
							local attacker = data.owner_unit or data.attacker_unit
							local dt_scale = (type(data.delta_time) == "number" and data.delta_time > 0) and data.delta_time or 1.0

							if is_p then
								if G.is_brief_god() then return true end
								if unit_owned(unit) then
									local ppm = rawget(_G, "PlayerParamsMod")
									if type(ppm) == "table" and type(ppm.god) == "string" and ppm.god ~= "false" and ppm.god ~= "" then
										pp_god = ppm.god
									end
								end

								-- 炮台智能防误伤（覆盖 turret / launcher_turret / tesla / melee_turret 及炮台发射弹体）/ 地雷不炸队友
								local att = data.attacker_unit
								if att then
									if G.param("turret_mode", "vanilla") == "safe" then
										if G.turret_projectiles[att] then return true end
										if unit_alive(att) and type(ea) == "table"
											and (ea.has_component(att, "turret") or ea.has_component(att, "launcher_turret")
												or ea.has_component(att, "tesla") or ea.has_component(att, "melee_turret")) then
											return true
										end
									end
									if G.param_on("mine_safe") and unit_alive(att) and type(ea) == "table" and ea.has_component(att, "mine") then
										return true
									end
								end

								-- 友军伤害：治疗弹（乘 dt_scale 防激光/火瞬回满）/ 友伤倍率 / 山芋打队友传递
								if attacker and attacker ~= unit and is_player_unit(attacker) then
									if tostring(G.param("potato_pass_mode", "touch")) == "melee_or_touch" and attacker == G.potato_holder then
										G.potato_holder = unit
									end
									if G.param_on("heal_bullets") and type(data.power) == "number" and data.power > 0 then
										safe_heal(unit, data.power * dt_scale * 0.65)
										return true
									end
									local ffm = G.ff_mult()
									if ffm <= 0 then return true
									elseif math.abs(ffm - 1.0) > 1e-4 and type(data.power) == "number" then
										data.power = data.power * ffm
									end
								end

								-- 角色与绑定受击倍率
								local prof = G.resolve_profile(st, unit)
								if math.abs(prof.dmg_taken - 1.0) > 0.02 and type(data.power) == "number" then
									data.power = data.power * prof.dmg_taken
								end

								-- M3-09：PlayerParamsMod 无敌模式（god=="true"）下跳过伤害转嫁、反伤与受击事件，避免无敌者牵连队友
								local god_immune = (pp_god == "true")

								-- 护卫光环：dr_35 / bodyguard_share（持续伤害按 dt_scale 换算单帧伤害）
								local ga_rad = tonumber(G.param("guard_aura_range", 0)) or 0
								local ga_eff = tostring(G.param("guard_aura_effect", "none"))
								if G.param_on("vip_mode") and G.vip_unit and unit_alive(G.vip_unit) and ga_rad > 0 and type(data.power) == "number" then
									local ok_vp, vp = pcall(Unit.world_position, G.vip_unit, 0)
									if ok_vp and vp then
										if ga_eff == "dr_35" then
											local ok_up, up = pcall(Unit.world_position, unit, 0)
											if ok_up and up and Vector3.distance(up, vp) <= ga_rad then
												data.power = data.power * 0.65
											end
										elseif ga_eff == "bodyguard_share" and not god_immune and unit == G.vip_unit and not data._hb_guard_redir then
											local best_g, best_d = nil, ga_rad
											for _, av in ipairs(all_alive_avatars(st)) do
												if av ~= G.vip_unit then
													local ok_g, gp = pcall(Unit.world_position, av, 0)
													if ok_g and gp then
														local d = Vector3.distance(vp, gp)
														if d <= best_d then best_d, best_g = d, av end
													end
												end
											end
											if best_g then
												local half = data.power * 0.5
												data.power = half
												safe_damage(best_g, half * dt_scale, { _hb_guard_redir = true })
											end
										end
									end
								end

								if not god_immune then
									-- 荆棘反伤（乘 dt_scale 防持续伤害 60 倍反伤）
									if prof.thorns_pct > 0 and not data._hb_thorns and attacker and attacker ~= unit and is_enemy_unit(attacker) and type(data.power) == "number" then
										safe_damage(attacker, data.power * dt_scale * prof.thorns_pct / 100.0, { owner_unit = unit, attacker_unit = unit, _hb_thorns = true })
									end

									-- 血量链接（伤害均摊，乘 dt_scale 防火焰/毒持续伤害秒杀队友）
									if G.param("hp_link", "off") == "share" and not data._hb_shared and type(data.power) == "number" and (data.power * dt_scale) > 2 then
										local avs = all_alive_avatars(st)
										if #avs > 1 then
											local split_d = data.power / #avs
											data.power = split_d
											for _, other in ipairs(avs) do
												if other ~= unit then safe_damage(other, split_d * dt_scale, { _hb_shared = true }) end
											end
										end
									end

									G.hit_counts[unit] = (G.hit_counts[unit] or 0) + 1
									G.fire_event("take_damage", { state = st, unit = unit })
									if G.vip_unit and unit == G.vip_unit then
										G.fire_event("vip_damaged", { state = st, unit = unit })
									end
								end
							elseif is_e then
								exp_kill_flag = is_explosion_damage(unit, data)
								local mult = G.dmg_mult()
								if attacker and is_player_unit(attacker) then
									local aprof = G.resolve_profile(st, attacker)
									mult = mult * aprof.dmg_mult

									-- 护卫贴近 VIP 增伤 50%
									if G.param_on("vip_mode") and G.vip_unit and attacker ~= G.vip_unit
										and tostring(G.param("guard_aura_effect", "none")) == "dmg_boost" then
										local ga_rad = tonumber(G.param("guard_aura_range", 0)) or 0
										if ga_rad > 0 then
											local ok_d, d = pcall(function()
												return Vector3.distance(Unit.world_position(attacker, 0), Unit.world_position(G.vip_unit, 0))
											end)
											if ok_d and d <= ga_rad then mult = mult * 1.5 end
										end
									end

									-- 残血狂暴
									if aprof.berserk_low_hp > 0 then
										local ahi = safe_hp_info(attacker)
										if ahi then
											local missing = clamp(1.0 - ahi.hp / ahi.max_hp, 0, 1)
											mult = mult * (1.0 + missing * aprof.berserk_low_hp / 100.0)
										end
									end

									-- 精确打击（排除手雷/红战备爆炸误吃暴击，使用原版 WeaponUtility.CRITICAL_ANGLE；若原版 marksman 已生效则不重复乘算）
									local hp_ref = rawget(_G, "HellBoxPlay")
									local hp_mm = type(hp_ref) == "table" and type(hp_ref.self_on) == "function" and hp_ref.self_on("marksman")
									if G.param_on("marksman_on") and not hp_mm and not exp_kill_flag then
										local wu = rawget(_G, "WeaponUtility")
										local crit_ang = (type(wu) == "table" and type(wu.CRITICAL_ANGLE) == "number") and wu.CRITICAL_ANGLE or math.rad(22.5)
										local m_crit = clamp(tonumber(G.param("marksman_crit", 2.0)) or 2.0, 0.5, 8.0)
										local m_body = clamp(tonumber(G.param("marksman_body", 0.0)) or 0.0, 0.0, 3.0)
										local is_center = type(data.angle_incidence) == "number" and math.abs(data.angle_incidence) <= crit_ang
										mult = mult * (is_center and m_crit or m_body)
									end

									-- 背刺增伤
									local bsm = tonumber(G.param("backstab_mult", 1.0)) or 1.0
									if bsm > 1.05 and type(data.angle_hit) == "number" and math.abs(data.angle_hit) > 2.1 then
										mult = mult * bsm
									end

									-- 弹匣最后一发超伤（FirearmComponent 在命中前已先扣 1 发，真正最后一发 rounds == 0 且未换弹）
									local lrm = tonumber(G.param("last_round_mult", 1.0)) or 1.0
									if lrm > 1.05 then
										pcall(function()
											local inv = EntityAux.state(attacker, "inventory")
											local w = type(inv) == "table" and inv.current_weapon
											if w and unit_alive(w) and EntityAux.has_component(w, "firearm") then
												local ws = EntityAux.state_master and EntityAux.state_master(w, "firearm") or EntityAux.state(w, "firearm")
												if type(ws) == "table" and ws.rounds == 0 and not ws.is_reloading then
													mult = mult * lrm
												end
											end
										end)
									end
								end

								local eprof = G.resolve_profile(st, unit)
								mult = mult * eprof.dmg_taken

								if math.abs(mult - 1.0) > 1e-3 and type(data.power) == "number" then
									data.power = data.power * mult
								end

								-- 越打越大
								G.hit_counts[unit] = (G.hit_counts[unit] or 0) + 1
								if eprof.grow_on_hit > 0 and unit_alive(unit) then
									safe_scale(unit, eprof.scale)
								end

								-- 受击闪现（校验碰撞体 mover_fits_at + 同步 Mover 位置，防止穿墙卡死）
								if eprof.blink_pct > 0 and unit_alive(unit)
									and ((type(st) == "table" and st.is_server == true) or unit_owned(unit)) then
									local now = now_sec()
									if (G.blink_cd[unit] or 0) < now and math.random(1, 100) <= eprof.blink_pct then
										G.blink_cd[unit] = now + 3.0
										pcall(function()
											local p = Unit.world_position(unit, 0)
											local chosen = nil
											local has_fit = type(Unit.mover_fits_at) == "function"
											for _ = 1, 4 do
												local ang = math.random() * 6.283185
												local cand = Vector3(p.x + math.cos(ang) * 4.5, p.y + math.sin(ang) * 4.5, p.z)
												if not has_fit or Unit.mover_fits_at(unit, 0, cand) then
													chosen = cand
													break
												end
											end
											if chosen then
												local mover_cls = rawget(_G, "Mover")
												if type(Unit.mover) == "function" and type(mover_cls) == "table" and type(mover_cls.set_position) == "function" then
													local mv = Unit.mover(unit)
													if mv then mover_cls.set_position(mv, chosen) end
												end
												queue_cmd(unit, "mover", "position", Vector3Aux.box({ x = 0, y = 0, z = 0 }, chosen))
												Unit.set_local_position(unit, 0, chosen)
											end
										end)
									end
								end

								local hit_player = (attacker and is_player_unit(attacker)) and attacker or nil
								G.fire_event("hit_enemy", { state = st, unit = hit_player })
							end
						end
						return false
					end)
					if ok_pre and abort_dmg == true then return end

					local r1, r2, r3 = orig_cm(self, unit, ctx, cmd, data, ...)

					-- 后置判定（覆盖 do_damage 与 request_do_damage）：一击必杀 / 倒地事件 / 真实击杀事件
					if (cmd == "do_damage" or cmd == "request_do_damage") and not is_off() and type(pre_hs) == "table" then
						safe_call("health_post", function()
							local hp_now = pre_hs.hitpoints_real or pre_hs.hitpoints or 1
							local cons = pre_hs.constitution or 0
							local dmg_owner = (type(data) == "table" and data.owner_unit) or pre_hs.last_damage_owner_unit
							local dmg_attacker = (type(data) == "table" and data.attacker_unit) or pre_hs.last_damage_attacker_unit
							if is_player_unit(unit) and was_up and hp_now <= 0 and hp_now > cons then
								if G.param_on("no_downed") and pp_god ~= "heal" and pp_god ~= "true" then
									-- 走原版 set_hitpoints 命令通道触发完整的 update_stats + on_killed 死亡流程
									pcall(orig_cm, self, unit, ctx, "set_hitpoints", {
										new_hitpoints = cons - 1,
										owner_unit = dmg_owner,
										attacker_unit = dmg_attacker,
									})
									hp_now = pre_hs.hitpoints_real or (cons - 1)
								else
									G.fire_event("downed", { state = st, unit = unit })
									if G.vip_unit and unit == G.vip_unit then
										G.fire_event("vip_downed", { state = st, unit = unit })
									end
								end
							end
							if was_alive and hp_now <= cons then
								safe_call("on_killed", handle_unit_killed, st, unit, dmg_attacker, dmg_owner, exp_kill_flag)
							end
						end)
					end

					return r1, r2, r3
				end
				hc._hb_cmod_wrapped = true
			end
		else
			all_done = false
		end

		-- 13. 退图立即清缓存 / 共享命数池（兼容 HellBoxStrong 复活币双嵌套序 + 备份 infinite_respawns）/ 任务完成 / 客机击杀计时
		local sg = rawget(_G, "StateGame")
		if type(sg) == "table" and type(sg.on_exit) == "function" and type(sg.on_player_death) == "function" then
			if not rawget(sg, "_hb_cmod_sg") then
				local orig_exit = sg.on_exit
				sg.on_exit = function(self, ...)
					pcall(G.reset_session, true)
					G.session_gl = nil
					return orig_exit(self, ...)
				end
				local orig_pd = sg.on_player_death
				sg.on_player_death = function(self, unit, ...)
					local hs = rawget(_G, "HellBoxStrong")
					local prev_resets = (type(hs) == "table" and tonumber(hs.resets)) or 0
					local coin_outer = (type(hs) == "table" and hs.coin_reviving ~= nil and hs.coin_reviving == unit)
					local was_zero_after_pre = false
					safe_call("lives_pool_pre", function()
						if is_off() or not G.param_on("lives_pool_on") or G.lives_left == nil then return end
						if coin_outer then
							-- 强援复活币在外层触发：只把临时补给的 lives_left 归回 0，保留其刚写入的 extra_lives 放行复活
							if G.lives_left > 0 then
								G.lives_left = G.lives_left - 1
							end
							return
						end
						local is_solo = type(self.get_active_players) == "function" and #(self:get_active_players() or {}) == 1
						if G.lives_left <= 0 then
							was_zero_after_pre = true
							if G.orig_infinite_respawns == nil and self.infinite_respawns ~= nil then
								G.orig_infinite_respawns = self.infinite_respawns
							end
							self.infinite_respawns = false
							if type(self.set_extra_lives) == "function" then
								for _, p in ipairs(self.players or {}) do
									if p.player_go and p.player_go:exists() and p.extra_lives_protected and (p.extra_lives or 0) > 0 then
										pcall(self.set_extra_lives, self, p, 0)
									end
								end
							end
						else
							if is_solo and type(self.set_extra_lives) == "function" then
								for _, p in ipairs(self.players or {}) do
									if p.player_go and p.player_go:exists() and p.extra_lives_protected and p.extra_lives ~= G.lives_left then
										pcall(self.set_extra_lives, self, p, G.lives_left)
									end
								end
							end
							G.lives_left = G.lives_left - 1
						end
					end)
					local r1, r2, r3 = orig_pd(self, unit, ...)
					safe_call("lives_pool_post", function()
						if not coin_outer and was_zero_after_pre and not is_off() and G.param_on("lives_pool_on") and G.lives_left ~= nil and type(hs) == "table" then
							-- 强援复活币在内层触发：花币临时补了 lives_left=1 并已在本帧被原版复活消耗，归回 0 防多送 1 条命
							local new_resets = tonumber(hs.resets) or 0
							if new_resets > prev_resets and G.lives_left > 0 then
								G.lives_left = G.lives_left - 1
							end
						end
					end)
					return r1, r2, r3
				end
				if type(sg.on_stratagem_pre_activated) == "function" then
					local orig_spa = sg.on_stratagem_pre_activated
					sg.on_stratagem_pre_activated = function(self, strat, pos, owner_unit, strat_unit, ...)
						local ok_a, aborted = safe_call("lives_pool_abort_reinforce", function()
							if not is_off() and self.is_server == true and G.param_on("lives_pool_on")
								and G.lives_left ~= nil and G.lives_left <= 0
								and type(strat) == "table" and strat.name == "stratagem_reinforce" then
								if strat_unit and unit_alive(strat_unit) then
									local ea = rawget(_G, "EntityAux")
									local qfn = type(ea) == "table" and (ea.queue_command or ea.queue_command_master) or nil
									if type(qfn) == "function" then
										pcall(qfn, strat_unit, "stratagem", "abort")
									end
								end
								return true
							end
							return false
						end)
						if ok_a and aborted then return end
						return orig_spa(self, strat, pos, owner_unit, strat_unit, ...)
					end
				end
				if type(sg.on_objective_completed) == "function" then
					local orig_oc = sg.on_objective_completed
					sg.on_objective_completed = function(self, ...)
						local r1, r2, r3 = orig_oc(self, ...)
						if not is_off() then
							safe_call("obj_complete", function()
								G.fire_event("obj_complete", { state = self })
								if G.param_on("lives_pool_on") and G.lives_left ~= nil and type(self.set_extra_lives) == "function" then
									local ok_ap, act = pcall(self.get_active_players, self)
									if ok_ap and type(act) == "table" and #act == 1 then
										for _, p in ipairs(self.players or {}) do
											if p.player_go and p.player_go:exists() and p.extra_lives_protected and p.extra_lives ~= G.lives_left then
												pcall(self.set_extra_lives, self, p, G.lives_left)
											end
										end
									end
								end
							end)
						end
						return r1, r2, r3
					end
				end
				if type(sg.on_killed) == "function" then
					local orig_ok = sg.on_killed
					sg.on_killed = function(self, unit, attacker, owner, ...)
						pcall(function()
							if not is_off() and unit and is_enemy_unit(unit) then
								G.last_kill_at = now_sec()
							end
						end)
						return orig_ok(self, unit, attacker, owner, ...)
					end
				end
				if type(sg.rpc_add_to_stat) == "function" then
					local orig_rats = sg.rpc_add_to_stat
					sg.rpc_add_to_stat = function(self, sender, player_unit, killed_unit, attacker_unit, stat_name, ...)
						pcall(function()
							if not is_off() and stat_name == "kills" then
								G.last_kill_at = now_sec()
							end
						end)
						return orig_rats(self, sender, player_unit, killed_unit, attacker_unit, stat_name, ...)
					end
				end
				sg._hb_cmod_sg = true
			end
		else
			all_done = false
		end

		-- 14. 真实撤离倒计时（ExtractBeaconComponent，同步客机 RPC 与房主本机 slave HUD）& 占点/防守速度
		local ebc = rawget(_G, "ExtractBeaconComponent")
		if type(ebc) == "table" and type(ebc.update_masters) == "function" then
			if not rawget(ebc, "_hb_cmod_ext") then
				local function sync_extract_countdown(comp, u, st)
					queue_cmd(u, "extract_beacon", "broadcast_extraction_countdown", nil)
					local payload = { timer = st.extraction_timer, time = st.extraction_time }
					if type(comp) == "table" and type(comp.queue_command_slave) == "function" then
						pcall(comp.queue_command_slave, comp, u, "extract_beacon", "extraction_countdown", payload)
					else
						local ea = rawget(_G, "EntityAux")
						if type(ea) == "table" and type(ea.queue_command_slave) == "function" then
							pcall(ea.queue_command_slave, u, "extract_beacon", "extraction_countdown", payload)
						end
					end
				end
				if type(ebc.setup_master) == "function" then
					local orig_eb_sm = ebc.setup_master
					ebc.setup_master = function(self, u, ctx, arg, ...)
						local r1, r2, r3 = orig_eb_sm(self, u, ctx, arg, ...)
						safe_call("extract_setup", function()
							if type(ctx) == "table" and type(ctx.state) == "table" then
								local st = ctx.state
								st._hb_orig_extract_time = st.extraction_time
								if not is_off() then
									local want_ext = tonumber(G.param("extract_time", 90))
									if want_ext and want_ext ~= 90 then
										st.extraction_time = math.max(5, want_ext)
										st.extraction_timer = st.extraction_time
									end
								end
							end
						end)
						return r1, r2, r3
					end
				end
				local orig_eb_um = ebc.update_masters
				ebc.update_masters = function(self, entities, dt, ...)
					local was_act = nil
					local changed_pre = nil
					local custom = nil
					safe_call("extract_pre", function()
						local want_ext = not is_off() and tonumber(G.param("extract_time", 90)) or 90
						custom = (want_ext and want_ext ~= 90) and math.max(5, want_ext) or nil
						if type(entities) == "table" then
							was_act = {}
							for u, ctx in pairs(entities) do
								local st = type(ctx) == "table" and ctx.state or nil
								if type(st) == "table" then
									st._hb_orig_extract_time = st._hb_orig_extract_time or st.extraction_time
									was_act[u] = (st.activated == true)
									if not st.activated then
										local tgt = custom or st._hb_orig_extract_time
										if tgt and st.extraction_time ~= tgt then
											st.extraction_time = tgt
											st.extraction_timer = tgt
											st.dirty = true
											if not changed_pre then changed_pre = {} end
											changed_pre[u] = st
										end
									end
								end
							end
						end
					end)
					local r1, r2, r3 = orig_eb_um(self, entities, dt, ...)
					safe_call("extract_post", function()
						local synced = {}
						if type(changed_pre) == "table" then
							for u, st in pairs(changed_pre) do
								sync_extract_countdown(self, u, st)
								synced[u] = true
							end
						end
						if type(was_act) == "table" and custom and type(entities) == "table" then
							for u, prev_a in pairs(was_act) do
								if not synced[u] then
									local ctx = entities[u]
									local st = type(ctx) == "table" and ctx.state or nil
									if not prev_a and type(st) == "table" and st.activated then
										sync_extract_countdown(self, u, st)
									end
								end
							end
						end
					end)
					return r1, r2, r3
				end
				ebc._hb_cmod_ext = true
			end
		else
			all_done = false
		end

		local hold = rawget(_G, "ObjectiveHoldObjectComponent")
		if type(hold) == "table" and type(hold.update_masters) == "function" then
			if not rawget(hold, "_hb_cmod_hold") then
				local orig_hold = hold.update_masters
				hold.update_masters = function(self, entities, dt, ...)
					local mult = 1.0
					local pre_pct = nil
					safe_call("obj_hold_pre", function()
						mult = not is_off() and (tonumber(G.param("obj_hold_speed", 1.0)) or 1.0) or 1.0
						if math.abs(mult - 1.0) > 1e-4 and type(entities) == "table" then
							pre_pct = {}
							for u, ctx in pairs(entities) do
								if type(ctx) == "table" and type(ctx.state) == "table" then
									pre_pct[u] = ctx.state.percent_done
								end
							end
						end
					end)
					local r1, r2, r3 = orig_hold(self, entities, dt, ...)
					if pre_pct then
						safe_call("obj_hold_post", function()
							local cm = clamp(mult, 0.2, 5.0)
							for u, prev in pairs(pre_pct) do
								local ctx = entities[u]
								local st = type(ctx) == "table" and ctx.state or nil
								if type(st) == "table" and type(st.percent_done) == "number" and type(prev) == "number"
									and st.percent_done > prev and st.percent_done < 1 then
									local delta = st.percent_done - prev
									st.percent_done = clamp(prev + delta * cm, 0, 1)
									st.dirty = true
								end
							end
						end)
					end
					return r1, r2, r3
				end
				hold._hb_cmod_hold = true
			end
		else
			all_done = false
		end

		local def = rawget(_G, "ObjectiveDefendObjectComponent")
		if type(def) == "table" and type(def.update_masters) == "function" then
			if not rawget(def, "_hb_cmod_def") then
				local orig_def = def.update_masters
				def.update_masters = function(self, entities, dt, ...)
					local mult = 1.0
					local pre_dt = nil
					safe_call("obj_def_pre", function()
						mult = not is_off() and (tonumber(G.param("obj_hold_speed", 1.0)) or 1.0) or 1.0
						if math.abs(mult - 1.0) > 1e-4 and type(entities) == "table" then
							pre_dt = {}
							for u, ctx in pairs(entities) do
								if type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.activated and ctx.state.mission_state == "pending" then
									pre_dt[u] = ctx.state.defend_timer
								end
							end
						end
					end)
					local r1, r2, r3 = orig_def(self, entities, dt, ...)
					if pre_dt then
						safe_call("obj_def_post", function()
							local cm = clamp(mult, 0.2, 5.0)
							for u, prev in pairs(pre_dt) do
								local ctx = entities[u]
								local st = type(ctx) == "table" and ctx.state or nil
								if type(st) == "table" and st.activated and st.mission_state == "pending"
									and type(st.defend_timer) == "number" and type(prev) == "number" and st.defend_timer < prev then
									local step = prev - st.defend_timer
									local nt = math.max(0, prev - step * cm)
									if type(self.set_protected) == "function" then
										pcall(self.set_protected, self, st, "defend_timer", nt)
									else
										st.defend_timer = nt
									end
									local oi = type(ctx.settings) == "table" and ctx.settings.objective_info or nil
									if type(oi) == "table" and type(oi.defend_time) == "number" and oi.defend_time > 0 then
										st.percent_done = math.min((oi.defend_time - nt) / oi.defend_time, 1)
									end
									st.dirty = true
								end
							end
						end)
					end
					return r1, r2, r3
				end
				def._hb_cmod_def = true
			end
		else
			all_done = false
		end

		-- 14.5 晴天记录/拦截原版天气粒子（切回 vanilla 可恢复）& 波次节奏加速/减速（EncounterManager.update）
		local cam_cls = rawget(_G, "CameraManager")
		if type(cam_cls) == "table" and type(cam_cls.add_camera_particle) == "function" then
			if not rawget(cam_cls, "_hb_cmod_wx") then
				local orig_acp = cam_cls.add_camera_particle
				cam_cls.add_camera_particle = function(self, id, fx, scale, ...)
					local ok_b, blocked = pcall(function()
						if id ~= nil and id ~= "hb_cmod_weather" and type(fx) == "string" then
							if type(G.vanilla_weather_fx) ~= "table" then G.vanilla_weather_fx = {} end
							G.vanilla_weather_fx[id] = { fx = fx, scale = scale }
						end
						if not is_off() and tostring(G.param("weather", "vanilla")) == "clear" and id ~= "hb_cmod_weather" then
							G._vanilla_weather_cleared = true
							return true
						end
						return false
					end)
					if ok_b and blocked then return end
					return orig_acp(self, id, fx, scale, ...)
				end
				if type(cam_cls.remove_camera_particle) == "function" then
					local orig_rcp = cam_cls.remove_camera_particle
					cam_cls.remove_camera_particle = function(self, id, ...)
						pcall(function()
							if not G._cmod_clearing_weather and id ~= nil and id ~= "hb_cmod_weather" and type(G.vanilla_weather_fx) == "table" then
								G.vanilla_weather_fx[id] = nil
							end
						end)
						return orig_rcp(self, id, ...)
					end
				end
				cam_cls._hb_cmod_wx = true
			end
		else
			all_done = false
		end

		local em_cls = rawget(_G, "EncounterManager")
		if type(em_cls) == "table" and type(em_cls.update) == "function" then
			if not rawget(em_cls, "_hb_cmod_em") then
				local orig_emu = em_cls.update
				em_cls.update = function(self, dt, ...)
					safe_call("encounter_wave_speed", function()
						if not is_off() and type(dt) == "number" and dt > 0 then
							local ws = clamp(tonumber(G.param("wave_speed", 1.0)) or 1.0, 0.2, 4.0)
							if math.abs(ws - 1.0) > 1e-3 then
								local extra = (1.0 / ws) - 1.0
								if (self.selected_waves or self.current_wave) and type(self.wave_duration) == "number" then
									self.wave_duration = self.wave_duration - dt * extra
								end
								if type(self.active_events) == "table" then
									for _, ev in ipairs(self.active_events) do
										if type(ev) == "table" and type(ev.duration) == "number" then
											ev.duration = ev.duration + dt * extra
										end
									end
								end
							end
						end
					end)
					return orig_emu(self, dt, ...)
				end
				em_cls._hb_cmod_em = true
			end
		else
			all_done = false
		end

		-- 15. 盲区生存 HUD（禁用小地图 + 全图样本 UAV 显形 + 极简 HUD 仅隐藏局内底部玩家栏）
		local csm_cls = rawget(_G, "CharacterStateMap")
		if type(csm_cls) == "table" and (type(csm_cls.on_enter) == "function" or type(csm_cls.update) == "function") then
			if not rawget(csm_cls, "_hb_cmod_map") then
				if type(csm_cls.on_enter) == "function" then
					local orig_me = csm_cls.on_enter
					csm_cls.on_enter = function(unit, ctx, ...)
						local r1, r2, r3 = orig_me(unit, ctx, ...)
						pcall(function()
							if not is_off() and G.param_on("hud_no_map") and type(ctx) == "table" and type(ctx.state) == "table" then
								ctx.state.exit_map = true
							end
						end)
						return r1, r2, r3
					end
				end
				if type(csm_cls.update) == "function" then
					local orig_mu = csm_cls.update
					csm_cls.update = function(unit, ctx, ...)
						pcall(function()
							if not is_off() and G.param_on("hud_no_map") and type(ctx) == "table" and type(ctx.state) == "table" then
								ctx.state.exit_map = true
							end
						end)
						return orig_mu(unit, ctx, ...)
					end
				end
				csm_cls._hb_cmod_map = true
			end
		else
			all_done = false
		end

		local hud_cls = rawget(_G, "Hud")
		if type(hud_cls) == "table" and type(hud_cls.draw_map) == "function" and type(hud_cls.update_and_draw_hud) == "function" then
			if not rawget(hud_cls, "_hb_cmod_hud") then
				local orig_dm = hud_cls.draw_map
				local synth_uav = { state = { reveal_research_samples = true, scan_size_increase = 0 } }
				hud_cls.draw_map = function(self, ...)
					if not is_off() and G.param_on("hud_no_map") then return end
					if not is_off() and G.param_on("sample_reveal")
						and type(self.entity_manager) == "table" and type(self.entity_manager.get_slave_entities) == "function" then
						local em = self.entity_manager
						local orig_gse = em.get_slave_entities
						local own_gse = rawget(em, "get_slave_entities")
						em.get_slave_entities = function(s, cname, ...)
							local res = orig_gse(s, cname, ...)
							if cname == "uav_drone" then
								local copy = {}
								if type(res) == "table" then
									for k, v in pairs(res) do copy[k] = v end
								end
								copy[synth_uav] = synth_uav
								return copy
							end
							return res
						end
						local ok, r1, r2, r3 = pcall(orig_dm, self, ...)
						em.get_slave_entities = own_gse
						if not ok then log("hud_draw_map err: " .. tostring(r1)); return nil end
						return r1, r2, r3
					end
					return orig_dm(self, ...)
				end
				local orig_uadh = hud_cls.update_and_draw_hud
				hud_cls.update_and_draw_hud = function(self, ...)
					local ok_h, hide = pcall(function()
						if self.state_name == "game" then
							if not is_off() and G.param_on("hud_minimal") then
								if not G.hud_minimal_active then
									G.hud_minimal_active = true
									if type(self.destroy_all_gui_objects) == "function" then
										pcall(self.destroy_all_gui_objects, self)
									end
								end
								return true
							elseif G.hud_minimal_active then
								G.hud_minimal_active = false
							end
						end
						return false
					end)
					if ok_h and hide then return end
					return orig_uadh(self, ...)
				end
				hud_cls._hb_cmod_hud = true
			end
		else
			all_done = false
		end

		-- 16. WorldManager 主循环挂接
		local wm = rawget(_G, "WorldManager")
		if type(wm) == "table" and type(wm.update) == "function" then
			if wm.update ~= G.wm_wrapped then
				local orig_up = wm.update
				G.wm_wrapped = function(self, dt, ...)
					pcall(G.tick, dt)
					return orig_up(self, dt, ...)
				end
				wm.update = G.wm_wrapped
			end
		else
			all_done = false
		end

		return all_done
	end

	install_hooks = function()
		local ok1 = install_hooks_movement_and_actions()
		local ok2 = install_hooks_inventory_and_weapons()
		local ok3 = install_hooks_combat_and_world()
		if ok1 and ok2 and ok3 then
			G._all_hooks_done = true
		end
		return G._all_hooks_done
	end

	pcall(install_hooks)
	G.install_hooks = install_hooks
	G.safe_spawn_ring = safe_spawn_ring
	G.build_explosion_info = build_explosion_info
end
