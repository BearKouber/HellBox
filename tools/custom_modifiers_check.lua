-- 离线测试：验证 custom_modifiers.lua 的机制、世界与地图规则（时间流速/昼夜循环/地形火毒状态表/子弹时间/瞬间黑夜）与 ECA 规则
StatusTemplateSettings = {
	difficult_water = { status_name = "slow", element = "environment", amount = 0.45, duration = math.huge },
	difficult_snow = { status_name = "slow", element = "environment", amount = 0.35, duration = math.huge },
	carry_burden = { status_name = "slow", element = "environment", amount = 0.2, duration = math.huge },
	regular_burn = { status_name = "burn", element = "fire", power = 24, duration = 5 },
}

dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")

assert(type(CustomModifiersMod) == "table", "CustomModifiersMod missing")

-- 1. 机制解析
local res1 = CustomModifiersMod.apply_mech("boss_on=1;boss_kills=80;boss_min_diff=1;boss_max=2;hit_ammo_on=1;ff_mult=0.5;env_mode=ghost_town")
assert(res1 == "ok:n=7", "unexpected apply_mech result: " .. tostring(res1))
assert(CustomModifiersMod.mech_on("boss_on") == true)
assert(CustomModifiersMod.ff_mult() == 0.5)

-- 2. 世界与地图规则（时间流速、昼夜循环、地形/火毒状态覆写、任务驻军）
local resw = CustomModifiersMod.apply_world("time_scale=1.5;time_mode=ramp;tod_mode=cycle;tod_cycle_sec=120;weather=blizzard;garrison_mode=approach;garrison_count=16;garrison_style=heavy;extract_time=30;terrain_slow=0;status_mult=2;cam_dist=25;cam_spin=spin")
assert(resw == "ok:n=13", "unexpected apply_world result: " .. tostring(resw))

-- 时间流速计算（开局 1.5x -> 150秒时 +0.4x = 1.9x）
assert(math.abs(CustomModifiersMod.compute_time_scale(0, 100) - 1.5) < 1e-4)
assert(math.abs(CustomModifiersMod.compute_time_scale(150, 100) - 1.9) < 1e-4)

-- 昼夜循环权重（120秒/天：t=15s 处于 dawn->day 中点 0.5 / 0.5）
local tw = CustomModifiersMod.compute_tod_weights(15, 100)
assert(tw and math.abs(tw.dawn - 0.5) < 1e-4 and math.abs(tw.day - 0.5) < 1e-4, "tod cycle blend failed")

-- 地形减速归零 + 燃烧翻倍
assert(StatusTemplateSettings.difficult_snow.amount == 0, "terrain_slow=0 failed")
assert(StatusTemplateSettings.regular_burn.power == 48 and StatusTemplateSettings.regular_burn.duration == 10, "status_mult=2 failed")

-- 3. ECA 新动作（子弹时间 + 瞬间黑夜）
local res2 = CustomModifiersMod.apply_rules("kill_heavy:bullet_time:3:3:100:0|downed:flash_night:15:15:100:0")
assert(res2 == "ok:n=2")
CustomModifiersMod.fire_event("kill_heavy", {})
assert(math.abs(CustomModifiersMod.compute_time_scale(0) - 0.35) < 1e-4, "bullet_time override failed")
CustomModifiersMod.fire_event("downed", {})
local tw2 = CustomModifiersMod.compute_tod_weights(15)
assert(tw2 and (tw2.ghost_town == 1.0 or tw2.night == 1.0), "flash_night override failed")

-- 4. mods= 永久参数池与统一 param 覆盖
local resm = CustomModifiersMod.apply_mods("dive_boom_on=1;shark_sec=2;cranked_sec=12;hp_link=share;exp_rad_mult=1.5;cam_angle=45;terrain_slow=0;garrison_mode=approach;garrison_count=16;tod_mode=cycle;tod_cycle_sec=120")
assert(resm == "ok:n=11", "unexpected apply_mods result: " .. tostring(resm))
assert(CustomModifiersMod.param_on("dive_boom_on") == true)
assert(CustomModifiersMod.param("shark_sec", 0) == 2)
assert(CustomModifiersMod.param("hp_link", "off") == "share")
assert(CustomModifiersMod.param("cam_angle", 0) == 45)
assert(StatusTemplateSettings.difficult_snow.amount == 0, "mods terrain_slow=0 failed")

-- 5. ECA v2（条件 + 目标 + 变量/标签/缩圈/抽奖）
local resv2 = CustomModifiersMod.apply_rules(
	"kill:add_var:1:0:100:0:always::self|"
	.. "kill:set_tag:1:0:100:0:var_ge:2:self|"
	.. "dive_land:shrink_zone:10:0:100:0:has_tag:1:all_players|"
	.. "kill_heavy:roll_pool:0:0:100:0:always::self"
)
assert(resv2 == "ok:n=4", "unexpected apply_rules v2 result: " .. tostring(resv2))
CustomModifiersMod.fire_event("kill", {})
assert(CustomModifiersMod.vars[0] == 1, "add_var #1 failed")
assert(not CustomModifiersMod.has_tag(1), "var_ge:2 should not fire at 1")
CustomModifiersMod.fire_event("kill", {})
assert(CustomModifiersMod.vars[0] == 2, "add_var #2 failed")
assert(CustomModifiersMod.has_tag(1) == true, "var_ge:2 should set tag 1 at 2")
CustomModifiersMod.fire_event("dive_land", {})
assert(CustomModifiersMod.safe_zone_rad == 120, "first shrink_zone should init 120, got " .. tostring(CustomModifiersMod.safe_zone_rad))
CustomModifiersMod.fire_event("dive_land", {})
assert(CustomModifiersMod.safe_zone_rad == 110, "second shrink_zone should shrink to 110")
CustomModifiersMod.fire_event("kill_heavy", {}) -- roll_pool 不报错

-- 6. V1.20.0 自由合体矩阵 + VIP/护卫/大魔王 Profile 解析 + SafeSpawn/SafeExplosion 回归防崩测试
Unit = {
	alive = function(u) return u ~= nil end,
	set_local_scale = function(u, node, v) u._scale = v end,
	world_position = function(u, node) return { x = u.x or 0, y = u.y or 0, z = 0 } end,
}
Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
	up = function() return { x = 0, y = 0, z = 1 } end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })
Quaternion = setmetatable({
	identity = function() return { x = 0, y = 0, z = 0, w = 1 } end,
}, { __call = function(_, axis, ang) return { axis = axis, ang = ang } end })
EntityAux = {
	has_component = function(u, c) return u and u.comp == c end,
	state = function(u, c) return u and u.hs end,
}

