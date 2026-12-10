-- HellBox 控件游戏侧 K10 / K11（hellbox_controls_ammo.lua，2026-12-04 批次 3 C/D 部分）
-- 共用全局 HellBoxControls 表：通过 C.add_weapon_layer_contrib 复用统一武器表控件层，
-- 实现 K10（E048 弹匣容量/强制单发/换弹耗时、E049 辅助重炮单人快装两档、E051 打空换枪与 218 防连换；E050 按准入条件未做）
-- 及 K11（E052 手雷携带上限、E053 碰地即爆冲击雷与盲盒随机引信、E054 随机元素手雷池、E055 子母分裂手雷二段爆炸）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function"
		and type(C) == "table" and type(C.p) == "function"
		and type(C.add_weapon_layer_contrib) == "function" then
		HellBoxControls = C

	C._k10_last_swap_at = C._k10_last_swap_at or {}
	C._k10_empty_swap_at = C._k10_empty_swap_at or {}
	C._k10_swap_hits = C._k10_swap_hits or {}
	-- K11 手雷魔改状态表
	C._k11_cluster_queue = C._k11_cluster_queue or {}
	C._k11_last_cap_ic = C._k11_last_cap_ic or nil
	C._k11_last_cap_val = C._k11_last_cap_val or nil

	-- 玩家 4 种普通手雷白名单（lua__generated__settings_paths.lua:71-74；严禁碰 C4 / 战备球 / 榴弹发射器 / 敌军手雷）
	C.K11_GRENADE_KEYS = {
		equipment_grenade_01 = true,
		equipment_grenade_incendiary = true,
		equipment_grenade_stun = true,
		equipment_grenade_smoke = true,
	}
	C.K11_GRENADE_PATHS = {
		["equipment/equipment_grenade_01"] = true,
		["equipment/equipment_grenade_incendiary"] = true,
		["equipment/equipment_grenade_stun"] = true,
		["equipment/equipment_grenade_smoke"] = true,
	}
	C.K11_GRENADE_POOL_ITEMS = {
		{ key = "k11_pool_frag_on", path = "equipment/equipment_grenade_01" },
		{ key = "k11_pool_incendiary_on", path = "equipment/equipment_grenade_incendiary" },
		{ key = "k11_pool_stun_on", path = "equipment/equipment_grenade_stun" },
		{ key = "k11_pool_smoke_on", path = "equipment/equipment_grenade_smoke" },
	}

	-- 原版 magazines==0 / magazines_max==0 的一次性无备弹支援武器（nuclear-safe 过滤）
	-- wep_law_01 (EAT-17, cap=1, mag=0/0)：完全不改；wep_mg_02 (MGX-42, cap=300/400, mag=0/0)：不进单发/换弹，仅允许倍率模式缩放弹匣
	C.K10_DISPOSABLE_NO_RELOAD = {
		wep_law_01 = true,
		wep_mg_02 = true,
	}

	-- 可丢地走 weapon_pickup（network_object_settings.lua:794 num_mags 为 uint4，上限 15）的实弹支援武器
	C.K10_PICKUP_MAG_CAP_15 = {
		wep_mg_01 = true,
		wep_20mm_cannon = true,
	}

	-- ============================================================ K10 E048 + E049 武器表控件层贡献者
	-- 原版依据：
	-- - firearm_component.lua:43-59,245-253,451-476；launcher_component.lua:153-168,240-296,446-471；
	--   flameweapon_component.lua:48-85,192-221,475-493（喷火打空 rounds<0 换弹读 reload_duration_fast）
	-- - network_object_settings.lua:504(firearm uint8=255),534(launcher uint4=15),577(flame uint4=15),794(weapon_pickup uint4=15)
	-- - unknown_87e69473edc11d04.lua (wep_rpg_01) & unknown_8049e9a380f4bbbd.lua (wep_missile_launcher_01)：
	--   全游戏仅此 2 把带 attributes.assisted_reload=true，且原版 move_speed_reload=0、turn_speed_reload=0、magazines=0/0
	-- - unknown_d6fb8039aa4c2c05.lua (wep_shotgun_02) & unknown_e1cf5be00df312ea.lua (wep_bolt_action_01)：
	--   带 attributes.add_single_rounds=true，原版 magazines/magazines_max 已是单发颗数，保总弹量不可再乘 magazine_capacity
	C._calc_k10_single_mags = function(is_max, net_cap)
		return function(base_v, tbl, key, saved)
			local orig_m = tonumber(base_v)
			if not orig_m or orig_m <= 0 then
				return nil
			end
			local wi = type(tbl) == "table" and tbl.weapon_info or nil
			local attrs = type(wi) == "table" and wi.attributes or nil
			-- 逐发装填武器（SG-8 惩罚者 / M2016 宪法）的 magazines 已是单发弹药颗数，不再乘 magazine_capacity
			if type(attrs) == "table" and attrs.add_single_rounds == true then
				return math.min(net_cap, math.max(1, math.floor(orig_m + 0.5)))
			end
			local cap_rec = type(saved) == "table" and saved["weapon_info.magazine_capacity"] or nil
			local orig_cap = (type(cap_rec) == "table" and tonumber(cap_rec.v))
				or (type(wi) == "table" and tonumber(wi.magazine_capacity))
				or 1
			if orig_cap < 1 then orig_cap = 1 end
			local target = math.floor(orig_cap * orig_m + 0.5)
			if target < orig_m then target = orig_m end
			if target > net_cap then target = net_cap end
			if not is_max then
				-- 确保 magazines 不大于换算后的 magazines_max
				local mx_rec = type(saved) == "table" and saved["weapon_info.magazines_max"] or nil
				local orig_mx = (type(mx_rec) == "table" and tonumber(mx_rec.v))
					or (type(wi) == "table" and tonumber(wi.magazines_max))
					or nil
				if orig_mx and orig_mx > 0 then
					local mx_target = math.min(net_cap, math.max(orig_mx, math.floor(orig_cap * orig_mx + 0.5)))
					if target > mx_target then
						target = mx_target
					end
				end
			end
			return math.max(1, target)
		end
	end

	C.add_weapon_layer_contrib("k10_ammo", function(layer)
		local parts = {}

		-- 1) E048 弹匣容量 / 强制单发 / 换弹耗时
		local mag_mode = tostring(C.p("k10_mag_mode", "mult"))
		if mag_mode ~= "single" then
			mag_mode = "mult"
		end
		local mag_mult = C.num("k10_mag_mult", 1.0, 0.20, 5.00)
		local keep_ammo = C.on("k10_single_keep_ammo_on", true)
		local rel_mult = C.num("k10_reload_mult", 1.0, 0.25, 4.00)

		if mag_mode == "single" then
			local single_sig = "m:single:" .. (keep_ammo and "1" or "0")
			parts[#parts + 1] = single_sig
			local calc_mag_99 = C._calc_k10_single_mags(false, 99)
			local calc_mx_99 = C._calc_k10_single_mags(true, 99)
			local calc_mag_15 = C._calc_k10_single_mags(false, 15)
			local calc_mx_15 = C._calc_k10_single_mags(true, 15)

			for key, kind in pairs(C.WEAPON_KIND) do
				if (kind == "firearm" or kind == "launcher" or kind == "flame") and not C.K10_DISPOSABLE_NO_RELOAD[key] then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.magazine_capacity"] = { set = 1 }
					e["weapon_info.attributes.chambered"] = { set = false }
					if keep_ammo then
						local cap15 = (kind == "launcher" or kind == "flame" or C.K10_PICKUP_MAG_CAP_15[key])
						local net_cap = cap15 and 15 or 99
						e["weapon_info.magazines"] = {
							calc = cap15 and calc_mag_15 or calc_mag_99,
							min = 1,
							max = net_cap,
							sig = single_sig .. ":m:" .. net_cap,
						}
						e["weapon_info.magazines_max"] = {
							calc = cap15 and calc_mx_15 or calc_mx_99,
							min = 1,
							max = net_cap,
							sig = single_sig .. ":mx:" .. net_cap,
						}
					end
				end
			end
		elseif math.abs(mag_mult - 1.0) > 1e-4 then
			parts[#parts + 1] = string.format("m:x%.3f", mag_mult)
			for key, kind in pairs(C.WEAPON_KIND) do
				if (kind == "firearm" and key ~= "wep_law_01") or kind == "launcher" or kind == "flame" then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.magazine_capacity"] = { mult = mag_mult, min = 1 }
				end
			end
		end

		if math.abs(rel_mult - 1.0) > 1e-4 then
			parts[#parts + 1] = string.format("r:x%.3f", rel_mult)
			for key, kind in pairs(C.WEAPON_KIND) do
				if (kind == "firearm" and not C.K10_DISPOSABLE_NO_RELOAD[key]) or kind == "launcher" or kind == "flame" then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.reload_duration"] = { mult = rel_mult, min = 0.05 }
					e["weapon_info.reload_duration_fast"] = { mult = rel_mult, min = 0.05 }
				end
			end
		end

		-- 2) E049 重炮单人快装（仅对 assisted 类：wep_rpg_01、wep_missile_launcher_01）
		local heavy_mode = tostring(C.p("k10_heavy_reload_mode", "vanilla"))
		if heavy_mode == "with_pack" or heavy_mode == "no_pack" then
			local heavy_dur = C.num("k10_heavy_reload_dur", 1.0, 0.5, 5.0)
			local heavy_move = C.num("k10_heavy_reload_move", 0.50, 0.0, 1.0)
			local heavy_mags = math.floor(C.num("k10_heavy_reload_mags", 6, 2, 12) + 0.5)
			parts[#parts + 1] = string.format("h:%s:%.2f:%.2f:%d", heavy_mode, heavy_dur, heavy_move, heavy_mags)
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "assisted" then
					local e = C.ensure_layer_entry(layer, key)
					e["weapon_info.reload_duration"] = { set = heavy_dur, min = 0.05 }
					e["weapon_info.reload_duration_fast"] = { set = heavy_dur, min = 0.05 }
					e["weapon_info.move_speed_reload"] = { set = heavy_move, min = 0.0, max = 1.0 }
					-- 原版重炮 turn_speed_reload=0 会锁死转身；允许装填移动时同步放开转身
					if heavy_move > 1e-4 then
						e["weapon_info.turn_speed_reload"] = { set = 1.0 }
					end
					if heavy_mode == "no_pack" then
						e["weapon_info.attributes.assisted_reload"] = { set = false }
						e["weapon_info.magazines"] = { set = heavy_mags, min = 1, max = 15 }
						e["weapon_info.magazines_max"] = { set = heavy_mags, min = 1, max = 15 }
					end
				end
			end
		end

		return (#parts > 0) and table.concat(parts, ",") or ""
	end)

	-- 注册新贡献者后触发下一帧控件层重算
	C._wep_layer_acc = 0.5

	-- ============================================================ K10 E051 打空换枪（持枪人本机，只限 primary_weapon）
	-- 原版依据：
	-- - firearm_component.lua:285-295 / flameweapon_component.lua:214-225 / launcher_component.lua:47（rounds 归 0 边沿）
	-- - beamweapon_component.lua:179-201（主端 heat 跨 1 过热；从端另有 overheated）
	-- - arcweapon_component.lua:171-200（无弹匣，按松手发射次数兜底）
	-- - character_state_melee.lua:7,10 & melee_component.lua:203（太刀挥砍发给武器 unit 的 melee 命令）
	-- - character_state_reload.lua:147-192（on_exit(unit, ctx, ...) 触发 218 reload_surprise，同开时 1 秒内防连换）
	C.is_local_primary_weapon = function(state, weapon_unit)
		if not weapon_unit then return nil end
		local wielder = C.weapon_wielder(weapon_unit)
		if not wielder then return nil end
		if not C.is_local_master_char(state, wielder) then return nil end
		if C.is_unit_dead(state, wielder) or C.is_unit_seated(state, wielder) then return nil end
		local inv = C.comp_slave_state(state, "inventory", wielder) or C.comp_master_state(state, "inventory", wielder)
		if type(inv) ~= "table" or inv.primary_weapon ~= weapon_unit then
			return nil
		end
		return wielder
	end

	C._is_melee_primary_weapon = function(weapon_unit)
		if not weapon_unit then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.has_component) == "function" then
			local ok_m, has_m = pcall(ea.has_component, weapon_unit, "meleeweapon")
			if ok_m and has_m then return true end
		end
		local U = rawget(_G, "Unit")
		if type(U) == "table" then
			if type(U.is_a) == "function" then
				local ok_a, is_s = pcall(U.is_a, weapon_unit, "equipment/wep_saber_01")
				if ok_a and is_s then return true end
			end
			if type(U.get_data) == "function" then
				local ok_d, sp = pcall(U.get_data, weapon_unit, "settings_path")
				if ok_d and sp == "equipment/wep_saber_01" then return true end
			end
		end
		return false
	end

	C._try_k10_empty_swap = function(state, wielder, weapon_unit)
		if not C.on("k10_empty_swap_on", false) then return false end
		if not wielder or not C.is_local_master_char(state, wielder) then return false end
		if C.is_unit_dead(state, wielder) or C.is_unit_seated(state, wielder) then return false end
		local now = C.now_sec()
		-- 1 秒防抖（同样覆盖 218 换弹惊喜刚刚换完枪后的 1 秒）
		if (now - (C._k10_last_swap_at[wielder] or -99)) < 1.0 - 1e-6 then
			return false
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" or type(cm.trigger_random_weapon_unit) ~= "function" then
			return false
		end
		local ok, swapped = pcall(cm.trigger_random_weapon_unit, wielder)
		if ok and swapped then
			C._k10_last_swap_at[wielder] = now
			C._k10_empty_swap_at[wielder] = now
			if weapon_unit then
				C._k10_swap_hits[weapon_unit] = nil
			end
			return true
		end
		return false
	end

	C._record_k10_fallback_hit = function(state, wielder, weapon_unit)
		if not C.on("k10_empty_swap_on", false) or not wielder or not weapon_unit then return false end
		local now = C.now_sec()
		local limit = math.floor(C.num("k10_empty_swap_hits", 15, 5, 30) + 0.5)
		local rec = C._k10_swap_hits[weapon_unit]
		if type(rec) ~= "table" then
			rec = { count = 0, at = now }
			C._k10_swap_hits[weapon_unit] = rec
		end
		rec.count = (tonumber(rec.count) or 0) + 1
		rec.at = now
		if rec.count >= limit then
			rec.count = 0
			return C._try_k10_empty_swap(state, wielder, weapon_unit)
		end
		return false
	end

	-- 1) FirearmComponent / FlameweaponComponent：rounds 从 >0 变 <=0 且非换弹中
	C._wrap_ammo_rounds_um = function(cls, mark, label)
		if type(cls) ~= "table" or type(cls.update_masters) ~= "function" then return false end
		if rawget(cls, mark) then return true end
		local orig_um = cls.update_masters
		cls.update_masters = function(self, entities, dt, ...)
			if not C.on("k10_empty_swap_on", false) or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end
			local state = C.current_game_state()
			local tracked = nil
			if true then
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and (tonumber(st.rounds) or 0) > 0 and not st.is_reloading then
						local w = C.is_local_primary_weapon(state, u)
						if w then
							tracked = tracked or {}
							tracked[#tracked + 1] = { u = u, st = st, w = w }
						end
					end
				end
			end
			local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			if ok and tracked then
				for i = 1, #tracked do
					local t = tracked[i]
					if (tonumber(t.st.rounds) or 0) <= 0 and not t.st.is_reloading then
						pcall(C._try_k10_empty_swap, state, t.w, t.u)
					end
				end
			end
			if not ok then error(r1, 0) end
			return r1, r2, r3
		end
		cls[mark] = true
		C.log("装上了：" .. label, "INFO")
		return true
	end

	-- 2) LauncherComponent：do_fire 扣弹归 0（兼容非标主武器发射器）
	C._wrap_ammo_launcher_df = function(lc)
		if type(lc) ~= "table" or type(lc.do_fire) ~= "function" then return false end
		if rawget(lc, "_hb_ctl_ammo_lc_df") then return true end
		local orig_df = lc.do_fire
		lc.do_fire = function(self, unit, st, a3)
			if not C.on("k10_empty_swap_on", false) then
				return orig_df(self, unit, st, a3)
			end
			local state = C.current_game_state()
			local pre_pos = type(st) == "table" and (tonumber(st.rounds) or 0) > 0 and not st.is_reloading
			local w = pre_pos and C.is_local_primary_weapon(state, unit) or nil
			if not w then
				return orig_df(self, unit, st, a3)
			end
			local ok, r1, r2, r3 = pcall(orig_df, self, unit, st, a3)
			if ok and type(st) == "table" and (tonumber(st.rounds) or 0) <= 0 and not st.is_reloading then
				pcall(C._try_k10_empty_swap, state, w, unit)
			end
			if not ok then error(r1, 0) end
			return r1, r2, r3
		end
		lc._hb_ctl_ammo_lc_df = true
		C.log("装上了：LauncherComponent.do_fire (k10_empty_swap)", "INFO")
		return true
	end

	-- 3) BeamweaponComponent：主端 heat 跨 1 过热边沿（同步兼容 overheated 标志边沿）
	C._wrap_ammo_beam_um = function(bc)
		if type(bc) ~= "table" or type(bc.update_masters) ~= "function" then return false end
		if rawget(bc, "_hb_ctl_ammo_bc_um") then return true end
		local orig_um = bc.update_masters
		bc.update_masters = function(self, entities, dt, ...)
			if not C.on("k10_empty_swap_on", false) or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end
			local state = C.current_game_state()
			local tracked = nil
			if true then
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local pre_h = tonumber(st.heat) or 0
						local pre_ov = st.overheated == true
						if pre_h < 1.0 - 1e-4 or not pre_ov then
							local w = C.is_local_primary_weapon(state, u)
							if w then
								tracked = tracked or {}
								tracked[#tracked + 1] = { u = u, st = st, w = w, pre_h = pre_h, pre_ov = pre_ov }
							end
						end
					end
				end
			end
			local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			if ok and tracked then
				for i = 1, #tracked do
					local t = tracked[i]
					local post_h = tonumber(t.st.heat) or 0
					local post_ov = t.st.overheated == true
					local hit_edge = (t.pre_h < 1.0 - 1e-4 and post_h >= 1.0 - 1e-4)
						or (not t.pre_ov and post_ov)
					if hit_edge then
						pcall(C._try_k10_empty_swap, state, t.w, t.u)
					end
				end
			end
			if not ok then error(r1, 0) end
			return r1, r2, r3
		end
		bc._hb_ctl_ammo_bc_um = true
		C.log("装上了：BeamweaponComponent.update_masters (k10_empty_swap)", "INFO")
		return true
	end

	-- 4) ArcweaponComponent：电弧主武器按实际松手发射次数兜底换枪
	C._wrap_ammo_arc_um = function(ac)
		if type(ac) ~= "table" or type(ac.update_masters) ~= "function" then return false end
		if rawget(ac, "_hb_ctl_ammo_ac_um") then return true end
		local orig_um = ac.update_masters
		ac.update_masters = function(self, entities, dt, ...)
			if not C.on("k10_empty_swap_on", false) or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end
			local state = C.current_game_state()
			local fired = nil
			if true then
				local dtv = (type(dt) == "number" and dt > 0) and dt or 0
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and st.was_charging == true and not st.charging then
						local h = math.max((tonumber(st.heat) or 0) - (tonumber(st.heat_dissipation_per_second) or 0) * dtv, 0)
						if h >= (tonumber(st.min_heat_to_fire) or 0) then
							local w = C.is_local_primary_weapon(state, u)
							if w then
								fired = fired or {}
								fired[#fired + 1] = { u = u, w = w }
							end
						end
					end
				end
			end
			local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			if ok and fired then
				for i = 1, #fired do
					pcall(C._record_k10_fallback_hit, state, fired[i].w, fired[i].u)
				end
			end
			if not ok then error(r1, 0) end
			return r1, r2, r3
		end
		ac._hb_ctl_ammo_ac_um = true
		C.log("装上了：ArcweaponComponent.update_masters (k10_empty_swap)", "INFO")
		return true
	end

	-- 5) MeleeComponent：太刀主武器（仅 meleeweapon / wep_saber_01，排除实弹枪刺刀）按挥砍次数兜底换枪
	C._wrap_ammo_melee_cm = function(mc)
		if type(mc) ~= "table" or type(mc.command_master) ~= "function" then return false end
		if rawget(mc, "_hb_ctl_ammo_mc_cm") then return true end
		local orig_cm = mc.command_master
		mc.command_master = function(self, unit, ctx, cmd, arg, ...)
			local state = nil
			if cmd ~= "melee" or not C.on("k10_empty_swap_on", false) or not C._is_melee_primary_weapon(unit) then
				return orig_cm(self, unit, ctx, cmd, arg, ...)
			end
			local state = C.current_game_state()
			local w = C.is_local_primary_weapon(state, unit)
			if not w then
				return orig_cm(self, unit, ctx, cmd, arg, ...)
			end
			local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, arg, ...)
			if ok then
				pcall(C._record_k10_fallback_hit, state, w, unit)
			end
			if not ok then error(r1, 0) end
			return r1, r2, r3
		end
		mc._hb_ctl_ammo_mc_cm = true
		C.log("装上了：MeleeComponent.command_master (k10_empty_swap)", "INFO")
		return true
	end

	-- 6) CharacterStateReload.on_exit(unit, ctx, ...)：与 218 reload_surprise 同开时 1 秒内防连换两次
	C._wrap_ammo_reload_exit = function(csr)
		if type(csr) ~= "table" or type(csr.on_exit) ~= "function" then return false end
		if rawget(csr, "_hb_ctl_ammo_csr_exit") then return true end
		local orig_exit = csr.on_exit
		csr.on_exit = function(unit, ctx, ...)
			local cs = type(ctx) == "table" and ctx.state or nil
			local now = C.now_sec()
			if C.on("k10_empty_swap_on", false) and type(cs) == "table" and cs.reload_surprise == true then
				-- 若该潜兵在 1.0 秒内刚因 E051 打空换过枪，本次换弹退出屏蔽 218 换弹惊喜避免连换
				if (now - (C._k10_empty_swap_at[unit] or -99)) < 1.0 - 1e-6 then
					return C.with_overrides(cs, { reload_surprise = false }, orig_exit, unit, ctx, ...)
				end
				-- 正常触发 218 换弹惊喜（非打断换弹：原版 L151-153 仅在 not is_reloading 时换枪）时，刷新防抖时间戳防止 1 秒内 E051 再换
				local was_aborted = false
				local cur_w = cs.current_weapon
				if cur_w then
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.state_master_interface) == "function" then
						local ok_w, ws = pcall(ea.state_master_interface, cur_w, "weapon")
						if ok_w and type(ws) == "table" and ws.is_reloading == true then
							was_aborted = true
						end
					else
						local state = C.current_game_state()
						local ws = C.comp_master_state(state, "firearm", cur_w)
							or C.comp_master_state(state, "launcher", cur_w)
							or C.comp_master_state(state, "flameweapon", cur_w)
						if type(ws) == "table" and ws.is_reloading == true then
							was_aborted = true
						end
					end
				end
				local ok, r1, r2, r3 = pcall(orig_exit, unit, ctx, ...)
				if ok and unit and not was_aborted then
					C._k10_last_swap_at[unit] = now
				end
				if not ok then error(r1, 0) end
				return r1, r2, r3
			end
			return orig_exit(unit, ctx, ...)
		end
		csr._hb_ctl_ammo_csr_exit = true
		C.log("装上了：CharacterStateReload.on_exit (k10_empty_swap_dedup)", "INFO")
		return true
	end

	-- ============================================================ K11 手雷系统魔改（E052～E055）
	-- 原版依据：
	-- - lua__generated__settings_paths.lua:71-74 & unknown_3318.../b363.../95a3.../d518...（4 种玩家手雷表）
	-- - lua__components__inventory_component.lua:5,424,512-548,834,1054,1175（var_0_0=2 上限、prepare_throw、set_grenades）
	-- - lua__settings__network_object_settings.lua:461-463（num_grenades 为 uint4 最大 15，硬锁 12）
	-- - lua__settings__network_object_settings.lua:689-705（explosive 仅同步 armed / has_collided / owner_unit）
	-- - lua__components__explosive_component.lua:12-174（setup/update_masters/update_slaves/command_master、explode_on_impact、sweep_info）
	C._is_player_grenade = function(unit, settings_hint)
		if not unit and not settings_hint then return false end
		local key = C.identify_weapon_key(unit, settings_hint)
		if key ~= nil then
			return C.K11_GRENADE_KEYS[key] == true
		end
		if unit then
			local U = rawget(_G, "Unit")
			if type(U) == "table" then
				if type(U.get_data) == "function" then
					local ok_d, sp = pcall(U.get_data, unit, "settings_path")
					if ok_d and type(sp) == "string" then
						return C.K11_GRENADE_PATHS[sp] == true
					end
				end
				if type(U.is_a) == "function" then
					for path in pairs(C.K11_GRENADE_PATHS) do
						local ok_i, yes = pcall(U.is_a, unit, path)
						if ok_i and yes then
							return true
						end
					end
				end
			end
		end
		return false
	end

	-- 1) E052 手雷携带上限（与 better_gear.lua 共享 _G._hb_grenade_cap 及 C.grenade_cap_override 协调）
	C.grenade_cap_override = function()
		local cap = math.floor(C.num("k11_grenade_cap", 2, 1, 12) + 0.5)
		if cap ~= 2 then
			return cap
		end
		return nil
	end

	C._is_better_gear_active = function()
		local bg = rawget(_G, "BetterGear")
		if type(bg) == "table" and type(bg.is_active) == "function" then
			return bg.is_active() == true
		end
		local bl = rawget(_G, "BetterLoadout")
		if type(bl) == "table" and type(bl.is_balance_game) == "function" then
			return bl.is_balance_game() == true
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" and type(cm.param_on) == "function" then
			local ok, on = pcall(cm.param_on, "better_gear_balance")
			if ok and on == true then
				return true
			end
		end
		return type(bl) == "table" and type(bl.is_active_game) == "function" and bl.is_active_game() == true
	end

	C.effective_grenade_cap = function()
		local ov = C.grenade_cap_override()
		if ov ~= nil then
			return ov
		end
		return C._is_better_gear_active() and 3 or 2
	end

	C._set_inv_grenade_upvalue_fallback = function(cap)
		cap = math.floor(C.clamp(tonumber(cap) or 2, 1, 12) + 0.5)
		local dbg = rawget(_G, "debug")
		local ic = rawget(_G, "InventoryComponent")
		if type(dbg) ~= "table" or type(dbg.getupvalue) ~= "function" or type(dbg.setupvalue) ~= "function"
			or type(ic) ~= "table" or type(ic.has_full_ammo) ~= "function" then
			return false
		end
		local bg = rawget(_G, "BetterGear")
		local orig_hf = rawget(ic, "_hb_bg_orig_has_full_ammo")
			or (type(bg) == "table" and bg._orig_has_full_ammo)
			or ic.has_full_ammo
		if type(orig_hf) ~= "function" then
			return false
		end
		local ok, done = pcall(function()
			local idx = (rawget(ic, "_hb_gren_cap_upv_fn") == orig_hf) and rawget(ic, "_hb_gren_cap_upv_idx") or nil
			if type(idx) == "number" then
				local name, val = dbg.getupvalue(orig_hf, idx)
				if not (name and type(val) == "number") then
					idx = nil
				end
			end
			if not idx then
				local cur_cap = rawget(_G, "_hb_grenade_cap")
				local fallback_idx = nil
				for i = 1, 16 do
					local name, val = dbg.getupvalue(orig_hf, i)
					if not name then break end
					if type(val) == "number" then
						if val == 2 or val == 3 or (type(cur_cap) == "number" and val == cur_cap) then
							idx = i
							break
						elseif not fallback_idx and val >= 1 and val <= 15 then
							fallback_idx = i
						end
					end
				end
				idx = idx or fallback_idx
			end
			if idx then
				ic._hb_gren_cap_upv_fn = orig_hf
				ic._hb_gren_cap_upv_idx = idx
				dbg.setupvalue(orig_hf, idx, cap)
				_G._hb_grenade_cap = cap
				if type(bg) == "table" then
					bg.current_grenade_cap = cap
				end
				return true
			end
			return false
		end)
		return ok and done == true
	end

	C.sync_k11_grenade_cap = function(state)
		local want = C.effective_grenade_cap()
		local ic = rawget(_G, "InventoryComponent")
		local cur = rawget(_G, "_hb_grenade_cap")
		local prev = C._k11_last_cap_val
		if ic and (cur ~= want or C._k11_last_cap_ic ~= ic) then
			local bg = rawget(_G, "BetterGear")
			if type(bg) == "table" and type(bg.sync_grenade_cap) == "function" then
				pcall(bg.sync_grenade_cap)
			end
			if rawget(_G, "_hb_grenade_cap") ~= want or C._k11_last_cap_ic ~= ic then
				C._set_inv_grenade_upvalue_fallback(want)
			end
			C._k11_last_cap_ic = ic
			C._k11_last_cap_val = want
		end
		-- 上限调低或关掉放回时，把本机潜兵超出的 num_grenades 钳回新上限
		if type(state) == "table" and ((prev ~= nil and want < prev) or want <= 2) then
			local ea = rawget(_G, "EntityAux")
			for _, u in ipairs(C.all_alive_avatars(state)) do
				if C.is_local_master_char(state, u) then
					local inv = C.comp_master_state(state, "inventory", u)
					if type(inv) == "table" and (tonumber(inv.num_grenades) or 0) > want then
						if type(ea) == "table" and type(ea.queue_command_master) == "function" then
							pcall(ea.queue_command_master, u, "inventory", "set_grenades", want)
						end
					end
				end
			end
		end
		return want
	end

	-- E052 HUD：原版只画 2 个手雷图标；仅在 K11 上限 ≠ 原版(2) 时于左下角显示「手雷 xN」
	bus.hud_add("k11_grenade_cap", 340, function(state, now)
		if C.grenade_cap_override() == nil then return nil end
		local col_fn = rawget(_G, "Color")
		local col = type(col_fn) == "function" and col_fn(255, 255, 210, 120) or { 255, 255, 210, 120 }
		local lines = {}
		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_local_master_char(state, u) then
				local inv = C.comp_master_state(state, "inventory", u) or C.comp_slave_state(state, "inventory", u)
				if type(inv) == "table" then
					local n = math.max(0, math.floor((tonumber(inv.num_grenades) or 0) + 0.5))
					lines[#lines + 1] = { string.format("手雷 x%d", n), col }
				end
			end
		end
		return #lines > 0 and lines or nil
	end)

	-- 2) E053 手雷引信模式：通过统一武器表控件层改 4 种玩家手雷表（绝不碰 C4 / 榴弹发射器 / 战备球 / 敌雷）
	C.add_weapon_layer_contrib("k11_grenade", function(layer)
		local fuse_mode = tostring(C.p("k11_fuse_mode", "vanilla"))
		if fuse_mode == "impact" then
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "grenade" then
					local e = C.ensure_layer_entry(layer, key)
					e["explosive_info.explode_on_impact"] = { set = true }
					-- 同时启用原版 ExplosiveComponent.lua:75-100 的 sweep_info，确保未配置 on_explosive_collided 的普通手雷碰地必爆
					e["explosive_info.sweep_info"] = {
						raw = { start_delay = 0.08, interval = 0.08, radius = 0.18 },
						sig = "k11_imp_sweep",
					}
				end
			end
			return "g:impact"
		elseif fuse_mode == "random" then
			for key, kind in pairs(C.WEAPON_KIND) do
				if kind == "grenade" then
					local e = C.ensure_layer_entry(layer, key)
					-- 利用原生同步字段 has_collided：双端开启 explode_on_impact 且推迟从端 vfx_timer=999，由主端随机倒数归零置 has_collided=true 同步全端起爆
					e["explosive_info.explode_on_impact"] = { set = true }
					e["explosive_info.time_until_explosion"] = { set = 999 }
				end
			end
			return "g:random"
		end
		return ""
	end)

	-- 再次标记控件层重算
	C._wep_layer_acc = 0.5

	-- 3) E054 随机元素手雷 + E052 兜底挂钩（InventoryComponent）
	C._pick_k11_random_grenade = function()
		if not C.on("k11_rand_elem_on", false) then return nil end
		local pool = {}
		local app = rawget(_G, "Application")
		local can_get = type(app) == "table" and type(app.can_get) == "function" and app.can_get or nil
		for i = 1, #C.K11_GRENADE_POOL_ITEMS do
			local item = C.K11_GRENADE_POOL_ITEMS[i]
			if C.on(item.key, true) then
				local ok_res = true
				if can_get then
					local ok_c, has = pcall(can_get, "unit", item.path)
					if ok_c and has == false then
						ok_res = false
					end
				end
				if ok_res then
					pool[#pool + 1] = item.path
				end
			end
		end
		if #pool == 0 then
			return nil
		end
		local idx = math.floor(C.wep_rand() * #pool) + 1
		if idx < 1 then idx = 1 elseif idx > #pool then idx = #pool end
		return pool[idx]
	end

	C._wrap_k11_inventory = function(ic)
		if type(ic) ~= "table" then return false end
		-- 保留最原始 has_full_ammo 引用供 upvalue 查找，与 better_gear.lua 共享 _hb_bg_orig_has_full_ammo
		if type(ic.has_full_ammo) == "function" and type(rawget(ic, "_hb_bg_orig_has_full_ammo")) ~= "function" then
			ic._hb_bg_orig_has_full_ammo = ic.has_full_ammo
		end
		if not rawget(ic, "_hb_ctl_k11_inv_cap") then
			if type(ic.set_loadout) == "function" then
				local orig_sl = ic.set_loadout
				ic.set_loadout = function(self, unit, ctx, ...)
					local ok, r1, r2, r3 = pcall(orig_sl, self, unit, ctx, ...)
					if not ok then error(r1, 0) end
					local ov = C.grenade_cap_override()
					if ov ~= nil and type(ctx) == "table" and type(ctx.state) == "table" and type(self.set_protected) == "function" then
						pcall(self.set_protected, self, ctx.state, "num_grenades", ov)
					end
					return r1, r2, r3
				end
			end
			if type(ic.ammo_pickup) == "function" then
				local orig_ap = ic.ammo_pickup
				ic.ammo_pickup = function(self, unit, ctx, ...)
					local ok, r1, r2, r3 = pcall(orig_ap, self, unit, ctx, ...)
					if not ok then error(r1, 0) end
					local ov = C.grenade_cap_override()
					if ov ~= nil and type(ctx) == "table" and type(ctx.state) == "table" and type(self.set_protected) == "function" then
						pcall(self.set_protected, self, ctx.state, "num_grenades", ov)
					end
					return r1, r2, r3
				end
			end
			if type(ic.has_full_ammo) == "function" then
				local orig_hf = ic.has_full_ammo
				ic.has_full_ammo = function(inv_state, ...)
					local ov = C.grenade_cap_override()
					if ov ~= nil and type(inv_state) == "table" and (tonumber(inv_state.num_grenades) or 0) < ov then
						return false
					end
					return orig_hf(inv_state, ...)
				end
			end
			ic._hb_ctl_k11_inv_cap = true
			C.log("装上了：InventoryComponent (k11_grenade_cap)", "INFO")
		end
		-- E054 随机元素手雷：仅在 prepare_throw 且 arg==nil（普通手雷、非 C4）时临时覆写 grenade_unit_path
		if type(ic.command_master) == "function" and not rawget(ic, "_hb_ctl_k11_inv_cm") then
			local orig_cm = ic.command_master
			ic.command_master = function(self, unit, ctx, cmd, arg, ...)
				if cmd == "prepare_throw" and arg == nil and C.on("k11_rand_elem_on", false) then
					local st = type(ctx) == "table" and ctx.state or nil
					local state = C.current_game_state()
					if type(st) == "table" and (tonumber(st.num_grenades) or 0) > 0
						and C.is_player(unit) and C.is_local_master_char(state, unit) then
						local chosen = C._pick_k11_random_grenade()
						if chosen then
							return C.with_overrides(st, { grenade_unit_path = chosen }, orig_cm, self, unit, ctx, cmd, arg, ...)
						end
					end
				end
				return orig_cm(self, unit, ctx, cmd, arg, ...)
			end
			ic._hb_ctl_k11_inv_cm = true
			C.log("装上了：InventoryComponent.command_master (k11_rand_elem)", "INFO")
		end
		return true
	end

	-- 4) E055 子母分裂手雷（仅主端手雷爆炸触发一次，延迟在周围 360°/N 半径 2.5m 补 N 次 safe_explosion，不生成新实体绝不递归）
	C._enqueue_k11_cluster = function(grenade_unit, ei)
		if not C.on("k11_cluster_on", false) or not grenade_unit then return false end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then return false end
		local ok_p, pos = pcall(U.world_position, grenade_unit, 0)
		if not ok_p or not pos then return false end
		local cx = tonumber(pos.x) or 0
		local cy = tonumber(pos.y) or 0
		local cz = tonumber(pos.z) or 0

		local n = math.floor(C.num("k11_cluster_count", 3, 2, 5) + 0.5)
		local delay = C.num("k11_cluster_delay", 0.8, 0.4, 1.5)
		local ratio = C.num("k11_cluster_power", 0.55, 0.25, 1.00)

		local orig_p = math.max(tonumber(ei and ei.center_power) or 0, tonumber(ei and ei.blast_power) or 0)
		local sub_dmg = (orig_p > 0) and math.max(50, math.floor(orig_p * ratio + 0.5)) or 50
		local orig_r = tonumber(ei and ei.blast_radius) or 3.5
		local sub_rad = C.clamp(orig_r * 0.72, 2.0, 4.0)

		local extra_status = nil
		if type(ei) == "table" and type(ei.hit_status_effects) == "table" and #ei.hit_status_effects > 0 then
			extra_status = {}
			for i = 1, #ei.hit_status_effects do
				extra_status[i] = ei.hit_status_effects[i]
			end
		end

		local ring_r = 2.5
		local base_ang = C.wep_rand() * (math.pi * 2)
		local now = C.now_sec()
		local q = C._k11_cluster_queue
		local added = 0
		for i = 1, n do
			if #q >= 40 then break end
			local ang = base_ang + (i - 1) * (math.pi * 2 / n)
			-- 0.04s 轻错峰避免单帧触及 safe_explosion 的 frame_explosions>=4 预算上限
			q[#q + 1] = {
				due = now + delay + (i - 1) * 0.04,
				x = cx + math.cos(ang) * ring_r,
				y = cy + math.sin(ang) * ring_r,
				z = cz,
				dmg = sub_dmg,
				rad = sub_rad,
				status = extra_status,
				retries = 0,
			}
			added = added + 1
		end
		return added > 0
	end

	C._make_k11_vec3 = function(x, y, z)
		local V3 = rawget(_G, "Vector3")
		if V3 ~= nil then
			local ok, v = pcall(V3, x, y, z)
			if ok and v ~= nil then
				return v
			end
		end
		return { x = x, y = y, z = z }
	end

	C._step_k11_cluster = function(state)
		if not C.on("k11_cluster_on", false) then
			if #C._k11_cluster_queue > 0 then
				C._k11_cluster_queue = {}
			end
			return
		end
		local q = C._k11_cluster_queue
		if #q == 0 or type(state) ~= "table" then return end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" or type(cm.safe_explosion) ~= "function" then return end

		local now = C.now_sec()
		local keep = {}
		for i = 1, #q do
			local rec = q[i]
			if now >= (rec.due or 0) then
				local pos = C._make_k11_vec3(rec.x, rec.y, rec.z)
				local ok, fired = pcall(cm.safe_explosion, state, pos, rec.dmg, rec.rad, nil, rec.status)
				if not (ok and fired) then
					rec.retries = (rec.retries or 0) + 1
					if rec.retries < 10 then
						keep[#keep + 1] = rec
					end
				end
			else
				keep[#keep + 1] = rec
			end
		end
		C._k11_cluster_queue = keep
	end

	-- 5) ExplosiveComponent 挂钩（支撑 E053 盲盒随机引信主从同步 + sweep_timer 热切换兜底 + E055 子母分裂主端起爆捕捉）
	C._wrap_k11_explosive = function(ec)
		if type(ec) ~= "table" then return false end
		if type(ec.setup_master) == "function" and not rawget(ec, "_hb_ctl_k11_exp_sm") then
			local orig_sm = ec.setup_master
			ec.setup_master = function(self, unit, ctx, arg, ...)
				if tostring(C.p("k11_fuse_mode", "vanilla")) ~= "random" then
					return orig_sm(self, unit, ctx, arg, ...)
				end
				local ok, r1, r2, r3 = pcall(orig_sm, self, unit, ctx, arg, ...)
				if not ok then error(r1, 0) end
				if type(ctx) == "table" and type(ctx.state) == "table"
					and C._is_player_grenade(unit, ctx.settings) then
					local fmin = C.num("k11_fuse_min", 0.4, 0.4, 1.5)
					local fmax = C.num("k11_fuse_max", 5.0, 2.0, 6.0)
					if fmin > fmax then fmin, fmax = fmax, fmin end
					ctx.state.detonation_timer = fmin + C.wep_rand() * (fmax - fmin)
					ctx.state._hb_k11_rand_fuse = true
				end
				return r1, r2, r3
			end
			ec._hb_ctl_k11_exp_sm = true
			C.log("装上了：ExplosiveComponent.setup_master (k11_fuse)", "INFO")
		end
		if type(ec.setup_slave) == "function" and not rawget(ec, "_hb_ctl_k11_exp_ss") then
			local orig_ss = ec.setup_slave
			ec.setup_slave = function(self, unit, ctx, arg, ...)
				if tostring(C.p("k11_fuse_mode", "vanilla")) ~= "random" then
					return orig_ss(self, unit, ctx, arg, ...)
				end
				local ok, r1, r2, r3 = pcall(orig_ss, self, unit, ctx, arg, ...)
				if not ok then error(r1, 0) end
				if type(ctx) == "table" and type(ctx.state) == "table"
					and C._is_player_grenade(unit, ctx.settings) then
					ctx.state.vfx_timer = 999
					ctx.state._hb_k11_rand_slave = true
				end
				return r1, r2, r3
			end
			ec._hb_ctl_k11_exp_ss = true
			C.log("装上了：ExplosiveComponent.setup_slave (k11_fuse)", "INFO")
		end
		if type(ec.command_master) == "function" and not rawget(ec, "_hb_ctl_k11_exp_cm") then
			local orig_cm = ec.command_master
			ec.command_master = function(self, unit, ctx, cmd, arg, ...)
				if cmd == "on_collided" and type(ctx) == "table" and type(ctx.state) == "table" then
					if (ctx.state._hb_k11_rand_fuse or tostring(C.p("k11_fuse_mode", "vanilla")) == "random")
						and C._is_player_grenade(unit, ctx.settings) then
						-- 盲盒随机引信期间拦截普通弹跳碰撞，防止提前炸
						return
					end
				end
				return orig_cm(self, unit, ctx, cmd, arg, ...)
			end
			ec._hb_ctl_k11_exp_cm = true
			C.log("装上了：ExplosiveComponent.command_master (k11_fuse)", "INFO")
		end
		if type(ec.update_masters) == "function" and not rawget(ec, "_hb_ctl_k11_exp_um") then
			local orig_um = ec.update_masters
			ec.update_masters = function(self, entities, dt, ...)
				local dtv = (type(dt) == "number" and dt > 0) and dt or 0
				local cluster_on = C.on("k11_cluster_on", false)
				local watch_cluster = nil
				if type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						local ei = type(st) == "table" and st.explosive_info or nil
						if type(st) == "table" and type(ei) == "table" then
							-- 热切换进 impact 导致已捏在手里的手雷缺 sweep_timer 时补初值，防止原版 L84 nil 运算报错
							if type(ei.sweep_info) == "table" and st.sweep_timer == nil then
								st.sweep_timer = ei.sweep_info.start_delay or ei.sweep_info.interval or 0.08
							end
							if st.armed and not st.has_exploded then
								if st._hb_k11_rand_fuse and type(st.detonation_timer) == "number" and (st.detonation_timer - dtv) < 0 then
									-- 主端随机引信归零：置原版同步字段 has_collided=true 通知全端从端同时起爆
									st.has_collided = true
									st.dirty = true
								end
								if cluster_on and not st._hb_k11_cluster_queued
									and st.owner_unit and C.is_player(st.owner_unit)
									and C._is_player_grenade(u, ctx.settings) then
									watch_cluster = watch_cluster or {}
									watch_cluster[#watch_cluster + 1] = { u = u, st = st, ei = ei }
								end
							end
						end
					end
				end
				if not watch_cluster then
					return orig_um(self, entities, dt, ...)
				end
				local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
				if ok then
					for i = 1, #watch_cluster do
						local w = watch_cluster[i]
						if w.st.has_exploded == true and not w.st._hb_k11_cluster_queued then
							w.st._hb_k11_cluster_queued = true
							pcall(C._enqueue_k11_cluster, w.u, w.ei)
						end
					end
				end
				if not ok then error(r1, 0) end
				return r1, r2, r3
			end
			ec._hb_ctl_k11_exp_um = true
			C.log("装上了：ExplosiveComponent.update_masters (k11_fuse_cluster)", "INFO")
		end
		if type(ec.update_slaves) == "function" and not rawget(ec, "_hb_ctl_k11_exp_us") then
			local orig_us = ec.update_slaves
			ec.update_slaves = function(self, entities, dt, ...)
				if tostring(C.p("k11_fuse_mode", "vanilla")) ~= "random" and type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" and st._hb_k11_rand_slave and st.armed and not st.has_exploded then
							if st.has_collided then
								st.vfx_timer = -1
							elseif type(st.vfx_timer) == "number" and st.vfx_timer > 10 then
								st.vfx_timer = 1.9
							end
						end
					end
				end
				return orig_us(self, entities, dt, ...)
			end
			ec._hb_ctl_k11_exp_us = true
			C.log("装上了：ExplosiveComponent.update_slaves (k11_fuse_guard)", "INFO")
		end
		return true
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_ammo_hooks = function()
		C._wrap_ammo_rounds_um(rawget(_G, "FirearmComponent"), "_hb_ctl_ammo_fc_um", "FirearmComponent.update_masters (k10_empty_swap)")
		C._wrap_ammo_rounds_um(rawget(_G, "FlameweaponComponent"), "_hb_ctl_ammo_flc_um", "FlameweaponComponent.update_masters (k10_empty_swap)")
		C._wrap_ammo_launcher_df(rawget(_G, "LauncherComponent"))
		C._wrap_ammo_beam_um(rawget(_G, "BeamweaponComponent"))
		C._wrap_ammo_arc_um(rawget(_G, "ArcweaponComponent"))
		C._wrap_ammo_melee_cm(rawget(_G, "MeleeComponent"))
		C._wrap_ammo_reload_exit(rawget(_G, "CharacterStateReload"))
		C._wrap_k11_inventory(rawget(_G, "InventoryComponent"))
		C._wrap_k11_explosive(rawget(_G, "ExplosiveComponent"))
	end

	C.reset_ammo = function(in_exit)
		C._k10_last_swap_at = {}
		C._k10_empty_swap_at = {}
		C._k10_swap_hits = {}
		C._k11_cluster_queue = {}
		pcall(C.sync_k11_grenade_cap, nil)
	end

	C.tick_ammo = function(state, dt)
		if not C._hooks_due or C._hooks_due("ammo", dt) then
			C.install_ammo_hooks()
		end
		if C._idle_skip and C._idle_skip("ammo") then return end
		pcall(C.sync_k11_grenade_cap, state)
		pcall(C._step_k11_cluster, state)
		if not C.on("k10_empty_swap_on", false) then
			if next(C._k10_swap_hits) ~= nil then
				C._k10_swap_hits = {}
			end
			return
		end
		local now = C.now_sec()
		if next(C._k10_swap_hits) ~= nil then
			for u, rec in pairs(C._k10_swap_hits) do
				if not C.unit_alive(u) or (now - (rec.at or 0)) > 120.0 then
					C._k10_swap_hits[u] = nil
				end
			end
		end
	end

	bus.on_tick("controls_ammo", C.tick_ammo)
	bus.on_reset("controls_ammo", C.reset_ammo)
	end
end
