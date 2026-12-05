-- 离线校验：HellBox 控件 K23～K24（hellbox_controls_squad.lua）
-- 接入真实 hellbox_bus.lua / custom_modifiers.lua / hellbox_controls.lua / weapon，
-- 并严格按原版 lua_src 函数签名校验联机同步、房间门禁、状态还原与崩溃防护。
-- 用法：luajit tools/hellbox_squad_check.lua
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
	local fh = io.open("mod/src/hellbox_controls_squad.lua", "rb")
	check(fh ~= nil, "S0.1 能打开 mod/src/hellbox_controls_squad.lua")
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
local SIM_TIME = 100.0
local GATE_BLOCKED = false
local CUR_STATE_NAME = "game"
local CUR_STATE = nil
local CMD_LOG = {}
local RPC_LOG = {}

Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function() return true end,
}
REAL_TIME_DT = 0.05
ENGINE_DT = 0.05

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
	to_elements = function(v) return v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0 end,
	distance = function(a, b)
		local dx = (a.x or a[1] or 0) - (b.x or b[1] or 0)
		local dy = (a.y or a[2] or 0) - (b.y or b[2] or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
	normalize = function(v)
		local x, y, z = v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0
		local l = math.sqrt(x * x + y * y + z * z)
		if l <= 1e-6 then return Vector3.zero() end
		return setmetatable({ x = x / l, y = y / l, z = z / l, [1] = x / l, [2] = y / l, [3] = z / l }, vec3_mt)
	end,
	angle_z = function() return 0 end,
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
Quaternion = {
	forward = function() return Vector3(1, 0, 0) end,
	look = function() return {} end,
}
Color = function(a, r, g, b) return { a, r, g, b } end
CameraManager = {
	is_position_inside_frustum = function() return true end,
}

local function make_unit(opts)
	opts = opts or {}
	local max_hp = opts.max_hp or 100
	local hp = (opts.hp ~= nil) and opts.hp or max_hp
	local hs = opts.health or {
		health_info = { health = max_hp, constitution = 100, constitution_decay = opts.bleed or 2.0 },
		hitpoints = hp,
		hitpoints_real = hp,
		max_hitpoints = max_hp,
		constitution = opts.constitution or -100,
		constitution_decay = opts.bleed or 2.0,
		armor_min = 0,
		armor_max = 0,
		is_downed = opts.downed == true,
		is_dead = opts.dead == true,
		is_dodging = opts.dodging == true,
		owner_peer_id = opts.owner_peer or 1,
		requested_damage = {},
	}
	return {
		_alive = (opts.alive ~= false),
		_is_player = (opts.player == true),
		_is_enemy = (opts.enemy == true),
		_owned = (opts.remote ~= true),
		_owner_peer = opts.owner_peer or (opts.remote and 2 or 1),
		_x = opts.x or 0,
		_y = opts.y or 0,
		_z = opts.z or 0,
		_mover = (opts.in_vehicle ~= true) and {} or nil,
		_health = hs,
		_shield = opts.shield,
		_char = opts.char or {
			get_up_presses = 0,
			get_up_presses_needed = 10,
			get_up_reset_timer = 1.5,
			time_outside_screen = 0,
			current_seat_unit = opts.in_vehicle and {} or nil,
			mover_state = { move_speed = 5.0, movement = { x = 1, y = 0, z = 0 }, velocity = { x = 0, y = 0, z = 0 } },
		},
		_equipment = opts.wielder and { wielder = opts.wielder } or nil,
		_explosive = opts.explosive == true,
		_settings_path = opts.settings_path,
	}
end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive == true end,
	world_position = function(u) return Vector3(u._x or 0, u._y or 0, u._z or 0) end,
	world_rotation = function() return {} end,
	mover = function(u) return type(u) == "table" and u._mover or nil end,
	get_data = function(u, k) return k == "settings_path" and u._settings_path or nil end,
	has_node = function() return false end,
}

LuaSettingsManager = {
	get_settings_by_unit = function(_, u)
		if type(u) == "table" and u._health and u._health.health_info then
			return { health_info = u._health.health_info }
		end
		return {}
	end,
}

EntityAux = {
	owned = function(u) return type(u) == "table" and u._owned == true end,
	owner = function(u) return type(u) == "table" and u._owner_peer or 1 end,
	has_component = function(u, c)
		if type(u) ~= "table" then return false end
		if c == "character" then return u._is_player == true end
		if c == "enemy" then return u._is_enemy == true end
		if c == "health" then return u._health ~= nil end
		if c == "shield" then return u._shield ~= nil end
		if c == "equipment" then return u._equipment ~= nil end
		if c == "explosive" then return u._explosive == true end
		return false
	end,
	has_component_master = function(u, c)
		if type(u) ~= "table" or not u._owned then return false end
		return EntityAux.has_component(u, c)
	end,
	state = function(u, c)
		if type(u) ~= "table" then return nil end
		if c == "health" then return u._health end
		if c == "shield" then return u._shield end
		if c == "character" then return u._char end
		if c == "equipment" then return u._equipment end
		return nil
	end,
	state_master = function(u, c)
		if type(u) ~= "table" or not u._owned then return nil end
		return EntityAux.state(u, c)
	end,
	queue_command_master = function(u, comp, cmd, arg)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
		if comp == "health" and HealthComponent and HealthComponent.command_master then
			HealthComponent:command_master(u, { state = u._health }, cmd, arg)
		elseif comp == "character" and cmd == "do_knockdown" and u._char then
			u._char.do_knockdown = true
		end
	end,
	queue_command = function(u, comp, cmd, arg)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg, via = "queue_command" }
		if comp == "health" and HealthComponent and HealthComponent.command_master then
			HealthComponent:command_master(u, { state = u._health }, cmd, arg)
		end
	end,
}