local vip_u = { comp = "character", hs = { hitpoints = 100, max_hitpoints = 100, constitution = -50 } }
local guard_u = { comp = "character", hs = { hitpoints = 100, max_hitpoints = 100, constitution = -50 } }
local heavy_e = { comp = "enemy", hs = { hitpoints = 1200, max_hitpoints = 1200, constitution = 0 } }
local fake_state = {
	is_server = true,
	generated_level = { enemy = "bugs" },
	players = {
		{ name = "VIP1", player_go = { exists = function() return true end, owned = function() return true end, get = function() return vip_u end } },
		{ name = "GUARD2", player_go = { exists = function() return true end, owned = function() return false end, get = function() return guard_u end } },
	},
}
CustomModifiersMod.vip_unit = vip_u
CustomModifiersMod.apply_mods("vip_mode=1;vip_hp_mult=5;vip_scale=2.2;vip_dive_boom=1;guard_scale=0.6;guard_speed_mult=1.4")
local resb = CustomModifiersMod.apply_bindings("vip:thorns_pct:80|guards:cd_mult:0.5|heavy_enemies:scale:2.4")
assert(resb == "ok:n=3", "apply_bindings failed: " .. tostring(resb))

local pv = CustomModifiersMod.resolve_profile(fake_state, vip_u)
assert(math.abs(pv.scale - 2.2) < 1e-4, "VIP scale expected 2.2, got " .. tostring(pv.scale))
assert(math.abs(pv.hp_mult - 5.0) < 1e-4, "VIP hp_mult expected 5.0, got " .. tostring(pv.hp_mult))
assert(pv.dive_boom_dmg >= 500, "VIP dive_boom expected >=500")
assert(pv.thorns_pct == 80, "VIP thorns expected 80")

local pg = CustomModifiersMod.resolve_profile(fake_state, guard_u)
assert(math.abs(pg.scale - 0.6) < 1e-4, "Guard scale expected 0.6, got " .. tostring(pg.scale))
assert(math.abs(pg.speed_mult - 1.4) < 1e-4, "Guard speed expected 1.4")
assert(math.abs(pg.cd_mult - 0.5) < 1e-4, "Guard cd_mult expected 0.5")

local pe = CustomModifiersMod.resolve_profile(fake_state, heavy_e)
assert(math.abs(pe.scale - 2.4) < 1e-4, "Heavy enemy scale expected 2.4, got " .. tostring(pe.scale))

-- SafeExplosion 字段核对（必须包含 blast_radius / center_power / blast_power / force）
local einfo = CustomModifiersMod.build_explosion_info(400, 6.0, true)
assert(einfo.blast_radius == 6.0 and einfo.center_power == 400 and einfo.blast_power > 0 and einfo.force > 0, "SafeExplosion fields invalid")

