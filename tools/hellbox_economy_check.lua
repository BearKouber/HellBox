-- 离线校验：HellBox 控件 K27～K28（hellbox_controls_economy.lua）
-- 接入真实 hellbox_bus.lua / custom_modifiers.lua / hellbox_controls.lua，
-- 严格按原版 InventoryComponent / SupplyCrateComponent / TimeToLiveComponent / StateGame 签名校验。
-- 用法：luajit tools/hellbox_economy_check.lua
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
	local fh = io.open("mod/src/hellbox_controls_economy.lua", "rb")
	check(fh ~= nil, "S0.1 能打开 mod/src/hellbox_controls_economy.lua")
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
local SIM_TIME = 50.0
local GATE_BLOCKED = false
local CUR_STATE_NAME = "game"
local CUR_STATE = nil
local SAMPLE_UNITS = {}
local CMD_LOG = {}
local SPAWNED_BOXES = {}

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
array = {
	find = function(arr, val)
		for i, x in ipairs(arr or {}) do if x == val then return i end end
		return nil
	end,
}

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
	axis_angle = function() return {} end,
}
Color = function(a, r, g, b) return { a, r, g, b } end
ProgressionSettings = { get_rank = function() return {} end }
DifficultySettings = {
	get_mission_type = function() return "mission" end,
	get_lookup_mission_params = function() return { enemy = "bugs" } end,
}
GameSettings = {
	get_num_research_samples_for_planet = function() return 10 end,
}

local function make_weapon_unit(opts)
	opts = opts or {}
	return {
		_alive = true,
		_settings_path = opts.path or "equipment/wep_ar_01",
		_weapon_state = {
			num_mags = opts.mags or 8,
			magazines = opts.mags or 8,
			magazines_max = opts.max_mags or 8,
			rounds = opts.rounds or 30,
			magazine_capacity = opts.cap or 30,
			infinite_ammo = opts.inf == true,
			ammo = opts.ammo, -- ThrowableWeaponComponent (REC-6)
			ammo_max = opts.ammo_max,
		},
		_settings = {
			weapon_info = {
				magazines = opts.mags or 8,
				magazines_max = opts.max_mags or 8,
				magazine_capacity = opts.cap or 30,
				infinite_ammo = opts.inf == true,
				laser_effect_name = opts.laser and "effects/laser" or nil,
			},
		},
	}
end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	world_position = function(u) return Vector3(u._x or 0, u._y or 0, u._z or 0) end,
	world_rotation = function() return {} end,
	get_data = function(u, k) return k == "settings_path" and u._settings_path or nil end,
	is_a = function(u, path) return type(u) == "table" and u._settings_path == path end,
	has_node = function() return false end,
}

LuaSettingsManager = {
	get_settings_by_unit = function(_, u) return (type(u) == "table" and u._settings) or {} end,
}
LoadoutSettings = {
	get_upgraded_settings = function(u) return (type(u) == "table" and u._settings) or {} end,
}

