-- 离线校验：netplay.lua 回放专用高频基础层钩子「按需装卸」（2026-12-10 性能，第 8 项）
-- 用法（仓库根目录）：luajit.exe tools/replay_hooks_check.lua [mod/src/netplay.lua]
-- 校验：
--   1. 加载后 GameSession.* / EntityAux.owned 等 / GameObjectFieldsReplicator.read|write_fields /
--      NetworkRouter.transmit_* / Unit.level / Unit.flow_event 全部是原版函数（平时零额外开销）；
--   2. R.install_replay_hooks() 装上后按回放语义转发 / 拦截；重复装不叠层；
--   3. 走真正的 cleanup_replay_state（经游戏 shutdown 钩子触发）后全部成对还原为原版函数；
--   4. WorldManager 每帧对账：直接改 R.active 也会补装 / 补卸；
--   5. 期间被别的脚本包在外层的钩子：摘不掉的留在链里原样直通，其余照常还原，下次再装不重复包。
if jit and jit.off then jit.off() end

local NETPLAY_PATH = arg[1] or "mod/src/netplay.lua"
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

-- ---------------------------------------------------------------- 假引擎
local calls = {}
local function rec(name) return function(...) calls[#calls + 1] = name; return "orig:" .. name end end

local GS_METHODS = {
	"in_session", "game_session_host", "other_peers", "synchronized_peers", "peers",
	"host_error", "broken_connection", "wants_to_leave", "leave", "shutdown_game_session_host",
	"make_game_session_host", "game_object_exists", "game_object_type", "game_object_is_type",
	"game_object_owned", "game_object_owner", "objects_owned_by",
	"game_object_field", "game_object_field_batched",
	"set_game_object_field", "create_game_object", "destroy_game_object", "migrate_game_object",
}
GameSession = {}
for _, m in ipairs(GS_METHODS) do GameSession[m] = rec("gs." .. m) end
EntityAux = {
	owned = rec("ea.owned"), owned_go_id = rec("ea.owned_go_id"),
	owner = rec("ea.owner"), owner_go_id = rec("ea.owner_go_id"),
	go_id = function(u) return 42 end,
	set_network_session = function() end,
}
GameObjectFieldsReplicator = { read_fields = rec("gofr.read"), write_fields = rec("gofr.write") }
NetworkRouter = {}
local TX = { "transmit_to_all", "transmit_to_all_others", "transmit_to_all_others_except", "transmit_to", "transmit_to_specified" }
for _, m in ipairs(TX) do NetworkRouter[m] = rec("nr." .. m) end
PredictionUtility = {
	is_health_authoritative = function() calls[#calls + 1] = "pu.health"; return true end,
	is_shield_authoritative = function() calls[#calls + 1] = "pu.shield"; return true end,
	is_status_authoritative = function() calls[#calls + 1] = "pu.status"; return true end,
	interp_position = function(t, l, dt, k) calls[#calls + 1] = "pu.ipos:" .. tostring(k); return k end,
	interp_normalized_rotation_angle = function(t, l, dt, k) calls[#calls + 1] = "pu.irot:" .. tostring(k); return k end,
}
FirearmComponent = {
	rpc_firearm_reload = rec("fc.reload"),
	rpc_firearm_reload_abort = rec("fc.abort"),
	rpc_firearm_reload_assisted_done = rec("fc.assist"),
	update_slaves = rec("fc.upd"),
}
LauncherComponent = {
	rpc_firearm_reload = rec("lc.reload"),
	rpc_firearm_reload_assisted_done = rec("lc.assist"),
	update_slaves = rec("lc.upd"),
}
BeamweaponComponent = {
	rpc_firearm_reload = rec("bc.reload"),
	rpc_firearm_reload_abort = rec("bc.abort"),
	update_slaves = function(self, entities, dt)
		calls[#calls + 1] = "bc.upd"
		if type(entities) == "table" then
			for _, ext in pairs(entities) do
				local st = ext and ext.state
				if st and type(st.reload_time) == "number" and st.reload_time >= 0 then
					st.reload_time = st.reload_time - (dt or 0)
					if st.reload_time < 0 then st.reload_time = -1 end
				end
			end
		end
	end,
}
FlameweaponComponent = {
	rpc_firearm_reload = rec("flc.reload"),
	rpc_firearm_reload_assisted_done = rec("flc.assist"),
	update_slaves = rec("flc.upd"),
}
NavMeshMoverComponent = {
	update_predictors = rec("nmm.upd_pred"),
}
ShieldComponent = {
	command_slave = rec("sc.cmd_slave"),
}
EnemyComponent = {
	remove_slave = rec("ec.remove_slave"),
	handle_shoot_event = rec("ec.handle_shoot"),
}
CharacterComponent = {
	rpc_animation_event = rec("cc.anim_ev"),
}
MeleeComponent = {
	rpc_melee = rec("ml.melee"),
	rpc_melee_special = rec("ml.melee_sp"),
}
LaserSightComponent = {
	update_slaves = rec("ls.upd"),
}
ExplosiveComponent = {
	update_slaves = rec("ex.upd"),
}
TurretComponent = {
	remove_slave = rec("tur.rm"),
}
LauncherTurretComponent = {
	remove_slave = rec("ltur.rm"),
}
ArtilleryComponent = {
	setup_slave = rec("art.setup"),
}
SpawnAreaEffectComponent = {
	-- 模拟原版 lua/components/spawn_area_effect_component Proto #5 PC 101-110：
	-- field_active true->false 时调 PhysicsWorld.destroy 但刻意不把 st.physics_actor 置 nil！
	update_slaves = function(self, entities, dt)
		calls[#calls + 1] = "sae.upd"
		if type(entities) == "table" then
			for _, ext in pairs(entities) do
				local st = ext and ext.state
				if st then
					if not st.field_active and st.field_was_active then
						if st.physics_actor then
							PhysicsWorld.destroy(st.physics_world, st.physics_actor)
						end
					end
					st.field_was_active = st.field_active
				end
			end
		end
	end,
}
local stopped_particles = {}
local destroyed_particles = {}
local playing_particles = {}
local destroyed_units = {}
local destroyed_phys = {}
local timpani_log = {}
World = {
	stop_spawning_particles = function(w, pid) stopped_particles[#stopped_particles + 1] = pid end,
	are_particles_playing = function(w, pid)
		if playing_particles[pid] == false then return false end
		return true
	end,
	destroy_particles = function(w, pid)
		assert(pid ~= nil, "World.destroy_particles called with nil pid")
		destroyed_particles[#destroyed_particles + 1] = pid
		playing_particles[pid] = false
	end,
	destroy_unit = function(w, u) destroyed_units[#destroyed_units + 1] = u end,
	unlink_unit = function() end,
	link_unit = function() end,
}
PhysicsWorld = {
	destroy = function(pw, act) destroyed_phys[#destroyed_phys + 1] = act end,
}
TimpaniWorld = {
	pause_all = function(tw, fade) timpani_log[#timpani_log + 1] = "pause:" .. tostring(fade) end,
	resume_all = function(tw, fade) timpani_log[#timpani_log + 1] = "resume:" .. tostring(fade) end,
	stop_all = function(tw) timpani_log[#timpani_log + 1] = "stop_all" end,
}
Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })
local flow_log = {}
Unit = {
	level = rec("unit.level"),
	flow_event = function(u, ev)
		calls[#calls + 1] = "unit.flow_event"
		flow_log[#flow_log + 1] = { u = u, ev = ev }
		return "orig:unit.flow_event"
	end,
	set_local_position = function() end,
	teleport_local_position = function(u, idx, v) calls[#calls + 1] = "unit.tp:" .. tostring(v.x) .. "," .. tostring(v.y) end,
	set_local_rotation = function() end,
	set_unit_visibility = function() end,
	alive = function() return true end,
}
math.normalized_angle_to_quaternion = function(a) return { a = a } end
WorldManager = { update = function(self, dt) calls[#calls + 1] = "wm.update" end }
shutdown = function() calls[#calls + 1] = "game.shutdown" end
Boot = {} -- 有 Boot / WorldManager 才装第二部分（运行时适配层）

-- 记下每个被管理函数的原版
local function snapshot()
	local s = {}
	for _, m in ipairs(GS_METHODS) do s["gs." .. m] = GameSession[m] end
	for _, m in ipairs({ "owned", "owned_go_id", "owner", "owner_go_id" }) do s["ea." .. m] = EntityAux[m] end
	s["gofr.read_fields"] = GameObjectFieldsReplicator.read_fields
	s["gofr.write_fields"] = GameObjectFieldsReplicator.write_fields
	for _, m in ipairs(TX) do s["nr." .. m] = NetworkRouter[m] end
	s["unit.level"] = Unit.level
	s["unit.flow_event"] = Unit.flow_event
	s["pu.health"] = PredictionUtility.is_health_authoritative
	s["pu.shield"] = PredictionUtility.is_shield_authoritative
	s["pu.status"] = PredictionUtility.is_status_authoritative
	s["pu.ipos"] = PredictionUtility.interp_position
	s["pu.irot"] = PredictionUtility.interp_normalized_rotation_angle
	s["fc.reload"] = FirearmComponent.rpc_firearm_reload
	s["fc.abort"] = FirearmComponent.rpc_firearm_reload_abort
	s["fc.assist"] = FirearmComponent.rpc_firearm_reload_assisted_done
	s["fc.upd"] = FirearmComponent.update_slaves
	s["lc.reload"] = LauncherComponent.rpc_firearm_reload
	s["lc.assist"] = LauncherComponent.rpc_firearm_reload_assisted_done
	s["lc.upd"] = LauncherComponent.update_slaves
	s["bc.reload"] = BeamweaponComponent.rpc_firearm_reload
	s["bc.abort"] = BeamweaponComponent.rpc_firearm_reload_abort
	s["bc.upd"] = BeamweaponComponent.update_slaves
	s["flc.reload"] = FlameweaponComponent.rpc_firearm_reload
	s["flc.assist"] = FlameweaponComponent.rpc_firearm_reload_assisted_done
	s["flc.upd"] = FlameweaponComponent.update_slaves
	s["cc.anim_ev"] = CharacterComponent.rpc_animation_event
	s["ml.melee"] = MeleeComponent.rpc_melee
	s["ml.melee_sp"] = MeleeComponent.rpc_melee_special
	s["nmm.upd_pred"] = NavMeshMoverComponent.update_predictors
	s["sc.cmd_slave"] = ShieldComponent.command_slave
	s["ec.remove_slave"] = EnemyComponent.remove_slave
	s["ec.handle_shoot"] = EnemyComponent.handle_shoot_event
	s["ls.upd"] = LaserSightComponent.update_slaves
	s["ex.upd"] = ExplosiveComponent.update_slaves
	s["tur.rm"] = TurretComponent.remove_slave
	s["ltur.rm"] = LauncherTurretComponent.remove_slave
	s["art.setup"] = ArtilleryComponent.setup_slave
	s["sae.upd"] = SpawnAreaEffectComponent.update_slaves
	s["world.destroy_particles"] = World.destroy_particles
	return s
end
local function diff_count(a, b)
	local n = 0
	for k, v in pairs(a) do if b[k] ~= v then n = n + 1 end end
	return n
end

local ORIG = snapshot()
local TOTAL = 0
for _ in pairs(ORIG) do TOTAL = TOTAL + 1 end

dofile(NETPLAY_PATH)
local R = rawget(_G, "HellBoxNetPlayState")
check(type(R) == "table", "HellBoxNetPlayState exported")
check(type(R.install_replay_hooks) == "function" and type(R.uninstall_replay_hooks) == "function",
	"install/uninstall_replay_hooks exported on R")

-- 1. 加载后零钩子
check(diff_count(ORIG, snapshot()) == 0, "1: after load all " .. TOTAL .. " hot functions are still the originals")
check(R._dyn_hooks and R._dyn_hooks.installed == false, "1: dyn hooks not installed at load")

-- 2. 装上 + 回放语义
local vs = {}
vs.game_object_field = function(self, gid, f) return "vs:" .. tostring(gid) .. ":" .. tostring(f) end
vs.game_object_owner = function(self, gid) return "vs_owner:" .. tostring(gid) end
R.vsession = vs
R.active = true
R.install_replay_hooks()
check(diff_count(ORIG, snapshot()) == TOTAL, "2: install wraps all " .. TOTAL .. " functions")
check(#R._dyn_hooks.list == TOTAL, "2: registry holds " .. TOTAL .. " entries, got " .. #R._dyn_hooks.list)
local after_first = snapshot()
R.install_replay_hooks()
check(diff_count(after_first, snapshot()) == 0 and #R._dyn_hooks.list == TOTAL, "2: second install is a no-op (no double wrap)")

check(GameSession.game_object_field(vs, 7, "hp") == "vs:7:hp", "2: GameSession.game_object_field routes vsession")
calls = {}
check(GameSession.game_object_field("real_session", 7, "hp") == "orig:gs.game_object_field" and calls[1] == "gs.game_object_field",
	"2: GameSession on a real session passes through")
check(EntityAux.owned("u") == false and EntityAux.owned_go_id(3) == false, "2: EntityAux.owned/owned_go_id false during replay")
check(EntityAux.owner("u") == "vs_owner:42" and EntityAux.owner_go_id(9) == "vs_owner:9", "2: EntityAux.owner* answer from vsession")
calls = {}
check(NetworkRouter.transmit_to({}, "peer", "rpc_x") == nil and #calls == 0, "2: outbound RPC swallowed during replay")
GameObjectFieldsReplicator.write_fields({ network_session = vs }, {})
check(#calls == 0, "2: write_fields on vsession is blocked")
R.suppress_death_fx = true
calls = {}
check(Unit.flow_event("u", "on_dead") == nil and #calls == 0, "2: on_dead flow suppressed while seeking")
check(Unit.flow_event("u", "on_spawn") == "orig:unit.flow_event", "2: other flow events pass through")
R.suppress_death_fx = false
R.unit_level_override = R.unit_level_override or {}
R.unit_level_override["lu"] = "override_level"
check(Unit.level("lu") == "override_level" and Unit.level("other") == "orig:unit.level", "2: Unit.level override")

-- 2b. PredictionUtility 回放期关闭本地预测 + 缩短本地回放流插值滞后
check(PredictionUtility.is_health_authoritative("tank") == false, "2b: PredictionUtility.is_health_authoritative false in replay")
check(PredictionUtility.is_shield_authoritative("tank") == false, "2b: PredictionUtility.is_shield_authoritative false in replay")
check(PredictionUtility.is_status_authoritative("tank") == false, "2b: PredictionUtility.is_status_authoritative false in replay")
check(PredictionUtility.interp_position(1, 0, 0.016, 4) == 22, "2b: interp_position boosts k=4 -> 22 in replay")
check(PredictionUtility.interp_position(1, 0, 0.016, 2) == 14, "2b: interp_position boosts k=2 -> 14 in replay")
check(PredictionUtility.interp_position(1, 0, 0.016, 10) == 25, "2b: interp_position boosts k=10 -> 25 in replay")
check(PredictionUtility.interp_normalized_rotation_angle(1, 0, 0.016, 5) == 25, "2b: interp_rot boosts k=5 -> 25 in replay")
check(PredictionUtility.interp_normalized_rotation_angle(1, 0, 0.016, 15) == 32, "2b: interp_rot boosts k=15 -> 32 in replay")

-- 2c. 武器换弹 HUD 进度同步（快/慢换弹、推进、打断、切枪、激光不重复扣时间）
local fake_states = {}
EntityAux.has_component = function(u, cname) return fake_states[u] ~= nil and fake_states[u][cname] ~= nil end
EntityAux.state = function(u, cname) return fake_states[u] and fake_states[u][cname] or nil end
local w_gun, w_beam, w_wielder = "gun_u", "beam_u", "diver_u"
fake_states[w_wielder] = { health = { is_dead = false }, inventory = { current_weapon = w_gun } }
fake_states[w_gun] = {
	equipment = { wielder = w_wielder },
	firearm = {
		weapon_info = { reload_duration = 2.0, reload_duration_fast = 1.2 },
		num_mags = 5, rounds_normalized = 0.2,
	},
}
FirearmComponent:rpc_firearm_reload("peer1", w_gun, true)
local fst = fake_states[w_gun].firearm
check(fst.is_reloading == true and fst.reload_duration == 1.2 and fst.reload_time == 1.2, "2c: firearm fast reload starts HUD timer")
FirearmComponent:update_slaves({ [w_gun] = { state = fst } }, 0.5)
check(fst.is_reloading == true and math.abs(fst.reload_time - 0.7) < 0.001, "2c: firearm reload timer counts down")
FirearmComponent:rpc_firearm_reload_abort("peer1", w_gun)
check(fst.is_reloading == false and fst.reload_time == -1, "2c: firearm reload abort clears HUD timer")
FirearmComponent:rpc_firearm_reload("peer1", w_gun, false)
check(fst.is_reloading == true and fst.reload_duration == 2.0, "2c: firearm empty reload uses full duration")
-- 换弹前段（el < 0.9s）不因尾包误早退，满阈值后再回弹才完成并补发 reload_done 与同步 rounds
fst.magazine_capacity = 30
fst.rounds = 6
fst.rounds_normalized = 1.0
flow_log = {}
FirearmComponent:update_slaves({ [w_gun] = { state = fst } }, 0.2)
check(fst.is_reloading == true, "2c: firearm reload ignores early tail packet before min_el")
FirearmComponent:update_slaves({ [w_gun] = { state = fst } }, 0.8)
check(fst.is_reloading == false and fst.reload_time == -1 and fst.rounds == 30, "2c: firearm reload completes cleanly and syncs rounds")
check(#flow_log == 1 and flow_log[1].u == w_gun and flow_log[1].ev == "reload_done", "2c: firearm fires reload_done flow_event on completion")

-- 2c2. 倒计时先于弹药 GO_UPDATE 到期时给宽限期停在 100%，不提前结束导致 HUD 红闪
fst.rounds_normalized = 0.0
fst.rounds = 0
FirearmComponent:rpc_firearm_reload("peer1", w_gun, true) -- dur = 1.2
FirearmComponent:update_slaves({ [w_gun] = { state = fst } }, 1.25)
check(fst.is_reloading == true and fst.reload_time == 0, "2c2: reload enters grace window at 100% waiting for GO_UPDATE")
fst.rounds_normalized = 1.0
FirearmComponent:update_slaves({ [w_gun] = { state = fst } }, 0.05)
check(fst.is_reloading == false and fst.rounds == 30, "2c2: reload exits cleanly once GO_UPDATE lands within grace window")

-- 2c3. Launcher / Flameweapon 无 reload_abort RPC：飞扑动画事件应立即打断换弹并补发 reload_aborted
local w_launch = "launch_u"
fake_states[w_wielder].inventory.current_weapon = w_launch
fake_states[w_launch] = {
	equipment = { wielder = w_wielder },
	launcher = { weapon_info = { reload_duration = 5.0 }, num_mags = 4, rounds_normalized = 0.0 },
}
LauncherComponent:rpc_firearm_reload("peer1", w_launch, false)
check(fake_states[w_launch].launcher.is_reloading == true, "2c3: launcher reload starts")
flow_log = {}
CharacterComponent:rpc_animation_event("peer1", w_wielder, "roll_forward")
check(fake_states[w_launch].launcher.is_reloading == false and #flow_log == 1 and flow_log[1].ev == "reload_aborted",
	"2c3: dive animation event aborts launcher reload and fires reload_aborted")

fake_states[w_wielder].inventory.current_weapon = w_beam
fake_states[w_beam] = {
	equipment = { wielder = w_wielder },
	beamweapon = { reload_duration = 1.0, heat = 1.0, reload_time = -1 },
}
BeamweaponComponent:rpc_firearm_reload("peer1", w_beam, false)
local bst = fake_states[w_beam].beamweapon
check(bst.is_reloading == true and bst.reload_time == 1.0, "2c: beam reload starts HUD timer")
BeamweaponComponent:update_slaves({ [w_beam] = { state = bst } }, 0.4)
check(bst.is_reloading == true and math.abs(bst.reload_time - 0.6) < 0.001, "2c: beam reload does not double-decrement")
bst.heat = 0.0
BeamweaponComponent:update_slaves({ [w_beam] = { state = bst } }, 0.7)
check(bst.is_reloading == false and bst.reload_time == -1, "2c: beam reload finishes when timer < 0")

-- 2d. CoreUtil.shadow_constitution 与单人命数时间线、镜头倍率 1x
local Core = rawget(_G, "HellBoxNetPlayCore")
local CU = Core and Core.CoreUtil
check(Core and Core.CFG and Core.CFG.REPLAY_CAM_FOLLOW_MUL == 1, "2d: REPLAY_CAM_FOLLOW_MUL restored to vanilla 1x")
check(CU.shadow_constitution({ go_type = "entity_enemy_health_navmesh_mover_status", fields = { unit_path = 31 } }) == -1000, "2d: tank shadow_constitution == -1000")
check(CU.shadow_constitution({ go_type = "entity_actor_spawner_enemy_health_navmesh_mover_status", fields = { unit_path = 30 } }) == -1000, "2d: warlord shadow_constitution == -1000")
check(CU.shadow_constitution({ go_type = "entity_actor_spawner_enemy_health_navmesh_mover_status", fields = { unit_path = 29 } }) == -400, "2d: hulk shadow_constitution == -400")
check(CU.shadow_constitution({ go_type = "entity_actor_spawner_enemy_health_navmesh_mover_status", fields = { unit_path = 33 } }) == 0, "2d: regular enemy shadow_constitution == 0")
local tl = CU.build_solo_lives_timeline(2, {
	{ t_ms = 71890, order = 1, kind = "respawn" },
	{ t_ms = 203880, order = 1, kind = "respawn" },
	{ t_ms = 389070, order = 1, kind = "respawn" },
	{ t_ms = 389070, order = 3, kind = "genocide_reset", val = 2 },
	{ t_ms = 417120, order = 1, kind = "respawn" },
})
check(CU.query_solo_lives(tl, 0, 0) == 2 and CU.query_solo_lives(tl, 71890, 0) == 1
	and CU.query_solo_lives(tl, 203880, 0) == 0 and CU.query_solo_lives(tl, 389070, 0) == 2
	and CU.query_solo_lives(tl, 417120, 0) == 1, "2d: solo genocide lives timeline + reset query")
local tl2 = CU.build_solo_lives_timeline(1, {
	{ t_ms = 50000, order = 1, kind = "respawn" },
	{ t_ms = 90000, order = 2, kind = "obj_done" },
	{ t_ms = 120000, order = 2, kind = "obj_done" },
	{ t_ms = 150000, order = 2, kind = "obj_done" },
})
check(CU.query_solo_lives(tl2, 10000, 0) == 1 and CU.query_solo_lives(tl2, 60000, 0) == 0
	and CU.query_solo_lives(tl2, 100000, 0) == 1 and CU.query_solo_lives(tl2, 130000, 0) == 2
	and CU.query_solo_lives(tl2, 160000, 0) == 2, "2d: solo normal mission lives + objective cap 2")

-- 2e. 敌怪（如生化坦克 cyborg_ifv）Seek 新建已断带：set_downed 补发 on_downed，正常播放不重复发，非敌怪不误发
flow_log = {}
local u_tank_seek = { tag = "tank_seek" }
fake_states[u_tank_seek] = { enemy = {}, health = { hitpoints = -340, constitution = -1000 } }
Unit.flow_event(u_tank_seek, "set_downed")
check(#flow_log == 2 and flow_log[1].u == u_tank_seek and flow_log[1].ev == "on_downed"
	and flow_log[2].u == u_tank_seek and flow_log[2].ev == "set_downed",
	"2e: Seek-spawned downed enemy backfills on_downed before set_downed")

flow_log = {}
local u_tank_live = { tag = "tank_live" }
fake_states[u_tank_live] = { enemy = {}, health = { hitpoints = -340, constitution = -1000 } }
Unit.flow_event(u_tank_live, "on_downed")
Unit.flow_event(u_tank_live, "set_downed")
check(#flow_log == 2 and flow_log[1].ev == "on_downed" and flow_log[2].ev == "set_downed",
	"2e: live downed enemy does not double-fire on_downed")

flow_log = {}
Unit.flow_event(u_tank_live, "on_revive")
Unit.flow_event(u_tank_live, "set_downed")
check(#flow_log == 3 and flow_log[1].ev == "on_revive" and flow_log[2].ev == "on_downed" and flow_log[3].ev == "set_downed",
	"2e: on_revive clears downed flag so subsequent set_downed backfills again")

flow_log = {}
local u_diver = { tag = "helldiver" }
fake_states[u_diver] = { health = { hitpoints = -50, constitution = -100 } }
Unit.flow_event(u_diver, "set_downed")
check(#flow_log == 1 and flow_log[1].ev == "set_downed",
	"2e: non-enemy unit does not backfill on_downed on set_downed")

-- 2f. 单人模式剩余命数 HUD 同步（含 Seek 销毁旧缓存图元刷新、多人清理）
local destroyed_imgs, destroyed_txts = 0, 0
local fake_gui = {
	destroy_image = function() destroyed_imgs = destroyed_imgs + 1 end,
	destroy_text = function() destroyed_txts = destroyed_txts + 1 end,
}
local fake_hi1 = {
	extra_lives = 2,
	previous_extra_lives = 2,
	gui_objects = { images = { extra_life_icon = "IMG1" }, texts = { extra_life_text = "TXT1" } },
}
local fake_hud = { hud_info = { [1] = fake_hi1 }, hd_gui = fake_gui }
local p1_ex, p2_ex = true, false
local fake_players = {
	[1] = { player_go = { exists = function() return p1_ex end } },
	[2] = { player_go = { exists = function() return p2_ex end } },
}
R.in_game = true
R.state_game = { generated_level = { mission_type_name = "genocide" }, players = fake_players }
R.scanner = { done = true, is_genocide = true, solo_lives_timeline = tl }
R.player = { time_ms = 10000 }
R.solo_lives_snap_pending = true
R.solo_lives_scan_synced = false
R.logged_solo_lives_diag = true
R.sync_solo_extra_lives(fake_hud, fake_players)
check(fake_players[1].extra_lives == 2 and destroyed_imgs == 0 and fake_hi1.gui_objects.images.extra_life_icon == "IMG1",
	"2f: solo genocide initial extra_lives == 2 without destroying matching icon")

-- Seek 跳到 100s（剩余 1 条命）：销毁旧图元让原版 draw_extra_lives 立即按 x1 重绘且不播 -1 飘字
R.player.time_ms = 100000
R.solo_lives_snap_pending = true
R.sync_solo_extra_lives(fake_hud, fake_players)
check(fake_players[1].extra_lives == 1 and fake_hi1.previous_extra_lives == 1
	and destroyed_imgs == 1 and destroyed_txts == 1
	and fake_hi1.gui_objects.images.extra_life_icon == nil and fake_hi1.gui_objects.texts.extra_life_text == nil,
	"2f: Seek snap with changed lives destroys cached icon/text so HUD refreshes cleanly")

-- 切到多人（2 人在场）：必须同步清掉 extra_lives 与 hud_info.previous_extra_lives/timers/icon，
-- 防止原版 Hud:draw_extra_lives 执行 previous_extra_lives < player.extra_lives 触发 attempt to compare number with nil 崩溃
fake_hi1.gui_objects.images.extra_life_icon = "IMG2"
fake_hi1.gui_objects.texts.extra_life_text = "TXT2"
fake_hi1.gained_extra_life_timer = 0.5
p2_ex = true
R.sync_solo_extra_lives(fake_hud, fake_players)
check(fake_players[1].extra_lives == nil
	and fake_hi1.previous_extra_lives == nil
	and fake_hi1.extra_lives == nil
	and fake_hi1.gained_extra_life_timer == nil
	and fake_hi1.remove_extra_life_timer == nil
	and fake_hi1.gui_objects.images.extra_life_icon == nil
	and fake_hi1.gui_objects.texts.extra_life_text == nil
	and destroyed_imgs == 2 and destroyed_txts == 2,
	"2f: multiplayer transition clears extra_lives AND hud_info.previous_extra_lives/timers/icon to prevent Hud.draw_extra_lives nil-compare crash")
-- 模拟原版 Hud.draw_extra_lives 比较逻辑，确保不再抛出 compare number with nil
if fake_hi1.previous_extra_lives and fake_hi1.previous_extra_lives ~= fake_players[1].extra_lives then
	assert(fake_hi1.previous_extra_lives < fake_players[1].extra_lives)
end
-- 2f-2: MissionManager.objective_found_timer 绝不可被置 nil（原版 draw_objective_found 直接比较 <= 0）
do
	local f_np = assert(io.open("mod/src/netplay.lua", "r"))
	local src_np = f_np:read("*a")
	f_np:close()
	check(not src_np:find("objective_found_timer%s*=%s*nil"),
		"2f-2: netplay.lua must NEVER assign objective_found_timer = nil (vanilla draw_objective_found compares <= 0 without nil check)")
	-- 同时验证 MissionManager.draw_objective_found 纵深守卫：即使外部误置 nil 也会先归一为 0 再调用原版比较
	local orig_mm_g = rawget(_G, "MissionManager")
	local drew_found = false
	MissionManager = {
		show_objective_completed = function() end,
		draw_objective_found = function(self)
			if self.objective_found_timer <= 0 then return end
			drew_found = true
		end,
	}
	R.hooked.MissionManager = nil
	R.all_game_hooks_done = false
	WorldManager.update({}, 0.016)
	local fake_mm = { objective_found_timer = nil }
	MissionManager.draw_objective_found(fake_mm, {}, 0.016)
	check(fake_mm.objective_found_timer == 0 and not drew_found,
		"2f-2: MissionManager.draw_objective_found guard coerces nil timer to 0 before vanilla <= 0 comparison")
	MissionManager = orig_mm_g
end
R.in_game = false
R.state_game = nil
R.scanner = nil
R.player = nil

-- 2g. NavMeshMoverComponent 防暂停 NaN 且刷新当帧 Vector3 / 暂停射线守卫 / Explosive 撞击对齐 / Shield / Enemy & Turret remove_slave
calls = {}
local nmm_st = { last_position = { x = 5, y = 6, z = 1 }, position_x = 5, position_y = 6, position_z = 1 }
NavMeshMoverComponent:update_predictors({ ["e1"] = { state = nmm_st } }, 0)
check(#calls == 0 and type(nmm_st.position) == "table" and nmm_st.position.x == 5 and type(nmm_st.velocity) == "table" and nmm_st.velocity.x == 0,
	"2g: NavMeshMoverComponent.update_predictors refreshes position/zero velocity on dt==0 pause")
NavMeshMoverComponent:update_predictors({}, 0.016)
check(#calls == 1 and calls[1] == "nmm.upd_pred", "2g: NavMeshMoverComponent.update_predictors runs for dt>0")

calls = {}
BeamweaponComponent:update_slaves({}, 0)
FlameweaponComponent:update_slaves({}, 0)
LaserSightComponent:update_slaves({}, 0)
EnemyComponent:handle_shoot_event("e1", {}, 0)
check(#calls == 0, "2g: pause dt==0 skips Beam/Flame/LaserSight/Enemy handle_shoot_event raycasts")

calls = {}
local u_rocket = { tag = "rocket_u" }
fake_states[u_rocket] = { homing = { position = { x = 88, y = 99, z = 2 } } }
ExplosiveComponent:update_slaves({ [u_rocket] = { state = { armed = true, has_exploded = false, has_collided = true } } }, 0.016)
check(calls[1] == "unit.tp:88,99" and calls[2] == "ex.upd", "2g: ExplosiveComponent snaps colliding rocket to latest position before detonation")

flow_log = {}
TurretComponent:remove_slave("tur_rm", { state = { is_firing = true } })
LauncherTurretComponent:remove_slave("ltur_rm", { state = { is_firing = true } })
check(#flow_log == 2 and flow_log[1].ev == "fire_end" and flow_log[2].ev == "fire_end",
	"2g: Turret/LauncherTurret remove_slave fires fire_end when destroyed mid-burst")

local dmg_shielded = { power = 200, hit_status_effects = { "fire" } }
ShieldComponent:command_slave("u_sh", { state = { shieldpoints = 50 } }, "do_damage", dmg_shielded)
check(dmg_shielded.power == 0 and dmg_shielded.hit_status_effects == nil,
	"2g: ShieldComponent.command_slave zeroes power/status when shieldpoints > 0")
local dmg_broken = { power = 200, hit_status_effects = { "fire" } }
ShieldComponent:command_slave("u_sh", { state = { shieldpoints = 0 } }, "do_damage", dmg_broken)
check(dmg_broken.power == 200 and dmg_broken.hit_status_effects ~= nil,
	"2g: ShieldComponent.command_slave preserves power when shieldpoints <= 0")

flow_log = {}
destroyed_particles = {}
local fake_ec_self = { world_proxy = { get_world = function() return "W" end } }
local u_hulk_rm = { tag = "hulk_rm" }
local hulk_rm_st = { shoot_event = { is_firing = true }, shoot_particle = "P_LASER", flame_particle = "P_FLAME" }
EnemyComponent.remove_slave(fake_ec_self, u_hulk_rm, { state = hulk_rm_st })
check(#flow_log == 1 and flow_log[1].u == u_hulk_rm and flow_log[1].ev == "fire_stop",
	"2g: EnemyComponent.remove_slave fires fire_stop when shoot_event active")
check(#destroyed_particles == 2 and hulk_rm_st.shoot_particle == nil and hulk_rm_st.flame_particle == nil,
	"2g: EnemyComponent.remove_slave destroys shoot_particle and flame_particle")

-- 2h. Seek 全面清扫（音效/红线/光墙/力场/撤离艇/曳光弹/震动/位姿防拖曳/后置对齐）与暂停音频边沿同步
flow_log = {}
destroyed_particles = {}
destroyed_units = {}
destroyed_phys = {}
timpani_log = {}
local tank_st = { shoot_event = { is_firing = true }, shoot_particle = "P_IFV_LASER", shield_wall = { "WALL1", "WALL2" } }
local sae_st = { physics_actor = "PHYS1", physics_world = "PW", field_was_active = true }
local elz_st = { shuttle = "SHUTTLE1", shuttle_state_old = 5 }
local tur_st = { is_firing = true, out_of_ammo = true, rounds_remaining = 42, last_rounds_remaining = 100 }
local arc_st = { heat = 0.6, old_heat = 0.1, overheat_warning = true }
local exo_st = { num_grenades = 3, old_num_grenades = 8 }
local asm_st = { current_state = "action", music_action = 123, music_threat = 456, next_state = "threat" }
local mock_slaves = {
	enemy = { [u_tank_seek] = { state = tank_st } },
	spawn_area_effect = { ["u_sae"] = { state = sae_st } },
	objective_extract_lz = { ["u_lz"] = { state = elz_st } },
	turret = { ["u_tur"] = { state = tur_st } },
	arcweapon = { ["u_arc"] = { state = arc_st } },
	exosuit_inventory = { ["u_exo"] = { state = exo_st } },
}
local mock_sg = {
	world_proxy = { get_world = function() return "W" end, get_timpani_world = function() return "TW" end },
	entity_manager = { get_slave_entities = function(_, name) return mock_slaves[name] end },
	entity_storage = { unit = function(_, gid) return gid == 16 and "LIVE_CRATE" or nil end },
	audio_state_machine = asm_st,
	effect_manager = { tracers = { { id = "P_TRACER1" } } },
	environment_area_manager = { shading_environments = { { units = { u1 = true } } }, shading_environment_event = {} },
	hint_manager = { current_hint = "H", queued_hints = { "Q1" } },
	research_sample_manager = { current_info = "S", queued_infos = { "Q2" } },
	hud = { hud_info = { { downed_alert_time = 2, respawn_countdown = 3, patrols_info = { a = 1 } } } },
	players = { { revive_me_nudge_duration = 1 } },
}
CameraManager = { camera_shaker = { shakes = { s1 = true } } }
R.seek_clean.prepare(mock_sg)
check(timpani_log[1] == "stop_all" and asm_st.current_state == "ambient" and asm_st.music_action == nil,
	"2h: seek_clean.prepare stops TimpaniWorld and resets AudioStateMachine safely")
check(tank_st.shoot_event == nil and tank_st.shoot_particle == nil and tank_st.shield_wall == nil,
	"2h: seek_clean.prepare clears tank shoot_event, laser particle, and shield_wall")
check(sae_st.physics_actor == nil and sae_st.field_was_active == false and #destroyed_phys == 1,
	"2h: seek_clean.prepare destroys spawn_area_effect physics_actor and stops field")
check(elz_st.shuttle == nil and elz_st.shuttle_state_old == 0 and #destroyed_units == 3,
	"2h: seek_clean.prepare destroys shuttle and 2 shield walls")
check(#destroyed_particles == 2 and next(mock_sg.effect_manager.tracers) == nil and next(CameraManager.camera_shaker.shakes) == nil,
	"2h: seek_clean.prepare destroys IFV laser + tracers and clears camera shakes")
check(mock_sg.hud.hud_info[1].respawn_countdown == nil and mock_sg.players[1].revive_me_nudge_duration == nil,
	"2h: seek_clean.prepare clears transient HUD countdown and nudge")

local u_mv = { tag = "veh_snap" }
fake_states[u_mv] = {
	mover = { last_position = { x = 0, y = 0, z = 0 }, previous_position = { x = 0, y = 0, z = 0 }, position = { x = 0, y = 0, z = 0 }, velocity = { x = 99, y = 99, z = 0 }, move_speed = 50 },
	navmesh_mover = { last_position = { x = 0, y = 0, z = 0 }, velocity = { x = 10, y = 10, z = 0 } },
	character = { last_rotation = 0, rotation_angle = 0, old_move_speed = 9 },
	enemy = { last_rotation = 0, last_turret_rotation = 0 },
}
R.seek_clean.snap_pose(u_mv, { position_x = 12, position_y = 34, position_z = 1, rotation_angle = 0.75, turret_rotation = 0.25 })
check(fake_states[u_mv].mover.last_position.x == 12 and fake_states[u_mv].mover.move_speed == 0
	and fake_states[u_mv].mover.velocity.x == 0 and fake_states[u_mv].navmesh_mover.last_position.y == 34
	and fake_states[u_mv].character.last_rotation == 0.75 and fake_states[u_mv].enemy.last_turret_rotation == 0.25,
	"2h: seek_clean.snap_pose parses position_x/y/z + rotation_angle/turret_rotation and zeroes velocity")

-- 2h2. flame_particle 清理 / perk_lasersight 防空指针崩 / artillery 清理 / airstrike 与 explosive Seek 计时对齐
stopped_particles = {}
destroyed_particles = {}
playing_particles = {}
destroyed_units = {}
local u_flm = { tag = "flm_u" }
local flm_st = { flame_particle = "P_FLM", was_firing = true, ammowarning_active = true, weapon_info = { min_range = 3 }, range = 12 }
local u_dead_diver = { tag = "dead_diver" }
fake_states[u_dead_diver] = { health = { is_dead = true }, character = { is_seated = false } }
local inv_dead_st = { perk_context = { laser_sight_particle = "P_PERK", is_enabled = true, was_aiming = true, wielder_is_dead = false } }
local u_air = { tag = "air_u" }
local air_st = { time_active = 0, has_activated_flyby = false, has_activated_bombs = false, current_bomb_number = 1, time_until_flyby = 1, time_until_bombs = 2, num_bombs = 5 }
local u_exp = { tag = "exp_u" }
local exp_st = { armed = true, has_collided = true, has_exploded = false, was_armed = false, explosive_info = { time_until_explosion = 2.0 } }
local hp_orphan_st = { is_initialized = false, drop_state = 3, stratagem_unit_goid = 13 }
local hp_live_st = { is_initialized = false, drop_state = 2, stratagem_unit_goid = 16 }
mock_slaves.flameweapon = { [u_flm] = { state = flm_st } }
mock_slaves.inventory = { [u_dead_diver] = { state = inv_dead_st } }
mock_slaves.airstrike = { [u_air] = { state = air_st } }
mock_slaves.explosive = { [u_exp] = { state = exp_st } }
mock_slaves.hellpod = { ["hp_orphan"] = { state = hp_orphan_st }, ["hp_live"] = { state = hp_live_st } }
INVALID_GAME_OBJECT_ID = 65535
R.replay_artillery_units = { "ART_SHELL_1" }
local orig_ea_goid = EntityAux.go_id
EntityAux.go_id = function(u) if u == u_air then return 501 elseif u == u_exp then return 502 else return orig_ea_goid(u) end end
vs.objects = {
	[501] = { create_ms = 10000, from_kf = false },
	[502] = { create_ms = 10000, armed_ms = 10500, collided_ms = 11000, from_kf = false },
}
R.seek_clean.prepare(mock_sg)
check(flm_st.flame_particle == nil and flm_st.range == 3 and #stopped_particles == 1 and #destroyed_units >= 1,
	"2h2: seek_clean.prepare stops/destroys flame_particle and destroys tracked artillery shells")
R.seek_clean.finish(mock_sg, 15000)
EntityAux.go_id = orig_ea_goid
check(hp_orphan_st.stratagem_unit_goid == 65535 and hp_live_st.stratagem_unit_goid == 16,
	"2h2: seek_clean.finish clears orphan hellpod stratagem_unit_goid (prevents red arrow placeholder) while keeping live crate goid")
check(tur_st.last_rounds_remaining == 42 and arc_st.old_heat == 0.6 and exo_st.old_num_grenades == 3,
	"2h: seek_clean.finish aligns turret/arc/exosuit delta baselines")
check(inv_dead_st.perk_context.wielder_is_dead == true and inv_dead_st.perk_context.is_enabled == false,
	"2h2: seek_clean.finish syncs perk_context.wielder_is_dead to prevent nil destroy_particles crash")
check(air_st.has_activated_flyby == true and air_st.current_bomb_number == 6 and exp_st.has_exploded == true,
	"2h2: seek_clean.finish fast-forwards airstrike and prevents phantom explosive re-detonation")

-- 2h3. 2026-12-16 闪退回归：SpawnAreaEffectComponent 结束不置 nil -> Seek 不得二次 PhysicsWorld.destroy；
--      perk_lasersight 停瞄/死亡不二次销毁粒子，World.destroy_particles 拦截 nil 与已失效粒子
destroyed_phys = {}
local lava_st = { physics_actor = "LAVA_PHYS_1", physics_world = "PW", field_active = false, field_was_active = true }
-- 第一帧：原版 update_slaves 销毁 LAVA_PHYS_1 但故意不置 nil；回放钩子必须在同帧清成 nil
SpawnAreaEffectComponent:update_slaves({ ["u_lava"] = { state = lava_st } }, 0.016)
check(#destroyed_phys == 1 and destroyed_phys[1] == "LAVA_PHYS_1" and lava_st.field_was_active == false and lava_st.physics_actor == nil,
	"2h3: SpawnAreaEffectComponent.update_slaves hook nils dangling physics_actor after vanilla destroy")
-- 纵深防崩：即使绕过 update_slaves 钩子，留下 field_was_active=false + 非空悬空 physics_actor，Seek 也绝不二次 destroy
local dangling_sae = { physics_actor = "DANGLING_PHYS", physics_world = "PW", field_was_active = false }
local inactive_perk = { perk_context = { laser_sight_particle = "STALE_LASER_PID", is_enabled = false, was_aiming = false } }
playing_particles["STALE_LASER_PID"] = false
destroyed_particles = {}
mock_slaves.spawn_area_effect = { ["u_lava_stale"] = { state = dangling_sae } }
mock_slaves.inventory = { ["u_idle_diver"] = { state = inactive_perk } }
mock_slaves.enemy = {}
mock_slaves.flameweapon = {}
mock_sg.effect_manager.tracers = { { id = "STALE_LASER_PID" } }
R.seek_clean.prepare(mock_sg)
check(#destroyed_phys == 1 and dangling_sae.physics_actor == nil,
	"2h3: seek_clean.prepare never double-destroys dangling spawn_area_effect physics_actor when field_was_active is false")
check(#destroyed_particles == 0 and inactive_perk.perk_context.laser_sight_particle == nil,
	"2h3: seek_clean.prepare skips stale/inactive laser_sight_particle and dead tracers without double destroy")
-- 模拟原版 perk_settings 死亡时无判空直接调 World.destroy_particles(w, nil) 与二次传失效 pid
World.destroy_particles("W", nil)
World.destroy_particles("W", "STALE_LASER_PID")
check(#destroyed_particles == 0,
	"2h3: replay World.destroy_particles guard blocks nil pid and non-playing particle IDs")

timpani_log = {}
R.audio_paused = false
R.player = { paused = true }
R.sync_replay_audio_pause(mock_sg)
R.sync_replay_audio_pause(mock_sg) -- 重复调用不应重复触发
R.player.paused = false
R.sync_replay_audio_pause(mock_sg)
check(#timpani_log == 2 and timpani_log[1] == "pause:0.05" and timpani_log[2] == "resume:0.05",
	"2h: sync_replay_audio_pause fires pause_all/resume_all strictly on pause edges")
R.player = nil

-- 3. 真正的 cleanup_replay_state（游戏 shutdown 钩子：R.active 时调用 cleanup_replay_state(false)）
calls = {}
shutdown()
check(R.active == false, "3: cleanup_replay_state cleared R.active")
check(diff_count(ORIG, snapshot()) == 0, "3: cleanup_replay_state restored all " .. TOTAL .. " originals")
check(R._dyn_hooks.installed == false and #R._dyn_hooks.list == 0, "3: registry emptied")
check(calls[#calls] == "game.shutdown", "3: original shutdown still called")

-- 4. 每帧对账
R.active = true
WorldManager.update(WorldManager, 0.016)
check(diff_count(ORIG, snapshot()) == TOTAL, "4: WM reconcile installs when R.active flipped on directly")
R.active = false
WorldManager.update(WorldManager, 0.016)
check(diff_count(ORIG, snapshot()) == 0, "4: WM reconcile restores when R.active flipped off directly")
calls = {}
WorldManager.update(WorldManager, 0.016)
check(calls[#calls] == "wm.update", "4: WorldManager.update still chains to the original")

-- 5. 别的脚本在回放期间把 EntityAux.owned 包在外层
R.vsession = vs -- 第 3 步的 cleanup 已清掉
R.active = true
R.install_replay_hooks()
local ours = EntityAux.owned
local outer = function(u) return ours(u) end
EntityAux.owned = outer
R.active = false
R.uninstall_replay_hooks()
check(EntityAux.owned == outer, "5: foreign outer wrapper left untouched")
check(diff_count(ORIG, snapshot()) == 1, "5: every other function restored (only ea.owned differs)")
calls = {}
check(EntityAux.owned("u") == "orig:ea.owned", "5: stuck wrapper is a transparent pass-through when not replaying")
R.active = true
R.install_replay_hooks()
check(EntityAux.owned == outer, "5: reinstall does not wrap ea.owned a second time")
check(#R._dyn_hooks.list == TOTAL - 1, "5: reinstall registers the remaining " .. (TOTAL - 1))
check(EntityAux.owned("u") == false, "5: stuck wrapper still applies replay semantics while active")
R.active = false
R.uninstall_replay_hooks()
EntityAux.owned = ORIG["ea.owned"]

print(string.format("REPLAY_HOOKS_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