-- SafeSpawn 防崩回归测试（17:24:58 闪退修复：过滤未加载资源 + 非空 callback_object + perform_overlap=false）
Application = {
	can_get = function(kind, path) return path == "characters/bug_tank/bug_tank" end,
	time_since_launch = function() return 100 end,
}
local spawned_calls = {}
fake_state.spawn_manager = {
	queue_spawn = function(self, path, pos, rot, cb, cparam, setup, keep, mig, cfilt, overlap, osize, ign)
		assert(path == "characters/bug_tank/bug_tank", "Unloaded unit slipped through can_get: " .. tostring(path))
		assert(type(cb) == "table" and type(cb.on_entity_spawned) == "function", "callback_object must be non-nil table!")
		assert(overlap == false, "perform_overlap must be false to prevent overlap_size=nil C++ crash!")
		assert(pos.z == 100, "spawn pos.z must be 100 for downward raycast!")
		spawned_calls[#spawned_calls + 1] = path
	end,
}
local n_sp = CustomModifiersMod.safe_spawn_ring(fake_state, { x = 10, y = 20, z = 0 }, 5, "heavy", 4, 10)
assert(n_sp == 5 and #spawned_calls == 5, "safe_spawn_ring expected 5 safe spawns, got " .. tostring(n_sp))

-- 7. reset 完整还原
CustomModifiersMod.apply_mods("reset")
CustomModifiersMod.apply_bindings("reset")
CustomModifiersMod.apply_world("reset")
CustomModifiersMod.apply_mech("reset")
CustomModifiersMod.apply_rules("reset")
CustomModifiersMod.reset_session()
assert(math.abs(StatusTemplateSettings.difficult_snow.amount - 0.35) < 1e-6, "restore difficult_snow failed")
assert(StatusTemplateSettings.regular_burn.power == 24 and StatusTemplateSettings.regular_burn.duration == 5, "restore burn failed")
assert(CustomModifiersMod.compute_time_scale(0) == 1.0)
assert(CustomModifiersMod.param_on("dive_boom_on") == false)
assert(#CustomModifiersMod.bindings == 0)
assert(CustomModifiersMod.vars[0] == nil and not CustomModifiersMod.has_tag(1))

-- 8. 静态资产校验：检查 custom_modifiers.lua 中引用的 stratagem_* 战备名是否全部存在于 ai/strat_fields.json
local sf_f = io.open("ai/strat_fields.json", "rb")
local cm_f = io.open("mod/src/custom_modifiers.lua", "rb")
if sf_f and cm_f then
	local sf_txt = sf_f:read("*a")
	local cm_txt = cm_f:read("*a")
	sf_f:close()
	cm_f:close()
	local valid_strats = {
		stratagem_up = true,
		stratagem_down = true,
		stratagem_left = true,
		stratagem_right = true,
	}
	for name in sf_txt:gmatch('"(stratagem_[%w_]+)"%s*:%s*{') do
		valid_strats[name] = true
	end
	local bad_strats = {}
	for name in cm_txt:gmatch('"(stratagem_[%w_]+)"') do
		if not valid_strats[name] then
			bad_strats[name] = true
		end
	end
	local bad_list = {}
	for name in pairs(bad_strats) do bad_list[#bad_list + 1] = name end
	table.sort(bad_list)
	assert(#bad_list == 0, "Unknown stratagem names in custom_modifiers.lua: " .. table.concat(bad_list, ", "))
end

-- 9. 回归测试：2.5x 巨人潜兵在远端队友阵亡（CharacterComponent.rpc_animation_event("ragdoll_die")）时
--    必须先复位为 1.0x 再触发布娃娃，并标记 ragdoll_units 阻止 1Hz 脉冲重新缩放尸体引发 PhysX 崩溃
do
	local update_unit_calls = 0
	World = {
		update_unit = function(w, u) update_unit_calls = update_unit_calls + 1 end,
	}
	WorldManager = {
		get_world_proxy = function(_, name)
			return { get_world = function() return {} end }
		end,
	}
	Actor = {
		is_kinematic = function(a) return a.kinematic == true end,
	}
	Unit.local_scale = function(u, node) return u._scale or { x = 1, y = 1, z = 1 } end
	Unit.num_actors = function(u) return u._actors and #u._actors or 0 end
	Unit.actor = function(u, idx) return u._actors and u._actors[idx + 1] or nil end

	local rpc_called_with_scale = nil
	CharacterComponent = {
		update_masters = function() end,
		command_master = function() end,
		command_slave = function() end,
		handle_actors = function() end,
		update_slaves = function() end,
		rpc_animation_event = function(self, sender, unit, ev)
			rpc_called_with_scale = unit._scale and unit._scale.x or 1.0
			-- 模拟布娃娃生成动态刚体
			unit._actors = { { kinematic = false } }
		end,
	}
	CharacterStateMachine = {
		animation_event = function(unit, ev) end,
	}
	-- 触发挂钩安装
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod._hook_acc = 2.0
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5")
	CustomModifiersMod.tick(0.016)

	local remote_giant = { comp = "character", hs = { hitpoints = 250, max_hitpoints = 250, is_dead = false }, _scale = { x = 2.5, y = 2.5, z = 2.5 } }
	CustomModifiersMod.scaled_units[remote_giant] = 2.5

	local cc_inst = setmetatable({ world_proxy = { get_world = function() return {} end } }, { __index = CharacterComponent })
	CharacterComponent.rpc_animation_event(cc_inst, "peer_remote", remote_giant, "ragdoll_die")

	assert(rpc_called_with_scale ~= nil and math.abs(rpc_called_with_scale - 1.0) < 1e-4,
		"remote ragdoll_die must reset scale to 1.0 BEFORE entering ragdoll, got " .. tostring(rpc_called_with_scale))
	assert(CustomModifiersMod.scaled_units[remote_giant] == nil, "scaled_units should be cleared on remote ragdoll_die")
	assert(CustomModifiersMod.ragdoll_units[remote_giant] == true, "ragdoll_units should be marked on remote ragdoll_die")
	assert(update_unit_calls >= 1, "World.update_unit should flush 1.0x scale before ragdoll")

	-- 即使后续 is_dead 尚未同步，reset 后绝不可被 1Hz 脉冲重新缩放回 2.5x
	local st_ragdoll = {
		is_server = true,
		players = {
			{
				name = "QiQi",
				player_go = {
					exists = function() return true end,
					has = function() return true end,
					get = function(_, k) return k == "avatar_unit" and remote_giant or "QiQi" end,
					owned = function() return false end,
					owner = function() return "peer_remote" end,
				},
			},
		},
	}
	Boot = { state_machine = { current_state_name = "game", state = st_ragdoll } }
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(remote_giant._scale and math.abs(remote_giant._scale.x - 1.0) < 1e-4,
		"ragdolled unit must NEVER be re-scaled back to 2.5x, got " .. tostring(remote_giant._scale and remote_giant._scale.x))
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
end

-- 10. 回归测试：存活潜兵自带 16 根动态披风物理刚体，绝不可被 has_dynamic_physx_actor 误拦；
--     同时阵亡前 reset_scale_for_ragdoll 仍必须先复位 1.0x，真正激活 18 根躯干布娃娃后则必须拦截。
do
	local function make_helldiver_actors(body_dynamic)
		local arr = {}
		local idx_by_name = {}
		local function add(name, dyn, kin)
			local idx = #arr
			arr[#arr + 1] = { name = name, dynamic = dyn, kinematic = kin }
			idx_by_name[name] = idx
		end
		add("c_damage_zone", true, true)
		add("c_low_damage_zone", true, true)
		add("c_shield", true, true)
		for _, pre in ipairs({ "l_cape_ragdoll", "r_cape_ragdoll", "l_back_cape_ragdoll", "r_back_cape_ragdoll" }) do
			for _, n in ipairs({ "1", "2", "4", "5" }) do
				add(pre .. n, true, false) -- 存活期披风即 dynamic + non-kinematic
			end
		end
		for _, bn in ipairs({
			"boss", "hips", "spine1", "spine2", "spine4", "head",
			"l_shoulder", "r_shoulder", "l_elbow", "r_elbow", "l_wrist", "r_wrist",
			"l_thigh", "r_thigh", "l_knee", "r_knee", "l_foot", "r_foot",
		}) do
			add(bn, true, not body_dynamic)
		end
		return arr, idx_by_name
	end

	Actor.is_dynamic = function(a) return a.dynamic == true end
	Actor.is_kinematic = function(a) return a.kinematic == true end

	-- 10a: Unit.find_actor 可找到披风刚体名
	local actors_alive, map_alive = make_helldiver_actors(false)
	Unit.find_actor = function(u, name) return u._actor_map and u._actor_map[name] or nil end
	local p_alive = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false },
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
		_actors = actors_alive,
		_actor_map = map_alive,
	}
	local st_scale = {
		is_server = true,
		players = {
			{
				name = "07",
				player_go = {
					exists = function() return true end,
					has = function() return true end,
					get = function(_, k) return k == "avatar_unit" and p_alive or "07" end,
					owned = function() return true end,
					owner = function() return "peer_host" end,
				},
			},
		},
	}
	Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return st_scale end } }
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=0.4")
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(p_alive._scale and math.abs(p_alive._scale.x - 0.4) < 1e-4,
		"alive helldiver with 16 dynamic cape actors must scale immediately (find_actor path), got " .. tostring(p_alive._scale and p_alive._scale.x))

	-- 10b: Unit.find_actor 不索引 ragdoll 刚体（返回 nil）时的兜底路径
	local p_alive_nofind = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false },
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
		_actors = actors_alive,
		_actor_map = {}, -- find_actor("l_cape_ragdoll1") == nil
	}
	st_scale.players[1].player_go.get = function(_, k) return k == "avatar_unit" and p_alive_nofind or "07" end
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(p_alive_nofind._scale and math.abs(p_alive_nofind._scale.x - 0.4) < 1e-4,
		"alive helldiver with 16 dynamic cape actors must scale immediately (fallback count path), got " .. tostring(p_alive_nofind._scale and p_alive_nofind._scale.x))

	-- 10c: 阵亡前（仅 16 根披风动态、躯干尚未动态）reset_scale_for_ragdoll 必须把缩放复位回 1.0
	CustomModifiersMod._reset_scale_for_ragdoll(p_alive_nofind, nil)
	assert(p_alive_nofind._scale and math.abs(p_alive_nofind._scale.x - 1.0) < 1e-4,
		"reset_scale_for_ragdoll must reset alive-cape helldiver back to 1.0 before ragdoll, got " .. tostring(p_alive_nofind._scale and p_alive_nofind._scale.x))

	-- 10d: 躯干布娃娃激活（18 根躯干动态）时，即使未标 ragdoll_units / is_dead 也必须被拦截
	local actors_body_ragdoll, _ = make_helldiver_actors(true)
	local p_body_ragdoll = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false },
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
		_actors = actors_body_ragdoll,
		_actor_map = {},
	}
	st_scale.players[1].player_go.get = function(_, k) return k == "avatar_unit" and p_body_ragdoll or "07" end
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(p_body_ragdoll._scale and math.abs(p_body_ragdoll._scale.x - 1.0) < 1e-4,
		"body-ragdolled helldiver must be blocked from scaling, got " .. tostring(p_body_ragdoll._scale and p_body_ragdoll._scale.x))

	-- 11. 灵魂乱换 HUD 倒计时测试
	Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	CustomModifiersMod.apply_mods("soul_swap_sec=20")
	CustomModifiersMod.swap_acc = 5.5
	local hud_entry = HellBoxBus._hud_providers and HellBoxBus._hud_providers["cmod_status"]
	local hud_fn = type(hud_entry) == "table" and hud_entry.fn or nil
	assert(type(hud_fn) == "function", "cmod_status hud callback missing")
	local lines1 = hud_fn(st_scale, 100)
	local found_swap = nil
	for _, item in ipairs(lines1 or {}) do
		if type(item[1]) == "string" and item[1]:find("SOUL SWAP", 1, true) then
			found_swap = item
			break
		end
	end
	assert(found_swap and found_swap[1] == "[SOUL SWAP] 14.5s", "expected [SOUL SWAP] 14.5s, got " .. tostring(found_swap and found_swap[1]))
	assert(found_swap[2].r == 175, "expected normal cyan-purple color when >3s")

	-- 最后 3 秒变预警红橙色
	CustomModifiersMod.swap_acc = 17.8
	local lines2 = hud_fn(st_scale, 100)
	local found_warn = nil
	for _, item in ipairs(lines2 or {}) do
		if type(item[1]) == "string" and item[1]:find("SOUL SWAP", 1, true) then
			found_warn = item
			break
		end
	end
	assert(found_warn and found_warn[1] == "[SOUL SWAP] 2.2s" and found_warn[2].r == 255 and found_warn[2].g == 95,
		"expected warning color at 2.2s")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit.find_actor = nil