-- 原版真实签名组件类
HealthComponent = {
	name = "health",
	set_protected = function(_, st, k, v) st[k] = v end,
	calculate_damage = function(unit, power)
		assert(type(power) == "number", "HealthComponent.calculate_damage expects numeric power, got " .. type(power))
		if power <= 0 then return 0, 0, false end
		local hs = EntityAux.state(unit, "health")
		local lethal = hs and ((hs.hitpoints or 100) - power <= (hs.constitution or -100)) or false
		return power, 1, lethal
	end,
	update_masters = function(self, entities, dt) end,
	command_master = function(self, unit, ctx, cmd, data)
		local hs = ctx and ctx.state or (unit and unit._health)
		if not hs then return end
		if cmd == "do_damage" then
			local dmg = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
			if not data.ignore_authoritative and unit._is_player and data.owner_unit and unit ~= data.owner_unit and data.owner_unit._is_player and not EntityAux.owned(data.owner_unit) then
				local rd = hs.requested_damage[data.owner_unit] or {}
				rd.predicted_damage_hitpoints = (rd.predicted_damage_hitpoints or 0) + dmg
				rd.predicted_damage_data = table.clone(data)
				hs.requested_damage[data.owner_unit] = rd
				return
			end
			if dmg > 0 then
				hs.hitpoints_real = hs.hitpoints_real - dmg
				hs.hitpoints = math.ceil(hs.hitpoints_real)
				if hs.hitpoints_real <= (hs.constitution or -100) then hs.is_dead = true end
			end
		elseif cmd == "request_do_damage" then
			local d = tonumber(data.damage_hitpoints) or 0
			local rd = hs.requested_damage[data.owner_unit]
			if rd and rd.predicted_damage_hitpoints then
				d = math.min(rd.predicted_damage_hitpoints, d)
				rd.predicted_damage_hitpoints = rd.predicted_damage_hitpoints - d
			end
			if d > 0 then
				hs.hitpoints_real = hs.hitpoints_real - d
				hs.hitpoints = math.ceil(hs.hitpoints_real)
			end
		elseif cmd == "do_heal" then
			hs.hitpoints_real = math.min(hs.max_hitpoints, hs.hitpoints_real + (tonumber(data) or 0))
			hs.hitpoints = math.ceil(hs.hitpoints_real)
			if hs.hitpoints_real > 0 then hs.is_downed = false end
		elseif cmd == "set_hitpoints" then
			local nhp = type(data) == "table" and data.new_hitpoints or data
			hs.hitpoints_real = nhp
			hs.hitpoints = math.ceil(nhp)
			if nhp > 0 then hs.is_downed = false end
			if nhp <= (hs.constitution or -100) then hs.is_dead = true end
		end
	end,
	filter_slave_command = function() end,
	command_slave = function() end,
	trigger_rpc_event_to = function(self, peer, rpc, u, owner_u, atk_u, new_hp)
		RPC_LOG[#RPC_LOG + 1] = { peer = peer, rpc = rpc, u = u, new_hp = new_hp }
		if rpc == "rpc_set_hitpoints_request" and HealthComponent.rpc_set_hitpoints_request then
			HealthComponent:rpc_set_hitpoints_request(1, u, owner_u, atk_u, new_hp)
		end
	end,
	rpc_set_hitpoints_request = function(self, sender, u, owner_u, atk_u, new_hp)
		if Unit.alive(u) and u._health then
			local arg = owner_u and { owner_unit = owner_u, attacker_unit = atk_u, new_hitpoints = new_hp } or new_hp
			self:command_master(u, { state = u._health }, "set_hitpoints", arg)
		end
	end,
}

ShieldComponent = {
	name = "shield",
	calculate_damage = function(unit, power)
		if (tonumber(power) or 0) <= 0 then return 0, false end
		local ss = EntityAux.state(unit, "shield")
		return power, ss and ((ss.shieldpoints or 0) - power <= 0) or false
	end,
	on_damage_taken = function(self, unit, ctx, dmg)
		local ss = ctx and ctx.state
		if ss and dmg > 0 then ss.shieldpoints = math.max(0, ss.shieldpoints - dmg) end
	end,
	command_master = function(self, unit, ctx, cmd, data)
		local ss = ctx and ctx.state
		if cmd == "do_damage" and ss and ss.shield_activated and ss.shieldpoints > 0 and not data.ignore_shields then
			local dmg = ShieldComponent.calculate_damage(unit, data.power)
			self:on_damage_taken(unit, ctx, dmg, data)
			data.power = 0
		end
	end,
	filter_slave_command = function() end,
}

-- 原版 CharacterComponent：modify_get_up_presses 只加次数，真正起立在 update_masters！
CharacterComponent = {
	command_master = function(self, unit, ctx, cmd, arg1)
		local st = ctx and ctx.state or unit._char
		if cmd == "modify_get_up_presses" then
			local ci = ctx and ctx.settings and ctx.settings.character_info or { get_up_reset_presses_time = 1.5 }
			st.get_up_reset_timer = ci.get_up_reset_presses_time or 1.5
			st.get_up_presses = (st.get_up_presses or 0) + (arg1 or 1)
		elseif cmd == "do_knockdown" then
			if not unit._health.is_downed then st.do_knockdown = true end
		end
	end,
	command_slave = function(self, unit, ctx, cmd, arg1) end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			if u._health.is_downed and not u._health.is_dead then
				st.get_up_reset_timer = (st.get_up_reset_timer or 0) - dt
				if st.get_up_reset_timer <= 0 then
					st.get_up_presses = 0
				end
				if st.get_up_presses_needed and (st.get_up_presses or 0) >= st.get_up_presses_needed then
					EntityAux.queue_command_master(u, "health", "set_hitpoints", 50)
					st.get_up_presses = 0
				end
				if st._outside then
					st.time_outside_screen = (st.time_outside_screen or 0) + dt
					if st.time_outside_screen > 4 then
						st.time_outside_screen = 0
						EntityAux.queue_command_master(u, "health", "set_hitpoints", -100)
					end
				else
					st.time_outside_screen = 0
				end
			else
				st.time_outside_screen = 0
			end
			if st.mover_state and self.queue_command_master then
				self:queue_command_master(u, "mover", "move_speed", 5.0)
			end
		end
	end,
	queue_command_master = function(_, u, comp, cmd, val)
		if comp == "mover" and cmd == "move_speed" and u._char and u._char.mover_state then
			u._char.mover_state.move_speed = val
		end
	end,
	handle_animation_updates = function() end,
}

-- 原版静态调用：第 1 个参数就是 unit，ctx 内绝无 .unit！
CharacterStateDownedGetUp = {
	name = "CharacterStateDownedGetUp",
	on_enter = function(unit, ctx, prev_state, params, comp)
		assert(unit ~= nil and unit._is_player ~= nil, "CharacterStateDownedGetUp.on_enter arg1 must be unit")
		ctx.state.get_up_presses = 0
	end,
}
CharacterStateDodge = {
	name = "CharacterStateDodge",
	on_enter = function(unit, ctx, prev_state, params, comp)
		assert(unit ~= nil and unit._is_player ~= nil, "CharacterStateDodge.on_enter arg1 must be unit")
		if CharacterComponent.command_slave then
			CharacterComponent:command_slave(unit, ctx, "animation_event", "roll_forward")
		end
	end,
}

-- 原版 InteractableCharacterComponent：无 .interact 方法！扶人走 setup_slave 的 on_interact -> interact_action
InteractableCharacterComponent = {
	name = "interactable_character",
	trigger_rpc_event_to = function(self, peer, rpc, target_u, a, b, hp)
		HealthComponent:trigger_rpc_event_to(peer, rpc, target_u, a, b, hp)
	end,
	setup_slave = function(self, target_unit, ctx)
		local st = ctx.state
		st.enabled = true
		st.on_interact = function(interactor_unit)
			if not target_unit._health.is_downed then return nil end
			return {
				interact_time = 1,
				interact_event = "help_up",
				interact_action = function()
					self:trigger_rpc_event_to(EntityAux.owner(target_unit), "rpc_set_hitpoints_request", target_unit, nil, nil, 75)
				end,
			}
		end
	end,
	-- 原版真实签名：(self, sender, target_unit, actor_idx, interactor_unit, comp_name)
	rpc_on_interact = function(self, sender, target_unit, actor_idx, interactor_unit, comp_name) end,
}

CustomizationComponent = {
	command_master = function(self, unit, ctx, cmd, arg1) end,
}

-- 原版真实 5 大武器组件名（注意小写 w：BeamweaponComponent / FlameweaponComponent / ArcweaponComponent）
local function make_reload_weapon_cls()
	return {
		set_protected = function(_, st, k, v) st[k] = v end,
		update_masters = function(self, entities, dt)
			for _, ctx in pairs(entities) do
				local st = ctx.state
				if st.reload_time and st.reload_time >= 0 then
					st.reload_time = st.reload_time - dt
					if st.reload_time < 0 then
						st.rounds = st.magazine_capacity or 30
						st.reload_time = -1
						st.is_reloading = false
					end
				end
			end
		end,
	}
end
FirearmComponent = make_reload_weapon_cls()
LauncherComponent = make_reload_weapon_cls()
FlameweaponComponent = make_reload_weapon_cls()
BeamweaponComponent = {
	update_masters = function(self, entities, dt)
		for _, ctx in pairs(entities) do
			local st = ctx.state
			if not st.firing_auto and not st.firing_single and (st.heat or 0) > 0 then
				st.heat = math.max(0, st.heat - (st.heat_dissipation_per_second or 0.2) * dt)
			end
		end
	end,
}
ArcweaponComponent = {
	update_masters = function(self, entities, dt)
		for _, ctx in pairs(entities) do
			local st = ctx.state
			if st.charging then
				st.heat = math.min(1, (st.heat or 0) + (st.heat_per_second or 0.5) * dt)
			end
		end
	end,
}

InventoryComponent = {
	update_masters = function(self, entities, dt)
		for _, ctx in pairs(entities) do
			if ctx.state and ctx.state.stratagems then
				for _, s in ipairs(ctx.state.stratagems) do
					if s.cooldown_timer > 0 then s.cooldown_timer = math.max(0, s.cooldown_timer - dt) end
				end
			end
		end
	end,
}

-- 原版 StateGame.on_player_death(self, avatar_unit)：第 2 参数是 avatar_unit，绝非 player 表！
StateGame = {
	on_exit = function() end,
	on_player_death = function(self, avatar_unit) end,
}

WorldManager = { update = function() end }
Boot = {
	state_machine = {
		get_current_state_name = function() return CUR_STATE_NAME end,
		get_current_state = function() return CUR_STATE end,
	},
}

-- 加载真实模块链
assert(loadfile("mod/src/hellbox_bus.lua"))()
assert(loadfile("mod/src/custom_modifiers.lua"))()
assert(loadfile("mod/src/hellbox_controls.lua"))()
assert(loadfile("mod/src/hellbox_controls_weapon.lua"))()
assert(loadfile("mod/src/hellbox_controls_enemy.lua"))()
assert(loadfile("mod/src/hellbox_controls_squad.lua"))()

local B = HellBoxBus
local C = HellBoxControls
local CM = CustomModifiersMod
B.install_hooks()
C.install_squad_hooks()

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

local function make_player_entry(u, owned, kills)
	return {
		stats = { kills = kills or 0 },
		player_go = {
			exists = function() return true end,
			owned = function() return owned ~= false end,
			has = function(_, k) return k == "avatar_unit" and u ~= nil end,
			get = function(_, k) return k == "avatar_unit" and u or nil end,
		},
	}
end

local function make_state(p_entries, enemies, is_server)
	local en_map = {}
	for _, e in ipairs(enemies or {}) do en_map[e] = { state = { health_state = e._health } } end
	local h_masters, h_slaves = {}, {}
	for _, pe in ipairs(p_entries or {}) do
		local u = pe.player_go:get("avatar_unit")
		if u then
			h_slaves[u] = { state = u._health }
			if u._owned then h_masters[u] = { state = u._health } end
		end
	end
	for _, e in ipairs(enemies or {}) do
		h_slaves[e] = { state = e._health }
		if e._owned then h_masters[e] = { state = e._health } end
	end
	return {
		is_server = (is_server ~= false),
		mission_seed = 20261205,
		generated_level = { seed = 42 },
		players = p_entries or {},
		entity_manager = {
			component_name_to_contexts = {
				health = { master = h_masters, slave = h_slaves },
			},
			components = { health = HealthComponent, shield = ShieldComponent },
			get_slave_entities = function(_, kind)
				if kind == "enemy" then return en_map end
				return {}
			end,
			get_master_entities = function(_, kind)
				if kind == "health" then return h_masters end
				return {}
			end,
		},
	}
end

-- ============================================================================ 2. K23 E161 流血速度（不累乘、关掉还原、普通房间失效）
do
	C.reset_squad()
	GATE_BLOCKED = false
	local u1 = make_unit({ player = true, bleed = 2.0, downed = true, hp = -10 })
	CUR_STATE = make_state({ make_player_entry(u1, true) })
	set_params({ k23_bleed_mult = 5.0 })
	local ents = { [u1] = { state = u1._health } }
	HealthComponent:update_masters(ents, 0.1)
	check(approx(u1._health.constitution_decay, 10.0), "E161.1 5x 流血设为 10.0")
	HealthComponent:update_masters(ents, 0.1)
	check(approx(u1._health.constitution_decay, 10.0), "E161.2 连续帧不累乘（仍为 10.0）")
	-- 普通房间客机门禁拦截 -> 立即恢复原版 2.0
	GATE_BLOCKED = true
	HealthComponent:update_masters(ents, 0.1)
	check(approx(u1._health.constitution_decay, 2.0), "E161.3 普通房间门禁生效时自动还原原版流血 2.0")
	GATE_BLOCKED = false
	HealthComponent:update_masters(ents, 0.1)
	check(approx(u1._health.constitution_decay, 10.0), "E161.4 门禁放行后恢复 10.0")
	set_params({ k23_bleed_mult = 1.0 })
	HealthComponent:update_masters(ents, 0.1)
	check(approx(u1._health.constitution_decay, 2.0), "E161.5 关闭倍率回 1.0x 还原原值 2.0")
end

-- ============================================================================ 3. K23 E162 自救模式与起身血量（禁自救 / 多拍不掉计数 / 原版拍键改血量）
do
	C.reset_squad()
	local u1 = make_unit({ player = true, downed = true, hp = -10, max_hp = 300 })
	CUR_STATE = make_state({ make_player_entry(u1, true) })
	local ctx = { state = u1._char, settings = { character_info = { get_up_reset_presses_time = 1.5, get_up_presses_needed = 10 } } }
	-- 3a) 禁止自救
	set_params({ k23_self_revive_mode = "ban" })
	CharacterComponent:command_master(u1, ctx, "modify_get_up_presses", 1)
	check(u1._char.get_up_presses == 0 and u1._health.is_downed == true, "E162.1 禁止自救拦截拍键")
	-- 3b) 自定义多拍（3 拍）：中间经历 update_masters 不得因 reset_timer<=0 清零！
	u1._char.get_up_reset_timer = 0 -- 模拟倒地前残留 <=0
	set_params({ k23_self_revive_mode = "custom", k23_self_revive_presses = 3, k23_self_revive_hp = 20 })
	CharacterComponent:command_master(u1, ctx, "modify_get_up_presses", 1)
	CharacterComponent:update_masters({ [u1] = ctx }, 0.1)
	CharacterComponent:command_master(u1, ctx, "modify_get_up_presses", 1)
	CharacterComponent:update_masters({ [u1] = ctx }, 0.1)
	check(u1._health.is_downed == true and u1._char.get_up_presses == 2, "E162.2 自定义 3 拍在帧更新中保留进度=2（不误清零）")
	CharacterComponent:command_master(u1, ctx, "modify_get_up_presses", 1)
	check(u1._health.is_downed == false and approx(u1._health.hitpoints_real, 60.0), "E162.3 第 3 拍起身恢复 300*20%=60 血")
	-- 3c) 原版拍键（vanilla）+ 自定义起身血量比例（80%）在 update_masters 起立时生效
	u1._health.is_downed = true; u1._health.hitpoints_real = -10; u1._health.hitpoints = -10; u1._char.get_up_presses = 0
	set_params({ k23_self_revive_mode = "vanilla", k23_self_revive_hp = 80 })
	for _ = 1, 10 do CharacterComponent:command_master(u1, ctx, "modify_get_up_presses", 1) end
	CharacterComponent:update_masters({ [u1] = ctx }, 0.05)
	check(u1._health.is_downed == false and approx(u1._health.hitpoints_real, 240.0), "E162.4 原版拍键满 10 次在 update_masters 起立按 80% 恢复 240 血")
