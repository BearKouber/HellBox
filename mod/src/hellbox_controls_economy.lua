-- HellBox 控件游戏侧补给、样本与增援 K27 / K28（hellbox_controls_economy.lua，2026-12-05 批次 7）
-- 共用全局 HellBoxControls 表：
-- 1) K27 弹药补给箱与补给纪律（E187～E190）：
--    - E187 开局备弹（接入 C.add_weapon_layer_contrib）与弹药盒回复倍率（真实槽位实体 + set_protected，紧缺保底 +1 匣，支持 REC-6）；
--    - E188 弹药补给箱规格与限时（SupplyCrateComponent.setup_master 浅替换 content 与 open_timer，TimeToLiveComponent 改 time_until_dead，command_master("time_to_die") 强制清理含限次箱残留弹药盒）；
--    - E189 宝箱怪补给箱陷阱（房主监测 SupplyCrateComponent.update_masters open_timer 跨 0 边沿，仅弹药箱，无伤震荡波 force=0 或刷怪）；
--    - E190 严苛空弹才许补给纪律（点号静态签名 InventoryComponent.has_full_ammo(inv_state, ...)，真实槽位实体，强制豁免 REP-80/REC-6/军刀/电弧/EAT-17/MGX-42 防死锁）；
-- 2) K28 样本经济与增援循环（E191～E198）：
--    - E191 样本刷新量（StateGame.setup_world）与拾取计账倍数（StateGame.on_research_sample_picked_up）；
--    - E192 样本负重（潜兵走 bus "speed"，载具挂钩 VehicleComponent.update_masters 同步减速，不累乘）；
--    - E193 样本续杯（k28_sample_refill_n/refill_uncap_on，经 InventoryComponent:set_protected 写 uses_left 防反作弊）；
--    - E194 单人多命银行（100% 走 state:set_extra_lives，start > cap 自动兼容不截断）；
--    - E195 多人增援冷却缩放/锁定（挂钩 InventoryComponent.throw_stratagem，仅改 stratagem_reinforce 单槽并同步 cooldown_time）；
--    - E196 多人增援全员齐发落仓（挂钩 StateGame.rpc_on_respawn，对齐 spawn_timer + 2.5m 环形错开）；
--    - E197 完成任务点全队回血（k28_obj_heal_pct，房主发回血）；
--    - E198 动态奖励增援（样本不扣样本 / 杀敌 / 完成任务点，三态分流单人/共享命池/原版多人全端清 CD 或房主自动拉人）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

		-- ============================================================ 运行期状态（跨局 reset_economy 清空，踩坑 #20）
		C._k27_start_scaled = C._k27_start_scaled or {}
		C._k27_mimic_rolled = C._k27_mimic_rolled or {}
		C._k28_refill_step = C._k28_refill_step or 0
		C._k28_life_sample_step = C._k28_life_sample_step or 0
		C._k28_life_kill_count = C._k28_life_kill_count or 0
		C._k28_life_kill_step = C._k28_life_kill_step or 0
		C._k28_solo_inited = C._k28_solo_inited or false
		C._k28_last_obj_done = C._k28_last_obj_done or 0
		C._k28_reinf_patched = C._k28_reinf_patched or {}

		C.K27_EXEMPT_WEAPONS = {
			rep80 = true, rep_80 = true, heal_beam = true, wep_heal_beam = true,
			repairtool = true, wep_repairtool_01 = true, wep_repairtool = true,
			rec6 = true, rec_6 = true, demolisher = true, satchelcharge = true, wep_satchelcharge = true,
			saber = true, sword = true,
			arc_thrower = true, arc_shotgun = true, wep_arc = true, wep_arcrifle = true, wep_arcshotgun = true,
			eat17 = true, eat_17 = true, wep_law_01 = true,
			mgx42 = true, mgx_42 = true, wep_mg_02 = true,
		}
		-- 4 盒弹药错位偏移（拉大间距防开箱启用动态物理穿模弹飞，踩坑 #13）
		C.K27_CRATE_OFFSETS = {
			[1] = { { 0, 0, 0.25 } },
			[2] = { { 0, -0.25, 0.25 }, { 0, 0.25, 0.25 } },
			[3] = { { -0.42, -0.30, 0.28 }, { 0.42, -0.30, 0.28 }, { 0, 0.45, 0.28 } },
			[4] = { { -0.45, -0.45, 0.28 }, { 0.45, -0.45, 0.28 }, { -0.45, 0.45, 0.28 }, { 0.45, 0.45, 0.28 } },
		}

		C._econ_player_count = function(state)
			if type(state) ~= "table" or type(state.players) ~= "table" then return 0 end
			return #state.players
		end

		C._econ_samples = function(state)
			if type(bus.samples) == "function" then
				local ok, n = pcall(bus.samples, state)
				if ok and type(n) == "number" and n >= 0 then return math.floor(n) end
			end
			return 0
		end

		C._econ_weapon_state = function(w_unit)
			if not w_unit then return nil end
			local ea = rawget(_G, "EntityAux")
			if type(ea) == "table" and type(ea.state_master_interface) == "function" then
				local ok, ws = pcall(ea.state_master_interface, w_unit, "weapon")
				if ok and type(ws) == "table" then return ws end
			end
			if type(w_unit) == "table" and type(w_unit._weapon_state) == "table" then
				return w_unit._weapon_state
			end
			return nil
		end

		C._econ_weapon_info = function(w_unit)
			if not w_unit then return nil end
			local ls = rawget(_G, "LoadoutSettings")
			if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
				local ok, s = pcall(ls.get_upgraded_settings, w_unit)
				if ok and type(s) == "table" and type(s.weapon_info) == "table" then
					return s.weapon_info
				end
			end
			local lsm = rawget(_G, "LuaSettingsManager")
			if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
				local ok, s = pcall(lsm.get_settings_by_unit, lsm, w_unit)
				if ok and type(s) == "table" and type(s.weapon_info) == "table" then
					return s.weapon_info
				end
			end
			return nil
		end

		C._econ_weapon_key = function(w_unit)
			if not w_unit then return "" end
			if type(C.identify_weapon_key) == "function" then
				local ok, k = pcall(C.identify_weapon_key, w_unit)
				if ok and type(k) == "string" and k ~= "" then return string.lower(k) end
			end
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.get_data) == "function" then
				local ok, p = pcall(U.get_data, w_unit, "settings_path")
				if ok and type(p) == "string" and p ~= "" then return string.lower(p) end
			end
			if type(w_unit) == "table" then
				return string.lower(tostring(w_unit._settings_path or w_unit.name or w_unit.weapon_name or ""))
			end
			return ""
		end

		C._econ_is_rec6 = function(w_unit, ws)
			local nm = C._econ_weapon_key(w_unit)
			if nm:find("satchelcharge", 1, true) or nm:find("rec6", 1, true) or nm:find("rec_6", 1, true) or nm:find("demolisher", 1, true) then
				return true
			end
			if type(ws) == "table" and type(ws.ammo) == "number" and type(ws.ammo_max) == "number" and ws.ammo_max > 0 then
				return true
			end
			return false
		end

		-- ============================================================ K27 E187：开局备弹（接入统一武器表层，主从同步+自动还原）
		if type(C.add_weapon_layer_contrib) == "function" then
			C.add_weapon_layer_contrib("k27_start_ammo", function(layer)
				local pct = math.floor(C.num("k27_start_ammo", 100, 25, 200) + 0.5)
				if pct == 100 then return "" end
				local ratio = pct / 100.0
				local sig = string.format("k27sa:%d", pct)
				if type(C.WEAPON_KIND) == "table" and type(C.ensure_layer_entry) == "function" then
					for key, kind in pairs(C.WEAPON_KIND) do
						local disposable = (type(C.K10_DISPOSABLE_NO_RELOAD) == "table" and C.K10_DISPOSABLE_NO_RELOAD[key])
							or key == "wep_law_01" or key == "wep_mg_02"
						if (kind == "firearm" or kind == "launcher" or kind == "flame") and not disposable then
							local cap15 = (kind == "launcher" or kind == "flame"
								or (type(C.K10_PICKUP_MAG_CAP_15) == "table" and C.K10_PICKUP_MAG_CAP_15[key]))
							local net_cap = cap15 and 15 or 99
							local e = C.ensure_layer_entry(layer, key)
							e["weapon_info.magazines"] = { mult = ratio, min = 1, max = net_cap }
							if ratio > 1.0 then
								e["weapon_info.magazines_max"] = { mult = ratio, min = 1, max = net_cap }
							end
						end
					end
				end
				return sig
			end)
		end

		C.apply_k27_start_ammo = function(unit, inv_state)
			local pct = math.floor(C.num("k27_start_ammo", 100, 25, 200) + 0.5)
			if pct == 100 or not unit or C._k27_start_scaled[unit] then return false end
			if type(inv_state) ~= "table" then return false end
			C._k27_start_scaled[unit] = true
			local ratio = pct / 100.0
			local list = {}
			if type(inv_state.weapons) == "table" then
				for _, w in pairs(inv_state.weapons) do list[#list + 1] = w end
			else
				for _, sk in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
					local ws = C._econ_weapon_state(inv_state[sk])
					if ws then list[#list + 1] = ws end
				end
			end
			for i = 1, #list do
				local w = list[i]
				local cur_m = tonumber(w.num_mags) or tonumber(w.magazines)
				if type(cur_m) == "number" and cur_m >= 1 then
					local max_m = tonumber(w.magazines_max) or cur_m
					local target = math.max(1, math.floor(cur_m * ratio + 0.5))
					if ratio > 1.0 and target > max_m then w.magazines_max = target end
					if w.num_mags ~= nil then w.num_mags = target end
					if w.magazines ~= nil then w.magazines = target end
				end
			end
			return true
		end

		C._k27_is_weapon_exempt = function(w_unit, ws, winfo, exempt_laser)
			if type(ws) ~= "table" then return true end
			if ws.infinite_ammo == true or (type(winfo) == "table" and winfo.infinite_ammo == true) then
				return true
			end
			-- 一次性/不可换弹武器（如 EAT-17、MGX-42）强制豁免，防止其固定 num_mags 锁死弹药拾取
			if ws.not_reloadable == true or (type(winfo) == "table" and (winfo.not_reloadable == true
				or (type(winfo.attributes) == "table" and winfo.attributes.not_reloadable == true))) then
				return true
			end
			-- 组件级兜底豁免：治疗射线（REP-80）/ 电弧武器 / 激光散热武器（受 exempt_laser 开关控制）
			local ea = rawget(_G, "EntityAux")
			if type(ea) == "table" and type(ea.has_component) == "function" then
				local ok_hb, has_hb = pcall(ea.has_component, w_unit, "healbeam")
				if ok_hb and has_hb then return true end
				local ok_ac, has_ac = pcall(ea.has_component, w_unit, "arcweapon")
				if ok_ac and has_ac then return true end
				if exempt_laser then
					local ok_bm, has_bm = pcall(ea.has_component, w_unit, "beamweapon")
					if ok_bm and has_bm then return true end
				end
			end
			local nm = C._econ_weapon_key(w_unit)
			for key in pairs(C.K27_EXEMPT_WEAPONS) do
				if string.find(nm, key, 1, true) then return true end
			end
			if exempt_laser then
				if ws.is_laser == true or (type(winfo) == "table" and winfo.laser_effect_name ~= nil) then
					return true
				end
				if string.find(nm, "laser", 1, true) or string.find(nm, "sickle", 1, true)
					or string.find(nm, "scythe", 1, true) or string.find(nm, "tanto", 1, true)
					or string.find(nm, "las", 1, true) then
					return true
				end
			end
			local max_m = tonumber(ws.magazines_max) or (type(winfo) == "table" and tonumber(winfo.magazines_max)) or 0
			if max_m <= 0 then return true end
			return false
		end

		-- 计算武器有效备弹匣数；对需背弹药包协作装填的支援武器（RL-112 / MLS-4X），原版 ws.num_mags 恒为 1 不扣减，
		-- 仅当身上背的是弹药类背包（ammo_backpack 组件或 *_backpack 弹药包路径）时检查其 num_uses，
		-- 绝不把跳包/无人机/护盾包的 num_uses 误当成导弹备弹；未背弹药包时返回 nil 豁免，避免锁死主武器弹药拾取。
		C._k27_weapon_reserve_mags = function(inv_state, w_unit, ws, winfo)
			local is_assisted = (ws.assisted_reload == true)
				or (type(winfo) == "table" and type(winfo.attributes) == "table" and winfo.attributes.assisted_reload == true)
			if is_assisted then
				local bp = type(inv_state) == "table" and inv_state.backpack or nil
				if bp and C.unit_alive(bp) then
					local ea = rawget(_G, "EntityAux")
					local is_ammo_bp = false
					if type(ea) == "table" and type(ea.has_component) == "function" then
						local ok_c, has_c = pcall(ea.has_component, bp, "ammo_backpack")
						if ok_c and has_c then is_ammo_bp = true end
					end
					if not is_ammo_bp then
						local bkey = C._econ_weapon_key(bp)
						if bkey:find("rpg_backpack", 1, true) or bkey:find("commando_backpack", 1, true)
							or bkey:find("missile_backpack", 1, true) or bkey:find("ammo_backpack", 1, true) then
							is_ammo_bp = true
						end
					end
					if is_ammo_bp then
						local bst = nil
						if type(ea) == "table" and type(ea.state_master_interface) == "function" then
							local ok_b, st = pcall(ea.state_master_interface, bp, "backpack")
							if ok_b and type(st) == "table" then bst = st end
						end
						if not bst and type(ea) == "table" and type(ea.state_master) == "function" then
							local ok_b, st = pcall(ea.state_master, bp, "backpack")
							if ok_b and type(st) == "table" then bst = st end
						end
						if not bst and type(bp) == "table" and type(bp._backpack_state) == "table" then
							bst = bp._backpack_state
						end
						if type(bst) == "table" and type(bst.num_uses) == "number" then
							return bst.num_uses
						end
					end
				end
				return nil -- 未背对应弹药包（或背的是跳包/护盾/无人机）：不计入备弹阻塞
			end
			return tonumber(ws.num_mags) or tonumber(ws.magazines) or 0
		end

		-- E187 + E190 + E195 挂钩 InventoryComponent（链式包装，兼容 better_gear.lua:887-906）
		C._wrap_k27_inventory = function(inv)
			if type(inv) ~= "table" then return false end
			if rawget(inv, "_hb_ctl_k27_inv") then return true end
			local hooked = false

			-- 原版静态签名：InventoryComponent.has_full_ammo(inv_state, ignore_grenades, exclude_backpack_path)
			if type(inv.has_full_ammo) == "function" then
				local orig_hfa = inv.has_full_ammo
				inv.has_full_ammo = function(inv_state, ignore_grenades, exclude_backpack, ...)
					local base_full = orig_hfa(inv_state, ignore_grenades, exclude_backpack, ...)
					if type(inv_state) ~= "table" then return base_full end

					-- E190 严苛空弹才许补给纪律：纳入检查的武器只要还有备弹匣就视为满弹（拒绝补给）
					if C.on("k27_empty_only_on", false) then
						local scope = tostring(C.p("k27_empty_scope", "main_support"))
						local exempt_laser = C.on("k27_empty_laser_on", true)
						local slots = (scope == "all_guns")
							and { "primary_weapon", "sidearm_weapon", "support_weapon" }
							or { "primary_weapon", "support_weapon" }
						local checked_any = false
						for i = 1, #slots do
							local w_u = inv_state[slots[i]]
							if w_u and C.unit_alive(w_u) then
								local ws = C._econ_weapon_state(w_u)
								local winfo = C._econ_weapon_info(w_u)
								if ws and not C._k27_is_weapon_exempt(w_u, ws, winfo, exempt_laser) then
									local cur_m = C._k27_weapon_reserve_mags(inv_state, w_u, ws, winfo)
									if cur_m ~= nil then
										checked_any = true
										if cur_m > 0 then
											return true -- 还有备弹，不许补给！
										end
									end
								end
							end
						end
						if checked_any then
							return false -- 纳入检查的枪全空，放行补给
						end
						return base_full -- 全身无可检查武器，回退原版防死锁
					end

					-- E187 REC-6 爆破包未满时允许捡弹药盒
					if base_full and C.on("k27_box_c4_on", false) then
						for _, sk in ipairs({ "support_weapon", "primary_weapon" }) do
							local w_u = inv_state[sk]
							if w_u and C.unit_alive(w_u) then
								local ws = C._econ_weapon_state(w_u)
								if ws and C._econ_is_rec6(w_u, ws) then
									local a = tonumber(ws.ammo)
									local am = tonumber(ws.ammo_max)
									if a ~= nil and am ~= nil and am > 0 and a < am then
										return false
									end
								end
							end
						end
					end
					return base_full
				end
				hooked = true
			end

			-- E187 弹药盒回复倍率与 REC-6 补给
			if type(inv.ammo_pickup) == "function" then
				local orig_ap = inv.ammo_pickup
				inv.ammo_pickup = function(self, unit, ctx, pickup_unit, ...)
					local refill_pct = math.floor(C.num("k27_box_refill", 50, 25, 100) + 0.5)
					local c4_on = C.on("k27_box_c4_on", false)
					local st = type(ctx) == "table" and ctx.state or nil
					local pre = nil
					if refill_pct ~= 50 and type(st) == "table" then
						pre = {}
						for _, sk in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
							local w_u = st[sk]
							if w_u and C.unit_alive(w_u) then
								local ws = C._econ_weapon_state(w_u)
								if type(ws) == "table" then
									local cur_m = tonumber(ws.num_mags) or tonumber(ws.magazines)
									if cur_m ~= nil then pre[sk] = { u = w_u, ws = ws, old = cur_m } end
								end
							end
						end
					end
					local ok, r1, r2, r3 = pcall(orig_ap, self, unit, ctx, pickup_unit, ...)
					if not ok then error(r1, 0) end
					pcall(function()
						if pre and type(st) == "table" then
							local frac = refill_pct / 100.0
							for _, rec in pairs(pre) do
								local ws = rec.ws
								local max_m = tonumber(ws.magazines_max) or 0
								if max_m > 0 then
									local add = math.max(1, math.floor(max_m * frac + 0.5))
									local nv = math.min(max_m, rec.old + add)
									if type(self.set_protected) == "function" then
										pcall(self.set_protected, self, ws, "num_mags", nv)
									else
										ws.num_mags = nv
									end
									if ws.magazines ~= nil then ws.magazines = nv end
								end
							end
						end
						if c4_on and type(st) == "table" then
							for _, sk in ipairs({ "support_weapon", "primary_weapon" }) do
								local w_u = st[sk]
								if w_u and C.unit_alive(w_u) then
									local ws = C._econ_weapon_state(w_u)
									if ws and C._econ_is_rec6(w_u, ws) and type(ws.ammo_max) == "number" and ws.ammo_max > 0 then
										if type(self.set_protected) == "function" then
											pcall(self.set_protected, self, ws, "ammo", ws.ammo_max)
										else
											ws.ammo = ws.ammo_max
										end
									end
								end
							end
						end
					end)
					return r1, r2, r3
				end
				hooked = true
			end

			-- E195 多人增援冷却缩放/锁定（仅改 stratagem_reinforce 单槽，同步刷新 cooldown_time 防图标倒置）
			if type(inv.throw_stratagem) == "function" then
				local orig_ts = inv.throw_stratagem
				inv.throw_stratagem = function(self, unit, ctx, slot_idx, ...)
					local ok, r1, r2, r3 = pcall(orig_ts, self, unit, ctx, slot_idx, ...)
					if not ok then error(r1, 0) end
					pcall(function()
						local mode = tostring(C.p("k28_reinf_mode", "vanilla"))
						if mode == "vanilla" then return end
						local state = C.current_game_state()
						if C._econ_player_count(state) < 2 then return end
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) ~= "table" or type(st.stratagems) ~= "table" then return end
						local slot = st.stratagems[slot_idx]
						if type(slot) ~= "table" or slot.name ~= "stratagem_reinforce" then return end
						local base_cd = tonumber(slot.cooldown_time) or 30
						local has_perk = (st.has_strat_perk == true) or (st.stratagem_priority == true)
						local new_cd = C.k28_compute_reinforce_cd(base_cd, has_perk)
						slot.cooldown_timer = new_cd
						slot.cooldown_time = math.max(tonumber(slot.cooldown_time) or 1, new_cd)
					end)
					return r1, r2, r3
				end
				hooked = true
			end

			if hooked then
				inv._hb_ctl_k27_inv = true
				C.log("装上了：InventoryComponent (k27_ammo/empty_rule/k28_reinf_cd)", "INFO")
			end
			return hooked
		end

		-- ============================================================ K27 E188 弹药补给箱规格 & E189 宝箱怪
		C._k27_is_ammo_crate = function(unit)
			if not unit then return false end
			local U = rawget(_G, "Unit")
			if type(U) == "table" then
				if type(U.is_a) == "function" then
					local ok, isa = pcall(U.is_a, unit, "equipment/supply_crate")
					if ok and isa then return true end
				end
				if type(U.get_data) == "function" then
					local ok, sp = pcall(U.get_data, unit, "settings_path")
					if ok and sp == "equipment/supply_crate" then return true end
				end
			end
			local ls = rawget(_G, "LoadoutSettings")
			if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
				local ok, cfg = pcall(ls.get_upgraded_settings, unit)
				if ok and type(cfg) == "table" and type(cfg.supply_crate_info) == "table"
					and type(cfg.supply_crate_info.content) == "table" then
					local first = cfg.supply_crate_info.content[1]
					if type(first) == "table" and type(first.unit_path) == "string"
						and string.find(first.unit_path, "ammo_pickup", 1, true) then
						return true
					end
				end
			end
			return false
		end

		C._k27_trigger_mimic = function(state, unit, st)
			if type(state) ~= "table" or state.is_server ~= true then return end
			if C._k27_mimic_rolled[unit] then return end
			C._k27_mimic_rolled[unit] = true
			local pct = math.floor(C.num("k27_mimic_pct", 0, 0, 100) + 0.5)
			if pct <= 0 or (math.random() * 100.0) >= pct then return end
			local cnt = math.floor(C.num("k27_mimic_cnt", 3, 2, 5) + 0.5)
			local spawned = 0
			local U = rawget(_G, "Unit")
			local pos_v = (type(U) == "table" and type(U.world_position) == "function" and select(2, pcall(U.world_position, unit, 0))) or nil
			local cm = rawget(_G, "CustomModifiersMod")
			if math.random() < 0.5 and type(cm) == "table" and type(cm.safe_spawn_ring) == "function" and pos_v ~= nil then
				local ok_s, n = pcall(cm.safe_spawn_ring, state, pos_v, cnt, "rush", 2, 5, true)
				if ok_s and type(n) == "number" then spawned = n end
			end
			if spawned <= 0 then
				-- 刷怪 0 只或抽中震荡波 -> 放零伤害无推力闪光震荡波（force=0 防炸飞弹药盒，踩坑 #15）
				st._mimic_shockwave_triggered = true
				local mgr = state.explosion_manager
				if type(mgr) == "table" and type(mgr.do_explosion) == "function" and pos_v ~= nil then
					local v3a = rawget(_G, "Vector3Aux")
					local boxed = (type(v3a) == "table" and type(v3a.box) == "function") and v3a.box({ x = 0, y = 0, z = 0 }, pos_v) or { x = 0, y = 0, z = 0 }
					pcall(mgr.do_explosion, mgr, nil, boxed, {
						blast_radius = 6.0,
						center_radius = 3.0,
						center_power = 0,
						blast_power = 0,
						force = 0,
						hit_status_effects = { "flashbang_stun" },
						_hb_cap_radius = true,
					}, nil, nil)
				end
				local ea = rawget(_G, "EntityAux")
				local em = state.entity_manager
				local scomp = type(em) == "table" and em.components and em.components.status or nil
				local avs = C.all_alive_avatars(state)
				for i = 1, #avs do
					local av = avs[i]
					local is_local = (type(ea) == "table" and type(ea.owned) == "function" and select(2, pcall(ea.owned, av)) == true)
						or (C.health_master_state(state, av) ~= nil)
					if is_local then
						if type(ea) == "table" and type(ea.queue_command_master) == "function" then
							pcall(ea.queue_command_master, av, "status", "add_status", "flashbang_stun")
						end
					elseif type(scomp) == "table" and type(scomp.trigger_rpc_event_to) == "function" then
						local owner = (type(ea) == "table" and type(ea.owner) == "function" and select(2, pcall(ea.owner, av))) or nil
						if owner ~= nil then
							pcall(scomp.trigger_rpc_event_to, scomp, owner, "rpc_add_status_request", av, "flashbang_stun")
						end
					end
				end
			else
				st._mimic_spawned = spawned
			end
		end

		C._wrap_k27_supply_crate = function(scc)
			if type(scc) ~= "table" then return false end
			if rawget(scc, "_hb_ctl_k27_crate") then return true end
			local hooked = false

			if type(scc.setup_master) == "function" then
				local orig_sm = scc.setup_master
				scc.setup_master = function(self, unit, ctx, init_data, ...)
					local is_ammo = C._k27_is_ammo_crate(unit)
					local boxes = is_ammo and math.floor(C.num("k27_crate_boxes", 2, 1, 4) + 0.5) or 2
					local delay = is_ammo and C.num("k27_crate_delay", 3.5, 0.5, 5.0) or 3.5
					local sci, orig_content = nil, nil
					if is_ammo and boxes ~= 2 then
						local ls = rawget(_G, "LoadoutSettings")
						if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
							local ok, cfg = pcall(ls.get_upgraded_settings, unit)
							if ok and type(cfg) == "table" and type(cfg.supply_crate_info) == "table"
								and type(cfg.supply_crate_info.content) == "table" then
								sci = cfg.supply_crate_info
								orig_content = sci.content
								local tmpl = orig_content[1] or { unit_path = "equipment/ammo_pickup", spawn_rotation = 0 }
								local offs = C.K27_CRATE_OFFSETS[boxes] or C.K27_CRATE_OFFSETS[2]
								local new_c = {}
								for i = 1, boxes do
									local off = offs[i] or { 0, 0, 0.25 }
									new_c[i] = {
										unit_path = tmpl.unit_path or "equipment/ammo_pickup",
										spawn_offset = { off[1], off[2], off[3] },
										spawn_rotation = tmpl.spawn_rotation or 0,
									}
								end
								sci.content = new_c
							end
						end
					end
					local ok, r1, r2, r3 = pcall(orig_sm, self, unit, ctx, init_data, ...)
					if sci and orig_content then sci.content = orig_content end
					if not ok then error(r1, 0) end
					if is_ammo and type(ctx) == "table" and type(ctx.state) == "table" then
						ctx.state._hb_is_ammo_crate = true
						if math.abs(delay - 3.5) > 1e-3 then
							ctx.state.open_timer = delay
							if type(ctx.state.content_units) == "table" then
								for _, cu in ipairs(ctx.state.content_units) do
									if type(cu) == "table" and cu._hide_time ~= nil then
										cu._hide_time = delay
									end
								end
							end
						end
					end
					return r1, r2, r3
				end
				hooked = true
			end

			if type(scc.update_masters) == "function" then
				local orig_um = scc.update_masters
				C._k27_mimic_step = function(state, pending)
					for u, st in pairs(pending) do
						if type(st.open_timer) == "number" and st.open_timer <= 0 then
							C._k27_trigger_mimic(state, u, st)
						end
					end
				end
				scc.update_masters = function(self, entities, dt, a1)
					if not C.has_active_params() or C.num("k27_mimic_pct", 0, 0, 100) <= 0 then
						return orig_um(self, entities, dt, a1)
					end
					local pending = nil
					if type(entities) == "table" then
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" and not st.is_empty
								and type(st.open_timer) == "number" and st.open_timer > 0
								and (st._hb_is_ammo_crate == true or C._k27_is_ammo_crate(u)) then
								pending = pending or {}
								pending[u] = st
							end
						end
					end
					if not pending then
						return orig_um(self, entities, dt, a1)
					end
					local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, a1)
					if not ok then error(r1, 0) end
					local state = C.current_game_state()
					pcall(C._k27_mimic_step, state, pending)
					return r1, r2, r3
				end
				hooked = true
			end

			if type(scc.command_master) == "function" then
				local orig_cm = scc.command_master
				scc.command_master = function(self, unit, ctx, cmd, a5)
					if cmd ~= "time_to_die" or not C.has_active_params() then
						return orig_cm(self, unit, ctx, cmd, a5)
					end
					local st = type(ctx) == "table" and ctx.state or nil
					local was_not_empty = type(st) == "table" and not st.is_empty
					local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, a5)
					if not ok then error(r1, 0) end
					-- 弹药补给箱塌陷：即使开启了配给制（is_limited_use=true）也强制清理残留弹药盒
					if was_not_empty and type(st) == "table"
						and (st._hb_is_ammo_crate == true or C._k27_is_ammo_crate(unit)) then
						local ttl = math.floor(C.num("k27_crate_ttl", 180, 15, 180) + 0.5)
						if ttl ~= 180 and type(st.content_units) == "table" and type(self.entity_spawner) == "table"
							and type(self.entity_spawner.despawn_entity) == "function" then
							for _, cu in ipairs(st.content_units) do
								if C.unit_alive(cu) then
									pcall(self.entity_spawner.despawn_entity, self.entity_spawner, cu)
								end
							end
						end
					end
					return r1, r2, r3
				end
				hooked = true
			end

			if hooked then
				scc._hb_ctl_k27_crate = true
				C.log("装上了：SupplyCrateComponent (k27_crate/mimic)", "INFO")
			end
			return hooked
		end

		-- E188 弹药补给箱超时塌陷时长（TimeToLiveComponent.setup_master / setup_slave）
		C._wrap_k27_ttl = function(ttl_cls)
			if type(ttl_cls) ~= "table" then return false end
			if rawget(ttl_cls, "_hb_ctl_k27_ttl") then return true end
			local hooked = false
			for _, mname in ipairs({ "setup_master", "setup_slave" }) do
				if type(ttl_cls[mname]) == "function" then
					local orig = ttl_cls[mname]
					ttl_cls[mname] = function(self, unit, ctx, init_data, ...)
						local ok, r1, r2, r3 = pcall(orig, self, unit, ctx, init_data, ...)
						if not ok then error(r1, 0) end
						local ttl = math.floor(C.num("k27_crate_ttl", 180, 15, 180) + 0.5)
						if ttl ~= 180 and C._k27_is_ammo_crate(unit) and type(ctx) == "table" and type(ctx.state) == "table" then
							ctx.state.time_until_dead = ttl
						end
						return r1, r2, r3
					end
					hooked = true
				end
			end
			if hooked then
				ttl_cls._hb_ctl_k27_ttl = true
				C.log("装上了：TimeToLiveComponent (k27_crate_ttl)", "INFO")
			end
			return hooked
		end

		-- ============================================================ K28 E191 样本刷新与计账倍数 + E196 齐发落仓
		C.k28_calc_sample_spawn = function(orig_count, max_slots)
			local mult = C.num("k28_sample_spawn", 1.0, 1.0, 2.5)
			if orig_count <= 0 or math.abs(mult - 1.0) <= 1e-4 then return orig_count end
			local want = math.floor(orig_count * mult + 0.5)
			if type(max_slots) == "number" and max_slots > 0 then
				want = math.min(max_slots, want)
			end
			return math.max(orig_count, want)
		end

		C.k28_calc_sample_tally = function(raw_picked)
			local mult = math.floor(C.num("k28_sample_mult", 1, 1, 3) + 0.5)
			local total = math.floor((tonumber(raw_picked) or 0) * mult)
			if not C.on("k28_sample_uncap_on", false) then
				total = math.min(58, total)
			end
			return total
		end

		C._wrap_k28_state_game = function(sg)
			if type(sg) ~= "table" then return false end
			if rawget(sg, "_hb_ctl_k28_sg") then return true end
			local hooked = false

			-- E191a 样本刷新量（setup_world 生成前先还原选图大图样本数，再放大 num_research_samples）
			if type(sg.setup_world) == "function" then
				local orig_sw = sg.setup_world
				sg.setup_world = function(self, difficulty, ...)
					pcall(function()
						local hs = rawget(_G, "HellBoxStart")
						if type(hs) == "table" and type(hs.restore_map_samples) == "function" then
							hs.restore_map_samples(self, difficulty)
						end
						if type(self) == "table" and type(self.num_research_samples) == "number" and self.num_research_samples > 0 then
							self.num_research_samples = C.k28_calc_sample_spawn(self.num_research_samples)
						end
					end)
					return orig_sw(self, difficulty, ...)
				end
				hooked = true
			end

			-- E191b 样本拾取计账倍数与突破上限截断
			if type(sg.on_research_sample_picked_up) == "function" then
				local orig_pu = sg.on_research_sample_picked_up
				sg.on_research_sample_picked_up = function(self, sample_u, ...)
					local mult = math.floor(C.num("k28_sample_mult", 1, 1, 3) + 0.5)
					local uncap = C.on("k28_sample_uncap_on", false)
					local pre = nil
					if (mult > 1 or uncap) and type(self) == "table" and type(self.players) == "table" then
						pre = {}
						for _, p in ipairs(self.players) do
							local go = type(p) == "table" and p.player_go or nil
							if go and type(go.exists) == "function" and type(go.owned) == "function" then
								local ok_e, ex = pcall(go.exists, go)
								local ok_o, own = pcall(go.owned, go)
								if ok_e and ex and ok_o and own and type(go.get) == "function" then
									local ok_v, cur = pcall(go.get, go, "research_samples")
									if ok_v then pre[go] = tonumber(cur) or 0 end
								end
							end
						end
					end
					local ok, r1, r2, r3 = pcall(orig_pu, self, sample_u, ...)
					if not ok then error(r1, 0) end
					if pre then
						pcall(function()
							for go, old_v in pairs(pre) do
								local want = old_v + mult
								if not uncap then
									want = math.min(58, want)
								end
								if type(go.set) == "function" then
									pcall(go.set, go, "research_samples", want)
								end
							end
						end)
					end
					return r1, r2, r3
				end
				hooked = true
			end

			-- E196 多人增援全员齐发落仓（统一 spawn_timer 取消 +1s/+2s 排队延迟）
			if type(sg.rpc_on_respawn) == "function" then
				local orig_rr = sg.rpc_on_respawn
				sg.rpc_on_respawn = function(self, sender, pos, spawner_u, strat_u, indices, ...)
					local ok, r1, r2, r3 = pcall(orig_rr, self, sender, pos, spawner_u, strat_u, indices, ...)
					if not ok then error(r1, 0) end
					pcall(function()
						if not C.on("k28_reinf_salvo_on", false) then return end
						if type(self) ~= "table" or type(self.players) ~= "table" or type(indices) ~= "table" then return end
						local idx_set = {}
						for _, iv in ipairs(indices) do idx_set[iv] = true end
						local matched = {}
						local min_t = nil
						for _, p in ipairs(self.players) do
							if type(p) == "table" and p.player_go and type(p.player_go.get) == "function" then
								local ok_i, pidx = pcall(p.player_go.get, p.player_go, "index")
								if ok_i and idx_set[pidx] and type(p.spawn_timer) == "number" then
									matched[#matched + 1] = p
									if min_t == nil or p.spawn_timer < min_t then
										min_t = p.spawn_timer
									end
								end
							end
						end
						if #matched >= 2 and min_t ~= nil then
							local pos_tbl = { 0, 0, 0 }
							if type(pos) == "table" then
								pos_tbl = { pos.x or pos[1] or 0, pos.y or pos[2] or 0, pos.z or pos[3] or 0 }
							else
								local V3 = rawget(_G, "Vector3")
								if type(V3) == "table" and type(V3.to_elements) == "function" and pos ~= nil then
									local ok_e, x, y, z = pcall(V3.to_elements, pos)
									if ok_e and type(x) == "number" then pos_tbl = { x, y, z or 0 } end
								end
							end
							C.k28_apply_salvo_drop(matched, min_t, pos_tbl)
						end
					end)
					return r1, r2, r3
				end
				hooked = true
			end

			if hooked then
				sg._hb_ctl_k28_sg = true
				C.log("装上了：StateGame (k28_samples/k28_salvo)", "INFO")
			end
			return hooked
		end

		-- ============================================================ K28 E192 样本负重（潜兵 + 载具）
		C.k28_sample_speed_mult = function(state)
			local slow = math.floor(C.num("k28_sample_slow", 0, 0, 8) + 0.5)
			if slow <= 0 then return 1.0 end
			local samples = C._econ_samples(state)
			if samples <= 0 then return 1.0 end
			local flr = C.num("k28_sample_floor", 0.50, 0.45, 0.85)
			return math.max(flr, 1.0 - samples * (slow / 100.0))
		end

		bus.add("speed", "k28_sample_weight", function(state, unit)
			if not C.is_player(unit) then return 1.0 end
			return C.k28_sample_speed_mult(state)
		end, function()
			return math.floor(C.num("k28_sample_slow", 0, 0, 8) + 0.5) > 0
		end)

		-- 载具同受样本负重减速（VehicleComponent.update_masters，不累乘、关闭即还原）
		C._wrap_k28_vehicle_weight = function(vc)
			if type(vc) ~= "table" or type(vc.update_masters) ~= "function" then return false end
			if rawget(vc, "_hb_ctl_k28_veh_weight") then return true end
			local orig_vm = vc.update_masters
			vc.update_masters = function(self, entities, dt, ...)
				local active = C.on("k28_sample_veh_on", false) and math.floor(C.num("k28_sample_slow", 0, 0, 8) + 0.5) > 0
				if active and type(entities) == "table" and type(self.queue_command_master) == "function" then
					local state = C.current_game_state()
					local mult = C.k28_sample_speed_mult(state)
					if mult < 0.999 then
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
						if not ok then error(r1, 0) end
						return r1, r2, r3
					end
				end
				return orig_vm(self, entities, dt, ...)
			end
			vc._hb_ctl_k28_veh_weight = true
			C.log("装上了：VehicleComponent.update_masters (k28_sample_veh_weight)", "INFO")
			return true
		end

		-- ============================================================ K28 E194 单人多命银行 & E198 统一加命通道
		C._k28_clear_local_reinf_cd = function(state)
			local em = type(state) == "table" and state.entity_manager or nil
			if type(em) ~= "table" or type(em.get_master_entities) ~= "function" then return false end
			local ok_i, invs = pcall(em.get_master_entities, em, "inventory")
			if not (ok_i and type(invs) == "table") then return false end
			for _, ctx in pairs(invs) do
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) == "table" and type(st.stratagems) == "table" then
					for _, slot in ipairs(st.stratagems) do
						if type(slot) == "table" and slot.name == "stratagem_reinforce" then
							slot.cooldown_timer = 0
						end
					end
				end
			end
			return true
		end

		C.grant_team_reinforce_life = function(state, reason)
			if type(state) ~= "table" then return false end
			local n_players = C._econ_player_count(state)
			local cm = rawget(_G, "CustomModifiersMod")
			-- 1) 共享命数池开启（房主加命）
			if C.on("lives_pool_on", false) and type(cm) == "table" then
				if state.is_server == true then
					cm.lives_left = (tonumber(cm.lives_left) or 0) + 1
					return true
				end
				return false
			end
			-- 2) 单人模式：100% 走 state:set_extra_lives 防反作弊（踩坑 #2）
			if n_players <= 1 and type(state.players) == "table" and state.players[1] then
				local p1 = state.players[1]
				local cur = tonumber(p1.extra_lives) or 0
				local start_lives = math.floor(C.num("k28_solo_start", 1, 1, 6) + 0.5)
				local cap = math.max(2, start_lives, math.floor(C.num("k28_solo_cap", 2, 2, 10) + 0.5))
				local nxt = math.min(cap, cur + 1)
				if type(state.set_extra_lives) == "function" then
					pcall(state.set_extra_lives, state, p1, nxt)
					return true
				end
				return false
			end
			-- 3) 原版多人无限复活：折算清零增援 CD（全端各自清本机 CD）或房主自动免费拉人
			local fb = tostring(C.p("k28_life_fallback", "reset_cd"))
			if fb == "auto_drop" then
				if state.is_server ~= true then return false end
				if type(state.trigger_free_reinforce) == "function" then
					pcall(state.trigger_free_reinforce, state)
					return true
				end
				-- 房主真实调用原版 rpc_on_respawn 拉起阵亡队友
				local sg = rawget(_G, "StateGame")
				if type(sg) == "table" and type(sg.rpc_on_respawn) == "function" and type(state.players) == "table" then
					local dead_idx, anchor_u = {}, nil
					for idx, p in ipairs(state.players) do
						local go = type(p) == "table" and p.player_go or nil
						local av = p.avatar_unit
						if av == nil and go and type(go.get) == "function" then
							local ok_a, v = pcall(go.get, go, "avatar_unit")
							if ok_a then av = v end
						end
						if av and C.unit_alive(av) and not (type(C.is_unit_dead) == "function" and C.is_unit_dead(state, av)) then
							anchor_u = anchor_u or av
						else
							local pidx = idx
							if go and type(go.get) == "function" then
								local ok_i, gi = pcall(go.get, go, "index")
								if ok_i and gi ~= nil then pidx = gi end
							end
							dead_idx[#dead_idx + 1] = pidx
						end
					end
					if #dead_idx > 0 and anchor_u ~= nil then
						local U = rawget(_G, "Unit")
						local pos = (type(U) == "table" and type(U.world_position) == "function" and select(2, pcall(U.world_position, anchor_u, 0))) or nil
						if pos ~= nil then
							pcall(sg.rpc_on_respawn, state, 1, pos, anchor_u, nil, dead_idx)
							return true
						end
					end
				end
			end
			-- 默认/兜底：清零本机增援冷却
			return C._k28_clear_local_reinf_cd(state)
		end

		C.step_k28_solo_bank = function(state)
			if C._k28_solo_inited or C.on("lives_pool_on", false) then return end
			if C._econ_player_count(state) ~= 1 then return end
			local start_lives = math.floor(C.num("k28_solo_start", 1, 1, 6) + 0.5)
			local cap_lives = math.floor(C.num("k28_solo_cap", 2, 2, 10) + 0.5)
			if start_lives == 1 and cap_lives == 2 then return end
			local p1 = state.players[1]
			if type(p1) == "table" and type(state.set_extra_lives) == "function" then
				C._k28_solo_inited = true
				local eff_cap = math.max(cap_lives, start_lives)
				pcall(state.set_extra_lives, state, p1, math.min(eff_cap, start_lives))
			end
		end

		-- ============================================================ K28 E195 多人增援冷却缩放/锁定
		C.k28_compute_reinforce_cd = function(base_cd, has_perk)
			local mode = tostring(C.p("k28_reinf_mode", "vanilla"))
			if mode == "vanilla" then return base_cd end
			local cd = tonumber(base_cd) or 30
			if mode == "mult" then
				cd = cd * C.num("k28_reinf_mult", 0.50, 0.25, 3.00)
			elseif mode == "fixed" then
				cd = math.floor(C.num("k28_reinf_fixed", 90, 15, 120) + 0.5)
			end
			if has_perk and not C.on("k28_reinf_noperk_on", true) then
				cd = cd * 0.6
			end
			return math.max(1.0, cd)
		end

		-- ============================================================ K28 E196 多人增援全员齐发落仓
		C.k28_apply_salvo_drop = function(dead_players, base_timer, base_pos)
			if not C.on("k28_reinf_salvo_on", false) or type(dead_players) ~= "table" or #dead_players < 2 then
				return false
			end
			local n = #dead_players
			for k = 1, n do
				local dp = dead_players[k]
				if type(dp) == "table" then
					dp.spawn_timer = base_timer
					-- 2.5m 环形微错开防后落空投仓同秒砸死队友（踩坑 #15）
					local ang = ((k - 1) / n) * 6.283185
					local bx = (type(base_pos) == "table" and (base_pos.x or base_pos[1])) or 0
					local by = (type(base_pos) == "table" and (base_pos.y or base_pos[2])) or 0
					local bz = (type(base_pos) == "table" and (base_pos.z or base_pos[3])) or 0
					dp.spawn_pos = { bx + math.cos(ang) * 2.5, by + math.sin(ang) * 2.5, bz }
				end
			end
			return true
		end

		-- ============================================================ K28 E193 样本续杯 & E198 样本/杀敌/任务奖增援 & E197 完成目标回血
		C.step_k28_samples_and_obj = function(state)
			if type(state) ~= "table" then return end
			local samples = C._econ_samples(state)
			local inv_cls = rawget(_G, "InventoryComponent")

			-- E193 样本续杯：每捡 N 个样本限次战备 +1 次（经 set_protected 写 uses_left 防反作弊）
			local ref_n = math.floor(C.num("k28_sample_refill_n", 0, 0, 6) + 0.5)
			if ref_n > 0 and samples > 0 then
				local step = math.floor(samples / ref_n)
				if step > C._k28_refill_step then
					local gain = step - C._k28_refill_step
					C._k28_refill_step = step
					local uncap = C.on("k28_refill_uncap_on", true)
					local em = state.entity_manager
					if type(em) == "table" and type(em.get_master_entities) == "function" then
						local ok_i, invs = pcall(em.get_master_entities, em, "inventory")
						if ok_i and type(invs) == "table" then
							for _, ctx in pairs(invs) do
								local st = type(ctx) == "table" and ctx.state or nil
								if type(st) == "table" and type(st.stratagems) == "table" then
									for _, slot in ipairs(st.stratagems) do
										if type(slot) == "table" and type(slot.uses_left) == "number" and slot.uses_left >= 0 and slot.unlimited ~= true then
											local nv = slot.uses_left + gain
											local cap_u = tonumber(slot.num_uses) or tonumber(slot.max_uses)
											if not uncap and cap_u ~= nil and cap_u > 0 then
												nv = math.min(cap_u, nv)
											end
											if type(inv_cls) == "table" and type(inv_cls.set_protected) == "function" then
												pcall(inv_cls.set_protected, inv_cls, slot, "uses_left", nv)
											else
												slot.uses_left = nv
											end
										end
									end
								end
							end
						end
					end
				end
			end

			-- E198a 样本换增援（不扣样本；全端同步触发使客机在 reset_cd 下也能清零本机增援冷却）
			local life_s = math.floor(C.num("k28_life_per_samples", 0, 0, 6) + 0.5)
			if life_s > 0 and samples > 0 then
				local step = math.floor(samples / life_s)
				if step > C._k28_life_sample_step then
					local gain = step - C._k28_life_sample_step
					C._k28_life_sample_step = step
					for _ = 1, gain do C.grant_team_reinforce_life(state, "sample") end
				end
			end

			-- E197 完成任务点全队回血（房主）& E198c 完成任务点奖增援（全端监测清 CD，房主加命/拉人）
			if type(state.mission_manager) == "table" and type(state.mission_manager.get_num_completed_objectives) == "function" then
				local ok_o, done_n = pcall(state.mission_manager.get_num_completed_objectives, state.mission_manager)
				if ok_o and type(done_n) == "number" and done_n > C._k28_last_obj_done then
					local delta = done_n - C._k28_last_obj_done
					C._k28_last_obj_done = done_n
					if state.is_server == true then
						local heal_pct = math.floor(C.num("k28_obj_heal_pct", 0, 0, 100) + 0.5)
						if heal_pct > 0 and type(C._squad_heal_pct_any) == "function" then
							local avs = C.all_alive_avatars(state)
							for i = 1, #avs do
								C._squad_heal_pct_any(state, avs[i], heal_pct)
							end
						end
					end
					if C.on("k28_life_obj_on", false) then
						for _ = 1, delta do C.grant_team_reinforce_life(state, "objective") end
					end
				end
			end
		end

		-- E198b 杀敌里程碑奖增援（接入批次 5 的 C.on_enemy_dead）
		if type(C.on_enemy_dead) == "function" then
			C.on_enemy_dead("k28_kill_life", function(state, _unit)
				if type(state) ~= "table" then return end
				local per_k = math.floor(C.num("k28_life_per_kills", 0, 0, 200) + 0.5)
				if per_k <= 0 then return end
				C._k28_life_kill_count = (C._k28_life_kill_count or 0) + 1
				local step = math.floor(C._k28_life_kill_count / per_k)
				if step > C._k28_life_kill_step then
					C._k28_life_kill_step = step
					C.grant_team_reinforce_life(state, "kills")
				end
			end)
		end

		-- ============================================================ 生命周期：幂等补装 & 跨局清理
		C.install_economy_hooks = function()
			C._wrap_k27_inventory(rawget(_G, "InventoryComponent"))
			C._wrap_k27_supply_crate(rawget(_G, "SupplyCrateComponent"))
			C._wrap_k27_ttl(rawget(_G, "TimeToLiveComponent"))
			C._wrap_k28_state_game(rawget(_G, "StateGame"))
			C._wrap_k28_vehicle_weight(rawget(_G, "VehicleComponent"))
		end

		C.reset_economy = function()
			C._k27_start_scaled = {}
			C._k27_mimic_rolled = {}
			C._k28_refill_step = 0
			C._k28_life_sample_step = 0
			C._k28_life_kill_count = 0
			C._k28_life_kill_step = 0
			C._k28_solo_inited = false
			C._k28_last_obj_done = 0
			C._k28_reinf_patched = {}
		end

		C.tick_economy = function(state, dt)
			if not C._hooks_due or C._hooks_due("economy", dt) then
				C.install_economy_hooks()
			end
			if C._idle_skip and C._idle_skip("economy") then return end
			if type(state) ~= "table" or state.generated_level == nil then return end
			C.step_k28_solo_bank(state)
			C.step_k28_samples_and_obj(state)
		end

		bus.on_tick("controls_economy", C.tick_economy)
		bus.on_reset("controls_economy", C.reset_economy)
	end
end
