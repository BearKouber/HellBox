-- HellBox 公共底层总线（hellbox_bus.lua，2026-12-04 批次 1）
-- 统一承接：潜兵移速与动画上限、伤害与护盾结算（护甲之后乘）、主从血量安全与上限折算减伤、
-- 全队样本计数、局内 HUD 顶栏统一排布、周期计时器与倒计时预警。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local B = HellBoxBus or {}
	HellBoxBus = B

	-- 性能红线（见 docs/performance_guidelines.md）：
	-- 严禁全局覆写引擎高频 C API（Unit.get_data / Unit.has_data / Unit.is_a 等）！
	-- LuaJIT 2.0 中带变参 `...` 的 Lua 包装函数属于 JIT NYI，会导致全引擎热循环 trace abort 并退回解释执行（大怪潮下直接腰斩 FPS）。
	-- 防死 Unit 崩溃必须严格在各模块自身调用点前置 `Unit.alive(u)` 守卫，绝不污染全局 `Unit` 表。

	B.version = 1
	B._contribs = B._contribs or { speed = {}, damage = {}, hp = {} }
	B._contrib_list = B._contrib_list or { speed = {}, damage = {}, hp = {} }
	B._dmg_obs_gates = B._dmg_obs_gates or {}
	B._dmg_obs_list = B._dmg_obs_list or {}
	B._err_counts = B._err_counts or {}
	B._hud_providers = B._hud_providers or {}
	B._hud_ordered = B._hud_ordered or {}
	B._hud_dirty = true
	B._timers = B._timers or {}
	B._tick_cbs = B._tick_cbs or {}
	B._tick_order = B._tick_order or {}
	B._reset_cbs = B._reset_cbs or {}
	B._reset_order = B._reset_order or {}
	B._dmg_stack = B._dmg_stack or {}
	B._hp_states = B._hp_states or setmetatable({}, { __mode = "k" })
	B._hp_scan_acc = B._hp_scan_acc or 0
	B._mission_elapsed = B._mission_elapsed or 0
	B._session_gl = B._session_gl or nil
	B._hud_id = B._hud_id or nil
	B._hud_ref = B._hud_ref or nil
	B._frame = B._frame or 0

	-- 全游戏使用 int20 血量网络类型的单位（原版 unit_path_to_network_object.lua L86-93, L326-329 核实）
	local BOSS_PATHS = {
		["characters/bug_boss/bug_boss"] = true,
		["characters/cyborg_boss/cyborg_boss"] = true,
		["characters/illuminate_boss/illuminate_boss"] = true,
	}
	local BOSS_NAMES = {
		bug_boss = true,
		cyborg_boss = true,
		illuminate_boss = true,
	}

	local function bus_log(msg, level)
		local fn = rawget(_G, "HellBoxLog")
		if type(fn) == "function" then
			pcall(fn, "bus", tostring(msg), level or "INFO")
		end
	end

	local function log_limited(tag, msg, level)
		local n = (B._err_counts[tag] or 0) + 1
		B._err_counts[tag] = n
		if n <= 3 then
			bus_log(string.format("[%s] #%d: %s", tostring(tag), n, tostring(msg)), level or "ERROR")
		end
	end

	local function clamp(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end

	local function is_finite_num(v)
		return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
	end

	local function now_sec()
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local t = app.time_since_launch()
			if type(t) == "number" then return t end
		end
		return os.clock()
	end

	local function unit_alive(u)
		if not u then return false end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.alive) ~= "function" then return true end
		if type(u) == "userdata" then
			return U.alive(u) == true
		end
		local ok, res = pcall(U.alive, u)
		return ok and res == true
	end

	local function current_game_state()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if type(sm) ~= "table" or type(sm.get_current_state_name) ~= "function" or sm:get_current_state_name() ~= "game" then
			return nil
		end
		return type(sm.get_current_state) == "function" and sm:get_current_state() or nil
	end

	local function is_player_unit(u)
		if not u then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return false end
		if type(u) == "userdata" then
			return ea.has_component(u, "character") == true
		end
		local ok, res = pcall(ea.has_component, u, "character")
		return ok and res == true
	end

	local function get_unit_settings(u)
		if not u then return nil end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) ~= "table" or type(lsm.get_settings_by_unit) ~= "function" then return nil end
		local ok, s = pcall(lsm.get_settings_by_unit, lsm, u)
		return (ok and type(s) == "table") and s or nil
	end

	local function is_boss_unit(u)
		if not u or not unit_alive(u) then return false end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.get_data) == "function" then
			local ok_d, sp = pcall(U.get_data, u, "settings_path")
			if ok_d and type(sp) == "string" and BOSS_PATHS[sp] then return true end
		end
		local s = get_unit_settings(u)
		if type(s) == "table" then
			if type(s.unit_path) == "string" and BOSS_PATHS[s.unit_path] then return true end
			if type(s.settings_path) == "string" and BOSS_PATHS[s.settings_path] then return true end
			local ei = s.enemy_info
			if type(ei) == "table" then
				if (ei.enemy_name and BOSS_NAMES[ei.enemy_name]) or (ei.enemy_type and BOSS_NAMES[ei.enemy_type]) then
					return true
				end
			end
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_e, es = pcall(ea.state, u, "enemy")
			local ei = ok_e and type(es) == "table" and type(es.settings) == "table" and es.settings.enemy_info or nil
			if type(ei) == "table" then
				if (ei.enemy_name and BOSS_NAMES[ei.enemy_name]) or (ei.enemy_type and BOSS_NAMES[ei.enemy_type]) then
					return true
				end
			end
		end
		return false
	end

	local function settings_base_hp(u)
		local s = get_unit_settings(u)
		local hi = type(s) == "table" and s.health_info or nil
		if type(hi) == "table" and type(hi.health) == "number" and hi.health > 0 then
			return hi.health
		end
		return nil
	end

	local function get_health_master_state(state, u)
		if not u then return nil end
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local hgrp = type(groups) == "table" and groups.health or nil
			if type(hgrp) == "table" and type(hgrp.master) == "table" then
				local ctx = hgrp.master[u]
				return (type(ctx) == "table" and type(ctx.state) == "table") and ctx.state or nil
			end
			if type(em.get_master_entities) == "function" then
				local ok_m, masters = pcall(em.get_master_entities, em, "health")
				if ok_m and type(masters) == "table" then
					local ctx = masters[u]
					return (type(ctx) == "table" and type(ctx.state) == "table") and ctx.state or nil
				end
			end
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state_master) == "function" then
			if type(ea.has_component_master) == "function" then
				local ok_h, has = pcall(ea.has_component_master, u, "health")
				if not (ok_h and has) then return nil end
			end
			local ok_s, hs = pcall(ea.state_master, u, "health")
			if ok_s and type(hs) == "table" then return hs end
		end
		return nil
	end

	local function get_health_slave_state(state, u)
		if not u then return nil end
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local hgrp = type(groups) == "table" and groups.health or nil
			if type(hgrp) == "table" and type(hgrp.slave) == "table" then
				local ctx = hgrp.slave[u]
				if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
			end
			if type(em.get_slave_entities) == "function" then
				local ok_s, slaves = pcall(em.get_slave_entities, em, "health")
				if ok_s and type(slaves) == "table" then
					local ctx = slaves[u]
					if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
				end
			end
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_s, hs = pcall(ea.state, u, "health")
			if ok_s and type(hs) == "table" then return hs end
		end
		return nil
	end

	local function aux_state(u, comp)
		local ea = rawget(_G, "EntityAux")
		if not u or type(ea) ~= "table" or type(ea.state) ~= "function" then return nil end
		local ok, st = pcall(ea.state, u, comp)
		return (ok and type(st) == "table") and st or nil
	end

	local function get_shield_state(state, u)
		if not u then return nil end
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local sgrp = type(groups) == "table" and groups.shield or nil
			if type(sgrp) == "table" and type(sgrp.slave) == "table" then
				local ctx = sgrp.slave[u]
				if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
			end
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_s, ss = pcall(ea.state, u, "shield")
			if ok_s and type(ss) == "table" then return ss end
		end
		return nil
	end

	local function read_avatar_unit(go)
		return go and go:exists() and go:get("avatar_unit") or nil
	end

	local function all_alive_avatars(state)
		local out = {}
		if type(state) ~= "table" then return out end
		for _, p in ipairs(state.players or {}) do
			local go = p.player_go
			local ok, av = pcall(read_avatar_unit, go)
			if ok and av and unit_alive(av) then
				out[#out + 1] = av
			end
		end
		return out
	end

	local function rebuild_contrib_list(bus)
		local bucket = B._contribs[bus]
		local list = {}
		if type(bucket) == "table" then
			for _, c in pairs(bucket) do
				list[#list + 1] = c
			end
		end
		B._contrib_list[bus] = list
		return list
	end

	-- ============================================================ 贡献者注册与聚合
	function B.add(bus, id, fn, active_fn)
		local bucket = B._contribs[bus]
		if type(bucket) ~= "table" or id == nil or type(fn) ~= "function" then
			return false
		end
		bucket[id] = {
			id = id,
			fn = fn,
			active_fn = type(active_fn) == "function" and active_fn or nil,
		}
		rebuild_contrib_list(bus)
		B._hc_cache_frame = -1
		if bus == "hp" then
			B._hp_scan_acc = 1.0
		end
		return true
	end

	function B.remove(bus, id)
		local bucket = B._contribs[bus]
		if type(bucket) ~= "table" or id == nil then return false end
		bucket[id] = nil
		rebuild_contrib_list(bus)
		B._hc_cache_frame = -1
		if bus == "hp" then
			B._hp_scan_acc = 1.0
		end
		return true
	end

	local function contrib_is_active(bus, id, c)
		local afn = c.active_fn
		if not afn then return true end
		return afn() ~= false
	end

	local function any_contrib_active(bus)
		local list = B._contrib_list[bus]
		if not list then return false end
		for i = 1, #list do
			local c = list[i]
			if contrib_is_active(bus, c.id, c) then
				return true
			end
		end
		return false
	end

	local function eval_bus(bus, allow_zero, lo, hi, ...)
		local list = B._contrib_list[bus]
		if not list or #list == 0 then return 1.0 end
		local total = 1.0
		local has_zero = false
		for i = 1, #list do
			local c = list[i]
			if contrib_is_active(bus, c.id, c) then
				local ok, v = pcall(c.fn, ...)
				if not ok then
					log_limited(bus .. ":" .. tostring(c.id), v)
				elseif is_finite_num(v) and (allow_zero and v >= 0 or v > 0) then
					if v == 0 then
						has_zero = true
					end
					total = total * v
				end
			end
		end
		if allow_zero and has_zero then
			return 0.0
		end
		return clamp(total, lo, hi)
	end

	-- ============================================================ 3.1 潜兵移速总线
	function B.speed_mult(state, unit)
		if not is_player_unit(unit) then return 1.0 end
		return eval_bus("speed", true, 0.2, 3.0, state, unit)
	end

	-- ============================================================ 3.2 伤害与护盾结算总线
	function B.damage_mult(state, victim, data, comp)
		return eval_bus("damage", true, 0.0, 20.0, state, victim, data, comp)
	end

	-- 内部贡献者：血量上限钳制（32000/500000）溢出部分折算成减伤
	B.add("damage", "bus_hp_cap", function(state, victim, data, comp)
		if comp ~= "health" or not victim then return 1.0 end
		local hs = get_health_master_state(state, victim) or get_health_slave_state(state, victim)
		local dr = type(hs) == "table" and hs._hb_bus_hp_dr or nil
		if is_finite_num(dr) and dr > 0 and dr < 1.0 then
			return dr
		end
		return 1.0
	end, function()
		return next(B._hp_states) ~= nil
	end)

	-- ============================================================ 3.3 敌军 / 潜兵血量安全总线
	function B.hp_cap(unit)
		if is_player_unit(unit) then return math.huge end
		if is_boss_unit(unit) then return 500000 end
		return 32000
	end

	function B.hp_mult(state, unit)
		return eval_bus("hp", false, 0.005, 100.0, state, unit)
	end

	function B.unit_hp_base(state, unit)
		local hs = get_health_master_state(state, unit) or get_health_slave_state(state, unit)
		return type(hs) == "table" and hs._hb_bus_hp_base or nil
	end

	function B.unit_hp_mult(state, unit)
		local hs = get_health_master_state(state, unit) or get_health_slave_state(state, unit)
		return (type(hs) == "table" and type(hs._hb_bus_hp_mult) == "number") and hs._hb_bus_hp_mult or 1.0
	end

	local function sync_hp_meta(dst, base, want_mult, new_max, dr, reset_flag)
		if type(dst) ~= "table" then return end
		if reset_flag then
			dst._hb_bus_hp_base = nil
			dst._hb_bus_hp_mult = nil
			dst._hb_bus_hp_applied = nil
			dst._hb_bus_hp_dr = nil
			B._hp_states[dst] = nil
		else
			dst._hb_bus_hp_base = base
			dst._hb_bus_hp_mult = want_mult
			dst._hb_bus_hp_applied = new_max
			dst._hb_bus_hp_dr = dr
			B._hp_states[dst] = true
		end
	end

	function B.apply_unit_hp(state, u, want_mult)
		if not unit_alive(u) or type(state) ~= "table" then return end
		if not is_finite_num(want_mult) or want_mult <= 0 then want_mult = 1.0 end

		local is_p = is_player_unit(u)
		local m_hs = get_health_master_state(state, u)
		local s_hs = get_health_slave_state(state, u)

		-- 潜兵仅修改本机主端；敌人同时支持主端（上限+按比例血量）与从端（仅上限同步）
		if is_p and not m_hs then return end
		local is_master = (m_hs ~= nil)
		local hs = m_hs or s_hs
		if type(hs) ~= "table" or type(hs.max_hitpoints) ~= "number" then return end

		local em = state.entity_manager
		local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
		local cap = B.hp_cap(u)
		local reset_to_one = math.abs(want_mult - 1.0) < 1e-4

		-- 确定基准血量（潜兵优先用 hs.health_info.health 以与 PlayerParamsMod 协同）
		local info_hp = (is_p and type(hs.health_info) == "table" and type(hs.health_info.health) == "number" and hs.health_info.health > 0)
			and hs.health_info.health or nil
		local base
		if info_hp ~= nil then
			base = info_hp
		else
			local last_written = hs._hb_bus_hp_applied
			if last_written ~= nil then
				if math.abs(hs.max_hitpoints - last_written) >= 1 then
					-- 外部（EnemyParamsMod / Boss 倍率 / 引擎重设）改写过上限：换新基准
					hs._hb_bus_hp_base = hs.max_hitpoints
				end
			else
				-- 首次见到或迁移后新表：检查是否已等于「设置表原始血量 × 倍率」防迁移二次相乘
				local set_hp = settings_base_hp(u)
				if set_hp and not reset_to_one then
					local exp_raw = math.max(1, math.floor(set_hp * want_mult + 0.5))
					local exp_cap = math.min(cap, exp_raw)
					if math.abs(hs.max_hitpoints - exp_cap) < 1 then
						local dr = exp_raw > cap and ((exp_cap / set_hp) / want_mult) or nil
						sync_hp_meta(hs, set_hp, want_mult, exp_cap, dr, false)
						if is_master and type(s_hs) == "table" and s_hs ~= hs then
							s_hs.max_hitpoints = exp_cap
							sync_hp_meta(s_hs, set_hp, want_mult, exp_cap, dr, false)
						end
						return
					end
				end
				hs._hb_bus_hp_base = hs.max_hitpoints
			end
			base = hs._hb_bus_hp_base
		end
		if type(base) ~= "number" or base <= 0 then return end

		local raw_target = math.max(1, math.floor(base * want_mult + 0.5))
		local new_max = math.min(cap, raw_target)
		local dr = nil
		if not reset_to_one and raw_target > cap then
			dr = (new_max / base) / want_mult
		end

		local prev_mult = hs._hb_bus_hp_mult or 1.0
		local prev_dr = hs._hb_bus_hp_dr
		local same_dr = (dr == nil and prev_dr == nil) or (dr ~= nil and prev_dr ~= nil and math.abs(dr - prev_dr) < 1e-4)
		if math.abs(hs.max_hitpoints - new_max) < 1 and math.abs(prev_mult - want_mult) < 1e-4 and same_dr then
			if is_master and type(s_hs) == "table" and s_hs ~= hs and type(s_hs.max_hitpoints) == "number"
				and math.abs(s_hs.max_hitpoints - new_max) >= 1 then
				s_hs.max_hitpoints = new_max
				sync_hp_meta(s_hs, base, want_mult, new_max, dr, reset_to_one)
			end
			return
		end

		local old_max = hs.max_hitpoints
		hs.max_hitpoints = new_max
		if is_master then
			local cur_hp = hs.hitpoints_real or hs.hitpoints or base
			-- 倒地 / 死亡（负血）时只改上限，绝不拉血导致莫名复活
			if cur_hp > 0 then
				local ratio = old_max > 0 and clamp(cur_hp / old_max, 0.05, 1.0) or 1.0
				local new_hp = math.max(1, new_max * ratio)
				if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
					pcall(hcomp.set_protected, hcomp, hs, "hitpoints_real", new_hp)
				else
					hs.hitpoints_real = new_hp
				end
				hs.hitpoints = math.ceil(new_hp)
			end
			hs.dirty = true
		end

		sync_hp_meta(hs, base, want_mult, new_max, dr, reset_to_one)
		if is_master and type(s_hs) == "table" and s_hs ~= hs and type(s_hs.max_hitpoints) == "number" then
			s_hs.max_hitpoints = new_max
			sync_hp_meta(s_hs, base, want_mult, new_max, dr, reset_to_one)
		end
	end

	function B.scan_hp(state)
		if type(state) ~= "table" then return end
		local active = any_contrib_active("hp")
		if not active and next(B._hp_states) == nil then return end

		-- 潜兵：全部活着的潜兵中，仅改本机主端
		for _, u in ipairs(all_alive_avatars(state)) do
			local m_hs = get_health_master_state(state, u)
			if type(m_hs) == "table" then
				local want = active and B.hp_mult(state, u) or 1.0
				if math.abs(want - 1.0) > 1e-4 or m_hs._hb_bus_hp_mult ~= nil then
					B.apply_unit_hp(state, u, want)
				end
			end
		end

		-- 敌人：全量扫描（主端改上限+当前血，从端仅改上限，不限 is_server）
		local em = state.entity_manager
		if type(em) == "table" and type(em.get_slave_entities) == "function" then
			local ok_e, enemies = pcall(em.get_slave_entities, em, "enemy")
			if ok_e and type(enemies) == "table" then
				for eu in pairs(enemies) do
					if unit_alive(eu) then
						local m_hs = get_health_master_state(state, eu)
						local s_hs = get_health_slave_state(state, eu)
						local has_prev = (type(m_hs) == "table" and m_hs._hb_bus_hp_mult ~= nil)
							or (type(s_hs) == "table" and s_hs._hb_bus_hp_mult ~= nil)
						local want = active and B.hp_mult(state, eu) or 1.0
						if math.abs(want - 1.0) > 1e-4 or has_prev then
							B.apply_unit_hp(state, eu, want)
						end
					end
				end
			end
		end
	end

	function B.restore_hp_all(state)
		if type(state) == "table" then
			for _, u in ipairs(all_alive_avatars(state)) do
				local m_hs = get_health_master_state(state, u)
				if type(m_hs) == "table" and m_hs._hb_bus_hp_mult ~= nil then
					B.apply_unit_hp(state, u, 1.0)
				end
			end
			local em = state.entity_manager
			if type(em) == "table" and type(em.get_slave_entities) == "function" then
				local ok_e, enemies = pcall(em.get_slave_entities, em, "enemy")
				if ok_e and type(enemies) == "table" then
					for eu in pairs(enemies) do
						if unit_alive(eu) then
							local m_hs = get_health_master_state(state, eu)
							local s_hs = get_health_slave_state(state, eu)
							if (type(m_hs) == "table" and m_hs._hb_bus_hp_mult ~= nil)
								or (type(s_hs) == "table" and s_hs._hb_bus_hp_mult ~= nil) then
								B.apply_unit_hp(state, eu, 1.0)
							end
						end
					end
				end
			end
		end
		-- 兜底清理仍留在 _hp_states 里的状态表
		local em = type(state) == "table" and state.entity_manager or nil
		local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
		local to_clear = {}
		for hs in pairs(B._hp_states) do to_clear[#to_clear + 1] = hs end
		for _, hs in ipairs(to_clear) do
			if type(hs) == "table" and type(hs.max_hitpoints) == "number" then
				local base = hs._hb_bus_hp_base
				if type(base) == "number" and base > 0 then
					local old_max = hs.max_hitpoints
					hs.max_hitpoints = base
					if hs.hitpoints_real ~= nil then
						local cur_hp = hs.hitpoints_real
						if cur_hp > 0 then
							local ratio = old_max > 0 and clamp(cur_hp / old_max, 0.05, 1.0) or 1.0
							local new_hp = math.max(1, base * ratio)
							if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
								pcall(hcomp.set_protected, hcomp, hs, "hitpoints_real", new_hp)
							else
								hs.hitpoints_real = new_hp
							end
							hs.hitpoints = math.ceil(new_hp)
						end
						hs.dirty = true
					end
				end
				sync_hp_meta(hs, nil, nil, nil, nil, true)
			end
		end
		B._hp_states = setmetatable({}, { __mode = "k" })
	end

	-- ============================================================ 3.4 全队样本计数
	function B.samples(state)
		if type(state) ~= "table" then return 0, 0 end
		if B._frame > 0 and B._sample_cache_frame == B._frame and B._sample_cache_state == state then
			return B._sample_cache_picked, B._sample_cache_spawned
		end
		local spawned = 0
		if type(state.get_num_spawned_research_samples) == "function" then
			local ok_sp, n = pcall(state.get_num_spawned_research_samples, state)
			if ok_sp and type(n) == "number" and n > 0 then
				spawned = math.floor(n)
			end
		end
		if spawned <= 0 then
			B._sample_cache_frame = B._frame
			B._sample_cache_state = state
			B._sample_cache_picked = 0
			B._sample_cache_spawned = 0
			return 0, 0
		end
		local picked = 0
		local em = state.entity_manager
		if type(em) == "table" and type(em.get_slave_entities) == "function" then
			local has_any = true
			if type(em.has_entities) == "function" then
				local ok_h, h = pcall(em.has_entities, em, "research_sample_pickup")
				has_any = ok_h and h == true
			end
			if has_any then
				local ok_s, tbl = pcall(em.get_slave_entities, em, "research_sample_pickup")
				if ok_s and type(tbl) == "table" then
					local ea = rawget(_G, "EntityAux")
					for u, ctx in pairs(tbl) do
						local rs = (type(ctx) == "table" and type(ctx.state) == "table") and ctx.state
							or (type(ctx) == "table" and ctx.enabled ~= nil and ctx)
							or nil
						if not rs and type(ea) == "table" and type(ea.state) == "function" then
							local ok_r, st = pcall(ea.state, u, "research_sample_pickup")
							if ok_r and type(st) == "table" then rs = st end
						end
						if type(rs) == "table" and not rs.enabled then
							picked = picked + 1
						end
					end
				end
			end
		end
		picked = clamp(picked, 0, spawned)
		B._sample_cache_frame = B._frame
		B._sample_cache_state = state
		B._sample_cache_picked = picked
		B._sample_cache_spawned = spawned
		return picked, spawned
	end

	-- ============================================================ 3.5 局内 HUD 顶栏统一排布
	local function hud_provider_cmp(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return tostring(a.id) < tostring(b.id)
	end

	function B.hud_add(id, order, fn)
		if id == nil or type(fn) ~= "function" then return false end
		B._hud_providers[id] = {
			id = id,
			order = tonumber(order) or 500,
			fn = fn,
		}
		B._hud_dirty = true
		return true
	end

	function B.hud_remove(id)
		if id == nil then return false end
		B._hud_providers[id] = nil
		B._hud_dirty = true
		return true
	end

	local hud_lines_buf = {}

	local function draw_unified_hud(state, hd_gui, hdt)
		if not state or not hd_gui then return end
		local ordered = B._hud_ordered
		if B._hud_dirty then
			ordered = {}
			for _, p in pairs(B._hud_providers) do
				ordered[#ordered + 1] = p
			end
			table.sort(ordered, hud_provider_cmp)
			B._hud_ordered = ordered
			B._hud_dirty = false
		end
		local n_prov = #ordered
		if n_prov == 0 then return end
		local now = now_sec()
		local n_lines = 0
		for i = 1, n_prov do
			local p = ordered[i]
			local ok, res = pcall(p.fn, state, now)
			if not ok then
				log_limited("hud:" .. tostring(p.id), res)
			elseif type(res) == "table" then
				for j = 1, #res do
					local item = res[j]
					if type(item) == "table" and item[1] ~= nil then
						n_lines = n_lines + 1
						hud_lines_buf[n_lines] = item
					end
				end
			end
		end
		if n_lines == 0 then return end

		local prev_font = hd_gui.current_font
		hd_gui:move(Vector3.zero())
		hd_gui:set_ignore_position_scale(false)
		pcall(hd_gui.set_current_font, hd_gui, "body")
		local scale_user = hd_gui.ui_scale_user or 1
		-- Bitsquid 坐标系 y=0 在屏幕底部，放在左下角玩家 HUD 上方（160px 起向上排）
		for i = 1, n_lines do
			local item = hud_lines_buf[i]
			hud_lines_buf[i] = nil
			local y = (160 + (i - 1) * 24) / scale_user
			pcall(hd_gui.text, hd_gui, item[1], Vector3(26, y, 2), item[2])
		end
		if prev_font and hd_gui.current_font ~= prev_font then
			hd_gui.current_font = prev_font
		end
	end

	local function ensure_hud_registered(state)
		local hud = type(state) == "table" and state.hud or nil
		if type(hud) ~= "table" or type(hud.register_plugin) ~= "function" then
			return
		end
		if B._hud_ref == hud and B._hud_id ~= nil then
			return
		end
		if B._hud_id and B._hud_ref and type(B._hud_ref.unregister_plugin) == "function" then
			pcall(B._hud_ref.unregister_plugin, B._hud_ref, B._hud_id)
		end
		B._hud_id, B._hud_ref = nil, nil
		local ok_reg, hid = pcall(hud.register_plugin, hud, function(hd_gui, hdt)
			draw_unified_hud(state, hd_gui, hdt)
		end)
		if ok_reg and hid then
			B._hud_id = hid
			B._hud_ref = hud
		end
	end

	-- ============================================================ 3.6 周期计时器 / 预警
	function B.mission_time()
		return B._mission_elapsed or 0
	end

	function B.every(id, period, fn, opts)
		if id == nil or not is_finite_num(period) or period <= 0 or type(fn) ~= "function" then
			return false
		end
		opts = type(opts) == "table" and opts or {}
		local first = (is_finite_num(opts.first) and opts.first >= 0) and opts.first or period
		B._timers[id] = {
			id = id,
			period = period,
			fn = fn,
			first = first,
			host_only = opts.host_only == true,
			warn = (is_finite_num(opts.warn) and opts.warn > 0) and opts.warn or 0,
			warn_text = opts.warn_text,
			active_fn = type(opts.active_fn) == "function" and opts.active_fn or nil,
			elapsed = 0,
			next_at = first,
			count = 0,
		}
		return true
	end

	function B.cancel(id)
		if id == nil then return false end
		B._timers[id] = nil
		return true
	end

	function B.reset_timers()
		for _, t in pairs(B._timers) do
			t.elapsed = 0
			t.next_at = t.first
			t.count = 0
		end
	end

	local function timer_is_active(t)
		if not t.active_fn then return true end
		local ok, act = pcall(t.active_fn)
		if not ok then
			log_limited("timer:act:" .. tostring(t.id), act)
			return true
		end
		return act ~= false
	end

	local function step_timers(state, dt)
		if dt <= 0 or next(B._timers) == nil then return end
		local is_host_or_solo = (type(state) == "table" and state.is_server ~= false)
		for id, t in pairs(B._timers) do
			if timer_is_active(t) then
				t.elapsed = t.elapsed + dt
				local guard = 0
				while t.elapsed >= t.next_at - 1e-6 and guard < 8 do
					guard = guard + 1
					t.count = t.count + 1
					t.next_at = t.next_at + t.period
					if not t.host_only or is_host_or_solo then
						local ok, err = pcall(t.fn, state, t.count)
						if not ok then
							log_limited("timer:" .. tostring(id), err)
						end
					end
				end
			end
		end
	end

	-- 预警行固定 order = 900，排在所有状态行末尾
	B.hud_add("bus_timer_warn", 900, function(state, now)
		if next(B._timers) == nil then return nil end
		local ordered = {}
		for _, t in pairs(B._timers) do
			if t.warn > 0 and t.warn_text ~= nil and timer_is_active(t) then
				local rem = t.next_at - t.elapsed
				if rem > 0 and rem <= t.warn then
					ordered[#ordered + 1] = { t = t, rem = rem }
				end
			end
		end
		if #ordered == 0 then return nil end
		table.sort(ordered, function(a, b) return tostring(a.t.id) < tostring(b.t.id) end)
		local col_fn = rawget(_G, "Color")
		local col = type(col_fn) == "function" and col_fn(255, 255, 190, 80) or { 255, 255, 190, 80 }
		local lines = {}
		for _, item in ipairs(ordered) do
			local t = item.t
			local txt
			if type(t.warn_text) == "function" then
				local ok, s = pcall(t.warn_text, t.count + 1)
				if ok and type(s) == "string" and s ~= "" then
					txt = s
				elseif not ok then
					log_limited("timer:warn:" .. tostring(t.id), s)
				end
			elseif type(t.warn_text) == "string" and t.warn_text ~= "" then
				txt = t.warn_text
			end
			if txt then
				lines[#lines + 1] = { string.format("%s  %.1fs", txt, item.rem), col }
			end
		end
		return #lines > 0 and lines or nil
	end)

	-- ============================================================ 生命周期与幂等挂钩
	local function register_ordered_cb(map, order, id, fn)
		if id == nil then return false end
		if fn == nil then
			map[id] = nil
			return true
		end
		if type(fn) ~= "function" then return false end
		if map[id] == nil then
			local found = false
			for i = 1, #order do
				if order[i] == id then
					found = true
					break
				end
			end
			if not found then
				order[#order + 1] = id
			end
		end
		map[id] = fn
		return true
	end

	-- 批次 2：供外部模块（如 HellBoxControls）复用总线的每帧驱动与换局清理，避免重复包 WorldManager.update
	function B.on_tick(id, fn)
		return register_ordered_cb(B._tick_cbs, B._tick_order, id, fn)
	end

	function B.on_reset(id, fn)
		return register_ordered_cb(B._reset_cbs, B._reset_order, id, fn)
	end

	function B.reset_session(in_exit)
		B._mission_elapsed = 0
		B._hp_scan_acc = 0
		B._hp_states = setmetatable({}, { __mode = "k" })
		B._dmg_stack = {}
		B._sample_cache_frame = nil
		B._sample_cache_state = nil
		B._sample_cache_picked = 0
		B._sample_cache_spawned = 0
		B.reset_timers()
		if not in_exit and B._hud_id and B._hud_ref and type(B._hud_ref.unregister_plugin) == "function" then
			pcall(B._hud_ref.unregister_plugin, B._hud_ref, B._hud_id)
		end
		B._hud_id = nil
		B._hud_ref = nil
		for i = 1, #B._reset_order do
			local id = B._reset_order[i]
			local fn = B._reset_cbs[id]
			if type(fn) == "function" then
				local ok, err = pcall(fn, in_exit)
				if not ok then
					log_limited("on_reset:" .. tostring(id), err)
				end
			end
		end
	end

	function B.add_dmg_observer_gate(id, fn)
		if id == nil then return false end
		B._dmg_obs_gates[id] = type(fn) == "function" and fn or nil
		local list = {}
		for _, g in pairs(B._dmg_obs_gates) do
			list[#list + 1] = g
		end
		B._dmg_obs_list = list
		B._hc_cache_frame = -1
		return true
	end

	local function need_dmg_stack()
		if any_contrib_active("damage") then return true end
		local obs = B._dmg_obs_list
		for i = 1, #obs do
			if obs[i]() == true then return true end
		end
		return false
	end

	local dmg_pool = {}

	local function finish_dmg_entry(stack, depth, slot, ok, ...)
		slot.victim = nil
		slot.data = nil
		slot.comp = nil
		slot.state = nil
		stack[depth] = nil
		if not ok then
			error((...), 0)
		end
		return ...
	end

	-- ============================================================ 3.7 HealthComponent.command_master 单层分发总线
	-- 把散落在 10+ 个模块的 HealthComponent.command_master 叠层合并为单层定参分发：
	--   - 按 cmd 分桶：未监听命令 O(1) 直通原函数；
	--   - 监听器提供 active() 快速门控：未启用时零分配、零 pcall 跳过；
	--   - order 大的在外层（pre 先跑、post 后跑），与原加载洋葱顺序一致；
	--   - 伤害栈（原 wrap_dmg_entry）紧贴 orig 最内层，外层对 data 的修改可被伤害总线正确看到；
	--   - 深度池 hc_frames[depth] 支持任意重入且零堆表分配。
	B._hc_listeners = B._hc_listeners or {}
	B._hc_buckets = B._hc_buckets or {}
	B._hc_active_buckets = B._hc_active_buckets or {}
	B._hc_cache_frame = -1
	B._hc_need_dmg = false
	local HC_ALL_CMDS = { "do_damage", "request_do_damage", "set_hitpoints", "do_heal", "damage" }
	local hc_frames = {}
	local hc_depth = 0

	local function hc_listener_cmp(a, b)
		if a.order ~= b.order then return a.order > b.order end
		return tostring(a.id) < tostring(b.id)
	end

	local function rebuild_hc_buckets()
		local buckets = {}
		local all = {}
		for _, item in pairs(B._hc_listeners) do
			all[#all + 1] = item
		end
		table.sort(all, hc_listener_cmp)
		for i = 1, #all do
			local item = all[i]
			local cmds = item.cmds
			if type(cmds) == "table" then
				for cmd, on in pairs(cmds) do
					if on then
						local b = buckets[cmd]
						if not b then
							b = {}
							buckets[cmd] = b
						end
						b[#b + 1] = item
					end
				end
			else
				for j = 1, #HC_ALL_CMDS do
					local cmd = HC_ALL_CMDS[j]
					local b = buckets[cmd]
					if not b then
						b = {}
						buckets[cmd] = b
					end
					b[#b + 1] = item
				end
			end
		end
		B._hc_buckets = buckets
		B._hc_cache_frame = -1
	end

	local function refresh_hc_frame_cache(fn)
		local ab = B._hc_active_buckets
		for cmd, list in pairs(B._hc_buckets) do
			local dst = ab[cmd]
			if not dst then
				dst = { n = 0 }
				ab[cmd] = dst
			end
			local cnt = 0
			for i = 1, #list do
				local item = list[i]
				local afn = item.active
				if not afn or afn() then
					cnt = cnt + 1
					dst[cnt] = item
				end
			end
			for i = cnt + 1, dst.n do
				dst[i] = nil
			end
			dst.n = cnt
		end
		B._hc_need_dmg = need_dmg_stack()
		B._hc_cache_frame = fn
	end

	function B.ensure_health_cmd_hook(hc)
		hc = hc or rawget(_G, "HealthComponent")
		if type(hc) ~= "table" or type(hc.command_master) ~= "function" then return false end
		if rawget(hc, "_hb_bus_hc_cm") and hc.command_master == B._hc_cm_wrapped then
			return true
		end
		local orig = hc.command_master
		if orig == B._hc_cm_wrapped then
			hc._hb_bus_hc_cm = true
			return true
		end
		local wrapped = function(self, unit, ctx, cmd, data, a6)
			local fn = B._frame or 0
			local list, n, want_dmg, pre_filtered
			if fn > 0 then
				if B._hc_cache_frame ~= fn then
					refresh_hc_frame_cache(fn)
				end
				list = B._hc_active_buckets[cmd]
				n = list and list.n or 0
				want_dmg = (cmd == "do_damage" and B._hc_need_dmg and type(data) == "table")
				pre_filtered = true
			else
				list = B._hc_buckets[cmd]
				n = list and #list or 0
				want_dmg = (cmd == "do_damage" and type(data) == "table" and need_dmg_stack())
				pre_filtered = false
			end
			if n == 0 and not want_dmg then
				return orig(self, unit, ctx, cmd, data, a6)
			end

			hc_depth = hc_depth + 1
			local depth = hc_depth
			local frame = hc_frames[depth]
			if not frame then
				frame = { pl = {}, pt = {} }
				hc_frames[depth] = frame
			end
			local pl = frame.pl
			local pt = frame.pt
			local n_post = 0
			local aborted = false

			for i = 1, n do
				local item = list[i]
				local afn = (not pre_filtered) and item.active or nil
				if not afn or afn() then
					local pre = item.pre
					if pre then
						local act, new_data, token = pre(self, unit, ctx, cmd, data, a6, orig)
						if act == "abort" then
							aborted = true
							break
						elseif act == "data" then
							data = new_data
						end
						if token ~= nil and item.post then
							n_post = n_post + 1
							pl[n_post] = item
							pt[n_post] = token
						end
					elseif item.post then
						n_post = n_post + 1
						pl[n_post] = item
						pt[n_post] = true
					end
				end
			end

			if aborted then
				for i = n_post, 1, -1 do
					local item = pl[i]
					local tok = pt[i]
					pl[i] = nil
					pt[i] = nil
					if item.need_finally then
						pcall(item.post, self, unit, ctx, cmd, data, a6, orig, tok, false)
					end
				end
				hc_depth = depth - 1
				return
			end

			if want_dmg and type(data) ~= "table" then
				want_dmg = false
			end
			if n_post == 0 and not want_dmg then
				hc_depth = depth - 1
				return orig(self, unit, ctx, cmd, data, a6)
			end

			local dmg_stack, dmg_d, dmg_slot
			if want_dmg then
				dmg_stack = B._dmg_stack
				dmg_d = #dmg_stack + 1
				dmg_slot = dmg_pool[dmg_d]
				if not dmg_slot then
					dmg_slot = {}
					dmg_pool[dmg_d] = dmg_slot
				end
				dmg_slot.victim = unit
				dmg_slot.data = data
				dmg_slot.comp = "health"
				dmg_slot.state = current_game_state()
				dmg_stack[dmg_d] = dmg_slot
			end

			local ok, r1, r2, r3 = pcall(orig, self, unit, ctx, cmd, data, a6)

			if want_dmg then
				dmg_slot.victim = nil
				dmg_slot.data = nil
				dmg_slot.comp = nil
				dmg_slot.state = nil
				dmg_stack[dmg_d] = nil
			end

			for i = n_post, 1, -1 do
				local item = pl[i]
				local tok = pt[i]
				pl[i] = nil
				pt[i] = nil
				if ok or item.need_finally then
					item.post(self, unit, ctx, cmd, data, a6, orig, tok, ok)
				end
			end

			hc_depth = depth - 1
			if not ok then
				error(r1, 0)
			end
			return r1, r2, r3
		end
		B._hc_cm_wrapped = wrapped
		hc.command_master = wrapped
		hc._hb_bus_hc_cm = true
		bus_log("装上了：HealthComponent.command_master (unified bus)", "INFO")
		return true
	end

	function B.on_health_cmd(id, spec, hc)
		if id == nil then return false end
		if spec == nil then
			B._hc_listeners[id] = nil
			rebuild_hc_buckets()
			return true
		end
		if type(spec) ~= "table" then return false end
		B._hc_listeners[id] = {
			id = id,
			order = tonumber(spec.order) or 300,
			cmds = spec.cmds,
			active = type(spec.active) == "function" and spec.active or nil,
			pre = type(spec.pre) == "function" and spec.pre or nil,
			post = type(spec.post) == "function" and spec.post or nil,
			need_finally = spec.need_finally == true,
		}
		rebuild_hc_buckets()
		B.ensure_health_cmd_hook(hc)
		return true
	end

	local function wrap_dmg_entry(cls, method, mark, comp_name, label)
		if type(cls) ~= "table" or type(cls[method]) ~= "function" then return false end
		if rawget(cls, mark) then return true end
		local orig = cls[method]
		-- 原版 Health/ShieldComponent.command_master / filter_slave_command / command_slave 都是定 5 参（多留一个占位）
		cls[method] = function(self, unit, ctx, cmd, data, a6)
			if cmd ~= "do_damage" or type(data) ~= "table" or not need_dmg_stack() then
				return orig(self, unit, ctx, cmd, data, a6)
			end
			local stack = B._dmg_stack
			local depth = #stack + 1
			local slot = dmg_pool[depth]
			if not slot then
				slot = {}
				dmg_pool[depth] = slot
			end
			slot.victim = unit
			slot.data = data
			slot.comp = comp_name
			slot.state = current_game_state()
			stack[depth] = slot
			return finish_dmg_entry(stack, depth, slot, pcall(orig, self, unit, ctx, cmd, data, a6))
		end
		cls[mark] = true
		bus_log("装上了：" .. label, "INFO")
		return true
	end

	local active_qcm_orig = nil
	local active_qcm_st = nil
	local function bus_speed_qcm(s, u, comp, cmd, val, ...)
		if comp == "mover" and cmd == "move_speed" and type(val) == "number" and val > 0 then
			local mult = B.speed_mult(active_qcm_st, u)
			if math.abs(mult - 1.0) > 1e-4 then
				val = val * mult
			end
		end
		local orig = active_qcm_orig
		if type(orig) == "function" and orig ~= bus_speed_qcm then
			return orig(s, u, comp, cmd, val, ...)
		end
	end
	local function finish_speed_um(self, own_qcm, prev_orig, prev_st, ok, ...)
		self.queue_command_master = own_qcm
		active_qcm_orig = prev_orig
		active_qcm_st = prev_st
		if not ok then error((...), 0) end
		return ...
	end
	local function finish_anim_pcall(ms, orig_spd, ok, ...)
		ms.move_speed = orig_spd
		if not ok then error((...), 0) end
		return ...
	end

	function B.install_hooks()
		-- 1) CharacterComponent：移速当帧拦截 + 动画上限防滑步
		local cc = rawget(_G, "CharacterComponent")
		if type(cc) == "table" then
			if type(cc.update_masters) == "function" and not rawget(cc, "_hb_bus_speed") then
				local orig_um = cc.update_masters
				-- 原版 CharacterComponent.update_masters(self, entities, dt) 定 3 参（多留一个占位）
				cc.update_masters = function(self, entities, dt, a1)
					if type(entities) == "table" and type(self.queue_command_master) == "function"
						and self.queue_command_master ~= bus_speed_qcm and any_contrib_active("speed") then
						local prev_orig = active_qcm_orig
						local prev_st = active_qcm_st
						local own_qcm = rawget(self, "queue_command_master")
						active_qcm_orig = self.queue_command_master
						active_qcm_st = current_game_state()
						self.queue_command_master = bus_speed_qcm
						return finish_speed_um(self, own_qcm, prev_orig, prev_st, pcall(orig_um, self, entities, dt, a1))
					end
					return orig_um(self, entities, dt, a1)
				end
				cc._hb_bus_speed = true
				bus_log("装上了：CharacterComponent.update_masters (speed)", "INFO")
			end
			if type(cc.handle_animation_updates) == "function" and not rawget(cc, "_hb_bus_anim") then
				local orig_anim = cc.handle_animation_updates
				-- 原版 CharacterComponent.handle_animation_updates(self, unit, ctx, dt) 定 4 参（每个潜兵每帧一次）
				cc.handle_animation_updates = function(self, unit, ctx, dt, a5)
					local ms = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.mover_state or nil
					if type(ms) == "table" and type(ms.move_speed) == "number" then
						local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
						local sprint_raw = nil
						if type(ci) == "table" then
							local ctl = rawget(_G, "HellBoxControls")
							if type(ctl) == "table" and type(ctl.orig_value) == "function" then
								sprint_raw = ctl.orig_value(ci, "move_speed_sprint_max")
							else
								sprint_raw = ci.move_speed_sprint_max
							end
						end
						local sprint_max = (type(sprint_raw) == "number" and sprint_raw > 0) and sprint_raw or 7.0
						if ms.move_speed > sprint_max then
							local orig_spd = ms.move_speed
							ms.move_speed = sprint_max
							return finish_anim_pcall(ms, orig_spd, pcall(orig_anim, self, unit, ctx, dt, a5))
						end
					end
					return orig_anim(self, unit, ctx, dt, a5)
				end
				cc._hb_bus_anim = true
				bus_log("装上了：CharacterComponent.handle_animation_updates (anim_clamp)", "INFO")
			end
		end

		-- 2) HealthComponent：单层分发总线 + 预测/从端伤害栈 + calculate_damage 护甲后乘算与致死重算
		local hc = rawget(_G, "HealthComponent")
		if type(hc) == "table" then
			B.ensure_health_cmd_hook(hc)
			wrap_dmg_entry(hc, "filter_slave_command", "_hb_bus_hc_fsc", "health", "HealthComponent.filter_slave_command")
			wrap_dmg_entry(hc, "command_slave", "_hb_bus_hc_cs", "health", "HealthComponent.command_slave")
			if type(hc.calculate_damage) == "function" and not rawget(hc, "_hb_bus_calc") then
				local orig_calc = hc.calculate_damage
				-- 原版 HealthComponent.calculate_damage 定 9 参（health_component.lua:49）
				hc.calculate_damage = function(unit, a2, a3, a4, a5, a6, a7, a8, a9)
					local dmg, hit_zone, is_lethal = orig_calc(unit, a2, a3, a4, a5, a6, a7, a8, a9)
					local stack = B._dmg_stack
					local top = stack[#stack]
					if top and top.comp == "health" and top.victim == unit and type(dmg) == "number" and dmg > 0 then
						local mult = B.damage_mult(top.state, unit, top.data, "health")
						if math.abs(mult - 1.0) > 1e-6 then
							dmg = dmg * mult
							-- 和原版 calculate_damage 一样用 EntityAux.state 取状态表（取不到再退回主 / 从表）
							local hs = aux_state(unit, "health") or get_health_slave_state(top.state, unit) or get_health_master_state(top.state, unit)
							if type(hs) == "table" and type(hs.hitpoints) == "number" then
								local cons = type(hs.constitution) == "number" and hs.constitution or 0
								is_lethal = (hs.hitpoints - dmg <= cons)
							end
						end
					end
					return dmg, hit_zone, is_lethal
				end
				hc._hb_bus_calc = true
				bus_log("装上了：HealthComponent.calculate_damage", "INFO")
			end
		end

		-- 3) ShieldComponent：主/预测端伤害栈 + calculate_damage 护甲后乘算与破盾重算
		local sc = rawget(_G, "ShieldComponent")
		if type(sc) == "table" then
			wrap_dmg_entry(sc, "command_master", "_hb_bus_sc_cm", "shield", "ShieldComponent.command_master")
			wrap_dmg_entry(sc, "filter_slave_command", "_hb_bus_sc_fsc", "shield", "ShieldComponent.filter_slave_command")
			if type(sc.calculate_damage) == "function" and not rawget(sc, "_hb_bus_calc") then
				local orig_calc = sc.calculate_damage
				-- 原版 ShieldComponent.calculate_damage 定 7 参（shield_component.lua:14）
				sc.calculate_damage = function(unit, a2, a3, a4, a5, a6, a7)
					local dmg, broken, r3, r4 = orig_calc(unit, a2, a3, a4, a5, a6, a7)
					local stack = B._dmg_stack
					local top = stack[#stack]
					if top and top.comp == "shield" and top.victim == unit and type(dmg) == "number" and dmg > 0 then
						local mult = B.damage_mult(top.state, unit, top.data, "shield")
						if math.abs(mult - 1.0) > 1e-6 then
							dmg = dmg * mult
							local ss = aux_state(unit, "shield") or get_shield_state(top.state, unit)
							if type(ss) == "table" and type(ss.shieldpoints) == "number" then
								broken = (ss.shieldpoints - dmg <= 0)
							end
						end
					end
					return dmg, broken, r3, r4
				end
				sc._hb_bus_calc = true
				bus_log("装上了：ShieldComponent.calculate_damage", "INFO")
			end
		end

		-- 4) StateGame.on_exit：退图立即清总线缓存
		local sg = rawget(_G, "StateGame")
		if type(sg) == "table" and type(sg.on_exit) == "function" and not rawget(sg, "_hb_bus_sg") then
			local orig_exit = sg.on_exit
			sg.on_exit = function(self, ...)
				pcall(B.reset_session, true)
				B._session_gl = nil
				return orig_exit(self, ...)
			end
			sg._hb_bus_sg = true
			bus_log("装上了：StateGame.on_exit", "INFO")
		end

		-- 5) WorldManager.update：每帧驱动总线 tick（类表或函数被替换且自身不在调用链内时自动重包）
		local wm = rawget(_G, "WorldManager")
		if type(wm) == "table" and type(wm.update) == "function" then
			local need_wrap = (wm ~= B._wm_table)
				or (not rawget(wm, "_hb_bus_wm"))
				or (wm.update ~= B._wm_wrapped and not B._in_wm_wrapped)
			if need_wrap then
				local orig_up = wm.update
				B._wm_table = wm
				B._wm_wrapped = function(self, dt, a1, a2)
					B._in_wm_wrapped = true
					pcall(B.tick, dt)
					B._in_wm_wrapped = false
					return orig_up(self, dt, a1, a2)
				end
				wm.update = B._wm_wrapped
				wm._hb_bus_wm = true
				bus_log("装上了：WorldManager.update", "INFO")
			end
		end
	end

	function B.tick(dt)
		B._frame = (B._frame or 0) + 1
		local real_dt = (type(_G.ENGINE_DT) == "number" and _G.ENGINE_DT > 0) and _G.ENGINE_DT
			or ((type(dt) == "number" and dt > 0) and dt or 0)
		local cc = rawget(_G, "CharacterComponent")
		local hc = rawget(_G, "HealthComponent")
		local sc = rawget(_G, "ShieldComponent")
		local sg = rawget(_G, "StateGame")
		local wm = rawget(_G, "WorldManager")
		if cc ~= B._cc_ref or hc ~= B._hc_ref or sc ~= B._sc_ref or sg ~= B._sg_ref or wm ~= B._wm_table then
			pcall(B.install_hooks)
			B._cc_ref = cc
			B._hc_ref = hc
			B._sc_ref = sc
			B._sg_ref = sg
		end
		local state = current_game_state()
		if not state then
			if B._session_gl ~= nil then
				B._session_gl = nil
				B.reset_session(true)
			end
			return
		end
		local gl = state.generated_level
		if gl ~= B._session_gl then
			B._session_gl = gl
			B.reset_session(false)
			pcall(B.install_hooks)
		end
		B._mission_elapsed = (B._mission_elapsed or 0) + real_dt

		if B._hud_id == nil or B._hud_ref ~= state.hud then
			pcall(ensure_hud_registered, state)
		end
		if next(B._timers) ~= nil then
			pcall(step_timers, state, real_dt)
		end

		B._hp_scan_acc = (B._hp_scan_acc or 0) + real_dt
		if B._hp_scan_acc >= 1.0 then
			B._hp_scan_acc = B._hp_scan_acc - 1.0
			pcall(B.scan_hp, state)
		end

		for i = 1, #B._tick_order do
			local id = B._tick_order[i]
			local fn = B._tick_cbs[id]
			if type(fn) == "function" then
				local ok, err = pcall(fn, state, real_dt)
				if not ok then
					log_limited("on_tick:" .. tostring(id), err)
				end
			end
		end
	end

	pcall(B.install_hooks)
end