end

-- ============================================================================ 4. K23 E163 被救持久伤痕（真实静态 on_enter(unit, ctx) 签名 + 立即刷上限 + 跨局清）
do
	C.reset_squad()
	B.reset_session(false)
	local u1 = make_unit({ player = true, max_hp = 200, hp = 100 })
	CUR_STATE = make_state({ make_player_entry(u1, true) })
	set_params({ k23_scar_on = true, k23_scar_step = 15, k23_scar_floor = 25 })
	-- 原版调用：第 1 参数是 u1，ctx 中没有 .unit
	CharacterStateDownedGetUp.on_enter(u1, { state = u1._char }, nil, nil, CharacterComponent)
	check(approx(B.hp_mult(CUR_STATE, u1), 0.85), "E163.1 真实签名 on_enter(unit, ctx) 叠加第 1 层伤痕 0.85x")
	check(approx(u1._health.max_hitpoints, 170.0), "E163.2 爬起当帧立即刷新 max_hitpoints=170（不误重置为 1.0x）")
	for _ = 1, 10 do
		CharacterStateDownedGetUp.on_enter(u1, { state = u1._char }, nil, nil, CharacterComponent)
	end
	check(approx(B.hp_mult(CUR_STATE, u1), 0.25) and approx(u1._health.max_hitpoints, 50.0), "E163.3 伤痕保底钳制在 25%（max_hp=50）")
	-- 模拟死亡换新单位但同玩家槽位：伤痕跨复活保留
	local u1_respawn = make_unit({ player = true, max_hp = 200, hp = 200 })
	CUR_STATE = make_state({ make_player_entry(u1_respawn, true) })
	B.scan_hp(CUR_STATE)
	check(approx(u1_respawn._health.max_hitpoints, 50.0), "E163.4 同槽位增援复活后伤痕持久保留")
	-- 换局清空并还原
	B.reset_session(true)
	check(approx(B.hp_mult(CUR_STATE, u1_respawn), 1.0), "E163.5 跨局 reset_session 清空全部伤痕层数")
