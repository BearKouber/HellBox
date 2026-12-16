-- HellBox 控件游戏侧 K04～K06（hellbox_controls_action.lua，2026-12-04 批次 2 C/D 部分）
-- 共用全局 HellBoxControls 表：K04（冲刺体力/极速/回复/耗尽断冲刺、加减速惯性、永不停步、冲刺野蛮冲撞、匍匐速度/转身、换弹/开火移速与换弹转身）+ K05（禁鱼跃/落地硬直/连扑、鱼跃自动换弹散热、鱼跃无敌帧、跳包距离/滞空/二段、切枪耗时、读条交互耗时）+ K06（近战冲击波、太刀横扫、近战命中强控）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	C._ram_cd = C._ram_cd or {}
	C._ram_prune_acc = C._ram_prune_acc or 0
	C._act_jump_active_fn = C._act_jump_active_fn or nil
	C._k06_shock_cd = C._k06_shock_cd or {}
	C._k06_shock_prune_acc = C._k06_shock_prune_acc or 0
	C._k06_shock_depth = C._k06_shock_depth or 0
	C._k06_shock_queue = C._k06_shock_queue or {}
	C._k06_melee_active_fn = C._k06_melee_active_fn or nil
	C.SABER_UNIT_PATH = "equipment/wep_saber_01"

	-- K04 E019 永不停步自动暂停状态表（坐车/倒地/死亡/撤离/过场/读条交互/终端/搓战备/地图/对话/搬运/跳包/鱼跃/匍匐）
	C.NEVER_STOP_PAUSED_STATES = {
		CharacterStateSeated = true,
		CharacterStateDead = true,
		CharacterStateExtract = true,
		CharacterStateCutscene = true,
		CharacterStateSleep = true,
		CharacterStateTeleport = true,
		CharacterStateKnockedDown = true,
		CharacterStateInteract = true,
		CharacterStateInteractObjective = true,
		CharacterStateStratagems = true,
		CharacterStateMap = true,
		CharacterStateDialogue = true,
		CharacterStateCarry = true,
		CharacterStateJump = true,
		CharacterStateDodge = true,
		CharacterStateCrawl = true,
	}

	-- K04 E022 开火状态表（原版 CharacterComponent L439/L582 的 4 个 Fire 状态）
	C.FIRE_MOVE_STATES = {
		CharacterStateFire = true,
		CharacterStateWalkFire = true,
		CharacterStateAimFire = true,
		CharacterStateAimWalkFire = true,
	}

	-- K04 E020 大型/重甲敌人判定表（与 custom_modifiers.lua L198-205 及原版 settings.heavy 对齐）
	C.HEAVY_ENEMY_NAMES = {
		bug_boss = true,
		bug_tank = true,
		bug_tank_heavy = true,
		bug_impaler = true,
		bug_warrior_commander = true,
		cyborg_boss = true,
		cyborg_hulk = true,
		cyborg_ifv = true,
		cyborg_warlord = true,
		cyborg_siege_mech = true,
		illuminate_boss = true,
		illuminate_illusionist = true,
		illuminate_obelisk = true,
		illuminate_council_member = true,
	}

	C.HEAVY_ENEMY_TYPES = {
		bug_boss = true,
		bug_tank = true,
		bug_impaler = true,
		cyborg_boss = true,
		cyborg_hulk = true,
		cyborg_ifv = true,
		cyborg_warlord = true,
		illuminate_boss = true,
		illuminate_illusionist = true,
		illuminate_obelisk = true,
	}

	-- ============================================================ 公共辅助（K04/K05）
	C.get_unit_settings = function(u)
		if not u or not C.unit_alive(u) then return nil end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) ~= "table" or type(lsm.get_settings_by_unit) ~= "function" then return nil end
		local ok, s = pcall(lsm.get_settings_by_unit, lsm, u)
		return (ok and type(s) == "table") and s or nil
	end

	C.is_heavy_enemy = function(a1, a2)
		local state = (a2 ~= nil) and a1 or C.current_game_state()
		local u = (a2 ~= nil) and a2 or a1
		if not u or not C.unit_alive(u) then return false end
		local s = C.get_unit_settings(u)
		if type(s) == "table" then
			if s.heavy == true then return true end
			local ei = s.enemy_info
			if type(ei) == "table" then
				if ei.enemy_name and C.HEAVY_ENEMY_NAMES[ei.enemy_name] then return true end
				if ei.enemy_type and C.HEAVY_ENEMY_TYPES[ei.enemy_type] then return true end
				return false
			end
		end
		local es = C.comp_slave_state(state, "enemy", u) or C.comp_master_state(state, "enemy", u)
		if type(es) == "table" and type(es.settings) == "table" then
			if es.settings.heavy == true then return true end
			local ei = es.settings.enemy_info
			if type(ei) == "table" then
				if ei.enemy_name and C.HEAVY_ENEMY_NAMES[ei.enemy_name] then return true end
				if ei.enemy_type and C.HEAVY_ENEMY_TYPES[ei.enemy_type] then return true end
				return false
			end
		end
		local base_hp = (type(bus.unit_hp_base) == "function") and bus.unit_hp_base(state, u) or nil
		if type(base_hp) ~= "number" then
			local _, max_hp = C.get_hp_numbers(state, u)
			base_hp = max_hp or 0
		end
		return base_hp >= 800
	end

	C.apply_status_any = function(state, target, tpl_name, attacker, owner)
		if not target or not C.unit_alive(target) or type(tpl_name) ~= "string" then return false end
		local sts = rawget(_G, "StatusTemplateSettings")
		if type(sts) ~= "table" or type(sts[tpl_name]) ~= "table" then return false end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then return false end
		if type(ea.has_component) == "function" then
			local ok_h, has = pcall(ea.has_component, target, "status")
			if not (ok_h and has) then return false end
		end
		local is_master = false
		if type(ea.has_component_master) == "function" then
			local ok_m, hm = pcall(ea.has_component_master, target, "status")
			is_master = (ok_m and hm == true)
		elseif type(ea.owned) == "function" then
			local ok_o, ow = pcall(ea.owned, target)
			is_master = (ok_o and ow == true)
		end
		if is_master then
			if type(ea.queue_command_master) == "function" then
				local ok_q = pcall(ea.queue_command_master, target, "status", "add_status", {
					status_effect = tpl_name,
					attacker_unit = attacker,
					owner_unit = owner,
				})
				return ok_q == true
			end
			return false
		end
		-- 非本机主端：走原版 StatusComponent.rpc_add_status_request 发给目标主端
		local em = type(state) == "table" and state.entity_manager or nil
		local sc = type(em) == "table" and type(em.components) == "table" and em.components.status or nil
		if type(sc) == "table" and type(sc.trigger_rpc_event_to) == "function" and type(ea.owner) == "function" then
			local ok_o, owner_peer = pcall(ea.owner, target)
			if ok_o and owner_peer ~= nil then
				local ok_r = pcall(sc.trigger_rpc_event_to, sc, owner_peer, "rpc_add_status_request", target, tpl_name, attacker, owner)
				return ok_r == true
			end
		end
		return false
	end

	C.is_in_state = function(st_val, global_name)
		if st_val == nil then return false end
		local cls = rawget(_G, global_name)
		return (cls ~= nil and st_val == cls) or C.state_name(st_val) == global_name
	end

	C.is_local_master_char = function(state, unit, cs_hint)
		if not unit or not C.is_player(unit) then return nil end
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) == "table" then return cs end
		if type(cs_hint) == "table" then
			local ea = rawget(_G, "EntityAux")
			if type(ea) == "table" and type(ea.owned) == "function" then
				local ok_o, ow = pcall(ea.owned, unit)
				if ok_o and ow == true then return cs_hint end
			else
				return cs_hint
			end
		end
		return nil
	end

	C.is_move_input_active = function(cs)
		local mv = type(cs) == "table" and type(cs.input) == "table" and cs.input.movement or nil
		if type(mv) ~= "table" then return false end
		local mx = tonumber(mv.x) or 0
		local my = tonumber(mv.y) or 0
		return (mx * mx + my * my) > 0.0001
	end

	-- ============================================================ K04 E017 冲刺体力、回复、极速与耗尽自动断冲刺
	-- 原版依据：
	-- - unknown_4d817700197e8ee5.lua L12 (sprint_stamina=5)
	-- - lua__components__character_component.lua L617-619 (非冲刺且非近战时回体力)
	-- - lua__character_states__character_substate_sprint.lua L14, L78-88 (原版体力耗尽钳至 0.01 不自动断冲刺)
	C.add_ci_override("k04_sprint_stamina", function(ci, state)
		local stam = C.num("k04_sprint_stamina", 5.0, 0.5, 15.0)
		if math.abs(stam - 5.0) <= 1e-4 then
			return nil
		end
		return { sprint_stamina = stam }
	end)

	C.add_cc_post("k04_stamina", function(cc_self, entities, dt, state)
		local step_dt = (type(dt) == "number" and dt > 0) and dt or 0
		local inf_on = C.on("k04_inf_stamina_on", false)
		local stam_cfg = C.num("k04_sprint_stamina", 5.0, 0.5, 15.0)
		local stam_custom = math.abs(stam_cfg - 5.0) > 1e-4
		local regen_mult = C.num("k04_stamina_regen", 1.0, 0.50, 5.00)
		local exhaust_on = C.on("k04_exhaust_stop_on", false)
		local reload_zero = C.num("k04_reload_speed", 1.0, 0.0, 1.50) <= 1e-4
		local jump_charges_on = math.floor(C.num("k05_jump_charges", 1, 1, 2) + 0.5) >= 2 and not C.on("jump_inf", false)

		for u, ctx in pairs(entities) do
			local st = type(ctx) == "table" and ctx.state or nil
			if type(st) == "table" and C.is_player(u) then
				if not jump_charges_on and st._hb_ctl_jump_seq ~= nil then
					st._hb_ctl_jump_seq = nil
				end
				local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
				local orig_max = (type(ci) == "table" and tonumber(C.orig_value(ci, "sprint_stamina"))) or 5.0
				local eff_max = stam_custom and stam_cfg or orig_max
				local in_sprint = C.is_in_state(st.current_substate, "CharacterSubstateSprint")
				local in_melee = C.is_in_state(st.current_state, "CharacterStateMelee")

				-- E022 站定换弹（0%）：防止正在冲刺时进换弹或换弹期间偷切冲刺
				if reload_zero and C.is_in_state(st.current_state, "CharacterStateReload")
					and in_sprint and st.sprint_state ~= "done" then
					st.sprint_state = "done"
				end

				local cur = tonumber(st.sprint_stamina)
				if cur ~= nil then
					if inf_on then
						st.sprint_stamina = eff_max
						st._hb_ctl_exhausted = nil
					else
						if cur > eff_max then
							cur = eff_max
							st.sprint_stamina = cur
						end
						if math.abs(regen_mult - 1.0) > 1e-4 and step_dt > 0 and not in_sprint and not in_melee then
							if regen_mult > 1.0 then
								cur = math.min(eff_max, cur + (regen_mult - 1.0) * step_dt)
								st.sprint_stamina = cur
							else
								local prev = st._hb_ctl_stam_last
								if type(prev) == "number" then
									local gained = cur - prev
									if gained > 1e-6 and gained <= step_dt * 1.5 + 1e-4 then
										cur = C.clamp(prev + gained * regen_mult, 0, eff_max)
										st.sprint_stamina = cur
									end
								end
							end
						end
						if exhaust_on and not st.infinite_stamina then
							if in_sprint and st.sprint_state == "sprint" and cur <= 0.01 + 1e-4 then
								st.sprint_state = "done"
								st._hb_ctl_exhausted = true
							elseif st._hb_ctl_exhausted then
								local rec_th = math.min(0.5, eff_max * 0.25)
								if cur >= rec_th - 1e-4 then
									st._hb_ctl_exhausted = nil
								end
							end
						else
							st._hb_ctl_exhausted = nil
						end
					end
					st._hb_ctl_stam_last = st.sprint_stamina
				end
			end
		end
	end)

	bus.add("speed", "k04_sprint_speed", function(state, unit)
		local mult = C.num("k04_sprint_speed", 1.0, 0.80, 1.80)
		if math.abs(mult - 1.0) <= 1e-4 then return 1.0 end
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) == "table" and C.is_in_state(cs.current_substate, "CharacterSubstateSprint") then
			return mult
		end
		return 1.0
	end, function()
		return math.abs(C.num("k04_sprint_speed", 1.0, 0.80, 1.80) - 1.0) > 1e-4
	end)

	-- 扩展 K03 的 C.should_block_sprint：叠加 E017 体力耗尽喘气锁 + E022 0% 站定换弹防冲刺偷跑
	if not C._act_sprint_block_wrapped then
		local orig_sbs = C.should_block_sprint
		C.should_block_sprint = function(state, unit)
			if type(orig_sbs) == "function" and orig_sbs(state, unit) then
				return true
			end
			if not unit or not C.is_player(unit) then return false end
			local cs = C.comp_master_state(state, "character", unit)
			if type(cs) ~= "table" then return false end
			if C.on("k04_exhaust_stop_on", false) and not C.on("k04_inf_stamina_on", false)
				and not cs.infinite_stamina and cs._hb_ctl_exhausted == true then
				return true
			end
			if C.num("k04_reload_speed", 1.0, 0.0, 1.50) <= 1e-4
				and C.is_in_state(cs.current_state, "CharacterStateReload") then
				return true
			end
			return false
		end
		C._act_sprint_block_wrapped = true
	end

	-- ============================================================ K04 E018 加减速惯性
	-- 原版依据：lua__components__mover_component.lua L67-69 (100/100/nil), L525-530 (acceleration/deceleration/deceleration_sideward)
	C.step_k04_inertia = function(state)
		if type(state) ~= "table" then return end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end
		local inertia = C.num("k04_inertia", 1.0, 0.05, 2.00)
		local active = math.abs(inertia - 1.0) > 1e-4
		local NIL = C._nil_sentinel

		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local m_mv = C.comp_master_state(state, "mover", u)
				if type(m_mv) == "table" then
					if not active then
						if m_mv._hb_ctl_inertia_managed then
							local cur_a = m_mv.acceleration
							local cur_d = m_mv.deceleration
							local cur_s = m_mv.deceleration_sideward
							if type(m_mv._hb_ctl_acc_orig) == "number" and m_mv._hb_ctl_acc_set ~= nil
								and type(cur_a) == "number" and math.abs(cur_a - m_mv._hb_ctl_acc_set) <= 1e-4 then
								if math.abs(cur_a - m_mv._hb_ctl_acc_orig) > 1e-4 then
									pcall(ea.queue_command_master, u, "mover", "acceleration", m_mv._hb_ctl_acc_orig)
								end
							end
							if type(m_mv._hb_ctl_dec_orig) == "number" and m_mv._hb_ctl_dec_set ~= nil
								and type(cur_d) == "number" and math.abs(cur_d - m_mv._hb_ctl_dec_set) <= 1e-4 then
								if math.abs(cur_d - m_mv._hb_ctl_dec_orig) > 1e-4 then
									pcall(ea.queue_command_master, u, "mover", "deceleration", m_mv._hb_ctl_dec_orig)
								end
							end
							if m_mv._hb_ctl_decs_orig ~= nil then
								local same_last = (m_mv._hb_ctl_decs_set == NIL and cur_s == nil)
									or (type(m_mv._hb_ctl_decs_set) == "number" and type(cur_s) == "number" and math.abs(cur_s - m_mv._hb_ctl_decs_set) <= 1e-4)
								if same_last then
									local orig_s = (m_mv._hb_ctl_decs_orig == NIL) and nil or m_mv._hb_ctl_decs_orig
									if cur_s ~= orig_s then
										pcall(ea.queue_command_master, u, "mover", "deceleration_sideward", orig_s)
									end
								end
							end
							m_mv._hb_ctl_inertia_managed = nil
							m_mv._hb_ctl_acc_orig = nil
							m_mv._hb_ctl_acc_set = nil
							m_mv._hb_ctl_dec_orig = nil
							m_mv._hb_ctl_dec_set = nil
							m_mv._hb_ctl_decs_orig = nil
							m_mv._hb_ctl_decs_set = nil
						end
					elseif not C.is_unit_seated(state, u) then
						local cur_a = tonumber(m_mv.acceleration) or 100
						local cur_d = tonumber(m_mv.deceleration) or 100
						local cur_s = m_mv.deceleration_sideward

						if not m_mv._hb_ctl_inertia_managed then
							m_mv._hb_ctl_acc_orig = cur_a
							m_mv._hb_ctl_dec_orig = cur_d
							m_mv._hb_ctl_decs_orig = (cur_s == nil) and NIL or cur_s
						else
							if m_mv._hb_ctl_acc_set ~= nil and math.abs(cur_a - m_mv._hb_ctl_acc_set) > 1e-4 then
								m_mv._hb_ctl_acc_orig = cur_a
							end
							if m_mv._hb_ctl_dec_set ~= nil and math.abs(cur_d - m_mv._hb_ctl_dec_set) > 1e-4 then
								m_mv._hb_ctl_dec_orig = cur_d
							end
							local same_s = (m_mv._hb_ctl_decs_set == NIL and cur_s == nil)
								or (type(m_mv._hb_ctl_decs_set) == "number" and type(cur_s) == "number" and math.abs(cur_s - m_mv._hb_ctl_decs_set) <= 1e-4)
							if not same_s then
								m_mv._hb_ctl_decs_orig = (cur_s == nil) and NIL or cur_s
							end
						end

						local want_a = (m_mv._hb_ctl_acc_orig or 100) * inertia
						local want_d = (m_mv._hb_ctl_dec_orig or 100) * inertia
						local want_s = (m_mv._hb_ctl_decs_orig ~= NIL and type(m_mv._hb_ctl_decs_orig) == "number")
							and (m_mv._hb_ctl_decs_orig * inertia) or nil

						if math.abs(cur_a - want_a) > 1e-4 then
							pcall(ea.queue_command_master, u, "mover", "acceleration", want_a)
						end
						if math.abs(cur_d - want_d) > 1e-4 then
							pcall(ea.queue_command_master, u, "mover", "deceleration", want_d)
						end
						if want_s == nil then
							if cur_s ~= nil then
								pcall(ea.queue_command_master, u, "mover", "deceleration_sideward", nil)
							end
						elseif type(cur_s) ~= "number" or math.abs(cur_s - want_s) > 1e-4 then
							pcall(ea.queue_command_master, u, "mover", "deceleration_sideward", want_s)
						end

						m_mv._hb_ctl_acc_set = want_a
						m_mv._hb_ctl_dec_set = want_d
						m_mv._hb_ctl_decs_set = (want_s == nil) and NIL or want_s
						m_mv._hb_ctl_inertia_managed = true
					end
				end
			end
		end
	end

	-- ============================================================ K04 E019 永不停步（贪吃蛇）
	-- 原版依据：
	-- - lua__components__mover_component.lua L262-286 (constant_movement 沿 forward 以 wanted_move_speed 持续移动), L563 (constant_movement 命令)
	-- - lua__character_states__character_state_idle.lua L15 (Idle 下 wanted_move_speed = move_speed_jog)
	-- - lua__character_states__character_substate_sprint.lua L145 & character_state_dodge.lua L96 (退出冲刺/鱼跃清回 false，需每帧重申)
	C.is_never_stop_paused = function(state, u, cs)
		if type(cs) ~= "table" then return true end
		if C.is_unit_seated(state, u) or C.is_unit_dead(state, u) or C.is_unit_downed(state, u) then
			return true
		end
		local sname = C.state_name(cs.current_state)
		if sname and (C.NEVER_STOP_PAUSED_STATES[sname] or C.is_downed_state_name(sname)) then
			return true
		end
		if cs.carry_is_map == true or cs.has_extracted == true then return true end
		if cs.current_carry_unit and C.unit_alive(cs.current_carry_unit) then return true end
		if type(cs.interactor_state) == "table" and cs.interactor_state.busy == true then return true end
		return false
	end

	C._sync_never_stop_unit = function(state, u, cs, on)
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then return end
		local m_mv = (type(cs) == "table" and type(cs.mover_state) == "table" and cs.mover_state)
			or C.comp_master_state(state, "mover", u)
		if type(m_mv) ~= "table" then return end

		if on and type(cs) == "table" and not C.is_never_stop_paused(state, u, cs) then
			pcall(ea.queue_command_master, u, "mover", "constant_movement", true)
			m_mv._hb_ctl_const_move_owned = true
		elseif m_mv._hb_ctl_const_move_owned then
			local vanilla_owns = type(cs) == "table" and (
				C.is_in_state(cs.current_substate, "CharacterSubstateSprint")
				or C.is_in_state(cs.current_state, "CharacterStateDodge")
			)
			if not vanilla_owns then
				pcall(ea.queue_command_master, u, "mover", "constant_movement", false)
			end
			m_mv._hb_ctl_const_move_owned = nil
		end
	end

	C.add_cc_post("k04_never_stop", function(cc_self, entities, dt, state)
		local on = C.on("k04_never_stop_on", false)
		for u, ctx in pairs(entities) do
			local st = type(ctx) == "table" and ctx.state or nil
			if type(st) == "table" and C.is_player(u) then
				local m_mv = type(st.mover_state) == "table" and st.mover_state or C.comp_master_state(state, "mover", u)
				if on or (type(m_mv) == "table" and m_mv._hb_ctl_const_move_owned) then
					C._sync_never_stop_unit(state, u, st, on)
				end
			end
		end
	end)

	C.step_k04_never_stop = function(state)
		if type(state) ~= "table" then return end
		local on = C.on("k04_never_stop_on", false)
		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local cs = C.comp_master_state(state, "character", u)
				local m_mv = (type(cs) == "table" and type(cs.mover_state) == "table" and cs.mover_state)
					or C.comp_master_state(state, "mover", u)
				if on or (type(m_mv) == "table" and m_mv._hb_ctl_const_move_owned) then
					C._sync_never_stop_unit(state, u, cs, on)
				end
			end
		end
	end

	bus.add("speed", "k04_never_stop_min", function(state, unit)
		if not C.on("k04_never_stop_on", false) then return 1.0 end
		local ratio = C.num("k04_never_stop_min", 1.0, 0.50, 1.00)
		if ratio >= 1.0 - 1e-4 then return 1.0 end
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) ~= "table" or C.is_never_stop_paused(state, unit, cs) then return 1.0 end
		if C.is_in_state(cs.current_state, "CharacterStateIdle") and not C.is_move_input_active(cs) then
			return ratio
		end
		return 1.0
	end, function()
		return C.on("k04_never_stop_on", false) and C.num("k04_never_stop_min", 1.0, 0.50, 1.00) < 1.0 - 1e-4
	end)

	-- ============================================================ K04 E020 冲刺野蛮冲撞（仅眩晕；眩晕时长与推开已按 1.4 节裁减）
	-- 原版依据：
	-- - lua__settings__status_settings.lua L89-94 ("flashbang_stun")
	-- - lua__components__status_component.lua L272-277 (add_status) & L423-433 (rpc_add_status_request)
	-- - 仅在动手的潜兵为本机主端时触发，非本机主端敌人走原版 rpc_add_status_request
	C.step_k04_ram = function(state, dt)
		if type(state) ~= "table" or not C.on("k04_ram_on", false) then return end
		local sts = rawget(_G, "StatusTemplateSettings")
		if type(sts) ~= "table" or type(sts.flashbang_stun) ~= "table" then return end
		local em = state.entity_manager
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then return end
		local U = rawget(_G, "Unit")
		local Q = rawget(_G, "Quaternion")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then return end

		local now = C.now_sec()
		C._ram_prune_acc = (C._ram_prune_acc or 0) + (tonumber(dt) or 0)
		if C._ram_prune_acc >= 5.0 then
			C._ram_prune_acc = 0
			for eu, t_exp in pairs(C._ram_cd) do
				if t_exp <= now or not C.unit_alive(eu) then
					C._ram_cd[eu] = nil
				end
			end
		end

		local enemies = nil
		for _, u in ipairs(C.all_alive_avatars(state)) do
			if C.is_player(u) then
				local cs = C.comp_master_state(state, "character", u)
				if type(cs) == "table" and C.is_in_state(cs.current_substate, "CharacterSubstateSprint")
					and not C.is_unit_dead(state, u) and not C.is_unit_downed(state, u) and not C.is_unit_seated(state, u) then
					local ok_p, up = pcall(U.world_position, u, 0)
					if ok_p and up then
						local fx, fy = 0, 1
						if type(U.world_rotation) == "function" and type(Q) == "table" and type(Q.forward) == "function" then
							local ok_r, ur = pcall(U.world_rotation, u, 0)
							if ok_r and ur then
								local ok_f, fwd = pcall(Q.forward, ur)
								if ok_f and fwd then
									local fl = math.sqrt((fwd.x or 0) * (fwd.x or 0) + (fwd.y or 0) * (fwd.y or 0))
									if fl > 1e-4 then
										fx, fy = (fwd.x or 0) / fl, (fwd.y or 0) / fl
									end
								end
							end
						end

						if enemies == nil then
							local ok_e, res_e = pcall(em.get_slave_entities, em, "enemy")
							enemies = (ok_e and type(res_e) == "table") and res_e or {}
						end

						for eu, ectx in pairs(enemies) do
							if eu ~= u and C.unit_alive(eu) and C.is_enemy(eu) and not C.is_player(eu)
								and (C._ram_cd[eu] or 0) <= now
								and not C.is_unit_dead(state, eu) and not C.is_heavy_enemy(eu) then
								local ok_ep, ep = pcall(U.world_position, eu, 0)
								if ok_ep and ep then
									local dx = (ep.x or 0) - (up.x or 0)
									local dy = (ep.y or 0) - (up.y or 0)
									local d2 = dx * dx + dy * dy
									local es = (type(ectx) == "table" and type(ectx.settings) == "table") and ectx.settings or C.get_unit_settings(eu)
									local erad = (type(es) == "table" and tonumber(es.unit_radius)) or 0
									local reach = 1.2 + math.min(0.6, math.max(0, erad) * 0.5)
									if d2 <= reach * reach then
										local in_front = true
										if d2 > 1e-6 then
											local dot = (dx * fx + dy * fy) / math.sqrt(d2)
											in_front = (dot >= 0.25)
										end
										if in_front then
											C._ram_cd[eu] = now + 1.2
											C.apply_status_any(state, eu, "flashbang_stun", u, u)
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ K04 E021 匍匐速度 / 转身 & E022 换弹/开火移速与换弹转身
	-- 原版依据：
	-- - lua__components__character_component.lua L402-405 (StateMachine/SubstateMachine.update 先于 L559-597 读 forced_rotation_speed),
	--   L437-441 (Reload 与 Fire 状态), L559-587 (rotation_speed / rotation_speed_crawl / turn_speed_reload), L1234 (爬速动画截断 1.5)
	-- - lua__character_states__character_state_crawl.lua (独立于 CharacterStateDownedCrawl)
	bus.add("speed", "k04_crawl_speed", function(state, unit)
		local mult = C.num("k04_crawl_speed", 1.0, 0.50, 4.00)
		if math.abs(mult - 1.0) <= 1e-4 then return 1.0 end
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) == "table" and C.is_in_state(cs.current_state, "CharacterStateCrawl") then
			return mult
		end
		return 1.0
	end, function()
		return math.abs(C.num("k04_crawl_speed", 1.0, 0.50, 4.00) - 1.0) > 1e-4
	end)

	bus.add("speed", "k04_reload_speed", function(state, unit)
		local mult = C.num("k04_reload_speed", 1.0, 0.0, 1.50)
		if math.abs(mult - 1.0) <= 1e-4 then return 1.0 end
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) == "table" and C.is_in_state(cs.current_state, "CharacterStateReload") then
			return mult
		end
		return 1.0
	end, function()
		return math.abs(C.num("k04_reload_speed", 1.0, 0.0, 1.50) - 1.0) > 1e-4
	end)

	bus.add("speed", "k04_fire_speed", function(state, unit)
		local mult = C.num("k04_fire_speed", 1.0, 0.0, 1.50)
		if math.abs(mult - 1.0) <= 1e-4 then return 1.0 end
		local cs = C.comp_master_state(state, "character", unit)
		if type(cs) == "table" then
			local sname = C.state_name(cs.current_state)
			if (sname and C.FIRE_MOVE_STATES[sname])
				or (sname == "CharacterStateCarry" and cs.carry_is_firing == true) then
				return mult
			end
		end
		return 1.0
	end, function()
		return math.abs(C.num("k04_fire_speed", 1.0, 0.0, 1.50) - 1.0) > 1e-4
	end)

	C._wrap_substate_update = function(cssm)
		if type(cssm) ~= "table" or type(cssm.update) ~= "function" then return false end
		if rawget(cssm, "_hb_ctl_act_cssm_upd") then return true end
		local orig_upd = cssm.update
		cssm.update = function(unit, ctx, dt, comp, ...)
			local r = { orig_upd(unit, ctx, dt, comp, ...) }
			local st = type(ctx) == "table" and ctx.state or nil
			if type(st) == "table" and st.forced_rotation_speed == nil and C.is_player(unit) then
				local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
				if C.is_in_state(st.current_state, "CharacterStateCrawl") then
					local k = C.num("k04_crawl_turn", 1.0, 1.0, 10.0)
					if k > 1.0 + 1e-4 then
						local r_crawl = (type(ci) == "table" and tonumber(C.orig_value(ci, "rotation_speed_crawl"))) or 0.2
						if C.is_finite(r_crawl) and r_crawl > 0 and r_crawl < 1 then
							st.forced_rotation_speed = math.pow(r_crawl, k)
						end
					end
				elseif C.is_in_state(st.current_state, "CharacterStateReload") then
					local k_rt = C.num("k04_reload_turn", 1.0, 0.10, 1.00)
					if k_rt < 1.0 - 1e-4 then
						local r_base
						if C.is_in_state(st.current_substate, "CharacterSubstateSprint") then
							r_base = (type(ci) == "table" and tonumber(ci.rotation_speed_sprint)) or 0.05
						else
							r_base = (type(ci) == "table" and tonumber(ci.rotation_speed)) or 0.0005
						end
						local one_minus = 1.0 - C.clamp(r_base, 0.0, 1.0)
						local cw = st.current_weapon
						if cw and C.unit_alive(cw) then
							local ea = rawget(_G, "EntityAux")
							if type(ea) == "table" and type(ea.state_interface) == "function" then
								local ok_w, ws = pcall(ea.state_interface, cw, "weapon")
								if ok_w and type(ws) == "table" and C.is_finite(ws.turn_speed_reload) then
									one_minus = one_minus * ws.turn_speed_reload
								end
							end
						end
						one_minus = one_minus * k_rt
						st.forced_rotation_speed = C.clamp(1.0 - one_minus, 0.0, 0.9999)
					end
				end
			end
			return unpack(r, 1, table.maxn(r))
		end
		cssm._hb_ctl_act_cssm_upd = true
		C.log("装上了：CharacterSubstateMachine.update (crawl/reload turn)", "INFO")
		return true
	end

	-- ============================================================ K05 E023 允许鱼跃、落地硬直与硬直期可立即再扑
	-- 原版依据：
	-- - unknown_4d817700197e8ee5.lua L7, L17 (dive_duration=0.8, dive_recovery_duration=1)
	-- - lua__character_states__character_state_dodge.lua L4-106 & character_state_crawl.lua L19-40
	-- - lua__character_states__character_state_teleport.lua L83-84 (禁扑时从 Teleport 退回 Idle 防卡死)
	C.add_ci_override("k05_dive_recovery", function(ci, state)
		if not C.on("k05_dive_on", true) then return nil end
		local rec = C.num("k05_dive_recovery", 1.0, 0.05, 2.00)
		if math.abs(rec - 1.0) <= 1e-4 then
			return nil
		end
		return { dive_recovery_duration = math.max(0.05, rec) }
	end)

	C._wrap_dive_block = function(csm)
		if type(csm) ~= "table" or type(csm.change_state) ~= "function" then return false end
		if rawget(csm, "_hb_ctl_act_csm") then return true end
		local orig_cs = csm.change_state
		csm.change_state = function(unit, ctx, next_state, ...)
			if not C.on("k05_dive_on", true) and C.is_in_state(next_state, "CharacterStateDodge")
				and C.is_player(unit) then
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) == "table" and C.is_in_state(st.current_state, "CharacterStateTeleport") then
					local idle = rawget(_G, "CharacterStateIdle")
					if idle ~= nil then
						return orig_cs(unit, ctx, idle, ...)
					end
				end
				return
			end
			return orig_cs(unit, ctx, next_state, ...)
		end
		csm._hb_ctl_act_csm = true
		C.log("装上了：CharacterStateMachine.change_state (no_dive)", "INFO")
		return true
	end

	C._try_k05_chain_dive = function(unit, ctx, comp, is_dodge_state)
		if not C.on("k05_dive_on", true) or not C.on("k05_dive_chain_on", false) then return false end
		if not C.is_player(unit) or type(ctx) ~= "table" or type(ctx.state) ~= "table" then return false end
		local st = ctx.state
		if st.new_state ~= nil or st.new_substate ~= nil or st.dive_get_up ~= true then return false end
		if type(st.input) ~= "table" or st.input.dodge ~= true then return false end
		if type(st.health_state) == "table" and (st.health_state.is_dead or st.health_state.is_downed) then
			return false
		end
		local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
		local dive_dur = (type(ci) == "table" and tonumber(C.orig_value(ci, "dive_duration"))) or 0.8
		if type(st.dive_timer) ~= "number" or st.dive_timer <= dive_dur then return false end

		local csm = rawget(_G, "CharacterStateMachine")
		local cc = rawget(_G, "CharacterComponent")
		if type(cc) == "table" and type(cc.can_jump) == "function" then
			local ok_j, can_j = pcall(cc.can_jump, cc, unit)
			local csj = rawget(_G, "CharacterStateJump")
			if ok_j and can_j == true and type(csm) == "table" and type(csm.change_state) == "function" and csj ~= nil then
				csm.change_state(unit, ctx, csj)
				return true
			end
		end

		local vx, vy = 0, 0
		if type(st.mover_state) == "table" and type(st.mover_state.velocity) == "table" then
			vx = tonumber(st.mover_state.velocity.x) or 0
			vy = tonumber(st.mover_state.velocity.y) or 0
		end
		st.initial_move_speed = math.sqrt(vx * vx + vy * vy)

		local dodge = rawget(_G, "CharacterStateDodge")
		if type(dodge) ~= "table" then return false end
		if not is_dodge_state then
			if type(csm) == "table" and type(csm.change_state) == "function" then
				csm.change_state(unit, ctx, dodge)
				return true
			end
			return false
		end
		if type(dodge.on_exit) == "function" then
			local ok_ex, err_ex = pcall(dodge.on_exit, unit, ctx, dodge, comp)
			if not ok_ex then C.log_limited("k05_chain_exit", err_ex) end
		end
		if type(dodge.on_enter) == "function" then
			local ok_en, err_en = pcall(dodge.on_enter, unit, ctx, dodge, nil, comp)
			if not ok_en then C.log_limited("k05_chain_enter", err_en) end
			return ok_en == true
		end
		return false
	end

	C._wrap_chain_dive = function()
		local dodge = rawget(_G, "CharacterStateDodge")
		if type(dodge) == "table" and type(dodge.update) == "function" and not rawget(dodge, "_hb_ctl_act_dodge_upd") then
			local orig_du = dodge.update
			dodge.update = function(unit, ctx, dt, comp, ...)
				local r = { orig_du(unit, ctx, dt, comp, ...) }
				local ok, err = pcall(C._try_k05_chain_dive, unit, ctx, comp, true)
				if not ok then C.log_limited("k05_chain_dodge", err) end
				return unpack(r, 1, table.maxn(r))
			end
			dodge._hb_ctl_act_dodge_upd = true
			C.log("装上了：CharacterStateDodge.update (chain_dive)", "INFO")
		end

		local crawl = rawget(_G, "CharacterStateCrawl")
		if type(crawl) == "table" and type(crawl.update) == "function" and not rawget(crawl, "_hb_ctl_act_crawl_upd") then
			local orig_cu = crawl.update
			crawl.update = function(unit, ctx, dt, comp, ...)
				local r = { orig_cu(unit, ctx, dt, comp, ...) }
				local ok, err = pcall(C._try_k05_chain_dive, unit, ctx, comp, false)
				if not ok then C.log_limited("k05_chain_crawl", err) end
				return unpack(r, 1, table.maxn(r))
			end
			crawl._hb_ctl_act_crawl_upd = true
			C.log("装上了：CharacterStateCrawl.update (chain_dive)", "INFO")
		end
	end

	-- ============================================================ K05 E024 鱼跃自动换弹 / 激光散热（含扣备弹）
	-- 原版依据：
	-- - lua__components__firearm_component.lua L506-516 (set_ammo 含 infinite_mags，assisted_reload 走 ammo_backpack)
	-- - lua__components__flameweapon_component.lua L529-537 (set_ammo)
	-- - lua__components__launcher_component.lua L503-511 (set_ammo)
	-- - lua__components__beamweapon_component.lua L141-202, L415-423 (绝不对激光传 num_rounds 给 set_ammo，直接清零 heat)
	-- - 显式跳过 arcweapon / meleeweapon / throwable_weapon / healbeam
	C._handle_k05_dive_reload = function(unit, ctx)
		if not C.on("k05_dive_on", true) or not C.on("k05_dive_reload_on", false) then return false end
		local state = C.current_game_state()
		local cs = C.is_local_master_char(state, unit, type(ctx) == "table" and ctx.state or nil)
		if type(cs) ~= "table" then return false end

		local inv = cs.inventory_state or C.comp_master_state(state, "inventory", unit)
		local wu = cs.current_weapon or (type(inv) == "table" and inv.current_weapon) or nil
		if not wu or not C.unit_alive(wu) then return false end

		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.has_component) ~= "function" then return false end
		local function has_c(u, c)
			local ok_c, res = pcall(ea.has_component, u, c)
			return ok_c and res == true
		end
		if has_c(wu, "arcweapon") or has_c(wu, "meleeweapon") or has_c(wu, "throwable_weapon") or has_c(wu, "healbeam") then
			return false
		end

		local cost_on = C.on("k05_dive_reload_cost_on", true)

		-- 1) 激光武器（beamweapon）：清零热量；若已过热且开扣备弹，消耗 1 块散热芯（无芯不清）
		if has_c(wu, "beamweapon") then
			local ws = C.comp_master_state(state, "beamweapon", wu)
			if type(ws) ~= "table" then return false end
			local heat = tonumber(ws.heat) or 0
			local overheated = (heat >= 1.0 - 1e-4) or (ws.overheated == true)
			if heat <= 1e-4 and not overheated then return false end
			if overheated and cost_on then
				local cur_m = tonumber(ws.num_mags) or 0
				if cur_m <= 0 then return false end
				if type(ea.queue_command_master) == "function" then
					pcall(ea.queue_command_master, wu, "beamweapon", "set_ammo", { num_mags = cur_m - 1 })
				else
					ws.num_mags = cur_m - 1
				end
			end
			ws.heat = 0
			ws.overheated = false
			return true
		end

		-- 2) 实弹 / 喷火 / 发射器（firearm / flameweapon / launcher）
		local cname = nil
		if has_c(wu, "firearm") then
			cname = "firearm"
		elseif has_c(wu, "flameweapon") then
			cname = "flameweapon"
		elseif has_c(wu, "launcher") then
			cname = "launcher"
		end
		if not cname then return false end

		local ws = C.comp_master_state(state, cname, wu)
		if type(ws) ~= "table" then return false end
		local wi = type(ws.weapon_info) == "table" and ws.weapon_info or nil
		if type(wi) == "table" and wi.not_reloadable == true then return false end

		local cap = tonumber(ws.magazine_capacity) or (type(wi) == "table" and tonumber(wi.magazine_capacity)) or 0
		local rounds = tonumber(ws.rounds) or 0
		if cap <= 0 or rounds >= cap - 1e-4 then return false end

		local assisted = (ws.assisted_reload == true)
		local mags_max = tonumber(ws.magazines_max) or (type(wi) == "table" and tonumber(wi.magazines_max)) or 0
		local cur_mags = tonumber(ws.num_mags) or 0
		local inf_mags = (ws.infinite_mags == true) or (ws.infinite_ammo == true)

		local payload = { num_rounds = cap }
		if cname == "firearm" then
			payload.infinite_mags = ws.infinite_mags
		end

		if assisted then
			if cost_on and not inf_mags then
				local bp = type(inv) == "table" and inv.backpack or nil
				if not bp or not C.unit_alive(bp) or not has_c(bp, "ammo_backpack") then return false end
				local req_item = (type(ws.attributes) == "table" and ws.attributes.self_reload_required_item)
					or (type(wi) == "table" and type(wi.attributes) == "table" and wi.attributes.self_reload_required_item)
					or nil
				local U = rawget(_G, "Unit")
				if req_item ~= nil and type(U) == "table" and type(U.is_a) == "function" then
					local ok_isa, matched = pcall(U.is_a, bp, req_item)
					if not (ok_isa and matched == true) then return false end
				end
				local bs = C.comp_master_state(state, "ammo_backpack", bp)
				if type(bs) ~= "table" or (tonumber(bs.num_uses) or 0) <= 0 then return false end
				if type(ea.queue_command_master) == "function" then
					pcall(ea.queue_command_master, bp, "ammo_backpack", "backpack_used")
				end
			end
		else
			-- 一次性不可换弹武器（如 EAT-17：magazines_max==0 且无备弹且非无限）跳过
			if mags_max <= 0 and cur_mags <= 0 and not inf_mags then
				return false
			end
			if cost_on and not inf_mags then
				if cur_mags <= 0 then return false end
				payload.num_mags = cur_mags - 1
			end
		end

		if type(ea.queue_command_master) == "function" then
			pcall(ea.queue_command_master, wu, cname, "set_ammo", payload)
		end
		if type(ea.queue_command_slave) == "function" then
			pcall(ea.queue_command_slave, wu, cname, "reload_done")
		end
		return true
	end

	C._wrap_dodge_reload = function(dodge)
		if type(dodge) ~= "table" or type(dodge.on_enter) ~= "function" then return false end
		if rawget(dodge, "_hb_ctl_act_dodge_enter") then return true end
		local orig_enter = dodge.on_enter
		dodge.on_enter = function(unit, ctx, ...)
			local r = { orig_enter(unit, ctx, ...) }
			local ok, err = pcall(C._handle_k05_dive_reload, unit, ctx)
			if not ok then C.log_limited("k05_dive_reload", err) end
			return unpack(r, 1, table.maxn(r))
		end
		dodge._hb_ctl_act_dodge_enter = true
		C.log("装上了：CharacterStateDodge.on_enter (dive_reload)", "INFO")
		return true
	end

	-- ============================================================ K05 E025 鱼跃无敌帧（伤害总线贡献者）
	-- 原版依据：
	-- - lua__character_states__character_state_dodge.lua L23, L49 (dive_timer，严格判定 CharacterStateDodge，绝不看 is_dodging)
	-- - lua__settings__network_object_settings.lua L149-200 (current_state/dive_timer 不同步，故仅受害者主端可判，远端预测端按原版)
	bus.add("damage", "k05_dive_iframe", function(state, victim, data, comp)
		if type(data) == "table" and data._hb_internal then return 1.0 end
		if not C.on("k05_dive_on", true) then return 1.0 end
		local iframe = C.num("k05_dive_iframe", 0.0, 0.0, 0.80)
		if iframe <= 1e-4 then return 1.0 end
		if not C.is_player(victim) then return 1.0 end
		local cs = C.comp_master_state(state, "character", victim)
		if type(cs) ~= "table" then return 1.0 end
		if C.is_in_state(cs.current_state, "CharacterStateDodge")
			and type(cs.dive_timer) == "number" and cs.dive_timer <= iframe + 1e-6 then
			return 0.0
		end
		return 1.0
	end, function()
		return C.on("k05_dive_on", true) and C.num("k05_dive_iframe", 0.0, 0.0, 0.80) > 1e-4
	end)

	-- ============================================================ K05 E026 跳包最大距离、滞空时长与连续二段跳
	-- 原版依据：
	-- - mod/src/hellbox_jump_fix.lua (调用 HellBoxControls.jump_max_dist / jump_air_time，并按 12/max_dist 补偿燃料)
	-- - lua__components__inventory_component.lua L567-570 (jumped -> ammo_backpack backpack_used)
	-- - lua__components__ammo_backpack_component.lua L56-65 (float_num_uses / num_uses / set_uses)
	-- - unknown_9cbde02739652f12.lua L33-38, L74 (uses_per_unit=0.2/0.1, num_uses_max=60)
	C.jump_max_dist = function()
		return math.floor(C.num("k05_jump_dist", 12, 8, 24) + 0.5)
	end

	C.jump_air_time = function()
		return 1.4 * C.num("k05_jump_air", 1.0, 0.70, 1.80)
	end

	C._get_unit_jumppack = function(state, unit)
		local inv = C.comp_master_state(state, "inventory", unit) or C.comp_slave_state(state, "inventory", unit)
		local bp = type(inv) == "table" and inv.backpack or nil
		if not bp or not C.unit_alive(bp) then return nil, nil end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.has_component) == "function" then
			local ok_h, has = pcall(ea.has_component, bp, "ammo_backpack")
			if not (ok_h and has) then return nil, nil end
		end
		local bs = C.comp_master_state(state, "ammo_backpack", bp)
		if type(bs) ~= "table" then return nil, nil end
		return bp, bs
	end

	C._wrap_jump_charges = function(jump)
		if type(jump) ~= "table" or type(jump.update) ~= "function" then return false end
		local has_jf = (rawget(jump, "_hb_jump_fix") == true)
		if rawget(jump, "_hb_ctl_act_jump") and (not has_jf or rawget(jump, "_hb_ctl_act_jump_jf")) then
			return true
		end
		local orig_ju = jump.update
		local my_ju
		my_ju = function(unit, ctx, dt, comp, ...)
			if C._act_jump_active_fn ~= my_ju then
				return orig_ju(unit, ctx, dt, comp, ...)
			end
			local st = type(ctx) == "table" and ctx.state or nil
			local prev_js = type(st) == "table" and st.jump_state or nil
			local state = C.current_game_state()

			if type(st) == "table" and C.is_player(unit) then
				if prev_js == 1 or prev_js == 2 then
					st._hb_ctl_jump_snap = nil
				elseif prev_js == 3 then
					local bp, bs = C._get_unit_jumppack(state, unit)
					if bp and type(bs) == "table" then
						st._hb_ctl_jump_snap = {
							bp = bp,
							num_uses = tonumber(bs.num_uses) or 0,
							float_num_uses = tonumber(bs.float_num_uses) or tonumber(bs.num_uses) or 0,
						}
					end
				end
			end

			local ok, r1, r2, r3 = pcall(orig_ju, unit, ctx, dt, comp, ...)
			if not ok then
				error(r1, 0)
			end

			if type(st) == "table" and C.is_player(unit) then
				local new_js = st.jump_state
				if prev_js == 4 and new_js == 5 then
					local charges = math.floor(C.num("k05_jump_charges", 1, 1, 2) + 0.5)
					local snap = st._hb_ctl_jump_snap
					if charges >= 2 and not C.on("jump_inf", false) then
						local seq = tonumber(st._hb_ctl_jump_seq) or 0
						if seq < (charges - 1) then
							st._hb_ctl_jump_seq = seq + 1
							if type(snap) == "table" and snap.bp and C.unit_alive(snap.bp) then
								local cur_bp, cur_bs = C._get_unit_jumppack(state, unit)
								if cur_bp == snap.bp and type(cur_bs) == "table" then
									local ea = rawget(_G, "EntityAux")
									if type(ea) == "table" and type(ea.queue_command_master) == "function" then
										pcall(ea.queue_command_master, cur_bp, "ammo_backpack", "set_uses", snap.num_uses)
									else
										cur_bs.num_uses = snap.num_uses
									end
									cur_bs.float_num_uses = snap.float_num_uses
									cur_bs.dirty = true
								end
							end
						else
							st._hb_ctl_jump_seq = 0
						end
					else
						st._hb_ctl_jump_seq = 0
					end
					st._hb_ctl_jump_snap = nil
				elseif new_js == nil then
					st._hb_ctl_jump_snap = nil
				end
			end

			return r1, r2, r3
		end
		C._act_jump_active_fn = my_ju
		jump.update = my_ju
		jump._hb_ctl_act_jump = true
		jump._hb_ctl_act_jump_jf = has_jf
		C.log("装上了：CharacterStateJump.update (jump_charges)", "INFO")
		return true
	end

	-- ============================================================ K05 E027 切枪耗时倍率（闪电切枪）
	-- 原版依据：
	-- - unknown_4d817700197e8ee5.lua L84 (inventory_info.switch_weapon_duration = 0.5)
	-- - lua__components__inventory_component.lua L143-159 (update_masters 掏枪段) & L301-341 (var_0_2 command_master 收枪段)
	-- - 下限硬钳 >=0.02s（防跳过 wield 卡丢武器，同 better_gear.lua L2468）
	C._wrap_inventory_switch = function(ic)
		if type(ic) ~= "table" then return false end
		if type(ic.command_master) == "function" and not rawget(ic, "_hb_ctl_act_inv_cm") then
			local orig_cm = ic.command_master
			ic.command_master = function(self, unit, ctx, cmd, data, ...)
				local mult = C.num("k05_switch_speed", 1.0, 0.05, 2.00)
				if math.abs(mult - 1.0) > 1e-4 and C.is_player(unit) then
					local inv_info = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.inventory_info or nil
					if type(inv_info) == "table" then
						local base_dur = tonumber(C.orig_value(inv_info, "switch_weapon_duration")) or 0.5
						local new_dur = math.max(0.02, base_dur * mult)
						return C.with_overrides(inv_info, { switch_weapon_duration = new_dur }, orig_cm, self, unit, ctx, cmd, data, ...)
					end
				end
				return orig_cm(self, unit, ctx, cmd, data, ...)
			end
			ic._hb_ctl_act_inv_cm = true
			C.log("装上了：InventoryComponent.command_master (switch_speed)", "INFO")
		end

		if type(ic.update_masters) == "function" and not rawget(ic, "_hb_ctl_act_inv_um") then
			local orig_um = ic.update_masters
			ic.update_masters = function(self, entities, dt, ...)
				local mult = C.num("k05_switch_speed", 1.0, 0.05, 2.00)
				if math.abs(mult - 1.0) > 1e-4 and type(entities) == "table" then
					local seen = {}
					local items = {}
					for u, ctx in pairs(entities) do
						if C.is_player(u) then
							local inv_info = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.inventory_info or nil
							if type(inv_info) == "table" and not seen[inv_info] then
								seen[inv_info] = true
								local base_dur = tonumber(C.orig_value(inv_info, "switch_weapon_duration")) or 0.5
								items[#items + 1] = {
									tbl = inv_info,
									overrides = { switch_weapon_duration = math.max(0.02, base_dur * mult) },
								}
							end
						end
					end
					if #items > 0 then
						return C.with_multi_overrides(items, orig_um, self, entities, dt, ...)
					end
				end
				return orig_um(self, entities, dt, ...)
			end
			ic._hb_ctl_act_inv_um = true
			C.log("装上了：InventoryComponent.update_masters (switch_speed)", "INFO")
		end
		return true
	end

	-- ============================================================ K05 E028 读条交互耗时倍率（快手达人）
	-- 原版依据：
	-- - lua__character_states__character_state_interact.lua L24 (on_enter 赋 interact_time) & L110 (update 连按续交互赋 interact_time)
	-- - 下限硬钳 >=0.08s（仅作用于读条交互，不改 0s 瞬时进入、不改 CharacterStateInteractObjective 终端方向键、不改占点进度）
	C._scale_interact_time = function(t, mult)
		if type(t) ~= "number" or t <= 0 or math.abs(mult - 1.0) <= 1e-4 then
			return t
		end
		local scaled = t * mult
		local floor_t = (mult < 1.0) and math.min(t, 0.08) or 0.08
		return math.max(floor_t, scaled)
	end

	C._wrap_interact = function(csi)
		if type(csi) ~= "table" or rawget(csi, "_hb_ctl_act_interact") then return false end
		local wrapped = false
		if type(csi.on_enter) == "function" then
			local orig_en = csi.on_enter
			csi.on_enter = function(unit, ctx, ...)
				local r = { orig_en(unit, ctx, ...) }
				local mult = C.num("k05_interact_speed", 1.0, 0.20, 2.00)
				if math.abs(mult - 1.0) > 1e-4 and C.is_player(unit) and type(ctx) == "table" and type(ctx.state) == "table" then
					local t = ctx.state.interact_time
					if type(t) == "number" and t > 0 then
						ctx.state.interact_time = C._scale_interact_time(t, mult)
					end
				end
				return unpack(r, 1, table.maxn(r))
			end
			wrapped = true
		end
		if type(csi.update) == "function" then
			local orig_up = csi.update
			csi.update = function(unit, ctx, dt, comp, ...)
				local st = type(ctx) == "table" and ctx.state or nil
				local pre_t = type(st) == "table" and st.interact_time or nil
				local r = { orig_up(unit, ctx, dt, comp, ...) }
				local mult = C.num("k05_interact_speed", 1.0, 0.20, 2.00)
				if math.abs(mult - 1.0) > 1e-4 and C.is_player(unit) and type(st) == "table"
					and type(pre_t) == "number" and pre_t < 0
					and st.interact_done == false and type(st.interact_time) == "number" and st.interact_time > 0 then
					st.interact_time = C._scale_interact_time(st.interact_time, mult)
				end
				return unpack(r, 1, table.maxn(r))
			end
			wrapped = true
		end
		if wrapped then
			csi._hb_ctl_act_interact = true
			C.log("装上了：CharacterStateInteract (interact_speed)", "INFO")
		end
		return wrapped
	end

	-- ============================================================ K06 E029 近战冲击波 / E030 太刀横扫 / E031 近战命中强控
	-- 原版依据：
	-- - lua__components__melee_component.lua L11-90 (overlap_callback 在 update_slaves 每端执行；hit_all 未按 unit 去重、未排队友且共享 dmg_data)、
	--   L92-102 (do_damage)、L160-189 (挥击中心 wielder_pos + dir * center_distance；严禁往 melee_info 塞 explosive_info 防挥空自炸)
	-- - lua__settings__loadout_settings.lua L180-181 & unknown_e25bd02d4107c63e.lua L26-31, L49 (太刀 equipment/wep_saber_01，唯一 attributes.sword=true)
	-- - lua__managers__explosion_manager.lua L9-233 (do_explosion ignore_self/effect/audio)
	-- - lua__settings__effect_settings.lua L32 (airstrike_default)、L1096 (wep_handgrenade)、L2510 (jumppack_land)、L2907 (wep_plasma_explosion_01)
	-- - unknown_4d435137b78d06e8.lua L77 (wep_canister_blast)、unknown_1c7a29b0c175c6f6.lua L3 (wep_impactgrenade_explosion)
	-- - lua__settings__status_settings.lua L77-100 (bullet_stun 0.3s / flashbang_stun 3s / flashbang_slow 3s)
	-- - unknown_4d817700197e8ee5.lua L92-94 (潜兵原生 statuses.stun.immune=true，故对队友 heavy 走原版闪光手雷配对的 flashbang_slow)
	C.is_saber_unit = function(m_unit, m_ctx)
		if not m_unit or not C.unit_alive(m_unit) then return false end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.is_a) == "function" then
			local ok_isa, matched = pcall(U.is_a, m_unit, C.SABER_UNIT_PATH)
			if ok_isa and matched == true then return true end
		end
		local s = (type(m_ctx) == "table" and type(m_ctx.settings) == "table") and m_ctx.settings or C.get_unit_settings(m_unit)
		local wi = type(s) == "table" and s.weapon_info or nil
		if type(wi) == "table" and type(wi.attributes) == "table" and wi.attributes.sword == true then
			return true
		end
		return false
	end

	C.is_local_master_player = function(state, u)
		if not u or not C.is_player(u) then return false end
		if C.comp_master_state(state, "character", u) ~= nil then return true end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" then
			if type(ea.has_component_master) == "function" then
				local ok_m, hm = pcall(ea.has_component_master, u, "character")
				return ok_m and hm == true
			end
			if type(ea.owned) == "function" then
				local ok_o, ow = pcall(ea.owned, u)
				return ok_o and ow == true
			end
		end
		return false
	end

	C._k06_particle_available = function(path)
		if type(path) ~= "string" or path == "" then return false end
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.can_get) == "function" then
			local ok_c, yes = pcall(app.can_get, "particles", path)
			return ok_c and yes == true
		end
		return true
	end

	C._k06_pick_shock_fx = function(fx_style)
		local es = rawget(_G, "EffectSettings")
		local airt = (type(es) == "table" and type(es.airstrike) == "table" and type(es.airstrike.default) == "table") and es.airstrike.default or nil
		local airstrike_p = (airt and type(airt.particle) == "string") and airt.particle or "effects/surface_effects/airstrike_default"
		local cands = nil
		local audio = "wep_handgrenade"
		if fx_style == "plasma_wave" then
			local pt = (type(es) == "table" and type(es.plasma) == "table" and type(es.plasma.default) == "table") and es.plasma.default or nil
			cands = {
				(pt and type(pt.particle) == "string") and pt.particle or "effects/generated/wep_plasma_explosion_01",
				airstrike_p,
			}
		elseif fx_style == "jump_dust" then
			local jt = (type(es) == "table" and type(es.jumppack_land) == "table" and type(es.jumppack_land.default) == "table") and es.jumppack_land.default or nil
			cands = {
				(jt and type(jt.particle) == "string") and jt.particle or "effects/surface_effects/jumppack_land",
				airstrike_p,
			}
		else
			cands = {
				"effects/generated/wep_canister_blast",
				"effects/wep_impactgrenade_explosion",
				airstrike_p,
			}
		end
		local chosen = nil
		for i = 1, #cands do
			if C._k06_particle_available(cands[i]) then
				chosen = cands[i]
				break
			end
		end
		return chosen, audio
	end

	C._k06_norm_diff = function(V3, tp, wp)
		return V3.normalize(tp - wp)
	end
	C._k06_add_scaled = function(wp, dir, dist)
		return wp + dir * dist
	end

	C._k06_compute_shock_pos = function(wielder, st, active_info, actual_hits)
		local U = rawget(_G, "Unit")
		local Q = rawget(_G, "Quaternion")
		local V3 = rawget(_G, "Vector3")
		local center_dist = (type(active_info) == "table" and tonumber(active_info.center_distance)) or 1.0
		if type(U) == "table" and type(U.world_position) == "function" and wielder and C.unit_alive(wielder) then
			local ok_p, wp = pcall(U.world_position, wielder, 0)
			if ok_p and wp then
				local dir = nil
				local tu = type(st) == "table" and st.target_unit or nil
				if tu and C.unit_alive(tu) and type(V3) == "table" and type(V3.normalize) == "function" then
					local ok_tp, tp = pcall(U.world_position, tu, 0)
					if ok_tp and tp then
						local ok_d, dv = pcall(C._k06_norm_diff, V3, tp, wp)
						if ok_d and dv then dir = dv end
					end
				end
				if not dir and type(U.world_rotation) == "function" and type(Q) == "table" and type(Q.forward) == "function" then
					local ok_r, wr = pcall(U.world_rotation, wielder, 0)
					if ok_r and wr then
						local ok_f, fwd = pcall(Q.forward, wr)
						if ok_f and fwd then dir = fwd end
					end
				end
				if dir then
					local ok_c, cp = pcall(C._k06_add_scaled, wp, dir, center_dist)
					if ok_c and cp then return cp end
					if type(wp) == "table" and type(dir) == "table" then
						local x = (tonumber(wp.x) or 0) + (tonumber(dir.x) or 0) * center_dist
						local y = (tonumber(wp.y) or 0) + (tonumber(dir.y) or 0) * center_dist
						local z = (tonumber(wp.z) or 0) + (tonumber(dir.z) or 0) * center_dist
						if type(V3) == "table" or type(V3) == "function" then
							local ok_v, v = pcall(V3, x, y, z)
							if ok_v and v then return v end
						end
						return { x = x, y = y, z = z }
					end
				end
				return wp
			end
		end
		if type(actual_hits) == "table" and type(actual_hits[1]) == "table" then
			if actual_hits[1].pos then return actual_hits[1].pos end
			if actual_hits[1].unit and C.unit_alive(actual_hits[1].unit) and type(U) == "table" and type(U.world_position) == "function" then
				local ok_hp, hp = pcall(U.world_position, actual_hits[1].unit, 0)
				if ok_hp and hp then return hp end
			end
		end
		return nil
	end

	C._k06_can_queue_shock = function(state, melee_comp)
		local exm = (type(state) == "table" and type(state.explosion_manager) == "table" and state.explosion_manager)
			or (type(melee_comp) == "table" and type(melee_comp.explosion_manager) == "table" and melee_comp.explosion_manager)
			or nil
		if type(exm) ~= "table" or type(exm.do_explosion) ~= "function" then
			return false
		end
		if (C._k06_shock_depth or 0) >= 3 then return false end
		local q = C._k06_shock_queue
		local qlen = type(q) == "table" and #q or 0
		if qlen >= 4 then return false end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" then
			if type(cm.exp_depth) == "number" and cm.exp_depth >= 3 then return false end
			if type(cm.frame_explosions) == "number" and (cm.frame_explosions + qlen) >= 4 then return false end
		end
		return true
	end

	-- 严禁在 PhysX overlap_callback 内同步调 ExplosionManager.do_explosion（会重入 PhysicsWorld.overlap 诱发 C++ 崩溃），
	-- 仅提取纯数字坐标入队，交由主帧 tick_action 统一结算。
	C._k06_enqueue_shockwave = function(state, melee_comp, wielder, pos, dmg, rad, fx_style)
		if not pos or not wielder or not C.unit_alive(wielder) then return false end
		if not C._k06_can_queue_shock(state, melee_comp) then return false end
		local v3a = rawget(_G, "Vector3Aux")
		local bx = nil
		if type(v3a) == "table" and type(v3a.box) == "function" then
			local ok_b, b = pcall(v3a.box, { x = 0, y = 0, z = 0 }, pos)
			if ok_b and type(b) == "table" then bx = b end
		end
		local px = tonumber(bx and bx.x or pos.x) or 0
		local py = tonumber(bx and bx.y or pos.y) or 0
		local pz = tonumber(bx and bx.z or pos.z) or 0
		local q = C._k06_shock_queue
		if type(q) ~= "table" then
			q = {}
			C._k06_shock_queue = q
		end
		q[#q + 1] = {
			melee_comp = melee_comp,
			wielder = wielder,
			x = px,
			y = py,
			z = pz,
			dmg = dmg,
			rad = rad,
			fx = fx_style,
		}
		return true
	end

	C.flush_k06_shocks = function(state)
		local q = C._k06_shock_queue
		if type(q) ~= "table" or #q == 0 then return end
		C._k06_shock_queue = {}
		local V3 = rawget(_G, "Vector3")
		for i = 1, #q do
			local it = q[i]
			if type(it) == "table" and it.wielder and C.unit_alive(it.wielder) then
				local pos = nil
				if type(V3) == "table" or type(V3) == "function" then
					local ok_v, v = pcall(V3, it.x or 0, it.y or 0, it.z or 0)
					if ok_v and v then pos = v end
				end
				pos = pos or { x = it.x or 0, y = it.y or 0, z = it.z or 0 }
				local ok_ex, err_ex = pcall(C._k06_fire_shockwave, state, it.melee_comp, it.wielder, pos, it.dmg, it.rad, it.fx)
				if not ok_ex then
					C.log_limited("k06_shock", err_ex)
				end
			end
		end
	end

	C._k06_fire_shockwave = function(state, melee_comp, wielder, pos, dmg, rad, fx_style)
		local exm = (type(state) == "table" and type(state.explosion_manager) == "table" and state.explosion_manager)
			or (type(melee_comp) == "table" and type(melee_comp.explosion_manager) == "table" and melee_comp.explosion_manager)
			or nil
		if type(exm) ~= "table" or type(exm.do_explosion) ~= "function" or not pos then
			return false
		end
		if (C._k06_shock_depth or 0) >= 3 then return false end
		local cm = rawget(_G, "CustomModifiersMod")
		local use_cm_depth = type(cm) == "table" and type(cm.exp_depth) == "number"
		local use_cm_frame = type(cm) == "table" and type(cm.frame_explosions) == "number"
		if use_cm_depth and cm.exp_depth >= 3 then return false end
		if use_cm_frame and cm.frame_explosions >= 4 then return false end

		local r = C.clamp(tonumber(rad) or 2.5, 1.0, 4.0)
		local p = C.clamp(tonumber(dmg) or 80, 30, 300)
		local eff, aud = C._k06_pick_shock_fx(fx_style)
		local info = {
			blast_radius = r,
			center_radius = math.max(0.5, r * 0.45),
			center_power = p,
			blast_power = math.max(15, math.floor(p * 0.65 + 0.5)),
			force = 18,
			armorpiercing = true,
			ignore_self = true,
			ignore_armor = false,
			audio = aud,
		}
		if eff then
			info.effect = eff
		end

		local v3a = rawget(_G, "Vector3Aux")
		local box = nil
		if type(v3a) == "table" and type(v3a.box) == "function" then
			local ok_b, b = pcall(v3a.box, { x = 0, y = 0, z = 0 }, pos)
			if ok_b and b then box = b end
		end
		box = box or { x = pos.x or 0, y = pos.y or 0, z = pos.z or 0 }

		C._k06_shock_depth = (C._k06_shock_depth or 0) + 1
		if use_cm_depth then cm.exp_depth = cm.exp_depth + 1 end
		if use_cm_frame then cm.frame_explosions = cm.frame_explosions + 1 end
		local ok, err = pcall(exm.do_explosion, exm, wielder, box, info, wielder, wielder)
		C._k06_shock_depth = math.max(0, (C._k06_shock_depth or 1) - 1)
		if use_cm_depth then cm.exp_depth = math.max(0, cm.exp_depth - 1) end
		if not ok then
			C.log_limited("k06_shock_exp", err)
			return false
		end
		return true
	end

	C._k06_apply_stun_hits = function(state, wielder, actual_hits)
		if not C.on("k06_stun_on", false) or type(actual_hits) ~= "table" or #actual_hits == 0 then
			return 0
		end
		local level = tostring(C.p("k06_stun_level", "heavy"))
		local no_ff = C.on("k06_stun_no_ff_on", true)
		local sts = rawget(_G, "StatusTemplateSettings")
		if type(sts) ~= "table" then return 0 end

		local seen = {}
		local count = 0
		for i = 1, #actual_hits do
			local target = actual_hits[i].unit
			if target and target ~= wielder and not seen[target]
				and C.unit_alive(target) and not C.is_unit_dead(state, target) then
				seen[target] = true
				local tpl = nil
				if C.is_enemy(target) and not C.is_player(target) then
					tpl = (level == "light") and "bullet_stun" or "flashbang_stun"
				elseif C.is_player(target) and not no_ff then
					if level == "light" then
						tpl = "bullet_stun"
					else
						tpl = (type(sts.flashbang_slow) == "table") and "flashbang_slow" or "flashbang_stun"
					end
				end
				if tpl and C.apply_status_any(state, target, tpl, wielder, wielder) then
					count = count + 1
				end
			end
		end
		return count
	end

	C._clone_melee_dmg = function(dmg_data)
		if type(dmg_data) ~= "table" then return dmg_data end
		local copy = {}
		for k, v in pairs(dmg_data) do
			copy[k] = v
		end
		return copy
	end

	C._wrap_melee = function(mc)
		if type(mc) ~= "table" or type(mc.overlap_callback) ~= "function" then return false end
		local has_bp = (rawget(mc, "_hb_bp_melee2") == true)
		if rawget(mc, "_hb_ctl_melee") and (not has_bp or rawget(mc, "_hb_ctl_melee_bp")) then
			return true
		end
		local orig_ov = mc.overlap_callback
		local my_ov
		my_ov = function(self, ctx_pair, actors, ...)
			if C._k06_melee_active_fn ~= my_ov then
				return orig_ov(self, ctx_pair, actors, ...)
			end
			if type(ctx_pair) ~= "table" then
				return orig_ov(self, ctx_pair, actors, ...)
			end
			local m_unit, m_ctx = unpack(ctx_pair)
			local st = type(m_ctx) == "table" and m_ctx.state or nil
			local wielder = type(st) == "table" and st.wielder or nil
			if not wielder or not C.unit_alive(wielder) or not C.is_player(wielder) then
				return orig_ov(self, ctx_pair, actors, ...)
			end

			local shock_on = C.on("k06_shock_on", false)
			local sweep_on = C.on("k06_saber_sweep_on", false)
			local stun_on = C.on("k06_stun_on", false)
			if not shock_on and not sweep_on and not stun_on then
				return orig_ov(self, ctx_pair, actors, ...)
			end

			local minfo = st.melee_info
			local active_info = minfo
			if st.special_attack and type(minfo) == "table" and type(minfo.special_attacks) == "table"
				and type(minfo.special_attacks[st.special_attack]) == "table" then
				active_info = minfo.special_attacks[st.special_attack]
			end
			local sweep_active = sweep_on and type(active_info) == "table" and C.is_saber_unit(m_unit, m_ctx)

			local state = C.current_game_state()
			local is_local_master = C.is_local_master_player(state, wielder)
			if not sweep_active and not is_local_master then
				return orig_ov(self, ctx_pair, actors, ...)
			end

			local prev_hit = st.melee_hit
			local actual_hits = {}
			local seen_sweep = {}
			local prev_raw_dd = rawget(self, "do_damage")
			local orig_dd = self.do_damage

			if type(orig_dd) == "function" then
				rawset(self, "do_damage", function(dd_self, dmg_data, origin, hit_unit, hit_pos, ...)
					if sweep_active then
						if not hit_unit or seen_sweep[hit_unit] or C.is_player(hit_unit) then
							return
						end
						seen_sweep[hit_unit] = true
						actual_hits[#actual_hits + 1] = { unit = hit_unit, pos = hit_pos }
						return orig_dd(dd_self, C._clone_melee_dmg(dmg_data), origin, hit_unit, hit_pos, ...)
					end
					if hit_unit then
						actual_hits[#actual_hits + 1] = { unit = hit_unit, pos = hit_pos }
					end
					return orig_dd(dd_self, dmg_data, origin, hit_unit, hit_pos, ...)
				end)
			end

			local ok, r1, r2, r3
			if sweep_active then
				ok, r1, r2, r3 = pcall(C.with_overrides, active_info, { hit_all = true }, orig_ov, self, ctx_pair, actors, ...)
			else
				ok, r1, r2, r3 = pcall(orig_ov, self, ctx_pair, actors, ...)
			end

			if type(orig_dd) == "function" then
				rawset(self, "do_damage", prev_raw_dd)
			end

			if not ok then
				error(r1, 0)
			end

			if sweep_active and #actual_hits == 0 then
				st.melee_hit = prev_hit
			end

			if is_local_master and st.melee_hit == true and #actual_hits > 0 then
				if stun_on then
					local ok_st, err_st = pcall(C._k06_apply_stun_hits, state, wielder, actual_hits)
					if not ok_st then C.log_limited("k06_stun", err_st) end
				end
				if shock_on then
					local now = C.now_sec()
					if (C._k06_shock_cd[wielder] or 0) <= now then
						local rad = C.num("k06_shock_rad", 2.5, 1.0, 4.0)
						local dmg = math.floor(C.num("k06_shock_dmg", 80, 30, 300) + 0.5)
						local fx = tostring(C.p("k06_shock_fx", "micro_blast"))
						local cd = C.num("k06_shock_cd", 0.3, 0.2, 2.0)
						local pos = C._k06_compute_shock_pos(wielder, st, active_info, actual_hits)
						if pos then
							local ok_ex, queued = pcall(C._k06_enqueue_shockwave, state, self, wielder, pos, dmg, rad, fx)
							if ok_ex and queued then
								C._k06_shock_cd[wielder] = now + cd
							elseif not ok_ex then
								C.log_limited("k06_shock", queued)
							end
						end
					end
				end
			end

			return r1, r2, r3
		end
		C._k06_melee_active_fn = my_ov
		mc.overlap_callback = my_ov
		mc._hb_ctl_melee = true
		mc._hb_ctl_melee_bp = has_bp
		C.log("装上了：MeleeComponent.overlap_callback (K06)", "INFO")
		return true
	end

	C.prune_k06_cd = function(dt)
		C._k06_shock_prune_acc = (C._k06_shock_prune_acc or 0) + (tonumber(dt) or 0)
		if C._k06_shock_prune_acc >= 5.0 then
			C._k06_shock_prune_acc = 0
			local now = C.now_sec()
			for u, t_exp in pairs(C._k06_shock_cd) do
				if t_exp <= now or not C.unit_alive(u) then
					C._k06_shock_cd[u] = nil
				end
			end
		end
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_action_hooks = function()
		C._wrap_substate_update(rawget(_G, "CharacterSubstateMachine"))
		C._wrap_dive_block(rawget(_G, "CharacterStateMachine"))
		C._wrap_chain_dive()
		C._wrap_dodge_reload(rawget(_G, "CharacterStateDodge"))
		C._wrap_jump_charges(rawget(_G, "CharacterStateJump"))
		C._wrap_inventory_switch(rawget(_G, "InventoryComponent"))
		C._wrap_interact(rawget(_G, "CharacterStateInteract"))
		C._wrap_melee(rawget(_G, "MeleeComponent"))
	end

	C.reset_action = function(in_exit)
		C._ram_cd = {}
		C._ram_prune_acc = 0
		C._k06_shock_cd = {}
		C._k06_shock_prune_acc = 0
		C._k06_shock_depth = 0
		C._k06_shock_queue = {}
	end

	C.tick_action = function(state, dt)
		if not C._hooks_due or C._hooks_due("action", dt) then
			C.install_action_hooks()
		end
		if type(C._k06_shock_queue) == "table" and #C._k06_shock_queue > 0 then
			pcall(C.flush_k06_shocks, state)
		end
		if C._idle_skip and C._idle_skip("action") then return end
		pcall(C.step_k04_inertia, state)
		pcall(C.step_k04_never_stop, state)
		pcall(C.step_k04_ram, state, dt)
		pcall(C.prune_k06_cd, dt)
	end

	bus.on_tick("controls_action", C.tick_action)
	bus.on_reset("controls_action", C.reset_action)
	end
end
