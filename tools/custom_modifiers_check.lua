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

	-- 方案 A：缩放潜兵死亡彻底禁用原生 18 关节 PhysX 布娃娃，不缩尸体、不调原版 ragdoll_die，保留安全非布娃娃飞尸演出
	assert(rpc_called_with_scale == nil,
		"remote giant ragdoll_die must skip native PhysX ragdoll activation completely")
	assert(CustomModifiersMod.scaled_units[remote_giant] == nil, "scaled_units should be cleared on remote ragdoll_die")
	assert(CustomModifiersMod.ragdoll_units[remote_giant] == true, "ragdoll_units should be marked on remote ragdoll_die")

	-- 推进 4 帧后，绝不会补发原版 ragdoll_die
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.tick(0.016)
	assert(rpc_called_with_scale == nil,
		"remote giant death must NEVER wake PhysX ragdoll on later frames")

	-- 即使后续 is_dead 尚未同步，标记 ragdoll_units 后绝不可被 1Hz 脉冲重新加入 scaled_units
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
	assert(CustomModifiersMod.scaled_units[remote_giant] == nil and CustomModifiersMod.ragdoll_units[remote_giant] == true,
		"dead scaled player must stay in ragdoll_units and never be re-added to scaled_units")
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

	-- 15c: 方案 A — CharacterStateDead.on_enter 走零卡顿纯脚本飞尸：保留 1.8x 巨人尸体体形，标记 ragdoll_units 并清 scaled_units
	CharacterStateDead.on_enter(p_pod, {})
	assert(dead_enter_scale ~= nil and math.abs(dead_enter_scale - 1.8) < 1e-4,
		"Plan A non-ragdoll giant death must keep 1.8x giant corpse scale, got " .. tostring(dead_enter_scale))
	assert(CustomModifiersMod.ragdoll_units[p_pod] == true and CustomModifiersMod.scaled_units[p_pod] == nil,
		"CharacterStateDead.on_enter must mark ragdoll_units and clear scaled_units")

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

