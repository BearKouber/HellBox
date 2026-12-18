-- HellBox 控件游戏侧载具与炮台 K14 / K15（hellbox_controls_vehicle.lua，2026-12-05 批次 4 D/E 部分）
-- 共用全局 HellBoxControls 表：
-- K14（E076 弹射逃生、E077 载具核融自爆、E078 载具能量护盾与乘员护盾包继承、
--      E079 坐车保留随身无人机、E080 上下车耗时倍率、E081 唯一载具模式、
--      E082 载具冲撞与机甲重步踩踏及免友伤、E083 炮塔与载具转向提速、
--      E084 机甲弹舱与火箭舱扩容）；
-- K15（E085 防御设施寿命规则、E086 自动炮台续航与索敌半径、E087 防御设施耐久倍率、
--      E077 炮台/电塔殉爆、E088 炮台击杀成长射速、E089 特斯拉防误伤免锁定、
--      E090 特斯拉电弧/间隔/射程强化、E091 无人机回背包停歇时长、
--      E092 治疗光束链数与奶量/容量倍率、E093 雷区与铁丝网上限、
--      E094 地雷感应引爆半径、E095 己方地雷错峰连锁引爆）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	-- 运行期缓存（涉及 Unit 句柄的表统一带时间戳并在 reset_vehicle 清空，踩坑 #20）
	C._k14_eject_inv = C._k14_eject_inv or {}
	C._k14_veh_alive_t = C._k14_veh_alive_t or {}
	C._k14_nuked = C._k14_nuked or {}
	C._k14_veh_shields = C._k14_veh_shields or {}
	C._k14_hc_cm_stack = C._k14_hc_cm_stack or {}
	C._k14_unique = C._k14_unique or {
		phase = "idle",
		veh_unit = nil,
		seen_dead = {},
		drop_sent_t = 0,
		drop_pos = nil,
		respawn_rem = 0,
		veh_type = nil,
	}
	C._k14_rocket_res = C._k14_rocket_res or {}
	C._k14_prune_acc = C._k14_prune_acc or 0
	-- K15 运行期缓存
	C._k15_def_alive_t = C._k15_def_alive_t or {}
	C._k15_boomed = C._k15_boomed or {}
	C._k15_inf_units = C._k15_inf_units or {}
	C._k15_turret_kills = C._k15_turret_kills or {}
	C._k15_kill_dedup = C._k15_kill_dedup or {}
	C._k15_proj_to_turret = C._k15_proj_to_turret or {}
	C._k15_mine_chain_q = C._k15_mine_chain_q or {}
	C._k15_mine_chain_queued = C._k15_mine_chain_queued or {}
	C._k15_mine_chain_src = C._k15_mine_chain_src or {}

	-- ============================================================ 玩家载具精确白名单（踩坑 #12）
	-- 全部逐项核实自 lua__settings__loadout_settings.lua / lua__generated__unit_path_to_network_object.lua：
	-- 8 个正式玩家载具均设 health_info.authoritative=true；全库含 seat/vehicle 的敌方单位为 0；
	-- 严格排除舰桥选关空投舱 gameobjects/gameobject_hellpod_menu 与未启用原型机甲/炮台。
	C.K14_PLAYER_VEHICLE_LIST = {
		{ path = "gameobjects/gameobject_mechsuit_01", seats = 1, kind = "exosuit" },
		{ path = "gameobjects/gameobject_mechsuit_02", seats = 1, kind = "exosuit" },
		{ path = "gameobjects/gameobject_mechsuit_03", seats = 1, kind = "exosuit" },
		{ path = "gameobjects/gameobject_infantryvehicle", seats = 4, kind = "apc" },
		{ path = "gameobjects/gameobject_infantryvehicle_cannon", seats = 4, kind = "apc" },
		{ path = "gameobjects/gameobject_tankdestroyer_01", seats = 2, kind = "apc" },
		{ path = "gameobjects/gameobject_bike_01", seats = 2, kind = "bike" },
		{ path = "gameobjects/gameobject_mannable_turret_01", seats = 1, kind = "mannable_turret" },
	}
	C.K14_PLAYER_VEHICLE_SET = {}
	for i = 1, #C.K14_PLAYER_VEHICLE_LIST do
		local entry = C.K14_PLAYER_VEHICLE_LIST[i]
		C.K14_PLAYER_VEHICLE_SET[entry.path] = entry
	end

	C.K14_WALKER_PATH = "gameobjects/gameobject_mechsuit_01"
	C.K14_MECH_SET = {
		["gameobjects/gameobject_mechsuit_01"] = true,
		["gameobjects/gameobject_mechsuit_02"] = true,
		["gameobjects/gameobject_mechsuit_03"] = true,
	}

	-- E082：4 个支持车身冲撞碾压的玩家载具（机身无 firearm，全部车载枪为独立子单位）
	C.K14_RAM_VEHICLE_LIST = {
		"gameobjects/gameobject_infantryvehicle",
		"gameobjects/gameobject_infantryvehicle_cannon",
		"gameobjects/gameobject_tankdestroyer_01",
		"gameobjects/gameobject_bike_01",
	}
	C.K14_RAM_VEHICLE_SET = {
		["gameobjects/gameobject_infantryvehicle"] = true,
		["gameobjects/gameobject_infantryvehicle_cannon"] = true,
		["gameobjects/gameobject_tankdestroyer_01"] = true,
		["gameobjects/gameobject_bike_01"] = true,
	}

	-- E083：四类转向组件白名单（区分指数 lerp 越小越快 vs 线性越大越快）
	-- 1) VehicleComponent(exosuit/mannable_turret) vehicle_info.turn_speed：指数 lerp，v^k 钳 >= 0.0005
	C.K14_TURN_EXP_VEHICLE_UNITS = {
		"gameobjects/gameobject_mechsuit_01",
		"gameobjects/gameobject_mechsuit_02",
		"gameobjects/gameobject_mechsuit_03",
		"gameobjects/gameobject_mannable_turret_01",
	}
	-- 2) StationaryWeaponComponent(11 个载具炮塔/机甲臂) stationary_info.turn_speed：指数 lerp，v^k 钳 >= 0.0005
	C.K14_TURN_EXP_STATIONARY_UNITS = {
		"gameobjects/gameobject_mechsuit_02_autocannon_arm",
		"gameobjects/gameobject_mechsuit_02_autocannon_arm_right",
		"gameobjects/gameobject_mechsuit_03_cannon",
		"gameobjects/gameobject_mechsuit_03_flamethrower",
		"gameobjects/gameobject_infantryvehicle_main_turret",
		"gameobjects/gameobject_infantryvehicle_minigun_turret",
		"gameobjects/gameobject_infantryvehicle_cannon_turret",
		"gameobjects/gameobject_tankdestroyer_turret",
		"gameobjects/gameobject_tankdestroyer_machinegun",
		"gameobjects/gameobject_bike_minigun_turret",
		"gameobjects/gameobject_empty_stationary_weapon",
	}
	-- 3) VehicleComponent(apc/tank) vehicle_info.turn_speed：线性度/秒，v*k
	C.K14_TURN_LIN_VEHICLE_UNITS = {
		"gameobjects/gameobject_infantryvehicle",
		"gameobjects/gameobject_infantryvehicle_cannon",
		"gameobjects/gameobject_tankdestroyer_01",
	}
	-- 摩托底盘线性转向封顶 2.5x（防原地打陀螺）
	C.K14_TURN_BIKE_UNIT = "gameobjects/gameobject_bike_01"
	-- 4) TurretComponent / LauncherTurretComponent(己方自动炮台) turret_info.turn_speed_target：线性圈/秒，v*k
	C.K14_TURN_AUTO_TURRET_UNITS = {
		"gameobjects/gameobject_hellpod_minigun_turret",
		"gameobjects/gameobject_hellpod_railcannon_turret",
		"gameobjects/gameobject_hellpod_grenade_turret",
		"gameobjects/gameobject_hellpod_minigun_turret_tutorial",
	}

	-- E084：3 款机甲的全部 5 张主/副臂武器设置表（weapon_info.magazine_capacity 走表层 mult）
	C.K14_MECH_WEAPON_UNITS = {
		"gameobjects/gameobject_mechsuit_01",
		"gameobjects/gameobject_mechsuit_02_autocannon_arm",
		"gameobjects/gameobject_mechsuit_02_autocannon_arm_right",
		"gameobjects/gameobject_mechsuit_03_cannon",
		"gameobjects/gameobject_mechsuit_03_flamethrower",
	}

	-- E081：老字段 350 starter_veh 对应的单位路径与战备名
	C.K14_STARTER_VEH_UNIT = {
		walker = "gameobjects/gameobject_mechsuit_01",
		obsidian = "gameobjects/gameobject_mechsuit_02",
		lumberer = "gameobjects/gameobject_mechsuit_03",
		apc = "gameobjects/gameobject_infantryvehicle",
		hav = "gameobjects/gameobject_infantryvehicle_cannon",
		bike = "gameobjects/gameobject_bike_01",
	}
	C.K14_STARTER_VEH_STRAT = {
		walker = "stratagem_exosuit",
		obsidian = "stratagem_exosuit_2",
		lumberer = "stratagem_exosuit_3",
		apc = "stratagem_apc",
		hav = "stratagem_apc_cannon",
		bike = "stratagem_bike",
	}

	-- E078：SH-20 与 SH-32 护盾背包路径
	C.K14_SH20_PATH = "equipment/equipment_shield_generator_pack_01"
	C.K14_SH32_PATH = "equipment/equipment_projected_shield_backpack_01"

	-- ============================================================ K15 玩家防御设施精确白名单（踩坑 #12）
	-- 全部逐项核实自 lua__settings__loadout_settings.lua:3068-3276 与 lua__generated__unit_path_to_network_object.lua：
	-- 严格排除敌方光能电塔 characters/illuminate_summon/enemy_tesla_01（共用 tesla+time_to_live 组件！）以及任何敌方炮台/防空炮。
	C.K15_AUTO_TURRET_LIST = {
		{ path = "gameobjects/gameobject_hellpod_minigun_turret", comp = "turret", base_check = 16, base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_railcannon_turret", comp = "turret", base_check = 16, base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_grenade_turret", comp = "launcher_turret", base_check = 14, base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_minigun_turret_tutorial", comp = "turret", base_check = 16, base_ttl = 120 },
	}
	C.K15_TESLA_PATH = "gameobjects/gameobject_hellpod_tesla_01"
	C.K15_DEFENSE_UNIT_LIST = {
		{ path = "gameobjects/gameobject_hellpod_minigun_turret", comp = "turret", base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_railcannon_turret", comp = "turret", base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_grenade_turret", comp = "launcher_turret", base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_minigun_turret_tutorial", comp = "turret", base_ttl = 120 },
		{ path = "gameobjects/gameobject_hellpod_tesla_01", comp = "tesla", base_ttl = 150 },
	}
	C.K15_AUTO_TURRET_SET = {}
	for i = 1, #C.K15_AUTO_TURRET_LIST do
		C.K15_AUTO_TURRET_SET[C.K15_AUTO_TURRET_LIST[i].path] = C.K15_AUTO_TURRET_LIST[i]
	end
	C.K15_DEFENSE_UNIT_SET = {}
	for i = 1, #C.K15_DEFENSE_UNIT_LIST do
		C.K15_DEFENSE_UNIT_SET[C.K15_DEFENSE_UNIT_LIST[i].path] = C.K15_DEFENSE_UNIT_LIST[i]
	end
	C.K15_ANGEL_UNIT = "equipment/equipment_drone_heal_01"
	C.K15_REPAIR_KEY = "wep_repairtool_01"

	-- ============================================================ 公共载具识别与查询辅助
	C._k14_unit_is_a = function(u, path)
		if not u or type(path) ~= "string" or path == "" then return false end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.is_a) == "function" then
			local ok, yes = pcall(U.is_a, u, path)
			if ok and yes == true then return true end
		end
		if type(U) == "table" and type(U.get_data) == "function" then
			local ok_d, sp = pcall(U.get_data, u, "settings_path")
			if ok_d and sp == path then return true end
		end
		if type(C.get_unit_settings) == "function" then
			local cfg = C.get_unit_settings(u)
			if type(cfg) == "table" and (cfg.unit_path == path or cfg.settings_path == path) then
				return true
			end
		end
		return false
	end

	C.vehicle_unit_path = function(u)
		if not u or C.is_enemy(u) then return "" end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.is_a) == "function" then
			for i = 1, #C.K14_PLAYER_VEHICLE_LIST do
				local p = C.K14_PLAYER_VEHICLE_LIST[i].path
				local ok, yes = pcall(U.is_a, u, p)
				if ok and yes == true then return p end
			end
		end
		if type(U) == "table" and type(U.get_data) == "function" then
			local ok_d, sp = pcall(U.get_data, u, "settings_path")
			if ok_d and type(sp) == "string" and C.K14_PLAYER_VEHICLE_SET[sp] then
				return sp
			end
		end
		if type(C.get_unit_settings) == "function" then
			local cfg = C.get_unit_settings(u)
			if type(cfg) == "table" then
				local p = cfg.unit_path or cfg.settings_path
				if type(p) == "string" and C.K14_PLAYER_VEHICLE_SET[p] then
					return p
				end
			end
		end
		return ""
	end

	C.is_player_vehicle = function(u)
		return C.vehicle_unit_path(u) ~= ""
	end

	C.is_player_mech = function(u)
		local p = C.vehicle_unit_path(u)
		return p ~= "" and C.K14_MECH_SET[p] == true
	end

	C.is_walker_mech = function(u)
		return C.vehicle_unit_path(u) == C.K14_WALKER_PATH
	end

	C.defense_unit_path = function(u)
		if not u or C.is_enemy(u) then return "" end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.is_a) == "function" then
			for i = 1, #C.K15_DEFENSE_UNIT_LIST do
				local p = C.K15_DEFENSE_UNIT_LIST[i].path
				local ok, yes = pcall(U.is_a, u, p)
				if ok and yes == true then return p end
			end
		end
		if type(U) == "table" and type(U.get_data) == "function" then
			local ok_d, sp = pcall(U.get_data, u, "settings_path")
			if ok_d and type(sp) == "string" and C.K15_DEFENSE_UNIT_SET[sp] then
				return sp
			end
		end
		if type(C.get_unit_settings) == "function" then
			local cfg = C.get_unit_settings(u)
			if type(cfg) == "table" then
				local p = cfg.unit_path or cfg.settings_path
				if type(p) == "string" and C.K15_DEFENSE_UNIT_SET[p] then
					return p
				end
			end
		end
		return ""
	end

	C.is_player_defense = function(u)
		return C.defense_unit_path(u) ~= ""
	end

	C.is_player_auto_turret = function(u)
		local p = C.defense_unit_path(u)
		return p ~= "" and C.K15_AUTO_TURRET_SET[p] ~= nil
	end

	C.is_player_tesla = function(u)
		return C.defense_unit_path(u) == C.K15_TESLA_PATH
	end

	C._k14_comp_entities = function(state, comp_name, side)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" then return nil end
		if side == "master" then
			if type(em.get_master_entities) == "function" then
				local ok, ents = pcall(em.get_master_entities, em, comp_name)
				if ok and type(ents) == "table" then return ents end
			end
		elseif side == "slave" then
			if type(em.get_slave_entities) == "function" then
				local ok, ents = pcall(em.get_slave_entities, em, comp_name)
				if ok and type(ents) == "table" then return ents end
			end
		end
		local groups = em.component_name_to_contexts
		local grp = type(groups) == "table" and groups[comp_name] or nil
		if type(grp) == "table" and type(grp[side]) == "table" then
			return grp[side]
		end
		return nil
	end

	C._k14_unit_pos = function(u)
		if not u then return nil end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.world_position) == "function" then
			local ok, p = pcall(U.world_position, u, 0)
			if ok and p ~= nil then return p end
		end
		return nil
	end

	-- ============================================================ K14 静态表贡献：E080 / E082 冲撞 / E083 转向 / E084 弹舱
	if type(C.add_strat_layer_contrib) == "function" then
		C.add_strat_layer_contrib("k14_table", function(layer)
			local seat_m = C.num("k14_seat_time", 1.0, 0.10, 2.00)
			local seat_on = math.abs(seat_m - 1.0) > 1e-4

			local ram_m = C.num("k14_ram_mult", 1.0, 1.0, 6.0)
			local ram_on = math.abs(ram_m - 1.0) > 1e-4

			local ram_spd = C.num("k14_ram_speed", 1.0, 0.2, 1.0)
			local ram_spd_on = math.abs(ram_spd - 1.0) > 1e-4

			local turn_m = C.num("k14_turn_mult", 1.0, 1.0, 5.0)
			local turn_on = math.abs(turn_m - 1.0) > 1e-4

			local rocket_m = C.num("k14_rocket_mult", 1.0, 1.0, 3.0)
			local rocket_on = math.abs(rocket_m - 1.0) > 1e-4

			if not seat_on and not ram_on and not ram_spd_on and not turn_on and not rocket_on then
				return ""
			end

			local parts = {}

			-- E080 上下车耗时倍率（8 项白名单载具所有座位，基础表与升级排列缓存表同改，钳 >=0.05 防除零 NaN；绝不碰舰桥空投舱）
			if seat_on then
				parts[#parts + 1] = string.format("st:%.3f", seat_m)
				for i = 1, #C.K14_PLAYER_VEHICLE_LIST do
					local entry = C.K14_PLAYER_VEHICLE_LIST[i]
					local u = C.ensure_unit_entry(layer, entry.path)
					for sidx = 1, entry.seats do
						u["seat_info." .. tostring(sidx) .. ".enter_time"] = { mult = seat_m, min = 0.05 }
						u["seat_info." .. tostring(sidx) .. ".exit_time"] = { mult = seat_m, min = 0.05 }
					end
				end
			end

			-- E082 载具冲撞伤害与起撞速度门槛（APC / HAV / 堡垒 / 摩托）
			if ram_on or ram_spd_on then
				parts[#parts + 1] = string.format("ram:%.3f:%.3f", ram_m, ram_spd)
				for i = 1, #C.K14_RAM_VEHICLE_LIST do
					local u = C.ensure_unit_entry(layer, C.K14_RAM_VEHICLE_LIST[i])
					if ram_on then
						u["vehicle_info.explosive_info.center_power"] = { mult = ram_m, min = 1 }
						u["vehicle_info.explosive_info.blast_power"] = { mult = ram_m, min = 1 }
					end
					if ram_spd_on then
						u["vehicle_info.explosion_min_speed"] = { mult = ram_spd, min = 0.05 }
					end
				end
			end

			-- E083 炮塔与载具转向提速（指数 lerp 类做 pow(cur, k) 钳 >=0.0005；线性类做 mult，摩托底盘封顶 2.5x）
			if turn_on then
				parts[#parts + 1] = string.format("trn:%.3f", turn_m)
				local exp_k = turn_m
				local exp_op = {
					sig = string.format("exp:%.3f", exp_k),
					raw = function(cur)
						if type(cur) == "number" and cur > 0 and cur < 1 then
							return math.max(0.0005, math.pow(cur, exp_k))
						end
						return nil
					end,
				}
				for i = 1, #C.K14_TURN_EXP_VEHICLE_UNITS do
					local u = C.ensure_unit_entry(layer, C.K14_TURN_EXP_VEHICLE_UNITS[i])
					u["vehicle_info.turn_speed"] = exp_op
				end
				for i = 1, #C.K14_TURN_EXP_STATIONARY_UNITS do
					local u = C.ensure_unit_entry(layer, C.K14_TURN_EXP_STATIONARY_UNITS[i])
					u["stationary_info.turn_speed"] = exp_op
				end
				for i = 1, #C.K14_TURN_LIN_VEHICLE_UNITS do
					local u = C.ensure_unit_entry(layer, C.K14_TURN_LIN_VEHICLE_UNITS[i])
					u["vehicle_info.turn_speed"] = { mult = turn_m, min = 1 }
				end
				local ubike = C.ensure_unit_entry(layer, C.K14_TURN_BIKE_UNIT)
				ubike["vehicle_info.turn_speed"] = { mult = math.min(turn_m, 2.5), min = 1 }
				for i = 1, #C.K14_TURN_AUTO_TURRET_UNITS do
					local u = C.ensure_unit_entry(layer, C.K14_TURN_AUTO_TURRET_UNITS[i])
					u["turret_info.turn_speed_target"] = { mult = turn_m, min = 0.01 }
				end
			end

			-- E084 机甲主武器/双臂弹舱扩容（INT_KEYS 含 magazine_capacity；与 better_gear 经洋葱叠乘）
			if rocket_on then
				parts[#parts + 1] = string.format("rkt:%.3f", rocket_m)
				for i = 1, #C.K14_MECH_WEAPON_UNITS do
					local u = C.ensure_unit_entry(layer, C.K14_MECH_WEAPON_UNITS[i])
					u["weapon_info.magazine_capacity"] = { mult = rocket_m, min = 1 }
				end
			end

			return table.concat(parts, ";")
		end)

		-- ============================================================ K15 静态表贡献（StratParamsMod）：
		-- E085 寿命 / E086 续航与索敌半径 / E087 耐久 / E089 特斯拉防误伤 / E090 特斯拉强化 / E092 天使治疗光束
		-- （注：REP-80 归 WeaponParamsMod 管辖，独立走 C.add_weapon_layer_contrib 避免双原值表冲突）
		C.add_strat_layer_contrib("k15_table", function(layer)
			local life_mode = tostring(C.p("k15_life_mode", "vanilla"))
			if life_mode ~= "fixed" and life_mode ~= "permanent" then
				life_mode = "vanilla"
			end
			local life_sec = math.floor(C.num("k15_life_sec", 30, 15, 300) + 0.5)
			local life_on = (life_mode ~= "vanilla")

			local hp_m = C.num("k15_hp_mult", 1.0, 0.25, 3.0)
			local hp_on = math.abs(hp_m - 1.0) > 1e-4

			local ammo_m = C.num("k15_ammo_mult", 1.0, 0.5, 4.0)
			local ammo_on = (life_mode == "vanilla") and (math.abs(ammo_m - 1.0) > 1e-4)

			local range_m = C.num("k15_range_mult", 1.0, 0.5, 2.0)
			local range_on = math.abs(range_m - 1.0) > 1e-4

			local tesla_safe = C.on("k15_tesla_safe_on", false)

			-- E090 严格遵循 1.4 节第 2 条与 A 审要求：三字段独立判断，默认时不写入（保留原版或 BetterGear）
			local tesla_bolts = math.floor(C.num("k15_tesla_bolts", 3, 2, 6) + 0.5)
			local bolts_on = (tesla_bolts ~= 3)

			local tesla_int = C.num("k15_tesla_interval", 1.0, 0.4, 1.0)
			local tint_on = math.abs(tesla_int - 1.0) > 1e-4

			local tesla_rng = C.num("k15_tesla_range", 1.0, 0.75, 1.56)
			local trng_on = math.abs(tesla_rng - 1.0) > 1e-4

			-- E092 天使部分严格遵循 A 审要求：默认 1 不写入，非默认写 max(原表值, 参数)
			local heal_links = math.floor(C.num("k15_heal_links", 1, 1, 3) + 0.5)
			local hlinks_on = (heal_links > 1)

			local heal_m = C.num("k15_heal_mult", 1.0, 1.0, 3.0)
			local hmult_on = math.abs(heal_m - 1.0) > 1e-4

			if not life_on and not hp_on and not ammo_on and not range_on
				and not tesla_safe and not bolts_on and not tint_on and not trng_on
				and not hlinks_on and not hmult_on then
				return ""
			end

			local parts = {}

			-- E085 防御设施寿命（5 项己方炮台+电塔，绝不含 enemy_tesla_01）
			if life_on then
				local target_ttl = (life_mode == "permanent") and 86400 or life_sec
				parts[#parts + 1] = string.format("life:%s:%d", life_mode, target_ttl)
				for i = 1, #C.K15_DEFENSE_UNIT_LIST do
					local u = C.ensure_unit_entry(layer, C.K15_DEFENSE_UNIT_LIST[i].path)
					u["ttl_info.time_until_dead"] = { set = target_ttl, min = 1 }
				end
			elseif ammo_on then
				-- E086 自动炮台续航倍率（仅寿命模式原版时生效，不含特斯拉电塔）
				parts[#parts + 1] = string.format("ammo:%.2f", ammo_m)
				for i = 1, #C.K15_AUTO_TURRET_LIST do
					local u = C.ensure_unit_entry(layer, C.K15_AUTO_TURRET_LIST[i].path)
					u["ttl_info.time_until_dead"] = { mult = ammo_m, min = 5 }
				end
			end

			-- E086 自动炮台索敌半径 + 武器射程同步拉长（防止 minigun 25m 射程子弹提前扎地）
			if range_on then
				parts[#parts + 1] = string.format("rng:%.2f", range_m)
				for i = 1, #C.K15_AUTO_TURRET_LIST do
					local entry = C.K15_AUTO_TURRET_LIST[i]
					local u = C.ensure_unit_entry(layer, entry.path)
					u["turret_info.check_for_enemies_radius"] = { mult = range_m, min = 2 }
					if range_m > 1.0 + 1e-4 then
						local min_wep_range = entry.base_check * range_m + 2.0
						u["weapon_info.range"] = {
							sig = string.format("wr:%.2f", min_wep_range),
							raw = function(cur)
								if type(cur) == "number" and cur < min_wep_range then
									return min_wep_range
								end
								return nil
							end,
						}
					end
				end
			end

			-- E087 防御设施耐久倍率（与 BetterGear 炮台 x3 经洋葱叠乘，绝不碰 enemy_tesla_01）
			if hp_on then
				parts[#parts + 1] = string.format("hp:%.2f", hp_m)
				for i = 1, #C.K15_DEFENSE_UNIT_LIST do
					local u = C.ensure_unit_entry(layer, C.K15_DEFENSE_UNIT_LIST[i].path)
					u["health_info.health"] = { mult = hp_m, min = 10 }
				end
			end

			-- E089 特斯拉防误伤免锁定 + E090 特斯拉强化（只改 gameobject_hellpod_tesla_01）
			if tesla_safe or bolts_on or tint_on or trng_on then
				local ut = C.ensure_unit_entry(layer, C.K15_TESLA_PATH)
				if tesla_safe then
					parts[#parts + 1] = "tsafe:1"
					ut["tesla_info.ignore_components"] = {
						sig = "tsafe_cv",
						raw = function(cur, orig)
							local src = (type(cur) == "table" and cur) or (type(orig) == "table" and orig) or {}
							local out = {}
							local seen = {}
							for i = 1, #src do
								local v = src[i]
								out[#out + 1] = v
								seen[v] = true
							end
							if not seen["character"] then
								out[#out + 1] = "character"
								seen["character"] = true
							end
							if not seen["vehicle"] then
								out[#out + 1] = "vehicle"
								seen["vehicle"] = true
							end
							return out
						end,
					}
				end
				if bolts_on then
					parts[#parts + 1] = string.format("tbolts:%d", tesla_bolts)
					ut["tesla_info.num_bolts"] = { set = tesla_bolts, min = 2, max = 6 }
				end
				if tint_on then
					-- 原版单次放电周期 = cooldown(0.1s) + charge_time(1.5s)，两者同走 vmult 从原版值乘
					parts[#parts + 1] = string.format("tint:%.2f", tesla_int)
					ut["tesla_info.cooldown"] = { vmult = tesla_int, min = 0.02 }
					ut["tesla_info.charge_time"] = { vmult = tesla_int, min = 0.1 }
				end
				if trng_on then
					parts[#parts + 1] = string.format("trng:%.2f", tesla_rng)
					ut["tesla_info.range"] = { vmult = tesla_rng, min = 1.0 }
				end
			end

			-- E092 治疗光束（天使无人机部分：走 StratParamsMod，magazine_capacity 与 BetterGear 200 叠乘防续航腰斩）
			if hlinks_on or hmult_on then
				local ua = C.ensure_unit_entry(layer, C.K15_ANGEL_UNIT)
				if hlinks_on then
					parts[#parts + 1] = string.format("ahl:%d", heal_links)
					local want = heal_links
					ua["weapon_info.max_num_targets"] = {
						sig = "ahl:" .. tostring(want),
						raw = function(cur, orig)
							local base_n = (type(orig) == "number") and orig or 1
							local cur_n = (type(cur) == "number") and cur or base_n
							return math.min(3, math.max(base_n, cur_n, want))
						end,
					}
				end
				if hmult_on then
					parts[#parts + 1] = string.format("ahm:%.2f", heal_m)
					ua["weapon_info.heal_per_second"] = { mult = heal_m, min = 1 }
					ua["weapon_info.magazine_capacity"] = { mult = heal_m, min = 1 }
				end
			end

			return table.concat(parts, ";")
		end)
	end

	-- ============================================================ E092 治疗光束（REP-80 治疗枪部分走 WeaponParamsMod）
	-- 原版 REP-80 (equipment/wep_repairtool_01) 归 WeaponParamsMod 管辖，严禁由 StratParamsMod 同写避免双原值表污染；
	-- 同时天然享有 WeaponParamsMod 内置 HealbeamComponent 主从热同步。
	-- 严格遵循 A 审要求：k15_heal_links 默认 1 不改，非默认写 max(这张表原版值, 参数)，绝不压低满级 REP-80 的 3 链。
	if type(C.add_weapon_layer_contrib) == "function" then
		C.add_weapon_layer_contrib("k15_healbeam", function(layer)
			local heal_links = math.floor(C.num("k15_heal_links", 1, 1, 3) + 0.5)
			local hlinks_on = (heal_links > 1)
			local heal_m = C.num("k15_heal_mult", 1.0, 1.0, 3.0)
			local hmult_on = math.abs(heal_m - 1.0) > 1e-4

			if not hlinks_on and not hmult_on then
				return ""
			end

			local e = C.ensure_layer_entry(layer, C.K15_REPAIR_KEY)
			local parts = {}
			if hlinks_on then
				parts[#parts + 1] = string.format("hl:%d", heal_links)
				local want = heal_links
				e["weapon_info.max_num_targets"] = {
					sig = "hl:" .. tostring(want),
					calc = function(base_v, tbl, key, saved)
						local s = type(saved) == "table" and saved["weapon_info.max_num_targets"] or nil
						local orig_n = (type(s) == "table" and type(s.v) == "number") and s.v
							or ((type(base_v) == "number") and base_v or 1)
						local cur_n = (type(base_v) == "number") and base_v or orig_n
						return math.min(3, math.max(orig_n, cur_n, want))
					end,
					min = 1,
					max = 3,
				}
			end
			if hmult_on then
				parts[#parts + 1] = string.format("hm:%.2f", heal_m)
				e["weapon_info.heal_per_second"] = { mult = heal_m, min = 1 }
			end
			return table.concat(parts, ";")
		end)
	end

	-- ============================================================ E076 载具毁灭弹射逃生
	-- 原版依据：
	-- - character_state_seated.lua:107-112（载具死亡直接 set_hitpoints(-100)）、:230-281（on_exit 不访问 current_seat_unit 节点完全安全）
	-- - character_state_interact.lua:65-76（上车过渡帧载具死亡同样 set_hitpoints(-100)）
	-- - mover_component.lua:531-573（必须先 mover:enable 再 position/velocity，绝不在 mover=nil 时发 impulse）
	-- - health_component.lua:23, 410, 576-617（invincible 非 protected_keys，可即时置位防同帧核爆秒杀，且到期还原时避开撤离状态）
	C._k14_make_vec3 = function(x, y, z)
		local V3 = rawget(_G, "Vector3")
		if type(V3) == "function" or (type(V3) == "table" and getmetatable(V3) and getmetatable(V3).__call) then
			local ok, v = pcall(V3, x, y, z)
			if ok and v ~= nil then return v end
		end
		return { x = x, y = y, z = z }
	end

	C._k14_is_in_extract = function(state, unit)
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) ~= "table" then return false end
		if type(C.is_in_state) == "function" then
			return C.is_in_state(cs.current_state, "CharacterStateExtract")
		end
		return C.state_name(cs.current_state) == "CharacterStateExtract"
	end

	C._k14_mover_fits = function(unit, pos)
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.mover_fits_at) ~= "function" then
			return true
		end
		local ok, fits = pcall(U.mover_fits_at, unit, 0, pos)
		return ok and fits == true
	end

	C._k14_find_eject_pos = function(state, unit, seat_u, seat_idx, base_pos)
		local bx = (base_pos and base_pos.x) or 0
		local by = (base_pos and base_pos.y) or 0
		local bz = (base_pos and base_pos.z) or 0
		local idx = tonumber(seat_idx) or 1
		local base_ang = (idx - 1) * (math.pi * 0.5) + 0.4
		local pw = C.get_physics_world(state)
		local PW = rawget(_G, "PhysicsWorld")
		local A = rawget(_G, "Actor")
		local U = rawget(_G, "Unit")
		local has_ray = (pw ~= nil and type(PW) == "table" and type(PW.immediate_raycast) == "function"
			and type(A) == "table" and type(A.unit) == "function")
		local down_vec = (type(rawget(_G, "Vector3")) == "table" and type(Vector3.down) == "function" and Vector3.down())
			or C._k14_make_vec3(0, 0, -1)

		local radii = { 2.2, 3.0, 4.0 }
		for r_i = 1, #radii do
			local rad = radii[r_i]
			for step = 0, 7 do
				local ang = base_ang + step * (math.pi * 0.25)
				local dx, dy = math.cos(ang), math.sin(ang)
				local cx, cy = bx + dx * rad, by + dy * rad
				local cz = bz + 0.25
				local ground_ok = true
				if has_ray then
					ground_ok = false
					local from = C._k14_make_vec3(cx, cy, bz + 4.0)
					local ok_r, hit, hit_pos, _dist, _norm, actor = pcall(
						PW.immediate_raycast, pw, from, down_vec, 10.0, "closest", "collision_filter", "spawn_check"
					)
					if ok_r and hit and hit_pos and actor then
						local ok_u, hu = pcall(A.unit, actor)
						if ok_u and hu and hu ~= seat_u and C.unit_alive(hu) then
							local has_surf = true
							if type(U) == "table" and type(U.has_data) == "function" then
								local ok_d, hs_d = pcall(U.has_data, hu, "surface_properties")
								has_surf = ok_d and hs_d == true
							end
							if has_surf and (hit_pos.z or 0) > -0.5 and (hit_pos.z or 0) < bz + 2.5 then
								cz = (hit_pos.z or bz) + 0.1
								ground_ok = true
							end
						end
					end
				end
				if ground_ok then
					local cand = C._k14_make_vec3(cx, cy, cz)
					if C._k14_mover_fits(unit, cand) then
						return cand, dx, dy
					end
					local cand_hi = C._k14_make_vec3(cx, cy, cz + 0.3)
					if C._k14_mover_fits(unit, cand_hi) then
						return cand_hi, dx, dy
					end
				end
			end
		end

		local fdx, fdy = math.cos(base_ang), math.sin(base_ang)
		return C._k14_make_vec3(bx + fdx * 1.8, by + fdy * 1.8, bz + 0.5), fdx, fdy
	end

	local function pp_god_true()
		local ppm = rawget(_G, "PlayerParamsMod")
		return type(ppm) == "table" and ppm.god == "true"
	end

	C._k14_do_eject = function(unit, ctx, comp, seat_u, from_seated, by_god)
		local state = C.current_game_state()
		local cs = type(ctx) == "table" and ctx.state or nil
		if type(cs) ~= "table" then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return false end

		local seat_idx = tonumber(cs.current_seat_index) or 1
		local base_pos = C._k14_unit_pos(seat_u) or C._k14_unit_pos(unit) or { x = 0, y = 0, z = 0 }
		local exit_pos, dir_x, dir_y = C._k14_find_eject_pos(state, unit, seat_u, seat_idx, base_pos)

		-- 1) 保留血量：真无敌不降血（仅兜底非正血回满）；常规弹射按最大血量 × 比例
		local cur_hp, max_hp = C.get_hp_numbers(state, unit)
		max_hp = (type(max_hp) == "number" and max_hp > 0) and max_hp or 100
		if by_god then
			if type(cur_hp) ~= "number" or cur_hp <= 0 then
				pcall(ea.queue_command_master, unit, "health", "set_hitpoints", max_hp)
			end
		else
			local keep_ratio = C.num("k14_eject_hp", 0.3, 0.05, 1.0)
			local target_hp = math.max(1, math.min(max_hp, math.floor(max_hp * keep_ratio + 0.5)))
			pcall(ea.queue_command_master, unit, "health", "set_hitpoints", target_hp)
		end

		-- 2) 1.8 秒弹射保护无敌：仅在 k14_eject_on 启用时写 _k14_eject_inv（避免仅靠真无敌触发时因 _idle_skip("vehicle") 导致 invincible 无法到期清除；真无敌本身已全程拦截伤害）
		if C.on("k14_eject_on", false) then
			local hs = C.health_master_state(state, unit)
			local prev_rec = C._k14_eject_inv[unit]
			local was_inv = (type(prev_rec) == "table" and prev_rec.was_inv == true)
				or (type(prev_rec) ~= "table" and type(hs) == "table" and hs.invincible == true)
			if type(hs) == "table" then
				hs.invincible = true
			end
			pcall(ea.queue_command_master, unit, "health", "set_invincible", true)
			C._k14_eject_inv[unit] = {
				expire = C.now_sec() + 1.8,
				was_inv = was_inv,
				hs = hs,
			}
		end

		-- 3) 通知载具主端强制离座清理 seated_units 与子炮塔 controller_unit
		if seat_u and C.unit_alive(seat_u) and type(ea.owner) == "function"
			and type(comp) == "table" and type(comp.trigger_rpc_event_to) == "function" then
			local ok_o, owner_peer = pcall(ea.owner, seat_u)
			if ok_o and owner_peer ~= nil then
				pcall(comp.trigger_rpc_event_to, comp, owner_peer, "rpc_on_want_to_exit_seat", seat_u, unit, true)
			end
		end

		-- 4) 切回 CharacterStateIdle（Seated.on_exit 会自动先排 mover:enable 并恢复外观/背包/镜头/过滤器）
		local csm = rawget(_G, "CharacterStateMachine")
		local idle_st = rawget(_G, "CharacterStateIdle")
		if from_seated then
			if type(csm) == "table" and type(csm.change_state) == "function" and idle_st ~= nil then
				pcall(csm.change_state, unit, ctx, idle_st)
			else
				local css = rawget(_G, "CharacterStateSeated")
				if type(css) == "table" and type(css.on_exit) == "function" then
					pcall(css.on_exit, unit, ctx, nil, comp)
				else
					cs.current_seat_unit = nil
					cs.current_seat_unit_health_state = nil
					cs.collision_enabled = true
					pcall(ea.queue_command_master, unit, "mover", "enable")
				end
			end
		else
			-- 来自 CharacterStateInteract（上车过渡帧）：显式清座并排 mover:enable
			cs.current_seat_unit = nil
			cs.current_seat_unit_health_state = nil
			cs.collision_enabled = true
			pcall(ea.queue_command_master, unit, "mover", "enable")
			pcall(ea.queue_command_master, unit, "interactor", "set_enabled", true)
			if type(ea.has_component) == "function" then
				local ok_c, has_c = pcall(ea.has_component, unit, "customization")
				if ok_c and has_c then
					pcall(ea.queue_command_master, unit, "customization", "set_silhouette_visible", true)
					pcall(ea.queue_command_master, unit, "customization", "set_visible", true)
				end
			end
			if type(csm) == "table" and type(csm.change_state) == "function" and idle_st ~= nil then
				pcall(csm.change_state, unit, ctx, idle_st)
			end
		end

		-- 5) 严格在 mover:enable 之后排 position 与向外上方 velocity（不用 impulse 避 mover=nil 风险）
		local pos_box = { x = exit_pos.x or 0, y = exit_pos.y or 0, z = exit_pos.z or 0 }
		local v3a = rawget(_G, "Vector3Aux")
		if type(v3a) == "table" and type(v3a.box) == "function" then
			local ok_b, b = pcall(v3a.box, {}, exit_pos)
			if ok_b and b ~= nil then pos_box = b end
		end
		local vel_tbl = { x = (dir_x or 1) * 6.5, y = (dir_y or 0) * 6.5, z = 4.5 }
		if type(comp) == "table" and type(comp.queue_command_master) == "function" then
			pcall(comp.queue_command_master, comp, unit, "mover", "position", pos_box)
			pcall(comp.queue_command_master, comp, unit, "mover", "velocity", vel_tbl)
		else
			pcall(ea.queue_command_master, unit, "mover", "position", pos_box)
			pcall(ea.queue_command_master, unit, "mover", "velocity", vel_tbl)
		end

		return true
	end

	C._wrap_k14_eject = function(css, csi)
		local installed = false
		if type(css) == "table" and type(css.update) == "function" and not rawget(css, "_hb_ctl_k14_css_upd") then
			local orig_upd = css.update
			css.update = function(unit, ctx, dt, comp, ...)
				local by_k14 = C.on("k14_eject_on", false)
				local by_god = pp_god_true()
				if (by_k14 or by_god) and unit and type(ctx) == "table" and type(ctx.state) == "table" then
					local state = C.current_game_state()
					local cs = ctx.state
					local seat_u = cs.current_seat_unit
					if seat_u and C.unit_alive(seat_u) and (by_god or C.is_player_vehicle(seat_u)) then
						local seat_dead = (type(cs.current_seat_unit_health_state) == "table" and cs.current_seat_unit_health_state.is_dead == true)
							or C.is_unit_dead(state, seat_u)
						if seat_dead and not C.is_unit_dead(state, unit) then
							local is_local
							if type(C.is_local_master_char) == "function" then
								is_local = (C.is_local_master_char(state, unit, cs) ~= nil)
							else
								is_local = (C.comp_master_state(state, "character", unit) ~= nil)
							end
							if is_local then
								local ok_e, done = pcall(C._k14_do_eject, unit, ctx, comp, seat_u, true, by_god)
								if ok_e and done then
									return
								end
								if not ok_e then
									C.log_limited("k14_eject_seated", done)
								end
							end
						end
					end
				end
				return orig_upd(unit, ctx, dt, comp, ...)
			end
			css._hb_ctl_k14_css_upd = true
			C.log("装上了：CharacterStateSeated.update (k14_eject)", "INFO")
			installed = true
		end

		if type(csi) == "table" and type(csi.update) == "function" and not rawget(csi, "_hb_ctl_k14_csi_upd") then
			local orig_iupd = csi.update
			csi.update = function(unit, ctx, dt, comp, ...)
				local by_k14 = C.on("k14_eject_on", false)
				local by_god = pp_god_true()
				if (by_k14 or by_god) and unit and type(ctx) == "table" and type(ctx.state) == "table" then
					local state = C.current_game_state()
					local cs = ctx.state
					local seat_u = cs.current_seat_unit
					if seat_u and C.unit_alive(seat_u) and (by_god or C.is_player_vehicle(seat_u)) then
						local seat_dead = (type(cs.current_seat_unit_health_state) == "table" and cs.current_seat_unit_health_state.is_dead == true)
							or C.is_unit_dead(state, seat_u)
						if seat_dead and not C.is_unit_dead(state, unit) then
							local is_local
							if type(C.is_local_master_char) == "function" then
								is_local = (C.is_local_master_char(state, unit, cs) ~= nil)
							else
								is_local = (C.comp_master_state(state, "character", unit) ~= nil)
							end
							if is_local then
								local ok_e, done = pcall(C._k14_do_eject, unit, ctx, comp, seat_u, false, by_god)
								if ok_e and done then
									return
								end
								if not ok_e then
									C.log_limited("k14_eject_interact", done)
								end
							end
						end
					end
				end
				return orig_iupd(unit, ctx, dt, comp, ...)
			end
			csi._hb_ctl_k14_csi_upd = true
			C.log("装上了：CharacterStateInteract.update (k14_eject)", "INFO")
			installed = true
		end

		return installed
	end

	C._k14_release_eject_inv = function(state, unit, rec)
		if not unit or type(rec) ~= "table" or rec.was_inv then return end
		if not C.unit_alive(unit) then return end
		if C._k14_is_in_extract(state, unit) then return end
		if type(rec.hs) == "table" and rec.hs.invincible == true then
			rec.hs.invincible = false
		end
		local cur_hs = C.health_master_state(state, unit)
		if type(cur_hs) == "table" and cur_hs.invincible == true then
			cur_hs.invincible = false
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.queue_command_master) == "function" then
			pcall(ea.queue_command_master, unit, "health", "set_invincible", false)
		end
	end

	C.step_k14_eject_inv = function(state, now)
		if next(C._k14_eject_inv) == nil then return end
		local eject_on = C.on("k14_eject_on", false)
		local to_del = {}
		for u, rec in pairs(C._k14_eject_inv) do
			if not C.unit_alive(u) or (not eject_on) or now >= (rec.expire or 0) then
				to_del[#to_del + 1] = { u = u, rec = rec }
			end
		end
		for i = 1, #to_del do
			local it = to_del[i]
			C._k14_eject_inv[it.u] = nil
			C._k14_release_eject_inv(state, it.u, it.rec)
		end
	end

	-- ============================================================ E077 载具核融自爆（K14 载具部分）
	-- 原版依据：8 项白名单玩家载具 health_info.authoritative=true，主端由 HealthComponent 扣血或 constitution_decay 致死；
	-- 严格排除敌方载具（如 cyborg_ifv），每辆车在活->死边沿仅触发一次 CustomModifiersMod.safe_explosion。
	C._k14_trigger_nuke_once = function(state, vu, veh_st, now)
		if not vu or not C.is_player_vehicle(vu) then return false end
		if type(veh_st) == "table" and veh_st._hb_k14_nuked then return false end
		local prev_t = C._k14_nuked[vu]
		if type(prev_t) == "number" and (now - prev_t) < 30 then return false end

		if type(veh_st) == "table" then
			veh_st._hb_k14_nuked = true
			veh_st._hb_k14_seen_alive = false
		end
		C._k14_nuked[vu] = now
		C._k14_veh_alive_t[vu] = nil

		local mode = tostring(C.p("k14_nuke_mode", "off"))
		if mode ~= "medium" and mode ~= "hellbomb" then
			return false
		end
		local pos = C._k14_unit_pos(vu)
		if not pos then return false end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" or type(cm.safe_explosion) ~= "function" then
			return false
		end
		local dmg = (mode == "hellbomb") and 2500 or 800
		local rad = (mode == "hellbomb") and 15.0 or 7.5
		local ok, res = pcall(cm.safe_explosion, state, pos, dmg, rad, vu)
		if not ok then
			C.log_limited("k14_nuke_explosion", res)
			return false
		end
		return res == true
	end

	C.step_k14_nuke = function(state, now)
		local masters = C._k14_comp_entities(state, "vehicle", "master")
		if type(masters) ~= "table" then return end
		for vu, ctx in pairs(masters) do
			if vu and C.unit_alive(vu) and C.is_player_vehicle(vu) then
				local st = type(ctx) == "table" and ctx.state or nil
				local dead = C.is_unit_dead(state, vu)
				if not dead then
					if type(st) == "table" then
						st._hb_k14_seen_alive = true
					end
					C._k14_veh_alive_t[vu] = now
				else
					local was_alive = (type(st) == "table" and st._hb_k14_seen_alive == true)
						or (type(C._k14_veh_alive_t[vu]) == "number" and (now - C._k14_veh_alive_t[vu]) < 600)
					if was_alive then
						C._k14_trigger_nuke_once(state, vu, st, now)
					end
				end
			end
		end
	end

	-- ============================================================ E078 载具能量护盾与乘员护盾包继承
	-- 原版依据：
	-- - 全部 8 项玩家载具 health_info.authoritative=true，filter_slave_command:733-751 对无 character 单位完全不扣血不发 RPC，
	--   仅主端 HealthComponent.command_master 权威扣血，故虚拟护盾只在载具主端维护 100% 同步一致。
	-- - SH-20（unknown_c3b36b92b1db17aa.lua:33-44, 69-96）：backpack_info.character_shield_info.shield = 50 / Mk3 100。
	-- - SH-32（unknown_baf6e4690da6f61e.lua:33-40, 65-84）：无 shield 池，用 enable_damage_zone=1/2（对应 400/600 护甲区），
	--   按护甲区 25% 折算为 100 / 150 虚拟盾容，与 SH-20 量级匹配。
	-- - 走 HellBoxBus.add("damage", "k14_veh_shield", ...)，配 HealthComponent.command_master 栈帧守卫确保每次受击仅扣一次盾。
	C._k14_passenger_shield_bonus = function(state, vu)
		local seat_st = C.comp_master_state(state, "seat", vu) or C.comp_slave_state(state, "seat", vu)
		local seated = type(seat_st) == "table" and seat_st.seated_units or nil
		if type(seated) ~= "table" then return 0 end

		local bonus = 0
		local seen = {}
		local ls = rawget(_G, "LoadoutSettings")
		local lsm = rawget(_G, "LuaSettingsManager")
		local ea = rawget(_G, "EntityAux")

		for _, pu in pairs(seated) do
			if pu and not seen[pu] and C.unit_alive(pu) then
				seen[pu] = true
				local csi = (type(C.get_sh20_info) == "function") and C.get_sh20_info(state, pu) or nil
				if type(csi) == "table" and type(csi.shield) == "number" and csi.shield > 0 then
					bonus = bonus + csi.shield
				else
					local inv = C.comp_master_state(state, "inventory", pu) or C.comp_slave_state(state, "inventory", pu)
					local bp = type(inv) == "table" and inv.backpack or nil
					if bp and C.unit_alive(bp) then
						local upg = 0
						if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
							local ok_u, has_u = pcall(ea.has_component, bp, "upgradeable")
							if ok_u and has_u then
								local ok_st, ust = pcall(ea.state, bp, "upgradeable")
								if ok_st and type(ust) == "table" and type(ust.upgrade_value) == "number" then
									upg = ust.upgrade_value
								end
							end
						end
						local cfg = nil
						if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
							local ok_s, res = pcall(ls.get_upgraded_settings, bp, upg)
							if ok_s and type(res) == "table" then cfg = res end
						end
						if not cfg and type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
							local ok_s, res = pcall(lsm.get_settings_by_unit, lsm, bp)
							if ok_s and type(res) == "table" then cfg = res end
						end
						local bi = type(cfg) == "table" and cfg.backpack_info or nil
						if type(bi) == "table" and type(bi.character_shield_info) == "table" and type(bi.character_shield_info.shield) == "number" and bi.character_shield_info.shield > 0 then
							bonus = bonus + bi.character_shield_info.shield
						elseif (type(bi) == "table" and type(bi.enable_damage_zone) == "number" and bi.enable_damage_zone > 0)
							or C._k14_unit_is_a(bp, C.K14_SH32_PATH) then
							local zone = (type(bi) == "table" and tonumber(bi.enable_damage_zone)) or 1
							bonus = bonus + ((zone >= 2) and 150 or 100)
						end
					end
				end
			end
		end
		return bonus
	end

	C._k14_calc_vehicle_max_shield = function(state, vu)
		local base = math.floor(C.num("k14_shield", 0, 0, 2000) + 0.5)
		local inherit = C.on("k14_shield_inherit_on", false)
		local bonus = inherit and C._k14_passenger_shield_bonus(state, vu) or 0
		return math.max(0, base + bonus)
	end

	C._k14_calc_post_armor = function(state, unit, data)
		if not unit or type(data) ~= "table" then return 0 end
		local power = tonumber(data.power) or 0
		if power <= 0 then return 0 end

		local hs = nil
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_s, st = pcall(ea.state, unit, "health")
			if ok_s and type(st) == "table" then hs = st end
		end
		hs = hs or C.health_slave_state(state, unit) or C.health_master_state(state, unit)

		local armor = 0
		if type(hs) == "table" and not data.armorignore then
			local zone = nil
			local dz = hs.damage_zones
			local ang_hit = tonumber(data.angle_hit)
			local bit_aux = rawget(_G, "BitAux")
			if type(dz) == "table" and ang_hit ~= nil and type(bit_aux) == "table" and type(bit_aux.is_bit_set) == "function" and hs.enabled_damage_zones ~= nil then
				for i, z in ipairs(dz) do
					if type(z) == "table" and bit_aux.is_bit_set(hs.enabled_damage_zones, i) then
						local a = (type(z.max) == "number" and type(z.min) == "number" and z.max > math.pi and ang_hit <= z.min)
							and (ang_hit + math.pi * 2) or ang_hit
						if type(z.min) == "number" and type(z.max) == "number" and a > z.min and a <= z.max then
							zone = z
							break
						end
					end
				end
			end
			local a_min = (zone and tonumber(zone.armor_min)) or tonumber(hs.armor_min) or 0
			local a_max = (zone and tonumber(zone.armor_max)) or tonumber(hs.armor_max) or a_min
			local t = C.clamp(((tonumber(data.angle_incidence) or 0) * 2) / math.pi, 0, 1)
			armor = a_min + (a_max - a_min) * t
			if data.ignore_armor then
				armor = 0
			elseif data.armorpiercing then
				armor = math.max(0, armor - 15)
			end
		end

		local dt_mul = tonumber(data.delta_time) or 1
		return math.max((power - armor) * dt_mul, 0)
	end

	C._k14_play_shield_fx = function(state, victim, data)
		if not victim or not C.unit_alive(victim) then return end
		local sei = type(data) == "table" and data.surface_effect_info or nil
		local sem = rawget(_G, "SurfaceEffectManager")
		if not sem and type(state) == "table" then
			local em = state.entity_manager
			local hc = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
			sem = type(hc) == "table" and hc.surface_effect_manager or nil
		end
		local v3a = rawget(_G, "Vector3Aux")
		local V3 = rawget(_G, "Vector3")
		if type(sei) == "table" and type(sem) == "table" and type(sem.play_effect_linked) == "function"
			and type(v3a) == "table" and type(v3a.unbox) == "function" then
			local ok_p, pos = pcall(v3a.unbox, sei.position)
			local ok_n, nrm = pcall(v3a.unbox, sei.normal)
			if ok_p and pos and ok_n and nrm then
				local up = (type(V3) == "table" and type(V3.up) == "function" and V3.up()) or C._k14_make_vec3(0, 0, 1)
				pcall(sem.play_effect_linked, sem, victim, sei.effect_hit or "projectile", pos, nrm, up, "shield")
				return
			end
		end
		local wp = type(state) == "table" and state.world_proxy or nil
		local world = (type(wp) == "table" and type(wp.get_world) == "function" and select(2, pcall(wp.get_world, wp))) or (type(state) == "table" and state.world) or nil
		local W = rawget(_G, "World")
		local Q = rawget(_G, "Quaternion")
		local app = rawget(_G, "Application")
		if world and type(W) == "table" and type(W.create_particles) == "function" then
			local can = true
			if type(app) == "table" and type(app.can_get) == "function" then
				local ok_c, yes = pcall(app.can_get, "particles", "effects/surface_effects/projectile_shield")
				can = ok_c and yes == true
			end
			if can then
				local pos = C._k14_unit_pos(victim)
				if pos then
					local fx_pos = C._k14_make_vec3(pos.x or 0, pos.y or 0, (pos.z or 0) + 1.0)
					local rot = (type(Q) == "table" and type(Q.identity) == "function" and Q.identity()) or nil
					pcall(W.create_particles, world, "effects/surface_effects/projectile_shield", fx_pos, rot)
				end
			end
		end
	end

	C.step_k14_shields = function(state, dt, now)
		local base = math.floor(C.num("k14_shield", 0, 0, 2000) + 0.5)
		local inherit = C.on("k14_shield_inherit_on", false)
		if base <= 0 and not inherit then
			if next(C._k14_veh_shields) ~= nil then
				C._k14_veh_shields = {}
			end
			return
		end

		local delay = C.num("k14_shield_delay", 4, 2, 10)
		local regen_rate = 150
		local step_dt = (type(dt) == "number" and dt > 0) and dt or 0
		local masters = C._k14_comp_entities(state, "vehicle", "master")
		local active = {}

		if type(masters) == "table" then
			for vu in pairs(masters) do
				if vu and C.unit_alive(vu) and C.is_player_vehicle(vu) and not C.is_unit_dead(state, vu) then
					local max_sh = C._k14_calc_vehicle_max_shield(state, vu)
					if max_sh > 0 then
						active[vu] = true
						local rec = C._k14_veh_shields[vu]
						if type(rec) ~= "table" then
							rec = {
								cur = max_sh,
								max = max_sh,
								last_hit_t = -100,
								born_t = now,
								seen_t = now,
							}
							C._k14_veh_shields[vu] = rec
						else
							local prev_max = rec.max or 0
							rec.max = max_sh
							rec.seen_t = now
							if max_sh < rec.cur then
								rec.cur = max_sh
							elseif max_sh > prev_max and (now - (rec.last_hit_t or -100)) >= delay then
								-- 脱战时乘员带盾上车即时补足新增上限；交战中不靠反复上下车白嫖满盾
								rec.cur = math.min(max_sh, rec.cur + (max_sh - prev_max))
							end
							if rec.cur < rec.max and (now - (rec.last_hit_t or -100)) >= delay and step_dt > 0 then
								rec.cur = math.min(rec.max, rec.cur + regen_rate * step_dt)
							end
						end
					end
				end
			end
		end

		for vu in pairs(C._k14_veh_shields) do
			if not active[vu] then
				C._k14_veh_shields[vu] = nil
			end
		end
	end

	C._k14_hc_pool = C._k14_hc_pool or {}
	C._k14_hc_stack_pool = C._k14_hc_stack_pool or {}
	C._k14_hc_depth = 0
	C._k14_hc_pre = function(self, unit, ctx, cmd, data)
		if unit == nil then return nil end
		local is_pveh = C.is_player_vehicle(unit) or false
		local is_pdef = (not is_pveh) and C.is_player_defense(unit) or false
		local is_en = (not is_pveh) and (not is_pdef) and C.on("k15_grow_on", false) and C.is_enemy(unit) or false
		if not is_pveh and not is_pdef and not is_en then return nil end

		local state = C.current_game_state()
		local hs = (type(ctx) == "table" and type(ctx.state) == "table" and ctx.state) or C.health_master_state(state, unit)
		local pre_alive = (type(hs) == "table") and (not C.is_unit_dead(state, unit)) or false

		local pushed = false
		if is_pveh and cmd == "do_damage" and type(data) == "table" then
			local stack = C._k14_hc_cm_stack
			local sd = #stack + 1
			local s_ent = C._k14_hc_stack_pool[sd]
			if not s_ent then
				s_ent = {}
				C._k14_hc_stack_pool[sd] = s_ent
			end
			s_ent.unit = unit
			s_ent.data = data
			s_ent.consumed = false
			s_ent.ratio = 1.0
			stack[sd] = s_ent
			pushed = true
		end

		C._k14_hc_depth = C._k14_hc_depth + 1
		local d = C._k14_hc_depth
		local slot = C._k14_hc_pool[d]
		if not slot then
			slot = {}
			C._k14_hc_pool[d] = slot
		end
		slot.state = state
		slot.is_pveh = is_pveh
		slot.is_pdef = is_pdef
		slot.is_en = is_en
		slot.pre_alive = pre_alive
		slot.pushed = pushed
		return nil, nil, d
	end
	C._k14_hc_post = function(self, unit, ctx, cmd, data, a6, orig_cm, d, ok)
		local slot = C._k14_hc_pool[d]
		local state = slot and slot.state or nil
		local is_pveh = slot and slot.is_pveh or false
		local is_pdef = slot and slot.is_pdef or false
		local is_en = slot and slot.is_en or false
		local pre_alive = slot and slot.pre_alive or false
		local pushed = slot and slot.pushed or false
		if slot then slot.state = nil end
		C._k14_hc_depth = d - 1
		if pushed then
			local stack = C._k14_hc_cm_stack
			local top = stack[#stack]
			if top then
				top.unit = nil
				top.data = nil
			end
			stack[#stack] = nil
		end
		if not ok then return end
		-- E077 载具直接打死边沿即时触发核融自爆（与 step_k14_nuke 共用 _hb_k14_nuked 防重）
		if is_pveh and pre_alive and C.is_unit_dead(state, unit) then
			local vst = C.comp_master_state(state, "vehicle", unit)
			C._k14_trigger_nuke_once(state, unit, vst, C.now_sec())
		elseif is_pdef and pre_alive and C.is_unit_dead(state, unit) then
			-- E077 K15 炮台/电塔被打爆边沿即时触发殉爆（与到期退场共用一次性锁防重）
			C._k15_trigger_boom_once(state, unit, "destroyed", C.now_sec())
		elseif is_en and pre_alive and C.is_unit_dead(state, unit) and cmd == "do_damage" and type(data) == "table" and data.attacker_unit then
			-- E088 炮台成长敌军击杀兜底（按 victim 5s 去重）
			C._k15_record_turret_kill(state, unit, data.attacker_unit)
		end
	end

	C._wrap_k14_health_cm = function(hc)
		if type(hc) ~= "table" or type(hc.command_master) ~= "function" or rawget(hc, "_hb_ctl_k14_hc_cm") then
			return false
		end
		bus.on_health_cmd("controls_k14_veh", {
			order = 320,
			cmds = { do_damage = true, set_hitpoints = true },
			active = C.has_active_params,
			pre = C._k14_hc_pre,
			post = C._k14_hc_post,
			need_finally = true,
		}, hc)
		hc._hb_ctl_k14_hc_cm = true
		C.log("装上了：HealthComponent.command_master (k14_vehicle_shield_nuke)", "INFO")
		return true
	end

	-- 伤害总线贡献者：E078 载具能量护盾（仅在 command_master 扣一次盾，command_slave 复用同次比例不重复扣）
	if type(bus.add) == "function" then
		bus.add("damage", "k14_veh_shield", function(state, victim, data, comp)
			if comp ~= "health" or not victim or type(data) ~= "table" then
				return 1.0
			end
			if not C.is_player_vehicle(victim) then
				return 1.0
			end

			local stack = C._k14_hc_cm_stack
			local top = stack[#stack]
			if top and top.unit == victim and top.data == data then
				if top.consumed then
					return top.ratio or 1.0
				end
				top.consumed = true

				local max_sh = C._k14_calc_vehicle_max_shield(state, victim)
				if max_sh <= 0 then
					top.ratio = 1.0
					return 1.0
				end
				local sh = C._k14_veh_shields[victim]
				local now = C.now_sec()
				if type(sh) ~= "table" then
					if C.is_unit_dead(state, victim) then
						top.ratio = 1.0
						return 1.0
					end
					sh = { cur = max_sh, max = max_sh, last_hit_t = -100, born_t = now, seen_t = now }
					C._k14_veh_shields[victim] = sh
				else
					sh.max = max_sh
					if sh.cur > max_sh then sh.cur = max_sh end
					sh.seen_t = now
				end

				local pre_dmg = C._k14_calc_post_armor(state, victim, data)
				if pre_dmg <= 0 then
					top.ratio = 1.0
					return 1.0
				end

				sh.last_hit_t = now
				if sh.cur <= 0 then
					top.ratio = 1.0
					data._hb_k14_sh_ratio = 1.0
					data._hb_k14_sh_unit = victim
					data._hb_k14_sh_frame = bus._frame or 0
					return 1.0
				end

				if sh.cur >= pre_dmg then
					sh.cur = sh.cur - pre_dmg
					top.ratio = 0.0
					data._hb_k14_sh_ratio = 0.0
					data._hb_k14_sh_unit = victim
					data._hb_k14_sh_frame = bus._frame or 0
					pcall(C._k14_play_shield_fx, state, victim, data)
					return 0.0
				end

				local rem = pre_dmg - sh.cur
				sh.cur = 0
				local ratio = C.clamp(rem / pre_dmg, 0.0, 1.0)
				top.ratio = ratio
				data._hb_k14_sh_ratio = ratio
				data._hb_k14_sh_unit = victim
				data._hb_k14_sh_frame = bus._frame or 0
				pcall(C._k14_play_shield_fx, state, victim, data)
				return ratio
			end

			-- 非 command_master（如同机 command_slave 播受击特效）：绝不重复扣盾，仅沿用本次同单位同帧结算比例（防 TempTable 复用串味）
			if type(data._hb_k14_sh_ratio) == "number" and data._hb_k14_sh_unit == victim
				and math.abs((bus._frame or 0) - (data._hb_k14_sh_frame or -99)) <= 2 then
				return data._hb_k14_sh_ratio
			end
			return 1.0
		end, function()
			return (C.num("k14_shield", 0, 0, 2000) > 0) or C.on("k14_shield_inherit_on", false)
		end)
	end

	-- ============================================================ E079 坐车保留随身无人机
	-- 原版依据：
	-- - character_state_seated.lua:59-61（on_enter 发 drone_station:set_force_dock(true)）
	-- - character_state_seated.lua:270-272（on_exit 发 drone_station:set_force_dock(false)）
	-- - drone_station_component.lua:81-88（收到 set_force_dock(false) 会无条件置 docked_timer=0 立刻补满弹药起飞）
	-- 处理：on_enter 仅拦 set_force_dock(true)；on_exit 仅在 drone_station.force_dock~=true 时拦 set_force_dock(false) 防下车白嫖瞬时装填。
	C._wrap_k14_keep_drone = function(css)
		local installed = false
		if type(css) == "table" and type(css.on_enter) == "function" and not rawget(css, "_hb_ctl_k14_css_enter") then
			local orig_enter = css.on_enter
			css.on_enter = function(...)
				local ea = rawget(_G, "EntityAux")
				if C.on("k14_keep_drone_on", false) and type(ea) == "table" and type(ea.queue_command_master) == "function" then
					local orig_qcm = ea.queue_command_master
					local filtered = function(u, comp, cmd, data, ...)
						if comp == "drone_station" and cmd == "set_force_dock" and data == true then
							return
						end
						return orig_qcm(u, comp, cmd, data, ...)
					end
					return C.with_overrides(ea, { queue_command_master = filtered }, orig_enter, ...)
				end
				return orig_enter(...)
			end
			css._hb_ctl_k14_css_enter = true
			C.log("装上了：CharacterStateSeated.on_enter (k14_keep_drone)", "INFO")
			installed = true
		end

		if type(css) == "table" and type(css.on_exit) == "function" and not rawget(css, "_hb_ctl_k14_css_exit") then
			local orig_exit = css.on_exit
			css.on_exit = function(...)
				local ea = rawget(_G, "EntityAux")
				if C.on("k14_keep_drone_on", false) and type(ea) == "table" and type(ea.queue_command_master) == "function" then
					local orig_qcm = ea.queue_command_master
					local state = C.current_game_state()
					local filtered = function(u, comp, cmd, data, ...)
						if comp == "drone_station" and cmd == "set_force_dock" and data == false then
							local ds = C.comp_master_state(state, "drone_station", u)
							if not (type(ds) == "table" and ds.force_dock == true) then
								return
							end
						end
						return orig_qcm(u, comp, cmd, data, ...)
					end
					return C.with_overrides(ea, { queue_command_master = filtered }, orig_exit, ...)
				end
				return orig_exit(...)
			end
			css._hb_ctl_k14_css_exit = true
			C.log("装上了：CharacterStateSeated.on_exit (k14_keep_drone)", "INFO")
			installed = true
		end

		return installed
	end

	-- ============================================================ E081 只有一辆车（锁载具战备槽 + 唯一载具追踪与倒计时重生）
	-- 原版/已有依据：
	-- - 复用 K12 E061 的 C.add_slot_block_contrib 期望状态对账（自动含 Hud.draw_stratagem 双销毁保护与 var_0_3 保护）
	-- - 复用 custom_modifiers.lua:3185-3194 开局空投与导出的 CustomModifiersMod.safe_drop_strat / STARTER_VEH_STRAT
	-- - 载具死后由房主倒计时并在活潜兵旁安全地面重新空投（客机仅做观测型倒计时显示与换房主平滑接管，绝不发空投）
	if type(C.add_slot_block_contrib) == "function" then
		C.add_slot_block_contrib("k14_unique_lock", function(state, unit, inv_st, player_slots, want_blocked)
			if not C.on("k14_unique_on", false) then return end
			local sveh = tostring(C.p("starter_veh", "none"))
			if sveh == "none" or not C.K14_STARTER_VEH_UNIT[sveh] then return end
			for p = 1, #player_slots do
				local ps = player_slots[p]
				if type(ps.def) == "table" and C.strat_category_of(ps.def) == "vehicle" then
					want_blocked[ps.idx] = true
				end
			end
		end)
	end

	C._k14_reset_unique = function(veh_type)
		C._k14_unique = {
			phase = "idle",
			veh_unit = nil,
			seen_dead = {},
			drop_sent_t = 0,
			drop_pos = nil,
			respawn_rem = 0,
			veh_type = veh_type,
		}
	end

	C._k14_find_tracked_vehicle = function(state, expected_path, seen_dead, ref_pos)
		local seen = {}
		local best_u, best_d = nil, math.huge
		local rx = (ref_pos and ref_pos.x) or nil
		local ry = (ref_pos and ref_pos.y) or nil
		for _, side in ipairs({ "master", "slave" }) do
			local ents = C._k14_comp_entities(state, "vehicle", side)
			if type(ents) == "table" then
				for vu in pairs(ents) do
					if vu and not seen[vu] and not (seen_dead and seen_dead[vu]) then
						seen[vu] = true
						if C.unit_alive(vu) and C.vehicle_unit_path(vu) == expected_path and not C.is_unit_dead(state, vu) then
							if rx ~= nil and ry ~= nil then
								local p = C._k14_unit_pos(vu)
								local d = p and ((p.x - rx) * (p.x - rx) + (p.y - ry) * (p.y - ry)) or 1e9
								if d < best_d then
									best_d = d
									best_u = vu
								end
							else
								return vu
							end
						end
					end
				end
			end
		end
		return best_u
	end

	C._k14_pick_alive_avatar = function(state)
		local avs = C.all_alive_avatars(state)
		if type(avs) ~= "table" or #avs == 0 then return nil end
		for i = 1, #avs do
			local av = avs[i]
			if C.unit_alive(av) and not C.is_unit_dead(state, av) then
				return av
			end
		end
		return nil
	end

	C._k14_find_safe_drop_pos = function(state, av_pos)
		if not av_pos then return nil end
		-- 真实游戏中 HellBoxPlay.spawn_custom_drop 自带 SpatialSpawnUtlity.generate_points_in_donut(2.5..7m) + drop_ground 避水/悬崖；
		-- 直接传潜兵坐标可确保落点恒距潜兵 2.5～7m 且不砸头。离线桩或缺少 SpatialSpawnUtlity 时自己算 5m 安全地面点。
		local ssu = rawget(_G, "SpatialSpawnUtlity")
		if type(ssu) == "table" and type(ssu.generate_points_in_donut) == "function" then
			return av_pos
		end
		local bx, by, bz = av_pos.x or 0, av_pos.y or 0, av_pos.z or 0
		local pw = C.get_physics_world(state)
		local PW = rawget(_G, "PhysicsWorld")
		local A = rawget(_G, "Actor")
		local U = rawget(_G, "Unit")
		local has_ray = (pw ~= nil and type(PW) == "table" and type(PW.immediate_raycast) == "function"
			and type(A) == "table" and type(A.unit) == "function")
		local down_vec = (type(rawget(_G, "Vector3")) == "table" and type(Vector3.down) == "function" and Vector3.down())
			or C._k14_make_vec3(0, 0, -1)

		for step = 0, 7 do
			local ang = step * (math.pi * 0.25)
			local cx, cy = bx + math.cos(ang) * 5.0, by + math.sin(ang) * 5.0
			if has_ray then
				local ok_r, hit, hit_pos, _dist, _norm, actor = pcall(
					PW.immediate_raycast, pw, C._k14_make_vec3(cx, cy, bz + 4.0), down_vec, 10.0, "closest", "collision_filter", "spawn_check"
				)
				if ok_r and hit and hit_pos and actor then
					local ok_u, hu = pcall(A.unit, actor)
					local has_surf = true
					if ok_u and hu and type(U) == "table" and type(U.has_data) == "function" then
						local ok_d, hs_d = pcall(U.has_data, hu, "surface_properties")
						has_surf = ok_d and hs_d == true
					end
					if has_surf and (hit_pos.z or 0) > -0.2 then
						return C._k14_make_vec3(cx, cy, (hit_pos.z or bz) + 0.05)
					end
				end
			else
				return C._k14_make_vec3(cx, cy, bz)
			end
		end
		return C._k14_make_vec3(bx + 5.0, by, bz)
	end

	C.step_k14_unique = function(state, dt, now)
		local unique_on = C.on("k14_unique_on", false)
		local sveh = tostring(C.p("starter_veh", "none"))
		local expected_path = C.K14_STARTER_VEH_UNIT[sveh]
		if not unique_on or not expected_path then
			if type(C._k14_unique) == "table" and C._k14_unique.phase ~= "idle" then
				C._k14_reset_unique(nil)
			end
			return
		end

		local u = C._k14_unique
		if type(u) ~= "table" or u.veh_type ~= sveh then
			C._k14_reset_unique(sveh)
			u = C._k14_unique
		end

		local cm = rawget(_G, "CustomModifiersMod")
		local is_host = (type(state) == "table" and state.is_server == true)
		local step_dt = (type(dt) == "number" and dt > 0) and dt or 0

		if u.phase == "idle" then
			u.phase = "wait_initial"
		end

		if u.phase == "wait_initial" then
			local found = C._k14_find_tracked_vehicle(state, expected_path, u.seen_dead, nil)
			if found then
				u.veh_unit = found
				u.phase = "alive"
			elseif type(cm) == "table" and cm.starter_veh_done == true then
				u.phase = "wait_spawn"
				u.drop_sent_t = now
			end
			return
		end

		if u.phase == "wait_spawn" then
			local ref = u.drop_pos
			if not ref then
				local av = C._k14_pick_alive_avatar(state)
				ref = av and C._k14_unit_pos(av) or nil
			end
			local found = C._k14_find_tracked_vehicle(state, expected_path, u.seen_dead, ref)
			if found then
				u.veh_unit = found
				u.phase = "alive"
				u.respawn_rem = 0
				return
			end
			-- 房主兜底：若投放后 25 秒仍未出现载具，重试空投
			if is_host and (now - (u.drop_sent_t or 0)) >= 25.0 then
				local strat_tbl = (type(cm) == "table" and type(cm.STARTER_VEH_STRAT) == "table") and cm.STARTER_VEH_STRAT or C.K14_STARTER_VEH_STRAT
				local strat_name = strat_tbl[sveh]
				local drop_fn = type(cm) == "table" and cm.safe_drop_strat or nil
				local av = C._k14_pick_alive_avatar(state)
				if strat_name and type(drop_fn) == "function" and av then
					local near_pos = C._k14_find_safe_drop_pos(state, C._k14_unit_pos(av))
					local ok_d, ok_res = pcall(drop_fn, state, strat_name, near_pos)
					if ok_d and ok_res then
						u.drop_pos = near_pos
						u.drop_sent_t = now
					else
						u.drop_sent_t = now - 22.0
					end
				end
			end
			return
		end

		if u.phase == "alive" then
			local vu = u.veh_unit
			if not vu or not C.unit_alive(vu) or C.is_unit_dead(state, vu) then
				if vu then
					u.seen_dead[vu] = now
				end
				u.veh_unit = nil
				u.respawn_rem = math.floor(C.num("k14_unique_respawn", 60, 15, 180) + 0.5)
				u.phase = "cooldown"
			end
			return
		end

		if u.phase == "cooldown" then
			-- 若客机侧提前观测到房主新空投的载具落地，直接同步转 alive
			local early = C._k14_find_tracked_vehicle(state, expected_path, u.seen_dead, nil)
			if early then
				u.veh_unit = early
				u.phase = "alive"
				u.respawn_rem = 0
				return
			end

			u.respawn_rem = math.max(0, (u.respawn_rem or 0) - step_dt)
			if u.respawn_rem <= 0 and is_host then
				local strat_tbl = (type(cm) == "table" and type(cm.STARTER_VEH_STRAT) == "table") and cm.STARTER_VEH_STRAT or C.K14_STARTER_VEH_STRAT
				local strat_name = strat_tbl[sveh]
				local drop_fn = type(cm) == "table" and cm.safe_drop_strat or nil
				local av = C._k14_pick_alive_avatar(state)
				if strat_name and type(drop_fn) == "function" and av then
					local near_pos = C._k14_find_safe_drop_pos(state, C._k14_unit_pos(av))
					local ok_d, ok_res = pcall(drop_fn, state, strat_name, near_pos)
					if ok_d and ok_res then
						u.drop_pos = near_pos
						u.drop_sent_t = now
						u.phase = "wait_spawn"
						return
					end
				end
				-- 全队阵亡或暂时无法投放：1.5 秒后重试
				u.respawn_rem = 1.5
			end
		end
	end

	-- ============================================================ E082 机甲重步踩踏 + 冲撞/踩踏不伤队友
	-- 原版依据：
	-- - vehicle_component.lua:952-968（仅 apc/bike 车身走 vehicle_info.explosive_info 碾压，exosuit 无踩踏逻辑）
	-- - APC/HAV/Bastion/Bike 机身均无 firearm（全车载武器为独立子单位），故 attacker_unit==车身 100% 专指冲撞碾压
	-- - 机甲踩踏仅在机甲主端每 0.2s 触发，一次仅打 1 只小型非重甲非 Boss 敌人（不批量扣血，踩坑 #10）
	-- - 默认值安全：仅当 k14_ram_mult/k14_ram_speed/k14_stomp_on 任一开启且 k14_stomp_ff_safe_on 为真时拦截队友碾压，参数全默认时 100% 原版。
	if type(bus.add) == "function" then
		bus.add("damage", "k14_ram_stomp_ff", function(state, victim, data, comp)
			if not victim or type(data) ~= "table" then return 1.0 end
			if not C.is_player(victim) then return 1.0 end
			local atk = data.attacker_unit
			if not atk then return 1.0 end
			local ap = C.vehicle_unit_path(atk)
			if ap == "" then return 1.0 end
			if data._hb_k14_stomp == true or data.damage_type == "hb_mech_stomp" then
				return 0.0
			end
			if C.K14_RAM_VEHICLE_SET[ap] == true then
				return 0.0
			end
			return 1.0
		end, function()
			local ram_on = (math.abs(C.num("k14_ram_mult", 1.0, 1.0, 6.0) - 1.0) > 1e-4)
				or (math.abs(C.num("k14_ram_speed", 1.0, 0.2, 1.0) - 1.0) > 1e-4)
			local stomp_on = C.on("k14_stomp_on", false)
			return (ram_on or stomp_on) and C.on("k14_stomp_ff_safe_on", true)
		end)
	end

	C._k14_is_stompable_enemy = function(state, u)
		if not u or not C.unit_alive(u) or not C.is_enemy(u) or C.is_unit_dead(state, u) then
			return false
		end
		local s = (type(C.get_unit_settings) == "function") and C.get_unit_settings(u) or nil
		if type(s) == "table" then
			if s.heavy == true then return false end
			local hi = s.health_info
			if type(hi) == "table" then
				if hi.large == true then return false end
				if type(hi.armor_min) == "number" and hi.armor_min >= 100 then return false end
				if type(hi.health) == "number" and hi.health >= 800 then return false end
			end
		end
		if type(C.is_heavy_enemy) == "function" and C.is_heavy_enemy(u) then
			return false
		end
		local base_hp = (type(bus.unit_hp_base) == "function") and bus.unit_hp_base(state, u) or nil
		if type(base_hp) ~= "number" then
			local _, max_hp = C.get_hp_numbers(state, u)
			base_hp = max_hp or 0
		end
		if base_hp >= 800 then
			return false
		end
		return true
	end

	C._k14_find_stomp_target = function(state, vu, vpos, driver, ff_safe)
		local vx, vy, vz = vpos.x or 0, vpos.y or 0, vpos.z or 0
		local radius = 1.65
		local rad_sq = radius * radius
		local seen = {}
		local best_u, best_d = nil, math.huge

		local function consider(tu)
			if not tu or tu == vu or tu == driver or seen[tu] or not C.unit_alive(tu) then
				return
			end
			seen[tu] = true
			local valid = false
			if C.is_enemy(tu) then
				valid = C._k14_is_stompable_enemy(state, tu)
			elseif (not ff_safe) and C.is_player(tu) then
				valid = (not C.is_unit_dead(state, tu)) and (not C.is_unit_seated(state, tu))
			end
			if not valid then return end
			local tp = C._k14_unit_pos(tu)
			if not tp then return end
			local dz = math.abs((tp.z or 0) - vz)
			if dz > 1.5 then return end
			local dx, dy = (tp.x or 0) - vx, (tp.y or 0) - vy
			local d2 = dx * dx + dy * dy
			if d2 <= rad_sq and d2 < best_d then
				best_d = d2
				best_u = tu
			end
		end

		-- 优先尝试原版 PhysicsWorld.immediate_overlap（同 objective_carry_object_component.lua:317 签名）
		local pw = C.get_physics_world(state)
		local PW = rawget(_G, "PhysicsWorld")
		local M4 = rawget(_G, "Matrix4x4")
		local A = rawget(_G, "Actor")
		if pw and type(PW) == "table" and type(PW.immediate_overlap) == "function"
			and type(M4) == "table" and type(M4.from_translation) == "function"
			and type(A) == "table" and type(A.unit) == "function" then
			local ok_p, pose = pcall(M4.from_translation, vpos)
			if ok_p and pose then
				local ok_ov, actors = pcall(
					PW.immediate_overlap, pw, "shape", "aabb", "pose", pose,
					"size", C._k14_make_vec3(radius, radius, 1.5),
					"collision_filter", "damage_query_ignore_big"
				)
				if ok_ov and type(actors) == "table" then
					for i = 1, #actors do
						local ok_u, au = pcall(A.unit, actors[i])
						if ok_u and au then
							consider(au)
						end
					end
				end
			end
		end

		-- 兜底扫描同屏敌军（上限 16 只，极轻量；兼容未实现 immediate_overlap 的环境及物理层边界）
		local enemies = C._k14_comp_entities(state, "enemy", "slave")
		if type(enemies) == "table" then
			for eu in pairs(enemies) do
				consider(eu)
			end
		end
		local enemies_m = C._k14_comp_entities(state, "enemy", "master")
		if type(enemies_m) == "table" then
			for eu in pairs(enemies_m) do
				consider(eu)
			end
		end
		if not ff_safe then
			local avs = C.all_alive_avatars(state)
			for i = 1, #avs do
				consider(avs[i])
			end
		end

		return best_u
	end

	C.step_k14_stomp = function(state, dt, now)
		if not C.on("k14_stomp_on", false) then return end
		local masters = C._k14_comp_entities(state, "vehicle", "master")
		if type(masters) ~= "table" then return end

		local step_dt = (type(dt) == "number" and dt > 0) and dt or 0
		local ff_safe = C.on("k14_stomp_ff_safe_on", true)
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return end

		for vu, ctx in pairs(masters) do
			if vu and C.unit_alive(vu) and C.is_player_mech(vu) and not C.is_unit_dead(state, vu) then
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) == "table" then
					local seat_st = st.seat_state or C.comp_master_state(state, "seat", vu) or C.comp_slave_state(state, "seat", vu)
					local driver = type(seat_st) == "table" and type(seat_st.seated_units) == "table" and seat_st.seated_units[1] or nil
					local mover_st = st.mover_state or C.comp_master_state(state, "mover", vu) or C.comp_slave_state(state, "mover", vu)
					local spd = type(mover_st) == "table" and tonumber(mover_st.move_speed) or 0
					if driver and C.unit_alive(driver) and spd >= 0.5 then
						st._hb_k14_stomp_acc = (st._hb_k14_stomp_acc or 0) + step_dt
						if st._hb_k14_stomp_acc >= 0.2 then
							st._hb_k14_stomp_acc = st._hb_k14_stomp_acc - 0.2
							if st._hb_k14_stomp_acc >= 0.2 then st._hb_k14_stomp_acc = 0 end
							local vpos = C._k14_unit_pos(vu)
							if vpos then
								local target = C._k14_find_stomp_target(state, vu, vpos, driver, ff_safe)
								if target then
									local _, max_hp = C.get_hp_numbers(state, target)
									local dmg_power = math.max(300, math.floor(((tonumber(max_hp) or 300) * 1.5) + 0.5))
									local dmg_tbl = {
										power = dmg_power,
										angle_incidence = 0,
										angle_hit = 0,
										ignore_armor = true,
										armorpiercing = true,
										ignore_shields = false,
										attacker_unit = vu,
										owner_unit = driver,
										damage_type = "hb_mech_stomp",
										_hb_k14_stomp = true,
									}
									if type(ea.queue_command_interface) == "function" then
										pcall(ea.queue_command_interface, target, "damageable", "do_damage", dmg_tbl)
									elseif type(ea.queue_command) == "function" then
										pcall(ea.queue_command, target, "health", "do_damage", dmg_tbl)
									elseif type(ea.queue_command_master) == "function" then
										pcall(ea.queue_command_master, target, "health", "do_damage", dmg_tbl)
									end
								end
							end
						end
					else
						st._hb_k14_stomp_acc = 0
					end
				end
			end
		end
	end

	-- ============================================================ E084 机甲火箭舱外置储备（EXO-44 步行者）
	-- 原版依据：
	-- - exosuit_inventory_component.lua:90 硬编码 Unit.node(unit, sprintf("g_rocket_%i", 9 - state.num_grenades))（仅 1..8）；
	-- - network_object_settings.lua:1850-1861 num_grenades 为 uint4，默认 8；
	-- - 保持 state.num_grenades 严格 <= 8，额外发数存在 C._k14_rocket_res[unit]，每打掉 1 发从额外储备补回 1 发，
	--   不改骨骼、不改网络位宽；仅作用于 EXO-44 步行者（黑曜石与伐木工无火箭发射器，走表层扩容主/副臂弹匣）。
	C._k14_calc_rocket_extra = function(mult)
		if type(mult) ~= "number" or mult <= 1.0 + 1e-4 then return 0 end
		return math.max(0, math.floor(8 * mult + 0.5) - 8)
	end

	C._wrap_k14_exosuit_inv = function(eic)
		if type(eic) ~= "table" then return false end
		local installed = false

		if type(eic.setup_master) == "function" and not rawget(eic, "_hb_ctl_k14_eic_sm") then
			local orig_sm = eic.setup_master
			eic.setup_master = function(self, unit, ctx, data, ...)
				local ok, r1, r2, r3 = pcall(orig_sm, self, unit, ctx, data, ...)
				if not ok then error(r1, 0) end
				if unit and C.is_walker_mech(unit) then
					local r_m = C.num("k14_rocket_mult", 1.0, 1.0, 3.0)
					local extra = C._k14_calc_rocket_extra(r_m)
					C._k14_rocket_res[unit] = {
						rem = extra,
						cap = extra,
						mult = r_m,
						t = C.now_sec(),
					}
					if type(ctx) == "table" and type(ctx.state) == "table" then
						ctx.state._hb_k14_rocket_init = true
					end
				end
				return r1, r2, r3
			end
			eic._hb_ctl_k14_eic_sm = true
			C.log("装上了：ExosuitInventoryComponent.setup_master (k14_rocket_reserve)", "INFO")
			installed = true
		end

		if type(eic.command_master) == "function" and not rawget(eic, "_hb_ctl_k14_eic_cm") then
			local orig_cm = eic.command_master
			eic.command_master = function(self, unit, ctx, cmd, data, ...)
				local st = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state or nil
				if not (unit and st and C.is_walker_mech(unit) and (cmd == "launch_grenade" or cmd == "set_full_ammo")) then
					return orig_cm(self, unit, ctx, cmd, data, ...)
				end

				if type(st.num_grenades) == "number" and st.num_grenades > 8 then
					st.num_grenades = 8
				end
				local pre = st.num_grenades

				local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, data, ...)
				if not ok then error(r1, 0) end

				local r_m = C.num("k14_rocket_mult", 1.0, 1.0, 3.0)
				if cmd == "launch_grenade" then
					if type(pre) == "number" and type(st.num_grenades) == "number" and st.num_grenades < pre then
						if r_m > 1.0 + 1e-4 then
							local rec = C._k14_rocket_res[unit]
							if type(rec) ~= "table" and not st._hb_k14_rocket_init and pre == 8 then
								local extra = C._k14_calc_rocket_extra(r_m)
								rec = { rem = extra, cap = extra, mult = r_m, t = C.now_sec() }
								C._k14_rocket_res[unit] = rec
								st._hb_k14_rocket_init = true
							end
							if type(rec) == "table" and (rec.rem or 0) > 0 then
								rec.rem = rec.rem - 1
								rec.t = C.now_sec()
								st.num_grenades = math.min(8, st.num_grenades + 1)
							end
						end
					end
				elseif cmd == "set_full_ammo" then
					local extra = C._k14_calc_rocket_extra(r_m)
					C._k14_rocket_res[unit] = {
						rem = extra,
						cap = extra,
						mult = r_m,
						t = C.now_sec(),
					}
					st._hb_k14_rocket_init = true
				end

				-- 硬钳位：对外显示与骨骼索引永远 <= 8
				if type(st.num_grenades) == "number" and st.num_grenades > 8 then
					st.num_grenades = 8
				end
				return r1, r2, r3
			end
			eic._hb_ctl_k14_eic_cm = true
			C.log("装上了：ExosuitInventoryComponent.command_master (k14_rocket_reserve)", "INFO")
			installed = true
		end

		return installed
	end

	-- E078 车盾 HUD + E081 唯一载具重生倒数 HUD + E084 机甲火箭储备 HUD
	if type(bus.hud_add) == "function" then
		bus.hud_add("k14_veh_shield", 317, function(state, now)
			local base = math.floor(C.num("k14_shield", 0, 0, 2000) + 0.5)
			local inherit = C.on("k14_shield_inherit_on", false)
			if base <= 0 and not inherit then return nil end

			local chars = C._k14_comp_entities(state, "character", "master")
			if type(chars) ~= "table" then return nil end
			local lines = {}
			local seen_veh = {}
			local col_fn = rawget(_G, "Color")
			local col_ok = type(col_fn) == "function" and col_fn(255, 90, 220, 255) or { 255, 90, 220, 255 }
			local col_zero = type(col_fn) == "function" and col_fn(255, 255, 160, 70) or { 255, 255, 160, 70 }

			for cu, ctx in pairs(chars) do
				local cs = type(ctx) == "table" and ctx.state or nil
				local seat_u = type(cs) == "table" and cs.current_seat_unit or nil
				if cu and C.unit_alive(cu) and seat_u and not seen_veh[seat_u] and C.unit_alive(seat_u)
					and C.is_player_vehicle(seat_u) and not C.is_unit_dead(state, seat_u) then
					seen_veh[seat_u] = true
					local sh = C._k14_veh_shields[seat_u]
					if type(sh) == "table" and (sh.max or 0) > 0 then
						local cur_i = math.ceil(math.max(0, sh.cur or 0))
						local max_i = math.floor((sh.max or 0) + 0.5)
						lines[#lines + 1] = {
							string.format("车盾 %d/%d", cur_i, max_i),
							cur_i > 0 and col_ok or col_zero,
						}
					else
						local est_max = C._k14_calc_vehicle_max_shield(state, seat_u)
						if est_max > 0 then
							lines[#lines + 1] = {
								string.format("车盾 上限 %d", math.floor(est_max + 0.5)),
								col_ok,
							}
						end
					end
				end
			end
			return (#lines > 0) and lines or nil
		end)

		bus.hud_add("k14_unique_hud", 318, function(state, now)
			if not C.on("k14_unique_on", false) then return nil end
			local sveh = tostring(C.p("starter_veh", "none"))
			if sveh == "none" or not C.K14_STARTER_VEH_UNIT[sveh] then return nil end
			local u = C._k14_unique
			if type(u) ~= "table" or u.phase ~= "cooldown" or (u.respawn_rem or 0) <= 0 then
				return nil
			end
			local col_fn = rawget(_G, "Color")
			local col = type(col_fn) == "function" and col_fn(255, 255, 210, 90) or { 255, 255, 210, 90 }
			return { { string.format("唯一载具重生：%ds", math.ceil(u.respawn_rem)), col } }
		end)

		bus.hud_add("k14_rocket_res", 319, function(state, now)
			if C.num("k14_rocket_mult", 1.0, 1.0, 3.0) <= 1.0 + 1e-4 then return nil end
			local chars = C._k14_comp_entities(state, "character", "master")
			if type(chars) ~= "table" then return nil end
			local lines = {}
			local seen = {}
			local col_fn = rawget(_G, "Color")
			local col = type(col_fn) == "function" and col_fn(255, 255, 195, 110) or { 255, 255, 195, 110 }
			for cu, ctx in pairs(chars) do
				local cs = type(ctx) == "table" and ctx.state or nil
				local seat_u = type(cs) == "table" and cs.current_seat_unit or nil
				if cu and C.unit_alive(cu) and seat_u and not seen[seat_u] and C.unit_alive(seat_u)
					and C.is_walker_mech(seat_u) and not C.is_unit_dead(state, seat_u) then
					seen[seat_u] = true
					local rec = C._k14_rocket_res[seat_u]
					if type(rec) == "table" and (rec.rem or 0) > 0 then
						local eis = C.comp_master_state(state, "exosuit_inventory", seat_u) or C.comp_slave_state(state, "exosuit_inventory", seat_u)
						local in_pod = (type(eis) == "table" and tonumber(eis.num_grenades)) or 8
						lines[#lines + 1] = {
							string.format("机甲火箭储备：+%d（总 %d 发）", rec.rem, rec.rem + in_pod),
							col,
						}
					end
				end
			end
			return (#lines > 0) and lines or nil
		end)
	end

	-- ============================================================ K15 运行时逻辑（E085 / E077 / E088 / E091 / E092 / E093 / E094 / E095）

	-- -------------------- E085 永固常驻运行时管理（TimeToLiveComponent "infinite_time" + 死后/空弹/关闭自动还原）
	-- 原版依据：time_to_live_component.lua:55, 73-77, 87, 91-97, 123, 135；
	-- 发 "infinite_time" 会使 update_masters/slaves 直接 break，跳过死后/空弹退场与拆碰撞体；
	-- 因此在永固模式下为白名单防御设施主/从端发原版 "infinite_time"，同时在死亡、空弹或关闭永固时主动清 infinite_time=false 恢复正常退场。
	C._k15_defense_state = function(state, u, side)
		local p = C.defense_unit_path(u)
		local info = C.K15_DEFENSE_UNIT_SET[p]
		if not info then return nil, nil end
		local fn = (side == "slave") and C.comp_slave_state or C.comp_master_state
		local st = fn(state, info.comp, u)
		return st, info
	end

	C._k15_is_defense_retiring = function(state, u)
		if C.is_unit_dead(state, u) then return true end
		local mst = C._k15_defense_state(state, u, "master")
		if type(mst) == "table" and (mst.out_of_ammo == true or mst.time_to_die == true) then
			return true
		end
		local sst = C._k15_defense_state(state, u, "slave")
		if type(sst) == "table" and (sst.out_of_ammo == true or sst.time_to_die == true) then
			return true
		end
		return false
	end

	C._k15_release_infinite_ttl = function(st, info, life_mode, life_sec, retiring)
		if type(st) ~= "table" then return end
		st.infinite_time = false
		st._hb_k15_inf_applied = nil
		if not retiring then
			local base_ttl = (type(info) == "table" and info.base_ttl) or 120
			local cap = (life_mode == "fixed") and life_sec or base_ttl
			if type(st._hb_k15_inf_orig_ttl) == "number" and st._hb_k15_inf_orig_ttl > 0 and st._hb_k15_inf_orig_ttl < cap then
				cap = st._hb_k15_inf_orig_ttl
			end
			if type(st.time_until_dead) == "number" and st.time_until_dead > cap then
				st.time_until_dead = cap
			end
		end
		st._hb_k15_inf_orig_ttl = nil
	end

	C.step_k15_life = function(state, now)
		local life_mode = tostring(C.p("k15_life_mode", "vanilla"))
		if life_mode ~= "fixed" and life_mode ~= "permanent" then
			life_mode = "vanilla"
		end
		local life_sec = math.floor(C.num("k15_life_sec", 30, 15, 300) + 0.5)
		local want_inf = (life_mode == "permanent")
		local ea = rawget(_G, "EntityAux")

		for _, side in ipairs({ "master", "slave" }) do
			local ents = C._k14_comp_entities(state, "time_to_live", side)
			if type(ents) == "table" then
				for u, ctx in pairs(ents) do
					if u and C.unit_alive(u) and C.is_player_defense(u) then
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							local p = C.defense_unit_path(u)
							local info = C.K15_DEFENSE_UNIT_SET[p]
							local retiring = C._k15_is_defense_retiring(state, u)
							if want_inf and not retiring then
								if not st._hb_k15_inf_applied then
									if type(st.time_until_dead) == "number" and st.time_until_dead > 0 and st.time_until_dead <= 1000 then
										st._hb_k15_inf_orig_ttl = st.time_until_dead
									end
									local sent = false
									if type(ea) == "table" then
										if side == "master" and type(ea.queue_command_master) == "function" then
											pcall(ea.queue_command_master, u, "time_to_live", "infinite_time")
											sent = true
										elseif side == "slave" and type(ea.queue_command_slave) == "function" then
											pcall(ea.queue_command_slave, u, "time_to_live", "infinite_time")
											sent = true
										end
									end
									if not sent then
										st.infinite_time = true
									end
									st._hb_k15_inf_applied = true
									C._k15_inf_units[u] = now
								end
							elseif st._hb_k15_inf_applied then
								C._k15_release_infinite_ttl(st, info, life_mode, life_sec, retiring)
							end
						end
					end
				end
			end
		end
	end

	-- -------------------- E077 炮台与特斯拉电塔殉爆（K15 部分）
	-- 原版依据：health_component.lua:518-538（打爆）、turret_component.lua:622-662 / launcher_turret_component.lua:702-742 /
	-- tesla_component.lua:357-442（到期退场）；注意打爆后下一帧 TTL 会发 time_to_die/stop_attacking，
	-- 因此每台设施无论模式是否放行，首次触发死亡或退场边沿即共享同一把一次性锁，杜绝连炸或误判。
	C._k15_trigger_boom_once = function(state, u, reason, now)
		if not u or not C.is_player_defense(u) then return false end
		local def_st = C._k15_defense_state(state, u, "master")
		if type(def_st) == "table" and def_st._hb_k15_boomed then return false end
		local prev_t = C._k15_boomed[u]
		if type(prev_t) == "number" and (now - prev_t) < 30 then return false end

		-- 先打一次性锁，防止「expired 模式下被打爆随后 TTL 发 time_to_die」误触发
		if type(def_st) == "table" then
			def_st._hb_k15_boomed = true
			def_st._hb_k15_seen_alive = false
		end
		C._k15_boomed[u] = now
		C._k15_def_alive_t[u] = nil

		local mode = tostring(C.p("k15_boom_mode", "off"))
		local fire = (mode == "both")
			or (mode == "destroyed" and reason == "destroyed")
			or (mode == "expired" and reason == "expired")
		if not fire then
			return false
		end
		local pos = C._k14_unit_pos(u)
		if not pos then return false end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" or type(cm.safe_explosion) ~= "function" then
			return false
		end
		local ok, res = pcall(cm.safe_explosion, state, pos, 600, 6.0, u)
		if not ok then
			C.log_limited("k15_turret_boom", res)
			return false
		end
		return res == true
	end

	C._wrap_k15_defense_retire = function(cls, comp_name, flag_key, cmd_name)
		if type(cls) ~= "table" or type(cls.command_master) ~= "function" or rawget(cls, flag_key) then
			return false
		end
		local orig_cm = cls.command_master
		cls.command_master = function(self, unit, ctx, cmd, data, a6)
			if cmd ~= cmd_name or not C.has_active_params() or unit == nil or not C.is_player_defense(unit) then
				return orig_cm(self, unit, ctx, cmd, data, a6)
			end
			local state = C.current_game_state()
			local dead_before = C.is_unit_dead(state, unit) or false

			local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, data, a6)
			if not ok then error(r1, 0) end

			if not dead_before and not C.is_unit_dead(state, unit) then
				C._k15_trigger_boom_once(state, unit, "expired", C.now_sec())
			end
			return r1, r2, r3
		end
		cls[flag_key] = true
		C.log("装上了：" .. comp_name .. ".command_master (k15_turret_boom)", "INFO")
		return true
	end

	C.step_k15_turret_boom = function(state, now)
		for _, comp_name in ipairs({ "turret", "launcher_turret", "tesla" }) do
			local masters = C._k14_comp_entities(state, comp_name, "master")
			if type(masters) == "table" then
				for u, ctx in pairs(masters) do
					if u and C.unit_alive(u) and C.is_player_defense(u) then
						local st = type(ctx) == "table" and ctx.state or nil
						local dead = C.is_unit_dead(state, u)
						local expired = (not dead) and type(st) == "table" and (st.time_to_die == true or st.out_of_ammo == true)
						if not dead and not expired then
							if type(st) == "table" then
								st._hb_k15_seen_alive = true
							end
							C._k15_def_alive_t[u] = now
						else
							local was_alive = (type(st) == "table" and st._hb_k15_seen_alive == true)
								or (type(C._k15_def_alive_t[u]) == "number" and (now - C._k15_def_alive_t[u]) < 600)
							if was_alive then
								C._k15_trigger_boom_once(state, u, dead and "destroyed" or "expired", now)
							end
						end
					end
				end
			end
		end
	end

	-- -------------------- E088 炮台击杀成长射速（仅白名单自动炮台，不含特斯拉电塔，封顶 +150%）
	-- 原版依据：
	-- - turret_component.lua:56, 242, 479, 584（转管机枪由 update_slaves 打射线发伤，故必须主/从两端临时缩 round_delay）
	-- - launcher_turret_component.lua:57, 266-310, 565（发射器炮台主端射榴弹，且榴弹爆炸 attacker_unit 为榴弹实体，须包 do_fire 反查炮台）
	-- - 复用批次 3 连杀加速三通道（StateGame.on_killed / rpc_add_to_stat / HealthComponent.command_master）+ 5s 按 victim 去重。
	C._k15_resolve_turret_attacker = function(attacker)
		if not attacker then return nil end
		if C.unit_alive(attacker) and C.is_player_auto_turret(attacker) then
			return attacker
		end
		local rec = C._k15_proj_to_turret[attacker]
		if type(rec) == "table" and rec.turret and C.unit_alive(rec.turret) and C.is_player_auto_turret(rec.turret) then
			return rec.turret
		end
		return nil
	end

	C._k15_record_turret_kill = function(state, victim, attacker)
		if not C.on("k15_grow_on", false) then return false end
		if not victim or not attacker or not C.is_enemy(victim) then return false end
		local turret = C._k15_resolve_turret_attacker(attacker)
		if not turret then return false end

		local now = C.now_sec()
		local prev_v = C._k15_kill_dedup[victim]
		if type(prev_v) == "number" and (now - prev_v) < 5.0 then
			return false
		end
		C._k15_kill_dedup[victim] = now

		local rec = C._k15_turret_kills[turret]
		if type(rec) ~= "table" then
			rec = { kills = 0, t = now }
			C._k15_turret_kills[turret] = rec
		end
		rec.kills = (rec.kills or 0) + 1
		rec.t = now
		return true
	end

	C.k15_turret_rof_mult = function(turret)
		if not turret or not C.on("k15_grow_on", false) then return 1.0 end
		if not C.is_player_auto_turret(turret) then return 1.0 end
		local rec = C._k15_turret_kills[turret]
		if type(rec) ~= "table" or (rec.kills or 0) <= 0 then return 1.0 end
		local need = math.floor(C.num("k15_grow_kills", 10, 5, 20) + 0.5)
		local pct = math.floor(C.num("k15_grow_pct", 15, 5, 30) + 0.5)
		local stacks = math.floor(rec.kills / math.max(1, need))
		if stacks <= 0 then return 1.0 end
		local bonus = math.min(1.5, stacks * (pct / 100.0))
		return 1.0 + bonus
	end

	C._k15_wrap_turret_rof = function(cls, fn_name, flag_key, label)
		if type(cls) ~= "table" or type(cls[fn_name]) ~= "function" or rawget(cls, flag_key) then
			return false
		end
		local orig_fn = cls[fn_name]
		cls[fn_name] = function(self, entities, dt, ...)
			if C.on("k15_grow_on", false) and type(entities) == "table" and next(C._k15_turret_kills) ~= nil then
				local items = nil
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and type(st.round_delay) == "number" and st.round_delay > 0 then
						local rof = C.k15_turret_rof_mult(u)
						if rof > 1.0 + 1e-4 then
							items = items or {}
							items[#items + 1] = {
								tbl = st,
								overrides = { round_delay = st.round_delay / rof },
							}
						end
					end
				end
				if items then
					return C.with_multi_overrides(items, orig_fn, self, entities, dt, ...)
				end
			end
			return orig_fn(self, entities, dt, ...)
		end
		cls[flag_key] = true
		C.log("装上了：" .. label .. " (k15_turret_growth)", "INFO")
		return true
	end

	C._wrap_k15_launcher_dofire = function(ltc)
		if type(ltc) ~= "table" or type(ltc.do_fire) ~= "function" or rawget(ltc, "_hb_ctl_k15_ltc_df") then
			return false
		end
		local orig_df = ltc.do_fire
		ltc.do_fire = function(self, unit, st, ...)
			local es = type(self) == "table" and self.entity_spawner or nil
			if C.on("k15_grow_on", false) and unit and C.is_player_auto_turret(unit)
				and type(es) == "table" and type(es.spawn_entity) == "function" then
				local orig_spawn = es.spawn_entity
				local wrapped_spawn = function(es_self, ...)
					local proj = orig_spawn(es_self, ...)
					if proj then
						C._k15_proj_to_turret[proj] = { turret = unit, t = C.now_sec() }
					end
					return proj
				end
				return C.with_overrides(es, { spawn_entity = wrapped_spawn }, orig_df, self, unit, st, ...)
			end
			return orig_df(self, unit, st, ...)
		end
		ltc._hb_ctl_k15_ltc_df = true
		C.log("装上了：LauncherTurretComponent.do_fire (k15_turret_growth)", "INFO")
		return true
	end

	C._wrap_k15_kill_events = function(sg)
		if type(sg) ~= "table" then return false end
		local installed = false
		if type(sg.on_killed) == "function" and not rawget(sg, "_hb_ctl_k15_sg_ok") then
			local orig_ok = sg.on_killed
			sg.on_killed = function(self, victim, attacker, owner, ...)
				if C.on("k15_grow_on", false) then
					pcall(C._k15_record_turret_kill, self, victim, attacker)
				end
				return orig_ok(self, victim, attacker, owner, ...)
			end
			sg._hb_ctl_k15_sg_ok = true
			C.log("装上了：StateGame.on_killed (k15_turret_growth)", "INFO")
			installed = true
		end
		if type(sg.rpc_add_to_stat) == "function" and not rawget(sg, "_hb_ctl_k15_sg_stat") then
			local orig_stat = sg.rpc_add_to_stat
			sg.rpc_add_to_stat = function(self, sender, player_unit, killed_unit, attacker_unit, stat_name, ...)
				if stat_name == "kills" and C.on("k15_grow_on", false) then
					pcall(C._k15_record_turret_kill, self, killed_unit, attacker_unit)
				end
				return orig_stat(self, sender, player_unit, killed_unit, attacker_unit, stat_name, ...)
			end
			sg._hb_ctl_k15_sg_stat = true
			C.log("装上了：StateGame.rpc_add_to_stat (k15_turret_growth)", "INFO")
			installed = true
		end
		return installed
	end

	-- -------------------- E091 无人机回背包停歇时长（活动半径按第 6 节前提不做）
	-- 原版依据：drone_station_component.lua:69-80（command_master "drone_reload" 写 docked_timer = 10）；
	-- 在 command_master("drone_reload") 边沿与 update_masters 兜底边沿严格只改一次，下限 1 秒匹配 1.0s 对接动画。
	C._wrap_k15_drone_dock = function(dsc)
		if type(dsc) ~= "table" then return false end
		local installed = false
		if type(dsc.command_master) == "function" and not rawget(dsc, "_hb_ctl_k15_dsc_cm") then
			local orig_cm = dsc.command_master
			dsc.command_master = function(self, unit, ctx, cmd, data, a6)
				if cmd ~= "drone_reload" or not C.has_active_params() then
					return orig_cm(self, unit, ctx, cmd, data, a6)
				end
				local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, data, a6)
				if not ok then error(r1, 0) end
				if type(ctx) == "table" and type(ctx.state) == "table" then
					local st = ctx.state
					st._hb_k15_dock_applied = nil
					local dock = math.floor(C.num("k15_drone_dock", 10, 1, 10) + 0.5)
					if dock < 10 and type(st.docked_timer) == "number" and math.abs(st.docked_timer - 10) <= 1e-4 then
						st.docked_timer = dock
						st._hb_k15_dock_applied = true
					end
				end
				return r1, r2, r3
			end
			dsc._hb_ctl_k15_dsc_cm = true
			C.log("装上了：DroneStationComponent.command_master (k15_drone_dock)", "INFO")
			installed = true
		end
		if type(dsc.update_masters) == "function" and not rawget(dsc, "_hb_ctl_k15_dsc_um") then
			local orig_um = dsc.update_masters
			dsc.update_masters = function(self, entities, dt, ...)
				local dock = math.floor(C.num("k15_drone_dock", 10, 1, 10) + 0.5)
				if type(entities) == "table" then
					for _, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" and type(st.docked_timer) == "number" then
							if st.docked_timer <= 0 then
								st._hb_k15_dock_applied = nil
							elseif dock < 10 and not st._hb_k15_dock_applied and math.abs(st.docked_timer - 10) <= 1e-4 then
								st.docked_timer = dock
								st._hb_k15_dock_applied = true
							end
						end
					end
				end
				return orig_um(self, entities, dt, ...)
			end
			dsc._hb_ctl_k15_dsc_um = true
			C.log("装上了：DroneStationComponent.update_masters (k15_drone_dock)", "INFO")
			installed = true
		end
		return installed
	end

	-- -------------------- E092 已部署天使无人机链数轻量同步（与 StratParamsMod 表层保持一致）
	C.step_k15_angel_sync = function(state)
		local ls = rawget(_G, "LoadoutSettings")
		local lsm = rawget(_G, "LuaSettingsManager")
		for _, side in ipairs({ "master", "slave" }) do
			local ents = C._k14_comp_entities(state, "healbeam", side)
			if type(ents) == "table" then
				for u, ctx in pairs(ents) do
					if u and C.unit_alive(u) and C._k14_unit_is_a(u, C.K15_ANGEL_UNIT) then
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							local cfg = nil
							if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
								local ok_s, res = pcall(ls.get_upgraded_settings, u)
								if ok_s and type(res) == "table" then cfg = res end
							end
							if not cfg and type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
								local ok_s, res = pcall(lsm.get_settings_by_unit, lsm, u)
								if ok_s and type(res) == "table" then cfg = res end
							end
							local wi = type(cfg) == "table" and cfg.weapon_info or nil
							if type(wi) == "table" then
								local want = (type(wi.max_num_targets) == "number") and math.min(3, math.max(1, math.floor(wi.max_num_targets + 0.5))) or 1
								if st.max_num_targets ~= want then
									st.max_num_targets = want
								end
							end
						end
					end
				end
			end
		end
	end

	-- -------------------- E093 雷区上限 & E094 地雷感应半径（debug.getupvalue / setupvalue，关掉精确放回原值）
	-- 原版依据：
	-- - minedrop_component.lua:3, 155（仅 MinedropComponent.setup_slave 引用 var_0_0 = 5，控制杀伤雷/眩晕雷/铁丝网）
	-- - mine_component.lua:5, 95, 230（setup_master 与 update_masters 共享 var_0_2 = 0.3；避开 better_perks 对 setup_master 的包装，从原始 update_masters 改写并重算已落地雷组唤醒 AABB）
	C._k15_cache_upv_orig = function(cls, fn_name, prefix)
		if type(cls) ~= "table" or type(cls[fn_name]) ~= "function" then return nil end
		local orig_k = prefix .. "_orig_fn"
		local fn = rawget(cls, orig_k)
		if type(fn) ~= "function" then
			fn = cls[fn_name]
			cls[orig_k] = fn
		end
		return fn
	end

	C._k15_set_upvalue = function(cls, fn_name, prefix, orig_val, target_val, lo, hi)
		if type(cls) ~= "table" then return false, false end
		local dbg = rawget(_G, "debug")
		if type(dbg) ~= "table" or type(dbg.getupvalue) ~= "function" or type(dbg.setupvalue) ~= "function" then
			return false, false
		end
		local fn = C._k15_cache_upv_orig(cls, fn_name, prefix)
		if type(fn) ~= "function" then return false, false end

		local idx_k = prefix .. "_idx"
		local cur_k = prefix .. "_cur"
		local cur_val = rawget(cls, cur_k)
		local idx = rawget(cls, idx_k)

		if type(idx) == "number" then
			local ok_g, name, v = pcall(dbg.getupvalue, fn, idx)
			if not (ok_g and name ~= nil and type(v) == "number") then
				idx = nil
				cls[idx_k] = nil
			end
		end

		if type(idx) ~= "number" then
			local exact_idx, fallback_idx = nil, nil
			for i = 1, 24 do
				local ok_g, name, v = pcall(dbg.getupvalue, fn, i)
				if not ok_g or name == nil then break end
				if type(v) == "number" then
					if math.abs(v - orig_val) <= 1e-6 or (type(cur_val) == "number" and math.abs(v - cur_val) <= 1e-6) then
						exact_idx = i
						break
					elseif not fallback_idx and v >= lo - 1e-6 and v <= hi + 1e-6 then
						fallback_idx = i
					end
				end
			end
			-- 只认精确等于原值/上次写入值的上值；区间兜底可能误改别的数字上值，宁可不生效（开发助手审 E）
			idx = exact_idx
			if type(idx) ~= "number" then
				return false, false
			end
			cls[idx_k] = idx
		end

		local ok_r, _, live_v = pcall(dbg.getupvalue, fn, idx)
		if ok_r and type(live_v) == "number" and math.abs(live_v - target_val) <= 1e-6 then
			cls[cur_k] = target_val
			return true, false
		end

		local ok_s = pcall(dbg.setupvalue, fn, idx, target_val)
		if ok_s then
			cls[cur_k] = target_val
			return true, true
		end
		return false, false
	end

	C._k15_rebuild_mine_groups = function(state, rad)
		local em = type(state) == "table" and state.entity_manager or nil
		local mc = type(em) == "table" and type(em.components) == "table" and em.components.mine or nil
		local groups = type(mc) == "table" and mc.groups or nil
		if type(groups) ~= "table" then return end

		for _, grp in pairs(groups) do
			if type(grp) == "table" and type(grp.units) == "table" then
				local min_x, min_y, min_z = math.huge, math.huge, math.huge
				local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
				local cnt = 0
				for i = 1, #grp.units do
					local mu = grp.units[i]
					if mu and C.unit_alive(mu) then
						local p = C._k14_unit_pos(mu)
						if p then
							local px, py, pz = p.x or 0, p.y or 0, (p.z or 0) + 0.5
							if px - rad < min_x then min_x = px - rad end
							if py - rad < min_y then min_y = py - rad end
							if pz - rad < min_z then min_z = pz - rad end
							if px + rad > max_x then max_x = px + rad end
							if py + rad > max_y then max_y = py + rad end
							if pz + rad > max_z then max_z = pz + rad end
							cnt = cnt + 1
						end
					end
				end
				if cnt > 0 then
					grp.center = grp.center or {}
					grp.size = grp.size or {}
					grp.center.x = (min_x + max_x) * 0.5
					grp.center.y = (min_y + max_y) * 0.5
					grp.center.z = (min_z + max_z) * 0.5
					grp.size.x = (max_x - min_x) * 0.5
					grp.size.y = (max_y - min_y) * 0.5
					grp.size.z = (max_z - min_z) * 0.5
				end
			end
		end
	end

	C.step_k15_mine_upvalues = function(state, force_reset)
		local want_cap = force_reset and 5 or math.floor(C.num("k15_mine_cap", 5, 5, 20) + 0.5)
		local mdc = rawget(_G, "MinedropComponent")
		if type(mdc) == "table" then
			C._k15_set_upvalue(mdc, "setup_slave", "_hb_k15_md_cap", 5, want_cap, 5, 20)
		end

		local want_rad = force_reset and 0.3 or C.num("k15_mine_radius", 0.3, 0.3, 2.0)
		local mc = rawget(_G, "MineComponent")
		if type(mc) == "table" then
			local ok_r, changed = C._k15_set_upvalue(mc, "update_masters", "_hb_k15_mine_rad", 0.3, want_rad, 0.3, 2.0)
			if ok_r and changed and state then
				C._k15_rebuild_mine_groups(state, want_rad)
			end
		end
	end

	-- -------------------- E095 己方地雷错峰连锁引爆（0.15s 错峰，唤醒休眠邻雷，走原版完整引爆链）
	-- 原版依据：mine_component.lua:43-50, 71-85, 109-111, 189-221, 273-319, 353-355；
	-- 原版不给地雷加 health 组件故爆炸不会自连；仅需对本机主端玩家地雷（is_stratagem==true）先 resume_all_components 再置 triggered/became_dirty/dirty=true。
	C._k15_is_player_mine = function(state, u, st)
		if not u or C.is_enemy(u) then return false end
		local mst = C.comp_master_state(state, "mine", u)
		if type(mst) == "table" then
			return mst.is_stratagem == true
		end
		if type(st) == "table" and st.is_stratagem ~= nil then
			return st.is_stratagem == true
		end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.level) == "function" then
			local ok_l, lv = pcall(U.level, u)
			if ok_l then
				return lv == nil
			end
		end
		return true
	end

	C._k15_collect_local_mines = function(state, comp)
		local out = {}
		local seen = {}
		local ea = rawget(_G, "EntityAux")

		local function add_mine(u, mst)
			if not u or seen[u] or not C.unit_alive(u) then return end
			if type(mst) ~= "table" then return end
			if mst.is_stratagem ~= true then return end
			seen[u] = true
			out[#out + 1] = { unit = u, state = mst }
		end

		local masters = C._k14_comp_entities(state, "mine", "master")
		if type(masters) == "table" then
			for u, ctx in pairs(masters) do
				add_mine(u, type(ctx) == "table" and ctx.state or nil)
			end
		end

		local groups = type(comp) == "table" and comp.groups or nil
		if type(groups) ~= "table" then
			local em = type(state) == "table" and state.entity_manager or nil
			local mc_inst = type(em) == "table" and type(em.components) == "table" and em.components.mine or nil
			groups = type(mc_inst) == "table" and mc_inst.groups or nil
		end
		if type(groups) == "table" and type(ea) == "table" and type(ea.has_component_master) == "function" and type(ea.state_master) == "function" then
			for _, grp in pairs(groups) do
				if type(grp) == "table" and type(grp.units) == "table" then
					for i = 1, #grp.units do
						local u = grp.units[i]
						if u and not seen[u] and C.unit_alive(u) then
							local ok_h, has_m = pcall(ea.has_component_master, u, "mine")
							if ok_h and has_m then
								local ok_s, mst = pcall(ea.state_master, u, "mine")
								if ok_s then
									add_mine(u, mst)
								end
							end
						end
					end
				end
			end
		end

		return out
	end

	C._k15_on_mine_exploded = function(state, comp, src_u, now)
		local chain_r = C.num("k15_mine_chain", 0.0, 0.0, 6.0)
		if chain_r <= 0.05 then return 0 end
		if not src_u then return 0 end
		local prev_t = C._k15_mine_chain_src[src_u]
		if type(prev_t) == "number" and (now - prev_t) < 30 then return 0 end
		C._k15_mine_chain_src[src_u] = now

		local sp = C._k14_unit_pos(src_u)
		if not sp then return 0 end
		local sx, sy = sp.x or 0, sp.y or 0
		local r2 = chain_r * chain_r

		local cands = {}
		local locals = C._k15_collect_local_mines(state, comp)
		for i = 1, #locals do
			local it = locals[i]
			local nu, mst = it.unit, it.state
			if nu ~= src_u and not C._k15_mine_chain_queued[nu]
				and not mst.triggered and not mst.armed and not mst.has_exploded then
				local np = C._k14_unit_pos(nu)
				if np then
					local dx, dy = (np.x or 0) - sx, (np.y or 0) - sy
					local d2 = dx * dx + dy * dy
					if d2 <= r2 then
						cands[#cands + 1] = { unit = nu, d2 = d2 }
					end
				end
			end
		end

		if #cands == 0 then return 0 end
		table.sort(cands, function(a, b) return a.d2 < b.d2 end)

		local max_wave = math.min(#cands, 12)
		for i = 1, max_wave do
			local nu = cands[i].unit
			C._k15_mine_chain_queued[nu] = true
			C._k15_mine_chain_q[#C._k15_mine_chain_q + 1] = {
				unit = nu,
				due = now + 0.15 * i,
				comp = comp,
			}
		end
		return max_wave
	end

	C.step_k15_mine_chain = function(state, now)
		if #C._k15_mine_chain_q == 0 then return end
		local chain_r = C.num("k15_mine_chain", 0.0, 0.0, 6.0)
		if chain_r <= 0.05 then
			C._k15_mine_chain_q = {}
			C._k15_mine_chain_queued = {}
			return
		end

		local ea = rawget(_G, "EntityAux")
		local em = type(state) == "table" and state.entity_manager or nil
		local remain = {}
		for i = 1, #C._k15_mine_chain_q do
			local item = C._k15_mine_chain_q[i]
			if now < (item.due or 0) then
				remain[#remain + 1] = item
			else
				local u = item.unit
				C._k15_mine_chain_queued[u] = nil
				if u and C.unit_alive(u) then
					local mst = C.comp_master_state(state, "mine", u)
					if not mst and type(ea) == "table" and type(ea.has_component_master) == "function" and type(ea.state_master) == "function" then
						local ok_h, has_m = pcall(ea.has_component_master, u, "mine")
						if ok_h and has_m then
							local ok_s, res = pcall(ea.state_master, u, "mine")
							if ok_s then mst = res end
						end
					end
					if type(mst) == "table" and mst.is_stratagem == true
						and not mst.triggered and not mst.armed and not mst.has_exploded then
						local mc = item.comp or (type(em) == "table" and type(em.components) == "table" and em.components.mine or nil)
						if type(mc) == "table" and type(mc.is_paused) == "function" then
							local ok_p, paused = pcall(mc.is_paused, mc, u)
							local target_em = mc.entity_manager or em
							if ok_p and paused and type(target_em) == "table" and type(target_em.resume_all_components) == "function" then
								pcall(target_em.resume_all_components, target_em, u)
							end
						end
						mst.triggered = true
						mst.became_dirty = true
						mst.dirty = true
						if type(mst.countdown) == "number" and mst.countdown > 0.05 then
							mst.countdown = 0.05
						end
					end
				end
			end
		end
		C._k15_mine_chain_q = remain
	end

	C._wrap_k15_mine_chain = function(mc)
		if type(mc) ~= "table" then return false end
		local installed = false
		-- 先缓存原版 update_masters 闭包给 E094 上值改写，绝不在被我们包了一层后丢掉 var_0_2 上值！
		C._k15_cache_upv_orig(mc, "update_masters", "_hb_k15_mine_rad")

		local function wrap_upd(fn_name, flag_key)
			if type(mc[fn_name]) ~= "function" or rawget(mc, flag_key) then return false end
			local orig_fn = mc[fn_name]
			mc[fn_name] = function(self, entities, dt, ...)
				local chain_on = (C.num("k15_mine_chain", 0.0, 0.0, 6.0) > 0.05) and (type(entities) == "table")
				if not chain_on then
					return orig_fn(self, entities, dt, ...)
				end
				local pre = {}
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and not st.has_exploded then
						pre[u] = st
					end
				end

				local ok, r1, r2, r3 = pcall(orig_fn, self, entities, dt, ...)
				if not ok then error(r1, 0) end

				local state = C.current_game_state()
				local now = C.now_sec()
				for u, st in pairs(pre) do
					if st.has_exploded == true and C._k15_is_player_mine(state, u, st) then
						pcall(C._k15_on_mine_exploded, state, self, u, now)
					end
				end
				return r1, r2, r3
			end
			mc[flag_key] = true
			C.log("装上了：MineComponent." .. fn_name .. " (k15_mine_chain)", "INFO")
			return true
		end

		if wrap_upd("update_slaves", "_hb_ctl_k15_mc_us") then installed = true end
		if wrap_upd("update_masters", "_hb_ctl_k15_mc_um") then installed = true end
		return installed
	end

	-- 定期清理已销毁或超时的 Unit 句柄缓存（防句柄复用，踩坑 #20）
	C._k14_prune_stale = function(now)
		for u, t in pairs(C._k14_veh_alive_t) do
			if not C.unit_alive(u) or (now - t) > 600 then
				C._k14_veh_alive_t[u] = nil
			end
		end
		for u, t in pairs(C._k14_nuked) do
			if not C.unit_alive(u) or (now - t) > 120 then
				C._k14_nuked[u] = nil
			end
		end
		for u, rec in pairs(C._k14_rocket_res) do
			if not C.unit_alive(u) or (type(rec) == "table" and (now - (rec.t or now)) > 1800) then
				C._k14_rocket_res[u] = nil
			end
		end
		if type(C._k14_unique) == "table" and type(C._k14_unique.seen_dead) == "table" then
			for u, t in pairs(C._k14_unique.seen_dead) do
				if not C.unit_alive(u) or (type(t) == "number" and (now - t) > 300) then
					C._k14_unique.seen_dead[u] = nil
				end
			end
		end
		-- K15 句柄缓存清理
		for u, t in pairs(C._k15_def_alive_t) do
			if not C.unit_alive(u) or (now - t) > 600 then
				C._k15_def_alive_t[u] = nil
			end
		end
		for u, t in pairs(C._k15_boomed) do
			if not C.unit_alive(u) or (now - t) > 120 then
				C._k15_boomed[u] = nil
			end
		end
		for u, t in pairs(C._k15_inf_units) do
			if not C.unit_alive(u) or (now - t) > 3600 then
				C._k15_inf_units[u] = nil
			end
		end
		for u, rec in pairs(C._k15_turret_kills) do
			if not C.unit_alive(u) or (type(rec) == "table" and (now - (rec.t or now)) > 1800) then
				C._k15_turret_kills[u] = nil
			end
		end
		for u, t in pairs(C._k15_kill_dedup) do
			if (now - t) > 10 then
				C._k15_kill_dedup[u] = nil
			end
		end
		for u, rec in pairs(C._k15_proj_to_turret) do
			if not C.unit_alive(u) or (type(rec) == "table" and (now - (rec.t or now)) > 20) then
				C._k15_proj_to_turret[u] = nil
			end
		end
		for u, t in pairs(C._k15_mine_chain_src) do
			if not C.unit_alive(u) or (now - t) > 60 then
				C._k15_mine_chain_src[u] = nil
			end
		end
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_vehicle_hooks = function()
		-- K14
		C._wrap_k14_eject(rawget(_G, "CharacterStateSeated"), rawget(_G, "CharacterStateInteract"))
		C._wrap_k14_keep_drone(rawget(_G, "CharacterStateSeated"))
		C._wrap_k14_health_cm(rawget(_G, "HealthComponent"))
		C._wrap_k14_exosuit_inv(rawget(_G, "ExosuitInventoryComponent"))
		-- K15
		local tc = rawget(_G, "TurretComponent")
		local ltc = rawget(_G, "LauncherTurretComponent")
		local tlc = rawget(_G, "TeslaComponent")
		C._wrap_k15_defense_retire(tc, "TurretComponent", "_hb_ctl_k15_tc_cm", "time_to_die")
		C._wrap_k15_defense_retire(ltc, "LauncherTurretComponent", "_hb_ctl_k15_ltc_cm", "time_to_die")
		C._wrap_k15_defense_retire(tlc, "TeslaComponent", "_hb_ctl_k15_tesla_cm", "stop_attacking")
		C._k15_wrap_turret_rof(tc, "update_masters", "_hb_ctl_k15_tc_um", "TurretComponent.update_masters")
		C._k15_wrap_turret_rof(tc, "update_slaves", "_hb_ctl_k15_tc_us", "TurretComponent.update_slaves")
		C._k15_wrap_turret_rof(ltc, "update_masters", "_hb_ctl_k15_ltc_um", "LauncherTurretComponent.update_masters")
		C._wrap_k15_launcher_dofire(ltc)
		C._wrap_k15_kill_events(rawget(_G, "StateGame"))
		C._wrap_k15_drone_dock(rawget(_G, "DroneStationComponent"))
		-- MinedropComponent 原函数缓存（给 E093 上值改写）与 MineComponent（先缓存原闭包再包 E095）
		C._k15_cache_upv_orig(rawget(_G, "MinedropComponent"), "setup_slave", "_hb_k15_md_cap")
		C._wrap_k15_mine_chain(rawget(_G, "MineComponent"))
	end

	C.reset_vehicle = function(in_exit)
		local state = C.current_game_state()
		for u, rec in pairs(C._k14_eject_inv) do
			pcall(C._k14_release_eject_inv, state, u, rec)
		end
		C._k14_eject_inv = {}
		C._k14_veh_alive_t = {}
		C._k14_nuked = {}
		C._k14_veh_shields = {}
		C._k14_hc_cm_stack = {}
		C._k14_reset_unique(nil)
		C._k14_rocket_res = {}
		C._k14_prune_acc = 0
		-- K15 清理与两处上值强制归回原值
		C._k15_def_alive_t = {}
		C._k15_boomed = {}
		C._k15_inf_units = {}
		C._k15_turret_kills = {}
		C._k15_kill_dedup = {}
		C._k15_proj_to_turret = {}
		C._k15_mine_chain_q = {}
		C._k15_mine_chain_queued = {}
		C._k15_mine_chain_src = {}
		pcall(C.step_k15_mine_upvalues, state, true)
		if type(C.sync_strat_layer) == "function" then
			pcall(C.sync_strat_layer)
		end
		if type(C.sync_weapon_layer) == "function" then
			pcall(C.sync_weapon_layer)
		end
	end

	C.tick_vehicle = function(state, dt)
		if not C._hooks_due or C._hooks_due("vehicle", dt) then
			C.install_vehicle_hooks()
		end
		if C._idle_skip and C._idle_skip("vehicle") then return end
		local now = C.now_sec()
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		-- K14
		pcall(C.step_k14_eject_inv, state, now)
		pcall(C.step_k14_nuke, state, now)
		pcall(C.step_k14_shields, state, dtv, now)
		pcall(C.step_k14_unique, state, dtv, now)
		pcall(C.step_k14_stomp, state, dtv, now)
		-- K15
		pcall(C.step_k15_life, state, now)
		pcall(C.step_k15_turret_boom, state, now)
		pcall(C.step_k15_angel_sync, state)
		pcall(C.step_k15_mine_upvalues, state, false)
		pcall(C.step_k15_mine_chain, state, now)
		C._k14_prune_acc = (C._k14_prune_acc or 0) + dtv
		if C._k14_prune_acc >= 5.0 then
			C._k14_prune_acc = 0
			pcall(C._k14_prune_stale, now)
		end
	end

	bus.on_tick("controls_vehicle", C.tick_vehicle)
	bus.on_reset("controls_vehicle", C.reset_vehicle)
	end
end