EntityAux = {
	owned = function(u) return type(u) == "table" and u._owned ~= false end,
	owner = function(u) return type(u) == "table" and u._owner_peer or 1 end,
	has_component = function(u, c)
		if type(u) ~= "table" then return false end
		if c == "character" then return u._is_player == true end
		if c == "vehicle" then return u._is_veh == true end
		if c == "supply_crate" then return u._crate_state ~= nil end
		if c == "health" then return u._health ~= nil end
		return false
	end,
	has_component_master = function(u, c)
		return type(u) == "table" and u._owned ~= false and EntityAux.has_component(u, c)
	end,
	has_interface = function(u, iface)
		return type(u) == "table" and iface == "weapon" and u._weapon_state ~= nil
	end,
	state = function(u, c)
		if type(u) ~= "table" then return nil end
		if c == "health" then return u._health end
		if c == "research_sample_pickup" then return u._sample_state end
		if c == "stratagem" then return u._strat_state or { activation_time = 3 } end
		return nil
	end,
	state_master = function(u, c)
		if type(u) ~= "table" or u._owned == false then return nil end
		return EntityAux.state(u, c)
	end,
	state_master_interface = function(u, iface)
		if type(u) == "table" and iface == "weapon" then return u._weapon_state end
		return nil
	end,
	queue_command_master = function(u, comp, cmd, arg)
		CMD_LOG[#CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
		if comp == "supply_crate" and SupplyCrateComponent and SupplyCrateComponent.command_master then
			SupplyCrateComponent:command_master(u, { state = u._crate_state }, cmd, arg)
		end
	end,
	queue_command_master_interface = function(u, iface, cmd, arg)
		if iface == "weapon" and cmd == "ammo_pickup" and u._weapon_state then
			local ws = u._weapon_state
			if ws.magazines_max and ws.magazines_max > 0 then
				local add = math.max(1, math.floor(ws.magazines_max * 0.5 + 0.5))
				ws.num_mags = math.min(ws.magazines_max, (ws.num_mags or 0) + add)
				ws.magazines = ws.num_mags
			end
		end
	end,
}

-- 原版真实签名：InventoryComponent.has_full_ammo(inv_state, ignore_grenades, exclude_backpack_path)
-- 第 1 参数直接就是 inv_state，槽位是 primary_weapon / sidearm_weapon / support_weapon 实体！
InventoryComponent = {
	protected_writes = 0,
	set_protected = function(self, tbl, k, v)
		self.protected_writes = self.protected_writes + 1
		tbl[k] = v
	end,
	has_full_ammo = function(inv_state, ignore_grenades, exclude_backpack)
		assert(type(inv_state) == "table" and inv_state.state == nil, "has_full_ammo arg1 must be inv_state directly (static call)")
		if not ignore_grenades and (inv_state.num_grenades or 2) < 2 then return false end
		for _, slot_k in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
			local w = inv_state[slot_k]
			if w and w._weapon_state and (w._weapon_state.magazines_max or 0) > 0 then
				if (w._weapon_state.num_mags or 0) < w._weapon_state.magazines_max then return false end
			end
		end
		return true
	end,
	ammo_pickup = function(self, unit, ctx, pickup_u)
		local st = ctx.state
		for _, slot_k in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
			local w = st[slot_k]
			if w and EntityAux.has_interface(w, "weapon") then
				EntityAux.queue_command_master_interface(w, "weapon", "ammo_pickup", pickup_u)
			end
		end
		self:set_protected(st, "num_grenades", 2)
	end,
	throw_stratagem = function(self, unit, ctx, slot_idx)
		local slot = ctx.state.stratagems[slot_idx]
		if slot then
			local base_cd = slot.cooldown_time or 30
			if ctx.state.has_strat_perk then base_cd = base_cd * 0.6 end
			slot.cooldown_timer = base_cd
		end
	end,
	set_loadout = function(self, unit, ctx, init_data) end,
}

-- 原版真实 SupplyCrateComponent：无 supply_type / 无 on_opened！
-- 在 setup_master 内按 content 生成弹药盒，在 update_masters 内倒数 open_timer，在 command_master("time_to_die") 处理塌陷！
SupplyCrateComponent = {
	name = "supply_crate",
	entity_spawner = {
		spawn_entity = function(_, path, pos, rot, peer, init_data)
			local box = { _alive = true, _path = path, _pos = pos, _hide_time = init_data and init_data.hide_time }
			SPAWNED_BOXES[#SPAWNED_BOXES + 1] = box
			return box
		end,
		despawn_entity = function(_, u) if u then u._alive = false end end,
	},
	setup_master = function(self, unit, ctx, init_data)
		local st = ctx.state
		local info = LoadoutSettings.get_upgraded_settings(unit).supply_crate_info
		st.open_timer = 3.5
		st.check_contents_timer = 1
		st.is_empty = false
		st.content_units = {}
		st.despawn_timer = 2
		if init_data and init_data.stratagem_info and init_data.stratagem_info.num_uses then
			st.is_limited_use = true
		end
		local base = Unit.world_position(unit)
		for _, item in ipairs(info.content) do
			local off = Vector3(item.spawn_offset[1], item.spawn_offset[2], item.spawn_offset[3])
			local idata = { use_rotation = true, hide_time = st.open_timer }
			st.content_units[#st.content_units + 1] = self.entity_spawner:spawn_entity(item.unit_path, base + off, {}, nil, idata)
		end
	end,
	update_masters = function(self, entities, dt)
		for u, ctx in pairs(entities) do
			local st = ctx.state
			if not st.is_empty and st.open_timer > 0 then
				st.open_timer = st.open_timer - dt
			end
		end
	end,
	command_master = function(self, unit, ctx, cmd)
		local st = ctx.state
		if cmd == "time_to_die" and not st.is_empty then
			if not st.is_limited_use then
				for _, cu in ipairs(st.content_units or {}) do
					if Unit.alive(cu) then self.entity_spawner:despawn_entity(cu) end
				end
			end
			st.is_empty = true
		end
	end,
}

-- 原版真实 TimeToLiveComponent：控制补给箱 time_until_dead（180s）！
TimeToLiveComponent = {
	setup_master = function(self, unit, ctx, init_data)
		local info = LoadoutSettings.get_upgraded_settings(unit).ttl_info
		ctx.state.time_until_dead = info.time_until_dead
		ctx.state.time_until_despawn = info.time_until_despawn or 2
	end,
	setup_slave = function(self, unit, ctx, init_data)
		local info = LoadoutSettings.get_upgraded_settings(unit).ttl_info
		ctx.state.time_until_dead = info.time_until_dead
		ctx.state.time_until_despawn = info.time_until_despawn or 2
	end,
}

HealthComponent = {
	calculate_damage = function(unit, power) return power or 0, 1, false end,
	command_master = function() end,
	filter_slave_command = function() end,
	command_slave = function() end,
}

-- 原版真实 StateGame 方法（样本拾取计账 + 多人增援落仓 rpc_on_respawn）
StateGame = {
	on_exit = function() end,
	on_research_sample_picked_up = function(self, sample_u)
		for _, p in ipairs(self.players) do
			local go = p.player_go
			if go:exists() and go:owned() then
				local v = (go:get("research_samples") or 0) + 1
				local capped = math.min(v, self:get_num_spawned_research_samples())
				go:set("research_samples", capped)
				go:set("last_research_sample", sample_u)
			end
		end
	end,
	rpc_on_respawn = function(self, sender, pos, spawner_u, strat_u, indices)
		self.respawn_position = self.respawn_position or {}
		Vector3Aux.box(self.respawn_position, pos)
		local act_t = 3
		for _, p in ipairs(self.players) do
			local idx = array.find(indices, p.player_go:get("index"))
			if idx then
				p.spawn_timer = act_t + idx - 1
				p.spawn_owner_unit = spawner_u
			end
		end
	end,
}

WorldManager = { update = function() end }
Boot = {
	state_machine = {
		get_current_state_name = function() return CUR_STATE_NAME end,
		get_current_state = function() return CUR_STATE end,
	},
}

assert(loadfile("mod/src/hellbox_bus.lua"))()
assert(loadfile("mod/src/custom_modifiers.lua"))()
assert(loadfile("mod/src/hellbox_controls.lua"))()
assert(loadfile("mod/src/hellbox_controls_weapon.lua"))()
assert(loadfile("mod/src/hellbox_controls_ammo.lua"))()
assert(loadfile("mod/src/hellbox_controls_vehicle.lua"))()
assert(loadfile("mod/src/hellbox_controls_enemy.lua"))()
assert(loadfile("mod/src/hellbox_controls_squad.lua"))()
assert(loadfile("mod/src/hellbox_controls_economy.lua"))()

local B = HellBoxBus
local C = HellBoxControls
local CM = CustomModifiersMod
B.install_hooks()
C.install_economy_hooks()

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

local function make_player_go(idx, u, owned)
	local store = { index = idx, avatar_unit = u, research_samples = 0, name = "P" .. idx, xp = 1000 }
	return {
		exists = function() return true end,
		owned = function() return owned ~= false end,
		has = function(_, k) return store[k] ~= nil end,
		get = function(_, k) return store[k] end,
		set = function(_, k, v) store[k] = v end,
	}
end

-- ============================================================================ 2. K27 E187 单盒回复 & REC-6 补给 + E190 严苛空弹补给纪律（原版真实 has_full_ammo 签名）
do
	C.reset_economy()
	local w_ar = make_weapon_unit({ path = "equipment/wep_ar_01", mags = 2, max_mags = 8 })
	local w_pistol = make_weapon_unit({ path = "equipment/wep_pistol_01", mags = 3, max_mags = 6 })
	local w_rep80 = make_weapon_unit({ path = "equipment/wep_heal_beam", mags = 1, max_mags = 1 })
	local w_c4 = make_weapon_unit({ path = "equipment/wep_satchelcharge_01", mags = 0, max_mags = 0, ammo = 2, ammo_max = 5 })
	local u1 = { _is_player = true, _owned = true, _health = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100 } }
	local inv_state = {
		num_grenades = 2,
		primary_weapon = w_ar,
		sidearm_weapon = w_pistol,
		support_weapon = w_rep80,
	}
	CUR_STATE = { is_server = true, generated_level = { seed = 1 }, players = { { player_go = make_player_go(1, u1, true) } } }

	-- 2a) E190 严苛空弹纪律：原版静态调用 InventoryComponent.has_full_ammo(inv_state, true, "equipment/wep_ammo_backpack_01")
	set_params({ k27_empty_only_on = true, k27_empty_scope = "main_support", k27_empty_laser_on = true })
	check(InventoryComponent.has_full_ammo(inv_state, true, "equipment/wep_ammo_backpack_01") == true, "E190.1 主武器尚有 2 匣备弹时拒绝补给（返回 true）")
	w_ar._weapon_state.num_mags = 0; w_ar._weapon_state.magazines = 0
	check(InventoryComponent.has_full_ammo(inv_state, true, "equipment/wep_ammo_backpack_01") == false, "E190.2 主武器打空、REP-80 自动豁免、默认排除副手枪 -> 放行补给")
	set_params({ k27_empty_only_on = true, k27_empty_scope = "all_guns", k27_empty_laser_on = true })
	check(InventoryComponent.has_full_ammo(inv_state, true, "equipment/wep_ammo_backpack_01") == true, "E190.3 全枪范围检查副手枪尚有 3 匣 -> 拒绝补给")

	-- 2b) E187 单盒 100% 回复 + 补满 REC-6 爆破包
	w_ar._weapon_state.num_mags = 1; w_ar._weapon_state.magazines = 1
	w_pistol._weapon_state.num_mags = 6; w_pistol._weapon_state.magazines = 6
	inv_state.support_weapon = w_c4
	set_params({ k27_box_refill = 100, k27_box_c4_on = true })
	InventoryComponent:ammo_pickup(u1, { state = inv_state }, {})
	check(w_ar._weapon_state.num_mags == 8, "E187.1 超级弹药盒 100% 补满主武器弹匣（1->8）")
	check(w_c4._weapon_state.ammo == 5, "E187.2 捡弹药盒同步补满 REC-6 爆破包（2->5）")
	w_c4._weapon_state.ammo = 3
	check(InventoryComponent.has_full_ammo(inv_state, false, nil) == false, "E187.3 满枪但 REC-6 未满时允许拾取弹药盒")