end

-- 12. 灵魂乱换资格测试：按任务终端（CharacterStateInteractObjective）允许互换并自动中止终端交互，在车内（CharacterStateSeated / current_seat_unit）禁止互换
do
	local teleports = {}
	local aborted_cmds = {}
	CharacterStateSeated = { name = "CharacterStateSeated" }
	CharacterStateInteractObjective = { name = "CharacterStateInteractObjective" }
	CharacterStateIdle = { name = "CharacterStateIdle" }

	local obj_term = { _term = true }
	local seat_veh = { _veh = true }
	local p_term = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false, is_downed = false },
		cs = { collision_enabled = true, has_spawned = true, is_seated = false, has_extracted = false },
		cm = {
			current_state = CharacterStateInteractObjective,
			current_interact_objective_unit = obj_term,
			interactor_state = { busy = true },
		},
		x = 10, y = 20,
	}
	local p_idle = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false, is_downed = false },
		cs = { collision_enabled = true, has_spawned = true, is_seated = false, has_extracted = false },
		cm = {
			current_state = CharacterStateIdle,
			interactor_state = { busy = false },
		},
		x = 40, y = 50,
	}
	local p_car = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false, is_downed = false },
		cs = { collision_enabled = true, has_spawned = true, is_seated = true, current_seat_unit = seat_veh, has_extracted = false },
		cm = {
			current_state = CharacterStateSeated,
			current_seat_unit = seat_veh,
		},
		x = 70, y = 80,
	}

	local orig_ea_state = EntityAux.state
	local orig_ea_sm = EntityAux.state_master
	local orig_ea_owned = EntityAux.owned
	local orig_ea_qcm = EntityAux.queue_command_master
	local orig_u_mover = Unit.mover
	local orig_u_fits = Unit.mover_fits_at
	local orig_v3a = _G.Vector3Aux

	EntityAux.state = function(u, c)
		if c == "health" then return u and u.hs end
		if c == "character" then return u and u.cs end
		return nil
	end
	EntityAux.state_master = function(u, c)
		if c == "character" then return u and u.cm end
		return nil
	end
	EntityAux.owned = function() return true end
	EntityAux.queue_command_master = function(u, comp, cmd, data)
		if comp == "mover" and cmd == "position_teleport" then
			teleports[u] = data
		else
			aborted_cmds[#aborted_cmds + 1] = { u = u, comp = comp, cmd = cmd }
		end
	end
	Unit.mover = function() return {} end
	Unit.mover_fits_at = function() return true end
	Vector3Aux = { box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end }

	local st_swap = {
		is_server = true,
		players = {
			{ name = "TERM", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_term or false end, owned = function() return true end, owner = function() return "p1" end } },
			{ name = "IDLE", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_idle or false end, owned = function() return true end, owner = function() return "p1" end } },
			{ name = "CAR",  player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_car  or false end, owned = function() return true end, owner = function() return "p1" end } },
		},
	}
	Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return st_swap end } }
	CustomModifiersMod.apply_mods("soul_swap_sec=10")
	CustomModifiersMod.swap_acc = 9.99
	CustomModifiersMod.tick(0.05)

	assert(teleports[p_term] ~= nil and teleports[p_idle] ~= nil,
		"player pressing mission objective terminal must swap with idle player")
	assert(teleports[p_car] == nil,
		"player seated in vehicle must NOT swap")
	assert(p_term.cm.interact_objective_aborted == true and p_term.cm.interact_objective_aborted_timer == 0,
		"swapped terminal player must have interact_objective_aborted=true & timer=0 for clean on_exit")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	EntityAux.state = orig_ea_state
	EntityAux.state_master = orig_ea_sm
	EntityAux.owned = orig_ea_owned
	EntityAux.queue_command_master = orig_ea_qcm
	Unit.mover = orig_u_mover
	Unit.mover_fits_at = orig_u_fits
	Vector3Aux = orig_v3a
end