end

-- ============================================================================ 5. K23 E164/E165/E166 队友扶起（真实 setup_slave.on_interact.interact_action + 真实伤害总线）
do
	C.reset_squad()
	SIM_TIME = 200.0
	local rescuer = make_unit({ player = true, hp = 25, max_hp = 100, shield = { shield_activated = true, shieldpoints = 100 } })
	local target = make_unit({ player = true, downed = true, hp = -20, max_hp = 300, shield = { shield_activated = true, shieldpoints = 100 } })
	local bystander = make_unit({ player = true, hp = 100, max_hp = 100 })
	CUR_STATE = make_state({ make_player_entry(rescuer, true), make_player_entry(target, true), make_player_entry(bystander, true) })
	set_params({ k23_ally_revive_hp = 100, k23_revive_god_sec = 3, k23_revive_donate_pct = 30 })

	local slave_ctx = { state = {} }
	InteractableCharacterComponent:setup_slave(target, slave_ctx)
	local act_tbl = slave_ctx.state.on_interact(rescuer)
	-- 刚开始读条（尚未跑完 1s interact_action）：不能提前救起或提前扣施救者血！
	InteractableCharacterComponent:rpc_on_interact(1, target, 0, rescuer, "interactable_character")
	check(target._health.is_downed == true and approx(rescuer._health.hitpoints_real, 25.0), "E164.1 刚按下交互键读条未完成时不提前救起、不提前扣血")
	-- 1 秒读条完成执行 interact_action：恢复 100%*300=300 血（不被原版 75 覆盖）
	if act_tbl and act_tbl.interact_action then act_tbl.interact_action() end
	check(target._health.is_downed == false and approx(target._health.hitpoints_real, 300.0), "E164.2 扶起完成按被救者最大血量恢复 300 血（不被 75 覆盖）")
	check(approx(rescuer._health.hitpoints_real, 1.0), "E166.1 施救者献血 30% 保底留 1 血（25-30 -> 1）")

	-- E165 真实 HellBoxBus("damage") 无敌拦截验证（血量与护盾双免疫，旁人不受影响）
	HealthComponent:command_master(target, { state = target._health }, "do_damage", { power = 80 })
	HealthComponent:command_master(rescuer, { state = rescuer._health }, "do_damage", { power = 50 })
	HealthComponent:command_master(bystander, { state = bystander._health }, "do_damage", { power = 40 })
	ShieldComponent:command_master(target, { state = target._shield }, "do_damage", { power = 60 })
	check(approx(target._health.hitpoints_real, 300.0) and approx(rescuer._health.hitpoints_real, 1.0), "E165.1 真实伤害总线下救援双方免疫血量伤害")
	check(approx(target._shield.shieldpoints, 100.0), "E165.2 救援无敌期间同时免疫护盾掉血")
	check(approx(bystander._health.hitpoints_real, 60.0), "E165.3 旁观队友不吃无敌（按单位严格隔离）")
	SIM_TIME = 204.0
	HealthComponent:command_master(target, { state = target._health }, "do_damage", { power = 50 })
	check(approx(target._health.hitpoints_real, 250.0), "E165.4 3 秒后救援无敌正常过期")
