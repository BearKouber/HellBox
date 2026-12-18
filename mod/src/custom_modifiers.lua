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
	G.garrison_retry = G.garrison_retry or {}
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
	G.err_counts = G.err_counts or {}
	G.disabled_tags = G.disabled_tags or {}
	G.extra_spawned = G.extra_spawned or 0
	G.last_loot_at = G.last_loot_at or 0

	-- Unit 键缓存（Unit 为 lightuserdata，必须由 reset_session 与 StateGame.on_exit 显式重建清空）
	G.split_children = G.split_children or {}
	G.scaled_units = G.scaled_units or {}
	G._spawn_cutscene_done = G._spawn_cutscene_done or {}
	G.scaled_hellpods = G.scaled_hellpods or {}
	G.scaled_hellpod_passengers = G.scaled_hellpod_passengers or {}
	G._hellpod_match_tries = G._hellpod_match_tries or {}
	G.scaled_stratagems = G.scaled_stratagems or {}
	G._strat_scale_applied = G._strat_scale_applied or {}
	G._strat_inited = G._strat_inited or setmetatable({}, { __mode = "k" })
	G._strat_orig = G._strat_orig or setmetatable({}, { __mode = "k" })
	G.scaled_vehicles = G.scaled_vehicles or {}
	G._veh_scale_applied = G._veh_scale_applied or {}
	G._veh_orig = G._veh_orig or setmetatable({}, { __mode = "k" })
	G._pending_veh_beacons = G._pending_veh_beacons or {}
	G._pending_crate_spawns = G._pending_crate_spawns or {}
	G._pending_strike_units = G._pending_strike_units or {}
	G.scaled_pickups = G.scaled_pickups or {}
	G.ragdoll_units = G.ragdoll_units or {}
	G._ever_scaled_ragdoll_guard = G._ever_scaled_ragdoll_guard or {}
	G.ragdoll_settle = G.ragdoll_settle or {}
	G._ragdoll_settle_n = G._ragdoll_settle_n or 0
	G.pending_ragdolls = G.pending_ragdolls or {}
	G._pending_ragdoll_n = G._pending_ragdoll_n or 0
	G._flying_corpses = G._flying_corpses or {}
	G._flying_corpse_n = G._flying_corpse_n or 0
	G._corpse_scale_cache = G._corpse_scale_cache or {}
	G._last_exp = G._last_exp or nil
	G._last_hit = G._last_hit or {}
	G.cape_fix = G.cape_fix or {}
	G._cape_removed = G._cape_removed or {}
	G._cape_actors_destroyed = G._cape_actors_destroyed or {}
	G.kill_counts = G.kill_counts or {}
	G.hit_counts = G.hit_counts or {}
	G.eca_scale_bonus = G.eca_scale_bonus or {}
	G.blink_cd = G.blink_cd or {}
	G.counted_kills = G.counted_kills or {}
	G.dive_boom_cd_by_unit = G.dive_boom_cd_by_unit or {}
	G.dive_hit_enemies = G.dive_hit_enemies or {}
	G.ammo_hp_cd = G.ammo_hp_cd or {}
	G.turret_projectiles = G.turret_projectiles or {}
	G.proj_scale = G.proj_scale or {}
	G.held_owner = G.held_owner or setmetatable({}, { __mode = "k" })
	G.held_in_hand = G.held_in_hand or setmetatable({}, { __mode = "k" })
	G.attached_scaled = G.attached_scaled or setmetatable({}, { __mode = "k" })
	G.jugg_slot_idx = G.jugg_slot_idx or nil
	G.jugg_client_wait_acc = G.jugg_client_wait_acc or 0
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
			elite = { "characters/bug_tank/bug_tank_heavy", "characters/bug_impaler/bug_impaler", "characters/bug_warrior/bug_warrior_commander" },
		},
		cyborgs = {
			mixed = { "characters/cyborg_soldier/cyborg_soldier", "characters/cyborg_initiate/cyborg_initiate_elite", "characters/cyborg_berserker/cyborg_berserker" },
			heavy = { "characters/cyborg_hulk/cyborg_hulk", "characters/cyborg_ifv/cyborg_ifv", "characters/cyborg_soldier_cannon/cyborg_soldier_cannon", "characters/cyborg_berserker/cyborg_berserker" },
			rush = { "characters/cyborg_dog/cyborg_dog_01", "characters/cyborg_berserker/cyborg_berserker", "characters/cyborg_soldier/cyborg_soldier" },
			elite = { "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate", "characters/cyborg_ifv/cyborg_ifv", "characters/cyborg_hulk/cyborg_hulk" },
		},
		illuminates = {
			mixed = { "characters/illuminate_tripod/illuminate_tripod", "characters/illuminate_hunter/illuminate_hunter", "characters/illuminate_apprentice/illuminate_apprentice" },
			heavy = { "characters/illuminate_illusionist/illuminate_illusionist", "characters/illuminate_obelisk/illuminate_obelisk", "characters/illuminate_tripod/illuminate_tripod" },
			rush = { "characters/illuminate_hunter/illuminate_hunter_elite", "characters/illuminate_trickster/illuminate_trickster", "characters/illuminate_hunter/illuminate_hunter" },
			elite = { "characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate", "characters/illuminate_illusionist/illuminate_illusionist", "characters/illuminate_obelisk/illuminate_obelisk" },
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
		dive_boom_on = true, dive_boom_self = true, dive_bowling_on = true,
		carry_sprint = true, reload_waste_mag = true, jump_inf = true, jump_slam = true,
		shotgun_on = true, exp_chain = true, heal_bullets = true, ammo_is_hp = true,
		laser_no_heat = true, laser_overheat_boom = true, strat_move_input = true, strat_scramble = true,
		hellpod_boom = true, veh_regen = true, veh_inf_ammo = true, mine_safe = true,
		enemy_grow_hit = true, boss_rush = true, sample_reveal = true,
		vip_mode = true, vip_dive_boom = true, vip_hud_mark = true,
		potato_grow = true, juggernaut_mode = true,
		sample_shop = true, better_gear_balance = true, better_enemy_balance = true,
		ghost_drone_light = true, ghost_beacon_light = true, ghost_veh_light = true,
		mix_race_on = true, mix_patrol_on = true, mix_alarm_on = true, mix_genocide_on = true,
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
		if type(v) ~= "number" or v ~= v then return lo end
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

	-- 2026-12-10 性能：is_off() 被 G.param / C.on / C.num 与挨打等高频路径每帧问上千次，一次完整判断要过
	-- HellBoxAlive + 房间门（ok / mixed 各一次计时 C 调用）+ 状态机两次方法调用（约 15 次 Lua 调用 + 3～4 次 C 调用）。
	-- 现在除「是否在回放」（一次查表，实时判断）外按 HellBoxFrame.n 每帧只算一次；帧号为 0（离线测试 / 没装上）时照旧每次现算。
	function G._is_off_now()
		local alive = rawget(_G, "HellBoxAlive")
		if type(alive) == "table" and type(alive.off) == "function" and alive.off() then
			return true
		end
		local gate = rawget(_G, "HellBoxRoomGate")
		if type(gate) == "table" then
			local fn = type(gate.play_blocked) == "function" and gate.play_blocked
				or (type(gate.plain_guest) == "function" and gate.plain_guest)
			if fn and fn() == true then
				return true
			end
		end
		local st = current_game_state()
		if type(st) == "table" and st.provinggrounds_seed ~= nil and st.provinggrounds_seed ~= 0 then
			return true
		end
		return false
	end

	local function is_off()
		if is_replaying() then
			return true
		end
		local F = G._frame_tbl
		if F == nil then
			F = rawget(_G, "HellBoxFrame")
			if type(F) ~= "table" then
				return G._is_off_now()
			end
			G._frame_tbl = F
		end
		local fn = F.n
		if fn > 0 and G._off_frame == fn then
			return G._off_val
		end
		local v = G._is_off_now()
		G._off_frame = fn
		G._off_val = v
		return v
	end
	G.is_off = is_off

	local function now_sec()
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local t = app.time_since_launch()
			if type(t) == "number" then return t end
		end
		return os.clock()
	end

	local function unit_alive(u)
		if not u then return false end
		if type(u) == "table" and (rawget(u, "entity_manager") ~= nil or rawget(u, "world_proxy") ~= nil or rawget(u, "generated_level") ~= nil) then
			return false
		end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.alive) ~= "function" then return true end
		if type(u) == "userdata" then
			return U.alive(u) == true
		end
		local ok, res = pcall(U.alive, u)
		return ok and res == true
	end

	-- 统一参数查询：先 O(1) 查表，全空直接返回 default（95%+ 未启用参数免调 is_off）；有值时实时校验 is_off（免 pcall）
	function G.param(key, default)
		local v = G.mods[key]
		if v == nil then v = G.world[key] end
		if v == nil then v = G.mech[key] end
		if v == nil then return default end
		if is_off() then return default end
		return v
	end

	function G.param_on(key)
		return G.param(key, false) == true
	end

	-- 回放期只读参数视图（从录像头解析的 replay_cmod 查询，绝不污染本机 G.mods，且不影响 is_off() 对逻辑钩子的保护）
	function G.replay_param(key, default)
		if not is_replaying() then return default end
		local np = rawget(_G, "HellBoxNetPlayState")
		local rc = type(np) == "table" and np.replay_cmod
		if type(rc) ~= "table" then return default end
		if type(rc.mods) == "table" and rc.mods[key] ~= nil then return rc.mods[key] end
		if type(rc.world) == "table" and rc.world[key] ~= nil then return rc.world[key] end
		if type(rc.mech) == "table" and rc.mech[key] ~= nil then return rc.mech[key] end
		return default
	end

	function G.replay_param_on(key)
		return G.replay_param(key, false) == true
	end

	function G.replay_has_cmod()
		if not is_replaying() then return false end
		local np = rawget(_G, "HellBoxNetPlayState")
		local rc = type(np) == "table" and np.replay_cmod
		return type(rc) == "table" and ((rc.active_count or 0) > 0 or (type(rc.cards_str) == "string" and rc.cards_str ~= ""))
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

	local function get_health_comp(state)
		if type(state) ~= "table" or type(state.entity_manager) ~= "table" then return nil end
		local comps = state.entity_manager.components
		return type(comps) == "table" and comps.health or nil
	end

	local function safe_heal_any(state, u, amount)
		if not unit_alive(u) then return false end
		local amt = math.max(1, math.floor(tonumber(amount) or 10))
		local hi = safe_hp_info(u)
		if hi and (hi.is_dead or hi.hp >= hi.max_hp) then return false end
		if unit_owned(u) then
			return queue_cmd(u, "health", "do_heal", amt)
		end
		if type(state) == "table" and state.is_server == true then
			local hc = get_health_comp(state)
			local ea = rawget(_G, "EntityAux")
			if type(hc) == "table" and type(hc.trigger_rpc_event_to) == "function" and type(ea) == "table" and type(ea.owner) == "function" then
				local ok_o, owner = pcall(ea.owner, u)
				if ok_o and owner then
					local ok = pcall(hc.trigger_rpc_event_to, hc, owner, "rpc_heal_request", u, clamp(amt, 1, 30000))
					return ok
				end
			end
		end
		return false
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

	local function safe_hurt_player(state, u, amount, extra)
		if not unit_alive(u) then return false end
		local amt = math.max(1, tonumber(amount) or 10)
		if unit_owned(u) then
			return safe_damage(u, amt, extra)
		end
		if type(state) == "table" and state.is_server == true then
			local hi = safe_hp_info(u)
			if hi and hi.is_dead then return false end
			local hc = get_health_comp(state)
			local ea = rawget(_G, "EntityAux")
			if type(hc) == "table" and type(hc.trigger_rpc_event_to) == "function" and type(ea) == "table" and type(ea.owner) == "function" then
				local ok_o, owner = pcall(ea.owner, u)
				if ok_o and owner then
					local cons = (hi and hi.constitution) or -100
					local cur = (hi and hi.hp) or 100
					local target_hp = math.floor(clamp(cur - amt, cons - 50, 500000))
					local ok = pcall(hc.trigger_rpc_event_to, hc, owner, "rpc_set_hitpoints_request", u, nil, nil, target_hp)
					return ok
				end
			end
		end
		return false
	end

	local function safe_kill_unit(state, u)
		if not unit_alive(u) then return false end
		local hi = safe_hp_info(u)
		if hi and hi.is_dead then return false end
		local cons = (hi and hi.constitution) or -100
		local kill_hp = math.floor(clamp(cons - 50, -500000, -10))
		if unit_owned(u) then
			if queue_cmd(u, "health", "set_hitpoints", kill_hp) then
				return true
			end
			return safe_damage(u, 99999, { ignore_shields = true, _hb_shared = true })
		end
		if type(state) == "table" and state.is_server == true then
			local hc = get_health_comp(state)
			local ea = rawget(_G, "EntityAux")
			if type(hc) == "table" and type(hc.trigger_rpc_event_to) == "function" and type(ea) == "table" and type(ea.owner) == "function" then
				local ok_o, owner = pcall(ea.owner, u)
				if ok_o and owner then
					local ok = pcall(hc.trigger_rpc_event_to, hc, owner, "rpc_set_hitpoints_request", u, nil, nil, kill_hp)
					if ok then return true end
				end
			end
		end
		return safe_damage(u, 99999, { ignore_shields = true, _hb_shared = true })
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

	local function player_seat_unit(u)
		if not unit_alive(u) then return nil end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.state) ~= "function" then return nil end
		local ok, cs = pcall(ea.state, u, "character")
		if ok and type(cs) == "table" and cs.current_seat_unit and unit_alive(cs.current_seat_unit) then
			return cs.current_seat_unit
		end
		return nil
	end

	-- 仅当潜兵已真正通过 World.link_unit 挂接到载具骨骼节点上（enter_vehicle_interpolation == nil）时返回载具；
	-- 爬车过渡动画期间尚未 link 到载具，保持玩家自身缩放，彻底消除坐 AT-47/摩托时「先缩回 1.0× 再跳回 2.5×」的闪烁！
	local function player_linked_seat_unit(u)
		if not unit_alive(u) then return nil end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.state) ~= "function" then return nil end
		local ok, cs = pcall(ea.state, u, "character")
		if ok and type(cs) == "table" and cs.current_seat_unit and unit_alive(cs.current_seat_unit)
			and cs.is_seated == true and cs.enter_vehicle_interpolation == nil then
			return cs.current_seat_unit
		end
		return nil
	end

	-- 判断潜兵是否正处于空投仓出舱演出 / 尚未落地完成态：
	-- 复活空投仓落地期间若提前把潜兵放大到 1.8x~2.5x，随后出舱启用 c_damage_zone 时会与空投仓静态刚体严重穿模，
	-- 引发 PhysX 穿透求解尖峰（卡成 1 帧）；等出舱完毕（collision_enabled == true 且退出 Cutscene）后再施加体型缩放。
	-- 2026-12-18 修复「随地大小变」：跳包（CharacterStateJump）与上车插值（enter_vehicle_interpolation）也会临时将
	-- collision_enabled 置为 false，必须明确排除；同时按单位锁存 _spawn_cutscene_done（一旦正常落地出舱完毕，后续跳包/上车/登机永不再误判为出生过场）。
	function G._is_in_spawn_cutscene(u)
		if not unit_alive(u) then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return false end
		local cs = nil
		if type(ea.state) == "function" then
			local ok_c, c = pcall(ea.state, u, "character")
			if ok_c and type(c) == "table" then cs = c end
		end
		if type(cs) == "table" and cs.has_spawned == false then
			return true
		end
		if type(ea.state_master) == "function" then
			local ok_m, cm = pcall(ea.state_master, u, "character")
			if ok_m and type(cm) == "table" then
				local sname = type(cm.current_state) == "table" and cm.current_state.name or nil
				if sname == "CharacterStateCutscene" then
					return true
				end
				if sname ~= nil then
					if type(G._spawn_cutscene_done) == "table" then
						G._spawn_cutscene_done[u] = true
					end
					return false
				end
			end
		end
		if type(cs) == "table" then
			if cs.is_seated == true or cs.enter_vehicle_interpolation ~= nil
				or cs.current_seat_unit ~= nil or cs.has_extracted == true then
				return false
			end
			if cs.collision_enabled == true then
				if type(G._spawn_cutscene_done) == "table" then
					G._spawn_cutscene_done[u] = true
				end
				return false
			end
			if type(G._spawn_cutscene_done) == "table" and G._spawn_cutscene_done[u] == true then
				return false
			end
			if cs.collision_enabled == false then
				local hs = cs.health_state
				if type(hs) ~= "table" and type(ea.state) == "function" then
					local ok_h, h = pcall(ea.state, u, "health")
					if ok_h and type(h) == "table" then hs = h end
				end
				if type(hs) ~= "table" or (not hs.is_downed and not hs.is_dead and not hs.is_dodging) then
					return true
				end
			end
		end
		return false
	end

	local function has_dynamic_physx_actor(u)
		local U = rawget(_G, "Unit")
		local A = rawget(_G, "Actor")
		if type(U) ~= "table" or type(U.num_actors) ~= "function" or type(U.actor) ~= "function"
			or type(A) ~= "table" or type(A.is_dynamic) ~= "function" then
			return false
		end
		local has_kin = type(A.is_kinematic) == "function"
		local ok_n, na = pcall(U.num_actors, u)
		if not (ok_n and type(na) == "number" and na > 0) then return false end
		-- 潜兵本体（helldiver_private_01）存活期常驻 16 根动态披风物理刚体（dynamic+non-kinematic），
		-- 躯干布娃娃启用后会再激活 18 根躯干刚体（总计 >= 18 > 16）。
		-- 严禁调用高危 API Unit.find_actor（见 ai_bridge.lua 历史崩溃记录），且避免全局缓存单皮肤索引导致不同外观误判而跳过阵亡前 1.0x 复位。
		local ea = rawget(_G, "EntityAux")
		local is_char = false
		if type(ea) == "table" and type(ea.has_component) == "function" then
			local ok_c, has_c = pcall(ea.has_component, u, "character")
			is_char = ok_c and has_c == true
		end
		local max_allowed = (is_char and na >= 16) and 16 or 0
		local dyn_cnt = 0
		for i = 0, na - 1 do
			local ok_a, act = pcall(U.actor, u, i)
			if ok_a and act ~= nil then
				local ok_d, is_dyn = pcall(A.is_dynamic, act)
				if ok_d and is_dyn == true then
					local is_free = true
					if has_kin then
						local ok_k, is_kin = pcall(A.is_kinematic, act)
						is_free = (ok_k and is_kin == false)
					end
					if is_free then
						dyn_cnt = dyn_cnt + 1
						if dyn_cnt > max_allowed then
							return true
						end
					end
				end
			end
		end
		return false
	end

	-- 潜兵体型联动声线变调（Timpani.set_bus_pitch 单位为音分 cents，底层 powf(2, cents/1200)）
	-- 体型越小声音越尖锐（+音分），体型越大声音越低沉浑厚（-音分）；仅作用于 vo / vo_pain 总线，离局或复位 1.0x 自动归零
	local function scale_to_pitch_cents(scale)
		local sc = clamp(tonumber(scale) or 1.0, 0.35, 3.0)
		if math.abs(sc - 1.0) <= 0.03 then
			return 0
		end
		local log2 = math.log(sc) / math.log(2)
		return math.floor(clamp(-600 * log2, -750, 750) + 0.5)
	end

	local function set_voice_pitch_cents(cents)
		local T = rawget(_G, "Timpani")
		if type(T) ~= "table" or type(T.set_bus_pitch) ~= "function" then return end
		local c = tonumber(cents) or 0
		if math.abs(c) < 1 then c = 0 end
		if G._voice_pitch_applied == c then return end
		pcall(T.set_bus_pitch, "vo", c)
		pcall(T.set_bus_pitch, "vo_pain", c)
		G._voice_pitch_applied = c
	end

	local function restore_voice_pitch()
		if G._voice_pitch_applied ~= nil and G._voice_pitch_applied ~= 0 then
			set_voice_pitch_cents(0)
		end
	end

	local function safe_scale(u, s)
		if not unit_alive(u) then return false end
		local sc = clamp(tonumber(s) or 1.0, 0.4, 3.0)
		local is_non_unit = math.abs(sc - 1.0) >= 0.015
		local U = rawget(_G, "Unit")
		local V3 = rawget(_G, "Vector3")
		if type(U) ~= "table" or type(U.set_local_scale) ~= "function" or (type(V3) ~= "table" and type(V3) ~= "function") then
			return false
		end
		-- 优先检查已进入布娃娃/死亡缓存与当前真实 local_scale：
		-- 已处于目标缩放的存活单位直接 O(1) 返回，无需每次 1Hz 脉冲都遍历 34 个 PhysX actor！
		if is_non_unit and G.ragdoll_units and G.ragdoll_units[u] then
			return false
		end
		local cur_x = nil
		if type(U.local_scale) == "function" then
			local ok_l, ls = pcall(U.local_scale, u, 0)
			if ok_l and ls and type(ls.x) == "number" then cur_x = ls.x end
		end
		if cur_x ~= nil then
			if math.abs(cur_x - sc) < 0.02 then
				G.scaled_units[u] = (not is_non_unit) and nil or sc
				return true
			end
		else
			local prev = G.scaled_units[u]
			if prev and math.abs(prev - sc) < 0.02 then return true end
		end
		-- 严禁对已进入布娃娃/死亡/带有动态非运动学 PhysX 刚体的单位执行非 1.0 缩放，防止 PhysX 关节约束爆炸导致闪退或卡死
		if is_non_unit then
			local ea = rawget(_G, "EntityAux")
			if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
				local ok_hc, has_h = pcall(ea.has_component, u, "health")
				if ok_hc and has_h == true then
					local ok_hs, hs = pcall(ea.state, u, "health")
					if ok_hs and type(hs) == "table" then
						if hs.is_dead == true then return false end
						if type(hs.constitution) == "number" and type(hs.hitpoints) == "number" and hs.hitpoints <= hs.constitution then
							return false
						end
					end
				end
			end
			if has_dynamic_physx_actor(u) then return false end
		end
		-- 优先使用 Unit.teleport_local_scale 瞬移缩放（避免 grow_on_kill / potato_grow 等动态成长触发运动学速度尖峰）
		local ok = false
		if type(U.teleport_local_scale) == "function" then
			ok = pcall(U.teleport_local_scale, u, 0, V3(sc, sc, sc))
		else
			ok = pcall(U.set_local_scale, u, 0, V3(sc, sc, sc))
		end
		if ok then
			if not is_non_unit then
				G.scaled_units[u] = nil
			else
				G.scaled_units[u] = sc
				if type(G._ever_scaled_ragdoll_guard) == "table" then
					G._ever_scaled_ragdoll_guard[u] = true
				end
			end
			-- 动态成长/体型切换时同步归位披风刚体并清零其速度尖峰（safe_scale 位于 is_player_unit 声明之前，直接通过 EntityAux 判断 character）
			local is_char = false
			local ea_c = rawget(_G, "EntityAux")
			if type(ea_c) == "table" and type(ea_c.has_component) == "function" then
				local ok_ch, hc = pcall(ea_c.has_component, u, "character")
				is_char = ok_ch and hc == true
			end
			if is_char then
				local W = rawget(_G, "World")
				local world = type(G._resolve_game_world) == "function" and G._resolve_game_world(nil) or nil
				if world and type(W) == "table" and type(W.update_unit) == "function" then
					pcall(W.update_unit, world, u)
				end
				if type(U.animation_event) == "function" then
					local can_tc = true
					if type(U.has_animation_event) == "function" then
						local ok_h, hv = pcall(U.has_animation_event, u, "teleport_cape")
						can_tc = ok_h and hv == true
					end
					if can_tc then pcall(U.animation_event, u, "teleport_cape") end
				end
				if type(G._zero_dynamic_actor_vels) == "function" then
					G._zero_dynamic_actor_vels(u)
				end
			end
		end
		return ok
	end

	-- 2026-12-04：潜兵被放大 / 缩小时披风乱飞。查原版 UnitAux.skin_item：披风每根和人同名的骨头都钉在人身上
	-- （这部分会跟着人缩放），披风自己多出来的飘动部分由物理算，物理块是按出生时的尺寸建的，不认缩放。
	-- 第一次试「披风单位整体再缩放」：变大了但拖到脚边（等于在已缩放的人身上又缩放一遍）。
	-- 现在试 "rebuild"：人缩放稳定 1 秒后，把披风的物理块拆掉按当前尺寸重建；回到 1 倍再重建一次。
	-- 不行就把 CAPE_MODE 改成 "hide"（缩放期间藏披风，回 1 倍按原版当前显示状态放回）。
	-- 第二次试 "rebuild" 实测还是乱飞；日志：actors=0，22 根骨头全都钉在人的骨架上 —— 披风没有物理块，
	-- 是人骨架里的披风骨头在甩，改不动。用户定：「在体形变化时把披风永久删除」→ 用 "destroy"：
	-- 直接 World.destroy_unit 销毁 cs.cape_unit 并置 nil + 同步 last_cape，防止坐上 AT-47/摩托/上下车时披风复出。
	local CAPE_MODE = "destroy"

	local function cape_bone_info(u, cu)
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.bones) ~= "function" or type(U.has_node) ~= "function" then return "?" end
		local ok, bones = pcall(U.bones, cu)
		if not ok or type(bones) ~= "table" then return "?" end
		local own = {}
		for _, b in ipairs(bones) do
			local okh, has = pcall(U.has_node, u, b)
			if not (okh and has) then own[#own + 1] = tostring(b) end
		end
		return string.format("%d own=%d[%s]", #bones, #own, table.concat(own, ",", 1, math.min(#own, 12)))
	end

	local function rebuild_cape_actors(cu)
		local U = rawget(_G, "Unit")
		local A = rawget(_G, "Actor")
		if type(U) ~= "table" or type(U.num_actors) ~= "function" or type(U.actor) ~= "function"
			or type(U.destroy_actor) ~= "function" or type(U.create_actor) ~= "function" then
			return "no_api"
		end
		local okn, n = pcall(U.num_actors, cu)
		if not okn or type(n) ~= "number" then return "no_num" end
		local kinds, rebuilt, failed = {}, 0, 0
		for i = 0, n - 1 do
			local oka, act = pcall(U.actor, cu, i)
			local kind = "nil"
			if oka and act then
				local kin, dyn = false, false
				if type(A) == "table" then
					if type(A.is_kinematic) == "function" then local o, v = pcall(A.is_kinematic, act); kin = o and v == true end
					if type(A.is_dynamic) == "function" then local o, v = pcall(A.is_dynamic, act); dyn = o and v == true end
				end
				kind = kin and "kin" or (dyn and "dyn" or "static")
				if pcall(U.destroy_actor, cu, i) and pcall(U.create_actor, cu, i) then
					rebuilt = rebuilt + 1
				else
					failed = failed + 1
				end
			end
			kinds[#kinds + 1] = kind
		end
		return string.format("actors=%d [%s] rebuilt=%d failed=%d", n, table.concat(kinds, ","), rebuilt, failed)
	end

	local function sync_cape(u, sc)
		if not unit_alive(u) then return end
		local ea = rawget(_G, "EntityAux")
		local U = rawget(_G, "Unit")
		if type(ea) ~= "table" or type(ea.state) ~= "function" or type(U) ~= "table" then return end
		local ok, cs = pcall(ea.state, u, "customization")
		if not ok or type(cs) ~= "table" then return end
		local cu = cs.cape_unit
		local want = clamp(tonumber(sc) or 1.0, 0.4, 3.0)
		local changed = math.abs(want - 1.0) > 0.03
		local st = G.cape_fix[u]
		if CAPE_MODE == "rebuild" then
			if not (cu and unit_alive(cu)) then return end
			if st == nil and not changed then return end
			if st == nil or st.cu ~= cu or math.abs(st.sc - want) > 0.03 then
				-- 先等一拍：人刚缩放，这一帧骨头位置还没更新
				G.cape_fix[u] = { cu = cu, sc = want, done = false }
				return
			end
			if not st.done then
				st.done = true
				local rep = rebuild_cape_actors(cu)
				if (G.cape_log_n or 0) < 8 then
					G.cape_log_n = (G.cape_log_n or 0) + 1
					log(string.format("cape rebuild sc=%.2f %s bones=%s", want, rep, cape_bone_info(u, cu)))
				end
				if not changed then G.cape_fix[u] = nil end
			end
			return
		end
		if CAPE_MODE == "destroy" then
			local seat_u = player_seat_unit(u)
			local in_scaled_seat = seat_u ~= nil and type(G.scaled_vehicles) == "table" and type(G.scaled_vehicles[seat_u]) == "number"
			if changed or in_scaled_seat or (type(G._cape_removed) == "table" and G._cape_removed[u]) then
				if type(G._cape_removed) == "table" then G._cape_removed[u] = true end
				if cs.cape ~= nil then cs.last_cape = cs.cape end
				if cu and unit_alive(cu) then
					local W = rawget(_G, "World")
					local world = type(G._resolve_game_world) == "function" and G._resolve_game_world(nil) or nil
					if world and type(W) == "table" and type(W.destroy_unit) == "function" then
						pcall(W.destroy_unit, world, cu)
						cs.cape_unit = nil
					elseif type(U.set_unit_visibility) == "function" then
						pcall(U.set_unit_visibility, cu, false)
					end
				elseif cu ~= nil then
					cs.cape_unit = nil
				end
				-- 披风已永久移除，顺手彻底拆掉潜兵本体 16 根无用的动态披风物理刚体（Unit.destroy_actor），
				-- 消除 2.5× 下被扯变形的披风刚体与死亡 18 根躯干布娃娃互相死锁导致卡到 1 帧！
				if type(G._destroy_cape_dynamic_actors) == "function" then
					G._destroy_cape_dynamic_actors(u)
				end
				G.cape_fix[u] = nil
			end
			return
		end
		if type(U.set_unit_visibility) ~= "function" then return end
		if changed then
			if cu and unit_alive(cu) then
				pcall(U.set_unit_visibility, cu, false)
				G.cape_fix[u] = { cu = cu, sc = want, done = true }
			end
		elseif st ~= nil then
			if cu and unit_alive(cu) then
				pcall(U.set_unit_visibility, cu, cs.visible ~= false)
			end
			G.cape_fix[u] = nil
		end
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
		local start_off = (#pool > 1 and (want == 1 or tonumber(count) == 1)) and math.random(0, #pool - 1) or 0
		for i = 1, want do
			local angle = (i / math.max(1, want)) * 6.283185 + math.random() * 0.5
			local dist = rmin + math.random() * math.max(1, rmax - rmin)
			local ok = safe_call("spawn_ring", function()
				-- z=100 交给 SpawnManager 从上往下打射线找实地（与 ai_drill.lua / 引擎原生一致）
				local pos = Vector3(center_pos.x + math.cos(angle) * dist, center_pos.y + math.sin(angle) * dist, 100)
				local unit_path = pool[((start_off + i - 1) % #pool) + 1]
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
		if is_off() then
			pcall(sync_active_stratagem_combos)
			return
		end
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" then return end
		local ctl = rawget(_G, "HellBoxControls")
		local k12_post = type(ctl) == "table" and type(ctl.k12_combo_post) == "function" and ctl.k12_combo_post or nil
		if not G.param_on("strat_scramble") then
			if k12_post then
				G.orig_combos = {}
				G.orig_combos_ref = ls.stratagems
				pcall(k12_post, ls, G.orig_combos)
				if next(G.orig_combos) == nil then
					G.orig_combos = nil
					G.orig_combos_ref = nil
				end
			end
			pcall(sync_active_stratagem_combos)
			return
		end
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
		if k12_post then
			pcall(k12_post, ls, G.orig_combos)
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
				if BOOL_KEYS[k] or k:match("^k%d%d_.*_on$") then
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
		G._off_frame = -1
		local bus = rawget(_G, "HellBoxBus")
		if type(bus) == "table" then bus._hc_cache_frame = -1 end
		if not G.param_on("vip_mode") then
			G.vip_unit = nil
			G.vip_slot_idx = nil
			G.vip_wait_acc = 0
			G.vip_client_wait_acc = 0
			G.vip_fail_sent = false
			G.vip_pick_seq = 0
			G.vip_rand_salt = nil
		end
		if not G.param_on("juggernaut_mode") then
			G.jugg_unit = nil
			G.jugg_slot_idx = nil
			G.jugg_wait_acc = 0
			G.jugg_client_wait_acc = 0
			G.jugg_picked_once = false
		end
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
		local bus_h = rawget(_G, "HellBoxBus")
		if type(bus_h) == "table" then bus_h._hp_scan_acc = 1.0 end
		return n == 0 and "ok:reset" or ("ok:n=" .. tostring(n))
	end

	-- 自由合体绑定矩阵解析：target:effect:val|target:effect:val
	function G.apply_bindings(cmd)
		G.bindings = {}
		if type(cmd) ~= "string" or cmd == "" or cmd == "reset" then
			G.pulse_acc = 1.0
			local bus_h = rawget(_G, "HellBoxBus")
			if type(bus_h) == "table" then bus_h._hp_scan_acc = 1.0 end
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
		local bus_h = rawget(_G, "HellBoxBus")
		if type(bus_h) == "table" then bus_h._hp_scan_acc = 1.0 end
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

	-- 序列化当前生效的修正参数配置供 netrec.lua 写入 .nrec 文件头 ext（不泄露私有数据，上限保护 60000 字节）
	local function serialize_kv_table(t)
		if type(t) ~= "table" then return "", 0 end
		local keys = {}
		for k, v in pairs(t) do
			if type(k) == "string" and k ~= "" and v ~= nil then
				keys[#keys + 1] = k
			end
		end
		if #keys == 0 then return "", 0 end
		table.sort(keys)
		local parts = {}
		local total = 0
		for i = 1, #keys do
			local k = keys[i]
			local v = t[k]
			local sv
			if type(v) == "boolean" then
				sv = v and "1" or "0"
			elseif type(v) == "number" then
				sv = tostring(v)
			else
				sv = tostring(v):gsub("[;\r\n]", "")
			end
			local seg = k .. "=" .. sv
			if total + #seg + 1 > 58000 then break end
			parts[#parts + 1] = seg
			total = total + #seg + 1
		end
		return table.concat(parts, ";"), #parts
	end

	local function serialize_bindings_list(list)
		if type(list) ~= "table" or #list == 0 then return "" end
		local parts = {}
		local total = 0
		for i = 1, #list do
			local b = list[i]
			if type(b) == "table" and b.target and b.effect and b.val ~= nil then
				local seg = tostring(b.target) .. ":" .. tostring(b.effect) .. ":" .. tostring(b.val)
				if total + #seg + 1 > 58000 then break end
				parts[#parts + 1] = seg
				total = total + #seg + 1
			end
		end
		return table.concat(parts, "|")
	end

	local function serialize_rules_list(list)
		if type(list) ~= "table" or #list == 0 then return "" end
		local parts = {}
		local total = 0
		for i = 1, #list do
			local r = list[i]
			if type(r) == "table" and r.event and r.action then
				local seg = table.concat({
					tostring(r.event or ""),
					tostring(r.action or ""),
					tostring(r.param or ""),
					tostring(r.dur or 0),
					tostring(r.chance or 100),
					tostring(r.cd or 0),
					tostring(r.cond or "always"),
					tostring(r.cond_val or 0),
					tostring(r.target or "self"),
				}, ":")
				if total + #seg + 1 > 58000 then break end
				parts[#parts + 1] = seg
				total = total + #seg + 1
			end
		end
		return table.concat(parts, "|")
	end

	function G.export_replay_ext()
		if is_off() then return nil end
		local s_mods, n_mods = serialize_kv_table(G.mods)
		local s_world, n_world = serialize_kv_table(G.world)
		local s_mech, n_mech = serialize_kv_table(G.mech)
		local s_bind = serialize_bindings_list(G.bindings)
		local s_rules = serialize_rules_list(G.rules)
		local s_cards = type(G.cards_str) == "string" and G.cards_str or ""
		if #s_cards > 4000 then s_cards = s_cards:sub(1, 4000) end
		if n_mods == 0 and n_world == 0 and n_mech == 0 and s_bind == "" and s_rules == "" and s_cards == "" then
			return nil
		end
		return {
			hb_cmod_mods = s_mods ~= "" and s_mods or nil,
			hb_cmod_world = s_world ~= "" and s_world or nil,
			hb_cmod_mech = s_mech ~= "" and s_mech or nil,
			hb_cmod_bind = s_bind ~= "" and s_bind or nil,
			hb_cmod_rules = s_rules ~= "" and s_rules or nil,
			hb_cmod_cards = s_cards ~= "" and s_cards or nil,
		}
	end

	-- 从 .nrec 文件头 ext 解析只读回放配置表（与 apply_* 共用解析规则）
	function G.parse_replay_ext(ext)
		if type(ext) ~= "table" then return nil end
		local mods, n1 = parse_kv(ext.hb_cmod_mods)
		local world, n2 = parse_kv(ext.hb_cmod_world)
		local mech, n3 = parse_kv(ext.hb_cmod_mech)
		local bindings = {}
		if type(ext.hb_cmod_bind) == "string" and ext.hb_cmod_bind ~= "" then
			for item in ext.hb_cmod_bind:gmatch("[^|]+") do
				local tgt, eff, val = item:match("^([%w_]+):([%w_]+):(.+)$")
				if tgt and eff and val then
					local num = tonumber(val)
					bindings[#bindings + 1] = { target = tgt, effect = eff, val = num ~= nil and num or val }
				end
			end
		end
		local rules = {}
		if type(ext.hb_cmod_rules) == "string" and ext.hb_cmod_rules ~= "" then
			for item in ext.hb_cmod_rules:gmatch("[^|]+") do
				local parts = {}
				for seg in (item .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = seg end
				if parts[1] and parts[1] ~= "" and parts[2] and parts[2] ~= "" then
					rules[#rules + 1] = { event = parts[1], action = parts[2] }
				end
			end
		end
		local cards_str = type(ext.hb_cmod_cards) == "string" and ext.hb_cmod_cards or ""
		local active_count = n1 + n2 + n3 + #bindings + #rules
		if active_count == 0 and cards_str == "" then
			return nil
		end
		return {
			mods = mods,
			world = world,
			mech = mech,
			bindings = bindings,
			rules = rules,
			cards_str = cards_str,
			active_count = active_count,
		}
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

	local function set_blackout_flashlights(state, on)
		if type(state) ~= "table" then return end
		local gl = state.generated_level
		local vanilla_dark = type(gl) == "table" and (gl.time_of_day == "night" or gl.time_of_day == "ghost_town")
		if not on and vanilla_dark then
			G.blackout_flash_units = {}
			return
		end
		if on then
			G.blackout_flash_units = G.blackout_flash_units or {}
			for _, p in ipairs(state.players or {}) do
				local go = p.player_go
				local ok, av = pcall(function() return go and go:exists() and go:get("avatar_unit") or nil end)
				if ok and av and unit_alive(av) and not G.blackout_flash_units[av] then
					G.blackout_flash_units[av] = true
					pcall(Unit.set_flow_variable, av, "ghost_town", true)
					pcall(Unit.flow_event, av, "flashlight_on")
				end
			end
		else
			for u in pairs(G.blackout_flash_units or {}) do
				if unit_alive(u) then
					pcall(Unit.set_flow_variable, u, "ghost_town", false)
					pcall(Unit.flow_event, u, "flashlight_off")
				end
			end
			G.blackout_flash_units = {}
		end
	end

	local function set_blackout_lights(state, lights_off)
		if lights_off then
			if not G.blackout_lights_off then
				local hp = rawget(_G, "HellBoxPlay")
				if type(hp) == "table" and type(hp.set_tod_lights_enabled) == "function" then
					pcall(hp.set_tod_lights_enabled, false)
				end
				G.blackout_lights_off = true
			end
			pcall(set_blackout_flashlights, state, true)
		elseif G.blackout_lights_off then
			local hp = rawget(_G, "HellBoxPlay")
			if type(hp) == "table" and type(hp.set_tod_lights_enabled) == "function" then
				pcall(hp.set_tod_lights_enabled, true)
			end
			G.blackout_lights_off = false
			pcall(set_blackout_flashlights, state, false)
		end
	end

	local function restore_tod_if_dirty(state)
		if G.blackout_lights_off then
			pcall(set_blackout_lights, state, false)
		end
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
		if type(state) == "table" then
			-- 恢复场上已缩放单位（含载具与战备）
			local to_unscale = {}
			for u in pairs(G.scaled_units or {}) do to_unscale[#to_unscale + 1] = u end
			for _, u in ipairs(to_unscale) do
				if unit_alive(u) then safe_scale(u, 1.0) end
			end
			G.scaled_units = {}
			G._spawn_cutscene_done = {}
			for u, sc in pairs(G.scaled_vehicles or {}) do
				if type(sc) == "number" and unit_alive(u) and not has_dynamic_physx_actor(u) then
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) == "table" and V3 then
						if type(U.teleport_local_scale) == "function" then
							pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
						elseif type(U.set_local_scale) == "function" then
							pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
						end
					end
				end
			end
			G.scaled_vehicles = {}
			G._turret_rso_n = 0
			G._veh_scale_applied = {}
			for u, sc in pairs(G.scaled_stratagems or {}) do
				if type(sc) == "number" and unit_alive(u) and not has_dynamic_physx_actor(u) then
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) == "table" and V3 then
						if type(U.teleport_local_scale) == "function" then
							pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
						elseif type(U.set_local_scale) == "function" then
							pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
						end
					end
				end
			end
			G.scaled_stratagems = {}
			G._strat_scale_applied = {}
			-- 放回缩放时动过的披风（藏起来的显示回来；重建过物理的按 1 倍再重建一次）
			local to_uncape = {}
			for u, st in pairs(G.cape_fix or {}) do to_uncape[#to_uncape + 1] = { u = u, st = st } end
			for _, e in ipairs(to_uncape) do
				if unit_alive(e.u) then
					if CAPE_MODE == "rebuild" then
						if type(e.st) == "table" and e.st.cu and unit_alive(e.st.cu) then pcall(rebuild_cape_actors, e.st.cu) end
					else
						sync_cape(e.u, 1.0)
					end
				end
			end
			G.cape_fix = {}
			G._cape_removed = {}
			G._cape_actors_destroyed = {}
			-- 血量上限还原与周期计时器清零统一交由 HellBoxBus
			local bus_r = rawget(_G, "HellBoxBus")
			if type(bus_r) == "table" then
				if type(bus_r.restore_hp_all) == "function" then pcall(bus_r.restore_hp_all, state) end
				if type(bus_r.reset_timers) == "function" then pcall(bus_r.reset_timers) end
			end
		end
		pcall(restore_status_templates)
		pcall(restore_strat_combos)
		pcall(restore_enemy_dense)
		pcall(restore_weapon_mods)
		pcall(restore_voice_pitch)
	end

	-- 参数更新/reset 时立即将已切回默认值的镜头/天气/光照/管理器/无限复活还原，不等下一帧或换图
	sync_defaults_now = function()
		if is_off() then return end
		local st = current_game_state()
		if not G.param_on("p_scale_on") and not G.param_on("vip_mode") and not G.param_on("juggernaut_mode") then
			pcall(restore_voice_pitch)
		end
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
		local epf, epmax, ews = 1.0, 1.0, 1.0
		local hbc = rawget(_G, "HellBoxControls")
		if type(hbc) == "table" and type(hbc.spawn_pacing_extra) == "function" then
			local ok_p, ex = pcall(hbc.spawn_pacing_extra, st)
			if ok_p and type(ex) == "table" then
				local v1, v2, v3 = tonumber(ex.patrol_interval), tonumber(ex.patrol_max), tonumber(ex.wave_interval)
				if v1 and v1 == v1 and v1 > 0 then epf = v1 end
				if v2 and v2 == v2 and v2 > 0 then epmax = v2 end
				if v3 and v3 == v3 and v3 > 0 then ews = v3 end
			end
		end
		if math.abs(pf - 1.0) < 1e-3 and math.abs(pmax - 1.0) < 1e-3 and math.abs(ws - 1.0) < 1e-3 and dd == 40
			and math.abs(epf - 1.0) < 1e-3 and math.abs(epmax - 1.0) < 1e-3 and math.abs(ews - 1.0) < 1e-3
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
		G.garrison_retry = {}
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
		G._exp_eff_avail = {}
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
		G.swap_poll_acc = 0
		G.swap_seq = 0
		G.last_swap_seq = nil
		G.last_swap_gid = nil
		G.swap_host_cleared = false
		G.swap_pending_local = nil
		G.swap_seen_active = false
		G._last_swap_raw = false
		G.swap_cam_snap_frames = 0
		if G.swap_cam_saved_interp ~= nil then
			local cm = rawget(_G, "CameraManager")
			if type(cm) == "table" then
				cm.follow_position_interp = G.swap_cam_saved_interp
			end
			G.swap_cam_saved_interp = nil
		end
		G.roulette_acc = 0
		G.limit_barrage_acc = 0
		G.starter_veh_done = false
		G.starter_veh_next_try = 0
		G.free_drone_done = false
		G.free_drone_next_try = 0
		G.blackout_lights_off = false
		G.blackout_flash_units = {}
		G.sample_count = 0
		G.lives_left = nil
		G.lives_max = nil
		G.lives_synced_solo = false
		G.potato_holder = nil
		G.potato_timer = 0
		G.vip_unit = nil
		G.vip_slot_idx = nil
		G.vip_rotate_acc = 0
		G.vip_pick_seq = 0
		G.vip_rand_salt = nil
		G.vip_wait_acc = 0
		G.vip_client_wait_acc = 0
		G.vip_grace_until = 0
		G.vip_fail_sent = false
		G.jugg_unit = nil
		G.jugg_slot_idx = nil
		G.jugg_wait_acc = 0
		G.jugg_client_wait_acc = 0
		G.jugg_picked_once = false
		G.pulse_acc = 0
		G.extra_spawned = 0
		G.err_counts = {}
		G.disabled_tags = {}
		G.last_loot_at = 0
		-- 硬约束：无条件重建所有以 Unit(lightuserdata) 为键的表，不调用 Unit.alive
		G.split_children = {}
		G.scaled_units = {}
		G._spawn_cutscene_done = {}
		G.scaled_hellpods = {}
		G.scaled_hellpod_passengers = {}
		G._hellpod_match_tries = {}
		G.scaled_stratagems = {}
		G._strat_scale_applied = {}
		G._strat_inited = setmetatable({}, { __mode = "k" })
		G._strat_orig = setmetatable({}, { __mode = "k" })
		G.scaled_vehicles = {}
		G._turret_rso_n = 0
		G._veh_scale_applied = {}
		G._veh_orig = setmetatable({}, { __mode = "k" })
		G._pending_veh_beacons = {}
		G._pending_crate_spawns = {}
		G._pending_strike_units = {}
		G.scaled_pickups = {}
		G.ragdoll_units = {}
		G._ever_scaled_ragdoll_guard = {}
		G.ragdoll_settle = {}
		G._ragdoll_settle_n = 0
		G.pending_ragdolls = {}
		G._pending_ragdoll_n = 0
		G._flying_corpses = {}
		G._flying_corpse_n = 0
		G._corpse_scale_cache = {}
		G._last_exp = nil
		G._last_hit = {}
		G.cape_fix = {}
		G._cape_removed = {}
		G._cape_actors_destroyed = {}
		G.cape_log_n = 0
		G._ragdoll_diag_n = 0
		G.kill_counts = {}
		G.hit_counts = {}
		G.eca_scale_bonus = {}
		G.blink_cd = {}
		G.counted_kills = {}
		G.dive_boom_cd_by_unit = {}
		G.dive_hit_enemies = {}
		G.ammo_hp_cd = {}
		G.turret_projectiles = {}
		G.proj_scale = {}
		G.proj_scale_log_n = 0
		G.held_owner = setmetatable({}, { __mode = "k" })
		G.held_in_hand = setmetatable({}, { __mode = "k" })
		G.attached_scaled = setmetatable({}, { __mode = "k" })
		G.attached_check = setmetatable({}, { __mode = "k" })
		G._has_scaled_enemy = false
		G._unit_prune_tick = 0
		G.weapon_synced_m = {}
		G.weapon_synced_s = {}
		G.weapon_setup_arg = {}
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
		pcall(restore_voice_pitch)
		if not in_exit and not is_off() then
			pcall(apply_strat_scramble)
		end
	end

	-- 供回放 Seek 销毁/重建实体前清空全部 Unit 键视觉缩放缓存，防止残留已销毁或刚被 DeadSync 改态的 lightuserdata
	function G.clear_replay_unit_caches()
		G.scaled_units = {}
		G._spawn_cutscene_done = {}
		G.scaled_hellpods = {}
		G.scaled_hellpod_passengers = {}
		G._hellpod_match_tries = {}
		G.scaled_stratagems = {}
		G._strat_scale_applied = {}
		G._strat_inited = setmetatable({}, { __mode = "k" })
		G._strat_orig = setmetatable({}, { __mode = "k" })
		G.scaled_vehicles = {}
		G._turret_rso_n = 0
		G._veh_scale_applied = {}
		G._veh_orig = setmetatable({}, { __mode = "k" })
		G._pending_veh_beacons = {}
		G._pending_crate_spawns = {}
		G._pending_strike_units = {}
		G.scaled_pickups = {}
		G.ragdoll_units = {}
		G._ever_scaled_ragdoll_guard = {}
		G.ragdoll_settle = {}
		G._ragdoll_settle_n = 0
		G.pending_ragdolls = {}
		G._pending_ragdoll_n = 0
		G._flying_corpses = {}
		G._flying_corpse_n = 0
		G._corpse_scale_cache = {}
		G._last_exp = nil
		G._last_hit = {}
		G.cape_fix = {}
		G._cape_removed = {}
		G._cape_actors_destroyed = {}
		G.proj_scale = {}
		G.held_owner = setmetatable({}, { __mode = "k" })
		G.held_in_hand = setmetatable({}, { __mode = "k" })
		G.attached_scaled = setmetatable({}, { __mode = "k" })
		G.attached_check = setmetatable({}, { __mode = "k" })
		G._has_scaled_enemy = false
		G._unit_prune_tick = 0
		G._replay_scale_acc = 1.0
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
						owner = gowner,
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
		if not u or not unit_alive(u) then return nil end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) ~= "table" or type(lsm.get_settings_by_unit) ~= "function" then return nil end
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
		local bus_h = rawget(_G, "HellBoxBus")
		local bus_base = (type(bus_h) == "table" and type(bus_h.unit_hp_base) == "function")
			and bus_h.unit_hp_base(current_game_state(), u) or nil
		local base_hp = bus_base or (hi and hi.max_hp or 0)
		return base_hp >= 800
	end

	local function det_pick_index(state, salt, n)
		if n <= 1 then return 1 end
		local seed = (type(state) == "table" and tonumber(state.mission_seed))
			or (type(state) == "table" and type(state.generated_level) == "table" and tonumber(state.generated_level.seed))
			or 1337
		-- Park-Miller 质数 LCG：最大中间值 2147483647 * 48271 ≈ 1.04e14 < 2^53，避免 53 位浮点低位截断导致恒选 1 号位
		local s = math.abs(math.floor(seed)) % 2147483647
		local k = math.abs(math.floor(salt or 0)) % 2147483647
		local h = (s + k * 7919 + 1) % 2147483647
		h = (h * 48271 + 12345) % 2147483647
		h = (h * 48271 + 67891) % 2147483647
		return (h % n) + 1
	end

	local function active_player_count(state)
		if type(state) ~= "table" then return 0 end
		local n = 0
		for _, p in ipairs(state.players or {}) do
			local go = p.player_go
			local ok, ex = pcall(function() return go and go:exists() end)
			if ok and ex then n = n + 1 end
		end
		-- 联机开局时客机尚未注册 player_go，仅查 state.players 会误判房间只有 1 人（房主）导致 VIP 总是落到房主头上；
		-- 补充查 NetworkGlobal.lobby:members()（与 hellbox_8p 同源），取二者最大值作为预期全员数。
		if not is_replaying() then
			local ng = rawget(_G, "NetworkGlobal")
			local lb = type(ng) == "table" and ng.lobby or nil
			if lb ~= nil then
				local ok_m, mems = pcall(function()
					return type(lb.members) == "function" and lb:members() or nil
				end)
				if ok_m and type(mems) == "table" then
					local mcnt = 0
					for _ in pairs(mems) do mcnt = mcnt + 1 end
					if mcnt > n then n = mcnt end
				end
			end
		end
		return n
	end

	local function sync_vip_slot_and_refresh(state)
		local slot_now = nil
		if G.vip_unit ~= nil then
			for _, e in ipairs(player_entries(state)) do
				if e.unit == G.vip_unit then slot_now = e.idx; break end
			end
		end
		G.vip_slot_idx = slot_now
		G.vip_grace_until = now_sec() + 3.0
		G.pulse_acc = math.max(G.pulse_acc or 0, 1.0)
		local bus_h = rawget(_G, "HellBoxBus")
		if type(bus_h) == "table" then bus_h._hp_scan_acc = 1.0 end
	end

	local handle_unit_killed

	local function ensure_roles(state, dt)
		local entries = player_entries(state)
		-- 防止 VIP 阵亡后 ensure_roles 抢在 on_player_death 之前换人导致 vip_on_death 丢失
		if G.param_on("vip_mode") and G.vip_unit ~= nil then
			local prev_vip = G.vip_unit
			local still_alive = false
			for _, e in ipairs(entries) do
				if e.unit == prev_vip then still_alive = true; break end
			end
			if not still_alive and not G.counted_kills[prev_vip] then
				local hi = unit_alive(prev_vip) and safe_hp_info(prev_vip) or nil
				if (not unit_alive(prev_vip)) or (hi and hi.is_dead) then
					if type(handle_unit_killed) == "function" then
						safe_call("vip_dead_fallback", handle_unit_killed, state, prev_vip, nil, nil, false)
					end
				end
			end
		end
		if #entries == 0 then
			G.vip_wait_acc = 0
			G.jugg_wait_acc = 0
			return
		end
		table.sort(entries, function(a, b) return (a.idx or 0) < (b.idx or 0) end)
		local expected = active_player_count(state)

		-- VIP 选人逻辑（房主权威并通过 hellbox_cmod_vip 同步槽位给客机，避免 kill_leader / rotate / random 两端分裂）
		local old_vip = G.vip_unit
		if G.param_on("vip_mode") then
			local hp = rawget(_G, "HellBoxPlay")
			local host_vip_idx = (state.is_server ~= true and type(hp) == "table") and tonumber(hp.host_vip_idx) or nil
			if host_vip_idx ~= nil then
				-- 客机端直接跟随房主广播的 VIP 槽位（无论 kill_leader 还是 random/rotate 都 100% 同步）
				local matched_u = nil
				for _, e in ipairs(entries) do
					if e.idx == host_vip_idx then matched_u = e.unit; break end
				end
				G.vip_unit = matched_u
				G.vip_slot_idx = host_vip_idx
				G.vip_wait_acc = 0
				G.vip_client_wait_acc = 0
			elseif state.is_server ~= true and (G.vip_client_wait_acc or 0) < 8.0 then
				-- 客机刚落地时先等房主通过 hellbox_cmod_vip 广播槽位，避免抢先本地乱选导致两端 VIP 分裂
				G.vip_client_wait_acc = (G.vip_client_wait_acc or 0) + (dt or 0)
				G.vip_unit = nil
				G.vip_slot_idx = nil
			else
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
				if not alive_vip and not G.vip_fail_sent then
					-- 开局 / 团灭增援时等全员落地，避免最早落地的房主总是 100% 被锁定为 VIP。
					-- 2026-12-04 实测录像：房主 1.1 秒落地，客机 5～15 秒才有角色，需结合 lobby:members() 等待全员落地。
					-- 开局第一次选人最多等 20 秒；之后（换人 / 轮换）仍最多等 3.5 秒。
					local wait_cap = ((G.vip_pick_seq or 0) == 0) and 20 or 3.5
					if expected > #entries and (G.vip_wait_acc or 0) < wait_cap then
						G.vip_wait_acc = (G.vip_wait_acc or 0) + (dt or 0)
						G.vip_unit = nil
					else
						G.vip_wait_acc = 0
						local cand = {}
						for _, e in ipairs(entries) do
							if e.unit ~= G.vip_unit or #entries == 1 then cand[#cand + 1] = e.unit end
						end
						G.vip_pick_seq = (G.vip_pick_seq or 0) + 1
						-- 房主选完会通过房间数据广播槽位，客机照抄，所以房主端使用真随机（叠加时间/高精计时熵）确保全员等概率：
						local pick_idx
						if state.is_server == true and #cand > 1 then
							local ok_t, t = pcall(os.time)
							local extra = ((ok_t and tonumber(t)) or 0) % 1000003 + math.floor((now_sec() * 100000) % 999983)
							local mix = (math.random(1, #cand * 997) + extra + G.vip_pick_seq * 131) % #cand
							pick_idx = mix + 1
						else
							pick_idx = det_pick_index(state, G.vip_pick_seq * 131, #cand)
						end
						G.vip_unit = cand[pick_idx]
					end
				else
					G.vip_wait_acc = 0
				end
				-- 记录房主当前 VIP 的槽位号供 hellbox_play.lua 实时广播
				local slot_now = nil
				for _, e in ipairs(entries) do
					if e.unit == G.vip_unit then slot_now = e.idx; break end
				end
				G.vip_slot_idx = slot_now
			end
			if G.vip_unit ~= old_vip then
				-- VIP 变更/轮换时给 3 秒拴绳缓冲并立刻触发下一帧体型/血量刷新
				G.vip_grace_until = now_sec() + 3.0
				G.pulse_acc = math.max(G.pulse_acc or 0, 1.0)
				local bus_h = rawget(_G, "HellBoxBus")
				if type(bus_h) == "table" then bus_h._hp_scan_acc = 1.0 end
			end
		else
			G.vip_unit = nil
			G.vip_slot_idx = nil
			G.vip_wait_acc = 0
			G.vip_client_wait_acc = 0
		end

		-- 玩家大魔王（Juggernaut）房主权威选人并通过 hellbox_cmod_jugg 同步槽位，避免主客机选成不同人
		local old_jugg = G.jugg_unit
		if G.param_on("juggernaut_mode") then
			local hp = rawget(_G, "HellBoxPlay")
			local host_jugg_idx = (state.is_server ~= true and type(hp) == "table") and tonumber(hp.host_jugg_idx) or nil
			if host_jugg_idx ~= nil then
				local matched_j = nil
				for _, e in ipairs(entries) do
					if e.idx == host_jugg_idx then matched_j = e.unit; break end
				end
				G.jugg_unit = matched_j
				G.jugg_slot_idx = host_jugg_idx
				G.jugg_wait_acc = 0
				G.jugg_client_wait_acc = 0
			elseif state.is_server ~= true and (G.jugg_client_wait_acc or 0) < 8.0 then
				G.jugg_client_wait_acc = (G.jugg_client_wait_acc or 0) + (dt or 0)
				G.jugg_unit = nil
				G.jugg_slot_idx = nil
			else
				local alive_j = false
				for _, e in ipairs(entries) do
					if e.unit == G.jugg_unit then alive_j = true; break end
				end
				if not alive_j then
					local j_wait_cap = G.jugg_picked_once and 3.5 or 20
					if expected > #entries and (G.jugg_wait_acc or 0) < j_wait_cap then
						G.jugg_wait_acc = (G.jugg_wait_acc or 0) + (dt or 0)
						G.jugg_unit = nil
					else
						G.jugg_wait_acc = 0
						G.jugg_picked_once = true
						G.jugg_unit = entries[det_pick_index(state, 997, #entries)].unit
					end
				else
					G.jugg_wait_acc = 0
				end
				local jslot_now = nil
				for _, e in ipairs(entries) do
					if e.unit == G.jugg_unit then jslot_now = e.idx; break end
				end
				G.jugg_slot_idx = jslot_now
			end
			if G.jugg_unit ~= old_jugg then
				G.pulse_acc = math.max(G.pulse_acc or 0, 1.0)
				local bus_h = rawget(_G, "HellBoxBus")
				if type(bus_h) == "table" then bus_h._hp_scan_acc = 1.0 end
			end
		else
			G.jugg_unit = nil
			G.jugg_slot_idx = nil
			G.jugg_wait_acc = 0
			G.jugg_client_wait_acc = 0
		end
	end

	-- 目标匹配器：判断单位 u 是否属于目标 target
	function G.matches_target(state, u, target)
		if not u then return false end
		local is_p = is_player_unit(u)
		local is_e = is_enemy_unit(u)
		if target == "all_players" then return is_p end
		if target == "vip" then return is_p and G.param_on("vip_mode") and G.vip_unit ~= nil and u == G.vip_unit end
		if target == "guards" then return is_p and G.param_on("vip_mode") and G.vip_unit ~= nil and u ~= G.vip_unit end
		if target == "potato" then return is_p and G.potato_holder ~= nil and u == G.potato_holder end
		if target == "juggernaut" then return is_p and G.param_on("juggernaut_mode") and G.jugg_unit ~= nil and u == G.jugg_unit end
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

			-- K01 潜兵体格配平：全体潜兵（倍率 / 固定锁血）
			local k01_hp_mode = tostring(G.param("k01_hp_mode", "mult"))
			if k01_hp_mode == "fixed" then
				local k01_fixed = clamp(tonumber(G.param("k01_hp_fixed", 100)) or 100, 1, 500)
				local base_hp = 100
				local em = type(state) == "table" and state.entity_manager or nil
				local hgrp = type(em) == "table" and type(em.component_name_to_contexts) == "table" and em.component_name_to_contexts.health or nil
				local hctx = type(hgrp) == "table" and type(hgrp.master) == "table" and hgrp.master[u] or nil
				local hi = type(hctx) == "table" and type(hctx.state) == "table" and hctx.state.health_info or nil
				if type(hi) == "table" and type(hi.health) == "number" and hi.health > 0 then
					base_hp = hi.health
				else
					local lsm = rawget(_G, "LuaSettingsManager")
					if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
						local ok_s, s = pcall(lsm.get_settings_by_unit, lsm, u)
						if ok_s and type(s) == "table" and type(s.health_info) == "table" and type(s.health_info.health) == "number" and s.health_info.health > 0 then
							base_hp = s.health_info.health
						end
					end
				end
				prof.hp_mult = prof.hp_mult * (k01_fixed / base_hp)
			else
				local k01_hp = clamp(tonumber(G.param("k01_hp_mult", 1.0)) or 1.0, 0.10, 5.00)
				prof.hp_mult = prof.hp_mult * k01_hp
			end
			local k01_dmg_out = clamp(tonumber(G.param("k01_dmg_out", 1.0)) or 1.0, 0.25, 5.00)
			local k01_dmg_in = clamp(tonumber(G.param("k01_dmg_in", 1.0)) or 1.0, 0.20, 3.00)
			local k01_move = clamp(tonumber(G.param("k01_move", 1.0)) or 1.0, 0.50, 1.60)
			prof.dmg_mult = prof.dmg_mult * k01_dmg_out
			prof.dmg_taken = prof.dmg_taken * k01_dmg_in
			prof.speed_mult = prof.speed_mult * k01_move
		elseif is_e then
			local esc = tonumber(G.param("enemy_scale", 1.0)) or 1.0
			prof.scale = prof.scale * esc
			if G.param_on("enemy_grow_hit") then
				prof.grow_on_hit = prof.grow_on_hit + 8
			end
			local blk = tonumber(G.param("enemy_blink_pct", 0)) or 0
			if blk > 0 then prof.blink_pct = math.max(prof.blink_pct, blk) end
			local ctl_e = rawget(_G, "HellBoxControls")
			if type(ctl_e) == "table" and type(ctl_e.enemy_scale_extra) == "function" then
				local ok_es, extra = pcall(ctl_e.enemy_scale_extra, state, u)
				if ok_es and type(extra) == "number" and extra == extra and extra > 0 then
					prof.scale = prof.scale * clamp(extra, 0.5, 2.0)
				end
			end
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
		prof.hp_mult = clamp(prof.hp_mult, 0.005, 10.0)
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
		if G.param_on("vip_mode") and tostring(G.param("vip_on_death", "wipe")) == "boss" then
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
			hp = clamp(tonumber(G.param("boss_hp", 0.3)) or 0.3, 0.1, 5.0),
			rush = G.param_on("boss_rush"),
		}
	end

	function G.mix_race_params()
		if not G.param_on("mix_race_on") then return nil end
		return {
			races = tostring(G.param("mix_races", "all")),
			patrol = G.param("mix_patrol_on", true) ~= false,
			alarm = G.param("mix_alarm_on", true) ~= false,
			genocide = G.param("mix_genocide_on", true) ~= false,
			ratio = tostring(G.param("mix_ratio", "equal")),
			wave_style = tostring(G.param("mix_wave_style", "per_wave")),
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

	-- 灵魂乱换：单机多手柄直接本机互换；联机由房主通过 Steam/LAN Lobby `hb_swap` 下发目标坐标（带 mission_seed + seq 防跨局串台），各客户端对自己权威角色执行原版 mover/position_teleport
	local function swap_lobby_io()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby or nil
		if type(lobby) ~= "table" or not lobby.lobby or type(lobby.is_valid) ~= "function" then
			return nil, nil
		end
		local ok_v, valid = pcall(lobby.is_valid, lobby)
		if not (ok_v and valid) then return nil, nil end
		local api = (lobby.backend_type == "STEAM" and rawget(_G, "SteamLobby"))
			or (lobby.backend_type == "LAN" and rawget(_G, "LanLobby")) or nil
		if type(api) ~= "table" then return nil, nil end
		return lobby.lobby, api
	end

	local function swap_mission_seed(state)
		local s = (type(state) == "table" and tonumber(state.mission_seed))
			or (type(state) == "table" and type(state.generated_level) == "table" and (tonumber(state.generated_level.seed) or tonumber(state.generated_level.mission_seed)))
			or 0
		return math.floor(s)
	end

	local function swap_session_gid(state)
		local gid = type(state) == "table" and state.game_id or nil
		if type(gid) == "string" and gid ~= "" then
			return (gid:gsub("[|%s]", ""))
		end
		return ""
	end

	-- 位置交换禁换状态表：空投仓入场/出舱演出、载具内、阵亡、撤离登机、跳包滞空、瞬移、对话过场严禁换位；
	-- 做任务按终端（CharacterStateInteractObjective / CharacterStateInteract）、搬运任务物品（CharacterStateCarry）以及倒地态（CharacterStateDowned*）均允许正常互换。
	local SWAP_FORBIDDEN_STATES = {
		CharacterStateCutscene = true,
		CharacterStateSeated = true,
		CharacterStateDead = true,
		CharacterStateExtract = true,
		CharacterStateTeleport = true,
		CharacterStateJump = true,
		CharacterStateDialogue = true,
		CharacterStateSleep = true,
	}

	local function can_swap_player_unit(state, u, is_owned, slot_idx)
		if not unit_alive(u) then return false end
		if player_seat_unit(u) ~= nil then return false end
		local ea = rawget(_G, "EntityAux")
		local U = rawget(_G, "Unit")
		if type(ea) ~= "table" or type(U) ~= "table" then return false end

		-- 核对 player_go：已撤离或当前 avatar_unit 不再指向该单位时禁止换位
		if type(state) == "table" and type(state.players) == "table" and slot_idx then
			local p = state.players[slot_idx]
			local go = type(p) == "table" and p.player_go or nil
			if go then
				local ok_go, extracted, cur_av = pcall(function()
					if not go:exists() then return true, nil end
					local ex = (type(go.has) == "function" and not go:has("has_extracted")) and false or go:get("has_extracted")
					return ex == true, go:get("avatar_unit")
				end)
				if not ok_go or extracted or (cur_av ~= nil and cur_av ~= u) then
					return false
				end
			end
		end

		local is_downed_alive = false
		local hi = safe_hp_info(u)
		if hi then
			if hi.is_dead then return false end
			if hi.is_downed then
				is_downed_alive = true
			end
		end
		if type(ea.state) == "function" then
			local ok_hs, hs = pcall(ea.state, u, "health")
			if ok_hs and type(hs) == "table" then
				if hs.is_dead then
					return false
				end
				if hs.is_downed then
					is_downed_alive = true
				elseif type(hs.constitution) == "number" and type(hs.hitpoints) == "number" and hs.hitpoints <= hs.constitution then
					return false
				end
			end
			-- character 从端状态网络同步字段：空投仓落地演出（CharacterStateCutscene）、跳包飞行（CharacterStateJump）、
			-- 撤离登机（CharacterStateExtract）期间 collision_enabled 均为 false，房主借此可精确识别远端客机禁换态；
			-- 倒地未死态允许正常换位，不因碰撞标记误拦。
			local ok_cs, cs = pcall(ea.state, u, "character")
			if ok_cs and type(cs) == "table" then
				if cs.has_spawned == false or cs.is_seated == true or cs.has_extracted == true then
					return false
				end
				if cs.collision_enabled == false and not is_downed_alive then
					return false
				end
			end
		end

		if type(U.world_position) == "function" then
			local ok_p, pos = pcall(U.world_position, u, 0)
			if not (ok_p and pos and type(pos.x) == "number" and type(pos.y) == "number" and type(pos.z) == "number") then
				return false
			end
			if pos.x ~= pos.x or pos.y ~= pos.y or pos.z ~= pos.z or pos.z < -1.2 or pos.z > 15.0 then
				return false
			end
		end

		local owned = (is_owned == true) or unit_owned(u)
		if owned then
			-- 本机权威角色必须拥有有效 Mover（空投仓演出与撤离爬舱期 Mover 为 nil）且不在禁换状态机内
			if type(U.mover) == "function" then
				local ok_mv, mv = pcall(U.mover, u)
				if not (ok_mv and mv ~= nil) then
					return false
				end
			end
			local cm = (type(ea.state_master) == "function" and select(2, pcall(ea.state_master, u, "character"))) or nil
			if type(cm) == "table" then
				local sname = type(cm.current_state) == "table" and cm.current_state.name or nil
				if type(sname) == "string" and SWAP_FORBIDDEN_STATES[sname] then
					return false
				end
				-- 在车内或正在上车过渡期严禁换位（按任务终端交互与倒地态均允许换位）
				if cm.current_seat_unit and unit_alive(cm.current_seat_unit) then
					return false
				end
				local seated_cls = rawget(_G, "CharacterStateSeated")
				if seated_cls ~= nil and cm.interact_target_state == seated_cls then
					return false
				end
			end
		end

		return true
	end

	local function resolve_safe_swap_pos(state, u, target_pos)
		if not target_pos then return nil end
		local U = rawget(_G, "Unit")
		local V3 = rawget(_G, "Vector3")
		if type(U) ~= "table" or not V3 then return target_pos end
		local has_fits = type(U.mover_fits_at) == "function"
		if not has_fits then return target_pos end

		local pw = nil
		local PW = rawget(_G, "PhysicsWorld")
		local ray_fn = type(PW) == "table" and (type(PW.immediate_raycast) == "function" and PW.immediate_raycast or (type(PW.raycast) == "function" and PW.raycast)) or nil
		if type(state) == "table" and type(state.world_proxy) == "table"
			and type(state.world_proxy.get_physics_world) == "function"
			and ray_fn then
			local ok_pw, res_pw = pcall(state.world_proxy.get_physics_world, state.world_proxy)
			if ok_pw then pw = res_pw end
		end

		local function fits_with_ground(cand, check_ground)
			if check_ground and pw and ray_fn then
				local ok_r, hit, hit_pos = pcall(
					ray_fn, pw,
					V3(cand.x, cand.y, cand.z + 1.8),
					V3(0, 0, -1), 4.5,
					"closest", "types", "statics", "collision_filter", "spawn_check"
				)
				if not (ok_r and hit and hit_pos and type(hit_pos.z) == "number") then
					return nil
				end
				cand = V3(cand.x, cand.y, hit_pos.z + 0.08)
			end
			local ok_f, ok_fit = pcall(U.mover_fits_at, u, 0, cand)
			if ok_f and ok_fit == true then
				return cand
			end
			return nil
		end

		-- 优先尝试原坐标与微抬高度（兼容斜坡/楼梯/地面起伏）
		for _, dz in ipairs({ 0.0, 0.12, 0.28, 0.45 }) do
			local p = fits_with_ground(V3(target_pos.x, target_pos.y, target_pos.z + dz), false)
			if p then return p end
		end

		-- 若目标点贴墙或被刚落地空投舱/本机另一手柄胶囊体占住，沿 8 方向小步外推寻找安全落脚点
		local dirs = {
			{ 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
			{ 0.707, 0.707 }, { -0.707, 0.707 }, { 0.707, -0.707 }, { -0.707, -0.707 },
		}
		for _, r in ipairs({ 0.65, 1.25, 1.85 }) do
			for _, d in ipairs(dirs) do
				local cand = V3(target_pos.x + d[1] * r, target_pos.y + d[2] * r, target_pos.z + 0.12)
				local p = fits_with_ground(cand, true)
				if p then return p end
			end
		end

		return nil
	end

	local function fire_teleport_cape(u)
		-- 仅在本地触发骨骼动画事件复位披风（参考原版 CharacterComponent.setup_slave:357），
		-- 严禁调用 CharacterStateMachine.animation_event / Unit.flow_event 广播跨端 RPC 干扰状态机！
		if (CAPE_MODE == "hide" or CAPE_MODE == "destroy") and (G.scaled_units[u] ~= nil or (type(G._cape_removed) == "table" and G._cape_removed[u])) then return end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.animation_event) ~= "function" or not unit_alive(u) then return end
		if type(U.has_animation_event) == "function" then
			local ok_h, has_ev = pcall(U.has_animation_event, u, "teleport_cape")
			if not (ok_h and has_ev) then return end
		end
		pcall(U.animation_event, u, "teleport_cape")
	end

	local function ensure_swap_cam_hook()
		local cm = rawget(_G, "CameraManager")
		if type(cm) ~= "table" or type(cm.update) ~= "function" then return false end
		if G._cm_swap_snap_wrapped == cm.update or G._cm_swap_snap_tbl == cm then return true end
		local orig_upd = cm.update
		local wrapped = function(owner, dt, ...)
			local frames = tonumber(G.swap_cam_snap_frames) or 0
			if frames > 0 and type(owner) == "table" then
				if G.swap_cam_saved_interp == nil and type(owner.follow_position_interp) == "number" then
					G.swap_cam_saved_interp = owner.follow_position_interp
				end
				-- 原版 CameraManager.update 使用 pos + (goal - pos) * dt * interp，
				-- 让 interp = 1 / dt 使单帧精确收敛 100% 且绝不过冲；
				-- 返回前把 interp 设为 120，使紧随其后的分屏 CameraCTRL visual() 按 1 - exp(-120 * dt) 同步瞬移到位。
				local safe_dt = (type(dt) == "number" and dt > 0.001) and dt or 0.016
				owner.follow_position_interp = math.min(120, 1.0 / safe_dt)
				local ok, r1, r2, r3 = pcall(orig_upd, owner, dt, ...)
				G.swap_cam_snap_frames = frames - 1
				if ok then
					owner.follow_position_interp = 120
					return r1, r2, r3
				else
					owner.follow_position_interp = G.swap_cam_saved_interp or 0.6
					G.swap_cam_saved_interp = nil
					G.swap_cam_snap_frames = 0
					error(r1)
				end
			elseif G.swap_cam_saved_interp ~= nil and type(owner) == "table" then
				owner.follow_position_interp = G.swap_cam_saved_interp
				G.swap_cam_saved_interp = nil
			end
			return orig_upd(owner, dt, ...)
		end
		cm.update = wrapped
		G._cm_swap_snap_wrapped = wrapped
		G._cm_swap_snap_tbl = cm
		return true
	end

	local function request_swap_cam_snap(frames)
		pcall(ensure_swap_cam_hook)
		G.swap_cam_snap_frames = math.max(tonumber(G.swap_cam_snap_frames) or 0, tonumber(frames) or 8)
	end

	local function swap_teleport_unit(u, pos, state, slot_idx)
		if not unit_alive(u) or not pos then return false end
		if not unit_owned(u) then return false end
		if not can_swap_player_unit(state, u, true, slot_idx) then return false end
		return safe_call("swap_pos", function()
			local dest = resolve_safe_swap_pos(state, u, pos)
			if not dest then return false end
			fire_teleport_cape(u)
			local ea = rawget(_G, "EntityAux")
			local v3a = rawget(_G, "Vector3Aux")
			-- 若玩家正在按任务终端（CharacterStateInteractObjective / CharacterStateInteract），换位前优雅中止交互：
			-- 令原版状态机下一拍触发 on_exit（发 rpc_on_exit_interact 释放终端、切回武器并解除键鼠方向键锁定），避免瞬移后卡在终端输入态。
			if type(ea) == "table" and type(ea.state_master) == "function" then
				local ok_cm, cm = pcall(ea.state_master, u, "character")
				if ok_cm and type(cm) == "table" then
					local sname = type(cm.current_state) == "table" and cm.current_state.name or nil
					if sname == "CharacterStateInteractObjective" or (cm.current_interact_objective_unit and unit_alive(cm.current_interact_objective_unit)) then
						cm.interact_objective_aborted = true
						cm.interact_objective_aborted_timer = 0
					elseif sname == "CharacterStateInteract" and not (cm.current_seat_unit and unit_alive(cm.current_seat_unit)) then
						cm.interact_time = -1
						cm.interact_target_state = nil
						if type(cm.input) == "table" then
							cm.input.interact = false
						end
						if type(ea.queue_command_master) == "function" then
							pcall(ea.queue_command_master, u, "interactor", "abort_interaction")
						end
					end
				end
			end
			if type(ea) == "table" and type(ea.queue_command_master) == "function" then
				pcall(ea.queue_command_master, u, "health", "set_ignore_death_plane_timeout", 0.5)
			end
			if type(ea) == "table" and type(ea.queue_command_master) == "function"
				and type(v3a) == "table" and type(v3a.box) == "function" then
				ea.queue_command_master(u, "mover", "position_teleport", v3a.box({ x = 0, y = 0, z = 0 }, dest))
			else
				local mv = Unit.mover and Unit.mover(u)
				if mv and Mover and Mover.set_position then
					Mover.set_position(mv, dest)
				end
				if Unit.teleport_local_position then
					Unit.teleport_local_position(u, 0, dest)
				elseif Unit.set_local_position then
					Unit.set_local_position(u, 0, dest)
				end
			end
			request_swap_cam_snap(8)
			return true
		end)
	end

	local function swap_norm_peer(p)
		if p == nil then return "" end
		return (tostring(p):gsub("[|:,]", ""))
	end

	local function swap_parse_msg(raw)
		if type(raw) ~= "string" then return nil end
		local seq_s, seed_s, gid_s, t1_s, t2_s
		if raw:sub(1, 5) == "HBS2|" then
			-- 开局清零哨兵：HBS2|0|<seed>|<gid>（非空字符串，避免 SteamLobby.data 对 "" 返回 nil 导致客机基准未归零）
			local r_seed, r_gid = raw:match("^HBS2|0|(%-?%d+)|([^|]*)$")
			if r_seed then
				local seed = tonumber(r_seed)
				if seed then
					return { seq = 0, seed = seed, gid = r_gid or "", reset = true }
				end
			end
			seq_s, seed_s, gid_s, t1_s, t2_s = raw:match("^HBS2|(%d+)|(%-?%d+)|([^|]*)|([^|]+)|([^|]+)$")
		elseif raw:sub(1, 5) == "HBS1|" then
			seq_s, seed_s, t1_s, t2_s = raw:match("^HBS1|(%d+)|(%-?%d+)|([^|]+)|([^|]+)$")
			gid_s = ""
		else
			return nil
		end
		local seq = tonumber(seq_s)
		local seed = tonumber(seed_s)
		if not seq or not seed then return nil end
		local function parse_target(ts)
			local peer, idx_s, xs, ys, zs = ts:match("^([^:]*):(%d+):([^,]+),([^,]+),([^,]+)$")
			local idx, x, y, z = tonumber(idx_s), tonumber(xs), tonumber(ys), tonumber(zs)
			if not idx or not x or not y or not z then return nil end
			return { peer = peer or "", idx = idx, x = x, y = y, z = z }
		end
		local t1, t2 = parse_target(t1_s), parse_target(t2_s)
		if not t1 or not t2 then return nil end
		return { seq = seq, seed = seed, gid = gid_s or "", t1 = t1, t2 = t2 }
	end

	local function swap_clear_lobby_once(state)
		if G.swap_host_cleared or type(state) ~= "table" or state.is_server ~= true then return end
		local seed = swap_mission_seed(state)
		if seed == 0 then return end
		local raw_lobby, api = swap_lobby_io()
		if raw_lobby and type(api.set_data) == "function" then
			local gid = swap_session_gid(state)
			pcall(api.set_data, raw_lobby, "hb_swap", string.format("HBS2|0|%d|%s", seed, gid))
			G.swap_seq = 0
			G.swap_host_cleared = true
		end
	end

	local function swap_poll_remote(state)
		if type(state) ~= "table" or state.is_server == true or is_off() or is_replaying() then return end
		local cur_seed = swap_mission_seed(state)
		if cur_seed == 0 then return end
		local raw_lobby, api = swap_lobby_io()
		if not raw_lobby or type(api.data) ~= "function" then return end
		local ok_d, raw = pcall(api.data, raw_lobby, "hb_swap")
		if not ok_d then return end
		-- O(1) 早退：两次换位之间 20 秒内字符串完全未变，直接跳过正则解析与临时表/闭包分配（初始哨兵为 false，确保首次 nil/"" 也能正确初始化 last_swap_seq=0）
		if G._last_swap_raw ~= false and raw == G._last_swap_raw then return end
		G._last_swap_raw = raw
		-- SteamLobby.data 对未设置或已清空键会返回 nil 或 ""，两种情况均确认当前无残留并归零基准 seq
		if raw == nil or raw == "" then
			if G.last_swap_seq == nil then
				G.last_swap_seq = 0
			end
			return
		end
		if type(raw) ~= "string" then return end
		local msg = swap_parse_msg(raw)
		if not msg then return end
		if msg.seed ~= cur_seed then
			-- 跨图旧残留：确认本图尚未触发换位，允许本图后续 seq=1 正常执行
			if G.last_swap_seq == nil then
				G.last_swap_seq = 0
			end
			return
		end

		-- 收到房主本局开局哨兵（seq=0）：刷新本局 gid 并归零基准 seq 与倒计时
		if msg.reset or msg.seq == 0 then
			G.last_swap_seq = 0
			G.swap_acc = 0
			if msg.gid ~= "" then G.last_swap_gid = msg.gid end
			return
		end

		-- 以房主消息自带的 msg.gid 识别换局，不再因客机漏收 rpc_on_host_info 导致 state.game_id 不同步而拒收整局换位
		if G.last_swap_gid ~= nil and msg.gid ~= "" and G.last_swap_gid ~= msg.gid then
			G.last_swap_gid = msg.gid
			G.last_swap_seq = (msg.seq == 1) and 0 or msg.seq
			if G.last_swap_seq >= msg.seq then return end
		elseif msg.gid ~= "" then
			G.last_swap_gid = msg.gid
		end

		-- 首次轮询即见到非空换位消息（中途热加入）：仅记录基准 seq，绝不立刻补触发旧换位
		if G.last_swap_seq == nil then
			G.last_swap_seq = msg.seq
			return
		end
		if msg.seq <= G.last_swap_seq then return end
		-- 无论本机此时是否仍在空投仓落地演出中，先推进 seq 消费掉本条消息，杜绝出舱瞬间补触发旧换位；同步归零倒计时
		G.last_swap_seq = msg.seq
		G.swap_acc = 0
		G.swap_seen_active = true

		local V3 = rawget(_G, "Vector3")
		if not V3 then return end
		local net = rawget(_G, "Network")
		local ok_lp, local_peer_raw = pcall(function()
			return type(net) == "table" and type(net.peer_id) == "function" and net.peer_id() or nil
		end)
		local local_peer = ok_lp and swap_norm_peer(local_peer_raw) or ""
		local entries = player_entries(state)
		local my_entries = {}
		for _, e in ipairs(entries) do
			if e.owned and can_swap_player_unit(state, e.unit, true, e.idx) then
				my_entries[#my_entries + 1] = e
			end
		end
		if #my_entries == 0 then
			log(string.format("[swap_remote] seq=%d skipped: no eligible local avatar", msg.seq))
			return
		end
		for _, tgt in ipairs({ msg.t1, msg.t2 }) do
			local hit = nil
			for _, e in ipairs(my_entries) do
				local ep = swap_norm_peer(e.owner)
				if ep == "" then ep = local_peer end
				if tgt.peer ~= "" and ep ~= "" and ep == tgt.peer and e.idx == tgt.idx then
					hit = e; break
				end
			end
			if not hit then
				for _, e in ipairs(my_entries) do
					local ep = swap_norm_peer(e.owner)
					if ep == "" then ep = local_peer end
					if (tgt.peer ~= "" and ep ~= "" and ep == tgt.peer and #my_entries == 1)
						or (tgt.peer == "" and e.idx == tgt.idx) then
						hit = e; break
					end
				end
			end
			if hit then
				local ok_tp = swap_teleport_unit(hit.unit, V3(tgt.x, tgt.y, tgt.z), state, hit.idx)
				if not ok_tp then
					log(string.format("[swap_remote] seq=%d teleport failed idx=%d dst=(%.2f,%.2f,%.2f)", msg.seq, hit.idx or 0, tgt.x, tgt.y, tgt.z))
				end
			end
		end
	end

	-- 联机同步互换：估算远端客机安全同步提前量（仅对当前 GameSession 已同步 peer 调 Network.ping，避免引擎崩）
	function G._swap_estimate_lead(state, remote_peer)
		local lead = 0.18
		if remote_peer ~= nil then
			local ng = rawget(_G, "NetworkGlobal")
			local sess = (type(state) == "table" and state.game_session)
				or (type(ng) == "table" and ng.session) or nil
			local net = rawget(_G, "Network")
			if sess and type(sess.peers) == "function" and type(net) == "table" and type(net.ping) == "function" then
				local ok_ps, peers = pcall(sess.peers, sess)
				if ok_ps and type(peers) == "table" then
					local found = false
					for _, pr in ipairs(peers) do
						if pr == remote_peer then found = true; break end
					end
					if found then
						local ok_p, rtt = pcall(net.ping, remote_peer)
						if ok_p and type(rtt) == "number" and rtt == rtt and rtt > 0 and rtt < 2.0 then
							lead = clamp(rtt * 0.5 + 0.12, 0.14, 0.35)
						end
					end
				end
			end
		end
		return lead
	end

	-- 房主每帧检查待同步本机传送：一旦观测到远端目标客机已离开原位（说明客机已收到 hb_swap 并瞬移），立刻触发房主瞬移，
	-- 实现主客机几乎同帧互换、绝不抢跑撞进客机枪口；若客机原地未动或距离过近，到达 fire_at 时自动兜底触发。
	function G._tick_pending_swap(state, now)
		local pend = G.swap_pending_local
		if type(pend) ~= "table" then return end
		local fire = (now >= (pend.fire_at or 0))
		if not fire then
			local ru = pend.remote_unit
			if not ru or not unit_alive(ru) then
				fire = true
			else
				local U = rawget(_G, "Unit")
				if type(U) == "table" and type(U.world_position) == "function" then
					local ok_rp, rp = pcall(U.world_position, ru, 0)
					if ok_rp and rp and type(rp.x) == "number" and type(rp.y) == "number" then
						local dx = rp.x - pend.rx0
						local dy = rp.y - pend.ry0
						if (dx * dx + dy * dy) >= 4.84 then -- >= 2.2m：远端客机已离位
							fire = true
						end
					end
				end
			end
		end
		if fire then
			G.swap_pending_local = nil
			local V3 = rawget(_G, "Vector3")
			if pend.unit and unit_alive(pend.unit) and V3 and pend.dx ~= nil then
				swap_teleport_unit(pend.unit, V3(pend.dx, pend.dy, pend.dz), state, pend.slot)
			end
		end
	end

	local function swap_two_players(state)
		if type(state) ~= "table" then return end
		local entries = player_entries(state)
		local cands = {}
		for _, e in ipairs(entries) do
			if can_swap_player_unit(state, e.unit, e.owned, e.idx) then
				cands[#cands + 1] = e
			end
		end
		if #cands < 2 then return end
		local i = math.random(1, #cands)
		local j = math.random(1, #cands - 1)
		if j >= i then j = j + 1 end
		local e1, e2 = cands[i], cands[j]
		local ok_p, p1, p2 = pcall(function()
			return Unit.world_position(e1.unit, 0), Unit.world_position(e2.unit, 0)
		end)
		if not (ok_p and p1 and p2) then return end

		-- 单机多手柄（双方均由本机权威控制）：同一帧直接同时互换
		if e1.owned and e2.owned then
			swap_teleport_unit(e1.unit, p2, state, e1.idx)
			swap_teleport_unit(e2.unit, p1, state, e2.idx)
			return
		end

		-- 联机（含远端客机）：先通过 Lobby 下发 hb_swap，房主若参与互换则挂起等待客机离位或 RTT 对齐后同帧瞬移
		local sent_lobby = false
		local raw_lobby, api = swap_lobby_io()
		if raw_lobby and type(api.set_data) == "function" then
			local cur_seed = swap_mission_seed(state)
			local cur_gid = swap_session_gid(state)
			local cur_seq = tonumber(G.swap_seq) or 0
			if type(api.data) == "function" then
				local ok_d, prev = pcall(api.data, raw_lobby, "hb_swap")
				local pm = ok_d and swap_parse_msg(prev) or nil
				if pm and pm.seed == cur_seed and (pm.gid == "" or cur_gid == "" or pm.gid == cur_gid) and pm.seq > cur_seq then
					cur_seq = pm.seq
				end
			end
			cur_seq = cur_seq + 1
			G.swap_seq = cur_seq
			local peer1 = swap_norm_peer(e1.owner)
			local peer2 = swap_norm_peer(e2.owner)
			local payload = string.format(
				"HBS2|%d|%d|%s|%s:%d:%.2f,%.2f,%.2f|%s:%d:%.2f,%.2f,%.2f",
				cur_seq, cur_seed, cur_gid,
				peer1, tonumber(e1.idx) or 1, p2.x, p2.y, p2.z,
				peer2, tonumber(e2.idx) or 2, p1.x, p1.y, p1.z
			)
			sent_lobby = pcall(api.set_data, raw_lobby, "hb_swap", payload) == true
		end

		if e1.owned or e2.owned then
			local host_e = e1.owned and e1 or e2
			local rem_e = e1.owned and e2 or e1
			local dst = e1.owned and p2 or p1
			local V3 = rawget(_G, "Vector3")
			if sent_lobby and V3 then
				-- 仅保存纯数字坐标（严禁跨帧持有 Stingray 临时 Vector3 对象），触发帧再构造 Vector3
				local lead = G._swap_estimate_lead(state, rem_e.owner)
				G.swap_pending_local = {
					unit = host_e.unit,
					dx = dst.x,
					dy = dst.y,
					dz = dst.z,
					slot = host_e.idx,
					remote_unit = rem_e.unit,
					rx0 = dst.x,
					ry0 = dst.y,
					fire_at = now_sec() + lead,
				}
			else
				swap_teleport_unit(host_e.unit, dst, state, host_e.idx)
			end
		end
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
			if G.param_on("vip_mode") then
				local avs = all_alive_avatars(state)
				if #avs > 1 then
					local cand = {}
					for _, u in ipairs(avs) do if u ~= G.vip_unit then cand[#cand + 1] = u end end
					if #cand > 0 then
						G.vip_pick_seq = (G.vip_pick_seq or 0) + 1
						G.vip_unit = cand[det_pick_index(state, G.vip_pick_seq * 131, #cand)]
						sync_vip_slot_and_refresh(state)
					end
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

	-- ============================================================ 局内实时 HUD 状态栏行生成（交由 HellBoxBus 统一排布）
	local function build_status_hud_lines(state, now)
		if is_off() or not state then return nil end
		if next(G.mods) == nil and next(G.world) == nil and next(G.mech) == nil
			and (G.safe_zone_rad or 0) <= 0 and (G.buff_dmg or 0) <= 0 and (G.buff_speed or 0) <= 0
			and (G.god_until or 0) <= 0 and (G.emp_active_until or 0) <= 0 and (G.lava_active_until or 0) <= 0 then
			return nil
		end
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
		now = now or now_sec()
		if G.param_on("emp_on") and (G.emp_active_until or 0) > now then
			lines[#lines + 1] = { string.format("[EMP JAMMING] %.1fs", G.emp_active_until - now), Color(255, 110, 210, 255) }
		end
		if (G.blackout_rem or 0) > 0 then
			lines[#lines + 1] = { string.format("[BLACKOUT] %.1fs", G.blackout_rem), Color(255, 140, 170, 255) }
		end
		if (G.lava_active_until or 0) > now then
			lines[#lines + 1] = { string.format("[FLOOR IS LAVA] %.1fs - DIVE / JUMP!", G.lava_active_until - now), Color(255, 255, 90, 60) }
		end
		local swap_sec = tonumber(G.param("soul_swap_sec", 0)) or 0
		if swap_sec > 0 then
			local rem = math.max(0, swap_sec - (G.swap_acc or 0))
			local col = rem <= 3.0 and Color(255, 255, 95, 70) or Color(255, 175, 210, 255)
			lines[#lines + 1] = { string.format("[SOUL SWAP] %.1fs", rem), col }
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
		return #lines > 0 and lines or nil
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
		-- 0. 初始化共享命数池（单人同步 extra_lives；HUD 由 HellBoxBus 统一注册）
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

		-- 1. 全局时间流速（仅单人/本地同屏生效，避免联机单端变速时钟漂移断线；superhot 交由 HellBoxControls 接管）
		if has_remote_players(state) then
			if G.time_scale_dirty or (_G.TIME_SCALE and _G.TIME_SCALE ~= 1) then
				_G.TIME_SCALE = 1
				G.time_scale_dirty = false
			end
		elseif tostring(G.param("time_mode", "fixed")) ~= "superhot" then
			local want_ts = G.compute_time_scale(G.mission_elapsed, now)
			if math.abs((_G.TIME_SCALE or 1.0) - want_ts) > 1e-3 then
				_G.TIME_SCALE = want_ts
				G.time_scale_dirty = math.abs(want_ts - 1.0) > 1e-3
			end
		end

		-- 2. 昼夜循环 / 停电 / 瞬间黑夜（严格 real_ghost_ok 防闪退 + 切回 vanilla 完整还原 + 停电时真正关掉地图灯光并开手电）
		local gl = state.generated_level
		local tod_w = G.compute_tod_weights(G.mission_elapsed, now, gl)
		local env_m = tostring(G.param("env_mode", "vanilla"))
		local bo = tonumber(G.param("blackout_interval", 0)) or 0
		if bo <= 0 and env_m == "blackout" then bo = 60 end
		local bo_def = (env_m == "blackout") and 20 or 15
		local bo_dur = math.max(3, tonumber(G.param("blackout_duration", bo_def)) or bo_def)
		local bo_rem = 0
		if (G.flash_night_until or 0) > now then
			bo_rem = G.flash_night_until - now
		elseif bo > 0 then
			local phase = (G.mission_elapsed or 0) % (bo + bo_dur)
			if phase >= bo then
				bo_rem = (bo + bo_dur) - phase
			end
		end
		G.blackout_rem = bo_rem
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
			set_blackout_lights(state, bo_rem > 0)
		elseif G.tod_dirty or G.blackout_lights_off then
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

		-- 4. 巡逻与警报管理器热更新与还原（房主；叠加 HellBoxControls.spawn_pacing_extra 额外倍率）
		if state.is_server == true then
			local epf, epmax, ews = 1.0, 1.0, 1.0
			local hbc = rawget(_G, "HellBoxControls")
			if type(hbc) == "table" and type(hbc.spawn_pacing_extra) == "function" then
				local ok_p, ex = pcall(hbc.spawn_pacing_extra, state)
				if ok_p and type(ex) == "table" then
					local v1, v2, v3 = tonumber(ex.patrol_interval), tonumber(ex.patrol_max), tonumber(ex.wave_interval)
					if v1 and v1 == v1 and v1 > 0 then epf = v1 end
					if v2 and v2 == v2 and v2 > 0 then epmax = v2 end
					if v3 and v3 == v3 and v3 > 0 then ews = v3 end
				end
			end
			local pm = state.patrol_manager
			if type(pm) == "table" then
				if not G.orig_pm then
					G.orig_pm = {
						patrol_spawn_interval = type(pm.patrol_spawn_interval) == "number" and pm.patrol_spawn_interval or nil,
						max_num_patrols = type(pm.max_num_patrols) == "number" and pm.max_num_patrols or nil,
					}
				end
				local pf = (tonumber(G.param("patrol_freq", 1.0)) or 1.0) * epf
				local pmax = (tonumber(G.param("patrol_max", 1.0)) or 1.0) * epmax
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
				local ws = (tonumber(G.param("wave_speed", 1.0)) or 1.0) * ews
				local dd = tonumber(G.param("despawn_dist", nil))
				if G.orig_em.wave_spawn_interval then
					em.wave_spawn_interval = math.max(0.2, G.orig_em.wave_spawn_interval * clamp(ws, 0.2, 4.0))
				end
				if G.orig_em.remove_enemies_far_away_radius then
					em.remove_enemies_far_away_radius = (dd and dd ~= 40) and math.max(15, dd) or G.orig_em.remove_enemies_far_away_radius
				end
			end
		end

		-- 4.5 开局空投载具 & 免费无人机（房主；仅确认投放成功才置 done，玩家未落地时每 1.5s 重试）
		if state.is_server == true then
			local sveh = tostring(G.param("starter_veh", "none"))
			if not G.starter_veh_done and sveh ~= "none" and G.mission_elapsed >= 5.0 and G.mission_elapsed <= 45.0
				and G.mission_elapsed >= (G.starter_veh_next_try or 0) then
				G.starter_veh_next_try = G.mission_elapsed + 1.5
				local sn = STARTER_VEH_STRAT[sveh]
				if not sn or safe_drop_strat(state, sn) then
					G.starter_veh_done = true
				end
			end
			local fdr = tostring(G.param("free_drone", "none"))
			if not G.free_drone_done and fdr ~= "none" and G.mission_elapsed >= 6.5 and G.mission_elapsed <= 45.0
				and G.mission_elapsed >= (G.free_drone_next_try or 0) then
				G.free_drone_next_try = G.mission_elapsed + 1.5
				local sn = FREE_DRONE_STRAT[fdr]
				if not sn or safe_drop_strat(state, sn) then
					G.free_drone_done = true
				end
			end
		end

		-- 5. 任务点重兵驻守（房主，使用 SafeSpawn 绝不闪退）
		local gmode = tostring(G.param("garrison_mode", "off"))
		if state.is_server == true and gmode ~= "off" and G.mission_elapsed >= 3.0 and type(state.mission_manager) == "table" then
			G.garrison_retry = G.garrison_retry or {}
			local objs = state.mission_manager.objectives or {}
			local gcount = tonumber(G.param("garrison_count", 12)) or 12
			local gstyle = tostring(G.param("garrison_style", "mixed"))
			local gradius = tonumber(G.param("garrison_radius", 28)) or 28
			local avs = gmode == "approach" and all_alive_avatars(state) or nil
			for oidx, obj in ipairs(objs) do
				local gret = G.garrison_retry[oidx]
				local retry_blocked = type(gret) == "table" and ((gret.tries or 0) > 10 or G.mission_elapsed < (gret.next_at or 0))
				if type(obj) == "table" and obj.name ~= "mission_objective_extract" and obj.state == "pending" and not G.garrison_done[oidx] and not retry_blocked then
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
								local n_spawned = safe_spawn_ring(state, opos, gcount, gstyle, 4, 14)
								if (tonumber(n_spawned) or 0) > 0 then
									G.garrison_done[oidx] = true
									G.garrison_retry[oidx] = nil
								else
									local prev_tries = (type(gret) == "table" and gret.tries) or 0
									G.garrison_retry[oidx] = { tries = prev_tries + 1, next_at = G.mission_elapsed + 3.0 }
								end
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
		if state.is_server == true and not G.swap_host_cleared then
			swap_clear_lobby_once(state)
		end
		if state.is_server == true and G.swap_pending_local ~= nil then
			G._tick_pending_swap(state, now)
		end
		local swap_sec = tonumber(G.param("soul_swap_sec", 0)) or 0
		if state.is_server == true and swap_sec > 0 then
			G.swap_acc = (G.swap_acc or 0) + dt
			if G.swap_acc >= swap_sec then
				G.swap_acc = 0
				swap_two_players(state)
			end
		elseif state.is_server ~= true then
			if swap_sec > 0 then
				G.swap_acc = (G.swap_acc or 0) + dt
				if G.swap_acc >= swap_sec then
					G.swap_acc = G.swap_acc % swap_sec
				end
			end
			-- 客机：已启用灵魂互换（或本局已收到过换位）时每帧读本地内存 hb_swap，消除 0~100ms 轮询延迟；未启用时每 0.25s 低频检查
			if swap_sec > 0 or G.swap_seen_active then
				swap_poll_remote(state)
			else
				G.swap_poll_acc = (G.swap_poll_acc or 0) + dt
				if G.swap_poll_acc >= 0.25 then
					G.swap_poll_acc = 0
					swap_poll_remote(state)
				end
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

			-- 定期清理已销毁 Unit lightuserdata 僵尸键（Stingray 引擎会复用已释放 Unit 句柄槽位，
			-- 若不清理，复活的新潜兵可能命中残留的 ragdoll_units / scaled_units / attached_check，且缓存表会随对局不断膨胀拖慢遍历）
			G._unit_prune_tick = (G._unit_prune_tick or 0) + 1
			if G._unit_prune_tick >= 2 then
				G._unit_prune_tick = 0
				local has_e_sc = false
				for su in pairs(G.scaled_units) do
					if not unit_alive(su) then
						G.scaled_units[su] = nil
					elseif not is_player_unit(su) then
						has_e_sc = true
					end
				end
				G._has_scaled_enemy = has_e_sc
				for ru in pairs(G.ragdoll_units) do
					if not unit_alive(ru) then G.ragdoll_units[ru] = nil end
				end
				if type(G._ever_scaled_ragdoll_guard) == "table" then
					for ru in pairs(G._ever_scaled_ragdoll_guard) do
						if not unit_alive(ru) then G._ever_scaled_ragdoll_guard[ru] = nil end
					end
				end
				if type(G.scaled_hellpods) == "table" then
					for pu in pairs(G.scaled_hellpods) do
						if not unit_alive(pu) then
							G.scaled_hellpods[pu] = nil
							if type(G._hellpod_match_tries) == "table" then G._hellpod_match_tries[pu] = nil end
						end
					end
				end
				if type(G.scaled_hellpod_passengers) == "table" then
					for au, pu in pairs(G.scaled_hellpod_passengers) do
						if not unit_alive(au) or not unit_alive(pu) then
							G.scaled_hellpod_passengers[au] = nil
						end
					end
				end
				if type(G.scaled_stratagems) == "table" then
					for su in pairs(G.scaled_stratagems) do
						if not unit_alive(su) then
							G.scaled_stratagems[su] = nil
							if type(G._strat_scale_applied) == "table" then G._strat_scale_applied[su] = nil end
						end
					end
				end
				if type(G._strat_scale_applied) == "table" then
					for su in pairs(G._strat_scale_applied) do
						if not unit_alive(su) then G._strat_scale_applied[su] = nil end
					end
				end
				if type(G.scaled_vehicles) == "table" then
					for vu in pairs(G.scaled_vehicles) do
						if not unit_alive(vu) then
							G.scaled_vehicles[vu] = nil
							if type(G._veh_scale_applied) == "table" then G._veh_scale_applied[vu] = nil end
						end
					end
				end
				if type(G._veh_scale_applied) == "table" then
					for vu in pairs(G._veh_scale_applied) do
						if not unit_alive(vu) then G._veh_scale_applied[vu] = nil end
					end
				end
				if type(G.scaled_pickups) == "table" then
					for pku in pairs(G.scaled_pickups) do
						if not unit_alive(pku) then G.scaled_pickups[pku] = nil end
					end
				end
				if type(G._pending_veh_beacons) == "table" and #G._pending_veh_beacons > 0 then
					for i = #G._pending_veh_beacons, 1, -1 do
						if (now - (G._pending_veh_beacons[i].t or 0)) > 15 then
							table.remove(G._pending_veh_beacons, i)
						end
					end
				end
				if type(G._pending_crate_spawns) == "table" and #G._pending_crate_spawns > 0 then
					for i = #G._pending_crate_spawns, 1, -1 do
						if (now - (G._pending_crate_spawns[i].t or 0)) > 10 then
							table.remove(G._pending_crate_spawns, i)
						end
					end
				end
				if (G._ragdoll_settle_n or 0) > 0 then
					for ru in pairs(G.ragdoll_settle) do
						if not unit_alive(ru) then
							G.ragdoll_settle[ru] = nil
							G._ragdoll_settle_n = math.max(0, (G._ragdoll_settle_n or 1) - 1)
						end
					end
				end
				if (G._pending_ragdoll_n or 0) > 0 then
					for ru in pairs(G.pending_ragdolls) do
						if not unit_alive(ru) then
							G.pending_ragdolls[ru] = nil
							G._pending_ragdoll_n = math.max(0, (G._pending_ragdoll_n or 1) - 1)
						end
					end
				end
				for cu in pairs(G.cape_fix) do
					if not unit_alive(cu) then G.cape_fix[cu] = nil end
				end
				if type(G._cape_removed) == "table" then
					for cu in pairs(G._cape_removed) do
						if not unit_alive(cu) then G._cape_removed[cu] = nil end
					end
				end
				if type(G._cape_actors_destroyed) == "table" then
					for cu in pairs(G._cape_actors_destroyed) do
						if not unit_alive(cu) then G._cape_actors_destroyed[cu] = nil end
					end
				end
				for pu in pairs(G.proj_scale) do
					if not unit_alive(pu) then G.proj_scale[pu] = nil end
				end
				for au in pairs(G.attached_scaled) do
					if not unit_alive(au) then G.attached_scaled[au] = nil end
				end
				if type(G.attached_check) == "table" then
					for au in pairs(G.attached_check) do
						if not unit_alive(au) then G.attached_check[au] = nil end
					end
				end
				for hu in pairs(G.held_owner) do
					if not unit_alive(hu) then G.held_owner[hu] = nil end
				end
				for hu in pairs(G.held_in_hand) do
					if not unit_alive(hu) then G.held_in_hand[hu] = nil end
				end
				if type(G._spawn_cutscene_done) == "table" then
					for su in pairs(G._spawn_cutscene_done) do
						if not unit_alive(su) then G._spawn_cutscene_done[su] = nil end
					end
				end
			end

			-- 潜兵统一应用 Profile（体型缩放；载具内保持 1.0 防车座拉伸；已绑定放大空投仓的潜兵在出舱全程保持目标体型，未绑定缩放仓的出舱仍维持 1.0 防穿模；血量倍率已迁入 HellBoxBus）
			local local_u = owned[1]
			local voice_sc = nil
			for _, u in ipairs(all_av) do
				local prof = G.resolve_profile(state, u)
				if u == local_u then
					voice_sc = prof.scale
				end
				local in_seat = player_linked_seat_unit(u) ~= nil
				local pod_u = (type(G.scaled_hellpod_passengers) == "table") and G.scaled_hellpod_passengers[u] or nil
				local in_scaled_pod = pod_u ~= nil and unit_alive(pod_u)
					and type(G.scaled_hellpods) == "table" and type(G.scaled_hellpods[pod_u]) == "number"
				local in_cutscene = (not in_seat) and (not in_scaled_pod) and G._is_in_spawn_cutscene(u)
				local want_sc = (in_seat or in_cutscene) and 1.0 or prof.scale
				if math.abs(want_sc - 1.0) > 0.03 or G.scaled_units[u] ~= nil then
					safe_scale(u, want_sc)
				end
				sync_cape(u, want_sc)
			end
			if voice_sc == nil then
				if G.param_on("p_scale_on") then
					local ptgt = tostring(G.param("p_scale_target", "all_players"))
					if ptgt == "all" or ptgt == "all_players" then
						voice_sc = tonumber(G.param("p_scale", 1.0)) or 1.0
					end
				end
			end
			set_voice_pitch_cents(scale_to_pitch_cents(voice_sc or 1.0))

			-- 护卫光环（贴近 VIP 回血 / 拴绳掉血）
			local ga_rad = tonumber(G.param("guard_aura_range", 0)) or 0
			local ga_eff = tostring(G.param("guard_aura_effect", "none"))
			local vip_pos = nil
			local vip_seat = nil
			if G.param_on("vip_mode") and G.vip_unit and unit_alive(G.vip_unit) then
				vip_seat = player_seat_unit(G.vip_unit)
				local ok_vp, vp = pcall(Unit.world_position, vip_seat or G.vip_unit, 0)
				if ok_vp then vip_pos = vp end
			end

			-- 护卫光环效果（房主权威：覆盖未装 mod 的客机护卫；同车免拴绳、轮换 3 秒宽限期、倒地不再继续扣拴绳血）
			if state.is_server == true and G.param_on("vip_mode") and vip_pos and ga_rad > 0 and G.vip_unit ~= nil
				and (ga_eff == "heal_aura" or ga_eff == "leash_hurt") then
				local in_grace = now < (G.vip_grace_until or 0)
				for _, u in ipairs(all_av) do
					if u ~= G.vip_unit and unit_alive(u) then
						safe_call("guard_aura_pulse", function()
							local u_seat = player_seat_unit(u)
							local same_veh = (u_seat ~= nil and vip_seat ~= nil and u_seat == vip_seat)
							local pos = Unit.world_position(u_seat or u, 0)
							local dv = same_veh and 0 or Vector3.distance(pos, vip_pos)
							if ga_eff == "heal_aura" and dv <= ga_rad then
								safe_heal_any(state, u, 8)
								safe_heal_any(state, G.vip_unit, 6)
							elseif ga_eff == "leash_hurt" and not same_veh and not in_grace and dv > ga_rad then
								local hi = safe_hp_info(u)
								if not hi or (not hi.is_downed and not hi.is_dead) then
									safe_hurt_player(state, u, 10, { _hb_shared = true })
								end
							end
						end)
					end
				end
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

			-- 敌军批量处理：体型缩放（支持归默认时扫描还原；血量倍率已迁入 HellBoxBus）
			if type(state.entity_manager) == "table" then
				local enemies = state.entity_manager:get_slave_entities("enemy") or {}
				local ctl_s = rawget(_G, "HellBoxControls")
				local need_enemy_scan = math.abs((tonumber(G.param("enemy_scale", 1.0)) or 1.0) - 1.0) > 0.05
					or (#G.bindings > 0)
					or G._has_scaled_enemy == true
					or (type(ctl_s) == "table" and type(ctl_s.enemy_scale_active) == "function" and ctl_s.enemy_scale_active() == true)
				if need_enemy_scan then
					for eu in pairs(enemies) do
						if unit_alive(eu) then
							local hi_e = safe_hp_info(eu)
							if not (hi_e and hi_e.is_dead) then
								local eprof = G.resolve_profile(state, eu)
								if math.abs(eprof.scale - 1.0) > 0.04 or G.scaled_units[eu] ~= nil then
									if safe_scale(eu, eprof.scale) and math.abs(eprof.scale - 1.0) > 0.04 then
										G._has_scaled_enemy = true
									end
								end
							end
						end
					end
				end

				-- 载具自动回血 / 无限弹药（遍历车载武器与机甲导弹舱，使用 set_ammo / set_full_ammo；房主支持 rpc_heal_request 跨端回血）
				if G.param_on("veh_regen") or G.param_on("veh_inf_ammo") then
					local vehs = state.entity_manager:get_slave_entities("vehicle") or {}
					for vu in pairs(vehs) do
						if unit_alive(vu) then
							if G.param_on("veh_regen") then safe_heal_any(state, vu, 18) end
							if G.param_on("veh_inf_ammo") then
								pcall(refill_vehicle_weapons, vu)
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ 回放期纯视觉表现层（严禁改动伤害/血量/移速/刷怪逻辑）
	local function cleanup_replay_visuals(state)
		if not G._replay_vis_dirty then return end
		G._replay_vis_dirty = false
		G._replay_scale_acc = 0
		pcall(restore_tod_if_dirty, state or current_game_state())
		if G.active_weather then
			pcall(restore_weather_defaults, true)
		end
		local to_unscale = {}
		for u in pairs(G.scaled_units or {}) do to_unscale[#to_unscale + 1] = u end
		for _, u in ipairs(to_unscale) do
			if unit_alive(u) then safe_scale(u, 1.0) end
		end
		G.scaled_units = {}
		G._spawn_cutscene_done = {}
		for u, sc in pairs(G.scaled_vehicles or {}) do
			if type(sc) == "number" and unit_alive(u) and not has_dynamic_physx_actor(u) then
				local U = rawget(_G, "Unit")
				local V3 = rawget(_G, "Vector3")
				if type(U) == "table" and V3 then
					if type(U.teleport_local_scale) == "function" then
						pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
					elseif type(U.set_local_scale) == "function" then
						pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
					end
				end
			end
		end
		G.scaled_vehicles = {}
		G._turret_rso_n = 0
		G._veh_scale_applied = {}
		for u, sc in pairs(G.scaled_stratagems or {}) do
			if type(sc) == "number" and unit_alive(u) and not has_dynamic_physx_actor(u) then
				local U = rawget(_G, "Unit")
				local V3 = rawget(_G, "Vector3")
				if type(U) == "table" and V3 then
					if type(U.teleport_local_scale) == "function" then
						pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
					elseif type(U.set_local_scale) == "function" then
						pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
					end
				end
			end
		end
		G.scaled_stratagems = {}
		G._strat_scale_applied = {}
		local to_uncape = {}
		for u, st in pairs(G.cape_fix or {}) do to_uncape[#to_uncape + 1] = { u = u, st = st } end
		for _, e in ipairs(to_uncape) do
			if unit_alive(e.u) then
				if CAPE_MODE == "rebuild" then
					if type(e.st) == "table" and e.st.cu and unit_alive(e.st.cu) then pcall(rebuild_cape_actors, e.st.cu) end
				else
					sync_cape(e.u, 1.0)
				end
			end
		end
		G.cape_fix = {}
		G._cape_removed = {}
		G._cape_actors_destroyed = {}
	end
	G.cleanup_replay_visuals = cleanup_replay_visuals

	local function tick_replay_visuals(state, dt)
		local np = rawget(_G, "HellBoxNetPlayState")
		if type(np) ~= "table" or np.active ~= true then
			if G._replay_vis_dirty then cleanup_replay_visuals(state) end
			return
		end
		if not state then return end
		local rc = np.replay_cmod
		local hs = np.hb_state
		if type(rc) ~= "table" and type(hs) ~= "table" then
			return
		end

		-- 1) 昼夜配色与停电视觉（观众点开回放栏「开灯」时尊重观众选择，不强压暗）
		local want_tod = (type(hs) == "table" and type(hs.tod) == "string" and hs.tod ~= "") and hs.tod or nil
		local want_bo = type(hs) == "table" and hs.blackout == true
		if not want_tod and type(rc) == "table" then
			local rtod = tostring(G.replay_param("tod", "vanilla"))
			if rtod ~= "vanilla" and rtod ~= "cycle" then
				want_tod = rtod
			end
		end
		if np.light_on == true then
			if G.blackout_lights_off then
				pcall(set_blackout_lights, state, false)
			end
		elseif want_tod or want_bo then
			local gl = state.generated_level
			local se_target = want_bo and "night" or want_tod
			if se_target == "ghost_town" and not real_ghost_ok(gl) then
				se_target = "night"
			end
			if se_target and se_target ~= "" and se_target ~= "vanilla" then
				G._replay_vis_dirty = true
				if not G.orig_tod and type(gl) == "table" then
					G.orig_tod = gl.shading_environment_setting or gl.time_of_day or "day"
				end
				G.tod_dirty = true
				if type(state.world_proxy) == "table" and type(state.world_proxy.viewports) == "table" then
					for _, vp in pairs(state.world_proxy.viewports) do
						if type(vp) == "table" and type(vp.set_shading_environment_setting) == "function" then
							pcall(vp.set_shading_environment_setting, vp, se_target, 1.0)
						end
					end
				end
			end
			if want_bo then
				G._replay_vis_dirty = true
				pcall(set_blackout_lights, state, true)
			elseif G.blackout_lights_off then
				pcall(set_blackout_lights, state, false)
			end
		elseif G.tod_dirty or G.blackout_lights_off then
			pcall(restore_tod_if_dirty, state)
		end

		-- 2) 强制天气粒子（优先读录制的动态天气，其次录像头静态配置）
		local want_w = (type(hs) == "table" and type(hs.weather) == "string" and hs.weather ~= "") and hs.weather
			or tostring(G.replay_param("weather", "vanilla"))
		if want_w ~= (G.active_weather or "vanilla") then
			if want_w == "vanilla" then
				pcall(restore_weather_defaults, true)
				G.active_weather = "vanilla"
			else
				local cm = rawget(_G, "CameraManager")
				if type(cm) == "table" then
					G._replay_vis_dirty = true
					if type(cm.remove_camera_particle) == "function" then
						pcall(cm.remove_camera_particle, cm, "hb_cmod_weather")
					end
					if want_w == "clear" and type(cm.camera_particles) == "table" then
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
					elseif WEATHER_FX[want_w] and type(cm.add_camera_particle) == "function" then
						local fx = WEATHER_FX[want_w]
						if weather_fx_allowed(state, want_w, fx) then
							pcall(cm.add_camera_particle, cm, "hb_cmod_weather", fx)
						end
					end
				end
				G.active_weather = want_w
			end
		end

		-- 3) 玩家/敌军体型缩放纯视觉同步（含 VIP / 护卫 / 玩家大魔王 / p_scale / 录制精确 player_scales，0.25s 节流，不改物理/血量）
		local vip_on = G.replay_param_on("vip_mode")
		local jugg_on = G.replay_param_on("juggernaut_mode")
		local p_sc_on = G.replay_param_on("p_scale_on")
		local p_sc = p_sc_on and clamp(tonumber(G.replay_param("p_scale", 1.0)) or 1.0, 0.35, 2.5) or 1.0
		local p_sc_tgt = tostring(G.replay_param("p_scale_target", "all_players"))
		local vip_sc = vip_on and clamp(tonumber(G.replay_param("vip_scale", 1.0)) or 1.0, 0.4, 3.0) or 1.0
		local guard_sc = vip_on and clamp(tonumber(G.replay_param("guard_scale", 1.0)) or 1.0, 0.4, 3.0) or 1.0
		local jugg_sc = jugg_on and clamp(tonumber(G.replay_param("jugg_scale", 2.0)) or 2.0, 0.4, 3.0) or 1.0
		local hs_scales = type(hs) == "table" and type(hs.player_scales) == "table" and hs.player_scales or nil
		local hs_veh_scales = type(hs) == "table" and type(hs.veh_scales) == "table" and hs.veh_scales or nil
		local hs_vip_slot = type(hs) == "table" and tonumber(hs.vip_slot) or nil
		local hs_jugg_slot = type(hs) == "table" and tonumber(hs.jugg_slot) or nil

		local e_sc = clamp(tonumber(G.replay_param("enemy_scale", G.replay_param("e_scale", 1.0))) or 1.0, 0.35, 3.0)
		local k17_sc = clamp(tonumber(G.replay_param("k17_scale_mult", 1.0)) or 1.0, 0.35, 3.0)
		local eff_e_sc = clamp(e_sc * k17_sc, 0.35, 3.0)

		local has_scaled_player = false
		for su in pairs(G.scaled_units or {}) do
			if unit_alive(su) and is_player_unit(su) then
				has_scaled_player = true
				break
			end
		end
		local need_p_scale = (hs_scales ~= nil)
			or math.abs(p_sc - 1.0) > 0.03
			or (vip_on and (math.abs(vip_sc - 1.0) > 0.03 or math.abs(guard_sc - 1.0) > 0.03))
			or (jugg_on and math.abs(jugg_sc - 1.0) > 0.03)
			or has_scaled_player
		local need_e_scale = math.abs(eff_e_sc - 1.0) > 0.03
		local need_v_scale = (hs_veh_scales ~= nil)

		if need_p_scale or need_e_scale or need_v_scale then
			G._replay_scale_acc = (G._replay_scale_acc or 0) + (type(dt) == "number" and dt or 0.016)
			if G._replay_scale_acc >= 0.25 then
				G._replay_scale_acc = 0
				G._replay_vis_dirty = true
				if need_p_scale then
					local entries = player_entries(state)
					table.sort(entries, function(a, b) return (a.idx or 0) < (b.idx or 0) end)

					-- 确定回放当前 VIP 槽位：1) 新录像精确 vip_slot；2) 旧录像从 HUD `[VIP] <name>  HP:` 反推；3) vip_pick 兜底
					local vip_slot = nil
					if vip_on then
						if hs_vip_slot and hs_vip_slot > 0 then
							vip_slot = hs_vip_slot
						elseif type(hs) == "table" and type(hs.hud) == "table" then
							for i = 1, #hs.hud do
								local txt = type(hs.hud[i]) == "table" and hs.hud[i].text or nil
								if type(txt) == "string" then
									local vname = txt:match("^%[VIP%]%s+(.+)%s+HP:%d+%%")
									if vname then
										vname = vname:gsub("%s+$", "")
										for _, e in ipairs(entries) do
											if e.name == vname then vip_slot = e.idx; break end
										end
										if vip_slot then break end
									end
								end
							end
						end
						if vip_slot == nil and #entries > 0 then
							local pick = tostring(G.replay_param("vip_pick", "random"))
							if pick == "host" then
								for _, e in ipairs(entries) do if e.is_host then vip_slot = e.idx; break end end
							elseif pick == "p1" or pick == "p2" or pick == "p3" or pick == "p4" then
								vip_slot = tonumber(string.sub(pick, 2))
							else
								vip_slot = entries[det_pick_index(state, 131, #entries)].idx
							end
						end
					end

					local jugg_slot = nil
					if jugg_on then
						if hs_jugg_slot and hs_jugg_slot > 0 then
							jugg_slot = hs_jugg_slot
						elseif #entries > 0 then
							jugg_slot = entries[det_pick_index(state, 997, #entries)].idx
						end
					end

					local replay_voice_sc = nil
					local ea_vp = rawget(_G, "EntityAux")
					for _, e in ipairs(entries) do
						local av = e.unit
						local want_sc = 1.0
						if hs_scales ~= nil and type(hs_scales[e.idx]) == "number" then
							want_sc = clamp(hs_scales[e.idx], 0.4, 3.0)
						else
							local sc = 1.0
							if p_sc_on and math.abs(p_sc - 1.0) > 0.03 then
								local hit = (p_sc_tgt == "all" or p_sc_tgt == "all_players")
									or (p_sc_tgt == "host" and e.is_host == true)
									or (p_sc_tgt == "non_host" and e.is_host ~= true)
									or (p_sc_tgt == "vip" and vip_slot ~= nil and e.idx == vip_slot)
									or (p_sc_tgt == "guards" and vip_slot ~= nil and e.idx ~= vip_slot)
									or (p_sc_tgt == "juggernaut" and jugg_slot ~= nil and e.idx == jugg_slot)
								if hit then sc = sc * p_sc end
							end
							if vip_on and vip_slot ~= nil then
								if e.idx == vip_slot then
									sc = sc * vip_sc
								else
									sc = sc * guard_sc
								end
							end
							if jugg_on and jugg_slot ~= nil and e.idx == jugg_slot then
								sc = sc * jugg_sc
							end
							want_sc = clamp(sc, 0.4, 3.0)
						end
						local is_owned_e = false
						if av and type(ea_vp) == "table" and type(ea_vp.owned) == "function" then
							local ok_o, ow = pcall(ea_vp.owned, av)
							is_owned_e = ok_o and ow == true
						end
						if is_owned_e then
							replay_voice_sc = want_sc
						elseif replay_voice_sc == nil then
							replay_voice_sc = want_sc
						end
						if player_linked_seat_unit(av) ~= nil then
							want_sc = 1.0
						end
						if math.abs(want_sc - 1.0) > 0.03 or G.scaled_units[av] ~= nil then
							safe_scale(av, want_sc)
							sync_cape(av, want_sc)
						end
					end
					set_voice_pitch_cents(scale_to_pitch_cents(replay_voice_sc or (p_sc_on and p_sc or 1.0)))
				else
					restore_voice_pitch()
				end
				if need_v_scale and type(state.entity_storage) == "table" and type(state.entity_storage.unit) == "function"
					and type(G._register_scaled_vehicle) == "function" then
					local world = type(G._resolve_game_world) == "function" and G._resolve_game_world(nil) or nil
					for go_id, vsc in pairs(hs_veh_scales) do
						local ok_u, vu = pcall(state.entity_storage.unit, state.entity_storage, go_id)
						if ok_u and vu and unit_alive(vu) and type(vsc) == "number" then
							G._register_scaled_vehicle(vu, vsc, world)
						end
					end
				end
				if need_e_scale and type(state.entity_manager) == "table" and type(state.entity_manager.get_slave_entities) == "function" then
					local ok_en, enemies = pcall(state.entity_manager.get_slave_entities, state.entity_manager, "enemy")
					if ok_en and type(enemies) == "table" then
						for eu in pairs(enemies) do
							if unit_alive(eu) then
								local hi_e = safe_hp_info(eu)
								if not (hi_e and hi_e.is_dead) then
									if safe_scale(eu, eff_e_sc) and math.abs(eff_e_sc - 1.0) > 0.04 then
										G._has_scaled_enemy = true
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ 每帧更新
	local install_hooks
	local register_bus_contribs

	function G.tick(dt)
		-- 优先推进「缩放体型死亡延迟布娃娃」倒计时：无论正常对局、回放还是暂停均保证及时冲刷且平时零开销
		if ((G._ragdoll_settle_n or 0) > 0 or (G._pending_ragdoll_n or 0) > 0) and type(G._flush_pending_ragdolls) == "function" then
			pcall(G._flush_pending_ragdolls)
		end
		if (G._flying_corpse_n or 0) > 0 and type(G._step_flying_corpses) == "function" then
			pcall(G._step_flying_corpses, dt)
		end
		if type(G._pending_strike_units) == "table" and #G._pending_strike_units > 0 and type(G._scale_strike_spawned_unit) == "function" then
			local list = G._pending_strike_units
			G._pending_strike_units = {}
			for i = 1, #list do
				local item = list[i]
				if type(item) == "table" and item.u and unit_alive(item.u) then
					pcall(G._scale_strike_spawned_unit, item.u, item.sc)
				end
			end
		end
		if not G._bus_registered and type(register_bus_contribs) == "function" then
			pcall(register_bus_contribs)
		end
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
			if is_replaying() then
				safe_call("replay_visuals", tick_replay_visuals, current_game_state(), dt)
			elseif G._replay_vis_dirty then
				pcall(cleanup_replay_visuals, current_game_state())
			end
			return
		elseif G.was_off then
			G.was_off = false
			if G._replay_vis_dirty then
				pcall(cleanup_replay_visuals, current_game_state())
			end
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
		local bus_t = rawget(_G, "HellBoxBus")
		if type(bus_t) == "table" and type(bus_t.mission_time) == "function" then
			G.mission_elapsed = bus_t.mission_time()
		else
			G.mission_elapsed = (G.mission_elapsed or 0) + real_dt
		end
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
	handle_unit_killed = function(state, unit, attacker, owner, is_exp_kill)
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

			-- 尸爆 / 连锁殉爆（仅爆炸击杀触发 exp_chain）/ 绑定自爆（房主权威；毒爆与连锁殉爆可叠加取高伤）
			local cb = tostring(G.param("corpse_boom", "off"))
			local eprof = G.resolve_profile(state, unit)
			if is_srv and ok_p and pos then
				local has_chain = (G.param_on("exp_chain") and is_exp_kill) or eprof.corpse_boom_dmg > 0
				if cb == "poison" then
					-- 使用原版真实状态模板名字符串数组（poison_damage + poison_slow）
					local dmg = is_heavy and 260 or 140
					local rad = is_heavy and 6.0 or 4.0
					if has_chain then
						dmg = math.max(dmg, eprof.corpse_boom_dmg, is_heavy and 480 or 220)
						rad = math.max(rad, is_heavy and 6.0 or 4.2)
					end
					safe_explosion(state, pos, dmg, rad, nil, { "poison_damage", "poison_slow" })
				elseif cb == "small" or (cb == "heavy" and is_heavy) or has_chain then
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

			-- 命运共同体：一人阵亡全队重伤（房主权威触发，支持跨端 RPC 扣客机血，避免多端重复扣血）
			if is_srv and G.param("hp_link", "off") == "soul" then
				for _, other in ipairs(all_alive_avatars(state)) do
					if other ~= unit then
						local ohi = safe_hp_info(other)
						safe_hurt_player(state, other, (ohi and ohi.max_hp or 100) * 0.45, { _hb_shared = true })
					end
				end
			end

			-- VIP 阵亡后果
			if G.param_on("vip_mode") and unit == G.vip_unit then
				local on_d = tostring(G.param("vip_on_death", "wipe"))
				local guards = {}
				for _, other in ipairs(all_alive_avatars(state)) do
					if other ~= unit then guards[#guards + 1] = other end
				end
				if on_d == "wipe" then
					-- 2026-12-04 用户定：VIP 阵亡 = 任务直接失败、游戏结束（不能再丢增援救回来）。
					-- 以前是房主把其余队友一起打死：一来队友的增援还能把 VIP 救回来，二来实测
					-- 一次性打死 4 人后 3 秒内掉线 2 人。改走原版「放弃任务」那条路：房主
					-- do_abort_mission → update_host 判 game_over → 广播 rpc_on_mission_done(失败)，客机照原版结算。
					G.vip_unit = nil
					if is_srv and not G.vip_fail_sent and type(state) == "table" then
						G.vip_fail_sent = true
						if type(state.do_abort_mission) == "function" then
							local ok_a, err_a = pcall(state.do_abort_mission, state)
							if not ok_a then
								state.abort_mission = true
								state.game_over_timer = -1
								log("vip fail: do_abort_mission err " .. tostring(err_a))
							end
						else
							state.abort_mission = true
							state.game_over_timer = -1
						end
						log("vip fail: VIP 阵亡，任务失败")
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
					sync_vip_slot_and_refresh(state)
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
					-- penalize：全队受创 + 原地爆炸（房主权威，支持跨端 RPC 扣客机血）
					if is_srv then
						if ok_p and pos then safe_explosion(state, pos, 400, 7.0, nil) end
						for _, g in ipairs(guards) do safe_hurt_player(state, g, 45, { _hb_shared = true }) end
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
						local dm = clamp(tonumber(G.param("dive_dist_mult", 1.0)) or 1.0, 1.0, 3.0)
						if math.abs(dm - 1.0) > 1e-4 then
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
				-- 模块级零闭包助手：处理 exp_rad_mult / exp_dmg_mult / 连锁记录 与 爆炸粒子缩放
				G._exp_apply_params = function(pos_box, info)
					local use_info = info
					if is_off() or type(info) ~= "table" then return use_info end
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
						local V3A = rawget(_G, "Vector3Aux")
						if type(V3A) == "table" and type(V3A.unbox) == "function" then
							local ok_p, epos = pcall(V3A.unbox, pos_box)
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
					end
					return use_info
				end
				-- 判断单位是否属于载具或其挂载炮塔（返回 is_veh_related, veh_scale_or_nil）
				G._resolve_vehicle_exp_scale = function(u)
					if not u or not unit_alive(u) then return false, nil end
					local vt = G.scaled_vehicles
					if type(vt) == "table" then
						local vs = vt[u]
						if type(vs) == "number" then return true, vs end
						if vs == false then return true, nil end
					end
					local ea = rawget(_G, "EntityAux")
					if type(ea) ~= "table" or type(ea.has_component) ~= "function" then
						return false, nil
					end
					local ok_v, is_v = pcall(ea.has_component, u, "vehicle")
					if ok_v and is_v == true then
						local vs = (type(vt) == "table") and vt[u] or nil
						return true, (type(vs) == "number") and vs or nil
					end
					local ok_sw, is_sw = pcall(ea.has_component, u, "stationary_weapon")
					if ok_sw and is_sw == true then
						if type(ea.state) == "function" then
							local ok_st, sws = pcall(ea.state, u, "stationary_weapon")
							local parent = ok_st and type(sws) == "table" and sws.attached_to_unit or nil
							if parent and unit_alive(parent) and type(vt) == "table" then
								local pvs = vt[parent]
								if type(pvs) == "number" then return true, pvs end
							end
						end
						return true, nil
					end
					local ok_seat, is_seat = pcall(ea.has_component, u, "seat")
					if ok_seat and is_seat == true then
						return true, nil
					end
					return false, nil
				end
				G._exp_particle_wrap = function(w, name, pos, ...)
					local ocp = G._exp_p_orig
					local rot, scl = ...
					if name == G._exp_p_eff and rot == nil and scl == nil and not G.exp_particle_scale_bad then
						local sc = G._exp_p_sc or 1.0
						local ok_c, id = pcall(ocp, w, name, pos, Quaternion.identity(), Vector3(sc, sc, sc))
						if ok_c then return id end
						G.exp_particle_scale_bad = true
						log("explosion effect scale unsupported: " .. tostring(id))
					end
					return ocp(w, name, pos, ...)
				end
				-- 2026-12-14 视觉分档替换：Stingray 引擎 World.create_particles 的 scale 参数不缩放粒子贴图大小，
				-- 故在迷你体型（0.4x 等，缩放后半径 <= 2.0m）与巨人体型（2.5x 等，缩放后半径 >= 5.5m）时，
				-- 对可走 explosive_info.effect 的常规爆炸（如 GL-21/A/GL-8/MLS-4X/RL-112/EAT-17）按档位换用更小/更大的内置粒子特效。
				G._exp_eff_avail = G._exp_eff_avail or {}
				G._exp_can_get_particle = function(name)
					if type(name) ~= "string" or name == "" then return false end
					local cached = G._exp_eff_avail[name]
					if cached ~= nil then return cached end
					local app = rawget(_G, "Application")
					if type(app) == "table" and type(app.can_get) == "function" then
						local ok_c, yes = pcall(app.can_get, "particles", name)
						local res = (ok_c and yes == true) and true or false
						G._exp_eff_avail[name] = res
						return res
					end
					return false
				end
				G._exp_small_cands = {
					"effects/generated/wep_canister_blast",
					"effects/surface_effects/explosive_deflected",
					"effects/surface_effects/shrapnel_default",
				}
				G._exp_upgradeable_set = {
					["effects/wep_impactgrenade_explosion"] = true,
					["effects/generated/explosive_missile_anti_tank"] = true,
					["effects/generated/explosive_law"] = true,
					["effects/generated/wep_canister_blast"] = true,
					["effects/generated/explosive_cannon_turret"] = true,
				}
				G._pick_scaled_exp_effect = function(orig_eff, es, blast_r)
					if type(orig_eff) ~= "string" or orig_eff == "" or type(blast_r) ~= "number" or blast_r <= 0 then
						return orig_eff
					end
					if orig_eff:find("smoke", 1, true) or orig_eff:find("stun", 1, true)
						or orig_eff:find("static", 1, true) or orig_eff:find("plasma", 1, true)
						or orig_eff:find("toxic", 1, true) or orig_eff:find("poison", 1, true)
						or orig_eff:find("water", 1, true) or orig_eff:find("napalm", 1, true) then
						return orig_eff
					end
					if es < 0.75 and blast_r <= 2.0 then
						local cands = G._exp_small_cands
						for i = 1, #cands do
							local c = cands[i]
							if G._exp_can_get_particle(c) then return c end
						end
					elseif es > 1.35 and blast_r >= 5.5 and G._exp_upgradeable_set[orig_eff] then
						if blast_r >= 8.0 and G._exp_can_get_particle("effects/surface_effects/artillery_default") then
							return "effects/surface_effects/artillery_default"
						elseif G._exp_can_get_particle("effects/surface_effects/airstrike_default") then
							return "effects/surface_effects/airstrike_default"
						end
					end
					return orig_eff
				end
				G._unbox_vec3_xyz = function(v)
					if v == nil then return nil, nil, nil end
					local tv = type(v)
					if tv == "table" then
						if type(v.x) == "number" and type(v.y) == "number" then
							return v.x, v.y, tonumber(v.z) or 0
						end
						local V3A = rawget(_G, "Vector3Aux")
						if type(V3A) == "table" and type(V3A.unbox) == "function" then
							local ok_u, epos = pcall(V3A.unbox, v)
							if ok_u and epos ~= nil then
								v = epos
								tv = type(v)
							end
						elseif type(v.unbox) == "function" then
							local ok_u, epos = pcall(v.unbox, v)
							if ok_u and epos ~= nil then
								v = epos
								tv = type(v)
							end
						end
					end
					if tv == "table" then
						local x = tonumber(v.x) or tonumber(v[1])
						local y = tonumber(v.y) or tonumber(v[2])
						if x and y then return x, y, tonumber(v.z) or tonumber(v[3]) or 0 end
					elseif tv == "userdata" then
						local V3 = rawget(_G, "Vector3")
						if type(V3) == "table" and type(V3.to_elements) == "function" then
							local ok_e, x, y, z = pcall(V3.to_elements, v)
							if ok_e and type(x) == "number" and type(y) == "number" then
								return x, y, tonumber(z) or 0
							end
						end
						local x, y, z = v.x, v.y, v.z
						if type(x) == "number" and type(y) == "number" then
							return x, y, tonumber(z) or 0
						end
					end
					return nil, nil, nil
				end
				G._record_last_exp = function(pos_box, inf, exp_scale, attacker_unit)
					if pos_box == nil then return end
					if next(G.scaled_units) == nil and next(G._ever_scaled_ragdoll_guard) == nil then return end
					local ex, ey, ez = G._unbox_vec3_xyz(pos_box)
					if not (ex and ey) then return end
					local er = (type(inf) == "table" and tonumber(inf.blast_radius)) or 6.0
					local ef = (type(inf) == "table" and tonumber(inf.force)) or 0
					local ep = (type(inf) == "table" and (tonumber(inf.center_power) or tonumber(inf.blast_power))) or 0
					-- 友军坦克/战车/机甲/摩托碾压（VehicleComponent.update_slaves 用车头小半径 do_explosion 实现碾压！）
					local is_veh_ram = false
					local vvx, vvy = nil, nil
					if attacker_unit and unit_alive(attacker_unit) then
						local ea = rawget(_G, "EntityAux")
						if type(ea) == "table" and type(ea.has_component) == "function" then
							local ok_vh, is_vh = pcall(ea.has_component, attacker_unit, "vehicle")
							if ok_vh and is_vh == true then
								is_veh_ram = true
								if type(ea.state) == "function" then
									local ok_vs, vs = pcall(ea.state, attacker_unit, "vehicle")
									local vms = ok_vs and type(vs) == "table" and vs.mover_state or nil
									if type(vms) == "table" and vms.velocity ~= nil then
										vvx, vvy = G._unbox_vec3_xyz(vms.velocity)
									end
								end
								if not (vvx and vvy) then
									local U = rawget(_G, "Unit")
									local Q = rawget(_G, "Quaternion")
									if type(U) == "table" and type(U.world_rotation) == "function" and type(Q) == "table" and type(Q.forward) == "function" then
										local ok_r, rot = pcall(U.world_rotation, attacker_unit, 0)
										if ok_r and rot then
											local ok_f, fwd = pcall(Q.forward, rot)
											if ok_f and fwd and type(fwd.x) == "number" then
												vvx, vvy = fwd.x * 10.0, fwd.y * 10.0
											end
										end
									end
								end
							end
						end
					end
					local now = now_sec()
					local prev = G._last_exp
					-- 同帧/0.20s 内有大爆炸（如 48m 核弹）时不让紧随其后的小次生爆炸覆盖半径与威力
					if not is_veh_ram and type(prev) == "table" and (now - (prev.t or 0)) <= 0.20 and (prev.r or 0) > er * 1.35 then
						return
					end
					G._last_exp = {
						x = ex, y = ey, z = ez or 0,
						r = er, f = ef, p = ep, sc = exp_scale or 1.0,
						is_veh_ram = is_veh_ram, vvx = vvx, vvy = vvy,
						t = now,
					}
				end
				local orig_ex = exm.do_explosion
				exm.do_explosion = function(self, instigator, pos_box, info, attacker_unit, owner_unit, collision_filter)
					local use_info = info
					if not is_off() and type(info) == "table" then
						local ok_p, res_info = pcall(G._exp_apply_params, pos_box, info)
						if ok_p and type(res_info) == "table" then use_info = res_info end
					end
					G._record_last_exp(pos_box, use_info, 1.0, attacker_unit or instigator)
					-- 体型跟随：空投仓（G.scaled_hellpods）、载具/载具炮塔（G.scaled_vehicles）、蓝/绿/红战备（G.scaled_stratagems 或玩家 owner_unit）、弹/枪/怪
					-- 严格隔离：1.0× 原版载具/载具炮塔/敌军投射物/1.0×机甲导弹绝不通过 owner_unit 误吃巨人驾驶员体型；回放同样生效
					local es = nil
					if (not is_off() or is_replaying()) and type(use_info) == "table" then
						local hp_tbl = G.scaled_hellpods
						local st_tbl = G.scaled_stratagems
						local pod_sc = (type(hp_tbl) == "table") and (
							(attacker_unit and hp_tbl[attacker_unit])
							or (instigator and hp_tbl[instigator])
						) or nil
						local veh_blocked = false
						local veh_sc = nil
						if type(pod_sc) ~= "number" then
							local is_va, vsa = G._resolve_vehicle_exp_scale(attacker_unit)
							if is_va then
								veh_sc = vsa
								if type(veh_sc) ~= "number" then veh_blocked = true end
							else
								local is_vi, vsi = G._resolve_vehicle_exp_scale(instigator)
								if is_vi then
									veh_sc = vsi
									if type(veh_sc) ~= "number" then veh_blocked = true end
								end
							end
						end
						local strat_sc = (type(pod_sc) ~= "number" and type(veh_sc) ~= "number" and not veh_blocked and type(st_tbl) == "table") and (
							(attacker_unit and st_tbl[attacker_unit])
							or (instigator and st_tbl[instigator])
						) or nil
						if type(pod_sc) == "number" and pod_sc == pod_sc and pod_sc > 0 and pod_sc < math.huge then
							es = clamp(pod_sc, 0.4, 3.0)
						elseif type(veh_sc) == "number" and veh_sc == veh_sc and veh_sc > 0 and veh_sc < math.huge then
							es = clamp(veh_sc, 0.4, 3.0)
						elseif type(strat_sc) == "number" and strat_sc == strat_sc and strat_sc > 0 and strat_sc < math.huge then
							es = clamp(strat_sc, 0.4, 3.0)
						elseif not veh_blocked and type(G.hb_instigator_scale) == "function" then
							local ok_s, sv = pcall(G.hb_instigator_scale, instigator)
							if ok_s and type(sv) == "number" and sv == sv and sv > 0 and sv < math.huge then
								es = clamp(sv, 0.4, 3.0)
							end
						end
						if not es and not veh_blocked and owner_unit and unit_alive(owner_unit) and is_player_unit(owner_unit)
							and type(G._player_target_scale) == "function" then
							local blocked = false
							if instigator and unit_alive(instigator) then
								if is_enemy_unit(instigator) or (type(G._is_enemy_or_mech_proj) == "function" and G._is_enemy_or_mech_proj(instigator)) then
									blocked = true
								end
							end
							if not blocked and attacker_unit and unit_alive(attacker_unit) then
								if is_enemy_unit(attacker_unit) or (type(G._is_enemy_or_mech_proj) == "function" and G._is_enemy_or_mech_proj(attacker_unit)) then
									blocked = true
								end
							end
							if not blocked then
								local osc = G._player_target_scale(current_game_state(), owner_unit)
								if type(osc) == "number" then es = osc end
							end
						end
					end
					if not es then return orig_ex(self, instigator, pos_box, use_info, attacker_unit, owner_unit, collision_filter) end
					local sc_info = {}
					for k, v in pairs(use_info) do sc_info[k] = v end
					if not sc_info._hb_area_scaled then
						if type(sc_info.blast_radius) == "number" and sc_info.blast_radius > 0 then sc_info.blast_radius = clamp(sc_info.blast_radius * es, 0.3, 48) end
						if type(sc_info.center_radius) == "number" and sc_info.center_radius > 0 then sc_info.center_radius = clamp(sc_info.center_radius * es, 0.2, 32) end
					end
					-- 超大爆炸（如 2.5× 核弹/地狱火）保持完整伤害范围，但限幅动态刚体物理冲量 force，防止 48m 球内几十具刚体同时穿模卡顿 PhysX
					if es > 1.1 and type(sc_info.blast_radius) == "number" and sc_info.blast_radius > 20
						and type(sc_info.force) == "number" and sc_info.force > 60 then
						sc_info.force = 60
					end
					G._record_last_exp(pos_box, sc_info, es, attacker_unit or instigator)
					if type(sc_info.effect) == "string" and type(G._pick_scaled_exp_effect) == "function" then
						sc_info.effect = G._pick_scaled_exp_effect(sc_info.effect, es, sc_info.blast_radius)
					end
					local W = rawget(_G, "World")
					local ocp = type(W) == "table" and W.create_particles or nil
					local eff = sc_info.effect
					local prev_orig, prev_eff, prev_sc = G._exp_p_orig, G._exp_p_eff, G._exp_p_sc
					local wrapped_p = false
					if ocp and eff and ocp ~= G._exp_particle_wrap then
						G._exp_p_orig = ocp
						G._exp_p_eff = eff
						G._exp_p_sc = es
						W.create_particles = G._exp_particle_wrap
						wrapped_p = true
					end
					local ok_x, r1, r2, r3 = pcall(orig_ex, self, instigator, pos_box, sc_info, attacker_unit, owner_unit, collision_filter)
					if wrapped_p then
						W.create_particles = ocp
						G._exp_p_orig, G._exp_p_eff, G._exp_p_sc = prev_orig, prev_eff, prev_sc
					end
					if not ok_x then
						log("do_explosion err: " .. tostring(r1))
						return nil
					end
					return r1, r2, r3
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
									-- 按血量上限算：普通人 20，VIP（3 倍血）60（12-04 用户：输错扣血对 VIP 无效）
									local bus_hm = rawget(_G, "HellBoxBus")
									local hm = (type(bus_hm) == "table" and type(bus_hm.unit_hp_mult) == "function")
										and (tonumber(bus_hm.unit_hp_mult(st, unit)) or 1.0) or 1.0
									safe_damage(unit, 20 * math.max(1.0, hm))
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
				-- 移速当帧拦截与动画上限防滑步已统一迁入 HellBoxBus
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
				-- 5.1 缩小体型翻滚/倒地重建 c_damage_zone 时临时以 1.0 倍创建碰撞体：
				-- 原版站起重建 c_damage_zone 会烘焙当前 local_scale（如 0.4× 仅 ~0.72m 高），低于敌军 1.0m 的 los_ray 导致除狗外全图失明。
				if type(cc.handle_actors) == "function" then
					local orig_ha = cc.handle_actors
					cc.handle_actors = function(self, unit, ctx, ...)
						local sc = (unit and G.scaled_units[unit]) or nil
						local st = type(ctx) == "table" and ctx.state or nil
						local hs = type(st) == "table" and st.health_state or nil
						if type(sc) == "number" and sc < 0.99 and type(hs) == "table" then
							local lying = hs.is_downed or hs.is_dodging
							if st.was_lying ~= lying or st.was_collision_enabled ~= st.collision_enabled then
								local U = rawget(_G, "Unit")
								local V3 = rawget(_G, "Vector3")
								if type(U) == "table" and type(U.set_local_scale) == "function" and V3 then
									local W = rawget(_G, "World")
									local wp = type(self) == "table" and self.world_proxy or nil
									local world = nil
									if type(wp) == "table" and type(wp.get_world) == "function" then
										local ok_w, w = pcall(wp.get_world, wp)
										if ok_w then world = w end
									end
									pcall(U.set_local_scale, unit, 0, V3(1, 1, 1))
									if world and type(W) == "table" and type(W.update_unit) == "function" then
										pcall(W.update_unit, world, unit)
									end
									local ok_ha, r1, r2, r3 = pcall(orig_ha, self, unit, ctx, ...)
									pcall(U.set_local_scale, unit, 0, V3(sc, sc, sc))
									if world and type(W) == "table" and type(W.update_unit) == "function" then
										pcall(W.update_unit, world, unit)
									end
									if not ok_ha then error(r1) end
									return r1, r2, r3
								end
							end
						end
						return orig_ha(self, unit, ctx, ...)
					end
				end
				-- 5.2 缩放体型进入 ragdoll_die 前先瞬移复位为 1.0 倍并延迟 2 帧再切动态布娃娃（主/从端、远端 RPC 及回放统一）：
				-- 2.5× 巨人等缩放角色若同帧 set_local_scale 后立刻 ragdoll_die，18 根 kinematic 躯干刚体在 PhysX 内部仍处于 2.5× 分散坐标
				-- （或带巨大回缩速度），叠加 16 根常驻动态披风刚体，瞬间启用 1.0× 关节约束会引发 PhysX 求解器爆炸造成数秒卡顿。
				-- 解法：第 0 帧用 Unit.teleport_local_scale(1,1,1) + World.update_unit + teleport_cape + 清零动态披风速度，
				-- 并把本地 ragdoll_die 推迟 2 帧，等引擎完成 1.0× 骨骼与 PhysX 步进稳定后再平滑激活布娃娃（1.0× 普通潜兵零延迟直通）。
				local RAGDOLL_EVENTS = {
					ragdoll_die = true,
					ragdoll = true,
					death_ragdoll = true,
					death_no_ragdoll = true,
				}
				local function is_ragdoll_ev(ev)
					if ev == nil then return false end
					if RAGDOLL_EVENTS[ev] then return true end
					if type(ev) == "string" and (ev:find("ragdoll", 1, true) ~= nil or ev:find("death", 1, true) ~= nil) then
						return true
					end
					return false
				end
				G._resolve_game_world = function(world_proxy)
					if type(world_proxy) == "table" and type(world_proxy.get_world) == "function" then
						local ok_w, w = pcall(world_proxy.get_world, world_proxy)
						if ok_w and w then return w end
					end
					local wm = rawget(_G, "WorldManager")
					if type(wm) == "table" and type(wm.get_world_proxy) == "function" then
						local ok_wp, wp = pcall(wm.get_world_proxy, wm, "game_world")
						if ok_wp and type(wp) == "table" and type(wp.get_world) == "function" then
							local ok_w, w = pcall(wp.get_world, wp)
							if ok_w and w then return w end
						end
					end
					return nil
				end
				G._zero_dynamic_actor_vels = function(unit)
					if not unit or not unit_alive(unit) then return end
					local U = rawget(_G, "Unit")
					local A = rawget(_G, "Actor")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or type(A) ~= "table" or not V3
						or type(U.num_actors) ~= "function" or type(U.actor) ~= "function"
						or type(A.is_kinematic) ~= "function" then
						return
					end
					local has_sv = type(A.set_velocity) == "function"
					local has_sav = type(A.set_angular_velocity) == "function"
					if not has_sv and not has_sav then return end
					local ok_n, na = pcall(U.num_actors, unit)
					if not (ok_n and type(na) == "number" and na > 0) then return end
					local has_dyn = type(A.is_dynamic) == "function"
					local z = V3(0, 0, 0)
					for i = 0, na - 1 do
						local ok_a, act = pcall(U.actor, unit, i)
						if ok_a and act ~= nil then
							local ok_k, is_kin = pcall(A.is_kinematic, act)
							if ok_k and is_kin == false then
								local ok_d = true
								if has_dyn then
									local od, is_d = pcall(A.is_dynamic, act)
									ok_d = od and is_d == true
								end
								if ok_d then
									if has_sv then pcall(A.set_velocity, act, z) end
									if has_sav then pcall(A.set_angular_velocity, act, z) end
								end
							end
						end
					end
				end
				-- 冻结单位上所有非 kinematic 的动态 PhysX 刚体（原版官方 API Actor.set_kinematic(act, true)）：
				-- 用于彻底关闭缩放潜兵身上 16 根无用披风动态刚体，以及缩放潜兵非布娃娃死亡时杜绝任何动态刚体进入 PhysX 求解！
				G._freeze_dynamic_actors = function(unit)
					if not unit or not unit_alive(unit) then return false end
					local U = rawget(_G, "Unit")
					local A = rawget(_G, "Actor")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or type(A) ~= "table"
						or type(U.num_actors) ~= "function" or type(U.actor) ~= "function"
						or type(A.is_dynamic) ~= "function" or type(A.is_kinematic) ~= "function" then
						return false
					end
					local ok_n, na = pcall(U.num_actors, unit)
					if not (ok_n and type(na) == "number" and na > 0) then return false end
					local has_sv = V3 and type(A.set_velocity) == "function"
					local has_sav = V3 and type(A.set_angular_velocity) == "function"
					local has_sk = type(A.set_kinematic) == "function"
					local z = V3 and V3(0, 0, 0) or nil
					local froze = false
					for i = 0, na - 1 do
						local ok_a, act = pcall(U.actor, unit, i)
						if ok_a and act ~= nil then
							local ok_d, is_d = pcall(A.is_dynamic, act)
							if ok_d and is_d == true then
								local ok_k, is_k = pcall(A.is_kinematic, act)
								if ok_k and is_k == false then
									if has_sv then pcall(A.set_velocity, act, z) end
									if has_sav then pcall(A.set_angular_velocity, act, z) end
									if has_sk then
										local ok_f = pcall(A.set_kinematic, act, true)
										if ok_f then froze = true end
									end
								end
							end
						end
					end
					return froze
				end
				-- 方案 B 核心：彻底销毁缩放潜兵本体上常驻的 16 根无用动态披风物理刚体（Unit.destroy_actor），
				-- 先清速并 set_kinematic(true) 再 destroy_actor；严格限制仅在 1..16 根动态刚体且潜兵未进布娃娃时执行，绝不误伤 18 根躯干刚体！
				G._destroy_cape_dynamic_actors = function(unit, allow_pre_ragdoll)
					if not unit or not unit_alive(unit) then return 0 end
					if type(G._cape_actors_destroyed) == "table" and G._cape_actors_destroyed[unit] then
						return G._cape_actors_destroyed[unit]
					end
					if not allow_pre_ragdoll and type(G.ragdoll_units) == "table" and G.ragdoll_units[unit] then return 0 end
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.has_component) == "function" then
						local ok_c, is_c = pcall(ea.has_component, unit, "character")
						if not (ok_c and is_c == true) then return 0 end
						if not allow_pre_ragdoll and type(ea.state) == "function" then
							local ok_h, hs = pcall(ea.state, unit, "health")
							if ok_h and type(hs) == "table" and hs.is_dead == true then return 0 end
						end
					end
					local U = rawget(_G, "Unit")
					local A = rawget(_G, "Actor")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or type(A) ~= "table"
						or type(U.num_actors) ~= "function" or type(U.actor) ~= "function"
						or type(A.is_dynamic) ~= "function" or type(A.is_kinematic) ~= "function" then
						return 0
					end
					local ok_n, na = pcall(U.num_actors, unit)
					if not (ok_n and type(na) == "number" and na > 0) then return 0 end
					local idxs = {}
					for i = 0, na - 1 do
						local ok_a, act = pcall(U.actor, unit, i)
						if ok_a and act ~= nil then
							local ok_d, is_d = pcall(A.is_dynamic, act)
							if ok_d and is_d == true then
								local ok_k, is_k = pcall(A.is_kinematic, act)
								if ok_k and is_k == false then
									idxs[#idxs + 1] = i
								end
							end
						end
					end
					if #idxs < 1 or #idxs > 16 then return 0 end
					local has_sv = V3 and type(A.set_velocity) == "function"
					local has_sav = V3 and type(A.set_angular_velocity) == "function"
					local has_sk = type(A.set_kinematic) == "function"
					local has_da = type(U.destroy_actor) == "function"
					local z = V3 and V3(0, 0, 0) or nil
					local removed = 0
					for k = 1, #idxs do
						local i = idxs[k]
						local ok_a, act = pcall(U.actor, unit, i)
						if ok_a and act ~= nil then
							if has_sv then pcall(A.set_velocity, act, z) end
							if has_sav then pcall(A.set_angular_velocity, act, z) end
							if has_sk then pcall(A.set_kinematic, act, true) end
							if has_da then
								local ok_rm = pcall(U.destroy_actor, unit, i)
								if ok_rm then removed = removed + 1 end
							else
								removed = removed + 1
							end
						end
					end
					if removed > 0 and type(G._cape_actors_destroyed) == "table" then
						G._cape_actors_destroyed[unit] = removed
					end
					return removed
				end
				-- 方案 A 终极防卡死：判断潜兵是否曾缩放（或坐于缩放载具内）；若是则彻底不触发原生 18 关节 PhysX 布娃娃，
				-- 改走纯 Lua 抛物线飞尸 + 翻滚演出（0.00ms 绝对零卡顿，且保持巨人/迷你身材被炸飞翻滚的喜剧效果！）
				G._should_skip_player_ragdoll = function(unit)
					if not unit or not unit_alive(unit) then return false end
					local ea = rawget(_G, "EntityAux")
					if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return false end
					local ok_c, is_c = pcall(ea.has_component, unit, "character")
					if not (ok_c and is_c == true) then return false end
					if (type(G._ever_scaled_ragdoll_guard) == "table" and G._ever_scaled_ragdoll_guard[unit] == true)
						or (type(G.scaled_units) == "table" and G.scaled_units[unit] ~= nil)
						or (type(G._flying_corpses) == "table" and G._flying_corpses[unit] ~= nil)
						or (type(G._corpse_scale_cache) == "table" and G._corpse_scale_cache[unit] ~= nil)
						or (type(G._cape_removed) == "table" and G._cape_removed[unit] == true)
						or (type(G._cape_actors_destroyed) == "table" and G._cape_actors_destroyed[unit] ~= nil) then
						return true
					end
					local seat_u = player_seat_unit(unit)
					if seat_u ~= nil then
						if (type(G.scaled_vehicles) == "table" and type(G.scaled_vehicles[seat_u]) == "number")
							or (type(G._ever_scaled_ragdoll_guard) == "table" and G._ever_scaled_ragdoll_guard[seat_u] == true) then
							return true
						end
					end
					local U = rawget(_G, "Unit")
					if type(U) == "table" then
						if type(U.local_scale) == "function" then
							local ok_l, ls = pcall(U.local_scale, unit, 0)
							if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.03 then return true end
						end
						if type(U.world_scale) == "function" then
							local ok_wl, wls = pcall(U.world_scale, unit, 0)
							if ok_wl and wls and type(wls.x) == "number" and math.abs(wls.x - 1.0) > 0.03 then return true end
						end
					end
					return false
				end
				-- 记录冲锋虫撞击 / 生化坦克碾压 / 友军坦克战车撞压 / 空投仓砸击 / 重怪重击等非爆炸受击来源（仅对缩放潜兵 O(1) 记录）
				G._record_corpse_hit = function(unit, data)
					if not unit or type(data) ~= "table" then return end
					if not (type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(unit)) then return end
					local att = data.attacker_unit or data.owner_unit
					if not att or att == unit or not unit_alive(att) then return end
					local U = rawget(_G, "Unit")
					if type(U) ~= "table" or type(U.world_position) ~= "function" then return end
					local ok_ap, apos = pcall(U.world_position, att, 0)
					if not (ok_ap and apos and type(apos.x) == "number") then return end
					local ea = rawget(_G, "EntityAux")
					local has_ea = (type(ea) == "table" and type(ea.has_component) == "function")
					local avx, avy, aspd = 0, 0, 0
					local fx, fy = 0, 0
					local kind = nil
					local is_rush = false
					if type(U.world_rotation) == "function" then
						local Q = rawget(_G, "Quaternion")
						local ok_r, rot = pcall(U.world_rotation, att, 0)
						if ok_r and rot and type(Q) == "table" and type(Q.forward) == "function" then
							local ok_f, fwd = pcall(Q.forward, rot)
							if ok_f and fwd and type(fwd.x) == "number" then
								fx, fy = fwd.x, fwd.y
							end
						end
					end
					if has_ea then
						local ok_vh, is_vh = pcall(ea.has_component, att, "vehicle")
						if ok_vh and is_vh == true then
							kind = "vehicle"
							if type(ea.state) == "function" then
								local ok_vs, vs = pcall(ea.state, att, "vehicle")
								local vms = ok_vs and type(vs) == "table" and vs.mover_state or nil
								if type(vms) == "table" and vms.velocity ~= nil then
									local x, y = G._unbox_vec3_xyz(vms.velocity)
									if x and y then avx, avy = x, y end
								end
							end
						end
						if not kind then
							local ok_hp, is_hp = pcall(ea.has_component, att, "hellpod")
							if ok_hp and is_hp == true then kind = "hellpod" end
						end
						if not kind and is_enemy_unit(att) then
							local st_name = nil
							if type(ea.state) == "function" then
								local ok_es, es = pcall(ea.state, att, "enemy")
								if ok_es and type(es) == "table" then
									local cs = es.current_state
									st_name = (type(cs) == "table" and cs.name) or (type(cs) == "string" and cs) or nil
									local ems = es.mover_state
									if type(ems) == "table" and ems.velocity ~= nil then
										local x, y = G._unbox_vec3_xyz(ems.velocity)
										if x and y then avx, avy = x, y end
									end
								end
							end
							aspd = math.sqrt(avx * avx + avy * avy)
							if st_name == "BugTankStateRush" or st_name == "CyborgIfvStateRunOver" or st_name == "BugBossStateRush" then
								kind = "ram"
								is_rush = true
							elseif is_heavy_enemy(att) or aspd >= 4.0 then
								kind = "ram"
							end
						end
					end
					local pwr = tonumber(data.power) or tonumber(data.damage_hitpoints) or 0
					if not kind and pwr >= 180 then
						kind = "heavy_melee"
					end
					if not kind then return end
					if aspd == 0 and (avx ~= 0 or avy ~= 0) then
						aspd = math.sqrt(avx * avx + avy * avy)
					end
					if type(G._last_hit) ~= "table" then G._last_hit = {} end
					G._last_hit[unit] = {
						ax = apos.x, ay = apos.y, az = apos.z or 0,
						avx = avx, avy = avy, aspd = aspd,
						fx = fx, fy = fy,
						kind = kind, rush = is_rush, power = pwr,
						t = now_sec(),
					}
				end
				G._resolve_corpse_scale = function(unit)
					if not unit then return 1.0 end
					if type(G._corpse_scale_cache) == "table" then
						local cs = G._corpse_scale_cache[unit]
						if type(cs) == "number" and math.abs(cs - 1.0) > 0.02 then return clamp(cs, 0.4, 3.0) end
					end
					if type(G.scaled_units) == "table" then
						local su = G.scaled_units[unit]
						if type(su) == "number" and math.abs(su - 1.0) > 0.02 then return clamp(su, 0.4, 3.0) end
					end
					if type(G._player_target_scale) == "function" then
						local ok_ts, ts = pcall(G._player_target_scale, current_game_state(), unit)
						if ok_ts and type(ts) == "number" and math.abs(ts - 1.0) > 0.02 then
							return clamp(ts, 0.4, 3.0)
						end
					end
					local U = rawget(_G, "Unit")
					if type(U) == "table" and unit_alive(unit) then
						if type(U.world_scale) == "function" then
							local ok_ws, ws = pcall(U.world_scale, unit, 0)
							if ok_ws and ws and type(ws.x) == "number" and math.abs(ws.x - 1.0) > 0.02 then
								return clamp(ws.x, 0.4, 3.0)
							end
						end
						if type(U.local_scale) == "function" then
							local ok_ls, ls = pcall(U.local_scale, unit, 0)
							if ok_ls and ls and type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.02 then
								return clamp(ls.x, 0.4, 3.0)
							end
						end
					end
					return 1.0
				end
				G._apply_flying_corpse_pose = function(u, rec)
					if not u or not unit_alive(u) or type(rec) ~= "table" then return end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					local Q = rawget(_G, "Quaternion")
					if type(U) ~= "table" or not V3 then return end
					if type(U.set_local_position) == "function" then
						pcall(U.set_local_position, u, 0, V3(rec.x, rec.y, rec.z))
					end
					if type(U.set_local_rotation) == "function" and type(Q) == "table" and type(Q.from_yaw_pitch_roll) == "function" then
						local ok_q, q = pcall(Q.from_yaw_pitch_roll, rec.yaw, rec.pitch, rec.roll)
						if ok_q and q then
							pcall(U.set_local_rotation, u, 0, q)
						end
					end
					-- 保持变形后的巨人/迷你尸体体型（全动态刚体已拆/冻结，纯视觉节点缩放 0.00ms 绝不卡顿）
					local sc = rec.sc
					if type(sc) == "number" and math.abs(sc - 1.0) > 0.02 then
						local need_sc = true
						if type(U.local_scale) == "function" then
							local ok_ls, ls = pcall(U.local_scale, u, 0)
							if ok_ls and ls and type(ls.x) == "number" and math.abs(ls.x - sc) < 0.02 then
								need_sc = false
							end
						end
						if need_sc then
							if type(U.teleport_local_scale) == "function" then
								pcall(U.teleport_local_scale, u, 0, V3(sc, sc, sc))
							elseif type(U.set_local_scale) == "function" then
								pcall(U.set_local_scale, u, 0, V3(sc, sc, sc))
							end
						end
					end
				end
				G._step_flying_corpses = function(dt)
					if (G._flying_corpse_n or 0) <= 0 or type(G._flying_corpses) ~= "table" then return end
					local step = clamp(tonumber(dt) or 0.016, 0.001, 0.05)
					local ea_fc = rawget(_G, "EntityAux")
					local has_ea_st = type(ea_fc) == "table" and type(ea_fc.state) == "function"
					local dead_list = nil
					for u, rec in pairs(G._flying_corpses) do
						local drop_it = (not unit_alive(u)) or ((rec.age or 0) > 45.0)
						-- 纵深防误锁活人：若单位在飞尸表里存活且血量健康（如异常路径或复活后未清表），立即释放不锁死 45s
						if not drop_it and has_ea_st and (rec.age or 0) > 0.2 then
							local ok_fh, fhs = pcall(ea_fc.state, u, "health")
							if ok_fh and type(fhs) == "table" and fhs.is_dead == false
								and type(fhs.hitpoints) == "number" and fhs.hitpoints > 0 then
								drop_it = true
								if type(G.ragdoll_units) == "table" then G.ragdoll_units[u] = nil end
							end
						end
						if drop_it then
							dead_list = dead_list or {}
							dead_list[#dead_list + 1] = u
						else
							rec.age = (rec.age or 0) + step
							if not rec.landed then
								local grav = rec.grav or 20.0
								rec.x = rec.x + rec.vx * step
								rec.y = rec.y + rec.vy * step
								rec.z = rec.z + rec.vz * step
								rec.vz = rec.vz - grav * step
								rec.yaw = rec.yaw + rec.wy * step
								rec.pitch = rec.pitch + rec.wp * step
								rec.roll = rec.roll + rec.wr * step
								if not rec.fall_cliff and rec.vz <= 0 and rec.z <= rec.ground_z then
									rec.z = rec.ground_z
									local max_b = rec.max_bounces or 2
									if rec.vz < -2.4 and (rec.bounces or 0) < max_b then
										rec.bounces = (rec.bounces or 0) + 1
										local rest = rec.restitution or 0.42
										local keep = rec.slide_keep or 0.70
										rec.vz = -rec.vz * rest
										rec.vx = rec.vx * keep
										rec.vy = rec.vy * keep
										rec.wy = rec.wy * 0.62
										rec.wp = rec.wp * 0.62
										rec.wr = rec.wr * 0.62
									else
										rec.vz = 0
										rec.slide_t = (rec.slide_t or 0) + step
										local damp = math.max(0, 1.0 - 5.5 * step)
										rec.vx = rec.vx * damp
										rec.vy = rec.vy * damp
										rec.wy = rec.wy * damp
										rec.wp = rec.wp * damp
										rec.wr = rec.wr * damp
										if (rec.vx * rec.vx + rec.vy * rec.vy) < 0.08 or rec.slide_t > 1.8 then
											rec.vx, rec.vy, rec.vz = 0, 0, 0
											rec.wy, rec.wp, rec.wr = 0, 0, 0
											rec.pitch, rec.roll = 0, 0
											rec.landed = true
										end
									end
								elseif rec.fall_cliff and rec.z < -45.0 then
									rec.vx, rec.vy, rec.vz = 0, 0, 0
									rec.wy, rec.wp, rec.wr = 0, 0, 0
									rec.landed = true
								end
							end
							G._apply_flying_corpse_pose(u, rec)
						end
					end
					if dead_list then
						for i = 1, #dead_list do
							local du = dead_list[i]
							G._flying_corpses[du] = nil
							if type(G._corpse_scale_cache) == "table" then G._corpse_scale_cache[du] = nil end
							if type(G._last_hit) == "table" then G._last_hit[du] = nil end
							G._flying_corpse_n = math.max(0, (G._flying_corpse_n or 1) - 1)
						end
					end
				end
				-- 缩放潜兵零卡顿纯脚本抛物线飞尸：
				-- ① 拆除 12 根披风动态刚体 + 冻结残留动态刚体（0 动态刚体进入 PhysX，100% 稳 144 FPS）；
				-- ② 绝不触发原生 ragdoll_die，保留变形后的巨人/迷你身材播放 downed_idle 躺平姿态；
				-- ③ 根据真实爆炸威力与方向（核弹/空袭/火箭/地雷）夸张炸飞出屏幕平面并高速 3 轴翻滚弹跳！
				G._apply_safe_flying_corpse_death = function(unit, world_proxy, ctx)
					if not unit or not unit_alive(unit) then return false end
					local corpse_sc = G._resolve_corpse_scale(unit)
					if type(G._corpse_scale_cache) == "table" and math.abs(corpse_sc - 1.0) > 0.02 then
						G._corpse_scale_cache[unit] = corpse_sc
					end
					if type(G.ragdoll_units) == "table" then G.ragdoll_units[unit] = true end
					G.scaled_units[unit] = nil
					G.cape_fix[unit] = nil
					if type(G._ever_scaled_ragdoll_guard) == "table" then
						G._ever_scaled_ragdoll_guard[unit] = nil
					end
					local W = rawget(_G, "World")
					local world = G._resolve_game_world(world_proxy)
					local seat_u = player_seat_unit(unit)
					local seat_ground_z = nil
					local U = rawget(_G, "Unit")
					if seat_u ~= nil then
						if type(U) == "table" and type(U.world_position) == "function" and unit_alive(seat_u) then
							local ok_sp, sp = pcall(U.world_position, seat_u, 0)
							if ok_sp and sp and type(sp.z) == "number" then seat_ground_z = sp.z end
						end
						if world and type(W) == "table" and type(W.unlink_unit) == "function" then
							pcall(W.unlink_unit, world, unit)
						end
					end
					if type(G._destroy_cape_dynamic_actors) == "function" then
						G._destroy_cape_dynamic_actors(unit, true)
					end
					if type(G._freeze_dynamic_actors) == "function" then
						G._freeze_dynamic_actors(unit)
					end
					if type(U) == "table" and type(U.animation_event) == "function" then
						local can_asm = true
						if type(U.has_animation_state_machine) == "function" then
							local ok_m, hm = pcall(U.has_animation_state_machine, unit)
							if not (ok_m and hm == true) then can_asm = false end
						end
						if can_asm then
							local chosen = nil
							if type(U.has_animation_event) == "function" then
								local ok_d1, h1 = pcall(U.has_animation_event, unit, "downed_idle")
								if ok_d1 and h1 == true then
									chosen = "downed_idle"
								else
									local ok_d2, h2 = pcall(U.has_animation_event, unit, "death_no_ragdoll")
									if ok_d2 and h2 == true then chosen = "death_no_ragdoll" end
								end
							else
								chosen = "downed_idle"
							end
							if chosen then
								pcall(U.animation_event, unit, chosen)
							end
						end
					end
					-- 仅首次触发时初始化抛物线飞尸参数（避免同帧多次死亡入口重置轨迹）
					if type(G._flying_corpses) == "table" and G._flying_corpses[unit] == nil
						and type(U) == "table" and type(U.world_position) == "function" then
						local ok_p, pos = pcall(U.world_position, unit, 0)
						if ok_p and pos and type(pos.x) == "number" then
							local px, py, pz = pos.x, pos.y, pos.z
							local vx, vy, vz = 0, 0, 0
							local wy, wp, wr = 0.8, 2.2, 1.4
							local grav = 20.0
							local max_b, rest, slide_keep = 2, 0.40, 0.65
							local launched = false
							-- 1) 优先按最近爆炸中心 / 载具车头碾压爆炸夸张炸飞出平面外（复刻原版 HD1 核弹/空袭/火箭/载具撞飞全屏的经典喜剧效果）
							local now = now_sec()
							local le = G._last_exp
							local lh = type(G._last_hit) == "table" and G._last_hit[unit] or nil
							local exp_fresh = (type(le) == "table" and (now - (le.t or 0)) <= 0.45)
							local hit_fresh = (type(lh) == "table" and (now - (lh.t or 0)) <= 0.45)
							-- 若冲锋虫/坦克压飞比上一次旧爆炸更新（或根本没爆炸），优先按冲锋/压飞物理方向抛飞！
							local prefer_hit = hit_fresh and (lh.kind == "ram" or lh.kind == "vehicle" or lh.kind == "hellpod")
								and (not exp_fresh or (lh.t or 0) > (le.t or 0) + 0.02)
							if exp_fresh and not prefer_hit then
								local er = le.r or 6.0
								local ep = le.p or 0
								local ef = le.f or 0
								local max_r = math.max(er * 1.4, 10.0)
								local dx, dy = px - le.x, py - le.y
								local d = math.sqrt(dx * dx + dy * dy)
								if d <= max_r then
									local nx, ny
									if d < 0.35 then
										local ang = math.random() * 6.283185
										nx, ny = math.cos(ang), math.sin(ang)
									else
										nx, ny = dx / d, dy / d
									end
									if le.is_veh_ram then
										-- 友军坦克/战车/机甲/摩托碾压撞飞：沿车头行进速度 + 径向掀飞出平面外！
										local vvx, vvy = le.vvx or 0, le.vvy or 0
										local vspd = math.sqrt(vvx * vvx + vvy * vvy)
										if vspd > 0.5 then
											local mx = (vvx / vspd) * 0.65 + nx * 0.35
											local my = (vvy / vspd) * 0.65 + ny * 0.35
											local ml = math.sqrt(mx * mx + my * my)
											if ml > 1e-4 then nx, ny = mx / ml, my / ml end
										end
										local hspd = clamp(26.0 + vspd * 1.8, 26.0, 48.0)
										vx, vy = nx * hspd, ny * hspd
										vz = clamp(18.0 + vspd * 1.1, 18.0, 32.0)
										wy, wp, wr = 9.0, 16.5, 12.0
										grav = 17.0
										max_b, rest, slide_keep = 3, 0.46, 0.75
									else
										local ratio = clamp(1.0 - d / max_r, 0.25, 1.0)
										local is_mega = (er >= 11.0 or ep >= 1200 or ef >= 45)
										local is_heavy = (not is_mega) and (er >= 6.5 or ep >= 450 or ef >= 20)
										if is_mega then
											-- 核弹/地狱火/巨型空袭炮击：夸张高抛 + 极速横飞，直接飞出屏幕平面外！
											local hspd = clamp(32.0 + 28.0 * ratio, 32.0, 60.0)
											vx, vy = nx * hspd, ny * hspd
											vz = clamp(24.0 + 20.0 * ratio, 24.0, 44.0)
											wy, wp, wr = 10.5, 18.5, 13.5
											grav = 16.0
											max_b, rest, slide_keep = 3, 0.48, 0.78
										elseif is_heavy then
											-- 普通空袭/火箭筒/坦克炮/载具爆炸/地雷：高速飞掠大半屏 + 剧烈翻滚弹跳
											local hspd = clamp(22.0 + 18.0 * ratio, 22.0, 40.0)
											vx, vy = nx * hspd, ny * hspd
											vz = clamp(15.0 + 13.0 * ratio, 15.0, 28.0)
											wy, wp, wr = 7.8, 14.5, 10.2
											grav = 18.5
											max_b, rest, slide_keep = 3, 0.45, 0.72
										else
											-- 手雷/小型爆炸：强劲炸飞翻滚
											local hspd = clamp(15.0 + 12.0 * ratio, 15.0, 27.0)
											vx, vy = nx * hspd, ny * hspd
											vz = clamp(10.0 + 9.0 * ratio, 10.0, 19.0)
											wy, wp, wr = 5.5, 10.5, 7.5
											grav = 20.5
											max_b, rest, slide_keep = 2, 0.42, 0.68
										end
									end
									launched = true
								end
							end
							-- 1b) 冲锋虫撞飞 / 生化坦克碾压 / 友军载具撞飞 / 空投仓砸飞 / 重怪重击击飞
							if not launched and hit_fresh then
								local dx, dy = px - lh.ax, py - lh.ay
								local d = math.sqrt(dx * dx + dy * dy)
								local rx, ry
								if d >= 0.25 then
									rx, ry = dx / d, dy / d
								elseif (lh.fx or 0) ~= 0 or (lh.fy or 0) ~= 0 then
									local fl = math.sqrt(lh.fx * lh.fx + lh.fy * lh.fy)
									rx, ry = lh.fx / fl, lh.fy / fl
								else
									local ang = math.random() * 6.283185
									rx, ry = math.cos(ang), math.sin(ang)
								end
								local nx, ny = rx, ry
								local aspd = lh.aspd or 0
								if aspd >= 1.5 then
									local mx = (lh.avx / aspd) * 0.65 + rx * 0.35
									local my = (lh.avy / aspd) * 0.65 + ry * 0.35
									local ml = math.sqrt(mx * mx + my * my)
									if ml > 1e-4 then nx, ny = mx / ml, my / ml end
								elseif lh.rush and ((lh.fx or 0) ~= 0 or (lh.fy or 0) ~= 0) then
									local fl = math.sqrt(lh.fx * lh.fx + lh.fy * lh.fy)
									local mx = (lh.fx / fl) * 0.65 + rx * 0.35
									local my = (lh.fy / fl) * 0.65 + ry * 0.35
									local ml = math.sqrt(mx * mx + my * my)
									if ml > 1e-4 then nx, ny = mx / ml, my / ml end
								end
								if lh.kind == "ram" or lh.kind == "vehicle" then
									if lh.rush or lh.kind == "vehicle" or aspd >= 4.5 then
										-- 冲锋虫冲撞 / 生化坦克碾压 / 友军坦克战车撞飞：直接夸张挑飞出平面外！
										local hspd = clamp(28.0 + aspd * 2.0, 28.0, 48.0)
										vx, vy = nx * hspd, ny * hspd
										vz = clamp(18.0 + aspd * 1.2, 18.0, 32.0)
										wy, wp, wr = 9.0, 16.5, 12.0
										grav = 17.0
										max_b, rest, slide_keep = 3, 0.46, 0.75
									else
										-- 重型怪近身拍飞/碾压
										local hspd = clamp(18.0 + aspd * 1.5, 18.0, 32.0)
										vx, vy = nx * hspd, ny * hspd
										vz = clamp(12.0 + aspd * 0.8, 12.0, 22.0)
										wy, wp, wr = 6.8, 13.0, 9.2
										grav = 19.0
										max_b, rest, slide_keep = 3, 0.44, 0.70
									end
									launched = true
								elseif lh.kind == "hellpod" then
									local hspd = 28.0
									vx, vy, vz = nx * hspd, ny * hspd, 20.0
									wy, wp, wr = 8.0, 15.0, 11.0
									grav = 18.0
									max_b, rest, slide_keep = 3, 0.45, 0.72
									launched = true
								elseif lh.kind == "heavy_melee" then
									local hspd = 16.0
									vx, vy, vz = nx * hspd, ny * hspd, 11.0
									wy, wp, wr = 5.0, 9.5, 6.8
									grav = 20.0
									max_b, rest, slide_keep = 2, 0.42, 0.68
									launched = true
								end
							end
							-- 2) 其次叠加 mover 移动/击飞/坠车速度（冲锋虫撞飞/骑摩托高速甩飞）
							local mvx, mvy, mvz = nil, nil, nil
							if G._dead_vel_unit == unit then
								mvx, mvy, mvz = G._dead_vel_x, G._dead_vel_y, G._dead_vel_z
							elseif type(G._extract_mover_vel) == "function" then
								mvx, mvy, mvz = G._extract_mover_vel(unit, ctx)
							end
							if mvx and mvy then
								local mspd = math.sqrt(mvx * mvx + mvy * mvy)
								if launched then
									vx = clamp(vx + mvx * 0.45, -65, 65)
									vy = clamp(vy + mvy * 0.45, -65, 65)
								elseif mspd >= 1.5 then
									local boost = clamp(mspd * 1.85, 8.0, 24.0) / mspd
									vx, vy = mvx * boost, mvy * boost
									vz = clamp(math.max(mvz or 0, 7.2), 7.2, 14.5)
									wy, wp, wr = 4.8, 9.5, 6.8
									grav = 20.0
									max_b, rest, slide_keep = 2, 0.42, 0.68
									launched = true
								end
							end
							-- 3) 原地枪击/流血致死：轻度仰倒翻滚，保持变形后的巨人/迷你身材
							if not launched then
								local ang = math.random() * 6.283185
								vx, vy, vz = math.cos(ang) * 2.5, math.sin(ang) * 2.5, 2.2
								wy, wp, wr = 0.8, 2.4, 1.4
							end
							local base_gz = (type(seat_ground_z) == "number") and math.min(pz, seat_ground_z) or pz
							local fall_cliff = (base_gz < -0.5)
							local gz = fall_cliff and -45.0 or base_gz
							local yaw0 = 0
							if type(U.world_rotation) == "function" then
								local Q = rawget(_G, "Quaternion")
								local ok_r, rot = pcall(U.world_rotation, unit, 0)
								if ok_r and rot and type(Q) == "table" and type(Q.forward) == "function" then
									local ok_f, fwd = pcall(Q.forward, rot)
									if ok_f and fwd and type(fwd.x) == "number" then
										yaw0 = math.atan2(fwd.y, fwd.x)
									end
								end
							end
							local rec = {
								x = px, y = py, z = pz,
								vx = vx, vy = vy, vz = vz,
								grav = grav, max_bounces = max_b, restitution = rest, slide_keep = slide_keep,
								ground_z = gz, fall_cliff = fall_cliff,
								yaw = yaw0, pitch = 0, roll = 0,
								wy = wy, wp = wp, wr = wr,
								sc = corpse_sc,
								age = 0, slide_t = 0, bounces = 0, landed = false,
							}
							G._flying_corpses[unit] = rec
							G._flying_corpse_n = (G._flying_corpse_n or 0) + 1
							G._apply_flying_corpse_pose(unit, rec)
						end
					elseif type(G._flying_corpses) == "table" and G._flying_corpses[unit] ~= nil then
						-- 已启动飞尸后再次进入死亡钩子时，仅补锁体型与姿态不重置轨迹
						local rec = G._flying_corpses[unit]
						if (not rec.sc or math.abs(rec.sc - 1.0) <= 0.02) and math.abs(corpse_sc - 1.0) > 0.02 then
							rec.sc = corpse_sc
						end
						G._apply_flying_corpse_pose(unit, rec)
					end
					return true
				end
				G._extract_mover_vel = function(unit, ctx)
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) ~= "table" and unit and unit_alive(unit) then
						local ea = rawget(_G, "EntityAux")
						if type(ea) == "table" and type(ea.state) == "function" then
							local ok_s, cs = pcall(ea.state, unit, "character")
							if ok_s and type(cs) == "table" then st = cs end
						end
					end
					local ms = type(st) == "table" and st.mover_state or nil
					local bv = type(ms) == "table" and ms.velocity or nil
					if type(bv) ~= "table" then return nil, nil, nil end
					local vx, vy, vz = tonumber(bv.x) or tonumber(bv[1]), tonumber(bv.y) or tonumber(bv[2]), tonumber(bv.z) or tonumber(bv[3])
					if vx == nil or vy == nil or vz == nil then
						local v3a = rawget(_G, "Vector3Aux")
						if type(v3a) == "table" and type(v3a.unbox) == "function" then
							local ok_v, v = pcall(v3a.unbox, bv)
							if ok_v and v then
								vx, vy, vz = tonumber(v.x), tonumber(v.y), tonumber(v.z)
							end
						end
					end
					if type(vx) ~= "number" or type(vy) ~= "number" or type(vz) ~= "number" then
						return nil, nil, nil
					end
					if vx ~= vx or vy ~= vy or vz ~= vz then return nil, nil, nil end
					local spd = math.sqrt(vx * vx + vy * vy + vz * vz)
					if spd > 12.0 then
						local k = 12.0 / spd
						vx, vy, vz = vx * k, vy * k, vz * k
					end
					return vx, vy, vz
				end
				G._apply_clamped_ragdoll_vel = function(unit, vx, vy, vz)
					if not unit or not unit_alive(unit) or vx == nil or vy == nil or vz == nil then return end
					local U = rawget(_G, "Unit")
					local A = rawget(_G, "Actor")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or type(A) ~= "table" or not V3
						or type(U.num_actors) ~= "function" or type(U.actor) ~= "function"
						or type(A.is_kinematic) ~= "function" or type(A.set_velocity) ~= "function" then
						return
					end
					local ok_n, na = pcall(U.num_actors, unit)
					if not (ok_n and type(na) == "number" and na > 0) then return end
					local v = V3(vx, vy, vz)
					for i = 0, na - 1 do
						local ok_a, act = pcall(U.actor, unit, i)
						if ok_a and act ~= nil then
							local ok_k, is_kin = pcall(A.is_kinematic, act)
							if ok_k and is_kin == false then
								pcall(A.set_velocity, act, v)
							end
						end
					end
				end
				local function reset_scale_for_ragdoll(unit, world_proxy, is_ragdoll_trigger)
					if not unit or not unit_alive(unit) then return false end
					if type(G.ragdoll_units) == "table" then
						G.ragdoll_units[unit] = true
					end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or not V3
						or (type(U.teleport_local_scale) ~= "function" and type(U.set_local_scale) ~= "function") then
						return false
					end
					local need = (G.scaled_units[unit] ~= nil)
					local need_unlink = false
					local seat_u = player_seat_unit(unit)
					if seat_u ~= nil then
						local vt = G.scaled_vehicles
						if type(vt) == "table" and type(vt[seat_u]) == "number" then
							need = true
							need_unlink = true
						elseif type(U.local_scale) == "function" then
							local ok_vl, vls = pcall(U.local_scale, seat_u, 0)
							if ok_vl and vls and type(vls.x) == "number" and math.abs(vls.x - 1.0) > 0.03 then
								need = true
								need_unlink = true
							end
						end
					end
					if not need and type(U.local_scale) == "function" then
						local ok_l, ls = pcall(U.local_scale, unit, 0)
						if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.03 then
							need = true
						end
					end
					if not need and type(U.world_scale) == "function" then
						local ok_wl, wls = pcall(U.world_scale, unit, 0)
						if ok_wl and wls and type(wls.x) == "number" and math.abs(wls.x - 1.0) > 0.03 then
							need = true
							need_unlink = true
						end
					end
					-- 关键防卡死（2026-12-12 录像 235527 实锤）：若巨型潜兵先被击飞进 CharacterStateDownedKnockedDown，
					-- 血量跌破线时已被提前缩回 1.0×，0.45 秒后才真正触发 ragdoll_die；此时虽已是 1.0× 且 settle 已过期，
					-- 仍必须对曾缩放过的单位强制再做一次 teleport_cape + 清零披风动态刚体速度 + 2 帧延迟 + 限速进布娃娃！
					local ever_guard = (is_ragdoll_trigger == true)
						and type(G._ever_scaled_ragdoll_guard) == "table"
						and G._ever_scaled_ragdoll_guard[unit] == true
					if not need and not ever_guard then
						return type(G.ragdoll_settle) == "table" and (G.ragdoll_settle[unit] or 0) > 0
					end
					G.scaled_units[unit] = nil
					G.cape_fix[unit] = nil
					local W = rawget(_G, "World")
					local world = G._resolve_game_world(world_proxy)
					-- 关键防崩：若乘员仍 World.link_unit 在被缩放的载具上，必须在改缩放与进入布娃娃前先解除父子链接，
					-- 否则即便 local_scale==1.0，其 world_scale 仍继承载具 2.5×，布娃娃会瞬间拉爆 PhysX！
					if need_unlink and world and type(W) == "table" and type(W.unlink_unit) == "function" then
						pcall(W.unlink_unit, world, unit)
					end
					-- 若已生成动态 PhysX 躯干布娃娃刚体则不可再改根节点缩放，仅清缓存防止后续脉冲再碰
					if has_dynamic_physx_actor(unit) then return false end
					-- 保底在缩回 1.0× 前先拆除潜兵残留的 16 根动态披风物理刚体（若尚未拆掉），避免披风刚体与躯干布娃娃互相死锁
					if type(G._destroy_cape_dynamic_actors) == "function" then
						G._destroy_cape_dynamic_actors(unit, true)
					end
					-- 优先用官方瞬移缩放 API Unit.teleport_local_scale，避免 set_local_scale 的运动学插值目标引发 PhysX 约束拉爆
					if type(U.teleport_local_scale) == "function" then
						pcall(U.teleport_local_scale, unit, 0, V3(1, 1, 1))
					else
						pcall(U.set_local_scale, unit, 0, V3(1, 1, 1))
					end
					if world and unit_alive(unit) and type(W) == "table" and type(W.update_unit) == "function" then
						pcall(W.update_unit, world, unit)
					end
					-- 本地瞬移归位披风骨骼（不广播 RPC），并清零任意残留动态刚体速度
					if unit_alive(unit) and type(U.animation_event) == "function" then
						local can_tc = false
						if type(U.has_animation_event) == "function" then
							local ok_h, hv = pcall(U.has_animation_event, unit, "teleport_cape")
							can_tc = ok_h and hv == true
						else
							local ea = rawget(_G, "EntityAux")
							if type(ea) == "table" and type(ea.has_component) == "function" then
								local ok_c, hc = pcall(ea.has_component, unit, "character")
								can_tc = ok_c and hc == true
							end
						end
						if can_tc then
							pcall(U.animation_event, unit, "teleport_cape")
						end
					end
					G._zero_dynamic_actor_vels(unit)
					if type(G.ragdoll_settle) == "table" then
						if G.ragdoll_settle[unit] == nil then
							G._ragdoll_settle_n = (G._ragdoll_settle_n or 0) + 1
						end
						-- 4 帧（144 FPS 下约 28ms >= 1~2 个完整 60Hz PhysX 物理步），确保 18 根 kinematic 躯干骨骼全部稳定落回 1.0×
						G.ragdoll_settle[unit] = 4
					end
					return true
				end
				G._reset_scale_for_ragdoll = reset_scale_for_ragdoll
				-- 载具摧毁/解体前 2 帧安全复位：先解除所有乘员与挂接子炮塔的 World.link_unit，复位乘员与载具到 1.0× 并刷新骨架，防动态残骸 PhysX 卡死/崩溃
				-- is_death_trigger == true 时：即便 HealthComponent 已抢先归 1.0× 并将 scaled_vehicles[veh] 置 false，仍凭 _ever_scaled_ragdoll_guard / ragdoll_settle 返回 true 强制走 2 帧延迟！
				G._reset_vehicle_scale_for_death = function(veh, world_proxy, is_death_trigger)
					if not veh or not unit_alive(veh) then return false end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or not V3
						or (type(U.teleport_local_scale) ~= "function" and type(U.set_local_scale) ~= "function") then
						return false
					end
					local vt = G.scaled_vehicles
					local need = (type(vt) == "table" and type(vt[veh]) == "number")
					if not need and type(U.local_scale) == "function" then
						local ok_l, ls = pcall(U.local_scale, veh, 0)
						if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.03 then
							need = true
						end
					end
					local ever_guarded = (is_death_trigger == true and type(G._ever_scaled_ragdoll_guard) == "table" and G._ever_scaled_ragdoll_guard[veh] == true)
					local in_settle = (type(G.ragdoll_settle) == "table" and (G.ragdoll_settle[veh] or 0) > 0)
					if not need and not ever_guarded and not in_settle then
						return false
					end
					if type(G.ragdoll_units) == "table" then G.ragdoll_units[veh] = true end
					if type(vt) == "table" then vt[veh] = false end
					if type(G._veh_scale_applied) == "table" then G._veh_scale_applied[veh] = nil end
					local W = rawget(_G, "World")
					local world = G._resolve_game_world(world_proxy)
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
						local ok_hs, has_s = pcall(ea.has_component, veh, "seat")
						if ok_hs and has_s == true then
							local ok_ss, ss = pcall(ea.state, veh, "seat")
							if ok_ss and type(ss) == "table" then
								if type(ss.seated_units) == "table" then
									for i = 1, 4 do
										local pu = ss.seated_units[i]
										if pu and unit_alive(pu) then
											-- 2026-12-18 修复：载具炸毁时乘员可能存活弹射（堡垒/HAV/APC/机甲弹射、K14紧急弹射、无敌等），
											-- 严禁把活着的乘员当尸体调用 _apply_safe_flying_corpse_death 甩出地图并锁死 45s；
											-- 仅对已死亡乘员走飞尸/布娃娃安全复位，存活乘员仅安全解除父子挂接与清零披风速度。
											local pu_dead = false
											local ok_ph, phs = pcall(ea.state, pu, "health")
											if ok_ph and type(phs) == "table" and (phs.is_dead == true
												or (type(phs.hitpoints) == "number" and type(phs.constitution) == "number" and phs.hitpoints <= phs.constitution)) then
												pu_dead = true
											end
											if not pu_dead and type(ea.state_master) == "function" then
												local ok_pm, phm = pcall(ea.state_master, pu, "health")
												if ok_pm and type(phm) == "table" and (phm.is_dead == true
													or (type(phm.hitpoints) == "number" and type(phm.constitution) == "number" and phm.hitpoints <= phm.constitution)) then
													pu_dead = true
												end
											end
											if pu_dead then
												if type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(pu) then
													G._apply_safe_flying_corpse_death(pu, world_proxy, nil)
												else
													if world and type(W) == "table" and type(W.unlink_unit) == "function" then
														pcall(W.unlink_unit, world, pu)
													end
													pcall(reset_scale_for_ragdoll, pu, world_proxy, true)
												end
											else
												if world and type(W) == "table" and type(W.unlink_unit) == "function" then
													pcall(W.unlink_unit, world, pu)
												end
												G._zero_dynamic_actor_vels(pu)
											end
										end
									end
								end
								if type(ss.seat_weapon_units) == "table" then
									for i = 1, #ss.seat_weapon_units do
										local wu = ss.seat_weapon_units[i]
										if wu and wu ~= veh and unit_alive(wu) then
											if world and type(W) == "table" and type(W.unlink_unit) == "function" then
												pcall(W.unlink_unit, world, wu)
											end
											if not has_dynamic_physx_actor(wu) then
												if type(U.teleport_local_scale) == "function" then
													pcall(U.teleport_local_scale, wu, 0, V3(1, 1, 1))
												else
													pcall(U.set_local_scale, wu, 0, V3(1, 1, 1))
												end
												if world and type(W) == "table" and type(W.update_unit) == "function" then
													pcall(W.update_unit, world, wu)
												end
											end
										end
									end
								end
							end
						end
					end
					if not has_dynamic_physx_actor(veh) then
						if type(U.teleport_local_scale) == "function" then
							pcall(U.teleport_local_scale, veh, 0, V3(1, 1, 1))
						else
							pcall(U.set_local_scale, veh, 0, V3(1, 1, 1))
						end
						if world and unit_alive(veh) and type(W) == "table" and type(W.update_unit) == "function" then
							pcall(W.update_unit, world, veh)
						end
					end
					G._zero_dynamic_actor_vels(veh)
					if type(G.ragdoll_settle) == "table" then
						if G.ragdoll_settle[veh] == nil then
							G._ragdoll_settle_n = (G._ragdoll_settle_n or 0) + 1
						end
						G.ragdoll_settle[veh] = 4
					end
					return true
				end
				-- 缩放绿色/蓝/红战备（炮台/榴弹炮台/磁暴塔/干扰器/地狱火等）死亡前立即安全复位 1.0×，防止 HealthComponent on_dead 在 2.5× 下解体卡死 PhysX
				G._reset_stratagem_scale_for_death = function(u, world_proxy)
					if not u or not unit_alive(u) then return false end
					local stbl = G.scaled_stratagems
					local need = (type(stbl) == "table" and type(stbl[u]) == "number")
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if not need and type(U) == "table" and type(U.local_scale) == "function" then
						local ok_l, ls = pcall(U.local_scale, u, 0)
						if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.03 then
							need = true
						end
					end
					if not need then return false end
					if type(G.ragdoll_units) == "table" then G.ragdoll_units[u] = true end
					if type(stbl) == "table" then stbl[u] = false end
					if type(G._strat_scale_applied) == "table" then G._strat_scale_applied[u] = nil end
					if type(G._freeze_dynamic_actors) == "function" then
						G._freeze_dynamic_actors(u)
					end
					G._zero_dynamic_actor_vels(u)
					if type(U) ~= "table" or not V3 or has_dynamic_physx_actor(u) then return false end
					if type(U.teleport_local_scale) == "function" then
						pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
					elseif type(U.set_local_scale) == "function" then
						pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
					end
					local W = rawget(_G, "World")
					local world = G._resolve_game_world(world_proxy)
					if world and unit_alive(u) and type(W) == "table" and type(W.update_unit) == "function" then
						pcall(W.update_unit, world, u)
					end
					G._zero_dynamic_actor_vels(u)
					return true
				end
				G._queue_deferred_ragdoll = function(unit, ev, do_flow, vx, vy, vz, cb, cb_self, cb_a1, cb_a2, cb_a3, cb_a4)
					if not unit or not unit_alive(unit) then return false end
					if type(G.pending_ragdolls) ~= "table" then G.pending_ragdolls = {} end
					local wait = (type(G.ragdoll_settle) == "table" and G.ragdoll_settle[unit]) or 2
					if wait < 1 then wait = 1 end
					if G.pending_ragdolls[unit] == nil then
						G._pending_ragdoll_n = (G._pending_ragdoll_n or 0) + 1
					end
					G.pending_ragdolls[unit] = {
						frames = wait,
						ev = ev or "ragdoll_die",
						do_flow = (do_flow ~= false),
						vx = vx,
						vy = vy,
						vz = vz,
						cb = cb,
						cb_self = cb_self,
						cb_a1 = cb_a1,
						cb_a2 = cb_a2,
						cb_a3 = cb_a3,
						cb_a4 = cb_a4,
					}
					return true
				end
				G._flush_pending_ragdolls = function()
					if (G._ragdoll_settle_n or 0) > 0 and type(G.ragdoll_settle) == "table" then
						local settle_del = nil
						for u, rem in pairs(G.ragdoll_settle) do
							if not unit_alive(u) or rem <= 1 then
								settle_del = settle_del or {}
								settle_del[#settle_del + 1] = u
							else
								G.ragdoll_settle[u] = rem - 1
							end
						end
						if settle_del then
							for i = 1, #settle_del do
								G.ragdoll_settle[settle_del[i]] = nil
								G._ragdoll_settle_n = math.max(0, (G._ragdoll_settle_n or 1) - 1)
							end
						end
					end
					if (G._pending_ragdoll_n or 0) <= 0 or type(G.pending_ragdolls) ~= "table" then
						return
					end
					local ready = nil
					local dead = nil
					for u, rec in pairs(G.pending_ragdolls) do
						if not unit_alive(u) then
							dead = dead or {}
							dead[#dead + 1] = u
						else
							rec.frames = (rec.frames or 1) - 1
							if rec.frames <= 0 then
								ready = ready or {}
								ready[#ready + 1] = { u = u, rec = rec }
							end
						end
					end
					if dead then
						for i = 1, #dead do
							G.pending_ragdolls[dead[i]] = nil
							G._pending_ragdoll_n = math.max(0, (G._pending_ragdoll_n or 1) - 1)
						end
					end
					if not ready then return end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					local W = rawget(_G, "World")
					for i = 1, #ready do
						local u = ready[i].u
						local rec = ready[i].rec
						G.pending_ragdolls[u] = nil
						G._pending_ragdoll_n = math.max(0, (G._pending_ragdoll_n or 1) - 1)
						if type(G._ever_scaled_ragdoll_guard) == "table" then
							G._ever_scaled_ragdoll_guard[u] = nil
						end
						if unit_alive(u) then
							-- 补发前再次核实处于 1.0×，确保绝不带残留缩放进入布娃娃
							if type(U) == "table" and V3 and type(U.local_scale) == "function" and not has_dynamic_physx_actor(u) then
								local ok_l, ls = pcall(U.local_scale, u, 0)
								if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.03 then
									if type(U.teleport_local_scale) == "function" then
										pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
									elseif type(U.set_local_scale) == "function" then
										pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
									end
									local w = G._resolve_game_world(nil)
									if w and type(W) == "table" and type(W.update_unit) == "function" then
										pcall(W.update_unit, w, u)
									end
								end
							end
							if type(G._zero_dynamic_actor_vels) == "function" then
								G._zero_dynamic_actor_vels(u)
							end
							if type(rec.cb) == "function" then
								pcall(rec.cb, rec.cb_self, rec.cb_a1, rec.cb_a2, rec.cb_a3, rec.cb_a4)
							else
								local ev = rec.ev or "ragdoll_die"
								if type(U) == "table" and type(U.animation_event) == "function" then
									local ok_ev = true
									if type(U.has_animation_state_machine) == "function" then
										local ok_m, hm = pcall(U.has_animation_state_machine, u)
										if not (ok_m and hm == true) then ok_ev = false end
									end
									if ok_ev and type(U.has_animation_event) == "function" then
										local ok_h, hv = pcall(U.has_animation_event, u, ev)
										if not (ok_h and hv == true) then ok_ev = false end
									end
									if ok_ev then
										pcall(U.animation_event, u, ev)
									end
								end
								if rec.do_flow and type(U) == "table" and type(U.flow_event) == "function" then
									pcall(U.flow_event, u, ev)
								end
							end
							if rec.vx ~= nil then
								G._apply_clamped_ragdoll_vel(u, rec.vx, rec.vy, rec.vz)
							end
							if (G._ragdoll_diag_n or 0) < 12 then
								G._ragdoll_diag_n = (G._ragdoll_diag_n or 0) + 1
								local cape_rm = (type(G._cape_actors_destroyed) == "table" and G._cape_actors_destroyed[u]) or 0
								local cur_sc = 1.0
								if type(U) == "table" and type(U.local_scale) == "function" then
									local ok_ls, ls = pcall(U.local_scale, u, 0)
									if ok_ls and ls and type(ls.x) == "number" then cur_sc = ls.x end
								end
								log(string.format("ragdoll_release ev=%s sc=%.2f cape_rm=%d vel=(%.1f,%.1f,%.1f)",
									tostring(rec.ev), cur_sc, tonumber(cape_rm) or 0,
									tonumber(rec.vx) or 0, tonumber(rec.vy) or 0, tonumber(rec.vz) or 0))
							end
						end
					end
				end
				if type(cc.command_slave) == "function" then
					local orig_cs = cc.command_slave
					cc.command_slave = function(self, unit, ctx, msg, arg, ...)
						if msg == "animation_event" and is_ragdoll_ev(arg) then
							if type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(unit) then
								G._apply_safe_flying_corpse_death(unit, type(self) == "table" and self.world_proxy or nil, ctx)
								return
							end
							local ok_r, need_defer = pcall(reset_scale_for_ragdoll, unit, type(self) == "table" and self.world_proxy or nil, true)
							if ok_r and need_defer == true then
								local vx, vy, vz = G._extract_mover_vel(unit, ctx)
								G._queue_deferred_ragdoll(unit, arg, true, vx, vy, vz, orig_cs, self, unit, ctx, msg, arg)
								return
							end
						end
						return orig_cs(self, unit, ctx, msg, arg, ...)
					end
				end
				-- 联机远端队友阵亡走 CharacterComponent.rpc_animation_event（直调 Unit.animation_event/flow_event，不经过 command_slave）
				if type(cc.rpc_animation_event) == "function" then
					local orig_rpc_ae = cc.rpc_animation_event
					cc.rpc_animation_event = function(self, sender, unit, ev, ...)
						if is_ragdoll_ev(ev) then
							if type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(unit) then
								G._apply_safe_flying_corpse_death(unit, type(self) == "table" and self.world_proxy or nil, nil)
								return
							end
							local ok_r, need_defer = pcall(reset_scale_for_ragdoll, unit, type(self) == "table" and self.world_proxy or nil, true)
							if ok_r and need_defer == true then
								local vx, vy, vz = G._extract_mover_vel(unit, nil)
								G._queue_deferred_ragdoll(unit, ev, true, vx, vy, vz, orig_rpc_ae, self, sender, unit, ev, nil)
								return
							end
						end
						return orig_rpc_ae(self, sender, unit, ev, ...)
					end
				end
				-- 兜底：若从端 is_dead 或血量跌破流血线（constitution）先于动画事件同步，缩放潜兵直接冻结动态刚体（不缩尸体），其它单位提前复位
				if type(cc.update_slaves) == "function" then
					local orig_cc_us = cc.update_slaves
					cc.update_slaves = function(self, entities, dt, a1)
						if next(G.scaled_units) ~= nil and type(entities) == "table" then
							local wp = type(self) == "table" and self.world_proxy or nil
							for u, ctx in pairs(entities) do
								if G.scaled_units[u] ~= nil then
									local cst = type(ctx) == "table" and ctx.state or nil
									if type(cst) == "table" and cst.collision_enabled == true and cst.has_spawned ~= false
										and not cst.is_seated and cst.enter_vehicle_interpolation == nil
										and type(G._spawn_cutscene_done) == "table" then
										G._spawn_cutscene_done[u] = true
									end
									local hst = type(cst) == "table" and cst.health_state or nil
									if type(hst) == "table" and (hst.is_dead == true
										or (type(hst.constitution) == "number" and type(hst.hitpoints) == "number" and hst.hitpoints <= hst.constitution)) then
										if type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(u) then
											local csc = type(G._resolve_corpse_scale) == "function" and G._resolve_corpse_scale(u) or 1.0
											if type(G._corpse_scale_cache) == "table" and math.abs(csc - 1.0) > 0.02 then
												G._corpse_scale_cache[u] = csc
											end
											G.ragdoll_units[u] = true
											G.scaled_units[u] = nil
											G._destroy_cape_dynamic_actors(u, true)
											G._freeze_dynamic_actors(u)
										else
											pcall(reset_scale_for_ragdoll, u, wp)
										end
									end
								end
							end
						end
						return orig_cc_us(self, entities, dt, a1)
					end
				end
				-- 上下车精确同步缩放 + 飞尸姿态保活（防止原版 handle_seated 末尾用 mover_state.position 覆盖飞尸抛物线位置！）
				if type(cc.handle_seated) == "function" then
					local orig_cc_hs = cc.handle_seated
					cc.handle_seated = function(self, unit, ctx, dt)
						local cs = type(ctx) == "table" and ctx.state or nil
						local was_linked = type(cs) == "table" and cs.is_seated == true and cs.enter_vehicle_interpolation == nil
						local r1, r2 = orig_cc_hs(self, unit, ctx, dt)
						if unit and type(G._flying_corpses) == "table" and G._flying_corpses[unit] ~= nil then
							G._apply_flying_corpse_pose(unit, G._flying_corpses[unit])
							return r1, r2
						end
						if type(cs) == "table" and unit and unit_alive(unit) and (not is_off() or is_replaying()) then
							local now_linked = cs.is_seated == true and cs.enter_vehicle_interpolation == nil
							if not was_linked and now_linked then
								if G.scaled_units[unit] ~= nil then
									safe_scale(unit, 1.0)
									sync_cape(unit, 1.0)
								end
							elseif was_linked and not now_linked then
								local dead_now = (type(cs.health_state) == "table" and cs.health_state.is_dead == true)
									or (type(G.ragdoll_units) == "table" and G.ragdoll_units[unit] == true)
								if not dead_now then
									local gst = current_game_state()
									local want = (gst and type(G._player_target_scale) == "function") and G._player_target_scale(gst, unit) or nil
									if type(want) == "number" and math.abs(want - 1.0) > 0.03 then
										safe_scale(unit, want)
										sync_cape(unit, want)
									end
								end
							end
						end
						return r1, r2
					end
				end
				cc._hb_cmod_cc = true
			end
		else
			all_done = false
		end

		-- 5.2b CharacterStateMachine.animation_event 主端死亡防卡死（方案 A）：
		--      缩放潜兵彻底禁用原生 18 关节 PhysX 布娃娃（仍第一时间广播联机 RPC，本地改走纯脚本巨型/迷你抛物线炸飞翻滚，0.00ms 稳 144 FPS！）
		local csm = rawget(_G, "CharacterStateMachine")
		if type(csm) == "table" and type(csm.animation_event) == "function" then
			if not rawget(csm, "_hb_cmod_ragdoll") then
				local orig_ae = csm.animation_event
				csm.animation_event = function(unit, ev, ...)
					if ev ~= nil
						and (ev == "ragdoll_die" or ev == "ragdoll" or ev == "death_ragdoll" or ev == "death_no_ragdoll"
							or (type(ev) == "string" and (ev:find("ragdoll", 1, true) ~= nil or ev:find("death", 1, true) ~= nil))) then
						if type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(unit) then
							local nr = rawget(csm, "network_router")
							if type(nr) == "table" and type(nr.transmit_to_all_others) == "function" then
								pcall(nr.transmit_to_all_others, nr, "rpc_animation_event", unit, ev)
							end
							G._apply_safe_flying_corpse_death(unit, nil, nil)
							return
						end
						if type(G._reset_scale_for_ragdoll) == "function" then
							local ok_r, need_defer = pcall(G._reset_scale_for_ragdoll, unit, nil, true)
							if ok_r and need_defer == true and type(G._queue_deferred_ragdoll) == "function" then
								local nr = rawget(csm, "network_router")
								if type(nr) == "table" and type(nr.transmit_to_all_others) == "function" then
									pcall(nr.transmit_to_all_others, nr, "rpc_animation_event", unit, ev)
								end
								local vx, vy, vz = nil, nil, nil
								if G._dead_vel_unit == unit then
									vx, vy, vz = G._dead_vel_x, G._dead_vel_y, G._dead_vel_z
								elseif type(G._extract_mover_vel) == "function" then
									vx, vy, vz = G._extract_mover_vel(unit, nil)
								end
								G._queue_deferred_ragdoll(unit, ev, true, vx, vy, vz)
								return
							end
						end
					end
					return orig_ae(unit, ev, ...)
				end
				csm._hb_cmod_ragdoll = true
			end
		else
			all_done = false
		end

		-- 5.2c CharacterStateDead.on_enter 最早入口防卡死：缩放潜兵冻结动态刚体并提取初速供抛物线飞尸使用（不缩尸体），其它单位保持 4 帧复位
		local csd = rawget(_G, "CharacterStateDead")
		if type(csd) == "table" and type(csd.on_enter) == "function" then
			if not rawget(csd, "_hb_cmod_dead_sc") then
				local orig_de = csd.on_enter
				csd.on_enter = function(unit, ctx, a1, a2, a3)
					local skip_rag = unit and type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(unit)
					local need_defer = false
					if skip_rag then
						local csc = type(G._resolve_corpse_scale) == "function" and G._resolve_corpse_scale(unit) or 1.0
						if type(G._corpse_scale_cache) == "table" and math.abs(csc - 1.0) > 0.02 then
							G._corpse_scale_cache[unit] = csc
						end
						if type(G.ragdoll_units) == "table" then G.ragdoll_units[unit] = true end
						G.scaled_units[unit] = nil
						if type(G._destroy_cape_dynamic_actors) == "function" then
							G._destroy_cape_dynamic_actors(unit, true)
						end
						if type(G._freeze_dynamic_actors) == "function" then
							G._freeze_dynamic_actors(unit)
						end
						if type(G._extract_mover_vel) == "function" then
							G._dead_vel_unit = unit
							G._dead_vel_x, G._dead_vel_y, G._dead_vel_z = G._extract_mover_vel(unit, ctx)
						end
					elseif unit and type(G._reset_scale_for_ragdoll) == "function" then
						local ok_r, nd = pcall(G._reset_scale_for_ragdoll, unit, nil, true)
						need_defer = ok_r and nd == true
						if need_defer and type(G._extract_mover_vel) == "function" then
							G._dead_vel_unit = unit
							G._dead_vel_x, G._dead_vel_y, G._dead_vel_z = G._extract_mover_vel(unit, ctx)
						end
					end
					local r1, r2, r3 = orig_de(unit, ctx, a1, a2, a3)
					if G._dead_vel_unit == unit then
						G._dead_vel_unit, G._dead_vel_x, G._dead_vel_y, G._dead_vel_z = nil, nil, nil, nil
					end
					if skip_rag and type(G._freeze_dynamic_actors) == "function" then
						G._freeze_dynamic_actors(unit)
					elseif need_defer and type(G._zero_dynamic_actor_vels) == "function" then
						G._zero_dynamic_actor_vels(unit)
					end
					return r1, r2, r3
				end
				csd._hb_cmod_dead_sc = true
			end
		end

		-- 5.2d CharacterStateCutscene.on_exit 空投仓出舱完毕瞬间提速脉冲，让复活潜兵走出舱盖立刻丝滑放大（避免舱内穿模）
		local cscut = rawget(_G, "CharacterStateCutscene")
		if type(cscut) == "table" and type(cscut.on_exit) == "function" then
			if not rawget(cscut, "_hb_cmod_cut_sc") then
				local orig_ce = cscut.on_exit
				cscut.on_exit = function(unit, ctx, a1, a2, a3)
					local r1, r2, r3 = orig_ce(unit, ctx, a1, a2, a3)
					if not is_off() and (G.param_on("p_scale_on") or G.param_on("vip_mode") or G.param_on("juggernaut_mode")) then
						if (G.pulse_acc or 0) < 0.85 then
							G.pulse_acc = 0.85
						end
					end
					return r1, r2, r3
				end
				cscut._hb_cmod_cut_sc = true
			end
		end

		-- 5.3 CustomizationComponent.update_unit 同步永久删除缩放角色披风（防止坐上 AT-47/摩托/上下车/改外观时披风复出）
		local cust = rawget(_G, "CustomizationComponent")
		if type(cust) == "table" and type(cust.update_unit) == "function" then
			if not rawget(cust, "_hb_cmod_cape") then
				local orig_cuu = cust.update_unit
				cust.update_unit = function(self, st, unit, a1)
					local kill_cape = false
					if (CAPE_MODE == "destroy" or CAPE_MODE == "hide") and unit and type(st) == "table" then
						local sc = type(G.scaled_units) == "table" and G.scaled_units[unit] or nil
						if (type(sc) == "number" and math.abs(sc - 1.0) > 0.03)
							or (type(G._cape_removed) == "table" and G._cape_removed[unit]) then
							kill_cape = true
							if CAPE_MODE == "destroy" and st.cape ~= nil then
								st.last_cape = st.cape
							end
						end
					end
					local r1, r2, r3 = orig_cuu(self, st, unit, a1)
					if kill_cape and type(st) == "table" then
						if CAPE_MODE == "destroy" then
							if type(G._cape_removed) == "table" then G._cape_removed[unit] = true end
							if st.cape ~= nil then st.last_cape = st.cape end
							local cu = st.cape_unit
							if cu and unit_alive(cu) then
								local W = rawget(_G, "World")
								local wp = type(self) == "table" and self.world_proxy or nil
								local world = type(G._resolve_game_world) == "function" and G._resolve_game_world(wp) or nil
								if world and type(W) == "table" and type(W.destroy_unit) == "function" then
									pcall(W.destroy_unit, world, cu)
									st.cape_unit = nil
								else
									local U = rawget(_G, "Unit")
									if type(U) == "table" and type(U.set_unit_visibility) == "function" then
										pcall(U.set_unit_visibility, cu, false)
									end
								end
							elseif cu ~= nil then
								st.cape_unit = nil
							end
							if type(G._destroy_cape_dynamic_actors) == "function" then
								G._destroy_cape_dynamic_actors(unit)
							end
						elseif st.cape_unit and unit_alive(st.cape_unit) then
							local U = rawget(_G, "Unit")
							if type(U) == "table" and type(U.set_unit_visibility) == "function" then
								pcall(U.set_unit_visibility, st.cape_unit, false)
								local cf = G.cape_fix[unit]
								local sc = type(G.scaled_units) == "table" and G.scaled_units[unit] or 1.0
								if type(cf) == "table" then
									cf.cu, cf.sc, cf.done = st.cape_unit, sc, true
								else
									G.cape_fix[unit] = { cu = st.cape_unit, sc = sc, done = true }
								end
							end
						end
					end
					return r1, r2, r3
				end
				cust._hb_cmod_cape = true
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
			if type(G._record_pending_veh_beacon) ~= "function" then
				G._record_pending_veh_beacon = function(pos, strat_id, upg, owner_unit)
					if (is_off() and not is_replaying()) or not pos or type(pos.x) ~= "number" then return end
					if not G._has_active_scale_context() then return end
					if not (owner_unit and unit_alive(owner_unit) and is_player_unit(owner_unit)) then return end
					if type(G._player_target_scale) ~= "function" then return end
					local osc = G._player_target_scale(current_game_state(), owner_unit)
					-- 混编局同时登记 1.0× 普通潜兵载具信标，配合 24m 大半径择近匹配，防止 1.0× 车误吃旁边巨人未消费信标
					if type(osc) ~= "number" then osc = 1.0 end
					local ls_cls = rawget(_G, "LoadoutSettings")
					local sinfo = (type(ls_cls) == "table" and type(ls_cls.get_upgraded_stratagem) == "function")
						and select(2, pcall(ls_cls.get_upgraded_stratagem, strat_id, upg)) or nil
					if type(sinfo) == "table" and not sinfo.spawn_hellpod and type(sinfo.unit) == "string" then
						local list = G._pending_veh_beacons
						if type(list) ~= "table" then list = {}; G._pending_veh_beacons = list end
						local now = now_sec()
						-- 避免 spawn_stratagem_hellpod 与同帧 rpc_activate_stratagem 重复压入同一信标
						for i = #list, 1, -1 do
							local b = list[i]
							if (now - (b.t or 0)) <= 0.6 and math.abs((b.x or 0) - pos.x) < 0.25 and math.abs((b.y or 0) - pos.y) < 0.25 then
								return
							end
						end
						if #list >= 16 then table.remove(list, 1) end
						list[#list + 1] = { x = pos.x, y = pos.y, sc = osc, t = now, used = false }
					end
				end
			end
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
					-- 在 spawn_stratagem_hellpod 阶段就抢先登记载具信标，确保 VehicleComponent.setup_slave 第 0 帧即能命中缩放
					G._record_pending_veh_beacon(use_pos, strat_id, upg, owner_unit)
					return orig_sh(self, peer_id, use_pos, dir, strat_id, upg, owner_unit, ...)
				end
				sc._hb_cmod_drop = true
			end
			-- 7.0b 全端记录载具战备激活信标（vehicle 网络对象不含 owner_unit，客机/回放由 rpc_activate_stratagem 全端同步后匹配锁死载具体型）
			if type(sc.rpc_activate_stratagem) == "function" and not rawget(sc, "_hb_cmod_veh_rec") then
				local orig_ras = sc.rpc_activate_stratagem
				sc.rpc_activate_stratagem = function(self, sender, pos, strat_id, upg, owner_unit, a6)
					G._record_pending_veh_beacon(pos, strat_id, upg, owner_unit)
					return orig_ras(self, sender, pos, strat_id, upg, owner_unit, a6)
				end
				sc._hb_cmod_veh_rec = true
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
			-- 7.1 巨型/迷你潜兵空投仓同步缩放：舱体、落地阴影贴花（shadow_decal_unit）与出舱全程潜兵体型保持一致，砸地范围在 ExplosionManager.do_explosion 按 G.scaled_hellpods 同步放大
			if type(hpc.update_slaves) == "function" and not rawget(hpc, "_hb_cmod_hp_scale") then
				G._scale_hellpod_unit = function(pod, sc, world)
					if not unit_alive(pod) then return false end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or (type(V3) ~= "table" and type(V3) ~= "function") then return false end
					if type(U.local_scale) == "function" then
						local ok_l, ls = pcall(U.local_scale, pod, 0)
						if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - sc) < 0.02 then
							return true
						end
					end
					local ok = false
					if type(U.teleport_local_scale) == "function" then
						ok = pcall(U.teleport_local_scale, pod, 0, V3(sc, sc, sc))
					elseif type(U.set_local_scale) == "function" then
						ok = pcall(U.set_local_scale, pod, 0, V3(sc, sc, sc))
					end
					if ok and world then
						local W = rawget(_G, "World")
						if type(W) == "table" and type(W.update_unit) == "function" then
							pcall(W.update_unit, world, pod)
						end
					end
					return ok
				end
				G._apply_hellpod_passenger_scale = function(av, sc, world)
					if not unit_alive(av) then return false end
					if type(G.ragdoll_units) == "table" and G.ragdoll_units[av] then return false end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or (type(V3) ~= "table" and type(V3) ~= "function") then return false end
					local need_apply = true
					if type(U.local_scale) == "function" then
						local ok_l, ls = pcall(U.local_scale, av, 0)
						if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - sc) < 0.02 then
							need_apply = false
						end
					end
					if need_apply then
						local ok = false
						if type(U.teleport_local_scale) == "function" then
							ok = pcall(U.teleport_local_scale, av, 0, V3(sc, sc, sc))
						elseif type(U.set_local_scale) == "function" then
							ok = pcall(U.set_local_scale, av, 0, V3(sc, sc, sc))
						end
						if not ok then return false end
						if world then
							local W = rawget(_G, "World")
							if type(W) == "table" and type(W.update_unit) == "function" then
								pcall(W.update_unit, world, av)
							end
						end
						if type(U.animation_event) == "function" then
							pcall(U.animation_event, av, "teleport_cape")
						end
						if type(G._zero_dynamic_actor_vels) == "function" then
							G._zero_dynamic_actor_vels(av)
						end
					end
					G.scaled_units[av] = sc
					if math.abs(sc - 1.0) >= 0.015 and type(G._ever_scaled_ragdoll_guard) == "table" then
						G._ever_scaled_ragdoll_guard[av] = true
					end
					sync_cape(av, sc)
					return true
				end
				G._player_target_scale = function(state, u)
					if not u or not unit_alive(u) or not is_player_unit(u) then return nil end
					local s = G.scaled_units and G.scaled_units[u]
					if type(s) == "number" and math.abs(s - 1.0) > 0.03 then
						return clamp(s, 0.4, 3.0)
					end
					if state then
						local prof = G.resolve_profile(state, u)
						local ps = type(prof) == "table" and tonumber(prof.scale) or 1.0
						ps = clamp(ps or 1.0, 0.4, 3.0)
						if math.abs(ps - 1.0) > 0.03 then return ps end
					end
					return nil
				end
				G._record_crate_spawn = function(u, sc)
					if not u or not unit_alive(u) or type(sc) ~= "number" then return end
					local ea = rawget(_G, "EntityAux")
					if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return end
					local ok_sc, is_crate = pcall(ea.has_component, u, "supply_crate")
					if not (ok_sc and is_crate == true) then return end
					if type(G._strat_inited) == "table" and G._strat_inited[u] then return end
					if type(G._strat_inited) == "table" then G._strat_inited[u] = true end
					local U = rawget(_G, "Unit")
					if type(U) == "table" and type(U.world_position) == "function" then
						local ok_p, pos = pcall(U.world_position, u, 0)
						if ok_p and pos and type(pos.x) == "number" then
							local list = G._pending_crate_spawns
							if type(list) ~= "table" then list = {}; G._pending_crate_spawns = list end
							if #list >= 16 then table.remove(list, 1) end
							list[#list + 1] = { x = pos.x, y = pos.y, sc = sc, t = now_sec() }
						end
					end
					if type(ea.state_master) == "function" then
						local ok_ms, mst = pcall(ea.state_master, u, "supply_crate")
						if ok_ms and type(mst) == "table" and type(mst.content_units) == "table" then
							local pk = G.scaled_pickups
							if type(pk) ~= "table" then pk = {}; G.scaled_pickups = pk end
							for i = 1, #mst.content_units do
								local cu = mst.content_units[i]
								if cu and unit_alive(cu) and pk[cu] == nil then
									pk[cu] = { s = sc, done = false }
								end
							end
						end
					end
				end
				G._scale_stratagem_unit = function(u, sc, world)
					if not u or not unit_alive(u) or type(sc) ~= "number" then return false end
					if type(G.ragdoll_units) == "table" and G.ragdoll_units[u] then return false end
					local app = G._strat_scale_applied
					if type(app) == "table" and app[u] == sc then return true end
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.has_component) == "function" then
						local ok_v, is_v = pcall(ea.has_component, u, "vehicle")
						if ok_v and is_v == true then
							if type(G._register_scaled_vehicle) == "function" then
								return G._register_scaled_vehicle(u, sc, world)
							end
							return false
						end
					end
					if has_dynamic_physx_actor(u) then
						if type(app) == "table" then app[u] = false end
						return false
					end
					local ok = G._scale_hellpod_unit(u, sc, world)
					if ok then
						if type(G.scaled_stratagems) == "table" then G.scaled_stratagems[u] = sc end
						if type(app) == "table" then app[u] = sc end
						if math.abs(sc - 1.0) > 0.03 and type(G._ever_scaled_ragdoll_guard) == "table" then
							G._ever_scaled_ragdoll_guard[u] = true
						end
						G._record_crate_spawn(u, sc)
					end
					return ok
				end
				-- 安全缩放由 TargetedStrike / Artillery 生成的非 entity 弹头/导弹/轨道炮/迫击炮模型：
				-- 严禁在 PhysX 射线回调内调用，且仅在正常主帧循环中用 Unit.set_local_scale（绝不调 World.update_unit / teleport_local_scale，防止核弹闪退 CTD！）
				G._scale_strike_spawned_unit = function(su, sc)
					if not su or not unit_alive(su) or type(sc) ~= "number" then return false end
					sc = clamp(sc, 0.4, 3.0)
					if math.abs(sc - 1.0) <= 0.03 then return false end
					local app = G._strat_scale_applied
					if type(app) == "table" and app[su] == sc then return true end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or not V3 then return false end
					local ok = false
					if not has_dynamic_physx_actor(su) and type(U.set_local_scale) == "function" then
						local ok_s = pcall(U.set_local_scale, su, 0, V3(sc, sc, sc))
						ok = ok_s == true
					elseif type(G._scale_children) == "function" then
						local rec = { s = sc }
						local ok_c, hit = pcall(G._scale_children, su, V3(sc, sc, sc), rec)
						ok = ok_c and (hit or 0) > 0
					end
					if ok then
						if type(G.scaled_stratagems) == "table" then G.scaled_stratagems[su] = sc end
						if type(app) == "table" then app[su] = sc end
					elseif type(app) == "table" then
						app[su] = false
					end
					return ok
				end
				G._match_player_hellpod = function(state, pod, hs)
					local inv_goid = rawget(_G, "INVALID_GAME_OBJECT_ID")
					-- 1) 蓝/绿/黄战备空投仓：带 owner_unit（呼叫者潜兵），舱体、阴影、砸地范围与仓内装备/炮台同步按呼叫者体型缩放
					if hs.owner_unit ~= nil or hs.stratagem_unit ~= nil
						or (hs.stratagem_unit_goid ~= nil and hs.stratagem_unit_goid ~= inv_goid and hs.stratagem_unit_goid ~= 65535) then
						if hs.owner_unit ~= nil then
							if unit_alive(hs.owner_unit) and is_player_unit(hs.owner_unit) then
								local osc = G._player_target_scale(state, hs.owner_unit)
								if osc then
									return nil, false, osc
								end
								return nil, true, 1.0
							end
							return nil, true, nil
						end
						-- 客机可能先同步了 stratagem_unit_goid 而 owner_unit 迟 1 帧到达，允许重试数帧
						return nil, false, nil
					end
					-- 2) 玩家空投/增援空投仓：owner_unit 与 stratagem_unit 均为 nil，只匹配正处于出舱过场（is_cut == true）的潜兵，严防路人劫持
					local U = rawget(_G, "Unit")
					local V3A = rawget(_G, "Vector3Aux")
					local ppos = nil
					if hs.position and type(V3A) == "table" and type(V3A.unbox) == "function" then
						local ok_p, vp = pcall(V3A.unbox, hs.position)
						if ok_p and vp then ppos = vp end
					end
					if not ppos and type(U) == "table" and type(U.world_position) == "function" then
						local ok_p, vp = pcall(U.world_position, pod, 0)
						if ok_p and vp then ppos = vp end
					end
					if not ppos or type(ppos.x) ~= "number" then return nil, false, nil end
					local avs = all_alive_avatars(state)
					if type(avs) ~= "table" or #avs == 0 then return nil, false, nil end
					local best_av, best_d2 = nil, 2.56
					for i = 1, #avs do
						local av = avs[i]
						if unit_alive(av) and G._is_in_spawn_cutscene(av)
							and type(U) == "table" and type(U.world_position) == "function" then
							local ok_ap, apos = pcall(U.world_position, av, 0)
							if ok_ap and apos and type(apos.x) == "number" then
								local dx = apos.x - ppos.x
								local dy = apos.y - ppos.y
								local d2 = dx * dx + dy * dy
								if d2 <= best_d2 then
									best_av = av
									best_d2 = d2
								end
							end
						end
					end
					if not best_av then return nil, false, nil end
					local sc = G._player_target_scale(state, best_av)
					if not sc then
						return best_av, true, 1.0
					end
					return best_av, false, sc
				end
				G._scale_hellpod_shadow = function(hs, settings, sc, world)
					local sh = hs.shadow_decal_unit
					if not sh or not unit_alive(sh) then return end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					if type(U) ~= "table" or (type(V3) ~= "table" and type(V3) ~= "function") then return end
					local hp_info = type(settings) == "table" and settings.hellpod_info or nil
					local base_s = nil
					if type(hp_info) == "table" and type(hs.shadow_decal_timer) == "number"
						and type(hp_info.shadow_time) == "number" and hp_info.shadow_time > 0 then
						local t = clamp((hp_info.shadow_time - hs.shadow_decal_timer) / hp_info.shadow_time, 0, 1)
						local s0 = tonumber(hp_info.shadow_start_scale) or 0.001
						local s1 = tonumber(hp_info.shadow_end_scale) or 1.0
						base_s = s0 + (s1 - s0) * t
					elseif type(U.local_scale) == "function" then
						local ok_l, ls = pcall(U.local_scale, sh, 0)
						if ok_l and ls and type(ls.x) == "number" then base_s = ls.x end
					end
					if type(base_s) ~= "number" or base_s <= 0 then return end
					local target_s = base_s * sc
					if type(U.teleport_local_scale) == "function" then
						pcall(U.teleport_local_scale, sh, 0, V3(target_s, target_s, target_s))
					elseif type(U.set_local_scale) == "function" then
						pcall(U.set_local_scale, sh, 0, V3(target_s, target_s, target_s))
					end
					if world then
						local W = rawget(_G, "World")
						if type(W) == "table" and type(W.update_unit) == "function" then
							pcall(W.update_unit, world, sh)
						end
					end
				end
				local orig_hp_us = hpc.update_slaves
				hpc.update_slaves = function(self, entities, dt)
					if (is_off() and not is_replaying()) or type(entities) ~= "table" or next(entities) == nil then
						return orig_hp_us(self, entities, dt)
					end
					local st = current_game_state()
					local world = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
					local hp_tbl = G.scaled_hellpods
					local pass_tbl = G.scaled_hellpod_passengers
					local tries_tbl = G._hellpod_match_tries
					if type(hp_tbl) == "table" and st then
						for pod, ctx in pairs(entities) do
							local hs = type(ctx) == "table" and ctx.state or nil
							if type(hs) == "table" and hp_tbl[pod] == nil and unit_alive(pod) then
								local av, def_no, sc = G._match_player_hellpod(st, pod, hs)
								if sc and not def_no then
									hp_tbl[pod] = sc
									if type(tries_tbl) == "table" then tries_tbl[pod] = nil end
									if av and type(pass_tbl) == "table" then pass_tbl[av] = pod end
									G._scale_hellpod_unit(pod, sc, world)
									if av then G._apply_hellpod_passenger_scale(av, sc, world) end
								elseif def_no or (hs.drop_state ~= 0 and hs.drop_state ~= 1) then
									-- 客户端首帧 drop_state 可能仍为 0（网络默认值），仅在已落地/关闭（2/3）时才终止匹配
									hp_tbl[pod] = false
									if type(tries_tbl) == "table" then tries_tbl[pod] = nil end
								elseif type(tries_tbl) == "table" then
									local n = (tries_tbl[pod] or 0) + 1
									if n >= 20 then
										hp_tbl[pod] = false
										tries_tbl[pod] = nil
									else
										tries_tbl[pod] = n
									end
								end
							end
						end
					end
					local r1, r2, r3 = orig_hp_us(self, entities, dt)
					if type(hp_tbl) == "table" then
						for pod, ctx in pairs(entities) do
							local sc = hp_tbl[pod]
							if type(sc) == "number" and unit_alive(pod) then
								local hs = type(ctx) == "table" and ctx.state or nil
								if type(hs) == "table" then
									G._scale_hellpod_unit(pod, sc, world)
									if hs.shadow_decal_unit then
										G._scale_hellpod_shadow(hs, ctx.settings, sc, world)
									end
									if hs.stratagem_unit and unit_alive(hs.stratagem_unit) and not is_player_unit(hs.stratagem_unit) then
										G._scale_stratagem_unit(hs.stratagem_unit, sc, world)
									end
									if (hs.drop_state == 3 or hs.decay_delay_timer ~= nil or hs.fade_out_timer ~= nil)
										and type(pass_tbl) == "table" then
										for av, p in pairs(pass_tbl) do
											if p == pod then pass_tbl[av] = nil end
										end
									end
								end
							end
						end
					end
					return r1, r2, r3
				end
				hpc._hb_cmod_hp_scale = true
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
					local track_safe = (not is_off()) and G.param("turret_mode", "vanilla") == "safe"
					local tsc = nil
					if not is_off() and unit and unit_alive(unit) and not is_enemy_unit(unit) then
						local sc_tbl = G.scaled_stratagems
						if type(sc_tbl) == "table" and type(sc_tbl[unit]) == "number" then
							tsc = sc_tbl[unit]
						elseif type(state) == "table" and state.owner_unit and type(G._player_target_scale) == "function" then
							tsc = G._player_target_scale(current_game_state(), state.owner_unit)
						end
					end
					local track_scale = (not is_off()) and (tsc ~= nil or next(G.scaled_units) ~= nil or next(G.scaled_stratagems) ~= nil)
					if (track_safe or track_scale)
						and type(self.entity_spawner) == "table" and type(self.entity_spawner.spawn_entity) == "function" then
						local sp = self.entity_spawner
						local orig_se = sp.spawn_entity
						local own_se = rawget(sp, "spawn_entity")
						local spawned = nil
						sp.spawn_entity = function(s, ...)
							local proj = orig_se(s, ...)
							if proj then
								if track_safe and not is_enemy_unit(unit) then
									pcall(function() G.turret_projectiles[proj] = true end)
								end
								if track_scale then
									if tsc then
										G.proj_scale[proj] = {
											s = tsc,
											t = now_sec(),
											permanent = true,
											from_scaled_turret = true,
											from_launcher = (tsc > 1.03) or nil,
											owner = unit,
										}
										if tsc > 1.03 then
											spawned = spawned or {}
											spawned[#spawned + 1] = proj
										end
									else
										G.proj_scale[proj] = { s = false, t = now_sec(), permanent = true, non_player = true }
									end
								end
							end
							return proj
						end
						local ok, r1, r2, r3 = pcall(orig_df, self, unit, state, ...)
						sp.spawn_entity = own_se
						if not ok then log("ltc_do_fire err: " .. tostring(r1)); return nil end
						-- 放大榴弹炮台（A/GL-8 等 tsc > 1.03）出膛点按体型外推，避免动态刚体 g_impactgrenade 在 2.5× 炮台自身碰撞体内首帧穿模弹飞/卡死或自爆
						if spawned and tsc and tsc > 1.03 and unit and unit_alive(unit) then
							local ok_m, err_m = pcall(function()
								local tpos = Unit.world_position(unit, 0)
								if not (tpos and type(tpos.x) == "number" and tpos.x == tpos.x) then return end
								local xy_mult = tsc + (tsc - 1.0) * 0.55
								local z_mult = 1.0 + (tsc - 1.0) * 0.65
								for i = 1, #spawned do
									local proj = spawned[i]
									if unit_alive(proj) then
										local pp = Unit.local_position(proj, 0)
										if pp and type(pp.x) == "number" and pp.x == pp.x then
											local dx = pp.x - tpos.x
											local dy = pp.y - tpos.y
											local dz = pp.z - tpos.z
											local np = Vector3(tpos.x + dx * xy_mult, tpos.y + dy * xy_mult, tpos.z + dz * z_mult)
											if Unit.teleport_local_position then
												Unit.teleport_local_position(proj, 0, np)
											end
											Unit.set_local_position(proj, 0, np)
										end
									end
								end
							end)
							if not ok_m then log("ltc_do_fire move err: " .. tostring(err_m)) end
						end
						return r1, r2, r3
					end
					return orig_df(self, unit, state, ...)
				end
				ltc._hb_cmod_lt = true
			end
		else
			all_done = false
		end

		-- 7.6 体型跟随（2026-12-04 用户要）：放大 / 缩小的潜兵和怪，近战够得着的距离跟着变；
		--     放大的潜兵发雷鸣，出膛位置跟着放大（以前从 1 倍的枪口位置出弹，正好在自己身体里，一出膛就撞到自己、
		--     被弹飞到地图外，看起来像发不出来）；雷鸣弹 / 手雷这类抛出去的弹，模型跟着扔的人一起变大变小。
		local function unit_scale_of(u)
			if not u then return nil end
			local s = G.scaled_units[u]
			if type(s) == "number" and math.abs(s - 1.0) > 0.03 then return s end
			local vt = G.scaled_vehicles
			if type(vt) == "table" then
				local vs = vt[u]
				if type(vs) == "number" and math.abs(vs - 1.0) > 0.03 then return vs end
			end
			return nil
		end
		local function scaled_copy(src, s)
			local c = {}
			for k, v in pairs(src) do c[k] = v end
			if type(src.center_distance) == "number" then c.center_distance = src.center_distance * s end
			if type(src.radius) == "number" then c.radius = src.radius * s end
			return c
		end
		G.melee_scale_cache = G.melee_scale_cache or setmetatable({}, { __mode = "k" })
		local function scaled_melee_info(mi, s)
			local by = G.melee_scale_cache[mi]
			if not by then by = {}; G.melee_scale_cache[mi] = by end
			local key = math.floor(s * 100 + 0.5)
			if by[key] then return by[key] end
			local c = scaled_copy(mi, s)
			if type(mi.special_attacks) == "table" then
				local sa = {}
				for k, v in pairs(mi.special_attacks) do
					sa[k] = (type(v) == "table") and scaled_copy(v, s) or v
				end
				c.special_attacks = sa
			end
			by[key] = c
			return c
		end

		-- 近战判定圈（潜兵枪托 / 刀、坦克虫和狂战士这类用 MeleeComponent 的怪）：人前面多远、圈多大都乘体型
		local mlc = rawget(_G, "MeleeComponent")
		if type(mlc) == "table" and type(mlc.update_slaves) == "function" then
			if not rawget(mlc, "_hb_cmod_msc") then
				local orig_mus = mlc.update_slaves
				mlc.update_slaves = function(self, contexts, dt, a1)
					local swapped = nil
					if not is_off() and type(contexts) == "table" and (next(G.scaled_units) ~= nil or next(G.scaled_vehicles) ~= nil) then
						for unit, ctx in pairs(contexts) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" and st.do_melee and type(st.melee_info) == "table" then
								local s = unit_scale_of(st.wielder or unit)
								if s then
									swapped = swapped or {}
									swapped[#swapped + 1] = { st, st.melee_info }
									st.melee_info = scaled_melee_info(st.melee_info, s)
								end
							end
						end
					end
					if not swapped then return orig_mus(self, contexts, dt, a1) end
					local ok, err = pcall(orig_mus, self, contexts, dt, a1)
					for _, e in ipairs(swapped) do e[1].melee_info = e[2] end
					if not ok then error(err) end
				end
				mlc._hb_cmod_msc = true
			end
		else
			all_done = false
		end

		-- 怪什么时候出手：原版「离目标 < 攻击距离 + 两边半径」，放大 / 缩小的怪按体型乘这段距离
		-- 仅当存在被缩放的敌军（G._has_scaled_enemy == true）时介入，只开玩家巨人时对全图 48 只怪 O(1) 零开销直通！
		local enu = rawget(_G, "EnemyUtility")
		if type(enu) == "table" and type(enu.walk_towards_target_and_melee) == "function" then
			if not rawget(enu, "_hb_cmod_wtm") then
				local orig_wtm = enu.walk_towards_target_and_melee
				enu.walk_towards_target_and_melee = function(unit, ctx, dt, a1, a2, a3)
					if not G._has_scaled_enemy then
						return orig_wtm(unit, ctx, dt, a1, a2, a3)
					end
					local s = (not is_off()) and unit_scale_of(unit) or nil
					local st = s and type(ctx) == "table" and ctx.state or nil
					local ei = st and type(ctx.settings) == "table" and ctx.settings.enemy_info or nil
					if not (st and type(ei) == "table" and type(st.collision_radius) == "number") then
						return orig_wtm(unit, ctx, dt, a1, a2, a3)
					end
					local base = st.collision_radius
					local bonus = (s - 1.0) * ((tonumber(ei.attack_range) or 0) + base)
					local used = math.max(0.1, base + bonus)
					st.collision_radius = used
					local ok, err = pcall(orig_wtm, unit, ctx, dt, a1, a2, a3)
					-- 原版换目标时会重算 collision_radius；没被重算才放回原值
					if st.collision_radius == used then st.collision_radius = base end
					if not ok then error(err) end
				end
				enu._hb_cmod_wtm = true
			end
		else
			all_done = false
		end

		-- 雷鸣这类发射器：原版出弹点 = 武器位置 + 出膛偏移 + 往前 1 米、往上 1 米（这两米是固定值）。
		--   12-04 第一版只放大了出膛偏移，那两米没放大，2.2 倍的人出弹点还在自己身体里，一出膛就撞上、当场爆炸把自己炸死
		--   （录像 20261204_022419：第三发出膛 17 毫秒撞上，8 毫秒后 VIP 血量 -1285）。
		--   改成：原版生完弹后，把「出弹点离武器的整段距离」按体型放大，整体相似，跟 1 倍时一样离身体够远。
		local lnc = rawget(_G, "LauncherComponent")
		if type(lnc) == "table" and type(lnc.do_fire) == "function" then
			if not rawget(lnc, "_hb_cmod_lsc") then
				local orig_ldf = lnc.do_fire
				lnc.do_fire = function(self, unit, st, ...)
					local s, wielder = nil, nil
					if not is_off() and type(st) == "table" and next(G.scaled_units) ~= nil then
						local ok_w, wst = pcall(EntityAux.state, unit, "equipment")
						wielder = (ok_w and type(wst) == "table") and wst.wielder or nil
						s = unit_scale_of(wielder)
					end
					local sp = type(self.entity_spawner) == "table" and self.entity_spawner or nil
					if not s or not sp or type(sp.spawn_entity) ~= "function" then
						return orig_ldf(self, unit, st, ...)
					end
					local own_se = rawget(sp, "spawn_entity")
					local orig_se = sp.spawn_entity
					local spawned = {}
					sp.spawn_entity = function(sself, ...)
						local proj = orig_se(sself, ...)
						if proj then
							G.proj_scale[proj] = { s = s, t = now_sec(), owner = wielder }
							spawned[#spawned + 1] = proj
						end
						return proj
					end
					local ok, r1, r2, r3 = pcall(orig_ldf, self, unit, st, ...)
					sp.spawn_entity = own_se
					if not ok then error(r1) end
					-- 仅在放大体型（s > 1.03）时向外推远出弹点，防止大体型自爆；缩小体型（s < 1，如保镖 0.8x）保持原版安全出弹点，避免把雷鸣弹拉进自己身体或地面
					-- 2026-12-06 录像 20261206_162104 实测：1.4× VIP 鱼跃重建 c_damage_zone 后，仅按原偏移 ×s 仍会与放大碰撞体重叠，
					-- PhysX 首帧解算直接将雷鸣弹以 100~1189 m/s 弹飞上天（z=20~212m）并在身边自爆。
					-- 修复：1) 水平方向多推 0.55*(s-1) 米、垂直高度压平避免过高的同时用 teleport_local_position 同步；
					--       2) 标记 rec.from_launcher=true，交由 ThrowableComponent.command_master 前 0.18s 改用 explosive_ground_only 过滤自身碰撞体。
					if s > 1.03 then
						local ok_m, err_m = pcall(function()
							local wpos = Unit.world_position(unit, 0)
							if not (wpos and type(wpos.x) == "number" and wpos.x == wpos.x) then return end
							local xy_mult = s + (s - 1.0) * 0.55
							local z_mult = 1.0 + (s - 1.0) * 0.65
							for _, proj in ipairs(spawned) do
								if unit_alive(proj) then
									local rec = G.proj_scale[proj]
									if type(rec) == "table" then rec.from_launcher = true end
									local pp = Unit.local_position(proj, 0)
									if pp and type(pp.x) == "number" and pp.x == pp.x then
										local d = pp - wpos
										local np = Vector3(wpos.x + d.x * xy_mult, wpos.y + d.y * xy_mult, wpos.z + d.z * z_mult)
										if Unit.teleport_local_position then
											Unit.teleport_local_position(proj, 0, np)
										end
										Unit.set_local_position(proj, 0, np)
									end
								end
							end
						end)
						if not ok_m then log("launcher scale move err: " .. tostring(err_m)) end
					end
					return r1, r2, r3
				end
				lnc._hb_cmod_lsc = true
			end
		else
			all_done = false
		end

		-- 保险：放大体型（s > 1.03）打出的弹，出膛 0.35 秒内若直接撞到发射者本人、或碰撞点/当前位置离自己不到 2.5×体型 米时忽略爆炸
		-- （仅限放大体型防自身放大碰撞体首帧穿模弹飞；缩小体型不再拦截，保证小潜兵贴脸发射正常引爆）
		local exc = rawget(_G, "ExplosiveComponent")
		if type(exc) == "table" and type(exc.command_master) == "function" then
			if not rawget(exc, "_hb_cmod_selfhit") then
				local orig_ecm = exc.command_master
				exc.command_master = function(self, unit, ctx, msg, data, ...)
					if msg == "on_collided" and not is_off() then
						local rec = G.proj_scale[unit]
						local age = type(rec) == "table" and (now_sec() - (rec.t or 0)) or 99
						if type(rec) == "table" and type(rec.s) == "number" and rec.s > 1.03 and rec.owner and age < 0.35 then
							if type(data) == "table" and data.collided_unit == rec.owner then
								return
							end
							if age < 0.25 then
								local ok_d, near = pcall(function()
									if not unit_alive(rec.owner) then return false end
									local op = Unit.world_position(rec.owner, 0)
									local lim = 2.5 * rec.s
									if Vector3.distance(Unit.world_position(unit, 0), op) < lim then return true end
									if type(data) == "table" and type(data.position) == "table" and Vector3Aux and Vector3Aux.unbox then
										local cp = Vector3Aux.unbox(data.position)
										if cp and Vector3.distance(cp, op) < lim then return true end
									end
									return false
								end)
								if ok_d and near then return end
							end
						end
					end
					return orig_ecm(self, unit, ctx, msg, data, ...)
				end
				exc._hb_cmod_selfhit = true
			end
		else
			all_done = false
		end

		-- 抛出去的弹 / 发射物（仅限潜兵本人亲手扔出或单兵手持发射器射出的手雷、战备球、雷鸣弹、C4、单兵火箭）：
		--   1) 严格目标隔离：敌军投射物（军团士兵手榴弹、Boss 榴弹、虫族 Boss 毒球、光能球/纳米打击等）以及非潜兵我方召唤物
		--      （榴弹炮台弹、机甲导弹、空袭、轨道炮/激光、地雷、核弹等）一律永久禁止继承潜兵体型！
		--   2) 4 重识别（tostring #ID 64 位哈希 + Unit.is_a + settings_path + LuaSettingsManager），防止单一 API 失效漏判；
		--   3) Peer 兜底严格限制在「潜兵单兵投掷物白名单」内且校验出生距离，任何未知/非白名单无主物体绝不误归属给房主潜兵；
		--   4) 物体在手里时由 sync_attached_scale 按 world_pose 精确补齐且不锁 rec.done，脱手后（thrown）清 rec.done 重新走安全缩放。
		local PROJ_CLS = {
			-- 永久禁止继承潜兵体型的非潜兵投射物与召唤物（敌军投射物 + 机甲/空袭/轨道/炮击/地雷/核弹）
			non_player_paths = {
				"characters/cyborg_soldier/cyborg_soldier_grenade",
				"characters/cyborg_boss/cyborg_boss_grenade",
				"characters/bug_boss/poison_booger",
				"characters/illuminate_apprentice/illuminate_apprentice_bomb",
				"characters/illuminate_illusionist/illuminate_illusionist_bomb",
				"characters/illuminate_illusionist/illuminate_councilmember_bomb",
				"characters/illuminate_summon/enemy_nanobot_strike",
				"gameobjects/enemy_nanobot_strike",
				"gameobjects/gameobject_homing_missile_mech",
				"gameobjects/gameobject_airsupport_missile",
				"gameobjects/orbital_strike",
				"gameobjects/airstrike_01",
				"gameobjects/dive_bomb_01",
				"gameobjects/napalmstrike_01",
				"gameobjects/artillery_01",
				"gameobjects/artillery_02",
				"gameobjects/missile_barrage_01",
				"gameobjects/missile_strike",
				"gameobjects/precision_artillery_strike",
				"gameobjects/railcannon_strike",
				"gameobjects/mine_01",
				"gameobjects/mine_stun",
				"gameobjects/minedrop_01",
				"gameobjects/minedrop_stun",
				"gameobjects/gameobject_hellpod_hellbomb",
			},
			non_player_path_set = {},
			non_player_ids = {
				["35ff576978ec6726"] = true, -- characters/cyborg_soldier/cyborg_soldier_grenade
				["0fce0dc883d6084d"] = true, -- characters/cyborg_boss/cyborg_boss_grenade
				["0fcbc670c83aef7b"] = true, -- characters/bug_boss/poison_booger
				["5c6ec6c3675e286d"] = true, -- characters/illuminate_apprentice/illuminate_apprentice_bomb
				["c8fbf986ed030671"] = true, -- characters/illuminate_illusionist/illuminate_illusionist_bomb
				["a29d719561360257"] = true, -- characters/illuminate_illusionist/illuminate_councilmember_bomb
				["bf8e719d0caae836"] = true, -- characters/illuminate_summon/enemy_nanobot_strike
				["61d306d460be0c5d"] = true, -- gameobjects/enemy_nanobot_strike
				["91142e076e411856"] = true, -- gameobjects/gameobject_homing_missile_mech
				["a6b59aa7036f2b73"] = true, -- gameobjects/gameobject_airsupport_missile
				["3ba314d7670044dd"] = true, -- gameobjects/orbital_strike
				["bd3a8edd9e31cabd"] = true, -- gameobjects/airstrike_01
				["1fb53e323b37934b"] = true, -- gameobjects/dive_bomb_01
				["02d01418b312fd5e"] = true, -- gameobjects/napalmstrike_01
				["0f7f15e700310ff8"] = true, -- gameobjects/artillery_01
				["8f879c32cc1190d7"] = true, -- gameobjects/artillery_02
				["2dbcf64da73896e0"] = true, -- gameobjects/missile_barrage_01
				["7744219e309d0401"] = true, -- gameobjects/missile_strike
				["be575ccae11266f6"] = true, -- gameobjects/precision_artillery_strike
				["095f85af3b7e7ac6"] = true, -- gameobjects/railcannon_strike
				["7856ee155f856a82"] = true, -- gameobjects/mine_01
				["6e467e424b5e3ccd"] = true, -- gameobjects/mine_stun
				["0dd26b2049ae963a"] = true, -- gameobjects/minedrop_01
				["191a3625c980b0f4"] = true, -- gameobjects/minedrop_stun
				["450910b6ee4debf3"] = true, -- gameobjects/gameobject_hellpod_hellbomb
			},
			-- 潜兵本人手扔/单兵手持武器发射的投射物严格白名单
			player_hand_paths = {
				"equipment/equipment_grenade_01",
				"equipment/equipment_grenade_incendiary",
				"equipment/equipment_grenade_smoke",
				"equipment/equipment_grenade_stun",
				"equipment/equipment_impact_grenade_01",
				"equipment/equipment_impact_grenade_02",
				"equipment/equipment_impact_grenade_03",
				"equipment/equipment_impact_grenade_incendiary",
				"equipment/equipment_impact_grenade_toxic",
				"equipment/equipment_satchelcharge_01",
				"equipment/equipment_satchelcharge_02",
				"equipment/wep_satchelcharge_01",
				"gameobjects/flare_01",
				"gameobjects/gameobject_homing_missile_01",
				"gameobjects/gameobject_homing_missile_02",
				"gameobjects/gameobject_homing_missile_anti_tank",
			},
			player_hand_path_set = {},
			player_hand_ids = {
				["3318fbb51bba5048"] = true, -- equipment/equipment_grenade_01
				["b363ef6ff48d4acc"] = true, -- equipment/equipment_grenade_incendiary
				["d5182b8c3b8c50fb"] = true, -- equipment/equipment_grenade_smoke
				["95a3d87c824f6228"] = true, -- equipment/equipment_grenade_stun
				["75d0abe0ddbcb3af"] = true, -- equipment/equipment_impact_grenade_01
				["1c7a29b0c175c6f6"] = true, -- equipment/equipment_impact_grenade_02
				["8f72c1987fa97013"] = true, -- equipment/equipment_impact_grenade_03
				["acc65739027a2b10"] = true, -- equipment/equipment_impact_grenade_incendiary
				["64256da56f08c675"] = true, -- equipment/equipment_impact_grenade_toxic
				["6982d6b635244639"] = true, -- equipment/equipment_satchelcharge_01
				["ffed5898cd90acc9"] = true, -- equipment/equipment_satchelcharge_02
				["fe995b061c933ded"] = true, -- equipment/wep_satchelcharge_01
				["13d6f9ad9db0e0b0"] = true, -- gameobjects/flare_01
				["7dc8a76685d9df63"] = true, -- gameobjects/gameobject_homing_missile_01
				["9e060daf565a6d7b"] = true, -- gameobjects/gameobject_homing_missile_02
				["15bf96f70bcee47d"] = true, -- gameobjects/gameobject_homing_missile_anti_tank
			},
			-- 榴弹炮台会复用的单兵榴弹路径（客机从端无 do_fire 标记时额外做距离校验）
			turret_shared_ids = {
				["1c7a29b0c175c6f6"] = true, -- equipment/equipment_impact_grenade_02
				["acc65739027a2b10"] = true, -- equipment/equipment_impact_grenade_incendiary
			},
			turret_shared_paths = {
				["equipment/equipment_impact_grenade_02"] = true,
				["equipment/equipment_impact_grenade_incendiary"] = true,
			},
			non_player_cache = {},
			player_hand_cache = {},
			turret_shared_cache = {},
			owner_comps = {
				{ "explosive", "owner_unit" },
				{ "stratagem", "owner_unit" },
				{ "homing", "homing_owner_unit" },
				{ "equipment", "wielder" },
				{ "objective_carry_object", "carrier" },
			},
		}
		for i = 1, #PROJ_CLS.non_player_paths do
			PROJ_CLS.non_player_path_set[PROJ_CLS.non_player_paths[i]] = true
		end
		for i = 1, #PROJ_CLS.player_hand_paths do
			PROJ_CLS.player_hand_path_set[PROJ_CLS.player_hand_paths[i]] = true
		end

		local function unit_id_hex16(u)
			if not u then return nil end
			local ok_s, s = pcall(tostring, u)
			if not ok_s or type(s) ~= "string" then return nil end
			local hex = s:match("#ID%[([0-9a-fA-F]+)%]")
			if not hex then return nil end
			hex = string.lower(hex)
			if #hex < 16 then
				hex = string.rep("0", 16 - #hex) .. hex
			end
			return hex
		end

		local function unit_path_for_scale(u)
			if not u or not unit_alive(u) then return nil end
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.get_data) == "function" then
				local ok_d, sp = pcall(U.get_data, u, "settings_path")
				if ok_d and type(sp) == "string" and sp ~= "" then return sp end
			end
			local lsm = rawget(_G, "LuaSettingsManager")
			if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
				local ok_l, cfg = pcall(lsm.get_settings_by_unit, lsm, u)
				if ok_l and type(cfg) == "table" then
					local p = cfg.unit_path or cfg.settings_path or cfg.name
					if type(p) == "string" and p ~= "" then return p end
				end
			end
			return nil
		end

		local function is_non_player_projectile_unit(u)
			if not u or not unit_alive(u) then return false end
			local pr = G.proj_scale and G.proj_scale[u]
			if type(pr) == "table" and (pr.from_scaled_turret == true or pr.from_scaled_vehicle == true) then return false end
			if G.turret_projectiles and G.turret_projectiles[u] then return true end
			local hid = unit_id_hex16(u)
			if hid then
				if PROJ_CLS.non_player_ids[hid] then return true end
				local cv = PROJ_CLS.non_player_cache[hid]
				if cv ~= nil then return cv end
			end
			local sp = unit_path_for_scale(u)
			if sp then
				if PROJ_CLS.non_player_path_set[sp] then
					if hid then PROJ_CLS.non_player_cache[hid] = true end
					return true
				end
				if sp:sub(1, 11) == "characters/" and not sp:find("helldiver", 1, true) then
					if hid then PROJ_CLS.non_player_cache[hid] = true end
					return true
				end
				local cvp = PROJ_CLS.non_player_cache[sp]
				if cvp ~= nil then
					if hid then PROJ_CLS.non_player_cache[hid] = cvp end
					return cvp
				end
			end
			local U = rawget(_G, "Unit")
			local res = false
			if type(U) == "table" and type(U.is_a) == "function" then
				for i = 1, #PROJ_CLS.non_player_paths do
					local ok_a, matched = pcall(U.is_a, u, PROJ_CLS.non_player_paths[i])
					if ok_a and matched == true then res = true; break end
				end
			end
			if hid then PROJ_CLS.non_player_cache[hid] = res end
			if sp then PROJ_CLS.non_player_cache[sp] = res end
			return res
		end

		-- 严格敌军投射物与机甲导弹黑名单（用于 ExplosionManager.do_explosion 的 owner_unit 兜底隔离，绝不误放敌军弹与机甲导弹）
		PROJ_CLS.enemy_or_mech_ids = {
			["35ff576978ec6726"] = true, -- characters/cyborg_soldier/cyborg_soldier_grenade
			["0fce0dc883d6084d"] = true, -- characters/cyborg_boss/cyborg_boss_grenade
			["0fcbc670c83aef7b"] = true, -- characters/bug_boss/poison_booger
			["5c6ec6c3675e286d"] = true, -- characters/illuminate_apprentice/illuminate_apprentice_bomb
			["c8fbf986ed030671"] = true, -- characters/illuminate_illusionist/illuminate_illusionist_bomb
			["a29d719561360257"] = true, -- characters/illuminate_illusionist/illuminate_councilmember_bomb
			["bf8e719d0caae836"] = true, -- characters/illuminate_summon/enemy_nanobot_strike
			["61d306d460be0c5d"] = true, -- gameobjects/enemy_nanobot_strike
			["91142e076e411856"] = true, -- gameobjects/gameobject_homing_missile_mech
		}
		PROJ_CLS.enemy_or_mech_paths = {
			"characters/cyborg_soldier/cyborg_soldier_grenade",
			"characters/cyborg_boss/cyborg_boss_grenade",
			"characters/bug_boss/poison_booger",
			"characters/illuminate_apprentice/illuminate_apprentice_bomb",
			"characters/illuminate_illusionist/illuminate_illusionist_bomb",
			"characters/illuminate_illusionist/illuminate_councilmember_bomb",
			"characters/illuminate_summon/enemy_nanobot_strike",
			"gameobjects/enemy_nanobot_strike",
			"gameobjects/gameobject_homing_missile_mech",
		}
		PROJ_CLS.enemy_or_mech_path_set = {}
		for i = 1, #PROJ_CLS.enemy_or_mech_paths do
			PROJ_CLS.enemy_or_mech_path_set[PROJ_CLS.enemy_or_mech_paths[i]] = true
		end
		PROJ_CLS.enemy_or_mech_cache = {}
		G._is_enemy_or_mech_proj = function(u)
			if not u or not unit_alive(u) then return false end
			local pr = G.proj_scale and G.proj_scale[u]
			if type(pr) == "table" then
				if pr.from_scaled_vehicle == true or pr.from_scaled_turret == true then return false end
				if pr.non_player == true then return true end
			end
			local hid = unit_id_hex16(u)
			if hid then
				if PROJ_CLS.enemy_or_mech_ids[hid] then return true end
				local cv = PROJ_CLS.enemy_or_mech_cache[hid]
				if cv ~= nil then return cv end
			end
			local sp = unit_path_for_scale(u)
			if sp then
				if PROJ_CLS.enemy_or_mech_path_set[sp] then
					if hid then PROJ_CLS.enemy_or_mech_cache[hid] = true end
					return true
				end
				if sp:sub(1, 11) == "characters/" and not sp:find("helldiver", 1, true) then
					if hid then PROJ_CLS.enemy_or_mech_cache[hid] = true end
					return true
				end
				local cvp = PROJ_CLS.enemy_or_mech_cache[sp]
				if cvp ~= nil then
					if hid then PROJ_CLS.enemy_or_mech_cache[hid] = cvp end
					return cvp
				end
			end
			local U = rawget(_G, "Unit")
			local res = false
			if type(U) == "table" and type(U.is_a) == "function" then
				for i = 1, #PROJ_CLS.enemy_or_mech_paths do
					local ok_a, matched = pcall(U.is_a, u, PROJ_CLS.enemy_or_mech_paths[i])
					if ok_a and matched == true then res = true; break end
				end
			end
			if hid then PROJ_CLS.enemy_or_mech_cache[hid] = res end
			if sp then PROJ_CLS.enemy_or_mech_cache[sp] = res end
			return res
		end

		local function is_player_hand_projectile_unit(u)
			if not u or not unit_alive(u) then return false end
			local hid = unit_id_hex16(u)
			if hid then
				if PROJ_CLS.player_hand_ids[hid] then return true end
				local cv = PROJ_CLS.player_hand_cache[hid]
				if cv ~= nil then return cv end
			end
			local sp = unit_path_for_scale(u)
			if sp then
				if PROJ_CLS.player_hand_path_set[sp] then
					if hid then PROJ_CLS.player_hand_cache[hid] = true end
					return true
				end
				local cvp = PROJ_CLS.player_hand_cache[sp]
				if cvp ~= nil then
					if hid then PROJ_CLS.player_hand_cache[hid] = cvp end
					return cvp
				end
			end
			local U = rawget(_G, "Unit")
			local res = false
			if type(U) == "table" and type(U.is_a) == "function" then
				for i = 1, #PROJ_CLS.player_hand_paths do
					local ok_a, matched = pcall(U.is_a, u, PROJ_CLS.player_hand_paths[i])
					if ok_a and matched == true then res = true; break end
				end
			end
			if hid then PROJ_CLS.player_hand_cache[hid] = res end
			if sp then PROJ_CLS.player_hand_cache[sp] = res end
			return res
		end

		local function is_turret_shared_proj(u)
			local hid = unit_id_hex16(u)
			if hid then
				if PROJ_CLS.turret_shared_ids[hid] then return true end
				local cv = PROJ_CLS.turret_shared_cache[hid]
				if cv ~= nil then return cv end
			end
			local sp = unit_path_for_scale(u)
			if sp then
				if PROJ_CLS.turret_shared_paths[sp] then
					if hid then PROJ_CLS.turret_shared_cache[hid] = true end
					return true
				end
				local cvp = PROJ_CLS.turret_shared_cache[sp]
				if cvp ~= nil then
					if hid then PROJ_CLS.turret_shared_cache[hid] = cvp end
					return cvp
				end
			end
			local U = rawget(_G, "Unit")
			local res = false
			if type(U) == "table" and type(U.is_a) == "function" then
				for path in pairs(PROJ_CLS.turret_shared_paths) do
					local ok_a, matched = pcall(U.is_a, u, path)
					if ok_a and matched == true then res = true; break end
				end
			end
			if hid then PROJ_CLS.turret_shared_cache[hid] = res end
			if sp then PROJ_CLS.turret_shared_cache[sp] = res end
			return res
		end

		local function resolve_proj_owner(u)
			if not u or not unit_alive(u) then return nil, false end
			-- 1) 最先拦截：一切敌军投射物（军团士兵手榴弹、幻术师炸弹、Boss 榴弹/毒球等）与非潜兵我方召唤物
			--    （机甲导弹、空袭、轨道炮/激光、炮击、地雷、核弹、炮台弹）永久禁止继承潜兵体型！
			if is_non_player_projectile_unit(u) then
				return nil, true
			end
			local ho = G.held_owner[u]
			if ho and unit_alive(ho) then
				return is_player_unit(ho) and ho or nil, false
			end
			local ea = rawget(_G, "EntityAux")
			local U = rawget(_G, "Unit")
			local V3 = rawget(_G, "Vector3")
			if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
				local ocomps = PROJ_CLS.owner_comps
				for oi = 1, #ocomps do
					local pair = ocomps[oi]
					local ok_hc, has_c = pcall(ea.has_component, u, pair[1])
					local est = nil
					if ok_hc and has_c == true then
						local ok_st, st_v = pcall(ea.state, u, pair[1])
						if ok_st then est = st_v end
					end
					local ow = type(est) == "table" and est[pair[2]] or nil
					if ow and unit_alive(ow) then
						-- 仅接受明确归属给存活潜兵的单兵手持/投掷物（潜兵坐载具/机甲内发出的导弹不继承体型）
						if not is_player_unit(ow) then
							return nil, true
						end
						if pair[1] == "homing" and player_seat_unit(ow) ~= nil then
							return nil, true
						end
						-- 榴弹炮台发射的 equipment_impact_grenade_02 / incendiary 在客机从端可能带呼唤者 owner_unit，
						-- 若出生位置远离该潜兵（> 5.5m）则判定为炮台弹而非潜兵手持雷鸣发射
						if pair[1] == "explosive" and is_turret_shared_proj(u)
							and type(U) == "table" and type(U.world_position) == "function"
							and type(V3) == "table" and type(V3.distance) == "function" then
							local ok_up, up = pcall(U.world_position, u, 0)
							local ok_op, op = pcall(U.world_position, ow, 0)
							if ok_up and ok_op and up and op then
								local d = V3.distance(up, op)
								if type(d) == "number" and d > 5.5 then
									return nil, true
								end
							end
						end
						return ow, false
					end
				end
			end
			local st = current_game_state()
			if type(st) ~= "table" then return nil, false end
			local entries = player_entries(st)
			if #entries == 0 then return nil, false end
			-- 查是否正被某名潜兵握在手里（主客机均同步 inventory.held_grenade，零匿名闭包）
			if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
				for ei = 1, #entries do
					local e = entries[ei]
					local ok_hi, has_inv = pcall(ea.has_component, e.unit, "inventory")
					if ok_hi and has_inv == true then
						local ok_i, ist = pcall(ea.state, e.unit, "inventory")
						if ok_i and type(ist) == "table" and ist.held_grenade == u then
							G.held_owner[u] = e.unit
							return e.unit, false
						end
					end
				end
			end
			-- 严禁未知/非潜兵单兵投掷物走 peer 兜底：彻底杜绝任何无 owner_unit 的敌军/环境/炮台/载具物体误继承房主潜兵体型
			if not is_player_hand_projectile_unit(u) then
				return nil, true
			end
			-- 仅对白名单潜兵单兵投掷物（手雷、战备球、单兵榴弹/C4/单兵火箭）执行主客机 peer 兜底
			local peer = nil
			if type(ea) == "table" and type(ea.owner) == "function" then
				local ok_o, po = pcall(ea.owner, u)
				if ok_o and po ~= nil then peer = po end
			end
			if peer == nil then return nil, false end
			local matches = {}
			for _, e in ipairs(entries) do
				if e.owner ~= nil and e.owner == peer then
					matches[#matches + 1] = e
				end
			end
			if #matches == 0 then return nil, false end
			local is_strat = type(ea) == "table" and type(ea.has_component) == "function"
				and select(2, pcall(ea.has_component, u, "stratagem")) == true
			local best_e, best_d = matches[1], 1e9
			if type(U) == "table" and type(U.world_position) == "function"
				and type(V3) == "table" and type(V3.distance) == "function" then
				local ok_up, up = pcall(U.world_position, u, 0)
				if ok_up and up then
					for _, me in ipairs(matches) do
						local ok_mp, mp = pcall(U.world_position, me.unit, 0)
						if ok_mp and mp then
							local d = V3.distance(up, mp)
							if type(d) == "number" and d < best_d then
								best_d, best_e = d, me
							end
						end
					end
				end
			end
			-- 房主 peer 无 owner_unit 的投射物（如脚本凭空空投的战备球、或客机端炮台打出的同路径榴弹）离房主过远时跳过继承
			if best_e.is_host == true and best_d < 1e8 then
				local max_d = is_strat and 4.5 or 5.5
				if best_d > max_d then
					return nil, is_turret_shared_proj(u)
				end
			end
			-- 潜兵坐在载具/机甲内时发射的导弹不继承体型
			if player_seat_unit(best_e.unit) ~= nil and not is_strat then
				return nil, true
			end
			return best_e.unit, false
		end

		local function throwable_scale(u)
			local rec = G.proj_scale[u]
			local now = now_sec()
			if type(rec) == "table" then
				if type(rec.s) == "number" then return rec.s end
				if rec.permanent == true then return false end
				local age = now - (rec.t or 0)
				if rec.s == false and age < 0.25 then return false end
			end
			if not u or not unit_alive(u) then
				return nil
			end
			-- 客机/回放端识别缩放机甲发射的导弹（gameobject_homing_missile_mech）：按机甲载具缩放继承，1.0× 机甲导弹永久隔离
			if type(G.scaled_vehicles) == "table" and next(G.scaled_vehicles) ~= nil then
				local hid = unit_id_hex16(u)
				local sp = (hid ~= "91142e076e411856") and unit_path_for_scale(u) or nil
				if hid == "91142e076e411856" or sp == "gameobjects/gameobject_homing_missile_mech" then
					local msc = nil
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
						local ok_he, has_e = pcall(ea.has_component, u, "explosive")
						local ow = nil
						if ok_he and has_e == true then
							local ok_es, est = pcall(ea.state, u, "explosive")
							if ok_es and type(est) == "table" then ow = est.owner_unit end
						end
						if ow and unit_alive(ow) then
							local seat_u = player_seat_unit(ow)
							if seat_u and type(G.scaled_vehicles[seat_u]) == "number" then
								msc = G.scaled_vehicles[seat_u]
							end
						end
					end
					if not msc then
						local U = rawget(_G, "Unit")
						if type(U) == "table" and type(U.world_position) == "function" then
							local ok_up, upos = pcall(U.world_position, u, 0)
							if ok_up and upos and type(upos.x) == "number" then
								local best_d2 = 20.25 -- 4.5m
								for vu, vsc in pairs(G.scaled_vehicles) do
									if type(vsc) == "number" and unit_alive(vu) then
										local ok_vp, vpos = pcall(U.world_position, vu, 0)
										if ok_vp and vpos and type(vpos.x) == "number" then
											local dx = upos.x - vpos.x
											local dy = upos.y - vpos.y
											local d2 = dx * dx + dy * dy
											if d2 <= best_d2 then
												best_d2 = d2
												msc = vsc
											end
										end
									end
								end
							end
						end
					end
					if type(msc) == "number" then
						G.proj_scale[u] = { s = msc, t = now, permanent = true, from_scaled_vehicle = true }
						return msc
					else
						G.proj_scale[u] = { s = false, t = now, permanent = true, non_player = true }
						return false
					end
				end
			end
			local owner, permanent = resolve_proj_owner(u)
			if not owner then
				G.proj_scale[u] = { s = false, t = now, permanent = permanent == true }
				return nil
			end
			local s = unit_scale_of(owner)
			if not s then
				G.proj_scale[u] = { s = false, t = now, owner = owner }
				return false
			end
			if type(rec) == "table" then
				rec.s, rec.t, rec.owner = s, now, owner
			else
				G.proj_scale[u] = { s = s, t = now, owner = owner }
			end
			return s
		end
		G._throwable_scale_for_test = throwable_scale

		-- 12-04 实测：雷鸣弹/手雷带物理刚体，根节点 0 不可缩放（会被 PhysX 覆写或死锁），改为缩放直接子节点；
		-- 记录每个直接子节点原始 local_scale，在战备球落地销毁刚体切回根节点 0 缩放时可无损还原、避免二次缩放。
		G.proj_scale_log_n = G.proj_scale_log_n or 0
		local function scale_children(u, v, rec)
			local U = rawget(_G, "Unit")
			local V3 = rawget(_G, "Vector3")
			if type(U) ~= "table" or type(U.num_scene_graph_items) ~= "function"
				or type(U.scene_graph_parent) ~= "function" or type(U.set_local_scale) ~= "function" or not V3 then
				return 0, 0
			end
			local n = tonumber(U.num_scene_graph_items(u)) or 0
			local has_ls = type(U.local_scale) == "function"
			local bases = nil
			if type(rec) == "table" then
				bases = rec.child_bases
				if not bases then
					bases = {}
					rec.child_bases = bases
				end
			end
			local sx, sy, sz = v.x or 1, v.y or 1, v.z or 1
			local hit = 0
			for i = 1, n - 1 do
				if U.scene_graph_parent(u, i) == 0 then
					if bases then
						local b = bases[i]
						if not b then
							local bx, by, bz = 1, 1, 1
							if has_ls then
								local ok_l, ls = pcall(U.local_scale, u, i)
								if ok_l and ls and type(ls.x) == "number" and ls.x == ls.x and ls.x > 1e-4 then
									bx, by, bz = ls.x, ls.y, ls.z
								end
							end
							b = { bx, by, bz }
							bases[i] = b
						end
						U.set_local_scale(u, i, V3(b[1] * sx, b[2] * sy, b[3] * sz))
					else
						U.set_local_scale(u, i, v)
					end
					hit = hit + 1
				end
			end
			return hit, n
		end
		G._scale_children = scale_children
		local function restore_children_scale(u, rec)
			local U = rawget(_G, "Unit")
			local V3 = rawget(_G, "Vector3")
			if type(U) ~= "table" or type(U.num_scene_graph_items) ~= "function"
				or type(U.scene_graph_parent) ~= "function" or type(U.set_local_scale) ~= "function" or not V3 then
				return
			end
			local bases = type(rec) == "table" and rec.child_bases or nil
			if type(bases) == "table" then
				for i, b in pairs(bases) do
					if type(i) == "number" and type(b) == "table" then
						pcall(U.set_local_scale, u, i, V3(b[1] or 1, b[2] or 1, b[3] or 1))
					end
				end
				return
			end
			local n = tonumber(U.num_scene_graph_items(u)) or 0
			local v1 = V3(1, 1, 1)
			for i = 1, n - 1 do
				if U.scene_graph_parent(u, i) == 0 then
					pcall(U.set_local_scale, u, i, v1)
				end
			end
		end
		local function has_live_physx_actor(u)
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.num_actors) == "function" and type(U.actor) == "function" then
				local ok_n, na = pcall(U.num_actors, u)
				if ok_n and type(na) == "number" and na > 0 then
					for i = 0, na - 1 do
						local ok_a, act = pcall(U.actor, u, i)
						if ok_a and act ~= nil then return true end
					end
					return false
				end
			end
			return false
		end
		local function has_physx_actor(u)
			if not u or not unit_alive(u) then return false end
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.num_actors) == "function" then
				local ok_n, na = pcall(U.num_actors, u)
				if ok_n and type(na) == "number" and na > 0 then return true end
			end
			if type(U) == "table" and type(U.get_data) == "function" then
				local ok_p, sp = pcall(U.get_data, u, "settings_path")
				if ok_p and type(sp) == "string" and sp:find("impact_grenade", 1, true) then
					return true
				end
			end
			return false
		end

		-- 读取单位节点 0 当前真实世界缩放（零匿名闭包：用于判断 World.link_unit 是否已继承父骨骼缩放，防止手持物过小或二次放大）
		local function unit_world_scale_x(u)
			local U = rawget(_G, "Unit")
			local M4 = rawget(_G, "Matrix4x4")
			local V3 = rawget(_G, "Vector3")
			if type(U) ~= "table" or type(U.world_pose) ~= "function"
				or type(M4) ~= "table" or type(V3) ~= "table" or type(V3.length) ~= "function" then
				return nil
			end
			local xfn = type(M4.x) == "function" and M4.x or (type(M4.right) == "function" and M4.right or nil)
			if not xfn then return nil end
			local ok_p, pose = pcall(U.world_pose, u, 0)
			if not (ok_p and pose) then return nil end
			local ok_x, xv = pcall(xfn, pose)
			if not (ok_x and xv) then return nil end
			local ok_l, ws = pcall(V3.length, xv)
			if ok_l and type(ws) == "number" and ws == ws and ws > 1e-4 and ws < 100 then
				return ws
			end
			return nil
		end

		-- 统一缩放手持/背负/搬运物件（武器、背包、手持手雷/战备球、腰间手雷、黑匣子）：
		-- 仅当世界实际尺寸与持有者目标体型不一致时补足 local_scale，已通过 link_unit 继承父缩放的绝不二次放大！
		-- 性能优化：外层 pass 单次取 now_sec() 透传，目标未变时 0.5s 内 O(1) 直接跳过 world_pose / local_scale / PhysX 查询。
		local function sync_attached_scale(u, target_s, now_in)
			if not u then return end
			local want_world = clamp(tonumber(target_s) or 1.0, 0.4, 3.0)
			local chk_tbl = G.attached_check
			if type(chk_tbl) ~= "table" then
				chk_tbl = setmetatable({}, { __mode = "k" })
				G.attached_check = chk_tbl
			end
			local now = now_in or now_sec()
			local ck = chk_tbl[u]
			if type(ck) == "table" and math.abs((ck.s or 1.0) - want_world) <= 0.015 and (now - (ck.t or -10)) < 0.5 then
				return
			end
			if not unit_alive(u) then return end
			local U = rawget(_G, "Unit")
			local V3 = rawget(_G, "Vector3")
			if type(U) ~= "table" or type(U.set_local_scale) ~= "function" or not V3 then return end
			local cur_ls = 1.0
			if type(U.local_scale) == "function" then
				local ok_l, ls = pcall(U.local_scale, u, 0)
				if ok_l and ls and type(ls.x) == "number" and ls.x == ls.x and ls.x > 1e-4 then
					cur_ls = ls.x
				end
			end
			local cur_ws = unit_world_scale_x(u)
			if not cur_ws then
				-- 无法读取 world_pose 时，仅在需要还原（target_s == 1.0 且曾修改过）时复位
				if math.abs(want_world - 1.0) <= 0.03 and G.attached_scaled[u] then
					if has_live_physx_actor(u) then
						pcall(scale_children, u, V3(1, 1, 1))
					else
						pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
					end
					G.attached_scaled[u] = nil
				end
				if type(ck) == "table" then ck.s, ck.t = want_world, now else chk_tbl[u] = { s = want_world, t = now } end
				return
			end
			local parent_sc = cur_ws / cur_ls
			if parent_sc ~= parent_sc or parent_sc <= 1e-4 then parent_sc = 1.0 end
			local want_ls = clamp(want_world / parent_sc, 0.25, 4.0)
			if math.abs(want_ls - 1.0) <= 0.03 then
				if math.abs(cur_ls - 1.0) > 0.03 or G.attached_scaled[u] then
					if has_live_physx_actor(u) then
						pcall(scale_children, u, V3(1, 1, 1))
					else
						pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
					end
					G.attached_scaled[u] = nil
				end
				if type(ck) == "table" then ck.s, ck.t = want_world, now else chk_tbl[u] = { s = want_world, t = now } end
				return
			end
			if math.abs(cur_ls - want_ls) > 0.03 then
				local v = V3(want_ls, want_ls, want_ls)
				if has_live_physx_actor(u) then
					local prev_sc = G.attached_scaled[u]
					if type(prev_sc) ~= "number" or math.abs(prev_sc - want_ls) > 0.03 then
						pcall(scale_children, u, v)
						G.attached_scaled[u] = want_ls
					end
				else
					pcall(U.set_local_scale, u, 0, v)
					G.attached_scaled[u] = want_ls
				end
			end
			if type(ck) == "table" then ck.s, ck.t = want_world, now else chk_tbl[u] = { s = want_world, t = now } end
		end

		local function can_visual_scale_now()
			return (not is_off() or is_replaying()) and (next(G.scaled_units) ~= nil or next(G.scaled_vehicles) ~= nil or next(G.scaled_stratagems) ~= nil)
		end

		local function scale_projectile_unit(u, is_throwable)
			if not unit_alive(u) then return end
			local s = throwable_scale(u)
			local rec = G.proj_scale[u]
			if not (type(s) == "number" and type(rec) == "table") then return end
			-- 已落地展开并切换为根节点 0 缩放的战备球由 StratagemComponent.update_slaves 接管，不再覆写
			if rec.mode == "strat_root" then return end
			-- 仍在手里握着的手雷/战备球由 InventoryComponent 的 sync_attached_scale 管理，绝不提前打 done 标记！
			if G.held_in_hand[u] then
				rec.in_hand = true
				rec.done = false
				return
			end
			if rec.in_hand then
				rec.in_hand = false
				rec.done = false
				rec.mode = nil
				rec.verify = 0
				rec.child_bases = nil
			end
			if rec.done then return end
			local V3 = rawget(_G, "Vector3")
			if not V3 then return end
			local v = V3(s, s, s)
			-- 严禁对带动态 PhysX 刚体的抛射物缩放根节点 0，防 Stingray/PhysX 死锁卡死！
			if has_physx_actor(u) then
				local ok_c, hit = pcall(scale_children, u, v, rec)
				rec.mode = "child_actor"
				rec.verify = (rec.verify or 0) + 1
				if ok_c and (hit or 0) > 0 and rec.verify >= 2 then
					rec.done = true
				elseif rec.verify >= 3 then
					rec.done = true
				end
				return
			end
			-- ThrowableComponent 从端（无刚体）与主端保持 100% 一致：优先缩直接子节点并复位节点 0，仅无子节点时缩节点 0
			if is_throwable then
				local ok_c, hit = pcall(scale_children, u, v, rec)
				if ok_c and (hit or 0) > 0 then
					pcall(Unit.set_local_scale, u, 0, V3(1, 1, 1))
					rec.mode = "child_sym"
					rec.verify = (rec.verify or 0) + 1
					if rec.verify >= 2 then rec.done = true end
					return
				end
			end
			local mode = rec.mode
			if mode == nil then
				pcall(Unit.set_local_scale, u, 0, v)
				rec.mode = "try"
			elseif mode == "try" then
				local ok_r, cur = pcall(Unit.local_scale, u, 0)
				local root_ok = ok_r and cur and math.abs(cur.x - s) < 0.02
				if root_ok then
					rec.mode = "root"
				else
					rec.mode = "child"
					pcall(Unit.set_local_scale, u, 0, V3(1, 1, 1))
					pcall(scale_children, u, v, rec)
				end
				rec.done = true
			end
		end

		-- 战备球落地展开状态（m_beacon / m_metal_shell）与光柱（beam / beam_red / beam_yellow）统一跟随投掷者体型：
		-- 球落地触发 on_activate_* 后，单元 Flow 图会销毁动态刚体 g_grenade 并播放展开动画/显示光柱（动画会覆写子节点 local_scale）；
		-- 此时刚体已销毁（客机从端从未创建过刚体），无损还原直接子节点并改缩根节点 0 即可让展开模型与光柱在主端/客机/回放中同步按体型缩放。
		local function sync_deployed_stratagem_scales(contexts)
			if not can_visual_scale_now() or type(contexts) ~= "table" or next(contexts) == nil then return end
			local U = rawget(_G, "Unit")
			local V3 = rawget(_G, "Vector3")
			if type(U) ~= "table" or type(U.set_local_scale) ~= "function" or not V3 then return end
			local has_ls = type(U.local_scale) == "function"
			local now = now_sec()
			for u, ctx in pairs(contexts) do
				local rec0 = G.proj_scale[u]
				if type(rec0) == "table" and rec0.permanent == true then
					-- 非潜兵物体永久跳过
				elseif type(rec0) == "table" and rec0.mode == "strat_root" and rec0.root_chk_t and (now - rec0.root_chk_t) < 0.5 then
					-- 已完成根节点缩放且在 0.5s 节流窗内直接跳过
				elseif unit_alive(u) and not G.held_in_hand[u] then
					local s = throwable_scale(u)
					local rec = G.proj_scale[u]
					if type(s) == "number" and type(rec) == "table" then
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" and st.has_been_enabled == true then
							if rec.mode == "strat_root" or not has_live_physx_actor(u) then
								if rec.mode ~= "strat_root" then
									restore_children_scale(u, rec)
									rec.mode = "strat_root"
									rec.done = true
								end
								local need_set = true
								if has_ls then
									local ok_l, cur = pcall(U.local_scale, u, 0)
									if ok_l and cur and type(cur.x) == "number"
										and math.abs(cur.x - s) <= 0.02
										and math.abs((cur.y or cur.x) - s) <= 0.02
										and math.abs((cur.z or cur.x) - s) <= 0.02 then
										need_set = false
									end
								end
								if need_set then
									pcall(U.set_local_scale, u, 0, V3(s, s, s))
								else
									rec.root_chk_t = now
								end
							else
								-- 极少数首帧刚体尚未销毁前先维持子节点缩放，待 Flow destroy_actor 完成后自动切入 strat_root
								pcall(scale_children, u, V3(s, s, s), rec)
							end
						end
					end
				end
			end
		end

		if type(sc) == "table" and type(sc.update_slaves) == "function" then
			if not rawget(sc, "_hb_cmod_strat_sc") then
				if type(sc.setup_slave) == "function" then
					local orig_sss = sc.setup_slave
					sc.setup_slave = function(self, unit, ctx, data, ...)
						local r1, r2, r3 = orig_sss(self, unit, ctx, data, ...)
						if can_visual_scale_now() and unit then
							pcall(throwable_scale, unit)
						end
						return r1, r2, r3
					end
				end
				local orig_sus = sc.update_slaves
				sc.update_slaves = function(self, contexts, dt, a1)
					local r1, r2, r3 = orig_sus(self, contexts, dt, a1)
					if can_visual_scale_now() and type(contexts) == "table" then
						pcall(sync_deployed_stratagem_scales, contexts)
					end
					return r1, r2, r3
				end
				sc._hb_cmod_strat_sc = true
			end
		else
			all_done = false
		end

		local function scale_throwables(contexts, is_throwable)
			if not can_visual_scale_now() or type(contexts) ~= "table" or next(contexts) == nil then return end
			local ps = G.proj_scale
			local hih = G.held_in_hand
			for u, _ in pairs(contexts) do
				local rec = ps[u]
				if type(rec) == "table" and ((rec.permanent == true and type(rec.s) ~= "number") or (rec.done == true and not hih[u])) then
					-- 已完成或永久排除（s=false）的投射物 O(1) 零开销跳过；缩放炮台/机甲弹（s=number）照常缩到 done
				else
					scale_projectile_unit(u, is_throwable)
				end
			end
		end
		local thc = rawget(_G, "ThrowableComponent")
		if type(thc) == "table" and type(thc.update_slaves) == "function" and type(thc.update_masters) == "function" then
			if not rawget(thc, "_hb_cmod_tsc") then
				local orig_tus = thc.update_slaves
				thc.update_slaves = function(self, contexts, dt, a1)
					orig_tus(self, contexts, dt, a1)
					if can_visual_scale_now() then
						pcall(scale_throwables, contexts, true)
					end
				end
				local orig_tum = thc.update_masters
				thc.update_masters = function(self, contexts, dt, a1)
					orig_tum(self, contexts, dt, a1)
					if can_visual_scale_now() then
						pcall(scale_throwables, contexts, true)
					end
				end
				thc._hb_cmod_tsc = true
			end
		else
			all_done = false
		end

		-- 7.6b 扔出去 / 打出去的距离跟体型（12-04 用户：「射出去的位置没有变远,所以更容易打到自己…整个都跟随身体大小」）
		--   原版出手速度 = sqrt(18 × 距离)，距离乘体型 = 速度乘根号体型。雷鸣、手雷、战备球、敌人扔的弹都走这里。
		if type(thc) == "table" and type(thc.command_master) == "function" then
			if not rawget(thc, "_hb_cmod_tthrow") then
				local orig_tcm = thc.command_master
				thc.command_master = function(self, unit, ctx, msg, data, ...)
					if msg == "thrown" and unit then
						-- 脱手瞬间释放手持态并复位 done：确保创建动态 PhysX 刚体后立刻切到子节点缩放，不会扔出去变小！
						G.held_in_hand[unit] = nil
						local rec = G.proj_scale[unit]
						if type(rec) == "table" then
							rec.in_hand = false
							rec.done = false
							rec.mode = nil
							rec.verify = 0
							rec.child_bases = nil
						end
						if G.attached_scaled[unit] then
							pcall(Unit.set_local_scale, unit, 0, Vector3(1, 1, 1))
							G.attached_scaled[unit] = nil
						end
					end
					local r1, r2, r3 = orig_tcm(self, unit, ctx, msg, data, ...)
					if msg == "thrown" and type(data) == "table" and not is_off()
						and (next(G.scaled_units) ~= nil or next(G.scaled_stratagems) ~= nil or next(G.scaled_vehicles) ~= nil) then
						local ok_t, err_t = pcall(function()
							local s = throwable_scale(unit)
							if not s then return end
							-- 刚体创建完立刻执行一次子节点缩放，消除脱手首帧变小闪烁
							pcall(scale_projectile_unit, unit, true)
							local info = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.throwable_info or nil
							if type(info) ~= "table" or not info.actor_name then return end
							local a = Unit.actor(unit, info.actor_name)
							if not a then return end
							-- 照原版公式重算一遍，只是距离乘体型（防零向量 / NaN / Inf 速度导致 PhysX 卡死）
							local sc = math.max(0.4, math.min(3.0, tonumber(s) or 1.0))
							local dmin = tonumber(info.throw_distance_min) or 0
							local dmax = tonumber(info.throw_distance_max) or dmin
							local dist = math.max(0, math.min(200, (dmin + (tonumber(data.power) or 0) * (dmax - dmin)) * sc))
							local raw_dir = data.direction and Vector3Aux.unbox(data.direction) or nil
							if not raw_dir then return end
							local dlen = Vector3.length(raw_dir)
							if type(dlen) ~= "number" or dlen ~= dlen or dlen < 1e-4 then return end
							local spd = math.sqrt(dist * 18)
							if spd ~= spd or spd >= math.huge then return end
							local dir = Vector3.normalize(raw_dir)
							-- 2026-12-06/14 修复放大体型发射器（雷鸣/单兵榴弹发射器/A/GL-8 榴弹炮台）首帧与自身放大碰撞体穿模弹飞或 PhysX 卡死：
							-- 出膛前 0.22s 改用 explosive_ground_only（仅撞地面不撞自身角色/炮台碰撞体），到点后原版自动切回 end_filter ("explosive")
							local rec_p = G.proj_scale[unit]
							if sc > 1.03 and type(rec_p) == "table" and (rec_p.from_launcher or rec_p.from_scaled_turret)
								and type(info.collision_filter_change_info) == "table"
								and type(Actor) == "table" and type(Actor.set_collision_filter) == "function" then
								pcall(Actor.set_collision_filter, a, "explosive_ground_only")
								if type(ctx.state) == "table" then
									local cur_t = tonumber(ctx.state.collision_filter_change_timer) or 0
									ctx.state.collision_filter_change_timer = math.max(cur_t, 0.22)
								end
							end
							if not (type(Actor.is_kinematic) == "function" and Actor.is_kinematic(a)) then
								Actor.set_velocity(a, spd * dir)
							end
						end)
						if not ok_t then log("throw scale err: " .. tostring(err_t)) end
					end
					return r1, r2, r3
				end
				thc._hb_cmod_tthrow = true
			end
		end

		-- 7.6c 非 ThrowableComponent 的发射/爆炸物视觉缩放（追踪火箭 HomingComponent + C4/地雷 ExplosiveComponent）
		if type(exc) == "table" and type(exc.update_slaves) == "function" and not rawget(exc, "_hb_cmod_esc") then
			local function scale_explosives_pass(contexts)
				if next(contexts) == nil then return end
				local ps = G.proj_scale
				local hih = G.held_in_hand
				local ea = rawget(_G, "EntityAux")
				local has_c = type(ea) == "table" and type(ea.has_component) == "function" and ea.has_component or nil
				for u, _ in pairs(contexts) do
					local rec = ps[u]
					if type(rec) == "table" and ((rec.permanent == true and type(rec.s) ~= "number") or (rec.done == true and not hih[u])) then
						-- 已完成或永久排除（s=false 敌军手雷/地雷/1.0x炮台弹/空袭弹）O(1) 跳过，避免每帧调 has_component
					else
						local is_th = false
						if has_c and unit_alive(u) then
							local ok_th, yes_th = pcall(has_c, u, "throwable")
							is_th = (ok_th and yes_th == true)
						end
						if not is_th then
							scale_projectile_unit(u, false)
						end
					end
				end
			end
			local orig_eus = exc.update_slaves
			exc.update_slaves = function(self, contexts, dt, a1)
				orig_eus(self, contexts, dt, a1)
				if can_visual_scale_now() and type(contexts) == "table" and next(contexts) ~= nil then
					pcall(scale_explosives_pass, contexts)
				end
			end
			exc._hb_cmod_esc = true
		end

		-- 7.6d 手持/背负/搬运物件统一缩放（武器、背包、手持手雷/战备球、腰间手雷、任务搬运物；主客机与回放完全一致）
		local eqc = rawget(_G, "EquipmentComponent")
		if type(eqc) == "table" and type(eqc.update_slaves) == "function" and not rawget(eqc, "_hb_cmod_eqsc") then
			local function scale_equipment_pass(contexts)
				if next(contexts) == nil then return end
				local now = now_sec()
				local att_sc = G.attached_scaled
				for u, ctx in pairs(contexts) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local w = st.wielder
						local s = w and G.scaled_units[w] or nil
						if type(s) == "number" and math.abs(s - 1.0) > 0.03 then
							sync_attached_scale(u, s, now)
						elseif att_sc[u] then
							sync_attached_scale(u, 1.0, now)
						end
					end
				end
			end
			local orig_equs = eqc.update_slaves
			eqc.update_slaves = function(self, contexts, dt, a1)
				orig_equs(self, contexts, dt, a1)
				if (can_visual_scale_now() or next(G.attached_scaled) ~= nil) and type(contexts) == "table" and next(contexts) ~= nil then
					pcall(scale_equipment_pass, contexts)
				end
			end
			eqc._hb_cmod_eqsc = true
		end

		local invc_s = rawget(_G, "InventoryComponent")
		if type(invc_s) == "table" and type(invc_s.update_slaves) == "function" and not rawget(invc_s, "_hb_cmod_invsc") then
			local function scale_inventory_pass(contexts)
				local now = now_sec()
				local att_sc = G.attached_scaled
				local hih = G.held_in_hand
				for u, ctx in pairs(contexts) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local s = unit_scale_of(u)
						local hg = st.held_grenade
						if hg and not st.grenade_thrown and unit_alive(hg) then
							-- 主客机同步记录手持归属（解决战备球无 owner_unit 同步的根本问题）
							G.held_owner[hg] = u
							hih[hg] = true
							if s then
								sync_attached_scale(hg, s, now)
							elseif att_sc[hg] then
								sync_attached_scale(hg, 1.0, now)
							end
						end
						local gs = st.grenades
						if type(gs) == "table" then
							for gi = 1, #gs do
								local gu = gs[gi]
								if gu then
									if s then
										sync_attached_scale(gu, s, now)
									elseif att_sc[gu] then
										sync_attached_scale(gu, 1.0, now)
									end
								end
							end
						end
					end
				end
				-- 清理已脱离手部的 held_in_hand 标记（兼容客机端 held_grenade 置空时的脱手瞬间）
				if next(hih) ~= nil then
					for hu in pairs(hih) do
						local still = false
						if unit_alive(hu) then
							local ow = G.held_owner[hu]
							local ctx = ow and contexts[ow] or nil
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" and st.held_grenade == hu and not st.grenade_thrown then
								still = true
							end
						end
						if not still then
							hih[hu] = nil
							local rec = G.proj_scale[hu]
							if type(rec) == "table" and rec.mode ~= "strat_root" then
								rec.in_hand = false
								rec.done = false
								rec.mode = nil
								rec.verify = 0
								rec.child_bases = nil
							end
						end
					end
				end
			end
			local orig_ius = invc_s.update_slaves
			invc_s.update_slaves = function(self, contexts, dt, a1)
				orig_ius(self, contexts, dt, a1)
				if type(contexts) == "table" and (can_visual_scale_now() or next(G.attached_scaled) ~= nil or next(G.held_in_hand) ~= nil) then
					pcall(scale_inventory_pass, contexts)
				end
			end
			invc_s._hb_cmod_invsc = true
		end

		local oco = rawget(_G, "ObjectiveCarryObjectComponent")
		if type(oco) == "table" and type(oco.update_slaves) == "function" and not rawget(oco, "_hb_cmod_ocosc") then
			local function scale_carry_pass(contexts)
				if next(contexts) == nil then return end
				local now = now_sec()
				local att_sc = G.attached_scaled
				for u, ctx in pairs(contexts) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local car = st.carrier
						local linked = car and (tonumber(st.attach_timer) or 0) <= 0 and unit_alive(car)
						local s = linked and unit_scale_of(car) or nil
						if s then
							sync_attached_scale(u, s, now)
						elseif att_sc[u] then
							sync_attached_scale(u, 1.0, now)
						end
					end
				end
			end
			local orig_ocus = oco.update_slaves
			oco.update_slaves = function(self, contexts, dt, a1)
				orig_ocus(self, contexts, dt, a1)
				if (can_visual_scale_now() or next(G.attached_scaled) ~= nil) and type(contexts) == "table" and next(contexts) ~= nil then
					pcall(scale_carry_pass, contexts)
				end
			end
			oco._hb_cmod_ocosc = true
		end

		-- 火箭这类追踪弹：速度、加速度、飞行高度、找目标半径、引爆距离都乘体型（时间不变，整条弹道按比例放大）
		local HOMING_KEYS = { "max_velocity", "acceleration", "deceleration", "height_velocity", "height_above_ground",
			"target_downward_acceleration", "no_target_downward_acceleration", "check_for_targets_radius",
			"explosive_trigger_distance", "start_velocity", "start_velocity_random_amount" }
		local hmc = rawget(_G, "HomingComponent")
		if type(hmc) == "table" and type(hmc.update_masters) == "function" and type(hmc.command_master) == "function" then
			if not rawget(hmc, "_hb_cmod_hsc") then
				local function homing_pre_pass(contexts)
					local do_scale = (not is_off()) and (next(G.scaled_units) ~= nil or next(G.scaled_vehicles) ~= nil or next(G.scaled_stratagems) ~= nil)
					local U = rawget(_G, "Unit")
					for u, ctx in pairs(contexts) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" and type(st.homing_info) == "table" then
							if do_scale and not st._hb_hscaled then
								local s = throwable_scale(u)
								st._hb_hscaled = s or false
								if s then
									local c = {}
									for k, v in pairs(st.homing_info) do c[k] = v end
									for hi = 1, #HOMING_KEYS do
										local hk = HOMING_KEYS[hi]
										if type(c[hk]) == "number" then c[hk] = c[hk] * s end
									end
									st.homing_info = c
								end
							end
							-- 纵深防崩：原版 HomingComponent.update_masters 在 rotate_with_velocity=false 时会把方向 z 归零后
							-- 调 Quaternion.look(dir)，若 velocity 水平分量为 0 或 position 与 target_unit 水平完全重合，
							-- 会传入 Vector3(0,0,0) 触发 Stingray C++ 断言闪退（如 better_gear 轨道激光追平目标后清零速度）。
							if not st.homing_info.rotate_with_velocity then
								local v = st.velocity
								if type(v) == "table" then
									local vx, vy = v.x or 0, v.y or 0
									if vx ~= vx or vy ~= vy or (vx * vx + vy * vy) < 1e-4 then
										v.x = 0.02
										v.y = 0
									end
								end
								local tu = st.target_unit
								local pos = st.position
								if tu ~= nil and type(pos) == "table" and type(U) == "table"
									and type(U.alive) == "function" and U.alive(tu)
									and type(U.world_position) == "function" then
									local ok_tp, tpos = pcall(U.world_position, tu, 0)
									if ok_tp and tpos then
										local dx = (tpos.x or 0) - (pos.x or 0)
										local dy = (tpos.y or 0) - (pos.y or 0)
										if (dx * dx + dy * dy) < 4e-4 then
											pos.x = (pos.x or 0) - 0.03
										end
									end
								end
							end
						end
					end
				end
				local orig_hum = hmc.update_masters
				hmc.update_masters = function(self, contexts, dt, a1)
					if type(contexts) == "table" and next(contexts) ~= nil and not is_replaying() then
						pcall(homing_pre_pass, contexts)
					end
					return orig_hum(self, contexts, dt, a1)
				end
				if type(hmc.update_slaves) == "function" then
					local orig_hus = hmc.update_slaves
					hmc.update_slaves = function(self, contexts, dt, a1)
						orig_hus(self, contexts, dt, a1)
						if can_visual_scale_now() and type(contexts) == "table" and next(contexts) ~= nil then
							pcall(scale_throwables, contexts, false)
						end
					end
				end
				local orig_hcm = hmc.command_master
				hmc.command_master = function(self, unit, ctx, msg, data, ...)
					if msg == "set_velocity" and type(data) == "table" and not is_off() and (next(G.scaled_units) ~= nil or next(G.scaled_vehicles) ~= nil or next(G.scaled_stratagems) ~= nil) then
						local ok_v, nd = pcall(function()
							local s = throwable_scale(unit)
							if not s then return nil end
							return Vector3Aux.box({ x = 0, y = 0, z = 0 }, Vector3Aux.unbox(data) * s)
						end)
						if ok_v and nd then data = nd end
					end
					return orig_hcm(self, unit, ctx, msg, data, ...)
				end
				hmc._hb_cmod_hsc = true
			end
		else
			all_done = false
		end

		-- 7.7 武器整体跟体型（2026-12-04 用户：「模型变大了,所有的武器战备都变大…只要最后伤害不变即可」）
		--   出枪位置（射线 / 火焰 / 激光 / 电弧起点）、激光枪 / 喷火器射程、电弧枪够得着的距离和跳链距离、
		--   激光粗细、爆炸范围（含爆炸特效大小）都按拿枪人 / 扔弹人的体型乘；伤害数值一律不动。
		--   射线回调是物理引擎下一步才调，所以射程这类字段直接常驻改在 state 上（记原值，体型回 1 倍再放回）。
		-- 2026-12-10 性能：零匿名闭包 + 武器组件按单位 0.25s 节流缓存，消除 4~10 人联机开巨人每帧数十次闭包分配与重算！
		local function wielder_of(u)
			if not u or not unit_alive(u) then return nil end
			local ea = rawget(_G, "EntityAux")
			if type(ea) ~= "table" or type(ea.has_component) ~= "function" or type(ea.state) ~= "function" then
				return u
			end
			local ok_h, has_eq = pcall(ea.has_component, u, "equipment")
			if ok_h and has_eq == true then
				local ok_s, st = pcall(ea.state, u, "equipment")
				if ok_s and type(st) == "table" then
					return st.wielder
				end
			end
			-- 挂接在缩放载具上的炮塔（StationaryWeaponComponent）：返回父载具 unit（绝不跟炮手体型变，只跟载具体型走）
			local ok_sw, has_sw = pcall(ea.has_component, u, "stationary_weapon")
			if ok_sw and has_sw == true then
				local ok_s2, swst = pcall(ea.state, u, "stationary_weapon")
				if ok_s2 and type(swst) == "table" and swst.attached_to_unit and unit_alive(swst.attached_to_unit) then
					return swst.attached_to_unit, true
				end
			end
			return u
		end
		G.hb_instigator_scale = function(u)
			if not u or (is_off() and not is_replaying()) then return nil end
			if next(G.scaled_units) == nil and next(G.scaled_vehicles) == nil and next(G.scaled_stratagems) == nil then return nil end
			if is_non_player_projectile_unit(u) then return nil end
			local s = unit_scale_of(u)
			if s then return s end
			s = throwable_scale(u)
			if s then return s end
			local w = wielder_of(u)
			return (w and w ~= u) and unit_scale_of(w) or nil
		end
		G.wsc = G.wsc or setmetatable({}, { __mode = "k" })
		local WI_RANGE_KEYS = { "min_range", "max_range", "range_increase_per_second", "range" }
		local function unwrap_weapon_info(wi)
			if type(wi) ~= "table" or type(wi._hb_wsc_s) ~= "number" or wi._hb_wsc_s <= 0 then
				return wi
			end
			local ps = wi._hb_wsc_s
			local u = {}
			for k, v in pairs(wi) do
				if k ~= "_hb_wsc_s" and k ~= "_hb_wsc_base" and k ~= "_hb_wsc_orig_flame" and k ~= "_hb_wsc_orig_flame_close" then
					u[k] = v
				end
			end
			for i = 1, #WI_RANGE_KEYS do
				local k = WI_RANGE_KEYS[i]
				if type(u[k]) == "number" then u[k] = u[k] / ps end
			end
			if wi._hb_wsc_orig_flame ~= nil then
				u.flame_effect_name = wi._hb_wsc_orig_flame
			end
			if wi._hb_wsc_orig_flame_close ~= nil then
				u.flame_effect_close_name = wi._hb_wsc_orig_flame_close
			end
			local ae = u.area_effect
			if type(ae) == "table" and type(ae._hb_wsc_s) == "number" and ae._hb_wsc_s > 0 then
				local aps = ae._hb_wsc_s
				local uae = {}
				for ak, av in pairs(ae) do
					if ak ~= "_hb_wsc_s" and ak ~= "_hb_wsc_base" then uae[ak] = av end
				end
				if type(uae.spawn_offset) == "number" then uae.spawn_offset = uae.spawn_offset / aps end
				if type(uae.spawn_max_distance_sqd) == "number" then uae.spawn_max_distance_sqd = uae.spawn_max_distance_sqd / (aps * aps) end
				u.area_effect = uae
			end
			return u
		end
		local function scale_value(f, base, s, u, parent_veh, is_linked_turret)
			if f == "ray_source_offset" then
				local V3A = rawget(_G, "Vector3Aux")
				if type(base) ~= "table" or type(V3A) ~= "table" then return nil end
				-- 只放大水平方向（往前 / 往旁边），高度保持原版：游戏里枪是水平打的，
				-- 12-04 第一版连高度一起放大，2.2 倍的人从 3 米多高水平开枪，激光从地上的虫子头顶飞过去；
				-- 对 World.link_unit 挂在缩放载具车顶/车侧的炮塔，其根节点世界高度已被载具放大 sc 倍，需反补 Z 高度回到原版射击高度
				local ok_u, o = pcall(V3A.unbox, base)
				if not (ok_u and o) then return nil end
				local oz = o.z
				if is_linked_turret and u and parent_veh and unit_alive(u) and unit_alive(parent_veh) then
					local U = rawget(_G, "Unit")
					if type(U) == "table" and type(U.world_position) == "function" then
						local ok_tp, tpos = pcall(U.world_position, u, 0)
						local ok_vp, vpos = pcall(U.world_position, parent_veh, 0)
						if ok_tp and ok_vp and tpos and vpos and type(tpos.z) == "number" and type(vpos.z) == "number" then
							local rel_z = tpos.z - vpos.z
							if rel_z > 0.1 then
								local dz = rel_z * (1.0 - 1.0 / s)
								if o.z < 0 then
									-- 原版自带负高度偏移的机甲武装（如 EXO-48/EXO-51 o.z=-1.5）：缩小时允许补偿到接近 0，
									-- 避免 0.4× 迷你机甲射线起点跌破地面；同时 get_random_spread 仍还原原版 o.z 保持原版弹道俯仰。
									local min_dz = (o.z < -1.5) and -1.5 or o.z
									if dz < min_dz then dz = min_dz end
								else
									if dz < -0.6 then dz = -0.6 end
								end
								oz = o.z - dz
							end
						end
					end
				end
				local sx, sy = o.x * s, o.y * s
				local ok_b, b = pcall(V3A.box, { x = 0, y = 0, z = 0 }, Vector3(sx, sy, oz))
				if ok_b and b then
					return b, sx, sy, oz, o.z
				end
				return nil
			elseif f == "weapon_info" then
				if type(base) ~= "table" then return nil end
				base = unwrap_weapon_info(base)
				-- 喷火/毒喷/维修枪按体型等比例双向缩放；同时对喷火/毒喷同步切换短/长喷流特效并缩放地面火滩落点距离
				local c = {}
				for k, v in pairs(base) do c[k] = v end
				for wi = 1, #WI_RANGE_KEYS do
					local k = WI_RANGE_KEYS[wi]
					if type(c[k]) == "number" then c[k] = c[k] * s end
				end
				c._hb_wsc_s = s
				c._hb_wsc_base = base
				c._hb_wsc_orig_flame = base.flame_effect_name
				c._hb_wsc_orig_flame_close = base.flame_effect_close_name
				-- 严禁把 flame_effect_name 换成 flame_effect_close_name（*_close 是原版贴墙 <2m 隐藏喷柱的特效）；
				-- 喷流长度交由 WeaponUtility.shoot_flame_callback 传给 World.move_particles 的第 5 参数 scale=Vector3(s,s,s) 缩放发射器矩阵；
				-- 仅在 s < 1 且 min_range < 2 时屏蔽原版硬编码的 <2m 切 *_close 分支防点射/极小体型吞喷柱。
				if s < 1.0 and type(c.min_range) == "number" and c.min_range < 2.0 and c.flame_effect_close_name ~= nil then
					c.flame_effect_close_name = nil
				end
				if type(base.area_effect) == "table" then
					local ae = {}
					for ak, av in pairs(base.area_effect) do ae[ak] = av end
					if type(ae.spawn_offset) == "number" then ae.spawn_offset = ae.spawn_offset * s end
					if type(ae.spawn_max_distance_sqd) == "number" then ae.spawn_max_distance_sqd = ae.spawn_max_distance_sqd * s * s end
					ae._hb_wsc_s = s
					ae._hb_wsc_base = base.area_effect
					c.area_effect = ae
				end
				return c
			end
			return (type(base) == "number") and base * s or nil
		end
		local function apply_weapon_scale(st, s, fields, u, parent_veh, is_linked_turret)
			local rec = G.wsc[st]
			if not s and not rec then return end
			if not rec then rec = {}; G.wsc[st] = rec end
			for fi = 1, #fields do
				local f = fields[fi]
				local cur = st[f]
				if cur ~= nil then
					local r = rec[f]
					-- 游戏自己重设过这个字段（换枪、重载设置），或第三方 mod 浅拷贝了已缩放的 weapon_info（如 better_perks）：
					-- 若带 _hb_wsc_s 标记先剥离旧倍率再记为原值，杜绝 0.4*0.4=0.16 或 2.5*2.5=6.25 双重缩放
					if not r or cur ~= r.scaled then
						local clean = (f == "weapon_info") and unwrap_weapon_info(cur) or cur
						r = { base = clean }
						rec[f] = r
					end
					if s then
						if r.s ~= s then
							local scv, sx, sy, sz, bz = scale_value(f, r.base, s, u, parent_veh, is_linked_turret)
							r.scaled = scv
							r.s = s
							if f == "ray_source_offset" and scv ~= nil
								and type(sz) == "number" and type(bz) == "number"
								and math.abs(sz - bz) > 1e-4 then
								r.rso_fix = true
								r.sx = sx
								r.sy = sy
								r.sz = sz
								r.bz = bz
							else
								r.rso_fix = false
							end
						end
						if r.scaled ~= nil then st[f] = r.scaled end
					else
						st[f] = r.base
						rec[f] = nil
					end
				end
			end
			if not s then G.wsc[st] = nil end
		end
		local function wrap_weapon_comp(name, flag, fields)
			local c = rawget(_G, name)
			if type(c) ~= "table" then return false end
			if rawget(c, flag) then return true end
			local function pre(contexts)
				if next(contexts) == nil then return end
				local off = is_off() and not is_replaying()
				local now = now_sec()
				local wsc_tbl = G.wsc
				for u, ctx in pairs(contexts) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local rec = wsc_tbl[st]
						local fast_ok = false
						if not off and type(rec) == "table" and rec._chk_t and (now - rec._chk_t) < 0.25 then
							-- 0.25s 节流窗内校验所有受控字段未被游戏/天赋 mod 覆写且持有者/载具缩放未变（零延迟）
							local all_same = true
							local any_checked = false
							for fi = 1, #fields do
								local f = fields[fi]
								local cur = st[f]
								if cur ~= nil then
									local rf = rec[f]
									if not rf or cur ~= rf.scaled then all_same = false; break end
									any_checked = true
								end
							end
							if all_same and any_checked then
								local rw = rec._w
								local cur_s = rw and unit_scale_of(rw) or nil
								if cur_s == rec._sc then
									fast_ok = true
								end
							end
						end
						if not fast_ok then
							local s, w, is_lt = nil, nil, false
							if not off then
								w, is_lt = wielder_of(u)
								s = w and unit_scale_of(w) or nil
							end
							apply_weapon_scale(st, s, fields, u, w, is_lt)
							local rec2 = wsc_tbl[st]
							if type(rec2) == "table" then
								rec2._chk_t = now
								rec2._w = w
								rec2._sc = s
							end
						end
					end
				end
			end
			for _, fn in ipairs({ "update_masters", "update_slaves" }) do
				local orig = c[fn]
				if type(orig) == "function" then
					local is_beam_s = (name == "BeamweaponComponent" and fn == "update_slaves")
					local check_rso = (name == "FirearmComponent" or name == "BeamweaponComponent")
					c[fn] = function(self, contexts, dt, a1)
						local has_beam_pitch = false
						if type(contexts) == "table" and next(contexts) ~= nil
							and (next(G.scaled_units) ~= nil or next(G.scaled_vehicles) ~= nil or next(G.wsc) ~= nil) then
							local ok, err = pcall(pre, contexts)
							if not ok then log("weapon scale err " .. name .. ": " .. tostring(err)) end
							if is_beam_s then
								local pmap = G._beam_pitch_map
								if type(pmap) ~= "table" then pmap = {}; G._beam_pitch_map = pmap else
									for k in pairs(pmap) do pmap[k] = nil end
								end
								for _, ctx in pairs(contexts) do
									local st = type(ctx) == "table" and ctx.state or nil
									local rec = st and G.wsc[st] or nil
									local rr = rec and rec.range or nil
									if rr and type(rr.s) == "number" and rr.s < 1.0 and type(rr.scaled) == "number" and type(rr.base) == "number" then
										pmap[rr.scaled] = rr.base
										has_beam_pitch = true
									end
								end
							end
							if check_rso and next(G.scaled_vehicles) ~= nil and next(G.wsc) ~= nil then
								local rlist = G._turret_rso_list
								if type(rlist) ~= "table" then rlist = {}; G._turret_rso_list = rlist end
								local rn = 0
								for _, ctx in pairs(contexts) do
									local st = type(ctx) == "table" and ctx.state or nil
									local rec = st and G.wsc[st] or nil
									local rr = rec and rec.ray_source_offset or nil
									if rr and rr.rso_fix then
										rn = rn + 1
										local slot = rlist[rn]
										if not slot then slot = {}; rlist[rn] = slot end
										slot.sx = rr.sx
										slot.sy = rr.sy
										slot.sz = rr.sz
										slot.bz = rr.bz
									end
								end
								G._turret_rso_n = rn
							end
						end
						if not has_beam_pitch then
							return orig(self, contexts, dt, a1)
						end
						G._beam_us_active = true
						local ok_b, r1, r2 = pcall(orig, self, contexts, dt, a1)
						G._beam_us_active = false
						if not ok_b then error(r1) end
						return r1, r2
					end
				end
			end
			c[flag] = true
			return true
		end
		-- FirearmComponent 的 raycast 固定投射 100m，state.range 仅用于 WeaponUtility.get_random_spread 计算向下俯角 (z / range)；
		-- 因 ray_source_offset.z 保持原版高度不缩放，若缩放 FirearmComponent.range 会导致缩小体型子弹严重向下俯射打地，故不缩放其 range。
		if not wrap_weapon_comp("FirearmComponent", "_hb_cmod_wsc", { "ray_source_offset" }) then all_done = false end
		if not wrap_weapon_comp("BeamweaponComponent", "_hb_cmod_wsc", { "ray_source_offset", "range" }) then all_done = false end
		-- 喷火器的 state.range 每帧从 min_range 涨到 max_range，改它的 weapon_info（范围三项 + 短/长喷流特效 + 火滩距离）让它等比例缩放
		if not wrap_weapon_comp("FlameweaponComponent", "_hb_cmod_wsc", { "ray_source_offset", "weapon_info" }) then all_done = false end
		if not wrap_weapon_comp("ArcweaponComponent", "_hb_cmod_wsc", { "ray_source_offset", "max_range_from_owner", "min_range_from_owner" }) then all_done = false end
		-- 维修枪（REP-80）：同步等比例缩放 weapon_info.range
		wrap_weapon_comp("HealbeamComponent", "_hb_cmod_wsc", { "weapon_info" })

		-- 激光粗细、电弧跳链距离、以及放大载具炮塔负 ray_source_offset.z 俯角防上飘保护
		local wu = rawget(_G, "WeaponUtility")
		if type(wu) == "table" and type(wu.shoot_beam_callback) == "function" and type(wu.shoot_arc_callback) == "function" then
			if not rawget(wu, "_hb_cmod_wsc") then
				local function weapon_scale(weapon)
					if (is_off() and not is_replaying()) or (next(G.scaled_units) == nil and next(G.scaled_vehicles) == nil) then return nil end
					local w = wielder_of(weapon)
					return w and unit_scale_of(w) or nil
				end
				if type(wu.get_random_spread) == "function" then
					local orig_grs = wu.get_random_spread
					wu.get_random_spread = function(rso, dir, spread, range, up, fixed)
						-- 迷你体型缩放激光射程（如 0.4x LAS-12 10m->4m）时，rso.z 保持 1.5m 未缩，
						-- 用原版 range 计算俯角 (-rso.z/base_range) 防 -20.5° 向下插地，射线长度仍为缩小后的 4m
						if G._beam_us_active and type(range) == "number" and type(G._beam_pitch_map) == "table" then
							local br = G._beam_pitch_map[range]
							if type(br) == "number" and br > range then range = br end
						end
						-- 2026-12-18 修复：仅对被 scale_value 改过 Z 高度补偿的缩放载具炮塔还原原版 base.z 给 get_random_spread 计算俯仰角：
						-- 既防 2.5× 车顶炮塔因负 dz 补偿导致子弹上飘，又绝不误伤 EXO-48/EXO-51 原生负偏移 rso.z = -1.5 导致向下打地！
						if rso ~= nil and next(G.scaled_vehicles) ~= nil and (G._turret_rso_n or 0) > 0 then
							local rlist = G._turret_rso_list
							local rx, ry, rz = rso.x, rso.y, rso.z
							if type(rx) == "number" and type(ry) == "number" and type(rz) == "number" then
								for ri = 1, G._turret_rso_n do
									local re = rlist[ri]
									if math.abs(rx - re.sx) < 1e-3 and math.abs(ry - re.sy) < 1e-3 and math.abs(rz - re.sz) < 1e-3 then
										local V3 = rawget(_G, "Vector3")
										if V3 then
											rso = V3(rx, ry, re.bz)
										end
										break
									end
								end
							end
						end
						return orig_grs(rso, dir, spread, range, up, fixed)
					end
				end
				local orig_beam = wu.shoot_beam_callback
				wu.shoot_beam_callback = function(weapon, ctx, ...)
					local inner = orig_beam(weapon, ctx, ...)
					if type(inner) ~= "function" then return inner end
					return function(...)
						local s = weapon_scale(weapon)
						local st = type(ctx) == "table" and ctx.state or nil
						local W = rawget(_G, "World")
						if not s or type(st) ~= "table" or type(W) ~= "table" or st.laserbeam_particle_width == nil then
							return inner(...)
						end
						local osp = W.set_particles_variable
						local wvar = st.laserbeam_particle_width
						local okw = pcall(function()
							W.set_particles_variable = function(w, id, var, v, ...)
								if var == wvar and v ~= nil then
									local ok_m, nv = pcall(function() return v * s end)
									if ok_m then v = nv end
								end
								return osp(w, id, var, v, ...)
							end
						end)
						if not okw then return inner(...) end
						local ok, r1, r2 = pcall(inner, ...)
						W.set_particles_variable = osp
						if not ok then error(r1) end
						return r1, r2
					end
				end
				if type(wu.shoot_flame_callback) == "function" then
					local orig_flame = wu.shoot_flame_callback
					wu.shoot_flame_callback = function(weapon, ctx, ...)
						local inner = orig_flame(weapon, ctx, ...)
						if type(inner) ~= "function" then return inner end
						return function(...)
							local s = weapon_scale(weapon)
							local st = type(ctx) == "table" and ctx.state or nil
							local W = rawget(_G, "World")
							local V3 = rawget(_G, "Vector3")
							if not s or type(st) ~= "table" or type(W) ~= "table" or type(W.move_particles) ~= "function" or not V3 or not st.flame_particle then
								return inner(...)
							end
							local omp = W.move_particles
							local fpid = st.flame_particle
							local okw = pcall(function()
								W.move_particles = function(w, id, pos, rot, ...)
									local sc = ...
									if id == fpid and sc == nil then
										return omp(w, id, pos, rot, V3(s, s, s))
									end
									return omp(w, id, pos, rot, ...)
								end
							end)
							if not okw then return inner(...) end
							local ok, r1, r2 = pcall(inner, ...)
							W.move_particles = omp
							if not ok then error(r1) end
							return r1, r2
						end
					end
				end
				local ARC_KEYS = { "max_first_jump_distance", "max_jump_distance_inside_arc", "max_jump_distance_outside_arc" }
				for _, nm in ipairs({ "shoot_arc_callback", "shoot_arc_shotgun_callback" }) do
					local orig_arc = wu[nm]
					if type(orig_arc) == "function" then
						wu[nm] = function(weapon, ctx, comp, rso, owned, info, ...)
							local inner = orig_arc(weapon, ctx, comp, rso, owned, info, ...)
							if type(inner) ~= "function" or type(info) ~= "table" then return inner end
							return function(...)
								local s = weapon_scale(weapon)
								if not s then return inner(...) end
								local saved = {}
								for _, k in ipairs(ARC_KEYS) do
									if type(info[k]) == "number" then saved[k] = info[k]; info[k] = info[k] * s end
								end
								local ok, r1, r2 = pcall(inner, ...)
								for k, v in pairs(saved) do info[k] = v end
								if not ok then error(r1) end
								return r1, r2
							end
						end
					end
				end
				wu._hb_cmod_wsc = true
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
						local mine_u = type(user_data) == "table" and user_data[1] or nil
						if mine_u and HellBoxControls and HellBoxControls.is_wild_mine and HellBoxControls.is_wild_mine(mine_u) then return end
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

		-- 7.6 缩小体型登撤离飞船补偿（ObjectiveExtractLZComponent.update_slaves）：
		-- 原版撤离登机依赖 PhysicsWorld.overlap(sphere 1.9m, damage_query) 扫潜兵受击碰撞体；
		-- 潜兵缩小体型（set_local_scale < 1.0）后 damage_query 碰撞体缩到脚底，但未缩放的 Mover 仍被飞船外壳 c_shuttle 挡在距中心 2.10~2.60m 处，
		-- 导致小体型潜兵贴门一直无法触发 overlap_callback_extract_players。
		-- 在 shuttle_state == 6（已着陆开门）时，对本机拥有且体型缩小（< 0.99）的存活非乘车潜兵补做门区距离检测并优先复用原版登机回调。
		local oelz = rawget(_G, "ObjectiveExtractLZComponent")
		if type(oelz) == "table" and type(oelz.update_slaves) == "function" then
			if not rawget(oelz, "_hb_cmod_small_extract") then
				local orig_lz_us = oelz.update_slaves
				oelz.update_slaves = function(self, entities, dt, ...)
					local r = { orig_lz_us(self, entities, dt, ...) }
					safe_call("small_extract_board", function()
						if is_off() or is_replaying() or type(entities) ~= "table" then return end

						-- 99% 非开门撤离期直接 O(1) 零 pcall 快速退出
						local has_open_shuttle = false
						for lz_u, ctx in pairs(entities) do
							local lzs = type(ctx) == "table" and ctx.state or nil
							if type(lzs) == "table" and lzs.shuttle_state == 6
								and (lzs.active_lz == nil or lzs.active_lz == lz_u)
								and lzs.shuttle and unit_alive(lzs.shuttle) then
								has_open_shuttle = true
								break
							end
						end
						if not has_open_shuttle then return end

						local st = current_game_state()
						local U = rawget(_G, "Unit")
						local V3A = rawget(_G, "Vector3Aux")
						local V3 = rawget(_G, "Vector3")
						local Q = rawget(_G, "Quaternion")
						local ea = rawget(_G, "EntityAux")
						local act_cls = rawget(_G, "Actor")
						if type(U) ~= "table" or type(U.world_position) ~= "function"
							or type(ea) ~= "table" or type(ea.owned) ~= "function" then
							return
						end

						-- 收集本机拥有且当前体型缩小（< 0.99）的存活非乘车潜兵（兼容倒地爬行登机，排除演出/已爬舱态）
						local shrunk_avs = nil
						local seen_av = {}
						local ex_map = type(self.extracted_units) == "table" and self.extracted_units or nil

						local function try_collect_shrunk_av(av)
							if not av or seen_av[av] or not unit_alive(av) or (ex_map and ex_map[av]) then return end
							seen_av[av] = true
							local ok_own, owned = pcall(ea.owned, av)
							if not (ok_own and owned == true) then return end
							local ok_hc, has_c = pcall(ea.has_component, av, "character")
							if not (ok_hc and has_c == true) then return end

							local sc = G.scaled_units[av]
							if type(U.local_scale) == "function" then
								local ok_ls, ls = pcall(U.local_scale, av, 0)
								if ok_ls and ls and type(ls.x) == "number" then
									if type(sc) ~= "number" or ls.x < sc then sc = ls.x end
								end
							end
							if (type(sc) ~= "number" or sc >= 0.99) and type(st) == "table" then
								local prof = G.resolve_profile(st, av)
								if type(prof) == "table" and type(prof.scale) == "number" and prof.scale < 0.99 then
									sc = prof.scale
								end
							end
							if not (type(sc) == "number" and sc < 0.99) then return end

							local ok_hs, hs = pcall(ea.state, av, "health")
							if not (ok_hs and type(hs) == "table" and not hs.is_dead) then return end

							local ok_cs, cs = pcall(ea.state, av, "character")
							if ok_cs and type(cs) == "table" then
								if cs.current_seat_unit and unit_alive(cs.current_seat_unit) then return end
								if cs.collision_enabled == false or cs.has_extracted == true then return end
							end
							if type(ea.state_master) == "function" then
								local ok_cm, cm = pcall(ea.state_master, av, "character")
								local sname = ok_cm and type(cm) == "table" and type(cm.current_state) == "table" and cm.current_state.name or nil
								if sname == "CharacterStateExtract" or sname == "CharacterStateCutscene" or sname == "CharacterStateDead" then
									return
								end
							end

							local ok_pos, upos = pcall(U.world_position, av, 0)
							if ok_pos and upos and type(upos.x) == "number" and type(upos.y) == "number" then
								shrunk_avs = shrunk_avs or {}
								shrunk_avs[#shrunk_avs + 1] = { u = av, x = upos.x, y = upos.y, z = tonumber(upos.z) or 0 }
							end
						end

						if type(st) == "table" and type(st.players) == "table" then
							for _, p in ipairs(st.players) do
								if type(p) == "table" and p.player_go then
									local ok_av, av = pcall(function()
										if not p.player_go:exists() then return nil end
										if type(p.player_go.has) == "function" and p.player_go:has("has_extracted") and p.player_go:get("has_extracted") == true then
											return nil
										end
										return p.player_go:get("avatar_unit")
									end)
									if ok_av and av then
										try_collect_shrunk_av(av)
									end
								end
							end
						end
						if type(self.entity_manager) == "table" and type(self.entity_manager.get_slave_entities) == "function" then
							local ok_ce, chars = pcall(self.entity_manager.get_slave_entities, self.entity_manager, "character")
							if ok_ce and type(chars) == "table" then
								for cu in pairs(chars) do
									try_collect_shrunk_av(cu)
								end
							end
						end
						if not shrunk_avs or #shrunk_avs == 0 then return end

						local def_fwd_x, def_fwd_y = -1.0, 0.0
						if type(Q) == "table" and type(Q.forward) == "function" and (type(V3) == "table" or type(V3) == "function") then
							local ok_f, f = pcall(function()
								return Q.forward(Q(V3(0, 0, 1), math.rad(90)))
							end)
							if ok_f and f and type(f.x) == "number" and type(f.y) == "number" then
								def_fwd_x, def_fwd_y = f.x, f.y
							end
						end

						-- 实测录像校准：原版 1.0× 潜兵受 c_shuttle 阻挡时脚底中心距球心约 2.04~2.48m（舱门边角可达 2.61m），
						-- 取 2.65m + 两侧 climb_in 骨骼 1.75m 精确还原原版贴门即登机手感
						local BOARD_R2 = 2.65 * 2.65
						local DOOR_R2 = 1.75 * 1.75
						local host_peer = nil
						local host_resolved = false

						local function find_unit_actor(u)
							if type(U.actor) == "function" then
								for _, aname in ipairs({ "c_damage_zone", "c_lying_damage_zone" }) do
									local ok_a, a = pcall(U.actor, u, aname)
									if ok_a and a ~= nil then return a end
								end
								if type(U.num_actors) == "function" then
									local ok_n, n = pcall(U.num_actors, u)
									if ok_n and type(n) == "number" and n > 0 then
										for idx = 0, n - 1 do
											local ok_ai, a = pcall(U.actor, u, idx)
											if ok_ai and a ~= nil then
												if type(act_cls) ~= "table" or type(act_cls.unit) ~= "function" then
													return a
												end
												local ok_au, au = pcall(act_cls.unit, a)
												if ok_au and au == u then return a end
											end
										end
									end
								end
							end
							return nil
						end

						for lz_u, ctx in pairs(entities) do
							local lzs = type(ctx) == "table" and ctx.state or nil
							if type(lzs) == "table" and lzs.shuttle_state == 6
								and (lzs.active_lz == nil or lzs.active_lz == lz_u)
								and lzs.shuttle and unit_alive(lzs.shuttle) then
								local sp = nil
								if lzs.shuttle_position then
									if type(V3A) == "table" and type(V3A.unbox) == "function" then
										local ok_s, res = pcall(V3A.unbox, lzs.shuttle_position)
										if ok_s and res then sp = res end
									elseif type(lzs.shuttle_position) == "table" and type(lzs.shuttle_position.x) == "number" then
										sp = lzs.shuttle_position
									end
								end
								if not (sp and type(sp.x) == "number" and type(sp.y) == "number") then
									local ok_sp, wpos = pcall(U.world_position, lzs.shuttle, 0)
									if ok_sp and wpos then sp = wpos end
								end
								if sp and type(sp.x) == "number" and type(sp.y) == "number" then
									local fwd_x, fwd_y = def_fwd_x, def_fwd_y
									if type(U.world_rotation) == "function" and type(Q) == "table" and type(Q.forward) == "function" then
										local ok_sr, srot = pcall(U.world_rotation, lzs.shuttle, 0)
										if ok_sr and srot then
											local ok_sf, sf = pcall(Q.forward, srot)
											if ok_sf and sf and type(sf.x) == "number" and type(sf.y) == "number" then
												local fl2 = sf.x * sf.x + sf.y * sf.y
												if fl2 > 0.25 then fwd_x, fwd_y = sf.x, sf.y end
											end
										end
									end
									local cx = sp.x + fwd_x * 1.5
									local cy = sp.y + fwd_y * 1.5
									local cz = tonumber(sp.z) or 0
									local doors = {}
									if type(U.has_node) == "function" and type(U.node) == "function" then
										for _, nname in ipairs({ "j_right_character_climb_in", "j_left_character_climb_in" }) do
											local ok_hn, hn = pcall(U.has_node, lzs.shuttle, nname)
											if ok_hn and hn then
												local ok_nd, nd = pcall(U.node, lzs.shuttle, nname)
												if ok_nd and nd ~= nil then
													local ok_dp, dp = pcall(U.world_position, lzs.shuttle, nd)
													if ok_dp and dp and type(dp.x) == "number" and type(dp.y) == "number" then
														doors[#doors + 1] = { x = dp.x, y = dp.y, z = tonumber(dp.z) or cz }
													end
												end
											end
										end
									end

									for _, item in ipairs(shrunk_avs) do
										local u = item.u
										if not (self.extracted_units and self.extracted_units[u]) then
											local dx = item.x - cx
											local dy = item.y - cy
											local dz = math.abs(item.z - cz)
											local in_range = (dx * dx + dy * dy) <= BOARD_R2 and dz <= 2.5
											if not in_range then
												for _, dp in ipairs(doors) do
													local ddx = item.x - dp.x
													local ddy = item.y - dp.y
													if (ddx * ddx + ddy * ddy) <= DOOR_R2 and math.abs(item.z - dp.z) <= 2.5 then
														in_range = true
														break
													end
												end
											end
											if in_range then
												-- 优先走原版 overlap_callback_extract_players 回调，保证一切附加钩子与网络语义 100% 一致
												local act = find_unit_actor(u)
												if act ~= nil then
													if type(lzs.overlap_callback_extract_players) == "function" then
														pcall(lzs.overlap_callback_extract_players, { act })
													elseif type(self.overlap_callback_extract_players) == "function" then
														pcall(self.overlap_callback_extract_players, self, { lz_u, ctx }, { act })
													end
												end
												-- 翻滚重建碰撞体瞬帧无 actor 或离线无 session 时的等价兜底
												if not (self.extracted_units and self.extracted_units[u]) then
													if not host_resolved then
														host_resolved = true
														local gs_cls = rawget(_G, "GameSession")
														if type(gs_cls) == "table" and type(gs_cls.game_session_host) == "function"
															and type(self.network_session_handler) == "table"
															and type(self.network_session_handler.get_network_session) == "function" then
															local ok_h, hp = pcall(function()
																local ns = self.network_session_handler:get_network_session()
																return ns and gs_cls.game_session_host(ns) or nil
															end)
															if ok_h then host_peer = hp end
														end
													end
													self.extracted_units = self.extracted_units or {}
													self.extracted_units[u] = true
													local comp_name = (type(self.name) == "string" and self.name ~= "") and self.name or "objective_extract_lz"
													if host_peer ~= nil and type(self.network_router) == "table" and type(self.network_router.transmit_to) == "function" then
														pcall(self.network_router.transmit_to, self.network_router, host_peer, "rpc_extract_avatar_enter", lz_u)
													elseif type(ea.has_component_master) == "function" and select(2, pcall(ea.has_component_master, lz_u, comp_name)) == true then
														if type(self.queue_command_master) == "function" then
															pcall(self.queue_command_master, self, lz_u, comp_name, "avatar_enter")
														elseif type(ea.queue_command_master) == "function" then
															pcall(ea.queue_command_master, lz_u, comp_name, "avatar_enter")
														end
													end
													if type(self.trigger_event) == "function" then
														pcall(self.trigger_event, self, "on_avatar_extract", u, lzs.shuttle)
													end
													lzs.player_boarding_timer = 1
													lzs.avatars_in_dropship = (tonumber(lzs.avatars_in_dropship) or 0) + 1
													lzs.dirty = true
												end
											end
										end
									end
								end
							end
						end
					end)
					return unpack(r)
				end
				oelz._hb_cmod_small_extract = true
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
					local gen = G.weapon_mod_gen or 0
					if gen > 0 and type(entities) == "table" and type(self.reload_master) == "function" then
						safe_call("fc_sync_m", function()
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
						end)
					end
					return orig_fum(self, entities, dt, ...)
				end
				if type(fc.update_slaves) == "function" then
					local orig_fus = fc.update_slaves
					fc.update_slaves = function(self, entities, dt, ...)
						local gen = G.weapon_mod_gen or 0
						if gen > 0 and type(entities) == "table" and type(self.reload_slave) == "function" then
							safe_call("fc_sync_s", function()
								for u, ctx in pairs(entities) do
									if G.weapon_synced_s[u] ~= gen then
										G.weapon_synced_s[u] = gen
										pcall(self.reload_slave, self, u, ctx, G.weapon_setup_arg[u])
									end
								end
							end)
						end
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

		-- 10b. 巨人潜兵扫雷补偿（SweepDetectorComponent.update_slaves）：
		-- 原版扫雷用探头 j_muzzle 到地面未爆弹的三维距离平方（dx²+dy²+dz² < range²）判定；
		-- 潜兵放大后探头悬在半空（dz 可达 1.5~2.3m），仅竖直高度差就超过原版 range，导致永远扫不出地雷。
		-- 当持有者处于放大状态（sc > 1.01）时，按水平半径 r0*sc 与探头对地高度 dz 动态补偿 range / range_max（零闭包、定参）。
		local sdc = rawget(_G, "SweepDetectorComponent")
		if type(sdc) == "table" and type(sdc.update_slaves) == "function" then
			if not rawget(sdc, "_hb_cmod_sweep") then
				local orig_sd_us = sdc.update_slaves
				G._sync_sweep_detector_ranges = function(entities)
					local ea = rawget(_G, "EntityAux")
					local U = rawget(_G, "Unit")
					if type(ea) ~= "table" or type(U) ~= "table" or type(ea.state) ~= "function" then
						return
					end
					local off = is_off()
					local has_scaled = (not off) and (next(G.scaled_units) ~= nil)
					local any_dirty = false
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" and type(st.range) == "number" then
							if st._hb_orig_range == nil then
								st._hb_orig_range = st.range
								st._hb_orig_range_max = st.range_max
							end
							local sc = nil
							local wielder = nil
							if has_scaled and unit_alive(u) then
								if type(ea.has_component) ~= "function" or ea.has_component(u, "equipment") then
									local ok_eq, eq = pcall(ea.state, u, "equipment")
									if ok_eq and type(eq) == "table" and eq.wielder and unit_alive(eq.wielder) then
										wielder = eq.wielder
										sc = G.scaled_units[wielder]
									end
								end
							end
							if type(sc) == "number" and sc > 1.01 then
								local dz = 0
								if type(U.world_position) == "function" then
									local mnode = 0
									if type(U.has_node) == "function" and type(U.node) == "function" then
										local ok_hn, hn = pcall(U.has_node, u, "j_muzzle")
										if ok_hn and hn == true then
											local ok_n, nd = pcall(U.node, u, "j_muzzle")
											if ok_n and nd ~= nil then mnode = nd end
										end
									end
									local ok_mp, mp = pcall(U.world_position, u, mnode)
									local ok_wp, wp = pcall(U.world_position, wielder, 0)
									if ok_mp and mp and ok_wp and wp and type(mp.z) == "number" and type(wp.z) == "number" then
										dz = mp.z - wp.z
										if dz < 0 then dz = 0 end
									end
								end
								local r0 = st._hb_orig_range
								local r_eff = math.sqrt((r0 * sc) * (r0 * sc) + dz * dz)
								st.range = r_eff
								if type(st._hb_orig_range_max) == "number" then
									local rm0 = st._hb_orig_range_max
									local rm_eff = math.sqrt((rm0 * sc) * (rm0 * sc) + dz * dz)
									if rm_eff < r_eff then rm_eff = r_eff end
									st.range_max = rm_eff
								end
								any_dirty = true
							elseif st._hb_orig_range ~= nil and st.range ~= st._hb_orig_range then
								st.range = st._hb_orig_range
								if st._hb_orig_range_max ~= nil then
									st.range_max = st._hb_orig_range_max
								end
							end
						end
					end
					G._sweep_range_dirty = any_dirty
				end
				sdc.update_slaves = function(self, entities, dt, a1)
					if type(entities) == "table" and next(entities) ~= nil
						and ((not is_off() and next(G.scaled_units) ~= nil) or G._sweep_range_dirty) then
						G._sync_sweep_detector_ranges(entities)
					end
					return orig_sd_us(self, entities, dt, a1)
				end
				sdc._hb_cmod_sweep = true
			end
		else
			all_done = false
		end

		-- 10c. 红色进攻战备范围 + 绿色防御战备体型与范围 + 补给箱装备同步跟随呼叫者体型（定参、零热路径闭包、幂等克隆不污染共享 settings）
		if type(G._install_stratagem_scale_hooks) ~= "function" then
			G._has_active_scale_context = function()
				if is_off() and not is_replaying() then return false end
				if next(G.scaled_units) ~= nil or next(G.scaled_stratagems) ~= nil
					or next(G.scaled_vehicles) ~= nil or next(G.scaled_hellpods) ~= nil then
					return true
				end
				if not is_off() and (G.param_on("p_scale_on") or G.param_on("vip_mode") or G.param_on("juggernaut_mode")) then
					return true
				end
				return is_replaying()
			end

			G._resolve_strat_scale = function(u, st, game_st)
				if not u or not unit_alive(u) then return nil end
				local sc_tbl = G.scaled_stratagems
				if type(sc_tbl) == "table" then
					local cached = sc_tbl[u]
					if type(cached) == "number" then return cached end
					if cached == false then return nil end
				end
				local ow = type(st) == "table" and st.owner_unit or nil
				if not ow then return nil end
				if type(G._player_target_scale) ~= "function" then return nil end
				local sc = G._player_target_scale(game_st, ow)
				if type(sc_tbl) == "table" then
					sc_tbl[u] = sc or false
				end
				return sc
			end

			G._scale_info_table = function(st, field, sc, keys, extra_mode)
				if type(st) ~= "table" then return end
				local cur = st[field]
				if type(cur) ~= "table" then return end
				local orig_map = G._strat_orig
				if type(orig_map) ~= "table" then
					orig_map = setmetatable({}, { __mode = "k" })
					G._strat_orig = orig_map
				end
				local rec = orig_map[st]
				if not rec then
					rec = {}
					orig_map[st] = rec
				end
				local f_rec = rec[field]
				if not f_rec then
					f_rec = { base = cur, sc = 1.0 }
					rec[field] = f_rec
				end
				if not sc then
					if f_rec.sc ~= 1.0 then
						st[field] = f_rec.base
						f_rec.sc = 1.0
					end
					return
				end
				if f_rec.sc == sc and cur == f_rec.scaled then return end
				local base = f_rec.base
				local copy = {}
				for k, v in pairs(base) do copy[k] = v end
				if type(keys) == "table" then
					for i = 1, #keys do
						local k = keys[i]
						if type(base[k]) == "number" then
							copy[k] = base[k] * sc
						end
					end
				end
				if extra_mode == "tesla_offset" and base.effect_offset then
					local V3A = rawget(_G, "Vector3Aux")
					local V3 = rawget(_G, "Vector3")
					if type(V3A) == "table" and type(V3A.unbox) == "function" and type(V3A.box) == "function"
						and (type(V3) == "table" or type(V3) == "function") then
						local ok_u, vo = pcall(V3A.unbox, base.effect_offset)
						if ok_u and vo and type(vo.z) == "number" then
							local ok_b, vb = pcall(V3A.box, { x = 0, y = 0, z = 0 }, V3(vo.x * sc, vo.y * sc, vo.z * sc))
							if ok_b and vb then copy.effect_offset = vb end
						end
					end
				elseif extra_mode == "targeted_units" and type(base.units_to_spawn) == "table" then
					local ulist = {}
					for i = 1, #base.units_to_spawn do
						local it = base.units_to_spawn[i]
						if type(it) == "table" then
							local ic = {}
							for ik, iv in pairs(it) do ic[ik] = iv end
							if type(it.offset_min) == "number" then ic.offset_min = it.offset_min * sc end
							if type(it.offset_max) == "number" then ic.offset_max = it.offset_max * sc end
							ulist[i] = ic
						else
							ulist[i] = it
						end
					end
					copy.units_to_spawn = ulist
				elseif extra_mode == "area_expl" then
					copy._hb_area_scaled = true
				end
				f_rec.scaled = copy
				f_rec.sc = sc
				st[field] = copy
			end

			-- 缩放直接平铺在 state 上的标量字段（如 AirstrikeComponent 的 bomb_area_length / LauncherTurretComponent 的 target_min_distance）
			G._scale_state_scalars = function(st, sc, keys, only_grow)
				if type(st) ~= "table" or type(keys) ~= "table" then return end
				local orig_map = G._strat_orig
				if type(orig_map) ~= "table" then
					orig_map = setmetatable({}, { __mode = "k" })
					G._strat_orig = orig_map
				end
				local rec = orig_map[st]
				if not rec then
					rec = {}
					orig_map[st] = rec
				end
				local eff_sc = sc
				if eff_sc and only_grow and eff_sc < 1.0 then
					eff_sc = nil
				end
				for i = 1, #keys do
					local k = keys[i]
					local cur = st[k]
					if type(cur) == "number" then
						local rk = "_sf_" .. k
						local f_rec = rec[rk]
						if not f_rec then
							f_rec = { base = cur, sc = 1.0 }
							rec[rk] = f_rec
						end
						if not eff_sc then
							if f_rec.sc ~= 1.0 then
								st[k] = f_rec.base
								f_rec.sc = 1.0
							end
						elseif f_rec.sc ~= eff_sc or cur ~= f_rec.scaled then
							local nv = f_rec.base * eff_sc
							st[k] = nv
							f_rec.scaled = nv
							f_rec.sc = eff_sc
						end
					end
				end
			end

			-- 原版 Airstrike / Napalmstrike / Minedrop 在 setup 里均按 -offset_increase * num * 0.5 居中；
			-- offset_increase 乘 sc 后，起点按 num * 0.5 * (sc - 1.0) 后移，确保严格以信标为中心对称。
			G._scale_line_spread_once = function(st, offset_key, pos_key, num_key, sc, info_field, info_num_key)
				if type(st) ~= "table" or type(sc) ~= "number" then return end
				local init_tbl = G._strat_inited
				if type(init_tbl) ~= "table" then
					init_tbl = setmetatable({}, { __mode = "k" })
					G._strat_inited = init_tbl
				end
				if init_tbl[st] then return end
				init_tbl[st] = true
				local V3A = rawget(_G, "Vector3Aux")
				local V3 = rawget(_G, "Vector3")
				if type(V3A) ~= "table" or type(V3A.unbox) ~= "function" or type(V3A.box) ~= "function"
					or (type(V3) ~= "table" and type(V3) ~= "function") then
					return
				end
				local raw_off = st[offset_key]
				if not raw_off then return end
				local ok_o, vo = pcall(V3A.unbox, raw_off)
				if not (ok_o and vo and type(vo.x) == "number") then return end
				pcall(V3A.box, raw_off, V3(vo.x * sc, vo.y * sc, vo.z * sc))
				local raw_pos = st[pos_key]
				local num = (num_key and tonumber(st[num_key])) or 0
				if num <= 0 and info_field and info_num_key and type(st[info_field]) == "table" then
					num = tonumber(st[info_field][info_num_key]) or 0
				end
				if raw_pos and num > 0 then
					local ok_p, vp = pcall(V3A.unbox, raw_pos)
					if ok_p and vp and type(vp.x) == "number" then
						local shift = num * 0.5 * (sc - 1.0)
						pcall(V3A.box, raw_pos, V3(vp.x - vo.x * shift, vp.y - vo.y * shift, vp.z - vo.z * shift))
					end
				end
			end

			-- 扫射机（StrafingrunComponent）：围绕 start_pos / end_pos 中点水平对称拉伸/收缩扫射带长度（Z 保持原高度不穿地）
			G._scale_strafing_endpoints_once = function(st, sc)
				if type(st) ~= "table" or type(sc) ~= "number" then return end
				local init_tbl = G._strat_inited
				if type(init_tbl) ~= "table" then
					init_tbl = setmetatable({}, { __mode = "k" })
					G._strat_inited = init_tbl
				end
				if init_tbl[st] then return end
				init_tbl[st] = true
				local V3A = rawget(_G, "Vector3Aux")
				local V3 = rawget(_G, "Vector3")
				if type(V3A) ~= "table" or type(V3A.unbox) ~= "function" or type(V3A.box) ~= "function"
					or (type(V3) ~= "table" and type(V3) ~= "function") then
					return
				end
				if not st.start_pos or not st.end_pos then return end
				local ok_s, vs = pcall(V3A.unbox, st.start_pos)
				local ok_e, ve = pcall(V3A.unbox, st.end_pos)
				if not (ok_s and ok_e and vs and ve and type(vs.x) == "number" and type(ve.x) == "number") then return end
				local mx = (vs.x + ve.x) * 0.5
				local my = (vs.y + ve.y) * 0.5
				pcall(V3A.box, st.start_pos, V3(mx + (vs.x - mx) * sc, my + (vs.y - my) * sc, vs.z))
				pcall(V3A.box, st.end_pos, V3(mx + (ve.x - mx) * sc, my + (ve.y - my) * sc, ve.z))
			end

			-- 特斯拉塔专用：原版 reload_master 在 overlap_callback 闭包里直接捕获了局部变量 tesla_info，
			-- 因此在缩放生效/还原时，通过临时代理 LoadoutSettings.get_upgraded_settings 触发一次 reload_master 重建该实例独享的回调！
			G._tesla_proxy_mt = {
				__index = function(t, k)
					if k == "tesla_info" then return rawget(t, "_hb_ti") end
					local orig = rawget(t, "_hb_orig")
					return type(orig) == "table" and orig[k] or nil
				end
			}
			G._tesla_get_upg_wrap = function(u, upg, a3)
				local res = G._tesla_orig_get_upg(u, upg, a3)
				if u == G._tesla_rebind_u and type(res) == "table" and type(G._tesla_rebind_ti) == "table" then
					return setmetatable({ _hb_ti = G._tesla_rebind_ti, _hb_orig = res }, G._tesla_proxy_mt)
				end
				return res
			end
			G._rebind_tesla_callback = function(comp, u, ctx, st, target_sc)
				local want_key = target_sc or 1.0
				if st._hb_tesla_cb_sc == want_key then return end
				if type(comp) ~= "table" or type(comp.reload_master) ~= "function" then
					st._hb_tesla_cb_sc = want_key
					return
				end
				local ls = rawget(_G, "LoadoutSettings")
				if type(ls) ~= "table" or type(ls.get_upgraded_settings) ~= "function" then
					st._hb_tesla_cb_sc = want_key
					return
				end
				local orig_fn = ls.get_upgraded_settings
				if orig_fn == G._tesla_get_upg_wrap then return end
				G._tesla_orig_get_upg = orig_fn
				G._tesla_rebind_u = u
				G._tesla_rebind_ti = st.tesla_info
				ls.get_upgraded_settings = G._tesla_get_upg_wrap
				local ok, err = pcall(comp.reload_master, comp, u, ctx, nil)
				ls.get_upgraded_settings = orig_fn
				G._tesla_orig_get_upg = nil
				G._tesla_rebind_u = nil
				G._tesla_rebind_ti = nil
				if ok then
					st._hb_tesla_cb_sc = want_key
				else
					log("tesla rebind err: " .. tostring(err))
				end
			end

			-- 干扰者信标专用零闭包 patrol_manager.alert 包装器
			G._distractor_pm_alert_wrap = function(pm_self, pos, radius, src_unit, a4)
				local use_r = radius
				if src_unit and type(use_r) == "number" and type(G.scaled_stratagems) == "table" then
					local sc = G.scaled_stratagems[src_unit]
					if type(sc) == "number" then
						use_r = use_r * sc
					end
				end
				return G._distractor_pm_orig(pm_self, pos, use_r, src_unit, a4)
			end

			-- 2026-12-14：turret_info.target_min_distance 必须随 check_for_enemies_radius 同比例缩放！
			-- 否则 0.4× 迷你 A/GL-8 榴弹炮台 check_for_enemies_radius=5.6m < turret_info.target_min_distance=8m，
			-- LauncherTurretComponent.update_masters 读 st.turret_info.target_min_distance 会把所有目标全拒掉（永远不开火）。
			local TURRET_INFO_KEYS = { "check_for_enemies_radius", "target_min_distance" }
			local LAUNCHER_TURRET_FLAT_KEYS = { "target_min_distance" }
			local LAUNCHER_TURRET_RANGE_KEYS = { "range" }
			local TESLA_KEYS = { "range" }
			local MINEDROP_KEYS = { "mine_area_length", "mine_position_offset_min", "mine_position_offset_max" }
			local AIRSTRIKE_FLAT_KEYS = { "bomb_area_length", "bomb_position_offset_min", "bomb_position_offset_max" }
			local NAPALM_KEYS = { "bomb_area_length", "bomb_position_offset_min", "bomb_position_offset_max" }
			local STRAFING_KEYS = { "weapon_separation" }
			local ARTILLERY_KEYS = { "diameter" }
			local TARGETED_KEYS = { "target_radius" }
			local AREA_EXPL_KEYS = { "blast_radius", "center_radius" }
			local AREA_FIELD_KEYS = { "blast_radius", "radius" }

			G._install_stratagem_scale_hooks = function()
				local ok_all = true
				local function sync_turret_entities(entities, world, is_slave, is_launcher)
					local off = is_off() and not is_replaying()
					local game_st = (not off) and current_game_state() or nil
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							local hst = st.health_state
							local is_dead = (type(hst) == "table" and hst.is_dead == true)
								or (type(G.ragdoll_units) == "table" and G.ragdoll_units[u] == true)
							local sc = (not off and not is_dead) and G._resolve_strat_scale(u, st, game_st) or nil
							if sc and is_slave and type(G._scale_stratagem_unit) == "function" then
								G._scale_stratagem_unit(u, sc, world)
							end
							G._scale_info_table(st, "turret_info", sc, TURRET_INFO_KEYS)
							-- TurretComponent 不缩 weapon_info.range（避免 0.4× 迷你炮台向下打地）；
							-- LauncherTurretComponent 缩放 target_min_distance（防 2.5× 榴弹炮台近距自爆）与仅放大的 st.range
							if is_launcher then
								G._scale_state_scalars(st, sc, LAUNCHER_TURRET_FLAT_KEYS, false)
								G._scale_state_scalars(st, sc, LAUNCHER_TURRET_RANGE_KEYS, true)
							end
						end
					end
				end

				-- 1) 机枪/轨道炮台（TurretComponent）与榴弹炮台（LauncherTurretComponent）
				for _, cname in ipairs({ "TurretComponent", "LauncherTurretComponent" }) do
					local comp = rawget(_G, cname)
					local is_l = (cname == "LauncherTurretComponent")
					if type(comp) == "table" then
						if type(comp.update_masters) == "function" and not rawget(comp, "_hb_cmod_sc_m") then
							local orig_um = comp.update_masters
							comp.update_masters = function(self, entities, dt, a1)
								if type(entities) == "table" and next(entities) ~= nil
									and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
									sync_turret_entities(entities, nil, false, is_l)
								end
								return orig_um(self, entities, dt, a1)
							end
							comp._hb_cmod_sc_m = true
						end
						if type(comp.update_slaves) == "function" and not rawget(comp, "_hb_cmod_sc_s") then
							local orig_us = comp.update_slaves
							comp.update_slaves = function(self, entities, dt, a1)
								local temp_actor_guard = nil
								local w = nil
								if type(entities) == "table" and next(entities) ~= nil
									and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
									w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
									sync_turret_entities(entities, w, true, is_l)
									-- 2026-12-14 防卡死：放大炮台（2.5× A/GL-8 榴弹炮台/机枪/轨道炮台）从空投仓展开首次创建 c_damage 碰撞体时，
									-- 临时以 1.0× 创建碰撞体（同 CharacterComponent.handle_actors），防止 2.5× c_damage 与脚下 2.5× 空投仓刚体穿模
									-- 引发 PhysX 求解死锁，并避免榴弹炮台出膛时自撞自身超大碰撞体！
									local dt_n = (type(dt) == "number" and dt > 0) and dt or 0.05
									local U = rawget(_G, "Unit")
									local V3 = rawget(_G, "Vector3")
									local W = rawget(_G, "World")
									if type(U) == "table" and V3 and type(G.scaled_stratagems) == "table" then
										for u, ctx in pairs(entities) do
											local sc = G.scaled_stratagems[u]
											local st = type(ctx) == "table" and ctx.state or nil
											if type(sc) == "number" and sc > 1.03 and type(st) == "table"
												and st.actor_spawned == false
												and (tonumber(st.invul_timer) or 0) <= (dt_n + 0.02)
												and unit_alive(u) and not has_dynamic_physx_actor(u) then
												local hst = st.health_state
												if not (type(hst) == "table" and hst.is_dead == true) then
													if type(U.teleport_local_scale) == "function" then
														pcall(U.teleport_local_scale, u, 0, V3(1, 1, 1))
													elseif type(U.set_local_scale) == "function" then
														pcall(U.set_local_scale, u, 0, V3(1, 1, 1))
													end
													if w and type(W) == "table" and type(W.update_unit) == "function" then
														pcall(W.update_unit, w, u)
													end
													temp_actor_guard = temp_actor_guard or {}
													temp_actor_guard[#temp_actor_guard + 1] = u
													temp_actor_guard[#temp_actor_guard + 1] = sc
												end
											end
										end
									end
								end
								if not temp_actor_guard then
									return orig_us(self, entities, dt, a1)
								end
								local ok_us, r1, r2 = pcall(orig_us, self, entities, dt, a1)
								local U = rawget(_G, "Unit")
								local V3 = rawget(_G, "Vector3")
								local W = rawget(_G, "World")
								if type(U) == "table" and V3 then
									for i = 1, #temp_actor_guard, 2 do
										local u = temp_actor_guard[i]
										local sc = temp_actor_guard[i + 1]
										if unit_alive(u) and not (type(G.ragdoll_units) == "table" and G.ragdoll_units[u]) then
											if type(U.teleport_local_scale) == "function" then
												pcall(U.teleport_local_scale, u, 0, V3(sc, sc, sc))
											elseif type(U.set_local_scale) == "function" then
												pcall(U.set_local_scale, u, 0, V3(sc, sc, sc))
											end
											if w and type(W) == "table" and type(W.update_unit) == "function" then
												pcall(W.update_unit, w, u)
											end
										end
									end
								end
								if not ok_us then error(r1) end
								return r1, r2
							end
							comp._hb_cmod_sc_s = true
						end
					else
						ok_all = false
					end
				end

				-- 2) 特斯拉塔（TeslaComponent：体型 + 重建 overlap_callback 让电击半径与闪电起点高度真正生效）
				local tc = rawget(_G, "TeslaComponent")
				if type(tc) == "table" then
					if type(tc.update_masters) == "function" and not rawget(tc, "_hb_cmod_sc_m") then
						local orig_tm = tc.update_masters
						tc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local off = is_off() and not is_replaying()
								local game_st = (not off) and current_game_state() or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
										G._scale_info_table(st, "tesla_info", sc, TESLA_KEYS, "tesla_offset")
										if sc or (st._hb_tesla_cb_sc and st._hb_tesla_cb_sc ~= 1.0) then
											G._rebind_tesla_callback(self, u, ctx, st, sc)
										end
									end
								end
							end
							return orig_tm(self, entities, dt, a1)
						end
						tc._hb_cmod_sc_m = true
					end
					if type(tc.update_slaves) == "function" and not rawget(tc, "_hb_cmod_sc_s") then
						local orig_ts = tc.update_slaves
						tc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local off = is_off() and not is_replaying()
								local game_st = (not off) and current_game_state() or nil
								local w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
										if sc and type(G._scale_stratagem_unit) == "function" then
											G._scale_stratagem_unit(u, sc, w)
										end
										G._scale_info_table(st, "tesla_info", sc, TESLA_KEYS, "tesla_offset")
									end
								end
							end
							return orig_ts(self, entities, dt, a1)
						end
						tc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 3) 干扰者信标（DistractorComponent：体型 + 通过 patrol_manager:alert 拦截真正缩放巡逻吸引半径）
				local dc = rawget(_G, "DistractorComponent")
				if type(dc) == "table" and type(dc.update_slaves) == "function" then
					if not rawget(dc, "_hb_cmod_sc_s") then
						local orig_ds = dc.update_slaves
						dc.update_slaves = function(self, entities, dt, a1)
							local any_scaled = false
							if type(entities) == "table" and next(entities) ~= nil
								and G._has_active_scale_context() then
								local game_st = current_game_state()
								local w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = G._resolve_strat_scale(u, st, game_st)
										if sc then
											any_scaled = true
											if type(G._scale_stratagem_unit) == "function" then
												G._scale_stratagem_unit(u, sc, w)
											end
										end
									end
								end
							end
							local pm = any_scaled and type(self) == "table" and self.patrol_manager or nil
							if type(pm) == "table" and type(pm.alert) == "function" and pm.alert ~= G._distractor_pm_alert_wrap then
								local orig_a = pm.alert
								local own_a = rawget(pm, "alert")
								G._distractor_pm_orig = orig_a
								pm.alert = G._distractor_pm_alert_wrap
								local ok, r1, r2 = pcall(orig_ds, self, entities, dt, a1)
								pm.alert = own_a
								G._distractor_pm_orig = nil
								if not ok then
									log("distractor update err: " .. tostring(r1))
									return nil
								end
								return r1, r2
							end
							return orig_ds(self, entities, dt, a1)
						end
						dc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 4) 地雷空投带（MinedropComponent：读 minedrop_info.num_mines 居中对称）& 单颗地雷（MineComponent：体型；爆炸半径走 ExplosionManager）
				local mdc = rawget(_G, "MinedropComponent")
				if type(mdc) == "table" then
					local function sync_minedrop(entities)
						local off = is_off() and not is_replaying()
						local game_st = (not off) and current_game_state() or nil
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" then
								local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
								G._scale_info_table(st, "minedrop_info", sc, MINEDROP_KEYS)
								if sc then
									G._scale_line_spread_once(st, "mine_offset_increase", "mine_position", "num_mines", sc, "minedrop_info", "num_mines")
								end
							end
						end
					end
					if type(mdc.update_masters) == "function" and not rawget(mdc, "_hb_cmod_sc_m") then
						local orig_mdm = mdc.update_masters
						mdc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								sync_minedrop(entities)
							end
							return orig_mdm(self, entities, dt, a1)
						end
						mdc._hb_cmod_sc_m = true
					end
					if type(mdc.update_slaves) == "function" and not rawget(mdc, "_hb_cmod_sc_s") then
						local orig_mds = mdc.update_slaves
						mdc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								sync_minedrop(entities)
							end
							return orig_mds(self, entities, dt, a1)
						end
						mdc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				local mc = rawget(_G, "MineComponent")
				if type(mc) == "table" and type(mc.update_slaves) == "function" then
					if not rawget(mc, "_hb_cmod_sc_s") then
						local orig_ms = mc.update_slaves
						mc.update_slaves = function(self, entities, dt, a1)
							local has_ctx = type(entities) == "table" and next(entities) ~= nil and G._has_active_scale_context()
							local game_st = has_ctx and current_game_state() or nil
							local w = has_ctx and type(G._resolve_game_world) == "function"
								and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
							if has_ctx then
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" and st.is_stratagem and st.owner_unit then
										local sc = G._resolve_strat_scale(u, st, game_st)
										if sc and type(G._scale_stratagem_unit) == "function" then
											G._scale_stratagem_unit(u, sc, w)
										end
									end
								end
							end
							local r1, r2 = orig_ms(self, entities, dt, a1)
							-- 2026-12-15 迷你地雷防埋地：原版 Minedrop 射线命中物理地面 z≈-0.10m（低于视觉地表 ~0.10m），
							-- 1.0x 地雷靠自身高度露头，缩到 0.4x 后高度仅 ~7cm 会整颗沉进地表下看不见；
							-- 在 position_set 完成后一次性抬升 (1 - sc) * 0.16m，让迷你地雷稳稳贴在视觉地表上清晰可见
							if has_ctx then
								local U = rawget(_G, "Unit")
								local V3 = rawget(_G, "Vector3")
								if type(U) == "table" and V3 and type(U.local_position) == "function" and type(U.teleport_local_position) == "function" then
									for u, ctx in pairs(entities) do
										local st = type(ctx) == "table" and ctx.state or nil
										if type(st) == "table" and st.is_stratagem and st.owner_unit
											and st.position_set and not st.time_to_die and not st.has_exploded
											and not st._hb_mine_z_lifted and unit_alive(u) then
											local sc = G._resolve_strat_scale(u, st, game_st)
											if type(sc) == "number" and sc < 0.97 then
												local ok_p, lp = pcall(U.local_position, u, 0)
												if ok_p and lp and type(lp.z) == "number" then
													local dz = (1.0 - sc) * 0.16
													pcall(U.teleport_local_position, u, 0, V3(lp.x, lp.y, lp.z + dz))
													if w and type(World) == "table" and type(World.update_unit) == "function" then
														pcall(World.update_unit, w, u)
													end
													st._hb_mine_z_lifted = dz
												end
											end
										end
									end
								end
							end
							return r1, r2
						end
						mc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 5a) 红色空袭带（AirstrikeComponent：字段平铺在 st 上，居中对称缩放 + 缩放本体俯冲阴影/特效）
				local asc = rawget(_G, "AirstrikeComponent")
				if type(asc) == "table" and type(asc.update_slaves) == "function" then
					if not rawget(asc, "_hb_cmod_sc_s") then
						local orig_ass = asc.update_slaves
						asc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local off = is_off() and not is_replaying()
								local game_st = (not off) and current_game_state() or nil
								local w = (not off) and type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
										G._scale_state_scalars(st, sc, AIRSTRIKE_FLAT_KEYS, false)
										if sc then
											G._scale_line_spread_once(st, "bomb_offset_increase", "bomb_position", "num_bombs", sc)
											if type(G._scale_stratagem_unit) == "function" then
												G._scale_stratagem_unit(u, sc, w)
											end
										end
									end
								end
							end
							return orig_ass(self, entities, dt, a1)
						end
						asc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 5b) 燃烧炸弹（NapalmstrikeComponent：主从两端均推进轰炸带，火海本身由 SpawnAreaEffectComponent 同步缩放）
				local nsc = rawget(_G, "NapalmstrikeComponent")
				if type(nsc) == "table" then
					local function sync_napalm(entities, world)
						local off = is_off() and not is_replaying()
						local game_st = (not off) and current_game_state() or nil
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" then
								local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
								G._scale_info_table(st, "airstrike_info", sc, NAPALM_KEYS)
								if sc then
									G._scale_line_spread_once(st, "bomb_offset_increase", "bomb_position", "num_bombs", sc, "airstrike_info", "num_bombs")
									if world and type(G._scale_stratagem_unit) == "function" then
										G._scale_stratagem_unit(u, sc, world)
									end
								end
							end
						end
					end
					if type(nsc.update_masters) == "function" and not rawget(nsc, "_hb_cmod_sc_m") then
						local orig_nsm = nsc.update_masters
						nsc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								sync_napalm(entities, nil)
							end
							return orig_nsm(self, entities, dt, a1)
						end
						nsc._hb_cmod_sc_m = true
					end
					if type(nsc.update_slaves) == "function" and not rawget(nsc, "_hb_cmod_sc_s") then
						local orig_nss = nsc.update_slaves
						nsc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								sync_napalm(entities, w)
							end
							return orig_nss(self, entities, dt, a1)
						end
						nsc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 5c) 机枪扫射 / CAS（StrafingrunComponent：缩放 weapon_separation、start_pos/end_pos 扫射长度与俯冲战机阴影）
				local src = rawget(_G, "StrafingrunComponent")
				if type(src) == "table" and type(src.update_slaves) == "function" then
					if not rawget(src, "_hb_cmod_sc_s") then
						local orig_srs = src.update_slaves
						src.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local off = is_off() and not is_replaying()
								local game_st = (not off) and current_game_state() or nil
								local w = (not off) and type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
										G._scale_info_table(st, "strafingrun_info", sc, STRAFING_KEYS)
										if sc then
											G._scale_strafing_endpoints_once(st, sc)
											if type(G._scale_stratagem_unit) == "function" then
												G._scale_stratagem_unit(u, sc, w)
											end
										end
									end
								end
							end
							return orig_srs(self, entities, dt, a1)
						end
						src._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 6) 炮击/烟雾/静电弹幕（ArtilleryComponent：散布直径 diameter + setup_slave 射线回调纯 Lua 入队、主帧安全缩放炮弹模型）
				local arc = rawget(_G, "ArtilleryComponent")
				if type(arc) == "table" then
					if type(arc.setup_slave) == "function" and not rawget(arc, "_hb_cmod_sc_ss") then
						local orig_arss = arc.setup_slave
						G._art_spawn_wrap = function(w, unit_path, ...)
							local su = G._art_orig_spawn(w, unit_path, ...)
							local sc = G._art_cur_sc
							if su and type(sc) == "number" then
								-- 严禁在 PhysX 射线回调内调 Unit.*scale / World.update_unit，仅纯 Lua 入队，交由下一主帧安全缩放！
								local q = G._pending_strike_units
								if type(q) ~= "table" then q = {}; G._pending_strike_units = q end
								q[#q + 1] = { u = su, sc = sc }
							end
							return su
						end
						arc.setup_slave = function(self, unit, ctx, init_data)
							if not G._has_active_scale_context() and not is_replaying() then
								return orig_arss(self, unit, ctx, init_data)
							end
							local pw = rawget(_G, "PhysicsWorld")
							local orig_mr = type(pw) == "table" and rawget(pw, "make_raycast") or nil
							if type(orig_mr) ~= "function" then
								return orig_arss(self, unit, ctx, init_data)
							end
							-- 注意：Stingray C++ PhysicsWorld.make_raycast 按 lua_gettop(L) 解析第 3+ 个参数并直接 lua_tolstring 解引用，
							-- 严禁固定多形参补出尾随 nil，必须用变参 ... 保持与原版调用完全一致的实参个数！
							pw.make_raycast = function(pworld, cb, ...)
								local wrapped_cb = cb
								if type(cb) == "function" then
									wrapped_cb = function(b1, b2, b3, b4, b5, b6)
										local st = type(ctx) == "table" and ctx.state or nil
										local sc = (G._has_active_scale_context() and type(st) == "table") and G._resolve_strat_scale(unit, st, current_game_state()) or nil
										local W = rawget(_G, "World")
										if type(sc) == "number" and type(W) == "table" and type(W.spawn_unit) == "function" and W.spawn_unit ~= G._art_spawn_wrap then
											local orig_sp = W.spawn_unit
											G._art_orig_spawn = orig_sp
											G._art_cur_sc = sc
											W.spawn_unit = G._art_spawn_wrap
											local ok_c, r1, r2 = pcall(cb, b1, b2, b3, b4, b5, b6)
											W.spawn_unit = orig_sp
											G._art_orig_spawn = nil
											G._art_cur_sc = nil
											if not ok_c then return nil end
											return r1, r2
										end
										return cb(b1, b2, b3, b4, b5, b6)
									end
								end
								return orig_mr(pworld, wrapped_cb, ...)
							end
							local ok_s, r1, r2 = pcall(orig_arss, self, unit, ctx, init_data)
							pw.make_raycast = orig_mr
							if not ok_s then
								log("artillery setup_slave err: " .. tostring(r1))
								return nil
							end
							return r1, r2
						end
						arc._hb_cmod_sc_ss = true
					end
					if type(arc.update_masters) == "function" and not rawget(arc, "_hb_cmod_sc_m") then
						local orig_arm = arc.update_masters
						arc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local off = is_off() and not is_replaying()
								local game_st = (not off) and current_game_state() or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
										G._scale_info_table(st, "artillery_info", sc, ARTILLERY_KEYS)
									end
								end
							end
							return orig_arm(self, entities, dt, a1)
						end
						arc._hb_cmod_sc_m = true
					end
				else
					ok_all = false
				end

				-- 7) 轨道炮/撕裂者核弹/导弹弹幕/轨道激光（TargetedStrikeComponent：
				--    ① setup_slave 拦截射线回调，核弹/轨道炮/炮击弹头生成第 0 帧立刻同步缩放模型；
				--    ② command_slave("spawn_strike") 缩放散布 offset；
				--    ③ update_slaves 对所有 strike_units[i].unit 幂等保底缩放）
				local tsc = rawget(_G, "TargetedStrikeComponent")
				if type(tsc) == "table" then
					local function scale_existing_strike_offsets_once(st, sc)
						if type(st.strike_units) ~= "table" or #st.strike_units == 0 then return end
						local init_tbl = G._strat_inited
						if type(init_tbl) ~= "table" then
							init_tbl = setmetatable({}, { __mode = "k" })
							G._strat_inited = init_tbl
						end
						if init_tbl[st.strike_units] then return end
						init_tbl[st.strike_units] = true
						local V3A = rawget(_G, "Vector3Aux")
						local V3 = rawget(_G, "Vector3")
						if type(V3A) ~= "table" or type(V3A.unbox) ~= "function" or type(V3A.box) ~= "function"
							or (type(V3) ~= "table" and type(V3) ~= "function") then
							return
						end
						for i = 1, #st.strike_units do
							local su = st.strike_units[i]
							if type(su) == "table" and su.offset then
								local ok_o, vo = pcall(V3A.unbox, su.offset)
								if ok_o and vo and type(vo.x) == "number" then
									pcall(V3A.box, su.offset, V3(vo.x * sc, vo.y * sc, vo.z))
								end
							end
						end
					end
					local function scale_spawned_strike_models(st, sc)
						if type(st.strike_units) ~= "table" or type(G._scale_strike_spawned_unit) ~= "function" then return end
						for i = 1, #st.strike_units do
							local entry = st.strike_units[i]
							local su = type(entry) == "table" and entry.unit or nil
							if su and unit_alive(su) then
								G._scale_strike_spawned_unit(su, sc)
							end
						end
					end
					local function sync_targeted(entities, is_slave)
						local off = is_off() and not is_replaying()
						local game_st = (not off) and current_game_state() or nil
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" then
								local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
								G._scale_info_table(st, "targeted_strike_info", sc, TARGETED_KEYS, "targeted_units")
								if sc and is_slave then
									scale_existing_strike_offsets_once(st, sc)
									scale_spawned_strike_models(st, sc)
								end
							end
						end
					end
					-- 注意：绝对不在 TargetedStrikeComponent.setup_slave 的 PhysX 射线回调里改缩放（会触发引擎写锁硬闪退！），
					-- 由正常主循环 update_slaves 在弹头生成后的下一帧（7ms 后，仍在高空）安全调 Unit.set_local_scale 缩放模型。
					if type(tsc.command_slave) == "function" and not rawget(tsc, "_hb_cmod_sc_cs") then
						local orig_tscs = tsc.command_slave
						tsc.command_slave = function(self, unit, ctx, cmd, data, a5)
							local scaled_before = false
							if cmd == "spawn_strike" and G._has_active_scale_context()
								and type(ctx) == "table" and type(ctx.state) == "table" then
								local st = ctx.state
								local ow = (type(data) == "table" and data.owner_unit) or st.owner_unit
								if ow and not st.owner_unit then st.owner_unit = ow end
								local sc = G._resolve_strat_scale(unit, st, current_game_state())
								if sc then
									G._scale_info_table(st, "targeted_strike_info", sc, TARGETED_KEYS, "targeted_units")
									scaled_before = true
								end
							end
							local r1, r2 = orig_tscs(self, unit, ctx, cmd, data, a5)
							if scaled_before and type(ctx) == "table" and type(ctx.state) == "table"
								and type(ctx.state.strike_units) == "table" and type(G._strat_inited) == "table" then
								-- 标记本次 spawn_strike 已按缩放后 offset_min/max 采样，防止 update_slaves 二次累乘
								G._strat_inited[ctx.state.strike_units] = true
							end
							return r1, r2
						end
						tsc._hb_cmod_sc_cs = true
					end
					if type(tsc.update_masters) == "function" and not rawget(tsc, "_hb_cmod_sc_m") then
						local orig_tsm = tsc.update_masters
						tsc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								sync_targeted(entities, false)
							end
							return orig_tsm(self, entities, dt, a1)
						end
						tsc._hb_cmod_sc_m = true
					end
					if type(tsc.update_slaves) == "function" and not rawget(tsc, "_hb_cmod_sc_s") then
						local orig_tss = tsc.update_slaves
						tsc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								sync_targeted(entities, true)
							end
							return orig_tss(self, entities, dt, a1)
						end
						tsc._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 7b) 近距空中支援导弹（SpawnUnitComponent：将召唤出的反坦克追踪导弹同步按呼叫者体型缩放）
				local suc = rawget(_G, "SpawnUnitComponent")
				if type(suc) == "table" and type(suc.update_masters) == "function" then
					if not rawget(suc, "_hb_cmod_sc_m") then
						local orig_sucm = suc.update_masters
						G._suc_spawn_wrap = function(sp_self, unit_path, pos, rot, a4, init_data)
							local proj = G._suc_orig_spawn(sp_self, unit_path, pos, rot, a4, init_data)
							if proj and type(init_data) == "table" and init_data.owner_unit and type(G._player_target_scale) == "function" then
								local sc = G._player_target_scale(current_game_state(), init_data.owner_unit)
								if type(sc) == "number" then
									G.proj_scale[proj] = { s = sc, t = now_sec(), permanent = true }
								end
							end
							return proj
						end
						suc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil and G._has_active_scale_context()
								and type(self) == "table" and type(self.entity_spawner) == "table"
								and type(self.entity_spawner.spawn_entity) == "function"
								and self.entity_spawner.spawn_entity ~= G._suc_spawn_wrap then
								local sp = self.entity_spawner
								local orig_sp = sp.spawn_entity
								local own_sp = rawget(sp, "spawn_entity")
								G._suc_orig_spawn = orig_sp
								sp.spawn_entity = G._suc_spawn_wrap
								local ok_su, r1, r2 = pcall(orig_sucm, self, entities, dt, a1)
								sp.spawn_entity = own_sp
								G._suc_orig_spawn = nil
								if not ok_su then
									log("spawn_unit update_masters err: " .. tostring(r1))
									return nil
								end
								return r1, r2
							end
							return orig_sucm(self, entities, dt, a1)
						end
						suc._hb_cmod_sc_m = true
					end
				end

				-- 7c) 地狱火核弹（HellbombComponent：保底按呼叫者体型缩放，兼顾非空投仓路径与回放）
				local hbc = rawget(_G, "HellbombComponent")
				if type(hbc) == "table" and type(hbc.update_slaves) == "function" then
					if not rawget(hbc, "_hb_cmod_sc_s") then
						local orig_hbs = hbc.update_slaves
						hbc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil and G._has_active_scale_context() then
								local game_st = current_game_state()
								local w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = G._resolve_strat_scale(u, st, game_st)
										if sc and type(G._scale_stratagem_unit) == "function" then
											G._scale_stratagem_unit(u, sc, w)
										end
									end
								end
							end
							return orig_hbs(self, entities, dt, a1)
						end
						hbc._hb_cmod_sc_s = true
					end
				end

				-- 8) 持续区域效果（SpawnAreaEffectComponent：火海/静电减速场/烟雾区/毒气区半径 + 视觉缩放，标记 _hb_area_scaled 防二次累乘）
				local sae = rawget(_G, "SpawnAreaEffectComponent")
				if type(sae) == "table" and type(sae.update_slaves) == "function" then
					if not rawget(sae, "_hb_cmod_sc_s") then
						local orig_saes = sae.update_slaves
						sae.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local off = is_off() and not is_replaying()
								local game_st = (not off) and current_game_state() or nil
								local w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								for u, ctx in pairs(entities) do
									local st = type(ctx) == "table" and ctx.state or nil
									if type(st) == "table" then
										local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
										if sc and type(G._scale_stratagem_unit) == "function" then
											G._scale_stratagem_unit(u, sc, w)
										end
										G._scale_info_table(st, "explosive_info", sc, AREA_EXPL_KEYS, "area_expl")
										G._scale_info_table(st, "field_info", sc, AREA_FIELD_KEYS)
									end
								end
							end
							return orig_saes(self, entities, dt, a1)
						end
						sae._hb_cmod_sc_s = true
					end
				else
					ok_all = false
				end

				-- 8b) 背包无人机（DroneComponent：AD-289 天使 / AD-334 护卫犬，体型 + 索敌半径 check_for_target_radius 按持有者体型双向等比例缩放）
				local drc = rawget(_G, "DroneComponent")
				if type(drc) == "table" then
					G._DRONE_RADIUS_KEYS = G._DRONE_RADIUS_KEYS or { "check_for_target_radius" }
					local function sync_drones(entities, world, is_slave)
						local off = is_off() and not is_replaying()
						local game_st = (not off) and current_game_state() or nil
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" then
								local sc = (not off) and G._resolve_strat_scale(u, st, game_st) or nil
								if sc and is_slave and type(G._scale_stratagem_unit) == "function" then
									G._scale_stratagem_unit(u, sc, world)
								end
								G._scale_state_scalars(st, sc, G._DRONE_RADIUS_KEYS, false)
							end
						end
					end
					if type(drc.update_masters) == "function" and not rawget(drc, "_hb_cmod_sc_m") then
						local orig_drm = drc.update_masters
						drc.update_masters = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								sync_drones(entities, nil, false)
							end
							return orig_drm(self, entities, dt, a1)
						end
						drc._hb_cmod_sc_m = true
					end
					if type(drc.update_slaves) == "function" and not rawget(drc, "_hb_cmod_sc_s") then
						local orig_drs = drc.update_slaves
						drc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" and next(entities) ~= nil
								and (G._has_active_scale_context() or next(G._strat_orig) ~= nil) then
								local w = type(G._resolve_game_world) == "function" and G._resolve_game_world(type(self) == "table" and self.world_proxy or nil) or nil
								sync_drones(entities, w, true)
							end
							return orig_drs(self, entities, dt, a1)
						end
						drc._hb_cmod_sc_s = true
					end
				end

				-- 9) 补给箱掉落与玩家丢弃的支援武器 / 背包拾取物（WeaponPickupComponent / BackpackPickupComponent）：
				--    规则：谁丢的（换枪顶掉 / 死亡掉落），落地拾取物就是谁的体型；小体型丢下=小、大体型捡起再丢下=大、1.0x 队友捡起再丢下=1.0x；
				--    刚从补给箱掉出时跟呼叫者体型。仅缩放直接视觉子节点（严禁碰带动态 master_actors 的根节点 0，防 PhysX 崩溃；主客机/回放对称）。
				local function resolve_pickup_dropper_scale(u, st, has_crates, crates, now)
					local U = rawget(_G, "Unit")
					if type(U) ~= "table" or type(U.world_position) ~= "function" then return nil, false end
					local ok_p, pos = pcall(U.world_position, u, 0)
					if not (ok_p and pos and type(pos.x) == "number") then return nil, false end
					local function match_crate(max_d2, max_age)
						if not has_crates then return nil end
						local best_sc, best_d2 = nil, max_d2
						for ci = 1, #crates do
							local c = crates[ci]
							if (now - (c.t or 0)) <= max_age then
								local dx = pos.x - c.x
								local dy = pos.y - c.y
								local d2 = dx * dx + dy * dy
								if d2 <= best_d2 then
									best_d2 = d2
									best_sc = c.sc
								end
							end
						end
						return best_sc
					end
					-- 刚从补给箱生成时初始 enabled==false 且贴紧箱心（<0.9m），优先按补给箱呼叫者体型；
					-- 玩家主动/死亡丢弃时初始 enabled==true 且落在角色前方 ~1m，优先按丢弃者体型！
					if type(st) == "table" and not st.enabled then
						local csc = match_crate(3.24, 8.0)
						if csc then return csc, true end
					else
						local csc_tight = match_crate(0.81, 6.0) -- 0.9m
						if csc_tight then return csc_tight, true end
					end
					-- 按丢弃者角色匹配（优先同 EntityAux.owner 精确对齐联机丢弃者，其次按 3.0m 内最近角色）
					local ea = rawget(_G, "EntityAux")
					local u_owner = nil
					if type(ea) == "table" and type(ea.owner) == "function" then
						local ok_o, ow = pcall(ea.owner, u)
						if ok_o then u_owner = ow end
					end
					local st_game = current_game_state()
					local best_av, best_d2, best_same = nil, 9.0, false -- 3.0m
					local function consider_av(av)
						if not av or not unit_alive(av) then return end
						local ok_ap, apos = pcall(U.world_position, av, 0)
						if not (ok_ap and apos and type(apos.x) == "number") then return end
						local dx = pos.x - apos.x
						local dy = pos.y - apos.y
						local d2 = dx * dx + dy * dy
						if d2 > 9.0 then return end
						local same = false
						if u_owner ~= nil and type(ea) == "table" and type(ea.owner) == "function" then
							local ok_ao, aow = pcall(ea.owner, av)
							if ok_ao and aow == u_owner then same = true end
						end
						if (same and not best_same) or (same == best_same and d2 < best_d2) then
							best_av, best_d2, best_same = av, d2, same
						end
					end
					if type(st_game) == "table" and type(st_game.players) == "table" then
						for i = 1, #st_game.players do
							local pl = st_game.players[i]
							local av = type(pl) == "table" and pl.avatar or nil
							if av then consider_av(av) end
						end
					end
					if type(G.scaled_units) == "table" then
						for su in pairs(G.scaled_units) do
							if is_player_unit(su) then consider_av(su) end
						end
					end
					if best_av then
						local dsc = type(G._player_target_scale) == "function" and G._player_target_scale(st_game, best_av) or nil
						if type(dsc) == "number" and math.abs(dsc - 1.0) > 0.03 then
							return dsc, true
						end
						-- 明确命中 1.0x 正常体型玩家丢弃：返回 nil, true 锁定为原版 1.0x，不回退到旁边缩放箱子
						return nil, true
					end
					local csc_fb = match_crate(3.24, 8.0)
					if csc_fb then return csc_fb, true end
					return nil, false
				end
				local function sync_pickup_scales(entities)
					local pk = G.scaled_pickups
					if type(pk) ~= "table" then pk = {}; G.scaled_pickups = pk end
					local crates = G._pending_crate_spawns
					local has_crates = type(crates) == "table" and #crates > 0
					if not has_crates and next(pk) == nil and next(G.scaled_units) == nil then return end
					local U = rawget(_G, "Unit")
					local V3 = rawget(_G, "Vector3")
					local sc_ch = G._scale_children
					if type(U) ~= "table" or not V3 or type(sc_ch) ~= "function" then return end
					local now = now_sec()
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						local rec = pk[u]
						if rec == nil and unit_alive(u) then
							local sc_found = resolve_pickup_dropper_scale(u, st, has_crates, crates, now)
							if type(sc_found) == "number" then
								rec = { s = sc_found, done = false }
								pk[u] = rec
							else
								pk[u] = false
							end
						end
						if type(rec) == "table" and not rec.done and type(st) == "table" and st.enabled and unit_alive(u) then
							local sc = rec.s
							local ok_c, hit = pcall(sc_ch, u, V3(sc, sc, sc), rec)
							if ok_c and (hit or 0) == 0 and not has_live_physx_actor(u) and type(U.set_local_scale) == "function" then
								pcall(U.set_local_scale, u, 0, V3(sc, sc, sc))
								hit = 1
							end
							rec.verify = (rec.verify or 0) + 1
							if (ok_c and (hit or 0) > 0 and rec.verify >= 2) or rec.verify >= 3 then
								rec.done = true
							end
						end
					end
				end
				-- 主控端精确挂钩 InventoryComponent.drop_weapon / drop_backpack：
				-- 直接绑定丢弃者体型到新生成的 pickup unit（避免邻近补给箱或队友站在一起时的距离歧义）
				local invc = rawget(_G, "InventoryComponent")
				if type(invc) == "table" and not rawget(invc, "_hb_cmod_drop_pk") then
					for _, dfn in ipairs({ "drop_weapon", "drop_backpack" }) do
						local orig_drop = invc[dfn]
						if type(orig_drop) == "function" then
							invc[dfn] = function(self, unit, ctx, ...)
								local sp = type(self) == "table" and self.entity_spawner or nil
								local orig_se = type(sp) == "table" and sp.spawn_entity or nil
								if type(orig_se) ~= "function" or not G._has_active_scale_context() or not unit or not unit_alive(unit) then
									return orig_drop(self, unit, ctx, ...)
								end
								local dsc = type(G._player_target_scale) == "function" and G._player_target_scale(current_game_state(), unit) or nil
								local pk = G.scaled_pickups
								if type(pk) ~= "table" then pk = {}; G.scaled_pickups = pk end
								sp.spawn_entity = function(sp_self, path, ...)
									local spawned = orig_se(sp_self, path, ...)
									if spawned and unit_alive(spawned) then
										if type(dsc) == "number" and math.abs(dsc - 1.0) > 0.03 then
											pk[spawned] = { s = dsc, done = false }
										else
											pk[spawned] = false
										end
									end
									return spawned
								end
								local ok_d, r1, r2 = pcall(orig_drop, self, unit, ctx, ...)
								sp.spawn_entity = orig_se
								if not ok_d then error(r1) end
								return r1, r2
							end
						end
					end
					invc._hb_cmod_drop_pk = true
				elseif type(invc) ~= "table" then
					ok_all = false
				end
				for _, pkname in ipairs({ "WeaponPickupComponent", "BackpackPickupComponent" }) do
					local pkc = rawget(_G, pkname)
					if type(pkc) == "table" and type(pkc.update_slaves) == "function" then
						if not rawget(pkc, "_hb_cmod_pk_sc") then
							local orig_pks = pkc.update_slaves
							pkc.update_slaves = function(self, entities, dt, a1)
								local r1, r2 = orig_pks(self, entities, dt, a1)
								if type(entities) == "table" and next(entities) ~= nil and G._has_active_scale_context() then
									sync_pickup_scales(entities)
								end
								return r1, r2
							end
							pkc._hb_cmod_pk_sc = true
						end
					else
						ok_all = false
					end
				end
				return ok_all
			end
		end
		if not G._install_stratagem_scale_hooks() then all_done = false end

		-- 10d. 载具同步缩放（EXO-44/48/51 机甲、MC-109 摩托车、M5 APC、M5-32 HAV、TD-110 壁垒、AT-47）：
		--      按呼叫者体型出生时永久锁定（换人驾驶不变形），含死亡 2 帧防崩复位、四轮贴地与车轮转速补偿、
		--      机甲导弹安全高度与隔离、混编局放大载具宽容上车与受阻下车脱困。
		if type(G._install_vehicle_scale_hooks) ~= "function" then
			local VEH_INFO_KEYS = { "explosion_offset" }

			G._register_scaled_vehicle = function(veh, sc, world)
				if not veh or not unit_alive(veh) or type(sc) ~= "number" then return false end
				local vt = G.scaled_vehicles
				if type(vt) ~= "table" then vt = {}; G.scaled_vehicles = vt end
				if type(G.ragdoll_units) == "table" and G.ragdoll_units[veh] then
					vt[veh] = false
					return false
				end
				-- 检查是否已死
				local ea = rawget(_G, "EntityAux")
				if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
					local ok_hh, has_h = pcall(ea.has_component, veh, "health")
					if ok_hh and has_h == true then
						local ok_hs, hst = pcall(ea.state, veh, "health")
						if ok_hs and type(hst) == "table" and hst.is_dead == true then
							vt[veh] = false
							return false
						end
					end
				end
				sc = clamp(sc, 0.4, 3.0)
				if math.abs(sc - 1.0) <= 0.03 then
					vt[veh] = false
					return false
				end
				vt[veh] = sc
				local app = G._veh_scale_applied
				if type(app) == "table" and app[veh] == sc then
					local U = rawget(_G, "Unit")
					if type(U) ~= "table" or type(U.local_scale) ~= "function" then return true end
					local ok_l, ls = pcall(U.local_scale, veh, 0)
					if ok_l and ls and type(ls.x) == "number" and math.abs(ls.x - sc) < 0.02 then
						return true
					end
				end
				if has_dynamic_physx_actor(veh) then
					if type(app) == "table" then app[veh] = false end
					return false
				end
				local ok = (type(G._scale_hellpod_unit) == "function") and G._scale_hellpod_unit(veh, sc, world) or false
				if ok then
					if type(app) == "table" then app[veh] = sc end
					if type(G._ever_scaled_ragdoll_guard) == "table" then
						G._ever_scaled_ragdoll_guard[veh] = true
					end
				end
				return ok
			end

			-- 缩放 APC / Bike 的 4 轮地面探测偏移 wheel_offsets[1..4]（记原值防二次累乘，关闭时可还原）
			G._sync_vehicle_wheels = function(st, sc)
				if type(st) ~= "table" or type(st.wheel_offsets) ~= "table" then return end
				local V3A = rawget(_G, "Vector3Aux")
				local V3 = rawget(_G, "Vector3")
				if type(V3A) ~= "table" or type(V3A.unbox) ~= "function" or type(V3A.box) ~= "function"
					or (type(V3) ~= "table" and type(V3) ~= "function") then
					return
				end
				local orig_map = G._veh_orig
				if type(orig_map) ~= "table" then
					orig_map = setmetatable({}, { __mode = "k" })
					G._veh_orig = orig_map
				end
				local rec = orig_map[st]
				if not rec then rec = {}; orig_map[st] = rec end
				local wrec = rec.wheels
				if not wrec then
					local bases = {}
					for i = 1, 4 do
						local wo = st.wheel_offsets[i]
						if wo then
							local ok_u, vo = pcall(V3A.unbox, wo)
							if ok_u and vo and type(vo.x) == "number" then
								bases[i] = { vo.x, vo.y, vo.z }
							end
						end
					end
					wrec = { bases = bases, sc = 1.0 }
					rec.wheels = wrec
				end
				local want = sc or 1.0
				if wrec.sc == want then return end
				for i = 1, 4 do
					local b = wrec.bases[i]
					local wo = st.wheel_offsets[i]
					if b and wo then
						pcall(V3A.box, wo, V3(b[1] * want, b[2] * want, b[3] * want))
					end
				end
				wrec.sc = want
			end

			G._match_pending_vehicle_beacon = function(veh)
				local list = G._pending_veh_beacons
				if type(list) ~= "table" or #list == 0 then return nil end
				local U = rawget(_G, "Unit")
				if type(U) ~= "table" or type(U.world_position) ~= "function" then return nil end
				local ok_p, pos = pcall(U.world_position, veh, 0)
				if not (ok_p and pos and type(pos.x) == "number") then return nil end
				local now = now_sec()
				-- 原版 SpawnManager:queue_spawn("spawn_check_stratagem") 螺旋找平地常偏离信标 5~15m+（实测摩托 5.04m / APC 9.94m），
				-- 放宽至 24.0m 并择近匹配（含 1.0× 普通潜兵信标，混编局互不串味）
				local best_i, best_d2 = nil, 576.0 -- 24.0m
				for i = #list, 1, -1 do
					local b = list[i]
					if not b.used and (now - (b.t or 0)) <= 15.0 then
						local dx = pos.x - b.x
						local dy = pos.y - b.y
						local d2 = dx * dx + dy * dy
						if d2 <= best_d2 then
							best_d2 = d2
							best_i = i
						end
					end
				end
				if best_i then
					local b = list[best_i]
					b.used = true
					return b.sc
				end
				return nil
			end

			-- 混编局与全部缩放载具（AT-47 / EXO-44/48/51 机甲 / M5 APC / M5-32 HAV / TD-110 壁垒 / MC-109 摩托车）及地狱火（Hellbomb）宽容交互辅助：
			-- 在 InteractorComponent.overlap_callback 返回前执行，绝不被异步物理回调清空；
			-- 兼容放大（>1.0×）、缩小迷你（<1.0×）及混编局（巨人用原版 / 正常人用巨型），按 2D 水平距离精确择近，免疫缩放 Z 轴抬高！
			G._try_scaled_vehicle_interact = function(u, st)
				if not u or not unit_alive(u) or type(st) ~= "table" or not st.enabled or st.interactable_unit ~= nil then return end
				local psc = (type(G.scaled_units) == "table" and type(G.scaled_units[u]) == "number") and G.scaled_units[u] or 1.0
				local has_sveh = type(G.scaled_vehicles) == "table" and next(G.scaled_vehicles) ~= nil
				local has_sstrat = type(G.scaled_stratagems) == "table" and next(G.scaled_stratagems) ~= nil
				local p_scaled = math.abs(psc - 1.0) > 0.15
				if not has_sveh and not has_sstrat and not p_scaled then return end
				local U = rawget(_G, "Unit")
				local ea = rawget(_G, "EntityAux")
				if type(U) ~= "table" or type(U.world_position) ~= "function" or type(U.actor) ~= "function"
					or type(ea) ~= "table" or type(ea.has_component) ~= "function" or type(ea.state) ~= "function" then
					return
				end
				local ok_pp, ppos = pcall(U.world_position, u, 0)
				if not (ok_pp and ppos and type(ppos.x) == "number") then return end
				local A = rawget(_G, "Actor")
				local has_apos = type(A) == "table" and type(A.position) == "function"
				local lsm = rawget(_G, "LuaSettingsManager")
				local has_lsm = type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function"
				local best_u, best_act, best_d2, best_ist, best_comp = nil, nil, math.huge, nil, nil
				local function check_veh(veh, vsc)
					local v_is_scaled = type(vsc) == "number" and math.abs(vsc - 1.0) > 0.03
					if not v_is_scaled and not p_scaled then return end
					if not unit_alive(veh) then return end
					local eff_sc = math.max(type(vsc) == "number" and vsc or 1.0, psc, 1.0)
					local ok_hh, has_h = pcall(ea.has_component, veh, "health")
					if ok_hh and has_h == true then
						local ok_hs, hst = pcall(ea.state, veh, "health")
						if ok_hs and type(hst) == "table" and hst.is_dead == true then return end
					end
					local ok_vp, vpos = pcall(U.world_position, veh, 0)
					if not (ok_vp and vpos and type(vpos.x) == "number") then return end
					local base_rad = 2.0
					if has_lsm then
						local ok_set, vset = pcall(lsm.get_settings_by_unit, lsm, veh)
						if ok_set and type(vset) == "table" and type(vset.unit_radius) == "number" and vset.unit_radius > 0 then
							base_rad = vset.unit_radius
						end
					end
					local dx = ppos.x - vpos.x
					local dy = ppos.y - vpos.y
					local d2 = dx * dx + dy * dy
					-- 粗筛按载具实际半径（APC/HAV/摩托=2.5m、坦克/机甲=2.0m）自适应放宽，覆盖 2.5× 长车身车头/车尾/双侧门
					local broad_r = (base_rad + 2.8) * eff_sc
					if d2 > broad_r * broad_r then return end
					local ok_hs, has_s = pcall(ea.has_component, veh, "seat")
					if not (ok_hs and has_s == true) then return end
					local ok_ss, ss = pcall(ea.state, veh, "seat")
					if not (ok_ss and type(ss) == "table" and ss.enabled == true and type(ss.seat_info) == "table") then return end
					local seat_r = 2.4 * eff_sc
					local seat_r2 = seat_r * seat_r
					local seated = ss.seated_units or {}
					for si = 1, #ss.seat_info do
						local sinfo = ss.seat_info[si]
						if seated[si] == nil and type(sinfo) == "table" and sinfo.actor then
							local ok_a, act = pcall(U.actor, veh, sinfo.actor)
							if ok_a and act ~= nil then
								local ok_ci = true
								if type(ss.can_interact) == "function" then
									local ok_c, can_i = pcall(ss.can_interact, u, act)
									ok_ci = ok_c and can_i == true
								end
								if ok_ci then
									local sd2 = d2
									local in_range = (d2 <= seat_r2)
									if has_apos then
										local ok_ap, apos = pcall(A.position, act)
										if ok_ap and apos and type(apos.x) == "number" then
											local adx = ppos.x - apos.x
											local ady = ppos.y - apos.y
											sd2 = adx * adx + ady * ady
											in_range = (sd2 <= seat_r2)
										end
									end
									if in_range and sd2 < best_d2 then
										best_u = veh
										best_act = act
										best_d2 = sd2
										best_ist = ss
										best_comp = "seat"
									end
								end
							end
						end
					end
				end
				local function check_hellbomb(hb, hsc, hb_ctx)
					if not hb or not unit_alive(hb) then return end
					local hb_sc = type(hsc) == "number" and hsc or nil
					if hb_sc == nil and type(U.local_scale) == "function" then
						local ok_ls, ls = pcall(U.local_scale, hb, 0)
						if ok_ls and ls and type(ls.x) == "number" then hb_sc = ls.x end
					end
					if type(hb_sc) ~= "number" then hb_sc = 1.0 end
					local hb_is_scaled = math.abs(hb_sc - 1.0) > 0.03
					if not hb_is_scaled and not p_scaled then return end
					local ok_hh, has_h = pcall(ea.has_component, hb, "health")
					if ok_hh and has_h == true then
						local ok_hs, hst = pcall(ea.state, hb, "health")
						if ok_hs and type(hst) == "table" and hst.is_dead == true then return end
					end
					local hbs = (type(hb_ctx) == "table" and type(hb_ctx.state) == "table") and hb_ctx.state or nil
					if not hbs then
						local ok_hc, has_hb = pcall(ea.has_component, hb, "hellbomb")
						if not (ok_hc and has_hb == true) then return end
						local ok_st, st_hb = pcall(ea.state, hb, "hellbomb")
						if ok_st and type(st_hb) == "table" then hbs = st_hb end
					end
					if type(hbs) ~= "table" or hbs.enabled ~= true
						or hbs.is_armed == true or hbs.has_exploded == true
						or hbs.was_dead == true or hbs.time_to_die == true then
						return
					end
					local ok_hp, hpos = pcall(U.world_position, hb, 0)
					if not (ok_hp and hpos and type(hpos.x) == "number") then return end
					local eff_sc = math.max(hb_sc, psc, 1.0)
					local dx = ppos.x - hpos.x
					local dy = ppos.y - hpos.y
					local d2 = dx * dx + dy * dy
					local broad_r = (2.4 + 1.5) * eff_sc
					if d2 > broad_r * broad_r then return end
					local hb_r = 2.4 * eff_sc
					local hb_r2 = hb_r * hb_r
					local act = nil
					local ok_ia, iact = pcall(U.actor, hb, "c_interact")
					if ok_ia and iact ~= nil then
						if type(hbs.can_interact) ~= "function" then
							act = iact
						else
							local ok_c, can_i = pcall(hbs.can_interact, u, iact)
							if ok_c and can_i == true then act = iact end
						end
					end
					if not act and type(U.num_actors) == "function" then
						local ok_na, na = pcall(U.num_actors, hb)
						if ok_na and type(na) == "number" and na > 0 then
							for ai = 0, na - 1 do
								local ok_a, cand = pcall(U.actor, hb, ai)
								if ok_a and cand ~= nil then
									local ok_ci = true
									if type(hbs.can_interact) == "function" then
										local ok_c, can_i = pcall(hbs.can_interact, u, cand)
										ok_ci = ok_c and can_i == true
									end
									if ok_ci then
										act = cand
										break
									end
								end
							end
						end
					end
					if not act then
						local ok_a0, cand0 = pcall(U.actor, hb, 0)
						if ok_a0 and cand0 ~= nil then
							local ok_ci = true
							if type(hbs.can_interact) == "function" then
								local ok_c, can_i = pcall(hbs.can_interact, u, cand0)
								ok_ci = ok_c and can_i == true
							end
							if ok_ci then act = cand0 end
						end
					end
					if not act then return end
					local sd2 = d2
					if has_apos then
						local ok_ap, apos = pcall(A.position, act)
						if ok_ap and apos and type(apos.x) == "number" then
							local adx = ppos.x - apos.x
							local ady = ppos.y - apos.y
							local ad2 = adx * adx + ady * ady
							if ad2 < sd2 then sd2 = ad2 end
						end
					end
					if sd2 <= hb_r2 and sd2 < best_d2 then
						best_u = hb
						best_act = act
						best_d2 = sd2
						best_ist = hbs
						best_comp = (type(hbs.component_name) == "string" and hbs.component_name ~= "") and hbs.component_name or "hellbomb"
					end
				end
				local seen = nil
				if has_sveh then
					for veh, sc in pairs(G.scaled_vehicles) do
						if type(sc) == "number" then
							check_veh(veh, sc)
							if p_scaled then
								seen = seen or {}
								seen[veh] = true
							end
						end
					end
				end
				local gst = current_game_state()
				local em = type(gst) == "table" and gst.entity_manager or nil
				local has_em_slaves = type(em) == "table" and type(em.get_slave_entities) == "function"
				if p_scaled and has_em_slaves then
					local ok_ve, vehs = pcall(em.get_slave_entities, em, "vehicle")
					if ok_ve and type(vehs) == "table" then
						for veh in pairs(vehs) do
							if not (seen and seen[veh]) then
								local vsc = type(G.scaled_vehicles) == "table" and G.scaled_vehicles[veh] or 1.0
								check_veh(veh, vsc)
							end
						end
					end
				end
				local seen_hb = nil
				if has_em_slaves then
					local ok_he, hbs = pcall(em.get_slave_entities, em, "hellbomb")
					if ok_he and type(hbs) == "table" then
						for hb, hb_ctx in pairs(hbs) do
							local hsc = (type(G.scaled_stratagems) == "table" and type(G.scaled_stratagems[hb]) == "number") and G.scaled_stratagems[hb] or nil
							check_hellbomb(hb, hsc, hb_ctx)
							if has_sstrat then
								seen_hb = seen_hb or {}
								seen_hb[hb] = true
							end
						end
					end
				end
				if has_sstrat then
					for su, sc in pairs(G.scaled_stratagems) do
						if type(sc) == "number" and not (seen_hb and seen_hb[su]) then
							check_hellbomb(su, sc, nil)
						end
					end
				end
				if best_u and best_act and best_comp then
					st.interactable_unit = best_u
					st.interactable_actor = best_act
					st.interactable_component = best_comp
					local V3A = rawget(_G, "Vector3Aux")
					if type(V3A) == "table" and type(V3A.box) == "function" and type(st.interactable_actor_position) == "table" then
						local ok_ap, apos = false, nil
						if has_apos then
							ok_ap, apos = pcall(A.position, best_act)
						end
						if ok_ap and apos then
							pcall(V3A.box, st.interactable_actor_position, apos)
						else
							local ok_up, upos = pcall(U.world_position, best_u, 0)
							if ok_up and upos then pcall(V3A.box, st.interactable_actor_position, upos) end
						end
					end
					-- 照原版 InteractorComponent.overlap_callback:204-233 同步写入交互参数（仅当无 on_interact 时）
					if type(best_ist) == "table" and not best_ist.on_interact then
						st.interact_event = best_ist.interact_event or nil
						st.interact_time = best_ist.interact_time or 0
						st.interact_speed = best_ist.interact_speed or 1
						st.interact_collision_enabled = best_ist.interact_collision_enabled ~= false
						st.interact_target_state = best_ist.interact_target_state or nil
					end
				end
			end

			-- 区分载具真正死亡动画 vs 机甲落地正常蹲下待机动画 "deactivate"（绝不可把活机甲落地待机当死亡缩回 1.0×！）
			G._is_vehicle_death_anim = function(unit, ev)
				if ev == "death" then return true end
				if ev == "deactivate" and unit and unit_alive(unit) then
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
						local ok_hh, has_h = pcall(ea.has_component, unit, "health")
						if ok_hh and has_h == true then
							local ok_hs, hst = pcall(ea.state, unit, "health")
							if ok_hs and type(hst) == "table" and hst.is_dead == true then
								return true
							end
						end
					end
				end
				return false
			end

			G._install_vehicle_scale_hooks = function()
				local ok_all = true

				-- 1) VehicleComponent.setup_master（房主直读 init_data.owner_unit 零距离误差锁定）
				--    + setup_slave（客机/回放第 0 帧 spawn 演出前按 24m 信标抢先缩放）+ update_slaves + rpc_animation_event
				local vc = rawget(_G, "VehicleComponent")
				if type(vc) == "table" then
					if type(vc.setup_master) == "function" and not rawget(vc, "_hb_cmod_vsc_sm") then
						local orig_vsm = vc.setup_master
						vc.setup_master = function(self, unit, ctx, init_data, a4)
							local wp = type(self) == "table" and self.world_proxy or nil
							local world = nil
							local direct_sc = nil
							if unit and unit_alive(unit) and (not is_off() or is_replaying()) and G._has_active_scale_context()
								and type(init_data) == "table" and init_data.owner_unit
								and unit_alive(init_data.owner_unit) and is_player_unit(init_data.owner_unit)
								and type(G._player_target_scale) == "function" then
								local osc = G._player_target_scale(current_game_state(), init_data.owner_unit)
								direct_sc = (type(osc) == "number") and osc or 1.0
								G._match_pending_vehicle_beacon(unit)
								world = type(G._resolve_game_world) == "function" and G._resolve_game_world(wp) or nil
								G._register_scaled_vehicle(unit, direct_sc, world)
							end
							local r1, r2 = orig_vsm(self, unit, ctx, init_data, a4)
							if type(direct_sc) == "number" and unit and unit_alive(unit) then
								G._register_scaled_vehicle(unit, direct_sc, world)
							end
							return r1, r2
						end
						vc._hb_cmod_vsc_sm = true
					end
					if type(vc.setup_slave) == "function" and not rawget(vc, "_hb_cmod_vsc_ss") then
						local orig_vss = vc.setup_slave
						vc.setup_slave = function(self, unit, ctx, a3, a4)
							local wp = type(self) == "table" and self.world_proxy or nil
							local world = nil
							local matched = nil
							if unit and unit_alive(unit) and (not is_off() or is_replaying()) and G._has_active_scale_context() then
								local vt = G.scaled_vehicles
								if not (type(vt) == "table" and vt[unit] ~= nil) then
									matched = G._match_pending_vehicle_beacon(unit)
									if type(matched) == "number" then
										world = type(G._resolve_game_world) == "function" and G._resolve_game_world(wp) or nil
										G._register_scaled_vehicle(unit, matched, world)
									end
								end
							end
							local r1, r2 = orig_vss(self, unit, ctx, a3, a4)
							if type(matched) == "number" and unit and unit_alive(unit) then
								G._register_scaled_vehicle(unit, matched, world)
							end
							return r1, r2
						end
						vc._hb_cmod_vsc_ss = true
					end
					if type(vc.update_slaves) == "function" and not rawget(vc, "_hb_cmod_vsc_s") then
						local orig_vus = vc.update_slaves
						vc.update_slaves = function(self, entities, dt, a1)
							if type(entities) ~= "table" or next(entities) == nil then
								return orig_vus(self, entities, dt, a1)
							end
							local active = G._has_active_scale_context()
							local has_any_veh = (type(G.scaled_vehicles) == "table" and next(G.scaled_vehicles) ~= nil)
								or (type(G._veh_orig) == "table" and next(G._veh_orig) ~= nil)
							if not active and not has_any_veh then
								return orig_vus(self, entities, dt, a1)
							end
							local off = is_off() and not is_replaying()
							local wp = type(self) == "table" and self.world_proxy or nil
							local world = type(G._resolve_game_world) == "function" and G._resolve_game_world(wp) or nil
							local vt = G.scaled_vehicles
							local wheel_prev = nil
							for veh, ctx in pairs(entities) do
								local st = type(ctx) == "table" and ctx.state or nil
								if type(st) == "table" and unit_alive(veh) then
									local hst = st.health_state
									if type(hst) == "table" and hst.is_dead == true then
										if type(vt) == "table" and type(vt[veh]) == "number" and type(G._reset_vehicle_scale_for_death) == "function" then
											pcall(G._reset_vehicle_scale_for_death, veh, wp)
										end
										G._sync_vehicle_wheels(st, nil)
										G._scale_info_table(st, "vehicle_info", nil, VEH_INFO_KEYS)
									else
										local sc = (not off and type(vt) == "table") and vt[veh] or nil
										if not off and sc == nil then
											local matched = G._match_pending_vehicle_beacon(veh)
											if type(matched) == "number" then
												G._register_scaled_vehicle(veh, matched, world)
												sc = vt[veh]
											else
												local tries = G._veh_match_tries
												if type(tries) ~= "table" then
													tries = setmetatable({}, { __mode = "k" })
													G._veh_match_tries = tries
												end
												local tn = (tries[veh] or 0) + 1
												tries[veh] = tn
												if (type(st.spawn_timer) == "number" and st.spawn_timer <= 0 and tn >= 6) or tn >= 12 then
													vt[veh] = false
													tries[veh] = nil
												end
											end
										end
										if type(sc) == "number" then
											G._register_scaled_vehicle(veh, sc, world)
											local vi = st.vehicle_info
											local vtype = type(vi) == "table" and vi.vehicle_type or nil
											if vtype == "apc" or vtype == "bike" then
												G._sync_vehicle_wheels(st, sc)
												G._scale_info_table(st, "vehicle_info", sc, VEH_INFO_KEYS)
												if type(st.wheel_animation_value) == "number" then
													wheel_prev = wheel_prev or {}
													wheel_prev[veh] = st.wheel_animation_value
												end
											end
										else
											G._sync_vehicle_wheels(st, nil)
											G._scale_info_table(st, "vehicle_info", nil, VEH_INFO_KEYS)
										end
									end
								end
							end
							local r1, r2 = orig_vus(self, entities, dt, a1)
							-- 车轮转动周长按 1/sc 补偿，防止 2.5× 车轮狂转打滑或 0.5× 车轮拖地
							if wheel_prev then
								local U = rawget(_G, "Unit")
								local set_av = (type(U) == "table" and type(U.animation_set_variable) == "function") and U.animation_set_variable or nil
								for veh, prev_w in pairs(wheel_prev) do
									local sc = type(vt) == "table" and vt[veh] or nil
									local ctx = entities[veh]
									local st = type(ctx) == "table" and ctx.state or nil
									if type(sc) == "number" and type(st) == "table" and type(st.wheel_animation_value) == "number" and unit_alive(veh) then
										local dw = st.wheel_animation_value - prev_w
										if dw > 0.8333 then dw = dw - 1.6666 elseif dw < -0.8333 then dw = dw + 1.6666 end
										if math.abs(dw) > 1e-6 then
											local nw = prev_w + dw / sc
											if nw < 0 then nw = 1.6666 + nw elseif nw > 1.6666 then nw = nw - 1.6666 end
											st.wheel_animation_value = nw
											if set_av and st.wheel_animation_variable ~= nil then
												pcall(set_av, veh, st.wheel_animation_variable, nw)
											end
										end
									end
								end
							end
							return r1, r2
						end
						vc._hb_cmod_vsc_s = true
					end
					if type(vc.rpc_animation_event) == "function" and not rawget(vc, "_hb_cmod_vsc_rpc") then
						local orig_vrpc = vc.rpc_animation_event
						vc.rpc_animation_event = function(self, sender, unit, ev, a4)
							if G._is_vehicle_death_anim(unit, ev) and type(G._reset_vehicle_scale_for_death) == "function" then
								local ok_r, need_defer = pcall(G._reset_vehicle_scale_for_death, unit, type(self) == "table" and self.world_proxy or nil, true)
								if ok_r and need_defer == true and type(G._queue_deferred_ragdoll) == "function" then
									G._queue_deferred_ragdoll(unit, ev, true, nil, nil, nil, orig_vrpc, self, sender, unit, ev, a4)
									return
								end
							end
							return orig_vrpc(self, sender, unit, ev, a4)
						end
						vc._hb_cmod_vsc_rpc = true
					end
				else
					ok_all = false
				end

				-- 2) EntityStateMachine.animation_event（仅真正死亡事件触发 2 帧安全复位，绝不误拦截活机甲落地待机 "deactivate"！
				--    同时检查 _ever_scaled_ragdoll_guard 与 ragdoll_settle，绝不被 HealthComponent 前置复位短路！）
				local esm = rawget(_G, "EntityStateMachine")
				if type(esm) == "table" and type(esm.animation_event) == "function" then
					if not rawget(esm, "_hb_cmod_vsc_ae") then
						local orig_eae = esm.animation_event
						esm.animation_event = function(unit, ev, a3)
							if G._is_vehicle_death_anim(unit, ev) and unit
								and ((type(G.scaled_vehicles) == "table" and type(G.scaled_vehicles[unit]) == "number")
									or (type(G._ever_scaled_ragdoll_guard) == "table" and G._ever_scaled_ragdoll_guard[unit])
									or (type(G.ragdoll_settle) == "table" and (G.ragdoll_settle[unit] or 0) > 0))
								and type(G._reset_vehicle_scale_for_death) == "function" then
								local ok_r, need_defer = pcall(G._reset_vehicle_scale_for_death, unit, nil, true)
								if ok_r and need_defer == true and type(G._queue_deferred_ragdoll) == "function" then
									local nr = rawget(esm, "network_router")
									if type(nr) == "table" and type(nr.transmit_to_all_others) == "function" then
										pcall(nr.transmit_to_all_others, nr, "rpc_animation_event", unit, ev)
									end
									G._queue_deferred_ragdoll(unit, ev, true, nil, nil, nil)
									return
								end
							end
							return orig_eae(unit, ev, a3)
						end
						esm._hb_cmod_vsc_ae = true
					end
				else
					ok_all = false
				end

				-- 3) 载具四类 StateDead.on_enter 最早入口复位（确保在 exit_seat / mover destroy / death 动画前解除链接并归位 1.0×）
				for _, sname in ipairs({ "ApcStateDead", "BikeStateDead", "ExosuitStateDead", "MannableTurretStateDead" }) do
					local st_cls = rawget(_G, sname)
					if type(st_cls) == "table" and type(st_cls.on_enter) == "function" then
						if not rawget(st_cls, "_hb_cmod_vsc_dead") then
							local orig_sde = st_cls.on_enter
							st_cls.on_enter = function(unit, ctx, a1, a2, comp)
								if unit and type(G._reset_vehicle_scale_for_death) == "function" then
									pcall(G._reset_vehicle_scale_for_death, unit, type(comp) == "table" and comp.world_proxy or nil)
								end
								return orig_sde(unit, ctx, a1, a2, comp)
							end
							st_cls._hb_cmod_vsc_dead = true
						end
					else
						ok_all = false
					end
				end

				-- 4) 机甲导弹发射（ExosuitInventoryComponent.command_master "launch_grenade"）：
				--    1.0× 原版机甲打出的导弹强制标 non_player=true 严防巨人驾驶员泄漏；
				--    缩放机甲打出的导弹继承机甲 veh_sc 并将出生高度相对脚底钳制在 [1.1, 2.2]（防 0.5× 贴地自爆与 2.5× 过顶飞空）
				local eic = rawget(_G, "ExosuitInventoryComponent")
				if type(eic) == "table" and type(eic.command_master) == "function" then
					if not rawget(eic, "_hb_cmod_vsc_mis") then
						local orig_eicm = eic.command_master
						G._eic_spawn_wrap = function(sp_self, unit_path, pos, rot, a4, init_data)
							local use_pos = pos
							local msc = G._eic_cur_sc
							if type(msc) == "number" and use_pos and type(use_pos.z) == "number" then
								local base_z = G._eic_cur_base_z or 0
								local min_z = base_z + 1.1
								local max_z = base_z + 2.2
								if use_pos.z < min_z or use_pos.z > max_z then
									local V3 = rawget(_G, "Vector3")
									if V3 then
										use_pos = V3(use_pos.x, use_pos.y, clamp(use_pos.z, min_z, max_z))
									end
								end
							end
							local proj = G._eic_orig_spawn(sp_self, unit_path, use_pos, rot, a4, init_data)
							if proj then
								if type(msc) == "number" then
									G.proj_scale[proj] = { s = msc, t = now_sec(), permanent = true, from_scaled_vehicle = true }
								else
									G.proj_scale[proj] = { s = false, t = now_sec(), permanent = true, non_player = true }
								end
							end
							return proj
						end
						eic.command_master = function(self, unit, ctx, cmd, data, a5)
							if cmd == "launch_grenade" and not is_off()
								and type(self) == "table" and type(self.entity_spawner) == "table"
								and type(self.entity_spawner.spawn_entity) == "function"
								and (next(G.scaled_units) ~= nil or next(G.scaled_vehicles) ~= nil) then
								local sp = self.entity_spawner
								if sp.spawn_entity ~= G._eic_spawn_wrap then
									local msc = (unit and type(G.scaled_vehicles) == "table" and type(G.scaled_vehicles[unit]) == "number") and G.scaled_vehicles[unit] or nil
									local base_z = 0
									local U = rawget(_G, "Unit")
									if msc and unit and unit_alive(unit) and type(U) == "table" and type(U.world_position) == "function" then
										local ok_mp, mpos = pcall(U.world_position, unit, 0)
										if ok_mp and mpos and type(mpos.z) == "number" then base_z = mpos.z end
									end
									local orig_sp = sp.spawn_entity
									local own_sp = rawget(sp, "spawn_entity")
									G._eic_orig_spawn = orig_sp
									G._eic_cur_sc = msc
									G._eic_cur_base_z = base_z
									sp.spawn_entity = G._eic_spawn_wrap
									local ok, r1, r2 = pcall(orig_eicm, self, unit, ctx, cmd, data, a5)
									sp.spawn_entity = own_sp
									G._eic_orig_spawn = nil
									G._eic_cur_sc = nil
									G._eic_cur_base_z = nil
									if not ok then
										log("exosuit launch_grenade err: " .. tostring(r1))
										return nil
									end
									return r1, r2
								end
							end
							return orig_eicm(self, unit, ctx, cmd, data, a5)
						end
						eic._hb_cmod_vsc_mis = true
					end
				else
					ok_all = false
				end

				-- 5) 缩放载具、地狱火与巨人宽容交互（挂钩 InteractorComponent.overlap_callback：在物理回调返回前补齐载具空座位与地狱火，
				--    绝不被异步物理回调清成 nil，同时完整恢复 HUD [E] 按键提示与按 E 上车/启动地狱火！）
				local ic = rawget(_G, "InteractorComponent")
				if type(ic) == "table" and type(ic.overlap_callback) == "function" then
					if not rawget(ic, "_hb_cmod_vsc_int") then
						local orig_iov = ic.overlap_callback
						ic.overlap_callback = function(self, user_data, actors, a3)
							local r1, r2 = orig_iov(self, user_data, actors, a3)
							if not is_off() and type(user_data) == "table" then
								local u = user_data[1]
								local ctx = user_data[2]
								local st = type(ctx) == "table" and ctx.state or nil
								if type(st) == "table" and st.enabled and not st.interactable_unit and u and unit_alive(u)
									and ((type(G.scaled_vehicles) == "table" and next(G.scaled_vehicles) ~= nil)
										or (type(G.scaled_stratagems) == "table" and next(G.scaled_stratagems) ~= nil)
										or (type(G.scaled_units) == "table" and G.scaled_units[u] ~= nil)) then
									G._try_scaled_vehicle_interact(u, st)
								end
							end
							return r1, r2
						end
						ic._hb_cmod_vsc_int = true
					end
				else
					ok_all = false
				end

				-- 6) 混编局受阻下车脱困半径补偿（CharacterStateSeated.update）：按载具实际半径 * vsc 避免 2.5× APC/机甲下车卡车模
				local css_seat = rawget(_G, "CharacterStateSeated")
				if type(css_seat) == "table" and type(css_seat.update) == "function" then
					if not rawget(css_seat, "_hb_cmod_vsc_exit") then
						local orig_csu = css_seat.update
						css_seat.update = function(unit, ctx, dt, comp)
							if type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.exit_seat_blocked
								and type(G.scaled_vehicles) == "table" and next(G.scaled_vehicles) ~= nil then
								local st = ctx.state
								local su = st.current_seat_unit
								local vsc = su and G.scaled_vehicles[su] or nil
								if type(vsc) == "number" and vsc > 1.2 then
									local base_r = 2.0
									local lsm = rawget(_G, "LuaSettingsManager")
									if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" and unit_alive(su) then
										local ok_vs, vset = pcall(lsm.get_settings_by_unit, lsm, su)
										if ok_vs and type(vset) == "table" and type(vset.unit_radius) == "number" and vset.unit_radius > 0 then
											base_r = vset.unit_radius
										end
									end
									local min_r = base_r * vsc + 0.6
									if (tonumber(st.exit_seat_blocked_radius) or 2) < min_r then
										st.exit_seat_blocked_radius = min_r
									end
								end
							end
							return orig_csu(unit, ctx, dt, comp)
						end
						css_seat._hb_cmod_vsc_exit = true
					end
				else
					ok_all = false
				end

				-- 7) HealthComponent.update_slaves 前置保护（极速 O(缩放单位数)，不遍历全图敌人）：
				--    在原版发出 on_dead / set_dead flow_event 之前，将即将死亡的 2.5× 载具（含空机甲）、炮台/磁暴塔/地狱火、
				--    及巨人潜兵立刻复位回 1.0× 并清零动态刚体速度，彻底根治核弹同时炸死多台缩放载具/炮台时的 PhysX 卡死！
				local hc = rawget(_G, "HealthComponent")
				if type(hc) == "table" and type(hc.update_slaves) == "function" then
					if not rawget(hc, "_hb_cmod_vsc_hus") then
						local orig_hus = hc.update_slaves
						hc.update_slaves = function(self, entities, dt, a1)
							if type(entities) == "table" then
								local vt = G.scaled_vehicles
								local stbl = G.scaled_stratagems
								local ut = G.scaled_units
								local has_v = type(vt) == "table" and next(vt) ~= nil
								local has_s = type(stbl) == "table" and next(stbl) ~= nil
								local has_u = type(ut) == "table" and next(ut) ~= nil
								if has_v or has_s or has_u then
									local wp = type(self) == "table" and self.world_proxy or nil
									if has_v and type(G._reset_vehicle_scale_for_death) == "function" then
										for veh, sc in pairs(vt) do
											if type(sc) == "number" then
												local ctx = entities[veh]
												local hst = type(ctx) == "table" and ctx.state or nil
												if type(hst) == "table" and (hst.is_dead == true
													or (type(hst.hitpoints) == "number" and type(hst.constitution) == "number" and hst.hitpoints <= hst.constitution)) then
													pcall(G._reset_vehicle_scale_for_death, veh, wp)
												end
											end
										end
									end
									if has_s and type(G._reset_stratagem_scale_for_death) == "function" then
										for su, sc in pairs(stbl) do
											if type(sc) == "number" then
												local ctx = entities[su]
												local hst = type(ctx) == "table" and ctx.state or nil
												if type(hst) == "table" and (hst.is_dead == true
													or (type(hst.hitpoints) == "number" and type(hst.constitution) == "number" and hst.hitpoints <= hst.constitution)) then
													pcall(G._reset_stratagem_scale_for_death, su, wp)
												end
											end
										end
									end
									if has_u then
										for pu, sc in pairs(ut) do
											if type(sc) == "number" then
												local ctx = entities[pu]
												local hst = type(ctx) == "table" and ctx.state or nil
												if type(hst) == "table" and (hst.is_dead == true
													or (type(hst.hitpoints) == "number" and type(hst.constitution) == "number" and hst.hitpoints <= hst.constitution)) then
													if type(G._should_skip_player_ragdoll) == "function" and G._should_skip_player_ragdoll(pu) then
														local csc = type(G._resolve_corpse_scale) == "function" and G._resolve_corpse_scale(pu) or 1.0
														if type(G._corpse_scale_cache) == "table" and math.abs(csc - 1.0) > 0.02 then
															G._corpse_scale_cache[pu] = csc
														end
														G.ragdoll_units[pu] = true
														ut[pu] = nil
														G._destroy_cape_dynamic_actors(pu, true)
														G._freeze_dynamic_actors(pu)
													elseif type(G._reset_scale_for_ragdoll) == "function" then
														pcall(G._reset_scale_for_ragdoll, pu, wp, false)
													end
												end
											end
										end
									end
								end
							end
							return orig_hus(self, entities, dt, a1)
						end
						hc._hb_cmod_vsc_hus = true
					end
				end

				return ok_all
			end
		end
		if not G._install_vehicle_scale_hooks() then all_done = false end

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

		-- 12. 伤害结算（走 HellBoxBus 单层 HealthComponent.command_master 总线；支持 do_damage + request_do_damage / PlayerParamsMod.god 协同 / marksman 排除爆炸 / 全程异常兜底）
		local hc = rawget(_G, "HealthComponent")
		if type(hc) == "table" and type(hc.command_master) == "function" then
			if not rawget(hc, "_hb_cmod_wrapped") then
				G._hc_cm_pool = G._hc_cm_pool or {}
				G._hc_cm_depth = 0
				G._hc_cm_active = function()
					if is_off() then return false end
					return next(G.mods) ~= nil or next(G.world) ~= nil or next(G.mech) ~= nil
						or #G.bindings > 0 or #G.rules > 0 or next(G.scaled_units) ~= nil
						or next(G._ever_scaled_ragdoll_guard) ~= nil
						or (G.god_until or 0) > 0
				end
				G._hc_cm_pre_body = function(slot, unit, cmd, data)
					if is_off() or type(data) ~= "table" then return false end
					local st = slot.st
					local pre_hs = slot.pre_hs
					if cmd == "request_do_damage" and is_player_unit(unit) then
						if G.is_brief_god() then return true end
						if unit_owned(unit) then
							local ppm = rawget(_G, "PlayerParamsMod")
							if type(ppm) == "table" and type(ppm.god) == "string" and ppm.god ~= "false" and ppm.god ~= "" then
								slot.pp_god = ppm.god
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
						if type(G._record_corpse_hit) == "function" then
							G._record_corpse_hit(unit, data)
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
									slot.pp_god = ppm.god
								end
							end

							-- 炮台智能防误伤（覆盖 turret / launcher_turret / tesla / melee_turret 及炮台发射弹体）/ 地雷不炸队友
							local att = data.attacker_unit
							if att then
								if G.param("turret_mode", "vanilla") == "safe" then
									if G.turret_projectiles[att] then return true end
									-- 只管我方炮台：穿刺虫触手（melee_turret）、敌方炮台带 enemy 组件，照常伤人（12-04 用户报触手没伤害）
									if unit_alive(att) and type(ea) == "table" and not is_enemy_unit(att)
										and (ea.has_component(att, "turret") or ea.has_component(att, "launcher_turret")
											or ea.has_component(att, "tesla") or ea.has_component(att, "melee_turret")) then
										return true
									end
								end
								if G.param_on("mine_safe") and unit_alive(att) and type(ea) == "table" and ea.has_component(att, "mine")
									and not (HellBoxControls and HellBoxControls.is_wild_mine and HellBoxControls.is_wild_mine(att)) then
									return true
								end
							end

							-- 记录冲锋虫/坦克压飞/空投仓/重怪重击等非爆炸致命来源（仅缩放潜兵 O(1) 记录）
							if type(G._record_corpse_hit) == "function" then
								G._record_corpse_hit(unit, data)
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

							-- 角色与绑定配置（纯受击倍率 prof.dmg_taken 与护卫 dr_35 已迁入 HellBoxBus 护甲后伤害总线）
							local prof = G.resolve_profile(st, unit)

							-- M3-09：PlayerParamsMod 无敌模式（god=="true"）下跳过伤害转嫁、反伤与受击事件，避免无敌者牵连队友
							local god_immune = (slot.pp_god == "true")

							-- 护卫光环：bodyguard_share 分伤（持续伤害按 dt_scale 换算单帧伤害）
							local ga_rad = tonumber(G.param("guard_aura_range", 0)) or 0
							local ga_eff = tostring(G.param("guard_aura_effect", "none"))
							if G.param_on("vip_mode") and G.vip_unit and unit_alive(G.vip_unit) and ga_rad > 0 and type(data.power) == "number"
								and ga_eff == "bodyguard_share" and not god_immune and unit == G.vip_unit and not data._hb_guard_redir then
								local ok_vp, vp = pcall(Unit.world_position, G.vip_unit, 0)
								if ok_vp and vp then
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
								if G.param_on("vip_mode") and G.vip_unit and unit == G.vip_unit then
									G.fire_event("vip_damaged", { state = st, unit = unit })
								end
							end
						elseif is_e then
							-- 敌人挨打的纯倍率（dmg_mult / berserk / marksman / backstab / last_round / dmg_taken 等）已迁入 HellBoxBus 护甲后伤害总线
							slot.exp_kill_flag = is_explosion_damage(unit, data)
							local eprof = G.resolve_profile(st, unit)

							-- 越打越大（跳过已死尸体/布娃娃，防止对销毁中骨骼频繁 set_local_scale）
							G.hit_counts[unit] = (G.hit_counts[unit] or 0) + 1
							if eprof.grow_on_hit > 0 and unit_alive(unit) and not (type(pre_hs) == "table" and pre_hs.is_dead) then
								safe_scale(unit, eprof.scale)
							end

							-- 受击闪现（校验碰撞体 mover_fits_at + 同步 Mover 位置，防止穿墙卡死）
							if eprof.blink_pct > 0 and unit_alive(unit)
								and ((type(st) == "table" and st.is_server == true) or unit_owned(unit)) then
								local now = now_sec()
								if (G.blink_cd[unit] or 0) < now and math.random(1, 100) <= eprof.blink_pct then
									G.blink_cd[unit] = now + 3.0
									pcall(G._blink_enemy_unit, unit)
								end
							end

							local hit_player = (attacker and is_player_unit(attacker)) and attacker or nil
							G.fire_event("hit_enemy", { state = st, unit = hit_player })
						end
					end
					return false
				end
				G._blink_enemy_unit = function(unit)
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
				end
				G._hc_cm_post_body = function(self, unit, ctx, data, orig_cm, st, pre_hs, was_alive, was_up, exp_kill_flag, pp_god)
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
							if G.param_on("vip_mode") and G.vip_unit and unit == G.vip_unit then
								G.fire_event("vip_downed", { state = st, unit = unit })
							end
						end
					end
					if was_alive and hp_now <= cons then
						safe_call("on_killed", handle_unit_killed, st, unit, dmg_attacker, dmg_owner, exp_kill_flag)
					end
				end
				G._hc_cm_pre = function(self, unit, ctx, cmd, data)
					if type(data) ~= "table" then return nil end
					local st = current_game_state()
					local pre_hs = type(ctx) == "table" and ctx.state or nil
					G._hc_cm_depth = G._hc_cm_depth + 1
					local d = G._hc_cm_depth
					local slot = G._hc_cm_pool[d]
					if not slot then
						slot = {}
						G._hc_cm_pool[d] = slot
					end
					slot.st = st
					slot.pre_hs = pre_hs
					slot.was_alive = type(pre_hs) == "table" and (pre_hs.hitpoints_real or pre_hs.hitpoints or 1) > (pre_hs.constitution or 0)
					slot.was_up = type(pre_hs) == "table" and (pre_hs.hitpoints_real or pre_hs.hitpoints or 1) > 0
					slot.exp_kill_flag = false
					slot.pp_god = nil
					local ok_pre, abort_dmg = safe_call("health_pre", G._hc_cm_pre_body, slot, unit, cmd, data)
					if ok_pre and abort_dmg == true then
						slot.st = nil
						slot.pre_hs = nil
						G._hc_cm_depth = d - 1
						return "abort"
					end
					return nil, nil, d
				end
				G._hc_cm_post = function(self, unit, ctx, cmd, data, a6, orig_cm, d, ok)
					local slot = G._hc_cm_pool[d]
					local st = slot and slot.st or nil
					local pre_hs = slot and slot.pre_hs or nil
					local was_alive = slot and slot.was_alive or false
					local was_up = slot and slot.was_up or false
					local exp_kill_flag = slot and slot.exp_kill_flag or false
					local pp_god = slot and slot.pp_god or nil
					if slot then
						slot.st = nil
						slot.pre_hs = nil
					end
					G._hc_cm_depth = d - 1
					if ok and not is_off() and type(pre_hs) == "table" then
						safe_call("health_post", G._hc_cm_post_body, self, unit, ctx, data, orig_cm, st, pre_hs, was_alive, was_up, exp_kill_flag, pp_god)
					end
				end
				local bus = rawget(_G, "HellBoxBus")
				if type(bus) == "table" and type(bus.on_health_cmd) == "function" then
					bus.on_health_cmd("custom_modifiers", {
						order = 200,
						cmds = { do_damage = true, request_do_damage = true },
						active = G._hc_cm_active,
						pre = G._hc_cm_pre,
						post = G._hc_cm_post,
						need_finally = true,
					}, hc)
				else
					local orig_cm = hc.command_master
					hc.command_master = function(self, unit, ctx, cmd, data, a6)
						if (cmd ~= "do_damage" and cmd ~= "request_do_damage") or not G._hc_cm_active() then
							return orig_cm(self, unit, ctx, cmd, data, a6)
						end
						local act, _, tok = G._hc_cm_pre(self, unit, ctx, cmd, data)
						if act == "abort" then return end
						if tok == nil then return orig_cm(self, unit, ctx, cmd, data, a6) end
						local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, data, a6)
						G._hc_cm_post(self, unit, ctx, cmd, data, a6, orig_cm, tok, ok)
						if not ok then error(r1, 0) end
						return r1, r2, r3
					end
				end
				if type(hc.update_slaves) == "function" and not rawget(hc, "_hb_cmod_hcs") then
					local orig_hus = hc.update_slaves
					hc.update_slaves = function(self, contexts, dt, ...)
						if not is_off() and G.param_on("enemy_grow_hit") and type(contexts) == "table" then
							pcall(function()
								local st = current_game_state()
								for eu, ctx in pairs(contexts) do
									local hs = type(ctx) == "table" and ctx.state or nil
									if type(hs) == "table" and not hs.is_dead
										and type(hs.old_hitpoints) == "number" and type(hs.hitpoints) == "number"
										and hs.hitpoints < hs.old_hitpoints
										and is_enemy_unit(eu) and not unit_owned(eu) and unit_alive(eu) then
										G.hit_counts[eu] = (G.hit_counts[eu] or 0) + 1
										local eprof = G.resolve_profile(st, eu)
										if eprof.grow_on_hit > 0 then
											safe_scale(eu, eprof.scale)
										end
									end
								end
							end)
						end
						return orig_hus(self, contexts, dt, ...)
					end
					hc._hb_cmod_hcs = true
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
					-- 全端可见的玩家死亡触发（覆盖客机 VIP 阵亡、流血致死、摔死、RPC 处决，由 counted_kills 去重）
					safe_call("on_player_death_cmod", handle_unit_killed, self, unit, nil, nil, false)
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

		-- 15. 全图样本 UAV 显形（Hud.draw_map）
		local hud_cls = rawget(_G, "Hud")
		if type(hud_cls) == "table" and type(hud_cls.draw_map) == "function" then
			if not rawget(hud_cls, "_hb_cmod_hud") then
				local orig_dm = hud_cls.draw_map
				local synth_uav = { state = { reveal_research_samples = true, scan_size_increase = 0 } }
				hud_cls.draw_map = function(self, ...)
					if ((not is_off() and G.param_on("sample_reveal")) or (is_replaying() and G.replay_param_on("sample_reveal")))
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
				hud_cls._hb_cmod_hud = true
			end
		else
			all_done = false
		end

		-- 16. WorldManager 主循环挂接（用表标记 _hb_cmod_wm 幂等防重入，避免其他 mod 随后包装 wm.update 后被重复包装导致 G.tick 每帧跑两次）
		local wm = rawget(_G, "WorldManager")
		if type(wm) == "table" and type(wm.update) == "function" then
			if not rawget(wm, "_hb_cmod_wm") then
				local orig_up = wm.update
				G.wm_wrapped = function(self, dt, ...)
					pcall(G.tick, dt)
					return orig_up(self, dt, ...)
				end
				wm.update = G.wm_wrapped
				wm._hb_cmod_wm = true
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
		pcall(ensure_swap_cam_hook)
		if ok1 and ok2 and ok3 then
			G._all_hooks_done = true
		end
		return G._all_hooks_done
	end

	-- ============================================================ 接入 HellBoxBus（移速 / 伤害与护盾 / 血量 / 统一 HUD）
	local function damage_contrib(st, victim, data, comp)
		if is_off() or type(data) ~= "table" or data._hb_internal then return 1.0 end
		if is_player_unit(victim) then
			local mult = 1.0
			local prof = G.resolve_profile(st, victim)
			if math.abs(prof.dmg_taken - 1.0) > 0.02 then
				mult = mult * prof.dmg_taken
			end
			local ga_rad = tonumber(G.param("guard_aura_range", 0)) or 0
			local ga_eff = tostring(G.param("guard_aura_effect", "none"))
			if G.param_on("vip_mode") and G.vip_unit and unit_alive(G.vip_unit) and ga_rad > 0 and ga_eff == "dr_35" then
				local ok_vp, vp = pcall(Unit.world_position, G.vip_unit, 0)
				local ok_up, up = pcall(Unit.world_position, victim, 0)
				if ok_vp and vp and ok_up and up and Vector3.distance(up, vp) <= ga_rad then
					mult = mult * 0.65
				end
			end
			return mult
		elseif is_enemy_unit(victim) then
			local attacker = data.owner_unit or data.attacker_unit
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
				local exp_flag = is_explosion_damage(victim, data)
				local hp_ref = rawget(_G, "HellBoxPlay")
				local hp_mm = type(hp_ref) == "table" and type(hp_ref.self_on) == "function" and hp_ref.self_on("marksman")
				if G.param_on("marksman_on") and not hp_mm and not exp_flag then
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
			local eprof = G.resolve_profile(st, victim)
			mult = mult * eprof.dmg_taken
			return mult
		end
		return 1.0
	end

	register_bus_contribs = function()
		local bus = rawget(_G, "HellBoxBus")
		if type(bus) ~= "table" or type(bus.add) ~= "function" then return end
		bus.add("speed", "cmod_profile", function(st, u)
			if is_off() then return 1.0 end
			return G.resolve_profile(st, u).speed_mult
		end, function()
			if is_off() then return false end
			if G.param_on("vip_mode") or (G.buff_speed or 0) > 0 or (#(G.bindings or {}) > 0) then
				return true
			end
			if (tonumber(G.param("hot_potato_sec", 0)) or 0) > 0 and G.param_on("potato_grow") then
				return true
			end
			if math.abs((tonumber(G.param("k01_move", 1.0)) or 1.0) - 1.0) > 1e-4 then
				return true
			end
			return false
		end)
		bus.add("damage", "cmod_profile", damage_contrib, function()
			if is_off() then return false end
			if G.param_on("vip_mode") or G.param_on("juggernaut_mode") or G.param_on("marksman_on")
				or (G.buff_dmg or 0) > 0 or (#(G.bindings or {}) > 0) then
				return true
			end
			if math.abs((tonumber(G.param("k01_dmg_out", 1.0)) or 1.0) - 1.0) > 1e-4
				or math.abs((tonumber(G.param("k01_dmg_in", 1.0)) or 1.0) - 1.0) > 1e-4
				or (tonumber(G.param("backstab_mult", 1.0)) or 1.0) > 1.05
				or (tonumber(G.param("last_round_mult", 1.0)) or 1.0) > 1.05 then
				return true
			end
			return false
		end)
		bus.add("hp", "cmod_profile", function(st, u)
			if is_off() then return 1.0 end
			return G.resolve_profile(st, u).hp_mult
		end, function()
			if is_off() then return false end
			if G.param_on("vip_mode") or G.param_on("juggernaut_mode") or (#(G.bindings or {}) > 0) then
				return true
			end
			local k01_mode = tostring(G.param("k01_hp_mode", "mult"))
			if k01_mode == "fixed" then
				return true
			elseif math.abs((tonumber(G.param("k01_hp_mult", 1.0)) or 1.0) - 1.0) > 1e-4 then
				return true
			end
			return false
		end)
		if type(bus.hud_add) == "function" then
			bus.hud_add("cmod_status", 100, build_status_hud_lines)
		end
		G._bus_registered = true
	end

	pcall(register_bus_contribs)
	pcall(install_hooks)
	G.install_hooks = install_hooks
	G.safe_spawn_ring = safe_spawn_ring
	G.build_explosion_info = build_explosion_info
	G.safe_explosion = safe_explosion
	G.trigger_random_weapon_unit = trigger_random_weapon_unit
	G.reapply_weapon_mods = apply_weapon_mods
	G.apply_strat_scramble = apply_strat_scramble
	G.safe_drop_strat = safe_drop_strat
	G.STARTER_VEH_STRAT = STARTER_VEH_STRAT
	G.is_heavy_enemy = is_heavy_enemy
	G.is_boss_enemy = is_boss_enemy
	G.LOOT_STRATS = LOOT_STRATS
end
