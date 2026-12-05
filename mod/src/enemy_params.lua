-- [enemy params] HellBox「怪物」页的游戏这边（2026-11-10，HD1-032；2026-12-05 批次 5 客机跟随 + 上限钳 + 控件层）。
-- 由 build.py 追加到 character_state_machine 末尾。
--
-- 改对局里各种怪的参数，两类：
--   通用倍率 common：所有怪共有的属性按倍数放大 / 缩小（血量、移动速度、发现距离、攻速……），
--                    比如 health_info.health*2 = 所有怪血量翻倍。按每只怪自己的原值乘，不写死数值。
--   单只覆盖 set：按怪名改某只怪的某一栏（独特能力，比如冲锋虫的冲刺转向、班长的子弹），绝对值。
-- 游戏在怪生成时用 LoadoutSettings.get_upgraded_settings 读设置表（血量 health_component.lua:132、
-- 移动 enemy_component.lua:481 等），这里包一层把数据页改动和控件层改动都套上；已经生成的怪把血量上限同步过去。
-- 改法和恢复都是对局内热切换；恢复默认 = 把改过的地方写回原值。
--
-- 2026-12-05（批次 5）：
--   1) 客机跟随（3.1 节）：G.guest 语义不变（本机是不是客机）；新增 G.follow（data_live 每秒设置）。
--      「数据页被挡」= G.guest and not G.follow。开了玩法且跟上房主时，客机负责的那 3/4 的怪也吃数据页改动。
--   2) patch_live_health 主从改对：主端（EntityAux.owned）改主端 max_hitpoints + set_protected 写按比例 hitpoints_real + dirty=true；
--      从端只改 max_hitpoints（不动 hitpoints）；血 <= 0 只改上限不拉血；上限钳 HellBoxBus.hp_cap(unit)。
--   3) 生成时上限钳（普通怪 32000 / Boss 500000），超出比例记 G.hp_over[name]，导出 G.hp_over_dr(unit) 供伤害总线折算减伤。
--   4) 敌军表层控件层（1.3 节）：G.set_ctl_layer(layer, sig)，支持 all / names / units，操作 mult / add / set / raw / min / max / round / only_if_pos。
--      每个字段从原值单起点计算（原值 -> 数据页[未被挡] -> 控件层 -> 写入），绝不累乘；reset 不清控件层；客机挡数据页不挡控件层。
--
-- 信箱表 G.t，布局同 spawn_rules.lua（魔数不同）：
--   1-4 魔数；5 VERSION；6 命令请求号；7 已处理请求号；8 命令字节数；9 起 CMD_BYTES 格命令；OUT0 起状态区。
--   状态：
--     ok=1 / ok=0   where=game|menu|boot   race=...
--     common=health_info.health*2,...   通用倍率（×1 的不写）
--     n=几条单只覆盖   p=名字.路径=值,...（太长会截断）
--     res=上一条命令的结果   err=最近一次内部错误
--
-- 命令（发哪一段就只换哪一段，另一段保持不动；reset 两段都清）：
--   reset
--   common=health_info.health*2,enemy_info.aggro_range*1.5
--   set=bug_tank.health_info.health=1600,bug_warrior.enemy_info.movement_speed=2
--       也可以写 怪名.路径*倍数（2026-11-14）：这只怪这一项按自己的原值乘，比如 bug_tank.health_info.health*2
--       逗号分隔的 怪名.字段路径=值；值写数字 / true / false / 字符串；写 default 表示把这一项恢复原值
--   common=...;set=...            两段一起换
do
	local VERSION = 2
	local CMD_BYTES = 4096
	local OUT_BYTES = 4096
	local B0 = 9
	local OUT0 = B0 + CMD_BYTES
	local N = OUT0 + 2 + OUT_BYTES - 1
	local REFRESH = 1
	local BOSS_NAMES = {
		bug_boss = true,
		cyborg_boss = true,
		illuminate_boss = true,
	}
	local G = EnemyParamsMod or {}

	EnemyParamsMod = G

	if not G.t or G.t[5] ~= VERSION then
		local t = {}

		for i = 1, N do
			t[i] = 0
		end

		t[1] = tonumber("26457513.5")
		t[2] = -tonumber("793700.875")
		t[3] = tonumber("1905.25")
		t[4] = tonumber("274877906944.125")
		t[5] = VERSION
		G.t = t
		G.seq = 0
		G.result = ""
		G.ov = {}
		G.common = {}
		G.base = setmetatable({}, { __mode = "k" })
		G.cbase = setmetatable({}, { __mode = "k" })
		G.orig = setmetatable({}, { __mode = "k" })
		G.touched = setmetatable({}, { __mode = "k" })
		G.unit_touched = setmetatable({}, { __mode = "k" })
		G.hp_base = {}
		G.hp_over = {}
		G.ctl = { all = {}, names = {}, units = {} }
		G.ctl_sig = ""
		G.ctl_pending = false
		G.follow = false
		G._data_blocked = false
		G.errors = 0
	end

	G.orig = G.orig or setmetatable({}, { __mode = "k" })
	G.touched = G.touched or setmetatable({}, { __mode = "k" })
	G.unit_touched = G.unit_touched or setmetatable({}, { __mode = "k" })
	G.hp_base = G.hp_base or {}
	G.hp_over = G.hp_over or {}
	G.ctl = G.ctl or { all = {}, names = {}, units = {} }
	G.ctl_sig = G.ctl_sig or ""
	G.ctl_pending = G.ctl_pending == true
	G.follow = G.follow == true
	if G._data_blocked == nil then
		G._data_blocked = false
	end

	local t = G.t
	local timer = 0

	local function log_err(err)
		G.errors = (G.errors or 0) + 1
		G.last_error = tostring(err)

		if rawget(_G, "HellBoxLog") then
			HellBoxLog("enemy_params", G.last_error)
		end
	end

	local function is_finite_num(v)
		return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
	end

	local function cap_for_name(name)
		return (name and BOSS_NAMES[name]) and 500000 or 32000
	end

	local function data_blocked()
		return (G.guest == true) and not (G.follow == true)
	end

	local function has_ctl()
		if type(G.ctl) ~= "table" then
			return false
		end

		return (type(G.ctl.all) == "table" and next(G.ctl.all) ~= nil)
			or (type(G.ctl.names) == "table" and next(G.ctl.names) ~= nil)
			or (type(G.ctl.units) == "table" and next(G.ctl.units) ~= nil)
	end

	-- 设置表可能套了一层保护（loadout_settings.lua:4420 用 __protected_table 取里面那份），读写里面那份
	local function inner(tbl)
		if type(tbl) ~= "table" then
			return tbl
		end

		local ok, p = pcall(function()
			return tbl.__protected_table
		end)

		if ok and type(p) == "table" then
			return p
		end

		return tbl
	end

	local function split_path(path)
		local parts = {}

		for p in string.gmatch(path or "", "[^.]+") do
			parts[#parts + 1] = p
		end

		return parts
	end

	local function key_of(part)
		return tonumber(part) or part
	end

	local function get_path(tbl, path)
		local cur = inner(tbl)

		for _, part in ipairs(split_path(path)) do
			if type(cur) ~= "table" then
				return nil
			end

			cur = inner(cur[key_of(part)])
		end

		return cur
	end

	local function set_path(tbl, path, val)
		local parts = split_path(path)

		if #parts == 0 then
			return false
		end

		local cur = inner(tbl)

		for i = 1, #parts - 1 do
			cur = type(cur) == "table" and inner(cur[key_of(parts[i])]) or nil

			if type(cur) ~= "table" then
				return false
			end
		end

		if type(cur) ~= "table" then
			return false
		end

		cur[key_of(parts[#parts])] = val

		return true
	end

	local function clone_val(val, seen)
		if type(val) ~= "table" then
			return val
		end

		seen = seen or {}

		if seen[val] then
			return seen[val]
		end

		local copy = {}

		seen[val] = copy

		for k, v in pairs(val) do
			copy[clone_val(k, seen)] = clone_val(v, seen)
		end

		return copy
	end

	local function serialize_val(v, depth)
		depth = depth or 0

		if depth > 8 then
			return "..."
		end

		local tv = type(v)

		if tv == "nil" then
			return "nil"
		elseif tv == "boolean" then
			return v and "T" or "F"
		elseif tv == "number" then
			return string.format("%.6g", v)
		elseif tv == "string" then
			return string.format("%q", v)
		elseif tv == "table" then
			if type(v.sig) == "string" then
				return "S:" .. v.sig
			end

			local ks = {}

			for k in pairs(v) do
				ks[#ks + 1] = k
			end

			table.sort(ks, function(a, b)
				return tostring(a) < tostring(b)
			end)

			local parts = {}

			for i = 1, #ks do
				local k = ks[i]
				parts[#parts + 1] = tostring(k) .. "=" .. serialize_val(v[k], depth + 1)
			end

			return "{" .. table.concat(parts, ",") .. "}"
		end

		return tv
	end

	-- 怪名和 characters/ 路径都以种族开头（bug_ / cyborg_ / illuminate_）；两边种族不一样 = 跨种族
	local function cross_race(name, v)
		if type(v) ~= "string" then
			return false
		end

		local want = string.match(name, "^(%a+)_")
		local got = string.match(v, "^characters/(%a+)_")

		return want ~= nil and got ~= nil and want ~= got
	end

	local function parse_value(s)
		if s == "true" then
			return true
		elseif s == "false" then
			return false
		end

		local n = tonumber(s)

		if n ~= nil then
			return n
		end

		return s
	end

	-- 原值查询（只读，不强制落盘）；真正要写之前再落盘进 G.orig[tbl][path]
	local function peek_orig(tbl, path)
		local saved = G.orig[tbl]

		if saved and saved[path] ~= nil then
			return saved[path]
		end

		local cur = get_path(tbl, path)

		return { has = cur ~= nil, v = cur }
	end

	local function write_with_orig(tbl, path, val, rec)
		local saved = G.orig[tbl]

		if not saved then
			saved = {}
			G.orig[tbl] = saved
		end

		if saved[path] == nil then
			saved[path] = { has = rec.has, v = rec.v }
		end

		return set_path(tbl, path, val)
	end

	local function clamp_ctl_num(v, op)
		if not is_finite_num(v) then
			return nil
		end

		local lo = is_finite_num(op.min) and op.min or nil
		local hi = is_finite_num(op.max) and op.max or nil

		if op.round == true then
			v = math.floor(v + 0.5)
		end

		if lo ~= nil and v < lo then
			v = (op.round == true) and math.ceil(lo) or lo
		end

		if hi ~= nil and v > hi then
			v = (op.round == true) and math.floor(hi) or hi
		end

		return v
	end

	-- 合并 all 层与 names 层对同一字段的操作（如 K16 冷却与 K18 兵种冷却叠乘，只钳一次）
	local function combine_ctl_ops(op_all, op_name)
		if op_all == nil then
			return op_name
		end

		if op_name == nil then
			return op_all
		end

		if op_name.raw ~= nil then
			return op_name
		end

		if op_name.set ~= nil then
			-- 若 names 层是数字 set 且 all 层是纯 mult（例如 IFV 卸兵冷却 set + K16 冷却 mult），先乘再合并钳一次
			if type(op_name.set) == "number" and op_all.set == nil and op_all.raw == nil and op_all.add == nil and is_finite_num(op_all.mult) then
				local merged = {
					set = op_name.set * op_all.mult,
					round = op_name.round or op_all.round,
				}
				local lo1, lo2 = op_all.min, op_name.min
				local hi1, hi2 = op_all.max, op_name.max

				if is_finite_num(lo1) and is_finite_num(lo2) then
					merged.min = math.max(lo1, lo2)
				else
					merged.min = is_finite_num(lo2) and lo2 or (is_finite_num(lo1) and lo1 or nil)
				end

				if is_finite_num(hi1) and is_finite_num(hi2) then
					merged.max = math.min(hi1, hi2)
				else
					merged.max = is_finite_num(hi2) and hi2 or (is_finite_num(hi1) and hi1 or nil)
				end

				return merged
			end

			return op_name
		end

		if op_all.raw ~= nil or op_all.set ~= nil then
			-- all 层先 set/raw，若 names 层再叠 mult/add 极少见，直接由 names 覆盖
			return op_name
		end

		local merged = {
			round = op_all.round or op_name.round,
			only_if_pos = op_all.only_if_pos or op_name.only_if_pos,
		}

		if is_finite_num(op_all.mult) or is_finite_num(op_name.mult) then
			merged.mult = (is_finite_num(op_all.mult) and op_all.mult or 1) * (is_finite_num(op_name.mult) and op_name.mult or 1)
		end

		if is_finite_num(op_all.add) or is_finite_num(op_name.add) then
			merged.add = (is_finite_num(op_all.add) and op_all.add or 0) + (is_finite_num(op_name.add) and op_name.add or 0)
		end

		local lo1, lo2 = op_all.min, op_name.min
		local hi1, hi2 = op_all.max, op_name.max

		if is_finite_num(lo1) and is_finite_num(lo2) then
			merged.min = math.max(lo1, lo2)
		else
			merged.min = is_finite_num(lo2) and lo2 or (is_finite_num(lo1) and lo1 or nil)
		end

		if is_finite_num(hi1) and is_finite_num(hi2) then
			merged.max = math.min(hi1, hi2)
		else
			merged.max = is_finite_num(hi2) and hi2 or (is_finite_num(hi1) and hi1 or nil)
		end

		return merged
	end

	-- 对单个字段求控件层输出值；返回 (ok, new_val)
	local function eval_ctl_op(cur, orig, op, tbl, path)
		if type(op) ~= "table" then
			return false, cur
		end

		if op.raw ~= nil then
			local v

			if type(op.raw) == "function" then
				local ok, res = pcall(op.raw, cur, orig, tbl, path)

				if not ok then
					log_err(res)

					return false, cur
				end

				v = res
			else
				v = clone_val(op.raw)
			end

			if v ~= nil then
				return true, v
			end

			return false, cur
		end

		if op.set ~= nil then
			local v = op.set

			if type(v) == "table" then
				v = clone_val(v)
			elseif type(v) == "number" then
				v = clamp_ctl_num(v, op)
			end

			if v ~= nil then
				return true, v
			end

			return false, cur
		end

		if op.mult ~= nil or op.add ~= nil or op.min ~= nil or op.max ~= nil then
			if type(cur) ~= "number" or not is_finite_num(cur) then
				return false, cur
			end

			if op.only_if_pos and cur <= 0 then
				return false, cur
			end

			local v = cur

			if is_finite_num(op.mult) then
				v = v * op.mult
			end

			if is_finite_num(op.add) then
				v = v + op.add
			end

			v = clamp_ctl_num(v, op)

			if v ~= nil then
				return true, v
			end
		end

		return false, cur
	end

	-- 把数据页（未被挡）与控件层单起点套到敌人设置表上（绝不累乘）
	local function apply_table(tbl)
		tbl = inner(tbl)

		if type(tbl) ~= "table" then
			return
		end

		local info = inner(tbl.enemy_info)
		local name = type(info) == "table" and info.enemy_name

		if type(name) ~= "string" then
			return
		end

		G.touched[tbl] = true

		-- 记录原版血量（用于已经在场怪改上限 & 上限钳比例）
		local hp_rec = peek_orig(tbl, "health_info.health")

		if hp_rec.has and type(hp_rec.v) == "number" and hp_rec.v > 0 then
			G.hp_base[name] = hp_rec.v
		end

		local blocked = data_blocked()
		local ov_all = (not blocked) and G.ov["all"] or nil
		local ov_name = (not blocked) and G.ov[name] or nil
		local ctl_all = type(G.ctl) == "table" and type(G.ctl.all) == "table" and G.ctl.all or nil
		local ctl_name = type(G.ctl) == "table" and type(G.ctl.names) == "table" and G.ctl.names[name] or nil

		local paths = {}

		if not blocked then
			for p in pairs(G.common) do
				paths[p] = true
			end

			if ov_all then
				for p in pairs(ov_all) do
					paths[p] = true
				end
			end

			if ov_name then
				for p in pairs(ov_name) do
					paths[p] = true
				end
			end
		end

		if ctl_all then
			for p in pairs(ctl_all) do
				paths[p] = true
			end
		end

		if ctl_name then
			for p in pairs(ctl_name) do
				paths[p] = true
			end
		end

		-- 数据页被挡或未改该怪血量时，清空该怪的溢出减伤记录
		if blocked or not (G.common["health_info.health"] or (ov_all and ov_all["health_info.health"] ~= nil) or (ov_name and ov_name["health_info.health"] ~= nil)) then
			G.hp_over[name] = nil
		end

		for path in pairs(paths) do
			local rec = peek_orig(tbl, path)
			local val = rec.v
			local changed = false
			local data_touched_hp = false

			-- 1) 数据页层（仅在未被挡时生效）
			if not blocked then
				local cm = G.common[path]

				if cm ~= nil and rec.has and type(rec.v) == "number" then
					val = rec.v * cm
					changed = true

					if path == "health_info.health" then
						data_touched_hp = true
					end
				end

				local oa = ov_all and ov_all[path]

				if oa ~= nil and rec.has then
					if type(oa) == "table" then
						if type(rec.v) == "number" then
							val = rec.v * oa.mult
							changed = true

							if path == "health_info.health" then
								data_touched_hp = true
							end
						end
					else
						val = oa
						changed = true

						if path == "health_info.health" then
							data_touched_hp = true
						end
					end
				end

				local on = ov_name and ov_name[path]

				if on ~= nil then
					if type(on) == "table" then
						if type(rec.v) == "number" then
							val = rec.v * on.mult
							changed = true

							if path == "health_info.health" then
								data_touched_hp = true
							end
						end
					else
						val = on
						changed = true

						if path == "health_info.health" then
							data_touched_hp = true
						end
					end
				end

				if data_touched_hp and type(val) == "number" then
					val = math.max(1, val)

					local cap = cap_for_name(name)

					if val > cap then
						G.hp_over[name] = val / cap
						val = cap
					else
						G.hp_over[name] = nil
					end
				end
			end

			-- 2) 控件层（不受客机挡数据页影响；all 仅改原本就有的字段）
			local op_all = (ctl_all and rec.has) and ctl_all[path] or nil
			local op_name = ctl_name and ctl_name[path] or nil

			if op_all or op_name then
				local op = combine_ctl_ops(op_all, op_name)
				local ok_c, new_val = eval_ctl_op(val, rec.v, op, tbl, path)

				if ok_c then
					val = new_val
					changed = true

					if path == "health_info.health" and type(val) == "number" then
						val = math.max(1, math.min(cap_for_name(name), val))
					end
				end
			end

			if changed then
				write_with_orig(tbl, path, val, rec)
			end
		end
	end

	-- 不带 enemy_info 的单位设置表（如光能追踪球）
	local function apply_unit_table(upath, tbl)
		tbl = inner(tbl)

		if type(tbl) ~= "table" or type(upath) ~= "string" then
			return
		end

		local ops = type(G.ctl) == "table" and type(G.ctl.units) == "table" and G.ctl.units[upath] or nil

		if type(ops) ~= "table" then
			return
		end

		G.unit_touched[tbl] = upath

		for path, op in pairs(ops) do
			local rec = peek_orig(tbl, path)
			local ok_c, new_val = eval_ctl_op(rec.v, rec.v, op, tbl, path)

			if ok_c then
				write_with_orig(tbl, path, new_val, rec)
			end
		end
	end

	local function unit_tables_for_path(upath)
		local lsm = rawget(_G, "LuaSettingsManager")

		if type(lsm) ~= "table" or type(lsm.get_settings_by_unit_path) ~= "function" then
			return nil
		end

		local list, seen = {}, {}

		local function add(tbl)
			tbl = inner(tbl)

			if type(tbl) == "table" and not seen[tbl] then
				seen[tbl] = true
				list[#list + 1] = tbl
			end
		end

		local ok, base = pcall(lsm.get_settings_by_unit_path, lsm, upath)

		if not ok or type(base) ~= "table" then
			return false
		end

		add(base)

		local ups = inner(base).upgrade_info
		local n = type(ups) == "table" and #ups or 0

		if type(ups) == "table" and ups.type == "bitmask" then
			n = math.pow(2, n)
		end

		if type(lsm.get_modified_settings) == "function" then
			for k = 1, n do
				local ok2, mt = pcall(lsm.get_modified_settings, lsm, upath, k)

				if ok2 then
					add(mt)
				end
			end
		end

		return list
	end

	local function restore_saved(base)
		if type(base) ~= "table" then
			return
		end

		for tbl, saved in pairs(base) do
			for path, s in pairs(saved) do
				if s.has then
					set_path(tbl, path, s.v)
				else
					local parts = split_path(path)
					local cur = inner(tbl)

					for i = 1, #parts - 1 do
						cur = type(cur) == "table" and inner(cur[key_of(parts[i])]) or nil
					end

					if type(cur) == "table" then
						cur[key_of(parts[#parts])] = nil
					end
				end
			end
		end
	end

	local function restore_all()
		restore_saved(G.orig)
		restore_saved(G.base)
		restore_saved(G.cbase)
		G.orig = setmetatable({}, { __mode = "k" })
		G.base = setmetatable({}, { __mode = "k" })
		G.cbase = setmetatable({}, { __mode = "k" })
		G.hp_over = {}
	end

	local function collect_known_enemy_tables()
		local lsm = rawget(_G, "LuaSettingsManager")

		if type(lsm) == "table" and type(lsm.unit_path_to_settings_iterator) == "function" then
			local ok_it, iter, inv, init = pcall(lsm.unit_path_to_settings_iterator, lsm)

			if ok_it and type(iter) == "function" then
				for _, tbl in iter, inv, init do
					local t0 = inner(tbl)
					local ei = type(t0) == "table" and inner(t0.enemy_info) or nil

					if type(ei) == "table" and type(ei.enemy_name) == "string" then
						G.touched[t0] = true
					end
				end
			end
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and type(sm.get_current_state_name) == "function" and sm:get_current_state_name() == "game"
			and type(sm.get_current_state) == "function" and sm:get_current_state() or nil
		local em = type(st) == "table" and st.entity_manager or nil

		if type(em) == "table" then
			local ea = rawget(_G, "EntityAux")

			if type(em.get_slave_entities) == "function" then
				local ok_e, enemies = pcall(em.get_slave_entities, em, "enemy")

				if ok_e and type(enemies) == "table" then
					for unit, ctx in pairs(enemies) do
						local es = (type(ctx) == "table" and type(ctx.state) == "table") and ctx.state or nil

						if not es and type(ea) == "table" and type(ea.state) == "function" then
							local ok_s, st_e = pcall(ea.state, unit, "enemy")

							if ok_s and type(st_e) == "table" then
								es = st_e
							end
						end

						local s = type(es) == "table" and inner(es.settings) or nil
						local ei = type(s) == "table" and inner(s.enemy_info) or nil

						if type(ei) == "table" and type(ei.enemy_name) == "string" then
							G.touched[s] = true
						end
					end
				end
			end
		end
	end

	local function reapply_all()
		restore_all()

		local want_data = (not data_blocked()) and (next(G.ov) ~= nil or next(G.common) ~= nil)
		local want_ctl = has_ctl()

		if not want_data and not want_ctl then
			G.ctl_pending = false

			return
		end

		pcall(collect_known_enemy_tables)

		for tbl in pairs(G.touched) do
			pcall(apply_table, tbl)
		end

		local wait_units = 0

		if type(G.ctl) == "table" and type(G.ctl.units) == "table" then
			for upath in pairs(G.ctl.units) do
				local list = unit_tables_for_path(upath)

				if list == nil then
					wait_units = wait_units + 1
				elseif type(list) == "table" then
					for _, utbl in ipairs(list) do
						pcall(apply_unit_table, upath, utbl)
					end
				end
			end
		end

		for utbl, upath in pairs(G.unit_touched) do
			if type(G.ctl) == "table" and type(G.ctl.units) == "table" and G.ctl.units[upath] then
				pcall(apply_unit_table, upath, utbl)
			end
		end

		G.ctl_pending = wait_units > 0
	end

	--------------------------------------------------------------------------
	-- 2026-11-18 V0.96 / 2026-11-20：本机是不是客机（G.guest 语义不变，ack 和状态区还在用）
	--------------------------------------------------------------------------
	local function is_guest()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if sm and sm:get_current_state_name() == "game" then
			local st = sm:get_current_state()

			if type(st) == "table" and st.is_server ~= nil then
				return st.is_server == false
			end
		end

		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or not lobby.lobby or type(lobby.is_valid) ~= "function" or type(lobby.is_host) ~= "function" then
			return false
		end

		local ok_v, valid = pcall(lobby.is_valid, lobby)

		if not (ok_v and valid) then
			return false
		end

		local ok, host = pcall(lobby.is_host, lobby)

		return ok and host == false
	end

	--------------------------------------------------------------------------
	-- 已经在场的怪：按新血量上限调当前血量（保持原来的血条比例），主从两端改对
	--------------------------------------------------------------------------
	local function unit_enemy_name(unit)
		if not unit then
			return nil
		end

		local ea = rawget(_G, "EntityAux")

		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_e, es = pcall(ea.state, unit, "enemy")
			local s = ok_e and type(es) == "table" and inner(es.settings) or nil
			local ei = type(s) == "table" and inner(s.enemy_info) or nil

			if type(ei) == "table" and type(ei.enemy_name) == "string" then
				return ei.enemy_name, s
			end
		end

		local lsm = rawget(_G, "LuaSettingsManager")

		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok_s, s = pcall(lsm.get_settings_by_unit, lsm, unit)
			s = ok_s and inner(s) or nil

			local ei = type(s) == "table" and inner(s.enemy_info) or nil

			if type(ei) == "table" and type(ei.enemy_name) == "string" then
				return ei.enemy_name, s
			end
		end

		return nil, nil
	end

	local function health_target_raw(name, force_base)
		local base = G.hp_base[name]

		if force_base or data_blocked() then
			if type(base) == "number" and base > 0 then
				return base
			end

			return nil
		end

		local ov = G.ov[name]
		local hp = ov and ov["health_info.health"]

		if type(hp) == "number" and hp > 0 then
			return hp
		end

		if type(hp) == "table" and type(hp.mult) == "number" then
			if type(base) == "number" and base > 0 then
				return math.max(1, math.floor(base * hp.mult + 0.5))
			end

			return nil
		end

		local ov_all = G.ov["all"]
		local hp_all = ov_all and ov_all["health_info.health"]

		if type(hp_all) == "number" and hp_all > 0 then
			return hp_all
		end

		if type(hp_all) == "table" and type(hp_all.mult) == "number" then
			if type(base) == "number" and base > 0 then
				return math.max(1, math.floor(base * hp_all.mult + 0.5))
			end

			return nil
		end

		if type(base) ~= "number" or base <= 0 then
			return nil
		end

		local mult = G.common["health_info.health"] or 1

		return math.max(1, math.floor(base * mult + 0.5))
	end

	local function get_health_master_state(em, u)
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local hgrp = type(groups) == "table" and groups.health or nil

			if type(hgrp) == "table" and type(hgrp.master) == "table" then
				local ctx = hgrp.master[u]

				if type(ctx) == "table" and type(ctx.state) == "table" then
					return ctx.state
				end
			end

			if type(em.get_master_entities) == "function" then
				local ok_m, masters = pcall(em.get_master_entities, em, "health")

				if ok_m and type(masters) == "table" then
					local ctx = masters[u]

					if type(ctx) == "table" and type(ctx.state) == "table" then
						return ctx.state
					end
				end
			end
		end

		local ea = rawget(_G, "EntityAux")

		if type(ea) == "table" and type(ea.state_master) == "function" then
			if type(ea.has_component_master) == "function" then
				local ok_h, has = pcall(ea.has_component_master, u, "health")

				if not (ok_h and has) then
					return nil
				end
			end

			local ok_s, hs = pcall(ea.state_master, u, "health")

			if ok_s and type(hs) == "table" then
				return hs
			end
		end

		return nil
	end

	local function get_health_slave_state(em, u)
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local hgrp = type(groups) == "table" and groups.health or nil

			if type(hgrp) == "table" and type(hgrp.slave) == "table" then
				local ctx = hgrp.slave[u]

				if type(ctx) == "table" and type(ctx.state) == "table" then
					return ctx.state
				end
			end

			if type(em.get_slave_entities) == "function" then
				local ok_s, slaves = pcall(em.get_slave_entities, em, "health")

				if ok_s and type(slaves) == "table" then
					local ctx = slaves[u]

					if type(ctx) == "table" and type(ctx.state) == "table" then
						return ctx.state
					end
				end
			end
		end

		local ea = rawget(_G, "EntityAux")

		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_s, hs = pcall(ea.state, u, "health")

			if ok_s and type(hs) == "table" then
				return hs
			end
		end

		return nil
	end

	local function collect_live_enemies(em)
		local list, seen = {}, {}

		if type(em.get_slave_entities) == "function" then
			local ok_s, slaves = pcall(em.get_slave_entities, em, "enemy")

			if ok_s and type(slaves) == "table" then
				for u in pairs(slaves) do
					if not seen[u] then
						seen[u] = true
						list[#list + 1] = u
					end
				end
			end
		end

		if #list == 0 and type(em.all_slaves_iterator) == "function" then
			local ok_i, iter, inv, init = pcall(em.all_slaves_iterator, em, "enemy")

			if ok_i and type(iter) == "function" then
				for u in iter, inv, init do
					if not seen[u] then
						seen[u] = true
						list[#list + 1] = u
					end
				end
			end
		end

		return list
	end

	local function is_unit_owned(u, m_hs)
		local ea = rawget(_G, "EntityAux")

		if type(ea) == "table" and type(ea.owned) == "function" then
			local ok, yes = pcall(ea.owned, u)

			if ok and yes ~= nil then
				return yes == true
			end
		end

		return m_hs ~= nil
	end

	local function hs_already_on_base(hs, want)
		if type(hs) ~= "table" then
			return false
		end

		local b = hs._hb_bus_hp_base
		local a = hs._hb_bus_hp_applied

		if type(b) == "number" and type(a) == "number"
			and math.abs(b - want) < 1 and math.abs((tonumber(hs.max_hitpoints) or 0) - a) < 1 then
			return true
		end

		return false
	end

	local function patch_live_health(force_restore)
		if data_blocked() and not force_restore then
			return
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and sm:get_current_state()

		if type(st) ~= "table" or sm:get_current_state_name() ~= "game" then
			return
		end

		local em = st.entity_manager

		if type(em) ~= "table" then
			return
		end

		local hcomp = type(em.components) == "table" and em.components.health or nil
		local bus = rawget(_G, "HellBoxBus")
		local U = rawget(_G, "Unit")
		local any_changed = false

		for _, unit in ipairs(collect_live_enemies(em)) do
			local ok, err = pcall(function()
				if type(U) == "table" and type(U.alive) == "function" then
					local ok_a, alive = pcall(U.alive, unit)

					if not (ok_a and alive) then
						return
					end
				end

				local name, settings = unit_enemy_name(unit)

				if not name then
					return
				end

				if not G.hp_base[name] and type(settings) == "table" then
					local hp_rec = peek_orig(settings, "health_info.health")

					if hp_rec.has and type(hp_rec.v) == "number" and hp_rec.v > 0 then
						G.hp_base[name] = hp_rec.v
					end
				end

				local raw_want = health_target_raw(name, force_restore == true)

				if not raw_want then
					return
				end

				local cap = cap_for_name(name)

				if type(bus) == "table" and type(bus.hp_cap) == "function" then
					local ok_c, bcap = pcall(bus.hp_cap, unit)

					if ok_c and is_finite_num(bcap) and bcap > 0 then
						cap = math.min(cap, bcap)
					end
				end

				local want = math.max(1, math.min(cap, math.floor(raw_want + 0.5)))

				if not (force_restore == true or data_blocked()) then
					if raw_want > cap then
						G.hp_over[name] = raw_want / cap
					else
						G.hp_over[name] = nil
					end
				end

				local m_hs = get_health_master_state(em, unit)
				local s_hs = get_health_slave_state(em, unit)
				local owned = is_unit_owned(unit, m_hs)

				if owned and type(m_hs) == "table" then
					if not hs_already_on_base(m_hs, want) then
						local old_max = tonumber(m_hs.max_hitpoints) or 0

						if math.abs(old_max - want) >= 1 or (m_hs._hb_bus_hp_base ~= nil and math.abs(m_hs._hb_bus_hp_base - want) >= 1) then
							local cur_hp = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints) or old_max
							local dead = (m_hs.is_dead == true) or (type(s_hs) == "table" and s_hs.is_dead == true)

							m_hs.max_hitpoints = want

							-- 血 <= 0（倒地 / 死）只改上限不拉血
							if not dead and cur_hp > 0 then
								local ratio = old_max > 0 and math.max(0, math.min(1, cur_hp / old_max)) or 1
								local new_hp = math.max(1, math.min(want, ratio * want))

								if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
									pcall(hcomp.set_protected, hcomp, m_hs, "hitpoints_real", new_hp)
								else
									m_hs.hitpoints_real = new_hp
								end

								m_hs.hitpoints = math.ceil(new_hp)
							end

							m_hs.dirty = true

							if m_hs._hb_bus_hp_base ~= nil then
								m_hs._hb_bus_hp_base = want
								m_hs._hb_bus_hp_applied = want
							end

							any_changed = true
						end
					end
				end

				-- 从端只改 max_hitpoints（hitpoints 由网络同步，绝不动）
				if type(s_hs) == "table" and s_hs ~= m_hs then
					if not hs_already_on_base(s_hs, want) then
						local s_old = tonumber(s_hs.max_hitpoints) or 0

						if math.abs(s_old - want) >= 1 or (s_hs._hb_bus_hp_base ~= nil and math.abs(s_hs._hb_bus_hp_base - want) >= 1) then
							s_hs.max_hitpoints = want

							if s_hs._hb_bus_hp_base ~= nil then
								s_hs._hb_bus_hp_base = want
								s_hs._hb_bus_hp_applied = want
							end

							any_changed = true
						end
					end
				end
			end)

			if not ok then
				log_err(err)
			end
		end

		if any_changed and type(bus) == "table" and type(bus.scan_hp) == "function" then
			pcall(bus.scan_hp, st)
		end
	end

	-- 导出：数据页血量超出网络上限（32000 / 500000）时折算的减伤比例（1 / 溢出倍率）
	G.hp_over_dr = function(unit)
		if data_blocked() or not unit or type(G.hp_over) ~= "table" or next(G.hp_over) == nil then
			return 1.0
		end

		local name = unit_enemy_name(unit)
		local ratio = name and G.hp_over[name] or nil

		if is_finite_num(ratio) and ratio > 1.0 then
			return 1.0 / ratio
		end

		return 1.0
	end

	G.data_blocked = data_blocked
	G.patch_live_health = patch_live_health

	local function count_overrides(ov)
		local n = 0

		for _ in pairs(ov) do
			n = n + 1
		end

		return n
	end

	--------------------------------------------------------------------------
	-- 命令（数据页：reset 不清控件层）
	--------------------------------------------------------------------------
	local function apply_command(text)
		text = (text or ""):gsub("%s+$", "")

		if text == "reset" then
			G.ov = {}
			G.common = {}
			G.hp_over = {}
			reapply_all()

			local ok, err = pcall(patch_live_health, false)

			if not ok then
				log_err(err)
			end

			return "ok:reset"
		end

		local common, ov = {}, {}
		local errors = 0
		local has_common, has_set = false, false

		for part in string.gmatch(text, "[^;]+") do
			local k, body = string.match(part, "^%s*([%w_]+)%s*=%s*(.-)%s*$")

			if k == "common" then
				has_common = true

				for entry in string.gmatch(body .. ",", "([^,]+),") do
					local path, mult = string.match(entry, "^%s*([%w_%.]+)%s*%*%s*([%d%.]+)%s*$")
					local n = tonumber(mult)

					if path and n and n >= 0 and n <= 100 then
						common[path] = n
					elseif string.gsub(entry, "%s", "") ~= "" then
						errors = errors + 1
					end
				end
			elseif k == "set" then
				has_set = true

				for entry in string.gmatch(body .. ",", "([^,]+),") do
					local keypath, val = string.match(entry, "^%s*([%w_%.]+)%s*=%s*(.-)%s*$")
					local mkey, mval = string.match(entry, "^%s*([%w_%.]+)%s*%*%s*([%d%.]+)%s*$")

					-- 2026-11-14：「怪名.路径*倍数」= 这只怪这一项按自己的原值乘（数据修改页的倍率）
					if not keypath and mkey and tonumber(mval) and tonumber(mval) <= 100 then
						local name, path = string.match(mkey, "^([%w_]+)%.(.+)$")

						if name then
							ov[name] = ov[name] or {}
							ov[name][path] = { mult = tonumber(mval) }
						else
							errors = errors + 1
						end
					elseif not keypath then
						errors = errors + 1
					else
						local name, path = string.match(keypath, "^([%w_]+)%.(.+)$")

						if not name then
							errors = errors + 1
						elseif val ~= "default" then
							local v = parse_value(val)

							if cross_race(name, v) then
								-- 2026-11-19：别的种族的怪 / 投掷物不认（这张图没加载那个种族的资源，会闪退）。
								-- 新界面只列本种族；这里兜底以前存的块。
								G.cross_skipped = (G.cross_skipped or 0) + 1
								if rawget(_G, "HellBoxLog") then
									HellBoxLog("enemy_params", "跳过跨种族：" .. name .. "." .. path .. "=" .. val)
								end
							else
								ov[name] = ov[name] or {}
								ov[name][path] = v
							end
						end
					end
				end
			elseif k then
				return "err:不认识的键：" .. k
			end
		end

		if not has_common and not has_set then
			return "err:看不懂的命令"
		end

		-- 只替换发来的那一段，另一段保持
		if has_common then
			G.common = common
		end

		if has_set then
			G.ov = ov
		end

		reapply_all()

		local ok, err = pcall(patch_live_health, false)

		if not ok then
			log_err(err)
		end

		return string.format("ok:n=%d;c=%d;bad=%d", count_overrides(ov), count_overrides(common), errors)
	end

	G.apply = apply_command  -- 2026-11-14：data_live.lua（数据修改页）每秒读文件后调它

	--------------------------------------------------------------------------
	-- 1.3 节：控件层 API（G.set_ctl_layer）
	--------------------------------------------------------------------------
	local function clean_ctl_layer(layer)
		local out = { all = {}, names = {}, units = {} }

		if type(layer) ~= "table" then
			return out
		end

		if type(layer.all) == "table" then
			for path, op in pairs(layer.all) do
				if type(path) == "string" and type(op) == "table" and next(op) ~= nil then
					out.all[path] = op
				end
			end
		end

		if type(layer.names) == "table" then
			for ename, ops in pairs(layer.names) do
				if type(ename) == "string" and type(ops) == "table" and next(ops) ~= nil then
					out.names[ename] = ops
				end
			end
		end

		if type(layer.units) == "table" then
			for upath, ops in pairs(layer.units) do
				if type(upath) == "string" and type(ops) == "table" and next(ops) ~= nil then
					out.units[upath] = ops
				end
			end
		end

		return out
	end

	local function calc_ctl_sig(clean)
		if next(clean.all) == nil and next(clean.names) == nil and next(clean.units) == nil then
			return ""
		end

		return serialize_val(clean, 0)
	end

	local function set_ctl_layer(layer, sig)
		local clean = clean_ctl_layer(layer)
		local next_sig = (type(sig) == "string") and sig or calc_ctl_sig(clean)

		if next_sig == G.ctl_sig and not G.ctl_pending then
			return false
		end

		G.ctl = clean
		G.ctl_sig = next_sig
		reapply_all()
		pcall(patch_live_health, false)

		return true
	end

	G.set_ctl_layer = function(layer, sig)
		local ok, res = pcall(set_ctl_layer, layer, sig)

		if not ok then
			log_err(res)

			return false
		end

		return res
	end

	--------------------------------------------------------------------------
	-- 挂点：LoadoutSettings.get_upgraded_settings
	--------------------------------------------------------------------------
	local function unit_path_for(unit, res)
		local U = rawget(_G, "Unit")

		if unit and type(U) == "table" and type(U.get_data) == "function" then
			local ok, sp = pcall(U.get_data, unit, "settings_path")

			if ok and type(sp) == "string" and sp ~= "" then
				return sp
			end
		end

		local r = inner(res)

		if type(r) == "table" then
			if type(r.unit_path) == "string" and r.unit_path ~= "" then
				return r.unit_path
			end

			if type(r.settings_path) == "string" and r.settings_path ~= "" then
				return r.settings_path
			end
		end

		return nil
	end

	local function hook_loadout()
		local cls = rawget(_G, "LoadoutSettings")

		if type(cls) ~= "table" or type(cls.get_upgraded_settings) ~= "function" or rawget(cls, "_enemy_params_hooked") then
			return
		end

		local orig = cls.get_upgraded_settings

		cls.get_upgraded_settings = function(unit, upgrade, ...)
			local res = orig(unit, upgrade, ...)

			if type(res) == "table" then
				local r0 = inner(res)
				local ei = type(r0) == "table" and inner(r0.enemy_info) or nil
				local is_enemy_tbl = type(ei) == "table" and type(ei.enemy_name) == "string"

				if is_enemy_tbl then
					G.touched[r0] = true
				end

				local need_data = (not data_blocked()) and (next(G.ov) ~= nil or next(G.common) ~= nil)
				local need_ctl = has_ctl()

				if need_data or need_ctl then
					if is_enemy_tbl then
						pcall(apply_table, r0)
					elseif need_ctl and type(G.ctl.units) == "table" and next(G.ctl.units) ~= nil then
						local upath = unit_path_for(unit, r0)

						if upath and G.ctl.units[upath] then
							pcall(apply_unit_table, upath, r0)
						end
					end
				end
			end

			return res
		end
		cls._enemy_params_hooked = true
	end

	--------------------------------------------------------------------------
	-- 状态区
	--------------------------------------------------------------------------
	local function clean(s)
		return (tostring(s or ""):gsub("[%c]", " "))
	end

	local function fmt_overrides()
		local out = {}

		for name, fields in pairs(G.ov) do
			for path, val in pairs(fields) do
				if type(val) == "table" then
					out[#out + 1] = name .. "." .. path .. "*" .. tostring(val.mult)
				else
					out[#out + 1] = name .. "." .. path .. "=" .. tostring(val)
				end
			end
		end

		table.sort(out)

		return table.concat(out, ",")
	end

	local function fmt_common()
		local out = {}

		for path, mult in pairs(G.common) do
			out[#out + 1] = path .. "*" .. tostring(mult)
		end

		table.sort(out)

		return table.concat(out, ",")
	end

	local function build_status()
		local lines = {}
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local where = sm and sm:get_current_state_name() or "boot"
		local st = sm and sm:get_current_state()
		local race = ""

		if type(st) == "table" and type(st.generated_level) == "table" then
			race = tostring(st.generated_level.enemy or "")
		end

		lines[#lines + 1] = "ok=1"
		lines[#lines + 1] = string.format("where=%s;race=%s;guest=%d", clean(where), race, G.guest and 1 or 0)
		lines[#lines + 1] = "n=" .. count_overrides(G.ov)
		lines[#lines + 1] = "c=" .. count_overrides(G.common)
		lines[#lines + 1] = "common=" .. clean(fmt_common())
		lines[#lines + 1] = "seq=" .. tostring(G.seq or 0)
		lines[#lines + 1] = "p=" .. clean(fmt_overrides())
		lines[#lines + 1] = "res=" .. clean(G.result)

		if G.last_error then
			lines[#lines + 1] = "err=" .. clean(G.last_error)
		end

		return table.concat(lines, "\n")
	end

	local function publish()
		local ok, text = pcall(build_status)

		if not ok then
			text = "ok=0\nerr=" .. clean(text)
		end

		local bytes = { text:byte(1, -1) }

		if #bytes > OUT_BYTES then
			bytes = { text:sub(1, OUT_BYTES):byte(1, -1) }
		end

		for i = 1, #bytes do
			t[OUT0 + 1 + i] = bytes[i]
		end

		t[OUT0 + 1] = #bytes

		local seq = (t[OUT0] or 0) + 1

		if seq > 1e9 then
			seq = 1
		end

		t[OUT0] = seq
	end

	local function poll_mailbox()
		local seq = t[6]

		if seq == G.seq then
			return false
		end

		G.seq = seq

		local len = t[8]
		local bytes

		if type(len) == "number" and len >= 0 and len <= CMD_BYTES and len % 1 == 0 then
			bytes = {}

			for i = 1, len do
				local b = t[B0 + i - 1]

				if type(b) ~= "number" or b < 0 or b > 255 or b % 1 ~= 0 then
					bytes = nil

					break
				end

				bytes[i] = string.char(b)
			end
		end

		if bytes then
			local ok, res = pcall(apply_command, table.concat(bytes))

			G.result = ok and res or "err:" .. tostring(res)
		else
			G.result = "err:命令坏了"
		end

		t[7] = seq

		return true
	end

	local function tick(dt)
		local changed = poll_mailbox()

		hook_loadout()

		-- 客机 / 数据页被挡边沿切换：被挡 -> 放回数据页（控件层另算）；不被挡 -> 重套 + patch_live_health
		local guest = is_guest()

		if guest ~= (G.guest == true) then
			G.guest = guest
			changed = true
		end

		local blocked = data_blocked()

		if G._data_blocked == nil then
			G._data_blocked = blocked
		elseif blocked ~= G._data_blocked then
			G._data_blocked = blocked
			reapply_all()
			pcall(patch_live_health, blocked)
			changed = true
		elseif G.ctl_pending and has_ctl() then
			reapply_all()
		end

		timer = timer - (dt or 0)

		if changed or timer <= 0 then
			timer = REFRESH

			publish()
		end
	end

	G.tick = tick

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_enemy_params_hooked") then
		local orig = wm.update

		G.wrapped = function(self, dt, ...)
			local ok, err = pcall(tick, dt)

			if not ok then
				log_err(err)
			end

			return orig(self, dt, ...)
		end
		wm.update = G.wrapped
		wm._enemy_params_hooked = true
	end
end
