-- HellBox 控件游戏侧底座与 K01～K03（hellbox_controls.lua，2026-12-04 批次 2）
-- 公共工具（参数读取 / 临时覆写嵌套栈 / update_masters 总包装）+ K01（护甲 / 龟壳 / 转向）+ K02（回血 / 天生盾 / 过量转盾 / 破盾溢出）+ K03（狂暴 / 重伤倒地 / 负伤 / 位移保险丝 / 挨打闪现 / 易燃）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	if type(bus) == "table" and type(bus.on_tick) == "function" then
		local C = HellBoxControls or {}
		HellBoxControls = C

	C.version = 1
	C._orig_stack = C._orig_stack or {}
	C._nil_sentinel = C._nil_sentinel or {}
	C._ci_override_cbs = C._ci_override_cbs or {}
	C._ci_override_order = C._ci_override_order or {}
	C._cc_post_cbs = C._cc_post_cbs or {}
	C._cc_post_order = C._cc_post_order or {}
	C._err_counts = C._err_counts or {}
	C._scan_acc = C._scan_acc or 0
	C._last_k01_armor = C._last_k01_armor or nil
	C._last_k01_shell_angle = C._last_k01_shell_angle or nil
	C._sc_bleed_stack = C._sc_bleed_stack or {}
	C._blink_cd = C._blink_cd or {}
	C._dodge_seq = C._dodge_seq or {}
	C._recent_explosions = C._recent_explosions or {}

	-- K01 护甲档位表（原版潜兵 0/35，重甲天赋 15/100）
	C.ARMOR_PRESETS = {
		none = { min = 0, max = 0 },
		light = { min = 5, max = 60 },
		heavy = { min = 15, max = 100 },
		shell = { min = 0, max = 0 },
	}

	-- K02 E007 静止回血排除状态（开火 / 近战 / 搓招 / 投掷 / 鱼跃 / 跳包 / 倒地 / 坐车 / 死亡 / 奔跑移动）
	C.STILL_FORBIDDEN_STATES = {
		CharacterStateFire = true,
		CharacterStateAimFire = true,
		CharacterStateWalkFire = true,
		CharacterStateAimWalkFire = true,
		CharacterStateMelee = true,
		CharacterStateStratagems = true,
		CharacterStateStratagemsThrow = true,
		CharacterStateThrow = true,
		CharacterStateDodge = true,
		CharacterStateJump = true,
		CharacterStateKnockedDown = true,
		CharacterStateTeleport = true,
		CharacterStateSeated = true,
		CharacterStateExtract = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
		CharacterStateDead = true,
		CharacterStateSprint = true,
		CharacterStateWalk = true,
		CharacterStateAimWalk = true,
	}

	-- K03 E012 重伤倒地排除状态（坐车必排除防卡座位，另排倒地/死亡/鱼跃/趴地/跳包/搬运/交互/撤离/传送）
	C.KNOCKDOWN_FORBIDDEN_STATES = {
		CharacterStateSeated = true,
		CharacterStateDead = true,
		CharacterStateKnockedDown = true,
		CharacterStateTeleport = true,
		CharacterStateDodge = true,
		CharacterStateCrawl = true,
		CharacterStateJump = true,
		CharacterStateCarry = true,
		CharacterStateInteract = true,
		CharacterStateInteractObjective = true,
		CharacterStateDialogue = true,
		CharacterStateExtract = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
	}

	-- K03 E015 挨打乱闪现排除状态（坐车/倒地/死亡/搬运/撤离登机/交互/传送/跳包不闪）
	C.BLINK_FORBIDDEN_STATES = {
		CharacterStateSeated = true,
		CharacterStateDead = true,
		CharacterStateCarry = true,
		CharacterStateExtract = true,
		CharacterStateInteract = true,
		CharacterStateInteractObjective = true,
		CharacterStateDialogue = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
		CharacterStateTeleport = true,
		CharacterStateJump = true,
	}

	-- K03 E016 爆炸来源组件名（全部在 lua__components__*.lua 原文核实）
	C.EXPLOSIVE_COMPS = {
		"explosive",
		"mine",
		"airstrike",
		"homing",
		"minedrop",
		"napalmstrike",
		"artillery",
		"hellbomb",
		"targeted_strike",
	}

	-- ============================================================ 公共工具
	C.log = function(msg, level)
		local fn = rawget(_G, "HellBoxLog")
		if type(fn) == "function" then
			pcall(fn, "ctl", tostring(msg), level or "INFO")
		end
	end

	C.log_limited = function(tag, msg, level)
		local n = (C._err_counts[tag] or 0) + 1
		C._err_counts[tag] = n
		if n <= 3 then
			C.log(string.format("[%s] #%d: %s", tostring(tag), n, tostring(msg)), level or "ERROR")
		end
	end

	C.clamp = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end

	C.is_finite = function(v)
		return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
	end

	C.now_sec = function()
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local t = app.time_since_launch()
			if type(t) == "number" then return t end
		end
		return os.clock()
	end

	C.p = function(key, default)
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" then
			local fn = cm.param
			if type(fn) == "function" then
				local v = fn(key, default)
				if v ~= nil then
					return v
				end
			end
		end
		return default
	end

	C.on = function(key, default)
		return C.p(key, default == true) == true
	end

	C.num = function(key, default, lo, hi)
		local raw = tonumber(C.p(key, default))
		if not C.is_finite(raw) then
			raw = default
		end
		if lo ~= nil and raw < lo then raw = lo end
		if hi ~= nil and raw > hi then raw = hi end
		return raw
	end

	C.unit_alive = function(u)
		if not u then return false end
		if type(u) == "table" and (rawget(u, "entity_manager") ~= nil or rawget(u, "world_proxy") ~= nil or rawget(u, "generated_level") ~= nil) then
			return false
		end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.alive) ~= "function" then return true end
		if type(u) == "userdata" then
			return U.alive(u) == true
		end
		local ok, res = pcall(U.alive, u)
		return ok and res == true
	end

	C.is_player = function(u)
		if not u then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return false end
		if type(u) == "userdata" then
			return ea.has_component(u, "character") == true
		end
		local ok, res = pcall(ea.has_component, u, "character")
		return ok and res == true
	end

	C.is_enemy = function(u)
		if not u then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return false end
		if type(u) == "userdata" then
			return ea.has_component(u, "enemy") == true
		end
		local ok, res = pcall(ea.has_component, u, "enemy")
		return ok and res == true
	end

	C.current_game_state = function()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if type(sm) ~= "table" or type(sm.get_current_state_name) ~= "function" or sm:get_current_state_name() ~= "game" then
			return nil
		end
		return type(sm.get_current_state) == "function" and sm:get_current_state() or nil
	end

	local function _ctl_go_avatar(go)
		return go and go:exists() and go:get("avatar_unit") or nil
	end

	C.all_alive_avatars = function(state)
		local out = {}
		if type(state) ~= "table" then return out end
		for _, p in ipairs(state.players or {}) do
			local go = p.player_go
			if go then
				local ok, av = pcall(_ctl_go_avatar, go)
				if ok and av and C.unit_alive(av) then
					out[#out + 1] = av
				end
			end
		end
		return out
	end

	C.health_master_state = function(state, u)
		if not u then return nil end
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local hgrp = type(groups) == "table" and groups.health or nil
			if type(hgrp) == "table" and type(hgrp.master) == "table" then
				local ctx = hgrp.master[u]
				if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
			end
			if type(em.get_master_entities) == "function" then
				local ok_m, masters = pcall(em.get_master_entities, em, "health")
				if ok_m and type(masters) == "table" then
					local ctx = masters[u]
					if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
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

	C.health_slave_state = function(state, u)
		return C.comp_slave_state(state, "health", u)
	end

	C.comp_master_state = function(state, comp, u)
		if not u or not comp then return nil end
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local grp = type(groups) == "table" and groups[comp] or nil
			if type(grp) == "table" and type(grp.master) == "table" then
				local ctx = grp.master[u]
				if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
			end
			if type(em.get_master_entities) == "function" then
				local ok_m, masters = pcall(em.get_master_entities, em, comp)
				if ok_m and type(masters) == "table" then
					local ctx = masters[u]
					if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
				end
			end
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state_master) == "function" then
			if type(ea.has_component_master) == "function" then
				local ok_h, has = pcall(ea.has_component_master, u, comp)
				if not (ok_h and has) then return nil end
			end
			local ok_s, st = pcall(ea.state_master, u, comp)
			if ok_s and type(st) == "table" then return st end
		end
		return nil
	end

	C.comp_slave_state = function(state, comp, u)
		if not u or not comp then return nil end
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" then
			local groups = em.component_name_to_contexts
			local grp = type(groups) == "table" and groups[comp] or nil
			if type(grp) == "table" and type(grp.slave) == "table" then
				local ctx = grp.slave[u]
				if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
			end
			if type(em.get_slave_entities) == "function" then
				local ok_s, slaves = pcall(em.get_slave_entities, em, comp)
				if ok_s and type(slaves) == "table" then
					local ctx = slaves[u]
					if type(ctx) == "table" and type(ctx.state) == "table" then return ctx.state end
				end
			end
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.state) == "function" then
			local ok_s, st = pcall(ea.state, u, comp)
			if ok_s and type(st) == "table" then return st end
		end
		return nil
	end

	C.state_name = function(st)
		return type(st) == "table" and type(st.name) == "string" and st.name or nil
	end

	C.is_downed_state_name = function(sname)
		return type(sname) == "string" and string.sub(sname, 1, 20) == "CharacterStateDowned"
	end

	C.get_hp_numbers = function(state, u)
		if not u then return nil, nil, false, false end
		local m_hs = C.health_master_state(state, u)
		local s_hs = C.health_slave_state(state, u)
		local hs = m_hs or s_hs
		if type(hs) ~= "table" then return nil, nil, false, false end
		local hp = tonumber(m_hs and m_hs.hitpoints_real) or tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints)
		local max_hp = tonumber(hs.max_hitpoints) or tonumber(s_hs and s_hs.max_hitpoints) or 100
		if max_hp <= 0 then max_hp = 1 end
		local cons = tonumber(hs.constitution) or (s_hs and tonumber(s_hs.constitution)) or 0
		local dead = (type(s_hs) == "table" and s_hs.is_dead == true)
			or (type(m_hs) == "table" and m_hs.is_dead == true)
			or (hp ~= nil and hp <= cons)
		local downed = (not dead) and (
			(type(s_hs) == "table" and s_hs.is_downed == true)
			or (type(m_hs) == "table" and m_hs.is_downed == true)
			or (hp ~= nil and hp <= 0)
		)
		return hp, max_hp, dead, downed
	end

	C.is_unit_dead = function(state, u)
		local _, _, dead = C.get_hp_numbers(state, u)
		return dead == true
	end

	C.is_unit_downed = function(state, u)
		local _, _, _, downed = C.get_hp_numbers(state, u)
		return downed == true
	end

	C.is_unit_seated = function(state, u)
		local m_cs = C.comp_master_state(state, "character", u)
		local s_cs = C.comp_slave_state(state, "character", u)
		if type(m_cs) == "table" then
			if m_cs.is_seated == true or m_cs.current_seat_unit ~= nil then return true end
			local st_seated = rawget(_G, "CharacterStateSeated")
			if (st_seated ~= nil and m_cs.current_state == st_seated) or C.state_name(m_cs.current_state) == "CharacterStateSeated" then
				return true
			end
		end
		if type(s_cs) == "table" then
			if s_cs.is_seated == true or s_cs.current_seat_unit ~= nil then return true end
		end
		return false
	end

	C.get_unit_perk = function(state, u)
		if not u then return nil end
		local bl = rawget(_G, "BetterLoadout")
		if type(bl) == "table" and type(bl.get_unit_perk) == "function" then
			local ok_b, pk = pcall(bl.get_unit_perk, u, state)
			if ok_b and type(pk) == "string" and pk ~= "" then
				return pk
			end
		end
		local inv = C.comp_master_state(state, "inventory", u) or C.comp_slave_state(state, "inventory", u)
		local pi = type(inv) == "table" and inv.perk or nil
		if type(pi) == "string" and pi ~= "" then
			return pi
		end
		if type(pi) == "number" and pi > 0 then
			local ls = rawget(_G, "LoadoutSettings")
			local pdef = type(ls) == "table" and type(ls.perks) == "table" and ls.perks[pi] or nil
			if type(pdef) == "table" and type(pdef.name) == "string" and pdef.name ~= "" then
				return pdef.name
			end
		end
		return nil
	end

	C.get_sh20_info = function(state, u)
		local inv = C.comp_master_state(state, "inventory", u) or C.comp_slave_state(state, "inventory", u)
		local bp = type(inv) == "table" and inv.backpack or nil
		if not bp or not C.unit_alive(bp) then return nil end
		local upg = 0
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
			local ok_u, has_u = pcall(ea.has_component, bp, "upgradeable")
			if ok_u and has_u then
				local ok_st, ust = pcall(ea.state, bp, "upgradeable")
				if ok_st and type(ust) == "table" and type(ust.upgrade_value) == "number" then
					upg = ust.upgrade_value
				end
			end
		end
		local s = nil
		local ls = rawget(_G, "LoadoutSettings")
		if type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
			local ok_s, res = pcall(ls.get_upgraded_settings, bp, upg)
			if ok_s and type(res) == "table" then s = res end
		end
		if not s then
			local lsm = rawget(_G, "LuaSettingsManager")
			if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
				local ok_s, res = pcall(lsm.get_settings_by_unit, lsm, bp)
				if ok_s and type(res) == "table" then s = res end
			end
		end
		local bi = type(s) == "table" and s.backpack_info or nil
		local csi = type(bi) == "table" and bi.character_shield_info or nil
		return type(csi) == "table" and csi or nil
	end

	C.get_physics_world = function(state)
		if type(state) ~= "table" then return nil end
		local wp = state.world_proxy
		if type(wp) == "table" then
			if type(wp.get_physics_world) == "function" then
				local ok, pw = pcall(wp.get_physics_world, wp)
				if ok and pw then return pw end
			end
			if type(wp.get_world) == "function" then
				local ok_w, w = pcall(wp.get_world, wp)
				local W = rawget(_G, "World")
				if ok_w and w and type(W) == "table" and type(W.physics_world) == "function" then
					local ok_p, pw = pcall(W.physics_world, w)
					if ok_p and pw then return pw end
				end
			end
		end
		if state.physics_world then return state.physics_world end
		local W = rawget(_G, "World")
		if state.world and type(W) == "table" and type(W.physics_world) == "function" then
			local ok_p, pw = pcall(W.physics_world, state.world)
			if ok_p and pw then return pw end
		end
		return nil
	end

	-- ============================================================ 共享设置表临时覆写（支持多层嵌套与抛错必还原）
	C.orig_value = function(tbl, key)
		if type(tbl) ~= "table" then return nil end
		local rec_t = C._orig_stack[tbl]
		local rec = type(rec_t) == "table" and rec_t[key] or nil
		if rec then
			if rec.orig == C._nil_sentinel then return nil end
			return rec.orig
		end
		return tbl[key]
	end

	C._finish_multi_overrides = function(applied, ok, ...)
		local NIL = C._nil_sentinel
		-- 逆序逐项还原，确保同表嵌套覆写退出后严格回到真原值
		for i = #applied, 1, -1 do
			local a = applied[i]
			local tbl, k = a.tbl, a.key
			if a.prev == NIL then
				tbl[k] = nil
			else
				tbl[k] = a.prev
			end
			local rec_t = C._orig_stack[tbl]
			local rec = type(rec_t) == "table" and rec_t[k] or nil
			if rec then
				rec.depth = rec.depth - 1
				if rec.depth <= 0 then
					rec_t[k] = nil
					if next(rec_t) == nil then
						C._orig_stack[tbl] = nil
					end
				end
			end
		end
		if not ok then
			error((...), 0)
		end
		return ...
	end

	C.with_multi_overrides = function(items, fn, ...)
		if type(items) ~= "table" or #items == 0 then
			return fn(...)
		end
		local NIL = C._nil_sentinel
		local applied = {}
		for i = 1, #items do
			local it = items[i]
			local tbl = type(it) == "table" and it.tbl or nil
			local ov = type(it) == "table" and it.overrides or nil
			if type(tbl) == "table" and type(ov) == "table" then
				local rec_t = C._orig_stack[tbl]
				if not rec_t then
					rec_t = {}
					C._orig_stack[tbl] = rec_t
				end
				for k, new_v in pairs(ov) do
					local prev = tbl[k]
					local rec = rec_t[k]
					if not rec then
						rec = { orig = (prev == nil) and NIL or prev, depth = 1 }
						rec_t[k] = rec
					else
						rec.depth = rec.depth + 1
					end
					applied[#applied + 1] = { tbl = tbl, key = k, prev = (prev == nil) and NIL or prev }
					if new_v == NIL then
						tbl[k] = nil
					else
						tbl[k] = new_v
					end
				end
			end
		end

		return C._finish_multi_overrides(applied, pcall(fn, ...))
	end

	C.with_overrides = function(tbl, overrides, fn, ...)
		if type(tbl) ~= "table" or type(overrides) ~= "table" or next(overrides) == nil then
			return fn(...)
		end
		return C.with_multi_overrides({ { tbl = tbl, overrides = overrides } }, fn, ...)
	end

	-- ============================================================ CharacterComponent.update_masters 总包装
	C._reg_ordered = function(map, order, id, fn)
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

	C.add_ci_override = function(id, fn)
		return C._reg_ordered(C._ci_override_cbs, C._ci_override_order, id, fn)
	end

	C.add_cc_post = function(id, fn)
		return C._reg_ordered(C._cc_post_cbs, C._cc_post_order, id, fn)
	end

	local function finish_cc_um(self, entities, dt, state, ...)
		if type(entities) == "table" and #C._cc_post_order > 0 then
			for i = 1, #C._cc_post_order do
				local id = C._cc_post_order[i]
				local cb = C._cc_post_cbs[id]
				if type(cb) == "function" then
					local ok, err = pcall(cb, self, entities, dt, state)
					if not ok then
						C.log_limited("cc_post:" .. tostring(id), err)
					end
				end
			end
		end
		return ...
	end

	C._wrap_update_masters = function(cc)
		if type(cc) ~= "table" or type(cc.update_masters) ~= "function" then return false end
		if rawget(cc, "_hb_ctl_cc") then return true end
		local orig_um = cc.update_masters
		cc.update_masters = function(self, entities, dt, ...)
			local cm = rawget(_G, "CustomModifiersMod")
			local has_cm = type(cm) == "table" and (type(cm.mods) ~= "table"
				or next(cm.mods) ~= nil
				or (type(cm.world) == "table" and next(cm.world) ~= nil)
				or (type(cm.mech) == "table" and next(cm.mech) ~= nil))
			local bl = rawget(_G, "BetterLoadoutMenu")
			local has_cp = type(bl) == "table" and type(bl.has_custom_perks_game) == "function" and bl.has_custom_perks_game() == true
			if not has_cm and not has_cp then
				return orig_um(self, entities, dt, ...)
			end
			local state = C.current_game_state()
			local items = nil
			if type(entities) == "table" and #C._ci_override_order > 0 then
				local seen_ci = nil
				for _, ctx in pairs(entities) do
					local ci = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.character_info or nil
					if type(ci) == "table" and (not seen_ci or not seen_ci[ci]) then
						seen_ci = seen_ci or {}
						seen_ci[ci] = true
						local merged = nil
						for i = 1, #C._ci_override_order do
							local id = C._ci_override_order[i]
							local cb = C._ci_override_cbs[id]
							if type(cb) == "function" then
								local ok, ov = pcall(cb, ci, state)
								if not ok then
									C.log_limited("ci_ov:" .. tostring(id), ov)
								elseif type(ov) == "table" and next(ov) ~= nil then
									if not merged then merged = {} end
									for k, v in pairs(ov) do
										merged[k] = v
									end
								end
							end
						end
						if merged then
							items = items or {}
							items[#items + 1] = { tbl = ci, overrides = merged }
						end
					end
				end
			end

			if items then
				return finish_cc_um(self, entities, dt, state, C.with_multi_overrides(items, orig_um, self, entities, dt, ...))
			end
			if #C._cc_post_order > 0 then
				return finish_cc_um(self, entities, dt, state, orig_um(self, entities, dt, ...))
			end
			return orig_um(self, entities, dt, ...)
		end
		cc._hb_ctl_cc = true
		C.log("装上了：CharacterComponent.update_masters", "INFO")
		return true
	end

	-- ============================================================ K01 转向灵活度（E006：r ^ k01_turn）
	-- 原版依据：lua__components__character_component.lua L559-602（Quaternion.slerp(..., pow(r, dt))，r 越小转越快）
	-- 不碰 rotation_speed_crawl（K04 管且与倒地爬行共用），不碰固定 0/1 状态与武器系数。
	C.add_ci_override("k01_turn", function(ci, state)
		local k = C.num("k01_turn", 1.0, 0.15, 1.50)
		if math.abs(k - 1.0) <= 1e-4 then
			return nil
		end
		local ov = nil
		for _, field in ipairs({ "rotation_speed", "rotation_speed_sprint", "rotation_speed_carry" }) do
			local r = C.orig_value(ci, field)
			if C.is_finite(r) and r > 0 and r < 1 then
				if not ov then ov = {} end
				ov[field] = math.pow(r, k)
			end
		end
		return ov
	end)

	-- ============================================================ K01 护甲配置 & 龟壳护背（E004）
	-- 原版依据：
	-- - lua__components__health_component.lua L26-47 (get_damage_zone), L49-83 (calculate_damage 读 EntityAux.state 从端表),
	--   L85-128 (damage_zones 角度换弧度与 assert<=8), L604-615 (command_master armor / enable_damage_zone / disable_damage_zone),
	--   L784-788 (command_slave hit_zone>0 调 Unit.flow_event(u, zone.event)，故设 event="hit_no_damage_zone"),
	--   L812-814 (command_slave armor)。
	-- - lua__settings__perk_settings.lua L165-189 (perk_heavy_armor 主端 queue_command_master + 从端 queue_command_slave)。
	-- - lua__settings__network_object_settings.lua L68-84 (armor 不同步；enabled_damage_zones 为 uint8 同步字段，默认 255)。
	-- - angle_hit：MeleeComponent L99 / ExplosionManager L160 / WeaponUtility L176 均以受害者朝向到攻击来向的夹角计算，0°=正面，±180°=背后。
	C.wrap_angle = function(a)
		if type(math.wrap_angle) == "function" then
			return math.wrap_angle(a)
		end
		local two_pi = math.pi * 2
		return (a + math.pi) % two_pi - math.pi
	end

	C.shell_zone_angles = function(angle_deg)
		local size = C.clamp(tonumber(angle_deg) or 150, 60, 240)
		local dir = 180
		local min_a = C.wrap_angle(math.rad(dir - size * 0.5))
		local max_a = C.wrap_angle(math.rad(dir + size * 0.5))
		if max_a < min_a then
			max_a = max_a + math.pi * 2
		end
		return min_a, max_a
	end

	C._send_armor_cmd = function(u, is_master, mn, mx)
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return end
		local arg = { armor_min = mn, armor_max = mx }
		if is_master then
			if type(ea.queue_command_master) == "function" then
				pcall(ea.queue_command_master, u, "health", "armor", arg)
			end
		else
			if type(ea.queue_command_slave) == "function" then
				pcall(ea.queue_command_slave, u, "health", "armor", arg)
			end
		end
	end

	C._sync_armor_state = function(u, hs, is_master, want)
		if type(hs) ~= "table" then return end
		local cur_min, cur_max = hs.armor_min, hs.armor_max
		if not C.is_finite(cur_min) or not C.is_finite(cur_max) then return end

		if want == nil then
			local orig = hs._hb_ctl_armor_orig
			if type(orig) == "table" then
				local last = hs._hb_ctl_armor_set
				local untouched = (type(last) == "table" and cur_min == last.min and cur_max == last.max)
				if untouched and (cur_min ~= orig.min or cur_max ~= orig.max) then
					C._send_armor_cmd(u, is_master, orig.min, orig.max)
				end
				hs._hb_ctl_armor_orig = nil
				hs._hb_ctl_armor_set = nil
			end
			return
		end

		local last = hs._hb_ctl_armor_set
		if type(last) ~= "table" then
			hs._hb_ctl_armor_orig = { min = cur_min, max = cur_max }
		elseif cur_min ~= last.min or cur_max ~= last.max then
			-- 外部（重甲天赋 / 重生 / 别的功能）改写过护甲：以现值为新原值
			hs._hb_ctl_armor_orig = { min = cur_min, max = cur_max }
		end

		if cur_min ~= want.min or cur_max ~= want.max then
			C._send_armor_cmd(u, is_master, want.min, want.max)
		end
		hs._hb_ctl_armor_set = { min = want.min, max = want.max }
	end

	C._sync_shell_zone = function(u, hs, is_master, want_shell, angle_deg)
		if type(hs) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		local dz = hs.damage_zones

		if not want_shell then
			local idx = hs._hb_ctl_shell_idx
			if idx ~= nil then
				if is_master and type(ea) == "table" and type(ea.queue_command_master) == "function" then
					pcall(ea.queue_command_master, u, "health", "disable_damage_zone", idx)
				end
				if type(dz) == "table" and type(dz[idx]) == "table" and dz[idx]._hb_ctl_shell == true then
					if idx == #dz then
						dz[idx] = nil
					else
						dz[idx].disabled = true
						dz[idx].armor_min = nil
						dz[idx].armor_max = nil
					end
				end
				hs._hb_ctl_shell_idx = nil
				hs._hb_ctl_shell_angle = nil
			end
			return
		end

		if type(dz) ~= "table" then return end
		local min_a, max_a = C.shell_zone_angles(angle_deg)
		local idx = hs._hb_ctl_shell_idx
		if idx ~= nil and (idx < 3 or type(dz[idx]) ~= "table" or dz[idx]._hb_ctl_shell ~= true) then
			idx = nil
			hs._hb_ctl_shell_idx = nil
			hs._hb_ctl_shell_angle = nil
		end

		if idx == nil then
			-- 1、2 号区归原版 SH-32 方向盾；龟壳必须占 >=3 号区且总数 <=8
			if #dz < 2 or #dz >= 8 then return end
			local new_idx = #dz + 1
			dz[new_idx] = {
				min = min_a,
				max = max_a,
				event = "hit_no_damage_zone",
				armor_min = 15,
				armor_max = 100,
				disabled = false,
				_hb_ctl_shell = true,
			}
			hs._hb_ctl_shell_idx = new_idx
			hs._hb_ctl_shell_angle = angle_deg
			if is_master and type(ea) == "table" and type(ea.queue_command_master) == "function" then
				pcall(ea.queue_command_master, u, "health", "enable_damage_zone", new_idx)
			end
		else
			if hs._hb_ctl_shell_angle ~= angle_deg then
				dz[idx].min = min_a
				dz[idx].max = max_a
				hs._hb_ctl_shell_angle = angle_deg
			end
			if is_master and type(hs.enabled_damage_zones) == "number" then
				local ba = rawget(_G, "BitAux")
				if type(ba) == "table" and type(ba.is_bit_set) == "function" then
					local ok_b, on = pcall(ba.is_bit_set, hs.enabled_damage_zones, idx)
					if ok_b and not on and type(ea) == "table" and type(ea.queue_command_master) == "function" then
						pcall(ea.queue_command_master, u, "health", "enable_damage_zone", idx)
					end
				end
			end
		end
	end

	C.scan_k01_armor = function(state)
		if type(state) ~= "table" then return end
		local armor_mode = tostring(C.p("k01_armor", "vanilla"))
		local want = C.ARMOR_PRESETS[armor_mode]
		local want_shell = (armor_mode == "shell")
		local angle_deg = math.floor(C.num("k01_shell_angle", 150, 60, 240) + 0.5)

		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local m_hs = C.health_master_state(state, u)
				local s_hs = C.health_slave_state(state, u)
				if type(m_hs) == "table" then
					C._sync_armor_state(u, m_hs, true, want)
					C._sync_shell_zone(u, m_hs, true, want_shell, angle_deg)
				end
				if type(s_hs) == "table" and s_hs ~= m_hs then
					C._sync_armor_state(u, s_hs, false, want)
					C._sync_shell_zone(u, s_hs, false, want_shell, angle_deg)
				end
			end
		end
	end

	-- ============================================================ K02 E007 自然回血模式
	-- 原版依据：
	-- - lua__components__health_component.lua L136-138, L202-224 (倒地流血走 constitution_decay，正常回血走 hitpoints_decay，负数=每秒回血),
	--   L622-623 (command_master "set_health_decay": 0 在 Lua 为真可归零)。
	-- - lua__settings__perk_settings.lua L2-6 (perk_adrenaline 写 -12)。
	C.is_player_still = function(state, u, cs)
		if type(cs) ~= "table" then return false end
		if C.is_unit_seated(state, u) then return false end
		local sname = C.state_name(cs.current_state)
		if sname then
			if C.STILL_FORBIDDEN_STATES[sname] or C.is_downed_state_name(sname) then
				return false
			end
			if sname == "CharacterStateCarry" and cs.carry_is_firing then
				return false
			end
		end
		if C.state_name(cs.current_substate) == "CharacterSubstateSprint" then
			return false
		end
		local inp = cs.input
		if type(inp) == "table" then
			if inp.fire or inp.melee or inp.dodge or inp.stratagems then
				return false
			end
			if type(inp.movement) == "table" then
				local ix = tonumber(inp.movement.x) or 0
				local iy = tonumber(inp.movement.y) or 0
				if (ix * ix + iy * iy) > 0.01 then
					return false
				end
			end
		end
		local ms = cs.mover_state or C.comp_master_state(state, "mover", u) or C.comp_slave_state(state, "mover", u)
		if type(ms) == "table" then
			if type(ms.velocity) == "table" then
				local vx = tonumber(ms.velocity.x) or 0
				local vy = tonumber(ms.velocity.y) or 0
				if (vx * vx + vy * vy) > 0.04 then
					return false
				end
			elseif type(ms.move_speed) == "number" and ms.move_speed > 0.2 then
				return false
			end
		end
		return true
	end

	C.step_k02_regen = function(state, dt)
		if type(state) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end
		local mode = tostring(C.p("k02_regen_mode", "vanilla"))
		local still_rate = C.num("k02_still_rate", 0.15, 0.02, 0.40)
		local still_delay = C.num("k02_still_delay", 0.5, 0.2, 2.0)
		local step_dt = (type(dt) == "number" and dt > 0) and dt or 0

		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local m_hs = C.health_master_state(state, u)
				if type(m_hs) == "table" then
					local downed_or_dead = C.is_unit_downed(state, u) or C.is_unit_dead(state, u)
					if mode ~= "none" and mode ~= "still" then
						-- 回到原版（含 play_blocked / is_off）：倒地/死亡不碰，站着放回原值并清标记
						if m_hs._hb_ctl_decay_orig ~= nil then
							if downed_or_dead then
								m_hs._hb_ctl_still_t = 0
							else
								local cur = tonumber(m_hs.hitpoints_decay) or 0
								local last = m_hs._hb_ctl_decay_set
								local untouched = (last ~= nil and math.abs(cur - last) <= 1e-4)
								if untouched and math.abs(cur - m_hs._hb_ctl_decay_orig) > 1e-4 then
									pcall(ea.queue_command_master, u, "health", "set_health_decay", m_hs._hb_ctl_decay_orig)
								end
								m_hs._hb_ctl_decay_orig = nil
								m_hs._hb_ctl_decay_set = nil
								m_hs._hb_ctl_still_t = nil
							end
						end
					elseif downed_or_dead then
						-- 倒地 / 死亡期间不改 hitpoints_decay（仅清静止计时，拉起后重新计延迟）
						m_hs._hb_ctl_still_t = 0
					else
						local cur = tonumber(m_hs.hitpoints_decay) or 0
						if m_hs._hb_ctl_decay_set == nil then
							m_hs._hb_ctl_decay_orig = cur
						elseif math.abs(cur - m_hs._hb_ctl_decay_set) > 1e-4 then
							-- 外部（如 perk_adrenaline 在 set_loadout 写 -12）改写过：认作新原值
							m_hs._hb_ctl_decay_orig = cur
						end

						local want = 0
						if mode == "still" then
							local cs = C.comp_master_state(state, "character", u)
							if cs and C.is_player_still(state, u, cs) then
								m_hs._hb_ctl_still_t = (m_hs._hb_ctl_still_t or 0) + step_dt
								if m_hs._hb_ctl_still_t >= still_delay - 1e-6 then
									local max_hp = math.max(1, tonumber(m_hs.max_hitpoints) or 100)
									want = -(still_rate * max_hp)
								end
							else
								m_hs._hb_ctl_still_t = 0
							end
						else
							m_hs._hb_ctl_still_t = 0
						end

						if math.abs(cur - want) > 1e-4 then
							pcall(ea.queue_command_master, u, "health", "set_health_decay", want)
						end
						m_hs._hb_ctl_decay_set = want
					end
				end
			end
		end
	end

	-- ============================================================ K02 E008 天生能量护盾 & E009 过量治疗转护盾
	-- 原版依据：
	-- - unknown_4d817700197e8ee5.lua L63-72 (潜兵原生自带 ShieldComponent，shield=0, start_deactivated=true, shield_mesh=nil 不触发除零)。
	-- - lua__components__shield_component.lua L38-58, L105-139 (update_masters 无下限钳位，严禁负 regen), L290-316 (set_shieldpoints / set_shield_activated / set_shield_info / reset_shield_info，无受保护字段)。
	-- - lua__components__inventory_component.lua L782-785, L1290-1292 (SH-20 穿脱)。
	-- - lua__character_states__character_state_seated.lua L48-56, L246-254 (上下车开关盾)。
	-- - lua__components__health_component.lua L564-570 (command_master "do_heal")。
	-- K02 出舱后开盾：角色在空投舱过场期（CharacterStateCutscene）身体碰撞未开启，
	-- 若提前开盾会先创建 c_shield 碰撞体导致出舱前受击掉盾/扣血。只在身体碰撞明确恢复且退出过场后才首次开盾。
	local function k02_body_ready(cs)
		return cs.collision_enabled == true and cs.has_spawned ~= false
			and not cs.has_extracted and not cs.enter_vehicle_interpolation
			and not cs.is_seated and cs.current_seat_unit == nil
	end

	local function k02_blocked_state(st)
		if st == nil then return false end
		local name = C.state_name(st)
		return st == rawget(_G, "CharacterStateCutscene") or name == "CharacterStateCutscene"
			or st == rawget(_G, "CharacterStateDead") or name == "CharacterStateDead"
			or st == rawget(_G, "CharacterStateSeated") or name == "CharacterStateSeated"
	end

	C._k02_spawn_ready = function(state, u, m_ss)
		-- 每次增援都会新建角色和护盾组件，仅记录在该组件上，避免按玩家槽位继承。
		-- 首次出舱后沿用原有维护逻辑，跳包、上下车等临时关闭碰撞不会重新触发出生等待。
		if m_ss._hb_ctl_spawn_ready then return true end
		local master = C.comp_master_state(state, "character", u)
		local slave = C.comp_slave_state(state, "character", u)
		if not master and not slave then return false end
		if master and (not master.current_state or k02_blocked_state(master.current_state)
			or k02_blocked_state(master.new_state) or not k02_body_ready(master)) then
			return false
		end
		if slave and not k02_body_ready(slave) then return false end
		if not ((master and master.has_spawned == true) or (slave and slave.has_spawned == true)) then
			return false
		end
		if C.is_unit_dead(state, u) then return false end
		m_ss._hb_ctl_spawn_ready = true
		return true
	end

	C._compute_base_shield = function(state, u, max_hp, e008_on)
		local sh20 = C.get_sh20_info(state, u)
		local base_cap, base_regen, base_delay = 0, 0, math.huge
		if e008_on then
			local in_cap = C.clamp(math.floor(C.num("k02_shield_cap", 1.0, 0.05, 2.00) * max_hp + 0.5), 1, 32000)
			local in_delay = C.num("k02_shield_delay", 4.0, 1.0, 15.0)
			local in_rate = C.num("k02_shield_rate", 60, 10, 200)
			if sh20 then
				base_cap = C.clamp(math.max(tonumber(sh20.shield) or 0, in_cap), 1, 32000)
				base_regen = math.max(tonumber(sh20.shield_regen) or 0, in_rate)
				base_delay = math.min(tonumber(sh20.shield_regen_delay) or math.huge, in_delay)
			else
				base_cap, base_regen, base_delay = in_cap, in_rate, in_delay
			end
		elseif sh20 then
			base_cap = C.clamp(tonumber(sh20.shield) or 0, 0, 32000)
			base_regen = tonumber(sh20.shield_regen) or 0
			base_delay = tonumber(sh20.shield_regen_delay) or math.huge
		end
		return base_cap, base_regen, base_delay, sh20
	end

	C._handle_k02_overheal = function(state, unit, hs, heal_amt, pre_hp, max_hp)
		if not C.on("k02_overheal_on", false) then return end
		if type(heal_amt) ~= "number" or heal_amt <= 0 then return end
		if C.is_unit_dead(state, unit) or C.is_unit_seated(state, unit) then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end

		local m_ss = C.comp_master_state(state, "shield", unit)
		if type(m_ss) ~= "table" then return end
		-- 治疗已结算；出舱前不将溢出量转盾，也不延后补发。
		if not C._k02_spawn_ready(state, unit, m_ss) then return end

		local overflow = (pre_hp + heal_amt) - max_hp
		if overflow <= 1e-6 then return end

		local ratio = C.num("k02_overheal_ratio", 0.50, 0.25, 1.00)
		local overheal_cap = C.clamp(math.floor(C.num("k02_overheal_cap", 0.50, 0.05, 1.50) * max_hp + 0.5), 1, 32000)
		local add_amt = overflow * ratio
		if add_amt <= 1e-6 then return end

		local e008_on = C.on("k02_shield_on", false)
		local base_cap = C._compute_base_shield(state, unit, max_hp, e008_on)
		local cur_sp = (m_ss.shield_activated and tonumber(m_ss.shieldpoints)) or 0

		if base_cap > 0 and cur_sp < base_cap then
			local new_total = math.min(base_cap + overheal_cap, cur_sp + add_amt)
			local new_bonus = math.max(0, new_total - base_cap)
			m_ss._hb_ctl_overheal_amt = new_bonus
			local want_max = (new_bonus > 0) and C.clamp(base_cap + overheal_cap, 1, 32000) or base_cap
			if m_ss.max_shieldpoints ~= want_max then
				m_ss.max_shieldpoints = want_max
				m_ss.dirty = true
			end
			if new_bonus > 0 then
				m_ss.shield_regen = 0
			end
			if not m_ss.shield_activated then
				pcall(ea.queue_command_master, unit, "shield", "set_shield_activated", true)
			end
			local want_int = math.min(want_max, math.ceil(new_total))
			pcall(ea.queue_command_master, unit, "shield", "set_shieldpoints", want_int)
			m_ss.shieldpoints_remainder = 0
			m_ss._hb_ctl_overheal_last_int = (new_bonus > 0) and want_int or nil
			m_ss._hb_ctl_managed = true
		else
			local cur_bonus = tonumber(m_ss._hb_ctl_overheal_amt) or 0
			if base_cap > 0 then
				cur_bonus = math.min(cur_bonus, math.max(0, cur_sp - base_cap))
			else
				cur_bonus = math.min(cur_bonus, cur_sp)
			end
			local new_bonus = math.min(overheal_cap, cur_bonus + add_amt)
			m_ss._hb_ctl_overheal_amt = new_bonus
			local want_max = C.clamp(base_cap + overheal_cap, 1, 32000)
			if base_cap == 0 and not m_ss._hb_ctl_managed then
				pcall(ea.queue_command_master, unit, "shield", "set_shield_info", {
					shield = want_max,
					shield_regen = 0,
					shield_regen_delay = math.huge,
					armor_min = 0,
					armor_max = 0,
				})
			else
				if m_ss.max_shieldpoints ~= want_max then
					m_ss.max_shieldpoints = want_max
					m_ss.dirty = true
				end
				m_ss.shield_regen = 0
			end
			if not m_ss.shield_activated then
				pcall(ea.queue_command_master, unit, "shield", "set_shield_activated", true)
			end
			local want_int = math.min(want_max, math.ceil(base_cap + new_bonus))
			pcall(ea.queue_command_master, unit, "shield", "set_shieldpoints", want_int)
			m_ss.shieldpoints_remainder = 0
			m_ss._hb_ctl_overheal_last_int = want_int
			m_ss._hb_ctl_managed = true
		end
	end

	C.step_k02_shield = function(state, dt)
		if type(state) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end
		local e008_on = C.on("k02_shield_on", false)
		local e009_on = C.on("k02_overheal_on", false)
		local step_dt = (type(dt) == "number" and dt > 0) and dt or 0

		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local m_ss = C.comp_master_state(state, "shield", u)
				if type(m_ss) == "table" and (e008_on or e009_on or m_ss._hb_ctl_managed)
					and C._k02_spawn_ready(state, u, m_ss) then
					local m_hs = C.health_master_state(state, u)
					local max_hp = math.max(1, (type(m_hs) == "table" and tonumber(m_hs.max_hitpoints)) or 100)
					local dead = C.is_unit_dead(state, u)
					local seated = C.is_unit_seated(state, u)
					local base_cap, base_regen, base_delay, sh20 = C._compute_base_shield(state, u, max_hp, e008_on)
					local overheal_cap = C.clamp(math.floor(C.num("k02_overheal_cap", 0.50, 0.05, 1.50) * max_hp + 0.5), 1, 32000)

					-- 过量临时盾手动衰减（math.max(0, ...)，绝不使用负 shield_regen）
					local bonus = tonumber(m_ss._hb_ctl_overheal_amt) or 0
					if not e009_on or dead then
						bonus = 0
						m_ss._hb_ctl_overheal_amt = 0
						m_ss._hb_ctl_overheal_last_int = nil
					elseif not seated and bonus > 0 then
						local cur_sp = tonumber(m_ss.shieldpoints) or 0
						if m_ss._hb_ctl_overheal_last_int ~= nil and cur_sp < m_ss._hb_ctl_overheal_last_int then
							bonus = math.max(0, math.min(bonus, cur_sp - base_cap))
						end
						local decay_rate = C.num("k02_overheal_decay", 0.05, 0.02, 0.20) * max_hp
						bonus = math.min(bonus, overheal_cap)
						bonus = math.max(0, bonus - decay_rate * step_dt)
						m_ss._hb_ctl_overheal_amt = bonus
					end

					if not e008_on and bonus <= 1e-6 then
						-- 关掉 / 过量盾耗尽 / play_blocked：只关我们开的，背着 SH-20 的无损放回 SH-20
						if m_ss._hb_ctl_managed then
							if sh20 then
								m_ss.max_shieldpoints = base_cap
								m_ss.shield_regen = base_regen
								m_ss.shield_regen_delay = base_delay
								m_ss.dirty = true
								if (tonumber(m_ss.shieldpoints) or 0) > base_cap then
									pcall(ea.queue_command_master, u, "shield", "set_shieldpoints", base_cap)
								end
								if not dead and not seated and not m_ss.shield_activated then
									pcall(ea.queue_command_master, u, "shield", "set_shield_activated", true)
								end
							else
								pcall(ea.queue_command_master, u, "shield", "set_shield_activated", false)
								pcall(ea.queue_command_master, u, "shield", "reset_shield_info")
							end
							m_ss._hb_ctl_managed = nil
							m_ss._hb_ctl_e008_inited = nil
							m_ss._hb_ctl_overheal_amt = nil
							m_ss._hb_ctl_overheal_last_int = nil
							m_ss._hb_ctl_seated_paused = nil
						end
					elseif dead then
						m_ss._hb_ctl_overheal_amt = 0
						m_ss._hb_ctl_overheal_last_int = nil
					elseif seated then
						if m_ss._hb_ctl_managed and m_ss.shield_activated then
							pcall(ea.queue_command_master, u, "shield", "set_shield_activated", false)
							m_ss._hb_ctl_seated_paused = true
						end
					else
						-- 活跃期：维护 E008 与/或 E009 过量盾（更新参数时不重置 shield_regen_timer）
						m_ss._hb_ctl_managed = true
						m_ss._hb_ctl_seated_paused = nil
						local want_max, want_regen, want_delay
						if bonus > 1e-6 then
							want_max = C.clamp(base_cap + overheal_cap, 1, 32000)
							want_regen = 0
							want_delay = base_delay
						else
							want_max = base_cap
							want_regen = base_regen
							want_delay = base_delay
						end

						if e008_on and not m_ss._hb_ctl_e008_inited then
							local had_active_sh20 = (sh20 ~= nil and m_ss.shield_activated == true and (tonumber(m_ss.max_shieldpoints) or 0) > 0)
							pcall(ea.queue_command_master, u, "shield", "set_shield_info", {
								shield = want_max,
								shield_regen = want_regen,
								shield_regen_delay = want_delay,
								armor_min = 0,
								armor_max = 0,
							})
							pcall(ea.queue_command_master, u, "shield", "set_shield_activated", true)
							-- 踩坑 #2/#3：Lua 零值为真导致 shieldpoints = shieldpoints or max 首次为 0，首次开盾补发设满
							if not had_active_sh20 and bonus <= 1e-6 then
								pcall(ea.queue_command_master, u, "shield", "set_shieldpoints", base_cap)
							end
							m_ss._hb_ctl_e008_inited = true
						else
							if m_ss.max_shieldpoints ~= want_max then
								m_ss.max_shieldpoints = want_max
								m_ss.dirty = true
							end
							if m_ss.shield_regen ~= want_regen then
								m_ss.shield_regen = want_regen
							end
							if m_ss.shield_regen_delay ~= want_delay then
								m_ss.shield_regen_delay = want_delay
							end
							if not m_ss.shield_activated then
								pcall(ea.queue_command_master, u, "shield", "set_shield_activated", true)
							end
						end

						if bonus > 1e-6 then
							local want_int = math.min(want_max, math.ceil(base_cap + bonus))
							if (tonumber(m_ss.shieldpoints) or 0) ~= want_int then
								pcall(ea.queue_command_master, u, "shield", "set_shieldpoints", want_int)
								m_ss.shieldpoints_remainder = 0
							end
							m_ss._hb_ctl_overheal_last_int = want_int
						else
							m_ss._hb_ctl_overheal_last_int = nil
							if (tonumber(m_ss.shieldpoints) or 0) > want_max then
								pcall(ea.queue_command_master, u, "shield", "set_shieldpoints", want_max)
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ K02 E010 护盾不防溢出
	-- 原版依据：lua__components__shield_component.lua L259-289 (command_master 破盾清 data.power=0),
	-- L321-344 (filter_slave_command 从端预测同样清 data.power=0)。
	-- 与 hellbox_bus.lua 协作：bus 先挂 _hb_bus_sc_cm/_fsc 维护伤害栈并对 ShieldComponent.calculate_damage 乘以 s_mult；
	-- 本层在最外侧包 command_master/filter_slave_command 并经 on_damage_taken 捕获最终扣盾量 dealt_dmg，
	-- 破盾后按 (dealt_dmg - old_sp) / s_mult / (delta_time or 1) 放行剩余 power 给 HealthComponent，避免被总线重复乘算。
	C._bleed_matches_unit = function(unit)
		if not C.on("k02_shield_bleed_on", false) or not unit then return false end
		local side = tostring(C.p("k02_shield_bleed_side", "both"))
		if side == "player" then return C.is_player(unit) end
		if side == "enemy" then return C.is_enemy(unit) end
		return C.is_player(unit) or C.is_enemy(unit)
	end

	C._wrap_shield_bleed_entry = function(sc, method, mark, is_slave_filter, label)
		if type(sc) ~= "table" or type(sc[method]) ~= "function" then return false end
		if rawget(sc, mark) then return true end
		local orig = sc[method]
		sc[method] = function(self, unit, ctx, cmd, data, ...)
			if cmd ~= "do_damage" or type(data) ~= "table" or data.ignore_shields or not C._bleed_matches_unit(unit) then
				return orig(self, unit, ctx, cmd, data, ...)
			end
			local st = type(ctx) == "table" and ctx.state or nil
			local orig_power = tonumber(data.power) or 0
			if type(st) ~= "table" or orig_power <= 0 then
				return orig(self, unit, ctx, cmd, data, ...)
			end
			local old_sp
			if is_slave_filter then
				if (tonumber(st.shieldpoints) or 0) <= 0 then
					return orig(self, unit, ctx, cmd, data, ...)
				end
				old_sp = tonumber(st.predicted_shieldpoints) or tonumber(st.shieldpoints) or 0
			else
				if not st.shield_activated or (tonumber(st.shieldpoints) or 0) <= 0 then
					return orig(self, unit, ctx, cmd, data, ...)
				end
				old_sp = tonumber(st.shieldpoints) or 0
			end
			if old_sp <= 0 then
				return orig(self, unit, ctx, cmd, data, ...)
			end

			local orig_dt = (type(data.delta_time) == "number" and data.delta_time > 0) and data.delta_time or 1
			local stack = C._sc_bleed_stack
			local depth = #stack + 1
			local cap = { unit = unit, dmg = nil }
			stack[depth] = cap

			local ok, r1, r2, r3 = pcall(orig, self, unit, ctx, cmd, data, ...)
			stack[depth] = nil

			if not ok then
				error(r1, 0)
			end

			local new_sp = is_slave_filter and (tonumber(st.predicted_shieldpoints) or tonumber(st.shieldpoints) or 0)
				or (tonumber(st.shieldpoints) or 0)
			local kill_on_break = type(st.shield_info) == "table" and st.shield_info.kill_unit_on_shield_destroyed == true
			if not kill_on_break and new_sp <= 0 and data.power == 0 then
				local state = C.current_game_state()
				local s_mult = 1.0
				data.power = orig_power
				if type(bus.damage_mult) == "function" then
					local ok_m, mv = pcall(bus.damage_mult, state, unit, data, "shield")
					if ok_m and C.is_finite(mv) and mv >= 0 then s_mult = mv end
				end
				local dealt = cap.dmg
				if not C.is_finite(dealt) and type(sc.calculate_damage) == "function" then
					-- 兜底：若测试桩未调用 on_damage_taken，用 calculate_damage 复算
					local ok_c, cd = pcall(sc.calculate_damage, unit, orig_power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time)
					if ok_c and C.is_finite(cd) then
						local in_bus = type(bus._dmg_stack) == "table" and #bus._dmg_stack > 0
						dealt = in_bus and cd or (cd * s_mult)
					end
				end
				if C.is_finite(dealt) then
					local overflow = dealt - old_sp
					if overflow > 1e-6 and s_mult > 1e-6 then
						data.power = (overflow / s_mult) / orig_dt
					else
						data.power = 0
					end
				else
					data.power = 0
				end
			end

			return r1, r2, r3
		end
		sc[mark] = true
		C.log("装上了：" .. label, "INFO")
		return true
	end

	C._wrap_shield_component = function(sc)
		if type(sc) ~= "table" then return false end
		if type(sc.on_damage_taken) == "function" and not rawget(sc, "_hb_ctl_sc_odt") then
			local orig_odt = sc.on_damage_taken
			sc.on_damage_taken = function(self, unit, ctx, dmg, data, ...)
				local stack = C._sc_bleed_stack
				local top = stack[#stack]
				if top and top.unit == unit and C.is_finite(dmg) then
					top.dmg = dmg
				end
				return orig_odt(self, unit, ctx, dmg, data, ...)
			end
			sc._hb_ctl_sc_odt = true
			C.log("装上了：ShieldComponent.on_damage_taken", "INFO")
		end
		C._wrap_shield_bleed_entry(sc, "command_master", "_hb_ctl_sc_cm", false, "ShieldComponent.command_master (bleed)")
		C._wrap_shield_bleed_entry(sc, "filter_slave_command", "_hb_ctl_sc_fsc", true, "ShieldComponent.filter_slave_command (bleed)")
		return true
	end

	-- ============================================================ K03 E011 残血狂暴（伤害总线贡献者）
	-- 原版/现有依据：mod/src/custom_modifiers.lua L6220-6227（berserk_low_hp：健康与护盾均算，倒地负血按 0 钳制）
	bus.add("damage", "k03_berserk", function(state, victim, data, comp)
		if type(data) ~= "table" or data._hb_internal then return 1.0 end
		local cap = C.num("k03_berserk", 0.0, 0.0, 3.0)
		if cap <= 1e-4 then return 1.0 end
		if not C.is_enemy(victim) then return 1.0 end
		local attacker = data.owner_unit or data.attacker_unit
		if not attacker or not C.is_player(attacker) then return 1.0 end
		local hp, max_hp = C.get_hp_numbers(state, attacker)
		if hp == nil or max_hp == nil or max_hp <= 0 then return 1.0 end
		local missing = C.clamp(1.0 - hp / max_hp, 0.0, 1.0)
		return 1.0 + missing * cap
	end, function()
		return C.num("k03_berserk", 0.0, 0.0, 3.0) > 1e-4
	end)

	-- ============================================================ K03 E013 残血负伤（移速总线 + 禁止冲刺 + 冲刺中踢出）
	-- 原版依据：
	-- - lua__character_states__character_state_machine.lua & character_substate_machine.lua
	-- - lua__character_states__character_state_sprint.lua L21-31 / character_state_reload.lua L93,121 / character_state_switch_weapon.lua L30,60
	--   （三处均通过 sprint_state == "done" 原版路径安全退出冲刺，绝不二次写 new_state/new_substate 触发 assert）
	C.is_crippled = function(state, unit)
		if not C.on("k03_cripple_on", false) or not C.is_player(unit) then return false end
		local hp, max_hp, dead, downed = C.get_hp_numbers(state, unit)
		if dead or downed or hp == nil or hp <= 0 or max_hp == nil or max_hp <= 0 then
			return false
		end
		return (hp / max_hp) < C.num("k03_cripple_hp", 0.50, 0.10, 0.90)
	end

	C.should_block_sprint = function(state, unit)
		return C.on("k03_cripple_no_sprint_on", true) and C.is_crippled(state, unit)
	end

	bus.add("speed", "k03_cripple", function(state, unit)
		if not C.is_crippled(state, unit) then return 1.0 end
		local slow = C.num("k03_cripple_slow", 0.30, 0.0, 0.70)
		return 1.0 - slow
	end, function()
		return C.on("k03_cripple_on", false) and C.num("k03_cripple_slow", 0.30, 0.0, 0.70) > 1e-4
	end)

	C._wrap_sprint_block = function()
		local csm = rawget(_G, "CharacterStateMachine")
		if type(csm) == "table" and type(csm.change_state) == "function" and not rawget(csm, "_hb_ctl_csm") then
			local orig_cs = csm.change_state
			csm.change_state = function(unit, ctx, next_state, ...)
				local sp_st = rawget(_G, "CharacterStateSprint")
				if next_state ~= nil and (next_state == sp_st or C.state_name(next_state) == "CharacterStateSprint")
					and C.should_block_sprint(C.current_game_state(), unit) then
					local moving = false
					local st = type(ctx) == "table" and ctx.state or nil
					local mv = type(st) == "table" and type(st.input) == "table" and st.input.movement or nil
					if type(mv) == "table" then
						local mx, my = tonumber(mv.x) or 0, tonumber(mv.y) or 0
						moving = (mx * mx + my * my) > 0.0001
					end
					local walk_st = rawget(_G, "CharacterStateWalk")
					local idle_st = rawget(_G, "CharacterStateIdle")
					local redir = moving and (walk_st or idle_st) or (idle_st or walk_st)
					if redir == nil or (type(st) == "table" and st.current_state == redir) then
						return
					end
					return orig_cs(unit, ctx, redir, ...)
				end
				return orig_cs(unit, ctx, next_state, ...)
			end
			csm._hb_ctl_csm = true
			C.log("装上了：CharacterStateMachine.change_state (cripple)", "INFO")
		end

		local cssm = rawget(_G, "CharacterSubstateMachine")
		if type(cssm) == "table" and type(cssm.change_state) == "function" and not rawget(cssm, "_hb_ctl_cssm") then
			local orig_css = cssm.change_state
			cssm.change_state = function(unit, ctx, next_sub, ...)
				local sp_sub = rawget(_G, "CharacterSubstateSprint")
				if next_sub ~= nil and (next_sub == sp_sub or C.state_name(next_sub) == "CharacterSubstateSprint")
					and C.should_block_sprint(C.current_game_state(), unit) then
					local st = type(ctx) == "table" and ctx.state or nil
					local ci = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.character_info or nil
					if type(st) == "table" and type(ci) == "table" and type(ci.move_speed_jog) == "number" then
						st.wanted_move_speed = ci.move_speed_jog
					end
					local jog_sub = rawget(_G, "CharacterSubstateJog") or rawget(_G, "CharacterSubstateIdle")
					if jog_sub == nil or (type(st) == "table" and st.current_substate == jog_sub) then
						return
					end
					return orig_css(unit, ctx, jog_sub, ...)
				end
				return orig_css(unit, ctx, next_sub, ...)
			end
			cssm._hb_ctl_cssm = true
			C.log("装上了：CharacterSubstateMachine.change_state (cripple)", "INFO")
		end
	end

	C.add_cc_post("k03_cripple_kick", function(cc_self, entities, dt, state)
		if not C.on("k03_cripple_on", false) or not C.on("k03_cripple_no_sprint_on", true) then return end
		local sp_st = rawget(_G, "CharacterStateSprint")
		local sp_sub = rawget(_G, "CharacterSubstateSprint")
		for u, ctx in pairs(entities) do
			local st = type(ctx) == "table" and ctx.state or nil
			if type(st) == "table" and C.should_block_sprint(state, u) then
				local in_sp = (sp_st ~= nil and st.current_state == sp_st) or C.state_name(st.current_state) == "CharacterStateSprint"
					or (sp_sub ~= nil and st.current_substate == sp_sub) or C.state_name(st.current_substate) == "CharacterSubstateSprint"
				if in_sp and st.sprint_state ~= "done" then
					-- 走原版 sprint_state = "done" 退出路径，下一帧安全切回 Idle/Jog 并执行 CharacterSubstateSprint.on_exit
					st.sprint_state = "done"
				end
			end
		end
	end)

	-- ============================================================ K03 E014 位移保险丝
	-- 原版依据：
	-- - unknown_4d817700197e8ee5.lua L73-82 (teleport_shield_info.cooldown = 35)
	-- - lua__settings__perk_settings.lua L211-215 (perk_teleport_shield 发 "teleport_shield", "enable")
	-- - lua__components__teleport_shield_component.lua L12-20 (setup_master 初始 cooldown_timer=35), L133 (on_damage_taken 读 teleport_shield_info.cooldown),
	--   L145-163 (enable/disable/temp_disable/temp_enable；坐车 disabled_temp 绝不可强行 enable)。
	-- 已知边界：TeleportShieldComponent L186 致死预判早于 HellBoxBus 伤害倍率，按规范不改其致死预判。
	C._wrap_teleport_shield = function(tsc)
		if type(tsc) ~= "table" or type(tsc.on_damage_taken) ~= "function" then return false end
		if rawget(tsc, "_hb_ctl_ts_odt") then return true end
		local orig_odt = tsc.on_damage_taken
		tsc.on_damage_taken = function(self, unit, ctx, ...)
			if C.on("k03_tp_on", false) and C.is_player(unit) then
				local tsi = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.teleport_shield_info or nil
				if type(tsi) == "table" then
					local cd = math.floor(C.num("k03_tp_cd", 18, 5, 45) + 0.5)
					return C.with_overrides(tsi, { cooldown = cd }, orig_odt, self, unit, ctx, ...)
				end
			end
			return orig_odt(self, unit, ctx, ...)
		end
		tsc._hb_ctl_ts_odt = true
		C.log("装上了：TeleportShieldComponent.on_damage_taken", "INFO")
		return true
	end

	C.step_k03_tp_fuse = function(state)
		if type(state) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end
		local tp_on = C.on("k03_tp_on", false)
		local tp_cd = math.floor(C.num("k03_tp_cd", 18, 5, 45) + 0.5)

		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local m_ts = C.comp_master_state(state, "teleport_shield", u)
				if type(m_ts) == "table" then
					local has_perk = (C.get_unit_perk(state, u) == "perk_teleport_shield")
					if has_perk then
						m_ts._hb_ctl_tp_native = true
					end

					if not tp_on then
						if m_ts._hb_ctl_tp_granted then
							if not has_perk and not m_ts._hb_ctl_tp_native then
								pcall(ea.queue_command_master, u, "teleport_shield", "disable")
								m_ts.teleport_shield_activated = false
								m_ts.disabled_temp = nil
								m_ts.dirty = true
							end
							m_ts._hb_ctl_tp_granted = nil
							m_ts._hb_ctl_tp_init_cd = nil
						end
					else
						if m_ts._hb_ctl_tp_granted == nil and (m_ts.enable_teleport_shield == true or m_ts.disabled_temp == true) then
							m_ts._hb_ctl_tp_native = true
						end
						if not C.is_unit_dead(state, u) and not C.is_unit_seated(state, u) and m_ts.disabled_temp ~= true then
							if not m_ts.enable_teleport_shield then
								pcall(ea.queue_command_master, u, "teleport_shield", "enable")
							end
							m_ts._hb_ctl_tp_granted = true
							if not m_ts._hb_ctl_tp_init_cd then
								m_ts._hb_ctl_tp_init_cd = true
								if not m_ts.teleport_shield_activated and type(m_ts.cooldown_timer) == "number"
									and math.abs(m_ts.cooldown_timer - 35) < 0.5 and tp_cd ~= 35 then
									m_ts.cooldown_timer = tp_cd
								end
							end
							if type(m_ts.cooldown_timer) == "number" and m_ts.cooldown_timer > tp_cd then
								m_ts.cooldown_timer = tp_cd
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ K03 E012 重伤倒地 / E015 挨打乱闪现 / E016 易燃体质
	-- 原版依据：
	-- - E012: lua__components__character_component.lua L868-871 ("character", "do_knockdown"), L1280-1320 (handle_health_status_change)；
	--   lua__character_states__character_state_seated.lua L103 (坐车时绝不可发 do_knockdown)。
	-- - E015: lua__components__mover_component.lua L545-556, L599-603 ("mover", "position_teleport" 同步主从位置不碰 TeleportShieldComponent)；
	--   lua__character_states__character_state_teleport.lua L33-39 & aa_spawner_states.lua L94 ("spawn_check" 射线 + Unit.mover_fits_at)。
	-- - E016: lua__managers__explosion_manager.lua L165-182 (爆炸不含 damage_type，无 surface_effect_info/delta_time，统一走 do_explosion)；
	--   lua__settings__status_settings.lua L170-175 ("regular_burn"), L394-476 (burn.activate_master / update_master L449 is_dodging)；
	--   lua__character_states__character_state_dodge.lua L4 (on_enter 按新起跳计数)。
	C._handle_k03_knockdown = function(state, unit, cs, lost, max_hp)
		if not C.on("k03_knockdown_on", false) or type(cs) ~= "table" then return end
		local thresh = C.num("k03_knockdown_thresh", 0.30, 0.10, 0.80)
		if lost < thresh * max_hp - 1e-6 then return end
		if C.is_unit_seated(state, unit) then return end
		local sname = C.state_name(cs.current_state)
		if sname and (C.KNOCKDOWN_FORBIDDEN_STATES[sname] or C.is_downed_state_name(sname)) then return end
		if cs.current_carry_unit and C.unit_alive(cs.current_carry_unit) then return end
		if type(cs.interactor_state) == "table" and cs.interactor_state.busy then return end
		if cs.has_extracted then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.queue_command_master) == "function" then
			pcall(ea.queue_command_master, unit, "character", "do_knockdown")
		end
	end

	C._find_safe_blink_pos = function(state, unit, dist_base)
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then return nil end
		local ok_p, p = pcall(U.world_position, unit, 0)
		if not ok_p or not p then return nil end

		local pw = C.get_physics_world(state)
		local PW = rawget(_G, "PhysicsWorld")
		local ACT = rawget(_G, "Actor")
		local V3 = rawget(_G, "Vector3")
		local has_ray = (pw ~= nil and type(PW) == "table" and type(PW.immediate_raycast) == "function" and V3 ~= nil)
		local has_fit = (type(U.mover_fits_at) == "function")
		local ang0 = math.random() * math.pi * 2

		for i = 0, 7 do
			local ang = ang0 + i * (math.pi * 0.25)
			local dist = math.max(0.5, dist_base + (math.random() * 4.0 - 2.0))
			local cx = (p.x or 0) + math.cos(ang) * dist
			local cy = (p.y or 0) + math.sin(ang) * dist
			if has_ray then
				local ok_r, hit, hit_pos, _, _, actor = pcall(
					PW.immediate_raycast, pw, V3(cx, cy, 10), V3(0, 0, -1), 20, "closest", "collision_filter", "spawn_check"
				)
				if ok_r and hit and hit_pos and actor then
					local hz = hit_pos.z or 0
					if hz > -0.5 and hz < 1.0 then
						local ground_ok = true
						if type(ACT) == "table" and type(ACT.unit) == "function" then
							local ok_u, hit_u = pcall(ACT.unit, actor)
							if not ok_u or not hit_u or not C.unit_alive(hit_u) then
								ground_ok = false
							elseif type(U.has_data) == "function" then
								local ok_d, has_sp = pcall(U.has_data, hit_u, "surface_properties")
								if not (ok_d and has_sp) then ground_ok = false end
							end
						end
						if ground_ok then
							local fits = true
							if has_fit then
								local ok_f, res = pcall(U.mover_fits_at, unit, 0, hit_pos)
								fits = (ok_f and res == true)
							end
							if fits then
								return { x = hit_pos.x, y = hit_pos.y, z = hit_pos.z }
							end
						end
					end
				end
			else
				local cand = V3 and V3(cx, cy, p.z or 0) or { x = cx, y = cy, z = p.z or 0 }
				local fits = true
				if has_fit then
					local ok_f, res = pcall(U.mover_fits_at, unit, 0, cand)
					fits = (ok_f and res == true)
				end
				if fits then
					return { x = cand.x, y = cand.y, z = cand.z }
				end
			end
		end
		return nil
	end

	C._handle_k03_blink = function(state, unit, cs)
		if not C.on("k03_blink_on", false) or type(cs) ~= "table" then return end
		if C.is_unit_seated(state, unit) or C.is_unit_downed(state, unit) or C.is_unit_dead(state, unit) then return end
		local sname = C.state_name(cs.current_state)
		if sname and (C.BLINK_FORBIDDEN_STATES[sname] or C.is_downed_state_name(sname)) then return end
		if cs.current_carry_unit and C.unit_alive(cs.current_carry_unit) then return end
		if type(cs.interactor_state) == "table" and cs.interactor_state.busy then return end
		if cs.has_extracted then return end

		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.mover) == "function" then
			local ok_mv, mv = pcall(U.mover, unit)
			if not ok_mv or not mv then return end
		end

		local now = C.now_sec()
		if (C._blink_cd[unit] or 0) > now then return end

		local chance = C.num("k03_blink_chance", 1.0, 0.05, 1.00)
		if chance < 1.0 and math.random() > chance then return end

		local dist_base = C.num("k03_blink_dist", 6.0, 2.0, 10.0)
		local dest = C._find_safe_blink_pos(state, unit, dist_base)
		if dest then
			C._blink_cd[unit] = now + C.num("k03_blink_cd", 1.5, 0.5, 5.0)
			local ea = rawget(_G, "EntityAux")
			if type(ea) == "table" and type(ea.queue_command_master) == "function" then
				pcall(ea.queue_command_master, unit, "mover", "position_teleport", dest)
			end
		else
			C._blink_cd[unit] = now + 0.2
		end
	end

	C._is_explosion_damage = function(unit, data)
		if type(data) ~= "table" or data.surface_effect_info ~= nil or data.delta_time ~= nil or data._hb_internal then
			return false
		end
		if data.damage_type == "melee" then return false end
		if data.damage_type == "explosion" then return true end
		local ea = rawget(_G, "EntityAux")
		local att = data.attacker_unit
		if att and C.unit_alive(att) and type(ea) == "table" and type(ea.has_component) == "function" then
			for i = 1, #C.EXPLOSIVE_COMPS do
				local ok_c, has = pcall(ea.has_component, att, C.EXPLOSIVE_COMPS[i])
				if ok_c and has then return true end
			end
		end
		if data.angle_incidence == 0 and #C._recent_explosions > 0 and C.unit_alive(unit) then
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.world_position) == "function" then
				local ok_p, up = pcall(U.world_position, unit, 0)
				if ok_p and up then
					local now = C.now_sec()
					for i = #C._recent_explosions, 1, -1 do
						local re = C._recent_explosions[i]
						if (now - re.t) <= 0.25 then
							local dx = (up.x or 0) - re.x
							local dy = (up.y or 0) - re.y
							if (dx * dx + dy * dy) <= (re.r * re.r) then
								return true
							end
						end
					end
				end
			end
		end
		return false
	end

	C._handle_k03_expl_ignite = function(state, unit, data)
		if not C.on("k03_flammable_on", false) or not C.on("k03_burn_expl_on", true) then return end
		if C.is_unit_dead(state, unit) or C.is_unit_seated(state, unit) then return end
		if not C._is_explosion_damage(unit, data) then return end
		local sts = rawget(_G, "StatusTemplateSettings")
		if type(sts) ~= "table" or type(sts.regular_burn) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end
		if type(ea.has_component) == "function" then
			local ok_s, has_s = pcall(ea.has_component, unit, "status")
			if not (ok_s and has_s) then return end
		end
		pcall(ea.queue_command_master, unit, "status", "add_status", {
			status_effect = "regular_burn",
			attacker_unit = data.attacker_unit,
			owner_unit = data.owner_unit,
		})
	end

	C._wrap_explosion_manager = function(exm)
		if type(exm) ~= "table" or type(exm.do_explosion) ~= "function" then return false end
		if rawget(exm, "_hb_ctl_exm") then return true end
		local orig_ex = exm.do_explosion
		exm.do_explosion = function(self, instigator, pos_box, info, ...)
			if C.on("k03_flammable_on", false) and C.on("k03_burn_expl_on", true) and pos_box ~= nil then
				local epos = nil
				local v3a = rawget(_G, "Vector3Aux")
				if type(v3a) == "table" and type(v3a.unbox) == "function" then
					local ok_u, p = pcall(v3a.unbox, pos_box)
					if ok_u and p then epos = p end
				elseif type(pos_box) == "table" and pos_box.x ~= nil then
					epos = pos_box
				end
				if epos then
					local now = C.now_sec()
					local list = C._recent_explosions
					for i = #list, 1, -1 do
						if (now - list[i].t) > 0.25 then table.remove(list, i) end
					end
					if #list >= 16 then table.remove(list, 1) end
					local rad = (type(info) == "table" and tonumber(info.blast_radius)) or 6.0
					list[#list + 1] = { x = epos.x or 0, y = epos.y or 0, z = epos.z or 0, r = rad + 3.0, t = now }
				end
			end
			return orig_ex(self, instigator, pos_box, info, ...)
		end
		exm._hb_ctl_exm = true
		C.log("装上了：ExplosionManager.do_explosion (flammable)", "INFO")
		return true
	end

	C._wrap_dodge_enter = function(dodge)
		if type(dodge) ~= "table" or type(dodge.on_enter) ~= "function" then return false end
		if rawget(dodge, "_hb_ctl_dodge_enter") then return true end
		local orig_enter = dodge.on_enter
		dodge.on_enter = function(unit, ctx, ...)
			if unit and C.is_player(unit) then
				C._dodge_seq[unit] = (C._dodge_seq[unit] or 0) + 1
			end
			return orig_enter(unit, ctx, ...)
		end
		dodge._hb_ctl_dodge_enter = true
		C.log("装上了：CharacterStateDodge.on_enter (flammable)", "INFO")
		return true
	end

	C._wrap_burn_status = function(ss)
		if type(ss) ~= "table" or type(ss.burn) ~= "table" then return false end
		local burn = ss.burn
		if type(burn.activate_master) == "function" and not rawget(burn, "_hb_ctl_burn_act") then
			local orig_act = burn.activate_master
			burn.activate_master = function(unit, status_comp, inst, st, tpl, ...)
				if not unit or not C.is_player(unit) or type(inst) ~= "table" then
					return orig_act(unit, status_comp, inst, st, tpl, ...)
				end
				inst._hb_ctl_burn_seen = true
				inst._hb_ctl_burn_dodge_base = C._dodge_seq[unit] or 0
				local flam_on = C.on("k03_flammable_on", false)
				local dur_mult = flam_on and C.num("k03_burn_dur", 1.5, 1.0, 3.0) or 1.0
				local use_tpl = tpl
				if flam_on and dur_mult > 1.0 + 1e-4 and type(tpl) == "table" and type(tpl.duration) == "number" then
					local copy = {}
					for k, v in pairs(tpl) do copy[k] = v end
					copy.duration = tpl.duration * dur_mult
					use_tpl = copy
					inst._hb_ctl_burn_dur_scaled = true
				end
				local ok, r1, r2, r3 = pcall(orig_act, unit, status_comp, inst, st, use_tpl, ...)
				if not ok then
					error(r1, 0)
				end
				if flam_on and dur_mult > 1.0 + 1e-4 and type(tpl) == "table" and type(tpl.duration) == "number" then
					local want_dur = tpl.duration * dur_mult
					if inst.active and not inst.remove and type(inst.timer) == "number" and inst.timer < want_dur - 1e-4 then
						inst.timer = want_dur
						inst._hb_ctl_burn_dur_scaled = true
					end
				end
				return r1, r2, r3
			end
			burn._hb_ctl_burn_act = true
			C.log("装上了：StatusSettings.burn.activate_master", "INFO")
		end

		if type(burn.update_master) == "function" and not rawget(burn, "_hb_ctl_burn_upd") then
			local orig_upd = burn.update_master
			burn.update_master = function(unit, status_comp, st, eff, dt, ...)
				if not C.on("k03_flammable_on", false) or not unit or not C.is_player(unit)
					or type(eff) ~= "table" or eff.remove then
					return orig_upd(unit, status_comp, st, eff, dt, ...)
				end
				if not eff._hb_ctl_burn_seen then
					eff._hb_ctl_burn_seen = true
					eff._hb_ctl_burn_dodge_base = C._dodge_seq[unit] or 0
					local dur_mult = C.num("k03_burn_dur", 1.5, 1.0, 3.0)
					if not eff._hb_ctl_burn_dur_scaled and dur_mult > 1.0 + 1e-4 and type(eff.timer) == "number" then
						eff.timer = eff.timer * dur_mult
						eff._hb_ctl_burn_dur_scaled = true
					end
				end
				if eff._hb_ctl_burn_dodge_base == nil then
					eff._hb_ctl_burn_dodge_base = C._dodge_seq[unit] or 0
				end
				local need_rolls = math.floor(C.num("k03_burn_rolls", 2, 1, 4) + 0.5)
				local rolls_done = (C._dodge_seq[unit] or 0) - eff._hb_ctl_burn_dodge_base
				if rolls_done >= need_rolls then
					if type(eff.health_state) == "table" and eff.health_state.is_dodging then
						return orig_upd(unit, status_comp, st, eff, dt, ...)
					elseif type(burn.deactivate_master) == "function" then
						return burn.deactivate_master(unit, status_comp, st, eff)
					end
				elseif type(eff.health_state) == "table" and eff.health_state.is_dodging then
					return C.with_overrides(eff.health_state, { is_dodging = false }, orig_upd, unit, status_comp, st, eff, dt, ...)
				end
				return orig_upd(unit, status_comp, st, eff, dt, ...)
			end
			burn._hb_ctl_burn_upd = true
			C.log("装上了：StatusSettings.burn.update_master", "INFO")
		end
		return true
	end

	-- ============================================================ HealthComponent.command_master 总线监听器（E009 / E012 / E015 / E016）
	C._hc_k02_pool = C._hc_k02_pool or {}
	C._hc_k02_depth = 0
	C._hc_k02_pre = function(self, unit, ctx, cmd, data)
		if unit == nil or not C.is_player(unit) then return nil end
		local state = C.current_game_state()
		local hs = (type(ctx) == "table" and type(ctx.state) == "table" and ctx.state) or C.health_master_state(state, unit)
		local max_hp = math.max(1, (type(hs) == "table" and tonumber(hs.max_hitpoints)) or 100)
		local pre_hp = (type(hs) == "table") and (tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints)) or nil
		local pre_clamped = pre_hp and math.min(max_hp, pre_hp) or nil
		C._hc_k02_depth = C._hc_k02_depth + 1
		local d = C._hc_k02_depth
		local slot = C._hc_k02_pool[d]
		if not slot then
			slot = {}
			C._hc_k02_pool[d] = slot
		end
		slot.state = state
		slot.hs = hs
		slot.max_hp = max_hp
		slot.pre_hp = pre_hp
		slot.pre_clamped = pre_clamped
		return nil, nil, d
	end
	C._hc_k02_post = function(self, unit, ctx, cmd, data, a6, orig_cm, d, ok)
		local slot = C._hc_k02_pool[d]
		local state = slot and slot.state or nil
		local hs = slot and slot.hs or nil
		local max_hp = slot and slot.max_hp or 100
		local pre_hp = slot and slot.pre_hp or nil
		local pre_clamped = slot and slot.pre_clamped or nil
		if slot then
			slot.state = nil
			slot.hs = nil
		end
		C._hc_k02_depth = d - 1
		if not ok then return end
		if cmd == "do_heal" then
			if pre_clamped ~= nil and type(data) == "number" and data > 0 then
				local ok_h, err_h = pcall(C._handle_k02_overheal, state, unit, hs, data, pre_clamped, max_hp)
				if not ok_h then C.log_limited("k02_overheal", err_h) end
			end
		else
			-- do_damage / request_do_damage：计算实际掉血量，仅对本机主端潜兵触发 E012 / E015 / E016
			local post_hp = (type(hs) == "table") and (tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints)) or nil
			local lost = (pre_hp ~= nil and post_hp ~= nil) and (pre_hp - post_hp) or 0
			if lost > 1e-6 then
				local cs = C.comp_master_state(state, "character", unit)
				local still_up = (post_hp > 0) and not C.is_unit_downed(state, unit) and not C.is_unit_dead(state, unit)
				if still_up and type(cs) == "table" then
					local ok_k, err_k = pcall(C._handle_k03_knockdown, state, unit, cs, lost, max_hp)
					if not ok_k then C.log_limited("k03_knockdown", err_k) end
					local ok_b, err_b = pcall(C._handle_k03_blink, state, unit, cs)
					if not ok_b then C.log_limited("k03_blink", err_b) end
				end
				if type(data) == "table" and type(cs) == "table" then
					local exp_data = (cmd == "do_damage") and data or nil
					if not exp_data and type(hs) == "table" and type(hs.requested_damage) == "table" and data.owner_unit then
						local rd = hs.requested_damage[data.owner_unit]
						if type(rd) == "table" and type(rd.predicted_damage_data) == "table" then
							exp_data = rd.predicted_damage_data
						end
					end
					if exp_data then
						local ok_f, err_f = pcall(C._handle_k03_expl_ignite, state, unit, exp_data)
						if not ok_f then C.log_limited("k03_flammable", err_f) end
					end
				end
			end
		end
	end

	C._wrap_health_cm = function(hc)
		if type(hc) ~= "table" or type(hc.command_master) ~= "function" then return false end
		if rawget(hc, "_hb_ctl_hc_cm") then return true end
		bus.on_health_cmd("controls_k02_k03", {
			order = 300,
			cmds = { do_damage = true, request_do_damage = true, do_heal = true },
			active = C.has_active_params,
			pre = C._hc_k02_pre,
			post = C._hc_k02_post,
			need_finally = true,
		}, hc)
		hc._hb_ctl_hc_cm = true
		C.log("装上了：HealthComponent.command_master", "INFO")
		return true
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_hooks = function()
		C._wrap_update_masters(rawget(_G, "CharacterComponent"))
		C._wrap_health_cm(rawget(_G, "HealthComponent"))
		C._wrap_shield_component(rawget(_G, "ShieldComponent"))
		C._wrap_sprint_block()
		C._wrap_teleport_shield(rawget(_G, "TeleportShieldComponent"))
		C._wrap_explosion_manager(rawget(_G, "ExplosionManager"))
		C._wrap_dodge_enter(rawget(_G, "CharacterStateDodge"))
		C._wrap_burn_status(rawget(_G, "StatusSettings"))
	end

	C.reset = function(in_exit)
		C._scan_acc = 0
		C._hook_accs = {}
		C._last_k01_armor = nil
		C._last_k01_shell_angle = nil
		C._orig_stack = {}
		C._sc_bleed_stack = {}
		C._blink_cd = {}
		C._dodge_seq = {}
		C._recent_explosions = {}
	end

	C._hook_accs = C._hook_accs or {}
	C._hooks_due = function(tag, dt)
		local acc = (C._hook_accs[tag] or 1.0) + ((type(dt) == "number" and dt > 0) and dt or 0.016)
		if acc >= 1.0 then
			C._hook_accs[tag] = 0
			return true
		end
		C._hook_accs[tag] = acc
		return false
	end

	C._active_tags = C._active_tags or {}
	C.has_active_params = function()
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" then return false end
		if type(cm.mods) ~= "table" then return true end
		return next(cm.mods) ~= nil
			or (type(cm.world) == "table" and next(cm.world) ~= nil)
			or (type(cm.mech) == "table" and next(cm.mech) ~= nil)
	end
	C._idle_skip = function(tag)
		if C.has_active_params() then
			C._active_tags[tag] = true
			return false
		end
		if C._active_tags[tag] then
			C._active_tags[tag] = nil
			return false
		end
		return true
	end

	C.tick = function(state, dt)
		if C._hooks_due("base", dt) then
			C.install_hooks()
		end
		if C._idle_skip("base") then return end
		local armor_mode = tostring(C.p("k01_armor", "vanilla"))
		local shell_angle = math.floor(C.num("k01_shell_angle", 150, 60, 240) + 0.5)
		local param_changed = (armor_mode ~= C._last_k01_armor) or (shell_angle ~= C._last_k01_shell_angle)
		C._scan_acc = (C._scan_acc or 0) + (tonumber(dt) or 0)
		if param_changed or C._scan_acc >= 1.0 then
			if C._scan_acc >= 1.0 then
				C._scan_acc = C._scan_acc - 1.0
				if C._scan_acc >= 1.0 then C._scan_acc = 0 end
			end
			C._last_k01_armor = armor_mode
			C._last_k01_shell_angle = shell_angle
			pcall(C.scan_k01_armor, state)
		end
		pcall(C.step_k02_regen, state, dt)
		pcall(C.step_k02_shield, state, dt)
		pcall(C.step_k03_tp_fuse, state)
	end

	bus.on_tick("controls", C.tick)
	bus.on_reset("controls", C.reset)
	end
end