-- 16. 巨人潜兵站立死亡防 PhysX 卡顿回归测试：
--     teleport_local_scale 瞬移复位 + teleport_cape + 披风动态刚体清速 + 主端立即广播联机 RPC 但本地延 2 帧开布娃娃 + 1.0x 原版零延迟
do
	local orig_u_alive = Unit.alive
	local orig_u_tls = Unit.teleport_local_scale
	local orig_u_set = Unit.set_local_scale
	local orig_u_ls = Unit.local_scale
	local orig_u_ae = Unit.animation_event
	local orig_u_fe = Unit.flow_event
	local orig_u_has_ae = Unit.has_animation_event
	local orig_u_na = Unit.num_actors
	local orig_u_act = Unit.actor
	local orig_actor = Actor
	local orig_csm = CharacterStateMachine
	local orig_csd = CharacterStateDead
	local orig_ea_has = EntityAux.has_component

	local teleport_scale_calls = 0
	local anim_log = {}
	local flow_log = {}
	local rpc_tx_log = {}
	local vel_zero_calls = 0
	local ang_zero_calls = 0
	local final_ragdoll_vel = nil

	Unit.alive = function(u) return type(u) == "table" and u._dead ~= true end
	Unit.teleport_local_scale = function(u, idx, v)
		teleport_scale_calls = teleport_scale_calls + 1
		u._scale = { x = v.x, y = v.y, z = v.z }
	end
	Unit.set_local_scale = function(u, idx, v) u._scale = { x = v.x, y = v.y, z = v.z } end
	Unit.local_scale = function(u, idx) return u._scale or { x = 1, y = 1, z = 1 } end
	local orig_u_da = Unit.destroy_actor
	local kinematic_freeze_calls = 0
	local destroyed_cape_actors = 0
	Unit.has_animation_event = function(u, ev) return ev == "teleport_cape" or ev == "ragdoll_die" or ev == "downed_idle" end
	Unit.destroy_actor = function(u, idx)
		if u._actors and u._actors[idx + 1] then
			u._actors[idx + 1] = false
			destroyed_cape_actors = destroyed_cape_actors + 1
		end
	end
	Unit.animation_event = function(u, ev)
		anim_log[#anim_log + 1] = { u = u, ev = ev, sc = u._scale and u._scale.x or 1 }
		if ev == "ragdoll_die" and u._torso_actor then
			u._torso_actor.kinematic = false
		end
	end
	Unit.flow_event = function(u, ev)
		flow_log[#flow_log + 1] = { u = u, ev = ev }
	end
	Unit.num_actors = function(u) return u._actors and #u._actors or 0 end
	Unit.actor = function(u, idx)
		local a = u._actors and u._actors[idx + 1] or nil
		return a ~= false and a or nil
	end
	Actor = {
		is_dynamic = function(a) return a.dynamic ~= false end,
		is_kinematic = function(a) return a.kinematic == true end,
		set_kinematic = function(a, k)
			a.kinematic = k
			if k == true then kinematic_freeze_calls = kinematic_freeze_calls + 1 end
		end,
		set_velocity = function(a, v)
			if v.x == 0 and v.y == 0 and v.z == 0 then
				vel_zero_calls = vel_zero_calls + 1
			else
				final_ragdoll_vel = v
			end
		end,
		set_angular_velocity = function(a, v)
			if v.x == 0 and v.y == 0 and v.z == 0 then
				ang_zero_calls = ang_zero_calls + 1
			end
		end,
	}
	EntityAux.has_component = function(u, c) return c == "character" and type(u) == "table" and u.is_char == true end

	CharacterStateMachine = {
		network_router = {
			transmit_to_all_others = function(self, rpc, u, ev)
				rpc_tx_log[#rpc_tx_log + 1] = { rpc = rpc, u = u, ev = ev }
			end,
		},
		animation_event = function(u, ev)
			if CharacterStateMachine.network_router then
				CharacterStateMachine.network_router:transmit_to_all_others("rpc_animation_event", u, ev)
			end
			Unit.animation_event(u, ev)
			Unit.flow_event(u, ev)
		end,
	}
	CharacterStateDead = {
		on_enter = function(u, ctx)
			CharacterStateMachine.animation_event(u, "ragdoll_die")
		end,
	}
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.tick(0.016)

	-- 16a: 方案 A — 2.5x 巨人潜兵主端死亡（16 根动态披风刚体 + 18 根运动学躯干刚体 = 34 刚体）
	--      -> 拆掉 16 根披风动态刚体 + 绝不唤醒 18 根躯干 PhysX 布娃娃 + 立即广播 RPC + 本地播 downed_idle 并启动纯脚本抛物线炸飞翻滚！
	local orig_u_wp = Unit.world_position
	local orig_u_sp = Unit.set_local_position
	local orig_u_sr = Unit.set_local_rotation
	local orig_q = Quaternion
	Unit.world_position = function(u) return u._pos or { x = 10, y = 0, z = 0 } end
	Unit.set_local_position = function(u, _, v) u._pos = { x = v.x, y = v.y, z = v.z } end
	Unit.set_local_rotation = function(u, _, q) u._rot = q end
	Quaternion = { from_yaw_pitch_roll = function(y, p, r) return { y = y, p = p, r = r } end }

	local actors34 = {}
	for _ = 1, 16 do actors34[#actors34 + 1] = { dynamic = true, kinematic = false } end
	local torso_act = { dynamic = true, kinematic = true }
	actors34[#actors34 + 1] = torso_act
	for _ = 1, 17 do actors34[#actors34 + 1] = { dynamic = true, kinematic = true } end
	local giant_u = {
		is_char = true,
		_scale = { x = 2.5, y = 2.5, z = 2.5 },
		_pos = { x = 10, y = 0, z = 0 },
		_actors = actors34,
		_torso_actor = torso_act,
	}
	-- 验证真实 Stingray Vector3Box 爆炸解包记录（不依赖 pos_box.x 字段）
	local orig_v3a = Vector3Aux
	Vector3Aux = { unbox = function(b) return { x = b._bx, y = b._by, z = b._bz } end }
	CustomModifiersMod.scaled_units[giant_u] = 2.5
	CustomModifiersMod._record_last_exp({ _bx = 5, _by = 0, _bz = 0 }, { blast_radius = 48, force = 60, center_power = 4000 }, 2.5)
	Vector3Aux = orig_v3a
	assert(CustomModifiersMod._last_exp and CustomModifiersMod._last_exp.x == 5 and CustomModifiersMod._last_exp.r == 48,
		"Vector3Box explosion position & scaled radius must be unboxed and recorded")
	CharacterStateDead.on_enter(giant_u, { state = { mover_state = { velocity = { x = 30, y = 0, z = 0 } } } })

	assert(destroyed_cape_actors == 16 and kinematic_freeze_calls == 16,
		"all 16 dynamic cape actors must be frozen and destroyed via Unit.destroy_actor")
	assert(#rpc_tx_log == 1 and rpc_tx_log[1].rpc == "rpc_animation_event" and rpc_tx_log[1].ev == "ragdoll_die",
		"master must broadcast rpc_animation_event immediately for remote sync")
	assert(torso_act.kinematic == true, "18 torso ragdoll actors must NEVER wake up into dynamic PhysX")
	local saw_downed, saw_rd = false, false
	for _, e in ipairs(anim_log) do
		if e.u == giant_u and e.ev == "downed_idle" then saw_downed = true end
		if e.u == giant_u and e.ev == "ragdoll_die" then saw_rd = true end
	end
	assert(saw_downed and not saw_rd, "giant player death must play downed_idle and NEVER fire local ragdoll_die")
	assert(CustomModifiersMod._flying_corpses[giant_u] ~= nil and math.abs(CustomModifiersMod._flying_corpses[giant_u].sc - 2.5) < 0.02,
		"giant player death must launch parabolic flying corpse with preserved 2.5x scale")
	-- 模拟引擎/动画中途把尸体 scale 重置回 1.0x，验证飞尸步进立刻恢复 2.5x 巨人身材，且核爆下 0.4s 夸张飞出屏幕平面外！
	giant_u._scale = { x = 1.0, y = 1.0, z = 1.0 }
	for _ = 1, 20 do CustomModifiersMod.tick(0.02) end
	assert(math.abs(giant_u._scale.x - 2.5) < 0.02,
		"flying giant corpse must keep deformed 2.5x scale even if engine resets local_scale to 1.0")
	assert(giant_u._pos.x > 25.0 and giant_u._pos.z > 10.0 and giant_u._rot and giant_u._rot.p > 5.0,
		"mega explosion must blast giant corpse dramatically high and far out of the screen plane with wild tumble")
	assert(torso_act.kinematic == true, "torso actors must stay kinematic forever on scaled helldiver")

	-- 16a-2: 冲锋虫冲撞（BugTankStateRush）与生化坦克压飞（CyborgIfvStateRunOver）：站立不动的巨人潜兵被撞死也必须顺冲锋方向夸张飞出屏幕！
	local orig_ea_st = EntityAux.state
	local orig_u_wr = Unit.world_rotation
	local charger_u = {
		is_enemy = true,
		_pos = { x = 0, y = 0, z = 0 },
		_es = { current_state = { name = "BugTankStateRush" }, mover_state = { velocity = { x = 12, y = 0, z = 0 } } },
	}
	local rammed_u = {
		is_char = true,
		_scale = { x = 2.5, y = 2.5, z = 2.5 },
		_pos = { x = 2, y = 0.4, z = 0 },
		_actors = { { dynamic = true, kinematic = false }, { dynamic = true, kinematic = true } },
	}
	EntityAux.has_component = function(u, c)
		if c == "character" then return u and u.is_char == true end
		if c == "enemy" then return u and u.is_enemy == true end
		return false
	end
	EntityAux.state = function(u, c)
		if c == "enemy" then return u and u._es end
		return orig_ea_st and orig_ea_st(u, c)
	end
	Unit.world_rotation = function() return {} end
	Quaternion.forward = function() return { x = 1, y = 0, z = 0 } end
	CustomModifiersMod._last_exp = nil
	CustomModifiersMod.scaled_units[rammed_u] = 2.5
	CustomModifiersMod._record_corpse_hit(rammed_u, { attacker_unit = charger_u, power = 350 })
	assert(CustomModifiersMod._last_hit[rammed_u] and CustomModifiersMod._last_hit[rammed_u].kind == "ram"
		and CustomModifiersMod._last_hit[rammed_u].rush == true,
		"BugTankStateRush hit must be recorded as rush ram")
	-- 玩家站立不动（mover velocity = 0），验证仍按冲锋虫速度方向 (+X) 高抛夸张飞出屏幕并保持 2.5x 体型
	CharacterStateDead.on_enter(rammed_u, { state = { mover_state = { velocity = { x = 0, y = 0, z = 0 } } } })
	rammed_u._scale = { x = 1.0, y = 1.0, z = 1.0 }
	for _ = 1, 20 do CustomModifiersMod.tick(0.02) end
	assert(math.abs(rammed_u._scale.x - 2.5) < 0.02, "rammed giant corpse must preserve 2.5x scale")
	assert(rammed_u._pos.x > 16.0 and rammed_u._pos.z > 8.0 and rammed_u._rot and rammed_u._rot.p > 5.0,
		"charger ram must launch standing giant corpse dramatically forward and high out of plane")
	EntityAux.state = orig_ea_st
	Unit.world_rotation = orig_u_wr

	Unit.world_position = orig_u_wp
	Unit.set_local_position = orig_u_sp
	Unit.set_local_rotation = orig_u_sr
	Quaternion = orig_q
	Unit.destroy_actor = orig_u_da

	-- 16b: 1.0x 普通潜兵死亡零延迟直通
	local normal_u = { is_char = true, _scale = { x = 1.0, y = 1.0, z = 1.0 } }
	local before_n = #anim_log
	CharacterStateDead.on_enter(normal_u, {})
	assert(#anim_log == before_n + 1 and anim_log[#anim_log].u == normal_u and anim_log[#anim_log].ev == "ragdoll_die",
		"1.0x vanilla player death must fire ragdoll_die immediately with zero delay")

	CustomModifiersMod.reset_session()
	Unit.alive = orig_u_alive
	Unit.teleport_local_scale = orig_u_tls
	Unit.set_local_scale = orig_u_set
	Unit.local_scale = orig_u_ls
	Unit.animation_event = orig_u_ae
	Unit.flow_event = orig_u_fe
	Unit.has_animation_event = orig_u_has_ae
	Unit.num_actors = orig_u_na
	Unit.actor = orig_u_act
	Actor = orig_actor
	CharacterStateMachine = orig_csm
	CharacterStateDead = orig_csd
	EntityAux.has_component = orig_ea_has
end

-- 17. 巨人潜兵扫雷补偿回归测试（SweepDetectorComponent.update_slaves）：
--     2.5x 巨人手持扫雷器探头浮空（dz=2.2m）时必须补偿 3D 高度与放大半径，恢复 1.0x 后自动还原原版 range/range_max
do
	local orig_u_alive = Unit.alive
	local orig_u_wp = Unit.world_position
	local orig_u_hn = Unit.has_node
	local orig_u_nd = Unit.node
	local orig_ea_has = EntityAux.has_component
	local orig_ea_st = EntityAux.state
	local orig_sdc = SweepDetectorComponent

	local seen_range, seen_range_max = nil, nil
	SweepDetectorComponent = {
		update_slaves = function(self, entities, dt)
			for _, ctx in pairs(entities) do
				seen_range = ctx.state.range
				seen_range_max = ctx.state.range_max
			end
		end,
	}
	Unit.alive = function(u) return type(u) == "table" end
	Unit.has_node = function(u, name) return name == "j_muzzle" end
	Unit.node = function(u, name) return name == "j_muzzle" and 7 or 0 end
	Unit.world_position = function(u, node)
		if node == 7 then return { x = 10, y = 20, z = 2.2 } end
		return { x = 10, y = 20, z = 0.0 }
	end
	local giant_wielder = { name = "giant" }
	local det_unit = { eq = { wielder = giant_wielder, wielded = true } }
	EntityAux.has_component = function(u, c) return c == "equipment" and u == det_unit end
	EntityAux.state = function(u, c) return (c == "equipment" and u == det_unit) and u.eq or nil end

	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5")
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.scaled_units[giant_wielder] = 2.5

	local ents = { [det_unit] = { state = { range = 1.5, range_max = 10.0 } } }
	SweepDetectorComponent.update_slaves({}, ents, 0.016)
	-- 探头高 2.2m，水平半径 1.5 * 2.5 = 3.75m -> 三维补偿 range = sqrt(3.75^2 + 2.2^2) ≈ 4.3477 > 2.2m（必然能扫出脚下与盘面内未爆弹）
	local expect_r = math.sqrt((1.5 * 2.5) ^ 2 + 2.2 ^ 2)
	assert(seen_range ~= nil and math.abs(seen_range - expect_r) < 1e-3,
		"giant sweep detector range expected ~" .. tostring(expect_r) .. ", got " .. tostring(seen_range))
	assert(seen_range_max ~= nil and seen_range_max > 25.0,
		"giant sweep detector range_max should scale with giant size + dz, got " .. tostring(seen_range_max))

	-- 恢复 1.0x 后自动还原原版 range=1.5 / range_max=10.0
	CustomModifiersMod.scaled_units[giant_wielder] = nil
	SweepDetectorComponent.update_slaves({}, ents, 0.016)
	assert(math.abs(seen_range - 1.5) < 1e-4 and math.abs(seen_range_max - 10.0) < 1e-4,
		"sweep detector range must restore to vanilla after giant unscales, got " .. tostring(seen_range) .. "/" .. tostring(seen_range_max))

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit.alive = orig_u_alive
	Unit.world_position = orig_u_wp
	Unit.has_node = orig_u_hn
	Unit.node = orig_u_nd
	EntityAux.has_component = orig_ea_has
	EntityAux.state = orig_ea_st
	SweepDetectorComponent = orig_sdc
end

-- 18. 巨型潜兵空投仓同步放大 + 落地阴影放大 + 全程巨人出舱 + 砸地范围同步放大回归测试
do
	local orig_u_alive = Unit.alive
	local orig_u_tls = Unit.teleport_local_scale
	local orig_u_set = Unit.set_local_scale
	local orig_u_ls = Unit.local_scale
	local orig_u_wp = Unit.world_position
	local orig_u_ae = Unit.animation_event
	local orig_u_na = Unit.num_actors
	local orig_u_act = Unit.actor
	local orig_w = World
	local orig_hpc = HellpodComponent
	local orig_exm = ExplosionManager
	local orig_ea_has = EntityAux.has_component
	local orig_ea_st = EntityAux.state
	local orig_ea_stm = EntityAux.state_master
	local orig_boot_sm = Boot and Boot.state_machine or nil

	local giant_av = {
		name = "giant_diver",
		_pos = { x = 30.0, y = 145.0, z = 0.0 },
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
		_char_state = { has_spawned = true, collision_enabled = false, is_seated = false },
		_char_master = { current_state = { name = "CharacterStateCutscene" } },
	}
	local pod_u = {
		name = "player_hellpod",
		_pos = { x = 30.1, y = 145.0, z = 0.0 },
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
	}
	local shadow_u = {
		name = "hellpod_shadow",
		_scale = { x = 0.001, y = 0.001, z = 0.001 },
	}
	local turret_pod_u = {
		name = "turret_hellpod",
		_pos = { x = 35.0, y = 145.0, z = 0.0 },
		_scale = { x = 1.0, y = 1.0, z = 1.0 },
	}
	local turret_u = { name = "turret" }

	local world_updates = {}
	local anim_events = {}
	local pre_pod_scale_seen = nil
	local last_expl_info = nil

	Unit.alive = function(u) return type(u) == "table" end
	Unit.world_position = function(u, node) return u._pos or { x = 0, y = 0, z = 0 } end
	Unit.local_scale = function(u, node) return u._scale or { x = 1, y = 1, z = 1 } end
	Unit.teleport_local_scale = function(u, node, v) u._scale = { x = v.x, y = v.y, z = v.z } end
	Unit.set_local_scale = function(u, node, v) u._scale = { x = v.x, y = v.y, z = v.z } end
	Unit.animation_event = function(u, ev) anim_events[#anim_events + 1] = { u = u, ev = ev } end
	Unit.num_actors = function(u) return 0 end
	Unit.actor = function(u, i) return nil end
	World = {
		update_unit = function(w, u) world_updates[u] = (world_updates[u] or 0) + 1 end,
	}
	EntityAux.has_component = function(u, c)
		if u == giant_av and c == "character" then return true end
		return false
	end
	EntityAux.state = function(u, c)
		if u == giant_av and c == "character" then return u._char_state end
		return nil
	end
	EntityAux.state_master = function(u, c)
		if u == giant_av and c == "character" then return u._char_master end
		return nil
	end

	local fake_state = {
		is_server = true,
		players = {
			{
				name = "P1",
				player_go = {
					exists = function() return true end,
					owned = function() return true end,
					owner = function() return "p1" end,
					has = function(_, k) return k == "name" end,
					get = function(_, k)
						if k == "avatar_unit" then return giant_av end
						if k == "name" then return "P1" end
						return nil
					end,
				},
			},
		},
		world_proxy = { get_world = function() return { _w = true } end },
	}
	Boot.state_machine = {
		get_current_state_name = function() return "game" end,
		get_current_state = function() return fake_state end,
	}

	HellpodComponent = {
		update_masters = function(self, entities, dt) end,
		update_slaves = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				if u == pod_u then
					pre_pod_scale_seen = u._scale.x
					-- 模拟原版逐帧更新 shadow_decal_unit 缩放（从 0.001 到 1.0）
					local hs = ctx.state
					local hi = ctx.settings.hellpod_info
					if not hs.shadow_decal_unit then
						hs.shadow_decal_unit = shadow_u
						hs.shadow_decal_timer = hi.shadow_time
						shadow_u._scale = { x = hi.shadow_start_scale, y = hi.shadow_start_scale, z = hi.shadow_start_scale }
					else
						hs.shadow_decal_timer = math.max(0, hs.shadow_decal_timer - dt)
						local t = (hi.shadow_time - hs.shadow_decal_timer) / hi.shadow_time
						local s = hi.shadow_start_scale + (hi.shadow_end_scale - hi.shadow_start_scale) * t
						shadow_u._scale = { x = s, y = s, z = s }
					end
				end
			end
		end,
	}
	ExplosionManager = {
		do_explosion = function(self, instigator, pos_box, info, attacker_unit, owner_unit, collision_filter)
			last_expl_info = info
		end,
	}

	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5")
	CustomModifiersMod.tick(0.016)

	local hp_settings = { hellpod_info = { shadow_start_scale = 0.001, shadow_end_scale = 1.0, shadow_time = 1.4 } }
	local normal_av = { name = "normal_diver", _pos = { x = 40.0, y = 145.0, z = 0 }, _scale = { x = 1.0, y = 1.0, z = 1.0 } }
	local normal_pod_u = { name = "normal_strat_pod", _pos = { x = 42.0, y = 145.0, z = 0 }, _scale = { x = 1.0, y = 1.0, z = 1.0 } }
	local normal_wep_u = { name = "normal_wep_pickup", _scale = { x = 1.0, y = 1.0, z = 1.0 } }
	local orig_has_comp_18 = EntityAux.has_component
	EntityAux.has_component = function(u, c)
		if (u == giant_av or u == normal_av) and c == "character" then return true end
		return false
	end
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5;p_scale_target=host")
	CustomModifiersMod.tick(0.016)
	local ents = {
		[pod_u] = { state = { drop_state = 1, position = { x = 30.1, y = 145.0, z = 0 } }, settings = hp_settings },
		[turret_pod_u] = { state = { drop_state = 1, owner_unit = giant_av, stratagem_unit = turret_u, position = { x = 35.0, y = 145.0, z = 0 } }, settings = hp_settings },
		[normal_pod_u] = { state = { drop_state = 1, owner_unit = normal_av, stratagem_unit = normal_wep_u, position = { x = 42.0, y = 145.0, z = 0 } }, settings = hp_settings },
	}
	local comp_self = { world_proxy = fake_state.world_proxy }

	-- Frame 1: 巨人玩家空投仓在 on_hellpod_spawn 前就已放大到 2.5x，乘客同步放大到 2.5x，阴影 = 0.001 * 2.5；
	--          巨人呼叫的蓝/绿战备空投仓及其内部装备/炮台同样同步放大到 2.5x；1.0x 普通队友的战备空投仓保持 1.0x
	HellpodComponent.update_slaves(comp_self, ents, 0.016)
	assert(pre_pod_scale_seen ~= nil and math.abs(pre_pod_scale_seen - 2.5) < 1e-3,
		"player hellpod must scale to 2.5x before orig update_slaves/on_hellpod_spawn, got " .. tostring(pre_pod_scale_seen))
	assert(math.abs(giant_av._scale.x - 2.5) < 1e-3,
		"giant passenger must be scaled to 2.5x during pod drop/exit, got " .. tostring(giant_av._scale.x))
	assert(math.abs(shadow_u._scale.x - 0.0025) < 1e-4,
		"shadow decal on frame 1 expected 0.0025, got " .. tostring(shadow_u._scale.x))
	assert(CustomModifiersMod.scaled_hellpods[turret_pod_u] == 2.5 and math.abs(turret_pod_u._scale.x - 2.5) < 1e-3,
		"giant-owned stratagem hellpod must scale to 2.5x, got " .. tostring(turret_pod_u._scale.x))
	assert(turret_u._scale ~= nil and math.abs(turret_u._scale.x - 2.5) < 1e-3
		and CustomModifiersMod.scaled_stratagems[turret_u] == 2.5,
		"equipment/turret inside giant hellpod must scale to 2.5x")
	assert(CustomModifiersMod.scaled_hellpods[normal_pod_u] == false and math.abs(normal_pod_u._scale.x - 1.0) < 1e-4
		and math.abs(normal_wep_u._scale.x - 1.0) < 1e-4,
		"1.0x normal teammate stratagem hellpod and pickup must stay 1.0x")

	-- 验证 1Hz 脉冲期间处于出舱 Cutscene 的巨人不会被压回 1.0x
	CustomModifiersMod.tick(1.1)
	assert(math.abs(giant_av._scale.x - 2.5) < 1e-3,
		"1Hz tick must keep giant passenger at 2.5x while inside scaled hellpod cutscene, got " .. tostring(giant_av._scale.x))

	-- Frame 2 (落地下落完毕 dt=1.4s): 阴影幂等放大到 2.5x（绝不累乘到 6.25x）
	HellpodComponent.update_slaves(comp_self, ents, 1.4)
	assert(math.abs(shadow_u._scale.x - 2.5) < 1e-3,
		"shadow decal at landing expected 2.5x (idempotent), got " .. tostring(shadow_u._scale.x))

	-- 落地砸地爆炸：巨人玩家空投仓 & 巨人战备空投仓砸地半径 1.7 * 2.5 = 4.25m（伤害维持 4000）；普通队友战备空投仓保持 1.7m
	ExplosionManager.do_explosion({}, nil, { x = 30.1, y = 145.0, z = 0 },
		{ center_power = 4000, center_radius = 1.7, blast_radius = 1.7, blast_power = 0, ignore_armor = true },
		pod_u, nil, nil)
	assert(last_expl_info ~= nil and math.abs(last_expl_info.center_radius - 4.25) < 1e-3
		and math.abs(last_expl_info.blast_radius - 4.25) < 1e-3 and last_expl_info.center_power == 4000,
		"giant player hellpod landing explosion radius expected 4.25m with power=4000")

	ExplosionManager.do_explosion({}, nil, { x = 35.0, y = 145.0, z = 0 },
		{ center_power = 4000, center_radius = 1.7, blast_radius = 1.7, blast_power = 0, ignore_armor = true },
		turret_pod_u, giant_av, nil)
	assert(last_expl_info ~= nil and math.abs(last_expl_info.center_radius - 4.25) < 1e-3,
		"giant stratagem hellpod explosion radius expected 4.25m, got " .. tostring(last_expl_info and last_expl_info.center_radius))

	ExplosionManager.do_explosion({}, nil, { x = 42.0, y = 145.0, z = 0 },
		{ center_power = 4000, center_radius = 1.7, blast_radius = 1.7, blast_power = 0, ignore_armor = true },
		normal_pod_u, normal_av, nil)
	assert(last_expl_info ~= nil and math.abs(last_expl_info.center_radius - 1.7) < 1e-3,
		"1.0x teammate stratagem hellpod explosion must keep vanilla 1.7m radius")

	-- 舱门关闭（drop_state == 3）后清理乘客绑定
	ents[pod_u].state.drop_state = 3
	HellpodComponent.update_slaves(comp_self, ents, 0.016)
	assert(CustomModifiersMod.scaled_hellpod_passengers[giant_av] == nil,
		"closing hellpod must release scaled_hellpod_passengers binding")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit.alive = orig_u_alive
	Unit.teleport_local_scale = orig_u_tls
	Unit.set_local_scale = orig_u_set
	Unit.local_scale = orig_u_ls
	Unit.world_position = orig_u_wp
	Unit.animation_event = orig_u_ae
	Unit.num_actors = orig_u_na
	Unit.actor = orig_u_act
	World = orig_w
	HellpodComponent = orig_hpc
	ExplosionManager = orig_exm
	EntityAux.has_component = orig_ea_has
	EntityAux.state = orig_ea_st
	EntityAux.state_master = orig_ea_stm
	Boot.state_machine = orig_boot_sm
end

-- 19. 红色战备范围 + 绿色战备体型与范围同步随呼叫者缩放回归测试（含双向放大/缩小与敌军/机甲严格隔离）
do
	local orig_u_alive = Unit.alive
	local orig_u_tls = Unit.teleport_local_scale
	local orig_u_set = Unit.set_local_scale
	local orig_u_ls = Unit.local_scale
	local orig_u_na = Unit.num_actors
	local orig_u_act = Unit.actor
	local orig_w = World
	local orig_ea_has = EntityAux.has_component
	local orig_ea_st = EntityAux.state
	local orig_boot_sm = Boot and Boot.state_machine or nil
	local orig_ls = LoadoutSettings
	local orig_exm = ExplosionManager
	local orig_tc, orig_ltc, orig_tesla, orig_dist = TurretComponent, LauncherTurretComponent, TeslaComponent, DistractorComponent
	local orig_mdc, orig_mc, orig_asc, orig_nsc, orig_src = MinedropComponent, MineComponent, AirstrikeComponent, NapalmstrikeComponent, StrafingrunComponent
	local orig_arc, orig_tsc, orig_sae = ArtilleryComponent, TargetedStrikeComponent, SpawnAreaEffectComponent

	local giant_p = { name = "giant_p", _scale = { x = 2.5, y = 2.5, z = 2.5 } }
	local mini_p = { name = "mini_p", _scale = { x = 0.5, y = 0.5, z = 0.5 } }
	local enemy_u = { name = "enemy_u", _is_enemy = true }
	local mech_msl = setmetatable({ name = "mech_msl" }, { __tostring = function() return "[Unit #ID[91142e076e411856]]" end })
	local cyb_gren = setmetatable({ name = "cyb_gren" }, { __tostring = function() return "[Unit #ID[35ff576978ec6726]]" end })

	local last_expl = nil
	local last_alert_r = nil
	Unit.alive = function(u) return type(u) == "table" end
	Unit.local_scale = function(u, node) return u._scale or { x = 1, y = 1, z = 1 } end
	Unit.teleport_local_scale = function(u, node, v) u._scale = { x = v.x, y = v.y, z = v.z } end
	Unit.set_local_scale = function(u, node, v) u._scale = { x = v.x, y = v.y, z = v.z } end
	Unit.num_actors = function() return 0 end
	Unit.actor = function() return nil end
	World = { update_unit = function() end }
	EntityAux.has_component = function(u, c)
		if c == "character" then return u == giant_p or u == mini_p end
		if c == "enemy" then return u == enemy_u end
		return false
	end
	local fake_state = { is_server = true, players = {}, world_proxy = { get_world = function() return {} end } }
	Boot.state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return fake_state end }
	local shared_tesla_info = { range = 8, effect_offset = { x = 0, y = 0, z = 2 } }
	LoadoutSettings = {
		get_upgraded_settings = function(u)
			return {
				tesla_info = shared_tesla_info,
				distractor_info = { patrol_alert_radius = 45 },
			}
		end
	}

	ExplosionManager = { do_explosion = function(self, inst, pos, info, atk, ow, cf) last_expl = info end }
	TurretComponent = { update_masters = function() end, update_slaves = function() end }
	local spawned_lt_proj = nil
	LauncherTurretComponent = {
		update_masters = function() end,
		update_slaves = function() end,
		do_fire = function(self, u, st)
			if self.entity_spawner and self.entity_spawner.spawn_entity then
				self.entity_spawner:spawn_entity("equipment/equipment_impact_grenade_02")
			end
		end,
	}
	-- 模拟原版 TeslaComponent.reload_master 闭包捕获局部 tesla_info
	TeslaComponent = {
		reload_master = function(self, u, ctx)
			local ti = LoadoutSettings.get_upgraded_settings(u).tesla_info
			ctx.state.overlap_callback = function() return ti.range, ti.effect_offset and ti.effect_offset.z or 0 end
		end,
		update_masters = function() end,
		update_slaves = function() end,
	}
	-- 模拟原版 DistractorComponent.update_slaves 直接读取 LoadoutSettings 并调用 patrol_manager:alert
	DistractorComponent = {
		update_slaves = function(self, entities)
			for u, _ in pairs(entities) do
				local r = LoadoutSettings.get_upgraded_settings(u).distractor_info.patrol_alert_radius
				self.patrol_manager:alert({ x = 0, y = 0, z = 0 }, r, u)
			end
		end,
	}
	MinedropComponent = { update_masters = function() end, update_slaves = function() end }
	MineComponent = { update_slaves = function() end }
	AirstrikeComponent = { update_slaves = function() end }
	NapalmstrikeComponent = { update_masters = function() end, update_slaves = function() end }
	StrafingrunComponent = { update_slaves = function() end }
	ArtilleryComponent = { update_masters = function() end }
	TargetedStrikeComponent = {
		command_slave = function(self, u, ctx, cmd, data)
			if cmd == "spawn_strike" then
				ctx.state.strike_units = {}
				for i, it in ipairs(ctx.state.targeted_strike_info.units_to_spawn) do
					ctx.state.strike_units[i] = { offset = { x = 0, y = it.offset_max, z = 0 } }
				end
			end
		end,
		update_masters = function() end,
		update_slaves = function() end,
	}
	SpawnAreaEffectComponent = { update_slaves = function() end }

	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5")
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.scaled_units[giant_p] = 2.5
	CustomModifiersMod.scaled_units[mini_p] = 0.5

	-- 19a: TurretComponent 缩体型与索敌半径，绝不缩 weapon_info.range（防 0.5x 迷你炮台向下打地！）
	local g_turret = { name = "g_turret", _scale = { x = 1, y = 1, z = 1 } }
	local m_turret = { name = "m_turret", _scale = { x = 1, y = 1, z = 1 } }
	local gt_st = { owner_unit = giant_p, turret_info = { check_for_enemies_radius = 16 }, weapon_info = { range = 25 } }
	local mt_st = { owner_unit = mini_p, turret_info = { check_for_enemies_radius = 16 }, weapon_info = { range = 25 } }
	TurretComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [g_turret] = { state = gt_st }, [m_turret] = { state = mt_st } }, 0.016)
	assert(math.abs(g_turret._scale.x - 2.5) < 1e-3 and math.abs(gt_st.turret_info.check_for_enemies_radius - 40) < 1e-3 and math.abs(gt_st.weapon_info.range - 25) < 1e-3,
		"giant turret must scale body=2.5, radius=40, and keep weapon_info.range=25")
	assert(math.abs(m_turret._scale.x - 0.5) < 1e-3 and math.abs(mt_st.turret_info.check_for_enemies_radius - 8) < 1e-3 and math.abs(mt_st.weapon_info.range - 25) < 1e-3,
		"mini turret must scale body=0.5, radius=8, and keep weapon_info.range=25 (no floor shooting)")

	-- 19b: LauncherTurretComponent 缩体型、索敌、turret_info.target_min_distance 与 st.target_min_distance（防 2.5x 自爆 & 防 0.4x 迷你炮台 5.6m < 8m 永远不开火！）与仅放大的 st.range，且榴弹继承缩放
	local gl_turret = { name = "gl_turret", _scale = { x = 1, y = 1, z = 1 } }
	local gl_st = { owner_unit = giant_p, target_min_distance = 8, range = 20, turret_info = { check_for_enemies_radius = 14, target_min_distance = 8 }, weapon_info = { range = 20 } }
	LauncherTurretComponent.update_masters({}, { [gl_turret] = { state = gl_st } }, 0.016)
	LauncherTurretComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [gl_turret] = { state = gl_st } }, 0.016)
	assert(math.abs(gl_turret._scale.x - 2.5) < 1e-3 and math.abs(gl_st.turret_info.check_for_enemies_radius - 35) < 1e-3
		and math.abs(gl_st.turret_info.target_min_distance - 20) < 1e-3
		and math.abs(gl_st.target_min_distance - 20) < 1e-3 and math.abs(gl_st.range - 50) < 1e-3,
		"giant grenade turret must scale body=2.5, radius=35, turret_info.target_min_distance=20, target_min_distance=20, range=50")
	local mini_gl = { name = "mini_gl", _scale = { x = 1, y = 1, z = 1 } }
	local mini_gl_st = { owner_unit = mini_p, target_min_distance = 8, range = 20, turret_info = { check_for_enemies_radius = 14, target_min_distance = 8 }, weapon_info = { range = 20 } }
	LauncherTurretComponent.update_masters({}, { [mini_gl] = { state = mini_gl_st } }, 0.016)
	LauncherTurretComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [mini_gl] = { state = mini_gl_st } }, 0.016)
	assert(math.abs(mini_gl._scale.x - 0.5) < 1e-3 and math.abs(mini_gl_st.turret_info.check_for_enemies_radius - 7) < 1e-3
		and math.abs(mini_gl_st.turret_info.target_min_distance - 4) < 1e-3
		and math.abs(mini_gl_st.target_min_distance - 4) < 1e-3 and math.abs(mini_gl_st.range - 20) < 1e-3,
		"mini grenade turret must scale turret_info.target_min_distance=4 < radius=7 so it can target and fire")
	spawned_lt_proj = { name = "gl_proj" }
	LauncherTurretComponent.do_fire({ entity_spawner = { spawn_entity = function() return spawned_lt_proj end } }, gl_turret, gl_st)
	assert(CustomModifiersMod.proj_scale[spawned_lt_proj] and CustomModifiersMod.proj_scale[spawned_lt_proj].s == 2.5,
		"giant grenade turret projectile must inherit 2.5x scale")

	-- 19c: 特斯拉塔（重建 overlap_callback 闭包让 range=20 / effect_offset.z=5 真正生效，且不污染全局 shared_tesla_info）& 干扰信标（patrol_manager:alert 拦截）
	local tesla_u = { name = "tesla", _scale = { x = 1, y = 1, z = 1 } }
	local tesla_st = { owner_unit = giant_p, tesla_info = shared_tesla_info }
	local tesla_ctx = { state = tesla_st }
	TeslaComponent:reload_master(tesla_u, tesla_ctx)
	TeslaComponent:update_masters({ [tesla_u] = tesla_ctx }, 0.016)
	TeslaComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [tesla_u] = tesla_ctx }, 0.016)
	local cb_r, cb_oz = tesla_st.overlap_callback()
	assert(math.abs(tesla_u._scale.x - 2.5) < 1e-3 and math.abs(cb_r - 20) < 1e-3 and math.abs(cb_oz - 5) < 1e-3 and shared_tesla_info.range == 8,
		"giant tesla overlap_callback must read scaled range=20, effect_offset.z=5 without mutating shared settings")

	local dist_u = { name = "distractor", _scale = { x = 1, y = 1, z = 1 } }
	local dist_st = { owner_unit = giant_p }
	local fake_pm = { alert = function(_, pos, r, src) last_alert_r = r end }
	DistractorComponent.update_slaves({ world_proxy = fake_state.world_proxy, patrol_manager = fake_pm }, { [dist_u] = { state = dist_st } }, 0.016)
	assert(math.abs(dist_u._scale.x - 2.5) < 1e-3 and last_alert_r and math.abs(last_alert_r - 112.5) < 1e-3,
		"giant distractor patrol_manager:alert must receive scaled radius=112.5, got " .. tostring(last_alert_r))

	-- 19d: 地雷空投带（读 minedrop_info.num_mines 居中对称：起点从 -8 移到 -20）+ 单颗地雷体型放大 + 爆炸范围放大
	local md_u = { name = "minedrop" }
	local md_st = { owner_unit = giant_p, mine_offset_increase = { x = 1.6, y = 0, z = 0 }, mine_position = { x = -8, y = 0, z = 0 },
		minedrop_info = { num_mines = 10, mine_area_length = 16, mine_position_offset_min = 0.5, mine_position_offset_max = 4 } }
	MinedropComponent.update_masters({}, { [md_u] = { state = md_st } }, 0.016)
	MinedropComponent.update_masters({}, { [md_u] = { state = md_st } }, 0.016) -- 二次调用验证不累乘
	assert(math.abs(md_st.minedrop_info.mine_area_length - 40) < 1e-3 and math.abs(md_st.mine_offset_increase.x - 4.0) < 1e-3
		and math.abs(md_st.mine_position.x - (-20)) < 1e-3,
		"giant minedrop must center symmetrically at -20 (got " .. tostring(md_st.mine_position.x) .. ")")
	local mine_u = { name = "mine", _scale = { x = 1, y = 1, z = 1 }, _pos = { x = 10, y = 10, z = -0.10 } }
	local mini_mine_u = { name = "mini_mine", _scale = { x = 1, y = 1, z = 1 }, _pos = { x = 12, y = 10, z = -0.10 } }
	local orig_u_lp19, orig_u_tlp19 = Unit.local_position, Unit.teleport_local_position
	Unit.local_position = function(u) return u._pos or { x = 0, y = 0, z = 0 } end
	Unit.teleport_local_position = function(u, _, p) u._pos = { x = p.x, y = p.y, z = p.z } end
	local mini_mine_st = { is_stratagem = true, owner_unit = mini_p, position_set = true }
	MineComponent.update_slaves({ world_proxy = fake_state.world_proxy }, {
		[mine_u] = { state = { is_stratagem = true, owner_unit = giant_p, position_set = true } },
		[mini_mine_u] = { state = mini_mine_st },
	}, 0.016)
	-- 二次调用验证迷你地雷只抬升一次，不会每帧往上漂
	MineComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [mini_mine_u] = { state = mini_mine_st } }, 0.016)
	Unit.local_position, Unit.teleport_local_position = orig_u_lp19, orig_u_tlp19
	assert(math.abs(mine_u._scale.x - 2.5) < 1e-3 and math.abs(mine_u._pos.z - (-0.10)) < 1e-4,
		"giant stratagem mine body must scale 2.5x without Z lift")
	assert(math.abs(mini_mine_u._scale.x - 0.5) < 1e-3 and math.abs(mini_mine_u._pos.z - (-0.02)) < 1e-4,
		"mini stratagem mine (0.5x) must lift Z once by +0.08m above terrain surface (got z=" .. tostring(mini_mine_u._pos.z) .. ")")
	ExplosionManager.do_explosion({}, mine_u, { x = 0, y = 0, z = 0 }, { blast_radius = 5, center_radius = 2, center_power = 2500 }, mine_u, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 12.5) < 1e-3 and last_expl.center_power == 2500,
		"giant mine explosion radius expected 12.5m with unchanged power=2500")

	-- 19e: 红色战备（空袭平铺字段居中 / 燃烧炸弹 / 扫射机端点与宽度 / 炮击直径 / 轨道打击首帧 command_slave / 持续火海防二次累乘）
	local as_u = { name = "airstrike" }
	local as_st = { owner_unit = giant_p, num_bombs = 8, bomb_area_length = 16, bomb_position_offset_min = 0, bomb_position_offset_max = 2,
		bomb_offset_increase = { x = 2, y = 0, z = 0 }, bomb_position = { x = -8, y = 0, z = 0 } }
	AirstrikeComponent.update_slaves({}, { [as_u] = { state = as_st } }, 0.016)
	assert(math.abs(as_st.bomb_area_length - 40) < 1e-3 and math.abs(as_st.bomb_position_offset_max - 5) < 1e-3
		and math.abs(as_st.bomb_offset_increase.x - 5.0) < 1e-3 and math.abs(as_st.bomb_position.x - (-20)) < 1e-3,
		"giant airstrike flat fields & symmetric start expected -20")
	ExplosionManager.do_explosion({}, nil, { x = 0, y = 0, z = 0 }, { blast_radius = 4, center_radius = 2, center_power = 2200 }, as_u, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 10.0) < 1e-3 and last_expl.center_power == 2200,
		"giant airstrike bomb explosion radius expected 10m with power=2200")

	local nap_u = { name = "napalm" }
	local nap_st = { owner_unit = giant_p, bomb_offset_increase = { x = 2, y = 0, z = 0 }, bomb_position = { x = -6, y = 0, z = 0 },
		airstrike_info = { num_bombs = 6, bomb_area_length = 12, bomb_position_offset_min = -1, bomb_position_offset_max = 1 } }
	NapalmstrikeComponent.update_masters({}, { [nap_u] = { state = nap_st } }, 0.016)
	assert(math.abs(nap_st.airstrike_info.bomb_area_length - 30) < 1e-3 and math.abs(nap_st.bomb_position.x - (-15)) < 1e-3,
		"giant napalmstrike must scale length=30 and center at -15")

	local cas_u = { name = "strafing" }
	local cas_st = { owner_unit = giant_p, strafingrun_info = { weapon_separation = 2 },
		start_pos = { x = -4, y = 0, z = 10 }, end_pos = { x = 4, y = 0, z = 10 } }
	StrafingrunComponent.update_slaves({}, { [cas_u] = { state = cas_st } }, 0.016)
	assert(math.abs(cas_st.strafingrun_info.weapon_separation - 5) < 1e-3
		and math.abs(cas_st.start_pos.x - (-10)) < 1e-3 and math.abs(cas_st.end_pos.x - 10) < 1e-3 and cas_st.start_pos.z == 10,
		"giant strafingrun must scale width=5 and horizontal span [-10, 10] keeping z=10")

	local art_u = { name = "artillery" }
	local art_st = { owner_unit = giant_p, artillery_info = { diameter = 8 } }
	ArtilleryComponent.update_masters({}, { [art_u] = { state = art_st } }, 0.016)
	assert(math.abs(art_st.artillery_info.diameter - 20) < 1e-3, "giant artillery diameter expected 20m")

	local ts_u = { name = "targeted_strike" }
	local ts_st = { targeted_strike_info = { target_radius = 6, units_to_spawn = { { offset_min = 1, offset_max = 4 } } } }
	TargetedStrikeComponent.command_slave({}, ts_u, { state = ts_st }, "spawn_strike", { owner_unit = giant_p })
	TargetedStrikeComponent.update_slaves({}, { [ts_u] = { state = ts_st } }, 0.016)
	assert(ts_st.strike_units and ts_st.strike_units[1] and math.abs(ts_st.strike_units[1].offset.y - 10) < 1e-3,
		"giant targeted strike command_slave must scale first-frame offset=10 without double-scaling")

	local area_u = { name = "napalm_area", _scale = { x = 1, y = 1, z = 1 } }
	local area_st = { owner_unit = giant_p, explosive_info = { blast_radius = 4, center_radius = 2 }, field_info = { radius = 4 } }
	SpawnAreaEffectComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [area_u] = { state = area_st } }, 0.016)
	assert(math.abs(area_u._scale.x - 2.5) < 1e-3 and math.abs(area_st.explosive_info.blast_radius - 10) < 1e-3 and area_st.explosive_info._hb_area_scaled == true,
		"giant SpawnAreaEffect must scale visual & radius 2.5x and set _hb_area_scaled")
	ExplosionManager.do_explosion({}, area_u, { x = 0, y = 0, z = 0 }, area_st.explosive_info, area_u, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 10) < 1e-3,
		"SpawnAreaEffect explosion must NOT double-scale to 25m, got " .. tostring(last_expl and last_expl.blast_radius))

	-- 19f: 敌军手榴弹与 1.0x 原版机甲导弹即使传入 owner_unit=giant_p 也绝不继承巨人范围
	ExplosionManager.do_explosion({}, cyb_gren, { x = 0, y = 0, z = 0 }, { blast_radius = 4, center_radius = 2 }, cyb_gren, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 4) < 1e-3, "enemy grenade must NEVER scale even with player owner_unit")
	ExplosionManager.do_explosion({}, mech_msl, { x = 0, y = 0, z = 0 }, { blast_radius = 4, center_radius = 2 }, mech_msl, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 4) < 1e-3, "1.0x mech missile must NEVER scale even with player owner_unit")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit.alive = orig_u_alive
	Unit.teleport_local_scale = orig_u_tls
	Unit.set_local_scale = orig_u_set
	Unit.local_scale = orig_u_ls
	Unit.num_actors = orig_u_na
	Unit.actor = orig_u_act
	World = orig_w
	EntityAux.has_component = orig_ea_has
	EntityAux.state = orig_ea_st
	Boot.state_machine = orig_boot_sm
	LoadoutSettings = orig_ls
	ExplosionManager = orig_exm
	TurretComponent, LauncherTurretComponent, TeslaComponent, DistractorComponent = orig_tc, orig_ltc, orig_tesla, orig_dist
	MinedropComponent, MineComponent, AirstrikeComponent, NapalmstrikeComponent, StrafingrunComponent = orig_mdc, orig_mc, orig_asc, orig_nsc, orig_src
	ArtilleryComponent, TargetedStrikeComponent, SpawnAreaEffectComponent = orig_arc, orig_tsc, orig_sae
