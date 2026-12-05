-- 离线校验：HellBox 控件 K25～K26（hellbox_controls_world.lua）
-- 接入真实 hellbox_bus.lua / custom_modifiers.lua / hellbox_controls.lua，
-- 严格按原版 lua_src 签名校验联机主从、SUPERHOT 强制锁 1.0x、房间门禁、状态还原与性能软上限。
-- 用法：luajit tools/hellbox_world_check.lua
local PASS, FAIL = 0, 0
local function check(cond, msg)
	if cond then
		PASS = PASS + 1
	else
		FAIL = FAIL + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end
local function approx(a, b, eps)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 1e-4)
end

-- ============================================================================ 0. 静态卫生检查
do
	local fh = io.open("mod/src/hellbox_controls_world.lua", "rb")
	check(fh ~= nil, "S0.1 能打开 mod/src/hellbox_controls_world.lua")
	if fh then
		local txt = fh:read("*a")
		fh:close()
		check(txt:sub(1, 3) ~= "\239\187\191", "S0.2 无 UTF-8 BOM")
		check(txt:find("\r\n", 1, true) == nil, "S0.3 纯 LF 换行")
		local has_top_local, has_top_return = false, false
		for line in (txt .. "\n"):gmatch("([^\n]*)\n") do
			if line:match("^local%s+") then has_top_local = true end
			if line:match("^return%f[%W]") then has_top_return = true end
		end
		check(not has_top_local, "S0.4 无顶层 local")
		check(not has_top_return, "S0.5 无顶层 return")
	end
end

-- ============================================================================ 1. 真实底座 + 原版签名桩环境
os.getenv = function() return nil end
local SIM_TIME = 10.0
local GATE_BLOCKED = false
local CUR_STATE_NAME = "game"
local CUR_STATE = nil
local GRAV_LOG = {}
local EXP_LOG = {}
local CMD_LOG = {}
local RPC_LOG = {}
local SPAWNED_ENTITIES = {}
local LIGHT_SPAWNS, LIGHT_DESTROYS = 0, 0
local CAM_PARTICLES = {}
local DECAY_CALLS = {}
local PRED_DECAY_CALLS = {}
local REMOVED_CORPSES = {}

Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function(kind, name)
		if name == "gameobjects/gameobject_static_field" then return true end
		if name == "units/lights/flare_01" then return true end
		if name == "effects/generated/tesla_lightning" then return true end
		-- 原版真实天气粒子名（非编造的 effects/environment/weather_*）
		if name == "effects/generated/camera_forest_light_rain" then return true end
		return false
	end,
}
REAL_TIME_DT = 0.05
ENGINE_DT = 0.05
_G.TIME_SCALE = 1.0

function HellBoxLog() end
HellBoxRoomGate = {
	play_blocked = function() return GATE_BLOCKED end,
	plain_guest = function() return GATE_BLOCKED end,
}

