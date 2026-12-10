-- HellBox 控件游戏侧任务公共底子与 K20～K22（hellbox_controls_mission.lua，2026-12-05 批次 6 D/E 部分）
-- 共用全局 HellBoxControls 表：
-- 1) 1.7 任务公共底子（供 K20～K22 复用）：
--    - 1.7.1 判负：C.mission_fail(state, reason_zh)（房主权威、2.5s HUD 提示后调 do_abort_mission，唯一允许判负通道）；
--    - 1.7.2 撤离门槛：C.add_extract_gate(id, fn) + ObjectiveExtractLZComponent.pre_update 包装（未解锁时置 all_objectives_complete=false、objective_data.state="hidden"）；
--    - 1.7.3 撤离状态：C.extract_phase(state) -> "none"|"beacon"|"countdown"|"shuttle"|"boarding"|"gone"；
--    - 1.7.4 追踪刷怪：C.spawn_tracked(state, unit_path, pos, on_spawned, opts)（房主、can_get + 同屏预算、perform_overlap=false、z=100、不进 EncounterManager.enemies）；
-- 2) K20 任务目标与地图机关（全部 8 项，仅普通任务图 mission 生效；E140 补齐老字段 514 照 custom_modifiers 写法）：
--    - E138 己方护卫目标血量倍率（k20_obj_hp，精准 4 类白名单 + HellBoxBus.apply_unit_hp，每 0.5s 对账）；
--    - E139 己方护卫目标自回血（k20_obj_regen，HealthComponent.set_health_decay 负数叠加原值，关掉传 nil 还原）；
--    - E140 防守占点速度补全（老字段 514 obj_hold_speed 补挂 ObjectiveInteractObjectComponent countdown 阶段）；
--    - E137 盲盒隐藏任务点（k20_hide_obj_on，仅藏原版支持 handle_objective_hidden 的 6 类组件，列车/扫雷/刺杀豁免）；
--    - E142 终端密码加长（k20_code_mult + k20_code_sweep_exempt_on，同 randomizer 封顶 16 键，弱表防重复加长，扫雷精准豁免）；
--    - E143 搬运箱摔地无伤震荡波（k20_carry_shock_on + k20_carry_shock_r，箱子主端同帧确认中途脱手，power=0/force=0，绕开 203 半径倍率）；
--    - E144 开局野生雷区（k20_wild_mines + k20_wild_mine_ff_on，房主于出生/撤离点 30m 外射线寻地刷 gameobjects/mine_01，主从识别无 owner_unit 野生雷，导出 HellBoxControls.is_wild_mine）；
--    - E145 刺杀目标濒死逃窜（k20_flee_on + k20_flee_speed + k20_flee_guards，70%/35% 各逃 8s + 刷护卫，走移速拦截 + 方向拦截不改 state，>40m 停逃防 despawn 重刷）。
-- 3) K21 撤离流程与撤离攻防（全部 8 项；k21_instant_win_on 开启时本卡其余项全部不生效）：
--    - E147 样本门槛（k21_need_samples，按本图实际样本数封顶，0 样本图自动放行）；
--    - E148 杀敌门槛（k21_need_kills，走 C.on_enemy_dead 计数，仅 mission 图生效、报复关豁免）；
--    - E149 撤离首领（k21_boss_mode: off/gate/countdown/both，复用 C.K19_ELITE_LEADERS 巨型精英，gate 死亡或刷失败 10s 放行，countdown 整局只刷 1 次）；
--    - E150 守圈半径与离圈容忍（k21_zone_r/k21_zone_grace，EnemyParamsMod units 层 + ExtractBeaconComponent.update_masters/slaves with_overrides 双保险）；
--    - E151 登机窗口（k21_board_window，ObjectiveExtractLZComponent 5->6 边沿设 abandon_timer，<=5s 写 窗口+0.5 保留 5 秒语音）；
--    - E153 全员登机令（k21_all_aboard_on，多人局起飞时活跃已落地队友未全登机则挡住 set_mission_completed/set_extraction_done 并 C.mission_fail）；
--    - E152 撤离期攻势（k21_ext_wave + k21_ext_assault_on，撤离期波次间隔倍率 + 立刻/每 30s 拉警报 + 同屏上限 +8 封顶 48，取消撤离立刻恢复）；
--    - E154 做完即凯旋（k21_instant_win_on，仅 mission 图，全常规目标完成时各机给活着本机潜兵置 has_extracted=true + 无敌，房主 3s 后判胜并结束撤离）。
-- 4) K22 铁律判负红线（全部 5 项，房主权威走唯一通道 C.mission_fail，客机仅显示 HUD）：
--    - E155 任意目标失败即判败（k22_obj_fail_on，仅 mission 图，每 0.5s 检测常规目标由非 failed 变 failed）；
--    - E156 杀敌红线（k22_kill_limit，仅 mission 图，共用 C.on_enemy_dead，超限判负，主客机 HUD）；
--    - E157 阵亡红线（k22_death_limit，所有带撤离关卡，state.player_deaths 超限判负，0=零死通关）；
--    - E158 限时（k22_time_limit，所有带撤离关卡，B.mission_time 超时判负，撤离已起飞/已赢不判，最后 60s 红字）；
--    - E160 受击红线（k22_hit_limit + k22_hit_shield_on + k22_hit_debounce，所有带撤离关卡，读同步 health.hitpoints 与 shield.shieldpoints，过滤加血与倒地流血、捕获秒杀、单人防抖）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	-- ============================================================ 常量与原版白名单
	-- E138/E139 精准 4 类己方护卫目标白名单（全部在 lua__generated__unit_paths.lua 与设置表原文核实，绝不按组件名一刀切 #12）
	-- - characters/character_civilian/character_civilian : 幸存者 (100 HP, health_decay = -5, authoritative = true)
	-- - gameobjects_spec/objective_convoy_01             : 装甲列车 (1500 HP, authoritative = true)
	-- - gameobjects_spec/gameobject_missile_01           : 导弹发射台导弹子单位 (1500 HP)
	-- - gameobjects/gameobject_oildrill_01               : 地质钻机子单位 (1500 HP)
	C.K20_ESCORT_WHITELIST = {
		["characters/character_civilian/character_civilian"] = true,
		["gameobjects_spec/objective_convoy_01"] = true,
		["gameobjects_spec/gameobject_missile_01"] = true,
		["gameobjects/gameobject_oildrill_01"] = true,
	}
	C.K20_ESCORT_PATHS = {
		"characters/character_civilian/character_civilian",
		"gameobjects_spec/objective_convoy_01",
		"gameobjects_spec/gameobject_missile_01",
		"gameobjects/gameobject_oildrill_01",
	}

	-- E137 全库支持 MissionManager.handle_objective_hidden 的全部 6 类常规任务组件（convoy/sweep/assassinate/exterminate/fortify 自动豁免）
	C.K20_HIDE_COMPONENTS = {
		"objective_carry_object",
		"objective_defend_object",
		"objective_destroy_object",
		"objective_escort",
		"objective_hold_object",
		"objective_interact_object",
	}

	-- E142 原版方向键集合（lua__utility__interact_utility.lua:20-30 核实：0=left, 1=up, 2=right, 3=down）
	C.K20_COMBO_DIRS = {
		[0] = "left",
		[1] = "up",
		[2] = "right",
		[3] = "down",
	}

	-- E144 野生雷区单位路径（核实位于常驻包 resource_packages/mission_common）
	C.K20_WILD_MINE_PATH = "gameobjects/mine_01"

	-- E145 刺杀护卫候选池（每族轻量/主力普通怪，全部在 lua__generated__unit_paths.lua 核实）
	C.K20_FLEE_GUARD_POOL = {
		bugs = {
			"characters/bug_warrior/bug_warrior",
			"characters/bug_warrior/bug_warrior_elite",
			"characters/bug_stalker/bug_stalker",
		},
		cyborgs = {
			"characters/cyborg_soldier/cyborg_soldier",
			"characters/cyborg_berserker/cyborg_berserker",
			"characters/cyborg_initiate/cyborg_initiate_elite",
		},
		illuminates = {
			"characters/illuminate_tripod/illuminate_tripod",
			"characters/illuminate_apprentice/illuminate_apprentice",
			"characters/illuminate_trickster/illuminate_trickster",
		},
	}

	-- E150 撤离信标单位路径（核实自 objective_extract_lz_component.lua:463 & unknown_1bd359893c014721.lua:5,10）
	C.K21_BEACON_PATH = "gameobjects/gameobject_hellpod_extraction_beacon"

	-- E149 撤离首领三族巨型精英池兜底（优先使用 C 部分导出的 C.K19_ELITE_LEADERS，全部在 unit_paths 核实、不含 Boss）
	C.K21_ELITE_LEADERS_FALLBACK = {
		bugs = {
			"characters/bug_tank/bug_tank_heavy",
			"characters/bug_impaler/bug_impaler",
			"characters/bug_warrior/bug_warrior_commander",
		},
		cyborgs = {
			"characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate",
			"characters/cyborg_ifv/cyborg_ifv",
			"characters/cyborg_hulk/cyborg_hulk",
		},
		illuminates = {
			"characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate",
			"characters/illuminate_illusionist/illuminate_illusionist",
			"characters/illuminate_obelisk/illuminate_obelisk",
		},
	}

	-- ============================================================ 运行期状态表（跨局在 reset_mission 清理，踩坑 #20）
	C._mission_fail_pending = C._mission_fail_pending or nil
	C._mission_fail_done = C._mission_fail_done or false
	C._mission_fail_hud_reason = C._mission_fail_hud_reason or nil

	C._extract_gates = C._extract_gates or {}
	C._extract_gate_order = C._extract_gate_order or {}
	C._extract_gate_hints = C._extract_gate_hints or {}
	C._extract_raw_all_done = C._extract_raw_all_done or false

	C._k20_scan_acc = C._k20_scan_acc or 0.5
	C._k20_hp_touched = C._k20_hp_touched or setmetatable({}, { __mode = "k" })
	C._k20_regen_applied = C._k20_regen_applied or setmetatable({}, { __mode = "k" })
	C._k20_hidden_processed = C._k20_hidden_processed or setmetatable({}, { __mode = "k" })
	C._k20_hidden_slaves = C._k20_hidden_slaves or setmetatable({}, { __mode = "k" })
	C._k20_in_sweep_combo = C._k20_in_sweep_combo or 0
	C._k20_combo_extended = C._k20_combo_extended or setmetatable({}, { __mode = "k" })
	C._k20_carry_shock_cd = C._k20_carry_shock_cd or setmetatable({}, { __mode = "k" })
	C._k20_wild_mines = C._k20_wild_mines or setmetatable({}, { __mode = "k" })
	C._k20_player_mines = C._k20_player_mines or setmetatable({}, { __mode = "k" })
	C._k20_wild_mine_positions = C._k20_wild_mine_positions or {}
	C._k20_wild_mine_count = C._k20_wild_mine_count or 0
	C._k20_wild_mine_attempts = C._k20_wild_mine_attempts or 0
	C._k20_wild_mine_done = C._k20_wild_mine_done or false
	C._k20_flee_state = C._k20_flee_state or setmetatable({}, { __mode = "k" })
	C._k20_flee_speed_reg = C._k20_flee_speed_reg or false
	C._k20_entering_state = C._k20_entering_state or nil

	-- K21 / K22 运行期状态表（跨局在 reset_mission 清理，踩坑 #20）
	C._mission_kill_count = C._mission_kill_count or 0
	C._mission_kill_cb_reg = C._mission_kill_cb_reg or false
	C._k21_zone_layer_reg = C._k21_zone_layer_reg or false
	C._k21_assault_contribs_reg = C._k21_assault_contribs_reg or false
	C._k21_gate_boss = C._k21_gate_boss or { state = "idle", unit = nil, fail_at = nil, queued_at = nil, retry_at = nil }
	C._k21_cd_boss_prev_ext = C._k21_cd_boss_prev_ext or false
	C._k21_cd_boss_spawned = C._k21_cd_boss_spawned or false
	C._k21_cd_boss_unit = C._k21_cd_boss_unit or nil
	C._k21_lz_prev_state = C._k21_lz_prev_state or setmetatable({}, { __mode = "k" })
	C._k21_all_aboard_failed = C._k21_all_aboard_failed or false
	C._k21_player_landed = C._k21_player_landed or {}
	C._k21_assault_active = C._k21_assault_active or false
	C._k21_assault_next = C._k21_assault_next or nil
	C._k21_instant_at = C._k21_instant_at or nil
	C._k21_instant_done = C._k21_instant_done or false
	C._k21_instant_inv_units = C._k21_instant_inv_units or setmetatable({}, { __mode = "k" })
	C._k22_obj_states = C._k22_obj_states or setmetatable({}, { __mode = "k" })
	C._k22_hit_count = C._k22_hit_count or 0
	C._k22_hit_track = C._k22_hit_track or setmetatable({}, { __mode = "k" })

	-- ============================================================ 公共基础小工具
	C._mission_color = function(a, r, g, b)
		local col_fn = rawget(_G, "Color")
		if type(col_fn) == "function" then
			local ok, col = pcall(col_fn, a, r, g, b)
			if ok and col ~= nil then return col end
		end
		return { a, r, g, b }
	end

	C._mission_vec3 = function(x, y, z)
		local V3 = rawget(_G, "Vector3")
		if V3 ~= nil then
			local ok, v = pcall(V3, x, y, z or 0)
			if ok and v ~= nil then return v end
		end
		return { x = x, y = y, z = z or 0 }
	end

	C._mission_box_vec3 = function(x, y, z)
		local v = C._mission_vec3(x, y, z or 0)
		local V3A = rawget(_G, "Vector3Aux")
		if type(V3A) == "table" and type(V3A.box) == "function" then
			local out = { x = 0, y = 0, z = 0 }
			local ok, boxed = pcall(V3A.box, out, v)
			if ok and type(boxed) == "table" then return boxed end
			if ok then return out end
		end
		return { x = x, y = y, z = z or 0 }
	end

	C._mission_unbox_vec3 = function(b)
		if b == nil then return nil end
		local V3A = rawget(_G, "Vector3Aux")
		if type(V3A) == "table" and type(V3A.unbox) == "function" then
			local ok, v = pcall(V3A.unbox, b)
			if ok and v ~= nil then return v end
		end
		if type(b) == "table" and C.is_finite(b.x) and C.is_finite(b.y) then
			return C._mission_vec3(b.x, b.y, C.is_finite(b.z) and b.z or 0)
		end
		return nil
	end

	C._mission_quat_z = function(angle)
		local Q = rawget(_G, "Quaternion")
		if Q ~= nil then
			local ok, q = pcall(Q, C._mission_vec3(0, 0, 1), angle or 0)
			if ok and q ~= nil then return q end
		end
		return { angle = angle or 0 }
	end

	C._mission_can_get = function(kind, path)
		if type(path) ~= "string" or path == "" then return false end
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.can_get) == "function" then
			local ok, yes = pcall(app.can_get, kind, path)
			return ok and yes == true
		end
		return true
	end

	C._mission_unit_pos = function(u)
		if not u then return nil end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then return nil end
		local ok, p = pcall(U.world_position, u, 0)
		if ok and p and C.is_finite(p.x) and C.is_finite(p.y) then
			return p
		end
		return nil
	end

	C._mission_unit_level = function(u)
		if not u then return nil end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.level) ~= "function" then return nil end
		local ok, lvl = pcall(U.level, u)
		if ok then return lvl end
		return nil
	end

	C._mission_type_safe = function(state)
		if type(C.mission_type) == "function" then
			local ok, mt = pcall(C.mission_type, state)
			if ok then return mt end
		end
		state = state or C.current_game_state()
		if type(state) ~= "table" or state.is_training == true or type(state.generated_level) ~= "table" then
			return nil
		end
		local gl = state.generated_level
		local ds = rawget(_G, "DifficultySettings")
		if type(ds) == "table" and type(ds.get_mission_type) == "function" and type(gl.seed) == "number" then
			local ok, mt = pcall(ds.get_mission_type, gl.seed)
			if ok and type(mt) == "string" and mt ~= "" then return mt end
		end
		if type(gl.mission_type_name) == "string" and gl.mission_type_name ~= "" then
			return gl.mission_type_name
		end
		return nil
	end

	C._mission_is_regular = function(state)
		return C._mission_type_safe(state) == "mission"
	end

	C._mission_mm_flag = function(mm, method_name, field_name)
		if type(mm) ~= "table" then return false end
		if type(mm[method_name]) == "function" then
			local ok, res = pcall(mm[method_name], mm)
			if ok then return res == true end
		end
		if field_name ~= nil and mm[field_name] ~= nil then
			return mm[field_name] == true
		end
		return false
	end

	C._mission_count_alive_enemies = function(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then
			return 0
		end
		local ok, enemies = pcall(em.get_slave_entities, em, "enemy")
		if not ok or type(enemies) ~= "table" then return 0 end
		local n = 0
		for u in pairs(enemies) do
			if C.unit_alive(u) and not C.is_unit_dead(state, u) then
				n = n + 1
			end
		end
		return n
	end

	-- 确定性整数哈希 [0, 1)（Park-Miller 质数步进，中间值 < 2^53，各机器结果完全一致）
	C._mission_det_rand = function(seed, salt1, salt2)
		local M = 2147483647
		local s = math.abs(math.floor(tonumber(seed) or 1337)) % M
		local a = math.abs(math.floor(tonumber(salt1) or 0)) % M
		local b = math.abs(math.floor(tonumber(salt2) or 0)) % M
		local h = (s + 1) % M
		h = ((h + a) % M * 48271 + 12345) % M
		h = ((h + b) % M * 48271 + 67891) % M
		h = (h * 48271 + 31337) % M
		local v = h / M
		if v < 0 then v = 0 end
		if v >= 1 then v = 0.9999999 end
		return v
	end

	-- ============================================================ 1.7.1 判负公共底子
	-- 原版依据：state_game.lua:1558-1574, 2098-2109 (do_abort_mission)、mission_manager.lua:151-161
	-- 本批唯一允许的判负通道：只在房主、每局最多判一次、先显示红字 HUD 2.5 秒再调 do_abort_mission，
	-- 中途撤离成功则取消；绝不批量扣血（踩坑 #10），绝不在客机调用。
	C.mission_fail = function(state, reason_zh)
		state = state or C.current_game_state()
		if type(state) ~= "table" or state.is_server ~= true then
			return false
		end
		if C._mission_fail_done or C._mission_fail_pending ~= nil then
			return false
		end
		if state.game_state == "game_over" or state.abort_mission == true then
			return false
		end
		local mm = state.mission_manager
		if C._mission_mm_flag(mm, "get_extraction_done", "extraction_done")
			or C._mission_mm_flag(mm, "get_mission_completed", "mission_completed") then
			return false
		end
		local reason = (type(reason_zh) == "string" and reason_zh ~= "") and reason_zh or "违反铁律"
		local now = C.now_sec()
		C._mission_fail_pending = {
			reason = reason,
			trigger_at = now + 2.5,
			state = state,
		}
		C._mission_fail_hud_reason = reason
		C.log("铁律判负：" .. reason .. "（2.5 秒后结束任务）", "WARN")
		return true
	end

	C._step_mission_fail = function(state)
		local pending = C._mission_fail_pending
		if type(pending) ~= "table" then return end
		local st = state or pending.state or C.current_game_state()
		if type(st) ~= "table" then
			C._mission_fail_pending = nil
			return
		end
		local mm = st.mission_manager
		if st.game_state == "game_over"
			or C._mission_mm_flag(mm, "get_extraction_done", "extraction_done")
			or C._mission_mm_flag(mm, "get_mission_completed", "mission_completed") then
			C.log("铁律判负取消：任务已结算或撤离成功（原原因：" .. tostring(pending.reason) .. "）", "INFO")
			C._mission_fail_pending = nil
			C._mission_fail_hud_reason = nil
			return
		end
		if st.is_server ~= true then
			C._mission_fail_pending = nil
			C._mission_fail_hud_reason = nil
			return
		end
		if C.now_sec() >= (pending.trigger_at or 0) then
			C._mission_fail_pending = nil
			C._mission_fail_done = true
			C._mission_fail_hud_reason = pending.reason
			if type(st.do_abort_mission) == "function" then
				local ok, err = pcall(st.do_abort_mission, st)
				if not ok then
					C.log_limited("mission_fail:abort", err)
				else
					C.log("铁律判负已执行 do_abort_mission：" .. tostring(pending.reason), "WARN")
				end
			end
		end
	end

	-- ============================================================ 1.7.3 撤离状态公共底子
	-- 原版依据：objective_extract_lz_component.lua:3-10, 182-342 (shuttle_state 0~7) 与 mission_manager.lua:143-153
	-- 0=未解锁/已重置, 1=已投信标待激活/倒计时中, 2=备用90s计时, 3=请求穿梭机落点(4s),
	-- 4=穿梭机引擎进场(2.6s), 5=降落着陆(2.5s), 6=开门登机窗口(abandon_timer=20s), 7=起飞离场
	C.extract_lz_positions = function(state)
		state = state or C.current_game_state()
		local out = {}
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then
			return out
		end
		local ok, lzs = pcall(em.get_slave_entities, em, "objective_extract_lz")
		if not ok or type(lzs) ~= "table" then return out end
		for u in pairs(lzs) do
			if C.unit_alive(u) then
				local p = C._mission_unit_pos(u)
				if p then
					out[#out + 1] = p
				end
			end
		end
		return out
	end

	C._extract_max_shuttle_state = function(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" then return 0 end
		local max_s = 0
		if type(em.get_master_entities) == "function" then
			local ok_m, masters = pcall(em.get_master_entities, em, "objective_extract_lz")
			if ok_m and type(masters) == "table" then
				for u, ctx in pairs(masters) do
					local st = type(ctx) == "table" and ctx.state or nil
					local ss = type(st) == "table" and tonumber(st.shuttle_state) or 0
					if ss > max_s then max_s = ss end
				end
			end
		end
		if type(em.get_slave_entities) == "function" then
			local ok_s, slaves = pcall(em.get_slave_entities, em, "objective_extract_lz")
			if ok_s and type(slaves) == "table" then
				for u, ctx in pairs(slaves) do
					local st = type(ctx) == "table" and ctx.state or nil
					local ss = type(st) == "table" and tonumber(st.shuttle_state) or 0
					if ss > max_s then max_s = ss end
				end
			end
		end
		return max_s
	end

	C._extract_any_beacon_activated = function(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then
			return false
		end
		local ok, beacons = pcall(em.get_slave_entities, em, "extract_beacon")
		if not ok or type(beacons) ~= "table" then return false end
		for u, ctx in pairs(beacons) do
			local st = type(ctx) == "table" and ctx.state or nil
			if type(st) == "table" and st.activated == true then
				return true
			end
		end
		return false
	end

	C.extract_phase = function(state)
		state = state or C.current_game_state()
		if type(state) ~= "table" then return "none" end
		local mm = state.mission_manager
		if C._mission_mm_flag(mm, "get_extraction_done", "extraction_done") then
			return "gone"
		end
		local ss = C._extract_max_shuttle_state(state)
		if ss >= 7 then
			return "gone"
		elseif ss == 6 then
			return "boarding"
		elseif ss >= 3 then
			return "shuttle"
		elseif ss == 2 then
			return "countdown"
		elseif ss == 1 then
			if C._mission_mm_flag(mm, "get_is_extracting", "is_extracting") or C._extract_any_beacon_activated(state) then
				return "countdown"
			end
			return "beacon"
		end
		if C._mission_mm_flag(mm, "get_is_extracting", "is_extracting") or C._extract_any_beacon_activated(state) then
			return "countdown"
		end
		return "none"
	end

	-- ============================================================ 1.7.2 撤离门槛公共底子
	-- 原版依据：objective_extract_lz_component.lua:163-208 (pre_update / update_masters)
	-- 在每台机器上包 ObjectiveExtractLZComponent.pre_update：原函数算出 all_objectives_complete=true 但有门槛未放行，
	-- 且撤离尚未开始（信标未投放、LZ shuttle_state < 1、未在撤离倒计时）时，改回 all_objectives_complete=false 与 objective_data.state="hidden"。
	-- 房主因此不投信标；放行那一帧 was_all_objectives_complete=false、all_objectives_complete=true，原版自动投信标。
	C.add_extract_gate = function(id, fn)
		return C._reg_ordered(C._extract_gates, C._extract_gate_order, id, fn)
	end

	C.eval_extract_gates = function(state)
		local allowed = true
		local hints = {}
		for i = 1, #C._extract_gate_order do
			local id = C._extract_gate_order[i]
			local fn = C._extract_gates[id]
			if type(fn) == "function" then
				local ok, pass, hint = pcall(fn, state)
				if not ok then
					C.log_limited("extract_gate:" .. tostring(id), pass)
				elseif pass == false then
					allowed = false
					if type(hint) == "string" and hint ~= "" then
						hints[#hints + 1] = hint
					end
				end
			end
		end
		return allowed, hints
	end

	C._wrap_extract_lz_pre_update = function(lz_cls)
		if type(lz_cls) ~= "table" or type(lz_cls.pre_update) ~= "function" then
			return false
		end
		if rawget(lz_cls, "_hb_ctl_extract_gate") then
			return true
		end
		local orig_pre = lz_cls.pre_update
		C._extract_gate_post = function(self)
			local state = C.current_game_state()
			local raw_done = (type(self) == "table" and self.all_objectives_complete == true)
			C._extract_raw_all_done = raw_done
			if not raw_done or type(state) ~= "table" then
				C._extract_gate_hints = {}
				return
			end
			-- 撤离已开始（信标已投 / LZ shuttle_state >= 1 / 正在撤离倒计时 / 已撤离结束）后不再拦
			local phase = C.extract_phase(state)
			if phase ~= "none" or C._extract_max_shuttle_state(state) >= 1 then
				C._extract_gate_hints = {}
				return
			end
			-- 也检查场上是否已经存在撤离信标实体
			local em = state.entity_manager
			if type(em) == "table" and type(em.get_slave_entities) == "function" then
				local ok_b, beacons = pcall(em.get_slave_entities, em, "extract_beacon")
				if ok_b and type(beacons) == "table" and next(beacons) ~= nil then
					C._extract_gate_hints = {}
					return
				end
			end
			-- E154 做完即凯旋开启时（仅 mission 图）：其余 K21 撤离门槛全部不生效，且 3 秒凯旋期间不投撤离信标
			if C._mission_is_regular(state) and C.on("k21_instant_win_on", false) then
				self.all_objectives_complete = false
				if type(self.objective_data) == "table" then
					self.objective_data.state = "hidden"
				end
				C._extract_gate_hints = {}
				return
			end
			local allowed, hints = C.eval_extract_gates(state)
			if not allowed then
				self.all_objectives_complete = false
				if type(self.objective_data) == "table" then
					self.objective_data.state = "hidden"
				end
				C._extract_gate_hints = hints
			else
				C._extract_gate_hints = {}
			end
		end
		lz_cls.pre_update = function(self, dt, a1)
			if not C.has_active_params() and next(C._extract_gates) == nil then
				return orig_pre(self, dt, a1)
			end
			local ok, r1, r2, r3 = pcall(orig_pre, self, dt, a1)
			if not ok then
				error(r1, 0)
			end
			pcall(C._extract_gate_post, self)
			return r1, r2, r3
		end
		lz_cls._hb_ctl_extract_gate = true
		C.log("装上了：ObjectiveExtractLZComponent.pre_update (extract_gates)", "INFO")
		return true
	end

	-- ============================================================ 1.7.4 追踪刷怪公共底子
	-- 照 custom_modifiers.lua:849-922 safe_spawn_ring 写法：仅房主、can_get + 同屏上限预算、
	-- 非 nil callback_object、perform_overlap=false、z=100 射线找地、不进 EncounterManager.enemies（不被 40m 清理）。
	C.spawn_tracked = function(state, unit_path, pos, on_spawned, opts)
		state = state or C.current_game_state()
		opts = type(opts) == "table" and opts or {}
		if type(state) ~= "table" or state.is_server ~= true then
			return false
		end
		if type(unit_path) ~= "string" or unit_path == "" or pos == nil then
			return false
		end
		local px = tonumber(pos.x)
		local py = tonumber(pos.y)
		if not C.is_finite(px) or not C.is_finite(py) then
			return false
		end
		local sm = state.spawn_manager
		if type(sm) ~= "table" or type(sm.queue_spawn) ~= "function" then
			return false
		end
		if not C._mission_can_get("unit", unit_path) then
			return false
		end
		-- 阵营包在线检查（如有 generated_level.enemy_package_name 且未显式跳过）
		if not opts.ignore_pkg then
			local boot = rawget(_G, "Boot")
			local pm = type(boot) == "table" and boot.package_manager or nil
			local gl = state.generated_level
			if type(pm) == "table" and type(pm.is_package_online) == "function" and type(gl) == "table" then
				local pkg = type(gl.enemy_package_name) == "string" and gl.enemy_package_name
					or (type(gl.enemy) == "string" and ("resource_packages/race_" .. gl.enemy)) or nil
				if pkg then
					local ok_p, on = pcall(pm.is_package_online, pm, pkg)
					if ok_p and on == false then
						return false
					end
				end
			end
		end
		-- 同屏上限预算（照 custom_modifiers.lua safe_spawn_ring L866-884）
		if not opts.ignore_cap then
			local cur_alive = C._mission_count_alive_enemies(state)
			local gs = rawget(_G, "GameSettings")
			local raw_cap = (type(gs) == "table" and type(gs.MAX_NUM_ALLOWED_ENEMIES) == "number") and gs.MAX_NUM_ALLOWED_ENEMIES or nil
			local max_cap
			if raw_cap ~= nil then
				if raw_cap < 16 then
					max_cap = math.max(0, raw_cap)
				elseif raw_cap <= 20 then
					max_cap = math.max(16, raw_cap - 4)
				else
					max_cap = math.min(150, raw_cap - 4)
				end
			else
				max_cap = 55
			end
			if cur_alive >= max_cap then
				return false
			end
		end

		local failed_fired = false
		local on_failed = type(opts.on_failed) == "function" and opts.on_failed or nil
		local cb = {
			on_entity_spawned = function(_, u, ...)
				if type(on_spawned) == "function" and u ~= nil then
					local ok_cb, err_cb = pcall(on_spawned, u, ...)
					if not ok_cb then
						C.log_limited("spawn_tracked:cb", err_cb)
					end
				end
			end,
			on_entity_spawn_failed = function(_, ...)
				if not failed_fired and on_failed then
					failed_fired = true
					pcall(on_failed, ...)
				end
			end,
			on_entity_spawn_inside_screen_failed = function(_, ...)
				if not failed_fired and on_failed then
					failed_fired = true
					pcall(on_failed, ...)
				end
			end,
		}
		local spawn_pos = C._mission_vec3(px, py, 100)
		local rot = C._mission_quat_z(math.random() * 6.283185)
		local ok_q, err_q = pcall(sm.queue_spawn, sm, unit_path, spawn_pos, rot, cb, nil, nil, false, nil, "spawn_check", false, nil, false)
		if not ok_q then
			C.log_limited("spawn_tracked:queue", err_q)
			return false
		end
		return true
	end

	-- ============================================================ 公共 HUD 注册（判负红字 + 撤离门槛提示）
	bus.hud_add("mission_fail", 10, function(state, now)
		local reason = (type(C._mission_fail_pending) == "table" and C._mission_fail_pending.reason)
			or C._mission_fail_hud_reason
		if type(reason) == "string" and reason ~= "" then
			return {
				{ "铁律判负：" .. reason, C._mission_color(255, 255, 80, 80) },
			}
		end
		return nil
	end)

	bus.hud_add("mission_extract_gates", 40, function(state, now)
		local hints = C._extract_gate_hints
		if type(hints) ~= "table" or #hints == 0 then return nil end
		local col = C._mission_color(255, 255, 210, 80)
		local lines = {}
		for i = 1, #hints do
			local h = hints[i]
			if type(h) == "string" and h ~= "" then
				lines[#lines + 1] = { h, col }
			end
		end
		return #lines > 0 and lines or nil
	end)

	-- ============================================================ E138 / E139 己方护卫目标血量与自回血
	-- 精准按白名单路径识别（严禁按组件名一刀切 #12），同时排除敌军和潜兵
	C.is_escort_objective_unit = function(u)
		if not u or not C.unit_alive(u) then return false end
		if C.is_enemy(u) or C.is_player(u) then return false end
		local U = rawget(_G, "Unit")
		if type(U) == "table" then
			if type(U.get_data) == "function" then
				local ok_d, sp = pcall(U.get_data, u, "settings_path")
				if ok_d and type(sp) == "string" and C.K20_ESCORT_WHITELIST[sp] then
					return true
				end
			end
			if type(U.is_a) == "function" then
				for i = 1, #C.K20_ESCORT_PATHS do
					local ok_a, yes = pcall(U.is_a, u, C.K20_ESCORT_PATHS[i])
					if ok_a and yes == true then
						return true
					end
				end
			end
		end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok_s, s = pcall(lsm.get_settings_by_unit, lsm, u)
			if ok_s and type(s) == "table" then
				if type(s.unit_path) == "string" and C.K20_ESCORT_WHITELIST[s.unit_path] then
					return true
				end
				if type(s.settings_path) == "string" and C.K20_ESCORT_WHITELIST[s.settings_path] then
					return true
				end
			end
		end
		return false
	end

	C._escort_orig_health_decay = function(u, m_hs)
		if type(m_hs) == "table" and type(m_hs.health_info) == "table" and type(m_hs.health_info.health_decay) == "number" then
			return m_hs.health_info.health_decay
		end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok_s, s = pcall(lsm.get_settings_by_unit, lsm, u)
			local hi = ok_s and type(s) == "table" and s.health_info or nil
			if type(hi) == "table" and type(hi.health_decay) == "number" then
				return hi.health_decay
			end
		end
		return 0
	end

	C._send_health_decay = function(u, m_hs, val)
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.queue_command_master) == "function" then
			local ok = pcall(ea.queue_command_master, u, "health", "set_health_decay", val)
			if ok then return true end
		end
		if type(m_hs) == "table" then
			m_hs.hitpoints_decay = (val ~= nil) and val or C._escort_orig_health_decay(u, m_hs)
			return true
		end
		return false
	end

	C.step_k20_escort_hp_regen = function(state)
		if type(state) ~= "table" then return end
		local is_reg = C._mission_is_regular(state)
		local hp_mult = is_reg and C.num("k20_obj_hp", 1.0, 0.25, 5.0) or 1.0
		local regen = is_reg and math.floor(C.num("k20_obj_regen", 0, 0, 30) + 0.5) or 0
		local hp_active = math.abs(hp_mult - 1.0) > 1e-4
		local regen_active = regen > 0

		-- 关掉放回：E138 血量回到 1.0（踩坑 #21）
		if not hp_active and next(C._k20_hp_touched) ~= nil then
			local to_restore = {}
			for u in pairs(C._k20_hp_touched) do to_restore[#to_restore + 1] = u end
			for i = 1, #to_restore do
				local u = to_restore[i]
				if C.unit_alive(u) and type(bus.apply_unit_hp) == "function" then
					pcall(bus.apply_unit_hp, state, u, 1.0)
				end
				C._k20_hp_touched[u] = nil
			end
		end

		-- 关掉放回：E139 自回血传 nil 还原原版 health_decay（踩坑 #21）
		if not regen_active and next(C._k20_regen_applied) ~= nil then
			local to_restore = {}
			for u in pairs(C._k20_regen_applied) do to_restore[#to_restore + 1] = u end
			for i = 1, #to_restore do
				local u = to_restore[i]
				if C.unit_alive(u) then
					local m_hs = C.health_master_state(state, u)
					if m_hs ~= nil then
						C._send_health_decay(u, m_hs, nil)
					end
				end
				C._k20_regen_applied[u] = nil
			end
		end

		if not hp_active and not regen_active then return end

		local em = state.entity_manager
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then return end
		local ok_h, h_units = pcall(em.get_slave_entities, em, "health")
		if not ok_h or type(h_units) ~= "table" then return end

		for u in pairs(h_units) do
			if C.is_escort_objective_unit(u) and not C.is_unit_dead(state, u) then
				if hp_active and type(bus.apply_unit_hp) == "function" then
					pcall(bus.apply_unit_hp, state, u, hp_mult)
					C._k20_hp_touched[u] = true
				end
				if regen_active then
					local m_hs = C.health_master_state(state, u)
					if type(m_hs) == "table" then
						-- health_component.lua:221 hitpoints_real = hitpoints_real - hitpoints_decay * dt（负数回血，在原值上叠加）
						local orig_decay = C._escort_orig_health_decay(u, m_hs)
						local want_decay = orig_decay - regen
						if C._k20_regen_applied[u] ~= want_decay or (type(m_hs.hitpoints_decay) == "number" and math.abs(m_hs.hitpoints_decay - want_decay) > 1e-4) then
							C._send_health_decay(u, m_hs, want_decay)
							C._k20_regen_applied[u] = want_decay
						end
					end
				end
			end
		end
	end

	-- ============================================================ E140 防守占点速度补全
	-- 老字段 514 obj_hold_speed 在 custom_modifiers.lua:5967/6009 已管 ObjectiveHoldObjectComponent 与 ObjectiveDefendObjectComponent，
	-- 这里补全 ObjectiveInteractObjectComponent（钻机/防空/采油泵/SAM 等）的 countdown 阶段，绝不重复乘已管组件。
	-- 原版依据：objective_interact_object_component.lua:477-485
	C._wrap_interact_hold_speed = function(oi_cls)
		if type(oi_cls) ~= "table" or type(oi_cls.update_masters) ~= "function" then
			return false
		end
		if rawget(oi_cls, "_hb_ctl_interact_speed") then
			return true
		end
		local orig_um = oi_cls.update_masters
		oi_cls.update_masters = function(self, entities, dt, ...)
			local mult = C.num("obj_hold_speed", 1.0, 0.25, 3.0)
			if math.abs(mult - 1.0) <= 1e-4 or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end
			local pre = nil
			pcall(function()
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					local cs = type(st) == "table" and st.current_stage or nil
					if type(st) == "table" and st.mission_state == "pending"
						and (tonumber(st.event_duration) or 0) <= 0
						and type(cs) == "table" and cs.interact_type == "countdown"
						and type(cs.event_countdown) == "number" and cs.event_countdown > 0 then
						local cur_cd = type(st.event_countdown) == "number"
							and st.event_countdown
							or (cs.event_countdown - (tonumber(st.progress) or 0))
						if not pre then pre = {} end
						pre[u] = {
							stage_idx = st.current_stage_index,
							prev_cd = cur_cd,
							total = cs.event_countdown,
						}
					end
				end
			end)

			local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			if not ok then
				error(r1, 0)
			end

			if pre then
				pcall(function()
					for u, rec in pairs(pre) do
						local ctx = entities[u]
						local st = type(ctx) == "table" and ctx.state or nil
						local cs = type(st) == "table" and st.current_stage or nil
						if type(st) == "table" and st.mission_state == "pending"
							and st.current_stage_index == rec.stage_idx
							and type(cs) == "table" and cs.interact_type == "countdown"
							and type(st.event_countdown) == "number" and st.event_countdown < rec.prev_cd then
							local step = rec.prev_cd - st.event_countdown
							local new_cd = math.max(0, rec.prev_cd - step * mult)
							st.event_countdown = new_cd
							st.progress = math.max(0, math.floor(rec.total - new_cd))
							st.dirty = true
						end
					end
				end)
			end

			return r1, r2, r3
		end
		oi_cls._hb_ctl_interact_speed = true
		C.log("装上了：ObjectiveInteractObjectComponent.update_masters (obj_hold_speed)", "INFO")
		return true
	end

	-- ============================================================ E137 盲盒隐藏全部任务点
	-- 原版依据：generated_level.lua:1612-1639, 1852-1878；mission_manager.lua:648-697 (handle_objective_hidden)；hud.lua:3621-3660
	-- 仅对原版支持 handle_objective_hidden 的 6 类常规任务组件标隐藏，原版不支持的列车/扫雷/刺杀等自动豁免。
	-- 用本关种子 + 目标 group 确定性生成搜索圈 offset 与 radius，所有机器各自算出完全一致的搜索圈。
	C._build_hidden_data = function(state, obj, comp_idx)
		local seed = type(C.enemy_mission_seed) == "function" and C.enemy_mission_seed(state) or 1337
		local gid = tonumber(obj.group) or comp_idx or 1
		local r1 = C._mission_det_rand(seed, gid * 17 + comp_idx, 101)
		local r2 = C._mission_det_rand(seed, gid * 17 + comp_idx, 202)
		local r3 = C._mission_det_rand(seed, gid * 17 + comp_idx, 303)
		local radius = 75 + r1 * 25
		local dist = radius * r2 * 0.8
		local angle = r3 * math.pi * 2
		local ox = math.cos(angle) * dist
		local oy = math.sin(angle) * dist
		-- 照 generated_level.lua:1872-1877 把搜索圈中心拉回地图合法边界内
		local gl = type(state) == "table" and state.generated_level or nil
		if type(gl) == "table" and type(gl.get_closest_position_on_level) == "function"
			and type(obj.position) == "table" and obj.position[1] ~= nil then
			local base_p = C._mission_unbox_vec3(obj.position[1])
			if base_p and C.is_finite(base_p.x) and C.is_finite(base_p.y) then
				local target_p = C._mission_vec3(base_p.x + ox, base_p.y + oy, 0)
				local ok_c, clamped = pcall(gl.get_closest_position_on_level, gl, target_p)
				if ok_c and clamped and C.is_finite(clamped.x) and C.is_finite(clamped.y) then
					ox = ox + (clamped.x - target_p.x)
					oy = oy + (clamped.y - target_p.y)
				end
			end
		end
		return {
			icon = "icon_map_search_zone_01",
			offset = C._mission_box_vec3(ox, oy, 0),
			radius = radius,
		}
	end

	C._restore_k20_hidden_objs = function()
		if next(C._k20_hidden_processed) == nil and next(C._k20_hidden_slaves) == nil then
			return
		end
		for obj, tag in pairs(C._k20_hidden_processed) do
			if type(obj) == "table" and type(tag) == "table" and obj.objective_hidden_data == tag then
				obj.objective_hidden_data = nil
			end
		end
		for st, obj in pairs(C._k20_hidden_slaves) do
			if type(st) == "table" then
				local tag = C._k20_hidden_processed[obj]
				if type(tag) == "table" then
					st.objective_hidden = false
				end
			end
		end
		C._k20_hidden_processed = setmetatable({}, { __mode = "k" })
		C._k20_hidden_slaves = setmetatable({}, { __mode = "k" })
	end

	C.step_k20_hide_objectives = function(state)
		if type(state) ~= "table" then return end
		local active = C._mission_is_regular(state) and C.on("k20_hide_obj_on", false)
		if not active then
			C._restore_k20_hidden_objs()
			return
		end
		local em = state.entity_manager
		if type(em) ~= "table" or type(em.components) ~= "table" or type(em.get_slave_entities) ~= "function" then
			return
		end
		for ci = 1, #C.K20_HIDE_COMPONENTS do
			local cname = C.K20_HIDE_COMPONENTS[ci]
			local comp = em.components[cname]
			local obj_map = type(comp) == "table" and type(comp.objective_data) == "table" and comp.objective_data or nil
			if obj_map then
				local ok_s, slaves = pcall(em.get_slave_entities, em, cname)
				if ok_s and type(slaves) == "table" then
					for u, ctx in pairs(slaves) do
						local st = type(ctx) == "table" and ctx.state or nil
						local oi = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.objective_info or nil
						if type(st) == "table" and not (type(oi) == "table" and oi.ignore_objective_logic) then
							local lvl = C._mission_unit_level(u)
							local obj = (lvl ~= nil) and obj_map[lvl] or nil
							if type(obj) == "table" and obj.state == "pending" and obj.hide_on_map ~= true then
								local proc = C._k20_hidden_processed[obj]
								if proc == nil then
									if obj.objective_hidden_data ~= nil then
										-- 原版自带的隐藏目标：登记为 vanilla 不动它
										C._k20_hidden_processed[obj] = "vanilla"
									else
										local hdata = C._build_hidden_data(state, obj, ci)
										obj.objective_hidden_data = hdata
										C._k20_hidden_processed[obj] = hdata
										st.objective_hidden = true
										st.objective_hidden_check_timer = 0
										C._k20_hidden_slaves[st] = obj
									end
								elseif type(proc) == "table" and obj.objective_hidden_data == proc and not C._k20_hidden_slaves[st] then
									-- 同一目标地块上的其余实体（如多虫巢）在未被发现前一起标隐藏，保证走近任一个都能触发原版发现
									st.objective_hidden = true
									st.objective_hidden_check_timer = 0
									C._k20_hidden_slaves[st] = obj
								end
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ E142 终端密码加长加密（含扫雷豁免）
	-- 原版依据：interact_utility.lua:17-33；全库仅 3 调用方：
	--   ObjectiveInteractObjectComponent (setup_master:40, update_slaves:641)
	--   ExtractBeaconComponent (setup_master:42, setup_slave:130)
	--   HiddenSweepObjectComponent (setup_master:36, update_slaves:204)
	-- 包装 HiddenSweepObjectComponent 的两处入口维护重入计数，精准识别扫雷拆弹；
	-- 主从均用同种子 Randomizer 在 table.clone 后的独立 combo 上运行，加长用同一个 randomizer 保证全端完全一致，封顶 16 键。
	C._wrap_sweep_combo_tag = function(hs_cls)
		if type(hs_cls) ~= "table" then return false end
		if rawget(hs_cls, "_hb_ctl_sweep_tag") then return true end
		local wrapped = false
		for _, mname in ipairs({ "setup_master", "update_slaves" }) do
			if type(hs_cls[mname]) == "function" then
				local orig_fn = hs_cls[mname]
				hs_cls[mname] = function(self, a1, a2, a3)
					if not C.has_active_params() then
						return orig_fn(self, a1, a2, a3)
					end
					C._k20_in_sweep_combo = (C._k20_in_sweep_combo or 0) + 1
					local ok, r1, r2, r3 = pcall(orig_fn, self, a1, a2, a3)
					C._k20_in_sweep_combo = math.max(0, (C._k20_in_sweep_combo or 1) - 1)
					if not ok then
						error(r1, 0)
					end
					return r1, r2, r3
				end
				wrapped = true
			end
		end
		if wrapped then
			hs_cls._hb_ctl_sweep_tag = true
			C.log("装上了：HiddenSweepObjectComponent (k20_code_sweep_exempt)", "INFO")
		end
		return wrapped
	end

	C._wrap_interact_combo = function(iu)
		if type(iu) ~= "table" or type(iu.modify_random_combo_inputs) ~= "function" then
			return false
		end
		if rawget(iu, "_hb_ctl_code_len") then
			return true
		end
		local orig_mod = iu.modify_random_combo_inputs
		iu.modify_random_combo_inputs = function(randomizer, combo, ...)
			local ok, r1, r2, r3 = pcall(orig_mod, randomizer, combo, ...)
			if not ok then
				error(r1, 0)
			end
			pcall(function()
				local fc = rawget(_G, "FlowCallbacks")
				local state = C.current_game_state() or C._k20_entering_state or (type(fc) == "table" and fc.current_state or nil)
				if not C._mission_is_regular(state) then return end
				local mult = C.num("k20_code_mult", 1.0, 1.0, 2.5)
				if mult <= 1.0 + 1e-4 then return end
				if (C._k20_in_sweep_combo or 0) > 0 and C.on("k20_code_sweep_exempt_on", true) then
					return
				end
				if type(combo) ~= "table" or #combo <= 0 or randomizer == nil then return end
				-- D 审查加固：同一张 combo 表只加长一次（防万一浅拷贝重复传入被反复加长）
				if C._k20_combo_extended[combo] then return end
				local orig_len = #combo
				local target_len = math.min(16, math.max(orig_len, math.floor(orig_len * mult + 0.5)))
				if target_len <= orig_len then return end
				C._k20_combo_extended[combo] = true
				for i = orig_len + 1, target_len do
					local ok_r, rv = pcall(randomizer.random, randomizer, 0, 3)
					if not ok_r or type(rv) ~= "number" then break end
					local idx = math.floor(rv) % 4
					combo[i] = C.K20_COMBO_DIRS[idx] or "up"
				end
			end)
			return r1, r2, r3
		end
		iu._hb_ctl_code_len = true
		C.log("装上了：InteractUtility.modify_random_combo_inputs (k20_code_mult)", "INFO")
		return true
	end

	-- ============================================================ E143 搬运箱摔地无伤震荡波
	-- 原版依据：character_state_carry.lua:53-75, 256-260；objective_carry_object_component.lua:264-378；carry_vehicle.lua:186-218；
	-- explosion_manager.lua:144-222；status_settings.lua:89-100, 206-210, 570-577；helldiver_private_01 (status_info.authoritative=true, stun immune=true, knockdown 可受击倒)。
	-- 只在箱子主端（ObjectiveCarryObjectComponent.update_masters）触发一次：同帧检测 had_carrier true->false 且非交付、非上车、非掉深渊；
	-- 走 ExplosionManager:do_explosion 原版通道：center_power=0, blast_power=0, force=0, ignore_self=true,
	-- hit_status_effects={"regular_knockdown","flashbang_stun","flashbang_slow"}，并用 with_overrides 绕开 203 全局爆炸半径倍率。
	C._trigger_carry_shockwave = function(state, carry_unit, pos, radius)
		if type(state) ~= "table" or type(state.explosion_manager) ~= "table" or not pos then
			return false
		end
		local exm = state.explosion_manager
		if type(exm.do_explosion) ~= "function" then return false end
		local r = C.clamp(tonumber(radius) or 5, 3, 8)
		local info = {
			blast_radius = r,
			center_radius = r,
			blast_power = 0,
			center_power = 0,
			force = 0,
			armorpiercing = false,
			ignore_self = true,
			ignore_armor = false,
			ignore_status_effects_if_no_damage = false,
			hit_status_effects = { "regular_knockdown", "flashbang_stun", "flashbang_slow" },
			audio = "wep_handgrenade",
		}
		-- 选已加载的现成粒子（校验 can_get 防闪退，没有就不填粒子）
		local es = rawget(_G, "EffectSettings")
		local cand_eff = type(es) == "table" and type(es.airstrike) == "table" and type(es.airstrike.default) == "table" and es.airstrike.default.particle or nil
		if type(cand_eff) == "string" and C._mission_can_get("particles", cand_eff) then
			info.effect = cand_eff
		end
		local box = C._mission_box_vec3(pos.x, pos.y, C.is_finite(pos.z) and pos.z or 0)
		local cm = rawget(_G, "CustomModifiersMod")
		local do_call = function()
			return exm:do_explosion(carry_unit, box, info, carry_unit, nil)
		end
		-- 用 with_overrides 临时令 exp_rad_mult=1 / exp_dmg_mult=1 / exp_chain=false，不吃 203 全局爆炸半径倍率
		if type(cm) == "table" and type(cm.param) == "function" then
			local orig_param = cm.param
			local orig_param_on = cm.param_on
			local ov = {
				param = function(k, def, ...)
					if k == "exp_rad_mult" or k == "exp_dmg_mult" then return 1.0 end
					if k == "exp_chain" then return false end
					return orig_param(k, def, ...)
				end,
			}
			if type(orig_param_on) == "function" then
				ov.param_on = function(k, ...)
					if k == "exp_chain" then return false end
					return orig_param_on(k, ...)
				end
			end
			local ok, err = pcall(C.with_overrides, cm, ov, do_call)
			if not ok then
				C.log_limited("k20_carry_shock", err)
				return false
			end
			return true
		end
		local ok, err = pcall(do_call)
		if not ok then
			C.log_limited("k20_carry_shock", err)
			return false
		end
		return true
	end

	C._wrap_carry_shock = function(oc_cls)
		if type(oc_cls) ~= "table" or type(oc_cls.update_masters) ~= "function" then
			return false
		end
		if rawget(oc_cls, "_hb_ctl_carry_shock") then
			return true
		end
		local orig_um = oc_cls.update_masters
		oc_cls.update_masters = function(self, entities, dt, ...)
			local state = C.current_game_state()
			if not C._mission_is_regular(state) or not C.on("k20_carry_shock_on", false) or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end
			local had_before = nil
			pcall(function()
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and st.mission_state == "pending" and st.had_carrier == true then
						if not had_before then had_before = {} end
						had_before[u] = true
					end
				end
			end)

			local ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			if not ok then
				error(r1, 0)
			end

			if had_before then
				pcall(function()
					local rad = math.floor(C.num("k20_carry_shock_r", 5, 3, 8) + 0.5)
					local now = C.now_sec()
					for u in pairs(had_before) do
						local ctx = entities[u]
						local st = type(ctx) == "table" and ctx.state or nil
						if type(st) == "table"
							and st.had_carrier == false
							and not C.unit_alive(st.carrier)
							and st.mission_state == "pending"
							and st.drop_off_unit == nil
							and (st.pickup_state == nil or st.pickup_state == 0) then
							local last_t = C._k20_carry_shock_cd[u] or 0
							if (now - last_t) >= 0.5 then
								local pos = C._mission_unit_pos(u) or C._mission_unbox_vec3(st.position)
								if pos and (not C.is_finite(pos.z) or pos.z >= -1) then
									C._k20_carry_shock_cd[u] = now
									C._trigger_carry_shockwave(state, u, pos, rad)
								end
							end
						end
					end
				end)
			end

			return r1, r2, r3
		end
		oc_cls._hb_ctl_carry_shock = true
		C.log("装上了：ObjectiveCarryObjectComponent.update_masters (k20_carry_shock)", "INFO")
		return true
	end

	-- ============================================================ E144 开局随机野生雷区
	-- 原版依据：
	--   1) gameobjects/mine_01 在常驻包 resource_packages/mission_common (68e5a323f59aa64c)，StateMissionStart/StateGame 无条件加载；
	--   2) MineComponent.setup_master:105 owner_unit 可选，entity_mine_upgradeable 无 time_to_live；
	--   3) minedrop_component.lua:63 entity_spawner:spawn_entity("gameobjects/mine_01", pos, rot, nil, { upgrade_value = 0 })；
	--   4) network_object_settings.lua:1412-1415 mine.owner_unit 为网络同步字段，主从双端按首次见到的 owner_unit 区分玩家雷与野生雷。
	C._track_mine_unit = function(u, st)
		if not u or type(st) ~= "table" then return end
		if st.owner_unit ~= nil then
			C._k20_player_mines[u] = true
		end
	end

	C._wrap_mine_track = function(mc_cls)
		if type(mc_cls) ~= "table" then return false end
		if rawget(mc_cls, "_hb_ctl_wild_mine_track") then return true end
		local wrapped = false
		if type(mc_cls.setup_slave) == "function" then
			local orig_ss = mc_cls.setup_slave
			mc_cls.setup_slave = function(self, unit, ctx, ...)
				local ok, r1, r2, r3 = pcall(orig_ss, self, unit, ctx, ...)
				if not ok then error(r1, 0) end
				local st = type(ctx) == "table" and ctx.state or nil
				pcall(C._track_mine_unit, unit, st)
				return r1, r2, r3
			end
			wrapped = true
		end
		if type(mc_cls.update_slaves) == "function" then
			local orig_us = mc_cls.update_slaves
			C._k20_track_player_mines = function(entities)
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and st.owner_unit ~= nil then
						C._k20_player_mines[u] = true
					end
				end
			end
			mc_cls.update_slaves = function(self, entities, dt, a1)
				if not C.has_active_params() or C.num("k20_wild_mines", 0, 0, 60) <= 0 then
					return orig_us(self, entities, dt, a1)
				end
				local ok, r1, r2, r3 = pcall(orig_us, self, entities, dt, a1)
				if not ok then error(r1, 0) end
				if type(entities) == "table" then
					pcall(C._k20_track_player_mines, entities)
				end
				return r1, r2, r3
			end
			wrapped = true
		end
		if wrapped then
			mc_cls._hb_ctl_wild_mine_track = true
			C.log("装上了：MineComponent (k20_wild_mine_track)", "INFO")
		end
		return wrapped
	end

	-- 供 custom_modifiers.lua 1.6.3 两处 mine_safe 判断调用：返回 true 表示这是无视「地雷不炸队友」的野生雷
	C.is_wild_mine = function(mine_unit)
		if not mine_unit or not C.unit_alive(mine_unit) then return false end
		if not C.on("k20_wild_mine_ff_on", true) then return false end
		if C.num("k20_wild_mines", 0, 0, 60) <= 0 then return false end
		if C._k20_player_mines[mine_unit] then return false end
		if C._k20_wild_mines[mine_unit] then return true end
		-- 客机/非本机生成：检查是否动态生成的 mine 组件且同步状态无 owner_unit
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.has_component) == "function" then
			local ok_h, has = pcall(ea.has_component, mine_unit, "mine")
			if not (ok_h and has == true) then return false end
		end
		if C._mission_unit_level(mine_unit) ~= nil then
			return false
		end
		local state = C.current_game_state()
		local mst = C.comp_master_state(state, "mine", mine_unit)
		local sst = C.comp_slave_state(state, "mine", mine_unit)
		local st = mst or sst
		if type(st) ~= "table" then return false end
		if st.owner_unit ~= nil then
			C._k20_player_mines[mine_unit] = true
			return false
		end
		return true
	end

	C._wild_mine_ground_pos = function(state, rx, ry)
		local wp = type(state) == "table" and state.world_proxy or nil
		local W = rawget(_G, "World")
		local PW = rawget(_G, "PhysicsWorld")
		if type(PW) ~= "table" or type(PW.immediate_raycast) ~= "function" then
			return nil
		end
		local pw = nil
		if type(wp) == "table" then
			if type(wp.get_physics_world) == "function" then
				local ok, p = pcall(wp.get_physics_world, wp)
				if ok then pw = p end
			end
			if pw == nil and type(wp.get_world) == "function" and type(W) == "table" and type(W.physics_world) == "function" then
				local ok_w, world = pcall(wp.get_world, wp)
				if ok_w and world then
					local ok_p, p = pcall(W.physics_world, world)
					if ok_p then pw = p end
				end
			end
		end
		if pw == nil and type(state.physics_world) ~= "nil" then
			pw = state.physics_world
		end
		if pw == nil then return nil end
		local V3 = rawget(_G, "Vector3")
		local down = (type(V3) == "table" and type(V3.down) == "function" and V3.down()) or C._mission_vec3(0, 0, -1)
		local from = C._mission_vec3(rx, ry, 20)
		local ok_r, hit, hit_pos, _, _, hit_actor = pcall(PW.immediate_raycast, pw, from, down, 25, "closest", "collision_filter", "explosive_ground_only")
		if not ok_r or not hit or hit_pos == nil then
			return nil
		end
		local hz = tonumber(hit_pos.z)
		if not C.is_finite(hz) or hz <= -0.5 or hz >= 0.5 then
			return nil
		end
		if hit_actor ~= nil then
			local Act = rawget(_G, "Actor")
			local U = rawget(_G, "Unit")
			if type(Act) == "table" and type(Act.unit) == "function" then
				local ok_u, gu = pcall(Act.unit, hit_actor)
				if not ok_u or not gu then return nil end
				if type(U) == "table" and type(U.has_data) == "function" then
					local ok_d, has_sp = pcall(U.has_data, gu, "surface_properties")
					if ok_d and has_sp == false then return nil end
				end
			end
		end
		return hit_pos
	end

	C.step_k20_wild_mines = function(state)
		if type(state) ~= "table" or state.is_server ~= true then return end
		if C._k20_wild_mine_done then return end
		if not C._mission_is_regular(state) then return end
		local want = math.floor(C.num("k20_wild_mines", 0, 0, 60) + 0.5)
		if want <= 0 then return end
		if C._k20_wild_mine_count >= want then
			C._k20_wild_mine_done = true
			return
		end
		-- 等开局 1.0 秒或已有活着的潜兵后再铺雷，确保地图物理世界与出生点/撤离点就绪
		local avs = C.all_alive_avatars(state)
		local mt = type(bus.mission_time) == "function" and bus.mission_time() or 0
		if #avs == 0 and mt < 1.0 then
			return
		end
		-- 硬前提校验：必须 can_get("unit", "gameobjects/mine_01")、有 entity_spawner 与 generated_level
		if not C._mission_can_get("unit", C.K20_WILD_MINE_PATH) then
			C._k20_wild_mine_done = true
			C.log("野生雷区跳过：Application.can_get(\"unit\", \"gameobjects/mine_01\") 为假", "WARN")
			return
		end
		local esp = state.entity_spawner
		local gl = state.generated_level
		if type(esp) ~= "table" or type(esp.spawn_entity) ~= "function" or type(gl) ~= "table" or type(gl.get_size) ~= "function" then
			C._k20_wild_mine_done = true
			return
		end
		local ok_sz, gw, gh = pcall(gl.get_size, gl)
		if not ok_sz or not C.is_finite(gw) or not C.is_finite(gh) or gw <= 0 or gh <= 0 then
			C._k20_wild_mine_done = true
			return
		end
		local max_x = (gw + 1) * 24
		local max_y = (gh + 1) * 24
		local margin = 12
		if max_x <= margin * 2 + 4 or max_y <= margin * 2 + 4 then
			margin = 2
		end

		-- 收集 30 米禁区坐标：出生点、活潜兵、撤离点
		local safe_pts = {}
		local rp = C._mission_unbox_vec3(state.respawn_position)
		if rp and C.is_finite(rp.x) and C.is_finite(rp.y) then
			safe_pts[#safe_pts + 1] = rp
		end
		for i = 1, #avs do
			local p = C._mission_unit_pos(avs[i])
			if p then safe_pts[#safe_pts + 1] = p end
		end
		local lzs = C.extract_lz_positions(state)
		for i = 1, #lzs do
			safe_pts[#safe_pts + 1] = lzs[i]
		end

		local max_attempts = math.max(want * 10, 60)
		local batch_spawned = 0
		local batch_tries = 0
		while C._k20_wild_mine_count < want and C._k20_wild_mine_attempts < max_attempts and batch_spawned < 10 and batch_tries < 80 do
			C._k20_wild_mine_attempts = C._k20_wild_mine_attempts + 1
			batch_tries = batch_tries + 1
			local rx = margin + math.random() * (max_x - margin * 2)
			local ry = margin + math.random() * (max_y - margin * 2)
			local cand = C._mission_vec3(rx, ry, 0)
			local on_lvl = true
			if type(gl.is_position_on_level) == "function" then
				local ok_on, yes = pcall(gl.is_position_on_level, gl, cand)
				on_lvl = ok_on and yes == true
			end
			if on_lvl then
				local too_close = false
				for i = 1, #safe_pts do
					local dx = rx - safe_pts[i].x
					local dy = ry - safe_pts[i].y
					if (dx * dx + dy * dy) < 900 then -- 30m 禁区
						too_close = true
						break
					end
				end
				if not too_close then
					for i = 1, #C._k20_wild_mine_positions do
						local mp = C._k20_wild_mine_positions[i]
						local dx = rx - mp.x
						local dy = ry - mp.y
						if (dx * dx + dy * dy) < 16 then -- 同雷间隔 >= 4m
							too_close = true
							break
						end
					end
				end
				if not too_close then
					local hit_pos = C._wild_mine_ground_pos(state, rx, ry)
					if hit_pos ~= nil then
						local rot = C._mission_quat_z(math.random() * 6.283185)
						local ok_sp, mu = pcall(esp.spawn_entity, esp, C.K20_WILD_MINE_PATH, hit_pos, rot, nil, { upgrade_value = 0 })
						if ok_sp and mu ~= nil then
							C._k20_wild_mines[mu] = true
							C._k20_wild_mine_count = C._k20_wild_mine_count + 1
							C._k20_wild_mine_positions[#C._k20_wild_mine_positions + 1] = { x = hit_pos.x, y = hit_pos.y }
							batch_spawned = batch_spawned + 1
						end
					end
				end
			end
		end

		if C._k20_wild_mine_count >= want or C._k20_wild_mine_attempts >= max_attempts then
			C._k20_wild_mine_done = true
			C.log(string.format("野生雷区铺设完成：%d/%d 颗（尝试 %d 次）", C._k20_wild_mine_count, want, C._k20_wild_mine_attempts), "INFO")
		end
	end

	-- ============================================================ E145 刺杀目标濒死逃窜与召唤护卫
	-- 原版依据：objective_assassinate_component.lua:207, 236-242 (despawn_radius=60m), network_object_settings.lua:1099 (enemy_unit 同步),
	-- enemy_component.lua:937-946 (EnemyHelper.calculate_movement(helper, wanted_dir, wanted_speed * slow_mult, ...))。
	-- 血量首次跌破 70% / 35% 各触发一次 8 秒逃跑 + 房主召护卫；
	-- 移速走批次 5 C.add_enemy_speed_contrib；方向在目标主端通过 EnemyComponent.update_masters + with_overrides 改传参不改 state；
	-- 距最近活潜兵 > 40m 停止背离防触发原版 60m despawn 重刷满血。
	C._closest_alive_player_info = function(state, pos)
		if not pos then return nil, math.huge end
		local avs = C.all_alive_avatars(state)
		local best_p, best_d2 = nil, math.huge
		for i = 1, #avs do
			local av = avs[i]
			if av and not C.is_unit_dead(state, av) then
				local ap = C._mission_unit_pos(av)
				if ap then
					local dx = pos.x - ap.x
					local dy = pos.y - ap.y
					local d2 = dx * dx + dy * dy
					if d2 < best_d2 then
						best_d2 = d2
						best_p = ap
					end
				end
			end
		end
		if not best_p then return nil, math.huge end
		return best_p, math.sqrt(best_d2)
	end

	C._spawn_k20_flee_guards = function(state, center_pos, count)
		if type(state) ~= "table" or state.is_server ~= true or not center_pos or count <= 0 then
			return 0
		end
		local race = (type(C.current_race) == "function" and C.current_race(state)) or (type(state.generated_level) == "table" and state.generated_level.enemy) or "bugs"
		local raw_pool = C.K20_FLEE_GUARD_POOL[race] or C.K20_FLEE_GUARD_POOL.bugs
		local pool = {}
		for i = 1, #raw_pool do
			if C._mission_can_get("unit", raw_pool[i]) then
				pool[#pool + 1] = raw_pool[i]
			end
		end
		if #pool == 0 then
			local cm = rawget(_G, "CustomModifiersMod")
			if type(cm) == "table" and type(cm.safe_spawn_ring) == "function" then
				local ok, n = pcall(cm.safe_spawn_ring, state, center_pos, count, "mixed", 4, 10)
				return (ok and type(n) == "number") and n or 0
			end
			return 0
		end
		local spawned = 0
		local start_off = math.random(0, #pool - 1)
		for i = 1, count do
			local angle = (i / math.max(1, count)) * 6.283185 + math.random() * 0.5
			local dist = 4 + math.random() * 6
			local gpos = C._mission_vec3(center_pos.x + math.cos(angle) * dist, center_pos.y + math.sin(angle) * dist, 0)
			local upath = pool[((start_off + i - 1) % #pool) + 1]
			if C.spawn_tracked(state, upath, gpos) then
				spawned = spawned + 1
			else
				break -- 触发同屏上限后立即停刷
			end
		end
		return spawned
	end

	C.is_k20_fleeing = function(state, unit, now)
		if not unit then return false end
		local rec = C._k20_flee_state[unit]
		if type(rec) ~= "table" then return false end
		now = now or C.now_sec()
		if now >= (rec.until_t or 0) then return false end
		if not C._mission_is_regular(state) or not C.on("k20_flee_on", false) then return false end
		local pos = C._mission_unit_pos(unit)
		local _, dist = C._closest_alive_player_info(state, pos)
		return dist <= 40.0
	end

	C._register_k20_flee_speed = function()
		if C._k20_flee_speed_reg then return true end
		if type(C.add_enemy_speed_contrib) ~= "function" then return false end
		C.add_enemy_speed_contrib("k20_flee", function(state, unit)
			if C.is_k20_fleeing(state, unit) then
				return C.num("k20_flee_speed", 1.5, 1.2, 2.0)
			end
			return 1.0
		end, function()
			return C.on("k20_flee_on", false) and next(C._k20_flee_state) ~= nil
		end, { live = true }) -- 超过 40m 必须立刻恢复原速（防原版 60m despawn），不进 0.25 秒倍率缓存
		C._k20_flee_speed_reg = true
		return true
	end

	C.step_k20_assassinate_flee = function(state)
		if type(state) ~= "table" then return end
		if not C._mission_is_regular(state) or not C.on("k20_flee_on", false) then
			if next(C._k20_flee_state) ~= nil then
				C._k20_flee_state = setmetatable({}, { __mode = "k" })
			end
			return
		end
		local em = state.entity_manager
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then return end
		local ok_a, objs = pcall(em.get_slave_entities, em, "objective_assassinate")
		if not ok_a or type(objs) ~= "table" then return end

		local now = C.now_sec()
		local guards = math.floor(C.num("k20_flee_guards", 4, 0, 6) + 0.5)
		for _, ctx in pairs(objs) do
			local ost = type(ctx) == "table" and ctx.state or nil
			local eu = type(ost) == "table" and ost.enemy_unit or nil
			if eu and C.unit_alive(eu) and C.is_enemy(eu) then
				-- 用从端血量判阈值（主客机均看得到）
				local s_hs = C.health_slave_state(state, eu)
				local m_hs = C.health_master_state(state, eu)
				local hs = s_hs or m_hs
				if type(hs) == "table" and hs.is_dead ~= true then
					local hp = tonumber(s_hs and s_hs.hitpoints) or tonumber(m_hs and m_hs.hitpoints_real) or tonumber(hs.hitpoints)
					local max_hp = tonumber(hs.max_hitpoints) or tonumber(m_hs and m_hs.max_hitpoints) or 0
					if C.is_finite(hp) and C.is_finite(max_hp) and max_hp > 0 and hp > 0 then
						local ratio = hp / max_hp
						local rec = C._k20_flee_state[eu]
						if not rec then
							rec = { p70 = false, p35 = false, until_t = 0 }
							C._k20_flee_state[eu] = rec
						end
						local triggered = false
						if ratio < 0.70 and not rec.p70 then
							rec.p70 = true
							triggered = true
						end
						if ratio < 0.35 and not rec.p35 then
							rec.p35 = true
							triggered = true
						end
						if triggered then
							rec.until_t = now + 8.0
							if state.is_server == true and guards > 0 then
								local tpos = C._mission_unit_pos(eu)
								if tpos then
									C._spawn_k20_flee_guards(state, tpos, guards)
								end
							end
						end
					end
				end
			end
		end
	end

	-- 链式包装 EnemyComponent.update_masters：仅在目标主端且处于逃跑期且距最近潜兵 <= 40m 时，
	-- 用 with_overrides 临时改传进 EnemyHelper.calculate_movement 的方向参数，绝不改 state。
	C._wrap_k20_flee_dir = function(ec)
		if type(ec) ~= "table" or type(ec.update_masters) ~= "function" then
			return false
		end
		if rawget(ec, "_hb_ctl_k20_flee_dir") then
			return true
		end
		-- 若批次 5 移速拦截尚未装，先让它装在内层，保证 calculate_movement 调用顺序为 speed -> dir -> orig
		if type(C._wrap_enemy_speed) == "function" and not rawget(ec, "_hb_ctl_enemy_speed") then
			pcall(C._wrap_enemy_speed, ec)
		end
		local orig_um = ec.update_masters
		ec.update_masters = function(self, entities, dt, ...)
			if not C.on("k20_flee_on", false) or next(C._k20_flee_state) == nil or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end
			local state = C.current_game_state()
			if not C._mission_is_regular(state) then
				return orig_um(self, entities, dt, ...)
			end
			local eh = rawget(_G, "EnemyHelper")
			if type(eh) ~= "table" or type(eh.calculate_movement) ~= "function" then
				return orig_um(self, entities, dt, ...)
			end
			local now = C.now_sec()
			local flee_speed = C.num("k20_flee_speed", 1.5, 1.2, 2.0)
			local helper_flee = nil
			for unit, ctx in pairs(entities) do
				local rec = C._k20_flee_state[unit]
				if type(rec) == "table" and now < (rec.until_t or 0) and C.unit_alive(unit) then
					local owned = (type(C.enemy_is_owned) ~= "function") or C.enemy_is_owned(state, unit)
					if owned then
						local st = type(ctx) == "table" and ctx.state or nil
						local helper = type(st) == "table" and st.enemy_helper or nil
						local epos = C._mission_unit_pos(unit)
						if helper ~= nil and epos then
							local closest_p, dist = C._closest_alive_player_info(state, epos)
							-- 超过 40 米立即停止背离（防超过 despawn_radius=60 被原版删掉重刷满血）
							if closest_p and dist <= 40.0 then
								local dx = epos.x - closest_p.x
								local dy = epos.y - closest_p.y
								local len = math.sqrt(dx * dx + dy * dy)
								local ax, ay = 1, 0
								if len > 1e-4 then
									ax, ay = dx / len, dy / len
								end
								local ei = type(ctx) == "table" and type(ctx.settings) == "table" and ctx.settings.enemy_info or nil
								local base_spd = (type(ei) == "table" and tonumber(ei.movement_speed)) or 3.5
								if not helper_flee then helper_flee = {} end
								helper_flee[helper] = {
									dir = C._mission_vec3(ax, ay, 0),
									fallback_speed = base_spd * flee_speed,
								}
							end
						end
					end
				end
			end
			if not helper_flee then
				return orig_um(self, entities, dt, ...)
			end
			local orig_calc = eh.calculate_movement
			local wrapped_calc = function(helper, wanted_dir, wanted_speed, ...)
				local item = helper_flee[helper]
				if item ~= nil then
					wanted_dir = item.dir
					if type(wanted_speed) == "number" and wanted_speed <= 0.01 then
						wanted_speed = item.fallback_speed
					end
				end
				return orig_calc(helper, wanted_dir, wanted_speed, ...)
			end
			return C.with_overrides(eh, { calculate_movement = wrapped_calc }, orig_um, self, entities, dt, ...)
		end
		ec._hb_ctl_k20_flee_dir = true
		C.log("装上了：EnemyComponent.update_masters (k20_flee_dir)", "INFO")
		return true
	end

	-- ============================================================ K21 / K22 共用敌军死亡计数器（E148 + E156）
	-- 原版依据：hellbox_controls_enemy.lua C.on_enemy_dead（每台机器均收到全部怪死亡，带 active_fn 零开销闸门）
	C._register_mission_kill_counter = function()
		if C._mission_kill_cb_reg or type(C.on_enemy_dead) ~= "function" then
			return false
		end
		C.on_enemy_dead("k21_k22_kills", function(state, unit, pos, info)
			if type(state) ~= "table" then return end
			C._mission_kill_count = (C._mission_kill_count or 0) + 1
			-- E149 守门首领若刚死，立即置 done 放行
			if type(C._k21_gate_boss) == "table" and C._k21_gate_boss.state == "alive" and C._k21_gate_boss.unit == unit then
				C._k21_gate_boss.state = "done"
			end
			-- E156 杀敌红线：房主权威、仅普通任务图
			if state.is_server == true and C._mission_is_regular(state) then
				local lim = math.floor(C.num("k22_kill_limit", 0, 0, 100) + 0.5)
				if lim > 0 and C._mission_kill_count > lim then
					C.mission_fail(state, "杀敌数超过红线")
				end
			end
		end, function()
			local instant = C.on("k21_instant_win_on", false)
			local need_k = (not instant) and (C.num("k21_need_kills", 0, 0, 500) > 0)
			local lim_k = C.num("k22_kill_limit", 0, 0, 100) > 0
			return need_k or lim_k
		end)
		C._mission_kill_cb_reg = true
		return true
	end

	-- ============================================================ K21 E147 样本门槛 / E148 杀敌门槛
	-- k21_instant_win_on 开启时 K21 其余撤离项全部不生效
	C.add_extract_gate("k21_samples", function(state)
		if C.on("k21_instant_win_on", false) then return true end
		if not C._mission_is_regular(state) then return true end
		local need = math.floor(C.num("k21_need_samples", 0, 0, 30) + 0.5)
		if need <= 0 then return true end
		if type(bus.samples) ~= "function" then return true end
		local ok, picked, spawned = pcall(bus.samples, state)
		if not ok then return true end
		picked = tonumber(picked) or 0
		spawned = tonumber(spawned) or 0
		-- 0 样本图（boss / 报复 / 训练 / 无样本）自动放行防死锁
		if spawned <= 0 then return true end
		local req = math.min(need, spawned)
		if picked >= req then return true end
		return false, string.format("撤离未解锁：样本 %d/%d", picked, req)
	end)

	C.add_extract_gate("k21_kills", function(state)
		if C.on("k21_instant_win_on", false) then return true end
		if not C._mission_is_regular(state) then return true end
		local need = math.floor(C.num("k21_need_kills", 0, 0, 500) + 0.5)
		if need <= 0 then return true end
		local cur = C._mission_kill_count or 0
		if cur >= need then return true end
		return false, string.format("撤离未解锁：杀敌 %d/%d", cur, need)
	end)

	-- ============================================================ K21 E149 撤离首领（gate / countdown / both，仅房主、mission 图）
	C._pick_k21_elite_leader = function(state)
		local race = (type(C.current_race) == "function" and C.current_race(state))
			or (type(state) == "table" and type(state.generated_level) == "table" and state.generated_level.enemy)
			or "bugs"
		local src_tbl = (type(C.K19_ELITE_LEADERS) == "table" and C.K19_ELITE_LEADERS) or C.K21_ELITE_LEADERS_FALLBACK
		local list = src_tbl[race] or src_tbl.bugs or {}
		local avail = {}
		for i = 1, #list do
			if C._mission_can_get("unit", list[i]) then
				avail[#avail + 1] = list[i]
			end
		end
		if #avail == 0 then return nil end
		local idx = math.random(1, #avail)
		return avail[idx]
	end

	C._extract_beacon_pos = function(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) == "table" and type(em.get_slave_entities) == "function" then
			local ok_b, beacons = pcall(em.get_slave_entities, em, "extract_beacon")
			if ok_b and type(beacons) == "table" then
				for u in pairs(beacons) do
					if C.unit_alive(u) then
						local p = C._mission_unit_pos(u)
						if p then return p end
					end
				end
			end
		end
		local lzs = C.extract_lz_positions(state)
		if #lzs > 0 then return lzs[1] end
		if type(C.team_center) == "function" then
			return C.team_center(state)
		end
		return nil
	end

	C._spawn_k21_boss_near = function(state, center_pos, min_r, max_r, on_spawned, on_failed)
		if type(state) ~= "table" or state.is_server ~= true or not center_pos then
			return false
		end
		local upath = C._pick_k21_elite_leader(state)
		if not upath then
			return false
		end
		local angle = math.random() * 6.283185
		local dist = (min_r or 15) + math.random() * math.max(0, (max_r or 25) - (min_r or 15))
		local spos = C._mission_vec3(center_pos.x + math.cos(angle) * dist, center_pos.y + math.sin(angle) * dist, 0)
		return C.spawn_tracked(state, upath, spos, on_spawned, { on_failed = on_failed })
	end

	C.add_extract_gate("k21_boss_gate", function(state)
		if C.on("k21_instant_win_on", false) then return true end
		if not C._mission_is_regular(state) then return true end
		local mode = tostring(C.p("k21_boss_mode", "off"))
		if mode ~= "gate" and mode ~= "both" then return true end
		-- 客机算不出守门首领状态，按 1.7.2 规矩放行（房主不投信标就撤不了）
		if type(state) ~= "table" or state.is_server ~= true then
			return true
		end
		local gb = C._k21_gate_boss
		if gb.state == "done" then
			return true
		end
		local now = C.now_sec()
		if gb.state == "alive" then
			local u = gb.unit
			if not u or not C.unit_alive(u) or C.is_unit_dead(state, u) then
				gb.state = "done"
				gb.unit = nil
				C.log("撤离守门首领已击杀，撤离解锁", "INFO")
				return true
			end
			return false, "撤离首领：未击杀"
		end
		if gb.state == "spawning" then
			if gb.fail_at ~= nil and now >= gb.fail_at then
				gb.state = "done"
				C.log("撤离守门首领刷新失败满 10 秒，自动解锁撤离防死锁", "WARN")
				return true
			end
			if gb.queued_at ~= nil and (now - gb.queued_at) >= 15.0 then
				gb.state = "done"
				C.log("撤离守门首领等待生成超时 15 秒，自动解锁撤离防死锁", "WARN")
				return true
			end
			return false, "撤离首领：未击杀"
		end
		if gb.state == "failed_wait" then
			if gb.fail_at ~= nil and now >= gb.fail_at then
				gb.state = "done"
				C.log("撤离守门首领刷新失败满 10 秒，自动解锁撤离防死锁", "WARN")
				return true
			end
			if gb.retry_at == nil or now >= gb.retry_at then
				gb.retry_at = now + 2.0
				local lzs = C.extract_lz_positions(state)
				local cpos = lzs[1] or (type(C.team_center) == "function" and C.team_center(state)) or nil
				local ok_sp = C._spawn_k21_boss_near(state, cpos, 15, 25, function(u)
					if C._k21_gate_boss == gb and gb.state ~= "done" then
						gb.state = "alive"
						gb.unit = u
						gb.fail_at = nil
					end
				end, function()
					if C._k21_gate_boss == gb and gb.state == "spawning" then
						gb.state = "failed_wait"
						gb.fail_at = gb.fail_at or (C.now_sec() + 10.0)
					end
				end)
				if ok_sp then
					if gb.state ~= "alive" and gb.state ~= "done" then
						gb.state = "spawning"
					end
					gb.queued_at = now
				end
			end
			return false, "撤离首领：未击杀"
		end
		-- gb.state == "idle"：第一次原版算出 all_objectives_complete == true 时刷出守门首领
		local lzs = C.extract_lz_positions(state)
		local cpos = lzs[1] or (type(C.team_center) == "function" and C.team_center(state)) or nil
		local ok_sp = C._spawn_k21_boss_near(state, cpos, 15, 25, function(u)
			if C._k21_gate_boss == gb and gb.state ~= "done" then
				gb.state = "alive"
				gb.unit = u
				gb.fail_at = nil
			end
		end, function()
			if C._k21_gate_boss == gb and gb.state == "spawning" then
				gb.state = "failed_wait"
				gb.fail_at = gb.fail_at or (C.now_sec() + 10.0)
			end
		end)
		if ok_sp then
			if gb.state ~= "alive" and gb.state ~= "done" then
				gb.state = "spawning"
			end
			gb.queued_at = now
			gb.fail_at = nil
			C.log("撤离守门首领已排队生成（LZ 附近 15～25 米）", "INFO")
		else
			gb.state = "failed_wait"
			gb.fail_at = now + 10.0
			gb.retry_at = now + 2.0
			C.log("撤离守门首领首次排队失败，10 秒内重试后自动放行", "WARN")
		end
		return false, "撤离首领：未击杀"
	end)

	C.step_k21_countdown_boss = function(state)
		if type(state) ~= "table" or state.is_server ~= true then return end
		local extracting = C._mission_mm_flag(state.mission_manager, "get_is_extracting", "is_extracting")
		local prev_ext = C._k21_cd_boss_prev_ext == true
		C._k21_cd_boss_prev_ext = extracting
		if C.on("k21_instant_win_on", false) or not C._mission_is_regular(state) then
			return
		end
		local mode = tostring(C.p("k21_boss_mode", "off"))
		if mode ~= "countdown" and mode ~= "both" then
			return
		end
		-- 仅在撤离首次开始（get_is_extracting 由假变真）时在信标附近刷 1 只，整局只刷一次
		if extracting and not prev_ext and not C._k21_cd_boss_spawned then
			C._k21_cd_boss_spawned = true
			local bpos = C._extract_beacon_pos(state)
			local ok_sp = C._spawn_k21_boss_near(state, bpos, 15, 25, function(u)
				C._k21_cd_boss_unit = u
			end)
			if ok_sp then
				C.log("撤离倒计时首领已生成（整局仅触发 1 次）", "INFO")
			else
				C.log("撤离倒计时首领生成跳过（资源不可用或达同屏上限）", "WARN")
			end
		end
	end

	bus.hud_add("k21_countdown_boss", 45, function(state, now)
		if type(state) ~= "table" or state.is_server ~= true then return nil end
		if C.on("k21_instant_win_on", false) or not C._mission_is_regular(state) then return nil end
		local mode = tostring(C.p("k21_boss_mode", "off"))
		if mode ~= "countdown" and mode ~= "both" then return nil end
		local u = C._k21_cd_boss_unit
		if u and C.unit_alive(u) and not C.is_unit_dead(state, u) then
			return {
				{ "撤离首领：未击杀", C._mission_color(255, 255, 160, 75) },
			}
		end
		return nil
	end)

	-- ============================================================ K21 E150 守圈半径与离圈容忍（全员同步）
	-- 原版核实：unknown_1bd359893c014721.lua:5,10 (too_far_away_distance=25, too_far_away_time=8)；
	-- ExtractBeaconComponent.update_masters:169,235-242 与 update_slaves:281,293 直读 ctx.settings.extract_beacon_info（不走 get_upgraded_settings）。
	-- 策略：1) 注册敌军表层 units[K21_BEACON_PATH] 直接改 LuaSettingsManager 共享基表（默认 25/8 或免撤离开时不加层）；
	--       2) 同步包装 ExtractBeaconComponent.update_masters & update_slaves，若 ctx.settings 尚未同步或独立拷贝则用 with_overrides 临时覆写并必还原。
	C._k21_zone_params = function(state)
		if C.on("k21_instant_win_on", false) then return 25, 8, false end
		if C._mission_type_safe(state) == nil then return 25, 8, false end
		local r = math.floor(C.num("k21_zone_r", 25, 8, 30) + 0.5)
		local t = math.floor(C.num("k21_zone_grace", 8, 3, 15) + 0.5)
		return r, t, (r ~= 25 or t ~= 8)
	end

	C._register_k21_zone_layer = function()
		if C._k21_zone_layer_reg or type(C.add_enemy_layer_contrib) ~= "function" then
			return false
		end
		C.add_enemy_layer_contrib("k21_extract_zone", function(layer)
			local r, t, active = C._k21_zone_params(nil)
			if not active then return nil end
			local uops = C.ensure_enemy_unit_entry(layer, C.K21_BEACON_PATH)
			if r ~= 25 then
				C.merge_enemy_op(uops, "extract_beacon_info.too_far_away_distance", { set = r, min = 8, max = 30 })
			end
			if t ~= 8 then
				C.merge_enemy_op(uops, "extract_beacon_info.too_far_away_time", { set = t, min = 3, max = 15 })
			end
			return string.format("r=%d;t=%d", r, t)
		end)
		C._k21_zone_layer_reg = true
		return true
	end

	C._inner_tbl = function(tbl)
		if type(tbl) ~= "table" then return tbl end
		local ok, p = pcall(C._read_protected_table, tbl)
		if ok and type(p) == "table" then return p end
		return tbl
	end

	C._call_with_beacon_zone_ov = function(orig_fn, self, entities, dt, ...)
		local state = C.current_game_state()
		local r, t, active = C._k21_zone_params(state)
		if not active or type(entities) ~= "table" then
			return orig_fn(self, entities, dt, ...)
		end
		local saved = nil
		local seen = {}
		local want_r = (r ~= 25) and r or nil
		local want_t = (t ~= 8) and t or nil
		for _, ctx in pairs(entities) do
			local s = type(ctx) == "table" and C._inner_tbl(ctx.settings) or nil
			local ebi = type(s) == "table" and C._inner_tbl(s.extract_beacon_info) or nil
			if type(ebi) == "table" and not seen[ebi] then
				seen[ebi] = true
				local diff_r = (want_r ~= nil and ebi.too_far_away_distance ~= want_r)
				local diff_t = (want_t ~= nil and ebi.too_far_away_time ~= want_t)
				if diff_r or diff_t then
					if not saved then saved = {} end
					saved[#saved + 1] = {
						tbl = ebi,
						has_r = diff_r,
						old_r = ebi.too_far_away_distance,
						has_t = diff_t,
						old_t = ebi.too_far_away_time,
					}
					if diff_r then ebi.too_far_away_distance = want_r end
					if diff_t then ebi.too_far_away_time = want_t end
				end
			end
		end
		if not saved then
			return orig_fn(self, entities, dt, ...)
		end
		local ok, r1, r2, r3 = pcall(orig_fn, self, entities, dt, ...)
		for i = #saved, 1, -1 do
			local it = saved[i]
			if it.has_r then it.tbl.too_far_away_distance = it.old_r end
			if it.has_t then it.tbl.too_far_away_time = it.old_t end
		end
		if not ok then
			error(r1, 0)
		end
		return r1, r2, r3
	end

	C._wrap_extract_beacon_zone = function(eb_cls)
		if type(eb_cls) ~= "table" then return false end
		if rawget(eb_cls, "_hb_ctl_k21_zone") then return true end
		local wrapped = false
		if type(eb_cls.update_masters) == "function" then
			local orig_um = eb_cls.update_masters
			eb_cls.update_masters = function(self, entities, dt, ...)
				return C._call_with_beacon_zone_ov(orig_um, self, entities, dt, ...)
			end
			wrapped = true
		end
		if type(eb_cls.update_slaves) == "function" then
			local orig_us = eb_cls.update_slaves
			eb_cls.update_slaves = function(self, entities, dt, ...)
				return C._call_with_beacon_zone_ov(orig_us, self, entities, dt, ...)
			end
			wrapped = true
		end
		if wrapped then
			eb_cls._hb_ctl_k21_zone = true
			C.log("装上了：ExtractBeaconComponent.update_masters/slaves (k21_zone)", "INFO")
		end
		return wrapped
	end

	-- ============================================================ K21 E151 登机窗口 & E153 全员登机令
	-- 原版核实：objective_extract_lz_component.lua:71-79, 272-340, 383-390
	-- - avatars_in_dropship 由 overlap_callback_extract_players 计入全部非死亡登机潜兵（含倒地爬入，不含已死）；
	-- - 状态 5->6 时 abandon_timer = 20；<=5s 写 窗口+0.5 保留原版 L388 5 秒语音提示；
	-- - 状态 6 到点或全员无活人(get_game_over)切状态 7；状态 7 同时调 set_mission_completed 与 set_extraction_done，
	--   故 E153 必须用 with_overrides 同时挡住两者，再调唯一判负通道 C.mission_fail。
	C._track_landed_players = function(state)
		if type(state) ~= "table" or type(state.players) ~= "table" then return end
		local now = C.now_sec()
		local alive_slots = {}
		for idx, p in ipairs(state.players) do
			local go = type(p) == "table" and p.player_go or nil
			local ok_e, exists = false, false
			if go and type(go.exists) == "function" then
				ok_e, exists = pcall(go.exists, go)
			end
			if ok_e and exists == true then
				alive_slots[idx] = true
				local ok_o, owner = false, nil
				if type(go.owner) == "function" then
					ok_o, owner = pcall(go.owner, go)
				end
				local owner_key = (ok_o and owner ~= nil) and owner or idx
				local rec = C._k21_player_landed[idx]
				if type(rec) ~= "table" or rec.owner ~= owner_key then
					rec = { owner = owner_key, landed = false, first_seen = now }
					C._k21_player_landed[idx] = rec
				end
				local ok_av, av = pcall(go.get, go, "avatar_unit")
				local ok_ex, has_ex = pcall(go.get, go, "has_extracted")
				if (ok_av and av ~= nil and C.unit_alive(av)) or (ok_ex and has_ex == true) then
					rec.landed = true
				end
			else
				C._k21_player_landed[idx] = nil
			end
		end
		for idx in pairs(C._k21_player_landed) do
			if not alive_slots[idx] then
				C._k21_player_landed[idx] = nil
			end
		end
	end

	-- 只算活着的队友（或已登机的队友）：已阵亡还没增援回来的、以及刚热加入还没落地的，都不要求上船（2026-12-05 用户定）
	C._count_active_landed_players = function(state)
		if type(state) ~= "table" or type(state.players) ~= "table" then return 0 end
		C._track_landed_players(state)
		local n = 0
		for _, p in ipairs(state.players) do
			local go = type(p) == "table" and p.player_go or nil
			local ok_e, exists = false, false
			if go and type(go.exists) == "function" then
				ok_e, exists = pcall(go.exists, go)
			end
			if ok_e and exists == true then
				local has_fn = (type(go.has) == "function")
				local can_ex = true
				if has_fn then
					local ok_h, h = pcall(go.has, go, "has_extracted")
					can_ex = (ok_h and h == true)
				end
				local has_ex = false
				if can_ex and type(go.get) == "function" then
					local ok_ex, ex = pcall(go.get, go, "has_extracted")
					has_ex = (ok_ex and ex == true)
				end
				if has_ex then
					n = n + 1
				else
					local can_av = true
					if has_fn then
						local ok_h, h = pcall(go.has, go, "avatar_unit")
						can_av = (ok_h and h == true)
					end
					if can_av and type(go.get) == "function" then
						local ok_av, av = pcall(go.get, go, "avatar_unit")
						if ok_av and av ~= nil and C.unit_alive(av) and not C.is_unit_dead(state, av) then
							n = n + 1
						end
					end
				end
			end
		end
		return n
	end

	C._count_alive_chars_for_lz = function(lz_self, state)
		local em = (type(lz_self) == "table" and lz_self.entity_manager) or (type(state) == "table" and state.entity_manager) or nil
		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then return 1 end
		local ok_c, chars = pcall(em.get_slave_entities, em, "character")
		if not ok_c or type(chars) ~= "table" then return 1 end
		local n = 0
		for u in pairs(chars) do
			if C.unit_alive(u) and not C.is_unit_dead(state, u) then
				n = n + 1
			end
		end
		return n
	end

	C._wrap_extract_lz_masters = function(lz_cls)
		if type(lz_cls) ~= "table" or type(lz_cls.update_masters) ~= "function" then
			return false
		end
		if rawget(lz_cls, "_hb_ctl_k21_lz_masters") then
			return true
		end
		local orig_um = lz_cls.update_masters
		lz_cls.update_masters = function(self, entities, dt, ...)
			local state = C.current_game_state()
			if type(state) ~= "table" or state.is_server ~= true
				or C._mission_type_safe(state) == nil
				or C.on("k21_instant_win_on", false)
				or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end

			local win_sec = math.floor(C.num("k21_board_window", 20, 3, 30) + 0.5)
			local all_aboard = C.on("k21_all_aboard_on", false)
			local active_players = all_aboard and C._count_active_landed_players(state) or 0
			local prev_states = {}
			local block_win = (C._k21_all_aboard_failed == true)
			local trigger_fail = false

			pcall(function()
				local dtv = (type(dt) == "number" and dt > 0) and dt or 0
				local mm = (type(self) == "table" and self.mission_manager) or state.mission_manager
				local mm_over = nil
				local alive_chars = nil
				for _, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						prev_states[st] = C._k21_lz_prev_state[st]
						if all_aboard and active_players >= 2 then
							local ss = tonumber(st.shuttle_state) or 0
							local aboard = tonumber(st.avatars_in_dropship) or 0
							if aboard > 0 and aboard < active_players then
								if ss == 7 then
									block_win = true
									trigger_fail = true
								elseif ss == 6 then
									local timer_end = (type(st.abandon_timer) == "number" and (st.abandon_timer - dtv) <= 0)
									local early_takeoff = false
									if not timer_end then
										if alive_chars == nil then
											alive_chars = C._count_alive_chars_for_lz(self, state)
										end
										if alive_chars == 0 then
											if mm_over == nil then
												mm_over = C._mission_mm_flag(mm, "get_game_over", nil)
											end
											early_takeoff = mm_over
										end
									end
									if timer_end or early_takeoff then
										block_win = true
										trigger_fail = true
									end
								end
							end
						end
					end
				end
			end)

			local ok, r1, r2, r3
			local mm_target = (type(self) == "table" and self.mission_manager) or state.mission_manager
			if block_win and type(mm_target) == "table" then
				local noop = function() end
				ok, r1, r2, r3 = pcall(C.with_overrides, mm_target, {
					set_mission_completed = noop,
					set_extraction_done = noop,
				}, orig_um, self, entities, dt, ...)
			else
				ok, r1, r2, r3 = pcall(orig_um, self, entities, dt, ...)
			end
			if not ok then
				error(r1, 0)
			end

			pcall(function()
				for _, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local prev = prev_states[st]
						local cur = tonumber(st.shuttle_state) or 0
						-- E151 登机窗口：5->6（非 6 变 6）边沿改一次；<=5s 写 窗口+0.5 保留原版 5 秒语音提示
						if win_sec ~= 20 and prev ~= 6 and cur == 6 then
							st.abandon_timer = (win_sec <= 5) and (win_sec + 0.5) or win_sec
							st.dirty = true
						end
						C._k21_lz_prev_state[st] = cur
						-- E153 兜底：若原函数本帧刚将 shuttle_state 切到 7 且人数不足，同样触发判负
						if all_aboard and active_players >= 2 and cur == 7 then
							local aboard = tonumber(st.avatars_in_dropship) or 0
							if aboard > 0 and aboard < active_players then
								trigger_fail = true
							end
						end
					end
				end
				if trigger_fail then
					C._k21_all_aboard_failed = true
					C.mission_fail(state, "有队友没登上穿梭机")
				end
			end)

			return r1, r2, r3
		end
		lz_cls._hb_ctl_k21_lz_masters = true
		C.log("装上了：ObjectiveExtractLZComponent.update_masters (k21_board/all_aboard)", "INFO")
		return true
	end

	-- ============================================================ K21 E152 撤离期攻势（房主、mission 图）
	C._fire_k21_extract_alarm = function(state)
		if type(C._fire_k19_force_wave) == "function" then
			local ok, fired = pcall(C._fire_k19_force_wave, state)
			if ok then return fired == true end
		end
		if type(state) ~= "table" or state.is_server ~= true or not C._mission_is_regular(state) then
			return false
		end
		local em = state.encounter_manager
		if type(em) ~= "table" or type(em.start_encounter) ~= "function" then return false end
		if em.disabled or em.encounters_disabled then return false end
		if type(em.selected_waves) == "table" and #em.selected_waves >= 3 then return false end
		local gs = rawget(_G, "GameSettings")
		local cur_cap = (type(gs) == "table" and tonumber(gs.MAX_NUM_ALLOWED_ENEMIES)) or 16
		if C._mission_count_alive_enemies(state) >= cur_cap - 2 then return false end
		local center = (type(C.team_center) == "function" and C.team_center(state)) or C._extract_beacon_pos(state)
		if not center then return false end
		local cur_t = tonumber(em.time_since_last_encounter_started) or 0
		em.time_since_last_encounter_started = math.max(cur_t, 3.0)
		if type(em.count_remaining_encounter) == "function" then
			C.with_overrides(em, { count_remaining_encounter = function() return 0 end }, em.start_encounter, em, center)
		else
			em:start_encounter(center)
		end
		if type(C._cap_selected_waves) == "function" then
			C._cap_selected_waves(em, 6)
		end
		return true
	end

	C._register_k21_assault_contribs = function()
		if C._k21_assault_contribs_reg then return true end
		local ok_any = false
		if type(C.add_pacing_contrib) == "function" then
			C.add_pacing_contrib("k21_ext_wave", function(state)
				if C.on("k21_instant_win_on", false) or not C._mission_is_regular(state) then
					return nil
				end
				if not C._mission_mm_flag(type(state) == "table" and state.mission_manager or nil, "get_is_extracting", "is_extracting") then
					return nil
				end
				local w = C.num("k21_ext_wave", 1.0, 0.25, 1.0)
				if w >= 1.0 - 1e-4 then return nil end
				return {
					patrol_interval = 1.0,
					patrol_max = 1.0,
					wave_interval = w,
				}
			end)
			ok_any = true
		end
		if type(C.add_spawn_layer_contrib) == "function" then
			C.add_spawn_layer_contrib("k21_ext_assault_cap", function(layer, state)
				if C.on("k21_instant_win_on", false) or not C._mission_is_regular(state) then
					return
				end
				if not C.on("k21_ext_assault_on", false) then
					return
				end
				if not C._mission_mm_flag(type(state) == "table" and state.mission_manager or nil, "get_is_extracting", "is_extracting") then
					return
				end
				local base = math.max(16, tonumber(layer.cap) or 0)
				local boosted = math.min(48, base + 8)
				if boosted > (layer.cap or 0) then
					layer.cap = boosted
				end
			end)
			ok_any = true
		end
		if type(C.add_pacing_contrib) == "function" and type(C.add_spawn_layer_contrib) == "function" then
			C._k21_assault_contribs_reg = true
		end
		return ok_any
	end

	C.step_k21_extract_assault = function(state)
		if type(state) ~= "table" or state.is_server ~= true then return end
		local want = (not C.on("k21_instant_win_on", false))
			and C._mission_is_regular(state)
			and C.on("k21_ext_assault_on", false)
			and C._mission_mm_flag(state.mission_manager, "get_is_extracting", "is_extracting")
		if want then
			local now = C.now_sec()
			if not C._k21_assault_active then
				C._k21_assault_active = true
				C._k21_assault_next = now + 30.0
				if type(C.sync_spawn_layer) == "function" then
					pcall(C.sync_spawn_layer, state)
				end
				C._fire_k21_extract_alarm(state)
			elseif C._k21_assault_next ~= nil and now >= C._k21_assault_next then
				C._k21_assault_next = now + 30.0
				C._fire_k21_extract_alarm(state)
			end
		elseif C._k21_assault_active then
			C._k21_assault_active = false
			C._k21_assault_next = nil
			if type(C.sync_spawn_layer) == "function" then
				pcall(C.sync_spawn_layer, state)
			end
		end
	end

	-- ============================================================ K21 E154 做完即凯旋（仅 mission 图）
	-- 原版核实：state_game.lua:1255-1280,1558-1574,1966-1988,2013-2058,2609-2617；character_state_extract.lua:26-64
	-- 样本结算仅看 mission_completed；撤离星看 player_go:get("has_extracted")；
	-- 各机给本机拥有且活着的潜兵设 player_go:set("has_extracted", true) + set_invincible=true（不发 nil shuttle 的 extracted 防 despawn 触发团灭计时），
	-- 死了的人不置（同原版）；房主 3 秒后调 mission_manager:set_mission_completed() 与 set_extraction_done()。
	C._all_regular_objectives_done = function(state)
		local mm = type(state) == "table" and state.mission_manager or nil
		if type(mm) ~= "table" then return false end
		local objs = nil
		if type(mm.get_objectives) == "function" then
			local ok_o, res = pcall(mm.get_objectives, mm)
			if ok_o and type(res) == "table" then objs = res end
		elseif type(mm.objectives) == "table" then
			objs = mm.objectives
		end
		if type(objs) ~= "table" then return false end
		local reg_total = 0
		local any_failed = false
		for _, obj in pairs(objs) do
			if type(obj) == "table" and obj.name ~= "mission_objective_extract" and obj.type ~= "objective_extract_lz" then
				reg_total = reg_total + 1
				if obj.state == "failed" then
					any_failed = true
				elseif obj.state ~= "complete" then
					return false
				end
			end
		end
		if reg_total <= 0 then return false end
		-- 若同时开启 E155 任意目标失败即判败且有目标失败，让位给 E155 判负，不抢先判赢
		if any_failed and C.on("k22_obj_fail_on", false) then
			return false
		end
		return true
	end

	C._clear_k21_instant_invincible = function()
		if next(C._k21_instant_inv_units) == nil then return end
		local ea = rawget(_G, "EntityAux")
		for u in pairs(C._k21_instant_inv_units) do
			if C.unit_alive(u) and type(ea) == "table" and type(ea.queue_command_master) == "function" then
				pcall(ea.queue_command_master, u, "health", "set_invincible", false)
			end
		end
		C._k21_instant_inv_units = setmetatable({}, { __mode = "k" })
	end

	C.step_k21_instant_win = function(state)
		if type(state) ~= "table" then return end
		local active = C._mission_is_regular(state) and C.on("k21_instant_win_on", false)
		if not active then
			if C._k21_instant_at ~= nil and not C._k21_instant_done then
				C._clear_k21_instant_invincible()
				C._k21_instant_at = nil
			end
			return
		end
		if C._k21_instant_done or state.game_state == "game_over"
			or C._mission_fail_pending ~= nil or C._mission_fail_done then
			return
		end
		local mm = state.mission_manager
		if C._mission_mm_flag(mm, "get_extraction_done", "extraction_done")
			or C._mission_mm_flag(mm, "get_mission_completed", "mission_completed") then
			C._k21_instant_done = true
			return
		end
		if C._k21_instant_at == nil then
			if not C._all_regular_objectives_done(state) then
				return
			end
			C._k21_instant_at = C.now_sec() + 3.0
			local ea = rawget(_G, "EntityAux")
			for _, p in ipairs(state.players or {}) do
				local go = type(p) == "table" and p.player_go or nil
				local ok_o, owned = false, false
				if go and type(go.owned) == "function" then
					ok_o, owned = pcall(go.owned, go)
				end
				if ok_o and owned == true then
					local ok_av, av = pcall(go.get, go, "avatar_unit")
					if ok_av and av and C.unit_alive(av) and not C.is_unit_dead(state, av) then
						pcall(go.set, go, "has_extracted", true)
						if type(ea) == "table" and type(ea.queue_command_master) == "function" then
							pcall(ea.queue_command_master, av, "health", "set_invincible", true)
							C._k21_instant_inv_units[av] = true
						end
					end
				end
			end
			C.log("做完即凯旋：常规目标全部完成，3 秒后直接胜利", "INFO")
		end
		if C._k21_instant_at ~= nil and state.is_server == true and C.now_sec() >= C._k21_instant_at then
			C._k21_instant_done = true
			if type(mm) == "table" then
				if type(mm.set_mission_completed) == "function" then
					pcall(mm.set_mission_completed, mm)
				else
					mm.mission_completed = true
				end
				if type(mm.set_extraction_done) == "function" then
					pcall(mm.set_extraction_done, mm)
				else
					mm.extraction_done = true
				end
			end
			C.log("做完即凯旋：房主已触发任务完成与撤离结束", "INFO")
		end
	end

	bus.hud_add("k21_instant_win", 35, function(state, now)
		if C._k21_instant_at == nil then return nil end
		if type(state) ~= "table" or state.game_state == "game_over" then return nil end
		if C._mission_fail_pending ~= nil or C._mission_fail_done then return nil end
		if not (C._mission_is_regular(state) and C.on("k21_instant_win_on", false)) then return nil end
		local rem = math.max(0, C._k21_instant_at - (now or C.now_sec()))
		local txt = rem > 0
			and string.format("任务完成：%d 秒后直接凯旋", math.max(1, math.ceil(rem)))
			or "任务完成：正在凯旋"
		return {
			{ txt, C._mission_color(255, 110, 255, 130) },
		}
	end)

	-- ============================================================ K22 铁律判负红线（E155 / E156 / E157 / E158 / E160）
	-- 全部房主权威走唯一通道 C.mission_fail；客机仅显示 HUD；跨局清零、判过一次不再判。
	-- 地图范围（核实原版 ObjectiveBossComponent / ObjectiveExtractLZComponent / StateGame）：
	--   - E155 目标失败、E156 杀敌红线：仅普通任务图（mission）生效；
	--   - E157 阵亡红线、E158 限时、E160 受击红线：所有带撤离正式关卡（mission / genocide / boss / provinggrounds）生效，训练场与飞船不生效。

	-- E155 任意常规目标失败即判败（房主每 0.5s 检测由非 failed 变 failed；扫雷引爆原版不设 failed 不会误触发）
	C.step_k22_obj_fail = function(state)
		if type(state) ~= "table" or state.is_server ~= true then return end
		if not C._mission_is_regular(state) or not C.on("k22_obj_fail_on", false) then
			if next(C._k22_obj_states) ~= nil then
				C._k22_obj_states = setmetatable({}, { __mode = "k" })
			end
			return
		end
		local mm = state.mission_manager
		if type(mm) ~= "table" then return end
		local objs = nil
		if type(mm.get_objectives) == "function" then
			local ok_o, res = pcall(mm.get_objectives, mm)
			if ok_o and type(res) == "table" then objs = res end
		elseif type(mm.objectives) == "table" then
			objs = mm.objectives
		end
		if type(objs) ~= "table" then return end
		for _, obj in pairs(objs) do
			if type(obj) == "table" and obj.name ~= "mission_objective_extract" and obj.type ~= "objective_extract_lz" then
				local cur_s = tostring(obj.state or "pending")
				local prev_s = C._k22_obj_states[obj]
				if prev_s ~= nil and prev_s ~= "failed" and cur_s == "failed" then
					C._k22_obj_states[obj] = cur_s
					C.mission_fail(state, "任务目标失败")
					return
				end
				C._k22_obj_states[obj] = cur_s
			end
		end
	end

	-- E156 兜底 + E157 阵亡红线 + E158 限时（房主每帧）
	C.step_k22_limits = function(state)
		if type(state) ~= "table" or state.is_server ~= true then return end
		if C._mission_fail_pending ~= nil or C._mission_fail_done then return end
		local mt = C._mission_type_safe(state)
		if mt == nil then return end

		-- E156 杀敌红线（兜底：参数热调低或死亡计数已超限时立即判负）
		if mt == "mission" then
			local klim = math.floor(C.num("k22_kill_limit", 0, 0, 100) + 0.5)
			if klim > 0 and (C._mission_kill_count or 0) > klim then
				C.mission_fail(state, "杀敌数超过红线")
				return
			end
		end

		-- E157 阵亡红线（-1=不限，0=零死通关，state.player_deaths > lim 判负）
		local dlim = math.floor(C.num("k22_death_limit", -1, -1, 10) + 0.5)
		if dlim >= 0 then
			local deaths = tonumber(state.player_deaths) or 0
			if deaths > dlim then
				C.mission_fail(state, dlim == 0 and "触发零死红线" or "阵亡次数超过红线")
				return
			end
		end

		-- E158 限时（0=不限，3～30 分钟；撤离船已起飞或已判赢的不判）
		local tmin = math.floor(C.num("k22_time_limit", 0, 0, 30) + 0.5)
		if tmin > 0 then
			local mm = state.mission_manager
			local safe_done = C.extract_phase(state) == "gone"
				or C._mission_mm_flag(mm, "get_extraction_done", "extraction_done")
				or C._mission_mm_flag(mm, "get_mission_completed", "mission_completed")
			if not safe_done then
				local elapsed = (type(bus.mission_time) == "function" and tonumber(bus.mission_time())) or 0
				if elapsed > tmin * 60 then
					C.mission_fail(state, "任务超时")
					return
				end
			end
		end
	end

	-- E160 受击红线（监控从端同步字段 health.hitpoints 与 shield.shieldpoints；过滤加血、倒地流血、关盾与初始化；单人防抖；房主判负）
	C.step_k22_hit_limit = function(state)
		if type(state) ~= "table" then return end
		local mt = C._mission_type_safe(state)
		local hlim = (mt ~= nil) and math.floor(C.num("k22_hit_limit", -1, -1, 20) + 0.5) or -1
		if hlim < 0 then
			if next(C._k22_hit_track) ~= nil then
				C._k22_hit_track = setmetatable({}, { __mode = "k" })
			end
			return
		end
		local watch_shield = C.on("k22_hit_shield_on", false)
		local debounce = C.num("k22_hit_debounce", 1.2, 0.5, 2.0)
		local now = C.now_sec()
		local avs = C.all_alive_avatars(state)
		for i = 1, #avs do
			local u = avs[i]
			if u and C.unit_alive(u) then
				local s_hs = C.health_slave_state(state, u)
				local m_hs = C.health_master_state(state, u)
				local hs = s_hs or m_hs
				if type(hs) == "table" then
					local hp = tonumber(s_hs and s_hs.hitpoints) or tonumber(hs.hitpoints) or tonumber(m_hs and m_hs.hitpoints_real)
					local cons = tonumber(hs.constitution) or 0
					local is_dead = (hs.is_dead == true) or (hp ~= nil and hp <= cons)
					local is_downed = (not is_dead) and ((hs.is_downed == true) or (hp ~= nil and hp <= 0))

					local ss = watch_shield and (C.comp_slave_state(state, "shield", u) or C.comp_master_state(state, "shield", u)) or nil
					local sh_act = type(ss) == "table" and ss.shield_activated == true
					local sh_pts = (type(ss) == "table" and type(ss.shieldpoints) == "number") and ss.shieldpoints or nil

					local rec = C._k22_hit_track[u]
					if not rec then
						C._k22_hit_track[u] = {
							prev_hp = hp,
							prev_downed = is_downed,
							prev_dead = is_dead,
							prev_sh_act = sh_act,
							prev_sh_pts = sh_pts,
							last_hit_at = -1e9,
						}
					else
						local got_hit = false
						-- 血量减少判定：排除加血、排除倒地期间每帧流血（prev_downed==true 时不计）、排除已死后残余变化；
						-- 站立时掉血（含一击打倒或一击秒杀）均计 1 次受击
						if not rec.prev_dead and not rec.prev_downed
							and type(rec.prev_hp) == "number" and type(hp) == "number"
							and hp < rec.prev_hp - 1e-4 then
							got_hit = true
						end
						-- 护盾掉值判定（k22_hit_shield_on 开启时）：需护盾连续处于激活态，排除脱背包/关盾/刚装上
						if watch_shield and not is_dead and rec.prev_sh_act and sh_act
							and type(rec.prev_sh_pts) == "number" and type(sh_pts) == "number"
							and sh_pts < rec.prev_sh_pts - 1e-4 then
							got_hit = true
						end

						if got_hit and (now - (rec.last_hit_at or -1e9)) >= debounce - 1e-6 then
							rec.last_hit_at = now
							C._k22_hit_count = (C._k22_hit_count or 0) + 1
						end

						rec.prev_hp = hp
						rec.prev_downed = is_downed
						rec.prev_dead = is_dead
						rec.prev_sh_act = sh_act
						rec.prev_sh_pts = sh_pts
					end
				end
			end
		end

		if state.is_server == true and (C._k22_hit_count or 0) > hlim then
			C.mission_fail(state, hlim == 0 and "受到伤害（无伤挑战失败）" or "受击次数超过红线")
		end
	end

	-- K22 HUD 统一展示（杀敌额度 / 阵亡额度 / 剩余时间 / 受击额度）
	bus.hud_add("k22_iron_rules", 120, function(state, now)
		if type(state) ~= "table" then return nil end
		local mt = C._mission_type_safe(state)
		if mt == nil then return nil end
		local lines = {}
		local is_srv = (state.is_server == true)
		local col_norm = C._mission_color(255, 240, 235, 210)
		local col_warn = C._mission_color(255, 255, 195, 80)
		local col_red = C._mission_color(255, 255, 80, 80)

		-- E156 杀敌额度
		if mt == "mission" then
			local klim = math.floor(C.num("k22_kill_limit", 0, 0, 100) + 0.5)
			if klim > 0 then
				local rem = math.max(0, klim - (C._mission_kill_count or 0))
				local col = (rem <= 3) and col_red or ((rem <= 10) and col_warn or col_norm)
				local txt = is_srv
					and string.format("杀敌额度：剩 %d 只", rem)
					or string.format("杀敌额度：剩 %d 只（以房主为准）", rem)
				lines[#lines + 1] = { txt, col }
			end
		end

		-- E157 阵亡额度
		local dlim = math.floor(C.num("k22_death_limit", -1, -1, 10) + 0.5)
		if dlim >= 0 then
			local deaths = tonumber(state.player_deaths) or 0
			local rem = math.max(0, dlim - deaths)
			local col = (rem == 0) and col_red or ((rem == 1) and col_warn or col_norm)
			lines[#lines + 1] = { string.format("阵亡额度：剩 %d 次", rem), col }
		end

		-- E158 限时倒计时（最后 60 秒红字；撤离已起飞或已结算隐藏）
		local tmin = math.floor(C.num("k22_time_limit", 0, 0, 30) + 0.5)
		if tmin > 0 then
			local mm = state.mission_manager
			local safe_done = C.extract_phase(state) == "gone"
				or C._mission_mm_flag(mm, "get_extraction_done", "extraction_done")
				or C._mission_mm_flag(mm, "get_mission_completed", "mission_completed")
			if not safe_done then
				local elapsed = (type(bus.mission_time) == "function" and tonumber(bus.mission_time())) or 0
				local rem = math.max(0, tmin * 60 - elapsed)
				local m = math.floor(rem / 60)
				local s = math.floor(rem % 60)
				local col = (rem <= 60) and col_red or col_norm
				lines[#lines + 1] = { string.format("剩余时间：%02d:%02d", m, s), col }
			end
		end

		-- E160 受击额度
		local hlim = math.floor(C.num("k22_hit_limit", -1, -1, 20) + 0.5)
		if hlim >= 0 then
			local rem = math.max(0, hlim - (C._k22_hit_count or 0))
			local col = (rem == 0) and col_red or ((rem <= 2) and col_warn or col_norm)
			local txt = is_srv
				and string.format("受击额度：剩 %d 次", rem)
				or string.format("受击额度：剩 %d 次（以房主为准）", rem)
			lines[#lines + 1] = { txt, col }
		end

		return #lines > 0 and lines or nil
	end)

	-- ============================================================ 生命周期与幂等补装
	-- 在 StateGame.on_enter 开头（setup_world 之前）提前补装一次钩子并记录 entering_state，
	-- 确保第一局开局终端 setup_master 调 InteractUtility.modify_random_combo_inputs 时已 100% 装好且能拿到 state。
	C._wrap_mission_state_enter = function(sg)
		if type(sg) ~= "table" or type(sg.on_enter) ~= "function" then
			return false
		end
		if rawget(sg, "_hb_ctl_mission_enter") then
			return true
		end
		local orig_enter = sg.on_enter
		sg.on_enter = function(self, ...)
			local prev = C._k20_entering_state
			C._k20_entering_state = self
			pcall(C.install_mission_hooks)
			local ok, r1, r2, r3 = pcall(orig_enter, self, ...)
			C._k20_entering_state = prev
			if not ok then
				error(r1, 0)
			end
			return r1, r2, r3
		end
		sg._hb_ctl_mission_enter = true
		C.log("装上了：StateGame.on_enter (mission_pre_hooks)", "INFO")
		return true
	end

	C.install_mission_hooks = function()
		C._wrap_mission_state_enter(rawget(_G, "StateGame"))
		C._wrap_extract_lz_pre_update(rawget(_G, "ObjectiveExtractLZComponent"))
		C._wrap_extract_lz_masters(rawget(_G, "ObjectiveExtractLZComponent"))
		C._wrap_extract_beacon_zone(rawget(_G, "ExtractBeaconComponent"))
		C._wrap_interact_hold_speed(rawget(_G, "ObjectiveInteractObjectComponent"))
		C._wrap_sweep_combo_tag(rawget(_G, "HiddenSweepObjectComponent"))
		C._wrap_interact_combo(rawget(_G, "InteractUtility"))
		C._wrap_carry_shock(rawget(_G, "ObjectiveCarryObjectComponent"))
		C._wrap_mine_track(rawget(_G, "MineComponent"))
		C._register_k20_flee_speed()
		C._wrap_k20_flee_dir(rawget(_G, "EnemyComponent"))
		C._register_mission_kill_counter()
		C._register_k21_zone_layer()
		C._register_k21_assault_contribs()
	end

	C.reset_mission = function(in_exit)
		C._mission_fail_pending = nil
		C._mission_fail_done = false
		C._mission_fail_hud_reason = nil
		C._extract_gate_hints = {}
		C._extract_raw_all_done = false
		C._k20_scan_acc = 0.5
		C._k20_hp_touched = setmetatable({}, { __mode = "k" })
		C._k20_regen_applied = setmetatable({}, { __mode = "k" })
		C._k20_hidden_processed = setmetatable({}, { __mode = "k" })
		C._k20_hidden_slaves = setmetatable({}, { __mode = "k" })
		C._k20_in_sweep_combo = 0
		C._k20_combo_extended = setmetatable({}, { __mode = "k" })
		C._k20_carry_shock_cd = setmetatable({}, { __mode = "k" })
		C._k20_wild_mines = setmetatable({}, { __mode = "k" })
		C._k20_player_mines = setmetatable({}, { __mode = "k" })
		C._k20_wild_mine_positions = {}
		C._k20_wild_mine_count = 0
		C._k20_wild_mine_attempts = 0
		C._k20_wild_mine_done = false
		C._k20_flee_state = setmetatable({}, { __mode = "k" })
		-- K21 / K22 跨局清零（踩坑 #20）
		C._mission_kill_count = 0
		C._k21_gate_boss = { state = "idle", unit = nil, fail_at = nil, queued_at = nil, retry_at = nil }
		C._k21_cd_boss_prev_ext = false
		C._k21_cd_boss_spawned = false
		C._k21_cd_boss_unit = nil
		C._k21_lz_prev_state = setmetatable({}, { __mode = "k" })
		C._k21_all_aboard_failed = false
		C._k21_player_landed = {}
		C._k21_assault_active = false
		C._k21_assault_next = nil
		C._k21_instant_at = nil
		C._k21_instant_done = false
		C._k21_instant_inv_units = setmetatable({}, { __mode = "k" })
		C._k22_obj_states = setmetatable({}, { __mode = "k" })
		C._k22_hit_count = 0
		C._k22_hit_track = setmetatable({}, { __mode = "k" })
	end

	C.tick_mission = function(state, dt)
		if not C._hooks_due or C._hooks_due("mission", dt) then
			C.install_mission_hooks()
		end
		if C._idle_skip and C._idle_skip("mission") and C._mission_fail_pending == nil then return end
		pcall(C._step_mission_fail, state)
		pcall(C._track_landed_players, state)
		pcall(C.step_k20_wild_mines, state)
		pcall(C.step_k20_assassinate_flee, state)
		pcall(C.step_k21_countdown_boss, state)
		pcall(C.step_k21_extract_assault, state)
		pcall(C.step_k21_instant_win, state)
		pcall(C.step_k22_limits, state)
		pcall(C.step_k22_hit_limit, state)
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		C._k20_scan_acc = (C._k20_scan_acc or 0) + dtv
		if C._k20_scan_acc >= 0.5 then
			C._k20_scan_acc = C._k20_scan_acc - 0.5
			if C._k20_scan_acc >= 0.5 then C._k20_scan_acc = 0 end
			pcall(C.step_k20_escort_hp_regen, state)
			pcall(C.step_k20_hide_objectives, state)
			pcall(C.step_k22_obj_fail, state)
		end
	end

	bus.on_tick("controls_mission", C.tick_mission)
	bus.on_reset("controls_mission", C.reset_mission)
	pcall(C.install_mission_hooks)
	end
end