end

-- ============================================================================ 6. K23 E167 战吼隔空拉人（兼容 table 与 string 事件 + 倒地禁自吼）& E168 出屏处决
do
	C.reset_squad()
	SIM_TIME = 300.0
	local p1 = make_unit({ player = true, x = 0, y = 0, hp = 100 })
	local p2 = make_unit({ player = true, x = 6, y = 0, downed = true, hp = -15, max_hp = 200 })
	CUR_STATE = make_state({ make_player_entry(p1, true), make_player_entry(p2, true) })
	set_params({ k23_shout_r = 8, k23_shout_cd = 30, k23_shout_hp = 50 })
	-- 6a) 传入原版 table 形态 { event = "move" }
	CustomizationComponent:command_master(p1, {}, "communication_event", { event = "move" })
	check(p2._health.is_downed == false and approx(p2._health.hitpoints_real, 100.0), "E167.1 战吼支持 {event='move'} 表参数隔空拉起队友")
	-- 6b) 倒地者自己喊“跟我走”不能拉起队友或自己
	SIM_TIME = 340.0
	p1._health.is_downed = true; p1._health.hitpoints_real = -5
	p2._health.is_downed = true; p2._health.hitpoints_real = -5
	CustomizationComponent:command_master(p1, {}, "communication_event", "move")
	check(p1._health.is_downed == true and p2._health.is_downed == true, "E167.2 倒地潜兵不能战吼拉人")
	-- 6c) E168 出屏延长至 6.0 秒（> 原版 4s 不被原版提前处决，满 6s 用 constitution-50 处决高血潜兵）
	p2._health.max_hp = 500; p2._health.constitution = -200
	p2._char._outside = true; p2._char.time_outside_screen = 0
	set_params({ k23_offscreen_sec = 6.0 })
	for _ = 1, 9 do CharacterComponent:update_masters({ [p2] = { state = p2._char } }, 0.5) end -- 4.5s > 4s
	check(p2._health.is_dead == false, "E168.1 设 6.0s 时在 4.5s 不会被原版 4s 提前处决")
	for _ = 1, 4 do CharacterComponent:update_masters({ [p2] = { state = p2._char } }, 0.5) end -- 6.5s >= 6s
	check(p2._health.is_dead == true and p2._health.hitpoints_real <= -250, "E168.2 满 6.0s 按 constitution-50 可靠处决")