end

-- 20. 阶段 2 回归测试：载具同步缩放（含四轮/轮速/碾压/联动炮塔枪口高度与防上飘/机甲导弹安全高度与隔离/AT-47/补给箱装备）+ 载具死亡 2 帧防崩 + 混编局宽容上车
do
	local orig_u = Unit
	local orig_w = World
	local orig_ea = EntityAux
	local orig_boot_sm = Boot and Boot.state_machine or nil
	local orig_ls = LoadoutSettings
	local orig_exm = ExplosionManager
	local orig_sc = StratagemComponent
	local orig_vc = VehicleComponent
	local orig_esm = EntityStateMachine
	local orig_apc_dead = ApcStateDead
	local orig_eic = ExosuitInventoryComponent
	local orig_ic = InteractorComponent
	local orig_css_seat = CharacterStateSeated
	local orig_fc = FirearmComponent
	local orig_wu = WeaponUtility
	local orig_hpc = HellpodComponent
	local orig_wpk = WeaponPickupComponent
	local orig_cust, orig_tsc, orig_arc, orig_suc, orig_hc = CustomizationComponent, TargetedStrikeComponent, ArtilleryComponent, SpawnUnitComponent, HealthComponent
	local orig_pw, orig_act, orig_lsm = PhysicsWorld, Actor, LuaSettingsManager

	local giant_p = { name = "giant_p", _scale = { x = 2.5, y = 2.5, z = 2.5 }, _pos = { x = 13.0, y = 10.0, z = 0 }, comps = { character = {} } }
	local mini_p = { name = "mini_p", _scale = { x = 0.5, y = 0.5, z = 0.5 }, _pos = { x = 20.0, y = 10.0, z = 0 }, comps = { character = {} } }
	local unlinked_list = {}
	local last_expl = nil
	local last_anim_vars = {}
	local last_grs_z = nil
	local spawned_mis_pos = nil

	local v3_make = function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
	Unit = {
		alive = function(u) return type(u) == "table" and not u.dead end,
		local_scale = function(u, node) return (node == 0 and u._scale) or (u._child_scales and u._child_scales[node]) or v3_make(1, 1, 1) end,
		teleport_local_scale = function(u, node, v) u._scale = v3_make(v.x, v.y, v.z) end,
		set_local_scale = function(u, node, v)
			if node == 0 then u._scale = v3_make(v.x, v.y, v.z)
			else u._child_scales = u._child_scales or {}; u._child_scales[node] = v3_make(v.x, v.y, v.z) end
		end,
		world_position = function(u, node) return u._pos or v3_make(0, 0, 0) end,
		num_actors = function() return 0 end,
		actor = function(u, name) return u._actors and u._actors[name] or nil end,
		num_scene_graph_items = function(u) return 3 end,
		scene_graph_parent = function(_, i) return i > 0 and 0 or -1 end,
		animation_set_variable = function(u, var, val) last_anim_vars[u] = val end,
		animation_event = function(u, ev) u._last_ev = ev end,
		has_animation_event = function() return true end,
		has_animation_state_machine = function() return true end,
		flow_event = function() end,
	}
	local destroyed_units = {}
	World = {
		update_unit = function() end,
		unlink_unit = function(_, u) unlinked_list[u] = true end,
		destroy_unit = function(_, u) destroyed_units[u] = true; if type(u) == "table" then u.dead = true end end,
		spawn_unit = function(_, path, pos) return { name = path, _scale = v3_make(1, 1, 1), _pos = pos or v3_make(0, 0, 0) } end,
	}
	PhysicsWorld = {
		make_raycast = function(pw, cb, ...)
			-- 模拟 Stingray C++ PhysicsWorld.make_raycast：按 lua_gettop 解析第 3+ 个参数，
			-- 若包装函数补出尾随 nil 会在 C++ lua_tolstring 处空指针硬闪退！
			local n = select("#", ...)
			for i = 1, n do
				assert(type(select(i, ...)) == "string",
					"PhysicsWorld.make_raycast arg #" .. tostring(i + 2) .. " must be non-nil string")
			end
			return { cb = cb, argc = 2 + n }
		end,
	}
	Actor = {
		position = function(act) return act._pos end,
	}
	LuaSettingsManager = {
		get_settings_by_unit = function(_, u) return u._settings or {} end,
	}
	CustomizationComponent = {
		update_unit = function(self, st, u)
			if st.cape ~= 0 and st.cape ~= st.last_cape then
				st.last_cape = st.cape
				st.cape_unit = World.spawn_unit(fake_state.world_proxy:get_world(), "cape_mesh")
			end
			if st.visible ~= st.last_visible then
				st.last_visible = st.visible
				if st.cape_unit then st.cape_unit._vis = st.visible end
			end
		end,
	}
	TargetedStrikeComponent = {
		setup_slave = function(self, u, ctx)
			local st = ctx.state
			st.strike_units = st.strike_units or {}
			st.bomb_ray = PhysicsWorld.make_raycast({}, function(hit, hit_pos, dist, norm, act, idx)
				if hit and act then
					st.strike_units[idx].unit = World.spawn_unit(self.world_proxy:get_world(), "gameobjects/gameobject_missilestrike", hit_pos)
				end
			end)
		end,
		command_slave = function() end,
		update_masters = function() end,
		update_slaves = function() end,
	}
	ArtilleryComponent = {
		setup_slave = function(self, u, ctx)
			local st = ctx.state
			st.bomb_ray = PhysicsWorld.make_raycast({}, function(hit, hit_pos, dist, norm, act)
				if hit and act then
					st._last_shell = World.spawn_unit(self.world_proxy:get_world(), "gameobjects/gameobject_artillery_strike", hit_pos)
				end
			end, "closest", "collision_filter", "default")
		end,
		update_masters = function() end,
	}
	SpawnUnitComponent = {
		update_masters = function(self, entities)
			for u, ctx in pairs(entities) do
				ctx.state._spawned = self.entity_spawner:spawn_entity("gameobjects/gameobject_airsupport_missile", v3_make(0, 0, 5), nil, nil, { owner_unit = ctx.state.owner_unit })
			end
		end,
	}
	HealthComponent = {
		update_slaves = function(self, entities)
			for u, ctx in pairs(entities) do
				local hst = ctx.state
				if hst.hitpoints <= hst.constitution and not hst.is_dead then
					hst.is_dead = true
					u._scale_at_on_dead = u._scale and u._scale.x or 1.0
				end
			end
		end,
	}
	EntityAux = {
		has_component = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] ~= nil end,
		state = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil end,
		state_master = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil end,
		owner = function() return "peer_host" end,
		owned = function() return true end,
	}
	local fake_state = { is_server = true, players = {}, world_proxy = { get_world = function() return {} end } }
	Boot.state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return fake_state end }
	LoadoutSettings = {
		get_upgraded_stratagem = function(sid)
			if sid == 101 then return { spawn_hellpod = false, unit = "gameobjects/gameobject_infantryvehicle" } end
			return nil
		end,
	}
	ExplosionManager = { do_explosion = function(self, inst, pos, info, atk, ow, cf) last_expl = info end }
	StratagemComponent = { spawn_stratagem_hellpod = function() end, rpc_activate_stratagem = function() end }
	VehicleComponent = {
		update_masters = function() end,
		update_slaves = function(self, entities, dt)
			for veh, ctx in pairs(entities) do
				if type(ctx.state.wheel_animation_value) == "number" then
					ctx.state.wheel_animation_value = ctx.state.wheel_animation_value + 0.5
				end
			end
		end,
		rpc_animation_event = function() end,
	}
	EntityStateMachine = { animation_event = function(u, ev) u._esm_ev = ev end }
	ApcStateDead = { on_enter = function(u, ctx) u._dead_entered = true end }
	ExosuitInventoryComponent = {
		command_master = function(self, u, ctx, cmd)
			if cmd == "launch_grenade" then
				local p = u._mis_spawn_pos or v3_make(0, 0, 0.4)
				return self.entity_spawner:spawn_entity("gameobjects/gameobject_homing_missile_mech", p, nil, nil, { owner_unit = giant_p })
			end
		end,
	}
	InteractorComponent = {
		overlap_callback = function(self, user_data, actors)
			local st = user_data[2].state
			-- 模拟原版物理胶囊未碰到缩放载具时把 interactable_* 清空为 nil
			st.interactable_unit = nil
			st.interactable_actor = nil
			st.interactable_component = nil
		end,
	}
	CharacterStateSeated = { update = function() end }
	FirearmComponent = { update_masters = function() end, update_slaves = function() end }
	WeaponUtility = {
		shoot_beam_callback = function() return function() end end,
		shoot_arc_callback = function() return function() end end,
		get_random_spread = function(rso) last_grs_z = rso and rso.z or nil; return v3_make(1, 0, 0) end,
	}
	HellpodComponent = { update_masters = function() end, update_slaves = function() end }
	WeaponPickupComponent = { update_slaves = function() end }

	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5")
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.scaled_units[giant_p] = 2.5
	CustomModifiersMod.scaled_units[mini_p] = 0.5

	-- 20a: 2.5x 巨人呼叫 APC -> 载具锁死 2.5x，四轮/碾压偏移/轮速周长同步缩放；0.5x 迷你队友驾驶不变形
	StratagemComponent.rpc_activate_stratagem({}, "peer_host", v3_make(10, 10, 0), 101, 0, giant_p)
	local apc_act = { id = "seat1" }
	local apc_turret = { name = "apc_turret", _pos = v3_make(10, 10, 4.5), comps = { stationary_weapon = {} } }
	local apc_veh = {
		name = "apc_25x", _scale = v3_make(1, 1, 1), _pos = v3_make(10.5, 10.0, 0),
		_actors = { c_seat_1 = apc_act },
		comps = {
			vehicle = {},
			health = { is_dead = false },
			seat = { enabled = true, seat_info = { { actor = "c_seat_1" } }, seated_units = {}, seat_weapon_units = { apc_turret } },
		},
	}
	apc_turret.comps.stationary_weapon.attached_to_unit = apc_veh
	local apc_st = {
		spawn_timer = 1.0,
		health_state = apc_veh.comps.health,
		vehicle_info = { vehicle_type = "apc", explosion_offset = 2.0 },
		wheel_offsets = { { x = -1, y = 2, z = 0 }, { x = 1, y = 2, z = 0 }, { x = -1, y = -2, z = 0 }, { x = 1, y = -2, z = 0 } },
		wheel_animation_value = 0.0,
		wheel_animation_variable = 1,
	}
	VehicleComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [apc_veh] = { state = apc_st } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[apc_veh] == 2.5 and math.abs(apc_veh._scale.x - 2.5) < 1e-3,
		"APC called by 2.5x giant must lock scale 2.5x")
	assert(math.abs(apc_st.wheel_offsets[1].y - 5.0) < 1e-3 and math.abs(apc_st.vehicle_info.explosion_offset - 5.0) < 1e-3,
		"2.5x APC wheel_offsets & roadkill explosion_offset must scale 2.5x")
	assert(math.abs(apc_st.wheel_animation_value - 0.2) < 1e-3,
		"2.5x APC wheel_animation_value increment must divide by 2.5 (0.5/2.5=0.2, got " .. tostring(apc_st.wheel_animation_value) .. ")")

	-- 20b: 1.0x 原版载具与炮塔绝不吃巨人驾驶员体型；2.5x 巨型载具炮塔按 2.5x 缩放爆炸 + 车顶高度反补 + get_random_spread 负 Z 防上飘
	local vanilla_veh = { name = "apc_1x", _scale = v3_make(1, 1, 1), _pos = v3_make(50, 50, 0), comps = { vehicle = {}, health = { is_dead = false } } }
	local vanilla_turret = { name = "t_1x", comps = { stationary_weapon = { attached_to_unit = vanilla_veh } } }
	CustomModifiersMod.scaled_vehicles[vanilla_veh] = false
	ExplosionManager.do_explosion({}, vanilla_veh, v3_make(50, 50, 0), { blast_radius = 4, center_radius = 2 }, vanilla_veh, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 4.0) < 1e-3, "1.0x vehicle roadkill must NEVER inherit giant driver scale")
	ExplosionManager.do_explosion({}, vanilla_turret, v3_make(50, 50, 0), { blast_radius = 4, center_radius = 2 }, vanilla_turret, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 4.0) < 1e-3, "1.0x vehicle turret must NEVER inherit giant driver scale")
	ExplosionManager.do_explosion({}, apc_turret, v3_make(10, 10, 0), { blast_radius = 4, center_radius = 2 }, apc_turret, mini_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 10.0) < 1e-3, "2.5x vehicle turret must use 2.5x even with 0.5x mini gunner")

	local turret_fa_st = { ray_source_offset = { x = 0, y = 1.0, z = 0.2 } }
	FirearmComponent.update_slaves({}, { [apc_turret] = { state = turret_fa_st } }, 0.016)
	-- rel_z = 4.5, dz = 4.5 * (1 - 1/2.5) = 2.7 -> oz = 0.2 - 2.7 = -2.5（回到 1.8+0.2=2.0m 原版射击高度）
	assert(math.abs(turret_fa_st.ray_source_offset.y - 2.5) < 1e-3 and math.abs(turret_fa_st.ray_source_offset.z - (-2.5)) < 1e-3,
		"2.5x linked turret ray_source_offset must scale XY and compensate Z to -2.5 (got " .. tostring(turret_fa_st.ray_source_offset.z) .. ")")
	WeaponUtility.get_random_spread(turret_fa_st.ray_source_offset)
	assert(last_grs_z and math.abs(last_grs_z - 0.2) < 1e-3, "WeaponUtility.get_random_spread must clamp negative rso.z to 0.2 to prevent shooting upward")

	-- 20c: EXO-44 机甲导弹：0.5x 迷你机甲抬升出生高度到 >=1.1m 并继承 0.5x；1.0x 机甲导弹标 non_player=true 保持 1.0x
	local mini_mech = { name = "mini_mech", _pos = v3_make(0, 0, 0), _mis_spawn_pos = v3_make(0, 0, 0.4), comps = { vehicle = {}, health = { is_dead = false } } }
	CustomModifiersMod.scaled_vehicles[mini_mech] = 0.5
	local m_mis = setmetatable({ name = "m_mis" }, { __tostring = function() return "[Unit #ID[91142e076e411856]]" end })
	ExosuitInventoryComponent.command_master({
		entity_spawner = { spawn_entity = function(_, _, pos) spawned_mis_pos = pos; return m_mis end }
	}, mini_mech, {}, "launch_grenade")
	assert(spawned_mis_pos and spawned_mis_pos.z >= 1.1 and CustomModifiersMod.proj_scale[m_mis] and CustomModifiersMod.proj_scale[m_mis].s == 0.5,
		"0.5x mini mech missile must clamp z>=1.1 and inherit 0.5x scale")
	ExplosionManager.do_explosion({}, m_mis, v3_make(0, 0, 0), { blast_radius = 4, center_radius = 2 }, m_mis, giant_p, nil)
	assert(last_expl and math.abs(last_expl.blast_radius - 2.0) < 1e-3, "0.5x mini mech missile explosion must scale to 2.0m")

	local v_mis = setmetatable({ name = "v_mis" }, { __tostring = function() return "[Unit #ID[91142e076e411856]]" end })
	ExosuitInventoryComponent.command_master({
		entity_spawner = { spawn_entity = function() return v_mis end }
	}, vanilla_veh, {}, "launch_grenade")
	assert(CustomModifiersMod.proj_scale[v_mis] and CustomModifiersMod.proj_scale[v_mis].non_player == true,
		"1.0x vanilla mech missile must be marked non_player=true")

	-- 20d: 缩放载具宽容交互（挂在 InteractorComponent.overlap_callback，原版清零后立即补齐 seat，彻底恢复 [E] 提示与上车）+ 受阻下车安全半径补偿
	local int_st = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_st } }, {})
	assert(int_st.interactable_unit == apc_veh and int_st.interactable_actor == apc_act and int_st.interactable_component == "seat",
		"overlap_callback near 2.5x APC door must populate seat interaction and survive async callback")

	local seated_ctx = { state = { exit_seat_blocked = true, current_seat_unit = apc_veh, exit_seat_blocked_radius = 2 } }
	CharacterStateSeated.update(giant_p, seated_ctx, 0.016, nil)
	assert(seated_ctx.state.exit_seat_blocked_radius >= 3.75 - 1e-3,
		"blocked exit from 2.5x APC must raise initial radius >= 3.75")

	-- 20g: 活机甲落地待机动画 "deactivate"（is_dead==false）绝不可触发载具死亡缩回 1.0x！
	local live_mech = { name = "live_mech_25x", _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false } } }
	CustomModifiersMod._register_scaled_vehicle(live_mech, 2.5, fake_state.world_proxy:get_world())
	EntityStateMachine.animation_event(live_mech, "deactivate")
	assert(CustomModifiersMod.scaled_vehicles[live_mech] == 2.5 and math.abs(live_mech._scale.x - 2.5) < 1e-3 and live_mech._esm_ev == "deactivate",
		"alive mech landing 'deactivate' MUST keep 2.5x scale and pass animation event through")
	-- 而当机甲真的死了（is_dead==true）触发 "deactivate" 或 "death" 时，必须复位 1.0x
	live_mech.comps.health.is_dead = true
	EntityStateMachine.animation_event(live_mech, "deactivate")
	assert(math.abs(live_mech._scale.x - 1.0) < 1e-3 and CustomModifiersMod.scaled_vehicles[live_mech] == false,
		"dead mech 'deactivate' must reset scale to 1.0x")

	-- 20h: 倒地击飞延迟死亡防卡死回归（235527 实锤）：提前缩回 1.0x 且 settle 过期后，真正 ragdoll_die 仍必须强制走 2 帧延迟守卫！
	local kd_p = { name = "kd_giant", _scale = v3_make(2.5, 2.5, 2.5), comps = { character = {} } }
	CustomModifiersMod.scaled_units[kd_p] = 2.5
	CustomModifiersMod._ever_scaled_ragdoll_guard[kd_p] = true
	-- 模拟击飞期间被 update_slaves 兜底提前缩回 1.0x，且 4 帧 settle 走完清空
	local nd_pre = CustomModifiersMod._reset_scale_for_ragdoll(kd_p, fake_state.world_proxy, false)
	assert(nd_pre == true and math.abs(kd_p._scale.x - 1.0) < 1e-3, "pre-death knockdown reset must return to 1.0x")
	CustomModifiersMod._flush_pending_ragdolls()
	CustomModifiersMod._flush_pending_ragdolls()
	CustomModifiersMod._flush_pending_ragdolls()
	CustomModifiersMod._flush_pending_ragdolls()
	assert(CustomModifiersMod.ragdoll_settle[kd_p] == nil, "settle window expired while still in knockdown")
	-- 0.45 秒后真正触发 ragdoll_die（is_ragdoll_trigger=true），必须仍命中 _ever_scaled_ragdoll_guard 返回 true！
	local nd_real = CustomModifiersMod._reset_scale_for_ragdoll(kd_p, fake_state.world_proxy, true)
	assert(nd_real == true, "delayed ragdoll_die after knockdown pre-reset MUST still defer 2 frames via _ever_scaled_ragdoll_guard")

	-- 20e: 载具内阵亡防崩核心验证（乘员 local_scale=1.0 但坐在 2.5x APC 里 -> 强制 unlink + 复位 1.0x + 返回 2 帧延迟）
	local seated_p = { name = "seated_p", _scale = v3_make(1, 1, 1), comps = { character = { current_seat_unit = apc_veh } } }
	apc_veh.comps.seat.seated_units[1] = seated_p
	local nd_p = CustomModifiersMod._reset_scale_for_ragdoll(seated_p, fake_state.world_proxy)
	assert(nd_p == true and unlinked_list[seated_p] == true,
		"seated player dying inside 2.5x APC must force World.unlink_unit and defer ragdoll 2 frames")

	-- 载具本身进入死亡状态 -> 先 unlink 乘员与炮塔，载具复位 1.0x
	unlinked_list = {}
	ApcStateDead.on_enter(apc_veh, {}, nil, nil, { world_proxy = fake_state.world_proxy })
	assert(math.abs(apc_veh._scale.x - 1.0) < 1e-3 and unlinked_list[apc_turret] == true and apc_veh._dead_entered == true,
		"ApcStateDead.on_enter must unlink turret and reset 2.5x APC to 1.0x before wreckage")

	-- 20f: AT-47 空投舱移交载具缩放 + 补给箱掉落 WeaponPickup 仅缩子节点不碰根节点 0 + 客户端首帧 drop_state==0 不毒化
	local at47_u = { name = "at47", _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false } } }
	local at47_pod = { name = "at47_pod", _scale = v3_make(1, 1, 1) }
	local at47_hs = { drop_state = 0, owner_unit = nil, stratagem_unit_goid = 77 }
	HellpodComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [at47_pod] = { state = at47_hs } }, 0.016)
	assert(CustomModifiersMod.scaled_hellpods[at47_pod] == nil, "client frame-1 drop_state==0 must NOT poison pod as false")
	at47_hs.drop_state = 1
	at47_hs.owner_unit = giant_p
	at47_hs.stratagem_unit = at47_u
	HellpodComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [at47_pod] = { state = at47_hs } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[at47_u] == 2.5 and math.abs(at47_u._scale.x - 2.5) < 1e-3,
		"AT-47 dropped from giant hellpod must register & scale as 2.5x vehicle")

	local crate_u = { name = "crate", _scale = v3_make(1, 1, 1), _pos = v3_make(30, 30, 0), comps = { supply_crate = { content_units = {} } } }
	local wpk_u = { name = "wpk", _scale = v3_make(1, 1, 1), _pos = v3_make(30.3, 30.2, 0), comps = { weapon_pickup = {} } }
	crate_u.comps.supply_crate.content_units[1] = wpk_u
	CustomModifiersMod._scale_stratagem_unit(crate_u, 2.5, fake_state.world_proxy:get_world())
	WeaponPickupComponent.update_slaves({}, { [wpk_u] = { state = { enabled = true } } }, 0.016)
	assert(math.abs(wpk_u._scale.x - 1.0) < 1e-3 and wpk_u._child_scales and math.abs(wpk_u._child_scales[1].x - 2.5) < 1e-3,
		"SupplyCrate weapon_pickup must scale child visual nodes to 2.5x while keeping root node 0 at 1.0x")

	-- 20i: 体形变化时永久销毁披风（坐上 AT-47/摩托切 visible=true 且本体缩放回 1.0x 后绝不复出！）
	local cape_mesh = { name = "cape_mesh", _vis = true }
	local cape_p = {
		name = "cape_giant",
		_scale = v3_make(2.5, 2.5, 2.5),
		comps = {
			character = { current_seat_unit = nil },
			customization = { cape = 3, last_cape = 3, cape_unit = cape_mesh, visible = true, last_visible = true },
		},
	}
	CustomModifiersMod.scaled_units[cape_p] = 2.5
	CustomizationComponent.update_unit({ world_proxy = fake_state.world_proxy }, cape_p.comps.customization, cape_p)
	assert(destroyed_units[cape_mesh] == true and cape_p.comps.customization.cape_unit == nil and CustomModifiersMod._cape_removed[cape_p] == true,
		"scaled player must permanently destroy cape_unit via World.destroy_unit")
	-- 模拟坐上 AT-47：玩家 scaled_units 归 nil，CustomizationComponent 收到 visible 切换或 cape 变动，仍不得重新生成披风！
	CustomModifiersMod.scaled_units[cape_p] = nil
	cape_p.comps.customization.visible = false
	CustomizationComponent.update_unit({ world_proxy = fake_state.world_proxy }, cape_p.comps.customization, cape_p)
	cape_p.comps.customization.visible = true
	cape_p.comps.customization.cape = 4
	CustomizationComponent.update_unit({ world_proxy = fake_state.world_proxy }, cape_p.comps.customization, cape_p)
	assert(cape_p.comps.customization.cape_unit == nil,
		"once scaled, entering AT-47/bike or changing visibility/cape must NEVER respawn cape_unit")

	-- 20j: 核弹（TargetedStrike）+ 迫击炮（Artillery）+ CAS 导弹（SpawnUnit）弹头模型安全缩放（绝不在 PhysX 射线回调内改缩放！）
	local nuke_ent = { name = "nuke_ent" }
	local nuke_ctx = { state = { owner_unit = giant_p, strike_units = { { delay = 0 } } } }
	TargetedStrikeComponent.setup_slave({ world_proxy = fake_state.world_proxy }, nuke_ent, nuke_ctx)
	nuke_ctx.state.bomb_ray.cb(true, v3_make(20, 20, 0), 10, v3_make(0, 0, 1), {}, 1)
	local nuke_warhead = nuke_ctx.state.strike_units[1].unit
	-- 射线回调内严禁直接修改缩放（防 PhysX 写锁闪退 CTD），交由下一帧正常主循环 update_slaves 安全 set_local_scale
	assert(nuke_warhead and math.abs(nuke_warhead._scale.x - 1.0) < 1e-3,
		"Shredder nuke warhead must NOT call scale inside PhysX raycast callback")
	TargetedStrikeComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [nuke_ent] = nuke_ctx }, 0.016)
	assert(math.abs(nuke_warhead._scale.x - 2.5) < 1e-3 and CustomModifiersMod.scaled_stratagems[nuke_warhead] == 2.5,
		"Shredder nuke warhead must scale to 2.5x safely in update_slaves main loop")

	local art_ent = { name = "art_ent" }
	local art_ctx = { state = { owner_unit = giant_p } }
	ArtilleryComponent.setup_slave({ world_proxy = fake_state.world_proxy }, art_ent, art_ctx)
	assert(art_ctx.state.bomb_ray and art_ctx.state.bomb_ray.argc == 5,
		"ArtilleryComponent.setup_slave must preserve exact 5-arg call to PhysicsWorld.make_raycast without trailing nil")
	art_ctx.state.bomb_ray.cb(true, v3_make(25, 25, 0), 10, v3_make(0, 0, 1), {})
	local art_shell = art_ctx.state._last_shell
	assert(art_shell and math.abs(art_shell._scale.x - 1.0) < 1e-3,
		"Artillery barrage shell must NOT call scale inside PhysX raycast callback (queued instead)")
	CustomModifiersMod.tick(0.016)
	assert(math.abs(art_shell._scale.x - 2.5) < 1e-3,
		"Artillery barrage shell must scale to 2.5x safely on next main tick")

	local cas_ent = { name = "cas_ent" }
	local cas_ctx = { state = { owner_unit = giant_p } }
	local cas_sp = { spawn_entity = function(_, p) return { name = p, _scale = v3_make(1, 1, 1) } end }
	SpawnUnitComponent.update_masters({ entity_spawner = cas_sp }, { [cas_ent] = cas_ctx }, 0.016)
	local cas_mis = cas_ctx.state._spawned
	assert(cas_mis and type(CustomModifiersMod.proj_scale[cas_mis]) == "table" and math.abs(CustomModifiersMod.proj_scale[cas_mis].s - 2.5) < 1e-3,
		"CAS SpawnUnit missile must inherit 2.5x scale in proj_scale")

	-- 20k: 核弹同时秒杀空机甲 + 炮台 + 巨人潜兵 -> HealthComponent.update_slaves 必须在 on_dead 发出前全部压回 1.0x，且核弹超大爆炸 force 限幅到 60
	local empty_mech = { name = "empty_mech", _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false, hitpoints = 1000, constitution = 0 } } }
	CustomModifiersMod._register_scaled_vehicle(empty_mech, 2.5, fake_state.world_proxy:get_world())
	local giant_turret = { name = "giant_turret", _scale = v3_make(1, 1, 1), comps = { turret = {}, health = { is_dead = false, hitpoints = 500, constitution = 0 } } }
	CustomModifiersMod._scale_stratagem_unit(giant_turret, 2.5, fake_state.world_proxy:get_world())
	assert(math.abs(empty_mech._scale.x - 2.5) < 1e-3 and math.abs(giant_turret._scale.x - 2.5) < 1e-3,
		"empty_mech and giant_turret must start at 2.5x before nuke")
	empty_mech.comps.health.hitpoints = -3000
	giant_turret.comps.health.hitpoints = -3600
	HealthComponent.update_slaves({ world_proxy = fake_state.world_proxy }, {
		[empty_mech] = { state = empty_mech.comps.health },
		[giant_turret] = { state = giant_turret.comps.health },
	}, 0.016)
	assert(math.abs(empty_mech._scale_at_on_dead - 1.0) < 1e-3 and math.abs(giant_turret._scale_at_on_dead - 1.0) < 1e-3,
		"HealthComponent.update_slaves MUST reset 2.5x empty mech and turret to 1.0x BEFORE on_dead fires")

	-- 20m: 骑摩托掉悬崖回归（003511 实锤）：HealthComponent 先将摩托缩回 1.0x 并置 scaled_vehicles=false 后，
	--      同一帧 BikeStateDead 调 EntityStateMachine.animation_event("death") 仍必须走 2 帧延迟，绝不可被短路当帧放出！
	local cliff_bike = { name = "cliff_bike", _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false, hitpoints = 500, constitution = 0 } } }
	CustomModifiersMod._register_scaled_vehicle(cliff_bike, 2.5, fake_state.world_proxy:get_world())
	assert(CustomModifiersMod._ever_scaled_ragdoll_guard[cliff_bike] == true, "scaled vehicle must register _ever_scaled_ragdoll_guard")
	cliff_bike.comps.health.hitpoints = -301
	HealthComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [cliff_bike] = { state = cliff_bike.comps.health } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[cliff_bike] == false and math.abs(cliff_bike._scale.x - 1.0) < 1e-3,
		"HealthComponent pre-reset sets scaled_vehicles=false and scale=1.0x")
	cliff_bike._esm_ev = nil
	EntityStateMachine.animation_event(cliff_bike, "death")
	assert(cliff_bike._esm_ev == nil and CustomModifiersMod.pending_ragdolls[cliff_bike] ~= nil,
		"EntityStateMachine.animation_event('death') after HealthComponent pre-reset MUST still defer 2 frames via _ever_scaled_ragdoll_guard")

	last_expl = nil
	ExplosionManager.do_explosion({}, nuke_warhead, v3_make(20, 20, 0), { blast_radius = 25, center_radius = 12, force = 300 }, nuke_warhead, giant_p)
	assert(last_expl and last_expl.blast_radius == 48 and last_expl.force == 60,
		"2.5x nuke explosion must keep 48m blast_radius while capping dynamic physics force to 60")

	-- 20l: 全载具多座位上车（2.5x 长车身 4座 APC 左侧门 + 0.5x 迷你摩托）与受阻下车半径自适应（unit_radius*vsc+0.6）
	local apc4_drv = { id = "drv", _pos = v3_make(50, 56, 0) }
	local apc4_p1 = { id = "p1", _pos = v3_make(44, 50, 0) }
	local apc4 = {
		name = "apc4_25x",
		_pos = v3_make(50, 50, 0),
		_scale = v3_make(1, 1, 1),
		_settings = { unit_radius = 2.5 },
		_actors = { c_interact_driver = apc4_drv, c_interact_passenger_1 = apc4_p1 },
		comps = {
			vehicle = {},
			health = { is_dead = false },
			seat = {
				enabled = true,
				seated_units = {},
				seat_info = { { actor = "c_interact_driver" }, { actor = "c_interact_passenger_1" } },
			},
		},
	}
	CustomModifiersMod._register_scaled_vehicle(apc4, 2.5, fake_state.world_proxy:get_world())
	-- 玩家站在离 2.5x APC 中心 7.5m（大于旧 6.0m 上限），但离左门 actor 仅 1.5m -> 必须精确选中左门 c_interact_passenger_1！
	giant_p._pos = v3_make(42.5, 50, 0)
	local int_apc4 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_apc4 } }, {})
	assert(int_apc4.interactable_unit == apc4 and int_apc4.interactable_actor == apc4_p1 and int_apc4.interactable_component == "seat",
		"2.5x long APC side door 7.5m from center must still select nearest empty seat actor")

	-- 0.5x 迷你摩托车：普通 1.0x 玩家或 0.5x 小人靠近也能选中最近空座（绝不可被 eff_sc<=1.15 过滤掉！）
	local norm_p = { name = "norm_p", _pos = v3_make(81.5, 80, 0), _scale = v3_make(1, 1, 1), comps = { character = {} } }
	local bike_drv = { id = "bdrv", _pos = v3_make(80, 80, 0) }
	local bike_pas = { id = "bpas", _pos = v3_make(81, 80, 0) }
	local mini_bike = {
		name = "mini_bike_05x",
		_pos = v3_make(80, 80, 0),
		_scale = v3_make(1, 1, 1),
		_settings = { unit_radius = 2.5 },
		_actors = { c_interact_driver = bike_drv, c_interact_passenger = bike_pas },
		comps = {
			vehicle = {},
			health = { is_dead = false },
			seat = {
				enabled = true,
				seated_units = {},
				seat_info = { { actor = "c_interact_driver" }, { actor = "c_interact_passenger" } },
			},
		},
	}
	CustomModifiersMod._register_scaled_vehicle(mini_bike, 0.5, fake_state.world_proxy:get_world())
	local int_bike = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { norm_p, { state = int_bike } }, {})
	assert(int_bike.interactable_unit == mini_bike and int_bike.interactable_actor == bike_pas and int_bike.interactable_component == "seat",
		"0.5x mini bike must also be interactable via seat actor fallback and select nearest empty seat")

	-- 2.5x APC（unit_radius=2.5）受阻下车半径应抬升到 >= 2.5*2.5 + 0.6 = 6.85m
	local apc4_exit_ctx = { state = { exit_seat_blocked = true, current_seat_unit = apc4, exit_seat_blocked_radius = 2 } }
	CharacterStateSeated.update(giant_p, apc4_exit_ctx, 0.016, nil)
	assert(apc4_exit_ctx.state.exit_seat_blocked_radius >= 6.85 - 1e-3,
		"blocked exit from 2.5x APC (unit_radius=2.5) must raise radius >= 6.85m")

	-- 20n: 缩放地狱火（Hellbomb）与巨人宽容交互（2.5x 巨人+2.5x 核弹、1.0x 普通人+2.5x 核弹无载具门控、2.5x 巨人+1.0x 核弹、
	--      近处核弹不被远处巨车抢走、以及未就绪/已启动/已炸毁/双原版负例保护）
	local orig_num_actors = Unit.num_actors
	local orig_em = fake_state.entity_manager
	local orig_sveh_backup = CustomModifiersMod.scaled_vehicles
	Unit.num_actors = function(u)
		if type(u) == "table" and type(u._actor_list) == "table" then return #u._actor_list end
		return 0
	end
	local orig_u_actor = Unit.actor
	Unit.actor = function(u, k)
		if type(k) == "number" and type(u) == "table" and type(u._actor_list) == "table" then
			return u._actor_list[k + 1]
		end
		return orig_u_actor(u, k)
	end
	local hb_armed_by = nil
	local hb_act_25 = { id = "hb_act_25", _pos = v3_make(120, 120, 3.0) }
	local hb_25 = {
		name = "hellbomb_25x",
		_pos = v3_make(120, 120, 0),
		_scale = v3_make(2.5, 2.5, 2.5),
		_actor_list = { hb_act_25 },
		comps = {
			health = { is_dead = false },
			hellbomb = {
				enabled = true,
				is_armed = false,
				has_exploded = false,
				require_handshake = false,
				component_name = "hellbomb",
				on_interact = function(interactor_u) hb_armed_by = interactor_u end,
			},
		},
	}
	local hb_act_1x = { id = "hb_act_1x", _pos = v3_make(150, 150, 1.0) }
	local hb_1x = {
		name = "hellbomb_1x",
		_pos = v3_make(150, 150, 0),
		_scale = v3_make(1, 1, 1),
		_actor_list = { hb_act_1x },
		comps = {
			health = { is_dead = false },
			hellbomb = {
				enabled = true,
				is_armed = false,
				has_exploded = false,
				require_handshake = false,
				component_name = "hellbomb",
				on_interact = function(interactor_u) hb_armed_by = interactor_u end,
			},
		},
	}
	fake_state.entity_manager = {
		get_slave_entities = function(_, comp_name)
			if comp_name == "hellbomb" then
				return { [hb_25] = { state = hb_25.comps.hellbomb }, [hb_1x] = { state = hb_1x.comps.hellbomb } }
			end
			return {}
		end,
	}
	CustomModifiersMod.scaled_stratagems[hb_25] = 2.5

	-- 20n-1: 2.5x 巨人站在 2.5x 地狱火 4.2m 处（超出原版 ~0.8m 胶囊、且 actor Z 抬高到 3.0m）-> 必须命中 hellbomb 并能走原版按 E 武装流
	giant_p._pos = v3_make(124.2, 120, 0)
	local int_hb1 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0), interact_event = "keep_me" }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_hb1 } }, {})
	assert(int_hb1.interactable_unit == hb_25 and int_hb1.interactable_actor == hb_act_25 and int_hb1.interactable_component == "hellbomb",
		"2.5x giant near 2.5x Hellbomb must populate hellbomb interactable")
	assert(math.abs(int_hb1.interactable_actor_position.x - 120) < 1e-3, "hellbomb interactable_actor_position must be boxed")
	assert(int_hb1.interact_event == "keep_me", "interactable with on_interact must not overwrite interact_event (vanilla overlap_callback semantics)")
	-- 模拟原版 InteractorComponent.update_masters 按 E 消费：查找 actor_idx 并触发 on_interact
	local matched_actor_idx = -1
	for ai = 0, Unit.num_actors(int_hb1.interactable_unit) - 1 do
		if Unit.actor(int_hb1.interactable_unit, ai) == int_hb1.interactable_actor then matched_actor_idx = ai; break end
	end
	assert(matched_actor_idx == 0, "selected hellbomb actor must resolve to valid actor_idx >= 0")
	hb_25.comps.hellbomb.on_interact(giant_p)
	assert(hb_armed_by == giant_p, "hellbomb on_interact must arm bomb for giant player")

	-- 20n-2: 混体型局：无任何缩放载具时，1.0x 普通队友靠近 2.5x 地狱火 4.0m 处也必须能按 E 武装！
	CustomModifiersMod.scaled_vehicles = {}
	norm_p._pos = v3_make(124.0, 120, 0)
	local int_hb2 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { norm_p, { state = int_hb2 } }, {})
	assert(int_hb2.interactable_unit == hb_25 and int_hb2.interactable_component == "hellbomb",
		"1.0x player near 2.5x Hellbomb with no scaled vehicles must still interact with Hellbomb")

	-- 20n-3: 混体型局：2.5x 巨人靠近 1.0x 原版地狱火 3.5m 处也必须能按 E 武装！
	giant_p._pos = v3_make(153.5, 150, 0)
	local int_hb3 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_hb3 } }, {})
	assert(int_hb3.interactable_unit == hb_1x and int_hb3.interactable_component == "hellbomb",
		"2.5x giant near 1.0x vanilla Hellbomb must still interact with Hellbomb")

	-- 20n-4: 择近保护：远处 5m 有 2.5x APC、近处 2.5m 有 2.5x 地狱火 -> 必须优先选中更近的地狱火而非被远处载具抢占
	CustomModifiersMod.scaled_vehicles = orig_sveh_backup
	local hb_near_act = { id = "hb_near", _pos = v3_make(45, 50, 2.5) }
	local hb_near = {
		name = "hb_near_apc", _pos = v3_make(45, 50, 0), _scale = v3_make(2.5, 2.5, 2.5), _actor_list = { hb_near_act },
		comps = { health = { is_dead = false }, hellbomb = { enabled = true, is_armed = false, has_exploded = false, require_handshake = false, component_name = "hellbomb", on_interact = function() end } },
	}
	CustomModifiersMod.scaled_stratagems[hb_near] = 2.5
	-- giant_p 在 (43.5, 50)：离 apc4 左门 (44,50) 仅 0.5m，离 hb_near (45,50) 1.5m -> 应选更近的 apc4；移到 (45.2, 50) 离 hb_near 0.2m 离 apc4 左门 1.2m -> 应选 hb_near
	giant_p._pos = v3_make(45.2, 50, 0)
	local int_tie = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_tie } }, {})
	assert(int_tie.interactable_unit == hb_near and int_tie.interactable_component == "hellbomb",
		"closer 2.5x Hellbomb must win over farther 2.5x vehicle seat")
	CustomModifiersMod.scaled_stratagems[hb_near] = nil

	-- 20n-5: 负例保护（未就绪 / 已启动 / 已死 / 双 1.0x 原版均不可误选中）
	giant_p._pos = v3_make(122.0, 120, 0)
	hb_25.comps.hellbomb.enabled = false
	local int_neg1 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_neg1 } }, {})
	assert(int_neg1.interactable_unit == nil, "disabled Hellbomb (pre-enable_timer) must NOT be interactable")

	hb_25.comps.hellbomb.enabled = true
	hb_25.comps.hellbomb.is_armed = true
	local int_neg2 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_neg2 } }, {})
	assert(int_neg2.interactable_unit == nil, "already-armed Hellbomb must NOT be interactable")

	hb_25.comps.hellbomb.is_armed = false
	hb_25.comps.health.is_dead = true
	local int_neg3 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { giant_p, { state = int_neg3 } }, {})
	assert(int_neg3.interactable_unit == nil, "dead Hellbomb must NOT be interactable")

	norm_p._pos = v3_make(151.5, 150, 0)
	local int_neg4 = { enabled = true, busy = false, interactable_unit = nil, interactable_actor_position = v3_make(0, 0, 0) }
	InteractorComponent.overlap_callback({}, { norm_p, { state = int_neg4 } }, {})
	assert(int_neg4.interactable_unit == nil, "1.0x player + 1.0x Hellbomb must NOT trigger scaled fallback")

	CustomModifiersMod.scaled_stratagems[hb_25] = nil
	fake_state.entity_manager = orig_em
	Unit.num_actors = orig_num_actors
	Unit.actor = orig_u_actor

	-- 20o: 载具同步缩放（003640 实锤：SpawnManager 偏移 5m/10m 仍通过 setup_master 直传 owner_unit 或 24m 放宽匹配锁死 2.5x；
	--      混体型房 1.0x 玩家绝不误吃 2.5x 巨人信标；update_slaves 首帧未命中重试而非直接写死 false）
	local orig_ltc, orig_tc = LauncherTurretComponent, ThrowableComponent
	VehicleComponent.setup_master = function() end
	LauncherTurretComponent = {
		do_fire = function(self, unit, ctx, ...)
			local proj = self.entity_spawner:spawn_entity("equipment/equipment_impact_grenade_02", v3_make(100, 100.8, 1.2), nil, nil, { owner_unit = unit })
			ctx.state._last_proj = proj
			return proj
		end,
		update_slaves = function(self, entities, dt)
			for u, ctx in pairs(entities) do
				local st = ctx.state
				if st.actor_spawned == false and (st.invul_timer or 0) <= dt then
					u._scale_at_actor_create = u._scale and u._scale.x or 1.0
					st.actor_spawned = true
				end
			end
		end,
	}
	ThrowableComponent = {
		command_master = function(self, unit, ctx, cmd, ...)
			ctx.state._last_cmd = cmd
		end,
		update_slaves = function() end,
		update_masters = function() end,
	}
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.tick(0.016)

	-- 20n-1: Host VehicleComponent.setup_master 直接读取 init_data.owner_unit（哪怕偏移 30m 也 100% 锁定 2.5x）
	local far_bike = { name = "far_bike_25x", _pos = v3_make(200, 200, 0), _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false } } }
	VehicleComponent.setup_master({ world_proxy = fake_state.world_proxy }, far_bike, { state = {} }, { owner_unit = giant_p })
	assert(CustomModifiersMod.scaled_vehicles[far_bike] == 2.5 and math.abs(far_bike._scale.x - 2.5) < 1e-3,
		"VehicleComponent.setup_master must lock 2.5x directly from init_data.owner_unit regardless of spawn offset")

	-- 20n-2: 放宽 24m 匹配覆盖回放 003640 的 5.04m 摩托 / 9.94m APC 偏移；>24m 拒绝
	CustomModifiersMod._pending_veh_beacons = {}
	StratagemComponent.rpc_activate_stratagem({}, "peer_host", v3_make(123.77, 204.06, 0), 101, 0, giant_p)
	local offset_apc = { name = "offset_apc_994m", _pos = v3_make(123.37, 194.13, 0), _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false } } }
	VehicleComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [offset_apc] = { state = { spawn_timer = 1.0, health_state = offset_apc.comps.health } } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[offset_apc] == 2.5 and math.abs(offset_apc._scale.x - 2.5) < 1e-3,
		"9.94m SpawnManager-offset APC must match giant vehicle beacon within 24m")

	-- 20n-3: 混体型房保护：全房默认 1.0x 但场上有 2.5x 巨人时，1.0x 普通玩家呼叫载具登记 1.0x 信标，绝不误抢 10m 外巨人的 2.5x 信标
	CustomModifiersMod.apply_mods("p_scale_on=0")
	CustomModifiersMod.scaled_units[giant_p] = 2.5
	CustomModifiersMod._pending_veh_beacons = {}
	StratagemComponent.rpc_activate_stratagem({}, "peer_host", v3_make(300, 300, 0), 101, 0, giant_p)
	StratagemComponent.rpc_activate_stratagem({}, "peer_host", v3_make(310, 300, 0), 101, 0, norm_p)
	local norm_veh = { name = "norm_veh_mix", _pos = v3_make(311, 300, 0), _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false } } }
	VehicleComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [norm_veh] = { state = { spawn_timer = 1.0, health_state = norm_veh.comps.health } } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[norm_veh] == false and math.abs(norm_veh._scale.x - 1.0) < 1e-3,
		"1.0x player vehicle in mixed-scale room must match its own 1.0x beacon and NOT steal nearby 2.5x giant beacon")
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=2.5")
	CustomModifiersMod.scaled_units[giant_p] = 2.5

	-- 20n-4: update_slaves 首帧（spawn_timer=0）未匹配到信标时允许重试，绝不首帧立刻写死 false
	CustomModifiersMod._pending_veh_beacons = {}
	local late_veh = { name = "late_veh", _pos = v3_make(400, 400, 0), _scale = v3_make(1, 1, 1), comps = { vehicle = {}, health = { is_dead = false } } }
	VehicleComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [late_veh] = { state = { spawn_timer = 0, health_state = late_veh.comps.health } } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[late_veh] == nil,
		"VehicleComponent.update_slaves must retry on early frame instead of poisoning scaled_vehicles[veh]=false immediately")
	StratagemComponent.rpc_activate_stratagem({}, "peer_host", v3_make(405, 400, 0), 101, 0, giant_p)
	VehicleComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [late_veh] = { state = { spawn_timer = 0, health_state = late_veh.comps.health } } }, 0.016)
	assert(CustomModifiersMod.scaled_vehicles[late_veh] == 2.5,
		"late vehicle retry must pick up beacon and lock 2.5x on subsequent frame")

	-- 20o: 榴弹炮台（LauncherTurretComponent）2.5x 部署建 c_damage 时临时退 1.0x 防穿模卡死；
	--      开火榴弹外推炮口 + 设 from_launcher/from_scaled_turret + permanent=true 仍允许视觉缩放 + ThrowableComponent 切换 explosive_ground_only(0.22s)
	local gl_turret = {
		name = "gl_turret_25x",
		_pos = v3_make(100, 100, 0),
		_scale = v3_make(1, 1, 1),
		comps = { launcher_turret = {}, health = { is_dead = false } },
	}
	CustomModifiersMod._scale_stratagem_unit(gl_turret, 2.5, fake_state.world_proxy:get_world())
	local gl_st = { actor_spawned = false, invul_timer = 0.01, health_state = gl_turret.comps.health }
	LauncherTurretComponent.update_slaves({ world_proxy = fake_state.world_proxy }, { [gl_turret] = { state = gl_st } }, 0.016)
	assert(gl_st.actor_spawned == true and math.abs(gl_turret._scale_at_actor_create - 1.0) < 1e-3 and math.abs(gl_turret._scale.x - 2.5) < 1e-3,
		"2.5x grenade turret must create c_damage actor at 1.0x then restore 2.5x scale")

	local gl_spawner = {
		spawn_entity = function(_, path, pos)
			return {
				name = path,
				_pos = v3_make(pos.x, pos.y, pos.z),
				_scale = v3_make(1, 1, 1),
				_child_scales = {},
				comps = { throwable = {} },
			}
		end,
	}
	local orig_tlp = Unit.teleport_local_position
	local orig_slp = Unit.set_local_position
	local orig_lp = Unit.local_position
	Unit.local_position = function(u) return u._pos end
	Unit.teleport_local_position = function(u, idx, p) u._pos = v3_make(p.x, p.y, p.z) end
	Unit.set_local_position = function(u, idx, p) u._pos = v3_make(p.x, p.y, p.z) end
	local gl_proj = LauncherTurretComponent.do_fire({ entity_spawner = gl_spawner }, gl_turret, { state = gl_st })
	Unit.local_position = orig_lp
	Unit.teleport_local_position = orig_tlp
	Unit.set_local_position = orig_slp
	local gl_rec = CustomModifiersMod.proj_scale[gl_proj]
	assert(type(gl_rec) == "table" and math.abs(gl_rec.s - 2.5) < 1e-3 and gl_rec.from_launcher == true and gl_rec.from_scaled_turret == true and gl_rec.owner == gl_turret,
		"2.5x LauncherTurretComponent.do_fire must tag spawned grenade with s=2.5, from_launcher, from_scaled_turret, owner")
	assert(gl_proj._pos.y > 102.0,
		"2.5x LauncherTurretComponent.do_fire must push grenade spawn position outward past scaled turret muzzle (got y=" .. tostring(gl_proj._pos.y) .. ")")
	local gl_act = { _filter = "default", _vel = nil }
	gl_proj._actors = { g_impactgrenade = gl_act }
	local orig_scf, orig_sv, orig_v3_20, orig_v3a_20 = Actor.set_collision_filter, Actor.set_velocity, Vector3, Vector3Aux
	local gv_mt
	local function gv3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, gv_mt) end
	gv_mt = {
		__mul = function(a, b)
			if type(a) == "number" then return gv3(b.x * a, b.y * a, b.z * a) end
			return gv3(a.x * b, a.y * b, a.z * b)
		end,
	}
	Vector3 = setmetatable({
		length = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end,
		normalize = function(v) local l = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z); return gv3(v.x / l, v.y / l, v.z / l) end,
	}, { __call = function(_, x, y, z) return gv3(x, y, z) end })
	Vector3Aux = { unbox = function(t) return gv3(t.x, t.y, t.z) end }
	Actor.set_collision_filter = function(a, f) a._filter = f end
	Actor.set_velocity = function(a, v) a._vel = v end
	local gl_throw_ctx = {
		state = { collision_filter_change_timer = 0.2 },
		settings = {
			throwable_info = {
				actor_name = "g_impactgrenade",
				throw_distance_min = 5,
				throw_distance_max = 15,
				collision_filter_change_info = { start_filter = "default", delay = 0.2, end_filter = "explosive" },
			},
		},
	}
	ThrowableComponent.command_master({}, gl_proj, gl_throw_ctx, "thrown", { direction = { x = 0, y = 1, z = 0.2 }, power = 0.5 })
	-- 同时验证 permanent=true 且 s=2.5 的炮台榴弹不会被 scale_throwables 跳过，能顺利缩放到 2.5x！
	ThrowableComponent.update_slaves({}, { [gl_proj] = gl_throw_ctx }, 0.016)
	Actor.set_collision_filter, Actor.set_velocity, Vector3, Vector3Aux = orig_scf, orig_sv, orig_v3_20, orig_v3a_20
	assert(gl_act._filter == "explosive_ground_only" and math.abs((gl_throw_ctx.state.collision_filter_change_timer or 0) - 0.22) < 1e-3 and gl_act._vel ~= nil,
		"2.5x grenade turret projectile must switch to explosive_ground_only with 0.22s delay to prevent turret self-detonation (filter=" .. tostring(gl_act._filter) .. ", t=" .. tostring(gl_throw_ctx.state.collision_filter_change_timer) .. ")")
	assert((gl_proj._scale and math.abs(gl_proj._scale.x - 2.5) < 1e-3) or (gl_proj._child_scales and gl_proj._child_scales[1] and math.abs(gl_proj._child_scales[1].x - 2.5) < 1e-3),
		"2.5x grenade turret projectile with permanent=true must still scale visually in scale_throwables")

	LauncherTurretComponent, ThrowableComponent = orig_ltc, orig_tc
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit, World, EntityAux = orig_u, orig_w, orig_ea
	Boot.state_machine = orig_boot_sm
	LoadoutSettings = orig_ls
	ExplosionManager = orig_exm
	StratagemComponent, VehicleComponent, EntityStateMachine, ApcStateDead = orig_sc, orig_vc, orig_esm, orig_apc_dead
	ExosuitInventoryComponent, InteractorComponent, CharacterStateSeated = orig_eic, orig_ic, orig_css_seat
	FirearmComponent, WeaponUtility, HellpodComponent, WeaponPickupComponent = orig_fc, orig_wu, orig_hpc, orig_wpk
	CustomizationComponent, TargetedStrikeComponent, ArtilleryComponent, SpawnUnitComponent, HealthComponent = orig_cust, orig_tsc, orig_arc, orig_suc, orig_hc
	PhysicsWorld, Actor, LuaSettingsManager = orig_pw, orig_act, orig_lsm
