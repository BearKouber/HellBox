-- [better gear] 「更好的战略配备」新版武器、背包、载具、炮台、战略配备数值及机制重做。
-- 由 build.py 追加到 character_state_machine 末尾，位于 better_perks.lua 之后。
--
-- 设计原则：
--   - 所有表数值修改均在首次改动前备份原值；当「更好的战略配备」关闭或进入试炼场时自动 100% 写回原版数值。
--   - 所有机制 Hook 均由 active() 门控，关闭修正参数时零副作用、不干扰原版流程。
--   - 所有引擎调用均由 pcall 保护，异常仅写入 HellBoxLog，绝不导致闪退。
do
	local BG = BetterGear or {}

	BetterGear = BG

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "better_gear", tostring(msg))
		end
	end

	-- 门控：由官方修正参数「更好的战备平衡」（better_gear_balance -> HellBoxRoomGate）统一控制，与纯分槽彻底解耦
	local function active()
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

	BG.is_active = active

	-- 独立门控：由官方修正参数「更好的怪物平衡」（better_enemy_balance -> HellBoxRoomGate）统一控制，与战备平衡和分槽彻底解耦
	local function enemy_active()
		local bl = rawget(_G, "BetterLoadout")

		if type(bl) == "table" and type(bl.is_enemy_balance_game) == "function" then
			return bl.is_enemy_balance_game() == true
		end

		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) == "table" and type(cm.param_on) == "function" then
			local ok, on = pcall(cm.param_on, "better_enemy_balance")

			if ok and on == true then
				local boot = rawget(_G, "Boot")
				local sm = type(boot) == "table" and boot.state_machine
				local st = sm and type(sm.get_current_state) == "function" and sm:get_current_state()

				if type(st) == "table" and st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
					return false
				end

				return true
			end
		end

		return false
	end

	BG.is_enemy_active = enemy_active

	-- 回放期只读视觉门控：录像开启了「更好的战备平衡」时仅还原电塔范围光圈与烟雾雷粒子等纯视觉附带效果，不改动任何数值表
	local function replay_visual_active()
		local np = rawget(_G, "HellBoxNetPlayState")

		if type(np) ~= "table" or np.active ~= true then
			return false
		end

		local bl = rawget(_G, "BetterLoadout")

		if type(bl) == "table" and type(bl.is_balance_replay) == "function" then
			return bl.is_balance_replay() == true
		end

		return np.replay_bal == true
	end

	BG.is_replay_visual_active = replay_visual_active

	local function ctl_on(key)
		local c = rawget(_G, "HellBoxControls")

		return type(c) == "table" and type(c.on) == "function" and c.on(key, false) == true
	end

	local function game_state()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if not sm or sm:get_current_state_name() ~= "game" then
			return nil
		end

		return sm:get_current_state()
	end

	local function shallow_copy(t)
		local out = {}

		for k, v in pairs(t) do
			out[k] = v
		end

		return out
	end

	local function unit_path_of(unit)
		if not unit or not Unit.alive(unit) then
			return ""
		end

		local ok1, sp = pcall(Unit.get_data, unit, "settings_path")

		if ok1 and type(sp) == "string" and sp ~= "" then
			return sp
		end

		local ok2, s = pcall(function()
			return LuaSettingsManager:get_settings_by_unit(unit)
		end)

		if ok2 and type(s) == "table" then
			local p = s.unit_path or s.settings_path or s.name

			if type(p) == "string" and p ~= "" then
				return p
			end
		end

		return ""
	end

	-- ----------------------------------------------------------------------
	-- 第一部分：表数值安全覆写 & 无损还原框架
	-- ----------------------------------------------------------------------
	BG.saved = BG.saved or setmetatable({}, { __mode = "k" }) -- tbl -> { [key] = { had, val } }
	BG.applied = BG.applied or false
	BG.enemy_saved = BG.enemy_saved or setmetatable({}, { __mode = "k" }) -- tbl -> { [key] = { had, val } }
	BG.enemy_applied = BG.enemy_applied or false

	local function inner(t)
		if type(t) ~= "table" then
			return t
		end

		local ok, p = pcall(function()
			return t.__protected_table
		end)

		return (ok and type(p) == "table") and p or t
	end

	local function resolve(tbl, path)
		local parts = {}

		for p in tostring(path):gmatch("[^%.]+") do
			parts[#parts + 1] = tonumber(p) or p
		end

		if #parts == 0 then
			return nil, nil
		end

		local cur = inner(tbl)

		for i = 1, #parts - 1 do
			cur = type(cur) == "table" and inner(cur[parts[i]]) or nil

			if type(cur) ~= "table" then
				return nil, nil
			end
		end

		return cur, parts[#parts]
	end

	local function save_and_set(tbl, path, new_val)
		local parent, k = resolve(tbl, path)

		if type(parent) ~= "table" or k == nil then
			return false
		end

		local rec = BG.saved[parent]

		if not rec then
			rec = {}
			BG.saved[parent] = rec
		end

		if rec[k] == nil then
			rec[k] = { parent[k] ~= nil, parent[k] }
		end

		parent[k] = new_val

		return true
	end

	local function get_orig(tbl, path)
		local parent, k = resolve(tbl, path)

		if type(parent) ~= "table" or k == nil then
			return nil
		end

		local rec = BG.saved[parent]

		if rec and rec[k] ~= nil then
			return rec[k][2]
		end

		return parent[k]
	end

	-- 只读导出：供 StratParamsMod 的 vmult 查询「更好的战略配备」修改之前的原版值；未生效或未改过返回 nil
	BG.orig_value = function(parent_table, key)
		if not BG.applied or type(parent_table) ~= "table" or key == nil then
			return nil
		end

		local p = inner(parent_table)
		local rec = BG.saved[p]

		if rec and rec[key] ~= nil and rec[key][1] then
			return rec[key][2]
		end

		return nil
	end

	local function mul_val(tbl, path, mult, round_int, min_val)
		local orig = get_orig(tbl, path)

		if type(orig) ~= "number" then
			return false
		end

		local v = orig * mult

		if round_int then
			v = math.floor(v + 0.5)
		end

		if min_val and v < min_val then
			v = min_val
		end

		return save_and_set(tbl, path, v)
	end

	local function add_val(tbl, path, delta, round_int, min_val)
		local orig = get_orig(tbl, path)

		if type(orig) ~= "number" then
			return false
		end

		local v = orig + delta

		if round_int then
			v = math.floor(v + 0.5)
		end

		if min_val and v < min_val then
			v = min_val
		end

		return save_and_set(tbl, path, v)
	end

	-- 枚举某个 unit_path 的基表 + 全部升级置换表 (0..7)，调用 fn(tbl, up_idx, is_mk3)
	local function for_unit_tables(unit_path, fn)
		local lsm = rawget(_G, "LuaSettingsManager")

		if type(lsm) ~= "table" then
			return
		end

		local seen = {}

		local function visit(tbl, up)
			if type(tbl) ~= "table" then
				return
			end

			local raw_t = inner(tbl)

			if seen[raw_t] then
				return
			end

			seen[raw_t] = true

			local is_mk3 = (type(up) == "number" and up >= 2)

			pcall(fn, raw_t, up, is_mk3)
		end

		if type(lsm.get_settings_by_unit_path) == "function" then
			local ok, base = pcall(lsm.get_settings_by_unit_path, lsm, unit_path)

			if ok then
				visit(base, 0)
			end
		end

		if type(lsm.get_modified_settings) == "function" then
			for up = 0, 7 do
				local ok, modt = pcall(lsm.get_modified_settings, lsm, unit_path, up)

				if ok and type(modt) == "table" then
					visit(modt, up)
				end
			end
		end
	end

	-- 修改 LoadoutSettings.stratagems 中某战备的表（含 upgrades[1..n]）
	local function edit_strat(name, fn)
		local ls = rawget(_G, "LoadoutSettings")

		if type(ls) ~= "table" or type(ls.get_item) ~= "function" then
			return
		end

		local ok, item = pcall(ls.get_item, "stratagems", name)

		if not ok or type(item) ~= "table" then
			return
		end

		pcall(fn, item, 0, false)

		if type(item.upgrades) == "table" then
			for idx, up in ipairs(item.upgrades) do
				if type(up) == "table" then
					pcall(fn, up, idx, idx >= 2)
				end
			end
		end
	end

	-- 与 K11 手雷携带上限协调：K11 非默认(≠2) 时优先取 K11 值，否则沿用更好的战略配备(开=3，关=2)
	BG._desired_grenade_cap = function(bg_on)
		local ctl = rawget(_G, "HellBoxControls")

		if type(ctl) == "table" and type(ctl.grenade_cap_override) == "function" then
			local ok, ov = pcall(ctl.grenade_cap_override)

			if ok and type(ov) == "number" then
				local n = math.floor(ov + 0.5)

				if n < 1 then
					n = 1
				elseif n > 12 then
					n = 12
				end

				return n
			end
		end

		return bg_on and 3 or 2
	end

	-- 同步修改 InventoryComponent 局部手榴弹上限 upvalue (var_0_0，支持 1~12 与 2/3 互相切换)
	local function set_inventory_grenade_upvalue(cap)
		cap = math.floor((tonumber(cap) or 2) + 0.5)

		if cap < 1 then
			cap = 1
		elseif cap > 12 then
			cap = 12
		end

		local dbg = rawget(_G, "debug")
		local ic = rawget(_G, "InventoryComponent")

		if type(dbg) ~= "table" or type(dbg.getupvalue) ~= "function" or type(dbg.setupvalue) ~= "function"
				or type(ic) ~= "table" or type(ic.has_full_ammo) ~= "function" then
			return
		end

		local orig_hf = rawget(ic, "_hb_bg_orig_has_full_ammo") or BG._orig_has_full_ammo or ic.has_full_ammo

		if type(orig_hf) ~= "function" then
			return
		end

		pcall(function()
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

					if not name then
						break
					end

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
				BG.current_grenade_cap = cap
			end
		end)
	end

	BG.sync_grenade_cap = function()
		local cap = BG._desired_grenade_cap(active())

		set_inventory_grenade_upvalue(cap)

		return cap
	end

	local function restore_all_tables()
		for parent, rec in pairs(BG.saved) do
			for k, pair in pairs(rec) do
				if pair[1] then
					parent[k] = pair[2]
				else
					parent[k] = nil
				end
			end
		end

		set_inventory_grenade_upvalue(BG._desired_grenade_cap(false))
		BG.applied = false
	end

	-- ----------------------------------------------------------------------
	-- 全量应用新版数值表改动
	-- ----------------------------------------------------------------------
	local function apply_all_tables()
		if BG.applied then
			return
		end

		-- ============ 0. 手榴弹上限改为 3 颗（若 K11 覆盖则优先用 K11 上限；燃烧模板保持原版不改全局） ============
		set_inventory_grenade_upvalue(BG._desired_grenade_cap(true))

		-- ============ A. 主武器 ============
		-- 1) AR-19 解放者：基础伤害 75 -> 100，暴击伤害 100 -> 120
		for_unit_tables("equipment/wep_assaultrifle_01", function(t)
			save_and_set(t, "weapon_info.power", 100)
			save_and_set(t, "weapon_info.power_crit", 120)
		end)

		-- 2) SG-8 制裁者：保持原版 10 颗 × 80 伤害（800 裸伤），仅新增小穿甲（armorpiercing，护甲 -15）
		for_unit_tables("equipment/wep_shotgun_02", function(t)
			save_and_set(t, "weapon_info.attributes.armorpiercing", true)
		end)

		-- 2B) SG-8S 双重自由：保持原版 30° 散布、85 伤害、13m 射程与 1.0x 换弹移速不变，仅优化换弹时间 1.5s -> 1.3s
		for_unit_tables("equipment/wep_shotgun_03", function(t)
			save_and_set(t, "weapon_info.reload_duration", 1.3)
			save_and_set(t, "weapon_info.reload_duration_fast", 1.3)
		end)

		-- 3) SMG-45 防卫者：射程 13->15m，伤害 60/70 -> 80/90，射速 500->550，高机动快换弹（1.2s / 0.7s，换弹移速 1.5x）
		for_unit_tables("equipment/wep_submachinegun_01", function(t)
			save_and_set(t, "weapon_info.power", 80)
			save_and_set(t, "weapon_info.power_crit", 90)
			save_and_set(t, "weapon_info.firerate", 550)
			save_and_set(t, "weapon_info.range", 15)
			save_and_set(t, "weapon_info.reload_duration", 1.2)
			save_and_set(t, "weapon_info.reload_duration_fast", 0.7)
			save_and_set(t, "weapon_info.move_speed_reload", 1.5)
		end)

		-- 3B) MP-98 骑士：射程 13->15m，伤害 60/70 -> 70/85，备弹 6/12 -> 8/16，高机动快换弹（1.2s / 0.7s，换弹移速 1.5x）
		for_unit_tables("equipment/wep_submachinegun_02", function(t)
			save_and_set(t, "weapon_info.power", 70)
			save_and_set(t, "weapon_info.power_crit", 85)
			save_and_set(t, "weapon_info.magazines", 8)
			save_and_set(t, "weapon_info.magazines_max", 16)
			save_and_set(t, "weapon_info.range", 15)
			save_and_set(t, "weapon_info.reload_duration", 1.2)
			save_and_set(t, "weapon_info.reload_duration_fast", 0.7)
			save_and_set(t, "weapon_info.move_speed_reload", 1.5)
		end)

		-- 4) SMG-34 忍者：射程 13->16m，伤害 70/80 -> 80/95，穿甲升级位保留穿甲同时获得穿透（unstoppable），高机动快换弹
		for_unit_tables("equipment/wep_submachinegun_03", function(t)
			save_and_set(t, "weapon_info.power", 80)
			save_and_set(t, "weapon_info.power_crit", 95)
			save_and_set(t, "weapon_info.range", 16)
			save_and_set(t, "weapon_info.reload_duration", 1.2)
			save_and_set(t, "weapon_info.reload_duration_fast", 0.7)
			save_and_set(t, "weapon_info.move_speed_reload", 1.5)

			local orig_ap = get_orig(t, "weapon_info.attributes.armorpiercing")

			if orig_ap == true then
				save_and_set(t, "weapon_info.attributes.unstoppable", true)
			end
		end)

		-- 5) M2016 建构：增加冲锋枪同款小眩晕弹（bullet_stun）
		for_unit_tables("equipment/wep_bolt_action_01", function(t)
			local orig_se = get_orig(t, "weapon_info.hit_status_effects")
			local nse = {}

			if type(orig_se) == "table" then
				for i, v in ipairs(orig_se) do
					nse[i] = v
				end
			end

			local has = false

			for _, v in ipairs(nse) do
				if v == "bullet_stun" then
					has = true
				end
			end

			if not has then
				nse[#nse + 1] = "bullet_stun"
			end

			save_and_set(t, "weapon_info.hit_status_effects", nse)
		end)

		-- 6) LAS-5 长柄镰：开火转向 0.35 -> 0.45；出伤速度随热量线性增伤 1.15x -> 1.85x（在 HealthComponent Hook 实现）
		for_unit_tables("equipment/wep_laserrifle_01", function(t)
			save_and_set(t, "weapon_info.turn_speed_fire", 0.45)
		end)

		-- 7) AC-3 电弧发射器：增加冲锋枪同款小眩晕（bullet_stun）+ 穿拿盾军团士兵在 Hook 里实现
		for_unit_tables("equipment/wep_arcrifle_01", function(t)
			local orig_se = get_orig(t, "weapon_info.hit_status_effects")
			local nse = {}

			if type(orig_se) == "table" then
				for i, v in ipairs(orig_se) do
					nse[i] = v
				end
			end

			local has = false

			for _, v in ipairs(nse) do
				if v == "bullet_stun" then
					has = true
				end
			end

			if not has then
				nse[#nse + 1] = "bullet_stun"
			end

			save_and_set(t, "weapon_info.hit_status_effects", nse)
		end)

		-- 8) LHO-63 野营者：基础伤害 325，暴击伤害提升至 900（450 -> 900）
		for_unit_tables("equipment/wep_marksmanrifle_01", function(t)
			save_and_set(t, "weapon_info.power", 325)
			save_and_set(t, "weapon_info.power_crit", 900)
		end)

		-- 9) CR-9 抑制者：75->175 / 暴击 100->200 / 穿甲直击有效（对齐焦土）/ 爆伤 150->250 / 快速换弹 2.5->1.5
		for_unit_tables("equipment/wep_canisterrifle_01", function(t)
			save_and_set(t, "weapon_info.power", 175)
			save_and_set(t, "weapon_info.power_crit", 200)
			save_and_set(t, "weapon_info.attributes.armorpiercing", true)
			save_and_set(t, "explosive_info.armorpiercing", true)
			save_and_set(t, "explosive_info.blast_power", 250)
			save_and_set(t, "weapon_info.reload_duration_fast", 1.5)
		end)

		-- 10) PLAS-1 焦土：全自动 + 快速换弹 2.5 -> 1.5
		for_unit_tables("equipment/wep_plasma_01", function(t)
			save_and_set(t, "weapon_info.attributes.fully_automatic", true)
			save_and_set(t, "weapon_info.reload_duration_fast", 1.5)
		end)

		-- 11) AC-5 电弧霰弹枪：不需要蓄力、1s 攻击间隔瞬发；
		--     伤害固定为 75% 蓄力（20 + 380*0.75 = 305），射程与扇区在瞬发 Hook 中按 60% 蓄力结算（44°、未升 5.6m / 满升 7.4m）
		for_unit_tables("equipment/wep_arcshotgun_01", function(t)
			save_and_set(t, "weapon_info.min_heat_to_fire", 0)
			save_and_set(t, "weapon_info.firerate", 60)

			local orig_min = get_orig(t, "weapon_info.min_power")
			local orig_max = get_orig(t, "weapon_info.max_power")

			if type(orig_min) == "number" and type(orig_max) == "number" then
				local p75 = orig_min + (orig_max - orig_min) * 0.75

				save_and_set(t, "weapon_info.min_power", p75)
				save_and_set(t, "weapon_info.max_power", p75)
			end
		end)

		-- 11B) 太刀（equipment/wep_saber_01）：移除无视护甲/穿甲，基础伤害 250 -> 300，挥砍命中范围内所有目标（含友伤）
		--      - 不带「有力的臂膀」（威力 300）：砍不动首领（cyborg_hulk_assassinate，armor_min=300），但可一刀秒杀生化兵/武斗虫并砍动巨型者（200 甲）
		--      - 携带「有力的臂膀」（威力 300+100=400）：可砍动首领（每刀 100 伤害）
		--      - 无论带不带「有力的臂膀」：均无法打动坦克重甲（步兵战车/巨兽/坦克虫甲壳 armor_min=1000~2000）
		for_unit_tables("equipment/wep_saber_01", function(t)
			save_and_set(t, "melee_info.power", 300)
			save_and_set(t, "melee_info.hit_all", true)
		end)

		-- ============ B. 支援武器 & 背包 ============
		-- 12) MG-94 机枪：弹容量 150 -> 200（+50，MK2 250 -> 300），换弹时间 5s -> 2.5s，新增小穿甲（armorpiercing，护甲 -15）
		for_unit_tables("equipment/wep_mg_01", function(t)
			add_val(t, "weapon_info.magazine_capacity", 50, true, 1)
			save_and_set(t, "weapon_info.reload_duration", 2.5)
			save_and_set(t, "weapon_info.reload_duration_fast", 2.5)
			save_and_set(t, "weapon_info.attributes.armorpiercing", true)
		end)

		-- 13) LAS-98 激光大炮：出伤速度 +25%（Hook delta_time x1.25，不改转向速度）；不附带火焰附伤

		-- 14) RL-112 无后座力步枪：备弹 6 -> 8 发（在弹药背包），换弹时间 5s -> 3.5s，不可阻挡（穿透直线含坦克在 Hook 补全）
		for_unit_tables("equipment/wep_rpg_01", function(t)
			save_and_set(t, "weapon_info.reload_duration", 3.5)
			save_and_set(t, "weapon_info.reload_duration_fast", 3.5)
			save_and_set(t, "weapon_info.attributes.unstoppable", true)
		end)
		for_unit_tables("equipment/wep_rpg_backpack_01", function(t)
			save_and_set(t, "backpack_info.num_uses", 8)
			save_and_set(t, "backpack_info.num_uses_max", 8)
		end)

		-- 15) EAT-17 抛弃式反战车火箭：加无视护甲
		for_unit_tables("equipment/wep_law_01", function(t)
			save_and_set(t, "weapon_info.attributes.ignore_armor", true)
			save_and_set(t, "weapon_info.attributes.armorignore", true)
			save_and_set(t, "explosive_info.ignore_armor", true)
		end)

		-- 16) AC-22 “达姆”机炮：换弹时间 4/3 -> 3/2
		for_unit_tables("equipment/wep_20mm_cannon", function(t)
			save_and_set(t, "weapon_info.reload_duration", 3)
			save_and_set(t, "weapon_info.reload_duration_fast", 2)
		end)

		-- 17) MLS-4X “突击队”：备弹 6 -> 8 发（在弹药背包），换弹时间 5s -> 3.5s
		for_unit_tables("equipment/wep_missile_launcher_01", function(t)
			save_and_set(t, "weapon_info.reload_duration", 3.5)
			save_and_set(t, "weapon_info.reload_duration_fast", 3.5)
		end)
		for_unit_tables("equipment/wep_missile_launcher_backpack_01", function(t)
			save_and_set(t, "backpack_info.num_uses", 8)
			save_and_set(t, "backpack_info.num_uses_max", 8)
		end)

		-- 18) AD-334 “护卫犬”：伤害 50 -> 150，同时提升巡航跟随速度与开火转向响应（配合夹角门控 Hook 修复对空气空射/跟丢不开火）
		for_unit_tables("equipment/equipment_drone_defensive_01", function(t)
			save_and_set(t, "weapon_info.power", 150)
			save_and_set(t, "drone_info.max_speed", 16)
			save_and_set(t, "drone_info.turn_speed_firing", 0.02)
			save_and_set(t, "drone_info.check_for_target_interval", 0.35)
		end)

		-- 19) AD-289 “天使”：治疗剂容量 50 -> 200
		for_unit_tables("equipment/equipment_drone_heal_01", function(t)
			save_and_set(t, "weapon_info.magazine_capacity", 200)
		end)

		-- 20) SH-32 定向动能护盾：护盾护甲区间 ×1.25（统一由运行时 sync_sh32_damage_zones 同步实例，避免改模板叠乘）

		-- ============ C. 载具 & 机甲 ============
		-- 21) EXO-44 步行者：转管机枪增加手枪穿甲（armorpiercing），导弹改为无视护甲
		for_unit_tables("gameobjects/gameobject_mechsuit_01", function(t)
			save_and_set(t, "weapon_info.attributes.armorpiercing", true)
		end)
		for _, mpath in ipairs({ "gameobjects/gameobject_homing_missile_mech", "gameobjects/gameobject_homing_missile_anti_tank" }) do
			for_unit_tables(mpath, function(t)
				save_and_set(t, "explosive_info.ignore_armor", true)
				save_and_set(t, "explosive_info.armorignore", true)
			end)
		end

		-- 22) M5 APC：保持原射速、散布、射程与效果不变，仅伤害与穿甲改为 AC-22 机炮数值（600 / 暴击 720）
		for_unit_tables("gameobjects/gameobject_infantryvehicle_main_turret", function(t)
			save_and_set(t, "weapon_info.power", 600)
			save_and_set(t, "weapon_info.power_crit", 720)
			save_and_set(t, "weapon_info.attributes.armorpiercing", false)
		end)

		-- 23) EXO-48 “黑曜石”：伤害与穿甲改为 AC-22 机炮数值（600 / 暴击 720），两臂弹药削弱一半（250 -> 125）
		for _, arm in ipairs({ "gameobjects/gameobject_mechsuit_02_autocannon_arm", "gameobjects/gameobject_mechsuit_02_autocannon_arm_right" }) do
			for_unit_tables(arm, function(t)
				save_and_set(t, "weapon_info.power", 600)
				save_and_set(t, "weapon_info.power_crit", 720)
				save_and_set(t, "weapon_info.attributes.armorpiercing", false)
				mul_val(t, "weapon_info.magazine_capacity", 0.5, true, 1)
			end)
		end

		-- 24) EXO-51 “重步者”：弹容量增加 50%，喷火器直喷伤害增强（250 -> 350，燃烧叠层与焚化炉一致最高 2 层在 Hook 实现）
		for_unit_tables("gameobjects/gameobject_mechsuit_03_cannon", function(t)
			mul_val(t, "weapon_info.magazine_capacity", 1.5, true, 1)
		end)
		for_unit_tables("gameobjects/gameobject_mechsuit_03_flamethrower", function(t)
			mul_val(t, "weapon_info.magazine_capacity", 1.5, true, 1)
			save_and_set(t, "weapon_info.power", 350)
			save_and_set(t, "weapon_info.power_crit", 350)
		end)

		-- 25) MC-109 “神锤”摩托车：血量增加一倍（x2）
		for_unit_tables("gameobjects/gameobject_bike_01", function(t)
			mul_val(t, "health_info.health", 2.0)
		end)

		-- ============ D. 炮台 & 防御 ============
		-- 26) A/MG-11 转管机枪炮台：生命值 x3，加手枪穿甲弹同款穿甲
		for_unit_tables("gameobjects/gameobject_hellpod_minigun_turret", function(t)
			mul_val(t, "health_info.health", 3.0)
			save_and_set(t, "weapon_info.attributes.armorpiercing", true)
		end)

		-- 27) A/RX-34 轨道炮炮台：生命值 x3
		for_unit_tables("gameobjects/gameobject_hellpod_railcannon_turret", function(t)
			mul_val(t, "health_info.health", 3.0)
		end)

		-- 28) A/GL-8 发射器炮台：生命值 x3
		for_unit_tables("gameobjects/gameobject_hellpod_grenade_turret", function(t)
			mul_val(t, "health_info.health", 3.0)
		end)

		-- 29) A/AC-6 特斯拉塔：射程 ×1.25（8 -> 10m），索敌增加至 5 个
		for_unit_tables("gameobjects/gameobject_hellpod_tesla_01", function(t)
			mul_val(t, "tesla_info.range", 1.25)
			save_and_set(t, "tesla_info.num_bolts", 5)
		end)

		-- ============ E. 进攻战备 ============
		-- 30) “辩护者”空投炸弹：冷却时间 15s，可无限使用
		edit_strat("stratagem_dive_bomb", function(t)
			if t.cooldown_time ~= nil then
				save_and_set(t, "cooldown_time", 15)
			end

			if t.num_uses ~= nil then
				save_and_set(t, "num_uses", nil)
			end
		end)

		-- 31) 外层空间轨道激光炮攻击：外围和内部伤害都 x5，无视护甲（稳定摧毁防空炮/光能信标），并解锁锁定生化战车与虫族重甲巨兽
		for_unit_tables("gameobjects/orbital_strike", function(t)
			mul_val(t, "explosive_info.center_power", 5.0)
			mul_val(t, "explosive_info.blast_power", 5.0)
			save_and_set(t, "explosive_info.ignore_armor", true)
			save_and_set(t, "homing_info.untargetable_units", {})
		end)

		-- 32) “大锤”精准火炮：冷却时间 120 -> 90s（外围伤害 650 -> 2000 在 ExplosionManager Hook 里实现）
		edit_strat("stratagem_precision_artillery", function(t)
			if t.cooldown_time ~= nil then
				save_and_set(t, "cooldown_time", 90)
			end
		end)

		BG.applied = true
		log("applied new better_gear table overrides")
	end

	-- ----------------------------------------------------------------------
	-- 独立的「更好的怪物平衡」表数值安全覆写 & 无损还原（与战备平衡完全解耦）
	-- ----------------------------------------------------------------------
	local function enemy_save_and_set(tbl, path, new_val)
		local parent, k = resolve(tbl, path)

		if type(parent) ~= "table" or k == nil then
			return false
		end

		local rec = BG.enemy_saved[parent]

		if not rec then
			rec = {}
			BG.enemy_saved[parent] = rec
		end

		if rec[k] == nil then
			rec[k] = { parent[k] ~= nil, parent[k] }
		end

		parent[k] = new_val

		return true
	end

	local function enemy_get_orig(tbl, path)
		local parent, k = resolve(tbl, path)

		if type(parent) ~= "table" or k == nil then
			return nil
		end

		local rec = BG.enemy_saved[parent]

		if rec and rec[k] ~= nil then
			return rec[k][2]
		end

		return parent[k]
	end

	local function enemy_mul_val(tbl, path, mult, round_int, min_val)
		local orig = enemy_get_orig(tbl, path)

		if type(orig) ~= "number" then
			return false
		end

		local v = orig * mult

		if round_int then
			v = math.floor(v + 0.5)
		end

		if min_val and v < min_val then
			v = min_val
		end

		return enemy_save_and_set(tbl, path, v)
	end

	local function restore_enemy_tables()
		for parent, rec in pairs(BG.enemy_saved) do
			for k, pair in pairs(rec) do
				if pair[1] then
					parent[k] = pair[2]
				else
					parent[k] = nil
				end
			end
		end

		BG.enemy_applied = false
	end

	local function apply_enemy_tables()
		if BG.enemy_applied then
			return
		end

		-- ============ 「更好的怪物平衡」敌军数值增强（生化人/光能者；三族 N12～N15 巡逻与多人敌军移速 +25% 在机制 Hook 里动态管理） ============
		-- 1) 生化人·军团士兵（带盾）：投掷力气 +50%，并同步扩展投掷距离至 15m、压平抛射仰角确保飞得更远更准
		for_unit_tables("characters/cyborg_soldier_shield/cyborg_soldier_shield", function(t)
			enemy_mul_val(t, "enemy_info.power", 1.5)
			enemy_save_and_set(t, "enemy_info.attack_range_shoot_max", 15)
			enemy_save_and_set(t, "enemy_info.z_direction", 0.58)
		end)

		-- 2) 光能者：全部单位本体血量 +25%
		for _, illum in ipairs({
			"characters/illuminate_apprentice/illuminate_apprentice",
			"characters/illuminate_hunter/illuminate_hunter",
			"characters/illuminate_hunter/illuminate_hunter_elite",
			"characters/illuminate_illusionist/illuminate_illusionist",
			"characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate",
			"characters/illuminate_obelisk/illuminate_obelisk",
			"characters/illuminate_observer/illuminate_observer",
			"characters/illuminate_observer/illuminate_observer_elite",
			"characters/illuminate_observer/illuminate_observer_obsidian",
			"characters/illuminate_trickster/illuminate_trickster",
			"characters/illuminate_tripod/illuminate_tripod",
			"characters/illuminate_tripod/illuminate_tripod_elite",
			"characters/illuminate_boss/illuminate_boss",
		}) do
			for_unit_tables(illum, function(t)
				enemy_mul_val(t, "health_info.health", 1.25, true, 1)
			end)
		end

		BG.enemy_applied = true
		log("applied better_enemy_balance table overrides")
	end

	-- ----------------------------------------------------------------------
	-- 第二部分：核心机制级 Runtime Hook
	-- ----------------------------------------------------------------------
	local function add_status_safe(target, status_name, attacker_unit, owner_unit)
		if not target or not Unit.alive(target) or not EntityAux.has_component(target, "status") then
			return
		end

		if attacker_unit or owner_unit then
			pcall(EntityAux.queue_command_master, target, "status", "add_status", {
				status_effect = status_name,
				attacker_unit = attacker_unit,
				owner_unit = owner_unit,
			})
		else
			pcall(EntityAux.queue_command_master, target, "status", "add_status", status_name)
		end
	end

	-- 1) 燃烧系统重做（以毒气 heavy_poison_damage = 100 DPS 为基准）：
	--    - 敌军来源火焰（如生化兵喷火）：100% 走游戏原版数值与原版逻辑（24 DPS x 5s），绝不秒杀潜兵
	--    - 我方常规火（除焚化炉/重步者外，含燃烧雷/焦土/烈焰手枪/燃烧空袭）：最多 1 层，100 DPS x 5s（毒的 1 倍），取最高伤害
	--    - 焚化炉（FLAM-40）& EXO-51 重步者喷火器：最多叠加 2 层（0.25s 叠层冷却），100 -> 200 DPS x 5s（满层精确为毒的 2 倍）
	local function is_enemy_burn_source(new_eff)
		local atk = type(new_eff) == "table" and new_eff.attacker_unit
		local own = type(new_eff) == "table" and new_eff.owner_unit

		if atk and Unit.alive(atk) and EntityAux.has_component(atk, "enemy") then
			return true
		end

		if own and Unit.alive(own) and EntityAux.has_component(own, "enemy") then
			return true
		end

		local ap = (atk and Unit.alive(atk)) and unit_path_of(atk) or ""
		local op = (own and Unit.alive(own)) and unit_path_of(own) or ""

		if ap:find("characters/cyborg_") or ap:find("characters/bug_") or ap:find("characters/illuminate_")
				or op:find("characters/cyborg_") or op:find("characters/bug_") or op:find("characters/illuminate_") then
			return true
		end

		return false
	end

	local function is_stackable_flamer_source(new_eff)
		local atk = type(new_eff) == "table" and new_eff.attacker_unit
		local ap = (atk and Unit.alive(atk)) and unit_path_of(atk) or ""

		if ap:find("wep_flamethrower_01") or ap:find("flamethrower_napalm_area") or ap:find("mechsuit_03_flamethrower") then
			return true
		end

		return false
	end

	local slave_burn_rpc_t = setmetatable({}, { __mode = "k" }) -- unit -> 上次放行可叠层喷火 burn RPC 的时间戳

	local function hook_burn_priority()
		local ss = rawget(_G, "StatusSettings")

		if type(ss) == "table" and type(ss.burn) == "table"
				and type(ss.burn.activate_master) == "function"
				and not rawget(ss.burn, "_hb_bg_burnfix") then
			local orig_act = ss.burn.activate_master

			ss.burn.activate_master = function(unit, status_comp, new_eff, st, tpl, ...)
				if not active() or is_enemy_burn_source(new_eff) then
					return orig_act(unit, status_comp, new_eff, st, tpl, ...)
				end

				local is_flamer = is_stackable_flamer_source(new_eff)
				local now = Application.time_since_launch and Application.time_since_launch() or 0
				local list = type(st) == "table" and st.status_effects

				new_eff.health_state = EntityAux.state(unit, "health")
				new_eff.timer = 5.0
				new_eff.power = 100 -- 我方常规火基线：毒(100 DPS)的 1 倍，持续 5 秒
				new_eff._hb_stacks = 1
				new_eff._hb_last_stack_t = now
				new_eff.active = true
				new_eff.damage_timer = 0.25

				if type(list) == "table" then
					for _, cur in ipairs(list) do
						if cur ~= new_eff and cur.name == "burn" and cur.active and not cur.remove then
							local cur_p = tonumber(cur.power) or 0
							local cur_stacks = tonumber(cur._hb_stacks) or 1

							if is_flamer then
								-- 焚化炉 / 重步者：最多叠 2 层（100 -> 200 DPS x 5s，满层为毒的 2 倍），带 0.25s 叠层冷却
								local last_t = tonumber(cur._hb_last_stack_t) or 0
								local next_stacks = cur_stacks

								if cur_stacks < 2 and (now - last_t) >= 0.25 then
									next_stacks = cur_stacks + 1
									cur._hb_last_stack_t = now
								end

								local target_p = math.max(cur_p, next_stacks * 100)

								cur._hb_stacks = next_stacks
								cur.power = target_p
								cur.timer = math.max(tonumber(cur.timer) or 0, 5.0)
								new_eff.active = false
								new_eff.remove = true
							else
								-- 其他我方装备（含燃烧雷/焦土/烈焰手枪/燃烧空袭）：严格 1 层（100 DPS x 5s），按最高伤害保留，不降低已有强火
								if cur_p > 100 then
									cur.timer = math.max(tonumber(cur.timer) or 0, 5.0)
									new_eff.active = false
									new_eff.remove = true
								else
									new_eff.damage_timer = cur.damage_timer or 0.25
									new_eff.power = math.max(cur_p, 100)
									new_eff._hb_stacks = 1
									cur.active = false
									cur.remove = true
								end
							end

							break
						end
					end
				end

				if new_eff.active and type(st) == "table" then
					st.enabled_statuses = BitAux.modify_bit(st.enabled_statuses, StatusLookup.burn, true)
					st.enabled_elements = BitAux.modify_bit(st.enabled_elements, StatusElementLookup[new_eff.element], true)
				end
			end
			ss.burn._hb_bg_burnfix = true
		end

		local sc = rawget(_G, "StatusComponent")

		if type(sc) == "table" and type(sc.filter_slave_command) == "function"
				and not rawget(sc, "_hb_bg_burn_slave") then
			local orig_fsc = sc.filter_slave_command

			sc.filter_slave_command = function(self, unit, ctx, command_name, data, ...)
				local extra_burn_tpl = nil

				if active() and command_name == "do_damage" and type(data) == "table"
						and type(data.hit_status_effects) == "table"
						and unit and Unit.alive(unit)
						and type(ctx) == "table" and type(ctx.state) == "table"
						and not (type(ctx.state.health_state) == "table" and ctx.state.health_state.is_dead)
						and is_stackable_flamer_source(data)
						and type(PredictionUtility) == "table" and PredictionUtility.is_status_authoritative(unit) then
					local sts = rawget(_G, "StatusTemplateSettings")

					if type(sts) == "table" then
						for _, tpl_name in ipairs(data.hit_status_effects) do
							local tpl = sts[tpl_name]

							if type(tpl) == "table" and tpl.status_name == "burn" then
								local already_on = sc.is_element_enabled(unit, tpl.element) or sc.is_status_enabled(unit, tpl.status_name)
								local now = (Application and Application.time_since_launch and Application.time_since_launch()) or 0

								if already_on then
									local last_t = slave_burn_rpc_t[unit]

									if not last_t or (now - last_t) >= 0.25 then
										extra_burn_tpl = tpl_name
										slave_burn_rpc_t[unit] = now
									end
								else
									slave_burn_rpc_t[unit] = now
								end

								break
							end
						end
					end
				end

				local res = { orig_fsc(self, unit, ctx, command_name, data, ...) }

				if extra_burn_tpl and unit and Unit.alive(unit) then
					local owner_peer = EntityAux.owner(unit)

					if owner_peer then
						pcall(self.trigger_rpc_event_to, self, owner_peer, "rpc_add_status_request", unit, extra_burn_tpl, data.attacker_unit, data.owner_unit)
					end
				end

				return unpack(res)
			end
			sc._hb_bg_burn_slave = true
		end
	end

	-- 2) 手榴弹上限改为 3 个（HUD 保持原版 2 颗显示不变）
	local function hook_grenade_cap_3()
		local ic = rawget(_G, "InventoryComponent")

		if type(ic) ~= "table" or rawget(ic, "_hb_bg_gren3") then
			return
		end

		if type(ic.set_loadout) == "function" then
			local orig_sl = ic.set_loadout

			ic.set_loadout = function(self, unit, ctx, ...)
				local res = { orig_sl(self, unit, ctx, ...) }
				local cap = BG._desired_grenade_cap(active())

				if cap ~= 2 and type(ctx) == "table" and type(ctx.state) == "table" then
					pcall(self.set_protected, self, ctx.state, "num_grenades", cap)
				end

				return unpack(res)
			end
		end

		if type(ic.ammo_pickup) == "function" then
			local orig_ap = ic.ammo_pickup

			ic.ammo_pickup = function(self, unit, ctx, ...)
				local res = { orig_ap(self, unit, ctx, ...) }
				local cap = BG._desired_grenade_cap(active())

				if cap ~= 2 and type(ctx) == "table" and type(ctx.state) == "table" then
					pcall(self.set_protected, self, ctx.state, "num_grenades", cap)
				end

				return unpack(res)
			end
		end

		if type(ic.has_full_ammo) == "function" then
			local raw_hf = rawget(ic, "_hb_bg_orig_has_full_ammo")

			if type(raw_hf) ~= "function" then
				raw_hf = ic.has_full_ammo
				ic._hb_bg_orig_has_full_ammo = raw_hf
			end

			BG._orig_has_full_ammo = raw_hf

			local orig_hf = ic.has_full_ammo

			ic.has_full_ammo = function(inv_state, ...)
				local cap = BG._desired_grenade_cap(active())

				if cap ~= 2 and type(inv_state) == "table" and (tonumber(inv_state.num_grenades) or 0) < cap then
					return false
				end

				return orig_hf(inv_state, ...)
			end
		end

		ic._hb_bg_gren3 = true
	end

	-- 3) 真·隐身系统（烟雾弹 + 「我很神秘」统一入口）& 手持烟雾手雷 3 秒持续时间（到期同步停止烟雾粒子特效与隐藏区域模型）
	local GRENADE_SMOKE_DUR = 3.0
	local GRENADE_SMOKE_FADE_TAIL = 1.4
	local GRENADE_SMOKE_CLOUD_EFFECT = "effects/hb_grenade_smoke_cloud"
	local smoke_areas = setmetatable({}, { __mode = "k" }) -- smoke_unit -> radius
	local grenade_smoke_ttl = setmetatable({}, { __mode = "k" }) -- 手持烟雾雷生成的 smoke_unit -> { rem = 秒, stopped = bool }（兜底）
	local grenade_smoke_vfx = {} -- { { world, pids = {}, elapsed, active_end, cleanup_end, stopped } }
	local recent_smoke_grenades = {} -- { x, y, t }（仅用于区分手持烟雾雷与烟雾炮击）

	local function get_smoke_radius(sunit)
		local r = smoke_areas[sunit]

		if type(r) == "number" and r > 0 then
			return r
		end

		local ok, s = pcall(function()
			return LuaSettingsManager:get_settings_by_unit(sunit)
		end)

		r = 6.5

		if ok and type(s) == "table" then
			local cand = (s.area_effect_info and s.area_effect_info.radius)
				or (s.explosive_info and s.explosive_info.blast_radius)
				or s.unit_radius

			if type(cand) == "number" and cand >= 2.0 then
				r = cand
			end
		end

		smoke_areas[sunit] = r

		return r
	end

	local function mark_grenade_smoke_explosion(pos)
		if not pos then
			return
		end

		local now = Application.time_since_launch and Application.time_since_launch() or 0

		recent_smoke_grenades[#recent_smoke_grenades + 1] = {
			x = pos.x,
			y = pos.y,
			t = now,
		}
	end

	local function is_near_recent_grenade_smoke(pos)
		if not pos or #recent_smoke_grenades == 0 then
			return false
		end

		local now = Application.time_since_launch and Application.time_since_launch() or 0

		for i = #recent_smoke_grenades, 1, -1 do
			local rec = recent_smoke_grenades[i]

			if (now - rec.t) > 1.5 then
				table.remove(recent_smoke_grenades, i)
			else
				local dx = pos.x - rec.x
				local dy = pos.y - rec.y

				if dx * dx + dy * dy <= 9.0 then
					return true
				end
			end
		end

		return false
	end

	local function consume_recent_grenade_smoke(pos)
		return is_near_recent_grenade_smoke(pos)
	end

	local function is_smoke_area_active(su)
		if not su or not Unit.alive(su) then
			return false
		end

		if EntityAux.has_component(su, "spawn_area_effect") then
			local mst = EntityAux.has_component_master and EntityAux.has_component_master(su, "spawn_area_effect") and EntityAux.state_master(su, "spawn_area_effect") or nil
			local sst = EntityAux.state(su, "spawn_area_effect")
			local st = (type(mst) == "table" and mst) or (type(sst) == "table" and sst) or nil

			if type(st) == "table" then
				if st.field_active == false and (st.field_was_active == true or (tonumber(st.time_until_end) or 1) <= 0) then
					return false
				end
			end
		end

		local rec = grenade_smoke_ttl[su]

		if type(rec) == "table" and rec.stopped then
			return false
		end

		return true
	end

	local function apply_grenade_smoke_duration(u)
		if not u or not Unit.alive(u) then
			return
		end

		local act = 0.1

		-- gameobject_smoke_area 使用 spawn_area_effect 组件：
		-- 缩短 time_until_end 到 act + 3.0s，同时在 SpawnAreaEffectComponent.update_slaves 跳过 on_field_start，
		-- 阻止其内置 C++ Flow 节点 0x0b 发射不可控的 14 秒粒子（fef263ddb1c8a8a3），
		-- 视觉烟雾完全交由已掌握 pid 句柄的 wep_handgrenade_smoke 在 3s 时同步销毁。
		if EntityAux.has_component(u, "spawn_area_effect") then
			local mst = EntityAux.has_component_master and EntityAux.has_component_master(u, "spawn_area_effect") and EntityAux.state_master(u, "spawn_area_effect") or nil

			if type(mst) == "table" and type(mst.time_until_end) == "number" then
				act = tonumber(mst.time_until_activation) or 0.1
				mst.time_until_end = math.min(mst.time_until_end, act + GRENADE_SMOKE_DUR)
			end

			local sst = EntityAux.state(u, "spawn_area_effect")

			if type(sst) == "table" and type(sst.time_until_end) == "number" then
				act = tonumber(sst.time_until_activation) or act
				sst.time_until_end = math.min(sst.time_until_end, act + GRENADE_SMOKE_DUR)
			end
		end

		grenade_smoke_ttl[u] = {
			rem = act + GRENADE_SMOKE_DUR,
			stopped = false,
		}
	end

	local function refresh_smoke_areas(state, dt)
		local sp = type(state) == "table" and state.entity_spawner
		local wp = type(state) == "table" and state.world_proxy
		local cur_world = wp and type(wp.get_world) == "function" and wp:get_world() or nil

		-- 驱动手持烟雾手雷 3 秒持续浓烟视觉：
		--   起爆瞬间仅播 1 次 wep_handgrenade_smoke 爆烟 + 1 次 3 秒定制持续烟云 effects/hb_grenade_smoke_cloud（不再反复炸三下）；
		--   3.1s 有效期满后调用 stop_spawning_particles 让浓烟自然淡出，最晚 4.5s 兜底销毁粒子句柄。
		if type(dt) == "number" and dt > 0 and #grenade_smoke_vfx > 0 then
			for i = #grenade_smoke_vfx, 1, -1 do
				local rec = grenade_smoke_vfx[i]

				rec.elapsed = (rec.elapsed or 0) + dt

				if cur_world and rec.world == cur_world then
					if not rec.stopped and rec.elapsed >= rec.active_end then
						rec.stopped = true

						if type(World.stop_spawning_particles) == "function" then
							for j = 1, #rec.pids do
								local pid = rec.pids[j]

								pcall(function()
									if not World.are_particles_playing or World.are_particles_playing(cur_world, pid) then
										World.stop_spawning_particles(cur_world, pid)
									end
								end)
							end
						end
					end

					if rec.elapsed >= rec.cleanup_end then
						for j = 1, #rec.pids do
							local pid = rec.pids[j]

							pcall(function()
								if not World.are_particles_playing or World.are_particles_playing(cur_world, pid) then
									World.destroy_particles(cur_world, pid)
								end
							end)
						end

						table.remove(grenade_smoke_vfx, i)
					end
				elseif rec.elapsed >= rec.cleanup_end then
					table.remove(grenade_smoke_vfx, i)
				end
			end
		end

		-- 驱动手持烟雾手雷 3 秒兜底倒计时（不影响轰鸣者烟雾炮击的 12 秒）
		if type(dt) == "number" and dt > 0 then
			for su, rec in pairs(grenade_smoke_ttl) do
				if not Unit.alive(su) then
					grenade_smoke_ttl[su] = nil
					smoke_areas[su] = nil
				else
					rec.rem = rec.rem - dt

					if rec.rem <= 0 and not rec.stopped then
						rec.stopped = true
						smoke_areas[su] = nil

						-- 确保立刻停止区域遮挡并隐藏单位可见性（触发 on_field_stop）
						pcall(Unit.set_unit_visibility, su, false)

						if EntityAux.has_component(su, "spawn_area_effect") then
							local mst = EntityAux.has_component_master and EntityAux.has_component_master(su, "spawn_area_effect") and EntityAux.state_master(su, "spawn_area_effect") or nil

							if type(mst) == "table" then
								mst.time_until_end = math.min(tonumber(mst.time_until_end) or 0, -0.01)
								mst.field_active = false
							end

							local sst = EntityAux.state(su, "spawn_area_effect")

							if type(sst) == "table" then
								sst.time_until_end = math.min(tonumber(sst.time_until_end) or 0, -0.01)
								sst.field_active = false
							end
						else
							pcall(Unit.flow_event, su, "on_field_stop")
						end
					elseif rec.rem <= -0.6 then
						grenade_smoke_ttl[su] = nil
						smoke_areas[su] = nil

						if sp and type(sp.despawn_entity) == "function" and EntityAux.owned(su) then
							pcall(sp.despawn_entity, sp, su)
						end
					end
				end
			end
		end

		-- 清理已失效烟雾
		for su in pairs(smoke_areas) do
			if not Unit.alive(su) or not is_smoke_area_active(su) then
				smoke_areas[su] = nil
			end
		end

		-- 从 entity_manager 扫描当前场上所有活跃的 gameobject_smoke_area
		local em = type(state) == "table" and state.entity_manager
		local groups = type(em) == "table" and em.component_name_to_contexts

		if type(groups) ~= "table" then
			return
		end

		for _, cname in ipairs({ "spawn_area_effect", "ttl", "field", "area_effect", "status_area" }) do
			local grp = groups[cname]

			if type(grp) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					for u in pairs(grp[side] or {}) do
						if Unit.alive(u) and not smoke_areas[u] and unit_path_of(u):find("smoke_area") and is_smoke_area_active(u) then
							get_smoke_radius(u)
						end
					end
				end
			end
		end
	end

	local function is_unit_in_smoke(unit)
		if not unit or not Unit.alive(unit) then
			return false
		end

		if next(smoke_areas) == nil then
			return false
		end

		local okp, pos = pcall(Unit.world_position, unit, 0)

		if not okp or not pos then
			return false
		end

		for su, rad in pairs(smoke_areas) do
			if Unit.alive(su) and is_smoke_area_active(su) then
				local oks, spos = pcall(Unit.world_position, su, 0)

				if oks and spos then
					local dx = pos.x - spos.x
					local dy = pos.y - spos.y

					if dx * dx + dy * dy <= rad * rad then
						return true
					end
				end
			else
				smoke_areas[su] = nil
			end
		end

		return false
	end

	local function has_any_mysterious_stealthed()
		local bp = rawget(_G, "BetterPerks")

		if type(bp) ~= "table" or type(bp.mysterious) ~= "table" then
			return false
		end

		for u, rec in pairs(bp.mysterious) do
			if u and Unit.alive(u) and type(rec) == "table" and rec.stealthed == true then
				return true
			end
		end

		return false
	end

	local function is_unit_stealthed(unit)
		if is_unit_in_smoke(unit) then
			return true
		end

		local bp = rawget(_G, "BetterPerks")

		if type(bp) == "table" and type(bp.is_unit_mysterious_stealthed) == "function"
				and bp.is_unit_mysterious_stealthed(unit) then
			return true
		end

		return false
	end

	local function hook_smoke_stealth()
		-- 在 ExplosiveComponent.update_masters 即将引爆手持烟雾雷时抢先记录坐标（update_masters 早于 update_slaves 的 do_explosion 执行）
		local expc = rawget(_G, "ExplosiveComponent")

		if type(expc) == "table" and type(expc.update_masters) == "function" and not rawget(expc, "_hb_bg_smoke_exp") then
			local orig_exp_um = expc.update_masters

			expc.update_masters = function(self, entities, dt, ...)
				if active() and type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state

						if type(st) == "table" and st.armed and not st.has_exploded
								and type(st.explosive_info) == "table"
								and st.explosive_info.on_explode_unit_path == "gameobjects/gameobject_smoke_area"
								and Unit.alive(u) and unit_path_of(u):find("grenade_smoke") then
							local will_explode = false

							if st.detonation_timer and (st.detonation_timer - (tonumber(dt) or 0)) < 0 then
								will_explode = true
							elseif (st.explosive_info.explode_on_impact or st.explosive_info.sweep_info) and st.has_collided then
								will_explode = true
							end

							if will_explode then
								local okp, p = pcall(Unit.world_position, u, 0)

								if okp and p then
									mark_grenade_smoke_explosion(p)
								end
							end
						end
					end
				end

				return orig_exp_um(self, entities, dt, ...)
			end
			expc._hb_bg_smoke_exp = true
		end

		-- 客机端同步记录手持烟雾雷引爆坐标（使客机也能准确区分手持烟雾雷与 12 秒烟雾炮击）
		if type(expc) == "table" and type(expc.update_slaves) == "function" and not rawget(expc, "_hb_bg_smoke_exps") then
			local orig_exp_us = expc.update_slaves

			expc.update_slaves = function(self, entities, dt, ...)
				if active() and type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state

						if type(st) == "table" and st.armed and not st.has_exploded
								and type(st.explosive_info) == "table"
								and st.explosive_info.on_explode_unit_path == "gameobjects/gameobject_smoke_area"
								and Unit.alive(u) and unit_path_of(u):find("grenade_smoke") then
							local will_explode = false

							if st.vfx_timer and (st.vfx_timer - (tonumber(dt) or 0)) < 0 then
								will_explode = true
							elseif (st.explosive_info.explode_on_impact or st.explosive_info.sweep_info) and st.has_collided then
								will_explode = true
							end

							if will_explode then
								local okp, p = pcall(Unit.world_position, u, 0)

								if okp and p then
									mark_grenade_smoke_explosion(p)
								end
							end
						end
					end
				end

				return orig_exp_us(self, entities, dt, ...)
			end
			expc._hb_bg_smoke_exps = true
		end

		-- 彻底根治手持烟雾雷 14 秒视觉残留：
		-- gameobject_smoke_area.unit 的 on_field_start 事件通过 C++ 内置 Flow 节点 0x0b 发射 14s 独立粒子（fef263ddb1c8a8a3），
		-- 不经过 FlowCallbacks 且 on_field_stop 仅删碰撞盒 c_triggerbox 不停粒子。
		-- 仅对手持烟雾雷生成的 gameobject_smoke_area 跳过 on_field_start（保留原版物理球体），
		-- 视觉完全由已接管 pid 的 wep_handgrenade_smoke 呈现并在 3s 时同步销毁；烟雾炮击不受影响保持 12~14s。
		local saec = rawget(_G, "SpawnAreaEffectComponent")

		if type(saec) == "table" and not rawget(saec, "_hb_bg_smoke_sae") then
			if type(saec.setup_slave) == "function" then
				local orig_ss = saec.setup_slave

				saec.setup_slave = function(self, unit, ctx, data, ...)
					local res = { orig_ss(self, unit, ctx, data, ...) }

					if active() and unit and Unit.alive(unit) and not grenade_smoke_ttl[unit]
							and unit_path_of(unit):find("smoke_area") then
						pcall(function()
							local pos = nil
							local st = type(ctx) == "table" and ctx.state

							if type(st) == "table" and type(st.position) == "table" then
								pos = Vector3Aux.unbox(st.position)
							else
								pos = Unit.world_position(unit, 0)
							end

							if is_near_recent_grenade_smoke(pos) then
								apply_grenade_smoke_duration(unit)
							end
						end)
					end

					return unpack(res)
				end
			end

			if type(saec.update_slaves) == "function" then
				local orig_sus = saec.update_slaves

				saec.update_slaves = function(self, entities, dt, ...)
					if active() and type(entities) == "table" then
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table"
									and st.field_active and not st.field_was_active
									and unit_path_of(u):find("smoke_area") then
								if not grenade_smoke_ttl[u] then
									pcall(function()
										local pos = (type(st.position) == "table" and Vector3Aux.unbox(st.position)) or Unit.world_position(u, 0)

										if is_near_recent_grenade_smoke(pos) then
											apply_grenade_smoke_duration(u)
										end
									end)
								end

								if grenade_smoke_ttl[u] then
									-- 提前置 field_was_active = true，令原版 update_slaves 跳过 Unit.flow_event(u, "on_field_start")
									st.field_was_active = true

									local fi = st.field_info
									local ei = st.explosive_info

									if type(fi) == "table" and type(ei) == "table" and st.physics_world
											and (fi.actor_template or fi.shape_template or fi.material) and not st.physics_actor then
										pcall(function()
											st.physics_actor = PhysicsWorld.spawn_sphere(
												st.physics_world,
												Vector3Aux.unbox(st.position),
												ei.blast_radius,
												fi.actor_template or "default",
												fi.shape_template or "default",
												fi.material or "default"
											)
										end)
									end
								end
							end
						end
					end

					return orig_sus(self, entities, dt, ...)
				end
			end

			saec._hb_bg_smoke_sae = true
		end

		-- 拦截手持烟雾雷 on_explode 触发的 particle_effect_world_aligned，记录粒子句柄以便 3 秒到期同步销毁视觉烟雾（不影响烟雾炮击）
		local fc = rawget(_G, "FlowCallbacks")

		if type(fc) == "table" and type(fc.particle_effect_world_aligned) == "function" and not rawget(fc, "_hb_bg_smoke_vfx") then
			local orig_pe = fc.particle_effect_world_aligned

			fc.particle_effect_world_aligned = function(arg, ...)
				if (active() or replay_visual_active()) and type(arg) == "table"
						and arg.effect == "effects/generated/wep_handgrenade_smoke"
						and arg.unit and Unit.alive(arg.unit)
						and unit_path_of(arg.unit):find("grenade_smoke") then
					local ok, handled = pcall(function()
						local wp = fc.world_proxy or (fc.current_state and fc.current_state.world_proxy)
						local world = wp and type(wp.get_world) == "function" and wp:get_world() or nil

						if not world then
							return false
						end

						local node = arg.node ~= nil and Unit.node(arg.unit, arg.node) or 0
						local pos = Unit.world_position(arg.unit, node)
						local rot = Unit.world_rotation(arg.unit, node)
						local fwd = Quaternion.forward(rot)

						fwd.z = 0

						local nfwd = Vector3.normalize(fwd)

						if Vector3.length_xy_squared(nfwd) > 0 then
							rot = Quaternion.look(nfwd)
						else
							rot = Quaternion.look(Vector3.forward())
						end

						local pids = {}
						local pid_burst = World.create_particles(world, arg.effect, pos, rot)

						if pid_burst then
							pids[#pids + 1] = pid_burst
						end

						-- 叠加 1 次 3 秒持续浓烟云团（与原版烟雾区同源，仅缩短寿命为 3s，彻底避免重复引爆）
						local app = rawget(_G, "Application")
						local can_cloud = (type(app) == "table" and type(app.can_get) == "function"
							and select(2, pcall(app.can_get, "particles", GRENADE_SMOKE_CLOUD_EFFECT)) == true)
						if can_cloud then
							local ok_c, pid_cloud = pcall(World.create_particles, world, GRENADE_SMOKE_CLOUD_EFFECT, pos, rot)
							if ok_c and pid_cloud then
								pids[#pids + 1] = pid_cloud
							end
						end

						if #pids > 0 then
							grenade_smoke_vfx[#grenade_smoke_vfx + 1] = {
								world = world,
								pids = pids,
								elapsed = 0,
								active_end = 0.1 + GRENADE_SMOKE_DUR,
								cleanup_end = 0.1 + GRENADE_SMOKE_DUR + GRENADE_SMOKE_FADE_TAIL,
								stopped = false,
							}
						end

						return true
					end)

					if ok and handled then
						return
					end
				end

				return orig_pe(arg, ...)
			end
			fc._hb_bg_smoke_vfx = true
		end

		-- 监听生成烟雾区域单位（若是手持烟雾手雷生成，则压到 3 秒并在失效时同步清理视觉与区域）
		local st = game_state()
		local sp = st and st.entity_spawner

		if type(sp) == "table" and type(sp.spawn_entity) == "function" and not rawget(sp, "_hb_bg_smoke_sp") then
			local orig_sp = sp.spawn_entity

			sp.spawn_entity = function(self, unit_path, pos, rot, data, ...)
				local u = orig_sp(self, unit_path, pos, rot, data, ...)

				if active() and u and type(unit_path) == "string" and unit_path:find("smoke_area") then
					get_smoke_radius(u)

					local check_pos = pos

					if not check_pos and Unit.alive(u) then
						local okp, upos = pcall(Unit.world_position, u, 0)

						if okp then
							check_pos = upos
						end
					end

					if consume_recent_grenade_smoke(check_pos) then
						apply_grenade_smoke_duration(u)
					end
				end

				return u
			end
			sp._hb_bg_smoke_sp = true
		end

		-- Hook EnemyComponent.update_target：烟雾内或「我很神秘」隐身中的玩家/载具在索敌阶段不可见并清仇恨
		local ec = rawget(_G, "EnemyComponent")

		if type(ec) == "table" and type(ec.update_target) == "function" and not rawget(ec, "_hb_bg_smoke_ai") then
			local orig_ut = ec.update_target
			local masked = {}

			ec.update_target = function(self, enemy_unit, enemy_ctx, ...)
				if not active() or (next(smoke_areas) == nil and not has_any_mysterious_stealthed()) then
					return orig_ut(self, enemy_unit, enemy_ctx, ...)
				end

				local n_masked = 0
				local em = self and self.entity_manager

				if type(em) == "table" and type(em.get_slave_entities) == "function" then
					local targets = em:get_slave_entities("enemy_target")

					if type(targets) == "table" then
						for tunit, tctx in pairs(targets) do
							if Unit.alive(tunit) and type(tctx) == "table" and type(tctx.state) == "table"
									and tctx.state.targetable and is_unit_stealthed(tunit) then
								n_masked = n_masked + 1
								masked[n_masked] = tctx.state
								tctx.state.targetable = false
							end
						end
					end
				end

				orig_ut(self, enemy_unit, enemy_ctx, ...)

				for i = 1, n_masked do
					masked[i].targetable = true
					masked[i] = nil
				end

				-- 额外保护：若 closest_player_unit 或残留 target_unit 处于隐身中，彻底清空并重置视线
				local est = type(enemy_ctx) == "table" and enemy_ctx.state

				if type(est) == "table" then
					if est.target_unit and is_unit_stealthed(est.target_unit) then
						est.target_unit = nil
						est.target_mover_state = nil
					end

					if est.closest_target_unit and is_unit_stealthed(est.closest_target_unit) then
						est.closest_target_unit = nil
						est.target_closest_mover_state = nil
						est.can_see_closest_target = false
					end

					if est.closest_player_unit and is_unit_stealthed(est.closest_player_unit) then
						est.closest_player_unit = nil
					end
				end
			end
			ec._hb_bg_smoke_ai = true
		end

		-- Hook EnemyUtility.check_alert：巡逻队看不到烟雾内或「我很神秘」隐身中的目标，不拉警报
		local eu = rawget(_G, "EnemyUtility")

		if type(eu) == "table" and type(eu.check_alert) == "function" and not rawget(eu, "_hb_bg_smoke_alert") then
			local orig_ca = eu.check_alert

			eu.check_alert = function(enemy_state, patrol_range, use_raycast, ...)
				if active() and type(enemy_state) == "table" and enemy_state.closest_target_unit
						and is_unit_stealthed(enemy_state.closest_target_unit) then
					enemy_state.can_see_closest_target = false

					return false
				end

				return orig_ca(enemy_state, patrol_range, use_raycast, ...)
			end
			eu._hb_bg_smoke_alert = true
		end
	end

	-- 4) HealthComponent.command_master Hook（正确 5 参数签名：self, unit, ctx, command_name, data）
	--    - 长柄镰：出伤速度随热量线性增伤 1.15x -> 1.85x（1.15 + 0.7 * heat，不改穿甲阈值）
	--    - 激光大炮：出伤速度 +25%（delta_time × 1.25，不改穿甲阈值）
	--    - 电弧发射器：可对拿盾军团士兵（cyborg_soldier_shield）直接造成伤害 + 附带小眩晕
	--    - 建构：附带小眩晕（兜底）
	local function hook_damage_and_status()
		local hc = rawget(_G, "HealthComponent")

		if type(hc) ~= "table" or type(hc.command_master) ~= "function" or rawget(hc, "_hb_bg_hit") then
			return
		end

		local orig = hc.command_master

		hc.command_master = function(self, unit, ctx, command_name, data, ...)
			if active() and command_name == "do_damage" and type(data) == "table" and unit and Unit.alive(unit) then
				local atk = data.attacker_unit or data.weapon_unit
				local up = (atk and Unit.alive(atk)) and unit_path_of(atk) or ""

				-- A) 长柄镰：随热量线性增伤 1.15x -> 1.85x（0% 热量 316/633 DPS -> 100% 满热 509/1018 DPS，与短刀/镰刀形成梯度分工）
				--    激光大炮：出伤速度 +25%（delta_time x 1.25）
				if up:find("wep_laserrifle_01") then
					data = shallow_copy(data)

					local heat = 0

					if atk and Unit.alive(atk) and EntityAux.has_component(atk, "beamweapon") then
						local bst = EntityAux.state_master(atk, "beamweapon") or EntityAux.state(atk, "beamweapon")

						if type(bst) == "table" and type(bst.heat) == "number" then
							heat = math.max(0, math.min(1, bst.heat))
						end
					end

					local mult = 1.15 + 0.7 * heat

					if type(data.delta_time) == "number" and data.delta_time > 0 then
						data.delta_time = data.delta_time * mult
					elseif type(data.power) == "number" then
						data.power = data.power * mult
					end
				elseif up:find("wep_lasercannon_01") then
					data = shallow_copy(data)

					if type(data.delta_time) == "number" and data.delta_time > 0 then
						data.delta_time = data.delta_time * 1.25
					elseif type(data.power) == "number" then
						data.power = data.power * 1.25
					end
				end

				-- B) 电弧发射器 / 电弧霰弹枪：打拿盾军团士兵时绕过正面盾牌判定（angle_hit = math.pi 避开正面 140° 盾区）
				if up:find("wep_arcrifle_01") or up:find("wep_arcshotgun_01") then
					local tp = unit_path_of(unit)

					if tp:find("cyborg_soldier_shield") then
						data = shallow_copy(data)
						data.angle_hit = math.pi
					end
				end

				local res = { orig(self, unit, ctx, command_name, data, ...) }

				-- C) 命中附加状态兜底（仅对敌军单位；激光大炮不再附带火焰附伤）
				if Unit.alive(unit) and EntityAux.has_component(unit, "enemy") then
					if up:find("wep_arcrifle_01") or up:find("wep_bolt_action_01") then
						add_status_safe(unit, "bullet_stun", atk, data.owner_unit)
					end
				end

				return unpack(res)
			end

			return orig(self, unit, ctx, command_name, data, ...)
		end
		hc._hb_bg_hit = true
	end

	-- 5) ExplosionManager.do_explosion Hook（正确 7 参数签名：self, src_unit, pos_box, expl_info, attacker_unit, owner_unit, col_filter）
	--    - 大锤精准火炮（gameobject_precision_artillery）：外围伤害 650 -> 2000
	--    - EAT-17 / 践踏者导弹 / 轨道激光炮：保底无视护甲
	local function hook_explosions()
		local em = rawget(_G, "ExplosionManager")

		if type(em) ~= "table" or type(em.do_explosion) ~= "function" or rawget(em, "_hb_bg_exp") then
			return
		end

		local orig = em.do_explosion

		em.do_explosion = function(self, src_unit, pos_box, expl_info, attacker_unit, owner_unit, col_filter, ...)
			if active() and type(expl_info) == "table" then
				local p1 = (src_unit and Unit.alive(src_unit)) and unit_path_of(src_unit) or ""
				local p2 = (attacker_unit and Unit.alive(attacker_unit)) and unit_path_of(attacker_unit) or ""
				local combined = p1 .. "|" .. p2

				if combined:find("precision_artillery") then
					local cm_dm = type(expl_info._hb_cmod_dmg_mult) == "number" and expl_info._hb_cmod_dmg_mult or 1.0

					expl_info = shallow_copy(expl_info)
					expl_info.blast_power = 2000 * cm_dm
				elseif combined:find("wep_law_01") or combined:find("homing_missile_mech") or combined:find("homing_missile_anti_tank") or combined:find("orbital_strike") then
					expl_info = shallow_copy(expl_info)
					expl_info.ignore_armor = true
				end
			end

			return orig(self, src_unit, pos_box, expl_info, attacker_unit, owner_unit, col_filter, ...)
		end
		em._hb_bg_exp = true
	end

	-- 6) 电弧霰弹枪免蓄力瞬发 + 1s 攻击后摇：
	--    范围按 60% 蓄力结算（扇区 44°、未升射程 5.6m / 满升 7.4m），伤害按 75% 蓄力结算（305），按住不动每 1s 开火一次，绝不进入蓄力
	local function hook_arcshotgun_instant()
		local ac = rawget(_G, "ArcweaponComponent")

		if type(ac) ~= "table" or rawget(ac, "_hb_bg_arcsg") then
			return
		end

		if type(ac.command_master) == "function" then
			local orig_cm = ac.command_master

			ac.command_master = function(self, unit, ctx, command_name, data, ...)
				if active() and unit and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table"
						and ctx.state.type == "arcshotgun" then
					local st = ctx.state

					if command_name == "firing_single" or (command_name == "firing_auto" and data == true) then
						-- 仅在 1s 后摇结束且未排队开火时触发 60% 蓄力范围瞬发（伤害由 min/max_power 锁定在 75% 蓄力 = 305）
						if (tonumber(st.fire_timer) or 0) <= 0 and not st.was_charging then
							st.round_delay = 1.0
							st.heat = 0.6
							st._hb_instant_heat = 0.6
							st.was_charging = true
							st.charging = false
							pcall(Unit.flow_event, unit, "fire_start")
						else
							st.charging = false
						end

						return
					elseif command_name == "firing_auto" and data == false then
						st.charging = false

						return
					end
				end

				return orig_cm(self, unit, ctx, command_name, data, ...)
			end
		end

		if type(ac.update_masters) == "function" then
			local orig_um = ac.update_masters

			ac.update_masters = function(self, entities, dt, ...)
				if active() and type(entities) == "table" then
					local d = tonumber(dt) or 0

					for _, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state

						if type(st) == "table" and type(st._hb_instant_heat) == "number" then
							-- 抵消原版 update_masters 扣减的一帧 heat_dissipation，确保精确按 60% 蓄力结算范围与扇区
							st.heat = st._hb_instant_heat + (tonumber(st.heat_dissipation_per_second) or 0) * d
							st._hb_instant_heat = nil
						end
					end
				end

				return orig_um(self, entities, dt, ...)
			end
		end

		-- 对已出生的电弧霰弹枪实时同步 75% 蓄力伤害（并支持关模式即时恢复原版 20~400）
		if type(ac.command_slave) == "function" then
			local orig_cs = ac.command_slave

			ac.command_slave = function(self, unit, ctx, command_name, data, ...)
				local st = type(ctx) == "table" and ctx.state

				if command_name == "shotgun_blast" and type(st) == "table" and st.type == "arcshotgun" then
					if type(st._hb_orig_min_power) ~= "number" and type(st.min_power) == "number" and type(st.max_power) == "number" then
						-- 若表覆盖已提前把 min/max 设为 305，则以原版 20~400 兜底保存；否则直接保存原始值
						if st.min_power == st.max_power and math.abs(st.min_power - 305) < 0.01 then
							st._hb_orig_min_power = 20
							st._hb_orig_max_power = 400
						else
							st._hb_orig_min_power = st.min_power
							st._hb_orig_max_power = st.max_power
						end
					end

					if type(st._hb_orig_min_power) == "number" and type(st._hb_orig_max_power) == "number" then
						if active() then
							local p75 = st._hb_orig_min_power + (st._hb_orig_max_power - st._hb_orig_min_power) * 0.75

							st.min_power = p75
							st.max_power = p75
						else
							st.min_power = st._hb_orig_min_power
							st.max_power = st._hb_orig_max_power
						end
					end
				end

				return orig_cs(self, unit, ctx, command_name, data, ...)
			end
		end

		ac._hb_bg_arcsg = true
	end

	-- 7) 运行时同步 SH-32 定向动能护盾 damage_zones（同时同步 state_master 与 state 两侧，已出生/新出生角色即时生效 & 关模式即时还原）
	local dz_saved = setmetatable({}, { __mode = "k" }) -- dz_tbl -> { min, max }

	local function sync_dz_list(hst, on)
		if type(hst) ~= "table" or type(hst.damage_zones) ~= "table" then
			return
		end

		for _, dz in ipairs(hst.damage_zones) do
			if type(dz) == "table" and dz.event == "damage_projected_shield" then
				local rec = dz_saved[dz]

				if not rec then
					rec = { min = dz.armor_min, max = dz.armor_max }
					dz_saved[dz] = rec
				end

				if on then
					if type(rec.min) == "number" then
						dz.armor_min = rec.min * 1.25
					end

					if type(rec.max) == "number" then
						dz.armor_max = rec.max * 1.25
					end
				else
					dz.armor_min = rec.min
					dz.armor_max = rec.max
				end
			end
		end
	end

	local function _bg_avatar_inner(go)
		return go and go:exists() and go:has("avatar_unit") and go:get("avatar_unit")
	end

	local function sync_sh32_damage_zones(state, on)
		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = false, nil
			if go then
				ok, unit = pcall(_bg_avatar_inner, go)
			end

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "health") then
				local mst = EntityAux.has_component_master and EntityAux.has_component_master(unit, "health")
					and EntityAux.state_master(unit, "health") or nil
				local sst = EntityAux.state(unit, "health")

				if mst then
					sync_dz_list(mst, on)
				end

				if sst and sst ~= mst then
					sync_dz_list(sst, on)
				end
			end
		end
	end

	-- 8) 特斯拉电塔范围圈原版蓝圈粒子驱动（与 68e5a323f59aa64c.patch_N 配套）
	local tesla_ring_cd = setmetatable({}, { __mode = "k" })

	-- 和 better_icons.py 的 TESLA_RING_VARIANTS 一致（相对原版 8 米的倍数）
	local TESLA_RING_BASE = 8
	local TESLA_RING_SIZES = {
		{ 0.75, "effects/hb_tesla_ring_075x" },
		{ 0.9375, "effects/hb_tesla_ring_094x" },
		{ 1.0, "effects/hb_tesla_ring_1x" },
		{ 1.25, "effects/hb_tesla_ring_125x" },
		{ 1.5625, "effects/hb_tesla_ring_156x" },
	}

	local function tesla_ring_effect_for(r)
		local want = (tonumber(r) or TESLA_RING_BASE) / TESLA_RING_BASE
		local best, best_d = "effects/hb_tesla_ring_1x", math.huge
		for _, s in ipairs(TESLA_RING_SIZES) do
			local d = math.abs(s[1] - want)
			if d < best_d then best, best_d = s[2], d end
		end
		return best
	end

	local TESLA_RING_SIDES = { "slave", "master" }

	local function update_tesla_range_rings(state, dt, gear_on)
		local em = state and state.entity_manager
		local tg = em and em.component_name_to_contexts and em.component_name_to_contexts.tesla
		if type(tg) ~= "table" then
			return
		end
		if (type(tg.slave) ~= "table" or next(tg.slave) == nil)
				and (type(tg.master) ~= "table" or next(tg.master) == nil) then
			return
		end
		local wp = state and state.world_proxy
		local world = wp and type(wp.get_world) == "function" and wp:get_world() or nil

		if not world then
			return
		end

		local seen_units = {}

		for si = 1, 2 do
			local smap = tg[TESLA_RING_SIDES[si]]

			if type(smap) == "table" then
				for unit, ctx in pairs(smap) do
					if unit and not seen_units[unit] and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table" then
						seen_units[unit] = true

						local tst = ctx.state
						local ti = tst.tesla_info
						local r = type(ti) == "table" and tonumber(ti.range) or 8
						local dead = tst.was_dead or (tst.health_state and tst.health_state.is_dead)
						local ready = (tonumber(tst.start_invul_timer) or 0) <= 1.2
						local ok_isa, is_friendly = pcall(Unit.is_a, unit, "gameobjects/gameobject_hellpod_tesla_01")
						local matched = (ok_isa and is_friendly == true) or unit_path_of(unit):find("gameobject_hellpod_tesla_01") ~= nil

						if not dead and ready and matched then
							local left = (tesla_ring_cd[unit] or 0) - dt

							if left <= 0 then
								tesla_ring_cd[unit] = 0.50

								-- 按电塔当前射程（含更好的战略配备 ×1.25、阵地核心 ×1.25 / ×0.75）挑最接近的一档圈
								local eff = tesla_ring_effect_for(r)
								local okp, pos = pcall(Unit.world_position, unit, 0)

								if okp and pos then
									pcall(World.create_particles, world, eff, pos)
								end
							else
								tesla_ring_cd[unit] = left
							end
						end
					end
				end
			end
		end
	end

	-- 9) 外层空间轨道激光炮：
	--    - 可锁定虫族重巢 / 生化防空炮 / 光能信标（objective_destroy_object），与敌军按距离混排
	--    - 修复原版 HomingComponent 纯径向加速（v²/a = 6m 轨道半径）且受防空炮/坦克模型高度 Z 偏移干扰，
	--      导致激光绕着防空炮或坦克转圈而不直接命中的问题：改为平面直追 + 切向阻尼 + 贴近制动直击目标中心
	local function hook_orbital_strike_objectives()
		local hc = rawget(_G, "HomingComponent")

		if type(hc) ~= "table" or type(hc.setup_master) ~= "function" then
			return
		end

		if not rawget(hc, "_hb_bg_orbital_obj") then
			local orig_sm = hc.setup_master

			hc.setup_master = function(self, unit, ctx, data, ...)
				local res = { orig_sm(self, unit, ctx, data, ...) }

				if (active() or ctl_on("k13_orbital_hunt_on")) and unit and Unit.alive(unit) and unit_path_of(unit):find("orbital_strike")
						and type(ctx) == "table" and type(ctx.state) == "table"
						and type(ctx.state.nearby_targets_callback) == "function" then
					local st = ctx.state
					local orig_cb = st.nearby_targets_callback

					st.nearby_targets_callback = function(actors)
						orig_cb(actors)

						if not (active() or ctl_on("k13_orbital_hunt_on")) or not Unit.alive(unit) then
							return
						end

						pcall(function()
							local hi = st.homing_info
							local radius = (type(hi) == "table" and tonumber(hi.check_for_targets_radius)) or 15
							local r2 = radius * radius
							local lpos = st.position and Vector3Aux.unbox(st.position) or Unit.world_position(unit, 0)
							local best_u = nil
							local best_d2 = math.huge

							local function consider(u)
								if not u or not Unit.alive(u) or not EntityAux.has_component(u, "health") then
									return
								end

								local hst = EntityAux.state(u, "health")

								if type(hst) ~= "table" or hst.is_dead then
									return
								end

								local okp, upos = pcall(Unit.world_position, u, 0)

								if not okp or not upos then
									return
								end

								local dx = upos.x - lpos.x
								local dy = upos.y - lpos.y
								local d2 = dx * dx + dy * dy

								if d2 <= r2 and d2 < best_d2 then
									best_d2 = d2
									best_u = u
								end
							end

							-- 1) 原版已筛出的有效敌军（保留隐身/闪避/untargetable_units 过滤）
							if type(st.nearby_targets) == "table" then
								for _, eu in ipairs(st.nearby_targets) do
									consider(eu)
								end
							end

							-- 2) 射程内所有未摧毁的 objective_destroy_object（虫族重巢 / 生化防空炮 / 光能信标），按距离混排
							local gs = game_state()
							local em = gs and gs.entity_manager
							local grp = em and em.component_name_to_contexts and em.component_name_to_contexts.objective_destroy_object

							if type(grp) == "table" then
								for _, side in ipairs({ "master", "slave" }) do
									local tbl = grp[side]

									if type(tbl) == "table" then
										for ou, octx in pairs(tbl) do
											local ost = type(octx) == "table" and octx.state

											if type(ost) == "table" and ost.mission_state == "pending" then
												consider(ou)
											end
										end
									end
								end
							end

							if best_u then
								st.target_unit = best_u
								st.target_unit_health_state = EntityAux.state(best_u, "health")
								st.has_target = true
								st.dirty = true
							end
						end)
					end
				end

				return unpack(res)
			end

			hc._hb_bg_orbital_obj = true
		end

		if type(hc.update_masters) == "function" and not rawget(hc, "_hb_bg_orbital_steer") then
			local orig_um = hc.update_masters

			hc.update_masters = function(self, entities, dt, ...)
				local pre = nil

				if (active() or ctl_on("k13_orbital_hunt_on")) and type(entities) == "table" and type(dt) == "number" and dt > 0 then
					for u, ctx in pairs(entities) do
						if u and Unit.alive(u) and unit_path_of(u):find("orbital_strike")
								and type(ctx) == "table" and type(ctx.state) == "table" then
							local st = ctx.state

							if not st.has_exploded and st.target_unit and type(st.position) == "table" and type(st.velocity) == "table" then
								pre = pre or {}
								pre[u] = {
									x = tonumber(st.position.x) or 0,
									y = tonumber(st.position.y) or 0,
									vx = tonumber(st.velocity.x) or 0,
									vy = tonumber(st.velocity.y) or 0,
								}
							end
						end
					end
				end

				local res = { orig_um(self, entities, dt, ...) }

				if pre and (active() or ctl_on("k13_orbital_hunt_on")) then
					for u, old in pairs(pre) do
						local ctx = entities[u]
						local st = type(ctx) == "table" and ctx.state or nil

						if st and Unit.alive(u) and not st.has_exploded and st.target_unit then
							local tu = st.target_unit
							local hst = st.target_unit_health_state
							local obj_done = false

							if Unit.alive(tu) and EntityAux.has_component(tu, "objective_destroy_object") then
								local ost = EntityAux.state(tu, "objective_destroy_object")

								if type(ost) == "table" and ost.mission_state and ost.mission_state ~= "pending" then
									obj_done = true
								end
							end

							if obj_done or not Unit.alive(tu) or (type(hst) == "table" and hst.is_dead) then
								st.has_target = false
								st.target_unit = nil
								st.target_unit_health_state = nil
								st.dirty = true
							else
								pcall(function()
									local tpos = Unit.world_position(tu, 0)
									local dx = tpos.x - old.x
									local dy = tpos.y - old.y
									local dist = math.sqrt(dx * dx + dy * dy)
									local hi = st.homing_info
									local max_v = (type(hi) == "table" and tonumber(hi.max_velocity)) or 6
									local nx, ny, nvx, nvy

									local hx, hy = 1, 0

									if dist > 1e-4 then
										hx, hy = dx / dist, dy / dist
									else
										local ospd = math.sqrt(old.vx * old.vx + old.vy * old.vy)

										if ospd > 1e-4 then
											hx, hy = old.vx / ospd, old.vy / ospd
										end
									end

									-- 2026-12-06 防闪退：严禁把位置贴成与 tpos 水平完全重合或将水平速度清为 (0,0)，
									-- 否则下一帧原版 HomingComponent.update_masters 会对零向量调 Quaternion.look(0,0,0) 触发引擎 C++ 崩溃。
									if dist <= 0.05 then
										nx = tpos.x - hx * 0.03
										ny = tpos.y - hy * 0.03
										nvx = hx * 0.02
										nvy = hy * 0.02
									else
										local ux = dx / dist
										local uy = dy / dist
										local brake_t = math.max(dt, 0.12)
										local des_spd = math.min(max_v, dist / brake_t)
										local dvx = ux * des_spd
										local dvy = uy * des_spd
										local alpha = math.min(1, dt * 16)

										nvx = old.vx + (dvx - old.vx) * alpha
										nvy = old.vy + (dvy - old.vy) * alpha

										local spd = math.sqrt(nvx * nvx + nvy * nvy)

										if spd > max_v and spd > 1e-6 then
											nvx = nvx / spd * max_v
											nvy = nvy / spd * max_v
										end

										nx = old.x + nvx * dt
										ny = old.y + nvy * dt

										-- 防单帧冲过目标中心导致来回摆动（同样保留 3cm 偏移与微速防零向量崩溃）
										if nvx * (tpos.x - nx) + nvy * (tpos.y - ny) < 0 then
											nx = tpos.x - ux * 0.03
											ny = tpos.y - uy * 0.03
											nvx = ux * 0.02
											nvy = uy * 0.02
										end
									end

									-- 接近目标时贴齐目标地面高度，避免防空炮/坦克高大炮塔把地面射线顶高导致爆炸球打偏
									local nz = (dist < 2.5) and tpos.z or (tonumber(st.position and st.position.z) or tpos.z)

									st.position = Vector3Aux.box(st.position, Vector3(nx, ny, nz))
									st.velocity = Vector3Aux.box(st.velocity, Vector3(nvx, nvy, 0))

									st.rotation = QuaternionAux.box(st.rotation, Quaternion.normalize(Quaternion.look(Vector3(hx, hy, 0))))

									st.dirty = true
								end)
							end
						end
					end
				end

				return unpack(res)
			end

			hc._hb_bg_orbital_steer = true
		end
	end

	-- 10) 冲锋枪单手快拔：
	--     - 副武器为军刀时，手持冲锋枪按近战键无 CD 瞬切军刀并挥砍，动作结束自动无 CD 切回冲锋枪
	--     - 冲锋枪与任意副武器互切享受极速切枪（0.04s）
	do
		local FIRE_STATES = {
			CharacterStateFire = true,
			CharacterStateWalkFire = true,
			CharacterStateAimFire = true,
			CharacterStateAimWalkFire = true,
		}

		local NO_RETURN_STATES = {
			CharacterStateDead = true,
			CharacterStateSwitchWeapon = true,
			CharacterStateDownedIdle = true,
			CharacterStateDownedAim = true,
			CharacterStateDownedAimFire = true,
			CharacterStateDownedCrawl = true,
			CharacterStateDownedReload = true,
			CharacterStateDownedGetUp = true,
			CharacterStateDownedKnockedDown = true,
			CharacterStateDownedThrow = true,
			CharacterStateDownedStratagems = true,
			CharacterStateDownedStratagemsThrow = true,
			CharacterStateDownedMelee = true,
			CharacterStateDownedSwitchWeapon = true,
		}

		local quick_saber_return = setmetatable({}, { __mode = "k" }) -- char_unit -> { weapon = primary_u }
		local smg_fast_switch = setmetatable({}, { __mode = "k" }) -- char_unit -> true（标记冲锋枪<->副武器两段快切）

		function BG._clear_smg_quick_saber()
			for k in pairs(quick_saber_return) do
				quick_saber_return[k] = nil
			end

			for k in pairs(smg_fast_switch) do
				smg_fast_switch[k] = nil
			end
		end

		local function is_smg_unit(wunit)
			return wunit ~= nil and Unit.alive(wunit) and unit_path_of(wunit):find("wep_submachinegun_") ~= nil
		end

		local function is_saber_unit(wunit)
			return wunit ~= nil and Unit.alive(wunit) and unit_path_of(wunit):find("wep_saber") ~= nil
		end

		local function has_bayonet(wunit)
			if not wunit or not Unit.alive(wunit) then
				return false
			end

			if EntityAux.has_component(wunit, "melee") then
				local mst = EntityAux.state(wunit, "melee")

				if type(mst) == "table" and type(mst.melee_info) == "table" then
					if mst.melee_info.bayonet == true then
						return true
					end
				end
			end

			local ok, s = pcall(function()
				return LoadoutSettings.get_upgraded_settings(wunit)
			end)

			return ok and type(s) == "table" and type(s.melee_info) == "table" and s.melee_info.bayonet == true
		end

		-- 副武器装备太刀时，任意无刺刀武器（含主武器与战备支援武器）均可触发近战瞬切太刀挥砍
		local function can_quick_saber_from(wunit, inv)
			if not wunit or not Unit.alive(wunit) or type(inv) ~= "table" then
				return false
			end

			if wunit ~= inv.primary_weapon and wunit ~= inv.support_weapon then
				return false
			end

			if is_saber_unit(wunit) or has_bayonet(wunit) then
				return false
			end

			return true
		end

		local function is_char_alive_standing(unit, cst, inv)
			if not unit or not Unit.alive(unit) or type(cst) ~= "table" or type(inv) ~= "table" then
				return false
			end

			-- 注意：InventoryComponent.command_master 扔出战备球/手雷后只设 grenade_thrown=true，不清空 master 上的 held_grenade
			local holding_throwable = inv.held_grenade ~= nil and inv.grenade_thrown ~= true and Unit.alive(inv.held_grenade)

			if cst.is_seated or cst.current_seat_unit or holding_throwable then
				return false
			end

			if cst.current_carry_unit and Unit.alive(cst.current_carry_unit) then
				return false
			end

			local hst = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health") or nil

			if type(hst) == "table" and (hst.is_dead or hst.is_downed) then
				return false
			end

			return true
		end

		local function instant_equip_weapon(char_unit, inv, new_wep)
			if not char_unit or not Unit.alive(char_unit) or type(inv) ~= "table" or not new_wep or not Unit.alive(new_wep) then
				return false
			end

			local old_wep = inv.current_weapon

			if old_wep == new_wep then
				return true
			end

			if old_wep and Unit.alive(old_wep) then
				if EntityAux.has_interface(old_wep, "weapon") then
					pcall(EntityAux.queue_command_master_interface, old_wep, "weapon", "firing_auto", false)
				end

				if EntityAux.has_component(old_wep, "equipment") then
					pcall(EntityAux.queue_command_master, old_wep, "equipment", "holster")
				end
			end

			if EntityAux.has_component(new_wep, "equipment") then
				pcall(EntityAux.queue_command_master, new_wep, "equipment", "wielder", char_unit)
				pcall(EntityAux.queue_command_master, new_wep, "equipment", "wield")
			end

			if EntityAux.has_component(new_wep, "melee") then
				pcall(EntityAux.queue_command_slave, new_wep, "melee", "wielder", char_unit)
			end

			inv.current_weapon = new_wep
			inv.last_weapon = new_wep
			inv.switch_weapon_time = -1
			inv.dirty = true

			return true
		end

		local function restore_smg_after_saber(unit, cst, inv, next_state)
			local ret = quick_saber_return[unit]

			if not ret then
				return
			end

			quick_saber_return[unit] = nil

			local next_name = type(next_state) == "table" and next_state.name or nil

			if next_name and NO_RETURN_STATES[next_name] then
				return
			end

			if not is_char_alive_standing(unit, cst, inv) then
				return
			end

			if ret.weapon and Unit.alive(ret.weapon) and is_saber_unit(inv.current_weapon)
					and (ret.weapon == inv.primary_weapon or ret.weapon == inv.support_weapon) then
				local wieldable = true
				local ic = rawget(_G, "InventoryComponent")

				if type(ic) == "table" and type(ic.is_weapon_wieldable) == "function" then
					local ok_w, res_w = pcall(ic.is_weapon_wieldable, ret.weapon)

					if ok_w and res_w == false then
						wieldable = false
					end
				end

				if wieldable and instant_equip_weapon(unit, inv, ret.weapon) then
					cst.current_weapon = ret.weapon
				elseif not wieldable and inv.primary_weapon and Unit.alive(inv.primary_weapon)
						and instant_equip_weapon(unit, inv, inv.primary_weapon) then
					cst.current_weapon = inv.primary_weapon
				end
			end
		end

		function BG._hook_smg_quick_saber()
			-- A) Hook CharacterStateMelee.on_enter / on_exit：
			--    任意无刺刀主武器枪械在副武器携带太刀时，按近战键直接无 CD 瞬切太刀挥砍，
			--    近战结束退出时在 on_exit 自动无 CD 切回原主武器。
			local cs_melee = rawget(_G, "CharacterStateMelee")

			if type(cs_melee) == "table" and type(cs_melee.on_enter) == "function" and not rawget(cs_melee, "_hb_bg_smg_qsaber") then
				local orig_enter = cs_melee.on_enter
				local orig_exit = cs_melee.on_exit

				cs_melee.on_enter = function(unit, ctx, prev_state, params, comp)
					local cst = type(ctx) == "table" and ctx.state or nil
					local inv = (unit and Unit.alive(unit) and EntityAux.has_component(unit, "inventory"))
						and (EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")) or nil

					if active() and is_char_alive_standing(unit, cst, inv) then
						local primary = cst.current_weapon or inv.current_weapon
						local sidearm = inv.sidearm_weapon

						if can_quick_saber_from(primary, inv) and is_saber_unit(sidearm) and EntityAux.owned(sidearm) then
							if instant_equip_weapon(unit, inv, sidearm) then
								cst.current_weapon = sidearm
								quick_saber_return[unit] = { weapon = primary }
							end
						end
					end

					return orig_enter(unit, ctx, prev_state, params, comp)
				end

				if type(orig_exit) == "function" then
					cs_melee.on_exit = function(unit, ctx, next_state, comp)
						local res = { orig_exit(unit, ctx, next_state, comp) }
						local cst = type(ctx) == "table" and ctx.state or nil
						local inv = (unit and Unit.alive(unit) and EntityAux.has_component(unit, "inventory"))
							and (EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")) or nil

						restore_smg_after_saber(unit, cst, inv, next_state)

						return unpack(res)
					end
				end

				cs_melee._hb_bg_smg_qsaber = true
			end

			-- A2) Hook CharacterStateCarry.update（提箱子方案 A）：
			--     提箱子期间手持太刀按近战或开火键时，直接切入 CharacterStateMelee：
			--     自动走原版 Carry.on_exit 丢下箱子并恢复完整持刀姿态，正常播放太刀挥砍动画与伤害，零穿模/无模型异常。
			local cs_carry = rawget(_G, "CharacterStateCarry")

			if type(cs_carry) == "table" and type(cs_carry.update) == "function" and not rawget(cs_carry, "_hb_bg_carry_saber") then
				local orig_carry_update = cs_carry.update

				cs_carry.update = function(unit, ctx, dt, comp, ...)
					if active() and unit and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table" then
						local cst = ctx.state
						local hst = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health") or nil
						local alive_ok = not (type(hst) == "table" and (hst.is_dead or hst.is_downed))

						if alive_ok and Unit.alive(cst.current_carry_unit)
								and not cst.is_dropping and not cst.carry_is_map and not cst.carry_is_switching_weapon
								and is_saber_unit(cst.current_weapon)
								and type(cst.input) == "table" and (cst.input.melee == true or cst.input.fire == true) then
							local melee_st = rawget(_G, "CharacterStateMelee")
							local csm_t = rawget(_G, "CharacterStateMachine")

							if type(melee_st) == "table" and type(csm_t) == "table" and type(csm_t.change_state) == "function" then
								csm_t.change_state(unit, ctx, melee_st)

								return
							end
						end
					end

					return orig_carry_update(unit, ctx, dt, comp, ...)
				end
				cs_carry._hb_bg_carry_saber = true
			end

			-- B) Hook CharacterStateMachine.update：
			--    1. 冲锋枪与副武器互切极速切枪（收枪+掏枪两段均压缩，合计 ~0.04s）
			--    2. 开火态按近战键直接打断并进入 CharacterStateMelee（无刺刀主武器瞬切太刀）
			--    3. 开火态（含换弹结束帧）按切枪键直接打断进入 CharacterStateSwitchWeapon（不单独限制蓄力武器，保留搞笑彩蛋且保证不崩）
			--    4. 兜底清理异常退出近战态时的切回状态
			local csm = rawget(_G, "CharacterStateMachine")

			if type(csm) ~= "table" or type(csm.update) ~= "function" or rawget(csm, "_hb_bg_smg_qsaber") then
				return
			end

			local orig_update = csm.update

			csm.update = function(unit, ctx, dt, comp, ...)
				local on_now = active()
				if not on_now and not quick_saber_return[unit] then
					if smg_fast_switch[unit] ~= nil then
						smg_fast_switch[unit] = nil
					end
					return orig_update(unit, ctx, dt, comp, ...)
				end
				local cst = type(ctx) == "table" and ctx.state or nil
				local inv = (unit and Unit.alive(unit) and EntityAux.has_component(unit, "inventory"))
					and (EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")) or nil
				local cur_st = type(cst) == "table" and cst.current_state or nil
				local st_name = type(cur_st) == "table" and cur_st.name or nil
				local want_fire_melee = false
				local want_switch_cmd = nil

				if on_now and is_char_alive_standing(unit, cst, inv) then
					-- 1) 冲锋枪与副武器互切：收枪（cw ~= lw）与掏枪（cw == lw）两段均加速，合计 ~0.04s
					if st_name == "CharacterStateSwitchWeapon" then
						local cw = inv.current_weapon
						local lw = inv.last_weapon
						local sa = inv.sidearm_weapon

						if sa and cw ~= lw and ((cw == sa and is_smg_unit(lw)) or (lw == sa and is_smg_unit(cw))) then
							smg_fast_switch[unit] = true
						end

						if smg_fast_switch[unit] and type(inv.switch_weapon_time) == "number" and inv.switch_weapon_time > 0.02 then
							inv.switch_weapon_time = 0.02
						end
					else
						smg_fast_switch[unit] = nil
					end

					-- 2) 开火态按近战键：记录意图，等本帧 orig_update 安全结束后直接转入 CharacterStateMelee
					if st_name and FIRE_STATES[st_name] and type(cst.input) == "table" and cst.input.melee == true then
						local primary = cst.current_weapon or inv.current_weapon
						local sidearm = inv.sidearm_weapon

						if can_quick_saber_from(primary, inv) and is_saber_unit(sidearm) and EntityAux.owned(sidearm) then
							want_fire_melee = true
						end
					end

					-- 3) 开火态或换弹态按切枪键：记录切枪命令，防止被 FIRE_STATES 或换弹完成帧吞掉
					if not want_fire_melee and st_name and (FIRE_STATES[st_name] or st_name == "CharacterStateReload")
							and type(cst.input) == "table" and cst.input.switch_weapon then
						local inv_check = cst.inventory_state or inv
						local ok_sw, can_sw = pcall(InventoryComponent.can_switch_weapon, cst.input.switch_weapon, inv_check)

						if ok_sw and can_sw then
							want_switch_cmd = cst.input.switch_weapon
						end
					end
				else
					smg_fast_switch[unit] = nil
				end

				local r1, r2 = orig_update(unit, ctx, dt, comp, ...)

				-- 若在开火态按下近战键且本帧结束后仍处于正常站立非近战态，安全执行状态切换进入太刀挥砍
				if want_fire_melee and on_now and is_char_alive_standing(unit, cst, inv) and cst.new_state == nil then
					local after_st = cst.current_state
					local melee_st = rawget(_G, "CharacterStateMelee")

					if type(after_st) == "table" and after_st ~= melee_st and type(melee_st) == "table" then
						local after_name = after_st.name

						if not (after_name and NO_RETURN_STATES[after_name]) then
							if type(after_st.on_exit) == "function" then
								pcall(after_st.on_exit, unit, ctx, melee_st, comp)
							end

							cst.current_state = melee_st

							if type(melee_st.on_enter) == "function" then
								pcall(melee_st.on_enter, unit, ctx, after_st, nil, comp)
							end
						end
					end
				elseif want_switch_cmd and active() and is_char_alive_standing(unit, cst, inv) and cst.new_state == nil then
					-- 若在开火态（或换弹结束帧）按了切枪且本帧未能进入切枪态，直接停火并转入 CharacterStateSwitchWeapon
					local after_st = cst.current_state
					local sw_st = rawget(_G, "CharacterStateSwitchWeapon")

					if type(after_st) == "table" and after_st ~= sw_st and type(sw_st) == "table" then
						local after_name = after_st.name
						local sw_time = tonumber(inv.switch_weapon_time) or 0

						if sw_time <= 0 and not (after_name and NO_RETURN_STATES[after_name]) then
							local inv_check = cst.inventory_state or inv
							local ok_sw, can_sw = pcall(InventoryComponent.can_switch_weapon, want_switch_cmd, inv_check)

							if ok_sw and can_sw then
								if type(cst.input) == "table" and not cst.input.switch_weapon then
									cst.input.switch_weapon = want_switch_cmd
								end

								if type(after_st.on_exit) == "function" then
									pcall(after_st.on_exit, unit, ctx, sw_st, comp)
								end

								cst.current_state = sw_st

								if type(sw_st.on_enter) == "function" then
									pcall(sw_st.on_enter, unit, ctx, after_st, nil, comp)
								end
							end
						end
					end
				end

				-- 兜底：若已不在近战态但仍有残留的切回记录，立刻切回原主武器
				if quick_saber_return[unit] and type(cst) == "table" then
					local after_st = cst.current_state
					local after_name = type(after_st) == "table" and after_st.name or nil

					if after_name ~= "CharacterStateMelee" then
						restore_smg_after_saber(unit, cst, inv, after_st)
					end
				end

				return r1, r2
			end

			csm._hb_bg_smg_qsaber = true
		end
	end

	-- 10B) 太刀全目标横扫（equipment/wep_saber_01）：
	--      原版 MeleeComponent.overlap_callback 在 hit_all=false 时只选单目标；
	--      开启 hit_all 后原版未按 unit 去重且所有命中共享同一张 dmg_data 表。
	--      本 Hook 仅在开启「更好的战备平衡」且武器为太刀时介入：
	--      - 强制本次挥砍命中范围内全部目标（含敌军、可破坏目标与队友友伤，与强臂天赋/K06 均兼容）；
	--      - 单次挥砍内按 hit_unit 严格去重，防止多碰撞体单位（如首领/重甲）重复吃多次伤害，且绝不误伤挥刀者本人；
	--      - 每次 do_damage 浅拷贝 dmg_data，避免首目标护盾/角度覆写连坐后续目标；
	--      - 不干扰枪托、刺刀及敌军近战的原版行为。
	local function is_saber_melee_unit(m_unit, m_ctx)
		if not m_unit or not Unit.alive(m_unit) then
			return false
		end

		if type(Unit.is_a) == "function" then
			local ok_a, matched = pcall(Unit.is_a, m_unit, "equipment/wep_saber_01")

			if ok_a and matched == true then
				return true
			end
		end

		if unit_path_of(m_unit):find("wep_saber") ~= nil then
			return true
		end

		local s = type(m_ctx) == "table" and m_ctx.settings or nil
		local wi = type(s) == "table" and s.weapon_info or nil

		return type(wi) == "table" and type(wi.attributes) == "table" and wi.attributes.sword == true
	end

	local function is_friendly_character(u)
		if not u or not Unit.alive(u) then
			return false
		end

		local ok_c, has_char = pcall(EntityAux.has_component, u, "character")

		return ok_c and has_char == true
	end

	local function hook_saber_sweep()
		local mc = rawget(_G, "MeleeComponent")

		if type(mc) ~= "table" or type(mc.overlap_callback) ~= "function" or rawget(mc, "_hb_bg_saber_sweep") then
			return
		end

		local orig_ov = mc.overlap_callback

		mc.overlap_callback = function(self, ctx_pair, actors, ...)
			if not active() or type(ctx_pair) ~= "table" or type(actors) ~= "table" then
				return orig_ov(self, ctx_pair, actors, ...)
			end

			local m_unit, m_ctx = unpack(ctx_pair)
			local st = type(m_ctx) == "table" and m_ctx.state or nil
			local wielder = type(st) == "table" and st.wielder or nil

			if not wielder or not is_friendly_character(wielder) or not is_saber_melee_unit(m_unit, m_ctx) then
				return orig_ov(self, ctx_pair, actors, ...)
			end

			local minfo = st.melee_info
			local active_info = minfo

			if st.special_attack and type(minfo) == "table" and type(minfo.special_attacks) == "table"
					and type(minfo.special_attacks[st.special_attack]) == "table" then
				active_info = minfo.special_attacks[st.special_attack]
			end

			if type(active_info) ~= "table" then
				return orig_ov(self, ctx_pair, actors, ...)
			end

			local prev_hit = st.melee_hit
			local prev_hit_all = active_info.hit_all
			local need_restore_hit_all = (prev_hit_all ~= true)

			if need_restore_hit_all then
				active_info.hit_all = true
			end

			local seen_units = {}
			local hit_count = 0
			local prev_raw_dd = rawget(self, "do_damage")
			local orig_dd = self.do_damage

			if type(orig_dd) == "function" then
				rawset(self, "do_damage", function(dd_self, dmg_data, origin, hit_unit, hit_pos, ...)
					if not hit_unit or hit_unit == wielder or seen_units[hit_unit] then
						return
					end

					seen_units[hit_unit] = true
					hit_count = hit_count + 1

					local cloned = type(dmg_data) == "table" and shallow_copy(dmg_data) or dmg_data

					return orig_dd(dd_self, cloned, origin, hit_unit, hit_pos, ...)
				end)
			end

			local r = { pcall(orig_ov, self, ctx_pair, actors, ...) }

			if type(orig_dd) == "function" then
				rawset(self, "do_damage", prev_raw_dd)
			end

			if need_restore_hit_all then
				active_info.hit_all = prev_hit_all
			end

			if not r[1] then
				error(r[2], 0)
			end

			if hit_count == 0 then
				st.melee_hit = prev_hit
			end

			return unpack(r, 2, table.maxn(r))
		end

		mc._hb_bg_saber_sweep = true
	end

	-- 11) RL-112 无后座力步枪「不可阻挡」直线穿透（允许穿过 health_info.large 坦克/战车/巨兽，仅被墙体/掩体/护盾挡停）
	local function hook_rpg_unstoppable()
		local wu = rawget(_G, "WeaponUtility")

		if type(wu) ~= "table" or type(wu.shoot_ray_callback) ~= "function" or rawget(wu, "_hb_bg_rpg_pierce") then
			return
		end

		local orig_src = wu.shoot_ray_callback

		wu.shoot_ray_callback = function(wunit, ctx, comp, ray_offset, is_owned, weapon_info, explosive_info, owner_unit, marksman, ...)
			local orig_cb = orig_src(wunit, ctx, comp, ray_offset, is_owned, weapon_info, explosive_info, owner_unit, marksman, ...)

			if not wunit or not Unit.alive(wunit) or not unit_path_of(wunit):find("wep_rpg_01") then
				return orig_cb
			end

			return function(hits, shot_id, ...)
				if not active() or type(hits) ~= "table" then
					return orig_cb(hits, shot_id, ...)
				end

				-- 临时解除本次射线命中单位的 health_info.large 阻挡标记，使 RL-112 真正穿透整条直线（含坦克）
				local saved_large = {}
				local seen_hi = {}

				for _, h in ipairs(hits) do
					local actor = type(h) == "table" and h[4]
					local hu = actor and Actor.unit(actor)

					if hu and Unit.alive(hu) then
						local ok_s, s = pcall(function()
							return LuaSettingsManager:get_settings_by_unit(hu)
						end)
						local hi = ok_s and type(s) == "table" and inner(s.health_info)

						if type(hi) == "table" and hi.large and not seen_hi[hi] then
							seen_hi[hi] = true

							local prev_large = hi.large
							local ok_w = pcall(function()
								hi.large = false
							end)

							if ok_w then
								saved_large[#saved_large + 1] = { hi, prev_large }
							end
						end
					end
				end

				local ok, err = pcall(orig_cb, hits, shot_id, ...)

				for i = 1, #saved_large do
					local pair = saved_large[i]

					pcall(function()
						pair[1].large = pair[2]
					end)
				end

				if not ok then
					log("rpg_pierce err: " .. tostring(err))
				end
			end
		end

		wu._hb_bg_rpg_pierce = true
	end

	-- 12) AD-334 护卫犬开火逻辑修复：
	--     - 枪口夹角门控（朝向与目标水平夹角 <= 20° 才允许开火，偏离时立即停火省弹，杜绝奔跑/转向对空气扫射）
	--     - 开火态每 0.2s 复检视线，被墙体/掩体挡住立即停火，持续遮挡 > 0.45s 切回巡航换目标
	--     - 放宽奔跑时的 8m 强制断锁至 12.5m，解决高速移动下频繁丢锁不开火
	local function hook_guard_dog_fix()
		local dc = rawget(_G, "DroneComponent")

		if type(dc) ~= "table" or type(dc.update_masters) ~= "function" or rawget(dc, "_hb_bg_dogfix") then
			return
		end

		local orig_um = dc.update_masters

		dc.update_masters = function(self, entities, dt, ...)
			if not active() or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end

			local saved_targets = {}

			-- 1) 奔跑拉扯保护：距离在 8~12.5m 时先记下当前锁定的目标，防原版 >8m 直接清空
			for dunit, dctx in pairs(entities) do
				local dst = type(dctx) == "table" and dctx.state

				if type(dst) == "table" and not dst.target_friendly and dst.state == 5
						and dst.drone_target_unit and Unit.alive(dst.drone_target_unit)
						and dst.station_unit and Unit.alive(dst.station_unit) then
					local okp, spos = pcall(Unit.world_position, dst.station_unit, 0)

					if okp and spos then
						local dx = spos.x - (dst.position_x or 0)
						local dy = spos.y - (dst.position_y or 0)
						local d2 = dx * dx + dy * dy

						if d2 > 64 and d2 <= 156.25 then
							saved_targets[dunit] = dst.drone_target_unit
						end
					end
				end
			end

			local res = { orig_um(self, entities, dt, ...) }
			local wp = self.world_proxy
			local world = wp and type(wp.get_world) == "function" and wp:get_world() or nil
			local pw = world and World.physics_world and World.physics_world(world) or nil

			for dunit, dctx in pairs(entities) do
				local dst = type(dctx) == "table" and dctx.state

				if Unit.alive(dunit) and type(dst) == "table" and not dst.target_friendly then
					-- 恢复被 8~12.5m 拉扯误清的有效目标（前提目标仍存活且在射程内、未空弹）
					local keep = saved_targets[dunit]

					if keep and Unit.alive(keep) and dst.state == 4 and not dst.drone_target_unit then
						local wst = EntityAux.state_master_interface(dunit, "weapon")
						local has_ammo = not wst or not wst.rounds or wst.rounds > 0
						local hst = EntityAux.has_component(keep, "health") and EntityAux.state(keep, "health")
						local alive_t = type(hst) ~= "table" or not hst.is_dead

						if has_ammo and alive_t then
							local okk, kpos = pcall(Unit.world_position, keep, 0)
							local dpos = Vector3(dst.position_x or 0, dst.position_y or 0, dst.position_z or 0)

							if okk and kpos and Vector3.distance(dpos, kpos) <= (tonumber(dst.check_for_target_radius) or 10) + 1.5 then
								dst.drone_target_unit = keep
								dst.state = 5
							end
						end
					end

					-- 2) 开火态枪口夹角门控 + 周期性视线遮挡复检
					if dst.state == 5 and dst.drone_target_unit and Unit.alive(dst.drone_target_unit) then
						pcall(function()
							local dpos = Unit.world_position(dunit, 0)
							local tpos = Unit.world_position(dst.drone_target_unit, 0)
							local dx = tpos.x - dpos.x
							local dy = tpos.y - dpos.y
							local dist_xy = math.sqrt(dx * dx + dy * dy)
							local aimed_ok = true

							if dist_xy > 0.25 then
								local fwd = Quaternion.forward(Unit.world_rotation(dunit, 0))
								local flen = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)

								if flen > 0.01 then
									local dot = (fwd.x / flen) * (dx / dist_xy) + (fwd.y / flen) * (dy / dist_xy)

									-- 仅当水平夹角 <= ~20°（cos 20° ≈ 0.94）时允许开火，偏离过大立即停火省弹
									if dot < 0.94 then
										aimed_ok = false
									end
								end
							end

							-- 每 0.2s 复检视线是否被无血量墙体/岩石阻挡
							dst._hb_los_cd = (tonumber(dst._hb_los_cd) or 0) - dt

							if pw and dst._hb_los_cd <= 0 then
								dst._hb_los_cd = 0.2
								dst._hb_los_blocked = false

								if dist_xy > 0.5 then
									local from = dpos + Vector3(0, 0, 0.2)
									local to = tpos + Vector3(0, 0, 0.9)
									local delta = to - from
									local len = Vector3.length(delta)

									if len > 0.2 then
										local hit, _, hdist, _, actor = PhysicsWorld.immediate_raycast(pw, from, Vector3.normalize(delta), len, "closest", "collision_filter", "damage_ray")

										if hit and actor then
											local hu = Actor.unit(actor)

											if hu and hu ~= dunit and hu ~= dst.drone_target_unit
													and not EntityAux.has_component(hu, "health")
													and hdist and hdist < len - 0.6 then
												dst._hb_los_blocked = true
											end
										end
									end
								end
							end

							if dst._hb_los_blocked then
								dst._hb_block_dur = (tonumber(dst._hb_block_dur) or 0) + dt
								aimed_ok = false

								if dst._hb_block_dur >= 0.45 then
									dst.drone_target_unit = nil
									dst.fired_on_target = false
									dst.state = 4
									dst._hb_block_dur = 0
									self:queue_command_master_interface(dunit, "weapon", "firing_auto", false)
									dst._hb_dog_firing = false

									return
								end
							else
								dst._hb_block_dur = 0
							end

							local want_fire = aimed_ok == true

							if dst._hb_dog_firing ~= want_fire then
								dst._hb_dog_firing = want_fire
								self:queue_command_master_interface(dunit, "weapon", "firing_auto", want_fire)
							end
						end)
					else
						dst._hb_dog_firing = false
						dst._hb_block_dur = 0
						dst._hb_los_blocked = false
					end
				end
			end

			return unpack(res)
		end

		dc._hb_bg_dogfix = true
	end

	-- 13) SMG-34「忍者」冲锋枪消音偷袭机制：
	--     - 击中巡逻/未警报敌人时，彻底阻断向同组 group_entities 广播 aggro（队友绝不被惊动回头）
	--     - 受击单体不会第一枪就立刻转身举盾（持续挨打 > 1.2s 或掉血 > 50% 才惊觉转向）
	--     - 完全保留敌军正常视野检测（被看见依然会正常警觉与拉警报）
	local ninja_sneak_rec = setmetatable({}, { __mode = "k" }) -- enemy_unit -> { first_t = ... }

	local function hook_ninja_stealth()
		local ec = rawget(_G, "EnemyComponent")

		if type(ec) ~= "table" or type(ec.command_master) ~= "function" or rawget(ec, "_hb_bg_ninja") then
			return
		end

		local orig_cm = ec.command_master

		ec.command_master = function(self, unit, ctx, command_name, data, ...)
			if active() and command_name == "damage_taken" and type(data) == "table" and type(ctx) == "table"
					and type(ctx.state) == "table" and unit and Unit.alive(unit) then
				local atk = data.attacker_unit

				if atk and Unit.alive(atk) and unit_path_of(atk):find("wep_submachinegun_03") then
					local est = ctx.state

					-- 仅在敌军处于巡逻/未警报阶段生效（已拉警报/交火状态保持正常战斗仇恨）
					if est.patroling and not est.alerted then
						local now = Application.time_since_launch and Application.time_since_launch() or 0
						local rec = ninja_sneak_rec[unit]

						if not rec or (now - rec.last_t) > 4.0 then
							rec = { first_t = now, last_t = now }
							ninja_sneak_rec[unit] = rec
						else
							rec.last_t = now
						end

						local hst = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health")
						local hp_ratio = (type(hst) == "table" and type(hst.hitpoints) == "number" and type(hst.max_hitpoints) == "number" and hst.max_hitpoints > 0)
							and (hst.hitpoints / hst.max_hitpoints) or 1.0
						-- 持续挨打 <= 1.2s 且血量 > 50% 时，受击单体也不写入 aggro_table，防止立刻转身举盾
						local suppress_self_aggro = ((now - rec.first_t) <= 1.2) and (hp_ratio > 0.5)

						-- 始终阻断向同巡逻队其他成员广播 aggro
						local saved_group = est.group_entities
						local owner = data.owner_unit
						local saved_aggro_entry = nil
						local had_aggro = false

						if suppress_self_aggro and owner and type(est.aggro_table) == "table" then
							local prev = est.aggro_table[owner]

							if type(prev) == "table" then
								had_aggro = true
								saved_aggro_entry = shallow_copy(prev)
							end
						end

						est.group_entities = {}

						local ok, err = pcall(orig_cm, self, unit, ctx, command_name, data, ...)

						est.group_entities = saved_group

						if suppress_self_aggro and owner and type(est.aggro_table) == "table" then
							if had_aggro then
								est.aggro_table[owner] = saved_aggro_entry
							else
								est.aggro_table[owner] = nil
							end
						end

						if not ok then
							log("ninja_stealth err: " .. tostring(err))
						end

						return
					end
				end
			end

			return orig_cm(self, unit, ctx, command_name, data, ...)
		end

		ec._hb_bg_ninja = true
	end

	-- 14) 「更好的怪物平衡」全三族 N12～N15 精锐巡逻队增强 + 复用 SpawnRulesMod/HellBoxControls 协同防卡重甲：
	--     - 梯次编组（并行附加在原巡逻队基础上，不覆盖原巡逻内容）：
	--         N12: 1 头目 + 0 护卫；N13: 1 头目 + 1 护卫；N14: 1 头目 + 2 护卫；N15: 1 头目 + 3 护卫
	--         • 虫族：1 虫族指挥官 + 0～3 精英部队
	--         • 生化人：1 巨型者 + 0～3 屠夫
	--         • 光能者：1 幻光大师 + 0～3 光弃者
	--     - 防卡重甲双保险：
	--         1) 复用 HellBoxControls.add_spawn_layer_contrib -> SpawnRulesMod 同步抬高全局与警报上限（N12=27 / N13=30 / N14=33 / N15=36），
	--            使警报与重甲恒定享有 15～18 个净空位（高于原版 7～10），且不覆盖 K19/数据页更高上限；
	--         2) 在 PatrolManager.spawn_patrol 内临时替换 EnemyGroupSettings[info]（零污染警报波次），
	--            且当 EncounterManager 存在活跃/排队警报波次且场上敌军已逼近上限（>= cap - 10）时主动让路跳过巡逻刷新。
	local PATROL_ELITE_SPEC = {
		bugs = {
			leader = "characters/bug_warrior/bug_warrior_commander",
			escort = "characters/bug_warrior/bug_warrior_elite",
		},
		cyborgs = {
			leader = "characters/cyborg_hulk/cyborg_hulk",
			escort = "characters/cyborg_berserker/cyborg_berserker_elite",
		},
		illuminates = {
			leader = "characters/illuminate_illusionist/illuminate_illusionist",
			escort = "characters/illuminate_trickster/illuminate_trickster",
		},
	}

	BG.PATROL_ELITE_SPEC = PATROL_ELITE_SPEC

	local function enemy_patrol_tier(diff)
		local d = tonumber(diff) or 0

		if d < 12 then
			return nil
		end

		local escort_n = math.max(0, math.min(3, math.floor(d) - 12))
		local extra = 1 + escort_n
		local patrol_bonus = extra * 3
		local want_global_cap = math.min(48, 16 + patrol_bonus + 8)

		return escort_n, extra, patrol_bonus, want_global_cap
	end

	BG.patrol_tier = enemy_patrol_tier

	local function can_get_unit_path(path)
		if type(path) ~= "string" or path == "" then
			return false
		end

		local app = rawget(_G, "Application")

		if type(app) == "table" and type(app.can_get) == "function" then
			local ok, yes = pcall(app.can_get, "unit", path)

			return ok and yes == true
		end

		return true
	end

	local function current_mission_difficulty(state, pm)
		if type(pm) == "table" and type(pm.mission_difficulty) == "number" then
			return pm.mission_difficulty
		end

		state = state or game_state()

		if type(state) == "table" then
			if type(state.patrol_manager) == "table" and type(state.patrol_manager.mission_difficulty) == "number" then
				return state.patrol_manager.mission_difficulty
			end

			if type(state.encounter_manager) == "table" and type(state.encounter_manager.mission_difficulty) == "number" then
				return state.encounter_manager.mission_difficulty
			end

			local gl = state.generated_level
			local ds = rawget(_G, "DifficultySettings")

			if type(gl) == "table" and type(gl.seed) == "number" and type(ds) == "table" and type(ds.get_mission_difficulty) == "function" then
				local ok, d = pcall(ds.get_mission_difficulty, gl.seed)

				if ok and type(d) == "number" then
					return d
				end
			end
		end

		return 0
	end

	local function is_regular_mission_state(state, pm)
		local C = rawget(_G, "HellBoxControls")

		if type(C) == "table" and type(C.is_regular_mission) == "function" then
			local ok, yes = pcall(C.is_regular_mission, state)

			if ok and state ~= nil then
				return yes == true
			end
		end

		state = state or game_state()

		if type(state) == "table" then
			if state.is_training == true then
				return false
			end

			if state.provinggrounds_seed and state.provinggrounds_seed ~= 0 then
				return false
			end

			local gl = state.generated_level

			if type(gl) == "table" then
				local ds = rawget(_G, "DifficultySettings")

				if type(ds) == "table" and type(ds.get_mission_type) == "function" and type(gl.seed) == "number" then
					local ok, mt = pcall(ds.get_mission_type, gl.seed)

					if ok and type(mt) == "string" and mt ~= "" then
						return mt == "mission"
					end
				end

				if type(gl.mission_type_name) == "string" and gl.mission_type_name ~= "" then
					return gl.mission_type_name == "mission"
				end

				return true
			end
		end

		if type(pm) == "table" and type(pm.level) == "table" then
			local ds = rawget(_G, "DifficultySettings")

			if type(ds) == "table" and type(ds.get_mission_type) == "function" and type(pm.level.seed) == "number" then
				local ok, mt = pcall(ds.get_mission_type, pm.level.seed)

				if ok and type(mt) == "string" then
					return mt == "mission"
				end
			end

			if type(pm.level.mission_type_name) == "string" then
				return pm.level.mission_type_name == "mission"
			end
		end

		return false
	end

	local function count_field_enemies_for_yield(state)
		local C = rawget(_G, "HellBoxControls")

		if type(C) == "table" and type(C._count_field_enemies) == "function" then
			local ok, n = pcall(C._count_field_enemies, state)

			if ok and type(n) == "number" then
				return n
			end
		end

		local entm = type(state) == "table" and state.entity_manager or nil

		if type(entm) ~= "table" then
			return 0
		end

		local n = 0

		if type(entm.all_slaves_iterator) == "function" then
			local ok, iter, s, k = pcall(entm.all_slaves_iterator, entm, "enemy")

			if ok and type(iter) == "function" then
				for u in iter, s, k do
					if u and Unit and type(Unit.alive) == "function" and Unit.alive(u) then
						n = n + 1
					end
				end

				return n
			end
		end

		if type(entm.get_slave_entities) == "function" then
			local ok, list = pcall(entm.get_slave_entities, entm, "enemy")

			if ok and type(list) == "table" then
				for u in pairs(list) do
					if u and Unit and type(Unit.alive) == "function" and Unit.alive(u) then
						n = n + 1
					end
				end
			end
		end

		return n
	end

	local function should_patrol_yield_for_alert(state)
		if type(state) ~= "table" then
			return false
		end

		local em = state.encounter_manager

		if type(em) ~= "table" then
			return false
		end

		local has_waves = type(em.selected_waves) == "table" and #em.selected_waves > 0
		local has_events = type(em.active_events) == "table" and #em.active_events > 0

		if not has_waves and not has_events then
			return false
		end

		local gs = rawget(_G, "GameSettings")
		local cur_cap = (type(gs) == "table" and tonumber(gs.MAX_NUM_ALLOWED_ENEMIES)) or 16
		local cur_enemies = count_field_enemies_for_yield(state)

		return cur_enemies >= math.max(8, cur_cap - 10)
	end

	local function spawn_rules_overrides_patrol(info)
		local sr = rawget(_G, "SpawnRulesMod")

		if type(sr) ~= "table" or type(sr.active) ~= "function" then
			return false
		end

		local ok, cfg = pcall(sr.active)

		if not ok or type(cfg) ~= "table" then
			return false
		end

		if cfg.p == "none" or cfg.p == "only" then
			return true
		end

		if type(sr.pmap) == "table" and info and sr.pmap[info] ~= nil then
			return true
		end

		return false
	end

	local function sync_patrol_manager_cap(pm, state)
		if type(pm) ~= "table" or type(pm.max_num_patrol_units) ~= "number" then
			return
		end

		if pm._hb_eb_orig_patrol_cap == nil then
			pm._hb_eb_orig_patrol_cap = pm.max_num_patrol_units
		end

		local race = pm.mission_enemy
		local diff = current_mission_difficulty(state, pm)
		local _, _, patrol_bonus = enemy_patrol_tier(diff)

		if enemy_active() and patrol_bonus and PATROL_ELITE_SPEC[race] and is_regular_mission_state(state, pm) then
			local want = pm._hb_eb_orig_patrol_cap + patrol_bonus

			if pm.max_num_patrol_units ~= want then
				pm.max_num_patrol_units = want
			end
		else
			if pm.max_num_patrol_units ~= pm._hb_eb_orig_patrol_cap then
				pm.max_num_patrol_units = pm._hb_eb_orig_patrol_cap
			end
		end
	end

	local function register_enemy_balance_spawn_cap()
		local C = rawget(_G, "HellBoxControls")

		if type(C) ~= "table" or type(C.add_spawn_layer_contrib) ~= "function" or BG._spawn_cap_reg then
			return
		end

		C.add_spawn_layer_contrib("better_enemy_balance_cap", function(layer, state)
			if not enemy_active() or not C.is_regular_mission(state) then
				return
			end

			local diff = current_mission_difficulty(state, type(state) == "table" and state.patrol_manager or nil)
			local _, _, _, want_cap = enemy_patrol_tier(diff)

			if want_cap and want_cap > (tonumber(layer.cap) or 0) then
				layer.cap = want_cap
			end
		end)

		BG._spawn_cap_reg = true
	end

	local function sync_enemy_spawn_layer_now(state)
		local C = rawget(_G, "HellBoxControls")

		if type(C) == "table" and type(C.sync_spawn_layer) == "function" then
			pcall(C.sync_spawn_layer, state)
		end
	end

	local function hook_enemy_balance_patrols()
		register_enemy_balance_spawn_cap()

		local pm = rawget(_G, "PatrolManager")

		if type(pm) ~= "table" then
			return
		end

		if type(pm.init_host) == "function" and not rawget(pm, "_hb_bg_eb_patrol_ih") then
			local orig_ih = pm.init_host

			pm.init_host = function(self, difficulty, enemy_race, ...)
				if type(self) == "table" then
					self._hb_eb_orig_patrol_cap = nil
				end

				local res = { orig_ih(self, difficulty, enemy_race, ...) }

				pcall(function()
					local st = game_state()

					sync_patrol_manager_cap(self, st)

					if enemy_active() and PATROL_ELITE_SPEC[enemy_race] and (tonumber(difficulty) or 0) >= 12 then
						sync_enemy_spawn_layer_now(st)

						local escort_n, _, _, want_cap = enemy_patrol_tier(difficulty)

						log("enemy_balance_patrols: armed N" .. tostring(difficulty) .. " " .. tostring(enemy_race)
							.. " patrols (+1 leader +" .. tostring(escort_n) .. " escorts, patrol_cap="
							.. tostring(self.max_num_patrol_units) .. ", global_cap>=" .. tostring(want_cap) .. ")")
					end
				end)

				return unpack(res)
			end

			pm._hb_bg_eb_patrol_ih = true
		end

		if type(pm.update_host) == "function" and not rawget(pm, "_hb_bg_eb_patrol_uh") then
			local orig_uh = pm.update_host

			pm.update_host = function(self, dt, ...)
				pcall(sync_patrol_manager_cap, self, game_state())

				return orig_uh(self, dt, ...)
			end

			pm._hb_bg_eb_patrol_uh = true
		end

		if type(pm.spawn_patrol) == "function" and not rawget(pm, "_hb_bg_eb_patrol_sp") then
			local orig_sp = pm.spawn_patrol

			pm.spawn_patrol = function(self, patrol, ...)
				local st = game_state()

				if not enemy_active() or type(self) ~= "table" or not is_regular_mission_state(st, self) then
					return orig_sp(self, patrol, ...)
				end

				local race = self.mission_enemy
				local spec = PATROL_ELITE_SPEC[race]
				local diff = current_mission_difficulty(st, self)
				local escort_n = enemy_patrol_tier(diff)

				if not spec or escort_n == nil then
					return orig_sp(self, patrol, ...)
				end

				-- 防卡重甲：警报活跃/排队且场上敌军已逼近上限时，巡逻主动让路
				if should_patrol_yield_for_alert(st) then
					return false
				end

				local info = type(patrol) == "table" and type(patrol.patrol_settings) == "table"
					and patrol.patrol_settings.group_info
				local groups = rawget(_G, "EnemyGroupSettings")
				local old = info and type(groups) == "table" and groups[info]

				if type(old) ~= "table" or type(old.units) ~= "table" or spawn_rules_overrides_patrol(info) then
					return orig_sp(self, patrol, ...)
				end

				local new_units = {}

				for i, u in ipairs(old.units) do
					new_units[i] = u
				end

				local added = false

				if can_get_unit_path(spec.leader) then
					new_units[#new_units + 1] = { unit_path = spec.leader, amount = 1 }
					added = true
				end

				if escort_n > 0 and can_get_unit_path(spec.escort) then
					new_units[#new_units + 1] = { unit_path = spec.escort, amount = escort_n }
					added = true
				end

				if not added then
					return orig_sp(self, patrol, ...)
				end

				local aug = shallow_copy(old)

				aug.units = new_units
				groups[info] = aug

				local r = { pcall(orig_sp, self, patrol, ...) }

				groups[info] = old

				if not r[1] then
					log("enemy_balance_patrols spawn err: " .. tostring(r[2]))

					return false
				end

				return unpack(r, 2, table.maxn(r))
			end

			pm._hb_bg_eb_patrol_sp = true
		end
	end

	-- 15) 多人（玩家数 >= 2）敌军移速 +25%（x1.25），单人或关闭「更好的战略配备」时自动无损还原
	local ALL_ENEMY_PATHS = {
		"characters/bug_hls/bug_hls",
		"characters/bug_impaler/bug_impaler",
		"characters/bug_scout/bug_scout",
		"characters/bug_scout_jumping/bug_scout_jumping",
		"characters/bug_stalker/bug_stalker",
		"characters/bug_tank/bug_tank",
		"characters/bug_tank/bug_tank_heavy",
		"characters/bug_warrior/bug_warrior",
		"characters/bug_warrior/bug_warrior_commander",
		"characters/bug_warrior/bug_warrior_elite",
		"characters/bug_boss/bug_boss",
		"characters/cyborg_berserker/cyborg_berserker",
		"characters/cyborg_berserker/cyborg_berserker_elite",
		"characters/cyborg_dog/cyborg_dog_01",
		"characters/cyborg_hulk/cyborg_hulk",
		"characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate",
		"characters/cyborg_ifv/cyborg_ifv",
		"characters/cyborg_initiate/cyborg_initiate",
		"characters/cyborg_initiate/cyborg_initiate_elite",
		"characters/cyborg_soldier/cyborg_soldier",
		"characters/cyborg_soldier/cyborg_soldier_squadleader",
		"characters/cyborg_soldier_cannon/cyborg_soldier_cannon",
		"characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher",
		"characters/cyborg_soldier_machinegun/cyborg_soldier_machinegun",
		"characters/cyborg_soldier_shield/cyborg_soldier_shield",
		"characters/cyborg_boss/cyborg_boss",
		"characters/illuminate_apprentice/illuminate_apprentice",
		"characters/illuminate_hunter/illuminate_hunter",
		"characters/illuminate_hunter/illuminate_hunter_elite",
		"characters/illuminate_illusionist/illuminate_illusionist",
		"characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate",
		"characters/illuminate_obelisk/illuminate_obelisk",
		"characters/illuminate_observer/illuminate_observer",
		"characters/illuminate_observer/illuminate_observer_elite",
		"characters/illuminate_observer/illuminate_observer_obsidian",
		"characters/illuminate_trickster/illuminate_trickster",
		"characters/illuminate_tripod/illuminate_tripod",
		"characters/illuminate_tripod/illuminate_tripod_elite",
		"characters/illuminate_boss/illuminate_boss",
	}

	local mp_speed_saved = setmetatable({}, { __mode = "k" }) -- enemy_info_tbl -> { movement_speed=..., patrol_speed=..., wounded_movement_speed=... }
	local mp_speed_applied = false

	local function count_active_players(state)
		local n = 0

		for _, p in pairs(type(state) == "table" and state.players or {}) do
			if type(p) == "table" and p.player_go then
				local ok, ex = pcall(function()
					return p.player_go:exists()
				end)

				if ok and ex then
					n = n + 1
				end
			end
		end

		return n
	end

	local function sync_multiplayer_enemy_speed(state, gear_on)
		local want = (gear_on == true) and (count_active_players(state) >= 2)

		if want == mp_speed_applied then
			return
		end

		if want then
			for _, epath in ipairs(ALL_ENEMY_PATHS) do
				for_unit_tables(epath, function(t)
					local ei = type(t) == "table" and inner(t.enemy_info)

					if type(ei) == "table" then
						local rec = mp_speed_saved[ei]

						if not rec then
							rec = {
								movement_speed = ei.movement_speed,
								patrol_speed = ei.patrol_speed,
								wounded_movement_speed = ei.wounded_movement_speed,
							}
							mp_speed_saved[ei] = rec
						end

						if type(rec.movement_speed) == "number" then
							ei.movement_speed = rec.movement_speed * 1.25
						end

						if type(rec.patrol_speed) == "number" then
							ei.patrol_speed = rec.patrol_speed * 1.25
						end

						if type(rec.wounded_movement_speed) == "number" then
							ei.wounded_movement_speed = rec.wounded_movement_speed * 1.25
						end
					end
				end)
			end

			mp_speed_applied = true
			log("mp_enemy_speed: enabled +25% enemy speed for multiplayer")
		else
			for ei, rec in pairs(mp_speed_saved) do
				if type(ei) == "table" and type(rec) == "table" then
					if rec.movement_speed ~= nil then
						ei.movement_speed = rec.movement_speed
					end

					if rec.patrol_speed ~= nil then
						ei.patrol_speed = rec.patrol_speed
					end

					if rec.wounded_movement_speed ~= nil then
						ei.wounded_movement_speed = rec.wounded_movement_speed
					end
				end
			end

			mp_speed_applied = false
			log("mp_enemy_speed: restored vanilla enemy speed")
		end
	end

	-- ----------------------------------------------------------------------
	-- 跨局状态清理：Bitsquid 引擎中 Unit 为裸指针 lightuserdata，LuaJIT 弱键表不会回收；
	-- 直接退回主菜单（exit_to_menu）会跳过 2 秒 despawn 缓冲并直接销毁 game_world，
	-- 若残留旧世界 Unit* 到下一局再调 Unit.alive(...) 会导致引擎 C++ 崩溃。
	-- 因此在 StateGame.on_exit 以及 StateGame 实例切换/退出时第一时间清空所有局内表。
	-- ----------------------------------------------------------------------
	local function clear_table(t)
		if type(t) ~= "table" then
			return
		end

		for k in pairs(t) do
			t[k] = nil
		end
	end

	function BG.clear_match_state()
		clear_table(slave_burn_rpc_t)
		clear_table(smoke_areas)
		clear_table(grenade_smoke_ttl)
		clear_table(grenade_smoke_vfx)
		clear_table(recent_smoke_grenades)
		clear_table(dz_saved)
		clear_table(tesla_ring_cd)
		clear_table(ninja_sneak_rec)

		if type(BG._clear_smg_quick_saber) == "function" then
			BG._clear_smg_quick_saber()
		end
	end

	local function hook_state_game_exit()
		local sg = rawget(_G, "StateGame")

		if type(sg) ~= "table" or type(sg.on_exit) ~= "function" or rawget(sg, "_hb_bg_exit") then
			return
		end

		local orig_exit = sg.on_exit

		sg.on_exit = function(self, ...)
			pcall(BG.clear_match_state)

			local bp = rawget(_G, "BetterPerks")

			if type(bp) == "table" and type(bp.clear_match_state) == "function" then
				pcall(bp.clear_match_state)
			end

			local res = { orig_exit(self, ...) }

			BG._last_game_state = nil
			pcall(BG.clear_match_state)

			if type(bp) == "table" and type(bp.clear_match_state) == "function" then
				pcall(bp.clear_match_state)
			end

			return unpack(res)
		end
		sg._hb_bg_exit = true
	end

	-- 15) NUX-223 地狱火炸弹（Hellbomb）：开启激活（is_armed）之后不能被打坏成哑弹，被打爆直接引爆
	--     关键修复：在 HealthComponent.on_damage_taken_master 扣血致命前即刻锁血（不让 health.is_dead 变真）
	--     并同步置 has_exploded = true，彻底根除第 N 帧 health.is_dead 抢先触发 close 打断 on_explode 的竞态，
	--     且纯原版未装 Mod 的联机客机也能收到纯净的 has_exploded = true（血量 > 0）完整引爆。
	local function hook_hellbomb_armed_explode()
		local hc = rawget(_G, "HealthComponent")

		if type(hc) == "table" and type(hc.on_damage_taken_master) == "function" and not rawget(hc, "_hb_bg_hb_dmg") then
			local orig_odtm = hc.on_damage_taken_master

			hc.on_damage_taken_master = function(self, unit, ctx, dmg, ...)
				if (active() or ctl_on("k13_hellbomb_fragile_on")) and unit and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table"
						and type(dmg) == "number" and dmg > 0 and not ctx.state.invincible
						and EntityAux.has_component_master and EntityAux.has_component_master(unit, "hellbomb") then
					local hbst = EntityAux.state_master(unit, "hellbomb")

					if type(hbst) == "table" and hbst.is_armed and not hbst.has_exploded and not hbst.was_dead then
						local hst = ctx.state
						local cons = tonumber(hst.constitution) or 0
						local cur_hp = tonumber(hst.hitpoints_real) or tonumber(hst.hitpoints) or 0

						if (cur_hp - dmg) <= cons then
							-- 锁在 1 HP 并置无敌，彻底阻止进入 health.is_dead -> close/拆actor 路径
							pcall(function()
								if type(self.set_protected) == "function" then
									self:set_protected(hst, "hitpoints_real", cons + 1)
								else
									hst.hitpoints_real = cons + 1
								end
							end)
							hst.hitpoints = math.ceil(cons + 1)
							hst.invincible = true
							hst.dirty = true

							hbst.has_exploded = true
							hbst.detonation_timer = 0
							hbst.dirty = true

							return
						end
					end
				end

				return orig_odtm(self, unit, ctx, dmg, ...)
			end
			hc._hb_bg_hb_dmg = true
		end

		local hb = rawget(_G, "HellbombComponent")

		if type(hb) ~= "table" or rawget(hb, "_hb_bg_hb_arm") then
			return
		end

		if type(hb.update_masters) == "function" then
			local orig_um = hb.update_masters

			hb.update_masters = function(self, entities, dt, ...)
				if (active() or ctl_on("k13_hellbomb_fragile_on")) and type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state

						if u and Unit.alive(u) and type(st) == "table"
								and st.is_armed and not st.has_exploded and not st.was_dead
								and EntityAux.has_component(u, "health") then
							local hmst = EntityAux.has_component_master and EntityAux.has_component_master(u, "health")
								and EntityAux.state_master(u, "health") or nil
							local hst = EntityAux.state(u, "health")
							local master_dead = type(hmst) == "table"
								and (tonumber(hmst.hitpoints_real) or 1) <= (tonumber(hmst.constitution) or 0)
							local slave_dead = type(hst) == "table" and hst.is_dead == true

							if master_dead or slave_dead then
								-- 兜底（如经 set_hitpoints 或坠落致死绕过 on_damage_taken_master）：拉起血量并立即起爆
								pcall(EntityAux.queue_command_master, u, "health", "set_invincible", true)
								pcall(EntityAux.queue_command_master, u, "health", "reset")
								st.has_exploded = true
								st.detonation_timer = 0
								st.dirty = true
							end
						end
					end
				end

				return orig_um(self, entities, dt, ...)
			end
		end

		if type(hb.update_slaves) == "function" then
			local orig_us = hb.update_slaves

			hb.update_slaves = function(self, entities, dt, ...)
				if (active() or ctl_on("k13_hellbomb_fragile_on")) and type(entities) == "table" then
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state

						-- 最后一层兜底：已触发爆炸的地狱火提前置 was_dead = true，跳过 close 避免打断爆炸
						if u and Unit.alive(u) and type(st) == "table" and st.has_exploded and not st.was_dead then
							st.was_dead = true
						end
					end
				end

				return orig_us(self, entities, dt, ...)
			end
		end

		hb._hb_bg_hb_arm = true
	end

	-- ----------------------------------------------------------------------
	-- 主循环：开关切换时自动热应用 / 无损恢复，并驱动机制更新
	-- ----------------------------------------------------------------------
	local function run_with_onion(fn)
		local wp = rawget(_G, "WeaponParamsMod")
		local sp = rawget(_G, "StratParamsMod")
		local run = fn

		if type(sp) == "table" and type(sp.around) == "function" then
			local prev = run

			run = function()
				return sp.around(prev)
			end
		end

		if type(wp) == "table" and type(wp.around) == "function" then
			local prev = run

			run = function()
				return wp.around(prev)
			end
		end

		return run()
	end

	local function tick(dt)
		local d = (type(dt) == "number" and dt > 0 and dt < 0.5) and dt or (1 / 60)
		local st = game_state()
		local st_changed = (st ~= BG._last_game_state)

		BG._hook_acc = (BG._hook_acc or 1.0) + d
		if st_changed or BG._hook_acc >= 1.0 then
			BG._hook_acc = 0
			hook_state_game_exit()
			hook_burn_priority()
			hook_grenade_cap_3()
			hook_smoke_stealth()
			hook_damage_and_status()
			hook_explosions()
			hook_arcshotgun_instant()
			hook_orbital_strike_objectives()
			BG._hook_smg_quick_saber()
			hook_saber_sweep()
			hook_rpg_unstoppable()
			hook_guard_dog_fix()
			hook_ninja_stealth()
			hook_enemy_balance_patrols()
			hook_hellbomb_armed_explode()
		end

		if st_changed then
			BG.clear_match_state()
			BG._sh32_acc = 0.25
			BG._mpspd_acc = 0.5

			local bp = rawget(_G, "BetterPerks")

			if type(bp) == "table" and type(bp.clear_match_state) == "function" then
				pcall(bp.clear_match_state)
			end

			BG._last_game_state = st
		end

		local on = active()
		local enemy_on = enemy_active()

		if on and not BG.applied then
			run_with_onion(apply_all_tables)
		elseif not on and BG.applied then
			run_with_onion(restore_all_tables)
		end

		if enemy_on and not BG.enemy_applied then
			apply_enemy_tables()
			sync_enemy_spawn_layer_now(st)
		elseif not enemy_on and BG.enemy_applied then
			restore_enemy_tables()
			sync_enemy_spawn_layer_now(st)
		end

		if st_changed and enemy_on then
			sync_enemy_spawn_layer_now(st)
		end

		if not st then
			sync_multiplayer_enemy_speed(nil, false)

			return
		end

		if st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			if BG._last_on_pg ~= false then
				BG._last_on_pg = false
				sync_sh32_damage_zones(st, false)
				sync_multiplayer_enemy_speed(st, false)
			end
			update_tesla_range_rings(st, d, false)

			return
		end
		BG._last_on_pg = nil

		BG._sh32_acc = (BG._sh32_acc or 0.25) + d
		if BG._sh32_acc >= 0.25 or BG._last_sh32_on ~= on then
			BG._sh32_acc = 0
			BG._last_sh32_on = on
			sync_sh32_damage_zones(st, on)
		end
		BG._mpspd_acc = (BG._mpspd_acc or 0.5) + d
		if BG._mpspd_acc >= 0.5 or BG._last_mpspd_on ~= enemy_on then
			BG._mpspd_acc = 0
			BG._last_mpspd_on = enemy_on
			sync_multiplayer_enemy_speed(st, enemy_on)
		end

		if not on then
			if replay_visual_active() then
				-- 回放期只运行纯视觉附带效果（电塔范围光圈 + 烟雾雷 3s 视觉粒子续播/清理），绝不触碰烟雾区逻辑与任何数值表
				local wp = st.world_proxy
				local cur_world = wp and type(wp.get_world) == "function" and wp:get_world() or nil
				if type(d) == "number" and d > 0 and #grenade_smoke_vfx > 0 then
					for i = #grenade_smoke_vfx, 1, -1 do
						local rec = grenade_smoke_vfx[i]
						rec.elapsed = (rec.elapsed or 0) + d
						if cur_world and rec.world == cur_world then
							if not rec.stopped and rec.elapsed < (rec.active_end - 0.35) and rec.elapsed >= rec.next_emit then
								rec.next_emit = rec.next_emit + GRENADE_SMOKE_REEMIT_INTERVAL
								pcall(function()
									local ang = math.random() * math.pi * 2
									local pos = Vector3(rec.x, rec.y, rec.z)
									local rot = Quaternion(Vector3.up(), ang)
									local pid = World.create_particles(cur_world, rec.effect, pos, rot)
									if pid then rec.pids[#rec.pids + 1] = pid end
								end)
							end
							if not rec.stopped and rec.elapsed >= rec.active_end then
								rec.stopped = true
								if type(World.stop_spawning_particles) == "function" then
									for j = 1, #rec.pids do
										local pid = rec.pids[j]
										pcall(function()
											if not World.are_particles_playing or World.are_particles_playing(cur_world, pid) then
												World.stop_spawning_particles(cur_world, pid)
											end
										end)
									end
								end
							end
							if rec.elapsed >= rec.cleanup_end then
								for j = 1, #rec.pids do
									local pid = rec.pids[j]
									pcall(function()
										if not World.are_particles_playing or World.are_particles_playing(cur_world, pid) then
											World.destroy_particles(cur_world, pid)
										end
									end)
								end
								table.remove(grenade_smoke_vfx, i)
							end
						elseif rec.elapsed >= rec.cleanup_end then
							table.remove(grenade_smoke_vfx, i)
						end
					end
				end
				update_tesla_range_rings(st, d, true)
			else
				update_tesla_range_rings(st, d, false)
			end

			return
		end

		refresh_smoke_areas(st, d)
		update_tesla_range_rings(st, d, true)
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_hb_better_gear") then
		local orig = wm.update

		wm.update = function(self, dt, ...)
			local ok, err = pcall(tick, dt)

			if not ok then
				log("tick err: " .. tostring(err))
			end

			return orig(self, dt, ...)
		end
		wm._hb_better_gear = true
	end
end