end

-- ============================================================================ 7. K24 E169 贴贴（真实 equipment.wielder + 5 武器类名）& E170 孤狼 & E171 人数
do
	C.reset_squad()
	SIM_TIME = 400.0
	local p1 = make_unit({ player = true, x = 0, y = 0 })
	local p2 = make_unit({ player = true, x = 4, y = 0 })
	local e1 = make_unit({ enemy = true, x = 10, y = 0, hp = 500, max_hp = 500 })
	CUR_STATE = make_state({ make_player_entry(p1, true), make_player_entry(p2, true) }, { e1 }, true)

	-- 7a) E169 贴贴移速 + 真实武器组件（持有者仅在 equipment.wielder，不在武器 state 上！）
	set_params({ k24_buddy_r = 6, k24_buddy_spd = 20, k24_buddy_reload = 50 })
	check(approx(B.speed_mult(CUR_STATE, p1), 1.20), "E169.1 贴贴半径内移速 +20%")
	local w_gun = make_unit({ wielder = p1 })
	local gun_st = { reload_time = 2.0, rounds = 0, magazine_capacity = 30 }
	FirearmComponent:update_masters({ [w_gun] = { state = gun_st } }, 0.5)
	check(approx(gun_st.reload_time, 1.25), "E169.2 实弹枪通过 equipment.wielder 识别持有者加速换弹 +50%")
	local w_beam = make_unit({ wielder = p1 })
	local beam_st = { heat = 0.8, heat_dissipation_per_second = 0.4, firing_auto = false }
	BeamweaponComponent:update_masters({ [w_beam] = { state = beam_st } }, 0.5)
	check(beam_st.heat < 0.59, "E169.3 激光枪（BeamweaponComponent）贴贴额外加速散热")
	local w_arc = make_unit({ wielder = p1 })
	local arc_st = { heat = 0.1, heat_per_second = 0.5, charging = true }
	ArcweaponComponent:update_masters({ [w_arc] = { state = arc_st } }, 0.5)
	check(arc_st.heat > 0.36, "E169.4 电弧枪（ArcweaponComponent）贴贴额外加速蓄力")

	-- 7b) E170 孤狼增伤（真实 HellBoxBus("damage") 结算）
	p2._x = 22
	set_params({ k24_lone_r = 8, k24_lone_dmg = 60 })
	HealthComponent:command_master(e1, { state = e1._health }, "do_damage", { power = 100, owner_unit = p1, attacker_unit = w_gun })
	check(approx(e1._health.hitpoints_real, 340.0), "E170.1 孤狼距离 22m 经真实伤害总线造成 160 点伤害（500->340）")

	-- 7c) E171 开局 20 秒客机晚到保护 + 倒地动态增伤与减伤
	C.reset_squad()
	SIM_TIME = 410.0
	local p_late = nil -- 模拟 2P 尚未生成角色
	CUR_STATE = make_state({ make_player_entry(p1, true), make_player_entry(p_late, false) }, { e1 }, true)
	set_params({ k24_down_dmg = 40, k24_down_dr = 25 })
	C.tick_squad(CUR_STATE, 0.1)
	check(approx(B.damage_mult(CUR_STATE, p1, { power = 50, owner_unit = e1 }, "health"), 1.0), "E171.1 开局未满 20s 客机晚到时不误判为倒地吃减伤")
	SIM_TIME = 435.0 -- 超过 20s 保护期
	check(approx(B.damage_mult(CUR_STATE, p1, { power = 50, owner_unit = e1 }, "health"), 0.75), "E171.2 过 20s 保护期后真实伤害总线减伤 25%")
	check(approx(B.damage_mult(CUR_STATE, e1, { power = 50, owner_unit = p1 }, "health"), 1.40), "E171.3 过 20s 保护期后真实伤害总线对敌增伤 +40%")