end

-- ============================================================================
-- 21. HellBoxJumpFix 回归：分屏多源判定 + 2.5x 大体型 fwd_off 距离回补 + 自身/队友射线穿透 + 高地 Z 容差
-- ============================================================================
do
	local orig_csj = rawget(_G, "CharacterStateJump")
	local orig_csm = rawget(_G, "CharacterStateMachine")
	local orig_cssm = rawget(_G, "CharacterSubstateMachine")
	local orig_csi = rawget(_G, "CharacterStateIdle")
	local orig_cssi = rawget(_G, "CharacterSubstateIdle")
	local orig_cm = rawget(_G, "CameraManager")
	local orig_wm = rawget(_G, "WorldManager")
	local orig_w = rawget(_G, "World")
	local orig_pw = rawget(_G, "PhysicsWorld")
	local orig_u = rawget(_G, "Unit")
	local orig_act = rawget(_G, "Actor")
	local orig_ea = rawget(_G, "EntityAux")
	local orig_v3 = rawget(_G, "Vector3")
	local orig_v3a = rawget(_G, "Vector3Aux")
	local orig_q = rawget(_G, "Quaternion")
	local orig_wr = rawget(_G, "weak_reference")
	local orig_cl = rawget(_G, "HellBoxCameraLink")
	local orig_br = rawget(_G, "CameraCTRLBridge")
	local orig_hp = rawget(_G, "HellBoxPlay")
	local orig_rg = rawget(_G, "HellBoxRoomGate")

	local v3_mt
	local function jv3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, v3_mt) end
	v3_mt = {
		__add = function(a, b) return jv3(a.x + b.x, a.y + b.y, a.z + b.z) end,
		__sub = function(a, b) return jv3(a.x - b.x, a.y - b.y, a.z - b.z) end,
		__mul = function(a, k)
			if type(a) == "number" then return jv3(b.x * a, b.y * a, b.z * a) end
			return jv3(a.x * k, a.y * k, a.z * k)
		end,
	}
	Vector3 = setmetatable({
		length_squared = function(v) return v.x * v.x + v.y * v.y + v.z * v.z end,
		distance = function(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end,
	}, { __call = function(_, x, y, z) return jv3(x, y, z) end })
	Vector3Aux = {
		box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
		unbox = function(t) return jv3(t.x, t.y, t.z) end,
	}
	Quaternion = {
		look = function(v) return { fwd = v } end,
		forward = function(q) return (q and q.fwd) or jv3(1, 0, 0) end,
	}
	weak_reference = function(v) return { value = v } end
	CharacterStateIdle = { name = "Idle" }
	CharacterSubstateIdle = { name = "SubIdle" }
	CharacterSubstateMachine = { change_state = function() end }
	CharacterStateMachine = {
		change_state = function(u, ctx, ns) ctx.state._next_state = ns end,
		animation_event = function() end,
	}
	World = { physics_world = function() return {} end }
	WorldManager = { get_world_proxy = function() return { get_world = function() return {} end } end }

	local jp_unit = { name = "giant_jumper", _pos = jv3(0, 0, 0), _rot = { fwd = jv3(1, 0, 0) }, comps = { character = {}, customization = {}, camera_target = { active = true } } }
	local mate_unit = { name = "giant_mate", _pos = jv3(3, 0, 0), comps = { character = {} } }
	local wall_unit = { name = "solid_wall", comps = {} }
	local ground_unit = { name = "ground", comps = {} }
	local self_actor = { _u = jp_unit }
	local mate_actor = { _u = mate_unit }
	local wall_actor = { _u = wall_unit }
	local ground_actor = { _u = ground_unit }

	Unit = {
		alive = function(u) return type(u) == "table" end,
		world_position = function(u) return u._pos end,
		world_rotation = function(u) return u._rot or { fwd = jv3(1, 0, 0) } end,
		set_local_rotation = function() end,
		mover_fits_at = function() return true end,
	}
	Actor = { unit = function(a) return type(a) == "table" and a._u or nil end }
	EntityAux = {
		has_component = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] ~= nil end,
		state = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil end,
		queue_command_master = function() end,
		queue_command = function() end,
	}
	-- 模拟画面永远判屏外，以此精确验证分屏多源检测是否生效
	CameraManager = {
		world_to_viewport = function() return jv3(-500, -500, 10) end,
		screen_resolution = { width = 1280, height = 720 },
	}
	HellBoxPlay = { split_on = function() return false end }
	HellBoxRoomGate = { host_camera_mode = function() return 0 end }
	HellBoxCameraLink = { mask = 0 }
	CameraCTRLBridge = nil

	local ray_mode = "giant_wall_5m"
	local dist_cast_count = 0
	local tgt_cast_count = 0
	PhysicsWorld = {
		make_raycast = function(_, cb)
			return {
				cast = function(_, from, dir, len)
					if dir.z < -0.5 then
						tgt_cast_count = tgt_cast_count + 1
						if ray_mode == "giant_pierce_ground" and from.z > 2.5 then
							-- 先命中 3.2m 高度的巨人队友头顶，必须自动穿透继续向下找 0.0m 真实地面！
							cb(true, jv3(from.x, from.y, 3.2), from.z - 3.2, jv3(0, 0, 1), mate_actor)
						elseif ray_mode == "elevated_26" then
							cb(true, jv3(from.x, from.y, 2.6), from.z - 2.6, jv3(0, 0, 1), ground_actor)
						else
							cb(true, jv3(from.x, from.y, 0.0), from.z, jv3(0, 0, 1), ground_actor)
						end
					else
						dist_cast_count = dist_cast_count + 1
						if ray_mode == "giant_wall_5m" then
							-- 实心墙在 x=5.0m 处；2.5x 巨人 fwd_off=1.875m，故射线返回 dist=3.125m；
							-- 回补 fwd_off 后总距离必须为 5.0m >= MIN_DIST(4)，绝不可误判 can_not_jump！
							local d = 5.0 - from.x
							if d > 0 and d <= len then
								cb(true, jv3(5.0, 0, from.z), d, jv3(-1, 0, 0), wall_actor)
							else
								cb(false, nil, nil, nil, nil)
							end
						elseif ray_mode == "giant_pierce_ground" then
							if dist_cast_count == 1 then
								-- 第 1 次命中自身/队友碰撞体（dist=0.1m），必须穿透续射而非直接判 0.1<4！
								cb(true, jv3(from.x + 0.1, 0, from.z), 0.1, jv3(-1, 0, 0), self_actor)
							else
								cb(false, nil, nil, nil, nil)
							end
						else
							cb(false, nil, nil, nil, nil)
						end
					end
				end,
			}
		end,
	}

	CharacterStateJump = { on_enter = function() end, update = function() end, on_exit = function() end }
	dofile("mod/src/hellbox_jump_fix.lua")

	-- 21a: 分屏多源检测（mover_state.keep_inside_screen==false、HellBoxCameraLink.mask>0、CameraCTRLBridge+camera_target.active==false）
	assert(HellBoxJumpFix._is_split_screen_active({ mover_state = { keep_inside_screen = true } }, jp_unit) == false,
		"non-split state must return false")
	assert(HellBoxJumpFix._is_split_screen_active({ mover_state = { keep_inside_screen = false } }, jp_unit) == true,
		"mover_state.keep_inside_screen==false must detect split-screen")
	HellBoxCameraLink.mask = 7
	assert(HellBoxJumpFix._is_split_screen_active({}, jp_unit) == true,
		"HellBoxCameraLink.mask>0 must detect split-screen")
	HellBoxCameraLink.mask = 0
	CameraCTRLBridge = { protocol = 1, session = "abc", revision = 0 }
	jp_unit.comps.camera_target.active = false
	assert(HellBoxJumpFix._is_split_screen_active({}, jp_unit) == true,
		"standalone CameraCTRL mode 1 (camera_target.active==false) must detect split-screen")
	jp_unit.comps.camera_target.active = true
	CameraCTRLBridge = nil

	-- 21b: 分屏 + 2.5x 巨人面对 5.0m 障碍墙：回补 fwd_off 后应算出 5.0m 并成功起跳（ST_AIR），不报 can_not_jump
	CustomModifiersMod.scaled_units[jp_unit] = 2.5
	local last_comm = nil
	local fake_comp = {
		entity_manager = { get_slave_entities = function() return {} end },
		handle_health_status_change = function() return false end,
		queue_command_master = function(_, _, _, ev, val) if ev == "communication_event" then last_comm = val end end,
	}
	local function run_jump_setup(st)
		CharacterStateJump.on_enter(jp_unit, { state = st }, CharacterStateIdle, 0.016, fake_comp)
		CharacterStateJump.update(jp_unit, { state = st }, 0.016, fake_comp) -- ST_SHIELD -> ST_DIST
		CharacterStateJump.update(jp_unit, { state = st }, 0.016, fake_comp) -- ST_DIST cast
		CharacterStateJump.update(jp_unit, { state = st }, 0.016, fake_comp) -- ST_DIST -> ST_TARGET
		CharacterStateJump.update(jp_unit, { state = st }, 0.016, fake_comp) -- ST_TARGET cast
		CharacterStateJump.update(jp_unit, { state = st }, 0.016, fake_comp) -- ST_TARGET -> ST_AIR
	end

	ray_mode = "giant_wall_5m"
	dist_cast_count, tgt_cast_count, last_comm = 0, 0, nil
	local jst1 = { mover_state = { movement = { x = 1, y = 0, z = 0 }, keep_inside_screen = false } }
	run_jump_setup(jst1)
	assert(jst1.jump_state == 4 and math.abs((jst1.jump_distance or 0) - 5.0) < 1e-3 and last_comm == "jumping",
		"2.5x giant in split-screen with wall at 5.0m must add fwd_off back and jump (got state=" .. tostring(jst1.jump_state) .. ", dist=" .. tostring(jst1.jump_distance) .. ", comm=" .. tostring(last_comm) .. ")")

	-- 21c: 2.5x 巨人水平射线击中自身碰撞体 + 垂直射线先击中 3.2m 巨人队友头顶 -> 两者都穿透并找到 0.0m 真实地面成功起跳
	ray_mode = "giant_pierce_ground"
	dist_cast_count, tgt_cast_count, last_comm = 0, 0, nil
	local jst2 = { mover_state = { movement = { x = 1, y = 0, z = 0 }, keep_inside_screen = false } }
	run_jump_setup(jst2)
	assert(jst2.jump_state == 4 and dist_cast_count == 2 and tgt_cast_count >= 2 and last_comm == "jumping",
		"giant jump rays must pierce self & giant teammate to find real ground (state=" .. tostring(jst2.jump_state) .. ", dc=" .. dist_cast_count .. ", tc=" .. tgt_cast_count .. ")")

	-- 21d: 高地地形 origin_z=2.6 平跳到 z=2.6 不再被旧 z_max=2.5 误杀
	ray_mode = "elevated_26"
	jp_unit._pos = jv3(0, 0, 2.6)
	dist_cast_count, tgt_cast_count, last_comm = 0, 0, nil
	local jst3 = { mover_state = { movement = { x = 1, y = 0, z = 0 }, keep_inside_screen = false } }
	run_jump_setup(jst3)
	assert(jst3.jump_state == 4 and last_comm == "jumping",
		"elevated terrain origin_z=2.6 flat jump must succeed instead of failing z_max=2.5")

	CustomModifiersMod.scaled_units[jp_unit] = nil
	CharacterStateJump, CharacterStateMachine, CharacterSubstateMachine = orig_csj, orig_csm, orig_cssm
	CharacterStateIdle, CharacterSubstateIdle = orig_csi, orig_cssi
	CameraManager, WorldManager, World, PhysicsWorld = orig_cm, orig_wm, orig_w, orig_pw
	Unit, Actor, EntityAux = orig_u, orig_act, orig_ea
	Vector3, Vector3Aux, Quaternion, weak_reference = orig_v3, orig_v3a, orig_q, orig_wr
	HellBoxCameraLink, CameraCTRLBridge, HellBoxPlay, HellBoxRoomGate = orig_cl, orig_br, orig_hp, orig_rg
