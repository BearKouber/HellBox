-- 离线校验：HellBox 批次 6 B/C 部分（spawn_rules 控件层 + 出怪底子 + custom_modifiers 节奏叠加/E136 驻军首领 + K16 刷怪数量 + K19 全量 12 项元素与组合预设）
-- 用法：luajit.exe tools/hellbox_spawn_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

local function approx(a, b, eps)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 1e-4)
end

-- ============================================================================
-- 1. 公共假环境（屏蔽真实 APPDATA；EncounterManager / PatrolManager / SpawnManager / ObjectiveGenocideComponent 延后定义以验证踩坑 #1 晚到补装）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 100.0
local CAN_GET_FN = function(kind, path) return true end

Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function(kind, path) return CAN_GET_FN(kind, path) end,
}
REAL_TIME_DT = 0.05

local LOGS = {}
function HellBoxLog(src, msg, lvl)
	LOGS[#LOGS + 1] = { src = src, msg = msg, lvl = lvl }
end

math.clamp = function(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end
math.lerp = function(a, b, t) return a + (b - a) * t end

table.clone = function(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do
		if type(v) == "table" then
			out[k] = table.clone(v)
		else
			out[k] = v
		end
	end
	return out
end

local vec3_mt
vec3_mt = {
	__add = function(a, b) return setmetatable({ x = (a.x or 0) + (b.x or 0), y = (a.y or 0) + (b.y or 0), z = (a.z or 0) + (b.z or 0) }, vec3_mt) end,
	__sub = function(a, b) return setmetatable({ x = (a.x or 0) - (b.x or 0), y = (a.y or 0) - (b.y or 0), z = (a.z or 0) - (b.z or 0) }, vec3_mt) end,
	__mul = function(a, b)
		if type(a) == "number" then a, b = b, a end
		return setmetatable({ x = (a.x or 0) * b, y = (a.y or 0) * b, z = (a.z or 0) * b }, vec3_mt)
	end,
}
Vector3 = setmetatable({
	zero = function() return setmetatable({ x = 0, y = 0, z = 0 }, vec3_mt) end,
	up = function() return setmetatable({ x = 0, y = 0, z = 1 }, vec3_mt) end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, {
	__call = function(_, x, y, z)
		return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec3_mt)
	end,
})

Vector3Aux = {
	box = function(dst, v)
		dst = dst or {}
		dst.x = v.x or 0
		dst.y = v.y or 0
		dst.z = v.z or 0
		return dst
	end,
	unbox = function(t)
		return Vector3(t.x or 0, t.y or 0, t.z or 0)
	end,
}

Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end
Quaternion = function(axis, angle) return { axis = axis, angle = angle } end

local PLAY_BLOCKED = false
HellBoxAlive = {
	_on = true,
	on = function() return HellBoxAlive._on end,
	off = function() return not HellBoxAlive._on end,
}
HellBoxRoomGate = {
	plain_guest = function() return false end,
	play_blocked = function() return PLAY_BLOCKED end,
}

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	world_position = function(u, node)
		if type(u) ~= "table" then return nil end
		return Vector3(u.x or 0, u.y or 0, u.z or 0)
	end,
}

EntityAux = {
	has_component = function(u, c) return type(u) == "table" and type(u._comps) == "table" and u._comps[c] == true end,
	state = function(u, c) return type(u) == "table" and type(u._states) == "table" and u._states[c] or nil end,
	state_master = function(u, c) return type(u) == "table" and type(u._mstates) == "table" and u._mstates[c] or nil end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
}

GameSettings = {
	MAX_NUM_ALLOWED_ENEMIES = 16,
}

-- 原版 DifficultySettings.mission_type_lookup（lua__settings__difficulty_settings.lua:147-154, 242-255）
DifficultySettings = {
	mission_type_lookup = {
		"mission",
		"boss",
		"genocide",
		"provinggrounds",
		"provinggrounds_genocide_map",
	},
	mission_type_seed_base = 20,
	get_mission_type = function(seed)
		local idx = (math.floor((seed % 100) / 20) % 5) + 1
		return DifficultySettings.mission_type_lookup[idx]
	end,
}

local registered_hud_fn = nil
WorldManager = { update = function(self, dt) end }
StateGame = { on_exit = function(self) end }
Hud = {
	register_plugin = function(self, fn)
		registered_hud_fn = fn
		return 1
	end,
	unregister_plugin = function(self, id) end,
}

local cur_state_name = "game"
local cur_state = nil
Boot = {
	state_machine = {
		get_current_state_name = function() return cur_state_name end,
		get_current_state = function() return cur_state end,
	},
}

-- 按 build.py 顺序加载模块（在 EncounterManager / PatrolManager / SpawnManager / EnemyUtility / ObjectiveGenocideComponent / LoadoutSettings 出现之前加载，验证晚到补装）
dofile("mod/src/spawn_rules.lua")
dofile("mod/src/enemy_params.lua")
dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")
dofile("mod/src/hellbox_controls.lua")
dofile("mod/src/hellbox_controls_enemy.lua")
dofile("mod/src/hellbox_controls_spawn.lua")

local SR = SpawnRulesMod
local EP = EnemyParamsMod
local B = HellBoxBus
local CM = CustomModifiersMod
local C = HellBoxControls

check(type(SR) == "table" and type(SR.set_ctl) == "function" and type(SR.active) == "function", "SpawnRulesMod.set_ctl and active exist")
check(type(C.mission_type) == "function" and type(C.team_center) == "function", "C.mission_type and C.team_center exist")
check(type(C.add_spawn_layer_contrib) == "function" and type(C.build_spawn_layer) == "function", "spawn layer contrib APIs exist")
check(type(C.add_pacing_contrib) == "function" and type(C.spawn_pacing_extra) == "function", "pacing contrib APIs exist")

-- ============================================================================
-- 2. 延后定义游戏类表（EncounterManager / PatrolManager / SpawnManager / ObjectiveGenocideComponent / CameraManager）
-- ============================================================================
local CAM_PUSH_CALLS = 0
CameraManager = {
	is_position_inside_frustum = function(self, p) return true end,
	get_closest_position_outside_frustum = function(self, p)
		CAM_PUSH_CALLS = CAM_PUSH_CALLS + 1
		return Vector3((p.x or 0) + 100, (p.y or 0) + 100, p.z or 0)
	end,
}

EnemyGroupSettings = {
	bug_warrior_x4 = {
		units = {
			{ unit_path = "characters/bug_warrior/bug_warrior", amount = 4 },
		},
	},
	bug_scout_x3 = {
		units = {
			{ unit_path = "characters/bug_scout/bug_scout", amount = 3 },
		},
	},
	bug_mixed_x5 = {
		units = {
			{ unit_path = "characters/bug_warrior/bug_warrior", amount = 3 },
			{ unit_path = "characters/bug_scout/bug_scout", amount = 2 },
		},
	},
	cyborg_scoutgroup_easy = {
		units = {
			{ unit_path = "characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher", amount = 1 },
			{ unit_path = "characters/cyborg_initiate/cyborg_initiate", amount = 3 },
		},
	},
	illuminate_observer_x2 = {
		units = {
			{ unit_path = "characters/illuminate_observer/illuminate_observer", amount = 2 },
		},
	},
}

GenocideGroupSettings = {
	gen_bugs_x6 = {
		units = {
			{ unit_path = "characters/bug_warrior/bug_warrior", amount = 6 },
		},
	},
	gen_bugs_x10 = {
		units = {
			{ unit_path = "characters/bug_warrior/bug_warrior", amount = 10 },
		},
	},
}

local SPAWN_GROUP_LOG = {}
local SPAWN_ENEMY_LOG = {}
local PATROL_SPAWN_LOG = {}
local QUEUE_SPAWN_LOG = {}
local ALARM_UPD_SNAPSHOT = {}
local GEN_UPD_SNAPSHOT = {}
local PM_UH_SEEN_POS = nil
local FIELD_ENEMIES = {}

LoadoutSettings = {
	_tables = {},
	get_upgraded_settings = function(self, name, lvl)
		return self._tables[name]
	end,
}

EncounterManager = {
	spawn_group = function(self, pos, group, wave_id, cost)
		SPAWN_GROUP_LOG[#SPAWN_GROUP_LOG + 1] = { pos = pos, group = group, wave_id = wave_id, cost = cost }
	end,
	spawn_enemy = function(self, path, pos)
		SPAWN_ENEMY_LOG[#SPAWN_ENEMY_LOG + 1] = { path = path, pos = pos }
	end,
	update = function(self, dt)
		ALARM_UPD_SNAPSHOT = {
			gmax = GameSettings.MAX_NUM_ALLOWED_ENEMIES,
			em_max = self.max_num_enemies,
		}
	end,
	count_remaining_encounter = function(self)
		local rem = 0
		if type(self.selected_waves) == "table" then
			for i = 1, #self.selected_waves do
				local w = self.selected_waves[i]
				if type(w) == "table" then
					rem = rem + (w.cost or 0)
				end
			end
		end
		local seen = {}
		for _, e in ipairs(self.enemies or {}) do
			if e.wave_id and e.wave_cost and not seen[e.wave_id] then
				seen[e.wave_id] = true
				rem = rem + e.wave_cost
			end
		end
		return rem
	end,
	build_encounter = function(self, rem)
		if self._budget_mode then
			local budget = (self.encounter_difficulty or 10) - (rem or 0)
			local out = {}
			local pool = self._budget_pool or {}
			local min_c = self.min_cost or 2
			local idx = 1
			while budget >= min_c and #pool > 0 and #out < 10 do
				local w = pool[((idx - 1) % #pool) + 1]
				idx = idx + 1
				if (w.cost or 1) <= budget then
					budget = budget - (w.cost or 1)
					out[#out + 1] = w
				else
					break
				end
			end
			return out
		end
		return self._next_built or {}
	end,
	-- 忠实模拟原版 encounter_manager.lua:319-385
	start_encounter = function(self, pos)
		if self._force_start_err then
			error("simulated start_encounter error", 0)
		end
		if self.disabled then
			return
		end
		if (self.time_since_last_encounter_started or 0) < 3 or self.encounters_disabled then
			return
		end
		self.time_since_last_encounter_started = 0
		self._start_calls = (self._start_calls or 0) + 1
		pos = pos or Vector3.zero()
		if self.selected_waves or #(self.enemies or {}) > 0 then
			local rem = self:count_remaining_encounter()
			local more = self:build_encounter(rem)
			if not self.selected_waves then
				self.selected_waves = {}
			end
			for i = 1, #more do
				self.selected_waves[#self.selected_waves + 1] = more[i]
			end
			self.encounter_position = Vector3Aux.box(self.encounter_position or {}, pos)
			return
		else
			local waves = self:build_encounter(0)
			if #waves > 0 then
				self.selected_waves = waves
				self.encounter_position = Vector3Aux.box(self.encounter_position or {}, pos)
				self.wave_duration = 0
			end
		end
	end,
	-- 忠实模拟原版 encounter_manager.lua:395-424（含按引用累加 var_11_1 = arg_11_2）
	add_events = function(self, wave, pos)
		if self._force_add_events_err then
			error("simulated add_events error", 0)
		end
		self.next_wave_id = (self.next_wave_id or 0) + 1
		local wid = self.next_wave_id
		for _, ev in ipairs(wave.events or {}) do
			local p = pos
			local a = math.random(0, math.floor(math.pi * 2))
			p.x = p.x + (ev.distance or 0) * math.cos(a)
			p.y = p.y + (ev.distance or 0) * math.sin(a)
			self.active_events[#self.active_events + 1] = {
				duration = 0,
				spawn_pos = Vector3Aux.box({}, p),
				delay = ev.delay or 0,
				groups = table.clone(ev.groups or {}),
				wave_id = wid,
				wave_cost = wave.cost or 1,
			}
		end
	end,
}

PatrolManager = {
	add_patrol = function(self, pos, dir, rad, grp)
		if self.disabled or #(self.patrols or {}) >= (self.max_num_patrols or 6) or self.patrols_disabled then
			return
		end
		self.patrols = self.patrols or {}
		self.patrols[#self.patrols + 1] = { position = Vector3Aux.box({}, pos or Vector3.zero()) }
	end,
	add_initial_patrols = function(self)
		self._init_patrol_calls = (self._init_patrol_calls or 0) + 1
		local objs = self.mission_manager and self.mission_manager:get_objectives() or {}
		local n = #objs
		if n <= 0 then
			return
		end
		for i = 1, (self.max_num_patrols or 3) do
			local o = objs[(i % n) + 1]
			local p = o and o.position and o.position[1] and Vector3Aux.unbox(o.position[1]) or Vector3.zero()
			self:add_patrol(p, nil, 20)
		end
	end,
	spawn_patrol = function(self, patrol)
		local g = EnemyGroupSettings[patrol.patrol_settings.group_info]
		PATROL_SPAWN_LOG[#PATROL_SPAWN_LOG + 1] = {
			group = table.clone(g),
			max_patrol_units = self.max_num_patrol_units,
			gmax = GameSettings.MAX_NUM_ALLOWED_ENEMIES,
		}
		return true
	end,
	-- 模拟 patrol_manager.lua:277-278 推到屏幕外
	update_host = function(self, dt)
		if self._force_pm_err then
			error("simulated patrol update error", 0)
		end
		local want = Vector3(10, 20, 0)
		PM_UH_SEEN_POS = CameraManager:get_closest_position_outside_frustum(want)
	end,
}

-- 忠实模拟原版 EnemyUtility.check_alert（enemy_utility.lua:238-271）并先叠一层模拟 better_gear 烟雾隐身包装，检验双向链式兼容
EnemyUtility = {
	check_alert = function(enemy_state, patrol_range, use_raycast)
		local tgt = enemy_state.closest_target_unit
		if not Unit.alive(tgt) then
			return false
		end
		local p1 = Vector3Aux.unbox(enemy_state.position)
		local p2 = Unit.world_position(tgt, 0)
		local dist = Vector3.distance(p1, p2)
		local hs = EntityAux.state(tgt, "health")
		if hs and hs.is_dodging then
			patrol_range = patrol_range * 0.5
		end
		if dist < patrol_range then
			if enemy_state.can_see_closest_target and CameraManager:is_position_inside_frustum(p1) then
				return true
			end
		end
		return false
	end,
}
do
	local orig_eu_ca = EnemyUtility.check_alert
	EnemyUtility.check_alert = function(enemy_state, patrol_range, use_raycast, ...)
		if type(enemy_state) == "table" and type(enemy_state.closest_target_unit) == "table"
			and enemy_state.closest_target_unit._stealthed == true then
			enemy_state.can_see_closest_target = false
			return false
		end
		return orig_eu_ca(enemy_state, patrol_range, use_raycast, ...)
	end
	EnemyUtility._hb_bg_smoke_alert = true
end

SpawnManager = {
	queue_spawn = function(self, unit_path, pos, rot, cb, ...)
		QUEUE_SPAWN_LOG[#QUEUE_SPAWN_LOG + 1] = { path = unit_path, pos = pos, cb = cb }
	end,
	queue_group_spawn = function(self, pos, group, cb, param, setup_info)
		local g = {
			position = Vector3Aux.box({}, pos),
			force_outside_screen = (type(setup_info) == "table" and setup_info.spawn_event == "patrol") or false,
			members = {},
		}
		self:get_spawn_points(Vector3Aux.unbox(g.position), 1.25, g)
		return g
	end,
	-- 模拟原版 spawn_manager.lua:398-404
	get_spawn_points = function(self, center, step, group)
		if self._force_gsp_err then
			error("simulated gsp error", 0)
		end
		local p = Vector3(center.x or 0, center.y or 0, 0)
		if group.force_outside_screen then
			if CameraManager:is_position_inside_frustum(p, 0, 0, 0, 0) then
				p = CameraManager:get_closest_position_outside_frustum(p, 0)
			end
		end
		group.queued_raycasts = { { arg_a = { x = p.x, y = p.y, z = 100 } } }
		return group.queued_raycasts
	end,
}

ObjectiveGenocideComponent = {
	update_masters = function(self, list, dt)
		if self._force_gen_err then
			error("simulated genocide update error", 0)
		end
		GEN_UPD_SNAPSHOT = {
			gmax = GameSettings.MAX_NUM_ALLOWED_ENEMIES,
		}
		if self._simulate_genocide and type(list) == "table" then
			for _, inst in pairs(list) do
				local st = type(inst) == "table" and inst.state or nil
				if type(st) == "table" then
					if (st.initial_wait_time or 0) > 0 then
						st.initial_wait_time = st.initial_wait_time - (dt or 0)
					else
						st.check_wave_done_timer = (st.check_wave_done_timer or 0) - (dt or 0)
						if st.check_wave_done_timer <= 0 then
							st.check_wave_done_timer = 5.0
							if st._spawn_next_wave then
								st.current_wave = (st.current_wave or 0) + 1
								st.dirty = true
							end
						end
					end
				end
			end
		end
	end,
}

local function mk_avatar(x, y, z, dead)
	local u = {
		_alive = true,
		x = x, y = y, z = z or 0,
		_comps = { character = true, health = true },
		_states = { health = { hitpoints = dead and 0 or 100, max_hitpoints = 100, is_dead = dead == true, is_downed = false } },
		_mstates = { health = { hitpoints = dead and 0 or 100, hitpoints_real = dead and 0 or 100, max_hitpoints = 100, is_dead = dead == true, is_downed = false } },
	}
	return u
end

local p1 = mk_avatar(10, 20, 0, false)
local p2 = mk_avatar(30, 40, 0, false)
local p3_dead = mk_avatar(999, 999, 0, true)

local em_inst = setmetatable({
	mission_enemy = "bugs",
	mission_difficulty = 12,
	encounter_difficulty = 10,
	min_cost = 2,
	max_num_enemies = 12,
	wave_spawn_interval = 1.0,
	remove_enemies_far_away_radius = 40,
	time_since_last_encounter_started = 10.0,
	enemies = {},
	waves_easy = {},
	waves_medium = {},
	waves_hard = {},
	selected_waves = {},
	wave_sizes = {},
	active_events = {},
	next_wave_id = 0,
}, { __index = EncounterManager })

local mm_inst = {
	is_extracting = false,
	get_is_extracting = function(self) return self.is_extracting end,
	objectives = {
		{ name = "mission_objective_capture", state = "pending", position = { { x = 25, y = 30, z = 0 } } },
	},
	get_objectives = function(self) return self.objectives end,
}

local pm_inst = setmetatable({
	mission_enemy = "bugs",
	mission_difficulty = 12,
	patrol_spawn_interval = 10.0,
	max_num_patrols = 6,
	max_num_patrol_units = 9,
	applicable_patrol_groups = {},
	patrols = {},
	patrols_disabled = false,
	disabled = false,
	mission_manager = mm_inst,
}, { __index = PatrolManager })

cur_state = {
	is_server = true,
	is_training = false,
	mission_seed = 10012,
	generated_level = { seed = 10012, enemy = "bugs", mission_type_name = "mission" }, -- 12 -> idx=1 "mission"
	encounter_manager = em_inst,
	patrol_manager = pm_inst,
	mission_manager = mm_inst,
	spawn_manager = SpawnManager,
	hud = Hud,
	players = {
		{ player_go = { exists = function() return true end, owned = function() return true end, get = function(_, k) return k == "avatar_unit" and p1 or nil end } },
		{ player_go = { exists = function() return true end, owned = function() return true end, get = function(_, k) return k == "avatar_unit" and p2 or nil end } },
		{ player_go = { exists = function() return true end, owned = function() return true end, get = function(_, k) return k == "avatar_unit" and p3_dead or nil end } },
	},
	entity_manager = {
		all_slaves_iterator = function(self, comp)
			if comp == "enemy" then
				return pairs(FIELD_ENEMIES)
			end
			return function() return nil end
		end,
		get_slave_entities = function(self, comp)
			if comp == "enemy" then
				return FIELD_ENEMIES
			end
			return {}
		end,
	},
}

-- 触发 spawn_rules 与 hellbox_controls_spawn 晚到补装（踩坑 #1）
WorldManager:update(0.05)
B.tick(0.05)

check(EncounterManager._spawn_rules_hooked == true and PatrolManager._spawn_rules_hooked == true, "spawn_rules late-hooks EncounterManager & PatrolManager")
check(SpawnManager._spawn_rules_pts_hooked == true and ObjectiveGenocideComponent._spawn_rules_hooked == true, "spawn_rules late-hooks SpawnManager & ObjectiveGenocideComponent")
check(EncounterManager._hb_ctl_spawn_em_add_events == true, "late-hooked EncounterManager.add_events")
check(EncounterManager._hb_ctl_spawn_em_start == true, "late-hooked EncounterManager.start_encounter")
check(SpawnManager._hb_ctl_spawn_sm_gsp == true, "late-hooked SpawnManager.get_spawn_points")
check(PatrolManager._hb_ctl_spawn_pm_uh == true, "late-hooked PatrolManager.update_host")
check(PatrolManager._hb_ctl_spawn_pm_aip == true, "late-hooked PatrolManager.add_initial_patrols")
check(EnemyUtility._hb_ctl_spawn_eu_check_alert == true, "late-hooked EnemyUtility.check_alert")
check(ObjectiveGenocideComponent._hb_ctl_spawn_genocide == true, "late-hooked ObjectiveGenocideComponent.update_masters")

local logged_hooks = 0
for _, e in ipairs(LOGS) do
	if tostring(e.msg):find("装上了：", 1, true) then
		logged_hooks = logged_hooks + 1
	end
end
check(logged_hooks >= 7, "logged '装上了：' for all 7 spawn hooks (got " .. tostring(logged_hooks) .. ")")

-- 辅助函数：统计 group 总只数
local function group_total(g)
	local n = 0
	for _, u in ipairs(type(g) == "table" and g.units or {}) do
		n = n + (u.amount or 0)
	end
	return n
end

-- 辅助函数：从 SpawnRulesMod 信箱状态区解出文本（直接驱动 SR.wrapped，避免触发外层 HellBoxBus.tick 覆盖手动 set_ctl）
local function read_sr_status()
	SR.wrapped(WorldManager, 1.1) -- 触发 REFRESH publish
	local t = SR.t
	local OUT0 = 9 + 4096
	local len = t[OUT0 + 1] or 0
	local chars = {}
	for i = 1, len do
		chars[i] = string.char(t[OUT0 + 1 + i])
	end
	return table.concat(chars)
end

-- ============================================================================
-- 3. 测试 spawn_rules 控件层（3.2 节全部要求）
-- ============================================================================
do
	-- 3.1 空层时 active() 返回 G.cfg 本身
	SR.apply("reset")
	SR.set_ctl(nil)
	check(SR.active() == SR.cfg, "empty ctl layer returns G.cfg itself")

	-- 3.2 重复传入空层 / 相同层不加版本号；变更才加 ctl_ver 和 cfg_ver
	local cv0, lv0 = SR.cfg_ver or 0, SR.ctl_ver or 0
	local ch0 = SR.set_ctl({ mult = 1.0, cap = 16, pool = {} })
	check(ch0 == false and (SR.cfg_ver or 0) == cv0 and (SR.ctl_ver or 0) == lv0, "redundant empty set_ctl does not bump versions")

	local ch1 = SR.set_ctl({ mult = 2.0, cap = 0 })
	check(ch1 == true and SR.cfg_ver == cv0 + 1 and SR.ctl_ver == lv0 + 1, "changing ctl layer bumps cfg_ver and ctl_ver by 1")
	local cv1, lv1 = SR.cfg_ver, SR.ctl_ver
	local ch2 = SR.set_ctl({ mult = 2.0, cap = 0 })
	check(ch2 == false and SR.cfg_ver == cv1 and SR.ctl_ver == lv1, "identical ctl layer does not bump versions")

	-- 3.3 数据页 vanilla + mult 2 -> a/p/g 全合成 mult 2（v 载具放兵不乘）
	local mcfg = SR.active()
	check(mcfg ~= SR.cfg, "non-empty ctl layer returns merged copy, G.cfg untouched")
	check(SR.cfg.a == "vanilla" and SR.cfg.p == "vanilla" and SR.cfg.g == "vanilla", "G.cfg stays vanilla")
	check(mcfg.a == "mult" and approx(mcfg.mult, 2.0), "vanilla + layer mult 2 -> a=mult 2")
	check(mcfg.p == "mult" and approx(mcfg.multp, 2.0), "vanilla + layer mult 2 -> p=mult 2")
	check(mcfg.g == "mult" and approx(mcfg.multg, 2.0), "vanilla + layer mult 2 -> g=mult 2")
	check(mcfg.v == "vanilla", "vehicle spawn v is untouched by layer mult")

	-- 实测警报/巡逻/报复关实际刷怪数 ×2，载具 spawn_enemy 不受影响
	SPAWN_GROUP_LOG = {}
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), EnemyGroupSettings.bug_warrior_x4, 1, 1)
	check(#SPAWN_GROUP_LOG == 1 and group_total(SPAWN_GROUP_LOG[1].group) == 8, "alarm vanilla + layer mult 2 spawns 4*2=8")
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), GenocideGroupSettings.gen_bugs_x6, nil, nil)
	check(#SPAWN_GROUP_LOG == 2 and group_total(SPAWN_GROUP_LOG[2].group) == 12, "genocide vanilla + layer mult 2 spawns 6*2=12")
	PATROL_SPAWN_LOG = {}
	PatrolManager.spawn_patrol(pm_inst, { patrol_settings = { group_info = "bug_scout_x3" } })
	check(#PATROL_SPAWN_LOG == 1 and group_total(PATROL_SPAWN_LOG[1].group) == 6, "patrol vanilla + layer mult 2 spawns 3*2=6")
	SPAWN_ENEMY_LOG = {}
	EncounterManager.spawn_enemy(em_inst, "characters/cyborg_initiate/cyborg_initiate_elite", Vector3(0, 0, 0))
	check(#SPAWN_ENEMY_LOG == 1 and SPAWN_ENEMY_LOG[1].path == "characters/cyborg_initiate/cyborg_initiate_elite", "spawn_enemy unaffected by ctl mult")

	-- 3.4 数据页 mult 3 + 层 2 -> 6（且超 20 钳 20）
	SR.apply("a=mult;p=mult;g=mult;mult=3;multp=3;multg=3")
	local m32 = SR.active()
	check(m32.a == "mult" and approx(m32.mult, 6.0) and approx(m32.multp, 6.0) and approx(m32.multg, 6.0), "data mult 3 + layer mult 2 = 6")
	SR.apply("a=mult;mult=15")
	check(approx(SR.active().mult, 20.0), "mult clamped to 20")

	-- 3.5 数据页 only + 层 2 -> 警报/巡逻/报复总只数 ×2
	SR.apply("reset")
	SR.apply("a=only;p=only;g=only;ua=bug_tank/bug_tank*1;up=bug_scout/bug_scout*1;ug=bug_impaler/bug_impaler*1")
	SR.set_ctl({ mult = 2.0 })
	SPAWN_GROUP_LOG = {}
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), EnemyGroupSettings.bug_warrior_x4, 1, 1)
	check(group_total(SPAWN_GROUP_LOG[1].group) == 8 and SPAWN_GROUP_LOG[1].group.units[1].unit_path == "characters/bug_tank/bug_tank", "data only + layer mult 2 scales alarm total to 8")
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), GenocideGroupSettings.gen_bugs_x6, nil, nil)
	check(group_total(SPAWN_GROUP_LOG[2].group) == 12 and SPAWN_GROUP_LOG[2].group.units[1].unit_path == "characters/bug_impaler/bug_impaler", "data only + layer mult 2 scales genocide total to 12")
	PATROL_SPAWN_LOG = {}
	PatrolManager.spawn_patrol(pm_inst, { patrol_settings = { group_info = "bug_scout_x3" } })
	check(group_total(PATROL_SPAWN_LOG[1].group) == 6 and PATROL_SPAWN_LOG[1].group.units[1].unit_path == "characters/bug_scout/bug_scout", "data only + layer mult 2 scales patrol total to 6")

	-- 3.6 数据页 none + 层 2 -> 不变（仍阻拦）
	SR.apply("reset")
	SR.apply("a=none;p=none;g=none")
	SR.set_ctl({ mult = 2.0 })
	local m_none = SR.active()
	check(m_none.a == "none" and m_none.p == "none" and m_none.g == "none", "data none stays none under layer mult")
	SPAWN_GROUP_LOG = {}
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), EnemyGroupSettings.bug_warrior_x4, 1, 1)
	check(#SPAWN_GROUP_LOG == 0, "alarm none still blocks spawning")

	-- 3.7 数据页 vanilla + amap/pmap + 层 mult 2 -> make_group 后再 scale_group ×2
	SR.apply("reset")
	SR.apply("amap=bug_warrior_x4=bug_tank/bug_tank*2;pmap=bug_scout_x3=bug_stalker/bug_stalker*2")
	SR.set_ctl({ mult = 2.0 })
	SPAWN_GROUP_LOG = {}
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), EnemyGroupSettings.bug_warrior_x4, 1, 1)
	check(#SPAWN_GROUP_LOG == 1 and SPAWN_GROUP_LOG[1].group.units[1].unit_path == "characters/bug_tank/bug_tank" and group_total(SPAWN_GROUP_LOG[1].group) == 4, "data amap + layer mult 2 scales mapped group 2->4")
	PATROL_SPAWN_LOG = {}
	PatrolManager.spawn_patrol(pm_inst, { patrol_settings = { group_info = "bug_scout_x3" } })
	check(#PATROL_SPAWN_LOG == 1 and PATROL_SPAWN_LOG[1].group.units[1].unit_path == "characters/bug_stalker/bug_stalker" and group_total(PATROL_SPAWN_LOG[1].group) == 4, "data pmap + layer mult 2 scales mapped patrol 2->4")

	-- 3.8 上限 cap：数据页 32 + 层 24 -> 32；数据页 0(16) + 层 40 -> 40；数据页破限(-1) + 层 40 -> -1；层超 48 钳 48
	SR.apply("reset")
	SR.apply("cap=32")
	SR.set_ctl({ cap = 24 })
	check(SR.active().cap == 32, "data cap 32 + layer cap 24 -> 32")

	SR.apply("reset")
	SR.set_ctl({ cap = 40 })
	check(SR.active().cap == 40, "data cap 0 + layer cap 40 -> 40")
	EncounterManager.update(em_inst, 0.05)
	check(GameSettings.MAX_NUM_ALLOWED_ENEMIES == 40, "set_global raises MAX_NUM_ALLOWED_ENEMIES to 40")
	check(ALARM_UPD_SNAPSHOT.gmax == 40 and ALARM_UPD_SNAPSHOT.em_max == 40, "alarm_window raises gmax and em.max_num_enemies to 40")
	check(em_inst.max_num_enemies == 12, "alarm_window restores em.max_num_enemies back to 12")

	-- 报复关 hook_genocide 与 split_queue 走合成 cfg（不再绕过直读 G.cfg）
	local g_st = {
		current_wave = 1,
		queued_wave_groups = {
			{ name = "big_pkg", events = { { groups = { { group = "gen_bugs_x10", delay = 0 } } } } },
		},
	}
	ObjectiveGenocideComponent.update_masters({}, { u1 = { state = g_st } }, 0.05)
	check(GEN_UPD_SNAPSHOT.gmax == 40 and SR.gcapnow == 40, "hook_genocide uses merged active() cap=40 instead of raw G.cfg")
	-- 验证 split_queue 读合成 multg：cap=16(层关 cap，只开 mult=2)，gen_bugs_x10 * 2 = 20 > 16 -> 应拆包！
	SR.set_ctl({ mult = 2.0, cap = 0 })
	local g_st2 = {
		current_wave = 1,
		queued_wave_groups = {
			{ name = "big_pkg2", events = { { groups = { { group = "gen_bugs_x10", delay = 0 } } } } },
		},
	}
	ObjectiveGenocideComponent.update_masters({}, { u1 = { state = g_st2 } }, 0.05)
	check(#g_st2.queued_wave_groups > 1, "split_queue reads merged ctl multg=2 and splits 10*2>16 package (got " .. tostring(#g_st2.queued_wave_groups) .. " pieces)")

	SR.apply("cap=-1")
	SR.set_ctl({ cap = 40 })
	check(SR.active().cap == -1, "data cap -1 (break limit) takes precedence over layer cap 40")
	SR.apply("reset")
	SR.set_ctl({ cap = 80 })
	check(SR.active().cap == 48, "layer cap clamped to engine safety guard 48")

	-- 3.9 兵种池优先级：换 vanilla/mult 且无 amap/pmap；数据页 only / none / map 优先不管
	local tank_pool = { { path = "characters/bug_tank/bug_tank", n = 1 } }
	local scout_pool = { { path = "characters/bug_scout/bug_scout", n = 1 }, { path = "characters/bug_stalker/bug_stalker", n = 2 } }
	SR.apply("reset")
	SR.set_ctl({ pool = { a = tank_pool, p = scout_pool } })
	local mp1 = SR.active()
	check(mp1.a == "only" and mp1.ua[1].path == "characters/bug_tank/bug_tank", "pool.a overrides vanilla a")
	check(mp1.p == "only" and mp1.up[1].path == "characters/bug_scout/bug_scout", "pool.p overrides vanilla p")

	-- 数据页 mult + pool -> 转 only 且保留数据页 mult 底倍 × 层 mult
	SR.apply("a=mult;mult=2")
	SR.set_ctl({ mult = 1.5, pool = { a = tank_pool } })
	local mp_mult = SR.active()
	check(mp_mult.a == "only" and approx(mp_mult.only_mult_a, 3.0), "data mult 2 + pool + layer mult 1.5 -> only with only_mult_a=3.0")

	-- 数据页 only 时兵种池不管
	SR.apply("reset")
	SR.apply("a=only;ua=bug_impaler/bug_impaler*1")
	SR.set_ctl({ pool = { a = tank_pool } })
	check(SR.active().ua[1].path == "characters/bug_impaler/bug_impaler", "data only takes precedence over ctl pool")

	-- 数据页 amap 时兵种池不管
	SR.apply("reset")
	SR.apply("amap=bug_warrior_x4=bug_impaler/bug_impaler*1")
	SR.set_ctl({ pool = { a = tank_pool } })
	check(SR.active().a == "vanilla", "data amap takes precedence over ctl pool")

	-- 3.10 apply_command("reset") 不清控件层；build_status 含 ctl 行且保留数据页 cfg
	SR.apply("reset")
	check(SR.ctl ~= nil and SR.active().a == "only" and SR.active().ua[1].path == "characters/bug_tank/bug_tank", "data reset preserves ctl layer")
	local st_txt = read_sr_status()
	check(st_txt:find("a=vanilla;p=vanilla;g=vanilla;v=vanilla", 1, true) ~= nil, "build_status still reports data G.cfg")
	check(st_txt:find("ctl=mult:1;cap:0;pa:1;pp:0", 1, true) ~= nil, "build_status appends ctl=mult:x;cap:n;pa:k;pp:k")

	-- 3.11 客机 active() 返回 nil 且放回 MAX_NUM_ALLOWED_ENEMIES
	SR.set_ctl({ cap = 40 })
	check(GameSettings.MAX_NUM_ALLOWED_ENEMIES == 40, "host cap raised to 40")
	cur_state.is_server = false
	check(SR.active() == nil, "client active() returns nil")
	WorldManager:update(0.05)
	check(GameSettings.MAX_NUM_ALLOWED_ENEMIES == 16, "client restores MAX_NUM_ALLOWED_ENEMIES to 16")
	cur_state.is_server = true

	-- 清层恢复
	SR.set_ctl(nil)
	check(SR.active() == SR.cfg and GameSettings.MAX_NUM_ALLOWED_ENEMIES == 16, "clearing ctl layer returns G.cfg and restores cap=16")
end

-- ============================================================================
-- 4. 测试 1.3 任务类型 / 队伍中心 / 1.5 出怪节奏组合 + custom_modifiers 叠加
-- ============================================================================
do
	-- 4.1 C.mission_type 覆盖原版全部 5 种类型 + 训练场 + 飞船
	local mt_cases = {
		{ seed = 10012, expect = "mission" },
		{ seed = 10032, expect = "boss" },
		{ seed = 10052, expect = "genocide" },
		{ seed = 10072, expect = "provinggrounds" },
		{ seed = 10092, expect = "provinggrounds_genocide_map" },
	}
	for _, tc in ipairs(mt_cases) do
		cur_state.generated_level.seed = tc.seed
		check(C.mission_type(cur_state) == tc.expect, "mission_type seed=" .. tc.seed .. " -> " .. tc.expect)
	end
	cur_state.generated_level.seed = 10012
	cur_state.is_training = true
	check(C.mission_type(cur_state) == nil, "training returns mission_type nil")
	cur_state.is_training = false
	local saved_gl = cur_state.generated_level
	cur_state.generated_level = nil
	check(C.mission_type(cur_state) == nil, "ship / no generated_level returns mission_type nil")
	cur_state.generated_level = saved_gl

	-- 4.2 C.team_center 平均活着的潜兵位置（排除 p3_dead）
	local tc = C.team_center(cur_state)
	check(tc ~= nil and approx(tc.x, 20.0) and approx(tc.y, 30.0), "team_center averages alive avatars only (20, 30)")

	-- 4.3 1.5 出怪节奏组合 + 1.6.1 custom_modifiers 叠加（515~517 × extra，不累乘，放回原值）
	CM.reset_session(false)
	pm_inst.patrol_spawn_interval = 10.0
	pm_inst.max_num_patrols = 6
	em_inst.wave_spawn_interval = 2.0
	CM.apply_mods("patrol_freq=0.5;patrol_max=2.0;wave_speed=0.5")
	C.add_pacing_contrib("test_p1", function(st)
		return { patrol_interval = 0.8, patrol_max = 1.5, wave_interval = 0.8 }
	end)
	C.add_pacing_contrib("test_p2_err", function(st) error("boom") end) -- 抛错隔离

	for _ = 1, 50 do
		CM.tick(0.05)
	end
	check(approx(pm_inst.patrol_spawn_interval, 10.0 * 0.5 * 0.8), "pacing stacks patrol_freq 0.5 * extra 0.8 without compounding over 50 ticks")
	check(pm_inst.max_num_patrols == math.floor(6 * 2.0 * 1.5 + 0.5), "pacing stacks patrol_max 2.0 * extra 1.5 = 18")
	check(approx(em_inst.wave_spawn_interval, 2.0 * 0.5 * 0.8), "pacing stacks wave_speed 0.5 * extra 0.8 = 0.8")

	-- 老字段回 1 但 extra 仍非 1 -> sync_defaults_now 不还原；extra 也回 1 后立刻还原原值
	CM.apply_mods("patrol_freq=1.0;patrol_max=1.0;wave_speed=1.0;k19_cap=20")
	CM.tick(0.05)
	check(approx(pm_inst.patrol_spawn_interval, 10.0 * 0.8), "extra alone still scales patrol_spawn_interval when legacy fields default")
	C.add_pacing_contrib("test_p1", nil)
	C.add_pacing_contrib("test_p2_err", nil)
	CM.apply_mods("reset")
	check(approx(pm_inst.patrol_spawn_interval, 10.0) and pm_inst.max_num_patrols == 6 and approx(em_inst.wave_spawn_interval, 2.0), "restore_managers restores exact original pacing values when all default")
end

-- ============================================================================
-- 5. 测试 K16 刷怪数量 + K19 同屏上限 + E127 兵种池（含逐条核对原版 unit_paths）
-- ============================================================================
do
	-- 5.1 读取原版 lua__generated__unit_paths.lua，验证全部 E127 路径 100% 存在且不含违禁路径
	local up_file = io.open("P:/Claude/Helldivers/mod/lua_src/lua__generated__unit_paths.lua", "r")
	check(up_file ~= nil, "can open vanilla lua__generated__unit_paths.lua")
	local valid_paths = {}
	if up_file then
		local txt = up_file:read("*a")
		up_file:close()
		for p in txt:gmatch('"([^"]+)"') do
			valid_paths[p] = true
		end
	end
	local forbidden_pat = { "boss", "tentacle", "_bomb", "cyborg_soldier_grenade$", "machinegun", "obelisk_shield", "summon/", "poison_booger" }
	local function check_pool_path(p, ctx_tag)
		check(valid_paths[p] == true, ctx_tag .. " path exists in vanilla unit_paths: " .. tostring(p))
		for _, bad in ipairs(forbidden_pat) do
			local matched = (bad:sub(-1) == "$") and (tostring(p):sub(-(#bad - 1)) == bad:sub(1, -2)) or (tostring(p):find(bad, 1, true) ~= nil)
			check(not matched, ctx_tag .. " path excludes forbidden '" .. bad .. "': " .. tostring(p))
		end
	end
	for race, sp in pairs(C.K19_POOL_SCOUT) do
		check_pool_path(sp, "SCOUT[" .. race .. "]")
	end
	for race, modes in pairs(C.K19_POOL_PRESETS) do
		for mode, list in pairs(modes) do
			check(#list >= 3, "PRESET[" .. race .. "." .. mode .. "] has >=3 entries")
			for _, it in ipairs(list) do
				check_pool_path(it.path, "PRESET[" .. race .. "." .. mode .. "]")
			end
		end
	end
	for race, wl in pairs(C.K19_SINGLE_WHITELIST) do
		check(#wl >= 10, "SINGLE_WHITELIST[" .. race .. "] has >=10 entries")
		for _, p in ipairs(wl) do
			check_pool_path(p, "SINGLE[" .. race .. "]")
			check(type(C.K19_ENEMY_ZH[p]) == "string" and C.K19_ENEMY_ZH[p] ~= "", "SINGLE has Chinese name for " .. p)
		end
	end

	-- 5.2 K16 k16_spawn_mult + K19 k19_cap
	SR.apply("reset")
	CM.apply_mods("k16_spawn_mult=2.0;k19_cap=40")
	C.sync_spawn_layer(cur_state)
	check(approx(SR.ctl.mult, 2.0) and SR.ctl.cap == 40 and GameSettings.MAX_NUM_ALLOWED_ENEMIES == 40, "K16 mult=2.0 + K19 cap=40 synced into SpawnRulesMod")

	-- 5.3 E127 heavy + scope=alarm vs scope=all（all 时 pool.p 第一项必为本族侦察兵权重 1）
	for _, rcase in ipairs({
		{ race = "bugs", scout = "characters/bug_scout/bug_scout", pgroup = "bug_scout_x3" },
		{ race = "cyborgs", scout = "characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher", pgroup = "cyborg_scoutgroup_easy" },
		{ race = "illuminates", scout = "characters/illuminate_observer/illuminate_observer", pgroup = "illuminate_observer_x2" },
	}) do
		em_inst.mission_enemy = rcase.race
		cur_state.generated_level.enemy = rcase.race
		CM.apply_mods("k19_pool=heavy;k19_pool_scope=alarm")
		C.sync_spawn_layer(cur_state)
		check(SR.ctl.pool_a ~= nil and SR.ctl.pool_p == nil, "E127 " .. rcase.race .. " scope=alarm sets pool.a only")

		CM.apply_mods("k19_pool=heavy;k19_pool_scope=all")
		C.sync_spawn_layer(cur_state)
		check(SR.ctl.pool_p ~= nil and SR.ctl.pool_p[1].path == rcase.scout and SR.ctl.pool_p[1].n == 1,
			"E127 " .. rcase.race .. " scope=all puts faction scout first with n=1")

		-- 实测巡逻经 spawn_rules spread 后第一项必含本族侦察兵
		PATROL_SPAWN_LOG = {}
		PatrolManager.spawn_patrol(pm_inst, { patrol_settings = { group_info = rcase.pgroup } })
		local has_scout = false
		for _, u in ipairs(PATROL_SPAWN_LOG[1].group.units) do
			if u.unit_path == rcase.scout and u.amount >= 1 then has_scout = true end
		end
		check(has_scout, "E127 " .. rcase.race .. " spawned patrol guaranteed to contain alarm-capable scout")
	end

	-- 5.4 can_get 全过滤为空时退回原版
	em_inst.mission_enemy = "bugs"
	cur_state.generated_level.enemy = "bugs"
	CAN_GET_FN = function() return false end
	CM.apply_mods("reset")
	CM.apply_mods("k19_pool=fodder;k19_pool_scope=all")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil, "E127 falls back to vanilla when can_get filters out all paths")
	CAN_GET_FN = function() return true end

	-- 5.5 E127 single：整局锁定不变、跨局重抽、抽中大家伙 mult×0.5、房主 HUD 10s 内显示且超时消失、客机不显示
	SIM_TIME = 200.0
	B.reset_session(false)
	CM.apply_mods("k16_spawn_mult=2.0;k19_pool=single;k19_pool_scope=alarm")
	-- bugs whitelist 第 8 项是 characters/bug_tank/bug_tank（大怪）
	local rand_val = 0.75 -- floor(0.75 * 10) + 1 = 8 -> bug_tank
	C._spawn_rand_override = function() return rand_val end
	C.sync_spawn_layer(cur_state)
	check(C._k19_single_pick == "characters/bug_tank/bug_tank", "E127 single picked bug_tank")
	check(SR.ctl.pool_a[1].path == "characters/bug_tank/bug_tank", "E127 single sets pool.a to picked unit")
	check(approx(SR.ctl.mult, 1.0), "E127 single heavy unit halves mult (2.0 * 0.5 = 1.0)")

	-- 同一局即使随机数变化、多次 sync 也不改抽签结果
	rand_val = 0.05 -- 若重抽会变成第 1 项 bug_scout
	C.sync_spawn_layer(cur_state)
	check(C._k19_single_pick == "characters/bug_tank/bug_tank", "E127 single stays locked within same session")

	-- 房主 HUD 10 秒内显示「本局单一兵种：坦克虫」
	local hud_texts = {}
	local fake_gui = {
		current_font = "body", ui_scale_user = 1,
		move = function() end, set_ignore_position_scale = function() end, set_current_font = function() end,
		text = function(self, txt) hud_texts[#hud_texts + 1] = txt end,
	}
	registered_hud_fn(fake_gui, 0.016)
	local found_single_hud = false
	for _, txt in ipairs(hud_texts) do
		if txt == "本局单一兵种：坦克虫" then found_single_hud = true end
	end
	check(found_single_hud, "E127 single displays host HUD '本局单一兵种：坦克虫'")

	-- 客机不显示 HUD
	cur_state.is_server = false
	hud_texts = {}
	registered_hud_fn(fake_gui, 0.016)
	check(#hud_texts == 0, "E127 single does not display HUD on client")
	cur_state.is_server = true

	-- 超 10 秒 HUD 消失
	SIM_TIME = 211.0
	hud_texts = {}
	registered_hud_fn(fake_gui, 0.016)
	check(#hud_texts == 0, "E127 single HUD hides after 10s")

	-- 跨局 reset_session 后重新抽签（此时 rand_val=0.05 -> bug_scout 非大家伙，mult 保持 2.0）
	B.reset_session(false)
	check(C._k19_single_pick == nil, "reset_session clears single pick")
	C.sync_spawn_layer(cur_state)
	check(C._k19_single_pick == "characters/bug_scout/bug_scout", "E127 single rerolls on new session")
	check(approx(SR.ctl.mult, 2.0), "E127 single non-heavy keeps mult 2.0")

	-- 5.6 报复关（genocide）下 E127 兵种池不生效，但 K16 mult / K19 cap 仍生效
	cur_state.generated_level.seed = 10052 -- genocide
	CM.apply_mods("k16_spawn_mult=1.5;k19_cap=32;k19_pool=heavy;k19_pool_scope=all")
	C.sync_spawn_layer(cur_state)
	check(approx(SR.ctl.mult, 1.5) and SR.ctl.cap == 32 and SR.ctl.pool_a == nil and SR.ctl.pool_p == nil,
		"genocide allows K16 mult & K19 cap but disables mission-only E127 pool")
	cur_state.generated_level.seed = 10012 -- 回到 mission

	-- 5.7 PLAY_BLOCKED / 整局锁定自动清空控件层放回原版
	PLAY_BLOCKED = true
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil and SR.active() == SR.cfg and GameSettings.MAX_NUM_ALLOWED_ENEMIES == 16, "play_blocked clears spawn ctl layer and restores cap=16")
	PLAY_BLOCKED = false
	C._spawn_rand_override = nil
	CM.apply_mods("reset")
	C.sync_spawn_layer(cur_state)
end

-- ============================================================================
-- 6. 测试 E130 四面包夹 & E131 最小安全距离与屏幕内贴脸
-- ============================================================================
do
	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = true

	-- 6.1 E130 四面包夹：4 条 event 方向夹角严格 90°、距离等于原 distance（0 兜底 6m）、基于 team_center=(20,30)
	CM.apply_mods("k19_spawn_dir=surround;k19_spawn_dist=0")
	C._spawn_rand_override = function() return 0.125 end -- base_angle = 45° (pi/4)
	em_inst.active_events = {}
	local wave4 = {
		cost = 4,
		events = {
			{ delay = 0, distance = 8, groups = { { group = "bug_warrior_x4", delay = 0 } } },
			{ delay = 1, distance = 10, groups = { { group = "bug_warrior_x4", delay = 0 } } },
			{ delay = 2, distance = 5, groups = { { group = "bug_warrior_x4", delay = 0 } } },
			{ delay = 3, distance = 0, groups = { { group = "bug_warrior_x4", delay = 0 } } },
		},
	}
	EncounterManager.add_events(em_inst, wave4, Vector3(0, 0, 0))
	check(#em_inst.active_events == 4, "E130 4-event wave keeps 4 events")
	local expected_dists = { 8, 10, 5, 6 } -- 第 4 条 distance=0 兜底 6m
	local angles = {}
	for i = 1, 4 do
		local sp = em_inst.active_events[i].spawn_pos
		local dx, dy = sp.x - 20.0, sp.y - 30.0
		local d = math.sqrt(dx * dx + dy * dy)
		check(approx(d, expected_dists[i], 1e-3), "E130 event " .. i .. " distance matches " .. expected_dists[i] .. " (got " .. string.format("%.3f", d) .. ")")
		angles[i] = math.atan2(dy, dx)
	end
	for i = 1, 3 do
		local diff = (angles[i + 1] - angles[i]) % (math.pi * 2)
		check(approx(diff, math.pi * 0.5, 1e-3), "E130 angle delta " .. i .. "->" .. (i + 1) .. " is 90 deg")
	end

	-- 6.2 E130 单条 event（6 捆、各自不同 delay）-> 拆成 4 条 event（2+2+1+1 = 6 捆，不丢捆，delay 原样保留）
	em_inst.active_events = {}
	local wave1_6 = {
		cost = 6,
		events = {
			{
				delay = 1.5,
				distance = 7,
				groups = {
					{ group = "g1", delay = 0.1 },
					{ group = "g2", delay = 0.2 },
					{ group = "g3", delay = 0.3 },
					{ group = "g4", delay = 0.4 },
					{ group = "g5", delay = 0.5 },
					{ group = "g6", delay = 0.6 },
				},
			},
		},
	}
	EncounterManager.add_events(em_inst, wave1_6, Vector3(0, 0, 0))
	check(#em_inst.active_events == 4, "E130 single event with 6 groups splits into 4 events")
	local total_g = 0
	local seen_g = {}
	local s_angles = {}
	for i = 1, 4 do
		local ev = em_inst.active_events[i]
		check(approx(ev.delay, 1.5), "E130 split event " .. i .. " preserves event delay")
		for _, grp in ipairs(ev.groups) do
			total_g = total_g + 1
			seen_g[grp.group] = grp.delay
		end
		local dx, dy = ev.spawn_pos.x - 20.0, ev.spawn_pos.y - 30.0
		check(approx(math.sqrt(dx * dx + dy * dy), 7.0, 1e-3), "E130 split event " .. i .. " keeps distance=7")
		s_angles[i] = math.atan2(dy, dx)
	end
	check(total_g == 6 and approx(seen_g.g1, 0.1) and approx(seen_g.g6, 0.6), "E130 split preserves all 6 groups and individual delays")
	for i = 1, 3 do
		local diff = (s_angles[i + 1] - s_angles[i]) % (math.pi * 2)
		check(approx(diff, math.pi * 0.5, 1e-3), "E130 split angle delta is 90 deg")
	end

	-- 6.3 单条 event 仅 1 捆 -> 保持 1 条不丢捆
	em_inst.active_events = {}
	EncounterManager.add_events(em_inst, { cost = 1, events = { { delay = 0, distance = 5, groups = { { group = "only1", delay = 0 } } } } }, Vector3(0, 0, 0))
	check(#em_inst.active_events == 1 and #em_inst.active_events[1].groups == 1, "E130 single event with 1 group stays 1 event without losing group")

	-- 6.4 E131 最小安全距离：设定 5.0m 精准生效；越界小值 1.0 钳 3.5m；与四面包夹同开共用包夹方向 + 自定义距离
	CM.apply_mods("k19_spawn_dir=vanilla;k19_spawn_dist=5.0")
	em_inst.active_events = {}
	EncounterManager.add_events(em_inst, wave4, Vector3(0, 0, 0))
	for i = 1, 4 do
		local sp = em_inst.active_events[i].spawn_pos
		local d = math.sqrt((sp.x - 20.0) ^ 2 + (sp.y - 30.0) ^ 2)
		check(approx(d, 5.0, 1e-3), "E131 spawn_dist=5.0 places event " .. i .. " at 5.0m from team_center")
	end

	CM.apply_mods("k19_spawn_dir=surround;k19_spawn_dist=1.0") -- 小于 3.5 -> 硬钳 3.5m
	em_inst.active_events = {}
	EncounterManager.add_events(em_inst, wave4, Vector3(0, 0, 0))
	local c_angles = {}
	for i = 1, 4 do
		local sp = em_inst.active_events[i].spawn_pos
		local dx, dy = sp.x - 20.0, sp.y - 30.0
		check(approx(math.sqrt(dx * dx + dy * dy), 3.5, 1e-3), "E131 clamps min spawn_dist to 3.5m")
		c_angles[i] = math.atan2(dy, dx)
	end
	for i = 1, 3 do
		check(approx((c_angles[i + 1] - c_angles[i]) % (math.pi * 2), math.pi * 0.5, 1e-3), "E130+E131 combined keeps 90 deg surround angles")
	end

	-- 6.5 add_events 原函数抛错原样上抛
	em_inst._force_add_events_err = true
	local ok_ae = pcall(EncounterManager.add_events, em_inst, wave4, Vector3(0, 0, 0))
	em_inst._force_add_events_err = false
	check(ok_ae == false, "EncounterManager.add_events propagates original error")

	-- 6.6 E131 k19_onscreen_on 三处屏外推离同步绕开 + 关掉放回 + 抛错必还原
	-- 关着时：三处全部正常推到屏外
	CM.apply_mods("reset")
	C.sync_spawn_layer(cur_state)
	CAM_PUSH_CALLS = 0
	local g_patrol_off = SpawnManager:queue_group_spawn(Vector3(10, 20, 0), EnemyGroupSettings.bug_scout_x3, pm_inst, nil, { spawn_event = "patrol" })
	check(g_patrol_off.force_outside_screen == true and CAM_PUSH_CALLS >= 1 and approx(g_patrol_off.queued_raycasts[1].arg_a.x, 110),
		"E131 onscreen OFF: vanilla SpawnManager pushes patrol outside frustum")
	-- spawn_rules get_spawn_points 大捆分支（need > 12）关着时也推屏外
	CAM_PUSH_CALLS = 0
	local big_group = { force_outside_screen = true, members = {} }
	for i = 1, 15 do big_group.members[i] = {} end
	SpawnManager:get_spawn_points(Vector3(10, 20, 0), 1.25, big_group)
	check(CAM_PUSH_CALLS >= 1, "E131 onscreen OFF: spawn_rules large-group branch pushes outside frustum")
	-- PatrolManager.update_host 关着时也推屏外
	CAM_PUSH_CALLS = 0
	PatrolManager.update_host(pm_inst, 0.05)
	check(CAM_PUSH_CALLS == 1 and approx(PM_UH_SEEN_POS.x, 110), "E131 onscreen OFF: PatrolManager.update_host pushes outside frustum")

	-- 打开 k19_onscreen_on：三处全部不推，且属性/函数必还原
	CM.apply_mods("k19_onscreen_on=1")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl ~= nil and SR.ctl.onscreen == true, "E131 onscreen ON sets layer.onscreen=true")
	CAM_PUSH_CALLS = 0
	local g_patrol_on = SpawnManager:queue_group_spawn(Vector3(10, 20, 0), EnemyGroupSettings.bug_scout_x3, pm_inst, nil, { spawn_event = "patrol" })
	check(CAM_PUSH_CALLS == 0 and approx(g_patrol_on.queued_raycasts[1].arg_a.x, 10), "E131 onscreen ON: vanilla SpawnManager keeps patrol onscreen")
	check(g_patrol_on.force_outside_screen == true, "E131 onscreen ON: restores group.force_outside_screen after call")

	CAM_PUSH_CALLS = 0
	SpawnManager:get_spawn_points(Vector3(10, 20, 0), 1.25, big_group)
	check(CAM_PUSH_CALLS == 0 and big_group.force_outside_screen == true, "E131 onscreen ON: spawn_rules large-group branch keeps points onscreen")

	local orig_cam_fn = CameraManager.get_closest_position_outside_frustum
	CAM_PUSH_CALLS = 0
	PatrolManager.update_host(pm_inst, 0.05)
	check(CAM_PUSH_CALLS == 0 and approx(PM_UH_SEEN_POS.x, 10) and approx(PM_UH_SEEN_POS.y, 20), "E131 onscreen ON: PatrolManager.update_host keeps patrol pos onscreen")
	check(CameraManager.get_closest_position_outside_frustum == orig_cam_fn, "E131 onscreen ON: CameraManager method restored after PatrolManager.update_host")

	-- 抛错必还原
	SpawnManager._force_gsp_err = true
	local ok_gsp = pcall(SpawnManager.get_spawn_points, SpawnManager, Vector3(10, 20, 0), 1.25, g_patrol_on)
	SpawnManager._force_gsp_err = false
	check(ok_gsp == false and g_patrol_on.force_outside_screen == true, "E131 onscreen restores group.force_outside_screen even on error")

	pm_inst._force_pm_err = true
	local ok_pm = pcall(PatrolManager.update_host, pm_inst, 0.05)
	pm_inst._force_pm_err = false
	check(ok_pm == false and CameraManager.get_closest_position_outside_frustum == orig_cam_fn, "E131 onscreen restores CameraManager method even on error")

	-- 关掉后立刻放回原版
	CM.apply_mods("reset")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil and SR.active() == SR.cfg, "E131 reset clears layer.onscreen and returns G.cfg")
	CAM_PUSH_CALLS = 0
	PatrolManager.update_host(pm_inst, 0.05)
	check(CAM_PUSH_CALLS == 1 and approx(PM_UH_SEEN_POS.x, 110), "E131 onscreen OFF restores PatrolManager push behavior")

	-- 6.7 补充边界：警报 resize_alarm + split_alarm 走合成 cfg / gmap+mult / single+all 去重 / 客机与报复关屏蔽 E130/E131 / reset_session(true) 清层
	-- (a) 警报 resize_alarm 与 split_alarm：原波 8 只 * layer mult 3 = 24 > 12 -> 拆包；再开 layer cap 40 -> 不拆
	SR.apply("reset")
	SR.set_ctl({ mult = 3.0, cap = 0 })
	local big_wave = {
		name = "w_big", cost = 3,
		events = { { delay = 0, distance = 5, groups = { { group = "bug_warrior_x4", delay = 0 }, { group = "bug_warrior_x4", delay = 0 } } } },
	}
	em_inst.waves_easy = { big_wave }
	em_inst.selected_waves = { big_wave }
	em_inst.wave_sizes = {}
	em_inst._hb_cfg_ver = -1
	EncounterManager.update(em_inst, 0.05)
	check(em_inst.wave_sizes[big_wave] == 24, "resize_alarm computes wave_size=24 from merged ctl mult=3")
	check(#em_inst.selected_waves > 1, "split_alarm splits 24-enemy wave when cap=16 (got " .. tostring(#em_inst.selected_waves) .. " pieces)")

	SR.set_ctl({ mult = 3.0, cap = 40 })
	em_inst.selected_waves = { big_wave }
	EncounterManager.update(em_inst, 0.05)
	check(#em_inst.selected_waves == 1, "split_alarm does not split 24-enemy wave when ctl cap=40")

	-- (b) 数据页 gmap + layer mult 2 -> 在 gmap 替换结果上乘 2
	SR.apply("reset")
	SR.apply("gmap=gen_bugs_x6=bug_tank/bug_tank*2")
	SR.set_ctl({ mult = 2.0 })
	SPAWN_GROUP_LOG = {}
	EncounterManager.spawn_group(em_inst, Vector3(0, 0, 0), GenocideGroupSettings.gen_bugs_x6, nil, nil)
	check(#SPAWN_GROUP_LOG == 1 and SPAWN_GROUP_LOG[1].group.units[1].unit_path == "characters/bug_tank/bug_tank" and group_total(SPAWN_GROUP_LOG[1].group) == 4,
		"data gmap + layer mult 2 scales gmap group 2->4")
	SR.apply("reset")
	SR.set_ctl(nil)

	-- (c) single + scope=all：抽中侦察兵不重复，抽中非侦察兵把侦察兵排第一
	B.reset_session(false)
	CM.apply_mods("k19_pool=single;k19_pool_scope=all")
	C._spawn_rand_override = function() return 0.01 end -- bug_scout
	C.sync_spawn_layer(cur_state)
	check(SR.ctl.pool_p ~= nil and #SR.ctl.pool_p == 1 and SR.ctl.pool_p[1].path == "characters/bug_scout/bug_scout", "E127 single=scout + all does not duplicate scout in pool.p")
	B.reset_session(false)
	C._spawn_rand_override = function() return 0.75 end -- bug_tank
	C.sync_spawn_layer(cur_state)
	check(SR.ctl.pool_p ~= nil and #SR.ctl.pool_p == 2 and SR.ctl.pool_p[1].path == "characters/bug_scout/bug_scout" and SR.ctl.pool_p[2].path == "characters/bug_tank/bug_tank",
		"E127 single=non-scout + all prepends scout before picked unit")

	-- (d) E130/E131 在报复关与客机不生效
	CM.apply_mods("k19_spawn_dir=surround;k19_spawn_dist=5.0;k19_onscreen_on=1")
	cur_state.generated_level.seed = 10052 -- genocide
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil, "genocide does not enable onscreen layer")
	em_inst.active_events = {}
	EncounterManager.add_events(em_inst, wave1_6, Vector3(0, 0, 0))
	check(#em_inst.active_events == 1, "E130 does not split single event on genocide map")
	CAM_PUSH_CALLS = 0
	PatrolManager.update_host(pm_inst, 0.05)
	check(CAM_PUSH_CALLS == 1, "E131 onscreen does not bypass frustum push on genocide map")

	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = false
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil, "client produces empty spawn layer")
	em_inst.active_events = {}
	EncounterManager.add_events(em_inst, wave1_6, Vector3(0, 0, 0))
	check(#em_inst.active_events == 1, "E130 does not run on client")
	CAM_PUSH_CALLS = 0
	PatrolManager.update_host(pm_inst, 0.05)
	check(CAM_PUSH_CALLS == 1, "E131 onscreen does not run on client")
	cur_state.is_server = true

	-- (e) reset_session(true)（退局回飞船）清空层并恢复 MAX_NUM_ALLOWED_ENEMIES=16
	CM.apply_mods("k19_cap=44")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl ~= nil and GameSettings.MAX_NUM_ALLOWED_ENEMIES == 44, "cap=44 active before exit")
	B.reset_session(true)
	check(SR.ctl == nil and GameSettings.MAX_NUM_ALLOWED_ENEMIES == 16, "reset_session(true) clears spawn ctl layer and restores cap=16")

	CM.apply_mods("reset")
	C._spawn_rand_override = nil
end

-- ============================================================================
-- 7. 测试 E125 巡逻禁用（off / quiet 撤离唤醒 / vanilla 只放己设 / 不调 set_disabled）
-- ============================================================================
do
	B.reset_session(false)
	cur_state.is_server = true
	cur_state.generated_level.seed = 10012 -- mission
	mm_inst.is_extracting = false
	pm_inst.patrols = {}
	pm_inst.patrols_disabled = false
	pm_inst.disabled = false
	pm_inst._init_patrol_calls = 0

	-- 7.1 off：开局即拦截 add_initial_patrols（红点自然没有），每 tick 保持 patrols_disabled=true，不碰 pm.disabled
	CM.apply_mods("k19_patrol_mode=off")
	PatrolManager.add_initial_patrols(pm_inst)
	check(pm_inst.patrols_disabled == true and #pm_inst.patrols == 0 and pm_inst._init_patrol_calls == 0, "E125 off blocks initial patrols at mission start")
	check(pm_inst.disabled == false, "E125 never sets pm.disabled (no set_disabled)")
	C.step_k19_patrol_mode(cur_state)
	PatrolManager.add_patrol(pm_inst, Vector3(0, 0, 0))
	check(pm_inst.patrols_disabled == true and #pm_inst.patrols == 0, "E125 off keeps patrols_disabled=true and blocks add_patrol")

	-- 撤离中 off 仍保持禁用
	mm_inst.is_extracting = true
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == true and #pm_inst.patrols == 0, "E125 off stays disabled during extraction")
	mm_inst.is_extracting = false

	-- 7.2 切回 vanilla：放回我们设过的 patrols_disabled=false
	CM.apply_mods("k19_patrol_mode=vanilla")
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == false, "E125 vanilla restores patrols_disabled=false when set by us")

	-- 非我们设过的 patrols_disabled（例如控制台 no_enemies）在 vanilla 下不被放回
	pm_inst.patrols_disabled = true
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == true, "E125 vanilla does not overwrite external patrols_disabled=true")
	pm_inst.patrols_disabled = false

	-- 7.3 quiet：非撤离期保持 true、开局不刷；撤离开始后放回 false 且 0 巡逻时补调一次 add_initial_patrols
	pm_inst.patrols = {}
	pm_inst._init_patrol_calls = 0
	CM.apply_mods("k19_patrol_mode=quiet")
	PatrolManager.add_initial_patrols(pm_inst)
	check(pm_inst.patrols_disabled == true and #pm_inst.patrols == 0, "E125 quiet blocks initial patrols before extraction")
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == true, "E125 quiet keeps patrols_disabled=true before extraction")

	-- 按下撤离信标：放回 false 并补刷一次初始巡逻
	mm_inst.is_extracting = true
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == false, "E125 quiet restores patrols_disabled=false on extraction")
	check(pm_inst._init_patrol_calls == 1 and #pm_inst.patrols == 6, "E125 quiet calls add_initial_patrols once when 0 patrols on field")

	-- 撤离期间后续帧不重复调 add_initial_patrols
	pm_inst.patrols = {}
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst._init_patrol_calls == 1, "E125 quiet does not spam add_initial_patrols on subsequent extraction ticks")

	-- 撤离取消（出圈）再重新禁回 true；若中途切静默时场上已有巡逻，不清已有巡逻，下次撤离有巡逻也不重复补调
	mm_inst.is_extracting = false
	pm_inst.patrols = { { position = { x = 1, y = 2, z = 0 } } }
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == true and #pm_inst.patrols == 1, "E125 quiet re-disables on extraction cancel without clearing existing patrols")
	mm_inst.is_extracting = true
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == false and pm_inst._init_patrol_calls == 1, "E125 quiet skips add_initial_patrols if patrols already exist")
	mm_inst.is_extracting = false

	-- 7.4 play_blocked / 报复关 / 客机 放回或不生效
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == true, "E125 quiet active before play_blocked")
	PLAY_BLOCKED = true
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == false, "E125 play_blocked immediately restores patrols_disabled=false")
	PLAY_BLOCKED = false

	cur_state.generated_level.seed = 10052 -- genocide
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == false, "E125 does not disable patrols on genocide map")
	cur_state.generated_level.seed = 10012
	cur_state.is_server = false
	pm_inst.patrols_disabled = false
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == false, "E125 does not run on client")
	cur_state.is_server = true
	CM.apply_mods("reset")
end

-- ============================================================================
-- 8. 测试 E132 拉警报前摇（敌军表层，9 种侦察兵全覆盖 + 覆盖数据页 + min 0.15 + 关掉放回）
-- ============================================================================
do
	check(C.BETTER_GEAR_ENEMY_FIELDS["enemy_info.encounter_countdown_time"] == nil, "E132 field does not overlap better_gear forbidden fields")
	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = true

	-- 构建全部 9 种侦察兵设置表 + 1 种无该字段表
	local nine_scouts = {
		{ name = "bug_scout", orig = 1.33 },
		{ name = "cyborg_soldier_grenadelauncher", orig = 1.33 },
		{ name = "cyborg_soldier_shield", orig = 1.33 },
		{ name = "bug_scout_jumping", orig = 1.33 },
		{ name = "bug_hls", orig = 1.33 },
		{ name = "cyborg_ifv", orig = 0.10 },
		{ name = "illuminate_observer", orig = 1.33 },
		{ name = "illuminate_observer_elite", orig = 1.33 },
		{ name = "illuminate_observer_obsidian", orig = 1.33 },
	}
	local scout_tbls = {}
	for _, s in ipairs(nine_scouts) do
		local tbl = { enemy_info = { enemy_name = s.name, encounter_countdown_time = s.orig } }
		LoadoutSettings._tables[s.name] = tbl
		scout_tbls[s.name] = LoadoutSettings:get_upgraded_settings(s.name, 0)
	end
	local non_alarm_tbl = { enemy_info = { enemy_name = "bug_tank" } }
	LoadoutSettings._tables["bug_tank"] = non_alarm_tbl
	LoadoutSettings:get_upgraded_settings("bug_tank", 0)

	-- 8.1 k19_alarm_delay=0.2：全部 9 种侦察兵均改为 0.2，无该字段的表不写入
	CM.apply_mods("k19_alarm_delay=0.2")
	C.sync_enemy_layer()
	for _, s in ipairs(nine_scouts) do
		check(approx(scout_tbls[s.name].enemy_info.encounter_countdown_time, 0.2), "E132 delay=0.2 sets " .. s.name .. " to 0.2")
	end
	check(non_alarm_tbl.enemy_info.encounter_countdown_time == nil, "E132 does not add encounter_countdown_time to enemy lacking the field")

	-- 8.2 极小值钳 min=0.15
	CM.apply_mods("k19_alarm_delay=0.05")
	C.sync_enemy_layer()
	check(approx(scout_tbls.bug_scout.enemy_info.encounter_countdown_time, 0.15), "E132 clamps below 0.15 to 0.15")

	-- 8.3 难度页数据层「班长和军团」覆盖到 0.6 时，控件层 0.2 在后面覆盖为 0.2；控件层归 0 后放回数据层的 0.6
	WorldManager:update(0.05) -- 同步 EP.guest=false（房主）
	EP.apply("set=cyborg_soldier_grenadelauncher.enemy_info.encounter_countdown_time=0.6")
	CM.apply_mods("k19_alarm_delay=0.2")
	C.sync_enemy_layer()
	check(approx(scout_tbls.cyborg_soldier_grenadelauncher.enemy_info.encounter_countdown_time, 0.2), "E132 ctl layer overrides data layer preset")
	CM.apply_mods("k19_alarm_delay=0.0")
	C.sync_enemy_layer()
	check(approx(scout_tbls.cyborg_soldier_grenadelauncher.enemy_info.encounter_countdown_time, 0.6), "E132 delay=0 restores data layer value 0.6")
	EP.apply("reset")
	for _, s in ipairs(nine_scouts) do
		check(approx(scout_tbls[s.name].enemy_info.encounter_countdown_time, s.orig), "E132 reset restores vanilla " .. s.name .. "=" .. tostring(s.orig))
	end

	-- 8.4 客机全员同步生效；报复关与 play_blocked 放回原版
	cur_state.is_server = false
	CM.apply_mods("k19_alarm_delay=0.3")
	C.sync_enemy_layer()
	check(approx(scout_tbls.bug_scout.enemy_info.encounter_countdown_time, 0.3), "E132 applies on client as well (synced table)")
	cur_state.is_server = true

	cur_state.generated_level.seed = 10052 -- genocide
	C.sync_enemy_layer()
	check(approx(scout_tbls.bug_scout.enemy_info.encounter_countdown_time, 1.33), "E132 restores vanilla on genocide map")
	cur_state.generated_level.seed = 10012
	C.sync_enemy_layer()
	check(approx(scout_tbls.bug_scout.enemy_info.encounter_countdown_time, 0.3), "E132 re-applies on mission map")

	PLAY_BLOCKED = true
	C.sync_enemy_layer()
	check(approx(scout_tbls.bug_scout.enemy_info.encounter_countdown_time, 1.33), "E132 restores vanilla on play_blocked")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
	C.sync_enemy_layer()
end

-- ============================================================================
-- 9. 测试 E133 警报连环 / 多倍波次（gap 0 vs 3、残余预算绕过、waves 3 排队 +2、封顶 6、wave_sizes 补齐、抛错还原）
-- ============================================================================
do
	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = true
	local w_a = { name = "wa", cost = 10, events = { { delay = 0, distance = 5, groups = { { group = "bug_warrior_x4", delay = 0 } } } } }
	local w_b = { name = "wb", cost = 5, events = { { delay = 0, distance = 5, groups = { { group = "bug_scout_x3", delay = 0 } } } } }
	em_inst._budget_mode = true
	em_inst.encounter_difficulty = 10
	em_inst.min_cost = 2
	em_inst._budget_pool = { w_a }
	em_inst.enemies = {}
	em_inst.wave_sizes = {}
	em_inst.disabled = false
	em_inst.encounters_disabled = false

	-- 9.1 gap=3.0（原版）：1 秒内第二次警报被挡
	CM.apply_mods("k19_alarm_gap=3.0;k19_alarm_waves=1")
	em_inst.selected_waves = nil
	em_inst.time_since_last_encounter_started = 5.0
	em_inst._start_calls = 0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(em_inst._start_calls == 1 and #em_inst.selected_waves == 1 and em_inst.time_since_last_encounter_started == 0, "E133 gap=3 allows first alarm")
	em_inst.time_since_last_encounter_started = 1.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(em_inst._start_calls == 1 and #em_inst.selected_waves == 1 and approx(em_inst.time_since_last_encounter_started, 1.0), "E133 gap=3 blocks second alarm within 1s")

	-- 9.2 gap=0.0：1 秒内第二次警报放行且绕过残余预算实际加波（不返回空表）
	CM.apply_mods("k19_alarm_gap=0.0;k19_alarm_waves=1")
	em_inst.time_since_last_encounter_started = 1.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(em_inst._start_calls == 2 and #em_inst.selected_waves == 2 and em_inst.time_since_last_encounter_started == 0, "E133 gap=0 allows second alarm within 1s and appends wave")
	-- 同帧（prev_t=0）gap=0 也能触发
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(em_inst._start_calls == 3 and #em_inst.selected_waves == 3, "E133 gap=0 allows same-frame chained alarm")

	-- 9.3 gap=1.5：1.0s 被挡，1.5s 放行
	CM.apply_mods("k19_alarm_gap=1.5;k19_alarm_waves=1")
	em_inst.time_since_last_encounter_started = 1.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(em_inst._start_calls == 3, "E133 gap=1.5 blocks alarm at 1.0s")
	em_inst.time_since_last_encounter_started = 1.5
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(em_inst._start_calls == 4 and #em_inst.selected_waves == 4, "E133 gap=1.5 allows alarm at 1.5s")

	-- 9.4 encounters_disabled 或抛错时必还原 time_since_last_encounter_started（不泄漏 3.0）
	CM.apply_mods("k19_alarm_gap=0.0;k19_alarm_waves=1")
	em_inst.encounters_disabled = true
	em_inst.time_since_last_encounter_started = 1.2
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(approx(em_inst.time_since_last_encounter_started, 1.2), "E133 restores timer when encounters_disabled blocks start")
	em_inst.encounters_disabled = false

	em_inst._force_start_err = true
	em_inst.time_since_last_encounter_started = 0.8
	local ok_se = pcall(EncounterManager.start_encounter, em_inst, Vector3(10, 20, 0))
	em_inst._force_start_err = false
	check(ok_se == false and approx(em_inst.time_since_last_encounter_started, 0.8), "E133 propagates error and restores timer")

	-- 9.5 waves=3：原函数选 1 波，追加 2 次 -> 排队 +2（共 3 波），每波都有数值 wave_sizes
	CM.apply_mods("k19_alarm_gap=3.0;k19_alarm_waves=3")
	em_inst.selected_waves = nil
	em_inst.wave_sizes = {}
	em_inst.time_since_last_encounter_started = 5.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(#em_inst.selected_waves == 3, "E133 waves=3 adds +2 extra waves (total 3, got " .. tostring(#em_inst.selected_waves) .. ")")
	check(em_inst.wave_sizes[w_a] == 4, "E133 populates numeric wave_sizes for queued waves (got " .. tostring(em_inst.wave_sizes[w_a]) .. ")")

	-- 9.6 封顶 6 波（单次选 2 波 × 3 倍 = 6，继续连环不超 6）
	em_inst._budget_pool = { w_b } -- cost=5, budget=10 -> 每次 build_encounter(0) 出 2 波
	em_inst.selected_waves = nil
	em_inst.wave_sizes = {}
	CM.apply_mods("k19_alarm_gap=0.0;k19_alarm_waves=3")
	em_inst.time_since_last_encounter_started = 5.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(#em_inst.selected_waves == 6 and em_inst.wave_sizes[w_b] == 3, "E133 waves=3 fills up to cap 6 with valid wave_sizes")
	-- 再连环一次仍封顶 6 波
	em_inst.time_since_last_encounter_started = 0.5
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(#em_inst.selected_waves == 6, "E133 caps selected_waves strictly at 6 on chained alarms")

	-- 9.7 客机与报复关不触发多倍波次
	em_inst._budget_pool = { w_a }
	em_inst.selected_waves = nil
	cur_state.is_server = false
	em_inst.time_since_last_encounter_started = 5.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(#em_inst.selected_waves == 1, "E133 does not multiply waves on client")
	cur_state.is_server = true
	cur_state.generated_level.seed = 10052 -- genocide
	em_inst.selected_waves = nil
	em_inst.time_since_last_encounter_started = 5.0
	EncounterManager.start_encounter(em_inst, Vector3(10, 20, 0))
	check(#em_inst.selected_waves == 1, "E133 does not multiply waves on genocide map")
	cur_state.generated_level.seed = 10012
	em_inst._budget_mode = false
	CM.apply_mods("reset")
end

-- ============================================================================
-- 10. 测试 E134 侦测半径 / 无视趴地（倍率缩放、趴地抵消、better_gear 烟雾隐身链式保留、客机生效）
-- ============================================================================
do
	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = true

	local function make_alert_case(dist, dodging, stealthed)
		local tgt = {
			_alive = true,
			x = dist, y = 0, z = 0,
			_stealthed = stealthed == true,
			_states = { health = { is_dodging = dodging == true } },
		}
		local es = {
			position = { x = 0, y = 0, z = 0 },
			closest_target_unit = tgt,
			can_see_closest_target = true,
		}
		return es, tgt
	end

	-- 10.1 原版基线：range=10，站立 9m 发现 / 11m 不发现；趴地减半至 5m（4m 发现 / 7m 不发现）
	CM.apply_mods("reset")
	check(EnemyUtility.check_alert(make_alert_case(9, false, false), 10, true) == true, "E134 vanilla standing 9m < 10m detected")
	check(EnemyUtility.check_alert(make_alert_case(11, false, false), 10, true) == false, "E134 vanilla standing 11m > 10m not detected")
	check(EnemyUtility.check_alert(make_alert_case(4, true, false), 10, true) == true, "E134 vanilla prone 4m < 5m detected")
	check(EnemyUtility.check_alert(make_alert_case(7, true, false), 10, true) == false, "E134 vanilla prone 7m > 5m not detected")

	-- 10.2 k19_detect=1.6：15m 发现 / 17m 不发现；k19_detect=0.5：6m 不发现
	CM.apply_mods("k19_detect=1.6;k19_ignore_prone_on=0")
	check(EnemyUtility.check_alert(make_alert_case(15, false, false), 10, true) == true, "E134 detect=1.6 standing 15m < 16m detected")
	check(EnemyUtility.check_alert(make_alert_case(17, false, false), 10, true) == false, "E134 detect=1.6 standing 17m > 16m not detected")
	check(EnemyUtility.check_alert(make_alert_case(9, true, false), 10, true) == false, "E134 detect=1.6 ignore_prone=false prone 9m > 8m not detected")

	CM.apply_mods("k19_detect=0.5;k19_ignore_prone_on=0")
	check(EnemyUtility.check_alert(make_alert_case(6, false, false), 10, true) == false, "E134 detect=0.5 standing 6m > 5m not detected")

	-- 10.3 无视趴地：抵消原版减半；叠用 1.6×（鹰眼巡逻队预设）：趴地 15m 仍发现、17m 不发现
	CM.apply_mods("k19_detect=1.0;k19_ignore_prone_on=1")
	check(EnemyUtility.check_alert(make_alert_case(9, true, false), 10, true) == true, "E134 ignore_prone cancels vanilla 0.5x (9m < 10m)")
	check(EnemyUtility.check_alert(make_alert_case(11, true, false), 10, true) == false, "E134 ignore_prone does not exceed 1.0x (11m > 10m)")

	CM.apply_mods("k19_detect=1.6;k19_ignore_prone_on=1")
	check(EnemyUtility.check_alert(make_alert_case(15, true, false), 10, true) == true, "E134 hawkeye preset (1.6x + ignore_prone) detects prone at 15m")
	check(EnemyUtility.check_alert(make_alert_case(17, true, false), 10, true) == false, "E134 hawkeye preset does not detect prone at 17m")

	-- 10.4 better_gear 烟雾隐身包装仍完整有效（距离 2m 也看不到），且后挂 better_gear 外层包装同样双向链式兼容
	local es_smoke = make_alert_case(2, false, true)
	check(EnemyUtility.check_alert(es_smoke, 10, true) == false and es_smoke.can_see_closest_target == false, "E134 preserves better_gear smoke stealth wrapper (inner)")
	do
		local cur_eu_ca = EnemyUtility.check_alert
		EnemyUtility.check_alert = function(enemy_state, patrol_range, use_raycast, ...)
			if type(enemy_state) == "table" and type(enemy_state.closest_target_unit) == "table"
				and enemy_state.closest_target_unit._outer_smoke == true then
				return false
			end
			return cur_eu_ca(enemy_state, patrol_range, use_raycast, ...)
		end
		local es_out, tgt_out = make_alert_case(15, true, false)
		check(EnemyUtility.check_alert(es_out, 10, true) == true, "E134 still scales range under outer better_gear wrapper")
		tgt_out._outer_smoke = true
		check(EnemyUtility.check_alert(es_out, 10, true) == false, "E134 respects outer better_gear smoke wrapper")
		EnemyUtility.check_alert = cur_eu_ca
	end

	-- 10.5 客机作为怪主端照样生效；报复关与 play_blocked 恢复原版
	cur_state.is_server = false
	check(EnemyUtility.check_alert(make_alert_case(15, true, false), 10, true) == true, "E134 works on client-owned patrol scout")
	cur_state.is_server = true
	cur_state.generated_level.seed = 10052 -- genocide
	check(EnemyUtility.check_alert(make_alert_case(15, true, false), 10, true) == false, "E134 disabled on genocide map")
	cur_state.generated_level.seed = 10012
	PLAY_BLOCKED = true
	check(EnemyUtility.check_alert(make_alert_case(15, true, false), 10, true) == false, "E134 disabled when play_blocked")
	PLAY_BLOCKED = false
	CM.apply_mods("reset")
end

-- ============================================================================
-- 11. 测试 E126 定时强制警报（B.every + 3s 预警、排队>=3 跳过、满怪>=上限-2 跳过、撤离中照常触发、客机不触发、动态改周期/取消）
-- ============================================================================
do
	B.reset_session(false)
	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = true
	FIELD_ENEMIES = {}
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 16
	local w_fw = { name = "wfw", cost = 10, events = { { delay = 0, distance = 5, groups = { { group = "bug_warrior_x4", delay = 0 } } } } }
	em_inst._budget_mode = true
	em_inst.encounter_difficulty = 10
	em_inst.min_cost = 2
	em_inst._budget_pool = { w_fw }
	em_inst.selected_waves = nil
	em_inst.enemies = { { unit = {}, wave_id = 99, wave_cost = 10 } } -- 模拟场上已有旧波活怪占满预算
	em_inst.disabled = false
	em_inst.encounters_disabled = false
	em_inst.time_since_last_encounter_started = 0.2
	em_inst._start_calls = 0

	CM.apply_mods("k19_force_wave=50")
	B.tick(0.05) -- 首帧登记计时器
	check(B._timers["k19_force_wave"] ~= nil and B._timers["k19_force_wave"].period == 50 and B._timers["k19_force_wave"].host_only == true, "E126 registers host_only 50s timer")

	-- 推进到 48.0s（距触发剩 2.0s）：HUD 应显「增援将至  2.0s」
	B.tick(48.0)
	local fw_hud = {}
	local fw_gui = {
		current_font = "body", ui_scale_user = 1,
		move = function() end, set_ignore_position_scale = function() end, set_current_font = function() end,
		text = function(self, txt) fw_hud[#fw_hud + 1] = txt end,
	}
	registered_hud_fn(fw_gui, 0.016)
	local saw_warn = false
	for _, txt in ipairs(fw_hud) do
		if txt:find("增援将至", 1, true) then saw_warn = true end
	end
	check(saw_warn, "E126 shows 3s HUD warning '增援将至'")

	-- 再推进 2.1s（到 50.1s）：触发 start_encounter，传入队伍中心 (20,30)，并绕过残余预算实际加波
	B.tick(2.1)
	check(em_inst._start_calls == 1 and #em_inst.selected_waves == 1, "E126 triggers start_encounter at 50s despite existing wave cost and short timer")
	check(approx(em_inst.encounter_position.x, 20.0) and approx(em_inst.encounter_position.y, 30.0), "E126 passes latest team_center (20,30) to start_encounter")

	-- 11.2 排队 >= 3 波时跳过
	em_inst.selected_waves = { w_fw, w_fw, w_fw }
	B.tick(50.0)
	check(em_inst._start_calls == 1, "E126 skips when selected_waves >= 3")

	-- 11.3 场上敌人数 >= 上限 - 2（16 - 2 = 14）时跳过；放宽上限到 32 后正常触发
	em_inst.selected_waves = nil
	for i = 1, 14 do FIELD_ENEMIES[{ _alive = true }] = true end
	B.tick(50.0)
	check(em_inst._start_calls == 1, "E126 skips when field enemies (14) >= cap-2 (14)")
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 32
	B.tick(50.0)
	check(em_inst._start_calls == 2, "E126 fires when raised cap=32 leaves room (14 < 30)")
	FIELD_ENEMIES = {}
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 16

	-- 11.4 撤离中照样触发
	mm_inst.is_extracting = true
	em_inst.selected_waves = nil
	B.tick(50.0)
	check(em_inst._start_calls == 3, "E126 still triggers during extraction")
	mm_inst.is_extracting = false

	-- 11.5 客机不触发 start_encounter
	cur_state.is_server = false
	em_inst.selected_waves = nil
	B.tick(50.0)
	check(em_inst._start_calls == 3, "E126 does not trigger start_encounter on client")
	cur_state.is_server = true

	-- 11.6 动态改周期重新登记、改 0 取消、切报复关取消
	CM.apply_mods("k19_force_wave=80")
	B.tick(0.05)
	check(B._timers["k19_force_wave"] ~= nil and B._timers["k19_force_wave"].period == 80, "E126 re-registers timer when period changes 50->80")
	cur_state.generated_level.seed = 10052 -- genocide
	B.tick(0.05)
	check(B._timers["k19_force_wave"] == nil, "E126 cancels timer on genocide map")
	cur_state.generated_level.seed = 10012
	B.tick(0.05)
	check(B._timers["k19_force_wave"] ~= nil, "E126 re-registers on mission map")
	CM.apply_mods("k19_force_wave=0")
	B.tick(0.05)
	check(B._timers["k19_force_wave"] == nil, "E126 cancels timer when set to 0")

	em_inst._budget_mode = false
	em_inst.enemies = {}
	CM.apply_mods("reset")
end

-- ============================================================================
-- 12. 测试 E124 越拖越难（按 mission_time 算 0～6 档、节奏 ×0.85^N、上限 +4×N 封顶 escalate_cap、主客机 HUD、关掉放回）
-- ============================================================================
do
	B.reset_session(false)
	CM.reset_session(false)
	cur_state.generated_level.seed = 10012 -- mission
	cur_state.is_server = true
	pm_inst.patrol_spawn_interval = 10.0
	pm_inst.max_num_patrols = 6
	em_inst.wave_spawn_interval = 2.0
	em_inst.mission_difficulty = 12
	em_inst.encounter_difficulty = 10

	local function get_hud_lines()
		local out = {}
		local gui = {
			current_font = "body", ui_scale_user = 1,
			move = function() end, set_ignore_position_scale = function() end, set_current_font = function() end,
			text = function(self, txt) out[#out + 1] = txt end,
		}
		registered_hud_fn(gui, 0.016)
		return out
	end
	local function has_hud(lines, needle)
		for _, t in ipairs(lines) do
			if t == needle then return true end
		end
		return false
	end

	-- 12.1 预设「越拖越难」：周期 3 分钟、封顶 36
	CM.apply_mods("k19_escalate=3;k19_escalate_cap=36")
	B._mission_elapsed = 100 -- < 180s -> Lv.0
	check(C.k19_escalate_level(cur_state) == 0, "E124 elapsed=100s -> Lv.0")
	check(not has_hud(get_hud_lines(), "威胁等级 Lv.0"), "E124 Lv.0 does not show HUD")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil, "E124 Lv.0 produces empty spawn layer")

	-- 3 min (180s) -> Lv.1: 0.85^1, cap 16+4=20, HUD Lv.1
	B._mission_elapsed = 180
	check(C.k19_escalate_level(cur_state) == 1, "E124 elapsed=180s -> Lv.1")
	local ex1 = C.spawn_pacing_extra(cur_state)
	check(approx(ex1.patrol_interval, 0.85) and approx(ex1.wave_interval, 0.85) and approx(ex1.patrol_max, 1.0), "E124 Lv.1 pacing=0.85")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl ~= nil and SR.ctl.cap == 20, "E124 Lv.1 cap=20")
	check(has_hud(get_hud_lines(), "威胁等级 Lv.1"), "E124 Lv.1 host HUD displays '威胁等级 Lv.1'")

	-- 9 min (540s) -> Lv.3: 0.85^3, cap 16+12=28, 客机也显示 HUD Lv.3
	B._mission_elapsed = 540
	check(C.k19_escalate_level(cur_state) == 3, "E124 elapsed=540s -> Lv.3")
	local ex3 = C.spawn_pacing_extra(cur_state)
	check(approx(ex3.patrol_interval, 0.85 ^ 3) and approx(ex3.wave_interval, 0.85 ^ 3), "E124 Lv.3 pacing=0.85^3")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl.cap == 28, "E124 Lv.3 cap=28")
	cur_state.is_server = false
	check(has_hud(get_hud_lines(), "威胁等级 Lv.3"), "E124 Lv.3 client HUD also displays '威胁等级 Lv.3'")
	cur_state.is_server = true

	-- 30 min (1800s) -> 封顶 Lv.6（0.85^6 ≈ 0.377），上限封顶 k19_escalate_cap=36（16+24=40 -> 36），且不改关卡难度数值
	B._mission_elapsed = 1800
	check(C.k19_escalate_level(cur_state) == 6, "E124 caps strictly at Lv.6")
	local ex6 = C.spawn_pacing_extra(cur_state)
	check(approx(ex6.patrol_interval, 0.85 ^ 6) and approx(ex6.wave_interval, 0.85 ^ 6), "E124 Lv.6 pacing=0.85^6 (~0.38)")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl.cap == 36, "E124 cap clamped to k19_escalate_cap=36")
	check(has_hud(get_hud_lines(), "威胁等级 Lv.6"), "E124 Lv.6 HUD displays '威胁等级 Lv.6'")
	check(em_inst.mission_difficulty == 12 and em_inst.encounter_difficulty == 10, "E124 never mutates mission/encounter difficulty")

	-- 与更高 k19_cap=44 叠用不拉低
	CM.apply_mods("k19_escalate=3;k19_escalate_cap=36;k19_cap=44")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl.cap == 44, "E124 never shrinks a higher k19_cap=44")

	-- 与 custom_modifiers 515/517 叠乘且关掉立刻放回
	CM.apply_mods("k19_escalate=3;k19_escalate_cap=36;patrol_freq=0.5")
	CM.tick(0.05)
	check(approx(pm_inst.patrol_spawn_interval, 10.0 * 0.5 * (0.85 ^ 6)), "E124 stacks with legacy patrol_freq=0.5 without compounding")
	CM.apply_mods("reset")
	C.sync_spawn_layer(cur_state)
	check(SR.ctl == nil and GameSettings.MAX_NUM_ALLOWED_ENEMIES == 16, "E124 reset restores spawn cap to 16")
	check(approx(pm_inst.patrol_spawn_interval, 10.0) and approx(em_inst.wave_spawn_interval, 2.0), "E124 reset restores pacing to original values")
	check(not has_hud(get_hud_lines(), "威胁等级 Lv.6"), "E124 reset hides HUD")

	-- 报复关不生效
	CM.apply_mods("k19_escalate=3;k19_escalate_cap=36")
	cur_state.generated_level.seed = 10052 -- genocide
	check(C.k19_escalate_level(cur_state) == 0, "E124 disabled on genocide map")
	cur_state.generated_level.seed = 10012
	CM.apply_mods("reset")
end

-- ============================================================================
-- 13. 测试 E135 报复关节奏（仅 genocide 房主、首见改 wait/skip+dirty、次见不重复改、gap 每帧钳住、训练关/HellBoxStrong 让位）
-- ============================================================================
do
	B.reset_session(false)
	cur_state.is_server = true
	cur_state.generated_level.seed = 10052 -- genocide
	ObjectiveGenocideComponent._simulate_genocide = true

	-- 13.1 预设「报复关极速高潮」参数：skip=2, gap=1.5, wait=3, cap=32
	CM.apply_mods("k19_gen_skip=2;k19_gen_gap=1.5;k19_gen_wait=3;k19_cap=32")
	C.sync_spawn_layer(cur_state)
	local st1 = { initial_wait_time = 15, current_wave = 0, check_wave_done_timer = 0, dirty = false, queued_wave_groups = {} }
	ObjectiveGenocideComponent:update_masters({ u1 = { state = st1 } }, 0.05)
	check(approx(st1.initial_wait_time, 3.0 - 0.05), "E135 first sight clamps initial_wait_time 15->3 before tick")
	check(st1.current_wave == 2 and st1.dirty == true, "E135 first sight sets current_wave=2 and dirty=true")
	check(GEN_UPD_SNAPSHOT.gmax == 32, "E135 preserves spawn_rules hook_genocide cap=32 chain")

	-- 13.2 第二次见到同一个 st1：不再改 initial_wait_time 与 current_wave，但仍钳 check_wave_done_timer
	st1.initial_wait_time = 0
	st1.current_wave = 0
	st1.dirty = false
	st1.check_wave_done_timer = 0
	ObjectiveGenocideComponent:update_masters({ u1 = { state = st1 } }, 0.05)
	check(st1.current_wave == 0 and st1.dirty == false, "E135 second sight on same state does NOT re-skip current_wave")
	check(approx(st1.check_wave_done_timer, 1.5), "E135 clamps vanilla 5.0 check_wave_done_timer down to gen_gap=1.5")

	-- 13.3 gen_gap=5.0（默认）不再钳住
	CM.apply_mods("k19_gen_skip=0;k19_gen_gap=5.0;k19_gen_wait=15")
	st1.check_wave_done_timer = 0
	ObjectiveGenocideComponent:update_masters({ u1 = { state = st1 } }, 0.05)
	check(approx(st1.check_wave_done_timer, 5.0), "E135 gen_gap=5.0 leaves vanilla 5.0 timer untouched")

	-- 13.4 HellBoxStrong 已标记 _hb_strong 或训练关时让位不重复跳波
	CM.apply_mods("k19_gen_skip=3;k19_gen_gap=1.5;k19_gen_wait=3")
	local st_strong = { initial_wait_time = 15, current_wave = 0, check_wave_done_timer = 0, _hb_strong = true, queued_wave_groups = {} }
	ObjectiveGenocideComponent:update_masters({ u2 = { state = st_strong } }, 0.05)
	check(st_strong.current_wave == 0, "E135 skips wave override when st._hb_strong is set")

	cur_state.is_training = true
	local st_train = { initial_wait_time = 15, current_wave = 0, check_wave_done_timer = 0, queued_wave_groups = {} }
	ObjectiveGenocideComponent:update_masters({ u3 = { state = st_train } }, 0.05)
	check(approx(st_train.initial_wait_time, 15 - 0.05) and st_train.current_wave == 0, "E135 completely inactive on training map (HellBoxStrong wins)")
	cur_state.is_training = false

	-- 13.5 非 genocide 图（mission / provinggrounds_genocide_map）与客机不生效
	cur_state.generated_level.seed = 10092 -- provinggrounds_genocide_map
	local st_pg = { initial_wait_time = 15, current_wave = 0, check_wave_done_timer = 0, queued_wave_groups = {} }
	ObjectiveGenocideComponent:update_masters({ u4 = { state = st_pg } }, 0.05)
	check(approx(st_pg.initial_wait_time, 15 - 0.05) and st_pg.current_wave == 0, "E135 does not run on provinggrounds_genocide_map")

	cur_state.generated_level.seed = 10052 -- genocide
	cur_state.is_server = false
	local st_cli = { initial_wait_time = 15, current_wave = 0, check_wave_done_timer = 0, queued_wave_groups = {} }
	ObjectiveGenocideComponent:update_masters({ u5 = { state = st_cli } }, 0.05)
	check(approx(st_cli.initial_wait_time, 15 - 0.05) and st_cli.current_wave == 0, "E135 does not run on client")
	cur_state.is_server = true

	-- 13.6 抛错原样上抛；reset_session 清空 _k19_gen_seen
	ObjectiveGenocideComponent._force_gen_err = true
	local ok_ge = pcall(ObjectiveGenocideComponent.update_masters, ObjectiveGenocideComponent, { u1 = { state = st1 } }, 0.05)
	ObjectiveGenocideComponent._force_gen_err = false
	check(ok_ge == false, "E135 propagates original error")

	B.reset_session(false)
	st1.initial_wait_time = 15
	st1.current_wave = 0
	st1.dirty = false
	ObjectiveGenocideComponent:update_masters({ u1 = { state = st1 } }, 0.05)
	check(st1.current_wave == 3, "reset_session clears _k19_gen_seen so next session processes new state")

	ObjectiveGenocideComponent._simulate_genocide = false
	cur_state.generated_level.seed = 10012
	CM.apply_mods("reset")
	C.sync_spawn_layer(cur_state)
end

-- ============================================================================
-- 14. 测试 E136 任务点驻军单只精英首领（unit_paths 校验、count==1 随机起点、刷 0 不标 done、3s 重试最多 10 次）+ 3 个组合预设
-- ============================================================================
do
	-- 14.1 核验三族 elite 池全部路径都在原版 lua__generated__unit_paths.lua 中且不含 Boss
	local up_file = io.open("P:/Claude/Helldivers/mod/lua_src/lua__generated__unit_paths.lua", "r")
	local valid_paths = {}
	if up_file then
		local txt = up_file:read("*a")
		up_file:close()
		for p in txt:gmatch('"([^"]+)"') do valid_paths[p] = true end
	end
	for race, list in pairs(C.K19_ELITE_LEADERS) do
		check(#list >= 2 and #list <= 3, "E136 C.K19_ELITE_LEADERS[" .. race .. "] has 2-3 giant elites")
		for _, p in ipairs(list) do
			check(valid_paths[p] == true, "E136 elite path exists in vanilla unit_paths: " .. p)
			check(p:find("boss", 1, true) == nil, "E136 elite path excludes boss: " .. p)
		end
	end

	-- 14.2 通过 safe_spawn_ring 实测三族 style="elite"、count=1 刷出路径全部合法且随机分布（不再总选 pool[1]）
	cur_state.is_server = true
	cur_state.generated_level.seed = 10012 -- mission
	FIELD_ENEMIES = {}
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 16
	math.randomseed(42)
	for _, race in ipairs({ "bugs", "cyborgs", "illuminates" }) do
		cur_state.generated_level.enemy = race
		local seen = {}
		local distinct = 0
		for _ = 1, 30 do
			QUEUE_SPAWN_LOG = {}
			local n = CM.safe_spawn_ring(cur_state, Vector3(20, 30, 0), 1, "elite", 4, 14)
			check(n == 1 and #QUEUE_SPAWN_LOG == 1, "E136 safe_spawn_ring " .. race .. " spawns 1 elite")
			local p = QUEUE_SPAWN_LOG[1].path
			check(valid_paths[p] == true and p:find("boss", 1, true) == nil, "E136 spawned " .. race .. " elite in unit_paths & not boss: " .. tostring(p))
			if not seen[p] then
				seen[p] = true
				distinct = distinct + 1
			end
		end
		check(distinct >= 2, "E136 count=1 randomizes start offset across " .. race .. " elite pool (saw " .. tostring(distinct) .. " distinct)")
	end
	cur_state.generated_level.enemy = "bugs"

	-- 14.3 驻军刷 0 只不标 done、3 秒后重试、空出名额后成功标 done
	B.reset_session(false)
	CM.reset_session(false)
	CM.apply_mods("garrison_mode=approach;garrison_count=1;garrison_style=elite;garrison_radius=28")
	mm_inst.objectives = {
		{ name = "mission_objective_capture", state = "pending", position = { { x = 15, y = 20, z = 0 } } }, -- 距 p1(10,20) = 5m <= 28m
	}
	-- 先填满 16 只怪 -> room=0 -> safe_spawn_ring 返回 0
	FIELD_ENEMIES = {}
	for i = 1, 16 do FIELD_ENEMIES[{ _alive = true }] = true end
	QUEUE_SPAWN_LOG = {}
	B._mission_elapsed = 3.05
	CM.tick(0.05) -- 首次尝试（t=3.05）返回 0
	check(#QUEUE_SPAWN_LOG == 0 and CM.garrison_done[1] ~= true, "E136 garrison does NOT mark done when safe_spawn_ring returns 0")
	check(type(CM.garrison_retry[1]) == "table" and CM.garrison_retry[1].tries == 1, "E136 garrison schedules retry #1")

	-- 1.5s 后（未满 3s）不提前重试（即便此时清空怪）
	FIELD_ENEMIES = {}
	B._mission_elapsed = 4.55
	CM.tick(1.5)
	check(#QUEUE_SPAWN_LOG == 0 and CM.garrison_done[1] ~= true, "E136 garrison waits full 3s before retrying")

	-- 再过 1.6s（满 3s）：重试成功刷出 1 只精英首领并标 done=true，之后不再重刷
	B._mission_elapsed = 6.15
	CM.tick(1.6)
	check(#QUEUE_SPAWN_LOG == 1 and CM.garrison_done[1] == true and CM.garrison_retry[1] == nil, "E136 garrison succeeds on 3s retry and marks done=true")
	B._mission_elapsed = 11.15
	CM.tick(5.0)
	check(#QUEUE_SPAWN_LOG == 1, "E136 garrison does not spawn again after done=true")

	-- 14.4 同一个点最多重试 10 次（1 初始 + 10 重试 = 11 次），且始终不标 done
	B.reset_session(false)
	CM.reset_session(false)
	FIELD_ENEMIES = {}
	for i = 1, 16 do FIELD_ENEMIES[{ _alive = true }] = true end
	B._mission_elapsed = 3.05
	CM.tick(0.05) -- initial -> tries=1
	for r = 1, 10 do
		B._mission_elapsed = B._mission_elapsed + 3.1
		CM.tick(3.1) -- retries 1..10 -> tries=2..11
	end
	check(type(CM.garrison_retry[1]) == "table" and CM.garrison_retry[1].tries == 11 and CM.garrison_done[1] ~= true, "E136 garrison caps at 10 retries (tries=11) without marking done")
	-- 第 11 次重试（超限）被拦截：即便清空怪也不再刷
	FIELD_ENEMIES = {}
	QUEUE_SPAWN_LOG = {}
	B._mission_elapsed = B._mission_elapsed + 5.0
	CM.tick(5.0)
	check(#QUEUE_SPAWN_LOG == 0 and CM.garrison_done[1] ~= true, "E136 garrison stops retrying after 10 retries")

	-- 报复关照旧触发任务点驻军（老卡 500～503 原有行为，开发助手审查改回：1.6 节未要求限图）
	B.reset_session(false)
	CM.reset_session(false)
	cur_state.generated_level.seed = 10052 -- genocide
	FIELD_ENEMIES = {}
	QUEUE_SPAWN_LOG = {}
	B._mission_elapsed = 4.0
	CM.tick(0.05)
	check(#QUEUE_SPAWN_LOG > 0 and CM.garrison_done[1] == true, "E136 garrison keeps legacy behavior on genocide map")
	cur_state.generated_level.seed = 10012

	-- 14.5 三个组合预设核验（寂静地图 #207 / 首领看守 #211 / 纯波次 #206）
	-- (a) 寂静地图 #207：k19_patrol_mode=quiet + garrison_mode=approach
	B.reset_session(false)
	CM.reset_session(false)
	CM.apply_mods("reset")
	CM.apply_mods("k19_patrol_mode=quiet;garrison_mode=approach")
	check(C.p("k19_patrol_mode", "vanilla") == "quiet" and C.p("garrison_mode", "off") == "approach", "preset #207 quiet_map params read cleanly")
	mm_inst.is_extracting = false
	C.step_k19_patrol_mode(cur_state)
	check(pm_inst.patrols_disabled == true, "preset #207 disables patrols before extraction")

	-- (b) 首领看守 #211：garrison_mode=approach + garrison_count=1 + garrison_style=elite
	CM.apply_mods("reset")
	CM.apply_mods("garrison_mode=approach;garrison_count=1;garrison_style=elite")
	check(C.p("garrison_mode", "off") == "approach" and C.num("garrison_count", 12, 1, 30) == 1 and C.p("garrison_style", "mixed") == "elite", "preset #211 boss_guard params read cleanly")
	QUEUE_SPAWN_LOG = {}
	B._mission_elapsed = 3.05
	CM.tick(0.05)
	check(#QUEUE_SPAWN_LOG == 1 and valid_paths[QUEUE_SPAWN_LOG[1].path] == true and CM.garrison_done[1] == true, "preset #211 spawns 1 valid elite leader on approach")

	-- (c) 纯波次 #206：k19_patrol_mode=off + k19_force_wave=50
	B.reset_session(false)
	CM.apply_mods("reset")
	CM.apply_mods("k19_patrol_mode=off;k19_force_wave=50")
	check(C.p("k19_patrol_mode", "vanilla") == "off" and C.num("k19_force_wave", 0, 0, 120) == 50, "preset #206 pure_waves params read cleanly")
	B.tick(0.05)
	check(pm_inst.patrols_disabled == true and B._timers["k19_force_wave"] ~= nil and B._timers["k19_force_wave"].period == 50, "preset #206 disables patrols and arms 50s force wave")

	CM.apply_mods("reset")
	B.reset_session(true)
	C._spawn_rand_override = nil
end

print(string.format("HELLBOX_SPAWN_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
