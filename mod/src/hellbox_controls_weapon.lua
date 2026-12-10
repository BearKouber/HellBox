-- HellBox 控件游戏侧武器表层与 K07 / K08 / K09（hellbox_controls_weapon.lua，2026-12-04 批次 3 B/C 部分）
-- 共用全局 HellBoxControls 表：武器分类表 C.WEAPON_KIND + 控件层构建器 C.build_weapon_layer() +
-- K07（E033 贯穿/穿甲、E034 爆裂弹头与射手自伤、E035 直射武器元素附魔、E037 命中吸血）+
-- K08（E038 全局散布倍率、E039 站定架枪稳枪、E040 开火物理后坐力、E041 扳机焊死、E042 开火随机卡壳）+
-- K09（E043 连杀加速、E044 满匣首击超伤、E045 过热超频与电弧满蓄力过载惩罚、E046 距离伤害曲线、E047 专注火力）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	C._wep_layer_contribs = C._wep_layer_contribs or {}
	C._wep_layer_order = C._wep_layer_order or {}
	C._wep_layer_acc = C._wep_layer_acc or 0.5
	C._k07_vamp_cd = C._k07_vamp_cd or {}
	C._bipod_state = C._bipod_state or {}
	C._recoil_last_imp = C._recoil_last_imp or {}
	C._weld = C._weld or {}
	C._jam_until = C._jam_until or {}
	C._jam_prev_reload = C._jam_prev_reload or {}
	C._wep_rand_seq = C._wep_rand_seq or 0
	C._wep_rand_seed = C._wep_rand_seed or nil
	C._wep_rand_override = C._wep_rand_override or nil
	-- K09 状态表
	C._k09_streak = C._k09_streak or {}
	C._k09_streak_kills = C._k09_streak_kills or {}
	C._k09_first_win = C._k09_first_win or {}
	C._k09_first_armed = C._k09_first_armed or setmetatable({}, { __mode = "k" })
	C._k09_beam_prev_fire = C._k09_beam_prev_fire or {}
	C._k09_arc_shot_heat = C._k09_arc_shot_heat or {}
	C._k09_arc_overload = C._k09_arc_overload or {}
	C._k09_focus = C._k09_focus or {}

	-- 全部玩家武器 / 弹头 / 炸药包 / 玩家手雷分类表（逐个按原版 unknown_*.lua 与 ai/weapon_fields.json 核实）
	C.WEAPON_KIND = {
		-- FirearmComponent（普通实弹 / 霰弹 / 冲锋 / 狙击 / 机枪 / 手枪 / 等离子 / 一次性火箭）
		wep_assaultrifle_01 = "firearm",
		wep_assaultrifle_02 = "firearm",
		wep_assaultrifle_03 = "firearm",
		wep_nailgun_01 = "firearm",
		wep_machinegun_light = "firearm",
		wep_shotgun_01 = "firearm",
		wep_shotgun_02 = "firearm",
		wep_shotgun_03 = "firearm",
		wep_submachinegun_01 = "firearm",
		wep_submachinegun_02 = "firearm",
		wep_submachinegun_03 = "firearm",
		wep_marksmanrifle_01 = "firearm",
		wep_bolt_action_01 = "firearm",
		wep_railgun_01 = "firearm",
		wep_canisterrifle_01 = "firearm",
		wep_plasma_01 = "firearm",
		wep_pistol_01 = "firearm",
		wep_revolver_01 = "firearm",
		wep_plasmapistol_01 = "firearm",
		wep_mg_01 = "firearm",
		wep_mg_02 = "firearm",
		wep_20mm_cannon = "firearm",
		wep_law_01 = "firearm",
		-- 辅助装填重炮（attributes.assisted_reload = true）
		wep_rpg_01 = "assisted",
		wep_missile_launcher_01 = "assisted",
		-- BeamweaponComponent
		wep_laserrifle_01 = "beam",
		wep_laserrifle_02 = "beam",
		wep_lasersmg_01 = "beam",
		wep_lasershotgun_01 = "beam",
		wep_lasercannon_01 = "beam",
		-- ArcweaponComponent
		wep_arcrifle_01 = "arc",
		wep_arcshotgun_01 = "arc",
		-- FlameweaponComponent
		wep_flamepistol_01 = "flame",
		wep_flamethrower_01 = "flame",
		wep_chemthrower_01 = "flame",
		-- LauncherComponent（非辅助装填）
		wep_grenadelauncher_01 = "launcher",
		wep_mortar_01 = "launcher",
		-- 发射器抛射物（ExplosiveComponent / HomingComponent）
		equipment_impact_grenade_02 = "projectile",
		equipment_impact_grenade_incendiary = "projectile",
		equipment_impact_grenade_03 = "projectile",
		equipment_impact_grenade_toxic = "projectile",
		gameobject_homing_missile_01 = "projectile",
		gameobject_homing_missile_02 = "projectile",
		-- C4 炸药包（ThrowableWeaponComponent + ExplosiveComponent）
		wep_satchelcharge_01 = "satchel",
		equipment_satchelcharge_01 = "satchel",
		equipment_satchelcharge_02 = "satchel",
		-- 维修工具（HealbeamComponent）
		wep_repairtool_01 = "repair",
		-- 玩家 4 种手雷（ThrowableComponent + ExplosiveComponent，留给 K11）
		equipment_grenade_01 = "grenade",
		equipment_grenade_incendiary = "grenade",
		equipment_grenade_stun = "grenade",
		equipment_grenade_smoke = "grenade",
	}

	-- 原版自带 attributes.explosive = true 的武器（E034 爆裂弹头不覆写）
	C.NATIVE_EXPLOSIVE_WEAPONS = {
		wep_canisterrifle_01 = true,
		wep_plasma_01 = true,
		wep_plasmapistol_01 = true,
		wep_rpg_01 = true,
		wep_law_01 = true,
	}

	-- 原版自带 attributes.fixed_spread = true 的武器（E038 受 k08_shotgun_spread_on 控制）
	C.FIXED_SPREAD_WEAPONS = {
		wep_shotgun_01 = true,
		wep_shotgun_02 = true,
		wep_shotgun_03 = true,
		wep_lasershotgun_01 = true,
	}

	-- E042 排除一次性火箭 / 单发辅助重炮（其余激光/电弧/喷火/太刀/C4/维修工具本身不在 Firearm/Launcher 内）
	C.NON_JAM_WEAPONS = {
		wep_law_01 = true,
		wep_rpg_01 = true,
	}

	-- E035 直射武器元素附魔 -> 原版 StatusTemplateSettings 模板名（均在 lua__settings__status_settings.lua 核实）
	C.ELEMENT_TEMPLATES = {
		burn = "small_burn",         -- L164-169: 2s, 12/s 燃烧
		poison = "poison_damage",    -- L182-187: 4s, 4/s 剧毒 DOT（与冰冻减速区分）
		frost = "flashbang_slow",    -- L95-100:  3s, 75% 纯减速（原版无 freeze，覆盖虫/生化/光能多数怪且不被治疗驱散）
		stun = "bullet_stun",        -- L77-82:   0.3s, 90% 减速轻顿
	}

	-- E039 站定架枪排除角色状态
	C.BIPOD_FORBIDDEN_STATES = {
		CharacterStateSeated = true,
		CharacterStateDead = true,
		CharacterStateKnockedDown = true,
		CharacterStateDownedKnockedDown = true,
		CharacterStateDownedGetUp = true,
		CharacterStateDodge = true,
		CharacterStateJump = true,
		CharacterStateCarry = true,
		CharacterStateExtract = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
		CharacterStateTeleport = true,
		CharacterStateSprint = true,
		CharacterStateWalk = true,
		CharacterStateAimWalk = true,
		CharacterStateWalkFire = true,
		CharacterStateAimWalkFire = true,
		CharacterStateMelee = true,
		CharacterStateDownedMelee = true,
		CharacterStateThrow = true,
		CharacterStateDownedThrow = true,
		CharacterStateStratagemsThrow = true,
		CharacterStateDownedStratagemsThrow = true,
	}

	-- E040 后坐力禁止角色状态（坐车/炮台/倒地/死亡/搬运/跳包/鱼跃/撤离/传送/过场绝不发 mover 命令）
	C.RECOIL_FORBIDDEN_STATES = {
		CharacterStateSeated = true,
		CharacterStateDead = true,
		CharacterStateKnockedDown = true,
		CharacterStateDownedKnockedDown = true,
		CharacterStateDownedGetUp = true,
		CharacterStateDownedIdle = true,
		CharacterStateDownedCrawl = true,
		CharacterStateDownedAim = true,
		CharacterStateDownedAimFire = true,
		CharacterStateDownedReload = true,
		CharacterStateDownedSwitchWeapon = true,
		CharacterStateDownedThrow = true,
		CharacterStateDownedStratagems = true,
		CharacterStateDownedStratagemsThrow = true,
		CharacterStateDownedMelee = true,
		CharacterStateCarry = true,
		CharacterStateJump = true,
		CharacterStateDodge = true,
		CharacterStateExtract = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
		CharacterStateTeleport = true,
	}

	-- E041 扳机焊死解焊角色状态（特别含 Throw / StratagemsThrow 防捏雷/战备球卡状态）
	C.WELD_BREAK_STATES = {
		CharacterStateDead = true,
		CharacterStateKnockedDown = true,
		CharacterStateDownedKnockedDown = true,
		CharacterStateDownedGetUp = true,
		CharacterStateDodge = true,
		CharacterStateCrawl = true,
		CharacterStateJump = true,
		CharacterStateSeated = true,
		CharacterStateSwitchWeapon = true,
		CharacterStateDownedSwitchWeapon = true,
		CharacterStateReload = true,
		CharacterStateDownedReload = true,
		CharacterStateStratagems = true,
		CharacterStateDownedStratagems = true,
		CharacterStateStratagemsThrow = true,
		CharacterStateDownedStratagemsThrow = true,
		CharacterStateThrow = true,
		CharacterStateDownedThrow = true,
		CharacterStateInteract = true,
		CharacterStateInteractObjective = true,
		CharacterStateDialogue = true,
		CharacterStateCutscene = true,
		CharacterStateExtract = true,
		CharacterStateSleep = true,
		CharacterStateTeleport = true,
		CharacterStateMelee = true,
		CharacterStateDownedMelee = true,
		CharacterStateMap = true,
	}

	C.FIRE_STATES_ALL = {
		CharacterStateFire = true,
		CharacterStateWalkFire = true,
		CharacterStateAimFire = true,
		CharacterStateAimWalkFire = true,
		CharacterStateDownedAimFire = true,
	}

	-- ============================================================ 公共武器辅助
	-- 带真随机盐的 [0, 1) 随机数（踩坑 #9；测试可用 C._wep_rand_override 覆盖）
	C.wep_rand = function()
		if type(C._wep_rand_override) == "function" then
			local ok, v = pcall(C._wep_rand_override)
			if ok and type(v) == "number" then
				return v
			end
		end
		C._wep_rand_seq = (C._wep_rand_seq or 0) + 1
		if not C._wep_rand_seed then
			local t = (os.time and os.time() or 12345) % 1000000
			local c = math.floor(((C.now_sec() or 0) % 1000) * 1000)
			C._wep_rand_seed = (t * 1103515245 + c * 12345 + 137) % 2147483647
		end
		local salt = math.floor(((C.now_sec() or 0) % 100) * 10000)
		C._wep_rand_seed = (C._wep_rand_seed * 1103515245 + 12345 + C._wep_rand_seq * 7919 + salt) % 2147483647
		local a = C._wep_rand_seed / 2147483647
		local b = math.random()
		return (a + b) % 1.0
	end

	C.weapon_wielder = function(weapon_unit)
		if not weapon_unit then return nil end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.state) ~= "function" then return nil end
		if type(ea.has_component) == "function" then
			local ok_h, has = pcall(ea.has_component, weapon_unit, "equipment")
			if not (ok_h and has) then return nil end
		end
		local ok_s, eq = pcall(ea.state, weapon_unit, "equipment")
		if ok_s and type(eq) == "table" and eq.wielder then
			return eq.wielder
		end
		return nil
	end

	C.identify_weapon_key = function(unit, settings_hint)
		if not unit and not settings_hint then return nil end
		local wp = rawget(_G, "WeaponParamsMod")
		local s = settings_hint or (unit and C.get_unit_settings(unit) or nil)
		if type(wp) == "table" and type(wp.identify_key) == "function" and type(s) == "table" then
			local ok, k = pcall(wp.identify_key, unit, s)
			if ok and type(k) == "string" then
				return k
			end
		end
		if unit then
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.get_data) == "function" then
				local ok_d, sp = pcall(U.get_data, unit, "settings_path")
				if ok_d and type(sp) == "string" then
					local short = string.match(sp, "([^/]+)$")
					if short and C.WEAPON_KIND[short] then
						return short
					end
				end
			end
			if type(U) == "table" and type(U.is_a) == "function" then
				for k in pairs(C.WEAPON_KIND) do
					local fp = (string.sub(k, 1, 11) == "gameobject_") and ("gameobjects/" .. k) or ("equipment/" .. k)
					local ok_i, yes = pcall(U.is_a, unit, fp)
					if ok_i and yes then
						return k
					end
				end
			end
		end
		return nil
	end

	C.is_player_weapon_slot = function(state, owner, unit)
		if not owner or not unit then return false end
		local inv = C.comp_slave_state(state, "inventory", owner) or C.comp_master_state(state, "inventory", owner)
		if type(inv) ~= "table" then return false end
		return unit == inv.primary_weapon
			or unit == inv.sidearm_weapon
			or unit == inv.support_weapon
			or unit == inv.current_weapon
	end

	-- 公共判定（1.2 节第 3 类）：伤害是否来自潜兵手持武器（排除战备/炮台/载具/无人机/地雷/空袭/DOT）
	C.is_handheld_weapon_damage = function(state, data, opts)
		if type(data) ~= "table" then return false, nil end
		opts = type(opts) == "table" and opts or {}
		local owner = data.owner_unit
		local atk = data.attacker_unit
		if not owner or not atk or not C.is_player(owner) then
			return false, nil
		end
		-- 排除燃烧 / 剧毒 DOT 跳伤（status_settings.lua:438-466, 514-541 均带 armorignore + ignore_authoritative）
		if not opts.allow_dot and data.armorignore == true and data.ignore_authoritative == true then
			return false, nil
		end
		if not opts.allow_melee and data.damage_type == "melee" then
			return false, nil
		end
		-- 排除显式非手持组件（炮台/无人机/载具/固定炮台/战略配备实体）
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.has_component) == "function" then
			local bad_comps = {
				"turret", "launcher_turret", "drone", "vehicle", "stationary_weapon",
				"airstrike", "napalmstrike", "strafingrun", "mine", "minedrop",
				"tesla", "hellbomb", "artillery", "targeted_strike", "spawn_area_effect",
			}
			for i = 1, #bad_comps do
				local ok_h, has = pcall(ea.has_component, atk, bad_comps[i])
				if ok_h and has then
					return false, nil
				end
			end
		end
		-- 直接匹配潜兵背包内的主/副/支援/当前武器（涵盖 firearm/beam/arc/flame/melee 及爆裂弹头爆炸）
		if C.is_player_weapon_slot(state, owner, atk) then
			return true, atk
		end
		-- 可选：发射器（榴弹发射器/迫击炮/突击兵导弹）抛射物，排除坐车/机甲与无发射器的榴弹炮塔
		if opts.allow_launcher_proj and not C.is_unit_seated(state, owner) then
			local key = C.identify_weapon_key(atk)
			if key and C.WEAPON_KIND[key] == "projectile" then
				local inv = C.comp_slave_state(state, "inventory", owner) or C.comp_master_state(state, "inventory", owner)
				local sup = type(inv) == "table" and inv.support_weapon or nil
				if sup then
					local skey = C.identify_weapon_key(sup)
					if skey and (C.WEAPON_KIND[skey] == "launcher" or C.WEAPON_KIND[skey] == "assisted") then
						return true, sup
					end
					if type(ea) == "table" and type(ea.has_component) == "function" then
						local ok_l, is_l = pcall(ea.has_component, sup, "launcher")
						if ok_l and is_l then
							return true, sup
						end
					end
				end
			end
		end
		-- 可选：玩家普通手雷（供 E046 距离伤害曲线使用，按射手到目标距离结算，不含战备/C4）
		if opts.allow_grenade and not C.is_unit_seated(state, owner) then
			local gkey = C.identify_weapon_key(atk)
			if gkey and C.WEAPON_KIND[gkey] == "grenade" then
				return true, atk
			end
		end
		return false, nil
	end

	C.is_explosion_damage_data = function(data)
		-- 核实自 lua__managers__explosion_manager.lua:165-176：爆炸 do_damage 必有 ignore_shields，无 surface_effect_info / damage_type / delta_time
		return type(data) == "table"
			and data.surface_effect_info == nil
			and data.ignore_shields ~= nil
			and data.damage_type == nil
			and data.delta_time == nil
	end

	-- ============================================================ 武器表控件层（1.3 节）
	C.add_weapon_layer_contrib = function(id, fn)
		return C._reg_ordered(C._wep_layer_contribs, C._wep_layer_order, id, fn)
	end

	C.ensure_layer_entry = function(layer, key)
		local e = layer[key]
		if not e then
			e = {}
			layer[key] = e
		end
		return e
	end

	C.build_weapon_layer = function()
		local layer = {}
		local sig_parts = {}

		-- 1) K07 E033：实弹贯穿（仅 firearm；激光 beam 开启 unstoppable 会触发 weapon_utility.lua:562 漏参 Bug，禁止对 beam 设置）
		local pierce = tostring(C.p("k07_pierce", "off"))
		if pierce ~= "piercing" and pierce ~= "unstoppable" then
			pierce = "off"
		end
		local ap_on = C.on("k07_ap_on", false)

		if pierce ~= "off" then
			sig_parts[#sig_parts + 1] = "p:" .. pierce
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "firearm" then
					local e = C.ensure_layer_entry(layer, key)
					if pierce == "piercing" then
						e["weapon_info.attributes.piercing"] = { set = true }
					else
						e["weapon_info.attributes.unstoppable"] = { set = true }
					end
				end
			end
		end

		-- 2) K07 E033：全员穿甲（firearm / beam / arc / flame / assisted 改 weapon_info.attributes.armorpiercing；
		--    发射器抛射物 projectile 及原生爆炸武器改 explosive_info.armorpiercing，核实 explosion_manager.lua:168）
		if ap_on then
			sig_parts[#sig_parts + 1] = "ap:1"
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "firearm" or kind == "beam" or kind == "arc" or kind == "flame" or kind == "assisted" then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.attributes.armorpiercing"] = { set = true }
				end
				if kind == "projectile" or C.NATIVE_EXPLOSIVE_WEAPONS[key] then
					local e = C.ensure_layer_entry(layer, key)
					e["explosive_info.armorpiercing"] = { set = true }
				end
			end
		end

		-- 3) K07 E034：爆裂弹头（仅限原版非爆炸 firearm；模板源自 wep_plasmapistol_01 / wep_plasma_01 无 audio 防爆音；
		--    霰弹多丸按 1 / sqrt(shots_per_round) 缩放威力）
		local expl_on = C.on("k07_explosive_on", false)
		if expl_on then
			local rad = C.num("k07_explosive_rad", 1.6, 0.8, 3.0)
			local dmg = math.floor(C.num("k07_explosive_dmg", 75, 20, 200) + 0.5)
			local expl_sig = string.format("ex:%.2f:%d:%d", rad, dmg, ap_on and 1 or 0)
			sig_parts[#sig_parts + 1] = expl_sig
			local make_expl = function(orig_ei, tbl, key, saved)
				if type(orig_ei) == "table" then
					return nil
				end
				local exp_rec = type(saved) == "table" and saved["weapon_info.attributes.explosive"] or nil
				if type(exp_rec) == "table" then
					if exp_rec.v == true then return nil end
				elseif type(tbl) == "table" and type(tbl.weapon_info) == "table"
					and type(tbl.weapon_info.attributes) == "table" and tbl.weapon_info.attributes.explosive == true then
					return nil
				end
				local spr = 1
				local spr_rec = type(saved) == "table" and saved["weapon_info.shots_per_round"] or nil
				if type(spr_rec) == "table" and type(spr_rec.v) == "number" then
					spr = spr_rec.v
				elseif type(tbl) == "table" and type(tbl.weapon_info) == "table" and type(tbl.weapon_info.shots_per_round) == "number" then
					spr = tbl.weapon_info.shots_per_round
				end
				local eff_dmg = dmg
				if spr > 1 then
					eff_dmg = math.max(1, math.floor(dmg / math.sqrt(spr) + 0.5))
				end
				return {
					always_explode = true,
					blast_radius = rad,
					blast_power = eff_dmg,
					effect = "effects/generated/wep_plasma_explosion_01",
					force = 100,
					center_radius = 0,
					center_power = 0,
					armorpiercing = ap_on and true or nil,
				}
			end
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "firearm" and not C.NATIVE_EXPLOSIVE_WEAPONS[key] then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.attributes.explosive"] = { set = true }
					e["explosive_info"] = { raw = make_expl, sig = expl_sig }
				end
			end
		end

		-- 4) K07 E035：直射武器元素附魔（firearm / beam / arc / flame + wep_rpg_01 直击射线；基于每张表原版列表合并生成新表）
		local elem = tostring(C.p("k07_element", "none"))
		local elem_tpl = C.ELEMENT_TEMPLATES[elem]
		if elem_tpl then
			sig_parts[#sig_parts + 1] = "el:" .. elem_tpl
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "firearm" or kind == "beam" or kind == "arc" or kind == "flame" or key == "wep_rpg_01" then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.hit_status_effects"] = { append_unique = elem_tpl }
				end
			end
		end

		-- 5) K08 E038：全局散布倍率（firearm / launcher 度数上限 85°；beam 仅三叉戟弧度上限 1.48；flame/arc 不读散布跳过）
		local spread_mult = C.num("k08_spread_mult", 1.0, 0.0, 5.0)
		local shotgun_sync = C.on("k08_shotgun_spread_on", true)
		if math.abs(spread_mult - 1.0) > 1e-4 then
			sig_parts[#sig_parts + 1] = string.format("sp:%.3f:%d", spread_mult, shotgun_sync and 1 or 0)
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "firearm" or key == "wep_rpg_01" then
					if not C.FIXED_SPREAD_WEAPONS[key] or shotgun_sync then
						local e = C.ensure_layer_entry(layer, key)
						e["weapon_info.spread"] = { mult = spread_mult, min = 0, max = 85 }
						e["weapon_info.spread_min"] = { mult = spread_mult, min = 0, max = 85 }
						e["weapon_info.spread_max"] = { mult = spread_mult, min = 0, max = 85 }
					end
				elseif kind == "launcher" or key == "wep_missile_launcher_01" then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.spread"] = { mult = spread_mult, min = 0, max = 85 }
				elseif key == "wep_lasershotgun_01" and shotgun_sync then
					-- BeamweaponComponent.reload_slave:92 直接读弧度（不经 math.rad）
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.spread"] = { mult = spread_mult, min = 0, max = 1.48 }
				end
			end
		end

		-- 预留扩展点（供 C 部分 K10 / D 部分 K11 注册进同一张控件层）
		for i = 1, #C._wep_layer_order do
			local id = C._wep_layer_order[i]
			local cb = C._wep_layer_contribs[id]
			if type(cb) == "function" then
				local ok, extra_sig = pcall(cb, layer)
				if not ok then
					C.log_limited("wep_layer:" .. tostring(id), extra_sig)
				elseif type(extra_sig) == "string" and extra_sig ~= "" then
					sig_parts[#sig_parts + 1] = id .. "=" .. extra_sig
				end
			end
		end

		local sig = (#sig_parts > 0) and table.concat(sig_parts, "|") or ""
		return layer, sig
	end

	C.sync_weapon_layer = function()
		local wp = rawget(_G, "WeaponParamsMod")
		if type(wp) ~= "table" or type(wp.set_ctl_layer) ~= "function" then
			return false
		end
		local layer, sig = C.build_weapon_layer()
		return wp.set_ctl_layer(layer, sig)
	end

	-- ============================================================ K07 E034 爆裂弹头射手自伤倍率（伤害总线贡献者）
	C.is_k07_explosive_weapon = function(state, weapon_unit)
		if not weapon_unit then return false end
		local key = C.identify_weapon_key(weapon_unit)
		if key then
			return C.WEAPON_KIND[key] == "firearm" and not C.NATIVE_EXPLOSIVE_WEAPONS[key]
		end
		local wp = rawget(_G, "WeaponParamsMod")
		local s = C.get_unit_settings(weapon_unit)
		if type(wp) == "table" and type(wp.base) == "table" and type(s) == "table" then
			local saved = wp.base[s]
			if type(saved) == "table" and type(saved["explosive_info"]) == "table" and saved["explosive_info"].has == false then
				return true
			end
		end
		return false
	end

	bus.add("damage", "k07_explosive_self", function(state, victim, data, comp)
		if not C.on("k07_explosive_on", false) then return 1.0 end
		local self_mult = C.num("k07_explosive_self", 0.30, 0.0, 1.0)
		if self_mult >= 1.0 - 1e-4 then return 1.0 end
		if not victim or type(data) ~= "table" then return 1.0 end
		-- 只对射手本人降自伤，队友照常吃友伤
		if victim ~= data.owner_unit or not C.is_player(victim) then
			return 1.0
		end
		if not C.is_explosion_damage_data(data) then
			return 1.0
		end
		local atk = data.attacker_unit
		if not atk or not C.is_player_weapon_slot(state, victim, atk) then
			return 1.0
		end
		if not C.is_k07_explosive_weapon(state, atk) then
			return 1.0
		end
		return self_mult
	end, function()
		return C.on("k07_explosive_on", false) and C.num("k07_explosive_self", 0.30, 0.0, 1.0) < 1.0 - 1e-4
	end)

	-- ============================================================ K07 E037 命中吸血（旁路观察 Health + Shield 最终实际伤害）
	C._observe_k07_vamp = function(unit, dmg, comp_name)
		if not C.on("k07_vamp_on", false) then return end
		if type(dmg) ~= "number" or dmg <= 0 or not unit then return end
		local stack = bus._dmg_stack
		local top = type(stack) == "table" and stack[#stack] or nil
		if not top or top.comp ~= comp_name or top.victim ~= unit or type(top.data) ~= "table" then
			return
		end
		if not C.is_enemy(unit) then return end
		local state = top.state or C.current_game_state()
		local ok_hw = C.is_handheld_weapon_damage(state, top.data, {
			allow_launcher_proj = true,
			allow_melee = true,
			allow_dot = false,
		})
		if not ok_hw then return end
		local owner = top.data.owner_unit
		-- 仅在射手是本机主端潜兵的那台机器上触发一次
		if not C.is_local_master_char(state, owner) then return end
		-- 倒地 / 死亡不回血（原版 health_component.lua:565 do_heal 对倒地流血潜兵会加血拉起，必须排除）
		local hp, max_hp, dead, downed = C.get_hp_numbers(state, owner)
		if dead or downed or not hp or hp <= 0 then return end
		max_hp = math.max(1, max_hp or 100)

		local now = C.now_sec()
		local rec = C._k07_vamp_cd[owner]
		if type(rec) == "table" and now < (rec.expire or 0) then
			return
		end

		local mode = tostring(C.p("k07_vamp_mode", "dmg_pct"))
		local val = C.num("k07_vamp_val", 0.03, 0.01, 0.15)
		local cd = C.num("k07_vamp_cd", 0.4, 0.2, 1.0)
		local heal = (mode == "hp_pct") and (max_hp * val) or (dmg * val)
		if not C.is_finite(heal) or heal <= 0 then return end

		C._k07_vamp_cd[owner] = { expire = now + cd, at = now }
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.queue_command_master) == "function" then
			pcall(ea.queue_command_master, owner, "health", "do_heal", heal)
		end
	end

	if type(bus.add_dmg_observer_gate) == "function" then
		bus.add_dmg_observer_gate("k07_vamp", function()
			return C.on("k07_vamp_on", false)
		end)
	end

	C._wrap_vamp_calc = function(cls, mark, comp_name, label)
		if type(cls) ~= "table" or type(cls.calculate_damage) ~= "function" then return false end
		if rawget(cls, mark) then return true end
		local orig = cls.calculate_damage
		cls.calculate_damage = function(unit, ...)
			if not C.on("k07_vamp_on", false) then
				return orig(unit, ...)
			end
			local dmg, r2, r3, r4 = orig(unit, ...)
			if type(dmg) == "number" and dmg > 0 then
				local ok_v, err_v = pcall(C._observe_k07_vamp, unit, dmg, comp_name)
				if not ok_v then
					C.log_limited("k07_vamp:" .. comp_name, err_v)
				end
			end
			return dmg, r2, r3, r4
		end
		cls[mark] = true
		C.log("装上了：" .. label, "INFO")
		return true
	end

	-- ============================================================ K08 E039 站定架枪稳枪（持枪人本机）
	C._step_k08_bipod = function(state, dt)
		if not C.on("k08_bipod_on", false) then
			if next(C._bipod_state) ~= nil then
				C._bipod_state = {}
			end
			return
		end
		dt = (type(dt) == "number" and dt > 0) and dt or 0
		local now = C.now_sec()
		local alive_map = {}
		for _, u in ipairs(C.all_alive_avatars(state)) do
			local cs = C.is_local_master_char(state, u)
			if type(cs) == "table" then
				alive_map[u] = true
				local rec = C._bipod_state[u]
				if not rec then
					rec = { still_time = 0, aiming = false, updated_at = now }
					C._bipod_state[u] = rec
				end
				local sname = C.state_name(cs.current_state)
				local blocked = (sname and C.BIPOD_FORBIDDEN_STATES[sname] == true)
					or C.is_unit_seated(state, u)
					or C.is_unit_downed(state, u)
					or C.is_unit_dead(state, u)
				local is_still = false
				local px, py = nil, nil
				local U = rawget(_G, "Unit")
				if type(U) == "table" and type(U.world_position) == "function" then
					local ok_p, pos = pcall(U.world_position, u, 0)
					if ok_p and pos then
						px, py = pos.x or 0, pos.y or 0
					end
				end
				if not blocked then
					local vel = type(cs.mover_state) == "table" and cs.mover_state.velocity or nil
					if type(vel) == "table" and type(vel.x) == "number" and type(vel.y) == "number" then
						is_still = (vel.x * vel.x + vel.y * vel.y) <= 0.0001
					elseif px ~= nil and rec.last_x ~= nil then
						local dx = px - rec.last_x
						local dy = py - rec.last_y
						is_still = (dx * dx + dy * dy) <= 0.0001
					else
						is_still = true
					end
					-- 若玩家输入了明显移动摇杆，也立即判定迈步
					if is_still and C.is_move_input_active(cs) then
						is_still = false
					end
				end
				if is_still then
					rec.still_time = (rec.still_time or 0) + dt
				else
					rec.still_time = 0
				end
				rec.aiming = (cs.is_aiming == true)
					or sname == "CharacterStateAim"
					or sname == "CharacterStateAimFire"
				rec.last_x = px
				rec.last_y = py
				rec.updated_at = now
			end
		end
		for u in pairs(C._bipod_state) do
			if not alive_map[u] then
				C._bipod_state[u] = nil
			end
		end
	end

	C._get_bipod_rec = function(state, weapon_unit)
		if not C.on("k08_bipod_on", false) then return nil end
		local wielder = C.weapon_wielder(weapon_unit)
		if not wielder then return nil end
		local rec = C._bipod_state[wielder]
		if type(rec) ~= "table" or (rec.still_time or 0) < 0.3 - 1e-6 then
			return nil
		end
		if not C.is_local_master_char(state, wielder) then
			return nil
		end
		return rec, wielder
	end

	-- 检测内层 WeaponParamsMod / CustomModifiersMod 本帧是否将触发 reload_master / reload_slave，
	-- 若本帧要重算状态表，则跳过当帧 with_multi_overrides，避免退出还原覆盖刚重载的新散布
	C._weapon_resync_pending = function(comp, which, u)
		local wp = rawget(_G, "WeaponParamsMod")
		if type(wp) == "table" and (tonumber(wp.gen) or 0) > 0 and type(comp) == "table" and comp._weapon_params_hooked then
			local done = type(wp.done) == "table" and wp.done[comp] or nil
			if not done or done[which] ~= wp.gen then
				return true
			end
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" and (tonumber(cm.weapon_mod_gen) or 0) > 0 and u and type(comp) == "table" and comp._hb_cmod_fc then
			local synced = (which == "m") and cm.weapon_synced_m or cm.weapon_synced_s
			if type(synced) == "table" and synced[u] ~= cm.weapon_mod_gen then
				return true
			end
		end
		return false
	end

	-- ============================================================ K08 E040 开火物理后坐力（持枪人本机）
	C._weapon_recoil_weight = function(st, kind_hint)
		if not C.on("k08_recoil_power_on", true) then
			return 1.0
		end
		local wi = type(st) == "table" and st.weapon_info or nil
		local p = type(wi) == "table" and tonumber(wi.power) or nil
		local spr = type(wi) == "table" and tonumber(wi.shots_per_round) or 1
		if spr < 1 then spr = 1 end
		if kind_hint == "launcher" then
			return 1.6
		elseif kind_hint == "arc" then
			return 1.3
		elseif p and p > 0 then
			local eff = p * math.sqrt(spr)
			return C.clamp(math.sqrt(eff / 100.0), 0.4, 2.5)
		end
		return 1.0
	end

	C._get_wielder_forward_xy = function(wielder, attach_node)
		local U = rawget(_G, "Unit")
		local Q = rawget(_G, "Quaternion")
		if type(U) == "table" and type(U.world_rotation) == "function" and type(Q) == "table" and type(Q.forward) == "function" then
			local ok_r, rot = pcall(U.world_rotation, wielder, attach_node or 0)
			if ok_r and rot then
				local ok_f, fwd = pcall(Q.forward, rot)
				if ok_f and fwd then
					local fx, fy = fwd.x or 0, fwd.y or 0
					local len = math.sqrt(fx * fx + fy * fy)
					if len > 1e-4 then
						return fx / len, fy / len
					end
				end
			end
		end
		return nil, nil
	end

	C.apply_k08_recoil = function(state, weapon_unit, st, continuous, scale_or_dt, kind_hint)
		local force = C.num("k08_recoil_force", 0, 0, 20)
		if force <= 0 then return false end
		local wielder = C.weapon_wielder(weapon_unit)
		if not wielder then return false end
		local cs = C.is_local_master_char(state, wielder)
		if type(cs) ~= "table" then return false end
		local sname = C.state_name(cs.current_state)
		if (sname and C.RECOIL_FORBIDDEN_STATES[sname])
			or C.is_unit_seated(state, wielder)
			or C.is_unit_downed(state, wielder)
			or C.is_unit_dead(state, wielder) then
			return false
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return false end
		if type(ea.has_component_master) == "function" then
			local ok_m, has_m = pcall(ea.has_component_master, wielder, "mover")
			if not (ok_m and has_m) then return false end
		end
		-- Unit.mover 不存在时绝不发 mover impulse/velocity（原版 mover_component.lua:572 不判空会崩）
		local U = rawget(_G, "Unit")
		local mover_obj = nil
		if type(U) == "table" and type(U.mover) == "function" then
			local ok_mv, mv = pcall(U.mover, wielder)
			if not ok_mv or mv == nil then
				return false
			end
			mover_obj = mv
		end
		local ms = C.comp_master_state(state, "mover", wielder) or cs.mover_state
		if type(ms) == "table" and ms.disabled == true then
			return false
		end

		local fx, fy = C._get_wielder_forward_xy(wielder, type(st) == "table" and st.attach_node or 0)
		if not fx then return false end
		local bx, by = -fx, -fy

		local weight = C._weapon_recoil_weight(st, kind_hint)
		local add_spd
		if continuous then
			local dt = (type(scale_or_dt) == "number" and scale_or_dt > 0) and math.min(scale_or_dt, 0.1) or 0
			if dt <= 0 then return false end
			add_spd = force * 18.0 * weight * dt
		else
			local shots = (type(scale_or_dt) == "number" and scale_or_dt > 0) and math.min(scale_or_dt, 3) or 1
			add_spd = force * 1.2 * weight * shots
		end
		if add_spd <= 1e-4 then return false end

		local cur_vx, cur_vy, cur_vz = 0, 0, 0
		if type(ms) == "table" and type(ms.velocity) == "table" then
			cur_vx = tonumber(ms.velocity.x) or 0
			cur_vy = tonumber(ms.velocity.y) or 0
			cur_vz = tonumber(ms.velocity.z) or 0
		end
		local nvx = cur_vx + bx * add_spd
		local nvy = cur_vy + by * add_spd
		local max_spd = 24.0
		local mag = math.sqrt(nvx * nvx + nvy * nvy)
		if mag > max_spd then
			local k = max_spd / mag
			nvx = nvx * k
			nvy = nvy * k
		end

		-- 原版 mover_component.lua:572 每次 impulse 会把角色抬高 z+0.1m：
		-- 落地且距上次 impulse >= 0.12s 时发 "impulse" 克服地面高阻力，高频连发/滞空期间改发 "velocity" 防止浮空升天
		local now = C.now_sec()
		local last_imp = C._recoil_last_imp[wielder] or 0
		local on_ground = true
		local M = rawget(_G, "Mover")
		if mover_obj and type(M) == "table" and type(M.standing_frames) == "function" then
			local ok_sf, sf = pcall(M.standing_frames, mover_obj)
			if ok_sf and type(sf) == "number" then
				on_ground = sf > 0
			end
		end

		if on_ground and (now - last_imp) >= 0.12 then
			C._recoil_last_imp[wielder] = now
			pcall(ea.queue_command_master, wielder, "mover", "impulse", { x = nvx, y = nvy, z = 0 })
		else
			pcall(ea.queue_command_master, wielder, "mover", "velocity", { x = nvx, y = nvy, z = cur_vz })
		end
		return true
	end

	-- ============================================================ K08 E042 开火随机卡壳（持枪人本机）
	C.is_jammable_weapon = function(state, weapon_unit, st)
		if not weapon_unit or type(st) ~= "table" then return false, nil end
		local wielder = C.weapon_wielder(weapon_unit)
		if not wielder or not C.is_local_master_char(state, wielder) then
			return false, nil
		end
		local key = C.identify_weapon_key(weapon_unit)
		if key then
			if C.NON_JAM_WEAPONS[key] then return false, nil end
			local kind = C.WEAPON_KIND[key]
			if kind ~= "firearm" and kind ~= "launcher" and kind ~= "assisted" then
				return false, nil
			end
		end
		-- 排除单发无备弹一次性火箭筒（magazine_capacity <= 1 且 magazines_max == 0）
		local cap = tonumber(st.magazine_capacity) or 0
		local mx = tonumber(st.magazines_max) or 0
		if cap <= 1 and mx <= 0 then
			return false, nil
		end
		return true, wielder
	end

	C.is_weapon_jammed = function(weapon_unit, now)
		if not weapon_unit then return false, nil end
		local rec = C._jam_until[weapon_unit]
		if type(rec) ~= "table" then return false, nil end
		if rec.wait_reload == true then
			return true, rec
		end
		now = now or C.now_sec()
		if now >= (rec.expire or 0) then
			C._jam_until[weapon_unit] = nil
			return false, nil
		end
		return true, rec
	end

	C._trigger_weapon_jam = function(state, weapon_unit, comp_name, st, wielder, dur)
		local now = C.now_sec()
		-- 2026-12-05 批次 6 改法：卡壳不设自动到期，需持枪人手持该枪按一次换弹键才进入排障倒计时
		C._jam_until[weapon_unit] = { wait_reload = true, wielder = wielder, at = now }
		if type(st) == "table" then
			st.firing_auto = false
			st.firing_single = false
			if st.charging_shot ~= nil then st.charging_shot = false end
			if st.burst_timer ~= nil then st.burst_timer = nil end
			st.fire_timer = 0
		end
		-- 同步清本机从端 firing_auto，防同帧残留射线
		local s_st = C.comp_slave_state(state, comp_name, weapon_unit)
		if type(s_st) == "table" then
			s_st.firing_auto = false
			s_st.firing_single = false
		end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.flow_event) == "function" then
			pcall(U.flow_event, weapon_unit, "fire_empty")
		end
	end

	-- 持枪人（本机主端角色）在手持卡壳武器时按下换弹键（cs.input.reload 由假变真，核实自 character_state_idle.lua:44）
	-- 启动 k08_jam_dur 排障倒计时；原版换弹照常发生不拦截
	C._step_k08_jam_reload = function(state, entities, now)
		local prob = C.num("k08_jam_chance", 0.0, 0.0, 15.0)
		if prob <= 0 then
			if next(C._jam_prev_reload) ~= nil then
				C._jam_prev_reload = {}
			end
			return
		end
		now = now or C.now_sec()
		local dur = C.num("k08_jam_dur", 0.6, 0.3, 1.5)
		local check_char = function(u, cs)
			if not u or type(cs) ~= "table" or not C.unit_alive(u) or C.is_unit_dead(state, u) then
				return
			end
			local inp = type(cs.input) == "table" and cs.input or nil
			local cur_rel = (inp ~= nil and inp.reload == true)
			local prev_rel = (C._jam_prev_reload[u] == true)
			C._jam_prev_reload[u] = cur_rel
			if cur_rel and not prev_rel then
				local inv = C.comp_slave_state(state, "inventory", u) or C.comp_master_state(state, "inventory", u)
				local cur_w = (type(inv) == "table" and inv.current_weapon) or cs.current_weapon
				if cur_w then
					local rec = C._jam_until[cur_w]
					if type(rec) == "table" and rec.wait_reload == true and (rec.wielder == nil or rec.wielder == u) then
						rec.wait_reload = false
						rec.expire = now + dur
					end
				end
			end
		end
		if type(entities) == "table" then
			for u, ctx in pairs(entities) do
				local cs = type(ctx) == "table" and ctx.state or nil
				if type(cs) == "table" and C.is_player(u) then
					check_char(u, cs)
				end
			end
		else
			for _, u in ipairs(C.all_alive_avatars(state)) do
				local cs = C.is_local_master_char(state, u)
				if type(cs) == "table" then
					check_char(u, cs)
				end
			end
		end
	end

	C._maybe_roll_jam = function(state, weapon_unit, comp_name, st, shots)
		-- 注意 A 部分备注：k08_jam_chance 存的是百分点 0.0~15.0，读取后除以 100
		local prob = C.num("k08_jam_chance", 0.0, 0.0, 15.0) / 100.0
		if prob <= 0 then return false end
		local ok_j, wielder = C.is_jammable_weapon(state, weapon_unit, st)
		if not ok_j then return false end
		local dur = C.num("k08_jam_dur", 0.6, 0.3, 1.5)
		local n = math.min(math.max(1, math.floor((tonumber(shots) or 1) + 0.5)), 8)
		for _ = 1, n do
			if C.wep_rand() < prob then
				C._trigger_weapon_jam(state, weapon_unit, comp_name, st, wielder, dur)
				return true
			end
		end
		return false
	end

	bus.hud_add("k08_jam", 320, function(state, now)
		if next(C._jam_until) == nil then return nil end
		local prob = C.num("k08_jam_chance", 0.0, 0.0, 15.0)
		if prob <= 0 then return nil end
		local col_fn = rawget(_G, "Color")
		local col = type(col_fn) == "function" and col_fn(255, 255, 80, 80) or { 255, 255, 80, 80 }
		local lines = {}
		for _, u in ipairs(C.all_alive_avatars(state)) do
			local cs = C.is_local_master_char(state, u)
			if type(cs) == "table" then
				local inv = C.comp_slave_state(state, "inventory", u) or C.comp_master_state(state, "inventory", u)
				local cur_w = (type(inv) == "table" and inv.current_weapon) or cs.current_weapon
				if cur_w then
					local jammed, rec = C.is_weapon_jammed(cur_w, now)
					if jammed and rec then
						if rec.wait_reload == true then
							lines[#lines + 1] = { "卡壳！按换弹键排障", col }
						else
							local rem = math.max(0, (rec.expire or now) - now)
							lines[#lines + 1] = { string.format("排障中 %.1fs", rem), col }
						end
					end
				end
			end
		end
		return #lines > 0 and lines or nil
	end)

	-- ============================================================ K08 E041 扳机焊死（持枪人本机，100% 走原版联机通道）
	C._get_weld_weapon_info = function(state, weapon_unit)
		if not weapon_unit or not C.unit_alive(weapon_unit) then return nil, nil end
		local ea = rawget(_G, "EntityAux")
		local has_comp = function(name)
			if type(ea) == "table" and type(ea.has_component) == "function" then
				local ok, v = pcall(ea.has_component, weapon_unit, name)
				if ok and v then return true end
			end
			return C.comp_master_state(state, name, weapon_unit) ~= nil
		end
		-- 排除近战/C4/维修工具
		if has_comp("throwable_weapon") or has_comp("meleeweapon") or has_comp("healbeam") then
			return nil, nil
		end
		local order = { "firearm", "launcher", "beamweapon", "flameweapon", "arcweapon" }
		for i = 1, #order do
			local cname = order[i]
			local st = C.comp_master_state(state, cname, weapon_unit)
			if type(st) == "table" then
				return cname, st
			end
		end
		return nil, nil
	end

	C._is_weld_weapon_depleted = function(cname, ws)
		if type(ws) ~= "table" then return true end
		if ws.is_reloading == true or (type(ws.reload_time) == "number" and ws.reload_time >= 0) then
			return true
		end
		if cname == "firearm" or cname == "launcher" or cname == "flameweapon" then
			return (tonumber(ws.rounds) or 0) <= 0
		elseif cname == "beamweapon" then
			return ws.overheated == true
				or (tonumber(ws.heat) or 0) >= 1.0 - 1e-4
				or (tonumber(ws.disabled_timer) or 0) > 0
		end
		return false
	end

	C._wrap_cc_trigger_weld = function(cc)
		if type(cc) ~= "table" or type(cc.update_masters) ~= "function" then return false end
		if rawget(cc, "_hb_ctl_wep_cc") then return true end
		local orig_um = cc.update_masters
		cc.update_masters = function(self, entities, dt, ...)
			if type(entities) == "table" and C.num("k08_jam_chance", 0.0, 0.0, 15.0) > 0 then
				pcall(C._step_k08_jam_reload, C.current_game_state(), entities, C.now_sec())
			end
			if not C.on("k08_trigger_lock_on", false) or type(entities) ~= "table" then
				if next(C._weld) ~= nil then
					C._weld = {}
				end
				return orig_um(self, entities, dt, ...)
			end

			local state = C.current_game_state()
			local charge_mode = tostring(C.p("k08_trigger_charge", "auto_fire"))
			local items = {}
			local semi_fire_units = nil

			for u, ctx in pairs(entities) do
				local cs = type(ctx) == "table" and ctx.state or nil
				if type(cs) == "table" and type(cs.input) == "table" and C.is_player(u) then
					local inp = cs.input
					local sname = C.state_name(cs.current_state)
					local rec = C._weld[u]

					-- 1) 角色禁止状态 / 死亡 / 坐车 / 中断按键 -> 立刻解焊
					local break_input = inp.dodge == true or inp.switch_weapon == true
						or inp.stratagems == true or inp.interact == true
						or inp.melee == true or inp.throw == true or inp.map == true
					local blocked = (sname and C.WELD_BREAK_STATES[sname] == true)
						or C.is_unit_seated(state, u)
						or C.is_unit_dead(state, u)
						or break_input

					local inv = C.comp_slave_state(state, "inventory", u) or C.comp_master_state(state, "inventory", u)
					local cur_w = type(inv) == "table" and inv.current_weapon or nil

					if blocked or not cur_w then
						C._weld[u] = nil
						rec = nil
					else
						local cname, ws = C._get_weld_weapon_info(state, cur_w)
						local is_charge = (cname == "arcweapon")
							or (cname == "launcher" and type(ws) == "table" and type(ws.attributes) == "table" and ws.attributes.fire_on_release == true)
						if not cname or (is_charge and charge_mode == "skip") then
							C._weld[u] = nil
							rec = nil
						else
							-- 换枪或耗尽弹匣 / 过热 -> 解焊
							if rec and (rec.weapon ~= cur_w or C._is_weld_weapon_depleted(cname, ws)) then
								C._weld[u] = nil
								rec = nil
							end
							-- 首次扣扳机入焊（需弹药未空 / 未过热）
							if not rec and (inp.fire == true or inp.fire_auto == true) and not C._is_weld_weapon_depleted(cname, ws) then
								rec = { weapon = cur_w, cname = cname, release_hold = false, burst_reset = false }
								C._weld[u] = rec
							end
							-- 维持焊死
							if rec then
								local want_fire = true
								local want_auto = true
								if cname == "arcweapon" then
									local heat = tonumber(ws.heat) or 0
									local min_h = tonumber(ws.min_heat_to_fire) or 0.1
									if rec.release_hold then
										if heat < min_h then
											rec.release_hold = false
										else
											want_fire = false
											want_auto = false
										end
									elseif heat >= 1.0 - 1e-4 then
										rec.release_hold = true
										want_fire = false
										want_auto = false
									end
								elseif is_charge then
									-- 蓄力发射器（如 M-25 Rumbler）：满蓄松手后保持松开直到 burst_timer==nil 且 waiting_for_charge_release 清除
									local ct = tonumber(ws.shot_charge_timer) or 0
									local mct = tonumber(ws.max_charge_time) or 1.0
									if rec.release_hold then
										if ws.burst_timer == nil and not ws.waiting_for_charge_release and ct <= 1e-4 then
											rec.release_hold = false
										else
											want_fire = false
											want_auto = false
										end
									elseif ct >= mct - 1e-4 then
										rec.release_hold = true
										want_fire = false
										want_auto = false
									end
								elseif cname == "firearm" or cname == "launcher" then
									local is_auto = ws.fully_automatic == true
									local burst = tonumber(ws.burst_rounds)
									if burst and burst > 0 then
										local fired = tonumber(ws.burst_rounds_fired) or 0
										if rec.burst_reset then
											rec.burst_reset = false
										elseif fired >= burst then
											rec.burst_reset = true
											want_fire = false
											want_auto = false
										end
									elseif not is_auto and ws.semi_automatic == true then
										-- 纯半自动：已在 Fire 状态、未排队单发且冷却归零时补发原版 firing_single（走 rpc_firearm_fire_single 全端同步）
										if sname and C.FIRE_STATES_ALL[sname] and ws.firing_single ~= true and (tonumber(ws.fire_timer) or 0) <= 0 and (tonumber(ws.rounds) or 0) > 0 then
											semi_fire_units = semi_fire_units or {}
											semi_fire_units[#semi_fire_units + 1] = cur_w
										end
									end
								end
								items[#items + 1] = {
									tbl = inp,
									overrides = { fire = want_fire, fire_auto = want_auto },
								}
							end
						end
					end
				end
			end

			local ok, r1, r2, r3
			if #items > 0 then
				ok, r1, r2, r3 = pcall(C.with_multi_overrides, items, orig_um, self, entities, dt, ...)
			else
				ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			end

			if semi_fire_units and ok then
				local ea = rawget(_G, "EntityAux")
				if type(ea) == "table" and type(ea.queue_command_master_interface) == "function" then
					for i = 1, #semi_fire_units do
						pcall(ea.queue_command_master_interface, semi_fire_units[i], "weapon", "firing_single")
					end
				end
			end

			if not ok then
				error(r1, 0)
			end
			return r1, r2, r3
		end
		cc._hb_ctl_wep_cc = true
		C.log("装上了：CharacterComponent.update_masters (k08_trigger_lock)", "INFO")
		return true
	end

	-- ============================================================ K09 E043 连杀加速（持枪人本机）
	-- 原版依据：
	-- - lua__components__health_component.lua:218,445,454,538,596,669,727（on_killed(victim, attacker, owner) 与 rpc_add_to_stat）
	-- - lua__states__state_game.lua:2597,3192（StateGame.on_killed / rpc_add_to_stat）
	-- - firearm_component.lua:39,118,275,393 / launcher_component.lua:150,171,205,311-364,400-425 /
	--   beamweapon_component.lua:37,39,79,181,191,303 / arcweapon_component.lua:42,164
	C.get_k09_streak = function(u)
		if not u or not C.on("k09_streak_on", false) then return 0 end
		local rec = C._k09_streak[u]
		return (type(rec) == "table" and tonumber(rec.count)) or 0
	end

	C._on_k09_streak_kill = function(state, killer, victim)
		if not C.on("k09_streak_on", false) then return false end
		if not killer or not C.is_player(killer) then return false end
		if victim ~= nil and not C.is_enemy(victim) then return false end
		state = state or C.current_game_state()
		if not C.is_local_master_char(state, killer) then return false end
		if C.is_unit_dead(state, killer) or C.is_unit_downed(state, killer) then return false end

		local now = C.now_sec()
		if victim ~= nil then
			local prev = C._k09_streak_kills[victim]
			if type(prev) == "number" and (now - prev) < 5.0 then
				return false
			end
			C._k09_streak_kills[victim] = now
		end

		local max_n = math.floor(C.num("k09_streak_max", 8, 3, 12) + 0.5)
		local rec = C._k09_streak[killer]
		if type(rec) ~= "table" then
			rec = { count = 0, updated_at = now }
			C._k09_streak[killer] = rec
		end
		rec.count = math.min(max_n, (tonumber(rec.count) or 0) + 1)
		rec.updated_at = now
		return true
	end

	C._get_k09_rof_mult = function(state, weapon_unit)
		if not C.on("k09_streak_on", false) then return 1.0 end
		local wielder = C.weapon_wielder(weapon_unit)
		if not wielder then return 1.0 end
		if not C.is_local_master_char(state, wielder) then return 1.0 end
		local cnt = C.get_k09_streak(wielder)
		if cnt <= 0 then return 1.0 end
		local step = C.num("k09_streak_rof", 0.08, 0.02, 0.20)
		return 1.0 + cnt * step
	end

	bus.add("speed", "k09_streak", function(state, u)
		if not C.on("k09_streak_on", false) or not u then return 1.0 end
		local cnt = C.get_k09_streak(u)
		if cnt <= 0 then return 1.0 end
		if not C.is_local_master_char(state, u) then return 1.0 end
		local step = C.num("k09_streak_move", 0.06, 0.02, 0.15)
		return 1.0 + cnt * step
	end, function()
		return C.on("k09_streak_on", false) and next(C._k09_streak) ~= nil
	end)

	bus.hud_add("k09_streak", 330, function(state, now)
		if not C.on("k09_streak_on", false) or next(C._k09_streak) == nil then return nil end
		local move_step = C.num("k09_streak_move", 0.06, 0.02, 0.15)
		local rof_step = C.num("k09_streak_rof", 0.08, 0.02, 0.20)
		local col_fn = rawget(_G, "Color")
		local col = type(col_fn) == "function" and col_fn(255, 255, 220, 90) or { 255, 255, 220, 90 }
		local lines = {}
		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_local_master_char(state, u) then
				local cnt = C.get_k09_streak(u)
				if cnt > 0 then
					local mp = math.floor(cnt * move_step * 100 + 0.5)
					local rp = math.floor(cnt * rof_step * 100 + 0.5)
					lines[#lines + 1] = { string.format("连杀 x%d (+%d%%移速 +%d%%射速)", cnt, mp, rp), col }
				end
			end
		end
		return #lines > 0 and lines or nil
	end)

	C._wrap_k09_stategame = function(sg)
		if type(sg) ~= "table" then return false end
		if type(sg.on_killed) == "function" and not rawget(sg, "_hb_ctl_wep_sg_kill") then
			local orig_ok = sg.on_killed
			sg.on_killed = function(self, victim, attacker, owner, ...)
				if C.on("k09_streak_on", false) and victim and C.is_enemy(victim) then
					local killer = (owner and C.is_player(owner)) and owner or ((attacker and C.is_player(attacker)) and attacker or nil)
					if killer then
						pcall(C._on_k09_streak_kill, self, killer, victim)
					end
				end
				return orig_ok(self, victim, attacker, owner, ...)
			end
			sg._hb_ctl_wep_sg_kill = true
			C.log("装上了：StateGame.on_killed (k09_streak)", "INFO")
		end
		if type(sg.rpc_add_to_stat) == "function" and not rawget(sg, "_hb_ctl_wep_sg_stat") then
			local orig_rpc = sg.rpc_add_to_stat
			sg.rpc_add_to_stat = function(self, sender, player_unit, killed_unit, attacker_unit, stat_name, ...)
				if C.on("k09_streak_on", false) and stat_name == "kills" and player_unit then
					pcall(C._on_k09_streak_kill, self, player_unit, killed_unit)
				end
				return orig_rpc(self, sender, player_unit, killed_unit, attacker_unit, stat_name, ...)
			end
			sg._hb_ctl_wep_sg_stat = true
			C.log("装上了：StateGame.rpc_add_to_stat (k09_streak)", "INFO")
		end
		return true
	end

	C._k09_hc_pool = C._k09_hc_pool or {}
	C._k09_hc_depth = 0
	C._k09_hc_active = function()
		return C.on("k09_streak_on", false)
	end
	C._k09_hc_pre = function(self, unit, ctx, cmd, data)
		local hs = type(ctx) == "table" and ctx.state or nil
		if type(hs) ~= "table" then return nil end
		local pre_hp = tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints)
		if pre_hp == nil then return nil end
		local cons = tonumber(hs.constitution) or 0
		C._k09_hc_depth = C._k09_hc_depth + 1
		local d = C._k09_hc_depth
		local slot = C._k09_hc_pool[d]
		if not slot then
			slot = {}
			C._k09_hc_pool[d] = slot
		end
		slot.hs = hs
		slot.pre_hp = pre_hp
		slot.cons = cons
		slot.was_alive = (pre_hp > cons)
		return nil, nil, d
	end
	C._k09_hc_post = function(self, unit, ctx, cmd, data, a6, orig_cm, d, ok)
		local slot = C._k09_hc_pool[d]
		local hs = slot and slot.hs or nil
		local pre_hp = slot and slot.pre_hp or nil
		local cons = slot and slot.cons or 0
		local was_alive = slot and slot.was_alive or false
		if slot then slot.hs = nil end
		C._k09_hc_depth = d - 1
		if not ok or type(hs) ~= "table" or pre_hp == nil then return end
		local post_hp = tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints) or pre_hp
		local state = C.current_game_state()
		if C.is_player(unit) then
			-- 潜兵真实掉血即清零连杀
			if post_hp < pre_hp - 1e-4 and C._k09_streak[unit] ~= nil then
				C._k09_streak[unit] = nil
			end
		elseif was_alive and post_hp <= cons and C.is_enemy(unit) then
			-- 兜底击杀计数（与 StateGame.on_killed / rpc_add_to_stat 按 victim 5 秒去重）
			local owner = type(data) == "table" and data.owner_unit or nil
			local atk = type(data) == "table" and data.attacker_unit or nil
			local killer = (owner and C.is_player(owner)) and owner or ((atk and C.is_player(atk)) and atk or nil)
			if killer then
				pcall(C._on_k09_streak_kill, state, killer, unit)
			end
		end
	end

	C._wrap_k09_health_cm = function(hc)
		if type(hc) ~= "table" or type(hc.command_master) ~= "function" then return false end
		if rawget(hc, "_hb_ctl_wep_hc_cm") then return true end
		bus.on_health_cmd("controls_k09_streak", {
			order = 310,
			cmds = { do_damage = true, request_do_damage = true, set_hitpoints = true },
			active = C._k09_hc_active,
			pre = C._k09_hc_pre,
			post = C._k09_hc_post,
			need_finally = true,
		}, hc)
		hc._hb_ctl_wep_hc_cm = true
		C.log("装上了：HealthComponent.command_master (k09_streak)", "INFO")
		return true
	end

	C._wrap_k09_shield_cm = function(sc)
		if type(sc) ~= "table" or type(sc.command_master) ~= "function" then return false end
		if rawget(sc, "_hb_ctl_wep_sc_cm") then return true end
		local orig_cm = sc.command_master
		sc.command_master = function(self, unit, ctx, cmd, data, a6)
			if cmd ~= "do_damage"
				or not C.on("k09_streak_on", false)
				or not C.on("k09_streak_shield_reset_on", false)
				or C._k09_streak[unit] == nil then
				return orig_cm(self, unit, ctx, cmd, data, a6)
			end
			local ss = type(ctx) == "table" and ctx.state or nil
			local pre_sp = type(ss) == "table" and tonumber(ss.shieldpoints) or nil
			if pre_sp == nil then
				return orig_cm(self, unit, ctx, cmd, data, a6)
			end

			local r1, r2, r3 = orig_cm(self, unit, ctx, cmd, data, a6)

			local post_sp = tonumber(ss.shieldpoints) or pre_sp
			if post_sp < pre_sp - 1e-4 then
				C._k09_streak[unit] = nil
			end
			return r1, r2, r3
		end
		sc._hb_ctl_wep_sc_cm = true
		C.log("装上了：ShieldComponent.command_master (k09_streak_shield)", "INFO")
		return true
	end

	-- ============================================================ K09 E044 满匣首击超伤（射手本机）
	-- 原版依据：firearm_component.lua:78,245-253,285（chambered 战术换弹 cap+1，空匣重装 cap）；
	-- custom_modifiers.lua:6248-6261（last_round_mult 206 在 rounds==0 且 not is_reloading 时生效，同开取较大值不连乘）。
	C._update_k09_first_armed = function(st, cur_rounds, cap)
		local rec = C._k09_first_armed[st]
		if not rec then
			rec = { armed = (cap >= 1 and cur_rounds >= cap), last_rounds = cur_rounds }
			C._k09_first_armed[st] = rec
			return rec
		end
		-- 换弹或补弹使子弹增加且达到满匣（cap 或 chambered cap+1）时重新上膛首发资格
		if cur_rounds > (rec.last_rounds or 0) + 1e-4 and cap >= 1 and cur_rounds >= cap then
			rec.armed = true
		end
		rec.last_rounds = cur_rounds
		return rec
	end

	C._open_k09_first_window = function(wielder, weapon_unit, kind, win_sec)
		local now = C.now_sec()
		C._k09_first_win[weapon_unit] = {
			expire = now + (win_sec or 0.15),
			at = now,
			wielder = wielder,
			kind = kind,
			proj_expire = (kind == "launcher") and (now + 3.0) or nil,
			proj_unit = nil,
			proj_blast_expire = nil,
		}
	end

	C._last_round_active_mult = function(state, owner)
		local lrm = C.num("last_round_mult", 1.0, 1.0, 10.0)
		if lrm <= 1.05 then return 1.0 end
		local inv = C.comp_slave_state(state, "inventory", owner) or C.comp_master_state(state, "inventory", owner)
		local cur_w = type(inv) == "table" and inv.current_weapon or nil
		if not cur_w or not C.unit_alive(cur_w) then return 1.0 end
		local ea = rawget(_G, "EntityAux")
		local is_fa = false
		if type(ea) == "table" and type(ea.has_component) == "function" then
			local ok_h, h = pcall(ea.has_component, cur_w, "firearm")
			is_fa = ok_h and h == true
		end
		local ws = C.comp_master_state(state, "firearm", cur_w) or C.comp_slave_state(state, "firearm", cur_w)
		if (is_fa or type(ws) == "table") and type(ws) == "table" and ws.rounds == 0 and not ws.is_reloading then
			return lrm
		end
		return 1.0
	end

	bus.add("damage", "k09_first_shot", function(state, victim, data, comp)
		local first_mult = C.num("k09_first_shot_mult", 1.0, 1.0, 6.0)
		if first_mult <= 1.0 + 1e-4 then return 1.0 end
		if not victim or not C.is_enemy(victim) then return 1.0 end
		local ok_hw, src_w = C.is_handheld_weapon_damage(state, data, {
			allow_launcher_proj = true,
			allow_melee = false,
			allow_dot = false,
		})
		if not ok_hw or not src_w then return 1.0 end
		local owner = data.owner_unit
		if not C.is_local_master_char(state, owner) then return 1.0 end
		local rec = C._k09_first_win[src_w]
		if type(rec) ~= "table" then return 1.0 end
		local now = C.now_sec()
		local hit_ok = false
		if data.attacker_unit == src_w then
			hit_ok = now <= (rec.expire or 0)
		elseif rec.kind == "launcher" then
			if rec.proj_unit == data.attacker_unit and now <= (rec.proj_blast_expire or 0) then
				hit_ok = true
			elseif rec.proj_unit == nil and now <= (rec.proj_expire or 0) then
				rec.proj_unit = data.attacker_unit
				rec.proj_blast_expire = now + 0.05
				hit_ok = true
			end
		end
		if not hit_ok then return 1.0 end

		-- 与老字段 206（last_round_mult）取较大值不连乘（单发弹匣每发同时是首发和末发）
		local lrm = C._last_round_active_mult(state, owner)
		if lrm > 1.05 then
			if first_mult > lrm then
				return first_mult / lrm
			end
			return 1.0
		end
		return first_mult
	end, function()
		return C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) > 1.0 + 1e-4
	end)

	-- ============================================================ K09 E045 过热超频与电弧满蓄力过载惩罚
	-- 原版依据：beamweapon_component.lua:201 (heat∈[0,1])；arcweapon_component.lua:164,188,197,335-388,426-534
	-- （松手 L197 立刻清 heat=0，本次发射蓄力存主端 shot_heat 与从端 show_hits/shotgun_blast 的 arg.heat）；
	-- hellbomb_component.lua:208-210 (TimpaniWorld.trigger_event "game_hellbomb_count")；
	-- health_component.lua:53-68,137,324-351 (constitution=-100，<=constitution 跳过倒地直接死亡)。
	bus.add("damage", "k09_overheat", function(state, victim, data, comp)
		if not C.on("k09_overheat_on", false) then return 1.0 end
		if not victim or not C.is_enemy(victim) then return 1.0 end
		local ok_hw, atk = C.is_handheld_weapon_damage(state, data, {
			allow_launcher_proj = false,
			allow_melee = false,
			allow_dot = false,
		})
		if not ok_hw or not atk then return 1.0 end
		local max_mult = C.num("k09_overheat_mult", 2.0, 1.2, 3.0)
		if max_mult <= 1.0 + 1e-4 then return 1.0 end

		local ea = rawget(_G, "EntityAux")
		local has_comp = function(name)
			if type(ea) == "table" and type(ea.has_component) == "function" then
				local ok_h, h = pcall(ea.has_component, atk, name)
				if ok_h and h then return true end
			end
			return false
		end

		local bst = C.comp_master_state(state, "beamweapon", atk) or C.comp_slave_state(state, "beamweapon", atk)
		if has_comp("beamweapon") or type(bst) == "table" then
			local h = type(bst) == "table" and tonumber(bst.heat) or 0
			local ratio = C.clamp(h or 0, 0, 1)
			return 1.0 + (max_mult - 1.0) * ratio
		end

		local ast = C.comp_master_state(state, "arcweapon", atk) or C.comp_slave_state(state, "arcweapon", atk)
		if has_comp("arcweapon") or type(ast) == "table" then
			local now = C.now_sec()
			local rec = C._k09_arc_shot_heat[atk]
			local h = nil
			if type(rec) == "table" and now <= (rec.expire or 0) then
				h = rec.heat
			elseif type(ast) == "table" then
				h = tonumber(ast.shot_heat) or tonumber(ast.heat)
			end
			local ratio = C.clamp(h or 0, 0, 1)
			return 1.0 + (max_mult - 1.0) * ratio
		end

		return 1.0
	end, function()
		return C.on("k09_overheat_on", false)
	end)

	C._play_k09_arc_alarm = function(state, weapon_unit, progress)
		local tw = nil
		local wp = type(state) == "table" and state.world_proxy or nil
		if type(wp) == "table" and type(wp.get_timpani_world) == "function" then
			local ok_tw, res = pcall(wp.get_timpani_world, wp)
			if ok_tw then tw = res end
		end
		if not tw then
			local W = rawget(_G, "World")
			local world = type(state) == "table" and state.world or nil
			if not world and type(wp) == "table" and type(wp.get_world) == "function" then
				local ok_w, w = pcall(wp.get_world, wp)
				if ok_w then world = w end
			end
			if world and type(W) == "table" and type(W.timpani_world) == "function" then
				local ok_tw, res = pcall(W.timpani_world, world)
				if ok_tw then tw = res end
			end
		end
		local TW = rawget(_G, "TimpaniWorld")
		if tw and type(TW) == "table" and type(TW.trigger_event) == "function" then
			local ok_e, eid = pcall(TW.trigger_event, tw, "game_hellbomb_count")
			if ok_e and eid and type(TW.set_parameter) == "function" then
				pcall(TW.set_parameter, tw, eid, "t", C.clamp(tonumber(progress) or 0, 0, 1))
			end
			return true
		end
		local U = rawget(_G, "Unit")
		if weapon_unit and type(U) == "table" and type(U.flow_event) == "function" then
			pcall(U.flow_event, weapon_unit, "overheat_warning_critical_start")
			return true
		end
		return false
	end

	C._apply_k09_arc_punish = function(state, wielder, weapon_unit)
		if not wielder or not C.unit_alive(wielder) then return false end
		local punish = tostring(C.p("k09_arc_punish", "instant_kill"))
		local ea = rawget(_G, "EntityAux")
		local U = rawget(_G, "Unit")
		if punish == "self_boom" then
			local cm = rawget(_G, "CustomModifiersMod")
			local pos = nil
			if type(U) == "table" and type(U.world_position) == "function" then
				local ok_p, p = pcall(U.world_position, wielder, 0)
				if ok_p then pos = p end
			end
			if pos and type(cm) == "table" and type(cm.safe_explosion) == "function" then
				pcall(cm.safe_explosion, state, pos, 450, 5.5, nil)
				return true
			end
		end

		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then
			return false
		end
		local hp, max_hp = C.get_hp_numbers(state, wielder)
		local hs = C.health_master_state(state, wielder) or C.health_slave_state(state, wielder)
		max_hp = math.max(1, max_hp or 100)
		local cons = (type(hs) == "table" and tonumber(hs.constitution)) or -100
		local dmg_power
		if punish == "half_hp" then
			-- 精准扣当前最大血量的 50%（绕过护甲/护盾与受击倍率，防止 3× 受击倍率把半血惩罚变成直接暴毙）
			dmg_power = max_hp * 0.5
		else
			-- instant_kill（含 self_boom 无爆炸管理器兜底）：一次性扣穿 constitution 跳过倒地直接电死本人（踩坑 #10 仅打自己一人）
			dmg_power = math.max(9999, (hp or max_hp) - cons + 100)
		end
		pcall(ea.queue_command_master, wielder, "health", "do_damage", {
			power = dmg_power,
			armorignore = true,
			ignore_armor = true,
			ignore_shields = true,
			ignore_authoritative = true,
			angle_incidence = 0,
			angle_hit = 0,
			owner_unit = nil,
			attacker_unit = weapon_unit,
			_hb_internal = true,
		})
		return true
	end

	bus.hud_add("k09_arc_overload", 310, function(state, now)
		if not C.on("k09_overheat_on", false) or not C.on("k09_arc_overload_on", true) then return nil end
		if next(C._k09_arc_overload) == nil then return nil end
		local col_fn = rawget(_G, "Color")
		local col = type(col_fn) == "function" and col_fn(255, 255, 45, 45) or { 255, 255, 45, 45 }
		local lines = {}
		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_local_master_char(state, u) then
				local inv = C.comp_slave_state(state, "inventory", u) or C.comp_master_state(state, "inventory", u)
				local cur_w = type(inv) == "table" and inv.current_weapon or nil
				local rec = cur_w and C._k09_arc_overload[cur_w] or nil
				if type(rec) == "table" and not rec.triggered and (rec.hold or 0) > 0 then
					local rem = math.max(0, (rec.grace or 1.2) - rec.hold)
					lines[#lines + 1] = { string.format("电弧过载警告！%.1fs", rem), col }
				end
			end
		end
		return #lines > 0 and lines or nil
	end)

	-- ============================================================ K09 E046 距离伤害曲线（全端一致）
	bus.add("damage", "k09_dist_curve", function(state, victim, data, comp)
		local near_m = C.num("k09_near_mult", 1.0, 0.5, 3.0)
		local far_m = C.num("k09_far_mult", 1.0, 0.25, 3.0)
		if math.abs(near_m - 1.0) <= 1e-4 and math.abs(far_m - 1.0) <= 1e-4 then
			return 1.0
		end
		if not victim or not C.is_enemy(victim) then return 1.0 end
		-- 仅潜兵手持武器（含发射器抛射物、手雷、近战；排除战备/炮台/载具/无人机/地雷/DOT），距离一律取射手到受害者水平距离
		local ok_hw = C.is_handheld_weapon_damage(state, data, {
			allow_launcher_proj = true,
			allow_grenade = true,
			allow_melee = true,
			allow_dot = false,
		})
		if not ok_hw then return 1.0 end
		local owner = data.owner_unit
		local U = rawget(_G, "Unit")
		if not owner or type(U) ~= "table" or type(U.world_position) ~= "function" then
			return 1.0
		end
		local ok1, p1 = pcall(U.world_position, owner, 0)
		local ok2, p2 = pcall(U.world_position, victim, 0)
		if not (ok1 and ok2 and p1 and p2) then return 1.0 end
		local dx = (p1.x or 0) - (p2.x or 0)
		local dy = (p1.y or 0) - (p2.y or 0)
		local dist = math.sqrt(dx * dx + dy * dy)
		local near_d = C.num("k09_near_dist", 5, 3, 10)
		local far_d = C.num("k09_far_dist", 20, 12, 30)
		if dist <= near_d then
			return near_m
		elseif dist >= far_d then
			return far_m
		end
		return 1.0
	end, function()
		local near_m = C.num("k09_near_mult", 1.0, 0.5, 3.0)
		local far_m = C.num("k09_far_mult", 1.0, 0.25, 3.0)
		return math.abs(near_m - 1.0) > 1e-4 or math.abs(far_m - 1.0) > 1e-4
	end)

	-- ============================================================ K09 E047 专注火力（射手本机，Health + Shield 双通叠层）
	bus.add("damage", "k09_focus_fire", function(state, victim, data, comp)
		if not C.on("k09_focus_on", false) then return 1.0 end
		if not victim or not C.is_enemy(victim) or not C.unit_alive(victim) then return 1.0 end
		local ok_hw = C.is_handheld_weapon_damage(state, data, {
			allow_launcher_proj = true,
			allow_melee = true,
			allow_dot = false,
		})
		if not ok_hw then return 1.0 end
		local owner = data.owner_unit
		if not C.is_local_master_char(state, owner) then return 1.0 end

		local now = C.now_sec()
		local step = C.num("k09_focus_step", 0.15, 0.05, 0.30)
		local cap = C.num("k09_focus_cap", 3.0, 1.5, 5.0)
		local timeout = C.num("k09_focus_timeout", 2.0, 1.0, 5.0)
		local rec = C._k09_focus[owner]

		if type(rec) ~= "table"
			or rec.target ~= victim
			or not C.unit_alive(rec.target)
			or (now - (rec.last_hit or 0)) > timeout then
			C._k09_focus[owner] = {
				target = victim,
				stacks = 0,
				last_hit = now,
				last_stack_at = now,
			}
			return 1.0
		end

		rec.last_hit = now
		-- 每 0.25 秒最多叠 1 层（防激光/喷火/霰弹/同帧破盾溢出瞬满）
		if (now - (rec.last_stack_at or 0)) >= 0.25 - 1e-6 then
			rec.stacks = (rec.stacks or 0) + 1
			rec.last_stack_at = now
		end
		return math.min(cap, 1.0 + (rec.stacks or 0) * step)
	end, function()
		return C.on("k09_focus_on", false)
	end)

	-- ============================================================ 武器组件挂钩（Firearm / Launcher / Beam / Flame / Arc）
	C._wrap_firearm_component = function(fc)
		if type(fc) ~= "table" then return false end
		if type(fc.command_master) == "function" and not rawget(fc, "_hb_ctl_wep_fc_cm") then
			local orig_cm = fc.command_master
			fc.command_master = function(self, unit, ctx, cmd, arg, ...)
				local now = C.now_sec()
				if (cmd == "firing_single" and not arg) or cmd == "firing_auto" then
					if C.num("k08_jam_chance", 0.0, 0.0, 15.0) > 0 and C.is_weapon_jammed(unit, now) then
						if cmd == "firing_single" then
							local U = rawget(_G, "Unit")
							if type(U) == "table" and type(U.flow_event) == "function" then
								pcall(U.flow_event, unit, "fire_empty")
							end
							return
						else
							arg = false
						end
					end
				end
				return orig_cm(self, unit, ctx, cmd, arg, ...)
			end
			fc._hb_ctl_wep_fc_cm = true
			C.log("装上了：FirearmComponent.command_master (k08_jam)", "INFO")
		end

		if type(fc.update_masters) == "function" and not rawget(fc, "_hb_ctl_wep_fc_um") then
			local orig_um = fc.update_masters
			fc.update_masters = function(self, entities, dt, ...)
				local bipod_on = C.on("k08_bipod_on", false)
				local recoil_on = C.num("k08_recoil_force", 0, 0, 20) > 0
				local jam_on = C.num("k08_jam_chance", 0.0, 0.0, 15.0) > 0
				local streak_on = C.on("k09_streak_on", false)
				local first_on = C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) > 1.0 + 1e-4
				if not (bipod_on or recoil_on or jam_on or streak_on or first_on) then
					return orig_um(self, entities, dt, ...)
				end
				local state = C.current_game_state()
				local now = C.now_sec()
				local bipod_scale = bipod_on and (1.0 - C.num("k08_bipod_spread", 0.70, 0.30, 0.90)) or 1.0
				local bipod_rel = bipod_on and C.num("k08_bipod_reload", 2.0, 1.0, 2.5) or 1.0
				local items = {}
				local pre = nil

				if type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							-- E042 卡壳期间强清开火标志
							local jammed = jam_on and C.is_weapon_jammed(u, now) or false
							if jammed then
								st.firing_auto = false
								st.firing_single = false
								local sst = C.comp_slave_state(state, "firearm", u)
								if type(sst) == "table" then
									sst.firing_auto = false
									sst.firing_single = false
								end
							end

							local ov = nil
							local resync_pend = nil
							-- E039 站定架枪：散布收束（需瞄准，且避开当帧 reload 重载）+ 换弹加速（仅需站定）
							if bipod_on then
								local brec = C._get_bipod_rec(state, u)
								if brec then
									if brec.aiming and bipod_scale < 1.0 - 1e-4 then
										if resync_pend == nil then resync_pend = C._weapon_resync_pending(self, "m", u) end
										if not resync_pend then
											ov = ov or {}
											if type(st.spread) == "number" then ov.spread = st.spread * bipod_scale end
											if type(st.spread_min) == "number" then ov.spread_min = st.spread_min * bipod_scale end
											if type(st.spread_max) == "number" then ov.spread_max = st.spread_max * bipod_scale end
										end
									end
									if bipod_rel > 1.0 + 1e-4 and type(st.reload_time) == "number" and st.reload_time > 0 and type(dt) == "number" and dt > 0 then
										local new_rt = math.max(0, st.reload_time - (bipod_rel - 1.0) * dt)
										if type(self.set_protected) == "function" then
											pcall(self.set_protected, self, st, "reload_time", new_rt)
										else
											st.reload_time = new_rt
										end
									end
								end
							end

							-- E043 连杀加速：主端临时缩 round_delay
							if streak_on and type(st.round_delay) == "number" and st.round_delay > 0 then
								local rof = C._get_k09_rof_mult(state, u)
								if rof > 1.0 + 1e-4 then
									if resync_pend == nil then resync_pend = C._weapon_resync_pending(self, "m", u) end
									if not resync_pend then
										ov = ov or {}
										ov.round_delay = st.round_delay / rof
									end
								end
							end

							if ov and next(ov) ~= nil then
								items[#items + 1] = { tbl = st, overrides = ov }
							end

							-- E044 首发资格跟踪（即使本帧不开火也要刷新换弹补满）
							local f_armed_rec, f_wielder, f_pre_opened, f_prev_win = nil, nil, false, nil
							if first_on then
								local w = C.weapon_wielder(u)
								if w and C.is_local_master_char(state, w) then
									f_wielder = w
									local cap = tonumber(st.magazine_capacity) or 0
									local cur_r = tonumber(st.rounds) or 0
									f_armed_rec = C._update_k09_first_armed(st, cur_r, cap)
								end
							end

							-- E040 / E042 / E044 记录开火前状态
							if (recoil_on or jam_on or f_armed_rec) and not jammed then
								local cur_r = tonumber(st.rounds) or 0
								local will_fire = (st.firing_auto == true or st.firing_single == true)
									and cur_r > 0
									and ((tonumber(st.fire_timer) or 0) - (tonumber(dt) or 0)) < 0
								-- 若本帧即将打出满匣首击，先预开窗口以兼容同步直伤回调，若调用后未扣弹再回滚
								if f_armed_rec and f_armed_rec.armed and will_fire and cur_r >= (tonumber(st.magazine_capacity) or 0) then
									f_prev_win = C._k09_first_win[u]
									C._open_k09_first_window(f_wielder, u, "firearm", 0.15)
									f_pre_opened = true
								end
								pre = pre or {}
								pre[u] = {
									st = st,
									rounds = cur_r,
									will_fire = will_fire,
									f_armed = f_armed_rec,
									f_wielder = f_wielder,
									f_pre_opened = f_pre_opened,
									f_prev_win = f_prev_win,
								}
							end
						end
					end
				end

				local ok, r1, r2, r3
				if #items > 0 then
					ok, r1, r2, r3 = pcall(C.with_multi_overrides, items, orig_um, self, entities, dt, ...)
				else
					ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
				end

				if ok and pre then
					for u, info in pairs(pre) do
						local st = info.st
						local post_rounds = tonumber(st.rounds) or 0
						local diff = info.rounds - post_rounds
						local shots = (diff > 0) and diff or (info.will_fire and 1 or 0)
						if info.f_armed then
							local cap = tonumber(st.magazine_capacity) or 0
							if shots > 0 then
								if info.f_armed.armed and cap >= 1 and info.rounds >= cap then
									info.f_armed.armed = false
									if not info.f_pre_opened then
										C._open_k09_first_window(info.f_wielder, u, "firearm", 0.15)
									end
								end
							elseif info.f_pre_opened then
								C._k09_first_win[u] = info.f_prev_win
							end
							info.f_armed.last_rounds = post_rounds
							if post_rounds > info.rounds + 1e-4 and cap >= 1 and post_rounds >= cap then
								info.f_armed.armed = true
							end
						end
						if shots > 0 then
							if recoil_on then
								pcall(C.apply_k08_recoil, state, u, st, false, shots, "firearm")
							end
							if jam_on then
								pcall(C._maybe_roll_jam, state, u, "firearm", st, shots)
							end
						end
					end
				end

				if not ok then
					error(r1, 0)
				end
				return r1, r2, r3
			end
			fc._hb_ctl_wep_fc_um = true
			C.log("装上了：FirearmComponent.update_masters (k08/k09)", "INFO")
		end

		if type(fc.update_slaves) == "function" and not rawget(fc, "_hb_ctl_wep_fc_us") then
			local orig_us = fc.update_slaves
			fc.update_slaves = function(self, entities, dt, ...)
				local bipod_on = C.on("k08_bipod_on", false)
				local streak_on = C.on("k09_streak_on", false)
				if (not bipod_on and not streak_on) or type(entities) ~= "table" then
					return orig_us(self, entities, dt, ...)
				end
				local state = C.current_game_state()
				local scale = bipod_on and (1.0 - C.num("k08_bipod_spread", 0.70, 0.30, 0.90)) or 1.0
				local items = {}
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local ov = nil
						local resync_pend = nil
						if bipod_on and scale < 1.0 - 1e-4 then
							local brec = C._get_bipod_rec(state, u)
							if brec and brec.aiming then
								resync_pend = C._weapon_resync_pending(self, "s", u)
								if not resync_pend then
									ov = ov or {}
									if type(st.spread) == "number" then ov.spread = st.spread * scale end
									if type(st.spread_min) == "number" then ov.spread_min = st.spread_min * scale end
									if type(st.spread_max) == "number" then ov.spread_max = st.spread_max * scale end
								end
							end
						end
						if streak_on and type(st.round_delay) == "number" and st.round_delay > 0 then
							local rof = C._get_k09_rof_mult(state, u)
							if rof > 1.0 + 1e-4 then
								if resync_pend == nil then resync_pend = C._weapon_resync_pending(self, "s", u) end
								if not resync_pend then
									ov = ov or {}
									ov.round_delay = st.round_delay / rof
								end
							end
						end
						if ov and next(ov) ~= nil then
							items[#items + 1] = { tbl = st, overrides = ov }
						end
					end
				end
				if #items > 0 then
					return C.with_multi_overrides(items, orig_us, self, entities, dt, ...)
				end
				return orig_us(self, entities, dt, ...)
			end
			fc._hb_ctl_wep_fc_us = true
			C.log("装上了：FirearmComponent.update_slaves (k08_bipod/k09_streak)", "INFO")
		end
		return true
	end

	C._wrap_launcher_component = function(lc)
		if type(lc) ~= "table" then return false end
		if type(lc.command_master) == "function" and not rawget(lc, "_hb_ctl_wep_lc_cm") then
			local orig_cm = lc.command_master
			lc.command_master = function(self, unit, ctx, cmd, arg, ...)
				local now = C.now_sec()
				if cmd == "firing_single" or cmd == "firing_auto" then
					if C.num("k08_jam_chance", 0.0, 0.0, 15.0) > 0 and C.is_weapon_jammed(unit, now) then
						if cmd == "firing_single" then
							local U = rawget(_G, "Unit")
							if type(U) == "table" and type(U.flow_event) == "function" then
								pcall(U.flow_event, unit, "fire_empty")
							end
							return
						else
							arg = false
						end
					end
				end
				return orig_cm(self, unit, ctx, cmd, arg, ...)
			end
			lc._hb_ctl_wep_lc_cm = true
			C.log("装上了：LauncherComponent.command_master (k08_jam)", "INFO")
		end

		if type(lc.do_fire) == "function" and not rawget(lc, "_hb_ctl_wep_lc_df") then
			local orig_df = lc.do_fire
			lc.do_fire = function(self, unit, st, ...)
				local state = C.current_game_state()
				local now = C.now_sec()
				local jam_on = C.num("k08_jam_chance", 0.0, 0.0, 15.0) > 0
				if jam_on and C.is_weapon_jammed(unit, now) then
					if type(st) == "table" then
						st.firing_auto = false
						st.firing_single = false
						st.charging_shot = false
						st.burst_timer = nil
					end
					return
				end
				local first_on = C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) > 1.0 + 1e-4
				local f_armed, f_wielder, pre_r = nil, nil, 0
				if first_on and type(st) == "table" then
					local w = C.weapon_wielder(unit)
					if w and C.is_local_master_char(state, w) then
						f_wielder = w
						pre_r = tonumber(st.rounds) or 0
						f_armed = C._update_k09_first_armed(st, pre_r, tonumber(st.magazine_capacity) or 0)
					end
				end
				local ok, r1, r2, r3 = pcall(orig_df, self, unit, st, ...)
				if ok then
					if f_armed and type(st) == "table" then
						local cap = tonumber(st.magazine_capacity) or 0
						if f_armed.armed and cap >= 1 and pre_r >= cap then
							f_armed.armed = false
							C._open_k09_first_window(f_wielder, unit, "launcher", 0.15)
						end
						f_armed.last_rounds = tonumber(st.rounds) or 0
					end
					if C.num("k08_recoil_force", 0, 0, 20) > 0 then
						pcall(C.apply_k08_recoil, state, unit, st, false, 1, "launcher")
					end
					if jam_on then
						pcall(C._maybe_roll_jam, state, unit, "launcher", st, 1)
					end
				end
				if not ok then
					error(r1, 0)
				end
				return r1, r2, r3
			end
			lc._hb_ctl_wep_lc_df = true
			C.log("装上了：LauncherComponent.do_fire (k08/k09)", "INFO")
		end

		if type(lc.update_masters) == "function" and not rawget(lc, "_hb_ctl_wep_lc_um") then
			local orig_um = lc.update_masters
			lc.update_masters = function(self, entities, dt, ...)
				local state = C.current_game_state()
				local now = C.now_sec()
				local bipod_on = C.on("k08_bipod_on", false)
				local bipod_scale = bipod_on and (1.0 - C.num("k08_bipod_spread", 0.70, 0.30, 0.90)) or 1.0
				local bipod_rel = bipod_on and C.num("k08_bipod_reload", 2.0, 1.0, 2.5) or 1.0
				local jam_on = C.num("k08_jam_chance", 0.0, 0.0, 15.0) > 0
				local streak_on = C.on("k09_streak_on", false)
				local first_on = C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) > 1.0 + 1e-4
				local items = {}

				if type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							if jam_on and C.is_weapon_jammed(u, now) then
								st.firing_auto = false
								st.firing_single = false
								st.charging_shot = false
								st.burst_timer = nil
							end
							if first_on then
								local w = C.weapon_wielder(u)
								if w and C.is_local_master_char(state, w) then
									C._update_k09_first_armed(st, tonumber(st.rounds) or 0, tonumber(st.magazine_capacity) or 0)
								end
							end
							local ov = nil
							local resync_pend = nil
							if bipod_on then
								local brec = C._get_bipod_rec(state, u)
								if brec then
									if brec.aiming and bipod_scale < 1.0 - 1e-4 and type(st.spread) == "number" then
										resync_pend = C._weapon_resync_pending(self, "m", u)
										if not resync_pend then
											ov = ov or {}
											ov.spread = st.spread * bipod_scale
										end
									end
									if bipod_rel > 1.0 + 1e-4 and type(st.reload_time) == "number" and st.reload_time > 0 and type(dt) == "number" and dt > 0 then
										st.reload_time = math.max(0, st.reload_time - (bipod_rel - 1.0) * dt)
									end
								end
							end
							if streak_on then
								local rof = C._get_k09_rof_mult(state, u)
								if rof > 1.0 + 1e-4 then
									if resync_pend == nil then resync_pend = C._weapon_resync_pending(self, "m", u) end
									if not resync_pend then
										if type(st.round_delay) == "number" and st.round_delay > 0 then
											ov = ov or {}
											ov.round_delay = st.round_delay / rof
										end
										if type(st.burst_round_delay) == "number" and st.burst_round_delay > 0 then
											ov = ov or {}
											ov.burst_round_delay = st.burst_round_delay / rof
										end
									end
									-- 蓄力发射器（fire_on_release）：蓄力期间同步加快蓄力进度
									if st.charging_shot == true and type(st.shot_charge_timer) == "number" and type(st.max_charge_time) == "number" and type(dt) == "number" and dt > 0 then
										st.shot_charge_timer = math.min(st.max_charge_time, st.shot_charge_timer + (rof - 1.0) * dt)
									end
								end
							end
							if ov and next(ov) ~= nil then
								items[#items + 1] = { tbl = st, overrides = ov }
							end
						end
					end
				end

				if #items > 0 then
					return C.with_multi_overrides(items, orig_um, self, entities, dt, ...)
				end
				return orig_um(self, entities, dt, ...)
			end
			lc._hb_ctl_wep_lc_um = true
			C.log("装上了：LauncherComponent.update_masters (k08/k09)", "INFO")
		end

		if type(lc.update_slaves) == "function" and not rawget(lc, "_hb_ctl_wep_lc_us") then
			local orig_us = lc.update_slaves
			lc.update_slaves = function(self, entities, dt, ...)
				if not C.on("k09_streak_on", false) or type(entities) ~= "table" then
					return orig_us(self, entities, dt, ...)
				end
				local state = C.current_game_state()
				local items = {}
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and type(st.round_delay) == "number" and st.round_delay > 0 then
						local rof = C._get_k09_rof_mult(state, u)
						if rof > 1.0 + 1e-4 and not C._weapon_resync_pending(self, "s", u) then
							items[#items + 1] = { tbl = st, overrides = { round_delay = st.round_delay / rof } }
						end
					end
				end
				if #items > 0 then
					return C.with_multi_overrides(items, orig_us, self, entities, dt, ...)
				end
				return orig_us(self, entities, dt, ...)
			end
			lc._hb_ctl_wep_lc_us = true
			C.log("装上了：LauncherComponent.update_slaves (k09_streak)", "INFO")
		end
		return true
	end

	C._wrap_beam_recoil = function(bc)
		if type(bc) ~= "table" then return false end
		if type(bc.update_masters) == "function" and not rawget(bc, "_hb_ctl_wep_bc_um") then
			local orig_um = bc.update_masters
			bc.update_masters = function(self, entities, dt, ...)
				local recoil_on = C.num("k08_recoil_force", 0, 0, 20) > 0
				local streak_on = C.on("k09_streak_on", false)
				local first_on = C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) > 1.0 + 1e-4
				if not (recoil_on or streak_on or first_on) then
					return orig_um(self, entities, dt, ...)
				end
				local state = C.current_game_state()
				local firing = nil
				local items = {}
				if type(entities) == "table" then
					local dtv = tonumber(dt) or 0
					local now = C.now_sec()
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							local is_firing = (st.firing_auto == true or st.firing_single == true)
								and not st.overheated and (tonumber(st.disabled_timer) or 0) - dtv <= 0
							if recoil_on and is_firing then
								local is_cont = (st.continous == true) or ((tonumber(st.round_delay) or 0) <= 0)
								local fire_now = is_cont or ((tonumber(st.fire_timer) or 0) - dtv < 0)
								if fire_now then
									firing = firing or {}
									firing[#firing + 1] = { u = u, st = st, cont = is_cont }
								end
							end
							-- E044 激光冷管起射（heat <= 0.02 起射后 0.3 秒内算首击）
							if first_on then
								local w = C.weapon_wielder(u)
								if w and C.is_local_master_char(state, w) then
									local prev = C._k09_beam_prev_fire[u]
									local was_f = type(prev) == "table" and prev.firing == true
									if is_firing and not was_f and (tonumber(st.heat) or 0) <= 0.02 + 1e-6 then
										C._open_k09_first_window(w, u, "beam", 0.30)
									end
									C._k09_beam_prev_fire[u] = { firing = is_firing, at = now }
								end
							end
							-- E043 激光连杀加速：脉冲激光缩 round_delay，持续激光降热（heat_increase / rof）
							if streak_on then
								local rof = C._get_k09_rof_mult(state, u)
								if rof > 1.0 + 1e-4 and not C._weapon_resync_pending(self, "m", u) then
									local ov = {}
									if not st.continous and type(st.round_delay) == "number" and st.round_delay > 0 then
										ov.round_delay = st.round_delay / rof
									elseif type(st.heat_increase) == "number" and st.heat_increase > 0 then
										ov.heat_increase = st.heat_increase / rof
									end
									if next(ov) ~= nil then
										items[#items + 1] = { tbl = st, overrides = ov }
									end
								end
							end
						end
					end
				end
				local ok, r1, r2, r3
				if #items > 0 then
					ok, r1, r2, r3 = pcall(C.with_multi_overrides, items, orig_um, self, entities, dt, ...)
				else
					ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
				end
				if ok and firing then
					for i = 1, #firing do
						local f = firing[i]
						pcall(C.apply_k08_recoil, state, f.u, f.st, f.cont, f.cont and dt or 1, "beam")
					end
				end
				if not ok then error(r1, 0) end
				return r1, r2, r3
			end
			bc._hb_ctl_wep_bc_um = true
			C.log("装上了：BeamweaponComponent.update_masters (k08/k09)", "INFO")
		end
		if type(bc.update_slaves) == "function" and not rawget(bc, "_hb_ctl_wep_bc_us") then
			local orig_us = bc.update_slaves
			bc.update_slaves = function(self, entities, dt, ...)
				if not C.on("k09_streak_on", false) or type(entities) ~= "table" then
					return orig_us(self, entities, dt, ...)
				end
				local state = C.current_game_state()
				local items = {}
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and not st.continous and type(st.round_delay) == "number" and st.round_delay > 0 then
						local rof = C._get_k09_rof_mult(state, u)
						if rof > 1.0 + 1e-4 and not C._weapon_resync_pending(self, "s", u) then
							items[#items + 1] = { tbl = st, overrides = { round_delay = st.round_delay / rof } }
						end
					end
				end
				if #items > 0 then
					return C.with_multi_overrides(items, orig_us, self, entities, dt, ...)
				end
				return orig_us(self, entities, dt, ...)
			end
			bc._hb_ctl_wep_bc_us = true
			C.log("装上了：BeamweaponComponent.update_slaves (k09_streak)", "INFO")
		end
		return true
	end

	C._wrap_flame_recoil = function(flc)
		if type(flc) ~= "table" or type(flc.update_masters) ~= "function" then return false end
		if rawget(flc, "_hb_ctl_wep_flc_um") then return true end
		local orig_um = flc.update_masters
		flc.update_masters = function(self, entities, dt, a1)
			local recoil_on = C.num("k08_recoil_force", 0, 0, 20) > 0
			local first_on = C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) > 1.0 + 1e-4
			if not (recoil_on or first_on) then
				return orig_um(self, entities, dt, a1)
			end
			local state = C.current_game_state()
			local firing = nil
			local f_track = nil
			if type(entities) == "table" then
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local is_f = (st.firing_auto == true or st.firing_single == true) and (tonumber(st.rounds) or 0) > 0
						if recoil_on and is_f then
							firing = firing or {}
							firing[#firing + 1] = { u = u, st = st }
						end
						if first_on then
							local w = C.weapon_wielder(u)
							if w and C.is_local_master_char(state, w) then
								local cap = tonumber(st.magazine_capacity) or 0
								local cur_r = tonumber(st.rounds) or 0
								local arec = C._update_k09_first_armed(st, cur_r, cap)
								f_track = f_track or {}
								f_track[#f_track + 1] = { u = u, st = st, w = w, arec = arec, pre_r = cur_r, cap = cap, is_f = is_f }
							end
						end
					end
				end
			end
			local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, a1)
			if ok then
				if firing then
					for i = 1, #firing do
						pcall(C.apply_k08_recoil, state, firing[i].u, firing[i].st, true, dt, "flame")
					end
				end
				if f_track then
					for i = 1, #f_track do
						local t = f_track[i]
						local post_r = tonumber(t.st.rounds) or 0
						if (post_r < t.pre_r - 1e-6 or t.is_f) and t.arec.armed and t.cap >= 1 and t.pre_r >= t.cap - 1e-4 then
							t.arec.armed = false
							C._open_k09_first_window(t.w, t.u, "flame", 0.30)
						end
						t.arec.last_rounds = post_r
						if post_r > t.pre_r + 1e-4 and t.cap >= 1 and post_r >= t.cap - 1e-4 then
							t.arec.armed = true
						end
					end
				end
			end
			if not ok then error(r1, 0) end
			return r1, r2, r3
		end
		flc._hb_ctl_wep_flc_um = true
		C.log("装上了：FlameweaponComponent.update_masters (k08/k09)", "INFO")
		return true
	end

	C._wrap_arc_recoil = function(ac)
		if type(ac) ~= "table" then return false end
		if type(ac.command_slave) == "function" and not rawget(ac, "_hb_ctl_wep_ac_cs") then
			local orig_cs = ac.command_slave
			ac.command_slave = function(self, unit, ctx, cmd, arg, ...)
				-- 原版 arcweapon_component.lua:197 松手立刻清 heat=0，必须在此处缓存本次发射蓄力 arg.heat
				if (cmd == "show_hits" or cmd == "shotgun_blast") and type(arg) == "table" and type(arg.heat) == "number" then
					C._k09_arc_shot_heat[unit] = {
						heat = C.clamp(arg.heat, 0, 1),
						expire = C.now_sec() + 0.5,
					}
				end
				return orig_cs(self, unit, ctx, cmd, arg, ...)
			end
			ac._hb_ctl_wep_ac_cs = true
			C.log("装上了：ArcweaponComponent.command_slave (k09_overheat)", "INFO")
		end
		if type(ac.update_masters) == "function" and not rawget(ac, "_hb_ctl_wep_ac_um") then
			local orig_um = ac.update_masters
			ac.update_masters = function(self, entities, dt, ...)
				local recoil_on = C.num("k08_recoil_force", 0, 0, 20) > 0
				local streak_on = C.on("k09_streak_on", false)
				local oc_on = C.on("k09_overheat_on", false)
				if not (recoil_on or streak_on or oc_on) then
					return orig_um(self, entities, dt, ...)
				end
				local state = C.current_game_state()
				local overload_on = oc_on and C.on("k09_arc_overload_on", true)
				local firing = nil
				local items = {}
				local dtv = (type(dt) == "number" and dt > 0) and dt or 0

				if type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							if st.was_charging == true and not st.charging then
								local h = math.max((tonumber(st.heat) or 0) - (tonumber(st.heat_dissipation_per_second) or 0) * dtv, 0)
								if h >= (tonumber(st.min_heat_to_fire) or 0) then
									if oc_on then
										C._k09_arc_shot_heat[u] = { heat = C.clamp(h, 0, 1), expire = C.now_sec() + 0.5 }
									end
									if recoil_on then
										firing = firing or {}
										firing[#firing + 1] = { u = u, st = st, scale = math.max(0.4, h) }
									end
								end
							end
							-- E043 连杀加速：电弧仅主端算蓄力，临时乘 heat_per_second
							if streak_on and type(st.heat_per_second) == "number" and st.heat_per_second > 0 then
								local rof = C._get_k09_rof_mult(state, u)
								if rof > 1.0 + 1e-4 and not C._weapon_resync_pending(self, "m", u) then
									items[#items + 1] = { tbl = st, overrides = { heat_per_second = st.heat_per_second * rof } }
								end
							end
						end
					end
				end

				local ok, r1, r2, r3
				if #items > 0 then
					ok, r1, r2, r3 = pcall(C.with_multi_overrides, items, orig_um, self, entities, dt, ...)
				else
					ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
				end

				if ok then
					if firing then
						for i = 1, #firing do
							pcall(C.apply_k08_recoil, state, firing[i].u, firing[i].st, false, firing[i].scale, "arc")
						end
					end
					-- E045 电弧满蓄力过载惩罚（仅本机主端持枪潜兵，松手/切枪/倒地立刻清零，超宽限只罚本人一次）
					if overload_on and type(entities) == "table" then
						local now = C.now_sec()
						local grace = C.num("k09_arc_grace", 1.2, 0.5, 3.0)
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" then
								local wielder = C.weapon_wielder(u)
								local valid = wielder ~= nil
									and C.is_local_master_char(state, wielder)
									and not C.is_unit_dead(state, wielder)
									and not C.is_unit_downed(state, wielder)
									and not C.is_unit_seated(state, wielder)
								if valid then
									local inv = C.comp_slave_state(state, "inventory", wielder) or C.comp_master_state(state, "inventory", wielder)
									if type(inv) == "table" and inv.current_weapon ~= nil and inv.current_weapon ~= u then
										valid = false
									end
								end
								local full_hold = valid and st.charging == true and (tonumber(st.heat) or 0) >= 1.0 - 1e-4
								if not full_hold then
									C._k09_arc_overload[u] = nil
								else
									local rec = C._k09_arc_overload[u]
									if type(rec) ~= "table" then
										rec = { hold = 0, triggered = false, beep_at = -99, wielder = wielder, grace = grace, updated_at = now }
										C._k09_arc_overload[u] = rec
									end
									rec.grace = grace
									rec.wielder = wielder
									rec.updated_at = now
									if not rec.triggered then
										rec.hold = (rec.hold or 0) + dtv
										if (now - (rec.beep_at or -99)) >= 0.35 then
											rec.beep_at = now
											pcall(C._play_k09_arc_alarm, state, u, rec.hold / math.max(0.1, grace))
										end
										if rec.hold >= grace - 1e-6 then
											rec.triggered = true
											-- 强制断蓄力并清零热量，防扣半血后下一帧继续触发或自动放炮
											st.charging = false
											st.was_charging = false
											st.heat = 0
											pcall(C._apply_k09_arc_punish, state, wielder, u)
										end
									end
								end
							end
						end
					elseif next(C._k09_arc_overload) ~= nil then
						C._k09_arc_overload = {}
					end
				end

				if not ok then error(r1, 0) end
				return r1, r2, r3
			end
			ac._hb_ctl_wep_ac_um = true
			C.log("装上了：ArcweaponComponent.update_masters (k08/k09)", "INFO")
		end
		return true
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_weapon_hooks = function()
		local wp = rawget(_G, "WeaponParamsMod")
		if type(wp) == "table" and type(wp.hook_all) == "function" then
			pcall(wp.hook_all)
		end
		C._wrap_vamp_calc(rawget(_G, "HealthComponent"), "_hb_ctl_wep_hc_calc", "health", "HealthComponent.calculate_damage (k07_vamp)")
		C._wrap_vamp_calc(rawget(_G, "ShieldComponent"), "_hb_ctl_wep_sc_calc", "shield", "ShieldComponent.calculate_damage (k07_vamp)")
		C._wrap_k09_health_cm(rawget(_G, "HealthComponent"))
		C._wrap_k09_shield_cm(rawget(_G, "ShieldComponent"))
		C._wrap_k09_stategame(rawget(_G, "StateGame"))
		C._wrap_cc_trigger_weld(rawget(_G, "CharacterComponent"))
		C._wrap_firearm_component(rawget(_G, "FirearmComponent"))
		C._wrap_launcher_component(rawget(_G, "LauncherComponent"))
		C._wrap_beam_recoil(rawget(_G, "BeamweaponComponent"))
		C._wrap_flame_recoil(rawget(_G, "FlameweaponComponent"))
		C._wrap_arc_recoil(rawget(_G, "ArcweaponComponent"))
	end

	C.reset_weapon = function(in_exit)
		C._wep_layer_acc = 0.5
		C._k07_vamp_cd = {}
		C._bipod_state = {}
		C._recoil_last_imp = {}
		C._weld = {}
		C._jam_until = {}
		C._jam_prev_reload = {}
		C._k09_streak = {}
		C._k09_streak_kills = {}
		C._k09_first_win = {}
		C._k09_first_armed = setmetatable({}, { __mode = "k" })
		C._k09_beam_prev_fire = {}
		C._k09_arc_shot_heat = {}
		C._k09_arc_overload = {}
		C._k09_focus = {}
		pcall(C.sync_weapon_layer)
	end

	C.tick_weapon = function(state, dt)
		if not C._hooks_due or C._hooks_due("weapon", dt) then
			C.install_weapon_hooks()
		end
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		local now = C.now_sec()
		C._wep_layer_acc = (C._wep_layer_acc or 0) + dtv
		if C._wep_layer_acc >= 0.5 then
			C._wep_layer_acc = C._wep_layer_acc - 0.5
			if C._wep_layer_acc >= 0.5 then C._wep_layer_acc = 0 end
			pcall(C.sync_weapon_layer)
		end
		pcall(C._step_k08_bipod, state, dtv)
		-- 卡壳换弹排障检测与保底清理（开关归零 / 枪单位没了 / 持枪人死了 / 排障倒计时结束）
		local jam_prob = C.num("k08_jam_chance", 0.0, 0.0, 15.0)
		if jam_prob <= 0 then
			if next(C._jam_until) ~= nil then C._jam_until = {} end
			if next(C._jam_prev_reload) ~= nil then C._jam_prev_reload = {} end
		else
			pcall(C._step_k08_jam_reload, state, nil, now)
			if next(C._jam_until) ~= nil then
				for u, rec in pairs(C._jam_until) do
					local wielder_gone = rec.wielder ~= nil and (not C.unit_alive(rec.wielder) or C.is_unit_dead(state, rec.wielder))
					if not C.unit_alive(u) or wielder_gone or (not rec.wait_reload and now >= (rec.expire or 0)) then
						C._jam_until[u] = nil
					end
				end
			end
			if next(C._jam_prev_reload) ~= nil then
				for u in pairs(C._jam_prev_reload) do
					if not C.unit_alive(u) or C.is_unit_dead(state, u) then
						C._jam_prev_reload[u] = nil
					end
				end
			end
		end
		-- K09 连杀状态清理（开关关闭 / 潜兵死亡或倒地 / 过期去重表）
		if next(C._k09_streak) ~= nil then
			if not C.on("k09_streak_on", false) then
				C._k09_streak = {}
			else
				local max_n = math.floor(C.num("k09_streak_max", 8, 3, 12) + 0.5)
				for u, rec in pairs(C._k09_streak) do
					if not C.unit_alive(u) or C.is_unit_dead(state, u) or C.is_unit_downed(state, u) then
						C._k09_streak[u] = nil
					elseif type(rec) == "table" and (tonumber(rec.count) or 0) > max_n then
						rec.count = max_n
					end
				end
			end
		end
		if next(C._k09_streak_kills) ~= nil then
			for u, at in pairs(C._k09_streak_kills) do
				if (now - (at or 0)) >= 5.0 then
					C._k09_streak_kills[u] = nil
				end
			end
		end
		-- K09 首发窗口与电弧过载 / 专注火力开关关闭或超时清理
		if next(C._k09_first_win) ~= nil then
			if C.num("k09_first_shot_mult", 1.0, 1.0, 6.0) <= 1.0 + 1e-4 then
				C._k09_first_win = {}
			else
				for u, rec in pairs(C._k09_first_win) do
					local lim = math.max(rec.expire or 0, rec.proj_expire or 0, rec.proj_blast_expire or 0)
					if not C.unit_alive(u) or now > lim + 0.5 then
						C._k09_first_win[u] = nil
					end
				end
			end
		end
		if next(C._k09_arc_overload) ~= nil then
			if not C.on("k09_overheat_on", false) or not C.on("k09_arc_overload_on", true) then
				C._k09_arc_overload = {}
			else
				for u, rec in pairs(C._k09_arc_overload) do
					if not C.unit_alive(u) or (now - (rec.updated_at or 0)) > 0.5 then
						C._k09_arc_overload[u] = nil
					end
				end
			end
		end
		if next(C._k09_arc_shot_heat) ~= nil then
			for u, rec in pairs(C._k09_arc_shot_heat) do
				if now > (rec.expire or 0) + 0.5 then
					C._k09_arc_shot_heat[u] = nil
				end
			end
		end
		if next(C._k09_focus) ~= nil then
			if not C.on("k09_focus_on", false) then
				C._k09_focus = {}
			else
				local timeout = C.num("k09_focus_timeout", 2.0, 1.0, 5.0)
				for u, rec in pairs(C._k09_focus) do
					if not C.unit_alive(u) or not rec.target or not C.unit_alive(rec.target) or (now - (rec.last_hit or 0)) > timeout then
						C._k09_focus[u] = nil
					end
				end
			end
		end
	end

	bus.on_tick("controls_weapon", C.tick_weapon)
	bus.on_reset("controls_weapon", C.reset_weapon)
	end
end