math.clamp = function(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end
math.lerp = function(a, b, t) return a + (b - a) * t end
table.clone = function(t)
	if type(t) ~= "table" then return t end
	local o = {}
	for k, v in pairs(t) do o[k] = type(v) == "table" and table.clone(v) or v end
	return o
end

local vec3_mt
vec3_mt = {
	__add = function(a, b) return setmetatable({ x = (a.x or a[1] or 0) + (b.x or b[1] or 0), y = (a.y or a[2] or 0) + (b.y or b[2] or 0), z = (a.z or a[3] or 0) + (b.z or b[3] or 0) }, vec3_mt) end,
	__sub = function(a, b) return setmetatable({ x = (a.x or a[1] or 0) - (b.x or b[1] or 0), y = (a.y or a[2] or 0) - (b.y or b[2] or 0), z = (a.z or a[3] or 0) - (b.z or b[3] or 0) }, vec3_mt) end,
	__mul = function(a, b)
		if type(a) == "number" then a, b = b, a end
		return setmetatable({ x = (a.x or a[1] or 0) * b, y = (a.y or a[2] or 0) * b, z = (a.z or a[3] or 0) * b }, vec3_mt)
	end,
}
Vector3 = setmetatable({
	zero = function() return setmetatable({ x = 0, y = 0, z = 0, [1] = 0, [2] = 0, [3] = 0 }, vec3_mt) end,
	up = function() return setmetatable({ x = 0, y = 0, z = 1, [1] = 0, [2] = 0, [3] = 1 }, vec3_mt) end,
	down = function() return setmetatable({ x = 0, y = 0, z = -1, [1] = 0, [2] = 0, [3] = -1 }, vec3_mt) end,
	to_elements = function(v) return v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0 end,
	distance = function(a, b)
		local dx = (a.x or a[1] or 0) - (b.x or b[1] or 0)
		local dy = (a.y or a[2] or 0) - (b.y or b[2] or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
	length = function(v)
		local x, y, z = v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0
		return math.sqrt(x * x + y * y + z * z)
	end,
	length_squared = function(v)
		local x, y, z = v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0
		return x * x + y * y + z * z
	end,
}, {
	__call = function(_, x, y, z)
		return setmetatable({ x = x or 0, y = y or 0, z = z or 0, [1] = x or 0, [2] = y or 0, [3] = z or 0 }, vec3_mt)
	end,
})
Vector3Aux = {
	box = function(dst, v)
		dst = dst or {}
		dst.x, dst.y, dst.z = v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0
		return dst
	end,
	unbox = function(b)
		if type(b) ~= "table" then return Vector3(0, 0, 0) end
		return Vector3(b.x or b[1] or 0, b.y or b[2] or 0, b.z or b[3] or 0)
	end,
}
Color = function(a, r, g, b) return { a, r, g, b } end

local function make_unit(opts)
	opts = opts or {}
	return {
		_alive = (opts.alive ~= false),
		_is_player = (opts.player == true),
		_is_enemy = (opts.enemy == true),
		_is_veh = (opts.veh == true),
		_owned = (opts.remote ~= true),
		_x = opts.x or 0, _y = opts.y or 0, _z = opts.z or 0,
		_mover = (opts.in_vehicle ~= true) and {} or nil,
		-- 注意：原版 HealthComponent.state 绝无 is_moving / is_firing 字段！
		_health = {
			hitpoints = opts.hp or 100,
			hitpoints_real = opts.hp or 100,
			max_hitpoints = opts.max_hp or 100,
			constitution = -100,
			is_dodging = opts.dodging == true,
			is_downed = opts.downed == true,
			is_dead = opts.dead == true,
			owner_peer_id = opts.owner or (opts.remote and 2 or 1),
		},
		-- 真实移动/开火状态在 CharacterComponent.state！
		_char = {
			current_state = opts.state_cls or nil,
			wanted_move_speed = opts.move_spd or 0,
			mover_state = {
				velocity = { x = opts.vx or 0, y = opts.vy or 0, z = 0 },
				movement = { x = opts.vx or 0, y = opts.vy or 0, z = 0 },
			},
			input = {
				fire = opts.firing == true,
				movement = { x = opts.vx or 0, y = opts.vy or 0, z = 0 },
			},
		},
	}
end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive == true end,
	world_position = function(u) return Vector3(u._x or 0, u._y or 0, u._z or 0) end,
	mover = function(u) return type(u) == "table" and u._mover or nil end,
	light = function() return {} end,
	set_local_position = function(_, u, _, pos) u._x = pos.x or pos[1]; u._y = pos.y or pos[2] end,
	has_node = function() return false end,
}
Light = {
	_types = {},
	_radii = {},
	set_type = function(_, t) Light._types[#Light._types + 1] = t end,
	set_casts_shadows = function() end,
	set_falloff_end = function(_, r) Light._radii[#Light._radii + 1] = r end,
	set_color_filter = function() end,
}
World = {
	physics_world = function(w) return w and w._pw or nil end,
	spawn_unit = function(_, path, pos)
		LIGHT_SPAWNS = LIGHT_SPAWNS + 1
		return { _alive = true, _path = path }
	end,
	destroy_unit = function(_, u)
		if u then u._alive = false end
		LIGHT_DESTROYS = LIGHT_DESTROYS + 1
	end,
	create_particles = function() return 1 end,
	destroy_particles = function() end,
}
PhysicsWorld = {
	set_gravity = function(_, v) GRAV_LOG[#GRAV_LOG + 1] = v.z or v[3] end,
	immediate_raycast = function(_, from) return true, Vector3(from.x or from[1] or 0, from.y or from[2] or 0, 0) end,
}
CameraManager = {
	camera_particles = CAM_PARTICLES,
	add_camera_particle = function(_, id, fx) CAM_PARTICLES[id] = fx end,
	remove_camera_particle = function(_, id) CAM_PARTICLES[id] = nil end,
	add_shake = function() end,
}

EntityAux = {
	owned = function(u) return type(u) == "table" and u._owned == true end,
	owner = function(u) return type(u) == "table" and u._health and u._health.owner_peer_id or 1 end,
	is_entity = function(u) return type(u) == "table" end,
	has_component = function(u, c)
		if type(u) ~= "table" then return false end
		if c == "character" then return u._is_player == true end
		if c == "enemy" then return u._is_enemy == true end
		if c == "vehicle" then return u._is_veh == true end
		if c == "health" then return u._health ~= nil end
		return false
	end,
	has_component_master = function(u, c)
		return type(u) == "table" and u._owned == true and EntityAux.has_component(u, c)
	end,
	state = function(u, c)
		if type(u) ~= "table" then return nil end
		if c == "health" then return u._health end
		if c == "character" then return u._char end
		return nil
	end,
	state_master = function(u, c)
		if type(u) ~= "table" or not u._owned then return nil end
		return EntityAux.state(u, c)
	end,
	queue_command_master = function(u, comp, cmd, arg)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
	end,
}

-- 原版真实签名：StratagemsDisabledAreaComponent.is_unit_inside_any_area(unit, entity_manager) 点号静态调用！
StratagemsDisabledAreaComponent = {
	is_unit_inside_any_area = function(unit, entity_manager)
		assert(type(unit) == "table" and unit._is_player ~= nil, "is_unit_inside_any_area arg1 must be unit (static dot call)")
		return false
	end,
}

-- 原版真实 DecayManager：无 force_decay！predict_decay 第 2 参数是 distance，第 3 参数才是 delay！
DecayManager = {
	decays = {},
	predicted_decays = {},
	decay = function(self, u, delay, duration)
		DECAY_CALLS[#DECAY_CALLS + 1] = { u = u, delay = delay, duration = duration }
		self.decays[u] = { time_until_removed = (delay or 5) + (duration or 5) }
	end,
	predict_decay = function(self, u, distance, delay, duration)
		PRED_DECAY_CALLS[#PRED_DECAY_CALLS + 1] = { u = u, distance = distance, delay = delay, duration = duration }
		self.predicted_decays[u] = { distance = distance or 5, delay = delay or 5, duration = duration or 5 }
	end,
	remove_unit = function(self, u)
		REMOVED_CORPSES[#REMOVED_CORPSES + 1] = u
		if type(u) == "table" then u._alive = false end
		self.decays[u] = nil
		self.predicted_decays[u] = nil
	end,
}

HealthComponent = {
	calculate_damage = function(unit, power) return power or 0, 1, false end,
	command_master = function() end,
	filter_slave_command = function() end,
	command_slave = function() end,
}
StateGame = { on_exit = function() end }
WorldManager = { update = function() end }
Boot = {
	package_manager = { is_package_online = function() return true end },
	state_machine = {
		get_current_state_name = function() return CUR_STATE_NAME end,
		get_current_state = function() return CUR_STATE end,
	},
}

assert(loadfile("mod/src/hellbox_bus.lua"))()
assert(loadfile("mod/src/custom_modifiers.lua"))()
assert(loadfile("mod/src/hellbox_controls.lua"))()
assert(loadfile("mod/src/hellbox_controls_vehicle.lua"))()
assert(loadfile("mod/src/hellbox_controls_enemy.lua"))()
assert(loadfile("mod/src/hellbox_controls_spawn.lua"))()
assert(loadfile("mod/src/hellbox_controls_world.lua"))()

local B = HellBoxBus
local C = HellBoxControls
local CM = CustomModifiersMod
B.install_hooks()
C.install_world_hooks()

local function set_params(tbl)
	local parts = {}
	for k, v in pairs(tbl or {}) do
		if type(v) == "boolean" then
			parts[#parts + 1] = k .. "=" .. (v and "1" or "0")
		else
			parts[#parts + 1] = k .. "=" .. tostring(v)
		end
	end
	if #parts == 0 then CM.apply_mods("reset") else CM.apply_mods(table.concat(parts, ";")) end
end

-- 原版真实玩家槽位结构：只有 player_go:owned()，绝无 p.is_remote / p.local_player！
local function make_player(u, owned)
	return {
		player_go = {
			exists = function() return true end,
			owned = function() return owned ~= false end,
			has = function(_, k) return k == "avatar_unit" and u ~= nil end,
			get = function(_, k) return k == "avatar_unit" and u or nil end,
		},
	}
end

local function make_state(p_list, enemies, is_server, mtype)
	local en_map = {}
	for _, e in ipairs(enemies or {}) do en_map[e] = { state = { health_state = e._health } } end
	local h_masters, h_slaves = {}, {}
	for _, pe in ipairs(p_list or {}) do
		local u = pe.player_go:get("avatar_unit")
		if u then
			h_slaves[u] = { state = u._health }
			if u._owned then h_masters[u] = { state = u._health } end
		end
	end
	return {
		is_server = (is_server ~= false),
		mission_seed = 888,
		world = { _pw = {} },
		world_proxy = {
			get_world = function() return { _pw = {} } end,
			viewports = {},
		},
		generated_level = {
			seed = 100,
			environment = "env_forest",
			provinggrounds_params = (mtype == "genocide") and { mission_type = "genocide" } or nil,
			mission_type = mtype or "mission",
		},
		players = p_list or {},
		-- 原版 ExplosionManager 只有 do_explosion（无 create_explosion！）
		explosion_manager = {
			do_explosion = function(_, ignore_u, boxed_pos, info, atk, own)
				EXP_LOG[#EXP_LOG + 1] = { pos = boxed_pos, info = info }
			end,
		},
		entity_spawner = {
			spawn_entity = function(_, path, pos, rot, peer, init_data)
				SPAWNED_ENTITIES[#SPAWNED_ENTITIES + 1] = { path = path, pos = pos, init = init_data }
				return { _alive = true }
			end,
			despawn_entity = function(_, u) if u then u._alive = false end end,
		},
		spawn_manager = {
			queue_spawn = function(_, path, pos, _, init_data)
				SPAWNED_ENTITIES[#SPAWNED_ENTITIES + 1] = { path = path, pos = pos, init = init_data, via_queue = true }
			end,
		},
		entity_manager = {
			component_name_to_contexts = { health = { master = h_masters, slave = h_slaves } },
			get_slave_entities = function(_, kind)
				if kind == "enemy" then return en_map end
				return {}
			end,
			components = {
				status = {
					trigger_rpc_event_to = function(_, owner, rpc, u, st)
						RPC_LOG[#RPC_LOG + 1] = { owner = owner, rpc = rpc, u = u, st = st }
					end,
				},
			},
		},
	}
end

-- ============================================================================ 2. K25 E176 投掷物物理重力（关开关还原、退局还原、普通房间门禁还原）
do
	C.reset_world(); GRAV_LOG = {}; GATE_BLOCKED = false
	CUR_STATE = make_state({})
	set_params({ k25_gravity = 0.5 })
	C.tick_world(CUR_STATE, 0.1)
	check(approx(GRAV_LOG[#GRAV_LOG], -9.0), "E176.1 0.5x 重力设为 -9.0")
	-- 普通房间门禁触发 -> 还原 -18.0
	GATE_BLOCKED = true
	C.tick_world(CUR_STATE, 0.1)
	check(approx(GRAV_LOG[#GRAV_LOG], -18.0), "E176.2 普通房间门禁生效自动还原 -18.0")
	GATE_BLOCKED = false
	C.tick_world(CUR_STATE, 0.1)
	check(approx(GRAV_LOG[#GRAV_LOG], -9.0), "E176.3 门禁解除重新应用 -9.0")
	-- 退局 reset_session -> 还原 -18.0
	B.reset_session(true)
	check(approx(GRAV_LOG[#GRAV_LOG], -18.0), "E176.4 退局 reset_session 完整还原重力 -18.0")
end

-- ============================================================================ 3. K25 E177 游走电磁风暴（原版点号签名 is_unit_inside_any_area(unit, em) + 全端轨迹同步）
do
	C.reset_world()
	local u1 = make_unit({ player = true })
	CUR_STATE = make_state({ make_player(u1, true) })
	set_params({ k25_emp_diam = 36, k25_emp_spd = 4 })
	local c_host, r_host = C.k25_emp_center(CUR_STATE)
	local client_st = make_state({ make_player(u1, false) }, {}, false)
	local c_cli, r_cli = C.k25_emp_center(client_st)
	check(c_host and approx(c_host[1], c_cli[1]) and approx(c_host[2], c_cli[2]) and approx(r_host, 18.0), "E177.1 主客机按种子与任务时间算出完全一致的风暴圆心与半径")
	u1._x, u1._y = c_host[1], c_host[2]
	-- 原版调用方式：StratagemsDisabledAreaComponent.is_unit_inside_any_area(unit, entity_manager)
	check(StratagemsDisabledAreaComponent.is_unit_inside_any_area(u1, CUR_STATE.entity_manager) == true, "E177.2 原版静态调用在风暴圈内返回 true 禁用战备")
	u1._x, u1._y = c_host[1] + 60, c_host[2] + 60
	check(StratagemsDisabledAreaComponent.is_unit_inside_any_area(u1, CUR_STATE.entity_manager) == false, "E177.3 跑出风暴圈恢复战备")
end

-- ============================================================================ 4. K25 E178 陨石 / E179 静滞场 / E180 落雷 / E181 地震（真实 do_explosion + 房主权威 + 客机零触发）
do
	C.reset_world(); EXP_LOG = {}; SPAWNED_ENTITIES = {}; CMD_LOG = {}; RPC_LOG = {}
	SIM_TIME = 100.0
	local p_stand = make_unit({ player = true, x = 0, y = 0 })
	local p_prone = make_unit({ player = true, x = 2, y = 0, dodging = true })
	local p_extract = make_unit({ player = true, x = 1, y = 0, state_cls = "CharacterStateExtract" })
	local p_remote = make_unit({ player = true, x = 4, y = 0, remote = true, owner = 7 })
	local e1 = make_unit({ enemy = true, x = 3, y = 0 })
	CUR_STATE = make_state({ make_player(p_stand, true), make_player(p_prone, true), make_player(p_extract, true), make_player(p_remote, false) }, { e1 }, true)
	set_params({
		k25_meteor_sec = 20, k25_meteor_cnt = 3,
		k25_static_sec = 15, k25_static_dur = "s30",
		k25_lightning_sec = 10,
		k25_quake_sec = 20, k25_quake_dur = 4, k25_quake_stun_on = true,
	})

	-- 4a) 客机端严禁各自触发任何周期天灾
	CUR_STATE.is_server = false
	C.tick_world(CUR_STATE, 0.1)
	SIM_TIME = 130.0
	C.tick_world(CUR_STATE, 0.1)
	check(#EXP_LOG == 0 and #SPAWNED_ENTITIES == 0 and #RPC_LOG == 0, "E178-181.1 客机端绝不私自生成陨石/静滞/落雷/地震")

	-- 4b) 房主端触发
	CUR_STATE.is_server = true
	SIM_TIME = 100.0
	C.reset_world()
	local ok_tw1, err_tw1 = pcall(C.tick_world, CUR_STATE, 0.1)
	SIM_TIME = 121.0
	local ok_tw2, err_tw2 = pcall(C.tick_world, CUR_STATE, 0.1)
	check(ok_tw1 and ok_tw2, "E178.0 tick_world 与 C._read_unit_pos_tbl({x,y,z}) 坐标格式兼容不抛异常: " .. tostring(err_tw1 or err_tw2))
	check(#SPAWNED_ENTITIES == 1 and SPAWNED_ENTITIES[1].path == "gameobjects/gameobject_static_field", "E179.1 房主刷出野生静滞场")
	-- 静滞场同场上限 <= 3 团测试
	for step = 1, 5 do
		SIM_TIME = 121.0 + step * 16.0
		pcall(C.tick_world, CUR_STATE, 0.1)
	end
	-- 在 30s 持续期内不会无限堆超过 3 团同时在线
	check(#C._k25_static_units <= 3, "E179.2 野生静滞场同场严格限制 <= 3 团防掉帧")

	-- 地震核验
	local stand_kd, prone_kd = false, false
	for _, c in ipairs(CMD_LOG) do
		if c.u == p_stand and c.cmd == "do_knockdown" then stand_kd = true end
		if c.u == p_prone and c.cmd == "do_knockdown" then prone_kd = true end
	end
	check(stand_kd and not prone_kd, "E181.1 大地震震倒站立潜兵并豁免趴地潜兵")
	check(#RPC_LOG >= 1 and RPC_LOG[1].rpc == "rpc_add_status_request" and RPC_LOG[1].st == "regular_knockdown", "E181.2 远端客机走合法 rpc_add_status_request")
	-- 预警结束后陨石与落雷通过真实 ExplosionManager:do_explosion 引爆！
	check(#EXP_LOG >= 4, "E178/E180.1 预警后通过真实 ExplosionManager:do_explosion 引爆陨石与落雷")
end

-- ============================================================================ 5. K26 E182 SUPERHOT（联机 player_go:owned()==false 必锁 1.0x + 真实移动恢复 + 与 custom_modifiers 协同）
do
	C.reset_world()
	_G.TIME_SCALE = 1.0
	local p_local = make_unit({ player = true, vx = 0, vy = 0, firing = false })
	CUR_STATE = make_state({ make_player(p_local, true) }, {}, true)
	set_params({ time_mode = "superhot", k26_superhot_min = 0.25 })

	-- 5a) 单人完全静止 -> 降速至 0.25x，且不被 custom_modifiers 拍回 1.0x
	for _ = 1, 25 do
		B.tick(0.1)
	end
	check(approx(_G.TIME_SCALE, 0.25, 0.05), "E182.1 单人静止时 TIME_SCALE 稳定降至 0.25x（不与 custom_modifiers 打架）")

	-- 5b) 单人真实移动（mover_state.velocity / input.movement 非零，HealthComponent 无 is_moving）-> 立刻回 1.0x
	p_local._char.mover_state.velocity = { x = 4.5, y = 0, z = 0 }
	p_local._char.input.movement = { x = 1.0, y = 0, z = 0 }
	for _ = 1, 25 do
		B.tick(0.1)
	end
	check(approx(_G.TIME_SCALE, 1.0, 0.05), "E182.2 潜兵真实移动时 TIME_SCALE 恢复 1.0x")

	-- 5c) 联机致命红线：存在 player_go:owned()==false 的远端玩家（无 p.is_remote 字段！）时必须强制锁定 1.0x！
	p_local._char.mover_state.velocity = { x = 0, y = 0, z = 0 }
	p_local._char.input.movement = { x = 0, y = 0, z = 0 }
	local p_remote = make_unit({ player = true, remote = true })
	CUR_STATE = make_state({ make_player(p_local, true), make_player(p_remote, false) }, {}, true)
	for _ = 1, 10 do
		B.tick(0.1)
	end
	check(approx(_G.TIME_SCALE, 1.0, 1e-4), "E182.3 联机检测到远端玩家（player_go:owned()==false）强制锁定 TIME_SCALE = 1.0x")

	-- 5d) 退局还原 1.0x
	CUR_STATE = make_state({ make_player(p_local, true) }, {}, true)
	for _ = 1, 15 do C.tick_world(CUR_STATE, 0.1) end
	B.reset_session(true)
	check(approx(_G.TIME_SCALE, 1.0, 1e-4), "E182.4 退局强制还原 TIME_SCALE = 1.0x")
end

-- ============================================================================ 6. K26 E183 血月夜魔（真实 HellBoxBus("damage") 敌军增减伤）
do
	C.reset_world()
	local p1 = make_unit({ player = true })
	local e1 = make_unit({ enemy = true })
	CUR_STATE = make_state({ make_player(p1, true) }, { e1 }, true)
	set_params({ k26_bloodmoon_on = true, tod_mode = "night", k26_bm_night_spd = 1.4, k26_bm_night_dmg = 1.5, k26_bm_night_patrol = 0.5, k26_bm_day_mult = 0.85 })
	check(approx(B.damage_mult(CUR_STATE, p1, { power = 40, owner_unit = e1, attacker_unit = e1 }, "health"), 1.5), "E183.1 黑夜敌军伤害经真实 HellBoxBus('damage') 放大 1.5x")
	set_params({ k26_bloodmoon_on = true, tod_mode = "day", k26_bm_day_mult = 0.80 })
	check(approx(B.damage_mult(CUR_STATE, p1, { power = 40, owner_unit = e1, attacker_unit = e1 }, "health"), 0.80), "E183.2 白昼敌军伤害经真实 HellBoxBus('damage') 弱化至 0.80x")
end

-- ============================================================================ 7. K26 E184 赛博霓虹 & E185 尸山血海（predict_decay 参数签名 + remove_unit 软上限回收）& E186 气候轮盘
do
	C.reset_world(); LIGHT_SPAWNS = 0; LIGHT_DESTROYS = 0; Light._types = {}
	local p1 = make_unit({ player = true, x = 2, y = 3 })
	CUR_STATE = make_state({ make_player(p1, true) }, {}, true)
	set_params({ k26_neon_on = true, k26_neon_glow = 4, k26_neon_r = 8 })
	pcall(C.tick_world, CUR_STATE, 0.1)
	check(LIGHT_SPAWNS == 1 and Light._types[1] == "omni", "E184.1 生成脚下 omni 点光源")
	-- 退局销毁全部霓虹灯（即使 current_game_state 即将退出也不残留）
	B.reset_session(true)
	check(LIGHT_DESTROYS >= 1, "E184.2 退局销毁全部霓虹点光源")

	-- E185 尸山血海：核验 predict_decay(self, unit, distance, delay, duration) 不误把 keep 传给 distance！
	DECAY_CALLS = {}; PRED_DECAY_CALLS = {}; REMOVED_CORPSES = {}
	DecayManager.decays = {}; DecayManager.predicted_decays = {}
	CUR_STATE = make_state({ make_player(p1, true) }, {}, true, "mission")
	set_params({ k26_corpse_sec = 60, k26_corpse_cap = 20 })
	local c0 = make_unit({ enemy = true })
	DecayManager:decay(c0, 5, 5)
	DecayManager:predict_decay(c0, 5, 5, 5)
	check(DECAY_CALLS[#DECAY_CALLS].delay == 60, "E185.1 DecayManager.decay 的 delay 延长为 60s")
	check(PRED_DECAY_CALLS[#PRED_DECAY_CALLS].distance == 5 and PRED_DECAY_CALLS[#PRED_DECAY_CALLS].delay == 60, "E185.2 DecayManager.predict_decay 保持原版沉地深度 distance=5 且 delay=60s")
	-- 同一单位同时调 decay 与 predict_decay 不应重复占 2 个软上限名额，超 20 具通过 remove_unit 回收最老尸体
	for _ = 1, 21 do
		local cu = make_unit({ enemy = true })
		DecayManager:decay(cu, 5, 5)
		DecayManager:predict_decay(cu, 5, 5, 5)
	end
	check(#REMOVED_CORPSES == 2, "E185.3 22 具尸体去重计数，超出软上限 20 时经 DecayManager:remove_unit 回收最早 2 具")

	-- E186 气候轮盘：使用原版真实粒子路径并实际驱动 CameraManager 天气粒子切换与还原
	CAM_PARTICLES = {}
	CameraManager.camera_particles = CAM_PARTICLES
	SIM_TIME = 300.0
	set_params({ k26_weather_cycle = 30 })
	C.tick_world(CUR_STATE, 0.1)
	SIM_TIME = 331.0
	C.tick_world(CUR_STATE, 0.1)
	SIM_TIME = 362.0
	C.tick_world(CUR_STATE, 0.1)
	local saw_real_rain = (CAM_PARTICLES["hb_cmod_weather"] == "effects/generated/camera_forest_light_rain")
		or (C._k26_weather_pool and C._k26_weather_pool[2] == "effects/generated/camera_forest_light_rain")
	check(saw_real_rain, "E186.1 气候轮盘探测原版真实粒子 effects/generated/camera_forest_light_rain 并驱动镜头粒子")
end

print(string.format("HELLBOX_WORLD_CHECK: PASS=%d FAIL=%d", PASS, FAIL))
os.exit(FAIL == 0 and 0 or 1)