end

-- ============================================================================
-- 22. HellBoxHop 单发换弹自动装填回归（M2016「建构」+ SG-8「制裁者」，仅自己生效，无 health 组件武器正常生效）
-- ============================================================================
do
	local orig_csm = rawget(_G, "CharacterStateMachine")
	local orig_wm = rawget(_G, "WorldManager")
	local orig_u = rawget(_G, "Unit")
	local orig_ea = rawget(_G, "EntityAux")
	local orig_boot = rawget(_G, "Boot")
	local orig_hop = rawget(_G, "HellBoxHop")

	local saw_reload = false
	CharacterStateMachine = {
		update = function(unit, ctx, dt, comp)
			saw_reload = (ctx and ctx.state and ctx.state.input and ctx.state.input.reload == true) or false
			return "ok"
		end,
	}
	WorldManager = { update = function() end }

	local own_p = { name = "self_player", _alive = true, comps = { health = { is_dead = false }, inventory = {} } }
	local mate_p = { name = "mate_player", _alive = true, comps = { health = { is_dead = false }, inventory = {} } }
	-- 真实引擎里武器 unit 绝无 health 组件！此处刻意不放 health，专防 env.alive(weapon) 回归
	local wep_bolt = {
		name = "wep_bolt", _alive = true, unit_path = "equipment/wep_bolt_action_01",
		comps = { equipment = { wielder = own_p, wielded = true } },
		weapon_state = { rounds = 4, magazine_capacity = 5, num_mags = 20, reloadable = true, is_reloading = false, reload_abort = false, attributes = { add_single_rounds = true } },
	}
	local wep_sg8 = {
		name = "wep_sg8", _alive = true, unit_path = "equipment/wep_shotgun_02",
		comps = { equipment = { wielder = own_p, wielded = true } },
		weapon_state = { rounds = 5, magazine_capacity = 6, num_mags = 20, reloadable = true, is_reloading = false, reload_abort = false, attributes = { add_single_rounds = true } },
	}
	local wep_ar = {
		name = "wep_ar", _alive = true, unit_path = "equipment/wep_assaultrifle_01",
		comps = { equipment = { wielder = own_p, wielded = true } },
		weapon_state = { rounds = 20, magazine_capacity = 30, num_mags = 5, reloadable = true, is_reloading = false, reload_abort = false, attributes = { add_single_rounds = false } },
	}
	local wep_mate = {
		name = "wep_mate", _alive = true, unit_path = "equipment/wep_bolt_action_01",
		comps = { equipment = { wielder = mate_p, wielded = true } },
		weapon_state = { rounds = 4, magazine_capacity = 5, num_mags = 20, reloadable = true, is_reloading = false, reload_abort = false, attributes = { add_single_rounds = true } },
	}

	Unit = {
		alive = function(u) return type(u) == "table" and u._alive == true end,
		get_data = function(u, k) return type(u) == "table" and u[k] or nil end,
	}
	EntityAux = {
		state = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil end,
		state_master = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil end,
		state_master_interface = function(u, c) return c == "weapon" and type(u) == "table" and u.weapon_state or nil end,
	}
	local fake_game = {
		players = {
			{
				pad_number = 0, is_respawning = false,
				player_go = {
					exists = function() return true end,
					owned = function() return true end,
					get = function(_, k) if k == "avatar_unit" then return own_p end return false end,
				},
			},
			{
				pad_number = 1, is_respawning = false,
				player_go = {
					exists = function() return true end,
					owned = function() return false end,
					get = function(_, k) if k == "avatar_unit" then return mate_p end return false end,
				},
			},
		},
	}
	Boot = { state_machine = { current_state_name = "game", state = fake_game } }

	local hop_src = assert(io.open("mod/src/hellbox_hop.lua", "rb")):read("*a")
	hop_src = hop_src:gsub('"@HELLBOX_HOP@"', '{ bolt_reload = "1", long_text = "0" }', 1)
	assert(loadstring(hop_src, "mod/src/hellbox_hop.lua"))()
	HellBoxHop.config.bolt_reload = "1"

	local function tick_csm(p, wep, st_name, inp)
		p.comps.inventory.current_weapon = wep
		saw_reload = false
		local input = inp or { fire = false, fire_auto = false, reload = false }
		CharacterStateMachine.update(p, { state = { current_weapon = wep, current_state = { name = st_name or "CharacterStateIdle" }, input = input, seated = false } }, 0.016, nil)
		return saw_reload, input.reload
	end

	-- 22a: M2016「建构」（无 health 组件）自动触发装填，且调用完必须还原 input.reload
	local r1, after1 = tick_csm(own_p, wep_bolt, "CharacterStateWalk")
	assert(r1 == true and after1 == false, "M2016 Constitution must auto-reload and restore input.reload")

	-- 22b: SG-8「制裁者」（无 health 组件）自动触发装填
	local r2, after2 = tick_csm(own_p, wep_sg8, "CharacterStateAimWalk")
	assert(r2 == true and after2 == false, "SG-8 Punisher must auto-reload and restore input.reload")

	-- 22c: 普通弹匣步枪绝不误触
	local r3 = tick_csm(own_p, wep_ar, "CharacterStateIdle")
	assert(r3 == false, "non-single-round weapon must NOT auto-reload")

	-- 22d: 队友持建构绝不触发（仅自己生效）
	local r4 = tick_csm(mate_p, wep_mate, "CharacterStateIdle")
	assert(r4 == false, "single-round auto-reload must ONLY affect local own_unit, never teammates")

	-- 22e: 按住开火时不装填；冲刺态及按住冲刺键瞄准走位均照常自动补弹（防 014241 实锤回归）
	local r5 = tick_csm(own_p, wep_sg8, "CharacterStateFire", { fire = true, fire_auto = true, reload = false })
	local r6 = tick_csm(own_p, wep_bolt, "CharacterStateSprint", { fire = false, fire_auto = false, reload = false, sprint = true })
	local r7 = tick_csm(own_p, wep_bolt, "CharacterStateAimWalk", { fire = false, fire_auto = false, reload = false, sprint = true })
	assert(r5 == false and r6 == true and r7 == true, "holding fire must block auto-reload, while sprinting/holding sprint must STILL auto-reload")

	-- 22f: 关闭开关时不装填
	HellBoxHop.config.bolt_reload = "0"
	local r8 = tick_csm(own_p, wep_bolt, "CharacterStateIdle")
	assert(r8 == false, "bolt_reload=0 must disable auto-reload")

	CharacterStateMachine, WorldManager, Unit, EntityAux, Boot, HellBoxHop = orig_csm, orig_wm, orig_u, orig_ea, orig_boot, orig_hop
