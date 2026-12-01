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

	local function active()
		local bl = rawget(_G, "BetterLoadout")

		return type(bl) == "table" and type(bl.is_active_game) == "function" and bl.is_active_game() == true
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
		if not unit then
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

	-- 同步修改 InventoryComponent 局部手榴弹上限 upvalue (var_0_0: 2 <-> 3)
	local function set_inventory_grenade_upvalue(cap)
		local dbg = rawget(_G, "debug")
		local ic = rawget(_G, "InventoryComponent")

		if type(dbg) ~= "table" or type(dbg.getupvalue) ~= "function" or type(dbg.setupvalue) ~= "function"
				or type(ic) ~= "table" or type(ic.has_full_ammo) ~= "function" then
			return
		end

		pcall(function()
			for i = 1, 16 do
				local name, val = dbg.getupvalue(ic.has_full_ammo, i)

				if not name then
					break
				end

				if type(val) == "number" and (val == 2 or val == 3) then
					dbg.setupvalue(ic.has_full_ammo, i, cap)

					break
				end
			end
		end)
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

		set_inventory_grenade_upvalue(2)
		BG.applied = false
	end

	-- ----------------------------------------------------------------------
	-- 全量应用新版数值表改动
	-- ----------------------------------------------------------------------
	local function apply_all_tables()
		if BG.applied then
			return
		end

		-- ============ 0. 全局状态模版：燃烧 200 DPS × 4s ============
		local sts = rawget(_G, "StatusTemplateSettings")

		if type(sts) == "table" then
			if type(sts.regular_burn) == "table" then
				save_and_set(sts.regular_burn, "power", 200)
				save_and_set(sts.regular_burn, "duration", 4)
			end

			if type(sts.heavy_burn) == "table" then
				save_and_set(sts.heavy_burn, "power", 200)
				save_and_set(sts.heavy_burn, "duration", 4)
			end
		end

		set_inventory_grenade_upvalue(3)

		-- ============ A. 主武器 ============
		-- 1) AR-19 解放者：基础伤害 75 -> 100，暴击伤害 100 -> 120
		for_unit_tables("equipment/wep_assaultrifle_01", function(t)
			save_and_set(t, "weapon_info.power", 100)
			save_and_set(t, "weapon_info.power_crit", 120)
		end)

		-- 2) SG-8 制裁者：弹丸数量 10 -> 16 颗/发
		for_unit_tables("equipment/wep_shotgun_02", function(t)
			save_and_set(t, "weapon_info.shots_per_round", 16)
		end)

		-- 3) SMG-45 防卫者：射程 13->18m，伤害 60/70 -> 80/90，射速 500->550，高机动快换弹（1.2s / 0.7s，换弹移速 1.5x）
		for_unit_tables("equipment/wep_submachinegun_01", function(t)
			save_and_set(t, "weapon_info.power", 80)
			save_and_set(t, "weapon_info.power_crit", 90)
			save_and_set(t, "weapon_info.firerate", 550)
			save_and_set(t, "weapon_info.range", 18)
			save_and_set(t, "weapon_info.reload_duration", 1.2)
			save_and_set(t, "weapon_info.reload_duration_fast", 0.7)
			save_and_set(t, "weapon_info.move_speed_reload", 1.5)
		end)

		-- 3B) MP-98 骑士：射程 13->18m，伤害 60/70 -> 70/85，备弹 6/12 -> 8/16，高机动快换弹（1.2s / 0.7s，换弹移速 1.5x）
		for_unit_tables("equipment/wep_submachinegun_02", function(t)
			save_and_set(t, "weapon_info.power", 70)
			save_and_set(t, "weapon_info.power_crit", 85)
			save_and_set(t, "weapon_info.magazines", 8)
			save_and_set(t, "weapon_info.magazines_max", 16)
			save_and_set(t, "weapon_info.range", 18)
			save_and_set(t, "weapon_info.reload_duration", 1.2)
			save_and_set(t, "weapon_info.reload_duration_fast", 0.7)
			save_and_set(t, "weapon_info.move_speed_reload", 1.5)
		end)

		-- 4) SMG-34 忍者：射程 13->20m，伤害 70/80 -> 80/95，穿甲升级位保留穿甲同时获得穿透（unstoppable），高机动快换弹
		for_unit_tables("equipment/wep_submachinegun_03", function(t)
			save_and_set(t, "weapon_info.power", 80)
			save_and_set(t, "weapon_info.power_crit", 95)
			save_and_set(t, "weapon_info.range", 20)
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

		-- 6) LAS-5 长柄镰：出伤速度 +25%（在 HealthComponent Hook 对 delta_time x1.25，不改转向速度）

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

		-- 8) LHO-63 野营者：325 -> 425 基础伤害（+100），450 -> 650 暴击伤害（+200）
		for_unit_tables("equipment/wep_marksmanrifle_01", function(t)
			add_val(t, "weapon_info.power", 100)
			add_val(t, "weapon_info.power_crit", 200)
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

		-- 11) AC-5 电弧霰弹枪：不需要蓄力、开火直接满蓄力，1s 攻击后摇/间隔（按住每秒开火一次不蓄力），射程减少 25%
		for_unit_tables("equipment/wep_arcshotgun_01", function(t)
			save_and_set(t, "weapon_info.min_heat_to_fire", 0)
			save_and_set(t, "weapon_info.firerate", 60)

			local maxp = get_orig(t, "weapon_info.max_power")

			if type(maxp) == "number" then
				save_and_set(t, "weapon_info.min_power", maxp)
			end

			local max_arc = get_orig(t, "weapon_info.arc_size_max")

			if type(max_arc) == "number" then
				save_and_set(t, "weapon_info.arc_size_min", max_arc)
			end

			local max_r = get_orig(t, "weapon_info.max_range_from_owner")

			if type(max_r) == "number" then
				local new_r = max_r * 0.75

				save_and_set(t, "weapon_info.max_range_from_owner", new_r)
				save_and_set(t, "weapon_info.min_range_from_owner", new_r)
			end
		end)

		-- ============ B. 支援武器 & 背包 ============
		-- 12) MG-94 机枪：弹容量 150 -> 200（+50，MK2 250 -> 300），换弹时间 5s -> 2.5s
		for_unit_tables("equipment/wep_mg_01", function(t)
			add_val(t, "weapon_info.magazine_capacity", 50, true, 1)
			save_and_set(t, "weapon_info.reload_duration", 2.5)
			save_and_set(t, "weapon_info.reload_duration_fast", 2.5)
		end)

		-- 13) LAS-98 激光大炮：出伤速度 +25%（Hook delta_time x1.25，不改转向速度）+ 命中燃烧（heavy_burn）
		for_unit_tables("equipment/wep_lasercannon_01", function(t)
			local orig_se = get_orig(t, "weapon_info.hit_status_effects")
			local nse = {}

			if type(orig_se) == "table" then
				for i, v in ipairs(orig_se) do
					nse[i] = v
				end
			end

			local has = false

			for _, v in ipairs(nse) do
				if v == "heavy_burn" then
					has = true
				end
			end

			if not has then
				nse[#nse + 1] = "heavy_burn"
			end

			save_and_set(t, "weapon_info.hit_status_effects", nse)
		end)

		-- 14) RL-112 无后座力步枪：备弹 6 -> 8 发（在弹药背包），换弹时间 5s -> 3s
		for_unit_tables("equipment/wep_rpg_01", function(t)
			save_and_set(t, "weapon_info.reload_duration", 3)
			save_and_set(t, "weapon_info.reload_duration_fast", 3)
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

		-- 17) MLS-4X “突击队”：备弹 6 -> 8 发（在弹药背包），换弹时间 5s -> 3s
		for_unit_tables("equipment/wep_missile_launcher_01", function(t)
			save_and_set(t, "weapon_info.reload_duration", 3)
			save_and_set(t, "weapon_info.reload_duration_fast", 3)
		end)
		for_unit_tables("equipment/wep_missile_launcher_backpack_01", function(t)
			save_and_set(t, "backpack_info.num_uses", 8)
			save_and_set(t, "backpack_info.num_uses_max", 8)
		end)

		-- 18) AD-334 “护卫犬”：伤害 50 -> 150
		for_unit_tables("equipment/equipment_drone_defensive_01", function(t)
			save_and_set(t, "weapon_info.power", 150)
		end)

		-- 19) AD-289 “天使”：治疗剂容量 50 -> 200
		for_unit_tables("equipment/equipment_drone_heal_01", function(t)
			save_and_set(t, "weapon_info.magazine_capacity", 200)
		end)

		-- 20) SH-32 定向动能护盾：护盾护甲区间 ×1.5（MK1 20~400 -> 30~600，MK2/3 30~600 -> 45~900）
		for_unit_tables("characters/helldiver_private_01/helldiver_private_01", function(t)
			if type(t.damage_zones) == "table" then
				for idx, dz in ipairs(t.damage_zones) do
					if type(dz) == "table" and dz.event == "damage_projected_shield" then
						mul_val(t, "damage_zones." .. tostring(idx) .. ".armor_min", 1.5)
						mul_val(t, "damage_zones." .. tostring(idx) .. ".armor_max", 1.5)
					end
				end
			end
		end)

		-- ============ C. 载具 & 机甲 ============
		-- 21) EXO-44 践踏者：导弹改为无视护甲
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

		-- 23) EXO-48 “黑曜石”：保持原射速、散布、射程与效果不变，仅伤害与穿甲改为 AC-22 机炮数值（600 / 暴击 720）
		for _, arm in ipairs({ "gameobjects/gameobject_mechsuit_02_autocannon_arm", "gameobjects/gameobject_mechsuit_02_autocannon_arm_right" }) do
			for_unit_tables(arm, function(t)
				save_and_set(t, "weapon_info.power", 600)
				save_and_set(t, "weapon_info.power_crit", 720)
				save_and_set(t, "weapon_info.attributes.armorpiercing", false)
			end)
		end

		-- 24) EXO-51 “重步者”：弹容量增加 50%
		for_unit_tables("gameobjects/gameobject_mechsuit_03_cannon", function(t)
			mul_val(t, "weapon_info.magazine_capacity", 1.5, true, 1)
		end)
		for_unit_tables("gameobjects/gameobject_mechsuit_03_flamethrower", function(t)
			mul_val(t, "weapon_info.magazine_capacity", 1.5, true, 1)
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

		-- 31) 外层空间轨道激光炮攻击：外围和内部伤害都 x10，无视护甲（稳定摧毁防空炮/光能信标），并解锁锁定生化战车与虫族重甲巨兽
		for_unit_tables("gameobjects/orbital_strike", function(t)
			mul_val(t, "explosive_info.center_power", 10.0)
			mul_val(t, "explosive_info.blast_power", 10.0)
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
	-- 第二部分：核心机制级 Runtime Hook
	-- ----------------------------------------------------------------------
	local function add_status_safe(target, status_name)
		if not target or not Unit.alive(target) or not EntityAux.has_component(target, "status") then
			return
		end

		pcall(EntityAux.queue_command_master, target, "status", "add_status_effect", status_name)
	end

	-- 1) 燃烧系统修复：修复原版「弱火吞强火」Bug（按 power 优先，不再只比 timer）
	local function hook_burn_priority()
		local ss = rawget(_G, "StatusSettings")

		if type(ss) ~= "table" or type(ss.burn) ~= "table"
				or type(ss.burn.activate_master) ~= "function"
				or rawget(ss.burn, "_hb_bg_burnfix") then
			return
		end

		local orig_act = ss.burn.activate_master

		ss.burn.activate_master = function(unit, status_comp, new_eff, st, tpl, ...)
			if not active() then
				return orig_act(unit, status_comp, new_eff, st, tpl, ...)
			end

			local list = type(st) == "table" and st.status_effects

			new_eff.health_state = EntityAux.state(unit, "health")
			new_eff.timer = tpl.duration
			new_eff.power = tpl.power
			new_eff.active = true
			new_eff.damage_timer = 0.25

			if type(list) == "table" then
				for _, cur in ipairs(list) do
					if cur ~= new_eff and cur.name == "burn" and cur.active and not cur.remove then
						local cur_p = tonumber(cur.power) or 0
						local new_p = tonumber(new_eff.power) or 0

						-- 只有新火伤害 >= 旧火伤害才替换（若同伤则继承跳伤计时器并刷新时长）；弱火绝不顶掉强火！
						if new_p > cur_p or (new_p == cur_p and (cur.timer or 0) <= (new_eff.timer or 0)) then
							new_eff.damage_timer = cur.damage_timer or 0.25
							cur.active = false
							cur.remove = true
						else
							new_eff.active = false
							new_eff.remove = true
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

				if active() and type(ctx) == "table" and type(ctx.state) == "table" then
					pcall(self.set_protected, self, ctx.state, "num_grenades", 3)
				end

				return unpack(res)
			end
		end

		if type(ic.ammo_pickup) == "function" then
			local orig_ap = ic.ammo_pickup

			ic.ammo_pickup = function(self, unit, ctx, ...)
				local res = { orig_ap(self, unit, ctx, ...) }

				if active() and type(ctx) == "table" and type(ctx.state) == "table" then
					pcall(self.set_protected, self, ctx.state, "num_grenades", 3)
				end

				return unpack(res)
			end
		end

		if type(ic.has_full_ammo) == "function" then
			local orig_hf = ic.has_full_ammo

			ic.has_full_ammo = function(inv_state, ...)
				if active() and type(inv_state) == "table" and (tonumber(inv_state.num_grenades) or 0) < 3 then
					return false
				end

				return orig_hf(inv_state, ...)
			end
		end

		ic._hb_bg_gren3 = true
	end

	-- 3) 真·隐身烟雾系统：烟雾生效范围内的玩家/载具敌人完全看不到、不索敌、不拉警报
	local smoke_areas = setmetatable({}, { __mode = "k" }) -- smoke_unit -> radius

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

	local function refresh_smoke_areas(state)
		-- 清理已失效烟雾
		for su in pairs(smoke_areas) do
			if not Unit.alive(su) then
				smoke_areas[su] = nil
			end
		end

		-- 从 entity_manager 扫描当前场上所有活跃的 gameobject_smoke_area
		local em = type(state) == "table" and state.entity_manager
		local groups = type(em) == "table" and em.component_name_to_contexts

		if type(groups) ~= "table" then
			return
		end

		for _, cname in ipairs({ "ttl", "spawn_area_effect", "area_effect", "status_area" }) do
			local grp = groups[cname]

			if type(grp) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					for u in pairs(grp[side] or {}) do
						if Unit.alive(u) and not smoke_areas[u] and unit_path_of(u):find("smoke_area") then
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
			if Unit.alive(su) then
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

	local function hook_smoke_stealth()
		-- 监听生成烟雾区域单位
		local st = game_state()
		local sp = st and st.entity_spawner

		if type(sp) == "table" and type(sp.spawn_entity) == "function" and not rawget(sp, "_hb_bg_smoke_sp") then
			local orig_sp = sp.spawn_entity

			sp.spawn_entity = function(self, unit_path, pos, rot, data, ...)
				local u = orig_sp(self, unit_path, pos, rot, data, ...)

				if active() and u and type(unit_path) == "string" and unit_path:find("smoke_area") then
					get_smoke_radius(u)
				end

				return u
			end
			sp._hb_bg_smoke_sp = true
		end

		-- Hook EnemyComponent.update_target：烟雾内的玩家/载具在索敌阶段临时不可见并清仇恨
		local ec = rawget(_G, "EnemyComponent")

		if type(ec) == "table" and type(ec.update_target) == "function" and not rawget(ec, "_hb_bg_smoke_ai") then
			local orig_ut = ec.update_target

			ec.update_target = function(self, enemy_unit, enemy_ctx, ...)
				if not active() or next(smoke_areas) == nil then
					return orig_ut(self, enemy_unit, enemy_ctx, ...)
				end

				local masked = {}
				local em = self and self.entity_manager

				if type(em) == "table" and type(em.get_slave_entities) == "function" then
					local targets = em:get_slave_entities("enemy_target")

					if type(targets) == "table" then
						for tunit, tctx in pairs(targets) do
							if Unit.alive(tunit) and type(tctx) == "table" and type(tctx.state) == "table"
									and tctx.state.targetable and is_unit_in_smoke(tunit) then
								masked[#masked + 1] = tctx.state
								tctx.state.targetable = false
							end
						end
					end
				end

				local ok, err = pcall(orig_ut, self, enemy_unit, enemy_ctx, ...)

				for i = 1, #masked do
					masked[i].targetable = true
				end

				if not ok then
					error(err, 0)
				end

				-- 额外保护：若 closest_player_unit 或残留 target_unit 在烟雾内，彻底清空并重置视线
				local est = type(enemy_ctx) == "table" and enemy_ctx.state

				if type(est) == "table" then
					if est.target_unit and is_unit_in_smoke(est.target_unit) then
						est.target_unit = nil
						est.target_mover_state = nil
					end

					if est.closest_target_unit and is_unit_in_smoke(est.closest_target_unit) then
						est.closest_target_unit = nil
						est.target_closest_mover_state = nil
						est.can_see_closest_target = false
					end

					if est.closest_player_unit and is_unit_in_smoke(est.closest_player_unit) then
						est.closest_player_unit = nil
					end
				end
			end
			ec._hb_bg_smoke_ai = true
		end

		-- Hook EnemyUtility.check_alert：巡逻队看不到烟雾内的目标，不拉警报
		local eu = rawget(_G, "EnemyUtility")

		if type(eu) == "table" and type(eu.check_alert) == "function" and not rawget(eu, "_hb_bg_smoke_alert") then
			local orig_ca = eu.check_alert

			eu.check_alert = function(enemy_state, patrol_range, use_raycast, ...)
				if active() and type(enemy_state) == "table" and enemy_state.closest_target_unit
						and is_unit_in_smoke(enemy_state.closest_target_unit) then
					enemy_state.can_see_closest_target = false

					return false
				end

				return orig_ca(enemy_state, patrol_range, use_raycast, ...)
			end
			eu._hb_bg_smoke_alert = true
		end
	end

	-- 4) HealthComponent.command_master Hook（正确 5 参数签名：self, unit, ctx, command_name, data）
	--    - 长柄镰 / 激光大炮：出伤速度 +25%（delta_time × 1.25，不改穿甲阈值）
	--    - 电弧发射器：可对拿盾军团士兵（cyborg_soldier_shield）直接造成伤害 + 附带小眩晕
	--    - 建构：附带小眩晕（兜底）
	--    - 激光大炮：附带燃烧（heavy_burn，兜底）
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

				-- A) 长柄镰 / 激光大炮：出伤速度 +25%（delta_time x 1.25）
				if up:find("wep_laserrifle_01") or up:find("wep_lasercannon_01") then
					data = shallow_copy(data)

					if type(data.delta_time) == "number" and data.delta_time > 0 then
						data.delta_time = data.delta_time * 1.25
					elseif type(data.power) == "number" then
						data.power = data.power * 1.25
					end
				end

				-- B) 电弧发射器：打拿盾军团士兵时绕过正面盾牌判定（angle_hit = math.pi 避开正面 140° 盾区）
				if up:find("wep_arcrifle_01") then
					local tp = unit_path_of(unit)

					if tp:find("cyborg_soldier_shield") then
						data = shallow_copy(data)
						data.angle_hit = math.pi
					end
				end

				local res = { orig(self, unit, ctx, command_name, data, ...) }

				-- C) 命中附加状态兜底（仅对敌军单位）
				if Unit.alive(unit) and EntityAux.has_component(unit, "enemy") then
					if up:find("wep_arcrifle_01") or up:find("wep_bolt_action_01") then
						add_status_safe(unit, "bullet_stun")
					elseif up:find("wep_lasercannon_01") then
						add_status_safe(unit, "heavy_burn")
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
					expl_info = shallow_copy(expl_info)
					expl_info.blast_power = 2000
				elseif combined:find("wep_law_01") or combined:find("homing_missile_mech") or combined:find("homing_missile_anti_tank") or combined:find("orbital_strike") then
					expl_info = shallow_copy(expl_info)
					expl_info.ignore_armor = true
				end
			end

			return orig(self, src_unit, pos_box, expl_info, attacker_unit, owner_unit, col_filter, ...)
		end
		em._hb_bg_exp = true
	end

	-- 6) 电弧霰弹枪免蓄力即时满蓄开火 + 1s 攻击后摇（按住不动每 1s 开火一次，绝不进入蓄力）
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
						-- 仅在 1s 后摇结束且未排队开火时触发满蓄瞬发；后摇期间按住直接保持非蓄力状态，等待下一次 1s 到点自动开火
						if (tonumber(st.fire_timer) or 0) <= 0 and not st.was_charging then
							st.round_delay = 1.0
							st.heat = 1.0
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

		ac._hb_bg_arcsg = true
	end

	-- 7) 运行时同步 SH-32 定向动能护盾 damage_zones（已出生角色即时生效 & 关模式即时还原）
	local dz_saved = setmetatable({}, { __mode = "k" }) -- dz_tbl -> { min, max }

	local function sync_sh32_damage_zones(state, on)
		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "health") then
				local hst = EntityAux.state_master(unit, "health") or EntityAux.state(unit, "health")

				if type(hst) == "table" and type(hst.damage_zones) == "table" then
					for _, dz in ipairs(hst.damage_zones) do
						if type(dz) == "table" and dz.event == "damage_projected_shield" then
							local rec = dz_saved[dz]

							if not rec then
								rec = { min = dz.armor_min, max = dz.armor_max }
								dz_saved[dz] = rec
							end

							if on then
								if type(rec.min) == "number" then
									dz.armor_min = rec.min * 1.5
								end

								if type(rec.max) == "number" then
									dz.armor_max = rec.max * 1.5
								end
							else
								dz.armor_min = rec.min
								dz.armor_max = rec.max
							end
						end
					end
				end
			end
		end
	end

	-- 8) 特斯拉电塔范围圈原版蓝圈粒子驱动（与 68e5a323f59aa64c.patch_N 配套）
	local tesla_ring_cd = setmetatable({}, { __mode = "k" })

	local function update_tesla_range_rings(state, dt, gear_on)
		local em = state and state.entity_manager
		local tg = em and em.component_name_to_contexts and em.component_name_to_contexts.tesla
		local wp = state and state.world_proxy
		local world = wp and type(wp.get_world) == "function" and wp:get_world() or nil

		if not world or type(tg) ~= "table" then
			return
		end

		local seen_units = {}

		for _, side in ipairs({ "slave", "master" }) do
			local smap = tg[side]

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

								local eff = (gear_on and r > 8.5) and "effects/hb_tesla_ring_125x" or "effects/hb_tesla_ring_1x"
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

	-- 9) 外层空间轨道激光炮：可锁定虫族重巢 / 生化防空炮 / 光能信标（objective_destroy_object），与敌军按距离混排
	local function hook_orbital_strike_objectives()
		local hc = rawget(_G, "HomingComponent")

		if type(hc) ~= "table" or type(hc.setup_master) ~= "function" or rawget(hc, "_hb_bg_orbital_obj") then
			return
		end

		local orig_sm = hc.setup_master

		hc.setup_master = function(self, unit, ctx, data, ...)
			local res = { orig_sm(self, unit, ctx, data, ...) }

			if active() and unit and Unit.alive(unit) and unit_path_of(unit):find("orbital_strike")
					and type(ctx) == "table" and type(ctx.state) == "table"
					and type(ctx.state.nearby_targets_callback) == "function" then
				local st = ctx.state
				local orig_cb = st.nearby_targets_callback

				st.nearby_targets_callback = function(actors)
					orig_cb(actors)

					if not active() or not Unit.alive(unit) then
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

		local quick_saber_return = setmetatable({}, { __mode = "k" }) -- char_unit -> { weapon = smg_u }

		local function is_smg_unit(wunit)
			return wunit ~= nil and Unit.alive(wunit) and unit_path_of(wunit):find("wep_submachinegun_") ~= nil
		end

		local function is_saber_unit(wunit)
			return wunit ~= nil and Unit.alive(wunit) and unit_path_of(wunit):find("wep_saber") ~= nil
		end

		local function is_char_alive_standing(unit, cst, inv)
			if not unit or not Unit.alive(unit) or type(cst) ~= "table" or type(inv) ~= "table" then
				return false
			end

			if cst.is_seated or cst.current_seat_unit or inv.held_grenade then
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

			if ret.weapon and Unit.alive(ret.weapon) and is_saber_unit(inv.current_weapon) then
				if instant_equip_weapon(unit, inv, ret.weapon) then
					cst.current_weapon = ret.weapon
				end
			end
		end

		function BG._hook_smg_quick_saber()
			-- A) Hook CharacterStateMelee.on_enter / on_exit：
			--    此时上一状态的 on_exit 已使用原冲锋枪安全执行完毕，再瞬切军刀并挥砍；
			--    近战结束退出时在 on_exit 自动无 CD 切回原冲锋枪。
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

						if is_smg_unit(primary) and is_saber_unit(sidearm) and EntityAux.owned(sidearm) then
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

			-- B) Hook CharacterStateMachine.update：
			--    1. 冲锋枪与副武器互切极速切枪（0.04s）
			--    2. 开火态按近战键直接打断并进入 CharacterStateMelee（触发瞬切军刀）
			--    3. 兜底清理异常退出近战态时的切回状态
			local csm = rawget(_G, "CharacterStateMachine")

			if type(csm) ~= "table" or type(csm.update) ~= "function" or rawget(csm, "_hb_bg_smg_qsaber") then
				return
			end

			local orig_update = csm.update

			csm.update = function(unit, ctx, dt, comp, ...)
				local cst = type(ctx) == "table" and ctx.state or nil
				local inv = (unit and Unit.alive(unit) and EntityAux.has_component(unit, "inventory"))
					and (EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")) or nil
				local cur_st = type(cst) == "table" and cst.current_state or nil
				local st_name = type(cur_st) == "table" and cur_st.name or nil
				local want_fire_melee = false

				if active() and is_char_alive_standing(unit, cst, inv) then
					-- 1) 冲锋枪与副武器互切：极速切枪（0.04s）
					if st_name == "CharacterStateSwitchWeapon" and type(inv.switch_weapon_time) == "number" and inv.switch_weapon_time > 0.04 then
						local cw = inv.current_weapon
						local lw = inv.last_weapon
						local sa = inv.sidearm_weapon

						if sa and ((cw == sa and is_smg_unit(lw)) or (lw == sa and is_smg_unit(cw))) then
							inv.switch_weapon_time = 0.04
						end
					end

					-- 2) 开火态按近战键：记录意图，等本帧 orig_update 安全结束后直接转入 CharacterStateMelee
					if st_name and FIRE_STATES[st_name] and type(cst.input) == "table" and cst.input.melee == true then
						local primary = cst.current_weapon or inv.current_weapon
						local sidearm = inv.sidearm_weapon

						if is_smg_unit(primary) and is_saber_unit(sidearm) and EntityAux.owned(sidearm) then
							want_fire_melee = true
						end
					end
				end

				local res = { orig_update(unit, ctx, dt, comp, ...) }

				-- 若在开火态按下近战键且本帧结束后仍处于正常站立非近战态，安全执行状态切换进入军刀挥砍
				if want_fire_melee and active() and is_char_alive_standing(unit, cst, inv) and cst.new_state == nil then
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
				end

				-- 兜底：若已不在近战态但仍有残留的切回记录，立刻切回冲锋枪
				if quick_saber_return[unit] and type(cst) == "table" then
					local after_st = cst.current_state
					local after_name = type(after_st) == "table" and after_st.name or nil

					if after_name ~= "CharacterStateMelee" then
						restore_smg_after_saber(unit, cst, inv, after_st)
					end
				end

				return unpack(res)
			end

			csm._hb_bg_smg_qsaber = true
		end
	end

	-- ----------------------------------------------------------------------
	-- 主循环：开关切换时自动热应用 / 无损恢复，并驱动机制更新
	-- ----------------------------------------------------------------------
	local function tick(dt)
		hook_burn_priority()
		hook_grenade_cap_3()
		hook_smoke_stealth()
		hook_damage_and_status()
		hook_explosions()
		hook_arcshotgun_instant()
		hook_orbital_strike_objectives()
		BG._hook_smg_quick_saber()

		local on = active()

		if on and not BG.applied then
			apply_all_tables()
		elseif not on and BG.applied then
			restore_all_tables()
		end

		local st = game_state()

		if not st then
			return
		end

		local d = (type(dt) == "number" and dt > 0 and dt < 0.5) and dt or (1 / 60)

		if st.provinggrounds_seed then
			sync_sh32_damage_zones(st, false)
			update_tesla_range_rings(st, d, false)

			return
		end

		sync_sh32_damage_zones(st, on)

		if not on then
			update_tesla_range_rings(st, d, false)

			return
		end

		refresh_smoke_areas(st)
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