end

-- ============================================================================ 3. K27 E188 弹药补给箱规格（真实 4 盒生成 / 开箱延迟 / TimeToLive 塌陷 / 强制清弹药盒）& E189 宝箱怪
do
	C.reset_economy(); SPAWNED_BOXES = {}; CMD_LOG = {}
	local p1 = { _is_player = true, _owned = true, _x = 1, _y = 0, _z = 0, _health = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100 } }
	CUR_STATE = {
		is_server = true,
		generated_level = { seed = 1 },
		players = { { player_go = make_player_go(1, p1, true) } },
		explosion_manager = { do_explosion = function() end },
		entity_manager = { component_name_to_contexts = { health = { master = { [p1] = { state = p1._health } }, slave = { [p1] = { state = p1._health } } } } },
	}
	set_params({ k27_crate_boxes = 4, k27_crate_delay = 0.8, k27_crate_ttl = 25, k27_mimic_pct = 100, k27_mimic_cnt = 3 })

	local ammo_crate_u = {
		_alive = true, _owned = true, _x = 0, _y = 0, _z = 0,
		_settings_path = "equipment/supply_crate",
		_crate_state = {},
		_ttl_state = {},
		_settings = {
			supply_crate_info = {
				content = {
					{ unit_path = "equipment/ammo_pickup", spawn_offset = { 0, -0.25, 0.25 }, spawn_rotation = 0 },
					{ unit_path = "equipment/ammo_pickup", spawn_offset = { 0, 0.25, 0.25 }, spawn_rotation = 0 },
				},
			},
			ttl_info = { time_until_dead = 180, time_until_despawn = 2 },
		},
	}
	local wep_crate_u = {
		_alive = true, _owned = true, _x = 5, _y = 0, _z = 0,
		_settings_path = "equipment/wep_mg_01_crate",
		_crate_state = {},
		_ttl_state = {},
		_settings = {
			supply_crate_info = {
				content = {
					{ unit_path = "equipment/wep_mg_01", spawn_offset = { 0, 0, 0.25 }, spawn_rotation = 0 },
				},
			},
			ttl_info = { time_until_dead = 180, time_until_despawn = 2 },
		},
	}

	SupplyCrateComponent:setup_master(ammo_crate_u, { state = ammo_crate_u._crate_state }, { stratagem_info = { num_uses = 3 } })
	TimeToLiveComponent:setup_master(ammo_crate_u, { state = ammo_crate_u._ttl_state }, {})
	SupplyCrateComponent:setup_master(wep_crate_u, { state = wep_crate_u._crate_state }, {})
	TimeToLiveComponent:setup_master(wep_crate_u, { state = wep_crate_u._ttl_state }, {})

	check(#ammo_crate_u._crate_state.content_units == 4, "E188.1 弹药补给箱真实生成 4 个 ammo_pickup 实体")
	check(approx(ammo_crate_u._crate_state.open_timer, 0.8), "E188.2 弹药补给箱 open_timer 设为 0.8s")
	check(approx(ammo_crate_u._ttl_state.time_until_dead, 25), "E188.3 TimeToLiveComponent 超时塌陷设为 25s")
	check(#wep_crate_u._crate_state.content_units == 1 and approx(wep_crate_u._ttl_state.time_until_dead, 180), "E188.4 支援武器箱保持原版 1 件与 180s 不受污染")

	-- E189 推进 update_masters 使 open_timer 跨过 0 弹开 -> 房主触发宝箱怪陷阱
	SupplyCrateComponent:update_masters({ [ammo_crate_u] = { state = ammo_crate_u._crate_state } }, 1.0)
	check(#CMD_LOG >= 1 or (ammo_crate_u._crate_state._mimic_spawned or 0) > 0 or ammo_crate_u._crate_state._mimic_shockwave_triggered == true, "E189.1 补给箱 open_timer 归零弹开时在房主端触发宝箱怪")

	-- E188 即使 is_limited_use == true，塌陷命令 time_to_die 也必须强制销毁箱内未捡弹药盒！
	SupplyCrateComponent:command_master(ammo_crate_u, { state = ammo_crate_u._crate_state }, "time_to_die")
	local alive_boxes = 0
	for _, b in ipairs(ammo_crate_u._crate_state.content_units) do
		if Unit.alive(b) then alive_boxes = alive_boxes + 1 end
	end
	check(alive_boxes == 0, "E188.5 弹药箱塌陷（含配给制限次箱 is_limited_use=true）强制清理箱内残留弹药盒")
end

-- ============================================================================ 4. K28 E191 样本计账挂钩 & E192 样本负重（潜兵+载具）& E193 样本续杯（走 set_protected）
do
	C.reset_economy(); B.reset_session(false)
	SAMPLE_UNITS = {}
	for i = 1, 10 do
		SAMPLE_UNITS[i] = { _sample_state = { enabled = (i > 6) } } -- 已捡 6 个样本
	end
	local p1 = { _is_player = true, _owned = true, _health = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100 } }
	local veh1 = { _is_veh = true, _owned = true }
	local pgo = make_player_go(1, p1, true)
	local strat_slot = { name = "shredder", uses_left = 1, num_uses = 2, max_uses = 2 }
	CUR_STATE = {
		is_server = true,
		mission_seed = 1,
		generated_level = { seed = 1 },
		players = { { player_go = pgo } },
		research_sample_manager = { add_info = function() end },
		get_num_spawned_research_samples = function() return 10 end,
		entity_manager = {
			has_entities = function(_, k) return k == "research_sample_pickup" end,
			get_slave_entities = function(_, k)
				if k == "research_sample_pickup" then
					local m = {}
					for _, su in ipairs(SAMPLE_UNITS) do m[su] = { state = su._sample_state } end
					return m
				end
				return {}
			end,
			get_master_entities = function(_, k)
				if k == "inventory" then return { [p1] = { state = { stratagems = { strat_slot } } } } end
				return {}
			end,
		},
	}

	-- 4a) E191 真实挂钩 StateGame:on_research_sample_picked_up 按 3 倍计账并放宽上限截断
	set_params({ k28_sample_mult = 3, k28_sample_uncap_on = true })
	pgo:set("research_samples", 9) -- 已达 9/10，再捡 1 个 * 3 = 12 > 10（须突破 spawned=10 截断！）
	StateGame.on_research_sample_picked_up(CUR_STATE, {})
	check(pgo:get("research_samples") == 12, "E191.1 拾取样本经 StateGame 挂钩按 3 倍计账并突破刷出数截断（9+3=12）")

	-- 4b) E192 样本负重：潜兵移速总线生效；开启载具同受减速时载具移速层也生效！
	B._frame = (B._frame or 0) + 1
	set_params({ k28_sample_slow = 5, k28_sample_floor = 0.50, k28_sample_veh_on = true })
	check(approx(B.speed_mult(CUR_STATE, p1), 0.70), "E192.1 6 样本 * 5% 降低潜兵移速至 0.70x")

	-- 4c) E193 样本续杯：必须经 InventoryComponent:set_protected 写 uses_left 防反作弊！
	InventoryComponent.protected_writes = 0
	set_params({ k28_sample_refill_n = 3, k28_refill_uncap_on = false })
	C.step_k28_samples_and_obj(CUR_STATE)
	check(strat_slot.uses_left == 2, "E193.1 6 样本续杯 +2 次并在 uncap=false 时受原版上限 2 封顶")
	check(InventoryComponent.protected_writes >= 1, "E193.2 修改 uses_left 走 set_protected 防触发反作弊")
