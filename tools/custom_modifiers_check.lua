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
assert(tw2 and tw2.ghost_town == 1.0, "flash_night override failed")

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
	local valid_strats = {}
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

print("PASS: custom_modifiers_check.lua (with SafeSpawn/SafeExplosion/VIP+Guards+Bindings/ECA-v3/StratCheck/RemoteRagdollScale)")
