-- HellBox 控件游戏侧战备表层与 K12 / K13（hellbox_controls_strat.lua，2026-12-05 批次 4 B/C 部分）
-- 共用全局 HellBoxControls 表：战备表层构建器 C.add_strat_layer_contrib / C.build_strat_layer() +
-- 槽位锁定对账框架 C.add_slot_block_contrib +
-- K12（E057 到达延迟、E058 冷却倍率与类别筛选、E059 共享冷却 GCD、E060 次数规则、
--      E061 锁槽/类别专精/自动替换与 HUD 双销毁修复、E062 搓招长度改写、
--      E063 开局/复活强制随机独立背包、E064 过载误砸自身）+
-- K13（E065 信标惊动半径与静音拦广播、E066 战备球粘附移动目标、E067 盲盒空投、
--      E068 增援仓制导砸怪、E069 增援落地招怪、E070 进攻战备余震、
--      E071 空袭加倍、E072 轨道炮雨精准延长、E073 轨道激光猎杀重甲与持续时长、
--      E074 封锁区域时长、E075 脆皮地狱火）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	C._strat_layer_contribs = C._strat_layer_contribs or {}
	C._strat_layer_order = C._strat_layer_order or {}
	C._strat_layer_acc = C._strat_layer_acc or 0.5
	C._slot_block_contribs = C._slot_block_contribs or {}
	C._slot_block_order = C._slot_block_order or {}
	C._strat_rand_seq = C._strat_rand_seq or 0
	C._strat_rand_seed = C._strat_rand_seed or nil
	C._strat_rand_override = C._strat_rand_override or nil
	C._k12_replace_cd = C._k12_replace_cd or {}
	C._k12_combo_sig = C._k12_combo_sig or nil
	C._k12_overload_hud_until = C._k12_overload_hud_until or 0
	C._k13_in_strat_alert = C._k13_in_strat_alert or 0
	C._k13_stuck = C._k13_stuck or {}
	C._k13_stick_spawn_t = C._k13_stick_spawn_t or {}
	C._k13_aftershock_q = C._k13_aftershock_q or {}
	C._k13_in_aftershock = C._k13_in_aftershock or false
	C._k13_aftershock_hud_until = C._k13_aftershock_hud_until or 0
	C._k13_summon_q = C._k13_summon_q or {}
	C._k13_flow_toxic_depth = C._k13_flow_toxic_depth or 0

	-- K13 单位白名单（全部逐项核实自 lua__generated__settings_paths.lua 与 unknown_*.lua，绝不含敌方与环境单位）
	-- E071：AirstrikeComponent / NapalmstrikeComponent 3 个（3.0x 最大耗时 2.75s << 15s）
	C.K13_AIRSTRIKE_BOMB_UNITS = {
		"gameobjects/airstrike_01",
		"gameobjects/dive_bomb_01",
		"gameobjects/napalmstrike_01",
	}
	-- E071：StrafingrunComponent 3 个（3.0x 最大耗时 7.2s << 15s；close_air_support_01 另含 spawn_unit_info 导弹）
	C.K13_STRAFING_UNITS = {
		"gameobjects/strafingrun_01",
		"gameobjects/strafingrun_02",
		"gameobjects/close_air_support_01",
	}
	C.K13_CLOSE_AIR_UNIT = "gameobjects/close_air_support_01"
	-- E072：ArtilleryComponent 仅 3 个单位，严格排除烟雾炮击 gameobjects/artillery_02
	C.K13_ARTILLERY_MAIN_UNIT = "gameobjects/artillery_01"
	C.K13_ARTILLERY_BARRAGE_UNIT = "gameobjects/missile_barrage_01"
	-- E073：轨道激光单位
	C.K13_ORBITAL_UNIT = "gameobjects/orbital_strike"
	-- E074：纯玩家封锁区静态白名单（5 个）；严格排除火山岩浆 gameobject_lava_area 与虫 Boss 共用的 gameobject_toxic_area
	-- （玩家雷霆弹幕 Mk3 毒云经 FlowCallbacks.spawn_entity_on_position 运行时识别，绝不影响虫 Boss ExplosiveComponent 毒池）
	C.K13_PLAYER_AREA_UNITS = {
		"gameobjects/gameobject_static_field",
		"gameobjects/gameobject_napalm_area",
		"gameobjects/gameobject_flamethrower_napalm_area",
		"gameobjects/gameobject_flamepistol_napalm_area",
		"gameobjects/gameobject_smoke_area",
	}
	C.K13_TOXIC_AREA_UNIT = "gameobjects/gameobject_toxic_area"

	-- 公共豁免（loadout_settings.lua:11-16, 1369-1516）：黄色 special 全部 4 项（增援 / 地狱火 / 金属探测器 / 求救信标）
	-- 撤离信标走独立 ExtractBeaconComponent，不在 LoadoutSettings.stratagems 中，天然豁免。
	C.STRAT_EXEMPT_NAMES = {
		stratagem_reinforce = true,
		stratagem_hellbomb = true,
		stratagem_metaldetector = true,
		stratagem_emergency_beacon = true,
	}

	-- 随机池禁用战备（与 hellbox/pages/play_modes.py:88-91 DROP_BAN 一致）
	C.STRAT_DROP_BAN = {
		stratagem_reinforce = true,
		stratagem_emergency_beacon = true,
	}

	-- E063 独立背包池（6 种，逐项核实自 lua__generated__settings_paths.lua 及 unknown_*.lua；排除无后坐力炮/突击兵专用弹药包）
	C.K12_BACKPACK_POOL = {
		{ name = "stratagem_ammo_backpack", path = "equipment/wep_ammo_backpack_01", default_uses = 2 },
		{ name = "stratagem_jumppack", path = "equipment/equipment_jumppack_01", default_uses = 60 },
		{ name = "stratagem_drone_defensive_backpack", path = "equipment/equipment_drone_defensive_backpack_01", default_uses = 1 },
		{ name = "stratagem_drone_heal_backpack", path = "equipment/equipment_drone_heal_backpack_01", default_uses = 1 },
		{ name = "stratagem_shield_generator_pack", path = "equipment/equipment_shield_generator_pack_01", default_uses = 0 },
		{ name = "stratagem_projected_shield", path = "equipment/equipment_projected_shield_backpack_01", default_uses = 0 },
	}

	-- ============================================================ 公共战备辅助
	-- 带真随机盐的 [0, 1) 随机数（踩坑 #9；测试可用 C._strat_rand_override 覆盖）
	C.strat_rand = function()
		if type(C._strat_rand_override) == "function" then
			local ok, v = pcall(C._strat_rand_override)
			if ok and type(v) == "number" then
				return v
			end
		end
		C._strat_rand_seq = (C._strat_rand_seq or 0) + 1
		if not C._strat_rand_seed then
			local t = (os.time and os.time() or 54321) % 1000000
			local c = math.floor(((C.now_sec() or 0) % 1000) * 1000)
			C._strat_rand_seed = (t * 1103515245 + c * 12345 + 271) % 2147483647
		end
		local salt = math.floor(((C.now_sec() or 0) % 100) * 10000)
		C._strat_rand_seed = (C._strat_rand_seed * 1103515245 + 12345 + C._strat_rand_seq * 7919 + salt) % 2147483647
		local a = C._strat_rand_seed / 2147483647
		local b = math.random()
		return (a + b) % 1.0
	end

	C.strat_rand_int = function(lo, hi)
		if hi <= lo then return lo end
		local r = C.strat_rand()
		if r < 0 then r = 0 elseif r >= 1 then r = 0.999999 end
		return lo + math.floor(r * (hi - lo + 1))
	end

	C.is_strat_exempt = function(s)
		if type(s) ~= "table" then return true end
		if s.stratagem_type == "special" then return true end
		if s.name and C.STRAT_EXEMPT_NAMES[s.name] then return true end
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) == "table" and type(ls.static_stratagems) == "table" and s.name then
			for i = 1, #ls.static_stratagems do
				if ls.static_stratagems[i] == s.name then
					return true
				end
			end
		end
		return false
	end

	C.is_strat_id_exempt = function(id)
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" or not id then
			return true
		end
		local s = ls.stratagems[id]
		if type(s) ~= "table" then return true end
		return C.is_strat_exempt(s)
	end

	C.strat_category_of = function(s)
		if type(s) ~= "table" then return nil end
		local sp = rawget(_G, "StratParamsMod")
		if type(sp) == "table" and type(sp.category_of) == "function" then
			local ok, cat = pcall(sp.category_of, s)
			if ok and cat then return cat end
		end
		local function has_sub(list, x)
			if type(list) == "table" then
				for i = 1, #list do
					if list[i] == x then return true end
				end
			end
			return false
		end
		if (has_sub(s.stratagem_subtypes, "vehicle") or has_sub(s.stratagem_subtype, "vehicle")) and not s.spawn_hellpod then
			return "vehicle"
		end
		local m = { supply = "blue", offensive = "red", defensive = "green", special = "yellow" }
		return m[s.stratagem_type]
	end

	C.strat_matches_cd_filter = function(s, filter)
		if type(s) ~= "table" then return false end
		if filter == "all" then return true end
		if filter == "red" then return s.stratagem_type == "offensive" end
		if filter == "blue" then return s.stratagem_type == "supply" end
		if filter == "green" then return s.stratagem_type == "defensive" end
		if filter == "vehicle" then return C.strat_category_of(s) == "vehicle" end
		return false
	end

	C.local_master_inventories = function(state)
		state = state or C.current_game_state()
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" then return nil end
		if type(em.get_master_entities) == "function" then
			local ok, ents = pcall(em.get_master_entities, em, "inventory")
			if ok and type(ents) == "table" then return ents end
		end
		local groups = em.component_name_to_contexts
		local inv_g = type(groups) == "table" and groups.inventory or nil
		if type(inv_g) == "table" and type(inv_g.master) == "table" then
			return inv_g.master
		end
		return nil
	end

	-- ============================================================ 战备表层贡献框架（1.3 节）
	C._reg_strat_ordered = function(map, order, id, fn)
		if type(C._reg_ordered) == "function" then
			return C._reg_ordered(map, order, id, fn)
		end
		if id == nil then return false end
		if fn == nil then
			map[id] = nil
			return true
		end
		if map[id] == nil then
			order[#order + 1] = id
		end
		map[id] = fn
		return true
	end

	C.add_strat_layer_contrib = function(id, fn)
		return C._reg_strat_ordered(C._strat_layer_contribs, C._strat_layer_order, id, fn)
	end

	C.add_slot_block_contrib = function(id, fn)
		return C._reg_strat_ordered(C._slot_block_contribs, C._slot_block_order, id, fn)
	end

	C.ensure_strat_entry = function(layer, sname)
		layer.strats = layer.strats or {}
		local e = layer.strats[sname]
		if not e then
			e = {}
			layer.strats[sname] = e
		end
		return e
	end

	C.ensure_unit_entry = function(layer, upath)
		layer.units = layer.units or {}
		local e = layer.units[upath]
		if not e then
			e = {}
			layer.units[upath] = e
		end
		return e
	end

	-- ============================================================ K12 静态表贡献：E057 到达延迟 + E058 冷却倍率 + E060 次数规则
	C.add_strat_layer_contrib("k12_table", function(layer)
		local delay_mode = tostring(C.p("k12_delay_mode", "mult"))
		if delay_mode ~= "fixed" then delay_mode = "mult" end
		local delay_mult = C.num("k12_delay_mult", 1.0, 0.1, 4.0)
		local delay_fixed = C.num("k12_delay_fixed", 0.5, 0.5, 15.0)
		local delay_active = (delay_mode == "fixed") or (math.abs(delay_mult - 1.0) > 1e-4)

		local cd_mult = C.num("k12_cd_mult", 1.0, 0.2, 3.0)
		local cd_filter = tostring(C.p("k12_cd_filter", "all"))
		if cd_filter ~= "all" and cd_filter ~= "red" and cd_filter ~= "blue"
			and cd_filter ~= "green" and cd_filter ~= "vehicle" then
			cd_filter = "all"
		end
		local cd_active = math.abs(cd_mult - 1.0) > 1e-4

		local uses_mode = tostring(C.p("k12_uses_mode", "vanilla"))
		if uses_mode ~= "unlimited" and uses_mode ~= "limited" then
			uses_mode = "vanilla"
		end
		local uses_limit = math.floor(C.num("k12_uses_limit", 3, 1, 10) + 0.5)
		local uses_active = (uses_mode ~= "vanilla")

		if not delay_active and not cd_active and not uses_active then
			return ""
		end

		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" or #ls.stratagems == 0 then
			return "wait_ls"
		end

		local parts = {}
		if delay_active then
			if delay_mode == "fixed" then
				parts[#parts + 1] = string.format("df:%.2f", delay_fixed)
			else
				parts[#parts + 1] = string.format("dm:%.3f", delay_mult)
			end
		end
		if cd_active then
			parts[#parts + 1] = string.format("cd:%.3f:%s", cd_mult, cd_filter)
		end
		if uses_active then
			if uses_mode == "unlimited" then
				parts[#parts + 1] = "u:inf"
			else
				parts[#parts + 1] = string.format("u:lim:%d", uses_limit)
			end
		end
		parts[#parts + 1] = "n:" .. tostring(#ls.stratagems)

		for _, s in ipairs(ls.stratagems) do
			if type(s) == "table" and type(s.name) == "string" and not C.is_strat_exempt(s) then
				-- E057 到达延迟（主从两端都读 activation_time：stratagem_component.lua:79,217,290）
				if delay_active then
					local e = C.ensure_strat_entry(layer, s.name)
					if delay_mode == "fixed" then
						e["activation_time"] = { set = delay_fixed, min = 0.5 }
					else
						e["activation_time"] = { mult = delay_mult, min = 0.1 }
					end
				end

				-- E058 冷却倍率（<=0 不改） + E060 次数规则（无限次对 <=0 补固定 90s 冷却；全局限次仅对原版 nil 设 N）
				local cd_match = cd_active and C.strat_matches_cd_filter(s, cd_filter)
				if uses_mode == "unlimited" then
					local e = C.ensure_strat_entry(layer, s.name)
					e["num_uses"] = { unset = true }
					if cd_match then
						e["cooldown_time"] = { mult = cd_mult, only_if_pos = true, set_if_le0 = 90 }
					else
						e["cooldown_time"] = { set = 90, only_if_le0 = true }
					end
				else
					if uses_mode == "limited" then
						local e = C.ensure_strat_entry(layer, s.name)
						e["num_uses"] = { set = uses_limit, only_if_nil = true }
					end
					if cd_match then
						local e = C.ensure_strat_entry(layer, s.name)
						e["cooldown_time"] = { mult = cd_mult, only_if_pos = true }
					end
				end
			end
		end

		return table.concat(parts, ";")
	end)

	-- ============================================================ K13 静态表贡献：E065 / E071 / E072 / E073 / E074
	C._k13_scale_close_air_missiles = function(cur, air_m)
		if type(cur) ~= "table" or #cur == 0 then
			return nil
		end
		local base_n = #cur
		local want_n = math.max(base_n, math.floor(base_n * air_m + 0.5))
		local t_min, t_max = math.huge, 0
		for i = 1, base_n do
			local it = cur[i]
			local tm = type(it) == "table" and tonumber(it.timer) or 0.8
			if tm < t_min then t_min = tm end
			if tm > t_max then t_max = tm end
		end
		if t_min == math.huge then t_min = 0.8 end
		if t_max < t_min then t_max = t_min end
		local span_end = math.min(12.0, math.max(t_max, t_max * air_m))
		local out = {}
		for i = 1, want_n do
			local src = cur[((i - 1) % base_n) + 1]
			local copy = {}
			if type(src) == "table" then
				for k, v in pairs(src) do
					if type(v) == "table" then
						local sub = {}
						for sk, sv in pairs(v) do sub[sk] = sv end
						copy[k] = sub
					else
						copy[k] = v
					end
				end
			end
			if want_n > 1 then
				copy.timer = t_min + (span_end - t_min) * ((i - 1) / (want_n - 1))
			else
				copy.timer = t_min
			end
			out[i] = copy
		end
		return out
	end

	C.add_strat_layer_contrib("k13_table", function(layer)
		local alert_r = math.floor(C.num("k13_alert_radius", 80, 0, 120) + 0.5)
		local alert_active = (alert_r ~= 80)

		local air_m = C.num("k13_airstrike_mult", 1.0, 1.0, 3.0)
		local air_active = math.abs(air_m - 1.0) > 1e-4

		local art_dur = C.num("k13_artillery_dur", 1.0, 1.0, 3.0)
		local art_spr = C.num("k13_artillery_spread", 1.0, 0.4, 1.5)
		local art_dur_on = math.abs(art_dur - 1.0) > 1e-4
		local art_spr_on = math.abs(art_spr - 1.0) > 1e-4

		local orb_hunt = C.on("k13_orbital_hunt_on", false)
		local orb_dur = C.num("k13_orbital_dur", 1.0, 1.0, 2.0)
		local orb_dur_on = orb_hunt and (math.abs(orb_dur - 1.0) > 1e-4)

		local area_dur = C.num("k13_area_dur", 1.0, 0.5, 4.0)
		local area_active = math.abs(area_dur - 1.0) > 1e-4

		if not alert_active and not air_active and not art_dur_on and not art_spr_on and not orb_hunt and not area_active then
			return ""
		end

		local parts = {}

		-- E065 信标惊动半径（非豁免战备写数字，不能写 nil 防 or 80 回退；排除诱饵信标 stratagem_distractor）
		if alert_active then
			local ls = rawget(_G, "LoadoutSettings")
			if type(ls) ~= "table" or type(ls.stratagems) ~= "table" or #ls.stratagems == 0 then
				parts[#parts + 1] = "ar_wait"
			else
				parts[#parts + 1] = string.format("ar:%d:n%d", alert_r, #ls.stratagems)
				for _, s in ipairs(ls.stratagems) do
					if type(s) == "table" and type(s.name) == "string"
						and not C.is_strat_exempt(s) and s.name ~= "stratagem_distractor" then
						local e = C.ensure_strat_entry(layer, s.name)
						e["patrol_alert_radius"] = { set = alert_r, min = 0 }
					end
				end
			end
		end

		-- E071 空袭加倍（3.0x 下 6 个单位最大耗时 7.2s << 15s 硬编码超时，全部安全）
		if air_active then
			parts[#parts + 1] = string.format("air:%.3f", air_m)
			for i = 1, #C.K13_AIRSTRIKE_BOMB_UNITS do
				local u = C.ensure_unit_entry(layer, C.K13_AIRSTRIKE_BOMB_UNITS[i])
				u["airstrike_info.num_bombs"] = { mult = air_m, min = 1 }
				u["airstrike_info.bomb_area_length"] = { mult = air_m, min = 1 }
			end
			for i = 1, #C.K13_STRAFING_UNITS do
				local u = C.ensure_unit_entry(layer, C.K13_STRAFING_UNITS[i])
				u["strafingrun_info.duration"] = { mult = air_m, min = 0.5 }
				-- 原版 length_start 为负（-10/-13），显式给负 min 防止默认 lo=0 截断
				u["strafingrun_info.length_start"] = { mult = air_m, min = -100 }
				u["strafingrun_info.length_end"] = { mult = air_m, min = 0.5 }
				u["strafingrun_info.flyby_delay"] = { mult = air_m, min = 0.5 }
			end
			local cas = C.ensure_unit_entry(layer, C.K13_CLOSE_AIR_UNIT)
			local m_val = air_m
			cas["spawn_unit_info"] = {
				raw = function(cur)
					return C._k13_scale_close_air_missiles(cur, m_val)
				end,
			}
		end

		-- E072 轨道炮雨（排除烟雾炮击 artillery_02；雷霆弹幕改 salvo_rounds 线性增发且无 15s 空等）
		if art_dur_on or art_spr_on then
			parts[#parts + 1] = string.format("art:%.3f:%.3f", art_dur, art_spr)
			local u_main = C.ensure_unit_entry(layer, C.K13_ARTILLERY_MAIN_UNIT)
			local u_bar = C.ensure_unit_entry(layer, C.K13_ARTILLERY_BARRAGE_UNIT)
			if art_dur_on then
				u_main["artillery_info.duration"] = { mult = art_dur, min = 0.5 }
				u_bar["artillery_info.salvo_rounds"] = { mult = art_dur, min = 1 }
			end
			if art_spr_on then
				u_main["artillery_info.diameter"] = { mult = art_spr, min = 0.4 }
				u_bar["artillery_info.diameter"] = { mult = art_spr, min = 0.4 }
			end
		end

		-- E073 轨道激光猎杀重甲（1.4 节第 3 条：只清空 untargetable_units 并可选延长 alive_time，不带伤害 x10 与无视护甲）
		if orb_hunt then
			parts[#parts + 1] = string.format("orb:1:%.3f", orb_dur)
			local u_orb = C.ensure_unit_entry(layer, C.K13_ORBITAL_UNIT)
			u_orb["homing_info.untargetable_units"] = { raw = {} }
			if orb_dur_on then
				u_orb["homing_info.alive_time"] = { mult = orb_dur, min = 1.0 }
			end
		end

		-- E074 封锁区域时长（纯玩家 5 单位走表层；玩家雷霆毒云走 FlowCallbacks 运行时；绝不碰岩浆与虫 Boss 毒池）
		if area_active then
			parts[#parts + 1] = string.format("area:%.3f", area_dur)
			for i = 1, #C.K13_PLAYER_AREA_UNITS do
				local u = C.ensure_unit_entry(layer, C.K13_PLAYER_AREA_UNITS[i])
				u["field_info.time_until_end"] = { mult = area_dur, min = 0.5 }
			end
		end

		return table.concat(parts, ";")
	end)

	C.build_strat_layer = function()
		local layer = { strats = {}, units = {} }
		local sig_parts = {}

		for i = 1, #C._strat_layer_order do
			local id = C._strat_layer_order[i]
			local cb = C._strat_layer_contribs[id]
			if type(cb) == "function" then
				local ok, extra_sig = pcall(cb, layer)
				if not ok then
					C.log_limited("strat_layer:" .. tostring(id), extra_sig)
				elseif type(extra_sig) == "string" and extra_sig ~= "" then
					sig_parts[#sig_parts + 1] = id .. "=" .. extra_sig
				end
			end
		end

		local sig = (#sig_parts > 0) and table.concat(sig_parts, "|") or ""
		return layer, sig
	end

	C.sync_strat_layer = function()
		local sp = rawget(_G, "StratParamsMod")
		if type(sp) ~= "table" or type(sp.set_ctl_layer) ~= "function" then
			return false
		end
		local layer, sig = C.build_strat_layer()
		return sp.set_ctl_layer(layer, sig)
	end

	-- ============================================================ E059 GCD + E061 var_0_3 锁槽保护（InventoryComponent.command_master）
	-- 原版依据：
	-- - inventory_component.lua:467-503 var_0_3 选重复同名战备槽时不检查 slot.blocked，可能扣到已锁格子；
	-- - inventory_component.lua:618-633 throw_stratagem 扣冷却/次数并 rpc_stratagem_info 广播；
	-- - hud.lua:3234 cooldown_timer / cooldown_time：cooldown_time <= 0 的格子必须跳过防除零/倒画。
	C._wrap_strat_inventory_cm = function(ic)
		if type(ic) ~= "table" or type(ic.command_master) ~= "function" or rawget(ic, "_hb_ctl_strat_ic_cm") then
			return false
		end
		-- 确保 custom_modifiers 的 cd_mult 包装在更内层，防止两层重复缩放或打架
		if not rawget(ic, "_hb_cmod_inv") then
			local cm = rawget(_G, "CustomModifiersMod")
			if type(cm) == "table" and type(cm.install_hooks) == "function" then
				pcall(cm.install_hooks)
			end
		end
		local orig_icm = ic.command_master
		ic.command_master = function(self, unit, ctx, cmd, data, ...)
			local is_strat_cmd = (cmd == "throw_stratagem" or cmd == "use_stratagem"
				or cmd == "consume_stratagem" or cmd == "cancel_stratagem")
			if not is_strat_cmd then
				return orig_icm(self, unit, ctx, cmd, data, ...)
			end

			local st = type(ctx) == "table" and ctx.state or nil
			local slots = type(st) == "table" and st.stratagems or nil
			local hidden_ids = nil
			local pre_throw = nil

			if type(slots) == "table" then
				-- E061 var_0_3 保护：临时隐藏所有已锁格子的 id，防止重复同名战备误扣到被锁槽位
				for i, s in ipairs(slots) do
					if type(s) == "table" and s.blocked == true and type(s.id) == "number" and s.id > 0 then
						hidden_ids = hidden_ids or {}
						hidden_ids[i] = s.id
						s.id = -1
					end
				end
				if cmd == "throw_stratagem" then
					pre_throw = {}
					for i, s in ipairs(slots) do
						if type(s) == "table" then
							pre_throw[i] = {
								cd = tonumber(s.cooldown_timer) or 0,
								uses = s.uses_left,
							}
						end
					end
				end
			end

			local r = { pcall(orig_icm, self, unit, ctx, cmd, data, ...) }

			-- 无论成败必还原隐藏的 slot.id
			if hidden_ids and type(slots) == "table" then
				for i, orig_id in pairs(hidden_ids) do
					local s = slots[i]
					if type(s) == "table" and s.id == -1 then
						s.id = orig_id
					end
				end
			end

			if not r[1] then
				error(r[2], 0)
			end

			-- E059 GCD：扔出非豁免战备后，给本机该潜兵其余有冷却的非豁免格子套 min(GCD, 自身 cooldown_time)
			if cmd == "throw_stratagem" and type(slots) == "table" and not C.is_strat_id_exempt(data) then
				local gcd = math.floor(C.num("k12_gcd", 0, 0, 30) + 0.5)
				if gcd > 0 then
					local thrown_idx = nil
					if type(pre_throw) == "table" then
						for i, s in ipairs(slots) do
							local p = pre_throw[i]
							if type(s) == "table" and p and s.id == data and not s.blocked then
								local cd_now = tonumber(s.cooldown_timer) or 0
								local cd_up = cd_now > (p.cd + 1e-4)
								local uses_down = type(p.uses) == "number" and type(s.uses_left) == "number" and s.uses_left < p.uses
								if cd_up or uses_down then
									thrown_idx = i
									break
								end
							end
						end
					end
					if not thrown_idx then
						for i, s in ipairs(slots) do
							if type(s) == "table" and s.id == data and not s.blocked then
								thrown_idx = i
								break
							end
						end
					end
					if thrown_idx then
						local ls = rawget(_G, "LoadoutSettings")
						for i, s in ipairs(slots) do
							if i ~= thrown_idx and type(s) == "table" and s.id and not C.is_strat_id_exempt(s.id) then
								if not (type(s.uses_left) == "number" and s.uses_left <= 0) then
									local slot_cd = type(s.loadout_info) == "table" and tonumber(s.loadout_info.cooldown_time) or nil
									if slot_cd == nil and type(ls) == "table" and type(ls.get_upgraded_stratagem) == "function" then
										local ok_u, info = pcall(ls.get_upgraded_stratagem, s.id, s.upgrade_value or 0)
										if ok_u and type(info) == "table" then
											slot_cd = tonumber(info.cooldown_time)
										end
									end
									-- 严格跳过 cooldown_time <= 0（限次载具等）防 HUD 除零/负高度
									if type(slot_cd) == "number" and slot_cd > 0 then
										local want = math.min(gcd, slot_cd)
										local cur = tonumber(s.cooldown_timer) or 0
										if want > cur + 1e-4 then
											if type(self.set_protected) == "function" then
												pcall(self.set_protected, self, s, "cooldown_timer", want)
											else
												s.cooldown_timer = want
											end
											s.last_sync = want
											if type(self.trigger_rpc_event_to_others) == "function" then
												pcall(self.trigger_rpc_event_to_others, self, "rpc_stratagem_info", unit, i, s.id, s.upgrade_value or 0, want)
											end
										end
									end
								end
							end
						end
					end
				end
			end

			return unpack(r, 2, table.maxn(r))
		end
		ic._hb_ctl_strat_ic_cm = true
		C.log("装上了：InventoryComponent.command_master (k12_gcd/k12_block_guard)", "INFO")
		return true
	end

	-- ============================================================ E061 HUD 防双销毁（Hud.draw_stratagem）
	-- 原版依据：hud.lua:3201-3226（arg_51_1 = hud_info, arg_51_5 = slot；blocked 分支 destroy_image 后漏置 nil，
	-- 连续两帧调 destroy_image 会崩溃）；hud.lua:607 destroy_gui_objects 会安全销毁并置 nil。
	C._wrap_hud_draw_stratagem = function(hud_cls)
		if type(hud_cls) ~= "table" or type(hud_cls.draw_stratagem) ~= "function" or rawget(hud_cls, "_hb_ctl_strat_hud_draw") then
			return false
		end
		local orig_draw = hud_cls.draw_stratagem
		hud_cls.draw_stratagem = function(self, hud_info, a2, a3, a4, slot, a6, a7, a8, a9, mini_only, dirty, slot_id, slot_idx, ...)
			if type(hud_info) == "table" and type(slot) == "table" then
				local rec = hud_info._hb_ctl_blk_edge
				if type(rec) ~= "table" then
					rec = {}
					hud_info._hb_ctl_blk_edge = rec
				end
				local key = tostring(slot_id or slot.id or 0) .. ":" .. tostring(slot_idx or 0) .. ":" .. (mini_only and "m" or "f")
				local cur = (slot.blocked == true)
				local prev = rec[key]
				if prev == nil then prev = false end
				if prev ~= cur then
					rec[key] = cur
					if type(self) == "table" and type(self.destroy_gui_objects) == "function" then
						pcall(self.destroy_gui_objects, self, hud_info)
					end
				else
					rec[key] = cur
				end
			end
			return orig_draw(self, hud_info, a2, a3, a4, slot, a6, a7, a8, a9, mini_only, dirty, slot_id, slot_idx, ...)
		end
		hud_cls._hb_ctl_strat_hud_draw = true
		C.log("装上了：Hud.draw_stratagem (k12_blocked_hud_guard)", "INFO")
		return true
	end

	-- ============================================================ E061 锁槽 + 类别专精 + 非合规自动替换（期望状态对账）
	-- 原版依据：character_component.lua:1255 & vehicle_component.lua:133（均判 not slot.blocked）；
	-- menu_screen_loadout.lua:412,501（inv.stratagems 前 4 格为 static_stratagems，后 4 格为玩家自选战备）。
	C.add_slot_block_contrib("k12_lock_spec", function(state, unit, inv_st, player_slots, want_blocked)
		local lock_n = math.floor(C.num("k12_lock_slots", 0, 0, 3) + 0.5)
		if lock_n > 0 and #player_slots > 0 then
			local start_p = math.max(1, #player_slots - lock_n + 1)
			for p = start_p, #player_slots do
				want_blocked[player_slots[p].idx] = true
			end
		end

		local spec = tostring(C.p("k12_spec", "none"))
		if spec == "offensive" or spec == "supply" or spec == "defensive" then
			local replace_on = C.on("k12_spec_replace_on", false)
			if not replace_on then
				for p = 1, #player_slots do
					local ps = player_slots[p]
					if type(ps.def) == "table" and ps.def.stratagem_type ~= spec then
						want_blocked[ps.idx] = true
					end
				end
			end
		end
	end)

	C._replace_noncompliant_slots = function(state, unit, inv_st, player_slots, spec, now)
		local ls = rawget(_G, "LoadoutSettings")
		local ea = rawget(_G, "EntityAux")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" or type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then
			return false
		end
		if now < (C._k12_replace_cd[unit] or 0) then
			return false
		end

		local bad_idx = {}
		for p = 1, #player_slots do
			local ps = player_slots[p]
			if type(ps.def) == "table" and ps.def.stratagem_type ~= spec then
				bad_idx[ps.idx] = true
			end
		end
		if next(bad_idx) == nil then
			return false
		end

		local pool = {}
		for _, s in ipairs(ls.stratagems) do
			if type(s) == "table" and s.id and s.stratagem_type == spec
				and not C.is_strat_exempt(s) and not C.STRAT_DROP_BAN[s.name] then
				pool[#pool + 1] = s.id
			end
		end
		if #pool == 0 then
			return false
		end

		local owned_ids = {}
		for i, slot in ipairs(inv_st.stratagems) do
			if type(slot) == "table" and slot.id and not bad_idx[i] then
				owned_ids[slot.id] = true
			end
		end

		local em = type(state) == "table" and state.entity_manager or nil
		local inv_comp = type(em) == "table" and type(em.components) == "table" and em.components.inventory or nil
		local new_list = {}
		local clear_uses_idx = {}
		local replaced = 0

		for i, slot in ipairs(inv_st.stratagems) do
			if bad_idx[i] then
				local avail = {}
				for k = 1, #pool do
					if not owned_ids[pool[k]] then
						avail[#avail + 1] = pool[k]
					end
				end
				if #avail == 0 then
					avail = pool
				end
				local new_id = avail[C.strat_rand_int(1, #avail)]
				local new_s = ls.stratagems[new_id]
				if type(new_s) == "table" then
					owned_ids[new_id] = true
					local upg = (type(inv_st.item_upgrades) == "table" and inv_st.item_upgrades[new_s.name]) or 0
					local li = (type(ls.get_upgraded_stratagem) == "function" and ls.get_upgraded_stratagem(new_id, upg)) or new_s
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
				else
					new_list[i] = { id = slot.id, upgrade_value = slot.upgrade_value or 0 }
				end
			elseif type(slot) == "table" then
				new_list[i] = { id = slot.id, upgrade_value = slot.upgrade_value or 0 }
			end
		end

		if replaced <= 0 then
			return false
		end

		for _, idx in ipairs(clear_uses_idx) do
			local sl = inv_st.stratagems[idx]
			if type(sl) == "table" then
				if type(inv_comp) == "table" and type(inv_comp.set_protected) == "function" then
					pcall(inv_comp.set_protected, inv_comp, sl, "uses_left", nil)
				else
					sl.uses_left = nil
				end
			end
		end

		pcall(ea.queue_command_master, unit, "inventory", "stratagems", new_list)
		pcall(ea.queue_command_master, unit, "inventory", "broadcast_stratagem_cooldown")
		C._k12_replace_cd[unit] = now + 0.35
		return true
	end

	C.reconcile_slot_blocks = function(state, force_clear)
		local ents = C.local_master_inventories(state)
		if type(ents) ~= "table" then return end
		local ls = rawget(_G, "LoadoutSettings")
		local strats_tbl = type(ls) == "table" and type(ls.stratagems) == "table" and ls.stratagems or nil
		local now = C.now_sec()
		local spec = tostring(C.p("k12_spec", "none"))
		local spec_replace = (not force_clear) and (spec == "offensive" or spec == "supply" or spec == "defensive") and C.on("k12_spec_replace_on", false)
		local any_changed = false

		for unit, ctx in pairs(ents) do
			local inv_st = type(ctx) == "table" and ctx.state or nil
			local slots = type(inv_st) == "table" and inv_st.stratagems or nil
			if unit and C.unit_alive(unit) and type(slots) == "table" and #slots > 0 then
				local player_slots = {}
				for i, slot in ipairs(slots) do
					if type(slot) == "table" and slot.id then
						local def = strats_tbl and strats_tbl[slot.id] or nil
						if not C.is_strat_exempt(def) then
							player_slots[#player_slots + 1] = { idx = i, slot = slot, def = def }
						end
					end
				end

				-- 类别专精：非合规槽自动替换为随机同类（存活未死时处理）
				if spec_replace and not C.is_unit_dead(state, unit) then
					if C._replace_noncompliant_slots(state, unit, inv_st, player_slots, spec, now) then
						any_changed = true
					end
				end

				local want_blocked = {}
				if not force_clear then
					for k = 1, #C._slot_block_order do
						local id = C._slot_block_order[k]
						local cb = C._slot_block_contribs[id]
						if type(cb) == "function" then
							local ok, err = pcall(cb, state, unit, inv_st, player_slots, want_blocked)
							if not ok then
								C.log_limited("slot_block:" .. tostring(id), err)
							end
						end
					end
				end

				for i, slot in ipairs(slots) do
					if type(slot) == "table" then
						local def = slot.id and strats_tbl and strats_tbl[slot.id] or nil
						local want = (not force_clear) and (want_blocked[i] == true) and (not C.is_strat_exempt(def))
						if want then
							if not slot._hb_ctl_blocked_ours then
								slot._hb_ctl_blocked_orig = slot.blocked
								slot._hb_ctl_blocked_ours = true
							end
							if slot.blocked ~= true then
								slot.blocked = true
								any_changed = true
							end
						elseif slot._hb_ctl_blocked_ours then
							local orig_v = slot._hb_ctl_blocked_orig
							slot._hb_ctl_blocked_ours = nil
							slot._hb_ctl_blocked_orig = nil
							if slot.blocked ~= orig_v then
								slot.blocked = orig_v
								any_changed = true
							end
						end
					end
				end
			end
		end

		if any_changed and type(state) == "table" and type(state.hud) == "table" and type(state.hud.destroy_all_gui_objects) == "function" then
			pcall(state.hud.destroy_all_gui_objects, state.hud)
		end
	end

	-- ============================================================ E062 搓招长度改写（额外加长 / 两键极简）
	-- 原版依据：loadout_settings.lua:4231 find_stratagem / :4271 check_stratagem；
	-- 与 custom_modifiers.lua:1040-1122 共用 G.orig_combos 保存/还原与 sync_active_stratagem_combos HUD 刷新。
	C._combo_prefix_conflict = function(c, used_list)
		local clen = #c
		for i = 1, #used_list do
			local other = used_list[i]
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

	C._combo_equals = function(a, b)
		if #a ~= #b then return false end
		for i = 1, #a do
			if a[i] ~= b[i] then return false end
		end
		return true
	end

	C._collect_local_carried_ids = function(state)
		local seen = {}
		local ids = {}
		local ents = C.local_master_inventories(state)
		if type(ents) == "table" then
			for unit, ctx in pairs(ents) do
				local inv_st = type(ctx) == "table" and ctx.state or nil
				local slots = type(inv_st) == "table" and inv_st.stratagems or nil
				if unit and C.unit_alive(unit) and type(slots) == "table" then
					for _, slot in ipairs(slots) do
						local sid = type(slot) == "table" and tonumber(slot.id) or nil
						if sid and sid > 0 and not seen[sid] then
							seen[sid] = true
							ids[#ids + 1] = sid
						end
					end
				end
			end
		end
		table.sort(ids)
		return ids
	end

	C._calc_k12_combo_sig = function(state)
		local mode = tostring(C.p("k12_combo_mode", "vanilla"))
		if mode ~= "two" and mode ~= "extra" then
			mode = "vanilla"
		end
		if mode == "vanilla" then
			return "vanilla", mode
		elseif mode == "extra" then
			local extra_n = math.floor(C.num("k12_combo_extra", 3, 1, 6) + 0.5)
			return "extra:" .. tostring(extra_n), mode
		else
			local carried = C._collect_local_carried_ids(state)
			local parts = {}
			for i = 1, #carried do
				parts[i] = tostring(carried[i])
			end
			return "two:" .. table.concat(parts, ","), mode
		end
	end

	C.k12_combo_post = function(ls, orig_combos)
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" then return end
		local sig, mode = C._calc_k12_combo_sig(C.current_game_state())
		C._k12_combo_sig = sig
		C._k12_combo_ls_ref = ls.stratagems
		if mode ~= "two" and mode ~= "extra" then
			return
		end
		local dirs = { "up", "down", "left", "right" }

		if mode == "extra" then
			local extra_n = math.floor(C.num("k12_combo_extra", 3, 1, 6) + 0.5)
			local items = {}
			local used_list = {}
			for i, s in ipairs(ls.stratagems) do
				if type(s) == "table" and type(s.combo) == "table" then
					if #s.combo >= 3 then
						items[#items + 1] = { idx = i, len = #s.combo, base = s.combo }
					else
						used_list[#used_list + 1] = s.combo
					end
				end
			end
			table.sort(items, function(a, b)
				if a.len ~= b.len then return a.len < b.len end
				return a.idx < b.idx
			end)
			for _, it in ipairs(items) do
				local s = ls.stratagems[it.idx]
				if type(orig_combos) == "table" and orig_combos[it.idx] == nil then
					orig_combos[it.idx] = s.combo
				end
				local chosen = nil
				for _ = 1, 128 do
					local cand = {}
					for j = 1, it.len do cand[j] = it.base[j] end
					for j = 1, extra_n do cand[it.len + j] = dirs[C.strat_rand_int(1, 4)] end
					if not C._combo_prefix_conflict(cand, used_list) then
						chosen = cand
						break
					end
				end
				if not chosen then
					for _ = 1, 128 do
						local cand = {}
						for j = 1, it.len do cand[j] = it.base[j] end
						for j = 1, extra_n + 1 do cand[it.len + j] = dirs[C.strat_rand_int(1, 4)] end
						if not C._combo_prefix_conflict(cand, used_list) then
							chosen = cand
							break
						end
					end
				end
				if chosen then
					s.combo = chosen
					used_list[#used_list + 1] = chosen
				else
					used_list[#used_list + 1] = s.combo
				end
			end
			return
		end

		-- mode == "two"：只给本机所有本地潜兵身上带的战备 + 豁免黄色战备分配互不相同的 2 键码（4×4=16 种；>16 退回 3 键且互不为前缀）
		local target_set = {}
		local targets = {}
		local function add_target(idx)
			local s = ls.stratagems[idx]
			if type(s) == "table" and type(s.combo) == "table" and not target_set[idx] then
				target_set[idx] = true
				targets[#targets + 1] = idx
			end
		end

		for i, s in ipairs(ls.stratagems) do
			if type(s) == "table" and C.is_strat_exempt(s) then
				add_target(i)
			end
		end
		local carried = C._collect_local_carried_ids(C.current_game_state())
		for _, sid in ipairs(carried) do
			add_target(sid)
		end

		if #targets == 0 then return end

		-- 构造全部 16 种 2 键组合并真随机洗牌
		local pairs16 = {}
		for a = 1, 4 do
			for b = 1, 4 do
				pairs16[#pairs16 + 1] = { dirs[a], dirs[b] }
			end
		end
		for i = #pairs16, 2, -1 do
			local j = C.strat_rand_int(1, i)
			pairs16[i], pairs16[j] = pairs16[j], pairs16[i]
		end

		local total = #targets
		local assigned = {}
		if total <= 16 then
			for k = 1, total do
				assigned[k] = { pairs16[k][1], pairs16[k][2] }
			end
		else
			-- 超过 16 个（多本地玩家）：保留足够 2 键前缀专供 3 键码，保证 2 键码总数 <= 16 且全部互不为前缀
			local reserve = math.ceil((total - 16) / 3)
			if reserve > 16 then reserve = 16 end
			local n2 = 16 - reserve
			for k = 1, n2 do
				assigned[k] = { pairs16[k][1], pairs16[k][2] }
			end

			local uncarried_3 = {}
			for i, s in ipairs(ls.stratagems) do
				if not target_set[i] and type(s) == "table" and type(s.combo) == "table" and #s.combo == 3 then
					uncarried_3[#uncarried_3 + 1] = s.combo
				end
			end

			local d_ord = { "up", "down", "left", "right" }
			for i = 4, 2, -1 do
				local j = C.strat_rand_int(1, i)
				d_ord[i], d_ord[j] = d_ord[j], d_ord[i]
			end

			local pool3 = {}
			for p = n2 + 1, 16 do
				local pre = pairs16[p]
				for d = 1, 4 do
					local cand = { pre[1], pre[2], d_ord[d] }
					local clash = false
					for u = 1, #uncarried_3 do
						if C._combo_equals(cand, uncarried_3[u]) then
							clash = true
							break
						end
					end
					if not clash then
						pool3[#pool3 + 1] = cand
					end
				end
			end
			-- 极端兜底：如果排重后不够，补足剩余 3 键组合
			if #pool3 < (total - n2) then
				for p = n2 + 1, 16 do
					local pre = pairs16[p]
					for d = 1, 4 do
						local cand = { pre[1], pre[2], d_ord[d] }
						local dup = false
						for q = 1, #pool3 do
							if C._combo_equals(cand, pool3[q]) then
								dup = true
								break
							end
						end
						if not dup then
							pool3[#pool3 + 1] = cand
						end
					end
				end
			end

			local idx3 = 1
			for k = n2 + 1, total do
				assigned[k] = pool3[idx3]
				idx3 = idx3 + 1
			end
		end

		for k = 1, total do
			local idx = targets[k]
			local s = ls.stratagems[idx]
			local code = assigned[k]
			if type(s) == "table" and type(code) == "table" then
				if type(orig_combos) == "table" and orig_combos[idx] == nil then
					orig_combos[idx] = s.combo
				end
				s.combo = code
			end
		end
	end

	C.step_k12_combo = function(state)
		local ls = rawget(_G, "LoadoutSettings")
		local strats_ref = type(ls) == "table" and type(ls.stratagems) == "table" and ls.stratagems or nil
		local sig, mode = C._calc_k12_combo_sig(state)

		if C._k12_combo_sig == nil and mode == "vanilla" then
			C._k12_combo_sig = "vanilla"
			C._k12_combo_ls_ref = strats_ref
			return false
		end

		local ls_rebuilt = (mode ~= "vanilla" and strats_ref ~= nil and strats_ref ~= C._k12_combo_ls_ref)
		if sig ~= C._k12_combo_sig or ls_rebuilt then
			C._k12_combo_sig = sig
			C._k12_combo_ls_ref = strats_ref
			local cm = rawget(_G, "CustomModifiersMod")
			if type(cm) == "table" and type(cm.apply_strat_scramble) == "function" then
				pcall(cm.apply_strat_scramble)
				return true
			end
		end
		return false
	end

	-- ============================================================ E063 开局/复活强制随机独立背包
	-- 原版依据：inventory_component.lua:765-806, 1495（set_backpack 接受 {backpack_path, num_uses, upgrade_value}，
	-- 自动处理 SH-20 护盾、SH-32 定向盾与无人机子实体）；state_game.lua:2180-2228（每次复活生成新角色实体）。
	C.K12_FORCE_PACK_WAIT_STATES = {
		CharacterStateDead = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
		CharacterStateExtract = true,
	}

	C._backpack_default_uses = function(bp)
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit_path) == "function" then
			local ok, cfg = pcall(lsm.get_settings_by_unit_path, lsm, bp.path)
			if ok and type(cfg) == "table" and type(cfg.backpack_info) == "table" and type(cfg.backpack_info.num_uses) == "number" then
				return cfg.backpack_info.num_uses
			end
		end
		return bp.default_uses or 0
	end

	C.step_k12_force_pack = function(state)
		local on = C.on("k12_force_pack_on", false)
		local ents = C.local_master_inventories(state)
		if type(ents) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		local can_cmd = type(ea) == "table" and type(ea.queue_command_master) == "function"

		for unit, ctx in pairs(ents) do
			local inv_st = type(ctx) == "table" and ctx.state or nil
			if type(inv_st) == "table" then
				if not unit or not C.unit_alive(unit) or C.is_unit_dead(state, unit) then
					inv_st._hb_ctl_force_pack_given = nil
				elseif on and can_cmd and not inv_st._hb_ctl_force_pack_given then
					local char_st = C.comp_master_state(state, "character", unit)
					local sname = type(char_st) == "table" and C.state_name(char_st.current_state) or nil
					local inv_ready = (inv_st.primary_weapon ~= nil)
						or (inv_st.sidearm_weapon ~= nil)
						or (type(inv_st.stratagems) == "table" and #inv_st.stratagems > 0)
					if type(char_st) == "table" and inv_ready and not (sname and C.K12_FORCE_PACK_WAIT_STATES[sname]) then
						local bp = C.K12_BACKPACK_POOL[C.strat_rand_int(1, #C.K12_BACKPACK_POOL)]
						if bp then
							local uses = C._backpack_default_uses(bp)
							inv_st._hb_ctl_force_pack_given = true
							pcall(ea.queue_command_master, unit, "inventory", "set_backpack", {
								backpack_path = bp.path,
								num_uses = uses,
								upgrade_value = 0,
							})
						end
					end
				end
			end
		end
	end

	-- ============================================================ K13 通用坐标 / 单位路径辅助
	C._k13_vec_xyz = function(v)
		if v == nil then return nil, nil, nil end
		local ok, x, y, z = pcall(function() return v.x, v.y, v.z end)
		if ok and type(x) == "number" and type(y) == "number" then
			return x, y, type(z) == "number" and z or 0
		end
		return nil, nil, nil
	end

	C._k13_make_vec3 = function(x, y, z)
		local V3 = rawget(_G, "Vector3")
		if type(V3) == "function" or (type(V3) == "table" and getmetatable(V3) and getmetatable(V3).__call) then
			local ok, v = pcall(V3, x, y, z or 0)
			if ok and v ~= nil then return v end
		end
		return { x = x, y = y, z = z or 0 }
	end

	C._k13_set_box_pos = function(box, x, y, z)
		if type(box) ~= "table" then return end
		local v3a = rawget(_G, "Vector3Aux")
		local V3 = rawget(_G, "Vector3")
		if type(v3a) == "table" and type(v3a.box) == "function" and V3 ~= nil then
			local ok_v, v = pcall(V3, x, y, z or 0)
			if ok_v and v ~= nil then
				local ok_b = pcall(v3a.box, box, v)
				if ok_b then return end
			end
		end
		box.x = x
		box.y = y
		box.z = z or 0
	end

	C._k13_unit_pos_xyz = function(u)
		if not u or not C.unit_alive(u) then return nil, nil, nil end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then
			return nil, nil, nil
		end
		local ok, pos = pcall(U.world_position, u, 0)
		if not ok or pos == nil then return nil, nil, nil end
		return C._k13_vec_xyz(pos)
	end

	C._k13_unit_settings = function(u)
		if not u then return nil end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok, cfg = pcall(lsm.get_settings_by_unit, lsm, u)
			if ok and type(cfg) == "table" then return cfg end
		end
		return nil
	end

	C._k13_unit_path_of = function(u)
		if not u then return "" end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.get_data) == "function" then
			local ok, sp = pcall(U.get_data, u, "settings_path")
			if ok and type(sp) == "string" and sp ~= "" then return sp end
		end
		local cfg = C._k13_unit_settings(u)
		if type(cfg) == "table" then
			local p = cfg.unit_path or cfg.settings_path or cfg.name
			if type(p) == "string" and p ~= "" then return p end
		end
		return ""
	end

	-- 收集某组件在 master + slave 的全部去重单位（客机上敌人/载具多在 slave）
	C._k13_collect_comp_units = function(state, comp_name, out_list, seen)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" then return end
		local added = false
		local groups = em.component_name_to_contexts
		local grp = type(groups) == "table" and groups[comp_name] or nil
		if type(grp) == "table" then
			for _, side in ipairs({ "master", "slave" }) do
				local tbl = grp[side]
				if type(tbl) == "table" then
					added = true
					for u in pairs(tbl) do
						if u and not seen[u] then
							seen[u] = true
							out_list[#out_list + 1] = u
						end
					end
				end
			end
		end
		if not added then
			if type(em.get_master_entities) == "function" then
				local ok_m, ms = pcall(em.get_master_entities, em, comp_name)
				if ok_m and type(ms) == "table" then
					for u in pairs(ms) do
						if u and not seen[u] then
							seen[u] = true
							out_list[#out_list + 1] = u
						end
					end
				end
			end
			if type(em.get_slave_entities) == "function" then
				local ok_s, ss = pcall(em.get_slave_entities, em, comp_name)
				if ok_s and type(ss) == "table" then
					for u in pairs(ss) do
						if u and not seen[u] then
							seen[u] = true
							out_list[#out_list + 1] = u
						end
					end
				end
			end
		end
	end

	-- ============================================================ E065 静音信标：阻断信标来源 0 半径警报广播
	-- 原版依据：stratagem_component.lua:246,270,424；patrol_manager.lua:509-563（L562 无视半径广播 rpc_on_patrol_alert）；
	-- state_game.lua:3544-3560（客机收到后无视半径全图拉怪）；unlock_wall(unknown_821f1f78da33e307.lua:43) 传 0 半径，
	-- 故严格按 StratagemComponent.update_slaves / rpc_activate_stratagem 调用期间标记门控，不影响诱饵/任务/撤离/开局。
	C._wrap_k13_strat_alert = function(sc)
		if type(sc) ~= "table" then return false end
		local installed = false
		if type(sc.update_slaves) == "function" and not rawget(sc, "_hb_ctl_k13_sc_us") then
			local orig_us = sc.update_slaves
			sc.update_slaves = function(self, entities, dt, ...)
				C._k13_in_strat_alert = (C._k13_in_strat_alert or 0) + 1
				local r = { pcall(orig_us, self, entities, dt, ...) }
				C._k13_in_strat_alert = math.max(0, (C._k13_in_strat_alert or 1) - 1)
				if not r[1] then error(r[2], 0) end
				return unpack(r, 2, table.maxn(r))
			end
			sc._hb_ctl_k13_sc_us = true
			C.log("装上了：StratagemComponent.update_slaves (k13_alert_guard)", "INFO")
			installed = true
		end
		if type(sc.rpc_activate_stratagem) == "function" and not rawget(sc, "_hb_ctl_k13_sc_rpc") then
			local orig_rpc = sc.rpc_activate_stratagem
			sc.rpc_activate_stratagem = function(self, ...)
				C._k13_in_strat_alert = (C._k13_in_strat_alert or 0) + 1
				local r = { pcall(orig_rpc, self, ...) }
				C._k13_in_strat_alert = math.max(0, (C._k13_in_strat_alert or 1) - 1)
				if not r[1] then error(r[2], 0) end
				return unpack(r, 2, table.maxn(r))
			end
			sc._hb_ctl_k13_sc_rpc = true
			C.log("装上了：StratagemComponent.rpc_activate_stratagem (k13_alert_guard)", "INFO")
			installed = true
		end
		return installed
	end

	C._wrap_k13_patrol_alert = function(pm)
		if type(pm) ~= "table" or type(pm.alert) ~= "function" or rawget(pm, "_hb_ctl_k13_pm_alert") then
			return false
		end
		local orig_alert = pm.alert
		pm.alert = function(self, pos, radius, unit, ...)
			if (C._k13_in_strat_alert or 0) > 0
				and type(radius) == "number" and radius <= 0
				and C.num("k13_alert_radius", 80, 0, 120) <= 0 then
				return
			end
			return orig_alert(self, pos, radius, unit, ...)
		end
		pm._hb_ctl_k13_pm_alert = true
		C.log("装上了：PatrolManager.alert (k13_silent_beacon)", "INFO")
		return true
	end

	-- ============================================================ E066 战备球粘附移动目标
	-- 原版依据：flare_01(unknown_13d6f9ad9db0e0b0.lua:4 actor="g_grenade") 挂 throwable+stratagem；
	-- network_object_settings.lua:706-717 throwable 同步 position/rotation，从端无 actor 只走 update_slaves:132 teleport；
	-- throwable_component.lua:83 主端用 Unit.destroy_actor 停动态物理（不设 is_static 保持每帧 position 同步）；
	-- stratagem_component.lua:130-142 要求 idle_frames > 5，粘附后须置 idle_frames=6 并同步 previous_position。
	C._k13_find_stick_target = function(state, flare_u, strat_st, mode, bx, by, bz, now)
		local owner = type(strat_st) == "table" and strat_st.owner_unit or nil
		local sp = C._k13_stick_spawn_t[flare_u]
		if not sp then
			local seat_u = nil
			if owner and C.unit_alive(owner) then
				local cs = C.comp_master_state(state, "character", owner) or C.comp_slave_state(state, "character", owner)
				if type(cs) == "table" and cs.current_seat_unit and C.unit_alive(cs.current_seat_unit) then
					seat_u = cs.current_seat_unit
				end
			end
			sp = { t0 = now, ignore_seat = seat_u, left_seat = (seat_u == nil) }
			C._k13_stick_spawn_t[flare_u] = sp
		end

		-- 防坐在机甲/载具里扔球瞬间自粘：球离开自己所在载具后才解除豁免
		if sp.ignore_seat and not sp.left_seat then
			local sx, sy = C._k13_unit_pos_xyz(sp.ignore_seat)
			if sx == nil then
				sp.left_seat = true
			else
				local scfg = C._k13_unit_settings(sp.ignore_seat)
				local sr = (type(scfg) == "table" and tonumber(scfg.unit_radius)) or 2.0
				local d2s = (bx - sx) * (bx - sx) + (by - sy) * (by - sy)
				if (now - sp.t0) > 0.35 and d2s > (sr + 1.5) * (sr + 1.5) then
					sp.left_seat = true
				end
			end
		end

		local cands = {}
		local seen = {}
		C._k13_collect_comp_units(state, "enemy", cands, seen)
		if mode == "enemy_vehicle" then
			C._k13_collect_comp_units(state, "vehicle", cands, seen)
		end

		local best_u, best_d2 = nil, math.huge
		local best_tx, best_ty, best_tz, best_r = 0, 0, 0, 0.8

		for i = 1, #cands do
			local u = cands[i]
			if u and u ~= flare_u and u ~= owner and C.unit_alive(u) and not C.is_unit_dead(state, u) then
				if not (u == sp.ignore_seat and not sp.left_seat) then
					local tx, ty, tz = C._k13_unit_pos_xyz(u)
					if tx ~= nil and math.abs(bz - tz) <= 2.5 then
						local cfg = C._k13_unit_settings(u)
						local r = (type(cfg) == "table" and tonumber(cfg.unit_radius)) or (C.is_enemy(u) and 0.6 or 1.8)
						local hit_r = r + 0.55
						local dx = bx - tx
						local dy = by - ty
						local d2 = dx * dx + dy * dy
						if d2 <= hit_r * hit_r and d2 < best_d2 then
							best_d2 = d2
							best_u = u
							best_tx, best_ty, best_tz, best_r = tx, ty, tz, r
						end
					end
				end
			end
		end

		return best_u, best_tx, best_ty, best_tz, best_r
	end

	C._k13_sync_stuck_flare = function(flare_u, throw_st, rec)
		local tx, ty, tz = C._k13_unit_pos_xyz(rec.target)
		if tx == nil then return false end
		local nx, ny, nz = tx + rec.ox, ty + rec.oy, tz + rec.oz
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.teleport_local_position) == "function" then
			pcall(U.teleport_local_position, flare_u, 0, C._k13_make_vec3(nx, ny, nz))
		end
		if type(throw_st) == "table" then
			if type(throw_st.position) ~= "table" then
				throw_st.position = { x = nx, y = ny, z = nz }
			else
				C._k13_set_box_pos(throw_st.position, nx, ny, nz)
			end
			throw_st.dirty = true
		end
		return true, nx, ny, nz
	end

	C._wrap_k13_throwable_stick = function(tc)
		if type(tc) ~= "table" or type(tc.update_masters) ~= "function" or rawget(tc, "_hb_ctl_k13_tc_um") then
			return false
		end
		local orig_um = tc.update_masters
		tc.update_masters = function(self, entities, dt, ...)
			local mode = tostring(C.p("k13_stick_mode", "off"))
			if mode ~= "enemy" and mode ~= "enemy_vehicle" then
				mode = "off"
			end
			if mode == "off" and next(C._k13_stuck) == nil then
				return orig_um(self, entities, dt, ...)
			end

			local state = C.current_game_state()
			if mode == "off" then
				C._k13_stuck = {}
				C._k13_stick_spawn_t = {}
				return orig_um(self, entities, dt, ...)
			end

			-- 清理不在活跃实体中的旧记录，并在 orig 之前先更新已粘附球到宿主最新位置
			if type(entities) == "table" then
				for u in pairs(C._k13_stick_spawn_t) do
					if not entities[u] or not C.unit_alive(u) then
						C._k13_stick_spawn_t[u] = nil
					end
				end
				for u, rec in pairs(C._k13_stuck) do
					local ctx = entities[u]
					local throw_st = type(ctx) == "table" and ctx.state or nil
					if not ctx or not C.unit_alive(u) then
						C._k13_stuck[u] = nil
						C._k13_stick_spawn_t[u] = nil
					elseif not rec.target or not C.unit_alive(rec.target) or C.is_unit_dead(state, rec.target) then
						-- 宿主死亡：解除粘附，球停在原地继续倒计时激活
						C._k13_stuck[u] = nil
					else
						C._k13_sync_stuck_flare(u, throw_st, rec)
					end
				end
			end

			local r = { pcall(orig_um, self, entities, dt, ...) }
			if not r[1] then
				error(r[2], 0)
			end

			-- orig 后：确保已粘附球坐标与 dirty 写出，并对飞行中未激活战备球做命中检测
			if type(entities) == "table" then
				local now = C.now_sec()
				local U = rawget(_G, "Unit")
				for u, ctx in pairs(entities) do
					local throw_st = type(ctx) == "table" and ctx.state or nil
					if u and C.unit_alive(u) and type(throw_st) == "table" then
						local rec = C._k13_stuck[u]
						if rec then
							if rec.target and C.unit_alive(rec.target) and not C.is_unit_dead(state, rec.target) then
								C._k13_sync_stuck_flare(u, throw_st, rec)
							else
								C._k13_stuck[u] = nil
							end
						elseif throw_st.has_been_thrown == true then
							local strat_st = C.comp_master_state(state, "stratagem", u)
							if type(strat_st) == "table" and not strat_st.abort and not strat_st.has_been_enabled
								and not C.is_strat_id_exempt(strat_st.stratagem_id) then
								local bx, by, bz = C._k13_unit_pos_xyz(u)
								if bx ~= nil then
									local target, tx, ty, tz, tr = C._k13_find_stick_target(state, u, strat_st, mode, bx, by, bz, now)
									if target then
										local dx, dy, dz = bx - tx, by - ty, bz - tz
										local dxy = math.sqrt(dx * dx + dy * dy)
										local max_off = math.max(0.1, tr * 0.6)
										if dxy > max_off and dxy > 1e-4 then
											dx = dx / dxy * max_off
											dy = dy / dxy * max_off
										end
										dz = C.clamp(dz, 0.3, 1.5)
										local new_rec = { target = target, ox = dx, oy = dy, oz = dz }
										C._k13_stuck[u] = new_rec
										-- 按原版 throwable_component.lua:83 销毁动态物理刚体（不置 is_static 以保持同步）
										if type(U) == "table" and type(U.destroy_actor) == "function" then
											local has_act = true
											if type(U.actor) == "function" then
												local ok_a, act = pcall(U.actor, u, "g_grenade")
												has_act = (ok_a and act ~= nil)
											end
											if has_act then
												pcall(U.destroy_actor, u, "g_grenade")
											end
										end
										local ok_s, nx, ny, nz = C._k13_sync_stuck_flare(u, throw_st, new_rec)
										-- 粘上瞬间置 idle_frames=6 并对齐 previous_position，否则永不激活
										strat_st.idle_frames = 6
										if ok_s and type(strat_st.previous_position) == "table" then
											C._k13_set_box_pos(strat_st.previous_position, nx, ny, nz)
										end
									end
								end
							end
						end
					end
				end
			end

			return unpack(r, 2, table.maxn(r))
		end
		tc._hb_ctl_k13_tc_um = true
		C.log("装上了：ThrowableComponent.update_masters (k13_sticky_beacon)", "INFO")
		return true
	end

	-- ============================================================ E067 盲盒空投 + E070 余震 + E064 过载 + E066 idle_frames 协同
	-- 原版依据：stratagem_component.lua:122-185（update_masters 在 idle_frames>5 且 activation_time 归零同帧依次调
	-- spawn_stratagem_hellpod 与 trigger_rpc_event("rpc_activate_stratagem", ...)）；
	-- stratagem_component.lua:300-302,178（thrown_direction 仅存于主端 state，需在激活前缓存）；
	-- network_object_settings.lua:1229-1250（stratagem_id 为 uint7 同步字段；从端 setup_slave 缓存 stratagem_info 不重绘光柱）；
	-- character_state_seated.lua:22（坐车时过载取 current_seat_unit 坐标）。
	C.get_overload_owner_pos = function(owner_unit)
		if not owner_unit or not C.unit_alive(owner_unit) then
			return nil
		end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then
			return nil
		end
		local st = C.current_game_state()
		local cs = C.comp_master_state(st, "character", owner_unit) or C.comp_slave_state(st, "character", owner_unit)
		local seat_u = type(cs) == "table" and cs.current_seat_unit or nil
		if seat_u and C.unit_alive(seat_u) then
			local ok_v, vpos = pcall(U.world_position, seat_u, 0)
			if ok_v and vpos ~= nil then
				return vpos
			end
		end
		local ok_p, pos = pcall(U.world_position, owner_unit, 0)
		return (ok_p and pos ~= nil) and pos or nil
	end

	C._k13_blind_pool = function(exclude_id)
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) ~= "table" or type(ls.stratagems) ~= "table" then
			return {}
		end
		local pool_ex = {}
		local pool_all = {}
		for i, s in ipairs(ls.stratagems) do
			if type(s) == "table" and not C.is_strat_exempt(s) and not C.STRAT_DROP_BAN[s.name] then
				local sid = tonumber(s.id) or i
				local has_payload = (type(s.unit) == "string" and s.unit ~= "") or (s.spawn_hellpod == true)
				if sid > 0 and has_payload then
					pool_all[#pool_all + 1] = sid
					if sid ~= exclude_id then
						pool_ex[#pool_ex + 1] = sid
					end
				end
			end
		end
		return (#pool_ex > 0) and pool_ex or pool_all
	end

	C._wrap_stratagem_overload = function(sc)
		if type(sc) ~= "table" or type(sc.update_masters) ~= "function" or rawget(sc, "_hb_ctl_strat_sc_um") then
			return false
		end
		local orig_um = sc.update_masters
		sc.update_masters = function(self, entities, dt, ...)
			-- E066：已粘附的战备球每帧对齐 previous_position 并保持 idle_frames >= 6，防止移动目标冻结倒计时
			if type(entities) == "table" and next(C._k13_stuck) ~= nil then
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if C._k13_stuck[u] and type(st) == "table" then
						if st.abort or (st.has_been_enabled and type(st.activation_time) == "number" and st.activation_time <= 0) then
							C._k13_stuck[u] = nil
						else
							local bx, by, bz = C._k13_unit_pos_xyz(u)
							if bx ~= nil then
								if type(st.previous_position) ~= "table" then
									st.previous_position = { x = bx, y = by, z = bz }
								else
									C._k13_set_box_pos(st.previous_position, bx, by, bz)
								end
							end
							if (tonumber(st.idle_frames) or 0) < 6 then
								st.idle_frames = 6
							end
						end
					end
				end
			end

			local overload_pct = C.num("k12_overload_pct", 0, 0, 50)
			local blind_pct = C.num("k13_blind_pct", 0, 0, 100)
			local aftershock_n = math.floor(C.num("k13_aftershock_n", 0, 0, 2) + 0.5)
			local aftershock_delay = math.floor(C.num("k13_aftershock_delay", 4, 2, 8) + 0.5)

			if (overload_pct <= 0 and blind_pct <= 0 and aftershock_n <= 0) or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end

			-- 激活前从主端 state 缓存 thrown_direction，同时检查是否存在待激活信标
			local has_active = false
			local cached_dirs = {}
			for u, ctx in pairs(entities) do
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) == "table" and not st.abort and type(st.activation_time) == "number" and st.activation_time > 0 then
					has_active = true
					local dx, dy = C._k13_vec_xyz(st.thrown_direction)
					if dx ~= nil then
						cached_dirs[st] = { x = dx, y = dy, z = 0 }
					end
				end
			end
			if not has_active then
				return orig_um(self, entities, dt, ...)
			end

			local orig_spawn = self.spawn_stratagem_hellpod
			local orig_rpc = self.trigger_rpc_event
			if type(orig_spawn) ~= "function" or type(orig_rpc) ~= "function" then
				return orig_um(self, entities, dt, ...)
			end

			local raw_spawn = rawget(self, "spawn_stratagem_hellpod")
			local raw_rpc = rawget(self, "trigger_rpc_event")
			local pending_rpc = nil

			local function find_activating_state(strat_id, owner_unit)
				local fallback_u, fallback_st = nil, nil
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and not st.abort and not st._hb_k13_handled
						and st.stratagem_id == strat_id
						and type(st.activation_time) == "number" and st.activation_time <= 0 then
						if st.owner_unit == owner_unit then
							return u, st
						elseif not fallback_st then
							fallback_u, fallback_st = u, st
						end
					end
				end
				return fallback_u, fallback_st
			end

			local wrapped_spawn = function(s, peer_id, pos, dir, strat_id, upg, owner_unit, ...)
				pending_rpc = nil
				local eff_pos = pos
				local eff_id = strat_id
				local eff_upg = upg or 0

				local act_u, act_st = find_activating_state(strat_id, owner_unit)
				if act_st then
					act_st._hb_k13_handled = true
				end
				if act_u then
					C._k13_stuck[act_u] = nil
					C._k13_stick_spawn_t[act_u] = nil
				end

				if not C._k13_in_aftershock then
					-- 1) E067 盲盒空投：每球只掷一次，排除豁免与 DROP_BAN，upgrade_value 用 0
					if blind_pct > 0 and not C.is_strat_id_exempt(eff_id)
						and (not act_st or not act_st._hb_k13_blind_rolled) then
						if act_st then
							act_st._hb_k13_blind_rolled = true
						end
						if C.strat_rand() * 100.0 < blind_pct then
							local pool = C._k13_blind_pool(eff_id)
							if #pool > 0 then
								local new_id = pool[C.strat_rand_int(1, #pool)]
								eff_id = new_id
								eff_upg = 0
								if act_st then
									act_st.stratagem_id = new_id
									act_st.upgrade_value = 0
									local ls = rawget(_G, "LoadoutSettings")
									if type(ls) == "table" and type(ls.stratagems) == "table" and ls.stratagems[new_id] then
										act_st.stratagem_info = ls.stratagems[new_id]
									end
								end
							end
						end
					end

					-- 2) E064 过载误砸自身：非豁免且 owner 存活时把落点换到投掷者（坐车取载具）
					if overload_pct > 0
						and not C.is_strat_id_exempt(eff_id)
						and owner_unit ~= nil
						and C.unit_alive(owner_unit) then
						if C.strat_rand() * 100.0 < overload_pct then
							local self_pos = C.get_overload_owner_pos(owner_unit)
							if self_pos ~= nil then
								eff_pos = self_pos
								C._k12_overload_hud_until = C.now_sec() + 3.0
							end
						end
					end

					if eff_pos ~= pos or eff_id ~= strat_id or eff_upg ~= (upg or 0) then
						pending_rpc = {
							orig_id = strat_id,
							eff_id = eff_id,
							eff_upg = eff_upg,
							eff_pos = eff_pos,
							owner_unit = owner_unit,
						}
					end

					-- 3) E070 进攻战备余震：仅红色 offensive 非豁免战备入队，深拷贝 pos 与缓存的 thrown_direction
					if aftershock_n > 0 then
						local ls = rawget(_G, "LoadoutSettings")
						local def = type(ls) == "table" and type(ls.stratagems) == "table" and ls.stratagems[eff_id] or nil
						if type(def) == "table" and def.stratagem_type == "offensive" and not C.is_strat_exempt(def) then
							local px, py, pz = C._k13_vec_xyz(eff_pos)
							if px ~= nil then
								local dx, dy = C._k13_vec_xyz(dir)
								if dx == nil and act_st and cached_dirs[act_st] then
									dx, dy = cached_dirs[act_st].x, cached_dirs[act_st].y
								end
								if dx == nil or (dx == 0 and dy == 0) then
									dx, dy = 0, 1
								end
								C._k13_aftershock_q[#C._k13_aftershock_q + 1] = {
									comp = s,
									state = C.current_game_state(),
									pos = { x = px, y = py, z = pz },
									dir = { x = dx, y = dy, z = 0 },
									id = eff_id,
									upg = eff_upg,
									owner_unit = owner_unit,
									remaining = math.min(2, aftershock_n),
									delay = aftershock_delay,
									timer = aftershock_delay,
								}
							end
						end
					end
				end

				return orig_spawn(s, peer_id, eff_pos, dir, eff_id, eff_upg, owner_unit, ...)
			end

			local wrapped_rpc = function(s, ev_name, pos, strat_id, upg, owner_unit, ...)
				local use_pos = pos
				local use_id = strat_id
				local use_upg = upg
				if ev_name == "rpc_activate_stratagem"
					and type(pending_rpc) == "table"
					and (pending_rpc.orig_id == strat_id or pending_rpc.eff_id == strat_id)
					and pending_rpc.owner_unit == owner_unit then
					use_pos = pending_rpc.eff_pos
					use_id = pending_rpc.eff_id
					use_upg = pending_rpc.eff_upg
					pending_rpc = nil
				end
				return orig_rpc(s, ev_name, use_pos, use_id, use_upg, owner_unit, ...)
			end

			local r = {
				pcall(C.with_overrides, self, {
					spawn_stratagem_hellpod = wrapped_spawn,
					trigger_rpc_event = wrapped_rpc,
				}, orig_um, self, entities, dt, ...)
			}

			-- 若原方法来自类元表，清掉 raw 影子字段保持实例干净
			if raw_spawn == nil and rawget(self, "spawn_stratagem_hellpod") == orig_spawn then
				rawset(self, "spawn_stratagem_hellpod", nil)
			end
			if raw_rpc == nil and rawget(self, "trigger_rpc_event") == orig_rpc then
				rawset(self, "trigger_rpc_event", nil)
			end

			if not r[1] then
				error(r[2], 0)
			end
			return unpack(r, 2, table.maxn(r))
		end
		sc._hb_ctl_strat_sc_um = true
		C.log("装上了：StratagemComponent.update_masters (k12_overload/k13_blind_aftershock_stick)", "INFO")
		return true
	end

	-- E070 余震延迟触发队列推进（每帧由 tick_strat 驱动）
	C.step_k13_aftershock = function(state, dt)
		local q = C._k13_aftershock_q
		if type(q) ~= "table" or #q == 0 then return end
		if C.num("k13_aftershock_n", 0, 0, 2) <= 0 then
			C._k13_aftershock_q = {}
			return
		end
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		local net = rawget(_G, "Network")
		local peer_id = (type(net) == "table" and type(net.peer_id) == "function") and net.peer_id() or 0
		local i = 1
		while i <= #q do
			local it = q[i]
			if type(it) ~= "table" or (it.state ~= nil and state ~= nil and it.state ~= state) then
				table.remove(q, i)
			else
				it.timer = (it.timer or 0) - dtv
				if it.timer <= 0 then
					local comp = it.comp
					if type(state) == "table" and type(state.entity_manager) == "table"
						and type(state.entity_manager.components) == "table"
						and type(state.entity_manager.components.stratagem) == "table" then
						comp = state.entity_manager.components.stratagem
					end
					if type(comp) == "table" and type(comp.spawn_stratagem_hellpod) == "function" then
						local vpos = C._k13_make_vec3(it.pos.x, it.pos.y, it.pos.z)
						local vdir = C._k13_make_vec3(it.dir.x, it.dir.y, 0)
						local safe_owner = (it.owner_unit and C.unit_alive(it.owner_unit)) and it.owner_unit or nil
						C._k13_in_aftershock = true
						local ok_s, err_s = pcall(comp.spawn_stratagem_hellpod, comp, peer_id, vpos, vdir, it.id, it.upg or 0, safe_owner)
						if not ok_s then
							C.log_limited("k13_aftershock_spawn", err_s)
						end
						if type(comp.trigger_rpc_event) == "function" then
							local ok_r, err_r = pcall(comp.trigger_rpc_event, comp, "rpc_activate_stratagem", vpos, it.id, it.upg or 0, safe_owner)
							if not ok_r then
								C.log_limited("k13_aftershock_rpc", err_r)
							end
						end
						C._k13_in_aftershock = false
						C._k13_aftershock_hud_until = C.now_sec() + 2.0
					end
					it.remaining = (it.remaining or 1) - 1
					if it.remaining > 0 then
						it.timer = it.delay or 4
						i = i + 1
					else
						table.remove(q, i)
					end
				else
					i = i + 1
				end
			end
		end
	end

	-- ============================================================ E068 增援仓制导 + E069 增援落地招怪
	-- 原版依据：
	-- - E068：state_game.lua:1480-1486, 2111-2121（spawn_local_player 在复活玩家本机跑，is_first_spawn 区分首降）；
	--   targeted_strike_component.lua:35-45（原版官方体型排序用 settings.unit_radius，同半径按护甲/血量决胜）。
	-- - E069：state_game.lua:3156-3185（rpc_on_respawn 在房主单人/联机均必触发，3 人同复活也只发 1 次）；
	--   custom_modifiers.lua:845, 6325（safe_spawn_ring 同阵营刷怪并严格遵守同屏上限）。
	C._k13_find_biggest_enemy = function(state, cx, cy, radius)
		local cands = {}
		local seen = {}
		C._k13_collect_comp_units(state, "enemy", cands, seen)
		local r2 = radius * radius
		local best_u = nil
		local best_rad = -1
		local best_tough = -1
		local best_d2 = math.huge
		local best_tx, best_ty, best_tz = 0, 0, 0

		for i = 1, #cands do
			local u = cands[i]
			if u and C.unit_alive(u) and not C.is_unit_dead(state, u) then
				local tx, ty, tz = C._k13_unit_pos_xyz(u)
				if tx ~= nil then
					local dx = tx - cx
					local dy = ty - cy
					local d2 = dx * dx + dy * dy
					if d2 <= r2 then
						local cfg = C._k13_unit_settings(u)
						local urad = (type(cfg) == "table" and tonumber(cfg.unit_radius)) or 1
						local hi = type(cfg) == "table" and type(cfg.health_info) == "table" and cfg.health_info or nil
						local armor = hi and (tonumber(hi.armor_max) or tonumber(hi.armor_min)) or 0
						local hp = hi and tonumber(hi.health) or 0
						local tough = math.max(armor, hp)
						local better = false
						if urad > best_rad + 1e-4 then
							better = true
						elseif math.abs(urad - best_rad) <= 1e-4 then
							if tough > best_tough + 1e-4 then
								better = true
							elseif math.abs(tough - best_tough) <= 1e-4 and d2 < best_d2 then
								better = true
							end
						end
						if better then
							best_u = u
							best_rad = urad
							best_tough = tough
							best_d2 = d2
							best_tx, best_ty, best_tz = tx, ty, tz
						end
					end
				end
			end
		end

		return best_u, best_tx, best_ty, best_tz
	end

	C._wrap_k13_respawn_hooks = function(sg)
		if type(sg) ~= "table" then return false end
		local installed = false

		if type(sg.spawn_local_player) == "function" and not rawget(sg, "_hb_ctl_k13_sg_slp") then
			local orig_slp = sg.spawn_local_player
			sg.spawn_local_player = function(self, pos, player_index, pad_number, ...)
				local use_pos = pos
				local guide_r = C.num("k13_guide_radius", 0, 0, 20)
				if guide_r > 0 and pos ~= nil then
					local pinfo = type(self.players) == "table" and self.players[player_index] or nil
					local is_first = (type(pinfo) == "table" and pinfo.is_first_spawn == true)
					if not is_first then
						local px, py = C._k13_vec_xyz(pos)
						if px ~= nil then
							local cx, cy = px, py
							-- 消除原版 L1480-1484 的 1~5m 随机偏移：若 respawn_position 未触发屏幕外回退（<=10m），以它为圆心
							if self.respawn_position ~= nil then
								local rx, ry = C._k13_vec_xyz(self.respawn_position)
								if rx ~= nil then
									local d2 = (px - rx) * (px - rx) + (py - ry) * (py - ry)
									if d2 <= 100.0 then
										cx, cy = rx, ry
									end
								end
							end
							local best_u, tx, ty, tz = C._k13_find_biggest_enemy(self, cx, cy, guide_r)
							if best_u then
								use_pos = C._k13_make_vec3(tx, ty, tz)
							end
						end
					end
				end
				return orig_slp(self, use_pos, player_index, pad_number, ...)
			end
			sg._hb_ctl_k13_sg_slp = true
			C.log("装上了：StateGame.spawn_local_player (k13_guided_reinforce)", "INFO")
			installed = true
		end

		if type(sg.rpc_on_respawn) == "function" and not rawget(sg, "_hb_ctl_k13_sg_ror") then
			local orig_ror = sg.rpc_on_respawn
			sg.rpc_on_respawn = function(self, sender, pos, spawn_owner_unit, flare_unit, player_indices, ...)
				local r = { pcall(orig_ror, self, sender, pos, spawn_owner_unit, flare_unit, player_indices, ...) }
				if not r[1] then
					error(r[2], 0)
				end
				if self.is_server == true and pos ~= nil then
					local summon_n = math.floor(C.num("k13_summon_n", 0, 0, 8) + 0.5)
					if summon_n > 0 then
						local summon_delay = math.floor(C.num("k13_summon_delay", 3, 1, 6) + 0.5)
						local px, py, pz = C._k13_vec_xyz(pos)
						if px ~= nil then
							C._k13_summon_q[#C._k13_summon_q + 1] = {
								state = self,
								pos = { x = px, y = py, z = pz },
								timer = summon_delay,
								count = summon_n,
							}
						end
					end
				end
				return unpack(r, 2, table.maxn(r))
			end
			sg._hb_ctl_k13_sg_ror = true
			C.log("装上了：StateGame.rpc_on_respawn (k13_reinforce_summon)", "INFO")
			installed = true
		end

		return installed
	end

	C.step_k13_summon = function(state, dt)
		local q = C._k13_summon_q
		if type(q) ~= "table" or #q == 0 then return end
		if C.num("k13_summon_n", 0, 0, 8) <= 0 then
			C._k13_summon_q = {}
			return
		end
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		local cm = rawget(_G, "CustomModifiersMod")
		local spawn_fn = type(cm) == "table" and cm.safe_spawn_ring or nil
		local i = 1
		while i <= #q do
			local it = q[i]
			if type(it) ~= "table" or (it.state ~= nil and state ~= nil and it.state ~= state) then
				table.remove(q, i)
			else
				it.timer = (it.timer or 0) - dtv
				if it.timer <= 0 then
					if type(state) == "table" and state.is_server == true and type(spawn_fn) == "function" then
						local ok, err = pcall(spawn_fn, state, it.pos, it.count, "rush", 6, 12)
						if not ok then
							C.log_limited("k13_summon_spawn", err)
						end
					end
					table.remove(q, i)
				else
					i = i + 1
				end
			end
		end
	end

	-- ============================================================ E074 玩家雷霆弹幕 Mk3 毒云运行时识别（绝不碰虫 Boss 毒池）
	-- 原版依据：gameobject_toxic_area 被雷霆弹幕 Mk3(FlowCallbacks.spawn_entity_on_position:66-76) 与
	-- 虫族 Boss 毒球(ExplosiveComponent.update_masters:68) 共用且 owner_unit 均为 nil；
	-- 通过 FlowCallbacks 标记仅放行玩家雷霆毒云，虫 Boss 毒池与火山岩浆(lava_area) 100% 免疫。
	C._wrap_k13_toxic_area = function(fc, sae)
		local installed = false
		if type(fc) == "table" and type(fc.spawn_entity_on_position) == "function" and not rawget(fc, "_hb_ctl_k13_fc_spawn") then
			local orig_se = fc.spawn_entity_on_position
			fc.spawn_entity_on_position = function(args, ...)
				local is_player_toxic = (type(args) == "table" and args.unit_path == C.K13_TOXIC_AREA_UNIT)
				if is_player_toxic then
					C._k13_flow_toxic_depth = (C._k13_flow_toxic_depth or 0) + 1
				end
				local r = { pcall(orig_se, args, ...) }
				if is_player_toxic then
					C._k13_flow_toxic_depth = math.max(0, (C._k13_flow_toxic_depth or 1) - 1)
				end
				if not r[1] then error(r[2], 0) end
				return unpack(r, 2, table.maxn(r))
			end
			fc._hb_ctl_k13_fc_spawn = true
			C.log("装上了：FlowCallbacks.spawn_entity_on_position (k13_player_toxic_area)", "INFO")
			installed = true
		end

		if type(sae) == "table" and type(sae.setup_master) == "function" and not rawget(sae, "_hb_ctl_k13_sae_sm") then
			local orig_sm = sae.setup_master
			sae.setup_master = function(self, unit, ctx, data, ...)
				local r = { pcall(orig_sm, self, unit, ctx, data, ...) }
				if not r[1] then error(r[2], 0) end
				if (C._k13_flow_toxic_depth or 0) > 0 then
					local area_dur = C.num("k13_area_dur", 1.0, 0.5, 4.0)
					if math.abs(area_dur - 1.0) > 1e-4 and type(ctx) == "table" and type(ctx.state) == "table" then
						local up = C._k13_unit_path_of(unit)
						if (up == "" or up == C.K13_TOXIC_AREA_UNIT) and type(ctx.state.time_until_end) == "number" then
							ctx.state.time_until_end = math.max(0.5, ctx.state.time_until_end * area_dur)
						end
					end
				end
				return unpack(r, 2, table.maxn(r))
			end
			sae._hb_ctl_k13_sae_sm = true
			C.log("装上了：SpawnAreaEffectComponent.setup_master (k13_player_toxic_area)", "INFO")
			installed = true
		end

		return installed
	end

	if type(bus.hud_add) == "function" then
		bus.hud_add("k12_overload", 315, function(state, now)
			if C.num("k12_overload_pct", 0, 0, 50) <= 0 then
				return nil
			end
			if (C._k12_overload_hud_until or 0) <= (now or C.now_sec()) then
				return nil
			end
			local col_fn = rawget(_G, "Color")
			local col = type(col_fn) == "function" and col_fn(255, 255, 70, 70) or { 255, 255, 70, 70 }
			return { { "战备过载：砸向自己！", col } }
		end)
		bus.hud_add("k13_aftershock", 316, function(state, now)
			if C.num("k13_aftershock_n", 0, 0, 2) <= 0 then
				return nil
			end
			local t_now = now or C.now_sec()
			if (C._k13_aftershock_hud_until or 0) <= t_now then
				return nil
			end
			local col_fn = rawget(_G, "Color")
			local col = type(col_fn) == "function" and col_fn(255, 255, 190, 60) or { 255, 255, 190, 60 }
			return { { "战备余震：二次打击！", col } }
		end)
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_strat_hooks = function()
		C._wrap_strat_inventory_cm(rawget(_G, "InventoryComponent"))
		C._wrap_hud_draw_stratagem(rawget(_G, "Hud"))
		C._wrap_stratagem_overload(rawget(_G, "StratagemComponent"))
		C._wrap_k13_strat_alert(rawget(_G, "StratagemComponent"))
		C._wrap_k13_patrol_alert(rawget(_G, "PatrolManager"))
		C._wrap_k13_throwable_stick(rawget(_G, "ThrowableComponent"))
		C._wrap_k13_respawn_hooks(rawget(_G, "StateGame"))
		C._wrap_k13_toxic_area(rawget(_G, "FlowCallbacks"), rawget(_G, "SpawnAreaEffectComponent"))
	end

	C.reset_strat = function(in_exit)
		pcall(C.reconcile_slot_blocks, C.current_game_state(), true)
		C._strat_layer_acc = 0.5
		C._k12_replace_cd = {}
		C._k12_combo_sig = nil
		C._k12_combo_ls_ref = nil
		C._k12_overload_hud_until = 0
		C._k13_in_strat_alert = 0
		C._k13_stuck = {}
		C._k13_stick_spawn_t = {}
		C._k13_aftershock_q = {}
		C._k13_in_aftershock = false
		C._k13_aftershock_hud_until = 0
		C._k13_summon_q = {}
		C._k13_flow_toxic_depth = 0
		pcall(C.sync_strat_layer)
	end

	C.tick_strat = function(state, dt)
		C.install_strat_hooks()
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		C._strat_layer_acc = (C._strat_layer_acc or 0) + dtv
		if C._strat_layer_acc >= 0.5 then
			C._strat_layer_acc = C._strat_layer_acc - 0.5
			if C._strat_layer_acc >= 0.5 then C._strat_layer_acc = 0 end
			pcall(C.sync_strat_layer)
		end
		pcall(C.reconcile_slot_blocks, state, false)
		pcall(C.step_k12_combo, state)
		pcall(C.step_k12_force_pack, state)
		pcall(C.step_k13_aftershock, state, dtv)
		pcall(C.step_k13_summon, state, dtv)
	end

	bus.on_tick("controls_strat", C.tick_strat)
	bus.on_reset("controls_strat", C.reset_strat)
	end
end