end

-- ============================================================================ 8. K24 E173 垫底扶持（原版 on_player_death(state, avatar_unit) 签名）
do
	C.reset_squad()
	SIM_TIME = 500.0
	local p1 = make_unit({ player = true, x = 0, y = 0 })
	local p2 = make_unit({ player = true, x = 5, y = 0 })
	CUR_STATE = make_state({ make_player_entry(p1, true, 10), make_player_entry(p2, false, 2) }, {}, true)
	C.tick_squad(CUR_STATE, 0.1)
	-- 原版第 2 参数传的是 p2（avatar_unit），不是 CUR_STATE.players[2]！
	StateGame.on_player_death(CUR_STATE, p2)
	set_params({ k24_underdog = "most_deaths", k24_underdog_dr = 30, k24_underdog_spd = 20 })
	check(C.k24_underdog_slot(CUR_STATE) == 2, "E173.1 传入真实 avatar_unit 时正确累计 2 号槽位阵亡数")
	check(approx(B.damage_mult(CUR_STATE, p2, { power = 100 }, "health"), 0.70), "E173.2 垫底队友在真实伤害总线下获得 30% 减伤")
	check(approx(B.speed_mult(CUR_STATE, p2), 1.20), "E173.3 垫底队友获得 +20% 移速")
end