-- 13. 回归测试：体型缩放严格目标隔离（军团士兵手榴弹 / 幻术师炸弹 / 炮台榴弹 / 机甲导弹 / 地雷 / 空袭 / 潜兵与敌军双向隔离）
do
	local function make_id_unit(id_hex, extra)
		local u = extra or {}
		return setmetatable(u, {
			__tostring = function() return "[#ID[" .. id_hex .. "]]" end,
		})
	end

	-- 保存旧全局并搭建完整的 Throwable / Explosive / Homing / LauncherTurret / ExplosionManager 模拟环境
	local saved = {
		Unit = Unit,
		EntityAux = EntityAux,
		Actor = Actor,
		Vector3 = Vector3,
		Vector3Aux = Vector3Aux,
		World = World,
		Boot = Boot,
		Timpani = Timpani,
		ThrowableComponent = ThrowableComponent,
		ExplosiveComponent = ExplosiveComponent,
		HomingComponent = HomingComponent,
		LauncherTurretComponent = LauncherTurretComponent,
		ExplosionManager = ExplosionManager,
	}

	local function v3_make(x, y, z)
		return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, {
			__mul = function(a, b)
				if type(a) == "number" then return v3_make(b.x * a, b.y * a, b.z * a) end
				return v3_make(a.x * b, a.y * b, a.z * b)
			end,
			__sub = function(a, b) return v3_make(a.x - b.x, a.y - b.y, a.z - b.z) end,
		})
	end
	Vector3 = setmetatable({
		distance = function(a, b)
			local dx, dy, dz = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), (a.z or 0) - (b.z or 0)
			return math.sqrt(dx * dx + dy * dy + dz * dz)
		end,
		length = function(v)
			return math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
		end,
		normalize = function(v)
			local l = math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
			if l < 1e-6 then return v3_make(0, 0, 0) end
			return v3_make(v.x / l, v.y / l, v.z / l)
		end,
	}, { __call = function(_, x, y, z) return v3_make(x, y, z) end })
	Vector3Aux = {
		unbox = function(t) return v3_make(t.x, t.y, t.z) end,
		box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
	}

	local last_exp_info = nil
	local last_vel = nil
	local last_pitch = nil
	Timpani = {
		set_bus_pitch = function(bus, cents)
			if bus == "vo" then last_pitch = cents end
		end,
	}
	World = {
		update_unit = function() end,
		create_particles = function() return 1 end,
	}
	Actor = {
		is_dynamic = function() return false end,
		is_kinematic = function() return false end,
		set_velocity = function(a, v) last_vel = { actor = a, v = v } end,
	}
	Unit = {
		alive = function(u) return type(u) == "table" and not u.dead end,
		-- 故意模拟真机极端情况：Unit.is_a 返回 false 且无 settings_path，验证 64 位 #ID 哈希兜底与白名单机制
		is_a = function() return false end,
		get_data = function(u, k) return u._data and u._data[k] or nil end,
		local_scale = function(u, node)
			if node == 0 then return u._scale or v3_make(1, 1, 1) end
			return (u._child_scales and u._child_scales[node]) or v3_make(1, 1, 1)
		end,
		set_local_scale = function(u, node, v)
			if node == 0 then
				u._scale = v
			else
				u._child_scales = u._child_scales or {}
				u._child_scales[node] = v
			end
		end,
		num_scene_graph_items = function(u) return u._nitems or 3 end,
		scene_graph_parent = function(_, i) return i > 0 and 0 or -1 end,
		num_actors = function(u) return u._has_actor and 1 or 0 end,
		actor = function(u, idx)
			if u._has_actor and (idx == 0 or idx == "c_collision") then return u._actor_obj or { id = "act" } end
			return nil
		end,
		world_position = function(u) return v3_make(u.x or 0, u.y or 0, u.z or 0) end,
	}
	EntityAux = {
		has_component = function(u, comp)
			if not u then return false end
			if u.comp == comp then return true end
			return u.comps and u.comps[comp] ~= nil or false
		end,
		state = function(u, comp)
			if not u then return nil end
			if comp == "health" then return u.hs end
			if comp == "character" then return u.cs end
			return u.comps and u.comps[comp] or nil
		end,
		owner = function(u) return u and u.net_owner or nil end,
		owned = function(u) return u and u.is_owned == true end,
	}

	local spawned_turret_proj = nil
	ThrowableComponent = {
		update_slaves = function() end,
		update_masters = function() end,
		command_master = function() end,
	}
	ExplosiveComponent = {
		update_slaves = function() end,
		command_master = function() end,
	}
	HomingComponent = {
		update_masters = function() end,
		update_slaves = function() end,
		command_master = function() end,
	}
	LauncherTurretComponent = {
		entity_spawner = {
			spawn_entity = function() return spawned_turret_proj end,
		},
		do_fire = function(self) return self.entity_spawner:spawn_entity() end,
	}
	ExplosionManager = {
		do_explosion = function(_, instigator, pos_box, info)
			last_exp_info = info
		end,
	}

	-- 强制重装本批模拟组件上的钩子
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.reset_session()

	local p_host = make_id_unit("4d817700197e8ee5", {
		comp = "character", is_owned = true, net_owner = "peer_host",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false },
		cs = { is_seated = false },
		x = 10, y = 10, z = 0,
	})
	local p_guest = make_id_unit("4d817700197e8ee5", {
		comp = "character", is_owned = false, net_owner = "peer_guest",
		hs = { hitpoints = 100, max_hitpoints = 100, is_dead = false },
		cs = { is_seated = false },
		x = 20, y = 10, z = 0,
	})
	local e_soldier = make_id_unit("1111111111111111", {
		comp = "enemy", net_owner = "peer_host",
		hs = { hitpoints = 300, max_hitpoints = 300, is_dead = false },
		x = 12, y = 10, z = 0,
	})
	local e_heavy = make_id_unit("2222222222222222", {
		comp = "enemy", net_owner = "peer_host",
		hs = { hitpoints = 1500, max_hitpoints = 1500, is_dead = false },
		x = 15, y = 10, z = 0,
	})

	local st_iso = {
		is_server = true,
		players = {
			{ name = "HOST", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_host or "HOST" end, owned = function() return true end, owner = function() return "peer_host" end } },
			{ name = "GUEST", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_guest or "GUEST" end, owned = function() return false end, owner = function() return "peer_guest" end } },
		},
		entity_manager = {
			get_slave_entities = function(_, name)
				if name == "enemy" then return { [e_soldier] = true, [e_heavy] = true } end
				return {}
			end,
		},
	}
	Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return st_iso end } }

	-- === 13a~13f：仅对潜兵启用 2.5x 缩放（目标=host），验证军团士兵手榴弹/幻术师炸弹/炮台/机甲/地雷/空袭/未知物/未设定队友全部不受影响 ===
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5;p_scale_target=host")
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(p_host._scale and math.abs(p_host._scale.x - 2.5) < 1e-4, "host helldiver must scale to 2.5x")
	assert(p_guest._scale == nil or math.abs(p_guest._scale.x - 1.0) < 1e-4, "guest helldiver must stay 1.0x when target=host")
	assert(e_soldier._scale == nil or math.abs(e_soldier._scale.x - 1.0) < 1e-4, "enemy must stay 1.0x when only player scaled")

	-- 13a: 军团士兵手榴弹（characters/cyborg_soldier/cyborg_soldier_grenade，#ID=35ff576978ec6726），无 owner_unit，网络 owner=房主 peer，紧挨房主 1m
	local cyb_gren = make_id_unit("35ff576978ec6726", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { throwable = {}, explosive = {}, equipment = {} },
		x = 11, y = 10, z = 0,
	})
	ThrowableComponent:update_slaves({ [cyb_gren] = {} }, 0.016)
	ThrowableComponent:update_masters({ [cyb_gren] = {} }, 0.016)
	assert(cyb_gren._scale == nil and cyb_gren._child_scales == nil,
		"cyborg_soldier_grenade must NEVER be scaled by helldiver scale!")
	last_vel = nil
	ThrowableComponent:command_master(cyb_gren, { settings = { throwable_info = { actor_name = "c_collision", throw_distance_min = 4, throw_distance_max = 12 } } }, "thrown", { power = 1, direction = { x = 1, y = 0, z = 0 } })
	assert(last_vel == nil, "cyborg_soldier_grenade throw velocity must NEVER be scaled by helldiver scale!")
	last_exp_info = nil
	ExplosionManager:do_explosion(cyb_gren, { x = 11, y = 10, z = 0 }, { blast_radius = 4.0, center_radius = 2.0 })
	assert(last_exp_info and math.abs(last_exp_info.blast_radius - 4.0) < 1e-4,
		"cyborg_soldier_grenade explosion radius must stay 4.0, got " .. tostring(last_exp_info and last_exp_info.blast_radius))

	-- 13b: 幻术师炸弹（#ID=c8fbf986ed030671，scale-trace.log 实锤复现）
	local ill_bomb = make_id_unit("c8fbf986ed030671", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { explosive = {}, homing = { homing_info = { max_velocity = 10 } } },
		x = 10.5, y = 10, z = 1,
	})
	ExplosiveComponent:update_slaves({ [ill_bomb] = {} }, 0.016)
	HomingComponent:update_masters({ [ill_bomb] = { state = ill_bomb.comps.homing } }, 0.016)
	assert(ill_bomb._scale == nil and ill_bomb._child_scales == nil,
		"illuminate_illusionist_bomb must NEVER be scaled by helldiver scale!")
	assert(math.abs(ill_bomb.comps.homing.homing_info.max_velocity - 10) < 1e-4,
		"illuminate_illusionist_bomb homing velocity must NEVER be scaled!")

	-- 13c: 未知无主投射物（不在任何名单里）绝不可走 peer 兜底继承房主潜兵体型
	local unknown_proj = make_id_unit("deadbeefcafebabe", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { throwable = {}, explosive = {} },
		x = 10.5, y = 10, z = 0,
	})
	ThrowableComponent:update_slaves({ [unknown_proj] = {} }, 0.016)
	assert(unknown_proj._scale == nil and unknown_proj._child_scales == nil,
		"unknown unowned projectile must NEVER inherit host helldiver scale via peer fallback!")

	-- 13d: 榴弹炮台发射同路径 equipment_impact_grenade_02（#ID=1c7a29b0c175c6f6）
	local turret_gren = make_id_unit("1c7a29b0c175c6f6", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { throwable = {}, explosive = { owner_unit = p_host } },
		x = 11, y = 10, z = 0,
	})
	spawned_turret_proj = turret_gren
	LauncherTurretComponent:do_fire({ comp = "turret" }, {})
	ThrowableComponent:update_slaves({ [turret_gren] = {} }, 0.016)
	assert(turret_gren._scale == nil and turret_gren._child_scales == nil,
		"grenade turret projectile must NEVER inherit helldiver scale!")
	-- 客机端远距离炮台榴弹（无 do_fire 标记，距离房主 12m）也必须被距离守卫拦截
	local remote_turret_gren = make_id_unit("1c7a29b0c175c6f6", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { throwable = {}, explosive = { owner_unit = p_host } },
		x = 25, y = 10, z = 0,
	})
	ThrowableComponent:update_slaves({ [remote_turret_gren] = {} }, 0.016)
	assert(remote_turret_gren._scale == nil and remote_turret_gren._child_scales == nil,
		"remote grenade turret projectile far from player must NOT inherit helldiver scale!")

	-- 13e: 机甲导弹 / 地雷 / 空袭 / 轨道激光，即使 explosive.owner_unit 指向房主潜兵，也绝不缩放
	for _, case in ipairs({
		{ id = "91142e076e411856", label = "mech_missile" },
		{ id = "7856ee155f856a82", label = "mine_01" },
		{ id = "bd3a8edd9e31cabd", label = "airstrike_01" },
		{ id = "3ba314d7670044dd", label = "orbital_strike" },
	}) do
		local np_u = make_id_unit(case.id, {
			net_owner = "peer_host",
			_has_actor = true,
			comps = { explosive = { owner_unit = p_host }, homing = { homing_owner_unit = p_host } },
			x = 10.5, y = 10, z = 0,
		})
		ExplosiveComponent:update_slaves({ [np_u] = {} }, 0.016)
		assert(np_u._scale == nil and np_u._child_scales == nil,
			case.label .. " must NEVER inherit helldiver scale!")
		last_exp_info = nil
		ExplosionManager:do_explosion(np_u, { x = 10.5, y = 10, z = 0 }, { blast_radius = 6.0, center_radius = 3.0 })
		assert(last_exp_info and math.abs(last_exp_info.blast_radius - 6.0) < 1e-4,
			case.label .. " explosion radius must stay 6.0!")
	end

	-- 13f: 房主潜兵本人扔出的手雷（#ID=3318fbb51bba5048）必须正常跟随 2.5x，未设定的客机队友扔出的手雷保持 1.0x
	local host_gren = make_id_unit("3318fbb51bba5048", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { throwable = {}, explosive = { owner_unit = p_host } },
		x = 10.5, y = 10, z = 0,
	})
	ThrowableComponent:update_slaves({ [host_gren] = {} }, 0.016)
	assert(host_gren._child_scales and host_gren._child_scales[1] and math.abs(host_gren._child_scales[1].x - 2.5) < 1e-4,
		"host helldiver's own grenade must still scale to 2.5x!")
	local guest_gren = make_id_unit("3318fbb51bba5048", {
		net_owner = "peer_guest",
		_has_actor = true,
		comps = { throwable = {}, explosive = { owner_unit = p_guest } },
		x = 20.5, y = 10, z = 0,
	})
	ThrowableComponent:update_slaves({ [guest_gren] = {} }, 0.016)
	assert(guest_gren._scale == nil and guest_gren._child_scales == nil,
		"unscaled guest helldiver's grenade must stay 1.0x!")

	-- === 13g：反向隔离：只设定敌军缩放（enemy_scale=2.2），潜兵及其手雷/爆炸/声线必须全部保持 1.0x ===
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	p_host._scale, p_guest._scale, e_soldier._scale, e_heavy._scale = nil, nil, nil, nil
	last_pitch = nil
	CustomModifiersMod.apply_mods("enemy_scale=2.2")
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(e_soldier._scale and math.abs(e_soldier._scale.x - 2.2) < 1e-4, "enemy_scale=2.2 must scale enemies")
	assert(e_heavy._scale and math.abs(e_heavy._scale.x - 2.2) < 1e-4, "enemy_scale=2.2 must scale heavy enemies")
	assert(p_host._scale == nil or math.abs(p_host._scale.x - 1.0) < 1e-4, "enemy_scale must NEVER scale host helldiver")
	assert(p_guest._scale == nil or math.abs(p_guest._scale.x - 1.0) < 1e-4, "enemy_scale must NEVER scale guest helldiver")
	assert(last_pitch == nil or last_pitch == 0, "enemy_scale must NEVER shift helldiver voice pitch")
	local p_gren_e = make_id_unit("3318fbb51bba5048", {
		net_owner = "peer_host",
		_has_actor = true,
		comps = { throwable = {}, explosive = { owner_unit = p_host } },
		x = 10.5, y = 10, z = 0,
	})
	ThrowableComponent:update_slaves({ [p_gren_e] = {} }, 0.016)
	assert(p_gren_e._scale == nil and p_gren_e._child_scales == nil,
		"enemy_scale must NEVER scale helldiver's grenade!")
	last_exp_info = nil
	ExplosionManager:do_explosion(p_gren_e, { x = 10.5, y = 10, z = 0 }, { blast_radius = 5.0, center_radius = 2.5 })
	assert(last_exp_info and math.abs(last_exp_info.blast_radius - 5.0) < 1e-4,
		"enemy_scale must NEVER scale helldiver's grenade explosion!")

	-- === 13h：精确合体目标隔离（仅重甲敌军 2.0x），普通敌军与潜兵全保持 1.0x ===
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	p_host._scale, p_guest._scale, e_soldier._scale, e_heavy._scale = nil, nil, nil, nil
	CustomModifiersMod.apply_bindings("heavy_enemies:scale:2.0")
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(e_heavy._scale and math.abs(e_heavy._scale.x - 2.0) < 1e-4, "heavy_enemies binding must scale heavy enemy to 2.0x")
	assert(e_soldier._scale == nil or math.abs(e_soldier._scale.x - 1.0) < 1e-4, "heavy_enemies binding must NOT scale regular soldier")
	assert(p_host._scale == nil or math.abs(p_host._scale.x - 1.0) < 1e-4, "heavy_enemies binding must NOT scale helldiver")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.apply_bindings("reset")
	CustomModifiersMod.reset_session()
	for k, v in pairs(saved) do _G[k] = v end
