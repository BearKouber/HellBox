-- HellBox 控件游戏侧敌军公共底子与 K16（hellbox_controls_enemy.lua，2026-12-05 批次 5 B/C 部分）
-- 共用全局 HellBoxControls 表：
-- 1) 敌军表层构建器（1.3 节）：C.add_enemy_layer_contrib / C.build_enemy_layer / C.sync_enemy_layer；
-- 2) 敌军公共底子（1.4 节 + C-0 优化）：
--    - 移速拦截（EnemyComponent.update_masters + with_overrides 临时换 EnemyHelper.calculate_movement，只在主端，钳 0.2～2.5）；
--    - 单位指纹 C.enemy_roll(unit, salt)（EntityAux.go_id + 本关种子 Park-Miller 整数哈希，各机器一致）；
--    - 统一死亡事件 C.on_enemy_dead、新刷怪 C.on_enemy_spawned 与扫描闸门 C.add_enemy_scan_gate（无活跃闸门与回调时跳过；首见算 info、死亡只刷新 owned；关→开首帧记 preexisting 不补发 spawned）；
--    - 敌人地面蓝圈 C.enemy_ring(unit, radius)（复用必装的 effects/hb_tesla_ring_* 5 档粒子，每 0.5 秒本地重画）；
-- 3) 数据页怪物血量超限折减伤接入（3.1 节）：EnemyParamsMod.hp_over_dr 伤害总线贡献者；
-- 4) K16 全量（B 部分 6 个 + C 部分 5 个 + D-0 重构）：E097 血量倍率、E098 护甲（脱甲含部位甲 / 加甲）、
--    E099 虚拟能量盾（护盾血层）、E100 光能原生护盾回复、E101 控制免疫（主端 + 从端预测拦截）、
--    E102 脱战自动回血、E103 移速与冲锋移速、E104 攻击与技能冷却、E105 攻击附魔、
--    E106 散布与狙击蓄力、E107 鬼城手电筒照怪减速。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	-- 运行期状态表（全部在 reset_enemy 跨局清空，踩坑 #20）
	C._enemy_layer_contribs = C._enemy_layer_contribs or {}
	C._enemy_layer_order = C._enemy_layer_order or {}
	C._enemy_layer_acc = C._enemy_layer_acc or 0.5
	C._enemy_speed_contribs = C._enemy_speed_contribs or {}
	C._enemy_speed_order = C._enemy_speed_order or {}
	C._enemy_dead_cbs = C._enemy_dead_cbs or {}
	C._enemy_dead_order = C._enemy_dead_order or {}
	C._enemy_dead_active = C._enemy_dead_active or {}
	C._enemy_spawn_cbs = C._enemy_spawn_cbs or {}
	C._enemy_spawn_order = C._enemy_spawn_order or {}
	C._enemy_spawn_active = C._enemy_spawn_active or {}
	C._enemy_scan_gates = C._enemy_scan_gates or {}
	C._enemy_scan_gate_order = C._enemy_scan_gate_order or {}
	C._enemy_scan_state = C._enemy_scan_state or nil
	C._enemy_roll_cache = C._enemy_roll_cache or {}
	C._enemy_track = C._enemy_track or {}
	C._enemy_ring_last = C._enemy_ring_last or {}
	C._enemy_prune_acc = C._enemy_prune_acc or 0
	-- K16 C/D-0 运行时状态表（均带时间戳并在 reset_enemy 跨局清空，踩坑 #20）
	C._k16_vshield_fx = C._k16_vshield_fx or {}
	C._k16_vshield_sig = C._k16_vshield_sig or ""
	C._k16_last_hit = C._k16_last_hit or {}
	C._k16_imm_added = C._k16_imm_added or {}
	C._k16_enchant_cd = C._k16_enchant_cd or {}
	C._k16_light_lit = C._k16_light_lit or {}
	C._k16_light_active_flag = C._k16_light_active_flag or false
	C._k16_light_acc = C._k16_light_acc or 0.2
	C._k16_rt_acc = C._k16_rt_acc or 0.25
	C._k16_rt_dt = C._k16_rt_dt or 0

	-- better_gear.lua 修改的全部 7 个敌军设置表字段（控件层严禁触碰，供自检核对）
	C.BETTER_GEAR_ENEMY_FIELDS = {
		["enemy_info.power"] = true,
		["enemy_info.attack_range_shoot_max"] = true,
		["enemy_info.z_direction"] = true,
		["health_info.health"] = true,
		["enemy_info.movement_speed"] = true,
		["enemy_info.patrol_speed"] = true,
		["enemy_info.wounded_movement_speed"] = true,
	}

	-- 1.4.5 敌人地面蓝圈粒子档位（与 better_icons.py:55-59、better_gear.lua:1972-1979 完全一致；
	-- build.py:1301-1302 装 HellBox 时无条件调 install_icons 安装，不依赖开「更好的战略配备」）
	C.ENEMY_RING_BASE = 8
	C.ENEMY_RING_SIZES = {
		{ 0.75, "effects/hb_tesla_ring_075x" },
		{ 0.9375, "effects/hb_tesla_ring_094x" },
		{ 1.0, "effects/hb_tesla_ring_1x" },
		{ 1.25, "effects/hb_tesla_ring_125x" },
		{ 1.5625, "effects/hb_tesla_ring_156x" },
	}

	-- E103：绕开 EnemyHelper.calculate_movement、在冲锋态设 wanted_speed=0 并直读 rush_movement_speed 的 3 个兵种
	-- （bug_tank_states.lua:408-416, cyborg_dog_states.lua:415-423；绝不含走 calculate_movement 的 bug_boss / cyborg_boss / cyborg_ifv）
	C.E103_DIRECT_RUSH_ENEMIES = {
		"bug_tank",
		"bug_tank_heavy",
		"cyborg_dog",
	}

	-- E104：全状态机逐行源码实查通过的攻击与技能冷却白名单（正向乘法，钳 >= 0.25s；与 better_gear 7 字段零重叠）
	-- 明确剔除死字段：shoot_cooldown_time（IFV L35 官方 bug 每帧清零）、can_teleport / 死 confuse_cooldown 等；
	-- 明确剔除非冷却：shoot_charge（E106）、shield_regen_delay（E100）、前摇/动作时长。
	C.E104_ALL_COOLDOWN_PATHS = {
		"enemy_info.shoot_cooldown",
		"enemy_info.rush_cooldown",                  -- 与 K18 冲锋冷却共用，叠乘只钳一次
		"enemy_info.aoe_cooldown",
		"enemy_info.burrow_cooldown",                -- 与 K18 穿刺虫钻地冷却共用，叠乘只钳一次
		"enemy_info.shield_wall_cooldown",           -- 与 K18 方尖碑放墙冷却共用，叠乘只钳一次
		"enemy_info.spawn_group_cooldown",           -- 与 K18 IFV 卸兵冷却共用，叠乘只钳一次
		"enemy_info.spawn_interval",
		"enemy_info.turret_turn_cooldown",
		"enemy_info.teleport_cooldown",
		"enemy_info.emergency_teleport_cooldown",
		"enemy_info.teleport_cooldown_on_success",
		"enemy_info.confuse_cooldown",
		"enemy_info.confuse_start_cooldown",
		"enemy_info.avoid_cooldown",
		"enemy_info.avoid_start_cooldown",
		"enemy_info.jump_cooldown",
		"enemy_info.spawn_adds_cooldown",
		"enemy_info.add_spawns_cooldown",
		"enemy_info.confuse_bombs_time_between_waves",
		"enemy_info.death_bombs_time_between_waves",
	}

	-- E104：仅对连发扫射型敌人缩放 weapon_info.firerate（enemy_component.lua:1247 倒数方向 60/firerate），
	-- 严格排除 4 个 0.1s/1.0s 单发窗口型（cyborg_soldier_cannon / cyborg_ifv / illuminate_hunter / illuminate_hunter_elite）
	-- 防止调快冷却把单发狙/主炮裂变成双发连射，并排除 4 个不走 shoot_event 的死字段兵种。
	C.E104_FIRERATE_ENEMIES = {
		"cyborg_initiate",
		"cyborg_hulk",
		"cyborg_hulk_assassinate",
	}

	-- E106：普通与精英光能狙击手（独立状态机 illuminate_hunter_states.lua:243 与 illuminate_hunter_elite_states.lua:243）
	C.E106_SNIPER_ENEMIES = {
		"illuminate_hunter",
		"illuminate_hunter_elite",
	}

	-- E099：原版护盾受击蓝色火花粒子（lua__settings__effect_settings.lua:3273, 3462, 3897）
	C.E099_SHIELD_PARTICLE = "effects/surface_effects/projectile_shield"

	-- E101：控制免疫勾选项 -> 原版 StatusLookup / StatusElementLookup 映射表（lua__settings__status_settings.lua:3-211）
	-- - 眩晕：status="stun" + element="generic_stun"（覆盖 flashbang_stun/bullet_stun/flashbang_slow/dog_hit_obstacle_stun）
	-- - 减速与静滞：status="slow"（覆盖 lightning_slow_static/poison_slow/barbwire_slow/地形减速等，并联动拦截 E107 怕光减速）
	-- - 击倒：status="knockdown" + element="knockdown"（覆盖 regular_knockdown）
	-- - 毒液：element="poison"（覆盖 poison_damage/poison_medium_damage/heavy_poison_damage/poison_slow/poison_heavy_slow）
	-- - 电击：element="lightning"（覆盖 lightning_slow/lightning_slow_static/lightning_slow_area/lightning_stun）
	C.E101_IMM_MAP = {
		{ key = "k16_imm_stun",   statuses = { "stun" },      elements = { "generic_stun" } },
		{ key = "k16_imm_slow",   statuses = { "slow" },      elements = {} },
		{ key = "k16_imm_knock",  statuses = { "knockdown" }, elements = { "knockdown" } },
		{ key = "k16_imm_poison", statuses = {},              elements = { "poison" } },
		{ key = "k16_imm_shock",  statuses = {},              elements = { "lightning" } },
	}

	-- E105：敌军攻击附魔模板（全部核实自 lua__settings__status_settings.lua:28-33, 53-70, 164-169, 182-187）
	-- 注：
	-- - 剧毒（poison）组合原版毒怪标准双状态：poison_medium_damage（3.0s 15/s 持续掉血）+ poison_slow（4.0s 60% 减速）
	--   （原版 poison_damage 仅 4/s 且首跳延迟 1.0s，无减速且几乎无感；原版潜行者/触手/毒雷均同时挂毒伤+毒减速）
	-- - 毒减速（poison_slow）仅挂 4.0s 60% 减速，不附加持续掉血
	-- - 电减速（shock_slow）选用 lightning_slow_static（1.0s 90% 减速，element="lightning"，status_name="slow"，零伤纯减速，比 0.25s 的 lightning_slow 手感更清晰）
	C.E105_ENCHANT_TEMPLATES = {
		burn = { "small_burn" },
		poison = { "poison_medium_damage", "poison_slow" },
		poison_slow = { "poison_slow" },
		shock_slow = { "lightning_slow_static" },
	}

	-- E107：鬼城手电筒照怪扇形常量（距离 14 米、半角 25°）
	C.E107_LIGHT_DIST = 14.0
	C.E107_LIGHT_DIST_SQ = 196.0
	C.E107_LIGHT_COS = math.cos(math.rad(25.0))

	-- ============================================================ 公共注册辅助
	C._reg_enemy_ordered = function(map, order, id, fn)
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

	C._read_protected_table = function(tbl)
		return tbl.__protected_table
	end

	C._enemy_inner = function(tbl)
		if type(tbl) ~= "table" then return tbl end
		local ok, p = pcall(C._read_protected_table, tbl)
		if ok and type(p) == "table" then return p end
		return tbl
	end

	C.enemy_go_id = function(u)
		if not u then return nil end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.go_id) ~= "function" then
			return nil
		end
		local id
		if type(u) == "userdata" then
			id = ea.go_id(u)
		else
			local ok, res = pcall(ea.go_id, u)
			if ok then id = res end
		end
		if C.is_finite(id) and id >= 0 and id % 1 == 0 then
			return id
		end
		return nil
	end

	C.enemy_is_owned = function(state, u)
		if not u then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.owned) == "function" then
			if type(u) == "userdata" then
				local yes = ea.owned(u)
				if yes ~= nil then
					return yes == true
				end
			else
				local ok, yes = pcall(ea.owned, u)
				if ok and yes ~= nil then
					return yes == true
				end
			end
		end
		return C.comp_master_state(state, "enemy", u) ~= nil
	end

	C.enemy_name_of = function(state, u)
		if not u then return "" end
		local es = C.comp_slave_state(state, "enemy", u) or C.comp_master_state(state, "enemy", u)
		local s = type(es) == "table" and C._enemy_inner(es.settings) or nil
		local ei = type(s) == "table" and C._enemy_inner(s.enemy_info) or nil
		if type(ei) == "table" and type(ei.enemy_name) == "string" then
			return ei.enemy_name
		end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok_s, cfg = pcall(lsm.get_settings_by_unit, lsm, u)
			cfg = ok_s and C._enemy_inner(cfg) or nil
			local ei2 = type(cfg) == "table" and C._enemy_inner(cfg.enemy_info) or nil
			if type(ei2) == "table" and type(ei2.enemy_name) == "string" then
				return ei2.enemy_name
			end
		end
		return ""
	end

	C.is_heavy_enemy = function(a1, a2)
		local u = (a2 ~= nil) and a2 or a1
		if not u or not C.unit_alive(u) then return false end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" and type(cm.is_heavy_enemy) == "function" then
			local ok, yes = pcall(cm.is_heavy_enemy, u)
			if ok then return yes == true end
		end
		return false
	end

	C.is_boss_enemy = function(u)
		if not u then return false end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" and type(cm.is_boss_enemy) == "function" then
			local ok, yes = pcall(cm.is_boss_enemy, u)
			if ok then return yes == true end
		end
		return false
	end

	-- ============================================================ 1.3 敌军表层贡献框架
	C.add_enemy_layer_contrib = function(id, fn)
		return C._reg_enemy_ordered(C._enemy_layer_contribs, C._enemy_layer_order, id, fn)
	end

	C.ensure_enemy_all_entry = function(layer)
		layer.all = layer.all or {}
		return layer.all
	end

	C.ensure_enemy_name_entry = function(layer, ename)
		layer.names = layer.names or {}
		local e = layer.names[ename]
		if not e then
			e = {}
			layer.names[ename] = e
		end
		return e
	end

	C.ensure_enemy_unit_entry = function(layer, upath)
		layer.units = layer.units or {}
		local e = layer.units[upath]
		if not e then
			e = {}
			layer.units[upath] = e
		end
		return e
	end

	-- 合并两个同路径操作（如 K16 与 K18 同改一项冷却时叠乘，只钳一次）
	C.merge_enemy_op = function(dst_map, path, op)
		if type(dst_map) ~= "table" or type(path) ~= "string" or type(op) ~= "table" then
			return
		end
		local cur = dst_map[path]
		if type(cur) ~= "table" then
			local copy = {}
			for k, v in pairs(op) do copy[k] = v end
			dst_map[path] = copy
			return
		end
		if op.raw ~= nil then
			local copy = {}
			for k, v in pairs(op) do copy[k] = v end
			dst_map[path] = copy
			return
		end
		if op.set ~= nil then
			if type(op.set) == "number" and cur.set == nil and cur.raw == nil and cur.add == nil and C.is_finite(cur.mult) then
				local merged = {
					set = op.set * cur.mult,
					round = op.round or cur.round,
				}
				if C.is_finite(cur.min) and C.is_finite(op.min) then
					merged.min = math.max(cur.min, op.min)
				else
					merged.min = C.is_finite(op.min) and op.min or (C.is_finite(cur.min) and cur.min or nil)
				end
				if C.is_finite(cur.max) and C.is_finite(op.max) then
					merged.max = math.min(cur.max, op.max)
				else
					merged.max = C.is_finite(op.max) and op.max or (C.is_finite(cur.max) and cur.max or nil)
				end
				dst_map[path] = merged
			else
				local copy = {}
				for k, v in pairs(op) do copy[k] = v end
				dst_map[path] = copy
			end
			return
		end
		if cur.set == nil and cur.raw == nil then
			if C.is_finite(op.mult) then
				cur.mult = (C.is_finite(cur.mult) and cur.mult or 1) * op.mult
			end
			if C.is_finite(op.add) then
				cur.add = (C.is_finite(cur.add) and cur.add or 0) + op.add
			end
			if C.is_finite(op.min) then
				cur.min = C.is_finite(cur.min) and math.max(cur.min, op.min) or op.min
			end
			if C.is_finite(op.max) then
				cur.max = C.is_finite(cur.max) and math.min(cur.max, op.max) or op.max
			end
			if op.round then cur.round = true end
			if op.only_if_pos then cur.only_if_pos = true end
		else
			local copy = {}
			for k, v in pairs(op) do copy[k] = v end
			dst_map[path] = copy
		end
	end

	C.build_enemy_layer = function()
		local layer = { all = {}, names = {}, units = {} }
		local sig_parts = {}
		for i = 1, #C._enemy_layer_order do
			local id = C._enemy_layer_order[i]
			local fn = C._enemy_layer_contribs[id]
			if type(fn) == "function" then
				local ok, part = pcall(fn, layer)
				if not ok then
					C.log_limited("enemy_layer:" .. tostring(id), part)
				elseif type(part) == "string" and part ~= "" then
					sig_parts[#sig_parts + 1] = tostring(id) .. "=" .. part
				end
			end
		end
		local has_any = (next(layer.all) ~= nil) or (next(layer.names) ~= nil) or (next(layer.units) ~= nil)
		local sig = has_any and table.concat(sig_parts, "|") or ""
		if has_any and sig == "" then
			sig = "nonempty"
		end
		return layer, sig
	end

	C.sync_enemy_layer = function()
		local ep = rawget(_G, "EnemyParamsMod")
		if type(ep) ~= "table" or type(ep.set_ctl_layer) ~= "function" then
			return false
		end
		local layer, sig = C.build_enemy_layer()
		return ep.set_ctl_layer(layer, sig)
	end

	-- ============================================================ 1.4.1 敌军移速拦截（只在主端，零开销跳过）
	-- opts.live = true：这一项每帧实时算，不进 0.25 秒的单位倍率缓存（需要「立即」生效的，如 k20 逃窜超过 40m 立刻恢复原速）
	C.add_enemy_speed_contrib = function(id, fn, active_fn, opts)
		if id == nil then return false end
		if fn == nil then
			C._enemy_speed_contribs[id] = nil
			return true
		end
		if C._enemy_speed_contribs[id] == nil then
			C._enemy_speed_order[#C._enemy_speed_order + 1] = id
		end
		C._enemy_speed_contribs[id] = {
			id = id,
			fn = fn,
			active_fn = type(active_fn) == "function" and active_fn or nil,
			live = type(opts) == "table" and opts.live == true or nil,
		}
		return true
	end

	C.any_enemy_speed_active = function()
		local order = C._enemy_speed_order
		local contribs = C._enemy_speed_contribs
		for i = 1, #order do
			local item = contribs[order[i]]
			if type(item) == "table" and type(item.fn) == "function" then
				local afn = item.active_fn
				if not afn or afn() == true then
					return true
				end
			end
		end
		return false
	end

	C.eval_enemy_speed = function(state, unit)
		local total = 1.0
		local order = C._enemy_speed_order
		local contribs = C._enemy_speed_contribs
		for i = 1, #order do
			local id = order[i]
			local item = contribs[id]
			if type(item) == "table" and type(item.fn) == "function" then
				local afn = item.active_fn
				if not afn or afn() == true then
					local ok, v = pcall(item.fn, state, unit)
					if not ok then
						C.log_limited("enemy_speed:" .. tostring(id), v)
					elseif C.is_finite(v) and v > 0 then
						total = total * v
					end
				end
			end
		end
		return C.clamp(total, 0.2, 2.5)
	end

	-- 原版依据：lua__components__enemy_component.lua:863, 945
	-- EnemyComponent.update_masters(self, entities, dt) -> EnemyHelper.calculate_movement(state.enemy_helper, dir, wanted_speed * slow_mult, ...)
	local active_eh_mults = {}
	local active_eh_orig = nil
	local function eh_calc_wrapped(helper, wanted_dir, wanted_speed, ...)
		local m = active_eh_mults[helper]
		if m ~= nil and type(wanted_speed) == "number" then
			wanted_speed = wanted_speed * m
		end
		return active_eh_orig(helper, wanted_dir, wanted_speed, ...)
	end
	local eh_override_box = { calculate_movement = eh_calc_wrapped }

	-- 2026-12-10 性能（jit.off 解释器）：以前只要有一项移速修正生效，每个敌人每帧都要把 8 个贡献者逐个
	-- active_fn + pcall 算一遍（150 只怪 ≈ 每帧几千次调用），还每帧新建一个 restore 闭包。现在：
	--   1) 每帧先筛一次生效的贡献者（按贡献者表本身比对，增删 / 换函数立刻让缓存作废）；
	--   2) 每只怪的倍率按 ctx.state 弱键缓存 0.25 秒（主端是否本机也一并缓存）；
	--   3) restore 提成外层具名函数。C.eval_enemy_speed 本身不变（其它模块 / 测试照旧实时算）。
	local SPD_TTL = 0.25
	local spd_act = {} -- 本帧生效、可缓存的贡献者（复用，不每帧建表）
	local spd_act_n = 0
	local spd_live = {} -- 本帧生效、每帧实时算的贡献者（opts.live）
	local spd_live_n = 0
	local spd_ver = 0 -- 可缓存集合版本号：变了缓存全部作废
	local spd_cache = setmetatable({}, { __mode = "k" }) -- ctx.state -> { m（缓存项连乘，未钳制）, t, ver }

	local function spd_collect_active()
		local order = C._enemy_speed_order
		local contribs = C._enemy_speed_contribs
		local n, ln = 0, 0
		local changed = false
		for i = 1, #order do
			local item = contribs[order[i]]
			if type(item) == "table" and type(item.fn) == "function" then
				local afn = item.active_fn
				if not afn or afn() == true then
					if item.live then
						ln = ln + 1
						spd_live[ln] = item
					else
						n = n + 1
						if spd_act[n] ~= item then
							spd_act[n] = item
							changed = true
						end
					end
				end
			end
		end
		if n ~= spd_act_n then
			changed = true
			for i = n + 1, spd_act_n do spd_act[i] = nil end
		end
		for i = ln + 1, spd_live_n do spd_live[i] = nil end
		spd_act_n, spd_live_n = n, ln
		if changed then spd_ver = spd_ver + 1 end
		return n + ln
	end

	local function spd_product(list, n, state, unit)
		local total = 1.0
		for i = 1, n do
			local item = list[i]
			local ok, v = pcall(item.fn, state, unit)
			if not ok then
				C.log_limited("enemy_speed:" .. tostring(item.id), v)
			elseif C.is_finite(v) and v > 0 then
				total = total * v
			end
		end
		return total
	end

	local function restore_eh(prev_orig, ok, ...)
		active_eh_orig = prev_orig
		for k in pairs(active_eh_mults) do active_eh_mults[k] = nil end
		if not ok then error((...), 0) end
		return ...
	end

	C._wrap_enemy_speed = function(ec)
		if type(ec) ~= "table" or type(ec.update_masters) ~= "function" or rawget(ec, "_hb_ctl_enemy_speed") then
			return false
		end
		local orig = ec.update_masters
		-- 原版 EnemyComponent.update_masters(self, entities, dt) 定 3 参（多留一个占位）
		ec.update_masters = function(self, entities, dt, a1)
			if type(entities) ~= "table" or spd_collect_active() == 0 then
				return orig(self, entities, dt, a1)
			end
			local eh = rawget(_G, "EnemyHelper")
			if type(eh) ~= "table" or type(eh.calculate_movement) ~= "function" then
				return orig(self, entities, dt, a1)
			end
			local state = C.current_game_state()
			local now = C.now_sec()
			local ver = spd_ver
			local has_any = false
			for k in pairs(active_eh_mults) do active_eh_mults[k] = nil end
			for unit, ctx in pairs(entities) do
				local st = type(ctx) == "table" and ctx.state or nil
				local helper = type(st) == "table" and st.enemy_helper or nil
				if helper ~= nil then
					local rec = spd_cache[st]
					local m, owned
					if rec ~= nil and rec.ver == ver and now >= rec.t and now - rec.t < SPD_TTL then
						m, owned = rec.m, rec.owned
					else
						owned = C.unit_alive(unit) and C.enemy_is_owned(state, unit)
						m = owned and spd_product(spd_act, spd_act_n, state, unit) or 1.0
						if rec == nil then
							rec = {}
							spd_cache[st] = rec
						end
						rec.m, rec.t, rec.ver, rec.owned = m, now, ver, owned
					end
					if owned then
						if spd_live_n > 0 then
							m = m * spd_product(spd_live, spd_live_n, state, unit)
						end
						m = C.clamp(m, 0.2, 2.5)
					else
						m = 1.0
					end
					if math.abs(m - 1.0) > 1e-4 then
						active_eh_mults[helper] = m
						has_any = true
					end
				end
			end
			if not has_any then
				return orig(self, entities, dt, a1)
			end
			local prev_orig = active_eh_orig
			active_eh_orig = eh.calculate_movement
			return restore_eh(prev_orig, pcall(C.with_overrides, eh, eh_override_box, orig, self, entities, dt, a1))
		end
		ec._hb_ctl_enemy_speed = true
		C.log("装上了：EnemyComponent.update_masters (enemy_speed)", "INFO")
		return true
	end

	-- ============================================================ 1.4.2 单位指纹（各机器一致的确定性随机）
	-- 原版依据：EntityAux.go_id(unit) 跨机器一致（state_game.lua:2760-2764 对全部敌军从端直接取 go_id 迁移）；
	-- Park-Miller 质数步进每步中间值 <= 2147483646 * 48271 ≈ 1.036e14 < 2^53，无浮点低位截断。
	C.enemy_mission_seed = function(state)
		state = state or C.current_game_state()
		local seed = (type(state) == "table" and tonumber(state.mission_seed))
			or (type(state) == "table" and type(state.generated_level) == "table" and tonumber(state.generated_level.seed))
			or 1337
		if not C.is_finite(seed) then seed = 1337 end
		return math.abs(math.floor(seed)) % 2147483647
	end

	C.enemy_roll = function(unit, salt)
		local go_id = C.enemy_go_id(unit)
		if go_id == nil then
			return nil
		end
		local seed = C.enemy_mission_seed()
		local salt_n = tonumber(salt) or 0
		if not C.is_finite(salt_n) then salt_n = 0 end
		salt_n = math.floor(salt_n)

		local now = C.now_sec()
		local rec = C._enemy_roll_cache[unit]
		if type(rec) == "table" and rec.go_id == go_id and rec.seed == seed and (now - (rec.t or 0)) < 300 then
			local cached = rec.rolls[salt_n]
			if cached ~= nil then
				return cached
			end
		else
			rec = { t = now, go_id = go_id, seed = seed, rolls = {} }
			C._enemy_roll_cache[unit] = rec
		end

		local M = 2147483647
		local g = math.abs(go_id) % M
		local k = math.abs(salt_n) % M
		local h = (seed + 1) % M
		h = ((h + g) % M * 48271 + 12345) % M
		h = ((h + k) % M * 48271 + 67891) % M
		h = (h * 48271 + 31337) % M
		local val = h / M
		if val >= 1.0 then val = 0.9999999 end
		if val < 0.0 then val = 0.0 end
		rec.rolls[salt_n] = val
		rec.t = now
		return val
	end

	-- ============================================================ 1.4.3 & 1.4.4 统一死亡事件、新刷怪与扫描闸门（C-0）
	-- 扫描闸门约定：
	-- - C.add_enemy_scan_gate(id, fn)：登记控制 scan_enemies 是否启用的布尔函数；
	-- - C.on_enemy_dead(id, fn[, active_fn]) / C.on_enemy_spawned(id, fn[, active_fn])：
	--   若带 active_fn 或已登记同名 gate，则受该 gate 控制；无 gate 且无 active_fn 的裸回调视为常开；
	--   没有任何活跃 gate 且无活跃/裸回调时整帧跳过扫描（K16～K18 全默认或 HellBox 关时零开销）。
	C.add_enemy_scan_gate = function(id, fn)
		return C._reg_enemy_ordered(C._enemy_scan_gates, C._enemy_scan_gate_order, id, fn)
	end

	C.on_enemy_dead = function(id, fn, active_fn)
		if id == nil then return false end
		C._enemy_dead_active[id] = (fn ~= nil and type(active_fn) == "function") and active_fn or nil
		return C._reg_enemy_ordered(C._enemy_dead_cbs, C._enemy_dead_order, id, fn)
	end

	C.on_enemy_spawned = function(id, fn, active_fn)
		if id == nil then return false end
		C._enemy_spawn_active[id] = (fn ~= nil and type(active_fn) == "function") and active_fn or nil
		return C._reg_enemy_ordered(C._enemy_spawn_cbs, C._enemy_spawn_order, id, fn)
	end

	C.enemy_scan_active = function()
		local gorder = C._enemy_scan_gate_order
		local gates = C._enemy_scan_gates
		for i = 1, #gorder do
			local fn = gates[gorder[i]]
			if type(fn) == "function" and fn() == true then
				return true
			end
		end
		local dorder = C._enemy_dead_order
		local dcbs = C._enemy_dead_cbs
		local dact = C._enemy_dead_active
		for i = 1, #dorder do
			local id = dorder[i]
			if type(dcbs[id]) == "function" then
				local afn = dact[id]
				if type(afn) == "function" then
					if afn() == true then return true end
				elseif gates[id] == nil then
					return true
				end
			end
		end
		local sorder = C._enemy_spawn_order
		local scbs = C._enemy_spawn_cbs
		local sact = C._enemy_spawn_active
		for i = 1, #sorder do
			local id = sorder[i]
			if type(scbs[id]) == "function" then
				local afn = sact[id]
				if type(afn) == "function" then
					if afn() == true then return true end
				elseif gates[id] == nil then
					return true
				end
			end
		end
		return false
	end

	C._read_unit_pos_tbl = function(unit, reuse)
		local U = rawget(_G, "Unit")
		if not unit or type(U) ~= "table" or type(U.world_position) ~= "function" then
			return nil
		end
		local p
		if type(unit) == "userdata" then
			p = U.world_position(unit, 0)
		else
			local ok, res = pcall(U.world_position, unit, 0)
			if ok then p = res end
		end
		if p ~= nil then
			local x, y, z = p.x, p.y, p.z
			if type(x) == "number" and type(y) == "number" then
				local zv = type(z) == "number" and z or 0
				if type(reuse) == "table" then
					reuse.x, reuse.y, reuse.z = x, y, zv
					return reuse
				end
				return { x = x, y = y, z = zv }
			end
		end
		return nil
	end

	C._build_enemy_info = function(state, unit)
		return {
			owned = C.enemy_is_owned(state, unit),
			heavy = C.is_heavy_enemy(unit),
			boss = C.is_boss_enemy(unit),
			name = C.enemy_name_of(state, unit),
		}
	end

	C._fire_enemy_spawned = function(state, unit, info)
		for i = 1, #C._enemy_spawn_order do
			local id = C._enemy_spawn_order[i]
			local fn = C._enemy_spawn_cbs[id]
			if type(fn) == "function" then
				local afn = C._enemy_spawn_active[id]
				local run = true
				if type(afn) == "function" then
					local ok_a, yes = pcall(afn)
					run = ok_a and yes == true
				end
				if run then
					local ok, err = pcall(fn, state, unit, info)
					if not ok then
						C.log_limited("enemy_spawn:" .. tostring(id), err)
					end
				end
			end
		end
	end

	C._fire_enemy_dead = function(state, unit, pos, info)
		for i = 1, #C._enemy_dead_order do
			local id = C._enemy_dead_order[i]
			local fn = C._enemy_dead_cbs[id]
			if type(fn) == "function" then
				local afn = C._enemy_dead_active[id]
				local run = true
				if type(afn) == "function" then
					local ok_a, yes = pcall(afn)
					run = ok_a and yes == true
				end
				if run then
					local ok, err = pcall(fn, state, unit, pos, info)
					if not ok then
						C.log_limited("enemy_dead:" .. tostring(id), err)
					end
				end
			end
		end
	end

	C.scan_enemies = function(state)
		if type(state) ~= "table" or type(state.entity_manager) ~= "table" then
			return
		end
		-- C-0：无活跃闸门与回调时完全跳过扫描，避免全默认/关闭时每帧空转
		if not C.enemy_scan_active() then
			if C._enemy_scan_state ~= "off" then
				C._enemy_scan_state = "off"
				if next(C._enemy_track) ~= nil then
					C._enemy_track = {}
				end
			end
			return
		end
		local just_enabled = (C._enemy_scan_state == "off")
		C._enemy_scan_state = "on"

		local em = state.entity_manager
		local slaves = nil
		if type(em.get_slave_entities) == "function" then
			local ok_s, res = pcall(em.get_slave_entities, em, "enemy")
			if ok_s and type(res) == "table" then
				slaves = res
			end
		end
		if not slaves and type(em.all_slaves_iterator) == "function" then
			local ok_i, iter, inv, init = pcall(em.all_slaves_iterator, em, "enemy")
			if ok_i and type(iter) == "function" then
				slaves = {}
				for u in iter, inv, init do
					slaves[u] = true
				end
			end
		end
		if type(slaves) ~= "table" then
			return
		end

		local now = C.now_sec()
		local gen = (C._enemy_scan_gen or 0) + 1
		C._enemy_scan_gen = gen
		local groups = em.component_name_to_contexts
		local hgrp = type(groups) == "table" and groups.health or nil
		local h_masters = type(hgrp) == "table" and hgrp.master or nil
		local h_slaves = type(hgrp) == "table" and hgrp.slave or nil
		local track = C._enemy_track

		for unit in pairs(slaves) do
			if unit then
				local alive_u = C.unit_alive(unit)
				local s_hs, m_hs
				if h_slaves then
					local sc = h_slaves[unit]
					s_hs = (type(sc) == "table" and type(sc.state) == "table") and sc.state or nil
				else
					s_hs = C.health_slave_state(state, unit)
				end
				if h_masters then
					local mc = h_masters[unit]
					m_hs = (type(mc) == "table" and type(mc.state) == "table") and mc.state or nil
				else
					m_hs = C.health_master_state(state, unit)
				end
				local hs = s_hs or m_hs
				local hp = (type(m_hs) == "table" and tonumber(m_hs.hitpoints_real))
					or (type(hs) == "table" and (tonumber(hs.hitpoints) or tonumber(hs.hitpoints_real)))
					or nil
				local cons = (type(hs) == "table" and tonumber(hs.constitution)) or 0
				local is_dead = (not alive_u)
					or (type(s_hs) == "table" and s_hs.is_dead == true)
					or (type(m_hs) == "table" and m_hs.is_dead == true)
					or (hp ~= nil and hp <= cons)

				local go_id = C.enemy_go_id(unit)
				local rec = track[unit]

				-- 句柄复用了不同的网络对象号：按新单位重建记录
				if type(rec) == "table" and rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id then
					rec = nil
				end

				if not rec then
					local pos = alive_u and C._read_unit_pos_tbl(unit) or nil
					-- C-0：_build_enemy_info 仅在第一次见到该单位时算一次，存入 rec.info
					local info = C._build_enemy_info(state, unit)
					if not is_dead then
						rec = {
							alive = true,
							dead_fired = false,
							preexisting = just_enabled and true or nil,
							pos = pos,
							last_hp = hp,
							cons = cons,
							last_seen = now,
							scan_gen = gen,
							info = info,
							go_id = go_id,
						}
						track[unit] = rec
						if not just_enabled then
							C._fire_enemy_spawned(state, unit, info)
						end
					else
						track[unit] = {
							alive = false,
							dead_fired = true,
							preexisting = just_enabled and true or nil,
							pos = pos,
							last_hp = hp,
							last_seen = now,
							scan_gen = gen,
							info = info,
							go_id = go_id,
						}
					end
				else
					rec.last_seen = now
					rec.scan_gen = gen
					if go_id ~= nil then rec.go_id = go_id end
					if not is_dead then
						if alive_u then
							local p = C._read_unit_pos_tbl(unit, rec.pos)
							if p then rec.pos = p end
						end
						if hp ~= nil then rec.last_hp = hp end
						rec.cons = cons
					elseif rec.alive and not rec.dead_fired then
						rec.alive = false
						rec.dead_fired = true
						local pos = alive_u and C._read_unit_pos_tbl(unit, rec.pos) or rec.pos
						if pos then rec.pos = pos end
						-- C-0：死亡时复用 rec.info，仅刷新 owned（防中途迁移变更）
						local info = rec.info
						if type(info) == "table" then
							if alive_u then
								info.owned = C.enemy_is_owned(state, unit)
							end
						else
							info = C._build_enemy_info(state, unit)
							rec.info = info
						end
						C._fire_enemy_dead(state, unit, rec.pos, info)
					end
				end
			end
		end

		-- 本帧从实体表消失的单位：若消失前最后看到是活的且血 <= 0，补发一次死亡；清理已过期条目
		local to_drop = nil
		for unit, rec in pairs(track) do
			if rec.scan_gen ~= gen then
				if rec.alive and not rec.dead_fired then
					local hp_zero = (type(rec.last_hp) == "number" and rec.last_hp <= (rec.cons or 0))
					if hp_zero then
						rec.alive = false
						rec.dead_fired = true
						local info = rec.info
						if type(info) == "table" then
							if C.unit_alive(unit) then
								info.owned = C.enemy_is_owned(state, unit)
							end
						else
							info = C._build_enemy_info(state, unit)
							rec.info = info
						end
						C._fire_enemy_dead(state, unit, rec.pos, info)
					end
				end
				if (now - (rec.last_seen or 0)) >= 5.0 or not C.unit_alive(unit) then
					if not to_drop then to_drop = {} end
					to_drop[#to_drop + 1] = unit
				end
			end
		end
		if to_drop then
			for i = 1, #to_drop do
				track[to_drop[i]] = nil
			end
		end
	end

	-- ============================================================ 1.4.5 敌人脚下蓝色地面光圈（每 0.5 秒本机重画）
	C.enemy_ring_effect_for = function(radius)
		local want = (tonumber(radius) or C.ENEMY_RING_BASE) / C.ENEMY_RING_BASE
		local best, best_d = "effects/hb_tesla_ring_1x", math.huge
		for i = 1, #C.ENEMY_RING_SIZES do
			local item = C.ENEMY_RING_SIZES[i]
			local d = math.abs(item[1] - want)
			if d < best_d then
				best = item[2]
				best_d = d
			end
		end
		return best
	end

	C.enemy_ring = function(unit, radius)
		if not C.unit_alive(unit) then
			return false
		end
		local now = C.now_sec()
		local last = C._enemy_ring_last[unit]
		if type(last) == "number" and (now - last) < 0.5 then
			return false
		end
		local eff = C.enemy_ring_effect_for(radius)
		local app = rawget(_G, "Application")
		if type(app) ~= "table" or type(app.can_get) ~= "function" then
			return false
		end
		-- 优先使用可自定义颜色的敌人光圈粒子（effects/hb_enemy_ring_*），旧补丁自动回退到电塔蓝圈
		local custom_eff = string.gsub(eff, "hb_tesla_ring_", "hb_enemy_ring_")
		local ok_c, can_c = pcall(app.can_get, "particles", custom_eff)
		if ok_c and can_c == true then
			eff = custom_eff
		else
			local ok_g, can = pcall(app.can_get, "particles", eff)
			if not (ok_g and can == true) then
				return false
			end
		end
		local state = C.current_game_state()
		local wp = type(state) == "table" and state.world_proxy or nil
		local world = (type(wp) == "table" and type(wp.get_world) == "function") and wp:get_world()
			or (type(state) == "table" and state.world) or nil
		local W = rawget(_G, "World")
		local U = rawget(_G, "Unit")
		if not world or type(W) ~= "table" or type(W.create_particles) ~= "function"
			or type(U) ~= "table" or type(U.world_position) ~= "function" then
			return false
		end
		local ok_p, pos = pcall(U.world_position, unit, 0)
		if not (ok_p and pos) then
			return false
		end
		local ok_c = pcall(W.create_particles, world, eff, pos)
		if ok_c then
			C._enemy_ring_last[unit] = now
			return true
		end
		return false
	end

	-- ============================================================ 3.1 数据页怪物血量超上限（32000 / 500000）折减伤
	bus.add("damage", "enemy_params_hp_over", function(state, victim, data, comp)
		if comp ~= "health" or not C.is_enemy(victim) then
			return 1.0
		end
		local ep = rawget(_G, "EnemyParamsMod")
		if type(ep) == "table" and type(ep.hp_over_dr) == "function" then
			local ok, dr = pcall(ep.hp_over_dr, victim)
			if ok and C.is_finite(dr) and dr > 0 and dr < 1.0 then
				return dr
			end
		end
		return 1.0
	end, function()
		local ep = rawget(_G, "EnemyParamsMod")
		return type(ep) == "table" and type(ep.hp_over) == "table" and next(ep.hp_over) ~= nil
	end)

	-- ============================================================ K16 E097：敌军血量倍率（走血量安全总线）
	bus.add("hp", "k16_hp", function(state, unit)
		if not C.is_enemy(unit) then
			return 1.0
		end
		return C.num("k16_hp_mult", 1.0, 0.2, 5.0)
	end, function()
		return math.abs(C.num("k16_hp_mult", 1.0, 0.2, 5.0) - 1.0) > 1e-4
	end)

	-- ============================================================ K16 E103：敌军移速拦截贡献者（主端常规/巡逻/逃跑/Boss与IFV冲锋）
	C.add_enemy_speed_contrib("k16_speed", function(state, unit)
		return C.num("k16_speed", 1.0, 0.5, 2.0)
	end, function()
		return math.abs(C.num("k16_speed", 1.0, 0.5, 2.0) - 1.0) > 1e-4
	end)

	-- ============================================================ K16 表层贡献：E098 护甲 / E100 光能回盾 / E103 直读冲锋速 / E104 冷却 / E106 散布与狙击蓄力
	-- E098 脱甲部位护甲新表生成（绝不原地改原版子表，health_component.lua:85-121 顶层 damage_zones）
	local function strip_damage_zones(cur, orig)
		local src = C._enemy_inner(orig)
		if type(src) ~= "table" then
			return nil
		end
		local out = {}
		for i, zone in ipairs(src) do
			local z0 = C._enemy_inner(zone)
			if type(z0) == "table" then
				local copy = {}
				for k, v in pairs(z0) do
					copy[k] = v
				end
				if copy.armor_min ~= nil then copy.armor_min = 0 end
				if copy.armor_max ~= nil then copy.armor_max = 0 end
				out[i] = copy
			else
				out[i] = zone
			end
		end
		return out
	end

	C.add_enemy_layer_contrib("k16_table", function(layer)
		local parts = {}

		-- 1) E098 敌军护甲（vanilla / strip / add）
		local armor_mode = tostring(C.p("k16_armor_mode", "vanilla"))
		if armor_mode ~= "strip" and armor_mode ~= "add" then
			armor_mode = "vanilla"
		end
		if armor_mode == "strip" then
			local all = C.ensure_enemy_all_entry(layer)
			C.merge_enemy_op(all, "health_info.armor_min", { set = 0 })
			C.merge_enemy_op(all, "health_info.armor_max", { set = 0 })
			C.merge_enemy_op(all, "damage_zones", { raw = strip_damage_zones, sig = "strip_zones" })
			parts[#parts + 1] = "arm:strip"
		elseif armor_mode == "add" then
			local armor_add = math.floor(C.num("k16_armor_add", 20, 5, 60) + 0.5)
			local all = C.ensure_enemy_all_entry(layer)
			C.merge_enemy_op(all, "health_info.armor_min", { add = armor_add, min = 0 })
			C.merge_enemy_op(all, "health_info.armor_max", { add = armor_add, min = 0 })
			parts[#parts + 1] = "arm:add:" .. tostring(armor_add)
		end

		-- 2) E100 光能原生护盾回复（仅影响带 enemy_info 且原本有 shield_info 的 8 种光能怪，绝不碰潜兵/SH-20）
		local illum_delay = C.num("k16_illum_delay", 1.0, 0.1, 2.0)
		local illum_rate = C.num("k16_illum_rate", 1.0, 0.5, 3.0)
		if math.abs(illum_delay - 1.0) > 1e-4 then
			local all = C.ensure_enemy_all_entry(layer)
			C.merge_enemy_op(all, "shield_info.shield_regen_delay", { mult = illum_delay, min = 0.1, only_if_pos = true })
			parts[#parts + 1] = string.format("id:%.2f", illum_delay)
		end
		if math.abs(illum_rate - 1.0) > 1e-4 then
			local all = C.ensure_enemy_all_entry(layer)
			C.merge_enemy_op(all, "shield_info.shield_regen", { mult = illum_rate, min = 1, only_if_pos = true })
			parts[#parts + 1] = string.format("ir:%.2f", illum_rate)
		end

		-- 3) E103 直读 rush_movement_speed 的 3 种冲锋怪（绕开 EnemyHelper.calculate_movement，不与移速拦截重复乘）
		local spd = C.num("k16_speed", 1.0, 0.5, 2.0)
		if math.abs(spd - 1.0) > 1e-4 then
			for i = 1, #C.E103_DIRECT_RUSH_ENEMIES do
				local ne = C.ensure_enemy_name_entry(layer, C.E103_DIRECT_RUSH_ENEMIES[i])
				C.merge_enemy_op(ne, "enemy_info.rush_movement_speed", { mult = spd, min = 0.5, only_if_pos = true })
			end
			parts[#parts + 1] = string.format("rspd:%.2f", spd)
		end

		-- 4) E104 敌军攻击与技能冷却（源码实查白名单，钳 >= 0.25s）
		local cd = C.num("k16_cd", 1.0, 0.3, 2.0)
		if math.abs(cd - 1.0) > 1e-4 then
			local all = C.ensure_enemy_all_entry(layer)
			for i = 1, #C.E104_ALL_COOLDOWN_PATHS do
				C.merge_enemy_op(all, C.E104_ALL_COOLDOWN_PATHS[i], { mult = cd, min = 0.25, only_if_pos = true })
			end
			-- 普通近战冷却 melee_info.duration（EnemyUtility:131）：跳过 cyborg_ifv/cyborg_boss 原版 0.1 占位值，
			-- 且保证缩完 >= max(0.25, melee_info.delay) 防前摇未出伤就重挥
			C.merge_enemy_op(all, "melee_info.duration", {
				raw = function(cur, orig, tbl)
					if type(cur) ~= "number" or type(orig) ~= "number" or orig < 0.5 then
						return nil
					end
					local mi = type(tbl) == "table" and C._enemy_inner(tbl.melee_info) or nil
					local delay = (type(mi) == "table" and type(mi.delay) == "number" and mi.delay > 0) and mi.delay or 0
					local lo = math.max(0.25, delay)
					return math.max(lo, cur * cd)
				end,
				sig = string.format("melee_dur:%.2f", cd),
			})
			-- 仅 3 个连发扫射型敌人的 weapon_info.firerate（倒数方向：冷却 * cd 等价射速 / cd；
			-- 原版间隔 >= 0.25s（<=240 rpm）的换算间隔钳 >= 0.25s，原版连发机枪（>240 rpm）直接按 /cd 缩放保底 >= 1）
			for i = 1, #C.E104_FIRERATE_ENEMIES do
				local ne = C.ensure_enemy_name_entry(layer, C.E104_FIRERATE_ENEMIES[i])
				C.merge_enemy_op(ne, "weapon_info.firerate", {
					raw = function(cur, orig)
						if type(cur) ~= "number" or cur <= 0 then
							return nil
						end
						local base_interval = 60.0 / cur
						local new_interval = base_interval * cd
						if base_interval >= 0.25 then
							new_interval = math.max(0.25, new_interval)
						end
						return math.max(1.0, 60.0 / new_interval)
					end,
					sig = string.format("fr:%.2f", cd),
				})
			end
			parts[#parts + 1] = string.format("cd:%.2f", cd)
		end

		-- 5) E106 敌军远程散布（enemy_component.lua:1515）与光能普通/精英狙击蓄力（钳 >= 0.35s）
		local spread = C.num("k16_spread", 1.0, 0.1, 1.5)
		if math.abs(spread - 1.0) > 1e-4 then
			local all = C.ensure_enemy_all_entry(layer)
			C.merge_enemy_op(all, "weapon_info.spread", { mult = spread, min = 0, only_if_pos = true })
			parts[#parts + 1] = string.format("sp:%.3f", spread)
		end

		local snipe = C.num("k16_snipe", 1.0, 0.4, 1.5)
		if math.abs(snipe - 1.0) > 1e-4 then
			for i = 1, #C.E106_SNIPER_ENEMIES do
				local ne = C.ensure_enemy_name_entry(layer, C.E106_SNIPER_ENEMIES[i])
				C.merge_enemy_op(ne, "enemy_info.shoot_charge", { mult = snipe, min = 0.35, only_if_pos = true })
			end
			parts[#parts + 1] = string.format("sn:%.2f", snipe)
		end

		return table.concat(parts, ";")
	end)

	-- ============================================================ K16 C 部分公共辅助
	C._enemy_owned_units = function(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" then return nil end
		if type(em.get_master_entities) == "function" then
			local ok_m, res = pcall(em.get_master_entities, em, "enemy")
			if ok_m and type(res) == "table" then
				return res
			end
		end
		local groups = em.component_name_to_contexts
		local grp = type(groups) == "table" and groups.enemy or nil
		if type(grp) == "table" and type(grp.master) == "table" then
			return grp.master
		end
		return nil
	end

	C._enemy_make_vec3 = function(x, y, z)
		local V3 = rawget(_G, "Vector3")
		if type(V3) == "function" or (type(V3) == "table" and getmetatable(V3) and getmetatable(V3).__call) then
			local ok, v = pcall(V3, x, y, z)
			if ok and v ~= nil then return v end
		end
		return { x = x, y = y, z = z }
	end

	-- 本机随机（测试可用 C._k16_rand_override 覆盖，实际运行直接走 math.random）
	C._k16_rand = function()
		if type(C._k16_rand_override) == "function" then
			local ok, v = pcall(C._k16_rand_override)
			if ok and type(v) == "number" then
				return v
			end
		end
		return math.random()
	end

	-- ============================================================ K16 E099：敌军虚拟能量盾（D-0 重构为「护盾血层」）
	-- 原版依据：
	-- - lua__components__health_component.lua:276-303, 576-603, 703-730 与 lua__utility__prediction_utility.lua:9-12：
	--   普通/重甲敌军 health_info 无 authoritative=true，非主端攻击预测扣至 <=0 会发 rpc_set_hitpoints_request 覆盖主端血量，
	--   故不能只在主端维护盾池，必须改走血量总线让每台机器算出一致上限。
	-- - lua__settings__effect_settings.lua:3273, 3462, 3897（护盾火花粒子 "effects/surface_effects/projectile_shield"）。
	-- 叠加语义：盾值为固定点数，按「原版/数据页基准血量 × 其余 hp 倍率 + 盾值」叠加在血条最上面一段，不被 k16_hp_mult 等放大；
	-- 脱战 >= delay 秒且当前血仍在护盾层内（cur > ceil_hp - max_sh）时 2 秒线性补满；一旦打穿伤到本体不再回护盾层（只能靠 E102 回血）。
	C._k16_vshield_eligible = function(u, scope)
		if not u or not C.is_enemy(u) then return false end
		if scope == "all" then return true end
		return C.is_heavy_enemy(u)
	end

	C._k16_unit_base_hp = function(state, unit)
		if not unit then return nil end
		if type(bus.unit_hp_base) == "function" then
			local ok_b, b = pcall(bus.unit_hp_base, state, unit)
			if ok_b and C.is_finite(b) and b > 0 then
				return b
			end
		end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok_s, s = pcall(lsm.get_settings_by_unit, lsm, unit)
			s = ok_s and C._enemy_inner(s) or nil
			local hi = type(s) == "table" and C._enemy_inner(s.health_info) or nil
			if type(hi) == "table" and C.is_finite(hi.health) and hi.health > 0 then
				return hi.health
			end
		end
		local hs = C.health_master_state(state, unit) or C.health_slave_state(state, unit)
		if type(hs) == "table" and hs._hb_bus_hp_applied == nil and C.is_finite(hs.max_hitpoints) and hs.max_hitpoints > 0 then
			return hs.max_hitpoints
		end
		return nil
	end

	C._k16_other_hp_mult = function(state, unit)
		local bucket = type(bus._contribs) == "table" and bus._contribs.hp or nil
		if type(bucket) ~= "table" then
			return 1.0
		end
		local total = 1.0
		for id, c in pairs(bucket) do
			if id ~= "k16_vshield" and type(c) == "table" and type(c.fn) == "function" then
				local act = true
				if type(c.active_fn) == "function" then
					local ok_a, res_a = pcall(c.active_fn)
					act = (not ok_a) or (res_a ~= false)
				end
				if act then
					local ok_v, v = pcall(c.fn, state, unit)
					if ok_v and C.is_finite(v) and v > 0 then
						total = total * v
					end
				end
			end
		end
		return C.clamp(total, 0.005, 100.0)
	end

	C._k16_play_vshield_fx = function(state, victim, now)
		if not victim or not C.unit_alive(victim) then return false end
		local go_id = C.enemy_go_id(victim)
		local rec = C._k16_vshield_fx[victim]
		if type(rec) == "table" and rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id then
			rec = nil
		end
		if type(rec) == "table" and (now - (rec.t or -100)) < 0.3 then
			return false
		end
		local app = rawget(_G, "Application")
		if type(app) ~= "table" or type(app.can_get) ~= "function" then
			return false
		end
		local ok_c, can = pcall(app.can_get, "particles", C.E099_SHIELD_PARTICLE)
		if not (ok_c and can == true) then
			return false
		end
		local wp = type(state) == "table" and state.world_proxy or nil
		local world = (type(wp) == "table" and type(wp.get_world) == "function" and select(2, pcall(wp.get_world, wp)))
			or (type(state) == "table" and state.world) or nil
		local W = rawget(_G, "World")
		local U = rawget(_G, "Unit")
		if not world or type(W) ~= "table" or type(W.create_particles) ~= "function"
			or type(U) ~= "table" or type(U.world_position) ~= "function" then
			return false
		end
		local ok_p, pos = pcall(U.world_position, victim, 0)
		if not (ok_p and pos) then
			return false
		end
		local fx_pos = C._enemy_make_vec3(pos.x or 0, pos.y or 0, (pos.z or 0) + 0.8)
		local Q = rawget(_G, "Quaternion")
		local rot = (type(Q) == "table" and type(Q.identity) == "function" and Q.identity()) or nil
		local ok_fx = pcall(W.create_particles, world, C.E099_SHIELD_PARTICLE, fx_pos, rot)
		if ok_fx then
			C._k16_vshield_fx[victim] = { t = now, go_id = go_id }
			return true
		end
		return false
	end

	bus.add("hp", "k16_vshield", function(state, unit)
		if C._in_k16_vshield_hp then
			return 1.0
		end
		local max_sh = math.floor(C.num("k16_vshield", 0, 0, 1000) + 0.5)
		if max_sh <= 0 then
			return 1.0
		end
		local scope = tostring(C.p("k16_vshield_scope", "heavy"))
		if scope ~= "all" then scope = "heavy" end
		if not C._k16_vshield_eligible(unit, scope) then
			return 1.0
		end
		local base = C._k16_unit_base_hp(state, unit)
		if not base or base <= 0 then
			return 1.0
		end
		C._in_k16_vshield_hp = true
		local ok_o, other = pcall(C._k16_other_hp_mult, state, unit)
		C._in_k16_vshield_hp = nil
		local eff_base = base * ((ok_o and C.is_finite(other) and other > 0) and other or 1.0)
		if eff_base <= 0 then
			return 1.0
		end
		return (eff_base + max_sh) / eff_base
	end, function()
		return math.floor(C.num("k16_vshield", 0, 0, 1000) + 0.5) > 0
	end)

	C.step_k16_vshield = function(state, step_dt, now)
		local max_sh = math.floor(C.num("k16_vshield", 0, 0, 1000) + 0.5)
		local scope = tostring(C.p("k16_vshield_scope", "heavy"))
		if scope ~= "all" then scope = "heavy" end
		local sig = (max_sh > 0) and (tostring(max_sh) .. ":" .. scope) or ""
		if sig ~= C._k16_vshield_sig then
			C._k16_vshield_sig = sig
			if type(bus.scan_hp) == "function" then
				pcall(bus.scan_hp, state)
			end
		end
		if max_sh <= 0 or step_dt <= 0 then
			if max_sh <= 0 and next(C._k16_vshield_fx) ~= nil then
				C._k16_vshield_fx = {}
			end
			return
		end
		local delay = math.floor(C.num("k16_vshield_delay", 4, 2, 8) + 0.5)
		local masters = C._enemy_owned_units(state)
		if type(masters) ~= "table" then
			return
		end
		local em = type(state) == "table" and state.entity_manager or nil
		local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil

		for u in pairs(masters) do
			if u and C.unit_alive(u) and C.enemy_is_owned(state, u) and C._k16_vshield_eligible(u, scope) then
				local m_hs = C.health_master_state(state, u)
				if type(m_hs) == "table" then
					local s_hs = C.health_slave_state(state, u)
					local cons = tonumber(m_hs.constitution) or 0
					local cur = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints)
					local max_hp = tonumber(m_hs.max_hitpoints)
					local dead_or_downed = (m_hs.is_dead == true) or (m_hs.is_downed == true)
						or (type(s_hs) == "table" and (s_hs.is_dead == true or s_hs.is_downed == true))
						or (cur == nil) or (cur <= 0) or (cur <= cons)
					if not dead_or_downed and type(max_hp) == "number" and max_hp > 0 then
						local cap = (type(bus.hp_cap) == "function") and bus.hp_cap(u) or 32000
						local ceil_hp = math.min(max_hp, cap)
						local shield_floor = math.max(0, ceil_hp - max_sh)
						-- 仅当仍在护盾层内（cur > ceil_hp - max_sh）且脱战 >= delay 秒时，2 秒线性补满到上限；打穿后不再补
						if cur < ceil_hp - 1e-4 and cur > shield_floor + 1e-4 then
							local go_id = C.enemy_go_id(u)
							local rec = C._k16_last_hit[u]
							if type(rec) == "table" and rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id then
								rec = nil
								C._k16_last_hit[u] = nil
							end
							local last_t = (type(rec) == "table" and type(rec.t) == "number") and rec.t or -100
							if (now - last_t) >= delay then
								local add = (max_sh * 0.5) * step_dt
								local new_hp = math.min(ceil_hp, cur + add)
								if new_hp > cur + 1e-6 then
									if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
										pcall(hcomp.set_protected, hcomp, m_hs, "hitpoints_real", new_hp)
									else
										m_hs.hitpoints_real = new_hp
									end
									m_hs.hitpoints = math.ceil(new_hp)
									m_hs.dirty = true
								end
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ K16 E101：敌军控制免疫
	-- 原版依据：
	-- - lua__components__status_component.lua:57, 140-141, 310-313（add_immunity_status / add_immunity_element 写主端 immunities_statuses / immunities_elements）；
	-- - lua__components__status_component.lua:319-377（filter_slave_command 预测不查免疫，在从端同步按同一张表拦截）；
	-- - 仅删除本模块写入的免疫键，保留原版/其他模块自带免疫；与 E107 怕光联动（勾减速免疫时怕光也不减速）。
	C._k16_wanted_immunities = function()
		local has_any = false
		local ws = {}
		local we = {}
		for i = 1, #C.E101_IMM_MAP do
			local item = C.E101_IMM_MAP[i]
			if C.on(item.key, false) then
				has_any = true
				for j = 1, #item.statuses do
					ws[item.statuses[j]] = true
				end
				for j = 1, #item.elements do
					we[item.elements[j]] = true
				end
			end
		end
		local scope = tostring(C.p("k16_imm_scope", "all"))
		if scope ~= "heavy" then scope = "all" end
		return has_any, ws, we, scope
	end

	C._k16_enemy_has_slow_imm = function(u)
		if not C.on("k16_imm_slow", false) then
			return false
		end
		local scope = tostring(C.p("k16_imm_scope", "all"))
		if scope == "heavy" then
			return C.is_heavy_enemy(u)
		end
		return true
	end

	C._k16_is_template_blocked = function(tpl_name, ws, we)
		if type(tpl_name) ~= "string" or tpl_name == "" then
			return false
		end
		local sts = rawget(_G, "StatusTemplateSettings")
		local tpl = type(sts) == "table" and sts[tpl_name] or nil
		if type(tpl) ~= "table" then
			return false
		end
		if tpl.status_name and ws[tpl.status_name] then
			return true
		end
		if tpl.element and we[tpl.element] then
			return true
		end
		return false
	end

	C._k16_release_imm_rec = function(state, u, rec)
		if type(rec) ~= "table" then return end
		local states = {}
		if type(rec.ms) == "table" then
			states[#states + 1] = rec.ms
		end
		if u and C.unit_alive(u) then
			local cur_ms = C.comp_master_state(state, "status", u)
			if type(cur_ms) == "table" and cur_ms ~= rec.ms then
				states[#states + 1] = cur_ms
			end
		end
		for i = 1, #states do
			local ms = states[i]
			if type(ms.immunities_statuses) == "table" then
				for s in pairs(rec.statuses) do
					ms.immunities_statuses[s] = nil
				end
			end
			if type(ms.immunities_elements) == "table" then
				for e in pairs(rec.elements) do
					ms.immunities_elements[e] = nil
				end
			end
		end
	end

	C.step_k16_immunity = function(state, now)
		local has_any, ws, we, scope = C._k16_wanted_immunities()
		if not has_any then
			if next(C._k16_imm_added) ~= nil then
				for u, rec in pairs(C._k16_imm_added) do
					C._k16_release_imm_rec(state, u, rec)
				end
				C._k16_imm_added = {}
			end
			return
		end

		local ea = rawget(_G, "EntityAux")
		local qcm = (type(ea) == "table" and type(ea.queue_command_master) == "function") and ea.queue_command_master or nil
		local masters = C._enemy_owned_units(state)
		local active = {}

		if type(masters) == "table" then
			for u in pairs(masters) do
				if u and C.unit_alive(u) and C.enemy_is_owned(state, u) and not C.is_unit_dead(state, u) then
					local ms = C.comp_master_state(state, "status", u)
					if type(ms) == "table" then
						if type(ms.immunities_statuses) ~= "table" then ms.immunities_statuses = {} end
						if type(ms.immunities_elements) ~= "table" then ms.immunities_elements = {} end

						local go_id = C.enemy_go_id(u)
						local rec = C._k16_imm_added[u]
						if type(rec) == "table" and (rec.ms ~= ms or (rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id)) then
							rec = nil
							C._k16_imm_added[u] = nil
						end

						local eligible = (scope == "all") or C.is_heavy_enemy(u)
						if eligible then
							if type(rec) ~= "table" then
								rec = { ms = ms, go_id = go_id, seen_t = now, statuses = {}, elements = {} }
								C._k16_imm_added[u] = rec
							else
								rec.seen_t = now
								if go_id ~= nil then rec.go_id = go_id end
							end
							for s in pairs(ws) do
								if not rec.statuses[s] and ms.immunities_statuses[s] ~= true then
									if qcm then
										pcall(qcm, u, "status", "add_immunity_status", s)
									else
										ms.immunities_statuses[s] = true
									end
									rec.statuses[s] = true
								end
							end
							for e in pairs(we) do
								if not rec.elements[e] and ms.immunities_elements[e] ~= true then
									if qcm then
										pcall(qcm, u, "status", "add_immunity_element", e)
									else
										ms.immunities_elements[e] = true
									end
									rec.elements[e] = true
								end
							end
							-- 取消勾选某项时，仅删除本模块加过的对应键
							for s in pairs(rec.statuses) do
								if not ws[s] then
									ms.immunities_statuses[s] = nil
									rec.statuses[s] = nil
								end
							end
							for e in pairs(rec.elements) do
								if not we[e] then
									ms.immunities_elements[e] = nil
									rec.elements[e] = nil
								end
							end
							if next(rec.statuses) ~= nil or next(rec.elements) ~= nil then
								active[u] = true
							else
								C._k16_imm_added[u] = nil
							end
						elseif type(rec) == "table" then
							C._k16_release_imm_rec(state, u, rec)
							C._k16_imm_added[u] = nil
						end
					end
				end
			end
		end

		for u, rec in pairs(C._k16_imm_added) do
			if not active[u] then
				if C.unit_alive(u) and C.enemy_is_owned(state, u) then
					C._k16_release_imm_rec(state, u, rec)
				end
				C._k16_imm_added[u] = nil
			end
		end
	end

	C._wrap_enemy_status_fsc = function(sc)
		if type(sc) ~= "table" or type(sc.filter_slave_command) ~= "function" or rawget(sc, "_hb_ctl_enemy_status_fsc") then
			return false
		end
		local orig_fsc = sc.filter_slave_command
		sc.filter_slave_command = function(self, unit, ctx, cmd, data, ...)
			if (cmd == "add_status" or cmd == "do_damage") and unit ~= nil and C.is_enemy(unit) then
				local has_any, ws, we, scope = C._k16_wanted_immunities()
				if has_any and (scope == "all" or C.is_heavy_enemy(unit)) then
					if cmd == "add_status" then
						local tpl_name = (type(data) == "string") and data
							or (type(data) == "table" and data.status_effect or nil)
						if C._k16_is_template_blocked(tpl_name, ws, we) then
							return true
						end
					elseif cmd == "do_damage" and type(data) == "table" and type(data.hit_status_effects) == "table" then
						local list = data.hit_status_effects
						local any_blocked = false
						for i = 1, #list do
							if C._k16_is_template_blocked(list[i], ws, we) then
								any_blocked = true
								break
							end
						end
						if any_blocked then
							local kept = {}
							for i = 1, #list do
								if not C._k16_is_template_blocked(list[i], ws, we) then
									kept[#kept + 1] = list[i]
								end
							end
							if #kept == 0 then
								return true
							end
							-- 用 with_overrides 临时替换字段，绝不原地修改共享的 hit_status_effects 设置表
							return C.with_overrides(data, { hit_status_effects = kept }, orig_fsc, self, unit, ctx, cmd, data, ...)
						end
					end
				end
			end
			return orig_fsc(self, unit, ctx, cmd, data, ...)
		end
		sc._hb_ctl_enemy_status_fsc = true
		C.log("装上了：StatusComponent.filter_slave_command (k16_imm)", "INFO")
		return true
	end

	-- ============================================================ K16 E102：敌军脱战自动回血
	-- 原版依据：lua__components__health_component.lua:23, 136, 220-224, 249-251
	-- 仅在本机主端活且未倒地的敌人（hitpoints_real > 0 且 > constitution）上运行，
	-- 用 set_protected 写 hitpoints_real + dirty=true，严禁触碰 hitpoints_decay（穿刺虫触手自带 decay），上限钳至 min(max_hitpoints, bus.hp_cap)。
	C.step_k16_regen = function(state, step_dt, now)
		local pct = math.floor(C.num("k16_regen_pct", 0, 0, 15) + 0.5)
		if pct <= 0 or step_dt <= 0 then
			return
		end
		local delay = math.floor(C.num("k16_regen_delay", 5, 3, 12) + 0.5)
		local masters = C._enemy_owned_units(state)
		if type(masters) ~= "table" then
			return
		end
		local em = type(state) == "table" and state.entity_manager or nil
		local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil

		for u in pairs(masters) do
			if u and C.unit_alive(u) and C.enemy_is_owned(state, u) then
				local m_hs = C.health_master_state(state, u)
				if type(m_hs) == "table" then
					local s_hs = C.health_slave_state(state, u)
					local cons = tonumber(m_hs.constitution) or 0
					local cur = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints)
					local max_hp = tonumber(m_hs.max_hitpoints)
					local dead_or_downed = (m_hs.is_dead == true) or (m_hs.is_downed == true)
						or (type(s_hs) == "table" and (s_hs.is_dead == true or s_hs.is_downed == true))
						or (cur == nil) or (cur <= 0) or (cur <= cons)
					if not dead_or_downed and type(max_hp) == "number" and max_hp > 0 then
						local cap = (type(bus.hp_cap) == "function") and bus.hp_cap(u) or 32000
						local ceil_hp = math.min(max_hp, cap)
						if cur < ceil_hp - 1e-4 then
							local go_id = C.enemy_go_id(u)
							local rec = C._k16_last_hit[u]
							if type(rec) == "table" and rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id then
								rec = nil
								C._k16_last_hit[u] = nil
							end
							local last_t = (type(rec) == "table" and type(rec.t) == "number") and rec.t or -100
							if (now - last_t) >= delay then
								local add = max_hp * (pct / 100.0) * step_dt
								local new_hp = math.min(ceil_hp, cur + add)
								if new_hp > cur + 1e-6 then
									if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
										pcall(hcomp.set_protected, hcomp, m_hs, "hitpoints_real", new_hp)
									else
										m_hs.hitpoints_real = new_hp
									end
									m_hs.hitpoints = math.ceil(new_hp)
									m_hs.dirty = true
								end
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ K16 E105：敌军攻击附魔
	-- 原版依据：
	-- - lua__components__status_component.lua:272-277（command_master "add_status" 接 { status_effect, attacker_unit, owner_unit }）；
	--   严禁调从端 "add_status"（L331 引用未定义全局 status_effect 必崩溃）。
	-- - lua__components__shield_component.lua:279 & teleport_shield_component.lua:177, 191（挡伤前置 data.power = 0）。
	-- - lua__settings__status_settings.lua:438-466, 514-541（燃烧/剧毒 DOT 跳伤均同时带 armorignore=true & ignore_authoritative=true，必须排除防自触发死循环）。
	-- E105 兜底识别敌军投射物/手雷/纳米打击单位（发射怪已死亡或弹丸本身不带 enemy 组件时仍可正确判定来源，严禁对已销毁单位调用 Unit.get_data）
	C._k16_is_enemy_projectile_unit = function(u)
		if u == nil or not C.unit_alive(u) then return false end
		if C.is_player(u) then return false end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.get_data) ~= "function" then
			return false
		end
		local ok_sp, sp = pcall(U.get_data, u, "settings_path")
		if not ok_sp or type(sp) ~= "string" or sp == "" then
			return false
		end
		if sp:find("^characters/bug_") or sp:find("^characters/cyborg_") or sp:find("^characters/illuminate_") then
			return true
		end
		if sp:find("enemy_nanobot_strike", 1, true) then
			return true
		end
		return false
	end

	C._handle_k16_enchant = function(state, unit, data, pre_power, hs)
		local mode = tostring(C.p("k16_enchant", "none"))
		if mode == "none" or (mode ~= "mix" and C.E105_ENCHANT_TEMPLATES[mode] == nil) then
			return false
		end
		if type(data) ~= "table" or type(pre_power) ~= "number" or pre_power <= 0 then
			return false
		end
		if data._hb_internal or (data.armorignore == true and data.ignore_authoritative == true) then
			return false
		end
		if not unit or not C.unit_alive(unit) or not C.is_player(unit) then
			return false
		end
		if type(hs) == "table" and hs.invincible == true then
			return false
		end
		if C.is_unit_dead(state, unit) or C.is_unit_seated(state, unit) then
			return false
		end

		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then
			return false
		end
		-- 仅在挨打潜兵本人机器（本机持有该潜兵 status 主端）执行
		local is_local_status = (C.comp_master_state(state, "status", unit) ~= nil)
		if not is_local_status and type(ea.has_component_master) == "function" then
			local ok_m, has_m = pcall(ea.has_component_master, unit, "status")
			is_local_status = ok_m and has_m == true
		end
		if not is_local_status then
			return false
		end

		local atk = data.attacker_unit
		local own = data.owner_unit
		local atk_alive = (atk ~= nil and C.unit_alive(atk))
		local own_alive = (own ~= nil and C.unit_alive(own))
		local from_enemy = (atk_alive and C.is_enemy(atk))
			or (own_alive and C.is_enemy(own))
			or (atk_alive and C._k16_is_enemy_projectile_unit(atk))
			or (own_alive and C._k16_is_enemy_projectile_unit(own))
		if not from_enemy then
			return false
		end

		local now = C.now_sec()
		if (now - (C._k16_enchant_cd[unit] or -100)) < 0.5 then
			return false
		end

		local pct = math.floor(C.num("k16_enchant_pct", 100, 5, 100) + 0.5)
		if pct < 100 and (C._k16_rand() * 100.0) >= pct then
			return false
		end

		local tpls
		if mode == "mix" then
			tpls = (C._k16_rand() < 0.5) and C.E105_ENCHANT_TEMPLATES.burn or C.E105_ENCHANT_TEMPLATES.poison
		else
			tpls = C.E105_ENCHANT_TEMPLATES[mode]
		end
		if type(tpls) ~= "table" or #tpls == 0 then
			return false
		end

		local sts = rawget(_G, "StatusTemplateSettings")
		local safe_atk = atk_alive and atk or nil
		local safe_own = own_alive and own or nil
		local queued = 0
		for i = 1, #tpls do
			local tpl = tpls[i]
			if type(tpl) == "string" and tpl ~= "" and (type(sts) ~= "table" or type(sts[tpl]) == "table") then
				pcall(ea.queue_command_master, unit, "status", "add_status", {
					status_effect = tpl,
					attacker_unit = safe_atk,
					owner_unit = safe_own,
				})
				queued = queued + 1
			end
		end
		if queued <= 0 then
			return false
		end

		C._k16_enchant_cd[unit] = now
		return true
	end

	-- ============================================================ HealthComponent.command_master 总线监听器（E099 火花 / E099+E102 记挨打 / E105 附魔）
	C._k16_hc_pool = C._k16_hc_pool or {}
	C._k16_hc_depth = 0
	C._k16_hc_pre = function(self, unit, ctx, cmd, data)
		if unit == nil then return nil end
		local is_en = C.is_enemy(unit)
		local is_pl = (not is_en) and (cmd == "do_damage") and C.is_player(unit)
		if not is_en and not is_pl then return nil end

		local state = C.current_game_state()
		local hs = (type(ctx) == "table" and type(ctx.state) == "table" and ctx.state) or C.health_master_state(state, unit)

		if is_en then
			if not C.enemy_is_owned(state, unit) then return nil end
			local pre_hp = (type(hs) == "table") and (tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints)) or nil
			local max_hp = (type(hs) == "table") and tonumber(hs.max_hitpoints) or nil
			C._k16_hc_depth = C._k16_hc_depth + 1
			local d = C._k16_hc_depth
			local slot = C._k16_hc_pool[d]
			if not slot then
				slot = {}
				C._k16_hc_pool[d] = slot
			end
			slot.is_en = true
			slot.state = state
			slot.hs = hs
			slot.pre_hp = pre_hp
			slot.max_hp = max_hp
			slot.pre_power = nil
			return nil, nil, d
		end

		-- 本机主端潜兵 do_damage -> E105 敌军攻击附魔
		local pre_power = (type(data) == "table") and tonumber(data.power) or nil
		if pre_power == nil or pre_power <= 0 then return nil end
		C._k16_hc_depth = C._k16_hc_depth + 1
		local d = C._k16_hc_depth
		local slot = C._k16_hc_pool[d]
		if not slot then
			slot = {}
			C._k16_hc_pool[d] = slot
		end
		slot.is_en = false
		slot.state = state
		slot.hs = hs
		slot.pre_hp = nil
		slot.max_hp = nil
		slot.pre_power = pre_power
		return nil, nil, d
	end
	C._k16_hc_post = function(self, unit, ctx, cmd, data, a6, orig_cm, d, ok)
		local slot = C._k16_hc_pool[d]
		local is_en = slot and slot.is_en or false
		local state = slot and slot.state or nil
		local hs = slot and slot.hs or nil
		local pre_hp = slot and slot.pre_hp or nil
		local max_hp = slot and slot.max_hp or nil
		local pre_power = slot and slot.pre_power or nil
		if slot then
			slot.state = nil
			slot.hs = nil
		end
		C._k16_hc_depth = d - 1
		if not ok then return end
		if is_en then
			local post_hp = (type(hs) == "table") and (tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints)) or nil
			local took_hp = (pre_hp ~= nil and post_hp ~= nil and post_hp < pre_hp - 1e-6)
			if took_hp then
				local now = C.now_sec()
				local go_id = C.enemy_go_id(unit)
				local rec = C._k16_last_hit[unit]
				if rec then
					rec.t = now
					rec.go_id = go_id
				else
					C._k16_last_hit[unit] = { t = now, go_id = go_id }
				end
				-- E099 护盾血层：挨打前仍在护盾层内（pre_hp > ceil_hp - max_sh）则冒蓝色护盾火花（0.3s 限频）
				local max_sh = math.floor(C.num("k16_vshield", 0, 0, 1000) + 0.5)
				if max_sh > 0 and type(max_hp) == "number" and max_hp > 0 then
					local scope = tostring(C.p("k16_vshield_scope", "heavy"))
					if scope ~= "all" then scope = "heavy" end
					if C._k16_vshield_eligible(unit, scope) then
						local cap = (type(bus.hp_cap) == "function") and bus.hp_cap(unit) or 32000
						local ceil_hp = math.min(max_hp, cap)
						local shield_floor = math.max(0, ceil_hp - max_sh)
						if pre_hp > shield_floor + 1e-4 then
							pcall(C._k16_play_vshield_fx, state, unit, now)
						end
					end
				end
			end
		elseif pre_power ~= nil and pre_power > 0 then
			local ok_e, err_e = pcall(C._handle_k16_enchant, state, unit, data, pre_power, hs)
			if not ok_e then
				C.log_limited("k16_enchant", err_e)
			end
		end
	end

	C._wrap_enemy_health_cm = function(hc)
		if type(hc) ~= "table" or type(hc.command_master) ~= "function" or rawget(hc, "_hb_ctl_enemy_hc_cm") then
			return false
		end
		bus.on_health_cmd("controls_k16_enemy", {
			order = 330,
			cmds = { do_damage = true, set_hitpoints = true },
			active = C.has_active_params,
			pre = C._k16_hc_pre,
			post = C._k16_hc_post,
			need_finally = true,
		}, hc)
		hc._hb_ctl_enemy_hc_cm = true
		C.log("装上了：HealthComponent.command_master (k16_enemy_runtime)", "INFO")
		return true
	end

	-- ============================================================ K16 E107：鬼城手电筒照怪减速（怕光）
	-- 原版依据：
	-- - lua__components__character_component.lua:305-318（generated_level.time_of_day == "night" or "ghost_town" 开手电）；
	-- - lua__components__character_component.lua:1086-1114（所有机器的潜兵位置与朝向从端同步，Unit.world_position + Quaternion.forward(Unit.world_rotation)）。
	-- 每 0.2 秒重算一次本机主端受照敌人名单；挂到敌军移速拦截总线；勾选 E101 减速与静滞免疫的怪不减速。
	C._k16_light_env_ok = function(state, scope)
		if scope == "all" then
			return true
		end
		local gl = type(state) == "table" and state.generated_level or nil
		if type(gl) ~= "table" then
			return false
		end
		return gl.time_of_day == "night" or gl.time_of_day == "ghost_town" or rawget(gl, "_hb_ghost") == true
	end

	C._read_unit_fwd_xy = function(state, unit)
		local U = rawget(_G, "Unit")
		local Q = rawget(_G, "Quaternion")
		if unit and type(U) == "table" and type(U.world_rotation) == "function"
			and type(Q) == "table" and type(Q.forward) == "function" then
			local ok_r, rot = pcall(U.world_rotation, unit, 0)
			if ok_r and rot ~= nil then
				local ok_f, fwd = pcall(Q.forward, rot)
				if ok_f and fwd ~= nil and type(fwd.x) == "number" and type(fwd.y) == "number" then
					local len = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
					if len > 1e-5 then
						return fwd.x / len, fwd.y / len
					end
				end
			end
		end
		local cs = C.comp_slave_state(state, "character", unit) or C.comp_master_state(state, "character", unit)
		if type(cs) == "table" and type(cs.rotation_angle) == "number"
			and type(math.normalized_angle_to_quaternion) == "function"
			and type(Q) == "table" and type(Q.forward) == "function" then
			local ok_q, rot = pcall(math.normalized_angle_to_quaternion, cs.rotation_angle)
			if ok_q and rot ~= nil then
				local ok_f, fwd = pcall(Q.forward, rot)
				if ok_f and fwd ~= nil and type(fwd.x) == "number" and type(fwd.y) == "number" then
					local len = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
					if len > 1e-5 then
						return fwd.x / len, fwd.y / len
					end
				end
			end
		end
		return nil, nil
	end

	C._collect_light_casters = function(state)
		local casters = {}
		local seen = {}
		local candidates = C.all_alive_avatars(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" and type(em.get_slave_entities) == "function" then
			local ok_c, chars = pcall(em.get_slave_entities, em, "character")
			if ok_c and type(chars) == "table" then
				for pu in pairs(chars) do
					candidates[#candidates + 1] = pu
				end
			end
		end
		for i = 1, #candidates do
			local pu = candidates[i]
			if pu and not seen[pu] and C.unit_alive(pu) and C.is_player(pu) then
				seen[pu] = true
				if not C.is_unit_dead(state, pu) and not C.is_unit_downed(state, pu) and not C.is_unit_seated(state, pu) then
					local m_cs = C.comp_master_state(state, "character", pu)
					local s_cs = C.comp_slave_state(state, "character", pu)
					local extracted = (type(m_cs) == "table" and m_cs.has_extracted == true)
						or (type(s_cs) == "table" and s_cs.has_extracted == true)
					if not extracted then
						local p = C._read_unit_pos_tbl(pu)
						local fx, fy = C._read_unit_fwd_xy(state, pu)
						if p and fx and fy then
							casters[#casters + 1] = { x = p.x, y = p.y, fx = fx, fy = fy }
						end
					end
				end
			end
		end
		return casters
	end

	C.step_k16_light = function(state, dt, now)
		local slow_pct = math.floor(C.num("k16_light_slow", 0, 0, 80) + 0.5)
		local scope = tostring(C.p("k16_light_scope", "night"))
		if scope ~= "all" then scope = "night" end
		local all_imm = C.on("k16_imm_slow", false) and (tostring(C.p("k16_imm_scope", "all")) ~= "heavy")

		if slow_pct <= 0 or all_imm or not C._k16_light_env_ok(state, scope) then
			C._k16_light_active_flag = false
			C._k16_light_acc = 0.2
			if next(C._k16_light_lit) ~= nil then
				C._k16_light_lit = {}
			end
			return
		end

		C._k16_light_active_flag = true
		C._k16_light_acc = (C._k16_light_acc or 0.2) + dt
		if C._k16_light_acc < 0.2 then
			return
		end
		C._k16_light_acc = C._k16_light_acc - 0.2
		if C._k16_light_acc >= 0.2 then C._k16_light_acc = 0 end

		local new_lit = {}
		local casters = C._collect_light_casters(state)
		if #casters > 0 then
			local masters = C._enemy_owned_units(state)
			if type(masters) == "table" then
				for u in pairs(masters) do
					if u and C.unit_alive(u) and C.enemy_is_owned(state, u)
						and not C.is_unit_dead(state, u) and not C._k16_enemy_has_slow_imm(u) then
						local ep = C._read_unit_pos_tbl(u)
						if ep then
							for i = 1, #casters do
								local c = casters[i]
								local dx = ep.x - c.x
								local dy = ep.y - c.y
								local d2 = dx * dx + dy * dy
								if d2 <= C.E107_LIGHT_DIST_SQ then
									if d2 <= 1e-6 then
										new_lit[u] = true
										break
									else
										local dot = (dx * c.fx + dy * c.fy) / math.sqrt(d2)
										if dot >= C.E107_LIGHT_COS then
											new_lit[u] = true
											break
										end
									end
								end
							end
						end
					end
				end
			end
		end
		C._k16_light_lit = new_lit
	end

	C.add_enemy_speed_contrib("k16_light_slow", function(state, unit)
		if not C._k16_light_lit[unit] or C._k16_enemy_has_slow_imm(unit) then
			return 1.0
		end
		local slow_pct = math.floor(C.num("k16_light_slow", 0, 0, 80) + 0.5)
		if slow_pct <= 0 then
			return 1.0
		end
		return C.clamp(1.0 - slow_pct / 100.0, 0.2, 1.0)
	end, function()
		return C._k16_light_active_flag == true and next(C._k16_light_lit) ~= nil
	end)

	-- ============================================================ 生命周期与幂等补装
	C.install_enemy_hooks = function()
		C._wrap_enemy_speed(rawget(_G, "EnemyComponent"))
		C._wrap_enemy_health_cm(rawget(_G, "HealthComponent"))
		C._wrap_enemy_status_fsc(rawget(_G, "StatusComponent"))
	end

	C._prune_enemy_caches = function(now)
		for u, rec in pairs(C._enemy_roll_cache) do
			if not C.unit_alive(u) or (now - (rec.t or 0)) >= 300 then
				C._enemy_roll_cache[u] = nil
			end
		end
		for u, t0 in pairs(C._enemy_ring_last) do
			if not C.unit_alive(u) or (now - (t0 or 0)) >= 60 then
				C._enemy_ring_last[u] = nil
			end
		end
		for u, rec in pairs(C._k16_last_hit) do
			if not C.unit_alive(u) or (now - (rec.t or 0)) >= 300 then
				C._k16_last_hit[u] = nil
			end
		end
		for u, t0 in pairs(C._k16_enchant_cd) do
			if not C.unit_alive(u) or (now - (t0 or 0)) >= 60 then
				C._k16_enchant_cd[u] = nil
			end
		end
		for u, rec in pairs(C._k16_vshield_fx) do
			if not C.unit_alive(u) or (now - (rec.t or 0)) >= 60 then
				C._k16_vshield_fx[u] = nil
			end
		end
		for u, rec in pairs(C._k16_imm_added) do
			if not C.unit_alive(u) or (now - (rec.seen_t or 0)) >= 300 then
				C._k16_imm_added[u] = nil
			end
		end
	end

	C.reset_enemy = function(in_exit)
		C._enemy_layer_acc = 0.5
		C._enemy_scan_state = nil
		C._enemy_roll_cache = {}
		C._enemy_track = {}
		C._enemy_ring_last = {}
		C._enemy_prune_acc = 0
		C._k16_vshield_fx = {}
		C._k16_vshield_sig = ""
		C._k16_last_hit = {}
		C._k16_imm_added = {}
		C._k16_enchant_cd = {}
		C._k16_light_lit = {}
		C._k16_light_active_flag = false
		C._k16_light_acc = 0.2
		C._k16_rt_acc = 0.25
		C._k16_rt_dt = 0
		pcall(C.sync_enemy_layer)
	end

	C.tick_enemy = function(state, dt)
		if not C._hooks_due or C._hooks_due("enemy", dt) then
			C.install_enemy_hooks()
		end
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		C._enemy_layer_acc = (C._enemy_layer_acc or 0) + dtv
		if C._enemy_layer_acc >= 0.5 then
			C._enemy_layer_acc = C._enemy_layer_acc - 0.5
			if C._enemy_layer_acc >= 0.5 then C._enemy_layer_acc = 0 end
			pcall(C.sync_enemy_layer)
		end
		-- 20Hz 节流扫描敌军（120 FPS 下省 6 倍扫描，同时 50ms 响应不影响死亡/生成事件）
		C._enemy_scan_acc = (C._enemy_scan_acc or 0.05) + dtv
		if C._enemy_scan_acc >= 0.05 or dtv == 0 then
			C._enemy_scan_acc = 0
			pcall(C.scan_enemies, state)
		end
		local now = C.now_sec()
		C._k16_rt_dt = (C._k16_rt_dt or 0) + dtv
		C._k16_rt_acc = (C._k16_rt_acc or 0.25) + dtv
		if C._k16_rt_acc >= 0.25 then
			local step_dt = C._k16_rt_dt
			C._k16_rt_dt = 0
			C._k16_rt_acc = C._k16_rt_acc - 0.25
			if C._k16_rt_acc >= 0.25 then C._k16_rt_acc = 0 end
			pcall(C.step_k16_vshield, state, step_dt, now)
			pcall(C.step_k16_immunity, state, now)
			pcall(C.step_k16_regen, state, step_dt, now)
		end
		pcall(C.step_k16_light, state, dtv, now)
		C._enemy_prune_acc = (C._enemy_prune_acc or 0) + dtv
		if C._enemy_prune_acc >= 5.0 then
			C._enemy_prune_acc = 0
			pcall(C._prune_enemy_caches, now)
		end
	end

	bus.on_tick("controls_enemy", C.tick_enemy)
	bus.on_reset("controls_enemy", C.reset_enemy)
	end
end