-- ============================================================================ 9. K24 E172 友伤击飞 & E174 唯一医生（真实 owner_unit/power + 全端一致性 + 远端 request_do_damage）
do
	C.reset_squad()
	SIM_TIME = 600.0
	local p1 = make_unit({ player = true, x = 0, y = 0, hp = 50, max_hp = 100 })
	local p2 = make_unit({ player = true, x = 3, y = 0, hp = 40, max_hp = 100 })
	local p_rem = make_unit({ player = true, remote = true, owner_peer = 2, x = 2, y = 0, hp = 60, max_hp = 100 })
	local host_st = make_state({ make_player_entry(p1, true), make_player_entry(p2, true), make_player_entry(p_rem, false) }, {}, true)
	local client_st = make_state({ make_player_entry(p1, false), make_player_entry(p2, false), make_player_entry(p_rem, true) }, {}, false)

	-- 9a) E172 真实原版友伤表 { power = 10, owner_unit = p1, attacker_unit = w }
	CUR_STATE = host_st
	CMD_LOG = {}
	set_params({ k24_ff_push = 14, k24_ff_knockdown_on = true, k24_ff_push_cd = 1.2 })
	HealthComponent:command_master(p2, { state = p2._health }, "do_damage", { power = 10, owner_unit = p1, attacker_unit = p1 })
	local pushed = 0
	for _, c in ipairs(CMD_LOG) do if c.u == p2 and c.cmd == "impulse" then pushed = pushed + 1 end end
	check(pushed == 1 and p2._char.do_knockdown == true, "E172.1 真实原版友伤字段 owner_unit/power 触发击飞与击倒")

	-- 9b) E174 唯一医生：主客机抽签必须一致（绝不可各自 math.random 抽出不同医生）
	set_params({ k24_medic_on = true, k24_medic_pct = 65, k24_medic_guns_on = true })
	CUR_STATE = host_st
	C.reset_squad()
	local host_medic = C.k24_ensure_medic(host_st)
	C.reset_squad()
	CUR_STATE = client_st
	local client_medic = C.k24_ensure_medic(client_st)
	check(host_medic ~= nil and host_medic == client_medic, "E174.1 房主与客机选出的唯一医生槽位必须 100% 一致")

	-- 9c) 医生子弹（本机与远端 request_do_damage）转治疗，且过滤爆炸物与坐车载具炮火
	CUR_STATE = host_st
	C._k24_medic_slot = 1 -- 指定 P1 为医生测试枪械/爆炸/载具过滤
	p2._health.hitpoints_real = 40; p2._health.hitpoints = 40
	local gun_u = make_unit({ wielder = p1 })
	HealthComponent:command_master(p2, { state = p2._health }, "do_damage", { power = 20, owner_unit = p1, attacker_unit = gun_u })
	check(approx(p2._health.hitpoints_real, 53.0), "E174.2 医生手持枪械 {power=20, owner_unit=p1} 治疗队友 40->53")
	local grenade_u = make_unit({ explosive = true })
	HealthComponent:command_master(p2, { state = p2._health }, "do_damage", { power = 20, owner_unit = p1, attacker_unit = grenade_u })
	check(approx(p2._health.hitpoints_real, 33.0), "E174.3 医生手雷/爆炸组件（explosive）在仅限手持枪械时不转回血")
	-- 远端医生（p_rem）射击本机潜兵 p2：走 do_damage + request_do_damage 两阶段也必须转治疗不扣血！
	C._k24_medic_slot = 3
	p2._health.hitpoints_real = 50; p2._health.hitpoints = 50
	HealthComponent:command_master(p2, { state = p2._health }, "do_damage", { power = 20, owner_unit = p_rem, attacker_unit = p_rem })
	HealthComponent:command_master(p2, { state = p2._health }, "request_do_damage", { owner_unit = p_rem, damage_hitpoints = 20 })
	check(p2._health.hitpoints_real > 50.0, "E174.4 远端医生走 request_do_damage 协议时转为回血而不扣血")
end

-- ============================================================================ 10. K24 E175 双人鱼跃击掌（联机远端 roll_forward 动画事件 + 真实敌军 power 扣血）
do
	C.reset_squad()
	SIM_TIME = 700.0
	local p_host = make_unit({ player = true, x = 0, y = 0, hp = 50, max_hp = 100 })
	local p_client = make_unit({ player = true, remote = true, owner_peer = 2, x = 1.8, y = 0, hp = 50, max_hp = 100 })
	local e1 = make_unit({ enemy = true, x = 1.0, y = 1.0, hp = 500, max_hp = 500 })
	CUR_STATE = make_state({ make_player_entry(p_host, true), make_player_entry(p_client, false) }, { e1 }, true)
	set_params({ k24_highfive_on = true, k24_highfive_r = 2.5, k24_highfive_dmg = 300, k24_highfive_heal = 35, k24_highfive_cd = 5 })

	-- 房主本机走 CharacterStateDodge.on_enter(p_host, ...)；远端客机只同步 command_slave("animation_event", "roll_forward")
	CharacterStateDodge.on_enter(p_host, { state = p_host._char }, nil, nil, CharacterComponent)
	CharacterComponent:command_slave(p_client, { state = p_client._char }, "animation_event", "roll_forward")
	local ok_hf, fired = pcall(C.step_k24_highfive, CUR_STATE)
	check(ok_hf and fired == true, "E175.1 房主本机鱼跃 + 远端客机 roll_forward 动画事件成功触发联机击掌（且与 enemy._read_unit_pos_tbl 坐标格式兼容不崩）")
	check(approx(e1._health.hitpoints_real, 200.0), "E175.2 冲击波以合法 power=300 对敌军造成真实伤害（500->200，不因 nil power 吞错）")
	check(approx(p_host._health.hitpoints_real, 85.0), "E175.3 击掌回血治疗本机潜兵 +35%（50->85）")
	-- 客机端不应重复结算击掌冲击波
	SIM_TIME = 710.0
	CUR_STATE.is_server = false
	CharacterStateDodge.on_enter(p_host, { state = p_host._char }, nil, nil, CharacterComponent)
	CharacterComponent:command_slave(p_client, { state = p_client._char }, "animation_event", "roll_forward")
	check(C.step_k24_highfive(CUR_STATE) == false, "E175.4 客机端不重复结算鱼跃击掌")
end

print(string.format("HELLBOX_SQUAD_CHECK: PASS=%d FAIL=%d", PASS, FAIL))
os.exit(FAIL == 0 and 0 or 1)
