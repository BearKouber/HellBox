-- HellBox 控件游戏侧队友与角色 K23 / K24（hellbox_controls_squad.lua，2026-12-05 批次 7）
-- 共用全局 HellBoxControls 表：
-- 1) K23 倒地、自救与救援规则（E161～E168）：
--    - E161 倒地流血速度倍率（k23_bleed_mult，记录原值不累乘，关掉还原）；
--    - E162 倒地自救模式与起身血量（k23_self_revive_mode/presses/hp，按 max_hitpoints 缩放）；
--    - E163 被救持久伤痕（k23_scar_on/step/floor，挂 CharacterStateDownedGetUp.on_enter(unit, ctx)，按槽位持久、跨局清）；
--    - E164/E165/E166 队友扶起回血、救援双方按单位隔离无敌（含护盾）、施救者献血（走 set_hitpoints 保底 1 血）；
--    - E167 战吼隔空拉人（挂 CustomizationComponent.command_master 捕获 communication_event="move" 或 {event="move"}）；
--    - E168 倒地出屏处决时长（k23_offscreen_sec，高血量用 constitution-50 适配）；
-- 2) K24 队友羁绊、分工与友伤物理（E169～E175，单人局全部跳过）：
--    - E169 贴贴加速与快换弹光环（移速走 bus，5 大真实武器组件按 equipment.wielder 实例额外推进 dt，绝不改共享 weapon_info）；
--    - E170 孤狼增伤（真实 bus "damage"，6~15m 起效、22m 满层）；
--    - E171 按存活/倒地阵亡队友人数动态增减属性（开局 20s 保护防客机晚到，含战备/增援冷却推进）；
--    - E172 友伤击飞与击倒（判未坐车及危险状态豁免、单目标冷却防激光连推）；
--    - E173 垫底队友扶持光环（按玩家槽位累计阵亡数，兼容 avatar_unit 签名，开局 20s 保护）；
--    - E174 唯一医生（按本局确定性种子全端一致选人，本机 do_damage 与远端 request_do_damage 均转回血，可选仅限手持枪械）；
--    - E175 双人鱼跃击掌（挂 CharacterStateDodge.on_enter(unit, ctx) 与 CharacterComponent.command_slave("animation_event","roll_forward")，房主遍历敌军合法 power 扣血眩晕+双方回血）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

		-- ============================================================ 运行期状态（跨局 reset_squad 清空，踩坑 #20）
		C._k23_orig_bleed = C._k23_orig_bleed or {}
		C._k23_scar_stacks = C._k23_scar_stacks or {}
		C._k23_god_until = C._k23_god_until or {}
		C._k23_shout_cd_until = C._k23_shout_cd_until or {}
		C._k23_offscreen_acc = C._k23_offscreen_acc or {}
		C._k24_deaths_by_slot = C._k24_deaths_by_slot or {}
		C._k24_counted_dead_unit = C._k24_counted_dead_unit or {}
		C._k24_ff_push_cd = C._k24_ff_push_cd or {}
		C._k24_dodge_until = C._k24_dodge_until or {}
		C._k24_highfive_cd_until = C._k24_highfive_cd_until or 0
		C._k24_medic_slot = C._k24_medic_slot or nil
		C._k24_medic_remote_ok = C._k24_medic_remote_ok or {}
		C._k24_medic_pick_start = C._k24_medic_pick_start or nil
		C._k24_squad_start_t = C._k24_squad_start_t or nil

		C._squad_color = function(a, r, g, b)
			local cf = rawget(_G, "Color")
			if type(cf) == "function" then
				local ok, col = pcall(cf, a, r, g, b)
				if ok and col ~= nil then return col end
			end
			return { a, r, g, b }
		end

		C._squad_unit_pos = function(u)
			if not u or not C.unit_alive(u) then return nil end
			if type(C._read_unit_pos_tbl) == "function" then
				local p = C._read_unit_pos_tbl(u)
				if type(p) == "table" then
					local x = tonumber(p.x) or tonumber(p[1])
					local y = tonumber(p.y) or tonumber(p[2])
					local z = tonumber(p.z) or tonumber(p[3]) or 0
					if x ~= nil and y ~= nil then
						return { x, y, z, x = x, y = y, z = z }
					end
				end
			end
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.world_position) == "function" then
				local ok, v = pcall(U.world_position, u, 0)
				if ok and v ~= nil then
					local V3 = rawget(_G, "Vector3")
					if type(V3) == "table" and type(V3.to_elements) == "function" then
						local ok2, x, y, z = pcall(V3.to_elements, v)
						if ok2 and type(x) == "number" then
							return { x, y, z or 0, x = x, y = y, z = z or 0 }
						end
					end
					if type(v) == "table" then
						local x = tonumber(v.x) or tonumber(v[1])
						local y = tonumber(v.y) or tonumber(v[2])
						local z = tonumber(v.z) or tonumber(v[3]) or 0
						if x ~= nil and y ~= nil then
							return { x, y, z, x = x, y = y, z = z }
						end
					end
				end
			end
			return nil
		end

		C._squad_dist2d = function(p1, p2)
			if type(p1) ~= "table" or type(p2) ~= "table" then return math.huge end
			local x1 = tonumber(p1.x) or tonumber(p1[1]) or 0
			local y1 = tonumber(p1.y) or tonumber(p1[2]) or 0
			local x2 = tonumber(p2.x) or tonumber(p2[1]) or 0
			local y2 = tonumber(p2.y) or tonumber(p2[2]) or 0
			local dx = x1 - x2
			local dy = y1 - y2
			return math.sqrt(dx * dx + dy * dy)
		end

		C._squad_player_count = function(state)
			if type(state) ~= "table" or type(state.players) ~= "table" then return 0 end
			local n = 0
			for _, p in ipairs(state.players) do
				if type(p) == "table" then
					local go = p.player_go
					if go and type(go.exists) == "function" then
						local ok, ex = pcall(go.exists, go)
						if ok and ex then n = n + 1 end
					else
						n = n + 1
					end
				end
			end
			return n
		end

		C._squad_slot_of_unit = function(state, u)
			if type(state) ~= "table" or type(state.players) ~= "table" or not u then return nil end
			for idx, p in ipairs(state.players) do
				if type(p) == "table" then
					local av = p.avatar_unit
					if av == nil and p.player_go and type(p.player_go.get) == "function" then
						local can_get = true
						if type(p.player_go.has) == "function" then
							local ok_h, has = pcall(p.player_go.has, p.player_go, "avatar_unit")
							can_get = ok_h and has == true
						end
						if can_get then
							local ok, v = pcall(p.player_go.get, p.player_go, "avatar_unit")
							if ok then av = v end
						end
					end
					if av == u then return idx end
				end
			end
			return nil
		end

		C._squad_is_downed = function(state, u)
			if not u or not C.unit_alive(u) then return false end
			local m_hs = C.health_master_state(state, u)
			if type(m_hs) == "table" then
				if m_hs.is_downed == true then return true end
				local hp = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints)
				if hp ~= nil and hp <= 0 and m_hs.is_dead ~= true then return true end
			end
			local s_hs = C.health_slave_state(state, u)
			if type(s_hs) == "table" and s_hs.is_downed == true then return true end
			return false
		end

		C._squad_is_dead = function(state, u)
			if not u or not C.unit_alive(u) then return true end
			if type(C.is_unit_dead) == "function" then
				return C.is_unit_dead(state, u) == true
			end
			local m_hs = C.health_master_state(state, u)
			if type(m_hs) == "table" and m_hs.is_dead == true then return true end
			local s_hs = C.health_slave_state(state, u)
			if type(s_hs) == "table" and s_hs.is_dead == true then return true end
			return false
		end

		C._squad_max_hp = function(state, u)
			local m_hs = C.health_master_state(state, u)
			if type(m_hs) == "table" and type(m_hs.max_hitpoints) == "number" and m_hs.max_hitpoints > 0 then
				return m_hs.max_hitpoints
			end
			local s_hs = C.health_slave_state(state, u)
			if type(s_hs) == "table" and type(s_hs.max_hitpoints) == "number" and s_hs.max_hitpoints > 0 then
				return s_hs.max_hitpoints
			end
			return 100
		end

		C._squad_set_hp_any = function(state, u, new_hp)
			if not u or not C.unit_alive(u) or type(new_hp) ~= "number" then return false end
			local ea = rawget(_G, "EntityAux")
			local m_hs = C.health_master_state(state, u)
			if type(m_hs) == "table" then
				if type(ea) == "table" and type(ea.queue_command_master) == "function" then
					local ok = pcall(ea.queue_command_master, u, "health", "set_hitpoints", new_hp)
					if ok then return true end
				end
				m_hs.hitpoints_real = new_hp
				m_hs.hitpoints = math.ceil(new_hp)
				m_hs.dirty = true
				return true
			end
			-- 远端客机：走原版 rpc_set_hitpoints_request
			local em = type(state) == "table" and state.entity_manager or nil
			local hcomp = type(em) == "table" and em.components and em.components.health or nil
			local s_hs = C.health_slave_state(state, u)
			local owner = (type(ea) == "table" and type(ea.owner) == "function" and select(2, pcall(ea.owner, u)))
				or (type(s_hs) == "table" and s_hs.owner_peer_id) or nil
			if type(hcomp) == "table" and type(hcomp.trigger_rpc_event_to) == "function" and owner ~= nil then
				local ok = pcall(hcomp.trigger_rpc_event_to, hcomp, owner, "rpc_set_hitpoints_request", u, nil, nil, new_hp)
				if ok then return true end
			end
			return false
		end

		C._squad_heal_pct_any = function(state, u, pct)
			if not u or not C.unit_alive(u) or pct <= 0 then return false end
			if C._squad_is_dead(state, u) then return false end
			local max_hp = C._squad_max_hp(state, u)
			local m_hs = C.health_master_state(state, u)
			local cur_hp = (type(m_hs) == "table" and (tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints))) or nil
			if cur_hp ~= nil then
				local target = math.min(max_hp, math.max(cur_hp, 0) + max_hp * (pct / 100.0))
				return C._squad_set_hp_any(state, u, target)
			end
			local s_hs = C.health_slave_state(state, u)
			local s_hp = (type(s_hs) == "table" and tonumber(s_hs.hitpoints)) or 0
			local target = math.min(max_hp, math.max(s_hp, 0) + max_hp * (pct / 100.0))
			return C._squad_set_hp_any(state, u, target)
		end

		C._squad_is_explosive_damage = function(dmg_info)
			if type(dmg_info) ~= "table" then return false end
			if dmg_info.is_explosion == true or dmg_info.damage_type == "explosion" then
				return true
			end
			local atk = dmg_info.attacker_unit
			local ea = rawget(_G, "EntityAux")
			if atk and type(ea) == "table" and type(ea.has_component) == "function" and type(C.EXPLOSIVE_COMPS) == "table" then
				for i = 1, #C.EXPLOSIVE_COMPS do
					local ok_c, has = pcall(ea.has_component, atk, C.EXPLOSIVE_COMPS[i])
					if ok_c and has then return true end
				end
			end
			return false
		end

		C._squad_can_knockdown = function(state, unit)
			if not unit or not C.unit_alive(unit) then return false end
			if C._squad_is_dead(state, unit) or C._squad_is_downed(state, unit) then return false end
			if type(C.is_unit_seated) == "function" and C.is_unit_seated(state, unit) then return false end
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.mover) == "function" then
				local ok_m, mv = pcall(U.mover, unit)
				if not (ok_m and mv ~= nil) then return false end
			end
			local cs = type(C.comp_master_state) == "function" and C.comp_master_state(state, "character", unit) or nil
			if type(cs) == "table" then
				if cs.has_extracted then return false end
				if cs.current_carry_unit and C.unit_alive(cs.current_carry_unit) then return false end
				if type(cs.interactor_state) == "table" and cs.interactor_state.busy then return false end
				if type(C.state_name) == "function" and type(C.KNOCKDOWN_FORBIDDEN_STATES) == "table" then
					local sname = C.state_name(cs.current_state)
					if sname and (C.KNOCKDOWN_FORBIDDEN_STATES[sname]
						or (type(C.is_downed_state_name) == "function" and C.is_downed_state_name(sname))) then
						return false
					end
				end
			end
			return true
		end

		-- ============================================================ K23 E161：倒地流血速度倍率
		C._wrap_k23_health_bleed = function(hc)
			if type(hc) ~= "table" or type(hc.update_masters) ~= "function" then return false end
			if rawget(hc, "_hb_ctl_k23_bleed") then return true end
			local orig_um = hc.update_masters
			C._k23_bleed_step = function(entities, mult, changed)
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and C.is_player(u) then
						if changed then
							if C._k23_orig_bleed[u] == nil and type(st.constitution_decay) == "number" then
								C._k23_orig_bleed[u] = st.constitution_decay
							end
							local base = C._k23_orig_bleed[u]
							if type(base) == "number" then
								st.constitution_decay = base * mult
							end
						elseif C._k23_orig_bleed[u] ~= nil then
							st.constitution_decay = C._k23_orig_bleed[u]
							C._k23_orig_bleed[u] = nil
						end
					end
				end
			end
			hc.update_masters = function(self, entities, dt, a1)
				if not C.has_active_params() and next(C._k23_orig_bleed) == nil then
					return orig_um(self, entities, dt, a1)
				end
				local active = (not C.on("no_downed", false))
				local mult = active and C.num("k23_bleed_mult", 1.0, 0.2, 10.0) or 1.0
				local changed = math.abs(mult - 1.0) > 1e-4
				if (changed or next(C._k23_orig_bleed) ~= nil) and type(entities) == "table" then
					pcall(C._k23_bleed_step, entities, mult, changed)
				end
				return orig_um(self, entities, dt, a1)
			end
			hc._hb_ctl_k23_bleed = true
			C.log("装上了：HealthComponent.update_masters (k23_bleed_mult)", "INFO")
			return true
		end

		-- ============================================================ K23 E162：倒地自救模式与起身血量
		C._wrap_k23_self_revive = function(cc)
			if type(cc) ~= "table" or type(cc.command_master) ~= "function" then return false end
			if rawget(cc, "_hb_ctl_k23_self_revive") then return true end
			local orig_cm = cc.command_master
			cc.command_master = function(self, unit, ctx, cmd, arg1, ...)
				if cmd == "modify_get_up_presses" and not C.on("no_downed", false) and C.is_player(unit) then
					local mode = tostring(C.p("k23_self_revive_mode", "vanilla"))
					if mode == "ban" then
						-- 彻底禁止自己拍键爬起，不影响队友扶起与治疗
						return
					end
					if mode == "custom" then
						local need = math.floor(C.num("k23_self_revive_presses", 1, 1, 30) + 0.5)
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" then
							local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
							local reset_t = (type(ci) == "table" and tonumber(ci.get_up_reset_presses_time)) or 1.5
							st.get_up_reset_timer = reset_t
							local cur = (tonumber(st.get_up_presses) or 0) + (tonumber(arg1) or 1)
							st.get_up_presses = cur
							if cur >= need then
								st.get_up_presses = 0
								local state = C.current_game_state()
								local hp_pct = math.floor(C.num("k23_self_revive_hp", 50, 5, 100) + 0.5)
								local target_hp = math.max(1, C._squad_max_hp(state, unit) * (hp_pct / 100.0))
								C._squad_set_hp_any(state, unit, target_hp)
							end
							return
						end
					end
				end
				return orig_cm(self, unit, ctx, cmd, arg1, ...)
			end
			cc._hb_ctl_k23_self_revive = true
			C.log("装上了：CharacterComponent.command_master (k23_self_revive)", "INFO")
			return true
		end

		-- ============================================================ K23 E163：被救持久伤痕
		-- 严禁挂 on_revive（开局首次出生会白扣一层），必须挂 CharacterStateDownedGetUp.on_enter(unit, ctx, ...)
		C._wrap_k23_downed_get_up = function(cls)
			if type(cls) ~= "table" or type(cls.on_enter) ~= "function" then return false end
			if rawget(cls, "_hb_ctl_k23_scar") then return true end
			local orig_oe = cls.on_enter
			cls.on_enter = function(unit_or_self, ctx, ...)
				local ok, r1, r2, r3 = pcall(orig_oe, unit_or_self, ctx, ...)
				if not ok then error(r1, 0) end
				if not C.on("no_downed", false) and C.on("k23_scar_on", false) then
					local u = (C.is_player(unit_or_self) and unit_or_self)
						or (type(ctx) == "table" and ctx.unit)
						or (type(unit_or_self) == "table" and unit_or_self.unit)
						or nil
					if u and C.is_player(u) then
						local state = C.current_game_state()
						local slot = C._squad_slot_of_unit(state, u) or u
						C._k23_scar_stacks[slot] = (C._k23_scar_stacks[slot] or 0) + 1
						if type(bus.apply_unit_hp) == "function" and type(bus.hp_mult) == "function" then
							pcall(bus.apply_unit_hp, state, u, bus.hp_mult(state, u))
						end
					end
				end
				return r1, r2, r3
			end
			cls._hb_ctl_k23_scar = true
			C.log("装上了：CharacterStateDownedGetUp.on_enter (k23_scar)", "INFO")
			return true
		end

		bus.add("hp", "k23_scar", function(state, unit)
			if C.on("no_downed", false) or not C.on("k23_scar_on", false) or not C.is_player(unit) then
				return 1.0
			end
			local slot = C._squad_slot_of_unit(state, unit) or unit
			local stacks = C._k23_scar_stacks[slot] or 0
			if stacks <= 0 then return 1.0 end
			local step = math.floor(C.num("k23_scar_step", 15, 5, 30) + 0.5) / 100.0
			local flr = math.floor(C.num("k23_scar_floor", 25, 10, 50) + 0.5) / 100.0
			return math.max(flr, 1.0 - stacks * step)
		end, function()
			return (not C.on("no_downed", false)) and C.on("k23_scar_on", false)
		end)

		-- ============================================================ K23 E164/E165/E166：队友扶起回血、双方无敌、施救者献血
		C._apply_k23_rescuer_effects = function(state, rescuer, target)
			if C.on("no_downed", false) then return end
			local now = C.now_sec()
			-- E165 救援双方短暂无敌（按单位隔离表，绝不用全局单变量）
			local god_sec = math.floor(C.num("k23_revive_god_sec", 0, 0, 8) + 0.5)
			if god_sec > 0 then
				if rescuer and C.unit_alive(rescuer) then
					C._k23_god_until[rescuer] = math.max(C._k23_god_until[rescuer] or 0, now + god_sec)
				end
				if target and C.unit_alive(target) then
					C._k23_god_until[target] = math.max(C._k23_god_until[target] or 0, now + god_sec)
				end
			end
			-- E166 施救者献血（在施救者本机直接 set_hitpoints 保底留 1 血，绝不走 do_damage）
			local donate = math.floor(C.num("k23_revive_donate_pct", 0, 0, 50) + 0.5)
			if donate > 0 and rescuer and C.unit_alive(rescuer) and not C._squad_is_dead(state, rescuer) then
				local max_hp = C._squad_max_hp(state, rescuer)
				local m_hs = C.health_master_state(state, rescuer)
				local cur = (type(m_hs) == "table" and (tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints))) or max_hp
				local after = math.max(1, cur - max_hp * (donate / 100.0))
				C._squad_set_hp_any(state, rescuer, after)
			end
		end

		C.is_k23_revive_god = function(u)
			if not u then return false end
			local until_t = C._k23_god_until[u]
			return type(until_t) == "number" and until_t > C.now_sec()
		end

		bus.add("damage", "k23_revive_god", function(state, victim, data, comp)
			if type(data) == "table" and data._hb_internal then return 1.0 end
			if C.is_player(victim) and C.is_k23_revive_god(victim) then
				return 0.0
			end
			return 1.0
		end, function()
			return next(C._k23_god_until) ~= nil
		end)

		-- 原版扶人流程：setup_slave 生成 ctx.state.on_interact(interactor_unit) -> interact_action（读条满 1s 执行）
		C._wrap_k23_interact_rescue = function(icc)
			if type(icc) ~= "table" or type(icc.setup_slave) ~= "function" then return false end
			if rawget(icc, "_hb_ctl_k23_rescue") then return true end
			local orig_ss = icc.setup_slave
			icc.setup_slave = function(self, target_unit, ctx, ...)
				local ok, r1, r2, r3 = pcall(orig_ss, self, target_unit, ctx, ...)
				if not ok then error(r1, 0) end
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) == "table" and type(st.on_interact) == "function" and not rawget(st, "_hb_k23_oi_wrapped") then
					local orig_oi = st.on_interact
					st.on_interact = function(interactor_unit, ...)
						local state = C.current_game_state()
						local was_downed = C._squad_is_downed(state, target_unit)
						local res = orig_oi(interactor_unit, ...)
						if was_downed and type(res) == "table" and type(res.interact_action) == "function" then
							local orig_act = res.interact_action
							res.interact_action = function(...)
								local ok_a, a1, a2, a3 = pcall(orig_act, ...)
								if not ok_a then error(a1, 0) end
								pcall(C._apply_k23_rescuer_effects, C.current_game_state(), interactor_unit, target_unit)
								return a1, a2, a3
							end
						end
						return res
					end
					st._hb_k23_oi_wrapped = true
				end
				return r1, r2, r3
			end
			icc._hb_ctl_k23_rescue = true
			C.log("装上了：InteractableCharacterComponent.setup_slave (k23_rescue)", "INFO")
			return true
		end

		-- 被救者本机处理队友扶起 RPC：按真实 max_hitpoints 比例恢复血量并挂载本机无敌
		C._wrap_k23_rpc_revive_hp = function(hc)
			if type(hc) ~= "table" or type(hc.rpc_set_hitpoints_request) ~= "function" then return false end
			if rawget(hc, "_hb_ctl_k23_rpc_hp") then return true end
			local orig_rpc = hc.rpc_set_hitpoints_request
			hc.rpc_set_hitpoints_request = function(self, sender, unit, owner_unit, attacker_unit, new_hp, ...)
				local adj_hp = new_hp
				pcall(function()
					if C.on("no_downed", false) then return end
					if not unit or not C.is_player(unit) then return end
					if owner_unit ~= nil or attacker_unit ~= nil then return end
					if type(new_hp) ~= "number" or new_hp <= 0 then return end
					local state = C.current_game_state()
					if not C._squad_is_downed(state, unit) then return end
					local ally_hp = math.floor(C.num("k23_ally_revive_hp", 75, 20, 100) + 0.5)
					if math.abs(new_hp - 75) < 1e-3 then
						if ally_hp ~= 75 then
							adj_hp = math.max(1, C._squad_max_hp(state, unit) * (ally_hp / 100.0))
						end
						local god_sec = math.floor(C.num("k23_revive_god_sec", 0, 0, 8) + 0.5)
						if god_sec > 0 then
							C._k23_god_until[unit] = math.max(C._k23_god_until[unit] or 0, C.now_sec() + god_sec)
						end
					end
				end)
				return orig_rpc(self, sender, unit, owner_unit, attacker_unit, adj_hp, ...)
			end
			hc._hb_ctl_k23_rpc_hp = true
			C.log("装上了：HealthComponent.rpc_set_hitpoints_request (k23_rescue)", "INFO")
			return true
		end

		-- 护盾无敌拦截（E165：救援无敌期间同时免疫掉盾，踩坑 #7；且放行 E174 唯一医生治疗弹）
		C._wrap_k23_shield_god = function(sc)
			if type(sc) ~= "table" or type(sc.command_master) ~= "function" then return false end
			if rawget(sc, "_hb_ctl_k23_shield_god") then return true end
			local orig_cm = sc.command_master
			sc.command_master = function(self, unit, ctx, cmd, dmg_info, ...)
				if (cmd == "do_damage" or cmd == "damage") then
					if C.is_k23_revive_god(unit) then
						return
					end
					if type(dmg_info) == "table" and C.is_player(unit) and C.on("k24_medic_on", false) then
						local att = dmg_info.owner_unit or dmg_info.attacker_unit or dmg_info.attacker
						if att and att ~= unit and C.is_player(att) then
							local state = C.current_game_state()
							local mslot = C.k24_ensure_medic(state)
							if mslot ~= nil and C._squad_slot_of_unit(state, att) == mslot then
								local guns_only = C.on("k24_medic_guns_on", true)
								local is_exp = C._squad_is_explosive_damage(dmg_info)
								local seated = type(C.is_unit_seated) == "function" and C.is_unit_seated(state, att)
								if (not guns_only) or (not is_exp and not seated) then
									-- 放行不扣盾且不置零 data.power，交由 HealthComponent 转为治疗
									return
								end
							end
						end
					end
				end
				return orig_cm(self, unit, ctx, cmd, dmg_info, ...)
			end
			sc._hb_ctl_k23_shield_god = true
			C.log("装上了：ShieldComponent.command_master (k23_revive_god/k24_medic)", "INFO")
			return true
		end

		-- ============================================================ K23 E167：战吼隔空拉人
		-- 挂 CustomizationComponent.command_master 捕获 "communication_event" = "move" 或 { event = "move" }
		C._wrap_k23_shout = function(cust)
			if type(cust) ~= "table" or type(cust.command_master) ~= "function" then return false end
			if rawget(cust, "_hb_ctl_k23_shout") then return true end
			local orig_cm = cust.command_master
			cust.command_master = function(self, unit, ctx, cmd, arg1, ...)
				local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, cmd, arg1, ...)
				if not ok then error(r1, 0) end
				local ev = (type(arg1) == "table") and arg1.event or arg1
				if cmd == "communication_event" and ev == "move" and not C.on("no_downed", false) then
					pcall(function()
						local rad = math.floor(C.num("k23_shout_r", 0, 0, 16) + 0.5)
						if rad <= 0 then return end
						local state = C.current_game_state()
						if not unit or not C.is_player(unit) or C._squad_is_dead(state, unit) or C._squad_is_downed(state, unit) then
							return
						end
						local now = C.now_sec()
						local cd_until = C._k23_shout_cd_until[unit] or 0
						if now < cd_until then return end
						local upos = C._squad_unit_pos(unit)
						if not upos then return end
						local hp_pct = math.floor(C.num("k23_shout_hp", 50, 20, 100) + 0.5)
						local revived_any = false
						local avs = C.all_alive_avatars(state)
						for i = 1, #avs do
							local ally = avs[i]
							if ally ~= unit and C._squad_is_downed(state, ally) and not C._squad_is_dead(state, ally) then
								local apos = C._squad_unit_pos(ally)
								if apos and C._squad_dist2d(upos, apos) <= rad then
									local target_hp = math.max(1, C._squad_max_hp(state, ally) * (hp_pct / 100.0))
									if C._squad_set_hp_any(state, ally, target_hp) then
										revived_any = true
									end
								end
							end
						end
						if revived_any then
							local cd = math.floor(C.num("k23_shout_cd", 30, 10, 60) + 0.5)
							C._k23_shout_cd_until[unit] = now + cd
						end
					end)
				end
				return r1, r2, r3
			end
			cust._hb_ctl_k23_shout = true
			C.log("装上了：CustomizationComponent.command_master (k23_shout)", "INFO")
			return true
		end

		-- ============================================================ K23 E162 原版拍键起身血量 + 自定义拍数防提前起立 + E168 倒地出屏处决时长
		C._wrap_k23_offscreen = function(cc)
			if type(cc) ~= "table" or type(cc.update_masters) ~= "function" then return false end
			if rawget(cc, "_hb_ctl_k23_offscreen") then return true end
			local orig_um = cc.update_masters
			cc.update_masters = function(self, entities, dt, ...)
				local no_downed = C.on("no_downed", false)
				local off_sec = C.num("k23_offscreen_sec", 4.0, 0.5, 10.0)
				local off_active = (not no_downed) and math.abs(off_sec - 4.0) > 1e-3
				local sr_mode = (not no_downed) and tostring(C.p("k23_self_revive_mode", "vanilla")) or "vanilla"
				local sr_hp_pct = math.floor(C.num("k23_self_revive_hp", 50, 5, 100) + 0.5)
				local sr_need = math.floor(C.num("k23_self_revive_presses", 1, 1, 30) + 0.5)
				local vanilla_hp_active = (not no_downed) and sr_mode == "vanilla" and sr_hp_pct ~= 50
				local custom_guard = (not no_downed) and sr_mode == "custom"

				if type(entities) ~= "table" or (not off_active and not vanilla_hp_active and not custom_guard) then
					return orig_um(self, entities, dt, ...)
				end

				local dtv = (type(dt) == "number" and dt > 0) and dt or 0
				local state = C.current_game_state()
				local saved_tos = {}
				local saved_needed = {}
				local vanilla_downed_ready = {}

				pcall(function()
					for u, ctx in pairs(entities) do
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table" and C.is_player(u) and C._squad_is_downed(state, u) and not C._squad_is_dead(state, u) then
							if off_active then
								local cur_t = tonumber(st.time_outside_screen) or 0
								saved_tos[u] = cur_t
								if off_sec > 4.0 and cur_t > 3.0 then
									st.time_outside_screen = 3.0
								end
							end
							if custom_guard and type(st.get_up_presses_needed) == "number" then
								saved_needed[u] = st.get_up_presses_needed
								st.get_up_presses_needed = math.max(sr_need + 1, 9999)
							elseif vanilla_hp_active then
								local need_n = tonumber(st.get_up_presses_needed) or 10
								if (tonumber(st.get_up_presses) or 0) >= need_n then
									vanilla_downed_ready[u] = true
								end
							end
						end
					end
				end)

				local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)

				for u, orig_n in pairs(saved_needed) do
					local ctx = entities[u]
					if type(ctx) == "table" and type(ctx.state) == "table" then
						ctx.state.get_up_presses_needed = orig_n
					end
				end
				if not ok then error(r1, 0) end

				pcall(function()
					if vanilla_hp_active then
						for u in pairs(vanilla_downed_ready) do
							if C.unit_alive(u) and not C._squad_is_downed(state, u) and not C._squad_is_dead(state, u) then
								local target_hp = math.max(1, C._squad_max_hp(state, u) * (sr_hp_pct / 100.0))
								C._squad_set_hp_any(state, u, target_hp)
							end
						end
					end
					if off_active then
						for u, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" and C.is_player(u) then
								if C._squad_is_downed(state, u) and not C._squad_is_dead(state, u) then
									local cur_t = tonumber(st.time_outside_screen) or 0
									local prev_t = saved_tos[u] or 0
									local outside = (cur_t > prev_t + 1e-5) or (cur_t >= 3.0 and prev_t >= 3.0)
									if outside then
										C._k23_offscreen_acc[u] = (C._k23_offscreen_acc[u] or 0) + dtv
										if C._k23_offscreen_acc[u] >= off_sec then
											C._k23_offscreen_acc[u] = 0
											local m_hs = C.health_master_state(state, u)
											local cons = (type(m_hs) == "table" and tonumber(m_hs.constitution)) or -100
											C._squad_set_hp_any(state, u, cons - 50)
										end
									else
										C._k23_offscreen_acc[u] = 0
									end
								else
									C._k23_offscreen_acc[u] = nil
								end
							end
						end
					end
				end)
				return r1, r2, r3
			end
			cc._hb_ctl_k23_offscreen = true
			C.log("装上了：CharacterComponent.update_masters (k23_self_revive/offscreen)", "INFO")
			return true
		end

		-- ============================================================ K24 公共统计（单人跳过 + 开局 20s 保护）
		C._k24_nearest_ally_dist = function(state, unit)
			if C._squad_player_count(state) < 2 then return nil end
			local upos = C._squad_unit_pos(unit)
			if not upos then return nil end
			local avs = C.all_alive_avatars(state)
			local best = math.huge
			for i = 1, #avs do
				local o = avs[i]
				if o ~= unit and not C._squad_is_dead(state, o) then
					local opos = C._squad_unit_pos(o)
					if opos then
						local d = C._squad_dist2d(upos, opos)
						if d < best then best = d end
					end
				end
			end
			return best < math.huge and best or nil
		end

		C._k24_squad_counts = function(state)
			local total = C._squad_player_count(state)
			if total < 2 then return 0, 0, 0 end
			local standing, downed_or_dead = 0, 0
			for _, p in ipairs(state.players) do
				if type(p) == "table" then
					local go = p.player_go
					local exists = true
					if go and type(go.exists) == "function" then
						local ok, ex = pcall(go.exists, go)
						exists = ok and ex == true
					end
					if exists then
						local av = p.avatar_unit
						if av == nil and go and type(go.get) == "function" then
							local can_get = true
							if type(go.has) == "function" then
								local ok_h, has = pcall(go.has, go, "avatar_unit")
								can_get = ok_h and has == true
							end
							if can_get then
								local ok, v = pcall(go.get, go, "avatar_unit")
								if ok then av = v end
							end
						end
						if av and C.unit_alive(av) and not C._squad_is_dead(state, av) and not C._squad_is_downed(state, av) then
							standing = standing + 1
						else
							downed_or_dead = downed_or_dead + 1
						end
					end
				end
			end
			return total, standing, downed_or_dead
		end

		C._k24_ready_after_grace = function(state)
			if C._squad_player_count(state) < 2 then return false end
			local now = C.now_sec()
			if C._k24_squad_start_t == nil then C._k24_squad_start_t = now end
			-- 如果全员已落地或者已过 20 秒保护期则放行（踩坑 #8）
			local total, standing = C._k24_squad_counts(state)
			if total >= 2 and standing >= total then return true end
			return (now - C._k24_squad_start_t) >= 20.0
		end

		-- ============================================================ K24 E169：贴贴加速与快换弹光环
		C.k24_in_buddy_aura = function(state, unit)
			local r = math.floor(C.num("k24_buddy_r", 0, 0, 12) + 0.5)
			if r <= 0 or not C.is_player(unit) then return false end
			local d = C._k24_nearest_ally_dist(state, unit)
			return d ~= nil and d <= r
		end

		bus.add("speed", "k24_buddy", function(state, unit)
			if not C.k24_in_buddy_aura(state, unit) then return 1.0 end
			local spd = math.floor(C.num("k24_buddy_spd", 20, 0, 40) + 0.5)
			return 1.0 + spd / 100.0
		end, function()
			return math.floor(C.num("k24_buddy_r", 0, 0, 12) + 0.5) > 0
		end)

		-- 武器实例换弹/散热/蓄力额外推进 dt（绝不修改共享 weapon_info，踩坑 #18）
		C._wrap_k24_buddy_weapon = function(cls, name)
			if type(cls) ~= "table" or type(cls.update_masters) ~= "function" then return false end
			if rawget(cls, "_hb_ctl_k24_buddy_reload") then return true end
			local orig_um = cls.update_masters
			local is_beam = (name == "BeamweaponComponent")
			local is_arc = (name == "ArcweaponComponent")
			cls.update_masters = function(self, entities, dt, ...)
				local rad = math.floor(C.num("k24_buddy_r", 0, 0, 12) + 0.5)
				local bonus = math.floor(C.num("k24_buddy_reload", 20, 0, 50) + 0.5)
				if rad > 0 and bonus > 0 and type(entities) == "table" and type(dt) == "number" and dt > 0 then
					local extra_dt = dt * (bonus / 100.0)
					local state = C.current_game_state()
					pcall(function()
						for w_unit, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" then
								local owner = (type(C.weapon_wielder) == "function" and C.weapon_wielder(w_unit))
									or st.wielder or st.owner_unit or st.character_unit
								if owner and C.k24_in_buddy_aura(state, owner) then
									if is_beam then
										if not st.firing_auto and not st.firing_single and type(st.heat) == "number" and st.heat > 0 then
											local disp = tonumber(st.heat_dissipation_per_second) or 0.2
											st.heat = math.max(0, st.heat - disp * extra_dt)
										end
									elseif is_arc then
										if st.charging == true and type(st.heat) == "number" then
											local hps = tonumber(st.heat_per_second) or 0.5
											st.heat = math.min(1, st.heat + hps * extra_dt)
										end
									elseif type(st.reload_time) == "number" and st.reload_time > 0 then
										local nv = math.max(1e-4, st.reload_time - extra_dt)
										if type(self.set_protected) == "function" then
											pcall(self.set_protected, self, st, "reload_time", nv)
										else
											st.reload_time = nv
										end
									end
								end
							end
						end
					end)
				end
				return orig_um(self, entities, dt, ...)
			end
			cls._hb_ctl_k24_buddy_reload = true
			C.log("装上了：" .. name .. ".update_masters (k24_buddy_reload)", "INFO")
			return true
		end

		-- ============================================================ K24 E170：孤狼增伤（真实 damage 总线）
		bus.add("damage", "k24_lone_wolf", function(state, victim, data, comp)
			if type(data) ~= "table" or data._hb_internal then return 1.0 end
			if not C.is_enemy(victim) then return 1.0 end
			local attacker = data.owner_unit or data.attacker_unit
			if not attacker or not C.is_player(attacker) then return 1.0 end
			local start_r = math.floor(C.num("k24_lone_r", 0, 0, 15) + 0.5)
			if start_r <= 0 then return 1.0 end
			local d = C._k24_nearest_ally_dist(state, attacker)
			if d == nil or d <= start_r then return 1.0 end
			local max_pct = math.floor(C.num("k24_lone_dmg", 50, 20, 150) + 0.5)
			local span = math.max(1.0, 22.0 - start_r)
			local frac = math.min(1.0, (d - start_r) / span)
			return 1.0 + frac * (max_pct / 100.0)
		end, function()
			return math.floor(C.num("k24_lone_r", 0, 0, 15) + 0.5) > 0
		end)

		-- ============================================================ K24 E171：人数动态加成（真实 damage 总线）
		bus.add("damage", "k24_squad_count", function(state, victim, data, comp)
			if type(data) ~= "table" or data._hb_internal then return 1.0 end
			if not C.is_enemy(victim) then return 1.0 end
			local attacker = data.owner_unit or data.attacker_unit
			if not attacker or not C.is_player(attacker) or not C._k24_ready_after_grace(state) then return 1.0 end
			local alive_pct = math.floor(C.num("k24_alive_dmg", 0, -30, 30) + 0.5)
			local down_pct = math.floor(C.num("k24_down_dmg", 0, -40, 60) + 0.5)
			if alive_pct == 0 and down_pct == 0 then return 1.0 end
			local _tot, standing, down_dead = C._k24_squad_counts(state)
			local extra_standing = math.max(0, standing - 1)
			local m = 1.0 + extra_standing * (alive_pct / 100.0) + down_dead * (down_pct / 100.0)
			return math.max(0.2, m)
		end, function()
			return math.floor(C.num("k24_alive_dmg", 0, -30, 30) + 0.5) ~= 0
				or math.floor(C.num("k24_down_dmg", 0, -40, 60) + 0.5) ~= 0
		end)

		bus.add("speed", "k24_down_spd", function(state, unit)
			if not C.is_player(unit) or not C._k24_ready_after_grace(state) then return 1.0 end
			local pct = math.floor(C.num("k24_down_spd", 0, 0, 25) + 0.5)
			if pct <= 0 then return 1.0 end
			local _tot, _st, down_dead = C._k24_squad_counts(state)
			return 1.0 + down_dead * (pct / 100.0)
		end, function()
			return math.floor(C.num("k24_down_spd", 0, 0, 25) + 0.5) > 0
		end)

		bus.add("damage", "k24_down_dr", function(state, victim, data, comp)
			if type(data) == "table" and data._hb_internal then return 1.0 end
			if not C.is_player(victim) or not C._k24_ready_after_grace(state) then return 1.0 end
			local pct = math.floor(C.num("k24_down_dr", 0, 0, 30) + 0.5)
			if pct <= 0 then return 1.0 end
			local _tot, _st, down_dead = C._k24_squad_counts(state)
			local dr = math.min(0.75, down_dead * (pct / 100.0))
			return 1.0 - dr
		end, function()
			return math.floor(C.num("k24_down_dr", 0, 0, 30) + 0.5) > 0
		end)

		-- ============================================================ K24 E173：垫底队友扶持光环
		C.k24_underdog_slot = function(state)
			local mode = tostring(C.p("k24_underdog", "off"))
			if mode == "off" or not C._k24_ready_after_grace(state) then return nil end
			if type(state) ~= "table" or type(state.players) ~= "table" then return nil end
			local best_slot, best_val = nil, nil
			if mode == "lowest_kills" then
				local total_kills = 0
				for _, p in ipairs(state.players) do
					if type(p) == "table" then
						local k = (type(p.stats) == "table" and tonumber(p.stats.kills)) or tonumber(p.kills) or 0
						total_kills = total_kills + k
					end
				end
				if total_kills <= 0 then return nil end
			end
			for idx, p in ipairs(state.players) do
				if type(p) == "table" then
					if mode == "most_deaths" then
						local d = C._k24_deaths_by_slot[idx] or 0
						if d > 0 and (best_val == nil or d > best_val) then
							best_val = d
							best_slot = idx
						end
					elseif mode == "lowest_kills" then
						local k = (type(p.stats) == "table" and tonumber(p.stats.kills)) or tonumber(p.kills) or 0
						if best_val == nil or k < best_val then
							best_val = k
							best_slot = idx
						end
					end
				end
			end
			return best_slot
		end

		bus.add("damage", "k24_underdog_dr", function(state, victim, data, comp)
			if type(data) == "table" and data._hb_internal then return 1.0 end
			if not C.is_player(victim) then return 1.0 end
			local us = C.k24_underdog_slot(state)
			if us == nil or C._squad_slot_of_unit(state, victim) ~= us then return 1.0 end
			local dr = math.floor(C.num("k24_underdog_dr", 25, 0, 50) + 0.5) / 100.0
			return 1.0 - math.min(0.75, dr)
		end, function()
			return tostring(C.p("k24_underdog", "off")) ~= "off"
		end)

		bus.add("speed", "k24_underdog_spd", function(state, unit)
			if not C.is_player(unit) then return 1.0 end
			local us = C.k24_underdog_slot(state)
			if us == nil or C._squad_slot_of_unit(state, unit) ~= us then return 1.0 end
			local spd = math.floor(C.num("k24_underdog_spd", 20, 0, 35) + 0.5) / 100.0
			return 1.0 + spd
		end, function()
			return tostring(C.p("k24_underdog", "off")) ~= "off"
		end)

		-- 战备/增援冷却加速（E171 倒地减 CD + E173 垫底减 CD）
		C._wrap_k24_inventory_cd = function(inv)
			if type(inv) ~= "table" or type(inv.update_masters) ~= "function" then return false end
			if rawget(inv, "_hb_ctl_k24_cd") then return true end
			local orig_um = inv.update_masters
			C._k24_inv_cd_step = function(entities, dt)
				local state = C.current_game_state()
				if not C._k24_ready_after_grace(state) then return end
				local down_cd = math.floor(C.num("k24_down_cd", 0, 0, 25) + 0.5)
				local ud_mode = tostring(C.p("k24_underdog", "off"))
				local ud_cd = (ud_mode ~= "off") and math.floor(C.num("k24_underdog_cd", 30, 0, 50) + 0.5) or 0
				if down_cd <= 0 and ud_cd <= 0 then return end
				local _tot, _st, down_dead = C._k24_squad_counts(state)
				local ud_slot = (ud_cd > 0) and C.k24_underdog_slot(state) or nil
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and C.is_player(u) then
						local bonus = 0
						if down_cd > 0 and down_dead > 0 then
							bonus = bonus + down_dead * (down_cd / 100.0)
						end
						if ud_slot ~= nil and C._squad_slot_of_unit(state, u) == ud_slot then
							bonus = bonus + (ud_cd / 100.0)
						end
						if bonus > 0 and type(st.stratagems) == "table" then
							local extra = dt * math.min(2.0, bonus)
							for _, sslot in ipairs(st.stratagems) do
								if type(sslot) == "table" and type(sslot.cooldown_timer) == "number" and sslot.cooldown_timer > 0 then
									sslot.cooldown_timer = math.max(0, sslot.cooldown_timer - extra)
								end
							end
						end
					end
				end
			end
			inv.update_masters = function(self, entities, dt, a1)
				if not C.has_active_params() then
					return orig_um(self, entities, dt, a1)
				end
				local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, a1)
				if not ok then error(r1, 0) end
				if type(entities) == "table" and type(dt) == "number" and dt > 0 then
					pcall(C._k24_inv_cd_step, entities, dt)
				end
				return r1, r2, r3
			end
			inv._hb_ctl_k24_cd = true
			C.log("装上了：InventoryComponent.update_masters (k24_cd)", "INFO")
			return true
		end

		-- 追踪阵亡数按槽位（踩坑 #20：兼容原版 avatar_unit 与 player 表）
		C._wrap_k24_player_death = function(sg)
			if type(sg) ~= "table" or type(sg.on_player_death) ~= "function" then return false end
			if rawget(sg, "_hb_ctl_k24_deaths") then return true end
			local orig_pd = sg.on_player_death
			sg.on_player_death = function(self, arg, ...)
				pcall(function()
					if type(self) ~= "table" or type(self.players) ~= "table" or arg == nil then return end
					local slot = C._squad_slot_of_unit(self, arg)
					local key_u = nil
					if slot ~= nil then
						key_u = arg
					else
						for idx, p in ipairs(self.players) do
							if p == arg then
								slot = idx
								break
							end
						end
					end
					if slot ~= nil then
						if key_u == nil or not C._k24_counted_dead_unit[key_u] then
							C._k24_deaths_by_slot[slot] = (C._k24_deaths_by_slot[slot] or 0) + 1
							if key_u ~= nil then C._k24_counted_dead_unit[key_u] = true end
						end
					end
				end)
				return orig_pd(self, arg, ...)
			end
			sg._hb_ctl_k24_deaths = true
			C.log("装上了：StateGame.on_player_death (k24_underdog)", "INFO")
			return true
		end

		-- ============================================================ K24 E174 唯一医生 & E172 友伤击飞
		-- 全端一致选人：基于本局同步 mission_seed + 当前有效槽位确定性哈希（避免主客机各自抽出不同医生）
		C.k24_ensure_medic = function(state)
			if not C.on("k24_medic_on", false) or C._squad_player_count(state) < 2 then
				C._k24_medic_slot = nil
				return nil
			end
			if C._k24_medic_slot ~= nil then return C._k24_medic_slot end
			if not C._k24_ready_after_grace(state) then return nil end
			local slots = {}
			for idx, p in ipairs(state.players) do
				if type(p) == "table" then
					local exists = true
					if p.player_go and type(p.player_go.exists) == "function" then
						local ok, ex = pcall(p.player_go.exists, p.player_go)
						exists = ok and ex == true
					end
					if exists then
						slots[#slots + 1] = idx
					end
				end
			end
			if #slots < 2 then return nil end
			local seed = tonumber(state.mission_seed)
				or (type(state.generated_level) == "table" and tonumber(state.generated_level.seed))
				or 20261205
			local h = math.abs(math.floor(seed))
			for i = 1, #slots do
				h = (h * 31 + slots[i] * 17) % 2147483647
			end
			local pick = slots[(h % #slots) + 1]
			C._k24_medic_slot = pick
			return pick
		end

		C._apply_k24_ff_push = function(state, att, unit)
			local push = math.floor(C.num("k24_ff_push", 0, 0, 25) + 0.5)
			if push <= 0 then return end
			local now = C.now_sec()
			local cd_until = C._k24_ff_push_cd[unit] or 0
			if now < cd_until then return end
			if not C._squad_can_knockdown(state, unit) then return end
			local cd = C.num("k24_ff_push_cd", 1.2, 0.5, 3.0)
			C._k24_ff_push_cd[unit] = now + cd
			local p_att = C._squad_unit_pos(att)
			local p_tgt = C._squad_unit_pos(unit)
			local dx, dy = 1, 0
			if p_att and p_tgt then
				local vx = (p_tgt.x or p_tgt[1] or 0) - (p_att.x or p_att[1] or 0)
				local vy = (p_tgt.y or p_tgt[2] or 0) - (p_att.y or p_att[2] or 0)
				local len = math.sqrt(vx * vx + vy * vy)
				if len > 1e-4 then dx, dy = vx / len, vy / len end
			end
			local ea = rawget(_G, "EntityAux")
			if type(ea) == "table" and type(ea.queue_command_master) == "function" then
				local V3 = rawget(_G, "Vector3")
				local imp = (type(V3) == "function" or (type(V3) == "table" and getmetatable(V3) and getmetatable(V3).__call))
					and V3(dx * push, dy * push, math.max(3.0, push * 0.35))
					or { dx * push, dy * push, math.max(3.0, push * 0.35) }
				pcall(ea.queue_command_master, unit, "mover", "impulse", imp)
				if C.on("k24_ff_knockdown_on", false) then
					pcall(ea.queue_command_master, unit, "character", "do_knockdown")
				end
			end
		end

		C._k24_ff_pre = function(self, unit, ctx, cmd, dmg_info)
			if type(dmg_info) ~= "table" or dmg_info._hb_internal or not C.is_player(unit) then
				return nil
			end
			local ea = rawget(_G, "EntityAux")
			local state = C.current_game_state()
			if cmd == "request_do_damage" then
				local att = dmg_info.owner_unit or dmg_info.attacker_unit
				if att and att ~= unit and C.is_player(att) then
					if C.on("k24_medic_on", false) then
						local mslot = C.k24_ensure_medic(state)
						if mslot ~= nil and C._squad_slot_of_unit(state, att) == mslot then
							local guns_only = C.on("k24_medic_guns_on", true)
							local seated = type(C.is_unit_seated) == "function" and C.is_unit_seated(state, att)
							local ok_gun = (not guns_only) or (C._k24_medic_remote_ok[att] ~= false and not seated)
							if ok_gun then
								local raw_dmg = tonumber(dmg_info.damage_hitpoints) or 0
								local pct = math.floor(C.num("k24_medic_pct", 65, 30, 100) + 0.5)
								local hs = (type(ctx) == "table" and ctx.state) or C.health_master_state(state, unit)
								if type(hs) == "table" and type(hs.requested_damage) == "table" then
									hs.requested_damage[att] = nil
								end
								if raw_dmg > 0 then
									local max_hp = C._squad_max_hp(state, unit)
									local cur = (type(hs) == "table" and (tonumber(hs.hitpoints_real) or tonumber(hs.hitpoints))) or 0
									C._squad_set_hp_any(state, unit, math.min(max_hp, cur + raw_dmg * (pct / 100.0)))
								end
								return "abort"
							end
						end
					end
					C._apply_k24_ff_push(state, att, unit)
				end
			elseif cmd == "do_damage" or cmd == "damage" then
				local att = dmg_info.owner_unit or dmg_info.attacker_unit or dmg_info.attacker or dmg_info.damage_dealer or dmg_info.instigator
				if att and att ~= unit and C.is_player(att) then
					-- E174 唯一医生：医生枪械打队友转回血
					if C.on("k24_medic_on", false) then
						local mslot = C.k24_ensure_medic(state)
						if mslot ~= nil and C._squad_slot_of_unit(state, att) == mslot then
							local guns_only = C.on("k24_medic_guns_on", true)
							local is_exp = C._squad_is_explosive_damage(dmg_info)
							local seated = type(C.is_unit_seated) == "function" and C.is_unit_seated(state, att)
							local is_remote_att = (not dmg_info.ignore_authoritative)
								and type(ea) == "table" and type(ea.owned) == "function"
								and (select(2, pcall(ea.owned, att)) == false)
							if (not guns_only) or (not is_exp and not seated) then
								if is_remote_att then
									-- 远端医生在 request_do_damage 权威结算统一回血，此处跳过预测避免双倍回血与误扣血
									C._k24_medic_remote_ok[att] = true
									return "abort"
								end
								local base_dmg = tonumber(dmg_info.power) or tonumber(dmg_info.damage) or tonumber(dmg_info.amount) or 0
								local dt_mul = (type(dmg_info.delta_time) == "number" and dmg_info.delta_time > 0) and dmg_info.delta_time or 1.0
								local raw_dmg = base_dmg * dt_mul
								local pct = math.floor(C.num("k24_medic_pct", 65, 30, 100) + 0.5)
								if raw_dmg > 0 then
									local max_hp = C._squad_max_hp(state, unit)
									local m_hs = C.health_master_state(state, unit)
									local cur = (type(m_hs) == "table" and (tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints))) or 0
									C._squad_set_hp_any(state, unit, math.min(max_hp, cur + raw_dmg * (pct / 100.0)))
								end
								return "abort"
							elseif is_remote_att then
								C._k24_medic_remote_ok[att] = false
							end
						end
					end
					-- E172 友伤击飞与击倒（判未坐车/危险状态 + 单目标冷却防激光 60Hz 定墙）
					C._apply_k24_ff_push(state, att, unit)
				end
			end
			return nil
		end

		C._wrap_k24_ff_hooks = function(hc)
			if type(hc) ~= "table" or type(hc.command_master) ~= "function" then return false end
			if rawget(hc, "_hb_ctl_k24_ff") then return true end
			bus.on_health_cmd("controls_k24_ff", {
				order = 340,
				cmds = { do_damage = true, request_do_damage = true, damage = true },
				active = C.has_active_params,
				pre = C._k24_ff_pre,
			}, hc)
			hc._hb_ctl_k24_ff = true
			C.log("装上了：HealthComponent.command_master (k24_ff/medic)", "INFO")
			return true
		end

		-- ============================================================ K24 E175：双人鱼跃击掌
		-- 挂 CharacterStateDodge.on_enter(unit, ctx) + CharacterComponent.command_slave("animation_event", "roll_forward")
		C._wrap_k24_dodge_state = function(cls)
			if type(cls) ~= "table" or type(cls.on_enter) ~= "function" then return false end
			if rawget(cls, "_hb_ctl_k24_highfive") then return true end
			local orig_oe = cls.on_enter
			cls.on_enter = function(unit_or_self, ctx, a3, a4, a5)
				if C.has_active_params() then
					local u = (C.is_player(unit_or_self) and unit_or_self)
						or (type(ctx) == "table" and ctx.unit)
						or (type(unit_or_self) == "table" and unit_or_self.unit)
						or nil
					if u and C.is_player(u) then
						C._k24_dodge_until[u] = C.now_sec() + 0.45
					end
				end
				return orig_oe(unit_or_self, ctx, a3, a4, a5)
			end
			cls._hb_ctl_k24_highfive = true
			C.log("装上了：CharacterStateDodge.on_enter (k24_highfive)", "INFO")
			return true
		end

		C._wrap_k24_dodge_slave = function(cc)
			if type(cc) ~= "table" or type(cc.command_slave) ~= "function" then return false end
			if rawget(cc, "_hb_ctl_k24_dodge_slave") then return true end
			local orig_cs = cc.command_slave
			cc.command_slave = function(self, unit, ctx, cmd, ev, a6)
				if cmd == "animation_event" and ev == "roll_forward" and C.has_active_params() and unit and C.is_player(unit) then
					C._k24_dodge_until[unit] = C.now_sec() + 0.45
				end
				return orig_cs(self, unit, ctx, cmd, ev, a6)
			end
			cc._hb_ctl_k24_dodge_slave = true
			C.log("装上了：CharacterComponent.command_slave (k24_highfive)", "INFO")
			return true
		end

		C.step_k24_highfive = function(state)
			if not C.on("k24_highfive_on", false) then return false end
			if type(state) ~= "table" or state.is_server ~= true then return false end
			if C._squad_player_count(state) < 2 then return false end
			local now = C.now_sec()
			if now < (C._k24_highfive_cd_until or 0) then return false end
			local trig_r = C.num("k24_highfive_r", 2.2, 1.5, 3.5)
			local avs = C.all_alive_avatars(state)
			local divers = {}
			for i = 1, #avs do
				local u = avs[i]
				local du = C._k24_dodge_until[u]
				if type(du) == "number" and du >= now and not C._squad_is_dead(state, u) and not C._squad_is_downed(state, u) then
					local p = C._squad_unit_pos(u)
					if p then divers[#divers + 1] = { u = u, p = p } end
				end
			end
			if #divers < 2 then return false end
			for i = 1, #divers do
				for j = i + 1, #divers do
					local d = C._squad_dist2d(divers[i].p, divers[j].p)
					if d <= trig_r then
						local cd = math.floor(C.num("k24_highfive_cd", 5, 3, 15) + 0.5)
						C._k24_highfive_cd_until = now + cd
						local p1, p2 = divers[i].p, divers[j].p
						local mid = {
							((p1.x or p1[1] or 0) + (p2.x or p2[1] or 0)) * 0.5,
							((p1.y or p1[2] or 0) + (p2.y or p2[2] or 0)) * 0.5,
							((p1.z or p1[3] or 0) + (p2.z or p2[3] or 0)) * 0.5,
						}
						-- 仅伤敌军 + 眩晕，合法 power 表，绝不调 do_explosion 防炸死队友（踩坑 #15）
						local dmg = math.floor(C.num("k24_highfive_dmg", 300, 100, 800) + 0.5)
						local em = state.entity_manager
						if type(em) == "table" and type(em.get_slave_entities) == "function" then
							local ok_e, enemies = pcall(em.get_slave_entities, em, "enemy")
							if ok_e and type(enemies) == "table" then
								local ea = rawget(_G, "EntityAux")
								for eu in pairs(enemies) do
									if C.unit_alive(eu) and not C._squad_is_dead(state, eu) then
										local ep = C._squad_unit_pos(eu)
										if ep and C._squad_dist2d(mid, ep) <= 7.0 then
											local dtab = {
												power = dmg,
												armorpiercing = true,
												angle_incidence = 0,
												angle_hit = 0,
												owner_unit = divers[i].u,
												attacker_unit = divers[i].u,
												_hb_internal = true,
											}
											if type(ea) == "table" then
												local is_master = type(ea.has_component_master) == "function"
													and select(2, pcall(ea.has_component_master, eu, "health")) == true
												if is_master and type(ea.queue_command_master) == "function" then
													pcall(ea.queue_command_master, eu, "health", "do_damage", dtab)
													pcall(ea.queue_command_master, eu, "status", "add_status", "flashbang_stun")
												elseif type(ea.queue_command) == "function" then
													pcall(ea.queue_command, eu, "health", "do_damage", dtab)
													pcall(ea.queue_command, eu, "status", "add_status", "flashbang_stun")
												elseif type(ea.queue_command_master) == "function" then
													pcall(ea.queue_command_master, eu, "health", "do_damage", dtab)
													pcall(ea.queue_command_master, eu, "status", "add_status", "flashbang_stun")
												end
											end
										end
									end
								end
							end
						end
						-- 双方回血
						local heal_pct = math.floor(C.num("k24_highfive_heal", 35, 10, 60) + 0.5)
						C._squad_heal_pct_any(state, divers[i].u, heal_pct)
						C._squad_heal_pct_any(state, divers[j].u, heal_pct)
						return true
					end
				end
			end
			return false
		end

		-- ============================================================ HUD 提示（唯一医生 / 垫底扶持）
		bus.hud_add("k24_squad_roles", 240, function(state, now)
			if C._squad_player_count(state) < 2 then return nil end
			local lines = {}
			if C.on("k24_medic_on", false) then
				local ms = C.k24_ensure_medic(state)
				if ms ~= nil then
					lines[#lines + 1] = { string.format("唯一医生：P%d", ms), C._squad_color(255, 120, 245, 160) }
				end
			end
			if tostring(C.p("k24_underdog", "off")) ~= "off" then
				local us = C.k24_underdog_slot(state)
				if us ~= nil then
					lines[#lines + 1] = { string.format("垫底扶持：P%d", us), C._squad_color(255, 130, 210, 255) }
				end
			end
			return #lines > 0 and lines or nil
		end)

		-- ============================================================ 生命周期：幂等补装 & 跨局清理
		C.install_squad_hooks = function()
			C._wrap_k23_health_bleed(rawget(_G, "HealthComponent"))
			C._wrap_k23_rpc_revive_hp(rawget(_G, "HealthComponent"))
			C._wrap_k23_self_revive(rawget(_G, "CharacterComponent"))
			C._wrap_k23_downed_get_up(rawget(_G, "CharacterStateDownedGetUp"))
			C._wrap_k23_interact_rescue(rawget(_G, "InteractableCharacterComponent"))
			C._wrap_k23_shield_god(rawget(_G, "ShieldComponent"))
			C._wrap_k23_shout(rawget(_G, "CustomizationComponent"))
			C._wrap_k23_offscreen(rawget(_G, "CharacterComponent"))
			C._wrap_k24_dodge_slave(rawget(_G, "CharacterComponent"))
			C._wrap_k24_buddy_weapon(rawget(_G, "FirearmComponent"), "FirearmComponent")
			C._wrap_k24_buddy_weapon(rawget(_G, "LauncherComponent"), "LauncherComponent")
			C._wrap_k24_buddy_weapon(rawget(_G, "BeamweaponComponent"), "BeamweaponComponent")
			C._wrap_k24_buddy_weapon(rawget(_G, "FlameweaponComponent"), "FlameweaponComponent")
			C._wrap_k24_buddy_weapon(rawget(_G, "ArcweaponComponent"), "ArcweaponComponent")
			C._wrap_k24_inventory_cd(rawget(_G, "InventoryComponent"))
			C._wrap_k24_player_death(rawget(_G, "StateGame"))
			C._wrap_k24_ff_hooks(rawget(_G, "HealthComponent"))
			C._wrap_k24_dodge_state(rawget(_G, "CharacterStateDodge"))
		end

		C.reset_squad = function()
			C._k23_orig_bleed = {}
			C._k23_scar_stacks = {}
			C._k23_god_until = {}
			C._k23_shout_cd_until = {}
			C._k23_offscreen_acc = {}
			C._k24_deaths_by_slot = {}
			C._k24_counted_dead_unit = {}
			C._k24_ff_push_cd = {}
			C._k24_dodge_until = {}
			C._k24_highfive_cd_until = 0
			C._k24_medic_slot = nil
			C._k24_medic_remote_ok = {}
			C._k24_medic_pick_start = nil
			C._k24_squad_start_t = nil
		end

		C.tick_squad = function(state, dt)
			local dtv = (type(dt) == "number" and dt > 0) and dt or 0
			C._squad_hook_acc = (C._squad_hook_acc or 1.0) + dtv
			if C._squad_hook_acc >= 1.0 then
				C._squad_hook_acc = 0
				C.install_squad_hooks()
			end
			if C._idle_skip and C._idle_skip("squad") then return end
			if type(state) ~= "table" or state.generated_level == nil then return end
			if C._k24_squad_start_t == nil then C._k24_squad_start_t = C.now_sec() end
			-- 垫底扶持阵亡计数双保险（仅当 k24_underdog 开启时扫描，避免关闭时每帧遍历玩家）
			if tostring(C.p("k24_underdog", "off")) ~= "off" and type(state.players) == "table" then
				for idx, p in ipairs(state.players) do
					if type(p) == "table" then
						local av = p.avatar_unit
						if av == nil and p.player_go and type(p.player_go.get) == "function" then
							local can_get = true
							if type(p.player_go.has) == "function" then
								local ok_h, has = pcall(p.player_go.has, p.player_go, "avatar_unit")
								can_get = ok_h and has == true
							end
							if can_get then
								local ok, v = pcall(p.player_go.get, p.player_go, "avatar_unit")
								if ok then av = v end
							end
						end
						if av and C.unit_alive(av) and C._squad_is_dead(state, av) and not C._k24_counted_dead_unit[av] then
							C._k24_counted_dead_unit[av] = true
							C._k24_deaths_by_slot[idx] = (C._k24_deaths_by_slot[idx] or 0) + 1
						end
					end
				end
			end
			C.step_k24_highfive(state)
		end

		bus.on_tick("controls_squad", C.tick_squad)
		bus.on_reset("controls_squad", C.reset_squad)
	end
end
