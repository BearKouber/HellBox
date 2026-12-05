-- 离线校验：HellBox 批次 6 D+E 部分（1.7 任务公共底子 + K20 全部 8 项 + K21 全部 8 项 + K22 全部 5 项 + D 审查小修）
-- 用法：luajit.exe tools/hellbox_mission_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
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
-- 1. 静态检查：hellbox_controls_mission.lua 严禁顶层 return / 顶层 local，且白名单路径均在原版 unit_paths 中
-- ============================================================================
do
	local fh = io.open("mod/src/hellbox_controls_mission.lua", "rb")
	check(fh ~= nil, "S0.1 能打开 mod/src/hellbox_controls_mission.lua")
	if fh then
		local txt = fh:read("*a")
		fh:close()
		check(txt:sub(1, 3) ~= "\239\187\191", "S0.2 无 UTF-8 BOM")
		check(txt:find("\r\n", 1, true) == nil, "S0.3 纯 LF 换行")
		local first_code = nil
		for line in (txt .. "\n"):gmatch("([^\n]*)\n") do
			local trimmed = line:match("^%s*(.-)%s*$")
			if trimmed ~= "" and trimmed:sub(1, 2) ~= "--" then
				first_code = trimmed
				break
			end
		end
		check(first_code == "do", "S0.4 首个代码行是 do 块包裹")
		-- 粗检顶层（无缩进）不能有 local / return
		local has_top_local, has_top_return = false, false
		for line in (txt .. "\n"):gmatch("([^\n]*)\n") do
			if line:match("^local%s+") then has_top_local = true end
			if line:match("^return%f[%W]") then has_top_return = true end
		end
		check(not has_top_local, "S0.5 无顶层 local")
		check(not has_top_return, "S0.6 无顶层 return")
	end
end

-- ============================================================================
-- 2. 公共假环境（屏蔽真实 APPDATA；各任务组件类延后定义以验证踩坑 #1 #8 晚到补装）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 100.0
local CAN_GET_FN = function(kind, path) return true end

Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function(kind, path) return CAN_GET_FN(kind, path) end,
}
REAL_TIME_DT = 0.05
ENGINE_DT = 0.05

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
	down = function() return setmetatable({ x = 0, y = 0, z = -1 }, vec3_mt) end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
	normalize = function(v)
		local l = math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
		if l < 1e-6 then return Vector3(0, 0, 0) end
		return Vector3((v.x or 0) / l, (v.y or 0) / l, (v.z or 0) / l)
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
Quaternion = setmetatable({
	identity = function() return { angle = 0 } end,
}, {
	__call = function(_, axis, angle) return { axis = axis, angle = angle } end,
})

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
	level = function(u) return type(u) == "table" and u._level or nil end,
	get_data = function(u, k) return type(u) == "table" and type(u._data) == "table" and u._data[k] or nil end,
	has_data = function(u, k) return type(u) == "table" and type(u._data) == "table" and u._data[k] ~= nil end,
	is_a = function(u, path) return type(u) == "table" and u._path == path end,
}

Actor = {
	unit = function(a) return type(a) == "table" and a.unit or a end,
}

LuaSettingsManager = {
	get_settings_by_unit = function(_, u)
		return type(u) == "table" and u._settings or nil
	end,
}

