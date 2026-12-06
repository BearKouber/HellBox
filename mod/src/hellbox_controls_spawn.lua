-- HellBox 控件游戏侧出怪公共底子、K16 刷怪数量与 K19（hellbox_controls_spawn.lua，2026-12-05 批次 6 B/C 部分）
-- 共用全局 HellBoxControls 表：
-- 1) 1.3 任务类型与阵营/队伍中心工具：C.mission_type / C.is_regular_mission / C.current_race / C.team_center；
-- 2) 1.4 spawn_rules 控件层贡献框架：C.add_spawn_layer_contrib / C.build_spawn_layer / C.sync_spawn_layer；
-- 3) 1.5 出怪节奏额外倍率框架：C.add_pacing_contrib / C.spawn_pacing_extra（供 custom_modifiers.lua 叠加 515～517）；
-- 4) B 部分元素：
--    - K16 刷怪数量倍率（k16_spawn_mult，0.5～3.0，E128 前半）；
--    - K19 同屏上限（k19_cap，16～48，E128 后半）；
--    - K19 E127 兵种池替换（heavy / fodder / rush / single，all 时巡逻首位保底本族侦察兵，single 整局锁定、大怪 ×0.5、房主 HUD 10s）；
--    - K19 E130 四面包夹（EncounterManager.add_events，4 方向间隔 90°，单 event 拆最多 4 份不丢捆，顺便修正原版累加坐标）；
--    - K19 E131 刷怪最小安全距离（≥3.5m）与屏幕内贴脸（三处屏外推离同步绕开：spawn_rules layer.onscreen / SpawnManager.get_spawn_points / PatrolManager.update_host）；
-- 5) C 部分元素（K19 其余 7 项；E136 驻军首领在 custom_modifiers.lua 1.6.2）：
--    - E125 巡逻禁用（vanilla / quiet 撤离唤醒 / off，改 patrols_disabled 并包装 add_initial_patrols，不调 set_disabled）；
--    - E132 拉警报前摇（敌军表层 all["enemy_info.encounter_countdown_time"] = { set, min=0.15 }，覆盖全部 9 种侦察兵）；
--    - E133 警报连环与多倍波次（EncounterManager.start_encounter，防连环 gap 与多倍波次封顶 6 波、补齐 wave_sizes）；
--    - E134 巡逻侦测半径与无视趴地（EnemyUtility.check_alert 链式兼容 better_gear 烟雾隐身，全库仅 9 种侦察兵调用）；
--    - E126 定时强制警报（B.every + 3s 预警「增援将至」，排队≥3 或场上≥上限-2 跳过，撤离中照常触发）；
--    - E124 越拖越难（按 B.mission_time 算 0～6 档，节奏 ×0.85^N + 上限 +4×N 封顶 k19_escalate_cap，主客机均显「威胁等级 Lv.N」）；
--    - E135 报复关节奏（ObjectiveGenocideComponent.update_masters 链式包装，仅 genocide 房主首见改 wait/skip，每帧钳 gap，训练关让位 HellBoxStrong）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	-- ============================================================ 运行期状态表（跨局在 reset_spawn 清理，踩坑 #20）
	C._spawn_layer_contribs = C._spawn_layer_contribs or {}
	C._spawn_layer_order = C._spawn_layer_order or {}
	C._spawn_layer_acc = C._spawn_layer_acc or 0.5
	C._pacing_contribs = C._pacing_contribs or {}
	C._pacing_order = C._pacing_order or {}
	C._k19_single_pick = C._k19_single_pick or nil
	C._k19_single_race = C._k19_single_race or nil
	C._k19_single_hud_until = C._k19_single_hud_until or 0
	C._spawn_rand_override = C._spawn_rand_override or nil
	-- C 部分运行期状态（跨局在 reset_spawn 清理，踩坑 #20）
	C._k19_patrol_pm = C._k19_patrol_pm or nil
	C._k19_patrol_set_by_us = C._k19_patrol_set_by_us or false
	C._k19_patrol_woke_extract = C._k19_patrol_woke_extract or false
	C._k19_force_wave_period = C._k19_force_wave_period or nil
	C._k19_gen_seen = C._k19_gen_seen or setmetatable({}, { __mode = "k" })
	C._k19_enemy_layer_reg = C._k19_enemy_layer_reg or false

	-- 三族本族巨型精英首领池（不含 Boss；与 custom_modifiers.lua GARRISON_POOL[*].elite 一致，供 E136/E149 复用）
	C.K19_ELITE_LEADERS = {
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

	-- ============================================================ E127 三族兵种池常量
	-- 全部路径逐条核实自原版 lua__generated__unit_paths.lua 且对照 ai/drill_monsters.json(test="ok")，
	-- 严格排除 Boss、触手(bug_impaler_tentacle)、炸弹/跟踪球(*_bomb / cyborg_soldier_grenade)、崩溃单位(cyborg_soldier_machinegun / illuminate_obelisk_shield)、召唤物与建筑。

	-- 三族原版巡逻主力侦察兵（均在 9 种会拉警报怪名单内：bug_scout / cyborg_soldier_grenadelauncher / illuminate_observer）
	C.K19_POOL_SCOUT = {
		bugs = "characters/bug_scout/bug_scout",
		cyborgs = "characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher",
		illuminates = "characters/illuminate_observer/illuminate_observer",
	}

	C.K19_POOL_PRESETS = {
		bugs = {
			heavy = {
				{ path = "characters/bug_tank/bug_tank", n = 2 },
				{ path = "characters/bug_tank/bug_tank_heavy", n = 1 },
				{ path = "characters/bug_impaler/bug_impaler", n = 1 },
				{ path = "characters/bug_warrior/bug_warrior_commander", n = 2 },
			},
			fodder = {
				{ path = "characters/bug_scout/bug_scout", n = 2 },
				{ path = "characters/bug_warrior/bug_warrior", n = 2 },
				{ path = "characters/bug_scout_jumping/bug_scout_jumping", n = 1 },
			},
			rush = {
				{ path = "characters/bug_stalker/bug_stalker", n = 2 },
				{ path = "characters/bug_scout_jumping/bug_scout_jumping", n = 2 },
				{ path = "characters/bug_hls/bug_hls", n = 1 },
			},
		},
		cyborgs = {
			heavy = {
				{ path = "characters/cyborg_hulk/cyborg_hulk", n = 2 },
				{ path = "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate", n = 1 },
				{ path = "characters/cyborg_ifv/cyborg_ifv", n = 1 },
				{ path = "characters/cyborg_berserker/cyborg_berserker_elite", n = 2 },
			},
			fodder = {
				{ path = "characters/cyborg_initiate/cyborg_initiate", n = 2 },
				{ path = "characters/cyborg_initiate/cyborg_initiate_elite", n = 2 },
				{ path = "characters/cyborg_soldier/cyborg_soldier", n = 1 },
			},
			rush = {
				{ path = "characters/cyborg_dog/cyborg_dog_01", n = 3 },
				{ path = "characters/cyborg_berserker/cyborg_berserker", n = 2 },
				{ path = "characters/cyborg_initiate/cyborg_initiate_elite", n = 1 },
			},
		},
		illuminates = {
			heavy = {
				{ path = "characters/illuminate_illusionist/illuminate_illusionist", n = 2 },
				{ path = "characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate", n = 1 },
				{ path = "characters/illuminate_obelisk/illuminate_obelisk", n = 2 },
				{ path = "characters/illuminate_tripod/illuminate_tripod_elite", n = 2 },
			},
			fodder = {
				{ path = "characters/illuminate_tripod/illuminate_tripod", n = 2 },
				{ path = "characters/illuminate_apprentice/illuminate_apprentice", n = 2 },
				{ path = "characters/illuminate_observer/illuminate_observer", n = 1 },
			},
			rush = {
				{ path = "characters/illuminate_trickster/illuminate_trickster", n = 2 },
				{ path = "characters/illuminate_hunter/illuminate_hunter_elite", n = 2 },
				{ path = "characters/illuminate_hunter/illuminate_hunter", n = 1 },
			},
		},
	}

	C.K19_SINGLE_WHITELIST = {
		bugs = {
			"characters/bug_scout/bug_scout",
			"characters/bug_scout_jumping/bug_scout_jumping",
			"characters/bug_warrior/bug_warrior",
			"characters/bug_warrior/bug_warrior_elite",
			"characters/bug_warrior/bug_warrior_commander",
			"characters/bug_stalker/bug_stalker",
			"characters/bug_hls/bug_hls",
			"characters/bug_tank/bug_tank",
			"characters/bug_tank/bug_tank_heavy",
			"characters/bug_impaler/bug_impaler",
		},
		cyborgs = {
			"characters/cyborg_initiate/cyborg_initiate",
			"characters/cyborg_initiate/cyborg_initiate_elite",
			"characters/cyborg_soldier/cyborg_soldier",
			"characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher",
			"characters/cyborg_soldier_shield/cyborg_soldier_shield",
			"characters/cyborg_soldier_cannon/cyborg_soldier_cannon",
			"characters/cyborg_dog/cyborg_dog_01",
			"characters/cyborg_berserker/cyborg_berserker",
			"characters/cyborg_berserker/cyborg_berserker_elite",
			"characters/cyborg_hulk/cyborg_hulk",
			"characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate",
			"characters/cyborg_ifv/cyborg_ifv",
		},
		illuminates = {
			"characters/illuminate_observer/illuminate_observer",
			"characters/illuminate_observer/illuminate_observer_elite",
			"characters/illuminate_observer/illuminate_observer_obsidian",
			"characters/illuminate_tripod/illuminate_tripod",
			"characters/illuminate_tripod/illuminate_tripod_elite",
			"characters/illuminate_apprentice/illuminate_apprentice",
			"characters/illuminate_trickster/illuminate_trickster",
			"characters/illuminate_hunter/illuminate_hunter",
			"characters/illuminate_hunter/illuminate_hunter_elite",
			"characters/illuminate_obelisk/illuminate_obelisk",
			"characters/illuminate_illusionist/illuminate_illusionist",
			"characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate",
		},
	}

	-- single 抽中以下大型重甲单位时，层数量倍率 ×0.5（防刷爆或卡刷点）
	C.K19_SINGLE_HEAVY = {
		["characters/bug_tank/bug_tank"] = true,
		["characters/bug_tank/bug_tank_heavy"] = true,
		["characters/bug_impaler/bug_impaler"] = true,
		["characters/cyborg_hulk/cyborg_hulk"] = true,
		["characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate"] = true,
		["characters/cyborg_ifv/cyborg_ifv"] = true,
		["characters/illuminate_obelisk/illuminate_obelisk"] = true,
		["characters/illuminate_illusionist/illuminate_illusionist"] = true,
		["characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate"] = true,
	}

	-- 中文显示名表（与游戏简体中文图鉴 / ai/drill_monsters.json 一致；未命中回退英文尾段）
	C.K19_ENEMY_ZH = {
		["characters/bug_scout/bug_scout"] = "侦查虫",
		["characters/bug_scout_jumping/bug_scout_jumping"] = "先驱虫",
		["characters/bug_warrior/bug_warrior"] = "武斗虫",
		["characters/bug_warrior/bug_warrior_elite"] = "精英部队",
		["characters/bug_warrior/bug_warrior_commander"] = "虫族指挥官",
		["characters/bug_stalker/bug_stalker"] = "追踪虫",
		["characters/bug_hls/bug_hls"] = "黑暗影者",
		["characters/bug_tank/bug_tank"] = "坦克虫",
		["characters/bug_tank/bug_tank_heavy"] = "巨兽",
		["characters/bug_impaler/bug_impaler"] = "刺钉虫",
		["characters/cyborg_initiate/cyborg_initiate"] = "初始者",
		["characters/cyborg_initiate/cyborg_initiate_elite"] = "畸形人",
		["characters/cyborg_soldier/cyborg_soldier"] = "生化兵",
		["characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher"] = "班长战士",
		["characters/cyborg_soldier_shield/cyborg_soldier_shield"] = "军团士兵",
		["characters/cyborg_soldier_cannon/cyborg_soldier_cannon"] = "复合人",
		["characters/cyborg_dog/cyborg_dog_01"] = "猎犬",
		["characters/cyborg_berserker/cyborg_berserker"] = "狂暴者",
		["characters/cyborg_berserker/cyborg_berserker_elite"] = "屠夫",
		["characters/cyborg_hulk/cyborg_hulk"] = "巨型者",
		["characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate"] = "战争领主",
		["characters/cyborg_ifv/cyborg_ifv"] = "步兵战车",
		["characters/illuminate_observer/illuminate_observer"] = "光能观测者",
		["characters/illuminate_observer/illuminate_observer_elite"] = "看守者",
		["characters/illuminate_observer/illuminate_observer_obsidian"] = "黑曜石观测者",
		["characters/illuminate_tripod/illuminate_tripod"] = "三脚电械",
		["characters/illuminate_tripod/illuminate_tripod_elite"] = "步行者",
		["characters/illuminate_apprentice/illuminate_apprentice"] = "光能学徒",
		["characters/illuminate_trickster/illuminate_trickster"] = "光弃者",
		["characters/illuminate_hunter/illuminate_hunter"] = "光猎者",
		["characters/illuminate_hunter/illuminate_hunter_elite"] = "光猎者（护盾型）",
		["characters/illuminate_obelisk/illuminate_obelisk"] = "奥贝利斯",
		["characters/illuminate_illusionist/illuminate_illusionist"] = "幻光大师",
		["characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate"] = "光能决策者",
	}

	-- ============================================================ 1.3 任务类型、阵营与队伍中心公共工具
	C._spawn_rand = function()
		if type(C._spawn_rand_override) == "function" then
			local ok, v = pcall(C._spawn_rand_override)
			if ok and C.is_finite(v) then
				return v
			end
		end
		return math.random()
	end

	C._spawn_color = function(a, r, g, b)
		local col_fn = rawget(_G, "Color")
		if type(col_fn) == "function" then
			local ok, col = pcall(col_fn, a, r, g, b)
			if ok and col ~= nil then return col end
		end
		return { a, r, g, b }
	end

	C._spawn_vec3 = function(x, y, z)
		local V3 = rawget(_G, "Vector3")
		if V3 ~= nil then
			local ok, v = pcall(V3, x, y, z or 0)
			if ok and v ~= nil then return v end
		end
		return { x = x, y = y, z = z or 0 }
	end

	C._spawn_box_vec3 = function(x, y, z)
		local v = C._spawn_vec3(x, y, z or 0)
		local V3A = rawget(_G, "Vector3Aux")
		if type(V3A) == "table" and type(V3A.box) == "function" then
			local out = { x = 0, y = 0, z = 0 }
			local ok, boxed = pcall(V3A.box, out, v)
			if ok and type(boxed) == "table" then
				return boxed
			end
			if ok then
				return out
			end
		end
		return { x = x, y = y, z = z or 0 }
	end

	-- 1.3 任务类型判断：照 extract_beacon_component.lua:23 调用 DifficultySettings.get_mission_type(gl.seed)
	-- 原版 DifficultySettings.mission_type_lookup 全部 5 值："mission" / "boss" / "genocide" / "provinggrounds" / "provinggrounds_genocide_map"
	-- 训练场、飞船、无 generated_level 一律返回 nil
	C.mission_type = function(state)
		state = state or C.current_game_state()
		if type(state) ~= "table" or state.is_training == true then
			return nil
		end
		local gl = state.generated_level
		if type(gl) ~= "table" then
			return nil
		end
		local ds = rawget(_G, "DifficultySettings")
		if type(ds) == "table" and type(ds.get_mission_type) == "function" and type(gl.seed) == "number" then
			local ok, mt = pcall(ds.get_mission_type, gl.seed)
			if ok and type(mt) == "string" and mt ~= "" then
				return mt
			end
		end
		if type(gl.mission_type_name) == "string" and gl.mission_type_name ~= "" then
			return gl.mission_type_name
		end
		return nil
	end

	C.is_regular_mission = function(state)
		return C.mission_type(state) == "mission"
	end

	C.current_race = function(state)
		state = state or C.current_game_state()
		local sr = rawget(_G, "SpawnRulesMod")
		if type(sr) == "table" and type(sr.race) == "function" then
			local ok, r = pcall(sr.race)
			if ok and C.K19_POOL_SCOUT[r] then
				return r
			end
		end
		if type(state) == "table" then
			local em = state.encounter_manager
			if type(em) == "table" and C.K19_POOL_SCOUT[em.mission_enemy] then
				return em.mission_enemy
			end
			local gl = state.generated_level
			if type(gl) == "table" and C.K19_POOL_SCOUT[gl.enemy] then
				return gl.enemy
			end
		end
		return nil
	end

	-- 3.3 活着的潜兵位置平均（复用 C.all_alive_avatars）
	C.team_center = function(state)
		state = state or C.current_game_state()
		local avs = C.all_alive_avatars(state)
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.world_position) ~= "function" then
			return nil
		end
		local sx, sy, sz, n = 0, 0, 0, 0
		for i = 1, #avs do
			local u = avs[i]
			if u and not C.is_unit_dead(state, u) then
				local ok, p = pcall(U.world_position, u, 0)
				if ok and p and C.is_finite(p.x) and C.is_finite(p.y) then
					sx = sx + p.x
					sy = sy + p.y
					sz = sz + (C.is_finite(p.z) and p.z or 0)
					n = n + 1
				end
			end
		end
		if n <= 0 then
			return nil
		end
		return C._spawn_vec3(sx / n, sy / n, sz / n)
	end

	C._spawn_can_get_unit = function(path)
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

	C.enemy_zh_name = function(path)
		if type(path) ~= "string" then return "?" end
		local zh = C.K19_ENEMY_ZH[path]
		if zh then return zh end
		return string.match(path, "([^/]+)$") or path
	end

	-- ============================================================ 1.4 spawn_rules 控件层贡献框架
	C.add_spawn_layer_contrib = function(id, fn)
		return C._reg_ordered(C._spawn_layer_contribs, C._spawn_layer_order, id, fn)
	end

	C.build_spawn_layer = function(state)
		state = state or C.current_game_state()
		local layer = {
			mult = 1.0,
			cap = 0,
			pool = { a = nil, p = nil },
			onscreen = false,
		}
		if type(state) ~= "table" or state.is_server ~= true or state.is_training == true or type(state.generated_level) ~= "table" then
			return layer
		end
		for i = 1, #C._spawn_layer_order do
			local id = C._spawn_layer_order[i]
			local cb = C._spawn_layer_contribs[id]
			if type(cb) == "function" then
				local ok, err = pcall(cb, layer, state)
				if not ok then
					C.log_limited("spawn_layer:" .. tostring(id), err)
				end
			end
		end
		local m = tonumber(layer.mult)
		if not C.is_finite(m) or m <= 0 then
			m = 1.0
		else
			m = C.clamp(m, 0.1, 20.0)
			if math.abs(m - 1.0) <= 1e-4 then m = 1.0 end
		end
		layer.mult = m

		local cap = tonumber(layer.cap)
		if not C.is_finite(cap) or cap <= 16 then
			cap = 0
		else
			cap = math.min(48, math.floor(cap))
		end
		layer.cap = cap
		layer.onscreen = (layer.onscreen == true)
		if type(layer.pool) ~= "table" then
			layer.pool = { a = nil, p = nil }
		end
		return layer
	end

	C.sync_spawn_layer = function(state)
		local sr = rawget(_G, "SpawnRulesMod")
		if type(sr) ~= "table" or type(sr.set_ctl) ~= "function" then
			return false
		end
		local layer = C.build_spawn_layer(state)
		return sr.set_ctl(layer)
	end

	-- ============================================================ 1.5 出怪节奏组合框架（与老字段 515～517 叠乘）
	C.add_pacing_contrib = function(id, fn)
		return C._reg_ordered(C._pacing_contribs, C._pacing_order, id, fn)
	end

	C.spawn_pacing_extra = function(state)
		state = state or C.current_game_state()
		local pi, pm, wi = 1.0, 1.0, 1.0
		if type(state) == "table" and state.is_server == true and state.is_training ~= true and type(state.generated_level) == "table" then
			for i = 1, #C._pacing_order do
				local id = C._pacing_order[i]
				local cb = C._pacing_contribs[id]
				if type(cb) == "function" then
					local ok, a, b, c = pcall(cb, state)
					if not ok then
						C.log_limited("spawn_pacing:" .. tostring(id), a)
					elseif type(a) == "table" then
						local v1, v2, v3 = tonumber(a.patrol_interval), tonumber(a.patrol_max), tonumber(a.wave_interval)
						if C.is_finite(v1) and v1 > 0 then pi = pi * v1 end
						if C.is_finite(v2) and v2 > 0 then pm = pm * v2 end
						if C.is_finite(v3) and v3 > 0 then wi = wi * v3 end
					else
						local v1, v2, v3 = tonumber(a), tonumber(b), tonumber(c)
						if C.is_finite(v1) and v1 > 0 then pi = pi * v1 end
						if C.is_finite(v2) and v2 > 0 then pm = pm * v2 end
						if C.is_finite(v3) and v3 > 0 then wi = wi * v3 end
					end
				end
			end
		end
		return {
			patrol_interval = C.clamp(pi, 0.05, 10.0),
			patrol_max = C.clamp(pm, 0.05, 10.0),
			wave_interval = C.clamp(wi, 0.05, 10.0),
		}
	end

	-- ============================================================ K16 刷怪数量倍率（E128 前半）
	C.add_spawn_layer_contrib("k16_spawn_mult", function(layer, state)
		local m = C.num("k16_spawn_mult", 1.0, 0.5, 3.0)
		if math.abs(m - 1.0) > 1e-4 then
			layer.mult = (layer.mult or 1.0) * m
		end
	end)

	-- ============================================================ K19 同屏上限（E128 后半）
	C.add_spawn_layer_contrib("k19_cap", function(layer, state)
		local cap = math.floor(C.num("k19_cap", 16, 16, 48) + 0.5)
		if cap > 16 then
			layer.cap = math.max(layer.cap or 0, math.min(48, cap))
		end
	end)

	-- ============================================================ K19 E127 兵种池替换（仅普通任务图、房主）
	C._filter_pool_list = function(src)
		if type(src) ~= "table" then return nil end
		local out = {}
		for i = 1, #src do
			local it = src[i]
			if type(it) == "table" and C._spawn_can_get_unit(it.path) then
				out[#out + 1] = { path = it.path, n = math.max(1, math.floor(tonumber(it.n) or 1)) }
			end
		end
		return #out > 0 and out or nil
	end

	C.add_spawn_layer_contrib("k19_pool", function(layer, state)
		local mode = tostring(C.p("k19_pool", "vanilla"))
		if mode ~= "heavy" and mode ~= "fodder" and mode ~= "rush" and mode ~= "single" then
			return
		end
		if not C.is_regular_mission(state) then
			return
		end
		local race = C.current_race(state)
		if not race then
			return
		end

		local a_list = nil
		if mode == "single" then
			if C._k19_single_pick == nil or C._k19_single_race ~= race then
				local wl = C.K19_SINGLE_WHITELIST[race] or {}
				local avail = {}
				for i = 1, #wl do
					if C._spawn_can_get_unit(wl[i]) then
						avail[#avail + 1] = wl[i]
					end
				end
				if #avail == 0 then
					return
				end
				local idx = math.floor(C._spawn_rand() * #avail) + 1
				if idx < 1 then idx = 1 end
				if idx > #avail then idx = #avail end
				C._k19_single_pick = avail[idx]
				C._k19_single_race = race
				C._k19_single_hud_until = C.now_sec() + 10.0
			end
			if not C._spawn_can_get_unit(C._k19_single_pick) then
				return
			end
			a_list = { { path = C._k19_single_pick, n = 1 } }
			if C.K19_SINGLE_HEAVY[C._k19_single_pick] then
				layer.mult = (layer.mult or 1.0) * 0.5
			end
		else
			local rtab = C.K19_POOL_PRESETS[race]
			local raw_list = type(rtab) == "table" and rtab[mode] or nil
			a_list = C._filter_pool_list(raw_list)
			if not a_list then
				return
			end
		end

		layer.pool = layer.pool or {}
		layer.pool.a = a_list

		local scope = tostring(C.p("k19_pool_scope", "alarm"))
		if scope == "all" then
			local p_list = {}
			local scout = C.K19_POOL_SCOUT[race]
			if scout and C._spawn_can_get_unit(scout) then
				-- 第一项固定放本族侦察兵（权重 1）：spread() 按顺序分，只数 >= 1 的巡逻队必含 1 只会拉警报的侦察兵
				p_list[#p_list + 1] = { path = scout, n = 1 }
			end
			for i = 1, #a_list do
				if a_list[i].path ~= scout then
					p_list[#p_list + 1] = { path = a_list[i].path, n = a_list[i].n }
				end
			end
			if #p_list > 0 then
				layer.pool.p = p_list
			end
		end
	end)

	bus.hud_add("k19_single", 250, function(state, now)
		if type(state) ~= "table" or state.is_server ~= true then
			return nil
		end
		if not C.is_regular_mission(state) then
			return nil
		end
		if tostring(C.p("k19_pool", "vanilla")) ~= "single" then
			return nil
		end
		if not C._k19_single_pick or (now or C.now_sec()) > (C._k19_single_hud_until or 0) then
			return nil
		end
		return {
			{ "本局单一兵种：" .. C.enemy_zh_name(C._k19_single_pick), C._spawn_color(255, 255, 215, 90) },
		}
	end)

	-- ============================================================ K19 E131 屏幕内贴脸控件层开关
	C.add_spawn_layer_contrib("k19_onscreen", function(layer, state)
		if C.is_regular_mission(state) and C.on("k19_onscreen_on", false) then
			layer.onscreen = true
		end
	end)

	-- ============================================================ K19 E130 四面包夹 + E131 最小安全距离（EncounterManager.add_events，房主、mission 图）
	-- 原版依据：encounter_manager.lua:395-424（原版 var_11_1 = arg_11_2 原地累加，导致第 2 条起坐标漂移；包夹/距离模式下以队伍中心重算顺便修正）。
	-- 原版 encounter_settings_*.lua 中 event.distance 分布为 0/2/3/4/5/7/8/10m；包夹模式遇 distance<=0 时兜底取 6.0m。
	C._wrap_em_add_events = function(em_cls)
		if type(em_cls) ~= "table" or type(em_cls.add_events) ~= "function" then
			return false
		end
		if rawget(em_cls, "_hb_ctl_spawn_em_add_events") then
			return true
		end
		local orig_ae = em_cls.add_events
		em_cls.add_events = function(self, wave, pos, ...)
			local state = C.current_game_state()
			local active_map = type(state) == "table" and state.is_server == true and C.is_regular_mission(state)
			local surround = active_map and (tostring(C.p("k19_spawn_dir", "vanilla")) == "surround")
			local raw_dist = active_map and C.num("k19_spawn_dist", 0.0, 0.0, 25.0) or 0.0
			local use_dist = active_map and (raw_dist > 0)

			if not surround and not use_dist then
				return orig_ae(self, wave, pos, ...)
			end

			local orig_pos = nil
			if pos ~= nil and C.is_finite(pos.x) and C.is_finite(pos.y) then
				orig_pos = { x = pos.x, y = pos.y, z = C.is_finite(pos.z) and pos.z or 0 }
			end
			local pre_n = (type(self) == "table" and type(self.active_events) == "table") and #self.active_events or 0

			local r = { pcall(orig_ae, self, wave, pos, ...) }
			if not r[1] then
				error(r[2], 0)
			end

			pcall(function()
				if type(self) ~= "table" or type(self.active_events) ~= "table" then
					return
				end
				local evs = self.active_events
				local post_n = #evs
				local added_n = post_n - pre_n
				if added_n <= 0 then
					return
				end

				local center = C.team_center(state) or orig_pos
				if not center or not C.is_finite(center.x) or not C.is_finite(center.y) then
					return
				end

				local src_evs = (type(wave) == "table" and type(wave.events) == "table") and wave.events or {}
				local orig_dists = {}
				for i = 1, added_n do
					local se = src_evs[i]
					local d = (type(se) == "table" and tonumber(se.distance)) or 0
					if not C.is_finite(d) or d <= 0 then
						d = 6.0
					end
					orig_dists[i] = d
				end

				-- E130：单条 event 时把 groups 轮询拆成最多 4 份（各自 delay 不变、绝不丢捆）
				if surround and added_n == 1 then
					local ev1 = evs[pre_n + 1]
					if type(ev1) == "table" and type(ev1.groups) == "table" and #ev1.groups > 1 then
						local k = math.min(4, #ev1.groups)
						local buckets = {}
						for b = 1, k do
							buckets[b] = {}
						end
						for j = 1, #ev1.groups do
							local bi = ((j - 1) % k) + 1
							local dst = buckets[bi]
							dst[#dst + 1] = ev1.groups[j]
						end
						ev1.groups = buckets[1]
						local base_d = orig_dists[1]
						for b = 2, k do
							evs[#evs + 1] = {
								duration = ev1.duration or 0,
								spawn_pos = C._spawn_box_vec3(center.x, center.y, center.z or 0),
								delay = ev1.delay,
								groups = buckets[b],
								wave_id = ev1.wave_id,
								wave_cost = ev1.wave_cost,
							}
							orig_dists[b] = base_d
						end
						added_n = k
					end
				end

				local custom_dist = use_dist and math.max(3.5, raw_dist) or nil
				local base_angle = C._spawn_rand() * (math.pi * 2)
				local cz = C.is_finite(center.z) and center.z or 0

				for i = 1, added_n do
					local ev = evs[pre_n + i]
					if type(ev) == "table" then
						local angle = surround and (base_angle + (i - 1) * (math.pi * 0.5)) or (C._spawn_rand() * (math.pi * 2))
						local dist = custom_dist or orig_dists[i] or 6.0
						local nx = center.x + math.cos(angle) * dist
						local ny = center.y + math.sin(angle) * dist
						ev.spawn_pos = C._spawn_box_vec3(nx, ny, cz)
					end
				end
			end)

			return unpack(r, 2, table.maxn(r))
		end
		em_cls._hb_ctl_spawn_em_add_events = true
		C.log("装上了：EncounterManager.add_events (k19_surround/dist)", "INFO")
		return true
	end

	-- ============================================================ K19 E131 屏幕内贴脸其余两处原版包装（房主、mission 图）
	-- 处 1：spawn_rules.lua:2101 读 layer.onscreen；
	-- 处 2：SpawnManager.get_spawn_points（含 queue_group_spawn L95 与 update 重试 L310）：临时清 group.force_outside_screen；
	-- 处 3：PatrolManager.update_host（patrol_manager.lua:278 唯一一处调 get_closest_position_outside_frustum）：调用期间临时直返原坐标。
	C._wrap_sm_onscreen = function(sm_cls)
		if type(sm_cls) ~= "table" or type(sm_cls.get_spawn_points) ~= "function" then
			return false
		end
		if rawget(sm_cls, "_hb_ctl_spawn_sm_gsp") then
			return true
		end
		local orig_gsp = sm_cls.get_spawn_points
		sm_cls.get_spawn_points = function(self, center, step, group, ...)
			local state = C.current_game_state()
			if type(state) == "table" and state.is_server == true
				and C.is_regular_mission(state)
				and C.on("k19_onscreen_on", false)
				and type(group) == "table" and group.force_outside_screen == true then
				return C.with_overrides(group, { force_outside_screen = false }, orig_gsp, self, center, step, group, ...)
			end
			return orig_gsp(self, center, step, group, ...)
		end
		sm_cls._hb_ctl_spawn_sm_gsp = true
		C.log("装上了：SpawnManager.get_spawn_points (k19_onscreen)", "INFO")
		return true
	end

	C._wrap_pm_onscreen = function(pm_cls)
		if type(pm_cls) ~= "table" or type(pm_cls.update_host) ~= "function" then
			return false
		end
		if rawget(pm_cls, "_hb_ctl_spawn_pm_uh") then
			return true
		end
		local orig_uh = pm_cls.update_host
		pm_cls.update_host = function(self, dt, ...)
			local state = C.current_game_state()
			if type(state) == "table" and state.is_server == true
				and C.is_regular_mission(state)
				and C.on("k19_onscreen_on", false) then
				local cam = rawget(_G, "CameraManager")
				if type(cam) == "table" and type(cam.get_closest_position_outside_frustum) == "function" then
					return C.with_overrides(cam, {
						get_closest_position_outside_frustum = function(_, p) return p end,
					}, orig_uh, self, dt, ...)
				end
			end
			return orig_uh(self, dt, ...)
		end
		pm_cls._hb_ctl_spawn_pm_uh = true
		C.log("装上了：PatrolManager.update_host (k19_onscreen)", "INFO")
		return true
	end

	-- ============================================================ K19 E125 巡逻禁用（仅 mission 图、房主；不调 set_disabled）
	-- 原版依据：patrol_manager.lua:25,395,484-496（add_initial_patrols 仅接收 self），state_game.lua:663,2752（开局/换房主首个 tick 前即调 add_initial_patrols）。
	C._is_extracting = function(state, mm_override)
		local mm = mm_override or (type(state) == "table" and state.mission_manager or nil)
		if type(mm) ~= "table" then
			return false
		end
		if type(mm.get_is_extracting) == "function" then
			local ok, yes = pcall(mm.get_is_extracting, mm)
			if ok then
				return yes == true
			end
		end
		return mm.is_extracting == true
	end

	C._patrol_is_regular_mission = function(pm, state)
		if type(state) ~= "table" then
			state = C.current_game_state()
		end
		if type(state) ~= "table" then
			local fc = rawget(_G, "FlowCallbacks")
			if type(fc) == "table" and type(fc.current_state) == "table" then
				state = fc.current_state
			end
		end
		if type(state) == "table" then
			return state.is_server == true and C.is_regular_mission(state)
		end
		if type(pm) == "table" and type(pm.level) == "table" then
			local ds = rawget(_G, "DifficultySettings")
			if type(ds) == "table" and type(ds.get_mission_type) == "function" and type(pm.level.seed) == "number" then
				local ok, mt = pcall(ds.get_mission_type, pm.level.seed)
				if ok then
					return mt == "mission"
				end
			end
			if type(pm.level.mission_type_name) == "string" then
				return pm.level.mission_type_name == "mission"
			end
		end
		return false
	end

	C._patrol_count = function(pm)
		if type(pm) ~= "table" then
			return 0
		end
		if type(pm.patrols) == "table" then
			return #pm.patrols
		end
		if type(pm.get_num_patrols) == "function" then
			local ok, n = pcall(pm.get_num_patrols, pm)
			if ok and type(n) == "number" then
				return n
			end
		end
		return 0
	end

	C._patrol_has_objectives = function(pm, state)
		local mm = (type(pm) == "table" and pm.mission_manager) or (type(state) == "table" and state.mission_manager) or nil
		if type(mm) ~= "table" then
			return true
		end
		if type(mm.get_objectives) == "function" then
			local ok, objs = pcall(mm.get_objectives, mm)
			if ok and type(objs) == "table" then
				return #objs > 0
			end
		end
		if type(mm.objectives) == "table" then
			return #mm.objectives > 0
		end
		return true
	end

	C._wrap_pm_add_initial_patrols = function(pm_cls)
		if type(pm_cls) ~= "table" or type(pm_cls.add_initial_patrols) ~= "function" then
			return false
		end
		if rawget(pm_cls, "_hb_ctl_spawn_pm_aip") then
			return true
		end
		local orig_aip = pm_cls.add_initial_patrols
		pm_cls.add_initial_patrols = function(self, ...)
			if C._patrol_is_regular_mission(self, nil) then
				local mode = tostring(C.p("k19_patrol_mode", "vanilla"))
				if mode == "off" or (mode == "quiet" and not C._is_extracting(nil, type(self) == "table" and self.mission_manager or nil)) then
					if type(self) == "table" then
						self.patrols_disabled = true
						C._k19_patrol_pm = self
						C._k19_patrol_set_by_us = true
						C._k19_patrol_woke_extract = false
					end
					return
				end
			end
			return orig_aip(self, ...)
		end
		pm_cls._hb_ctl_spawn_pm_aip = true
		C.log("装上了：PatrolManager.add_initial_patrols (k19_patrol_mode)", "INFO")
		return true
	end

	C.step_k19_patrol_mode = function(state)
		if type(state) ~= "table" or state.is_server ~= true then
			return
		end
		local pm = state.patrol_manager
		if type(pm) ~= "table" then
			return
		end
		if C._k19_patrol_pm ~= pm then
			C._k19_patrol_pm = pm
			C._k19_patrol_set_by_us = false
			C._k19_patrol_woke_extract = false
		end

		local mode = C.is_regular_mission(state) and tostring(C.p("k19_patrol_mode", "vanilla")) or "vanilla"
		if mode ~= "off" and mode ~= "quiet" then
			mode = "vanilla"
		end

		if mode == "off" then
			pm.patrols_disabled = true
			C._k19_patrol_set_by_us = true
			C._k19_patrol_woke_extract = false
		elseif mode == "quiet" then
			local extracting = C._is_extracting(state, pm.mission_manager)
			if not extracting then
				pm.patrols_disabled = true
				C._k19_patrol_set_by_us = true
				C._k19_patrol_woke_extract = false
			else
				if C._k19_patrol_set_by_us then
					pm.patrols_disabled = false
					C._k19_patrol_set_by_us = false
				end
				if not C._k19_patrol_woke_extract then
					C._k19_patrol_woke_extract = true
					if C._patrol_count(pm) == 0 and type(pm.add_initial_patrols) == "function" and C._patrol_has_objectives(pm, state) then
						pcall(pm.add_initial_patrols, pm)
					end
				end
			end
		else
			-- vanilla 或被 C.p 关掉：只放回我们设过的 patrols_disabled
			if C._k19_patrol_set_by_us then
				pm.patrols_disabled = false
				C._k19_patrol_set_by_us = false
			end
			C._k19_patrol_woke_extract = false
		end
	end

	-- ============================================================ K19 E132 拉警报前摇（敌军表层，覆盖全部 9 种侦察兵）
	-- 原版依据：3 种走 check_alarm（bug_scout / cyborg_soldier_grenadelauncher / cyborg_soldier_shield）
	-- + 6 种直读 enemy_info.encounter_countdown_time（bug_scout_jumping / bug_hls / cyborg_ifv / illuminate_observer / _elite / _obsidian），
	-- 全部带 enemy_info.enemy_name 与 encounter_countdown_time，与 better_gear 7 字段零重叠，控件层覆盖数据页「班长和军团」。
	C._register_k19_enemy_layer = function()
		if C._k19_enemy_layer_reg or type(C.add_enemy_layer_contrib) ~= "function" then
			return false
		end
		C.add_enemy_layer_contrib("k19_alarm_delay", function(layer)
			if not C.is_regular_mission() then
				return nil
			end
			local d = C.num("k19_alarm_delay", 0.0, 0.0, 3.0)
			if d <= 0 then
				return nil
			end
			local clamped = C.clamp(d, 0.15, 3.0)
			local all_ops = C.ensure_enemy_all_entry(layer)
			C.merge_enemy_op(all_ops, "enemy_info.encounter_countdown_time", { set = clamped, min = 0.15 })
			return string.format("d=%.2f", clamped)
		end)
		C._k19_enemy_layer_reg = true
		return true
	end
	C._register_k19_enemy_layer()

	-- ============================================================ K19 E133 警报连环 / 多倍波次（EncounterManager.start_encounter，房主、mission 图）
	-- 原版依据：encounter_manager.lua:319-385,426-506。原版 build_encounter(rem) 按 encounter_difficulty - rem 扣减预算，
	-- start_encounter 刚选完波后 count_remaining_encounter() 已吃满预算，故额外多倍波次调 build_encounter(0)，
	-- 且连环绕过期间临时以 with_overrides 绕过 count_remaining_encounter 防连环返回空表，总排队封顶 6 波并补齐 wave_sizes。
	C._ensure_wave_size = function(em, w)
		if type(em) ~= "table" or type(w) ~= "table" then
			return
		end
		em.wave_sizes = em.wave_sizes or {}
		if type(em.wave_sizes[w]) == "number" then
			return
		end
		local n = 0
		local egs = rawget(_G, "EnemyGroupSettings")
		if type(w.events) == "table" and type(egs) == "table" then
			for _, ev in ipairs(w.events) do
				if type(ev) == "table" and type(ev.groups) == "table" then
					for _, ref in ipairs(ev.groups) do
						local g = type(ref) == "table" and egs[ref.group] or nil
						if type(g) == "table" and type(g.units) == "table" then
							for _, u in ipairs(g.units) do
								n = n + (tonumber(u.amount) or 0)
							end
						end
					end
				end
			end
		end
		em.wave_sizes[w] = math.max(1, n)
	end

	C._cap_selected_waves = function(em, max_n)
		if type(em) ~= "table" or type(em.selected_waves) ~= "table" then
			return
		end
		local limit = max_n or 6
		while #em.selected_waves > limit do
			table.remove(em.selected_waves)
		end
		for i = 1, #em.selected_waves do
			C._ensure_wave_size(em, em.selected_waves[i])
		end
	end

	C._wrap_em_start_encounter = function(em_cls)
		if type(em_cls) ~= "table" or type(em_cls.start_encounter) ~= "function" then
			return false
		end
		if rawget(em_cls, "_hb_ctl_spawn_em_start") then
			return true
		end
		local orig_se = em_cls.start_encounter
		em_cls.start_encounter = function(self, pos, ...)
			local state = C.current_game_state()
			if type(state) ~= "table" or state.is_server ~= true or not C.is_regular_mission(state) or type(self) ~= "table" then
				return orig_se(self, pos, ...)
			end

			local gap = C.num("k19_alarm_gap", 3.0, 0.0, 3.0)
			local waves_mult = math.floor(C.num("k19_alarm_waves", 1, 1, 3) + 0.5)
			local gap_active = (gap < 3.0 - 1e-4)
			if not gap_active and waves_mult <= 1 then
				return orig_se(self, pos, ...)
			end

			local prev_t = tonumber(self.time_since_last_encounter_started)
			local bumped = false
			if gap_active and type(prev_t) == "number" and prev_t < 3.0 and prev_t >= gap - 1e-6
				and not self.disabled and not self.encounters_disabled then
				self.time_since_last_encounter_started = 3.0
				bumped = true
			end
			local entered_t = bumped and 3.0 or prev_t
			local bypass_rem = bumped and (#(type(self.selected_waves) == "table" and self.selected_waves or {}) < 6)
				and type(self.count_remaining_encounter) == "function"

			local r
			if bypass_rem then
				r = { pcall(C.with_overrides, self, { count_remaining_encounter = function() return 0 end }, orig_se, self, pos, ...) }
			else
				r = { pcall(orig_se, self, pos, ...) }
			end

			if not r[1] then
				if bumped then
					self.time_since_last_encounter_started = prev_t
				end
				error(r[2], 0)
			end

			local post_t = tonumber(self.time_since_last_encounter_started)
			local started = (type(entered_t) == "number" and entered_t >= 3.0 - 1e-6 and post_t == 0)
			if bumped and not started then
				self.time_since_last_encounter_started = prev_t
			end

			if started then
				pcall(function()
					if bumped or waves_mult > 1 then
						C._cap_selected_waves(self, 6)
					end
					if waves_mult > 1 and type(self.build_encounter) == "function" then
						local had_waves = (type(self.selected_waves) == "table" and #self.selected_waves > 0)
						self.selected_waves = type(self.selected_waves) == "table" and self.selected_waves or {}
						for _ = 1, waves_mult - 1 do
							if #self.selected_waves >= 6 then
								break
							end
							local ok_b, more = pcall(self.build_encounter, self, 0)
							if ok_b and type(more) == "table" then
								for i = 1, #more do
									if #self.selected_waves >= 6 then
										break
									end
									local w = more[i]
									if w ~= nil then
										self.selected_waves[#self.selected_waves + 1] = w
										C._ensure_wave_size(self, w)
									end
								end
							end
						end
						if #self.selected_waves > 0 and not had_waves and (tonumber(self.wave_duration) or 0) <= 0 then
							self.wave_duration = 0
						end
					end
					if type(self.selected_waves) == "table" then
						for i = 1, #self.selected_waves do
							C._ensure_wave_size(self, self.selected_waves[i])
						end
					end
				end)
			end

			return unpack(r, 2, table.maxn(r))
		end
		em_cls._hb_ctl_spawn_em_start = true
		C.log("装上了：EncounterManager.start_encounter (k19_alarm_gap/waves)", "INFO")
		return true
	end

	-- ============================================================ K19 E134 巡逻侦测半径 / 无视趴地（怪的主端机器，链式兼容 better_gear）
	-- 原版依据：enemy_utility.lua:238-271；全库检索确认仅 9 种侦察兵（3 走 check_alarm + 6 直调）+ 训练场 tutorial_enemy_droid 调用 check_alert，零非巡逻怪误伤。
	C._wrap_eu_check_alert = function(eu_cls)
		if type(eu_cls) ~= "table" or type(eu_cls.check_alert) ~= "function" then
			return false
		end
		if rawget(eu_cls, "_hb_ctl_spawn_eu_check_alert") then
			return true
		end
		local orig_ca = eu_cls.check_alert
		eu_cls.check_alert = function(enemy_state, range, raycast, ...)
			if type(range) == "number" and C.is_regular_mission() then
				local mult = C.num("k19_detect", 1.0, 0.5, 2.5)
				local ignore_prone = C.on("k19_ignore_prone_on", false)
				if math.abs(mult - 1.0) > 1e-4 or ignore_prone then
					local adj = range * mult
					if ignore_prone and type(enemy_state) == "table" then
						local tgt = enemy_state.closest_target_unit
						if tgt and C.unit_alive(tgt) then
							local ea = rawget(_G, "EntityAux")
							if type(ea) == "table" and type(ea.state) == "function" then
								local ok_h, hs = pcall(ea.state, tgt, "health")
								if ok_h and type(hs) == "table" and hs.is_dodging == true then
									adj = adj * 2.0
								end
							end
						end
					end
					return orig_ca(enemy_state, adj, raycast, ...)
				end
			end
			return orig_ca(enemy_state, range, raycast, ...)
		end
		eu_cls._hb_ctl_spawn_eu_check_alert = true
		C.log("装上了：EnemyUtility.check_alert (k19_detect/ignore_prone)", "INFO")
		return true
	end

	-- ============================================================ K19 E126 定时强制警报（仅 mission 图、房主，B.every + 3s 预警「增援将至」）
	C._count_field_enemies = function(state)
		local entm = type(state) == "table" and state.entity_manager or nil
		if type(entm) ~= "table" then
			return 0
		end
		local n = 0
		if type(entm.all_slaves_iterator) == "function" then
			local ok, iter, s, k = pcall(entm.all_slaves_iterator, entm, "enemy")
			if ok and type(iter) == "function" then
				for u in iter, s, k do
					if C.unit_alive(u) then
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
					if C.unit_alive(u) then
						n = n + 1
					end
				end
			end
		end
		return n
	end

	C._fire_k19_force_wave = function(state)
		if type(state) ~= "table" or state.is_server ~= true or not C.is_regular_mission(state) then
			return false
		end
		local em = state.encounter_manager
		if type(em) ~= "table" or type(em.start_encounter) ~= "function" then
			return false
		end
		if em.disabled or em.encounters_disabled then
			return false
		end
		if type(em.selected_waves) == "table" and #em.selected_waves >= 3 then
			return false
		end
		local gs = rawget(_G, "GameSettings")
		local cur_cap = (type(gs) == "table" and tonumber(gs.MAX_NUM_ALLOWED_ENEMIES)) or 16
		local cur_enemies = C._count_field_enemies(state)
		if cur_enemies >= cur_cap - 2 then
			return false
		end
		local center = C.team_center(state)
		if not center and type(em.get_center_of_players) == "function" then
			local ok_c, cp = pcall(em.get_center_of_players, em)
			if ok_c and cp then
				center = cp
			end
		end
		if not center then
			return false
		end

		local cur_t = tonumber(em.time_since_last_encounter_started) or 0
		em.time_since_last_encounter_started = math.max(cur_t, 3.0)
		if type(em.count_remaining_encounter) == "function" then
			C.with_overrides(em, { count_remaining_encounter = function() return 0 end }, em.start_encounter, em, center)
		else
			em:start_encounter(center)
		end
		C._cap_selected_waves(em, 6)
		return true
	end

	C.sync_k19_force_wave = function(state)
		local period = 0
		if C.is_regular_mission(state) then
			local raw = math.floor(C.num("k19_force_wave", 0, 0, 120) + 0.5)
			if raw > 0 then
				period = C.clamp(raw, 30, 120)
			end
		end
		if period == C._k19_force_wave_period then
			return
		end
		C._k19_force_wave_period = period
		if period > 0 then
			if type(bus.every) == "function" then
				bus.every("k19_force_wave", period, C._fire_k19_force_wave, {
					host_only = true,
					warn = 3,
					warn_text = "增援将至",
					active_fn = function()
						return C.is_regular_mission() and C.num("k19_force_wave", 0, 0, 120) > 0
					end,
				})
			end
		else
			if type(bus.cancel) == "function" then
				bus.cancel("k19_force_wave")
			end
		end
	end

	-- ============================================================ K19 E124 越拖越难（仅 mission 图，按任务时间算 0～6 档，不改关卡难度值）
	C.k19_escalate_level = function(state)
		state = state or C.current_game_state()
		if not C.is_regular_mission(state) then
			return 0
		end
		local raw_min = math.floor(C.num("k19_escalate", 0, 0, 8) + 0.5)
		if raw_min <= 0 then
			return 0
		end
		local period_min = C.clamp(raw_min, 2, 8)
		local elapsed = (type(bus.mission_time) == "function") and (tonumber(bus.mission_time()) or 0) or 0
		if not C.is_finite(elapsed) or elapsed < 0 then
			elapsed = 0
		end
		local lv = math.floor(elapsed / (period_min * 60))
		return C.clamp(lv, 0, 6)
	end

	C.add_pacing_contrib("k19_escalate", function(state)
		local lv = C.k19_escalate_level(state)
		if lv <= 0 then
			return nil
		end
		local factor = math.pow(0.85, lv)
		return {
			patrol_interval = factor,
			patrol_max = 1.0,
			wave_interval = factor,
		}
	end)

	C.add_spawn_layer_contrib("k19_escalate_cap", function(layer, state)
		local lv = C.k19_escalate_level(state)
		if lv <= 0 then
			return
		end
		local cap_ceil = math.floor(C.num("k19_escalate_cap", 48, 20, 48) + 0.5)
		local base = math.max(16, tonumber(layer.cap) or 0)
		local escalated = math.min(cap_ceil, 48, base + lv * 4)
		if escalated > (layer.cap or 0) then
			layer.cap = escalated
		end
	end)

	bus.hud_add("k19_escalate", 255, function(state, now)
		local lv = C.k19_escalate_level(state)
		if lv <= 0 then
			return nil
		end
		local col
		if lv >= 5 then
			col = C._spawn_color(255, 255, 85, 75)
		elseif lv >= 3 then
			col = C._spawn_color(255, 255, 165, 70)
		else
			col = C._spawn_color(255, 255, 220, 95)
		end
		return {
			{ string.format("威胁等级 Lv.%d", lv), col },
		}
	end)

	-- ============================================================ K19 E135 报复关节奏（仅 genocide 图、房主，链式包 ObjectiveGenocideComponent.update_masters）
	-- 原版依据：objective_genocide_component.lua:5-6,143-144,173,331-345,400-421、unknown_a79edb928a191fd5.lua:6-8（线性公式永不出界）、
	-- network_object_settings.lua:1111-1122（current_wave 为 uint31 同步字段）、hellbox_strong.lua:77,472-479（仅训练关生效并标 _hb_strong）。
	C._strong_active_for = function(state)
		local hs = rawget(_G, "HellBoxStrong")
		if type(hs) ~= "table" or type(hs.cfg) ~= "table" or hs.cfg.off then
			return false
		end
		if type(state) == "table" and state.is_training == true and state.mission_seed == hs.cfg.seed then
			return true
		end
		return false
	end

	C._wrap_genocide_update = function(og_cls)
		if type(og_cls) ~= "table" or type(og_cls.update_masters) ~= "function" then
			return false
		end
		if rawget(og_cls, "_hb_ctl_spawn_genocide") then
			return true
		end
		local orig_um = og_cls.update_masters
		og_cls.update_masters = function(self, entities, dt, ...)
			local state = C.current_game_state()
			if type(state) ~= "table" or state.is_server ~= true or C.mission_type(state) ~= "genocide" or type(entities) ~= "table" then
				return orig_um(self, entities, dt, ...)
			end

			local gen_skip = math.floor(C.num("k19_gen_skip", 0, 0, 3) + 0.5)
			local gen_gap = C.num("k19_gen_gap", 5.0, 1.0, 5.0)
			local gen_wait = math.floor(C.num("k19_gen_wait", 15, 3, 15) + 0.5)
			local strong_on = C._strong_active_for(state)

			pcall(function()
				for _, inst in pairs(entities) do
					local st = type(inst) == "table" and inst.state or nil
					if type(st) == "table" and not C._k19_gen_seen[st] then
						C._k19_gen_seen[st] = true
						if type(st.initial_wait_time) == "number" and st.initial_wait_time > gen_wait then
							st.initial_wait_time = gen_wait
						end
						if gen_skip > 0 and st.current_wave == 0 and not st._hb_strong and not strong_on then
							st.current_wave = gen_skip
							st.dirty = true
						end
					end
				end
			end)

			local r = { pcall(orig_um, self, entities, dt, ...) }
			if not r[1] then
				error(r[2], 0)
			end

			if gen_gap < 5.0 - 1e-4 then
				pcall(function()
					for _, inst in pairs(entities) do
						local st = type(inst) == "table" and inst.state or nil
						if type(st) == "table" and type(st.check_wave_done_timer) == "number" and st.check_wave_done_timer > gen_gap then
							st.check_wave_done_timer = gen_gap
						end
					end
				end)
			end

			return unpack(r, 2, table.maxn(r))
		end
		og_cls._hb_ctl_spawn_genocide = true
		C.log("装上了：ObjectiveGenocideComponent.update_masters (k19_genocide)", "INFO")
		return true
	end

	-- ============================================================ 生命周期与幂等补装
	C.install_spawn_hooks = function()
		C._register_k19_enemy_layer()
		C._wrap_em_add_events(rawget(_G, "EncounterManager"))
		C._wrap_em_start_encounter(rawget(_G, "EncounterManager"))
		C._wrap_sm_onscreen(rawget(_G, "SpawnManager"))
		C._wrap_pm_onscreen(rawget(_G, "PatrolManager"))
		C._wrap_pm_add_initial_patrols(rawget(_G, "PatrolManager"))
		C._wrap_eu_check_alert(rawget(_G, "EnemyUtility"))
		C._wrap_genocide_update(rawget(_G, "ObjectiveGenocideComponent"))
	end

	C.reset_spawn = function(in_exit)
		C._k19_single_pick = nil
		C._k19_single_race = nil
		C._k19_single_hud_until = 0
		C._spawn_layer_acc = 0.5
		C._k19_patrol_pm = nil
		C._k19_patrol_set_by_us = false
		C._k19_patrol_woke_extract = false
		C._k19_force_wave_period = nil
		C._k19_gen_seen = setmetatable({}, { __mode = "k" })
		if type(bus.cancel) == "function" then
			pcall(bus.cancel, "k19_force_wave")
		end
		if in_exit then
			local sr = rawget(_G, "SpawnRulesMod")
			if type(sr) == "table" and type(sr.set_ctl) == "function" then
				pcall(sr.set_ctl, nil)
			end
		end
	end

	C.tick_spawn = function(state, dt)
		if not C._hooks_due or C._hooks_due("spawn", dt) then
			C.install_spawn_hooks()
		end
		if C._idle_skip and C._idle_skip("spawn") then return end
		pcall(C.step_k19_patrol_mode, state)
		pcall(C.sync_k19_force_wave, state)
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		C._spawn_layer_acc = (C._spawn_layer_acc or 0) + dtv
		if C._spawn_layer_acc >= 0.5 then
			C._spawn_layer_acc = C._spawn_layer_acc - 0.5
			if C._spawn_layer_acc >= 0.5 then C._spawn_layer_acc = 0 end
			pcall(C.sync_spawn_layer, state)
		end
	end

	bus.on_tick("controls_spawn", C.tick_spawn)
	bus.on_reset("controls_spawn", C.reset_spawn)
	end
end
