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

		-- 2C) SG-225 破裂者：移除满级飞镖弹（Flechette）的不可阻挡（unstoppable）穿透属性
		for_unit_tables("equipment/wep_shotgun_01", function(t)
			local orig_u = get_orig(t, "weapon_info.attributes.unstoppable")

			if orig_u ~= nil then
				save_and_set(t, "weapon_info.attributes.unstoppable", nil)
			end

			local orig_u2 = get_orig(t, "upgrade_info.2.weapon_info.attributes.unstoppable")

			if orig_u2 ~= nil then
				save_and_set(t, "upgrade_info.2.weapon_info.attributes.unstoppable", nil)
			end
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

		-- 17B) M-25 “雷鸣”迫击炮：升级后单弹匣从 4 轮（12 枚）削弱为 3 轮（9 枚），未升级（2 轮 / 6 枚）不变
		for_unit_tables("equipment/wep_mortar_01", function(t)
			local orig_cap = get_orig(t, "weapon_info.magazine_capacity")

			if type(orig_cap) == "number" and orig_cap > 9 then
				save_and_set(t, "weapon_info.magazine_capacity", 9)
			end

			if type(t.upgrade_info) == "table" and type(t.upgrade_info[1]) == "table" then
				local u1_cap = get_orig(t, "upgrade_info.1.weapon_info.magazine_capacity")

				if type(u1_cap) == "number" and u1_cap > 9 then
					save_and_set(t, "upgrade_info.1.weapon_info.magazine_capacity", 9)
				end
			end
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

		-- 31) 外层空间轨道激光炮攻击：外围和内部伤害都 x5，无视护甲（稳定摧毁防空炮/光能信标），索敌范围 x2（15m -> 30m），并解锁锁定生化战车与虫族重甲巨兽
		for_unit_tables("gameobjects/orbital_strike", function(t)
			mul_val(t, "explosive_info.center_power", 5.0)
			mul_val(t, "explosive_info.blast_power", 5.0)
			save_and_set(t, "explosive_info.ignore_armor", true)
			mul_val(t, "homing_info.check_for_targets_radius", 2.0)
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

		-- ============ 「更好的怪物平衡」敌军数值增强（生化人/光能者；三族 N12～N15 精锐巡逻协同在机制 Hook 里动态管理） ============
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
	local GRENADE_SMOKE_FADE_START = 2.1
	local GRENADE_SMOKE_FADE_TAIL = 0.4
	local GRENADE_SMOKE_CLOUD_EFFECT = "effects/hb_grenade_smoke_cloud"
	local smoke_areas = setmetatable({}, { __mode = "k" }) -- smoke_unit -> radius
	local grenade_smoke_ttl = setmetatable({}, { __mode = "k" }) -- 手持烟雾雷生成的 smoke_unit -> { rem = 秒, stopped = bool }（兜底）
	local grenade_smoke_vfx = {} -- { { world, pids = {}, elapsed, active_end, cleanup_end, stopped } }
	local recent_smoke_grenades = {} -- { x, y, t }（仅用于区分手持烟雾雷与烟雾炮击）

	local function stop_vfx_pid(world, pid)
		if not World.are_particles_playing or World.are_particles_playing(world, pid) then
			World.stop_spawning_particles(world, pid)
		end
	end

	local function destroy_vfx_pid(world, pid)
		if not World.are_particles_playing or World.are_particles_playing(world, pid) then
			World.destroy_particles(world, pid)
		end
	end

	local function update_grenade_smoke_vfx(cur_world, dt)
		if type(dt) ~= "number" or dt <= 0 or #grenade_smoke_vfx == 0 then
			return
		end

		local has_stop = type(World.stop_spawning_particles) == "function"

		for i = #grenade_smoke_vfx, 1, -1 do
			local rec = grenade_smoke_vfx[i]

			rec.elapsed = (rec.elapsed or 0) + dt

			if cur_world and rec.world == cur_world then
				if not rec.stopped and rec.elapsed >= rec.active_end then
					rec.stopped = true

					if has_stop then
						for j = 1, #rec.pids do
							pcall(stop_vfx_pid, cur_world, rec.pids[j])
						end
					end
				end

				if rec.elapsed >= rec.cleanup_end then
					for j = 1, #rec.pids do
						pcall(destroy_vfx_pid, cur_world, rec.pids[j])
					end

					table.remove(grenade_smoke_vfx, i)
				end
			elseif rec.elapsed >= rec.cleanup_end then
				table.remove(grenade_smoke_vfx, i)
			end
		end
	end

	local function spawn_grenade_smoke_cloud(pos)
		if not pos then
			return false
		end

		local st_game = game_state()
		local wp = type(st_game) == "table" and st_game.world_proxy or nil

		if not wp then
			local wm = rawget(_G, "WorldManager")

			if type(wm) == "table" and type(wm.get_world_proxy) == "function" then
				local ok_wp, got = pcall(wm.get_world_proxy, wm, "game_world")

				if ok_wp then
					wp = got
				end
			end
		end

		local world = wp and type(wp.get_world) == "function" and wp:get_world() or nil

		if not world or type(World) ~= "table" or type(World.create_particles) ~= "function" then
			return false
		end

		local app = rawget(_G, "Application")

		if type(app) == "table" and type(app.can_get) == "function" then
			local ok_cg, yes_cg = pcall(app.can_get, "particles", GRENADE_SMOKE_CLOUD_EFFECT)

			if not (ok_cg and yes_cg == true) then
				if not BG._logged_smoke_vfx then
					BG._logged_smoke_vfx = true
					log("smoke_cloud unavailable (can_get=false), fallback to vanilla on_field_start")
				end

				return false
			end
		end

		local rot = (type(Quaternion) == "table" and type(Quaternion.identity) == "function") and Quaternion.identity() or nil
		local ok_c, pid_cloud = pcall(World.create_particles, world, GRENADE_SMOKE_CLOUD_EFFECT, pos, rot)

		if not BG._logged_smoke_vfx then
			BG._logged_smoke_vfx = true
			log("smoke_cloud spawned: ok=" .. tostring(ok_c) .. " pid=" .. tostring(pid_cloud))
		end

		if ok_c and pid_cloud then
			grenade_smoke_vfx[#grenade_smoke_vfx + 1] = {
				world = world,
				pids = { pid_cloud },
				elapsed = 0,
				active_end = GRENADE_SMOKE_FADE_START,
				cleanup_end = GRENADE_SMOKE_DUR + GRENADE_SMOKE_FADE_TAIL,
				stopped = false,
			}

			return true
		end

		return false
	end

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
		--   在 gameobject_smoke_area 激活瞬间用 3 秒定制浓烟云团 effects/hb_grenade_smoke_cloud 替换原版 14 秒浓烟；
		--   3.0s 有效期满后调用 stop_spawning_particles 令散烟停发，主云团随内置透明度曲线在 3.0~3.9s 平滑淡出，4.8s 兜底清理。
		update_grenade_smoke_vfx(cur_world, dt)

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

		-- 客机端（及回放端）同步记录手持烟雾雷引爆坐标（使客机与回放也能准确区分手持烟雾雷与 12 秒烟雾炮击）
		if type(expc) == "table" and type(expc.update_slaves) == "function" and not rawget(expc, "_hb_bg_smoke_exps") then
			local orig_exp_us = expc.update_slaves

			expc.update_slaves = function(self, entities, dt, ...)
				if (active() or replay_visual_active()) and type(entities) == "table" then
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
		-- gameobject_smoke_area.unit 的 on_field_start 事件通过 C++ 内置 Flow 节点 0x0b 发射 14s 独立浓烟粒子（fef263ddb1c8a8a3），
		-- 不经过 FlowCallbacks 且 on_field_stop 仅删碰撞盒 c_triggerbox 不停粒子。
		-- 仅对手持烟雾雷生成的 gameobject_smoke_area 在激活瞬间生成 3s 定制浓烟云团 effects/hb_grenade_smoke_cloud（原版同源，
		-- 0.1~3.0s 维持浓烟、3.0~3.9s 平滑淡出）并跳过 on_field_start（保留原版物理球体与手雷引爆特效 wep_handgrenade_smoke）；
		-- 烟雾炮击不受影响保持 12~14s。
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
					local is_live = active()
					local is_rep = (not is_live) and replay_visual_active()

					if (is_live or is_rep) and type(entities) == "table" then
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table"
									and st.field_active and not st.field_was_active
									and unit_path_of(u):find("smoke_area") then
								local pos = nil
								local ok_pos, got_pos = pcall(function()
									return (type(st.position) == "table" and Vector3Aux.unbox(st.position)) or Unit.world_position(u, 0)
								end)

								if ok_pos then
									pos = got_pos
								end

								local is_grenade = (grenade_smoke_ttl[u] ~= nil)

								if not is_grenade and pos and is_near_recent_grenade_smoke(pos) then
									is_grenade = true

									if is_live then
										apply_grenade_smoke_duration(u)
									end
								end

								if is_grenade and pos and spawn_grenade_smoke_cloud(pos) then
									-- 3s 定制浓烟已成功生成：提前置 field_was_active = true 跳过原版 14s on_field_start，保留物理球体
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

		BG._bg_hc_pre = function(self, unit, ctx, command_name, data)
			if type(data) ~= "table" or not unit or not Unit.alive(unit) then
				return nil
			end
			local atk = data.attacker_unit or data.weapon_unit
			local up = (atk and Unit.alive(atk)) and unit_path_of(atk) or ""
			local replaced = false

			-- A) 长柄镰：随热量线性增伤 1.15x -> 1.85x（0% 热量 316/633 DPS -> 100% 满热 509/1018 DPS，与短刀/镰刀形成梯度分工）
			--    激光大炮：出伤速度 +25%（delta_time x 1.25）
			if up:find("wep_laserrifle_01") then
				data = shallow_copy(data)
				replaced = true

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
				replaced = true

				if type(data.delta_time) == "number" and data.delta_time > 0 then
					data.delta_time = data.delta_time * 1.25
				elseif type(data.power) == "number" then
					data.power = data.power * 1.25
				end
			end

			-- B) 电弧发射器 / 电弧霰弹枪：打拿盾军团士兵时绕过正面盾牌判定（angle_hit = math.pi 避开正面 140° 盾区）
			local is_arc_rifle = up:find("wep_arcrifle_01") ~= nil
			if is_arc_rifle or up:find("wep_arcshotgun_01") then
				local tp = unit_path_of(unit)
				if tp:find("cyborg_soldier_shield") then
					if not replaced then
						data = shallow_copy(data)
						replaced = true
					end
					data.angle_hit = math.pi
				end
			end

			local stun_tok = (is_arc_rifle or up:find("wep_bolt_action_01")) and (atk or true) or nil
			if replaced then
				return "data", data, stun_tok
			end
			if stun_tok ~= nil then
				return nil, nil, stun_tok
			end
			return nil
		end

		BG._bg_hc_post = function(self, unit, ctx, command_name, data, a6, orig_cm, stun_tok, ok)
			if not ok then return end
			-- C) 命中附加状态兜底（仅对敌军单位；激光大炮不再附带火焰附伤）
			if unit and Unit.alive(unit) and EntityAux.has_component(unit, "enemy") then
				local atk = stun_tok ~= true and stun_tok or nil
				add_status_safe(unit, "bullet_stun", atk, type(data) == "table" and data.owner_unit or nil)
			end
		end

		local bus = rawget(_G, "HellBoxBus")
		if type(bus) == "table" and type(bus.on_health_cmd) == "function" then
			bus.on_health_cmd("better_gear_hit", {
				order = 420,
				cmds = { do_damage = true },
				active = active,
				pre = BG._bg_hc_pre,
				post = BG._bg_hc_post,
			}, hc)
		else
			local orig = hc.command_master
			hc.command_master = function(self, unit, ctx, command_name, data, a6)
				if active() and command_name == "do_damage" then
					local act, nd, tok = BG._bg_hc_pre(self, unit, ctx, command_name, data)
					if act == "data" then data = nd end
					if tok ~= nil then
						local r1, r2, r3 = orig(self, unit, ctx, command_name, data, a6)
						BG._bg_hc_post(self, unit, ctx, command_name, data, a6, orig, tok, true)
						return r1, r2, r3
					end
				end
				return orig(self, unit, ctx, command_name, data, a6)
			end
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

				if unit and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table"
						and type(ctx.state.nearby_targets_callback) == "function" then
					local st = ctx.state
					local orig_cb = st.nearby_targets_callback
					local is_orb = unit_path_of(unit):find("orbital_strike") ~= nil
					-- 2026-12-18 防闪退：
					-- 1) 用弱值表持有 ctx.state（匹配原版 weak_reference(st)，避免 PhysX 异步回调闭包强引用泄漏已销毁状态）；
					-- 2) 必须在调用 orig_cb(actors) 之前先校验 Unit.alive(unit) 与 has_exploded / alive_timer，
					--    彻底杜绝激光/制导单位到期销毁下一帧 PhysX 异步回调触发原版 Unit.world_rotation(死单位) C++ 硬闪退。
					local st_ref = setmetatable({ st }, { __mode = "v" })

					st.nearby_targets_callback = function(actors)
						if not unit or not Unit.alive(unit) then
							return
						end

						local cur_st = st_ref[1]
						if type(cur_st) ~= "table" or cur_st.has_exploded then
							return
						end
						if type(cur_st.alive_timer) == "number" and cur_st.alive_timer <= 0 then
							return
						end

						pcall(orig_cb, actors)

						if not is_orb or not (active() or ctl_on("k13_orbital_hunt_on"))
								or not Unit.alive(unit) or cur_st.has_exploded then
							return
						end

						pcall(function()
							local hi = cur_st.homing_info
							local radius = (type(hi) == "table" and tonumber(hi.check_for_targets_radius)) or 15
							local r2 = radius * radius
							local lpos = cur_st.position and Vector3Aux.unbox(cur_st.position) or Unit.world_position(unit, 0)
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
							if type(cur_st.nearby_targets) == "table" then
								for _, eu in ipairs(cur_st.nearby_targets) do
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
								cur_st.target_unit = best_u
								cur_st.target_unit_health_state = EntityAux.state(best_u, "health")
								cur_st.has_target = true
								cur_st.dirty = true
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

			-- 2026-12-10 性能：每个制导实体是不是轨道炮只认一次（按 ctx.state 弱键缓存），不再每帧对每个实体
			-- pcall(Unit.get_data) 查路径；去掉每帧 { orig_um(...) } 结果表（原版 update_masters 定 3 参、无返回值）。
			BG._orb_kind = BG._orb_kind or setmetatable({}, { __mode = "k" })

			hc.update_masters = function(self, entities, dt, a1)
				local pre = nil

				if type(entities) == "table" and next(entities) ~= nil then
					local do_orb_steer = (active() or ctl_on("k13_orbital_hunt_on")) and type(dt) == "number" and dt > 0
					local orb_kind = BG._orb_kind
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil

						if u and type(st) == "table" and Unit.alive(u) then
							-- 2026-12-18 防闪退：独立于 custom_modifiers.lua 的纵深零向量护栏，
							-- 防止 rotate_with_velocity=false 的制导实体（含轨道激光）与高速目标重合时触发 Quaternion.look(0,0,0) C++ 崩溃
							local hi = st.homing_info
							if not st.has_exploded and type(hi) == "table" and not hi.rotate_with_velocity then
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
								if tu ~= nil and type(pos) == "table" and Unit.alive(tu) then
									local ok_tp, tpos = pcall(Unit.world_position, tu, 0)
									if ok_tp and tpos then
										local dx = (tpos.x or 0) - (pos.x or 0)
										local dy = (tpos.y or 0) - (pos.y or 0)
										if (dx * dx + dy * dy) < 4e-4 then
											pos.x = (pos.x or 0) - 0.03
										end
									end
								end
							end

							if do_orb_steer then
								local is_orb = orb_kind[st]

								if is_orb == nil then
									is_orb = unit_path_of(u):find("orbital_strike") ~= nil
									orb_kind[st] = is_orb
								end

								if is_orb and not st.has_exploded and st.target_unit
										and type(st.position) == "table" and type(st.velocity) == "table" then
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
				end

				local r1, r2 = orig_um(self, entities, dt, a1)

				if pre and (active() or ctl_on("k13_orbital_hunt_on")) then
					for u, old in pairs(pre) do
						local ctx = entities[u]
						local st = type(ctx) == "table" and ctx.state or nil

						if st and Unit.alive(u) and not st.has_exploded
								and not (type(st.alive_timer) == "number" and st.alive_timer <= 0)
								and st.target_unit then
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

				return r1, r2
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

	-- 14) 「更好的怪物平衡」全三族 N12～N15 威胁分预算制整队替换巡逻（随机人数 + 必带随机警报员 + 概率头目/重型 + 战力预算池）+ 同刷协同 + 防卡重甲：
	--     - 整队编组（人数区间随机 + 最低/最高威胁分预算窗口，既防全抽低级炮灰没压力，又防叠出过分超标肉盾队）：
	--         N12: 3~5 只 | 预算  7~12 分（中型头目 25% / 重型  0%）
	--         N13: 4~6 只 | 预算  9~15 分（中型头目 35% / 重型  0%）
	--         N14: 4~6 只 | 预算 10~18 分（中型头目 45% / 重型 15%）
	--         N15: 5~7 只 | 预算 13~21 分（中型头目 50% / 重型 25%）
	--         • 单位威胁分：炮灰/轻侦 1 分 · 常规战力 2 分 · 精锐中坚 3 分 · 刺钉/屠夫 4 分 · 中型头目 5 分 · 重型核 7 分；
	--         • 同屏安全帽（含排队缓存与在场存活单位）：巡逻中型头目与巡逻重型各自单人最多 1 只、多人(≥2人)最多 2 只，杜绝 10 秒内连刷多队扎堆；
	--         • 虫族：警报员(1~2只)=侦查虫/先驱虫/黑暗影者；头目=虫族指挥官(5)；重型=巨兽(7)；实战随从池=追踪虫(1)/武斗虫(2)/精英部队(3)/刺钉虫(4)
	--         • 生化人：警报员(1~2只)=榴弹班长(2)/带盾军团(3)；头目=巨型者(5)；重型=首领(7)；实战随从池=初始者(1)/畸形人(2)/生化兵(2)/复合人(2)/猎犬(2)/狂暴者(2)/屠夫(4)
	--                   - 步兵战车专属巡逻（cyborg_ifv_scoutgroup）严格保持原版 max_spawned=1，坦克(7)配随机护卫（N12~13 0~2 只 / N14~15 1~2 只中坚步兵）；
	--         • 光能者：警报员(1~2只)=看守者(2)/黑曜石(2)；头目=幻光大师(5)；重型=光能决策者(7)；实战随从池=学徒(2)/三脚电械(2)/光猎者(2)/精英步行者(3)/护盾光猎(3)/光弃者(3)
	--     - 编组同刷协同 & 相互掩护（解决单怪/快侦察与新增精锐脱节、巨型者原地罚站等问题）：
	--         1) 反转 SpawnManager.get_spawn_points 射线队列并收紧采样半径至 1.0~1.15m，让整支巡逻队优先从中心与内环同点刷出；
	--         2) 增强巡逻由房主本地持有 AI（不迁移到未装 Mod 客机），保证联机全员看到一致的紧密巡逻与掩护阵型；
	--         3) 修复原版 CyborgHulkStateWander.update 忽略 target_patrol 导致巨型者不随巡逻队移动的缺陷；
	--         4) 巡逻阶段全队同步起步行进、统一编队移速与共享路点，并带弹性队列牵引（领跑减速等候 / 掉队加速归队）；
	--         5) 任意成员真实发现可见目标或拉起警报时（兼容忍者真消音与烟雾隐身），立即解限并同步全队仇恨，实现紧密相互掩护。
	--     - 防卡重甲双保险：
	--         1) 复用 HellBoxControls.add_spawn_layer_contrib -> SpawnRulesMod 同步抬高全局与警报上限（N12=30 / N13=33 / N14=38 / N15=42），
	--            使警报与重甲恒定享有 15～18 个净空位（高于原版 7～10），且不覆盖 K19/数据页更高上限；
	--         2) 在 PatrolManager.spawn_patrol 内临时替换 EnemyGroupSettings[info]（零污染警报波次），
	--            且当 EncounterManager 存在活跃/排队警报波次且场上敌军已逼近上限（>= cap - 10）时主动让路跳过巡逻刷新。
	local PATROL_UNIT_SCORE = {
		-- 虫族
		["characters/bug_scout/bug_scout"] = 1,
		["characters/bug_scout_jumping/bug_scout_jumping"] = 1,
		["characters/bug_stalker/bug_stalker"] = 1,
		["characters/bug_hls/bug_hls"] = 2,
		["characters/bug_warrior/bug_warrior"] = 2,
		["characters/bug_warrior/bug_warrior_elite"] = 3,
		["characters/bug_impaler/bug_impaler"] = 4,
		["characters/bug_warrior/bug_warrior_commander"] = 5,
		["characters/bug_tank/bug_tank_heavy"] = 7,
		-- 生化人
		["characters/cyborg_initiate/cyborg_initiate"] = 1,
		["characters/cyborg_initiate/cyborg_initiate_elite"] = 2,
		["characters/cyborg_soldier/cyborg_soldier"] = 2,
		["characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher"] = 2,
		["characters/cyborg_soldier_cannon/cyborg_soldier_cannon"] = 2,
		["characters/cyborg_dog/cyborg_dog_01"] = 2,
		["characters/cyborg_berserker/cyborg_berserker"] = 2,
		["characters/cyborg_soldier_shield/cyborg_soldier_shield"] = 3,
		["characters/cyborg_berserker/cyborg_berserker_elite"] = 4,
		["characters/cyborg_hulk/cyborg_hulk"] = 5,
		["characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate"] = 7,
		["characters/cyborg_ifv/cyborg_ifv"] = 7,
		-- 光能者
		["characters/illuminate_observer/illuminate_observer"] = 1,
		["characters/illuminate_observer/illuminate_observer_elite"] = 2,
		["characters/illuminate_observer/illuminate_observer_obsidian"] = 2,
		["characters/illuminate_apprentice/illuminate_apprentice"] = 2,
		["characters/illuminate_tripod/illuminate_tripod"] = 2,
		["characters/illuminate_hunter/illuminate_hunter"] = 2,
		["characters/illuminate_tripod/illuminate_tripod_elite"] = 3,
		["characters/illuminate_hunter/illuminate_hunter_elite"] = 3,
		["characters/illuminate_trickster/illuminate_trickster"] = 3,
		["characters/illuminate_illusionist/illuminate_illusionist"] = 5,
		["characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate"] = 7,
	}

	BG.PATROL_UNIT_SCORE = PATROL_UNIT_SCORE

	local PATROL_ELITE_SPEC = {
		bugs = {
			alarmer_min = 1,
			alarmer_max = 2,
			alarmers = {
				"characters/bug_scout/bug_scout",
				"characters/bug_scout_jumping/bug_scout_jumping",
				"characters/bug_hls/bug_hls",
			},
			leader = "characters/bug_warrior/bug_warrior_commander",
			heavy = "characters/bug_tank/bug_tank_heavy",
			pool = {
				"characters/bug_stalker/bug_stalker",
				"characters/bug_warrior/bug_warrior",
				"characters/bug_warrior/bug_warrior_elite",
				"characters/bug_impaler/bug_impaler",
			},
		},
		cyborgs = {
			alarmer_min = 1,
			alarmer_max = 2,
			alarmers = {
				"characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher",
				"characters/cyborg_soldier_shield/cyborg_soldier_shield",
			},
			leader = "characters/cyborg_hulk/cyborg_hulk",
			heavy = "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate",
			pool = {
				"characters/cyborg_initiate/cyborg_initiate",
				"characters/cyborg_initiate/cyborg_initiate_elite",
				"characters/cyborg_soldier/cyborg_soldier",
				"characters/cyborg_soldier_cannon/cyborg_soldier_cannon",
				"characters/cyborg_dog/cyborg_dog_01",
				"characters/cyborg_berserker/cyborg_berserker",
				"characters/cyborg_berserker/cyborg_berserker_elite",
			},
		},
		illuminates = {
			alarmer_min = 1,
			alarmer_max = 2,
			alarmers = {
				"characters/illuminate_observer/illuminate_observer_elite",
				"characters/illuminate_observer/illuminate_observer_obsidian",
			},
			leader = "characters/illuminate_illusionist/illuminate_illusionist",
			heavy = "characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate",
			pool = {
				"characters/illuminate_apprentice/illuminate_apprentice",
				"characters/illuminate_tripod/illuminate_tripod",
				"characters/illuminate_tripod/illuminate_tripod_elite",
				"characters/illuminate_hunter/illuminate_hunter",
				"characters/illuminate_hunter/illuminate_hunter_elite",
				"characters/illuminate_trickster/illuminate_trickster",
			},
		},
	}

	BG.PATROL_ELITE_SPEC = PATROL_ELITE_SPEC

	local eb_patrol_cohorts = {}
	local eb_unit_cohort = {}
	local eb_patrol_tracked = {}
	local _coh_ux = {}
	local _coh_uy = {}
	local _coh_st = {}
	local _coh_ei = {}
	local _coh_ok = {}

	local function enemy_patrol_tier(diff)
		local d = math.floor(tonumber(diff) or 0)

		if d < 12 then
			return nil
		end

		-- 返回: min_size, max_size, patrol_bonus, want_cap, leader_prob, heavy_prob, min_score, max_score
		if d == 12 then
			return 3, 5, 4, 30, 0.25, 0, 7, 12
		elseif d == 13 then
			return 4, 6, 6, 33, 0.35, 0, 9, 15
		elseif d == 14 then
			return 4, 6, 7, 36, 0.45, 0.15, 10, 18
		end

		return 5, 7, 9, 40, 0.50, 0.25, 13, 21
	end

	BG.patrol_tier = enemy_patrol_tier

	local function eb_patrol_now()
		local app = rawget(_G, "Application")

		return (type(app) == "table" and type(app.time_since_launch) == "function") and app.time_since_launch() or 0
	end

	local function eb_patrol_special_cap(state)
		local n = 0

		if type(state) == "table" then
			if type(state.get_active_players) == "function" then
				local ok_ap, act = pcall(state.get_active_players, state)

				if ok_ap and type(act) == "table" then
					n = #act
				end
			elseif type(state.players) == "table" then
				for _, p in pairs(state.players) do
					if type(p) == "table" and (p.player_go ~= nil or p.joined == true or p._test_active == true) then
						n = n + 1
					end
				end
			end
		end

		return (n >= 2) and 2 or 1
	end

	local function eb_unit_matches_path(u, m_path, target_path)
		if type(target_path) ~= "string" then
			return false
		end

		if m_path == target_path then
			return true
		end

		local ea = rawget(_G, "EntityAux")

		if type(ea) == "table" and type(ea.settings) == "function" then
			local ok, s = pcall(ea.settings, u, "enemy")

			if ok and type(s) == "table" then
				local sp = s.unit_path or s.settings_path or s.name

				if sp == target_path then
					return true
				end
			end
		end

		return false
	end

	local function eb_count_active_special(kind)
		local now = eb_patrol_now()
		local ea = rawget(_G, "EntityAux")
		local ea_state = type(ea) == "table" and type(ea.state) == "function" and ea.state or nil
		local count = 0

		for i = #eb_patrol_tracked, 1, -1 do
			local rec = eb_patrol_tracked[i]
			local alive = false

			if type(rec) == "table" then
				if type(rec.patrol) == "table" and rec.patrol.spawned == false then
					alive = false
				elseif type(rec.units) == "table" then
					for j = #rec.units, 1, -1 do
						local u = rec.units[j]
						local ok_u = u and Unit and type(Unit.alive) == "function" and Unit.alive(u)

						if ok_u and ea_state then
							local ok_h, hst = pcall(ea_state, u, "health")

							if ok_h and type(hst) == "table" and hst.is_dead == true then
								ok_u = false
							end
						end

						if ok_u then
							alive = true
						else
							table.remove(rec.units, j)
						end
					end
				else
					-- 仍在射线排队中（尚未触发 on_group_done）：6 秒内占位防止 10 秒连刷绕过上限
					alive = (now <= 0) or ((rec.queued_t or 0) <= 0) or ((now - rec.queued_t) <= 6.0)
				end
			end

			if alive then
				if rec.kind == kind then
					count = count + 1
				end
			else
				table.remove(eb_patrol_tracked, i)
			end
		end

		return count
	end

	local function eb_bind_patrol_special_units(patrol, group)
		if type(patrol) ~= "table" or type(group) ~= "table" or type(group.members) ~= "table" then
			return
		end

		for i = #eb_patrol_tracked, 1, -1 do
			local rec = eb_patrol_tracked[i]

			if type(rec) == "table" and rec.patrol == patrol and rec.units == nil then
				local matched = {}
				local fallback = {}

				for j = 1, #group.members do
					local m = group.members[j]
					local u = type(m) == "table" and m.unit

					if u and Unit and type(Unit.alive) == "function" and Unit.alive(u) then
						fallback[#fallback + 1] = u

						if eb_unit_matches_path(u, m.unit_path, rec.path) then
							matched[#matched + 1] = u
						end
					end
				end

				if #matched > 0 then
					rec.units = matched
				elseif #fallback > 0 then
					rec.units = fallback
				else
					table.remove(eb_patrol_tracked, i)
				end
			end
		end
	end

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
		state = state or game_state()

		if type(state) == "table" then
			if state.provinggrounds_seed and state.provinggrounds_seed ~= 0 then
				return false
			end

			local gl = state.generated_level

			if type(gl) == "table" then
				-- 区分真正的新兵训练营（tutorial / tutorial_droids）与 HellBox 自由选图（Autohost 带 is_training=true 但为正常三族任务）
				if gl.mission_type_name == "tutorial" or gl.enemy == "tutorial_droids" then
					return false
				end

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

				if state.is_training == true and state.planet_name ~= "Autohost" and not PATROL_ELITE_SPEC[gl.enemy] then
					return false
				end

				return true
			end

			if state.is_training == true then
				return false
			end
		end

		if type(pm) == "table" and type(pm.level) == "table" then
			if pm.level.mission_type_name == "tutorial" or pm.level.enemy == "tutorial_droids" then
				return false
			end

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
			pm._hb_eb_orig_patrol_cap = pm._hb_mix_orig_patrol_cap or pm.max_num_patrol_units
		end

		local race = pm.mission_enemy
		local diff = current_mission_difficulty(state, pm)
		local mix_cap = tonumber(pm._hb_mix_patrol_cap) or 0
		local want = pm._hb_eb_orig_patrol_cap

		if is_regular_mission_state(state, pm) then
			local cp, ct = type(BG._custom_patrol_for) == "function" and BG._custom_patrol_for(race, diff) or nil, nil

			if cp then
				_, ct = BG._custom_patrol_for(race, diff)
				if ct and (ct.patrol_bonus or 0) > 0 then
					want = pm._hb_eb_orig_patrol_cap + ct.patrol_bonus
				end
			elseif enemy_active() and PATROL_ELITE_SPEC[race] then
				local _, _, patrol_bonus = enemy_patrol_tier(diff)
				if patrol_bonus then
					want = pm._hb_eb_orig_patrol_cap + patrol_bonus
				end
			end
		end

		if mix_cap > want then
			want = mix_cap
		end

		if pm.max_num_patrol_units ~= want then
			pm.max_num_patrol_units = want
		end
	end

	local function register_enemy_balance_spawn_cap()
		local C = rawget(_G, "HellBoxControls")

		if type(C) ~= "table" or type(C.add_spawn_layer_contrib) ~= "function" or BG._spawn_cap_reg then
			return
		end

		C.add_spawn_layer_contrib("better_enemy_balance_cap", function(layer, state)
			local pm = type(state) == "table" and state.patrol_manager or nil
			if not is_regular_mission_state(state, pm) then
				return
			end

			local diff = current_mission_difficulty(state, pm)
			local race = type(pm) == "table" and pm.mission_enemy or nil
			local want_cap = nil

			if type(BG._custom_patrol_for) == "function" then
				local _, ct = BG._custom_patrol_for(race, diff)
				if type(ct) == "table" and ct.want_cap then
					want_cap = ct.want_cap
				end
			end

			if not want_cap and enemy_active() then
				local _, _, _, eb_cap = enemy_patrol_tier(diff)
				want_cap = eb_cap
			end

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

	-- 巡逻编组协同辅助：统一读取/写入 Vector3Aux 打包坐标（零额外表分配），兼顾引擎与离线单测环境
	local function get_boxed_xy(tbl)
		if type(tbl) ~= "table" then
			return nil, nil
		end

		local v3a = rawget(_G, "Vector3Aux")

		if type(v3a) == "table" and type(v3a.unbox) == "function" then
			local ok, v = pcall(v3a.unbox, tbl)

			if ok and v then
				return v.x or v[1], v.y or v[2]
			end
		end

		if type(tbl[1]) == "number" and type(tbl[2]) == "number" then
			return tbl[1], tbl[2]
		end

		if type(tbl.x) == "number" and type(tbl.y) == "number" then
			return tbl.x, tbl.y
		end

		return nil, nil
	end

	local function set_boxed_xy(st, field, x, y)
		local tbl = st[field]

		if type(tbl) ~= "table" then
			tbl = { 0, 0, 0 }
			st[field] = tbl
		end

		local v3a = rawget(_G, "Vector3Aux")
		local v3 = rawget(_G, "Vector3")

		if type(v3a) == "table" and type(v3a.box) == "function" and v3 then
			v3a.box(tbl, v3(x, y, 0))
		elseif tbl.x ~= nil or tbl.y ~= nil then
			tbl.x = x
			tbl.y = y
			tbl.z = 0
		else
			tbl[1] = x
			tbl[2] = y
			tbl[3] = 0
		end
	end

	local function is_ninja_recently_hit(unit)
		local rec = ninja_sneak_rec[unit]

		if type(rec) ~= "table" then
			return false
		end

		local app = rawget(_G, "Application")
		local now = (type(app) == "table" and type(app.time_since_launch) == "function") and app.time_since_launch() or 0

		return (now - (rec.last_t or 0)) <= 4.0
	end

	local function is_target_visible_for_patrol(tgt)
		if not tgt or not Unit or type(Unit.alive) ~= "function" or not Unit.alive(tgt) then
			return false
		end

		local ea = rawget(_G, "EntityAux")

		if type(ea) == "table" and type(ea.has_component) == "function" and ea.has_component(tgt, "enemy_target") then
			local ets = type(ea.state) == "function" and ea.state(tgt, "enemy_target")

			if type(ets) == "table" and ets.targetable == false then
				return false
			end
		end

		return true
	end

	local function dissolve_patrol_cohort(ci, entities)
		local cohort = eb_patrol_cohorts[ci]

		if type(cohort) ~= "table" then
			return
		end

		local members = cohort.members

		if type(members) == "table" then
			for i = 1, #members do
				local u = members[i]

				if u ~= nil then
					if eb_unit_cohort[u] == cohort then
						eb_unit_cohort[u] = nil
					end

					local ctx = type(entities) == "table" and entities[u]
					local est = type(ctx) == "table" and ctx.state

					if type(est) == "table" and est._hb_cohort_speed ~= nil then
						est._hb_cohort_speed = nil

						local ei = type(ctx.settings) == "table" and ctx.settings.enemy_info

						if type(ei) == "table" and not est.target_unit and est.patroling then
							est.wanted_speed = ei.patrol_speed or (type(ei.movement_speed) == "number" and ei.movement_speed * 0.5) or est.wanted_speed
						end
					end
				end
			end
		end

		local last = #eb_patrol_cohorts

		if ci ~= last then
			eb_patrol_cohorts[ci] = eb_patrol_cohorts[last]
		end

		eb_patrol_cohorts[last] = nil
	end

	local function register_eb_patrol_cohort(patrol, group, level)
		if type(patrol) ~= "table" or type(group) ~= "table" or type(group.members) ~= "table" then
			return
		end

		local members = {}

		for i = 1, #group.members do
			local m = group.members[i]
			local u = type(m) == "table" and m.unit

			if u and Unit and type(Unit.alive) == "function" and Unit.alive(u) then
				members[#members + 1] = u
			end
		end

		if #members < 2 then
			return
		end

		local dx, dy = get_boxed_xy(patrol.direction)

		if type(dx) == "number" and type(dy) == "number" then
			local len = math.sqrt(dx * dx + dy * dy)

			if len > 1e-4 then
				dx = dx / len
				dy = dy / len
			else
				dx, dy = 1, 0
			end
		else
			dx, dy = 1, 0
		end

		local cohort = {
			patrol = patrol,
			level = level,
			members = members,
			dir_x = dx,
			dir_y = dy,
			dest_x = nil,
			dest_y = nil,
			base_speed = nil,
		}

		eb_patrol_cohorts[#eb_patrol_cohorts + 1] = cohort

		for i = 1, #members do
			eb_unit_cohort[members[i]] = cohort
		end
	end

	local function update_eb_patrol_cohorts(entities)
		local nc = #eb_patrol_cohorts

		if nc == 0 then
			return
		end

		if not enemy_active() then
			for ci = nc, 1, -1 do
				dissolve_patrol_cohort(ci, entities)
			end

			return
		end

		local sc = rawget(_G, "StatusComponent")
		local sc_has = type(sc) == "table" and type(sc.is_status_enabled) == "function" and sc.is_status_enabled or nil
		local ea = rawget(_G, "EntityAux")
		local qcm = type(ea) == "table" and type(ea.queue_command_master) == "function" and ea.queue_command_master or nil

		for ci = nc, 1, -1 do
			local cohort = eb_patrol_cohorts[ci]
			local members = cohort.members
			local alive_n = 0
			local engage_tgt = nil
			local alert_triggered = false
			local any_spawning = false

			-- 1) 压缩存活列表并检查是否已遇敌/警报或仍在出场硬直中
			for i = 1, #members do
				local u = members[i]
				local ctx = u and entities[u]
				local est = type(ctx) == "table" and ctx.state

				if u and Unit.alive(u) and type(est) == "table"
						and not (type(est.health_state) == "table" and est.health_state.is_dead) then
					alive_n = alive_n + 1
					members[alive_n] = u
					_coh_st[alive_n] = est
					_coh_ei[alive_n] = type(ctx.settings) == "table" and ctx.settings.enemy_info or nil

					if (tonumber(est.spawn_timer) or 0) > 0 then
						any_spawning = true
					end

					if not engage_tgt and est.target_unit and is_target_visible_for_patrol(est.target_unit)
							and not is_ninja_recently_hit(u) then
						engage_tgt = est.target_unit
					end

					if est.alerted == true then
						alert_triggered = true

						if not engage_tgt then
							local cand = est.closest_player_unit or est.closest_target_unit

							if cand and is_target_visible_for_patrol(cand) then
								engage_tgt = cand
							end
						end
					end
				else
					if u ~= nil and eb_unit_cohort[u] == cohort then
						eb_unit_cohort[u] = nil
					end
				end
			end

			for i = alive_n + 1, #members do
				members[i] = nil
			end

			if alive_n < 2 then
				dissolve_patrol_cohort(ci, entities)
			elseif engage_tgt or alert_triggered then
				-- 2) 任意成员真实发现潜兵或拉警报：立刻解除巡逻控速并同步全队仇恨（相互掩护）
				local aggro_data = engage_tgt and { unit = engage_tgt, owner_unit = engage_tgt, damage = 1 } or nil

				for i = 1, alive_n do
					local u = members[i]
					local est = _coh_st[i]
					local ei = _coh_ei[i]

					est._hb_cohort_speed = nil

					if type(ei) == "table" and not est.target_unit then
						est.wanted_speed = ei.movement_speed or ei.patrol_speed or est.wanted_speed
					end

					if aggro_data and qcm and not est.target_unit and not is_ninja_recently_hit(u) then
						qcm(u, "enemy", "aggro", aggro_data)
					end
				end

				dissolve_patrol_cohort(ci, entities)
			else
				-- 3) 首次计算全队统一巡逻基速：取原巡逻快兵巡逻速与最慢精锐奔跑速 0.95x 的较小值，兼顾步调一致与动作自然
				if cohort.base_speed == nil then
					local max_ps = 0
					local min_ms = nil

					for i = 1, alive_n do
						local ei = _coh_ei[i]

						if type(ei) == "table" then
							local ms = tonumber(ei.movement_speed)
							local ps = tonumber(ei.patrol_speed) or (ms and ms * 0.5)

							if ps and ps > max_ps then
								max_ps = ps
							end

							if ms and (min_ms == nil or ms < min_ms) then
								min_ms = ms
							end
						end
					end

					if max_ps <= 0 then
						max_ps = 2.8
					end

					local spd = min_ms and math.min(max_ps, min_ms * 0.95) or max_ps

					cohort.base_speed = math.max(1.8, spd)
				end

				if any_spawning then
					-- 4) 同刷同步起步：等待全部成员结束出场动画再一同迈步
					for i = 1, alive_n do
						local est = _coh_st[i]

						if (tonumber(est.spawn_timer) or 0) <= 0 then
							est.wanted_speed = 0
							est._hb_cohort_speed = 0
						end
					end
				else
					-- 5) 计算全队质心与共享巡逻路点，避免任意成员提前清掉 target_patrol 各自乱走
					local cx, cy = 0, 0
					local valid_pos = 0

					for i = 1, alive_n do
						local p = Unit.world_position(members[i], 0)
						local px = p and (p.x or p[1])
						local py = p and (p.y or p[2])

						if type(px) == "number" and type(py) == "number" then
							_coh_ux[i] = px
							_coh_uy[i] = py
							_coh_ok[i] = true
							cx = cx + px
							cy = cy + py
							valid_pos = valid_pos + 1
						else
							_coh_ok[i] = false
						end
					end

					if valid_pos >= 2 then
						cx = cx / valid_pos
						cy = cy / valid_pos

						if cohort.dest_x == nil then
							for i = 1, alive_n do
								local tx, ty = get_boxed_xy(_coh_st[i].target_patrol)

								if type(tx) == "number" and type(ty) == "number" and (tx ~= 0 or ty ~= 0) then
									cohort.dest_x = tx
									cohort.dest_y = ty
									break
								end
							end

							if cohort.dest_x == nil then
								cohort.dest_x = cx + cohort.dir_x * 40
								cohort.dest_y = cy + cohort.dir_y * 40
							end
						end

						local ddx = cohort.dest_x - cx
						local ddy = cohort.dest_y - cy
						local ddist2 = ddx * ddx + ddy * ddy

						-- 在距路点 12m 时提前续推下一点（早于原版 EnemyUtility.wander 的 10m 清空阈值）
						if ddist2 < 144 then
							local nx = cx + cohort.dir_x * 35
							local ny = cy + cohort.dir_y * 35
							local lvl = cohort.level
							local v3 = rawget(_G, "Vector3")

							if type(lvl) == "table" and type(lvl.get_closest_position_on_level) == "function" and v3 then
								local ok_cl, cl = pcall(lvl.get_closest_position_on_level, lvl, v3(nx, ny, 0))

								if ok_cl and cl then
									local clx = cl.x or cl[1]
									local cly = cl.y or cl[2]

									if type(clx) == "number" and type(cly) == "number" then
										local rdx = clx - cx
										local rdy = cly - cy

										if (rdx * rdx + rdy * rdy) < 196 then
											-- 贴近地图边缘：全队同步转向 135° 折返地图内侧
											local odx, ody = cohort.dir_x, cohort.dir_y

											cohort.dir_x = odx * -0.7071 - ody * 0.7071
											cohort.dir_y = odx * 0.7071 + ody * -0.7071
											nx = cx + cohort.dir_x * 35
											ny = cy + cohort.dir_y * 35

											local ok_cl2, cl2 = pcall(lvl.get_closest_position_on_level, lvl, v3(nx, ny, 0))

											if ok_cl2 and cl2 then
												nx = cl2.x or cl2[1] or nx
												ny = cl2.y or cl2[2] or ny
											end
										else
											nx, ny = clx, cly
										end
									end
								end
							end

							cohort.dest_x = nx
							cohort.dest_y = ny
							ddx = nx - cx
							ddy = ny - cy
							ddist2 = ddx * ddx + ddy * ddy
						end

						local ddist = math.sqrt(ddist2)
						local hx, hy = cohort.dir_x, cohort.dir_y

						if ddist > 1e-4 then
							hx = ddx / ddist
							hy = ddy / ddist
							cohort.dir_x = hx
							cohort.dir_y = hy
						end

						local base_spd = cohort.base_speed

						-- 6) 弹性队形速度与共享转向：领跑减速等队友，掉队加速归队并向质心靠拢
						for i = 1, alive_n do
							if _coh_ok[i] then
								local u = members[i]
								local est = _coh_st[i]
								local ei = _coh_ei[i]
								local downed = type(est.health_state) == "table" and est.health_state.is_downed == true
								local stunned = sc_has and sc_has(u, "stun") == true

								if not downed and not stunned then
									local rx = _coh_ux[i] - cx
									local ry = _coh_uy[i] - cy
									local along = rx * hx + ry * hy
									local dist_c = math.sqrt(rx * rx + ry * ry)
									local member_ms = (type(ei) == "table" and tonumber(ei.movement_speed)) or (base_spd * 1.45)
									local spd = base_spd

									if along > 5.0 or (dist_c > 7.0 and along > 2.0) then
										spd = base_spd * 0.20
									elseif along > 2.2 then
										spd = base_spd * 0.55
									elseif along < -2.5 or dist_c > 5.5 then
										spd = math.min(member_ms, base_spd * 1.45)
									end

									est.patroling = true
									est.wanted_speed = spd
									est._hb_cohort_speed = spd
									est.target_radius = 10

									if dist_c > 4.5 or along < -2.5 then
										set_boxed_xy(est, "target_patrol", cx + hx * 4.0, cy + hy * 4.0)
									else
										set_boxed_xy(est, "target_patrol", cohort.dest_x, cohort.dest_y)
									end
								end
							end
						end
					end
				end
			end
		end
	end

	local function hook_enemy_balance_patrols()
		register_enemy_balance_spawn_cap()

		-- 1) 修复原版 CyborgHulkStateWander 忽略 target_patrol 导致巨型者原地不动的问题
		local hw = rawget(_G, "CyborgHulkStateWander")

		if type(hw) == "table" and type(hw.update) == "function" and not rawget(hw, "_hb_bg_eb_hw") then
			local orig_hw = hw.update

			hw.update = function(unit, context, dt, enemy_comp)
				orig_hw(unit, context, dt, enemy_comp)

				if (not enemy_active() and not (type(BG._has_custom_patrol) == "function" and BG._has_custom_patrol())) or type(context) ~= "table" then
					return
				end

				local st = context.state

				if type(st) == "table" and st.current_state == hw and st.patroling and not st.target_unit then
					local eu = rawget(_G, "EnemyUtility")

					if type(eu) == "table" and type(eu.wander) == "function" then
						eu.wander(unit, dt, enemy_comp, st, context.settings)
					end

					if type(st._hb_cohort_speed) == "number" then
						st.wanted_speed = st._hb_cohort_speed
					end
				end
			end

			hw._hb_bg_eb_hw = true
		end

		-- 2) SpawnManager 紧密同点刷出（反转射线队列优先用中心与内环）+ 增强巡逻由房主本地持有 AI
		local sm = rawget(_G, "SpawnManager")

		if type(sm) == "table" then
			if type(sm.queue_group_spawn) == "function" and not rawget(sm, "_hb_bg_eb_qgs") then
				local orig_qgs = sm.queue_group_spawn

				sm.queue_group_spawn = function(self, pos, group_info, cb_obj, cb_param, setup_info, spawn_delay, migrate_peer)
					if (enemy_active() or (type(BG._has_custom_patrol) == "function" and BG._has_custom_patrol())) and type(cb_param) == "table" and cb_param._hb_eb_enhanced == true then
						migrate_peer = nil
					end

					return orig_qgs(self, pos, group_info, cb_obj, cb_param, setup_info, spawn_delay, migrate_peer)
				end

				sm._hb_bg_eb_qgs = true
			end

			if type(sm.get_spawn_points) == "function" and not rawget(sm, "_hb_bg_eb_gsp") then
				local orig_gsp = sm.get_spawn_points

				sm.get_spawn_points = function(self, pos, radius, group)
					local cb_p = type(group) == "table" and group.callback_param
					local is_eb = (enemy_active() or (type(BG._has_custom_patrol) == "function" and BG._has_custom_patrol())) and type(cb_p) == "table" and cb_p._hb_eb_enhanced == true
					local max_r = (is_eb and cb_p._hb_eb_has_heavy) and 1.15 or 1.0
					local use_r = (is_eb and type(radius) == "number" and radius > max_r) and max_r or radius
					local r1, r2 = orig_gsp(self, pos, use_r, group)

					if is_eb and type(group.queued_raycasts) == "table" then
						-- group_raycast_queued 用 remove_end 从队尾取点；反转后先取中心与内环，让全队紧密同点出生
						local qr = group.queued_raycasts
						local n = #qr
						local i, j = 1, n

						while i < j do
							qr[i], qr[j] = qr[j], qr[i]
							i = i + 1
							j = j - 1
						end
					end

					return r1, r2
				end

				sm._hb_bg_eb_gsp = true
			end
		end

		-- 3) EnemyComponent.update_masters 协同巡逻队列更新（无增强巡逻时 O(1) 零开销直通）
		local ec = rawget(_G, "EnemyComponent")

		if type(ec) == "table" and type(ec.update_masters) == "function" and not rawget(ec, "_hb_bg_eb_um") then
			local orig_um = ec.update_masters

			ec.update_masters = function(self, entities, dt)
				if #eb_patrol_cohorts > 0 and type(entities) == "table" then
					update_eb_patrol_cohorts(entities)
				end

				return orig_um(self, entities, dt)
			end

			ec._hb_bg_eb_um = true
		end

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

						local sz_min, sz_max, _, want_cap, leader_p, heavy_p, sc_min, sc_max = enemy_patrol_tier(difficulty)

						log("enemy_balance_patrols: armed N" .. tostring(difficulty) .. " " .. tostring(enemy_race)
							.. " patrols (" .. tostring(sz_min) .. "~" .. tostring(sz_max) .. " units, score="
							.. tostring(sc_min) .. "~" .. tostring(sc_max) .. ", leader="
							.. tostring(math.floor((leader_p or 0) * 100 + 0.5)) .. "%, heavy="
							.. tostring(math.floor((heavy_p or 0) * 100 + 0.5)) .. "%, patrol_cap="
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

		if type(pm.on_group_done) == "function" and not rawget(pm, "_hb_bg_eb_patrol_ogd") then
			local orig_ogd = pm.on_group_done

			pm.on_group_done = function(self, group, patrol)
				local r1, r2 = orig_ogd(self, group, patrol)

				if (enemy_active() or (type(BG._has_custom_patrol) == "function" and BG._has_custom_patrol())) and type(patrol) == "table" and patrol._hb_eb_enhanced == true then
					eb_bind_patrol_special_units(patrol, group)
					register_eb_patrol_cohort(patrol, group, type(self) == "table" and self.level or nil)
				end

				return r1, r2
			end

			pm._hb_bg_eb_patrol_ogd = true
		end

		if type(pm.spawn_patrol) == "function" and not rawget(pm, "_hb_bg_eb_patrol_sp") then
			local orig_sp = pm.spawn_patrol

			pm.spawn_patrol = function(self, patrol, ...)
				local st = game_state()
				local has_cp = type(BG._has_custom_patrol) == "function" and BG._has_custom_patrol()

				if (not enemy_active() and not has_cp) or type(self) ~= "table" or not is_regular_mission_state(st, self) then
					return orig_sp(self, patrol, ...)
				end

				local diff = current_mission_difficulty(st, self)

				if diff < 12 then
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

				-- 三族混编兼容：优先按当前巡逻组首个单位路径识别实际阵营，确保外族巡逻队刷对应阵营精英领队与随机池
				local race = self.mission_enemy
				local first_u = old.units[1]
				local up = type(first_u) == "table" and first_u.unit_path or nil

				if type(up) == "string" then
					if up:sub(1, 15) == "characters/bug_" then
						race = "bugs"
					elseif up:sub(1, 18) == "characters/cyborg_" then
						race = "cyborgs"
					elseif up:sub(1, 22) == "characters/illuminate_" then
						race = "illuminates"
					end
				end

				local cp, ct = nil, nil
				if has_cp and type(BG._custom_patrol_for) == "function" then
					cp, ct = BG._custom_patrol_for(race, diff)
				end

				local new_units = {}
				local existing_paths = {}

				for i, u in ipairs(old.units) do
					new_units[i] = u

					if type(u) == "table" and type(u.unit_path) == "string" then
						existing_paths[u.unit_path] = true
					end
				end

				local added = false
				local has_heavy = false
				local want_cohesion = true
				local picked_leader_path = nil
				local picked_heavy_path = nil

				if cp and ct then
					want_cohesion = (cp.cohesion ~= false)

					for i = 1, #(ct.fixed or {}) do
						local fx = ct.fixed[i]

						if fx and fx.amount > 0 and can_get_unit_path(fx.path) then
							new_units[#new_units + 1] = { unit_path = fx.path, amount = fx.amount }
							added = true
							if fx.heavy then
								has_heavy = true
							end
						end
					end

					local rand_n = ct.rand or 0
					if rand_n > 0 and type(cp.pool) == "table" and #cp.pool > 0 then
						local candidates = {}
						local no_dup = (cp.no_dup ~= false)

						for i = 1, #cp.pool do
							local pe = cp.pool[i]
							if pe and (not no_dup or not existing_paths[pe.path]) and can_get_unit_path(pe.path) then
								candidates[#candidates + 1] = pe
							end
						end

						if #candidates == 0 then
							for i = 1, #cp.pool do
								local pe = cp.pool[i]
								if pe and can_get_unit_path(pe.path) then
									candidates[#candidates + 1] = pe
								end
							end
						end

						if #candidates > 0 then
							local picked_order = {}
							local picked_counts = {}

							for _ = 1, rand_n do
								local pe = candidates[math.random(1, #candidates)]
								local p = pe.path

								if pe.heavy then
									has_heavy = true
								end

								if not picked_counts[p] then
									picked_counts[p] = 1
									picked_order[#picked_order + 1] = p
								else
									picked_counts[p] = picked_counts[p] + 1
								end
							end

							for i = 1, #picked_order do
								local p = picked_order[i]

								new_units[#new_units + 1] = { unit_path = p, amount = picked_counts[p] }
								added = true
							end
						end
					end
				elseif enemy_active() then
					local sz_min, sz_max, _, _, leader_prob, heavy_prob, min_score, max_score = enemy_patrol_tier(diff)
					local spec = sz_min ~= nil and PATROL_ELITE_SPEC[race] or nil

					if not spec then
						return orig_sp(self, patrol, ...)
					end

					-- 整队替换：清空原巡逻列表，按「随机人数 + 威胁分预算窗口 [min_score, max_score]」构建编组
					new_units = {}
					existing_paths = {}

					local squad_size = math.random(sz_min, sz_max)
					local cur_score = 0
					local rand_n = 0
					local budget_min = min_score
					local budget_max = max_score

					-- 预先筛选可用非重型池及最小/最大分值，供预算约束使用
					local pool_cands = {}
					local pool_min_s, pool_max_s = 999, 0

					if type(spec.pool) == "table" then
						for i = 1, #spec.pool do
							local p = spec.pool[i]

							if can_get_unit_path(p) then
								local sc = PATROL_UNIT_SCORE[p] or 2
								pool_cands[#pool_cands + 1] = p
								if sc < pool_min_s then pool_min_s = sc end
								if sc > pool_max_s then pool_max_s = sc end
							end
						end
					end

					if #pool_cands == 0 then
						pool_min_s, pool_max_s = 2, 2
					end

					if race == "cyborgs" and info == "cyborg_ifv_scoutgroup" then
						-- 生化步兵战车专属巡逻：坦克(7分)本身即警报员+重甲，严格保持原版 max_spawned=1，
						-- N12~13 配 0~2 名 1~3 分步兵护卫，N14~15 配 1~2 名 2~3 分中坚步兵护卫（不配 75 血炮灰也不叠屠夫）
						local ifv_path = "characters/cyborg_ifv/cyborg_ifv"

						if can_get_unit_path(ifv_path) then
							new_units[1] = { unit_path = ifv_path, amount = 1 }
							existing_paths[ifv_path] = true
							cur_score = PATROL_UNIT_SCORE[ifv_path] or 7
							added = true
							has_heavy = true
						end

						leader_prob = 0
						heavy_prob = 0
						rand_n = (diff >= 14) and math.random(1, 2) or math.random(0, 2)
						local min_esc_s = (diff >= 14) and 2 or 1
						local esc_cands = {}

						pool_min_s, pool_max_s = 999, 0

						for i = 1, #pool_cands do
							local p = pool_cands[i]
							local sc = PATROL_UNIT_SCORE[p] or 2

							if sc >= min_esc_s and sc <= 3 then
								esc_cands[#esc_cands + 1] = p
								if sc < pool_min_s then pool_min_s = sc end
								if sc > pool_max_s then pool_max_s = sc end
							end
						end

						if #esc_cands > 0 then
							pool_cands = esc_cands
						else
							pool_min_s, pool_max_s = min_esc_s, 3
						end

						budget_min = cur_score + rand_n * min_esc_s
						budget_max = cur_score + rand_n * 3
					else
						-- 1) 必带随机警报员：从该阵营真正具备拉警报能力的侦察兵池中随机抽取 1~2 只（3人小队最多1只警报员，保证至少2名实战兵）
						local alarmer_cands = {}

						if type(spec.alarmers) == "table" then
							for i = 1, #spec.alarmers do
								local p = spec.alarmers[i]

								if can_get_unit_path(p) then
									alarmer_cands[#alarmer_cands + 1] = p
								end
							end
						end

						local a_min = spec.alarmer_min or 1
						local a_max = math.min(spec.alarmer_max or a_min, math.max(1, squad_size - 2))
						local want_alarmers = (a_max > a_min) and math.random(a_min, a_max) or a_min
						local got_alarmers = 0

						if #alarmer_cands > 0 then
							local a_order = {}
							local a_counts = {}

							for _ = 1, want_alarmers do
								local p = alarmer_cands[math.random(1, #alarmer_cands)]

								if not a_counts[p] then
									a_counts[p] = 1
									a_order[#a_order + 1] = p
								else
									a_counts[p] = a_counts[p] + 1
								end
							end

							for i = 1, #a_order do
								local p = a_order[i]
								local cnt = a_counts[p]

								new_units[#new_units + 1] = { unit_path = p, amount = cnt }
								existing_paths[p] = true
								got_alarmers = got_alarmers + cnt
								cur_score = cur_score + (PATROL_UNIT_SCORE[p] or 2) * cnt
								added = true
							end
						end

						rand_n = math.max(0, squad_size - got_alarmers)
					end

					local special_cap = eb_patrol_special_cap(st)
					local heavy_sc = PATROL_UNIT_SCORE[spec.heavy] or 7
					local leader_sc = PATROL_UNIT_SCORE[spec.leader] or 5

					if (heavy_prob or 0) > 0 and rand_n > 0 and not existing_paths[spec.heavy]
							and can_get_unit_path(spec.heavy)
							and (cur_score + heavy_sc + (rand_n - 1) * pool_min_s) <= budget_max
							and eb_count_active_special("heavy") < special_cap
							and math.random() < heavy_prob then
						new_units[#new_units + 1] = { unit_path = spec.heavy, amount = 1 }
						rand_n = rand_n - 1
						cur_score = cur_score + heavy_sc
						added = true
						has_heavy = true
						picked_heavy_path = spec.heavy
					end

					if (leader_prob or 0) > 0 and rand_n > 0 and not existing_paths[spec.leader]
							and can_get_unit_path(spec.leader)
							and (cur_score + leader_sc + (rand_n - 1) * pool_min_s) <= budget_max
							and eb_count_active_special("leader") < special_cap
							and math.random() < leader_prob then
						new_units[#new_units + 1] = { unit_path = spec.leader, amount = 1 }
						rand_n = rand_n - 1
						cur_score = cur_score + leader_sc
						added = true
						picked_leader_path = spec.leader
					end

					if rand_n > 0 and #pool_cands > 0 then
						-- 按威胁分预算逐格抽取：每步动态收缩可行分值区间 [need_lo, need_hi]，
						-- 100% 保证整队战力落在 [budget_min, budget_max]（低分不够自动排炮灰、高分已满自动控肉盾）
						local picked_order = {}
						local picked_counts = {}
						local eff_min = math.min(budget_min, cur_score + rand_n * pool_max_s)
						local eff_max = math.max(budget_max, cur_score + rand_n * pool_min_s)

						for slot = 1, rand_n do
							local left_after = rand_n - slot
							local need_lo = eff_min - cur_score - left_after * pool_max_s
							local need_hi = eff_max - cur_score - left_after * pool_min_s
							local fit = {}

							for i = 1, #pool_cands do
								local p = pool_cands[i]
								local sc = PATROL_UNIT_SCORE[p] or 2

								if sc >= need_lo and sc <= need_hi then
									fit[#fit + 1] = p
								end
							end

							local p = nil

							if #fit > 0 then
								p = fit[math.random(1, #fit)]
							else
								-- 兜底取最接近目标分值的单位
								local target_s = (need_lo + need_hi) * 0.5
								local best_d = 999

								for i = 1, #pool_cands do
									local cand = pool_cands[i]
									local d = math.abs((PATROL_UNIT_SCORE[cand] or 2) - target_s)

									if d < best_d then
										best_d = d
										p = cand
									end
								end
							end

							if p then
								cur_score = cur_score + (PATROL_UNIT_SCORE[p] or 2)

								if not picked_counts[p] then
									picked_counts[p] = 1
									picked_order[#picked_order + 1] = p
								else
									picked_counts[p] = picked_counts[p] + 1
								end
							end
						end

						for i = 1, #picked_order do
							local p = picked_order[i]

							new_units[#new_units + 1] = { unit_path = p, amount = picked_counts[p] }
							added = true
						end
					end
				else
					return orig_sp(self, patrol, ...)
				end

				if not added then
					return orig_sp(self, patrol, ...)
				end

				local aug = shallow_copy(old)

				aug.units = new_units
				groups[info] = aug
				patrol._hb_eb_enhanced = want_cohesion
				patrol._hb_eb_has_heavy = has_heavy

				local ok, res = pcall(orig_sp, self, patrol, ...)

				groups[info] = old

				if not ok then
					patrol._hb_eb_enhanced = nil
					patrol._hb_eb_has_heavy = nil
					log("enemy_balance_patrols spawn err: " .. tostring(res))

					return false
				end

				if not res then
					patrol._hb_eb_enhanced = nil
					patrol._hb_eb_has_heavy = nil
				else
					local qt = eb_patrol_now()

					if picked_heavy_path then
						eb_patrol_tracked[#eb_patrol_tracked + 1] = {
							patrol = patrol,
							kind = "heavy",
							path = picked_heavy_path,
							queued_t = qt,
							units = nil,
						}
					end

					if picked_leader_path then
						eb_patrol_tracked[#eb_patrol_tracked + 1] = {
							patrol = patrol,
							kind = "leader",
							path = picked_leader_path,
							queued_t = qt,
							units = nil,
						}
					end
				end

				return res
			end

			pm._hb_bg_eb_patrol_sp = true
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
		BG._logged_smoke_vfx = nil
		clear_table(dz_saved)
		clear_table(tesla_ring_cd)
		clear_table(ninja_sneak_rec)
		clear_table(eb_patrol_cohorts)
		clear_table(eb_unit_cohort)
		clear_table(eb_patrol_tracked)
		clear_table(_coh_ux)
		clear_table(_coh_uy)
		clear_table(_coh_st)
		clear_table(_coh_ei)
		clear_table(_coh_ok)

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
		local did_hook = st_changed or BG._hook_acc >= 1.0
		if did_hook then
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
			if type(BG._hook_enemy_waves) == "function" then
				BG._hook_enemy_waves()
			end
			hook_hellbomb_armed_explode()
		end

		if st_changed then
			BG.clear_match_state()
			BG._sh32_acc = 0.25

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
			if type(BG._sync_enemy_waves) == "function" then
				BG._sync_enemy_waves(true)
			end
			sync_enemy_spawn_layer_now(st)
		elseif not enemy_on and BG.enemy_applied then
			restore_enemy_tables()
			if type(BG._sync_enemy_waves) == "function" then
				BG._sync_enemy_waves(false)
			end
			sync_enemy_spawn_layer_now(st)
		end

		if did_hook then
			if type(BG._sync_enemy_waves) == "function" then
				BG._sync_enemy_waves(enemy_on)
			end
			if type(BG._has_custom_patrol) == "function" and BG._has_custom_patrol() then
				sync_enemy_spawn_layer_now(st)
			end
		end

		if st_changed then
			if enemy_on then
				sync_enemy_spawn_layer_now(st)
			end
		end

		if not st then
			return
		end

		if st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			if BG._last_on_pg ~= false then
				BG._last_on_pg = false
				sync_sh32_damage_zones(st, false)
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

		if not on then
			if replay_visual_active() then
				-- 回放期只运行纯视觉附带效果（电塔范围光圈 + 烟雾雷 3s 浓烟粒子淡出/清理），绝不触碰烟雾区逻辑与任何数值表
				local wp = st.world_proxy
				local cur_world = wp and type(wp.get_world) == "function" and wp:get_world() or nil
				update_grenade_smoke_vfx(cur_world, d)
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

-- ==========================================================================
-- 独立作用域：「更好的怪物平衡」N12～N15 大图警报（EncounterSettings）与
-- 报复关（ObjectiveGenocideComponent.objective_info.groups）立体递进波次表
--   - 100% 保留 N1～N11 原版波次不动，从 N12 起与 N11 明显拉开差距并逐级递进至 N15；
--   - 找回原版 N13+ 被砍掉的全部常规远程/中坚火力兵种，拆散 4 纯首领 / 10 纯屠夫 /
--     10 纯指挥官 / 4 纯巨兽 / 5 纯决策者 / 3 墙死封，改作「递增重甲核 + 全系混编」；
--   - 关开关、进试炼场或玩家在「出怪页」启用自定义警报/报复规则时自动 100% 无损让位/还原；
--   - 独立 do..end 作用域零占用主块 local/upvalue 名额，纯表替换零每帧开销。
-- ==========================================================================
do
	local BG = BetterGear

	if type(BG) ~= "table" then
		return
	end

	local function eb_on()
		return type(BG.is_enemy_active) == "function" and BG.is_enemy_active() == true
	end

	local function wlog(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "better_gear", tostring(msg))
		end
	end

	local function spawn_rules_overrides_src(src)
		local sr = rawget(_G, "SpawnRulesMod")

		if type(sr) ~= "table" or type(sr.active) ~= "function" then
			return false
		end

		local ok, cfg = pcall(sr.active)

		if not ok or type(cfg) ~= "table" then
			return false
		end

		if src == "a" then
			if cfg.a and cfg.a ~= "vanilla" then
				return true
			end

			if type(sr.amap) == "table" and next(sr.amap) ~= nil then
				return true
			end

			if type(sr.alogic) == "table" and next(sr.alogic) ~= nil then
				return true
			end
		elseif src == "g" then
			if cfg.g and cfg.g ~= "vanilla" then
				return true
			end

			if type(sr.gmap) == "table" and next(sr.gmap) ~= nil then
				return true
			end

			if type(sr.glogic) == "table" and next(sr.glogic) ~= nil then
				return true
			end
		end

		return false
	end

	-- 全部经原版 EnemyGroupSettings 核对的真实服役单位路径
	local U = {
		-- Bugs
		b_sct = "characters/bug_scout/bug_scout",
		b_jmp = "characters/bug_scout_jumping/bug_scout_jumping",
		b_stk = "characters/bug_stalker/bug_stalker",
		b_hls = "characters/bug_hls/bug_hls",
		b_war = "characters/bug_warrior/bug_warrior",
		b_elt = "characters/bug_warrior/bug_warrior_elite",
		b_cmd = "characters/bug_warrior/bug_warrior_commander",
		b_imp = "characters/bug_impaler/bug_impaler",
		b_tnk = "characters/bug_tank/bug_tank",
		b_beh = "characters/bug_tank/bug_tank_heavy",
		-- Cyborgs
		c_ini = "characters/cyborg_initiate/cyborg_initiate",
		c_gro = "characters/cyborg_initiate/cyborg_initiate_elite",
		c_sol = "characters/cyborg_soldier/cyborg_soldier",
		c_grn = "characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher",
		c_can = "characters/cyborg_soldier_cannon/cyborg_soldier_cannon",
		c_shd = "characters/cyborg_soldier_shield/cyborg_soldier_shield",
		c_dog = "characters/cyborg_dog/cyborg_dog_01",
		c_brk = "characters/cyborg_berserker/cyborg_berserker",
		c_but = "characters/cyborg_berserker/cyborg_berserker_elite",
		c_hlk = "characters/cyborg_hulk/cyborg_hulk",
		c_wrl = "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate",
		c_ifv = "characters/cyborg_ifv/cyborg_ifv",
		-- Illuminates
		i_app = "characters/illuminate_apprentice/illuminate_apprentice",
		i_tri = "characters/illuminate_tripod/illuminate_tripod",
		i_tre = "characters/illuminate_tripod/illuminate_tripod_elite",
		i_hnt = "characters/illuminate_hunter/illuminate_hunter",
		i_hne = "characters/illuminate_hunter/illuminate_hunter_elite",
		i_trk = "characters/illuminate_trickster/illuminate_trickster",
		i_ill = "characters/illuminate_illusionist/illuminate_illusionist",
		i_cnc = "characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate",
		i_obe = "characters/illuminate_obelisk/illuminate_obelisk",
	}

	-- 构建波次与对应 Group 表（每组名以 "__hb_eb_" 为前缀，还原时零残留）
	local EB_GROUPS = {}
	local _gid = 0

	local function make_wave(name, dmin, dmax, cost, packs, gen_start, gen_limit)
		local refs = {}

		for i = 1, #packs do
			local pk = packs[i]
			local delay = pk.delay or 0
			local units = {}

			for j = 1, #pk, 2 do
				units[#units + 1] = { unit_path = pk[j], amount = pk[j + 1] }
			end

			_gid = _gid + 1
			local gkey = "__hb_eb_g_" .. tostring(_gid)

			EB_GROUPS[gkey] = { units = units }
			refs[#refs + 1] = { group = gkey, delay = delay }
		end

		local w = {
			name = name,
			cost = cost,
			duration = 4,
			difficulty_range = { min = dmin, max = dmax },
			events = {
				{
					delay = 0,
					distance = 4,
					groups = refs,
				},
			},
			_hb_eb_wave = true,
		}

		if gen_start then
			w.wave_start = gen_start
		end

		if gen_limit then
			w.wave_amount_limit = gen_limit
		end

		return w
	end

	-- 三族 N12～N15 警报/报复共用立体递进波次蓝图（每个难度 7 条，覆盖易/中/难三档 cost 桶）
	local EB_WAVES = {
		bugs = {
			-- N12（与 N11 单巨兽拉开差距：常态 1~2 巨兽 + 刺钉 + 2 指挥官 + 影者混编）
			make_wave("eb_b12_elt", 12, 12, 4, { { U.b_elt, 3, U.b_war, 2 } }, 1),
			make_wave("eb_b12_stk", 12, 12, 6, { { U.b_hls, 2, U.b_elt, 2 } }, 1),
			make_wave("eb_b12_imp", 12, 12, 8, { { U.b_imp, 1, U.b_cmd, 1, U.b_elt, 3 } }, 1, 2),
			make_wave("eb_b12_cmd", 12, 12, 10, { { U.b_cmd, 2, U.b_elt, 3, U.b_hls, 1 } }, 1, 2),
			make_wave("eb_b12_beh1", 12, 12, 13, { { U.b_beh, 1, U.b_cmd, 1, U.b_elt, 3 } }, 2, 1),
			make_wave("eb_b12_beh_imp", 12, 12, 16, { { U.b_beh, 1, U.b_imp, 1 }, { U.b_elt, 3, delay = 0.5 } }, 2, 1),
			make_wave("eb_b12_beh2", 12, 12, 19, { { U.b_beh, 1, U.b_elt, 2 }, { U.b_beh, 1, U.b_elt, 2, delay = 1.0 } }, 3, 1),
			-- N13（2 巨兽 / 双刺钉 / 3 指挥官 + 暗影侧翼）
			make_wave("eb_b13_elt", 13, 13, 4, { { U.b_elt, 4, U.b_hls, 1 } }, 1),
			make_wave("eb_b13_flk", 13, 13, 6, { { U.b_hls, 2, U.b_jmp, 2, U.b_elt, 2 } }, 1),
			make_wave("eb_b13_imp", 13, 13, 8, { { U.b_imp, 1, U.b_cmd, 2, U.b_elt, 3 } }, 1, 2),
			make_wave("eb_b13_cmd", 13, 13, 10, { { U.b_cmd, 3, U.b_elt, 3, U.b_hls, 1 } }, 1, 2),
			make_wave("eb_b13_beh2", 13, 13, 13, { { U.b_beh, 1, U.b_cmd, 1 }, { U.b_beh, 1, U.b_elt, 3, delay = 0.8 } }, 2, 1),
			make_wave("eb_b13_imp2", 13, 13, 16, { { U.b_beh, 1, U.b_imp, 2 }, { U.b_elt, 4, delay = 0.8 } }, 2, 1),
			make_wave("eb_b13_mix", 13, 13, 19, { { U.b_beh, 2, U.b_imp, 1 }, { U.b_cmd, 2, U.b_elt, 3, delay = 1.0 } }, 3, 1),
			-- N14（2~3 巨兽 + 双刺钉 + 4 指挥官 + 双暗影）
			make_wave("eb_b14_elt", 14, 14, 4, { { U.b_elt, 5, U.b_hls, 2 } }, 1),
			make_wave("eb_b14_cmd3", 14, 14, 6, { { U.b_cmd, 3, U.b_elt, 4 } }, 1, 2),
			make_wave("eb_b14_imp2", 14, 14, 8, { { U.b_imp, 2, U.b_cmd, 2, U.b_elt, 3 } }, 1, 2),
			make_wave("eb_b14_cmd4", 14, 14, 11, { { U.b_cmd, 4, U.b_elt, 3, U.b_hls, 2 } }, 1, 2),
			make_wave("eb_b14_beh2", 14, 14, 14, { { U.b_beh, 2, U.b_cmd, 2 }, { U.b_elt, 4, delay = 0.8 } }, 2, 1),
			make_wave("eb_b14_beh_imp2", 14, 14, 17, { { U.b_beh, 2, U.b_imp, 2 }, { U.b_elt, 4, delay = 1.0 } }, 2, 1),
			make_wave("eb_b14_beh3", 14, 14, 20, { { U.b_beh, 2, U.b_elt, 2 }, { U.b_beh, 1, U.b_imp, 1, U.b_elt, 2, delay = 1.2 } }, 3, 1),
			-- N15（3 巨兽 / 2 巨兽 + 2 刺钉 + 4~5 指挥官 + 多暗影围剿，告别 10 指挥官 / 4 纯巨兽）
			make_wave("eb_b15_elt", 15, 15, 5, { { U.b_elt, 5, U.b_hls, 3 } }, 1),
			make_wave("eb_b15_cmd4", 15, 15, 7, { { U.b_cmd, 4, U.b_elt, 4, U.b_hls, 2 } }, 1, 2),
			make_wave("eb_b15_imp2", 15, 15, 9, { { U.b_imp, 2, U.b_cmd, 3, U.b_elt, 4 } }, 1, 2),
			make_wave("eb_b15_cmd5", 15, 15, 12, { { U.b_cmd, 5, U.b_elt, 4, U.b_hls, 2 } }, 1, 1),
			make_wave("eb_b15_beh2_imp2", 15, 15, 15, { { U.b_beh, 2, U.b_imp, 2 }, { U.b_cmd, 2, U.b_elt, 3, delay = 1.0 } }, 2, 1),
			make_wave("eb_b15_beh3", 15, 15, 18, { { U.b_beh, 2, U.b_cmd, 2 }, { U.b_beh, 1, U.b_elt, 4, delay = 1.2 } }, 2, 1),
			make_wave("eb_b15_apex", 15, 15, 21, { { U.b_beh, 2, U.b_imp, 1 }, { U.b_beh, 1, U.b_imp, 1, U.b_elt, 3, delay = 1.4 } }, 3, 1),
		},
		cyborgs = {
			-- N12（带盾/榴弹/复合/猎犬全面入池 + 1~2 首领 / 步战车，明显强于 N11）
			make_wave("eb_c12_fire", 12, 12, 4, { { U.c_shd, 2, U.c_grn, 2, U.c_can, 1 } }, 1),
			make_wave("eb_c12_dog", 12, 12, 6, { { U.c_dog, 3, U.c_brk, 2, U.c_grn, 2 } }, 1),
			make_wave("eb_c12_hlk", 12, 12, 8, { { U.c_hlk, 2, U.c_shd, 2, U.c_can, 2 } }, 1, 2),
			make_wave("eb_c12_but", 12, 12, 10, { { U.c_but, 2, U.c_shd, 2, U.c_grn, 2, U.c_dog, 2 } }, 1, 2),
			make_wave("eb_c12_wrl1", 12, 12, 13, { { U.c_wrl, 1, U.c_shd, 2, U.c_can, 2 }, { U.c_dog, 2, delay = 0.6 } }, 2, 1),
			make_wave("eb_c12_ifv", 12, 12, 16, { { U.c_ifv, 1, U.c_hlk, 1 }, { U.c_shd, 2, U.c_grn, 2, delay = 0.8 } }, 2, 1),
			make_wave("eb_c12_wrl2", 12, 12, 19, { { U.c_wrl, 1, U.c_brk, 2 }, { U.c_wrl, 1, U.c_can, 2, delay = 1.0 } }, 3, 1),
			-- N13（2 首领 / 步战车+首领 + 全系远程/猎犬/屠夫）
			make_wave("eb_c13_fire", 13, 13, 4, { { U.c_shd, 3, U.c_grn, 2, U.c_can, 2 } }, 1),
			make_wave("eb_c13_dog", 13, 13, 6, { { U.c_dog, 4, U.c_but, 2, U.c_grn, 2 } }, 1),
			make_wave("eb_c13_hlk", 13, 13, 8, { { U.c_hlk, 2, U.c_but, 2, U.c_can, 2, U.c_dog, 2 } }, 1, 2),
			make_wave("eb_c13_wrl1", 13, 13, 11, { { U.c_wrl, 1, U.c_hlk, 1, U.c_shd, 2 }, { U.c_can, 2, U.c_dog, 2, delay = 0.6 } }, 1, 2),
			make_wave("eb_c13_wrl2", 13, 13, 14, { { U.c_wrl, 1, U.c_but, 2 }, { U.c_wrl, 1, U.c_grn, 2, U.c_shd, 2, delay = 0.8 } }, 2, 1),
			make_wave("eb_c13_ifv", 13, 13, 17, { { U.c_ifv, 1, U.c_wrl, 1 }, { U.c_shd, 2, U.c_can, 2, delay = 1.0 } }, 2, 1),
			make_wave("eb_c13_mix", 13, 13, 20, { { U.c_wrl, 2, U.c_hlk, 2 }, { U.c_dog, 3, U.c_can, 2, delay = 1.0 } }, 3, 1),
			-- N14（2~3 首领 + 步战车 + 高密度交叉火力与屠夫猎犬）
			make_wave("eb_c14_fire", 14, 14, 4, { { U.c_shd, 3, U.c_grn, 3, U.c_can, 2 } }, 1),
			make_wave("eb_c14_dog", 14, 14, 6, { { U.c_dog, 5, U.c_but, 3, U.c_can, 2 } }, 1),
			make_wave("eb_c14_hlk", 14, 14, 9, { { U.c_hlk, 2, U.c_but, 3 }, { U.c_shd, 2, U.c_grn, 2, delay = 0.6 } }, 1, 2),
			make_wave("eb_c14_wrl2", 14, 14, 12, { { U.c_wrl, 2, U.c_shd, 2 }, { U.c_can, 2, U.c_dog, 3, delay = 0.8 } }, 2, 1),
			make_wave("eb_c14_wrl_hlk", 14, 14, 15, { { U.c_wrl, 2, U.c_hlk, 2 }, { U.c_but, 3, U.c_grn, 2, delay = 1.0 } }, 2, 1),
			make_wave("eb_c14_ifv", 14, 14, 18, { { U.c_ifv, 1, U.c_wrl, 1 }, { U.c_wrl, 1, U.c_shd, 2, U.c_can, 2, delay = 1.0 } }, 2, 1),
			make_wave("eb_c14_wrl3", 14, 14, 21, { { U.c_wrl, 2, U.c_hlk, 2 }, { U.c_wrl, 1, U.c_can, 2, U.c_dog, 2, delay = 1.2 } }, 3, 1),
			-- N15（3 首领 / 步战车+2首领 + 全系远程/屠夫/猎犬立体火力，告别 4 纯首领 / 10 纯屠夫）
			make_wave("eb_c15_fire", 15, 15, 5, { { U.c_shd, 4, U.c_grn, 3, U.c_can, 3 } }, 1),
			make_wave("eb_c15_dog", 15, 15, 7, { { U.c_dog, 6, U.c_but, 4, U.c_can, 2 } }, 1),
			make_wave("eb_c15_hlk", 15, 15, 10, { { U.c_hlk, 2, U.c_but, 4 }, { U.c_shd, 3, U.c_can, 2, delay = 0.8 } }, 1, 2),
			make_wave("eb_c15_wrl2", 15, 15, 13, { { U.c_wrl, 2, U.c_hlk, 2 }, { U.c_but, 3, U.c_dog, 3, delay = 0.8 } }, 2, 1),
			make_wave("eb_c15_ifv", 15, 15, 16, { { U.c_ifv, 1, U.c_wrl, 1, U.c_hlk, 1 }, { U.c_wrl, 1, U.c_hlk, 1, U.c_can, 2, U.c_shd, 2, delay = 1.2 } }, 2, 1),
			make_wave("eb_c15_wrl3", 15, 15, 19, { { U.c_wrl, 2, U.c_hlk, 2 }, { U.c_wrl, 1, U.c_but, 3, U.c_grn, 2, delay = 1.2 } }, 2, 1),
			make_wave("eb_c15_apex", 15, 15, 22, { { U.c_wrl, 2, U.c_shd, 2 }, { U.c_wrl, 1, U.c_dog, 4, U.c_can, 2, delay = 1.4 } }, 3, 1),
		},
		illuminates = {
			-- N12（彻底告别与 N11 100% 同池：引入 1~2 决策者 + 奥贝利斯 + 幻光 + 护盾光猎立体混编）
			make_wave("eb_i12_tri", 12, 12, 4, { { U.i_tre, 3, U.i_app, 2 } }, 1),
			make_wave("eb_i12_trk", 12, 12, 6, { { U.i_trk, 2, U.i_tre, 2, U.i_hnt, 1 } }, 1),
			make_wave("eb_i12_ill", 12, 12, 8, { { U.i_ill, 1, U.i_tre, 3, U.i_hne, 1 } }, 1, 2),
			make_wave("eb_i12_obe", 12, 12, 10, { { U.i_obe, 1, U.i_ill, 1, U.i_tre, 3, U.i_trk, 2 } }, 1, 2),
			make_wave("eb_i12_cnc1", 12, 12, 13, { { U.i_cnc, 1, U.i_tre, 3 }, { U.i_trk, 2, U.i_hne, 1, delay = 0.6 } }, 2, 1),
			make_wave("eb_i12_cnc_obe", 12, 12, 16, { { U.i_cnc, 1, U.i_obe, 1 }, { U.i_tre, 2, U.i_trk, 2, delay = 0.8 } }, 2, 1),
			make_wave("eb_i12_cnc2", 12, 12, 19, { { U.i_cnc, 1, U.i_tre, 2 }, { U.i_cnc, 1, U.i_tre, 1, U.i_app, 2, delay = 1.0 } }, 3, 1),
			-- N13（2 决策者 / 双奥贝利斯 + 幻光 + 4 步行者 + 护盾光猎狙击）
			make_wave("eb_i13_tri", 13, 13, 4, { { U.i_tre, 4, U.i_app, 2, U.i_hnt, 1 } }, 1),
			make_wave("eb_i13_trk", 13, 13, 6, { { U.i_trk, 3, U.i_tre, 3, U.i_hne, 1 } }, 1),
			make_wave("eb_i13_ill", 13, 13, 9, { { U.i_ill, 1, U.i_tre, 4 }, { U.i_trk, 2, U.i_hne, 1, delay = 0.6 } }, 1, 2),
			make_wave("eb_i13_cnc_obe", 13, 13, 12, { { U.i_cnc, 1, U.i_obe, 1 }, { U.i_tre, 3, U.i_trk, 2, delay = 0.8 } }, 1, 2),
			make_wave("eb_i13_cnc2", 13, 13, 15, { { U.i_cnc, 2, U.i_tre, 3 }, { U.i_trk, 2, U.i_hne, 1, delay = 0.8 } }, 2, 1),
			make_wave("eb_i13_obe2", 13, 13, 18, { { U.i_cnc, 1, U.i_obe, 2 }, { U.i_tre, 3, U.i_trk, 2, delay = 1.0 } }, 2, 1),
			make_wave("eb_i13_mix", 13, 13, 20, { { U.i_cnc, 2, U.i_ill, 1 }, { U.i_tre, 4, U.i_hne, 2, delay = 1.0 } }, 3, 1),
			-- N14（2~3 决策者 + 双奥贝利斯 + 双幻光 + 5 步行者 + 4 光弃 + 2 护盾光猎）
			make_wave("eb_i14_tri", 14, 14, 5, { { U.i_tre, 5, U.i_app, 2, U.i_hne, 2 } }, 1),
			make_wave("eb_i14_trk", 14, 14, 7, { { U.i_trk, 4, U.i_tre, 4, U.i_hne, 1 } }, 1),
			make_wave("eb_i14_ill2", 14, 14, 10, { { U.i_ill, 2, U.i_tre, 4 }, { U.i_trk, 3, U.i_hne, 1, delay = 0.6 } }, 1, 2),
			make_wave("eb_i14_cnc2_obe", 14, 14, 13, { { U.i_cnc, 2, U.i_obe, 1 }, { U.i_tre, 4, U.i_trk, 2, delay = 0.8 } }, 2, 1),
			make_wave("eb_i14_cnc2_obe2", 14, 14, 16, { { U.i_cnc, 2, U.i_obe, 2 }, { U.i_tre, 3, U.i_trk, 2, U.i_hne, 1, delay = 1.0 } }, 2, 1),
			make_wave("eb_i14_cnc3", 14, 14, 19, { { U.i_cnc, 2, U.i_tre, 2 }, { U.i_cnc, 1, U.i_tre, 2, U.i_trk, 2, delay = 1.2 } }, 2, 1),
			make_wave("eb_i14_mix", 14, 14, 21, { { U.i_cnc, 2, U.i_ill, 1, U.i_obe, 1 }, { U.i_tre, 4, U.i_hne, 2, delay = 1.2 } }, 3, 1),
			-- N15（3 决策者 + 2 奥贝利斯 + 幻光 + 5~6 步行者 + 4~5 光弃 + 2~3 护盾光猎，告别 5 纯决策 / 3 墙死封）
			make_wave("eb_i15_tri", 15, 15, 5, { { U.i_tre, 6, U.i_hne, 2, U.i_trk, 2 } }, 1),
			make_wave("eb_i15_trk", 15, 15, 8, { { U.i_trk, 5, U.i_tre, 4, U.i_hne, 2 } }, 1),
			make_wave("eb_i15_ill2", 15, 15, 11, { { U.i_ill, 2, U.i_tre, 5 }, { U.i_trk, 3, U.i_hne, 2, delay = 0.8 } }, 1, 2),
			make_wave("eb_i15_cnc2_obe2", 15, 15, 14, { { U.i_cnc, 2, U.i_obe, 2 }, { U.i_tre, 4, U.i_trk, 3, delay = 0.8 } }, 2, 1),
			make_wave("eb_i15_cnc3_obe1", 15, 15, 17, { { U.i_cnc, 2, U.i_obe, 1 }, { U.i_cnc, 1, U.i_tre, 4, U.i_hne, 2, delay = 1.2 } }, 2, 1),
			make_wave("eb_i15_cnc3_obe2", 15, 15, 20, { { U.i_cnc, 2, U.i_obe, 1 }, { U.i_cnc, 1, U.i_obe, 1, U.i_tre, 3, U.i_trk, 3, delay = 1.2 } }, 2, 1),
			make_wave("eb_i15_apex", 15, 15, 22, { { U.i_cnc, 2, U.i_ill, 1, U.i_tre, 2 }, { U.i_cnc, 1, U.i_tre, 2, U.i_trk, 3, U.i_hne, 2, delay = 1.4 } }, 3, 1),
		},
	}

	BG.EB_WAVES = EB_WAVES
	BG.EB_GROUPS = EB_GROUPS

	-- ---------------------------------------------------------------------------
	-- 工坊 N12～N15 快捷配怪（hb_epacks=）解析与动态驱动（与 n12_packs_spec.py 索引严格一致）
	-- ---------------------------------------------------------------------------
	local EP_UNITS = {
		bugs = {
			[0] = { path = U.b_sct, heavy = false },
			[1] = { path = U.b_jmp, heavy = false },
			[2] = { path = U.b_stk, heavy = false },
			[3] = { path = U.b_hls, heavy = false },
			[4] = { path = U.b_war, heavy = false },
			[5] = { path = U.b_elt, heavy = false },
			[6] = { path = U.b_cmd, heavy = false },
			[7] = { path = U.b_imp, heavy = false },
			[8] = { path = U.b_tnk, heavy = true },
			[9] = { path = U.b_beh, heavy = true },
		},
		cyborgs = {
			[0] = { path = U.c_ini, heavy = false },
			[1] = { path = U.c_gro, heavy = false },
			[2] = { path = U.c_sol, heavy = false },
			[3] = { path = U.c_grn, heavy = false },
			[4] = { path = U.c_can, heavy = false },
			[5] = { path = U.c_shd, heavy = false },
			[6] = { path = U.c_dog, heavy = false },
			[7] = { path = U.c_brk, heavy = false },
			[8] = { path = U.c_but, heavy = false },
			[9] = { path = U.c_hlk, heavy = false },
			[10] = { path = U.c_wrl, heavy = true },
			[11] = { path = U.c_ifv, heavy = true },
		},
		illuminates = {
			[0] = { path = "characters/illuminate_observer/illuminate_observer", heavy = false },
			[1] = { path = "characters/illuminate_observer/illuminate_observer_elite", heavy = false },
			[2] = { path = "characters/illuminate_observer/illuminate_observer_obsidian", heavy = false },
			[3] = { path = U.i_app, heavy = false },
			[4] = { path = U.i_tri, heavy = false },
			[5] = { path = U.i_tre, heavy = false },
			[6] = { path = U.i_hnt, heavy = false },
			[7] = { path = U.i_hne, heavy = false },
			[8] = { path = U.i_trk, heavy = false },
			[9] = { path = U.i_ill, heavy = false },
			[10] = { path = U.i_cnc, heavy = true },
			[11] = { path = U.i_obe, heavy = true },
		},
	}

	local EP_RACE_MAP = { b = "bugs", c = "cyborgs", i = "illuminates" }
	local EP_SCOPE_MAP = { b = "both", a = "a", g = "g" }
	local EP_TIER_BASE_COST = { [0] = 4, [1] = 10, [2] = 17 }

	local ep_cache_raw = ""
	local ep_cache_parsed = nil

	local function ep_split(str, sep)
		local out = {}
		if type(str) ~= "string" or str == "" then
			return out
		end
		local pos = 1
		while true do
			local s, e = str:find(sep, pos, true)
			if not s then
				out[#out + 1] = str:sub(pos)
				break
			end
			out[#out + 1] = str:sub(pos, s - 1)
			pos = e + 1
		end
		return out
	end

	local function parse_epacks_str(raw)
		if type(raw) ~= "string" or raw == "" then
			return nil
		end
		local res = { raw = raw, races = {}, groups = {}, has_patrol = false, has_waves = false }
		local gid = 0
		local rchunks = ep_split(raw, "|")

		for ri = 1, #rchunks do
			local rparts = ep_split(rchunks[ri], "~")
			local race = EP_RACE_MAP[rparts[1] or ""]
			local umap = race and EP_UNITS[race] or nil

			if race and umap then
				local rcfg = {}

				-- Patrol: flags@pool_csv@diff:u*n+u*n:rand/...
				local p_str = rparts[2] or ""
				if p_str ~= "" then
					local pseg = ep_split(p_str, "@")
					local flags = tonumber(pseg[1]) or 3
					local cohesion = (flags % 2) == 1
					local no_dup = (math.floor(flags / 2) % 2) == 1
					local pool = {}
					if (pseg[2] or "") ~= "" then
						local pids = ep_split(pseg[2], ",")
						for pi = 1, #pids do
							local ue = umap[tonumber(pids[pi])]
							if ue then
								pool[#pool + 1] = ue
							end
						end
					end
					local tiers = {}
					local t_any = false
					if (pseg[3] or "") ~= "" then
						local tlist = ep_split(pseg[3], "/")
						for ti = 1, #tlist do
							local tp = ep_split(tlist[ti], ":")
							local d = tonumber(tp[1])
							if d and d >= 12 and d <= 15 then
								local fixed = {}
								local fixed_total = 0
								if (tp[2] or "") ~= "" then
									local fitems = ep_split(tp[2], "+")
									for fi = 1, #fitems do
										local uid_s, cnt_s = fitems[fi]:match("^(%d+)%*(%d+)$")
										local ue = uid_s and umap[tonumber(uid_s)] or nil
										local cnt = tonumber(cnt_s) or 0
										if ue and cnt >= 1 then
											if cnt > 10 then cnt = 10 end
											fixed[#fixed + 1] = { path = ue.path, amount = cnt, heavy = ue.heavy }
											fixed_total = fixed_total + cnt
										end
									end
								end
								local rn = math.max(0, math.min(12, tonumber(tp[3]) or 0))
								if #pool == 0 then
									rn = 0
								end
								local extra = fixed_total + rn
								if extra > 0 then
									local pbonus = math.min(24, extra * 3)
									local wcap = math.min(64, math.max(28, 24 + extra * 3))
									tiers[d] = {
										fixed = fixed,
										rand = rn,
										extra = extra,
										patrol_bonus = pbonus,
										want_cap = wcap,
									}
									t_any = true
								end
							end
						end
					end
					if t_any then
						rcfg.patrol = {
							cohesion = cohesion,
							no_dup = no_dup,
							pool = pool,
							tiers = tiers,
						}
						res.has_patrol = true
					end
				end

				-- Waves: scope@diff:tier,ws,lim,u*n+u*n.tier,ws,lim,u*n+u*n/...
				local w_str = rparts[3] or ""
				if w_str ~= "" then
					local wseg = ep_split(w_str, "@")
					local scope = EP_SCOPE_MAP[wseg[1] or ""] or "both"
					local diffs = {}
					local w_any = false
					if (wseg[2] or "") ~= "" then
						local dlist = ep_split(wseg[2], "/")
						for di = 1, #dlist do
							local colon = dlist[di]:find(":", 1, true)
							if colon then
								local d = tonumber(dlist[di]:sub(1, colon - 1))
								local wbody = dlist[di]:sub(colon + 1)
								if d and d >= 12 and d <= 15 and wbody ~= "" then
									local witems = ep_split(wbody, ".")
									local wlist = {}
									local tier_seq = { [0] = 0, [1] = 0, [2] = 0 }
									for wi = 1, #witems do
										local wp = ep_split(witems[wi], ",")
										local tier = math.max(0, math.min(2, tonumber(wp[1]) or 1))
										local ws = math.max(1, math.min(5, tonumber(wp[2]) or 1))
										local lim = math.max(0, math.min(5, tonumber(wp[3]) or 0))
										local ustr = wp[4] or ""
										local units = {}
										if ustr ~= "" then
											local uitems = ep_split(ustr, "+")
											for ui = 1, #uitems do
												local uid_s, cnt_s = uitems[ui]:match("^(%d+)%*(%d+)$")
												local ue = uid_s and umap[tonumber(uid_s)] or nil
												local cnt = tonumber(cnt_s) or 0
												if ue and cnt >= 1 then
													if cnt > 15 then cnt = 15 end
													units[#units + 1] = { unit_path = ue.path, amount = cnt }
												end
											end
										end
										if #units > 0 then
											gid = gid + 1
											local gkey = "__hb_ep_g_" .. tostring(gid)
											res.groups[gkey] = { units = units }
											tier_seq[tier] = tier_seq[tier] + 1
											local cost = (EP_TIER_BASE_COST[tier] or 10) + (tier_seq[tier] - 1) * 0.5
											local wobj = {
												name = string.format("ep_%s%d_%d", rparts[1], d, wi),
												cost = cost,
												duration = 4,
												difficulty_range = { min = d, max = d },
												events = { { delay = 0, distance = 4, groups = { { group = gkey, delay = 0 } } } },
												_hb_ep_wave = true,
											}
											if ws > 1 then
												wobj.wave_start = ws
											end
											if lim > 0 then
												wobj.wave_amount_limit = lim
											end
											wlist[#wlist + 1] = wobj
										end
									end
									if #wlist > 0 then
										diffs[d] = wlist
										w_any = true
									end
								end
							end
						end
					end
					if w_any then
						rcfg.waves = { scope = scope, diffs = diffs }
						res.has_waves = true
					end
				end

				if rcfg.patrol or rcfg.waves then
					res.races[race] = rcfg
				end
			end
		end

		if not res.has_patrol and not res.has_waves then
			return nil
		end
		return res
	end

	local function get_epacks()
		if rawget(_G, "HELLBOX_OFF") == true then
			return nil
		end
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and sm:get_current_state_name() == "game" and sm:get_current_state() or nil
		if type(st) == "table" and st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			return nil
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" or type(cm.param) ~= "function" then
			return nil
		end
		local ok, raw = pcall(cm.param, "hb_epacks", "")
		local s = (ok and type(raw) == "string") and raw or ""
		if s ~= ep_cache_raw then
			ep_cache_raw = s
			ep_cache_parsed = parse_epacks_str(s)
		end
		return ep_cache_parsed
	end

	function BG._get_epacks()
		return get_epacks()
	end

	function BG._has_custom_patrol()
		local ep = get_epacks()
		return ep ~= nil and ep.has_patrol == true
	end

	function BG._custom_patrol_for(race, diff)
		local ep = get_epacks()
		if not ep or not ep.has_patrol then
			return nil, nil
		end
		local d = math.floor(tonumber(diff) or 0)
		if d < 12 or d > 15 then
			return nil, nil
		end
		local rcfg = race and ep.races[race] or nil
		local pr = rcfg and rcfg.patrol or nil
		local td = pr and pr.tiers[d] or nil
		if pr and td then
			return pr, td
		end
		return nil, nil
	end

	local RACES = { "bugs", "cyborgs", "illuminates" }
	local enc_saved = {} -- race -> { orig_list = {...}, clamped = { [entry] = orig_max } }
	local enc_sig = "off"
	local enc_ep_keys = {}
	local gen_saved = setmetatable({}, { __mode = "k" }) -- oi_groups_tbl -> { sig = "...", races = {...}, ep_keys = {...} }

	local function register_groups_map(gtbl, gmap, on)
		if type(gtbl) ~= "table" or type(gmap) ~= "table" then
			return
		end
		if on then
			for k, v in pairs(gmap) do
				gtbl[k] = v
			end
		else
			for k in pairs(gmap) do
				gtbl[k] = nil
			end
		end
	end

	local function clear_keys_from(gtbl, keys)
		if type(gtbl) ~= "table" or type(keys) ~= "table" then
			return
		end
		for i = 1, #keys do
			gtbl[keys[i]] = nil
		end
	end

	local function clone_wave_for_diff(w, d)
		local c = {}
		for k, v in pairs(w) do
			c[k] = v
		end
		c.difficulty_range = { min = d, max = d }
		return c
	end

	-- 按 N12..N15 逐档组装波次：ov_by_diff[d] 为该档替换的波次列表（可来自 hb_epacks 或 EB_WAVES）
	local function patch_wave_list_ex(list, ov_by_diff, save_rec, race)
		local orig_list = {}
		local clamped = {}

		for i = 1, #list do
			orig_list[i] = list[i]
		end

		local any_ov = false
		for d = 12, 15 do
			if ov_by_diff[d] then
				any_ov = true
				break
			end
		end

		if not any_ov then
			return
		end

		local kept = {}
		local all_12_15 = ov_by_diff[12] and ov_by_diff[13] and ov_by_diff[14] and ov_by_diff[15]

		for i = 1, #orig_list do
			local w = orig_list[i]
			local dr = type(w) == "table" and w.difficulty_range

			if type(dr) == "table" then
				local mn = tonumber(dr.min) or 0
				local mx = tonumber(dr.max) or 99

				if mx < 12 then
					kept[#kept + 1] = w
				elseif all_12_15 then
					if mn <= 11 then
						clamped[w] = mx
						dr.max = 11
						kept[#kept + 1] = w
					end
				else
					-- 部分 N12..N15 覆写：保留 N1..N11 原样 + 仅克隆未被覆写的 N12..N15 档位
					if mn <= 11 then
						clamped[w] = mx
						dr.max = 11
						kept[#kept + 1] = w
					end
					for d = math.max(12, mn), math.min(15, mx) do
						if not ov_by_diff[d] then
							kept[#kept + 1] = clone_wave_for_diff(w, d)
						end
					end
				end
			else
				kept[#kept + 1] = w
			end
		end

		for d = 12, 15 do
			local add = ov_by_diff[d]
			if type(add) == "table" then
				for i = 1, #add do
					kept[#kept + 1] = add[i]
				end
			end
		end

		-- 原地重写数组内容，保持已有表引用不变
		for i = 1, #kept do
			list[i] = kept[i]
		end

		for i = #kept + 1, #list do
			list[i] = nil
		end

		save_rec[race] = { orig_list = orig_list, clamped = clamped }
	end

	local function restore_wave_list(list, rec)
		if type(list) ~= "table" or type(rec) ~= "table" then
			return
		end

		for w, orig_max in pairs(rec.clamped or {}) do
			if type(w) == "table" and type(w.difficulty_range) == "table" then
				w.difficulty_range.max = orig_max
			end
		end

		local orig_list = rec.orig_list or {}

		for i = 1, #orig_list do
			list[i] = orig_list[i]
		end

		for i = #orig_list + 1, #list do
			list[i] = nil
		end
	end

	local function collect_eb_diffs(race)
		local out = {}
		local src = EB_WAVES[race] or {}
		for i = 1, #src do
			local w = src[i]
			local d = type(w.difficulty_range) == "table" and w.difficulty_range.min or nil
			if d and d >= 12 and d <= 15 then
				out[d] = out[d] or {}
				out[d][#out[d] + 1] = w
			end
		end
		return out
	end

	local function build_effective_wave_plan(src_key, eb_want, ep)
		if spawn_rules_overrides_src(src_key) then
			return "off", nil, false, false
		end
		local use_eb = (eb_want == true)
		local use_ep = false
		local by_race = {}

		for i = 1, #RACES do
			local r = RACES[i]
			local ov = use_eb and collect_eb_diffs(r) or {}
			local rcfg = ep and ep.races and ep.races[r] or nil
			local cw = rcfg and rcfg.waves or nil
			if cw and (cw.scope == "both" or cw.scope == src_key) then
				for d = 12, 15 do
					if cw.diffs[d] then
						ov[d] = cw.diffs[d]
						use_ep = true
					end
				end
			end
			by_race[r] = ov
		end

		if not use_eb and not use_ep then
			return "off", nil, false, false
		end

		local sig = (use_eb and "eb:1" or "eb:0") .. "|" .. (use_ep and (ep and ep.raw or "") or "")
		return sig, by_race, use_eb, use_ep
	end

	local function sync_encounter_waves(want)
		local es = rawget(_G, "EncounterSettings")

		if type(es) ~= "table" then
			return
		end

		local ep = get_epacks()
		local sig, by_race, use_eb, use_ep = build_effective_wave_plan("a", want, ep)

		if sig == enc_sig then
			return
		end

		local egs = rawget(_G, "EnemyGroupSettings")

		-- 先无损还原旧状态再按新方案打补丁（支持热切换与自定义波次实时更新）
		if enc_sig ~= "off" then
			for i = 1, #RACES do
				local r = RACES[i]
				if type(es[r]) == "table" and enc_saved[r] then
					restore_wave_list(es[r], enc_saved[r])
					enc_saved[r] = nil
				end
			end
			register_groups_map(egs, EB_GROUPS, false)
			clear_keys_from(egs, enc_ep_keys)
			enc_ep_keys = {}
		end

		if sig ~= "off" and by_race then
			if use_eb then
				register_groups_map(egs, EB_GROUPS, true)
			end
			if use_ep and ep and ep.groups then
				register_groups_map(egs, ep.groups, true)
				for k in pairs(ep.groups) do
					enc_ep_keys[#enc_ep_keys + 1] = k
				end
			end
			for i = 1, #RACES do
				local r = RACES[i]
				if type(es[r]) == "table" then
					patch_wave_list_ex(es[r], by_race[r], enc_saved, r)
				end
			end
			enc_sig = sig
			wlog("enemy_balance_waves: synced N12-N15 EncounterSettings waves (eb=" .. tostring(use_eb) .. ", custom=" .. tostring(use_ep) .. ")")
		else
			enc_sig = "off"
			wlog("enemy_balance_waves: restored vanilla EncounterSettings waves")
		end
	end

	local function sync_genocide_groups_tbl(oi_groups, want)
		if type(oi_groups) ~= "table" then
			return
		end

		local ep = get_epacks()
		local sig, by_race, use_eb, use_ep = build_effective_wave_plan("g", want, ep)
		local rec = gen_saved[oi_groups]
		local cur_sig = rec and rec.sig or "off"

		if sig == cur_sig then
			return
		end

		local ggs = rawget(_G, "GenocideGroupSettings")

		if rec then
			for i = 1, #RACES do
				local r = RACES[i]
				if type(oi_groups[r]) == "table" and rec.races[r] then
					restore_wave_list(oi_groups[r], rec.races[r])
				end
			end
			register_groups_map(ggs, EB_GROUPS, false)
			clear_keys_from(ggs, rec.ep_keys)
			gen_saved[oi_groups] = nil
		end

		if sig ~= "off" and by_race then
			local new_rec = { sig = sig, races = {}, ep_keys = {} }
			if use_eb then
				register_groups_map(ggs, EB_GROUPS, true)
			end
			if use_ep and ep and ep.groups then
				register_groups_map(ggs, ep.groups, true)
				for k in pairs(ep.groups) do
					new_rec.ep_keys[#new_rec.ep_keys + 1] = k
				end
			end
			for i = 1, #RACES do
				local r = RACES[i]
				if type(oi_groups[r]) == "table" then
					patch_wave_list_ex(oi_groups[r], by_race[r], new_rec.races, r)
				end
			end
			gen_saved[oi_groups] = new_rec
			wlog("enemy_balance_waves: synced N12-N15 Genocide waves (eb=" .. tostring(use_eb) .. ", custom=" .. tostring(use_ep) .. ")")
		else
			wlog("enemy_balance_waves: restored vanilla Genocide waves")
		end
	end

	function BG._sync_enemy_waves(want)
		sync_encounter_waves(want)

		for oi_groups in pairs(gen_saved) do
			sync_genocide_groups_tbl(oi_groups, want)
		end
	end

	function BG._hook_enemy_waves()
		local em = rawget(_G, "EncounterManager")

		if type(em) == "table" and type(em.init_host) == "function" and not rawget(em, "_hb_bg_eb_w_ih") then
			local orig_ih = em.init_host

			em.init_host = function(self, difficulty, enemy_race, ...)
				sync_encounter_waves(eb_on())

				return orig_ih(self, difficulty, enemy_race, ...)
			end

			em._hb_bg_eb_w_ih = true
		end

		local og = rawget(_G, "ObjectiveGenocideComponent")

		if type(og) == "table" and type(og.update_masters) == "function" and not rawget(og, "_hb_bg_eb_w_og") then
			local orig_um = og.update_masters

			og.update_masters = function(self, entities, dt)
				if type(entities) == "table" then
					local want = eb_on()

					for _, inst in pairs(entities) do
						local s = type(inst) == "table" and inst.settings
						local oi = type(s) == "table" and s.objective_info
						local g = type(oi) == "table" and oi.groups

						if type(g) == "table" then
							sync_genocide_groups_tbl(g, want)
							break
						end
					end
				end

				return orig_um(self, entities, dt)
			end

			og._hb_bg_eb_w_og = true
		end
	end
end