end

-- 14. 回归测试：倒地态允许位置互换 + 联机房主与客机同步互换（不抢跑，等客机离位或超时触发）+ 回放 Seek 清理缓存
do
	local teleports = {}
	local lobby_data = {}
	local orig_ea_state = EntityAux.state
	local orig_ea_sm = EntityAux.state_master
	local orig_ea_owned = EntityAux.owned
	local orig_ea_qcm = EntityAux.queue_command_master
	local orig_u_mover = Unit.mover
	local orig_u_fits = Unit.mover_fits_at
	local orig_v3a = _G.Vector3Aux
	local orig_ng = _G.NetworkGlobal
	local orig_sl = _G.SteamLobby
	local orig_boot = _G.Boot

	CharacterStateDowned = { name = "CharacterStateDowned" }
	CharacterStateDownedCrawl = { name = "CharacterStateDownedCrawl" }
	CharacterStateDead = { name = "CharacterStateDead" }
	CharacterStateIdle = { name = "CharacterStateIdle" }

	local p_downed = {
		comp = "character",
		hs = { hitpoints = -10, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = true },
		cs = { collision_enabled = true, has_spawned = true, is_seated = false, has_extracted = false },
		cm = { current_state = CharacterStateDownedCrawl },
		x = 10, y = 20, z = 0,
	}
	local p_host = {
		comp = "character",
		hs = { hitpoints = 100, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = false },
		cs = { collision_enabled = true, has_spawned = true, is_seated = false, has_extracted = false },
		cm = { current_state = CharacterStateIdle },
		x = 50, y = 60, z = 0,
	}
	local p_dead = {
		comp = "character",
		hs = { hitpoints = -150, max_hitpoints = 100, constitution = -100, is_dead = true, is_downed = false },
		cs = { collision_enabled = false, has_spawned = true, is_seated = false, has_extracted = false },
		cm = { current_state = CharacterStateDead },
		x = 90, y = 90, z = 0,
	}

	EntityAux.state = function(u, c)
		if c == "health" then return u and u.hs end
		if c == "character" then return u and u.cs end
		return nil
	end
	EntityAux.state_master = function(u, c)
		if c == "character" then return u and u.cm end
		return nil
	end
	EntityAux.owned = function(u) return u == p_host or u == p_downed end
	EntityAux.queue_command_master = function(u, comp, cmd, data)
		if comp == "mover" and cmd == "position_teleport" then
			teleports[u] = { x = data.x, y = data.y, z = data.z }
		end
	end
	Unit.mover = function() return {} end
	Unit.mover_fits_at = function() return true end
	Vector3Aux = { box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end }
	SteamLobby = {
		set_data = function(_, k, v) lobby_data[k] = v end,
		data = function(_, k) return lobby_data[k] end,
	}
	NetworkGlobal = {
		lobby = {
			lobby = {},
			backend_type = "STEAM",
			is_valid = function() return true end,
			lobby_host = function() return "peer_host" end,
		},
	}

	-- 14a：单机同端，倒地玩家与正常玩家必须互换，真死玩家禁止互换
	local st_downed = {
		is_server = true,
		mission_seed = 777,
		game_id = "g1",
		players = {
			{ name = "HOST", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_host or false end, owned = function() return true end, owner = function() return "peer_host" end } },
			{ name = "DOWNED", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_downed or false end, owned = function() return true end, owner = function() return "peer_host" end } },
			{ name = "DEAD", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_dead or false end, owned = function() return true end, owner = function() return "peer_host" end } },
		},
	}
	Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return st_downed end } }
	CustomModifiersMod.apply_mods("soul_swap_sec=10")
	CustomModifiersMod.swap_acc = 9.99
	CustomModifiersMod.tick(0.05)
	assert(teleports[p_host] ~= nil and teleports[p_downed] ~= nil, "downed player must swap positions with live player!")
	assert(teleports[p_dead] == nil, "dead player must NOT swap positions!")

	-- 14b：联机房主 ↔ 远端倒地客机：房主先发 hb_swap 并挂起不抢跑；远端客机移出原位后房主下一帧立刻传送
	teleports = {}
	lobby_data = {}
	CustomModifiersMod.reset_session()
	EntityAux.owned = function(u) return u == p_host end
	local p_remote_downed = {
		comp = "character",
		hs = { hitpoints = -15, max_hitpoints = 100, constitution = -100, is_dead = false, is_downed = true },
		cs = { collision_enabled = true, has_spawned = true, is_seated = false, has_extracted = false },
		x = 120, y = 130, z = 0,
	}
	local st_coop = {
		is_server = true,
		mission_seed = 888,
		game_id = "g2",
		players = {
			{ name = "HOST", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_host or false end, owned = function() return true end, owner = function() return "peer_host" end } },
			{ name = "GUEST", player_go = { exists = function() return true end, has = function() return true end, get = function(_, k) return k == "avatar_unit" and p_remote_downed or false end, owned = function() return false end, owner = function() return "peer_guest" end } },
		},
	}
	Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return st_coop end } }
	CustomModifiersMod.apply_mods("soul_swap_sec=10")
	CustomModifiersMod.swap_acc = 9.99
	CustomModifiersMod.tick(0.05)
	assert(type(lobby_data.hb_swap) == "string" and lobby_data.hb_swap:find("^HBS2|1|888|") ~= nil,
		"host must broadcast hb_swap before moving itself")
	assert(teleports[p_host] == nil and CustomModifiersMod.swap_pending_local ~= nil,
		"host must wait for remote guest departure/lead time instead of teleporting ahead of guest")
	-- 模拟客机收到 hb_swap 后已瞬移到房主坐标 (50, 60)
	p_remote_downed.x, p_remote_downed.y = 50, 60
	CustomModifiersMod.tick(0.016)
	assert(teleports[p_host] ~= nil and math.abs(teleports[p_host].x - 120) < 1e-4 and math.abs(teleports[p_host].y - 130) < 1e-4,
		"host must teleport immediately once remote guest leaves original spot")
	assert(CustomModifiersMod.swap_pending_local == nil, "pending swap must clear after firing")

	-- 14c：回放 Seek 清理 Unit 缓存验证
	CustomModifiersMod.scaled_units[p_host] = 0.4
	CustomModifiersMod.ragdoll_units[p_host] = true
	CustomModifiersMod.clear_replay_unit_caches()
	assert(next(CustomModifiersMod.scaled_units) == nil and next(CustomModifiersMod.ragdoll_units) == nil,
		"clear_replay_unit_caches must empty scaled_units & ragdoll_units")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	EntityAux.state = orig_ea_state
	EntityAux.state_master = orig_ea_sm
	EntityAux.owned = orig_ea_owned
	EntityAux.queue_command_master = orig_ea_qcm
	Unit.mover = orig_u_mover
	Unit.mover_fits_at = orig_u_fits
	Vector3Aux = orig_v3a
	NetworkGlobal = orig_ng
	SteamLobby = orig_sl
	Boot = orig_boot