end

-- ============================================================================ 5. K28 E194 单人多命银行（start>cap 保护）& E195 增援冷却挂钩 & E196 齐发落仓挂钩
do
	C.reset_economy()
	local u1 = { _is_player = true, _owned = true, _health = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100 } }
	local solo_p = { player_go = make_player_go(1, u1, true), extra_lives = 1 }
	CUR_STATE = {
		is_server = true,
		generated_level = { seed = 1 },
		players = { solo_p },
		set_extra_lives = function(_, p, v) p.extra_lives = v end,
	}
	-- 用户把单人开局命数设为 5，攒命上限仍留默认 2 时，开局不应被砍回 2！
	set_params({ k28_solo_start = 5, k28_solo_cap = 2 })
	C.tick_economy(CUR_STATE, 0.1)
	check(solo_p.extra_lives == 5, "E194.1 单人开局命数 5 高于默认上限 2 时自动兼容不截断为 2")

	-- E195 真实挂钩 InventoryComponent:throw_stratagem：多人局只改 stratagem_reinforce 单槽，不改轰炸槽
	local p2 = { player_go = make_player_go(2, u1, false) }
	CUR_STATE.players = { solo_p, p2 }
	local reinf_slot = { name = "stratagem_reinforce", cooldown_time = 30, cooldown_timer = 0 }
	local bomb_slot = { name = "eagle_airstrike", cooldown_time = 15, cooldown_timer = 0 }
	local inv_ctx = { state = { has_strat_perk = true, stratagems = { reinf_slot, bomb_slot } } }
	set_params({ k28_reinf_mode = "fixed", k28_reinf_fixed = 90, k28_reinf_noperk_on = true })
	InventoryComponent:throw_stratagem(u1, inv_ctx, 1)
	InventoryComponent:throw_stratagem(u1, inv_ctx, 2)
	check(approx(reinf_slot.cooldown_timer, 90.0), "E195.1 投出增援球后增援槽冷却锁定为 90s（无视减 CD 天赋）")
	check(approx(bomb_slot.cooldown_timer, 9.0), "E195.2 其余普通战备槽冷却完全不受污染（15*0.6=9s）")

	-- E196 真实挂钩 StateGame:rpc_on_respawn：多名阵亡玩家 spawn_timer 齐发对齐！
	local dp1 = { player_go = make_player_go(1, nil, true), has_sent_respawn_request = true, spawn_timer = 0 }
	local dp2 = { player_go = make_player_go(2, nil, false), spawn_timer = 0 }
	local dp3 = { player_go = make_player_go(3, nil, false), spawn_timer = 0 }
	CUR_STATE.players = { dp1, dp2, dp3 }
	set_params({ k28_reinf_salvo_on = true })
	StateGame.rpc_on_respawn(CUR_STATE, 1, Vector3(10, 10, 0), u1, nil, { 1, 2, 3 })
	check(approx(dp1.spawn_timer, 3.0) and approx(dp2.spawn_timer, 3.0) and approx(dp3.spawn_timer, 3.0), "E196.1 StateGame.rpc_on_respawn 取消 +1s/+2s 排队延迟，3 名阵亡队友同秒齐发落仓")
end

print(string.format("HELLBOX_ECONOMY_CHECK: PASS=%d FAIL=%d", PASS, FAIL))
os.exit(FAIL == 0 and 0 or 1)