end

-- ============================================================
-- 23. 冲刺换弹不往前滑 (noslide) 与多人/单人复活防卡死 (hellbox_qol.lua)
-- ============================================================
do
	local orig_getenv = os.getenv
	local orig_wm = rawget(_G, "WorldManager")
	local orig_u = rawget(_G, "Unit")
	local orig_ea = rawget(_G, "EntityAux")
	local orig_v3a = rawget(_G, "Vector3Aux")
	local orig_v3 = rawget(_G, "Vector3")
	local orig_csr = rawget(_G, "CharacterStateReload")
	local orig_css = rawget(_G, "CharacterSubstateSprint")
	local orig_csi = rawget(_G, "CharacterSubstateIdle")
	local orig_csm_sub = rawget(_G, "CharacterSubstateMachine")
	local orig_cs_sp = rawget(_G, "CharacterStateSprint")
	local orig_cs_id = rawget(_G, "CharacterStateIdle")
	local orig_sg = rawget(_G, "StateGame")
	local orig_hbo = rawget(_G, "HellBoxOptions")
	local orig_hba = rawget(_G, "HellBoxAlive")

	os.getenv = function() return nil end
	HellBoxAlive = { off = function() return false end }
	WorldManager = { update = function() end }
	Vector3Aux = {
		unbox = function(v) return v end,
		box = function(dst, v) dst[1], dst[2], dst[3] = v.x, v.y, v.z; return dst end,
	}
	Vector3 = {
		length_squared = function(v) return (v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2 end,
	}

	local cmds = {}
	local substate_changes = {}
	local u_self = { _alive = true, _pos = { x = 1, y = 2, z = 0 } }
	local u_mate = { _alive = true, _pos = { x = 10, y = 20, z = 0.2 }, _health = { is_dead = false, hitpoints = 100, constitution = 0 } }
	local u_dead = { _alive = true, _pos = { x = 50, y = 50, z = 1.6 }, _health = { is_dead = true, hitpoints = 0, constitution = 0 }, _inv = { stratagems = { "s1", "s2" } } }

	Unit = {
		alive = function(u) return type(u) == "table" and u._alive == true end,
		world_position = function(u) return u._pos end,
	}
	EntityAux = {
		owned = function(u) return u == u_self end,
		state = function(u, c) if c == "health" then return u._health end return nil end,
		state_master = function(u, c) if c == "inventory" then return u._inv end return nil end,
		queue_command_master = function(u, comp, cmd, val)
			cmds[#cmds + 1] = { u = u, comp = comp, cmd = cmd, val = val }
		end,
	}

	CharacterStateSprint = { name = "CharacterStateSprint" }
	CharacterStateIdle = { name = "CharacterStateIdle" }
	CharacterSubstateIdle = { name = "CharacterSubstateIdle" }
	CharacterSubstateMachine = {
		change_state = function(u, data, next_sub)
			substate_changes[#substate_changes + 1] = next_sub
			data.state.current_substate = next_sub
		end,
	}
	CharacterSubstateSprint = {
		name = "CharacterSubstateSprint",
		on_enter = function(u, data)
			EntityAux.queue_command_master(u, "mover", "lock_direction", true)
			EntityAux.queue_command_master(u, "mover", "constant_movement", true)
		end,
	}
	CharacterStateReload = {
		name = "CharacterStateReload",
		on_enter = function(u, data) end,
		update = function(u, data, dt) end,
		on_exit = function(u, data, new_state) end,
	}

	local last_rpc_spawn_timer = nil
	StateGame = {
		rpc_on_respawn = function(self, sender, pos, owner, strat_unit, indices)
			-- 模拟原版 StateGame:rpc_on_respawn：仅当 owned 且 has_sent_respawn_request==true 才写 spawn_timer
			for _, p in ipairs(self.players) do
				if p.player_go:owned() and p.has_sent_respawn_request then
					p.spawn_timer = 3
					last_rpc_spawn_timer = p.spawn_timer
				end
			end
		end,
		on_entity_spawn_inside_screen_failed = function(self, param)
			-- 原版漏减 num_respawning_players
			for i, p in ipairs(self.players) do
				if i == param.player_index then p.spawn_timer = 0.1 end
			end
		end,
		on_entity_spawned = function(self, unit, path, pos, rot, param) end,
		spawn_local_player = function(self, pos, player_index, pad_number)
			self.num_respawning_players = (self.num_respawning_players or 0) + 1
			self.mission_manager:set_respawning_players(self.num_respawning_players)
			self.spawn_manager:queue_spawn("characters/helldiver_private_01/helldiver_private_01", pos, nil, self, { player_index = player_index, pad_number = pad_number }, nil, true)
		end,
	}

	local qol_src = assert(io.open("mod/src/hellbox_qol.lua", "rb")):read("*a")
	qol_src = qol_src:gsub('"@HELLBOX_OPTIONS@"', '{ noslide = true, spawn_inside = false }', 1)
	assert(loadstring(qol_src, "mod/src/hellbox_qol.lua"))()

	-- 23a: noslide - 冲刺进换弹且松开方向键，首帧立刻清 lock_direction/constant_movement 并切回 Idle 清零速度
	local ms1 = { lock_direction = true, constant_movement = true }
	local d1 = { state = { current_state = CharacterStateReload, current_substate = CharacterSubstateSprint, sprint_state = "sprint", wanted_move_speed = 7.0, mover_state = ms1, input = { movement = { x = 0, y = 0, z = 0 } } } }
	cmds, substate_changes = {}, {}
	CharacterStateReload.on_enter(u_self, d1)
	assert(ms1.lock_direction == false and ms1.constant_movement == false, "noslide on_enter must immediately clear mover lock/constant_movement")
	assert(d1.state.sprint_state == "done" and d1.state.wanted_move_speed == 0 and d1.state.current_substate == CharacterSubstateIdle,
		"noslide on_enter with zero movement must immediately exit CharacterSubstateSprint to Idle")

	-- 23b: noslide - 换弹中若触发 CharacterSubstateSprint.on_enter，必须当帧反手清掉锁方向/常移
	local ms2 = { lock_direction = true, constant_movement = true }
	local d2 = { state = { current_state = CharacterStateReload, current_substate = CharacterSubstateSprint, sprint_state = "sprint", mover_state = ms2, input = { movement = { x = 1, y = 0, z = 0 } } } }
	cmds = {}
	CharacterSubstateSprint.on_enter(u_self, d2)
	assert(ms2.lock_direction == false and ms2.constant_movement == false, "CharacterSubstateSprint.on_enter during reload must clear lock/constant_movement")
	assert(#cmds >= 4 and cmds[#cmds].cmd == "constant_movement" and cmds[#cmds].val == false, "mover command queue must end with constant_movement=false")

	-- 23c: noslide - 退出换弹到 Idle 或 sprint_out 时绝不恢复常移；只有真正回 CharacterStateSprint 且推杆才恢复
	cmds = {}
	CharacterStateReload.on_exit(u_self, d2, CharacterStateIdle)
	assert(#cmds == 0, "exiting reload to Idle must NOT re-enable lock_direction/constant_movement")

	local d3 = { state = { current_state = CharacterStateReload, current_substate = CharacterSubstateSprint, sprint_state = "sprint", mover_state = { lock_direction = true, constant_movement = true }, input = { movement = { x = 1, y = 0, z = 0 } } } }
	CharacterStateReload.on_enter(u_self, d3)
	cmds = {}
	CharacterStateReload.on_exit(u_self, d3, CharacterStateSprint)
	assert(#cmds == 2 and cmds[1].cmd == "lock_direction" and cmds[1].val == true and cmds[2].cmd == "constant_movement" and cmds[2].val == true,
		"exiting reload back to active CharacterStateSprint with movement input must restore sprint mover flags")

	-- 23d: 复活防卡死 - rpc_on_respawn 早于 has_sent_respawn_request 到达时自动补齐并保存 stratagems，原版可靠写入 spawn_timer
	local mm_last = 0
	local sg = {
		num_respawning_players = 0,
		mission_manager = { set_respawning_players = function(_, n) mm_last = n end },
		entity_manager = { get_slave_entities = function(_, k) if k == "character" then return { [u_mate] = true, [u_dead] = true } end return {} end },
		spawn_manager = {
			queued_spawns = {},
			queue_spawn = function(self, up, qp, qrot, cb, param, setup, keep_in, mig, cf, perf_ov)
				-- 复刻原版 SpawnManager:queue_spawn 的 `perf_ov or spawn_info.perform_overlap`
				local po = perf_ov or true
				local entry = {
					unit_path = up, spawn_pos = qp, callback_object = cb, callback_param = param,
					keep_inside_screen = keep_in, perform_overlap = po, overlap_callback = function() end,
				}
				self.queued_spawns[#self.queued_spawns + 1] = entry
			end,
		},
		players = {
			{
				has_sent_respawn_request = false,
				spawn_timer = nil,
				stratagems = nil,
				player_go = {
					exists = function() return true end,
					owned = function() return true end,
					get = function(_, k)
						if k == "index" then return 1 end
						if k == "has_extracted" then return false end
						if k == "avatar_unit" then return u_dead end
						return nil
					end,
				},
			},
		},
	}
	last_rpc_spawn_timer = nil
	StateGame.rpc_on_respawn(sg, "host", { x = 50, y = 50, z = 1.6 }, u_mate, nil, { 1 })
	assert(sg.players[1].has_sent_respawn_request == true and sg.players[1].spawn_timer == 3 and type(sg.players[1].stratagems) == "table",
		"rpc_on_respawn must fill has_sent_respawn_request & stratagems so dead owned player always receives spawn_timer")

	-- 23e: 复活渐进兜底 - 首次保持原版；失败1次关屏内并减计 retries；失败2次关重叠并借活队友坐标；失败3次直接标记 has_spawned 绕过异常地形高度
	StateGame.spawn_local_player(sg, { x = 50, y = 50, z = 1.6 }, 1, 0)
	local e0 = sg.spawn_manager.queued_spawns[#sg.spawn_manager.queued_spawns]
	assert(e0.keep_inside_screen == true and e0.perform_overlap == true and sg.num_respawning_players == 1, "attempt 0 must keep vanilla spawn parameters")

	StateGame.on_entity_spawn_inside_screen_failed(sg, { player_index = 1, pad_number = 0 })
	assert(sg.num_respawning_players == 0 and mm_last == 0 and sg.players[1].spawn_timer == 0.1,
		"inside_screen_failed must decrement num_respawning_players and schedule 0.1s retry")

	StateGame.spawn_local_player(sg, { x = 50, y = 50, z = 1.6 }, 1, 0)
	local e1 = sg.spawn_manager.queued_spawns[#sg.spawn_manager.queued_spawns]
	assert(e1.keep_inside_screen == false and e1.perform_overlap == true and e1.retries == 140,
		"retry 1 must disable keep_inside_screen and cap retries to 60 remaining frames")

	assert(type(StateGame.on_entity_spawn_failed) == "function", "StateGame.on_entity_spawn_failed fallback must be installed")
	StateGame.on_entity_spawn_failed(sg, { player_index = 1, pad_number = 0 })
	assert(sg.num_respawning_players == 0 and sg.players[1].spawn_timer == 0.1, "on_entity_spawn_failed must decrement num_respawning_players and retry")

	StateGame.spawn_local_player(sg, { x = 50, y = 50, z = 1.6 }, 1, 0)
	local e2 = sg.spawn_manager.queued_spawns[#sg.spawn_manager.queued_spawns]
	assert(e2.keep_inside_screen == false and e2.perform_overlap == false and e2.overlap_callback == nil and e2.spawn_pos == u_mate._pos and e2.retries == 160,
		"retry 2 must disable perform_overlap on queued entry directly and fall back to alive teammate pos")

	StateGame.on_entity_spawn_failed(sg, { player_index = 1, pad_number = 0 })
	StateGame.spawn_local_player(sg, { x = 50, y = 50, z = 1.6 }, 1, 0)
	local e3 = sg.spawn_manager.queued_spawns[#sg.spawn_manager.queued_spawns]
	assert(e3.has_spawned == true and e3.position[1] == 10 and e3.position[2] == 20,
		"retry 3 must directly mark has_spawned with boxed fallback pos to bypass impossible terrain z>1.0")

	StateGame.on_entity_spawned(sg, u_self, "characters/helldiver_private_01/helldiver_private_01", u_mate._pos, nil, { player_index = 1, pad_number = 0 })
	StateGame.spawn_local_player(sg, { x = 50, y = 50, z = 0 }, 1, 0)
	local e4 = sg.spawn_manager.queued_spawns[#sg.spawn_manager.queued_spawns]
	assert(e4.keep_inside_screen == true and e4.perform_overlap == true and e4.has_spawned == nil,
		"on_entity_spawned must reset fail count so next respawn starts cleanly")

	os.getenv = orig_getenv
	WorldManager, Unit, EntityAux, Vector3Aux, Vector3 = orig_wm, orig_u, orig_ea, orig_v3a, orig_v3
	CharacterStateReload, CharacterSubstateSprint, CharacterSubstateIdle, CharacterSubstateMachine = orig_csr, orig_css, orig_csi, orig_csm_sub
	CharacterStateSprint, CharacterStateIdle, StateGame, HellBoxOptions, HellBoxAlive = orig_cs_sp, orig_cs_id, orig_sg, orig_hbo, orig_hba
end

-- ============================================================================
-- 24. 全武器等比例双向缩放（TOX-13/FLAM-40 短特效与火滩 / LAS-12 缩射程+俯角防打地 / AC-5/AC-3 / REP-80 / 无人机 / 近战）+ 爆炸视觉分档与零中心半径保护
-- ============================================================================
do
	local orig_u, orig_ea = rawget(_G, "Unit"), rawget(_G, "EntityAux")
	local orig_v3, orig_v3a = rawget(_G, "Vector3"), rawget(_G, "Vector3Aux")
	local orig_fc, orig_bw, orig_fw, orig_aw = rawget(_G, "FirearmComponent"), rawget(_G, "BeamweaponComponent"), rawget(_G, "FlameweaponComponent"), rawget(_G, "ArcweaponComponent")
	local orig_hb, orig_dr = rawget(_G, "HealbeamComponent"), rawget(_G, "DroneComponent")
	local orig_wu, orig_mlc, orig_exm = rawget(_G, "WeaponUtility"), rawget(_G, "MeleeComponent"), rawget(_G, "ExplosionManager")
	local orig_invc, orig_wpk, orig_bpk = rawget(_G, "InventoryComponent"), rawget(_G, "WeaponPickupComponent"), rawget(_G, "BackpackPickupComponent")
	local orig_app = rawget(_G, "Application")

	local function v3m(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
	Vector3 = setmetatable({}, { __call = function(_, x, y, z) return v3m(x, y, z) end })
	Vector3Aux = {
		box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end,
		unbox = function(t) return v3m(t.x, t.y, t.z) end,
	}
	local avail_fx = {
		["effects/surface_effects/explosive_deflected"] = true,
		["effects/surface_effects/airstrike_default"] = true,
		["effects/surface_effects/artillery_default"] = true,
		["effects/generated/wep_chemthrower_fire"] = true,
		["effects/generated/wep_chemthrower_fire_long"] = true,
		["effects/generated/wep_flamethrower_fire"] = true,
		["effects/generated/wep_flamethrower_fire_upgraded"] = true,
	}
	Application = { can_get = function(kind, name) return kind == "particles" and avail_fx[name] == true end }

	local mini_p = { name = "mini_player_24", comps = { character = {} } }
	local giant_p = { name = "giant_player_24", comps = { character = {} } }
	local mini_enemy = { name = "mini_enemy_24", comps = { enemy = {} } }
	local tox_u = { name = "tox_u", comps = { equipment = { wielder = mini_p } } }
	local tox_g = { name = "tox_g", comps = { equipment = { wielder = giant_p } } }
	local las_u = { name = "las_u", comps = { equipment = { wielder = mini_p } } }
	local las_g = { name = "las_g", comps = { equipment = { wielder = giant_p } } }
	local arc_u = { name = "arc_u", comps = { equipment = { wielder = mini_p } } }
	local arc_g = { name = "arc_g", comps = { equipment = { wielder = giant_p } } }
	local rep_u = { name = "rep_u", comps = { equipment = { wielder = mini_p } } }
	local rep_g = { name = "rep_g", comps = { equipment = { wielder = giant_p } } }
	local plas_u = { name = "plas_u", comps = { equipment = { wielder = mini_p } } }
	local drone_m = { name = "drone_m", _scale = v3m(1, 1, 1) }
	local drone_g = { name = "drone_g", _scale = v3m(1, 1, 1) }

	Unit = {
		alive = function(u) return u ~= nil end,
		set_local_scale = function(u, _, s) u._scale = s end,
		teleport_local_scale = function(u, _, s) u._scale = s end,
		num_actors = function() return 0 end,
	}
	EntityAux = {
		has_component = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] ~= nil end,
		state = function(u, c) return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil end,
	}
	local grs_seen_ranges = {}
	FirearmComponent = { update_masters = function() end, update_slaves = function() end }
	BeamweaponComponent = {
		update_masters = function() end,
		update_slaves = function(_, contexts)
			for u, ctx in pairs(contexts) do
				WeaponUtility.get_random_spread(v3m(0.23, 0, 1.5), v3m(0, 1, 0), 0, ctx.state.range, nil, false)
			end
		end,
	}
	FlameweaponComponent = { update_masters = function() end, update_slaves = function() end }
	ArcweaponComponent = { update_masters = function() end, update_slaves = function() end }
	HealbeamComponent = { update_masters = function() end, update_slaves = function() end }
	DroneComponent = { update_masters = function() end, update_slaves = function() end }
	local captured_arc_info = nil
	local moved_flame_scales = {}
	local orig_w24 = rawget(_G, "World")
	World = {
		move_particles = function(_, id, pos, rot, sc)
			moved_flame_scales[id] = sc
		end,
	}
	WeaponUtility = {
		get_random_spread = function(rso, dir, spread, range)
			grs_seen_ranges[#grs_seen_ranges + 1] = range
			return dir
		end,
		shoot_beam_callback = function() return function() end end,
		shoot_flame_callback = function(_, ctx)
			return function()
				World.move_particles(World, ctx.state.flame_particle, v3m(0, 0, 0), nil)
			end
		end,
		shoot_arc_callback = function(_, _, _, _, _, info)
			return function()
				captured_arc_info = {
					first = info.max_first_jump_distance,
					in_arc = info.max_jump_distance_inside_arc,
					out_arc = info.max_jump_distance_outside_arc,
				}
			end
		end,
		shoot_arc_shotgun_callback = function(_, _, _, _, _, info)
			return function()
				captured_arc_info = { first = info.max_first_jump_distance }
			end
		end,
	}
	local captured_melee = {}
	MeleeComponent = {
		update_slaves = function(_, contexts)
			for u, ctx in pairs(contexts) do
				captured_melee[u] = { radius = ctx.state.melee_info.radius, dist = ctx.state.melee_info.center_distance }
			end
		end,
	}
	local last_exp24 = nil
	ExplosionManager = {
		do_explosion = function(_, inst, pos, info)
			last_exp24 = info
		end,
	}

	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=0.4")
	CustomModifiersMod.scaled_units[mini_p] = 0.4
	CustomModifiersMod.scaled_units[giant_p] = 2.5
	CustomModifiersMod.scaled_units[mini_enemy] = 0.4
	CustomModifiersMod._exp_eff_avail = {}
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.tick(0.016)

	-- 24a: FlameweaponComponent (TOX-13 / FLAM-40) 双向等比例缩放：0.4x 缩射程到 3.6m + 切换 _close 短喷流 + 缩火滩 spawn_offset；2.5x 放大到 22.5m + _long
	local tox_st_m = {
		ray_source_offset = v3m(0.22, 0, 1.5),
		weapon_info = {
			min_range = 2, max_range = 9, range_increase_per_second = 60,
			flame_effect_name = "effects/generated/wep_chemthrower_fire",
			flame_effect_close_name = "effects/generated/wep_chemthrower_fire_close",
			area_effect = { spawn_offset = 9, spawn_max_distance_sqd = 2.25 },
		},
	}
	local tox_st_g = {
		ray_source_offset = v3m(0.22, 0, 1.5),
		weapon_info = {
			min_range = 2, max_range = 9, range_increase_per_second = 60,
			flame_effect_name = "effects/generated/wep_chemthrower_fire",
			flame_effect_close_name = "effects/generated/wep_chemthrower_fire_close",
			area_effect = { spawn_offset = 9, spawn_max_distance_sqd = 2.25 },
		},
	}
	FlameweaponComponent.update_slaves({}, { [tox_u] = { state = tox_st_m }, [tox_g] = { state = tox_st_g } }, 0.016)
	assert(math.abs(tox_st_m.weapon_info.max_range - 3.6) < 1e-4 and math.abs(tox_st_m.weapon_info.min_range - 0.8) < 1e-4,
		"0.4x mini TOX-13 must proportionally scale max_range=3.6 (got " .. tostring(tox_st_m.weapon_info.max_range) .. ")")
	assert(tox_st_m.weapon_info.flame_effect_name == "effects/generated/wep_chemthrower_fire"
		and tox_st_m.weapon_info.flame_effect_close_name == nil,
		"0.4x mini TOX-13 must keep visible wep_chemthrower_fire jet and clear _close to avoid invisible stream")
	assert(math.abs(tox_st_m.weapon_info.area_effect.spawn_offset - 3.6) < 1e-4,
		"0.4x flame area_effect.spawn_offset must scale to 3.6m")
	assert(math.abs(tox_st_g.weapon_info.max_range - 22.5) < 1e-4
		and tox_st_g.weapon_info.flame_effect_name == "effects/generated/wep_chemthrower_fire"
		and math.abs(tox_st_g.weapon_info.area_effect.spawn_offset - 22.5) < 1e-4,
		"2.5x giant TOX-13 must scale to 22.5m + keep original spray + 22.5m area_effect")
	tox_st_m.flame_particle = "pid_tox_m"
	tox_st_g.flame_particle = "pid_tox_g"
	WeaponUtility.shoot_flame_callback(tox_u, { state = tox_st_m })()
	WeaponUtility.shoot_flame_callback(tox_g, { state = tox_st_g })()
	assert(moved_flame_scales.pid_tox_m and math.abs(moved_flame_scales.pid_tox_m.x - 0.4) < 1e-4
		and moved_flame_scales.pid_tox_g and math.abs(moved_flame_scales.pid_tox_g.x - 2.5) < 1e-4,
		"shoot_flame_callback must pass emitter scale Vector3(s,s,s) to World.move_particles (0.4x and 2.5x)")

	-- 24b: BeamweaponComponent (LAS-12 短刀) 0.4x 缩射程到 4.0m，且 get_random_spread 收到原版 10.0m 防 -20.5° 打地；2.5x 放大到 25.0m
	local las_st_m = { ray_source_offset = v3m(0.23, 0, 1.5), range = 10 }
	local las_st_g = { ray_source_offset = v3m(0.23, 0, 1.5), range = 10 }
	grs_seen_ranges = {}
	BeamweaponComponent.update_slaves({}, { [las_u] = { state = las_st_m }, [las_g] = { state = las_st_g } }, 0.016)
	assert(math.abs(las_st_m.range - 4.0) < 1e-4, "0.4x mini LAS-12 must scale range to 4.0m (got " .. tostring(las_st_m.range) .. ")")
	assert(math.abs(las_st_g.range - 25.0) < 1e-4, "2.5x giant LAS-12 must grow range to 25.0m (got " .. tostring(las_st_g.range) .. ")")
	local saw_10, saw_25 = false, false
	for _, rv in ipairs(grs_seen_ranges) do
		if math.abs(rv - 10.0) < 1e-4 then saw_10 = true end
		if math.abs(rv - 25.0) < 1e-4 then saw_25 = true end
	end
	assert(saw_10 and saw_25, "0.4x mini LAS-12 get_random_spread must receive base range 10.0 to prevent floor pitch while casting 4.0m beam")

	-- 24c: ArcweaponComponent (AC-5 / AC-3) 双向等比例缩放（0.4x 缩小，2.5x 放大）
	local arc_st_m = { ray_source_offset = v3m(0.2, 0, 1.5), max_range_from_owner = 8, min_range_from_owner = 2 }
	local arc_st_g = { ray_source_offset = v3m(0.2, 0, 1.5), max_range_from_owner = 8, min_range_from_owner = 2 }
	ArcweaponComponent.update_slaves({}, { [arc_u] = { state = arc_st_m }, [arc_g] = { state = arc_st_g } }, 0.016)
	assert(math.abs(arc_st_m.max_range_from_owner - 3.2) < 1e-4 and math.abs(arc_st_m.min_range_from_owner - 0.8) < 1e-4,
		"0.4x mini AC-5 must scale range to 0.8..3.2m")
	assert(math.abs(arc_st_g.max_range_from_owner - 20.0) < 1e-4,
		"2.5x giant AC-5 must grow max_range_from_owner to 20m")
	local arc_info = { max_first_jump_distance = 15, max_jump_distance_inside_arc = 9, max_jump_distance_outside_arc = 3 }
	WeaponUtility.shoot_arc_callback(arc_u, {}, {}, nil, true, arc_info)()
	assert(captured_arc_info and math.abs(captured_arc_info.first - 6.0) < 1e-4 and math.abs(captured_arc_info.out_arc - 1.2) < 1e-4,
		"0.4x mini AC-3 jump distances must scale to 0.4x")
	WeaponUtility.shoot_arc_callback(arc_g, {}, {}, nil, true, arc_info)()
	assert(captured_arc_info and math.abs(captured_arc_info.first - 37.5) < 1e-4 and math.abs(captured_arc_info.out_arc - 7.5) < 1e-4,
		"2.5x giant AC-3 jump distances must grow 2.5x")

	-- 24d: MeleeComponent 双向等比例缩放（0.4x 潜兵与怪均缩到 0.4m，2.5x 放大到 2.5m）
	MeleeComponent.update_slaves({}, {
		[mini_p] = { state = { do_melee = true, wielder = mini_p, melee_info = { radius = 1.0, center_distance = 1.0 } } },
		[giant_p] = { state = { do_melee = true, wielder = giant_p, melee_info = { radius = 1.0, center_distance = 1.0 } } },
		[mini_enemy] = { state = { do_melee = true, wielder = mini_enemy, melee_info = { radius = 1.0, center_distance = 1.0 } } },
	}, 0.016)
	assert(math.abs(captured_melee[mini_p].radius - 0.4) < 1e-4, "0.4x mini player melee must scale to 0.4m radius")
	assert(math.abs(captured_melee[giant_p].radius - 2.5) < 1e-4, "2.5x giant player melee must grow to 2.5m radius")
	assert(math.abs(captured_melee[mini_enemy].radius - 0.4) < 1e-4, "0.4x mini enemy melee must scale to 0.4m radius")

	-- 24d2: HealbeamComponent (REP-80 维修工具) & DroneComponent (天使/护卫犬) 双向等比例缩放
	local rep_st_m = { weapon_info = { range = 12 } }
	local rep_st_g = { weapon_info = { range = 12 } }
	HealbeamComponent.update_masters({}, { [rep_u] = { state = rep_st_m }, [rep_g] = { state = rep_st_g } }, 0.016)
	assert(math.abs(rep_st_m.weapon_info.range - 4.8) < 1e-4 and math.abs(rep_st_g.weapon_info.range - 30.0) < 1e-4,
		"REP-80 HealbeamComponent range must scale proportionally (0.4x=4.8m, 2.5x=30m)")
	local dr_st_m = { owner_unit = mini_p, check_for_target_radius = 10 }
	local dr_st_g = { owner_unit = giant_p, check_for_target_radius = 10 }
	DroneComponent.update_masters({}, { [drone_m] = { state = dr_st_m }, [drone_g] = { state = dr_st_g } }, 0.016)
	DroneComponent.update_slaves({}, { [drone_m] = { state = dr_st_m }, [drone_g] = { state = dr_st_g } }, 0.016)
	assert(math.abs(dr_st_m.check_for_target_radius - 4.0) < 1e-4 and math.abs(dr_st_g.check_for_target_radius - 25.0) < 1e-4
		and math.abs(drone_m._scale.x - 0.4) < 1e-4 and math.abs(drone_g._scale.x - 2.5) < 1e-4,
		"DroneComponent must scale both check_for_target_radius and drone unit visual size proportionally")

	-- 24e: ExplosionManager center_radius==0 保护（CR-9 / PLAS-1 / EAT-17 / RL-112 绝不能被 clamp 抬成 0.2m 吃 center_power=0）
	ExplosionManager.do_explosion({}, plas_u, v3m(0, 0, 0), { blast_radius = 2.0, blast_power = 150, center_radius = 0, center_power = 0 }, plas_u, mini_p)
	assert(last_exp24 and last_exp24.center_radius == 0 and math.abs(last_exp24.blast_radius - 0.8) < 1e-4,
		"center_radius==0 explosive must stay 0 instead of clamping to 0.2 (got " .. tostring(last_exp24 and last_exp24.center_radius) .. ")")

	-- 24f: 爆炸火球视觉分档替换（0.4x 迷你 GL-21/MLS-4X 换用小爆特效，2.5x 巨人升级为大爆特效；烟雾/等离子特效保持原样）
	ExplosionManager.do_explosion({}, plas_u, v3m(0, 0, 0),
		{ blast_radius = 3.5, center_radius = 2.5, effect = "effects/wep_impactgrenade_explosion" }, plas_u, mini_p)
	assert(last_exp24 and last_exp24.effect == "effects/surface_effects/explosive_deflected",
		"0.4x mini GL-21 explosion should downgrade to smaller particle effect, got " .. tostring(last_exp24 and last_exp24.effect))
	ExplosionManager.do_explosion({}, plas_u, v3m(0, 0, 0),
		{ blast_radius = 2.5, center_radius = 1.0, effect = "effects/generated/explosive_missile_anti_tank" }, plas_u, mini_p)
	assert(last_exp24 and last_exp24.effect == "effects/surface_effects/explosive_deflected",
		"0.4x mini MLS-4X explosion should downgrade to smaller particle effect, got " .. tostring(last_exp24 and last_exp24.effect))
	ExplosionManager.do_explosion({}, plas_u, v3m(0, 0, 0),
		{ blast_radius = 2.0, center_radius = 0, effect = "effects/generated/wep_plasma_explosion_01" }, plas_u, mini_p)
	assert(last_exp24 and last_exp24.effect == "effects/generated/wep_plasma_explosion_01",
		"plasma explosion effect must stay untouched")
	local giant_gl = { name = "giant_gl", comps = { equipment = { wielder = giant_p } } }
	ExplosionManager.do_explosion({}, giant_gl, v3m(0, 0, 0),
		{ blast_radius = 3.5, center_radius = 2.5, effect = "effects/wep_impactgrenade_explosion" }, giant_gl, giant_p)
	assert(last_exp24 and last_exp24.effect == "effects/surface_effects/artillery_default",
		"2.5x giant GL-21 (8.75m) should upgrade to artillery_default, got " .. tostring(last_exp24 and last_exp24.effect))
	ExplosionManager.do_explosion({}, giant_gl, v3m(0, 0, 0),
		{ blast_radius = 2.5, center_radius = 1.0, effect = "effects/generated/explosive_missile_anti_tank" }, giant_gl, giant_p)
	assert(last_exp24 and last_exp24.effect == "effects/surface_effects/airstrike_default",
		"2.5x giant MLS-4X (6.25m) should upgrade to airstrike_default, got " .. tostring(last_exp24 and last_exp24.effect))

	-- 24g: 跨模块防双重缩放回归（模拟 better_perks.lua 浅拷贝已缩放的 FlameweaponComponent.weapon_info 与重设 BeamweaponComponent.range）
	local function shallow_copy_24(t)
		local o = {}
		for k, v in pairs(t) do o[k] = v end
		return o
	end
	local fl40_u = { name = "fl40_u", comps = { equipment = { wielder = mini_p } } }
	local fl40_st = {
		ray_source_offset = v3m(0.22, 0, 1.5),
		weapon_info = {
			min_range = 2, max_range = 10, range_increase_per_second = 60,
			flame_effect_name = "effects/generated/wep_flamethrower_fire_upgraded",
			flame_effect_close_name = "effects/generated/wep_flamethrower_fire_close",
			area_effect = { spawn_offset = 9, spawn_max_distance_sqd = 2.25 },
		},
	}
	FlameweaponComponent.update_slaves({}, { [fl40_u] = { state = fl40_st } }, 0.016)
	assert(math.abs(fl40_st.weapon_info.max_range - 4.0) < 1e-4 and math.abs(fl40_st.weapon_info.area_effect.spawn_offset - 3.6) < 1e-4,
		"0.4x FLAM-40 initial scale expected 4.0m / 3.6m")
	assert(fl40_st.weapon_info.flame_effect_name == "effects/generated/wep_flamethrower_fire_upgraded"
		and fl40_st.weapon_info.flame_effect_close_name == nil,
		"0.4x FLAM-40 must keep visible upgraded jet and clear _close")
	assert(fl40_st.weapon_info._hb_wsc_base and math.abs(fl40_st.weapon_info._hb_wsc_base.max_range - 10.0) < 1e-4,
		"scaled weapon_info must expose unscaled _hb_wsc_base for better_perks")
	-- 模拟未修复的第三方 mod 直接浅拷贝已缩放的 fl40_st.weapon_info 写回（且位于 0.25s 节流窗内）
	local bp_copy = shallow_copy_24(fl40_st.weapon_info)
	fl40_st.weapon_info = bp_copy
	FlameweaponComponent.update_slaves({}, { [fl40_u] = { state = fl40_st } }, 0.016)
	assert(math.abs(fl40_st.weapon_info.max_range - 4.0) < 1e-4 and math.abs(fl40_st.weapon_info.area_effect.spawn_offset - 3.6) < 1e-4,
		"shallow-copied scaled weapon_info must NOT double-scale to 0.16x (1.6m/1.44m), got max_range="
		.. tostring(fl40_st.weapon_info.max_range) .. " spawn_offset=" .. tostring(fl40_st.weapon_info.area_effect.spawn_offset))
	-- 模拟第三方 mod 浅拷贝并在其上叠加 1.5x 激光瞄准倍率，不应变成 0.4*1.5*0.4=0.24x，应为 10*1.5*0.4=6.0m
	local bp_laser_copy = shallow_copy_24(fl40_st.weapon_info)
	bp_laser_copy.max_range = bp_laser_copy.max_range * 1.5
	fl40_st.weapon_info = bp_laser_copy
	FlameweaponComponent.update_slaves({}, { [fl40_u] = { state = fl40_st } }, 0.016)
	assert(math.abs(fl40_st.weapon_info.max_range - 6.0) < 1e-4 and math.abs(fl40_st.weapon_info.area_effect.spawn_offset - 3.6) < 1e-4,
		"shallow-copied + 1.5x lasersight must keep 6.0m / 3.6m without double-scaling, got " .. tostring(fl40_st.weapon_info.max_range))
	-- 模拟 better_perks 从 CustomModifiersMod.wsc 读取 LAS-12 原版 range=10 并叠加 1.5x 激光瞄准 -> 0.4x 应立刻收敛为 6.0m
	local wrec_las = CustomModifiersMod.wsc[las_st_m]
	assert(wrec_las and wrec_las.range and math.abs(wrec_las.range.base - 10.0) < 1e-4,
		"BeamweaponComponent wsc.range.base must expose unscaled 10.0m for better_perks")
	las_st_m.range = wrec_las.range.base * 1.5
	BeamweaponComponent.update_slaves({}, { [las_u] = { state = las_st_m } }, 0.016)
	assert(math.abs(las_st_m.range - 6.0) < 1e-4,
		"0.4x LAS-12 with 1.5x lasersight must converge immediately to 6.0m (got " .. tostring(las_st_m.range) .. ")")
	-- 关闭体型缩放后（角色回到 1.0x，scaled_units 清空）应还原为干净未缩放的 15.0m / 9.0m（且不含 _hb_wsc_s 脏标记）
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.scaled_units[mini_p] = nil
	FlameweaponComponent.update_slaves({}, { [fl40_u] = { state = fl40_st } }, 0.016)
	assert(math.abs(fl40_st.weapon_info.max_range - 15.0) < 1e-4
		and math.abs(fl40_st.weapon_info.area_effect.spawn_offset - 9.0) < 1e-4
		and fl40_st.weapon_info._hb_wsc_s == nil
		and fl40_st.weapon_info.flame_effect_name == "effects/generated/wep_flamethrower_fire_upgraded"
		and fl40_st.weapon_info.flame_effect_close_name == "effects/generated/wep_flamethrower_fire_close",
		"resetting scale must restore clean unscaled weapon_info with original flame_effect_name and close_name")

	-- 24h: 丢弃的三号位武器与背包按最后丢弃者体型缩放（小丢=0.4x、大捡再丢=2.5x、1.0x队友丢=原版；客机/回放背包近距对称）
	local norm_p = { name = "norm_player_24", pos = v3m(50, 50, 0), comps = { character = {} }, owner = "p_norm" }
	mini_p.pos, mini_p.owner = v3m(10, 10, 0), "p_mini"
	giant_p.pos, giant_p.owner = v3m(30, 30, 0), "p_giant"
	Unit.world_position = function(u) return u.pos or v3m(0, 0, 0) end
	Unit.num_scene_graph_items = function() return 2 end
	Unit.scene_graph_parent = function(_, i) return i == 1 and 0 or -1 end
	Unit.local_scale = function(u, i) return (u._node_scales and u._node_scales[i]) or v3m(1, 1, 1) end
	Unit.set_local_scale = function(u, i, s) u._node_scales = u._node_scales or {}; u._node_scales[i] = s; if i == 0 then u._scale = s end end
	EntityAux.owner = function(u) return u.owner end
	local dropped_pk_m = { name = "pk_wep_mini", pos = v3m(11, 10, 0), owner = "p_mini" }
	local dropped_pk_g = { name = "pk_wep_giant", pos = v3m(31, 30, 0), owner = "p_giant" }
	local dropped_pk_n = { name = "pk_wep_norm", pos = v3m(51, 50, 0), owner = "p_norm" }
	local next_drop_unit = nil
	local fake_spawner = { spawn_entity = function() return next_drop_unit end }
	InventoryComponent = {
		entity_spawner = fake_spawner,
		drop_weapon = function(self, u, ctx, slot) self.entity_spawner:spawn_entity("equipment/wep_flamethrower_01_pickup") end,
		drop_backpack = function(self, u, ctx) self.entity_spawner:spawn_entity("equipment/bp_jetpack_pickup") end,
	}
	WeaponPickupComponent = { update_slaves = function() end }
	BackpackPickupComponent = { update_slaves = function() end }
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.scaled_units[mini_p] = 0.4
	CustomModifiersMod.scaled_units[giant_p] = 2.5
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.tick(0.016)
	-- 主控端：小体型丢三号位 -> 0.4x；大体型捡后再丢 -> 2.5x；正常 1.0x 队友丢 -> 保持 1.0x
	next_drop_unit = dropped_pk_m
	InventoryComponent:drop_weapon(mini_p, {}, "support_weapon")
	next_drop_unit = dropped_pk_g
	InventoryComponent:drop_weapon(giant_p, {}, "support_weapon")
	next_drop_unit = dropped_pk_n
	InventoryComponent:drop_weapon(norm_p, {}, "support_weapon")
	WeaponPickupComponent.update_slaves({}, {
		[dropped_pk_m] = { state = { enabled = true } },
		[dropped_pk_g] = { state = { enabled = true } },
		[dropped_pk_n] = { state = { enabled = true } },
	}, 0.016)
	assert(dropped_pk_m._node_scales and math.abs(dropped_pk_m._node_scales[1].x - 0.4) < 1e-4,
		"0.4x mini dropped support weapon pickup must scale to 0.4x")
	assert(dropped_pk_g._node_scales and math.abs(dropped_pk_g._node_scales[1].x - 2.5) < 1e-4,
		"2.5x giant dropped support weapon pickup must scale to 2.5x")
	assert(dropped_pk_n._node_scales == nil,
		"1.0x normal teammate dropped weapon pickup must stay 1.0x")
	-- 客机/回放端（未走本地 drop_backpack）：按丢弃者匹配背包拾取物缩放
	local remote_bp_m = { name = "bp_mini", pos = v3m(11, 10, 0), owner = "p_mini" }
	local remote_bp_g = { name = "bp_giant", pos = v3m(31, 30, 0), owner = "p_giant" }
	BackpackPickupComponent.update_slaves({}, {
		[remote_bp_m] = { state = { enabled = true } },
		[remote_bp_g] = { state = { enabled = true } },
	}, 0.016)
	assert(remote_bp_m._node_scales and math.abs(remote_bp_m._node_scales[1].x - 0.4) < 1e-4
		and remote_bp_g._node_scales and math.abs(remote_bp_g._node_scales[1].x - 2.5) < 1e-4,
		"remote/replay dropped backpack pickups must match dropper scale (0.4x and 2.5x)")

	Application = orig_app
	World = orig_w24
	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit, EntityAux, Vector3, Vector3Aux = orig_u, orig_ea, orig_v3, orig_v3a
	FirearmComponent, BeamweaponComponent, FlameweaponComponent, ArcweaponComponent = orig_fc, orig_bw, orig_fw, orig_aw
	HealbeamComponent, DroneComponent = orig_hb, orig_dr
	WeaponUtility, MeleeComponent, ExplosionManager = orig_wu, orig_mlc, orig_exm
	InventoryComponent, WeaponPickupComponent, BackpackPickupComponent = orig_invc, orig_wpk, orig_bpk
end

-- ============================================================================
-- 25. 非 Unit 表/死 Unit 防 C++ Unit.get_data 闪退 + _exp_particle_wrap 无尾随 nil 透传
-- ============================================================================
do
	local orig_u, orig_lsm = rawget(_G, "Unit"), rawget(_G, "LuaSettingsManager")
	local lsm_called = 0
	local dead_unit = { alive = false }
	local fake_state_tbl = { entity_manager = {}, world_proxy = {}, is_server = true }
	Unit = {
		alive = function(u)
			if u == fake_state_tbl then
				error("Unit.alive must not be called on StateGame table")
			end
			return type(u) == "table" and u.alive == true
		end,
	}
	LuaSettingsManager = {
		get_settings_by_unit = function(self, u)
			lsm_called = lsm_called + 1
			assert(type(u) == "table" and u.alive == true and u ~= fake_state_tbl,
				"LuaSettingsManager:get_settings_by_unit must never receive dead unit or StateGame table")
			return { heavy = true }
		end,
	}
	assert(CustomModifiersMod.is_heavy_enemy(fake_state_tbl) == false, "is_heavy_enemy(StateGame) must return false")
	assert(CustomModifiersMod.is_heavy_enemy(dead_unit) == false, "is_heavy_enemy(dead_unit) must return false")
	assert(lsm_called == 0, "get_enemy_settings must guard unit_alive before calling LuaSettingsManager:get_settings_by_unit")
	local live_heavy = { alive = true }
	assert(CustomModifiersMod.is_heavy_enemy(live_heavy) == true and lsm_called == 1,
		"is_heavy_enemy(live_heavy) must still query LuaSettingsManager normally")

	-- 验证 G._exp_particle_wrap 回退透传不补尾随 nil
	assert(type(CustomModifiersMod._exp_particle_wrap) == "function", "_exp_particle_wrap must be installed")
	local prev_orig, prev_eff = CustomModifiersMod._exp_p_orig, CustomModifiersMod._exp_p_eff
	local last_argc = -1
	CustomModifiersMod._exp_p_orig = function(...)
		last_argc = select("#", ...)
		return 77
	end
	CustomModifiersMod._exp_p_eff = "effects/some_other_effect"
	local r_id = CustomModifiersMod._exp_particle_wrap({}, "effects/fallback_only", { x = 1, y = 2, z = 0 })
	assert(r_id == 77 and last_argc == 3,
		"_exp_particle_wrap fallback must forward exact 3 args without trailing nil (got " .. tostring(last_argc) .. ")")
	CustomModifiersMod._exp_p_orig, CustomModifiersMod._exp_p_eff = prev_orig, prev_eff

	Unit, LuaSettingsManager = orig_u, orig_lsm
end

-- ============================================================================
-- 26. 2026-12-18 线上 Bug 专项回归：
--     26A) 0.4× EXO-48/51 机甲原生负 rso.z(-1.5) 不被强改 +0.2 向下打地 & 2.5× 车顶炮塔还原原版 base.z 防上飘
--     26B) 缩放载具炸毁时存活弹射乘员绝不当尸体锁进虚空 45s，已阵亡乘员正常走飞尸
--     26C) _is_in_spawn_cutscene 排除跳包/上车插值，彻底根治 2.5×「随地大小变」且保留出舱防穿模与回放 Seek 清理
-- ============================================================================
do
	local orig_u = rawget(_G, "Unit")
	local orig_ea = rawget(_G, "EntityAux")
	local orig_v3 = rawget(_G, "Vector3")
	local orig_v3a = rawget(_G, "Vector3Aux")
	local orig_w = rawget(_G, "World")
	local orig_fc = rawget(_G, "FirearmComponent")
	local orig_wu = rawget(_G, "WeaponUtility")
	local orig_q = rawget(_G, "Quaternion")

	local function mkv3(x, y, z)
		return { x = x or 0, y = y or 0, z = z or 0 }
	end
	Vector3 = mkv3
	Vector3Aux = {
		unbox = function(b) return mkv3(b.x, b.y, b.z) end,
		box = function(dst, v)
			dst = dst or {}
			dst.x, dst.y, dst.z = v.x, v.y, v.z
			return dst
		end,
	}
	Quaternion = {
		from_yaw_pitch_roll = function(y, p, r) return { y = y, p = p, r = r } end,
		forward = function() return mkv3(1, 0, 0) end,
	}

	-- ---- 26A: EXO-48 0.4x / HAV 2.5x / 未缩放 EXO-48 1.0x ----
	local exo_mini = { name = "exo48_mini", alive = true, pos = mkv3(0, 0, 0), scale = mkv3(0.4, 0.4, 0.4) }
	local exo_arm = { name = "exo48_arm_l", alive = true, pos = mkv3(0, 0, 0.8), scale = mkv3(1, 1, 1) }
	local hav_giant = { name = "hav_giant", alive = true, pos = mkv3(20, 0, 0), scale = mkv3(2.5, 2.5, 2.5) }
	local hav_turret = { name = "hav_turret", alive = true, pos = mkv3(20, 0, 3.75), scale = mkv3(1, 1, 1) }
	local exo_vanilla = { name = "exo48_1x", alive = true, pos = mkv3(40, 0, 0), scale = mkv3(1, 1, 1) }
	local exo_vanilla_arm = { name = "exo48_1x_arm", alive = true, pos = mkv3(40, 0, 2.0), scale = mkv3(1, 1, 1) }

	local unlinked = {}
	World = {
		unlink_unit = function(w, u) unlinked[u] = (unlinked[u] or 0) + 1 end,
		update_unit = function() end,
	}
	Unit = {
		alive = function(u) return type(u) == "table" and u.alive == true end,
		world_position = function(u, n) return (u and u.pos) or mkv3(0, 0, 0) end,
		world_rotation = function() return {} end,
		local_scale = function(u, n) return (u and u.scale) or mkv3(1, 1, 1) end,
		world_scale = function(u, n) return (u and u.scale) or mkv3(1, 1, 1) end,
		teleport_local_scale = function(u, n, v) u.scale = mkv3(v.x, v.y, v.z) end,
		set_local_scale = function(u, n, v) u.scale = mkv3(v.x, v.y, v.z) end,
		set_local_position = function(u, n, v) u.pos = mkv3(v.x, v.y, v.z) end,
		set_local_rotation = function() end,
		num_actors = function() return 0 end,
		actor = function() return nil end,
		has_animation_state_machine = function() return false end,
		animation_event = function() end,
	}

	local sw_attach = {
		[exo_arm] = { attached_to_unit = exo_mini },
		[hav_turret] = { attached_to_unit = hav_giant },
		[exo_vanilla_arm] = { attached_to_unit = exo_vanilla },
	}
	local comp_states = {}
	local comp_masters = {}
	EntityAux = {
		has_component = function(u, c)
			if c == "stationary_weapon" then return sw_attach[u] ~= nil end
			return comp_states[u] ~= nil and comp_states[u][c] ~= nil
		end,
		state = function(u, c)
			if c == "stationary_weapon" then return sw_attach[u] end
			return comp_states[u] and comp_states[u][c] or nil
		end,
		state_master = function(u, c)
			return comp_masters[u] and comp_masters[u][c] or nil
		end,
	}

	local seen_grs_z = {}
	WeaponUtility = {
		get_random_spread = function(rso, dir, spread, range, up, fixed)
			seen_grs_z[#seen_grs_z + 1] = rso.z
			return dir
		end,
		shoot_beam_callback = function(w, ctx) return function() end end,
		shoot_arc_callback = function(w, ctx) return function() end end,
	}
	FirearmComponent = {
		update_masters = function(self, contexts, dt, a1)
			for u, ctx in pairs(contexts) do
				local rso = Vector3Aux.unbox(ctx.state.ray_source_offset)
				WeaponUtility.get_random_spread(rso, mkv3(1, 0, 0), 0, 20, nil, false)
			end
		end,
		update_slaves = function() end,
	}

	CustomModifiersMod.reset_session()
	CustomModifiersMod._all_hooks_done = false
	CustomModifiersMod.apply_mods("p_scale_on=1;p_scale=0.4")
	CustomModifiersMod.tick(0.016)
	CustomModifiersMod.scaled_vehicles[exo_mini] = 0.4
	CustomModifiersMod.scaled_vehicles[hav_giant] = 2.5

	-- 0.4x EXO-48 arm: vanilla rso=(0, 2, -1.5), rel_z=0.8 -> dz=-1.2 -> oz=-0.3 (ray_from.z = 0.8-0.3 = +0.5m above ground!),
	-- and get_random_spread MUST receive vanilla -1.5 (NOT +0.2!)
	local st_exo_mini = { ray_source_offset = { x = 0, y = 2, z = -1.5 } }
	seen_grs_z = {}
	FirearmComponent:update_masters({ [exo_arm] = { state = st_exo_mini } }, 0.016, nil)
	assert(math.abs(st_exo_mini.ray_source_offset.z - (-0.3)) < 1e-3,
		"26A: 0.4x EXO-48 ray_source_offset.z expected -0.3 (keeping ray_from above ground), got " .. tostring(st_exo_mini.ray_source_offset.z))
	assert(#seen_grs_z == 1 and math.abs(seen_grs_z[1] - (-1.5)) < 1e-3,
		"26A: 0.4x EXO-48 get_random_spread must receive vanilla rso.z=-1.5 (not +0.2!), got " .. tostring(seen_grs_z[1]))

	-- 2.5x HAV roof turret: vanilla rso=(0, 1, +0.5), rel_z=3.75 -> dz=+2.25 -> oz=-1.75 (ray_from.z = 3.75-1.75 = 2.0m),
	-- and get_random_spread MUST receive vanilla +0.5 (not -1.75 shooting skyward!)
	local st_hav_giant = { ray_source_offset = { x = 0, y = 1, z = 0.5 } }
	seen_grs_z = {}
	FirearmComponent:update_masters({ [hav_turret] = { state = st_hav_giant } }, 0.016, nil)
	assert(math.abs(st_hav_giant.ray_source_offset.z - (-1.75)) < 1e-3,
		"26A: 2.5x HAV turret ray_source_offset.z expected -1.75, got " .. tostring(st_hav_giant.ray_source_offset.z))
	assert(#seen_grs_z == 1 and math.abs(seen_grs_z[1] - 0.5) < 1e-3,
		"26A: 2.5x HAV turret get_random_spread must restore vanilla rso.z=+0.5, got " .. tostring(seen_grs_z[1]))

	-- 1.0x unscaled EXO-48 firing while scaled vehicles exist: untouched vanilla -1.5
	local st_exo_1x = { ray_source_offset = { x = 0, y = 2, z = -1.5 } }
	seen_grs_z = {}
	FirearmComponent:update_masters({ [exo_vanilla_arm] = { state = st_exo_1x } }, 0.016, nil)
	assert(math.abs(st_exo_1x.ray_source_offset.z - (-1.5)) < 1e-3 and #seen_grs_z == 1 and math.abs(seen_grs_z[1] - (-1.5)) < 1e-3,
		"26A: 1.0x unscaled EXO-48 must keep vanilla -1.5 even with scaled vehicles on map")

	-- ---- 26B: Scaled vehicle death with alive vs dead occupants ----
	local p_alive = { name = "occupant_alive", alive = true, pos = mkv3(5, 5, 0.5), scale = mkv3(0.4, 0.4, 0.4) }
	local p_dead = { name = "occupant_dead", alive = true, pos = mkv3(5, 6, 0.5), scale = mkv3(0.4, 0.4, 0.4) }
	local veh_boom = { name = "hav_boom", alive = true, pos = mkv3(5, 5, 0), scale = mkv3(0.4, 0.4, 0.4) }
	comp_states[p_alive] = { character = { is_seated = true }, health = { is_dead = false, hitpoints = 100, constitution = -25 } }
	comp_states[p_dead] = { character = { is_seated = true }, health = { is_dead = true, hitpoints = -30, constitution = -25 } }
	comp_states[veh_boom] = { seat = { seated_units = { p_alive, p_dead } } }
	CustomModifiersMod.scaled_vehicles[veh_boom] = 0.4
	CustomModifiersMod.scaled_units[p_alive] = 0.4
	CustomModifiersMod.scaled_units[p_dead] = 0.4
	CustomModifiersMod._ever_scaled_ragdoll_guard[p_alive] = true
	CustomModifiersMod._ever_scaled_ragdoll_guard[p_dead] = true

	unlinked = {}
	local wp_fake = { get_world = function() return {} end }
	CustomModifiersMod._reset_vehicle_scale_for_death(veh_boom, wp_fake, true)
	assert(CustomModifiersMod._flying_corpses[p_alive] == nil and CustomModifiersMod.ragdoll_units[p_alive] ~= true,
		"26B: alive vehicle occupant must NOT be launched into _flying_corpses or marked ragdoll_units")
	assert((unlinked[p_alive] or 0) >= 1, "26B: alive vehicle occupant must be cleanly unlinked from dying vehicle")
	assert(CustomModifiersMod._flying_corpses[p_dead] ~= nil and CustomModifiersMod.ragdoll_units[p_dead] == true,
		"26B: genuinely dead vehicle occupant must still use safe flying corpse")

	-- 纵深防误锁：活人在 _flying_corpses 中超过 0.2s 必须被 _step_flying_corpses 立即释放
	CustomModifiersMod._flying_corpses[p_alive] = { x = 500, y = 500, z = 0, vx = 0, vy = 0, vz = 0, age = 0.5, landed = true }
	CustomModifiersMod._flying_corpse_n = (CustomModifiersMod._flying_corpse_n or 0) + 1
	CustomModifiersMod.ragdoll_units[p_alive] = true
	CustomModifiersMod._step_flying_corpses(0.016)
	assert(CustomModifiersMod._flying_corpses[p_alive] == nil and CustomModifiersMod.ragdoll_units[p_alive] == nil,
		"26B: _step_flying_corpses must auto-release any living unit instead of locking for 45s")

	-- ---- 26C: _is_in_spawn_cutscene excludes Jump Pack & vehicle entry interpolation ----
	local p_local = { name = "local_jumper", alive = true }
	comp_states[p_local] = { character = { has_spawned = true, collision_enabled = false, is_seated = false }, health = { is_dead = false, is_downed = false, is_dodging = false } }
	comp_masters[p_local] = { character = { current_state = { name = "CharacterStateCutscene" } } }
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_local) == true, "26C: local CharacterStateCutscene -> true")
	comp_masters[p_local].character.current_state.name = "CharacterStateJump"
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_local) == false, "26C: local CharacterStateJump (collision_enabled=false) -> false")

	local p_remote = { name = "remote_jumper", alive = true }
	comp_states[p_remote] = { character = { has_spawned = false, collision_enabled = false, is_seated = false }, health = { is_dead = false, is_downed = false, is_dodging = false } }
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_remote) == true, "26C: remote has_spawned=false -> true")
	comp_states[p_remote].character.has_spawned = true
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_remote) == true, "26C: remote pod exit (first collision_enabled=false) -> true")
	comp_states[p_remote].character.collision_enabled = true
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_remote) == false, "26C: remote on ground (collision_enabled=true) -> false & latches done")
	comp_states[p_remote].character.collision_enabled = false
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_remote) == false, "26C: remote Jump Pack after spawn -> false (no shrink to 1.0x!)")

	local p_enter = { name = "remote_enter_veh", alive = true }
	comp_states[p_enter] = { character = { has_spawned = true, collision_enabled = false, is_seated = false, enter_vehicle_interpolation = { t = 0.2 } }, health = { is_dead = false } }
	assert(CustomModifiersMod._is_in_spawn_cutscene(p_enter) == false, "26C: enter_vehicle_interpolation -> false (no shrink to 1.0x!)")

	CustomModifiersMod.clear_replay_unit_caches()
	assert(next(CustomModifiersMod._spawn_cutscene_done) == nil, "26C: clear_replay_unit_caches clears _spawn_cutscene_done for Seek")

	CustomModifiersMod.apply_mods("reset")
	CustomModifiersMod.reset_session()
	Unit, EntityAux, Vector3, Vector3Aux, World = orig_u, orig_ea, orig_v3, orig_v3a, orig_w
	FirearmComponent, WeaponUtility, Quaternion = orig_fc, orig_wu, orig_q
end

print("PASS: custom_modifiers_check.lua (with SafeSpawn/SafeExplosion/VIP+Guards+Bindings/ECA-v3/StratCheck/RemoteRagdollScale/AliveCapeScale/SoulSwapHud/ObjectiveSwap/ScaleIsolation/DownedSyncSwap/GiantDeathRespawn/DeferredRagdoll/GiantSweepDetector/GiantHellpod/RedGreenStratScale/VehicleScaleAndCrashGuard/GrenadeTurretAndJumpFix/SingleRoundAutoReload/NoSlideAndRespawnGuard/MiniScaleWeaponsAndZeroCenterRadius/NonUnitCrashGuard/Exo48RsoAndAliveVehEjectAndJumpScaleFix)")