end

-- 15. 巨人死亡/复活防卡 1 帧回归测试：空投仓出舱期暂缓放大 + CharacterStateDead.on_enter 前置复位 + 僵尸 Unit 句柄定期清理 + _has_scaled_enemy
do
	local orig_ea_state = EntityAux.state
	local orig_ea_sm = EntityAux.state_master
	local orig_ea_has = EntityAux.has_component
	local orig_u_alive = Unit.alive
	local orig_u_set = Unit.set_local_scale
	local orig_u_ls = Unit.local_scale
	local orig_boot = Boot

	local dead_enter_scale = nil
	CharacterStateDead = {
		on_enter = function(u, ctx)
			dead_enter_scale = u._scale and u._scale.x or nil
		end,
	}
	CharacterStateCutscene = {
		on_exit = function(u, ctx) end,
	}
	CustomModifiersMod._all_hooks_done = false

	Unit.alive = function(u) return type(u) == "table" and u._dead_unit ~= true end
	Unit.set_local_scale = function(u, idx, v) u._scale = { x = v.x, y = v.y, z = v.z } end
	Unit.local_scale = function(u, idx) return u._scale or { x = 1.0, y = 1.0, z = 1.0 } end
	EntityAux.has_component = function(u, c)
		if c == "character" then return type(u) == "table" and u.is_char == true end
		if c == "health" then return type(u) == "table" and u.hs ~= nil end
		return false
	end
	EntityAux.state = function(u, c)
		if c == "character" then return u.cs end
		if c == "health" then return u.hs end
		return nil
	end
	EntityAux.state_master = function(u, c)
		if c == "character" then return u.cm end
		return nil
	end

	local p_pod = {
		is_char = true,
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
		cs = { has_spawned = false, collision_enabled = false, is_seated = false },
		cm = { current_state = { name = "CharacterStateCutscene" } },
		hs = { hitpoints = 100, max_hitpoints = 100, constitution = -50, is_dead = false, is_downed = false },
	}
	local zombie_u = { is_char = true, _dead_unit = true }
	local st_pod = {
		is_server = true,
		players = {
			{
				name = "07",
				player_go = {
					exists = function() return true end,
					has = function() return true end,
					get = function(_, k) return k == "avatar_unit" and p_pod or "07" end,
					owned = function() return true end,
					owner = function() return "peer_host" end,
				},
			},
		},
	}
	Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return st_pod end } }
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=1.8")
	CustomModifiersMod.ragdoll_units[zombie_u] = true
	CustomModifiersMod.scaled_units[zombie_u] = 1.8

	-- 15a: 空投仓出舱演出中绝不提前放大到 1.8x
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(math.abs(p_pod._scale.x - 1.0) < 1e-4, "respawning player inside hellpod cutscene must stay 1.0x, got " .. tostring(p_pod._scale.x))

	-- 15b: 出舱结束（CharacterStateCutscene.on_exit）后提速脉冲并顺利放大到 1.8x，且仅玩家缩放时 _has_scaled_enemy=false，且清理僵尸句柄
	p_pod.cs.has_spawned = true
	p_pod.cs.collision_enabled = true
	p_pod.cm.current_state.name = "CharacterStateIdle"
	CustomModifiersMod.pulse_acc = 0.0
	CharacterStateCutscene.on_exit(p_pod, {})
	assert(CustomModifiersMod.pulse_acc >= 0.85, "CharacterStateCutscene.on_exit should boost pulse_acc for fast post-pod scaling")
	CustomModifiersMod.pulse_acc = 1.0
	CustomModifiersMod.tick(0.016)
	assert(math.abs(p_pod._scale.x - 1.8) < 1e-4, "player should scale to 1.8x after hellpod cutscene exits, got " .. tostring(p_pod._scale.x))
	assert(CustomModifiersMod._has_scaled_enemy == false, "player-only giant mode must keep _has_scaled_enemy=false")
	assert(CustomModifiersMod.ragdoll_units[zombie_u] == nil and CustomModifiersMod.scaled_units[zombie_u] == nil,
		"2s prune must remove destroyed zombie Unit keys from ragdoll_units & scaled_units")

	-- 15c: CharacterStateDead.on_enter 必须在进入原版死亡函数前复位为 1.0x
	CharacterStateDead.on_enter(p_pod, {})
	assert(dead_enter_scale ~= nil and math.abs(dead_enter_scale - 1.0) < 1e-4,
		"CharacterStateDead.on_enter must reset giant to 1.0x BEFORE original on_enter runs, got " .. tostring(dead_enter_scale))
	assert(CustomModifiersMod.ragdoll_units[p_pod] == true, "CharacterStateDead.on_enter must mark ragdoll_units")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	EntityAux.state = orig_ea_state
	EntityAux.state_master = orig_ea_sm
	EntityAux.has_component = orig_ea_has
	Unit.alive = orig_u_alive
	Unit.set_local_scale = orig_u_set
	Unit.local_scale = orig_u_ls
	Boot = orig_boot
	CharacterStateDead = nil
	CharacterStateCutscene = nil
end

print("PASS: custom_modifiers_check.lua (with SafeSpawn/SafeExplosion/VIP+Guards+Bindings/ECA-v3/StratCheck/RemoteRagdollScale/AliveCapeScale/SoulSwapHud/ObjectiveSwap/ScaleIsolation/DownedSyncSwap/GiantDeathRespawn)")