local HEALTH_CMDS = {}
EntityAux = {
	has_component = function(u, c) return type(u) == "table" and type(u._comps) == "table" and u._comps[c] == true end,
	has_component_master = function(u, c) return type(u) == "table" and type(u._mstates) == "table" and u._mstates[c] ~= nil end,
	state = function(u, c) return type(u) == "table" and type(u._states) == "table" and u._states[c] or nil end,
	state_master = function(u, c) return type(u) == "table" and type(u._mstates) == "table" and u._mstates[c] or nil end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
	go_id = function(u) return type(u) == "table" and u._go_id or nil end,
	queue_command_master = function(u, comp, cmd, val)
		HEALTH_CMDS[#HEALTH_CMDS + 1] = { u = u, comp = comp, cmd = cmd, val = val }
		if comp == "health" and cmd == "set_health_decay" then
			local ms = type(u) == "table" and type(u._mstates) == "table" and u._mstates.health or nil
			if type(ms) == "table" then
				local hi = ms.health_info or (u._settings and u._settings.health_info) or {}
				ms.hitpoints_decay = val or hi.health_decay or 0
			end
		end
	end,
}

GameSettings = {
	MAX_NUM_ALLOWED_ENEMIES = 16,
}

DifficultySettings = {
	mission_type_lookup = { "mission", "boss", "genocide", "provinggrounds", "provinggrounds_genocide_map" },
	get_mission_type = function(seed)
		if seed == 100 then return "mission" end
		if seed == 200 then return "genocide" end
		if seed == 300 then return "boss" end
		return "mission"
	end,
}

EffectSettings = {
	airstrike = {
		default = {
			particle = "effects/surface_effects/airstrike_default",
			audio = "game_airstrike_explosion",
		},
	},
}

World = {
	physics_world = function(w) return w and w._pw or {} end,
}

local RAYCAST_FN = function(pw, from, dir, len, mode, k, filt)
	return true, Vector3(from.x, from.y, 0), 20, Vector3(0, 0, 1), { unit = { _data = { surface_properties = "dirt" } } }
end
PhysicsWorld = {
	immediate_raycast = function(pw, from, dir, len, mode, k, filt)
		return RAYCAST_FN(pw, from, dir, len, mode, k, filt)
	end,
}

local PKG_ONLINE = true
WorldManager = { update = function(self, dt) end }
local CUR_STATE_NAME = "game"
local CUR_STATE = nil
Boot = {
	package_manager = {
		is_package_online = function(_, pkg) return PKG_ONLINE end,
	},
	state_machine = {
		get_current_state_name = function() return CUR_STATE_NAME end,
		get_current_state = function() return CUR_STATE end,
	},
}

-- 加载模块（按 build.py 顺序）
assert(loadfile("mod/src/hellbox_bus.lua"))()
assert(loadfile("mod/src/custom_modifiers.lua"))()
assert(loadfile("mod/src/hellbox_controls.lua"))()
assert(loadfile("mod/src/hellbox_controls_enemy.lua"))()
assert(loadfile("mod/src/hellbox_controls_spawn.lua"))()
assert(loadfile("mod/src/hellbox_controls_mission.lua"))()

local B = HellBoxBus
local C = HellBoxControls
local CM = CustomModifiersMod

check(type(C.mission_fail) == "function", "0.1 C.mission_fail 已导出")
check(type(C.add_extract_gate) == "function", "0.2 C.add_extract_gate 已导出")
check(type(C.extract_phase) == "function", "0.3 C.extract_phase 已导出")
check(type(C.spawn_tracked) == "function", "0.4 C.spawn_tracked 已导出")
check(type(C.is_wild_mine) == "function", "0.5 C.is_wild_mine 已导出")

-- 参数切换辅助
local function set_params(tbl)
	local parts = {}
	for k, v in pairs(tbl or {}) do
		if type(v) == "boolean" then
			parts[#parts + 1] = k .. "=" .. (v and "1" or "0")
		else
			parts[#parts + 1] = k .. "=" .. tostring(v)
		end
	end
	if #parts == 0 then
		CM.apply_mods("reset")
	else
		CM.apply_mods(table.concat(parts, ";"))
	end
end

-- HUD 行采集辅助
local function collect_hud_lines(state)
	local out = {}
	for _, p in pairs(B._hud_providers or {}) do
		local ok, res = pcall(p.fn, state, SIM_TIME)
		if ok and type(res) == "table" then
			for _, item in ipairs(res) do
				out[#out + 1] = item[1]
			end
		end
	end
	return out
end

local function has_hud_text(state, needle)
	for _, txt in ipairs(collect_hud_lines(state)) do
		if type(txt) == "string" and txt:find(needle, 1, true) then
			return true
		end
	end
	return false
end

-- 假状态工厂
local function make_state(opts)
	opts = opts or {}
	local slaves = opts.slaves or {}
	local masters = opts.masters or {}
	local comps = opts.components or {}
	local spawn_calls = {}
	local entity_spawn_calls = {}
	local exp_calls = {}
	local abort_calls = 0
	local st
	st = {
		is_server = opts.is_server ~= false,
		is_training = opts.is_training == true,
		game_state = opts.game_state or "ingame",
		abort_mission = false,
		mission_seed = opts.seed or 100,
		respawn_position = { x = opts.spawn_x or 10, y = opts.spawn_y or 10, z = 0 },
		generated_level = opts.no_gl and nil or {
			seed = opts.seed or 100,
			enemy = opts.enemy or "bugs",
			enemy_package_name = "resource_packages/race_" .. (opts.enemy or "bugs"),
			get_size = function() return opts.gw or 10, opts.gh or 10 end,
			is_position_on_level = function(_, p) return p.x >= 0 and p.y >= 0 and p.x <= 264 and p.y <= 264 end,
			get_closest_position_on_level = function(_, p)
				return Vector3(math.clamp(p.x, 12, 250), math.clamp(p.y, 12, 250), 0)
			end,
		},
		world_proxy = {
			get_world = function() return { _pw = {} } end,
			get_physics_world = function() return {} end,
		},
		players = opts.players or {},
		mission_manager = {
			is_extracting = false,
			extraction_done = false,
			mission_completed = false,
			get_is_extracting = function(self) return self.is_extracting end,
			get_extraction_done = function(self) return self.extraction_done end,
			get_mission_completed = function(self) return self.mission_completed end,
		},
		entity_manager = {
			components = comps,
			component_name_to_contexts = opts.ctx_groups or {},
			get_slave_entities = function(_, comp) return slaves[comp] or {} end,
			get_master_entities = function(_, comp) return masters[comp] or {} end,
		},
		spawn_manager = {
			queue_spawn = function(_, path, pos, rot, cb, ...)
				local args = { ... }
				spawn_calls[#spawn_calls + 1] = { path = path, pos = pos, rot = rot, cb = cb, args = args }
				if opts.on_queue_spawn then
					opts.on_queue_spawn(path, pos, rot, cb, args)
				end
			end,
		},
		entity_spawner = {
			spawn_entity = function(_, path, pos, rot, owner, init_data)
				local mu = {
					_alive = true,
					_path = path,
					_comps = { mine = true },
					_states = { mine = { owner_unit = init_data and init_data.owner_unit or nil } },
					_mstates = { mine = { owner_unit = init_data and init_data.owner_unit or nil } },
					x = pos.x,
					y = pos.y,
					z = pos.z,
				}
				entity_spawn_calls[#entity_spawn_calls + 1] = { unit = mu, path = path, pos = pos, rot = rot, owner = owner, init_data = init_data }
				slaves.mine = slaves.mine or {}
				slaves.mine[mu] = { state = mu._states.mine }
				return mu
			end,
		},
		explosion_manager = {
			do_explosion = function(self, inst, pos_box, info, att, own)
				exp_calls[#exp_calls + 1] = { inst = inst, pos_box = pos_box, info = info, att = att, own = own }
			end,
		},
		do_abort_mission = function(self)
			abort_calls = abort_calls + 1
			self.abort_mission = true
		end,
		_slaves = slaves,
		_masters = masters,
		_spawn_calls = spawn_calls,
		_entity_spawn_calls = entity_spawn_calls,
		_exp_calls = exp_calls,
		_get_abort_calls = function() return abort_calls end,
	}
	return st
end

local function make_unit(opts)
	opts = opts or {}
	local u = {
		_alive = opts.alive ~= false,
		_owned = opts.owned ~= false,
		_path = opts.path,
		_level = opts.level,
		_data = opts.data or (opts.path and { settings_path = opts.path } or {}),
		_settings = opts.settings or (opts.path and { unit_path = opts.path, health_info = opts.health_info, enemy_info = opts.enemy_info } or {}),
		_comps = opts.comps or {},
		_states = opts.states or {},
		_mstates = opts.mstates or {},
		_go_id = opts.go_id,
		x = opts.x or 0,
		y = opts.y or 0,
		z = opts.z or 0,
	}
	return u
end

local function make_player_entry(av)
	return {
		player_go = {
			exists = function() return true end,
			get = function(_, k) if k == "avatar_unit" then return av end return nil end,
		},
	}
end

-- 延后定义被包装的引擎类表，验证踩坑 #1 #8 晚到补装
StateGame = {
	on_enter = function(self)
		if self._on_enter_body then self._on_enter_body(self) end
	end,
}

ObjectiveExtractLZComponent = {
	pre_update = function(self, dt)
		self.was_all_objectives_complete = self.all_objectives_complete == true
		self.all_objectives_complete = self._raw_all_done == true
		self.objective_data.state = self.all_objectives_complete and "pending" or "hidden"
	end,
}

ObjectiveInteractObjectComponent = {
	update_masters = function(self, entities, dt)
		if self._throw then error("interact_boom") end
		for u, ctx in pairs(entities) do
			local st = ctx.state
			if st.mission_state == "pending" and (st.event_duration or 0) <= 0 and st.current_stage and st.current_stage.interact_type == "countdown" then
				if st.event_countdown == nil then
					st.event_countdown = st.current_stage.event_countdown - (st.progress or 0)
				end
				st.event_countdown = st.event_countdown - REAL_TIME_DT
				st.progress = math.floor(st.current_stage.event_countdown - st.event_countdown)
				st.dirty = true
			end
		end
	end,
}

InteractUtility = {
	modify_random_combo_inputs = function(randomizer, combo)
		for i, v in ipairs(combo) do
			if v == "random" then
				local r = randomizer:random(0, 3)
				if r == 0 then combo[i] = "left"
				elseif r == 1 then combo[i] = "up"
				elseif r == 2 then combo[i] = "right"
				else combo[i] = "down" end
			end
		end
	end,
}

HiddenSweepObjectComponent = {
	setup_master = function(self, u, ctx)
		if self._throw then error("sweep_boom") end
		InteractUtility.modify_random_combo_inputs(ctx.state.randomizer, ctx.state.combo)
	end,
	update_slaves = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			if not ctx.state.randomizer then
				ctx.state.randomizer = ctx.state._make_rand()
				InteractUtility.modify_random_combo_inputs(ctx.state.randomizer, ctx.state.combo)
			end
		end
	end,
}

ObjectiveCarryObjectComponent = {
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			if st.mission_state == "pending" then
				if st.had_carrier and not Unit.alive(st.carrier) then
					st.had_carrier = false
					st.complete_check_timer = 0
					if st._deliver_on_drop then
						st.mission_state = "complete"
						st.drop_off_unit = st._deliver_target or {}
						st.pickup_state = 1
					end
				end
			end
			if (u.z or 0) < -1 and not Unit.alive(st.carrier) then
				st.mission_state = "failed"
			end
		end
	end,
}

local MINE_OVERLAP_CALLS = {}
MineComponent = {
	setup_slave = function(self, u, ctx) end,
	update_slaves = function(self, entities, dt) end,
	overlap_callback = function(self, user_data, actors)
		MINE_OVERLAP_CALLS[#MINE_OVERLAP_CALLS + 1] = { user_data = user_data, actors = actors }
	end,
}

local CALC_MOVEMENT_CALLS = {}
EnemyHelper = {
	calculate_movement = function(helper, dir, speed, steer, flock, vel, dt)
		CALC_MOVEMENT_CALLS[#CALC_MOVEMENT_CALLS + 1] = { helper = helper, dir = dir, speed = speed }
		return dir, speed, 0
	end,
}

EnemyComponent = {
	update_masters = function(self, entities, dt)
		if self._throw then error("enemy_boom") end
		for u, ctx in pairs(entities) do
			local st = ctx.state
			local dir = Vector3Aux.unbox(st.wanted_movement)
			local slow = st.mover_state and st.mover_state.slow_multiplier or 1
			EnemyHelper.calculate_movement(st.enemy_helper, dir, (st.wanted_speed or 0) * slow, Vector3.zero(), Vector3.zero(), Vector3.zero(), dt)
		end
	end,
}

ExplosionManager = {
	do_explosion = function(self, inst, pos_box, info, att, own)
		if self._calls then
			self._calls[#self._calls + 1] = { inst = inst, pos_box = pos_box, info = info, att = att, own = own }
		end
	end,
}

local HC_DMG_CALLS = {}
HealthComponent = {
	command_master = function(self, unit, ctx, cmd, data)
		HC_DMG_CALLS[#HC_DMG_CALLS + 1] = { unit = unit, cmd = cmd, data = data }
	end,
	calculate_damage = function(unit, power) return power or 0, 0, false end,
}

-- 触发一次 tick 让所有模块晚到补装钩子
CUR_STATE = make_state()
B.tick(0.05)
-- custom_modifiers 通过 WorldManager.update 或直接调 CM.install_hooks 补装
WorldManager.update(WorldManager, 0.05)

check(rawget(StateGame, "_hb_ctl_mission_enter") == true, "1.1 晚到补装 StateGame.on_enter")
check(rawget(ObjectiveExtractLZComponent, "_hb_ctl_extract_gate") == true, "1.2 晚到补装 ObjectiveExtractLZComponent.pre_update")
check(rawget(ObjectiveInteractObjectComponent, "_hb_ctl_interact_speed") == true, "1.3 晚到补装 ObjectiveInteractObjectComponent.update_masters")
check(rawget(HiddenSweepObjectComponent, "_hb_ctl_sweep_tag") == true, "1.4 晚到补装 HiddenSweepObjectComponent")
check(rawget(InteractUtility, "_hb_ctl_code_len") == true, "1.5 晚到补装 InteractUtility.modify_random_combo_inputs")
check(rawget(ObjectiveCarryObjectComponent, "_hb_ctl_carry_shock") == true, "1.6 晚到补装 ObjectiveCarryObjectComponent.update_masters")
check(rawget(MineComponent, "_hb_ctl_wild_mine_track") == true, "1.7 晚到补装 MineComponent")
check(rawget(EnemyComponent, "_hb_ctl_k20_flee_dir") == true, "1.8 晚到补装 EnemyComponent.update_masters (flee_dir)")
check(rawget(EnemyComponent, "_hb_ctl_enemy_speed") == true, "1.9 同时保证内层 EnemyComponent.update_masters (enemy_speed)")
check(rawget(ExplosionManager, "_hb_cmod_exp") == true, "1.9a custom_modifiers ExplosionManager 包装已装上")
check(rawget(MineComponent, "_hb_cmod_mine") == true, "1.9b custom_modifiers MineComponent 包装已装上")
check(rawget(HealthComponent, "_hb_cmod_wrapped") == true, "1.9c custom_modifiers HealthComponent 包装已装上")

local log_before = #LOGS
C.install_mission_hooks()
check(#LOGS == log_before, "1.10 幂等补装不重复写装上日志")

-- ============================================================================
-- 3. 测试 1.7.1 判负（C.mission_fail）
-- ============================================================================
do
	-- 3.1 客机不判负
	local st_guest = make_state({ is_server = false })
	CUR_STATE = st_guest
	B.reset_session(false)
	local ok_g = C.mission_fail(st_guest, "测试客机")
	check(ok_g == false, "3.1 客机调 mission_fail 返回 false")
	check(not has_hud_text(st_guest, "测试客机"), "3.2 客机不显示判负红字")
	SIM_TIME = SIM_TIME + 5.0
	C.tick_mission(st_guest, 0.05)
	check(st_guest._get_abort_calls() == 0, "3.3 客机 5 秒后仍不调 do_abort_mission")

	-- 3.2 房主判负：2.5 秒内不调，满 2.5 秒只调一次
	local st_host = make_state({ is_server = true })
	CUR_STATE = st_host
	B.reset_session(false)
	local t0 = SIM_TIME
	check(C.mission_fail(st_host, "阵亡超限") == true, "3.4 房主调 mission_fail 返回 true")
	check(C.mission_fail(st_host, "重复触发") == false, "3.5 同一局重复调 mission_fail 返回 false")
	check(has_hud_text(st_host, "铁律判负：阵亡超限"), "3.6 触发后立即显示红字 HUD")
	SIM_TIME = t0 + 2.4
	C.tick_mission(st_host, 0.05)
	check(st_host._get_abort_calls() == 0, "3.7 2.4 秒时还没调 do_abort_mission")
	SIM_TIME = t0 + 2.51
	C.tick_mission(st_host, 0.05)
	check(st_host._get_abort_calls() == 1, "3.8 满 2.5 秒后调用 do_abort_mission")
	SIM_TIME = t0 + 6.0
	C.tick_mission(st_host, 0.05)
	check(st_host._get_abort_calls() == 1, "3.9 后续帧只调一次 do_abort_mission")
	check(C.mission_fail(st_host, "结束后再触发") == false, "3.10 已判过后再调返回 false")

	-- 3.3 中途撤离成功取消判负
	local st_win = make_state({ is_server = true })
	CUR_STATE = st_win
	B.reset_session(false)
	t0 = SIM_TIME
	check(C.mission_fail(st_win, "超时") == true, "3.11 撤离前触发判负")
	SIM_TIME = t0 + 1.0
	st_win.mission_manager.mission_completed = true
	C.tick_mission(st_win, 0.05)
	SIM_TIME = t0 + 4.0
	C.tick_mission(st_win, 0.05)
	check(st_win._get_abort_calls() == 0, "3.12 中途撤离成功取消判负不调 do_abort_mission")
	check(not has_hud_text(st_win, "铁律判负"), "3.13 取消后清掉判负红字")

	-- 3.4 已经撤离结束 / game_over 后不再判负
	local st_done = make_state({ is_server = true })
	st_done.mission_manager.extraction_done = true
	CUR_STATE = st_done
	B.reset_session(false)
	check(C.mission_fail(st_done, "撤离后") == false, "3.14 extraction_done 后不判负")
	st_done.mission_manager.extraction_done = false
	st_done.game_state = "game_over"
	check(C.mission_fail(st_done, "game_over") == false, "3.15 game_state==game_over 后不判负")
end

-- ============================================================================
-- 4. 测试 1.7.2 & 1.7.3 撤离状态与撤离门槛
-- ============================================================================
do
	local lz_unit = make_unit({ x = 50, y = 60 })
	local lz_st = { shuttle_state = 0 }
	local st = make_state({
		slaves = { objective_extract_lz = { [lz_unit] = { state = lz_st } } },
		masters = { objective_extract_lz = { [lz_unit] = { state = lz_st } } },
	})
	CUR_STATE = st
	B.reset_session(false)

	check(C.extract_phase(st) == "none", "4.1 shuttle_state=0 -> none")
	lz_st.shuttle_state = 1
	check(C.extract_phase(st) == "beacon", "4.2 shuttle_state=1 未倒计时 -> beacon")
	st.mission_manager.is_extracting = true
	check(C.extract_phase(st) == "countdown", "4.3 shuttle_state=1 + is_extracting -> countdown")
	st.mission_manager.is_extracting = false
	lz_st.shuttle_state = 2
	check(C.extract_phase(st) == "countdown", "4.4 shuttle_state=2 -> countdown")
	for _, s_val in ipairs({ 3, 4, 5 }) do
		lz_st.shuttle_state = s_val
		check(C.extract_phase(st) == "shuttle", "4.5 shuttle_state=" .. s_val .. " -> shuttle")
	end
	lz_st.shuttle_state = 6
	check(C.extract_phase(st) == "boarding", "4.6 shuttle_state=6 -> boarding")
	lz_st.shuttle_state = 7
	check(C.extract_phase(st) == "gone", "4.7 shuttle_state=7 -> gone")
	lz_st.shuttle_state = 0
	st.mission_manager.extraction_done = true
	check(C.extract_phase(st) == "gone", "4.8 extraction_done -> gone")

	-- 撤离门槛拦住 -> 放行那一帧原版能投信标 -> 撤离开始后不再拦
	st.mission_manager.extraction_done = false
	lz_st.shuttle_state = 0
	local gate_pass = false
	C.add_extract_gate("test_samples", function()
		if not gate_pass then return false, "撤离未解锁：样本 3/8" end
		return true
	end)
	local lz_comp = setmetatable({
		_raw_all_done = true,
		all_objectives_complete = false,
		was_all_objectives_complete = false,
		objective_data = { state = "hidden" },
	}, { __index = ObjectiveExtractLZComponent })

	lz_comp:pre_update(0.05)
	check(lz_comp.all_objectives_complete == false, "4.9 门槛未过时 all_objectives_complete 改回 false")
	check(lz_comp.objective_data.state == "hidden", "4.10 门槛未过时 objective_data.state == hidden")
	check(has_hud_text(st, "撤离未解锁：样本 3/8"), "4.11 HUD 显示撤离门槛提示")
	check(C._extract_raw_all_done == true, "4.12 保留原版 raw_all_done 标记供 E 部分复用")

	-- 门槛放行那一帧：was=false, all=true -> 原版 update_masters 投信标边沿自然触发
	gate_pass = true
	lz_comp:pre_update(0.05)
	check(lz_comp.was_all_objectives_complete == false, "4.13 放行帧 was_all_objectives_complete == false")
	check(lz_comp.all_objectives_complete == true, "4.14 放行帧 all_objectives_complete == true")
	check(lz_comp.objective_data.state == "pending", "4.15 放行帧 objective_data.state == pending")
	check(not has_hud_text(st, "撤离未解锁"), "4.16 放行后清空 HUD 提示")

	-- 撤离开始后（shuttle_state >= 1），即使门槛变回 false 也不再拦
	lz_st.shuttle_state = 1
	gate_pass = false
	lz_comp:pre_update(0.05)
	check(lz_comp.all_objectives_complete == true, "4.17 撤离已开始后门槛不再拦")

	-- 注销测试门控
	C.add_extract_gate("test_samples", nil)
end

-- ============================================================================
-- 5. 测试 1.7.4 追踪刷怪（C.spawn_tracked）
-- ============================================================================
do
	local spawned_units = {}
	local fail_count = 0
	local fake_u = make_unit({ path = "characters/bug_tank/bug_tank_heavy" })
	local st = make_state({
		is_server = true,
		on_queue_spawn = function(path, pos, rot, cb)
			cb:on_entity_spawned(fake_u)
		end,
	})
	CUR_STATE = st

	-- 5.1 客机拒绝刷
	st.is_server = false
	check(C.spawn_tracked(st, "characters/bug_tank/bug_tank_heavy", Vector3(20, 30, 0)) == false, "5.1 客机不刷")
	check(#st._spawn_calls == 0, "5.2 客机 queue_spawn 0 次")
	st.is_server = true

	-- 5.2 can_get=false 不刷
	CAN_GET_FN = function() return false end
	check(C.spawn_tracked(st, "characters/bug_tank/bug_tank_heavy", Vector3(20, 30, 0)) == false, "5.3 can_get=false 不刷")
	CAN_GET_FN = function() return true end

	-- 5.3 阵营包 offline 不刷
	PKG_ONLINE = false
	check(C.spawn_tracked(st, "characters/bug_tank/bug_tank_heavy", Vector3(20, 30, 0)) == false, "5.4 阵营包 offline 不刷")
	PKG_ONLINE = true

	-- 5.4 同屏上限拦住
	st._slaves.enemy = {}
	GameSettings.MAX_NUM_ALLOWED_ENEMIES = 16
	for i = 1, 16 do
		st._slaves.enemy[make_unit({ comps = { enemy = true }, states = { health = { hitpoints = 100, max_hitpoints = 100, is_dead = false } } })] = {}
	end
	check(C.spawn_tracked(st, "characters/bug_tank/bug_tank_heavy", Vector3(20, 30, 0)) == false, "5.5 达到同屏上限预算不刷")
	st._slaves.enemy = {}

	-- 5.5 正常追踪刷怪：z=100、callback_object 非 nil、perform_overlap=false、回调拿单位
	local ok_sp = C.spawn_tracked(st, "characters/bug_tank/bug_tank_heavy", Vector3(20, 30, 0), function(u)
		spawned_units[#spawned_units + 1] = u
	end)
	check(ok_sp == true, "5.6 房主正常刷追踪怪返回 true")
	check(#st._spawn_calls == 1, "5.7 调用 queue_spawn 1 次")
	local call = st._spawn_calls[1]
	check(call.pos.x == 20 and call.pos.y == 30 and call.pos.z == 100, "5.8 落点 z=100 往下打射线")
	check(type(call.cb) == "table" and type(call.cb.on_entity_spawned) == "function", "5.9 callback_object 非 nil")
	check(call.args[3] == false, "5.10 perform_overlap == false")
	check(spawned_units[1] == fake_u, "5.11 on_spawned 收到生成的单位")

	-- 5.6 on_failed 防重
	local st_fail = make_state({
		is_server = true,
		on_queue_spawn = function(path, pos, rot, cb)
			cb:on_entity_spawn_failed()
			cb:on_entity_spawn_inside_screen_failed()
		end,
	})
	C.spawn_tracked(st_fail, "characters/bug_tank/bug_tank_heavy", Vector3(1, 2, 0), nil, {
		on_failed = function() fail_count = fail_count + 1 end,
	})
	check(fail_count == 1, "5.12 on_failed 去重仅触发 1 次")
end

-- ============================================================================
-- 6. 测试 E138 护卫血量 & E139 护卫自回血
-- ============================================================================
do
	-- 6.1 核实全部 4 条白名单路径 + 9 条 E145 护卫路径 + mine_01 都在原版 lua__generated__unit_paths.lua 里
	local up_fh = io.open("P:/Claude/Helldivers/mod/lua_src/lua__generated__unit_paths.lua", "rb")
	if up_fh then
		local up_txt = up_fh:read("*a")
		up_fh:close()
		for _, p in ipairs(C.K20_ESCORT_PATHS) do
			check(up_txt:find('"' .. p .. '"', 1, true) ~= nil, "6.1a 白名单路径在原版 unit_paths 中：" .. p)
		end
		check(up_txt:find('"' .. C.K20_WILD_MINE_PATH .. '"', 1, true) ~= nil, "6.1b 野生雷路径在原版 unit_paths 中")
		for race, list in pairs(C.K20_FLEE_GUARD_POOL) do
			for _, p in ipairs(list) do
				check(up_txt:find('"' .. p .. '"', 1, true) ~= nil, "6.1c 护卫路径在原版 unit_paths 中：" .. p)
			end
		end
	end

	local function make_hp_unit(path, hp, decay, owned, comps)
		local hi = { health = hp, health_decay = decay }
		local m_hs = owned and { max_hitpoints = hp, hitpoints = hp, hitpoints_real = hp, hitpoints_decay = decay or 0, health_info = hi, is_dead = false } or nil
		local s_hs = { max_hitpoints = hp, hitpoints = hp, hitpoints_decay = decay or 0, is_dead = false }
		return make_unit({
			path = path,
			owned = owned,
			comps = comps or { health = true },
			health_info = hi,
			states = { health = s_hs },
			mstates = m_hs and { health = m_hs } or {},
		}), m_hs, s_hs
	end

	local u_civ, m_civ, s_civ = make_hp_unit("characters/character_civilian/character_civilian", 100, -5, true)
	local u_train, m_train, s_train = make_hp_unit("gameobjects_spec/objective_convoy_01", 1500, nil, true)
	local u_missile, m_missile, s_missile = make_hp_unit("gameobjects_spec/gameobject_missile_01", 1500, nil, false) -- 从端
	local u_drill, m_drill, s_drill = make_hp_unit("gameobjects/gameobject_oildrill_01", 1500, nil, true)
	-- 非白名单：虫巢、敌军、潜兵、炮台
	local u_nest, m_nest, s_nest = make_hp_unit("gameobjects_spec/bug_nest_01", 2000, nil, true)
	local u_enemy, m_enemy, s_enemy = make_hp_unit("characters/bug_warrior/bug_warrior", 300, nil, true, { health = true, enemy = true })
	local u_player, m_player, s_player = make_hp_unit("characters/helldiver_private_01/helldiver_private_01", 100, nil, true, { health = true, character = true })

	local h_slaves = {
		[u_civ] = { state = s_civ },
		[u_train] = { state = s_train },
		[u_missile] = { state = s_missile },
		[u_drill] = { state = s_drill },
		[u_nest] = { state = s_nest },
		[u_enemy] = { state = s_enemy },
		[u_player] = { state = s_player },
	}
	local h_masters = {
		[u_civ] = { state = m_civ },
		[u_train] = { state = m_train },
		[u_drill] = { state = m_drill },
		[u_nest] = { state = m_nest },
		[u_enemy] = { state = m_enemy },
		[u_player] = { state = m_player },
	}
	local st = make_state({
		slaves = { health = h_slaves },
		masters = { health = h_masters },
		ctx_groups = { health = { master = h_masters, slave = h_slaves } },
	})
	CUR_STATE = st
	B.reset_session(false)

	-- 预设「钢铁护送目标 #189」：k20_obj_hp = 3.0, k20_obj_regen = 10
	set_params({ k20_obj_hp = 3.0, k20_obj_regen = 10 })
	C.step_k20_escort_hp_regen(st)

	check(m_civ.max_hitpoints == 300 and m_civ.hitpoints_real == 300, "6.2 幸存者主端血量 100 -> 300")
	check(s_civ.max_hitpoints == 300, "6.3 幸存者从端上限同步 300")
	check(m_train.max_hitpoints == 4500 and m_train.hitpoints_real == 4500, "6.4 列车主端血量 1500 -> 4500")
	check(s_missile.max_hitpoints == 4500 and s_missile.hitpoints == 1500, "6.5 导弹从端只改上限 4500 不改从端当前血")
	check(m_drill.max_hitpoints == 4500, "6.6 钻机主端血量 1500 -> 4500")
	check(m_nest.max_hitpoints == 2000, "6.7 白名单外虫巢不碰")
	check(m_enemy.max_hitpoints == 300, "6.8 敌军不碰")
	check(m_player.max_hitpoints == 100, "6.9 潜兵不碰")

	-- E139 自回血：幸存者原 -5 叠加 -10 = -15；列车 0 -> -10；非白名单不动；从端不发
	check(approx(m_civ.hitpoints_decay, -15), "6.10 幸存者自回血在原版 -5 上叠加得 -15")
	check(approx(m_train.hitpoints_decay, -10), "6.11 列车自回血 0 - 10 = -10")
	check(approx(m_drill.hitpoints_decay, -10), "6.12 钻机自回血 0 - 10 = -10")
	check(m_nest.hitpoints_decay == 0, "6.13 白名单外虫巢不加自回血")
	-- 反复对账不累乘
	C.step_k20_escort_hp_regen(st)
	C.step_k20_escort_hp_regen(st)
	check(m_civ.max_hitpoints == 300 and approx(m_civ.hitpoints_decay, -15), "6.14 反复对账不累乘不累加")

	-- 预设「玻璃任务目标 #190」：0.25x，且关闭回血 -> 回血传 nil 还原原版 -5 / 0
	set_params({ k20_obj_hp = 0.25, k20_obj_regen = 0 })
	C.step_k20_escort_hp_regen(st)
	check(m_civ.max_hitpoints == 25 and m_train.max_hitpoints == 375, "6.15 玻璃目标 0.25x 生效 (25 / 375)")
	check(approx(m_civ.hitpoints_decay, -5), "6.16 关掉自回血幸存者还原原版 -5")
	check(approx(m_train.hitpoints_decay, 0), "6.17 关掉自回血列车还原原版 0")

	-- 全关放回（踩坑 #21）
	set_params({})
	C.step_k20_escort_hp_regen(st)
	check(m_civ.max_hitpoints == 100 and m_train.max_hitpoints == 1500 and s_missile.max_hitpoints == 1500 and m_drill.max_hitpoints == 1500, "6.18 关掉 E138 全部 4 类目标放回原血量")

	-- 非 mission 图（报复关 seed=200）不生效
	local st_gen = make_state({
		seed = 200,
		slaves = { health = h_slaves },
		masters = { health = h_masters },
		ctx_groups = { health = { master = h_masters, slave = h_slaves } },
	})
	CUR_STATE = st_gen
	set_params({ k20_obj_hp = 3.0, k20_obj_regen = 10 })
	C.step_k20_escort_hp_regen(st_gen)
	check(m_civ.max_hitpoints == 100 and approx(m_civ.hitpoints_decay, -5), "6.19 报复关不生效")

	-- 6.20 32000 血量上限钳制 + 溢出减伤 dr + play_blocked 强制放回
	local u_big, m_big, s_big = make_hp_unit("gameobjects_spec/objective_convoy_01", 10000, nil, true)
	h_slaves[u_big] = { state = s_big }
	h_masters[u_big] = { state = m_big }
	CUR_STATE = st
	set_params({ k20_obj_hp = 5.0 })
	C.step_k20_escort_hp_regen(st)
	check(m_big.max_hitpoints == 32000 and type(m_big._hb_bus_hp_dr) == "number" and m_big._hb_bus_hp_dr < 1.0, "6.20 护卫血量超 32000 硬钳并折减伤")
	PLAY_BLOCKED = true
	C.step_k20_escort_hp_regen(st)
	check(m_big.max_hitpoints == 10000 and m_big._hb_bus_hp_dr == nil, "6.21 play_blocked 时 E138 立即放回原血量")
	PLAY_BLOCKED = false
	set_params({})
end

-- ============================================================================
-- 7. 测试 E140 防守占点速度补全（ObjectiveInteractObjectComponent）
-- ============================================================================
do
	local st = make_state()
	CUR_STATE = st
	B.reset_session(false)
	local u_cd = make_unit()
	local st_cd = {
		mission_state = "pending",
		event_duration = 0,
		current_stage_index = 2,
		progress = 0,
		event_countdown = 60.0,
		current_stage = { interact_type = "countdown", event_countdown = 60.0 },
		dirty = false,
	}
	local u_combo = make_unit()
	local st_combo = {
		mission_state = "pending",
		event_duration = 0,
		current_stage_index = 1,
		progress = 2,
		current_stage = { interact_type = "combo" },
	}
	local ents = {
		[u_cd] = { state = st_cd },
		[u_combo] = { state = st_combo },
	}

	-- 预设「加时防守 #204」：obj_hold_speed = 0.5（REAL_TIME_DT=0.05 -> 仅减 0.025）
	REAL_TIME_DT = 1.0
	set_params({ obj_hold_speed = 0.5 })
	ObjectiveInteractObjectComponent.update_masters(ObjectiveInteractObjectComponent, ents, 1.0)
	check(approx(st_cd.event_countdown, 59.5), "7.1 0.5x 加时防守每秒减 0.5s")
	check(st_cd.dirty == true, "7.2 修改后置 dirty=true")
	check(st_combo.progress == 2, "7.3 combo 阶段不受影响")

	-- 2.0x 加速防守
	set_params({ obj_hold_speed = 2.0 })
	ObjectiveInteractObjectComponent.update_masters(ObjectiveInteractObjectComponent, ents, 1.0)
	check(approx(st_cd.event_countdown, 57.5), "7.4 2.0x 加速防守每秒减 2.0s")
	check(st_cd.progress == 2, "7.5 progress 同步 floor(60 - 57.5) == 2")

	-- 1.0x 原速透传
	set_params({ obj_hold_speed = 1.0 })
	ObjectiveInteractObjectComponent.update_masters(ObjectiveInteractObjectComponent, ents, 1.0)
	check(approx(st_cd.event_countdown, 56.5), "7.6 1.0x 原速透传每秒减 1.0s")

	-- 抛错原样交回
	set_params({ obj_hold_speed = 0.5 })
	ObjectiveInteractObjectComponent._throw = true
	local ok_e, err_e = pcall(ObjectiveInteractObjectComponent.update_masters, ObjectiveInteractObjectComponent, ents, 1.0)
	ObjectiveInteractObjectComponent._throw = nil
	check(not ok_e and tostring(err_e):find("interact_boom", 1, true) ~= nil, "7.7 原函数抛错原样交回")

	REAL_TIME_DT = 0.05
	set_params({})
end

-- ============================================================================
-- 8. 测试 E137 盲盒隐藏任务点
-- ============================================================================
do
	local lvl_destroy, lvl_escort, lvl_vanilla, lvl_convoy = {}, {}, {}, {}
	local obj_destroy = { state = "pending", group = 1, position = { { x = 100, y = 100, z = 0 } } }
	local obj_escort = { state = "pending", group = 2, position = { { x = 150, y = 120, z = 0 } } }
	local van_hd = { icon = "icon_map_search_zone_01", offset = { x = 10, y = 10, z = 0 }, radius = 80 }
	local obj_vanilla = { state = "pending", group = 3, objective_hidden_data = van_hd, position = { { x = 60, y = 60, z = 0 } } }
	local obj_convoy = { state = "pending", group = 4, position = { { x = 80, y = 80, z = 0 } } }

	local u_d1 = make_unit({ level = lvl_destroy })
	local u_d2 = make_unit({ level = lvl_destroy }) -- 同目标第 2 个虫巢
	local u_es = make_unit({ level = lvl_escort })
	local u_vh = make_unit({ level = lvl_vanilla })
	local u_cv = make_unit({ level = lvl_convoy })

	local st_d1, st_d2 = { objective_hidden = false }, { objective_hidden = false }
	local st_es, st_vh, st_cv = { objective_hidden = false }, { objective_hidden = true }, { objective_hidden = false }

	local st = make_state({
		seed = 100,
		components = {
			objective_destroy_object = { objective_data = { [lvl_destroy] = obj_destroy, [lvl_vanilla] = obj_vanilla } },
			objective_escort = { objective_data = { [lvl_escort] = obj_escort } },
			objective_convoy = { objective_data = { [lvl_convoy] = obj_convoy } },
		},
		slaves = {
			objective_destroy_object = {
				[u_d1] = { state = st_d1, settings = { objective_info = {} } },
				[u_d2] = { state = st_d2, settings = { objective_info = {} } },
				[u_vh] = { state = st_vh, settings = { objective_info = {} } },
			},
			objective_escort = {
				[u_es] = { state = st_es, settings = { objective_info = {} } },
			},
			objective_convoy = {
				[u_cv] = { state = st_cv, settings = { objective_info = {} } },
			},
		},
	})
	CUR_STATE = st
	B.reset_session(false)
	set_params({ k20_hide_obj_on = true })
	C.step_k20_hide_objectives(st)

	check(type(obj_destroy.objective_hidden_data) == "table", "8.1 destroy 目标被标上 objective_hidden_data")
	check(obj_destroy.objective_hidden_data.icon == "icon_map_search_zone_01", "8.2 搜索圈图标正确")
	check(obj_destroy.objective_hidden_data.radius >= 75 and obj_destroy.objective_hidden_data.radius <= 100, "8.3 搜索圈半径在 75~100")
	check(st_d1.objective_hidden == true and st_d2.objective_hidden == true, "8.4 同地块多个子目标均标 objective_hidden=true")
	check(type(obj_escort.objective_hidden_data) == "table" and st_es.objective_hidden == true, "8.5 escort 目标被标隐藏")
	check(obj_vanilla.objective_hidden_data == van_hd, "8.6 原版自带隐藏目标保持原样不覆盖")
	check(obj_convoy.objective_hidden_data == nil and st_cv.objective_hidden == false, "8.7 列车(convoy)豁免不藏")

	-- 确定性验证：两台机器同种子算出完全一致的 radius 与 offset
	local hd1 = C._build_hidden_data(st, obj_destroy, 3)
	local hd2 = C._build_hidden_data(st, obj_destroy, 3)
	check(hd1.radius == hd2.radius and hd1.offset.x == hd2.offset.x and hd1.offset.y == hd2.offset.y, "8.8 同种子两台机器搜索圈偏移与半径完全一致")

	-- 玩家走近发现后（原版 handle_objective_hidden 置 objective_hidden_data = nil），绝不再藏起来
	obj_destroy.objective_hidden_data = nil
	st_d1.objective_hidden = false
	C.step_k20_hide_objectives(st)
	check(obj_destroy.objective_hidden_data == nil and st_d1.objective_hidden == false, "8.9 已发现的目标绝不重新藏起")

	-- 关掉开关放回我们藏过的 escort，不碰原版自带的 vanilla
	set_params({ k20_hide_obj_on = false })
	C.step_k20_hide_objectives(st)
	check(obj_escort.objective_hidden_data == nil and st_es.objective_hidden == false, "8.10 关掉放回我们隐藏的目标")
	check(obj_vanilla.objective_hidden_data == van_hd and st_vh.objective_hidden == true, "8.11 关掉不误清原版自带隐藏目标")
	set_params({})
end

-- ============================================================================
-- 9. 测试 E142 终端密码加长与扫雷豁免
-- ============================================================================
do
	-- 确定性伪随机对象（模拟原版 Randomizer(seed)）
	local function make_rand(seed)
		local s = seed
		return {
			random = function(_, lo, hi)
				s = (s * 48271 + 12345) % 2147483647
				return lo + (s % (hi - lo + 1))
			end,
		}
	end

	local st = make_state({ seed = 100 })
	CUR_STATE = st
	B.reset_session(false)
	set_params({ k20_code_mult = 2.0, k20_code_sweep_exempt_on = true })

	-- 9.1 同种子两台机器结果完全一致
	local base_tpl = { "down", "random", "random", "up", "random" }
	local combo_host = table.clone(base_tpl)
	local combo_client = table.clone(base_tpl)
	InteractUtility.modify_random_combo_inputs(make_rand(424242), combo_host)
	InteractUtility.modify_random_combo_inputs(make_rand(424242), combo_client)
	check(#combo_host == 10 and #combo_client == 10, "9.1 5 键 × 2.0 = 10 键")
	local same = true
	local valid_dirs = { left = true, up = true, right = true, down = true }
	for i = 1, 10 do
		if combo_host[i] ~= combo_client[i] or not valid_dirs[combo_host[i]] then
			same = false
		end
	end
	check(same, "9.2 同种子两台机器加长结果逐键一致且均为合法方向键")
	check(#base_tpl == 5 and base_tpl[2] == "random", "9.3 不污染原设置表模板")

	-- 9.2 封顶 16 键
	set_params({ k20_code_mult = 2.5, k20_code_sweep_exempt_on = true })
	local combo_long = { "up", "down", "left", "right", "up", "down", "left", "right", "random", "random" } -- 10 键 × 2.5 = 25 -> 封顶 16
	InteractUtility.modify_random_combo_inputs(make_rand(999), combo_long)
	check(#combo_long == 16, "9.4 超长密码硬封顶 16 键")

	-- 9.3 扫雷豁免（setup_master & update_slaves）
	local sweep_u = make_unit()
	local sweep_combo_m = { "random", "random", "random", "random" }
	HiddenSweepObjectComponent:setup_master(sweep_u, { state = { randomizer = make_rand(77), combo = sweep_combo_m } })
	check(#sweep_combo_m == 4, "9.5 扫雷豁免开时 setup_master 保持 4 键不加长")

	local sweep_combo_s = { "random", "random", "random", "random" }
	HiddenSweepObjectComponent:update_slaves({ [sweep_u] = { state = { _make_rand = function() return make_rand(77) end, combo = sweep_combo_s } } }, 0.05)
	check(#sweep_combo_s == 4, "9.6 扫雷豁免开时 update_slaves 保持 4 键不加长")

	-- 9.4 关掉扫雷豁免 -> 扫雷也加长
	set_params({ k20_code_mult = 2.0, k20_code_sweep_exempt_on = false })
	local sweep_combo_noex = { "random", "random", "random", "random" }
	HiddenSweepObjectComponent:setup_master(sweep_u, { state = { randomizer = make_rand(77), combo = sweep_combo_noex } })
	check(#sweep_combo_noex == 8, "9.7 关掉扫雷豁免时扫雷 4 键 × 2.0 = 8 键")

	-- 9.5 扫雷抛错后重入计数必归 0
	HiddenSweepObjectComponent._throw = true
	local ok_sw = pcall(HiddenSweepObjectComponent.setup_master, HiddenSweepObjectComponent, sweep_u, { state = { randomizer = make_rand(77), combo = { "random" } } })
	HiddenSweepObjectComponent._throw = nil
	check(not ok_sw and C._k20_in_sweep_combo == 0, "9.8 扫雷抛错后 _k20_in_sweep_combo 还原为 0")

	-- 9.6 StateGame.on_enter 首局进图期间（Boot.state_machine 尚未返回 game）仍能识别并加长
	CUR_STATE_NAME = "transition"
	CUR_STATE = nil
	set_params({ k20_code_mult = 2.0 })
	local combo_enter = { "up", "down", "left", "right" }
	st._on_enter_body = function()
		InteractUtility.modify_random_combo_inputs(make_rand(123), combo_enter)
	end
	StateGame.on_enter(st)
	st._on_enter_body = nil
	CUR_STATE_NAME = "game"
	CUR_STATE = st
	check(#combo_enter == 8, "9.9 StateGame.on_enter 首局加载期间终端密码正常加长")
	check(C._k20_entering_state == nil, "9.10 StateGame.on_enter 退出后清理 _k20_entering_state")

	-- 9.7 D 部分审查小修：同一个 combo 表再次调用 modify_random_combo_inputs 绝不重复加长
	set_params({ k20_code_mult = 2.0 })
	local combo_once = { "up", "down", "left", "right" }
	InteractUtility.modify_random_combo_inputs(make_rand(55), combo_once)
	check(#combo_once == 8, "9.11a 首次加长 4 键 × 2.0 = 8 键")
	InteractUtility.modify_random_combo_inputs(make_rand(55), combo_once)
	check(#combo_once == 8, "9.11b 同表二次调用不重复加长（保持 8 键）")
	set_params({})
end

-- ============================================================================
-- 10. 测试 E143 搬运箱摔地无伤震荡波（含 203 爆炸半径豁免、排除交付/上车/深渊）
-- ============================================================================
do
	local exp_log = {}
	ExplosionManager._calls = exp_log
	local st = make_state({ seed = 100 })
	-- 挂上经过 custom_modifiers 包装后的 ExplosionManager.do_explosion，实测豁免 203 exp_rad_mult！
	st.explosion_manager = setmetatable({ _calls = exp_log }, { __index = ExplosionManager })
	CUR_STATE = st
	B.reset_session(false)
	-- 同时开 203 全局爆炸半径 2.5× 和威力 3.0×，验证搬运箱震荡波完全豁免！
	set_params({ k20_carry_shock_on = true, k20_carry_shock_r = 6, exp_rad_mult = 2.5, exp_dmg_mult = 3.0 })

	-- 10.0 对照验证：普通爆炸确实吃 203 exp_rad_mult(2.5x)，证明 custom_modifiers 包装生效中
	st.explosion_manager:do_explosion(nil, { x = 10, y = 10, z = 0 }, { blast_radius = 4, center_radius = 2, blast_power = 100, center_power = 200, force = 10 }, nil, nil)
	check(#exp_log == 1 and approx(exp_log[1].info.blast_radius, 10.0) and approx(exp_log[1].info.center_power, 600.0), "10.0 对照：普通爆炸确实吃 exp_rad_mult(2.5x)=10m 与 exp_dmg_mult(3x)=600")
	exp_log[1] = nil

	-- 10.1 中途脱手掉地 -> 触发 1 次无伤、force=0、半径精准 6m（不吃 2.5x）
	local box1 = make_unit({ x = 30, y = 40, z = 0 })
	local b1_st = { mission_state = "pending", had_carrier = true, carrier = nil, pickup_state = 0, position = { x = 30, y = 40, z = 0 } }
	ObjectiveCarryObjectComponent:update_masters({ [box1] = { state = b1_st } }, 0.05)
	check(#exp_log == 1, "10.1 中途脱手掉地触发 1 次震荡波")
	if #exp_log == 1 then
		local e = exp_log[1]
		check(e.info.center_power == 0 and e.info.blast_power == 0, "10.2 震荡波 0 伤害")
		check(e.info.force == 0, "10.3 震荡波 force == 0 不推箱子")
		check(e.info.ignore_self == true and e.inst == box1, "10.4 排除箱子本体")
		check(approx(e.info.blast_radius, 6.0), "10.5 半径精准 6.0m 不吃 203 exp_rad_mult(2.5x)")
		local has_kd, has_stun = false, false
		for _, s in ipairs(e.info.hit_status_effects or {}) do
			if s == "regular_knockdown" then has_kd = true end
			if s == "flashbang_stun" then has_stun = true end
		end
		check(has_kd and has_stun, "10.6 附带原版 regular_knockdown + flashbang_stun")
	end

	-- 10.2 正常交付不触发
	local box2 = make_unit({ x = 50, y = 50, z = 0 })
	local b2_st = { mission_state = "pending", had_carrier = true, carrier = nil, pickup_state = 0, _deliver_on_drop = true }
	ObjectiveCarryObjectComponent:update_masters({ [box2] = { state = b2_st } }, 0.05)
	check(#exp_log == 1, "10.7 正常交付不触发震荡波")

	-- 10.3 带箱子上车（carrier 仍活、had_carrier 保持 true）不触发
	local driver = make_unit({ alive = true })
	local box3 = make_unit({ x = 60, y = 60, z = 0 })
	local b3_st = { mission_state = "pending", had_carrier = true, carrier = driver, pickup_state = 0 }
	ObjectiveCarryObjectComponent:update_masters({ [box3] = { state = b3_st } }, 0.05)
	check(#exp_log == 1, "10.8 带箱子上车不触发震荡波")

	-- 10.4 掉深渊（z < -1 -> mission_state = failed）不触发
	local box4 = make_unit({ x = 70, y = 70, z = -3 })
	local b4_st = { mission_state = "pending", had_carrier = true, carrier = nil, pickup_state = 0 }
	ObjectiveCarryObjectComponent:update_masters({ [box4] = { state = b4_st } }, 0.05)
	check(#exp_log == 1, "10.9 掉深渊失败不触发震荡波")

	-- 10.5 0.5 秒冷却防抖
	b1_st.had_carrier = true
	SIM_TIME = SIM_TIME + 0.1
	ObjectiveCarryObjectComponent:update_masters({ [box1] = { state = b1_st } }, 0.05)
	check(#exp_log == 1, "10.10 0.5s 冷却内不重复触发")
	b1_st.had_carrier = true
	SIM_TIME = SIM_TIME + 0.6
	ObjectiveCarryObjectComponent:update_masters({ [box1] = { state = b1_st } }, 0.05)
	check(#exp_log == 2, "10.11 冷却过后再次脱手正常触发")

	ExplosionManager._calls = nil
	set_params({})
end

-- ============================================================================
-- 11. 测试 E144 开局野生雷区 + custom_modifiers 1.6.3 两处 mine_safe 联调
-- ============================================================================
do
	local p_av = make_unit({ x = 20, y = 20, comps = { character = true, health = true }, states = { health = { is_dead = false } } })
	local lz_u = make_unit({ x = 200, y = 200 })

	-- 11.1 不满足前提（can_get=false）时不刷
	local st_no = make_state({
		is_server = true,
		spawn_x = 20,
		spawn_y = 20,
		players = { make_player_entry(p_av) },
		slaves = { objective_extract_lz = { [lz_u] = { state = { shuttle_state = 0 } } } },
	})
	CUR_STATE = st_no
	B.reset_session(false)
	CAN_GET_FN = function(k, p) if p == "gameobjects/mine_01" then return false end return true end
	set_params({ k20_wild_mines = 25, k20_wild_mine_ff_on = true })
	C.step_k20_wild_mines(st_no)
	check(#st_no._entity_spawn_calls == 0, "11.1 can_get=false 时不刷野生雷")
	CAN_GET_FN = function() return true end

	-- 11.2 客机不刷
	local st_guest = make_state({
		is_server = false,
		players = { make_player_entry(p_av) },
	})
	CUR_STATE = st_guest
	B.reset_session(false)
	C.step_k20_wild_mines(st_guest)
	check(#st_guest._entity_spawn_calls == 0, "11.2 客机不刷野生雷")

	-- 11.3 非 mission 图（报复关）不刷
	local st_gen = make_state({
		is_server = true,
		seed = 200,
		players = { make_player_entry(p_av) },
	})
	CUR_STATE = st_gen
	B.reset_session(false)
	C.step_k20_wild_mines(st_gen)
	check(#st_gen._entity_spawn_calls == 0, "11.3 报复关不刷野生雷")

	-- 11.4 房主常规关刷满 25 颗即停、无 owner_unit、距出生点与撤离点 >= 30m
	local st_ok = make_state({
		is_server = true,
		seed = 100,
		spawn_x = 20,
		spawn_y = 20,
		players = { make_player_entry(p_av) },
		slaves = { objective_extract_lz = { [lz_u] = { state = { shuttle_state = 0 } } } },
	})
	CUR_STATE = st_ok
	B.reset_session(false)
	set_params({ k20_wild_mines = 25, k20_wild_mine_ff_on = true, mine_safe = true })
	for _ = 1, 5 do
		C.step_k20_wild_mines(st_ok)
	end
	check(#st_ok._entity_spawn_calls == 25, "11.4 精确刷满 25 颗后停止（实际=" .. #st_ok._entity_spawn_calls .. "）")
	-- 后续再调不继续刷
	C.step_k20_wild_mines(st_ok)
	check(#st_ok._entity_spawn_calls == 25, "11.5 刷满后后续 tick 不再多刷")

	local all_safe_dist, all_no_owner, all_mine_path = true, true, true
	for _, sc in ipairs(st_ok._entity_spawn_calls) do
		if sc.path ~= "gameobjects/mine_01" then all_mine_path = false end
		if sc.init_data and sc.init_data.owner_unit ~= nil then all_no_owner = false end
		local d_spawn = Vector3.distance(sc.pos, Vector3(20, 20, 0))
		local d_lz = Vector3.distance(sc.pos, Vector3(200, 200, 0))
		if d_spawn < 30.0 or d_lz < 30.0 then all_safe_dist = false end
	end
	check(all_mine_path, "11.6 全部野生雷路径均为 gameobjects/mine_01")
	check(all_no_owner, "11.7 全部野生雷不传 owner_unit")
	check(all_safe_dist, "11.8 全部野生雷距出生点与撤离点均 >= 30m")

	-- 11.5 识别野生雷 vs 玩家雷 + custom_modifiers 1.6.3 两处 mine_safe 联调
	local wild_u = st_ok._entity_spawn_calls[1].unit
	-- 客机视角的野生雷（不在 C._k20_wild_mines 中，仅从端 mine.owner_unit == nil）
	local remote_wild_u = make_unit({
		comps = { mine = true },
		states = { mine = { owner_unit = nil } },
	})
	-- 玩家自布雷（有 owner_unit，并在 setup_slave/update_slaves 中被追踪，之后模拟玩家死后 owner_unit 变 nil）
	local player_mine_u = make_unit({
		comps = { mine = true },
		states = { mine = { owner_unit = p_av } },
	})
	MineComponent:setup_slave(player_mine_u, { state = player_mine_u._states.mine })
	player_mine_u._states.mine.owner_unit = nil -- 模拟玩家死亡后引用失效

	check(C.is_wild_mine(wild_u) == true, "11.9 房主野生雷 is_wild_mine == true")
	check(C.is_wild_mine(remote_wild_u) == true, "11.10 客机视角无 owner_unit 野生雷 is_wild_mine == true")
	check(C.is_wild_mine(player_mine_u) == false, "11.11 玩家自布雷（即使后续 owner 消失）is_wild_mine == false")

	-- 测试 custom_modifiers L4978 MineComponent.overlap_callback：
	MINE_OVERLAP_CALLS = {}
	MineComponent:overlap_callback({ player_mine_u, { state = player_mine_u._states.mine } }, { { unit = p_av } })
	check(#MINE_OVERLAP_CALLS == 0, "11.12 mine_safe 开时玩家雷被过滤不触发潜兵")
	MineComponent:overlap_callback({ wild_u, { state = wild_u._states.mine } }, { { unit = p_av } })
	check(#MINE_OVERLAP_CALLS == 1, "11.13 mine_safe + k20_wild_mine_ff_on 开时野生雷照常触发潜兵")
	MineComponent:overlap_callback({ remote_wild_u, { state = remote_wild_u._states.mine } }, { { unit = p_av } })
	check(#MINE_OVERLAP_CALLS == 2, "11.14 客机野生雷同样不被 mine_safe 屏蔽")

	-- 测试 custom_modifiers L5572 HealthComponent 伤害拦截：
	HC_DMG_CALLS = {}
	HealthComponent:command_master(p_av, { state = {} }, "do_damage", { power = 250, attacker_unit = player_mine_u })
	check(#HC_DMG_CALLS == 0, "11.15 mine_safe 挡住玩家雷对潜兵伤害")
	HealthComponent:command_master(p_av, { state = {} }, "do_damage", { power = 250, attacker_unit = wild_u })
	check(#HC_DMG_CALLS == 1, "11.16 mine_safe + k20_wild_mine_ff_on 放行野生雷对潜兵伤害")

	-- 关闭 k20_wild_mine_ff_on -> 野生雷也受 mine_safe 保护
	set_params({ k20_wild_mines = 25, k20_wild_mine_ff_on = false, mine_safe = true })
	check(C.is_wild_mine(wild_u) == false, "11.17 关闭 k20_wild_mine_ff_on 后 is_wild_mine == false")
	MINE_OVERLAP_CALLS = {}
	MineComponent:overlap_callback({ wild_u, { state = wild_u._states.mine } }, { { unit = p_av } })
	check(#MINE_OVERLAP_CALLS == 0, "11.18 关闭 ff_on 后野生雷也被 mine_safe 过滤")

	-- 普通房间 play_blocked -> 自动停
	set_params({ k20_wild_mines = 25, k20_wild_mine_ff_on = true, mine_safe = true })
	PLAY_BLOCKED = true
	check(C.is_wild_mine(wild_u) == false, "11.19 普通房间 play_blocked 时 is_wild_mine 返回 false")
	PLAY_BLOCKED = false
	set_params({})
end

-- ============================================================================
-- 12. 测试 E145 刺杀目标濒死逃窜与召唤护卫
-- ============================================================================
do
	local p_av = make_unit({ x = 10, y = 0, comps = { character = true, health = true }, states = { health = { is_dead = false } } })
	local boss_helper = {}
	local boss_s_hs = { hitpoints = 1000, max_hitpoints = 1000, is_dead = false }
	local boss_m_hs = { hitpoints = 1000, hitpoints_real = 1000, max_hitpoints = 1000, is_dead = false }
	local boss_u = make_unit({
		x = 20,
		y = 0,
		owned = true,
		path = "characters/bug_warrior/bug_warrior_commander",
		comps = { enemy = true, health = true },
		enemy_info = { enemy_name = "bug_warrior_commander", movement_speed = 4.0 },
		states = { health = boss_s_hs },
		mstates = { health = boss_m_hs },
	})
	local obj_u = make_unit()
	local obj_st = { enemy_unit = boss_u, mission_state = "pending" }
	local st = make_state({
		is_server = true,
		seed = 100,
		enemy = "bugs",
		players = { make_player_entry(p_av) },
		slaves = {
			objective_assassinate = { [obj_u] = { state = obj_st } },
		},
	})
	CUR_STATE = st
	B.reset_session(false)
	set_params({ k20_flee_on = true, k20_flee_speed = 1.6, k20_flee_guards = 3 })

	-- 12.1 血量 80% 不触发
	boss_s_hs.hitpoints = 800
	C.step_k20_assassinate_flee(st)
	check(not C.is_k20_fleeing(st, boss_u), "12.1 血量 80% 不触发逃窜")
	check(#st._spawn_calls == 0, "12.2 血量 80% 不召护卫")

	-- 12.2 首次跌破 70%（65%）-> 触发 8s 逃窜 + 房主召 3 只护卫
	local t0 = SIM_TIME
	boss_s_hs.hitpoints = 650
	C.step_k20_assassinate_flee(st)
	check(C.is_k20_fleeing(st, boss_u), "12.3 首次跌破 70% 触发逃窜")
	check(#st._spawn_calls == 3, "12.4 房主召唤 3 只护卫")

	-- 再次调用不重复触发 70% 阈值（即使回血到 80% 再跌回 65%）
	boss_s_hs.hitpoints = 800
	C.step_k20_assassinate_flee(st)
	boss_s_hs.hitpoints = 650
	C.step_k20_assassinate_flee(st)
	check(#st._spawn_calls == 3, "12.5 70% 阈值严格只触发 1 次")

	-- 12.3 目标主端移动拦截：方向背离玩家 (+x)、移速 × 1.6、原 state 不改
	local e_st = {
		enemy_helper = boss_helper,
		wanted_movement = { x = -1, y = 0, z = 0 }, -- 原版冲向玩家(-x)
		wanted_speed = 4.0,
		mover_state = { slow_multiplier = 1.0 },
	}
	CALC_MOVEMENT_CALLS = {}
	EnemyComponent:update_masters({ [boss_u] = { state = e_st, settings = boss_u._settings } }, 0.05)
	check(#CALC_MOVEMENT_CALLS == 1, "12.6 calculate_movement 被调用 1 次")
	check(approx(CALC_MOVEMENT_CALLS[1].dir.x, 1.0) and approx(CALC_MOVEMENT_CALLS[1].dir.y, 0.0), "12.7 逃跑方向翻转为背离最近潜兵 (+1, 0)")
	check(approx(CALC_MOVEMENT_CALLS[1].speed, 4.0 * 1.6), "12.8 逃跑移速经批次 5 移速拦截乘上 1.6x")
	check(e_st.wanted_movement.x == -1 and e_st.wanted_speed == 4.0, "12.9 原 state.wanted_movement 与 wanted_speed 未被修改")

	-- 站桩攻击（wanted_speed=0）也有兜底逃跑移速
	e_st.wanted_speed = 0
	CALC_MOVEMENT_CALLS = {}
	EnemyComponent:update_masters({ [boss_u] = { state = e_st, settings = boss_u._settings } }, 0.05)
	check(approx(CALC_MOVEMENT_CALLS[1].dir.x, 1.0) and approx(CALC_MOVEMENT_CALLS[1].speed, 4.0 * 1.6), "12.10 wanted_speed==0 时兜底背离移动")
	e_st.wanted_speed = 4.0

	-- 12.4 超过 40 米（距离 45 米）立即停止背离与加速（防触发原版 60m despawn）
	boss_u.x = 55 -- 距玩家 x=10 为 45m > 40m
	check(not C.is_k20_fleeing(st, boss_u), "12.11 距最近潜兵 > 40m 时 is_k20_fleeing 返回 false")
	CALC_MOVEMENT_CALLS = {}
	EnemyComponent:update_masters({ [boss_u] = { state = e_st, settings = boss_u._settings } }, 0.05)
	check(approx(CALC_MOVEMENT_CALLS[1].dir.x, -1.0) and approx(CALC_MOVEMENT_CALLS[1].speed, 4.0), "12.12 超过 40m 恢复原方向与原速")
	boss_u.x = 20

	-- 12.5 8 秒结束后恢复正常
	SIM_TIME = t0 + 8.1
	check(not C.is_k20_fleeing(st, boss_u), "12.13 8 秒逃跑期结束自动停止")

	-- 12.6 首次跌破 35%（30%）第二次触发 8 秒 + 再召 3 只护卫
	boss_s_hs.hitpoints = 300
	C.step_k20_assassinate_flee(st)
	check(C.is_k20_fleeing(st, boss_u), "12.14 首次跌破 35% 第二次触发逃窜")
	check(#st._spawn_calls == 6, "12.15 第二次触发再召 3 只护卫（累计 6）")
	boss_s_hs.hitpoints = 100
	C.step_k20_assassinate_flee(st)
	check(#st._spawn_calls == 6, "12.16 35% 阈值严格只触发 1 次")

	-- 12.7 原函数抛错时 EnemyHelper.calculate_movement 完整还原
	local orig_eh_fn = EnemyHelper.calculate_movement
	EnemyComponent._throw = true
	local ok_ec = pcall(EnemyComponent.update_masters, EnemyComponent, { [boss_u] = { state = e_st, settings = boss_u._settings } }, 0.05)
	EnemyComponent._throw = nil
	check(not ok_ec and EnemyHelper.calculate_movement == orig_eh_fn, "12.17 抛错后 EnemyHelper.calculate_movement 完整还原")

	-- 12.8 关掉 k20_flee_on 立即停止逃窜
	set_params({ k20_flee_on = false })
	C.step_k20_assassinate_flee(st)
	check(not C.is_k20_fleeing(st, boss_u), "12.18 关掉 k20_flee_on 立即停止逃窜")

	-- 12.9 客机上不召护卫但目标主端仍逃窜
	local st_g = make_state({
		is_server = false,
		seed = 100,
		players = { make_player_entry(p_av) },
		slaves = { objective_assassinate = { [obj_u] = { state = obj_st } } },
	})
	CUR_STATE = st_g
	B.reset_session(false)
	set_params({ k20_flee_on = true, k20_flee_speed = 1.5, k20_flee_guards = 4 })
	boss_s_hs.hitpoints = 600
	C.step_k20_assassinate_flee(st_g)
	check(C.is_k20_fleeing(st_g, boss_u), "12.19 客机上目标仍触发逃跑状态")
	check(#st_g._spawn_calls == 0, "12.20 客机上不召护卫")

	-- 12.10 D 部分审查小修：EnemyComponent.update_masters 中非本机拥有单位（owned=false）不劫持移动方向
	local foreign_u = make_unit({
		owned = false,
		path = "characters/bug_warrior/bug_warrior_commander",
		x = 30, y = 20,
		comps = { enemy = true, health = true },
		states = { health = { hitpoints = 600, max_hitpoints = 1000, is_dead = false } },
		mstates = { health = { hitpoints = 600, max_hitpoints = 1000, is_dead = false } },
	})
	local st_f = make_state({
		is_server = false,
		seed = 100,
		players = { make_player_entry(p_av) },
		slaves = { objective_assassinate = { [obj_u] = { state = { mission_state = "pending", enemy_unit = foreign_u } } } },
	})
	CUR_STATE = st_f
	B.reset_session(false)
	set_params({ k20_flee_on = true, k20_flee_speed = 1.5, k20_flee_guards = 0 })
	C.step_k20_assassinate_flee(st_f)
	check(C.is_k20_fleeing(st_f, foreign_u), "12.21a 非本机拥有目标状态机记录逃跑")
	CALC_MOVEMENT_CALLS = {}
	local f_helper = { id = "foreign_boss" }
	EnemyComponent:update_masters({
		[foreign_u] = {
			settings = { enemy_info = { movement_speed = 4.0 } },
			state = { enemy_helper = f_helper, wanted_movement = { x = -1, y = 0, z = 0 }, wanted_speed = 4.0 },
		},
	}, 0.05)
	check(#CALC_MOVEMENT_CALLS == 1 and approx(CALC_MOVEMENT_CALLS[1].dir.x, -1), "12.21b owned=false 的远端敌军不被劫持方向")

	set_params({})
end

-- ============================================================================
-- 13. 跨局 reset_session 清理与所有 K20 预设参数读取核对
-- ============================================================================
do
	local st = make_state({ is_server = true, seed = 100 })
	CUR_STATE = st
	B.reset_session(false)
	C.mission_fail(st, "跨局前判负")
	check(C._mission_fail_pending ~= nil, "13.1 跨局前存在 pending 判负")
	B.reset_session(true)
	check(C._mission_fail_pending == nil and C._mission_fail_done == false and C._mission_fail_hud_reason == nil, "13.2 跨局清判负状态")
	check(C._k20_wild_mine_done == false and C._k20_wild_mine_count == 0, "13.3 跨局清野生雷区状态")
	check(next(C._k20_flee_state) == nil, "13.4 跨局清刺杀逃窜状态")
	check(#C._extract_gate_hints == 0, "13.5 跨局清撤离门槛提示")

	-- 核对 K20 8 个预设在 C.p / C.num / C.on 下读值准确
	set_params({ k20_hide_obj_on = true })
	check(C.on("k20_hide_obj_on", false) == true, "13.6 预设盲盒隐藏任务点读值正确")
	set_params({ k20_obj_hp = 3.0, k20_obj_regen = 10 })
	check(approx(C.num("k20_obj_hp", 1.0, 0.25, 5.0), 3.0) and C.num("k20_obj_regen", 0, 0, 30) == 10, "13.7 预设钢铁护送目标读值正确")
	set_params({ k20_obj_hp = 0.25 })
	check(approx(C.num("k20_obj_hp", 1.0, 0.25, 5.0), 0.25), "13.8 预设玻璃任务目标读值正确")
	set_params({ k20_code_mult = 2.0, k20_code_sweep_exempt_on = true })
	check(approx(C.num("k20_code_mult", 1.0, 1.0, 2.5), 2.0) and C.on("k20_code_sweep_exempt_on", true) == true, "13.9 预设终端密码加长加密读值正确")
	set_params({ k20_carry_shock_on = true, k20_carry_shock_r = 5 })
	check(C.on("k20_carry_shock_on", false) == true and C.num("k20_carry_shock_r", 5, 3, 8) == 5, "13.10 预设易爆黑匣子读值正确")
	set_params({ k20_wild_mines = 25 })
	check(C.num("k20_wild_mines", 0, 0, 60) == 25 and C.on("k20_wild_mine_ff_on", true) == true, "13.11 预设野生雷区星球读值正确")
	set_params({ k20_flee_on = true, k20_flee_speed = 1.5, k20_flee_guards = 4 })
	check(C.on("k20_flee_on", false) == true and approx(C.num("k20_flee_speed", 1.5, 1.2, 2.0), 1.5) and C.num("k20_flee_guards", 4, 0, 6) == 4, "13.12 预设逃窜刺杀目标读值正确")
	set_params({ obj_hold_speed = 0.5 })
	check(approx(C.num("obj_hold_speed", 1.0, 0.25, 3.0), 0.5), "13.13 预设加时防守读值正确")
	set_params({})
end

-- ============================================================================
-- 14. E 部分晚到补装：ExtractBeaconComponent & ObjectiveExtractLZComponent.update_masters
-- ============================================================================
local BEACON_SEEN = {}
ExtractBeaconComponent = {
	update_masters = function(self, entities, dt)
		if self._throw then error("beacon_boom") end
		for _, ctx in pairs(entities) do
			local ebi = ctx.settings and ctx.settings.extract_beacon_info or {}
			BEACON_SEEN[#BEACON_SEEN + 1] = {
				kind = "master",
				dist = ebi.too_far_away_distance,
				time = ebi.too_far_away_time,
			}
		end
	end,
	update_slaves = function(self, entities, dt)
		for _, ctx in pairs(entities) do
			local ebi = ctx.settings and ctx.settings.extract_beacon_info or {}
			BEACON_SEEN[#BEACON_SEEN + 1] = {
				kind = "slave",
				dist = ebi.too_far_away_distance,
				time = ebi.too_far_away_time,
			}
		end
	end,
}

-- 为已存在的 ObjectiveExtractLZComponent 延后补上 update_masters，验证幂等补装
ObjectiveExtractLZComponent.update_masters = function(self, entities, dt)
	for _, ctx in pairs(entities) do
		local st = ctx.state
		if st.shuttle_state == 5 and (st.avatars_in_dropship or 0) > 0 then
			st.shuttle_state = 6
			st.abandon_timer = 20
			st.dirty = true
		elseif st.shuttle_state == 6 then
			st.abandon_timer = (st.abandon_timer or 0) - dt
			if st.abandon_timer <= 0 or st._force_takeoff then
				st.shuttle_state = 7
				st.dirty = true
			end
		elseif st.shuttle_state == 7 then
			if self.mission_manager then
				if type(self.mission_manager.set_mission_completed) == "function" then
					self.mission_manager:set_mission_completed()
				end
				if type(self.mission_manager.set_extraction_done) == "function" then
					self.mission_manager:set_extraction_done()
				end
			end
		end
	end
end

C.install_mission_hooks()
check(rawget(ExtractBeaconComponent, "_hb_ctl_k21_zone") == true, "14.1 晚到补装 ExtractBeaconComponent.update_masters/slaves")
check(rawget(ObjectiveExtractLZComponent, "_hb_ctl_k21_lz_masters") == true, "14.2 晚到补装 ObjectiveExtractLZComponent.update_masters")

-- 辅助：带 set_mission_completed / set_extraction_done / get_objectives / get_game_over 的任务管理器增强
local function enhance_mm(mm, opts)
	opts = opts or {}
	mm.objectives = opts.objectives or {}
	mm.game_over = opts.game_over == true
	mm._win_calls = 0
	mm._ext_done_calls = 0
	mm.get_objectives = function(self) return self.objectives end
	mm.get_game_over = function(self) return self.game_over end
	mm.set_mission_completed = function(self)
		self._win_calls = self._win_calls + 1
		self.mission_completed = true
	end
	mm.set_extraction_done = function(self)
		self._ext_done_calls = self._ext_done_calls + 1
		self.extraction_done = true
	end
	return mm
end

-- 辅助：完整玩家表（含 exists/owner/owned/get/set）
local function make_full_player(av, opts)
	opts = opts or {}
	local data = {
		avatar_unit = av,
		has_extracted = opts.has_extracted == true,
	}
	return {
		is_first_spawn = opts.is_first_spawn == true,
		spawn_timer = opts.spawn_timer or 0,
		player_go = {
			exists = function() return opts.exists ~= false end,
			owner = function() return opts.owner or 1 end,
			owned = function() return opts.owned ~= false end,
			get = function(_, k) return data[k] end,
			set = function(_, k, v) data[k] = v end,
			_data = data,
		},
	}
end

-- 辅助：通过 C.scan_enemies 驱动真实敌军死亡回调（覆盖 active_fn 闸门）
local function kill_enemy_via_scan(state, idx)
	local eu = make_unit({
		path = "characters/bug_warrior/bug_warrior",
		x = 15 + idx, y = 15,
		comps = { enemy = true, health = true },
		states = { health = { hitpoints = 100, max_hitpoints = 100, is_dead = false } },
		mstates = { health = { hitpoints = 100, max_hitpoints = 100, is_dead = false } },
	})
	state._slaves.enemy = state._slaves.enemy or {}
	state._slaves.enemy[eu] = { state = {} }
	C.scan_enemies(state)
	eu._states.health.hitpoints = 0
	eu._states.health.is_dead = true
	eu._mstates.health.hitpoints = 0
	eu._mstates.health.is_dead = true
	C.scan_enemies(state)
	state._slaves.enemy[eu] = nil
	return eu
end

-- ============================================================================
-- 15. 测试 K21 E147 样本门槛 & E148 杀敌门槛（含 0 样本防死锁、封顶本图样本数、报复关豁免、免撤离失效）
-- ============================================================================
do
	local sample_units = {
		[{ _s = 1 }] = { state = { enabled = true } },
		[{ _s = 2 }] = { state = { enabled = true } },
		[{ _s = 3 }] = { state = { enabled = true } },
		[{ _s = 4 }] = { state = { enabled = true } },
		[{ _s = 5 }] = { state = { enabled = true } },
		[{ _s = 6 }] = { state = { enabled = true } },
	}
	local st = make_state({
		seed = 100,
		slaves = { research_sample_pickup = sample_units },
	})
	local spawned_samples = 6
	st.get_num_spawned_research_samples = function() return spawned_samples end
	CUR_STATE = st
	B.reset_session(false)
	B._frame = 10

	-- 15.1 需要 10 个但本图只有 6 个 -> 封顶为 6
	set_params({ k21_need_samples = 10 })
	local lz_inst = { _raw_all_done = true, objective_data = { state = "hidden" } }
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == false, "15.1a 样本不足拦截撤离")
	check(has_hud_text(st, "撤离未解锁：样本 0/6"), "15.1b 样本需求按本图实际数量 6 封顶并提示")

	-- 15.2 拾取全部 6 个后放行
	for _, ctx in pairs(sample_units) do ctx.state.enabled = false end
	B._frame = B._frame + 1
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == true, "15.2 拾取达到本图上限 6/6 自动放行")

	-- 15.3 0 样本图自动放行防死锁
	spawned_samples = 0
	B._frame = B._frame + 1
	set_params({ k21_need_samples = 15 })
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == true, "15.3 0 样本图自动放行不死锁")

	-- 15.4 E148 杀敌门槛：走 C.on_enemy_dead 真实计数
	B.reset_session(false)
	set_params({ k21_need_kills = 3 })
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == false and has_hud_text(st, "撤离未解锁：杀敌 0/3"), "15.4a 杀敌 0/3 拦撤离")
	kill_enemy_via_scan(st, 1)
	kill_enemy_via_scan(st, 2)
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == false and has_hud_text(st, "撤离未解锁：杀敌 2/3"), "15.4b 杀敌 2/3 仍拦并更新提示")
	kill_enemy_via_scan(st, 3)
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == true, "15.4c 杀敌 3/3 放行撤离")

	-- 15.5 报复关（genocide）豁免杀敌门槛与样本门槛
	local st_gen = make_state({ seed = 200 })
	CUR_STATE = st_gen
	B.reset_session(false)
	set_params({ k21_need_kills = 50, k21_need_samples = 10 })
	local lz_gen = { _raw_all_done = true, objective_data = { state = "hidden" } }
	ObjectiveExtractLZComponent.pre_update(lz_gen, 0.05)
	check(lz_gen.all_objectives_complete == true, "15.5 报复关自动豁免样本与杀敌门槛")

	set_params({})
end

-- ============================================================================
-- 16. 测试 K21 E149 撤离首领（gate / countdown / both / 失败 10s 自动放行 / 客机放行）
-- ============================================================================
do
	local spawned_boss = nil
	local lz_u = make_unit({ x = 100, y = 100, comps = { objective_extract_lz = true } })
	local st = make_state({
		seed = 100,
		enemy = "bugs",
		slaves = { objective_extract_lz = { [lz_u] = { state = { shuttle_state = 0 } } } },
		on_queue_spawn = function(path, pos, rot, cb, args)
			spawned_boss = make_unit({
				path = path, x = pos.x, y = pos.y,
				comps = { enemy = true, health = true },
				states = { health = { hitpoints = 2000, max_hitpoints = 2000, is_dead = false } },
				mstates = { health = { hitpoints = 2000, max_hitpoints = 2000, is_dead = false } },
			})
			cb:on_entity_spawned(spawned_boss)
		end,
	})
	CUR_STATE = st
	B.reset_session(false)
	set_params({ k21_boss_mode = "gate" })

	-- 16.1 首次目标完成时刷出守门首领并拦住撤离
	local lz_inst = { _raw_all_done = true, objective_data = { state = "hidden" } }
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == false, "16.1a 守门首领刷出时拦截撤离")
	check(#st._spawn_calls == 1, "16.1b 守门首领仅刷 1 只")
	check(has_hud_text(st, "撤离首领：未击杀"), "16.1c HUD 提示撤离首领未击杀")
	local d_lz = Vector3.distance(Vector3(spawned_boss.x, spawned_boss.y, 0), Vector3(100, 100, 0))
	check(d_lz >= 14.9 and d_lz <= 25.1, "16.1d 守门首领位置在 LZ 附近 15~25 米")

	-- 16.2 击杀守门首领后下一帧放行
	spawned_boss._states.health.hitpoints = 0
	spawned_boss._states.health.is_dead = true
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == true, "16.2 守门首领阵亡后放行撤离")

	-- 16.3 刷怪失败满 10 秒自动解锁防死锁
	B.reset_session(false)
	CAN_GET_FN = function() return false end
	SIM_TIME = 500.0
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == false, "16.3a 守门首领刷新失败首帧先等待重试")
	SIM_TIME = 510.5
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == true, "16.3b 守门首领刷新失败满 10 秒自动放行防死锁")
	CAN_GET_FN = function() return true end

	-- 16.4 countdown 模式：撤离首次开始时刷 1 只，取消重叫不再刷；活着时显示 HUD
	B.reset_session(false)
	spawned_boss = nil
	st._spawn_calls = {}
	st.spawn_manager.queue_spawn = function(_, path, pos, rot, cb)
		st._spawn_calls[#st._spawn_calls + 1] = { path = path, pos = pos }
		spawned_boss = make_unit({
			path = path, x = pos.x, y = pos.y,
			comps = { enemy = true, health = true },
			states = { health = { hitpoints = 2000, max_hitpoints = 2000, is_dead = false } },
		})
		cb:on_entity_spawned(spawned_boss)
	end
	set_params({ k21_boss_mode = "countdown" })
	st.mission_manager.is_extracting = false
	C.step_k21_countdown_boss(st)
	check(#st._spawn_calls == 0, "16.4a 未开始撤离不刷倒计时首领")
	st.mission_manager.is_extracting = true
	C.step_k21_countdown_boss(st)
	check(#st._spawn_calls == 1 and has_hud_text(st, "撤离首领：未击杀"), "16.4b 首次开始撤离刷 1 只倒计时首领并显示 HUD")
	st.mission_manager.is_extracting = false
	C.step_k21_countdown_boss(st)
	st.mission_manager.is_extracting = true
	C.step_k21_countdown_boss(st)
	check(#st._spawn_calls == 1, "16.4c 离圈取消后再次开启撤离不再刷第 2 只")

	-- 16.5 客机上守门首领门槛直接放行、不刷怪
	local st_g = make_state({ is_server = false, seed = 100 })
	CUR_STATE = st_g
	B.reset_session(false)
	set_params({ k21_boss_mode = "both" })
	local lz_g = { _raw_all_done = true, objective_data = { state = "hidden" } }
	ObjectiveExtractLZComponent.pre_update(lz_g, 0.05)
	check(lz_g.all_objectives_complete == true and #st_g._spawn_calls == 0, "16.5 客机放行门槛且不刷首领")

	set_params({})
end

-- ============================================================================
-- 17. 测试 K21 E150 守圈半径与离圈容忍（表层贡献 + 主从 with_overrides 还原 + 异常还原 + 免撤离失效）
-- ============================================================================
do
	local st = make_state({ seed = 100 })
	CUR_STATE = st
	B.reset_session(false)

	-- 17.1 默认 25/8 不挂表层、不改设置
	set_params({ k21_zone_r = 25, k21_zone_grace = 8 })
	local layer0, sig0 = C.build_enemy_layer()
	check(layer0.units[C.K21_BEACON_PATH] == nil and sig0 == "", "17.1 默认 25m/8s 不生成信标表层")

	-- 17.2 改为 12m/4s：表层贡献 + 主从调用期间覆写且调用后还原
	set_params({ k21_zone_r = 12, k21_zone_grace = 4 })
	local layer1, sig1 = C.build_enemy_layer()
	local uop = layer1.units[C.K21_BEACON_PATH]
	check(type(uop) == "table" and uop["extract_beacon_info.too_far_away_distance"].set == 12
		and uop["extract_beacon_info.too_far_away_time"].set == 4, "17.2a 表层正确写入 12m / 4s")
	local ebi = { too_far_away_distance = 25, too_far_away_time = 8 }
	local ents = { [{}] = { settings = { extract_beacon_info = ebi } } }
	BEACON_SEEN = {}
	ExtractBeaconComponent:update_masters(ents, 0.05)
	ExtractBeaconComponent:update_slaves(ents, 0.05)
	check(#BEACON_SEEN == 2 and BEACON_SEEN[1].dist == 12 and BEACON_SEEN[1].time == 4
		and BEACON_SEEN[2].dist == 12 and BEACON_SEEN[2].time == 4, "17.2b 主从更新期间均读到 12m / 4s")
	check(ebi.too_far_away_distance == 25 and ebi.too_far_away_time == 8, "17.2c 更新结束后原设置表完整还原")

	-- 17.3 原函数抛错后也必须还原设置表
	ExtractBeaconComponent._throw = true
	local ok_eb = pcall(ExtractBeaconComponent.update_masters, ExtractBeaconComponent, ents, 0.05)
	ExtractBeaconComponent._throw = nil
	check(not ok_eb and ebi.too_far_away_distance == 25 and ebi.too_far_away_time == 8, "17.3 异常抛错后设置表仍完整还原")

	-- 17.4 开启 k21_instant_win_on 时 E150 失效
	set_params({ k21_zone_r = 12, k21_zone_grace = 4, k21_instant_win_on = true })
	local layer2 = C.build_enemy_layer()
	BEACON_SEEN = {}
	ExtractBeaconComponent:update_masters(ents, 0.05)
	check(layer2.units[C.K21_BEACON_PATH] == nil and BEACON_SEEN[1].dist == 25 and BEACON_SEEN[1].time == 8, "17.4 免撤离开时守圈半径/容忍自动失效")

	set_params({})
end

-- ============================================================================
-- 18. 测试 K21 E151 登机窗口（5->6 边沿改一次、<=5s 保留 5 秒语音 +0.5、默认 20s 不改）
-- ============================================================================
do
	local st = make_state({ seed = 100 })
	enhance_mm(st.mission_manager)
	CUR_STATE = st
	B.reset_session(false)
	local lz_comp = { mission_manager = st.mission_manager, entity_manager = st.entity_manager }

	-- 18.1 窗口=10s：5->6 边沿改为 10，后续停留在 6 时正常倒数不再重置
	set_params({ k21_board_window = 10 })
	local lz_st = { shuttle_state = 5, avatars_in_dropship = 0, abandon_timer = 20 }
	local ents = { [{}] = { state = lz_st } }
	ObjectiveExtractLZComponent.update_masters(lz_comp, ents, 0.1)
	check(lz_st.shuttle_state == 5, "18.1a 无人登机保持状态 5")
	lz_st.avatars_in_dropship = 1
	ObjectiveExtractLZComponent.update_masters(lz_comp, ents, 0.1)
	check(lz_st.shuttle_state == 6 and approx(lz_st.abandon_timer, 10.0), "18.1b 5->6 边沿登机窗口设为 10 秒")
	ObjectiveExtractLZComponent.update_masters(lz_comp, ents, 1.0)
	check(approx(lz_st.abandon_timer, 9.0), "18.1c 后续帧正常倒数不再被覆写回 10")

	-- 18.2 窗口=5s（<=5s）：设 5.5 保留原版 5 秒提示语音；窗口=3s 设 3.5
	set_params({ k21_board_window = 5 })
	local lz_st5 = { shuttle_state = 5, avatars_in_dropship = 1, abandon_timer = 20 }
	ObjectiveExtractLZComponent.update_masters(lz_comp, { [{}] = { state = lz_st5 } }, 0.1)
	check(lz_st5.shuttle_state == 6 and approx(lz_st5.abandon_timer, 5.5), "18.2a 窗口=5s 设 5.5 保留 5 秒语音")
	set_params({ k21_board_window = 3 })
	local lz_st3 = { shuttle_state = 5, avatars_in_dropship = 1, abandon_timer = 20 }
	ObjectiveExtractLZComponent.update_masters(lz_comp, { [{}] = { state = lz_st3 } }, 0.1)
	check(lz_st3.shuttle_state == 6 and approx(lz_st3.abandon_timer, 3.5), "18.2b 窗口=3s 设 3.5")

	-- 18.3 默认 20s 不改原版值
	set_params({ k21_board_window = 20 })
	local lz_st20 = { shuttle_state = 5, avatars_in_dropship = 1, abandon_timer = 20 }
	ObjectiveExtractLZComponent.update_masters(lz_comp, { [{}] = { state = lz_st20 } }, 0.1)
	check(approx(lz_st20.abandon_timer, 20.0), "18.3 默认 20s 保持原版 20")

	set_params({})
end

-- ============================================================================
-- 19. 测试 K21 E153 全员登机令（单人不判、2 人差 1 判负并拦赢与拦 extraction_done、热加入豁免、死后消失已落地算在内、0 人不误判、2/2 正常胜利）
-- ============================================================================
do
	-- 19.1 单人局不触发
	local av1 = make_unit({ x = 10, y = 10, comps = { health = true }, states = { health = { hitpoints = 100, is_dead = false } } })
	local st1 = make_state({ seed = 100, players = { make_full_player(av1, { owner = 1 }) } })
	enhance_mm(st1.mission_manager)
	CUR_STATE = st1
	B.reset_session(false)
	set_params({ k21_all_aboard_on = true })
	local lz1 = { mission_manager = st1.mission_manager, entity_manager = st1.entity_manager }
	local s1 = { shuttle_state = 6, avatars_in_dropship = 1, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz1, { [{}] = { state = s1 } }, 0.1)
	ObjectiveExtractLZComponent.update_masters(lz1, { [{}] = { state = s1 } }, 0.1)
	check(C._mission_fail_pending == nil and st1.mission_manager.mission_completed == true, "19.1 单人局 1/1 正常登机胜利不触发全员登机令")

	-- 19.2 2 人局仅 1 人登机起飞：挡住 set_mission_completed 与 set_extraction_done，走唯一判负通道
	local av2 = make_unit({ x = 20, y = 20, comps = { health = true }, states = { health = { hitpoints = 100, is_dead = false } } })
	local st2 = make_state({
		seed = 100,
		players = {
			make_full_player(av1, { owner = 1 }),
			make_full_player(av2, { owner = 2 }),
		},
	})
	enhance_mm(st2.mission_manager)
	CUR_STATE = st2
	B.reset_session(false)
	SIM_TIME = 600.0
	set_params({ k21_all_aboard_on = true })
	local lz2 = { mission_manager = st2.mission_manager, entity_manager = st2.entity_manager }
	local s2 = { shuttle_state = 6, avatars_in_dropship = 1, abandon_timer = 0.05 }
	-- 帧 N：6->7
	ObjectiveExtractLZComponent.update_masters(lz2, { [{}] = { state = s2 } }, 0.1)
	check(s2.shuttle_state == 7 and C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "有队友没登上穿梭机", "19.2a 2 人局仅 1 人登机起飞立即进入判负通道")
	-- 帧 N+1：原版在状态 7 会同时调 set_mission_completed 与 set_extraction_done，必须全部被挡
	ObjectiveExtractLZComponent.update_masters(lz2, { [{}] = { state = s2 } }, 0.1)
	check(st2.mission_manager._win_calls == 0 and st2.mission_manager._ext_done_calls == 0, "19.2b 状态 7 的 set_mission_completed 与 set_extraction_done 均被挡住")
	-- 2.5 秒后走 do_abort_mission
	SIM_TIME = 602.6
	C._step_mission_fail(st2)
	check(st2._get_abort_calls() == 1 and st2.abort_mission == true, "19.2c 2.5 秒后通过 do_abort_mission 判负")

	-- 19.3 热加入还没落地的队友不计入应登机人数（1 个老玩家 + 1 个未落地热加入 -> 1 人登机正常胜利）
	local p_hotjoin = make_full_player(nil, { owner = 9, is_first_spawn = true, spawn_timer = 5.0 })
	local st3 = make_state({
		seed = 100,
		players = {
			make_full_player(av1, { owner = 1 }),
			p_hotjoin,
		},
	})
	enhance_mm(st3.mission_manager)
	CUR_STATE = st3
	B.reset_session(false)
	SIM_TIME = 620.0
	local lz3 = { mission_manager = st3.mission_manager, entity_manager = st3.entity_manager }
	local s3 = { shuttle_state = 6, avatars_in_dropship = 1, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz3, { [{}] = { state = s3 } }, 0.1)
	ObjectiveExtractLZComponent.update_masters(lz3, { [{}] = { state = s3 } }, 0.1)
	check(C._mission_fail_pending == nil and st3.mission_manager.mission_completed == true, "19.3 刚热加入未落地队友不误判负")

	-- 19.4a 已阵亡尸体消失（avatar_unit=nil）的队友不要求上船，存活 1 人登机正常胜利
	local av_dead = make_unit({ x = 30, y = 30, comps = { health = true }, states = { health = { hitpoints = 100, is_dead = false } } })
	local p_dead = make_full_player(av_dead, { owner = 3 })
	local st4 = make_state({
		seed = 100,
		players = { make_full_player(av1, { owner = 1 }), p_dead },
	})
	enhance_mm(st4.mission_manager)
	CUR_STATE = st4
	B.reset_session(false)
	C._track_landed_players(st4)
	p_dead.player_go:set("avatar_unit", nil)
	local lz4 = { mission_manager = st4.mission_manager, entity_manager = st4.entity_manager }
	local s4 = { shuttle_state = 6, avatars_in_dropship = 1, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz4, { [{}] = { state = s4 } }, 0.1)
	ObjectiveExtractLZComponent.update_masters(lz4, { [{}] = { state = s4 } }, 0.1)
	check(C._mission_fail_pending == nil and st4.mission_manager.mission_completed == true, "19.4a 已阵亡尸体消失队友不要求上船，存活 1 人登机正常胜利")

	-- 19.4b 已阵亡但尸体尚在（is_dead=true）的队友也不要求上船，存活 1 人登机正常胜利
	local av_corpse = make_unit({ x = 35, y = 35, comps = { health = true }, states = { health = { hitpoints = 0, is_dead = true } } })
	local st4b = make_state({
		seed = 100,
		players = { make_full_player(av1, { owner = 1 }), make_full_player(av_corpse, { owner = 4 }) },
	})
	enhance_mm(st4b.mission_manager)
	CUR_STATE = st4b
	B.reset_session(false)
	local lz4b = { mission_manager = st4b.mission_manager, entity_manager = st4b.entity_manager }
	local s4b = { shuttle_state = 6, avatars_in_dropship = 1, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz4b, { [{}] = { state = s4b } }, 0.1)
	ObjectiveExtractLZComponent.update_masters(lz4b, { [{}] = { state = s4b } }, 0.1)
	check(C._mission_fail_pending == nil and st4b.mission_manager.mission_completed == true, "19.4b 已阵亡尸体尚在队友不要求上船，存活 1 人登机正常胜利")

	-- 19.4c 3 人局 1 人阵亡 2 人存活，但只有 1 人上船：应判负；2 活人全上船正常胜利
	local p_ex1 = make_full_player(nil, { owner = 1 })
	p_ex1.player_go:set("has_extracted", true)
	local p_dead3 = make_full_player(nil, { owner = 3 })
	local st4c = make_state({
		seed = 100,
		players = { p_ex1, make_full_player(av2, { owner = 2 }), p_dead3 },
	})
	enhance_mm(st4c.mission_manager)
	CUR_STATE = st4c
	B.reset_session(false)
	local lz4c = { mission_manager = st4c.mission_manager, entity_manager = st4c.entity_manager }
	local s4c = { shuttle_state = 6, avatars_in_dropship = 1, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz4c, { [{}] = { state = s4c } }, 0.1)
	check(C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "有队友没登上穿梭机", "19.4c 3 人局 1 死 2 活仅 1 人上船仍判负")

	B.reset_session(false)
	local s4d = { shuttle_state = 6, avatars_in_dropship = 2, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz4c, { [{}] = { state = s4d } }, 0.1)
	ObjectiveExtractLZComponent.update_masters(lz4c, { [{}] = { state = s4d } }, 0.1)
	check(C._mission_fail_pending == nil and st4c.mission_manager.mission_completed == true, "19.4d 3 人局 1 死 2 活 2 人全上船正常胜利")

	-- 19.5 0 人登机不误触发 E153；2/2 全员登机正常胜利
	local st5 = make_state({
		seed = 100,
		players = { make_full_player(av1, { owner = 1 }), make_full_player(av2, { owner = 2 }) },
	})
	enhance_mm(st5.mission_manager)
	CUR_STATE = st5
	B.reset_session(false)
	local lz5 = { mission_manager = st5.mission_manager, entity_manager = st5.entity_manager }
	local s5_zero = { shuttle_state = 6, avatars_in_dropship = 0, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz5, { [{}] = { state = s5_zero } }, 0.1)
	check(C._mission_fail_pending == nil, "19.5a 0 人登机不误触发全员登机令")
	local s5_full = { shuttle_state = 6, avatars_in_dropship = 2, abandon_timer = 0.05 }
	ObjectiveExtractLZComponent.update_masters(lz5, { [{}] = { state = s5_full } }, 0.1)
	ObjectiveExtractLZComponent.update_masters(lz5, { [{}] = { state = s5_full } }, 0.1)
	check(C._mission_fail_pending == nil and st5.mission_manager.mission_completed == true, "19.5b 2/2 全员登机正常胜利")

	set_params({})
end

-- ============================================================================
-- 20. 测试 K21 E152 撤离期攻势（波次节奏倍率、立刻+每 30s 拉警报、同屏上限 +8 封顶 48、取消立刻恢复、免撤离失效）
-- ============================================================================
do
	local enc_calls = 0
	local av1 = make_unit({ x = 50, y = 50, comps = { health = true }, states = { health = { hitpoints = 100, is_dead = false } } })
	local st = make_state({
		seed = 100,
		players = { make_full_player(av1, { owner = 1 }) },
	})
	st.encounter_manager = {
		disabled = false,
		encounters_disabled = false,
		selected_waves = {},
		time_since_last_encounter_started = 0,
		count_remaining_encounter = function() return 99 end,
		start_encounter = function(self, pos)
			enc_calls = enc_calls + 1
		end,
	}
	CUR_STATE = st
	B.reset_session(false)
	SIM_TIME = 700.0
	set_params({ k21_ext_wave = 0.4, k21_ext_assault_on = true })

	-- 20.1 未撤离时波次节奏与上限均不变
	st.mission_manager.is_extracting = false
	local p0 = C.spawn_pacing_extra(st)
	local l0 = C.build_spawn_layer(st)
	C.step_k21_extract_assault(st)
	check(approx(p0.wave_interval, 1.0) and l0.cap == 0 and enc_calls == 0, "20.1 未撤离时 E152 不加波次/不加同屏/不拉警报")

	-- 20.2 开始撤离：波次倍率 0.4、同屏 16+8=24、立刻拉 1 次警报
	st.mission_manager.is_extracting = true
	local p1 = C.spawn_pacing_extra(st)
	local l1 = C.build_spawn_layer(st)
	C.step_k21_extract_assault(st)
	check(approx(p1.wave_interval, 0.4), "20.2a 撤离期波次间隔倍率 0.4")
	check(l1.cap == 24, "20.2b 撤离总攻同屏上限 16+8=24")
	check(enc_calls == 1, "20.2c 撤离开始立刻拉 1 次警报")

	-- 20.3 若已有高上限 44，叠 +8 封顶 48
	set_params({ k21_ext_wave = 0.4, k21_ext_assault_on = true, k19_cap = 44 })
	local l_cap = C.build_spawn_layer(st)
	check(l_cap.cap == 48, "20.3 同屏上限 +8 封顶 48")
	set_params({ k21_ext_wave = 0.4, k21_ext_assault_on = true })

	-- 20.4 过 29s 不再拉，满 30s 拉第 2 次
	SIM_TIME = 729.0
	C.step_k21_extract_assault(st)
	check(enc_calls == 1, "20.4a 29s 未到间隔不重复拉警报")
	SIM_TIME = 730.5
	C.step_k21_extract_assault(st)
	check(enc_calls == 2, "20.4b 满 30s 拉第 2 次警报")

	-- 20.5 离圈取消撤离：节奏与上限立即恢复
	st.mission_manager.is_extracting = false
	C.step_k21_extract_assault(st)
	local p2 = C.spawn_pacing_extra(st)
	local l2 = C.build_spawn_layer(st)
	check(approx(p2.wave_interval, 1.0) and l2.cap == 0 and C._k21_assault_active == false, "20.5 离圈取消撤离后攻势立即恢复")

	-- 20.6 免撤离开启时 E152 不生效
	st.mission_manager.is_extracting = true
	set_params({ k21_ext_wave = 0.4, k21_ext_assault_on = true, k21_instant_win_on = true })
	local p3 = C.spawn_pacing_extra(st)
	local l3 = C.build_spawn_layer(st)
	check(approx(p3.wave_interval, 1.0) and l3.cap == 0, "20.6 免撤离开时撤离期攻势失效")

	set_params({})
end

-- ============================================================================
-- 21. 测试 K21 E154 做完即凯旋（常规目标全完 -> 本机活着潜兵置 has_extracted+无敌、死人不置、远端不置、房主 3s 判胜、与 E155 冲突让位）
-- ============================================================================
do
	local av_alive = make_unit({ x = 10, y = 10, comps = { health = true }, states = { health = { hitpoints = 100, is_dead = false } } })
	local av_dead = make_unit({ x = 12, y = 12, comps = { health = true }, states = { health = { hitpoints = 0, is_dead = true } } })
	local av_remote = make_unit({ x = 14, y = 14, comps = { health = true }, states = { health = { hitpoints = 100, is_dead = false } } })
	local p_alive = make_full_player(av_alive, { owner = 1, owned = true })
	local p_dead = make_full_player(av_dead, { owner = 1, owned = true })
	local p_remote = make_full_player(av_remote, { owner = 2, owned = false })
	local objs = {
		{ name = "obj_a", state = "complete" },
		{ name = "obj_b", state = "pending" },
		{ name = "mission_objective_extract", type = "objective_extract_lz", state = "hidden" },
	}
	local st = make_state({
		is_server = true,
		seed = 100,
		players = { p_alive, p_dead, p_remote },
	})
	enhance_mm(st.mission_manager, { objectives = objs })
	CUR_STATE = st
	B.reset_session(false)
	SIM_TIME = 800.0
	HEALTH_CMDS = {}
	set_params({ k21_instant_win_on = true, k21_need_samples = 20 })

	-- 21.1 尚有未完成常规目标时不触发
	C.step_k21_instant_win(st)
	check(C._k21_instant_at == nil and p_alive.player_go:get("has_extracted") == false, "21.1 未完成所有常规目标时不触发凯旋")

	-- 21.2 全部常规目标完成：不投撤离信标、仅本机活着潜兵设 has_extracted + 无敌、HUD 倒计时
	objs[2].state = "complete"
	local lz_inst = { _raw_all_done = true, objective_data = { state = "hidden" } }
	ObjectiveExtractLZComponent.pre_update(lz_inst, 0.05)
	check(lz_inst.all_objectives_complete == false, "21.2a 免撤离期间压住撤离信标不投放")
	C.step_k21_instant_win(st)
	check(C._k21_instant_at ~= nil, "21.2b 进入 3 秒凯旋倒计时")
	check(p_alive.player_go:get("has_extracted") == true, "21.2c 本机活着潜兵置 has_extracted=true")
	check(p_dead.player_go:get("has_extracted") == false, "21.2d 已死亡潜兵不置 has_extracted")
	check(p_remote.player_go:get("has_extracted") == false, "21.2e 远端玩家不越权置 has_extracted")
	local inv_set = false
	for _, cmd in ipairs(HEALTH_CMDS) do
		if cmd.u == av_alive and cmd.cmd == "set_invincible" and cmd.val == true then inv_set = true end
	end
	check(inv_set, "21.2f 3 秒期间给本机活着潜兵加无敌保护")
	check(has_hud_text(st, "任务完成：") and has_hud_text(st, "凯旋"), "21.2g 显示凯旋倒计时 HUD")

	-- 21.3 2.5s 尚未判胜，满 3.0s 房主调 set_mission_completed & set_extraction_done
	SIM_TIME = 802.5
	C.step_k21_instant_win(st)
	check(st.mission_manager.mission_completed == false and st.mission_manager.extraction_done == false, "21.3a 未满 3 秒暂不结束")
	SIM_TIME = 803.1
	C.step_k21_instant_win(st)
	check(st.mission_manager.mission_completed == true and st.mission_manager.extraction_done == true, "21.3b 满 3 秒房主触发胜利与撤离完成")

	-- 21.4 客机仅置自己 has_extracted，不调 set_mission_completed
	local p_cli = make_full_player(av_alive, { owner = 2, owned = true })
	local st_c = make_state({ is_server = false, seed = 100, players = { p_cli } })
	enhance_mm(st_c.mission_manager, { objectives = { { name = "obj_a", state = "complete" } } })
	CUR_STATE = st_c
	B.reset_session(false)
	SIM_TIME = 820.0
	C.step_k21_instant_win(st_c)
	SIM_TIME = 824.0
	C.step_k21_instant_win(st_c)
	check(p_cli.player_go:get("has_extracted") == true and st_c.mission_manager.mission_completed == false, "21.4 客机只置自己 has_extracted 不越权判胜")

	-- 21.5 与 E155 同开且有目标失败时让位给 E155 判负，不抢先凯旋
	local st_cf = make_state({ is_server = true, seed = 100, players = { make_full_player(av_alive, { owner = 1, owned = true }) } })
	enhance_mm(st_cf.mission_manager, { objectives = { { name = "obj_a", state = "failed" }, { name = "obj_b", state = "complete" } } })
	CUR_STATE = st_cf
	B.reset_session(false)
	set_params({ k21_instant_win_on = true, k22_obj_fail_on = true })
	C.step_k21_instant_win(st_cf)
	check(C._k21_instant_at == nil, "21.5 与 E155 同开且有目标失败时让位给判负不抢先判赢")

	set_params({})
end

-- ============================================================================
-- 22. 测试 K22 E155 任意目标失败即判败 & E156 杀敌红线
-- ============================================================================
do
	local objs = {
		{ name = "escort_1", state = "pending" },
		{ name = "sweep_1", state = "pending" },
		{ name = "mission_objective_extract", type = "objective_extract_lz", state = "hidden" },
	}
	local st = make_state({ is_server = true, seed = 100 })
	enhance_mm(st.mission_manager, { objectives = objs })
	CUR_STATE = st
	B.reset_session(false)
	SIM_TIME = 900.0
	set_params({ k22_obj_fail_on = true })

	-- 22.1 首轮建立基线、扫雷变 complete 不误判
	C.step_k22_obj_fail(st)
	objs[2].state = "complete"
	C.step_k22_obj_fail(st)
	check(C._mission_fail_pending == nil, "22.1 目标完成（含扫雷）不误触发 E155")

	-- 22.2 护送目标由 pending 变 failed -> 立即进入判负通道
	objs[1].state = "failed"
	C.step_k22_obj_fail(st)
	check(C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "任务目标失败", "22.2 目标由 pending 变 failed 触发判负")

	-- 22.3 客机不判负
	local st_c = make_state({ is_server = false, seed = 100 })
	enhance_mm(st_c.mission_manager, { objectives = { { name = "escort_1", state = "pending" } } })
	CUR_STATE = st_c
	B.reset_session(false)
	C.step_k22_obj_fail(st_c)
	st_c.mission_manager.objectives[1].state = "failed"
	C.step_k22_obj_fail(st_c)
	check(C._mission_fail_pending == nil, "22.3 客机上不触发 E155 判负")

	-- 22.4 E156 杀敌红线：<=限额安全，超限立即判负；客机 HUD 带“以房主为准”
	local st_k = make_state({ is_server = true, seed = 100 })
	enhance_mm(st_k.mission_manager)
	CUR_STATE = st_k
	B.reset_session(false)
	set_params({ k22_kill_limit = 2 })
	kill_enemy_via_scan(st_k, 1)
	kill_enemy_via_scan(st_k, 2)
	check(C._mission_fail_pending == nil and has_hud_text(st_k, "杀敌额度：剩 0 只"), "22.4a 杀敌恰好等于限额 2 不判负且 HUD 剩 0")
	kill_enemy_via_scan(st_k, 3)
	check(C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "杀敌数超过红线", "22.4b 杀敌 3 > 2 触发判负")

	local st_kc = make_state({ is_server = false, seed = 100 })
	CUR_STATE = st_kc
	B.reset_session(false)
	check(has_hud_text(st_kc, "杀敌额度：剩 2 只（以房主为准）"), "22.4c 客机杀敌额度 HUD 附“以房主为准”提示")

	set_params({})
end

-- ============================================================================
-- 23. 测试 K22 E157 阵亡红线 & E158 限时（含全正式关卡生效、训练场关、最后 60s 红字、起飞不判）
-- ============================================================================
do
	-- 23.1 零死红线（k22_death_limit=0）在 Boss 关也生效
	local st_b = make_state({ is_server = true, seed = 300 })
	st_b.player_deaths = 0
	enhance_mm(st_b.mission_manager)
	CUR_STATE = st_b
	B.reset_session(false)
	set_params({ k22_death_limit = 0 })
	C.step_k22_limits(st_b)
	check(C._mission_fail_pending == nil and has_hud_text(st_b, "阵亡额度：剩 0 次"), "23.1a 零死红线 0 阵亡不判负")
	st_b.player_deaths = 1
	C.step_k22_limits(st_b)
	check(C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "触发零死红线", "23.1b Boss 关第 1 次阵亡触发零死红线")

	-- 23.2 训练场不生效
	local st_tr = make_state({ is_server = true, seed = 100, is_training = true })
	st_tr.player_deaths = 5
	CUR_STATE = st_tr
	B.reset_session(false)
	C.step_k22_limits(st_tr)
	check(C._mission_fail_pending == nil, "23.2 训练场不触发阵亡红线")

	-- 23.3 E158 限时：3 分钟（180s），剩 50s 红字，超 180s 判负；撤离已起飞不判负
	local st_t = make_state({ is_server = true, seed = 200 })
	enhance_mm(st_t.mission_manager)
	CUR_STATE = st_t
	B.reset_session(false)
	set_params({ k22_time_limit = 3 })
	B._mission_elapsed = 130.0
	C.step_k22_limits(st_t)
	check(C._mission_fail_pending == nil and has_hud_text(st_t, "剩余时间：00:50"), "23.3a 限时剩余 00:50 正常显示未判负")
	-- 核对最后 60s 颜色为红 (r=255, g=80, b=80)
	local hud_k22 = B._hud_providers["k22_iron_rules"].fn(st_t, SIM_TIME)
	check(type(hud_k22) == "table" and hud_k22[1][2].r == 255 and hud_k22[1][2].g == 80, "23.3b 最后 60 秒红字告警")
	-- 撤离已起飞（extraction_done=true）即使超时也不判负且隐藏倒计时
	st_t.mission_manager.extraction_done = true
	B._mission_elapsed = 200.0
	C.step_k22_limits(st_t)
	check(C._mission_fail_pending == nil and not has_hud_text(st_t, "剩余时间："), "23.3c 撤离已起飞超时不判负且隐藏倒计时")
	-- 未撤离超时判负
	st_t.mission_manager.extraction_done = false
	C.step_k22_limits(st_t)
	check(C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "任务超时", "23.3d 超过 3 分钟触发超时判负")

	set_params({})
end

-- ============================================================================
-- 24. 测试 K22 E160 受击红线（初始不误计、关/开护盾、防抖、加血/倒地流血/关盾忽略、站立秒杀捕获）
-- ============================================================================
do
	local av1 = make_unit({
		x = 10, y = 10,
		comps = { health = true, shield = true },
		states = {
			health = { hitpoints = 100, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = false },
			shield = { shield_activated = true, shieldpoints = 150, max_shieldpoints = 150 },
		},
	})
	local st = make_state({
		is_server = true,
		seed = 100,
		players = { make_full_player(av1, { owner = 1 }) },
	})
	enhance_mm(st.mission_manager)
	CUR_STATE = st
	B.reset_session(false)
	SIM_TIME = 1000.0
	set_params({ k22_hit_limit = 2, k22_hit_shield_on = false, k22_hit_debounce = 1.2 })

	-- 24.1 首次采样只建基线，不误计
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 0, "24.1 首次采样建基线计数为 0")

	-- 24.2 关护盾计入时，仅护盾掉值不计受击
	av1._states.shield.shieldpoints = 90
	SIM_TIME = 1002.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 0, "24.2 k22_hit_shield_on=false 时护盾掉值不计")

	-- 24.3 站立掉血计 1 次，0.5s 内连击被防抖合并，1.3s 后再掉血计第 2 次
	av1._states.health.hitpoints = 80
	SIM_TIME = 1003.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 1, "24.3a 站立首次掉血计 1 次")
	av1._states.health.hitpoints = 60
	SIM_TIME = 1003.5
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 1, "24.3b 0.5s 内连击被 1.2s 防抖合并")
	-- 加血不计
	av1._states.health.hitpoints = 100
	SIM_TIME = 1005.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 1, "24.3c 回血不计受击")

	-- 24.4 站立被打倒计 1 次，随后倒地每帧流血绝不重复计数
	av1._states.health.hitpoints = -10
	av1._states.health.is_downed = true
	SIM_TIME = 1007.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 2 and C._mission_fail_pending == nil, "24.4a 站立被打倒计第 2 次（等于上限 2 暂不判负）")
	av1._states.health.hitpoints = -25
	SIM_TIME = 1009.0
	C.step_k22_hit_limit(st)
	av1._states.health.hitpoints = -40
	SIM_TIME = 1011.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 2, "24.4b 倒地期间持续流血不计受击")

	-- 24.5 开启护盾计入：脱盾/关盾不计，激活态护盾掉值计 1 次并触发超限判负
	av1._states.health.hitpoints = 100
	av1._states.health.is_downed = false
	av1._states.shield.shield_activated = true
	av1._states.shield.shieldpoints = 150
	set_params({ k22_hit_limit = 2, k22_hit_shield_on = true, k22_hit_debounce = 1.0 })
	SIM_TIME = 1013.0
	C.step_k22_hit_limit(st) -- 同步拉起并更新 prev_sh
	-- 关盾（shield_activated=false, shieldpoints=0）不计
	av1._states.shield.shield_activated = false
	av1._states.shield.shieldpoints = 0
	SIM_TIME = 1015.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 2, "24.5a 关闭/卸下 SH-20 护盾不误计受击")
	-- 重新开启护盾（0->150）不计，随后护盾被打掉 150->100 计第 3 次判负
	av1._states.shield.shield_activated = true
	av1._states.shield.shieldpoints = 150
	SIM_TIME = 1017.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 2, "24.5b 重新开盾不误计")
	av1._states.shield.shieldpoints = 100
	SIM_TIME = 1019.0
	C.step_k22_hit_limit(st)
	check(C._k22_hit_count == 3 and C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "受击次数超过红线", "24.5c 开护盾计入时 SH-20 掉值计第 3 次并判负")

	-- 24.6 零伤挑战（k22_hit_limit=0）站立被一击秒杀直接捕获并判负
	local av_os = make_unit({
		x = 15, y = 15,
		comps = { health = true },
		states = { health = { hitpoints = 100, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = false } },
	})
	local st_os = make_state({ is_server = true, seed = 100, players = { make_full_player(av_os, { owner = 1 }) } })
	enhance_mm(st_os.mission_manager)
	CUR_STATE = st_os
	B.reset_session(false)
	SIM_TIME = 1100.0
	set_params({ k22_hit_limit = 0, k22_hit_shield_on = false, k22_hit_debounce = 1.2 })
	C.step_k22_hit_limit(st_os)
	av_os._states.health.hitpoints = -120
	av_os._states.health.is_dead = true
	SIM_TIME = 1101.0
	C.step_k22_hit_limit(st_os)
	check(C._k22_hit_count == 1 and C._mission_fail_pending ~= nil and C._mission_fail_pending.reason == "受到伤害（无伤挑战失败）", "24.6 无伤挑战站立一击秒杀立即捕获判负")

	set_params({})
end

-- ============================================================================
-- 25. K21 / K22 跨局清理与全部 9 + 5 预设参数读值核对
-- ============================================================================
do
	B.reset_session(true)
	check(C._mission_kill_count == 0 and C._k21_gate_boss.state == "idle", "25.1 跨局清零杀敌数与守门首领")
	check(C._k21_cd_boss_spawned == false and C._k21_all_aboard_failed == false and C._k21_instant_at == nil, "25.2 跨局清零倒计时首领、登机判负与凯旋状态")
	check(C._k22_hit_count == 0 and next(C._k22_hit_track) == nil and next(C._k22_obj_states) == nil, "25.3 跨局清零 K22 受击与目标状态表")

	-- K21 全部 9 个预设读值
	set_params({ k21_need_samples = 10 })
	check(C.num("k21_need_samples", 0, 0, 30) == 10, "25.4 K21 预设样本撤离任务")
	set_params({ k21_need_kills = 150 })
	check(C.num("k21_need_kills", 0, 0, 500) == 150, "25.5 K21 预设血债撤离任务")
	set_params({ k21_boss_mode = "gate" })
	check(C.p("k21_boss_mode", "off") == "gate", "25.6 K21 预设撤离守门怪")
	set_params({ k21_boss_mode = "countdown" })
	check(C.p("k21_boss_mode", "off") == "countdown", "25.7 K21 预设撤离压轴首领")
	set_params({ k21_zone_r = 12, k21_zone_grace = 4 })
	check(C.num("k21_zone_r", 25, 8, 30) == 12 and C.num("k21_zone_grace", 8, 3, 15) == 4, "25.8 K21 预设死守小圈撤离")
	set_params({ k21_board_window = 6 })
	check(C.num("k21_board_window", 20, 3, 30) == 6, "25.9 K21 预设极限登机窗口")
	set_params({ k21_all_aboard_on = true })
	check(C.on("k21_all_aboard_on", false) == true, "25.10 K21 预设一个都不能少")
	set_params({ k21_ext_wave = 0.5, k21_ext_assault_on = true })
	check(approx(C.num("k21_ext_wave", 1.0, 0.25, 1.0), 0.5) and C.on("k21_ext_assault_on", false) == true, "25.11 K21 预设绝境守点总攻")
	set_params({ k21_instant_win_on = true })
	check(C.on("k21_instant_win_on", false) == true, "25.12 K21 预设做完即凯旋")

	-- K22 全部 5 个预设读值
	set_params({ k22_obj_fail_on = true })
	check(C.on("k22_obj_fail_on", false) == true, "25.13 K22 预设完美主义零失误")
	set_params({ k22_kill_limit = 30 })
	check(C.num("k22_kill_limit", 0, 0, 100) == 30, "25.14 K22 预设潜行少杀限额")
	set_params({ k22_death_limit = 0 })
	check(C.num("k22_death_limit", -1, -1, 10) == 0, "25.15 K22 预设阵亡红线铁人令")
	set_params({ k22_time_limit = 10 })
	check(C.num("k22_time_limit", 0, 0, 30) == 10, "25.16 K22 预设十分钟竞速局")
	set_params({ k22_hit_limit = 0 })
	check(C.num("k22_hit_limit", -1, -1, 20) == 0, "25.17 K22 预设无伤挑战")

	set_params({})
end

print(string.format("HELLBOX_MISSION_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then
	os.exit(1)
end
